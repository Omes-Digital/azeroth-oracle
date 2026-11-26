local _, ns = ...
ns.Sell = ns.Sell or {}
local Sell = ns.Sell
local Util = ns.Util
local Json = ns.Json
local Cards = ns.Cards
local Prices = ns.Prices
local Gear = ns.Gear

-- Listing advice (contract 11.10): what to list an item for, from the market prices in the price book (5.3),
-- TradeSkillMaster's numbers first, and the player's own auctions (the snapshot part `auctions`, 5.2). Advice only:
-- nothing here posts, cancels or changes a price. Every amount is copper per single item. Amounts above 2^53
-- copper are not exact (they are numbers, as everywhere in the addon); no price in the game comes near that.
--
-- Four layers:
--   Sell.LIMITS   every threshold, in one table. They are this project's choices, not TradeSkillMaster's;
--   Sell.rule     plain values in, a suggestion and a reason out;
--   Sell.DO       the one place where a code of the rule becomes the word of the "Do" column;
--   COLUMNS       the card's tables, a list of columns each.
--
-- Two scopes: the player's auctions (or named items), and the bags (Sell.advise with `scope = "bags"`): what the
-- character carries, ranked by what it would bring.

local floor, max, min = math.floor, math.max, math.min
local format = string.format

local clip = Gear.clip

Sell.LIMITS = {
	floorShare = 0.70, -- never suggest less than this share of the usual price
	capShare = 1.50, -- never suggest more than this share of it
	cut = 0.05, -- what the auction house keeps of a sale. Unverified on Forever (contract 14).
	undercut = 1, -- copper under the lowest listing
	-- an own price this many copper above a lowest listing that TSM or Auctionator reports is taken for the same
	-- listing: they round a stack's price their own way. A price the addon scanned itself is exact and gets none.
	near = 1,
	regionGap = 0.50, -- a suggestion this far above the region's sale price gets a line
	lowFresh = 86400, -- a lowest listing read or asked longer ago than this is not gone under
	staleAuctions = 86400, -- own auctions read longer ago than this get a warning
	showAge = 86400, -- a TSM price asked longer ago than this shows when it was asked
	endsSoon = 1800, -- an own listing with fewer seconds left than this gets a line
	maxItems = 50, -- items of one card when none is named
	maxRows = 50, -- rows of the advice table
	maxNotes = 40, -- per-item lines under the tables
	maxNamed = 5, -- item names in "no price for ..."
	sellsWell = 0.40, -- a sale rate from here up reads "sells well"
	sells = 0.15, -- from here up "sells"
	sellsSlowly = 0.05, -- from here up "sells slowly", under it "rarely sells"
	rising = 1.15, -- a price at this share of the older one or more is rising
	falling = 0.85, -- at this share or less it is falling
	bagRows = 20, -- rows of the bags card
}
local LIMITS = Sell.LIMITS

-- The usual price of an item: the first of these fields of an entry's `tsm` table (5.3), with the word the Market
-- cell shows for it.
Sell.VALUE_ORDER = { "market", "recent", "historical", "regionMarket", "regionSale" }
local VALUE_LABEL = {
	market = "market",
	recent = "recent",
	historical = "historical",
	regionMarket = "region",
	regionSale = "region sale",
	listing = "lowest listing", -- no usual price is known: the lowest listing stands in for it
}

-- Sources whose unit is the lowest listing as the addon itself read it (`synthetic` stands in for `scan` in
-- fixtures, as in Prices).
local SCAN_SOURCES = { "scan", "synthetic" }

-- Sources that may show the player's own listing a copper off (LIMITS.near).
local ROUNDED = { tsm = true, auctionator = true }

local NO_PRICE = "No price is known for it."
local PER_ITEM = "All prices are for one item, not for a stack."
local RARELY = " It rarely sells: a listing may run out unsold."

local function amount(v)
	return type(v) == "number" and v == v and v >= 1 and v < math.huge and v or nil
end

local function percent(share)
	return format("%d%%", Util.round(share * 100))
end

---------------------------------------------------------------------------------------------------
-- how well it sells, and where the price is going

-- A share of LIMITS in thousandths or hundredths, as a whole number: the comparisons below are then exact.
local function parts(share, of)
	return Util.round(share * of)
end

local function rate(v)
	return type(v) == "number" and v == v and v >= 0 and v < math.huge and v or nil
end

-- Sell.rateWord(saleRate) -> the word for a sale rate in thousandths (5.3), nil without one.
function Sell.rateWord(saleRate)
	local r = rate(saleRate)
	if not r then
		return nil
	end
	if r >= parts(LIMITS.sellsWell, 1000) then
		return "sells well"
	elseif r >= parts(LIMITS.sells, 1000) then
		return "sells"
	elseif r >= parts(LIMITS.sellsSlowly, 1000) then
		return "sells slowly"
	end
	return "rarely sells"
end

local function rarely(saleRate)
	local r = rate(saleRate)
	return r ~= nil and r < parts(LIMITS.sellsSlowly, 1000)
end

-- The word and the percentage: "sells well (45%)". The percentage is rounded down, as the word is decided on the
-- thousandths: 4.9% reads "rarely sells (4%)" and never "(5%)", which would be the next word's number.
function Sell.rateText(saleRate)
	local word = Sell.rateWord(saleRate)
	if not word then
		return nil
	end
	local pct = floor(saleRate / 10)
	return word .. " (" .. ((pct == 0 and saleRate > 0) and "under 1" or tostring(pct)) .. "%)"
end

-- Sell.trend(price, older) -> "rising" | "falling" | "steady", nil without both.
function Sell.trend(price, older)
	price, older = amount(price), amount(older)
	if not (price and older) then
		return nil
	end
	if price * 100 >= older * parts(LIMITS.rising, 100) then
		return "rising"
	elseif price * 100 <= older * parts(LIMITS.falling, 100) then
		return "falling"
	end
	return "steady"
end

-- One word with the two numbers: "rising (11s 50c against 10s 00c)".
function Sell.trendText(price, older)
	local word = Sell.trend(price, older)
	return word and word .. " (" .. Util.money(price) .. " against " .. Util.money(older) .. ")" or nil
end

-- TSM's figure of how many sell in the region, in thousandths a day (5.3). The file does not say what it is
-- counted over, so it is shown as it is and no quantity is suggested from it.
function Sell.soldText(soldPerDay)
	local n = rate(soldPerDay)
	if not n then
		return nil
	end
	local tenths = Util.round(n / 100)
	if tenths < 1 then
		return "less than 0.1 sold a day"
	elseif tenths >= 100 then
		return "about " .. Util.round(n / 1000) .. " sold a day"
	end
	local whole = floor(tenths / 10)
	local rest = tenths - whole * 10
	return "about " .. whole .. (rest > 0 and "." .. rest or "") .. " sold a day"
end

---------------------------------------------------------------------------------------------------
-- the rule

-- What a sale at `price` leaves when the auction house keeps LIMITS.cut, rounded down. Whole-number arithmetic,
-- so that 20 copper leaves 19 on every machine.
function Sell.afterCut(price)
	local keep = Util.round((1 - LIMITS.cut) * 100)
	local n = price * keep
	return (n - n % 100) / 100
end

-- The lowest price at which a sale leaves more than a vendor pays.
local function vendorFloor(sell)
	if not amount(sell) then
		return 0
	end
	local p = floor(sell / (1 - LIMITS.cut)) + 1
	while Sell.afterCut(p) <= sell do
		p = p + 1
	end
	while p > 1 and Sell.afterCut(p - 1) > sell do
		p = p - 1
	end
	return p
end

-- Sell.limits(value, vendorSell) -> floor, cap. The floor is the larger of 70% of the value and the price at
-- which selling beats the vendor after the cut; the cap is 150% of the value and never under the floor.
function Sell.limits(value, vendorSell)
	local low = max(1, Util.round(value * LIMITS.floorShare), vendorFloor(vendorSell))
	return low, max(low, Util.round(value * LIMITS.capShare))
end

