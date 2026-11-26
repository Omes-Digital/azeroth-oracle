-- Helpers shared by the Game specs (unit E). Not a spec itself (busted only runs *_spec.lua files).

local wow = require("tests.lua.stub.wow")
local helper = require("tests.lua.helper")

local S = {}

S.NOW = helper.NOW
S.KEY = "Synthetic-Testchar"

-- A world after the client's start-up (SavedVariables, ADDON_LOADED, PLAYER_LOGIN).
function S.login(opts, savedVariables)
	local w = wow.new(opts)
	w:login(savedVariables)
	return w
end

function S.db(w)
	return w.env.AzerothOracleDB
end

-- A valid card of the given kind with one source.
function S.card(w, title, kind)
	local card = w.ns.Cards.new({ now = S.NOW }, kind or "answer", title or "Answer")
	card.sections[1] = { heading = "Heading", lines = w.ns.Json.array({ "A line of the answer." }) }
	card.sources[1] = { name = "Companion", note = "Test" }
	return card
end

-- AO1.cards text for a payload built from `o`: { answerId, questionId, cards, lookups }.
function S.answerText(w, o)
	o = o or {}
	local payload = {
		v = 1,
		answerId = o.answerId or "answer-0001",
		createdAt = S.NOW,
		build = "1.60.1.70959",
		cards = o.cards or { S.card(w, "Answer card") },
	}
	payload.questionId = o.questionId
	payload.lookups = o.lookups
	local text, err = w.ns.Codec.encode("cards", payload)
	assert(text, err and (err.code .. ": " .. err.message .. " " .. tostring(err.path)))
	return text
end

-- Sets what the client would have after Inbox.lua ran.
function S.inbox(w, id, answer, answeredAt)
	w.ns.inboxData = { v = 1, id = id, answeredAt = answeredAt or S.NOW + 42, answer = answer }
end

-- Titles of the cards in the window, newest first.
function S.titles(w)
	local out = {}
	for i, card in ipairs(w.ns.UI.Window.cards()) do
		out[i] = card.title
	end
	return out
end

function S.contains(list, value)
	for _, v in ipairs(list) do
		if v == value then
			return true
		end
	end
	return false
end

function S.actionTypes(card)
	local out = {}
	for _, a in ipairs(card.actions) do
		out[#out + 1] = a.type
	end
	return out
end

-- Registers a stand-in tool. The world must have been made with noTools = true when the name is one of the real
-- tools (the registry refuses a second registration of a name).
-- Runs a game tool as the lookup of an answer would (9.8): typed questions go to the helper, not to a tool.
function S.run(w, name, args)
	return w.ns.Runner.run(name, w.ns.Json.object(args or {}))
end

function S.tool(w, name, run, params)
	local ok, err = w.ns.Registry.register({
		name = name, description = "test tool " .. name, host = "lua", params = params or {}, run = run,
	})
	assert(ok, err and err.message)
end

-- A tool that returns a minimal valid card.
function S.simpleTool(w, name, title, calls)
	S.tool(w, name, function(ctx, args)
		if calls then
			calls[#calls + 1] = { ctx = ctx, args = args }
		end
		local card = w.ns.Cards.new(ctx, "whatnext", title or name)
		card.sections[1] = { lines = w.ns.Json.array({ "Result of " .. name }) }
		card.sources[1] = { name = "Test" }
		return card, {}
	end)
end

-- Auction house items for w.auction.items (tests/lua/stub/auction.lua). rows: { { unit, qty, own? }, ... }.
function S.commodity(rows, extra)
	local item = { commodity = true, rows = rows, known = true }
	for k, v in pairs(extra or {}) do
		item[k] = v
	end
	return item
end

-- listings: { { buyout, qty, own? }, ... }; extra.delayed = true: the item info arrives later.
function S.item(listings, extra)
	local item = { commodity = false, listings = listings, known = true }
	for k, v in pairs(extra or {}) do
		item[k] = v
	end
	if item.delayed then
		item.known = false
	end
	return item
end

-- Logs in with the auction house open.
function S.auctionLogin(opts, savedVariables)
	local w = S.login(opts, savedVariables)
	w.auction.open()
	return w
end

function S.lastPrinted(w)
	return w.printed[#w.printed]
end

function S.printedContains(w, needle)
	for _, line in ipairs(w.printed) do
		if line:find(needle, 1, true) then
			return true
		end
	end
	return false
end

-- The topmost shown card button with this text (the window's own Ask/Copy/Paste buttons are children of the
-- window frame, card buttons children of the scroll content).
function S.cardButton(w, text)
	for _, f in ipairs(w.frames) do
		if f._type == "Button" and f._shown and f._text == text and f._parent and f._parent._name ~= "AzerothOracleFrame" then
			return f
		end
	end
end

-- A frame by its name (the copy box is created on first use, so its global may not exist yet).
function S.named(w, name)
	for _, f in ipairs(w.frames) do
		if f._name == name then
			return f
		end
	end
end

return S
