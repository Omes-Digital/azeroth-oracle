# In-game checklist

Nothing in this repository has run in the real client. This list is the first run. Work through it in order and note what you see next to each step; the expected result is in the right-hand column.

## Before you start the game

Link the two addon folders into the game folder (put your own game folder in place of `<World of Warcraft>`, and adjust the first path if the repository lives elsewhere):

```bash
ln -s ~/Documents/GitHub/azeroth-oracle/AzerothOracle "<World of Warcraft>/_forever_/Interface/AddOns/AzerothOracle"
```

```bash
ln -s ~/Documents/GitHub/azeroth-oracle/AzerothOracle_Data "<World of Warcraft>/_forever_/Interface/AddOns/AzerothOracle_Data"
```

The helper rewrites `AzerothOracle/Inbox.lua` while you play, and `AzerothOracle/PublicPrices.lua` once you allow
it for the Price files rows of section 4. Keep both out of your commits:

```bash
git update-index --skip-worktree AzerothOracle/Inbox.lua AzerothOracle/PublicPrices.lua
```

In the game, turn on error popups once so nothing fails silently: `/console scriptErrors 1`.

Every step below says what to click in the addon's window. The typed shortcuts have one table of their own, at the end of section 1.

## 1. Loading

| Step | Expected |
|---|---|
| Character select, AddOns button | "Azeroth Oracle" and "Azeroth Oracle Data" are listed, enabled, and not marked out of date |
| Log in | No Lua error popup. A book icon sits at the minimap |
| First login with the addon | One chat line: "Azeroth Oracle is ready. Click the book at the minimap." It does not come back after a click on Reload |
| Click the minimap icon | The window opens; a second click closes it |
| Click Help in the bar at the top of the window | The help card, with the sections "In this window", "Tools", "Typed shortcuts", "Status" and "Privacy". Only "Typed shortcuts" names a command. Under Status: "Game data: build 1.60.1.N, your client is N", with the same N. A higher client number means the game was patched after this release; the addon still works and says so once in chat. "Events that failed to register: none" |
| Hover the minimap icon | A tooltip: "Azeroth Oracle", "Left-click: open", "Right-click: copy your character snapshot", "Drag: move" |
| Hover the addon compartment entry (the addons button by the minimap) | A tooltip: "Azeroth Oracle", "Click: open" |

If the help card names events that failed to register, write the names down. Those are API names that differ in this client.

### Typed shortcuts

Everything has a button. The commands still work, and this is the one place the list checks them.

| You type | Expected |
|---|---|
| `/oracle` | The window opens; typing it again closes it |
| `/oracle home` | The window shows Home |
| `/oracle help` | The help card, as the Help button shows it |
| `/oracle what next` | The same card as the "What to do next" tile |
| `/oracle ask <text>`, `/oracle cancel` | The Ask card; with a question waiting, "question dropped." and the waiting card goes |
| `/oracle transport paste`, `/oracle transport reload` | One chat line each, and the Questions button in the window's Settings follows |
| `/oracle copy`, `/oracle paste`, `/oracle scan` | What the Copy, Paste and Scan prices buttons do |

### The window

| Step | Expected |
|---|---|
| Open the window | The game's own portrait window: the book in the round portrait, title "Azeroth Oracle", a close button. It drags by the top, stays on screen, closes on Escape |
| Look at Home | "Welcome, <name>. Level <n> <class>.", Getting started with three numbered steps and a Got it button, Quick answers as tiles with icons, Try asking with five questions |
| Click Got it, click Reload, click Home | Getting started is gone and stays gone |
| Hover a tile, then click "My character" | The tile lights up and has a tooltip; the window switches to the answer, shows "Working ..." briefly, then the snapshot card |
| One "Level <profession>" tile per crafting profession you have (none for Herbalism, Skinning or Fishing) | Clicking it gives the plan card for that profession; on a client that is not English the tile shows the client's name and the card still plans the right profession |
| Click each Try asking line | Four give answers; the one marked "(asks the helper)" gives the Ask card |
| The question box | Grey "Ask anything: ..." while empty; Enter asks. After two questions, Up and Down in the box bring them back. If the arrows only move the cursor, note it |
| Hover Home, Market, Character, Settings, Help, Ask, Scan prices, Copy, Paste and Reload, and in Settings the Questions button | A tooltip of one to three lines on each. None names a command. Scan prices is greyed out until the auction house is open, and its tooltip still shows |
| The grey line at the bottom | "Game data: build ...  ·  Prices scanned: never  ·  Questions go by reload" |
| Ask three questions, then use the arrows at the top right | One card at a time, "1 of 3" with newest first. Home and back by clicking the "1 of 3" label |

### The panel's sections and feel

Everything in this table is proven in Blizzard's source and drawn only in the test stub so far (contract 14, rows 72 to 77). Note anything that does not draw, does not sound, overlaps or throws a Lua error.