-- `stale`: the lowest listing was read or asked more than LIMITS.lowFresh ago.
local function decide(v, value, yours, low, lowest, cap, stale)
	if yours and low and yours <= low then
		if yours < lowest then
			return { price = value, code = "under", reason = "Yours is the lowest and well under the usual price: a new "
				.. "listing could aim at the usual price." }
		end
		local upper = min(value, cap)
		if v.trend == "rising" and upper > yours then
			return { price = yours, code = "keep", upper = upper, reason = "Yours is the lowest listing and the price "
				.. "is rising: a higher price may hold, up to " .. Util.money(upper) .. "." }
		end
		return { price = yours, code = "keep", reason = "Yours is the lowest listing: keep it." }
	end
	if yours and low and yours <= low + (ROUNDED[v.lowSource] and LIMITS.near or 0) then
		local gap = "The lowest listing is " .. Util.money(yours - low) .. " under yours: usually your own, rounded. "
		if yours >= lowest then
			return { price = yours, code = "near", reason = gap .. "Keep it, and check at the auction house if unsure." }
		end
		return { price = value, code = "under", reason = gap .. "A new listing could aim at the usual price." }
	end
	if not low then
		return { price = value, code = "value", reason = "No other listing is known: post at the usual price." }
	end
	if stale then
		local old = "The lowest listing known is " .. Util.age(v.lowAge) .. " old"
		if v.standIn then
			return { price = low, code = "stale", reason = old .. " and no usual price is known: post at that price, not "
				.. "under it." }
		end
		return { price = value, code = "stale", reason = old .. ", too old to go under: post at the usual price." }
	end
	if low < lowest then
		if v.trend == "falling" then
			if yours and yours <= lowest then
				-- going "down to the floor" would raise this listing
				return { price = yours, code = "hold", reason = "The price is falling and yours is "
					.. (yours < lowest and "under" or "at") .. " the floor already: keep it, and go no lower." }
			end
			local vendor = amount(v.vendor)
			if vendor and lowest > value then
				-- the vendor price raised the floor above the usual price: "go down" would name a price above it,
				-- and the falling listings already leave no more than the vendor pays
				local leaves = Sell.afterCut(low)
				return { code = "vendor", vendor = vendor, listed = low, leaves = leaves, reason = "The price is "
					.. "falling and the cheap listings leave no more than a vendor pays: sell to a vendor. A sale at "
					.. Util.money(low) .. " would leave about " .. Util.money(leaves) .. "." }
			end
			return { price = lowest, code = "follow", reason = "The price is falling: go down with it to the floor, "
				.. Util.money(lowest) .. ", and no lower." }
		end
		return { price = value, code = "wait", reason = "The cheap listings are far below the usual price and will "
			.. "sell first: wait, or post at the usual price." }
	end
	if low <= cap then
		local price = low - LIMITS.undercut
		if price >= lowest then
			return { price = price, code = "undercut", reason = LIMITS.undercut .. "c under the lowest listing." }
		end
		return { price = lowest, code = "undercut",
			reason = "The lowest listing is at the floor: match it, do not go under." }
	end
	if cap > Util.round(value * LIMITS.capShare) then -- a vendor price lifted the floor, and the cap with it
		return { price = cap, code = "cap", reason = "The lowest listing is far above the usual price: post at "
			.. "the floor." }
	end
	return { price = cap, code = "cap", reason = "The lowest listing is far above the usual price: post at "
		.. percent(LIMITS.capShare) .. " of it." }
end

-- Sell.rule({ yours?, low?, lowSource?, lowAge?, value, standIn?, floor, cap, vendor?, saleRate?, trend?, post? })
-- -> { price, code, reason, upper?, slow? } | nil (no value: no advice).
--   yours  the player's own lowest buyout     low    the lowest listing known
--   value  the usual price                    floor, cap  from Sell.limits
--   vendor what a vendor pays                 lowSource   the price book source `low` is from
--   saleRate  in thousandths (5.3)            trend  "rising" | "falling" | "steady"
--   lowAge how long ago `low` was read or asked, in seconds
--   standIn   `value` is the lowest listing itself: no usual price is known
--   post   the advice is for more of the item to list beside `yours` (the bags card), not for that listing
-- In this order:
--   1 the player's own listing is the lowest: keep it when it is at or above the floor (`keep`), and with a rising
--     price name the usual price (never above the cap) as the `upper` figure a higher price may reach; under the
--     floor the usual price is the figure a new listing could aim at (`under`);
--   1a the lowest listing is from TSM or Auctionator and no more than LIMITS.near copper under the player's own:
--     that usually is the player's own listing, rounded. Keep it and say what the gap is (`near`); under the
--     floor as in 1 (`under`). A lowest listing from the addon's own scan, or of no known source, is exact: a
--     copper under the player's is a competitor and goes on to 3 to 5;
--   2 no lowest listing known: the value (`value`);
--   2a the lowest listing is older than LIMITS.lowFresh: it is not gone under. The value (`stale`), or with
--     `standIn` that listing's own price;
--   3 the lowest listing under the floor: with a falling price go down to the floor (`follow`), or keep an own
--     listing that is at or under the floor already (`hold`): the reason never says "go down" beside a price above
--     the player's own. When a vendor price raised the floor above the usual price, a falling price gives
--     `vendor` instead of `follow`: never "go down" to a price above the usual one. Without a falling price the
--     value, and wait (`wait`);
--   4 between the floor and the cap: just under it, never below the floor (`undercut`);
--   5 above the cap: the cap (`cap`).
-- Then the vendor: when a sale at that price would leave no more than a vendor pays, the answer is
-- { code = "vendor", vendor, listed, leaves, reason } and has no price.
-- With `post`, where 1 or 1a would keep the player's own listing the answer is that listing's price (`own`): more
-- of the item goes beside it, never under it. Where the own listing is under the floor the value (`value`). Where
-- 3 would hold it (a falling price, the listing at or under the floor already) that listing's price too (`own`):
-- post beside it at the same price. Every other case (2, 2a, 3 for a listing above the floor, 4, 5) is decided as
-- for an item that is not listed.
-- An item that rarely sells gets `slow` and a sentence more in the reason, whatever the case.
function Sell.rule(v)
	if type(v) ~= "table" then
		return nil
	end
	local value, yours, low = amount(v.value), amount(v.yours), amount(v.low)
	if not value then
		return nil
	end
	local lowest, cap = amount(v.floor), amount(v.cap)
	if not (lowest and cap) then
		lowest, cap = Sell.limits(value, nil)
	end
	local stale = low ~= nil and type(v.lowAge) == "number" and v.lowAge > LIMITS.lowFresh
	local out
	if v.post and yours then
		local mine = decide(v, value, yours, low, lowest, cap, stale)
		if mine.code == "keep" then
			out = { price = yours, code = "own", reason = "The lowest listing is your own: post at the same price." }
		elseif mine.code == "near" then
			out = { price = yours, code = "own", reason = "The lowest listing is " .. Util.money(yours - low)
				.. " under yours: usually your own, rounded. Post at your own price." }
		elseif mine.code == "under" then
			out = { price = value, code = "value", reason = "The lowest listing is your own, well under the usual "
				.. "price: post at the usual price." }
		elseif mine.code == "hold" then
			out = { price = yours, code = "own", reason = "The price is falling and your listing is "
				.. (yours < lowest and "under" or "at") .. " the floor already: post beside it at the same price." }
		end
		yours = nil
	end
	out = out or decide(v, value, yours, low, lowest, cap, stale)
	local vendor = amount(v.vendor)
	if vendor and out.code ~= "vendor" then
		local leaves = Sell.afterCut(out.price)
		if leaves <= vendor then
			out = { code = "vendor", vendor = vendor, listed = out.price, leaves = leaves, reason = "Sell to a vendor: "
				.. "a sale at " .. Util.money(out.price) .. " would leave about " .. Util.money(leaves) .. "." }
		end
	end
	if rarely(v.saleRate) then
		out.slow = true
		out.reason = out.reason .. RARELY
	end
	return out
end

-- The one place where a code of Sell.rule becomes the word of the "Do" column. A new code of the rule gets its
-- word here and nowhere else. The codes of the rows for a dearer listing of an item (`dearer`, `nobuyout`,
-- `noprice`) have no word: nothing is advised for them.
Sell.DO = {
	keep = "Keep",
	near = "Keep",
	under = "Keep",
	value = "Repost",
	undercut = "Repost",
	cap = "Repost",
	follow = "Repost",
	stale = "Repost",
	own = "Repost",
	hold = "Keep",
	wait = "Wait",
	vendor = "Vendor",
}

