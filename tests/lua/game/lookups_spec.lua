local S = require("tests.lua.stub.support")

-- The lookups of a model's answer (9.8, 5.1 `lookups`): the game shows the model's card, then runs each lookup
-- again itself, with its live data and buttons, one after another, and puts their cards behind the answer.

describe("Lookups of an answer (9.8)", function()
	local w, calls

	before_each(function()
		w = S.login()
		calls = {}
		S.simpleTool(w, "first_tool", "First lookup", calls)
		S.tool(w, "second_tool", function(ctx, args)
			calls[#calls + 1] = { ctx = ctx, args = args }
			for _ = 1, 30 do
				ctx.checkpoint()
			end
			local card = w.ns.Cards.new(ctx, "whatnext", "Second lookup")
			card.sections[1] = { lines = w.ns.Json.array({ "done" }) }
			card.sources[1] = { name = "Test" }
			return card, {}
		end, { { name = "count", type = "integer", description = "a number", minimum = 1, maximum = 9 } })
	end)

	local function paste(lookups)
		local text = S.answerText(w, { answerId = "answer-look", cards = { S.card(w, "The model's answer") },
			lookups = lookups })
		local _, payload = w.ns.Codec.decode(text, "cards")
		return w.ns.Ask.acceptAnswer(payload, "paste")
	end

	it("shows the model's card first, then the lookups' cards built in the game, in order", function()
		w.profileStep = 10 -- every checkpoint yields, so the second lookup takes frames
		paste({ { tool = "first_tool", args = w.ns.Json.object({}) }, { tool = "second_tool", args = { count = 2 } } })
		w:run(1000)
		assert.are.same({ "The model's answer", "First lookup", "Second lookup" }, S.titles(w))
		assert.are.equal(1, w.ns.UI.Window.page(), "the window stays on the answer")
		assert.are.equal(2, #calls)
		assert.are.equal(2, calls[2].args.count)
		assert.are.equal("game", calls[1].ctx.host, "run by the game, with its own ctx")
	end)

	it("runs one lookup at a time", function()
		w.profileStep = 10
		local seen = {}
		S.tool(w, "third_tool", function(ctx)
			seen.secondDone = #calls >= 2
			return w.ns.Cards.new(ctx, "whatnext", "Third"), {}
		end)
		paste({ { tool = "second_tool", args = { count = 1 } }, { tool = "first_tool", args = w.ns.Json.object({}) },
			{ tool = "third_tool", args = w.ns.Json.object({}) } })
		w:run(1000)
		assert.is_true(seen.secondDone)
		assert.is_false(w.ns.Runner.busy())
	end)

	it("leaves out a lookup the game has no tool for, or whose args its tool refuses, and the answer says so", function()
		paste({ { tool = "no_such_tool", args = w.ns.Json.object({}) }, { tool = "second_tool", args = { count = 99 } },
			{ tool = "first_tool", args = w.ns.Json.object({}) } })
		w:run(1000)
		assert.are.same({ "The model's answer", "First lookup" }, S.titles(w))
		assert.is_true(S.contains(w.ns.UI.Window.cards()[1].warnings,
			"2 of the answer's lookups could not run in the game."))
	end)

	it("an answer without lookups runs nothing", function()
		paste(nil)
		w:run(100)
		assert.are.same({ "The model's answer" }, S.titles(w))
		assert.are.equal(0, #calls)
	end)

	it("a lookup card keeps the buttons the game gives it, which a card from outside loses", function()
		S.tool(w, "button_tool", function(ctx)
			local card = w.ns.Cards.new(ctx, "lookup", "With a button")
			card.sections[1] = { lines = w.ns.Json.array({ "x" }) }
			card.sources[1] = { name = "Test" }
			card.actions[1] = { type = "fill", label = "Try this", data = { text = "how much is Copper Bar" } }
			return card, {}
		end)
		paste({ { tool = "button_tool", args = w.ns.Json.object({}) } })
		w:run(100)
		local card = w.ns.UI.Window.cards()[2]
		assert.are.equal("With a button", card.title)
		assert.are.equal("fill", card.actions[1].type)
	end)

	it("in combat the lookups do not run, and the answer says so", function()
		w.state.combat = true
		paste({ { tool = "first_tool", args = w.ns.Json.object({}) } })
		w:run(100)
		assert.are.same({ "The model's answer" }, S.titles(w))
		assert.is_true(S.contains(w.ns.UI.Window.cards()[1].warnings,
			"The game's own cards for this answer were not built: you were in combat. Paste the answer again after."))
	end)
end)
