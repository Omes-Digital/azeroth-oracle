local _, ns = ...
ns.Adapters = ns.Adapters or {}
ns.Adapters.Pawn = ns.Adapters.Pawn or {}
local Adapter = ns.Adapters.Pawn

-- Pawn judges whether an item is an upgrade (docs/preflight/04-addon-apis.md section 4.2, contract 9.5a). Pawn is
-- CC BY-NC-ND: we only call its global functions at run time, every call under pcall, and copy nothing from it: no
-- scale, no stat weight, no item value. An error, a missing function, a wrong type or a secret value means "no
-- verdict" for that item, never a Lua error here. This addon keeps nothing of Pawn's and writes nothing into
-- Pawn's tables. A question to Pawn can make Pawn fill its own item cache and, with its upgrade tracking on, its
-- own record of the best items it has seen.
--
-- PawnIsItemAnUpgrade(item) returns nothing for "not an upgrade", and also where it cannot compare at all. Two such
-- cases are told apart here, so that its silence is not read as a no:
--  * no scale is visible: the answer has an entry per visible scale, so there is never one. Pawn is then no judge
--    (canJudge), and the gear card is the one a player without Pawn gets.
--  * an item worn in the candidate's slot has no Pawn data yet. Such a slot group is "blind": nothing returned is no
--    verdict there, and the gear card keeps the row with its own estimate (11.4). A yes still counts.
--
-- Unverified until tried in the real client:
--  * PawnGetItemData("item:<id>") returns nothing for an item the client has not cached, and asking makes the client
--    fetch it, so a later call succeeds. Until then the gear card ranks that row by its own estimate (11.4).
--  * PawnGetItemData(<the link GetInventoryItemLink gives>) returning nothing is the same condition under which
--    PawnIsItemAnUpgrade gives up on a worn item. One-hand weapons with dual wield are compared with both hands by
--    Pawn; only the row's own hand is looked at here.
--  * PercentUpgrade is a fraction (0.15 is 15%, 1.5 is 150%). 100 is Pawn's own value for "show no number": an
--    empty slot, nothing to compare with, or a comparison by item level alone; its tooltip shows no number from
--    there up. So a fraction below 100 is reported as a percentage and one from 100 up as an upgrade without a size.
--  * With Pawn's upgrade tracking on, it compares with the best item it has seen you own for the slot, which may
--    not be the one you wear.

