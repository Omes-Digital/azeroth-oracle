-- The core side of the fix pass after the review of the whole stack (C1 to C8). Each block began as the
-- reviewer's probe (review-stack/core/probes) and failed before the fix. Made-up prices throughout.
local helper = require("tests.lua.helper")

local NOW = helper.NOW
local H, D = 3600, 86400

local ns = helper.loadAddon()
local data = helper.dataMini()

local function route(text, d)
	local r = ns.Parser.parse(text, d == nil and data or d)
	if r.unknown then
		return "unknown"
	end
	return r.tool .. " " .. helper.canon(ns, r.args)
end

local function rowsOf(card)
	local out = {}
	for _, s in ipairs(card.sections) do
		if s.table then
			for _, r in ipairs(s.table.rows) do
				out[#out + 1] = table.concat(r, " | ")
			end
		end
	end
	return out
end

-- The reviewer's book (q1_book.lua): one made-up price book that every tool is asked about.
local function reviewBook()
	return { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance", items = {
		{ id = 2840, source = "scan", unit = 90, at = NOW - 2 * H, qty = 50, book = { { unit = 90, qty = 50 } } },
		{ id = 2840, source = "tsm", basis = "min", unit = 100, at = NOW - 60,
			tsm = { market = 110, historical = 105, saleRate = 300 } },
		{ id = 2840, source = "auctionator", unit = 95, at = NOW - H },
		{ id = 2851, source = "tsm", basis = "min", unit = 1000, at = NOW - 60,
			tsm = { market = 1100, historical = 900, recent = 1050, saleRate = 300 } },
		{ id = 2880, source = "tsm", basis = "min", unit = 150, at = NOW - 60, tsm = { market = 150 } },
		{ id = 2880, source = "scan", unit = 400, at = NOW - 10 * D },
		{ id = 2844, source = "tsm", basis = "min", unit = 5000, at = NOW - 60, tsm = { market = 5000, saleRate = 300 } },
	} }
end

