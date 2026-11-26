local helper = require("tests.lua.helper")

-- craft_profit (contract 11.11): what a recipe the character knows costs to make against what its item sells
-- for. On data-mini, with the synthetic snapshot (Blacksmithing, six known recipes). Every figure here is made up.
describe("craft_profit", function()
	local ns, data, snap, prices
	local NOW = helper.NOW
	local FILE_AT = NOW - 3 * 3600
	local CREDIT = "Pricing data from TradeSkillMaster (tradeskillmaster.com)"

	-- An entry of a price file: the lowest listing, and the usual price the same unless `tsm` says otherwise.
	local function entry(id, unit, tsm)
		tsm = tsm or {}
		tsm.from = "public"
		tsm.market = tsm.market or unit
		return { id = id, source = "tsm", unit = unit, at = FILE_AT, basis = "min", tsm = tsm }
	end

	local function before_each_world()
		ns = helper.loadAddon()
		data = helper.dataMini()
		snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
		prices = { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance",
			public = { region = "eu", realm = "normal", faction = "Alliance" }, items = {
			entry(2835, 10), -- Rough Stone
			entry(2840, 100), -- Copper Bar
			-- Copper Chain Belt: 6 bars in, sells well, rising
			entry(2851, 1000, { historical = 800, saleRate = 450 }),
			-- Copper Chain Pants: 4 bars in, sells for less than they cost
			entry(2852, 300, { saleRate = 300 }),
			-- Runed Copper Belt: 10 bars in, the best profit, and it rarely sells
			entry(2857, 2000, { regionSale = 1800, saleRate = 20 }),
			-- Rough Sharpening Stone: 1 stone in
			entry(2862, 40, { saleRate = 100 }),
			-- Rough Grinding Stone: 2 stones in, sells for less
			entry(3470, 15, { saleRate = 200 }),
			-- Copper Bracers (2853): no price at all
		} }
	end

	before_each(before_each_world)

	local function run(args, overrides)
		local fields = { data = data, snapshot = snap, prices = prices }
		for k, v in pairs(overrides or {}) do
			fields[k] = v
		end
		local c = helper.ctx(ns, fields)
		c.snapshot, c.prices = c.snapshot or nil, c.prices or nil -- `false` in the overrides: none
		local card, out = ns.Registry.run(c, "craft_profit", ns.Json.object(args or {}))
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

	-- Adds a recipe to the ones the character knows.
	local function learn(spell, skillLine)
		for _, cap in ipairs(snap.recipes.bySkillLine) do
			if cap.skillLine == (skillLine or 164) then
				cap.known[#cap.known + 1] = { spell = spell }
			end
		end
	end

	-- A made-up recipe of Blacksmithing that the character knows: `reagents` in, `qty` of `item` out.
	local function recipe(spell, item, reagents, qty)
		data.professions[164].recipes[spell] = { n = "Fixture " .. spell, y = 1, g = 2, k = 1, r = reagents,
			o = { item, qty or 1 } }
		data.items[item] = data.items[item] or { n = "Fixture item " .. item, sell = 1, buy = 4, vs = 1, q = 1 }
		learn(spell)
	end

	local function price(id, unit, tsm)
		prices.items[#prices.items + 1] = entry(id, unit, tsm)
	end

	local function row(out, spell)
		for _, r in ipairs(out.rows) do
			if r.spell == spell then
				return r
			end
		end
	end

	-- The rows of the card's tables, in order: sells now, not now, uncertain.
	local function tableRows(card)
		local out = {}
		for _, heading in ipairs({ "Sells now", "Not now", "Uncertain" }) do
			local sec = section(card, heading)
			for _, cells in ipairs(sec and sec.table.rows or {}) do
				out[#out + 1] = cells
			end
		end
		return out
	end

	describe("the card", function()
		it("ranks the recipes the character knows by profit a craft, the ones that rarely sell last", function()
			local card = run()
			assert.are.equal("price", card.kind)
			assert.are.equal("Craft to sell", card.title)
			local t = section(card, "Sells now").table
			assert.are.same({ "Recipe", "Makes", "Cost", "Sells for", "Profit", "Sells" }, t.columns)
			assert.are.same({
				{ "Copper Chain Belt", "Copper Chain Belt", "6s 00c", "9s 99c", "about 3s 49c (36%)",
					"sells well (45%), price rising" },
				{ "Rough Sharpening Stone", "Rough Sharpening Stone", "10c", "39c", "about 27c (72%)", "sells slowly (10%)" },
			}, t.rows)
			-- the item each row makes (5.1)
			assert.are.same({ 2851, 2862 }, t.items)
			-- the best profit of the three, and it rarely sells: not on top
			t = section(card, "Uncertain").table
			assert.are.same({ "Recipe", "Makes", "Cost", "Sells for", "Profit", "Sells" }, t.columns)
			assert.are.same({
				{ "Runed Copper Belt", "Runed Copper Belt", "10s 00c", "19s 99c", "about 8s 99c (47%)", "rarely sells (2%)" },
			}, t.rows)
			assert.is_nil(section(card, "Not now"))
			assert.is_nil(section(card, "Craft to sell"))
			assert.are.same({ "Sells now", "Uncertain", "Notes" },
				{ card.sections[1].heading, card.sections[2].heading, card.sections[3].heading })
		end)

		it("counts the recipes that lose money and does not list them", function()
			local card, out = run()
			local notes = section(card, "Notes").lines
			assert.is_true(has(notes, "2 known recipes cost at least as much to make as they bring."))
			assert.are.equal(2, out.losing)
			assert.is_nil(helper.cardText(card):find("Copper Chain Pants", 1, true))
			-- one of them: the sentence in the singular
			prices.items[4].unit, prices.items[4].tsm.market = 3000, 3000
			notes = section(run(), "Notes").lines
			assert.is_true(has(notes, "1 known recipe costs at least as much to make as it brings."))
		end)

		it("does not list a recipe that brings exactly what it costs", function()
			-- 4 bars at 1s: 4s. Posted at 4s 22c it leaves 4s 00c after the cut.
			prices.items[4].unit, prices.items[4].tsm.market = 423, 423
			local card, out = run()
			assert.is_nil(helper.cardText(card):find("Copper Chain Pants", 1, true))
			assert.are.equal(2, out.losing)
		end)

		it("counts a recipe with a reagent or an item without a price, and does not rank it", function()
			learn(3321) -- Copper Chain Vest needs Malachite, which has no price here
			local card, out = run()
			local notes = section(card, "Notes").lines
			assert.is_true(has(notes, "Not compared: recipes with a reagent I have no price for (1), and recipes whose item "
				.. "TradeSkillMaster has no price for (1)."))
			assert.are.same({ reagent = 1, item = 1 }, out.noPrice)
			assert.are.equal(3, #tableRows(card))
			assert.is_nil(helper.cardText(card):find("Copper Bracers", 1, true))
			assert.is_nil(helper.cardText(card):find("Copper Chain Vest", 1, true))
		end)

		it("leaves out a recipe that makes no item, or an item the data says cannot be sold", function()
			data.professions[164].recipes[2661].o = nil -- an enchantment has no item
			data.professions[164].recipes[2662].o = { 910001, 1 } -- an item that starts a quest
			local card, out = run()
			assert.is_true(has(section(card, "Notes").lines,
				"Left out: recipes that make nothing I know can be sold (2)."))
			assert.are.equal(2, out.leftOut)
			assert.are.equal(1, out.losing)
			assert.are.equal(2, #tableRows(card))
		end)

		it("says none of these lines when there is nothing to count", function()
			snap.recipes.bySkillLine[1].known = { { spell = 2661 } }
			local card, out = run()
			local text = helper.cardText(card)
			assert.is_nil(text:find("cost at least", 1, true))
			assert.is_nil(text:find("Not compared", 1, true))
			assert.is_nil(text:find("Left out", 1, true))
			assert.are.equal(0, out.losing)
			assert.are.same({ reagent = 0, item = 0 }, out.noPrice)
			assert.are.equal(0, out.leftOut)
		end)

		it("shows 15 rows at most, fewer when asked, and says how many more would make a profit", function()
			local card, out = run({ limit = 2 })
			local t = section(card, "Sells now").table
			assert.are.equal(2, #t.rows)
			assert.are.equal(2, #tableRows(card))
			assert.are.equal("Rough Sharpening Stone", t.rows[2][1])
			assert.is_true(has(section(card, "Notes").lines, "The card shows 2 of the 3 recipes that would make a profit."))
			assert.are.equal(3, out.profitable)
			assert.are.equal(2, #out.rows)
			assert.is_nil(helper.cardText(run()):find("The card shows", 1, true))
			assert.are.equal(15, ns.Craft.LIMITS.rows)
			assert.is_true(ns.Registry.validateArgs("craft_profit", ns.Json.object({ limit = 15 })))
			assert.is_false(ns.Registry.validateArgs("craft_profit", ns.Json.object({ limit = 16 })))
			assert.is_false(ns.Registry.validateArgs("craft_profit", ns.Json.object({ limit = 0 })))
		end)

		it("keeps the rows between 1 and 15 also when it is called past the registry", function()
			for i = 1, 17 do
				recipe(990100 + i, 900300 + i, { { 2835, 1 } })
				price(900300 + i, 1000 + i)
			end
			local function rows(limit)
				local c = helper.ctx(ns, { data = data, snapshot = snap, prices = prices })
				local _, out = ns.Craft.profit(c, { limit = limit })
				return #out.rows
			end
			assert.are.equal(15, rows(16))
			assert.are.equal(15, rows(1000))
			assert.are.equal(1, rows(0))
			assert.are.equal(1, rows(-3))
			assert.are.equal(15, rows(2.5))
			assert.are.equal(15, rows("two"))
			assert.are.equal(7, rows(7))
		end)

		it("says what the comparison is, what it leaves out and what is not confirmed", function()
			local notes = section(run(), "Notes").lines
			assert.are.equal("A comparison at today's prices, not a forecast.", notes[1])
			assert.is_true(has(notes, "Cost is one craft: each reagent at the cheaper of the vendor's and the auction "
				.. "price, or at what it costs to make with a recipe you know when that is cheaper."))
			assert.is_true(has(notes, "Reagents you already carry count at their price too: using them costs what "
				.. "selling them would bring."))
			assert.is_true(has(notes, "Sells for is the price the listing advice would post one item at. Profit takes "
				.. "off about 5% for the auction house and counts no deposit. Neither is confirmed for this game."))
			assert.is_true(has(notes, "Cooldowns are not known, and neither is how many the market takes."))
			assert.is_true(has(notes, "Recipes whose item rarely sells (a sale rate under 5%) are under Uncertain, "
				.. "whatever their profit."))
			assert.is_true(has(notes, "I cannot see whether a crafted item binds to you: such an item cannot be sold, "
				.. "whatever this card says."))
		end)

		it("leaves the line about rare sellers out when no such row is shown", function()
			prices.items[5].tsm.saleRate = 300
			assert.is_nil(helper.cardText(run()):find("rarely sells", 1, true))
		end)

		it("says so when nothing would make a profit", function()
			for _, e in ipairs(prices.items) do
				if e.id ~= 2835 and e.id ~= 2840 then
					e.unit, e.tsm.market, e.tsm.regionSale = 5, 5, nil
				end
			end
			local card, out = run()
			assert.are.same({}, tableRows(card))
			assert.are.same({ "No recipe you know sells for more than it costs to make at these prices." },
				card.sections[1].lines)
			assert.are.equal(0, #out.rows)
			assert.are.equal(5, out.losing)
		end)
	end)

	describe("the three groups", function()
		local NOW_LINE = " with a price on your realm now: at the lowest listing or just under it, or at the realm's "
			.. "market value when nothing is listed."
		local NOT_NOW_LINE = " to wait with: cheaper listings are up, or the price is falling. The profit is at the "
			.. "price shown, not at today's listings."
		local UNCERTAIN_LINE = " whose price is a guess: the region's or an old one, a cap because the only listing is "
			.. "far above the usual price, or an item that rarely sells."

		-- Only made-up recipes, each from one Ore at 6s.
		local function bare()
			snap.recipes.bySkillLine[1].known = {}
			prices.items = { entry(900001, 600) }
			data.items[900001] = { n = "Fixture ore", sell = 1, buy = 4, vs = 1, q = 1 }
		end

		local function widget(spell, item)
			recipe(spell, item, { { 900001, 1 } })
		end

		it("does not put on top a recipe whose item the listing advice says to wait with", function()
			bare()
			-- the lowest listing is 4s, far under the usual 10s: at 10s the item does not sell today
			widget(990001, 900100)
			price(900100, 400, { market = 1000, saleRate = 300 })
			-- listed at 9s, where the market is
			widget(990002, 900151)
			price(900151, 900, { saleRate = 300 })
			local card, out = run()
			assert.are.equal("wait", ns.Sell.item(helper.ctx(ns, { data = data, snapshot = snap, prices = prices }),
				900100, nil).rule)
			assert.are.same({ "1 recipe" .. NOW_LINE }, section(card, "Sells now").lines)
			assert.are.same({
				{ "Fixture 990002", "Fixture item 900151", "6s 00c", "8s 99c", "about 2s 54c (29%)", "sells (30%)" },
			}, section(card, "Sells now").table.rows)
			assert.are.same({ "1 recipe" .. NOT_NOW_LINE }, section(card, "Not now").lines)
			assert.are.same({
				{ "Fixture 990001", "Fixture item 900100", "6s 00c", "10s 00c, wait", "about 3s 50c (36%)", "sells (30%)" },
			}, section(card, "Not now").table.rows)
			assert.is_nil(section(card, "Uncertain"))
			assert.are.same({ "Sells now", "Not now", "Notes" },
				{ card.sections[1].heading, card.sections[2].heading, card.sections[3].heading })
			-- the data says the same, in the order of the card
			assert.are.same({ 990002, 990001 }, { out.rows[1].spell, out.rows[2].spell })
			assert.are.same({ "now", "undercut", "market", 900, "tsm", 3 * 3600 }, { out.rows[1].group, out.rows[1].rule,
				out.rows[1].valueBasis, out.rows[1].low, out.rows[1].lowSource, out.rows[1].lowAge })
			assert.are.same({ "notNow", "wait", "market", 400, "tsm", 3 * 3600 }, { out.rows[2].group, out.rows[2].rule,
				out.rows[2].valueBasis, out.rows[2].low, out.rows[2].lowSource, out.rows[2].lowAge })
			assert.are.same({ now = 1, notNow = 1, uncertain = 0 }, out.groups)
			assert.are.equal(2, out.profitable)
		end)

		it("does not put on top a recipe whose item is falling in price", function()
			bare()
			widget(990001, 900100)
			price(900100, 300, { market = 1000, recent = 800, saleRate = 300 })
			local card, out = run()
			assert.is_nil(section(card, "Sells now"))
			assert.are.same({
				{ "Fixture 990001", "Fixture item 900100", "6s 00c", "7s 00c, falling", "about 65c (9%)",
					"sells (30%), price falling" },
			}, section(card, "Not now").table.rows)
			assert.are.same({ "notNow", "follow", 700 }, { out.rows[1].group, out.rows[1].rule, out.rows[1].suggested })
		end)

		it("calls a price that is only the region's uncertain, and marks it as the listing advice does", function()
			bare()
			widget(990001, 900100)
			prices.region = { { id = 900100, at = NOW - 20 * 86400, regionMarket = 5000, regionSale = 4000,
				saleRate = 400 } }
			local card, out = run()
			assert.is_nil(section(card, "Sells now"))
			assert.is_nil(section(card, "Not now"))
			assert.are.same({ "1 recipe" .. UNCERTAIN_LINE }, section(card, "Uncertain").lines)
			assert.are.same({
				{ "Fixture 990001", "Fixture item 900100", "6s 00c", "50s 00c (region)", "about 41s 50c (87%)",
					"sells well (40%)" },
			}, section(card, "Uncertain").table.rows)
			assert.are.same({ "uncertain", "value", "regionMarket" }, { out.rows[1].group, out.rows[1].rule,
				out.rows[1].valueBasis })
			assert.is_nil(out.rows[1].low)
			assert.is_nil(out.rows[1].lowSource)
			assert.are.same({ now = 0, notNow = 0, uncertain = 1 }, out.groups)
		end)

		it("calls a price that is only an old value uncertain", function()
			bare()
			widget(990001, 900100)
			prices.items[#prices.items + 1] = { id = 900100, source = "tsm", unit = 3000, at = NOW - 25 * 86400,
				basis = "historical", tsm = { from = "public", historical = 3000 } }
			local card, out = run()
			assert.are.same({
				{ "Fixture 990001", "Fixture item 900100", "6s 00c", "30s 00c (historical)", "about 22s 50c (78%)", "-" },
			}, section(card, "Uncertain").table.rows)
			assert.are.same({ "uncertain", "value", "historical" }, { out.rows[1].group, out.rows[1].rule,
				out.rows[1].valueBasis })
			assert.is_nil(section(card, "Sells now"))
		end)

		it("calls a price uncertain when the only listing is far above the usual price", function()
			bare()
			widget(990001, 900100)
			price(900100, 5000, { market = 500, saleRate = 300 })
			local card, out = run()
			assert.are.same({
				{ "Fixture 990001", "Fixture item 900100", "6s 00c", "7s 50c (capped)", "about 1s 12c (15%)", "sells (30%)" },
			}, section(card, "Uncertain").table.rows)
			assert.are.same({ "uncertain", "cap", "market", 5000 }, { out.rows[1].group, out.rows[1].rule,
				out.rows[1].valueBasis, out.rows[1].low })
			assert.is_nil(section(card, "Sells now"))
		end)

		it("takes a listing on the realm for a realm price, whatever the usual price is from", function()
			bare()
			widget(990001, 900100)
			prices.region = { { id = 900100, at = NOW - 20 * 86400, regionMarket = 1000, saleRate = 400 } }
			prices.items[#prices.items + 1] = { id = 900100, source = "scan", unit = 900, at = NOW - 60 }
			local card, out = run()
			assert.are.same({
				{ "Fixture 990001", "Fixture item 900100", "6s 00c", "8s 99c", "about 2s 54c (29%)", "sells well (40%)" },
			}, section(card, "Sells now").table.rows)
			assert.are.same({ "now", "undercut", "regionMarket", 900, "scan", 60 }, { out.rows[1].group, out.rows[1].rule,
				out.rows[1].valueBasis, out.rows[1].low, out.rows[1].lowSource, out.rows[1].lowAge })
			-- a listing far under the region's price: the advice is to wait for a price that is itself a guess
			prices.items[#prices.items].unit = 400
			card, out = run()
			assert.is_nil(section(card, "Sells now"))
			assert.is_nil(section(card, "Not now"))
			assert.are.equal("10s 00c (region), wait", section(card, "Uncertain").table.rows[1][4])
			assert.are.same({ "uncertain", "wait" }, { out.rows[1].group, out.rows[1].rule })
		end)

		it("does not take the player's own listing for a competitor's", function()
			bare()
			widget(990001, 900100)
			price(900100, 950, { market = 1000 })
			-- somebody else's listing at 9s 50c: just under it
			local card, out = run()
			assert.are.equal("9s 49c", section(card, "Sells now").table.rows[1][4])
			assert.are.equal("undercut", out.rows[1].rule)
			assert.is_nil(sourceNamed(card, "Your auctions"))
			-- the player's own: the next one sells at the same price
			snap.auctions = { at = NOW - 600, items = { { id = 900100, count = 3, unit = 950, bid = 900, timeLeft = 2 } } }
			card, out = run()
			assert.are.same({
				{ "Fixture 990001", "Fixture item 900100", "6s 00c", "9s 50c", "about 3s 02c (33%)", "-" },
			}, section(card, "Sells now").table.rows)
			assert.are.same({ "now", "keep", 950 }, { out.rows[1].group, out.rows[1].rule, out.rows[1].suggested })
			assert.are.same({ name = "Your auctions", note = "Read at the auction house", age = 600 },
				sourceNamed(card, "Your auctions"))
		end)

		it("names the player's auctions as a source only when a row shown is counted at one", function()
			bare()
			widget(990001, 900100)
			price(900100, 950, { market = 1000 })
			-- the player has the ore up, which no recipe here makes
			snap.auctions = { at = NOW - 600, items = { { id = 900001, count = 20, unit = 600 } } }
			local card, out = run()
			assert.are.equal("undercut", out.rows[1].rule)
			assert.is_nil(sourceNamed(card, "Your auctions"))
		end)

		it("calls a price uncertain when the listing advice gives a code this card does not know", function()
			bare()
			widget(990001, 900100)
			price(900100, 950, { market = 1000, saleRate = 300 })
			local real = ns.Sell.item
			ns.Sell.item = function(...)
				local sale = real(...)
				if sale then
					sale.rule = "some later code"
				end
				return sale
			end
			local card, out = run()
			ns.Sell.item = real
			assert.is_nil(section(card, "Sells now"))
			assert.is_nil(section(card, "Not now"))
			assert.are.same({
				{ "Fixture 990001", "Fixture item 900100", "6s 00c", "9s 49c", "about 3s 01c (33%)", "sells (30%)" },
			}, section(card, "Uncertain").table.rows)
			assert.are.same({ "uncertain", "some later code" }, { out.rows[1].group, out.rows[1].rule })
		end)

		it("does not count the player's own listing at a price far above the usual one", function()
			bare()
			widget(990001, 900100)
			price(900100, 50000, { market = 500 })
			snap.auctions = { at = NOW, items = { { id = 900100, count = 1, unit = 50000 } } }
			local card, out = run()
			assert.is_nil(section(card, "Sells now"))
			assert.are.same({
				{ "Fixture 990001", "Fixture item 900100", "6s 00c", "7s 50c (capped)", "about 1s 12c (15%)", "-" },
			}, section(card, "Uncertain").table.rows)
			assert.are.same({ "uncertain", "keep", 750, 712 }, { out.rows[1].group, out.rows[1].rule, out.rows[1].suggested,
				out.rows[1].brings })
		end)

		it("ranks each group by profit a craft, and the groups in their order", function()
			-- the six recipes of the fixture: two sell now, one rarely sells. And two to wait with.
			recipe(990001, 900100, { { 2840, 1 } })
			price(900100, 400, { market = 1000 })
			recipe(990002, 900151, { { 2840, 1 } })
			price(900151, 800, { market = 2000 })
			local card, out = run()
			local order = {}
			for i, r in ipairs(out.rows) do
				order[i] = r.spell
			end
			-- 3s 49c and 27c; 18s 00c and 8s 50c; 8s 99c
			assert.are.same({ 2661, 2660, 990002, 990001, 2666 }, order)
			assert.are.same({ now = 2, notNow = 2, uncertain = 1 }, out.groups)
			assert.are.same({ "2 recipes" .. NOW_LINE }, section(card, "Sells now").lines)
			assert.are.same({ "2 recipes" .. NOT_NOW_LINE }, section(card, "Not now").lines)
			assert.are.same({ "1 recipe" .. UNCERTAIN_LINE }, section(card, "Uncertain").lines)
		end)

		it("counts the rows of the three groups together against the limit, and says how many each has", function()
			recipe(990001, 900100, { { 2840, 1 } })
			price(900100, 400, { market = 1000 })
			local card, out = run({ limit = 3 })
			assert.are.equal(2, #section(card, "Sells now").table.rows)
			assert.are.equal(1, #section(card, "Not now").table.rows)
			assert.is_nil(section(card, "Uncertain"))
			assert.are.equal(3, #out.rows)
			assert.are.equal(4, out.profitable)
			assert.are.same({ now = 2, notNow = 1, uncertain = 1 }, out.groups)
			assert.is_true(has(section(card, "Notes").lines, "The card shows 3 of the 4 recipes that would make a profit."))
			-- a group that is cut says how many it has
			card, out = run({ limit = 1 })
			assert.are.same({ "1 of 2 recipes" .. NOW_LINE }, section(card, "Sells now").lines)
			assert.is_nil(section(card, "Not now"))
			assert.are.same({ now = 2, notNow = 1, uncertain = 1 }, out.groups)
		end)

		it("counts a recipe that loses money at the suggested price, in whatever group it would be", function()
			bare()
			widget(990001, 900100)
			price(900100, 100, { market = 600 }) -- wait for 6s, which leaves 5s 70c of the 6s it costs
			widget(990002, 900151)
			prices.region = { { id = 900151, at = NOW - 86400, regionMarket = 500 } }
			local card, out = run()
			assert.are.same({}, tableRows(card))
			assert.are.equal(2, out.losing)
			assert.are.same({ now = 0, notNow = 0, uncertain = 0 }, out.groups)
		end)

		it("orders two recipes with the same profit by spell id", function()
			bare()
			widget(990012, 900112)
			widget(990011, 900111)
			price(900112, 1000)
			price(900111, 1000)
			local _, out = run()
			assert.are.same({ 990011, 990012 }, { out.rows[1].spell, out.rows[2].spell })
			assert.are.equal(out.rows[1].profit, out.rows[2].profit)
		end)

		it("rounds the margin down: it never reads 100% for less", function()
			bare()
			prices.items[1].unit = 1
			widget(990001, 900100)
			price(900100, 100000)
			local card, out = run()
			assert.are.equal("about 9g 49s 98c (99%)", section(card, "Sells now").table.rows[1][5])
			assert.are.equal(99, out.rows[1].margin)
		end)

		-- The codes the listing advice gives beside undercut, keep, value, wait, follow and cap (11.10).
		describe("with the other codes of the listing advice", function()
			local VENDOR_NOTE = "Marked (vendor): a sale would leave no more than a vendor pays, so the craft is "
				.. "counted at what the vendor pays, with no cut."
			local RARELY_NOTE = "Recipes whose item rarely sells (a sale rate under 5%) are under Uncertain, whatever "
				.. "their profit."
			local YOURS = "Your auctions"

			local function rule()
				return ns.Sell.item(helper.ctx(ns, { data = data, snapshot = snap, prices = prices }), 900100,
					ns.Sell.own(snap)[900100]).rule
			end

			local function mine(unit, at)
				snap.auctions = { at = at or NOW - 600, items = { { id = 900100, count = 1, unit = unit } } }
			end

			-- An entry of 900100 that is `days` old.
			local function aged(days, fields)
				fields.id, fields.source, fields.at = 900100, fields.source or "tsm", NOW - days * 86400
				if fields.source == "tsm" then
					fields.tsm.from = "public"
				end
				prices.items[#prices.items + 1] = fields
			end

			it("counts an item to sell to a vendor at what the vendor pays, with no cut, under Sells now", function()
				bare()
				widget(990001, 900100)
				data.items[900100].sell = 2000
				price(900100, 1000, { saleRate = 300 })
				local card, out = run()
				assert.are.equal("vendor", rule())
				assert.are.same({
					{ "Fixture 990001", "Fixture item 900100", "6s 00c", "20s 00c (vendor)", "about 14s 00c (70%)",
						"sells (30%)" },
				}, section(card, "Sells now").table.rows)
				assert.is_nil(section(card, "Uncertain"))
				assert.are.same({ "now", "vendor", 2000, 2000, 1400 }, { out.rows[1].group, out.rows[1].rule,
					out.rows[1].suggested, out.rows[1].brings, out.rows[1].profit })
				assert.are.same({ now = 1, notNow = 0, uncertain = 0 }, out.groups)
				assert.is_true(has(section(card, "Notes").lines, VENDOR_NOTE))
			end)

			it("counts the vendor's price for each item made, and a craft a vendor does not pay for as losing", function()
				bare()
				recipe(990001, 900100, { { 900001, 1 } }, 2)
				data.items[900100].sell = 400
				price(900100, 300)
				widget(990002, 900151)
				data.items[900151].sell = 600 -- what the ore costs: no profit
				price(900151, 500)
				local card, out = run()
				assert.are.same({
					{ "Fixture 990001", "2 x Fixture item 900100", "6s 00c", "4s 00c each (vendor)", "about 2s 00c (25%)", "-" },
				}, tableRows(card))
				assert.are.same({ "now", "vendor", 400, 800 }, { out.rows[1].group, out.rows[1].rule, out.rows[1].suggested,
					out.rows[1].brings })
				assert.are.equal(1, out.losing)
				assert.are.equal(1, out.profitable)
			end)

			it("keeps a vendor sale under Sells now, whatever the auction price it was weighed against is", function()
				bare()
				widget(990001, 900100)
				data.items[900100].sell = 2000
				-- the region's price only, 20 days old, of an item that rarely sells: none of it touches the vendor
				prices.region = { { id = 900100, at = NOW - 20 * 86400, regionMarket = 1000, saleRate = 20 } }
				local card, out = run()
				assert.are.equal("20s 00c (vendor)", section(card, "Sells now").table.rows[1][4])
				assert.are.same({ "now", "vendor" }, { out.rows[1].group, out.rows[1].rule })
				assert.is_nil(out.rows[1].rarely)
				assert.is_false(has(section(card, "Notes").lines, RARELY_NOTE))
			end)

			it("says nothing of a vendor when no row shown is counted at one", function()
				bare()
				widget(990001, 900100)
				price(900100, 950, { market = 1000 })
				assert.is_false(has(section(run(), "Notes").lines, VENDOR_NOTE))
				-- a vendor row that the limit cuts off
				widget(990002, 900151)
				data.items[900151].sell = 700
				price(900151, 300)
				local card, out = run({ limit = 1 })
				assert.are.same({ 990001 }, { out.rows[1].spell, out.rows[2] })
				assert.are.equal(2, out.profitable)
				assert.is_false(has(section(card, "Notes").lines, VENDOR_NOTE))
			end)

			it("takes a lowest listing a copper under the player's own for the player's own", function()
				bare()
				widget(990001, 900100)
				price(900100, 949, { market = 1000 })
				mine(950)
				local card, out = run()
				assert.are.equal("near", rule())
				assert.are.same({
					{ "Fixture 990001", "Fixture item 900100", "6s 00c", "9s 50c", "about 3s 02c (33%)", "-" },
				}, section(card, "Sells now").table.rows)
				assert.are.same({ "now", "near", 950 }, { out.rows[1].group, out.rows[1].rule, out.rows[1].suggested })
				assert.are.same({ name = YOURS, note = "Read at the auction house", age = 600 }, sourceNamed(card, YOURS))
			end)

			it("counts the player's own lowest listing at its own price when that is well under the usual one", function()
				bare()
				widget(990001, 900100)
				price(900100, 1000, { market = 2000 })
				mine(1000)
				local card, out = run()
				assert.are.equal("under", rule())
				-- the advice names the usual price, 20s, for a new listing: the one that is up sells at 10s
				assert.are.same({
					{ "Fixture 990001", "Fixture item 900100", "6s 00c", "10s 00c", "about 3s 50c (36%)", "-" },
				}, section(card, "Sells now").table.rows)
				assert.are.same({ "now", "under", 1000, 950 }, { out.rows[1].group, out.rows[1].rule, out.rows[1].suggested,
					out.rows[1].brings })
				assert.are.same({ name = YOURS, note = "Read at the auction house", age = 600 }, sourceNamed(card, YOURS))
			end)

			it("puts a listing to hold while the price falls under Not now, at the player's own price", function()
				bare()
				widget(990001, 900100)
				price(900100, 300, { market = 1000, recent = 800, saleRate = 300 })
				mine(700)
				local card, out = run()
				assert.are.equal("hold", rule())
				assert.is_nil(section(card, "Sells now"))
				assert.is_nil(section(card, "Uncertain"))
				assert.are.same({
					{ "Fixture 990001", "Fixture item 900100", "6s 00c", "7s 00c, falling", "about 65c (9%)",
						"sells (30%), price falling" },
				}, section(card, "Not now").table.rows)
				assert.are.same({ "notNow", "hold", 700 }, { out.rows[1].group, out.rows[1].rule, out.rows[1].suggested })
				assert.are.same({ name = YOURS, note = "Read at the auction house", age = 600 }, sourceNamed(card, YOURS))
			end)

			it("counts a row posted beside the player's own listing as that listing", function()
				bare()
				widget(990001, 900100)
				price(900100, 950, { market = 1000 })
				mine(950)
				local real = ns.Sell.item
				ns.Sell.item = function(ctx, id, first)
					return real(ctx, id, first, true) -- as the bags card asks: the code is "own"
				end
				local card, out = run()
				ns.Sell.item = real
				assert.are.equal("9s 50c", section(card, "Sells now").table.rows[1][4])
				assert.are.same({ "now", "own", 950 }, { out.rows[1].group, out.rows[1].rule, out.rows[1].suggested })
				assert.are.equal(600, sourceNamed(card, YOURS).age)
				-- and not at a price far above the usual one
				prices.items[#prices.items].unit, prices.items[#prices.items].tsm.market = 50000, 500
				mine(50000)
				ns.Sell.item = function(ctx, id, first)
					return real(ctx, id, first, true)
				end
				card, out = run()
				ns.Sell.item = real
				assert.are.equal("7s 50c (capped)", section(card, "Uncertain").table.rows[1][4])
				assert.are.same({ "uncertain", "own", 750 }, { out.rows[1].group, out.rows[1].rule, out.rows[1].suggested })
			end)

			it("calls a price uncertain when the lowest listing is too old to go under", function()
				bare()
				widget(990001, 900100)
				aged(2, { unit = 900, basis = "min", tsm = { market = 1000, saleRate = 300 } })
				local card, out = run()
				assert.are.equal("stale", rule())
				assert.is_nil(section(card, "Sells now"))
				assert.are.same({
					{ "Fixture 990001", "Fixture item 900100", "6s 00c", "10s 00c (old listing)", "about 3s 50c (36%)",
						"sells (30%)" },
				}, section(card, "Uncertain").table.rows)
				assert.are.same({ "uncertain", "stale", "market", 2 * 86400 }, { out.rows[1].group, out.rows[1].rule,
					out.rows[1].valueBasis, out.rows[1].lowAge })
			end)

			it("says only that the listing is old when an old listing is all there is", function()
				bare()
				widget(990001, 900100)
				aged(2, { unit = 900, basis = "min", tsm = {} })
				local card, out = run()
				assert.are.equal("9s 00c (old listing)", section(card, "Uncertain").table.rows[1][4])
				assert.are.same({ "uncertain", "stale", "listing" }, { out.rows[1].group, out.rows[1].rule,
					out.rows[1].valueBasis })
			end)

			it("calls a realm price uncertain once it is more than 7 days old", function()
				bare()
				widget(990001, 900100)
				aged(7, { unit = 1000, basis = "market", tsm = { market = 1000 } })
				local card, out = run()
				assert.are.equal("value", rule())
				assert.are.equal("10s 00c", section(card, "Sells now").table.rows[1][4])
				assert.are.equal("now", out.rows[1].group)
				prices.items[#prices.items].at = NOW - 7 * 86400 - 1
				card, out = run()
				assert.is_nil(section(card, "Sells now"))
				assert.are.same({
					{ "Fixture 990001", "Fixture item 900100", "6s 00c", "10s 00c (old price)", "about 3s 50c (36%)", "-" },
				}, section(card, "Uncertain").table.rows)
				assert.are.same({ "uncertain", "value", "market" }, { out.rows[1].group, out.rows[1].rule,
					out.rows[1].valueBasis })
			end)

			it("goes by the age of the price it counts: a fresh listing counts over an old usual price", function()
				bare()
				widget(990001, 900100)
				aged(8, { unit = 1000, basis = "market", tsm = { market = 1000 } })
				prices.items[#prices.items + 1] = { id = 900100, source = "scan", unit = 900, at = NOW - 60 }
				local card, out = run()
				assert.are.equal("8s 99c", section(card, "Sells now").table.rows[1][4])
				assert.are.same({ "now", "undercut" }, { out.rows[1].group, out.rows[1].rule })
				-- to wait for the usual price is to count that old price
				prices.items[#prices.items].unit = 400
				card, out = run()
				assert.is_nil(section(card, "Sells now"))
				assert.is_nil(section(card, "Not now"))
				assert.are.equal("10s 00c (old price), wait", section(card, "Uncertain").table.rows[1][4])
				assert.are.same({ "uncertain", "wait" }, { out.rows[1].group, out.rows[1].rule })
				-- and with a usual price that is not old, the same listing is one to wait with
				prices.items[#prices.items - 1].at = NOW - 86400
				card, out = run()
				assert.are.equal("10s 00c, wait", section(card, "Not now").table.rows[1][4])
				assert.are.equal("notNow", out.rows[1].group)
			end)

			it("calls the player's own listing an old price when it was read more than 7 days ago", function()
				bare()
				widget(990001, 900100)
				price(900100, 950, { market = 1000 })
				mine(950, NOW - 7 * 86400)
				local card, out = run()
				assert.are.equal("9s 50c", section(card, "Sells now").table.rows[1][4])
				assert.are.same({ "now", "keep" }, { out.rows[1].group, out.rows[1].rule })
				mine(950, NOW - 7 * 86400 - 1)
				card, out = run()
				assert.is_nil(section(card, "Sells now"))
				assert.are.equal("9s 50c (old price)", section(card, "Uncertain").table.rows[1][4])
				assert.are.same({ "uncertain", "keep" }, { out.rows[1].group, out.rows[1].rule })
			end)

			it("does not count a listing near the player's own at a price far above the usual one", function()
				bare()
				widget(990001, 900100)
				price(900100, 49999, { market = 500 })
				mine(50000)
				local card, out = run()
				assert.are.equal("near", rule())
				assert.is_nil(section(card, "Sells now"))
				assert.are.equal("7s 50c (capped)", section(card, "Uncertain").table.rows[1][4])
				assert.are.same({ "uncertain", "near", 750, 712 }, { out.rows[1].group, out.rows[1].rule,
					out.rows[1].suggested, out.rows[1].brings })
			end)

			it("says where the usual price is from when the player's own listing is counted at the cap", function()
				bare()
				widget(990001, 900100)
				prices.region = { { id = 900100, at = NOW - 3600, regionMarket = 500 } }
				prices.items[#prices.items + 1] = { id = 900100, source = "scan", unit = 50000, at = NOW - 60 }
				mine(50000)
				local card, out = run()
				assert.are.equal("keep", rule())
				assert.are.equal("7s 50c (region, capped)", section(card, "Uncertain").table.rows[1][4])
				assert.are.same({ "uncertain", "regionMarket" }, { out.rows[1].group, out.rows[1].valueBasis })
			end)

			it("says both when the listing is too old to go under and the usual price is more than 7 days old", function()
				bare()
				widget(990001, 900100)
				-- one entry of the price file gave both
				aged(8, { unit = 900, basis = "min", tsm = { market = 1000 } })
				local card, out = run()
				assert.are.equal("stale", rule())
				assert.are.equal("10s 00c (old listing, old price)", section(card, "Uncertain").table.rows[1][4])
				assert.are.equal("uncertain", out.rows[1].group)
				-- a scan of two days ago beside a usual price of eight
				prices.items[#prices.items].basis = "market"
				aged(2, { source = "scan", unit = 900 })
				card, out = run()
				assert.are.equal("stale", rule())
				assert.are.same({ "scan", 2 * 86400 }, { out.rows[1].lowSource, out.rows[1].lowAge })
				assert.are.equal("10s 00c (old listing, old price)", section(card, "Uncertain").table.rows[1][4])
				-- and beside one of six days: the listing alone is old
				prices.items[#prices.items - 1].at = NOW - 6 * 86400
				card = run()
				assert.are.equal("10s 00c (old listing)", section(card, "Uncertain").table.rows[1][4])
			end)
		end)
	end)

	describe("the cost of one craft", function()
		it("counts a vendor's reagent at the vendor's price when that is the cheaper", function()
			-- Copper Mace: 6 Copper Bar, 1 Weak Flux (a vendor sells it for 1s), 2 Linen Cloth (a vendor: 55c)
			learn(2737)
			price(2844, 5000)
			price(2880, 150) -- dearer at the auction house than at the vendor
			price(2589, 20) -- cheaper there
			local _, out = run()
			assert.are.equal(600 + 100 + 2 * 20, row(out, 2737).cost)
		end)

		local DOUBT = "Counted at the auction price, not the vendor price I have: Weak Flux (2s 00c against 1s 00c). "
			.. "No vendor you visited confirmed that price, and the auction house asks at least twice as much."

		it("does not trust a vendor price no visit confirmed when the auction house asks twice as much", function()
			assert.are.equal(2, ns.Craft.LIMITS.vendorDoubt)
			learn(2737)
			price(2844, 5000)
			price(2589, 20)
			price(2880, 200) -- twice the client's vendor price of 1s
			local card, out = run()
			assert.are.equal(600 + 200 + 2 * 20, row(out, 2737).cost)
			assert.is_true(has(section(card, "Notes").lines, DOUBT))
			-- no vendor price is in the row now: the source is not named, and the scan asks for the flux
			assert.is_nil(sourceNamed(card, "Client vendor prices"))
			local scanned = false
			for _, id in ipairs(card.actions[1].data.items) do
				scanned = scanned or id == 2880
			end
			assert.is_true(scanned)
			-- one copper under twice: the vendor price counts, and nothing is said
			prices.items[#prices.items].unit = 199
			card, out = run()
			assert.are.equal(600 + 100 + 2 * 20, row(out, 2737).cost)
			assert.is_nil(helper.cardText(card):find("Counted at the auction price", 1, true))
			assert.is_truthy(sourceNamed(card, "Client vendor prices"))
		end)

		it("says so only for a reagent of a row it shows", function()
			learn(2737)
			price(2844, 5000)
			price(2589, 20)
			price(2880, 200)
			local card = run({ limit = 1 }) -- the mace, the best profit
			assert.is_true(has(section(card, "Notes").lines, DOUBT))
			local mace = prices.items[#prices.items - 2]
			mace.unit, mace.tsm.market = 1, 1 -- the mace sells for nothing now: it is no row
			assert.is_nil(helper.cardText(run()):find("Counted at the auction price", 1, true))
		end)

		it("always counts a vendor price the player's own visit to the vendor confirmed", function()
			learn(2737)
			price(2844, 5000)
			price(2589, 20)
			price(2880, 5000)
			prices.items[#prices.items + 1] = { id = 2880, source = "vendor", unit = 100, at = NOW - 86400 }
			local card, out = run()
			assert.are.equal(600 + 100 + 2 * 20, row(out, 2737).cost)
			assert.is_nil(helper.cardText(card):find("Counted at the auction price", 1, true))
		end)

		it("counts a vendor's reagent at the client's price when the auction house has none", function()
			learn(2737)
			price(2844, 5000)
			price(2589, 20)
			local card, out = run()
			assert.are.equal(600 + 100 + 2 * 20, row(out, 2737).cost)
			assert.is_nil(helper.cardText(card):find("Counted at the auction price", 1, true))
		end)

		it("counts a reagent the character can make at the cheaper of buying and making", function()
			-- Copper Chain Vest: 8 Copper Bar, 1 Malachite, 2 Rough Grinding Stone (2 Rough Stone each)
			learn(3321)
			price(774, 50)
			price(3471, 2000)
			local card, out = run()
			-- a grinding stone is 15c to buy and 20c to make
			assert.are.equal(800 + 50 + 2 * 15, row(out, 3321).cost)
			assert.is_nil(row(out, 3321).made)
			assert.is_nil(helper.cardText(card):find("Counted as made", 1, true))
			prices.items[1].unit = 5 -- Rough Stone: now 10c to make
			card, out = run()
			assert.are.equal(800 + 50 + 2 * 10, row(out, 3321).cost)
			assert.are.same({ 3470 }, row(out, 3321).made)
			assert.is_true(has(section(card, "Notes").lines,
				"Counted as made, because that is cheaper than buying: Rough Grinding Stone."))
		end)

		it("buys a reagent when making it costs the same", function()
			learn(3321)
			price(774, 50)
			price(3471, 2000)
			prices.items[7].unit = 20 -- a grinding stone: 20c to buy, 20c to make
			local _, out = run()
			assert.are.equal(800 + 50 + 2 * 20, row(out, 3321).cost)
			assert.is_nil(row(out, 3321).made)
		end)

		it("makes a reagent that has no price to buy", function()
			learn(3321)
			price(774, 50)
			price(3471, 2000)
			table.remove(prices.items, 7) -- no price for the grinding stone
			local _, out = run()
			assert.are.equal(800 + 50 + 2 * 20, row(out, 3321).cost)
			assert.are.same({ 3470 }, row(out, 3321).made)
		end)

		it("shares the cost of a craft over the items it makes", function()
			-- Iron Buckle: 1 Iron Bar makes 2. A recipe that needs one buckle.
			learn(8768)
			recipe(990010, 900210, { { 7071, 1 } })
			price(3575, 15)
			price(7071, 300)
			price(900210, 500)
			local _, out = run()
			assert.are.equal(8, row(out, 990010).cost) -- 7.5c, rounded
			-- and the buckles themselves: 2 x Iron Buckle for one bar
			local card = run()
			local found
			for _, cells in ipairs(section(card, "Sells now").table.rows) do
				if cells[1] == "Iron Buckle" then
					found = cells
				end
			end
			assert.are.same({ "Iron Buckle", "2 x Iron Buckle", "15c", "2s 99c each", "about 5s 53c (97%)", "-" }, found)
		end)

		it("makes reagents three steps deep and buys beyond that", function()
			assert.are.equal(3, ns.Craft.LIMITS.depth)
			-- A from B from C from D from E from Rough Stone, each dearer to buy than the next one down
			recipe(990001, 900201, { { 900202, 1 } })
			recipe(990002, 900202, { { 900203, 1 } })
			recipe(990003, 900203, { { 900204, 1 } })
			recipe(990004, 900204, { { 900205, 1 } })
			recipe(990005, 900205, { { 2835, 1 } })
			price(900201, 9000)
			price(900202, 1000)
			price(900203, 900)
			price(900204, 800)
			price(900205, 700)
			local _, out = run()
			-- A: B, C and D are made, E is bought
			assert.are.equal(700, row(out, 990001).cost)
			assert.are.same({ 900202, 900203, 900204 }, row(out, 990001).made)
			-- B: C, D and E are made, and E comes from one Rough Stone
			assert.are.equal(10, row(out, 990002).cost)
			assert.are.same({ 900203, 900204, 900205 }, row(out, 990002).made)
		end)

		it("stops at a loop: an item is not made from itself", function()
			-- X from Y and Y from X, as a transmutation both ways
			recipe(990021, 900221, { { 900222, 1 } })
			recipe(990022, 900222, { { 900221, 1 } })
			price(900221, 5000)
			price(900222, 100)
			local _, out = run()
			assert.are.equal(100, row(out, 990021).cost) -- Y bought; not Y made from X made from Y
			assert.is_nil(row(out, 990021).made)
			assert.is_nil(row(out, 990022)) -- Y from X costs what Y costs: no profit
		end)

		it("does not make an item out of itself by way of another recipe", function()
			-- X takes 2 Y, and one X makes 3 Y: round the loop once more and every round would look cheaper
			recipe(990041, 900241, { { 900242, 2 } })
			recipe(990042, 900242, { { 900241, 1 } }, 3)
			price(900241, 90)
			price(900242, 100)
			local _, out = run()
			-- Y made from a bought X is 30c each. Not 20c, which is Y from an X that was itself made from Y
			assert.are.equal(60, row(out, 990041).cost)
			assert.are.same({ 900242 }, row(out, 990041).made)
		end)

		it("does not make an item out of itself two steps down either", function()
			-- X takes 2 Y; one X makes 3 Y; Y is cheap to buy. Y from an X made of bought Y would be 6.67c and X 13c:
			-- that X is made out of X. Y is bought, and X costs two of them.
			recipe(990043, 900243, { { 900244, 2 } })
			recipe(990044, 900244, { { 900243, 1 } }, 3)
			price(900243, 90)
			price(900244, 10)
			local _, out = run()
			assert.are.equal(20, row(out, 990043).cost)
			assert.is_nil(row(out, 990043).made)
		end)

		it("costs a recipe in a loop the same whichever recipes were costed before it", function()
			-- the loop of the spec above, and two recipes that reach X from outside it: W from V, V from X
			local function cost(first)
				before_each_world()
				local function others()
					recipe(990050, 900250, { { 900241, 1 } })
					recipe(990051, 900251, { { 900250, 1 } })
				end
				if first == "others" then
					others()
				end
				recipe(990041, 900241, { { 900242, 2 } })
				recipe(990042, 900242, { { 900241, 1 } }, 3)
				if first == "loop" then
					others()
				end
				price(900241, 90)
				price(900242, 100)
				price(900250, 100000)
				price(900251, 200000)
				local _, out = run()
				return row(out, 990041)
			end
			for _, first in ipairs({ "alone", "loop", "others" }) do
				local r = cost(first)
				assert.are.equal(60, r.cost, first)
				assert.are.same({ 900242 }, r.made, first)
			end
		end)

		it("does not use a kept result that makes, further down, the item being made", function()
			-- W from R, R from X, X from Y, and Y by two recipes: from Z, or 3 from R. Costed for W, R is made from X
			-- from Y from Z, 10c. That R is no reagent for Y: it has a Y in it.
			local function cost(first)
				before_each_world()
				local function w()
					recipe(990090, 900290, { { 900291, 1 } })
				end
				if first == "w" then
					w()
				end
				recipe(990094, 900293, { { 900291, 1 } }, 3)
				if first ~= "w" then
					w()
				end
				recipe(990091, 900291, { { 900292, 1 } })
				recipe(990092, 900292, { { 900293, 1 } })
				recipe(990093, 900293, { { 900294, 1 } })
				price(900290, 90000)
				price(900291, 8000)
				price(900292, 5000)
				price(900293, 1000)
				price(900294, 10)
				local _, out = run()
				return out
			end
			for _, first in ipairs({ "w", "y" }) do
				local out = cost(first)
				assert.are.equal(10, row(out, 990090).cost, first)
				assert.are.same({ 900291, 900292, 900293 }, row(out, 990090).made, first)
				-- R from X from a bought Y: 10s for three Y
				assert.are.equal(1000, row(out, 990094).cost, first)
				assert.are.same({ 900291, 900292 }, row(out, 990094).made, first)
			end
		end)

		it("makes a reagent with the recipe of the lower spell id when two make it at the same cost", function()
			-- 900270 by a plain recipe and by one whose reagent is itself made, 10c either way; and 900280 the same,
			-- with the spell ids the other way round. The known recipes list the higher id of each pair first.
			recipe(990071, 900270, { { 900272, 1 } })
			recipe(990070, 900270, { { 2835, 1 } })
			recipe(990081, 900280, { { 2835, 1 } })
			recipe(990080, 900280, { { 900272, 1 } })
			recipe(990073, 900272, { { 2835, 1 } })
			recipe(990074, 900271, { { 900270, 3 } })
			recipe(990084, 900281, { { 900280, 3 } })
			price(900270, 500)
			price(900280, 500)
			price(900272, 50)
			price(900271, 9000)
			price(900281, 9000)
			local _, out = run()
			assert.are.equal(30, row(out, 990074).cost)
			assert.are.same({ 900270 }, row(out, 990074).made)
			assert.are.equal(30, row(out, 990084).cost)
			assert.are.same({ 900272, 900280 }, row(out, 990084).made)
		end)

		it("works a reagent out once, however many recipes need it", function()
			-- three layers of four items, each made from all four of the layer below; the lowest is bought. Twelve
			-- recipes ask for the top layer. With kept results that is some 50 reagents to work out, without over 4,000.
			local function id(layer, i)
				return 900300 + layer * 10 + i
			end
			for layer = 1, 3 do
				for i = 1, 4 do
					local reagents = {}
					for j = 1, 4 do
						reagents[j] = { id(layer + 1, j), 1 }
					end
					recipe(990300 + layer * 10 + i, id(layer, i), reagents)
					price(id(layer, i), 100000 * (5 - layer))
				end
			end
			for i = 1, 4 do
				price(id(4, i), 10)
			end
			for i = 1, 12 do
				recipe(990400 + i, 900400 + i, { { id(1, 1), 1 }, { id(1, 2), 1 }, { id(1, 3), 1 }, { id(1, 4), 1 } })
				price(900400 + i, 900000 + i)
			end
			local calls = 0
			local _, out = run(nil, { checkpoint = function()
				calls = calls + 1
			end })
			assert.are.equal(4 * 4 * 4 * 4 * 10, row(out, 990401).cost)
			-- the card yields once in 32 reagents worked out and once in 8 recipes: 4 times here, not over a hundred
			assert.is_true(calls < 20, calls .. " checkpoints")
		end)

		it("gives the same card whatever the order of the known recipes", function()
			-- A ring of four transmutations with two side loops, the loop with three made per craft, a chain into it,
			-- and one item two recipes make at the same cost.
			local ring = { { 990061, 900261, 900264 }, { 990062, 900262, 900261 }, { 990063, 900263, 900262 },
				{ 990064, 900264, 900263 }, { 990065, 900263, 900265 }, { 990066, 900265, 900263 },
				{ 990067, 900262, 900266 }, { 990068, 900266, 900262 } }
			for _, r in ipairs(ring) do
				recipe(r[1], r[2], { { r[3], 1 } })
			end
			for id, unit in pairs({ [900261] = 1000, [900262] = 5200, [900263] = 3100, [900264] = 6300, [900265] = 2050,
				[900266] = 8400 }) do
				price(id, unit)
			end
			recipe(990041, 900241, { { 900242, 2 } })
			recipe(990042, 900242, { { 900241, 1 } }, 3)
			recipe(990050, 900250, { { 900241, 1 } })
			recipe(990051, 900251, { { 900250, 1 } })
			price(900241, 90)
			price(900242, 100)
			price(900250, 100000)
			price(900251, 200000)
			-- 900270 from one Rough Stone, by two recipes: the lower spell id makes it
			recipe(990071, 900270, { { 2835, 1 } })
			recipe(990070, 900270, { { 2835, 1 } })
			recipe(990072, 900271, { { 900270, 3 } })
			price(900270, 500)
			price(900271, 9000)

			local known = snap.recipes.bySkillLine[1].known
			table.sort(known, function(x, y)
				return x.spell < y.spell
			end)
			local card, out = run()
			local wantCard, wantOut = helper.canon(ns, card), helper.canon(ns, out)
			assert.is_true(#out.rows >= 10)
			local seed = 20261124
			local function random(n) -- a fixed sequence: the same orders on every machine
				seed = (seed * 1103515245 + 12345) % 2147483648
				return seed % n + 1
			end
			for round = 1, 12 do
				for i = #known, 2, -1 do
					local j = random(i)
					known[i], known[j] = known[j], known[i]
				end
				card, out = run()
				assert.are.equal(wantCard, helper.canon(ns, card), "the card, order " .. round)
				assert.are.equal(wantOut, helper.canon(ns, out), "the data, order " .. round)
			end
			-- and the other way round
			table.sort(known, function(x, y)
				return x.spell > y.spell
			end)
			card, out = run()
			assert.are.equal(wantCard, helper.canon(ns, card))
			assert.are.equal(wantOut, helper.canon(ns, out))
		end)

		it("ends when a loop has no price anywhere, and counts both recipes as not priced", function()
			recipe(990021, 900221, { { 900222, 1 } })
			recipe(990022, 900222, { { 900221, 1 } })
			local _, out = run()
			assert.are.equal(2, out.noPrice.reagent)
		end)

		it("never costs a craft less than one copper", function()
			-- one Rough Stone at 1c makes three of A; B takes one A: a third of a copper
			prices.items[1].unit = 1
			recipe(990031, 900231, { { 2835, 1 } }, 3)
			recipe(990032, 900232, { { 900231, 1 } })
			price(900231, 50)
			price(900232, 500)
			local _, out = run()
			assert.are.equal(1, row(out, 990032).cost)
			assert.are.same({ 900231 }, row(out, 990032).made)
		end)

		it("counts a recipe with a reagent count under one as not priced", function()
			recipe(990033, 900233, { { 2835, 0 } })
			recipe(990034, 900234, { { 2835, 0.5 } })
			price(900233, 500)
			price(900234, 500)
			local _, out = run()
			assert.is_nil(row(out, 990033))
			assert.is_nil(row(out, 990034))
			assert.are.equal(2, out.noPrice.reagent)
		end)

		it("counts a recipe whose data lists no reagent as not priced", function()
			recipe(990030, 900230, {})
			price(900230, 500)
			local _, out = run()
			assert.is_nil(row(out, 990030))
			assert.are.equal(1, out.noPrice.reagent)
		end)
	end)

	describe("whose recipes", function()
		-- A second profession for the character, with a made-up recipe in the data: one Copper Ore smelts into one
		-- Copper Bar.
		local function mining(capture)
			table.insert(snap.professions.list, { skillLine = 186, name = "Mining", skill = 60, max = 75 })
			data.professions[186].recipes[990100] = { n = "Fixture Smelt Copper", y = 1, g = 2, k = 1,
				r = { { 2770, 1 } }, o = { 2840, 1 } }
			data.items[2770] = { n = "Copper Ore", sell = 5, buy = 20, vs = 1, q = 1 }
			prices.items[#prices.items + 1] = entry(2770, 30)
			if capture then
				table.insert(snap.recipes.bySkillLine, { skillLine = 186, at = NOW - 3600, skill = 60, partial = false,
					known = { { spell = 990100 } } })
			end
		end

		local function names(card)
			local out = {}
			for i, cells in ipairs(tableRows(card)) do
				out[i] = cells[1]
			end
			return out
		end

		it("looks at every profession the character has, and says whose recipes it read", function()
			mining(true)
			local card, out = run()
			assert.are.equal("Blacksmithing and Mining: 7 known recipes", card.subtitle)
			-- bars smelted for 30c: every Blacksmithing recipe is cheaper, and smelting itself pays
			assert.are.same({ "Copper Chain Belt", "Copper Chain Pants", "Fixture Smelt Copper", "Rough Sharpening Stone",
				"Runed Copper Belt" }, names(card))
			assert.are.same({ { skillLine = 164, name = "Blacksmithing", known = 6, at = NOW },
				{ skillLine = 186, name = "Mining", known = 1, at = NOW - 3600 } }, out.professions)
			assert.are.same({ name = "Profession window capture", age = 3600 }, sourceNamed(card, "Profession window capture"))
		end)

		it("takes one profession by name, without case, and still makes reagents with the others", function()
			mining(true)
			local card, out = run({ profession = "blacksmithing" })
			assert.are.equal("Blacksmithing: 6 known recipes", card.subtitle)
			assert.is_nil(helper.cardText(card):find("Fixture Smelt Copper", 1, true))
			assert.are.equal(6 * 30, out.rows[1].cost)
			assert.are.same({ 2840 }, out.rows[1].made)
			assert.are.equal(1, #out.professions)
		end)

		it("says to open the window of a profession it has no recipes for, and goes on with the others", function()
			mining(false)
			local card, out = run()
			assert.are.equal("Blacksmithing: 6 known recipes", card.subtitle)
			assert.are.same({ "Open your Mining window once, so I can see which recipes you know." }, card.warnings)
			assert.are.same({ "Mining" }, out.unseen)
			assert.are.equal(3, #tableRows(card))
		end)

		it("has only that to say when no recipe is known yet", function()
			mining(false)
			snap.recipes = nil
			local card, out = run()
			assert.are.equal("missing", card.kind)
			assert.are.equal("Your recipes are not known yet", card.title)
			assert.are.same({ "I have not seen which recipes you know in Blacksmithing and Mining.",
				"Open your Blacksmithing window and your Mining window once, then ask again." }, card.sections[1].lines)
			assert.are.same({}, out)
			card = run({ profession = "Mining" })
			assert.are.same({ "I have not seen which recipes you know in Mining.",
				"Open your Mining window once, then ask again." }, card.sections[1].lines)
		end)

		it("counts a recipe once when the capture lists it twice", function()
			learn(2661)
			local card, out = run({ profession = "Blacksmithing" })
			assert.are.equal("Blacksmithing: 6 known recipes", card.subtitle)
			assert.are.equal(6, out.professions[1].known)
		end)

		it("does not ask for the window of a profession that makes nothing in the data", function()
			table.insert(snap.professions.list, { skillLine = 197, name = "Tailoring", skill = 1, max = 75 })
			assert.are.same({}, run().warnings)
		end)

		it("says so when the character has no profession that makes an item", function()
			snap.professions.list = { { skillLine = 197, name = "Tailoring", skill = 1, max = 75 } }
			local card = run()
			assert.are.equal("missing", card.kind)
			assert.are.equal("Nothing to craft", card.title)
			assert.are.same({ "None of your professions makes an item I know of.",
				"Learn a crafting profession from a trainer, then open its window once." }, card.sections[1].lines)
		end)

		it("says a learned profession makes nothing when the data has no item for it, not that it is not learned",
			function()
				table.insert(snap.professions.list, { skillLine = 197, name = "Tailoring", skill = 1, max = 75 })
				local card = run({ profession = "Tailoring" })
				assert.are.equal("missing", card.kind)
				assert.are.equal("Nothing to craft", card.title)
				assert.are.same({ "Tailoring makes no item I know of.",
					"Learn a crafting profession from a trainer, then open its window once." }, card.sections[1].lines)
			end)

		it("reads a profession once when the snapshot lists it twice", function()
			table.insert(snap.professions.list, { skillLine = 164, name = "Blacksmithing", skill = 95, max = 150 })
			local card, out = run()
			assert.are.equal("Blacksmithing: 6 known recipes", card.subtitle)
			assert.are.same({ { skillLine = 164, name = "Blacksmithing", known = 6, at = NOW } }, out.professions)
			assert.are.equal(3, #out.rows)
			assert.are.equal(2, out.losing)
		end)

		it("takes a capture without a list of recipes for none", function()
			snap.recipes.bySkillLine[1].known = nil
			local card, out = run()
			assert.are.equal("missing", card.kind)
			assert.are.equal("Your recipes are not known yet", card.title)
			assert.are.same({}, out)
		end)

		it("says to open the window when a capture holds no recipe, not that the character knows none", function()
			snap.recipes.bySkillLine[1].known = {}
			local card, out = run()
			assert.are.equal("missing", card.kind)
			assert.are.equal("Your recipes are not known yet", card.title)
			assert.are.same({ "I have not seen which recipes you know in Blacksmithing.",
				"Open your Blacksmithing window once, then ask again." }, card.sections[1].lines)
			assert.are.same({}, out)
			-- beside a profession that has recipes: a warning, and the other is compared
			mining(true)
			card, out = run()
			assert.are.equal("Mining: 1 known recipe", card.subtitle)
			assert.are.same({ "Open your Blacksmithing window once, so I can see which recipes you know." }, card.warnings)
			assert.are.same({ "Blacksmithing" }, out.unseen)
			assert.is_nil(helper.cardText(card):find("0 known", 1, true))
		end)

		it("does not know a profession the game does not have", function()
			local card = run({ profession = "Cheesemaking" })
			assert.are.equal("missing", card.kind)
			assert.are.equal("Unknown profession", card.title)
			assert.are.same({ "I do not know a profession called Cheesemaking.",
				"Use the name shown in the game, for example Blacksmithing." }, card.sections[1].lines)
		end)

		it("says so when the character has not learned the profession asked for", function()
			local card = run({ profession = "Tailoring" })
			assert.are.equal("missing", card.kind)
			assert.are.equal("You have not learned Tailoring", card.title)
			assert.are.same({ "This compares the recipes you know, and you have not learned Tailoring.",
				"Ask about a profession you have: Blacksmithing." }, card.sections[1].lines)
		end)

		it("warns when the window showed only part of the recipes, or was read long ago", function()
			snap.recipes.bySkillLine[1].partial = true
			assert.are.same({ "Your Blacksmithing window showed only part of your recipes when it was read: the ones it "
				.. "hid are missing here." }, run().warnings)
			snap.recipes.bySkillLine[1].partial = false
			snap.recipes.bySkillLine[1].at = NOW - 8 * 86400
			assert.are.same({ "Your Blacksmithing recipes were read more than 7 days ago. Open your Blacksmithing "
				.. "window to refresh them." }, run().warnings)
		end)

		it("calls a capture old one second after seven days, not at seven days", function()
			assert.are.equal(7 * 86400, ns.Craft.LIMITS.staleRecipes)
			snap.recipes.bySkillLine[1].at = NOW - 7 * 86400
			assert.are.same({}, run().warnings)
			snap.recipes.bySkillLine[1].at = NOW - 7 * 86400 - 1
			assert.are.same({ "Your Blacksmithing recipes were read more than 7 days ago. Open your Blacksmithing "
				.. "window to refresh them." }, run().warnings)
		end)

		it("needs a snapshot with professions", function()
			local card, out = run(nil, { snapshot = false })
			assert.are.equal("missing", card.kind)
			assert.are.equal("Your professions are not known yet", card.title)
			assert.are.same({ "I have not seen your character yet, so I do not know what you can craft.",
				"Log in with this character so the addon reads its professions, then ask again." },
				card.sections[1].lines)
			assert.are.same({}, out)
		end)

		it("needs the baked data", function()
			local card = run(nil, { data = false })
			assert.are.equal("missing", card.kind)
			assert.are.equal("Game data is not loaded", card.title)
		end)

		it("needs TradeSkillMaster's prices, and says where to get them", function()
			local card, out = run(nil, { prices = helper.readJson(ns, "tests/fixtures/price-book-synthetic.json") })
			assert.are.equal("missing", card.kind)
			assert.are.equal("No TradeSkillMaster prices", card.title)
			assert.are.same({ "I need TradeSkillMaster's prices to know what a crafted item sells for, and I have none "
				.. "here.", "Turn on Price files on the helper's settings page, or install TradeSkillMaster with its "
				.. "desktop app." }, card.sections[1].lines)
			assert.are.same({}, out)
			assert.are.equal("missing", run(nil, { prices = false }).kind)
		end)

		it("tells no one to type a command", function()
			local cards = { run(), run(nil, { snapshot = false }), run(nil, { prices = false }),
				(run({ profession = "Tailoring" })) }
			snap.recipes = nil
			cards[#cards + 1] = run()
			for _, card in ipairs(cards) do
				assert.is_nil(helper.cardText(card):find("/oracle", 1, true))
			end
		end)
	end)

	describe("what the card carries", function()
		it("names the source and the age of the prices, the data and the recipe capture", function()
			local card = run()
			assert.are.same({ name = "Client tables (wago.tools)", build = "1.60.1.70959" }, card.sources[1])
			assert.are.same({ name = "Prices: TSM price file (eu, normal, Alliance)", age = 3 * 3600 },
				sourceNamed(card, "Prices: TSM price file (eu, normal, Alliance)"))
			assert.are.same({ name = "Profession window capture", age = 0 }, sourceNamed(card, "Profession window capture"))
			assert.is_nil(sourceNamed(card, "Client vendor prices"))
		end)

		it("carries TradeSkillMaster's credit when a price file was used", function()
			assert.are.same({ name = CREDIT, note = "Price file: eu, normal, Alliance" }, sourceNamed(run(), CREDIT))
		end)

		it("gives the TSM addon's prices no age, and no credit", function()
			prices.public = nil
			for _, e in ipairs(prices.items) do
				e.tsm.from = nil
				e.at = NOW - 60
			end
			local card = run()
			assert.are.same({ name = "Prices: tsm", note = "TSM's last update" }, sourceNamed(card, "Prices: tsm"))
			assert.is_nil(sourceNamed(card, CREDIT))
			assert.are.equal(3, #tableRows(card))
		end)

		it("names the client's vendor prices when a shown row is built on one", function()
			table.insert(snap.recipes.bySkillLine[1].known, { spell = 2737 }) -- Copper Mace needs Weak Flux
			prices.items[#prices.items + 1] = entry(2844, 5000)
			assert.are.same({ name = "Client vendor prices", note = "client price, vendor not confirmed" },
				sourceNamed(run(), "Client vendor prices"))
		end)

		it("names the region file when a figure of a shown row is from it", function()
			snap.recipes.bySkillLine[1].known = {}
			prices.items = { entry(2840, 100), entry(900100, 950) }
			recipe(990001, 900100, { { 2840, 1 } })
			local name = "Prices: TSM region file (eu)"
			assert.is_nil(sourceNamed(run(), name))
			-- the sale rate of the item is the region's
			prices.region = { { id = 900100, at = NOW - 5 * 3600, saleRate = 300 } }
			local card = run()
			assert.are.equal("sells (30%)", tableRows(card)[1][6])
			assert.are.same({ name = name, age = 5 * 3600 }, sourceNamed(card, name))
			assert.are.same({}, card.warnings)
		end)

		it("warns as the other price cards do when the price file or the region file is more than a day old", function()
			snap.recipes.bySkillLine[1].known = {}
			prices.items = { entry(2840, 100), entry(900100, 950) }
			recipe(990001, 900100, { { 2840, 1 } })
			prices.region = { { id = 900100, at = NOW - 3 * 86400, saleRate = 300 } }
			prices.items[1].at = NOW - 2 * 86400 -- the bar, a reagent
			local card = run()
			assert.are.same({
				"The prices of TradeSkillMaster's price file are 2d old: start the helper to update them.",
				"The region figures of TradeSkillMaster's price file are 3d old: start the helper to update them.",
			}, card.warnings)
			assert.are.same({ name = CREDIT, note = "Price file: eu, normal, Alliance" }, sourceNamed(card, CREDIT))
			-- the credit is the last source, after the card's own
			assert.are.equal(CREDIT, card.sources[#card.sources].name)
		end)

		it("names the oldest price it used", function()
			prices.items[1].at = NOW - 5 * 86400 -- Rough Stone, in the row of the sharpening stone
			local name = "Prices: TSM price file (eu, normal, Alliance)"
			assert.are.equal(5 * 86400, sourceNamed(run(), name).age)
			-- a row that is not shown does not count
			assert.are.equal(3 * 3600, sourceNamed(run({ limit = 1 }), name).age)
		end)

		it("has refs for the items it makes", function()
			local card = run()
			local _, map = helper.checkRefs(ns, card)
			assert.are.same({ type = "item", id = 2851, name = "Copper Chain Belt", quality = 2 },
				map["item:Copper Chain Belt"])
			assert.is_truthy(map["item:Runed Copper Belt"])
		end)

		it("has one action, a scan of the items of the rows shown, and nothing that crafts, buys or posts", function()
			local card = run()
			assert.are.equal(1, #card.actions)
			assert.are.equal("scan", card.actions[1].type)
			assert.are.same({ 2835, 2840, 2851, 2857, 2862 }, card.actions[1].data.items)
			-- nothing to scan, no action
			for _, e in ipairs(prices.items) do
				if e.id ~= 2835 and e.id ~= 2840 then
					e.unit, e.tsm.market, e.tsm.regionSale = 5, 5, nil
				end
			end
			assert.are.same({}, run().actions)
		end)

		it("gives the model the numbers of each row", function()
			local _, out = run()
			assert.are.same({ spell = 2661, name = "Copper Chain Belt", profession = "Blacksmithing", item = 2851,
				itemName = "Copper Chain Belt", qty = 1, cost = 600, suggested = 999, brings = 949, profit = 349, margin = 36,
				saleRate = 450, trend = "rising", group = "now", rule = "undercut", valueBasis = "market", low = 1000,
				lowSource = "tsm", lowAge = 3 * 3600 }, out.rows[1])
			assert.are.equal("uncertain", out.rows[3].group)
			-- an item that rarely sells keeps the realm's own usual price (11.10)
			assert.are.equal("market", out.rows[3].valueBasis)
			assert.are.same({ now = 2, notNow = 0, uncertain = 1 }, out.groups)
			assert.is_true(out.rows[3].rarely)
			assert.is_nil(out.rows[1].rarely)
			assert.are.equal(3, out.profitable)
			assert.are.same({ { skillLine = 164, name = "Blacksmithing", known = 6, at = NOW } }, out.professions)
			assert.are.same({}, out.unseen)
			assert.is_string(ns.Json.encode(out))
		end)
	end)

	describe("the work", function()
		-- 300 made-up recipes of eight reagents each, over 40 reagents; every third reagent is itself made.
		local function many()
			local known = snap.recipes.bySkillLine[1].known
			for i = 1, 40 do
				data.items[800000 + i] = { n = "Fixture reagent " .. i, sell = 1, buy = 4, vs = 1, q = 1 }
				prices.items[#prices.items + 1] = entry(800000 + i, 100 + i)
			end
			for i = 1, 300 do
				local reagents = {}
				for j = 1, 8 do
					reagents[j] = { 800000 + ((i * 7 + j * 3) % 40) + 1, j }
				end
				local item = i <= 13 and 800000 + i * 3 or 810000 + i
				data.professions[164].recipes[700000 + i] = { n = "Fixture recipe " .. i, y = 1, g = 2, k = 1, r = reagents,
					o = { item, 1 } }
				data.items[item] = data.items[item] or { n = "Fixture product " .. i, sell = 1, buy = 4, vs = 1, q = 1 }
				if i > 13 then
					prices.items[#prices.items + 1] = entry(item, 20000 + i * 10, { saleRate = 300 })
				end
				known[#known + 1] = { spell = 700000 + i }
			end
		end

		it("asks the price book once for each item, however many recipes use it", function()
			many()
			local asked, real = {}, ns.Prices.best
			ns.Prices.best = function(book, d, id, now)
				asked[id] = (asked[id] or 0) + 1
				return real(book, d, id, now)
			end
			local card, out = run()
			ns.Prices.best = real
			assert.are.equal(15, #section(card, "Sells now").table.rows)
			assert.is_true(out.profitable > 15)
			local items = 0
			for _, n in pairs(asked) do
				items = items + 1
				assert.are.equal(1, n)
			end
			assert.is_true(items >= 42) -- the two real reagents and the 40 made-up ones
		end)

		it("yields while it prices reagents, also when the recipes are few", function()
			-- one known recipe with 40 reagents
			local reagents = {}
			for i = 1, 40 do
				data.items[800000 + i] = { n = "Fixture reagent " .. i, sell = 1, buy = 4, vs = 1, q = 1 }
				prices.items[#prices.items + 1] = entry(800000 + i, 100 + i)
				reagents[i] = { 800000 + i, 1 }
			end
			data.professions[164].recipes[700001] = { n = "Fixture recipe", y = 1, g = 2, k = 1, r = reagents,
				o = { 810001, 1 } }
			data.items[810001] = { n = "Fixture product", sell = 1, buy = 4, vs = 1, q = 1 }
			prices.items[#prices.items + 1] = entry(810001, 90000)
			snap.recipes.bySkillLine[1].known = { { spell = 700001 } }
			local calls = 0
			local card = run(nil, { checkpoint = function()
				calls = calls + 1
			end })
			assert.are.equal(1, #section(card, "Sells now").table.rows)
			assert.is_true(calls >= 1)
		end)

		it("yields at the checkpoint, never under pcall, and still returns its card", function()
			many()
			local env
			ns, env = helper.loadAddon()
			local restore = helper.lua51Pcall(env)
			local calls = 0
			local c = helper.ctx(ns, { data = data, snapshot = snap, prices = prices, checkpoint = function()
				calls = calls + 1
				coroutine.yield(ns.Registry.YIELD)
			end })
			local co = coroutine.create(function()
				return ns.Registry.run(c, "craft_profit", ns.Json.object({}))
			end)
			local ok, card = coroutine.resume(co)
			local resumes = 0
			while ok and coroutine.status(co) == "suspended" do
				resumes = resumes + 1
				ok, card = coroutine.resume(co)
			end
			restore()
			assert.is_true(ok, tostring(card))
			assert.are.equal("price", card.kind)
			assert.are.equal("Craft to sell", card.title)
			assert.is_true(calls >= 10)
			assert.are.equal(calls, resumes)
		end)
	end)

	describe("Tools.priceItems", function()
		it("lists what the known recipes make and need, and asks the detail for what they make", function()
			local ids, detail = ns.Tools.priceItems(data, "craft_profit", ns.Json.object({}), snap)
			assert.are.same({ 2835, 2840, 2851, 2852, 2853, 2857, 2862, 3470 }, ids)
			assert.are.same({ 2851, 2852, 2853, 2857, 2862, 3470 }, detail)
		end)

		it("follows a reagent the character can make down to what that needs", function()
			snap.recipes.bySkillLine[1].known = { { spell = 3320 }, { spell = 3321 } }
			local ids, detail = ns.Tools.priceItems(data, "craft_profit", ns.Json.object({}), snap)
			-- the vest, its three reagents, and the Rough Stone a grinding stone is made of
			assert.are.same({ 774, 2835, 2840, 3470, 3471 }, ids)
			assert.are.same({ 3470, 3471 }, detail)
		end)

		it("follows a reagent another profession of the character makes, when one profession is asked for", function()
			-- Mining: ore smelts into the Copper Bar, the ore is made of dust, the dust of sand, the sand of grit;
			-- and a recipe nothing of Blacksmithing needs
			table.insert(snap.professions.list, { skillLine = 186, name = "Mining", skill = 60, max = 75 })
			local mining = data.professions[186].recipes
			mining[990100] = { n = "Fixture Smelt Copper", y = 1, g = 2, k = 1, r = { { 2770, 1 } }, o = { 2840, 1 } }
			mining[990101] = { n = "Fixture Ore", y = 1, g = 2, k = 1, r = { { 900401, 1 } }, o = { 2770, 1 } }
			mining[990102] = { n = "Fixture Dust", y = 1, g = 2, k = 1, r = { { 900402, 1 } }, o = { 900401, 1 } }
			mining[990103] = { n = "Fixture Sand", y = 1, g = 2, k = 1, r = { { 900403, 1 } }, o = { 900402, 1 } }
			mining[990104] = { n = "Fixture Other", y = 1, g = 2, k = 1, r = { { 900405, 1 } }, o = { 900404, 1 } }
			table.insert(snap.recipes.bySkillLine, { skillLine = 186, at = NOW, skill = 60, partial = false,
				known = { { spell = 990100 }, { spell = 990101 }, { spell = 990102 }, { spell = 990103 },
					{ spell = 990104 } } })
			local ids, detail = ns.Tools.priceItems(data, "craft_profit", ns.Json.object({ profession = "Blacksmithing" }),
				snap)
			-- the bar's ore, the ore's dust and the dust's sand: three steps, as deep as the cost looks. Not the grit
			-- under them, and nothing of the recipe Blacksmithing does not need
			assert.are.same({ 2770, 2835, 2840, 2851, 2852, 2853, 2857, 2862, 3470, 900401, 900402 }, ids)
			-- the detail is for what the asked profession makes: not for the bar, which Mining makes
			assert.are.same({ 2851, 2852, 2853, 2857, 2862, 3470 }, detail)
			-- and the card asks no price the list does not hold
			local listed, asked, real = {}, {}, ns.Prices.best
			for _, id in ipairs(ids) do
				listed[id] = true
			end
			ns.Prices.best = function(book, d, id, now)
				asked[#asked + 1] = id
				return real(book, d, id, now)
			end
			run({ profession = "Blacksmithing" })
			ns.Prices.best = real
			assert.is_true(#asked > 0)
			for _, id in ipairs(asked) do
				assert.is_true(listed[id], "asked and not listed: " .. id)
			end
		end)

		it("keeps to one profession when asked, and lists nothing without a snapshot or for a name it does not know",
			function()
				assert.are.equal(8, #ns.Tools.priceItems(data, "craft_profit", ns.Json.object({ profession = "BLACKSMITHING" }),
					snap))
				local ids, detail = ns.Tools.priceItems(data, "craft_profit", ns.Json.object({ profession = "Tailoring" }), snap)
				assert.are.same({}, ids)
				assert.are.same({}, detail)
				assert.are.same({}, (ns.Tools.priceItems(data, "craft_profit", ns.Json.object({ profession = "Cheese" }), snap)))
				assert.are.same({}, (ns.Tools.priceItems(data, "craft_profit", ns.Json.object({}))))
			end)
	end)
end)