-- Rows that need a change come first: by the first word of the "Do" cell.
local DO_RANK = { Repost = 1, Post = 1, Vendor = 1, Wait = 2, Keep = 3 }

-- Sell.doText(code, price, listed, yours) -> the "Do" cell, nil for a code without a word. "Repost" carries the
-- price; it reads "Post at" for an item the player has not listed, and "Keep" when the listing has that price.
function Sell.doText(code, price, listed, yours)
	local word = code and Sell.DO[code]
	if word ~= "Repost" then
		return word
	end
	if listed and yours and yours == price then
		return Sell.DO.keep
	end
	return (listed and "Repost at " or "Post at ") .. Util.money(price)
end

---------------------------------------------------------------------------------------------------
-- plain values out of the price book and the snapshot

-- Sell.values(book, id, now) -> what the price book knows of an item for the rule; empty when it knows nothing.
-- The lowest listing is the first of: the player's own scan and TSM's lowest listing, by the one rule of
-- Prices.scanFirst (the newer, a scan within the hour on a tie), then the other, then Auctionator's listing. As in
-- Prices, one asked or read more than Prices.OLD ago ranks behind every one that is not. The usual price (`value`)
-- is TSM's alone.
--   tsm, tsmAge              the book has a `tsm` entry, and its age
--   low, lowSource, lowAge   the lowest listing; lowFile when it is from a price file; lowKey for Prices.cardSource
--   value, valueBasis        the usual price and the field it is from; valueSource, valueAge: where from, how old
--   market, recent, historical, regionMarket, regionHistorical, regionSale, avgSell, num, saleRate, soldPerDay
--   trend                    `market` against `historical`     lastDays   `recent` against `market`
--   regionAge                the age of the region file, when one of the region's figures here is from it
-- The region's figures of an item come from its `tsm` table, else from the book's `region` row for it (5.3): so
-- an item only the region file knows still has a value. The usual price is the realm's own whenever the realm has
-- one, also for an item that rarely sells: what it sold for in the region is shown beside it, not in its place.
function Sell.values(book, id, now)
	local out = {}
	local per = Prices.entries(book, id)
	local region = Prices.regionRow(book, id)
	if not (per or region) then
		return out
	end
	per = per or {}
	local function ageOf(e)
		if type(now) == "number" and type(e.at) == "number" then
			return max(0, now - e.at)
		end
		return nil
	end
	local scan, scanSource
	for _, s in ipairs(SCAN_SOURCES) do
		if per[s] and amount(per[s].unit) then
			scan, scanSource = per[s], s
			break
		end
	end
	local tsm = per.tsm
	local tsmLow
	local detail, known = {}, {}
	if type(tsm) == "table" then
		out.tsm = true
		out.tsmAge = ageOf(tsm)
		out.valueSource, out.valueAge = Prices.sourceKey(tsm), out.tsmAge
		detail = type(tsm.tsm) == "table" and tsm.tsm or {}
		-- an entry without detail still says what its unit is
		known = { market = amount(detail.market), recent = amount(detail.recent) }
		if tsm.basis == "market" or tsm.basis == "recent" then
			known[tsm.basis] = known[tsm.basis] or amount(tsm.unit)
		end
		out.avgSell = amount(detail.avgSell)
		out.num = amount(detail.num)
		if tsm.basis == "min" then
			tsmLow = amount(tsm.unit)
		end
	end
	region = type(region) == "table" and region or {}
	out.market, out.recent = known.market, known.recent
	out.historical = amount(detail.historical)
	-- a figure of the region: the entry's own, else the region row's. `fromRow`, `inEntry`: where one was found.
	local fromRow, inEntry = false, false
	local function regional(name, check)
		local own = check(detail[name])
		if own ~= nil then
			inEntry = true
			return own
		end
		local wide = check(region[name])
		fromRow = fromRow or wide ~= nil
		return wide
	end
	out.regionMarket = regional("regionMarket", amount)
	out.regionHistorical = regional("regionHistorical", amount)
	out.regionSale = regional("regionSale", amount)
	out.saleRate = regional("saleRate", rate)
	out.soldPerDay = regional("soldPerDay", rate)
	out.trend = Sell.trend(out.market, out.historical)
	out.lastDays = Sell.trend(out.recent, out.market)
	for _, field in ipairs(Sell.VALUE_ORDER) do
		if out[field] then
			out.value, out.valueBasis = out[field], field
			break
		end
	end
	if not out.tsm and next(region) ~= nil then
		out.valueSource, out.valueAge = Prices.REGION, ageOf(region)
	end
	-- the region file has a date of its own: the row's, and for the figures an entry of the realm file carries
	-- the one the book gives (`public.regionAt`, 5.3)
	local regionAt
	if fromRow then
		regionAt = region.at
	end
	if inEntry and Prices.fromFile(tsm) then
		local public = type(book) == "table" and type(book.public) == "table" and book.public or {}
		if type(public.regionAt) == "number" and (not regionAt or public.regionAt < regionAt) then
			regionAt = public.regionAt
		end
	end
	if type(regionAt) == "number" then
		out.regionAge = ageOf({ at = regionAt })
		Prices.regionUsed(book, regionAt)
	end
	local auc = type(per.auctionator) == "table" and amount(per.auctionator.unit) and per.auctionator
	local scanFirst = Prices.scanFirst(scan, tsmLow and tsm or nil, now)
	local order = {
		scan and scanFirst and { scan, scanSource } or false,
		tsmLow and { tsm, "tsm" } or false,
		scan and not scanFirst and { scan, scanSource } or false,
		auc and { auc, "auctionator" } or false,
	}
	local lowest
	for i = 1, #order do
		local c = order[i]
		if c then
			lowest = lowest or c -- the first by source, unless a later one is not old
			if not Prices.isOld(c[1], now) then
				lowest = c
				break
			end
		end
	end
	if lowest then
		local e, source = lowest[1], lowest[2]
		out.low, out.lowSource, out.lowAge = e.unit, source, ageOf(e)
		out.lowKey = source == "tsm" and Prices.sourceKey(tsm) or source
		out.lowFile = source == "tsm" and Prices.fromFile(tsm) or nil
	end
	return out
end

