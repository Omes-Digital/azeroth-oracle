local S = require("tests.lua.stub.support")
local wow = require("tests.lua.stub.wow")

-- TradeSkillMaster's public price files in the game (contract 9.9, 9.5, 5.3): Game/PublicPrices.lua reads the
-- table PublicPrices.lua leaves in ns.publicPrices, and the tsm provider falls back on it. Every number here is
-- made up; the tables are built the way the helper's writer builds them (12.9).

local BOOK_KEY = "Synthetic-Alliance"
local FILE_AT = S.NOW - 5400 -- the date of the realm file
local REGION_AT = S.NOW - 70000

-- { at, n, first, rows } from { { id, "v,v,..." }, ... } sorted by id, `per` rows in a string.
local function part(at, rows, per)
	local p = { at = at, n = #rows, first = {}, rows = {} }
	for i = 1, #rows, per or 2 do
		local chunk = {}
		for k = i, math.min(#rows, i + (per or 2) - 1) do
			chunk[#chunk + 1] = rows[k][1] .. "," .. rows[k][2]
		end
		p.first[#p.first + 1] = rows[i][1]
		p.rows[#p.rows + 1] = ";" .. table.concat(chunk, ";") .. ";"
	end
	return p
end

-- realm rows: market,min,recent,historical; region rows: regionMarket,regionHistorical,regionSale,saleRate,soldPerDay
local function file()
	return {
		v = 1, region = "eu", realm = "normal", horde = FILE_AT - 60, alliance = FILE_AT, regionAt = REGION_AT,
		Alliance = part(FILE_AT, {
			{ 774, ",,," }, -- listed in the file, no price
			{ 2589, "40,,35,45" }, -- no listing: the recent price
			{ 2835, "55,48,60,50" },
			{ 2840, "1000,900,980,950" },
			{ 2841, "77,,," }, -- only a market price
			{ 28400, "5,4,3,2" }, -- an id that begins like another one
		}),
		Horde = part(FILE_AT - 60, { { 2840, "2000,1900,1980,1950" }, { 4000, "7,6,5,4" } }),
		Region = part(REGION_AT, {
			{ 2589, "50,,,0,0" },
			{ 2840, "1100,1050,950,412,8200500" },
			{ 9999, "400,,380,," }, -- in the region file only, no sale figures
		}),
	}
end

-- A world whose PublicPrices.lua left `t` (default: the made-up file), logged in.
local function world(t, opts)
	local w = wow.new(opts)
	if t ~= false then
		w.ns.publicPrices = t or file()
	end
	w:login()
	return w
end

local function entryOf(book, id, source)
	for _, e in ipairs(book.items) do
		if e.id == id and e.source == source then
			return e
		end
	end
end

describe("the price file in the game (9.9)", function()
	it("the stub is exactly two lines, is the last file but one of the TOC and holds no price", function()
		-- the text a world loads; the file in the checkout is not read here (the helper may have written it)
		assert.are.equal("local _, ns = ...\nns.publicPrices = { v = 1 }\n", wow.PRICE_STUB)
		local order = wow.new().loadOrder
		assert.are.equal("PublicPrices.lua", order[#order - 1])
		local w = S.login()
		assert.is_false(w.ns.PublicPrices.available())
		assert.is_nil(w.ns.PublicPrices.info())
		assert.is_nil(w.ns.PublicPrices.entry(2840))
		assert.is_nil(w.ns.PublicPrices.regionRow(2840))
		assert.is_false(S.contains(w.ns.PriceSources.availableNames(), "tsm"))
		assert.are.same({}, w.ns.Safe.undeclared())
	end)

	it("at login the game keeps its own faction's table and the region table, and lets the rest go", function()
		local w = world()
		local PP = w.ns.PublicPrices
		assert.is_nil(w.ns.publicPrices)
		assert.is_true(PP.available())
		-- the three words of the realm file, and the region file's own date
		assert.are.same({ region = "eu", realm = "normal", faction = "Alliance", regionAt = REGION_AT }, PP.info())
		assert.are.equal(FILE_AT, PP.at())
		assert.are.equal(900, PP.entry(2840).unit) -- the Alliance row, not the Horde one
		assert.is_nil(PP.entry(4000)) -- a Horde item
		assert.are.same({}, w.ns.Safe.undeclared())

		local horde = wow.new()
		horde.state.faction = "Horde"
		horde.ns.publicPrices = file()
		horde:login()
		assert.are.same({ region = "eu", realm = "normal", faction = "Horde", regionAt = REGION_AT },
			horde.ns.PublicPrices.info())
		assert.are.same({ id = 2840, source = "tsm", unit = 1900, at = FILE_AT - 60, basis = "min",
			tsm = { from = "public" } }, horde.ns.PublicPrices.entry(2840))
		assert.is_nil(horde.ns.PublicPrices.entry(2835))
	end)

	it("an entry is the lowest listing, else the recent price, else the market price, dated with the file", function()
		local PP = world().ns.PublicPrices
		assert.are.same({ id = 2840, source = "tsm", unit = 900, at = FILE_AT, basis = "min", tsm = { from = "public" } },
			PP.entry(2840))
		assert.are.same({ id = 2589, source = "tsm", unit = 35, at = FILE_AT, basis = "recent",
			tsm = { from = "public" } }, PP.entry(2589))
		assert.are.same({ id = 2841, source = "tsm", unit = 77, at = FILE_AT, basis = "market",
			tsm = { from = "public" } }, PP.entry(2841))
		assert.is_nil(PP.entry(774)) -- no price at all
		assert.is_nil(PP.entry(2)) -- below the first id
		assert.is_nil(PP.entry(284)) -- the start of another id
		assert.is_nil(PP.entry(3000)) -- between two ids
		assert.is_nil(PP.entry(99999999)) -- past the last
		assert.are.equal(4, PP.entry(28400).unit)
		for _, bad in ipairs({ 0, -1, 1.5, "2840", {}, false }) do
			assert.is_nil(PP.entry(bad))
			assert.is_nil(PP.regionRow(bad))
		end
		assert.is_nil(PP.entry(nil))
	end)

	it("with detail an entry carries the other values of both files, sale figures in thousandths", function()
		local PP = world().ns.PublicPrices
		assert.are.same({ id = 2840, source = "tsm", unit = 900, at = FILE_AT, basis = "min", tsm = {
			from = "public", market = 1000, recent = 980, historical = 950, regionMarket = 1100, regionHistorical = 1050,
			regionSale = 950, saleRate = 412, soldPerDay = 8200500 } }, PP.entry(2840, true))
		assert.are.same({ id = 2589, source = "tsm", unit = 35, at = FILE_AT, basis = "recent", tsm = {
			from = "public", market = 40, recent = 35, historical = 45, regionMarket = 50, saleRate = 0, soldPerDay = 0 } },
			PP.entry(2589, true))
		assert.are.same({ id = 2835, source = "tsm", unit = 48, at = FILE_AT, basis = "min", tsm = {
			from = "public", market = 55, recent = 60, historical = 50 } }, PP.entry(2835, true))
	end)

	it("a region row carries the region file's own date", function()
		local PP = world().ns.PublicPrices
		assert.are.same({ id = 2840, at = REGION_AT, regionMarket = 1100, regionHistorical = 1050, regionSale = 950,
			saleRate = 412, soldPerDay = 8200500 }, PP.regionRow(2840))
		assert.are.same({ id = 9999, at = REGION_AT, regionMarket = 400, regionSale = 380 }, PP.regionRow(9999))
		assert.is_nil(PP.regionRow(2835))
	end)

	it("the region file alone is used; a realm file alone too", function()
		local t = file()
		t.Alliance, t.Horde = nil, nil
		local PP = world(t).ns.PublicPrices
		assert.is_true(PP.available())
		assert.is_nil(PP.info())
		assert.is_nil(PP.entry(2840))
		assert.are.equal(950, PP.regionRow(2840).regionSale)

		t = file()
		t.Region = nil
		PP = world(t).ns.PublicPrices
		assert.are.same({ region = "eu", realm = "normal", faction = "Alliance" }, PP.info())
		assert.are.same({ from = "public", market = 1000, recent = 980, historical = 950 }, PP.entry(2840, true).tsm)
		assert.is_nil(PP.regionRow(2840))
	end)

	it("a table of another shape is not used, and nothing raises", function()
		local cases = {
			function(t) t.v = 2 end,
			function(t) t.region = "xx" end,
			function(t) t.realm = "hardcore" end,
			function(t) t.realm = nil end,
			function(t) t.Alliance, t.Region = "text", 5 end,
			function(t) t.Alliance.rows, t.Region = nil, nil end,
			function(t) t.Alliance.at, t.Region.at = "now", -1 end,
			function(t) t.Alliance.first[#t.Alliance.first + 1] = 99999; t.Region = nil end,
			function(t) t.Alliance, t.Region = {}, {} end,
		}
		for i, change in ipairs(cases) do
			local t = file()
			change(t)
			local w = world(t)
			assert.is_false(w.ns.PublicPrices.available(), "case " .. i)
			assert.is_nil(w.ns.PublicPrices.entry(2840, true), "case " .. i)
			assert.is_nil(w.ns.PublicPrices.regionRow(2840), "case " .. i)
		end
		for _, raw in ipairs({ "text", 5, true }) do
			assert.is_false(world(raw).ns.PublicPrices.available())
		end
	end)

	it("a row that is not digits gives no value instead of a wrong one", function()
		local t = file()
		t.Alliance.rows[1] = ";774,1e3,5,5,5;2589,-4,,35,45;"
		t.Alliance.rows[2] = 12
		t.Alliance.first[3] = "2841"
		t.Region.rows[1] = ";2589,50,,,1001,x;2840,1100,1050,950,412;"
		local PP = world(t).ns.PublicPrices
		assert.is_nil(PP.entry(774))
		assert.is_nil(PP.entry(2589))
		assert.is_nil(PP.entry(2835))
		assert.is_nil(PP.entry(2840))
		assert.is_nil(PP.entry(2841))
		assert.is_nil(PP.regionRow(2589))
		assert.is_nil(PP.regionRow(2840))
	end)

	it("a price above the helper's own limit or a sale rate above 1000 is no value", function()
		local t = file()
		t.Alliance.rows[1] = ";774,1099511627777,,,;2589,40,,35,45;"
		t.Region.rows[1] = ";2589,50,,,1001,1000000001;2840,1100,1050,950,1000,1000000000;"
		local PP = world(t).ns.PublicPrices
		assert.is_nil(PP.entry(774))
		assert.are.same({ id = 2589, at = REGION_AT, regionMarket = 50 }, PP.regionRow(2589))
		assert.are.same({ 1000, 1000000000 }, { PP.regionRow(2840).saleRate, PP.regionRow(2840).soldPerDay })
	end)

	it("before the faction is known nothing is adopted, and the next call tries again", function()
		local w = wow.new()
		w.ns.publicPrices = file()
		local faction = w.state.faction
		w.state.faction = nil
		assert.is_false(w.ns.PublicPrices.available())
		assert.is_table(w.ns.publicPrices)
		w.state.faction = faction
		assert.is_true(w.ns.PublicPrices.available())
		assert.is_nil(w.ns.publicPrices)
	end)

	it("a faction without an auction house of its own gets no realm prices", function()
		local w = wow.new()
		w.state.faction = "Neutral"
		w.ns.publicPrices = file()
		w:login()
		assert.is_false(w.ns.PublicPrices.available())
	end)

	it("reads the faction and no other client function", function()
		local w = world()
		local calls = {}
		local api = w.ns.Safe.api
		w.ns.Safe.api = function(a, b)
			if b ~= "issecretvalue" and b ~= "issecrettable" then -- Safe's own check of what it read
				calls[#calls + 1] = tostring(b)
			end
			return api(a, b)
		end
		w.ns.PublicPrices.reset()
		w.ns.publicPrices = file()
		w.ns.PublicPrices.entry(2840, true)
		w.ns.PublicPrices.regionRow(2840)
		w.ns.PublicPrices.info()
		assert.are.same({ "UnitFactionGroup" }, calls)
	end)
end)

describe("the price file as a price source (9.5, 5.3)", function()
	it("answers for source tsm when the TSM addon is not there, and says where the price came from", function()
		local w = world()
		assert.is_true(S.contains(w.ns.PriceSources.availableNames(), "tsm"))
		local book = w.ns.PriceSources.collect({ 2835, 2840, 774, 4000 }, S.NOW)
		assert.are.same({ id = 2840, source = "tsm", unit = 900, at = FILE_AT, basis = "min", tsm = { from = "public" } },
			entryOf(book, 2840, "tsm"))
		assert.are.equal(48, entryOf(book, 2835, "tsm").unit)
		assert.is_nil(entryOf(book, 774, "tsm"))
		assert.is_nil(entryOf(book, 4000, "tsm"))
		assert.are.same({ region = "eu", realm = "normal", faction = "Alliance", regionAt = REGION_AT }, book.public)
		assert.is_nil(book.region)
		assert.is_truthy(w.ns.Codec.encode("prices", book))
		assert.is_true(w.ns.Schema.validate("prices", book))
		assert.are.equal("tsm", w.ns.Prices.best(book, nil, 2840, S.NOW).source)
	end)

	it("the TSM addon answers first; the file answers for what the addon has nothing for", function()
		local w = world()
		local t = w:enableTSM({ prices = { [2840] = { DBMinBuyout = 880, DBMarket = 990 } } })
		local book = w.ns.PriceSources.collect({ 2835, 2840 }, S.NOW)
		assert.are.same({ id = 2840, source = "tsm", unit = 880, at = S.NOW, basis = "min" }, entryOf(book, 2840, "tsm"))
		assert.are.same({ id = 2835, source = "tsm", unit = 48, at = FILE_AT, basis = "min", tsm = { from = "public" } },
			entryOf(book, 2835, "tsm"))
		assert.is_true(t.count("GetCustomPriceValue") > 0)
		assert.are.same({ region = "eu", realm = "normal", faction = "Alliance", regionAt = REGION_AT }, book.public)
		assert.is_true(w.ns.Schema.validate("prices", book))
	end)

	it("of the TSM addon's entry and the file's the newer wins: the addon's is dated the moment it was asked", function()
		local w = world()
		w:enableTSM({ prices = { [2840] = { DBMinBuyout = 880, DBMarket = 990, avgSell = 870, DBNumAuctions = 7 } } })
		-- asked after the file's date: the addon's answer stands
		local book = w.ns.PriceSources.collect({ 2840 }, FILE_AT + 1)
		assert.are.same({ id = 2840, source = "tsm", unit = 880, at = FILE_AT + 1, basis = "min" },
			entryOf(book, 2840, "tsm"))
		assert.is_nil(book.public)
		-- a file dated at or after that moment is the newer one (a file may be dated up to a day ahead of the clock)
		book = w.ns.PriceSources.collect({ 2840 }, FILE_AT)
		assert.are.same({ id = 2840, source = "tsm", unit = 900, at = FILE_AT, basis = "min", tsm = { from = "public" } },
			entryOf(book, 2840, "tsm"))
		assert.are.same({ region = "eu", realm = "normal", faction = "Alliance", regionAt = REGION_AT }, book.public)
		-- and its entry takes over the two values only the addon has
		book = w.ns.PriceSources.collect({ 2840 }, FILE_AT - 10, { detail = { 2840 } })
		assert.are.same({ from = "public", market = 1000, recent = 980, historical = 950, regionMarket = 1100,
			regionHistorical = 1050, regionSale = 950, saleRate = 412, soldPerDay = 8200500, avgSell = 870, num = 7 },
			entryOf(book, 2840, "tsm").tsm)
		assert.is_nil(book.region)
		assert.is_true(w.ns.Schema.validate("prices", book))
		assert.is_truthy(w.ns.Codec.encode("prices", book))
	end)

	it("at logout the newer file still is not asked: what is saved is the addon's", function()
		local w = world()
		w:enableTSM({ prices = { [2840] = { DBMinBuyout = 880, DBMarket = 990 } } })
		local book = w.ns.PriceSources.collect({ 2840 }, FILE_AT - 10, { addonOnly = true })
		assert.are.same({ id = 2840, source = "tsm", unit = 880, at = FILE_AT - 10, basis = "min" },
			entryOf(book, 2840, "tsm"))
		assert.is_nil(book.public)
	end)

	it("a book without an entry from the file does not name the file", function()
		local w = world()
		w:enableTSM({ prices = { [2840] = { DBMinBuyout = 880 } } })
		local book = w.ns.PriceSources.collect({ 2840 }, S.NOW)
		assert.is_nil(book.public)
		assert.is_nil(book.region)
	end)

	it("a TSM addon that raises still leaves the file's price", function()
		local w = world()
		w:enableTSM({ raises = { ToItemString = true, GetCustomPriceValue = true, IsCustomPriceValid = true } })
		local book
		assert.has_no.errors(function()
			book = w.ns.PriceSources.collect({ 2840 }, S.NOW)
		end)
		assert.are.equal("public", entryOf(book, 2840, "tsm").tsm.from)
	end)

	it("the scan stays first and is never replaced", function()
		local w = world()
		assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance",
			{ { id = 2840, source = "scan", unit = 1234, at = S.NOW - 60, qty = 3 } }, S.NOW))
		local book = w.ns.PriceSources.collect({ 2840 }, S.NOW)
		assert.are.equal(1234, entryOf(book, 2840, "scan").unit)
		assert.are.equal(900, entryOf(book, 2840, "tsm").unit)
		assert.are.equal("scan", w.ns.Prices.best(book, nil, 2840, S.NOW).source)
	end)

	it("the detail items get both files' values: in the entry from the file, else in a region row", function()
		local w = world()
		w:enableTSM({ prices = { [2840] = { DBMinBuyout = 880, DBMarket = 990 } } })
		local book = w.ns.PriceSources.collect({ 2589, 2835, 2840, 9999 }, S.NOW, { detail = { 9999, 2840, 2589 } })
		-- 2589: from the file, so its region values ride in the entry
		assert.are.same({ from = "public", market = 40, recent = 35, historical = 45, regionMarket = 50, saleRate = 0,
			soldPerDay = 0 }, entryOf(book, 2589, "tsm").tsm)
		-- 2835: not a detail item
		assert.are.same({ from = "public" }, entryOf(book, 2835, "tsm").tsm)
		-- 2840: the addon's entry, which knows no sale rate; 9999: in the region file only
		assert.are.same({ market = 990 }, entryOf(book, 2840, "tsm").tsm)
		assert.are.same({
			{ id = 2840, at = REGION_AT, regionMarket = 1100, regionHistorical = 1050, regionSale = 950, saleRate = 412,
				soldPerDay = 8200500 },
			{ id = 9999, at = REGION_AT, regionMarket = 400, regionSale = 380 },
		}, book.region)
		assert.is_true(w.ns.Schema.validate("prices", book))
		assert.is_truthy(w.ns.Codec.encode("prices", book))
	end)

	it("the region rows are read between checkpoints", function()
		local t = file()
		local rows, ids = {}, {}
		for id = 1, 400 do
			rows[id] = { id, "10,,9,500,2000" }
			ids[id] = id
		end
		t.Region = part(REGION_AT, rows, 128)
		t.Alliance = nil
		local w = world(t)
		-- how many region rows were read when each checkpoint ran
		local PP = w.ns.PublicPrices
		local readRow, read, marks = PP.regionRow, 0, {}
		PP.regionRow = function(id)
			read = read + 1
			return readRow(id)
		end
		local checkpoints = 0
		local book = w.ns.PriceSources.collect(ids, S.NOW, { detail = ids, checkpoint = function()
			checkpoints = checkpoints + 1
			if read > 0 and marks[#marks] ~= read then
				marks[#marks + 1] = read
			end
		end })
		assert.are.equal(400, #book.region)
		assert.is_true(checkpoints >= 8, "checkpoints: " .. checkpoints)
		assert.are.same({ 50, 100, 150, 200, 250, 300, 350, 400 }, marks) -- one after every 50 rows
		assert.is_true(w.ns.Schema.validate("prices", book))
	end)

	it("opts.only = scan leaves the file alone", function()
		local w = world()
		local book = w.ns.PriceSources.collect({ 2840 }, S.NOW, { only = "scan", detail = { 2840 } })
		assert.are.equal(0, #book.items)
		assert.is_nil(book.public)
		assert.is_nil(book.region)
	end)
end)

describe("the price file is never saved (9.9)", function()
	-- every value of a table, tables inside included
	local function walk(t, fn, seen)
		seen = seen or {}
		if seen[t] then
			return
		end
		seen[t] = true
		for k, v in pairs(t) do
			fn(k, v)
			if type(v) == "table" then
				walk(v, fn, seen)
			end
		end
	end

	local function assertNoPublic(w)
		for key, text in pairs(S.db(w).prices) do
			local kind, book = w.ns.Codec.decode(text, "prices")
			assert.are.equal("prices", kind, key)
			assert.is_nil(book.public, key)
			assert.is_nil(book.region, key)
			for _, e in ipairs(book.items) do
				assert.is_true(e.tsm == nil or e.tsm.from ~= "public", key .. " item " .. e.id)
				assert.is_true(e.at ~= FILE_AT, key .. " item " .. e.id)
			end
		end
		walk(S.db(w), function(k, v)
			assert.is_true(k ~= "publicPrices" and k ~= "public" and v ~= "public")
			if type(v) == "string" then
				assert.is_nil(v:find(";2840,", 1, true))
			end
		end)
	end

	it("saving a collected book stores no entry from the file", function()
		local w = world()
		local book = w.ns.PriceSources.collect({ 2835, 2840 }, S.NOW, { detail = { 2840 } })
		assert.are.equal("public", entryOf(book, 2840, "tsm").tsm.from)
		S.db(w).merchant[2840] = { unit = 100, at = S.NOW - 10 }
		book = w.ns.PriceSources.collect({ 2835, 2840 }, S.NOW, { detail = { 2840 } })
		assert.is_true(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", book.items, S.NOW))
		local stored = w.ns.PriceSources.stored(BOOK_KEY)
		assert.is_nil(entryOf(stored, 2840, "tsm"))
		assert.is_nil(entryOf(stored, 2835, "tsm"))
		assert.are.equal(100, entryOf(stored, 2840, "vendor").unit)
		assertNoPublic(w)
	end)

	it("the AO1.prices text written at logout holds no entry with from = public", function()
		local w = world()
		S.db(w).chars[S.KEY] = S.db(w).chars[S.KEY] or {}
		S.db(w).chars[S.KEY].auctions = { at = S.NOW - 60, items = { { id = 2840, count = 2, unit = 700 } } }
		S.db(w).merchant[2840] = { unit = 100, at = S.NOW - 10 }
		w.state.professions = {}
		w:logout()
		local stored = w.ns.PriceSources.stored(BOOK_KEY)
		assert.is_table(stored)
		assert.is_nil(entryOf(stored, 2840, "tsm"))
		assert.are.equal(100, entryOf(stored, 2840, "vendor").unit)
		assertNoPublic(w)
	end)

	it("at logout the TSM addon's own entries are saved as before, beside a loaded file", function()
		local w = world()
		w:enableTSM({ prices = { [2840] = { DBMinBuyout = 880, DBMarket = 990 } } })
		S.db(w).chars[S.KEY] = S.db(w).chars[S.KEY] or {}
		S.db(w).chars[S.KEY].auctions = { at = S.NOW - 60,
			items = { { id = 2840, count = 2, unit = 700 }, { id = 2835, count = 1, unit = 70 } } }
		w.state.professions = {}
		w:logout()
		local stored = w.ns.PriceSources.stored(BOOK_KEY)
		assert.are.same({ id = 2840, source = "tsm", unit = 880, at = S.NOW, basis = "min", tsm = { market = 990 } },
			entryOf(stored, 2840, "tsm"))
		assert.is_nil(entryOf(stored, 2835, "tsm")) -- only the file has it
		assertNoPublic(w)
	end)

	it("a stored tsm entry of the addon is not dropped at logout because a file is loaded", function()
		local w = world()
		assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance",
			{ { id = 2840, source = "tsm", unit = 5, at = S.NOW - 900, basis = "min" } }, S.NOW - 900))
		S.db(w).chars[S.KEY] = S.db(w).chars[S.KEY] or {}
		S.db(w).chars[S.KEY].auctions = { at = S.NOW - 60, items = { { id = 2840, count = 2, unit = 700 } } }
		S.db(w).merchant[2840] = { unit = 100, at = S.NOW - 10 }
		w.state.professions = {}
		w:logout()
		assert.are.equal(5, entryOf(w.ns.PriceSources.stored(BOOK_KEY), 2840, "tsm").unit)
		assertNoPublic(w)
	end)

	it("a question to the helper carries no price of the file: the AO1.prices text holds none", function()
		local w = world()
		S.db(w).chars[S.KEY] = S.db(w).chars[S.KEY] or {}
		S.db(w).chars[S.KEY].auctions = { at = S.NOW - 60, items = { { id = 2840, count = 2, unit = 700 } } }
		assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance",
			w.ns.PriceSources.collect({ 2835, 2840 }, S.NOW, { detail = { 2840 } }).items, S.NOW))
		w:slash("ask what is copper worth")
		w:click(S.cardButton(w, "Ask"))
		assert.are.equal(1, w.reloads)
		w:logout() -- what the reload does in the client
		local pending = S.db(w).pending
		assert.is_table(pending)
		assert.is_nil(pending.prices)
		assert.is_string(S.db(w).prices[BOOK_KEY])
		assertNoPublic(w)
	end)

	it("the snapshot of a question holds nothing of the file", function()
		local w = world()
		w.ns.PriceSources.collect({ 2840 }, S.NOW, { detail = { 2840 } })
		local snap = w.ns.Snapshot.build({})
		walk(snap, function(k, v)
			assert.is_true(k ~= "publicPrices" and k ~= "public" and v ~= "public")
		end)
		w:logout()
		assertNoPublic(w)
	end)
end)

describe("the price file on the cards and on Home (9.6, 11.1, 11.10)", function()
	local CREDIT = "Pricing data from TradeSkillMaster (tradeskillmaster.com)"

	local function card(w)
		w:run(200)
		local c = w.ns.UI.Window.cards()[1]
		assert.is_true(w.ns.Cards.validate(c))
		return c
	end

	local function sourceNamed(c, name)
		for _, s in ipairs(c.sources) do
			if s.name == name then
				return s
			end
		end
	end

	local function titles(w)
		local out = {}
		for _, t in ipairs(w.ns.UI.Window.quickAnswers()) do
			out[#out + 1] = t.title
		end
		return out
	end

	it("price_check has a price without the TSM addon: the card names the file, its real age and the credit", function()
		local w = world()
		assert.is_true(w.ns.Runner.run("price_check", w.ns.Json.object({ items = { "copper bar" } })))
		local c = card(w)
		local row = c.sections[1].table.rows[1]
		assert.are.equal("9s 00c", row[2])
		assert.are.equal("tsm", row[3])
		assert.are.equal("1h", row[4]) -- the file's data is 5400 s old
		assert.are.same({ name = "Price book: TSM price file (eu, normal, Alliance)", age = 5400 },
			sourceNamed(c, "Price book: TSM price file (eu, normal, Alliance)"))
		assert.are.same({ name = CREDIT, note = "Price file: eu, normal, Alliance" }, sourceNamed(c, CREDIT))
		assert.are.same({}, w.ns.Safe.undeclared())
	end)

	it("the listing advice works from the file alone, with the region's sale rate", function()
		local w = world()
		assert.is_true(w.ns.Runner.run("sell_advice", w.ns.Json.object({ items = { "copper bar" } })))
		local c = card(w)
		assert.are.equal("Listing advice", c.title)
		local advice, sells
		for _, s in ipairs(c.sections) do
			if s.heading == "Advice" then
				advice = s.table.rows[1]
			elseif s.heading == "How it sells" then
				sells = s.table
			end
		end
		assert.are.same({ "Copper Bar", "Post at 8s 99c", "-", "9s 00c (TSM file, 1h)", "10s 00c (market)", "8s 99c",
			"1c under the lowest listing." }, advice)
		assert.are.equal("sells well (41%)", sells.rows[1][2])
		assert.are.equal("about 8201 sold a day", sells.rows[1][#sells.rows[1]])
		assert.is_truthy(sourceNamed(c, CREDIT))
		-- each file with its own age: the realm file's 5400 s, the region file's 70000 s
		assert.are.equal(5400, sourceNamed(c, "Prices: TSM price file (eu, normal, Alliance)").age)
		assert.are.same({ name = "Prices: TSM region file (eu)", age = 70000 },
			sourceNamed(c, "Prices: TSM region file (eu)"))
		assert.are.same({}, c.warnings)
	end)

	it("with the TSM addon answering, the region rows of the file still give the sale rate", function()
		local w = world()
		w:enableTSM({ prices = { [2840] = { DBMinBuyout = 880, DBMarket = 990 } } })
		assert.is_true(w.ns.Runner.run("sell_advice", w.ns.Json.object({ items = { "copper bar" } })))
		local c = card(w)
		local sells
		for _, s in ipairs(c.sections) do
			if s.heading == "How it sells" then
				sells = s.table
			end
		end
		assert.are.equal("sells well (41%)", sells.rows[1][2])
		assert.are.same({ name = "Prices: tsm", note = "TSM's last update" }, sourceNamed(c, "Prices: tsm"))
		assert.are.same({ name = "Prices: TSM region file", age = 70000 }, sourceNamed(c, "Prices: TSM region file"))
		assert.is_truthy(sourceNamed(c, CREDIT)) -- the sale rate is a figure of the file
	end)

	it("a card built on a file more than 24 hours old says how old, and what updates it", function()
		local t = file()
		t.Alliance.at = S.NOW - 2 * 86400
		local w = world(t)
		assert.is_true(w.ns.Runner.run("price_check", w.ns.Json.object({ items = { "copper bar" } })))
		local c = card(w)
		assert.are.same({ "The prices of TradeSkillMaster's price file are 2d old: start the helper to update them." },
			c.warnings)
		-- the listing advice does not go under a listing that old, and says why
		assert.is_true(w.ns.Runner.run("sell_advice", w.ns.Json.object({ items = { "copper bar" } })))
		c = card(w)
		local advice
		for _, sec in ipairs(c.sections) do
			if sec.heading == "Advice" then
				advice = sec.table.rows[1]
			end
		end
		assert.are.same({ "Copper Bar", "Post at 10s 00c", "-", "9s 00c (TSM file, 2d)", "10s 00c (market)", "10s 00c",
			"The lowest listing known is 2d old, too old to go under: post at the usual price." }, advice)
		assert.are.same({ "The prices of TradeSkillMaster's price file are 2d old: start the helper to update them." },
			c.warnings)
	end)

	it("a card that used no figure of the file carries no credit", function()
		local w = world()
		assert.is_true(w.ns.Runner.run("character_snapshot", w.ns.Json.object({})))
		assert.is_nil(sourceNamed(card(w), CREDIT))
	end)

	it("Home has My auctions, Worth selling and Craft to sell with a price file and no TSM addon", function()
		local w = world()
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Spells to train", "My auctions",
			"Worth selling", "Craft to sell", "My character" }, titles(w))
	end)

	it("Home has none of them without a price of TradeSkillMaster: no file, or the shipped stub", function()
		local plain = { "Level Blacksmithing", "Gear upgrades", "What to do next", "Spells to train", "My character" }
		assert.are.same(plain, titles(world(false)))
		assert.are.same(plain, titles(world({ v = 1 })))
	end)

	it("Home has the three with the TSM addon alone", function()
		local w = world(false)
		w:enableTSM({ prices = { [2840] = { DBMinBuyout = 45, DBMarket = 60 } } })
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Spells to train", "My auctions",
			"Worth selling", "Craft to sell", "My character" }, titles(w))
	end)

	it("the Worth selling tile runs the advice on the bags, and no price is asked to draw it", function()
		local w = world()
		local tiles = w.ns.UI.Window.quickAnswers()
		local tile = tiles[6]
		assert.are.equal("Worth selling", tile.title)
		assert.are.equal("What in your bags would sell, and for how much.", tile.description)
		assert.is_string(tile.icon)
		assert.is_nil(tile.disabled)
		assert.are.equal("What in my bags is worth selling at the auction house?", tile.question)
		S.run(w, tile.tool, { scope = "bags" })
		local c = card(w)
		assert.are.equal("Worth selling", c.title)
		assert.are.same({}, w.ns.Safe.undeclared())
	end)

	it("Home stays inside eight tiles and keeps one profession tile with every optional tile there", function()
		local w = world()
		w.state.professions = {
			{ name = "Blacksmithing", skill = 95, max = 150, skillLine = 164 },
			{ name = "Mining", skill = 80, max = 150, skillLine = 186 },
			{ name = "Tailoring", skill = 1, max = 75, skillLine = 197 },
			{ name = "Alchemy", skill = 10, max = 75, skillLine = 171 },
		}
		-- Craft to sell (11.11) takes the place of a profession tile too, and gives way to the guide tile
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Spells to train", "My auctions",
			"Worth selling", "Craft to sell", "My character" }, titles(w))
		w:enableRestedXP({ guide = { name = "A guide", steps = { { elements = {} }, { elements = {} } } }, current = 1 })
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Check my guide", "Spells to train",
			"My auctions", "Worth selling", "My character" }, titles(w))
		w:slash("")
		local drawn = 0
		for _, b in ipairs(w.ns.UI.Window.homeWidgets().tiles) do
			if b:IsShown() then
				drawn = drawn + 1
			end
		end
		assert.are.equal(8, drawn)
		assert.is_true(w:hasText("Worth selling"))
	end)
end)

describe("a part of the price file is adopted only whole and sensibly dated (9.9)", function()
	local ROWS = { { 2589, "40,,35,45" }, { 2835, "55,48,60,50" }, { 2840, "1000,900,980,950" } }

	-- A world with one Alliance part, changed by `change`, and a good region part.
	local function adopted(change)
		local t = file()
		t.Alliance = part(FILE_AT, ROWS, 2)
		change(t.Alliance)
		local w = wow.new()
		w.ns.publicPrices = t
		w:login()
		local PP = w.ns.PublicPrices
		assert.is_true(PP.available()) -- the region part is good in every case
		assert.is_not_nil(PP.regionRow(2840))
		return PP.info() ~= nil, PP
	end

	it("as the helper wrote it, it is adopted", function()
		local ok, PP = adopted(function() end)
		assert.is_true(ok)
		assert.are.equal(900, PP.entry(2840).unit)
	end)

	it("the count the helper wrote must be the number of rows there", function()
		local cases = {
			{ "a string lost (the file was cut)", function(p)
				p.rows[2], p.first[2] = nil, nil
			end },
			{ "a row lost inside a string", function(p)
				p.rows[1] = ";2589,40,,35,45;"
			end },
			{ "a row added", function(p)
				p.rows[2] = p.rows[2] .. "2841,1,1,1,1;"
			end },
			{ "n one too high", function(p)
				p.n = 4
			end },
			{ "n one too low", function(p)
				p.n = 2
			end },
			{ "no n", function(p)
				p.n = nil
			end },
			{ "n as text", function(p)
				p.n = "3"
			end },
			{ "n and a half", function(p)
				p.n = 3.5
			end },
			{ "n negative", function(p)
				p.n = -3
			end },
			{ "a string that is no string", function(p)
				p.rows[2] = 2840
			end },
			{ "a string without a row", function(p)
				p.rows[2] = ";"
			end },
			{ "an empty string", function(p)
				p.rows[2] = ""
			end },
		}
		for _, case in ipairs(cases) do
			local ok, PP = adopted(case[2])
			assert.is_false(ok, case[1])
			assert.is_nil(PP.entry(2840), case[1])
		end
	end)

	it("the date is a whole number of seconds, at most a day ahead and at most 30 days back", function()
		local refused = {
			{ "0", 0 }, { "1 (the year 1970)", 1 }, { "infinite", math.huge }, { "not a number", 0 / 0 },
			{ "negative", -FILE_AT }, { "and a half", S.NOW - 5400.5 }, { "text", tostring(FILE_AT) },
			{ "the year 2200", 7258118400 }, { "a day and a second ahead", S.NOW + 86401 },
			{ "30 days and a second back", S.NOW - 30 * 86400 - 1 },
		}
		for _, case in ipairs(refused) do
			local ok, PP = adopted(function(p)
				p.at = case[2]
			end)
			assert.is_false(ok, case[1])
			assert.is_nil(PP.entry(2840), case[1])
		end
		for _, at in ipairs({ S.NOW + 86400, S.NOW, S.NOW - 30 * 86400 }) do
			local ok, PP = adopted(function(p)
				p.at = at
			end)
			assert.is_true(ok, tostring(at))
			assert.are.equal(at, PP.entry(2840).at)
		end
	end)

	it("the date is held against the clock at login: a file left for more than 30 days is not read", function()
		local function loginAt(now)
			local w = wow.new()
			w.ns.publicPrices = file()
			w.epoch = now
			w:login()
			return w.ns.PublicPrices
		end
		-- the realm part is 30 days old to the second: read; the region part is older: not read
		local PP = loginAt(FILE_AT + 30 * 86400)
		assert.is_true(PP.available())
		assert.are.equal(900, PP.entry(2840).unit)
		assert.is_nil(PP.regionRow(2840))
		-- a second later nothing of the file is read
		PP = loginAt(FILE_AT + 30 * 86400 + 1)
		assert.is_false(PP.available())
		assert.is_nil(PP.info())
		assert.is_nil(PP.entry(2840))
	end)

	it("a region part that is not whole is not adopted either, and the realm part still is", function()
		local t = file()
		t.Region.n = t.Region.n + 1
		local w = world(t)
		assert.is_true(w.ns.PublicPrices.available())
		assert.is_nil(w.ns.PublicPrices.regionRow(2840))
		assert.are.equal(900, w.ns.PublicPrices.entry(2840).unit)
	end)
end)
