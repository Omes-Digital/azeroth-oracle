local helper = require("tests.lua.helper")

-- sell_advice (contract 3.3, 11.10): what to list an item for, from TradeSkillMaster's numbers. The rule is a
-- function from plain values to a suggestion and a reason; the card is built on top of it.
describe("Sell", function()
	local ns, Sell
	local NOW = helper.NOW

	before_each(function()
		ns = helper.loadAddon()
		Sell = ns.Sell
	end)

	describe("limits", function()
		it("keeps the thresholds of the rule in one table", function()
			assert.are.equal(0.70, Sell.LIMITS.floorShare)
			assert.are.equal(1.50, Sell.LIMITS.capShare)
			assert.are.equal(0.05, Sell.LIMITS.cut)
			assert.are.equal(1, Sell.LIMITS.undercut)
			assert.are.equal(0.50, Sell.LIMITS.regionGap)
		end)

		it("takes the floor as 70% of the value and the cap as 150%", function()
			local floor, cap = Sell.limits(1000, 0)
			assert.are.equal(700, floor)
			assert.are.equal(1500, cap)
			floor, cap = Sell.limits(1001, nil)
			assert.are.equal(701, floor) -- 700.7 rounded
			assert.are.equal(1502, cap) -- 1501.5 rounded
		end)

		it("raises the floor to the price at which selling beats the vendor after the cut", function()
			-- a vendor pays 1000: 1053 leaves 1000 after 5%, 1054 leaves 1001
			assert.are.equal(1000, Sell.afterCut(1053))
			assert.are.equal(1001, Sell.afterCut(1054))
			local floor = Sell.limits(1200, 1000)
			assert.are.equal(1054, floor)
			-- a vendor price below 70% of the value changes nothing
			assert.are.equal(840, (Sell.limits(1200, 100)))
		end)

		it("never puts the cap under the floor", function()
			local floor, cap = Sell.limits(100, 1000)
			assert.are.equal(1054, floor)
			assert.are.equal(1054, cap)
		end)

		it("gives a floor of at least 1 copper", function()
			assert.are.equal(1, (Sell.limits(1, 0)))
		end)
	end)

	describe("rule", function()
		local function rule(yours, low, lowSource)
			return Sell.rule({ yours = yours, low = low, value = 1000, floor = 700, cap = 1500, lowSource = lowSource })
		end

		it("1: keeps the player's own listing when it is the lowest", function()
			local r = rule(900, 900)
			assert.are.equal(900, r.price)
			assert.are.equal("keep", r.code)
			assert.are.equal("Yours is the lowest listing: keep it.", r.reason)
			assert.are.equal("keep", rule(800, 900).code)
			assert.are.equal(800, rule(800, 900).price)
			assert.are.equal("keep", rule(700, 700).code) -- the floor itself is inside
		end)

		it("1: an own listing that is the lowest and under the floor is not kept: the usual price is the figure",
			function()
			local r = rule(699, 699)
			assert.are.equal("under", r.code)
			assert.are.equal(1000, r.price)
			assert.are.equal("Yours is the lowest and well under the usual price: a new listing could aim at the usual "
				.. "price.", r.reason)
			assert.are.equal("under", rule(100, 100).code)
			assert.are.equal("under", rule(100, 900).code)
		end)

		it("1: 1 copper above a lowest listing TSM or Auctionator reports is taken for the own listing rounded, and "
			.. "the reason says so", function()
			-- a stack of 3 for 101c is 34c an item here and 33c for a source that rounds down
			for _, source in ipairs({ "tsm", "auctionator" }) do
				assert.are.same({ price = 901, code = "near", reason = "The lowest listing is 1c under yours: usually your "
					.. "own, rounded. Keep it, and check at the auction house if unsure." }, rule(901, 900, source))
				assert.are.same({ "undercut", 899 }, { rule(902, 900, source).code, rule(902, 900, source).price })
				-- under the floor: the usual price is the figure, and the text does not call the listing the lowest
				local under = rule(699, 698, source)
				assert.are.same({ "under", 1000 }, { under.code, under.price })
				assert.are.equal("The lowest listing is 1c under yours: usually your own, rounded. A new listing could aim "
					.. "at the usual price.", under.reason)
				-- the Why cell holds 120 characters
				assert.is_true(#under.reason <= 120 and #rule(901, 900, source).reason <= 120)
				-- the same price is the lowest, as before
				assert.are.equal("keep", rule(900, 900, source).code)
			end
		end)

		it("1: 1 copper above a lowest listing the addon scanned itself is undercut like any other", function()
			for _, source in ipairs({ "scan", "synthetic" }) do
				local r = rule(901, 900, source)
				assert.are.same({ price = 899, code = "undercut", reason = "1c under the lowest listing." }, r)
				assert.are.equal("keep", rule(900, 900, source).code)
				-- under the floor the competitor is a cheap listing like any other
				assert.are.equal("wait", rule(699, 698, source).code)
			end
			-- a lowest price of unknown source is taken as exact
			assert.are.same({ "undercut", 899 }, { rule(901, 900).code, rule(901, 900).price })
		end)

		it("1: on a grid, never says keep or 'Yours is the lowest' when a scanned listing is cheaper", function()
			local n = 0
			for _, value in ipairs({ 2, 30, 100, 1000 }) do
				for _, vendor in ipairs({ 0, 20, 95, 3000 }) do
					local floor, cap = Sell.limits(value, vendor)
					for _, low in ipairs({ 1, floor - 1, floor, floor + 1, value, cap, cap + 1 }) do
						for d = 1, 2 do
							if low >= 1 then
								local r = Sell.rule({ yours = low + d, low = low, value = value, floor = floor, cap = cap,
									vendor = vendor, lowSource = "scan" })
								n = n + 1
								assert.are_not.equal("keep", r.code)
								assert.are_not.equal("near", r.code)
								assert.are_not.equal("under", r.code)
								assert.is_nil(r.reason:find("Yours is the lowest", 1, true))
							end
						end
					end
				end
			end
			assert.is_true(n > 150)
		end)

		it("2: suggests the value when no lowest listing is known", function()
			local r = rule(nil, nil)
			assert.are.equal(1000, r.price)
			assert.are.equal("value", r.code)
			assert.are.equal("No other listing is known: post at the usual price.", r.reason)
			assert.are.equal("value", rule(1200, nil).code)
		end)

		it("3: suggests the value when the lowest listing is under the floor, and says to wait", function()
			local r = rule(nil, 699)
			assert.are.equal(1000, r.price)
			assert.are.equal("wait", r.code)
			assert.are.equal("The cheap listings are far below the usual price and will sell first: wait, or post at "
				.. "the usual price.", r.reason)
			assert.are.equal("wait", rule(1000, 10).code)
		end)

		it("4: goes 1 copper under the lowest listing between the floor and the cap", function()
			local r = rule(nil, 900)
			assert.are.equal(899, r.price)
			assert.are.equal("undercut", r.code)
			assert.are.equal("1c under the lowest listing.", r.reason)
			assert.are.equal(899, rule(1000, 900).price) -- the player's own listing is dearer
			assert.are.equal(1499, rule(nil, 1500).price) -- the cap itself is inside
			-- 1c under a listing 1c above the floor is the floor itself, and still an undercut
			assert.are.same({ price = 700, code = "undercut", reason = "1c under the lowest listing." }, rule(nil, 701))
		end)

		it("4: never goes below the floor", function()
			local r = rule(nil, 700)
			assert.are.equal(700, r.price)
			assert.are.equal("undercut", r.code)
			assert.are.equal("The lowest listing is at the floor: match it, do not go under.", r.reason)
		end)

		it("5: suggests the cap when the lowest listing is above it", function()
			local r = rule(nil, 1501)
			assert.are.equal(1500, r.price)
			assert.are.equal("cap", r.code)
			assert.are.equal("The lowest listing is far above the usual price: post at 150% of it.", r.reason)
		end)

		describe("with a vendor price", function()
			local function rule2(yours, low, value, vendor)
				local floor, cap = Sell.limits(value, vendor)
				return Sell.rule({ yours = yours, low = low, value = value, floor = floor, cap = cap, vendor = vendor })
			end

			it("says to sell to a vendor when the usual price would not leave more than the vendor pays (rule 2)",
				function()
				local r = rule2(nil, nil, 30, 50)
				assert.are.same({ code = "vendor", vendor = 50, listed = 30, leaves = 28,
					reason = "Sell to a vendor: a sale at 30c would leave about 28c." }, r)
			end)

			it("says the same when the cheap listings are under the floor (rule 3), and for an own listing under it",
				function()
				assert.are.equal("vendor", rule2(nil, 20, 30, 50).code)
				assert.are.equal("vendor", rule2(20, 20, 30, 50).code)
				assert.is_nil(rule2(nil, 20, 30, 50).price)
			end)

			it("draws the line at a sale that leaves exactly the vendor price", function()
				-- a vendor pays 1000: 1053 leaves 1000, 1054 leaves 1001
				assert.are.equal("vendor", rule2(nil, nil, 1053, 1000).code)
				assert.are.same({ "value", 1054 }, { rule2(nil, nil, 1054, 1000).code, rule2(nil, nil, 1054, 1000).price })
			end)

			it("never suggests a price under the floor or over the cap", function()
				for _, case in ipairs({ { nil, nil }, { nil, 20 }, { nil, 1100 }, { nil, 1054 }, { nil, 5000 },
					{ 1200, 1100 }, { 1100, 1100 }, { 900, 900 }, { 900, nil } }) do
					local floor, cap = Sell.limits(1200, 1000)
					local r = rule2(case[1], case[2], 1200, 1000)
					if r.code ~= "vendor" then
						assert.is_true(r.price >= floor, r.code)
						assert.is_true(r.price <= cap, r.code)
						assert.is_true(Sell.afterCut(r.price) > 1000, r.code)
					end
				end
			end)
		end)

		it("gives nothing without a value", function()
			assert.is_nil(Sell.rule({ yours = 900, low = 900 }))
			assert.is_nil(Sell.rule({ value = 0, floor = 1, cap = 1 }))
			assert.is_nil(Sell.rule(nil))
		end)
	end)

	describe("values of a price book", function()
		local function book(items)
			return { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance", items = items }
		end

		it("takes the lowest listing from a tsm entry whose basis is min", function()
			local v = Sell.values(book({
				{ id = 2840, source = "tsm", unit = 900, at = NOW, basis = "min", tsm = { market = 1000 } },
			}), 2840, NOW)
			assert.are.equal(900, v.low)
			assert.are.equal("tsm", v.lowSource)
			assert.are.equal(1000, v.value)
			assert.are.equal("market", v.valueBasis)
		end)

		it("knows no lowest listing from a tsm entry with another basis", function()
			local v = Sell.values(book({
				{ id = 2840, source = "tsm", unit = 950, at = NOW, basis = "recent", tsm = { recent = 950, historical = 800 } },
			}), 2840, NOW)
			assert.is_nil(v.low)
			assert.are.equal(950, v.value)
			assert.are.equal("recent", v.valueBasis)
		end)

		it("takes the value as the first of market, recent, historical, regionMarket, regionSale", function()
			local function value(tsm)
				local v = Sell.values(book({ { id = 2840, source = "tsm", unit = 900, at = NOW, basis = "min", tsm = tsm } }),
					2840, NOW)
				return v.value, v.valueBasis
			end
			assert.are.same({ 1, "market" },
				{ value({ market = 1, recent = 2, historical = 3, regionMarket = 4, regionSale = 5 }) })
			assert.are.same({ 2, "recent" }, { value({ recent = 2, historical = 3, regionMarket = 4, regionSale = 5 }) })
			assert.are.same({ 3, "historical" }, { value({ historical = 3, regionMarket = 4, regionSale = 5 }) })
			assert.are.same({ 4, "regionMarket" }, { value({ regionMarket = 4, regionSale = 5 }) })
			assert.are.same({ 5, "regionSale" }, { value({ regionSale = 5 }) })
			assert.are.same({}, { value({ avgSell = 7, num = 3 }) }) -- no value among them
		end)

		it("reads the value off the unit of an entry that carries no detail", function()
			local v = Sell.values(book({ { id = 2840, source = "tsm", unit = 950, at = NOW, basis = "market" } }), 2840, NOW)
			assert.are.equal(950, v.value)
			assert.are.equal("market", v.valueBasis)
			v = Sell.values(book({ { id = 2840, source = "tsm", unit = 950, at = NOW, basis = "recent" } }), 2840, NOW)
			assert.are.same({ 950, "recent" }, { v.value, v.valueBasis })
			v = Sell.values(book({ { id = 2840, source = "tsm", unit = 950, at = NOW, basis = "min" } }), 2840, NOW)
			assert.is_nil(v.value)
			assert.are.equal(950, v.low)
		end)

		it("prefers a scan of the last hour for the lowest listing, else TSM's, else an older scan", function()
			local function low(scanAge, withTsm)
				local items = { { id = 2840, source = "scan", unit = 880, at = NOW - scanAge, qty = 40 } }
				if withTsm then
					items[2] = { id = 2840, source = "tsm", unit = 900, at = NOW, basis = "min", tsm = { market = 1000 } }
				end
				local v = Sell.values(book(items), 2840, NOW)
				return v.low, v.lowSource, v.lowAge
			end
			assert.are.same({ 880, "scan", 300 }, { low(300, true) })
			assert.are.same({ 880, "scan", 3600 }, { low(3600, true) })
			assert.are.same({ 900, "tsm", 0 }, { low(3601, true) })
			assert.are.same({ 880, "scan", 90000 }, { low(90000, false) })
		end)

		it("takes Auctionator's listing as the lowest when no scan and no TSM listing is known", function()
			local auc = { id = 2840, source = "auctionator", unit = 880, at = NOW - 7200 }
			local v = Sell.values(book({ auc }), 2840, NOW)
			assert.are.same({ 880, "auctionator", 7200 }, { v.low, v.lowSource, v.lowAge })
			assert.is_nil(v.value) -- a listing is no usual price
			-- beside a TSM average it is the lowest listing, and the average is the usual price
			v = Sell.values(book({ { id = 2840, source = "tsm", unit = 950, at = NOW, basis = "recent" }, auc }), 2840, NOW)
			assert.are.same({ 880, "auctionator", 950, "recent" }, { v.low, v.lowSource, v.value, v.valueBasis })
			-- a TSM lowest listing and a scan of any age come before it
			v = Sell.values(book({ { id = 2840, source = "tsm", unit = 900, at = NOW, basis = "min" }, auc }), 2840, NOW)
			assert.are.same({ 900, "tsm" }, { v.low, v.lowSource })
			v = Sell.values(book({ { id = 2840, source = "scan", unit = 870, at = NOW - 90000, qty = 1 }, auc }), 2840, NOW)
			assert.are.same({ 870, "scan" }, { v.low, v.lowSource })
		end)

		it("ranks a lowest listing asked or read more than 7 days ago behind one that is not", function()
			local DAY = 86400
			local function low(items)
				local v = Sell.values(book(items), 2840, NOW)
				return v.low, v.lowSource
			end
			local oldTsm = { id = 2840, source = "tsm", unit = 900, at = NOW - 8 * DAY, basis = "min" }
			local auc = { id = 2840, source = "auctionator", unit = 880, at = NOW }
			local scan = { id = 2840, source = "scan", unit = 870, at = NOW - 2 * DAY, qty = 1 }
			assert.are.same({ 880, "auctionator" }, { low({ oldTsm, auc }) })
			assert.are.same({ 870, "scan" }, { low({ scan, oldTsm }) })
			assert.are.same({ 900, "tsm" }, { low({ oldTsm }) })
			-- both old: the order as before
			local oldAuc = { id = 2840, source = "auctionator", unit = 880, at = NOW - 9 * DAY }
			assert.are.same({ 900, "tsm" }, { low({ oldTsm, oldAuc }) })
		end)

		it("carries the region sale price, the own average and the number of auctions", function()
			local v = Sell.values(book({
				{ id = 2840, source = "tsm", unit = 900, at = NOW - 60, basis = "min",
					tsm = { market = 1000, regionSale = 600, avgSell = 950, num = 12 } },
			}), 2840, NOW)
			assert.are.equal(600, v.regionSale)
			assert.are.equal(950, v.avgSell)
			assert.are.equal(12, v.num)
			assert.is_true(v.tsm)
			assert.are.equal(60, v.tsmAge)
		end)

		it("gives an empty answer for an item the book does not hold, and for no book", function()
			assert.are.same({}, Sell.values(book({}), 2840, NOW))
			assert.are.same({}, Sell.values(nil, 2840, NOW))
		end)
	end)

	describe("own auctions", function()
		it("groups the rows per item: the lowest buyout, the listings and the count", function()
			local own, ids = Sell.own({ auctions = { at = NOW, items = {
				{ id = 2835, count = 20, unit = 60 },
				{ id = 2840, count = 10, unit = 950 },
				{ id = 2840, count = 5, unit = 900 },
				{ id = 2840, count = 1, bid = 100 },
				{ id = 2841, count = 1, bid = 4000 },
			} } })
			assert.are.same({ 2835, 2840, 2841 }, ids)
			assert.are.same({ unit = 60, listings = 1, count = 20 }, own[2835])
			assert.are.same({ unit = 900, listings = 3, count = 16 }, own[2840])
			assert.are.same({ bid = 4000, listings = 1, count = 1 }, own[2841])
		end)

		it("lists the distinct prices of an item: buyouts first, then bids, with the shortest time left", function()
			local rows = Sell.listings({ auctions = { at = NOW, items = {
				{ id = 2840, count = 10, unit = 950, timeLeft = 7200 },
				{ id = 2840, count = 5, unit = 900, timeLeft = 9000 },
				{ id = 2840, count = 2, unit = 900, bid = 50, timeLeft = 600 },
				{ id = 2840, count = 1, bid = 100 },
				{ id = 2840, count = 1, bid = 100 },
				{ id = 2840, count = 3 },
				{ id = 2841, count = 1, bid = 4000, timeLeft = 50 },
			} } })
			assert.are.same({
				{ unit = 900, listings = 2, count = 7, timeLeft = 600 },
				{ unit = 950, listings = 1, count = 10, timeLeft = 7200 },
				{ bid = 100, listings = 2, count = 2 },
				{ listings = 1, count = 3 },
			}, rows[2840])
			assert.are.same({ { bid = 4000, listings = 1, count = 1, timeLeft = 50 } }, rows[2841])
			assert.are.same({}, Sell.listings(nil))
		end)

		it("leaves out the bid of an auction that has a buyout", function()
			local rows = Sell.listings({ auctions = { at = NOW, items = { { id = 2840, count = 2, unit = 900, bid = 50 } } } })
			assert.are.same({ { unit = 900, listings = 1, count = 2 } }, rows[2840])
		end)

		it("gives the time left of every listing of a group, the shortest first", function()
			local rows, times = Sell.listings({ auctions = { at = NOW, items = {
				{ id = 2840, count = 1, unit = 900, timeLeft = 9000 },
				{ id = 2840, count = 1, unit = 900 },
				{ id = 2840, count = 1, unit = 900, timeLeft = 600 },
			} } })
			assert.are.same({ 600, 9000 }, times[rows[2840][1]])
		end)

		it("gives nothing without the part", function()
			local own, ids = Sell.own({})
			assert.are.same({}, own)
			assert.are.same({}, ids)
			own, ids = Sell.own(nil)
			assert.are.same({}, own)
			assert.are.same({}, ids)
		end)
	end)
end)

describe("sell_advice", function()
	local ns, data, snap, prices
	local NOW = helper.NOW

	before_each(function()
		ns = helper.loadAddon()
		data = helper.dataMini()
		snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
		snap.auctions = { at = NOW - 720, items = {
			{ id = 2835, count = 20, unit = 60 },
			{ id = 2840, count = 10, unit = 900 },
			{ id = 2840, count = 5, unit = 950 },
			{ id = 2841, count = 1, bid = 4000 },
		} }
		prices = { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance", items = {
			{ id = 2835, source = "scan", unit = 40, at = NOW - 300, qty = 200 },
			{ id = 2835, source = "tsm", unit = 45, at = NOW - 60, basis = "min", tsm = { market = 50 } },
			{ id = 2840, source = "tsm", unit = 900, at = NOW - 60, basis = "min",
				tsm = { market = 1000, regionSale = 500, avgSell = 950, num = 12 } },
			{ id = 2841, source = "tsm", unit = 5000, at = NOW - 60, basis = "market", tsm = { market = 5000 } },
		} }
	end)

	local function run(args, overrides)
		local c = helper.ctx(ns, overrides or { data = data, snapshot = snap, prices = prices })
		local card, out = ns.Registry.run(c, "sell_advice", ns.Json.object(args or {}))
		local ok, errors = ns.Cards.validate(card)
		assert(ok, errors and errors[1] and (errors[1].path .. ": " .. errors[1].message))
		return card, out
	end

	local function section(card, heading)
		for _, s in ipairs(card.sections) do
			if s.heading == heading then
				return s
			end
		end
	end

	local function has(lines, text)
		for _, line in ipairs(lines or {}) do
			if line == text then
				return true
			end
		end
		return false
	end

	it("is registered as a Lua tool with optional parameters, up to 20 items", function()
		local def = ns.Registry.get("sell_advice")
		assert.are.equal("lua", def.host)
		assert.is_true(ns.Registry.validateArgs("sell_advice", ns.Json.object({})))
		assert.is_true(ns.Registry.validateArgs("sell_advice", ns.Json.object({ items = { "copper bar", "2841" } })))
		local many = {}
		for i = 1, 21 do
			many[i] = "item " .. i
		end
		assert.is_false(ns.Registry.validateArgs("sell_advice", ns.Json.object({ items = many })))
		assert.is_false(ns.Registry.validateArgs("sell_advice", ns.Json.object({ items = {} })))
		assert.is_false(ns.Registry.validateArgs("sell_advice", ns.Json.object({ scope = "all" })))
	end)

	describe("on the player's own auctions", function()
		-- The "Do" column and the order (rows that need a change first) came with the price files (11.10).
		it("is a price card with the table Item, Do, Yours, Lowest, Market, Suggested, Why", function()
			local card = run()
			assert.are.equal("price", card.kind)
			assert.are.equal("Listing advice", card.title)
			assert.are.equal("Your auctions, read 12m ago", card.subtitle)
			local t = section(card, "Advice").table
			assert.are.same({ "Item", "Do", "Yours", "Lowest", "Market", "Suggested", "Why" }, t.columns)
			assert.are.same({
				{ "Rough Stone", "Repost at 39c", "60c", "40c (scan, 5m)", "50c (market)", "39c",
					"1c under the lowest listing." },
				{ "Bronze Bar", "Repost at 50s 00c", "bid 40s 00c, no buyout", "-", "50s 00c (market)", "50s 00c",
					"No other listing is known: post at the usual price." },
				{ "Copper Bar", "Keep", "9s 00c", "9s 00c (TSM)", "10s 00c (market)", "9s 00c",
					"Yours is the lowest listing: keep it." },
				{ "Copper Bar", "-", "9s 50c", "9s 00c (TSM)", "10s 00c (market)", "9s 00c",
					"Dearer than your own lowest listing (9s 00c)." },
			}, t.rows)
		end)

		it("has no table of how it sells when the book has no sale rate, trend or region figure", function()
			assert.is_nil(section(run(), "How it sells"))
		end)

		it("says above the table that every price is for one item, and in the data a model reads", function()
			local card, out = run()
			assert.are.same({ lines = { "All prices are for one item, not for a stack." } }, card.sections[1])
			assert.are.equal("Advice", card.sections[2].heading)
			assert.are.equal("All prices are for one item, not for a stack.", out.note)
			card, out = run({ items = { "copper bar" } })
			assert.are.same({ lines = { "All prices are for one item, not for a stack." } }, card.sections[1])
			assert.are.equal("All prices are for one item, not for a stack.", out.note)
		end)

		it("gives one row per distinct own price, the same price counted once", function()
			snap.auctions.items = {
				{ id = 2840, count = 10, unit = 900 },
				{ id = 2840, count = 4, unit = 900 },
				{ id = 2840, count = 5, unit = 950 },
				{ id = 2840, count = 1, bid = 300 },
				{ id = 2840, count = 2 },
			}
			local card, out = run()
			assert.are.same({
				{ "Copper Bar", "Keep", "9s 00c (2 listings)", "9s 00c (TSM)", "10s 00c (market)", "9s 00c",
					"Yours is the lowest listing: keep it." },
				{ "Copper Bar", "-", "9s 50c", "9s 00c (TSM)", "10s 00c (market)", "9s 00c",
					"Dearer than your own lowest listing (9s 00c)." },
				{ "Copper Bar", "-", "bid 3s 00c, no buyout", "9s 00c (TSM)", "10s 00c (market)", "9s 00c",
					"This one has no buyout: buyers can only bid." },
				{ "Copper Bar", "-", "no price read", "9s 00c (TSM)", "10s 00c (market)", "9s 00c",
					"Its price could not be read." },
			}, section(card, "Advice").table.rows)
			-- one line per item under it, one ref, one item in the scan
			assert.are.equal(1, #section(card, "More per item").table.rows)
			assert.are.equal(1, #card.refs)
			assert.are.same({ 2840 }, card.actions[1].data.items)
			assert.are.same({ id = 2840, name = "Copper Bar", yours = 950, listings = 1, suggested = 900, rule = "dearer",
				why = "Dearer than your own lowest listing (9s 00c)." }, out.items[2])
			assert.are.same({ id = 2840, name = "Copper Bar", bid = 300, listings = 1, suggested = 900, rule = "nobuyout",
				why = "This one has no buyout: buyers can only bid." }, out.items[3])
			assert.are.same({ id = 2840, name = "Copper Bar", listings = 1, suggested = 900, rule = "noprice",
				why = "Its price could not be read." }, out.items[4])
		end)

		it("keeps the table at 50 rows: every item its first row, the dearer listings while there is room", function()
			local items = {}
			for i = 1, 60 do
				items[#items + 1] = { id = 100001, count = 1, unit = 100 + i }
			end
			items[#items + 1] = { id = 100002, count = 1, unit = 100 }
			items[#items + 1] = { id = 100003, count = 1, unit = 100 }
			snap.auctions.items = items
			for id = 100001, 100003 do
				prices.items[#prices.items + 1] = { id = id, source = "tsm", unit = 100, at = NOW, basis = "market" }
			end
			local card, out = run()
			local rows = section(card, "Advice").table.rows
			assert.are.equal(50, #rows)
			assert.are.equal(50, #out.items)
			assert.are.same({ 100001, 100002, 100003 }, { out.items[1].id, out.items[49].id, out.items[50].id })
			assert.is_true(has(section(card, "Notes").lines,
				"Some of your dearer listings are left out: the table holds 50 rows."))
		end)

		it("gives an own listing that is the lowest and well under the usual price its own advice", function()
			snap.auctions.items = { { id = 2840, count = 20, unit = 300 } }
			prices.items[3].unit = 300
			local card, out = run()
			assert.are.same({ "Copper Bar", "Keep", "3s 00c", "3s 00c (TSM)", "10s 00c (market)", "10s 00c",
				"Yours is the lowest and well under the usual price: a new listing could aim at the usual price." },
				section(card, "Advice").table.rows[1])
			assert.are.same({ "under", 1000, 700, 1500 },
				{ out.items[1].rule, out.items[1].suggested, out.items[1].floor, out.items[1].cap })
		end)

		it("keeps an own listing 1 copper above TSM's lowest one, and says it may be the same auction rounded",
			function()
			snap.auctions.items = { { id = 2840, count = 3, unit = 901 } }
			local card, out = run()
			assert.are.same({ "near", 901 }, { out.items[1].rule, out.items[1].suggested })
			assert.are.equal("The lowest listing is 1c under yours: usually your own, rounded. Keep it, and check at the "
				.. "auction house if unsure.", section(card, "Advice").table.rows[1][7])
		end)

		it("undercuts a competitor 1 copper under the own listing when the addon scanned that price itself",
			function()
			snap.auctions = { at = NOW - 60, items = { { id = 2840, count = 20, unit = 100 } } }
			prices = { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance", items = {
				{ id = 2840, source = "scan", unit = 99, at = NOW - 60, qty = 40 },
				{ id = 2840, source = "tsm", unit = 99, at = NOW, basis = "min", tsm = { market = 110 } },
			} }
			local card, out = run()
			assert.are.same({ "Copper Bar", "Repost at 98c", "1s 00c", "99c (scan, 1m)", "1s 10c (market)", "98c",
				"1c under the lowest listing." }, section(card, "Advice").table.rows[1])
			assert.are.same({ "undercut", 98, "scan" }, { out.items[1].rule, out.items[1].suggested, out.items[1].lowSource })
		end)

		it("gives advice from an Auctionator listing alone, and says the usual price is missing", function()
			snap.auctions = { at = NOW - 60,
				items = { { id = 2840, count = 20, unit = 950 }, { id = 2841, count = 1, unit = 700 } } }
			prices = { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance", items = {
				{ id = 2840, source = "auctionator", unit = 900, at = NOW - 7200 },
				{ id = 2841, source = "auctionator", unit = 700, at = NOW - 7200 },
			} }
			local card, out = run()
			assert.are.equal("price", card.kind)
			assert.are.same({
				{ "Copper Bar", "Repost at 8s 99c", "9s 50c", "9s 00c (auctionator, 2h)", "9s 00c (lowest listing)", "8s 99c",
					"1c under the lowest listing." },
				{ "Bronze Bar", "Keep", "7s 00c", "7s 00c (auctionator, 2h)", "7s 00c (lowest listing)", "7s 00c",
					"Yours is the lowest listing: keep it." },
			}, section(card, "Advice").table.rows)
			assert.are.same({ id = 2840, name = "Copper Bar", yours = 950, listings = 1, low = 900, lowSource = "auctionator",
				value = 900, valueBasis = "listing", floor = 630, cap = 1350, suggested = 899, rule = "undercut",
				["do"] = "Repost at 8s 99c", why = "1c under the lowest listing.", afterCut = 854 }, out.items[1])
			local text = table.concat(card.warnings, "\n")
			assert.is_truthy(text:find("TradeSkillMaster has no usual price for 2 of these items: the lowest listing "
				.. "known stands in for it.", 1, true))
			-- no TSM number is in it, so the card does not say it is from TSM's numbers
			assert.is_true(has(section(card, "Notes").lines, "This is a rule of thumb, not a forecast."))
			local names = {}
			for _, src in ipairs(card.sources) do
				names[#names + 1] = src.name
			end
			assert.is_truthy(table.concat(names, "|"):find("Prices: auctionator", 1, true))
			assert.is_falsy(table.concat(names, "|"):find("tsm", 1, true))
		end)

		it("gives advice from a TSM lowest listing that came without the usual price", function()
			snap.auctions = nil
			prices = { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance", items = {
				{ id = 2840, source = "tsm", unit = 900, at = NOW, basis = "min" } } }
			local card, out = run({ items = { "copper bar" } })
			assert.are.same({ "Copper Bar", "Post at 8s 99c", "-", "9s 00c (TSM)", "9s 00c (lowest listing)", "8s 99c",
				"1c under the lowest listing." }, section(card, "Advice").table.rows[1])
			assert.are.equal("listing", out.items[1].valueBasis)
			assert.is_truthy(table.concat(card.warnings, "\n"):find("TradeSkillMaster has no usual price for 1 of these "
				.. "items: the lowest listing known stands in for it.", 1, true))
		end)

		it("shows how long ago a price was asked when that is over a day, and warns about prices over 7 days old",
			function()
			local DAY = 86400
			snap.auctions = { at = NOW - 60,
				items = { { id = 2840, count = 5, unit = 1000 }, { id = 2835, count = 5, unit = 60 } } }
			prices = { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance", items = {
				{ id = 2835, source = "tsm", unit = 45, at = NOW - DAY, basis = "min", tsm = { market = 50 } },
				{ id = 2840, source = "tsm", unit = 900, at = NOW - 200 * DAY, basis = "min", tsm = { market = 1000 } },
			} }
			local card = run()
			local rows = section(card, "Advice").table.rows
			-- exactly a day: the plain cell
			assert.are.same({ "45c (TSM)", "50c (market)" }, { rows[1][4], rows[1][5] })
			assert.are.same({ "9s 00c (TSM, asked 200d ago)", "10s 00c (market, asked 200d ago)" }, { rows[2][4], rows[2][5] })
			local found = {}
			for _, w in ipairs(card.warnings) do
				if w:find("days old", 1, true) then
					found[#found + 1] = w
				end
			end
			-- one entry gave the lowest listing and the usual price: one old price
			assert.are.same({ "1 price is more than 7 days old." }, found)
			-- an old scan beside it: two
			prices = { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance", items = {
				{ id = 2835, source = "scan", unit = 40, at = NOW - 8 * DAY, qty = 5 },
				{ id = 2835, source = "tsm", unit = 45, at = NOW - 9 * DAY, basis = "market" },
				{ id = 2840, source = "tsm", unit = 900, at = NOW - 2 * DAY, basis = "min", tsm = { market = 1000 } },
			} }
			card = run()
			rows = section(card, "Advice").table.rows
			assert.are.same({ "40c (scan, 8d)", "45c (market, asked 9d ago)" }, { rows[1][4], rows[1][5] })
			assert.are.same({ "9s 00c (TSM, asked 2d ago)", "10s 00c (market, asked 2d ago)" }, { rows[2][4], rows[2][5] })
			assert.is_truthy(table.concat(card.warnings, "\n"):find("2 prices are more than 7 days old.", 1, true))
		end)

		it("says a listing ends soon when it had under 30 minutes left, and when its time has run out", function()
			-- read 12 minutes ago
			snap.auctions.items[2].timeLeft = 900 -- 3 minutes left now
			snap.auctions.items[3].timeLeft = 600 -- over
			snap.auctions.items[1].timeLeft = 720 + 1800 -- 30 minutes left: not soon
			local card, out = run()
			local lines = section(card, "Notes").lines
			assert.is_true(has(lines, "Copper Bar at 9s 00c ends soon: about 3m left."))
			assert.is_true(has(lines, "Copper Bar at 9s 50c: its time has probably run out since your auctions were read."))
			for _, line in ipairs(lines) do
				assert.is_falsy(line:find("Rough Stone", 1, true))
			end
			-- rows that need a change come first: Rough Stone, Bronze Bar, then Copper Bar's two prices
			assert.are.same({ 2835, 2841, 2840, 2840 }, { out.items[1].id, out.items[2].id, out.items[3].id, out.items[4].id })
			assert.is_nil(out.items[1].endsSoon)
			assert.is_true(out.items[3].endsSoon)
			assert.is_true(out.items[4].endsSoon)
			assert.are.equal(1800, ns.Sell.LIMITS.endsSoon)
		end)

		it("counts the listings of one price that end soon and those whose time has run out, each on its own",
			function()
			snap.auctions = { at = NOW - 2400, items = {
				{ id = 2840, count = 20, unit = 900, timeLeft = 3600 }, -- 20 minutes left
				{ id = 2840, count = 20, unit = 900, timeLeft = 600 }, -- over
				{ id = 2840, count = 20, unit = 900, timeLeft = 90000 }, -- a day left
				{ id = 2840, count = 1, unit = 950, timeLeft = 2500 }, -- under 2 minutes left
				{ id = 2840, count = 1, unit = 950, timeLeft = 3000 }, -- 10 minutes left
				{ id = 2840, count = 1, unit = 950, timeLeft = 100 }, -- over
				{ id = 2840, count = 1, unit = 950, timeLeft = 0 }, -- over
				{ id = 2841, count = 1, bid = 4000, timeLeft = 0 },
				{ id = 2841, count = 1, bid = 4000 },
			} }
			local card, out = run()
			local lines = section(card, "Notes").lines
			assert.is_true(has(lines, "Copper Bar: 1 of 3 listings at 9s 00c has probably run out since your auctions "
				.. "were read."))
			assert.is_true(has(lines, "Copper Bar: 1 of 3 listings at 9s 00c ends soon: about 20m left."))
			assert.is_true(has(lines, "Copper Bar: 2 of 4 listings at 9s 50c have probably run out since your auctions "
				.. "were read."))
			assert.is_true(has(lines, "Copper Bar: 2 of 4 listings at 9s 50c end soon: the first in about 1m."))
			assert.is_true(has(lines, "Bronze Bar: 1 of 2 listings with a bid of 40s 00c has probably run out since your "
				.. "auctions were read."))
			local n = 0
			for _, line in ipairs(lines) do
				if line:find("run out", 1, true) or line:find("soon", 1, true) then
					n = n + 1
				end
			end
			assert.are.equal(5, n)
			assert.is_true(out.items[1].endsSoon)
			assert.is_true(out.items[2].endsSoon)
			assert.is_true(out.items[3].endsSoon)
		end)

		it("shows under it what is known per item: region sale, own average, auctions and what the cut leaves", function()
			local t = section(run(), "More per item").table
			assert.are.same({ "Item", "Region sells for", "Your average sale", "Auctions", "After the cut" }, t.columns)
			assert.are.same({
				{ "Rough Stone", "-", "-", "-", "about 37c" },
				{ "Bronze Bar", "-", "-", "-", "about 47s 50c" },
				{ "Copper Bar", "5s 00c", "9s 50c", "12", "about 8s 55c" },
			}, t.rows)
		end)

		it("leaves out a column nothing is known for", function()
			prices.items[3].tsm = { market = 1000 }
			local t = section(run(), "More per item").table
			assert.are.same({ "Item", "After the cut" }, t.columns)
		end)

		it("states the rule in one line and that it is a rule of thumb, not a forecast", function()
			local lines = section(run(), "Notes").lines
			assert.are.equal("Rule: keep your listing when it is the lowest. Else go 1c under the lowest listing, but "
				.. "not under 70% and not over 150% of TSM's usual price.", lines[1])
			assert.are.equal("This is a rule of thumb from TradeSkillMaster's numbers, not a forecast.", lines[2])
		end)

		it("does not promise an exact amount after the cut", function()
			local lines = section(run(), "Notes").lines
			assert.is_true(has(lines, "After the cut is a rough figure: it takes off about 5% and leaves the deposit out. "
				.. "Neither is confirmed for this game."))
			for _, row in ipairs(section(run(), "More per item").table.rows) do
				assert.is_truthy(row[#row]:find("^about "))
			end
		end)

		it("says so when a suggestion is more than 50% above the region's sale price", function()
			local lines = section(run(), "Notes").lines
			assert.is_true(has(lines, "Copper Bar: 9s 00c is more than 50% above what it sells for in the region "
				.. "(5s 00c)."))
			prices.items[3].tsm.regionSale = 600 -- 900 is exactly 150% of it: not more
			lines = section(run(), "Notes").lines
			for _, line in ipairs(lines) do
				assert.is_falsy(line:find("more than 50%%"))
			end
		end)

		it("says to sell to a vendor when a sale would not leave more than the vendor pays", function()
			data.items[2841].sell = 4900 -- 5000 leaves about 4750
			local card, out = run()
			-- "Vendor" is a row that needs a change: it comes before Copper Bar, which is kept
			assert.are.same({ "Bronze Bar", "Vendor", "bid 40s 00c, no buyout", "-", "50s 00c (market)", "49s 00c (vendor)",
				"Sell to a vendor: a sale at 50s 00c would leave about 47s 50c." }, section(card, "Advice").table.rows[2])
			-- the data is consistent: no suggestion under the floor, and no after-the-cut figure of a sale not advised
			assert.are.same({ id = 2841, name = "Bronze Bar", bid = 4000, listings = 1, value = 5000,
				valueBasis = "market", floor = 5159, cap = 7500, rule = "vendor", vendor = 4900, ["do"] = "Vendor",
				why = "Sell to a vendor: a sale at 50s 00c would leave about 47s 50c." }, out.items[2])
			for _, line in ipairs(section(card, "Notes").lines) do
				assert.is_falsy(line:find("a vendor pays", 1, true))
			end
			-- "More per item" shows what the vendor pays, which no cut is taken from
			local detail = section(card, "More per item").table
			assert.are.equal("After the cut", detail.columns[#detail.columns])
			assert.are.same({ "Bronze Bar", "49s 00c (vendor, no cut)" }, { detail.rows[2][1], detail.rows[2][#detail.rows[2]] })
			-- the 47s 50c of the sale that is not advised is in the reason and nowhere else
			local n = 0
			for _ in ns.Json.encode(card):gmatch("47s 50c") do
				n = n + 1
			end
			assert.are.equal(1, n)
		end)

		it("has no line about a rough figure after the cut when the only figure is a vendor's price", function()
			snap.auctions = { at = NOW - 60, items = { { id = 2841, count = 5, unit = 40 } } }
			data.items[2841].sell = 50
			prices = { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance", items = {
				{ id = 2841, source = "tsm", unit = 35, at = NOW, basis = "min", tsm = { market = 45 } } } }
			local card, out = run()
			assert.are.same({ { "Bronze Bar", "50c (vendor, no cut)" } }, section(card, "More per item").table.rows)
			assert.is_nil(out.items[1].afterCut)
			for _, line in ipairs(section(card, "Notes").lines) do
				assert.is_falsy(line:find("rough figure", 1, true))
			end
		end)

		it("says to sell to a vendor on every row of an item listed at several prices", function()
			snap.auctions = { at = NOW - 60, items = {
				{ id = 2841, count = 5, unit = 40 }, { id = 2841, count = 5, unit = 60 }, { id = 2841, count = 1, bid = 10 } } }
			data.items[2841].sell = 50
			prices = { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance", items = {
				{ id = 2841, source = "tsm", unit = 35, at = NOW, basis = "min", tsm = { market = 45 } } } }
			local card, out = run()
			local why = "Sell to a vendor: a sale at 45c would leave about 42c."
			assert.are.same({
				{ "Bronze Bar", "Vendor", "40c", "35c (TSM)", "45c (market)", "50c (vendor)", why },
				{ "Bronze Bar", "Vendor", "60c", "35c (TSM)", "45c (market)", "50c (vendor)", why },
				{ "Bronze Bar", "Vendor", "bid 10c, no buyout", "35c (TSM)", "45c (market)", "50c (vendor)", why },
			}, section(card, "Advice").table.rows)
			assert.are.same({ id = 2841, name = "Bronze Bar", yours = 60, listings = 1, rule = "vendor", vendor = 50,
				["do"] = "Vendor", why = why }, out.items[2])
			assert.are.same({ "vendor", 50 }, { out.items[3].rule, out.items[3].vendor })
		end)

		it("says the same for an item named without a listing known, and when the cheap listings are under the floor",
			function()
			snap.auctions = nil
			data.items[2841].sell = 50
			prices.items[4] = { id = 2841, source = "tsm", unit = 30, at = NOW, basis = "market", tsm = { market = 30 } }
			local _, out = run({ items = { "2841" } })
			assert.are.same({ id = 2841, name = "Bronze Bar", value = 30, valueBasis = "market", floor = 54, cap = 54,
				rule = "vendor", vendor = 50, ["do"] = "Vendor",
				why = "Sell to a vendor: a sale at 30c would leave about 28c." }, out.items[1])
			-- a new book: the price index of a book is built once
			prices = { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance", items = {
				{ id = 2841, source = "tsm", unit = 20, at = NOW, basis = "min", tsm = { market = 30 } },
			} }
			_, out = run({ items = { "2841" } })
			assert.are.same({ "vendor", 50, 20 }, { out.items[1].rule, out.items[1].vendor, out.items[1].low })
			assert.is_nil(out.items[1].suggested)
		end)

		it("never shows TSM's prices as fresh: the source carries a note in place of an age", function()
			local card = run()
			local tsm, scan, own
			for _, s in ipairs(card.sources) do
				if s.name == "Prices: tsm" then
					tsm = s
				elseif s.name == "Prices: scan" then
					scan = s
				elseif s.name == "Your auctions" then
					own = s
				end
			end
			assert.are.same({ name = "Prices: tsm", note = "TSM's last update" }, tsm)
			assert.are.same({ name = "Prices: scan", age = 300 }, scan)
			assert.are.same({ name = "Your auctions", note = "Read at the auction house", age = 720 }, own)
		end)

		it("names each item as a ref and offers a scan of them, and no other action", function()
			local card = run()
			local _, seen = helper.checkRefs(ns, card)
			assert.are.equal(2840, seen["item:Copper Bar"].id)
			assert.are.equal(3, #card.refs)
			assert.are.equal(1, #card.actions)
			assert.are.same({ type = "scan", label = "Scan these prices", data = { items = { 2835, 2841, 2840 } } },
				card.actions[1])
		end)

		it("returns the plain values per item", function()
			local _, out = run()
			assert.are.equal(NOW - 720, out.auctionsAt)
			assert.are.same({ id = 2840, name = "Copper Bar", yours = 900, listings = 1, low = 900, lowSource = "tsm",
				value = 1000, valueBasis = "market", floor = 700, cap = 1500, suggested = 900, rule = "keep",
				["do"] = "Keep", why = "Yours is the lowest listing: keep it.", regionSale = 500, avgSell = 950, num = 12,
				afterCut = 855 }, out.items[3])
			assert.are.equal(39, out.items[1].suggested)
			assert.are.equal("scan", out.items[1].lowSource)
			assert.are.same({}, out.unresolved)
		end)

		it("says no price is known for an item the book has no market price for, and gives no advice for it",
			function()
			prices.items[4] = { id = 2841, source = "vendor", unit = 4000, at = NOW } -- a merchant's price is no market price
			local card, out = run()
			assert.are.same({ "Bronze Bar", "-", "bid 40s 00c, no buyout", "-", "-", "-", "No price is known for it." },
				section(card, "Advice").table.rows[4])
			assert.is_nil(out.items[4].suggested)
			assert.are.equal("No price is known for it.", out.items[4].why)
		end)

		it("warns when the auctions were read more than a day ago, and when the list is partial", function()
			snap.auctions.at = NOW - 90000
			snap.auctions.partial = true
			local card = run()
			assert.are.equal("Your auctions, read 1d ago", card.subtitle)
			local text = table.concat(card.warnings, "\n")
			assert.is_truthy(text:find("Your auctions were read 1d ago: some may have sold or run out since. Open the "
				.. "Auctions tab at the auction house to read them again.", 1, true))
			assert.is_truthy(text:find("The game held only part of your auctions when they were read.", 1, true))
			assert.is_falsy(text:find("at most 200", 1, true))
		end)

		it("says so in other words when the addon kept the first 200 of more auctions", function()
			snap.auctions.truncated = true
			local text = table.concat(run().warnings, "\n")
			assert.is_truthy(text:find("You had more than 200 auctions: the addon keeps the first 200, by item.", 1, true))
			assert.is_falsy(text:find("The game held only part", 1, true))
		end)

		it("shows the first 50 items when more are listed, and says so", function()
			local items = {}
			for i = 1, 60 do
				items[i] = { id = 100000 + i, count = 1, unit = 100 }
				-- the card is about items TSM has a price for (11.10); before, any tsm entry in the book was enough
				prices.items[#prices.items + 1] = { id = 100000 + i, source = "tsm", unit = 100, at = NOW, basis = "market" }
			end
			snap.auctions.items = items
			local card, out = run()
			assert.are.equal(50, #section(card, "Advice").table.rows)
			assert.are.equal(50, #out.items)
			assert.is_true(has(section(card, "Notes").lines,
				"You have 60 kinds of item listed: these are the first 50. Ask about another one by its name."))
		end)

		it("says to open the Auctions tab once when the part is missing", function()
			snap.auctions = nil
			local card, out = run()
			assert.are.equal("missing", card.kind)
			local text = helper.cardText(card)
			assert.is_truthy(text:find("I have not seen your auctions yet.", 1, true))
			assert.is_truthy(text:find("Open the Auctions tab at the auction house once, then ask again. Or ask about one "
				.. "item: sell price copper bar.", 1, true))
			assert.are.same({}, out)
		end)

		it("says so when the player has nothing listed", function()
			snap.auctions.items = {}
			local card = run()
			assert.are.equal("price", card.kind)
			assert.is_true(has(card.sections[1].lines, "You had no auctions when the Auctions tab was last read, 12m ago."))
			assert.are.equal(0, #card.actions)
		end)
	end)

	describe("on named items", function()
		it("takes names and ids, one item each, a plural too, in the order asked", function()
			local card, out = run({ items = { "copper bars", "2841", "rough stone" } })
			local rows = section(card, "Advice").table.rows
			-- Copper Bar is listed at two prices: two rows
			assert.are.same({ "Copper Bar", "Copper Bar", "Bronze Bar", "Rough Stone" },
				{ rows[1][1], rows[2][1], rows[3][1], rows[4][1] })
			assert.are.equal(4, #rows)
			assert.is_nil(card.subtitle)
			assert.are.equal(2840, out.items[1].id)
		end)

		it("shows the player's own listing of a named item when it is known", function()
			local rows = section(run({ items = { "copper bar" } }), "Advice").table.rows
			assert.are.same({ "9s 00c", "9s 50c" }, { rows[1][3], rows[2][3] })
			assert.are.equal(2, #rows)
			snap.auctions = nil
			rows = section(run({ items = { "copper bar" } }), "Advice").table.rows
			assert.are.equal("-", rows[1][3])
			assert.are.equal("8s 99c", rows[1][6]) -- 1c under TSM's lowest listing: it is not known to be the player's
		end)

		it("lists what it could not match, and asks once for an item named twice", function()
			local card, out = run({ items = { "nothing like this", "copper bar", "2840" } })
			local rows = section(card, "Advice").table.rows
			assert.are.same({ "nothing like this", "-", "-", "-", "-", "-", "no match" }, rows[1])
			assert.are.same({ "Copper Bar", "Copper Bar" }, { rows[2][1], rows[3][1] }) -- its two prices
			-- the item of each row (5.1): none for the name that matched nothing
			local items = section(card, "Advice").table.items
			assert.are.equal(#rows, #items)
			assert.are.same({ 0, 2840, 2840 }, { items[1], items[2], items[3] })
			assert.are.equal(3, #rows)
			assert.are.same({ "nothing like this" }, out.unresolved)
			assert.is_truthy(table.concat(card.warnings, "\n"):find("No item found for: nothing like this", 1, true))
		end)

		it("answers with a missing card when nothing matches", function()
			local card = run({ items = { "nothing like this" } })
			assert.are.equal("missing", card.kind)
			assert.is_truthy(helper.cardText(card):find("No item found for: nothing like this", 1, true))
		end)
	end)

	describe("without a market price for the items", function()
		-- a merchant's price only: no scan, no TradeSkillMaster, no Auctionator
		local function noMarket()
			prices.items = { { id = 2835, source = "vendor", unit = 10, at = NOW } }
		end
		local function runWith(tsm, args, book)
			return run(args, { data = data, snapshot = snap, prices = book or prices, tsm = tsm })
		end
		local STILL = "You can still ask what an item costs: price of copper bar."

		it("the game, TSM is not there: says how to get prices and names the price check", function()
			noMarket()
			local card, out = runWith(false)
			assert.are.equal("missing", card.kind)
			assert.are.equal("No TradeSkillMaster prices", card.title)
			local text = helper.cardText(card)
			assert.is_truthy(text:find("Listing advice needs a price for the item, and I have none for Rough Stone, "
				.. "Copper Bar, Bronze Bar.", 1, true))
			assert.is_truthy(text:find("Install TradeSkillMaster, keep its desktop app running and ask again.", 1, true))
			assert.is_truthy(text:find(STILL, 1, true))
			assert.are.same({}, out)
		end)

		it("the game, TSM is there and has no price for these items: names them and tells nobody to install it",
			function()
			noMarket()
			local card, out = runWith(true)
			assert.are.equal("missing", card.kind)
			assert.are.equal("No TradeSkillMaster prices", card.title)
			local text = helper.cardText(card)
			assert.is_truthy(text:find("TradeSkillMaster has no price for Rough Stone, Copper Bar, Bronze Bar.", 1, true))
			assert.is_truthy(text:find("TradeSkillMaster gets its prices from its desktop app: keep that running, wait a "
				.. "moment and ask again.", 1, true))
			assert.is_truthy(text:find(STILL, 1, true))
			assert.is_falsy(text:find("Install", 1, true))
			assert.are.same({}, out)
			-- one item asked
			text = helper.cardText(runWith(true, { items = { "bronze bar" } }))
			assert.is_truthy(text:find("TradeSkillMaster has no price for Bronze Bar.", 1, true))
		end)

		it("names five items at most", function()
			local items = {}
			for i = 1, 8 do
				items[i] = { id = 100000 + i, count = 1, unit = 100 }
			end
			snap.auctions.items = items
			noMarket()
			local text = helper.cardText(runWith(true))
			assert.is_truthy(text:find("TradeSkillMaster has no price for item 100001, item 100002, item 100003, "
				.. "item 100004, item 100005 and 3 more.", 1, true))
		end)

		-- what a card of the helper may not say: the helper has the saved prices only, and nothing it could wait for
		local function helperText(card)
			assert.are.equal("missing", card.kind)
			assert.are.equal("No saved prices", card.title)
			local text = helper.cardText(card)
			for _, word in ipairs({ "Install", "running", "wait", "ask again" }) do
				assert.is_falsy(text:find(word, 1, true), word)
			end
			assert.is_truthy(text:find("The game saves prices when you log out: for your auctions and, as far as the time "
				.. "allows, for your profession items. Ask in the game for a live answer.", 1, true))
			assert.is_truthy(text:find(STILL, 1, true))
			return text
		end

		it("the helper: says the saved prices have none for the items, and never to wait or keep TSM running",
			function()
			noMarket()
			local card, out = run()
			local text = helperText(card)
			assert.is_truthy(text:find("The saved prices have none for Rough Stone, Copper Bar, Bronze Bar.", 1, true))
			assert.are.same({}, out)
			-- junk in ctx.tsm is no answer either way
			helperText(runWith("yes"))
		end)

		it("the helper says the same with no price book at all", function()
			local card = run({ items = { "copper bar" } }, { data = data, snapshot = snap })
			assert.is_truthy(helperText(card):find("The saved prices have none for Copper Bar.", 1, true))
		end)

		it("the helper says the same when the book holds TSM prices for other items", function()
			local text = helperText(run({ items = { "linen cloth" } }))
			assert.is_truthy(text:find("The saved prices have none for Linen Cloth.", 1, true))
		end)

		it("answers with the stored prices when TSM is gone but the book still holds them", function()
			local card = runWith(false)
			assert.are.equal("price", card.kind)
		end)

		it("gives the advice when one of the items has a price, and says which have none", function()
			prices.items[4] = nil
			local card = runWith(true)
			assert.are.equal("price", card.kind)
			assert.are.equal("No price is known for it.", section(card, "Advice").table.rows[4][7])
		end)

		it("gives the advice from a scan alone, in the game without TSM and in the helper", function()
			prices.items = { prices.items[1] } -- the scan of Rough Stone
			for _, tsm in ipairs({ false, "helper" }) do
				local card, out = runWith(tsm ~= "helper" and tsm or nil)
				assert.are.equal("price", card.kind)
				assert.are.same({ "Rough Stone", "Repost at 39c", "60c", "40c (scan, 5m)", "40c (lowest listing)", "39c",
					"1c under the lowest listing." }, section(card, "Advice").table.rows[1])
				assert.are.equal("No price is known for it.", out.items[2].why)
			end
		end)
	end)

	it("answers with a missing card when the game data is not loaded", function()
		local card = run({ items = { "copper bar" } }, { data = false, snapshot = snap, prices = prices })
		assert.are.equal("missing", card.kind)
	end)

	it("offers one action, a scan, and nothing that posts, cancels or changes a price", function()
		for _, args in ipairs({ {}, { items = { "copper bar" } } }) do
			local actions = run(args).actions
			assert.are.equal(1, #actions)
			assert.are.equal("scan", actions[1].type)
			assert.are.same({ "data", "label", "type" }, ns.Util.sortedKeys(actions[1]))
		end
	end)

	describe("Tools.priceItems", function()
		it("gives the named items, once each and ascending, and the same list for TSM's detail", function()
			local ids, detail = ns.Tools.priceItems(data, "sell_advice", { items = { "2841", "copper bars", "2840" } })
			assert.are.same({ 2840, 2841 }, ids)
			assert.are.same({ 2840, 2841 }, detail)
		end)

		it("gives the items of the player's auctions when none is named", function()
			local ids, detail = ns.Tools.priceItems(data, "sell_advice", {}, snap)
			assert.are.same({ 2835, 2840, 2841 }, ids)
			assert.are.same({ 2835, 2840, 2841 }, detail)
			assert.are.same({}, (ns.Tools.priceItems(data, "sell_advice", {})))
		end)

		it("asks no detail for the other tools", function()
			local ids, detail = ns.Tools.priceItems(data, "price_check", { items = { "2841" } })
			assert.are.same({ 2841 }, ids)
			assert.is_nil(detail)
		end)
	end)
end)