-- Sell.own(snapshot) -> { [id] = { unit?, bid?, listings, count } }, ids ascending: the player's auctions per
-- item. `unit` is the lowest buyout among the item's listings; `bid` the lowest bid, only when none has a buyout.
function Sell.own(snapshot)
	local own, ids = {}, {}
	local part = type(snapshot) == "table" and snapshot.auctions
	local items = type(part) == "table" and type(part.items) == "table" and part.items or {}
	local bids = {}
	for i = 1, #items do
		local row = items[i]
		if type(row) == "table" and Util.isInteger(row.id) then
			local o = own[row.id]
			if not o then
				o = { listings = 0, count = 0 }
				own[row.id] = o
				ids[#ids + 1] = row.id
			end
			o.listings = o.listings + 1
			o.count = o.count + (type(row.count) == "number" and row.count or 0)
			local unit, bid = amount(row.unit), amount(row.bid)
			if unit and (not o.unit or unit < o.unit) then
				o.unit = unit
			end
			if bid and (not bids[row.id] or bid < bids[row.id]) then
				bids[row.id] = bid
			end
		end
	end
	for id, o in pairs(own) do
		if not o.unit then
			o.bid = bids[id]
		end
	end
	table.sort(ids)
	return own, ids
end

-- Sell.listings(snapshot) -> { [id] = { { unit?, bid?, listings, count, timeLeft? }, ... } }: the player's
-- auctions of an item, one entry per distinct price. Buyouts first, the cheapest first; then the listings without
-- a buyout by their bid (`bid`, and no `unit`); last those whose price was not read. `timeLeft` is the shortest
-- of the entry's listings, in seconds as the part holds it. The second value gives, per entry, the time left of
-- each of its listings that has one, the shortest first.
function Sell.listings(snapshot)
	local out, index, times = {}, {}, {}
	local part = type(snapshot) == "table" and snapshot.auctions
	local items = type(part) == "table" and type(part.items) == "table" and part.items or {}
	for i = 1, #items do
		local row = items[i]
		if type(row) == "table" and Util.isInteger(row.id) then
			local unit = amount(row.unit)
			local bid = not unit and amount(row.bid) or nil
			local key = unit and format("u%.0f", unit) or bid and format("b%.0f", bid) or "none"
			if not out[row.id] then
				out[row.id], index[row.id] = {}, {}
			end
			local entry = index[row.id][key]
			if not entry then
				entry = { unit = unit, bid = bid, listings = 0, count = 0 }
				index[row.id][key] = entry
				out[row.id][#out[row.id] + 1] = entry
			end
			entry.listings = entry.listings + 1
			entry.count = entry.count + (type(row.count) == "number" and row.count or 0)
			local left = row.timeLeft
			if type(left) == "number" and left >= 0 then
				if not entry.timeLeft or left < entry.timeLeft then
					entry.timeLeft = left
				end
				times[entry] = times[entry] or {}
				times[entry][#times[entry] + 1] = left
			end
		end
	end
	local function rank(e)
		return e.unit and 1 or e.bid and 2 or 3
	end
	for _, list in pairs(out) do
		table.sort(list, function(a, b)
			if rank(a) ~= rank(b) then
				return rank(a) < rank(b)
			end
			return (a.unit or a.bid or 0) < (b.unit or b.bid or 0)
		end)
	end
	for _, list in pairs(times) do
		table.sort(list)
	end
	return out, times
end

-- The items of a card when none is named: the first LIMITS.maxItems of the player's auctions, by id.
function Sell.shown(ids)
	local out = {}
	for i = 1, min(#ids, LIMITS.maxItems) do
		out[i] = ids[i]
	end
	return out
end

---------------------------------------------------------------------------------------------------
-- what the character carries

-- Sell.carried(snapshot, ctx?) -> { { id, bags, bank } }, ids ascending: the items in the bags and in the bank part
-- (as it was when last open), with the count in each.
function Sell.carried(snapshot, ctx)
	local list, by, n = {}, {}, 0
	local function add(part, field)
		local items = type(part) == "table" and type(part.items) == "table" and part.items or {}
		for i = 1, #items do
			local it = items[i]
			if type(it) == "table" and Util.isInteger(it.id) and type(it.count) == "number" and it.count >= 1 then
				local c = by[it.id]
				if not c then
					c = { id = it.id, bags = 0, bank = 0 }
					by[it.id] = c
					list[#list + 1] = c
				end
				c[field] = c[field] + it.count
			end
			n = n + 1
			if n % 256 == 0 and ctx and ctx.checkpoint then
				ctx.checkpoint()
			end
		end
	end
	if type(snapshot) == "table" then
		add(snapshot.bags, "bags")
		add(snapshot.bank, "bank")
	end
	table.sort(list, function(x, y)
		return x.id < y.id
	end)
	return list
end

-- What the baked data says cannot be sold: an item that starts a quest, and a recipe item that binds when picked
-- up (7.1 has no binding of any other item). Built once per data table, with checkpoints.
local unsellableCache = setmetatable({}, { __mode = "k" })

local function unsellable(ctx)
	local data = ctx.data
	local hit = unsellableCache[data]
	if hit then
		return hit
	end
	local set, n = {}, 0
	local function tick()
		n = n + 1
		if n % 256 == 0 and ctx.checkpoint then
			ctx.checkpoint()
		end
	end
	for _, q in pairs(type(data.quests) == "table" and data.quests or {}) do
		if type(q) == "table" and Util.isInteger(q.start) then
			set[q.start] = true
		end
		tick()
	end
	for _, p in pairs(type(data.professions) == "table" and data.professions or {}) do
		for _, r in pairs(type(p) == "table" and type(p.recipes) == "table" and p.recipes or {}) do
			local plan = type(r) == "table" and r.plan
			-- ItemSparse.Bonding: 1 binds when picked up, 4 is a quest item
			if type(plan) == "table" and Util.isInteger(plan.item) and (plan.bind == 1 or plan.bind == 4) then
				set[plan.item] = true
			end
			tick()
		end
	end
	unsellableCache[data] = set
	return set
end

---------------------------------------------------------------------------------------------------
-- the card

local function money(v)
	return v and Util.money(v) or nil
end

-- The TSM addon gives no time for its data, so its price shows no age. When it was asked more than LIMITS.showAge
-- ago the cell says when.
local function asked(age)
	if type(age) == "number" and age > LIMITS.showAge then
		return ", asked " .. Util.age(age) .. " ago"
	end
	return ""
end

-- The tables of the card: a head and what a row shows under it (nil: "-"). A column marked `always` stays when
-- no row has a value for it.
local function itemCell(r)
	return r.label
end

local function doCell(r)
	return r["do"]
end

local function whyCell(r)
	return r.why
end

local function sellsCell(r)
	return Sell.rateText(r.saleRate)
end

local COLUMNS = {
	{ head = "Item", always = true, cell = itemCell },
	{ head = "Do", always = true, cell = doCell },
	{ head = "Yours", always = true, cell = function(r)
		local many = r.listings and r.listings > 1 and " (" .. r.listings .. " listings)" or ""
		if r.yours then
			return Util.money(r.yours) .. many
		elseif r.bid then
			return "bid " .. Util.money(r.bid) .. ", no buyout" .. many
		end
		return r.listings and "no price read" .. many or nil
	end },
	{ head = "Lowest", always = true, cell = function(r)
		if not r.low then
			return nil
		end
		if r.lowFile then
			return Util.money(r.low) .. " (TSM file" .. (r.lowAge and ", " .. Util.age(r.lowAge) or "") .. ")"
		end
		if r.lowSource == "tsm" then
			return Util.money(r.low) .. " (TSM" .. asked(r.lowAge) .. ")"
		end
		return Util.money(r.low) .. " (" .. tostring(r.lowSource) .. (r.lowAge and ", " .. Util.age(r.lowAge) or "") .. ")"
	end },
	{ head = "Market", always = true, cell = function(r)
		return r.value and Util.money(r.value) .. " (" .. (VALUE_LABEL[r.valueBasis] or "?") .. asked(r.valueAsked) .. ")"
			or nil
	end },
	{ head = "Suggested", always = true, cell = function(r)
		if r.rule == "vendor" and r.vendor then
			return Util.money(r.vendor) .. " (vendor)"
		end
		return money(r.suggested)
	end },
	{ head = "Why", always = true, cell = whyCell },
}

-- How it sells: the sale rate, the two trends and how many sell, each only when the book has it.
local SELLS_COLUMNS = {
	{ head = "Item", always = true, cell = itemCell },
	{ head = "Sells", cell = sellsCell },
	{ head = "Trend (14 against 60 days)", cell = function(r)
		return Sell.trendText(r.market, r.historical)
	end },
	{ head = "Last days (against 14 days)", cell = function(r)
		return Sell.trendText(r.recent, r.market)
	end },
	{ head = "TSM's region figure", cell = function(r)
		return Sell.soldText(r.soldPerDay)
	end },
}

local DETAIL_COLUMNS = {
	{ head = "Item", always = true, cell = itemCell },
	{ head = "Region sells for", cell = function(r)
		return money(r.regionSale)
	end },
	{ head = "Your average sale", cell = function(r)
		return money(r.avgSell)
	end },
	{ head = "Auctions", cell = function(r)
		return r.num and format("%.0f", r.num) or nil
	end },
	-- "about": the cut and the deposit are not confirmed for this game, so no exact amount is promised. A vendor
	-- takes no cut: when the advice is the vendor, the cell shows what the vendor pays.
	{ head = "After the cut", cell = function(r)
		if r.rule == "vendor" and r.vendor then
			return Util.money(r.vendor) .. " (vendor, no cut)"
		end
		return r.afterCut and "about " .. Util.money(r.afterCut) or nil
	end },
}

-- The bags card: one row per kind of item carried, the amounts for all of them, as the two heads say. A row to
-- wait with shows what it would bring at the usual price, and says so: it is not counted in the total.
local BAG_COLUMNS = {
	{ head = "Item", always = true, cell = itemCell },
	{ head = "Count", always = true, cell = function(r)
		local bank = r.bank > 0 and r.bank .. " in the bank" .. (r.bankAge and " (" .. Util.age(r.bankAge) .. ")" or "")
		if r.bags > 0 and bank then
			return r.bags .. " + " .. bank
		end
		return bank or tostring(r.bags)
	end },
	{ head = "Do", always = true, cell = doCell },
	{ head = "For all, after the cut", always = true, cell = function(r)
		if r.rule == "vendor" then
			return Util.money(r.total) .. " (vendor, no cut)"
		end
		return "about " .. Util.money(r.total) .. (r.rule == "wait" and " if it sells at the usual price" or "")
	end },
	{ head = "Vendor pays for all", always = true, cell = function(r)
		return r.vendorAll > 0 and Util.money(r.vendorAll) or nil
	end },
	{ head = "Sells", always = true, cell = sellsCell },
	{ head = "Why", always = true, cell = whyCell },
}

-- { columns, rows } for the columns that have something to show, and how many of them are not `always`.
local function tableOf(columns, rows)
	local use, extra = {}, 0
	for _, col in ipairs(columns) do
		local keep = col.always
		if not keep then
			for _, r in ipairs(rows) do
				if col.cell(r) ~= nil then
					keep = true
					break
				end
			end
			if keep then
				extra = extra + 1
			end
		end
		if keep then
			use[#use + 1] = col
		end
	end
	local heads, out = {}, {}
	for i, col in ipairs(use) do
		heads[i] = col.head
	end
	local items = {}
	for i, r in ipairs(rows) do
		local cells = {}
		for j, col in ipairs(use) do
			cells[j] = clip(col.cell(r) or "-", 120)
		end
		out[i] = cells
		items[i] = Util.isInteger(r.id) and r.id >= 1 and r.id or 0
	end
	-- the item of each row (5.1), 0 for a name that matched nothing
	return { columns = heads, rows = out, items = #out > 0 and items or nil }, extra
end

local function ruleLine(tsm)
	return "Rule: keep your listing when it is the lowest. Else go " .. LIMITS.undercut .. "c under the lowest "
		.. "listing, but not under " .. percent(LIMITS.floorShare) .. " and not over " .. percent(LIMITS.capShare)
		.. (tsm and " of TSM's usual price." or " of the usual price.")
end

local function ruleOfThumb(tsm)
	return tsm and "This is a rule of thumb from TradeSkillMaster's numbers, not a forecast."
		or "This is a rule of thumb, not a forecast."
end

local function cutLine()
	return "After the cut is a rough figure: it takes off about " .. percent(LIMITS.cut)
		.. " and leaves the deposit out. Neither is confirmed for this game."
end

local function ratesLine()
	return "Sells is TSM's sale rate for the region: " .. percent(LIMITS.sellsWell) .. " and up sells well, "
		.. percent(LIMITS.sells) .. " and up sells, " .. percent(LIMITS.sellsSlowly) .. " and up sells slowly, less "
		.. "rarely sells."
end

local function trendLine()
	return "Trend: " .. percent(LIMITS.rising) .. " or more of the older price is rising, " .. percent(LIMITS.falling)
		.. " or less is falling. With a falling price the advice follows a cheap listing down to the floor."
end

local SOLD_LINE = "TSM's region figure does not say what it is counted over, so I suggest no quantity."

-- True when the book has a price of TradeSkillMaster's: a `tsm` entry, or a region row of a price file.
local function hasTsm(book)
	if type(book) ~= "table" then
		return false
	end
	if type(book.region) == "table" and #book.region > 0 then
		return true
	end
	local items = type(book.items) == "table" and book.items or {}
	for i = 1, #items do
		if type(items[i]) == "table" and items[i].source == "tsm" then
			return true
		end
	end
	return false
end

-- Whether the book has a market price for one of the items: a lowest listing or a usual price.
local function hasPriceFor(book, list, now)
	for _, e in ipairs(list) do
		if e.id then
			local v = Sell.values(book, e.id, now)
			if v.low or v.value then
				return true
			end
		end
	end
	return false
end

-- The names of the items of a list, the first LIMITS.maxNamed of them, for the card below.
local function namesOf(ctx, list)
	local names = {}
	for _, e in ipairs(list) do
		if e.id then
			names[#names + 1] = Gear.itemName(ctx.data, e.id)
		end
	end
	local shown = {}
	for i = 1, min(#names, LIMITS.maxNamed) do
		shown[i] = names[i]
	end
	return table.concat(shown, ", ") .. (#names > #shown and " and " .. (#names - #shown) .. " more" or "")
end

-- The card when the book has a market price for none of the items (`items`: what to call them). ctx.tsm (3.1)
-- says whether TSM is loaded: the game sets it. The helper cannot know and leaves it out: it has the saved prices
-- only and nothing it could wait for, so its text never says to keep TSM running, to wait or to ask again. Nobody
-- is told to install what they may already have. Every text names the helper's price files (12.9), which give
-- prices without the TSM addon.
local function noPriceCard(ctx, items)
	local title = "No TradeSkillMaster prices"
	local still = " Turn on Price files on the helper's settings page to get TradeSkillMaster's public prices "
		.. "without its addon. You can still ask what an item costs: price of copper bar."
	if ctx.tsm == false then
		return Cards.missing(ctx, title,
			clip("Listing advice needs a price for the item, and I have none for " .. items .. ".", 400),
			"Install TradeSkillMaster, keep its desktop app running and ask again." .. still), {}
	end
	if ctx.tsm == true then
		return Cards.missing(ctx, title, clip("TradeSkillMaster has no price for " .. items .. ".", 400),
			"TradeSkillMaster gets its prices from its desktop app: keep that running, wait a moment and ask again."
				.. still), {}
	end
	return Cards.missing(ctx, "No saved prices", clip("The saved prices have none for " .. items .. ".", 400),
		"The game saves prices when you log out: for your auctions and, as far as the time allows, for your profession "
			.. "items. Ask in the game for a live answer." .. still), {}
end

-- What a listing is called in a line under the tables.
local function listingName(r)
	if r.yours then
		return r.name .. " at " .. Util.money(r.yours)
	elseif r.bid then
		return r.name .. " with a bid of " .. Util.money(r.bid)
	end
	return r.name
end

local function itemQuality(data, id)
	local it = type(data.items) == "table" and data.items[id]
	local g = type(data.gear) == "table" and data.gear[id]
	if type(it) == "table" then
		return true, it.q
	elseif type(g) == "table" then
		return true, g.q
	end
	return false
end

-- The oldest age per source of the prices the rows are built on (keys of Prices.sourceKey), and how many of
-- those prices are old (Prices.OLD). The region file's figures beside another source's price (`regionAge`) get
-- their own source and are no price to count.
local function ages(rows)
	local oldest, old = {}, 0
	for _, r in ipairs(rows) do
		if r.regionAge and (not oldest[Prices.REGION] or r.regionAge > oldest[Prices.REGION]) then
			oldest[Prices.REGION] = r.regionAge
		end
		for _, use in ipairs(r.uses or {}) do
			local source, age = use[1], use[2] or 0
			if source and (not oldest[source] or age > oldest[source]) then
				oldest[source] = age
			end
			if source and age > Prices.OLD then
				old = old + 1
			end
		end
	end
	return oldest, old
end

-- One item: what the book knows and what the rule says. `first`: the cheapest of the player's own listings of it
-- (Sell.listings), or nil. `row.uses` lists the price book entries the row is built on, each { key, age }, for the
-- card's sources. `carried`: the row is for what the character carries (the bags card), to be listed beside
-- `first` and not in its place.
local function adviseItem(ctx, id, first, carried)
	local data = ctx.data
	local name = Gear.itemName(data, id)
	local v = Sell.values(ctx.prices, id, ctx.now)
	local yours = first and first.unit or nil
	local row = { id = id, label = clip(name, 120), name = name, main = true, listed = first ~= nil and not carried }
	row.regionAge = v.valueSource ~= Prices.REGION and v.regionAge or nil
	row.low, row.lowSource, row.lowAge, row.lowFile = v.low, v.lowSource, v.lowAge, v.lowFile
	row.saleRate, row.soldPerDay = v.saleRate, v.soldPerDay
	row.market, row.recent, row.historical = v.market, v.recent, v.historical
	row.trend, row.lastDays = v.trend, v.lastDays
	row.uses = {}
	if v.low then
		row.uses[#row.uses + 1] = { v.lowKey, v.lowAge }
	end
	-- the entry that gave TSM's lowest listing gave the usual price too: one price, counted once
	if (v.value or v.saleRate or v.soldPerDay) and not (v.low and v.lowSource == "tsm") then
		row.uses[#row.uses + 1] = { v.valueSource, v.valueAge }
	end
	if v.value then
		row.value, row.valueBasis, row.tsmValue = v.value, v.valueBasis, true
		-- a price file has a real date (11.1); the TSM addon's entry has the time it was asked
		row.valueAsked = v.valueSource == "tsm" and v.tsmAge or nil
	elseif v.low then
		-- no usual price: the lowest listing stands in for it, so the advice is to stay just under it
		row.value, row.valueBasis, row.standIn = v.low, "listing", true
	end
	if row.value then
		local vendor = Prices.vendorValue(data, id)
		row.floor, row.cap = Sell.limits(row.value, vendor)
		-- the rule looks at the last days when both of their prices are known, else at the longer run
		local advice = Sell.rule({ yours = yours, low = row.low, lowSource = row.lowSource, lowAge = row.lowAge,
			value = row.value, standIn = row.standIn, floor = row.floor, cap = row.cap, vendor = vendor,
			saleRate = v.saleRate, trend = v.lastDays or v.trend, post = carried })
		row.rule, row.why, row.upper, row.slow = advice.code, advice.reason, advice.upper, advice.slow
		if advice.code == "vendor" then
			-- no after-the-cut figure: the sale it would be of is not advised
			row.vendor, row.vendorListed, row.vendorLeaves = advice.vendor, advice.listed, advice.leaves
		else
			row.suggested, row.afterCut = advice.price, Sell.afterCut(advice.price)
		end
		row["do"] = Sell.doText(advice.code, advice.price, row.listed, yours)
		row.regionSale, row.avgSell, row.num = v.regionSale, v.avgSell, v.num
	else
		row.why = NO_PRICE
	end
	return row
end

-- For the craft comparison (11.11), which prices what a recipe makes as this file prices any item.
Sell.item, Sell.unsellable, Sell.hasTsm, Sell.VALUE_LABEL = adviseItem, unsellable, hasTsm, VALUE_LABEL

-- Groups of rows (an item's first row and the rows of its dearer listings) with the ones that need a change
-- first; among equals the order they had.
local function changesFirst(groups)
	for i, g in ipairs(groups) do
		local r = g[1]
		g.at = i
		g.rank = DO_RANK[type(r["do"]) == "string" and r["do"]:match("^%a+") or ""] or 4
	end
	table.sort(groups, function(x, y)
		if x.rank ~= y.rank then
			return x.rank < y.rank
		end
		return x.at < y.at
	end)
end

local function addRefs(card, data, rows)
	for _, r in ipairs(rows) do
		local inData, quality = itemQuality(data, r.id)
		if inData and r.label == r.name then
			Cards.addRef(card, "item", r.id, r.name, quality)
		end
	end
end

local function addScan(card, ids)
	if #ids > 0 then
		local scan = {}
		for i = 1, min(#ids, 80) do
			scan[i] = ids[i]
		end
		card.actions[1] = { type = "scan", label = "Scan these prices", data = { items = scan } }
	end
end

local function addPriceSources(ctx, card, oldest)
	local ds = Cards.dataSource(ctx)
	if ds then
		card.sources[#card.sources + 1] = ds
	end
	for _, s in ipairs(Util.sortedKeys(oldest)) do
		card.sources[#card.sources + 1] = Prices.cardSource("Prices: ", s, oldest[s], ctx.prices)
	end
end

-- The warnings every card of this tool shares: how many usual prices are stand-ins, how many prices are old.
local function addPriceWarnings(card, rows, old)
	local standIn = 0
	for _, r in ipairs(rows) do
		if r.standIn then
			standIn = standIn + 1
		end
	end
	if standIn > 0 then
		card.warnings[#card.warnings + 1] = "TradeSkillMaster has no usual price for " .. standIn .. " of these items: "
			.. "the lowest listing known stands in for it."
	end
	if old > 0 then
		card.warnings[#card.warnings + 1] = Prices.oldWarning(old)
	end
end

-- The line under the tables for a row whose suggestion is far above what the item sells for in the region, and
-- for an item that rarely sells what it sold for there: the usual price stays the realm's (11.10). nil for none.
local function regionNote(r)
	if not r.regionSale then
		return nil
	end
	local far = r.suggested and r.suggested > r.regionSale * (1 + LIMITS.regionGap)
	if r.slow then
		return r.name .. " rarely sells: in the region it sold for about " .. Util.money(r.regionSale) .. "."
			.. (far and " " .. Util.money(r.suggested) .. " is more than " .. percent(LIMITS.regionGap) .. " above that."
				or "")
	elseif far then
		return r.name .. ": " .. Util.money(r.suggested) .. " is more than " .. percent(LIMITS.regionGap)
			.. " above what it sells for in the region (" .. Util.money(r.regionSale) .. ")."
	end
	return nil
end

local function anyTsmValue(rows)
	for _, r in ipairs(rows) do
		if r.tsmValue then
			return true
		end
	end
	return false
end

-- The lines that explain the words of the "How it sells" columns, for the columns that are shown. `ratesOnly`:
-- the card has the Sells column and neither a trend nor TSM's region figure (the bags card).
local function sellsNotes(notes, rows, ratesOnly)
	local rates, trends, sold = false, false, false
	for _, r in ipairs(rows) do
		rates = rates or r.saleRate ~= nil
		trends = trends or (not ratesOnly and (r.trend ~= nil or r.lastDays ~= nil))
		sold = sold or (not ratesOnly and r.soldPerDay ~= nil)
	end
	if rates then
		notes[#notes + 1] = ratesLine()
	end
	if trends then
		notes[#notes + 1] = trendLine()
	end
	if sold then
		notes[#notes + 1] = SOLD_LINE
	end
end

-- The bags scope: what the character carries (and the bank part, as it was when last open), ranked by what it
-- would bring after the cut, against what a vendor pays.
local function adviseBags(ctx)
	local data, now, snapshot = ctx.data, ctx.now, ctx.snapshot
	local bagsPart = type(snapshot) == "table" and type(snapshot.bags) == "table" and snapshot.bags or nil
	if not bagsPart then
		return Cards.missing(ctx, "Your bags are not known yet", "I have not seen your bags yet.",
			"Log in with this character so the addon reads its bags, then ask again."), {}
	end
	local bankPart = type(snapshot.bank) == "table" and snapshot.bank or nil
	local bagsAge = type(bagsPart.at) == "number" and max(0, now - bagsPart.at) or nil
	local bankAge = bankPart and type(bankPart.at) == "number" and max(0, now - bankPart.at) or nil

	local skip = unsellable(ctx)
	-- the player's own auctions: more of an item goes beside the player's own lowest listing, never under it
	local auctions = type(snapshot.auctions) == "table" and snapshot.auctions or nil
	local auctionsAge = auctions and type(auctions.at) == "number" and max(0, now - auctions.at) or nil
	local listings = Sell.listings(snapshot)
	local rows, leftOut, noPrice, usedBank, usedOwn = {}, 0, 0, false, false
	for i, c in ipairs(Sell.carried(snapshot, ctx)) do
		if skip[c.id] then
			leftOut = leftOut + 1
		else
			local first = listings[c.id] and listings[c.id][1] or nil
			local row = adviseItem(ctx, c.id, first and first.unit and first or nil, true)
			if row.suggested or row.rule == "vendor" then
				row.bags, row.bank, row.count = c.bags, c.bank, c.bags + c.bank
				row.bankAge = c.bank > 0 and bankAge or nil
				row.ownListing = first ~= nil and first.unit ~= nil
				-- what a vendor pays for all of them; with the vendor as the advice that is what they bring
				row.vendorAll = Prices.vendorValue(data, c.id) * row.count
				row.total = row.rule == "vendor" and row.vendorAll or row.afterCut * row.count
				if row.rule == "vendor" then
					-- the reason for all of them, like the two columns
					row.why = "Sell to a vendor: it pays " .. Util.money(row.vendorAll)
						.. (row.count > 1 and " for all " .. row.count or "") .. ". A sale at " .. Util.money(row.vendorListed)
						.. (row.count > 1 and " each" or "") .. " would leave about "
						.. Util.money(row.vendorLeaves * row.count) .. "." .. (row.slow and RARELY or "")
				end
				rows[#rows + 1] = row
			else
				noPrice = noPrice + 1
			end
		end
		if i % 256 == 0 and ctx.checkpoint then
			ctx.checkpoint()
		end
	end
	if #rows == 0 and not hasTsm(ctx.prices) then
		return noPriceCard(ctx, "the items in your bags")
	end
	-- the rows to post or to vendor first; a row to wait with brings nothing yet and comes after them
	table.sort(rows, function(x, y)
		local wx, wy = x.rule == "wait", y.rule == "wait"
		if wx ~= wy then
			return wy
		end
		if x.total ~= y.total then
			return x.total > y.total
		end
		return x.id < y.id
	end)
	local more = max(0, #rows - LIMITS.bagRows)
	for i = #rows, LIMITS.bagRows + 1, -1 do
		rows[i] = nil
	end

	local card = Cards.new(ctx, "price", "Worth selling")
	card.subtitle = "Your bags, read " .. Util.age(bagsAge or 0) .. " ago"
		.. (bankPart and ", and your bank, read " .. Util.age(bankAge or 0) .. " ago" or "")
	local items, ids, total, vendorTotal, waiting = Json.array({}), {}, 0, 0, 0
	local notes = { ruleOfThumb(#rows == 0 or anyTsmValue(rows)) }
	if #rows == 0 then
		card.sections[1] = { lines = { "Nothing in your bags has a TradeSkillMaster price." } }
	else
		card.sections[1] = { heading = "Worth selling", table = (tableOf(BAG_COLUMNS, rows)) }
		addRefs(card, data, rows)
		local anyCut = false
		local rare = {}
		for _, r in ipairs(rows) do
			usedBank = usedBank or r.bank > 0
			usedOwn = usedOwn or r.ownListing
			anyCut = anyCut or r.afterCut ~= nil
			if r.rule == "wait" then
				waiting = waiting + 1 -- what it would bring at the usual price is no money to count on
			else
				total, vendorTotal = total + r.total, vendorTotal + r.vendorAll
			end
			if #rare < LIMITS.maxNotes then
				rare[#rare + 1] = regionNote(r)
			end
			ids[#ids + 1] = r.id
			items[#items + 1] = { id = r.id, name = r.name, count = r.count, bank = r.bank > 0 and r.bank or nil,
				low = r.low, lowSource = r.lowSource, value = r.value, valueBasis = r.valueBasis, suggested = r.suggested,
				rule = r.rule, ["do"] = r["do"], why = r.why, afterCut = r.afterCut, total = r.total, vendor = r.vendorAll,
				saleRate = r.saleRate }
		end
		local line
		if waiting == #rows then
			line = "No total: the " .. waiting .. (waiting == 1 and " item shown is" or " items shown are")
				.. " marked Wait."
		else
			line = "Total for the rows shown: about " .. Util.money(total) .. " after the cut. A vendor would pay "
				.. Util.money(vendorTotal) .. " for them."
			if waiting > 0 then
				line = line .. " " .. waiting .. (waiting == 1 and " item marked Wait is" or " items marked Wait are")
					.. " left out."
			end
		end
		card.sections[2] = { heading = "Total", lines = { line } }
		if anyCut then
			notes[#notes + 1] = cutLine()
		end
		for _, text in ipairs(rare) do
			notes[#notes + 1] = clip(text, 400)
		end
		sellsNotes(notes, rows, true)
	end
	if more > 0 then
		notes[#notes + 1] = "Shown are the " .. LIMITS.bagRows .. " kinds of item that would bring most; " .. more
			.. " more have a price."
	end
	if leftOut > 0 or noPrice > 0 then
		notes[#notes + 1] = "Left out: items that start a quest or bind when picked up (" .. leftOut
			.. "), and items TSM has no price for (" .. noPrice .. ")."
	end
	notes[#notes + 1] = "I cannot see whether an item in your bags is soulbound: such an item cannot be listed, "
		.. "whatever this card says."
	card.sections[#card.sections + 1] = { heading = "Notes", lines = notes }

	addScan(card, ids)
	local oldest, old = ages(rows)
	addPriceSources(ctx, card, oldest)
	card.sources[#card.sources + 1] = { name = "Your bags", age = floor(bagsAge or 0) }
	if usedBank then
		card.sources[#card.sources + 1] = { name = "Your bank", note = "As it was when last open",
			age = floor(bankAge or 0) }
	end
	if usedOwn then
		card.sources[#card.sources + 1] = { name = "Your auctions", note = "Read at the auction house",
			age = auctionsAge }
	end
	if bankPart and bankPart.truncated then
		card.warnings[#card.warnings + 1] = "The bank held more kinds of item than I keep: some are missing here."
	end
	addPriceWarnings(card, rows, old)
	return card, { scope = "bags", items = items, total = total, vendorTotal = vendorTotal, waiting = waiting,
		more = more, leftOut = leftOut, noPrice = noPrice, bagsAt = bagsPart.at,
		bankAt = bankPart and bankPart.at or nil }
end

-- Whether the player switched the part `name` off in Settings (ctx.off, 3.1).
local function switchedOff(ctx, name)
	for _, off in ipairs(type(ctx.off) == "table" and ctx.off or {}) do
		if off == name then
			return true
		end
	end
	return false
end

-- Sell.advise(ctx, request) -> card, data.
-- request.list: the named items in the order asked, each { id = n } or { miss = "the text that matched nothing" };
-- without it the card is about the player's own auctions, or with request.scope == "bags" about what the
-- character carries.
function Sell.advise(ctx, request)
	local data = ctx.data
	if type(data) ~= "table" or type(data.items) ~= "table" then
		return Cards.missing(ctx, "Game data is not loaded", "I cannot name items without the baked item table.",
			"Reload the game so the data addon loads. If that does not help, install AzerothOracle_Data again."), {}
	end
	local named = type(request) == "table" and type(request.list) == "table"
	if not named and type(request) == "table" and request.scope == "bags" then
		return adviseBags(ctx)
	end
	local now = ctx.now
	local snapshot = ctx.snapshot
	local part = type(snapshot) == "table" and type(snapshot.auctions) == "table" and snapshot.auctions or nil
	local partAge = part and type(part.at) == "number" and max(0, now - part.at) or nil
	local _, ownIds = Sell.own(snapshot)

	local ownSource = { name = "Your auctions", note = "Read at the auction house" }
	if partAge then
		ownSource.age = partAge
	end

	local list, unresolved, note = {}, {}, nil
	if named then
		local seen = {}
		for _, e in ipairs(request.list) do
			if e.id and not seen[e.id] then
				seen[e.id] = true
				list[#list + 1] = e
			elseif e.miss then
				unresolved[#unresolved + 1] = e.miss
				list[#list + 1] = e
			end
		end
		if #list == #unresolved then
			return Cards.missing(ctx, "No item found", clip("No item found for: " .. table.concat(unresolved, ", "), 400),
				"Check the spelling, or give the item id."), {}
		end
	else
		if not part and switchedOff(ctx, "auctions") then
			return Cards.missing(ctx, "Your auctions are switched off", "Auctions are switched off in Settings: "
				.. "I do not read them.", "Switch Auctions on in Settings to get advice on what you have listed. "
				.. "Or ask about one item: sell price copper bar."), {}
		end
		if not part then
			return Cards.missing(ctx, "Your auctions are not known yet", "I have not seen your auctions yet.",
				"Open the Auctions tab at the auction house once, then ask again. Or ask about one item: sell price copper bar."),
				{}
		end
		if #ownIds == 0 then
			local card = Cards.new(ctx, "price", "Listing advice")
			card.sections[1] = { lines = { "You had no auctions when the Auctions tab was last read, "
				.. Util.age(partAge or 0) .. " ago." } }
			card.sources[1] = ownSource
			return card, { items = Json.array({}), unresolved = Json.array({}), auctionsAt = part.at }
		end
		for _, id in ipairs(Sell.shown(ownIds)) do
			list[#list + 1] = { id = id }
		end
		if #ownIds > #list then
			note = "You have " .. #ownIds .. " kinds of item listed: these are the first " .. #list
				.. ". Ask about another one by its name."
		end
	end

	if not hasPriceFor(ctx.prices, list, now) then
		return noPriceCard(ctx, namesOf(ctx, list))
	end

	local listings, times = Sell.listings(snapshot)
	local usedOwn, dropped = false, false
	-- the player's listing a row shows
	local function mark(row, mine)
		usedOwn = true
		row.yours, row.bid, row.listings = mine.unit, mine.bid, mine.listings
		-- each state counted on its own: listings of one price share a row
		local soon, over, shortest = 0, 0, nil
		for _, t in ipairs(times[mine] or {}) do
			local left = t - (partAge or 0)
			if left <= 0 then
				over = over + 1
			elseif left < LIMITS.endsSoon then
				soon = soon + 1
				shortest = shortest or left
			end
		end
		if soon + over > 0 then
			row.endsSoon, row.soon, row.over, row.left = true, soon, over, shortest
		end
	end
	-- a group is an item's first row and the rows of its dearer listings
	local groups, count = {}, 0
	for index, e in ipairs(list) do
		if e.miss then
			groups[#groups + 1] = { { label = clip(e.miss, 120), why = "no match", miss = true } }
			count = count + 1
		else
			local mine = listings[e.id] or {}
			local first = mine[1]
			local row = adviseItem(ctx, e.id, first)
			if first then
				mark(row, first)
			end
			local group = { row }
			count = count + 1
			-- the item's other prices, while the table has room for them and for a row of every item still to come
			for k = 2, #mine do
				if count + (#list - index) >= LIMITS.maxRows then
					dropped = true
					break
				end
				local m = mine[k]
				local extra = { id = row.id, label = row.label, name = row.name, low = row.low, lowSource = row.lowSource,
					lowAge = row.lowAge, lowFile = row.lowFile, value = row.value, valueBasis = row.valueBasis,
					valueAsked = row.valueAsked, suggested = row.suggested }
				if row.rule == "vendor" or not row.rule then
					extra.rule, extra.why, extra.vendor = row.rule, row.why, row.vendor
					extra["do"] = row.rule and Sell.doText(row.rule) or nil
				elseif m.unit then
					extra.rule = "dearer"
					extra.why = "Dearer than your own lowest listing (" .. Util.money(first.unit) .. ")."
				elseif m.bid then
					extra.rule, extra.why = "nobuyout", "This one has no buyout: buyers can only bid."
				else
					extra.rule, extra.why = "noprice", "Its price could not be read."
				end
				mark(extra, m)
				group[#group + 1] = extra
				count = count + 1
			end
			groups[#groups + 1] = group
		end
	end
	if not named then
		changesFirst(groups) -- named items stay in the order asked
	end
	local rows, items, ids = {}, Json.array({}), {}
	for _, group in ipairs(groups) do
		for _, row in ipairs(group) do
			rows[#rows + 1] = row
			if not row.miss then
				if row.main then
					ids[#ids + 1] = row.id
				end
				items[#items + 1] = { id = row.id, name = row.name, yours = row.yours, bid = row.bid,
					listings = row.listings, low = row.main and row.low or nil, lowSource = row.main and row.lowSource or nil,
					value = row.main and row.value or nil, valueBasis = row.main and row.valueBasis or nil, floor = row.floor,
					cap = row.cap, suggested = row.suggested, upper = row.upper, rule = row.rule, ["do"] = row["do"],
					why = row.why, vendor = row.vendor, regionSale = row.regionSale, avgSell = row.avgSell, num = row.num,
					afterCut = row.afterCut, endsSoon = row.endsSoon, saleRate = row.saleRate, soldPerDay = row.soldPerDay,
					trend = row.trend, lastDays = row.lastDays }
			end
		end
	end

	local card = Cards.new(ctx, "price", "Listing advice")
	if not named then
		card.subtitle = "Your auctions, read " .. Util.age(partAge or 0) .. " ago"
	end
	card.sections[1] = { lines = { PER_ITEM } }
	card.sections[2] = { heading = "Advice", table = (tableOf(COLUMNS, rows)) }
	local known, all = {}, {}
	for _, r in ipairs(rows) do
		if not r.miss then
			all[#all + 1] = r
		end
		if r.main then
			known[#known + 1] = r
		end
	end
	addRefs(card, data, known)
	local sells, sellsExtra = tableOf(SELLS_COLUMNS, known)
	if sellsExtra > 0 then
		-- the sale rate of each row as a whole percentage (5.1), -1 where TSM gave none: the window's small gauge
		local shares = {}
		for i, r in ipairs(known) do
			local permille = Sell.rateWord(r.saleRate) and r.saleRate or nil
			shares[i] = permille and max(0, min(100, floor(permille / 10))) or -1
		end
		sells.shares = shares
		card.sections[#card.sections + 1] = { heading = "How it sells", table = sells }
	end
	local detail, extra = tableOf(DETAIL_COLUMNS, known)
	if extra > 0 then
		card.sections[#card.sections + 1] = { heading = "More per item", table = detail }
	end

	local anyTsm = anyTsmValue(known)
	local notes = { ruleLine(anyTsm), ruleOfThumb(anyTsm) }
	local perItem, left = 0, false
	local function itemNote(text)
		if perItem < LIMITS.maxNotes then
			perItem = perItem + 1
			notes[#notes + 1] = clip(text, 400)
		else
			left = true
		end
	end
	local anyCut = false
	for _, r in ipairs(known) do
		anyCut = anyCut or r.afterCut ~= nil
		local text = regionNote(r)
		if text then
			itemNote(text)
		end
	end
	-- the time an auction had left is what the game said when the list was read (OwnedAuctionInfo.timeLeftSeconds,
	-- Blizzard_APIDocumentationGenerated/AuctionHouseDocumentation.lua:1696), less the time since
	for _, r in ipairs(all) do
		if r.endsSoon and r.listings == 1 and r.over > 0 then
			itemNote(listingName(r) .. ": its time has probably run out since your auctions were read.")
		elseif r.endsSoon and r.listings == 1 then
			itemNote(listingName(r) .. " ends soon: about " .. Util.age(r.left) .. " left.")
		elseif r.endsSoon then
			-- several listings at one price: each state is counted on its own
			local of = " of " .. r.listings .. " listings" .. (r.yours and " at " .. Util.money(r.yours)
				or r.bid and " with a bid of " .. Util.money(r.bid) or "")
			if r.over > 0 then
				itemNote(r.name .. ": " .. r.over .. of .. (r.over == 1 and " has" or " have")
					.. " probably run out since your auctions were read.")
			end
			if r.soon == 1 then
				itemNote(r.name .. ": 1" .. of .. " ends soon: about " .. Util.age(r.left) .. " left.")
			elseif r.soon > 1 then
				itemNote(r.name .. ": " .. r.soon .. of .. " end soon: the first in about " .. Util.age(r.left) .. ".")
			end
		end
	end
	if anyCut then
		table.insert(notes, 3, cutLine())
	end
	if left then
		notes[#notes + 1] = "More items have notes like these."
	end
	sellsNotes(notes, known)
	if note then
		notes[#notes + 1] = note
	end
	if dropped then
		notes[#notes + 1] = "Some of your dearer listings are left out: the table holds " .. LIMITS.maxRows .. " rows."
	end
	card.sections[#card.sections + 1] = { heading = "Notes", lines = notes }

	addScan(card, ids)
	local oldest, old = ages(known)
	addPriceSources(ctx, card, oldest)
	if usedOwn then
		card.sources[#card.sources + 1] = ownSource
		if partAge and partAge > LIMITS.staleAuctions then
			card.warnings[#card.warnings + 1] = "Your auctions were read " .. Util.age(partAge) .. " ago: some may have "
				.. "sold or run out since. Open the Auctions tab at the auction house to read them again."
		end
		if part and part.partial then
			card.warnings[#card.warnings + 1] = "The game held only part of your auctions when they were read."
		end
		if part and part.truncated then
			card.warnings[#card.warnings + 1] = "You had more than 200 auctions: the addon keeps the first 200, by item."
		end
	end
	if #card.sources == 0 then
		card.sources[1] = { name = "Azeroth Oracle", note = "Built-in answer" }
	end
	addPriceWarnings(card, known, old)
	if #unresolved > 0 then
		card.warnings[#card.warnings + 1] = clip("No item found for: " .. table.concat(unresolved, ", "), 300)
	end

	local out = { items = items, unresolved = Json.array(unresolved), note = PER_ITEM }
	if part and usedOwn then
		out.auctionsAt = part.at
	end
	return card, out
end
