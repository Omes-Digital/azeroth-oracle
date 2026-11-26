local helper = require("tests.lua.helper")

-- Contract 11.5 on data-mini and the synthetic snapshot: level 24 Alliance warrior in Westfall (mapId 1436), log
-- with quests 93089 (open) and 930002 (complete), completed {166, 94369}.
describe("WhatNext.suggest", function()
	local ns, data, snap
	before_each(function()
		ns = helper.loadAddon()
		data = helper.dataMini()
		snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
	end)

	local function run(overrides)
		local ctx = helper.ctx(ns, overrides or { data = data, snapshot = snap })
		return ns.WhatNext.suggest(ctx, {})
	end

	local function section(card, heading)
		for _, s in ipairs(card.sections) do
			if s.heading == heading then
				return s
			end
		end
	end

	local function nextNames(card)
		local out = {}
		for _, row in ipairs(section(card, "Next quests").table.rows) do
			out[#out + 1] = row[1]
		end
		return out
	end

	it("returns a valid whatnext card with the four sections and sources", function()
		local card = run()
		assert.is_true(ns.Cards.validate(card))
		assert.are.equal("whatnext", card.kind)
		local headings = {}
		for _, s in ipairs(card.sections) do
			headings[#headings + 1] = s.heading
		end
		assert.are.same({ "Turn in", "Next quests", "Dungeons near your level", "Coverage" }, headings)
		assert.are.same({ "Quest", "Lvl", "Zone", "Giver", "Why" }, section(card, "Next quests").table.columns)
		assert.is_truthy(section(card, "Coverage").lines[1]:find("Quests, givers and rewards come from ForeverDB", 1, true))
		assert.are.equal(0, #card.warnings)
	end)

	it("lists log quests that are complete under Turn in", function()
		local card, d = run()
		assert.are.equal("Fixture: Red Bandanas (level 20)", section(card, "Turn in").lines[1])
		assert.are.same({ 930002 }, d.turnIn)
	end)

	it("offers only quests in the level window, for the side, with minimum level and prequest met", function()
		local card = run()
		local got = nextNames(card)
		assert.are.same({ "Fixture: Into the Deadmines", "Fixture: Westfall Patrol", "Fixture: Elwynn Cleanup" }, got)
		local joined = table.concat(got, "|")
		assert.is_nil(joined:find("Stormwind Errand", 1, true)) -- Horde only
		assert.is_nil(joined:find("Far Delivery", 1, true)) -- minimum level 30
		assert.is_nil(joined:find("Deep Waters", 1, true)) -- prequest 94946 not completed
		assert.is_nil(joined:find("What Comes Next", 1, true)) -- in the log
		assert.is_nil(joined:find("The Defias Brotherhood", 1, true)) -- completed
		assert.is_nil(joined:find("Red Bandanas", 1, true)) -- level 20 is below level - 3
	end)

	describe("class quests (QuestSort)", function()
		it("does not offer another class's class quest, but offers the character's own", function()
			data.quests[940006] = { n = "Fixture: Warrior Trial", lvl = 24, min = 18, side = 0, sort = 81,
				giver = { npc = 920003, name = "Fixture Watcher", k = "u", map = 1436, x = 560, y = 470 }, xp = 2400 }
			local got = table.concat(nextNames(run()), "|")
			assert.is_nil(got:find("Paladin Trial", 1, true))
			assert.is_truthy(got:find("Warrior Trial", 1, true))
		end)

		it("offers the Paladin quest to a paladin", function()
			snap.character.class = "PALADIN"
			assert.is_truthy(table.concat(nextNames(run()), "|"):find("Paladin Trial", 1, true))
		end)

		it("skips class quests when the class is unknown, keeps ordinary quests", function()
			snap.character.class = nil
			local got = table.concat(nextNames(run()), "|")
			assert.is_nil(got:find("Paladin Trial", 1, true))
			assert.is_truthy(got:find("Westfall Patrol", 1, true))
		end)

		it("keeps quests whose sort is not a class sort", function()
			data.quests[940007] = { n = "Fixture: Sorted Elsewhere", lvl = 24, min = 18, side = 0, sort = 121,
				giver = { npc = 920003, name = "Fixture Watcher", k = "u", map = 1436, x = 560, y = 470 }, xp = 2400 }
			assert.is_truthy(table.concat(nextNames(run()), "|"):find("Sorted Elsewhere", 1, true))
		end)
	end)

	it("scores 10 - 2 * level gap, +4 zone, +3 gear reward, +2 chain, and sorts by score", function()
		local _, d = run()
		local byId = {}
		for _, q in ipairs(d.quests) do
			byId[q.id] = q.score
		end
		-- 930001: lvl 24 -> 10, zone name "The Deadmines" is not Westfall, giver map 1436 = mapId -> +4,
		-- reward 5193 (cloak, empty back slot) -> +3, pre completed -> +2
		assert.are.equal(19, byId[930001])
		-- 940001: lvl 23 -> 8, giver map = mapId and zone Westfall -> +4 once, reward 2849 (empty mainhand) -> +3
		assert.are.equal(15, byId[940001])
		-- 940004: lvl 25 -> 8, Elwynn, giver on map 2521 -> no zone bonus, no gear
		assert.are.equal(8, byId[940004])
		assert.are.equal(930001, d.quests[1].id)
	end)

	it("takes 2 off a weak quest and breaks score ties by level, then id", function()
		data.quests[930001].weak = true
		local _, d = run()
		local byId = {}
		for _, q in ipairs(d.quests) do
			byId[q.id] = q.score
		end
		assert.are.equal(17, byId[930001])
		-- two quests of equal score and level sort by id
		data.quests[950001] = { n = "A", lvl = 25, min = 20, side = 0, zone = 12, giver = { npc = 1, name = "X", k = "w",
			map = 0, x = 1, y = 1 } }
		data.quests[950002] = { n = "B", lvl = 25, min = 20, side = 0, zone = 12, giver = { npc = 1, name = "X", k = "w",
			map = 0, x = 1, y = 1 } }
		local _, d2 = run()
		local pos = {}
		for i, q in ipairs(d2.quests) do
			pos[q.id] = i
		end
		assert.is_true(pos[940004] < pos[950001] and pos[950001] < pos[950002])
	end)

	it("counts a zone bonus when the zone name matches, and for a 'w' giver only by name", function()
		data.quests[950003] = { n = "Westfall Wanderer", lvl = 24, min = 20, side = 0, zone = 40, giver = { npc = 1,
			name = "X", k = "w", map = 1436, x = 1, y = 1 } }
		local _, d = run()
		local score
		for _, q in ipairs(d.quests) do
			if q.id == 950003 then
				score = q.score
			end
		end
		assert.are.equal(14, score) -- 10 + 4 for the zone name; map 1436 of a 'w' giver is not a uiMap
		data.quests[950003].zone = 12
		local _, d2 = run()
		for _, q in ipairs(d2.quests) do
			if q.id == 950003 then
				score = q.score
			end
		end
		assert.are.equal(10, score) -- no bonus
	end)

	it("treats a missing `min` as lvl - 5", function()
		data.quests[950004] = { n = "No Min Low", lvl = 24, side = 0, zone = 12, giver = { npc = 1, name = "X", k = "w",
			map = 0, x = 1, y = 1 } }
		data.quests[950005] = { n = "No Min", lvl = 30, side = 0, zone = 12, giver = { npc = 1, name = "X", k = "w",
			map = 0, x = 1, y = 1 } }
		local card = run()
		local joined = table.concat(nextNames(card), "|")
		assert.is_truthy(joined:find("No Min Low", 1, true))
		assert.is_nil(joined:find("No Min|", 1, true))
	end)

	it("requires a giver or a start item", function()
		data.quests[950006] = { n = "Nobody Gives This", lvl = 24, min = 20, side = 0, zone = 12 }
		assert.is_nil(table.concat(nextNames(run()), "|"):find("Nobody Gives", 1, true))
	end)

	it("adds Show on map, then a TomTom waypoint, for the best quest when its giver has a uiMap position (x and y "
		.. "times 10)", function()
		local card = run()
		assert.are.equal(2, #card.actions)
		local show, a = card.actions[1], card.actions[2]
		assert.are.equal("map_show", show.type)
		assert.are.equal("Show on map: Fixture Watcher", show.label)
		assert.is_nil(show.requires)
		assert.are.same({ title = "Fixture Watcher", map = 1436, x = 5600, y = 4700 }, show.data)
		assert.are.equal("tomtom_waypoint", a.type)
		assert.are.equal("Waypoint: Fixture Watcher", a.label)
		assert.are.equal("TomTom", a.requires)
		assert.are.same({ title = "Fixture Watcher", map = 1436, x = 5600, y = 4700 }, a.data)
		assert.are_not.equal(show.data, a.data) -- two tables, not one shared
		assert.is_true(ns.Cards.validate(card))
		-- a giver with half a position gets neither, and no error
		local y = data.quests[930001].giver.y
		data.quests[930001].giver.y = nil
		assert.are.equal(0, #run().actions)
		data.quests[930001].giver.y = y
		-- a world-position giver gets neither
		data.quests[930001].giver.k = "w"
		assert.are.equal(0, #(run().actions))
	end)

	it("lists dungeons within three levels", function()
		local card = run()
		local lines = section(card, "Dungeons near your level").lines
		assert.are.equal("Blackfathom Deeps, about level 22", lines[1])
		assert.are.equal(1, #lines) -- Deadmines (16) is out, Molten Core (60) is out
		snap.character.level = 17
		local card2 = run()
		assert.are.equal("Deadmines, about level 16", section(card2, "Dungeons near your level").lines[1])
	end)

	it("warns when completed quests are unknown and then leaves out quests with a prequest", function()
		snap.quests.completed = nil
		local card = run()
		assert.are.equal(1, #card.warnings)
		assert.is_truthy(card.warnings[1]:find("which quests you have finished", 1, true))
		local joined = table.concat(nextNames(card), "|")
		assert.is_nil(joined:find("Into the Deadmines", 1, true)) -- its prequest cannot be confirmed
		assert.is_truthy(joined:find("Westfall Patrol", 1, true))
	end)

	it("says so when nothing fits", function()
		snap.character.level = 55
		local card = run()
		assert.is_truthy(section(card, "Next quests").lines[1]:find("No quest", 1, true))
		assert.is_true(ns.Cards.validate(card))
	end)

	it("answers with a missing card without a snapshot or without quest data", function()
		local card = run({ data = data })
		assert.are.equal("missing", card.kind)
		local card2 = run({ data = {}, snapshot = snap })
		assert.are.equal("missing", card2.kind)
		assert.is_true(ns.Cards.validate(card))
		assert.is_true(ns.Cards.validate(card2))
	end)
end)
