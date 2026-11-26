# 08 Quest and gear source data (ForeverDB / QuestieDB)

Run date 2026-11-23. Everything below was read in this run unless marked otherwise.
Clones (git-ignored): `.cache/questdata/foreverdb` (foreverfraddons/forever-db, commit `ebc70c0b59c659ca89e779b3505080dd1d49bd40`, 2026-11-23T08:46:10Z, "ForeverDB 2026.11.23.41 (data 62b3c7cfbf447024)") and `.cache/questdata/QuestieDB` (Questie/QuestieDB, commit `47a4756b775e8c73687fd3066d6c13f0bc43a55e`, 2026-11-23T10:59:25Z, v1.1.5). Both `--depth 1`. Questie/Questie was not cloned: its `Database/` folder no longer holds entity data (listing: Constants, Corrections, DropTables, QuestXP, Zones, QuestieDB.lua...; the data moved to QuestieDB per `PROVENANCE.md`).
Counts come from my own Python parse of `ForeverDB/ForeverDB*.lua` (tables `D.<name>`; my counts equal the `D.meta.counts` numbers in the file for all 70 tables, e.g. quest 6297, npc 15830, item 32279). CurseForge was not opened (no need; GitHub has everything).

## 1. Repositories

| Thing | Repository | Evidence |
|---|---|---|
| ForeverDB (CurseForge project 1807282, "forever-db") | https://github.com/foreverfraddons/forever-db | `README.md`: "uploads it to CurseForge (project 1807282)"; `ForeverDB/ForeverDB.toc`: `## X-Website: https://github.com/foreverfraddons/forever-db`, `## Author: Fatedfr`, `## Version: 2026.11.23.41`, `## LoadOnDemand: 1`, `## Interface: 16001, 120007` |
| QuestieDB (the only open WoW Forever entity data) | https://github.com/Questie/QuestieDB (default branch master) | `data/Forever/foreverQuestDB.lua`, `foreverNpcDB.lua`, `foreverItemDB.lua`, `foreverObjectDB.lua`, `conversion.json`; `docs/forever.md` |
| Questie addon | https://github.com/Questie/Questie | has `Questie_Forever.toc`, `FOREVER_WORK_LEFT_TO_DO.md` (listing via `gh api`) |
| Lookalikes seen, not examined in depth | ericbtaylorjr/forever-db (no licence field), alecjcn/wow-forever-db, Sempson/ForeverQuestDB (CC0-1.0, "built from player data exported by the Forever Quest Sort addon", 94 KB) | `gh search repos`, `gh api repos/<r>` |

ForeverDB package layout (README): three LoadOnDemand addons. `ForeverDB` (12 MB Lua across 4 files, capped lists), `ForeverDB_Full` (17 MB, uncapped lists, `src` bitmask), `ForeverDB_Locales` (12 MB). Read via `C_AddOns.LoadAddOn("ForeverDB")` then global `ForeverDB`.

## 2. Licences and what bundling requires

