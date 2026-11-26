local _, ns = ...
ns.Adapters = ns.Adapters or {}
ns.Adapters.Map = ns.Adapters.Map or {}
local Map = ns.Adapters.Map

-- Shows a spot from an answer on the map (contract 9.5.1). Only the click handler of a map_show action calls
-- Map.show (CardView.activate). Three steps, each guarded on its own: a step that cannot run is skipped and the
-- others still run.
--
--  1. The client's own waypoint, tracked. Blizzard's own code does the same for its map pin command
--     (Blizzard_SharedMapDataProviders/WaypointLocationDataProvider.lua:222-227): C_Map.CanSetUserWaypointOnMap
--     (Blizzard_APIDocumentationGenerated/MapDocumentation.lua:11), UiMapPoint.CreateFromCoordinates
--     (Blizzard_ObjectAPI/Mainline/UiMapPoint.lua:3), C_Map.SetUserWaypoint (MapDocumentation.lua:599, returns
--     wasSet), then C_SuperTrack.SetSuperTrackedUserWaypoint(true)
--     (Blizzard_APIDocumentationGenerated/SuperTrackManagerDocumentation.lua:169; called with true at
--     Blizzard_UIPanels_Game/Mainline/QuestMapFrame.lua:2449). The waypoint has no name, so `title` is not used.
--  2. The world map on the zone: OpenWorldMap(mapID) (Blizzard_WorldMap/Blizzard_WorldMap.lua:1417), which shows
--     WorldMapFrame and sets its map (Blizzard_WorldMap/QuestLogOwnerMixin.lua:101-107). Only for a map the client
--     says it has art for (C_Map.MapHasArt): the frame is shown first and the canvas raises on any other.
--  3. OpenMap, when it is installed and its stitched map is showing: OpenMapAPI.WorldFromMap(uiMapID, x, y) gives
--     the spot on the stitched world and OpenMapAPI.ShowWorld(u, v) glides there. OpenMap (MIT) is called at run
--     time only, through its public table, every call under pcall; nothing is copied from it. Its functions answer
--     nil or false until the world map has been opened, so this step comes after step 2. OpenMap follows the
--     client's waypoint by itself: step 1 is what puts the pin on its map.
--
-- Unverified until tried in the real client:
--  * that UiMapPoint.lua loads on Forever: Blizzard_ObjectAPI.toc lists it with [AllowLoadGameType mainline], and
--    Blizzard_WorldMap.lua:763, which loads on every game type, calls it. Without it step 1 is skipped.
--  * that the client accepts a waypoint on every zone map the data names (CanSetUserWaypointOnMap decides).
--  * that OpenWorldMap from an addon's click works out of combat without a blocked-action message, and that no
--    game rule keeps the world map shut (Blizzard_WorldMap.lua:1418-1420 returns early then; step 2 would still
--    count as done).
--  * when OpenMapAPI.IsStitched() turns true after OpenWorldMap. If it is not true in the same frame, step 3 is
--    tried once more on the next frame; if OpenMap needs longer than that, a second click glides.

local OPENMAP_MAJOR = 1 -- the only major of OpenMapAPI this file knows; another one is treated as not there

-- pcall(fn, ...) -> ok, first return, second return. A secret return counts as nil.
local function call(fn, ...)
	local ok, a, b = pcall(fn, ...)
	if not ok then
		return false
	end
	if ns.Safe.isSecret(a) then
		a = nil
	end
	if ns.Safe.isSecret(b) then
		b = nil
	end
	return true, a, b
end

-- The client functions of step 1: canSet, create, set, and track (track may be nil). Nothing when one of the
-- first three is missing.
local function waypointFunctions()
	local canSet = ns.Safe.api("C_Map", "CanSetUserWaypointOnMap")
	local set = ns.Safe.api("C_Map", "SetUserWaypoint")
	local points = ns.Safe.global("UiMapPoint")
	local create = type(points) == "table" and points.CreateFromCoordinates or nil
	if not canSet or not set or type(create) ~= "function" then
		return nil
	end
	return canSet, create, set, ns.Safe.api("C_SuperTrack", "SetSuperTrackedUserWaypoint")
end

-- OpenMap's public table when it is one this file knows, else nil.
local function openMapTable()
	local om = ns.Safe.addon("OpenMapAPI")
	if not om then
		return nil
	end
	local ok, major = call(function()
		return om.major
	end)
	if ok and major == OPENMAP_MAJOR then
		return om
	end
	return nil
end

-- pcall(OpenMapAPI[name], ...) -> ok, first return, second return. A missing function is not ok.
local function openMapCall(om, name, ...)
	local ok, fn = pcall(function()
		return om[name]
	end)
	if not ok or type(fn) ~= "function" then
		return false
	end
	return call(fn, ...)
