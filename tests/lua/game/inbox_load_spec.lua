local S = require("tests.lua.stub.support")
local wow = require("tests.lua.stub.wow")

-- The 9.8 login rules, with ns.inboxData as Inbox.lua would leave it.

local function pendingDb(id)
	return {
		v = 1, askSeq = 1,
		pending = { id = id or "q1795392000-1", text = "my question", askedAt = 1795392000, key = S.KEY, snapshot = "x" },
	}
end

local function loginWithInbox(inbox, db)
	local w = wow.new()
	w.ns.inboxData = inbox
	w:login(db or pendingDb())
	return w
end

describe("Inbox at login (9.8)", function()
	local ID = "q1795392000-1"

	local function answerFor(w, answerId)
		return S.answerText(w, { answerId = answerId or "answer-aaaa", questionId = ID })
	end

	it("the shipped stub is exactly two lines and leaves no answer", function()
		local f = assert(io.open("AzerothOracle/Inbox.lua", "rb"))
		local text = f:read("*a")
		f:close()
		assert.are.equal("local _, ns = ...\nns.inboxData = { v = 1 }\n", text)
		local w = wow.new()
		assert.are.same({ v = 1 }, w.ns.inboxData)
		w:login(pendingDb())
		assert.are.equal("Waiting for the helper", w.ns.UI.Window.cards()[1].title)
	end)

	it("a matching answer renders, clears pending and records the answerId", function()
		local probe = wow.new()
		local w = wow.new()
		w.ns.inboxData = { v = 1, id = ID, answeredAt = S.NOW + 5, answer = answerFor(probe) }
		w:login(pendingDb())
		local card = w.ns.UI.Window.cards()[1]
		assert.are.equal("Answer card", card.title)
		assert.is_nil(S.db(w).pending)
		assert.are.same({ "answer-aaaa" }, S.db(w).shownAnswers)
		assert.is_true(w.ns.UI.Window.isShown())
		assert.are.equal(0, w.reloads)
	end)

	it("a stale id is ignored silently and the pending card stays", function()
		local probe = wow.new()
		local w = loginWithInbox({ v = 1, id = "q1795392000-9", answeredAt = S.NOW,
			answer = answerFor(probe) })
		assert.are.equal("Waiting for the helper", w.ns.UI.Window.cards()[1].title)
		assert.is_not_nil(S.db(w).pending)
		assert.are.same({}, S.db(w).shownAnswers)
		assert.are.equal(1, #w.ns.UI.Window.cards())
	end)

	it("an answer with nothing pending is ignored", function()
		local probe = wow.new()
		local w = wow.new()
		w.ns.inboxData = { v = 1, id = ID, answeredAt = S.NOW, answer = answerFor(probe) }
		w:login(nil)
		assert.are.same({}, w.ns.UI.Window.cards())
		assert.are.same({}, S.db(w).shownAnswers)
	end)

	it("a file whose id matches but whose answer belongs to another question: nothing renders, and the card says so", function()
		local probe = wow.new()
		local text = S.answerText(probe, { answerId = "answer-bbbb", questionId = "q1795392000-9" })
		local w = loginWithInbox({ v = 1, id = ID, answeredAt = S.NOW, answer = text })
		assert.are.equal("Waiting for the helper", w.ns.UI.Window.cards()[1].title)
		assert.are.equal(1, #w.ns.UI.Window.cards())
		assert.is_not_nil(S.db(w).pending)
		assert.are.same({}, S.db(w).shownAnswers)
		assert.is_false(w:hasText("could not be read"))
		assert.is_true(w:hasText("The answer file holds an answer to another question, so it was not shown."))
	end)

	it("a file whose id matches and whose answer names no question renders and answers the pending question", function()
		local probe = wow.new()
		local text = S.answerText(probe, { answerId = "answer-cccc" })
		local w = loginWithInbox({ v = 1, id = ID, answeredAt = S.NOW, answer = text })
		assert.are.equal("Answer card", w.ns.UI.Window.cards()[1].title)
		assert.is_nil(S.db(w).pending)
		assert.are.same({ "answer-cccc" }, S.db(w).shownAnswers)
	end)

	it("an answered question does not come back at the next login", function()
		local probe = wow.new()
		local w = loginWithInbox({ v = 1, id = ID, answeredAt = S.NOW, answer = answerFor(probe) })
		assert.is_nil(S.db(w).pending)
		local again = wow.new()
		again.ns.inboxData = { v = 1, id = ID, answeredAt = S.NOW, answer = answerFor(probe) }
		again:login(S.db(w))
		-- the answer is not shown again; only the topic so far (9.8, follow-up questions) is in the window
		local titles = {}
		for _, c in ipairs(again.ns.UI.Window.cards()) do
			titles[#titles + 1] = c.title
		end
		assert.are.same({ "This topic so far" }, titles)
	end)

	it("a duplicate answerId is ignored and the pending card stays", function()
		local probe = wow.new()
		local db = pendingDb()
		db.shownAnswers = { "answer-aaaa" }
		local w = loginWithInbox({ v = 1, id = ID, answeredAt = S.NOW, answer = answerFor(probe) }, db)
		assert.are.equal("Waiting for the helper", w.ns.UI.Window.cards()[1].title)
		assert.is_not_nil(S.db(w).pending)
		assert.are.equal(1, #w.ns.UI.Window.cards())
	end)

	it("a corrupt answer shows the warning on the pending card", function()
		local w = loginWithInbox({ v = 1, id = ID, answeredAt = S.NOW, answer = "AO1.cards.9.00000000.broken" })
		local card = w.ns.UI.Window.cards()[1]
		assert.are.equal("Waiting for the helper", card.title)
		assert.is_true(w:hasText("The answer file could not be read: "))
		assert.is_not_nil(S.db(w).pending)
	end)

	it("an answer of the wrong kind counts as unreadable", function()
		local probe = wow.new()
		local snap = probe.ns.Snapshot.encode({})
		local w = loginWithInbox({ v = 1, id = ID, answeredAt = S.NOW, answer = snap })
		assert.is_true(w:hasText("The answer file could not be read: wrong_kind."))
	end)

	it("inbox data that breaks rule 1 is no answer", function()
		local probe = wow.new()
		local good = answerFor(probe)
		local cases = {
			"not a table",
			{ v = 2, id = ID, answeredAt = S.NOW, answer = good },
			{ v = 1, id = "short", answeredAt = S.NOW, answer = good },
			{ v = 1, id = "q1795392000-1 bad", answeredAt = S.NOW, answer = good },
			{ v = 1, id = ID, answeredAt = 1.5, answer = good },
			{ v = 1, id = ID, answeredAt = S.NOW, answer = 7 },
			{ v = 1, id = ID, answeredAt = S.NOW },
		}
		for i, inbox in ipairs(cases) do
			local w = loginWithInbox(inbox)
			assert.are.equal("Waiting for the helper", w.ns.UI.Window.cards()[1].title, "case " .. i)
			assert.is_not_nil(S.db(w).pending, "case " .. i)
			assert.is_false(w:hasText("could not be read"), "case " .. i)
		end
	end)

	it("inbox cards lose the three game-only actions", function()
		local probe = wow.new()
		local card = S.card(probe, "Inbox card")
		card.actions = {
			{ type = "ask_reload", label = "Ask", data = { question = "x" } },
			{ type = "open_companion", label = "Open", data = { question = "x" } },
			{ type = "load_answer", label = "Load", data = { id = ID } },
			{ type = "copy", label = "Copy", data = { text = "t" } },
		}
		local text = S.answerText(probe, { cards = { card }, questionId = ID })
		local w = loginWithInbox({ v = 1, id = ID, answeredAt = S.NOW, answer = text })
		assert.are.same({ "copy" }, S.actionTypes(w.ns.UI.Window.cards()[1]))
	end)

	it("nothing pending and no answer shows nothing and does not open the window", function()
		local w = wow.new()
		w:login(nil)
		assert.are.same({}, w.ns.UI.Window.cards())
	end)

	describe("fixtures", function()
		it("tests/fixtures/inbox/answer.lua sets ns.inboxData as the 9.8 template says", function()
			local path = "tests/fixtures/inbox/answer.lua"
			local f = io.open(path, "rb")
			if not f then
				pending("tests/fixtures/inbox/answer.lua is not there yet (unit F writes it)")
				return
			end
			f:close()
			local chunk = assert(loadfile(path))
			local ns = {}
			chunk("AzerothOracle", ns)
			assert.are.equal("table", type(ns.inboxData))
			assert.are.equal(1, ns.inboxData.v)
			assert.is_truthy(ns.inboxData.id:find("^[A-Za-z0-9_-]+$"))
			assert.is_true(#ns.inboxData.id >= 8 and #ns.inboxData.id <= 40)
			assert.is_true(ns.inboxData.answeredAt % 1 == 0)
			assert.are.equal("string", type(ns.inboxData.answer))
			local w = wow.new()
			local kind = w.ns.Codec.decode(ns.inboxData.answer, "cards")
			assert.are.equal("cards", kind)
		end)
	end)
end)