local MAX_ID = 2147483647
local MAX_SCALES = 200 -- entries of PawnGetAllScalesEx looked at; the visible ones come first
local NO_NUMBER = 100 -- a PercentUpgrade from here up carries no size (the value of Pawn's own threshold, read above)

-- The planner's slot group -> the game's inventory slots of that group.
local GROUP_SLOTS = {
	head = { 1 }, neck = { 2 }, shoulder = { 3 }, chest = { 5 }, waist = { 6 }, legs = { 7 }, feet = { 8 },
	wrist = { 9 }, hands = { 10 }, finger = { 11, 12 }, trinket = { 13, 14 }, back = { 15 }, mainhand = { 16 },
	offhand = { 17 }, ranged = { 18 },
}

function Adapter.available()
	local S = ns.Safe
	if not S.isAddOnLoaded("Pawn") then
		return false
	end
	local isReady = S.api(nil, "PawnIsReady")
	if not isReady then
		return false
	end
	local ok, ready = pcall(isReady)
	return ok and not S.isSecret(ready) and ready == true
end

-- scale() -> name, visible: the number of visible scales, and the localized name of the scale when exactly one is
-- visible. With several the verdict is the largest over all of them, so no single name fits and name is nil.
-- Nothing at all when Pawn is not available or could not be asked.
function Adapter.scale()
	local S = ns.Safe
	if not Adapter.available() then
		return nil
	end
	local allScales = S.api(nil, "PawnGetAllScalesEx")
	if not allScales then
		return nil
	end
	local ok, name, visible = pcall(function()
		local list = S.table(allScales())
		local first, count = nil, 0
		for i = 1, list and MAX_SCALES or 0 do
			local scale = list[i]
			if scale == nil then
				break
			end
			scale = S.table(scale)
			if scale and not S.isSecret(scale.IsVisible) and scale.IsVisible then
				count = count + 1
				if count == 1 then
					first = scale.LocalizedName
				end
			end
		end
		return first, count
	end)
	if not ok then
		return nil
	end
	if visible == 1 and not S.isSecret(name) and type(name) == "string" and name ~= "" then
		return name, visible
	end
	return nil, visible
end

-- Whether Pawn can judge at all: it is there, ready and shows at least one scale.
function Adapter.canJudge()
	local _, visible = Adapter.scale()
	return ns.Util.isInteger(visible) and visible >= 1
end

-- Whether Pawn cannot compare in slot group `group` right now: an item worn in one of its inventory slots gives
-- nothing from PawnGetItemData(its link). An empty slot is not blind. A link we may not read (a secret) counts as an
-- item without data. A slot the game's link function raises on is passed over; without that function nothing is
-- called blind.
local function blind(group, getItemData)
	local S = ns.Safe
	local slots = type(group) == "string" and GROUP_SLOTS[group] or nil
	local getLink = slots and S.api(nil, "GetInventoryItemLink")
	if not getLink then
		return false
	end
	for i = 1, #slots do
		local ok, link = pcall(getLink, "player", slots[i])
		if ok and S.isSecret(link) then
			return true
		end
		if ok and type(link) == "string" and link ~= "" then
			local ok2, item = pcall(getItemData, link)
			if not ok2 or S.isSecret(item) or not S.table(item) then
				return true
			end
		end
	end
	return false
end

-- judge(itemId, group, run) -> nil when Pawn has not seen the item, could not be asked or cannot compare (no scale
-- visible, or slot group `group` is blind); { upgrade = false } when Pawn calls it no upgrade; { upgrade = true,
-- percent = p } with 0 < p < 10000 when it does: the largest percentage over the visible scales; { upgrade = true }
-- without a percent when the largest is Pawn's "no number" value or more. `run` is a table the caller keeps for
-- one card and throws away: what was found out about scales and blind groups is remembered in it, and nowhere else.
function Adapter.judge(itemId, group, run)
	local S = ns.Safe
	if not ns.Util.isInteger(itemId) or itemId < 1 or itemId > MAX_ID or not Adapter.available() then
		return nil
	end
	run = type(run) == "table" and run or {}
	local getItemData = S.api(nil, "PawnGetItemData")
	local isUpgrade = S.api(nil, "PawnIsItemAnUpgrade")
	if not getItemData or not isUpgrade then
		return nil
	end
	local ok, item = pcall(getItemData, "item:" .. itemId)
	if not ok or S.isSecret(item) or not S.table(item) then
		return nil
	end
	-- best: nil for a list we cannot read, 0 for "nothing returned", else the largest fraction
	local ok2, best = pcall(function()
		local info = isUpgrade(item)
		if info == nil then
			return 0
		end
		if S.isSecret(info) then
			return nil
		end
		local list = S.table(info)
		local largest
		for i = 1, list and #list or 0 do
			local entry = S.table(list[i])
			local p = entry and entry.PercentUpgrade
			if not S.isSecret(p) and type(p) == "number" and p > 0 and (not largest or p > largest) then
				largest = p -- a NaN fails `p > 0`
			end
		end
		return largest
	end)
	if not ok2 or type(best) ~= "number" then
		return nil
	end
	if best == 0 then
		-- Nothing returned. A no only where Pawn could have said yes.
		if run.canJudge == nil then
			run.canJudge = Adapter.canJudge()
		end
		if not run.canJudge then
			return nil
		end
		local key = type(group) == "string" and group or false
		run.blind = run.blind or {}
		if run.blind[key] == nil then
			run.blind[key] = blind(group, getItemData)
		end
		if run.blind[key] then
			return nil
		end
		return { upgrade = false }
	end
	if best >= NO_NUMBER then
		return { upgrade = true }
	end
	return { upgrade = true, percent = best * 100 }
end
