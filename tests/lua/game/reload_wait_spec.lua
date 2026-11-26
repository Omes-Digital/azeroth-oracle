local S = require("tests.lua.stub.support")
local wow = require("tests.lua.stub.wow")

-- Reload mode says what it knows about the answer (9.8): the game cannot see the helper, but it knows how long
-- the last answers took and whether a Load the answer click found nothing.

local ID = "q1795392000-1"

local function pendingDb(o)
	o = o or {}
	return {
		v = 1, askSeq = 1, settings = { transport = "reload" }, answerTimes = o.answerTimes,
		pending = { id = ID, text = "my question", askedAt = o.askedAt or S.NOW, key = S.KEY, snapshot = "x",
			loadedAt = o.loadedAt },
	}
end

local function login(db, inbox, epoch)
	local w = wow.new()
	if epoch then
		w.epoch = epoch
	end
	w.ns.inboxData = inbox
	w:login(db)
	return w
end

local function answerFor(id)
	return S.answerText(wow.new(), { answerId = "answer-" .. id, questionId = id })
end

describe("Reload mode says what it knows (9.8)", function()
	it("without earlier answers the waiting card says the helper page shows when it is ready", function()
		local w = login(pendingDb())
		assert.is_true(w:hasText("The game cannot see the helper. Its page shows when the answer is ready."))
		assert.is_false(w:hasText("lately"))
	end)

	it("an answer loaded at login records how long it took, and the next waiting card names the typical time", function()
		local w = login(pendingDb({ askedAt = S.NOW - 40 }), { v = 1, id = ID, answeredAt = S.NOW - 18,
			answer = answerFor(ID) })
		assert.are.same({ 22 }, S.db(w).answerTimes)
		local db = S.db(w)
		db.answerTimes = { 22, 30, 12 }
		db.pending = pendingDb().pending
		local again = login(db)
		assert.is_true(again:hasText("Answers took about 22 s lately."))
	end)

	it("keeps the last five times and drops what is not a time", function()
		local w = login(pendingDb({ askedAt = S.NOW - 10, answerTimes = { 1, 2, 3, 4, 5, "x", -3 } }),
			{ v = 1, id = ID, answeredAt = S.NOW, answer = answerFor(ID) })
		assert.are.same({ 2, 3, 4, 5, 10 }, S.db(w).answerTimes)
	end)

	it("an early Load the answer does not reload but says it is probably not ready; a second click loads", function()
		local w = login(pendingDb({ askedAt = S.NOW - 5, answerTimes = { 20, 20, 20 } }))
		w:click(S.cardButton(w, "Load the answer"))
		assert.are.equal(0, w.reloads)
		assert.is_true(w:hasText("Asked 5s ago. Answers took about 20 s lately, so it is probably not ready. "
			.. "Click Load the answer again to load anyway."))
		w:click(S.cardButton(w, "Load the answer"))
		assert.are.equal(1, w.reloads)
	end)

	it("Load the answer after the typical time reloads at once", function()
		local w = login(pendingDb({ askedAt = S.NOW - 25, answerTimes = { 20, 20, 20 } }))
		w:click(S.cardButton(w, "Load the answer"))
		assert.are.equal(1, w.reloads)
	end)

	it("without earlier times Load the answer reloads at once", function()
		local w = login(pendingDb({ askedAt = S.NOW - 1 }))
		w:click(S.cardButton(w, "Load the answer"))
		assert.are.equal(1, w.reloads)
	end)

	it("a Load the answer reload that found no answer says so on the waiting card, once", function()
		local w = login(pendingDb({ askedAt = S.NOW - 30 }))
		w:click(S.cardButton(w, "Load the answer"))
		assert.is_number(S.db(w).pending.loadedAt)
		local after = login(S.db(w), { v = 1, id = "q1795391000-7", answeredAt = S.NOW, answer = answerFor("q1795391000-7") })
		assert.is_true(after:hasText("The helper had not answered yet when you clicked Load the answer."))
		assert.is_nil(S.db(after).pending.loadedAt)
		local later = login(S.db(after))
		assert.is_false(later:hasText("had not answered yet"))
	end)
end)