| Step | Expected |
|---|---|
| Sections: click Market, Character, Settings, Help, Home in turn | Five buttons in the bar beside the book, none overlapping the arrows at the right. The one you are on stays lit. Help shows the Help card |
| Sections: Market | A tile for every crafting profession you have, then Price of an item, My auctions, Worth selling, Craft to sell. Without TradeSkillMaster's prices the last three are greyed out and their tooltip says what they need |
| Sections: Character | Gear upgrades, What to do next, Check my guide (greyed out without a RestedXP guide), Spells to train, My character, Find an item, quest or NPC, What the addon knows. The last one gives the same card as Refresh |
| Sections: click "Price of an item" | "how much is " stands in the question box with the cursor behind it. Nothing was asked |
| Progress bar: open the auction house and scan | A bar at the bottom right fills as the scan counts, with a percentage on it that matches "Scanning n/N". It goes when the scan ends |
| Progress bar: ask "blacksmithing 1 to 300" | While it works, a gold block moves along the bar and no number shows. It goes when the card is there. Close the window while it runs and open it again: it still moves, and the game did not stutter |
| Progress bar: Refresh with other characters saved before version 0.2 | "Other characters n/N" with a percentage, if there were old saves to read. Usually nothing |
| Waiting line: ask the helper something and let the interface reload | Under the three steps of the waiting card: "Waiting for the helper: N s", counting up each second, with Cancel under it. Click Home: no count. Come back to the card: it counts on from the real time |
| Bars on cards: click Refresh | In the Parts table each row with an age has a small bar at its end: short for a fresh part, full for one older than 7 days. Rows with "-" have none |
| Bars on cards: My auctions with TradeSkillMaster's prices | In "How it sells" each row has a small bar as long as its sale rate |
| Bars on cards: Check my guide | Under "Summary" a bar and a percentage: the steps behind you of all steps |
| Press and sound: hover and click a tile, an example question, a tick box | It lights up under the mouse, darkens while the button is down, and clicks with the game's checkbox sound |
| Fade: ask two questions | Each new card fades in quickly, in about a fifth of a second, and then stands still. Turning pages with the arrows does not fade. No Lua error, also when you close the window during the fade |
| Working: ask "blacksmithing 1 to 300" and click Help while it works | The Help card shows, the bar keeps moving, and the plan's card comes when it is ready. Click "What the addon knows" while it works: the Home line reads "Busy with a question: try again when the answer is there." |
| Suggestions: type "wha" into the question box | Up to six questions that start with "wha" appear above the box. Click one: it stands in the box, nothing was asked. Type "my a" and press Tab: "my auctions" stands in the box. Escape hides the list |
| Suggestions: after any answer, type "how much is copper ba" | Item names complete: "how much is Copper Bar" |
| Suggestions: type "my auctoins" | "Did you mean: my auctions" |
| Did you mean on cards: ask "my auctoins" with Enter, then "where can I find coper bar" | The Ask card has a section "Did you mean" with "my auctions"; the lookup card that found nothing has one with "Copper Bar". Each name is also a button on the card |
| Did you mean buttons: click "Copper Bar" on the lookup card | "where can I find Copper Bar" stands in the question box with the cursor behind it. Nothing was asked until you press Enter |
| Item rows: ask "how much is copper bar, bronze bar" | Each row starts with the item's icon, once. Hover the row anywhere: the game's own item tooltip. Prices show coin icons. Move between the name and the rest of the row and note if the tooltip flickers |
| Item rows: a profession plan | The shopping list rows have icons and tooltips the same way |
| Tick boxes: a profession plan | A box before every step row under "Steps". Tick two, the rows go faint. Click Reload and ask the same plan again: the two are still ticked. Untick one: it comes back to full strength |
| Tick boxes: What to do next, Check my guide | A box before each quest row and each "Turn in" line |
| Tick boxes after a new plan: tick the first step of a profession plan, then get a plan for the same range that starts with another recipe | The new first step is not ticked. Ask the first plan again: its tick is still there |
| Settings: open Settings | "Questions" with the Questions button, "What the addon reads" with eight boxes, all ticked, "This window" with Sound, Less motion and Minimap button |
| Settings: untick Bank, click Home, click Refresh | The bank row reads "-" and "switched off". Open the bank: nothing is stored. While you rest, the grey Home line does not name the bank. Tick it again, open the bank, Refresh: the row has an age again |
| Settings, every character: with two characters that have opened a mailbox, untick Mailbox on the second, click Refresh, wait a minute out of combat, log out and log in the first | The first character's Refresh card reads "switched off in Settings" on the mail row, and the My character tile in Character says the same. Tick Mailbox again and open a mailbox: it is read again. Note any stutter while the minute runs |
| Settings: untick Auctions, click My auctions | "Your auctions are switched off": it names Settings, not the Auctions tab |
| Settings: untick Sound | Tiles and tick boxes are silent |
| Settings: tick Less motion, ask "blacksmithing 1 to 300" | The block in the bar stands still, and the card appears without a fade |
| Settings: untick Minimap button | The book at the minimap goes at once. The addons button by the minimap still lists Azeroth Oracle. Tick it: the book is back |
| Helper light: hover the small square beside the section buttons | "The helper", then three lines: when the helper last wrote an answer the game has read ("never" before the first), the price file, and that the game cannot see whether the helper runs. Grey before the first answer, gold after one was loaded |
| Minimap mark: start a scan at the auction house, close the window, and enter combat before it ends (hard to do; skip if it does not come up) | Every answer opens the window by itself, so the mark is rare: it shows only for a card that arrives without opening the window, which today is the summary of a scan that combat stopped. Then a small gold mark sits on the book, and opening the window clears it |
| First steps: on Home with the three steps showing, click Got it; then Help, "Show the first steps" | The steps go, and come back on Home after the second click. They read: type a question or click a quick answer; click Refresh; start the helper |

### The Refresh button

The button sits on Home under the welcome line. It only reads: after every row no window opened by itself, no reputation header moved, and no Lua error showed. The measured costs in the contract come from the test Lua, not from the game (contract 14, row 45b), so note any hitch you can feel.

| Step | Expected |
|---|---|
| Hover Refresh | A tooltip "Refresh": "Reads your character now and saves it when something changed.", "Then shows what the addon knows and how old each part is.", "Bank, mailbox, guild bank and auctions are read while you have them open." It names no command |
| Loot or spend a few coins, then click Refresh for the first time since login | The card "What the addon knows". This first click also loads the game data, so it is the slowest one of the session. Its Refresh section reads "Read now: every part that needs no open window." and "Saved: something changed since the last save." Its Parts table has a row per part with an age and what to open for a part that is missing or older than 7 days. Note a hitch at the click if there is one |
| Click Refresh again at once | The same card, now with "Not saved: nothing changed since the last save." The arrows at the top right still count one such card: the new one took the place of the old one |
| Ask three questions, then click Refresh five times, going back to Home each time | The pager reads "1 of 4": three answers and one "What the addon knows", which is page 1 |
| Compare the Parts table with the one on the "My character" card | The same rows, ages and warnings |
| Click Refresh in combat | No card and no chat line. Home shows a grey line next to the button: "In combat: nothing was read. Click Refresh again after the fight." After the fight the line is gone the next time Home is shown, and a click works |
| Ask something that takes a moment (a profession plan), click Home while "Working ..." shows, and click Refresh | No "What the addon knows" card. The grey line reads "Busy with a question: try again when the answer is there." The answer arrives as usual. Back on Home the line is gone and a click works |
| On the first login after updating the addon, with other characters on the account: click Refresh in the first ten seconds | The card adds "Other characters: N older saves are still to be read, one at a time. Click Refresh again in a moment." Each click, and each half second from ten seconds after login, reads one. Note a hitch during that first minute. The line is gone once all were read |
| Enter combat during that first minute | Nothing is read during the fight. It goes on after it |

### The line while you rest

Next to the Refresh button, Home shows one grey line while your character rests in a city or an inn. Whether this client sends the resting event is unverified (contract 14, row 45c): if the line only changes when you leave Home and come back, note it, and look at "Events that failed to register" on the help card.

