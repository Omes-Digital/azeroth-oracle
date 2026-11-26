local S = require("tests.lua.stub.support")

-- Price providers and the price book the tools read (contract 9.5, 5.3, 11.1).

local DAY = 86400
local BOOK_KEY = "Synthetic-Alliance"

-- A fake Auctionator.API.v1. `prices[id]` and `ages[id]` are values, or a function that raises or returns.
local function installAuctionator(w, prices, ages, extra)
	local calls = {}
	local v1 = {
		GetAuctionPriceByItemID = function(caller, id)
			calls[#calls + 1] = { "price", caller, id }
			local v = prices[id]
			if type(v) == "function" then
				return v()
			end
			return v
		end,
		GetAuctionAgeByItemID = function(caller, id)
			calls[#calls + 1] = { "age", caller, id }
			local v = ages[id]
			if type(v) == "function" then
				return v()
			end
			return v
		end,
	}
	for k, v in pairs(extra or {}) do
		v1[k] = v
	end
	w.env.Auctionator = { API = { v1 = v1 } }
	w.addons.Auctionator = true
	return calls
end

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

describe("PriceSources (9.5)", function()
	local w

	before_each(function()
		w = S.login()
	end)

	local function storeScan(id, unit, at, qty)
		local ok, err = w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance",
			{ { id = id, source = "scan", unit = unit, at = at, qty = qty or 3 } }, S.NOW)
		assert(ok, err)
	end

	describe("the provider order", function()
		it("is scan, tsm, auctionator, vendor", function()
			local names = {}
			for i, p in ipairs(w.ns.PriceSources.providers) do
				names[i] = p.name
			end
			assert.are.same({ "scan", "tsm", "auctionator", "vendor" }, names)
		end)

		it("tsm is not available on the word of a TSM_API global alone (tsm_spec.lua has the rest)", function()
			w.env.TSM_API = { GetCustomPriceValue = function() return 1 end }
			local names = w.ns.PriceSources.availableNames()
			assert.is_false(S.contains(names, "tsm"))
		end)

		it("collect gives every source of an item, sorted by id and then scan, auctionator, vendor", function()
			storeScan(2835, 40, S.NOW - 3600)
			storeScan(2841, 90, S.NOW - 60)
			installAuctionator(w, { [2835] = 38, [2841] = 80 }, { [2835] = 2, [2841] = 0 })
			S.db(w).merchant[2835] = { unit = 100, at = S.NOW - 10 }
			local book = w.ns.PriceSources.collect({ 2841, 2835, 2835 }, S.NOW)
			assert.are.equal(1, book.v)
			assert.are.equal(S.NOW, book.at)
			assert.are.equal("Synthetic", book.realm)
			assert.are.equal("Alliance", book.faction)
			assert.are.same({ "scan", "auctionator", "vendor" }, sources(book, 2835))
			assert.are.same({ "scan", "auctionator" }, sources(book, 2841))
			assert.are.equal(2835, book.items[1].id)
			-- the book is a valid AO1.prices
			assert.is_truthy(w.ns.Codec.encode("prices", book))
		end)

		it("every entry carries its source and the time it was observed; Auctionator's age is days before now", function()
			storeScan(2835, 40, S.NOW - 3600)
			installAuctionator(w, { [2835] = 38 }, { [2835] = 2 })
			S.db(w).merchant[2835] = { unit = 100, at = S.NOW - 10 }
			local book = w.ns.PriceSources.collect({ 2835 }, S.NOW)
			assert.are.equal(S.NOW - 3600, entryOf(book, 2835, "scan").at)
			assert.are.equal(S.NOW - 2 * DAY, entryOf(book, 2835, "auctionator").at)
			assert.are.equal(38, entryOf(book, 2835, "auctionator").unit)
			assert.are.equal(S.NOW - 10, entryOf(book, 2835, "vendor").at)
			assert.are.equal(100, entryOf(book, 2835, "vendor").unit)
		end)

		it("the core Prices module reads the book: market first, ages from `at`", function()
			storeScan(2835, 40, S.NOW - 3600)
			installAuctionator(w, { [2835] = 38 }, { [2835] = 2 })
			local book = w.ns.PriceSources.collect({ 2835 }, S.NOW)
			local best = w.ns.Prices.best(book, nil, 2835, S.NOW)
			assert.are.equal("scan", best.source)
			assert.are.equal(3600, best.age)
			assert.are.equal(40, best.unit)
		end)

		it("only returns scan entries of the wanted items and ignores stored entries of other sources", function()
			storeScan(2835, 40, S.NOW - 5)
			storeScan(2841, 90, S.NOW - 5)
			local book = w.ns.PriceSources.collect({ 2835 }, S.NOW)
			assert.are.equal(1, #book.items)
		end)

		it("a corrupt stored book gives no scan entries and no error", function()
			S.db(w).prices[BOOK_KEY] = "AO1.prices.9.00000000.broken"
			local book
			assert.has_no.errors(function()
				book = w.ns.PriceSources.collect({ 2835 }, S.NOW)
			end)
			assert.are.equal(0, #book.items)
		end)

		it("a provider that raises contributes nothing and the others still do", function()
			storeScan(2835, 40, S.NOW - 5)
			w.ns.PriceSources.providers[3] = {
				name = "auctionator", available = function() return true end, get = function() error("boom") end,
			}
			local book = w.ns.PriceSources.collect({ 2835 }, S.NOW)
			assert.are.same({ "scan" }, sources(book, 2835))
		end)

		it("an invalid entry from a provider is left out", function()
			w.ns.PriceSources.providers[4] = {
				name = "vendor", available = function() return true end,
				get = function() return { { id = 5, source = "vendor", unit = 0, at = 1 }, { id = 6, source = "vendor",
					unit = 2.5, at = 1 }, { id = 7, source = "bogus", unit = 1, at = 1 } } end,
			}
			assert.are.equal(0, #w.ns.PriceSources.collect({ 5, 6, 7 }, S.NOW).items)
		end)
	end)

	describe("Auctionator", function()
		it("absent: no entries, not available, no error", function()
			assert.is_false(w.ns.Adapters.Auctionator.available())
			local book = w.ns.PriceSources.collect({ 2835 }, S.NOW)
			assert.are.equal(0, #book.items)
			assert.is_false(S.contains(w.ns.PriceSources.availableNames(), "auctionator"))
		end)

		it("a global without the addon being loaded is not used", function()
			installAuctionator(w, { [2835] = 38 }, { [2835] = 1 })
			w.addons.Auctionator = nil
			assert.is_false(w.ns.Adapters.Auctionator.available())
		end)

		it("without API.v1 it is not available", function()
			w.env.Auctionator = { API = {} }
			w.addons.Auctionator = true
			assert.is_false(w.ns.Adapters.Auctionator.available())
			w.env.Auctionator = {}
			assert.is_false(w.ns.Adapters.Auctionator.available())
		end)

		it("calls it with the caller id AzerothOracle and the item id", function()
			local calls = installAuctionator(w, { [2835] = 38 }, { [2835] = 0 })
			w.ns.PriceSources.collect({ 2835 }, S.NOW)
			assert.are.same({ { "price", "AzerothOracle", 2835 }, { "age", "AzerothOracle", 2835 } }, calls)
		end)

		it("an error in either call leaves that item unpriced without raising", function()
			installAuctionator(w, { [2835] = function() error("Invalid callerID") end, [2841] = 50, [2842] = 60 },
				{ [2835] = 1, [2841] = function() error("age failed") end, [2842] = 1 })
			local book
			assert.has_no.errors(function()
				book = w.ns.PriceSources.collect({ 2835, 2841, 2842 }, S.NOW)
			end)
			assert.are.same({ 2842 }, { book.items[1].id })
			assert.are.equal(1, #book.items)
		end)

		it("a nil price leaves the item unpriced; a nil age drops the price", function()
			installAuctionator(w, { [2835] = 38, [2841] = nil }, { [2835] = nil, [2841] = 1 })
			assert.are.equal(0, #w.ns.PriceSources.collect({ 2835, 2841 }, S.NOW).items)
		end)

		it("a secret price or age is no price", function()
			installAuctionator(w, { [2835] = w:secret(38), [2841] = 50 }, { [2835] = 1, [2841] = w:secret(1) })
			local book
			assert.has_no.errors(function()
				book = w.ns.PriceSources.collect({ 2835, 2841 }, S.NOW)
			end)
			assert.are.equal(0, #book.items)
		end)

		it("rejects prices and ages that cannot be real", function()
			installAuctionator(w, { [2835] = "12", [2841] = 0, [2842] = -5, [2843] = 1 / 0, [2844] = 7.6 },
				{ [2835] = 1, [2841] = 1, [2842] = 1, [2843] = 1, [2844] = 1.5 })
			assert.are.equal(0, #w.ns.PriceSources.collect({ 2835, 2841, 2842, 2843, 2844 }, S.NOW).items)
			installAuctionator(w, { [2844] = 7.6 }, { [2844] = -1 })
			assert.are.equal(0, #w.ns.PriceSources.collect({ 2844 }, S.NOW).items)
			installAuctionator(w, { [2844] = 7.6 }, { [2844] = 1 })
			assert.are.equal(8, entryOf(w.ns.PriceSources.collect({ 2844 }, S.NOW), 2844, "auctionator").unit)
		end)

		it("a table where a number belongs is no price", function()
			installAuctionator(w, { [2835] = {} }, { [2835] = 1 })
			assert.are.equal(0, #w.ns.PriceSources.collect({ 2835 }, S.NOW).items)
		end)

		it("the vendor price path reads GetVendorPriceByItemID through pcall", function()
			installAuctionator(w, {}, {}, { GetVendorPriceByItemID = function(_, id) return id == 5 and 77 or nil end })
			assert.are.equal(77, w.ns.Adapters.Auctionator.vendorPrice(5))
			assert.is_nil(w.ns.Adapters.Auctionator.vendorPrice(6))
			w.env.Auctionator.API.v1.GetVendorPriceByItemID = function() error("x") end
			assert.is_nil(w.ns.Adapters.Auctionator.vendorPrice(5))
		end)
	end)

	describe("vendor (merchant captures)", function()
		it("is available once a merchant was read and returns unit and time", function()
			assert.is_false(S.contains(w.ns.PriceSources.availableNames(), "vendor"))
			w:fire("MERCHANT_SHOW")
			w:advance(0.4)
			assert.is_true(S.contains(w.ns.PriceSources.availableNames(), "vendor"))
			local book = w.ns.PriceSources.collect({ 2835, 2880 }, S.NOW)
			assert.are.equal(100, entryOf(book, 2835, "vendor").unit)
			assert.are.equal(50, entryOf(book, 2880, "vendor").unit)
			assert.are.equal(S.NOW, entryOf(book, 2880, "vendor").at)
		end)

		it("a damaged merchant record is skipped", function()
			S.db(w).merchant[1] = { unit = "x", at = 1 }
			S.db(w).merchant[2] = "nope"
			S.db(w).merchant[3] = { unit = 5, at = 1.5 }
			assert.are.equal(0, #w.ns.PriceSources.collect({ 1, 2, 3 }, S.NOW).items)
		end)
	end)

	describe("on logout", function()
		it("saves the scan entries plus Auctionator and vendor entries for the character's profession items", function()
			local data = w.ns.DataLoader.load()
			local ids = w.ns.Tools.priceItems(data, "profession_plan", w.ns.Json.object({ profession = "Blacksmithing" }))
			assert.is_true(#ids > 0)
			local prices, ages = {}, {}
			for _, id in ipairs(ids) do
				prices[id], ages[id] = 50, 1
			end
			installAuctionator(w, prices, ages)
			S.db(w).merchant[ids[1]] = { unit = 7, at = S.NOW - 1 }
			storeScan(424242, 11, S.NOW - 100)
			w:logout()
			local book = assert(w.ns.PriceSources.stored(BOOK_KEY))
			assert.is_not_nil(entryOf(book, 424242, "scan"), "the older scan entry stays")
			assert.are.equal(50, entryOf(book, ids[1], "auctionator").unit)
			assert.are.equal(7, entryOf(book, ids[1], "vendor").unit)
			assert.are.equal(S.NOW - DAY, entryOf(book, ids[#ids], "auctionator").at)
		end)

		it("does nothing without the data addon loaded or a profession, and never raises", function()
			assert.has_no.errors(function()
				w:logout()
			end)
			assert.is_nil(S.db(w).prices[BOOK_KEY])
		end)

		it("keeps at most 2000 entries, the oldest dropped first", function()
			local entries = {}
			for i = 1, 2100 do
				entries[i] = { id = i, source = "scan", unit = 5, at = S.NOW - 5000 + i }
			end
			local ok, err = w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", entries, S.NOW)
			assert(ok, err)
			local book = w.ns.PriceSources.stored(BOOK_KEY)
			assert.are.equal(2000, #book.items)
			assert.is_nil(entryOf(book, 1, "scan"))
			assert.is_not_nil(entryOf(book, 2100, "scan"))
		end)

		-- Codec.encode refuses a payload over 1 MiB (6); a commodity entry with 50 price levels is about 1.3 KB.
		it("drops the oldest entries when the book would pass the codec's size limit, and still saves", function()
			local function deep(first, count, at)
				local entries = {}
				for i = 1, count do
					local book = {}
					for k = 1, 50 do
						book[k] = { unit = 10000 + k, qty = 100 + k }
					end
					entries[i] = { id = first + i, source = "scan", unit = 10001, at = at + i, qty = 5000, book = book }
				end
				return entries
			end
			local ok, err = w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", deep(10000, 400, S.NOW - 9000),
				S.NOW - 8000)
			assert(ok, err)
			ok, err = w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", deep(20000, 400, S.NOW - 100), S.NOW)
			assert.is_true(ok, err)
			local saved = S.db(w).prices[BOOK_KEY]
			assert.is_true(#saved < 1048576 * 4 / 3 + 100)
			local book = assert(w.ns.PriceSources.stored(BOOK_KEY), "the stored book decodes")
			assert.is_true(#book.items < 800)
			for i = 1, 400 do
				assert.is_not_nil(entryOf(book, 20000 + i, "scan"), "the newest entries are kept")
			end
			assert.is_nil(entryOf(book, 10001, "scan"), "the oldest entry went first")
			assert.is_not_nil(entryOf(book, 10400, "scan"), "only as many old entries as needed went")
			-- the next save of a few new items works too
			ok, err = w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance",
				{ { id = 30001, source = "scan", unit = 7, at = S.NOW } }, S.NOW)
			assert.is_true(ok, err)
			assert.is_not_nil(entryOf(w.ns.PriceSources.stored(BOOK_KEY), 30001, "scan"))
		end)
	end)

	it("the runner hands the collected book to the tool as ctx.prices", function()
		storeScan(2835, 40, S.NOW - 5)
		local captured
		local w2 = S.login({ noTools = true })
		S.tool(w2, "probe", function(ctx)
			captured = ctx.prices
			local card = w2.ns.Cards.new(ctx, "whatnext", "Probe")
			card.sections[1] = { lines = w2.ns.Json.array({ "x" }) }
			card.sources[1] = { name = "Test" }
			return card, {}
		end)
		w2.ns.Tools = { priceItems = function() return { 2835 } end }
		w2.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance",
			{ { id = 2835, source = "scan", unit = 40, at = S.NOW - 5 } }, S.NOW)
		w2.ns.Runner.run("probe", {})
		w2:run()
		assert.are.equal(40, entryOf(captured, 2835, "scan").unit)
	end)
end)
