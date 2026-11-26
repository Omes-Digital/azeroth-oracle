local _, ns = ...
ns.WhatNext = ns.WhatNext or {}
local WhatNext = ns.WhatNext
local Util = ns.Util
local Json = ns.Json
local Cards = ns.Cards
local Gear = ns.Gear

local abs, floor, min = math.abs, math.floor, math.min
local lower = string.lower

-- What next (contract 11.5): quests worth doing at the character's level, quests to turn in, nearby dungeons.

local COVERAGE = "Quests, givers and rewards come from ForeverDB (bundled, GPLv3). Not covered: quest objectives, "
	.. "rewards of most Forever-only quests, live events; dungeon levels are approximate."

local FACTION_SIDE = { Alliance = 1, Horde = 2 }

-- Class quests (QuestSort ids) are Gear.CLASS_SORT. Profession sorts are not filtered here: that needs
-- snapshot.professions and a verified sort-to-profession table.

local function set(list)
	local s = {}
	if type(list) == "table" then
		for i = 1, #list do
			s[list[i]] = true
		end
	end
	return s
end

local function clamp(v)
	if v < 0 then
		return 0
	elseif v > 10000 then
		return 10000
	end
	return floor(v)
end

function WhatNext.suggest(ctx, args)
	local _ = args
	local data = ctx.data
	local snap = ctx.snapshot
	local char = type(snap) == "table" and snap.character
	if type(char) ~= "table" or type(char.level) ~= "number" then
		return Cards.missing(ctx, "What next needs your character",
			"No character snapshot is available, so I do not know your level or quest log.",
			"Log in a character and ask again in the game, or copy a snapshot with the Copy button of the addon's "
				.. "window."), {}
	end
	if type(data) ~= "table" or type(data.quests) ~= "table" then
		return Cards.missing(ctx, "Quest data is not loaded", "The baked quest table is not available.",
			"Reload the game so the data addon loads. If that does not help, install AzerothOracle_Data again."), {}
	end
	local level = char.level
	local side = FACTION_SIDE[char.faction] or 0
	local questsPart = type(snap.quests) == "table" and snap.quests or {}
	local hasCompleted = type(questsPart.completed) == "table"
	local completed = set(questsPart.completed)
	local inLog = {}
	local turnIn = {}
	for _, q in ipairs(questsPart.log or {}) do
		inLog[q.id] = true
		if q.complete then
			turnIn[#turnIn + 1] = q
		end
	end
	local zonePart = type(snap.zone) == "table" and snap.zone or {}
	local zoneName = type(zonePart.name) == "string" and lower(zonePart.name) or nil
	local zones = type(data.zones) == "table" and data.zones or {}

	-- Gear upgrade rewards count only when the equipped items are known.
	local gearState = Gear.prepare(ctx, nil)

	local found = {}
	local n = 0
	for id, q in pairs(data.quests) do
		n = n + 1
		if n % 256 == 0 and ctx.checkpoint then
			ctx.checkpoint()
		end
		if type(id) == "number" and type(q) == "table" and type(q.lvl) == "number" then
			local qside = q.side or 0
			local minLevel = q.min or (q.lvl - 5)
			local okPre = q.pre == nil or completed[q.pre]
			-- A class quest is for that class only; with the class unknown it is skipped.
			local classSort = q.sort and Gear.CLASS_SORT[q.sort]
			local okClass = classSort == nil or classSort == char.class
			if okClass and (qside == 0 or qside == side) and minLevel <= level and q.lvl >= level - 3 and q.lvl <= level + 2
				and not completed[id] and not inLog[id] and okPre and (q.giver or q.start) then
				local score = 10 - 2 * abs(q.lvl - level)
				local why = { "level fits" }
				local qzone = zones[q.zone]
				local sameZone = qzone and zoneName and lower(qzone) == zoneName
				if not sameZone and q.giver and q.giver.k == "u" and zonePart.mapId and q.giver.map == zonePart.mapId then
					sameZone = true
				end
				if sameZone then
					score = score + 4
					why[#why + 1] = "your zone"
				end
				if gearState and q.rewards then
					for _, rid in ipairs(q.rewards) do
						local delta = Gear.delta(gearState, data, rid)
						if delta and delta > 0 then
							score = score + 3
							why[#why + 1] = "gear reward"
							break
						end
					end
				end
				if q.pre ~= nil then
					score = score + 2
					why[#why + 1] = "chain continues"
				end
				if q.weak then
					score = score - 2
					why[#why + 1] = "weak data"
				end
				found[#found + 1] = { id = id, q = q, score = score, why = why }
			end
		end
	end
	table.sort(found, function(a, b)
		if a.score ~= b.score then
			return a.score > b.score
		end
		if a.q.lvl ~= b.q.lvl then
			return a.q.lvl > b.q.lvl
		end
		return a.id < b.id
	end)

	local card = Cards.new(ctx, "whatnext", "What to do next")
	card.subtitle = Gear.clip(Gear.capitalise(tostring(char.class or "Character")) .. " level " .. level, 200)

	-- Turn in.
	local lines = {}
	for i = 1, min(#turnIn, 60) do
		lines[i] = Gear.clip(turnIn[i].title .. " (level " .. turnIn[i].level .. ")", 400)
	end
	if #lines == 0 then
		lines[1] = "Nothing in your quest log is ready to turn in."
	end
	card.sections[#card.sections + 1] = { heading = "Turn in", lines = lines }

	-- Next quests.
	local rows, top = {}, {}
	for i = 1, min(#found, 8) do
		local f = found[i]
		local q = f.q
		local giver = q.giver and q.giver.name or (q.start and ("item " .. Gear.itemName(data, q.start))) or "?"
		rows[i] = { Gear.clip(q.n or ("quest " .. f.id), 120), tostring(q.lvl), Gear.clip(zones[q.zone] or "?", 120),
			Gear.clip(giver, 120), Gear.clip(table.concat(f.why, ", "), 120) }
		top[i] = f
	end
	if #rows > 0 then
		card.sections[#card.sections + 1] = {
			heading = "Next quests",
			table = { columns = { "Quest", "Lvl", "Zone", "Giver", "Why" }, rows = rows },
		}
	else
		card.sections[#card.sections + 1] = { heading = "Next quests",
			lines = { "No quest in the built-in data fits level " .. level .. " right now." } }
	end

	-- Dungeons.
	local dungeons = {}
	for map, d in pairs(type(data.dungeons) == "table" and data.dungeons or {}) do
		if type(d) == "table" and type(d.lvl) == "number" and abs(d.lvl - level) <= 3 then
			dungeons[#dungeons + 1] = { map = map, n = d.n or ("map " .. map), lvl = d.lvl, raid = d.raid }
		end
	end
	table.sort(dungeons, function(a, b)
		if a.lvl ~= b.lvl then
			return a.lvl < b.lvl
		end
		if a.n ~= b.n then
			return Util.bytesLess(a.n, b.n)
		end
		return a.map < b.map
	end)
	local dlines = {}
	for i = 1, min(#dungeons, 12) do
		local d = dungeons[i]
		dlines[i] = Gear.clip(d.n .. ", about level " .. d.lvl .. (d.raid and " (raid)" or ""), 400)
	end
	if #dlines == 0 then
		dlines[1] = "No dungeon within three levels of you in the built-in data."
	end
	card.sections[#card.sections + 1] = { heading = "Dungeons near your level",
		lines = dlines }
	card.sections[#card.sections + 1] = { heading = "Coverage", lines = { COVERAGE } }

	-- Actions: the best quest giver on the map, when the giver has map coordinates. map_show first, then the TomTom
	-- waypoint for the same spot (5.1).
	local best = top[1]
	if best and best.q.giver and best.q.giver.k == "u" and type(best.q.giver.x) == "number"
		and type(best.q.giver.y) == "number" and type(best.q.giver.map) == "number" then
		local g = best.q.giver
		local function spot()
			return { title = Gear.clip(g.name or best.q.n or "Quest giver", 120), map = g.map, x = clamp(g.x * 10),
				y = clamp(g.y * 10) }
		end
		card.actions[#card.actions + 1] = {
			type = "map_show",
			label = Gear.clip("Show on map: " .. (g.name or best.q.n), 40),
			data = spot(),
		}
		card.actions[#card.actions + 1] = {
			type = "tomtom_waypoint",
			label = Gear.clip("Waypoint: " .. (g.name or best.q.n), 40),
			requires = "TomTom",
			data = spot(),
		}
	end

	card.sources[#card.sources + 1] = Cards.dataSource(ctx)
	card.sources[#card.sources + 1] = { name = "ForeverDB (GPLv3)", note = "Quests, givers and rewards" }
	local src = { name = "Character snapshot", note = "Level, quest log and equipment" }
	if type(snap.savedAt) == "number" and ctx.now >= snap.savedAt then
		src.age = ctx.now - snap.savedAt
	end
	card.sources[#card.sources + 1] = src
	if not hasCompleted then
		card.warnings[#card.warnings + 1] = "I cannot see which quests you have finished, so done quests may appear "
			.. "and quests that need a prequest are left out."
	end

	local out = { level = level, turnIn = Json.array({}), quests = Json.array({}), dungeons = Json.array({}) }
	for i = 1, #turnIn do
		out.turnIn[i] = turnIn[i].id
	end
	for i = 1, #top do
		out.quests[i] = { id = top[i].id, score = top[i].score, level = top[i].q.lvl }
	end
	for i = 1, #dungeons do
		out.dungeons[i] = { map = dungeons[i].map, name = dungeons[i].n, level = dungeons[i].lvl }
	end
	return card, out
end
