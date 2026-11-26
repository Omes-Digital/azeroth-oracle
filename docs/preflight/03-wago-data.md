# Preflight 03: wago.tools client data for `wowf` and the three recipe fixtures

Run date 2026-11-23. Everything below was fetched or computed in this run unless marked otherwise. Nothing was compared with Wowhead (not allowed), so "client value" means "what the DB2 export says", not "what the game shows".

Cache: `.cache/wago/1.60.1.70959/` and `.cache/wago/1.60.1.71037/` (directory name is the FULL dotted version; another preflight task shares the 71037 directory, so `SkillLine.csv` and `SkillLineAbility.csv` there were first fetched by it; I re-fetched both for 71037 and `cmp` showed byte-identical). All CSV are UTF-8, header row first, comma-separated, quoted only when needed. Parse with a real CSV reader.

## 1. llms.txt and robots.txt (quoted)

`https://wago.tools/llms.txt` (fetched 2026-11-23). Documented routes and rules:
- "AI agents should use API routes and CSV downloads instead of crawling web pages."
- `/api/builds`: "Discover available products and full version strings. Results are grouped by product."
- `/api/builds/latest`: "the latest processed, non-background-download build for each product." Also `/api/builds/{product}/latest`.
- `/db2/{table}/csv`: "Download table data directly ... This is the permitted exception under /db2; do not visit /db2, /db2/{table}, /db2/{table}/diff, or /db2-diff to scrape data or discover links." Table name without `.db2`. "Table availability and columns depend on the selected version."
- Pinning: "Use ?version={version} to select an exact version. ?build={version} is an alias and also requires the full dotted string." "Do not pass only the final numeric build component." `?product={product}` / `?branch={product}` selects the latest processed public build of a product and "Product selection takes priority over version selection. Use one selection method at a time; omit product and branch when pinning an exact version."
- "Without either selector, the default is the highest available processed public version ordered by its numeric version components, across products." So an unpinned request is ambiguous; always pass `version`.
- "Reuse a downloaded export instead of repeatedly requesting the same table and version." "Record the selected product and version with your results."
- `?locale=deDE` supported on CSV, default enUS.
- Other documented routes: `/api/files?product=wow&format=csv|json`, `/api/info/{fdid}`, `/api/casc/{fdid}?version=`, `/api/maps?version=`, `/api/map/{mapID}?version=`.
- `/apis/` is documented as the endpoint reference but is a JavaScript page (Laravel Ziggy route list); I did not scrape it. The llms.txt text is the documentation I relied on.

`https://wago.tools/robots.txt`: `User-agent: *`, `Disallow: /`, `Allow: /api/`, `Allow: /llms.txt$`, `Allow: /apis`, `Allow: /apis/`, `Disallow: /db2`, `Allow: /db2/*/csv$`, `Allow: /db2/*/csv?`. Comment: "only CSV exports are allowed". No licence or rate limit text is present in either file (no usage terms beyond the above). I used one request at a time with 1 s pauses, plain curl, no HTML pages.

## 2. Builds

