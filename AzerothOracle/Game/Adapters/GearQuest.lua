local _, ns = ...
ns.Adapters = ns.Adapters or {}
ns.Adapters.GearQuest = ns.Adapters.GearQuest or {}
local Adapter = ns.Adapters.GearQuest

-- GearQuest Forever's top picks per slot (docs/preflight/04-addon-apis.md section 4.5, contract 9.5b). GearQuest is
-- All Rights Reserved and has no public API: we call two functions of its global table at run time, every call
-- under pcall, and copy nothing from it: no item list, no weight, no table. From an entry we read the item id and
-- the words that say where it comes from; the entry itself is never kept or changed. An error, a missing function,
-- a wrong type or a secret value means "no picks", never a Lua error here.
--
-- Never called: anything that loads GearQuest's class data or another addon, opens one of its windows or changes
-- its settings. Its list is empty until GearQuest itself has loaded the data for the class.
--
-- Unverified until tried in the real client (read in version 1.3.4; these are internals with no promise to stay):
--  * GearQuest.Data:GetTopUpgradesForSlot(slotName, maxResults) returns an array of entries in rank order for the
--    slot names below, for the character as GearQuest sees it (class, level, faction, its own spec setting).
--  * An entry has itemId (number) and, each optional, sourceType, questName, npc, zone, profession (strings).
--  * GearQuest:GetSourceLabel(sourceType) returns the display word for a source type, in the client's language.

local MAX_ID = 2147483647
local DEFAULT_MAX, MAX_MAX = 3, 10

-- The planner's slot group -> GearQuest's slot name.
local SLOT = {
	head = "Head", neck = "Neck", shoulder = "Shoulder", back = "Back", chest = "Chest", wrist = "Wrist",
	hands = "Hands", waist = "Waist", legs = "Legs", feet = "Feet", finger = "Finger", trinket = "Trinket",
	mainhand = "MainHand", offhand = "SecondaryHand", ranged = "Ranged",
}

-- GearQuest's table and its Data table when the addon is loaded and has the function we call, else nil.
local function tables()
	local S = ns.Safe
	if not S.isAddOnLoaded("GearQuestForever") then
		return nil
	end
	local root = S.table(S.addon("GearQuest"))
	if not root then
		return nil
	end
	local ok, data = pcall(function()
		local d = S.table(root.Data)
		return d and type(d.GetTopUpgradesForSlot) == "function" and d or nil
	end)
	if ok and data then
		return root, data
	end
	return nil
end

function Adapter.available()
	return (tables()) ~= nil
end

-- A string we may show, or nil (also for a secret, another type and the empty string).
local function text(v)
	if ns.Safe.isSecret(v) or type(v) ~= "string" or v == "" then
		return nil
	end
	return v
end

-- "<label>: <quest, NPC or profession>, <zone>" from whatever of the three the entry has.
local function whereText(root, entry)
	local label
	local sourceType = text(entry.sourceType)
	if sourceType then
		local ok, value = pcall(function()
			return root:GetSourceLabel(sourceType)
		end)
		label = ok and text(value) or nil
	end
	local out = label or ""
	local what = text(entry.questName) or text(entry.npc) or text(entry.profession)
	if what then
		out = (out ~= "" and (out .. ": ") or "") .. what
	end
	local zone = text(entry.zone)
	if zone then
		out = (out ~= "" and (out .. ", ") or "") .. zone
	end
	return out
end

-- picks(group, max) -> array of { id = itemId, where = text }, GearQuest's first `max` (1..10, default 3) picks for
-- one of the planner's slot groups, in its rank order. {} when GearQuest is not available or anything fails.
function Adapter.picks(group, max)
	local S = ns.Safe
	local slot = type(group) == "string" and SLOT[group] or nil
	if not slot then
		return {}
	end
	local root, data = tables()
	if not root then
		return {}
	end
	if not ns.Util.isInteger(max) or max < 1 then
		max = DEFAULT_MAX
	elseif max > MAX_MAX then
		max = MAX_MAX
	end
	local ok, out = pcall(function()
		local picks = {}
		local list = S.table(data:GetTopUpgradesForSlot(slot, max))
		for i = 1, list and max or 0 do
			local entry = S.table(list[i])
			local id = entry and entry.itemId
			if not S.isSecret(id) and ns.Util.isInteger(id) and id >= 1 and id <= MAX_ID then
				picks[#picks + 1] = { id = id, where = whereText(root, entry) }
			end
		end
		return picks
	end)
	if ok and type(out) == "table" then
		return out
	end
	return {}
end
