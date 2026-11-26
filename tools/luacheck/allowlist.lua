-- Hand-written allow-list for the Game std (see .luacheckrc). Reviewed line by line: one global per line,
-- the comment gives the reason. Blizzard evidence is file:line under Interface/AddOns/ of the wow-ui-source
-- forever branch, at the build and commit the header of forever_globals.lua names. Anything the generator
-- already finds is NOT listed.
return {
	-- Globals this addon assigns. Names here are writable in Game files.
	writable = {
		"AzerothOracleDB", -- our SavedVariables table (TOC SavedVariables; Game/Init.lua creates it)
		"SLASH_ORACLE1", -- slash command alias, assigned at load (contract 9.6; Game/Slash.lua)
		"SlashCmdList", -- Blizzard table; we add SlashCmdList.ORACLE (a field write needs write access)
		"AzerothOracle_OnCompartmentClick", -- function named by the TOC AddonCompartmentFunc line (Game/UI/Minimap.lua)
		"AzerothOracle_OnCompartmentEnter", -- TOC AddonCompartmentFuncOnEnter (Mainline/AddonCompartment.lua:131)
		"AzerothOracle_OnCompartmentLeave", -- TOC AddonCompartmentFuncOnLeave (Mainline/AddonCompartment.lua:138)
		"UISpecialFrames", -- Blizzard table that closes frames on Escape; contract 13 check 1 lists it as writable
	},
	-- Read-only globals.
	readable = {
		-- This addon. AzerothOracleData is assigned only by AzerothOracle_Data/** (own std in .luacheckrc).
		"AzerothOracleData", -- data addon table, read by Game files

		-- Third-party addons we call when present, only through pcall (docs/preflight/04-addon-apis.md).
		-- Syndicator and Baganator names join this list in the commit that adds the adapter that calls them.
		"Auctionator", -- table; Game/Adapters/Auctionator.lua calls Auctionator.API.v1.* (preflight 04 section 1)
		"TomTom", -- waypoint addon; Game/UI/CardView.lua calls TomTom:AddWaypoint (preflight 04 section 4.1)
		"GearQuest", -- GearQuest Forever's table; Game/Adapters/GearQuest.lua calls two functions (preflight 04 section 4.5)
		"PawnIsReady", -- Pawn global function; Game/Adapters/Pawn.lua (preflight 04 section 4.2, Pawn.lua:4995)
		"PawnGetItemData", -- Pawn global function; Game/Adapters/Pawn.lua (preflight 04 section 4.2, Pawn.lua:1370)
		"PawnIsItemAnUpgrade", -- Pawn global function; Game/Adapters/Pawn.lua (preflight 04 section 4.2, Pawn.lua:3633)
		"PawnGetAllScalesEx", -- Pawn global function; Game/Adapters/Pawn.lua (preflight 04 section 4.2, Pawn.lua:5269)
		"RXP", -- RestedXP's addon table; Game/Adapters/RestedXP.lua reads it (preflight 04 section 4.6, RXPGuides.lua:2770)
		"RXPCData", -- RestedXP's per-character saved variables, read only (preflight 04 section 4.6, RXPGuides.lua:1515)
		"TSM_API", -- TradeSkillMaster's documented public table; Game/Adapters/TSM.lua (preflight 04 section 2)
		"OpenMapAPI", -- OpenMap's public table (MIT); Game/Adapters/Map.lua calls IsStitched, WorldFromMap, ShowWorld

		-- Undocumented C globals that Blizzard's own Forever-loaded code calls and that Game/Snapshot.lua and
		-- Game/Capture.lua read through Safe.api. The generator cannot see them (no Lua or documentation defines
		-- them), so each one carries a Blizzard call site. Read-only: nothing here changes the player's UI state
		-- (no SetTrainerServiceTypeFilter, SelectTrainerService or any other setter or selector).
		"GetProfessions", -- Blizzard_ProfessionsBook/Camelot/Blizzard_ProfessionsBook.lua:21
		"GetProfessionInfo", -- Blizzard_ProfessionsBook/Camelot/Blizzard_ProfessionsBook.lua:55
		"GetInventoryItemLink", -- Blizzard_UIPanels_Game/Camelot/PaperDollFrame.lua:2172
		"GetInventoryItemID", -- Blizzard_UIPanels_Game/Camelot/PaperDollFrame.lua:1809
		"GetNumTrainerServices", -- Blizzard_TrainerUI/Mainline/Blizzard_TrainerUI.lua:460
		"GetTrainerServiceInfo", -- Blizzard_TrainerUI/Mainline/Blizzard_TrainerUI.lua:469
		"GetTrainerServiceCost", -- Blizzard_TrainerUI/Mainline/Blizzard_TrainerUI.lua:692
		"GetTrainerServiceSkillReq", -- Blizzard_TrainerUI/Mainline/Blizzard_TrainerUI.lua:637
		"GetTrainerServiceStepIndex", -- Blizzard_TrainerUI/Mainline/Blizzard_TrainerUI.lua:462
		"GetTrainerServiceSkillLine", -- Blizzard_TrainerUI/Mainline/Blizzard_TrainerUI.lua:43
		"GetTrainerServiceTypeFilter", -- Blizzard_TrainerUI/Mainline/Blizzard_TrainerUI.lua:230
		"IsTradeskillTrainer", -- Blizzard_TrainerUI/Mainline/Blizzard_TrainerUI.lua:871
		"GetMerchantNumItems", -- Blizzard_UIPanels_Game/Mainline/MerchantFrame.lua:253
		"GetMerchantItemLink", -- Blizzard_UIPanels_Game/Mainline/MerchantFrame.lua:258
		"GetMerchantItemID", -- Blizzard_UIPanels_Game/Mainline/MerchantFrame.lua:359

		-- Undocumented C globals of the achievement window, the mailbox and the guild bank, read through Safe.api by
		-- Game/Parts.lua. Blizzard's files that call them are loaded for the game type `mainline`; whether that
		-- covers Forever is unverified until tried in the real client (docs/contracts.md 14, rows 41, 43 and 44), so
		-- each is guarded: a client without it gives no part. Read-only getters. Nothing here asks the server
		-- (no CheckInbox, no QueryGuildBankTab), takes mail or moves an item.
		"GetTotalAchievementPoints", -- Blizzard_AchievementUI/Mainline/Blizzard_AchievementUI.lua:298
		"GetNumCompletedAchievements", -- Blizzard_AchievementUI/Mainline/Blizzard_AchievementUI.lua:2661
		"GetInboxNumItems", -- Blizzard_MailFrame/MailFrame.lua:317
		"GetInboxHeaderInfo", -- Blizzard_MailFrame/MailFrame.lua:1645
		"GetInboxItem", -- Blizzard_MailFrame/MailFrame.lua:712
		"GetCurrentGuildBankTab", -- Blizzard_GuildBankUI/Mainline/Blizzard_GuildBankUI.lua:154
		"GetNumGuildBankTabs", -- Blizzard_GuildBankUI/Mainline/Blizzard_GuildBankUI.lua:160
		"GetGuildBankItemInfo", -- Blizzard_GuildBankUI/Mainline/Blizzard_GuildBankUI.lua:195
		"GetGuildBankItemLink", -- Blizzard_GuildBankUI/Mainline/Blizzard_GuildBankUI.lua:202
		"GetGuildBankTabInfo", -- Blizzard_GuildBankUI/Mainline/Blizzard_GuildBankUI.lua:532

		-- Namespaced functions that Blizzard's own Forever-loaded code calls but the API documentation does not list,
		-- so the generator has no field for them. Written "Namespace.Function"; .luacheckrc skips these names (luacheck
		-- sees them as C_TradeSkillUI.X field reads and the namespace is unchecked), and tests/lua/game/
		-- api_manifest_spec.lua reads the cited line. Read-only getters and predicates, read through Safe.api.
		"C_TradeSkillUI.GetFilteredRecipeIDs", -- Blizzard_ProfessionsTemplates/Blizzard_Professions.lua:847
		"C_TradeSkillUI.GetOnlyShowMakeableRecipes", -- Blizzard_ProfessionsTemplates/Blizzard_Professions.lua:1092
		"C_TradeSkillUI.GetOnlyShowSkillUpRecipes", -- Blizzard_ProfessionsTemplates/Blizzard_Professions.lua:1093
		"C_TradeSkillUI.IsTradeSkillReady", -- Blizzard_ProfessionsTemplates/Blizzard_Professions.lua:285
		"C_TradeSkillUI.IsTradeSkillGuild", -- Blizzard_ProfessionsTemplates/Blizzard_Professions.lua:281
		"C_TradeSkillUI.IsTradeSkillLinked", -- Blizzard_ProfessionsTemplates/Blizzard_Professions.lua:378
		"C_TradeSkillUI.IsDataSourceChanging", -- Blizzard_Professions/Blizzard_ProfessionsFrame.lua:152
	},
}
