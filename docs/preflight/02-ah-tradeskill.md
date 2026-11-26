# Preflight 02: auction house, professions, trainer, merchant API (Forever client)

Source read: `.cache/wow-ui-source`, branch `forever`, commit `734f065329cff4992835b01a84f210a297db91b6`,
commit subject `1.60.1 (71037)`, dated 2026-11-20. All paths below are relative to `Interface/AddOns/`
inside that clone. wago.tools confirms build 1.60.1.71037 is the latest `wowf` build (created 2026-11-20);
The installed build was 70959, so any 70959 vs 71037 difference was not checked (the game folder was not read).

Reading rules used here. "Doc" = `Blizzard_APIDocumentationGenerated/*.lua`. The docs are NOT exhaustive: Blizzard's own
code calls functions that no doc lists (`GetFilteredRecipeIDs`, `IsTradeSkillReady`, `GetTradeSkillLineForRecipe`,
`GetProfessions`, `GetProfessionInfo`, all the `GetTrainerService*` globals, `GetMerchantItemLink`). So "absent from
the docs" never proves "absent at runtime"; I say which case each time.

How the branch maps to Forever: Forever is game type `camelot` (`Blizzard_ProjectConstants/Camelot/ProjectConstants.lua:1-2`:
`WOW_PROJECT_CAMELOT = 18; WOW_PROJECT_ID = WOW_PROJECT_CAMELOT`). TOCs load the `[Family]` folder (here `Mainline/`)
plus a `[Game]` overlay `Camelot/`. Evidence that camelot loads the Mainline UI: `Blizzard_Professions.toc` says
`AllowLoadGameType: mainline` yet lists `[Game]\...` files `[AllowLoadGameType camelot]` that patch `ProfessionsMixin`; `Blizzard_TrainerUI`
has only a `Mainline/` folder plus `Blizzard_TrainerUI_Camelot.lua`. This is an inference from TOC structure, not a stated rule.

---

## A. Auction house

### A1. Confirmed
- `C_AuctionHouse` exists, 86 functions, `Environment = "All"` (`Blizzard_APIDocumentationGenerated/AuctionHouseDocumentation.lua:1-8`; count by awk).
- Commodity support: `GetCommoditySearchResultInfo`, `GetNumCommoditySearchResults`, `GetCommoditySearchResultsQuantity`,
  `HasFullCommoditySearchResults`, `RequestMoreCommoditySearchResults`, `RefreshCommoditySearchResults`,
  `GetMaxCommoditySearchResultPrice`, `StartCommoditiesPurchase`, `ConfirmCommoditiesPurchase`, `CalculateCommodityDeposit`, `ItemKeyInfo.isCommodity`.
- Rate-limit text, verbatim, line 1034 (`SendSearchQuery`): `"Search queries are restricted to 100 calls per minute. These should not be used to query the entire auction house. See ReplicateItems"`.
  Line 1049 (`SendSellSearchQuery`): same sentence plus `ItemKey should have its iLVL and suffix cleared before calling.`
- `ReplicateItems` doc text, line 948: `"This function should be used in place of an 'allItem' QueryAuctionItems call to query the entire auction house."`
- `QueryAuctionItems` / `GetAuctionItemInfo`: `grep -rE "QueryAuctionItems|GetAuctionItemInfo"` over the whole clone returns ONE hit,
  that sentence above (comment text, line 948). Neither function is documented or called anywhere in the tree. Classic AH functions are not part of this UI.
  Caveat: the docs do not list every runtime function, so I cannot prove they do not exist at runtime; Blizzard's UI does not use them.
- `SendSearchQuery` has no `HasRestrictions` and no `IsProtectedFunction`. Only these seven carry `HasRestrictions = true`: `CancelAuction`, `ConfirmPostCommodity`,
  `ConfirmPostItem`, `PlaceBid`, `PostCommodity`, `PostItem`, `StartCommoditiesPurchase`. Reads and searches are not flagged.
- Every `C_AuctionHouse` function that takes arguments has `SecretArguments = "AllowedWhenUntainted"` (58 occurrences). No function in the AH, TradeSkillUI, Trainer or
  MerchantFrame docs has `SecretReturns` or any `SecretWhen...` flag (grep count 0 for each file). So return values are plain, not secret. The flag
  means secret values may not be passed in from tainted code; ordinary numbers and tables from an addon are fine. (My reading of the name; the clone has no definition text.)

### A2. Signatures and shapes (all from the doc file above)

