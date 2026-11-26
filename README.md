# Azeroth Oracle

An assistant for World of Warcraft: Forever. You ask it questions in the game window and it answers from your own character, your auction house prices and the game's own data.

It has two parts:

- **The addon** (`AzerothOracle` and `AzerothOracle_Data`). It reads your character, holds the game's data and draws the answers: profession plans, gear upgrades, what to do next, spells to train, and lookups of recipes, items, quests and NPCs.
- **The helper** (`companion/`), a small program on your computer. Every question goes to it. It hands the question to a language model through your own OpenRouter account; the model works out what you want and looks things up in the addon's game data and your character. Back in the game, the answer comes with the addon's own cards for those lookups, with live prices and buttons. Addons cannot reach the internet, so this part has to live outside the game.

> **Status:** built against client 1.60.1.71037 and tested outside the game. Version 0.1.0 loaded in the real client; the window redesigned in 0.2.0, and asking every question through the helper, have not been seen in the game yet. Expect rough edges until [the in-game checklist](docs/in-game-checklist.md) has been worked through.

## What it does

Click the book at the minimap to open the window. It has five sections, each a button at the top:

- **Home**: the common questions as tiles, a few example questions, the Refresh button and three first steps.
- **Market**: a tile for each of your crafting professions, the price of an item, your auctions, what is worth selling and what to craft to sell.
- **Character**: gear upgrades, what to do next, your guide, spells to train, your character and what the addon knows about it.
- **Settings**: what the addon reads, how questions reach the helper, sound, motion and the minimap button.
- **Help**: what each button does.

Each tile asks the helper a question in plain words, the same as if you typed it. A tile that cannot answer yet stays where it is, greyed out, and its tooltip says what it needs. Anything else you type into the question box. While you type, the window offers up to six questions and item names that start with what you typed; click one or press Tab to take it. Nothing is asked until you press Enter.


Every one of these goes to the helper, which picks the lookups. A few examples:

| You type or click | You get |
|---|---|
| `bs 95-150`, or a **Level <profession>** tile on Home | The cheapest way to level Blacksmithing from 95 to 150 at your prices, with a shopping list, a cost range and where each recipe comes from |
| `upgrades`, or the **Gear upgrades** tile | Better gear for each slot that you can get at your level, and where it comes from. Ranked by Pawn if you have it |
| `what next`, or the **What to do next** tile | Quests and steps that fit your level and zone |
| `check my guide`, or the **Check my guide** tile | With RestedXP Guides: what your active guide counts on that you do not have, such as quests it hands in that you never picked up, pick-ups blocked by a prequest and items it expects from the bank |
| `what spells can I train`, or the **Spells to train** tile | Class spells available now and coming up, with costs |
| `my auctions`, or the **My auctions** tile on Home | With TradeSkillMaster or its price files: what to do with each of your auctions (keep, repost at a price, wait), next to the lowest listing and TradeSkillMaster's usual price, with the reason. A rule of thumb from its numbers. Nothing is posted or cancelled for you |
| `worth selling`, or the **Worth selling** tile on Home | With TradeSkillMaster or its price files: what in your bags and bank would bring most at the auction house, how well each item sells, and what a vendor would pay instead |
| The **Craft to sell** tile in Market, or `what should I craft to sell` | With TradeSkillMaster or its price files: which of the recipes you know make something that sells for more than it costs to make: first the ones that sell now, then the ones to wait with, then the ones whose price is a guess |
| `show my character`, or the **My character** tile | What the addon knows about your character and how old each part is: experience and rest bonus, talent points, gear, bags, professions, reputation, what your bank, mailbox and guild bank held when you last opened them, how many auctions you have up, and your other characters |
| `how do I make copper chain belt` | The recipe, its reagents and skill colours |
| `which prequest do I need for deadmines` | The dungeon's quests, their chains and where the quest givers stand |
| `where is <npc>` | Zone and coordinates, with a "Show on map" button that pins the spot on the game's map and opens the map there. With OpenMap its map moves to the spot too; with TomTom there is a waypoint button as well |
| anything else | The helper answers from the tools it has, and from the web or general knowledge when they fall short; the card then says so |

