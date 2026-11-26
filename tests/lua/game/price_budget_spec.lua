local S = require("tests.lua.stub.support")

-- What asking TradeSkillMaster may cost and what the saved price book keeps (contract 9.5, 9.5d, 9.6): the key
-- check that is asked again, the one market entry an item gets at logout, the order in which a full book is cut,
-- the time budget of the logout collection and the checkpoint after every item in the game.

local BOOK_KEY = "Synthetic-Alliance"
local UNIT_KEYS = { "DBMinBuyout", "DBRecent", "DBMarket" }

local function entryOf(book, id, source)
	for _, e in ipairs(book.items) do
		if e.id == id and e.source == source then
			return e
		end
	end
end

local function countBy(book)
	local n = { scan = 0, tsm = 0, auctionator = 0, vendor = 0 }
	for _, e in ipairs(book.items) do
		n[e.source] = n[e.source] + 1
	end
	return n
end

-- Every TSM_API call takes `ms` on the stub's clock (debugprofilestop).
local function slow(w, ms)
	local api = w.env.TSM_API
	for _, name in ipairs({ "ToItemString", "GetCustomPriceValue", "IsCustomPriceValid" }) do
		local real = api[name]
		api[name] = function(...)
			w.profileMs = w.profileMs + ms
			return real(...)
		end
	end
end

local function installAuctionator(w, prices)
	local calls = { n = 0 }
	w.env.Auctionator = { API = { v1 = {
		GetAuctionPriceByItemID = function(_, id)
			calls.n = calls.n + 1
			return prices[id]
		end,
		GetAuctionAgeByItemID = function() return 0 end,
	} } }
	w.addons.Auctionator = true
	return calls
end

local function ownAuctions(w, ids)
	local rows = {}
	for i, id in ipairs(ids) do
		rows[i] = { id = id, count = 1, unit = 500 }
	end
	S.db(w).chars[S.KEY] = S.db(w).chars[S.KEY] or {}
	S.db(w).chars[S.KEY].auctions = { at = S.NOW - 60, items = rows }
end