| Step | Expected |
|---|---|
| In an inn or a city, on a character that never opened its bank or a mailbox with this addon on | "Not read lately: bank (never), mailbox (never)". No chat line, no sound, no popup |
| With the addon's window open on Home, open the bank | The bank is gone from the line within a second, without a click and without leaving Home |
| Open a mailbox and close it, Home still open | The line is gone |
| With Home open, walk out of the inn or city until the rest icon on your portrait goes, then back in | The line goes and comes back without a click |
| A character whose bank was last read more than 7 days ago | "Not read lately: bank (N days)". The oldest part comes first, a part never read last. Days are whole days, rounded down. The guild bank is named only once you have looked at it with this addon on |
| A character in a guild whose guild bank tabs were last read more than 7 days ago | The line names "guild bank (N days)". If it never does, note it: what this client answers when asked about the guild is unverified (contract 14, row 45g) |
| A character that left its guild, with guild bank tabs stored | The line does not name the guild bank. The "My character" card still shows it with its age |
| A character with three parts on the line, one of them "(changed as you closed it)": bank and guild bank read more than 7 days ago, then take all mail and close the mailbox at once | The whole line can be read in the panel, to its closing bracket. If it is cut off, note where (contract 14, row 45i) |
| Outside a city or an inn | No line, whatever the ages |

## 2. Offline answers

Open your profession window once first, so the addon can read your recipes.

| Type in the question box, then Enter | Expected |
|---|---|
| `is my fishing pole worth selling`, as the first question after a login | Advice about the fishing pole, not a Fishing plan. It answers without a pause you can feel; note one if there is |
| Item link: with the cursor in the question box, shift-click an item in your bags | If a link appears, put "how much is " before it and press Enter: the price of that item, as for its typed name. Note whether a link appears at all; the addon does not ask the game for one |
| `bs 95-150` (use your own profession and range) | A plan card: steps, shopping list, cost range, the skill-up rule by name, a flag on every step whose recipe source is a guess |
| `upgrades` | Better items per slot that your character can get, with their source |
| `what next` | Quests for your level and zone. No quests of another class |
| `what spells can I train` | Spells for your class and level with costs. Spells you already know are not listed |
| `how do I make copper chain belt` | The recipe with reagents and skill colours |
| `which prequest do I need for deadmines` | The dungeon's quests and chains, with where the quest givers stand |
| `where is <an NPC near you>` | Zone and coordinates, and a "Show on map: <name>" button |
| Without OpenMap: click "Show on map" | The world map opens on the NPC's zone with the game's own map pin on the spot, and the pin is the tracked one. A map pin you had set before is replaced, and the arrow that pointed at your tracked quest now points at the pin. No Lua error, no "action blocked" message |
| With OpenMap, its stitched map on: click "Show on map" | The map opens, the pin shows on OpenMap's map and the view moves to it. The addon tries the move once more a frame after the map opens; if the view still only moves on a second click, note that |
| With OpenMap, Blizzard's own map showing: click "Show on map" | As without OpenMap |
| With TomTom: the same card | A "Waypoint: <name>" button next to "Show on map". Each works when clicked |
| `what next`, then "Show on map" for the top quest giver | The same, on the giver's zone |
| "Show on map" for an NPC inside a city or on another continent | The map opens there. If no pin appears, the game does not take a waypoint on that map: note the zone |
| Enter combat, click "Show on map" | "not in combat." and the map does not open |
| Help (top bar) with and without OpenMap | The Status section says "OpenMap: found." or "OpenMap: not found." |
| Enter combat, then click the "Gear upgrades" tile | "not in combat." in chat and nothing else |

Gear with Pawn and GearQuest Forever. Both are optional; run the rows for the addons you have. Turn an addon off at character select to get the other rows. The Help card says which ones the Oracle found: "Auctionator: ... TomTom: ... Pawn: ... GearQuest: ... RestedXP: ...", each `found` or `not found`.

