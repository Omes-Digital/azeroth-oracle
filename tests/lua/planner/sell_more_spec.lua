local helper = require("tests.lua.helper")

-- sell_advice with what TradeSkillMaster's price files add (contract 11.10): how well an item sells, the trend of
-- its price, the refined rule, the "Do" column, and the second scope, the bags. Every figure here is made up.
describe("Sell, with sale rates and trends", function()
	local ns, Sell
	local NOW = helper.NOW

	before_each(function()
		ns = helper.loadAddon()
		Sell = ns.Sell
	end)

	it("keeps the new thresholds in the one table of limits", function()
		assert.are.equal(0.40, Sell.LIMITS.sellsWell)
		assert.are.equal(0.15, Sell.LIMITS.sells)
		assert.are.equal(0.05, Sell.LIMITS.sellsSlowly)
		assert.are.equal(1.15, Sell.LIMITS.rising)
		assert.are.equal(0.85, Sell.LIMITS.falling)
		assert.are.equal(20, Sell.LIMITS.bagRows)
	end)

	describe("how well it sells", function()
		it("gives a word for a sale rate in thousandths", function()
			assert.are.equal("sells well", Sell.rateWord(1000))
			assert.are.equal("sells well", Sell.rateWord(400))
			assert.are.equal("sells", Sell.rateWord(399))
			assert.are.equal("sells", Sell.rateWord(150))
			assert.are.equal("sells slowly", Sell.rateWord(149))
			assert.are.equal("sells slowly", Sell.rateWord(50))
			assert.are.equal("rarely sells", Sell.rateWord(49))
			assert.are.equal("rarely sells", Sell.rateWord(0))
		end)

		it("says nothing without a sale rate", function()
			assert.is_nil(Sell.rateWord(nil))
			assert.is_nil(Sell.rateWord("400"))
			assert.is_nil(Sell.rateWord(-1))
			assert.is_nil(Sell.rateText(nil))
		end)

		it("shows the word and the percentage", function()
			assert.are.equal("sells well (45%)", Sell.rateText(450))
			assert.are.equal("sells (15%)", Sell.rateText(150))
			assert.are.equal("rarely sells (2%)", Sell.rateText(20))
			assert.are.equal("rarely sells (under 1%)", Sell.rateText(4))
			assert.are.equal("rarely sells (0%)", Sell.rateText(0))
		end)
	end)

	describe("trend", function()
		it("is rising at 115% and falling at 85% of the older price, else steady", function()
			assert.are.equal("rising", Sell.trend(115, 100))
			assert.are.equal("rising", Sell.trend(2300, 2000))
			assert.are.equal("steady", Sell.trend(114, 100))
			assert.are.equal("steady", Sell.trend(100, 100))
			assert.are.equal("steady", Sell.trend(86, 100))
			assert.are.equal("falling", Sell.trend(85, 100))
			assert.are.equal("falling", Sell.trend(1, 100))
		end)

		it("is not given without both values", function()
			assert.is_nil(Sell.trend(100, nil))
			assert.is_nil(Sell.trend(nil, 100))
			assert.is_nil(Sell.trend(100, 0))
			assert.is_nil(Sell.trendText(100, nil))
		end)

		it("is shown as one word with the two numbers", function()
			assert.are.equal("rising (11s 50c against 10s 00c)", Sell.trendText(1150, 1000))
			assert.are.equal("steady (50c against 50c)", Sell.trendText(50, 50))
			assert.are.equal("falling (40c against 50c)", Sell.trendText(40, 50))
		end)
	end)

	describe("how many sell", function()
		it("reads TSM's figure in thousandths as about N sold a day, and suggests no quantity", function()
			assert.are.equal("about 12 sold a day", Sell.soldText(12345))
			assert.are.equal("about 10 sold a day", Sell.soldText(9960))
			assert.are.equal("about 1.5 sold a day", Sell.soldText(1500))
			assert.are.equal("about 2 sold a day", Sell.soldText(2000))
			assert.are.equal("about 0.1 sold a day", Sell.soldText(100))
			assert.are.equal("less than 0.1 sold a day", Sell.soldText(40))
			assert.are.equal("less than 0.1 sold a day", Sell.soldText(0))
			assert.is_nil(Sell.soldText(nil))
		end)
	end)

	describe("values of a price book", function()
		local function fileBook(tsm, extra)
			tsm.from = "public"
			local b = { v = 1, at = NOW, items = {
				{ id = 2840, source = "tsm", unit = 900, at = NOW - 7200, basis = "min", tsm = tsm },
			}, public = { region = "eu", realm = "normal", faction = "Alliance" } }
			for k, v in pairs(extra or {}) do
				b[k] = v
			end
			return b
		end

		it("carries the three prices, the sale rate, how many sell, and both trends", function()
			local v = Sell.values(fileBook({ market = 1200, recent = 900, historical = 1000, regionSale = 800,
				regionMarket = 1100, regionHistorical = 1050, saleRate = 450, soldPerDay = 12345 }), 2840, NOW)
			assert.are.equal(1200, v.market)
			assert.are.equal(900, v.recent)
			assert.are.equal(1000, v.historical)
			assert.are.equal(450, v.saleRate)
			assert.are.equal(12345, v.soldPerDay)
			assert.are.equal("rising", v.trend) -- 1200 against 1000
			assert.are.equal("falling", v.lastDays) -- 900 against 1200
			assert.are.equal(1200, v.value)
			assert.are.equal("market", v.valueBasis)
		end)

		it("gives no trend without both values", function()
			local v = Sell.values(fileBook({ market = 1200 }), 2840, NOW)
			assert.is_nil(v.trend)
			assert.is_nil(v.lastDays)
		end)

		it("says where the value is from and how old it is: a file has a real age", function()
			local v = Sell.values(fileBook({ market = 1200 }), 2840, NOW)
			assert.are.equal("tsm file", v.valueSource)
			assert.are.equal(7200, v.valueAge)
			assert.is_true(v.lowFile)
			assert.are.equal("tsm", v.lowSource)
			assert.are.equal(7200, v.lowAge)
			local addon = Sell.values({ v = 1, at = NOW, items = {
				{ id = 2840, source = "tsm", unit = 900, at = NOW - 60, basis = "min", tsm = { market = 1000 } } } }, 2840, NOW)
			assert.are.equal("tsm", addon.valueSource)
			assert.is_nil(addon.lowFile)
		end)

		it("keeps the realm's market value for an item that rarely sells, with what it sold for beside it", function()
			local v = Sell.values(fileBook({ market = 1200, regionSale = 800, saleRate = 49 }), 2840, NOW)
			assert.are.equal(1200, v.value)
			assert.are.equal("market", v.valueBasis)
			assert.are.equal(800, v.regionSale)
			-- at 5% alike
			v = Sell.values(fileBook({ market = 1200, regionSale = 800, saleRate = 50 }), 2840, NOW)
			assert.are.equal(1200, v.value)
			-- and without the region figure
			v = Sell.values(fileBook({ market = 1200, saleRate = 10 }), 2840, NOW)
			assert.are.equal(1200, v.value)
			assert.are.equal("market", v.valueBasis)
		end)

		it("keeps a sale rate of zero: it is a figure, not a gap", function()
			local v = Sell.values(fileBook({ market = 1200, regionSale = 800, saleRate = 0 }), 2840, NOW)
			assert.are.equal(0, v.saleRate)
			assert.are.equal(1200, v.value)
		end)

		it("takes the region's figures from the region rows for an item without a tsm entry", function()
			local b = { v = 1, at = NOW, items = {}, region = {
				{ id = 2841, at = NOW - 86400, regionMarket = 700, regionSale = 600, saleRate = 300, soldPerDay = 2000 },
			} }
			local v = Sell.values(b, 2841, NOW)
			assert.are.equal(700, v.value)
			assert.are.equal("regionMarket", v.valueBasis)
			assert.are.equal(600, v.regionSale)
			assert.are.equal(300, v.saleRate)
			assert.are.equal(2000, v.soldPerDay)
			assert.are.equal("tsm region", v.valueSource)
			assert.are.equal(86400, v.valueAge)
			assert.is_nil(v.low)
		end)

		it("fills what an entry of the TSM addon lacks from the region rows, and keeps the addon's value", function()
			local b = { v = 1, at = NOW, items = {
				{ id = 2841, source = "tsm", unit = 900, at = NOW - 60, basis = "min", tsm = { market = 1000, avgSell = 950 } },
			}, region = { { id = 2841, at = NOW - 86400, regionMarket = 700, regionSale = 600, saleRate = 300 } } }
			local v = Sell.values(b, 2841, NOW)
			assert.are.equal(1000, v.value)
			assert.are.equal("tsm", v.valueSource)
			assert.are.equal(600, v.regionSale)
			assert.are.equal(300, v.saleRate)
			assert.are.equal(950, v.avgSell)
		end)
	end)

	describe("the rule, refined", function()
		local function rule(fields)
			local v = { value = 1000, floor = 700, cap = 1500 }
			for k, x in pairs(fields) do
				v[k] = x
			end
			return Sell.rule(v)
		end

		it("goes down to the floor with a falling price when the lowest listing is under it", function()
			local r = rule({ low = 600, trend = "falling" })
			assert.are.equal(700, r.price)
			assert.are.equal("follow", r.code)
			assert.are.equal("The price is falling: go down with it to the floor, 7s 00c, and no lower.", r.reason)
			assert.are.equal("follow", rule({ yours = 1000, low = 10, trend = "falling" }).code)
		end)

		it("waits as before when the price is steady, rising or not known", function()
			for _, trend in ipairs({ "steady", "rising" }) do
				local r = rule({ low = 600, trend = trend })
				assert.are.equal("wait", r.code)
				assert.are.equal(1000, r.price)
			end
			assert.are.equal("wait", rule({ low = 600 }).code)
		end)

		it("says a higher price may hold when the price is rising and yours is the lowest", function()
			local r = rule({ yours = 900, low = 900, trend = "rising" })
			assert.are.equal("keep", r.code)
			assert.are.equal(900, r.price)
			assert.are.equal(1000, r.upper)
			assert.are.equal("Yours is the lowest listing and the price is rising: a higher price may hold, up to "
				.. "10s 00c.", r.reason)
		end)

		it("gives no upper figure when yours is at the usual price already, or the price is not rising", function()
			local r = rule({ yours = 1000, low = 1200, trend = "rising" })
			assert.are.equal("keep", r.code)
			assert.is_nil(r.upper)
			assert.are.equal("Yours is the lowest listing: keep it.", r.reason)
			assert.is_nil(rule({ yours = 900, low = 900, trend = "steady" }).upper)
			assert.is_nil(rule({ yours = 900, low = 900 }).upper)
		end)

		it("never names an upper figure above the cap", function()
			-- 8s 00c is above the floor (7s 00c): a listing under the floor is not kept (rule 1, `under`)
			local r = rule({ yours = 800, low = 800, trend = "rising", cap = 900 })
			assert.are.equal("keep", r.code)
			assert.are.equal(900, r.upper)
		end)

		it("says a listing may run out unsold when the item rarely sells", function()
			local r = rule({ low = 900, saleRate = 49 })
			assert.are.equal(899, r.price)
			assert.are.equal("undercut", r.code)
			assert.is_true(r.slow)
			assert.are.equal("1c under the lowest listing. It rarely sells: a listing may run out unsold.", r.reason)
			r = rule({ low = 900, saleRate = 50 })
			assert.is_nil(r.slow)
			assert.are.equal("1c under the lowest listing.", r.reason)
			assert.is_true(rule({ yours = 900, low = 900, saleRate = 0 }).slow)
		end)
	end)

	describe("the Do column", function()
		it("maps every code of the rule to a word in one table", function()
			assert.are.equal("Keep", Sell.DO.keep)
			assert.are.equal("Repost", Sell.DO.value)
			assert.are.equal("Repost", Sell.DO.undercut)
			assert.are.equal("Repost", Sell.DO.cap)
			assert.are.equal("Repost", Sell.DO.follow)
			assert.are.equal("Wait", Sell.DO.wait)
			assert.are.equal("Vendor", Sell.DO.vendor)
			-- every code the rule gives has a word
			local codes = {
				Sell.rule({ yours = 9, low = 9, value = 10 }).code,
				Sell.rule({ value = 10 }).code,
				Sell.rule({ low = 1, value = 1000 }).code,
				Sell.rule({ low = 1, value = 1000, trend = "falling" }).code,
				Sell.rule({ low = 900, value = 1000 }).code,
				Sell.rule({ low = 9000, value = 1000 }).code,
			}
			for _, code in ipairs(codes) do
				assert.is_string(Sell.DO[code], code)
			end
		end)

		it("says Repost at the price for a listing, Post at for an item not listed", function()
			assert.are.equal("Repost at 8s 99c", Sell.doText("undercut", 899, true, 1000))
			assert.are.equal("Repost at 8s 99c", Sell.doText("undercut", 899, true, nil)) -- a bid only
			assert.are.equal("Post at 8s 99c", Sell.doText("undercut", 899, false, nil))
			assert.are.equal("Keep", Sell.doText("keep", 900, true, 900))
			assert.are.equal("Wait", Sell.doText("wait", 1000, true, 1000))
			assert.are.equal("Vendor", Sell.doText("vendor", 1000, true, 1000))
		end)

		it("says Keep when the suggestion is the price the listing has", function()
			assert.are.equal("Keep", Sell.doText("value", 1000, true, 1000))
		end)

		it("has no word for a code it does not know", function()
			assert.is_nil(Sell.doText("something", 5, true, 5))
			assert.is_nil(Sell.doText(nil, nil, false, nil))
		end)
	end)
end)