Quoted:
- `foreverdb/LICENSE-DATA.txt`: "The merged data as a whole is distributed under the GNU General Public License v3.0 (see LICENSE-GPL.txt next to this file)." Followed by the source list: QuestieDB (GPL v3, "their LICENSE.md notes that older Questie contributions were never formally licensed. Questie's name and logo are not used."), VMaNGOS "GNU GPL v2 or (at your option) any later version, used here under GPL v3", cMaNGOS classic-db GPL v3, AllTheThings MIT (copyright (c) 2026 AllTheThings WoW Addon), LegacyForever GPL v3+, Shortest Path Forever GPL v3+, pfQuest MIT (copyright 2017-2021 Eric Mauser (Shagu)), Drop Tables "data under CC BY-SA 4.0, credited as 'Drop Tables contributors, https://github.com/valcheffnet/DropTables'", plus zone borders from client terrain and "WoW Forever in-game recordings". "Wowhead is not scraped by this project."
- GitHub licence detection for forever-db is NOASSERTION (path `LICENSE-DATA.txt`); there is no root GPL file, the GPL text is shipped as `ForeverDB/LICENSE-GPL.txt` ("GNU GENERAL PUBLIC LICENSE Version 3, 29 June 2007"). The `tools/` code has no licence file I could find (unverified).
- `QuestieDB/LICENSE.md`: "All rights reserved disclaimer: Because QuestieDB and the Questie content it was built from historically never had a proper license ... when in doubt consider QuestieDB content not covered above as 'all rights reserved'." and "the Questie team is alright with others forking the repository or copying code from it under the GPLv3 terms, but we can not promise all contributors are." and "This does NOT extend to the Questie name and logo!" It lists named contributors who agreed to GPLv3 (Muehe, Logon, TheCrux/BreakBB, Drejjmit, Cheeq, TechoHunter, Yttrium) and says contributions after 21.10.2026 count as GPLv3 consent. Priority rule: file notice, then subdirectory LICENSE, then root LICENSE.md. `Questie/Questie` LICENSE.md has the same text. GitHub shows NOASSERTION for both (custom text). `gpl-3.0.md` is in the repo. I grepped `data/` and `src/` for per-file GPL notices: none found; data files start `-- AUTO GENERATED FILE! DO NOT EDIT!`. `QuestieDB.toc` line 14: `## Author: Code: Logonz Data: Muehe/TheCrux(BreakBB)/Drejjmit/Dyaxler/Cheeq/TechnoHunter/Yttrium/Everyone else`.
- Upstream licences cross-checked with `gh api repos/<r>/license`: AllTheThings MIT, pfQuest MIT, cMaNGOS classic-db GPL-3.0, legacy-forever GPL-3.0, shortest-path-forever GPL-3.0, vmangos/core GPL-2.0 (LICENSE is GPL v2; a source file header I read says "either version 2 of the License, or (at your option) any later version"), DropTables NOASSERTION (its `LICENSE` text says CC BY-SA 4.0 for `data/`, credit string as above, includes MIT-licensed Blackthornes Farmer counts).

What attribution/bundling needs in practice (my reading of GPLv3 section 5 text in the shipped `LICENSE-GPL.txt`, not legal advice):
1. Ship `LICENSE-GPL.txt` and our own GPLv3 notice with the data addon; GPLv3 s.5a: "The work must carry prominent notices stating that you modified it, and giving a relevant date." A baked, filtered, re-encoded file is a modified work: header comment with source commit hashes (ForeverDB `ebc70c0`, QuestieDB `47a4756`), build date and "filtered and re-encoded by Azeroth Oracle".
2. Keep the ForeverDB `LICENSE-DATA.txt` source list verbatim, plus `LICENSE-pfQuest.txt` and `LICENSE-AllTheThings.txt` (MIT notices must stay with copies) and the Drop Tables credit line. Drop Tables data stays CC BY-SA 4.0 (ForeverDB says so); if we keep `drop` chances derived from it we carry the credit and that licence note.
3. "Corresponding Source" for a Lua data file is the Lua itself plus the bake script; publish the bake script in the repo.
4. Do not use the Questie name or logo. Name the data "ForeverDB (merged from QuestieDB ...)".
5. Residual risks to state in the README, not solvable by us: (a) Questie historic contributions "never formally licensed"; (b) vmangos/cMaNGOS SQL dump content itself (not just their code) has no licence statement I verified; (c) Blizzard game data (client tables via wago) is Blizzard's; (d) the Wowhead point in section 5.

## 3. Data format (ForeverDB, the file we would bake from)

Files are Lua with one line per record: `t[<id>]={...}` inside `D.<table> = D.<table> or {}`. Positional arrays; trailing/inner `nil` allowed (nil often stands for 0/unknown, e.g. item `quality=nil`). A line-based parser works (I wrote one, no Lua execution needed).

