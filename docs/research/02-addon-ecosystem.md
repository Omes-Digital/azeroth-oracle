# WoW Forever addon ecosystem (researched 2026-11-23)

Tags: [primary] = CurseForge/Wago/GitHub page or API fetched directly; [secondary] = guide, search snippet, mirror repo. All URLs were fetched this session unless listed under "could not verify".

## 1. Size of the ecosystem

- CurseForge flavour filter is named **"Forever"** (alongside Retail, Classic, Classic TBC, MoP Classic, WotLK Classic, Cataclysm Classic, Titan Reforged Classic). Its `gameVersionTypeId` is **88568**. [primary] https://www.curseforge.com/wow/addons , https://www.curseforge.com/wow/search?class=addons&page=1&pageSize=20&sortBy=total+downloads&gameVersionTypeId=88568
- With that filter the site shows "10,000+ Projects", 500 pages x 20. The display is capped, so the true total is unknown and larger than 10,000. [primary] same URL. (Unfiltered, retail and Forever all show "10,000+"; Classic filter showed 8,351.)
- Per-category counts with the Forever filter (read from the site's own result header via same-origin fetch, `&categories=<slug>&gameVersionTypeId=88568`): Libraries 342, Housing 15, Companions 246, Mail 282, Development Tools 285, Data Export 469, Achievements 553, Artwork 602, Boss Encounters 634, Plugins 654, PvP 908, Audio & Video 1,010, Roleplay 1,123, Class 1,168, Guild 1,228, Buffs & Debuffs 1,438, Auction & Economy 1,465, Action Bars 1,510, Tooltip 1,615, Unit Frames 1,648, Combat 1,938, Map & Minimap 1,961, Professions 1,971, Bags & Inventory 2,437, Chat & Communication 2,716, Quests & Leveling 3,444, Miscellaneous 4,492. Not obtained (HTTP 429 rate limit / unknown slug): Garrison, Minigames, Camping, Twitch Integration. [primary]
- So "top 500 per category" is possible for most categories but NOT for Housing, Companions, Mail, Development Tools, Libraries and Data Export (fewer than 500). Caveat: the count is projects with at least one file tagged Forever; I did not check how many are true Forever builds versus multi-flavour uploads.
- Many Forever-specific projects exist already: GitHub search for "interface 16001" / "WoW Forever 1.60.1" returns dozens of repos pushed in the last days (e.g. https://github.com/paden1991/ProfPaden , https://github.com/JAICHANGPARK/wow-agy). [primary, existence only]
- Wago Addons: game data endpoint https://addons.wago.io/api/data/game lists flavour key **`forever`** with the single patch **1.60.1** (TOC suffixes `-Forever`, `_Forever`, also `-Camelot`). [primary] The Wago search UI redirected to the home page with a "Game Version" selector and a consent dialog; I did not obtain a Forever result count. https://addons.wago.io/

## 2. Download-ranked lists without scraping

- CurseForge Core API: `GET https://api.curseforge.com/v1/mods/search` takes `gameId` (required), `gameVersionTypeId`, `sortField` (1-12), `sortOrder`; max 50 per page and `index + pageSize <= 10,000`. Header `x-api-key`; key must be applied for (third-party tool terms, "Apply for an API Key"); unauthenticated call returned HTTP 403 "API Key missing or invalid". [primary] https://docs.curseforge.com/rest-api/ ; my curl of `https://api.curseforge.com/v1/mods/search?gameId=1&gameVersionTypeId=88568&pageSize=1`.
- `gameVersionTypeId=88568` for Forever is from the website filter link; whether the API uses the same id is plausible but not tested (no key). WoW `gameId` and which `sortField` value means total downloads were not found in the doc portions read.
- The website itself accepts `sortBy=total+downloads` (observed working); that is scraping, not an API.
- Wago: the documented API (https://docs.wago.io) covers only uploading releases (Bearer token, `https://addons.wago.io/api/projects/<id>/version`); no public listing/sort/download endpoint is documented. `GET /api/data/game` is open (no key). Its upload fields name only retail/wotlk/bc/classic patches in the docs, though the data endpoint lists forever. [primary]
- Top by total downloads, Forever filter (CurseForge, all-time numbers, NOT Forever-only): DBM 644.6M, Details 377.1M, Questie 230.1M, Auctionator 218.0M, BigWigs 210.1M, Bagnon 173.9M, RareScanner 148.2M, Pawn 133.3M, LittleWigs, Plater, GTFO, DBM Dungeons, TomTom 93.4M, HealBot, Bartender4, Leatrix Plus 80.5M, TradeSkillMaster 64.8M, ATT, HandyNotes, DBM Forever and Vanilla 60.8M. [primary]

## 3. Per-addon status

| Addon | Forever release on CurseForge | Repo | Licence | Documented public API |
|---|---|---|---|---|
| Auctionator | Yes, 12.1.5 file, 2026-11-22 | official repo not found (CF links only wiki github.com/Auctionator/Auctionator/wiki, 404 for me); fork https://github.com/etkr/Auctionator is old | CF: All Rights Reserved | Yes (see below) |
| TradeSkillMaster | Yes, v4.15.9, 2026-11-20 | none linked | All Rights Reserved | none documented |
| Questie | Yes, v12.12.0, 2026-11-21; needs separate QuestieDB addon (updated 2026-11-23) | https://github.com/Questie/Questie | GPLv3 (CF) | none found on page |
| AtlasLoot (Classic) | No: only Classic/TBC, last file 2023-10-22 | https://github.com/Hoizame/AtlasLootClassic | GPL-2.0 | none |
| TomTom | Yes, v4.4.1, 2026-11-07 | not linked | All Rights Reserved | none on CF page (TomTom has a known Lua API; not verified here) |
| Details! | Yes, 12.1.5, 2026-11-09 | https://github.com/Tercioo/Details-Damage-Meter | All Rights Reserved | CF says "Details! API" for custom displays |
| WeakAuras | No Forever flavour (5.22.1 on other flavours) | https://github.com/WeakAuras/WeakAuras2 | GPLv2 | n/a |
| Forks: Musca Auras | Yes, Forever only, 1.20.0, 2026-11-22 (WeakAuras 5.22.0 port) | github.com/dldvlpr-addons-wow/Musca-Auras | GPLv2 | none on page |
| "ForeverAuras" | not verified (one ranking site only) | - | - | - |
| RestedXP Guide | Yes, v4.11.39, 2026-11-23 | none | All Rights Reserved | none on page |
| Skillet(-Classic) | No (Retail/MoP/Classic/TBC); description mentions a separate "Forever version" | https://github.com/b-morgan/Skillet-Classic | GPLv3 | not checked |
| ProfPaden (profession leveling) | Forever, Interface 16001 (GitHub) | https://github.com/paden1991/ProfPaden | none declared | not checked |
| CraftSim | Retail only | https://github.com/derfloh205/CraftSim | MIT | not checked |
| Bagnon | Yes, 12.1.12, 2026-11-18 | https://github.com/Jaliborc/Bagnon | All Rights Reserved | not checked |
| Baganator | Yes, 12.1.5, 2026-11-21 | wiki: github.com/plusmouse/Baganator/wiki (404 for me) | All Rights Reserved | CF page says API for addon authors is documented on that wiki (not verified) |
| Leatrix Plus | Yes, 1.60.37-forever, 2026-11-22 | none | All Rights Reserved | none |
| DBM | Yes, 12.1.25, 2026-11-23 | https://github.com/DeadlyBossMods/DeadlyBossMods | All Rights Reserved on CF (GitHub: no SPDX) | none on page |
| BigWigs | Yes, 12.1.7 (v428.2), 2026-11-22 | https://github.com/BigWigsMods/BigWigs | CF: All Rights Reserved but says "open source" | none on page |
| Pawn | Yes, 2.14.8, 2026-11-21 | https://github.com/VgerMods/Pawn | Custom licence | none on page |
| GatherMate2 | Yes (Retail+Forever), 1.52.7, 2026-11-13 | source link not shown | All Rights Reserved | none |
| Ace3 | Yes, r1403, 2026-08-12 | https://github.com/WoWUIDev/Ace3 | Ace3 Style BSD | library |
| LibStub, LibDataBroker-1.1, LibSerialize, LibDeflate | CF pages list Retail only (old files); libs are normally embedded in addons, so standalone flavour tags prove nothing | LibDeflate https://github.com/SafeteeWoW/LibDeflate (zlib) | PD / PD / zlib | library |

Sources for table (all [primary] CurseForge pages unless noted): https://www.curseforge.com/wow/addons/{auctionator,tradeskill-master,questie,atlaslootclassic,tomtom,details,weakauras-2,musca-auras,restedxp-guide,skillet-classic,craftsim,bagnon,baganator,leatrix-plus,deadly-boss-mods,big-wigs,pawn,gathermate2,ace3,libdatabroker-1-1,libserialize,libdeflate,libstub}. GitHub licences via `gh api` on the repos named. WeakAuras absence on Forever: search result https://www.icy-veins.com/wow-forever/news/no-weakauras-in-wow-forever-heres-what-to-use-instead/ (403 on fetch; snippet only) [secondary]. Forever "secret values" combat-data restriction mentioned only in secondary snippets.

### Auctionator API and storage
- Public API file: "Auctionator External API"; "Calling any other functions ... is not supported". Functions seen in source (mirror, see caveat): `Auctionator.API.v1.GetAuctionPriceByItemID(callerID, itemID)` and `...ByItemLink` (copper or nil), `GetAuctionAgeByItemID/Link`, `GetDisenchantPriceByItemID/Link`, `GetVendorPriceByItemID/Link`, `IsAuctionDataExactByItemID/Link`, `MultiSearch(callerID, terms)` (auction house must be open), `ConvertToSearchString`, `ConvertFromSearchString`, `GetShoppingListItems(callerID, name)`, `CreateShoppingList(callerID, name, searchStrings)`, `DeleteShoppingListItem`, `AlterShoppingListItem`, `RegisterForDBUpdate` (Mainline). [secondary: mirror https://github.com/qyh214/wow_addons_private_use/tree/main/AddOns/Auctionator/Source/API/v1 pushed 2026-04-30, TOC "Interface: 120005, 120001, 50503, 38000, 20505, 11508", version 321; older mirror https://github.com/aby-ui/repo-base]
- SavedVariables (from the same TOC): `AUCTIONATOR_CONFIG, AUCTIONATOR_SAVEDVARS, AUCTIONATOR_SHOPPING_LISTS, AUCTIONATOR_PRICE_DATABASE, AUCTIONATOR_POSTING_HISTORY, AUCTIONATOR_VENDOR_PRICE_CACHE, AUCTIONATOR_RECENT_SEARCHES, AUCTIONATOR_SELLING_GROUPS`; per character `AUCTIONATOR_CHARACTER_CONFIG`. Price DB is keyed per realm then item key; each item has `{l={day=low}, h={day=highLow}, a={day=maxQty}, m=lastMin}`, day = days since a fixed epoch, pruned by a price-history-days option. [secondary, same mirror, Source/Database/Mixin.lua]
- Not verified: that the Forever build (CF file 9761689, 2026-11-22) contains the same API and layout; its source is not on GitHub under any name I could reach. A third-party Forever addon, ForeverTrading, states it "reads Auctionator" when installed [secondary] https://github.com/thewoolfi/ForeverTrading

## 4. Existing "AI in WoW" tools

- **WoWGPT already exists** on CurseForge: by Piman_1337, v1.36.6 (2026-11-12), flavours Retail, Forever, MoP Classic, Titan, Classic; ~1.25K downloads; All Rights Reserved; in-game chat companion; optional desktop companion enabled with `/wow bridge on`; mentions a wowgpt.base44.app site. [primary] https://www.curseforge.com/wow/addons/wowgpt . Name collision with your planned "WoWGPT".
- wow-agy (JAICHANGPARK): Forever, Interface 16001; two bridges: clipboard (copy request packet from an EditBox, local Python daemon answers to clipboard, paste back, no reload) and SavedVariables sync on `/reload` with answers via `Inbox.lua`; backs Google Antigravity CLI/SDK, Ollama/LM Studio. [primary] https://github.com/JAICHANGPARK/wow-agy
- Azeroth Companion (nardo86): SavedVariables out, `_Inbox.lua` in, base64 JSON, companion app calls OpenAI-compatible API; MIT; friction stated in README: one reload to send, another to receive; auto-reload flashes screen; turn-based; retail restricts silent reloads so clipboard mode advised. 1 star. [primary] https://github.com/nardo86/azeroth-companion
- wow-agent (Oighty): SavedVariables + `/agent sync` (reloads UI) + Electron app; screenshot via `/agent ss`; needs Node 18+ and API key/OAuth; AI sees limited data; no licence stated. [primary] https://github.com/Oighty/wow-agent
- LamboGuide (Forever/Classic, 9 downloads, GPLv3): Windows-only helper runs the Codex CLI using your ChatGPT sign-in; addon and helper communicate by toggling enabled state of two empty addon folders in AddOns.txt; setup program required. [primary] https://www.curseforge.com/wow/addons/lamboguide
- Azeroth AI (Forever, 155 downloads, `/aai`): says it works offline with knowledge shipped in the addon; unanswered questions saved to `AzerothAIDB`; no model bridge described. [primary] https://www.curseforge.com/wow/addons/azeroth-ai
- AzerMind (Forever, 55 downloads): AI companion; bridge not described. [primary] https://www.curseforge.com/wow/addons/azermind
- WoW AI Prompter: formats character context into a prompt for copy-paste into any chat AI (TBC). [secondary snippet] https://www.curseforge.com/wow/addons/wow-ai-prompter
- AzerothLM (chefm4tt), wow-ai (chelinho139): found in search; not fetched. https://github.com/chefm4tt/AzerothLM , https://github.com/chelinho139/wow-ai/wiki
- User reports of friction: only the maintainers' own README limitations above. CurseForge comment texts were not retrievable (counts only: WoWGPT 28 comments). A Blizzard forum thread only notes ChatGPT's stale API knowledge when writing macros/WeakAuras: https://eu.forums.blizzard.com/en/wow/t/chatgpt-for-wow-macros-and-addons/424108 [secondary, single poster]

## Could not verify
- Wago Addons count of Forever-tagged addons and per-category counts; Wago search UI flavour filter label (data endpoint key is `forever`).
- True CurseForge Forever total (display capped at 10,000+); four category counts (Garrison, Minigames, Camping, Twitch Integration).
- CurseForge API WoW gameId, sortField meaning for downloads, whether 88568 works as `gameVersionTypeId` in the API; key terms beyond "apply for a key".
- Official Auctionator source repo and its Forever build's API; Forever-specific SavedVariables layout.
- Public APIs of TomTom, Details, Baganator, Pawn, DBM, BigWigs on this flavour (pages did not document them; Baganator wiki 404).
- "ForeverAuras" fork existence; Questie "Forever" naming (Questie itself carries a Forever flavour).
- Full list/status of leveling guides and profession-leveling addons beyond RestedXP and ProfPaden.
- User-reported friction for AI addons beyond maintainers' READMEs.
- Boosting-site claims were not used.
