local _, ns = ...
ns.Craft = ns.Craft or {}
local Craft = ns.Craft
local Util = ns.Util
local Json = ns.Json
local Cards = ns.Cards
local Prices = ns.Prices
local Gear = ns.Gear
local Sell = ns.Sell

-- What to craft to sell (contract 11.11): for each recipe the character knows, what one craft costs against what
-- its item sells for. A comparison at today's prices, not a forecast. Advice only: nothing here crafts, buys or
-- posts.
--
--   cost     each reagent at what it costs to get: the cheaper of the vendor's and the market price
--            (Prices.best), or what it costs to make it with another known recipe when that is cheaper;
--   brings   what the listing advice would post the item at (Sell.item, the rule of 11.10), less the cut;
--   ranking  three groups, each by profit a craft: the recipes whose item sells at that price now, the ones the
--            listing advice would wait with, and the ones whose price is a guess.

local max, min = math.max, math.min
local lower = string.lower

local clip = Gear.clip

Craft.LIMITS = {
	rows = 15, -- rows of the card, and the most a caller can ask for
	depth = 3, -- how many steps deep a reagent is made instead of bought
	staleRecipes = 7 * 86400, -- a recipe capture older than this gets a warning
	vendorDoubt = 2, -- a vendor price no visit confirmed is passed over when the market asks this many times it
}
local LIMITS = Craft.LIMITS

local COLUMNS = { "Recipe", "Makes", "Cost", "Sells for", "Profit", "Sells" }

local function tableOr(t)
	return type(t) == "table" and t or {}
end

---------------------------------------------------------------------------------------------------
-- whose recipes

-- The skill line of a profession by its name in the baked data, matched without case.
local function lineByName(data, name)
	local want = lower(name)
	for _, sl in ipairs(Util.sortedKeys(data.professions)) do
		local p = data.professions[sl]
		if type(p) == "table" and type(p.name) == "string" and lower(p.name) == want then
			return sl
		end
	end
	return nil
end

-- True when a recipe of the line makes an item.
local function makesItems(line)
	for _, r in pairs(tableOr(type(line) == "table" and line.recipes)) do
		if type(r) == "table" and type(r.o) == "table" and Util.isInteger(r.o[1]) then
			return true
		end
	end
	return false
end

