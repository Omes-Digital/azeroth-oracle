# Preflight 06: profession skill-up chance rule on WoW Forever

Run date 2026-11-23. Build read: wowf 1.60.1.71037 (wago CSV). Forever UI source: `Gethe/wow-ui-source` branch `forever`, commit 734f065329cf ("1.60.1 (71037)").
Every item is tagged P (primary, seen in this run) or S (secondary, labelled).

## Verdict

(b) NOT ESTABLISHED for Forever. No primary source (Blizzard post, blue post, client table) states the probability for yellow or green. Implement the Classic linear rule as a named, replaceable assumption `SKILLUP_MODEL = "classic-linear-v1"` and print it on every plan. Even for Classic itself, the linear shape is a community estimate: the Wiki says "Exact chances for a skillup are not known" (S), and the best-known open implementations (CMaNGOS, VMaNGOS) use a 100/75/25/0 step rule, not a line (S, code seen).

## Evidence

### 1. Client data (P)

- `SkillLineAbility.csv` for 1.60.1.71037 downloaded via `/db2/SkillLineAbility/csv?version=1.60.1.71037`, cached at `.cache/wago/1.60.1.71037/SkillLineAbility.csv` (7853 rows).
- Header (exact): `AbilityVerb_lang,AbilityAllVerb_lang,ID,SkillLine,Spell,MinSkillLineRank,ClassMask,SupercedesSpell,AcquireMethod,TrivialSkillLineRankHigh,TrivialSkillLineRankLow,Flags,NumSkillUps,UniqueBit,TradeSkillCategoryID,SkillupSkillLineID,Field_5_5_4_67090_014_0,Field_5_5_4_67090_014_1,RaceMasks_0,RaceMasks_1`. No probability column. Flags is 0 on all 508 Blacksmithing rows with thresholds.
- `NumSkillUps`: among the 2546 rows with TrivialHigh != 0, 2545 have NumSkillUps = 1 and 1 has 0 (counted with python). So in this build no recipe awards more than one point per craft by data. Multi-point handling is therefore a theoretical branch.
- Tables `SkillUpChance`, `GameTables`, `SkillTiers`: wago answers `{"errors":"Table not found."}`. `SkillLine` and `SkillRaceClassInfo` exist but their headers (seen) have no chance field (SkillRaceClassInfo: ID,SkillID,ClassMask,Flags,Availability,MinLevel,SkillTierID,RaceMasks). I did not scan their rows for skill-up semantics.
- `/api/files?version=1.60.1.71037&format=csv` (84 MB, cached as `.cache/wago/files.csv`) lists 43 `gametables/*.txt` paths (armormitigationbylvl, xp, professionratings, baseprofessionratings, combatratings, ...). None is named for skill-up or profession skill gain. (`professionratings`/`baseprofessionratings` are Retail rating tables; I did not open them.) The listing is a general file list, not proof that the build ships exactly these.
- Conclusion: the probability is not in client data, so it is server-side behaviour. Not checkable offline.
- Threshold anomalies in this build (P, counted): across 2546 rows, 178 have Low == High (37 of 508 in Blacksmithing), so `(X - S) / (X - Y)` divides by zero for them. 1 row has Low > High (SkillLine 333, spell 22434: 320/310). 2 rows have MinSkillLineRank > Low (Blacksmithing spells 2665: min 75, 40/55; 2674: min 125, 100/115). 593 rows have odd (Y + X), so the green midpoint is a half integer. Blacksmithing max grey is 350 (data covers beyond a 300 cap).
- Fixtures seen: spell 2662 (Coarse Grinding Stone) min 40, yellow 50, grey 90; spell 3326 same 50/90 min 1; 2668 Rough Bronze Leggings 120/150 (min 95); 19666 Silver Skeleton Key 75/95; 3320 Rough Grinding Stone 45/85.

### 2. Client API shape (P, Forever UI source)

