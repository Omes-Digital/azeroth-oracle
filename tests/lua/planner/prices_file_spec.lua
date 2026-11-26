local helper = require("tests.lua.helper")

-- Contract 11.1, prices from TradeSkillMaster's public price files (5.3: a `tsm` entry whose `tsm.from` is
-- "public", the `region` rows and `public`, the name of the realm file). Their time is a real data time, so a card
-- shows an age for them, names the file and carries TradeSkillMaster's credit line. Every figure here is made up.
describe("Prices from a price file", function()
	local ns, data, Prices
	local NOW = helper.NOW
	local CREDIT = "Pricing data from TradeSkillMaster (tradeskillmaster.com)"

	before_each(function()
		ns = helper.loadAddon()
		data = helper.dataMini()
		Prices = ns.Prices
	end)

	local function fileEntry(id, unit, at)
		return { id = id, source = "tsm", unit = unit, at = at or NOW - 3 * 3600, basis = "min",
			tsm = { from = "public", market = unit + 10 } }
	end

	local function book(items, extra)
		local b = { v = 1, at = NOW, items = items, public = { region = "eu", realm = "normal", faction = "Horde" } }
		for k, v in pairs(extra or {}) do
			b[k] = v
		end
		return b
	end

	local function sourceNamed(card, name)
		for _, s in ipairs(card.sources) do
			if s.name == name then
				return s
			end
		end
	end

	it("tells an entry from a file by tsm.from", function()
		assert.is_true(Prices.fromFile(fileEntry(2840, 50)))
		assert.is_false(Prices.fromFile({ id = 2840, source = "tsm", unit = 50, at = NOW, tsm = { market = 60 } }))
		assert.is_false(Prices.fromFile({ id = 2840, source = "tsm", unit = 50, at = NOW, tsm = { from = "addon" } }))
		assert.is_false(Prices.fromFile({ id = 2840, source = "tsm", unit = 50, at = NOW }))
		assert.is_false(Prices.fromFile({ id = 2840, source = "scan", unit = 50, at = NOW, tsm = { from = "public" } }))
		assert.is_false(Prices.fromFile(nil))
	end)

	it("keeps the file's prices apart from the TSM addon's when ages are collected per source", function()
		assert.are.equal("tsm file", Prices.FILE)
		assert.are.equal("tsm file", Prices.sourceKey(fileEntry(2840, 50)))
		assert.are.equal("tsm", Prices.sourceKey({ id = 2840, source = "tsm", unit = 50, at = NOW }))
		assert.are.equal("scan", Prices.sourceKey({ id = 2840, source = "scan", unit = 50, at = NOW }))
	end)

	it("shows the real age of a file's price, and still no age for the TSM addon's", function()
		local b = book({ fileEntry(2841, 300, NOW - 3 * 3600) })
		local e = Prices.best(b, data, 2841, NOW)
		assert.are.equal("tsm", e.source)
		assert.are.equal(3 * 3600, e.age)
		assert.are.equal("3h", Prices.ageText(e, data))
		local addon = Prices.best({ v = 1, at = NOW, items = {
			{ id = 2841, source = "tsm", unit = 300, at = NOW - 3 * 3600, basis = "min" } } }, data, 2841, NOW)
		assert.are.equal("TSM's last update, asked 3h ago", Prices.ageText(addon, data))
	end)

	it("names the file: region, realm type, faction", function()
		assert.are.equal("eu, normal, Horde", Prices.fileLabel(book({})))
		assert.is_nil(Prices.fileLabel({ v = 1, at = NOW, items = {} }))
		assert.is_nil(Prices.fileLabel(nil))
		assert.is_nil(Prices.fileLabel({ public = { region = "eu", realm = 7, faction = "Horde" } }))
	end)

	it("gives the card source of a file an age and the file's name, never the TSM note", function()
		local b = book({})
		assert.are.same({ name = "Prices: TSM price file (eu, normal, Horde)", age = 10800 },
			Prices.cardSource("Prices: ", "tsm file", 10800, b))
		assert.are.same({ name = "Prices: TSM price file", age = 10800 }, Prices.cardSource("Prices: ", "tsm file", 10800))
		-- the addon's source is as it was
		assert.are.same({ name = "Prices: tsm", note = "TSM's last update" }, Prices.cardSource("Prices: ", "tsm", 60, b))
	end)

	it("finds a region row by item id", function()
		local b = book({}, { region = {
			{ id = 2835, at = NOW - 86400, regionSale = 40, saleRate = 20 },
			{ id = 2841, at = NOW - 86400, regionMarket = 70, soldPerDay = 12000 },
		} })
		assert.are.equal(40, Prices.regionRow(b, 2835).regionSale)
		assert.are.equal(12000, Prices.regionRow(b, 2841).soldPerDay)
		assert.is_nil(Prices.regionRow(b, 2840))
		assert.is_nil(Prices.regionRow(book({}), 2835))
		assert.is_nil(Prices.regionRow(nil, 2835))
		-- a row that is no table, or has no whole id, is passed over
		assert.is_nil(Prices.regionRow(book({}, { region = { "x", { id = "2835" } } }), 2835))
	end)

	describe("the credit line", function()
		it("is one card source, with the file's name as its note", function()
			assert.are.equal(CREDIT, Prices.CREDIT)
			assert.are.same({ name = CREDIT, note = "Price file: eu, normal, Horde" }, Prices.creditSource(book({})))
			assert.are.same({ name = CREDIT }, Prices.creditSource({ v = 1, at = NOW, items = {} }))
		end)

		it("is added once to a card after a file's figure was handed out", function()
			local b = book({ fileEntry(2841, 300) })
			local card = { sources = { { name = "Client tables" } } }
			Prices.resetUse(b)
			assert.is_false(Prices.fileUsed(b))
			Prices.addCredit(b, card)
			assert.are.equal(1, #card.sources)
			Prices.best(b, data, 2841, NOW)
			assert.is_true(Prices.fileUsed(b))
			Prices.addCredit(b, card)
			Prices.addCredit(b, card)
			assert.are.equal(2, #card.sources)
			assert.are.equal(CREDIT, card.sources[2].name)
			Prices.resetUse(b)
			assert.is_false(Prices.fileUsed(b))
		end)

		it("counts the entries of an item and a region row as handed out, and nothing of the addon or a scan", function()
			local b = book({ fileEntry(2841, 300), { id = 2840, source = "scan", unit = 5, at = NOW },
				{ id = 2835, source = "tsm", unit = 9, at = NOW, basis = "min" } },
				{ region = { { id = 2836, at = NOW, regionSale = 4 } } })
			Prices.resetUse(b)
			Prices.best(b, data, 2840, NOW)
			Prices.best(b, data, 2835, NOW)
			Prices.entries(b, 2835)
			Prices.table(b, data, { 2840, 2835 }, NOW)
			assert.is_false(Prices.fileUsed(b))
			Prices.entries(b, 2841)
			assert.is_true(Prices.fileUsed(b))
			Prices.resetUse(b)
			Prices.table(b, data, { 2841 }, NOW)
			assert.is_true(Prices.fileUsed(b))
			Prices.resetUse(b)
			Prices.regionRow(b, 2836)
			assert.is_true(Prices.fileUsed(b))
		end)

		it("does nothing without a book or a card", function()
			Prices.resetUse(nil)
			assert.is_false(Prices.fileUsed(nil))
			Prices.addCredit(nil, { sources = {} })
			Prices.addCredit(book({}), nil)
		end)
	end)

	describe("on the cards", function()
		local function run(name, args, prices, snapshot)
			local c = helper.ctx(ns, { data = data, prices = prices, snapshot = snapshot })
			local card, out = ns.Registry.run(c, name, ns.Json.object(args))
			local ok, errors = ns.Cards.validate(card)
			assert(ok, errors and errors[1] and (errors[1].path .. ": " .. errors[1].message))
			return card, out
		end

		it("price_check shows the real age, names the file and carries the credit", function()
			local b = book({ fileEntry(2841, 300, NOW - 3 * 3600) })
			local card, out = run("price_check", { items = { "2841" } }, b)
			local row = card.sections[1].table.rows[1]
			assert.are.equal("tsm", row[3])
			assert.are.equal("3h", row[4])
			assert.are.same({ name = "Price book: TSM price file (eu, normal, Horde)", age = 10800 },
				sourceNamed(card, "Price book: TSM price file (eu, normal, Horde)"))
			assert.are.same({ name = CREDIT, note = "Price file: eu, normal, Horde" }, sourceNamed(card, CREDIT))
			assert.is_nil(sourceNamed(card, "Price book: tsm"))
			assert.are.equal("public", out.items[1].from)
			assert.are.equal(10800, out.items[1].age)
		end)

		it("price_check carries no credit for the TSM addon's prices, a scan or a vendor price", function()
			local b = { v = 1, at = NOW, items = {
				{ id = 2841, source = "tsm", unit = 300, at = NOW - 60, basis = "min" },
				{ id = 2840, source = "scan", unit = 90, at = NOW - 60, qty = 5 },
			} }
			local card, out = run("price_check", { items = { "2841", "2840" } }, b)
			assert.is_nil(sourceNamed(card, CREDIT))
			assert.are.same({ name = "Price book: tsm", note = "TSM's last update" }, sourceNamed(card, "Price book: tsm"))
			assert.is_nil(out.items[1].from)
			assert.is_nil(out.items[2].from)
		end)

		it("price_check keeps a scan first: the file's price is not shown and no credit is due", function()
			local b = book({ { id = 2841, source = "scan", unit = 310, at = NOW - 60, qty = 5 }, fileEntry(2841, 300) })
			local card = run("price_check", { items = { "2841" } }, b)
			assert.are.equal("scan", card.sections[1].table.rows[1][3])
			assert.is_nil(sourceNamed(card, "Price book: TSM price file (eu, normal, Horde)"))
		end)

		it("the profession plan names the file with its age and carries the credit", function()
			local snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
			local ids = ns.Tools.priceItems(data, "profession_plan", { profession = "Blacksmithing", target = 145, from = 95 })
			assert.is_true(#ids > 0)
			local items = {}
			for _, id in ipairs(ids) do
				items[#items + 1] = fileEntry(id, 2, NOW - 7200)
			end
			local b = book(items)
			local card = run("profession_plan", { profession = "Blacksmithing" }, b, snap)
			assert.are.equal("profession", card.kind)
			assert.are.same({ name = "Prices: TSM price file (eu, normal, Horde)", age = 7200 },
				sourceNamed(card, "Prices: TSM price file (eu, normal, Horde)"))
			assert.is_nil(sourceNamed(card, "Prices: tsm"))
			assert.are.same({ name = CREDIT, note = "Price file: eu, normal, Horde" }, sourceNamed(card, CREDIT))
		end)

		it("a card that showed no price carries no credit, whatever the book holds", function()
			local snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
			local card = run("character_snapshot", {}, book({ fileEntry(2841, 300) }), snap)
			assert.is_nil(sourceNamed(card, CREDIT))
		end)
	end)
end)