end

-- Step 3. true: the stitched map moved to the spot. nil: OpenMap answered that its stitched map is not showing.
-- false: anything else (a function missing or raising, a map outside the stitched world, ShowWorld refusing).
local function glide(om, map, x, y)
	local asked, stitched = openMapCall(om, "IsStitched")
	if not asked then
		return false
	end
	if not stitched then
		return nil
	end
	local _, u, v = openMapCall(om, "WorldFromMap", map, x, y)
	if type(u) ~= "number" or type(v) ~= "number" then
		return false
	end
	local ok, shown = openMapCall(om, "ShowWorld", u, v)
	return ok and shown ~= false
end

-- True when the client has what step 1 or step 2 needs.
function Map.available()
	return waypointFunctions() ~= nil or ns.Safe.api(nil, "OpenWorldMap") ~= nil
end

-- "yes" when OpenMap's public table is there with the major this file knows, else "no".
function Map.openMap()
	return openMapTable() and "yes" or "no"
end

-- Shows the spot (uiMapID `map`, `x` and `y` as 0..1 fractions) and returns what was done, in order: any of
-- "waypoint", "track", "map", and "glide" or "glide later" (one more try next frame, when the map opened and
-- OpenMap's stitched map was not showing yet). In combat nothing runs.
function Map.show(map, x, y, title) -- luacheck: ignore 212/title
	local done = {}
	if not ns.Safe.outOfCombat() then
		ns.Safe.say("not in combat.")
		return done
	end
	local spot = type(map) == "number" and type(x) == "number" and type(y) == "number"

	-- known: true when the client has a uiMap of that id, false when it says it has none (or cannot be asked
	-- cleanly), nil when this client has no C_Map.GetMapInfo to ask. A card can carry any integer (5.1).
	local known = false
	if spot then
		local getInfo = ns.Safe.api("C_Map", "GetMapInfo")
		if getInfo then
			local ok, info = call(getInfo, map)
			known = ok and type(info) == "table" and not ns.Safe.isSecret(info)
		else
			known = nil
		end
	end

	local canSet, create, set, track
	if spot and known ~= false then
		canSet, create, set, track = waypointFunctions()
	end
	local waypoint = false
	if canSet then
		local _, allowed = call(canSet, map)
		local made, point = false, nil
		if allowed == true then
			made, point = call(create, map, x, y)
		end
		local ok, wasSet = false, nil
		if made and type(point) == "table" then
			ok, wasSet = call(set, point)
		end
		if ok and wasSet ~= false then
			waypoint = true
			done[#done + 1] = "waypoint"
			if track and call(track, true) then
				done[#done + 1] = "track"
			end
		end
	end

	-- art: true when the client says it has art for the map, false when it says it has none (or cannot be asked
	-- cleanly), nil when this client has no C_Map.MapHasArt to ask
	-- (Blizzard_APIDocumentationGenerated/MapDocumentation.lua:563). A uiMap can be known and have no art.
	local art = false
	if spot and known ~= false then
		local hasArt = ns.Safe.api("C_Map", "MapHasArt")
		if hasArt then
			local ok, has = call(hasArt, map)
			art = ok and has == true
		else
			art = nil
		end
	end

	-- The map opens only on a map the client can draw: Blizzard's canvas shows the frame and then raises on any
	-- other (Blizzard_MapCanvas/MapCanvas_ScrollContainerMixin.lua:470 and 486-487, which index the first art
	-- layer). MapHasArt is the test Blizzard itself makes before it puts the world map on a map
	-- (Blizzard_FrameXMLUtil/Mainline/MapUtil.lua:75-86). Without MapHasArt, a waypoint the client took is the
	-- proof.
	local opened = false
	local open = known ~= false and (art or (art == nil and waypoint)) and ns.Safe.api(nil, "OpenWorldMap") or nil
	if open and call(open, map) then
		done[#done + 1] = "map"
		opened = true
	end

	local om = spot and known ~= false and openMapTable() or nil
	if om then
		local glided = glide(om, map, x, y)
		if glided then
			done[#done + 1] = "glide"
		elseif glided == nil and opened then
			-- OpenMap may build its stitched map a frame after the world map opens: one more try, next frame.
			local after = ns.Safe.api("C_Timer", "After")
			if after and call(after, 0, function()
				local later = ns.Safe.outOfCombat() and openMapTable()
				if later then
					glide(later, map, x, y)
				end
			end) then
				done[#done + 1] = "glide later"
			end
		end
	end

	if #done == 0 then
		ns.Safe.say("this client could not show that spot on the map.")
	end
	return done
end
