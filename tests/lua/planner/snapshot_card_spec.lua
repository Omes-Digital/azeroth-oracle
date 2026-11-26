local helper = require("tests.lua.helper")

-- character_snapshot (contract 3.3, 11.9) with the wider character data of 5.2: a row per part with its age and what
-- to open when it is missing, and short sections for experience, talents, the stored items and other characters.
describe("character_snapshot: the wider character data", function()
	local ns, snap, plain

	before_each(function()
		ns = helper.loadAddon()
		snap = helper.readJson(ns, "tests/fixtures/cards/valid-snapshot-more.json").value
		plain = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
	end)

	local function run(snapshot)
		local card, data = ns.Registry.run(helper.ctx(ns, { data = helper.dataMini(), snapshot = snapshot }),
			"character_snapshot", ns.Json.object({}))
		local ok, errors = ns.Cards.validate(card)
		assert(ok, errors and errors[1] and (errors[1].path .. ": " .. errors[1].message))
		return card, data
	end

	local function section(card, heading)
		for _, s in ipairs(card.sections) do
			if s.heading == heading then
				return s
			end
		end
	end

	local function has(lines, text)
		for _, line in ipairs(lines or {}) do
			if line == text then
				return true
			end
		end
		return false
	end

	local function partRow(card, name)
		for _, row in ipairs(section(card, "Parts").table.rows) do
			if row[1] == name then
				return row
			end
		end
	end

	it("says experience, the rest bonus, reputation and achievements in the Character section", function()
		local lines = section(run(snap), "Character").lines
		assert.is_true(has(lines, "Experience: 4200 of 21300 for this level"))
		assert.is_true(has(lines, "Rested experience: 6390, resting now"))
		assert.is_true(has(lines, "Reputation: 3 factions (some headers are collapsed, their factions are not read)"))
		assert.is_true(has(lines, "Achievements: 14 completed, 120 points"))
	end)

	it("says when there is no rest bonus", function()
		snap.xp.rested, snap.xp.resting = nil, false
		assert.is_true(has(section(run(snap), "Character").lines, "Rested experience: none, not resting"))
	end)

	it("says that there is no experience to read at the level cap, in the line and in the row", function()
		snap.xp = { at = snap.xp.at, cap = true, resting = true }
		local card = run(snap)
		local lines = section(card, "Character").lines
		assert.is_true(has(lines, "Experience: none to read at the level cap, resting now"))
		for _, line in ipairs(lines) do
			assert.is_nil(line:find("Rested experience", 1, true), line)
			assert.is_nil(line:find(" for this level", 1, true), line)
		end
		assert.are.same({ "xp", "0s", "at the level cap: no experience to read" }, partRow(card, "xp"))
		assert.is_nil(table.concat(card.warnings, "\n"):find("Snapshot part xp", 1, true))
		-- a week later the row still says the cap and asks for nothing
		snap.xp.at = helper.NOW - 30 * 86400
		card = run(snap)
		assert.are.same({ "xp", "30d", "at the level cap: no experience to read" }, partRow(card, "xp"))
		assert.is_nil(table.concat(card.warnings, "\n"):find("Snapshot part xp", 1, true))
	end)

	it("shows the talent points per tree and how many talents are taken", function()
		assert.are.same({ "Arms: 3 points", "Fury: 10 points", "Protection: 0 points", "Talents taken: 3" },
			section(run(snap), "Talents").lines)
		snap.talents.truncated = true
		assert.is_true(has(section(run(snap), "Talents").lines, "Talents taken: 3 (the list was cut at a limit)"))
	end)

	it("shows kinds and totals of the bank, the mail and the guild bank with their age", function()
		assert.are.same({
			"Bank: 2 kinds of item, 74 in total, read 1h ago",
			"Mail: 2 mails, 1g 50s 00c attached, 1 kinds of item, 20 in total, read 2h ago "
				.. "(the mailbox showed only part of your mail)",
			"Guild bank: 2 tabs seen, 1 kinds of item, 40 in total, tabs read between 10m and 1d ago",
		}, section(run(snap), "Bank, mail and guild bank").lines)
		snap.bank.truncated = true
		assert.is_true(has(section(run(snap), "Bank, mail and guild bank").lines,
			"Bank: 2 kinds of item, 74 in total, read 1h ago (the list was cut at a limit)"))
	end)

	it("says how many auctions the player has listed, with their age, and never which items", function()
		snap.auctions = { at = helper.NOW - 720, items = {
			{ id = 2840, count = 10, unit = 900 },
			{ id = 2840, count = 5, unit = 950 },
			{ id = 2841, count = 1, bid = 4000 },
		} }
		local card = run(snap)
		assert.are.same({ "3 auctions of 2 kinds of item, 16 in total, read 12m ago" },
			section(card, "Auctions").lines)
		assert.are.same({ "auctions", "12m", "ok" }, partRow(card, "auctions"))
		snap.auctions.partial = true
		assert.are.same({ "3 auctions of 2 kinds of item, 16 in total, read 12m ago (the game held only part of the "
			.. "list)" }, section(run(snap), "Auctions").lines)
		snap.auctions.partial, snap.auctions.truncated = nil, true
		assert.are.same({ "3 auctions of 2 kinds of item, 16 in total, read 12m ago (the addon keeps the first 200)" },
			section(run(snap), "Auctions").lines)
		local text = helper.cardText(run(snap))
		assert.is_falsy(text:find("2840", 1, true))
		assert.is_falsy(text:find("Copper Bar", 1, true))
	end)

	it("says what to open when the auctions were never read, without a warning", function()
		snap.auctions = nil
		local card = run(snap)
		assert.is_nil(section(card, "Auctions"))
		assert.are.same({ "auctions", "-", "missing: open the Auctions tab at the auction house" },
			partRow(card, "auctions"))
		assert.is_falsy(table.concat(card.warnings, "\n"):find("auctions", 1, true))
	end)

	it("lists the other characters with level, money, professions and age", function()
		local s = section(run(snap), "Other characters")
		assert.are.same({ "Character", "Level", "Money", "Professions", "Saved" }, s.table.columns)
		assert.are.same({
			{ "Bankalt (Synthetic)", "5 Mage", "99g 00s 00c", "Alchemy 120/150", "1d ago" },
			{ "Otherchar (Synthetic)", "31 Rogue", "-", "-", "9d ago" },
		}, s.table.rows)
	end)

	it("has a row per new part with its age", function()
		local card = run(snap)
		assert.are.same({ "xp", "0s", "ok" }, partRow(card, "xp"))
		assert.are.same({ "talents", "0s", "ok" }, partRow(card, "talents"))
		assert.are.same({ "reputation", "0s", "ok" }, partRow(card, "reputation"))
		assert.are.same({ "achievements", "0s", "ok" }, partRow(card, "achievements"))
		assert.are.same({ "bank", "1h", "ok" }, partRow(card, "bank"))
		assert.are.same({ "mail", "2h", "ok" }, partRow(card, "mail"))
		assert.are.same({ "guildBank", "1d", "ok" }, partRow(card, "guildBank")) -- the age of its oldest tab
		assert.are.same({ "others", "0s", "ok" }, partRow(card, "others"))
	end)

	it("says what to open for each part that is missing, without a warning for it", function()
		local card = run(plain)
		assert.are.same({ "bank", "-", "missing: open your bank" }, partRow(card, "bank"))
		assert.are.same({ "mail", "-", "missing: open a mailbox" }, partRow(card, "mail"))
		assert.are.same({ "guildBank", "-", "missing: open your guild bank and look at its tabs" },
			partRow(card, "guildBank"))
		assert.are.same({ "others", "-", "missing: log in your other characters once" }, partRow(card, "others"))
		assert.are.same({ "xp", "-", "missing: log in and ask again" }, partRow(card, "xp"))
		assert.are.same({ "talents", "-", "missing: log in and ask again" }, partRow(card, "talents"))
		assert.are.same({ "reputation", "-", "missing: log in and ask again" }, partRow(card, "reputation"))
		assert.are.same({ "achievements", "-", "missing: this game type may have none" }, partRow(card, "achievements"))
		local text = table.concat(card.warnings, "\n")
		for _, name in ipairs({ "xp", "talents", "reputation", "achievements", "bank", "mail", "guildBank", "others" }) do
			assert.is_nil(text:find("Snapshot part " .. name, 1, true), name)
		end
		assert.is_nil(section(card, "Talents"))
		assert.is_nil(section(card, "Bank, mail and guild bank"))
		assert.is_nil(section(card, "Other characters"))
	end)

	it("warns when a stored part is older than 7 days", function()
		snap.bank.at = helper.NOW - 8 * 86400
		local card = run(snap)
		assert.are.same({ "bank", "8d", "older than 7 days: open your bank" }, partRow(card, "bank"))
		assert.is_truthy(table.concat(card.warnings, "\n"):find(
			"Snapshot part bank is older than 7 days: open your bank.", 1, true))
	end)

	-- `late` (5.2, 9.3): the window closed while a read still waited, so the last change is not in the part.
	it("says that a part changed as its window closed, whatever its age, and what to open again", function()
		snap.bank.late, snap.mail.late, snap.guildBank.late = true, true, true
		local card = run(snap)
		assert.are.same({ "bank", "1h", "changed as you closed it: open your bank again" }, partRow(card, "bank"))
		assert.are.same({ "mail", "2h", "changed as you closed it: open a mailbox again" }, partRow(card, "mail"))
		assert.are.same({ "guildBank", "1d", "changed as you closed it: open your guild bank and look at its tabs again" },
			partRow(card, "guildBank"))
		local warnings = table.concat(card.warnings, "\n")
		assert.is_truthy(warnings:find("Snapshot part bank changed as you closed it: open your bank again.", 1, true))
		assert.is_truthy(warnings:find("Snapshot part mail changed as you closed it: open a mailbox again.", 1, true))
		assert.is_truthy(warnings:find("Snapshot part guildBank changed as you closed it: open your guild bank and "
			.. "look at its tabs again.", 1, true))
		local lines = section(card, "Bank, mail and guild bank").lines
		assert.is_true(has(lines, "Bank: 2 kinds of item, 74 in total, read 1h ago (changed as you closed it: the last "
			.. "change is not counted)"))
		local note = " (changed as you closed it: the last change is not counted)"
		assert.are.equal(note, lines[2]:sub(-#note))
		assert.are.equal(note, lines[3]:sub(-#note))
	end)

	it("says the same of an old part: one row, one warning", function()
		snap.bank.late = true
		snap.bank.at = helper.NOW - 30 * 86400
		local card = run(snap)
		assert.are.same({ "bank", "30d", "changed as you closed it: open your bank again" }, partRow(card, "bank"))
		local n = 0
		for _, warning in ipairs(card.warnings) do
			if warning:find("Snapshot part bank", 1, true) then
				n = n + 1
			end
		end
		assert.are.equal(1, n)
	end)

	it("takes only true for the flag", function()
		snap.bank.late, snap.mail.late = false, nil
		local card = run(snap)
		assert.are.same({ "bank", "1h", "ok" }, partRow(card, "bank"))
		assert.are.same({ "mail", "2h", "ok" }, partRow(card, "mail"))
	end)

	it("says one age for the guild bank when its tabs were read at the same time", function()
		snap.guildBank.tabs[1].at = snap.guildBank.tabs[2].at
		assert.is_true(has(section(run(snap), "Bank, mail and guild bank").lines,
			"Guild bank: 2 tabs seen, 1 kinds of item, 40 in total, last read 10m ago"))
		assert.are.same({ "guildBank", "10m", "ok" }, partRow(run(snap), "guildBank"))
	end)

	it("goes by the oldest guild bank tab: one fresh tab does not hide a tab read 90 days ago", function()
		snap.guildBank.tabs[1].at = helper.NOW - 90 * 86400
		snap.guildBank.tabs[2].at = helper.NOW - 60
		snap.guildBank.at = helper.NOW - 60
		local card = run(snap)
		assert.is_true(has(section(card, "Bank, mail and guild bank").lines,
			"Guild bank: 2 tabs seen, 1 kinds of item, 40 in total, tabs read between 1m and 90d ago"))
		assert.are.same({ "guildBank", "90d", "older than 7 days: open your guild bank and look at its tabs" },
			partRow(card, "guildBank"))
		assert.is_truthy(table.concat(card.warnings, "\n"):find(
			"Snapshot part guildBank is older than 7 days: open your guild bank and look at its tabs.", 1, true))
	end)

	it("says that a part was left out for size, with no advice to open anything and no warning", function()
		local LEFT_OUT = "left out to keep the snapshot within its size limit"
		local names = { "xp", "talents", "reputation", "achievements", "bank", "mail", "guildBank", "others" }
		for _, name in ipairs(names) do
			snap[name] = nil
		end
		snap.omitted = { "achievements", "bank", "guildBank", "mail", "others", "reputation", "talents", "xp" }
		local card = run(snap)
		for _, name in ipairs(names) do
			assert.are.same({ name, "-", LEFT_OUT }, partRow(card, name))
		end
		local text = table.concat(card.warnings, "\n")
		for _, name in ipairs(names) do
			assert.is_nil(text:find("Snapshot part " .. name, 1, true), name)
		end
		for _, row in ipairs(section(card, "Parts").table.rows) do
			assert.is_nil(row[3]:find("open your", 1, true), row[1])
			assert.is_nil(row[3]:find("open a mailbox", 1, true), row[1])
		end
	end)

	it("tells a part left out for size from one that was never read", function()
		snap.guildBank, snap.bank, snap.mail = nil, nil, nil
		snap.omitted = { "guildBank", "quests.completed" }
		local card = run(snap)
		assert.are.same({ "guildBank", "-", "left out to keep the snapshot within its size limit" },
			partRow(card, "guildBank"))
		assert.are.same({ "bank", "-", "missing: open your bank" }, partRow(card, "bank"))
		assert.are.same({ "mail", "-", "missing: open a mailbox" }, partRow(card, "mail"))
	end)

	it("says that the list of other characters is not complete when its flag is set", function()
		snap.others.truncated = true
		assert.is_not_nil(section(run(snap), "Other characters (not complete)"))
	end)

	it("keeps the card inside the limits of 5.1 with every part at its limit", function()
		local items = {}
		for i = 1, 600 do
			items[i] = { id = 1000 + i, count = 2147483647 }
		end
		snap.bank.items = items
		local trees = {}
		for i = 1, 8 do
			trees[i] = { name = string.rep("é", 80), points = 1000 }
		end
		snap.talents.trees = trees
		local list, professions = {}, {}
		for i = 1, 12 do
			professions[i] = { skillLine = 100 + i, name = string.rep("x", 80), skill = 300, max = 300 }
		end
		for i = 1, 20 do
			list[i] = { name = string.rep("n", 80), realm = string.rep("r", 80), class = string.rep("C", 40), level = 1000,
				money = 2147483647, professions = professions, at = helper.NOW }
		end
		snap.others.list = list
		local card = run(snap)
		assert.are.equal(20, #section(card, "Other characters").table.rows)
		assert.is_true(ns.Schema.validate("card", card))
	end)

	it("gives the model no more in data than before", function()
		local _, data = run(snap)
		assert.are.same({ class = "WARRIOR", level = 24, savedAt = helper.NOW }, data)
	end)
end)