`TradeSkillUITypesDocumentation.lua` on branch `forever`:
- `TradeSkillRecipeInfo` has `relativeDifficulty` (type `TradeskillRelativeDifficulty`, Nilable), `maxTrivialLevel`, `numSkillUps`.
- Enum `TradeskillRelativeDifficulty`: Optimal = 0, Medium = 1, Easy = 2, Trivial = 3. Mapping to orange/yellow/green/grey is by convention (Optimal=orange, Medium=yellow, Easy=green, Trivial=grey); I did not observe it in game.
- `ProfessionInfo` has `skillLevel`, `maxSkillLevel`, `skillModifier`, so base skill, cap and bonus are separate fields. `C_TradeSkillUI.GetBaseProfessionInfo()` returns it.
- The client exposes grey (`maxTrivialLevel`) and the colour, but not yellow or green start. No chance field.
- Events present: `TRADE_SKILL_CRAFT_BEGIN` (payload recipeSpellID), `TRADE_SKILL_ITEM_CRAFTED_RESULT`, `NEW_RECIPE_LEARNED`. Chat group "SKILL" (label `SKILLUPS`) exists in `ChatConfigFrame.lua`, so `CHAT_MSG_SKILL` should fire; I did not read its payload doc.

### 3. Blizzard posts (P)

- Hotfix post https://worldofwarcraft.blizzard.com/news/24315281/wow-forever-hotfixes-november-20-2026, curled and text-extracted, exact lines: "Coarse Grinding Stone now provides skill-ups to 90 (was 75)." (Nov 10) and "Tanning Rack skill requirement lowered to 125 (was 140). This prevents it from being an obstacle to crafting various Leatherworking patterns that require 125 skill. Tanning Rack skill-ups lowered by 1..." (Nov 6; the extract cut at 1, the WebFetch rendering gave "by 15 skill points").
- Client 71037 has Coarse Grinding Stone grey 90 (seen above). The old value 75 comes from the earlier research note (03-knowledge-sources.md line 53); I did not re-download build 70790.
- Reading of the wording: "provides skill-ups to 90" means the last skill point it can give is at 90, which matches grey = 90 as the end of skill-ups (chance 0 from 90). It says nothing about the chance between yellow (50) and grey. So the wording supports "grey = zero" and nothing else. No entry in the post states any skill-up chance.
- Legacy post http://worldofwarcraft.blizzard.com/en-us/news/24307383 (WebFetch, shortened by the tool): "Working Overtime increases your chance to gain a skill point in all tradeskills..." It gives no number there.
- Not found: any launch-post statement or developer note about the skill-up formula; any blue post. Searches on worldofwarcraft.blizzard.com, news.blizzard.com and the US/EU forums returned none. A Blizzard support article (us.support.blizzard.com/en/article/11365) redirects to a login, not read. A search-engine snippet quotes it as saying a skill point is not guaranteed for green or yellow (S, unread).

### 4. Classic rule history and sourcing (S)

- Warcraft Wiki "Skill up" (WebFetch): Orange 100%, Yellow "Often", Green "Seldom", Grey 0%; "Exact chances for a skillup are not known"; "Estimates can be found by experimenting." No Blizzard citation.
- A search snippet from a Blizzard forum thread on "chance to improve at profession" states Blizzard never gave statements except for orange and grey (unread, S).
- CMaNGOS `src/game/Entities/Player.cpp` (seen via gh): `SkillGainChance(SkillValue, Gray, Green, Yellow)` returns grey chance if `S >= Gray`, else green chance if `S >= Green`, else yellow chance if `S >= Yellow`, else orange chance, times 10; called with `max_value`, `(max_value + min_value) / 2` (integer division), `min_value`; skill read with `GetSkillValuePure` (skill without bonuses); no gain if skill >= max. Roll `irand(1, 1000)`, success if `Roll <= chance`. Config defaults in `mangosd.conf.dist.in`: `SkillChance.Orange = 100`, `Yellow = 75`, `Green = 25`, `Grey = 0`. VMaNGOS has the same function and the same defaults (seen). These are emulator choices, not Blizzard code.
- Computed (not sourced): the mean of the linear rule over the yellow band is 75% and over the green band 25%, so the emulator defaults look like a step average of the linear shape. That is a consistency hint, not proof.
- The linear formula `(grey - skill) / (grey - yellow)` appears as the "usual player estimate" in guides (S, via search snippets: Gamerant, a Wowhead explainer I did not fetch). Origin and measurement quality unknown.
- A Vanilla archive wiki snippet (S) puts yellow at about 60%; a Classic bug thread reports "20 crafts and 0 skill ups" on yellow. These are anecdotes.