| Table | Key | Value layout (1-based) | Rows |
|---|---|---|---|
| `quest` | questId | `{title, questLevel, minLevel}` (README: `title, level, minLevel`; confirmed: quest 2 = `{"Sharptalon's Claw",30,20}`) | 6297 |
| `qg` / `qe` | questId | `{"c123","o45",...}` givers / enders; c = creature, o = object. Quests started by an item have no `qg`; use `start[itemId]=questId` (822 rows) | 5671 / 5998 |
| `qx` | questId | 1 raceMask (bit 32 = Skyborne Alliance, bit 33 = Skyborne Horde; 4294967373 = Alliance, 8589934770 = Horde, 0 = all; from `QuestieDB/src/corrections/enum/expansions.lua` raceKeys), 2 classMask, 3 preQuestSingle `{ids}`, 4 preQuestGroup, 5 exclusiveTo, 6 breadcrumbFor, 7 nextQuestInChain (int), 8/9/10 creature/object/item objectives, 11 zoneOrSort, 12 questFlags, 13 specialFlags, 14 requiredSkill, 15 reputation rewards flat `{faction,value,...}`, 16 explore spots, 17 parentQuest, 18 sourceItem, 19 requiredMinRep, 20 breadcrumbs, 21 requiredSourceItems, 22-23 extra objective spots/targets (field list from README; verified on quest 93089: `{1:4294967373, 3:{94369}, 7:94946, 11:16593, 15:{2779,25}}` = Alliance, pre 94369, next 94946, zone 16593, +25 rep faction 2779) | 6080 |
| `qrw` | questId | `{moneyCopper, fullXP, {choiceItemIds}, {fixedItemIds}}`. XP is the Classic formula from RewMoneyMaxLevel (`import_base.py: full_xp`), not a Forever number, except where recordings overrode it | 4241 |
| `rew` | itemId | `{questIds}` i.e. which quests reward this item (choice and fixed mixed). Capped to 20 in `ForeverDB` | 3200 items / 4182 pairs |
| `npc` | npcId | `{name, subname, minLevel, maxLevel, rank}` | 15830 |
| `obj` | objectId | `{name}` | 12102 |
| `item` | itemId | `{name, quality, reqLevel, itemLevel, class, subclass, inventoryType, icon, allowableClass, requiredSkill, requiredSkillRank, allowableRaces, minFaction, minReputation}` (merge.py FIELDS). Client-table fields for 32010 items | 32279 |
| `drop` / `odrop` / `idrop` | itemId | flat `{sourceId, chancePer10000, sourceId, chance,...}` for NPC / object / container item; chance 0 = drops there, rate unknown; capped to best 40/30/30 | 11049 / 3758 / 2750 |
| `vend` | itemId | `{npcIds}` vendors selling it (cap 30). Prices only in `vp` (30 vendors, 423 pairs): not useful | 3933 |
| `world` | itemId | min level of a world-drop (shared loot table) | 3136 |
| `spw` | `"c123"`/`"o45"` | `{ {mapId, x, y, x, y,...}, ...}` world coordinates (MaNGOS-style yards) on map IDs 0/1/instance maps; convert in game with `C_Map.GetMapPosFromWorldPos` (README) | 15877 (c 7743, o 8134) |
| `spm` | `"c123"` | `{[uiMapId]={x,y,x,y,...}}` 0-1000 (map % x10), Forever positions | 4873 (c 4108, o 765) |
| `dng` | areaId | `{name, parentArea, {uiMap,x,y,...}}` dungeon entrances (232). Covers every expansion (Utgarde Keep, Firelands, ...), so it is NOT a "dungeons on Forever" list | 232 |
| `ind` | `"c123"` | `{areaId}` NPC lives inside a dungeon; only 115 creatures, too sparse to find dungeon bosses | 153 |
| `area` / `umap` / `umaa` | id | client AreaTable / UiMap / placement extracts | 1404/60/61 |

