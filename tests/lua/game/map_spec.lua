local S = require("tests.lua.stub.support")

-- The map adapter (docs/contracts.md 9.5.1): the client's own waypoint, the world map on the zone and, with OpenMap's
-- stitched map showing, a glide to the spot. Every step is guarded on its own; nothing runs in combat.

describe("the map adapter", function()
	local w, Map

	local quiet -- the number of chat lines before the spec did anything (the first login prints a greeting)

	before_each(function()
		w = S.login()
		Map = w.ns.Adapters.Map
		quiet = #w.printed
	end)

	local function names()
		local out = {}
		for i, call in ipairs(w.mapCalls) do
			out[i] = call[1]
		end
		return out
	end

	local function called(name)
		local n = 0
		for _, call in ipairs(w.mapCalls) do
			if call[1] == name then
				n = n + 1
			end
		end
		return n
	end

	local function openMapCalls()
		local n = 0
		for _, call in ipairs(w.mapCalls) do
			if call[1]:sub(1, 11) == "OpenMapAPI." then
				n = n + 1
			end
		end
		return n
	end

	local function show()
		return Map.show(1453, 0.516, 0.125, "Grimand Elmore")
	end

	describe("available", function()
		it("is true on this client", function()
			assert.is_true(Map.available())
		end)

		it("is true with only the world map, and with only the waypoint functions", function()
			rawset(w.env, "UiMapPoint", nil)
			assert.is_true(Map.available())
			rawset(w.env, "UiMapPoint", { CreateFromCoordinates = function() end })
			rawset(w.env, "OpenWorldMap", nil)
			assert.is_true(Map.available())
		end)

		it("is false when the client has neither", function()
			rawset(w.env, "OpenWorldMap", nil)
			w.env.C_Map.SetUserWaypoint = nil
			assert.is_false(Map.available())
		end)
	end)

	describe("openMap", function()
		it("is no without OpenMap", function()
			assert.are.equal("no", Map.openMap())
		end)

		it("is yes for an OpenMapAPI table of major 1", function()
			w:installOpenMap()
			assert.are.equal("yes", Map.openMap())
		end)

		it("is no for another major, for a global that is not a table, and for a table that raises when read", function()
			w:installOpenMap({ major = 2 })
			assert.are.equal("no", Map.openMap())
			rawset(w.env, "OpenMapAPI", "1")
			assert.are.equal("no", Map.openMap())
			rawset(w.env, "OpenMapAPI", setmetatable({}, { __index = function() error("no reading") end }))
			assert.are.equal("no", Map.openMap())
			rawset(w.env, "OpenMapAPI", { major = w:secret(1) })
			assert.are.equal("no", Map.openMap())
		end)
	end)

	describe("show without OpenMap", function()
		it("sets the client's waypoint at the spot, tracks it and opens the world map on the zone", function()
			assert.are.same({ "waypoint", "track", "map" }, show())
			local point = w.state.map.waypoint
			assert.are.equal(1453, point.uiMapID)
			assert.are.same({ x = 0.516, y = 0.125 }, point.position)
			assert.is_true(w.state.map.tracked)
			assert.are.equal(1453, w.state.map.open)
			assert.are.same({ "CanSetUserWaypointOnMap", "SetUserWaypoint", "SetSuperTrackedUserWaypoint", "OpenWorldMap" },
				names())
			assert.are.same({ "OpenWorldMap", 1453 }, w.mapCalls[4])
			assert.are.same({ "SetSuperTrackedUserWaypoint", true }, w.mapCalls[3])
			assert.are.equal(quiet, #w.printed)
		end)

		it("a map that takes no waypoint skips the waypoint and the tracking, and still opens the map", function()
			w.state.map.canSet = { [1429] = true }
			assert.are.same({ "map" }, show())
			assert.are.same({ "CanSetUserWaypointOnMap", "OpenWorldMap" }, names())
			assert.is_nil(w.state.map.waypoint)
			assert.is_false(w.state.map.tracked)
			assert.are.equal(1453, w.state.map.open)
		end)

		it("a secret or raising CanSetUserWaypointOnMap counts as no", function()
			w.env.C_Map.CanSetUserWaypointOnMap = function() return w:secret(true) end
			assert.are.same({ "map" }, show())
			w.env.C_Map.CanSetUserWaypointOnMap = function() error("no map data") end
			assert.are.same({ "map" }, show())
			assert.are.equal(0, called("SetUserWaypoint"))
		end)

		it("a waypoint the client refuses or raises on is not tracked; the map still opens", function()
			w.env.C_Map.SetUserWaypoint = function() return false end
			assert.are.same({ "map" }, show())
			w.env.C_Map.SetUserWaypoint = function() error("bad point") end
			assert.has_no.errors(function()
				assert.are.same({ "map" }, show())
			end)
			assert.are.equal(0, called("SetSuperTrackedUserWaypoint"))
		end)

		it("without the tracking function the waypoint is still set", function()
			w.env.C_SuperTrack.SetSuperTrackedUserWaypoint = nil
			assert.are.same({ "waypoint", "map" }, show())
			assert.are.equal(1453, w.state.map.waypoint.uiMapID)
			rawset(w.env, "C_SuperTrack", nil)
			assert.are.same({ "waypoint", "map" }, show())
		end)

		it("without UiMapPoint or SetUserWaypoint only the map opens", function()
			rawset(w.env, "UiMapPoint", nil)
			assert.are.same({ "map" }, show())
			assert.are.same({ "OpenWorldMap" }, names())
			rawset(w.env, "UiMapPoint", {})
			assert.are.same({ "map" }, show())
		end)

		it("without OpenWorldMap, or when it raises, the waypoint is still set and tracked", function()
			rawset(w.env, "OpenWorldMap", function() error("map is disabled") end)
			assert.has_no.errors(function()
				assert.are.same({ "waypoint", "track" }, show())
			end)
			rawset(w.env, "OpenWorldMap", nil)
			assert.are.same({ "waypoint", "track" }, show())
			assert.is_nil(w.state.map.open)
		end)

		it("when no step can run it says so in chat and returns an empty list", function()
			rawset(w.env, "OpenWorldMap", nil)
			rawset(w.env, "UiMapPoint", nil)
			assert.are.same({}, show())
			assert.is_true(S.printedContains(w, "Azeroth Oracle: this client could not show that spot on the map."))
		end)

		it("for a spot that is not three numbers it calls nothing and says so in chat", function()
			assert.are.same({}, Map.show(nil, 0.5, 0.5, "x"))
			assert.are.same({}, Map.show(1453, "0.5", 0.5, "x"))
			assert.are.same({}, Map.show(1453, 0.5, nil, "x"))
			assert.are.same({}, w.mapCalls)
			assert.are.equal(quiet + 3, #w.printed)
			assert.is_true(S.printedContains(w, "Azeroth Oracle: this client could not show that spot on the map."))
		end)

		it("a map id the client does not know sets nothing and does not open the map", function()
			w.state.map.missing = { [999999999] = true }
			w.state.map.canSet = { [1453] = true }
			assert.are.same({}, Map.show(999999999, 0.5, 0.5, "x"))
			assert.are.equal(0, called("OpenWorldMap"))
			assert.is_nil(w.state.map.open)
			assert.is_nil(w.state.map.waypoint)
			assert.is_true(S.printedContains(w, "Azeroth Oracle: this client could not show that spot on the map."))
		end)

		it("a map the client knows that takes no waypoint still opens", function()
			w.state.map.canSet = false
			assert.are.same({ "map" }, Map.show(1438, 0.5, 0.5, "x"))
			assert.are.equal(1438, w.state.map.open)
		end)

		it("without C_Map.GetMapInfo, C_Map.MapHasArt alone decides whether the map opens", function()
			w.env.C_Map.GetMapInfo = nil
			w.state.map.canSet = false
			assert.are.same({ "map" }, show())
			w.state.map.open = nil
			w.state.map.artless = { [1453] = true }
			assert.are.same({}, show())
			assert.is_nil(w.state.map.open)
		end)

		it("without GetMapInfo and MapHasArt the map opens only when the waypoint was set", function()
			w.env.C_Map.GetMapInfo = nil
			w.env.C_Map.MapHasArt = nil
			assert.are.same({ "waypoint", "track", "map" }, show())
			w.state.map.open = nil
			w.state.map.canSet = false
			assert.are.same({}, show())
			assert.is_nil(w.state.map.open)
		end)

		it("a map the client knows but cannot draw is not opened; its waypoint is still set", function()
			w.state.map.artless = { [1453] = true }
			assert.are.same({ "waypoint", "track" }, show())
			assert.are.equal(0, called("OpenWorldMap"))
			assert.is_nil(w.state.map.open)
			assert.are.equal(quiet, #w.printed)
		end)

		it("a map the client cannot draw that takes no waypoint either says so in chat", function()
			w.state.map.artless = { [1453] = true }
			w.state.map.canSet = false
			assert.are.same({}, show())
			assert.are.equal(0, called("OpenWorldMap"))
			assert.is_true(S.printedContains(w, "Azeroth Oracle: this client could not show that spot on the map."))
		end)

		it("without C_Map.MapHasArt a known map opens only when the waypoint was set", function()
			w.env.C_Map.MapHasArt = nil
			assert.are.same({ "waypoint", "track", "map" }, show())
			w.state.map.open = nil
			w.state.map.canSet = false
			assert.are.same({}, show())
			assert.is_nil(w.state.map.open)
		end)

		it("a secret, raising or non-boolean MapHasArt counts as a map the client cannot draw", function()
			w.env.C_Map.MapHasArt = function() error("boom") end
			assert.are.same({ "waypoint", "track" }, show())
			w.env.C_Map.MapHasArt = function() return w:secret(true) end
			assert.are.same({ "waypoint", "track" }, show())
			w.env.C_Map.MapHasArt = function() return 1 end
			assert.are.same({ "waypoint", "track" }, show())
			assert.are.equal(0, called("OpenWorldMap"))
		end)

		it("a secret or raising GetMapInfo counts as a map the client does not know", function()
			w.state.map.canSet = false
			w.env.C_Map.GetMapInfo = function() error("boom") end
			assert.are.same({}, show())
			w.env.C_Map.GetMapInfo = function() return w:secret({ mapID = 1453 }) end
			assert.are.same({}, show())
			assert.is_nil(w.state.map.open)
		end)
	end)

	describe("show with OpenMap", function()
		it("glides the stitched map to the spot, after the world map was opened, with no zoom argument", function()
			local om = w:installOpenMap()
			assert.are.same({ "waypoint", "track", "map", "glide" }, show())
			assert.are.same({ "CanSetUserWaypointOnMap", "SetUserWaypoint", "SetSuperTrackedUserWaypoint", "OpenWorldMap",
				"OpenMapAPI.IsStitched", "OpenMapAPI.WorldFromMap", "OpenMapAPI.ShowWorld" }, names())
			assert.are.same({ "OpenMapAPI.WorldFromMap", 1453, 0.516, 0.125 }, w.mapCalls[6])
			assert.is_true(math.abs(om.view.u - (0.25 + 0.0516)) < 1e-9)
			assert.is_true(math.abs(om.view.v - (0.5 + 0.0125)) < 1e-9)
			assert.are.equal(2, om.view.n)
			assert.is_nil(om.view.zoom)
			assert.are.equal(1453, w.state.map.waypoint.uiMapID)
		end)

		it("when the stitched map is not up in the frame the map opens, it tries once more a frame later", function()
			local om = w:installOpenMap({ stitched = false })
			assert.are.same({ "waypoint", "track", "map", "glide later" }, show())
			assert.are.equal(1, openMapCalls())
			assert.is_nil(om.view)
			om.stitched = true -- OpenMap built its map after the world map opened
			w:frame()
			assert.are.equal(2, called("OpenMapAPI.IsStitched"))
			assert.are.same({ "OpenMapAPI.WorldFromMap", 1453, 0.516, 0.125 }, w.mapCalls[#w.mapCalls - 1])
			assert.are.equal(2, om.view.n)
			w:frame()
			assert.are.equal(2, called("OpenMapAPI.IsStitched"))
		end)

		it("when Blizzard's own map stays showing, the later try asks once and nothing more happens", function()
			local om = w:installOpenMap({ stitched = false })
			assert.are.same({ "waypoint", "track", "map", "glide later" }, show())
			w:frame()
			w:frame()
			assert.are.equal(2, called("OpenMapAPI.IsStitched"))
			assert.are.equal(2, openMapCalls())
			assert.is_nil(om.view)
			assert.are.equal(quiet, #w.printed)
		end)

		it("the later try does nothing once the player is in combat, or OpenMap is gone", function()
			local om = w:installOpenMap({ stitched = false })
			show()
			om.stitched = true
			w.state.combat = true
			w:frame()
			assert.are.equal(1, openMapCalls())
			assert.is_nil(om.view)
			w.state.combat = false
			show() -- stitched now: glides at once, no later try
			assert.is_not_nil(om.view)
			om.view, om.stitched = nil, false
			show()
			rawset(w.env, "OpenMapAPI", nil)
			local before = openMapCalls()
			w:frame()
			assert.are.equal(before, openMapCalls())
			assert.is_nil(om.view)
		end)

		it("without C_Timer there is no later try, and nothing fails", function()
			local om = w:installOpenMap({ stitched = false })
			rawset(w.env, "C_Timer", nil)
			assert.are.same({ "waypoint", "track", "map" }, show())
			assert.is_nil(om.view)
			assert.are.equal(quiet, #w.printed)
		end)

		it("an IsStitched that raises is not tried again", function()
			local om = w:installOpenMap()
			om.raise.IsStitched = true
			assert.are.same({ "waypoint", "track", "map" }, show())
			w:frame()
			assert.are.equal(1, called("OpenMapAPI.IsStitched"))
		end)

		it("ignores an OpenMapAPI of another major: none of its functions is called", function()
			local om = w:installOpenMap({ major = 2 })
			assert.are.same({ "waypoint", "track", "map" }, show())
			assert.are.equal(0, openMapCalls())
			assert.is_nil(om.view)
		end)

		it("a map outside the stitched world (WorldFromMap answers nil) is not glided to", function()
			local om = w:installOpenMap()
			om.world = false
			assert.are.same({ "waypoint", "track", "map" }, show())
			assert.are.equal(1, called("OpenMapAPI.WorldFromMap"))
			assert.are.equal(0, called("OpenMapAPI.ShowWorld"))
		end)

		it("a WorldFromMap answer that is not two plain numbers is not glided to", function()
			local om = w:installOpenMap()
			om.api.WorldFromMap = function() return "0.3", 0.4 end
			assert.are.same({ "waypoint", "track", "map" }, show())
			om.api.WorldFromMap = function() return 0.3 end
			assert.are.same({ "waypoint", "track", "map" }, show())
			om.api.WorldFromMap = function() return w:secret(0.3), 0.4 end
			assert.are.same({ "waypoint", "track", "map" }, show())
			assert.are.equal(0, called("OpenMapAPI.ShowWorld"))
		end)

		it("ShowWorld answering false is not a glide and not an error", function()
			local om = w:installOpenMap()
			om.api.ShowWorld = function() return false end
			assert.are.same({ "waypoint", "track", "map" }, show())
			assert.are.equal(quiet, #w.printed)
		end)

		for _, name in ipairs({ "IsStitched", "WorldFromMap", "ShowWorld" }) do
			it("OpenMapAPI." .. name .. " raising skips the glide only, with no Lua error and no chat line", function()
				local om = w:installOpenMap()
				om.raise[name] = true
				assert.has_no.errors(function()
					assert.are.same({ "waypoint", "track", "map" }, show())
				end)
				assert.are.equal(1, called("OpenMapAPI." .. name))
				assert.is_nil(om.view)
				assert.are.equal(1453, w.state.map.waypoint.uiMapID)
				assert.is_true(w.state.map.tracked)
				assert.are.equal(1453, w.state.map.open)
				assert.are.equal(quiet, #w.printed)
			end)
		end

		it("a missing OpenMapAPI function skips the glide only", function()
			local om = w:installOpenMap()
			om.api.WorldFromMap = nil
			assert.are.same({ "waypoint", "track", "map" }, show())
			om.api.IsStitched = nil
			assert.are.same({ "waypoint", "track", "map" }, show())
		end)

		it("a map the client cannot draw is not opened, so there is no glide and no later try", function()
			local om = w:installOpenMap({ major = 1, stitched = true })
			w.state.map.artless = { [1453] = true }
			assert.are.same({ "waypoint", "track" }, show())
			assert.are.equal(0, called("OpenWorldMap"))
			assert.is_nil(om.view)
			w:frame()
			assert.is_nil(om.view)
		end)

		it("a map that takes no waypoint still opens and still glides", function()
			local om = w:installOpenMap()
			w.state.map.canSet = false
			assert.are.same({ "map", "glide" }, show())
			assert.is_nil(w.state.map.waypoint)
			assert.is_not_nil(om.view)
		end)

		it("without OpenWorldMap the stitched map is not showing, so there is no glide", function()
			local om = w:installOpenMap()
			rawset(w.env, "OpenWorldMap", nil)
			assert.are.same({ "waypoint", "track" }, show())
			assert.is_nil(om.view)
			w:frame() -- and no later try: the map never opened
			assert.are.equal(1, called("OpenMapAPI.IsStitched"))
		end)
	end)

	describe("in combat", function()
		it("nothing runs: no client call, no OpenMap call, one chat line", function()
			local om = w:installOpenMap()
			w.state.combat = true
			assert.are.same({}, show())
			assert.are.same({}, w.mapCalls)
			assert.is_nil(w.state.map.waypoint)
			assert.is_nil(w.state.map.open)
			assert.is_nil(om.view)
			assert.is_true(S.printedContains(w, "Azeroth Oracle: not in combat."))
			w.state.combat = false
			assert.are.same({ "waypoint", "track", "map", "glide" }, show())
		end)
	end)

	it("nothing touches the map at load, at login, on any event or from a slash command", function()
		w:installOpenMap()
		w:fireAll()
		for _, c in ipairs({ "", "help", "where is Grimand Elmore", "what next" }) do
			w:slash(c)
			w:run()
		end
		assert.are.same({}, w.mapCalls)
	end)
end)