`GET https://wago.tools/api/builds` returns an object keyed by product; `wowf` has 16 entries, each `{product, version, created_at, build_config, product_config, cdn_config, is_bgdl}`.
- `1.60.1.71037` created 2026-11-20 18:22:06, is_bgdl false. LISTED. This is the latest: `/api/builds/latest` returns wowf `1.60.1.71037` (same build_config `0acab1e6aa41b46165d2ca66853b417b`).
- `1.60.1.70959` created 2026-11-17 15:19:07, is_bgdl false. LISTED (the user's installed build). build_config `ad887adcf63b8746155dd40e1930b80f`.
- Others, newest first: 70938 (11-13), 70888 (11-10), 70862 (11-07), 70840 (11-07), 70790 (11-04), 70755 (11-03), 70753 (11-02), 70707 (10-30), 70685, 70658 (10-28), 70634, 70630 (10-27), 70532 (10-21), 70245 (10-13). All `is_bgdl` false.
- CSV pin parameter: `https://wago.tools/db2/{Table}/csv?version=1.60.1.71037` (full dotted version; `build=` is an alias). Both 70959 and 71037 returned HTTP 200 with this form.
- Absent table response: HTTP 400, body `{"errors":"Table not found."}` (not 404).

## 3. Tables downloaded (rows, 70959 / 71037; bytes at 71037; column count)

Byte-identical between the two builds (`cmp`): AreaTable, ChrClasses, ChrRaces, Faction, ItemArmor*, ItemDamage*, ItemBonus, ItemClass, ItemSubClass, ItemSet, Map, QuestInfo, QuestLine, QuestLineXQuest, QuestV2, RandPropPoints, SkillLine, SkillLineAbility, SkillLineXTraitTree, SkillRaceClassInfo, SpellCastTimes, SpellDuration, SpellReagents, TradeSkillCategory, UiMap, UiMapAssignment, ArmorLocation.

| Table | rows 70959 | rows 71037 | bytes 71037 | cols |
|---|---|---|---|---|
| SkillLineAbility | 7853 | 7853 | 407525 | 20 |
| SkillLine | 154 | 154 | 14266 | 15 |
| SpellName | 32492 | 32503 | 851455 | 2 |
| SpellReagents | 3319 | 3319 | 291447 | 34 |
| SpellEffect | 43524 | 43538 | 3927445 | 37 |
| SpellMisc | 32471 | 32482 | 3085785 | 34 |
| SpellCooldowns | 4545 | 4542 | 120598 | 7 |
| ItemSparse | 19326 | 19400 | 5366727 | 104 |
| Item | 32008 | 32009 | 1443778 | 17 |
| ItemEffect | 12696 | 12697 | 412749 | 10 |
| ItemXItemEffect | 12682 | 12683 | 254369 | 3 |
| ItemSearchName | 6653 | 6725 | 502993 | 19 |
| ChrClasses | 9 | 9 | 5164 | 43 |
| ChrRaces | 58 | 58 | 18653 | 62 |
| Map | 78 | 78 | 12296 | 30 |
| AreaTable | 1404 | 1404 | 152398 | 29 |
| UiMap | 60 | 60 | 3097 | 15 |
| UiMapAssignment | 61 | 61 | 6778 | 18 |
| SkillRaceClassInfo | 186 | 186 | 5246 | 9 |
| ItemClass | 17 | 17 | 455 | 5 |
| ItemSubClass | 100 | 100 | 3787 | 11 |
| RandPropPoints | 300 | 300 | 32214 | 35 |
| ItemBonus | 1126 | 1126 | 31178 | 8 |
| QuestV2 | 6626 | 6626 | 82947 | 3 |
| QuestLineXQuest | 22 | 22 | 570 | 6 |
| QuestLine | 3 | 3 | 220 | 8 |
| QuestInfo | 7 | 7 | 159 | 5 |
| ContentTuning | 100 | 102 | 4779 | 19 |
| Faction | 253 | 253 | 34942 | 40 |
| PlayerCondition | 2025 | 2029 | 707907 | 162 |
| ModifierTree | 2875 | 2876 | 82731 | 8 |
| SpellLevels | 13078 | 13082 | 316111 | 7 |
| SpellEquippedItems | 1901 | 1901 | 43363 | 5 |
| SpellCategories | 10822 | 10824 | 345240 | 11 |
| SkillLineXTraitTree | 9 | 9 | 167 | 4 |
| TradeSkillCategory | 216 | 216 | 7960 | 7 |
| ItemArmorTotal | 100 | 100 | 6798 | 6 |
| ItemArmorQuality | 100 | 100 | 8986 | 8 |
| ItemArmorShield | 100 | 100 | 3850 | 9 |
| ItemDamageOneHand / OneHandCaster / TwoHand / TwoHandCaster | 100 each | 100 each | ~11 KB each | 9 |
| ItemDamageAmmo | 1000 | 1000 | 114420 | 9 |
| ArmorLocation | n/a | n/a | small | 6 |
| ItemSet / ItemSetSpell | 545 / 1505 | same | 52567 / 33535 | 22 / 6 |
| SpellCastTimes / SpellDuration | 72 / 134 | same | 982 / 2825 | 3 / 5 |
| LFGDungeons (71037 only) | | 76 | 7190 | 35 |
| DungeonEncounter (71037 only) | | 376 | 19410 | 11 |
| QuestSort / QuestXP / QuestMoneyReward / QuestFactionReward (71037) | | 39 / 100 / 100 / 2 | | |
| QuestPOIBlob / QuestPOIPoint (71037) | | 57 / 121 | 2042 / 3559 | 10 / 5 |
| AreaPOI / Creature / CreatureDifficulty / Difficulty / MapDifficulty (71037) | | 372 / 189 / 189 / 22 / 142 | | |
| (also fetched, not analysed) UiMap-related none; SpellItemEnchantment 206006 B; ItemNameDescription 2558 B | | | | |

ABSENT (HTTP 400 `{"errors":"Table not found."}`), both builds unless noted: JournalEncounter, JournalEncounterItem, JournalInstance, JournalTier, QuestV2CliTask, QuestObjective, QuestObjectiveV2 (71037 only tried), QuestPackageItem (71037 only tried), CraftingData, CraftingDataItemQuality, ItemStatDisplay, ItemStat, StatPercentEditor (as a table), Vendor, Trainer, TrainerSpell, SkillTiers. PlayerCondition was small (0.7 MB) so it was fetched; ModifierTree fetched (small).

Column names of the tables the bake needs (exact, from CSV line 1):

- SkillLineAbility: `AbilityVerb_lang,AbilityAllVerb_lang,ID,SkillLine,Spell,MinSkillLineRank,ClassMask,SupercedesSpell,AcquireMethod,TrivialSkillLineRankHigh,TrivialSkillLineRankLow,Flags,NumSkillUps,UniqueBit,TradeSkillCategoryID,SkillupSkillLineID,Field_5_5_4_67090_014_0,Field_5_5_4_67090_014_1,RaceMasks_0,RaceMasks_1`
- SkillLine: `DisplayName_lang,AlternateVerb_lang,Description_lang,HordeDisplayName_lang,NeutralDisplayName,ID,CategoryID,SpellIconFileID,CanLink,ParentSkillLineID,ParentTierIndex,Flags,SpellBookSpellID,ExpansionNameSharedStringID,HordeExpansionNameSharedStringID`
- SpellName: `ID,Name_lang`
- SpellReagents: `ID,SpellID,Reagent_0..7,ReagentCount_0..7,ReagentReCraftCount_0..7,ReagentSource_0..7` (ReCraft and Source are all 0 for Blacksmithing)
- SpellEffect: `ID,EffectAura,DifficultyID,EffectIndex,Effect,EffectAmplitude,EffectAttributes,EffectAuraPeriod,EffectBonusCoefficient,EffectChainAmplitude,EffectChainTargets,EffectItemType,EffectMechanic,EffectPointsPerResource,EffectPos_facing,EffectRealPointsPerLevel,EffectTriggerSpell,BonusCoefficientFromAP,PvpMultiplier,Coefficient,Variance,ResourceCoefficient,GroupSizeBasePointsCoefficient,EffectBasePointsF,ScalingClass,Node__Field_12_0_0_63534_001,EffectMiscValue_0,EffectMiscValue_1,EffectRadiusIndex_0,EffectRadiusIndex_1,EffectSpellClassMask_0..3,ImplicitTarget_0,ImplicitTarget_1,SpellID` (there is no `EffectBasePoints` or `EffectDieSides` column; quantity is `EffectBasePointsF`)
- SpellMisc: `ID,Attributes_0..16,DifficultyID,CastingTimeIndex,DurationIndex,PvPDurationIndex,RangeIndex,SchoolMask,Speed,LaunchDelay,MinDuration,SpellIconFileDataID,ActiveIconFileDataID,ContentTuningID,ShowFutureSpellPlayerConditionID,SpellVisualScript,ActiveSpellVisualScript,SpellID`
- SpellCastTimes: `ID,Base,Minimum` (ms). SpellCooldowns: `ID,DifficultyID,CategoryRecoveryTime,RecoveryTime,StartRecoveryTime,AuraSpellID,SpellID`
- Item: `ID,ClassID,SubclassID,Material,InventoryType,SheatheType,ItemPetFoodID,Sound_override_subclassID,IconFileDataID,ItemGroupSoundsID,ContentTuningID,ModifiedCraftingReagentItemID,AmmunitionType,CraftingQualityID,ItemSquishEraID,RecraftReagentCountPercentage,OrderSource`
- ItemSparse (104 cols): `ID,Description_lang,Display3_lang,Display2_lang,Display1_lang,Display_lang,ExpansionID,DmgVariance,LimitCategory,DurationInInventory,QualityModifier,BagFamily,StartQuestID,LanguageID,ItemRange,StatPercentageOfSocket_0..9,StatPercentEditor_0..9,StatModifier_bonusStat_0..9,Stackable,MaxCount,MinReputation,RequiredAbility,AllowableRace_0,AllowableRace_1,SellPrice,BuyPrice,VendorStackCount,PriceVariance,PriceRandomValue,Flags_0..4,OppositeFactionItemID,ModifiedCraftingReagentItemID,ContentTuningID,PlayerLevelToItemLevelCurveID,ItemLevelOffsetCurveID,ItemLevelOffsetItemLevel,ItemSquishEraID,ItemNameDescriptionID,RequiredTransmogHoliday,RequiredHoliday,Gem_properties,Socket_match_enchantment_ID,TotemCategoryID,InstanceBound,ZoneBound_0,ZoneBound_1,ItemSet,LockID,PageID,ItemDelay,MinFactionID,RequiredSkillRank,RequiredSkill,ItemLevel,AllowableClass,ArtifactID,SpellWeight,SpellWeightCategory,SocketType_0..2,SheatheType,Material,PageMaterialID,Bonding,DamageType,ContainerSlots,RequiredPVPMedal,RequiredPVPRank,RequiredLevel,InventoryType,OverallQualityID,AmmunitionType`
- ItemEffect: `ID,LegacySlotIndex,TriggerType,Charges,CoolDownMSec,CategoryCoolDownMSec,SpellCategoryID,SpellID,ChrSpecializationID,PlayerConditionID`; ItemXItemEffect: `ID,ItemEffectID,ItemID`
- ItemSearchName: `ID,Display_lang,OverallQualityID,ExpansionID,MinFactionID,MinReputation,AllowableClass,RequiredLevel,RequiredSkill,RequiredSkillRank,RequiredAbility,ItemLevel,Flags_0..4,AllowableRaces_0,AllowableRaces_1`
- RandPropPoints: `ID,DamageReplaceStatF,DamageSecondaryF,DamageReplaceStat,DamageSecondary,EpicF_0..4,SuperiorF_0..4,GoodF_0..4,Epic_0..4,Superior_0..4,Good_0..4` (ID = item level 1..300)
- ItemArmorTotal: `ID,ItemLevel,Cloth,Leather,Mail,Plate`; ItemArmorQuality: `ID,Qualitymod_0..6`; ItemArmorShield: `ID,Quality_0..6,ItemLevel`; ItemDamageOneHand (and the other 3 weapon tables): `ID,ItemLevel,Quality_0..6`; ArmorLocation: `ID,Clothmodifier,Leathermodifier,Chainmodifier,Platemodifier,Modifier`
- ItemClass: `ID,ClassName_lang,ClassID,PriceModifier,Flags`; ItemSubClass: `DisplayName_lang,VerboseName_lang,ID,ClassID,SubClassID,AuctionHouseSortOrder,PrerequisiteProficiency,Flags,DisplayFlags,WeaponSwingSize,PostrequisiteProficiency`
- SkillRaceClassInfo: `ID,SkillID,ClassMask,Flags,Availability,MinLevel,SkillTierID,RaceMasks_0,RaceMasks_1`
- TradeSkillCategory: `ID,Name_lang,HordeName_lang,ParentTradeSkillCategoryID,SkillLineID,OrderIndex,Flags`
- QuestV2: `ID,UniqueBitFlag,UiQuestDetailsThemeID`; QuestLineXQuest: `ID,QuestLineID,QuestID,OrderIndex,Flags,Field_11_1_0_58221_004`; QuestLine: `ID,Name_lang,Description_lang,CompletionPlayerConditionID,Flags,QuestID,PlayerConditionID,Field_10_2_7_54171_005`; QuestInfo: `ID,InfoName_lang,Type,Modifiers,Profession`; ContentTuning: `ID,Flags,ExpansionID,HPScalingCurveID,DMGScalingCurveID,HPPrimaryStatScalingCurveID,DMGPrimaryStatScalingCurveID,PrimaryStatScalingModPlayerDataElementCharacterID,PrimaryStatScalingModPlayerDataElementCharacterMultiplier,MinLevelSquish,MaxLevelSquish,MinLevelScalingOffset,MaxLevelScalingOffset,AllowedMinOffset,AllowedMaxOffset,LfgMinLevel,LfgMaxLevel,ILevel,XpMultQuest`
- QuestPOIBlob: `ID,MapID,UiMapID,Flags,NumPoints,QuestID,ObjectiveIndex,ObjectiveID,PlayerConditionID,NavigationPlayerConditionID`
- LFGDungeons: `ID,Name_lang,Description_lang,TypeID,Subtype,Faction,...,MapID,DifficultyID,...,ContentTuningID,Flags_0,Flags_1`; DungeonEncounter: `Name_lang,ID,MapID,DifficultyID,OrderIndex,CompleteWorldStateID,Bit,Flags,SpellIconFileID,Faction,ItemSequenceLevel`
- Map: `ID,Directory,MapName_lang,...,MapType,InstanceType,ExpansionID,AreaTableID,...,ParentMapID,...,MaxPlayers,...`; AreaTable: `ID,ZoneName,AreaName_lang,ContinentID,ParentAreaID,AreaBit,...,ContentTuningID,...`; UiMap: `Name_lang,ID,ParentUiMapID,Flags,System,Type,...`
- ChrClasses (43 cols, includes `Name_lang,Filename,ID,ArmorTypeMask,...`), ChrRaces (62 cols, includes `ID,ClientFileString,Name_lang,Alliance,...`), Faction (40 cols).

## 4. The three fixtures (Blacksmithing, SkillLine 164)

SkillLineAbility rows are IDENTICAL in 70959 and 71037 (whole file byte-identical, so no differing Blacksmithing row exists between the builds). Rows (both builds):

| Recipe | Spell | SLA ID | TrivialSkillLineRankLow | TrivialSkillLineRankHigh | MinSkillLineRank | AcquireMethod | NumSkillUps | TradeSkillCategoryID | Expected | Result |
|---|---|---|---|---|---|---|---|---|---|---|
| Coarse Grinding Stone | 3326 | 1861 | 50 | 90 | 1 | 0 | 1 | 2459 (Reagents) | 50/90 | CONFIRMED |
| Rough Bronze Leggings | 2668 | 1639 | 120 | 150 | 95 | 0 | 1 | 2467 (Mail Legguards) | 120/150 | CONFIRMED |
| Silver Skeleton Key | 19666 | 11183 | 75 | 95 | 1 | 0 | 1 | 2487 (Miscellaneous) | 75/95 | CONFIRMED |

Notes: Rough Bronze Leggings has `MinSkillLineRank` 95, not 1. Hotfix caveat: the brief says a hotfix near 2026-11-20 changed Coarse Grinding Stone; the 71037 export (created 2026-11-20 18:22) still shows 50/90, so either the hotfix is not in the build files or it did not change these fields. Hotfix data is not in these CSV exports (I did not look for a hotfix route; the llms.txt lists none). Treat client tables as the fallback, as the brief's precedence says.

Build diffs relevant to the bake (70959 to 71037): SpellReagents, SkillLineAbility, SkillLine, SkillRaceClassInfo, TradeSkillCategory are unchanged. SpellName +11 (none Blacksmithing), +1 changed name (a Rogue tier bonus). SpellEffect +16/-2/~25, none touching a Blacksmithing spell. SpellMisc ~74 changed, touching Blacksmithing spells 17039, 17040, 17041, 1263041, 1263073 (specialisations, Anvil, Master Forge; not recipes). ItemSparse +74 rows (e.g. 7994 "Plans: Orcish War Leggings"), 17 rows changed (e.g. 2848 Bronze Mace `Bonding`, 208222 quality and stats). ItemEffect +2/-1/~4, ItemSearchName +72, ContentTuning +2. So gear and item rows DO move between builds even when recipes do not; stamp each bake with the build.

## 5. Join paths for the bake (worked on 71037)

### 5.1 Recipe spell to name, reagents, output, quantity, cast time
- Recipes: `SkillLineAbility.SkillLine = 164`; `Spell` = recipe spell ID. 527 rows, 526 distinct spells (spell 1213492 appears twice, SLA IDs 51659 and 51704, identical content; dedupe by Spell).
- Name: `SpellName.ID = Spell`, `Name_lang`. 520 of 527 rows have a name; 7 do not (spells 1252988, 1252989, 1252990, 1253001, 1253002, 1253003, 1277780; the first six are plate "Earthcrusher's/Earthweaver's" pieces with Trivial 0/0, the last has Trivial 315/315).
- Reagents: `SpellReagents.SpellID = Spell` (one row per spell; 20 of the 527 Blacksmithing rows have none, e.g. skill ranks). Slots `Reagent_0..7` / `ReagentCount_0..7`; item IDs resolve through `ItemSparse.ID`/`Display_lang`. Reagent slots used by Blacksmithing recipes: 1 slot (39), 2 (73), 3 (137), 4 (123), 5 (86), 6 (41), 7 (8). Example 2668 Rough Bronze Leggings: Reagent_0 2841 (Bronze Bar) x ReagentCount_0 6. 3326: 2836 Coarse Stone x2. 19666: 2842 Silver Bar x1 + 3470 Rough Grinding Stone x1. 2660: 2835 Rough Stone x1. 3320: 2835 x2.
- Created item: `SpellEffect.SpellID = Spell` and `Effect = 24` (create item), `EffectItemType` = item ID. All BS effect rows are `DifficultyID` 0. Blacksmithing effect values: Effect 24 (506 rows), Effect 47 (trade skill, 13) and Effect 118 (skill, 8) for rank and specialisation spells. 507 of 527 ability rows reach a create-item effect (the 506 effect rows plus one duplicated spell).
- Quantity encoding: `EffectBasePointsF` of the Effect 24 row IS the item count; there is no dice column. Evidence: Rough Sharpening Stone (2660, item 2862) = 1; Rough Grinding Stone (3320, item 3470) = 1; Coarse Grinding Stone (3326, item 3478) = 1; Rough Bronze Leggings = 1. Multi-output Blacksmithing recipes: Iron Buckle (8768) = 2, Silver (19666), Golden (19667), Truesilver (19668), Arcanite (19669) Skeleton Keys = 2 each. 493 Blacksmithing create-item rows have `EffectBasePointsF` 1 and `Variance` 0; 5 have 2 (the list above); 8 (Scarlet Soldier's set, effect `EffectMiscValue_0`=13) have 1. Other professions show the same encoding, e.g. Mining 2659 Smelt Bronze = 2 and Engineering "Crafted Light Shot" = 200 (my game knowledge says Smelt Bronze yields 2 bars: consistent, but not primary evidence). `Variance` is non-zero only for some Engineering rows (e.g. Large Copper Bomb 3 with variance 0.667), so a generic bake should use `EffectBasePointsF` and treat nonzero `Variance` as a range, but Blacksmithing needs no range.
- Cast time: `SpellMisc.SpellID = Spell` (one row per spell, DifficultyID 0) `CastingTimeIndex` -> `SpellCastTimes.ID`, `Base` (ms). Examples: 2660 and 3326 index 33 = 5125 ms; 19666 index 34 = 8000; 2668 index 35 = 12500; 3334 index 37 = 25000. Blacksmithing distribution: index 39 (60000 ms) 169, 37 (25000) 164, 14 (3000) 54, 38 (45000) 45, 34 23, 35 21, 33 20, 1 (0 ms) 13, 6 8, 7 3. `Minimum` is lower (e.g. 3000 for index 33); I do not know which value the game uses for crafting casts (unverified).
- SpellCooldowns: no Blacksmithing recipe has a row. SpellEquippedItems: none for Blacksmithing recipes. SpellLevels: 3 Blacksmithing rows, all level 0 (no use). Tool requirements (anvil, forge) are not read here (`SpellEquippedItems`/`Totems` not examined).

### 5.2 Recipe ITEM that teaches the spell
- Join: `ItemEffect.TriggerType = 6` (learn) and `ItemEffect.SpellID = SkillLineAbility.Spell`, via `ItemXItemEffect.ItemEffectID = ItemEffect.ID` -> `ItemXItemEffect.ItemID` -> `ItemSparse.ID`. TriggerType counts overall: 0: 7484, 6: 3329, 1: 1363, 2: 455, 5: 49, 9: 12, 7: 3, 10: 2. The plan item also carries a second ItemEffect (TriggerType 0, SpellID 402265 "Learning", Effect 36 = learn spell) which is the use-cast; ignore it, key off TriggerType 6.
- Fields on the plan: `ItemSparse.RequiredSkill` (164), `RequiredSkillRank`, `BuyPrice` (vendor price in copper), `SellPrice`, `Bonding`, `OverallQualityID`, `ItemLevel`, `Flags_0..4`, `VendorStackCount`, `AllowableClass`/`AllowableRace_*` (-1 = all). `RequiredSkillRank` here is the plan's "requires skill" gate.
- Coverage: 378 of 527 Blacksmithing ability rows (379 distinct learn items; spell 16741 Stronghold Gauntlets has two: items 228118 and 12720) have such an item. All 379 have `RequiredSkill` 164. 377 are named "Plans: ...", 2 "Blueprint: ...". Bonding 0 (121 items) vs 1 (258, bind on pickup, drop/quest/reward); 34 plans have `BuyPrice` 0 (not vendor-sold). `AcquireMethod` of those 378 rows is all 0.
- The 149 abilities without a plan item: 135 are create-item recipes (the trainer-taught or unknown group; includes the 5 AcquireMethod 1 starter recipes), 14 are rank/specialisation spells or empty. Their Trivial-low distribution spreads from 0 to 325 (34 sit at 300 to 324), so "no plan item" does not mean "starter".
- BRIEF ERROR: "Plans: Golden Scale Bracers" and "Plans: Green Iron Bracers" do not exist in this client. ItemSparse has only the output items "Golden Scale Bracers" (ID 6040) and "Green Iron Bracers" (ID 3835) plus "Waylaid Supplies: Green Iron Bracers" (215398); no item teaches either (they are trainer recipes in the Classic design; the data cannot say). Working examples:
  - Runed Copper Breastplate: plan item 2881, `RequiredSkillRank` 55, `BuyPrice` 600, `SellPrice` 150, `Bonding` 0, quality 2; ability row Min 90, Trivial 95/135. (Plan rank 55, ability MinSkillLineRank 90: they disagree. Do not assume they match.)
  - Green Iron Boots: plan 3611, rank 120, `BuyPrice` 2000, Sell 500, Bonding 0; learn spell 3334.
  - Golden Scale Shoulders: plan 3871, rank 150, `BuyPrice` 3400, Bonding 0, spell 3505; a second item 217284 with the same name has rank 175 and teaches spell 439130 (new Forever recipe, output item 217283).
- `RequiredSkillRank` distribution on the 379 plans: 94 at exactly 300, 18 at 250, 15 at 175, the rest spread between 30 and 295. 12 plans have `RequiredSkillRank` above the ability's `TrivialSkillLineRankLow` (e.g. Annihilator 300 vs 295; Earthcrusher plates 285 vs 0). The relation `plan rank <= Trivial low` holds for 367 of 379 plans.

### 5.3 Trainer vs plan vs unknown (what the data supports)
- Trainer and vendor tables do not exist (Trainer, TrainerSpell, Vendor: HTTP 400 "Table not found."), so "trainer-taught" cannot be established from client data. Only "has a plan item (378)" and "no plan item (149)" can be stated.
- `AcquireMethod` over Blacksmithing: 0 = 522 rows, 1 = 5 rows (Rough Sharpening Stone 2660, Copper Bracers 2663, Rough Weightstone 3115, Rough Copper Vest 12260, Copper Rod 1245287; Trivial 10 to 20 low, Min 1). Across all of SkillLineAbility: 0: 6992, 1: 63, 2: 403 (pet and generic abilities), 3: 395 (class talent/spec lines). Reading of 1 as "known from the start / learned with the skill" is an inference from the five rows, not documented.
- `MinSkillLineRank`: 514 rows = 1; the other 13: 40 (2), 75 (2), 80, 85, 90, 95 (2), 105, 120, 125, 135 (e.g. Copper Chain Pants 40, Coarse Sharpening Stone 75, Runed Copper Belt 80, Runed Copper Breastplate 90, Rough Bronze Leggings 95, Rough Bronze Cuirass 105, Patterned Bronze Bracers 120, Heavy Sharpening Stone 125, Shining Silver Breastplate 135, Bronze Mace 75, Bronze Axe 85, Copper Shortsword 40, Bronze Shortsword 95). So the "orange / learnable at skill N" value is NOT in client data for 514 of 527 rows; the plan item's `RequiredSkillRank` supplies it for 378 rows; for the rest it is unknown.
- `NumSkillUps`: 1 for 523 rows, 0 for 4 (the four 1240944/55/66/79 tier spells). `SupercedesSpell`: 0 except the rank chains 2018 -> 3100 -> 3538 -> 9785 and 1240944 -> 1240955 -> 1240966 -> 1240979 (all named "Blacksmithing"). `ClassMask`: 0 for all 527; `RaceMasks_0/1`: 0 for all; `Flags` 0 for all; `UniqueBit` 0 for all. `SkillupSkillLineID`: 2938 (514 rows; the "tier" skill line, child of 164 with `ParentTierIndex` 4) or 0 (13 rows: the rank and specialisation spells 2018, 3100, 3538, 9785, 9787, 9788, 17039-17041, 1240944-79). `TradeSkillCategoryID`: 34 distinct values; names via `TradeSkillCategory.Name_lang` (SkillLineID 2938 children of 2425 "Blacksmithing"): 2459 Reagents, 2460 Weapon Stones, 2461-2468 Mail (helmets to boots), 2469-2476 Plate, 2477-2486 weapons and Shields, 2487 Miscellaneous, 2488 Inert Enchanting Rods, 2489 Camping, 2770 Thrown, 2437 UNCATEGORIZED, 2608 NYI / PH. 66 Blacksmithing abilities sit in category 2593 named "SEASON OF DISCOVERY" (parent 0, SkillLineID 164). The same category marks 80 Leatherworking, 54 Tailoring, 37 Enchanting, 28 Engineering, 15 Alchemy, 7 Cooking rows. Whether those are Forever-available is not in the tables (the recipes exist in the client; ignore or flag, do not drop silently).
- Trivial values reach 350 for Blacksmithing (172 rows have `TrivialSkillLineRankHigh` above 300; max 350, e.g. Blood Talon 325/350). 19 rows have `TrivialSkillLineRankLow` 0.

### 5.4 Item fields for the gear question (ItemSparse on this build)
- Name `Display_lang`; quality `OverallQualityID` (0 poor, 1 common, 2 uncommon, 3 rare, 4 epic, 5 legendary: standard enum); `ItemLevel`; `RequiredLevel`; `InventoryType`; `AllowableClass` (-1 all); `AllowableRace_0/1` (-1 all); `SellPrice`, `BuyPrice` (copper); `Bonding`; `Flags_0..4`; `ItemDelay` (ms, weapons); `DmgVariance`; `StartQuestID`; `RequiredSkill`/`RequiredSkillRank`; `ItemSet`; `Stackable`. Class and subclass are in `Item.ClassID`/`Item.SubclassID` (ItemSparse has neither); names via ItemClass/ItemSubClass (ClassID 2 Weapon, 4 Armor; armor subclass 1 cloth, 2 leather, 3 mail, 4 plate; `ItemSubClass.DisplayName_lang` for ID pairs, e.g. (4,3) = "Mail").
- Stats are NOT raw values. `StatModifier_bonusStat_n` = stat type, `StatPercentEditor_n` = share in 1/10000. Stat value = `StatPercentEditor_n / 10000 * RandPropPoints[ItemLevel].<Quality>F_<slot>`, where `<Quality>` = Good (uncommon), Superior (rare), Epic (epic and legendary), and `<slot>` is a 0..4 index from `InventoryType`. My slot mapping (from memory of the public emulator logic, not from a table here): 0 = head, body, chest, legs, 2H weapon, robe, ranged; 1 = shoulder, waist, feet, hands, trinket; 2 = neck, wrist, finger, shield, cloak, held in off-hand; 3 = one-hand and main/off-hand weapons. Stat type numbers follow the standard item-mod enum (3 agility, 4 strength, 5 intellect, 6 spirit, 7 stamina), also not present in any table downloaded here.
- Armor is not a column. Derive: `ItemArmorTotal[ItemLevel].{Cloth|Leather|Mail|Plate}` (by `Item.SubclassID` 1-4) x `ItemArmorQuality[ID=ItemLevel].Qualitymod_<quality>` x `ArmorLocation[ID=InventoryType].{Cloth|Leather|Chain|Plate}modifier`. ItemArmorTotal covers item levels 1 to 100 only.
- Weapon damage: DPS = `ItemDamageOneHand[ItemLevel].Quality_<q>` (use the Caster table for caster weapons, TwoHand tables for 2H); min = dps x (ItemDelay/1000) x (1 - DmgVariance/2), max = dps x delay x (1 + DmgVariance/2).
- Worked examples (71037):
  - Green Iron Boots (item 3484): Item class 4/3 (mail), inv 8 (feet), uncommon, ilvl 29, req level 24, Bonding 2 (equip), sell 1767, buy 8837. stat 7 at 8750, stat 4 at 3750; RandPropPoints[29].Good_1 = 8 -> 8750/10000 x 8 = 7.0 and 3750/10000 x 8 = 3.0, so +7 stamina, +3 strength. Armor: 1218.58 x 1.0 x 0.11 = 134.04 -> 134.
  - Green Iron Bracers (3835): ilvl 33, inv 9, req level 28. Percent 7000/5600 x Good_2 (7) = 4.90 / 3.92, rounds to 5 and 4; armor 90.62 -> 91.
  - Golden Scale Bracers (6040): ilvl 37, req level 32, Good_2 = 8: 6250 -> 5.0, 7500 -> 6.0; armor 95.94 -> 96.
  - Bronze Shortsword (2850): ilvl 24, ItemDelay 2500, DmgVariance 0.6, DPS(q2) 12.34 -> 21.6 to 40.1 -> displayed 22 to 40 at 2.5 speed.
- Trust statement: the formulas give whole numbers for 4 of 6 stats above (7.0, 3.0, 5.0, 6.0), which suggests the slot index and Good column are right; the two non-integer ones round to 5 and 4. I could NOT check any of it against Wowhead or the game. Rounding rule (round vs floor) is unproven. The slot index mapping and the stat enum are from memory. Treat all derived stats, armor and DPS as "approximate, unverified"; the addon can read exact values at runtime through `C_Item`/tooltips for owned or linked items.
- Note an in-run hazard: ItemSparse `Display_lang` only; localized `Display1..3_lang` are other columns.

### 5.5 Item sources
- Dungeon loot: JournalEncounter, JournalEncounterItem, JournalInstance, JournalTier are ABSENT. There is no loot table of any kind in the exports I fetched. What does exist: `DungeonEncounter` (376 rows: boss `Name_lang`, `MapID`, `DifficultyID`, `OrderIndex`; counts by map: Sunken Temple 24, Blackrock Depths 21, Blackfathom Deeps 21, Dire Maul 19, Stratholme 19, Naxxramas 15, Blackrock Spire 14, Scholomance 14, Molten Core 11, Gnomeregan 11, Karazhan Crypts 11, The Shaper's Terrace 11, Zul'Gurub 10, and so on) and `LFGDungeons` (76 rows; 35 type-0 dungeons and raids with names, 38 type-4 rows that are zone names, 3 battlegrounds). `LFGDungeons.MapID` is 0 for the dungeons; the name-to-map match must be by name. Dungeon level hint: `LFGDungeons.ContentTuningID` -> `ContentTuning.MinLevelSquish`/`MaxLevelSquish` (equal numbers, e.g. Deadmines 16, Wailing Caverns 17, Shadowfang Keep 18, Blackrock Depths 48, Stratholme 55, Zul'Gurub 60); `LfgMinLevel`/`LfgMaxLevel` are 0 except one row. This links dungeons to a level, never to items.
- Creature/loot: `Creature` and `CreatureDifficulty` exist but have only 189 rows each (a cosmetic subset, not a bestiary); no CreatureLoot table.
- Vendors: Vendor/Trainer tables ABSENT; only `ItemSparse.BuyPrice`/`VendorStackCount` (a price exists, not who sells it).
- Quest rewards: QuestPackageItem, QuestObjective, QuestV2CliTask ABSENT; no reward table. `ItemSparse.StartQuestID` is nonzero for 554 items (items that start a quest, not rewards).
- World drops: nothing.
- Bottom line: client data answers what an item is, its learn plan and plan price, which dungeon bosses exist by map name, and nothing about where an item drops, who sells it, or which quest rewards it.

### 5.6 Quests
- `QuestV2`: 6626 rows, columns `ID,UniqueBitFlag,UiQuestDetailsThemeID` only. No title, level, min level, zone, faction, rewards or chain link in it.
- `QuestObjective`, `QuestV2CliTask`: absent. `QuestLine` has 3 rows ("To Have Loved and Lost", "Toxic Soil", "PvP Season Journey") and `QuestLineXQuest` 22 rows: negligible.
- `QuestInfo` (7 rows: Elite, Life, PvP, Raid, Dungeon, World Event, Legendary: type labels, no link to a quest here).
- `QuestPOIBlob` 57 rows: quest ID, MapID, UiMapID, objective index for 57 quests only; `QuestPOIPoint` 121 coordinates. `QuestXP` and `QuestMoneyReward` are 100-row tables by level (difficulty columns), `QuestSort` 39 rows of sort names, `QuestFactionReward` 2 rows. `ContentTuning` rows (100 or 102) carry level ranges and `XpMultQuest`, but nothing in `QuestV2` points at a ContentTuning ID, so no quest has a level via client data.
- Quest facts client data CANNOT supply: title, quest level, required level, zone/area, giver/turn-in NPC, prerequisites/chains (except 22 QuestLine rows), rewards, objectives text. These need the ForeverDB/QuestieDB data the brief already plans (and quest titles live in the client cache, not DB2).

## 6. Professions in SkillLine (CategoryID 11 primary, 9 secondary), ability counts in SkillLineAbility

CategoryID 11 (parents, tier children have 0 abilities): 164 Blacksmithing 527 rows (507 reach a create-item effect, 378 have a learn item); 165 Leatherworking 616 (592 / 475); 171 Alchemy 212 (196 / 139); 182 Herbalism 17; 186 Mining 33 (18 create-item, includes smelting; 2 learn items); 197 Tailoring 486 (471 / 355); 202 Engineering 295 (272 / 172); 333 Enchanting 273 (82 create-item, many enchants are non-item effects; 172 learn items); 393 Skinning 12. Also present: 2933 "Test Profession [DNT]" (6 abilities, ignore, flags 4224). Tier children (0 abilities, `ParentSkillLineID` = parent): 2937 Alchemy, 2938 Blacksmithing, 2940 Enchanting, 2941 Engineering, 2944 Herbalism, 2945 Leatherworking, 2946 Mining, 2947 Skinning, 2948 Tailoring (and 2934 child of the test line). No Jewelcrafting or Inscription lines exist.
CategoryID 9 (secondary, true tradeskills): 185 Cooking 141 (132 / 116), 129 First Aid 40 (32 / 16), 356 Fishing 14, 40 Poisons 27 (26 create-item, 1 learn item), 633 Lockpicking 1 (CategoryID 9 too). Children 2939 Cooking, 2942 First Aid, 2943 Fishing, 2988 Poisons (0 abilities). Other CategoryID 9 lines (riding, racials, Survival, Comprehension) are not tradeskills. `SkillLine.Flags` 128 on the parent profession lines.
Max `TrivialSkillLineRankHigh` seen: Blacksmithing 350, Leatherworking 340, Alchemy 350, Cooking 365, First Aid 360, Tailoring 350, Engineering 340, Enchanting 360, Fishing 300.
Per-profession row counts in category 2593 "SEASON OF DISCOVERY": Blacksmithing 66, Leatherworking 80, Tailoring 54, Enchanting 37, Engineering 28, Alchemy 15, Cooking 7.

## 7. Skill caps and ranks

- SkillTiers table: ABSENT (HTTP 400). `SkillLine` has no rank cap column. `SkillRaceClassInfo` carries `SkillTierID` (41 for the primary professions, 61 for Cooking, 578 for tier line 2938, 21/181/182 etc. for others), `MinLevel` (0 for 164, 165, 171, 185, 197, 202, 333, 129, 356; 6, 10, 20, 40 appear for other skills), `Availability`, `Flags`; but the tier ID cannot be resolved to a rank cap without SkillTiers.
- Rank spells exist: Blacksmithing spells 2018, 3100, 3538, 9785 (each: Effect 47 + Effect 118 with `EffectBasePointsF` 1, 2, 3, 4 and `EffectMiscValue_0` 164) chained by `SupercedesSpell`; and 1240944, 1240955, 1240966, 1240979 (same, `EffectMiscValue_0` 2938). That gives four ranks (apprentice to artisan) but NOT the numbers 75/150/225/300.
- Indirect evidence for 300: 94 Blacksmithing plans have `RequiredSkillRank` exactly 300 and none above; but 172 recipes have Trivial high above 300, so the data also contains recipes that outrun a 300 cap. Cap 75/150/225/300, trainer rank gates and the character-level gates (10/20/35) are NOT in the client tables. `SkillRaceClassInfo.MinLevel` is 0 for the profession lines (so no character level requirement there either).

## Could not verify
- Any comparison against Wowhead/game UI (forbidden or impossible here), including derived stats, armor, DPS, and the rounding rule.
- That a Blacksmithing quantity of `EffectBasePointsF` matches in-game output (consistent with Smelt Bronze and Crafted Light Shot; no primary in-game check).
- Whether Forever's live game applies hotfixes to the three fixtures (no hotfix route in llms.txt; DB2 export is the build file state).
- Whether "SEASON OF DISCOVERY" category recipes are available in Forever.
- Which Blacksmithing recipes are trainer-taught, quest rewards or drops (no tables), and what AcquireMethod 1 means officially.
- Whether `SpellCastTimes.Base` or `Minimum` is the effective crafting cast time.
- The RandPropPoints slot index mapping and stat enum values (from memory; supported only by whole-number results).
- `/apis/` page content (JS route list, not read beyond the route names; `db2.csv` and `db2.diff` appear as route names there).
- Tables I did not request: UiMapAssignment analysis, ChrClasses/ChrRaces/Map/AreaTable contents beyond header and row count.

## Hazards for the bake script
- Table-not-found is HTTP 400 with JSON; do not treat a 200-only check as sufficient, check `Content-Type`/first byte.
- Use `version=` with the full dotted string; the unpinned default is "highest across products".
- `DictReader` is fine; nulls are the empty string; floats are written with ~11 digits (e.g. `0.11999999732`); booleans are 0/1. Do not assume `_lang` columns are non-empty.
- Dedupe `SkillLineAbility` by `Spell` (spell 1213492).
- Several Blacksmithing recipes have no `SpellName` (7) and no `SpellReagents` row (20); handle both.
