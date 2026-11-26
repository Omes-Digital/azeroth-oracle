local S = require("tests.lua.stub.support")

-- The wider character data read on every build (contract 5.2, 9.2): experience, talents, reputation, achievements
-- and the player's other characters. Each client model is off until the spec turns it on (tests/lua/stub/api.lua).

local function build(w, opts)
	local snap = assert(w.ns.Snapshot.build(opts or {}))
	local ok, errors = w.ns.Schema.validate("snapshot", snap)
	assert(ok, errors and errors[1] and (errors[1].path .. ": " .. errors[1].message))
	return snap
end

local function hidden(snap, path)
	return S.contains(snap.hidden or {}, path)
end

describe("Snapshot: the wider character data", function()
	local w

	before_each(function()
		w = S.login()
	end)

	it("leaves every new part out, and hides nothing, on a client that has none of the functions", function()
		local snap = build(w)
		for _, part in ipairs({ "xp", "talents", "reputation", "achievements", "bank", "mail", "guildBank", "others" }) do
			assert.is_nil(snap[part], part)
		end
		assert.is_nil(snap.hidden)
	end)

	describe("xp", function()
		it("reads experience, the experience for the level, the rest bonus and whether the character rests", function()
			w:enableXp()
			assert.are.same({ at = S.NOW, xp = 4200, max = 21300, rested = 6390, resting = true }, build(w).xp)
		end)

		it("has no rested field without a rest bonus", function()
			local x = w:enableXp({ xp = 10, max = 400, rested = nil, resting = false })
			assert.are.same({ at = S.NOW, xp = 10, max = 400, resting = false }, build(w).xp)
			x.rested = 0
			assert.is_nil(build(w).xp.rested)
		end)

		it("is left out and hidden when experience is secret or no whole number", function()
			local x = w:enableXp()
			x.xp = w:secret(4200)
			local snap = build(w)
			assert.is_nil(snap.xp)
			assert.is_true(hidden(snap, "xp"))
			x.xp = 12.5
			snap = build(w)
			assert.is_nil(snap.xp)
			assert.is_true(hidden(snap, "xp"))
			x.xp, x.max = 5, 0 -- a level that needs no experience is the level cap, not an unreadable value
			snap = build(w)
			assert.are.same({ at = S.NOW, cap = true, resting = true }, snap.xp)
			assert.is_nil(snap.hidden)
		end)

		it("keeps the part and hides only the rest bonus when that alone is secret", function()
			local x = w:enableXp()
			x.rested = w:secret(6390)
			local snap = build(w)
			assert.are.same({ at = S.NOW, xp = 4200, max = 21300, resting = true }, snap.xp)
			assert.is_true(hidden(snap, "xp.rested"))
		end)

		it("is left out without a hidden path when one of the functions is missing", function()
			w:enableXp()
			rawset(w.env, "GetXPExhaustion", nil)
			local snap = build(w)
			assert.is_nil(snap.xp)
			assert.is_nil(snap.hidden)
		end)
	end)

	describe("talents", function()
		it("reads the points per tree in the client's order and the talents taken, by spell", function()
			w:enableTalents()
			assert.are.same({
				at = S.NOW,
				trees = { { name = "Arms", points = 3 }, { name = "Fury", points = 10 }, { name = "Protection", points = 0 } },
				taken = {
					{ spell = 12282, rank = 3, tree = 1 },
					{ spell = 12319, rank = 5, tree = 2 },
					{ spell = 12321, rank = 5, tree = 2 },
				},
			}, build(w).talents)
		end)

		it("orders the trees by their place in the window, whatever order the client lists them in", function()
			local t = w:enableTalents()
			t.groups = { t.groups[3], t.groups[1], t.groups[2] }
			local part = build(w).talents
			assert.are.same({ "Arms", "Fury", "Protection" }, { part.trees[1].name, part.trees[2].name, part.trees[3].name })
			assert.are.equal(1, part.taken[1].tree)
		end)

		it("reads the configuration of the active spec group only", function()
			local t = w:enableTalents({ group = 2, configs = { [1] = 501, [2] = 502 } })
			assert.are.equal(3, #build(w).talents.taken)
			assert.are.same({ [502] = true }, t.configsUsed)
		end)

		it("cleans tree names and cuts them to 80 characters", function()
			local t = w:enableTalents()
			t.groups[1].displayName = "|cffff0000Ar|rms|n  \1 " .. string.rep("é", 100)
			local name = build(w).talents.trees[1].name
			assert.are.equal("Arms " .. string.rep("é", 75), name)
		end)

		it("stops at 150 talents and says so", function()
			local t = w:enableTalents()
			t.nodes = {}
			for i = 1, 160 do
				t.nodes[i] = { id = 1000 + i, group = 11, ranks = 1, entry = 2000 + i, definition = 3000 + i, spell = 5000 + i }
			end
			local part = build(w).talents
			assert.are.equal(150, #part.taken)
			assert.is_true(part.truncated)
			assert.are.equal(5001, part.taken[1].spell)
		end)

		it("is left out without a hidden path while the character has no talent configuration", function()
			w:enableTalents({ configs = {} })
			local snap = build(w)
			assert.is_nil(snap.talents)
			assert.is_nil(snap.hidden)
		end)

		it("skips a talent it cannot read and hides talents.taken", function()
			local t = w:enableTalents()
			t.nodes[1].ranks = w:secret(5)
			t.nodes[3].spell = w:secret(12319)
			local snap = build(w)
			assert.are.same({ { spell = 12282, rank = 3, tree = 1 } }, snap.talents.taken)
			assert.is_true(hidden(snap, "talents.taken"))
		end)

		it("is left out and hidden when a tree's name or points cannot be read", function()
			local t = w:enableTalents()
			t.groups[2].spent = w:secret(10)
			local snap = build(w)
			assert.is_nil(snap.talents)
			assert.is_true(hidden(snap, "talents"))
			t.groups[2].spent = 10
			t.groups[1].displayName = w:secret("Arms")
			snap = build(w)
			assert.is_nil(snap.talents)
			assert.is_true(hidden(snap, "talents"))
		end)

		it("calls the nine readers and nothing else", function()
			local t = w:enableTalents()
			build(w)
			local seen = {}
			for _, name in ipairs(t.calls) do
				seen[name] = true
			end
			local names = {}
			for name in pairs(seen) do
				names[#names + 1] = name
			end
			table.sort(names)
			assert.are.same({ "GetActiveSpecGroup", "GetCombatConfigIDForSpecGroup", "GetConfigInfo", "GetDefinitionInfo",
				"GetEntryInfo", "GetGroupCurrencyInfo", "GetGroupDisplayInfoByTreeID", "GetNodeInfo", "GetTreeNodes" }, names)
		end)
	end)

	describe("reputation", function()
		it("reads the factions with standing and progress, by id, without the plain headers", function()
			w:enableReputation()
			assert.are.same({
				at = S.NOW,
				factions = {
					{ id = 47, name = "Ironforge", standing = 4, value = 1200, min = 0, max = 3000 },
					{ id = 72, name = "Stormwind", standing = 5, value = 4200, min = 3000, max = 9000 },
				},
			}, build(w).reputation)
		end)

		it("lists a header that has a standing of its own", function()
			local r = w:enableReputation()
			r.factions[1].isHeaderWithRep = true
			r.factions[1].currentStanding, r.factions[1].nextReactionThreshold = 10, 3000
			assert.are.equal(3, #build(w).reputation.factions)
		end)

		it("says so when a header is collapsed, and expands nothing", function()
			local r = w:enableReputation()
			r.factions[#r.factions + 1] = { factionID = 1119, name = "Steamwheedle Cartel", isHeader = true,
				isHeaderWithRep = false, isCollapsed = true, reaction = 4, currentStanding = 0,
				currentReactionThreshold = 0, nextReactionThreshold = 0 }
			local part = build(w).reputation
			assert.is_true(part.collapsed)
			assert.are.equal(2, #part.factions)
			assert.are.equal(4, #r.factions, "the list is as the player left it")
			assert.is_true(r.factions[4].isCollapsed)
		end)

		it("stops at 150 factions and says so", function()
			local r = w:enableReputation({ factions = {} })
			for i = 1, 160 do
				r.factions[i] = { factionID = 2000 - i, name = "Faction " .. i, isHeader = false, isHeaderWithRep = false,
					isCollapsed = false, reaction = 4, currentStanding = i, currentReactionThreshold = 0,
					nextReactionThreshold = 3000 }
			end
			local part = build(w).reputation
			assert.are.equal(150, #part.factions)
			assert.is_true(part.truncated)
			assert.is_true(part.factions[1].id < part.factions[2].id)
		end)

		it("skips a faction it cannot read and hides reputation.factions", function()
			local r = w:enableReputation()
			r.factions[2].reaction = w:secret(5)
			local snap = build(w)
			assert.are.same({ { id = 47, name = "Ironforge", standing = 4, value = 1200, min = 0, max = 3000 } },
				snap.reputation.factions)
			assert.is_true(hidden(snap, "reputation.factions"))
		end)

		it("keeps a faction whose progress is not readable, without the progress", function()
			local r = w:enableReputation()
			r.factions[2].currentStanding = w:secret(4200)
			local snap = build(w)
			assert.are.same({ id = 72, name = "Stormwind", standing = 5 }, snap.reputation.factions[2])
			assert.is_true(hidden(snap, "reputation.factions"))
		end)

		it("cleans faction names, cuts them to 80 characters and lists a faction once", function()
			local r = w:enableReputation()
			r.factions[2].name = "|cff00ff00Storm|rwind|T123:0|t" .. string.rep("x", 100)
			r.factions[4] = r.factions[3]
			local part = build(w).reputation
			assert.are.equal(2, #part.factions)
			assert.are.equal("Stormwind" .. string.rep("x", 71), part.factions[2].name)
		end)

		it("is left out and hidden when the number of factions cannot be read", function()
			w:enableReputation()
			w.env.C_Reputation.GetNumFactions = function() return w:secret(3) end
			local snap = build(w)
			assert.is_nil(snap.reputation)
			assert.is_true(hidden(snap, "reputation"))
		end)
	end)

	describe("achievements", function()
		it("reads the points and the number completed", function()
			w:enableAchievements()
			assert.are.same({ at = S.NOW, points = 120, completed = 14 }, build(w).achievements)
		end)

		it("is left out and hidden when a value is secret or no whole number", function()
			local a = w:enableAchievements()
			a.points = w:secret(120)
			local snap = build(w)
			assert.is_nil(snap.achievements)
			assert.is_true(hidden(snap, "achievements"))
			a.points, a.completed = 120, "many"
			snap = build(w)
			assert.is_nil(snap.achievements)
			assert.is_true(hidden(snap, "achievements"))
		end)

		it("is left out without a hidden path on a game type without achievements", function()
			w:enableAchievements()
			rawset(w.env, "GetNumCompletedAchievements", nil)
			local snap = build(w)
			assert.is_nil(snap.achievements)
			assert.is_nil(snap.hidden)
		end)
	end)

	describe("others", function()
		local function about(name, extra)
			local rec = { name = name, realm = "Synthetic", class = "MAGE", level = 5, money = 990000,
				professions = { { skillLine = 171, name = "Alchemy", skill = 120, max = 150 } }, at = S.NOW - 86400 }
			for k, v in pairs(extra or {}) do
				rec[k] = v
			end
			return rec
		end

		it("saves a small record of this character with every save", function()
			assert(w.ns.Snapshot.save())
			assert.are.same({
				name = "Testchar", realm = "Synthetic", class = "WARRIOR", level = 24, money = 154321,
				professions = { { skillLine = 164, name = "Blacksmithing", skill = 95, max = 150 } }, at = S.NOW,
			}, S.db(w).chars[S.KEY].about)
		end)

		it("lists the other characters this addon saved, not this one", function()
			assert(w.ns.Snapshot.save())
			S.db(w).chars["Synthetic-Bankalt"] = { about = about("Bankalt") }
			S.db(w).chars["Otherrealm-Zed"] = { about = about("Zed", { realm = "Otherrealm", money = false }) }
			local part = build(w).others
			assert.are.equal(S.NOW, part.at)
			assert.are.same({
				{ name = "Zed", realm = "Otherrealm", class = "MAGE", level = 5,
					professions = { { skillLine = 171, name = "Alchemy", skill = 120, max = 150 } }, at = S.NOW - 86400 },
				{ name = "Bankalt", realm = "Synthetic", class = "MAGE", level = 5, money = 990000,
					professions = { { skillLine = 171, name = "Alchemy", skill = 120, max = 150 } }, at = S.NOW - 86400 },
			}, part.list)
			assert.is_nil(part.truncated)
		end)

		it("reads a character saved by an older version from its saved snapshot, once", function()
			-- what a version before this one left behind for another character: the AO1.snap text only
			local other = S.login()
			other.state.name, other.state.class, other.state.level, other.state.money = "Oldalt", "ROGUE", 31, 777
			local text = assert(other.ns.Snapshot.save())
			local db = S.db(w)
			db.snapshots["Synthetic-Oldalt"] = text
			local decodes = 0
			local decode = w.ns.Codec.decode
			w.ns.Codec.decode = function(...)
				decodes = decodes + 1
				return decode(...)
			end
			local list = build(w).others.list
			assert.are.equal(1, #list)
			assert.are.same({ "Oldalt", "Synthetic", "ROGUE", 31, 777, S.NOW },
				{ list[1].name, list[1].realm, list[1].class, list[1].level, list[1].money, list[1].at })
			assert.are.equal("Blacksmithing", list[1].professions[1].name)
			assert.are.equal(1, decodes)
			assert.are.equal("Oldalt", db.chars["Synthetic-Oldalt"].about.name)
			build(w)
			assert.are.equal(1, decodes, "the record is kept, the text is not decoded again")
		end)

		it("skips a saved text that does not decode, and does not try it again", function()
			local db = S.db(w)
			db.snapshots["Synthetic-Broken"] = "AO1.snap.12.00000000.AAAA"
			local decodes = 0
			local decode = w.ns.Codec.decode
			w.ns.Codec.decode = function(...)
				decodes = decodes + 1
				return decode(...)
			end
			assert.is_nil(build(w).others)
			assert.is_nil(build(w).others)
			assert.are.equal(1, decodes)
		end)

		it("decodes nothing in combat", function()
			local other = S.login()
			other.state.name = "Oldalt"
			S.db(w).snapshots["Synthetic-Oldalt"] = assert(other.ns.Snapshot.save())
			w.state.combat = true
			assert.is_nil(build(w).others)
			w.state.combat = false
			assert.are.equal(1, #build(w).others.list)
		end)

		it("stops at 20 characters and at 12 professions each, and says so", function()
			local db = S.db(w)
			for i = 1, 23 do
				db.chars[string.format("Synthetic-Alt%02d", i)] = { about = about(string.format("Alt%02d", i)) }
			end
			local many = {}
			for i = 1, 15 do
				many[i] = { skillLine = 100 + i, name = "Line " .. i, skill = 1, max = 75 }
			end
			db.chars["Synthetic-Alt01"].about.professions = many
			local part = build(w).others
			assert.are.equal(20, #part.list)
			assert.is_true(part.truncated)
			assert.are.equal("Alt01", part.list[1].name)
			assert.are.equal(12, #part.list[1].professions)
			-- the professions alone: 20 characters, one of them with 15 professions
			for i = 21, 23 do
				db.chars[string.format("Synthetic-Alt%02d", i)] = nil
			end
			part = build(w).others
			assert.are.equal(20, #part.list)
			assert.is_true(part.truncated)
			db.chars["Synthetic-Alt01"].about.professions = { many[1], many[2] }
			assert.is_nil(build(w).others.truncated)
		end)

		it("drops a stored record with a wrong type and cleans the names of the others", function()
			local db = S.db(w)
			db.chars["Synthetic-Bad"] = { about = about("Bad", { level = "high" }) }
			db.chars["Synthetic-Odd"] = { about = about("|cffff0000Odd|r\1one", { class = w:secret("MAGE") }) }
			db.chars["Synthetic-Fine"] = { about = about("|cff00ff00Fi|r|ne" .. string.rep("y", 100)) }
			local part = build(w).others
			assert.are.equal(1, #part.list)
			assert.are.equal("Fi e" .. string.rep("y", 76), part.list[1].name) -- |n is the client's line break
		end)

		it("never holds an account name, a BattleTag or a path", function()
			assert(w.ns.Snapshot.save())
			S.db(w).chars["Synthetic-Bankalt"] = { about = about("Bankalt", { battleTag = "Player#1234",
				account = "ACCOUNTNAME", path = "C:\\Users\\someone" }) }
			local text = assert(w.ns.Json.encode(build(w).others))
			assert.is_nil(text:find("Player#1234", 1, true))
			assert.is_nil(text:find("ACCOUNTNAME", 1, true))
			assert.is_nil(text:find("someone", 1, true))
		end)
	end)

	describe("size limits (9.7)", function()
		local function decodeSnap(text)
			local kind, payload = w.ns.Codec.decode(text, "snap")
			assert.are.equal("snap", kind)
			return payload
		end

		local function rows(n, first)
			local items = {}
			for i = 1, n do
				items[i] = { id = first + i, count = 1 }
			end
			return items
		end

		-- a full bank (600 rows), a full guild bank (1,000 rows) and a mailbox with 200 kinds of item
		local function stored()
			local tabs = {}
			for tab = 1, 8 do
				tabs[tab] = { at = S.NOW, items = rows(125, 30000 + tab * 1000) }
			end
			S.db(w).chars[S.KEY] = {
				bank = { at = S.NOW, items = rows(600, 40000) },
				guildBank = { tabs = tabs },
				mail = { at = S.NOW, mails = 50, money = 1, items = rows(200, 50000) },
			}
		end

		local function completed(n)
			local many = {}
			for i = 1, n do
				many[i] = 100000 + i
			end
			w.state.completed = many
		end

		it("the copy text gives up the guild bank first and keeps the rest when that is enough", function()
			stored()
			completed(3000)
			local full = assert(w.ns.Snapshot.encode({}))
			assert.is_true(#full > 65535, "the full snapshot is " .. #full)
			local text = assert(w.ns.Snapshot.copyText())
			assert.is_true(#text <= 65535)
			local snap = decodeSnap(text)
			assert.are.same({ "guildBank" }, snap.omitted)
			assert.is_nil(snap.guildBank)
			assert.are.equal(600, #snap.bank.items)
			assert.are.equal(200, #snap.mail.items)
			assert.are.equal(3000, #snap.quests.completed)
			-- the saved snapshot stays complete
			local kept = decodeSnap(S.db(w).snapshots[S.KEY])
			assert.is_nil(kept.omitted)
			assert.are.equal(8, #kept.guildBank.tabs)
		end)

		it("then the bank, and only then the next part", function()
			stored()
			completed(5500)
			local snap = decodeSnap(assert(w.ns.Snapshot.copyText()))
			assert.are.same({ "bank", "guildBank" }, snap.omitted)
			assert.is_nil(snap.bank)
			assert.are.equal(200, #snap.mail.items)
			assert.are.equal(5500, #snap.quests.completed)
		end)

		it("gives up the new parts before the guide", function()
			local guide = { guide = { name = "Long Fixture", steps = {} } }
			for i = 1, 100 do
				local els = {}
				for j = 1, 12 do
					els[j] = { tag = "accept", questId = 2000000000 + i * 16 + j }
				end
				guide.guide.steps[i] = { elements = els }
			end
			w:enableRestedXP(guide)
			stored()
			local full = assert(w.ns.Snapshot.encode({}))
			assert.is_true(#full > 65535, "the full snapshot is " .. #full)
			local text, snap = w.ns.Snapshot.encode({ forCopy = true })
			assert.is_true(#text <= 65535)
			assert.are.equal(100, #snap.guide.steps)
			assert.is_nil(snap.guildBank)
			assert.is_true(S.contains(snap.omitted, "guildBank"))
			assert.is_false(S.contains(snap.omitted, "guide"))
		end)

		it("a compact snapshot leaves the long parts out and names only those that were there", function()
			S.db(w).chars[S.KEY] = { bank = { at = S.NOW, items = rows(3, 40000) },
				mail = { at = S.NOW, mails = 1, money = 0, items = {} } }
			S.db(w).chars["Synthetic-Bankalt"] = { about = { name = "Bankalt", realm = "Synthetic", class = "MAGE",
				level = 5, professions = {}, at = S.NOW } }
			w:enableXp()
			w:enableTalents()
			w:enableReputation()
			w:enableAchievements()
			completed(20000)
			local snap = decodeSnap(assert(w.ns.Snapshot.copyText()))
			assert.are.same({ "bank", "mail", "others", "quests.completed", "reputation", "talents" }, snap.omitted)
			for _, name in ipairs({ "bank", "mail", "others", "reputation", "talents", "guildBank", "guide" }) do
				assert.is_nil(snap[name], name)
			end
			assert.is_nil(snap.quests.completed)
			-- the two short parts stay
			assert.are.equal(4200, snap.xp.xp)
			assert.are.equal(120, snap.achievements.points)
			-- built directly, a compact snapshot says the same
			assert.are.same(snap.omitted, w.ns.Snapshot.build({ compact = true }).omitted)
		end)

		it("a compact snapshot of a character without the new parts omits what it did before", function()
			assert.are.same({ "quests.completed" }, w.ns.Snapshot.build({ compact = true }).omitted)
		end)

		it("a saved snapshot too large for the codec gives up the same parts in the same order", function()
			stored()
			local base = #assert(w.ns.Json.encode(assert(w.ns.Snapshot.build({}))))
			completed(math.ceil((1048576 + 5000 - base) / 7))
			local text, snap = w.ns.Snapshot.save()
			assert.is_string(text)
			assert.are.same({ "guildBank" }, snap.omitted)
			assert.are.equal(600, #snap.bank.items)
			assert.are.same({ "guildBank" }, decodeSnap(S.db(w).snapshots[S.KEY]).omitted)
		end)
	end)
end)