-- The professions to compare: Craft.scope(data, snapshot, args) -> scope, or nil and why.
--   scope.lines   { { sl, name, capture? } } in the snapshot's order: the character's professions that make items
--                 (only the one `args.profession` names, when given); `capture` is its recipe capture, if it has
--                 one that lists a recipe
--   scope.known   { { spell, sl, recipe, item?, qty, wanted } }: every recipe the character knows, of every
--                 profession with a capture; `wanted` marks the ones of scope.lines
-- Why not: { code = "snapshot" | "unknown" | "unlearned" | "none", name?, have? }.
function Craft.scope(data, snapshot, args)
	local list = type(snapshot) == "table" and type(snapshot.professions) == "table" and snapshot.professions.list
	if type(list) ~= "table" then
		return nil, { code = "snapshot" }
	end
	local only
	if type(args) == "table" and type(args.profession) == "string" then
		only = lineByName(data, args.profession)
		if not only then
			return nil, { code = "unknown", name = args.profession }
		end
	end
	local captures = {}
	for _, cap in ipairs(tableOr(type(snapshot.recipes) == "table" and snapshot.recipes.bySkillLine)) do
		-- a capture that holds no recipe was read from a window that showed none: as good as not read
		if type(cap) == "table" and cap.skillLine ~= nil and type(cap.known) == "table" and #cap.known > 0 then
			captures[cap.skillLine] = cap
		end
	end

	local lines, crafting, wanted, has, counted = {}, {}, {}, false, {}
	for _, p in ipairs(list) do
		local line = type(p) == "table" and p.skillLine ~= nil and data.professions[p.skillLine]
		if type(line) == "table" and not counted[p.skillLine] and makesItems(line) then
			counted[p.skillLine] = true -- a profession listed twice counts once
			local name = type(p.name) == "string" and p.name ~= "" and p.name or tostring(line.name)
			crafting[#crafting + 1] = name
			if not only or only == p.skillLine then
				lines[#lines + 1] = { sl = p.skillLine, name = name, capture = captures[p.skillLine] }
				wanted[p.skillLine] = true
			end
		end
		has = has or (only ~= nil and type(p) == "table" and p.skillLine == only)
	end
	if #lines == 0 then
		if only and not has then
			return nil, { code = "unlearned", name = tostring(data.professions[only].name), have = crafting }
		end
		return nil, { code = "none", name = only and tostring(data.professions[only].name) or nil }
	end

	local known = {}
	for _, p in ipairs(list) do
		local cap = type(p) == "table" and p.skillLine ~= nil and captures[p.skillLine]
		local line = cap and data.professions[p.skillLine]
		local recipes = tableOr(type(line) == "table" and line.recipes)
		local seen = {}
		for _, k in ipairs(cap and cap.known or {}) do
			local r = type(k) == "table" and recipes[k.spell]
			if type(r) == "table" and not seen[k.spell] then
				seen[k.spell] = true
				local o = type(r.o) == "table" and Util.isInteger(r.o[1]) and r.o or nil
				known[#known + 1] = { spell = k.spell, sl = p.skillLine, recipe = r, item = o and o[1] or nil,
					qty = o and type(o[2]) == "number" and o[2] >= 1 and o[2] or 1, wanted = wanted[p.skillLine] == true }
			end
		end
		if cap then
			captures[p.skillLine] = nil
		end
	end
	return { lines = lines, known = known }
end

-- item id -> the known recipes that make it, by spell id: the order in which the character's recipes were read
-- decides nothing.
local function makersOf(known)
	local makers = {}
	for _, k in ipairs(known) do
		if k.item then
			makers[k.item] = makers[k.item] or {}
			table.insert(makers[k.item], k)
		end
	end
	for _, list in pairs(makers) do
		table.sort(list, function(x, y)
			return x.spell < y.spell
		end)
	end
	return makers
end

-- Craft.priceIds(data, args, snapshot) -> ids, detail: the items the card prices, ascending. `ids`: what the
-- compared recipes make and need, with the reagents of a reagent the character can make, as deep as the cost
-- looks; `detail`: what they make, the items whose prices need TradeSkillMaster's detail values (5.3).
function Craft.priceIds(data, args, snapshot)
	local scope = type(data) == "table" and type(data.professions) == "table" and Craft.scope(data, snapshot, args)
	if not scope then
		return {}, {}
	end
	local makers = makersOf(scope.known)
	local ids, detail, reached = {}, {}, {}
	local function need(k, depth)
		for _, reagent in ipairs(tableOr(k.recipe.r)) do
			local id = type(reagent) == "table" and reagent[1]
			if Util.isInteger(id) then
				ids[id] = true
				if depth > 0 and makers[id] and (reached[id] or -1) < depth then
					reached[id] = depth
					for _, maker in ipairs(makers[id]) do
						need(maker, depth - 1)
					end
				end
			end
		end
	end
	for _, k in ipairs(scope.known) do
		if k.wanted and k.item then
			ids[k.item], detail[k.item] = true, true
			need(k, LIMITS.depth)
		end
	end
	return Util.sortedKeys(ids), Util.sortedKeys(detail)
end

---------------------------------------------------------------------------------------------------
-- the cost of one craft

-- coster(ctx, makers) -> cost(known) -> copper for one craft (a whole number, at least 1) and the reagents it is
-- built on, or nil when a reagent has no price.
--
-- A reagent costs the cheaper of buying it and making it with a known recipe, whose reagents are priced the same
-- way, LIMITS.depth steps deep. Beyond that a reagent is bought. Buying wins a tie, and of two recipes that make
-- it at the same cost the one with the lower spell id (the order of `makers`).
--
-- Buying is Prices.best: the vendor's or the market price, whichever is lower. One vendor price is not taken at
-- its word: the client's, which no visit to a vendor confirmed (`client`), when the market asks LIMITS.vendorDoubt
-- times as much or more. Something that cheap at a vendor would not sell for that at the auction house, so the
-- reagent then costs the market price and its entry carries the vendor price it passed over (`insteadOfVendor`).
-- The price book is asked once per item (and Prices keeps an index of the book), however many recipes use it.
--
-- An item that is being made further up is not made again from itself (`making`), so a loop of recipes ends, and
-- the cost of a recipe does not depend on which recipes were costed before it. A reagent's result is kept per
-- depth only when no loop cut into it: such a result is the same wherever it is asked. It is used again unless it
-- makes an item that is being made further up (`made`); then the reagent is worked out anew for that place.
--
-- A reagent's node: { cost = copper per item, entry = the price entry it is bought at } or
-- { cost, id = the item, parts = { node }, made = { [item made in it] = true } } when it is made.
local function coster(ctx, makers)
	local book, data, now = ctx.prices, ctx.data, ctx.now
	local bought, memo, making, work = {}, {}, {}, 0
	local craft

	local function buy(id)
		local e = bought[id]
		if e == nil then
			e = Prices.best(book, data, id, now) or false
			if e and e.client then
				local market = Prices.market(book, id, now)
				if market and market.unit >= LIMITS.vendorDoubt * e.unit then
					market.insteadOfVendor = e.unit
					e = market
					Prices.noteUse(book, market)
				end
			end
			bought[id] = e
		end
		return e
	end

	-- True when the node makes an item that is being made further up.
	local function clashes(node)
		for id in pairs(node and node.made or {}) do
			if making[id] then
				return true
			end
		end
		return false
	end

	local function unit(id, depth)
		local level = memo[depth]
		local hit = level and level[id]
		if hit ~= nil and not clashes(hit) then
			return hit or nil, false
		end
		work = work + 1
		if work % 32 == 0 and ctx.checkpoint then
			ctx.checkpoint()
		end
		local e = buy(id)
		local best = e and { cost = e.unit, entry = e } or nil
		local cut = false
		if depth > 0 and makers[id] then
			if making[id] then
				cut = true
			else
				making[id] = true
				for _, maker in ipairs(makers[id]) do
					local total, parts, c = craft(maker, depth - 1)
					cut = cut or c
					if total and (not best or total / maker.qty < best.cost) then
						best = { cost = total / maker.qty, id = id, parts = parts }
					end
				end
				making[id] = nil
				if best and best.parts then
					best.made = { [id] = true }
					for _, part in ipairs(best.parts) do
						for madeId in pairs(part.made or {}) do
							best.made[madeId] = true
						end
					end
				end
			end
		end
		if not cut then
			level = level or {}
			memo[depth] = level
			level[id] = best or false
		end
		return best, cut
	end

	function craft(known, depth)
		local reagents = known.recipe.r
		if type(reagents) ~= "table" or #reagents == 0 then
			return nil, nil, false -- a recipe without reagents in the data: its cost is not known, not zero
		end
		local total, parts, cut = 0, {}, false
		for _, reagent in ipairs(reagents) do
			local id, qty = type(reagent) == "table" and reagent[1], type(reagent) == "table" and reagent[2]
			if not (Util.isInteger(id) and type(qty) == "number" and qty >= 1) then
				return nil, nil, cut
			end
			local node, c = unit(id, depth)
			cut = cut or c
			if not node then
				return nil, nil, cut
			end
			total = total + node.cost * qty
			parts[#parts + 1] = node
		end
		return total, parts, cut
	end

	return function(known)
		if known.item then
			making[known.item] = true
		end
		local total, parts = craft(known, LIMITS.depth)
		if known.item then
			making[known.item] = nil
		end
		if not total then
			return nil
		end
		return max(1, Util.round(total)), parts
	end
end

-- What the cost of a row is built on: the items made (`made[id] = true`) and the price entries bought at.
local function walk(parts, made, entries)
	for _, node in ipairs(parts) do
		if node.parts then
			made[node.id] = true
			walk(node.parts, made, entries)
		else
			entries[#entries + 1] = node.entry
		end
	end
end

---------------------------------------------------------------------------------------------------
-- the card

local function percent(share)
	return string.format("%d%%", Util.round(share * 100))
end

local function count(n, one, many)
	return n .. " " .. (n == 1 and one or many)
end

-- "A", "A and B", "A, B and C", each name between `before` and `after`.
local function listed(names, before, after)
	local out = {}
	for i, name in ipairs(names) do
		out[i] = (before or "") .. name .. (after or "")
	end
	if #out <= 1 then
		return out[1] or ""
	end
	return table.concat(out, ", ", 1, #out - 1) .. " and " .. out[#out]
end

local function sellsCell(r)
	local rate = Sell.rateText(r.saleRate)
	local trend = r.trend and "price " .. r.trend or nil
	if rate and trend then
		return rate .. ", " .. trend
	end
	return rate or trend or "-"
end

-- The three groups of the card, in their order, and what the line over each table says after the count.
local GROUPS = {
	{ key = "now", heading = "Sells now", what = " with a price on your realm now: at the lowest listing or just under "
		.. "it, or at the realm's market value when nothing is listed." },
	{ key = "notNow", heading = "Not now", what = " to wait with: cheaper listings are up, or the price is falling. "
		.. "The profit is at the price shown, not at today's listings." },
	{ key = "uncertain", heading = "Uncertain", what = " whose price is a guess: the region's or an old one, a cap "
		.. "because the only listing is far above the usual price, or an item that rarely sells." },
}
-- The usual price is the realm's own (Sell.VALUE_ORDER), or the lowest listing stands in for it.
local REALM_BASIS = { market = true, recent = true, listing = true }
-- The codes of Sell.rule (11.10) this card knows, beside "vendor", "cap" and "stale".
local POST_NOW = { undercut = true, keep = true, near = true, own = true, under = true, value = true }
local NOT_NOW = { wait = "wait", follow = "falling", hold = "falling" } -- with the word the cell shows
local OWN = { keep = true, near = true, own = true, under = true, hold = true } -- the price is the player's listing
local OVER_CAP = { keep = true, near = true, own = true } -- that listing may stand above the advice's cap

-- The age of the usual price a row of the listing advice is built on. The entry that gave TSM's lowest listing
-- gave the usual price too. Otherwise `uses` lists the lowest listing's entry first when there is one, then the
-- usual price's (Sell.item).
local function valueAge(sale)
	if sale.lowSource == "tsm" then
		return sale.lowAge
	end
	local use = type(sale.uses) == "table" and sale.uses[sale.low and 2 or 1]
	return use and use[2] or nil
end

-- What one item of a craft sells for: priced(sale, mine, mineAge) -> { price, group, mark, rarely, own?, noCut? }
-- from the row the listing advice gives for the item (Sell.item, with the player's own listing of it, `mine`,
-- read `mineAge` seconds ago).
--   price   the advice's suggestion, but for three cases. "vendor": what the vendor pays, and no cut comes off
--           it (`noCut`). "under": the player's own listing, which is the one that sells; the advice's price is
--           for a new listing. And the player's own listing above the advice's cap: the advice keeps it, a craft
--           is not counted at a price that far above the usual one, but at the cap, as for anybody else's lone
--           high listing.
--   group   1 sells now: the price stands on a listing (just under the lowest, or the player's own), it is the
--             realm's market value while nothing is listed, or it is what a vendor pays;
--           2 not now: the advice is to wait, or to follow or hold while the price falls;
--           3 uncertain: the item rarely sells, the price is a cap, the price counted is older than Prices.OLD,
--             or it rests on a usual price that is not the realm's own (the region's, or the historical value).
--             A code that is in neither table above goes here too: "cap", "stale" (the lowest listing is too
--             old to go under) and any this file does not know.
--           The age is that of the price counted: the player's own listing, or the usual price. A price just
--           under a listing is never old: the advice does not go under a listing older than a day. Neither is
--           a guess, whose mark says where it is from.
--   mark    what follows the price in the "Sells for" cell: "vendor"; where a guessed price is from, as the
--           Market cell of the listing advice words it; "capped", "old listing" and "old price"; and "wait" or
--           "falling".
local function priced(sale, mine, mineAge)
	local rule, price = sale.rule, sale.suggested
	if rule == "vendor" then
		return { price = sale.vendor, group = 1, mark = " (vendor)", rarely = false, noCut = true }
	end
	if rule == "under" and mine and mine.unit then
		price = mine.unit
	end
	local capped = rule == "cap"
	if OVER_CAP[rule] and sale.cap and price > sale.cap then
		price, capped = sale.cap, true
	end
	local onListing = (rule == "undercut" or OWN[rule]) and not capped
	local guess = not onListing and not REALM_BASIS[sale.valueBasis]
	local age = nil
	if OWN[rule] then
		age = mineAge
	elseif rule ~= "undercut" then
		age = valueAge(sale)
	end
	local old = not guess and type(age) == "number" and age > Prices.OLD
	local rarely = Sell.rateWord(sale.saleRate) == "rarely sells"
	local group = 1
	if rarely or capped or guess or old or not (POST_NOW[rule] or NOT_NOW[rule]) then
		group = 3
	elseif NOT_NOW[rule] then
		group = 2
	end
	local marks = {}
	if guess then
		marks[#marks + 1] = Sell.VALUE_LABEL[sale.valueBasis] or "?"
	end
	if capped then
		marks[#marks + 1] = "capped"
	end
	if rule == "stale" then
		marks[#marks + 1] = "old listing"
	end
	if old then
		marks[#marks + 1] = "old price"
	end
	local mark = #marks > 0 and " (" .. table.concat(marks, ", ") .. ")" or ""
	if NOT_NOW[rule] then
		mark = mark .. ", " .. NOT_NOW[rule]
	end
	return { price = price, group = group, mark = mark, rarely = rarely, own = OWN[rule] or nil }
end

local function missing(ctx, title, what, how)
	return Cards.missing(ctx, title, what, how), {}
end

local function whyNot(ctx, why)
	if why.code == "snapshot" then
		return missing(ctx, "Your professions are not known yet",
			"I have not seen your character yet, so I do not know what you can craft.",
			"Log in with this character so the addon reads its professions, then ask again.")
	elseif why.code == "unknown" then
		return missing(ctx, "Unknown profession", "I do not know a profession called " .. Util.utf8Cut(why.name, 40) .. ".",
			"Use the name shown in the game, for example Blacksmithing.")
	elseif why.code == "unlearned" then
		return missing(ctx, clip("You have not learned " .. why.name, 120),
			"This compares the recipes you know, and you have not learned " .. why.name .. ".",
			#why.have > 0 and clip("Ask about a profession you have: " .. listed(why.have) .. ".", 400)
				or "Learn a crafting profession from a trainer, then open its window once.")
	end
	return missing(ctx, "Nothing to craft",
		why.name and why.name .. " makes no item I know of." or "None of your professions makes an item I know of.",
		"Learn a crafting profession from a trainer, then open its window once.")
end

-- The price sources the shown rows are built on, with the oldest age of each (as the profession card does).
local function addPriceSources(ctx, card, entries, sales)
	local oldest, client = {}, false
	local function use(key, age)
		if key then
			oldest[key] = max(oldest[key] or 0, type(age) == "number" and age or 0)
		end
	end
	for _, e in ipairs(entries) do
		if e.client then
			client = true
		else
			use(Prices.sourceKey(e), e.age)
		end
	end
	for _, sale in ipairs(sales) do
		for _, u in ipairs(sale.uses or {}) do
			use(u[1], u[2])
		end
		-- a figure of the region file beside another source's price, as the sale rate is (Sell.item)
		use(sale.regionAge and Prices.REGION, sale.regionAge)
	end
	for _, key in ipairs(Util.sortedKeys(oldest)) do
		card.sources[#card.sources + 1] = Prices.cardSource("Prices: ", key, oldest[key], ctx.prices)
	end
	if client then
		card.sources[#card.sources + 1] = { name = "Client vendor prices", note = "client price, vendor not confirmed" }
	end
end

-- Craft.profit(ctx, args) -> card, data. args: { profession?, limit? } (3.3).
function Craft.profit(ctx, args)
	local data, now = ctx.data, ctx.now
	if type(data) ~= "table" or type(data.professions) ~= "table" or type(data.items) ~= "table" then
		return missing(ctx, "Game data is not loaded", "I cannot compare recipes without the baked recipe and item tables.",
			"Reload the game so the data addon loads. If that does not help, install AzerothOracle_Data again.")
	end
	local scope, why = Craft.scope(data, ctx.snapshot, args)
	if not scope then
		return whyNot(ctx, why)
	end
	local seen, seenNames, unseenNames = {}, {}, Json.array({})
	for _, line in ipairs(scope.lines) do
		if line.capture then
			seen[#seen + 1] = line
			seenNames[#seenNames + 1] = line.name
		else
			unseenNames[#unseenNames + 1] = line.name
		end
	end
	if #seen == 0 then
		return missing(ctx, "Your recipes are not known yet",
			clip("I have not seen which recipes you know in " .. listed(unseenNames) .. ".", 400),
			clip("Open " .. listed(unseenNames, "your ", " window") .. " once, then ask again.", 400))
	end
	if not Sell.hasTsm(ctx.prices) then
		return missing(ctx, "No TradeSkillMaster prices",
			"I need TradeSkillMaster's prices to know what a crafted item sells for, and I have none here.",
			"Turn on Price files on the helper's settings page, or install TradeSkillMaster with its desktop app.")
	end
	local limit = type(args) == "table" and Util.isInteger(args.limit) and args.limit or LIMITS.rows
	limit = max(1, min(limit, LIMITS.rows))

	-- every wanted recipe: left out, not priced, losing, or a row
	local cannotSell = Sell.unsellable(ctx)
	local costOf = coster(ctx, makersOf(scope.known))
	local own = Sell.own(ctx.snapshot)
	local auctions = type(ctx.snapshot) == "table" and ctx.snapshot.auctions
	local ownAge = type(auctions) == "table" and type(auctions.at) == "number" and max(0, now - auctions.at) or nil
	local sales, prices, nameOf = {}, {}, {}
	for _, line in ipairs(scope.lines) do
		nameOf[line.sl] = line.name
	end
	local rows = {}
	local losing, noReagent, noItem, leftOut, compared = 0, 0, 0, 0, 0
	for _, known in ipairs(scope.known) do
		if known.wanted then
			compared = compared + 1
			if compared % 8 == 0 and ctx.checkpoint then
				ctx.checkpoint()
			end
			if not known.item or cannotSell[known.item] then
				leftOut = leftOut + 1
			else
				local cost, parts = costOf(known)
				local sale = cost and sales[known.item]
				if cost and not sale then
					-- the player's own listing goes with it, so that it is not taken for a competitor's
					sale = Sell.item(ctx, known.item, own[known.item])
					sales[known.item] = sale
					prices[known.item] = (sale.suggested or sale.vendor) and priced(sale, own[known.item], ownAge) or nil
				end
				local at = cost and prices[known.item]
				if not cost then
					noReagent = noReagent + 1
				elseif not at then
					noItem = noItem + 1
				else
					local brings = (at.noCut and at.price or Sell.afterCut(at.price)) * known.qty
					local profit = brings - cost
					if profit > 0 then
						rows[#rows + 1] = { spell = known.spell, name = tostring(known.recipe.n or "Spell " .. known.spell),
							profession = nameOf[known.sl], item = known.item, qty = known.qty, cost = cost, parts = parts,
							sale = sale, at = at, brings = brings, profit = profit }
					else
						losing = losing + 1
					end
				end
			end
		end
	end
	table.sort(rows, function(x, y)
		if x.at.group ~= y.at.group then
			return x.at.group < y.at.group
		end
		if x.profit ~= y.profit then
			return x.profit > y.profit
		end
		return x.spell < y.spell
	end)
	local profitable = #rows
	local inGroup = { 0, 0, 0 }
	for _, r in ipairs(rows) do
		inGroup[r.at.group] = inGroup[r.at.group] + 1
	end
	for i = #rows, limit + 1, -1 do
		rows[i] = nil
	end

	local card = Cards.new(ctx, "price", "Craft to sell")
	card.subtitle = clip(listed(seenNames) .. ": " .. count(compared, "known recipe", "known recipes"), 200)

	local tables, out, anyRarely, ownUsed, anyVendor = { {}, {}, {} }, Json.array({}), false, false, false
	local rowItems = { {}, {}, {} } -- the item each row makes (5.1), table for table
	local madeAll, entries, shownSales, scan = {}, {}, {}, {}
	for i, r in ipairs(rows) do
		local sale, at = r.sale, r.at
		anyRarely = anyRarely or at.rarely
		ownUsed = ownUsed or at.own
		anyVendor = anyVendor or at.noCut
		local made = {}
		local from = #entries
		walk(r.parts, made, entries)
		for j = from + 1, #entries do
			scan[entries[j].id] = true
		end
		scan[r.item] = true
		for id in pairs(made) do
			madeAll[id] = true
		end
		local madeIds = Util.sortedKeys(made)
		shownSales[i] = sale
		local trend = sale.lastDays or sale.trend
		-- a share of what the craft brings, rounded down: 99.9% does not read 100%
		local margin = (r.profit * 100 - r.profit * 100 % r.brings) / r.brings
		local makes = clip((r.qty > 1 and r.qty .. " x " or "") .. sale.name, 120)
		local cells = tables[at.group]
		rowItems[at.group][#cells + 1] = r.item
		cells[#cells + 1] = {
			clip(r.name, 120),
			makes,
			Util.money(r.cost),
			Util.money(at.price) .. (r.qty > 1 and " each" or "") .. at.mark,
			"about " .. Util.money(r.profit) .. " (" .. margin .. "%)",
			sellsCell({ saleRate = sale.saleRate, trend = trend }),
		}
		local item = data.items[r.item]
		Cards.addRef(card, "item", r.item, sale.name, type(item) == "table" and item.q or nil)
		out[i] = { spell = r.spell, name = r.name, profession = r.profession, item = r.item, itemName = sale.name,
			qty = r.qty, cost = r.cost, suggested = at.price, brings = r.brings, profit = r.profit, margin = margin,
			saleRate = sale.saleRate, trend = trend, rarely = at.rarely or nil, made = #madeIds > 0 and madeIds or nil,
			group = GROUPS[at.group].key, rule = sale.rule, valueBasis = sale.valueBasis, low = sale.low,
			lowSource = sale.lowSource, lowAge = sale.lowAge }
	end
	local groups = {}
	for g, group in ipairs(GROUPS) do
		groups[group.key] = inGroup[g]
		local shown = #tables[g]
		if shown > 0 then
			local n = shown == inGroup[g] and count(shown, "recipe", "recipes") or shown .. " of " .. inGroup[g] .. " recipes"
			card.sections[#card.sections + 1] = { heading = group.heading, lines = { n .. group.what },
				table = { columns = COLUMNS, rows = tables[g], items = rowItems[g] } }
		end
	end
	if #rows == 0 then
		card.sections[1] = { lines = { "No recipe you know sells for more than it costs to make at these prices." } }
	end

	local notes = {
		"A comparison at today's prices, not a forecast.",
		"Cost is one craft: each reagent at the cheaper of the vendor's and the auction price, or at what it costs "
			.. "to make with a recipe you know when that is cheaper.",
		"Reagents you already carry count at their price too: using them costs what selling them would bring.",
		"Sells for is the price the listing advice would post one item at. Profit takes off about "
			.. percent(Sell.LIMITS.cut) .. " for the auction house and counts no deposit. Neither is confirmed for "
			.. "this game.",
		"Cooldowns are not known, and neither is how many the market takes.",
	}
	local madeIds = Util.sortedKeys(madeAll)
	if #madeIds > 0 then
		local names = {}
		for i, id in ipairs(madeIds) do
			names[i] = Gear.itemName(data, id)
		end
		notes[#notes + 1] = clip("Counted as made, because that is cheaper than buying: " .. table.concat(names, ", ")
			.. ".", 400)
	end
	local doubted, doubtIds = {}, {}
	for _, e in ipairs(entries) do
		if e.insteadOfVendor and not doubted[e.id] then
			doubted[e.id] = e
			doubtIds[#doubtIds + 1] = e.id
		end
	end
	if #doubtIds > 0 then
		table.sort(doubtIds)
		local names = {}
		for i, id in ipairs(doubtIds) do
			names[i] = Gear.itemName(data, id) .. " (" .. Util.money(doubted[id].unit) .. " against "
				.. Util.money(doubted[id].insteadOfVendor) .. ")"
		end
		notes[#notes + 1] = clip("Counted at the auction price, not the vendor price I have: " .. table.concat(names, ", ")
			.. ". No vendor you visited confirmed that price, and the auction house asks at least twice as much.", 400)
	end
	if anyVendor then
		notes[#notes + 1] = "Marked (vendor): a sale would leave no more than a vendor pays, so the craft is counted "
			.. "at what the vendor pays, with no cut."
	end
	if anyRarely then
		notes[#notes + 1] = "Recipes whose item rarely sells (a sale rate under " .. percent(Sell.LIMITS.sellsSlowly)
			.. ") are under Uncertain, whatever their profit."
	end
	if profitable > #rows then
		notes[#notes + 1] = "The card shows " .. #rows .. " of the " .. profitable
			.. " recipes that would make a profit."
	end
	if losing > 0 then
		notes[#notes + 1] = count(losing, "known recipe costs at least as much to make as it brings.",
			"known recipes cost at least as much to make as they bring.")
	end
	if noReagent > 0 or noItem > 0 then
		notes[#notes + 1] = "Not compared: recipes with a reagent I have no price for (" .. noReagent
			.. "), and recipes whose item TradeSkillMaster has no price for (" .. noItem .. ")."
	end
	if leftOut > 0 then
		notes[#notes + 1] = "Left out: recipes that make nothing I know can be sold (" .. leftOut .. ")."
	end
	notes[#notes + 1] = "I cannot see whether a crafted item binds to you: such an item cannot be sold, whatever "
		.. "this card says."
	card.sections[#card.sections + 1] = { heading = "Notes", lines = notes }

	local scanIds = Util.sortedKeys(scan)
	if #scanIds > 0 then
		local items = {}
		for i = 1, min(#scanIds, 80) do
			items[i] = scanIds[i]
		end
		card.actions[1] = { type = "scan", label = "Scan these prices", data = { items = items } }
	end

	local ds = Cards.dataSource(ctx)
	if ds then
		card.sources[#card.sources + 1] = ds
	end
	addPriceSources(ctx, card, entries, shownSales)
	if ownUsed then
		card.sources[#card.sources + 1] = { name = "Your auctions", note = "Read at the auction house", age = ownAge }
	end
	local professions, oldest = Json.array({}), nil
	for i, line in ipairs(seen) do
		local cap = line.capture
		local n = 0
		for _, known in ipairs(scope.known) do
			if known.sl == line.sl then
				n = n + 1
			end
		end
		professions[i] = { skillLine = line.sl, name = line.name, known = n, at = cap.at }
		local age = type(cap.at) == "number" and max(0, now - cap.at) or nil
		if age and (not oldest or age > oldest) then
			oldest = age
		end
		if cap.partial then
			card.warnings[#card.warnings + 1] = clip("Your " .. line.name .. " window showed only part of your recipes "
				.. "when it was read: the ones it hid are missing here.", 300)
		end
		if age and age > LIMITS.staleRecipes then
			card.warnings[#card.warnings + 1] = clip("Your " .. line.name .. " recipes were read more than 7 days ago. "
				.. "Open your " .. line.name .. " window to refresh them.", 300)
		end
	end
	card.sources[#card.sources + 1] = { name = "Profession window capture", age = oldest }
	for _, name in ipairs(unseenNames) do
		card.warnings[#card.warnings + 1] = clip("Open your " .. name .. " window once, so I can see which recipes "
			.. "you know.", 300)
	end
	for i = #card.warnings, 21, -1 do
		card.warnings[i] = nil
	end

	return card, { rows = out, groups = groups, profitable = profitable, losing = losing,
		noPrice = { reagent = noReagent, item = noItem }, leftOut = leftOut, professions = professions,
		unseen = unseenNames }
end