local function reviewSnapshot()
	local snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
	table.insert(snap.recipes.bySkillLine[1].known, { spell = 2737, difficulty = "yellow", grey = 120, skillUps = 1 })
	snap.auctions = { at = NOW - 600, items = {
		{ id = 2851, unit = 1001, count = 1, timeLeft = 40000 },
		{ id = 2840, unit = 120, count = 20, timeLeft = 40000 },
	} }
	snap.bags.items[#snap.bags.items + 1] = { id = 2851, count = 3 }
	return snap
end

local function run(name, args, book, snap)
	local ctx = helper.ctx(ns, { data = data, snapshot = snap or reviewSnapshot(), prices = book or reviewBook() })
	return ns.Registry.run(ctx, name, ns.Json.object(args or {}))
end

describe("C1: Prices.market keeps the 7-day rule", function()
	it("a fresh TSM listing beats a scan 10 days old, and the client vendor price stands", function()
		local book = reviewBook()
		local market = ns.Prices.market(book, 2880, NOW)
		assert.are.equal("tsm", market.source)
		assert.are.equal(150, market.unit)
		assert.are.equal(60, market.age)
		local best = ns.Prices.best(book, data, 2880, NOW)
		assert.are.equal("vendor", best.source)
		local _, out = run("craft_profit", {})
		local text = helper.cardText((run("craft_profit", {})))
		assert.is_nil(text:find("Weak Flux (4s 00c against 1s 00c)", 1, true))
		assert.is_table(out)
	end)
end)

describe("C2 and C5: Sell.rule over the reviewer's grid", function()
	it("never says go down beside a price above the player's own, nor to a floor above the usual price", function()
		local Sell = ns.Sell
		local list = { false, 300, 650, 699, 700, 701, 900, 999, 1000, 1001, 1200, 1499, 1500, 1501, 2000 }
		local seen, n = {}, 0
		local function flag(key)
			seen[key] = (seen[key] or 0) + 1
		end
		for _, post in ipairs({ false, true }) do
			for _, standIn in ipairs({ false, true }) do
				for _, yours in ipairs(list) do
					for _, low in ipairs(list) do
						for _, src in ipairs({ "scan", "tsm", "auctionator" }) do
							for _, age in ipairs({ 0, 2 * D }) do
								for _, trend in ipairs({ false, "falling", "rising", "steady" }) do
									for _, vsell in ipairs({ false, 100, 660, 900, 1400 }) do
										for _, rate in ipairs({ false, 20 }) do
											local val = standIn and (low or nil) or 1000
											if val then
												local fl, cap = Sell.limits(val, vsell or nil)
												local a = Sell.rule({ yours = yours or nil, low = low or nil, lowSource = src,
													lowAge = age, value = val, standIn = standIn or nil, floor = fl, cap = cap,
													vendor = vsell or nil, saleRate = rate or nil, trend = trend or nil,
													post = post or nil })
												n = n + 1
												if not Sell.DO[a.code] then
													flag("no Do word")
												end
												if a.code == "vendor" then
													if a.leaves > vsell then
														flag("vendor answer leaves more")
													end
												else
													local y = yours or nil
													if a.price > cap and not (a.code == "keep" or a.code == "near" or a.code == "own") then
														flag("price above cap")
													end
													if vsell and Sell.afterCut(a.price) <= vsell then
														flag("vendor beats a suggestion")
													end
													if y and (a.reason:find("go down") or a.reason:find("under the lowest"))
														and a.price > y then
														flag("go down above own")
													end
													if a.code == "follow" and a.price > val then
														flag("follow above the usual price")
													end
													if a.code == "follow" and a.price ~= fl then
														flag("follow not at floor")
													end
													if post and a.code == "keep" then
														flag("keep on post")
													end
													if a.price < 1 or a.price ~= math.floor(a.price) then
														flag("price not whole")
													end
												end
											end
										end
									end
								end
							end
						end
					end
				end
			end
		end
		assert.are.equal(216000, n)
		assert.are.same({}, seen)
	end)

	it("C2: more to post beside an own listing at the floor of a falling price goes at the player's price", function()
		local fl, cap = ns.Sell.limits(1000, nil)
		local a = ns.Sell.rule({ post = true, yours = 650, low = 300, lowSource = "scan", lowAge = 0, value = 1000,
			floor = fl, cap = cap, trend = "falling" })
		assert.are.equal("own", a.code)
		assert.are.equal(650, a.price)
		assert.are.equal("The price is falling and your listing is under the floor already: post beside it at the same "
			.. "price.", a.reason)
		-- the bags card of the reviewer's q3 probe: Post at 6s 50c, the same as the auctions card keeps
		local snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
		snap.auctions = { at = NOW - 600, items = { { id = 2851, unit = 650, count = 1, timeLeft = 40000 } } }
		snap.bags.items[#snap.bags.items + 1] = { id = 2851, count = 3 }
		local book = { v = 1, at = NOW, items = {
			{ id = 2851, source = "scan", unit = 300, at = NOW - 600 },
			{ id = 2851, source = "tsm", basis = "market", unit = 1000, at = NOW - 60,
				tsm = { market = 1000, recent = 800, saleRate = 300 } },
		} }
		local bags = table.concat(rowsOf((run("sell_advice", { scope = "bags" }, book, snap))), "\n")
		assert.truthy(bags:find("Copper Chain Belt | 3 | Post at 6s 50c", 1, true), bags)
		assert.is_nil(bags:find("go down", 1, true))
	end)

	it("C5: a falling price under a floor the vendor price raised gives vendor, not follow", function()
		local fl, cap = ns.Sell.limits(1000, 1400)
		assert.is_true(fl > 1000)
		local a = ns.Sell.rule({ low = 300, lowSource = "scan", lowAge = 0, value = 1000, floor = fl, cap = cap,
			vendor = 1400, trend = "falling" })
		assert.are.equal("vendor", a.code)
		assert.are.equal(1400, a.vendor)
		assert.are.equal(300, a.listed)
		assert.is_true(a.leaves <= 1400)
		assert.is_nil(a.price)
	end)
end)

describe("C6: one rule for the lowest listing", function()
	it("Prices.best and Sell.values pick the same listing: the newer, a scan within the hour on a tie", function()
		local cases = 0
		for _, scanAge in ipairs({ 0, 30 * 60, H, H + 1, 2 * H, 3 * D, 10 * D }) do
			for _, tsmAge in ipairs({ 60, 30 * 60, 2 * H, 3 * D, 10 * D }) do
				local book = { v = 1, at = NOW, items = {
					{ id = 2840, source = "scan", unit = 90, at = NOW - scanAge },
					{ id = 2840, source = "tsm", basis = "min", unit = 100, at = NOW - tsmAge, tsm = { market = 110 } },
				} }
				local best = ns.Prices.best(book, nil, 2840, NOW)
				local v = ns.Sell.values(book, 2840, NOW)
				assert.are.equal(best.unit, v.low, scanAge .. "/" .. tsmAge)
				assert.are.equal(best.source, v.lowSource, scanAge .. "/" .. tsmAge)
				local want = (scanAge <= H or scanAge <= tsmAge) and 90 or 100
				assert.are.equal(want, best.unit, scanAge .. "/" .. tsmAge)
				cases = cases + 1
			end
		end
		assert.are.equal(35, cases)
	end)

	it("the reviewer's book: price_check and sell_advice name the same lowest listing of Copper Bar", function()
		local price = table.concat(rowsOf((run("price_check", { items = { "Copper Bar" } }))), "\n")
		assert.truthy(price:find("Copper Bar (2840) | 1s 00c | tsm", 1, true), price)
		local sell = table.concat(rowsOf((run("sell_advice", { items = { "Copper Bar" } }))), "\n")
		assert.truthy(sell:find("| 1s 00c (TSM) |", 1, true), sell)
	end)
end)

describe("C7: the price file counts as used only when its entry is returned", function()
	it("a card that shows only a vendor price has no credit line and no old-file warning", function()
		local book = { v = 1, at = NOW, public = { region = "eu", realm = "normal", faction = "Horde" }, items = {
			{ id = 2880, source = "tsm", basis = "min", unit = 150, at = NOW - 3 * D,
				tsm = { from = "public", market = 150 } },
		} }
		local card = ns.Registry.run(helper.ctx(ns, { data = data, prices = book }), "price_check",
			ns.Json.object({ items = { "weak flux" } }))
		assert.truthy(rowsOf(card)[1]:find("| vendor |", 1, true))
		for _, s in ipairs(card.sources) do
			assert.are_not.equal(ns.Prices.CREDIT, s.name)
		end
		assert.are.same({}, card.warnings)
		-- the file's entry returned: the credit and the warning are there
		book.items[1].unit = 50
		card = ns.Registry.run(helper.ctx(ns, { data = data, prices = book }), "price_check",
			ns.Json.object({ items = { "weak flux" } }))
		local credit = false
		for _, s in ipairs(card.sources) do
			credit = credit or s.name == ns.Prices.CREDIT
		end
		assert.is_true(credit)
		assert.are.equal(1, #card.warnings)
	end)
end)

describe("C3: the items of a listing question lose the words around them", function()
	it("gives the item the reviewer's texts name", function()
		assert.are.equal('sell_advice {"items":["copper bar"]}', route("what can i sell copper bar for on the ah"))
		assert.are.equal('sell_advice {"items":["copper bar"]}', route("what should i sell copper bar for on the ah"))
		assert.are.equal('sell_advice {"items":["copper bar"]}',
			route("what can i sell copper bar for at the auction house"))
		assert.are.equal('sell_advice {"items":["copper bar"]}', route("what can i sell in my bags copper bar"))
		local craft = route("what should i sell or craft")
		assert.is_true(craft == 'craft_profit {}' or craft == 'sell_advice {"scope":"bags"}', craft)
	end)

	it("appending filler changes no fixture text's arguments", function()
		local cases = helper.readJson(ns, "tests/fixtures/parser-cases.json")
		local checked = 0
		for _, c in ipairs(cases) do
			local base = route(c.text)
			if base:find("^sell_advice") or base:find("^price_check") then
				for _, tail in ipairs({ " on the ah", " right now", " please", " today", " at the auction house" }) do
					assert.are.equal(base, route(c.text .. tail), c.text .. tail)
					checked = checked + 1
				end
			end
		end
		assert.is_true(checked >= 200, checked)
	end)
end)

describe("C4: an item link reads as its name", function()
	it("in the parser, so the game and the helper read the same", function()
		assert.are.equal('price_check {"items":["copper bar"]}',
			route("how much is |cff1eff00|Hitem:2840::::|h[Copper Bar]|h|r"))
		assert.are.equal('sell_advice {"items":["copper bar","tin bar"]}',
			route("sell price |cffffffff|Hitem:2840::::::::60:::::|h[Copper Bar]|h|r and "
				.. "|cffffffff|Hitem:3576::::|h[Tin Bar]|h|r"))
	end)
end)

describe("C8: routes", function()
	-- made-up data: the mini data with the professions and item names the texts need
	local function namedData()
		local d = helper.dataMini()
		d.professions[356] = { name = "Fishing", recipes = {} }
		d.professions[393] = { name = "Skinning", recipes = {} }
		d.professions[185] = { name = "Cooking", recipes = {} }
		d.items[990001] = { n = "Primitive Fishing Pole", sell = 1, buy = 5, vs = 1, q = 1 }
		d.items[990002] = { n = "Keen Skinning Knife", sell = 1, buy = 5, vs = 1, q = 1 }
		d.items[990003] = { n = "Archery Training Gloves", sell = 1, buy = 5, vs = 1, q = 1 }
		d.items[990004] = { n = "Goblin Mining Helmet", sell = 1, buy = 5, vs = 1, q = 1 }
		return d
	end

	it("a profession or training word inside a baked item name does not count as that word", function()
		local d = namedData()
		assert.are.equal('sell_advice {"items":["fishing pole"]}', route("is my fishing pole worth selling", d))
		assert.are.equal('sell_advice {"items":["skinning knife"]}', route("is my skinning knife worth selling", d))
		assert.are.equal('sell_advice {"items":["mining helmet"]}', route("sell my mining helmet from my bags", d))
		assert.are.equal('sell_advice {"items":["training gloves"]}', route("are my training gloves worth selling", d))
		-- the word itself still counts
		assert.are.equal('profession_plan {"profession":"Fishing"}', route("fishing", d))
		assert.are.equal('profession_plan {"profession":"Fishing","target":150}', route("level fishing to 150", d))
		assert.are.equal('profession_plan {"profession":"Mining"}', route("mining", d))
		assert.are.equal('spells_to_train {}', route("what should i train", d))
		-- a name the data does not hold is no name: without data the word counts
		assert.are.equal('profession_plan {"profession":"Mining"}', route("sell my mining helmet from my bags"))
	end)

	it("builds the index of such names once per data, bounded", function()
		local d = namedData()
		local index = ns.Parser.itemWordIndex(d)
		assert.are.equal(index, ns.Parser.itemWordIndex(d))
		assert.is_true(index.phrases["fishing pole"])
		assert.is_true(index.phrases["skinning knife"])
		assert.is_true(index.phrases["training gloves"])
		assert.is_true(index.count <= ns.Parser.ITEM_WORD_LIMIT)
	end)

	it("the strong 'ends in for' start allows filler after for", function()
		for _, tail in ipairs({ "please", "today", "on the ah", "right now" }) do
			assert.are.equal('sell_advice {"items":["mining pick"]}', route("what should I list my mining pick for " .. tail))
		end
		assert.are.equal('sell_advice {"items":["old gear"]}', route("what should I sell my old gear for on the ah"))
	end)

	it("the new routes", function()
		assert.are.equal('sell_advice {"items":["copper bar"]}', route("how much should i list copper bar for"))
		assert.are.equal('sell_advice {"scope":"bags"}', route("how much are my bags worth"))
		assert.are.equal('sell_advice {"scope":"bags"}', route("what's in my bags worth"))
		assert.are.equal("sell_advice {}", route("who is undercutting me"))
		assert.are.equal("sell_advice {}", route("what should i do with my auctions"))
		assert.are.equal("character_snapshot {}", route("how much gold do i have"))
		assert.are.equal("character_snapshot {}", route("what's in my bags"))
	end)
end)