| Setup, then click "Gear upgrades" on Home | Expected |
|---|---|
| Neither addon | The card as before: a Delta column, the line "Delta is the gain in weighted stat points ...", the warning that stat weights are approximate. No Listed by column |
| Pawn only | Subtitle ends ", scored by Pawn". A Gain column with whole percentages such as `+15%`, highest first (rows that read `large` come before them), and the line "Gain is Pawn's upgrade percentage for <your scale> over what you wear." Compare two rows with Pawn's own tooltip on those items: same percentage, and nothing on the card that Pawn calls no upgrade. Note any row that disagrees |
| Pawn only, first ask after login | Some rows may show `~+12.3` with the line "Rows with ~ are this addon's estimate: Pawn gave no verdict for those items." Ask again a little later: rows for items Pawn had not loaded yet now carry a percentage or are gone. Rows that keep `~` on every ask: note the slot |
| Pawn only, with every scale hidden in Pawn's scale list | The Help card says "Pawn: found, no scale shown". The gear card is the one without Pawn: a Delta column, no "scored by Pawn". Show a scale again and the percentages are back |
| Pawn only, with an empty slot (take a ring or the cloak off) | Items for that slot lead the list with `large` under Gain and the line "large: Pawn gives no number, as for a slot with nothing in it." Pawn's own tooltip gives no percentage for such an item either. Put the item back on |
| Pawn only, a much better item than the one you wear | A percentage above 100, such as `+150%`, the same as Pawn's tooltip. Trinkets keep `~` and their own line: Pawn does not score them |
| Pawn only, with two or more scales shown in Pawn | Subtitle ends ", scored by Pawn (2 scales)" and the line reads "Gain is the largest upgrade percentage Pawn (2 scales) gives over what you wear." No scale is named. With one scale shown, the line names it |
| GearQuest only, before its window was ever opened this session | Either its picks are there, or the line "GearQuest gave no picks; open its window once so it loads your class." Note which. Open its window, close it, ask again: the picks are there |
| GearQuest only | A Listed by column with `Oracle`, `GearQuest` or `both`, and the line "GearQuest's top picks per slot are included." A `GearQuest` row has GearQuest's own words under Where (its word for the source, then the quest, NPC or profession, then the zone). Compare one slot with GearQuest's window. Not every one of its first three picks is on the card: the overall list holds at most 2 rows a slot, a pick that is no upgrade is left out, so is a pick the Oracle knows your character cannot use (a required level above yours, another class's item, a weapon or armour kind your class cannot use, a shirt, tabard or relic), and "GearQuest also lists" holds at most 5. If none of its picks is on the card, the card does not mention GearQuest |
| Any of the Pawn or GearQuest setups, after an auction scan | A row shows an auction price only when its item is also in the list the Oracle makes without Pawn and GearQuest (the "Neither addon" card). A row that is there only because of Pawn or GearQuest shows none. That is a known gap, not a fault of the scan |
| GearQuest only, a pick the Oracle would not list itself: lighter armour than your class usually wears (leather on a warrior), or a quest reward a level or two above you | The pick is on the card with a Delta like any other row, `GearQuest` under Listed by. A level the Oracle only estimates reads `~26` under Lvl. With Pawn on as well, Pawn's verdict decides whether it stays |
| GearQuest only, a one-hand weapon it lists for your off hand | The weapon is an offhand row and its gain is against what you hold in the off hand. If the Oracle also suggests it for the main hand, it is on the card twice, once per hand; with Pawn on, both rows can show the same percentage, because Pawn gives one number for the item. A weapon GearQuest lists for the off hand alone is not moved to the main hand, also when it would gain more there |
| GearQuest only, on a hunter who cannot dual wield yet | Unverified: GearQuest lists one-hand weapons for a hunter's off hand without asking whether the character can dual wield, and the Oracle shows what it lists. Note whether offhand weapon rows appear that the character cannot use |
| Both | Percentages rank every row Pawn has judged, GearQuest's picks included. A pick that Pawn calls no upgrade is not on the card |
| Both, ask in the question box: `upgrades legs` (any slot) | At most three rows, all for that slot |
| After any of these, look at GearQuest's and Pawn's own windows | Unchanged: no window of theirs opened by itself, no setting moved, no Lua error naming Pawn or GearQuest |
| A long list (ask without a slot at a low level) | The game does not hitch for longer than a blink while the card is made. If it does, note for how long |

Guide check with RestedXP Guides. RestedXP is optional; the Help card says whether the Oracle found it ("RestedXP: found" or "not found"). The check only reads: after every row, RestedXP's own window, step and settings are as you left them, and no Lua error names RestedXP or RXP.

| Setup, then ask in the question box: `check my guide` (or click the tile once it is there) | Expected |
|---|---|
| No RestedXP (turn it off at character select) | A short card "No RestedXP guide to check" that says RestedXP Guides is not installed, no guide is active, or the snapshot is older than the guide. No Ask button. Home has no "Check my guide" tile, and the Help card says "RestedXP: not found" |
| RestedXP on, no guide picked (its window shows the welcome text) | The same short card. RestedXP is loaded, so the Help card says "RestedXP: found". There is no guide to check, so Home has no "Check my guide" tile |
| Then pick a guide in RestedXP and open Home again | The "Check my guide" tile is there, after "What to do next" |
| A free guide, followed from its first step on your own character | A "Guide check" card with the guide's title under it. Summary: "Step <n> of <total>", the same step RestedXP shows as current. Compare three rows with RestedXP's window: step numbers and quests match. A button to ask the helper for a plan. The card's warnings say that your bank is not read (or, once you have opened your bank with this addon on, that it is counted as you last opened it) and that the guide skips some steps by rules the check does not read. Note any quest listed under "Hand-ins you cannot make yet" that you can in fact hand in, and whether RestedXP itself skips that step |
| A paid guide, if you own one | The same card. Note whether the title, the step count and the current step match RestedXP's window, and whether anything differs from the free guide |
| Joining a guide part-way: on a character above a guide's starting level, load a later guide (or jump ahead in one) | "Hand-ins you cannot make yet" lists quests the guide hands in that you never picked up, each with where to pick it up and what to do first. "Pick-ups that are blocked" lists quests whose prequest you have not done. "In your log, not in the guide" lists your own open quests. Check two rows of each against the game: the quest giver stands where the card says, and the prequest is really not done |
| The same, after you pick up and finish one listed quest | Ask again: that row is gone |
| A guide with a bank step, if yours has one, before you have opened your bank with this addon on | "Items the guide counts on" lists the item with what your bags hold, and says your bank is not read |
| The same after you opened your bank once | The table has an "In bank" column. An item your bags and bank hold enough of is no longer listed. The section and the first warning say the bank is counted as you last opened it, and how long ago. Take the item out of the bank without asking again in between: the card still counts it in the bank until you open the bank again |
| A step that has you collect items for a quest you already handed in, or hold complete in your log | The card does not list those items, as RestedXP ticks that line off itself. If it lists them, note the step and the quest |
| A quest you finished on another character of the account, in a step RestedXP itself skips for that reason | The card does not list it. If it does, note the quest and the step |
| Click the ask button on the card (helper running) | The question "Plan how I catch up with my RestedXP guide" goes to the helper and an answer comes back. In the helper's outbound log (`outbound.jsonl`) the requests hold the check's result and no list of steps |
| Ask in the question box: `how much rested xp do I have` | The guide check does not run: you get the Ask card, as for any question the game cannot place. `rested xp guide` and `rxp` do run the check. `show me my rested xp` gives the snapshot card, which has the rest bonus on it |
| A sticky step RestedXP has ticked off (a line that stays while you do other steps) | The check passes over it. Note any finished sticky step whose quests still show up on the card |
| Home with an active RestedXP guide and four crafting professions | Eight tiles: three profession tiles, then Gear upgrades, What to do next, Check my guide, Spells to train, My character |

How a card looks:

| Step | Expected |
|---|---|
| Any plan card | A kind icon left of the gold title, the subtitle in grey, a thin divider; headings in gold over a faint line; tables with a dark header band and faintly striped rows; number and money columns right-aligned; money with coin icons in place of g, s and c |
| Item and spell names on a card | Icon and the name in its quality colour (spells light blue). Hovering shows the game's own tooltip; shift-click with the chat box open puts the link into chat |
| A long card, scrolled to the bottom: hover and shift-click a name in a line there | Links work as far down as the card goes, not only near its top |
| An answer of several cards (a pasted or loaded one) | It opens on its first card; Next walks the rest in order |
| Hover a table row whose text ends cut off | The row lights up and a tooltip shows every cell |
| A card with warnings | One orange-tinted box with the alert icon, no "Warning:" before each line |
| The card footer | One small grey line: the sources, then "made <age> ago" |

Check one plan against the game: pick a step, open the profession window, and compare the reagents and the orange/yellow/grey skill numbers.

## 3. Captures

| Step | Expected |
|---|---|
| Open the profession window, then click Help | "Captures: profession" shows a time or count rather than nil |
| Visit your class trainer and a profession trainer | "trainer" updates the same way |
| Open a vendor | "merchant" updates. If it says partial, the vendor price API differs in this client: note it |

Bank, mailbox and guild bank. The addon only reads these while you have the window open. A read is kept in memory, and the snapshot is saved once when you close the window. After every row: nothing moved, no mail was opened or taken, no tab switched by itself, no Lua error. The second "Captures:" line of the Help card shows what happened.

| Step | Expected |
|---|---|
| Click Help before opening any of the three | "Captures: bank never; mail never; guild bank never." |
| Open your bank, wait a second, click Help | "bank captured N kinds of item". If it reads "skipped: this client has no bank tab functions", "skipped: the bank slots are not readable", "skipped: the bank shows no tabs" or "skipped: the bank may not be viewed", note the text. If it ends "(cut at 12 tabs of 200 slots)", note how many tabs you have |
| With the bank open, put an item in, wait a second, click Help | N follows. Close the bank and move items between your bags: the bank line stays as it was |
| With the bank open, move twenty items in and out quickly, then close it | No hitch while you move them and none you can feel at the close: the snapshot is saved once, when the bank closes. Note a hitch if there is one |
| Open the bank, put an item in, click Reload without closing it, then click "My character" on Home | The Bank line counts the item: the reload saved it |
| Open a mailbox that holds mail, wait a second, click Help | "mail captured N mails, M kinds of item". Unread mail is still unread. If it reads "skipped: this client has no inbox functions", note it: these functions are unverified on Forever |
| A mailbox that says more mail is waiting on the server | The status ends "(the mailbox shows only part of your mail)" |
| A mail with gold and a mail with items | Click "My character" on Home: the Mail line gives the gold attached and the number of kinds of item. Compare with the mailbox |
| A mail sent to you cash on delivery, if you can get one | The status ends "(1 cash on delivery, not counted)". The mail counts among the mails, its item is not among the kinds of item. If the item is counted, the amount is not where the addon reads it: note it |
| Take the mails of a full mailbox one by one, then close it | No hitch per mail. "My character" afterwards shows the mailbox as you left it |
| Open your guild bank, click through its tabs, click Help | "guild bank captured tab N: K kinds of item" for the tab you looked at last. If it reads "skipped: this client has no guild bank functions", note it: unverified on Forever too |
| Right after clicking a guild bank tab that holds items | If the status reads "0 kinds of item" for it, note it and click the tab again |
| A guild bank tab your rank may not view, if there is one | "skipped: this tab may not be viewed", and the card's tab count does not grow. If the addon had stored that tab while your rank could still view it, the status ends "(what was stored of it is dropped)" and the card counts one tab less. If it reads "captured tab N: 0 kinds of item", the client has no view right to read: note it |
| After a character moved to another guild | The card still counts the old guild's tabs until you look at the same tabs of the new guild. The addon stores no guild name, so it cannot tell the two apart. Note it if this gets in your way |
| Open the guild bank's log, then its money view | No Lua error. Note what the guild bank status reads afterwards |
| In combat with the bank or the mailbox open, after an update | "skipped: in combat". Close the window after the fight without another change: the "My character" card says the part "changed as you closed it" |
| Open a mailbox with several mails, take them all and close the mailbox at once, within a blink of the last one | The "My character" card and the Refresh card read "mail", an age, "changed as you closed it: open a mailbox again", and the Mail line ends "(changed as you closed it: the last change is not counted)". In a city or an inn, Home reads "Not read lately: mailbox (changed as you closed it)". If the card shows the emptied mailbox with no such note, the read came in time: that is fine |
| Open the mailbox again, wait a second, close it | The note is gone from both cards and from Home |
| The same with the bank: put an item in and close the bank at once | The same note for the bank; a guide check says the bank count may be off. It goes when you open the bank again. Opening and closing the bank at once without moving anything leaves no note |
| The same with the guild bank, after you looked at a tab once | The note is on the guild bank row and goes with the next tab you look at. A guild bank you never looked at gets no note |
| A mailbox opened and closed at once, with nothing taken | Note whether the card says "changed as you closed it". It may: the mailbox's first list counts as a change (contract 14, row 45e) |

Your own auctions. The addon only listens here: it reads the list the game loads when you open the Auctions tab, and asks the server for nothing. The functions and the event are unverified on Forever. After every row: nothing was posted, cancelled, bid on or bought, and no Lua error. The status is on the Help card (the Help button in the bar at the top of the window), in the third "Captures:" line.

| Step | Expected |
|---|---|
| Click Help before you visit the auction house | "Captures: auctions never." |
| Open the auction house, stay on the Buy tab, click Help | Still "never": the addon does not ask for your auctions itself |
| With a few auctions up, open the Auctions tab, wait a second, click Help | "auctions captured N auctions", with N as the tab shows. If it still reads "never", the event did not fire. If it reads "skipped: this client has no owned-auction functions", note the text |
| Click "My character" on Home | A section "Auctions" with the line "N auctions of K kinds of item, <gold> in total, read ... ago". The total is the sum of your buyout prices. Note it if it is far off |
| One auction of a stack, say 20 Copper Bar for 10s in all | With TradeSkillMaster, "My auctions" on Home shows 50c under Yours. Without it, check the total above. If the price comes out about 20 times too low, the game already gives the price per single item for stacks: note it |
| An auction with a bid price and no buyout | It counts in N. "My auctions" shows "bid <price>, no buyout" for it |
| Two auctions of one item at two prices | "My auctions" has a row for each price. The cheaper one has the advice; the other reads "Dearer than your own lowest listing" |
| Log in with auctions up, open the auction house, do not open the Auctions tab, click Help | Still "never". If it reads "captured 0 auctions" and "My auctions" says you had none, note it: the game reported an empty list before it had loaded yours |
| An auction with less than half an hour left | Under the tables: "<item> at <price> ends soon: about ... left." Compare with the time the Auctions tab shows. If no such line appears, note what the tab shows |
| Cancel an auction yourself, or let one sell, with the Auctions tab open | N follows after a second |
| More than 200 auctions up, if you have them | The status reads "captured 200 auctions (the first 200 of N)". "My character" adds "(the addon keeps the first 200)" to its Auctions line, and "My auctions" warns "You had more than 200 auctions: the addon keeps the first 200, by item." |
| In combat with the Auctions tab open, after an update | "skipped: in combat" |
| With auctions read as above, close the auction house, go to Home and click Refresh | The card "What the addon knows" has a row "auctions" with the age of that read and "ok". Before your first visit to the Auctions tab the row reads "missing: open the Auctions tab at the auction house" and the card has no warning for it |
| Note `seq` under `chars` for your character after a logout. Next session, open the Auctions tab with the same auctions up, close the auction house and log out | `seq` is one higher: the times left are lower than at the last read, and that counts as a change. With no visit to the auction house in a session, your auctions do not raise `seq` |

The wider character data on the snapshot card ("My character" on Home). The talent and achievement reads are unverified on Forever, so note what differs.

| Look at | Expected |
|---|---|
| Character section, experience | "Experience: X of Y for this level", the same numbers as your experience bar. "Rested experience: N, resting now" in an inn or a city, "not resting" outside, "none" without a rest bonus. Compare N with the bar's tooltip |
| Talents section | One line per tree of your talent window, in the window's order, each with the points you spent there, then "Talents taken: N". If the section is missing although you have spent points, or a number differs, note your class and what the window shows |
| A character with no talent points yet | No Talents section. The Parts table reads "talents", "-", "missing: log in and ask again", and no warning names talents |
| Reputation | "Reputation: N factions". Collapse a header in the reputation window and ask again: N drops, the line adds "(some headers are collapsed, their factions are not read)", and the header is still collapsed |
| Reputation, on a character in a guild | Does your reputation window list your guild as a row? Note yes or no. If yes: N is one less than the rows that are factions, and searching `AzerothOracle.lua` in SavedVariables for your guild's name after a click on Reload finds nothing. If the Parts row reads "missing" for reputation on such a character, note it |
| A character at the level cap | The Character section reads "Experience: none to read at the level cap, resting now" (or "not resting") and has no "Rested experience:" line. The Parts row reads "xp", an age, "at the level cap: no experience to read". No warning names xp. If the card shows experience numbers at the cap, or the row reads "missing", note what your experience bar shows: the client's answer at the cap is unverified (contract 14, row 45f) |
| Achievements | Either "Achievements: N completed, P points", or no such line and the Parts row "missing: this game type may have none". Note which, and whether the numbers match what the game shows |
| After the three captures above | A section "Bank, mail and guild bank" with kinds, totals and "read ... ago" on each line. The Parts table shows the same ages. For a guild bank whose tabs you looked at on different days, the line reads "tabs read between ... and ... ago" and the Parts table shows the older age |
| Log in a second character, log out, come back to the first | A section "Other characters" lists it with level, class, money and professions. On the first login after updating the addon the older saves are read once, one every half second from ten seconds after login: note any hitch in that first minute. Until all were read the heading is "Other characters (not complete)". A character you last logged in more than 180 days ago is not listed |
| With web search off, ask the helper "what is in my bank?" | In `outbound.jsonl`, nothing of your bank, mail, guild bank, reputation or other characters is in a request before the model calls the snapshot tool. The first request's summary line has your rested experience, talent points per tree and the number of other characters |

## 4. Auction house

| Step | Expected |
|---|---|
| Ask for a profession plan, open the auction house, click Scan prices | A progress line, then a finished message. No "too many queries" error from the game |
| Run the same plan again | Prices now come from your scan, with their age on the card. A plan that buys a stackable material at the auction house has a "Price impact" line in its summary |
| Run two scans back to back | Still no throttle error; the second waits for its budget |
| With Auctionator: click the shopping-list button on a plan | A list named "Oracle: ..." appears in Auctionator. Your own lists are untouched |
| Nothing was bought, bid on or posted at any point | |

TradeSkillMaster, with its desktop app running so it has prices. Whether its function table exists on Forever is unverified, so every row here is a first try.

| Step | Expected |
|---|---|
| Click Help | The addon line ends "TSM: found." With TradeSkillMaster turned off it reads "TSM: not found." If it is on and reads "not found", note it |
| Click Help right after login, then again a minute later | "TSM: found, no prices yet." while TradeSkillMaster is still loading its prices, then "TSM: found." Note how long it takes, and note it if it never changes |
| Home | Three tiles before "My character": "My auctions", "Worth selling" and, for a character with a crafting profession, "Craft to sell". Without TradeSkillMaster and without a price file (below) there are none. With an active RestedXP guide "Craft to sell" is not there: Home stays at eight tiles |
| Right after login, click a "Level <profession>" tile | Materials you have not scanned are priced by TradeSkillMaster, and their Age cell reads "TSM's last update" instead of a time. If they have no price now but do after a click on Reload, note it: TradeSkillMaster had not loaded its prices yet |
| The same plan with TradeSkillMaster off, then on | Note how long each takes to appear. A freeze of more than a moment with it on is worth a note |
| Scan the plan's materials, run it again | Scanned materials now show your scan and its age; your own scan wins over TradeSkillMaster |
| Compare three materials with TradeSkillMaster's tooltip | The price is its minimum buyout. When it has none, its recent or market value |
| Click "My auctions" with auctions up | The card "Listing advice": a table Item, Do, Yours, Lowest, Market, Suggested, Why, with the rows that need a change first, and a table with what the region sells for, your average sale, the number of auctions and "After the cut". Lowest and Market match TradeSkillMaster's tooltip |
| The line above the table | "All prices are for one item, not for a stack." |
| An item where you are already the cheapest | Why reads "Yours is the lowest listing: keep it." If TradeSkillMaster shows a lowest listing 1c under your price, Why reads "The lowest listing is 1c under yours: usually your own, rounded. Keep it, and check at the auction house if unsure." Check at the auction house and note whether that listing was yours |
| Scan the item's price, with a real listing 1c under yours | Lowest reads "(scan, <age>)" and Why reads "1c under the lowest listing.": a scanned price is exact |
| An item you listed far under TradeSkillMaster's market value, cheaper than everyone | Why reads "Yours is the lowest and well under the usual price: a new listing could aim at the usual price.", and Suggested shows the market value |
| An item a vendor buys for about what the auction house would leave you (a grey or cheap white item) | Suggested reads "<price> (vendor)" and Why starts "Sell to a vendor". After the cut reads "<price> (vendor, no cut)" with the same price |
| Two auctions of one item at one price, one of them close to its end | Notes reads "<item>: 1 of 2 listings at <price> ends soon: about <time> left." |
| Sell an item and read the mail | Compare what you were paid with "After the cut", which assumes a 5% cut and no deposit. Note the real cut, and whether a deposit was charged and returned |
| The card's buttons | "Scan these prices" only. Nothing on it posts, cancels or changes an auction |
| Ask in the question box: sell price copper bar | The same card for that one item, with "-" under Yours when you have none listed |
| TradeSkillMaster off and no scan or Auctionator price for the item, ask the same | A short card "No TradeSkillMaster prices": "Listing advice needs a price for the item, and I have none for Copper Bar.", how to get TradeSkillMaster, and the helper's Price files setting |
| TradeSkillMaster off, Auctionator on with a price for the item, ask the same | The advice card. Lowest reads "(auctionator, <age>)", Market shows the same price with "(lowest listing)", and the card warns that TradeSkillMaster has no usual price for 1 of these items |
| TradeSkillMaster on, its desktop app closed and no prices loaded, ask the same | The same title, with "TradeSkillMaster has no price for Copper Bar." and a line about its desktop app. It does not tell you to install TradeSkillMaster |
| Click "Craft to sell" before you ever opened a profession window | A short card "Your recipes are not known yet" that says which window to open. It names no command |
| Open each profession window once, then click "Craft to sell" | The card "Craft to sell": up to three tables, "Sells now", "Not now" and "Uncertain", each with the columns Recipe, Makes, Cost, Sells for, Profit, Sells and the most profit first, at most 15 rows together. A line over each table says how many recipes it holds, and notes follow. Note how long it takes to appear, and how many recipes the subtitle counts: with several hundred the addon asks TradeSkillMaster for thousands of values first. A freeze is worth a note |
| Check one row by hand | Cost is the reagents at the prices you would pay (vendor or auction house). Sells for matches what "sell price <item>" suggests in the question box. Profit is Sells for less 5%, times the number made, less Cost |
| A recipe under "Not now" | Ask "sell price <item>" in the question box: that card says to wait, or that the price is falling. On the craft card its Sells for ends in "wait" or "falling" |
| A recipe under "Uncertain" | Its Sells for says where the price is from, "(region)", "(historical)", "(capped)", "(old listing)" or "(old price)", or its Sells cell says "rarely sells" |
| A recipe marked "(vendor)" under "Sells now", if there is one | Sells for is what a vendor pays for the item, and Profit is that times the number made, less Cost, with no 5% off. A note under the tables says why. Check the price at a vendor |
| The price file is more than a day old (the helper has not run) | A warning on the card says how old the file's prices are and to start the helper, as on the other price cards. Recipes whose only listing is from that file are under "Uncertain" with "(old listing)" |
| A recipe whose item you have listed yourself at the lowest price | Sells for is your own price, not one copper under it, and the footer names "Your auctions" |
| A note "Counted at the auction price, not the vendor price I have" | Note the reagent and both prices, and whether a vendor you can reach really sells it at that price |
| A recipe whose reagent you can make yourself more cheaply | Its cost counts the reagent as made, and a note names the reagent |
| A recipe that makes an item that binds to you, if you know one | Note it if it has a row: the addon cannot see binding, and the last note says so |
| The card's buttons | "Scan these prices" only. Nothing on it crafts, buys or posts |
| Ask in the question box: what should I craft to sell with blacksmithing | The same card for that one profession |
| A plan whose materials you have not scanned, with TradeSkillMaster on | A material without a lowest listing in TradeSkillMaster reads "TSM recent" or "TSM market value" under Source, and the card warns how many prices are TSM averages |
| Log out with TradeSkillMaster on, log in, click Help | Note it if the logout takes clearly longer than without it: the addon asks TradeSkillMaster for your listed items and profession materials once more, for at most 150 ms. The Status section of the Help card reads "Prices at the last logout: all N items asked.", or "A of N items asked, then time ran out. The others keep their saved prices, if they have one." Note which, with A and N. If it reads "The game gave no usable clock, so the addon stopped at a fixed count.", note that too: the game's clock did not work at logout |
| Log out and in a few more times, click Help each time | With "A of N" the logouts ask different items: those without a saved price first, then the oldest. In the helper, a plan for one of your professions has fewer unpriced materials after each logout |
| In the helper, ask for listing advice on an item you had no price for at logout | A short card "No saved prices". It says the game saves prices at logout and that asking in the game gives a live answer. It does not say to keep TradeSkillMaster running or to wait |

Price files, without the TSM addon. On the helper's page, under Settings, choose a region and a realm type under **Price files** and click **Save price files**. With the addon folder linked as above, the page then says under "In the game" that the prices are not written,
because the folder lies inside a git checkout. Note that the line is there. Then run the `git update-index` command
from the start of this page if you have not, stop the helper, add `"priceFileInGitTree": true` to its settings file
(`~/.config/azeroth-oracle/config.json`) and start it again: the line is gone.
Wait until the page lists the files with their age, then click Reload in the window. The page's own hint names that button. None of this was ever tried in the real client, so every row is a first try. Turn TradeSkillMaster off for these rows.

| Step | Expected |
|---|---|
| The helper's page after saving | A line per file: your faction's file and the region's, each with its age and number of items. A file that does not exist for your region or realm type reads "TradeSkillMaster answered with an error (HTTP 404)."; note which |
| Click Reload, or log in | No hitch you can feel, and no error. Note it if the login takes clearly longer than before |
| Home | The tiles "My auctions", "Worth selling" and "Craft to sell" are there without TradeSkillMaster |
| Click a "Level <profession>" tile right after login | Materials you have not scanned have a price. Their source in the footer reads "TSM price file (<region>, <realm type>, <faction>)" with an age of hours, and the footer has "Pricing data from TradeSkillMaster (tradeskillmaster.com)". If they have no price now but do on a second click, note it: the file was not ready for the first question |
| Ask in the question box: price of copper bar | Source "tsm", an age in hours instead of "TSM's last update", and the same two footer lines |
| The file named in the footer | It is your region, your realm type and your faction. The game cannot check this; you can |
| Click "My auctions" with auctions up | The card of the rows above, and a table "How it sells": Sells ("sells well (45%)"), the two trends with their prices, and "about N sold a day". Lowest reads "(TSM file, <age>)" |
| An item whose price has dropped, with a listing far under the usual price | Do reads "Repost at" the floor and Why starts "The price is falling" |
| The same when your own listing is at or under that floor already | Do reads "Keep" and Why reads "The price is falling and yours is under the floor already: keep it, and go no lower." Suggested is your own price, not a higher one |
| An item that rarely sells | Market still shows the realm's market value. Notes has "<item> rarely sells: in the region it sold for about <price>." Sells reads "rarely sells" with a percentage under 5 |
| The footer of that card | "Prices: TSM region file (<region>)" with the age of the region file, next to the realm file's line |
| Leave the helper off for more than a day, click Reload, click "My auctions" | A warning: "The prices of TradeSkillMaster's price file are <age> old: start the helper to update them." An item whose Lowest is from the file reads "Repost at" the market value, and Why starts "The lowest listing known is <age> old, too old to go under". Start the helper, wait for the new file, click Reload: the warning is gone |
| Click "Worth selling" | The card "Worth selling": up to 20 rows of what you carry, the most valuable first, with Count, Do, "For all, after the cut", "Vendor pays for all", Sells and Why, then a total. Items in the bank read "N in the bank" with the age of the last bank visit |
| A row of that card that reads "Wait" | It comes after the rows to post. Its figure reads "about <price> if it sells at the usual price", and the total line says how many items marked Wait it leaves out |
| An item on that card that you also have listed, yours being the cheapest | Do reads "Post at" your own price and Why reads "The lowest listing is your own: post at the same price." The footer names "Your auctions" |
| A grey item on that card, several in your bags | Do reads "Vendor". Why names what the vendor pays "for all <count>", the same amount as the two columns |
| A soulbound item with a price, if you carry one | It is on the card although it cannot be listed, and the last note says the addon cannot see that. Note the item |
| A quest item in your bags | It is not on the card |
| The buttons of both cards | "Scan these prices" only |
| Click "Craft to sell" with your profession windows read | The card of the rows above. Sells reads like "sells well (45%), price rising" where the file has the figures, and recipes whose item rarely sells are under "Uncertain". The footer names the file and its age |
| Turn TradeSkillMaster on again, click Reload, click a profession tile | Its prices come first: the Age cell reads "TSM's last update" again for what it knows, and the file fills in the rest |
| Log out, then look at `WTF/Account/<account>/SavedVariables/AzerothOracle.lua` | Nothing of the price file is in it: no entry with `public` in the saved prices |
| On the helper's page set Region to Off, save, click Reload | The three tiles are gone again (without TradeSkillMaster), and `Interface/AddOns/AzerothOracle/PublicPrices.lua` is two lines long |

## 5. Asking the helper

Start the helper (`node companion/src/main.ts`), open <http://127.0.0.1:4747>, paste your OpenRouter key, pick the game folder and leave the model on the default.

Reload transport (click the Questions button in Settings until it says reload; a new install asks by copy and paste):

| Step | Expected |
|---|---|
| Type `which zone should I quest in next and why` in the question box and click Ask | An Ask card with an Ask button. Nothing reloads yet |
| Click the **Level <profession>** tile on Home | The Ask card again, with "Plan how I level <profession>". No plan runs in the game before the helper answers |
| Click **Ask** | The interface reloads once. A "Waiting for the helper" card shows, with the strip "1 Sent", "2 The helper answers", "3 Load the answer" |
| Watch the helper's page | The question appears, then an answer. The spend counter moves by a fraction of a cent |
| Right after Ask, before the page shows the answer, click **Load the answer** (from the second question on, once an answer time is recorded) | No reload. The card says the answer is probably not ready and how long answers took lately. A second click reloads |
| Click **Load the answer** before the page shows the answer, with no answer time recorded yet | One reload, and the waiting card says "The helper had not answered yet when you clicked Load the answer." |
| Click **Load the answer** once the page shows the answer | One more reload, then the answer card. If it used web search, it says so and warns it may be wrong for Forever. The next waiting card says "Answers took about N s lately." |
| Look under the answer card | The game's own cards for what the helper looked up follow it, one by one, with live prices and their buttons (a plan's shopping list, a waypoint). The pager counts them |
| Ask anything, click Ask, then click Cancel on the waiting card | "question dropped." in chat, no reload, and the waiting card goes away. With no other answer the window shows Home |
| Get an answer to one question, ask a second, click Ask, then Cancel | The waiting card goes. The first answer card is gone too: Ask reloaded the interface, and the window keeps its cards in memory only. The window shows the card "This topic so far" with the first question and its answer |

