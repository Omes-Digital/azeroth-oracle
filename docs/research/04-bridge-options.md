# 04 - Bridge options between a WoW addon and an external LLM process

Researched 2026-11-23, web only. Target: World of Warcraft: Forever, 1.60.1, macOS.
Legend: VERIFIED = read on the cited page. SECONDARY = forum/third-party claim. UNVERIFIED = not found; do not rely on it.
Method note: pages were read through a fetch tool that summarises pages, so quotes are the tool's paraphrase unless in quotation marks. Re-read the primary page before quoting in any design doc.

## 0. Context facts

- Forever launch: wiki infobox "WW: November 4, 2026"; platforms Windows and macOS. https://warcraft.wiki.gg/wiki/Patch_1.60.1 (VERIFIED). Wiki API pages list "forever 1.60.1" builds (69913 / 69848 era). Beta build 70009 (Sep 23 2026) mentioned in https://us.forums.blizzard.com/en/wow/t/2356559. The "client version 1.60.1" is therefore consistent; the exact live build number is UNVERIFIED.
- TOC interface number for Forever is 16001. https://warcraft.wiki.gg/wiki/TOC_format (VERIFIED).
- Forever gets the Midnight "addon disarmament"/secret values changes. https://warcraft.wiki.gg/wiki/Patch_1.60.1/API_changes/notes (VERIFIED: "Midnight addon disarmament changes, including secrets, will also apply in Forever", 2026-09-15). Blizzard's rationale: "Addons should no longer offer a competitive advantage in WoW combat." https://news.blizzard.com/en-us/article/24246290/combat-philosophy-and-addon-disarmament-in-midnight (VERIFIED).
- Forever beta had a bug: SavedVariables written at logout but not loaded on next start; reported fixed in build 70009 (Sep 25, 2026 confirmation by one user, no Blizzard acknowledgement found). https://us.forums.blizzard.com/en/wow/t/2356559 (SECONDARY). Workaround addon: https://www.curseforge.com/wow/addons/foreversvbridge. Residual risk on live: UNVERIFIED.
- Forever game folder name on live: UNVERIFIED. Beta was `_classic_beta_` (Mac `/Applications/World of Warcraft/_classic_beta_/`); one commenter saw `_forever_` on the stress-test server. https://us.forums.blizzard.com/en/wow/t/2386497. No verified Mac path for live. Practical rule: let the user pick the folder, or discover it (Battle.net "Show in Finder").

## 1. SavedVariables + /reload

