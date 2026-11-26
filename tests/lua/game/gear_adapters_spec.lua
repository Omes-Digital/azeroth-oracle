local S = require("tests.lua.stub.support")

-- The Pawn and GearQuest adapters (contract 9.5a, 9.5b) and the gear card that the runner builds with them (11.4).
-- The stub's Pawn and GearQuest (tests/lua/stub/api.lua) have the names and shapes read from the addons' files;
-- how the real ones behave in the client is unverified until tried there.

local GROUPS = { "head", "neck", "shoulder", "back", "chest", "wrist", "hands", "waist", "legs", "feet", "finger",
	"trinket", "mainhand", "offhand", "ranged" }

describe("the Pawn adapter", function()
	local w, Pawn

	before_each(function()
		w = S.login()
		Pawn = w.ns.Adapters.Pawn
	end)

	local function upgrade(percent, scale)
		return { ScaleName = scale or "\"Classic\":WarriorFury", LocalizedScaleName = scale or "Warrior: fury",
			PercentUpgrade = percent, ExistingItemLink = "item:2852" }
	end

	-- Pawn on, with legs worn (2852) that it has read: what a spec scripts for a legs item is then an answer the real
	-- Pawn could give. For a slot with nothing in it Pawn has one answer only, and the stub gives that one.
	local function withLegs(model)
		w.state.equipped[7] = { id = 2852, link = "|cffffffff|Hitem:2852::::::::24:::::|h[Worn Legs]|h|r" }
		model = model or {}
		model.items = model.items or {}
		model.items[2852] = { InvType = "INVTYPE_LEGS" }
		return w:enablePawn(model)
	end

	it("absent: not available, no scale, no verdict, no error", function()
		assert.is_false(Pawn.available())
		assert.is_nil((Pawn.scale()))
		assert.is_nil(Pawn.judge(2865))
	end)

	it("its functions without the addon being loaded are not used", function()
		local p = w:enablePawn({ items = { [2865] = { InvType = "INVTYPE_LEGS", upgrades = { upgrade(0.15) } } } })
		w.addons.Pawn = nil
		assert.is_false(Pawn.available())
		assert.is_nil((Pawn.scale()))
		assert.is_nil(Pawn.judge(2865))
		assert.are.same({}, p.calls)
	end)

	it("loaded but not ready: not available and nothing is asked", function()
		local p = w:enablePawn({ ready = false, items = { [2865] = { InvType = "INVTYPE_LEGS" } } })
		assert.is_false(Pawn.available())
		assert.is_nil((Pawn.scale()))
		assert.is_nil(Pawn.judge(2865))
		assert.are.same({}, p.calls)
		for _, ready in ipairs({ "yes", 1, {} }) do
			p.ready = ready
			assert.is_false(Pawn.available())
		end
		p.ready = true
		assert.is_true(Pawn.available())
	end)

	it("an item the client has not cached has no verdict, and Pawn was asked for it by its item string", function()
		local p = w:enablePawn()
		assert.is_nil(Pawn.judge(2865))
		assert.are.same({ { "PawnGetItemData", "item:2865" } }, p.calls)
	end)

	it("an item Pawn calls no upgrade over what is worn", function()
		local p = withLegs({ items = { [2865] = { InvType = "INVTYPE_LEGS" } } })
		assert.are.same({ upgrade = false }, Pawn.judge(2865))
		assert.are.equal("PawnIsItemAnUpgrade", p.calls[2][1])
		assert.are.equal(p.items[2865].item, p.calls[2][2]) -- the table PawnGetItemData returned
		assert.are.equal(2, #p.calls)
	end)

	it("an item for a slot with nothing in it is an upgrade without a size: Pawn gives its 100 there", function()
		w:enablePawn({ items = { [2865] = { InvType = "INVTYPE_LEGS", upgrades = { upgrade(0.15) } },
			[900060] = { InvType = "INVTYPE_FINGER" }, [900061] = { InvType = "INVTYPE_LEGS", upgrades = false } } })
		assert.are.same({ upgrade = true }, Pawn.judge(2865, "legs")) -- whatever the model scripts for worn legs
		assert.are.same({ upgrade = true }, Pawn.judge(900060, "finger")) -- no ring worn
		w.state.equipped[11] = { id = 900050, link = "|cffffffff|Hitem:900050::::::::24:::::|h[Worn Ring]|h|r" }
		w.state.pawn.items[900050] = { InvType = "INVTYPE_FINGER" }
		assert.are.same({ upgrade = true }, Pawn.judge(900060, "finger")) -- one ring worn: the other slot is free
		-- an item of no value to any scale gets nothing from Pawn even there: no upgrade
		assert.are.same({ upgrade = false }, Pawn.judge(900061, "legs"))
	end)

	it("an upgrade: Pawn's fraction as a percentage, and the one visible scale by name", function()
		withLegs({ items = { [2865] = { InvType = "INVTYPE_LEGS", upgrades = { upgrade(0.15) } } } })
		local v = Pawn.judge(2865)
		assert.is_true(v.upgrade)
		assert.are.near(15, v.percent, 1e-9)
		assert.are.same({ "Warrior: fury", 1 }, { Pawn.scale() })
	end)

	it("two visible scales: no single scale is named, their number is given, the percentage is the largest",
		function()
		withLegs({
			scales = {
				{ Name = "a", LocalizedName = "Warrior: fury", IsVisible = true, IsProvider = true },
				{ Name = "b", LocalizedName = "Warrior: arms", IsVisible = true, IsProvider = true },
				{ Name = "c", LocalizedName = "Warrior: protection", IsVisible = false, IsProvider = true },
			},
			items = { [2865] = { InvType = "INVTYPE_LEGS", upgrades = { upgrade(0.07, "b"), upgrade(0.22, "a") } } },
		})
		local name, visible = Pawn.scale()
		assert.is_nil(name)
		assert.are.equal(2, visible)
		assert.are.near(22, Pawn.judge(2865).percent, 1e-9)
	end)

	it("the scale is nil when none is visible or the list has another shape", function()
		local p = w:enablePawn({ scales = { { Name = "c", LocalizedName = "Hidden", IsVisible = false } } })
		assert.is_nil((Pawn.scale()))
		for _, scales in ipairs({ {}, "scales", 5, { "x", 7 }, { { IsVisible = true } },
			{ { IsVisible = true, LocalizedName = 12 } }, { { IsVisible = true, LocalizedName = "" } } }) do
			p.scales = scales
			assert.is_nil((Pawn.scale()))
		end
		p.scales = nil
		assert.is_nil((Pawn.scale()))
		p.scales = { { Name = "c", LocalizedName = "Hidden", IsVisible = false },
			{ Name = "a", LocalizedName = "Shown", IsVisible = true } }
		assert.are.same({ "Shown", 1 }, { Pawn.scale() })
		-- the number of visible scales, whatever their names are worth
		p.scales = { { IsVisible = true }, { IsVisible = true, LocalizedName = "B" }, { IsVisible = false }, "x",
			{ IsVisible = true, LocalizedName = "C" } }
		local name, visible = Pawn.scale()
		assert.is_nil(name)
		assert.are.equal(3, visible)
		p.scales = {}
		name, visible = Pawn.scale()
		assert.is_nil(name)
		assert.are.equal(0, visible)
	end)

	it("a fraction of 1 or more is a real percentage: 1.5 is 150%", function()
		local p = withLegs({ items = { [2865] = { InvType = "INVTYPE_LEGS", upgrades = { upgrade(1.5) } } } })
		assert.are.same({ upgrade = true, percent = 150 }, Pawn.judge(2865))
		p.items[2865].upgrades = { upgrade(1) }
		assert.are.same({ upgrade = true, percent = 100 }, Pawn.judge(2865))
		p.items[2865].upgrades = { upgrade(99.5) }
		assert.are.same({ upgrade = true, percent = 9950 }, Pawn.judge(2865))
	end)

	it("Pawn's 100, its value when it has nothing to compare with, is an upgrade without a size", function()
		local p = withLegs({ items = { [2865] = { InvType = "INVTYPE_LEGS", upgrades = { upgrade(100) } } } })
		assert.are.same({ upgrade = true }, Pawn.judge(2865))
		p.items[2865].upgrades = { upgrade(250) }
		assert.are.same({ upgrade = true }, Pawn.judge(2865))
		p.items[2865].upgrades = { upgrade(math.huge) }
		assert.are.same({ upgrade = true }, Pawn.judge(2865))
		p.items[2865].upgrades = { upgrade(0.4, "a"), upgrade(100, "b") } -- one scale with a number, one without
		assert.are.same({ upgrade = true }, Pawn.judge(2865))
	end)

	it("a trinket is never an upgrade to Pawn (it does not score them)", function()
		w:enablePawn({ items = { [800801] = { InvType = "INVTYPE_TRINKET", upgrades = { upgrade(0.3) } } } })
		assert.are.same({ upgrade = false }, Pawn.judge(800801))
	end)

	it("a function that raises is no verdict, no scale, not available: never a Lua error", function()
		local p = w:enablePawn({ items = { [2865] = { InvType = "INVTYPE_LEGS", upgrades = { upgrade(0.15) } } } })
		local function boom() error("pawn exploded") end
		local real = {}
		for _, name in ipairs({ "PawnIsItemAnUpgrade", "PawnGetItemData", "PawnGetAllScalesEx", "PawnIsReady" }) do
			real[name] = rawget(w.env, name)
		end
		rawset(w.env, "PawnIsItemAnUpgrade", boom)
		assert.is_nil(Pawn.judge(2865))
		rawset(w.env, "PawnIsItemAnUpgrade", real.PawnIsItemAnUpgrade)
		rawset(w.env, "PawnGetItemData", boom)
		assert.is_nil(Pawn.judge(2865))
		rawset(w.env, "PawnGetItemData", real.PawnGetItemData)
		rawset(w.env, "PawnGetAllScalesEx", boom)
		assert.is_nil((Pawn.scale()))
		rawset(w.env, "PawnIsReady", boom)
		assert.is_false(Pawn.available())
		assert.is_nil(Pawn.judge(2865))
		rawset(w.env, "PawnIsReady", real.PawnIsReady)
		assert.is_true(p.ready)
		assert.is_true(Pawn.available())
		-- a function Pawn no longer has
		rawset(w.env, "PawnIsItemAnUpgrade", nil)
		assert.is_nil(Pawn.judge(2865))
		rawset(w.env, "PawnGetAllScalesEx", nil)
		assert.is_nil((Pawn.scale()))
	end)

	it("a secret value counts as nothing", function()
		local p = withLegs({ items = { [2865] = { InvType = "INVTYPE_LEGS", upgrades = { upgrade(0.15) } } } })
		p.ready = w:secret(true)
		assert.is_false(Pawn.available())
		p.ready = true
		p.items[2865].upgrades = { upgrade(w:secret(0.15)) }
		assert.is_nil(Pawn.judge(2865))
		p.items[2865].upgrades = { upgrade(w:secret(0.9)), upgrade(0.15) }
		assert.are.near(15, Pawn.judge(2865).percent, 1e-9)
		p.items[2865].upgrades = w:secret({ upgrade(0.15) })
		assert.is_nil(Pawn.judge(2865))
		p.items[2865].upgrades = w:secretTable({ upgrade(0.15) })
		assert.is_nil(Pawn.judge(2865))
		p.items[2865].item = w:secret({})
		assert.is_nil(Pawn.judge(2865))
		p.scales = { { Name = "a", LocalizedName = w:secret("Warrior: fury"), IsVisible = true } }
		assert.is_nil((Pawn.scale()))
		p.scales = w:secret({})
		assert.is_nil((Pawn.scale()))
	end)

	it("an upgrade list of another shape is no verdict", function()
		local p = withLegs({ items = { [2865] = { InvType = "INVTYPE_LEGS" } } })
		for _, upgrades in ipairs({ {}, "upgrade", 0.15, true, { "x" }, { {} }, { upgrade("0.15") }, { upgrade(0 / 0) },
			{ upgrade(0) }, { upgrade(-0.2) } }) do
			p.items[2865].upgrades = upgrades
			assert.is_nil(Pawn.judge(2865))
		end
		rawset(w.env, "PawnGetItemData", function() return "not a table" end)
		assert.is_nil(Pawn.judge(2865))
	end)

	describe("a slot where Pawn has no data for the item worn", function()
		local LINK = "|cffffffff|Hitem:2852::::::::24:::::|h[Worn Legs]|h|r"
		local p

		local function askedFor(link)
			local n = 0
			for _, call in ipairs(p.calls) do
				if call[1] == "PawnGetItemData" and call[2] == link then
					n = n + 1
				end
			end
			return n
		end

		before_each(function()
			w.state.equipped[7] = { id = 2852, link = LINK }
			p = w:enablePawn({ items = {
				[2865] = { InvType = "INVTYPE_LEGS" }, [2866] = { InvType = "INVTYPE_LEGS" },
				[2868] = { InvType = "INVTYPE_WRIST" },
			} })
		end)

		it("gets no verdict where Pawn says nothing: its silence there is not a no", function()
			assert.is_nil(Pawn.judge(2865, "legs"))
			assert.are.equal(1, askedFor(LINK)) -- Pawn was asked about the worn item, by the link the game gives
			w.state.equipped[9] = { id = 900070, link = "|cffffffff|Hitem:900070::::::::24:::::|h[Worn Bracers]|h|r" }
			p.items[900070] = { InvType = "INVTYPE_WRIST" }
			assert.are.same({ upgrade = false }, Pawn.judge(2868, "wrist")) -- Pawn has read what is worn there: a real no
			p.items[2852] = { InvType = "INVTYPE_LEGS" } -- Pawn has read the worn legs
			assert.are.same({ upgrade = false }, Pawn.judge(2865, "legs"))
		end)

		it("is looked at once per run, and nothing is kept for the next run", function()
			local run = {}
			assert.is_nil(Pawn.judge(2865, "legs", run))
			assert.is_nil(Pawn.judge(2866, "legs", run))
			assert.are.equal(1, askedFor(LINK))
			p.items[2852] = { InvType = "INVTYPE_LEGS" }
			assert.is_nil(Pawn.judge(2865, "legs", run)) -- the same run keeps what it found
			assert.are.same({ upgrade = false }, Pawn.judge(2865, "legs", {})) -- a new run looks again
			assert.are.equal(2, askedFor(LINK))
		end)

		it("still takes a yes from Pawn", function()
			rawset(w.env, "PawnIsItemAnUpgrade", function() return { upgrade(0.2) } end)
			local v = Pawn.judge(2865, "legs")
			assert.is_true(v.upgrade)
			assert.are.near(20, v.percent, 1e-9)
			assert.are.equal(0, askedFor(LINK)) -- nothing to find out
		end)

		it("covers both slots of a group, and never an empty slot", function()
			local RING = "|cffffffff|Hitem:900050::::::::24:::::|h[Worn Ring]|h|r"
			p.items[900060] = { InvType = "INVTYPE_FINGER", upgrades = false } -- of no value: Pawn says nothing
			assert.are.same({ upgrade = false }, Pawn.judge(900060, "finger")) -- both ring slots are empty: a real no
			w.state.equipped[12] = { id = 900050, link = RING }
			assert.is_nil(Pawn.judge(900060, "finger")) -- the second ring slot holds one Pawn has no data for
			assert.are.equal(1, askedFor(RING))
		end)

		it("passes over a slot the game's link function raises on, and still looks at the other one", function()
			local RING = "|cffffffff|Hitem:900050::::::::24:::::|h[Worn Ring]|h|r"
			p.items[900060] = { InvType = "INVTYPE_FINGER" }
			w.state.equipped[11] = { id = 900051, link = "x" }
			w.state.equipped[12] = { id = 900050, link = RING } -- Pawn has no data for either ring
			rawset(w.env, "GetInventoryItemLink", function(_, slot)
				if slot == 11 then
					error("no link for this slot")
				end
				return RING
			end)
			assert.is_nil(Pawn.judge(900060, "finger"))
			assert.are.equal(1, askedFor(RING))
		end)

		it("a worn item whose link is hidden counts as one Pawn has no data for", function()
			p.items[2852] = { InvType = "INVTYPE_LEGS" }
			assert.are.same({ upgrade = false }, Pawn.judge(2865, "legs"))
			w.state.equipped[7].link = w:secret(LINK)
			assert.is_nil(Pawn.judge(2865, "legs"))
		end)

		it("without a slot group, an unknown one or the game's link function, Pawn's nothing is a no", function()
			assert.are.same({ upgrade = false }, Pawn.judge(2865))
			assert.are.same({ upgrade = false }, Pawn.judge(2865, "tabard"))
			assert.are.same({ upgrade = false }, Pawn.judge(2865, 7))
			rawset(w.env, "GetInventoryItemLink", function() error("no links today") end)
			assert.are.same({ upgrade = false }, Pawn.judge(2865, "legs"))
			rawset(w.env, "GetInventoryItemLink", nil)
			assert.are.same({ upgrade = false }, Pawn.judge(2865, "legs"))
		end)
	end)

	it("with no scale visible Pawn's nothing is no verdict: it returns nothing for every item then", function()
		local p = withLegs({
			scales = { { Name = "a", LocalizedName = "Warrior: fury", IsVisible = false } },
			items = { [2865] = { InvType = "INVTYPE_LEGS", upgrades = { upgrade(0.3, "a") } } },
		})
		assert.is_nil(Pawn.judge(2865, "legs"))
		assert.is_false(Pawn.canJudge())
		p.scales[1].IsVisible = true
		assert.is_true(Pawn.canJudge())
		assert.are.near(30, Pawn.judge(2865, "legs").percent, 1e-9)
		p.ready = false
		assert.is_false(Pawn.canJudge())
	end)

	it("an id that is not a whole positive number is never put to Pawn", function()
		local p = w:enablePawn()
		for _, id in ipairs({ "2865", 0, -3, 1.5, 0 / 0, math.huge, {}, true }) do
			assert.is_nil(Pawn.judge(id))
		end
		assert.is_nil(Pawn.judge(nil))
		assert.are.same({}, p.calls)
	end)
end)

describe("the GearQuest adapter", function()
	local w, GQ

	before_each(function()
		w = S.login()
		GQ = w.ns.Adapters.GearQuest
	end)

	local QUEST = { itemId = 6087, sourceType = "kind_quest", questName = "The Defias Brotherhood", zone = "Westfall" }

	it("absent: not available and no picks", function()
		assert.is_false(GQ.available())
		assert.are.same({}, GQ.picks("head", 3))
	end)

	it("its table without the addon being loaded is not used", function()
		local g = w:enableGearQuest({ slots = { Head = { QUEST } } })
		w.addons.GearQuestForever = nil
		assert.is_false(GQ.available())
		assert.are.same({}, GQ.picks("head", 3))
		assert.are.same({}, g.calls)
	end)

	it("a GearQuest that is not a table, or has no Data.GetTopUpgradesForSlot, is not available", function()
		w.addons.GearQuestForever = true
		for _, value in ipairs({ "GearQuest", 12, true, function() end, {}, { Data = "x" }, { Data = {} },
			{ Data = { GetTopUpgradesForSlot = "soon" } } }) do
			rawset(w.env, "GearQuest", value)
			assert.is_false(GQ.available())
			assert.are.same({}, GQ.picks("head", 3))
		end
		rawset(w.env, "GearQuest", setmetatable({}, { __index = function() error("no field for you") end }))
		assert.is_false(GQ.available())
		rawset(w.env, "GearQuest", w:secretTable({ Data = { GetTopUpgradesForSlot = function() return {} end } }))
		assert.is_false(GQ.available())
	end)

	it("an empty list is no picks", function()
		local g = w:enableGearQuest()
		assert.is_true(GQ.available())
		assert.are.same({}, GQ.picks("head", 3))
		assert.are.same({ { "GetTopUpgradesForSlot", "Head", 3 } }, g.calls)
	end)

	it("asks by GearQuest's slot name for each slot group, and not at all for a group it does not know", function()
		local g = w:enableGearQuest()
		for _, group in ipairs(GROUPS) do
			GQ.picks(group, 3)
		end
		local asked = {}
		for i, call in ipairs(g.calls) do
			asked[i] = call[2]
		end
		assert.are.same({ "Head", "Neck", "Shoulder", "Back", "Chest", "Wrist", "Hands", "Waist", "Legs", "Feet", "Finger",
			"Trinket", "MainHand", "SecondaryHand", "Ranged" }, asked)
		for _, group in ipairs({ "Head", "belt", "", 5, {} }) do
			assert.are.same({}, GQ.picks(group, 3))
		end
		assert.are.same({}, GQ.picks(nil, 3))
		assert.are.equal(#GROUPS, #g.calls)
	end)

	it("gives the id and where to get it, in GearQuest's rank order, at most `max`", function()
		local g = w:enableGearQuest({ slots = { Chest = {
			QUEST,
			{ itemId = 5191, sourceType = "kind_boss", npc = "Edwin VanCleef", zone = "The Deadmines" },
			{ itemId = 2870, sourceType = "kind_made", profession = "Blacksmithing" },
			{ itemId = 9999, sourceType = "kind_anywhere" },
		} } })
		assert.are.same({
			{ id = 6087, where = "From a quest: The Defias Brotherhood, Westfall" },
			{ id = 5191, where = "From a boss: Edwin VanCleef, The Deadmines" },
			{ id = 2870, where = "Made with: Blacksmithing" },
		}, GQ.picks("chest", 3))
		assert.are.same({ "GetTopUpgradesForSlot", "Chest", 3 }, g.calls[1])
		assert.are.equal(4, #GQ.picks("chest", 4))
		assert.are.equal("Found anywhere", GQ.picks("chest", 4)[4].where)
		assert.are.equal(1, #GQ.picks("chest", 1))
		for _, max in ipairs({ "3", 0, -1, 2.5, 0 / 0, {} }) do
			assert.are.equal(3, #GQ.picks("chest", max)) -- anything but a whole number from 1 to 10 means 3
		end
		assert.are.equal(3, #GQ.picks("chest"))
		g.calls = {}
		assert.are.equal(4, #GQ.picks("chest", 99))
		assert.are.same({ "GetTopUpgradesForSlot", "Chest", 10 }, g.calls[1])
	end)

	it("entries with missing fields: `where` holds what is there, an entry without a usable item id is left out",
		function()
			w:enableGearQuest({ slots = { Legs = {
				{ itemId = 1, sourceType = "kind_sold", zone = "Stormwind City" },
				{ itemId = 2, questName = "Red Silk Bandanas", zone = "Westfall" },
				{ itemId = 3, zone = "Duskwood" },
				{ itemId = 4 },
				{ itemId = 5, sourceType = "kind_unlisted", npc = "" }, -- a source type the labels do not know
				{ itemId = 12, sourceType = 5, questName = {}, npc = 7, profession = true, zone = 3 },
			}, Feet = {
				{ sourceType = "kind_quest", questName = "No item" },
				{ itemId = "6" }, { itemId = 7.5 }, { itemId = 0 }, { itemId = -8 }, "an entry", 11, false,
				{ itemId = 13, sourceType = "kind_sold" },
			} } })
			assert.are.same({
				{ id = 1, where = "Sold by, Stormwind City" },
				{ id = 2, where = "Red Silk Bandanas, Westfall" },
				{ id = 3, where = "Duskwood" },
				{ id = 4, where = "" },
				{ id = 5, where = "kind_unlisted" },
				{ id = 12, where = "" },
			}, GQ.picks("legs", 10))
			assert.are.same({ { id = 13, where = "Sold by" } }, GQ.picks("feet", 10))
		end)

	it("a function that raises, or a list of another shape, is no picks: never a Lua error", function()
		local g = w:enableGearQuest({ slots = { Head = { QUEST } } })
		for _, list in ipairs({
			function() error("gearquest exploded") end,
			function() return nil end,
			function() return "Head" end,
			function() return 4 end,
			function() return setmetatable({}, { __index = function() error("no entry for you") end }) end,
			function() return w:secret({}) end,
			function() return w:secretTable({ QUEST }) end,
		}) do
			g.slots.Head = list
			assert.are.same({}, GQ.picks("head", 3))
		end
		-- an entry that raises when read spoils the whole answer
		g.slots.Head = function()
			return { QUEST, setmetatable({}, { __index = function() error("no field for you") end }) }
		end
		assert.are.same({}, GQ.picks("head", 3))
		-- the label function raising, missing or answering with junk: the row stays, without a label
		g.slots.Head = { QUEST }
		for _, label in ipairs({ function() error("no label") end, function() return 5 end, function() return "" end,
			function() return w:secret("From a quest") end }) do
			g.labels.kind_quest = label
			assert.are.same({ { id = 6087, where = "The Defias Brotherhood, Westfall" } }, GQ.picks("head", 3))
		end
		rawset(w.env, "GearQuest", { Data = { GetTopUpgradesForSlot = function() return { QUEST } end } })
		assert.are.same({ { id = 6087, where = "The Defias Brotherhood, Westfall" } }, GQ.picks("head", 3))
	end)

	it("a secret value counts as nothing", function()
		local g = w:enableGearQuest({ slots = { Head = {
			{ itemId = w:secret(6087), sourceType = "kind_quest", questName = "Hidden id" },
			{ itemId = 5191, sourceType = w:secret("kind_boss"), npc = w:secret("Edwin VanCleef"), zone = "The Deadmines" },
			{ itemId = 2870, sourceType = "kind_made", profession = "Blacksmithing", zone = w:secret("Stormwind") },
		} } })
		assert.are.same({
			{ id = 5191, where = "The Deadmines" },
			{ id = 2870, where = "Made with: Blacksmithing" },
		}, GQ.picks("head", 3))
		assert.is_true(#g.calls > 0)
	end)

	it("reads two functions of GearQuest and writes nothing: no loading of class data, no window, no settings",
		function()
			local g = w:enableGearQuest({ slots = { Head = { QUEST }, Legs = { QUEST } } })
			assert.is_true(GQ.available())
			local head = GQ.picks("head", 3) -- a write to GearQuest, to its list or to an entry raises in the stub
			GQ.picks("legs", 3)
			local read = {}
			for key in pairs(g.read) do
				read[#read + 1] = key
			end
			table.sort(read)
			assert.are.same({ "GearQuest.Data", "GearQuest.Data.GetTopUpgradesForSlot", "GearQuest.GetSourceLabel" }, read)
			for _, call in ipairs(g.calls) do
				assert.is_true(call[1] == "GetTopUpgradesForSlot" or call[1] == "GetSourceLabel")
			end
			-- what comes back is ours: plain tables with an id and a text, nothing of GearQuest's
			assert.is_nil(getmetatable(head))
			assert.is_nil(getmetatable(head[1]))
			local keys = {}
			for k in pairs(head[1]) do
				keys[#keys + 1] = k
			end
			table.sort(keys)
			assert.are.same({ "id", "where" }, keys)
			assert.are.same({}, w.written.GearQuest and { "GearQuest" } or {})
		end)
end)

describe("the gear card in the game (11.4)", function()
	local w

	before_each(function()
		w = S.login() -- a level 24 warrior wearing only boots (3484), on data-mini
	end)

	local function card()
		assert.is_true(w.ns.Runner.run("gear_upgrade", {}))
		w:run(200)
		local c = w.ns.UI.Window.cards()[1]
		assert.is_true(w.ns.Cards.validate(c))
		return c
	end

	local function column(c, name, index)
		local t = c.sections[index or 1].table
		local at
		for i, col in ipairs(t.columns) do
			if col == name then
				at = i
			end
		end
		local out = {}
		for i, row in ipairs(t.rows) do
			out[i] = row[at]
		end
		return out
	end

	local function names(list)
		local out = {}
		for i, s in ipairs(list) do
			out[i] = s.name
		end
		return out
	end

	local seen, probe
	local function ctxOf()
		if probe ~= w then
			probe = w -- one registration per world
			S.tool(w, "ctx_probe", function(ctx)
				seen = ctx
				local c = w.ns.Cards.new(ctx, "whatnext", "Probe")
				c.sections[1] = { lines = w.ns.Json.array({ "done" }) }
				c.sources[1] = { name = "Test" }
				return c, {}
			end)
		end
		w.ns.Runner.run("ctx_probe", {})
		w:run(50)
		return seen
	end

	it("with neither addon: no ctx.gear, and the card of before", function()
		local c = card()
		assert.are.same({ "Slot", "Item", "Lvl", "Delta", "Where" }, c.sections[1].table.columns)
		assert.are.same({ "Bronze Warhammer", "Cruel Barb", "Cape of the Brotherhood", "Patterned Bronze Bracers",
			"Rough Bronze Leggings", "Copper Chain Vest", "Copper Chain Pants", "Copper Chain Belt",
			"Watcher's Mail Chest" }, column(c, "Item"))
		assert.are.same({ "Delta is the gain in weighted stat points over what you wear in that slot." },
			c.sections[1].lines)
		assert.are.equal("Warrior, melee, level 24", c.subtitle)
		assert.are.same({ "Client tables (wago.tools)", "ForeverDB (GPLv3)", "Character snapshot" }, names(c.sources))
		assert.is_nil(ctxOf().gear)
	end)

	it("hands the tool the hooks of the addons that are there", function()
		local p = w:enablePawn()
		local ctx = ctxOf()
		assert.are.equal("Pawn", ctx.gear.judge.name)
		assert.are.equal("Warrior: fury", ctx.gear.judge.scale)
		assert.are.equal(1, ctx.gear.judge.scales)
		w.state.equipped[7] = { id = 2852, link = "|cffffffff|Hitem:2852::::::::24:::::|h[Worn Legs]|h|r" }
		p.items[2852] = { InvType = "INVTYPE_LEGS" } -- legs are worn and Pawn has read them
		p.items[2865] = { InvType = "INVTYPE_LEGS", upgrades = { { ScaleName = "x", PercentUpgrade = 0.25 } } }
		assert.are.same({ upgrade = true, percent = 25 }, ctx.gear.judge.fn(2865, "legs")) -- the adapter's judge
		assert.is_nil(ctx.gear.picks)
		p.ready = false -- not ready: no judge, so the built-in weights rank the list
		assert.is_nil(ctxOf().gear)
		w:enableGearQuest()
		ctx = ctxOf()
		assert.is_nil(ctx.gear.judge)
		assert.are.equal("GearQuest", ctx.gear.picks.name)
		assert.are.equal(w.ns.Adapters.GearQuest.picks, ctx.gear.picks.fn)
		p.ready = true
		p.scales = {} -- no visible scale: Pawn cannot judge, so it is no judge
		ctx = ctxOf()
		assert.is_nil(ctx.gear.judge)
		assert.is_table(ctx.gear.picks)
		rawset(w.env, "PawnGetAllScalesEx", function() error("no scales today") end) -- nor when it cannot be asked
		assert.is_nil(ctxOf().gear.judge)
		rawset(w.env, "PawnGetAllScalesEx", function() return w.state.pawn.scales end)
		p.scales = { { Name = "a", LocalizedName = "Warrior: fury", IsVisible = true },
			{ Name = "b", LocalizedName = "Warrior: arms", IsVisible = true } }
		ctx = ctxOf() -- two visible scales: their number, and no name
		assert.is_nil(ctx.gear.judge.scale)
		assert.are.equal(2, ctx.gear.judge.scales)
	end)

	it("with Pawn and GearQuest: Pawn's percentages rank the rows, GearQuest's picks join them", function()
		local function up(fraction, scale)
			return { ScaleName = scale or "a", LocalizedScaleName = scale or "a", PercentUpgrade = fraction }
		end
		-- Beside the boots the character holds a two-hand weapon and wears legs and a chest piece. This addon has no
		-- record of the three (they score 0, with a warning); Pawn has read them, so its percentages for those slots
		-- are comparisons with something worn. The wrist is empty: Pawn's answer there is its 100.
		for slot, id in pairs({ [16] = 900101, [7] = 900102, [5] = 900103 }) do
			w.state.equipped[slot] = { id = id, link = "|cffffffff|Hitem:" .. id .. "::::::::24:::::|h[Worn " .. id .. "]|h|r" }
		end
		local p = w:enablePawn({
			scales = {
				{ Name = "a", LocalizedName = "Warrior: fury", IsVisible = true, IsProvider = true },
				{ Name = "b", LocalizedName = "Warrior: arms", IsVisible = true, IsProvider = true },
			},
			items = {
				[900101] = { InvType = "INVTYPE_2HWEAPON" }, [900102] = { InvType = "INVTYPE_LEGS" },
				[900103] = { InvType = "INVTYPE_CHEST" },
				[7956] = { InvType = "INVTYPE_2HWEAPON", upgrades = { up(0.42) } },
				[5191] = { InvType = "INVTYPE_WEAPON", upgrades = { up(0.18) } },
				[2849] = { InvType = "INVTYPE_WEAPON" }, -- no upgrade
				[2868] = { InvType = "INVTYPE_WRIST" }, -- nothing worn there
				[2865] = { InvType = "INVTYPE_LEGS", upgrades = { up(0.12, "b"), up(0.3) } },
				[2852] = { InvType = "INVTYPE_LEGS" }, -- no upgrade
				[3471] = { InvType = "INVTYPE_CHEST", upgrades = { up(0.05) } },
				[900001] = { InvType = "INVTYPE_2HWEAPON", upgrades = { up(0.6) } },
				[900003] = { InvType = "INVTYPE_TRINKET", upgrades = { up(0.9) } },
				-- 5193, 2851, 263410, 1270 and 900002: the client has not cached them
			},
		})
		local g = w:enableGearQuest({ slots = {
			MainHand = {
				{ itemId = 7956, sourceType = "kind_made", profession = "Blacksmithing" },
				{ itemId = 900001, sourceType = "kind_quest", questName = "The Defias Brotherhood", zone = "Westfall" },
			},
			Back = { { itemId = 1270, sourceType = "kind_sold", npc = "Some Tailor", zone = "Stormwind City" } },
			Feet = { { itemId = 3484, sourceType = "kind_made", profession = "Blacksmithing" } }, -- worn
			Head = { { itemId = 900002, sourceType = "kind_anywhere" } },
			Trinket = { { itemId = 900003, sourceType = "kind_quest", questName = "A Trinket Quest", zone = "Duskwood" } },
		} })

		local c = card()
		assert.are.equal("Gear upgrades", c.title)
		assert.are.equal("Warrior, melee, level 24, scored by Pawn (2 scales)", c.subtitle)
		assert.are.same({ "Slot", "Item", "Lvl", "Gain", "Where", "Listed by" }, c.sections[1].table.columns)
		assert.are.same({ "Patterned Bronze Bracers", "item 900001", "Bronze Warhammer", "Rough Bronze Leggings",
			"Copper Chain Vest", "Cape of the Brotherhood", "Copper Chain Belt", "Watcher's Mail Chest",
			"Finely Woven Cloak" }, column(c, "Item"))
		assert.are.same({ "large", "+60%", "+42%", "+30%", "+5%", "~+6.5", "~+1.2", "~+0.7", "~+0.2" },
			column(c, "Gain"))
		assert.are.same({ "wrist", "mainhand", "mainhand", "legs", "chest", "back", "waist", "chest", "back" },
			column(c, "Slot"))
		assert.are.same({ "20", "?", "20", "16", "5", "19", "6", "1", "10" }, column(c, "Lvl"))
		assert.are.same({ "Oracle", "GearQuest", "both", "Oracle", "Oracle", "Oracle", "Oracle", "Oracle",
			"GearQuest" }, column(c, "Listed by"))
		local where = column(c, "Where")
		assert.are.equal("Craft Blacksmithing: Patterned Bronze Bracers, yellow 125", where[1])
		assert.are.equal("From a quest: The Defias Brotherhood, Westfall", where[2])
		assert.are.equal("Craft Blacksmithing: Bronze Warhammer, yellow 155", where[3])
		assert.are.equal("Drop Edwin VanCleef, 30% (Deadmines)", where[6])
		assert.are.equal("Sold by: Some Tailor, Stormwind City", where[9])
		assert.are.same({
			"Gain is the largest upgrade percentage Pawn (2 scales) gives over what you wear.",
			"large: Pawn gives no number, as for a slot with nothing in it.",
			"Rows with ~ are this addon's estimate: Pawn gave no verdict for those items.",
			"GearQuest's top picks per slot are included.",
		}, c.sections[1].lines)

		assert.are.equal("GearQuest also lists", c.sections[2].heading)
		assert.are.same({ "Neither this addon nor Pawn could score these items." }, c.sections[2].lines)
		assert.are.same({
			{ "head", "item 900002", "Found anywhere" },
			{ "trinket", "item 900003", "From a quest: A Trinket Quest, Duskwood" },
		}, c.sections[2].table.rows)
		assert.are.equal("Coverage", c.sections[3].heading)
		assert.are.equal("GearQuest's picks follow its own data and rules.", c.sections[3].lines[2])
		assert.are.same({ "Client tables (wago.tools)", "ForeverDB (GPLv3)", "Character snapshot", "Pawn",
			"GearQuest Forever" }, names(c.sources))
		assert.is_true(S.contains(c.warnings, "Stat weights are approximate (not measured for Forever)."))
		assert.is_nil(c.refs[2].quality) -- item 900001: its quality is not known here
		assert.are.same({ type = "item", id = 900001, name = "item 900001" }, c.refs[2])

		-- the window drew it
		assert.is_true(w.ns.UI.Window.isShown())
		assert.is_true(w:hasText("Warrior, melee, level 24, scored by Pawn (2 scales)"))
		assert.is_true(w:hasText("large"))
		assert.is_false(w:hasText("Warrior: fury")) -- with two scales visible the card names neither
		assert.is_true(w:hasText("+60%"))
		assert.is_true(w:hasText("GearQuest also lists"))

		-- what the two addons were asked: Pawn about each row once and never about a trinket, GearQuest for 3 per slot
		local asked = {}
		for _, call in ipairs(p.calls) do
			if call[1] == "PawnGetItemData" then
				assert.is_nil(asked[call[2]], "asked twice: " .. call[2])
				asked[call[2]] = true
			end
		end
		assert.is_true(asked["item:900001"])
		assert.is_true(asked["item:1270"])
		assert.is_nil(asked["item:900003"])
		assert.is_nil(asked["item:3484"])
		local slots = 0
		for _, call in ipairs(g.calls) do
			if call[1] == "GetTopUpgradesForSlot" then
				slots = slots + 1
				assert.are.equal(3, call[3])
			end
		end
		assert.are.equal(15, slots)

		-- nothing of either addon is stored: not in the saved variables, not in a snapshot
		local saved = w.ns.Json.encode(S.db(w))
		for _, needle in ipairs({ "900001", "Defias", "Warrior: fury", "Pawn", "GearQuest" }) do
			assert.is_nil(saved:find(needle, 1, true), needle)
		end
		assert.is_nil(w.ns.Json.encode(w.ns.Snapshot.build({})):find("Pawn", 1, true))
	end)

	it("with GearQuest loaded but its class data not yet: the card says how to get the picks", function()
		w:enableGearQuest()
		local c = card()
		assert.are.same({ "Slot", "Item", "Lvl", "Delta", "Where" }, c.sections[1].table.columns)
		assert.are.equal("GearQuest gave no picks; open its window once so it loads your class.", c.sections[1].lines[2])
	end)

	it("with Pawn showing no scale: the card of a player without Pawn, and the help card says why", function()
		local without = card()
		local items = {}
		for _, id in ipairs({ 7956, 5191, 5193, 2868, 2865, 2851, 3471 }) do
			items[id] = { InvType = "INVTYPE_LEGS" } -- cached: Pawn answers, and with no scale it answers nothing
		end
		w:enablePawn({ scales = { { Name = "a", LocalizedName = "Warrior: fury", IsVisible = false } }, items = items })
		local c = card()
		assert.are.equal("Warrior, melee, level 24", c.subtitle)
		assert.are.same(without.sections, c.sections)
		assert.are.same(without.warnings, c.warnings)
		assert.are.same(names(without.sources), names(c.sources))
		assert.is_true(#c.sections[1].table.rows > 0)
		assert.are.same({}, w.state.pawn.calls) -- Pawn was not asked about any item
		w:slash("help")
		assert.is_true(w:hasText("Pawn: found, no scale shown. GearQuest: not found."))
	end)

	it("a slot where Pawn has no data for the worn item keeps its rows, marked ~; found out once per card",
		function()
			local LINK = "|cffffffff|Hitem:2852::::::::24:::::|h[Copper Chain Pants]|h|r"
			w.state.equipped[7] = { id = 2852, link = LINK }
			local p = w:enablePawn({ items = { [2865] = { InvType = "INVTYPE_LEGS" }, [2866] = { InvType = "INVTYPE_LEGS" },
				[7956] = { InvType = "INVTYPE_2HWEAPON" } } })
			local function askedForWorn()
				local n = 0
				for _, call in ipairs(p.calls) do
					if call[1] == "PawnGetItemData" and call[2] == LINK then
						n = n + 1
					end
				end
				return n
			end
			local c = card()
			local items, gains = column(c, "Item"), column(c, "Gain")
			local at, hammer
			for i, name in ipairs(items) do
				if name == "Rough Bronze Leggings" then
					at = i
				elseif name == "Bronze Warhammer" then
					hammer = i
				end
			end
			assert.are.equal("~+1.6", gains[at])
			assert.are.equal("large", gains[hammer]) -- nothing in the main hand: Pawn calls it an upgrade without a size
			assert.is_true(S.contains(c.sections[1].lines,
				"Rows with ~ are this addon's estimate: Pawn gave no verdict for those items."))
			assert.are.equal(1, askedForWorn())
			card()
			assert.are.equal(2, askedForWorn()) -- the next card finds out again: nothing is kept
			p.items[2852] = { InvType = "INVTYPE_LEGS" } -- Pawn has read the worn legs: its no counts now
			c = card()
			for _, name in ipairs(column(c, "Item")) do
				assert.are_not.equal("Rough Bronze Leggings", name)
			end
		end)

	it("an addon that raises on every call leaves the built-in card", function()
		w:enablePawn()
		w:enableGearQuest()
		for _, name in ipairs({ "PawnGetItemData", "PawnIsItemAnUpgrade" }) do
			rawset(w.env, name, function() error(name .. " exploded") end)
		end
		for _, slot in ipairs({ "Head", "MainHand", "Back", "Legs" }) do
			w.state.gearquest.slots[slot] = function() error("gearquest exploded") end
		end
		local c = card()
		assert.are.equal("gear", c.kind)
		assert.are.same({ "~+53.3", "~+53.1", "~+6.5", "~+4.5", "~+3.2", "~+2.5", "~+1.6", "~+1.2", "~+0.7" },
			column(c, "Gain"))
	end)

	it("/oracle help reports Pawn and GearQuest beside Auctionator and TomTom", function()
		w:slash("help")
		assert.is_true(w:hasText("Auctionator: not found. TomTom: not found. Pawn: not found. GearQuest: not found."))
		w:enablePawn()
		w:enableGearQuest()
		w:slash("help")
		assert.is_true(w:hasText("Auctionator: not found. TomTom: not found. Pawn: found. GearQuest: found."))
		w.state.pawn.ready = false
		w:slash("help")
		assert.is_true(w:hasText("Pawn: not found. GearQuest: found."))
		w.state.pawn.ready = true
		w.state.pawn.scales = { { Name = "a", LocalizedName = "Warrior: fury", IsVisible = false } }
		w:slash("help")
		assert.is_true(w:hasText("Pawn: found, no scale shown. GearQuest: found."))
	end)
end)
