local _, ns = ...
ns.Safe = ns.Safe or {}
local Safe = ns.Safe

-- Guards for values the client may hand us as secrets and for APIs this client may lack (9.1).
-- Game files resolve ns.X at call time, so nothing here touches another module while loading.

local PREFIX = "Azeroth Oracle: "

---------------------------------------------------------------------------------------------------
-- The manifest: every name the Game code may look up by string. luacheck cannot see a name inside a
-- string, so tests/lua/game/api_manifest_spec.lua checks each entry below against the globals generated
-- from the Blizzard source tree (tools/luacheck/forever_globals.lua) and the reviewed allow-list
-- (tools/luacheck/allowlist.lua). Safe.api and Safe.global return nil for a name that is not listed here.

Safe.manifest = {
	-- namespace -> function names, read with Safe.api(namespace, name)
	namespaced = {
		C_AddOns = { "IsAddOnLoaded", "LoadAddOn" },
		C_AuctionHouse = {
			"GetCommoditySearchResultInfo", "GetCommoditySearchResultsQuantity", "GetItemKeyInfo",
			"GetItemSearchResultInfo", "GetItemSearchResultsQuantity", "GetNumCommoditySearchResults",
			"GetNumItemSearchResults", "HasFullCommoditySearchResults", "HasFullItemSearchResults", "HasSearchResults",
			"IsThrottledMessageSystemReady", "MakeItemKey", "SendSearchQuery",
			-- the one-query first pass of a scan (Game/Scan.lua): every item's lowest price and quantity at once
			"GetBrowseResults", "HasFullBrowseResults", "RequestMoreBrowseResults", "SearchForItemKeys",
			-- the player's own auctions, readers only (Game/Parts.lua); QueryOwnedAuctions is not here on purpose
			"GetNumOwnedAuctions", "GetOwnedAuctionInfo", "HasFullOwnedAuctionResults",
		},
		C_Bank = { "CanViewBank", "FetchPurchasedBankTabData" },
		C_Container = { "GetContainerItemInfo", "GetContainerNumSlots" },
		C_Item = { "GetItemIconByID", "GetItemInfo" },
		C_Map = { "CanSetUserWaypointOnMap", "GetBestMapForUnit", "GetMapInfo", "MapHasArt", "SetUserWaypoint" },
		C_MerchantFrame = { "GetItemInfo" },
		C_QuestLog = {
			"GetAllCompletedQuestIDs", "GetInfo", "GetNumQuestLogEntries", "IsComplete", "IsQuestFlaggedCompleted",
			"IsQuestFlaggedCompletedOnAccount",
		},
		C_Reputation = { "GetFactionDataByIndex", "GetGuildFactionData", "GetNumFactions" },
		C_SpecializationInfo = { "GetActiveSpecGroup", "GetCombatConfigIDForSpecGroup" },
		C_Spell = { "GetSpellLink", "GetSpellTexture" },
		C_SpellBook = { "IsSpellKnown" },
		C_SuperTrack = { "SetSuperTrackedUserWaypoint" },
		C_Timer = { "After" },
		C_TooltipInfo = { "GetTrainerService" },
		C_Traits = {
			"GetConfigInfo", "GetDefinitionInfo", "GetEntryInfo", "GetGroupCurrencyInfo",
			"GetGroupDisplayInfoByTreeID", "GetNodeInfo", "GetTreeNodes",
		},
		C_TradeSkillUI = {
			"GetBaseProfessionInfo", "GetFilteredRecipeIDs", "GetOnlyShowMakeableRecipes",
			"GetOnlyShowSkillUpRecipes", "GetRecipeInfo", "GetShowLearned", "IsDataSourceChanging", "IsNPCCrafting",
			"IsTradeSkillGuild", "IsTradeSkillLinked", "IsTradeSkillReady",
		},
	},
	-- plain global functions, read with Safe.api(nil, name)
	functions = {
		"GetBuildInfo", "GetInventoryItemID", "GetInventoryItemLink", "GetLocale", "GetMerchantItemID",
		"GetMerchantItemLink", "GetMerchantNumItems", "GetMoney", "GetNormalizedRealmName", "GetNumTrainerServices",
		"GetProfessionInfo", "GetProfessions", "GetRealZoneText", "GetRealmName", "GetTrainerServiceCost",
		"GetTrainerServiceInfo", "GetTrainerServiceSkillLine", "GetTrainerServiceSkillReq",
		"GetTrainerServiceStepIndex", "GetTrainerServiceTypeFilter", "InCombatLockdown", "OpenWorldMap",
		"SetItemRef", "IsTradeskillTrainer",
		"UnitClass", "UnitFactionGroup", "UnitLevel", "UnitName", "UnitRace", "issecrettable", "issecretvalue",
		-- the clock that bounds the price collection at logout (Game/PriceSources.lua)
		"debugprofilestop",
		-- the wider character data (Game/Parts.lua): experience, achievements, mailbox, guild bank
		"GetCurrentGuildBankTab", "GetGuildBankItemInfo", "GetGuildBankItemLink", "GetGuildBankTabInfo",
		"GetInboxHeaderInfo",
		"GetInboxItem", "GetInboxNumItems", "GetNumCompletedAchievements", "GetNumGuildBankTabs",
		"GetTotalAchievementPoints", "GetXPExhaustion", "IsInGuild", "IsResting", "UnitXP", "UnitXPMax",
		-- the window's Reload button (Game/Ask.lua): Blizzard_SharedXML/InterfaceUtil.lua:1 defines it, and the
		-- client's own /reload calls it (Blizzard_ChatFrameBase/Shared/SlashCommands.lua:1297)
		"ReloadUI",
		-- how the window feels (Game/UI/Feel.lua): the click sound (Blizzard_APIDocumentationGenerated/
		-- SoundDocumentation.lua:52; Blizzard_SharedXML/HelpTip.lua:386 calls it)
		"PlaySound",
		-- Pawn's global functions (Adapters/Pawn.lua); nil without Pawn
		"PawnGetAllScalesEx", "PawnGetItemData", "PawnIsItemAnUpgrade", "PawnIsReady",
	},
	-- plain global tables, frames and constants, read with Safe.global(name)
	tables = {
		"AuctionHouseFrame", "AzerothOracleData", "Enum", "GameTooltip", "ITEM_QUALITY_COLORS",
		"NUM_TOTAL_EQUIPPED_BAG_SLOTS", "UiMapPoint",
		-- the ids of the client's own sounds (Blizzard_SharedXML/Mainline/SoundKitConstants.lua:1; Game/UI/Feel.lua)
		"SOUNDKIT",
	},
	-- other addons' global tables, read with Safe.addon(name)
	-- (RXP and RXPCData are RestedXP's addon table and its saved variables for the character; TSM_API is
	-- TradeSkillMaster's public table; OpenMapAPI is OpenMap's public table)
	addons = { "Auctionator", "GearQuest", "OpenMapAPI", "RXP", "RXPCData", "TSM_API", "TomTom" },
}