### When the client writes
- "log out, disconnect, quit the game, or reload your user interface (/reload)". PLAYER_LOGOUT is "the last event before your saved variables are written to disk". https://warcraft.wiki.gg/wiki/Saving_variables_between_game_sessions (VERIFIED). The page lists no other trigger and does not say anything about mid-session writes. Crash behaviour: UNVERIFIED (assume no write).
- Zoning does not write by itself; a forum claim that "certain zoning acts" reload the UI is SECONDARY and unverified.
- Mid-session saves: ForeverSVBridge says Forever saves "at logout" (https://www.curseforge.com/wow/addons/foreversvbridge, SECONDARY). Nothing found that forces a periodic write.

### Where (macOS)
- Layout inside the game folder: `WTF/Account/<account>/SavedVariables/<Addon>.lua` (account-wide) and `WTF/Account/<account>/<Realm>/<Character>/SavedVariables/<Addon>.lua` (per character). Same wiki page (VERIFIED). Account folder is a number in beta (https://us.forums.blizzard.com/en/wow/t/2386497).
- Full macOS path for live Forever: UNVERIFIED. The wiki "World of Warcraft File Locations" page returned 404 at the URL I tried.

### Delivering data INTO the game
- Option A, new addon file: companion writes a Lua data file inside the addon folder (TSM model). `/reload` "updates previously loaded addon files" and TOC edits and brand-new files are picked up on /reload since 9.0.1 / 1.14.0; deleting or renaming a loaded TOC needs a restart. https://warcraft.wiki.gg/wiki/API_C_UI.Reload and https://warcraft.wiki.gg/wiki/TOC_format (VERIFIED). A conflicting line on the C_UI.Reload page says "to load new files (or addons), the game must be restarted"; the TOC page is the more specific and newer statement, but test on Forever 1.60.1.
- TSM evidence: TSM_AppHelper "is used to store pricing data distributed by the Desktop Application"; the app modifies files in the AddOns folder, so addon managers must ignore those addons. https://support.tradeskillmaster.com/addon/how-do-i-fix-an-error-about-appdatalua-being-empty (VERIFIED). TSM support says to run `/reload` to pull newer app data: https://support.tradeskillmaster.com/en_US/addon/why-does-my-addon-keep-telling-me-no-recent-auctiondb-scan-data-found (SECONDARY via search summary; I did not fetch the page itself).
- Option B, write the SavedVariables file while the game runs: the client holds the values in memory and rewrites the file on logout/reload, so external edits are overwritten. Evidence is forum consensus (SECONDARY): search summary of https://warcraft.wiki.gg/wiki/Saving_variables_between_game_sessions and Blizzard forum threads; the wiki page itself does not state it. Treat as: do not use.
- Option C, AddOns.txt state bits (LamboGuide, WoW Forever): companion flips enabled state of empty addon folders LamboGuideU/D; "one bit each". https://www.curseforge.com/wow/addons/lamboguide (SECONDARY, author's claim). How and when the game re-reads AddOns.txt, and latency: UNVERIFIED. Cannot carry text; at best a doorbell.

### /reload cost and ReloadUI
- `ReloadUI()` is restricted and tagged `#hwevent`: needs a keyboard/mouse hardware event. https://warcraft.wiki.gg/wiki/API_ReloadUI and https://warcraft.wiki.gg/wiki/API_C_UI.Reload (VERIFIED). Both pages list Forever 1.60.1. So addon code cannot reload on its own; the user must press a key/click (a button click or key binding supplies the event). Whether a macro/slash `/reload` typed by the user counts: yes, it is the documented command. Whether a hwevent from a click on an addon button is enough on Forever: UNVERIFIED (not tested).
- Duration: no benchmark found. Anecdotes: 1-2 s without addons, 7-15 s with addons (Blizzard forum, user report); a heavy setup took 1m37s on login. https://eu.forums.blizzard.com/en/wow/t/loading-screen-reload-takes-1min-37-sec/451800 and https://eu.forums.blizzard.com/en/wow/t/slow-loading-and-ui-reload-with-ssd/8872 (SECONDARY). Reload is faster than cold login because files are cached (Load Profiler author, https://www.curseforge.com/wow/addons/load-profiler). Forever on a Mac: UNVERIFIED; measure it.
- Reload also drops combat state UI (frames) and interrupts play; fine out of combat.

## 2. Existing companion apps

| App | Reads | Writes | Reload needed |
|---|---|---|---|
| TradeSkillMaster desktop app | SavedVariables (auction scans) - mechanism SECONDARY | Data into TSM_AppHelper addon folder (AppData.lua); updates addons | Yes, `/reload` to see new data (TSM support, above) |
| WeakAuras Companion | Wago updates | Fetches updates; README: "Restart World of Warcraft or reload your UI" afterwards; fetch hourly. https://github.com/WeakAuras/WeakAuras-Companion (VERIFIED). Which file it writes: UNVERIFIED (README does not say) | Yes |
| WowUp / CurseForge app | Scans the addon folder | Installs/updates addons into Interface/AddOns. https://wowup.io/guide/my-addons/overview (SECONDARY). CurseForge app internals UNVERIFIED | New/updated addons: reload (new files) or restart |
| Raider.IO client | n/a found | Keeps the addon (database baked into addon files) updated; 4 updates/day (00/06/12/18 UTC) via client, 1/day via Twitch. https://support.raider.io/kb/raider-dot-io-mythic-plus-addon (VERIFIED). Reload requirement not stated on the page | Not stated; implied yes (data is in Lua files) |
| Warcraft Logs uploader | Reads `Logs/WoWCombatLog.txt` while WoW writes; live mode uploads new entries after each combat ends | Nothing in game | No. https://warcraftlogs.com/help/start and https://www.archon.gg/wow/articles/help/uploader (SECONDARY via search) |
| RestedXP | Pure in-game addon with guides; no companion mechanism found. Paid guide content is the policy dispute (section 7) | - | - |
| Pixel readers (PixelBridge, LibSerpix, WoWCerealize, Gnomish Relay) | Screen | Nothing | No (section 4) |
| AzerothLM (LLM bridge) | SavedVariables written by `/alm scan` | `AzerothLM_Signal.lua` with LLM reply | Yes, `/reload` to see replies. https://github.com/chefm4tt/AzerothLM (VERIFIED, README) |
| wow-agent (LLM bridge, Retail/Classic variants, macOS CI) | SavedVariables ("only way to get data out"), screenshots from the Screenshots folder | none stated | `/agent sync` reloads UI to flush. https://github.com/Oighty/wow-agent (VERIFIED) |

Direct precedents for the same product idea (name collision risk: a CurseForge addon already called "WoWGPT", https://www.curseforge.com/wow/addons/wowgpt, lists Forever and an optional "desktop companion" via `/wow bridge on`; mechanism not documented there).

## 3. Live file channels

### Facts
- `/chatlog` writes `Logs\WoWChatLog.txt`; `LoggingChat([bool])` toggles it; available on Forever 1.60.1. https://warcraft.wiki.gg/wiki/MACRO_chatlog and https://warcraft.wiki.gg/wiki/API_LoggingChat (VERIFIED). Neither page says anything about flushing.
- `/combatlog` writes `Logs\WoWCombatLog.txt`; `LoggingCombat([bool])` is rate limited to 5 calls per 10 s, shared with the slash command; returns nil if limited. https://warcraft.wiki.gg/wiki/API_LoggingCombat (VERIFIED). No flush info on that page.
- Chat log timing: a 2005 Blizzard-employee post says chatlog "stores up all the chat ... doesn't write until you log out" (maybe earlier if buffer fills). https://wowinterface.com/forums/showpost.php?p=9736&postcount=7 (VERIFIED as quote, but 21 years old; current behaviour UNVERIFIED - needs a test).
- Combat log timing: patch 10.2 (Nov 2023) made the client hold combat log data and write it after combat ends, to block live overlays. mein-mmo (16 Nov 2023): https://mein-mmo.de/en/wow-has-introduced-a-nasty-trick-against-many-addons-and-programs,1057395 (SECONDARY, press). Blizzard's statement ("We intend to make changes to how the Advanced Combat Log is populated") per https://warcrafttavern.com/wow/news/blizzard-is-changing-how-the-advanced-combat-log-functions-in-dragonflight-for-season-3 (SECONDARY). I could not fetch the original Blizzard post. Whether this still holds on Forever: UNVERIFIED.
- Advanced Combat Logging (System > Network) adds fields; Warcraft Logs requires it for uploads. https://warcraftlogs.com/help/start (SECONDARY via search). It is not a delivery mechanism; Blizzard targeted it to stop overlays.
- Chat content visible to addons can become secret during encounters/PvP/restricted maps ("SecretInChatMessagingLockdown"). https://warcraft.wiki.gg/wiki/Secret_aspects (VERIFIED for the predicate; which events: UNVERIFIED).

### Can an addon write arbitrary text into the logs?
- `print()` / `AddMessage` go to the chat frame; no source confirms or denies that they reach WoWChatLog.txt. UNVERIFIED (my inference: no).
- `C_ChatInfo.SendAddonMessage` is not logged; `SendAddonMessageLogged` raises CHAT_MSG_ADDON_LOGGED (server-visible); whether either is written to WoWChatLog.txt: UNVERIFIED. https://warcraft.wiki.gg/wiki/Event:CHAT_MSG_ADDON_LOGGED
- `SendChatMessage` (255 char cap): SAY/YELL/CHANNEL need a hardware event outdoors since 8.2.5; EMOTE since 12.1.7, and Forever 1.60.1 patch notes repeat the EMOTE restriction. https://warcraft.wiki.gg/wiki/API_SendChatMessage and https://warcraft.wiki.gg/wiki/Patch_1.60.1/API_changes/notes (VERIFIED). Whispering yourself: UNVERIFIED (wiki summary mentions it but gave no content). Custom channel as private scratch: UNVERIFIED. These put text on the server and visible to others (policy: "excessive chat use" is a listed negative impact, section 7).
- Marker lines into the combat log from an addon: no API found. UNVERIFIED / likely none.

### Verdict
Game -> companion via logs is only partly proven. Chat log works for text the user types or receives (e.g. a user runs a slash/macro that emits a chat line) if the log flushes in time; flush behaviour needs an experiment on Forever/macOS. Not a reliable reload-free output channel from addon code. Warcraft Logs shows reading the combat log file live from outside is normal practice, so reading files in Logs/ is the least contentious external read (still not explicitly blessed; section 4).

## 4. Screen channels and policy

### Precedents (all need external screen capture; one-way game -> app)
- PixelBridge (addon for Forever, "ForeverPresence" Discord app): coloured strip top-left, 3 px cells, 6 rows, hold 0.25 s per frame, heartbeat 30 s; "encoded, not encrypted"; author: "I do not know how Blizzard treats this on WoW Forever"; notes screen reading is "the technique pixel bots use". https://www.curseforge.com/wow/addons/pixelbridge (VERIFIED). No bytes/s figure given.
- LibSerpix: pure Lua pixel columns, Rust reader, CBOR, "not bidirectional"; reader must capture every frame. https://github.com/alex-berliner/LibSerpix (VERIFIED). WoWCerealize: https://github.com/efskap/WoWCerealize (found in search; not fetched).
- Gnomish Relay (Forever 1.60.1, macOS supported): addon draws a coloured line, takes a screenshot via `Screenshot()`, app reads and deletes the file. The page says reading game data for an outside program "is against ToS" - the author treats their own approach as a messaging channel, not game data. https://www.curseforge.com/wow/addons/gnomish-relay (VERIFIED, author claims). `Screenshot()` has no documented hwevent restriction: https://warcraft.wiki.gg/wiki/API_Screenshot (VERIFIED) - note wiki lists save path as `_retail_\Screenshots`, so Forever path UNVERIFIED.
- wow-agent: user-triggered screenshot attach. https://github.com/Oighty/wow-agent

### Blizzard's text (what exists, nothing more permissive found)
1. UI Add-On Development Policy (2009, no later revision date shown). Rules found: free of charge; code visible; no negative impact "excessive chat use, unnecessary hard disk loading, slow frame rates" (Blizzard discretion); no advertising; no in-game donation requests; ESRB-T content; must follow ToU/EULA; Blizzard may disable functionality. Nothing on screen reading, memory, automation, data collection. https://us.forums.blizzard.com/en/wow/t/ui-add-on-development-policy/24534 (VERIFIED). The wiki mirror URL I tried returned 404.
2. Blizzard EULA (https://www.blizzard.com/en-us/legal/fba4d00f-c7e4-4883-b8b9-1b4500a402ea/blizzard-end-user-license-agreement, VERIFIED via summary): 1.C.2(ii) bans bots, defined as "any code and/or software, not expressly authorized by Blizzard, that allows the automated control of a Game"; 1.C.2(iv) bans unauthorised code that "changes or facilitates gameplay"; 1.C.6 bans unauthorised processes that "intercept, collect, read" game data, and says Blizzard "may, at its discretion, allow certain third-party user interfaces"; Section 4 says the client may monitor memory for unauthorised programs.
3. Blizzard staff post, 5 Aug 2025: prohibits software that modifies the client or bypasses security; "does not explicitly address automation, input simulation, memory reading, screen reading, or overlays"; no allowed-list. https://us.forums.blizzard.com/en/wow/t/prohibitions-on-third-party-software/2142972 (VERIFIED via summary).
4. Staff reaction on memory reading / overlays: none found. Threads about reading memory and ReShade have only player replies; the former says reps "couldn't give a solid answer". https://us.forums.blizzard.com/en/wow/t/reading-from-memory/2106164 , https://us.forums.blizzard.com/en/wow/t/devs-is-reshade-allowed/1741169 (VERIFIED, no staff answer).
5. Blizzard acted against out-of-game overlays by changing the combat log (10.2), i.e. its stance is hostile to tools that give in-fight advantage from game data, enforced technically rather than by bans (SECONDARY).
6. Forever-specific addon-policy statement: GamesRadar headline says Blizzard "confirmed access to add-ons will be restricted" in Forever, body not retrievable. https://www.gamesradar.com/games/world-of-warcraft/world-of-warcraft-forever-takes-page-out-of-retails-book-as-blizzard-confirms-access-to-add-ons-will-be-restricted-in-the-throwback-mmo/ . Details UNVERIFIED.

### Classification (my reading, not a Blizzard statement)
- Documented as allowed (by Blizzard text): addons in Lua using the public API, free of charge, code visible; user-initiated reload. SavedVariables are Blizzard's own persistence feature, and companion apps reading them (TSM, WCL addon use, WeakAuras Companion) are long-standing and have not been publicly sanctioned.
- Prohibited: memory reading, client modification/injection, bots/automated control, input or keystroke injection that automates play (EULA 1.C.2, ToU, Aug 2025 post).
- Grey (no explicit rule found; not explicitly allowed): reading `Logs/` files; screen capture of addon-drawn pixels/QR; overlay windows that do not touch the client; Blizzard-undocumented tolerance only; the EULA "not expressly authorized" wording and "monitor ... memory" clause make a ban argument possible. Authors of all screen-bridge addons say the same.
- Input automation/keystroke injection (e.g. companion typing `/reload` into the client): treat as prohibited-leaning ("automated control"); do not build it.
- Overlay apps drawn over the game window (Overwolf-style, Discord overlay): no WoW statement found. Blizzard's Diablo IV thread exists (https://us.forums.blizzard.com/en/d4/t/third-party-app-diablo-iv-overlay-is-permitted-modcheck/41715) but I did not read a staff answer; UNVERIFIED.

macOS-specific: a screen reader needs Screen Recording permission from macOS; I did not find a source in this session, mark UNVERIFIED (general platform knowledge).

## 5. Copy-paste channel

- In-game EditBox the user selects (Cmd/Ctrl+A, Cmd/Ctrl+C) and pastes into the companion; reverse direction: companion puts text on the clipboard, user pastes into an EditBox. Precedent: the user-copy popup in WoW Advisor (https://www.curseforge.com/wow/addons/wow-advisor, SECONDARY via search) and WoW AI Prompter. SimulationCraft /simc and WeakAuras import strings: I could not fetch an authoritative page (the simc wiki page did not cover it), so those two precedents are UNVERIFIED in this session beyond general knowledge.
- Size limits: `EditBox:SetMaxLetters` and `SetMaxBytes` exist; default and maximum values are not stated on the wiki pages I fetched (https://warcraft.wiki.gg/wiki/API_EditBox_SetMaxBytes, https://warcraft.wiki.gg/wiki/UIOBJECT_EditBox). Chat input is capped at 255 chars, which is a different widget. Practical EditBox paste ceiling on Forever: UNVERIFIED; test with 50 KB and 500 KB strings.
- Policy: addon only displays text; user does the copy. No third-party reading of the game. Most clearly inside the rules.
- Hardware-event note: SetSecurityDisablePaste / SetSecurityDisableSetText exist in the API; default EditBoxes accept paste, but Blizzard can block it for secure frames. UNVERIFIED for custom EditBoxes in Forever.

## 6. In-game NL understanding without a model

- Nothing shipped using embeddings or a real NL intent parser was found. Closest: CustomSearch-1.0 (keyword/operator query framework, https://www.curseforge.com/wow/addons/customsearch), LibItemDB (offline item DB, https://www.curseforge.com/wow/addons/libitemdb), EasyFind and GlobalSearch (command-palette style). All from search listings (SECONDARY); not read in depth.
- Existing addons that call themselves AI helpers (WoW Advisor, AzerMind, LamboGuide) answer with an external model or only collect data; AzerMind's page does not describe its mechanism. https://www.curseforge.com/wow/addons/azermind
- Limits:
  - Execution time: "script ran too long" threshold figures conflict (about 100 ms in a 2012 forum test; 200 ms cited on an addon page; LibAsync cites 100 ms per frame in combat). No Blizzard figure found. https://us.forums.blizzard.com/en/wow/t/script-ran-too-long-too-sensitive/1558329 (SECONDARY). Mitigation widely used: chunk work across frames (LibAsync, libfiber).
  - Memory: no hard per-addon memory cap found. Raider.IO says its addon does "large static allocations" for its database and offers a 50% cut by skipping the other faction's data. https://support.raider.io/kb/raider-dot-io-mythic-plus-addon/this-addon-is-using-too-much-memory-how-can-i-reduce-it (SECONDARY). Load cost scales with file size, since all Lua loads at startup/reload.
  - Questie: the CurseForge zip is 56.6 MB (v11.29.5, June 2026) per search summary; the GitHub repo is about 396 MB (https://api.github.com/repos/Questie/Questie, VERIFIED, but includes tooling/history). In-RAM size and load time of Questie/AtlasLoot: not found, UNVERIFIED. Measure with `/run collectgarbage() print(GetAddOnMemoryUsage("Questie"))` style tools.
  - Load-on-demand: standard TOC feature (`## LoadOnDemand: 1`); not fetched this session. UNVERIFIED here.
- Implication: a small rule/keyword intent layer and a compact lookup index in Lua is feasible; embeddings or anything model-like are not shown to be in an addon anywhere. Ship a model-free local fallback only for simple commands.

## 7. Blizzard policy on paid addons, accounts, API keys, data sent to third parties

- Free of charge: "All add-ons must be distributed free of charge." Bars "premium" versions with for-pay features, charging to download, charging for related services, or requiring payment in any form to access an add-on. Also no ads, no in-game donation requests. https://us.forums.blizzard.com/en/wow/t/ui-add-on-development-policy/24534 (VERIFIED).
- Enforcement is loose/inconsistent in US/EU: Zygor, TSM, Raid Bots, RestedXP and Warcraft Logs/Archon's addon (paid tier in the companion app, Patreon tiers) exist with no Blizzard action found; no blue post. https://us.forums.blizzard.com/en/wow/t/how-does-warcraftlogs-archons-new-addon-not-violate-blizzards-addon-development-policy/2086434 (VERIFIED: no Blizzard response in thread); RestedXP threads: https://us.forums.blizzard.com/en/wow/t/why-is-addon-like-restedxp-allowed-by-blizzard/2022911 (SECONDARY; search summary). Article by a RestedXP partner (biased) says no official statement as of 2026-10-24: https://kami-labs.fr/en/wow-forever/restedxp-interdit-wow-forever/ .
- China: a 24 Sep 2026 notice targets paid/VIP addons and pay-per-use access (per the same biased article; Blizzard's notice itself UNVERIFIED). Icy Veins reports the free-of-charge rule applies in all regions: https://www.icy-veins.com/wow/news/wow-china-cracks-down-on-paid-addons-and-paywalled-profiles/ (SECONDARY).
- External account / API key / data to third parties: the policy text has no clause on data collection or external services. Practical reading: a free addon plus a separate paid or key-based companion is the structure existing products use (TSM, WCL, Raider.IO patrons); Blizzard has not publicly ruled on it. Addon messages to third-party services leaving the machine are done by the companion, not the addon (the addon cannot connect). Privacy law (GDPR) arguments appear only in forum posts.
- Blizzard may disable any addon functionality at its discretion (rule 8).
- Safe design stance for WoWGPT: the in-game addon free and open source, no payment/donation prompts or ads inside the game, companion separate; user supplies their own model key or account (LamboGuide's pattern), plus clear disclosure of what is sent.

## Could not verify

- Whether /chatlog and /combatlog flush in near real time on Forever 1.60.1 (macOS), and whether the 10.2 "write after combat" change is still in force there.
- Whether print/AddMessage, SendAddonMessage(Logged), whisper-to-self, or custom-channel messages end up in WoWChatLog.txt; any API to write markers into the combat log.
- Exact macOS path of the live Forever game folder and WTF folder (beta `_classic_beta_`; `_forever_` hinted).
- Measured /reload time for Forever on macOS; whether a click on an addon button satisfies ReloadUI's hardware-event rule on Forever.
- Whether new files written into the addon folder are loaded on /reload on Forever 1.60.1 (documented for 9.0.1+/1.14.0+, one wiki page contradicts).
- EditBox paste size limits; /simc and WeakAuras import-string precedents (not read this session).
- Blizzard's official position on screen-reading overlays and pixel bridges (no staff statement found); Forever-specific addon policy text (GamesRadar body unreadable).
- TSM desktop app internals (how it reads SavedVariables, how often it writes AppData.lua); WeakAuras Companion file mechanics; CurseForge app behaviour; RestedXP internals.
- Questie / AtlasLoot in-memory sizes and load times; addon memory cap; Lua time limit value.
- Whether SavedVariables loss bug on Forever is fully gone on live (single-user confirmation only).
- How LamboGuide's AddOns.txt channel works in practice.
- Blizzard's China notice text itself; any Blizzard policy page revision after 2009.
