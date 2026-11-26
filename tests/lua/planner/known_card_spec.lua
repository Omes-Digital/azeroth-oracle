local helper = require("tests.lua.helper")

-- The card of the Refresh button, "What the addon knows" (contract 9.6, 11.9): what the click did, and the Parts
-- table of the snapshot card, row for row. It is no tool: the window's button asks for it, a model never does.
describe("What the addon knows", function()
	local ns, snap

	before_each(function()
		ns = helper.loadAddon()
		snap = helper.readJson(ns, "tests/fixtures/cards/valid-snapshot-more.json").value
	end)

	local function ctx(snapshot)
		return helper.ctx(ns, { data = helper.dataMini(), snapshot = snapshot })
	end

	local function known(snapshot, info)
		local card = ns.Tools.knownCard(ctx(snapshot), info)
		local ok, errors = ns.Cards.validate(card)
		assert(ok, errors and errors[1] and (errors[1].path .. ": " .. errors[1].message))
		return card
	end

	local function section(card, heading)
		for _, s in ipairs(card.sections) do
			if s.heading == heading then
				return s
			end
		end
	end

	local function partRow(card, name)
		for _, row in ipairs(section(card, "Parts").table.rows) do
			if row[1] == name then
				return row
			end
		end
	end

	it("gives each part its age as a share of the 7 days, and none to a part without an age (5.1, 9.8)", function()
		local DAY = 86400
		snap.bags.at = helper.NOW - 3.5 * DAY
		snap.equipped.at = helper.NOW - 30 * DAY
		snap.quests.at = helper.NOW
		snap.bank = nil
		local t = section(known(snap, { saved = "saved", off = { mail = true } }), "Parts").table
		assert.are.equal(#t.rows, #t.shares)
		local share = {}
		for i, row in ipairs(t.rows) do
			share[row[1]] = t.shares[i]
			assert.are.equal(row[2] == "-", t.shares[i] == -1, row[1])
		end
		assert.are.equal(50, share.bags)
		assert.are.equal(100, share.equipped)
		assert.are.equal(0, share.quests)
		assert.are.equal(-1, share.bank) -- missing
		assert.are.equal(-1, share.mail) -- switched off
		-- the snapshot card of the tool has the same table
		local tool = ns.Tools.knownCard(ctx(snap), {})
		assert.is_table(section(tool, "Parts").table.shares)
	end)

	it("is a snapshot card with its own title and the character in the subtitle", function()
		local card = known(snap, { saved = "saved" })
		assert.are.equal("snapshot", card.kind)
		assert.are.equal("What the addon knows", card.title)
		assert.are.equal("Testchar, level 24 Warrior", card.subtitle)
	end)

	it("has the Parts table of the snapshot card, row for row", function()
		snap.bank.at = helper.NOW - 9 * 86400
		snap.mail = nil
		local mine = known(snap, { saved = "saved" })
		local theirs = ns.Registry.run(ctx(snap), "character_snapshot", ns.Json.object({}))
		assert.are.same(section(theirs, "Parts"), section(mine, "Parts"))
		assert.are.same({ "bank", "9d", "older than 7 days: open your bank" }, partRow(mine, "bank"))
		assert.are.same({ "mail", "-", "missing: open a mailbox" }, partRow(mine, "mail"))
		assert.are.same({ "talents", "0s", "ok" }, partRow(mine, "talents"))
		assert.is_truthy(table.concat(mine.warnings, "\n"):find(
			"Snapshot part bank is older than 7 days: open your bank.", 1, true))
		assert.is_nil(table.concat(mine.warnings, "\n"):find("Snapshot part mail", 1, true))
	end)

	it("has a row for the player's own auctions, as the snapshot card does", function()
		local function both()
			local mine = known(snap, { saved = "saved" })
			local theirs = ns.Registry.run(ctx(snap), "character_snapshot", ns.Json.object({}))
			assert.are.same(section(theirs, "Parts"), section(mine, "Parts"))
			return partRow(mine, "auctions"), table.concat(mine.warnings, "\n")
		end
		-- never read: a row that says what to open, and no warning, since a character may have no auction
		local row, warnings = both()
		assert.are.same({ "auctions", "-", "missing: open the Auctions tab at the auction house" }, row)
		assert.is_nil(warnings:find("Snapshot part auctions", 1, true))
		snap.auctions = { at = helper.NOW - 3600, items = { { id = 2840, count = 20, unit = 50, timeLeft = 7200 } } }
		row, warnings = both()
		assert.are.same({ "auctions", "1h", "ok" }, row)
		assert.is_nil(warnings:find("Snapshot part auctions", 1, true))
		snap.auctions.at = helper.NOW - 9 * 86400
		row, warnings = both()
		assert.are.same({ "auctions", "9d", "older than 7 days: open the Auctions tab at the auction house" }, row)
		assert.is_truthy(warnings:find(
			"Snapshot part auctions is older than 7 days: open the Auctions tab at the auction house.", 1, true))
		-- left out to fit the size limit (9.7): read, not missing
		snap.auctions, snap.omitted = nil, { "auctions" }
		row, warnings = both()
		assert.are.same({ "auctions", "-", "left out to keep the snapshot within its size limit" }, row)
		assert.is_nil(warnings:find("Snapshot part auctions", 1, true))
		-- it sits between the guild bank and the other characters
		local names = {}
		for i, r in ipairs(section(known(snap, {}), "Parts").table.rows) do
			names[i] = r[1]
		end
		assert.are.same({ "guildBank", "auctions", "others" }, { names[#names - 2], names[#names - 1], names[#names] })
	end)

	it("has no other section of the snapshot card", function()
		local card = known(snap, { saved = "saved" })
		local headings = {}
		for i, s in ipairs(card.sections) do
			headings[i] = s.heading
		end
		assert.are.same({ "Refresh", "Parts" }, headings)
	end)

	it("says whether the click saved something", function()
		local function lines(info)
			return section(known(snap, info), "Refresh").lines
		end
		assert.are.same({ "Read now: every part that needs no open window.",
			"Saved: something changed since the last save." }, lines({ saved = "saved" }))
		assert.are.same({ "Read now: every part that needs no open window.",
			"Not saved: nothing changed since the last save." }, lines({ saved = "unchanged" }))
		assert.are.same({ "Read now: every part that needs no open window.",
			"Not saved: the character name or realm could not be read." },
			lines({ saved = "failed", message = "the character name or realm could not be read" }))
		assert.are.same({ "Read now: every part that needs no open window." }, lines(nil))
	end)

	it("says how many saves of other characters are still to be read", function()
		local card = known(snap, { saved = "unchanged", waiting = 3 })
		assert.are.equal("Other characters: 3 older saves are still to be read, one at a time. Click Refresh again "
			.. "in a moment.", section(card, "Refresh").lines[3])
		card = known(snap, { saved = "unchanged", waiting = 1 })
		assert.are.equal("Other characters: 1 older save is still to be read. Click Refresh again in a moment.",
			section(card, "Refresh").lines[3])
		assert.is_nil(section(known(snap, { saved = "unchanged", waiting = 0 }), "Refresh").lines[3])
	end)

	it("says the level cap in the row for experience", function()
		snap.xp = { at = snap.xp.at, cap = true, resting = false }
		assert.are.same({ "xp", "0s", "at the level cap: no experience to read" }, partRow(known(snap, {}), "xp"))
	end)

	it("says that a part changed as its window closed, as the snapshot card does", function()
		snap.mail.late = true
		local mine = known(snap, { saved = "saved" })
		assert.are.same({ "mail", "2h", "changed as you closed it: open a mailbox again" }, partRow(mine, "mail"))
		local theirs = ns.Registry.run(ctx(snap), "character_snapshot", ns.Json.object({}))
		assert.are.same(section(theirs, "Parts"), section(mine, "Parts"))
		assert.is_truthy(table.concat(mine.warnings, "\n"):find(
			"Snapshot part mail changed as you closed it: open a mailbox again.", 1, true))
	end)

	it("cleans a save message that holds control characters, and cuts a long one", function()
		local card = known(snap, { saved = "failed", message = "bad\1thing\n" .. string.rep("x", 900) })
		local line = section(card, "Refresh").lines[2]
		assert.is_nil(line:find("[%z\1-\31]"))
		assert.is_true(#line <= 400)
	end)

	it("puts a space where a save message holds a control character", function()
		local card = known(snap, { saved = "failed", message = "bad\1thing\nnext\tword\127end" })
		assert.are.equal("Not saved: bad thing next word end.", section(card, "Refresh").lines[2])
		card = known(snap, { saved = "failed", message = "\n\1" })
		assert.are.equal("Not saved: the snapshot could not be saved.", section(card, "Refresh").lines[2])
	end)

	it("is a missing card without a snapshot", function()
		local card = ns.Tools.knownCard(ctx(nil), {})
		assert.are.equal("missing", card.kind)
		assert.is_true(ns.Cards.validate(card))
	end)

	it("is a missing card for a snapshot without a character, and says what to click", function()
		snap.character = nil
		local card = ns.Tools.knownCard(ctx(snap), { saved = "saved" })
		assert.is_true(ns.Cards.validate(card))
		assert.are.equal("missing", card.kind)
		assert.are.equal("No character snapshot", card.title)
		assert.are.same({ "I could not read your character just now, so I cannot tell what the addon knows.",
			"Wait until your character has loaded, then click Refresh on Home again." }, card.sections[1].lines)
		card = ns.Tools.knownCard(ctx("no table"), {})
		assert.are.equal("No character snapshot", card.title)
	end)

	it("names its two sources: the snapshot read just now, and the game data with its build", function()
		local card = known(snap, { saved = "saved" })
		assert.are.equal(2, #card.sources)
		assert.are.same({ name = "Character snapshot", note = "Read in the game", age = 0 }, card.sources[1])
		assert.are.same(ns.Cards.dataSource(ctx(snap)), card.sources[2])
		assert.are.equal("Client tables (wago.tools)", card.sources[2].name)
		assert.is_truthy(card.sources[2].build)
		-- without the game data there is the one source
		local bare = ns.Tools.knownCard(helper.ctx(ns, { data = false, snapshot = snap }), {})
		assert.are.equal(1, #bare.sources)
	end)

	it("is not a tool: the registry does not list it", function()
		for _, def in ipairs(ns.Registry.list()) do
			assert.are_not.equal("known", def.name)
			assert.is_nil(def.name:find("refresh", 1, true))
		end
	end)
end)
