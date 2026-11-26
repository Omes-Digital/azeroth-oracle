local S = require("tests.lua.stub.support")
local wow = require("tests.lua.stub.wow")

-- Follow-up questions (9.8): the window keeps a thread of the last six questions and answers per character, the
-- newest four go with the next question, and New topic starts over.

local function paste(saved)
	return S.login(nil, saved or { v = 1, settings = { transport = "paste" } })
end

-- The decoded AO1.ask payload in the copy box.
local function copied(w)
	local text = S.named(w, "AzerothOracleCopyFrameEdit"):GetText()
	local kind, payload = w.ns.Codec.decode(text, "ask")
	assert(kind == "ask", "the copy box holds a question")
	return payload
end

local function answerCard(w, line)
	local card = S.card(w, "Answer to it")
	card.sections = { { lines = { line } } }
	return card
end

-- Asks `question` in paste mode and pastes back an answer whose card says `line`.
local function turn(w, question, line, n)
	w.ns.Ask.copyOut(question)
	local text = S.answerText(w, { answerId = string.format("answer-%04d", n or 1), cards = { answerCard(w, line) } })
	local kind, payload = w.ns.Codec.decode(text, "cards")
	assert(kind == "cards")
	w.ns.Ask.acceptAnswer(payload, "paste")
end

local function thread(w)
	return w.ns.Ask.thread()
end

describe("the thread of a topic (9.8)", function()
	it("a pasted answer to a copied question is the first turn, and goes with the next question", function()
		local w = paste()
		assert.are.same({}, thread(w))
		w.ns.Ask.copyOut("how do I level mining")
		assert.is_nil(copied(w).thread)
		turn(w, "how do I level mining", "Mine copper in Elwynn first.")
		local t = thread(w)
		assert.are.equal(1, #t)
		assert.are.equal("how do I level mining", t[1].question)
		assert.is_truthy(string.find(t[1].answer, "Mine copper in Elwynn first.", 1, true))
		w.ns.Ask.copyOut("and after 75?")
		local sent = copied(w).thread
		assert.are.equal(1, #sent)
		assert.are.equal("how do I level mining", sent[1].question)
		assert.is_nil(sent[1].at, "only the question and the answer go")
		assert.is_true((w.ns.Schema.validate("ask", copied(w))))
	end)

	it("keeps six turns, the seventh drops the first; the newest four go along", function()
		local w = paste()
		for i = 1, 7 do
			turn(w, "question " .. i, "answer " .. i, i)
		end
		local t = thread(w)
		assert.are.equal(6, #t)
		assert.are.equal("question 2", t[1].question)
		assert.are.equal("question 7", t[6].question)
		w.ns.Ask.copyOut("question 8")
		local sent = copied(w).thread
		assert.are.equal(4, #sent)
		assert.are.equal("question 4", sent[1].question)
		assert.are.equal("question 7", sent[4].question)
	end)

	it("cuts an answer to 1,500 characters", function()
		local w = paste()
		turn(w, "short one", string.rep("x", 390))
		local card = answerCard(w, string.rep("a", 390))
		card.sections = { { lines = { string.rep("a", 390), string.rep("b", 390), string.rep("c", 390),
			string.rep("d", 390), string.rep("e", 390) } } }
		w.ns.Ask.copyOut("longer one")
		local text = S.answerText(w, { answerId = "answer-0009", cards = { card } })
		local _, payload = w.ns.Codec.decode(text, "cards")
		w.ns.Ask.acceptAnswer(payload, "paste")
		local t = thread(w)
		assert.is_true(#t[2].answer <= 1500, #t[2].answer)
	end)

	it("an answer pasted with no question asked in this session starts no turn", function()
		local w = paste()
		local text = S.answerText(w, { cards = { answerCard(w, "from the page") } })
		local _, payload = w.ns.Codec.decode(text, "cards")
		w.ns.Ask.acceptAnswer(payload, "paste")
		assert.are.same({}, thread(w))
	end)

	it("New topic empties the thread; the next question goes alone", function()
		local w = paste()
		turn(w, "first", "one")
		w:slash("")
		w:click(w:findButton("New topic"))
		assert.are.same({}, thread(w))
		w.ns.Ask.copyOut("fresh start")
		assert.is_nil(copied(w).thread)
		assert.is_true(S.printedContains(w, "Azeroth Oracle: new topic. Your next question starts fresh."))
	end)

	it("survives a reload, and the window shows the topic so far", function()
		local w = paste()
		turn(w, "how do I level mining", "Mine copper first.", 1)
		turn(w, "and after 75?", "Tin in the Wetlands.", 2)
		local again = paste(S.db(w))
		assert.are.equal(2, #thread(again))
		local card
		for _, c in ipairs(again.ns.UI.Window.cards()) do
			if c.title == "This topic so far" then
				card = c
			end
		end
		assert.is_not_nil(card, "the topic card is in the window")
		assert.are.equal("how do I level mining", card.sections[1].heading)
		assert.are.equal("and after 75?", card.sections[2].heading)
		assert.is_true(again.ns.Cards.validate(card))
	end)

	it("is kept per character", function()
		local w = paste()
		turn(w, "mine", "one")
		local other = wow.new()
		other.state.name = "Othertwo"
		other:login(S.db(w))
		assert.are.same({}, other.ns.Ask.thread())
	end)

	it("in reload mode the pending question carries the thread, and its answer is the next turn", function()
		local w = paste()
		turn(w, "how do I level mining", "Mine copper first.")
		w.ns.Ask.setTransport("reload")
		w.ns.Ask.submit("and after 75?")
		local pending = S.db(w).pending
		assert.are.equal(1, #pending.thread)
		assert.are.equal("how do I level mining", pending.thread[1].question)
		local w2 = wow.new()
		S.inbox(w2, pending.id, S.answerText(w2, { answerId = "answer-0077", questionId = pending.id,
			cards = { answerCard(w2, "Tin next.") } }))
		w2:login(S.db(w))
		local t = w2.ns.Ask.thread()
		assert.are.equal(2, #t)
		assert.are.equal("and after 75?", t[2].question)
	end)

	it("the lookup cards of an answer are not part of its turn", function()
		local w = paste()
		w.ns.Ask.copyOut("what is copper worth")
		local text = S.answerText(w, { cards = { answerCard(w, "About 50 copper.") },
			lookups = { { tool = "character_snapshot", args = w.ns.Json.object({}) } } })
		local _, payload = w.ns.Codec.decode(text, "cards")
		w.ns.Ask.acceptAnswer(payload, "paste")
		w:run(500)
		local t = thread(w)
		assert.are.equal(1, #t)
		assert.is_nil(string.find(t[1].answer, "Testchar", 1, true))
	end)

	it("a turn never holds a secret value", function()
		local w = paste()
		w.ns.Ask.copyOut("secret one")
		local card = answerCard(w, "plain")
		local text = S.answerText(w, { cards = { card } })
		local _, payload = w.ns.Codec.decode(text, "cards")
		payload.cards[1].sections[1].lines[1] = w:secret("hidden")
		w.ns.Ask.acceptAnswer(payload, "paste")
		for _, t in ipairs(thread(w)) do
			assert.is_false(w.ns.Safe.isSecret(t.answer))
			assert.is_nil(string.find(t.answer, "hidden", 1, true))
		end
	end)
end)
