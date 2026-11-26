local S = require("tests.lua.stub.support")

-- Tick boxes on the steps of a plan (9.8): kept per character in the saved variables, bounded, never sent.

-- A profession plan as the planner shapes it (11.3), with made-up steps: the stub character has no prices.
local function plan(w, tool)
	if tool then
		S.run(w, tool)
		w:run(500)
		return w.ns.UI.Window.cards()[1]
	end
	local Json = w.ns.Json
	local card = w.ns.Cards.new({ now = S.NOW }, "profession", "Blacksmithing 95 to 100")
	local function steps(rows)
		return { columns = Json.array({ "Craft", "Times", "Cost" }), rows = Json.array(rows) }
	end
	card.sections[1] = { heading = "Steps", columns = Json.array({
		{ heading = "Lowest gold", table = steps({ { "Rough Sharpening Stone", "5", "40c" },
			{ "Copper Chain Belt", "3", "2s 10c" } }) },
		{ heading = "Fewest crafts", table = steps({ { "Copper Chain Belt", "4", "2s 80c" } }) },
	}) }
	card.sections[2] = { heading = "Shopping list", columns = Json.array({
		{ heading = "Lowest gold", table = steps({ { "Copper Bar", "12", "5s 40c" } }) },
		{ heading = "Fewest crafts", table = steps({ { "Copper Bar", "16", "7s 20c" } }) },
	}) }
	card.sections[3] = { heading = "Notes", lines = Json.array({ "Prices are made up." }) }
	card.sources[1] = { name = "Test" }
	return w.ns.UI.Window.addCard(card, { show = true })
end

local function stepRows(card)
	local n = 0
	for _, section in ipairs(card.sections) do
		if section.heading == "Steps" then
			for _, column in ipairs(section.columns or {}) do
				n = n + #column.table.rows
			end
		end
	end
	return n
end

describe("tick boxes on steps (9.8)", function()
	it("every step row of a profession plan has one, and nothing else has", function()
		local w = S.login()
		local Window = w.ns.UI.Window
		local card = plan(w)
		assert.are.equal("profession", card.kind)
		local boxes = Window.ticks()
		assert.are.equal(3, stepRows(card))
		assert.are.equal(3, #boxes, "the steps have a box each, the shopping list and the notes have none")
		for _, box in ipairs(boxes) do
			assert.are.equal("CheckButton", box:GetObjectType())
			assert.is_false(box:GetChecked())
		end
		w:click(w:findButton("Help"))
		assert.are.same({}, Window.ticks())
		plan(w, "character_snapshot")
		assert.are.same({}, Window.ticks())
	end)

	it("a tick is saved for the character, survives a redraw and a new login, and comes off again", function()
		local w = S.login()
		local Window = w.ns.UI.Window
		plan(w)
		local key = w.ns.Snapshot.key()
		w:click(Window.ticks()[1])
		local saved = S.db(w).chars[key].ticks
		assert.are.equal(1, #saved)
		assert.is_string(saved[1])
		assert.is_true(#saved[1] <= 40)
		assert.are.same({ 856 }, w.sounds)
		Window.refresh()
		assert.is_true(Window.ticks()[1]:GetChecked())
		assert.is_false(Window.ticks()[2]:GetChecked())
		assert.is_true(Window.ticks()[1].row:GetAlpha() < 1, "a step that is done is drawn fainter")
		-- the next session asks again: the same step is still ticked
		local again = S.login(nil, S.db(w))
		plan(again)
		assert.is_true(again.ns.UI.Window.ticks()[1]:GetChecked())
		again:click(again.ns.UI.Window.ticks()[1])
		assert.are.same({}, S.db(again).chars[key].ticks)
		assert.is_false(again.ns.UI.Window.ticks()[1]:GetChecked())
		-- another character of the account has its own ticks
		w:click(Window.ticks()[2])
		local other = S.login(nil, S.db(w))
		other.state.name = "Otherchar"
		plan(other)
		for _, box in ipairs(other.ns.UI.Window.ticks()) do
			assert.is_false(box:GetChecked())
		end
	end)

	it("keeps at most 300, the oldest first to go, and reads a spoilt list as empty", function()
		local w = S.login()
		local Feel = w.ns.UI.Feel
		for i = 1, 305 do
			Feel.setTick("k" .. i, true)
		end
		local saved = S.db(w).chars[w.ns.Snapshot.key()].ticks
		assert.are.equal(300, #saved)
		assert.are.equal(300, Feel.MAX_TICKS)
		assert.is_false(Feel.ticked("k5"))
		assert.is_true(Feel.ticked("k6"))
		assert.is_true(Feel.ticked("k305"))
		Feel.setTick("k305", true)
		assert.are.equal(300, #saved, "a tick is stored once")
		S.db(w).chars[w.ns.Snapshot.key()].ticks = "spoilt"
		assert.is_false(Feel.ticked("k6"))
		Feel.setTick("k6", true)
		assert.are.same({ "k6" }, S.db(w).chars[w.ns.Snapshot.key()].ticks)
		-- a key is short whatever the card says
		local key = Feel.tickKey({ kind = "profession", title = string.rep("x", 120) }, "Steps", string.rep("y", 120))
		assert.is_true(#key <= 40)
		assert.are_not.equal(key, Feel.tickKey({ kind = "profession", title = "Other" }, "Steps", string.rep("y", 120)))
	end)

	it("the rows and lines of a what-next card have them too", function()
		local w = S.login()
		local card = plan(w, "what_next")
		assert.are.equal("whatnext", card.kind)
		local expected = 0
		for _, section in ipairs(card.sections) do
			if section.table then
				expected = expected + #section.table.rows
			elseif section.heading == "Turn in" then
				expected = expected + #section.lines
			end
		end
		assert.is_true(expected >= 1)
		assert.are.equal(expected, #w.ns.UI.Window.ticks())
	end)

	it("is never sent: no snapshot, no saved text and no question holds a tick", function()
		local w = S.login()
		plan(w)
		w:click(w.ns.UI.Window.ticks()[1])
		local key = w.ns.Snapshot.key()
		local tick = S.db(w).chars[key].ticks[1]
		local snap = w.ns.Snapshot.build({})
		assert.is_nil(snap.ticks)
		local function holds(value, depth)
			if type(value) == "string" then
				return value:find(tick, 1, true) ~= nil
			elseif type(value) == "table" and depth < 8 then
				for k, v in pairs(value) do
					if holds(k, depth + 1) or holds(v, depth + 1) then
						return true
					end
				end
			end
			return false
		end
		assert.is_false(holds(snap, 0))
		w.ns.Snapshot.save({ fresh = true })
		local _, saved = w.ns.Codec.decode(S.db(w).snapshots[key], "snap")
		assert.is_false(holds(saved, 0))
		assert.is_nil(saved.ticks)
		w:slash("ask what now")
		w:click(S.cardButton(w, "Ask"))
		local _, sent = w.ns.Codec.decode(S.db(w).pending.snapshot, "snap")
		assert.is_false(holds(sent, 0))
		assert.is_false(holds(w.ns.Parts.about(snap, key) or {}, 0))
	end)
end)
