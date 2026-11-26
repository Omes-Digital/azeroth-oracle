local helper = require("tests.lua.helper")

-- Contract 11.6 on data-mini (known spells hidden, `req` note, missing class).
describe("Training.list", function()
	local ns, data, snap
	before_each(function()
		ns = helper.loadAddon()
		data = helper.dataMini()
		snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
	end)

	local function run(args, overrides)
		local ctx = helper.ctx(ns, overrides or { data = data, snapshot = snap })
		return ns.Training.list(ctx, args or {})
	end

	local function section(card, heading)
		for _, s in ipairs(card.sections) do
			if s.heading == heading then
				return s
			end
		end
	end

	it("returns a valid training card with the contract's sections and sources", function()
		local card = run()
		assert.is_true(ns.Cards.validate(card))
		assert.are.equal("training", card.kind)
		assert.are.equal("Warrior spells to train", card.title)
		assert.are.equal("Available now", card.sections[1].heading)
		assert.are.equal("Coming up", card.sections[2].heading)
		assert.are.equal("What's Training data (MIT)", card.sources[1].name)
		assert.are.equal("secondary", card.sources[1].note)
		assert.are.equal("Client tables (wago.tools)", card.sources[2].name)
		assert.are.same({ "Level", "Spell", "Cost", "Note" }, card.sections[1].table.columns)
		assert.are.equal(0, #card.warnings) -- the snapshot has a spellbook
	end)

	it("splits at the character level and looks ahead 4 levels by default", function()
		local _, d = run()
		assert.are.equal("WARRIOR", d.class)
		assert.are.equal(24, d.level)
		for _, e in ipairs(d.available) do
			assert.is_true(e.level <= 24)
		end
		assert.is_true(#d.coming > 0)
		for _, e in ipairs(d.coming) do
			assert.is_true(e.level > 24 and e.level <= 28)
		end
	end)

	it("hides spells the snapshot says are known", function()
		local _, d = run()
		local ids = {}
		for _, e in ipairs(d.available) do
			ids[e.id] = true
		end
		for _, known in ipairs(snap.spells.known) do
			assert.is_nil(ids[known], "known spell " .. known .. " is listed")
		end
		assert.is_true(ids[284]) -- Heroic Strike rank 1 is not known
	end)

	it("sorts by level, then name, and totals the available cost", function()
		local card, d = run()
		local avail = section(card, "Available now")
		local rows = avail.table.rows
		for i = 2, #rows do
			local a, b = rows[i - 1], rows[i]
			assert.is_true(tonumber(a[1]) < tonumber(b[1]) or (a[1] == b[1] and a[2] <= b[2]))
		end
		local sum = 0
		for _, e in ipairs(d.available) do
			sum = sum + e.cost
		end
		assert.are.equal("Total: " .. ns.Util.money(sum), avail.lines[1])
	end)

	it("notes a requirement that is not known and not in the same list", function()
		local card = run()
		local rows = section(card, "Available now").table.rows
		local byKey = {}
		for _, row in ipairs(rows) do
			byKey[row[1] .. ":" .. row[2]] = row[4]
		end
		-- req 78 and 71 are rank 1 spells that are not rows of the class list: the snapshot can never report them
		-- known, so they make no note (planners 4)
		assert.are.equal("", byKey["8:Heroic Strike"])
		assert.are.equal("", byKey["16:Heroic Strike"]) -- req 284 is in the same list
		assert.are.equal("", byKey["14:Revenge"])
	end)

	it("notes a requirement that is a class row, not known and not in the list", function()
		data.classSpells.WARRIOR[#data.classSpells.WARRIOR + 1] = { 8, 990200, 10, "Fixture Early Rank", { 990201 } }
		data.classSpells.WARRIOR[#data.classSpells.WARRIOR + 1] = { 40, 990201, 10, "Fixture Late Rank" }
		local card = run({ level = 8 })
		local note
		for _, row in ipairs(section(card, "Available now").table.rows) do
			if row[2] == "Fixture Early Rank" then
				note = row[4]
			end
		end
		assert.are.equal("needs Fixture Late Rank", note)
	end)

	it("gives a rank 1 spell that is not a class row no note, with a spellbook present", function()
		data.classSpells.ROGUE = { { 4, 53, 100, "Backstab", { 1752 } } }
		local card = run({ class = "ROGUE", level = 4 })
		assert.are.equal("", card.sections[1].table.rows[1][4])
	end)

	describe("faction and race rows", function()
		local function names(card)
			local seen = {}
			for _, heading in ipairs({ "Available now", "Coming up" }) do
				for _, row in ipairs(section(card, heading).table.rows) do
					seen[row[2]] = row[4]
				end
			end
			return seen
		end

		it("drops rows of the other faction and other races for a known character", function()
			local seen = names(run())
			assert.is_not_nil(seen["Fixture Alliance Rally"])
			assert.is_not_nil(seen["Fixture Human Might"])
			assert.is_nil(seen["Fixture Horde Stomp"])
			assert.is_nil(seen["Fixture Orc Fury"])
			assert.are.equal("", seen["Fixture Alliance Rally"])
		end)

		it("keeps the Horde and orc rows for a Horde orc", function()
			snap.character.faction = "Horde"
			snap.character.raceId = 2
			local seen = names(run())
			assert.is_nil(seen["Fixture Alliance Rally"])
			assert.is_nil(seen["Fixture Human Might"])
			assert.is_not_nil(seen["Fixture Horde Stomp"])
			assert.is_not_nil(seen["Fixture Orc Fury"])
			-- the Orc row needs the Horde row, which is shown too
			assert.are.equal("", seen["Fixture Orc Fury"])
		end)

		it("keeps restricted rows with a note and out of the total when only a class is given", function()
			local card, d = run({ class = "WARRIOR", level = 20 }, { data = data })
			local seen = names(card)
			assert.are.equal("(Alliance only)", seen["Fixture Alliance Rally"])
			assert.are.equal("(Horde only)", seen["Fixture Horde Stomp"])
			assert.is_truthy(seen["Fixture Human Might"]:find("(race-restricted)", 1, true))
			assert.is_truthy(seen["Fixture Orc Fury"]:find("(race-restricted)", 1, true))
			assert.is_true(ns.Cards.validate(card))
			-- the same list without the four restricted rows costs the total shown
			local plain = 0
			for _, e in ipairs(d.available) do
				if e.id < 990101 or e.id > 990104 then
					plain = plain + e.cost
				end
			end
			assert.are.equal("Total: " .. ns.Util.money(plain), section(card, "Available now").lines[1])
		end)

		it("keeps restricted Available rows out of the Total when the snapshot has no faction or race", function()
			snap.character.level = 20
			snap.character.faction = nil
			snap.character.raceId = nil
			local card, d = run({ class = "WARRIOR" })
			local plain, all, restricted = 0, 0, 0
			for _, e in ipairs(d.available) do
				all = all + e.cost
				if e.id >= 990101 and e.id <= 990104 then
					restricted = restricted + 1
				else
					plain = plain + e.cost
				end
			end
			assert.are.equal(4, restricted, "the four restricted rows must be in Available now")
			assert.are_not.equal(plain, all)
			assert.are.equal("Total: " .. ns.Util.money(plain), section(card, "Available now").lines[1])
		end)

		it("reads fac and race on named rows the same way", function()
			data.classSpells.ROGUE = {
				{ level = 1, id = 1, cost = 5, name = "Own Side", fac = "Alliance" },
				{ level = 1, id = 2, cost = 5, name = "Other Side", fac = "Horde" },
			}
			local seen = names(run({ class = "ROGUE" }))
			assert.is_not_nil(seen["Own Side"])
			assert.is_nil(seen["Other Side"])
		end)
	end)

	it("names a requirement by its row in the class table", function()
		data.classSpells.ROGUE = {
			{ level = 4, id = 53, cost = 100, name = "Backstab", req = { 9999 } },
			{ level = 50, id = 9999, cost = 1, name = "Late Spell" },
		}
		local card = run({ class = "ROGUE", level = 10 }, { data = data })
		assert.are.equal("needs Late Spell", card.sections[2].table.rows[1][4])
	end)

	it("looks ahead to args.level", function()
		local _, d = run({ level = 12 })
		for _, e in ipairs(d.coming) do
			assert.is_true(e.level <= 12)
		end
		local _, d60 = run({ level = 60 })
		local top = 0
		for _, e in ipairs(d60.coming) do
			top = math.max(top, e.level)
		end
		assert.are.equal(60, top)
	end)

	it("lists known spells too and warns when there is no spellbook in the snapshot", function()
		snap.spells = nil
		local card, d = run()
		assert.are.equal(1, #card.warnings)
		assert.is_truthy(card.warnings[1]:find("cannot see your spellbook", 1, true))
		local ids = {}
		for _, e in ipairs(d.available) do
			ids[e.id] = true
		end
		assert.is_true(ids[100]) -- Charge is listed again
	end)

	it("works without a snapshot: level 1, class from args", function()
		local card, d = run({ class = "WARRIOR" }, { data = data })
		assert.is_true(ns.Cards.validate(card))
		assert.are.equal(1, d.level)
		assert.are.equal("Battle Shout", card.sections[1].table.rows[1][2])
		assert.are.equal(1, #d.available)
		assert.are.equal("Charge", card.sections[2].table.rows[1][2])
	end)

	it("answers with a missing card when no class is known", function()
		local card = run({}, { data = data })
		assert.are.equal("missing", card.kind)
		assert.is_true(ns.Cards.validate(card))
		assert.is_truthy(card.sections[1].lines[1]:find("which class", 1, true))
	end)

	it("answers with a missing card for a class without trainer data", function()
		local card = run({ class = "MAGE" })
		assert.are.equal("missing", card.kind)
		assert.are.equal("No trainer data for MAGE", card.title)
		assert.is_true(ns.Cards.validate(card))
	end)

	it("reads the baked positional rows {level, id, cost, name, req?} too", function()
		data.classSpells.ROGUE = { { 1, 1752, 10, "Sinister Strike" }, { 4, 53, 100, "Backstab", { 1752 } } }
		local card = run({ class = "ROGUE", level = 4 }, { data = data, snapshot = nil })
		assert.is_true(ns.Cards.validate(card))
		assert.are.equal("Sinister Strike", card.sections[1].table.rows[1][2])
		assert.are.equal("Backstab", card.sections[2].table.rows[1][2])
		assert.are.equal("", card.sections[2].table.rows[1][4]) -- req 1752 is in the same list
	end)

	it("includes the coverage line", function()
		local card = run()
		local cov = section(card, "Coverage")
		assert.is_truthy(cov.lines[1]:find("Not covered: spells taught by quests or items", 1, true))
	end)

	it("cuts a section at 60 rows and says so", function()
		local rows = {}
		for i = 1, 70 do
			rows[i] = { level = 1, id = 5000 + i, cost = 1, name = string.format("Spell %02d", i) }
		end
		data.classSpells.WARRIOR = rows
		local card = run()
		local avail = section(card, "Available now")
		assert.are.equal(60, #avail.table.rows)
		assert.are.equal("Total: 70c", avail.lines[1])
		assert.is_truthy(avail.lines[2]:find("first 60 of 70", 1, true))
		assert.is_true(ns.Cards.validate(card))
	end)
end)

describe("Training.list refs (5.1)", function()
	it("names every listed spell as a spell ref, without quality", function()
		local ns = helper.loadAddon()
		local ctx = helper.ctx(ns, { data = helper.dataMini(),
			snapshot = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json") })
		local card = ns.Training.list(ctx, {})
		local refs, byKey = helper.checkRefs(ns, card)
		assert.are.same({ type = "spell", id = 284, name = "Heroic Strike" }, byKey["spell:Heroic Strike"])
		assert.are.same({ type = "spell", id = 6546, name = "Rend" }, byKey["spell:Rend"])
		for _, r in ipairs(refs) do
			assert.are.equal("spell", r.type)
			assert.is_nil(r.quality)
		end
	end)
end)