```
C_AuctionHouse.MakeItemKey(itemID, itemLevel=0, itemSuffix=0, battlePetSpeciesID=0) -> ItemKey
  ItemKey = { itemID, itemLevel=0, itemSuffix=0, battlePetSpeciesID=0 }
C_AuctionHouse.GetItemKeyInfo(itemKey, restrictQualityToFilter=false) -> ItemKeyInfo | nil
  ItemKeyInfo = { itemID, battlePetSpeciesID, itemName, battlePetLink?, appearanceLink?, quality, iconFileID, isPet, isCommodity, isEquipment }
  nil until item data is cached; event ITEM_KEY_ITEM_INFO_RECEIVED(itemID) (Blizzard_AuctionHouseTableBuilder.lua:32,55).
C_AuctionHouse.SendSearchQuery(itemKey, sorts, separateOwnerItems, minLevelFilter=0, maxLevelFilter=0)
  sorts = array of { sortOrder = Enum.AuctionHouseSortOrder.*, reverseSort = bool }  (table is required, may be empty {})
C_AuctionHouse.SendSellSearchQuery(itemKey, sorts, separateOwnerItems)     -- same throttle; used by Blizzard for "byItemID" sell lookup
C_AuctionHouse.SearchForItemKeys(itemKeys, sorts)      -- itemKeys = array of ItemKey; result arrives like a browse query (see A4)
C_AuctionHouse.SendBrowseQuery(query)
  query = { searchString, sorts, minLevel?, maxLevel?, filters? = array of Enum.AuctionHouseFilter, itemClassFilters? = array of { classID, subClassID?, inventoryType? } }
C_AuctionHouse.GetBrowseResults() -> array of BrowseResultInfo
  BrowseResultInfo = { itemKey, appearanceLink?, totalQuantity, minPrice, containsOwnerItem }
C_AuctionHouse.HasFullBrowseResults() -> bool ; RequestMoreBrowseResults()
C_AuctionHouse.GetNumCommoditySearchResults(itemID) -> number
C_AuctionHouse.GetCommoditySearchResultInfo(itemID, index) -> CommoditySearchResultInfo | nil     (index is 1-based luaIndex)
  CommoditySearchResultInfo = { itemID, quantity, unitPrice, auctionID, owners[], totalNumberOfOwners, timeLeftSeconds?, numOwnerItems, containsOwnerItem, containsAccountItem }
C_AuctionHouse.GetCommoditySearchResultsQuantity(itemID) -> total quantity on the book
C_AuctionHouse.GetMaxCommoditySearchResultPrice(itemID) -> BigUInteger | nil
C_AuctionHouse.HasFullCommoditySearchResults(itemID) -> bool
C_AuctionHouse.RequestMoreCommoditySearchResults(itemID) -> hasFullResults(bool)
C_AuctionHouse.RefreshCommoditySearchResults(itemID)
C_AuctionHouse.HasSearchResults(itemKey) -> bool
C_AuctionHouse.GetNumItemSearchResults(itemKey) ; GetItemSearchResultInfo(itemKey, index) -> ItemSearchResultInfo | nil
  ItemSearchResultInfo = { itemKey, owners[], totalNumberOfOwners, timeLeft (AuctionHouseTimeLeftBand), auctionID, quantity, itemLink?, containsOwnerItem,
                           containsAccountItem, containsSocketedItem, bidder?, minBid?, bidAmount?, buyoutAmount?, timeLeftSeconds? }
C_AuctionHouse.GetItemSearchResultsQuantity(itemKey) ; GetMaxItemSearchResultBuyout(itemKey) ; HasFullItemSearchResults(itemKey) ; RequestMoreItemSearchResults(itemKey) -> hasFull ; RefreshItemSearchResults(itemKey, minLevel?, maxLevel?)
C_AuctionHouse.IsThrottledMessageSystemReady() -> bool
C_AuctionHouse.GetItemCommodityStatus(ItemLocation) -> Enum.ItemCommodityStatus {Unknown=0, Item=1, Commodity=2}
   NOTE: takes an ItemLocation of an owned bag item, NOT an itemID. For reagents you do not hold, use GetItemKeyInfo(MakeItemKey(id)).isCommodity.
C_AuctionHouse.ReplicateItems()  -- no args, no return. Then REPLICATE_ITEM_LIST_UPDATE, GetNumReplicateItems(), GetReplicateItemInfo(i), GetReplicateItemLink(i), GetReplicateItemTimeLeft(i)
  ReplicateItemInfo = { name?, texture?, count, qualityID, usable?, level, levelType?, minBid, minIncrement, buyoutPrice, bidAmount, highBidder?, bidderFullName?, owner?, ownerFullName?, saleStatus, itemID, hasAllInfo? }
C_AuctionHouse.SupportsCopperValues() -> bool ; ShouldAutoPopulatePrice() -> bool ; CloseAuctionHouse()
```
Enums (`AuctionHouseEnumsDocumentation.lua`): `AuctionHouseSortOrder` Price=0 Name=1 Level=2 Bid=3 Buyout=4 TimeRemaining=5;
`AuctionHouseCommoditySortOrder` UnitPrice=0 Quantity=1; `AuctionHouseItemSortOrder` Bid=0 Buyout=1; `AuctionHouseTimeLeftBand` Short=0 Medium=1 Long=2 VeryLong=3;
`AuctionHouseFilter` None=0 UncollectedOnly=1 UsableOnly=2 CurrentExpansionOnly=3 UpgradesOnly=4 ExactMatch=5 PoorQuality=6 Common=7 Uncommon=8 Rare=9 Epic=10 Legendary=11 Artifact=12 LegendaryCraftedItemOnly=13.
`Enum.ItemClass.Tradegoods` etc. are in `ItemConstantsDocumentation.lua` and used by the Camelot category tree.

