# 03 - WoW Forever knowledge sources (research notes)

Research date: 2026-11-23. Every claim below comes from a page or API response fetched in this session; URL given. Nothing is from memory. "Client data" = wago.tools DB2 CSV export of product `wowf` (Forever), exact build **1.60.1.71037** (created 2026-11-20 18:22 UTC), https://wago.tools/api/builds (product list shows `wowf`, 16 builds, first 1.60.1.70245 on 2026-10-13, launch-day build 1.60.1.70790 on 2026-11-04). Era comparison uses product `wow_classic_era` build 1.15.9.70576.

Method caveats: wago CSVs were downloaded with curl from the documented route `/db2/{table}/csv?version=...` (permitted by https://wago.tools/robots.txt and https://wago.tools/llms.txt). Wowhead db pages block plain curl (HTTP 403) so they were read in the browser pane; Wowhead's tooltip JSON endpoint `https://nether.wowhead.com/forever/tooltip/{spell|item|quest}/{id}` answered plain curl. Wowhead skill colours = `"colors":[orange,yellow,green,grey]` in the page source. Client DB2 `SkillLineAbility.TrivialSkillLineRankLow/High` = yellow start / grey; green = midpoint (confirmed: Rough Grinding Stone client 45/85, Wowhead 25/45/65/85). Orange (required skill) is NOT in the client DB2 export (MinSkillLineRank is 1 for 514 of 526 Blacksmithing rows), so orange cannot be settled by primary data.

---------------------------------------------------------------------
## 1. Candidate sites and per-site record

Legend: MR = machine-readable. Terms = what I actually read.

| # | Site | Forever content confirmed (page fetched) | MR | Automated access / reuse terms | Freshness (newest Forever item seen) | Trust |
|---|------|---|---|---|---|---|
| 1 | **wago.tools** (client data) | Product `wowf` builds listed at https://wago.tools/api/builds; DB2 tables (SkillLineAbility, SpellName, SpellReagents, SpellEffect, ItemSparse, Item, Map, AreaTable, QuestV2...) downloaded for 1.60.1.71037 | **Yes**: `/api/builds`, `/api/builds/latest`, `/db2/{table}/csv?version=`, `/api/files` (https://wago.tools/llms.txt) | robots.txt (https://wago.tools/robots.txt): disallow all except `/api/`, `/llms.txt`, `/apis/`, `/db2/*/csv`; "Do not crawl the DB2 browser, paginated HTML tables, or diff pages". AI agents explicitly pointed to API/CSV. No licence text read. | Build 1.60.1.71037 created 2026-11-20; 16 wowf builds since 2026-10-13 | Primary (Blizzard client data). Missing tables for Forever: TrainerSpell/Trainer/SkillTiers return "Table not found"; SpellLevels has no rows for rank spells; QuestV2 has no quest level. |
| 2 | **Blizzard WoW site** worldofwarcraft.blizzard.com | News list https://worldofwarcraft.blizzard.com/en-us/news ; launch post https://worldofwarcraft.blizzard.com/news/24315820/world-of-warcraft-forever-now-live ; hotfix post https://worldofwarcraft.blizzard.com/news/24315281/wow-forever-hotfixes-november-20-2026 | No (HTML only; no Forever API found) | Not read. | Hotfix post dated Nov 21 2026 (covers Nov 5-20). | Primary for announcements/hotfixes. No 1.60.1 patch-notes page found (launch post links none; WebSearch found only beta forum build notes). |
| 3 | **Wowhead Forever** https://www.wowhead.com/forever | Yes, full database. URL prefix `/forever/` e.g. `/forever/spell=3326`, `/forever/item=250615`, `/forever/quest=93089`, `/forever/npc=`; news https://www.wowhead.com/forever/news ; guide https://www.wowhead.com/forever/profession-leveling-guides/blacksmithing | Semi: public tooltip JSON `nether.wowhead.com/forever/tooltip/...` (name, tooltip HTML, quality); colours/quick-facts only in page HTML | robots.txt (https://www.wowhead.com/robots.txt) disallows ClaudeBot, GPTBot, anthropic-ai, CCBot etc. Terms (https://corp.fanbyte.com/legal/terms, last updated May 14 2025): forbids "spiders, robots, crawlers, data mining tools", "mirror or frame", reproduce/distribute; API use only "solely for your own internal use". Not usable as a bulk source for a distributed addon. | News posts "13 hr" old on 2026-11-23; guide dateModified 2026-11-04 | High accuracy (matched client on every recipe I checked (24)), restrictive terms |
| 4 | **warcraft.wiki.gg** https://warcraft.wiki.gg/wiki/WoW_Forever | Forever overview and new-zone/raid pages (e.g. https://warcraft.wiki.gg/wiki/Riverglades "exclusive to WoW: Forever", https://warcraft.wiki.gg/wiki/Barrow_Deeps_(instance), https://warcraft.wiki.gg/wiki/Forever_blacksmithing_plans). Item/recipe pages for old items are Classic-Era values, not Forever (see probe). | MediaWiki (API/dumps not tested); pages 403 to plain curl | robots.txt (https://warcraft.wiki.gg/robots.txt): `Content-Signal: search=yes, ai-train=no, use=reference`; ClaudeBot, GPTBot, CCBot etc. disallowed. Page footer: CC BY-SA 4.0 (seen in Barrow Deeps page fetch). | Barrow Deeps page last modified 2026-10-07 (before launch); Forever blacksmithing plans 2026-10-28; Coarse Grinding Stone 2026-07-17; Silver Skeleton Key 2026-09-18 | Good for lore/structure; stale/wrong for Forever recipe numbers |
| 5 | **WarcraftDB Forever** https://forever.warcraftdb.com | Yes. Quest https://forever.warcraftdb.com/data/quest/93089 ; spell https://forever.warcraftdb.com/data/spell/3326 (JS-rendered; needs a browser). Launched with the Lexicon Client, post dated 2026-11-05 https://www.warcrafttavern.com/forever/news/help-build-a-better-database-for-wow-forever-with-the-lexicon-client/ | Sitemaps (https://forever.warcraftdb.com/sitemap.xml: quest, item, spell, npc...); undocumented tooltip JSON `/api/v1/tooltip/{type}/{id}` answers curl. No documented API. | robots.txt allows all. But "Terms of Content Use" (read in page): personal non-commercial use only; may not use content "in any manner that (i) is a source of or substitute for the Service... These restrictions apply to any robot, spider, scraper, web crawler". Not reusable in a distributed addon. | Footer (c) 2026 Lexicon Gaming; no dated Forever item found on item pages | Matches client on every probe |
| 6 | **wow-professions.com** https://www.wow-professions.com/forever/blacksmithing-leveling-guide | Forever BS 1-300 guide (fetched) | No | robots.txt allows normal crawl except `?` URLs and named SEO bots. No terms text read. | Guide page has no date (only (c) 2026) | Medium: figures differ from Icy Veins/client in places; undated |
| 7 | **Icy Veins** https://www.icy-veins.com/wow-forever/blacksmithing-leveling-guide | Forever BS guide, 1-225 only; "Last Updated Nov 4, 2026", changelog "03 Nov. 2026: Guide created"; 225-300 says "We don't yet have enough information" (fetched in browser; plain fetch 403) | No | robots.txt allows `/`; terms not read | 2026-11-04 | Medium-high; incomplete |
| 8 | **RankedBoost** https://rankedboost.com/world-of-warcraft/forever/professions/blacksmithing-leveling/ | Forever BS guide, "Last updated November 18, 2026 (published October 8)"; says craft counts and colours are estimates; says level/gold per rank "not confirmed yet" | No | robots.txt: disallows `/wp-json/`, `?` URLs | 2026-11-18 | Medium; ad site; rank-cap bands only |
| 9 | **MetaForge** https://metaforge.app/wow-forever/database/recipes/plans-huge-thorium-battleaxe | Forever recipe DB; shows both "Forever" and "Classic Era" tooltips side by side for one item (Battleaxe plans: Forever Requires Blacksmithing 255, Classic Era 280) | Not documented | Not read | Undated | Good; matches client |
| 10 | **Metabot** https://metabot.gg/en/wow-forever/items/huge-thorium-battleaxe | Forever item page; states source data "WoW Forever client 1.60.1.70790" (launch-day build, older than 71037); shows Classic Era vs Forever diff (114-172 @3.3 vs 121-183 @3.5) | Page links "For AI Agents" (not read) | Not read | Data = build 70790 (2026-11-04) | Good but one build behind |
| 11 | **Mobalytics WoW Forever** https://mobalytics.gg/wow-forever/guides/blacksmithing-profession-guide | Guide "Nov 12, 2026" (browser). States Forever "changed the skill ranges on a HUGE number of older Blacksmithing recipes... older leveling guides might have you crafting items that no longer give skill points." No recipe path. | No | Not read | 2026-11-12 (other guides Nov 18) | Medium |
| 12 | **Dving.net** https://dving.net/guides/wow-forever-blacksmithing-guide | Last Updated 13 Nov 2026; "details come from beta build 1.60.1"; vague route; trainer thresholds "player reports" | No | Not read | 2026-11-13 | Low-medium |
| 13 | **ForeverDB addon** https://www.curseforge.com/wow/addons/forever-db | CurseForge addon, GPLv3, "Updated 5 hours ago" (v2026.11.23.41, 2026-11-23). Self-updating DB of drops/vendors/quests/NPCs; claims ~26,800 items, 6,000 quests, ~1,600 Forever-only quests. Built from QuestieDB (GPL-3.0, "only open data with WoW: Forever content"), VMaNGOS/cMaNGOS (classic servers), pfQuest (MIT), in-game recorder. States "Wowhead is not scraped. Their terms forbid it." | Yes (Lua addon data) | GPLv3: reusable with licence obligations | 2026-11-23 | Open, but blended with Classic server data; not primary. Contains no recipe/skill-colour data per its description. |
| 14 | **Warcraft Tavern** https://www.warcrafttavern.com/forever/guides/blacksmithing-plans | Forever news/guides (launch-adjacent articles; plans guide HTTP 200, not read in detail) | No | Terms at https://www.warcrafttavern.com/terms-of-use/ (not read) | Lexicon article 2026-11-05 | Medium; owns WarcraftDB |
| 15 | **Wowhead Classic / classic-era DBs** (e.g. https://www.wowhead.com/classic) | Not checked for Forever. Classic Era client data (wago `wow_classic_era` 1.15.9.70576) differs from Forever, see section 3 | - | - | - | Do not use for Forever numbers |
| 16 | **wowdb.com** | https://www.wowdb.com/quests/93089 returned HTTP 404 (wiki.gg links it for Forever quest 93089) | - | - | - | No Forever data found |

### Commercial / low-trust boosting-service sites (flag, do not build from)
Fetched/seen; all sell boosts alongside guides. Dates are the newest metadata I read:
- ExpCarry https://expcarry.com/wow-forever-blacksmithing-guide (dateModified 2026-11-22). It says Apprentice needs character level 5, contradicting Icy Veins/wow-professions (none).
- LFCarry https://lfcarry.com/guides/wow-forever-quests (2026-11-11)
- TimeSaver https://timesaver.gg/blog/wow-forever-riverglades-zone-guide (2026-11-16)
- SkyCoach https://skycoach.gg/blog/wow-forever/articles/forever-blacksmithing-guide (2026-11-06)
- BoostRoom https://boostroom.com/blog/wow-forever-barrow-deeps-raid-guide-bosses-loot-and-preparation (2026-09-15, pre-launch)
- Overgear https://overgear.com/guides/wow-forever/new-zones-overview, EpicCarry, KingBoost, LepreStore, Grindout (listed in search results; several return 403; not read in full). Wowvendor, mmonster, koroboost, conquestcapped not encountered in results; not checked.
Search-result summaries claiming a boss list of "six" vs "eight" for Barrow Deeps came from booster pages and a search digest; I did not rely on them (the wiki page I fetched lists eight encounters but its infobox/intro disagree on player count: 10 vs 20).

---------------------------------------------------------------------
## 2. Machine-readable summary
- Best bulk, licensed-for-automation: wago.tools CSV/API (its own llms.txt invites it).
- Open licence: ForeverDB/QuestieDB (GPL), warcraft.wiki.gg (CC BY-SA 4.0 text, but robots.txt reserves AI training; `use=reference`).
- Public JSON but terms forbid use: Wowhead nether tooltip, WarcraftDB `/api/v1/tooltip`.

---------------------------------------------------------------------
## 3. Accuracy probe (8 facts)

Reference ("client") = wago `wowf` 1.60.1.71037. W = Wowhead Forever. WDB = WarcraftDB Forever. Wiki = warcraft.wiki.gg. IV = Icy Veins. WP = wow-professions. RB = RankedBoost. MB = Metabot. MF = MetaForge.

**P1. Coarse Grinding Stone: yellow / grey skill (spell 3326, reagent 2x Coarse Stone)**
- Client 71037: yellow 50, grey 90. Client launch build 70790: grey 75 (changed by build 71037).
- Blizzard hotfix post (Nov 10 entry): "Coarse Grinding Stone skill-ups now go to 90 (was 75)" https://worldofwarcraft.blizzard.com/news/24315281/wow-forever-hotfixes-november-20-2026
- W: 50/50/70/90 (matches). WDB: difficulty 50 50 70 90 (matches).
- Wiki: "Skill: 75 75 87 100" (https://warcraft.wiki.gg/wiki/Coarse_Grinding_Stone, edited 2026-07-17) = Classic Era value (era client 75/100). **DISAGREES.**
- Guides: IV 50-67 crafts; WP 50-75; RB 50-79; ExpCarry "through 90" (post-hotfix). Ranges are guide choices, not thresholds.
- Settled by primary data: yes (client + Blizzard hotfix).

**P2. Rough Bronze Leggings: yellow / grey**
- Client: 120 / 150, reagent 6x Bronze Bar. W: 80/120/135/150 (matches, requires 80).
- Wiki: "Skill: 105 145 160 175" (https://warcraft.wiki.gg/wiki/Rough_Bronze_Leggings) = Classic Era (era client 145/175). **DISAGREES.**
- Settled: yes (client).

**P3. Silver Skeleton Key (spell 19666) vs Silver Rod (7818): reagents and colours**
- Client: Key = 1 Silver Bar + 1 Rough Grinding Stone, yellow 75 / grey 95. Rod = 1 Silver Bar + 2 Rough Grinding Stone, yellow 80 / grey 85.
- W: Key 75/75/85/95, reagents Silver Bar + RGS (matches); Rod 75/80/82/85, Silver Bar + RGS (2) (matches).
- Wiki Key: "Skill: 100 100 110 120", 1 Silver Bar + 1 RGS (reagents match, thresholds = Classic Era). **DISAGREES on thresholds.**
- Guides: W-guide uses "Silver Skeleton Key 75-80, 5 crafts, 5 Silver Bar + 5 RGS" (consistent). WP uses "Silver Rod 75-80, 5 crafts, 5 Silver Bar + 10 RGS" (consistent). IV mentions Silver Rods as an option.
- Settled: yes (client).

**P4. Green Iron Bracers (3501): yellow / grey and reagents**
- Client: yellow 165, grey 190, 6x Iron Bar + 1x Green Dye. W: 140/165/177/190, Iron Bar (6) + Green Dye (matches).
- Guides: W-guide 165-183 (31 crafts, 186 Iron Bar, 31 Dye: consistent); WP 140-175 (40 crafts, 240 Iron Bar: consistent counts, starts at orange); IV 165-175 (15 crafts); RB 165-175 (13 crafts, 78 bars). Differing stop points are choices; none contradicts the client.
- Settled: yes.

**P5. Blacksmithing trainer ranks (skill needed / character level / cost)**
- Skill needed 50 / 125 / 200: W spells 3100/3538/9785 "Requires Blacksmithing (50|125|200)", training cost money=500/5000/50000 copper (Journeyman 5s, Expert 50s, Artisan 5g). IV, WP, ExpCarry, Dving ("player reports") all say 50/125/200. Agree.
- Character level 10 / 20 / 35: IV, WP, ExpCarry, Dving agree; **no primary source found** (wago TrainerSpell table not present for Forever; W spell pages show no level line). RB: "level and gold each rank needs are not confirmed yet".
- Apprentice character level: IV "None", WP "no level requirement in Forever", **ExpCarry table says 5**. **DISAGREEMENT, unresolved** (ExpCarry is a booster).
- Skill caps 75/150/225/300: IV, RB, ExpCarry agree.
- Settled: skill thresholds and costs yes (W page data, plausible client-derived but not independently verified in wago); character-level thresholds NO.

**P6. Quest "What Comes Next" (Alliance, id 93089, Zephras Isle): level / minimum level / XP**
- W browser page: Level 13, Requires level 7, Side Alliance, Added in patch 1.60.1. WDB: LEVEL 13, MINIMUM LEVEL 7, 90 XP, +25 reputation High Order. Wiki https://warcraft.wiki.gg/wiki/What_Comes_Next: "13 (Requires 7)", XP 90, +25 rep. All agree. (The Horde twin, id 93090, shows XP 460 on the wiki vs Alliance 90 - a within-wiki oddity, not checked on other sites.)
- Wowhead plain fetch showed no level lines; the browser render did. Wowhead's own fetch summarisation was therefore unreliable here.
- Settled by primary data: NO (quest level is not in the wago QuestV2 export; QuestV2 has only 82 KB of unique-bit data).

**P7. Thorium Poleaxe (new Forever item, spell 1252364, item 250615): stats and recipe**
- Client: itemLevel 57, RequiredLevel 52, delay 3400 (speed 3.40), Bonding 2 (BoE), quality 3 (rare), stat types Agility/Stamina/Strength; recipe yellow 280 / grey 305, reagents 20 Thorium Bar, 6 Heavy Thorium Bar, 10 Azerothium Bar, 4 Living Essence, 4 Rugged Leather.
- W (tooltip JSON and page): Item Level 57, BoE, 133-200 damage, speed 3.40, +13 Strength, +25 Agility, +10 Stamina, Requires Level 52, sell 5g47s52c (client SellPrice 54752 matches), recipe colours 260/280/292/305, same reagents, "Added in patch 1.60.1".
- WDB tooltip API: same stats and sell price.
- Wiki https://warcraft.wiki.gg/wiki/Forever_blacksmithing_plans (edited 2026-10-28): "Thorium Poleaxe: Skill 260, Source ?" , no reagents. Consistent with W orange 260 but incomplete.
- Settled: yes for types/ilvl/levels/reagents (client). Exact stat magnitudes (+13/+25/+10) are scaled from client "StatPercentEditor" and were not recomputed; W and WDB agree with each other.

**P8. Huge Thorium Battleaxe (existing item changed in Forever): damage, speed, recipe skill**
- Client: itemLevel 56, RequiredLevel 51, delay 3500; recipe yellow 280 / grey 305, reagents 40 Thorium Bar, 6 Dense Grinding Stone, 6 Rugged Leather.
- MB (build 70790): Forever 121-183 @3.5 (43.5 dps), recipe at skill 255; Classic Era 114-172 @3.3. MF: Forever requires Blacksmithing 255; Classic Era 280 (same plans). Both agree with each other and the client reagents.
- Blacksmithing skill 255 = orange (required), client table holds yellow 280, so MF/MB's 255 is not contradicted but not primary-verifiable.
- No disagreement among MB, MF and client on verifiable fields.

### Extra whole-profession check (client, not a single fact)
Comparing Blacksmithing (skill line 164) in `wowf` 1.60.1.71037 against `wow_classic_era` 1.15.9.70576: 526 vs 324 abilities; 208 Forever-only, 6 Era-only; **186 shared recipes have different yellow/grey values** (e.g. Copper Chain Belt 75/115 -> 70/110, Runed Copper Belt 110/150 -> 85/125, Rough Bronze Leggings 145/175 -> 120/150, Heavy Grinding Stone 125/150 -> 100/125). Reagent lists changed on a few (Rough/Coarse/Heavy Weightstone, Runed Copper Pants). Classic Era guides and any Classic-sourced page are therefore wrong for many Forever steps. Mobalytics, Dving and MetaForge say the same in prose.

### All-recipe cross-check, Wowhead vs client
I compared 24 Blacksmithing recipes (colours, 16 of them with reagents): every yellow and grey value matched the client. No disagreement found between Wowhead and client.

### Disagreement list
1. Wiki vs client/Wowhead/WDB: Coarse Grinding Stone 75/100 vs 50/90 (P1).
2. Wiki vs client/Wowhead: Rough Bronze Leggings 145/175 vs 120/150 (P2).
3. Wiki vs client/Wowhead: Silver Skeleton Key 100/120 vs 75/95 (P3).
4. Apprentice character level: ExpCarry 5 vs IV/WP none (P5), unresolved.
5. Quest-level, trainer character levels: all sites agree but unverifiable against primary data.
6. Guides that predate the Nov 10 hotfix (WP 50-75 Coarse Grinding Stone, IV 50-67 and others) end Coarse Grinding earlier than the 90 grey now in client; guide choice, not an error.
7. Wiki internal: Barrow Deeps player limit 10 (infobox) vs 20 (intro).
8. Metabot data is launch build 70790; client now 71037 (differs on Coarse Grinding Stone grey 75 -> 90, plus two new-ability rows 1230171, 1263041).

---------------------------------------------------------------------
## 4. Profession leveling for Forever: Blacksmithing

Guides found with Forever-specific content:
- Wowhead "WoW Forever Blacksmithing Leveling Guide 1-300", last updated Nov 4 2026: https://www.wowhead.com/forever/profession-leveling-guides/blacksmithing (complete 1-300 table; listed trainer-or-known source per step; no rank/level thresholds)
- Icy Veins, last updated Nov 4 2026, 1-225 only (225-300 explicitly absent): https://www.icy-veins.com/wow-forever/blacksmithing-leveling-guide
- wow-professions (undated): https://www.wow-professions.com/forever/blacksmithing-leveling-guide
- RankedBoost, Nov 18: https://rankedboost.com/world-of-warcraft/forever/professions/blacksmithing-leveling/
- Dving, Nov 13 (vague): https://dving.net/guides/wow-forever-blacksmithing-guide
- Mobalytics, Nov 12 (overview, no route): https://mobalytics.gg/wow-forever/guides/blacksmithing-profession-guide

Differences from Classic: yes, large. Primary evidence in section 3 (186 of ~318 shared recipes shifted, 208 new recipes in Forever, camp stations at 20/140/300 per Mobalytics/Dving, Merchant's Favor plans). Comparable Classic guide for contrast: https://www.warcrafttavern.com/guides/blacksmithing-1-300/ (not fetched; listed only).

### Benchmark 1-200 path (Wowhead guide, as stated; skill ranges, crafts, materials)
Source: https://www.wowhead.com/forever/profession-leveling-guides/blacksmithing (fetched; dateModified in source 2026-11-04T11:29:06-06:00)

| Skill | Recipe | Crafts | Materials as stated |
|---|---|---|---|
| 1-30 | Rough Sharpening Stone | 32 | 32 Rough Stone |
| 30-65 | Rough Grinding Stone | 42 | 84 Rough Stone |
| 65-75 | Copper Chain Belt | 10 | 60 Copper Bar |
| 75-80 | Silver Skeleton Key | 5 | 5 Silver Bar, 5 Rough Grinding Stone |
| 80-90 | Rough Bronze Leggings | 10 | 60 Bronze Bar |
| 90-100 | Runed Copper Belt | 13 | 130 Copper Bar |
| 100-105 | Heavy Sharpening Stone | 5 | 5 Heavy Stone |
| 105-110 | Runed Copper Belt | 10 | 100 Copper Bar |
| 110-125 | Rough Bronze Leggings | 15 | 90 Bronze Bar |
| 125-129 | Iron Buckle | 6 | 6 Iron Bar |
| 129-140 | Bronze Warhammer | 11 | 88 Bronze Bar, 11 Strong Flux, 11 Medium Leather |
| 140-147 | Patterned Bronze Bracers | 17 | 85 Bronze Bar, 34 Coarse Grinding Stone |
| 147-155 | Green Iron Bracers | 8 | 48 Iron Bar, 8 Green Dye |
| 155-165 | Green Iron Leggings | 12 | 96 Iron Bar, 12 Heavy Grinding Stone, 12 Green Dye |
| 165-183 | Green Iron Bracers | 31 | 186 Iron Bar, 31 Green Dye |
| 183-190 | Heavy Mithril Gauntlet | 7 | 42 Mithril Bar, 28 Mageweave Cloth |
| 190-200 | Golden Scale Bracers | 16 | 80 Steel Bar, 32 Heavy Grinding Stone |

Totals are not printed by the guide for 1-200; I did not sum them. Per-craft reagent counts in every row match client SpellReagents (checked: Rough Grinding 2 stone, Copper Chain Belt 6, Silver Skeleton Key 1+1, Rough Bronze Leggings 6, Runed Copper Belt 10, Heavy Sharpening Stone 1, Bronze Warhammer 8+1+1, Patterned Bronze Bracers 5+2, Green Iron Bracers 6+1, Green Iron Leggings 8+1+1, Heavy Mithril Gauntlet 6+4, Golden Scale Bracers 5+2). Observation only: the guide uses Runed Copper Belt twice and Rough Bronze Leggings twice in separate bands. I did not evaluate whether the route is optimal.

Second benchmark with material totals as printed (Icy Veins, 1-225): shopping list Rough Stone 90, Coarse Stone 72, Heavy Stone 60, Copper Bar 114, Bronze Bar 532, Iron Bar 90, Steel Bar 50, Mithril Bar 478, Medium Leather 44, Mageweave Cloth 60, Strong Flux 44, Green Dye 15. 1-200 steps (Icy Veins): 1-25 Rough Sharpening Stone x30; 25-50 Rough Grinding Stone x30; 50-67 Coarse Grinding Stone x36; 67-75 Runed Copper Gauntlets x8; 75-80 Runed Copper Belt x5; 80-95 Rough Bronze Leggings x15; 95-100 Patterned Bronze Bracers x5; 100-112 Heavy Grinding Stone x20; 112-125 Patterned Bronze Bracers x13; 125-150 Bronze Warhammer x25; 150-165 Bronze Warhammer x19; 165-175 Green Iron Bracers x15; 175-185 Golden Scale Bracers x10; 185-200 Heavy Mithril Gauntlet x15.

wow-professions 1-150 / 150-215 stated totals: 90 Rough Stone, 20 Silver Bar, 132 Coarse Stone, 300 Bronze Bar, 60 Heavy Stone, 60 Iron Bar, 10 Green Dye; 180 Iron Bar, 30 Green Dye, 32 Solid Stone, 100 Steel Bar, 60 Heavy Stone, 276 Mithril Bar, 24 Heavy Leather, 12 Citrine.

RankedBoost 1-200 sum of its stated crafts (my arithmetic, not printed): 272 crafts.

---------------------------------------------------------------------
## 5. Recommended five sources, ranked

1. **wago.tools client data (`wowf` product)** - tie-breaker of record. Evidence: build 1.60.1.71037 (2026-11-20) CSVs gave exact yellow/grey and reagents for 526 Blacksmithing abilities and settled P1-P3, P7; Wowhead matched it on all 24 recipes checked; its own llms.txt invites API/CSV use. Gaps: no orange/required skill, no trainer table, no quest levels.
2. **Blizzard WoW news/hotfix posts** (worldofwarcraft.blizzard.com). Evidence: the Nov 21 hotfix post explicitly records post-launch changes (Coarse Grinding Stone to 90; Bronze Mace BoE) that explain differences between builds and between guides. Use as the change-log of record.
3. **Wowhead Forever** (database + guides). Evidence: matched client on every tested recipe, item, and quest; the only source with orange/required skill and quest "requires level" together; guide complete 1-300. Constraint: terms and robots.txt forbid automated use, so use for manual spot-checks and benchmarks, not bulk ingestion.
4. **ForeverDB / QuestieDB (open, GPLv3)**. Evidence: CurseForge page shows an update on 2026-11-23, ~6,000 quests and ~1,600 Forever-only quests, openly licensed, addon-ready. Weakness: blended with Classic server databases; contains no profession skill-colour data; verify quest levels against Wowhead/WarcraftDB.
5. **Icy Veins Forever guides** (with wow-professions as cross-check). Evidence: IV dated and changelogged (Nov 4), includes trainer tables and map pins; wow-professions agrees on trainer thresholds. Weakness: IV stops at 225, both predate the Nov 10 hotfix. Runner-up/audit tool: MetaForge/Metabot (show Forever vs Classic Era diffs, Metabot cites its build number).

Excluded: warcraft.wiki.gg for numbers (Classic Era values, 2026-07/09 edit dates; keep for lore/structure); WarcraftDB (strong data, but its terms forbid substitute/automated use); all boosting sites.

---------------------------------------------------------------------
## 6. Could not verify
- Orange (required) skill for any recipe from client data (not in the wago export).
- Character-level requirements for Journeyman/Expert/Artisan (10/20/35) and Apprentice (none vs 5): wago TrainerSpell/Trainer tables return "Table not found" for Forever; no Blizzard page found.
- Quest levels from client data (QuestV2 has none); quest probe is a 3-site agreement only.
- Exact numeric stat values of Thorium Poleaxe beyond W/WDB agreement (client stores stat percentages).
- Any raid-item probe: Barrow Deeps and Hyjal Summit open December 9 (Blizzard launch post); the wiki page lists no loot; no named raid item stats found. A crafted item was used instead.
- Whether Blizzard has a Forever Game Data API; Blizzard terms; Icy Veins, RankedBoost, MetaForge, Metabot, Mobalytics, wow-professions terms of use; Metabot "For AI Agents" page; warcraft.wiki.gg MediaWiki API/dump availability for Forever.
- A dated "newest Forever page" for warcraft.wiki.gg Forever pages, WarcraftDB, wow-professions, MetaForge.
- wowvendor, mmonster, koroboost, conquestcapped sites (not encountered); Overgear, EpicCarry, KingBoost blocked (403), content not read.
- Classic Era Blacksmithing guide path (Warcraft Tavern page was only listed in search results).
- Whether the Wowhead guide route is optimal, or whether its 1-200 route stays valid after later hotfixes (it predates the Nov 10 Coarse Grinding Stone change).
- Wowhead and Icy Veins `last updated` after Nov 4 for the profession guides; Wowhead guide Dec 9 "Forever Global Raid Launch" item year not shown on the Forever landing page.
- Cached copies of wago CSVs are at the session scratchpad (not part of the deliverable).