local function range(first, last)
	local ids = {}
	for id = first, last do
		ids[#ids + 1] = id
	end
	return ids
end

local function helpLine(w, pattern)
	return w.ns.Json.encode(w.ns.Slash.helpCard()):match(pattern)
end

describe("the TSM key check (9.5d)", function()
	local w

	before_each(function()
		w = S.login()
	end)

	it("remembers a yes for the session and asks a no again, at most once every 30 seconds for a key", function()
		local ready = false
		local valid = {}
		for _, key in ipairs(UNIT_KEYS) do
			valid[key] = function() return ready end
		end
		local t = w:enableTSM({ valid = valid, prices = { [2840] = { DBMinBuyout = 50 }, [2841] = { DBMinBuyout = 60 } } })
		local A = w.ns.Adapters.TSM
		assert.is_nil(A.entry(2840, S.NOW))
		assert.are.equal(3, t.count("IsCustomPriceValid"))
		assert.are.equal(0, t.count("GetCustomPriceValue"))
		-- within 30 seconds no key is asked again, whatever TSM would say now
		ready = true
		assert.is_nil(A.entry(2840, S.NOW + 10))
		assert.is_nil(A.entry(2840, S.NOW + 29))
		assert.are.equal(3, t.count("IsCustomPriceValid"))
		-- after 30 seconds the no is asked again and the price is there
		assert.are.equal(50, A.entry(2840, S.NOW + 30).unit)
		assert.are.equal(4, t.count("IsCustomPriceValid"))
		-- a yes is not asked again
		assert.are.equal(60, A.entry(2841, S.NOW + 31).unit)
		assert.are.equal(50, A.entry(2840, S.NOW + 4000).unit)
		assert.are.equal(4, t.count("IsCustomPriceValid"))
	end)

	it("a check that raises is asked again as well", function()
		local t = w:enableTSM({ prices = { [2840] = { DBMinBuyout = 50 } }, raises = { IsCustomPriceValid = true } })
		local A = w.ns.Adapters.TSM
		assert.is_nil(A.entry(2840, S.NOW))
		t.raises.IsCustomPriceValid = nil
		assert.is_nil(A.entry(2840, S.NOW + 5))
		assert.are.equal(50, A.entry(2840, S.NOW + 30).unit)
	end)

	it("a clock that went back does not lock a key out", function()
		local ready = false
		local t = w:enableTSM({ valid = { DBMinBuyout = function() return ready end },
			prices = { [2840] = { DBMinBuyout = 50 } } })
		assert.is_nil(w.ns.Adapters.TSM.entry(2840, S.NOW))
		ready = true
		assert.are.equal(50, w.ns.Adapters.TSM.entry(2840, S.NOW - 100).unit)
		assert.are.equal(2, t.count("IsCustomPriceValid", "DBMinBuyout"))
	end)

	it("the Help card says found, no prices yet while TSM accepts no key", function()
		local ready = false
		local valid = {}
		for _, key in ipairs(UNIT_KEYS) do
			valid[key] = function() return ready end
		end
		w:enableTSM({ valid = valid, prices = { [2840] = { DBMinBuyout = 50 } } })
		assert.are.equal("TSM: found, no prices yet.", helpLine(w, "TSM: [%a ,]+%."))
		ready = true
		-- the same second: the keys are not asked again yet
		assert.are.equal("TSM: found, no prices yet.", helpLine(w, "TSM: [%a ,]+%."))
		w.epoch = w.epoch + 30
		assert.are.equal("TSM: found.", helpLine(w, "TSM: [%a ,]+%."))
	end)
end)

describe("the saved price book (9.5)", function()
	local w

	before_each(function()
		w = S.login()
		w.ns.DataLoader.load()
		w.profileStep = 0.001 -- a clock that moves, as the game's does: one that stands still is no clock (9.5)
	end)

	local function professionItems(ids)
		w.ns.PriceSources.professionItems = function()
			return ids
		end
	end

	it("at logout a failed key check deletes no stored tsm price", function()
		professionItems({ 2840, 2841 })
		assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", {
			{ id = 2840, source = "tsm", unit = 5, at = S.NOW - 900, basis = "min", tsm = { market = 9 } },
			{ id = 2841, source = "tsm", unit = 6, at = S.NOW - 900, basis = "min" },
		}, S.NOW - 900))
		w:enableTSM({ valid = {}, prices = { [2840] = { DBMinBuyout = 50 }, [2841] = { DBMinBuyout = 60 } } })
		assert.is_true(w.ns.PriceSources.onLogout())
		local stored = w.ns.PriceSources.stored(BOOK_KEY)
		assert.are.same({ id = 2840, source = "tsm", unit = 5, at = S.NOW - 900, basis = "min", tsm = { market = 9 } },
			entryOf(stored, 2840, "tsm"))
		assert.are.equal(6, entryOf(stored, 2841, "tsm").unit)
	end)

	it("at logout a stored tsm entry is replaced by a new answer and kept when TSM gives nothing for the item",
		function()
			professionItems({ 2840, 2841 })
			assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", {
				{ id = 2840, source = "tsm", unit = 5, at = S.NOW - 900, basis = "min" },
				{ id = 2841, source = "tsm", unit = 6, at = S.NOW - 900, basis = "min" },
			}, S.NOW - 900))
			w:enableTSM({ prices = { [2840] = { DBMarket = 44 } } })
			assert.is_true(w.ns.PriceSources.onLogout())
			local stored = w.ns.PriceSources.stored(BOOK_KEY)
			assert.are.same({ 44, "market", S.NOW }, { entryOf(stored, 2840, "tsm").unit,
				entryOf(stored, 2840, "tsm").basis, entryOf(stored, 2840, "tsm").at })
			assert.are.same({ 6, S.NOW - 900 }, { entryOf(stored, 2841, "tsm").unit, entryOf(stored, 2841, "tsm").at })
		end)

	it("at logout an item gets one collected market entry, the one the price order ranks first; an own auction "
		.. "with a TSM average gets Auctionator's listing as well", function()
		professionItems({ 101, 102, 103, 104 })
		ownAuctions(w, { 105 })
		-- an Auctionator price saved earlier for an item TSM now has a lowest listing for
		assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance",
			{ { id = 101, source = "auctionator", unit = 77, at = S.NOW - 900 } }, S.NOW - 900))
		w:enableTSM({ prices = {
			[101] = { DBMinBuyout = 50 }, -- a lowest listing: TSM, and Auctionator is not kept
			[102] = { DBMarket = 60 }, -- an average: Auctionator's listing ranks first
			[104] = { DBMarket = 70 }, -- an average and nothing from Auctionator: TSM
			[105] = { DBMarket = 80, DBRegionSaleAvg = 90 }, -- an own auction: TSM with its detail, and the listing
		} })
		installAuctionator(w, { [101] = 55, [102] = 65, [103] = 75, [105] = 85 })
		assert.is_true(w.ns.PriceSources.onLogout())
		local stored = w.ns.PriceSources.stored(BOOK_KEY)
		local function sourcesOf(id)
			local out = {}
			for _, e in ipairs(stored.items) do
				if e.id == id then
					out[#out + 1] = e.source
				end
			end
			return out
		end
		assert.are.same({ "tsm" }, sourcesOf(101))
		assert.are.same({ "auctionator" }, sourcesOf(102))
		assert.are.same({ "auctionator" }, sourcesOf(103))
		assert.are.same({ "tsm" }, sourcesOf(104))
		-- an own auction whose TSM price is an average: both, so the helper picks the listing as the game does
		assert.are.same({ "tsm", "auctionator" }, sourcesOf(105))
		assert.are.same({ market = 80, regionSale = 90 }, entryOf(stored, 105, "tsm").tsm)
	end)

	it("TSM and Auctionator together leave the player's scan and merchant prices in the book (1,105 items)",
		function()
			local ids = range(1, 1105)
			professionItems(ids)
			local scans = {}
			for i = 1, 150 do
				scans[i] = { id = ids[i], source = "scan", unit = 40 + i, at = S.NOW - 3600, qty = 5,
					book = { { unit = 40 + i, qty = 5 } } }
			end
			assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", scans, S.NOW - 3600))
			for i = 151, 250 do
				S.db(w).merchant[ids[i]] = { unit = 10, at = S.NOW - 7 * 86400 }
			end
			local prices, auc = {}, {}
			for _, id in ipairs(ids) do
				prices[id] = { DBMinBuyout = 50 }
				auc[id] = 55
			end
			w:enableTSM({ prices = prices })
			installAuctionator(w, auc)
			assert.is_true(w.ns.PriceSources.onLogout())
			assert.are.same({ scan = 150, tsm = 1105, auctionator = 0, vendor = 100 },
				countBy(w.ns.PriceSources.stored(BOOK_KEY)))
		end)

	it("a book over its limit loses collected tsm and auctionator entries first, the oldest first", function()
		local entries = {}
		for i = 1, 150 do
			entries[#entries + 1] = { id = i, source = "scan", unit = 40, at = S.NOW - 90000, qty = 1 }
		end
		for i = 151, 250 do
			entries[#entries + 1] = { id = i, source = "vendor", unit = 10, at = S.NOW - 7 * 86400 }
		end
		for i = 1, 1900 do
			entries[#entries + 1] = { id = i, source = "tsm", unit = 50, at = S.NOW - (i <= 150 and 500 or 0),
				basis = "min" }
		end
		for i = 2001, 2100 do
			entries[#entries + 1] = { id = i, source = "auctionator", unit = 55, at = S.NOW - 10 }
		end
		assert.is_true(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", entries, S.NOW))
		local stored = w.ns.PriceSources.stored(BOOK_KEY)
		-- 2,250 entries, 250 too many: the 150 oldest tsm entries and the 100 auctionator entries go
		assert.are.same({ scan = 150, tsm = 1750, auctionator = 0, vendor = 100 }, countBy(stored))
		assert.is_nil(entryOf(stored, 1, "tsm"))
		assert.is_table(entryOf(stored, 151, "tsm"))
	end)

	it("when scan and vendor entries alone are too many, vendor prices go before scan entries", function()
		local entries = {}
		for i = 1, 2050 do
			entries[#entries + 1] = { id = i, source = "scan", unit = 40, at = S.NOW - i, qty = 1 }
		end
		for i = 3001, 3050 do
			entries[#entries + 1] = { id = i, source = "vendor", unit = 10, at = S.NOW }
		end
		assert.is_true(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", entries, S.NOW))
		local stored = w.ns.PriceSources.stored(BOOK_KEY)
		assert.are.same({ scan = 2000, tsm = 0, auctionator = 0, vendor = 0 }, countBy(stored))
		assert.is_nil(entryOf(stored, 2050, "scan")) -- the oldest scan entries went
		assert.is_table(entryOf(stored, 1, "scan"))
	end)
end)

describe("the time budget of the logout collection (9.5)", function()
	local w

	before_each(function()
		w = S.login()
		w.ns.DataLoader.load()
		w.profileStep = 0.001 -- a clock that moves, as the game's does: one that stands still is no clock
	end)

	local function setup(ms)
		local ids = range(1, 600)
		w.ns.PriceSources.professionItems = function()
			return ids
		end
		local own = range(9001, 9010)
		ownAuctions(w, own)
		local prices, old = {}, {}
		for _, id in ipairs(ids) do
			prices[id] = { DBMinBuyout = 50 }
			old[#old + 1] = { id = id, source = "tsm", unit = 7, at = S.NOW - 900, basis = "min" }
		end
		for _, id in ipairs(own) do
			prices[id] = { DBMinBuyout = 50, DBMarket = 60, DBRecent = 61, DBHistorical = 62, DBRegionMarketAvg = 63,
				DBRegionSaleAvg = 64, avgSell = 65, DBNumAuctions = 3 }
		end
		assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", old, S.NOW - 900))
		local t = w:enableTSM({ prices = prices })
		slow(w, ms)
		return t, ids, own
	end

	it("stops asking after 150 ms, own auctions first, and what was not asked keeps its stored price", function()
		local t, ids, own = setup(1) -- every TSM call takes 1 ms
		local before = w.profileMs
		assert.is_true(w.ns.PriceSources.onLogout())
		local took = w.profileMs - before
		-- the budget, plus at most the item that was being asked when it ran out (9 calls for an own auction)
		assert.is_true(took >= 150 and took <= 150 + 9, "took " .. took .. " ms")
		local stored = w.ns.PriceSources.stored(BOOK_KEY)
		for _, id in ipairs(own) do
			assert.are.same({ market = 60, recent = 61, historical = 62, regionMarket = 63, regionSale = 64, avgSell = 65,
				num = 3 }, entryOf(stored, id, "tsm").tsm)
		end
		local fresh, kept = 0, 0
		for _, id in ipairs(ids) do
			local e = entryOf(stored, id, "tsm")
			if e.at == S.NOW then
				fresh = fresh + 1
				assert.are.equal(50, e.unit)
			else
				kept = kept + 1
				assert.are.same({ 7, S.NOW - 900 }, { e.unit, e.at })
			end
		end
		assert.is_true(fresh >= 10 and fresh < 60, "fresh: " .. fresh)
		assert.are.equal(600, fresh + kept)
		assert.are.equal(10 + fresh, t.count("ToItemString"))
		-- the Help card of the next session says so
		assert.are.same({ at = S.NOW, items = 610, asked = 10 + fresh }, S.db(w).chars[S.KEY].logoutPrices)
		assert.are.equal("Prices at the last logout: " .. (10 + fresh) .. " of 610 items asked, then time ran out. "
			.. "The others keep their saved prices, if they have one.", helpLine(w, "Prices at the last logout: [^\"]+"))
	end)

	it("asks every item when there is time, and says so", function()
		local t = setup(0)
		assert.is_true(w.ns.PriceSources.onLogout())
		assert.are.equal(610, t.count("ToItemString"))
		assert.are.same({ at = S.NOW, items = 610, asked = 610 }, S.db(w).chars[S.KEY].logoutPrices)
		assert.are.equal("Prices at the last logout: all 610 items asked.",
			helpLine(w, "Prices at the last logout: [^\"]+"))
	end)

	it("the Help card has no such line before the first logout with the addon", function()
		assert.is_nil(helpLine(w, "Prices at the last logout"))
	end)

	it("the budget is not spent on the addon's own stored prices: scan and merchant entries are always saved",
		function()
			setup(200) -- one TSM call is longer than the whole budget
			S.db(w).merchant[5] = { unit = 10, at = S.NOW - 50 }
			assert.is_true(w.ns.PriceSources.onLogout())
			assert.are.equal(10, entryOf(w.ns.PriceSources.stored(BOOK_KEY), 5, "vendor").unit)
		end)
end)

-- 1,105 profession items and 200 own auctions, as in the review: more than a slow TradeSkillMaster answers in
-- one logout. Every TSM_API call takes `ms` on the stub's clock.
local function bigWorld(w, ms, price)
	local ids = range(1, 1105)
	w.ns.PriceSources.professionItems = function()
		return ids
	end
	local own = range(3000001, 3000200)
	ownAuctions(w, own)
	local prices = {}
	for _, list in ipairs({ ids, own }) do
		for _, id in ipairs(list) do
			prices[id] = price
		end
	end
	local t = w:enableTSM({ prices = prices })
	if ms > 0 then
		slow(w, ms)
	end
	return t, ids, own
end

-- How many items have a collected price in the saved book, and how many of them are own auctions.
local function collected(w)
	local seen, n, own = {}, 0, 0
	for _, e in ipairs(w.ns.PriceSources.stored(BOOK_KEY).items) do
		if (e.source == "tsm" or e.source == "auctionator") and not seen[e.id] then
			seen[e.id] = true
			n = n + 1
			if e.id > 3000000 then
				own = own + 1
			end
		end
	end
	return n, own
end

describe("the order of the logout collection (9.5)", function()
	local w

	before_each(function()
		w = S.login()
		w.ns.DataLoader.load()
	end)

	it("asks what has no saved price first, so every logout gets further (0.2 ms a call)", function()
		bigWorld(w, 0.2, { DBMinBuyout = 50, DBMarket = 60 })
		local counts, owns, times = {}, {}, {}
		for i = 1, 6 do
			w.epoch = w.epoch + 3600
			times[i] = w.epoch
			assert.is_true(w.ns.PriceSources.onLogout())
			counts[i], owns[i] = collected(w)
			if i > 1 then
				assert.is_true(counts[i] > counts[i - 1], "logout " .. i .. ": " .. counts[i] .. " after " .. counts[i - 1])
			end
		end
		-- an own auction costs 9 calls: 83 of them fill the 150 ms of the first logout, after the key check; a
		-- profession item costs 2
		assert.are.same({ 83, 167, 200, 200, 200, 200 }, owns)
		assert.are.same({ 83, 167, 427, 802, 1177, 1305 }, counts)
		-- when nothing is without a price the oldest saved one is asked again first, own auctions before the rest
		local stored = w.ns.PriceSources.stored(BOOK_KEY)
		assert.are.equal(times[6], entryOf(stored, 3000001, "tsm").at) -- saved at the first logout, asked again now
		assert.are.equal(times[3], entryOf(stored, 3000200, "tsm").at) -- saved at the third, not its turn yet
		assert.are.equal(times[3], entryOf(stored, 1, "tsm").at) -- a profession item waits for the own auctions
	end)

	it("the same when the own auctions alone are more than a logout can ask (0.5 ms a call)", function()
		bigWorld(w, 0.5, { DBMarket = 60, DBRegionSaleAvg = 50 })
		local counts, owns = {}, {}
		for i = 1, 7 do
			w.epoch = w.epoch + 3600
			assert.is_true(w.ns.PriceSources.onLogout())
			counts[i], owns[i] = collected(w)
		end
		-- 33 or 34 own auctions a logout until all 200 have a price, then the profession items
		assert.are.same({ 33, 67, 101, 135, 169, 200, 200 }, owns)
		assert.are.same({ 33, 67, 101, 135, 169, 206, 281 }, counts)
	end)

	it("inside a group the item without a saved collected price comes first, then the oldest, then the lowest id",
		function()
			w.ns.PriceSources.professionItems = function()
				return { 11, 12, 13, 14, 15 }
			end
			ownAuctions(w, { 21, 22, 23 })
			assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", {
				{ id = 11, source = "tsm", unit = 5, at = S.NOW - 100, basis = "min" },
				{ id = 12, source = "auctionator", unit = 5, at = S.NOW - 300 },
				{ id = 13, source = "scan", unit = 5, at = S.NOW - 900, qty = 1 }, -- a scan is no collected price
				{ id = 15, source = "tsm", unit = 5, at = S.NOW - 300, basis = "market" },
				{ id = 15, source = "auctionator", unit = 5, at = S.NOW - 200 }, -- the newest of an item's entries counts
				{ id = 21, source = "tsm", unit = 5, at = S.NOW - 50, basis = "min" },
				{ id = 23, source = "tsm", unit = 5, at = S.NOW - 70, basis = "min" },
			}, S.NOW - 50))
			local t = w:enableTSM({ prices = {} })
			w.profileStep = 0.001
			assert.is_true(w.ns.PriceSources.onLogout())
			local order = {}
			for _, call in ipairs(t.calls) do
				if call[1] == "ToItemString" then
					order[#order + 1] = tonumber(call[2]:match("^item:(%d+)$"))
				end
			end
			-- nothing saved: the own auction 22, then the profession items 13 and 14; then the saved ones, the own
			-- auctions first (23 before 21), then 12 (300 s), 15 (200 s) and 11 (100 s)
			assert.are.same({ 22, 13, 14, 23, 21, 12, 15, 11 }, order)
		end)
end)

describe("the logout collection without a usable clock (9.5)", function()
	local w

	before_each(function()
		w = S.login()
		w.ns.DataLoader.load()
	end)

	local function backwards()
		local v = 1e6
		return function()
			v = v - 100
			return v
		end
	end
	local CASES = {
		{ "is missing", nil },
		{ "returns nothing", function() return nil end },
		{ "returns a text", function() return "soon" end },
		{ "returns NaN", function() return 0 / 0 end },
		{ "returns infinity", function() return math.huge end },
		{ "raises", function() error("stub: no clock", 0) end },
		{ "runs backwards", backwards },
		{ "stands still", function() return 5 end },
	}

	for _, case in ipairs(CASES) do
		it("debugprofilestop " .. case[1] .. ": no error, 300 items asked, own auctions first, and Help says so",
			function()
				local t, ids = bigWorld(w, 0, { DBMinBuyout = 50, DBMarket = 60 })
				-- a scan entry and a merchant price are saved whatever the clock does
				assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance",
					{ { id = ids[1105], source = "scan", unit = 40, at = S.NOW - 3600, qty = 5 } }, S.NOW - 3600))
				S.db(w).merchant[ids[1104]] = { unit = 10, at = S.NOW - 86400 }
				local clock = case[2]
				if case[1] == "runs backwards" then
					clock = clock()
				end
				rawset(w.env, "debugprofilestop", clock)
				assert.is_true(w.ns.PriceSources.onLogout())
				assert.are.equal(300, t.count("ToItemString"))
				local n, own = collected(w)
				assert.are.same({ 300, 200 }, { n, own })
				local stored = w.ns.PriceSources.stored(BOOK_KEY)
				assert.are.equal(40, entryOf(stored, ids[1105], "scan").unit)
				assert.are.equal(10, entryOf(stored, ids[1104], "vendor").unit)
				assert.are.same({ at = S.NOW, items = 1305, asked = 300, noClock = true },
					S.db(w).chars[S.KEY].logoutPrices)
				assert.are.equal("Prices at the last logout: 300 of 1305 items asked. The game gave no usable clock, so "
					.. "the addon stopped at a fixed count. The others keep their saved prices, if they have one.",
					helpLine(w, "Prices at the last logout: [^\"]+"))
			end)
	end

	it("a clock that stops going up is found out within 50 items", function()
		local t = bigWorld(w, 0, { DBMinBuyout = 50, DBMarket = 60 })
		local reads = 0
		rawset(w.env, "debugprofilestop", function()
			reads = reads + 1
			return math.min(reads, 120) * 0.001 -- goes up for 120 readings, then stands still
		end)
		assert.is_true(w.ns.PriceSources.onLogout())
		-- 300 items are the bound once the clock is no clock
		assert.are.equal(300, t.count("ToItemString"))
		assert.is_true(S.db(w).chars[S.KEY].logoutPrices.noClock)
		-- one that stops late has asked more than 300 already: the collection ends there
		w = S.login()
		w.ns.DataLoader.load()
		t = bigWorld(w, 0, { DBMinBuyout = 50, DBMarket = 60 })
		reads = 0
		rawset(w.env, "debugprofilestop", function()
			reads = reads + 1
			return math.min(reads, 401) * 0.001
		end)
		assert.is_true(w.ns.PriceSources.onLogout())
		assert.are.equal(449, t.count("ToItemString"))
		assert.are.same({ at = S.NOW, items = 1305, asked = 449, noClock = true }, S.db(w).chars[S.KEY].logoutPrices)
	end)

	it("with fewer items than the bound everything is asked, and Help says all were", function()
		w.ns.PriceSources.professionItems = function()
			return range(1, 120)
		end
		local prices = {}
		for id = 1, 120 do
			prices[id] = { DBMinBuyout = 50 }
		end
		local t = w:enableTSM({ prices = prices })
		rawset(w.env, "debugprofilestop", nil)
		assert.is_true(w.ns.PriceSources.onLogout())
		assert.are.equal(120, t.count("ToItemString"))
		assert.are.equal("Prices at the last logout: all 120 items asked.",
			helpLine(w, "Prices at the last logout: [^\"]+"))
	end)

	it("the clock is read through Safe, so it is in the manifest", function()
		assert.is_true(S.contains(w.ns.Safe.manifest.functions, "debugprofilestop"))
	end)
end)

describe("the checkpoint while TSM is asked (9.5, 9.6)", function()
	local w

	before_each(function()
		w = S.login()
	end)

	it("comes after every item TSM is asked about, never under pcall", function()
		local prices, ids = {}, {}
		for id = 1, 120 do
			ids[id] = id
			prices[id] = { DBMinBuyout = 10 + id }
		end
		local t = w:enableTSM({ prices = prices })
		installAuctionator(w, {})
		local depth, under = 0, 0
		local real = w.env.pcall
		rawset(w.env, "pcall", function(...)
			depth = depth + 1
			local res = { real(...) }
			depth = depth - 1
			return unpack(res, 1, table.maxn(res))
		end)
		-- the number of TSM calls made when each checkpoint comes: the longest stretch without one
		local last, longest, during = 0, 0, 0
		local book = w.ns.PriceSources.collect(ids, S.NOW, { checkpoint = function()
			if depth > 0 then
				under = under + 1
			end
			if #t.calls > last then
				during = during + 1
				longest = math.max(longest, #t.calls - last)
				last = #t.calls
			end
		end })
		rawset(w.env, "pcall", real)
		assert.are.equal(120, #book.items)
		assert.are.equal(0, under)
		assert.are.equal(#t.calls, last) -- a checkpoint came after the last item too
		assert.are.equal(120, during)
		-- one item is an item string and a value; the first also checks a key
		assert.are.equal(3, longest)
	end)

	it("in the game no frame is longer than the slice plus one item, however slow TSM is", function()
		local prices, ids = {}, {}
		for id = 1, 200 do
			ids[id] = id
			prices[id] = { DBMarket = 10 + id } -- the dearest case of the buy path: an item string and three values
		end
		local t = w:enableTSM({ prices = prices })
		slow(w, 1)
		S.tool(w, "priced_tool", function(ctx)
			local card = w.ns.Cards.new(ctx, "whatnext", "Priced")
			card.sections[1] = { lines = w.ns.Json.array({ "done" }) }
			card.sources[1] = { name = "Test" }
			return card, {}
		end)
		w.ns.Tools.priceItems = function()
			return ids
		end
		local longest, frames = 0, 0
		local before = w.profileMs
		assert.is_true(w.ns.Runner.run("priced_tool", {}))
		longest = w.profileMs - before
		while w.ns.Runner.busy() and frames < 5000 do
			before = w.profileMs
			w:frame()
			longest = math.max(longest, w.profileMs - before)
			frames = frames + 1
		end
		assert.is_false(w.ns.Runner.busy())
		assert.are.equal(200 * 4 + 3, #t.calls)
		-- 8 ms a slice (Runner), one item of 4 ms on top at most, and the three key checks in the first frame
		assert.is_true(longest <= 8 + 4 + 3, "longest frame: " .. longest .. " ms")
		assert.is_true(frames >= 60, "frames: " .. frames)
	end)
end)
