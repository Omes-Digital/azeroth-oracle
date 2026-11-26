local _, ns = ...
ns.Ask = ns.Ask or {}
local Ask = ns.Ask

-- Asking from inside the game (9.8). The addon cannot open a connection; the helper does that.
-- Reload transport: the question and a snapshot wait in SavedVariables, one click reloads to send them, a second
-- click reloads to load Inbox.lua. Paste transport: copy box out, paste box in.
-- The interface reloads in exactly three places, Ask.submit, Ask.loadAnswer and Ask.reload: the click handlers of
-- the ask_reload and load_answer buttons (UI/CardView.lua) and of the window's Reload button (UI/Window.lua). No
-- event, timer or slash handler reaches them.

local MAX_QUESTION = 500
local ASK_PRICES = 100 -- newest price entries a copied question carries (9.8)
local MAX_SHOWN = 20
-- what a card that came from outside the game keeps of its actions (5.1)
local KEPT_ACTIONS = { copy = true }
local ID_PATTERN = "^[A-Za-z0-9_-]+$"
-- the thread of a topic (9.8): turns kept per character, turns sent with a question, characters of an answer kept
local THREAD_KEEP = 6
local THREAD_SEND = 4
local THREAD_ANSWER = 1500
-- the question last copied out in this session: a pasted answer is its turn
local lastAsked

local function db()
	return ns.Init.db()
end

local function builtinSource()
	return { name = "Azeroth Oracle", note = "Built-in answer" }
end

local function now()
	return time()
end

-- A question as the player typed it: control characters become spaces, ends trimmed. nil when it is empty or
-- longer than 500 characters.
function Ask.normalize(question)
	if type(question) ~= "string" or ns.Safe.isSecret(question) then
		return nil
	end
	local q = ns.Util.trim((string.gsub(ns.Util.utf8Sanitize(question), "[%z\1-\31\127]", " ")))
	local n = ns.Util.utf8Len(q)
	if n < 1 or n > MAX_QUESTION then
		return nil
	end
	return q
end

function Ask.transport()
	return db().settings.transport
end

-- Whether the question with this id is the one that waits for an answer.
function Ask.waiting(id)
	local pending = db().pending
	return pending ~= nil and id ~= nil and pending.id == id
end

-- When the waiting question `id` was asked, or nil: the window counts the seconds from it (9.8).
function Ask.askedAt(id)
	local pending = db().pending
	if Ask.waiting(id) and type(pending.askedAt) == "number" then
		return pending.askedAt
	end
	return nil
end

-- When the helper wrote the answer file the last load read, or nil. It says nothing of now: the game cannot see
-- whether the helper runs (9.8).
-- Only an answer file of the shape the login takes (inboxAnswer, below) counts.
local inboxAnswer

function Ask.helperWrote()
	local inbox = inboxAnswer()
	if inbox and inbox.answeredAt > 0 then
		return inbox.answeredAt
	end
	return nil
end

function Ask.setTransport(mode)
	if mode ~= "reload" and mode ~= "paste" then
		return false
	end
	db().settings.transport = mode
	return true
end

local function transportWords(mode)
	return mode == "paste" and "copy and paste" or "reload"
end

-- "Azeroth Oracle: questions go to the helper by <reload / copy and paste>."
function Ask.transportLine(mode)
	return "questions go to the helper by " .. transportWords(mode or Ask.transport()) .. "."
end

local function newCard(kind, title)
	local card = ns.Cards.new({ now = now() }, kind, title)
	card.sources[1] = builtinSource()
	return card
end

---------------------------------------------------------------------------------------------------
-- the thread of a topic (9.8)

-- AzerothOracleDB.chars[key].thread: a list of {question, answer, at}, oldest first. The player's own words and the
-- answers' text, nothing else; Game/Snapshot.lua does not read the field, so no snapshot holds it.
local function threadList(create)
	local key = ns.Snapshot.key()
	local record = key and ns.Snapshot.chars(key, create)
	if type(record) ~= "table" then
		return nil
	end
	if type(record.thread) ~= "table" then
		if not create then
			return nil
		end
		record.thread = {}
	end
	return record.thread
end

