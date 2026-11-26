local helper = require("tests.lua.helper")

-- sell_advice after the first review of the price files (contract 11.10, 11.1): a falling price never raises the
-- player's own, the bags card and its total, the usual price of an item that rarely sells, the vendor's figure
-- for all, and how old a price of a file may be. Every figure here is made up.
describe("sell_advice, first review of the price files", function()
	local ns, Sell, data, snap
	local NOW = helper.NOW
	local FILE_AT = NOW - 3 * 3600
	local DAY = 86400
	local FILE = "Prices: TSM price file (eu, normal, Alliance)"

	local function entry(id, unit, basis, tsm, at)
		tsm.from = "public"
		return { id = id, source = "tsm", unit = unit, at = at or FILE_AT, basis = basis, tsm = tsm }
	end

	local function book(items, region, public)
		return { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance",
			public = public or { region = "eu", realm = "normal", faction = "Alliance" }, items = items, region = region }
	end

	before_each(function()
		ns = helper.loadAddon()
		Sell = ns.Sell
		data = helper.dataMini()
		snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
	end)

	local function run(args, prices)
		local c = helper.ctx(ns, { data = data, snapshot = snap, prices = prices })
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

	local function own(items)
		snap.auctions = { at = NOW - 600, items = items }
	end

	describe("a falling price (Q1)", function()
		local function rule(yours)
			return Sell.rule({ yours = yours, low = 500, value = 1000, floor = 700, cap = 1500, trend = "falling" })
		end

		it("keeps an own listing that is under the floor already, and says to go no lower", function()
			assert.are.same({ price = 600, code = "hold",
				reason = "The price is falling and yours is under the floor already: keep it, and go no lower." }, rule(600))
			assert.are.equal("Keep", Sell.doText("hold", 600, true, 600))
		end)

		it("keeps an own listing that is at the floor", function()
			assert.are.same({ price = 700, code = "hold",
				reason = "The price is falling and yours is at the floor already: keep it, and go no lower." }, rule(700))
		end)

		it("goes down to the floor from above it, and posts at the floor what is not listed", function()
			local out = rule(900)
			assert.are.same({ 700, "follow" }, { out.price, out.code })
			assert.are.equal("Repost at 7s 00c", Sell.doText(out.code, out.price, true, 900))
			out = rule(nil)
			assert.are.same({ 700, "follow" }, { out.price, out.code })
			assert.are.equal("Post at 7s 00c", Sell.doText(out.code, out.price, false, nil))
		end)

		it("never names a price above the player's own when the reason says to go down", function()
			local checked = 0
			for _, value in ipairs({ 2, 30, 100, 1000 }) do
				for _, vendor in ipairs({ 0, 1, value, value * 3 }) do
					local floor, cap = Sell.limits(value, vendor)
					for low = 1, floor + 2 do
						for _, yours in ipairs({ 1, low, low + 1, low + 2, floor - 1, floor, floor + 1, cap, cap * 3 }) do
							if yours >= 1 then
								local out = Sell.rule({ yours = yours, low = low, value = value, floor = floor, cap = cap,
									trend = "falling" })
								checked = checked + 1
								if out.code == "follow" or out.reason:find("go down", 1, true) then
									assert.is_true(out.price <= yours, value .. "/" .. low .. "/" .. yours)
								end
								if out.code == "hold" then
									assert.are.equal(yours, out.price)
								end
							end
						end
					end
				end
			end
			assert.is_true(checked > 1000)
		end)

		it("shows Keep on the card, with the player's own price", function()
			own({ { id = 2840, count = 10, unit = 600 } })
			local card, out = run({}, book({ entry(2840, 500, "min", { market = 1000, recent = 800, historical = 1000 }) }))
			assert.are.same({ { "Copper Bar", "Keep", "6s 00c", "5s 00c (TSM file, 3h)", "10s 00c (market)", "6s 00c",
				"The price is falling and yours is under the floor already: keep it, and go no lower." } },
				section(card, "Advice").table.rows)
			assert.are.same({ "hold", "Keep", 600 }, { out.items[1].rule, out.items[1]["do"], out.items[1].suggested })
		end)
	end)

	describe("the bags card (Q2)", function()
		local function waitBook()
			return book({
				entry(2840, 50, "min", { market = 10000, historical = 10000, saleRate = 300 }),
				entry(2841, 4000, "min", { market = 4100, saleRate = 300 }),
			})
		end

		before_each(function()
			snap.bags.items = { { id = 2840, count = 200 }, { id = 2841, count = 8 } }
		end)

		it("puts a Wait row after the rows to post, and marks its value", function()
			local card = run({ scope = "bags" }, waitBook())
			local t = section(card, "Worth selling").table
			assert.are.same({ "Item", "Count", "Do", "For all, after the cut", "Vendor pays for all", "Sells", "Why" },
				t.columns)
			assert.are.same({
				{ "Bronze Bar", "8", "Post at 39s 99c", "about 3g 03s 92c", "4s 00c", "sells (30%)",
					"1c under the lowest listing." },
				{ "Copper Bar", "200", "Wait", "about 190g 00s 00c if it sells at the usual price", "20s 00c", "sells (30%)",
					"The cheap listings are far below the usual price and will sell first: wait, or post at the usual price." },
			}, t.rows)
		end)

		it("leaves a Wait row out of the total, and the total line says how many", function()
			local card, out = run({ scope = "bags" }, waitBook())
			assert.are.same({ "Total for the rows shown: about 3g 03s 92c after the cut. A vendor would pay 4s 00c for "
				.. "them. 1 item marked Wait is left out." }, section(card, "Total").lines)
			assert.are.equal(30392, out.total)
			assert.are.equal(400, out.vendorTotal)
			assert.are.equal(1, out.waiting)
			assert.are.same({ 2841, 2840 }, { out.items[1].id, out.items[2].id })
			assert.are.same({ "wait", "Wait", 1900000 }, { out.items[2].rule, out.items[2]["do"], out.items[2].total })
		end)

		it("says so when every row is to wait with", function()
			snap.bags.items = { { id = 2840, count = 200 } }
			local card, out = run({ scope = "bags" }, waitBook())
			assert.are.same({ "No total: the 1 item shown is marked Wait." }, section(card, "Total").lines)
			assert.are.equal(0, out.total)
			assert.are.equal(0, out.vendorTotal)
		end)

		it("has no note for a trend or for TSM's region figure, which it does not show", function()
			local card = run({ scope = "bags" }, book({
				entry(2840, 900, "min", { market = 1000, historical = 1300, recent = 800, saleRate = 300, soldPerDay = 5000 }),
			}))
			local lines = section(card, "Notes").lines
			for _, line in ipairs(lines) do
				assert.is_nil(line:find("Trend:", 1, true))
				assert.is_nil(line:find("region figure", 1, true))
			end
			assert.is_true(has(lines, "Sells is TSM's sale rate for the region: 40% and up sells well, 15% and up sells, "
				.. "5% and up sells slowly, less rarely sells."))
		end)

		describe("and the player's own auctions", function()
			local function rowFor(auction, items)
				own({ auction })
				snap.bags.items = { { id = 2840, count = 40 } }
				local card, out = run({ scope = "bags" }, book(items))
				return section(card, "Worth selling").table.rows[1], out.items[1], card
			end

			it("posts at the price of the player's own listing when that is the lowest, never under it", function()
				local row, item, card = rowFor({ id = 2840, count = 20, unit = 900 },
					{ entry(2840, 900, "min", { market = 1000 }) })
				assert.are.same({ "Copper Bar", "40", "Post at 9s 00c", "about 3g 42s 00c", "4s 00c", "-",
					"The lowest listing is your own: post at the same price." }, row)
				assert.are.same({ "own", 900, "Post at 9s 00c" }, { item.rule, item.suggested, item["do"] })
				assert.are.same({ name = "Your auctions", note = "Read at the auction house", age = 600 },
					sourceNamed(card, "Your auctions"))
			end)

			it("takes a listing of TSM's a copper under the player's own for the player's own", function()
				local row, item = rowFor({ id = 2840, count = 20, unit = 901 },
					{ entry(2840, 900, "min", { market = 1000 }) })
				assert.are.equal("Post at 9s 01c", row[3])
				assert.are.equal("The lowest listing is 1c under yours: usually your own, rounded. Post at your own price.",
					row[7])
				assert.are.equal("own", item.rule)
			end)

			it("goes under a cheaper listing of someone else", function()
				local row = rowFor({ id = 2840, count = 20, unit = 950 }, { entry(2840, 900, "min", { market = 1000 }) })
				assert.are.same({ "Post at 8s 99c", "1c under the lowest listing." }, { row[3], row[7] })
				-- a price the addon scanned itself is exact: a copper under the player's own is someone else's
				row = rowFor({ id = 2840, count = 20, unit = 901 }, {
					{ id = 2840, source = "scan", unit = 900, at = NOW - 300, qty = 3 },
					entry(2840, 900, "min", { market = 1000 }),
				})
				assert.are.same({ "Post at 8s 99c", "1c under the lowest listing." }, { row[3], row[7] })
			end)

			it("posts at the usual price when the player's own lowest listing is far under it", function()
				local row, item = rowFor({ id = 2840, count = 20, unit = 500 },
					{ entry(2840, 500, "min", { market = 1000 }) })
				assert.are.same({ "Post at 10s 00c", "The lowest listing is your own, well under the usual price: post at "
					.. "the usual price." }, { row[3], row[7] })
				assert.are.equal("value", item.rule)
			end)

			it("names no source for the auctions when none of the items carried is listed", function()
				local _, _, card = rowFor({ id = 2835, count = 20, unit = 900 },
					{ entry(2840, 900, "min", { market = 1000 }) })
				assert.is_nil(sourceNamed(card, "Your auctions"))
			end)
		end)
	end)

	describe("an item that rarely sells (Q3)", function()
		local function rare(rate)
			return book({ entry(2840, 9000, "min", { market = 10000, recent = 10000, historical = 10000, regionSale = 1000,
				saleRate = rate }) })
		end

		it("keeps the realm's market value as the usual price", function()
			local v = Sell.values(rare(40), 2840, NOW)
			assert.are.same({ 10000, "market", 1000, 40 }, { v.value, v.valueBasis, v.regionSale, v.saleRate })
		end)

		it("goes by the realm's prices on the card, and names the region's sale price in a note", function()
			own({ { id = 2840, count = 1, unit = 9500 } })
			local card, out = run({}, rare(40))
			assert.are.same({ { "Copper Bar", "Repost at 89s 99c", "95s 00c", "90s 00c (TSM file, 3h)",
				"1g 00s 00c (market)", "89s 99c",
				"1c under the lowest listing. It rarely sells: a listing may run out unsold." } },
				section(card, "Advice").table.rows)
			assert.are.equal("rarely sells (4%)", section(card, "How it sells").table.rows[1][2])
			assert.is_true(has(section(card, "Notes").lines, "Copper Bar rarely sells: in the region it sold for about "
				.. "10s 00c. 89s 99c is more than 50% above that."))
			assert.are.same({ 10000, "market", 8999 }, { out.items[1].value, out.items[1].valueBasis,
				out.items[1].suggested })
		end)

		it("says only what it sold for when the suggestion is not far above that", function()
			own({ { id = 2840, count = 1, unit = 9500 } })
			local card = run({}, book({ entry(2840, 9000, "min", { market = 10000, regionSale = 8000, saleRate = 40 }) }))
			assert.is_true(has(section(card, "Notes").lines,
				"Copper Bar rarely sells: in the region it sold for about 80s 00c."))
		end)

		it("keeps the plain line for an item that does not rarely sell", function()
			own({ { id = 2840, count = 1, unit = 9500 } })
			local card = run({}, rare(50))
			assert.are.equal("sells slowly (5%)", section(card, "How it sells").table.rows[1][2])
			assert.is_true(has(section(card, "Notes").lines,
				"Copper Bar: 89s 99c is more than 50% above what it sells for in the region (10s 00c)."))
		end)

		it("has the note on the bags card too", function()
			snap.bags.items = { { id = 2840, count = 3 } }
			local card = run({ scope = "bags" }, rare(40))
			assert.is_true(has(section(card, "Notes").lines, "Copper Bar rarely sells: in the region it sold for about "
				.. "10s 00c. 89s 99c is more than 50% above that."))
		end)

		it("rounds the percentage down, so the number never contradicts the word", function()
			assert.are.equal("rarely sells (4%)", Sell.rateText(49))
			assert.are.equal("sells slowly (5%)", Sell.rateText(50))
			assert.are.equal("sells slowly (14%)", Sell.rateText(149))
			assert.are.equal("sells (15%)", Sell.rateText(150))
			assert.are.equal("sells (39%)", Sell.rateText(399))
			assert.are.equal("sells well (40%)", Sell.rateText(400))
			assert.are.equal("sells well (99%)", Sell.rateText(999))
			assert.are.equal("sells well (100%)", Sell.rateText(1000))
			assert.are.equal("rarely sells (under 1%)", Sell.rateText(9))
			assert.are.equal("rarely sells (1%)", Sell.rateText(10))
			assert.are.equal("rarely sells (0%)", Sell.rateText(0))
		end)
	end)

	describe("the vendor on the bags card (Q4)", function()
		it("gives the vendor's figure for all of them in the column and in the reason, and says so", function()
			snap.bags.items = { { id = 2840, count = 40 } } -- a vendor pays 10c for a Copper Bar
			local card, out = run({ scope = "bags" }, book({ entry(2840, 5, "market", { market = 5 }) }))
			local t = section(card, "Worth selling").table
			assert.are.same({ "For all, after the cut", "Vendor pays for all" }, { t.columns[4], t.columns[5] })
			assert.are.same({ { "Copper Bar", "40", "Vendor", "4s 00c (vendor, no cut)", "4s 00c", "-",
				"Sell to a vendor: it pays 4s 00c for all 40. A sale at 5c each would leave about 1s 60c." } }, t.rows)
			assert.are.same({ "vendor", "Vendor", 400, 400 }, { out.items[1].rule, out.items[1]["do"], out.items[1].total,
				out.items[1].vendor })
		end)

		it("needs no 'for all' for a single item", function()
			snap.bags.items = { { id = 2840, count = 1 } }
			local card = run({ scope = "bags" }, book({ entry(2840, 5, "market", { market = 5, saleRate = 10 }) }))
			assert.are.equal("Sell to a vendor: it pays 10c. A sale at 5c would leave about 4c. It rarely sells: a listing "
				.. "may run out unsold.", section(card, "Worth selling").table.rows[1][7])
		end)

		it("is Vendor on the auctions card too, with the figure for one item", function()
			own({ { id = 2840, count = 40, unit = 5 } })
			local card = run({}, book({ entry(2840, 5, "market", { market = 5 }) }))
			local row = section(card, "Advice").table.rows[1]
			assert.are.same({ "Vendor", "10c (vendor)", "Sell to a vendor: a sale at 5c would leave about 4c." },
				{ row[2], row[6], row[7] })
		end)
	end)

	describe("the age of a price from a file (Q6)", function()
		local OLD_FILE = "The prices of TradeSkillMaster's price file are 9d old: start the helper to update them."

		before_each(function()
			own({ { id = 2840, count = 1, unit = 950 } })
		end)

		it("keeps the limit in the one table", function()
			assert.are.equal(86400, Sell.LIMITS.lowFresh)
			assert.are.equal(86400, ns.Prices.FILE_FRESH)
		end)

		it("does not go under a lowest listing older than 24 hours: the usual price, and why", function()
			local card, out = run({}, book({ entry(2840, 900, "min", { market = 1000 }, NOW - 9 * DAY) }))
			assert.are.same({ { "Copper Bar", "Repost at 10s 00c", "9s 50c", "9s 00c (TSM file, 9d)", "10s 00c (market)",
				"10s 00c", "The lowest listing known is 9d old, too old to go under: post at the usual price." } },
				section(card, "Advice").table.rows)
			assert.are.same({ "stale", 1000 }, { out.items[1].rule, out.items[1].suggested })
		end)

		it("warns with the age and says to start the helper, beside the warning for seven days", function()
			local card = run({}, book({ entry(2840, 900, "min", { market = 1000 }, NOW - 9 * DAY) }))
			assert.are.same({ "1 price is more than 7 days old.", OLD_FILE }, card.warnings)
			assert.are.equal(9 * DAY, sourceNamed(card, FILE).age)
		end)

		it("draws the line at 24 hours", function()
			local card, out = run({}, book({ entry(2840, 900, "min", { market = 1000 }, NOW - DAY) }))
			assert.are.same({ "undercut", 899 }, { out.items[1].rule, out.items[1].suggested })
			assert.are.same({}, card.warnings)
			card, out = run({}, book({ entry(2840, 900, "min", { market = 1000 }, NOW - DAY - 1) }))
			assert.are.same({ "stale", 1000 }, { out.items[1].rule, out.items[1].suggested })
			assert.are.same({ "The prices of TradeSkillMaster's price file are 1d old: start the helper to update them." },
				card.warnings)
		end)

		it("takes a file dated ahead of the clock for a new one", function()
			local card, out = run({}, book({ entry(2840, 900, "min", { market = 1000 }, NOW + 80000) }))
			assert.are.same({ "undercut", 899 }, { out.items[1].rule, out.items[1].suggested })
			assert.are.equal("9s 00c (TSM file, 0s)", section(card, "Advice").table.rows[1][4])
			assert.are.same({}, card.warnings)
		end)

		it("holds for every source: a scan of two days ago is not undercut either", function()
			local _, out = run({}, { v = 1, at = NOW, items = {
				{ id = 2840, source = "scan", unit = 900, at = NOW - 2 * DAY, qty = 3 },
				{ id = 2840, source = "tsm", unit = 1000, at = NOW - 60, basis = "market", tsm = { market = 1000 } },
			} })
			assert.are.same({ "stale", 1000, "The lowest listing known is 2d old, too old to go under: post at the usual "
				.. "price." }, { out.items[1].rule, out.items[1].suggested, out.items[1].why })
		end)

		it("still keeps the player's own listing when that is the lowest", function()
			own({ { id = 2840, count = 1, unit = 900 } })
			local _, out = run({}, book({ entry(2840, 900, "min", { market = 1000 }, NOW - 9 * DAY) }))
			assert.are.same({ "keep", 900 }, { out.items[1].rule, out.items[1].suggested })
		end)

		it("matches an old lowest listing that stands in for the usual price, and does not go under it", function()
			local _, out = run({}, book({ entry(2840, 900, "min", {}, NOW - 2 * DAY) }))
			assert.are.same({ "stale", 900, "The lowest listing known is 2d old and no usual price is known: post at that "
				.. "price, not under it." }, { out.items[1].rule, out.items[1].suggested, out.items[1].why })
		end)

		it("as a rule: the code is stale, with a word of its own in the Do column", function()
			local out = Sell.rule({ low = 900, lowAge = DAY + 1, value = 1000, floor = 700, cap = 1500 })
			assert.are.same({ price = 1000, code = "stale",
				reason = "The lowest listing known is 1d old, too old to go under: post at the usual price." }, out)
			assert.are.equal("Post at 10s 00c", Sell.doText(out.code, out.price, false, nil))
			-- under the floor or above the cap alike: an old listing says nothing about today
			assert.are.equal("stale", Sell.rule({ low = 100, lowAge = 2 * DAY, value = 1000, floor = 700, cap = 1500 }).code)
			assert.are.equal("stale", Sell.rule({ low = 9000, lowAge = 2 * DAY, value = 1000, floor = 700, cap = 1500 }).code)
			assert.are.equal("undercut", Sell.rule({ low = 900, lowAge = DAY, value = 1000, floor = 700, cap = 1500 }).code)
		end)

		it("warns on a price_check card as well", function()
			local c = helper.ctx(ns, { data = data, snapshot = snap,
				prices = book({ entry(2840, 900, "min", {}, NOW - 9 * DAY) }) })
			local card = ns.Registry.run(c, "price_check", ns.Json.object({ items = ns.Json.array({ "copper bar" }) }))
			assert.is_true(has(card.warnings, OLD_FILE))
		end)

		it("does not warn for a file a card did not use", function()
			local c = helper.ctx(ns, { data = data, snapshot = snap,
				prices = book({ entry(2840, 900, "min", {}, NOW - 9 * DAY) }) })
			local card = ns.Registry.run(c, "price_check", ns.Json.object({ items = ns.Json.array({ "bronze bar" }) }))
			assert.is_false(has(card.warnings, OLD_FILE))
		end)

		describe("the region file", function()
			local REGION = "Prices: TSM region file"
			local OLD_REGION = "The region figures of TradeSkillMaster's price file are 5d old: start the helper to "
				.. "update them."

			it("has its own line in the sources, with its age, when one of its figures is used", function()
				local card = run({}, { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance", items = {
					{ id = 2840, source = "tsm", unit = 900, at = NOW - 60, basis = "min", tsm = { market = 1000 } },
				}, region = { { id = 2840, at = NOW - 5 * DAY, saleRate = 300, regionSale = 800 } } })
				assert.are.same({ name = "Prices: tsm", note = "TSM's last update" }, sourceNamed(card, "Prices: tsm"))
				assert.are.same({ name = REGION, age = 5 * DAY }, sourceNamed(card, REGION))
				assert.are.same({ OLD_REGION }, card.warnings)
				assert.is_truthy(sourceNamed(card, ns.Prices.CREDIT))
			end)

			it("is not named when the TSM addon's own entry has every figure", function()
				local card = run({}, { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance", items = {
					{ id = 2840, source = "tsm", unit = 900, at = NOW - 60, basis = "min", tsm = { market = 1000 } },
				} })
				assert.is_nil(sourceNamed(card, REGION))
				assert.are.same({}, card.warnings)
			end)

			it("is named beside the realm file when an entry of the realm file carries its figures", function()
				local card = run({}, book({ entry(2840, 900, "min", { market = 1000, saleRate = 300 }) }, nil,
					{ region = "eu", realm = "normal", faction = "Alliance", regionAt = NOW - 5 * DAY }))
				assert.are.equal(3 * 3600, sourceNamed(card, FILE).age)
				assert.are.same({ name = "Prices: TSM region file (eu)", age = 5 * DAY },
					sourceNamed(card, "Prices: TSM region file (eu)"))
				assert.are.same({ OLD_REGION }, card.warnings)
			end)

			it("is not named for an entry of the realm file without a region figure", function()
				local card = run({}, book({ entry(2840, 900, "min", { market = 1000 }) }, nil,
					{ region = "eu", realm = "normal", faction = "Alliance", regionAt = NOW - 5 * DAY }))
				assert.is_nil(sourceNamed(card, "Prices: TSM region file (eu)"))
				assert.are.same({}, card.warnings)
			end)

			it("has a date in the book that the schema takes only as a date", function()
				local function withDate(at)
					return book({ entry(2840, 900, "min", { market = 1000, saleRate = 300 }) }, nil,
						{ region = "eu", realm = "normal", faction = "Alliance", regionAt = at })
				end
				assert.is_true(ns.Schema.validate("prices", withDate(NOW - 5 * DAY)))
				assert.is_true(ns.Schema.validate("prices", withDate(nil)))
				for _, bad in ipairs({ "yesterday", -1, 1.5, true }) do
					assert.is_false((ns.Schema.validate("prices", withDate(bad))), tostring(bad))
				end
			end)

			it("is the source of an item only the region file knows", function()
				own({})
				local card = run({ items = ns.Json.array({ "copper bar" }) }, { v = 1, at = NOW, items = {},
					region = { { id = 2840, at = NOW - 3600, regionMarket = 1000, saleRate = 300 } } })
				assert.are.same({ name = REGION, age = 3600 }, sourceNamed(card, REGION))
				assert.is_nil(sourceNamed(card, "Prices: TSM price file"))
			end)
		end)
	end)

	describe("what the mutation pass asked for (Q7)", function()
		it("shows the oldest age of a source's prices, not the youngest", function()
			own({ { id = 2835, count = 1, unit = 60 }, { id = 2840, count = 1, unit = 950 },
				{ id = 2841, count = 1, unit = 6000 } })
			local card = run({}, { v = 1, at = NOW, items = {
				{ id = 2835, source = "scan", unit = 45, at = NOW - 100, qty = 3 },
				{ id = 2835, source = "tsm", unit = 50, at = NOW, basis = "market", tsm = { market = 50 } },
				{ id = 2840, source = "scan", unit = 900, at = NOW - 5000, qty = 3 },
				{ id = 2840, source = "tsm", unit = 1000, at = NOW, basis = "market", tsm = { market = 1000 } },
				{ id = 2841, source = "scan", unit = 5000, at = NOW - 2000, qty = 3 },
				{ id = 2841, source = "tsm", unit = 5100, at = NOW, basis = "market", tsm = { market = 5100 } },
			} })
			assert.are.same({ name = "Prices: scan", age = 5000 }, sourceNamed(card, "Prices: scan"))
		end)

		it("looks at the long trend when the last days are not known", function()
			own({ { id = 2840, count = 1, unit = 950 } })
			-- no recent price: 14 days against 60 is all there is, and it is falling
			local card, out = run({}, book({ entry(2840, 500, "min", { market = 800, historical = 1000 }) }))
			assert.are.same({ "follow", 560 }, { out.items[1].rule, out.items[1].suggested })
			assert.are.equal("The price is falling: go down with it to the floor, 5s 60c, and no lower.",
				section(card, "Advice").table.rows[1][7])
			-- the last days win when they are known: steady there, so wait
			_, out = run({}, book({ entry(2840, 500, "min", { market = 800, recent = 800, historical = 1000 }) }))
			assert.are.equal("wait", out.items[1].rule)
		end)

		it("leaves a quest item out of the bags card", function()
			data.professions[164].recipes[3321].plan.bind = 4 -- ItemSparse.Bonding 4: a quest item
			table.insert(snap.bags.items, { id = 3609, count = 1 })
			local prices = book({ entry(2840, 900, "min", { market = 1000 }), entry(3609, 9000, "min", { market = 9000 }) })
			local card, out = run({ scope = "bags" }, prices)
			for _, item in ipairs(out.items) do
				assert.are_not.equal(3609, item.id)
			end
			assert.are.equal(1, out.leftOut)
			assert.is_true(has(section(card, "Notes").lines, "Left out: items that start a quest or bind when picked up "
				.. "(1), and items TSM has no price for (2)."))
		end)
	end)
end)