### 5. Player evidence on Forever (S, anecdotal)

- SkillUp Forever (GPL-3.0, repo cjber/skillup-forever, cloned to `.cache/skillup-forever/`; read for names and README only, nothing copied). README: "Chance follows the Classic formula": orange 100%, yellow and green `(grey - skill) / (grey - yellow)`, grey or at skill cap 0%. It takes grey from `info.maxTrivialLevel` and `numSkillUps` from `C_TradeSkillUI.GetRecipeInfo`. It states nothing measured. Its changelog 1.14.1 says it is "not yet confirmed" whether Working Overtime adds points or multiplies, so it shows base chance by default.
- Metabot calculator: uses the Classic rule (search snippet only, not fetched). RankedBoost labels its craft counts "estimates" (snippet).
- Working Overtime (Legacy talent, 5 ranks, 4% each, 20% at 5/5; ranks quoted on RankedBoost bonuses page, WebFetch): forum threads (all player posts, no blue reply seen):
  - "Working Overtime - How Does It Actually Work?" /t/working-overtime-how-does-it-actually-work/2420820: argues multiplicative, 80% x 1.20 = 96%; no data.
  - /t/blizzard-please-confirm-if-working-overtime-is-bugged/2417868: poster with 5/5 reports "0% benefit over not having it"; another has not seen it proc in "200+ profession levels".
  - /t/working-overtime-bug/2415462: 14 yellow crafts, about 5 skill-ups with 4/5 (skill level not stated); poster claims "91%" was expected.
  - Sample sizes are far too small to estimate a rate, and the talent may be bugged. Blizzard has not answered.
- I found no player measurement on Forever of base yellow or green rates (searches on Blizzard forums, general web; reddit not reachable via search results). An Ascension-server measurement exists but is another game server and is not usable.

## Formula to code (model `classic-linear-v1`)

Inputs per recipe: `Y` = TrivialSkillLineRankLow, `X` = TrivialSkillLineRankHigh (prefer live `maxTrivialLevel` when the client reports it, otherwise client table for the stamped build), `S` = base skill, `cap` = `maxSkillLevel` of the open profession, `N` = NumSkillUps.

```
G = floor((Y + X) / 2)                       # assumption; CMaNGOS uses integer division
chance(S) =
  0                          if S >= cap     # no gain at the rank cap (75/150/225/300)
  0                          if S >= X       # grey
  1                          if S < Y        # orange (and below), certain
  (X - S) / (X - Y)          otherwise       # Y <= S < X
```

