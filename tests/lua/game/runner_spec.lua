local S = require("tests.lua.stub.support")

-- The runner (9.6): a tool that yields many times finishes across simulated frames; in combat nothing runs.

describe("Runner", function()
	local w

	before_each(function()
		w = S.login()
	end)

	local function yieldingTool(times, seen)
		S.tool(w, "slow_tool", function(ctx)
			for i = 1, times do
				ctx.checkpoint()
				seen.steps = i
			end
			local card = w.ns.Cards.new(ctx, "whatnext", "Slow result")
			card.sections[1] = { lines = w.ns.Json.array({ "done" }) }
			card.sources[1] = { name = "Test" }
			return card, {}
		end)
	end

	it("a tool that yields many times completes across simulated frames", function()
		local seen = {}
		yieldingTool(40, seen)
		w.profileStep = 10 -- every debugprofilestop call costs 10 ms, so every checkpoint yields
		assert.is_true(w.ns.Runner.run("slow_tool", {}))
		assert.is_true(w.ns.Runner.busy())
		assert.are_not.equal(40, seen.steps, "the first slice must not finish the tool")
		assert.are.same({}, w.ns.UI.Window.cards())
		local frames = w:run(1000)
		assert.is_true(frames >= 20, "the tool took " .. frames .. " frames")
		assert.are.equal(40, seen.steps)
		assert.is_false(w.ns.Runner.busy())
		assert.are.equal("Slow result", w.ns.UI.Window.cards()[1].title)
		assert.is_true(w.ns.UI.Window.isShown())
	end)

	it("a tool that never yields finishes in the first slice", function()
		S.simpleTool(w, "quick_tool", "Quick")
		assert.is_true(w.ns.Runner.run("quick_tool", {}))
		assert.is_false(w.ns.Runner.busy())
		assert.are.equal("Quick", w.ns.UI.Window.cards()[1].title)
		assert.are.equal(0, #w.timers)
	end)

	it("hands the tool a ctx with the snapshot, data, host and clock", function()
		local calls = {}
		S.tool(w, "ctx_tool", function(ctx, args)
			calls[#calls + 1] = { ctx = ctx, args = args }
			return w.ns.Cards.new(ctx, "whatnext", "Ctx"), {}
		end, { { name = "a", type = "integer", description = "an argument" } })
		w.ns.Runner.run("ctx_tool", { a = 1 })
		local ctx = calls[1].ctx
		assert.are.equal("game", ctx.host)
		assert.are.equal(S.NOW, ctx.now)
		assert.are.equal("Testchar", ctx.snapshot.character.name)
		assert.is_table(ctx.data)
		assert.are.equal("function", type(ctx.checkpoint))
		assert.is_nil(ctx.limits.maxLabels, "the game sets no label cap: maxWork bounds the solve")
		assert.are.equal(1, calls[1].args.a)
	end)

	it("asks which items to price with the snapshot, so gear rows get prices (3.3)", function()
		local got
		S.tool(w, "priced_tool", function(ctx)
			local card = w.ns.Cards.new(ctx, "whatnext", "Priced")
			card.sections[1] = { lines = w.ns.Json.array({ "done" }) }
			card.sources[1] = { name = "Test" }
			return card, {}
		end)
		local real = w.ns.Tools.priceItems
		w.ns.Tools.priceItems = function(data, name, args, snapshot)
			got = { data = data, name = name, args = args, snapshot = snapshot }
			return {}
		end
		assert.is_true(w.ns.Runner.run("priced_tool", { a = 1 }))
		w:run(50)
		w.ns.Tools.priceItems = real
		assert.is_table(got, "Tools.priceItems was not called")
		assert.are.equal("priced_tool", got.name)
		assert.is_table(got.snapshot, "the snapshot must be the 4th argument")
		assert.are.equal("WARRIOR", got.snapshot.character.class)
	end)

	it("in combat nothing runs", function()
		local calls = {}
		S.simpleTool(w, "quick_tool", "Quick", calls)
		w.state.combat = true
		assert.is_false(w.ns.Runner.run("quick_tool", {}))
		assert.are.equal(0, #calls)
		assert.are.same({}, w.ns.UI.Window.cards())
		assert.is_true(S.printedContains(w, "Azeroth Oracle: not in combat."))
		w:slash("quick tool please")
		w:run()
		assert.are.equal(0, #calls)
	end)

	it("a run in flight stops when combat starts and is never resumed", function()
		local seen = {}
		yieldingTool(40, seen)
		w.profileStep = 10
		w.ns.Runner.run("slow_tool", {})
		w.state.combat = true
		w:run(1000)
		assert.is_false(w.ns.Runner.busy())
		assert.is_true((seen.steps or 0) < 40)
		assert.are.same({}, w.ns.UI.Window.cards())
		assert.is_true(S.printedContains(w, "Azeroth Oracle: stopped, combat started."))
	end)

	it("PLAYER_REGEN_DISABLED aborts a run in flight", function()
		local seen = {}
		yieldingTool(40, seen)
		w.profileStep = 10
		w.ns.Runner.run("slow_tool", {})
		w:fire("PLAYER_REGEN_DISABLED")
		assert.is_false(w.ns.Runner.busy())
		w:run(1000)
		assert.is_true((seen.steps or 0) < 40)
	end)

	it("a tool that raises becomes a fail card, not a Lua error", function()
		S.tool(w, "bad_tool", function() error("kaboom") end)
		assert.is_true(w.ns.Runner.run("bad_tool", {}))
		w:run()
		local card = w.ns.UI.Window.cards()[1]
		assert.are.equal("error", card.kind)
		assert.is_true(w.ns.Cards.validate(card))
	end)

	it("an unknown tool name is a card, not an error", function()
		w.ns.Runner.run("no_such_tool", {})
		w:run()
		assert.are.equal(1, #w.ns.UI.Window.cards())
	end)

	it("with the data addon missing it shows the missing card and runs nothing", function()
		local w2 = S.login({ data = "missing" })
		local calls = {}
		S.simpleTool(w2, "quick_tool", "Quick", calls)
		assert.is_false(w2.ns.Runner.run("quick_tool", {}))
		assert.are.equal(0, #calls)
		local card = w2.ns.UI.Window.cards()[1]
		assert.are.equal("Game data not loaded", card.title)
		assert.are.equal("missing", card.kind)
	end)

	it("a lookup that matched nothing gets the Ask action; one that matched does not", function()
		for _, matches in ipairs({ 0, 2 }) do
			local w2 = S.login({ noTools = true })
			S.tool(w2, "lookup", function(ctx)
				local card = w2.ns.Cards.new(ctx, "lookup", "Lookup " .. matches)
				card.sections[1] = { lines = w2.ns.Json.array({ "x" }) }
				card.sources[1] = { name = "Test" }
				return card, { matches = matches }
			end)
			w2.ns.Runner.run("lookup", {}, "find the thing")
			w2:run()
			local actions = S.actionTypes(w2.ns.UI.Window.cards()[1])
			if matches == 0 then
				assert.are.same({ "ask_reload" }, actions)
			else
				assert.are.same({}, actions)
			end
		end
	end)

	it("adds the data-age warnings of a stale or mismatched data build to the card", function()
		w.state.build = "70960" -- the client moved on since the baked data
		S.simpleTool(w, "quick_tool", "Quick")
		w.ns.Runner.run("quick_tool", {})
		local card = w.ns.UI.Window.cards()[1]
		assert.is_true(#card.warnings >= 1, "expected a data warning on the card")
	end)
end)

describe("the data-age warning on every card (9.7)", function()
	local STALE = "Azeroth Oracle: your game is on build 70960, this addon's data is from build 70959. It still works; "
		.. "anything a patch changed since may be out of date. Check for a newer Azeroth Oracle release."
	local w

	before_each(function()
		w = S.auctionLogin()
		w.state.build = "70960"
		assert.is_table(w.ns.DataLoader.load())
	end)

	local function newest()
		return w.ns.UI.Window.cards()[1]
	end

	local function warned(card)
		assert.is_true(w.ns.Cards.validate(card))
		assert.is_true(S.contains(card.warnings, STALE), card.title .. " has no data-age warning")
		local n = 0
		for _, text in ipairs(card.warnings) do
			if text == STALE then
				n = n + 1
			end
		end
		assert.are.equal(1, n, card.title .. " carries the warning more than once")
	end

	it("on the Ask card", function()
		w:slash("ask what now")
		assert.are.equal("Ask the helper", newest().title)
		warned(newest())
	end)

	it("on the help card", function()
		w:slash("help")
		warned(newest())
	end)

	it("on the pending card", function()
		w.ns.UI.Window.addCard(w.ns.Ask.pendingCard({ id = "q1795392000-1", text = "t", askedAt = S.NOW }),
			{ show = true })
		assert.are.equal("Waiting for the helper", newest().title)
		warned(newest())
	end)

	it("on the cards of an answer", function()
		w.ns.Ask.acceptAnswer({ answerId = "answer-0001", cards = { S.card(w, "Answer card") } }, "paste")
		assert.are.equal("Answer card", newest().title)
		warned(newest())
	end)

	it("on the scan summary card", function()
		w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } })
		w.ns.Scan.start({ 2835 })
		w:run()
		assert.are.equal("Auction scan finished", newest().title)
		warned(newest())
	end)

	it("on a tool card, once", function()
		S.simpleTool(w, "quick_tool", "Quick")
		w.ns.Runner.run("quick_tool", {})
		w:run()
		warned(newest())
	end)

	it("a card with 20 warnings already stays valid and keeps its own", function()
		local card = S.card(w, "Full card")
		for i = 1, 20 do
			card.warnings[i] = "Own warning " .. i
		end
		w.ns.UI.Window.addCard(card, { show = true })
		assert.are.equal("Full card", newest().title)
		assert.are.equal(20, #newest().warnings)
		assert.are.equal("Own warning 20", newest().warnings[20])
	end)
end)

describe("the data-age warning before anything loaded the data (9.7)", function()
	local wow = require("tests.lua.stub.wow")
	local STALE = "Azeroth Oracle: your game is on build 70960, this addon's data is from build 70959. It still works; "
		.. "anything a patch changed since may be out of date. Check for a newer Azeroth Oracle release."

	-- a reload-mode question asked in a first session; returns its SavedVariables
	local function askedAndReloaded()
		local w = S.login()
		w.state.build = "70960"
		w:slash("ask where do I go")
		local ask = w.ns.UI.Window.cards()[1]
		assert.is_true(S.contains(ask.warnings, STALE), "the Ask card of a fresh session has no data-age warning")
		w:click(S.cardButton(w, ask.actions[1].label))
		assert.are.equal(1, w.reloads)
		return S.db(w)
	end

	it("is on the pending card shown at login after the Ask reload", function()
		local saved = askedAndReloaded()
		local w = wow.new()
		w.state.build = "70960"
		w:login(saved)
		local card = w.ns.UI.Window.cards()[1]
		assert.are.equal("pending", card.kind)
		assert.is_true(S.contains(card.warnings, STALE), "the pending card has no data-age warning")
	end)

	it("is on the answer card loaded from the inbox at login", function()
		local saved = askedAndReloaded()
		local w = wow.new()
		w.state.build = "70960"
		S.inbox(w, saved.pending.id, S.answerText(w, { questionId = saved.pending.id }))
		w:login(saved)
		local card = w.ns.UI.Window.cards()[1]
		assert.are_not.equal("pending", card.kind)
		assert.is_true(S.contains(card.warnings, STALE), "the answer card has no data-age warning")
	end)

	it("a login with nothing to show does not load the data addon", function()
		local w = S.login()
		assert.are.same({}, w.ns.UI.Window.cards())
		assert.is_nil(w.ns.DataLoader.peek())
	end)
end)

describe("Runner without the data addon (9.7)", function()
	it("a tool run shows the missing card; a question still goes to the helper", function()
		local w = S.login({ data = "missing" })
		S.run(w, "profession_plan", { profession = "Blacksmithing" })
		w:run()
		local card = w.ns.UI.Window.cards()[1]
		assert.are.equal("missing", card.kind)
		assert.are.equal("Game data not loaded", card.title)
		assert.is_true(w.ns.Cards.validate(card))
		w:slash("blacksmithing 1 to 200")
		assert.are.equal("Ask the helper", w.ns.UI.Window.cards()[1].title)
	end)
end)