-- The turns of this character's thread, oldest first, as copies; a malformed turn is left out.
function Ask.thread()
	local out = {}
	for _, t in ipairs(threadList(false) or {}) do
		if type(t) == "table" and type(t.question) == "string" and type(t.answer) == "string" then
			out[#out + 1] = { question = t.question, answer = t.answer, at = t.at }
		end
	end
	return out
end

-- The newest turns as a question carries them ({question, answer} only), or nil without any.
local function threadToSend()
	local t = Ask.thread()
	if #t == 0 then
		return nil
	end
	local out = {}
	for i = math.max(1, #t - THREAD_SEND + 1), #t do
		out[#out + 1] = { question = t[i].question, answer = t[i].answer }
	end
	return out
end

-- The text of an answer's cards for its turn: titles, headings, lines and table rows, one per line, cut to
-- THREAD_ANSWER characters. A secret value is never read.
local function answerText(cards)
	local parts = {}
	local function add(v)
		if not ns.Safe.isSecret(v) and type(v) == "string" then
			local line = ns.Util.trim((string.gsub(v, "[%z\1-\31\127]", " ")))
			if line ~= "" then
				parts[#parts + 1] = line
			end
		end
	end
	for _, card in ipairs(cards) do
		if type(card) == "table" then
			add(card.title)
			for _, section in ipairs(type(card.sections) == "table" and card.sections or {}) do
				if type(section) == "table" then
					add(section.heading)
					for _, line in ipairs(type(section.lines) == "table" and section.lines or {}) do
						add(line)
					end
					local rows = type(section.table) == "table" and section.table.rows
					for _, row in ipairs(type(rows) == "table" and rows or {}) do
						local cells = {}
						for _, cell in ipairs(type(row) == "table" and row or {}) do
							if not ns.Safe.isSecret(cell) and (type(cell) == "string" or type(cell) == "number") then
								cells[#cells + 1] = tostring(cell)
							end
						end
						add(table.concat(cells, "  "))
					end
				end
			end
		end
	end
	return ns.Util.utf8Cut(table.concat(parts, "\n"), THREAD_ANSWER)
end

-- A turn for `question` and the answer's `cards`; the oldest goes past THREAD_KEEP.
local function addTurn(question, cards)
	local q = Ask.normalize(question)
	local text = q and answerText(cards) or ""
	if text == "" then
		return
	end
	local list = threadList(true)
	if not list then
		return
	end
	list[#list + 1] = { question = q, answer = text, at = now() }
	while #list > THREAD_KEEP do
		table.remove(list, 1)
	end
end

-- The window's New topic button (9.6): the thread goes, so the next question starts fresh.
function Ask.newTopic()
	local list = threadList(false)
	if list then
		local key = ns.Snapshot.key()
		ns.Snapshot.chars(key, false).thread = nil
	end
	lastAsked = nil
	ns.Safe.say("new topic. Your next question starts fresh.")
	return true
end

-- "This topic so far": a section per turn, the question as its heading. nil without a thread.
function Ask.threadCard()
	local t = Ask.thread()
	if #t == 0 then
		return nil
	end
	local card = newCard("answer", "This topic so far")
	for i, turn in ipairs(t) do
		local lines = {}
		for line in string.gmatch(turn.answer, "[^\n]+") do
			if #lines < 60 then
				lines[#lines + 1] = ns.Util.utf8Cut(line, 400)
			end
		end
		if #lines == 0 then
			lines[1] = "(no text)"
		end
		card.sections[i] = { heading = ns.Util.utf8Cut(turn.question, 120), lines = ns.Json.array(lines) }
	end
	card.sections[#card.sections + 1] = { lines = ns.Json.array({
		"Your next question goes to the helper with these. Click New topic, beside Ask, to start fresh." }) }
	return card
end

-- The "Ask" action for the current transport (9.8).
function Ask.action(question)
	local q = Ask.normalize(question)
	if not q then
		return nil
	end
	local kind = Ask.transport() == "paste" and "open_companion" or "ask_reload"
	return { type = kind, label = "Ask", data = { question = q } }
end

-- The Ask card (kind help, 9.8): every question goes to the helper; the card's Ask sends it.
function Ask.card(question)
	local q = Ask.normalize(question)
	if not q then
		return nil
	end
	local reload = Ask.transport() == "reload"
	local card = newCard("help", "Ask the helper")
	local lines = {
		ns.Util.utf8Cut("Question: " .. q, 400),
		"Ask sends this to the helper on your computer.",
	}
	if reload then
		lines[#lines + 1] = "Your UI reloads now, and once more when you load the answer."
	end
	card.sections[1] = { heading = "Question", lines = ns.Json.array(lines) }
	card.actions[1] = Ask.action(q)
	return card
end

-- The typical time an answer took lately: the median of `answerTimes`, or nil with none recorded (9.8).
function Ask.typicalWait()
	local times = {}
	for i, t in ipairs(db().answerTimes or {}) do
		times[i] = t
	end
	if #times == 0 then
		return nil
	end
	table.sort(times)
	return times[math.floor((#times + 1) / 2)]
end

local function recordWait(seconds)
	if not ns.Util.isInteger(seconds) or seconds < 0 or seconds > 3600 then
		return
	end
	local times = db().answerTimes
	times[#times + 1] = seconds
	while #times > 5 do
		table.remove(times, 1)
	end
end

function Ask.pendingCard(pending, warning)
	local card = newCard("pending", "Waiting for the helper")
	local asked = ns.Util.age(now() - pending.askedAt)
	local clean = string.gsub(ns.Util.utf8Sanitize(pending.text), "[%z\1-\31\127]", " ")
	local typical = Ask.typicalWait()
	local lines = {
		ns.Util.utf8Cut("Question: " .. clean, 400),
		"Asked " .. asked .. " ago",
		"The game cannot see the helper. Its page shows when the answer is ready.",
	}
	if typical then
		lines[#lines + 1] = "Answers took about " .. typical .. " s lately."
	end
	lines[#lines + 1] = "Then click Load the answer. Your UI reloads once."
	lines[#lines + 1] = "Click Cancel to drop the question."
	card.sections[1] = { lines = ns.Json.array(lines) }
	card.actions[1] = { type = "load_answer", label = "Load the answer", data = { id = pending.id } }
	if warning then
		card.warnings[1] = warning
	end
	return card
end

local function show(card)
	ns.UI.Window.addCard(card, { show = true })
end

---------------------------------------------------------------------------------------------------
-- asking

-- Paste transport: the copy box with an AO1.ask text. Nothing is stored and nothing reloads.
function Ask.copyOut(question)
	local q = Ask.normalize(question)
	if not q then
		ns.Safe.say("a question needs 1 to " .. MAX_QUESTION .. " characters.")
		return false
	end
	local snapText, snapshot = ns.Snapshot.encode({ forCopy = true })
	if not snapText then
		ns.Safe.say("the snapshot could not be built: " .. tostring(snapshot and snapshot.message))
		return false
	end
	local ask = { v = 1, question = q, snapshot = snapshot, thread = threadToSend() }
	local okBook, book = pcall(ns.PriceSources.forAsk, ASK_PRICES)
	ask.prices = okBook and type(book) == "table" and book or nil
	local text, cerr = ns.Codec.encode("ask", ask)
	-- what does not fit goes, prices first, then the thread
	if not text and ask.prices then
		ask.prices = nil
		text, cerr = ns.Codec.encode("ask", ask)
	end
	if not text and ask.thread then
		ask.thread = nil
		text, cerr = ns.Codec.encode("ask", ask)
	end
	if not text then
		ns.Safe.say("the question could not be encoded: " .. tostring(cerr and cerr.message))
		return false
	end
	lastAsked = q
	ns.UI.CopyBox.showCopy(text, "Press Ctrl+C, then click Paste answer and press Ctrl+V once the helper has answered. "
		.. "Without the helper's clipboard bridge, paste this into the helper page first.", { answer = true })
	return true
end

-- The click handler of the open_companion action (paste transport, 9.8): the copy box, never a reload, whatever
-- the transport is by now. Refuses in combat like submit.
function Ask.openCompanion(question)
	if not ns.Safe.outOfCombat() then
		ns.Safe.say("not in combat.")
		return false
	end
	return Ask.copyOut(question)
end

-- The click handler of the ask_reload action. Reload mode stores `pending` and calls ReloadUI once.
function Ask.submit(question)
	if not ns.Safe.outOfCombat() then
		ns.Safe.say("not in combat.")
		return false
	end
	local q = Ask.normalize(question)
	if not q then
		ns.Safe.say("a question needs 1 to " .. MAX_QUESTION .. " characters.")
		return false
	end
	if Ask.transport() == "paste" then
		return Ask.copyOut(q)
	end
	-- The companion skips a pending question without a string key (12.7): store none rather than wait forever.
	local key = ns.Snapshot.key()
	if not key then
		ns.Safe.say("your character name or realm could not be read. Open Settings in the window and click the "
			.. "Questions button to switch to copy and paste.")
		return false
	end
	local text, snapshot = ns.Snapshot.encode({})
	if not text then
		ns.Safe.say("the snapshot could not be built: " .. tostring(snapshot and snapshot.message))
		return false
	end
	local d = db()
	d.askSeq = (d.askSeq >= 999999) and 1 or (d.askSeq + 1)
	local askedAt = now()
	d.pending = {
		id = "q" .. askedAt .. "-" .. d.askSeq,
		text = q,
		askedAt = askedAt,
		key = key,
		snapshot = text,
		thread = threadToSend(),
	}
	local reload = ns.Safe.api(nil, "ReloadUI")
	if reload then
		reload()
	end
	-- Still running means the reload did not happen (blocked): tell the player what to do.
	local card = newCard("help", "Question stored")
	card.sections[1] = { lines = ns.Json.array({ "Your interface did not reload. Click Reload to send the question." }) }
	show(card)
	return true
end

-- The click handler of the load_answer action. 9.8 says: refuse in combat, then reload. For the waiting question,
-- a first click before the typical answer time does not reload but says the answer is probably not ready; a
-- second click loads anyway. The login rules decide what an answer is worth.
function Ask.loadAnswer(id)
	if not ns.Safe.outOfCombat() then
		ns.Safe.say("not in combat.")
		return false
	end
	local reload = ns.Safe.api(nil, "ReloadUI")
	if not reload then
		return false
	end
	local pending = db().pending
	if pending and Ask.waiting(id) then
		-- before the typical time, the first click says the answer is probably not ready; the second loads (9.8)
		local typical = Ask.typicalWait()
		local waited = now() - pending.askedAt
		if typical and waited < typical and not pending.early then
			pending.early = true
			local card = Ask.pendingCard(pending, "Asked " .. ns.Util.age(waited) .. " ago. Answers took about "
				.. typical .. " s lately, so it is probably not ready. Click Load the answer again to load anyway.")
			show(card)
			return true
		end
		pending.early = nil
		pending.loadedAt = now()
	end
	reload()
	return true
end

-- The click handler of the window's Reload button (9.6): the player asked for the reload, so it happens now. The
-- game then reads the price file the helper wrote (9.9) and Inbox.lua. Refuses in combat like the two above.
function Ask.reload()
	if not ns.Safe.outOfCombat() then
		ns.Safe.say("not in combat.")
		return false
	end
	local reload = ns.Safe.api(nil, "ReloadUI")
	if not reload then
		return false
	end
	reload()
	return true
end

-- Drops the waiting question: the Cancel button of the waiting card (UI/CardView.lua) and /oracle cancel. The
-- card of that question leaves the window with it.
function Ask.cancel()
	local d = db()
	local pending = d.pending
	if pending then
		d.pending = nil
		ns.UI.Window.dropWaiting(pending.id)
		ns.Safe.say("question dropped.")
		return true
	end
	ns.Safe.say("no question is waiting.")
	return false
end

---------------------------------------------------------------------------------------------------
-- answers

local function remember(answerId)
	local shown = db().shownAnswers
	shown[#shown + 1] = answerId
	while #shown > MAX_SHOWN do
		table.remove(shown, 1)
	end
end

local function wasShown(answerId)
	for _, id in ipairs(db().shownAnswers) do
		if id == answerId then
			return true
		end
	end
	return false
end

-- What the game keeps of a card that came from outside it (5.1): its text. The ids of `refs` and of every
-- `table.items` could be invented (the window would draw that item's icon and tooltip), and of the actions only
-- `copy` stays: a scan, a waypoint, a list, a fill or a game-only action is made by the game itself.
local function outsideCard(card)
	local copy = ns.Util.copy(card)
	copy.refs = nil
	local kept = ns.Json.array({})
	for _, action in ipairs(copy.actions or {}) do
		if type(action) == "table" and KEPT_ACTIONS[action.type] then
			kept[#kept + 1] = action
		end
	end
	copy.actions = kept
	local function noItems(section)
		if type(section) ~= "table" then
			return
		end
		if type(section.table) == "table" then
			section.table.items = nil
		end
		for _, inner in ipairs(type(section.columns) == "table" and section.columns or {}) do
			noItems(inner)
		end
	end
	for _, section in ipairs(copy.sections or {}) do
		noItems(section)
	end
	return copy
end

-- Renders the cards of a decoded answer payload, each as outsideCard leaves it. origin is "inbox" or "paste".
-- Returns the number of cards shown.
-- `question`: what the answer answers, for the thread (9.8); else the pending question it names, else the question
-- copied out last when the answer was pasted.
function Ask.acceptAnswer(payload, origin, question)
	if type(payload) ~= "table" or type(payload.cards) ~= "table" then
		return 0
	end
	local pend = db().pending
	if not question and type(pend) == "table" and payload.questionId ~= nil and payload.questionId == pend.id then
		question = pend.text
	end
	if origin == "paste" then
		question = question or lastAsked
		lastAsked = nil
	end
	addTurn(question, payload.cards)
	local count = 0
	-- the lookups the model used run again in the game, behind the answer (9.8); what cannot run is said on the
	-- answer's first card, which is added last
	local lookups = type(payload.lookups) == "table" and payload.lookups or {}
	local warning
	if #lookups > 0 and not ns.Safe.outOfCombat() then
		warning = "The game's own cards for this answer were not built: you were in combat. Paste the answer again after."
		lookups = {}
	end
	-- last card first: the window puts each new card in front, so the answer opens on its first card
	for i = #payload.cards, 1, -1 do
		local card = outsideCard(payload.cards[i])
		if i == 1 then
			local left = 0
			for _, item in ipairs(lookups) do
				local known = type(item) == "table" and type(item.tool) == "string" and ns.Registry.get(item.tool) ~= nil
				if not (known and ns.Registry.validateArgs(item.tool, item.args)) then
					left = left + 1
				end
			end
			if left > 0 then
				warning = left .. " of the answer's lookups could not run in the game."
			end
			if warning and type(card.warnings) == "table" and #card.warnings < 10 then
				card.warnings[#card.warnings + 1] = warning
			end
		end
		ns.UI.Window.addCard(card, { show = true, origin = origin })
		count = count + 1
	end
	ns.Runner.lookups(lookups, count)
	-- 9.8: only an answer to the pending question removes it (a pasted answer for an older question does not).
	local d = db()
	local pending = d.pending
	if pending and payload.questionId == pending.id then
		d.pending = nil
	end
	if type(payload.answerId) == "string" then
		remember(payload.answerId)
	end
	return count
end

function inboxAnswer()
	local d = ns.inboxData
	if type(d) ~= "table" or d.v ~= 1 or type(d.id) ~= "string" or type(d.answer) ~= "string"
		or not ns.Util.isInteger(d.answeredAt) then
		return nil
	end
	local n = #d.id
	if n < 8 or n > 40 or not string.find(d.id, ID_PATTERN) then
		return nil
	end
	return d
end

-- PLAYER_LOGIN: the topic so far (9.8), then the seven rules of 9.8, whose cards come in front of it.
function Ask.onLogin()
	local topic = Ask.threadCard()
	if topic then
		ns.UI.Window.addCard(topic)
	end
	local d = db()
	local pending = d.pending
	local inbox = inboxAnswer()
	local warning
	if inbox and pending and inbox.id == pending.id then
		local kind, payload = ns.Codec.decode(inbox.answer, "cards")
		if not kind then
			warning = "The answer file could not be read: " .. tostring(payload.code) .. "."
		elseif wasShown(payload.answerId) then
			warning = nil -- duplicate: ignored, the pending card stays
		elseif payload.questionId ~= nil and payload.questionId ~= pending.id then
			-- the file id matched but the answer inside belongs to another question: not shown, and the card says so
			warning = "The answer file holds an answer to another question, so it was not shown."
		else
			recordWait(inbox.answeredAt - pending.askedAt)
			Ask.acceptAnswer(payload, "inbox", pending.text)
			d.pending = nil -- rule 6: the question is answered (the file id matched), whatever the payload says
			return
		end
	end
	if d.pending then
		-- a Load the answer reload that found no answer for this question says so, once (9.8)
		if d.pending.loadedAt and not warning then
			warning = "The helper had not answered yet when you clicked Load the answer."
		end
		d.pending.loadedAt = nil
		d.pending.early = nil
		show(Ask.pendingCard(d.pending, warning))
	end
end
