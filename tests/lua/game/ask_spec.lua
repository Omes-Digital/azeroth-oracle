local S = require("tests.lua.stub.support")
local wow = require("tests.lua.stub.wow")

-- Asking from inside the game (contract 9.8): both transports, with the stub counting ReloadUI calls.

describe("Ask (9.8)", function()
	local w

	-- the Ask card itself (Slash.askCard); in paste mode a typed question opens the copy box without one
	local function askCardButton(question)
		w.ns.Slash.askCard(question)
		local button = S.cardButton(w, "Ask")
		assert.is_not_nil(button, "the Ask card has an Ask button")
		return button
	end

	before_each(function()
		w = S.login()
	end)

	describe("the Ask card", function()
		it("/oracle ask <text> in reload mode shows the card with the question and runs nothing", function()
			local runs = 0
			local run = w.ns.Runner.run
			w.ns.Runner.run = function(...)
				runs = runs + 1
				return run(...)
			end
			w:slash("ask blacksmithing 1-200")
			w:run()
			assert.are.equal(0, runs)
			assert.are.equal(1, #w.ns.UI.Window.cards())
			local card = w.ns.UI.Window.cards()[1]
			assert.are.equal("Ask the helper", card.title)
			assert.are.equal("help", card.kind)
			assert.is_true(w:hasText("blacksmithing 1-200"))
			assert.is_true(w:hasText("Ask sends this to the helper on your computer."))
			assert.is_false(w:hasText("built-in answers"))
			assert.is_true(w:hasText("Your UI reloads now, and once more when you load the answer."))
			assert.are.same({ "ask_reload" }, S.actionTypes(card))
			assert.are.equal("Ask", card.actions[1].label)
			assert.are.equal("blacksmithing 1-200", card.actions[1].data.question)
			assert.is_true(w.ns.Cards.validate(card))
		end)

		it("shows for any typed sentence in reload mode", function()
			w:slash("should I respec to fury")
			local card = w.ns.UI.Window.cards()[1]
			assert.are.equal("Ask the helper", card.title)
			assert.are.equal("should I respec to fury", card.actions[1].data.question)
		end)

		it("paste mode offers open_companion and says nothing about reloading", function()
			w:slash("transport paste")
			w.ns.Slash.askCard("what is best")
			local card = w.ns.UI.Window.cards()[1]
			assert.are.same({ "open_companion" }, S.actionTypes(card))
			assert.is_false(w:hasText("Your UI reloads now"))
		end)

		it("takes 1 to 500 characters after trimming and refuses the rest with a chat line", function()
			w:slash("ask " .. string.rep("x", 500))
			assert.are.equal("Ask the helper", w.ns.UI.Window.cards()[1].title)
			local before = #w.ns.UI.Window.cards()
			w:slash("ask " .. string.rep("x", 501))
			assert.are.equal(before, #w.ns.UI.Window.cards())
			assert.is_true(S.printedContains(w, "Azeroth Oracle: a question needs 1 to 500 characters."))
			-- multi-byte characters count as one each
			w:slash("ask " .. string.rep("\u{00e9}", 500))
			assert.are.equal(before + 1, #w.ns.UI.Window.cards())
		end)

		it("a lookup with no match, run for a question, gets the Ask action appended", function()
			w.ns.Runner.run("lookup", { query = "zzyzx nowhere" }, "where is Zzyzx Nowhere")
			w:run()
			local card = w.ns.UI.Window.cards()[1]
			assert.are.equal("Lookup: zzyzx nowhere", card.title)
			assert.are.same({ "ask_reload" }, S.actionTypes(card))
			assert.are.equal("where is Zzyzx Nowhere", card.actions[1].data.question)
		end)
	end)

	describe("reload transport (the default)", function()
		it("stores pending with id, text, askedAt, key and an AO1.snap, and reloads exactly once", function()
			w:click(askCardButton("where do I go"))
			assert.are.equal(1, w.reloads)
			local pending = S.db(w).pending
			assert.are.equal("q" .. S.NOW .. "-1", pending.id)
			assert.are.equal("where do I go", pending.text)
			assert.are.equal(S.NOW, pending.askedAt)
			assert.are.equal(S.KEY, pending.key)
			local kind, snap = w.ns.Codec.decode(pending.snapshot, "snap")
			assert.are.equal("snap", kind)
			assert.are.equal("Testchar", snap.character.name)
			assert.are.equal(1, S.db(w).askSeq)
		end)

		it("a newer Ask replaces the older pending question and counts on", function()
			w:click(askCardButton("first question"))
			local first = S.db(w).pending.id
			w:click(askCardButton("second question"))
			local pending = S.db(w).pending
			assert.are_not.equal(first, pending.id)
			assert.are.equal("q" .. S.NOW .. "-2", pending.id)
			assert.are.equal("second question", pending.text)
			assert.are.equal(2, w.reloads)
		end)

		it("askSeq wraps to 1 after 999999", function()
			S.db(w).askSeq = 999999
			w:click(askCardButton("wrap"))
			assert.are.equal(1, S.db(w).askSeq)
			assert.are.equal("q" .. S.NOW .. "-1", S.db(w).pending.id)
		end)

		it("names the Reload button when the reload did not happen", function()
			w:click(askCardButton("blocked"))
			assert.are.equal("Question stored", w.ns.UI.Window.cards()[1].title)
			assert.is_true(w:hasText("Your interface did not reload. Click Reload to send the question."))
		end)

		it("does nothing in combat", function()
			local button = askCardButton("in combat")
			w.state.combat = true
			w:click(button)
			assert.are.equal(0, w.reloads)
			assert.is_nil(S.db(w).pending)
			assert.is_true(S.printedContains(w, "Azeroth Oracle: not in combat."))
		end)

		it("does not reload when the snapshot cannot be encoded", function()
			local button = askCardButton("bad snapshot")
			w.ns.Codec.encode = function() return nil, { code = "schema", message = "broken" } end
			w:click(button)
			assert.are.equal(0, w.reloads)
			assert.is_nil(S.db(w).pending)
		end)

		-- The companion skips a pending question without a string key (12.7), so storing one would wait forever.
		for _, case in ipairs({
			{ "a secret character name", function() w.state.name = w:secret("X") end },
			{ "no character name", function() w.state.name = nil end },
			{ "no realm", function() w.state.realm = nil end },
		}) do
			it("neither stores nor reloads with " .. case[1] .. ", and says what to do", function()
				local button = askCardButton("unreadable key")
				case[2]()
				w:click(button)
				assert.are.equal(0, w.reloads)
				assert.is_nil(S.db(w).pending)
				assert.are.equal(0, S.db(w).askSeq)
				assert.is_true(S.printedContains(w,
					"Azeroth Oracle: your character name or realm could not be read. Open Settings in the window and "
						.. "click the Questions button to switch to copy and paste."))
			end)
		end

		it("shows the pending card after the reload and loads the answer with one more click", function()
			w:click(askCardButton("keep me"))
			local saved = S.db(w)
			local w2 = S.login(nil, saved)
			local card = w2.ns.UI.Window.cards()[1]
			assert.are.equal("Waiting for the helper", card.title)
			assert.are.equal("pending", card.kind)
			assert.are.equal("Load the answer", card.actions[1].label)
			assert.are.equal(saved.pending.id, card.actions[1].data.id)
			assert.is_true(w2:hasText("keep me"))
			assert.is_true(w2:hasText("Asked 0s ago"))
			assert.is_true(w2:hasText("Click Cancel to drop the question."))
			assert.is_true(w2.ns.UI.Window.isShown())
			w2:click(S.cardButton(w2, "Load the answer"))
			assert.are.equal(1, w2.reloads)
			assert.is_not_nil(S.db(w2).pending, "clicking before the answer exists keeps the question")
		end)
	end)

	describe("paste transport", function()
		it("opens the copy box with an AO1.ask text and neither stores nor reloads", function()
			w:slash("transport paste")
			local button = askCardButton("copy me out")
			w:click(button)
			assert.are.equal(0, w.reloads)
			assert.is_nil(S.db(w).pending)
			assert.are.equal(0, S.db(w).askSeq)
			local box = S.named(w, "AzerothOracleCopyFrameEdit")
			local kind, payload = w.ns.Codec.decode(box:GetText(), "ask")
			assert.are.equal("ask", kind)
			assert.are.equal("copy me out", payload.question)
			assert.are.equal("Testchar", payload.snapshot.character.name)
		end)

		it("an open_companion button never reloads, whatever the transport is now", function()
			w:slash("transport paste")
			local button = askCardButton("stale card")
			w:slash("transport reload")
			w:click(button)
			assert.are.equal(0, w.reloads)
			assert.is_nil(S.db(w).pending)
			assert.is_true(S.named(w, "AzerothOracleCopyFrame"):IsShown())
		end)
	end)

	describe("the click handlers of load_answer and open_companion", function()
		it("load_answer refuses in combat and otherwise reloads once, as 9.8 says (no pending id check)", function()
			w.ns.Ask.loadAnswer("q1795392000-1")
			assert.are.equal(1, w.reloads)
			w.state.combat = true
			w.ns.Ask.loadAnswer("q1795392000-1")
			assert.are.equal(1, w.reloads)
			assert.is_true(S.printedContains(w, "Azeroth Oracle: not in combat."))
		end)

		it("open_companion refuses in combat and never reloads", function()
			w:slash("transport paste")
			local button = askCardButton("in combat")
			w.state.combat = true
			w:click(button)
			assert.are.equal(0, w.reloads)
			assert.is_nil(S.named(w, "AzerothOracleCopyFrameEdit"))
			assert.is_true(S.printedContains(w, "Azeroth Oracle: not in combat."))
		end)

		it("acceptAnswer clears pending only for the matching question id, whatever the origin", function()
			for _, origin in ipairs({ "inbox", "paste" }) do
				S.db(w).pending = { id = "q1795392000-3", text = "t", askedAt = S.NOW, key = S.KEY, snapshot = "x" }
				w.ns.Ask.acceptAnswer({ answerId = "a-" .. origin .. "-1", questionId = "q1795392000-9",
					cards = { S.card(w) } }, origin)
				assert.is_not_nil(S.db(w).pending, origin .. ": another question's answer")
				w.ns.Ask.acceptAnswer({ answerId = "a-" .. origin .. "-2", cards = { S.card(w) } }, origin)
				assert.is_not_nil(S.db(w).pending, origin .. ": no questionId")
				w.ns.Ask.acceptAnswer({ answerId = "a-" .. origin .. "-3", questionId = "q1795392000-3",
					cards = { S.card(w) } }, origin)
				assert.is_nil(S.db(w).pending, origin .. ": the matching answer")
			end
		end)
	end)

	describe("/oracle transport and /oracle cancel", function()
		it("prints and sets the transport", function()
			w:slash("transport")
			assert.are.equal("Azeroth Oracle: questions go to the helper by reload.", S.lastPrinted(w))
			w:slash("Transport PASTE")
			assert.are.equal("Azeroth Oracle: questions go to the helper by copy and paste.", S.lastPrinted(w))
			assert.are.equal("paste", S.db(w).settings.transport)
			w:slash("transport")
			assert.are.equal("Azeroth Oracle: questions go to the helper by copy and paste.", S.lastPrinted(w))
			w:slash("transport reload")
			assert.are.equal("reload", S.db(w).settings.transport)
			assert.are.equal(0, w.reloads)
		end)

		it("only the whole message transport reload or transport paste sets it", function()
			w:slash("transport carrier pigeon")
			assert.are.equal("reload", S.db(w).settings.transport)
			assert.are.equal("Ask the helper", w.ns.UI.Window.cards()[1].title)
		end)

		it("cancel drops a pending question without a reload", function()
			w:click(askCardButton("drop me"))
			assert.is_not_nil(S.db(w).pending)
			local reloads = w.reloads
			w:slash("cancel")
			assert.is_nil(S.db(w).pending)
			assert.are.equal("Azeroth Oracle: question dropped.", S.lastPrinted(w))
			assert.are.equal(reloads, w.reloads)
			w:slash("CANCEL")
			assert.are.equal("Azeroth Oracle: no question is waiting.", S.lastPrinted(w))
		end)
	end)

	describe("pasted answers", function()
		it("render the cards, drop the game-only actions and record the answerId", function()
			local card = S.card(w, "Pasted card")
			card.actions = {
				{ type = "ask_reload", label = "Ask", data = { question = "x" } },
				{ type = "open_companion", label = "Open", data = { question = "x" } },
				{ type = "load_answer", label = "Load", data = { id = "q1795392000-7" } },
				{ type = "copy", label = "Copy", data = { text = "t" } },
			}
			local text = S.answerText(w, { answerId = "pasted-0001", cards = { card } })
			w:slash("paste")
			S.named(w, "AzerothOracleCopyFrameEdit"):SetText(text)
			w:click(S.named(w, "AzerothOracleCopyFrameDecode"))
			local shown = w.ns.UI.Window.cards()[1]
			assert.are.equal("Pasted card", shown.title)
			assert.are.same({ "copy" }, S.actionTypes(shown))
			assert.are.same({ "pasted-0001" }, S.db(w).shownAnswers)
			assert.is_false(S.named(w, "AzerothOracleCopyFrame"):IsShown())
		end)

		it("pasting the same answer again shows it again", function()
			local text = S.answerText(w, { answerId = "pasted-0002" })
			for _ = 1, 2 do
				w:slash("paste")
				S.named(w, "AzerothOracleCopyFrameEdit"):SetText(text)
				w:click(S.named(w, "AzerothOracleCopyFrameDecode"))
			end
			local n = 0
			for _, t in ipairs(S.titles(w)) do
				if t == "Answer card" then
					n = n + 1
				end
			end
			assert.are.equal(2, n)
		end)

		it("an answer whose questionId matches clears pending too", function()
			w:click(askCardButton("pasted answer"))
			local id = S.db(w).pending.id
			w:slash("paste")
			S.named(w, "AzerothOracleCopyFrameEdit"):SetText(S.answerText(w, { answerId = "pasted-0003", questionId = id }))
			w:click(S.named(w, "AzerothOracleCopyFrameDecode"))
			assert.is_nil(S.db(w).pending)
		end)

		it("an answer for another question leaves pending alone", function()
			w:click(askCardButton("still waiting"))
			w:slash("paste")
			S.named(w, "AzerothOracleCopyFrameEdit"):SetText(S.answerText(w, { answerId = "pasted-0004",
				questionId = "q1-1-other" }))
			w:click(S.named(w, "AzerothOracleCopyFrameDecode"))
			assert.is_not_nil(S.db(w).pending)
		end)

		it("keeps the last 20 answer ids, oldest first", function()
			for i = 1, 22 do
				w.ns.Ask.acceptAnswer({ answerId = string.format("answer-%04d", i), cards = { S.card(w) } }, "paste")
			end
			local shown = S.db(w).shownAnswers
			assert.are.equal(20, #shown)
			assert.are.equal("answer-0003", shown[1])
			assert.are.equal("answer-0022", shown[20])
		end)

		it("errors show the codec code and message", function()
			w:slash("paste")
			local box = S.named(w, "AzerothOracleCopyFrameEdit")
			box:SetText("hello there")
			w:click(S.named(w, "AzerothOracleCopyFrameDecode"))
			assert.is_true(w:hasText("Could not read this text: not_oracle:"))
			box:SetText("AO1.cards.12.00000000.AAAA")
			w:click(S.named(w, "AzerothOracleCopyFrameDecode"))
			assert.is_true(w:hasText("Could not read this text: "))
			local snap = S.login()
			local text = snap.ns.Snapshot.encode({})
			box:SetText(text)
			w:click(S.named(w, "AzerothOracleCopyFrameDecode"))
			assert.is_true(w:hasText("Could not read this text: wrong_kind:"))
			assert.is_true(S.named(w, "AzerothOracleCopyFrame"):IsShown())
		end)
	end)

	it("the world loads with no reload on start-up", function()
		assert.are.equal(0, wow.new().reloads)
	end)
end)
