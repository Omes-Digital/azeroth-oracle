local _, ns = ...
ns.Adapters = ns.Adapters or {}
ns.Adapters.RestedXP = ns.Adapters.RestedXP or {}
local Adapter = ns.Adapters.RestedXP

-- The player's active RestedXP guide as plain data (docs/preflight/04-addon-apis.md section 4.6, contract 9.5c).
-- RestedXP Guides is CC BY-NC-SA and some of its guides are paid. We read two of its tables at run time, RXP (its
-- addon table) and RXPCData (its saved variables for the character), and copy numbers out of them: quest, item and
-- flight point ids, counts, levels, and the guide's title. No step text, quest title, note or other word of a guide
-- is read. Nothing is kept between two calls, and what is built here is new tables only.
--
-- Every read of a table of RestedXP is a rawget, flightPaths is walked with next, and the steps are counted with
-- rawget too, never with #. So no metamethod of RestedXP's runs here: a table that keeps its values behind __index
-- reads as empty, which gives "no guide".
--
-- Never done: a write to any table of RestedXP, a call of any of its functions, following an element's `step` (the
-- reference back to its step). RXP.IsStepShown is not called either: on this client it writes a setting of
-- RestedXP's own (RXPGuides.lua:2515-2524). RestedXP keeps only the steps it shows in currentGuide.steps
-- (GuideWindow.lua:1679, 1732), so every step read here counts as shown. The rules by which the guide passes over a
-- step (a condition element, skipIfMissing) are not evaluated; the card says so.
--
-- Unverified until tried in the real client (read at commit e6ac5ed56a; these are internals with no promise to
-- stay):
--  * RXP.currentGuide is the active guide: name (string), empty (true for the placeholder guide), steps (array).
--  * A step has elements (array), level (number, 0 when the step names none) and completed (true once done).
--  * An element has tag (string) and, by tag: questId; ids or questIds (arrays); account (true); obj; fpId (fp);
--    items (bank steps: item ids, or names we skip); level and xp (maxlevel).
--  * collect: id (the first item), ids (the text the guide gave: one item id, or several when any of them will do),
--    qty, questId, objFlags (0, or the quest objectives the items count for) and the flags subtract,
--    checkObjectives, includeBank, ignoreTurnIn, ignoreIfNone and profession (functions.lua:3014-3065). RestedXP
--    holds the element for met when the quest is handed in or complete, and with objFlags 0 also while the quest is
--    in the log (functions.lua:3227-3232).
--  * xp: level, xp (0 or more is experience into that level, below 1 a part of the level; negative means "that much
--    short of the level"), reverseLogic (true for "below"), skipstep (the element is a rule that skips the step) and
--    ref (functions.lua:3344-3460).
--  * RXPCData.currentStep is the place of the current step in currentGuide.steps; RXPCData.stepSkip[place] is true
--    for a sticky step RestedXP has marked complete (GuideWindow.lua:730-733), not for a step the player skipped by
--    hand; the keys of RXPCData.flightPaths are the flight points the character knows.
--  * `fly` names its destination in words only, so no flight point id is read from it.

local MAX_ID = 2147483647
local MAX_LEVEL = 1000
local MAX_READ = 4000 -- steps looked at
local MAX_KEPT = 2500 -- steps kept
local MAX_ELEMENTS = 12 -- elements kept in one step
local MAX_RAW = 64 -- elements looked at in one step
local MAX_LIST = 32 -- ids looked at in one element's list
local MAX_FLIGHTS = 600 -- flight point ids kept
local MAX_FLIGHT_KEYS = 5000 -- keys of flightPaths looked at
local MAX_QUESTS = 3000 -- named quests asked about for account-wide completion
local MAX_NAME = 80 -- characters of the guide's title kept
local MAX_NAME_BYTES = 256 -- bytes of the raw title looked at
local MAX_IDS_TEXT = 64 -- bytes of a collect's `ids` text looked at

-- element tag -> the field that holds one quest id
local ONE_QUEST = { accept = true, turnin = true, complete = true, isQuestComplete = true, isQuestNotComplete = true }
-- element tag -> the field that holds a list of quest ids (questId is the fallback)
local QUEST_LIST = { daily = "ids", dailyturnin = "ids", isQuestTurnedIn = "questIds", isQuestAvailable = "questIds",
	isOnQuest = "questIds", isNotOnQuest = "questIds" }
-- conditions may carry `account`
local CONDITION = { isQuestComplete = true, isQuestNotComplete = true, isQuestTurnedIn = true, isQuestAvailable = true,
	isOnQuest = true, isNotOnQuest = true }
local BARE = { fly = true, hs = true, home = true }
local BANK = { bankdeposit = true, bankwithdraw = true }

-- An integer in lo..hi, or nil (also for a secret, a fraction and any other type).
local function int(v, lo, hi)
	if ns.Safe.isSecret(v) or not ns.Util.isInteger(v) or v < lo or v > hi then
		return nil
	end
	return v
end

local function id(v)
	return int(v, 1, MAX_ID)
end

local function isTrue(v)
	return not ns.Safe.isSecret(v) and v == true
end

-- A flag RestedXP leaves unset: absent or false. A secret or any other value is not "unset".
local function isUnset(v)
	return v == nil or (not ns.Safe.isSecret(v) and v == false)
end

-- The one way a field of RestedXP is read: no metamethod runs.
local get = rawget

-- RestedXP's addon table when the addon is loaded and the table can be read, else nil.
local function rootTable(S)
	return S.isAddOnLoaded("RXPGuides") and S.table(S.addon("RXP")) or nil
end

-- The active guide: guide, steps, saved, total, more, current. `total` is the number of steps counted (4,000 at
-- most), `more` is true when there are steps beyond that, `current` the place of the current step. nil when
-- RestedXP is not there, shows its empty placeholder, has no steps, or names no current step among them.
local function locate(S)
	local root = rootTable(S)
	local guide = root and S.table(get(root, "currentGuide"))
	if not guide or isTrue(get(guide, "empty")) then
		return nil
	end
	local steps = S.table(get(guide, "steps"))
	local saved = S.table(S.addon("RXPCData"))
	if not steps or not saved then
		return nil
	end
	local total = 0
	while total < MAX_READ and get(steps, total + 1) ~= nil do
		total = total + 1
	end
	local current = int(get(saved, "currentStep"), 1, total)
	if not current then
		return nil
	end
	return guide, steps, saved, total, total == MAX_READ and get(steps, total + 1) ~= nil, current
end

-- RestedXP is loaded and its tables can be read. Says nothing about a guide being followed: see active().
function Adapter.available()
	local ok, root = pcall(rootTable, ns.Safe)
	return ok and root ~= nil
end

-- There is a guide to check: not RestedXP's empty placeholder, with steps and a current step among them.
function Adapter.active()
	local ok, guide = pcall(locate, ns.Safe)
	return ok and guide ~= nil
end

-- The first `n` bytes of `s`, without the character the cut would split.
local function cutBytes(s, n)
	if #s <= n then
		return s
	end
	s = s:sub(1, n)
	for back = 0, 3 do
		local b = s:byte(n - back)
		if not b or b < 128 then
			break
		elseif b >= 192 then
			local need = b >= 240 and 4 or b >= 224 and 3 or 2
			return need > back + 1 and s:sub(1, n - back - 1) or s
		end
	end
	return s
end

-- The guide's title without colour codes, textures, pipes and control characters, at most 80 characters. Only the
-- first 256 bytes of what RestedXP holds are looked at, so a very long title costs nothing.
local function title(v)
	if ns.Safe.isSecret(v) or type(v) ~= "string" then
		return nil
	end
	local s = cutBytes(v, MAX_NAME_BYTES)
	s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|T.-|t", ""):gsub("|[rRnN]", " "):gsub("|", "")
	s = ns.Util.utf8Sanitize(s):gsub("[%z\1-\31\127]", " "):gsub("%s+", " ")
	s = ns.Util.trim(ns.Util.utf8Cut(ns.Util.trim(s), MAX_NAME))
	return s ~= "" and s or nil
end

-- A collect counts for the items section only when it is a plain count of one item that may lie in the bank: the
-- bank flag set, none of the flags that change what is counted, a line the guide waits for (not text only), and
-- `ids` naming the one item we read. With another flag, or when any of several items will do, we cannot say what is
-- missing, so the element is not marked.
local function isPlainCollect(S, el, item)
	if not isTrue(get(el, "includeBank")) then
		return false
	end
	for _, flag in ipairs({ "subtract", "checkObjectives", "ignoreTurnIn", "ignoreIfNone", "profession", "textOnly" }) do
		if not isUnset(get(el, flag)) then
			return false
		end
	end
	if not int(get(el, "objFlags"), 0, MAX_ID) then
		return false
	end
	local ids = get(el, "ids")
	if S.isSecret(ids) or type(ids) ~= "string" or #ids > MAX_IDS_TEXT then
		return false
	end
	local only, count = nil, 0
	for number in ids:gmatch("%d+") do
		only, count = number, count + 1
	end
	return count == 1 and tonumber(only) == item
end

-- An xp element as a level target, or nil when it is none: a rule that skips the step, a "below this level" test,
-- one tied to another step, "so much short of the level", or numbers we cannot read. A part of a level (xp below
-- 1) keeps the level and leaves the part out.
local function levelTarget(S, el)
	if get(el, "skipstep") ~= nil or get(el, "ref") ~= nil or not isUnset(get(el, "reverseLogic")) then
		return nil
	end
	local level = int(get(el, "level"), 1, MAX_LEVEL)
	local xp = get(el, "xp")
	if not level then
		return nil
	elseif xp == nil then
		return { t = "xp", level = level }
	elseif S.isSecret(xp) or type(xp) ~= "number" or xp ~= xp or xp < 0 then
		return nil
	elseif xp > 0 and xp < 1 then
		return { t = "xp", level = level }
	end
	xp = int(xp, 0, MAX_ID)
	return xp and { t = "xp", level = level, xp = xp } or nil
end

-- Appends what one element of RestedXP says to `els`. Returns false when the step is full. `state.cut` is set
-- when a limit left something out: the step is full, or a list is longer than what is looked at.
local function readElement(S, el, els, quests, state)
	local tag = get(el, "tag")
	if S.isSecret(tag) or type(tag) ~= "string" then
		return true
	end
	local function add(out)
		if #els >= MAX_ELEMENTS then
			state.cut = true
			return false
		end
		els[#els + 1] = out
		if out.quest then
			quests[out.quest] = true
		end
		return true
	end
	-- the valid ids among the first 32 entries of a list of RestedXP's, each through `each`; false when the step is
	-- full, else whether there was any
	local function list(raw, each)
		local ids = S.table(raw)
		local any = false
		for i = 1, ids and MAX_LIST or 0 do
			local value = get(ids, i)
			if value == nil then
				return true, any
			end
			value = id(value)
			if value then
				any = true
				if not add(each(value)) then
					return false, true
				end
			end
		end
		if ids and get(ids, MAX_LIST + 1) ~= nil then
			state.cut = true
		end
		return true, any
	end
	local account = CONDITION[tag] and isTrue(get(el, "account")) or nil

	if ONE_QUEST[tag] then
		local quest = id(get(el, "questId"))
		if not quest then
			return true
		end
		local out = { t = tag, quest = quest, account = account }
		if tag == "complete" then
			out.obj = id(get(el, "obj"))
		end
		return add(out)
	elseif QUEST_LIST[tag] then
		local fits, any = list(get(el, QUEST_LIST[tag]), function(quest)
			return { t = tag, quest = quest, account = account }
		end)
		if not fits then
			return false
		end
		local single = not any and id(get(el, "questId")) or nil
		if single then
			return add({ t = tag, quest = single, account = account })
		end
		return true
	elseif tag == "collect" then
		local item = id(get(el, "id"))
		if not item then
			return true
		end
		-- obj: the objectives the items count for (objFlags). Without it, having the quest in the log meets the element
		return add({ t = tag, item = item, qty = int(get(el, "qty"), 1, MAX_ID), quest = id(get(el, "questId")),
			obj = id(get(el, "objFlags")), bank = isPlainCollect(S, el, item) or nil })
	elseif tag == "fp" then
		return add({ t = tag, fp = id(get(el, "fpId")) })
	elseif BARE[tag] then
		return add({ t = tag })
	elseif BANK[tag] then
		-- item ids are kept; an item RestedXP names in words leaves the bare element, so the step still shows as one
		-- that uses the bank
		local fits, any = list(get(el, "items"), function(item)
			return { t = tag, item = item }
		end)
		if not fits then
			return false
		end
		return any or add({ t = tag })
	elseif tag == "xp" then
		local target = levelTarget(S, el)
		return target == nil or add(target)
	elseif tag == "maxlevel" then
		-- RestedXP tests the level only here (functions.lua:5961-6027)
		return add({ t = tag, level = int(get(el, "level"), 1, MAX_LEVEL), xp = int(get(el, "xp"), 0, MAX_ID) })
	end
	return true
end

-- One step of RestedXP as { level?, done, els }, and whether a limit cut something inside it.
local function readStep(S, raw, quests)
	local out = { els = {} }
	local state = { cut = false }
	out.level = int(get(raw, "level"), 1, MAX_LEVEL)
	out.done = isTrue(get(raw, "completed"))
	local elements = S.table(get(raw, "elements"))
	for i = 1, elements and MAX_RAW or 0 do
		local el = get(elements, i)
		if el == nil then
			break
		end
		el = S.table(el)
		if el and not readElement(S, el, out.els, quests, state) then
			break
		end
		if i == MAX_RAW and get(elements, i + 1) ~= nil then
			state.cut = true
		end
	end
	return out, state.cut
end

-- The flight point ids the character knows (the keys of RXPCData.flightPaths), ascending, and whether a limit cut
-- the list.
local function readFlights(S, saved)
	local out, cut = {}, false
	local paths = S.table(get(saved, "flightPaths"))
	local n = 0
	local key = paths and next(paths)
	while key ~= nil do
		n = n + 1
		if n > MAX_FLIGHT_KEYS then
			cut = true
			break
		end
		local fp = id(key)
		if fp then
			out[#out + 1] = fp
		end
		key = next(paths, key)
	end
	table.sort(out)
	if #out > MAX_FLIGHTS then
		cut = true
		for i = #out, MAX_FLIGHTS + 1, -1 do
			out[i] = nil
		end
	end
	return out, cut
end

-- The named quests the account finished and this character did not, ascending, and whether the limit left quests
-- unasked.
local function readAccountDone(S, quests)
	local onAccount = S.api("C_QuestLog", "IsQuestFlaggedCompletedOnAccount")
	local byCharacter = S.api("C_QuestLog", "IsQuestFlaggedCompleted")
	local out, cut = {}, false
	if type(onAccount) ~= "function" then
		return out, cut
	end
	local ids = {}
	for quest in pairs(quests) do
		ids[#ids + 1] = quest
	end
	table.sort(ids)
	if #ids > MAX_QUESTS then
		cut = true
	end
	for i = 1, math.min(#ids, MAX_QUESTS) do
		local ok, done = pcall(onAccount, ids[i])
		if ok and isTrue(done) then
			local mine = false
			if type(byCharacter) == "function" then
				local ok2, did = pcall(byCharacter, ids[i])
				mine = ok2 and isTrue(did)
			end
			if not mine then
				out[#out + 1] = ids[i]
			end
		end
	end
	return out, cut
end

-- extract() -> guide | nil. The active guide from the current step on, in the shape of the snapshot part `guide`
-- (contract 5.2): { at, name, current, total, steps = { { i, level?, shown, skipped, done, els = { { t, quest?,
-- item?, qty?, obj?, fp?, level?, xp?, bank?, account? } } } }, flights, accountDone, truncated?, partial? }.
-- truncated: steps beyond a limit were not read (4,000 looked at, 2,500 kept). partial: every step was looked at,
-- but a limit cut inside a step, a step could not be read, or the quests asked about ran past their limit. A cut
-- in the flight points sets no flag: the card has no section on them. nil when there is no active guide (see
-- active()) or the tables cannot be read; never a Lua error.
function Adapter.extract()
	local S = ns.Safe
	local ok, out = pcall(function()
		local guide, steps, saved, total, more, current = locate(S)
		if not guide then
			return nil
		end
		local truncated, partial = more, false
		local skip = S.table(get(saved, "stepSkip"))

		local kept, quests = {}, {}
		for i = current, total do
			local raw = S.table(get(steps, i))
			local okStep, step, cut = false, nil, false
			if raw then
				okStep, step, cut = pcall(readStep, S, raw, quests)
			end
			if not (okStep and type(step) == "table") then
				step, cut = { els = {}, done = false }, true -- no table, or reading it raised: nothing of it is known
			end
			if #step.els > 0 or i == current then
				if #kept >= MAX_KEPT then
					truncated = true
					break
				end
				step.i = i
				step.shown = true
				step.skipped = skip ~= nil and isTrue(get(skip, i))
				kept[#kept + 1] = step
			end
			partial = partial or cut == true -- also for a step that is left out: something in it was not looked at
		end

		local flights = readFlights(S, saved)
		local accountDone, questsCut = readAccountDone(S, quests)
		local result = {
			at = time(),
			name = title(get(guide, "name")) or title(get(guide, "displayname")) or "",
			current = current,
			total = total,
			steps = kept,
			flights = flights,
			accountDone = accountDone,
		}
		if truncated then
			result.truncated = true
		end
		if partial or questsCut then
			result.partial = true
		end
		return result
	end)
	if ok and type(out) == "table" then
		return out
	end
	return nil
end
