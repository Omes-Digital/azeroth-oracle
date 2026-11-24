local S = require("tests.lua.stub.support")

-- The snapshot builder (contract 9.7): normal, secret and nil values, compaction, saving.

local function decodeSnap(w, text)
	local kind, payload = w.ns.Codec.decode(text, "snap")
	assert.are.equal("snap", kind, kind == nil and (payload.code .. ": " .. tostring(payload.message)) or nil)
	return payload
end

describe("Snapshot", function()
	local w

	before_each(function()
		w = S.login()
	end)

	it("reads the character, money, zone, bags, equipment, quests and professions", function()
		local snap = assert(w.ns.Snapshot.build({}))
		assert.are.equal("Testchar", snap.character.name)
		assert.are.equal("Synthetic", snap.character.realm)
		assert.are.equal("WARRIOR", snap.character.class)
		assert.are.equal(24, snap.character.level)
		assert.are.equal(154321, snap.money.copper)
		assert.are.equal(1453, snap.zone.mapId)
		assert.are.equal(70959, snap.client.build)
		assert.are.equal(16001, snap.client.interface)
		-- stacks of one item across bags are summed, sorted by id
		assert.are.same({ { id = 2835, count = 12 }, { id = 2841, count = 3 } }, snap.bags.items)
		assert.are.equal(8, snap.equipped.slots[1].slot)
		assert.are.equal(3484, snap.equipped.slots[1].id)
		assert.are.equal(1, #snap.quests.log, "headers and hidden quests are left out")
		assert.are.equal(93089, snap.quests.log[1].id)
		assert.are.same({ 4, 6 }, snap.quests.completed)
		assert.are.equal("Blacksmithing", snap.professions.list[1].name)
		assert.is_nil(snap.hidden)
		assert.is_true(w.ns.Schema.validate("snapshot", snap))
	end)

	it("encodes to an AO1.snap text that decodes to the same snapshot", function()
		local text = assert(w.ns.Snapshot.encode({}))
		assert.is_truthy(text:find("^AO1%.snap%."))
		assert.are.equal("Testchar", decodeSnap(w, text).character.name)
	end)

	it("a secret value is left out and named in hidden, never compared or concatenated", function()
		w.state.name = w:secret("Secretname")
		w.state.money = w:secret(99)
		w.state.level = w:secret(60)
		local snap = assert(w.ns.Snapshot.build({}))
		assert.is_nil(snap.character.name)
		assert.is_nil(snap.character.level)
		assert.is_nil(snap.money.copper)
		assert.are.same({ "character.level", "character.name", "money.copper" }, snap.hidden)
		assert.is_true(w.ns.Schema.validate("snapshot", snap))
		assert.is_not_nil(w.ns.Snapshot.encode({}))
	end)

	it("a secret inside a bag slot hides the bags and nothing else is lost", function()
		w.state.bags[0][1] = w:secret({ itemID = 2835, stackCount = 1 })
		local snap = assert(w.ns.Snapshot.build({}))
		assert.is_true(S.contains(snap.hidden or {}, "bags"), "hidden: " .. table.concat(snap.hidden or {}, ","))
		assert.are.equal("Testchar", snap.character.name)
	end)

	it("nil values do not raise", function()
		w.state.level = nil
		w.state.zoneText = nil
		w.state.mapName = nil
		w.state.professions = {}
		w.state.quests = {}
		w.state.equipped = {}
		w.state.bags = {}
		local snap = assert(w.ns.Snapshot.build({}))
		assert.is_nil(snap.character.level)
		assert.are.same({}, snap.bags.items)
		assert.are.same({}, snap.professions.list)
		assert.is_true(w.ns.Schema.validate("snapshot", snap))
	end)

	it("a missing API on this client is hidden, not an error", function()
		w.env.GetProfessions = nil
		w.env.GetRealZoneText = nil
		local snap = assert(w.ns.Snapshot.build({}))
		assert.are.equal("Testchar", snap.character.name)
		assert.is_true(w.ns.Schema.validate("snapshot", snap))
	end)

	it("an erroring API is caught and the rest of the snapshot survives", function()
		w.env.GetMoney = function() error("boom") end
		local snap = assert(w.ns.Snapshot.build({}))
		assert.are.equal("Testchar", snap.character.name)
		assert.is_nil(snap.money.copper)
		assert.is_true(S.contains(snap.hidden, "money.copper"))
	end)

	it("save() writes the encoded snapshot under the character key and counts the sequence", function()
		local text, snap, key = w.ns.Snapshot.save()
		assert.are.equal(S.KEY, key)
		assert.are.equal(1, snap.seq)
		assert.are.equal(text, S.db(w).snapshots[S.KEY])
		assert.are.equal(1, S.db(w).chars[S.KEY].seq)
		-- the sequence counts saves of new content (9.7): the same content again keeps 1
		local _, same = w.ns.Snapshot.save()
		assert.are.equal(1, same.seq)
		w.state.money = w.state.money + 1
		local _, snap2 = w.ns.Snapshot.save()
		assert.are.equal(2, snap2.seq)
	end)

	it("save() fails with an error when the name is secret", function()
		w.state.name = w:secret("x")
		local text, err = w.ns.Snapshot.save()
		assert.is_nil(text)
		assert.are.equal("key", err.code)
		assert.is_nil(S.db(w).snapshots[S.KEY])
	end)

	describe("on Forever, which has no realm and gives a surname", function()
		-- client 1.60.1.71037: GetRealmName() == "", GetNormalizedRealmName() == "", UnitName("player") == "Giga", "Mogged"
		before_each(function()
			w.state.realm = ""
			w.state.name, w.state.surname = "Giga", "Mogged"
		end)

		it("keys the character as Forever-<Name> <Surname> and saves the snapshot", function()
			assert.are.equal("Forever-Giga Mogged", w.ns.Snapshot.key())
			local text, snap, key = w.ns.Snapshot.save()
			assert.is_not_nil(text)
			assert.are.equal("Forever-Giga Mogged", key)
			assert.are.equal("Giga Mogged", snap.character.name)
			assert.are.equal("Forever", snap.character.realm)
			assert.is_nil(snap.hidden)
			assert.are.equal(text, S.db(w).snapshots[key])
			assert.is_true(w.ns.Schema.validate("snapshot", snap))
		end)

		it("keys the price book as Forever-<Faction>", function()
			local key, realm, faction = w.ns.PriceSources.key()
			assert.are.equal("Forever-" .. faction, key)
			assert.are.equal("Forever", realm)
		end)

		it("two characters with one first name and different surnames get different keys", function()
			local first = w.ns.Snapshot.key()
			w.state.surname = "Mcgoonith"
			assert.are_not.equal(first, w.ns.Snapshot.key())
		end)

		it("a second UnitName value with a dash is taken as a realm, not a surname", function()
			w.state.surname = "Other-Realm"
			assert.are.equal("Forever-Giga", w.ns.Snapshot.key())
		end)
	end)

	it("a named realm is used as before, and a secret realm still gives no key", function()
		assert.are.equal("Synthetic-Testchar", w.ns.Snapshot.key())
		assert.are.equal("Synthetic", (select(2, w.ns.PriceSources.key())))
		w.state.realm = w:secret("Synthetic")
		assert.is_nil(w.ns.Snapshot.key())
		assert.is_nil(w.ns.PriceSources.key())
	end)

	it("copyText() goes compact above 65535 characters and says what it omitted", function()
		local many = {}
		for i = 1, 20000 do
			many[i] = 100000 + i
		end
		w.state.completed = many
		local full = assert(w.ns.Snapshot.encode({}))
		assert.is_true(#full > 65535, "the full snapshot is " .. #full)
		local text = assert(w.ns.Snapshot.copyText())
		assert.is_true(#text <= 65535)
		local snap = decodeSnap(w, text)
		assert.are.same({ "quests.completed" }, snap.omitted)
		-- the saved snapshot stays complete
		assert.is_true(#S.db(w).snapshots[S.KEY] > 65535)
	end)

	describe("known class spells", function()
		-- The baked rows (7.1) are positional: { level, id, cost, name, req? }, with optional named extras later. The
		-- rows are built here so the spec holds whichever form the shared data-mini fixture uses.
		local function withClassSpells(rows)
			local data = assert(w.ns.DataLoader.load())
			data.classSpells = data.classSpells or {}
			data.classSpells.WARRIOR = rows
		end

		it("reads the spell id of positional rows", function()
			withClassSpells({
				{ 1, 6673, 10, "Battle Shout" },
				{ 4, 100, 100, "Charge" },
				{ 4, 772, 100, "Rend" },
				{ 12, 5242, 900, "Battle Shout", { 6673 }, fac = 1, race = 2 },
			})
			w.state.knownSpells[5242] = true
			local snap = assert(w.ns.Snapshot.build({}))
			assert.are.same({ 100, 5242, 6673 }, snap.spells.known)
			assert.is_true(w.ns.Schema.validate("snapshot", snap))
		end)

		it("reads the spell id of named rows", function()
			withClassSpells({
				{ level = 1, id = 6673, cost = 10, name = "Battle Shout" },
				{ level = 4, id = 772, cost = 100, name = "Rend" },
			})
			local snap = assert(w.ns.Snapshot.build({}))
			assert.are.same({ 6673 }, snap.spells.known)
		end)
	end)

	it("stored recipes and trainer lists from the characters table are included", function()
		S.db(w).chars[S.KEY] = S.db(w).chars[S.KEY] or {}
		w.ns.Capture.readProfession()
		w.ns.Capture.readTrainer()
		local snap = assert(w.ns.Snapshot.build({}))
		assert.is_not_nil(snap.recipes)
		assert.is_true(w.ns.Schema.validate("snapshot", snap))
	end)
end)