Edge cases:
- S < Y: chance 1, including S below orange only in the theoretical sense. A recipe whose skill requirement is not met cannot be crafted; the planner must not use it (`S < O` means not learnable or not craftable; mark recipe unavailable, not a skill-up). Orange O is not in client data, so take learnability from the live API (`GetRecipeInfo().learned`) or the trainer data, not from MinSkillLineRank.
- S >= X: 0. Degenerate rows with X <= Y (178 span-0 rows, 1 inverted row): the division is skipped by the order above (S < Y gives 1, S >= X gives 0; Y == X has no yellow band). Flag the inverted row (SkillLine 333 spell 22434) as `data-suspect` and exclude it from plans.
- Which S: skill before the craft (the roll happens on the cast; CMaNGOS reads skill at cast time). The planner must step S one at a time and recompute after every success.
- Multi-point (N > 1): not present in build 71037 data. If N > 1 appears, assume a success grants N points (capped at `cap`), so expected gain per craft = N x chance, and mark it `assumption`. Do not model partial rolls.
- Cap: use the open profession's `maxSkillLevel`, not a hard-coded table, since the cap tracks the trained rank. Recipes with grey above the cap (data goes to 350 for Blacksmithing) simply stop at cap.
- Racial or item bonuses: use `skillLevel` (base) and ignore `skillModifier`. Support is CMaNGOS reading `GetSkillValuePure` (S) and the Forever API keeping the two fields separate; whether the Forever server compares colour with base or modified skill is unverified. The in-game colour check below can settle it for a character with a bonus.
- Working Overtime: exclude by default. Optional flags `WO_ADD` (chance + 0.04 x ranks) and `WO_MUL` (chance x (1 + 0.04 x ranks)), both capped at 1; neither is established.
- Alternative models kept switchable: `classic-step-v1` (orange 100, yellow 75, green 25, grey 0 by G boundaries, from CMaNGOS defaults).

## Colour from skill and the in-game check

The colour is a pure function of S with the same thresholds (CMaNGOS boundaries are inclusive at the lower edge of the next colour):

```
S <  Y            orange
Y <= S < G        yellow
G <= S < X        green
S >= X            grey
```

Check against the profession window: the orange threshold O is the recipe's required skill, not in data, so "orange start" cannot be tested offline. The three boundaries Y, G, X can: for each recipe, compare the colour from `relativeDifficulty` against the function above at the character's skill. Mismatches show wrong thresholds or a different boundary rule (inclusive/exclusive, floor/ceil for odd Y + X, or modified vs base skill). Only a character at several skill levels (or alts) exercises all four colours; one character covers one colour per recipe. Not run in this task.

## Design note: addon gathers its own evidence (later version)

1. On `TRADE_SKILL_CRAFT_BEGIN(recipeSpellID)` store `{recipeID, S_before = GetBaseProfessionInfo().skillLevel, cap}`.
2. After the cast ends (`UNIT_SPELLCAST_SUCCEEDED` for the same spell, or `TRADE_SKILL_ITEM_CRAFTED_RESULT`), re-read skill; a rise means a skill-up. `CHAT_MSG_SKILL` ("skill increased") is the cross-check. Verify exact payloads in game before relying on them.
3. Keep counters in SavedVariables keyed by `recipeID:S_before`: `crafts`, `ups`, plus the colour from `relativeDifficulty` and the build number. Skip rows at cap or grey.
4. Export to the Mac companion; aggregate per colour and position inside the band (`(X - S)/(X - Y)` bucketed in tenths) and compare observed rate with model; flag a model when the 95% interval excludes the prediction. Record Working Overtime ranks and `skillModifier` per sample so they can be split out.
5. Cost is about two table increments per craft; nothing runs outside the profession window.

## Could not verify

- Any primary statement of the yellow/green probability on Forever, or on Classic Era.
- Blizzard support article 11365 (login redirect), us.forums blue posts (none found), Wowhead pages (not fetched by rule), Icy Veins (403).
- That relativeDifficulty values map to colours as assumed, and that the in-game colour uses Y, floor((Y+X)/2), X boundaries.
- Whether the server uses base or modified skill, and rounding of G for odd Y + X (593 such rows).
- Working Overtime additive vs multiplicative, and whether it works at all.
- Old Coarse Grinding Stone grey of 75 (taken from earlier research, build 70790 not re-downloaded).
- Contents of the `professionratings`/`baseprofessionratings` gametables, SkillLine and SkillRaceClassInfo rows.
- Whether a few Forever recipes (NumSkillUps) ever exceed 1 in later builds.
