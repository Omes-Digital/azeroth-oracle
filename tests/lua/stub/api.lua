-- Game API stub for the Game specs (unit E): the character, bags, quests, profession window, trainer and
-- merchant calls the addon makes. Every function reads `world.state` when it is called, so a spec changes the
-- character by editing `world.state` and may put `world:secret(value)` anywhere in it.
--
-- Names and shapes come from Blizzard_APIDocumentationGenerated and from the Blizzard UI files that call the
-- undocumented globals (see docs/preflight/01-client-core.md and 02-ah-tradeskill.md). Legacy globals this client
-- lacks (GetItemInfo, IsAddOnLoaded, GetAddOnMetadata, ...) are deliberately NOT defined: reading one raises.

local M = {}

function M.defaultState(world)
	return {
		combat = false,
		-- character
		name = "Testchar", realm = "Synthetic", className = "Warrior", class = "WARRIOR", classId = 1,
		race = "Human", raceId = 1, faction = "Alliance", level = 24, money = 154321,
		version = "1.60.1", build = "70959", interface = 16001, locale = "enUS",
		mapId = 1453, mapName = "Stormwind City", zoneText = "Stormwind City",
		professions = { { name = "Blacksmithing", skill = 95, max = 150, skillLine = 164 } },
		bags = {
			[0] = { [1] = { itemID = 2835, stackCount = 7 }, [3] = { itemID = 2841, stackCount = 3 } },
			[1] = { [2] = { itemID = 2835, stackCount = 5 } },
		},
		equipped = { [8] = { id = 3484, link = "|cffffffff|Hitem:3484::::::::24:::::|h[Green Iron Boots]|h|r" } },
		quests = {
			{ questID = 93089, title = "What Comes Next", level = 13, isHeader = false, isHidden = false },
			{ title = "Elwynn Forest", isHeader = true },
			{ questID = 7, title = "Hidden", level = 1, isHeader = false, isHidden = true },
		},
		completeQuests = { [93089] = false },
		completed = { 6, 4 },
		knownSpells = { [6673] = true, [100] = true },
		-- profession window (C_TradeSkillUI)
		trade = {
			ready = true, changing = false, linked = false, guild = false, npc = false,
			base = { professionID = 164, professionName = "Blacksmithing", skillLevel = 95, maxSkillLevel = 150 },
			recipeIds = { 2661, 2660 },
			recipes = {
				[2660] = { recipeID = 2660, learned = true, relativeDifficulty = 3, maxTrivialLevel = 55, numSkillUps = 1 },
				[2661] = { recipeID = 2661, learned = true, relativeDifficulty = 1, maxTrivialLevel = 110, numSkillUps = 1 },
			},
			showLearned = true, onlyMakeable = false, onlySkillUp = false,
		},
		-- trainer window
		trainer = {
			isTradeskill = true,
			stepIndex = nil,
			filters = { available = true, unavailable = true, used = true },
			services = {
				{ name = "Copper Chain Belt", state = "available", levelReq = 1, sub = "", skillName = "Blacksmithing",
					skillRank = 30, cost = 100, line = "Blacksmithing" },
				{ name = "Rough Sharpening Stone", state = "used", levelReq = 1, sub = "", skillName = "Blacksmithing",
					skillRank = 1, cost = 0, line = "Blacksmithing" },
			},
			tooltips = {},
		},
		-- merchant window
		merchant = {
			items = {
				{ id = 2835, name = "Rough Stone", price = 100, stack = 1 },
				{ id = 2880, name = "Weak Flux", price = 500, stack = 10 },
				{ id = 12345, name = "Token item", price = 0, stack = 1, extended = true },
			},
		},
		cursor = { 0, 0 },
		-- the world map and the player's own waypoint. `canSet`: true, false, or a set of uiMapIDs that take a
		-- waypoint; `waypoint`: the last point SetUserWaypoint took; `open`: the uiMapID OpenWorldMap was last given
		map = { canSet = true, waypoint = nil, tracked = false, open = nil },
	}
end

