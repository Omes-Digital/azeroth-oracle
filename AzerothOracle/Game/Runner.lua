local _, ns = ...
ns.Runner = ns.Runner or {}
local Runner = ns.Runner

-- Runs a tool through Registry.run inside a coroutine that is resumed once per frame (9.6). ctx.checkpoint yields
-- Registry.YIELD after 8 ms of work in a slice; Registry.run hands that yield to this coroutine, which resumes on
-- the next C_Timer.After(0). Nothing that may yield is ever called under pcall inside the coroutine (2.1). The
-- prices are collected in the same coroutine before the tool runs: a plan asks a price source for hundreds of
-- items, and the checkpoint runs between the batches.

local SLICE_MS = 8
local MAX_WARNINGS = 20

local current -- the run in flight: { co, ctx, name, question, id }
local counter = 0
local sliceStart = 0

local function checkpoint()
	if debugprofilestop() - sliceStart >= SLICE_MS then
		coroutine.yield(ns.Registry.YIELD)
	end
end

-- ctx.gear (11.4): the gear addons that are there and usable right now. Pawn judges the rows, GearQuest adds its
-- picks. The adapters guard every call into the other addon; the pcall here is for our own mistakes (this runs
-- before the tool's coroutine starts, so nothing can yield under it).
local function gearHooks()
	local adapters = ns.Adapters or {}
	local function usable(adapter, fn)
		if type(adapter) ~= "table" or type(adapter.available) ~= "function" or type(adapter[fn]) ~= "function" then
			return false
		end
		local ok, yes = pcall(adapter.available)
		return ok and yes == true
	end
	local gear
	local pawn, gearQuest = adapters.Pawn, adapters.GearQuest
	if usable(pawn, "judge") and type(pawn.scale) == "function" then
		-- Pawn judges only with a scale shown: without one it answers nothing for every item (9.5a)
		local ok, scale, scales = pcall(pawn.scale)
		if ok and type(scales) == "number" and scales >= 1 then
			local run = {} -- what the adapter finds out for this one card; gone with the ctx
			gear = { judge = { name = "Pawn", scale = scale, scales = scales, fn = function(itemId, group)
				return pawn.judge(itemId, group, run)
			end } }
		end
	end
	if usable(gearQuest, "picks") then
		gear = gear or {}
		gear.picks = { name = "GearQuest", fn = gearQuest.picks }
	end
	return gear
end

-- ctx.tsm (3.1): whether TradeSkillMaster is loaded, so that a card with no TSM price can say why (11.10). The
-- adapter guards its own calls; the pcall is for our mistakes, and nothing under it yields.
local function tsmLoaded()
	local tsm = ns.Adapters and ns.Adapters.TSM
	if type(tsm) ~= "table" or type(tsm.available) ~= "function" then
		return false
	end
	local ok, yes = pcall(tsm.available)
	return ok and yes == true
end

-- What the Ask action of a guide check asks the helper (11.8). The helper answers it with the same tool, run on
-- the snapshot that goes with the question.
local GUIDE_QUESTION = "Plan how I catch up with my RestedXP guide"

-- The question with the name `query` stood for replaced by `name`; just the name when the question does not hold
-- the query as it is (any case).
local function withName(question, query, name)
	if type(question) ~= "string" or query == "" then
		return name
	end
	local from, to = string.find(string.lower(question), string.lower(query), 1, true)
	if not from then
		return name
	end
	return string.sub(question, 1, from - 1) .. name .. string.sub(question, to + 1)
end

-- The Ask action (9.8) on the two cards that offer it: a lookup that found nothing asks the player's own words, a
-- guide check that read a guide asks for the catch-up plan.
local function withAsk(card, data, name, question)
	if type(data) ~= "table" then
		return
	end
	if name == "guide_check" and data.guide == true then
		question = GUIDE_QUESTION
	elseif name ~= "lookup" or data.matches ~= 0 or question == nil then
		return
	end
	-- a lookup that found no name: the nearest names of the game data (9.8)
	local near = {}
	if name == "lookup" and type(data.query) == "string" and type(card.sections) == "table" and #card.sections < 30 then
		near = ns.UI.Window.near(data.query, true)
		if #near > 0 then
			card.sections[#card.sections + 1] = { heading = "Did you mean", lines = ns.Json.array(near) }
		end
	end
	if type(card.actions) ~= "table" or #card.actions >= 8 then
		return
	end
	local action = ns.Ask.action(question)
	if action then
		card.actions[#card.actions + 1] = action
	end
	-- each name of Did you mean is a button that puts the question, with that name for the one not found, into
	-- the box; nothing runs until the player sends it (9.8)
	if #near > 0 then
		ns.Slash.addFills(card, near, function(text)
			return withName(question, data.query, text)
		end)
	end
end

-- Final touches on a finished card (data-age warnings, the Ask action), then the window.
local function deliver(run, card, data)
	local base = ns.Util.copy(card)
	ns.DataLoader.addWarnings(card) -- Window.addCard adds them too; here they keep their place before run.warn
	if run.warn and type(card.warnings) == "table" and #card.warnings < MAX_WARNINGS then
		card.warnings[#card.warnings + 1] = run.warn
	end
	withAsk(card, data, run.name, run.question)
	if not ns.Cards.validate(card) then
		card = base
	end
	-- `run`: this is the card of the run in flight, so the window's working state ends with it (9.8). A card that
	-- arrives otherwise while a run goes on (Help, a scan summary, an Ask card) leaves that state as it is.
	ns.UI.Window.addCard(card, { show = true, run = true, behind = run.behind })
end

-- The lookups of an answer waiting to run (9.8): { name, args, behind }, run one after another.
local queue = {}

local function nextLookup()
	local item = table.remove(queue, 1)
	if item then
		Runner.run(item.name, item.args, nil, { behind = item.behind, quiet = true })
	end
end

local function finish(run, ok, card, data)
	current = nil
	if not ok or type(card) ~= "table" then
		card = ns.Cards.fail(run.ctx, "The " .. run.name .. " tool stopped unexpectedly: " .. tostring(card))
		data = nil
	end
	deliver(run, card, data)
	nextLookup()
end

local function step(run)
	if run ~= current then
		return
	end
	if not ns.Safe.outOfCombat() then
		current = nil
		queue = {}
		ns.UI.Window.setWorking(false)
		ns.Safe.say("stopped, combat started.")
		return
	end
	sliceStart = debugprofilestop()
	local ok, card, data = coroutine.resume(run.co)
	if not ok or coroutine.status(run.co) == "dead" then
		return finish(run, ok, card, data)
	end
	C_Timer.After(0, function()
		step(run)
	end)
end

-- The price book of the run: ctx.prices, or run.warn when the collection failed. Runs inside the run's coroutine.
-- PriceSources.collect gets a coroutine of its own, so that a mistake in it is a warning on the card and not the
-- end of the run, while its checkpoint may still yield: a yield comes out of coroutine.resume here and is handed
-- on to the frame loop, which pcall would not allow.
local function collectPrices(run, data, name, args, snap)
	local PS, Tools = ns.PriceSources, ns.Tools
	if not (PS and type(PS.collect) == "function" and Tools and type(Tools.priceItems) == "function") then
		return
	end
	local ok, ids, detail = pcall(Tools.priceItems, data, name, args, snap) -- nothing in it yields
	if not ok or type(ids) ~= "table" then
		return
	end
	local co = coroutine.create(PS.collect)
	local ok2, book = coroutine.resume(co, ids, run.ctx.now, { checkpoint = checkpoint, detail = detail })
	while ok2 and coroutine.status(co) == "suspended" do
		coroutine.yield(book) -- Registry.YIELD from the checkpoint: wait for the next frame
		ok2, book = coroutine.resume(co)
	end
	if ok2 and type(book) == "table" then
		run.ctx.prices = book
	else
		run.warn = "Prices could not be collected: " .. ns.Util.utf8Cut(tostring(book), 200)
	end
end

-- 9.7: a data load failure gives a `missing` card (what is missing and how to get it).
function Runner.showMissing()
	local why = ns.DataLoader.status().reason
	local card = ns.Cards.missing({ now = time() }, "Game data not loaded",
		"The baked game data (AzerothOracle_Data) could not be loaded: " .. tostring(why) .. ".",
		"Check that the AzerothOracle_Data folder is installed and enabled, then click Reload. "
			.. "Questions still go to the helper; the game cannot show its own cards for the answer's lookups.")
	ns.UI.Window.addCard(card, { show = true })
end

-- Runner.run(name, args, question?, opts?) -> true when the tool started (its card arrives over the next frames).
-- opts.behind puts the card that many cards from the front (a lookup of an answer); opts.quiet leaves the window
-- on the card it shows instead of "Working".
function Runner.run(name, args, question, opts)
	local S = ns.Safe
	if not S.outOfCombat() then
		S.say("not in combat.")
		return false
	end
	local now = time()
	local data = ns.DataLoader.load()
	if not data then
		Runner.showMissing()
		return false
	end

	local ctx = {
		data = data,
		snapshot = nil,
		prices = nil,
		now = now,
		clientBuild = S.clientBuild(),
		host = "game",
		rules = { skillUp = (ns.Rules and ns.Rules.DEFAULT) or "classic-linear-v1" },
		limits = { simRuns = 500, simSeed = 20261123 }, -- no label cap: the work budget (maxWork) bounds a solve
		checkpoint = checkpoint,
		gear = gearHooks(), -- nil without Pawn and GearQuest
		tsm = tsmLoaded(),
		-- the parts switched off in Settings, by name (3.1): a card says "switched off in Settings" for them.
		-- Nothing else of the settings reaches a tool.
		off = ns.Parts.offParts(),
	}
	-- the guide part is copied out of RestedXP only for the tool that reads it
	local snap = ns.Snapshot.build({ guide = name == "guide_check" })
	if snap then
		ctx.snapshot = snap
	end
	counter = counter + 1
	local run = { id = counter, name = name, question = question, ctx = ctx, behind = opts and opts.behind or nil }
	run.co = coroutine.create(function()
		collectPrices(run, data, name, args, snap)
		return ns.Registry.run(ctx, name, args)
	end)
	current = run
	if not (opts and opts.quiet) then
		ns.UI.Window.setWorking(true) -- "Working ..." until the card arrives (Window.addCard) or the run stops
	end
	step(run)
	return true
end

-- The lookups of an answer (5.1 `lookups`, 9.8): the tools the model used, run again by the game with its live
-- data, Pawn and its buttons. `shown` is how many cards of the answer are in front. Each lookup the game has no tool
-- for, or whose args its tool refuses, is left out. Returns the number queued and the number left out, or false,
-- "combat" in combat (nothing is queued).
function Runner.lookups(list, shown)
	if type(list) ~= "table" or #list == 0 then
		return 0, 0
	end
	if not ns.Safe.outOfCombat() then
		return false, "combat"
	end
	local queued, left = 0, 0
	for _, item in ipairs(list) do
		local ok = type(item) == "table" and type(item.tool) == "string" and ns.Registry.get(item.tool) ~= nil
			and (ns.Registry.validateArgs(item.tool, item.args))
		if ok then
			queued = queued + 1
			queue[#queue + 1] = { name = item.tool, args = item.args, behind = shown + queued - 1 }
		else
			left = left + 1
		end
	end
	if not current then
		nextLookup()
	end
	return queued, left
end

-- The Refresh button of the Home view (9.6): reads every part that needs no open window, saves when something
-- changed (9.7), and shows the card "What the addon knows" (11.9). It reads only: no window is opened, nothing is
-- asked of the server, no header is expanded. Never in combat and never while a tool runs: returns false, "combat"
-- or false, "busy", what (Runner.running) then, with nothing read and nothing printed, and the window says so
-- beside the button. One build, so at most one older save of another character is decoded; the steps of
-- Game/Parts.lua look at the rest and start again here. There is one such card at a time: the new one takes the
-- place of the one before.
function Runner.refresh()
	local S = ns.Safe
	if not S.outOfCombat() then
		return false, "combat"
	end
	if current then
		return false, "busy", Runner.running() -- the tool's card would take the place of this one a frame later
	end
	-- The spells part needs the game data; without it the card says what is missing. The first click of a session
	-- pays for the load (9.6).
	ns.DataLoader.load()
	local now = time()
	local info = {}
	local text, snap, _, changed = ns.Snapshot.save()
	if text then
		info.saved = changed and "saved" or "unchanged"
	else
		info.saved = "failed"
		info.message = type(snap) == "table" and snap.message or nil
		snap = ns.Snapshot.build({}) -- what could be read, although it could not be saved
	end
	info.waiting = ns.Init.partOn("others") and ns.Parts.othersWaiting() or 0
	-- which parts are switched off: said on this card only, which never leaves the game (9.8)
	info.off = {}
	for name in pairs(ns.Init.PARTS) do
		info.off[name] = not ns.Init.partOn(name) or nil
	end
	local ctx = { data = ns.DataLoader.peek(), snapshot = snap or nil, now = now, clientBuild = S.clientBuild(),
		host = "game" }
	ns.UI.Window.addCard(ns.Tools.knownCard(ctx, info), { show = true, known = true })
	if ns.Init.partOn("others") then
		ns.UI.Window.setOthers(info.waiting)
		ns.Parts.othersStart()
	end
	return true
end

-- Stops a run in flight (combat started, or a newer run replaced it). The coroutine is simply never resumed.
function Runner.abort(reason)
	queue = {}
	if current then
		current = nil
		ns.UI.Window.setWorking(false)
		if reason == "combat" then
			ns.Safe.say("stopped, combat started.")
		end
		return true
	end
	return false
end

function Runner.busy()
	return current ~= nil
end

-- What runs: "question" for a tool a typed question started, "tool" for one a tile or a card started, or nil.
function Runner.running()
	if not current then
		return nil
	end
	return current.question ~= nil and "question" or "tool"
end