Copy and paste transport:

| Step | Expected |
|---|---|
| Open Settings and hover the button "Questions: reload" | A tooltip "Questions": "Questions go to the helper by reload.", what that means, and "Click to switch to copy and paste." |
| Click it | It reads "Questions: copy and paste", its tooltip follows at once, and the grey status line ends "Questions go by copy and paste". Nothing reloads and nothing is printed |
| Click Copy | A box with text starting `AO1.snap.` that you can copy with Cmd+C |
| Paste it into the helper's page, ask there, copy the answer text | Text starting `AO1.cards.` |
| Click Paste, paste the text, click Decode | The answer card renders |
| Click "Questions: copy and paste" | Back to "Questions: reload" (the new default is copy and paste) |
| Click Reload | The interface reloads once, at the click. In combat it does not and chat says "not in combat." |

Follow-up questions (contract 9.8 and row 84), in copy and paste mode:

| Step | Expected |
|---|---|
| Click New topic, ask `how do I level mining`, paste the helper's answer | The answer renders |
| Ask `and after 75?`, paste the answer | The answer goes on from the first one (it knows the question was about mining) |
| Click Reload | The window shows "This topic so far": both questions as headings, each with its answer's lines, and "Click New topic, beside Ask, to start fresh." |
| Click New topic, then ask `and after 75?` again | Chat says "Azeroth Oracle: new topic. Your next question starts fresh." The answer no longer knows it was about mining |