### A3. Events (payloads from the doc)
| Event | Payload | Note |
|---|---|---|
| `AUCTION_HOUSE_SHOW` | none | documented line 1237. Blizzard's own UI does not listen for it; it opens via `RegisterPlayerInteraction(Enum.PlayerInteractionType.Auctioneer, ...)` (`Blizzard_AuctionHouseUI_Bootstrap.lua`). Whether the event fires at runtime: unverified. |
| `AUCTION_HOUSE_CLOSED` | none | the UI calls `C_AuctionHouse.CloseAuctionHouse()` on hide (`Blizzard_AuctionHouseFrame.lua`, `OnHide`). Do not call it from the addon. |
| `COMMODITY_SEARCH_RESULTS_UPDATED` | `itemID` | `UniqueEvent` (coalesced). First page of a commodity book arrived/refreshed. |
| `COMMODITY_SEARCH_RESULTS_ADDED` | `itemID` | more rows after `RequestMoreCommoditySearchResults`. |
| `COMMODITY_SEARCH_RESULTS_RECEIVED` | none | Blizzard's buy display sets `resultsLoaded = true` on it (`Blizzard_AuctionHouseCommoditiesBuyFrame.lua:98`). Carries no itemID, so correlate with the one you just queried. |
| `ITEM_SEARCH_RESULTS_UPDATED` | `itemKey, newAuctionID?` | `UniqueEvent`. |
| `ITEM_SEARCH_RESULTS_ADDED` | `itemKey` | |
| `AUCTION_HOUSE_NEW_RESULTS_RECEIVED` | `itemKey?` (nil for browse) | doc: "not used in the base UI but is included for AddOn ease-of-use". |
| `AUCTION_HOUSE_BROWSE_RESULTS_UPDATED` / `_ADDED(addedBrowseResults)` / `_FAILURE` | none / table / none | UI: `Blizzard_AuctionHouseBrowseResultsFrame.lua:9-12,74-79`. |
| `AUCTION_HOUSE_THROTTLED_SYSTEM_READY` | none | UI re-checks the post button on it and on `..._MESSAGE_SENT` (`Blizzard_AuctionHouseSellFrame.lua:258-322`). Others: `_MESSAGE_QUEUED`, `_MESSAGE_SENT`, `_MESSAGE_RESPONSE_RECEIVED`, `_MESSAGE_DROPPED` (all no payload). |
| `ITEM_KEY_ITEM_INFO_RECEIVED` | `itemID` | `GetItemKeyInfo` was nil before. |
| `REPLICATE_ITEM_LIST_UPDATE` | none | |
| `AUCTION_HOUSE_SHOW_ERROR` | `AuctionHouseError` enum (0..26, 27 values; 7=IsBusy, 8=Unavailable) | |

### A4. Recipe: price ~40 reagent IDs from one click, under 100/min
What the docs and Blizzard code support (nothing here was run in game):
1. Gate on window open: set `ahOpen = true` on `AUCTION_HOUSE_SHOW`, clear on `AUCTION_HOUSE_CLOSED`. Fallback if the event does not fire: the click handler
   checks `AuctionHouseFrame and AuctionHouseFrame:IsShown()` (frame name from `Blizzard_AuctionHouseUI_Bootstrap.lua`).
2. For each itemID: `key = C_AuctionHouse.MakeItemKey(id)`; `info = C_AuctionHouse.GetItemKeyInfo(key)`; if nil, wait for `ITEM_KEY_ITEM_INFO_RECEIVED` (does not use a search query, not rate-limited as far as the docs say).
3. Queue: send one `SendSearchQuery` at a time. Blizzard's own commodity flow: `C_AuctionHouse.SendSearchQuery(itemKey, sorts, false)` with `sorts = {}` for the BuyCommodities context
   (that context is in none of the sort-init lists, `Blizzard_AuctionHouseFrame.lua:166-208`, so `GetSortTypes` returns `{}`). Results come back cheapest-first (see A5).
   Advance to the next ID on `COMMODITY_SEARCH_RESULTS_UPDATED(itemID)` (commodity) or `ITEM_SEARCH_RESULTS_UPDATED(itemKey)` (non-commodity). Add a timeout (suggest 3 s, my choice) and
   also gate each send on `C_AuctionHouse.IsThrottledMessageSystemReady()`; if false, wait for `AUCTION_HOUSE_THROTTLED_SYSTEM_READY`.
4. Read price: commodity: `GetCommoditySearchResultInfo(itemID, 1).unitPrice` is the cheapest unit price (copper); depth via the loop in A5.
   Non-commodity: `GetItemSearchResultInfo(itemKey, 1).buyoutAmount / quantity` (buyoutAmount is for the whole stack/listing; may be nil for bid-only auctions).
5. Budget: 40 items is 40 `SendSearchQuery` calls, under the documented 100/min cap. Do NOT also run extra queries (the user's own AH browsing shares the same cap; Blizzard's UI sends queries too). Leave headroom, e.g. cap the scan at 60 calls/min.
6. Cheaper alternative that is documented but not used by Blizzard's UI for this purpose: `C_AuctionHouse.SearchForItemKeys(itemKeys, sorts)` with all 40 keys in one call (Blizzard uses the sibling `SearchForFavorites` the same way,
   `Blizzard_AuctionHouseFrame.lua:~778`). Expected result path: browse-style (`AUCTION_HOUSE_BROWSE_RESULTS_UPDATED`, `GetBrowseResults()` rows with `itemKey`, `minPrice`, `totalQuantity`, `HasFullBrowseResults`/`RequestMoreBrowseResults`).
   UNVERIFIED: maximum keys per call, whether it throttles as one message, and whether rows return as browse results. Treat as an optimisation to test in game; fall back to step 3.