describe("sell_advice with a price file", function()
	local ns, data, snap, prices
	local NOW = helper.NOW
	local CREDIT = "Pricing data from TradeSkillMaster (tradeskillmaster.com)"
	local FILE_AT = NOW - 3 * 3600

	local function entry(id, unit, basis, tsm)
		tsm.from = "public"
		return { id = id, source = "tsm", unit = unit, at = FILE_AT, basis = basis, tsm = tsm }
	end

	before_each(function()
		ns = helper.loadAddon()
		data = helper.dataMini()
		snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
		snap.auctions = { at = NOW - 720, items = {
			{ id = 2835, count = 20, unit = 60 },
			{ id = 2836, count = 4, unit = 500 },
			{ id = 2840, count = 10, unit = 900 },
			{ id = 2840, count = 5, unit = 950 },
			{ id = 2841, count = 1, bid = 4000 },
		} }
		prices = { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance",
			public = { region = "eu", realm = "normal", faction = "Alliance" }, items = {
			-- sells well, rising over the long run: 1c under the lowest listing
			entry(2835, 45, "min", { market = 50, recent = 50, historical = 40, saleRate = 450, soldPerDay = 12345 }),
			-- cheap listings and a falling price: down to the floor
			{ id = 2836, source = "scan", unit = 300, at = NOW - 300, qty = 9 },
			entry(2836, 320, "min", { market = 1000, recent = 800, historical = 1000, saleRate = 200 }),
			-- rarely sells: the value is what it sold for; yours is the lowest
			entry(2840, 900, "min", { market = 1000, historical = 1000, regionSale = 500, saleRate = 20, avgSell = 950,
				num = 12 }),
			-- no lowest listing known
			entry(2841, 5000, "market", { market = 5000, recent = 4000, historical = 6000, saleRate = 100 }),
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

	local function sourceNamed(card, name)
		for _, s in ipairs(card.sources) do
			if s.name == name then
				return s
			end
		end
	end

	it("takes a scope: auctions or bags, and nothing else", function()
		assert.is_true(ns.Registry.validateArgs("sell_advice", ns.Json.object({ scope = "auctions" })))
		assert.is_true(ns.Registry.validateArgs("sell_advice", ns.Json.object({ scope = "bags" })))
		assert.is_false(ns.Registry.validateArgs("sell_advice", ns.Json.object({ scope = "bank" })))
		assert.is_false(ns.Registry.validateArgs("sell_advice", ns.Json.object({ scope = 1 })))
	end)

	describe("on the player's own auctions", function()
		it("has a Do column, and the rows that need a change come first", function()
			local card, out = run()
			local t = section(card, "Advice").table
			assert.are.same({ "Item", "Do", "Yours", "Lowest", "Market", "Suggested", "Why" }, t.columns)
			assert.are.same({
				{ "Rough Stone", "Repost at 44c", "60c", "45c (TSM file, 3h)", "50c (market)", "44c",
					"1c under the lowest listing." },
				{ "Bronze Bar", "Repost at 50s 00c", "bid 40s 00c, no buyout", "-", "50s 00c (market)", "50s 00c",
					"No other listing is known: post at the usual price." },
				-- 5s 00c is under the floor of 7s 00c already: going "down to the floor" would raise it
				{ "Coarse Stone", "Keep", "5s 00c", "3s 00c (scan, 5m)", "10s 00c (market)", "5s 00c",
					"The price is falling and yours is under the floor already: keep it, and go no lower." },
				-- it rarely sells, and the usual price stays the realm's market value
				{ "Copper Bar", "Keep", "9s 00c", "9s 00c (TSM file, 3h)", "10s 00c (market)", "9s 00c",
					"Yours is the lowest listing: keep it. It rarely sells: a listing may run out unsold." },
				-- the second price of the same item: a row of its own, right under the first
				{ "Copper Bar", "-", "9s 50c", "9s 00c (TSM file, 3h)", "10s 00c (market)", "9s 00c",
					"Dearer than your own lowest listing (9s 00c)." },
			}, t.rows)
			-- the data is in the order of the rows
			local ids = {}
			for i, item in ipairs(out.items) do
				ids[i] = item.id
			end
			assert.are.same({ 2835, 2841, 2836, 2840, 2840 }, ids)
			assert.are.equal("Repost at 44c", out.items[1]["do"])
			assert.are.equal(450, out.items[1].saleRate)
			assert.are.equal("rising", out.items[1].trend)
			assert.are.equal("falling", out.items[3].lastDays)
			assert.are.equal("hold", out.items[3].rule)
		end)

		it("puts Wait after the rows to repost and before the rows to keep", function()
			prices.items[3].tsm.recent = 1000 -- steady: wait
			local t = section(run(), "Advice").table
			local order = {}
			for i, row in ipairs(t.rows) do
				order[i] = row[1] .. ": " .. row[2]
			end
			assert.are.same({ "Rough Stone: Repost at 44c", "Bronze Bar: Repost at 50s 00c", "Coarse Stone: Wait",
				"Copper Bar: Keep", "Copper Bar: -" }, order)
		end)

		it("shows how it sells: the sale rate, both trends and TSM's region figure", function()
			local t = section(run(), "How it sells").table
			assert.are.same({ "Item", "Sells", "Trend (14 against 60 days)", "Last days (against 14 days)",
				"TSM's region figure" }, t.columns)
			assert.are.same({
				{ "Rough Stone", "sells well (45%)", "rising (50c against 40c)", "steady (50c against 50c)",
					"about 12 sold a day" },
				{ "Bronze Bar", "sells slowly (10%)", "falling (50s 00c against 60s 00c)",
					"falling (40s 00c against 50s 00c)", "-" },
				{ "Coarse Stone", "sells (20%)", "steady (10s 00c against 10s 00c)", "falling (8s 00c against 10s 00c)", "-" },
				{ "Copper Bar", "rarely sells (2%)", "steady (10s 00c against 10s 00c)", "-", "-" },
			}, t.rows)
			-- the sale rate of each row as a whole percentage (5.1): the window draws it as a small gauge
			assert.are.same({ 45, 10, 20, 2 }, t.shares)
			assert.are.equal(4, #t.items)
			assert.are.equal(2840, t.items[4])
		end)

		it("leaves that table out when the book has no sale rate, trend or region figure", function()
			for _, e in ipairs(prices.items) do
				if e.tsm then
					e.tsm = { from = "public", market = e.tsm.market }
				end
			end
			assert.is_nil(section(run(), "How it sells"))
		end)

		it("says a higher price may hold when yours is the lowest and the price is rising", function()
			prices.items[4].tsm = { from = "public", market = 1000, recent = 1200, historical = 1000 }
			local card, out = run()
			local t = section(card, "Advice").table
			-- the last row is the item's dearer listing; the one before it is its lowest
			local row = t.rows[#t.rows - 1]
			assert.are.equal("Copper Bar", row[1])
			assert.are.equal("Keep", row[2])
			assert.are.equal("9s 00c", row[3])
			assert.are.equal("9s 00c", row[6])
			assert.are.equal("Yours is the lowest listing and the price is rising: a higher price may hold, up to "
				.. "10s 00c.", row[7])
			assert.are.equal(1000, out.items[#out.items - 1].upper)
			assert.is_nil(out.items[#out.items].upper)
		end)

		it("explains the words in the notes, with the thresholds, and suggests no quantity", function()
			local lines = section(run(), "Notes").lines
			assert.are.equal("This is a rule of thumb from TradeSkillMaster's numbers, not a forecast.", lines[2])
			assert.is_true(has(lines, "Sells is TSM's sale rate for the region: 40% and up sells well, 15% and up sells, "
				.. "5% and up sells slowly, less rarely sells."))
			assert.is_true(has(lines, "Trend: 115% or more of the older price is rising, 85% or less is falling. With a "
				.. "falling price the advice follows a cheap listing down to the floor."))
			assert.is_true(has(lines, "TSM's region figure does not say what it is counted over, so I suggest no "
				.. "quantity."))
		end)

		it("names the file with its real age and carries the credit line", function()
			local card = run()
			assert.are.same({ name = "Prices: TSM price file (eu, normal, Alliance)", age = 3 * 3600 },
				sourceNamed(card, "Prices: TSM price file (eu, normal, Alliance)"))
			assert.are.same({ name = CREDIT, note = "Price file: eu, normal, Alliance" }, sourceNamed(card, CREDIT))
			assert.is_nil(sourceNamed(card, "Prices: tsm"))
			assert.are.same({ name = "Prices: scan", age = 300 }, sourceNamed(card, "Prices: scan"))
		end)

		it("carries no credit line when every price is the TSM addon's", function()
			for _, e in ipairs(prices.items) do
				if e.tsm then
					e.tsm.from = nil
				end
			end
			prices.public = nil
			local card = run()
			assert.is_nil(sourceNamed(card, CREDIT))
			assert.are.same({ name = "Prices: tsm", note = "TSM's last update, asked 3h ago" },
				sourceNamed(card, "Prices: tsm"))
		end)

		it("offers nothing that posts, cancels or changes a price", function()
			for _, action in ipairs(run().actions) do
				assert.are.equal("scan", action.type)
			end
		end)
	end)

	describe("on named items", function()
		it("keeps the order asked, and says Post at for an item the player has not listed", function()
			snap.auctions = nil
			local t = section(run({ items = { "copper bar", "rough stone" } }), "Advice").table
			assert.are.equal("Copper Bar", t.rows[1][1])
			assert.are.equal("Post at 8s 99c", t.rows[1][2]) -- under the lowest listing, by the realm's market value
			assert.are.equal("Rough Stone", t.rows[2][1])
			assert.are.equal("Post at 44c", t.rows[2][2])
		end)

		it("gives advice for an item only the region file knows, from the region's figures", function()
			prices.region = { { id = 2880, at = NOW - 86400, regionMarket = 400, regionSale = 380, saleRate = 600,
				soldPerDay = 3000 } }
			local card, out = run({ items = { "weak flux" } })
			local t = section(card, "Advice").table
			assert.are.same({ "Weak Flux", "Post at 4s 00c", "-", "-", "4s 00c (region)", "4s 00c",
				"No other listing is known: post at the usual price." }, t.rows[1])
			assert.are.same({ "Weak Flux", "sells well (60%)", "about 3 sold a day" },
				section(card, "How it sells").table.rows[1])
			assert.are.equal("regionMarket", out.items[1].valueBasis)
			assert.are.same({ name = "Prices: TSM region file (eu)", age = 86400 },
				sourceNamed(card, "Prices: TSM region file (eu)"))
			assert.is_truthy(sourceNamed(card, CREDIT))
		end)

		it("works from region rows alone, with no tsm entry in the book", function()
			local b = { v = 1, at = NOW, items = {}, region = { { id = 2880, at = NOW - 60, regionSale = 380 } } }
			local card = run({ items = { "weak flux" } }, { data = data, snapshot = snap, prices = b })
			assert.are.equal("price", card.kind)
			assert.are.equal("3s 80c (region sale)", section(card, "Advice").table.rows[1][5])
		end)
	end)

	describe("without a market price for the items", function()
		local FILES = "Turn on Price files on the helper's settings page to get TradeSkillMaster's public prices "
			.. "without its addon."
		-- a merchant's price only: no scan, no TradeSkillMaster, no Auctionator
		local function noMarket(tsm)
			return run({}, { data = data, snapshot = snap, tsm = tsm, prices = { v = 1, at = NOW, items = {
				{ id = 2835, source = "vendor", unit = 10, at = NOW } } } })
		end

		it("names both ways to get them: the helper's price files and the TSM addon, and no command", function()
			local card = noMarket(false)
			assert.are.equal("missing", card.kind)
			local text = helper.cardText(card)
			assert.is_truthy(text:find("Listing advice needs a price for the item, and I have none for ", 1, true))
			assert.is_truthy(text:find("Install TradeSkillMaster, keep its desktop app running and ask again. " .. FILES,
				1, true))
			assert.is_nil(text:find("/oracle", 1, true))
		end)

		it("names the price files when TSM is there without a price, and in the helper", function()
			for _, tsm in ipairs({ true, "helper" }) do
				local card
				if tsm == "helper" then
					card = noMarket(nil)
				else
					card = noMarket(tsm)
				end
				assert.are.equal("missing", card.kind)
				local text = helper.cardText(card)
				assert.is_truthy(text:find(FILES, 1, true))
				assert.is_nil(text:find("/oracle", 1, true))
			end
		end)

		it("gives advice from a scanned listing alone: no price file is needed for that", function()
			local card = run({}, { data = data, snapshot = snap, prices = { v = 1, at = NOW, items = {
				{ id = 2835, source = "scan", unit = 40, at = NOW - 300, qty = 200 } } } })
			assert.are.equal("price", card.kind)
		end)
	end)

	describe("on the bags", function()
		local function bagRun(overrides)
			return run({ scope = "bags" }, overrides)
		end

		before_each(function()
			-- bags of the fixture: 12 Rough Stone, 40 Copper Bar, 8 Bronze Bar
			table.insert(snap.bags.items, { id = 910001, count = 1 }) -- starts a quest
			table.insert(snap.bags.items, { id = 2880, count = 3 }) -- no price
			snap.bank = { at = NOW - 3 * 86400, items = { { id = 2589, count = 5 }, { id = 2840, count = 10 } } }
			prices.items = {
				entry(2589, 90, "min", { market = 100, saleRate = 30 }),
				entry(2835, 45, "min", { market = 50, saleRate = 450 }),
				entry(2840, 900, "min", { market = 1000, saleRate = 200 }),
				entry(2841, 5000, "market", { market = 5000 }),
				entry(910001, 700, "min", { market = 800 }),
			}
		end)

		it("ranks what the character carries by what it would bring after the cut, against the vendor price", function()
			local card, out = bagRun()
			assert.are.equal("price", card.kind)
			assert.are.equal("Worth selling", card.title)
			assert.are.equal("Your bags, read 0s ago, and your bank, read 3d ago", card.subtitle)
			local t = section(card, "Worth selling").table
			assert.are.same({ "Item", "Count", "Do", "For all, after the cut", "Vendor pays for all", "Sells", "Why" },
				t.columns)
			assert.are.same({
				-- the player's own listing at 9s 00c is the lowest: more of it goes beside that one, not under it
				{ "Copper Bar", "40 + 10 in the bank (3d)", "Post at 9s 00c", "about 4g 27s 50c", "5s 00c", "sells (20%)",
					"The lowest listing is your own: post at the same price." },
				{ "Bronze Bar", "8", "Post at 50s 00c", "about 3g 80s 00c", "4s 00c", "-",
					"No other listing is known: post at the usual price." },
				{ "Rough Stone", "12", "Post at 44c", "about 4s 92c", "24c", "sells well (45%)",
					"1c under the lowest listing." },
				{ "Linen Cloth", "5 in the bank (3d)", "Post at 89c", "about 4s 20c", "65c", "rarely sells (3%)",
					"1c under the lowest listing. It rarely sells: a listing may run out unsold." },
			}, t.rows)
			assert.are.equal("bags", out.scope)
			assert.are.equal(81662, out.total)
			assert.are.equal(989, out.vendorTotal)
			assert.are.equal(2840, out.items[1].id)
			assert.are.equal(50, out.items[1].count)
			assert.are.equal(10, out.items[1].bank)
			assert.are.equal(42750, out.items[1].total)
			assert.are.equal(855, out.items[1].afterCut)
			assert.are.equal(500, out.items[1].vendor)
			assert.are.equal(1, out.noPrice)
			assert.are.equal(NOW, out.bagsAt)
			assert.are.equal(NOW - 3 * 86400, out.bankAt)
		end)

		it("has a line for the total", function()
			local lines = section(bagRun(), "Total").lines
			assert.are.same({ "Total for the rows shown: about 8g 16s 62c after the cut. A vendor would pay 9s 89c for "
				.. "them." }, lines)
		end)

		it("leaves out an item that starts a quest and a recipe that binds when picked up", function()
			data.professions[164].recipes[3321].plan.bind = 1
			table.insert(snap.bags.items, { id = 3609, count = 1 })
			table.insert(prices.items, 3, entry(3609, 9000, "min", { market = 9000 }))
			local card, out = bagRun()
			local text = helper.cardText(card)
			assert.is_nil(text:find("Fixture Quest Start Letter", 1, true))
			for _, item in ipairs(out.items) do
				assert.are_not.equal(910001, item.id)
				assert.are_not.equal(3609, item.id)
			end
			assert.are.equal(2, out.leftOut)
		end)

		it("keeps a recipe that does not bind", function()
			table.insert(snap.bags.items, { id = 3609, count = 1 })
			table.insert(prices.items, 3, entry(3609, 9000, "min", { market = 9000 }))
			local _, out = bagRun()
			assert.are.equal(3609, out.items[3].id)
		end)

		it("says what it left out and that it cannot see whether an item is soulbound", function()
			local lines = section(bagRun(), "Notes").lines
			assert.are.equal("This is a rule of thumb from TradeSkillMaster's numbers, not a forecast.", lines[1])
			assert.is_true(has(lines, "Left out: items that start a quest or bind when picked up (1), and items TSM has "
				.. "no price for (1)."))
			assert.is_true(has(lines, "I cannot see whether an item in your bags is soulbound: such an item cannot be "
				.. "listed, whatever this card says."))
			assert.is_true(has(lines, "After the cut is a rough figure: it takes off about 5% and leaves the deposit out. "
				.. "Neither is confirmed for this game."))
		end)

		it("says Vendor when a vendor pays more than a sale would leave, and counts what the vendor pays", function()
			data.items[2841].sell = 6000
			local card, out = bagRun()
			-- 8 Bronze Bar: a sale at 50s 00c would leave 47s 50c each, a vendor pays 60s 00c each
			assert.are.same({ "Bronze Bar", "8", "Vendor", "4g 80s 00c (vendor, no cut)", "4g 80s 00c",
				"-", "Sell to a vendor: it pays 4g 80s 00c for all 8. A sale at 50s 00c each would leave about "
					.. "3g 80s 00c." },
				section(card, "Worth selling").table.rows[1])
			assert.are.same({ 2841, "vendor", "Vendor", 48000, 48000 }, { out.items[1].id, out.items[1].rule,
				out.items[1]["do"], out.items[1].total, out.items[1].vendor })
			assert.is_nil(out.items[1].suggested)
			assert.is_nil(out.items[1].afterCut)
		end)

		it("shows the 20 rows that would bring most, and says how many more there are", function()
			snap.bags.items = {}
			prices.items = {}
			for i = 1, 25 do
				snap.bags.items[i] = { id = 800000 + i, count = 1 }
				prices.items[i] = entry(800000 + i, 1000 + i, "market", { market = 1000 + i })
			end
			snap.bank = nil
			local card, out = bagRun()
			local t = section(card, "Worth selling").table
			assert.are.equal(20, #t.rows)
			assert.are.equal("item 800025", t.rows[1][1])
			assert.are.equal("item 800006", t.rows[20][1])
			assert.are.equal(20, #out.items)
			assert.are.equal(5, out.more)
			assert.are.equal("Your bags, read 0s ago", card.subtitle)
			assert.is_true(has(section(card, "Notes").lines, "Shown are the 20 kinds of item that would bring most; 5 "
				.. "more have a price."))
			-- the total is of the rows shown
			local sum = 0
			for _, item in ipairs(out.items) do
				sum = sum + item.total
			end
			assert.are.equal(sum, out.total)
		end)

		it("names the sources: the file with its age, the bags and the bank, and carries the credit line", function()
			local card = bagRun()
			assert.are.same({ name = "Prices: TSM price file (eu, normal, Alliance)", age = 3 * 3600 },
				sourceNamed(card, "Prices: TSM price file (eu, normal, Alliance)"))
			assert.are.same({ name = "Your bags", age = 0 }, sourceNamed(card, "Your bags"))
			assert.are.same({ name = "Your bank", note = "As it was when last open", age = 3 * 86400 },
				sourceNamed(card, "Your bank"))
			assert.are.same({ name = CREDIT, note = "Price file: eu, normal, Alliance" }, sourceNamed(card, CREDIT))
		end)

		it("says so when the bank list was cut", function()
			snap.bank.truncated = true
			local card = bagRun()
			assert.is_true(has(card.warnings, "The bank held more kinds of item than I keep: some are missing here."))
		end)

		it("offers a scan of the rows and nothing that posts, cancels or changes a price", function()
			local card = bagRun()
			assert.are.equal(1, #card.actions)
			assert.are.equal("scan", card.actions[1].type)
			assert.are.same({ 2840, 2841, 2835, 2589 }, card.actions[1].data.items)
		end)

		it("says so when nothing carried has a price", function()
			prices.items = { entry(2, 5, "min", { market = 5 }) }
			local card, out = bagRun()
			assert.are.equal("price", card.kind)
			assert.is_truthy(helper.cardText(card):find("Nothing in your bags has a TradeSkillMaster price.", 1, true))
			assert.are.same({}, out.items)
		end)

		it("answers with a missing card when the bags are not known", function()
			snap.bags = nil
			local card = bagRun()
			assert.are.equal("missing", card.kind)
			assert.is_truthy(helper.cardText(card):find("I have not seen your bags yet.", 1, true))
		end)

		it("answers with the missing card when there is no TradeSkillMaster price at all", function()
			local card = bagRun({ data = data, snapshot = snap })
			assert.are.equal("missing", card.kind)
			assert.is_truthy(helper.cardText(card):find("Turn on Price files", 1, true))
		end)

		it("gives way to named items: with items the card is about them", function()
			local card = run({ scope = "bags", items = { "copper bar" } })
			assert.are.equal("Listing advice", card.title)
		end)

		it("checkpoints while it reads the quests and the bags", function()
			local calls = 0
			local c = helper.ctx(ns, { data = data, snapshot = snap, prices = prices, checkpoint = function()
				calls = calls + 1
			end })
			snap.bags.items = {}
			for i = 1, 600 do
				snap.bags.items[i] = { id = 800000 + i, count = 1 }
			end
			ns.Sell.advise(c, { scope = "bags" })
			assert.is_true(calls >= 2)
		end)
	end)

	describe("Tools.priceItems", function()
		it("gives what the bags and the bank hold for the bags scope, with TSM's detail", function()
			snap.bank = { at = NOW, items = { { id = 2589, count = 5 }, { id = 2840, count = 10 } } }
			local ids, detail = ns.Tools.priceItems(data, "sell_advice", { scope = "bags" }, snap)
			assert.are.same({ 2589, 2835, 2840, 2841 }, ids)
			assert.are.same(ids, detail)
			assert.are.same({}, (ns.Tools.priceItems(data, "sell_advice", { scope = "bags" })))
		end)

		it("takes the named items when both are given", function()
			local ids = ns.Tools.priceItems(data, "sell_advice", { scope = "bags", items = { "2841" } }, snap)
			assert.are.same({ 2841 }, ids)
		end)
	end)
end)
