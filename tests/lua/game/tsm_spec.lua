local S = require("tests.lua.stub.support")
local helper = require("tests.lua.helper")

-- TradeSkillMaster as a price source (contract 9.5d, 5.3, 11.1): the adapter Game/Adapters/TSM.lua and its
-- provider. The stub's TSM_API (world:enableTSM) models only what TSM's public page documents.

local BOOK_KEY = "Synthetic-Alliance"
local KEYS = { "DBMinBuyout", "DBMarket", "DBRecent", "DBHistorical", "DBRegionMarketAvg", "DBRegionHistorical",
	"DBRegionSaleAvg", "avgSell", "DBNumAuctions" }

local function entryOf(book, id, source)
	for _, e in ipairs(book.items) do
		if e.id == id and e.source == source then
			return e
		end
	end
end

local function sources(book, id)
	local out = {}
	for _, e in ipairs(book.items) do
		if e.id == id then
			out[#out + 1] = e.source
		end
	end
	return out
end

describe("the TSM adapter (9.5d)", function()
	local w, TSM

	before_each(function()
		w = S.login()
		TSM = w.ns.Adapters.TSM
	end)

	describe("whether TSM is there", function()
		it("is not available without TradeSkillMaster, and asks for nothing", function()
			assert.is_false(TSM.available())
			assert.is_nil(TSM.entry(2840, S.NOW))
			assert.is_nil(TSM.detail(2840, S.NOW))
			assert.is_false(S.contains(w.ns.PriceSources.availableNames(), "tsm"))
			assert.are.same({}, w.ns.Safe.undeclared())
		end)

		it("a TSM_API global without the addon being loaded is not used", function()
			local t = w:enableTSM({ prices = { [2840] = { DBMinBuyout = 50 } } })
			w.addons.TradeSkillMaster = nil
			assert.is_false(TSM.available())
			assert.is_nil(TSM.entry(2840, S.NOW))
			assert.are.equal(0, #t.calls)
		end)

		it("is not available when one of the three documented functions is missing", function()
			for _, name in ipairs({ "ToItemString", "GetCustomPriceValue", "IsCustomPriceValid" }) do
				local world = S.login()
				world:enableTSM({ missing = { [name] = true }, prices = { [2840] = { DBMinBuyout = 50 } } })
				assert.is_false(world.ns.Adapters.TSM.available(), name)
				assert.is_nil(world.ns.Adapters.TSM.entry(2840, S.NOW), name)
			end
		end)

		it("is available with the addon loaded and the three functions there", function()
			w:enableTSM()
			assert.is_true(TSM.available())
			assert.is_true(S.contains(w.ns.PriceSources.availableNames(), "tsm"))
		end)

		it("a TSM_API that is not a table, or a secret, is no TSM", function()
			w:enableTSM()
			rawset(w.env, "TSM_API", "text")
			assert.is_false(TSM.available())
			rawset(w.env, "TSM_API", w:secretTable({}))
			assert.is_false(TSM.available())
		end)
	end)

	describe("the price to buy one item now", function()
		it("is DBMinBuyout, and the entry says so", function()
			w:enableTSM({ prices = { [2840] = { DBMinBuyout = 48, DBRecent = 60, DBMarket = 55 } } })
			assert.are.same({ id = 2840, source = "tsm", unit = 48, at = S.NOW, basis = "min" }, TSM.entry(2840, S.NOW))
		end)

		it("else DBRecent, else DBMarket", function()
			w:enableTSM({ prices = { [2840] = { DBRecent = 60, DBMarket = 55 }, [2841] = { DBMarket = 77 } } })
			assert.are.same({ id = 2840, source = "tsm", unit = 60, at = S.NOW, basis = "recent" },
				TSM.entry(2840, S.NOW))
			assert.are.same({ id = 2841, source = "tsm", unit = 77, at = S.NOW, basis = "market" },
				TSM.entry(2841, S.NOW))
		end)

		it("is nothing when none of the three answers, whatever else TSM knows", function()
			w:enableTSM({ prices = { [2840] = { DBHistorical = 60, DBRegionSaleAvg = 55 } } })
			assert.is_nil(TSM.entry(2840, S.NOW))
			assert.is_nil(TSM.detail(2840, S.NOW))
		end)

		it("stops at the first key that answers", function()
			local t = w:enableTSM({ prices = { [2840] = { DBMinBuyout = 48, DBRecent = 60, DBMarket = 55 } } })
			TSM.entry(2840, S.NOW)
			assert.are.equal(1, t.count("ToItemString"))
			assert.are.equal(1, t.count("GetCustomPriceValue"))
			assert.are.equal(1, t.count("GetCustomPriceValue", "DBMinBuyout"))
		end)

		it("asks at most the three unit keys for an item, in the order min, recent, market", function()
			local t = w:enableTSM({ prices = { [2840] = { DBHistorical = 9 } } })
			TSM.entry(2840, S.NOW)
			local asked = {}
			for _, c in ipairs(t.calls) do
				if c[1] == "GetCustomPriceValue" then
					asked[#asked + 1] = c[2]
				end
			end
			assert.are.same({ "DBMinBuyout", "DBRecent", "DBMarket" }, asked)
		end)

		it("the time of the entry is the moment TSM was asked", function()
			w:enableTSM({ prices = { [2840] = { DBMinBuyout = 48 } } })
			assert.are.equal(S.NOW + 77, TSM.entry(2840, S.NOW + 77).at)
		end)
	end)

	describe("the item string", function()
		it("comes from ToItemString, asked with the WoW item string item:<id>, and is passed on as it came", function()
			local t = w:enableTSM({ prices = { [2840] = { DBMinBuyout = 48 } } })
			TSM.entry(2840, S.NOW)
			assert.are.same({ "ToItemString", "item:2840" }, t.calls[1])
			assert.are.same({ "GetCustomPriceValue", "DBMinBuyout", "<tsm 2840>" }, t.calls[#t.calls])
			assert.are.equal(1, t.count("ToItemString"))
			assert.are.same({}, t.handBuilt)
		end)

		it("whatever text ToItemString returns is used unchanged", function()
			local t = w:enableTSM({ prices = { [2840] = { DBMinBuyout = 48 } },
				itemString = function() return "anything::at all" end })
			assert.are.equal(48, TSM.entry(2840, S.NOW).unit)
			assert.are.equal("anything::at all", t.calls[#t.calls][3])
		end)

		it("no item string is no price: nil, another type, an empty text, a secret, a raise", function()
			for _, give in ipairs({
				function() return nil end,
				function() return 2840 end,
				function() return "" end,
				function() return {} end,
				function() return w:secret("i:2840") end,
				function() error("boom") end,
			}) do
				local t = w:enableTSM({ prices = { [2840] = { DBMinBuyout = 48 } }, itemString = give })
				local e
				assert.has_no.errors(function()
					e = TSM.entry(2840, S.NOW)
				end)
				assert.is_nil(e)
				assert.are.equal(0, t.count("GetCustomPriceValue"))
			end
		end)

		it("an id that is not a positive whole number asks nothing", function()
			local t = w:enableTSM()
			for _, id in ipairs({ 0, -4, 2.5, "2840", 1 / 0 }) do
				assert.is_nil(TSM.entry(id, S.NOW))
			end
			assert.are.equal(0, t.count("ToItemString"))
		end)
	end)

	describe("which keys are used", function()
		it("asks IsCustomPriceValid once per key in a session", function()
			local t = w:enableTSM({ prices = { [2840] = { DBMarket = 5 }, [2841] = { DBMarket = 6 } } })
			TSM.entry(2840, S.NOW)
			TSM.entry(2841, S.NOW)
			TSM.detail(2840, S.NOW)
			TSM.detail(2841, S.NOW)
			for _, key in ipairs(KEYS) do
				assert.is_true(t.count("IsCustomPriceValid", key) <= 1, key)
			end
			assert.are.equal(1, t.count("IsCustomPriceValid", "DBMinBuyout"))
			assert.are.equal(1, t.count("IsCustomPriceValid", "DBMarket"))
		end)

		it("never asks a value for a key TSM does not accept", function()
			local t = w:enableTSM({ valid = { DBMarket = true, DBHistorical = true },
				prices = { [2840] = { DBMinBuyout = 48, DBRecent = 60, DBMarket = 55, DBHistorical = 70, avgSell = 80 } } })
			assert.are.same({ id = 2840, source = "tsm", unit = 55, at = S.NOW, basis = "market",
				tsm = { market = 55, historical = 70 } }, TSM.detail(2840, S.NOW))
			for _, c in ipairs(t.calls) do
				if c[1] == "GetCustomPriceValue" then
					assert.is_true(c[2] == "DBMarket" or c[2] == "DBHistorical", c[2])
				end
			end
		end)

		it("a key whose check raises, or answers anything but true, is not used", function()
			local t = w:enableTSM({
				valid = { DBMinBuyout = function() error("boom") end, DBRecent = function() return 1 end,
					DBMarket = function() return w:secret(true) end },
				prices = { [2840] = { DBMinBuyout = 48, DBRecent = 60, DBMarket = 55 } } })
			assert.is_nil(TSM.entry(2840, S.NOW))
			assert.are.equal(0, t.count("GetCustomPriceValue"))
		end)

		it("only ever names the nine documented keys: no sale rate, no sold per day", function()
			local t = w:enableTSM({ prices = { [2840] = { DBMinBuyout = 48 } } })
			TSM.entry(2840, S.NOW)
			TSM.detail(2840, S.NOW)
			local documented = {}
			for _, key in ipairs(KEYS) do
				documented[key] = true
			end
			for _, c in ipairs(t.calls) do
				if c[1] ~= "ToItemString" then
					assert.is_true(documented[c[2]], tostring(c[2]))
				end
			end
		end)
	end)

	describe("what counts as a value", function()
		it("a float is rounded to whole copper", function()
			w:enableTSM({ prices = { [2840] = { DBMinBuyout = 48.4 }, [2841] = { DBMinBuyout = 48.5 } } })
			assert.are.equal(48, TSM.entry(2840, S.NOW).unit)
			assert.are.equal(49, TSM.entry(2841, S.NOW).unit)
		end)

		it("nil, zero, a negative, a fraction below one, NaN, infinity, a text, a table and a secret are nothing",
			function()
				local junk = { 0, -5, 0.4, 0 / 0, 1 / 0, "48", {}, true }
				for i = 1, #junk do
					local world = S.login()
					world:enableTSM({ prices = { [2840] = { DBMinBuyout = junk[i], DBRecent = 61 } } })
					local e = world.ns.Adapters.TSM.entry(2840, S.NOW)
					assert.are.same({ 61, "recent" }, { e.unit, e.basis }, tostring(junk[i]))
				end
				w:enableTSM({ prices = { [2840] = { DBMinBuyout = w:secret(48), DBRecent = 61 } } })
				assert.are.equal("recent", TSM.entry(2840, S.NOW).basis)
			end)

		it("TSM's own answer for no value, nil and an error text, is nothing and no error", function()
			w:enableTSM({ prices = { [2840] = { DBMinBuyout = function() return nil, "Invalid custom price" end,
				DBMarket = 12 } } })
			assert.are.same({ 12, "market" }, { TSM.entry(2840, S.NOW).unit, TSM.entry(2840, S.NOW).basis })
		end)

		it("a call that raises is nothing for that key, and the next key is still asked", function()
			w:enableTSM({ prices = { [2840] = { DBMinBuyout = function() error("boom") end, DBRecent = 33 } } })
			local e
			assert.has_no.errors(function()
				e = TSM.entry(2840, S.NOW)
			end)
			assert.are.same({ 33, "recent" }, { e.unit, e.basis })
		end)

		it("when every function raises there is no entry and no error", function()
			w:enableTSM({ raises = { ToItemString = true, GetCustomPriceValue = true, IsCustomPriceValid = true },
				prices = { [2840] = { DBMinBuyout = 48 } } })
			assert.has_no.errors(function()
				assert.is_nil(TSM.entry(2840, S.NOW))
				assert.is_nil(TSM.detail(2840, S.NOW))
			end)
		end)
	end)

	describe("the detail values (for listing advice)", function()
		it("travel in the entry's tsm table, each under its own name", function()
			w:enableTSM({ prices = { [2840] = { DBMinBuyout = 48, DBMarket = 55, DBRecent = 52, DBHistorical = 60,
				DBRegionMarketAvg = 58, DBRegionSaleAvg = 50, avgSell = 49, DBNumAuctions = 12,
				DBRegionHistorical = 999 } } })
			assert.are.same({ id = 2840, source = "tsm", unit = 48, at = S.NOW, basis = "min", tsm = { market = 55,
				recent = 52, historical = 60, regionMarket = 58, regionSale = 50, avgSell = 49, num = 12 } },
				TSM.detail(2840, S.NOW))
		end)

		it("leave out what TSM does not know, and the whole table when it knows none", function()
			w:enableTSM({ prices = { [2840] = { DBMinBuyout = 48, DBRegionSaleAvg = 50.6, DBMarket = 0 },
				[2841] = { DBMinBuyout = 9 } } })
			assert.are.same({ regionSale = 51 }, TSM.detail(2840, S.NOW).tsm)
			assert.is_nil(TSM.detail(2841, S.NOW).tsm)
			assert.are.equal(9, TSM.detail(2841, S.NOW).unit)
		end)

		it("the entry is a valid price book entry", function()
			w:enableTSM({ prices = { [2840] = { DBMinBuyout = 48, DBMarket = 55, DBNumAuctions = 3 } } })
			local book = { v = 1, at = S.NOW, items = { TSM.detail(2840, S.NOW) } }
			local ok, errors = w.ns.Schema.validate("prices", book)
			assert.is_true(ok, errors and errors[1] and (errors[1].path .. " " .. errors[1].message))
		end)

		it("the buy path asks none of the detail keys", function()
			local t = w:enableTSM({ prices = { [2840] = { DBMinBuyout = 48, DBMarket = 55, DBHistorical = 60 } } })
			local e = TSM.entry(2840, S.NOW)
			assert.is_nil(e.tsm)
			assert.are.equal(0, t.count("GetCustomPriceValue", "DBHistorical"))
			assert.are.equal(0, t.count("GetCustomPriceValue", "DBMarket"))
		end)
	end)
end)

describe("the tsm price provider (9.5, 9.5d)", function()
	local w

	before_each(function()
		w = S.login()
	end)

	local function installAuctionator(prices)
		w.env.Auctionator = { API = { v1 = {
			GetAuctionPriceByItemID = function(_, id) return prices[id] end,
			GetAuctionAgeByItemID = function() return 1 end,
		} } }
		w.addons.Auctionator = true
	end

	local function storeScan(id, unit)
		assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance",
			{ { id = id, source = "scan", unit = unit, at = S.NOW - 60, qty = 3 } }, S.NOW))
	end

	it("collect gives every source of an item in the order scan, tsm, auctionator, vendor", function()
		storeScan(2835, 40)
		w:enableTSM({ prices = { [2835] = { DBMinBuyout = 39 }, [2841] = { DBMarket = 88 } } })
		installAuctionator({ [2835] = 38, [2841] = 80 })
		S.db(w).merchant[2835] = { unit = 100, at = S.NOW - 10 }
		local book = w.ns.PriceSources.collect({ 2841, 2835 }, S.NOW)
		assert.are.same({ "scan", "tsm", "auctionator", "vendor" }, sources(book, 2835))
		assert.are.same({ "tsm", "auctionator" }, sources(book, 2841))
		assert.are.same({ 39, "min", S.NOW }, { entryOf(book, 2835, "tsm").unit, entryOf(book, 2835, "tsm").basis,
			entryOf(book, 2835, "tsm").at })
		assert.is_truthy(w.ns.Codec.encode("prices", book))
	end)

	it("the core Prices module takes a TSM lowest listing before Auctionator, a TSM average after it, the scan first",
		function()
		w:enableTSM({ prices = { [2835] = { DBMinBuyout = 39 }, [2841] = { DBMarket = 88 }, [2840] = { DBMarket = 70 } } })
		installAuctionator({ [2835] = 38, [2841] = 80 })
		local book = w.ns.PriceSources.collect({ 2841, 2835, 2840 }, S.NOW)
		assert.are.equal("tsm", w.ns.Prices.best(book, nil, 2835, S.NOW).source)
		-- 5.3: a TSM average does not outrank a listing Auctionator saw
		assert.are.equal("auctionator", w.ns.Prices.best(book, nil, 2841, S.NOW).source)
		assert.are.same({ "tsm", "market" }, { w.ns.Prices.best(book, nil, 2840, S.NOW).source,
			w.ns.Prices.best(book, nil, 2840, S.NOW).basis })
		storeScan(2835, 40)
		book = w.ns.PriceSources.collect({ 2841, 2835 }, S.NOW)
		assert.are.equal("scan", w.ns.Prices.best(book, nil, 2835, S.NOW).source)
	end)

	it("without TSM the Auctionator price is still used", function()
		installAuctionator({ [2835] = 38 })
		local book = w.ns.PriceSources.collect({ 2835 }, S.NOW)
		assert.are.same({ "auctionator" }, sources(book, 2835))
		assert.are.equal("auctionator", w.ns.Prices.best(book, nil, 2835, S.NOW).source)
	end)

	it("asks the detail values only for the items named in opts.detail", function()
		local t = w:enableTSM({ prices = { [2835] = { DBMinBuyout = 39, DBMarket = 45 },
			[2841] = { DBMinBuyout = 70, DBMarket = 88 } } })
		local book = w.ns.PriceSources.collect({ 2835, 2841 }, S.NOW, { detail = { 2841 } })
		assert.is_nil(entryOf(book, 2835, "tsm").tsm)
		assert.are.same({ market = 88 }, entryOf(book, 2841, "tsm").tsm)
		-- the buy path of 2835: its item string and one value
		local for2835 = 0
		for _, c in ipairs(t.calls) do
			if c[2] == "item:2835" or c[3] == "<tsm 2835>" then
				for2835 = for2835 + 1
			end
		end
		assert.are.equal(2, for2835)
		assert.is_truthy(w.ns.Codec.encode("prices", book))
	end)

	it("a plan's worth of items costs four TSM calls each on the buy path at the most, and three key checks", function()
		local prices, ids = {}, {}
		for id = 1, 300 do
			ids[id] = id
			prices[id] = { DBMarket = 10 + id }
		end
		local t = w:enableTSM({ prices = prices })
		local book = w.ns.PriceSources.collect(ids, S.NOW)
		assert.are.equal(300, #book.items)
		-- only DBMarket answers: an item string and all three unit keys for every item
		assert.are.equal(300 * 4 + 3, #t.calls)
		assert.are.equal(300, t.count("ToItemString"))
		assert.are.equal(900, t.count("GetCustomPriceValue"))
		assert.are.equal(3, t.count("IsCustomPriceValid"))
	end)

	it("calls the checkpoint after every item TSM is asked about, never under pcall", function()
		local prices, ids = {}, {}
		for id = 1, 120 do
			ids[id] = id
			prices[id] = { DBMinBuyout = 10 + id }
		end
		local t = w:enableTSM({ prices = prices })
		installAuctionator({})
		local depth, checkpoints, under = 0, 0, 0
		local seen = 0
		local real = w.env.pcall
		rawset(w.env, "pcall", function(...)
			depth = depth + 1
			local res = { real(...) }
			depth = depth - 1
			return unpack(res, 1, table.maxn(res))
		end)
		local book = w.ns.PriceSources.collect(ids, S.NOW, { checkpoint = function()
			-- only the checkpoints that follow a TSM call count: other providers have their own
			if #t.calls > seen then
				seen = #t.calls
				checkpoints = checkpoints + 1
			end
			if depth > 0 then
				under = under + 1
			end
		end })
		rawset(w.env, "pcall", real)
		assert.are.equal(120, #book.items)
		assert.are.equal(0, under)
		assert.are.equal(120, checkpoints)
	end)

	it("opts.only asks one provider and leaves TSM alone", function()
		storeScan(2835, 40)
		local t = w:enableTSM({ prices = { [2835] = { DBMinBuyout = 39 } } })
		local book = w.ns.PriceSources.collect({ 2835 }, S.NOW, { only = "scan" })
		assert.are.same({ "scan" }, sources(book, 2835))
		assert.are.equal(0, #t.calls)
	end)

	it("a TSM that raises everywhere contributes nothing and the other sources still do", function()
		storeScan(2835, 40)
		w:enableTSM({ raises = { ToItemString = true, GetCustomPriceValue = true, IsCustomPriceValid = true } })
		installAuctionator({ [2835] = 38 })
		local book
		assert.has_no.errors(function()
			book = w.ns.PriceSources.collect({ 2835 }, S.NOW)
		end)
		assert.are.same({ "scan", "auctionator" }, sources(book, 2835))
	end)

	describe("the stored book", function()
		it("keeps a tsm entry with its basis and its detail values", function()
			w:enableTSM({ prices = { [2841] = { DBMinBuyout = 70, DBMarket = 88, DBNumAuctions = 4 } } })
			local book = w.ns.PriceSources.collect({ 2841 }, S.NOW, { detail = { 2841 } })
			assert.is_true(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", book.items, S.NOW))
			assert.are.same({ id = 2841, source = "tsm", unit = 70, at = S.NOW, basis = "min",
				tsm = { market = 88, num = 4 } }, entryOf(w.ns.PriceSources.stored(BOOK_KEY), 2841, "tsm"))
		end)

		it("save with a replace set drops the stored tsm entries TSM no longer answers", function()
			assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", {
				{ id = 2840, source = "tsm", unit = 5, at = S.NOW - 900000, basis = "min" },
				{ id = 2841, source = "tsm", unit = 6, at = S.NOW - 900000, basis = "min" },
				{ id = 2842, source = "tsm", unit = 7, at = S.NOW - 900000, basis = "min" },
				{ id = 2840, source = "scan", unit = 4, at = S.NOW - 900000, qty = 1 },
			}, S.NOW - 900000))
			assert.is_true(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance",
				{ { id = 2841, source = "tsm", unit = 9, at = S.NOW, basis = "market" } }, S.NOW,
				{ source = "tsm", ids = { 2840, 2841 } }))
			local stored = w.ns.PriceSources.stored(BOOK_KEY)
			assert.are.same({ "scan" }, sources(stored, 2840)) -- asked now, no answer: the old tsm entry is gone
			assert.are.equal(9, entryOf(stored, 2841, "tsm").unit)
			assert.are.equal(7, entryOf(stored, 2842, "tsm").unit) -- not asked: kept
		end)
	end)

	describe("on logout", function()
		local function professionIds()
			local data = w.ns.DataLoader.load()
			return w.ns.Tools.priceItems(data, "profession_plan", w.ns.Json.object({ profession = "Blacksmithing" }))
		end

		it("saves a tsm entry for the character's profession items", function()
			local ids = professionIds()
			assert.is_true(#ids > 0)
			local prices = {}
			for _, id in ipairs(ids) do
				prices[id] = { DBMinBuyout = 100 + id, DBMarket = 200 + id }
			end
			local t = w:enableTSM({ prices = prices })
			assert.is_true(w.ns.PriceSources.onLogout())
			local stored = w.ns.PriceSources.stored(BOOK_KEY)
			for _, id in ipairs(ids) do
				local e = entryOf(stored, id, "tsm")
				assert.are.same({ 100 + id, "min" }, { e.unit, e.basis })
				assert.is_nil(e.tsm) -- no detail for an item that is not one of the player's auctions
			end
			assert.are.equal(0, t.count("GetCustomPriceValue", "DBMarket"))
		end)

		it("adds the detail values for the items of the character's own auctions, also without a profession item",
			function()
				w:enableTSM({ prices = { [777001] = { DBMinBuyout = 500, DBMarket = 650, DBRegionSaleAvg = 600 } } })
				S.db(w).chars[S.KEY] = S.db(w).chars[S.KEY] or {}
				S.db(w).chars[S.KEY].auctions = { at = S.NOW - 60, items = { { id = 777001, count = 2, unit = 700 } } }
				w.state.professions = {}
				assert.is_true(w.ns.PriceSources.onLogout())
				assert.are.same({ id = 777001, source = "tsm", unit = 500, at = S.NOW, basis = "min",
					tsm = { market = 650, regionSale = 600 } },
					entryOf(w.ns.PriceSources.stored(BOOK_KEY), 777001, "tsm"))
			end)

		it("keeps a stored tsm entry of a profession item that TSM gives nothing for now", function()
			local ids = professionIds()
			local old = {}
			for _, id in ipairs(ids) do
				old[#old + 1] = { id = id, source = "tsm", unit = 5, at = S.NOW - 900000, basis = "min" }
			end
			assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", old, S.NOW - 900000))
			w:enableTSM({ prices = { [ids[1]] = { DBMarket = 44 } } })
			assert.is_true(w.ns.PriceSources.onLogout())
			local stored = w.ns.PriceSources.stored(BOOK_KEY)
			assert.are.same({ 44, "market", S.NOW }, { entryOf(stored, ids[1], "tsm").unit,
				entryOf(stored, ids[1], "tsm").basis, entryOf(stored, ids[1], "tsm").at })
			assert.is_true(#ids >= 2)
			for i = 2, #ids do
				assert.are.same({ 5, S.NOW - 900000 }, { entryOf(stored, ids[i], "tsm").unit,
					entryOf(stored, ids[i], "tsm").at })
			end
		end)

		it("without TSM the stored tsm entries stay as they are", function()
			local ids = professionIds()
			assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance",
				{ { id = ids[1], source = "tsm", unit = 5, at = S.NOW - 900, basis = "min" } }, S.NOW - 900))
			installAuctionator({ [ids[1]] = 8 })
			assert.is_true(w.ns.PriceSources.onLogout())
			assert.are.equal(5, entryOf(w.ns.PriceSources.stored(BOOK_KEY), ids[1], "tsm").unit)
		end)
	end)
end)

describe("/oracle help and TSM (9.6)", function()
	local function statusLine(w)
		for _, line in ipairs(w.ns.Slash.helpCard().sections[4].lines) do
			if line:find("Auctionator: ", 1, true) then
				return line
			end
		end
	end

	it("says TSM: not found without it and TSM: found with it", function()
		local w = S.login()
		assert.is_truthy(statusLine(w):find(" TSM: not found.", 1, true))
		w:enableTSM()
		assert.is_truthy(statusLine(w):find(" TSM: found.", 1, true))
		assert.is_true(w.ns.Cards.validate(w.ns.Slash.helpCard()))
	end)

	it("a TSM that lacks a documented function reads not found", function()
		local w = S.login()
		w:enableTSM({ missing = { GetCustomPriceValue = true } })
		assert.is_truthy(statusLine(w):find(" TSM: not found.", 1, true))
	end)
end)

describe("the runner and TSM prices (9.6)", function()
	local function pricedTool(w, seen)
		S.tool(w, "priced_tool", function(ctx)
			seen.prices = ctx.prices
			local card = w.ns.Cards.new(ctx, "whatnext", "Priced")
			card.sections[1] = { lines = w.ns.Json.array({ "done" }) }
			card.sources[1] = { name = "Test" }
			return card, {}
		end)
	end

	it("collects the prices inside the tool's coroutine, a slice at a time, and the tool still gets them", function()
		local w = S.login()
		local prices, ids = {}, {}
		for id = 1, 200 do
			ids[id] = id
			prices[id] = { DBMinBuyout = 1000 + id }
		end
		w:enableTSM({ prices = prices })
		local seen = {}
		pricedTool(w, seen)
		w.ns.Tools.priceItems = function()
			return ids
		end
		w.profileStep = 3 -- every look at the clock is 3 ms later: a slice ends after a few batches
		assert.is_true(w.ns.Runner.run("priced_tool", {}))
		assert.is_true(w.ns.Runner.busy(), "200 items were priced in the first slice")
		assert.is_nil(seen.prices)
		local frames = w:run(1000)
		assert.is_true(frames >= 2, "the collection took " .. frames .. " frames")
		assert.is_false(w.ns.Runner.busy())
		assert.are.equal(200, #seen.prices.items)
		assert.are.same({ "tsm", 1001, "min" }, { seen.prices.items[1].source, seen.prices.items[1].unit,
			seen.prices.items[1].basis })
		assert.are.equal("Priced", w.ns.UI.Window.cards()[1].title)
	end)

	it("hands the provider the items whose detail the tool asks for", function()
		local w = S.login()
		w:enableTSM({ prices = { [5] = { DBMinBuyout = 9, DBMarket = 12 }, [6] = { DBMinBuyout = 9, DBMarket = 12 } } })
		local seen = {}
		pricedTool(w, seen)
		w.ns.Tools.priceItems = function()
			return { 5, 6 }, { 6 }
		end
		assert.is_true(w.ns.Runner.run("priced_tool", {}))
		w:run(50)
		assert.is_nil(seen.prices.items[1].tsm)
		assert.are.same({ market = 12 }, seen.prices.items[2].tsm)
	end)

	it("a price collection that raises is a warning on the card, and the tool still runs", function()
		local w = S.login()
		w.ns.PriceSources.collect = function() error("boom") end
		local seen = {}
		pricedTool(w, seen)
		assert.is_true(w.ns.Runner.run("priced_tool", {}))
		w:run(50)
		local card = w.ns.UI.Window.cards()[1]
		assert.are.equal("Priced", card.title)
		local found = false
		for _, line in ipairs(card.warnings) do
			if line:find("Prices could not be collected", 1, true) then
				found = true
			end
		end
		assert.is_true(found)
	end)

	it("a run stopped by combat while prices are collected is never resumed", function()
		local w = S.login()
		local prices, ids = {}, {}
		for id = 1, 200 do
			ids[id] = id
			prices[id] = { DBMinBuyout = 1000 + id }
		end
		local t = w:enableTSM({ prices = prices })
		local seen = {}
		pricedTool(w, seen)
		w.ns.Tools.priceItems = function()
			return ids
		end
		w.profileStep = 3
		assert.is_true(w.ns.Runner.run("priced_tool", {}))
		w.state.combat = true
		local before = #t.calls
		w:run(50)
		assert.are.equal(before, #t.calls)
		assert.is_nil(seen.prices)
		assert.is_false(w.ns.Runner.busy())
	end)
end)

describe("the listing advice in the game (11.10)", function()
	local function card(w)
		w:run(200)
		local c = w.ns.UI.Window.cards()[1]
		assert.is_true(w.ns.Cards.validate(c))
		return c
	end

	local function advice(c)
		for _, s in ipairs(c.sections) do
			if s.heading == "Advice" then
				return s.table.rows
			end
		end
	end

	it("prices the player's own auctions with TSM's detail and shows the advice", function()
		local w = S.auctionLogin()
		w:enableOwnedAuctions() -- 20 Copper Bar at 50c each, 1 Bronze Bar at 4s 50c
		local t = w:enableTSM({ prices = {
			[2840] = { DBMinBuyout = 45, DBMarket = 60, DBRegionSaleAvg = 55, DBNumAuctions = 7 },
			[2841] = { DBMinBuyout = 450, DBMarket = 500 },
		} })
		w.auction.ownedUpdated()
		w:advance(0.4)
		assert.is_true(w.ns.Runner.run("sell_advice", w.ns.Json.object({})))
		local c = card(w)
		assert.are.equal("Listing advice", c.title)
		-- with the "Do" column of 11.10
		assert.are.same({
			{ "Copper Bar", "Repost at 44c", "50c", "45c (TSM)", "60c (market)", "44c", "1c under the lowest listing." },
			{ "Bronze Bar", "Keep", "4s 50c", "4s 50c (TSM)", "5s 00c (market)", "4s 50c",
				"Yours is the lowest listing: keep it." },
		}, advice(c))
		assert.is_true(t.count("GetCustomPriceValue", "DBRegionSaleAvg") >= 2, "the detail values were not asked")
		assert.are.same({}, w.ns.Safe.undeclared())
	end)

	it("asks TSM's detail for a named item only", function()
		local w = S.login()
		local t = w:enableTSM({ prices = { [2840] = { DBMinBuyout = 45, DBMarket = 60 } } })
		assert.is_true(w.ns.Runner.run("sell_advice", w.ns.Json.object({ items = { "copper bars" } })))
		local c = card(w)
		assert.are.same({ { "Copper Bar", "Post at 44c", "-", "45c (TSM)", "60c (market)", "44c",
			"1c under the lowest listing." } }, advice(c))
		assert.are.equal(1, t.count("ToItemString"))
	end)

	it("says what is missing without TradeSkillMaster, and offers nothing that changes an auction", function()
		local w = S.auctionLogin()
		w:enableOwnedAuctions()
		w.auction.ownedUpdated()
		w:advance(0.4)
		assert.is_true(w.ns.Runner.run("sell_advice", w.ns.Json.object({})))
		local c = card(w)
		assert.are.equal("missing", c.kind)
		assert.are.equal("No TradeSkillMaster prices", c.title)
		assert.are.equal(0, #c.actions)
		local text = helper.cardText(c)
		assert.is_truthy(text:find("Listing advice needs a price for the item, and I have none for ", 1, true))
		assert.is_truthy(text:find("Install TradeSkillMaster", 1, true))
	end)

	it("with TradeSkillMaster there and no price for the item, says so and tells nobody to install it", function()
		local w = S.login()
		w:enableTSM({ prices = { [2840] = { DBMinBuyout = 45, DBMarket = 60 } } })
		assert.is_true(w.ns.Runner.run("sell_advice", w.ns.Json.object({ items = { "bronze bar" } })))
		local c = card(w)
		assert.are.equal("missing", c.kind)
		local text = helper.cardText(c)
		assert.is_truthy(text:find("TradeSkillMaster has no price for Bronze Bar.", 1, true))
		assert.is_truthy(text:find("keep that running, wait a moment and ask again", 1, true))
		assert.is_falsy(text:find("Install", 1, true))
	end)

	it("says the same while TradeSkillMaster refuses its price keys (its prices have not loaded)", function()
		local w = S.login()
		w:enableTSM({ valid = {}, prices = { [2840] = { DBMinBuyout = 45, DBMarket = 60 } } })
		assert.is_true(w.ns.Runner.run("sell_advice", w.ns.Json.object({ items = { "copper bar" } })))
		local text = helper.cardText(card(w))
		assert.is_truthy(text:find("TradeSkillMaster has no price for Copper Bar.", 1, true))
		assert.is_falsy(text:find("Install", 1, true))
	end)

	it("says to open the Auctions tab when the auctions were never read", function()
		local w = S.login()
		w:enableTSM({ prices = { [2840] = { DBMinBuyout = 45, DBMarket = 60 } } })
		assert.is_true(w.ns.Runner.run("sell_advice", w.ns.Json.object({})))
		local c = card(w)
		assert.are.equal("missing", c.kind)
		assert.are.equal("Your auctions are not known yet", c.title)
	end)
end)

describe("the Home tile for the listing advice (9.6)", function()
	local function titles(w)
		local out = {}
		for _, t in ipairs(w.ns.UI.Window.quickAnswers()) do
			out[#out + 1] = t.title
		end
		return out
	end

	local PRICES = { prices = { [2840] = { DBMinBuyout = 45, DBMarket = 60 } } }

	it("is there with TradeSkillMaster, before My character, and runs the advice", function()
		local w = S.auctionLogin()
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Spells to train", "My character" },
			titles(w))
		w:enableOwnedAuctions()
		w:enableTSM(PRICES)
		w.auction.ownedUpdated()
		w:advance(0.4)
		-- "Worth selling" (the bags scope, 11.10) and "Craft to sell" (11.11) show with it
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Spells to train", "My auctions",
			"Worth selling", "Craft to sell", "My character" }, titles(w))
		local tile = w.ns.UI.Window.quickAnswers()[5]
		assert.are.equal("A price for what you have listed.", tile.description)
		assert.is_string(tile.icon)
		assert.is_nil(tile.disabled)
		assert.are.equal("What should I list my auctions for?", tile.question)
		S.run(w, tile.tool)
		w:run(200)
		assert.are.equal("Listing advice", w.ns.UI.Window.cards()[1].title)
	end)

	it("a TradeSkillMaster that lacks a documented function gives no tile", function()
		local w = S.login()
		w:enableTSM({ missing = { IsCustomPriceValid = true } })
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Spells to train", "My character" },
			titles(w))
	end)

	it("asks TradeSkillMaster for no price to decide on the tile", function()
		local w = S.login()
		local t = w:enableTSM(PRICES)
		titles(w)
		assert.are.equal(0, t.count("ToItemString"))
		assert.are.equal(0, t.count("GetCustomPriceValue"))
		assert.are.equal(0, t.count("IsCustomPriceValid"))
	end)

	it("stays inside the eight tiles: three profession tiles give way, and Craft to sell to a guide tile", function()
		local w = S.login()
		w.state.professions = {
			{ name = "Blacksmithing", skill = 95, max = 150, skillLine = 164 },
			{ name = "Mining", skill = 80, max = 150, skillLine = 186 },
			{ name = "Tailoring", skill = 1, max = 75, skillLine = 197 },
			{ name = "Alchemy", skill = 10, max = 75, skillLine = 171 },
		}
		assert.are.equal(8, #titles(w))
		w:enableTSM(PRICES)
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Spells to train", "My auctions",
			"Worth selling", "Craft to sell", "My character" }, titles(w))
		w:enableRestedXP({ guide = { name = "A guide", steps = { { elements = {} }, { elements = {} } } }, current = 1 })
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Check my guide",
			"Spells to train", "My auctions", "Worth selling", "My character" }, titles(w))
		-- drawn on Home as the other tiles are
		w:slash("")
		local drawn = 0
		for _, b in ipairs(w.ns.UI.Window.homeWidgets().tiles) do
			if b:IsShown() then
				drawn = drawn + 1
			end
		end
		assert.are.equal(8, drawn)
		assert.is_true(w:hasText("My auctions"))
	end)
end)
