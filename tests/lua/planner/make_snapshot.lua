-- Regenerates tests/fixtures/snapshot-synthetic.json (contract 13): a level 24 Alliance warrior with Blacksmithing 95.
--
--   luajit tests/lua/planner/make_snapshot.lua [--out tests/fixtures/snapshot-synthetic.json]
--
-- Run from the repository root. Item, quest and spell ids are ones data-mini and the real data both hold.

local helper = dofile("tests/lua/helper.lua")

local outPath = "tests/fixtures/snapshot-synthetic.json"
if arg and arg[1] == "--out" then
	outPath = arg[2]
end

local AT = helper.NOW

local snapshot = {
	v = 1,
	synthetic = true,
	seq = 3,
	savedAt = AT,
	client = { at = AT, build = 70959, version = "1.60.1", interface = 16001, locale = "enUS" },
	character = { at = AT, name = "Testchar", realm = "Synthetic", class = "WARRIOR", classId = 1, race = "Human",
		raceId = 1, faction = "Alliance", level = 24 },
	money = { at = AT, copper = 154321 },
	zone = { at = AT, mapId = 1436, name = "Westfall" },
	professions = { at = AT, list = { { skillLine = 164, name = "Blacksmithing", skill = 95, max = 150 } } },
	-- Known at skill 95: difficulty as the linear rule gives it (y, g from the baked table).
	recipes = { bySkillLine = { {
		skillLine = 164, at = AT, skill = 95, partial = false,
		known = {
			{ spell = 2660, difficulty = "grey", skillUps = 1, grey = 55 },
			{ spell = 2661, difficulty = "green", skillUps = 1, grey = 110 },
			{ spell = 2662, difficulty = "grey", skillUps = 1, grey = 90 },
			{ spell = 2663, difficulty = "grey", skillUps = 1, grey = 60 },
			{ spell = 2666, difficulty = "yellow", skillUps = 1, grey = 125 },
			{ spell = 3320, difficulty = "grey", skillUps = 1, grey = 85 },
		},
	} } },
	bags = { at = AT, items = { { id = 2835, count = 12 }, { id = 2840, count = 40 }, { id = 2841, count = 8 } } },
	equipped = { at = AT, slots = { { id = 3471, slot = 5 }, { id = 2851, slot = 6 }, { id = 2852, slot = 7 },
		{ id = 3484, slot = 8 } } },
	quests = {
		at = AT,
		log = { { id = 93089, title = "What Comes Next", level = 13, complete = false },
			{ id = 930002, title = "Fixture: Red Bandanas", level = 20, complete = true } },
		completed = { 166, 94369 },
	},
	spells = { at = AT, known = { 100, 772, 1715, 2687, 3127, 6343, 6673 } },
}

local ns = helper.loadAddon()
local ok, errors = ns.Schema.validate("snapshot", snapshot)
assert(ok, errors and errors[1] and (errors[1].path .. ": " .. errors[1].message) or "invalid snapshot")
local text = assert(ns.Json.encode(snapshot))
local f = assert(io.open(outPath, "wb"))
f:write(text)
f:close()
io.stderr:write("wrote " .. outPath .. "\n")