The clipboard bridge (Windows or macOS; contract 12.10 and row 82):

| Step | Expected |
|---|---|
| On the helper's page, under Ask, tick "Answer the questions I copy in the game" | The line under it reads "On. Copy a question in the game." |
| Copy any other text outside the game, then look at the page and at `outbound.jsonl` | Nothing changes and nothing of that text is in the log |
| In the game, set "Questions: copy and paste", ask the helper something, click Ask | A box with the question selected, the line "Press Ctrl+C, then click Paste answer ..." and a Paste answer button |
| Press Ctrl+C | Within a second the page says "Answering the question you copied...", then "Answered ..." with its cost. Note how many seconds it took |
| Click Paste answer at once, before the page says answered, and press Ctrl+V | The box empties and says "That is your question, not the answer yet. Wait a few seconds, then press Ctrl+V again." |
| Once the page says answered, press Ctrl+V in the same box | The answer card shows at once, without Decode. Note any pause while the game pastes |
| Copy the same question again (click Ask on the card again, Ctrl+C) | The page says answered again at once, and the spend does not move |
| Ask something else, press Ctrl+C, then copy any other text before the page says answered | The page says the clipboard changed and leaves your text on the clipboard. Copy the question again: the answer goes on the clipboard without a second charge |
| Untick the switch on the page | "Off." In Task Manager (Windows) or Activity Monitor (macOS), no `powershell.exe` or `osascript` from the helper is left. Stop the helper with the switch on and check the same |