7. Not recommended for 40 items: `ReplicateItems()` (full dump; the doc's own pointer for whole-AH scans). Restrictions (cooldown, hardware event) are not stated anywhere in the clone: unverified.
   If used, `GetReplicateItemInfo(i).buyoutPrice` is per listing and `count` the stack, so unit price = `buyoutPrice / count`; whether commodity rows are included is unverified.
8. `SendBrowseQuery` by name is a third path: `{ searchString = "Copper Bar", sorts = {{sortOrder=Enum.AuctionHouseSortOrder.Price, reverseSort=false}}, itemClassFilters = {{classID=Enum.ItemClass.Tradegoods}}, filters = {Enum.AuctionHouseFilter.ExactMatch} }`
   returns one row per item key with `minPrice` and `totalQuantity`. Name collisions and localisation make IDs the better key.

Hardware event: no doc field exists for it in this clone (the only "hardware" text is gamepad input in `InputDocumentation.lua`). Nothing marks the search functions protected. So: "needs a click" is a product rule from the brief, not an API fact I could confirm. Whether the engine rejects search calls from insecure code without a hardware event: unverified.

### A5. How Blizzard walks a commodity order book (for price impact)
- `AuctionHouseUtil.AggregateSearchResultsByQuantity(itemID, quantity)` (`Blizzard_AuctionHouseUtil.lua:207-229`): loops `for i = 1, GetNumCommoditySearchResults(itemID)`, takes row `i = GetCommoditySearchResultInfo(itemID, i)`,
  `available = row.quantity - row.numOwnerItems`, `take = min(available, remaining)`, `totalPrice += row.unitPrice * take`, stops when `remaining <= 0`. This is exactly the price-impact walk: rows are sorted ascending by unit price.
- `AggregateCommoditySearchResultsByMaxPrice(itemID, maxPrice)` (`:232-250`) `break`s at the first row whose `unitPrice > maxPrice`, which confirms ascending order (code assumption, not a doc statement).
- Pagination: `AuctionHouseCommoditiesListMixin:RefreshScrollFrame` (`Blizzard_AuctionHouseCommoditiesList.lua:~100-107`): if `not HasFullCommoditySearchResults(itemID)` and the list is near its end, call `RequestMoreCommoditySearchResults(itemID)`;
  new rows arrive via `COMMODITY_SEARCH_RESULTS_ADDED(itemID)`. Is `RequestMoreCommoditySearchResults` throttled/counted in the 100/min? Unverified; budget it as if it is.
- Total depth: `GetCommoditySearchResultsQuantity(itemID)`. Own listings are excluded via `numOwnerItems` (use `separateOwnerItems=false` as Blizzard does for buying).
- Unit price is in copper; `SupportsCopperValues()` decides whether the UI rounds to silver (`Blizzard_AuctionHouseSellFrame.lua:497`). Value of that call on Forever: unverified.

### A6. Forever-specific (Camelot) AH
`Blizzard_AuctionHouseUI/Camelot/Blizzard_AuctionData.lua` is the only Camelot file. It sets `AuctionHouse_ShouldUseRequiredLevel() = true`, builds the category tree (Weapons, Armor, Containers with soul bags/quivers/ammo pouches,
Consumables, Trade Goods via `GenerateSubCategoriesAndFiltersFromSubClass(Enum.ItemClass.Tradegoods)`, Projectile, Recipes with a "recipe skill" detail column, Quest Items, Miscellaneous, WoW Token). Nothing changes the query functions.
The TOC (`Blizzard_AuctionHouseUI.toc`) uses `[Game]\Blizzard_AuctionData.lua [AllowLoadGameType camelot]` and `AllowLoadGameType: mainline, cata, mists` (camelot not named; same inference as above).
Unknown without the live game: which Forever items are commodities versus single-item auctions (check `GetItemKeyInfo(key).isCommodity` per item at runtime; handle both result paths).

---

## B. Professions

### B1. What the docs list (`TradeSkillUIDocumentation.lua`, 90 functions, `TradeSkillUITypesDocumentation.lua`)
Not documented and not referenced anywhere in the tree: `C_TradeSkillUI.GetAllRecipeIDs` (grep: 0 hits). Documented and used by Blizzard UI:
`GetRecipeInfo(recipeSpellID, recipeLevel?)`, `GetRecipeInfoForSkillLineAbility(skillLineAbilityID, recipeLevel?)`, `GetRecipeSchematic(recipeSpellID, isRecraft, recipeLevel?)`,
`GetRecipeOutputItemData(recipeSpellID, reagents?, allocationItemGUID?, overrideQualityID?, recraftOrderID?)`, `GetBaseProfessionInfo()`, `GetChildProfessionInfo()`, `GetChildProfessionInfos()`,
`GetProfessionInfoBySkillLineID(skillLineID)`, `GetProfessionInfoByRecipeID(recipeID)`, `GetAllProfessionTradeSkillLines()`, `GetRecipesTracked(isRecraft)`, `IsRecipeProfessionLearned(recipeID)`, `IsRecipeInSkillLine(recipeID, skillLineID)`,
`IsRecipeInBaseSkillLine(recipeID)`, `GetShowLearned/SetShowLearned`, `GetShowUnlearned/SetShowUnlearned`, `OpenTradeSkill(skillLineID) -> opened(bool)`, `OpenRecipe(recipeID)`, `CloseTradeSkill()`.
Undocumented but used by Blizzard (exist at runtime in the sense that shipped UI code calls them): `GetFilteredRecipeIDs()` (`Blizzard_Professions.lua:847`), `IsTradeSkillReady()` (`:285`), `IsDataSourceChanging()` (`Blizzard_ProfessionsFrame.lua:~153`),
`GetCategories()`, `GetCategoryInfo(categoryID)`, `GetTradeSkillLineForRecipe(recipeID)` (`ProfessionsUtil.lua:~82`) -> `tradeSkillID, skillLineName, parentTradeSkillID`, `IsTradeSkillGuild/Linked/NPCCrafting`, and the filter setters/getters (`SetOnlyShowSkillUpRecipes`, `ClearRecipeCategoryFilter`, ...).
Globals used by the Camelot UI: `GetProfessions()` -> up to 7 indexes (prim1, prim2, sec1..sec5), `GetProfessionInfo(index)` -> `name, texture, rank, maxRank, numSpells, spellOffset, skillLine, rankModifier, specializationIndex, specializationOffset, skillLineName`
(`Blizzard_Professions/Camelot/Blizzard_ProfessionsFrame.lua:4,48`; `Blizzard_ProfessionsBook/Camelot/Blizzard_ProfessionsBook.lua:21,55`).

### B2. Fields (`TradeSkillRecipeInfo`, `TradeSkillUITypesDocumentation.lua`)
1. Recipe list for the OPEN profession: `GetFilteredRecipeIDs()` (undocumented, filter-dependent). Blizzard builds its list with it, then `IsRecipeInSkillLine(recipeID, professionID)` (`Blizzard_Professions.lua:847-849`). `GetAllRecipeIDs` does not exist in this branch.
   Important: the Camelot override calls `C_TradeSkillUI.SetShowUnlearned(false)` after building each list (`Blizzard_ProfessionsTemplates/Camelot/Blizzard_Professions.lua:12-17`), `GetDefaultShowUnlearned` returns false. So by default only learned recipes are listed.
   To also capture unlearned recipes the addon must temporarily set `SetShowUnlearned(true)` (and clear filters) and restore afterwards, as Blizzard's `Professions.GetCurrentFilterSet/ApplyfilterSet` does (`Blizzard_Professions.lua:1171-1200`). Filter changes fire `TRADE_SKILL_LIST_UPDATE` again, so guard against re-entry.
2. Difficulty colour: `recipeInfo.relativeDifficulty` (Nilable) `Enum.TradeskillRelativeDifficulty` Optimal=0, Medium=1, Easy=2, Trivial=3. Blizzard colours: Optimal=`DIFFICULT_DIFFICULTY_COLOR`, Medium=`FAIR_...`, Easy=`EASY_...` (`Blizzard_ProfessionsRecipeList.lua:1-5`); Trivial has no entry. By name the mapping is orange/yellow/green/grey (names in `FontStyles.xml:334-350`),
   the RGB values are not in the clone. Mapping of 0..3 onto orange..grey follows Blizzard's use, not a stated rule.
3. `numSkillUps` (number) and `canSkillUp` (bool). UI shows the number only when `Optimal` and `> 1` (`Blizzard_ProfessionsRecipeList.lua:287-326`); icon only if `canSkillUp`.
4. Learned: `learned` (bool); also `disabled`, `disabledReason?`, `craftable`, `firstCraft`, `favorite`, `sourceType?`. `C_TradeSkillUI.IsRecipeProfessionLearned(recipeID)` is called by the objective tracker without the profession window being necessarily open (`Blizzard_ObjectiveTracker/Blizzard_ProfessionsRecipeTracker.lua:50`).
5. Reagents: `C_TradeSkillUI.GetRecipeSchematic(recipeSpellID, false)` -> `{ recipeID, icon, quantityMin, quantityMax, name, recipeType, outputItemID?, reagentSlotSchematics[], isRecraft, hasCraftingOperationInfo }`;
   each `reagentSlotSchematics[i]` = `{ reagents[] of {itemID?|currencyID?}, reagentType (Enum.CraftingReagentType Modifying=0 Basic=1 Finishing=2 Automatic=3), quantityRequired, variableQuantities[], dataSlotType, dataSlotIndex, slotIndex, required, hiddenInCraftingForm, slotInfo? }`.
   Take `reagentType == Enum.CraftingReagentType.Basic`, `reagents[1].itemID`, `quantityRequired` (Blizzard's own helper `ProfessionsUtil.CreateRecipeReagentsForAllBasicReagents`, `ProfessionsUtil.lua:~110`).
   Client tables (SpellReagents) remain the better offline source; this call is for cross-checking.
6. Crafted item: `GetRecipeSchematic(...).outputItemID`, or `GetRecipeOutputItemData(recipeSpellID)` -> `{ icon, hyperlink?, itemID? }`; also `recipeInfo.hyperlink`, `recipeInfo.icon`. `quantityMin/Max` for yield.
7. Skill: `ProfessionInfo = { profession?, professionID, sourceCounter, professionName, expansionName, skillLevel, maxSkillLevel, skillModifier, isPrimaryProfession, parentProfessionID?, parentProfessionName? }` from `GetBaseProfessionInfo()`, `GetChildProfessionInfo()`, `GetProfessionInfoBySkillLineID(id)`.
   More reliable before/without a trade skill open: `GetProfessions()` + `GetProfessionInfo(index)` -> `rank, maxRank, rankModifier, skillLine`.
8. Thresholds: no field gives the yellow/grey skill numbers. Candidates: `recipeInfo.maxTrivialLevel` (number; its semantics are not defined anywhere in the clone, only used as a sort key at `Blizzard_Professions.lua:824-833`: UNVERIFIED that it equals `TrivialSkillLineRankHigh`;
   test in game against client tables). `GetCraftingOperationInfo` has `lowerSkillThreshold` / `upperSkillTreshold` but belongs to quality crafting (`hasCraftingOperationInfo`), not classic skill-ups. No field gives the skill at which a recipe becomes learnable;
   `GetRecipeRequirements` returns only spell focus / totem / area. Use `relativeDifficulty` colour plus client tables.

### B3. Data before the profession window has been opened (answer: not guaranteed, strong signs it is empty)
Evidence from Blizzard code:
- `Professions.GetProfessionInfo()` (`Blizzard_Professions.lua:1665-1673`) comment: "Child profession info will be unavailable in some NPC crafting contexts"; tests `professionInfo.professionID == 0`.
- Camelot `ProfessionsMixin:RecastSelectedProfession` (`Camelot/Blizzard_ProfessionsFrame.lua:92-98`) treats `Professions.GetEffectiveSkillLineID() ~= 0` as "a trade skill is open"; `GetEffectiveSkillLineID` = `parentProfessionID or professionID` of `GetChildProfessionInfo()/GetBaseProfessionInfo()` (`:1678-1682`). So both return `professionID == 0` when nothing is open.
- Camelot book page (`Camelot/Blizzard_ProfessionsBook.lua:28-36`): `C_TradeSkillUI.GetProfessionInfoBySkillLineID(skillLine)` is patched when it returns `skillLevel == 0 and maxSkillLevel == 0` by copying `rank, maxRank, rankModifier` from `GetProfessionInfo(index)`. Blizzard needed that fallback for the overview page, which shows with no profession loaded.
- `CanShowBar` requires `C_TradeSkillUI.IsTradeSkillReady()` and `maxSkillLevel ~= 0` (`Blizzard_Professions.lua:285`).
- Opening a profession on Forever is a spell cast: `ProfessionsLargeRightTabMixin:CastProfessionSpell` calls `C_SpellBook.CastSpellBookItem(self.spellOffsetIndex + 1, Enum.SpellBookSpellBank.Player)` (`Blizzard_ProfessionsTemplates.lua:965-969`), which raises `TRADE_SKILL_SHOW`.
  Camelot comment: "Casting while a trade skill is open re-enters SetTradeSkill during TRADE_SKILL_SHOW." Alternative entry used by shared code: `C_TradeSkillUI.OpenTradeSkill(skillLineID)` (`Blizzard_Professions_Bootstrap.lua:17`, `ProfessionsUtil.lua:~101`), always from a UI click. Any restriction (hardware event, combat) is not stated in the clone: unverified.
No comment in the code states "returns nothing before open" in those words; this is a reading of the guards above. Whether `GetRecipeInfo`/`GetRecipeSchematic` work for a known recipe ID with no trade skill open: unverified (no code path calls them closed except the tracker's `IsRecipeProfessionLearned`).

### B4. Recommended capture strategy
- Hook `TRADE_SKILL_LIST_UPDATE` (UniqueEvent, no payload) as the trigger, with `TRADE_SKILL_SHOW` only to arm a flag and `TRADE_SKILL_DATA_SOURCE_CHANGED` to invalidate. Blizzard's own frame reads data in `TRADE_SKILL_LIST_UPDATE` after checking `C_TradeSkillUI.IsDataSourceChanging()` (`Blizzard_ProfessionsFrame.lua:148-170`: "Always yield to a subsequent update if the data source hasn't been rebuilt"). Copy that guard: ignore the event while `IsDataSourceChanging()` is true or `IsTradeSkillReady()` is false.
- Read on a short debounce (e.g. 0.2 s after the last update) because filter changes and child changes fire repeated updates.
- Calls, in order: `GetBaseProfessionInfo()` and `GetChildProfessionInfo()` (store `professionID`, `parentProfessionID`, `professionName`, `skillLevel`, `maxSkillLevel`, `skillModifier`); skip guild / linked / NPC crafting views (`IsTradeSkillGuild()`, `IsTradeSkillLinked()`, `IsNPCCrafting()`, `IsRuneforging()`);
  save the filter state (`GetShowLearned`, `GetShowUnlearned`, `GetOnlyShowMakeableRecipes`, `GetOnlyShowSkillUpRecipes`, ...), set show learned+unlearned true and clear the filters, `ids = GetFilteredRecipeIDs()`, then restore. For each id `GetRecipeInfo(id)` (fields in B2: `learned, relativeDifficulty, numSkillUps, canSkillUp, maxTrivialLevel, skillLineAbilityID, categoryID, previousRecipeID/nextRecipeID, hyperlink`), `GetRecipeSchematic(id, false)` for reagents and `outputItemID`.
  Stamp every record with time, build, and `professionID`. Also read `GetProfessions()`/`GetProfessionInfo(i)` on `SKILL_LINES_CHANGED` (event Blizzard registers in `ProfessionsFrameEvents`) for current/max skill without the window, tagged as "skill only".
- Do not call `OpenTradeSkill` or `CastSpellBookItem` automatically; the brief says capture happens when the player opens the window.
- Recipes with `previousRecipeID`/`nextRecipeID` are rank chains; Blizzard walks to the first rank with `Professions.GetFirstRecipe` (`Blizzard_Professions.lua:314-322`). The list may contain only base recipes: iterate the chain with `GetRecipeInfo(nextRecipeID)`.

### B5. Child skill lines on Forever
- Client data (wago `SkillLine` for build 1.60.1.71037, cached at `.cache/wago/1.60.1.71037/SkillLine.csv`, fetched with `?build=1.60.1.71037`): row `164 Blacksmithing`, `ParentSkillLineID 0`, `CanLink 1`, `Flags 128`; and row `2938 Blacksmithing`, `ParentSkillLineID 164`, `ParentTierIndex 4`, `CanLink 0`, `ExpansionNameSharedStringID 1161`.
  So 164 has exactly one child (2938). All 13 profession rows follow the pattern (2937 Alchemy under 171, 2938 under 164, 2939 Cooking under 185, 2940 Enchanting under 333, 2941 Engineering under 202, 2942 First Aid under 129, 2943 Fishing under 356, 2944 Herbalism under 182, 2945 Leatherworking under 165, 2946 Mining under 186, 2947 Skinning under 393, 2948 Tailoring under 197, 2988 Poisons under 40).
- `SkillLineAbility.csv` (same build): all 527 Blacksmithing ability rows have `SkillLine = 164`; none use 2938 (Alchemy: 212 rows under 171, none under 2937). So recipes hang off the parent line in the data.
- Blizzard code is written for the parent/child model: `professionInfo.parentProfessionID`, `GetChildProfessionInfos()`, expansion dropdown hidden when `#professionInfos <= 1` (`Blizzard_ProfessionsRankBar.lua:~49-53`), and Camelot `Professions.GetNewestKnownProfessionInfo()` returns `GetBaseProfessionInfo()` (`Camelot/Blizzard_Professions.lua:27-29`), i.e. Forever skips "newest expansion child" selection.
- Not determinable offline: what `professionID` vs `parentProfessionID` hold in the live `ProfessionInfo` for Blacksmithing (164, or 2938 with parent 164). Store both verbatim and key your own data on the parent (164) plus `skillLineAbilityID`.

---

## C. Trainer window

Camelot UI: `Blizzard_TrainerUI/Mainline/Blizzard_TrainerUI.lua` (880 lines) plus `Blizzard_TrainerUI_Camelot.lua` (36 lines, only layout, plus `TrainerUI_UseCategories`). Documented system `C_Trainer` (`TrainerDocumentation.lua`):
`GetTrainerType() -> Enum.TrainerType {General=0, TalentsObsolete=1, Tradeskills=2, Pet=3}`, `GetCategorizeTrainerUI()/SetCategorizeTrainerUI(bool)`. Events documented: `TRAINER_SHOW`, `TRAINER_UPDATE`, `TRAINER_CLOSED`, `TRAINER_DESCRIPTION_UPDATE`, `TRAINER_SERVICE_INFO_NAME_UPDATE` (UniqueEvent), all without payload.
The trainer service functions are classic-style GLOBALS that no doc lists but the UI calls. `C_TrainerUI` does not exist in the tree; `GetTrainerServiceItemLink` does not exist in the tree (grep over all `Interface/`: the only `TrainerService` identifiers are those below).

Return shapes, from the UI's own call sites:
| Call | Returns | Evidence |
|---|---|---|
| `GetNumTrainerServices()` | count (respects type filters) | `:460` |
| `GetTrainerServiceInfo(i)` | `serviceName, serviceType ("available"\|"unavailable"\|"used"), texture, reqLevel, serviceSubText, category` | `:469,618`; `"used"` = already known |
| `GetTrainerServiceSkillReq(i)` | `skill (profession name string), rank (number), hasSkillReq (bool, player meets it)` | `:637` |
| `GetTrainerServiceCost(i)` | `moneyCost (copper; training points for pet trainers), isProfession` | `:692` |
| `GetTrainerServiceNumAbilityReq(i)`, `GetTrainerServiceAbilityReq(i, j)` | `n`; `abilityName, hasAbilReq` | `:649-653` |
| `GetTrainerServiceStepIndex()` | index of the "next profession step" entry, skipped in the list | `:462,830` |
| `GetTrainerServiceSkillLine(i)` | profession name for the confirm dialog | `:43-45` |
| `GetTrainerTradeskillRankValues()` | `rank, maxRank, rankModifier` of the trainer's profession | `:~552` |
| `GetTrainerServiceTypeFilter(f)` / `SetTrainerServiceTypeFilter(f, bool)` | f in `"available","unavailable","used"` | `:230-235,253-263` |
| `IsTradeskillTrainer()`, `GetTrainerSelectionIndex()`, `SelectTrainerService(i)`, `CloseTrainer()` | | |
Do not call `BuyTrainerService(i)` (acts on the account; the brief forbids acting without a click).

Needed fields per service: required skill = `GetTrainerServiceSkillReq` (`skill`, `rank`); required character level = 4th return of `GetTrainerServiceInfo` (Blizzard shows it only when `> 1`); money cost = `GetTrainerServiceCost` first return. The "(Rank 4)" style text is the 5th return (`serviceSubText`).
Filters matter: the visible list depends on the three type filters; the TOC saves them as `TRAINER_FILTER_*` only for `classic` (`Blizzard_TrainerUI.toc`), so on Forever they are session state. For a complete capture, read the filters, and if any is off, ask the player to enable it (changing it fires `TRAINER_UPDATE` and the UI sets `filterPending`); or accept a partial capture and flag it.

Mapping a service to a recipe spell ID (no direct call exists):
1. Best candidate: `C_TooltipInfo.GetTrainerService(serviceIndex)` (documented, `TooltipInfoDocumentation.lua:1148`, `MayReturnNothing`, `SecretArguments = AllowedWhenUntainted`) returns `TooltipData`. Blizzard's `TooltipUtil.GetDisplayedSpell` uses `tooltipData.id` when `tooltip:IsTooltipType(Enum.TooltipDataType.Spell)` (`Blizzard_SharedXMLGame/Tooltip/TooltipUtil.lua:21-27`). The struct itself is not defined in the docs. So: `data.type == Enum.TooltipDataType.Spell` then `data.id` is the spell ID. UNVERIFIED that trainer tooltips on Forever are typed Spell with the recipe spell as `id` (they could be Item for recipe-item trainers); test in game.
2. Fallback: match `serviceName` (+ `serviceSubText` rank) to the recipe spell name from client tables or `C_Spell.GetSpellName(spellID)`, restricted to spells of the trainer's profession (`GetTrainerServiceSkillLine`). Weak where several ranks share a name; flag as "mapped by name".
3. `GameTooltip:SetTrainerService(i)` followed by `GameTooltip:GetSpell()` is the old route; this clone's tooltip code routes `SetTrainerService` through `C_TooltipInfo.GetTrainerService` (`TooltipDataHandler.lua:583`), so route 1 is the same data.
Names can arrive late: `TRAINER_SERVICE_INFO_NAME_UPDATE` means re-read; the UI shows `UNKNOWN` when `serviceName` is nil (`:620`).

---

## D. Merchant and sell price
- Sell price: `C_Item.GetItemInfo(itemInfo)` (itemInfo = ID, link or name; `ItemDocumentation.lua:626`, `MayReturnNothing`): returns, in order, `itemName, itemLink, itemQuality, itemLevel, itemMinLevel, itemType, itemSubType, itemStackCount, itemEquipLoc, itemTexture, sellPrice (copper, per single item), classID, subclassID, bindType, expansionID, setID?, isCraftingReagent, itemDescription`.
  Returns nothing when uncached: `C_Item.RequestLoadItemDataByID(id)`, then `ITEM_DATA_LOAD_RESULT(itemID, success)` or `GET_ITEM_INFO_RECEIVED(itemID, success)` (`ItemDocumentation.lua:1813-1864`). `IsItemDataCachedByID(id)` exists. Blizzard itself calls `C_Item.GetItemInfo(id)` (`Blizzard_AuctionHouseBrowseResultsFrame.lua:~148`).
- Vendor buy price: `C_MerchantFrame.GetItemInfo(index)` (`MerchantFrameDocumentation.lua:27`; used by `Blizzard_UIPanels_Game/Mainline/MerchantFrame.lua:290`) -> `MerchantItemInfo = { name?, texture, price, stackCount, numAvailable, isPurchasable, isUsable, hasExtendedCost, currencyID?, spellID?, isQuestStartItem }`.
  `price` is for a whole `stackCount` bundle (Blizzard divides: `info.price / info.stackCount`, `MerchantFrame.lua:719`); unit price = `price / stackCount`. Skip rows with `hasExtendedCost` and `price <= 0` (currency/honor purchases, `:303`). The struct has no itemID: get it from `GetMerchantItemLink(index)` (parse `item:<id>`) or `GetMerchantItemID(index)` (both global, undocumented, called in `MerchantFrame.lua:359`); count via `GetMerchantNumItems()`.
- Events: `MERCHANT_SHOW`, `MERCHANT_UPDATE`, `MERCHANT_CLOSED`, `MERCHANT_FILTER_ITEM_UPDATE(itemID)`. Capture on `MERCHANT_SHOW` and again on `MERCHANT_UPDATE` (stock changes).
- Both `Vanilla/MerchantFrame.lua` (global `GetMerchantItemInfo(index)` -> `name, texture, price, stackCount, numAvailable, isPurchasable, isUsable, extendedCost, currencyID`) and `Mainline/MerchantFrame.lua` exist; the TOC lists the Mainline one for `mainline` and Vanilla for `vanilla` only (`Blizzard_UIPanels_Game.toc:110-115`). By the same inference as above Forever uses Mainline; write the reader to try `C_MerchantFrame.GetItemInfo` and fall back to `GetMerchantItemInfo`.
- Strong Flux, Green Dye etc. are plain vendor items: the price appears only while a vendor that sells them is open; the addon cannot read it remotely. Client data (`ItemSparse.BuyPrice`) is the offline source.

---

## Could not verify (needs the live game or data I did not read)
- Any runtime behaviour: whether calls return data, whether events fire, whether `AUCTION_HOUSE_SHOW` fires on Forever, hardware-event or protection rules for `SendSearchQuery`, `ReplicateItems`, `OpenTradeSkill`, `CastSpellBookItem` (the clone has no field for them).
- `ReplicateItems` restrictions (cooldown, size), `SearchForItemKeys` limits and result path, whether `RequestMore...` counts toward 100/min.
- Which Forever items are commodities; whether `SupportsCopperValues()` is true; whether rows are sorted ascending without a sort table (inferred from Blizzard's aggregation code only).
- Exact RGB of orange/yellow/green/grey (constants not in the clone); semantics of `maxTrivialLevel`; what `relativeDifficulty` is when `nil`.
- Whether `GetRecipeInfo`/`GetRecipeSchematic` work for recipe IDs when no trade skill is open; the live `professionID`/`parentProfessionID` pair for Blacksmithing.
- Trainer tooltip data type and `id` meaning; whether `GetNumTrainerServices` under default filters hides "used"/"unavailable" rows.
- Any difference between build 70959 (installed) and 71037 (clone). The game folder was not read.
- The wago `?build=` alias worked for `SkillLine` (200, 14 KB, 154 rows); I did not confirm the CSV's own build stamp other than by requesting `1.60.1.71037` per `https://wago.tools/llms.txt` (which says `?build={version}` is an alias for `?version=`).
- Sell price vs vendor price of specific reagents (not in scope; no item data was read).