Every answer names its sources and the age of the prices it used. Where the addon had to guess (a recipe's training skill, a price from a vendor instead of the auction house), the step carries a flag and the card explains it.

## Keeping what it knows up to date

The addon reads your character when you ask something and saves it when you log out, so the helper always has your character as of your last logout.

Home has a **Refresh** button for when you want it read now. One click reads everything that needs no open window, saves it if something changed, and shows the card "What the addon knows": every part of your character with its age, and what to open for a part that is missing or older than 7 days. In combat, or while a question is being answered, the button reads nothing and says so. The window keeps one such card: a new click replaces it.

Your bank, mailbox and guild bank are read only while you have them open. While you rest in a city or an inn, Home shows one grey line naming the ones not read in the last 7 days, for example "Not read lately: bank (9 days), mailbox (never)". It never prints to chat. If you change something in one of these windows and close it within a blink, that last change is not read; the cards then say the part "changed as you closed it", until you open the window again.

After an update the addon reads what it saved earlier for your other characters, one character every half second, starting ten seconds after login and never in combat.

## What it does not do

- It never buys, bids, posts, cancels, crafts or moves anything. Shopping lists, map pins and waypoints appear only when you click their button.
- It does not run in combat.
- It does not read game memory, the screen or your keystrokes.
- It never opens your bank, your mailbox or the guild bank, never takes mail and never switches a tab. It reads them only while you have them open yourself. The same goes for your auctions: it reads the list once you open the Auctions tab and never asks the auction house for it.
- It does not read who sent you mail, a mail's subject or text, the guild bank's log, your friends list or chat.
- It is not an installer. You copy two folders and start one program yourself.

## Requirements

- World of Warcraft: Forever, client 1.60.1.
- For the helper: nothing, if you use a release archive. It brings its own Node.js and LuaJIT. From a checkout of this repository you need [Node.js](https://nodejs.org) 26 or newer and [LuaJIT](https://luajit.org) on your `PATH` (on a Mac with Homebrew: `brew install node luajit`).
- An [OpenRouter](https://openrouter.ai) account with a few euros of credit, for the model's answers. Without the helper the addon still reads your character and shows what it knows, but it answers no question.
- Auctionator is optional. If it is installed, the addon reads its prices.
- TradeSkillMaster is optional. With it and its desktop app, plans use its prices for anything you have not scanned yourself, and the addon can suggest what to list your auctions for. The addon asks TradeSkillMaster while you play and copies nothing from it. Whether TradeSkillMaster offers this to other addons on Forever has not been tried in the game yet.
- You can also have TradeSkillMaster's prices without its addon: turn on **Price files** in the helper (see [Auction prices](#auction-prices)). It is off until you do.
- Pawn and GearQuest Forever are optional too. With Pawn, the gear list is ranked by Pawn's upgrade percentage instead of the addon's own rough stat weights. With GearQuest Forever, its top picks per slot join the list. The addon asks both while you play and copies nothing from either.
- RestedXP Guides is optional. With it and an active guide, `check my guide` compares the guide from your current step on with your quest log, finished quests and bags. Useful when you start a guide at a higher level than it was written for. The addon reads the guide from your installed copy, changes nothing in it and reads no other guide. Your bank counts once you have opened it with the addon on, and the card says how long ago that was. Until then the bank is not read.
- OpenMap and TomTom are optional. "Show on map" works without either. It uses the game's one map pin, so a pin you had set is replaced and the pin becomes the tracked target. With OpenMap, its map shows the pin and moves to it; with TomTom, answers with a location get a waypoint button. The map button has not been tried in the game yet.

The helper is written for macOS, Linux and Windows. It has been run by hand on macOS only. The Windows and Linux archives are built and started by the project's CI, and nobody has used them with the game yet.

## Install the addon

Copy the folders `AzerothOracle` and `AzerothOracle_Data` into your game's addon folder. In a release archive they are inside `AddOns`; in this repository they are at the top.

```
<World of Warcraft>/_forever_/Interface/AddOns/
```

Restart the game. A book icon appears at the minimap; click it to open the window. The addons button by the minimap lists Azeroth Oracle too.

The buttons at the bottom of the window: **Scan prices**, **Copy**, **Paste** and **Reload**, which reloads the interface. **Help**, at the top, says what each one does. Beside them a bar shows what is running: a scan counts its items and shows the percentage; a lookup the game runs for an answer moves a block along the bar, because nobody counted how long it takes.

**How the window answers.** Tiles and rows light up under the mouse, darken while you press and click with the game's own sound. A new answer fades in. A row about an item shows its icon and, when you hover it, the game's tooltip for that item. The steps of a profession plan, of What to do next and of the guide check have tick boxes; your ticks are kept for that character on your computer and are sent nowhere. The small square beside the section buttons is the helper light: hover it to see when the game last read an answer from the helper. The game cannot see whether the helper runs, and the light does not say so. A mark on the minimap book means an answer arrived while the window was closed.

**Settings.** One tick box for each thing the addon reads on top of the basics: bank, mailbox, guild bank, other characters, reputation, talents, achievements and auctions. Switch one off and the addon stops reading it, removes what it had stored at the next save, and the "What the addon knows" card says "switched off". Sound, Less motion (no fade, no moving bar) and the minimap button have a box each. These settings stay in the game.

## Start the helper

**From a release archive.** Open the `Helper` folder and start the launcher: `Start Azeroth Oracle.command` on macOS, `Start Azeroth Oracle.cmd` on Windows, `./start-azeroth-oracle.sh` on Linux. A terminal window opens and your browser shows the helper's page. `INSTALL.txt` in the archive has the details (on Windows also `WINDOWS-FIRST-INSTALL.md`, with what to check when a step fails), including the one command macOS needs before it will run a downloaded program that no Apple developer account has signed.

**From this repository.**

```bash
node companion/src/main.ts
```

It prints the address and the folder it keeps its log in. Open <http://127.0.0.1:4747> in your browser.

Either way the helper listens on your own machine only.

The first visit opens **Settings** on four steps. The pills at the top of the page show at a glance what is still missing; click one to open its step.

1. **Key.** Create a key at <https://openrouter.ai/keys> and paste it in.
2. **Model.** Pick any model that supports tool calls. The list shows the price per million tokens and marks the recommended default, `deepseek/deepseek-v4.1-flash-1017`, which is cheap and fast.
3. **Game folder.** Pick the detected folder or type the path to your World of Warcraft folder.
4. **Monthly cap.** The helper refuses to send a request that could take this month's spend past the cap. The default is EUR 20.

## Ask from inside the game

There are two ways to get a question to the helper. The **Questions** button in the window's Settings names the one in use; a click switches.

**Copy and paste (the default).** No reloads. With the clipboard bridge on (below), it's Click **Ask**, Ctrl+C, wait a few seconds, click **Paste answer**, Ctrl+V. Without the bridge, paste the question into the helper's page under **Advanced: copy and paste mode**, ask there, then copy the answer back from the same place, click **Paste answer** in the game and paste it there.

**Reload.** The game only writes addon data to disk when the interface reloads, so each direction costs one click:

1. Type your question and click **Ask**. The interface reloads. Your question and a snapshot of your character are now on disk.
2. The helper sees the question, gets the answer and writes it into the addon's `Inbox.lua`.
3. Click **Load the answer**. The interface reloads again and shows the answer.

Both reloads happen only when you click. **Cancel** on the waiting card drops the question.

**Clipboard bridge** (Windows and macOS, off until you turn it on). The same copy and paste, without the page. Tick **Answer the questions I copy in the game** on the helper's page. Click **Ask**, press Ctrl+C, and once the page says the question is answered (a few seconds), click **Paste answer** and press Ctrl+V. The helper runs a small watcher that checks the clipboard twice a second. It passes on only a question copied from the game; anything else you copy is never kept, logged or sent.

You can also ask on the helper's page directly. It uses the last snapshot the game saved.

### Typed shortcuts

Everything above has a button. If you would rather type, these do the same:

| You type | It does |
|---|---|
| `/oracle` | Opens and closes the window |
| `/oracle home`, `/oracle help` | Home, the Help card |
| `/oracle <question>` | Asks, like the question box |
| `/oracle ask <text>` | The same as `/oracle <question>` |
| `/oracle cancel` | Like **Cancel** on the waiting card |
| `/oracle transport reload`, `/oracle transport paste` | Like the **Questions** button |
| `/oracle copy`, `/oracle paste`, `/oracle scan` | Like **Copy**, **Paste** and **Scan prices** |

## Auction prices

Open the auction house and click **Scan prices**. The addon looks up the materials your professions need, at a pace well under the game's query limit, and stores the prices with their time. A plan tells you when its prices are old. For materials sold in stacks the scan also keeps the cheapest 50 price levels, and the plan adds a line saying how much more the whole shopping list costs than the lowest price suggests.

A price comes from your own scan first, then from TradeSkillMaster's lowest listing, then from Auctionator, then from TradeSkillMaster's recent or market value. A vendor's price is used when it is cheaper. A price asked or read more than 7 days ago ranks behind every newer one, and the card warns how many of its prices are that old. A recent or market value is an average and no listing, so the card marks it "TSM recent" or "TSM market value" and warns how many prices are such averages. The TradeSkillMaster addon does not say how old its prices are, so a card shows "TSM's last update" where your scan shows an age.

**Price files.** TradeSkillMaster publishes price files for Forever that anyone may download. With them you get auction prices, sale rates and price trends without installing TradeSkillMaster. On the helper's page, open **Settings**, choose your region and realm type under **Price files** and click **Save price files**. The helper then fetches the file of each faction you played in the last 30 days and the file of the region, and puts a copy in the addon folder. The game reads that copy when the interface loads, so click **Reload** in the addon's window or log in again after the first download. A card that uses these prices names the file ("eu, normal, Horde") and shows how old it is. One choice covers all your characters, so pick the realm type you play on. If you also run the TradeSkillMaster addon, the game asks it first and uses the file for what it does not know. A card built on a file more than 24 hours old says how old it is: start the helper so it fetches a newer one, then click **Reload**.

Pricing data from [TradeSkillMaster](https://tradeskillmaster.com). Azeroth Oracle is not made or endorsed by TradeSkillMaster.

**Listing advice.** Open the Auctions tab at the auction house once, so the addon sees what you have listed. Then click **My auctions** on Home. For each item the card shows what to do, your price, the lowest listing, TradeSkillMaster's usual price and a suggestion: keep your listing when it is the lowest, else go 1c under the lowest, but never under 70% and never over 150% of the usual price. Every price is for one item, also when you sell a stack. An item listed at two prices gets a row for each. When a sale would leave you no more than a vendor pays, the card says to sell to a vendor. With price files it also says how well the item sells and whether its price is rising or falling, and when the price is falling it follows a cheap listing down to the 70% floor where it would otherwise wait. A listing of yours that is at or under that floor already is kept, not raised. A lowest listing more than 24 hours old is not undercut: the card then goes by the usual price and says why. For an item that rarely sells, a note says what it sold for in the region. It is a rule of thumb, and it works best with TradeSkillMaster's prices, from its addon or from the price files: without a usual price the card stays just under the lowest listing it knows. What the sale leaves you is shown as "about", because the auction house cut on Forever is not confirmed. You post and cancel yourself.

**Worth selling.** Click **Worth selling** on Home. The card ranks what you carry, and what your bank held when you last opened it, by what it would bring after the cut, next to what a vendor pays. Both figures are for all you carry of the item. Items the card says to wait with come last. Their figure reads "if it sells at the usual price" and is left out of the total. If you have the item listed and yours is the lowest listing, the card says to post the rest at your price, not under it. Quest items are left out. The addon cannot see whether an item is soulbound, so one may show up that you cannot list.

**Craft to sell.** Open each profession window once, so the addon sees which recipes you know. Then click **Craft to sell** in Market. For each recipe the card shows what one craft costs, what the item sells for, the profit after the cut and how well the item sells. The recipes come in three groups, each with the most profit first. **Sells now**: the item has a price on your realm today, or a vendor pays at least what a sale would leave. The card then counts the vendor's price and marks it "(vendor)". **Not now**: the listing advice would tell you to wait, because cheaper listings are up or the price is falling. The profit there is at the price shown, not at today's listings. **Uncertain**: the price is the region's or an old one, the only listing known is more than a day old, the price is a cap, or the item rarely sells. A reagent costs what you would pay for it at a vendor or the auction house, or what it costs to make with another recipe you know when that is cheaper. A vendor price you have not seen at a vendor yourself counts only while the auction house asks less than twice as much. Above that the card counts the auction price and names the reagent in a note. Reagents already in your bags are counted too, since you could sell them instead. If you have the item listed yourself and yours is the lowest, the card counts your price and does not go under it. Recipes that lose money are counted and left off the card. It compares today's prices and does not know cooldowns, how many of an item the market takes, or whether a crafted item binds to you. It crafts, buys and posts nothing.

## Privacy and your key

- **What leaves your computer:** your question, a snapshot of your character (name, realm, class, level, zone, money, gear, bags, professions, known recipes and spells, quest log) and the results of the addon's tools. It goes to OpenRouter and from there to the provider of the model you picked.
- **What the addon reads on top of that:** experience and rest bonus, talents, reputation and achievement points with every snapshot. The items in your bank, the items and gold in your mailbox and the items in the guild bank tabs you look at, each only while you have that window open. Your own auctions with their prices, once you open the Auctions tab. And name, realm, class, level, money and professions of your other characters, from what the addon saved when you played them. A character you have not played for 180 days is no longer listed; nothing the addon saved is deleted. All of it sits in the addon's SavedVariables file on your computer.
- **How much of that leaves your computer:** every question carries your rested experience, your talent points per tree and the number of other characters you have. The rest stays put unless the model asks the addon about your character. Then it gets the snapshot card: counts and totals for bank, mailbox, guild bank and your auctions without an item list, the number of factions, your achievement points, and your other characters with level, money and professions. If you ask about your RestedXP guide, the check's card also names the bank items the guide needs and you are short of. If you ask what to list your auctions for, the model gets the advice card: the items you have listed and their prices, without stack sizes, bids or time left.
- **Follow-up questions carry the topic.** Your last four questions on a topic go with the next one, each with the text of its answer (at most 1,500 characters), so you can ask "and after 75?". Click **New topic**, next to the question box, to send the next question alone. The game keeps the last six per character and shows them after a reload as "This topic so far".
- **The steps of your RestedXP guide never leave your computer.** The addon copies the steps of your active guide as numbers (quest, item and flight point ids, levels, the guide's title) into the snapshot, and the helper sends that part to no model. The check runs on your computer. Only when you ask the helper about your guide does the model get the check's result card: the guide's title, where you are in it, and at most 60 quests and items the check found something about, by name, or by id when this addon has no name for them. The model can repeat those in its answer and, with web search on, in a search query.
- **Price files** are off until you turn them on. The helper then contacts one more host, `public-data.tradeskillmaster.com`, and no other host of TradeSkillMaster. Each request asks for one file by a fixed address made of your region, realm type and faction, and says which helper version is asking. It carries no key, no cookie and nothing about your character or your computer. A realm file is asked for at most every 3 hours and the region file once a day. The files stay on your computer: in the helper's data folder and as `PublicPrices.lua` in the addon folder. A price from them reaches a model only on a card it asked for, like any other price.
- **If you ask the helper what in your bags is worth selling,** the model gets that card: up to 20 kinds of item from your bags and bank with how many you have. Clicking the tile asks the helper that question, so the same goes.
- **If you ask the helper what to craft to sell,** the model gets that card: the recipes you know that would make a profit, and the prices of what they make and need. It reads nothing of your bags or bank. Clicking the tile asks the helper that question, so the same goes.
- **What never leaves:** your Battle.net account name or number, your BattleTag and any file path. The helper strips them from every request and keeps a local log of everything it sent. A release archive keeps that log in your user folder (`~/Library/Application Support/azeroth-oracle` on macOS, `%LOCALAPPDATA%\azeroth-oracle` on Windows, `~/.local/state/azeroth-oracle` on Linux); a checkout keeps it in `companion/.data/`. The helper prints the folder when it starts.
- **Web search** is on by default, so the model can look things up when the game data has no answer. When it does, search queries based on your question (with private details removed) go to OpenRouter's web-search provider. Such answers carry a warning that they did not come from game data and may be wrong for Forever. You can turn web search off in **Settings**, step 4.
- **Your key** is stored in `~/.config/azeroth-oracle/config.json` (on Windows `%APPDATA%\azeroth-oracle\config.json`), readable only by your user. It is never written into the game folder, the repository or a log, and no page shows it back to you. If you set `OPENROUTER_API_KEY` in your environment or in a `.env` file in the repository, that key is used instead.
- **To remove the key,** open the key step in **Settings** and click **Remove the saved key**, or delete the config file.
- **In reload mode,** your question and snapshot sit in the addon's SavedVariables file until the answer has been shown. Other addons can read that file.

## Where the data comes from

- Recipes, reagents, skill thresholds, items and gear stats come from the game client's own tables for build 1.60.1.71037, fetched through [wago.tools](https://wago.tools).
- Quests, quest chains, NPC positions, vendors and drops come from [ForeverDB](https://github.com/foreverfraddons/forever-db) (GPLv3). ForeverDB merges several open databases, among them [QuestieDB](https://github.com/Questie/QuestieDB)'s WoW Forever records (GPLv3); `AzerothOracle_Data/NOTICE.txt` lists them all.
- Trainer skills and costs for recipes and class spells come from [What's Training](https://github.com/fusionpit/WhatsTraining) (MIT).
- The Blacksmithing 1–200 route the planner is tested against was typed in by hand from a Wowhead levelling guide dated 4 November 2026: 17 steps, each a recipe and a skill range. Plans also use it as a hint for the skill at which a recipe can be learned. Nothing was fetched from Wowhead by a program.
- With Price files on: pricing data from [TradeSkillMaster](https://tradeskillmaster.com), downloaded by your own helper from TradeSkillMaster's public files. None of it is part of this repository or of a release.

The data is a copy made for one build of the game, and the game is patched every few days. When your game is newer than the data, every answer carries a line saying so. The addon keeps working; values the patch changed (an item's stats, a recipe's materials) may be out of date until you install a newer release.

The game does not publish how likely a craft is to give a skill point. Plans use the classic rule (certain while orange, falling in a straight line through yellow and green, zero at grey) and say so on the card.

## Licence

GPLv3, see `LICENSE`. The bundled data carries its own notices in `AzerothOracle_Data/NOTICE.txt` and the licence files next to it: the ForeverDB notices, the pfQuest, AllTheThings and Drop Tables licences, and the What's Training MIT licence.

World of Warcraft is a trademark of Blizzard Entertainment. This project is not affiliated with Blizzard.

## For developers

```bash
./scripts/check.sh
```

runs the six acceptance checks (luacheck, the Lua and TypeScript test suites, data reconciliation, the optimiser against an exhaustive search, the codec in both directions, and one live model round trip when a key is present). You need `busted` and `luacheck` from LuaRocks and Python 3.

- `python3 scripts/fetch_cache.py` fetches the pinned sources some tests read (client tables, ForeverDB, What's Training, the interface source, the model listing) into `.cache/`. Without them those tests are skipped and their check fails.
- `python3 -m tools.bake.bake` rebuilds `AzerothOracle_Data` from the cached client tables.
- After a game patch, see "After a game patch" below.
- `python3 scripts/package.py --smoke` builds the release archive for your machine in `build/release/` and starts the packaged helper with Node and LuaJIT off the `PATH`. `--os` and `--arch` pick another target; LuaJIT is compiled, so each system builds its own. Pushing a `v*` tag builds all four archives in CI and leaves a draft release.
- Link the addon folders into the game folder instead of copying them, so edits show up after a click on **Reload**.
- The helper rewrites `AzerothOracle/Inbox.lua` while you play. Keep that out of your commits with `git update-index --skip-worktree AzerothOracle/Inbox.lua`.
- The helper does not write `AzerothOracle/PublicPrices.lua` into a linked addon folder, because the file would land in your clone, and TradeSkillMaster's prices must never be committed. To test Price files in the game from a clone, first run `git update-index --skip-worktree AzerothOracle/PublicPrices.lua`, then add `"priceFileInGitTree": true` to the helper's settings file (`config.json` in `~/.config/azeroth-oracle`, or `%APPDATA%\azeroth-oracle` on Windows). The setting is off by default and the settings page does not show it.
- `docs/architecture.md` is the one-page overview, `docs/contracts.md` the module contracts and `docs/optimiser-model.md` the profession optimiser's model.

### After a game patch

The tools take the build the data was made for from `AzerothOracle_Data/manifest.json`. To move to a new build:

1. Find the build: <https://wago.tools/api/builds/wowf/latest>.
2. Fetch Blizzard's interface source for it and regenerate the list of client functions. If a function the addon uses is gone, `luacheck` or the API manifest test says which.

```bash
git -C .cache/wow-ui-source fetch https://github.com/Gethe/wow-ui-source forever && git -C .cache/wow-ui-source checkout --detach FETCH_HEAD
```

```bash
python3 tools/luacheck/generate_globals.py .cache/wow-ui-source HEAD
```

3. Rebuild the data for the new build. The tables come from wago.tools, one request a second.

```bash
python3 -m tools.bake.bake --version <new build>
```

   On Windows, let `python scripts/fetch_cache.py` make the source checkouts under `.cache/`. It keeps their line endings as committed. The manifest records a checksum of every source file, so a bake from a checkout with Windows line endings fails the reconcile check everywhere else.

4. Put the new build in the two places this README names it, and raise the version in `AzerothOracle/AzerothOracle.toc`, `companion/package.json` and `docs/contracts.md`. If the game's own version moved (1.60.1 to 1.61.0, say), also change `## Interface:` in `AzerothOracle/AzerothOracle.toc`; the bake writes the data addon's. A test fails for each one left behind.
5. Run `./scripts/check.sh`, then tag a release. The tag has to be `v` plus the version in the files, or the release build stops.
