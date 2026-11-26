local S = require("tests.lua.stub.support")

-- /oracle grammar (9.6): a subcommand matches only as the whole message; `ask ` is the one prefix; the rest is a query.

describe("Slash", function()
	local w
	local routed

	before_each(function()
		w = S.login()
		routed = {}
		w.ns.Runner.run = function(name, args, question)
			routed[#routed + 1] = { name = name, args = args, question = question }
			return true
		end
	end)

	it("registers /oracle and nothing else", function()
		assert.are.equal("/oracle", w.env.SLASH_ORACLE1)
		assert.is_nil(rawget(w.env, "SLASH_ORACLE2"))
		assert.are.equal("function", type(w.env.SlashCmdList.ORACLE))
	end)

	it("an empty message toggles the window", function()
		w:slash("")
		assert.is_true(w.ns.UI.Window.isShown())
		w:slash("   ")
		assert.is_false(w.ns.UI.Window.isShown())
		w:slash(nil)
		assert.is_true(w.ns.UI.Window.isShown())
	end)

	it("help shows the help card with the commands and the status", function()
		w:slash("HELP")
		local card = w.ns.UI.Window.cards()[1]
		assert.are.equal("Azeroth Oracle help", card.title)
		assert.are.equal("help", card.kind)
		assert.is_true(w.ns.Cards.validate(card))
		assert.is_true(w:hasText("/oracle transport reload"))
		assert.is_true(w:hasText("Transport: reload (questions go to the helper by reload)"))
		assert.is_true(w:hasText("Auctionator: not found. TomTom: not found."))
		assert.is_true(w:hasText("TSM: not found. OpenMap: not found."))
		assert.is_true(w:hasText("Events that failed to register: none"))
		assert.is_true(w:hasText("/oracle home  opens the Home view: quick answers in one click, example questions"))
	end)

	it("help says whether OpenMap's interface is there", function()
		w:installOpenMap()
		w:slash("help")
		assert.is_true(w:hasText("TSM: not found. OpenMap: found."))
		assert.are.same({}, w.mapCalls) -- reading the version calls nothing
	end)

	it("help names the listing advice among the tools", function()
		w:slash("help")
		assert.is_true(w:hasText("Home, My auctions and Worth selling  suggest a price for what you have listed or "
			.. "carry (need TradeSkillMaster). Or ask in the question box: my auctions"))
	end)

	it("my auctions is a question for the helper, like any words", function()
		w:slash("my auctions")
		assert.are.equal(0, #routed)
		assert.are.equal("my auctions", w.ns.UI.Window.cards()[1].actions[1].data.question)
	end)

	it("home opens the window on the Home view, also from an answer", function()
		w:slash("help")
		assert.are.equal("answer", w.ns.UI.Window.view())
		w:slash("Home")
		assert.is_true(w.ns.UI.Window.isShown())
		assert.are.equal("home", w.ns.UI.Window.view())
		assert.are.equal(1, #w.ns.UI.Window.cards(), "home is a command, not a question")
	end)

	it("a transport change shows in the window's status line", function()
		w:slash("")
		w:slash("transport paste")
		assert.is_true(w:hasText("Questions go by copy and paste"))
		w:slash("transport reload")
		assert.is_true(w:hasText("Questions go by reload"))
	end)

	it("copy opens the copy box with an AO1.snap text; in combat it does not", function()
		w:slash("copy")
		local box = S.named(w, "AzerothOracleCopyFrameEdit")
		assert.is_truthy(box:GetText():find("^AO1%.snap%."))
		assert.is_true(S.named(w, "AzerothOracleCopyFrame"):IsShown())
		S.named(w, "AzerothOracleCopyFrame"):Hide()
		w.state.combat = true
		w:slash("copy")
		assert.is_false(S.named(w, "AzerothOracleCopyFrame"):IsShown())
		assert.is_true(S.printedContains(w, "Azeroth Oracle: not in combat."))
	end)

	it("paste opens an empty box with a Decode button", function()
		w:slash("paste")
		assert.are.equal("", S.named(w, "AzerothOracleCopyFrameEdit"):GetText())
		assert.is_not_nil(S.named(w, "AzerothOracleCopyFrameDecode"))
	end)

	it("a subcommand with extra words is a question, not the subcommand", function()
		for _, text in ipairs({ "help me please", "copy of my build", "paste it", "scan the board", "cancel my order",
			"transport carrier pigeon", "transport", "helpful", "asking" }) do
			if text ~= "transport" then
				local before = #w.ns.UI.Window.cards()
				w:slash(text)
				local card = w.ns.UI.Window.cards()[1]
				assert.are.equal("Ask the helper", card.title, text)
				assert.are.equal(before + 1, #w.ns.UI.Window.cards(), text)
				assert.are.equal(text, card.actions[1].data.question, text)
			end
		end
		assert.is_false(S.named(w, "AzerothOracleCopyFrame") ~= nil and S.named(w, "AzerothOracleCopyFrame"):IsShown())
	end)

	it("ask takes the rest as the question", function()
		w:slash("Ask   why is my gear bad  ")
		assert.are.equal(0, #routed)
		assert.are.equal("why is my gear bad", w.ns.UI.Window.cards()[1].actions[1].data.question)
	end)

	it("plain words go to the helper and run no tool, whatever they say (9.8)", function()
		for _, text in ipairs({ "blacksmithing 1 to 200", "tell me a story" }) do
			w:slash(text)
			assert.are.equal("Ask the helper", w.ns.UI.Window.cards()[1].title, text)
			assert.are.equal(text, w.ns.UI.Window.cards()[1].actions[1].data.question, text)
		end
		assert.are.equal(0, #routed)
	end)

	it("plain words in combat are refused with a chat line", function()
		local before = #w.ns.UI.Window.cards()
		w.state.combat = true
		w:slash("blacksmithing 1 to 200")
		assert.are.equal(before, #w.ns.UI.Window.cards())
		assert.is_true(S.printedContains(w, "Azeroth Oracle: not in combat."))
	end)

	it("a handler error is caught and reported once, never raised", function()
		w.ns.Ask.card = function() error("card exploded") end
		assert.has_no.errors(function() w:slash("some words") end)
		assert.is_true(S.printedContains(w, "Azeroth Oracle: "))
	end)

	describe("scan", function()
		it("says so when scanning is not available", function()
			w.ns.Scan.start = nil
			w:slash("scan")
			assert.is_true(S.printedContains(w, "Azeroth Oracle: scanning is not available."))
		end)

		it("starts the scan with the items of the last profession card, once each", function()
			local started
			w.ns.Scan.start = function(items, opts) started = { items = items, opts = opts } return true end
			local card = S.card(w, "Blacksmithing plan", "profession")
			card.actions = { { type = "scan", label = "Scan prices", data = { items = { 2841, 2842, 2841 } } } }
			w.ns.UI.Window.addCard(card, { show = true })
			w:slash("scan")
			assert.are.same({ 2841, 2842 }, started.items)
			assert.are.equal(0, started.opts.leftOut)
		end)

		it("without a card asks Tools.priceItems for each profession and cuts to 80, telling how many were left out",
			function()
				local started
				w.ns.Scan.start = function(items, opts) started = { items = items, opts = opts } return true end
				w.ns.Tools = w.ns.Tools or {}
				w.ns.Tools.priceItems = function()
					local ids = {}
					for i = 1, 90 do
						ids[i] = 1000 + i
					end
					return ids
				end
				w:slash("scan")
				assert.are.equal(80, #started.items)
				assert.are.equal(10, started.opts.leftOut)
				assert.are.equal(1001, started.items[1])
			end)

		it("with nothing to scan says so and does not start", function()
			local started = false
			w.ns.Scan.start = function() started = true end
			w.state.professions = {} -- the real tools price nothing for a character without professions
			w:slash("scan")
			assert.is_false(started)
			assert.is_true(S.printedContains(w, "nothing to scan"))
		end)

		it("does nothing in combat", function()
			local started = false
			w.ns.Scan.start = function() started = true end
			w.state.combat = true
			w:slash("scan")
			assert.is_false(started)
			assert.is_true(S.printedContains(w, "Azeroth Oracle: not in combat."))
		end)
	end)

	it("transport and cancel answer in chat and never reload", function()
		for _, c in ipairs({ "transport", "transport paste", "transport reload", "cancel" }) do
			w:slash(c)
		end
		assert.are.equal(0, w.reloads)
		assert.are.equal("Azeroth Oracle: no question is waiting.", S.lastPrinted(w))
	end)
end)