ID spaces (verified against client CSVs, build 1.60.1.71037 in `.cache/wago`):
- `qx[11]` zoneOrSort: positive = AreaTable ID, negative = QuestSort ID. All 108 distinct positive values exist in client `AreaTable.csv` (e.g. 16593 = "Zephras Isle", 16941 = "Crafting"); 31 negative sort IDs.
- `spm` keys are UiMap IDs: all 53 distinct keys exist in client `UiMap.csv` (2521 Zephras Isle, 2548 Riverglades, 1431 Duskwood). 0 of 5866 points on unknown maps.
- Raw QuestieDB spawns (`data/Forever/foreverNpcDB.lua`, field 7 `spawns`) are keyed by AreaTable zoneID with 0-100 coordinates (sample `[3]={'Flesh Eater',...,{[10]={{25.06,38.2},...}}}`; 10 = Duskwood). `spw` map IDs are Map.db2 IDs (36 Deadmines, 230 BRD, 533 Naxxramas...).

### Counts (ForeverDB build 2026-11-23, hash 62b3c7cf)

| Question | Count | How |
|---|---|---|
| Quests total | 6297 | `D.quest` |
| Present in a Forever source (QuestieDB or ATT; `src` bit1/bit2) | 6119 | `ForeverDB_Full` `src.quest` bitmask. Bit order is the merge order `client, questie, att, vmangos, cmangos, pfquest` (REPORT.md header); quest 2 = 62 = questie+att+vmangos+cmangos+pfquest |
| Only in classic server dumps (VMaNGOS/cMaNGOS/pfQuest), not Forever sources | 178 (ids 1-9556, 17 with a giver, many `<UNUSED>`/`<TXT>` junk) | `src` mask 40/46/44 |
| Forever-only (in QuestieDB/ATT, absent from every Classic server dump) | 1864 (ids 5669-99670; 1819 with level; 1572 with a creature/object giver) | `src`. The README says "~1,600 Forever-only" and REPORT.md says "quest 228" only-in-one-source: different definitions. Mine matches the 1600 figure in the giver sense |
| Quests not in QuestieDB's Classic base | 2053 (1600 of them have a giver) | diff vs `data/Classic/classicQuestDB.lua` (4244 ids) |
| Quests with a level / min level | 6238 / 6253 (both: 6230) | `quest[2]`, `quest[3]` |
| Usable for "what next" (has giver + level) | 5657; with a giver that has coordinates 5632 | `qg`, `spw`/`spm` |
| of which giver has a Forever-map spot (`spm`) | 1584 | the rest only have world coords (`spw`) |
| NPCs with any coordinates | 10473 of 15830 (spw 7743, spm 4108) | |
| Items with at least one source (drop, odrop, idrop, vend, rew, start, world) | 18396 of 32279 | |
| Weapon/armor items (class 2/4, slot>0) | 18746; 10370 have a source | drop 6574, object drop 2064, vendor 1997, quest reward 2305, world 3048 |
| Items id >= 200000 (new Forever ids) | 14092; 5518 with a source (drop 2410, vendor 1966, quest reward 861) | |

