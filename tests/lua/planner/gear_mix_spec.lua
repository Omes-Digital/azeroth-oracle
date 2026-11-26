local helper = require("tests.lua.helper")

-- Contract 11.4, the ctx.gear hooks: a judge (Pawn in the game) scores the rows and a picks function (GearQuest in
-- the game) adds rows. Both are plain functions here; the adapters that call the real addons have their own specs
-- (tests/lua/game/gear_adapters_spec.lua). data-mini and the synthetic snapshot: a level 24 warrior wearing chest
-- 3471, waist 2851, legs 2852 and feet 3484.

local BRIEF = "Stat weights are approximate (not measured for Forever)."

describe("Gear with ctx.gear", function()
	local ns, data, snap

	before_each(function()
		ns = helper.loadAddon()
		data = helper.dataMini()
		snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
	end)

	local function run(args, gear)
		local ctx = helper.ctx(ns, { data = data, snapshot = snap, gear = gear })
		return ns.Gear.upgrades(ctx, args or {})
	end

	local function valid(card)
		local ok, errors = ns.Cards.validate(card)
		local msg = {}
		for _, e in ipairs(errors or {}) do
			msg[#msg + 1] = e.path .. " " .. e.message
		end
		assert(ok, table.concat(msg, "; "))
	end

	-- The main table as a list of { column = cell } rows.
	local function rows(card, index)
		local t = card.sections[index or 1].table
		local out = {}
		for _, row in ipairs(t and t.rows or {}) do
			local r = {}
			for i, column in ipairs(t.columns) do
				r[column] = row[i]
			end
			out[#out + 1] = r
		end
		return out
	end

	local function column(card, name, index)
		local out = {}
		for _, r in ipairs(rows(card, index)) do
			out[#out + 1] = r[name]
		end
		return out
	end

	local function section(card, heading)
		for _, s in ipairs(card.sections) do
			if s.heading == heading then
				return s
			end
		end
		return nil
	end

	local function sourceNames(card)
		local out = {}
		for _, s in ipairs(card.sources) do
			out[#out + 1] = s.name
		end
		return out
	end

	local function has(list, value)
		for _, v in ipairs(list) do
			if v == value then
				return true
			end
		end
		return false
	end

	-- A judge that answers from `verdicts[id]` (a table, or false for "Pawn has not seen it") and records every id
	-- with the slot group it was asked for.
	local function judge(verdicts, default, scale)
		local asked = {}
		local j = { name = "Pawn", scale = scale == nil and "Fury" or scale or nil, asked = asked, groups = {},
			askedGroups = {}, verdicts = verdicts }
		j.fn = function(id, group)
			asked[#asked + 1] = id
			j.askedGroups[#asked] = group
			j.groups[id] = group
			local v = verdicts[id]
			if v == nil then
				v = default
			end
			return v or nil
		end
		return j
	end

	local function item(id, slot, strength, name)
		data.gear[id] = { n = name or ("Test Item " .. id), slot = slot, lvl = 1, ilvl = 5, q = 2, cls = 4, sub = 0,
			stats = { { 4, strength } } }
		data.sources[id] = { { t = "quest", q = 92463 } }
	end

	describe("without hooks", function()
		local LEGS = {
			v = 1, kind = "gear", title = "Gear upgrades: legs", subtitle = "Warrior, melee, level 24", at = helper.NOW,
			sections = {
				{ heading = "Best upgrades",
					lines = { "Delta is the gain in weighted stat points over what you wear in that slot." },
					table = { columns = { "Item", "Lvl", "Delta", "Where" },
						rows = { { "Rough Bronze Leggings", "16", "+1.6",
							"Craft Blacksmithing: Rough Bronze Leggings, yellow 120" } },
						items = { 2865 } } }, -- the item of each row (5.1)
				{ heading = "Coverage", lines = { "Covers quest rewards, dungeon and NPC drops, vendors and crafted items "
					.. "from ForeverDB and client tables, and auction prices you have scanned. Not covered: raid drops "
					.. "(pre-raid only), world drops, rewards of most Forever-only quests, random-suffix items. Stats are "
					.. "derived from client tables and approximate." } },
			},
			actions = {},
			sources = {
				{ name = "Client tables (wago.tools)", build = "1.60.1.70959" },
				{ name = "ForeverDB (GPLv3)", note = "Quest, drop and vendor sources" },
				{ name = "Character snapshot", note = "Equipped items and level", age = 0 },
			},
			warnings = { BRIEF },
			refs = { { type = "item", id = 2865, name = "Rough Bronze Leggings", quality = 2 } },
		}
		local LEGS_DATA = { class = "WARRIOR", role = "melee", level = 24, slot = "legs", upgrades = {
			{ id = 2865, name = "Rough Bronze Leggings", slot = "legs", level = 16 },
		} }

		it("gives the card and the data of before, field for field", function()
			local card, d = run({ slot = "legs" })
			assert.are.same(LEGS, card)
			local u = d.upgrades[1]
			assert.is_number(u.delta)
			assert.is_number(u.score)
			u.delta, u.score = nil, nil
			assert.are.same(LEGS_DATA, d)
		end)

		it("treats a ctx.gear without usable hooks as absent", function()
			local want = { helper.canon(ns, (run())) }
			want[2] = helper.canon(ns, (select(2, run())))
			for _, gear in ipairs({ {}, "pawn", 7, true, { judge = 5, picks = "x" }, { judge = {}, picks = {} },
				{ judge = { name = "Pawn", fn = "PawnGetItemData" }, picks = { name = "GearQuest", fn = {} } } }) do
				local card, d = run({}, gear)
				assert.are.equal(want[1], helper.canon(ns, card))
				assert.are.equal(want[2], helper.canon(ns, d))
			end
		end)
	end)

	describe("a judge", function()
		it("ranks the rows by its percentage, writes the gain as a percentage and drops what it calls no upgrade",
			function()
				local j = judge({
					[2865] = { upgrade = true, percent = 40 },
					[5193] = { upgrade = true, percent = 12.5 },
					[7956] = { upgrade = true, percent = 3 },
				}, { upgrade = false })
				local card, d = run({}, { judge = j })
				valid(card)
				assert.are.same({ "Slot", "Item", "Lvl", "Gain", "Where" }, card.sections[1].table.columns)
				assert.are.same({ "Rough Bronze Leggings", "Cape of the Brotherhood", "Bronze Warhammer" },
					column(card, "Item"))
				assert.are.same({ "+40%", "+13%", "+3%" }, column(card, "Gain")) -- whole numbers on the card
				assert.are.same({ "legs", "back", "mainhand" }, column(card, "Slot"))
				assert.are.same({ "16", "19", "20" }, column(card, "Lvl"))
				assert.are.equal("Craft Blacksmithing: Rough Bronze Leggings, yellow 120", rows(card)[1].Where)
				assert.are.equal("Warrior, melee, level 24, scored by Pawn", card.subtitle)
				assert.are.same({ "Gain is Pawn's upgrade percentage for Fury over what you wear." },
					card.sections[1].lines)
				assert.is_false(has(card.warnings, BRIEF)) -- no shown row uses the built-in weights
				assert.is_true(has(sourceNames(card), "Pawn"))
				assert.are.equal("Upgrade percentages, read in the game", card.sources[#card.sources].note)
				assert.are.same({ 2865, 5193, 7956 }, { d.upgrades[1].id, d.upgrades[2].id, d.upgrades[3].id })
				assert.are.equal(40, d.upgrades[1].percent)
				assert.are.equal(12.5, d.upgrades[2].percent) -- the data keeps the number as given
				assert.are.equal("oracle", d.upgrades[1].by)
				assert.is_number(d.upgrades[1].delta)
				assert.are.equal("Rough Bronze Leggings", d.upgrades[1].name)
				local refs = helper.checkRefs(ns, card)
				assert.are.same({ type = "item", id = 2865, name = "Rough Bronze Leggings", quality = 2 }, refs[1])
			end)

		it("leaves the scale out of the line when it has none", function()
			local card = run({}, { judge = judge({ [2865] = { upgrade = true, percent = 40 } }, { upgrade = false },
				false) })
			assert.are.same({ "Gain is Pawn's upgrade percentage over what you wear." }, card.sections[1].lines)
		end)

		it("falls back to the built-in delta, marked ~, for a row it has not seen, after every row it judged",
			function()
				local card, d = run({}, { judge = judge({ [2865] = { upgrade = true, percent = 5 } }, false) })
				valid(card)
				assert.are.same({ "Rough Bronze Leggings", "Bronze Warhammer", "Cruel Barb", "Cape of the Brotherhood",
					"Patterned Bronze Bracers" }, column(card, "Item"))
				assert.are.same({ "+5%", "~+53.3", "~+53.1", "~+6.5", "~+4.5" }, column(card, "Gain"))
				assert.are.same({
					"Gain is Pawn's upgrade percentage for Fury over what you wear.",
					"Rows with ~ are this addon's estimate: Pawn gave no verdict for those items.",
				}, card.sections[1].lines)
				assert.is_true(has(card.warnings, BRIEF))
				assert.is_nil(d.upgrades[2].percent)
				assert.are.equal(5, d.upgrades[1].percent)
			end)

		it("drops an unseen row whose built-in delta is not positive", function()
			item(800601, 7, 0, "Weak Legs") -- worse than the worn legs by the built-in weights
			local card = run({ slot = "legs" }, { judge = judge({}, false) })
			assert.are.same({ "Rough Bronze Leggings" }, column(card, "Item"))
			assert.are.same({ "~+1.6" }, column(card, "Gain"))
		end)

		it("can list an item the built-in weights would not: the built-in delta need not be positive", function()
			item(800601, 7, 0, "Weak Legs")
			local without = run({ slot = "legs" })
			assert.are.same({ "Rough Bronze Leggings" }, column(without, "Item"))
			local j = judge({ [800601] = { upgrade = true, percent = 9 } }, { upgrade = false })
			local card, d = run({ slot = "legs" }, { judge = j })
			assert.are.same({ "Item", "Lvl", "Gain", "Where" }, card.sections[1].table.columns)
			assert.are.same({ "Weak Legs" }, column(card, "Item"))
			assert.are.same({ "+9%" }, column(card, "Gain"))
			assert.is_true(d.upgrades[1].delta <= 0)
		end)

		it("is asked once per row, about the best 6 of a slot by built-in delta, and never about a trinket",
			function()
				for i = 1, 8 do
					item(800700 + i, 16, i, "Test Cloak " .. i)
				end
				item(800801, 12, 6, "Test Trinket")
				local j = judge({}, { upgrade = true, percent = 10 })
				local card = run({}, { judge = j })
				valid(card)
				local seen, cloaks = {}, {}
				for _, id in ipairs(j.asked) do
					assert.is_nil(seen[id], "asked twice about " .. id)
					seen[id] = true
					assert.are_not.equal(800801, id)
					if data.gear[id].slot == 16 then
						cloaks[#cloaks + 1] = id
					end
				end
				table.sort(cloaks)
				-- the six strongest cloaks by the built-in weights (the cape and five of the eight test cloaks, or six
				-- test cloaks: either way the two weakest test cloaks are never asked about)
				assert.are.equal(6, #cloaks)
				assert.is_nil(seen[800701])
				assert.is_nil(seen[800702])
				-- the trinket keeps its built-in estimate and comes after the judged rows
				local all = rows(card)
				assert.are.equal("Test Trinket", all[#all].Item)
				assert.are.equal("~+", all[#all].Gain:sub(1, 2))
				assert.are.same({
					"Gain is Pawn's upgrade percentage for Fury over what you wear.",
					"Pawn does not score trinkets: their rows, with ~, are this addon's estimate.",
				}, card.sections[1].lines)
				assert.is_true(has(card.warnings, BRIEF))
			end)

		it("only asks about the slot that was asked for", function()
			local j = judge({}, { upgrade = true, percent = 10 })
			run({ slot = "wrist" }, { judge = j })
			assert.are.same({ 2868 }, j.asked)
		end)

		it("is told the slot group of the row it is asked about", function()
			local j = judge({}, { upgrade = true, percent = 10 })
			run({}, { judge = j })
			assert.are.equal("legs", j.groups[2865])
			assert.are.equal("wrist", j.groups[2868])
			assert.are.equal("back", j.groups[5193])
			assert.are.equal("mainhand", j.groups[7956])
			for id, group in pairs(j.groups) do
				assert.is_true(has(ns.Gear.SLOT_GROUPS, group), id .. " " .. tostring(group))
			end
		end)

		it("keeps the limits; equal percentages order by the built-in delta, then by item id", function()
			for i = 1, 8 do
				item(800700 + i, 16, 30, "Test Cloak " .. i) -- eight cloaks with the same built-in delta
				item(800900 + i, 9, 20 + i, "Test Bracers " .. i) -- the higher the id, the larger the delta
			end
			local j = judge({}, { upgrade = true, percent = 10 })
			local _, d = run({}, { judge = j })
			assert.is_true(#d.upgrades <= 10)
			local per, bySlot = {}, {}
			for i, u in ipairs(d.upgrades) do
				per[u.slot] = (per[u.slot] or 0) + 1
				assert.is_true(per[u.slot] <= 2, u.slot)
				bySlot[u.slot] = bySlot[u.slot] or {}
				table.insert(bySlot[u.slot], u.id)
				local before = d.upgrades[i - 1]
				if before then -- every percentage is 10: the larger delta first, the lower id where deltas are equal
					assert.is_true(before.delta > u.delta or (before.delta == u.delta and before.id < u.id),
						before.id .. " before " .. u.id)
				end
			end
			assert.are.same({ 800908, 800907 }, bySlot.wrist) -- by delta, against the item id
			assert.are.same({ 800701, 800702 }, bySlot.back) -- equal deltas: by item id
			local _, one = run({ slot = "back" }, { judge = j })
			assert.are.equal(3, #one.upgrades)
		end)

		it("puts an upgrade whose size it does not state first, then a real 150% over 40%", function()
			local j = judge({
				[2865] = { upgrade = true, percent = 40 },
				[5193] = { upgrade = true, percent = 150 },
				[2868] = { upgrade = true }, -- as Pawn answers for a slot with nothing in it
			}, { upgrade = false })
			local card, d = run({}, { judge = j })
			valid(card)
			assert.are.same({ "Patterned Bronze Bracers", "Cape of the Brotherhood", "Rough Bronze Leggings" },
				column(card, "Item"))
			assert.are.same({ "large", "+150%", "+40%" }, column(card, "Gain"))
			assert.are.same({
				"Gain is Pawn's upgrade percentage for Fury over what you wear.",
				"large: Pawn gives no number, as for a slot with nothing in it.",
			}, card.sections[1].lines)
			assert.is_false(has(card.warnings, BRIEF))
			assert.is_nil(d.upgrades[1].percent)
			assert.are.equal(150, d.upgrades[2].percent)
			assert.is_nil(helper.cardText(card):find("stands for", 1, true))
		end)

		it("orders upgrades without a stated size by the built-in delta", function()
			local sized = { upgrade = true }
			local j = judge({ [2865] = sized, [2868] = sized, [5193] = sized, [5191] = sized, [7956] = sized },
				{ upgrade = false })
			local card = run({}, { judge = j })
			valid(card)
			assert.are.same({ "Bronze Warhammer", "Cruel Barb", "Cape of the Brotherhood", "Patterned Bronze Bracers",
				"Rough Bronze Leggings" }, column(card, "Item")) -- built-in deltas 53.3, 53.1, 6.5, 4.5, 1.6
			assert.are.same({ "large", "large", "large", "large", "large" }, column(card, "Gain"))
		end)

		it("takes a percentage above 0 and below 10000, and prints it as a whole number", function()
			local cases = { { 100, "+100%" }, { 150.4, "+150%" }, { 150.5, "+151%" }, { 9999, "+9999%" },
				{ 0.2, "+1%" }, { 0.5, "+1%" } }
			for _, case in ipairs(cases) do
				local card, d = run({ slot = "wrist" }, { judge = judge({ [2868] = { upgrade = true, percent = case[1] } }) })
				assert.are.same({ case[2] }, column(card, "Gain"), tostring(case[1]))
				assert.are.equal(case[1], d.upgrades[1].percent)
				assert.are.same({ "Gain is Pawn's upgrade percentage for Fury over what you wear." },
					card.sections[1].lines)
			end
		end)

		it("names no single scale when the judge works over several: the name carries their number", function()
			local j = judge({ [2865] = { upgrade = true, percent = 40 } }, { upgrade = false })
			j.scales = 3
			local card = run({}, { judge = j })
			valid(card)
			assert.are.equal("Warrior, melee, level 24, scored by Pawn (3 scales)", card.subtitle)
			assert.are.same({ "Gain is the largest upgrade percentage Pawn (3 scales) gives over what you wear." },
				card.sections[1].lines)
			assert.is_nil(helper.cardText(card):find("Fury", 1, true))
			assert.is_true(has(sourceNames(card), "Pawn"))
			for _, scales in ipairs({ 1, 0, -2, 2.5, "3", 0 / 0, math.huge, {}, true }) do -- one scale, or no usable count
				j.scales = scales
				card = run({}, { judge = j })
				valid(card)
				assert.are.equal("Warrior, melee, level 24, scored by Pawn", card.subtitle)
				assert.are.same({ "Gain is Pawn's upgrade percentage for Fury over what you wear." },
					card.sections[1].lines)
			end
		end)

		it("says so when it leaves no upgrade", function()
			local card, d = run({ slot = "legs" }, { judge = judge({}, { upgrade = false }) })
			valid(card)
			assert.are.equal(0, #d.upgrades)
			assert.is_nil(card.sections[1].table)
			assert.are.equal("No upgrade found for legs at level 24.", card.sections[1].lines[1])
			assert.is_nil(card.refs)
		end)

	end)

	-- A picks function that answers from `lists[group]` and records every call.
	local function picks(lists)
		local p = { name = "GearQuest", calls = {} }
		p.fn = function(group, max)
			p.calls[#p.calls + 1] = { group, max }
			return lists[group] or {}
		end
		return p
	end

	describe("picks", function()
		local LISTS
		before_each(function()
			LISTS = {
				mainhand = {
					{ id = 5191, where = "From a boss: Edwin VanCleef, The Deadmines" }, -- ours too
					{ id = 900001, where = "From a quest: The Defias Brotherhood, Westfall" }, -- in no table of ours
				},
				back = { { id = 1270, where = "Sold by: Some Tailor, Stormwind City" } }, -- gear without a source of ours
				legs = { { id = 2852, where = "From a quest: worn already" } },
				neck = { { id = 2841, where = "Found anywhere" } }, -- an item record only (Bronze Bar: the name is what counts)
			}
		end)

		it("are asked for 3 per slot group and join the list: both, new rows, and no row for a worn item",
			function()
				local p = picks(LISTS)
				local card, d = run({}, { picks = p })
				valid(card)
				assert.are.equal(#ns.Gear.SLOT_GROUPS, #p.calls)
				for i, group in ipairs(ns.Gear.SLOT_GROUPS) do
					assert.are.same({ group, 3 }, p.calls[i])
				end
				assert.are.same({ "Slot", "Item", "Lvl", "Delta", "Where", "Listed by" }, card.sections[1].table.columns)
				assert.are.same({ "Bronze Warhammer", "Cruel Barb", "Cape of the Brotherhood", "Patterned Bronze Bracers",
					"Rough Bronze Leggings", "Finely Woven Cloak" }, column(card, "Item"))
				assert.are.same({ "Oracle", "both", "Oracle", "Oracle", "Oracle", "GearQuest" }, column(card, "Listed by"))
				local all = rows(card)
				assert.are.equal("Drop Edwin VanCleef, 20% (Deadmines)", all[2].Where) -- a row of ours keeps our sources
				assert.are.same({ Slot = "back", Item = "Finely Woven Cloak", Lvl = "10", Delta = "+0.2",
					Where = "Sold by: Some Tailor, Stormwind City", ["Listed by"] = "GearQuest" }, all[6])
				assert.are.same({
					"Delta is the gain in weighted stat points over what you wear in that slot.",
					"GearQuest's top picks per slot are included.",
				}, card.sections[1].lines)
				assert.are.equal("Warrior, melee, level 24", card.subtitle)
				assert.is_true(has(card.warnings, BRIEF))

				local also = section(card, "GearQuest also lists")
				assert.are.same({ "This addon could not score these items." }, also.lines)
				assert.are.same({ "Slot", "Item", "Where" }, also.table.columns)
				assert.are.same({
					{ "neck", "Bronze Bar", "Found anywhere" },
					{ "mainhand", "item 900001", "From a quest: The Defias Brotherhood, Westfall" },
				}, also.table.rows)

				local coverage = card.sections[#card.sections]
				assert.are.equal("Coverage", coverage.heading)
				assert.are.equal("GearQuest's picks follow its own data and rules.", coverage.lines[2])
				assert.are.same({ name = "GearQuest Forever", note = "Top picks per slot, read in the game" },
					card.sources[#card.sources])
				assert.is_false(has(sourceNames(card), "Pawn"))

				assert.are.equal("both", d.upgrades[2].by)
				assert.are.equal("gearquest", d.upgrades[6].by)
				assert.are.equal(1270, d.upgrades[6].id)
				assert.is_nil(d.upgrades[6].percent)
				for _, u in ipairs(d.upgrades) do
					assert.are_not.equal(2852, u.id) -- worn
				end
				local _, seen = helper.checkRefs(ns, card)
				assert.are.same({ type = "item", id = 1270, name = "Finely Woven Cloak", quality = 2 },
					seen["item:Finely Woven Cloak"])
				assert.are.same({ type = "item", id = 900001, name = "item 900001" }, seen["item:item 900001"])
				assert.are.same({ type = "item", id = 2841, name = "Bronze Bar" }, seen["item:Bronze Bar"])
			end)

		it("are asked for one slot group when a slot is given", function()
			local p = picks(LISTS)
			local card = run({ slot = "back" }, { picks = p })
			assert.are.same({ { "back", 3 } }, p.calls)
			assert.are.same({ "Item", "Lvl", "Delta", "Where", "Listed by" }, card.sections[1].table.columns)
			assert.are.same({ "Cape of the Brotherhood", "Finely Woven Cloak" }, column(card, "Item"))
			assert.is_nil(section(card, "GearQuest also lists"))
		end)

		it("count only the first 3 of a slot group", function()
			for i = 1, 5 do
				item(801000 + i, 2, i, "Test Neck " .. i)
				data.sources[801000 + i] = nil -- no source of ours: only the picks can list it
			end
			local card = run({ slot = "neck" }, { picks = picks({ neck = {
				{ id = 801001 }, { id = 801002 }, { id = 801003 }, { id = 801004 }, { id = 801005 },
			} }) })
			assert.are.same({ "Test Neck 3", "Test Neck 2", "Test Neck 1" }, column(card, "Item"))
			assert.are.same({ "", "", "" }, column(card, "Where"))
		end)

		it("that the built-in weights call no upgrade are dropped when nothing else scores them", function()
			item(801101, 7, 0, "Weak Legs")
			local card = run({ slot = "legs" }, { picks = picks({ legs = { { id = 801101, where = "Found anywhere" } } }) })
			assert.are.same({ "Rough Bronze Leggings" }, column(card, "Item"))
			assert.is_nil(section(card, "GearQuest also lists"))
		end)

		it("measure a pick against what is worn in the slot it was listed for", function()
			-- a strong one-hand sword in the main hand, nothing in the off hand; the picks list Cruel Barb, one-hand
			-- too, for the off hand
			item(800001, 13, 200, "Huge Main Hand")
			data.gear[800001].cls, data.gear[800001].sub = 2, 7
			table.insert(snap.equipped.slots, { id = 800001, slot = 16 })
			local without = run({ slot = "offhand" })
			assert.are.same({}, column(without, "Item"))
			local j = judge({}, false)
			local card, d = run({ slot = "offhand" }, { judge = j,
				picks = picks({ offhand = { { id = 5191, where = "From a boss" } } }) })
			valid(card)
			assert.are.same({ "Cruel Barb" }, column(card, "Item"))
			assert.are.equal("offhand", d.upgrades[1].slot)
			assert.are.equal(d.upgrades[1].score, d.upgrades[1].delta) -- the off hand is empty: the whole score
			assert.are.equal("offhand", j.groups[5191])
			-- asked for the main hand it is weaker than what is worn there
			card = run({ slot = "mainhand" }, { picks = picks({ mainhand = { { id = 5191, where = "From a boss" } } }) })
			assert.are.same({}, column(card, "Item"))
		end)

		it("put a pick that cannot go in the slot it was listed for in its own slot, or leave it out", function()
			item(800020, 1, 50, "Misfiled Helm") -- a helm, listed under legs
			data.sources[800020] = nil
			item(800021, 17, 90, "Misfiled Two-Hander") -- a two-hand weapon, listed for the off hand
			data.gear[800021].cls, data.gear[800021].sub = 2, 7
			data.sources[800021] = nil
			local lists = { legs = { { id = 800020, where = "From a quest" } },
				offhand = { { id = 800021, where = "From a boss" } } }
			local card, d = run({}, { picks = picks(lists) })
			valid(card)
			local slots = {}
			for _, u in ipairs(d.upgrades) do
				slots[u.name] = u.slot
			end
			assert.are.equal("head", slots["Misfiled Helm"])
			assert.are.equal("mainhand", slots["Misfiled Two-Hander"])
			-- asked for legs alone, the helm has no place on the card
			card = run({ slot = "legs" }, { picks = picks(lists) })
			assert.is_nil(helper.cardText(card):find("Misfiled Helm", 1, true))
			card = run({ slot = "offhand" }, { picks = picks(lists) })
			assert.is_nil(helper.cardText(card):find("Misfiled Two-Hander", 1, true))
		end)

		it("leave out a pick this addon knows the character cannot use", function()
			item(800002, 7, 80, "Level 40 Legs")
			data.gear[800002].lvl = 40 -- the character is level 24
			data.sources[800002] = nil
			item(800003, 7, 80, "Mage Legs")
			data.gear[800003].classes = 128 -- mages only
			data.sources[800003] = nil
			item(800004, 26, 80, "Warrior's Wand")
			data.gear[800004].cls, data.gear[800004].sub = 2, 19 -- a wand: no weapon of a warrior's
			data.sources[800004] = nil
			item(800005, 7, 80, "Legs That Are No Armour")
			data.gear[800005].cls = 15 -- neither weapon nor armour
			data.sources[800005] = nil
			local lists = { legs = { { id = 800002, where = "From a quest: Far Away" }, { id = 800003, where = "x" },
				{ id = 800005, where = "z" } }, ranged = { { id = 800004, where = "y" } } }
			-- without a judge: in neither section
			local card = run({}, { picks = picks(lists) })
			valid(card)
			local text = helper.cardText(card)
			for _, name in ipairs({ "Level 40 Legs", "Mage Legs", "Warrior's Wand", "Legs That Are No Armour" }) do
				assert.is_nil(text:find(name, 1, true), name)
			end
			assert.is_nil(section(card, "GearQuest also lists"))
			-- with a judge that would call each one an upgrade: not asked, not listed
			local j = judge({}, { upgrade = true, percent = 60 })
			card = run({}, { judge = j, picks = picks(lists) })
			valid(card)
			text = helper.cardText(card)
			for _, name in ipairs({ "Level 40 Legs", "Mage Legs", "Warrior's Wand", "Legs That Are No Armour" }) do
				assert.is_nil(text:find(name, 1, true), name)
			end
			for _, id in ipairs({ 800002, 800003, 800004, 800005 }) do
				assert.is_false(has(j.asked, id))
			end
			-- a pick this addon has no record of stays, as before
			card = run({}, { picks = picks({ legs = { { id = 900009, where = "From a quest: Far Away" } } }) })
			assert.is_truthy(helper.cardText(card):find("item 900009", 1, true))
		end)

		it("leave out armour of a kind the class cannot wear, and keep lighter armour than the role prefers", function()
			local function armour(id, sub, name, slot)
				item(id, slot or 7, 80, name)
				data.gear[id].sub = sub
				data.gear[id].stats = { { 3, 80 }, { 4, 80 }, { 5, 80 } } -- a gain for every class
				data.sources[id] = nil
			end
			armour(800031, 1, "Cloth Legs")
			armour(800032, 2, "Leather Legs")
			armour(800033, 3, "Mail Legs")
			armour(800034, 4, "Plate Legs")
			armour(800035, 6, "A Shield", 14)
			armour(800036, 8, "An Idol", 14) -- an idol, filed as an off-hand item for this spec
			local function shown(class, classId)
				snap.character.class, snap.character.classId = class, classId
				local out = {}
				for id = 800031, 800036 do
					local group = id >= 800035 and "offhand" or "legs"
					local card = run({ slot = group }, { picks = picks({ [group] = { { id = id, where = "x" } } }) })
					if helper.cardText(card):find(data.gear[id].n, 1, true) then
						out[#out + 1] = data.gear[id].n
					end
				end
				return out
			end
			-- body armour up to the heaviest kind the class has, the other kinds only when it has them
			assert.are.same({ "Cloth Legs", "Leather Legs", "Mail Legs", "Plate Legs", "A Shield" }, shown("WARRIOR", 1))
			assert.are.same({ "Cloth Legs", "Leather Legs", "Mail Legs" }, shown("HUNTER", 3))
			assert.are.same({ "Cloth Legs", "Leather Legs", "An Idol" }, shown("DRUID", 11))
			assert.are.same({ "Cloth Legs" }, shown("MAGE", 8))
		end)

		it("keep a pick the character can use though this addon would not suggest it", function()
			-- a quest reward without a required level in the client table: the level is this addon's estimate (26, the
			-- character is 24), so this addon does not know that the character cannot use it
			data.gear[800100] = { n = "Quest Reward Legs", slot = 7, lvl = 0, ilvl = 31, q = 2, cls = 4, sub = 4,
				stats = { { 4, 40 } } }
			-- leather: a warrior can wear it, though the role's list is mail and plate
			data.gear[800200] = { n = "Leather Legs Of Might", slot = 7, lvl = 20, ilvl = 25, q = 3, cls = 4, sub = 2,
				stats = { { 4, 30 } } }
			data.sources[800100] = { { t = "quest", q = 92463 } }
			data.sources[800200] = { { t = "quest", q = 92463 } }
			-- this addon's own list keeps its rules: neither is on the card without the picks
			local own = helper.cardText(run({ slot = "legs" }))
			assert.is_nil(own:find("Quest Reward Legs", 1, true))
			assert.is_nil(own:find("Leather Legs Of Might", 1, true))
			local lists = { legs = { { id = 800100, where = "From a quest: Q" }, { id = 800200, where = "From a quest: R" } } }
			-- picks alone: both rank by the built-in delta
			local card, d = run({ slot = "legs" }, { picks = picks(lists) })
			valid(card)
			assert.are.same({ "Quest Reward Legs", "Leather Legs Of Might", "Rough Bronze Leggings" }, column(card, "Item"))
			assert.are.same({ "~26", "20", "16" }, column(card, "Lvl"))
			assert.are.same({ "GearQuest", "GearQuest", "Oracle" }, column(card, "Listed by"))
			assert.is_true(d.upgrades[1].delta > d.upgrades[2].delta and d.upgrades[2].delta > 0)
			assert.are.equal("From a quest: Q", rows(card)[1].Where)
			-- with a judge: asked, and its percentage ranks them
			local j = judge({ [800100] = { upgrade = true, percent = 20 }, [800200] = { upgrade = true, percent = 60 } },
				false)
			card = run({ slot = "legs" }, { judge = j, picks = picks(lists) })
			valid(card)
			assert.are.same({ "Leather Legs Of Might", "Quest Reward Legs", "Rough Bronze Leggings" }, column(card, "Item"))
			assert.are.same({ "+60%", "+20%", "~+1.6" }, column(card, "Gain"))
			assert.are.equal("legs", j.groups[800100])
		end)

		describe("naming a one-hand weapon for the off hand", function()
			-- Cruel Barb (5191) is a one-hand sword on this addon's own list, as a main-hand row. A row is an item in
			-- a slot group, so the same sword can be a row in each hand.
			local OFF = { offhand = { { id = 5191, where = "From a boss" } } }
			local function rowsOf(d, id)
				local out = {}
				for _, u in ipairs(d.upgrades) do
					if u.id == (id or 5191) then
						out[#out + 1] = u.slot .. " " .. u.by
					end
				end
				return out
			end
			local function find(d, slot, id)
				for _, u in ipairs(d.upgrades) do
					if u.id == (id or 5191) and u.slot == slot then
						return u
					end
				end
			end
			local function wield(id, strength, slot)
				item(id, 13, strength, "Worn Sword " .. id)
				data.gear[id].cls, data.gear[id].sub = 2, 7
				table.insert(snap.equipped.slots, { id = id, slot = slot })
			end

			it("is a row of its own in the off hand, beside this addon's main-hand row", function()
				local card, d = run({}, { picks = picks(OFF) }) -- both hands empty: the same delta in either
				valid(card)
				-- equal rows of one item: the slot group's name settles the order
				assert.are.same({ "mainhand oracle", "offhand gearquest" }, rowsOf(d))
				assert.are.equal(find(d, "mainhand").delta, find(d, "offhand").delta)
				local slots, by = {}, {}
				for _, row in ipairs(rows(card)) do
					if row.Item == "Cruel Barb" then
						slots[#slots + 1] = row.Slot
						by[#by + 1] = row["Listed by"]
					end
				end
				assert.are.same({ "mainhand", "offhand" }, slots)
				assert.are.same({ "Oracle", "GearQuest" }, by)
				local refs = 0
				for _, ref in ipairs(card.refs) do
					refs = refs + (ref.id == 5191 and 1 or 0)
				end
				assert.are.equal(1, refs) -- one ref for the item, though it is on the card twice
			end)

			it("is measured against what is held in the off hand, the main-hand row against the main hand", function()
				wield(800002, 5, 17) -- a weak sword in the off hand, nothing in the main hand
				local _, d = run({}, { picks = picks(OFF) })
				local main, off = find(d, "mainhand"), find(d, "offhand")
				assert.are.equal(main.score, main.delta)
				assert.is_true(off.delta > 0 and off.delta < main.delta)
			end)

			it("is not cut by the main hand's limit of rows", function()
				item(800300, 13, 90, "Strong Sword") -- with Bronze Warhammer: two main-hand rows ahead of Cruel Barb
				data.gear[800300].cls, data.gear[800300].sub = 2, 7
				local card, d = run({}, { picks = picks(OFF) })
				valid(card)
				assert.are.same({ "offhand gearquest" }, rowsOf(d))
				assert.is_true(has(column(card, "Listed by"), "GearQuest"))
			end)

			it("is on the card when the main hand has no use for the weapon", function()
				wield(800001, 200, 16) -- far stronger than Cruel Barb; the off hand is empty
				local j = judge({}, false) -- a judge that has seen nothing: the built-in delta decides
				local card, d = run({}, { judge = j, picks = picks(OFF) })
				valid(card)
				assert.are.same({ "offhand gearquest" }, rowsOf(d))
				assert.is_true(find(d, "offhand").delta > 0)
			end)

			it("is `both` only in the hand both list it for", function()
				local _, d = run({}, { picks = picks({ mainhand = OFF.offhand, offhand = OFF.offhand }) })
				assert.are.same({ "mainhand both", "offhand gearquest" }, rowsOf(d))
			end)

			it("puts each row to the judge with its own slot group; both can carry its one percentage", function()
				local j = judge({}, false)
				j.verdicts[5191] = { upgrade = true, percent = 12 }
				local card = run({}, { judge = j, picks = picks(OFF) })
				valid(card)
				local asks = {}
				for i, id in ipairs(j.asked) do
					if id == 5191 then
						asks[#asks + 1] = j.askedGroups[i]
					end
				end
				table.sort(asks)
				assert.are.same({ "mainhand", "offhand" }, asks)
				local gains = {}
				for _, row in ipairs(rows(card)) do
					if row.Item == "Cruel Barb" then
						gains[#gains + 1] = row.Slot .. " " .. row.Gain
					end
				end
				assert.are.same({ "mainhand +12%", "offhand +12%" }, gains)
			end)

			it("stays an off-hand pick: it is not moved to the main hand where it would gain more", function()
				item(800310, 13, 70, "Picked Sword")
				data.gear[800310].cls, data.gear[800310].sub = 2, 7
				data.sources[800310] = nil -- GearQuest's alone
				item(800311, 14, 100, "Great Shield")
				data.gear[800311].sub = 6
				table.insert(snap.equipped.slots, { id = 800311, slot = 17 }) -- the main hand is empty
				local card = run({}, { picks = picks({ offhand = { { id = 800310, where = "From a quest" } } }) })
				assert.is_nil(helper.cardText(card):find("Picked Sword", 1, true)) -- no gain over the shield: no row
				-- listed for the main hand it is a main-hand row
				local _, d = run({}, { picks = picks({ mainhand = { { id = 800310, where = "From a quest" } } }) })
				assert.are.same({ "mainhand gearquest" }, rowsOf(d, 800310))
			end)

			it("gives the same rows whatever the order the slot groups are asked in", function()
				wield(800002, 5, 17)
				local lists = { mainhand = OFF.offhand, offhand = OFF.offhand }
				local function all(d)
					local out = {}
					for _, u in ipairs(d.upgrades) do
						out[#out + 1] = u.slot .. " " .. u.id .. " " .. u.by .. " " .. u.delta
					end
					return out
				end
				local _, before = run({}, { picks = picks(lists) })
				local groups = ns.Gear.SLOT_GROUPS
				for i = 1, #groups do
					if groups[i] == "mainhand" then
						groups[i] = "offhand"
					elseif groups[i] == "offhand" then
						groups[i] = "mainhand"
					end
				end
				local _, after = run({}, { picks = picks(lists) })
				assert.are.same(all(before), all(after))
				assert.are.same({ "mainhand both", "offhand gearquest" }, rowsOf(after))
			end)

			it("has only rows of the slot that was asked for", function()
				local _, d = run({ slot = "mainhand" }, { picks = picks({ mainhand = OFF.offhand, offhand = OFF.offhand }) })
				assert.are.same({ "mainhand both" }, rowsOf(d))
				_, d = run({ slot = "offhand" }, { picks = picks(OFF) })
				assert.are.same({ "offhand gearquest" }, rowsOf(d))
			end)

			it("an item this addon has no record of is a row in each slot group it is listed for", function()
				local entry = { { id = 900050, where = "From a boss" } }
				local card = run({}, { picks = picks({ mainhand = entry, offhand = entry }) })
				valid(card)
				assert.are.same({ { "mainhand", "item 900050", "From a boss" }, { "offhand", "item 900050", "From a boss" } },
					section(card, "GearQuest also lists").table.rows)
				-- named twice in one list it is one row
				card = run({}, { picks = picks({ mainhand = { entry[1], entry[1] } }) })
				assert.are.equal(1, #section(card, "GearQuest also lists").table.rows)
			end)
		end)

		it("are credited only when one of them is on the card", function()
			local function credited(card)
				return has(card.sections[1].table.columns, "Listed by")
					or has(sourceNames(card), "GearQuest Forever")
					or helper.cardText(card):find("GearQuest", 1, true) ~= nil
			end
			-- the one pick is the item worn: nothing of the picks is on the card
			local card, d = run({ slot = "legs" }, { picks = picks({ legs = { { id = 2852, where = "worn" } } }) })
			valid(card)
			assert.are.same({ "Rough Bronze Leggings" }, column(card, "Item"))
			assert.is_false(credited(card))
			assert.are.same({ "Delta is the gain in weighted stat points over what you wear in that slot." },
				card.sections[1].lines)
			assert.are.equal("oracle", d.upgrades[1].by)
			-- a pick that only reaches "also lists" is credited
			card = run({ slot = "legs" }, { picks = picks({ legs = { { id = 900009, where = "From a quest" } } }) })
			assert.is_true(has(sourceNames(card), "GearQuest Forever"))
			assert.is_true(has(card.sections[1].table.columns, "Listed by"))
			-- and so is a row of ours that the picks name too
			card = run({ slot = "legs" }, { picks = picks({ legs = { { id = 2865, where = "From a quest" } } }) })
			assert.are.same({ "both" }, column(card, "Listed by"))
			assert.is_true(has(sourceNames(card), "GearQuest Forever"))
		end)

		it("say so when they come back empty for every slot group", function()
			local card, d = run({}, { picks = picks({}) })
			valid(card)
			assert.are.same({ "Slot", "Item", "Lvl", "Delta", "Where" }, card.sections[1].table.columns)
			assert.are.same({
				"Delta is the gain in weighted stat points over what you wear in that slot.",
				"GearQuest gave no picks; open its window once so it loads your class.",
			}, card.sections[1].lines)
			assert.is_false(has(sourceNames(card), "GearQuest Forever"))
			assert.are.same({ card.sections[2].lines[1] }, card.sections[2].lines) -- Coverage: the one sentence
			assert.are.equal("oracle", d.upgrades[1].by)
		end)

		it("show at most 5 rows that could not be scored", function()
			local list = {}
			for g, group in ipairs({ "head", "neck", "shoulder" }) do
				list[group] = {}
				for i = 1, 3 do
					list[group][i] = { id = 902000 + g * 10 + i, where = group .. " pick " .. i }
				end
			end
			local card = run({}, { picks = picks(list) })
			valid(card)
			local also = section(card, "GearQuest also lists")
			assert.are.equal(5, #also.table.rows)
			assert.are.same({ "head", "head", "head", "neck", "neck" }, column(card, "Slot", 2))
		end)
	end)

	describe("a judge and picks together", function()
		it("lets the judge decide: its percentage ranks a pick, its no drops one, and its silence leaves the rest",
			function()
				local p = picks({
					mainhand = {
						{ id = 900001, where = "From a quest: The Defias Brotherhood, Westfall" }, -- judged an upgrade
						{ id = 900002, where = "Found anywhere" }, -- judged no upgrade
						{ id = 900003, where = "From a boss: Mr. Smite, The Deadmines" }, -- not seen, no stats of ours
					},
					back = { { id = 1270, where = "Sold by: Some Tailor, Stormwind City" } }, -- not seen, stats of ours
					trinket = { { id = 900004, where = "From a quest: A Trinket Quest, Duskwood" } },
				})
				local j = judge({
					[900001] = { upgrade = true, percent = 30 },
					[900002] = { upgrade = false },
					[7956] = { upgrade = true, percent = 55 },
					[5191] = { upgrade = true, percent = 2 },
					[5193] = { upgrade = false },
				}, false)
				local card, d = run({}, { judge = j, picks = p })
				valid(card)
				assert.are.same({ "Slot", "Item", "Lvl", "Gain", "Where", "Listed by" }, card.sections[1].table.columns)
				-- mainhand holds three judged rows and only two may show; GearQuest's first place does not lift its pick
				-- over the row Pawn rates higher
				assert.are.same({ "Bronze Warhammer", "item 900001", "Patterned Bronze Bracers", "Rough Bronze Leggings",
					"Finely Woven Cloak" }, column(card, "Item"))
				assert.are.same({ "+55%", "+30%", "~+4.5", "~+1.6", "~+0.2" }, column(card, "Gain"))
				assert.are.same({ "20", "?", "20", "16", "10" }, column(card, "Lvl"))
				assert.are.same({ "Oracle", "GearQuest", "Oracle", "Oracle", "GearQuest" }, column(card, "Listed by"))
				assert.are.equal("From a quest: The Defias Brotherhood, Westfall", rows(card)[2].Where)
				assert.are.same({
					"Gain is Pawn's upgrade percentage for Fury over what you wear.",
					"Rows with ~ are this addon's estimate: Pawn gave no verdict for those items.",
					"GearQuest's top picks per slot are included.",
				}, card.sections[1].lines)
				local also = section(card, "GearQuest also lists")
				assert.are.same({ "Neither this addon nor Pawn could score these items." }, also.lines)
				assert.are.same({ -- in the order the slot groups are asked
					{ "trinket", "item 900004", "From a quest: A Trinket Quest, Duskwood" },
					{ "mainhand", "item 900003", "From a boss: Mr. Smite, The Deadmines" },
				}, also.table.rows)
				for _, id in ipairs(j.asked) do
					assert.are_not.equal(900004, id) -- a trinket is never put to the judge
				end
				assert.is_true(has(j.asked, 900003))
				local text = helper.cardText(card)
				assert.is_nil(text:find("item 900002", 1, true))
				assert.is_nil(text:find("Cape of the Brotherhood", 1, true))
				assert.are.same({ "Client tables (wago.tools)", "ForeverDB (GPLv3)", "Character snapshot", "Pawn",
					"GearQuest Forever" }, sourceNames(card))
				assert.are.same({ id = 900001, name = "item 900001", slot = "mainhand", by = "gearquest", percent = 30 },
					d.upgrades[2])
				assert.are.equal("Warrior, melee, level 24, scored by Pawn", card.subtitle)
			end)
	end)

	describe("hooks that misbehave", function()
		local LONG = string.rep("Quest\1 reward\n", 800) -- 11 200 characters with control characters

		local function sameAsWithout(gear, args)
			local wantCard, wantData = run(args)
			local card, d = run(args, gear)
			valid(card)
			return card, d, wantCard, wantData
		end

		it("a judge that raises, or answers in another shape, counts as one that has not seen the item", function()
			local answers = {
				function() error("pawn exploded") end,
				function() error({ code = "table error" }) end,
				function() return "upgrade" end,
				function() return 15 end,
				function() return true end,
				function() return {} end,
				function() return { upgrade = "yes", percent = 15 } end,
				function() return { upgrade = 1, percent = 15 } end,
				function() return { percent = 15 } end,
				function() return setmetatable({}, { __index = function() error("no field for you") end }) end,
			}
			local want = { "~+53.3", "~+53.1", "~+6.5", "~+4.5", "~+1.6" }
			for i, fn in ipairs(answers) do
				local card = run({}, { judge = { name = "Pawn", scale = "Fury", fn = fn } })
				valid(card)
				assert.are.same(want, column(card, "Gain"), "answer " .. i)
				assert.is_true(has(card.warnings, BRIEF))
			end
		end)

		it("an upgrade with a percentage it cannot use is an upgrade whose size is not stated", function()
			local percents = { "15", 0 / 0, 0, -5, 10000, 10000.5, math.huge, -math.huge, {}, true,
				function() return 15 end }
			for i = 0, #percents do -- 0: no percent at all
				local verdict = { upgrade = true, percent = percents[i] }
				local card, d = run({ slot = "wrist" }, { judge = judge({ [2868] = verdict }) })
				valid(card)
				assert.are.same({ "large" }, column(card, "Gain"), "percent " .. i)
				assert.is_nil(d.upgrades[1].percent)
				assert.is_false(has(card.warnings, BRIEF))
				-- the same percentage without `upgrade == true` says nothing about the item
				for _, upgrade in ipairs({ "yes", 1 }) do
					card = run({ slot = "wrist" }, { judge = judge({ [2868] = { upgrade = upgrade, percent = percents[i] } }) })
					assert.are.same({ "~+4.5" }, column(card, "Gain"), "percent " .. i)
				end
			end
		end)

		it("picks that raise, or answer in another shape, count as no picks", function()
			local answers = {
				function() error("gearquest exploded") end,
				function() return nil end,
				function() return "Head" end,
				function() return 3 end,
				function() return { "a pick", 5, true } end,
				function() return { { id = "5191" }, { id = 1.5 }, { id = 0 }, { id = -4 }, { id = 2 ^ 40 } } end,
				function() return { {}, { itemId = 5191 } } end,
				function() return setmetatable({}, { __index = function() error("no entry for you") end }) end,
				function() return { setmetatable({}, { __index = function() error("no field for you") end }) } end,
			}
			for i, fn in ipairs(answers) do
				local card, _, want = sameAsWithout({ picks = { name = "GearQuest", fn = fn } })
				assert.are.same(want.sections[1].table, card.sections[1].table, "answer " .. i)
				assert.are.equal("GearQuest gave no picks; open its window once so it loads your class.",
					card.sections[1].lines[2])
				assert.is_nil(section(card, "GearQuest also lists"))
			end
		end)

		it("cuts and cleans every string a hook hands over", function()
			local gear = {
				judge = { name = LONG, scale = LONG, fn = function(id)
					return id == 7956 and { upgrade = true, percent = 20 } or nil
				end },
				picks = { name = LONG, fn = function(group)
					if group == "mainhand" then
						return { { id = 5191, where = LONG }, { id = 900001, where = LONG }, { id = 1270, where = "\255\254" } }
					end
					return { { id = 900100 + #group, where = 42 } }
				end },
			}
			local card = run({}, gear)
			valid(card)
			for line in (helper.cardText(card) .. "\n"):gmatch("(.-)\n") do
				assert.is_nil(line:find("[%z\1-\31\127]"), line)
			end
			for _, s in ipairs(card.sections) do
				for _, row in ipairs(s.table and s.table.rows or {}) do
					for _, cell in ipairs(row) do
						assert.is_true(#cell <= 120)
					end
				end
			end
			local also = section(card, card.sections[2].heading)
			assert.are.equal(5, #also.table.rows)
			assert.are.equal("", also.table.rows[1][3]) -- a `where` that is not a string
			assert.is_true(ns.Cards.validate(card))
		end)

		it("a name that is not a string falls back to the addon's own", function()
			local card = run({}, {
				judge = { name = 12, scale = {}, fn = function() return { upgrade = true, percent = 10 } end },
				picks = { name = false, fn = function() return { { id = 900001, where = "Found anywhere" } } end },
			})
			valid(card)
			assert.are.equal("Gain is Pawn's upgrade percentage over what you wear.", card.sections[1].lines[1])
			assert.are.equal("GearQuest's top picks per slot are included.", card.sections[1].lines[2])
			assert.is_truthy(card.subtitle:find(", scored by Pawn", 1, true))
			assert.is_true(has(sourceNames(card), "GearQuest Forever"))
		end)

		it("never yields under a pcall: the card arrives through Registry.run with a checkpoint that always yields",
			function()
				local env
				ns, env = helper.loadAddon()
				local restore = helper.lua51Pcall(env)
				local yields = 0
				local ctx = helper.ctx(ns, { data = data, snapshot = snap,
					gear = {
						judge = judge({ [7956] = { upgrade = true, percent = 20 } }, false),
						picks = picks({ back = { { id = 1270, where = "Sold by" } } }),
					},
					checkpoint = function()
						yields = yields + 1
						coroutine.yield(ns.Registry.YIELD)
					end })
				local co = coroutine.create(function()
					return ns.Registry.run(ctx, "gear_upgrade", {})
				end)
				local ok, card = coroutine.resume(co)
				while ok and coroutine.status(co) == "suspended" do
					ok, card = coroutine.resume(co)
				end
				restore()
				assert.is_true(ok, tostring(card))
				assert.are.equal("gear", card.kind)
				assert.are.equal("+20%", card.sections[1].table.rows[1][4])
				assert.is_true(yields > 20) -- between the hook calls too, not only in the walk over the gear table
			end)
	end)
end)
