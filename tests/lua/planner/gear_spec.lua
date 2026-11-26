local helper = require("tests.lua.helper")

-- Contract 11.4 on data-mini and the synthetic snapshot (level 24 warrior; equipped: chest 3471, waist 2851,
-- legs 2852, feet 3484; mainhand empty).
describe("GearWeights", function()
	local GW
	before_each(function()
		GW = helper.loadAddon().GearWeights
	end)

	it("gives a class's default role when none is named", function()
		local w = GW.get("WARRIOR")
		assert.is_truthy(w)
		assert.are.same(GW.get("WARRIOR", GW.byClass.WARRIOR.default), w)
		assert.is_truthy(GW.get("WARRIOR", "tank"))
		assert.are_not.same(GW.get("WARRIOR", "tank").stats, w.stats)
	end)

	it("knows the nine classes and refuses unknown classes and roles a class does not play", function()
		for _, class in ipairs({ "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK",
			"DRUID" }) do
			local w = GW.get(class)
			assert.is_truthy(w, class)
			assert.is_table(w.stats)
			assert.is_number(w.armor)
			assert.is_number(w.dps)
			assert.is_true(#w.armorSub > 0)
			assert.is_true(#w.weaponSub > 0)
		end
		assert.is_nil(GW.get("DEATHKNIGHT"))
		assert.is_nil(GW.get("PRIEST", "tank"))
		assert.is_nil(GW.get(nil))
	end)

	it("keeps cloth for casters and plate or mail for warriors", function()
		local function has(list, v)
			for _, x in ipairs(list) do
				if x == v then
					return true
				end
			end
			return false
		end
		assert.is_true(has(GW.get("MAGE").armorSub, 1))
		assert.is_false(has(GW.get("MAGE").armorSub, 4))
		assert.is_true(has(GW.get("WARRIOR").armorSub, 4))
		assert.is_true(has(GW.get("WARRIOR").armorSub, 6)) -- shields
	end)

	it("returns fresh tables per call site (callers cannot corrupt another role)", function()
		local melee, tank = GW.get("WARRIOR", "melee"), GW.get("WARRIOR", "tank")
		assert.are_not.equal(melee.stats, tank.stats)
	end)
end)

describe("Gear", function()
	local ns, data, snap, prices
	before_each(function()
		ns = helper.loadAddon()
		data = helper.dataMini()
		snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
		prices = helper.readJson(ns, "tests/fixtures/price-book-synthetic.json")
	end)

	local function run(args, overrides)
		local ctx = helper.ctx(ns, overrides or { data = data, snapshot = snap })
		return ns.Gear.upgrades(ctx, args or {})
	end

	local function names(card)
		local out = {}
		local rows = card.sections[1].table and card.sections[1].table.rows or {}
		for _, row in ipairs(rows) do
			out[#out + 1] = row[#row - 3]
		end
		return out
	end

	describe("score", function()
		it("sums weight times value over stats, plus armor and dps", function()
			local rec = { stats = { { 4, 3 }, { 7, 2 }, { 99, 50 } }, armor = 100, dps = 10 }
			local w = { stats = { [4] = 2, [7] = 0.5 }, armor = 0.01, dps = 1 }
			assert.are.near(6 + 1 + 1 + 10, ns.Gear.score(rec, w), 1e-9)
		end)
		it("is 0 for an item with nothing the weights count", function()
			assert.are.equal(0, ns.Gear.score({ stats = {} }, ns.GearWeights.get("WARRIOR")))
			assert.are.equal(0, ns.Gear.score(nil, ns.GearWeights.get("WARRIOR")))
		end)
	end)

	describe("upgrades", function()
		it("returns a valid gear card with coverage, sources and the approximate-weights warning", function()
			local card, d = run()
			assert.is_true(ns.Cards.validate(card))
			assert.are.equal("gear", card.kind)
			assert.are.equal("Warrior, melee, level 24", card.subtitle)
			local cov = card.sections[#card.sections]
			assert.are.equal("Coverage", cov.heading)
			assert.is_truthy(cov.lines[1]:find("Not covered: raid drops (pre-raid only), world drops", 1, true))
			assert.is_truthy(cov.lines[1]:find("Stats are derived from client tables and approximate.", 1, true))
			local joined = table.concat(card.warnings, " ")
			assert.is_truthy(joined:find("approximate", 1, true))
			assert.are.equal("Warrior", d.class:sub(1, 1) .. d.class:sub(2):lower())
			assert.are.equal("melee", d.role)
		end)

		it("ranks by weighted delta and skips ineligible items", function()
			local card, d = run()
			local got = names(card)
			assert.are.same({ "Bronze Warhammer", "Cruel Barb", "Cape of the Brotherhood", "Patterned Bronze Bracers",
				"Rough Bronze Leggings" }, got)
			for i = 2, #d.upgrades do
				assert.is_true(d.upgrades[i - 1].delta >= d.upgrades[i].delta)
			end
			for _, n in ipairs(got) do
				assert.are_not.equal("Green Iron Bracers", n) -- level 28 > 24
				assert.are_not.equal("Green Iron Boots", n) -- equipped
				assert.are_not.equal("Finely Woven Cloak", n) -- no source in the data
			end
		end)

		it("measures against the best equipped item of the slot (empty = 0)", function()
			local _, d = run({ slot = "legs" })
			-- legs 2852 (Copper Chain Pants) is worn: Rough Bronze Leggings beats it by 3.16 - 1.58
			assert.are.equal(1, #d.upgrades)
			assert.are.equal(2865, d.upgrades[1].id)
			local w = ns.GearWeights.get("WARRIOR")
			local worn = ns.Gear.score(data.gear[2852], w)
			assert.are.near(ns.Gear.score(data.gear[2865], w) - worn, d.upgrades[1].delta, 1e-9)
		end)

		it("takes the top 3 of one slot when a slot is given", function()
			local card, d = run({ slot = "mainhand" })
			assert.are.equal("Gear upgrades: mainhand", card.title)
			assert.are.equal(3, #d.upgrades)
			for _, u in ipairs(d.upgrades) do
				assert.are.equal("mainhand", u.slot)
			end
			assert.are.same({ "Item", "Lvl", "Delta", "Where" }, card.sections[1].table.columns)
		end)

		it("takes the top 10 overall, at most 2 per slot", function()
			-- many cloaks and bracers, each an upgrade over an empty slot
			for i = 1, 8 do
				data.gear[800000 + i] = { n = "Test Cloak " .. i, slot = 16, lvl = 1, ilvl = 5, q = 2, cls = 4, sub = 1,
					stats = { { 3, i } } }
				data.sources[800000 + i] = { { t = "quest", q = 92463 } }
				data.gear[810000 + i] = { n = "Test Bracers " .. i, slot = 9, lvl = 1, ilvl = 5, q = 2, cls = 4, sub = 3,
					stats = { { 4, i } } }
				data.sources[810000 + i] = { { t = "quest", q = 92463 } }
			end
			local _, d = run()
			assert.is_true(#d.upgrades <= 10)
			local per = {}
			for _, u in ipairs(d.upgrades) do
				per[u.slot] = (per[u.slot] or 0) + 1
				assert.is_true(per[u.slot] <= 2, u.slot)
			end
		end)

		it("only offers armor the class wears, weapons it wields and items for its class bit", function()
			-- a mail chest for paladins only: out for the warrior, in when the class bit is the warrior's
			data.gear[263410].stats = { { 4, 30 } }
			data.gear[263410].classes = 2
			local _, d = run({ slot = "chest" })
			assert.are.equal(0, #d.upgrades)
			data.gear[263410].classes = 1
			_, d = run({ slot = "chest" })
			assert.are.equal(263410, d.upgrades[1].id)
			-- cloth is not for warriors: a cloth robe is never offered, even a strong one
			data.gear[800100] = { n = "Strong Robe", slot = 20, lvl = 1, ilvl = 5, q = 2, cls = 4, sub = 1,
				stats = { { 4, 90 } } }
			data.sources[800100] = { { t = "quest", q = 92463 } }
			_, d = run({ slot = "chest" })
			for _, u in ipairs(d.upgrades) do
				assert.are_not.equal(800100, u.id)
			end
			-- a cloak (InventoryType 16) of any armor subclass, and sub 0 items, are open to everyone
			data.gear[800101] = { n = "Odd Ring", slot = 11, lvl = 1, ilvl = 5, q = 2, cls = 4, sub = 0,
				stats = { { 4, 5 } } }
			data.sources[800101] = { { t = "quest", q = 92463 } }
			_, d = run({ slot = "finger" })
			assert.are.equal(800101, d.upgrades[1].id)
		end)

		it("requires a source and a level at or below the character's", function()
			data.gear[800200] = { n = "Sourceless Blade", slot = 13, lvl = 1, ilvl = 5, q = 2, cls = 2, sub = 7,
				stats = { { 4, 99 } }, dps = 50 }
			local _, d = run({ slot = "mainhand" })
			for _, u in ipairs(d.upgrades) do
				assert.are_not.equal(800200, u.id)
			end
			data.sources[800200] = { { t = "quest", q = 92463 } }
			data.gear[800201] = { n = "Future Blade", slot = 13, lvl = 25, ilvl = 5, q = 2, cls = 2, sub = 7,
				stats = { { 4, 99 } }, dps = 50 }
			data.sources[800201] = { { t = "quest", q = 92463 } }
			_, d = run({ slot = "mainhand" })
			assert.are.equal(800200, d.upgrades[1].id)
			for _, u in ipairs(d.upgrades) do
				assert.are_not.equal(800201, u.id)
			end
		end)

		it("estimates the level of an item whose RequiredLevel is 0 from its item level", function()
			data.gear[800300] = { n = "Odd Helm", slot = 1, lvl = 0, ilvl = 65, q = 3, cls = 4, sub = 3, stats = { { 4, 20 } } }
			data.sources[800300] = { { t = "quest", q = 92463 } }
			local _, d = run({ slot = "head" })
			assert.are.equal(0, #d.upgrades) -- needs about level 60
			snap.character.level = 60
			local card, d2 = run({ slot = "head" })
			assert.are.equal(800300, d2.upgrades[1].id)
			assert.are.equal(60, d2.upgrades[1].level)
			assert.are.equal("~60", card.sections[1].table.rows[1][2])
			assert.are.equal(1, ns.Gear.requiredLevel({ lvl = 1, ilvl = 5 }))
			assert.are.equal(0, ns.Gear.requiredLevel({ lvl = 0, ilvl = 5 }))
		end)

		describe("reachability", function()
			local function blade(id, sources)
				data.gear[id] = { n = "Reach Blade " .. id, slot = 13, lvl = 1, ilvl = 5, q = 3, cls = 2, sub = 7,
					stats = { { 4, 90 } }, dps = 40 }
				data.sources[id] = sources
			end

			local function offered(id, overrides)
				local _, d = run({ slot = "mainhand" }, overrides)
				for _, u in ipairs(d.upgrades) do
					if u.id == id then
						return true
					end
				end
				return false
			end

			it("estimates the level of a scaled item that is stored as level 1", function()
				data.gear[800400] = { n = "Scaled Maul", slot = 13, lvl = 1, ilvl = 45, q = 4, cls = 2, sub = 7,
					stats = { { 4, 90 } }, dps = 40 }
				data.sources[800400] = { { t = "quest", q = 92463 } }
				assert.is_false(offered(800400)) -- about level 40 against a level 24 character
				local lvl, est = ns.Gear.requiredLevel({ lvl = 1, ilvl = 45 })
				assert.are.equal(40, lvl)
				assert.is_true(est)
				local lvl2, est2 = ns.Gear.requiredLevel({ lvl = 1, ilvl = 5 })
				assert.are.equal(1, lvl2)
				assert.is_false(est2)
				snap.character.level = 40
				assert.is_true(offered(800400))
			end)

			it("leaves out an item only a quest for the other side rewards", function()
				blade(800401, { { t = "quest", q = 940002 } }) -- Horde only
				assert.is_false(offered(800401))
				snap.character.faction = "Horde"
				assert.is_true(offered(800401))
			end)

			it("leaves out an item whose quest needs a higher minimum level", function()
				blade(800402, { { t = "quest", q = 940003 } }) -- minimum level 30
				assert.is_false(offered(800402))
				snap.character.level = 30
				assert.is_true(offered(800402))
			end)

			it("leaves out an item whose quest is another class's class quest", function()
				blade(800403, { { t = "quest", q = 940005 } }) -- Paladin quest
				assert.is_false(offered(800403))
				snap.character.class = "PALADIN"
				snap.character.classId = 2
				assert.is_true(offered(800403, nil))
			end)

			it("offers an item with one reachable source and shows only the reachable ones", function()
				blade(800404, { { t = "quest", q = 940002 }, { t = "quest", q = 92463 } })
				local card = run({ slot = "mainhand" })
				local where
				for _, row in ipairs(card.sections[1].table.rows) do
					if row[1] == "Reach Blade 800404" then
						where = row[4]
					end
				end
				assert.is_truthy(where)
				assert.is_truthy(where:find("The Cirrusfly Queen", 1, true))
				assert.is_nil(where:find("Stormwind Errand", 1, true))
			end)
		end)

		describe("two-slot groups", function()
			local function ring(id, strength)
				data.gear[id] = { n = "Test Ring " .. id, slot = 11, lvl = 1, ilvl = 5, q = 2, cls = 4, sub = 0,
					stats = { { 4, strength } } }
				data.sources[id] = { { t = "quest", q = 92463 } }
				return ns.Gear.score(data.gear[id], ns.GearWeights.get("WARRIOR"))
			end

			local function worn(id, slot)
				snap.equipped.slots[#snap.equipped.slots + 1] = { id = id, slot = slot }
			end

			local function deltas()
				local _, d = run({ slot = "finger" })
				local out = {}
				for _, u in ipairs(d.upgrades) do
					out[u.id] = u.delta
				end
				return out
			end

			it("lists a weaker ring when the second ring slot is empty, with its own score as delta", function()
				local strong = ring(800501, 10)
				local weak = ring(800502, 8)
				worn(800501, 11)
				local got = deltas()
				assert.are.near(weak, got[800502], 1e-9)
				assert.is_nil(got[800501]) -- worn
				assert.is_true(strong > weak)
			end)

			it("measures against the weaker of two worn rings", function()
				local a = ring(800511, 10)
				local b = ring(800512, 2)
				local c = ring(800513, 5)
				worn(800511, 11)
				worn(800512, 12)
				local got = deltas()
				assert.are.near(c - b, got[800513], 1e-9)
				assert.is_true(a > c and c > b)
			end)

			it("treats two empty ring slots as score 0", function()
				local weak = ring(800521, 3)
				assert.are.near(weak, deltas()[800521], 1e-9)
			end)
		end)

		it("describes sources: crafts, drops with a rate and the dungeon, quests, vendors", function()
			local card = run({ slot = "mainhand" })
			local where = {}
			for _, row in ipairs(card.sections[1].table.rows) do
				where[row[1]] = row[4]
			end
			assert.are.equal("Craft Blacksmithing: Bronze Warhammer, yellow 155", where["Bronze Warhammer"])
			assert.are.equal("Drop Edwin VanCleef, 20% (Deadmines)", where["Cruel Barb"])
			assert.is_truthy(where["Bronze Axe"]:find("Craft Blacksmithing", 1, true))
		end)

		it("shows an auction price with its age when the book has one", function()
			local book = { v = 1, at = helper.NOW, items = {
				{ id = 5191, source = "scan", unit = 123456, at = helper.NOW - 7200, qty = 2 },
			} }
			local card = run({ slot = "mainhand" }, { data = data, snapshot = snap, prices = book })
			local cruel
			for _, row in ipairs(card.sections[1].table.rows) do
				if row[1] == "Cruel Barb" then
					cruel = row[4]
				end
			end
			assert.is_truthy(cruel:find("Scan 12g 34s 56c (2h)", 1, true))
		end)

		it("names a TSM average for what it is: TSM recent, TSM market value (11.1)", function()
			local function priceOf(entry)
				entry.id, entry.source, entry.at = 5191, "tsm", helper.NOW - 60
				local book = { v = 1, at = helper.NOW, items = { entry } }
				local card = run({ slot = "mainhand" }, { data = data, snapshot = snap, prices = book })
				for _, row in ipairs(card.sections[1].table.rows) do
					if row[1] == "Cruel Barb" then
						return row[4]:match("; ([^;]+)$")
					end
				end
			end
			assert.are.equal("TSM recent 12s 34c (TSM's last update)", priceOf({ unit = 1234, basis = "recent" }))
			assert.are.equal("TSM market value 12s 34c (TSM's last update)", priceOf({ unit = 1234, basis = "market" }))
		end)

		it("uses the role argument and falls back with a warning for a role the class does not play", function()
			local card, d = run({ role = "tank" })
			assert.are.equal("tank", d.role)
			assert.are.equal("Warrior, tank, level 24", card.subtitle)
			local card2, d2 = run({ role = "healer" })
			assert.are.equal("melee", d2.role)
			assert.is_truthy(table.concat(card2.warnings, " "):find("The role healer is not one a Warrior plays", 1, true))
		end)

		it("warns about an equipped item missing from the gear data and scores it 0", function()
			snap.equipped.slots[#snap.equipped.slots + 1] = { id = 424242, slot = 9 }
			local card = run({ slot = "wrist" })
			assert.is_truthy(table.concat(card.warnings, " "):find("not in the gear data", 1, true))
			assert.is_true(ns.Cards.validate(card))
		end)

		it("says so on the card when there is no upgrade", function()
			data.gear = {}
			data.gear[2852] = { n = "Copper Chain Pants", slot = 7, lvl = 4, ilvl = 10, q = 2, cls = 4, sub = 3,
				stats = { { 7, 1 } }, armor = 64 }
			local card, d = run()
			assert.are.equal(0, #d.upgrades)
			assert.is_truthy(card.sections[1].lines[1]:find("No upgrade found", 1, true))
			assert.is_nil(card.refs)
			assert.is_true(ns.Cards.validate(card))
		end)

		it("answers with a missing card without a snapshot, without gear data, and for an unknown class", function()
			local card = run({}, { data = data })
			assert.are.equal("missing", card.kind)
			assert.is_truthy(card.sections[1].lines[1]:find("snapshot", 1, true))
			local card2 = run({}, { data = {}, snapshot = snap })
			assert.are.equal("missing", card2.kind)
			snap.character.class = "DEATHKNIGHT"
			local card3 = run()
			assert.are.equal("missing", card3.kind)
			assert.are.equal("No gear weights for DEATHKNIGHT", card3.title)
			for _, c in ipairs({ card, card2, card3 }) do
				assert.is_true(ns.Cards.validate(c))
			end
		end)

		it("uses the synthetic price book without error", function()
			local card = run({}, { data = data, snapshot = snap, prices = prices })
			assert.is_true(ns.Cards.validate(card))
		end)
	end)
end)

describe("Gear on the real data #integration", function()
	it("recommends nothing a level 24 Alliance warrior cannot get", function()
		local ns = helper.loadAddon()
		local real = helper.loadData(helper.root .. "/AzerothOracle_Data")
		local snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
		local card, d = ns.Gear.upgrades(helper.ctx(ns, { data = real, snapshot = snap }), {})
		assert.is_true(ns.Cards.validate(card))
		assert.is_true(#d.upgrades > 0)
		local out = {}
		for _, u in ipairs(d.upgrades) do
			out[u.id] = true
		end
		-- Nature's Cull (Horde quest, level 54), Sulfuras (scaled, stored as level 1), Elementalist's Guard (Shaman
		-- class quest), Clink Shield (Horde quest)
		for _, id in ipairs({ 281588, 289295, 280696, 15466 }) do
			assert.is_nil(out[id], "item " .. id)
		end
	end)
end)

describe("Gear.upgrades refs (5.1)", function()
	it("names each upgrade row's item with its id and quality, once, in row order", function()
		local ns = helper.loadAddon()
		local ctx = helper.ctx(ns, { data = helper.dataMini(),
			snapshot = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json") })
		local card = ns.Gear.upgrades(ctx, {})
		local refs = helper.checkRefs(ns, card)
		assert.are.same({
			{ type = "item", id = 7956, name = "Bronze Warhammer", quality = 2 },
			{ type = "item", id = 5191, name = "Cruel Barb", quality = 3 },
			{ type = "item", id = 5193, name = "Cape of the Brotherhood", quality = 3 },
			{ type = "item", id = 2868, name = "Patterned Bronze Bracers", quality = 2 },
			{ type = "item", id = 2865, name = "Rough Bronze Leggings", quality = 2 },
		}, refs)
	end)
end)
