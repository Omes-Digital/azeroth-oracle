local helper = require("tests.lua.helper")

-- Contract 11.8 with the snapshot part `bank` (5.2): "Items the guide counts on" counts what the bank held when the
-- player last opened it. Without the part every text stays as it was (tests/lua/planner/guide_spec.lua). The
-- synthetic snapshot's bags hold 12 Rough Stone (2835), 40 Copper Bar (2840) and 8 Bronze Bar (2841).
describe("Guide.check with a bank part", function()
	local ns, data, snap

	before_each(function()
		ns = helper.loadAddon()
		data = helper.dataMini()
		snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
		snap.bank = { at = helper.NOW - 7200, items = ns.Json.array({ { id = 2836, count = 1 }, { id = 2841, count = 10 } }) }
	end)

	local function guide(steps)
		local g = { at = helper.NOW - 120, name = "Fixture Guide 20-30", current = 1, total = #steps,
			steps = ns.Json.array({}), flights = ns.Json.array({}), accountDone = ns.Json.array({}) }
		for i, s in ipairs(steps) do
			local els = ns.Json.array({})
			for j, el in ipairs(s) do
				els[j] = el
			end
			g.steps[i] = { i = i, shown = true, skipped = false, done = false, els = els }
		end
		return g
	end

	local function run(g)
		snap.guide = g
		local card, out = ns.Guide.check(helper.ctx(ns, { data = data, snapshot = snap }), {})
		local ok, errors = ns.Cards.validate(card)
		assert.is_true(ok, errors[1] and (errors[1].path .. " " .. errors[1].message))
		return card, out
	end

	local function items(card)
		for _, s in ipairs(card.sections) do
			if s.heading == "Items the guide counts on" then
				return s
			end
		end
	end

	local STEPS = {
		{ { t = "bankwithdraw", item = 2836 } }, -- none in the bags, 1 in the bank
		{ { t = "collect", item = 2841, qty = 18, bank = true } }, -- 8 in the bags and 10 in the bank
		{ { t = "collect", item = 2841, qty = 20, bank = true } }, -- two short
		{ { t = "collect", item = 2589, bank = true } }, -- in neither
		{ { t = "bankwithdraw", item = 2589 } }, -- not in the bank
	}

	it("counts what the bank held and lists only what bags and bank together lack", function()
		local card, out = run(guide(STEPS))
		local s = items(card)
		assert.are.same({ "Step", "Item", "Needs", "In bags", "In bank" }, s.table.columns)
		assert.are.same({
			{ "3", "Bronze Bar", "20", "8", "10" },
			{ "4", "Linen Cloth", "1", "0", "0" },
			{ "5", "Linen Cloth", "from the bank", "0", "0" },
		}, s.table.rows)
		assert.are.same({ "Your bank is counted as you last opened it, 2h ago. What you put in or took out since is not." },
			s.lines)
		assert.are.equal(3, out.items)
	end)

	it("says in the standing warning and the source that the bank is counted, and how old it is", function()
		local card = run(guide(STEPS))
		assert.are.equal("This check reads your active RestedXP guide only, from your current step on. Your bank is "
			.. "counted as you last opened it, 2h ago.", card.warnings[1])
		assert.are.equal("Level, quest log, finished quests, bags and bank", card.sources[3].note)
	end)

	it("says so when bags and bank hold everything", function()
		local card, out = run(guide({ STEPS[1], STEPS[2] }))
		assert.is_nil(items(card).table)
		assert.are.same({ "Your bags and your bank, as you last opened it 2h ago, hold everything the guide takes from "
			.. "the bank." }, items(card).lines)
		assert.are.equal(0, out.items)
	end)

	it("says that an item may be missed when the bank list was cut", function()
		snap.bank.truncated = true
		local card = run(guide(STEPS))
		assert.are.same({ "Your bank is counted as you last opened it, 2h ago. What you put in or took out since is not. "
			.. "The bank list was cut at a limit, so an item may be in the bank without being counted." },
			items(card).lines)
	end)

	-- `late` (5.2, 9.3): the bank closed while a read still waited, so its last change is not counted.
	it("says that the count may be off when the bank changed as it was closed", function()
		snap.bank.late = true
		local card = run(guide(STEPS))
		assert.are.same({ "Your bank is counted as you last opened it, 2h ago. What you put in or took out since is not. "
			.. "Your bank changed as you closed it and that change was not read, so the count may be off: open your "
			.. "bank again." }, items(card).lines)
		assert.are.equal("This check reads your active RestedXP guide only, from your current step on. Your bank is "
			.. "counted as you last opened it, 2h ago. It changed as you closed it, so the count may be off.",
			card.warnings[1])
		card = run(guide({ STEPS[1], STEPS[2] }))
		assert.are.same({ "Your bags and your bank, as you last opened it 2h ago, hold everything the guide takes from "
			.. "the bank. Your bank changed as you closed it and that change was not read, so the count may be off: "
			.. "open your bank again." }, items(card).lines)
	end)

	it("says both when the list was cut and the bank changed as it was closed", function()
		snap.bank.truncated, snap.bank.late = true, true
		local line = items(run(guide(STEPS))).lines[1]
		assert.is_truthy(line:find("The bank list was cut at a limit", 1, true))
		assert.is_truthy(line:find("so the count may be off: open your bank again.", 1, true))
	end)

	it("says nothing of it when the flag is not true", function()
		snap.bank.late = false
		local card = run(guide(STEPS))
		assert.are.same({ "Your bank is counted as you last opened it, 2h ago. What you put in or took out since is not." },
			items(card).lines)
	end)

	it("does not count the mail or the guild bank", function()
		snap.bank.items = ns.Json.array({})
		snap.mail = { at = helper.NOW, mails = 1, money = 0, items = ns.Json.array({ { id = 2841, count = 50 } }) }
		snap.guildBank = { at = helper.NOW, tabs = ns.Json.array({ { tab = 1, at = helper.NOW,
			items = ns.Json.array({ { id = 2841, count = 50 } }) } }) }
		local card = run(guide({ STEPS[3] }))
		assert.are.same({ { "1", "Bronze Bar", "20", "8", "0" } }, items(card).table.rows)
	end)

	it("treats a bank part without a usable age as no bank part", function()
		snap.bank.at = "yesterday"
		local card = run(guide(STEPS))
		assert.are.same({ "Step", "Item", "Needs", "In bags" }, items(card).table.columns)
		assert.are.equal("This check reads your active RestedXP guide only, from your current step on. Your bank is "
			.. "not read.", card.warnings[1])
		assert.are.equal("Level, quest log, finished quests and bags", card.sources[3].note)
	end)

	it("the same data comes back whether the bank is counted or not", function()
		local _, with = run(guide({ STEPS[3] }))
		snap.bank = nil
		local _, without = run(guide({ STEPS[3] }))
		assert.are.same(without, with)
	end)
end)