local declared = { namespaced = {}, functions = {}, tables = {}, addons = {} }
for namespace, names in pairs(Safe.manifest.namespaced) do
	declared.namespaced[namespace] = {}
	for _, name in ipairs(names) do
		declared.namespaced[namespace][name] = true
	end
end
for _, kind in ipairs({ "functions", "tables", "addons" }) do
	for _, name in ipairs(Safe.manifest[kind]) do
		declared[kind][name] = true
	end
end

local undeclaredNames = {}
local undeclaredSeen = {}

-- Tests may set Safe.onUndeclared(description) to turn an undeclared lookup into an error.
local function refuse(description)
	if not undeclaredSeen[description] then
		undeclaredSeen[description] = true
		undeclaredNames[#undeclaredNames + 1] = description
	end
	if Safe.onUndeclared then
		Safe.onUndeclared(description)
	end
	return nil
end

-- The lookups that were refused because the name is not in the manifest (a copy).
function Safe.undeclared()
	local copy = {}
	for i = 1, #undeclaredNames do
		copy[i] = undeclaredNames[i]
	end
	return copy
end

-- A plain global table, frame or constant (or another addon's table) from the manifest, or nil when this client
-- lacks it. One of the two places in the Game code that touch _G (the other is Safe.api).
function Safe.global(name)
	if not (declared.tables[name] or declared.addons[name]) then
		return refuse("global:" .. tostring(name))
	end
	return rawget(_G, name)
end

local function pack(...)
	return { n = select("#", ...), ... }
end

-- issecretvalue is looked up through the manifest so a client without it is not an error.
function Safe.isSecret(v)
	local f = Safe.api(nil, "issecretvalue")
	if type(f) ~= "function" then
		return false
	end
	local ok, res = pcall(f, v)
	if not ok then
		return true
	end
	return not not res
end

-- nil unless t is a table whose contents we may read.
function Safe.table(t)
	if type(t) ~= "table" then
		return nil
	end
	local f = Safe.api(nil, "issecrettable")
	if type(f) == "function" then
		local ok, res = pcall(f, t)
		if not ok or res then
			return nil
		end
	end
	return t
end

---------------------------------------------------------------------------------------------------
-- hidden paths: Snapshot.build collects what it could not read

local current
local stack = {}

function Safe.beginHidden()
	local list = {}
	stack[#stack + 1] = current
	current = list
	return list
end

function Safe.endHidden()
	current = stack[#stack]
	stack[#stack] = nil
end

function Safe.hide(path)
	if current and type(path) == "string" then
		for i = 1, #current do
			if current[i] == path then
				return
			end
		end
		current[#current + 1] = path
	end
end

-- pcall(fn, ...); every secret return becomes nil. A secret, a raised error or a missing function
-- appends `path` to the hidden list that is being collected (if any). Returns the values only.
function Safe.read(path, fn, ...)
	if type(fn) ~= "function" then
		Safe.hide(path)
		return
	end
	local res = pack(pcall(fn, ...))
	if not res[1] then
		Safe.hide(path)
		return
	end
	local out = { n = res.n - 1 }
	local secret = false
	for i = 2, res.n do
		local v = res[i]
		if Safe.isSecret(v) then
			secret = true
		else
			out[i - 1] = v
		end
	end
	if secret then
		Safe.hide(path)
	end
	return unpack(out, 1, out.n)
end

-- t[key] of an API table, nil (and hidden) when the table or the field is secret.
function Safe.field(path, t, key)
	local tbl = Safe.table(t)
	if not tbl then
		if t ~= nil then
			Safe.hide(path)
		end
		return nil
	end
	local ok, v = pcall(function()
		return tbl[key]
	end)
	if not ok or Safe.isSecret(v) then
		Safe.hide(path)
		return nil
	end
	return v
end

---------------------------------------------------------------------------------------------------
-- events, combat, undocumented APIs

local failed = {}

-- pcall(frame.RegisterEvent, ...): an unknown event raises on this client. Failures are kept for /oracle help.
function Safe.registerEvent(frame, name)
	local ok = pcall(frame.RegisterEvent, frame, name)
	if not ok then
		for i = 1, #failed do
			if failed[i] == name then
				return false
			end
		end
		failed[#failed + 1] = name
	end
	return ok
end

function Safe.failedEvents()
	local copy = {}
	for i = 1, #failed do
		copy[i] = failed[i]
	end
	return copy
end

function Safe.outOfCombat()
	local f = Safe.api(nil, "InCombatLockdown")
	if type(f) == "function" then
		local ok, res = pcall(f)
		if not ok or res then
			return false -- a call that raises counts as combat: nothing runs when we cannot tell
		end
	end
	return true
end

-- The function `namespace.name` (or the global `name` when namespace is nil), or nil when this client lacks it
-- or the name is not in the manifest.
function Safe.api(namespace, name)
	local f
	if namespace ~= nil and namespace ~= "" then
		local names = declared.namespaced[namespace]
		if not names or not names[name] then
			return refuse(namespace .. "." .. tostring(name))
		end
		local container = rawget(_G, namespace)
		if type(container) ~= "table" then
			return nil
		end
		local ok, value = pcall(function()
			return container[name]
		end)
		f = ok and value or nil
	else
		if not declared.functions[name] then
			return refuse("function:" .. tostring(name))
		end
		f = rawget(_G, name)
	end
	if type(f) == "function" then
		return f
	end
	return nil
end

-- Another addon's global table (Auctionator, GearQuest, OpenMapAPI, RestedXP's RXP and RXPCData, TSM_API,
-- TomTom), or nil.
function Safe.addon(name)
	if not declared.addons[name] then
		return refuse("addon:" .. tostring(name))
	end
	local t = Safe.global(name)
	if type(t) == "table" then
		return t
	end
	return nil
end

function Safe.isAddOnLoaded(name)
	local f = Safe.api("C_AddOns", "IsAddOnLoaded")
	if not f then
		return false
	end
	local ok, loaded = pcall(f, name)
	return ok and loaded == true
end

-- Build number of the running client, or nil.
function Safe.clientBuild()
	local f = Safe.api(nil, "GetBuildInfo")
	if not f then
		return nil
	end
	local build = select(2, Safe.read("client.build", f))
	build = tonumber(build)
	if build and build == math.floor(build) then
		return build
	end
	return nil
end

-- One chat line, prefixed.
function Safe.say(text)
	print(PREFIX .. text)
end
