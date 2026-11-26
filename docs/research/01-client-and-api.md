# WoW Forever: client and addon API notes (researched 2026-11-23)

Tags: [primary] = Blizzard-derived data (wow-ui-source mirror, wiki TOC page citing game data); [secondary] = fan/guide/forum-player sources.

## 1. Client identity
- Interface 16001, patch 1.60.1 (2026-11-04); "Includes all Modern changes up to 12.1.5"; adds Camelot game type, `forever` alias; TOC suffix `_Forever.toc` (alias `_Camelot.toc`); Forever is in the Mainline family (`_Mainline.toc` also loads). Example Interface line "120105, 16001, 50504, 11509". [primary-ish, wiki] https://warcraft.wiki.gg/wiki/TOC_format
- Wiki footnote: "The Camelot value may be changed to Forever in the future." (same URL)
- Build: wow-ui-source `forever` branch version.txt = 1.60.1.71037. [primary mirror] https://raw.githubusercontent.com/Gethe/wow-ui-source/forever/version.txt
- Beta build tested by a fan site: 1.60.1.69913; site footer says live 1.60.1.70707 (as of Nov 1). [secondary] https://wowforeverbuilds.com/news/what-the-wow-forever-beta-breaks-for-addons-secret-health-values-dead-secure-sni
- Install folder: live `World of Warcraft\_forever_\Interface\AddOns`; beta was `_classic_beta_`. [secondary, CurseForge blog] https://blog.curseforge.com/wow-forever-migrate-addons-beta-to-live/
- Derived from: Retail/Mainline (Midnight 12.1.x), not Classic Era. Branch code uses Mainline-family structure, `C_*` namespaces, `[Game]` dirs with `camelot` game type. [primary mirror] https://github.com/Gethe/wow-ui-source/tree/forever . Fan site claims WOW_PROJECT_ID == 1 (mainline) [secondary, article says corrected in update]. Forum quote "shares Mainline WoW's UI architecture, including the vast majority of APIs available in 12.1.5" is an unverified player quote of Icy Veins [secondary] https://us.forums.blizzard.com/en/wow/t/status-of-addons-in-forever/2348036
- Branch list of Gethe/wow-ui-source: live (default), ptr, forever, classic, automation, classic_anniversary. https://github.com/Gethe/wow-ui-source/branches
- Product code "wowf": NOT found.

## 2. Addon rules
- Secret-value machinery is present in the branch docs: `SecretArguments = "AllowedWhenUntainted"` on AH functions; SecretPredicate/SecretAspect doc files exist. [primary mirror] https://github.com/Gethe/wow-ui-source/tree/forever/Interface/AddOns/Blizzard_APIDocumentationGenerated
- Claims of Midnight-style restrictions (health, threat, chat in instances, combat log, secure snippets bug) are from fan/player sources only; no Blizzard blue post found. https://wowforeverbuilds.com/news/what-the-wow-forever-beta-breaks-for-addons-secret-health-values-dead-secure-sni ; https://eu.forums.blizzard.com/en/wow/t/threat-is-a-secrethidden-value-in-addon-api-why/633885 (no staff reply seen); https://us.forums.blizzard.com/en/wow/t/wow-forever-will-share-the-addon-and-api-restrictions-of-retail/2350682 (player post, no source)
- Removed globals on beta 69913 (fan): GetItemInfo, GetSpellInfo, GetNumSkillLines, etc.; use C_Item/C_Spell. [secondary] wowforeverbuilds link above
- New capability: `C_EncodingUtil` doc exists in branch (CompressString, DecodeHex, DecompressString, DeserializeCBOR, DeserializeJSON ...). [primary mirror] https://raw.githubusercontent.com/Gethe/wow-ui-source/forever/Interface/AddOns/Blizzard_APIDocumentationGenerated/EncodingUtilDocumentation.lua
- Chat: `SendChatMessage` still documented in ChatInfoDocumentation with SecretArguments entries. https://raw.githubusercontent.com/Gethe/wow-ui-source/forever/Interface/AddOns/Blizzard_APIDocumentationGenerated/ChatInfoDocumentation.lua
- No clipboard or built-in assistant API file in the tree. Sandbox facts (Lua 5.1, no network/file IO, SavedVariables at reload/logout) not separately verified for Forever.
- Unverified secondhand: realm IDs in GUIDs obfuscated, to hit Forever in a 1.60.1 hotfix (Discord quote in forum search result).

## 3. Auction house
- Branch ships modern `C_AuctionHouse` docs (86 functions): commodity search, `ReplicateItems`, `GetNumReplicateItems`, `GetReplicateItemInfo`, `CalculateCommodityDeposit`, `CalculateItemDeposit`, `SendSearchQuery` (doc text: restricted to 100 calls/min; use ReplicateItems for full scan). No `QueryAuctionItems`/`GetAuctionItemInfo` documented. [primary mirror] https://raw.githubusercontent.com/Gethe/wow-ui-source/forever/Interface/AddOns/Blizzard_APIDocumentationGenerated/AuctionHouseDocumentation.lua
- Forever-specific AH UI data file `Blizzard_AuctionHouseUI/Camelot/Blizzard_AuctionData.lua` (required-level display, weapon/armor categories). https://github.com/Gethe/wow-ui-source/tree/forever/Interface/AddOns/Blizzard_AuctionHouseUI
- Region-wide/cross-faction/deposit changes: not verified. Whether Forever AH is commodity-only: not verified.

## 4. Professions
- Branch ships `C_TradeSkillUI` docs (TradeSkillUIDocumentation.lua: GetRecipeInfo etc.) and Camelot override of Blizzard_Professions frame, which uses `GetProfessionInfo` and `C_TradeSkillUI`. PROFESSION_RANKS table: 75/150/225/300 Artisan, plus 375+ (shared constants). [primary mirror] https://github.com/Gethe/wow-ui-source/tree/forever/Interface/AddOns/Blizzard_Professions
- Cap 300, ranks and Artisan needing Blacksmithing 200 + char level 35 (per Icy Veins via search snippet; page itself returned 403): [secondary] https://www.icy-veins.com/wow-forever/blacksmithing . One SeeMeta snippet says skill points up to 350 (outlier): https://seemeta.com/en/wow-forever/professions/blacksmithing
- Wiki: professions introduced early, camping utility from skill 20, Legacy Points tree, healing potions moved Alchemy to First Aid. [secondary wiki] https://warcraft.wiki.gg/wiki/World_of_Warcraft:_Forever
- Orange/yellow/green/grey: only the generic Retail wiki statement seen; Forever not confirmed. https://warcraft.wiki.gg/wiki/Blacksmithing
- Armorsmith/Weaponsmith at level 40/skill 200 permanent: single guide snippet, low trust.

## 5. Data sources
- wow-ui-source `forever` branch exists, 31 commits, has Blizzard_APIDocumentationGenerated. https://github.com/Gethe/wow-ui-source/tree/forever
- wago.tools: 403 on fetch; DB2 listing/product name NOT verified.

## Could not verify
wowf product code; wago.tools listing; Blizzard staff addon statement; classic skill-up colours on Forever; AH region/faction/deposit changes; Forever sandbox specifics; exact build at launch beyond 71037 mirror.