## 6. After logging out

| Step | Expected |
|---|---|
| Log in, change nothing (no loot, no move to another zone), log out. Note the `seq` and the `fingerprint` under `chars` for your character. Log in and out once more the same way, within a minute. Then a third time, and click Refresh in that session | `seq` and `fingerprint` are the same all three times, with or without the click: the spells the addon knows are kept from the last save that read them. This holds once you have asked something or clicked Refresh after updating the addon; before that `seq` can go up by one twice (contract 14, row 45h). The text under `snapshots` differs, because every logout writes it with its own time. Rested experience grows while you are logged out, so a longer break can change the character by itself and `seq` then grows by one: that is right. If `seq` grows at every logout however short the break, note which lines of the "My character" card differ between the two logins. Note a hitch at logout if there is one (contract 14, row 45b) |
| The same, but loot or spend a coin in between | `seq` is one higher |
| Log out, then ask the helper's page a question without starting the game | The summary line in `outbound.jsonl` gives a "snapshot age" counted from that logout, also when nothing had changed in the session. A bank you opened days ago keeps its own age on the snapshot card |
| Open `WTF/Account/<account>/SavedVariables/AzerothOracle.lua` | Snapshots and prices as `AO1.` strings. No API key. A `pending` entry only while a question is waiting. Under `chars`, the entries `bank`, `mail` and `guildBank` hold item ids, counts, a money sum and times: no sender, no subject, no mail text, no tab name. `auctions` holds item ids, counts, prices, bids and the time left. `about` holds name, realm, class, level, money and professions. No guild name anywhere in the file |
| Open the helper's log, `outbound.jsonl` in the folder the helper printed when it started (`companion/.data/` from a checkout) | Every request it sent. Search it for your account folder name and your BattleTag: neither appears |
| The helper's spend page | The month's total matches your OpenRouter activity page to within the estimate flags |

## What to send back

The step number, what you typed, what you saw, and the text of any Lua error (the popup has a copy button). Errors that name a missing function are the most useful: they show where this client's API differs from the source the addon was checked against.