function M.install(world)
	local env, state = world.env, world.state
	local function def(name, fn) rawset(env, name, fn) end
	local function ns(name, fields) rawset(env, name, fields) end

	-- secret values: opaque, every operation raises (the client's behaviour for a secret in tainted code)
	local secrets = setmetatable({}, { __mode = "k" })
	local secretMt = {}
	local function boom() error("attempt to use a secret value", 2) end
	for _, k in ipairs({ "__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm", "__concat", "__len", "__lt",
		"__le", "__tostring", "__call", "__index", "__newindex" }) do
		secretMt[k] = boom
	end
	-- secretMt.__eq is left out: equality on two different tables never calls it, and rawequal is fine
	function world:secret(value)
		local s = setmetatable({ _hidden = value }, secretMt)
		secrets[s] = true
		return s
	end
	local secretTables = setmetatable({}, { __mode = "k" })
	function world:secretTable(t)
		secretTables[t] = true
		return t
	end
	def("issecretvalue", function(v) return secrets[v] == true end)
	def("issecrettable", function(t) return secretTables[t] == true or secrets[t] == true end)

	def("InCombatLockdown", function() return state.combat end)
	def("GetBuildInfo", function() return state.version, state.build, "Nov 20 2026", state.interface end)
	def("GetLocale", function() return state.locale end)
	def("UnitName", function() return state.name, state.surname end)
	def("GetNormalizedRealmName", function() return state.realm end)
	def("GetRealmName", function() return state.realm end)
	def("UnitClass", function() return state.className, state.class, state.classId end)
	def("UnitRace", function() return state.race, state.race, state.raceId end)
	def("UnitFactionGroup", function() return state.faction, state.faction end)
	def("UnitLevel", function() return state.level end)
	def("GetMoney", function() return state.money end)
	def("GetRealZoneText", function() return state.zoneText end)
	def("GetCursorPosition", function() return state.cursor[1], state.cursor[2] end)
	rawset(env, "NUM_TOTAL_EQUIPPED_BAG_SLOTS", 5)
	rawset(env, "Enum", {
		TooltipDataType = { Item = 0, Spell = 1 },
		-- AuctionHouseEnumsDocumentation.lua (build 70959)
		AuctionHouseSortOrder = { Price = 0, Name = 1, Level = 2, Bid = 3, Buyout = 4, TimeRemaining = 5 },
	})

	-- world.mapCalls: every map, waypoint and OpenMap call in the order it was made, as { name, ... }
	world.mapCalls = {}
	local function mapCall(name, ...)
		world.mapCalls[#world.mapCalls + 1] = { name, ... }
	end
	ns("C_Map", {
		GetBestMapForUnit = function() return state.mapId end,
		-- Blizzard_APIDocumentationGenerated/MapDocumentation.lua (uiMapID -> info, nothing for an id that is no
		-- uiMap). The player's own map answers by state.mapName; state.map.missing[id] makes an id unknown.
		GetMapInfo = function(uiMapID)
			if uiMapID ~= nil and state.map.missing and state.map.missing[uiMapID] then return nil end
			if uiMapID == nil or uiMapID == state.mapId then
				if state.mapName then return { mapID = state.mapId, name = state.mapName } end
				return nil
			end
			return { mapID = uiMapID, name = "Map " .. tostring(uiMapID) }
		end,
		-- Blizzard_APIDocumentationGenerated/MapDocumentation.lua:563 (uiMapID -> hasArt). A uiMap can be known
		-- and have no art: Blizzard walks up to the parent then, before it puts the world map on a map
		-- (Blizzard_FrameXMLUtil/Mainline/MapUtil.lua:75-86). state.map.artless[id] makes a known map one without
		-- art; an id that is no uiMap has none either.
		MapHasArt = function(uiMapID)
			if state.map.missing and state.map.missing[uiMapID] then return false end
			return not (state.map.artless and state.map.artless[uiMapID])
		end,
		-- Blizzard_APIDocumentationGenerated/MapDocumentation.lua:11 (uiMapID -> canSet); Blizzard asks it before
		-- every SetUserWaypoint (Blizzard_SharedMapDataProviders/WaypointLocationDataProvider.lua:91, 222)
		CanSetUserWaypointOnMap = function(uiMapID)
			mapCall("CanSetUserWaypointOnMap", uiMapID)
			local can = state.map.canSet
			if type(can) == "table" then
				return can[uiMapID] == true
			end
			return can == true
		end,
		-- Blizzard_APIDocumentationGenerated/MapDocumentation.lua:599 (point UiMapPoint -> wasSet). The stub
		-- raises for a map that takes no waypoint: the addon must ask CanSetUserWaypointOnMap first.
		SetUserWaypoint = function(point)
			mapCall("SetUserWaypoint", point)
			assert(type(point) == "table" and type(point.uiMapID) == "number" and type(point.position) == "table",
				"stub: SetUserWaypoint takes a UiMapPoint")
			local can = state.map.canSet
			if not (can == true or (type(can) == "table" and can[point.uiMapID] == true)) then
				error("stub: SetUserWaypoint on a map that takes no waypoint", 2)
			end
			state.map.waypoint = point
			return true
		end,
	})
	-- Blizzard_ObjectAPI/Mainline/UiMapPoint.lua:1 and :3 (CreateFromCoordinates(mapID, x, y, z); the client
	-- makes `position` with CreateVector2D, here it is a plain { x, y })
	rawset(env, "UiMapPoint", {
		CreateFromCoordinates = function(mapID, x, y, z)
			return { uiMapID = mapID, position = { x = x, y = y }, z = z }
		end,
	})
	-- Blizzard_APIDocumentationGenerated/SuperTrackManagerDocumentation.lua:169 (superTracked bool); called with
	-- true at Blizzard_UIPanels_Game/Mainline/QuestMapFrame.lua:2449
	ns("C_SuperTrack", {
		SetSuperTrackedUserWaypoint = function(superTracked)
			mapCall("SetSuperTrackedUserWaypoint", superTracked)
			state.map.tracked = superTracked
		end,
	})
	-- Blizzard_WorldMap/Blizzard_WorldMap.lua:1417 (OpenWorldMap(mapID): shows the world map on that uiMap)
	-- For an id that is no uiMap, or a uiMap without art, the client shows the frame and then raises inside the
	-- map canvas (Blizzard_MapCanvas/MapCanvas_ScrollContainerMixin.lua:470, 486-487: CreateZoomLevels indexes
	-- the first of GetMapArtLayers, which may return nothing, MapDocumentation.lua:152-154).
	def("OpenWorldMap", function(mapID)
		mapCall("OpenWorldMap", mapID)
		state.map.open = mapID
		if (state.map.missing and state.map.missing[mapID]) or (state.map.artless and state.map.artless[mapID]) then
			error("stub: the map canvas raised for a map it has no art for", 2)
		end
	end)

	-- A fake of OpenMap's global table for a spec to install (third-party, MIT; the names and shapes are those of
	-- its docs/api.md, nothing is copied from it): major, version, IsStitched(), WorldFromMap(uiMapID, x, y) ->
	-- u, v or nil, ShowWorld(u, v [, zoom]) -> false when the stitched map is not showing, GetView(). As the real
	-- one, every function answers nil or false until the world map has been opened.
	--   local om = w:installOpenMap{ major = 1, stitched = true }
	--   om.stitched = false            -- Blizzard's own map is showing
	--   om.world = false               -- WorldFromMap answers nil (a map outside the stitched world)
	--   om.raise.ShowWorld = true      -- that function raises
	--   om.view                        -- { u, v, zoom, n = number of arguments } of the last ShowWorld that ran
	function world:installOpenMap(opts)
		opts = opts or {}
		local om = { stitched = opts.stitched ~= false, world = nil, raise = {}, view = nil }
		local function entered(name, ...)
			mapCall("OpenMapAPI." .. name, ...)
			if om.raise[name] then
				error("stub: OpenMapAPI." .. name .. " raised", 0)
			end
			return om.stitched and state.map.open ~= nil
		end
		om.api = {
			major = opts.major or 1,
			version = 4,
			IsStitched = function() return entered("IsStitched") end,
			WorldFromMap = function(uiMapID, x, y)
				if not entered("WorldFromMap", uiMapID, x, y) or om.world == false then
					return nil
				end
				return 0.25 + x / 10, 0.5 + y / 10
			end,
			ShowWorld = function(...)
				if not entered("ShowWorld", ...) then
					return false
				end
				local u, v, zoom = ...
				om.view = { u = u, v = v, zoom = zoom, n = select("#", ...) }
				return true
			end,
			GetView = function()
				if entered("GetView") and om.view then
					return om.view.u, om.view.v, om.view.zoom or 1
				end
			end,
		}
		rawset(env, "OpenMapAPI", om.api)
		self.addons.OpenMap = true
		return om
	end

	-- professions: indices 1..n, the legacy globals Blizzard's own camelot code calls
	def("GetProfessions", function()
		local out = {}
		for i = 1, 6 do
			out[i] = state.professions[i] and i or nil
		end
		return out[1], out[2], out[3], out[4], out[5], out[6]
	end)
	def("GetProfessionInfo", function(i)
		local p = state.professions[i]
		if not p then
			return nil
		end
		return p.name, "texture", p.skill, p.max, 0, 0, p.skillLine, 0, nil, 0, p.name
	end)

	ns("C_Container", {
		GetContainerNumSlots = function(bag)
			local b = state.bags[bag]
			if not b then
				return 0
			end
			local max = 0
			for slot in pairs(b) do
				if slot > max then
					max = slot
				end
			end
			return max + 2
		end,
		GetContainerItemInfo = function(bag, slot)
			local b = state.bags[bag]
			return b and b[slot] or nil
		end,
	})
	def("GetInventoryItemID", function(_, slot)
		local e = state.equipped[slot]
		return e and e.id or nil
	end)
	def("GetInventoryItemLink", function(_, slot)
		local e = state.equipped[slot]
		return e and e.link or nil
	end)

	ns("C_QuestLog", {
		GetNumQuestLogEntries = function() return #state.quests, #state.quests end,
		GetInfo = function(i) return state.quests[i] end,
		IsComplete = function(id) return state.completeQuests[id] == true end,
		GetAllCompletedQuestIDs = function() return state.completed end,
		-- QuestLogDocumentation.lua:916 and :931 (build 71037). state.accountCompleted = { [questId] = true } holds
		-- what another character of the account finished; a quest this character finished counts for the account too.
		IsQuestFlaggedCompleted = function(id)
			state.questFlagCalls = (state.questFlagCalls or 0) + 1
			for _, done in ipairs(state.completed) do
				if done == id then
					return true
				end
			end
			return false
		end,
		IsQuestFlaggedCompletedOnAccount = function(id)
			state.questFlagCalls = (state.questFlagCalls or 0) + 1
			if (state.accountCompleted or {})[id] ~= nil then
				return state.accountCompleted[id]
			end
			for _, done in ipairs(state.completed) do
				if done == id then
					return true
				end
			end
			return false
		end,
	})

	ns("C_SpellBook", { IsSpellKnown = function(id) return state.knownSpells[id] == true end })

	-- icons (ItemDocumentation.lua:611, SpellDocumentation.lua:595): file ids from state.icons, nil when unknown
	state.icons = state.icons or { item = { [2841] = 133217 }, spell = { [2660] = 136241 } }
	-- links (ItemDocumentation.lua:626, SpellDocumentation.lua:449): the client's own link for an id, nothing while
	-- it has no record of it
	state.links = state.links or {
		item = { [2841] = "|cffffffff|Hitem:2841::::::::24:::::|h[Bronze Bar]|h|r" },
		spell = { [2660] = "|cff71d5ff|Hspell:2660:0|h[Smelt Bronze]|h|r" },
	}
	ns("C_Item", {
		GetItemIconByID = function(id) return state.icons.item[id] end,
		GetItemInfo = function(id)
			local link = state.links.item[id]
			if link then
				return link:match("%[(.-)%]"), link, 1
			end
		end,
	})
	ns("C_Spell", {
		GetSpellTexture = function(id) return state.icons.spell[id] end,
		GetSpellLink = function(id) return state.links.spell[id] end,
	})
	-- Blizzard_Colors/Mainline/ColorManager.lua:20-23
	rawset(env, "ITEM_QUALITY_COLORS", {
		[0] = { hex = "|cff9d9d9d" }, [1] = { hex = "|cffffffff" }, [2] = { hex = "|cff1eff00" },
		[3] = { hex = "|cff0070dd" }, [4] = { hex = "|cffa335ee" }, [5] = { hex = "|cffff8000" },
	})

	-- GameTooltip, as Blizzard's Forever code calls it (FriendsFrame.lua:420-422, 1021; PaperDollFrame.lua:1478;
	-- GuildRewards.lua:105 SetHyperlink). world.tooltip records what the player would see.
	world.tooltip = { shown = false, lines = {} }
	local tip = world.tooltip
	rawset(env, "GameTooltip", {
		SetOwner = function(_, owner, anchor) tip.owner, tip.anchor, tip.lines, tip.link = owner, anchor, {}, nil end,
		SetText = function(_, text) tip.lines = { text } end,
		AddLine = function(_, text) tip.lines[#tip.lines + 1] = text end,
		SetHyperlink = function(_, link) tip.link = link end,
		GetOwner = function() return tip.owner end, -- Blizzard_Menu/MenuUtil.lua:109
		Show = function() tip.shown = true end,
		Hide = function() tip.shown = false end,
	})
	-- Blizzard_UIPanels_Game/Mainline/ItemRef.lua:6: the chat link handler (shift-click inserts the link)
	world.itemRefs = {}
	def("SetItemRef", function(link, text, button) world.itemRefs[#world.itemRefs + 1] = { link, text, button } end)

	-- profession window
	local function t() return state.trade end
	ns("C_TradeSkillUI", {
		IsTradeSkillReady = function() return t().ready end,
		IsDataSourceChanging = function() return t().changing end,
		IsTradeSkillLinked = function() return t().linked end,
		IsTradeSkillGuild = function() return t().guild end,
		IsNPCCrafting = function() return t().npc end,
		GetBaseProfessionInfo = function() return t().base end,
		GetFilteredRecipeIDs = function() return t().recipeIds end,
		GetRecipeInfo = function(id) return t().recipes[id] end,
		GetShowLearned = function() return t().showLearned end,
		GetOnlyShowMakeableRecipes = function() return t().onlyMakeable end,
		GetOnlyShowSkillUpRecipes = function() return t().onlySkillUp end,
	})

	-- trainer (undocumented globals used by Blizzard_TrainerUI) and the documented tooltip route
	local function tr() return state.trainer end
	def("IsTradeskillTrainer", function() return tr().isTradeskill end)
	def("GetNumTrainerServices", function() return #tr().services end)
	def("GetTrainerServiceStepIndex", function() return tr().stepIndex end)
	def("GetTrainerServiceInfo", function(i)
		local s = tr().services[i]
		return s.name, s.state, "texture", s.levelReq, s.sub, ""
	end)
	def("GetTrainerServiceSkillReq", function(i)
		local s = tr().services[i]
		return s.skillName, s.skillRank, true
	end)
	def("GetTrainerServiceCost", function(i) return tr().services[i].cost, true end)
	def("GetTrainerServiceSkillLine", function(i) return tr().services[i].line end)
	def("GetTrainerServiceTypeFilter", function(which) return tr().filters[which] end)
	ns("C_TooltipInfo", { GetTrainerService = function(i) return tr().tooltips[i] end })

	-- merchant
	local function m() return state.merchant end
	def("GetMerchantNumItems", function() return #m().items end)
	def("GetMerchantItemID", function(i) return m().items[i].id end)
	def("GetMerchantItemLink", function(i) return "|cffffffff|Hitem:" .. m().items[i].id .. "::::::::|h[x]|h|r" end)
	ns("C_MerchantFrame", {
		GetItemInfo = function(i)
			local it = m().items[i]
			return { name = it.name, price = it.price, stackCount = it.stack, hasExtendedCost = it.extended or false }
		end,
	})

	-- Two other gear addons, off by default: state.pawn and state.gearquest are nil, their globals do not exist and
	-- C_AddOns does not list them. world:enablePawn(model) and world:enableGearQuest(model) turn one on. The names
	-- and shapes are those read from the addons' own files (docs/preflight/04-addon-apis.md 4.2 and 4.5); nothing of
	-- either addon is copied here.

	-- Pawn: plain global functions. model = { ready = true, scales = { { Name, LocalizedName, IsVisible, IsProvider },
	-- ... } (visible first, as PawnGetAllScalesEx sorts them), items = { [itemId] = { InvType = "INVTYPE_LEGS",
	-- upgrades = { { ScaleName, LocalizedScaleName, PercentUpgrade, ExistingItemLink }, ... } or nil } } }. An item
	-- that is not in `items` is one the client has not cached: PawnGetItemData returns nothing for it.
	-- PawnIsItemAnUpgrade returns nothing, as the real one does, for a trinket, while an item worn in the candidate's
	-- inventory slot is not in `items`, and when no scale is visible; an entry of a hidden scale is left out.
	-- When a slot the item could go in is empty, the answer is Pawn's own for that: an entry with PercentUpgrade
	-- 100 per visible scale (Pawn calls anything of value an upgrade there, without a size), whatever the model
	-- says. `upgrades` is the answer a spec scripts for the comparison with what is worn; without it the answer is
	-- nothing, Pawn's "no upgrade". `upgrades = false` is an item of no value to any scale: nothing, even for an
	-- empty slot.
	-- state.pawn.calls records every call.
	local PAWN_SLOTS = { -- InvType -> the inventory slots Pawn compares with (dual wield is not modelled)
		INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 },
		INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 },
		INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16 },
		INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 },
		INVTYPE_SHIELD = { 17 }, INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 },
		INVTYPE_THROWN = { 18 },
	}
	function world:enablePawn(model)
		local p = model or {}
		state.pawn = p
		if p.ready == nil then
			p.ready = true
		end
		p.scales = p.scales or {
			{ Name = "\"Classic\":WarriorFury", LocalizedName = "Warrior: fury", IsVisible = true, IsProvider = true },
		}
		p.items = p.items or {}
		p.calls = {}
		world.addons.Pawn = true
		def("PawnIsReady", function() return state.pawn.ready end)
		def("PawnGetItemData", function(link)
			p.calls[#p.calls + 1] = { "PawnGetItemData", link }
			local id = type(link) == "string" and tonumber(link:match("item:(%d+)")) -- "item:<id>" or a hyperlink
			local rec = id and state.pawn.items[id]
			if not rec then
				return
			end
			rec.item = rec.item or { ID = id, Link = link, InvType = rec.InvType }
			return rec.item
		end)
		def("PawnIsItemAnUpgrade", function(item)
			p.calls[#p.calls + 1] = { "PawnIsItemAnUpgrade", item }
			-- Pawn prints an error for anything but its own item table; the stub raises so that a spec notices
			assert(type(item) == "table" and state.pawn.items[item.ID] and state.pawn.items[item.ID].item == item,
				"stub: PawnIsItemAnUpgrade needs the table PawnGetItemData returned")
			if item.InvType == "INVTYPE_TRINKET" then
				return nil -- Pawn does not score trinkets
			end
			for _, slot in ipairs(PAWN_SLOTS[item.InvType] or {}) do
				local worn = state.equipped[slot]
				if worn and not state.pawn.items[worn.id] then
					return nil -- no data yet for the item worn there: Pawn cannot compare
				end
			end
			local visible, hidden, anyHidden = 0, {}, false
			for _, scale in ipairs(type(state.pawn.scales) == "table" and state.pawn.scales or {}) do
				if type(scale) == "table" and scale.IsVisible then
					visible = visible + 1
				elseif type(scale) == "table" and scale.Name ~= nil then
					hidden[scale.Name], anyHidden = true, true
				end
			end
			if visible == 0 then
				return nil -- the list has an entry per visible scale: none, so nothing
			end
			local upgrades = state.pawn.items[item.ID].upgrades
			if upgrades == false then
				return nil -- of no value to any scale
			end
			-- a slot the item could go in is empty: Pawn's own answer, whatever a spec scripted
			for _, slot in ipairs(PAWN_SLOTS[item.InvType] or {}) do
				if not state.equipped[slot] then
					local list = {}
					for _, scale in ipairs(state.pawn.scales) do
						if type(scale) == "table" and scale.IsVisible then
							list[#list + 1] = { ScaleName = scale.Name, LocalizedScaleName = scale.LocalizedName,
								PercentUpgrade = 100 }
						end
					end
					return list
				end
			end
			if not anyHidden or type(upgrades) ~= "table" then
				return upgrades
			end
			local shown = {}
			for _, entry in ipairs(upgrades) do
				if not (type(entry) == "table" and hidden[entry.ScaleName]) then
					shown[#shown + 1] = entry
				end
			end
			return #shown > 0 and shown or nil
		end)
		def("PawnGetAllScalesEx", function() return state.pawn.scales end)
		return p
	end

	-- TradeSkillMaster: the global table TSM_API with the three documented functions (docs/preflight/
	-- 04-addon-apis.md section 2). Nothing here comes from TSM's own files: the stub models what its public page
	-- documents. model = {
	--   valid = { [key] = true | false },       keys IsCustomPriceValid accepts (default: the nine documented keys)
	--   prices = { [itemId] = { [key] = value } }   a value, or a function(key, itemId) that returns or raises;
	--                                            nil gives TSM's own "nil, error text"
	--   raises = { [functionName] = true },     functions that raise when called
	--   missing = { [functionName] = true },    functions TSM_API does not have
	--   itemString = function(item) ... end,    what ToItemString returns (default: an opaque text per item id)
	-- }
	-- The item string is opaque on purpose ("<tsm 2840>"): GetCustomPriceValue raises for a string ToItemString did
	-- not hand out, and notes it in t.handBuilt, so an addon that builds one by hand gets no price. ToItemString
	-- accepts only "item:<id>", the WoW item string the addon passes. t.calls lists every call
	-- { name, argument, ... }.
	function world:enableTSM(model)
		local t = model or {} -- luacheck: ignore 431
		state.tsm = t
		if t.valid == nil then
			t.valid = {}
			for _, key in ipairs({ "DBMinBuyout", "DBMarket", "DBRecent", "DBHistorical", "DBRegionMarketAvg",
				"DBRegionHistorical", "DBRegionSaleAvg", "avgSell", "DBNumAuctions" }) do
				t.valid[key] = true
			end
		end
		t.prices = t.prices or {}
		t.raises = t.raises or {}
		t.missing = t.missing or {}
		t.calls, t.handBuilt = {}, {}
		world.addons.TradeSkillMaster = true
		local issued = {}
		local function called(name, ...)
			t.calls[#t.calls + 1] = { name, ... }
			if state.tsm.raises[name] then
				error("stub: TSM_API." .. name .. " raised", 0)
			end
		end
		local fns = {
			ToItemString = function(item)
				called("ToItemString", item)
				if state.tsm.itemString then
					local text = state.tsm.itemString(item)
					if type(text) == "string" then
						issued[text] = tonumber(tostring(item):match("^item:(%d+)$")) or 0
					end
					return text
				end
				local id = type(item) == "string" and tonumber(item:match("^item:(%d+)$"))
				if not id then
					return nil
				end
				local text = "<tsm " .. id .. ">"
				issued[text] = id
				return text
			end,
			IsCustomPriceValid = function(key)
				called("IsCustomPriceValid", key)
				local v = state.tsm.valid[key]
				if type(v) == "function" then
					return v(key)
				end
				if v == true then
					return true
				end
				return false, "stub: not a valid custom price"
			end,
			GetCustomPriceValue = function(key, itemString)
				called("GetCustomPriceValue", key, itemString)
				local id = issued[itemString]
				if id == nil then
					t.handBuilt[#t.handBuilt + 1] = tostring(itemString)
					error("stub: GetCustomPriceValue got an item string that ToItemString did not return", 0)
				end
				local v = (state.tsm.prices[id] or {})[key]
				if type(v) == "function" then
					return v(key, id)
				end
				if v == nil then
					return nil, "stub: no value for " .. tostring(key)
				end
				return v
			end,
		}
		local root = {}
		for name, fn in pairs(fns) do
			if not t.missing[name] then
				root[name] = fn
			end
		end
		rawset(env, "TSM_API", root)
		-- how often a function was called, optionally with this first argument
		function t.count(name, first)
			local n = 0
			for _, c in ipairs(t.calls) do
				if c[1] == name and (first == nil or c[2] == first) then
					n = n + 1
				end
			end
			return n
		end
		return t
	end

	-- GearQuest Forever: the global table GearQuest. model = { slots = { [slotName] = { { itemId, sourceType,
	-- questName, npc, zone, profession }, ... } in rank order, or a function(slotName, max) returning the list },
	-- labels = { [sourceType] = "word" } }. Entries are handed out behind a metatable, as GearQuest's are. Every
	-- field read of GearQuest and GearQuest.Data is recorded in state.gearquest.read, every call in .calls, and a
	-- write to the tables, a list or an entry raises.
	function world:enableGearQuest(model)
		local g = model or {}
		state.gearquest = g
		g.slots = g.slots or {}
		g.labels = g.labels or { kind_quest = "From a quest", kind_boss = "From a boss", kind_anywhere = "Found anywhere",
			kind_sold = "Sold by", kind_made = "Made with", kind_rare = "From a rare one" }
		g.calls, g.read = {}, {}
		world.addons.GearQuestForever = true
		local function guarded(name, fields)
			return setmetatable({}, {
				__index = function(_, k)
					if name then
						g.read[name .. "." .. tostring(k)] = true
					end
					return fields[k]
				end,
				__newindex = function(_, k)
					error("stub: something wrote to " .. (name or "a GearQuest list or entry") .. "." .. tostring(k), 2)
				end,
			})
		end
		local Data, root
		Data = guarded("GearQuest.Data", {
			GetTopUpgradesForSlot = function(this, slotName, maxResults)
				assert(this == Data, "stub: GetTopUpgradesForSlot is a method of GearQuest.Data (call it with a colon)")
				g.calls[#g.calls + 1] = { "GetTopUpgradesForSlot", slotName, maxResults }
				local list = state.gearquest.slots[slotName]
				if type(list) == "function" then
					return list(slotName, maxResults)
				end
				local out = {}
				for i = 1, math.min(#(list or {}), maxResults or 5) do
					out[i] = type(list[i]) == "table" and guarded(nil, list[i]) or list[i]
				end
				return guarded(nil, out)
			end,
		})
		root = guarded("GearQuest", {
			Data = Data,
			GetSourceLabel = function(this, sourceType)
				assert(this == root, "stub: GetSourceLabel is a method of GearQuest (call it with a colon)")
				g.calls[#g.calls + 1] = { "GetSourceLabel", sourceType }
				local label = state.gearquest.labels[sourceType]
				if type(label) == "function" then
					return label(sourceType)
				end
				return label or sourceType
			end,
		})
		rawset(env, "GearQuest", root)
		return g
	end

	-- RestedXP Guides: the global RXP (the addon's own table) and RXPCData (its saved variables for the character).
	-- model = { guide = { name, displayname, empty, steps = { { level, completed, elements = { { tag = "accept",
	-- questId = 1 }, ... } }, ... } } (false: no guide table), current = <RXPCData.currentStep>, stepSkip = {
	-- [position] = true }, flightPaths = { [id] = "name" }, isStepShown = function(step, guide), fields = { more
	-- fields of RXP } }. The field names are those read in RestedXP's files (docs/preflight/04-addon-apis.md 4.6);
	-- no step, quest or word of a real guide is here. The stub gives every element its `step` (the reference back
	-- that RestedXP sets) and every step its `index`.
	--
	-- RXP and RXPCData are plain tables, as RestedXP's own are: the adapter reads them with rawget and next, so no
	-- proxy could watch it. What the fake can show: every function found in its tables is replaced by one that
	-- records its call in r.calls and raises (RXP.IsStepShown records and then runs model.isStepShown, default
	-- true), and r.fingerprint() lists every key and value of both tables, so a text equal before and after a call
	-- means nothing was written. The handle r returned here is the test's own: r.guide, r.current, r.stepSkip and
	-- r.flightPaths read and set RestedXP's fields (false: absent), r:setGuide(guide) loads another guide.
	function world:enableRestedXP(model)
		local given = model or {}
		local r = { calls = {} }
		state.rxp = r
		world.addons.RXPGuides = true

		-- Every function found in the fake records that it was called and raises. The tables stay plain tables:
		-- the adapter reads them with rawget and next, which no proxy could watch.
		local guards = setmetatable({}, { __mode = "k" })
		local function guard(v, label, seen)
			if type(v) ~= "table" or env.issecretvalue(v) or env.issecrettable(v) or getmetatable(v) ~= nil or seen[v] then
				return v
			end
			seen[v] = true
			for k, x in next, v do
				local at = label .. "." .. tostring(k)
				if type(x) == "function" and not guards[x] then
					local f = function()
						r.calls[#r.calls + 1] = at
						error("stub: something called " .. at, 2)
					end
					guards[f] = true
					rawset(v, k, f)
				elseif type(x) == "table" then
					guard(x, at, seen)
				end
			end
			return v
		end

		-- RestedXP numbers its steps and gives every element a reference back to its step (a cycle).
		local function link(guide)
			if type(guide) == "table" and getmetatable(guide) == nil and type(rawget(guide, "steps")) == "table"
				and getmetatable(guide.steps) == nil and not env.issecrettable(guide.steps) then
				for i, step in ipairs(guide.steps) do
					if type(step) == "table" and getmetatable(step) == nil then
						step.index = step.index or i
						for _, el in ipairs(type(step.elements) == "table" and step.elements or {}) do
							if type(el) == "table" and getmetatable(el) == nil and el.step == nil then
								el.step = step
							end
						end
					end
				end
			end
			return guard(guide, "RXP.currentGuide", {})
		end

		local guide = given.guide
		if guide == nil then
			guide = { name = "Fixture Guide 1-10", steps = {} }
		end
		local rxp = {
			currentGuide = link(guide) or nil,
			-- RestedXP's IsStepShown writes a setting of its own on this client: nothing of ours may call it
			IsStepShown = function(...)
				r.calls[#r.calls + 1] = "RXP.IsStepShown"
				if given.isStepShown then
					return given.isStepShown(...)
				end
				return true
			end,
			ProcessGuideTable = function() end,
			GetGuideProgress = function() end,
		}
		guards[rxp.IsStepShown] = true
		for k, v in pairs(given.fields or {}) do
			rxp[k] = v
		end
		guard(rxp, "RXP", { [rxp.currentGuide or {}] = true })
		local saved = {
			currentStep = given.current == nil and 1 or given.current or nil,
			stepSkip = given.stepSkip == nil and {} or given.stepSkip or nil,
			flightPaths = given.flightPaths == nil and {} or given.flightPaths or nil,
		}
		guard(saved, "RXPCData", {})
		rawset(env, "RXP", rxp)
		rawset(env, "RXPCData", saved)

		-- r.guide, r.current, r.stepSkip and r.flightPaths read and set RestedXP's own fields; false means absent.
		-- Setting r.guide is RestedXP loading another guide: a new table replaces the old one.
		local places = { guide = { rxp, "currentGuide" }, current = { saved, "currentStep" },
			stepSkip = { saved, "stepSkip" }, flightPaths = { saved, "flightPaths" } }
		setmetatable(r, {
			__index = function(_, k)
				local place = places[k]
				if place then
					return rawget(place[1], place[2])
				end
				return nil
			end,
			__newindex = function(handle, k, v)
				local place = places[k]
				if not place then
					rawset(handle, k, v)
				elseif k == "guide" then
					rawset(rxp, "currentGuide", link(v) or nil)
				else
					rawset(place[1], place[2], guard(v, "RXPCData." .. place[2], {}) or nil)
				end
			end,
		})
		function r.setGuide(_, other)
			r.guide = other
		end

		-- One line per value of the fake, in a fixed order: equal before and after means nothing was changed.
		local isSecretValue = env.issecretvalue -- the stub's own, whatever a test puts in its place later
		function r.fingerprint()
			local seen, out = {}, {}
			local function walk(v, path)
				if type(v) ~= "table" then
					out[#out + 1] = path .. "=" .. type(v) .. ":" .. tostring(v)
				elseif isSecretValue(v) then
					out[#out + 1] = path .. "=secret"
				elseif seen[v] then
					out[#out + 1] = path .. "=seen:" .. seen[v]
				else
					seen[v] = path
					local keys = {}
					for k in next, v do
						keys[#keys + 1] = k
					end
					table.sort(keys, function(a, b)
						return tostring(a) < tostring(b)
					end)
					out[#out + 1] = path .. "=table:" .. #keys .. (getmetatable(v) ~= nil and ":meta" or "")
					for _, k in ipairs(keys) do
						walk(rawget(v, k), path .. "." .. tostring(k))
					end
				end
			end
			walk(rawget(env, "RXP"), "RXP")
			walk(rawget(env, "RXPCData"), "RXPCData")
			return table.concat(out, "\n")
		end
		return r
	end

	-- The wider character data (contract 9.2 and 9.3): experience, talents, reputation, achievements, bank, mailbox
	-- and guild bank. All off by default: none of these functions exists until a spec turns its model on, so a
	-- world without them is a client that lacks them. Names and shapes come from the Blizzard files the addon cites
	-- (build 71037). Only the readers are modelled. A function that would open, expand, sort, query the server or
	-- take something does not exist here, so calling one raises.

	-- Experience: Blizzard_StatusTrackingBar/Shared/ExpBar.lua:126-128, Blizzard_UnitFrame/Mainline/
	-- PlayerFrame.lua:505. model = { xp, max, rested (nil: no rest bonus), resting }.
	function world:enableXp(model)
		local x = model or { xp = 4200, max = 21300, rested = 6390, resting = true }
		state.xp = x
		def("UnitXP", function(unit)
			assert(unit == "player", "stub: UnitXP is read for the player only")
			return state.xp.xp
		end)
		def("UnitXPMax", function(unit)
			assert(unit == "player", "stub: UnitXPMax is read for the player only")
			return state.xp.max
		end)
		def("GetXPExhaustion", function() return state.xp.rested end)
		def("IsResting", function() return state.xp.resting end)
		return x
	end

	-- Talents: Blizzard_PlayerSpells/Camelot/ClassTalents/Blizzard_ClassTalentsFrame.lua:95-120 and
	-- Blizzard_SharedTalentUI/Blizzard_SharedTalentFrame.lua:1191-1463. model = { group = 1 (the active spec
	-- group), configs = { [group] = configID }, treeId, groups = { { groupID, displayName, orderIndex, spent (nil:
	-- the client lists no currency for the group) }, ... }, nodes = { { id, group, ranks (points bought), current
	-- (rank shown), entry, definition, spell }, ... } }. t.calls lists every function called, t.configsUsed the
	-- configurations that were read.
	function world:enableTalents(model)
		local tal = model or {}
		state.talents = tal
		tal.group = tal.group or 1
		tal.configs = tal.configs or { [1] = 501 }
		tal.treeId = tal.treeId or 90
		tal.groups = tal.groups or {
			{ groupID = 11, displayName = "Arms", orderIndex = 1, spent = 3 },
			{ groupID = 12, displayName = "Fury", orderIndex = 2, spent = 10 },
			{ groupID = 13, displayName = "Protection", orderIndex = 3 },
		}
		tal.nodes = tal.nodes or {
			{ id = 1003, group = 12, ranks = 5, entry = 2003, definition = 3003, spell = 12321 },
			{ id = 1001, group = 11, ranks = 3, entry = 2001, definition = 3001, spell = 12282 },
			{ id = 1002, group = 12, ranks = 5, entry = 2002, definition = 3002, spell = 12319 },
			{ id = 1004, group = 13, ranks = 0, entry = 2004, definition = 3004, spell = 12297 },
		}
		tal.calls = {}
		local function called(name)
			tal.calls[#tal.calls + 1] = name
		end
		tal.configsUsed = {}
		local function config(id)
			for _, c in pairs(state.talents.configs) do
				if c == id then
					tal.configsUsed[id] = true
					return true
				end
			end
			return false
		end
		local function nodeBy(field, value)
			for _, n in ipairs(state.talents.nodes) do
				if n[field] == value then
					return n
				end
			end
		end
		ns("C_SpecializationInfo", {
			GetActiveSpecGroup = function()
				called("GetActiveSpecGroup")
				return state.talents.group
			end,
			GetCombatConfigIDForSpecGroup = function(group)
				called("GetCombatConfigIDForSpecGroup")
				return state.talents.configs[group]
			end,
		})
		ns("C_Traits", {
			GetConfigInfo = function(id)
				called("GetConfigInfo")
				if config(id) then
					return { ID = id, name = "", treeIDs = { state.talents.treeId } }
				end
			end,
			GetGroupDisplayInfoByTreeID = function(treeId)
				called("GetGroupDisplayInfoByTreeID")
				assert(treeId == state.talents.treeId, "stub: unknown talent tree")
				local out = {}
				for i, g in ipairs(state.talents.groups) do
					out[i] = { groupID = g.groupID, treeID = treeId, skillLineID = 0, orderIndex = g.orderIndex,
						displayName = g.displayName, icon = 1 }
				end
				return out
			end,
			GetGroupCurrencyInfo = function(id, groupIds)
				called("GetGroupCurrencyInfo")
				assert(config(id), "stub: unknown talent configuration")
				local out = {}
				for _, groupId in ipairs(groupIds) do
					for _, g in ipairs(state.talents.groups) do
						if g.groupID == groupId and g.spent ~= nil then
							out[#out + 1] = { traitNodeGroupID = groupId,
								currencyInfos = { { traitCurrencyID = 1, quantity = 0, spent = g.spent } } }
						end
					end
				end
				return out
			end,
			GetTreeNodes = function(treeId)
				called("GetTreeNodes")
				assert(treeId == state.talents.treeId, "stub: unknown talent tree")
				local out = {}
				for i, n in ipairs(state.talents.nodes) do
					out[i] = n.id
				end
				return out
			end,
			GetNodeInfo = function(id, nodeId)
				called("GetNodeInfo")
				assert(config(id), "stub: unknown talent configuration")
				local n = nodeBy("id", nodeId)
				if not n then
					return { ID = 0 } -- an unknown node gives an empty record, as the client does
				end
				return { ID = n.id, ranksPurchased = n.ranks, currentRank = n.current or n.ranks,
					activeEntry = n.entry and { entryID = n.entry, rank = n.current or n.ranks } or nil,
					groupIDs = { n.group } }
			end,
			GetEntryInfo = function(id, entryId)
				called("GetEntryInfo")
				assert(config(id), "stub: unknown talent configuration")
				local n = nodeBy("entry", entryId)
				return n and { definitionID = n.definition, type = 1 } or nil
			end,
			GetDefinitionInfo = function(definitionId)
				called("GetDefinitionInfo")
				local n = nodeBy("definition", definitionId)
				return n and { spellID = n.spell } or nil
			end,
		})
		return tal
	end

	-- Reputation: Blizzard_UIPanels_Game/Camelot/ReputationFrame.lua:201-202; fields from
	-- ReputationInfoDocumentation.lua:341-362. model = { factions = { the rows the list shows now, in order } }. The
	-- factions under a collapsed header are not rows, as in the client.
	function world:enableReputation(model)
		local r = model or {}
		state.reputation = r
		r.factions = r.factions or {
			{ factionID = 1118, name = "Alliance", isHeader = true, isHeaderWithRep = false, isCollapsed = false,
				reaction = 4, currentStanding = 0, currentReactionThreshold = 0, nextReactionThreshold = 0 },
			{ factionID = 72, name = "Stormwind", isHeader = false, isHeaderWithRep = false, isCollapsed = false,
				reaction = 5, currentStanding = 4200, currentReactionThreshold = 3000, nextReactionThreshold = 9000 },
			{ factionID = 47, name = "Ironforge", isHeader = false, isHeaderWithRep = false, isCollapsed = false,
				reaction = 4, currentStanding = 1200, currentReactionThreshold = 0, nextReactionThreshold = 3000 },
		}
		ns("C_Reputation", {
			GetNumFactions = function() return #state.reputation.factions end,
			GetFactionDataByIndex = function(i) return state.reputation.factions[i] end,
		})
		-- r.guildFaction (off by default: a client without the function): the faction id of the player's guild, or
		-- false for a character without a guild. Blizzard_Communities/GuildRewards.lua:11.
		if r.guildFaction ~= nil then
			rawget(env, "C_Reputation").GetGuildFactionData = function()
				local id = state.reputation.guildFaction
				if not id then
					return nil
				end
				return { factionID = id, name = "Guild name words", reaction = 5 }
			end
		end
		return r
	end

	-- Achievements: Blizzard_AchievementUI/Mainline/Blizzard_AchievementUI.lua:298 and :2661.
	-- model = { points, total, completed }.
	function world:enableAchievements(model)
		local a = model or { points = 120, total = 400, completed = 14 }
		state.achievements = a
		def("GetTotalAchievementPoints", function() return state.achievements.points end)
		def("GetNumCompletedAchievements", function() return state.achievements.total, state.achievements.completed end)
		return a
	end

	-- Bank: Blizzard_UIPanels_Game/Camelot/BankFrame.lua:91-98, Mainline/BankFrameTemplates.lua:465,
	-- ItemConstantsDocumentation.lua:17-25 (Enum.BankType). model = { open = true, tabs = { { ID = <bag index>,
	-- name = <the player's own text>, items = { [slot] = { itemID, stackCount } } }, ... } }. A tab's slots are
	-- readable only while the bank is open; closed, the container functions show an empty bag. The player's bags
	-- stay in state.bags.
	function world:enableBank(model)
		local b = model or {}
		state.bank = b
		if b.open == nil then
			b.open = true
		end
		b.tabs = b.tabs or {
			{ ID = 6, name = "Private tab words", items = { [1] = { itemID = 2841, stackCount = 10 },
				[4] = { itemID = 2842, stackCount = 60 } } },
			{ ID = 7, name = "More private words", items = { [2] = { itemID = 2841, stackCount = 4 } } },
		}
		b.calls = {}
		rawget(env, "Enum").BankType = { Character = 0, Guild = 1, Account = 2 }
		ns("C_Bank", {
			FetchPurchasedBankTabData = function(bankType)
				b.calls[#b.calls + 1] = bankType
				assert(bankType == 0, "stub: only the character bank is read")
				local out = {}
				for i, tab in ipairs(state.bank.tabs) do
					out[i] = { ID = tab.ID, bankType = 0, name = tab.name, icon = 1 }
				end
				return out
			end,
		})
		-- b.canView (off by default: a client without the function): what C_Bank.CanViewBank answers.
		-- Blizzard_UIPanels_Game/Camelot/BankFrame.lua:115.
		if b.canView ~= nil then
			rawget(env, "C_Bank").CanViewBank = function(bankType)
				assert(bankType == 0, "stub: only the character bank is asked about")
				return state.bank.canView
			end
		end
		local function tabOf(bag)
			for _, tab in ipairs(state.bank.tabs) do
				if tab.ID == bag then
					return tab
				end
			end
		end
		local container = rawget(env, "C_Container")
		local numSlots, itemInfo = container.GetContainerNumSlots, container.GetContainerItemInfo
		container.GetContainerNumSlots = function(bag)
			local tab = tabOf(bag)
			if not tab then
				return numSlots(bag)
			end
			return state.bank.open and (tab.slots or 98) or 0
		end
		container.GetContainerItemInfo = function(bag, slot)
			local tab = tabOf(bag)
			if not tab then
				return itemInfo(bag, slot)
			end
			return state.bank.open and tab.items[slot] or nil
		end
		return b
	end

	-- Mailbox: Blizzard_MailFrame/MailFrame.lua:317 (GetInboxNumItems), :340 and :1645 (GetInboxHeaderInfo), :712
	-- (GetInboxItem). model = { total (nil: every mail is shown), mails = { { sender, subject, money, items = { {
	-- id, count, currency }, ... } }, ... } }. The sender and the subject are returned, as the client returns them;
	-- the addon must not keep them.
	function world:enableMail(model)
		local box = model or {}
		state.mail = box
		box.mails = box.mails or {
			{ sender = "Sendername", subject = "Subject words", money = 15000,
				items = { { id = 2840, count = 20 }, { id = 2841, count = 5 } } },
			{ sender = "Otherperson", subject = "More subject words", money = 0, items = { { id = 2840, count = 3 } } },
		}
		def("GetInboxNumItems", function() return #state.mail.mails, state.mail.total or #state.mail.mails end)
		def("GetInboxHeaderInfo", function(i)
			local mail = state.mail.mails[i]
			if not mail then
				return
			end
			local count = mail.itemCount
			if count == nil and #mail.items > 0 then
				count = #mail.items
			end
			return "icon", "stationery", mail.sender, mail.subject, mail.money, mail.cod or 0, 29.5, count, true
		end)
		def("GetInboxItem", function(i, j)
			local mail = state.mail.mails[i]
			local it = mail and mail.items[j]
			if not it then
				return
			end
			return "Item name", it.id, "texture", it.count, 1, true, it.currency or false
		end)
		return box
	end

	-- Guild membership: IsInGuild, Blizzard_ChatFrameBase/Shared/ChatFrameEditBox.lua:600. Off by default: a world
	-- without this call is a client that lacks the function. model = { member = true }.
	function world:enableGuild(model)
		local guild = model or { member = true }
		state.guild = guild
		def("IsInGuild", function() return state.guild.member end)
		return guild
	end

	-- Guild bank: Blizzard_GuildBankUI/Mainline/Blizzard_GuildBankUI.lua:154 (GetCurrentGuildBankTab), :160
	-- (GetNumGuildBankTabs), :195 (GetGuildBankItemInfo), :202 (GetGuildBankItemLink). model = { tab = <the tab the
	-- player looks at>, numTabs, tabs = { [tab] = { [slot] = { id, count } } } }. g.read lists the tabs whose slots
	-- were read. The server query (QueryGuildBankTab), the log and the tab names are not modelled.
	function world:enableGuildBank(model)
		local g = model or {}
		state.guildBank = g
		if not state.guild then
			self:enableGuild() -- a character at a guild bank is in a guild
		end
		g.tab = g.tab or 1
		g.tabs = g.tabs or {
			[1] = { [1] = { id = 2835, count = 20 }, [7] = { id = 2835, count = 20 }, [98] = { id = 2880, count = 5 } },
			[2] = { [3] = { id = 2841, count = 9 } },
		}
		g.numTabs = g.numTabs or 2
		g.read = {}
		local function slot(tab, i)
			g.read[tab] = true
			local slots = state.guildBank.tabs[tab]
			return slots and slots[i] or nil
		end
		def("GetCurrentGuildBankTab", function() return state.guildBank.tab end)
		def("GetNumGuildBankTabs", function() return state.guildBank.numTabs end)
		def("GetGuildBankItemInfo", function(tab, i)
			local it = slot(tab, i)
			if not it then
				return nil, 0, false, false, 0
			end
			return "texture", it.count, false, false, 1
		end)
		def("GetGuildBankItemLink", function(tab, i)
			local it = slot(tab, i)
			if not it then
				return nil
			end
			return it.link or ("|cffffffff|Hitem:" .. it.id .. "::::::::24:::::|h[Item]|h|r")
		end)
		-- g.viewable (off by default: a client without the function): { [tab] = false } for a tab the character may
		-- not view. The first value is the name the guild gave the tab. Blizzard_GuildBankUI.lua:295, :532.
		if g.viewable ~= nil then
			def("GetGuildBankTabInfo", function(tab)
				return "Guild tab words", "icon", state.guildBank.viewable[tab] ~= false, true, 0, 0
			end)
		end
		return g
	end
end

return M
