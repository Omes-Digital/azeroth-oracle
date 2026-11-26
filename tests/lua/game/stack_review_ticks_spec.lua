local S = require("tests.lua.stub.support")

-- C10 of the fix pass after the review of the whole stack: a tick key uses the whole row, so a replan that uses
-- another recipe for the same skill range shows unticked; ticks kept under the old key are dropped once.

-- A profession plan whose Steps rows start with the skill range, as Profession.lua shapes them (11.3).
local function plan(w, recipe)
	local Json = w.ns.Json
	local card = w.ns.Cards.new({ now = S.NOW }, "profession", "Blacksmithing 95 to 100")
	card.sections[1] = { heading = "Steps", columns = Json.array({
		{ heading = "Lowest gold", table = { columns = Json.array({ "Skill", "Recipe", "Crafts" }),
			rows = Json.array({ { "95-100", recipe, "5" } }) } },
		{ heading = "Fewest crafts", table = { columns = Json.array({ "Skill", "Recipe", "Crafts" }),
			rows = Json.array({ { "95-100", "Copper Bracers", "4" } }) } },
	}) }
	card.sources[1] = { name = "Test" }
	return w.ns.UI.Window.addCard(card, { show = true })
end

describe("C10: tick keys over the whole row", function()
	it("a replan with another recipe for the same range shows unticked", function()
		local w = S.login()
		local Window = w.ns.UI.Window
		plan(w, "Rough Sharpening Stone")
		w:click(Window.ticks()[1])
		assert.is_true(Window.ticks()[1]:GetChecked())
		plan(w, "Copper Chain Belt")
		assert.is_false(Window.ticks()[1]:GetChecked())
		plan(w, "Rough Sharpening Stone")
		assert.is_true(Window.ticks()[1]:GetChecked())
	end)

	it("drops the ticks kept under the old key once, silently, and keeps the new ones", function()
		local w = S.login()
		local Feel = w.ns.UI.Feel
		local key = w.ns.Snapshot.key()
		local card = { kind = "profession", title = "Blacksmithing 95 to 100" }
		local old = Feel.tickKey(card, "Steps/Lowest gold", "95-100")
		w.ns.Snapshot.chars(key, true).ticks = { old }
		local lines = #w.printed
		plan(w, "Rough Sharpening Stone")
		assert.are.equal(lines, #w.printed, "silently")
		assert.is_false(w.ns.UI.Window.ticks()[1]:GetChecked())
		assert.is_nil(S.db(w).chars[key].ticks, "the old keys are gone")
		assert.are.equal(2, S.db(w).chars[key].tickKeys)
		assert.is_false(Feel.ticked(old))
		w:click(w.ns.UI.Window.ticks()[1])
		local kept = S.db(w).chars[key].ticks
		assert.are.equal(1, #kept)
		local again = S.login(nil, S.db(w))
		plan(again, "Rough Sharpening Stone")
		assert.is_true(again.ns.UI.Window.ticks()[1]:GetChecked(), "a tick under the new key is kept")
		assert.are.same(kept, S.db(again).chars[key].ticks)
	end)
end)