Quest level histogram of the usable 5657 (bucket = level//10*10): 0-9 514 (includes level 1 test/NPE-style rows), 10s 771, 20s 582, 30s 653, 40s 756, 50s 955, 60s 1419. Max quest level present 65 (one quest), levels 61, 62 also exist. Forever level cap is not in this data (unverified here).

## 4. Does the data say what a quest rewards, what bosses drop and what vendors sell?

Yes for all three, with different quality. Pre-raid scope.

Quest rewards: present (`rew` item to quests, `qrw` per quest with choice and fixed lists). 2316 quests have at least one reward item via `rew` (457 of the 1864 Forever-only quests; 2136 of the 5657 usable). `qrw`: 4241 quests, 553 with choice items, 1339 with fixed items; but for Forever-only quests `qrw` exists for only 107 and has items for only 4, so Forever-only reward items come from `rew` (ATT/QuestieDB `questRewards`), with no choice/fixed distinction. QuestieDB quest records themselves contain no reward items at all (quest key list ends at reputationReward; docs/forever-delta-base.md: "item/currency/XP/money quest rewards ... remain gaps"); the item records carry `questRewards` (467 delta-base entries) instead.
Worked examples:
1. Quest 6 "Bounty on Garrick Padfoot" (Classic quest, level 5, min 2, giver c823 Deputy Willem): `qrw[6]={0 copper, 350 XP, choices {6076,60,3070}}` = Tapered Pants, Layered Tunic, Ensign Cloak (item names from `item`).
2. Quest 92463 "The Cirrusfly Queen" (Forever-only, level 3, min 2): choices 263408 Exterminator's Vest, 263409 Gardening Pants, 263410 Watcher's Mail Chest; `qrw` = 100 copper, 320 XP. (`rew` and `qrw` agree here.)
3. Quest 88813 "The Head of the Serpent" (Forever-only, level 55, min 47, giver c239822): `rew` gives 260208 Prelate's Orb and 260209 Truesong's Hammer (quality 2, ilvl 55); no `qrw` row.

Boss and mob drops: present for NPCs (181589 (item, npc) pairs over 5839 NPCs; 11049 items). There is no boss flag you can trust: only 95 droppers have rank 3, and Edwin VanCleef (639) has rank 0. Chance 0 (rate unknown) in 35048 pairs (4634 of the 5728 pairs from Forever-only NPCs). Dungeon membership has to be derived from `spw` map ID (instance maps): 858 dropping NPCs have a spawn in a Classic instance map (per-dungeon counts: BRD 60, BRS 72, Dire Maul 64, Naxx 53, Stratholme 50 ...). Forever-only dungeons are not covered by `spw` map IDs (no spawn on maps 2720-3109), only by `ind` (e.g. Ruins of Lordaeron 15 NPCs).
Worked examples:
1. Edwin VanCleef (npc 639, level 21, Deadmines, `spw` map 36): 2874 An Unsent Letter 100%, 3637 Head of VanCleef 100%, 5193 Cape of the Brotherhood 30% (reqLvl 19, ilvl 24), 5202 Corsair's Overshirt 30%, 5191 Cruel Barb 20%.
2. Mr. Smite (level 20, Deadmines): 5192 Thief's Blade 40%, 5196 Smite's Reaver 40%, 7230 Smite's Mighty Hammer 20%.
3. Witherfang (npc 250483, Forever-only, in `ind` for Ruins of Lordaeron): 271201 Atrophic Girdle, 271202 Witherbite Bracers (rare, reqLvl 15, ilvl 20), chance 0 = rate unknown.
Caution: drop lists also include shared "world drop" pool entries with tiny chances (Rhahk'Zor lists Buccaneer's Bracers at 0.28%); filter by chance and `world`.

Vendors: present as item to vendor NPC ids (3933 items, 14964 pairs, 1129 vendors; 167 vendors are Forever-only). Vendor prices/stock are effectively absent (30 vendors). Reputation gates are on the item (`minFaction`, `minReputation`).
Worked examples:
1. Drac Roughcut (npc, level 15): 19 items incl. 2320 Coarse Thread, 2321 Fine Thread, 2604 Red Dye.
2. Archmage Alvareaux (npc 32287, Quartermaster, level 55, spm uiMap 1416 at 14.0, 63.3): 9 items, e.g. 276984 Plans: Azure Skyforged Helm, 276986 Pattern: Azure Gustwoven Hood.
3. Fevrath Skyhammer (npc 251965, Weapon Merchant, uiMap 2521 at 43.4, 23.4): 8 items, e.g. 2129 Large Round Shield, 2379 Tarnished Chain Vest.
Crafted items and auction are not in these tables (`sla`/`seff`/`ieff` hold recipe/spell/effect rows from client data, not examined for creates-item mapping).

## 5. Trustworthiness for Forever

How the Forever rows were made (all from the repos' own docs):
- QuestieDB raw `data/Forever` is the Classic Era base with coordinates converted: `docs/forever-data.md`: "The converter recognized 140,660 pairs: 13,691 converted, 123,819 unchanged ... Only Mulgore, Eastern Plaguelands, Redridge Mountains and Stormwind City have changed supported map frames." and the conversion "assumes world positions did not move; it does not discover new or relocated content." Raw Forever has the same 4244 quest ids as Classic (I diffed: identical id sets).
- New Forever content comes from a generated "delta-base" (`src/corrections/Forever/generated/foreverBase{Quest,Npc,Object,Item}.lua`) whose rows carry comments like `-- Trial of the Sea Lion : https://wowhead.com/forever/quest=272/...` (1738 quest, 5839 NPC, 636 object, 11099 item such lines). `ForeverDB/README.md` says it plainly: "QuestieDB's *generated delta-base* was built by the Questie team from Wowhead's Forever pages; set the repository variable `QUESTIE_GENERATED` to `off` to leave that part out." Our brief and earlier research treat Wowhead's terms as forbidding bulk use. Using ForeverDB data therefore carries second-hand Wowhead-derived facts (levels, giver links, spawns) that the GPL statement does not clean. Needs a decision by the owner: accept, or bake only from sources excluding the delta-base (not possible from the merged ForeverDB build; it would need a rebuild with `QUESTIE_GENERATED=off`).
- Then "traces": player traces aggregated by QuestieTrace overrides the delta-base (`foreverQuestTraces.lua`, `foreverQuestRelationTraces.lua`, `support/Forever/QuestXP/xpDB-traces.lua`). Example comment in the delta file: "Traces: 100+ players accepted it at level 26; Wowhead says 28".
- Then authored `forever*Fixes.lua`. ForeverDB adds ATT's Forever database (MIT), VMaNGOS/cMaNGOS/pfQuest Classic dumps, Drop Tables loot counts (36739 kills, 1862 mobs), in-game recordings (`recorded/`: 4 files; REPORT: `questRewardsFromGame` 196 quests) and 7 hand fixes (`fixes.json`).
- Precedence in ForeverDB (`merge.py`/README): Forever sources win any field they have; Classic servers only fill gaps; recordings override; drop rate = median of sources, replaced by recorded rate after 20 kills.

Known wrong or blended:
- Quest rewards for Classic-id quests and all `qrw` XP/money come from Classic servers (cMaNGOS formula), not Forever. Forever may have changed them (not verified either way).
- Disagreements between sources (REPORT.md): quest.minLevel 289 entries, quest.level 130, item.reqLevel 682, npc levels ~640, item.quality 250, drop rates differing more than 3x: 6776 of 231978 compared. Quest levels cannot be checked against the client: `QuestV2.csv` has only `ID,UniqueBitFlag,UiQuestDetailsThemeID` (earlier research said the same).
- One independent spot check I could make: quest 93089 "What Comes Next" is `{level 13, min 7}` in ForeverDB, equal to the earlier research page values (docs/research/03 P6, Wowhead/WarcraftDB/wiki agreed). That research is secondary to this run; I did not re-fetch those sites.
- Client cross-check: client `QuestV2.csv` (build 70959, 6626 ids) contains 5479 of ForeverDB's 6297 quests, but also 1147 ids missing from ForeverDB (1068 are >= 10000, i.e. likely Forever-new quests with no record). It is a positive signal only: real quests (e.g. 117 Thunderbrew, 349 Stranglethorn Fever) are not in `QuestV2`, so absence from it proves nothing. 818 ForeverDB quests are not in `QuestV2`.
- Junk rows: 106 quest titles match `(123)`, `UNUSED`, `<TXT>`, `<NYI>`, `TEST`. Quest 1 is `The "Chow" Quest (123)aa`. Some drop rows look odd: `Infernal` (npc 278863) lists "Arcanist Leggings" (epic, reqLevel 1); treat Forever-new item rows with nil quality/level as incomplete (item 263509 quality nil).
- Spawn positions: Classic world coordinates reused on Forever; only 4 maps re-framed. The Questie team's own `FOREVER_WORK_LEFT_TO_DO.md` says "No new gameplay validation accompanied this consolidation" and "Do not treat missing provider content as an API failure"; `docs/forever.md`: "This is not complete new Forever content". Six converted spawns stay unresolved (`forever-data.md`, e.g. Overmaster Pyron).
- Recorder coverage is thin: 4 recording files, 196 quests with recorded rewards, 85 quest-duration rows (`qwk`), 133 quest-spot rows (`qsp`).

Freshness: ForeverDB built 2026-11-23 (twice-daily GitHub Action per README; version 2026.11.23.41); QuestieDB HEAD 2026-11-23T10:59Z. ForeverDB's recorded QuestieDB ref is `e3c3bc4` (older than my QuestieDB HEAD; I only cloned depth 1 so I could not diff them).

### Bake filter for "valid on Forever"
Use `ForeverDB_Full` `src` bitmask (bit order `client, questie, att, vmangos, cmangos, pfquest, ...`, confirm per build from `D.meta.sourceList`/REPORT.md header):
1. Keep a quest/NPC/item only if `src & (client|questie|att) != 0` (drops the 178 classic-server-only quests and 5442-ish non-Forever NPCs).
2. Quest must have title not matching `^<`, `UNUSED`, `TEST`, `(\d+)`; level > 0; a `qg` creature/object giver with a coordinate, or an item start (`start`).
3. Race: map `qx[1]` to side by test of bits 77|2^32 (Alliance), 178|2^33 (Horde); Lua `bit` on 32-bit truncates bits 32/33 (QuestieDB comment in expansions.lua), so decide at bake time.
4. Strong-positive flag: quest id in client `QuestV2` or has `qx` row; flag "weak" otherwise.
5. Gear: item class 2/4, slot > 0, quality >= 2 (nil quality = unknown, keep out), reqLevel <= level cap; drop chance >= 1% (or 0 with a recorded flag); exclude NPCs spawning on raid maps 249, 309, 409, 469, 509, 531, 533 (but NPCs with no spawn row slip through, so also exclude by `world` list and by items id range check).
6. ID ranges: Forever-new ids are mostly quests >= 76000 (bulk 78000-99999), npcs >= 200000, items >= 200000. Classic ids stay < 10000 quests / < 25000 items. These are observed ranges, not documented guarantees.

## 6. Recommended compact baked format

Prototype baked from the parsed data (script in scratchpad, not in repo): quests 5305 rows with a creature giver that has coordinates, 1928 distinct giver NPCs: 389,207 bytes raw, 123,659 gzip. Gear: 5564 equippable items (class 2/4, quality >= 2, reqLevel <= 60, up to 6 sources each) over 931 source NPCs: 286,550 bytes raw (57,394 gzip), item names for them 109,623 bytes. Total under 1 MB raw; well under the 5 MB target, so no need to prune further. Gzip does not apply inside a WoW addon (files are read raw), so budget by raw size.

Suggested split into two LoadOnDemand data files:
```
-- Quests.lua
Oracle.Q[questId] = {name, questLevel, minLevel, side(0 both/1 A/2 H), zoneAreaId, giverNpcId, preQuestId or 0, nextQuestId or 0}
Oracle.QN[npcId]  = {name, "u", uiMapId, x, y}   -- 0-1000, from spm
                  | {name, "w", mapId, x, y}     -- world yards, from spw; convert with C_Map.GetMapPosFromWorldPos
Oracle.QR[questId] = {choiceItemIds..., 0, fixedItemIds...}  -- optional; or reuse the gear table inverted
-- Gear.lua
Oracle.G[itemId]  = {quality, reqLevel, itemLevel, invType, { {"q",questId}, {"d",npcId,chancePer10000}, {"v",npcId} ... }}
Oracle.GN[npcId]  = {name, minLvl, maxLvl, "u"|"w", map, x, y}   -- instance map id => dungeon name via Map table
```
Field choices follow the brief: "what next" needs id, name, level, minLevel, side, zone, giver name and map coordinates, prerequisite and chain-next; "next upgrade" needs item to typed sources with where. Keep `qx[3]` as one prerequisite only (alternatives rare; keep a list if the planner needs it) and drop objectives, reputation, flags. Quest-by-level index can be built at load time. Hold item names from `GetItemInfo` in game where cached, else keep the baked name only for sourced items (110 KB). Store dungeon identity as spawn map ID (instance maps are in client `Map.csv`).

Sources the data cannot give: crafted items (not linked), auction, quest rewards for ~1400 Forever-only quests (no `rew`/`qrw`), vendor prices, rates for 35048 drop pairs, and boss flags.

## 7. Dungeons on Forever and level ranges

- Client table `LFGDungeons` (build 1.60.1.71037, downloaded once with the documented route `/db2/LFGDungeons/csv?version=1.60.1.71037`, saved to `.cache/wago/1.60.1.71037/LFGDungeons.csv`, 76 rows): TypeID 0 dungeons: Wailing Caverns, Scholomance, Ragefire Chasm, Deadmines, Shadowfang Keep, Blackfathom Deeps, Stormwind Stockades, Gnomeregan, Razorfen Kraul, Scarlet Monastery, Razorfen Downs, Uldaman, Zul'Farak (sic), Maraudon, Sunken Temple, Blackrock Depths, Lower and Upper Blackrock Spire, Dire Maul East/West/North, Stratholme, Zul'Gurub, Onyxia, Molten Core, Blackwing Lair; battlegrounds (TypeID 5) AV/WSG/AB; plus 9 new rows in id 3267-3275: City of Dalaran, Ruins of Lordaeron, Hall of Thanes, Excavation Site: Wetlands, The Shaper's Terrace, Blackmaw Hold, Alcaz Prison, The Drowned City, Krol'dok Stronghold. (TypeID 4 rows are zone/random entries.) Presence in a client table does not prove they are enabled at launch.
- `Map.csv` (build 70959) additionally lists Forever instance maps: Demon Fall Canyon (2784), The Searing Basin (2720), Shadow Hold, Burning of Andorhal, Starfall Barrow Den, Karazhan Crypts, Scarab Dais, Scarlet Enclave, Nightmare Grove, Crystal Vale, Storm Cliffs, The Tainted Scar etc. Which are open at launch: unknown.
- Level ranges: not found. `LFGDungeons` has `MentorCharLevel` 0 for classic rows, and `ContentTuning.csv` (build 70959, 100 rows) has no min/max for dungeons except `LfgMinLevel/LfgMaxLevel` 27/27 for Ruins of Lordaeron (CT 5256); `MinLevelSquish/MaxLevelSquish` per dungeon (e.g. Wailing Caverns 17, Deadmines 16) are a scaling field, not a verified entry range. Treat dungeon level ranges as unknown; the NPC level range of each dungeon's mobs (`npc` minLevel/maxLevel via `spw` map) is the only derivable proxy.

## Could not verify

- CurseForge pages (not opened; relied on repo README/TOC for the project id).
- Whether VMaNGOS/cMaNGOS SQL dump contents (not code) are licensed GPL; GPL-2.0-or-later was confirmed only for a source file header.
- The accuracy of any Forever quest level, reward, drop rate or position against the live game or against primary client data (no client table carries them).
- Which Forever dungeons and levels are live at launch.
- The `e3c3bc4` to `47a4756` QuestieDB delta (shallow clone).
- Whether `tools/` in forever-db has a licence.
- Crafted-item links (`seff`/`ieff`/`sla`) and any use of `qwk`, `qsp`, `qsrc`.
- Questie/Questie not cloned (its `Database` folder holds no entity data).
- Whether 6297 minus junk quests all exist in the game: the 1068 client-known ids >= 10000 absent from ForeverDB and the 818 not in `QuestV2` could not be classified.
