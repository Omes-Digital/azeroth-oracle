local helper = require("tests.lua.helper")

-- Contract 11.1: the credit for a price file belongs to the card that showed one of its figures. Registry.run
-- forgets what the tool before it used (Prices.resetUse), so a later card of the same book that showed none
-- carries no credit. Every figure here is made up.
describe("the credit line does not carry over to the next card", function()
	local ns, data
	local NOW = helper.NOW
	local CREDIT = "Pricing data from TradeSkillMaster (tradeskillmaster.com)"

	before_each(function()
		ns = helper.loadAddon()
		data = helper.dataMini()
	end)

	local function credit(card)
		for _, s in ipairs(card.sources) do
			if s.name == CREDIT then
				return s
			end
		end
	end

	local function run(ctx, name, args)
		local card = ns.Registry.run(ctx, name, ns.Json.object(args))
		local ok, errors = ns.Cards.validate(card)
		assert(ok, errors and errors[1] and (errors[1].path .. ": " .. errors[1].message))
		return card
	end

	it("one book, three tools in a row: only the card that showed a file's figure is credited", function()
		local book = { v = 1, at = NOW, public = { region = "eu", realm = "normal", faction = "Horde" }, items = {
			{ id = 2841, source = "tsm", unit = 300, at = NOW - 3600, basis = "min", tsm = { from = "public" } },
			{ id = 2840, source = "scan", unit = 90, at = NOW - 60, qty = 5 },
		} }
		local snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
		local ctx = helper.ctx(ns, { data = data, prices = book, snapshot = snap })

		local first = run(ctx, "price_check", { items = { "2841" } })
		assert.are.same({ name = CREDIT, note = "Price file: eu, normal, Horde" }, credit(first))
		assert.is_true(ns.Prices.fileUsed(book))

		-- the same context and the same book: a scan price only
		local second = run(ctx, "price_check", { items = { "2840" } })
		assert.are.equal("scan", second.sections[1].table.rows[1][3])
		assert.is_nil(credit(second))
		assert.is_false(ns.Prices.fileUsed(book))

		run(ctx, "price_check", { items = { "2841" } })
		local third = run(ctx, "character_snapshot", {})
		assert.is_nil(credit(third)) -- a card without a price
		assert.is_not_nil(credit(run(ctx, "price_check", { items = { "2841", "2840" } })))
	end)
end)
