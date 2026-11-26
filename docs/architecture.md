# Azeroth Oracle: architecture

Exact shapes: `docs/contracts.md`. Optimiser: `docs/optimiser-model.md`. Facts: `docs/preflight/`.
Owner amendments A1, A3 to A5 (A5 replaces A2) are applied; `docs/contracts.md` section 14 rows 24 to 27 list them.
Two addon folders ship: `AzerothOracle` (code) and `AzerothOracle_Data` (baked data, LoadOnDemand).
A TypeScript companion serves a page on 127.0.0.1 on macOS, Linux or Windows. Anyone can run it with their own
OpenRouter key and model. Every question goes to the companion's model, which does its lookups through the game's
tools; the game runs those lookups again for its own cards (contracts 9.8). Players with only the addon folders get
Refresh and the price scan, no answers. A release archive carries its own Node and LuaJIT (see Packaging).

## The bridge

An addon cannot open a network connection, so the companion is the only part that talks to a model. Every channel
is started by the player.

| Direction | Channel | What travels |
|---|---|---|
| Game to companion | `AzerothOracleDB` SavedVariables, written by the client at reload, logout or exit | one `AO1.snap` per character, one `AO1.prices` per realm and faction, and in reload mode one `pending` question (id, text, time, `AO1.snap`) |
| Game to companion | copy box in game, pasted into the companion page | `AO1.snap`, or `AO1.ask` (question plus snapshot) in copy-and-paste mode |
| Companion to game | `AzerothOracle/Inbox.lua`, rewritten by the companion, read at the next reload | one answer: question id, `AO1.cards`, time |
| Companion to game | copy box in the companion page, pasted with the window's Paste button | `AO1.cards` (result cards) |
| Both ways, opt-in | the system clipboard: the companion's watcher passes on a copied `AO1.ask` (anything else stays in the watcher) and the companion puts the answer there (contract 12.10) | `AO1.ask` in, `AO1.cards` out |

Every string uses one envelope, `AO1.<kind>.<len>.<crc32>.<base64url>`, encoding canonical JSON. The
body alphabet holds no `|`, quote or backslash, so it is safe in a Lua string literal and in a WoW edit
box. The Lua codec is pure Lua; the TypeScript twin is tested against the same fixture files.

Asking from inside the game has two transports, chosen in the addon (default reload). Reload: a question the
built-in tools cannot answer gets an Ask button; the click stores it with a fresh snapshot and reloads. The companion
sees the file change, answers, shows the answer on its page and writes `Inbox.lua`; the game card offers "Load the answer", a second reload. Question ids make stale or duplicate answers harmless, and the question
is removed once its answer is shown. Copy and paste needs no reload. The addon reloads only inside those two click
handlers, never from a timer or event.

The companion watches `WTF/Account/*/SavedVariables/AzerothOracle.lua`, parses the Lua table subset the client
writes, and validates length, CRC and schema before use; a half-written file fails validation and is retried while
the last good snapshot stays in use. `Inbox.lua` is filled from
a fixed template whose only variable parts are pattern-checked ids, numbers and AO1 text, so nothing received
becomes Lua code. Account folder names, BattleTags, paths and the API key never enter a snapshot or an outbound
body. SavedVariables are readable by other addons, which the help card and README say.

## The planner boundary

`AzerothOracle/Core/` is pure Lua 5.1: no WoW global, no `io`, `os`, `require`, `debug`, `package`
or `bit`. Time, data, snapshot and prices arrive in `ctx`. A luacheck profile with only the Lua
standard library enforces this, and the LuaJIT host loads Core files in a sandbox environment that
errors on any other global, so a violation fails twice.

The same files run in two hosts. In game, `Game/` builds `ctx` from live API reads and the data addon, then calls
Core. On the player's computer, `tools/lua/host.lua` loads each `Core\` line of `AzerothOracle.toc` in order with
`loadfile(path)("AzerothOracle", ns)`, loads the data addon, and answers JSON requests on stdin. The TOC is the only
file list. There is no TypeScript planner. In game a long tool yields every 8 ms through `ctx.checkpoint`; the
registry runs each tool in its own coroutine and never under `pcall`, because the game's Lua 5.1 cannot yield across
`pcall` (LuaJIT can, which hides it). All tools are read-only and refuse to run in combat; game code tests every API
value with `issecretvalue` before using it and stores `nil` plus a `hidden` note instead of a secret.

## The registry

`Core/Tools.lua` registers every tool once in `Core/Registry.lua`: name, description, typed params, host (`lua` or
`companion`) and `run(ctx, args)`, which returns a result card. Offline tools cover profession plans, gear, what
next, prices, class spells to train, and lookups of recipes ("how do I make X"), items, quests with their
prerequisite chains, NPC locations and class spells. Three consumers read it: the in-game slash command (through the
offline parser), the companion (which asks the host for `list` and offers exactly that list to the model) and the
busted suite. Cards follow one versioned schema validated by `Cards.validate` in Lua and its twin in TypeScript.

## The companion and the model

OpenRouter by default, through a configurable OpenAI-compatible `baseUrl`; default model
`deepseek/deepseek-v4.1-flash-1017`, any tool-capable model from OpenRouter's public list can be picked. The key is
entered on the first-run page and stored in the user's config directory (mode 600), or taken from
`OPENROUTER_API_KEY`, which wins. The tool loop sends only fields the chosen model takes, tolerates several or no tool
calls and a missing cost, and adds OpenRouter's web-search server tool when that setting is on. Answers use the tools
first; anything from the web or general knowledge carries a fixed "not from game data" warning and its sources. A
local ledger enforces the monthly cap (default EUR 20) with a worst-case bound from the model's listed prices.
Redaction and an outbound log cover every request.

## The data pipeline

`tools/bake` (Python, stdlib only) downloads client tables for product `wowf` from wago.tools CSV routes pinned with
`?version=<build>` (the build named in `AzerothOracle_Data/manifest.json`, or the one given with `--version` after a
game patch), caches them, and joins them as preflight 03 describes. It also reads a pinned ForeverDB
checkout (GPLv3) for quests, NPCs, rewards, drops and vendors, a pinned What's Training checkout (MIT, parsed, never
run) for recipe learn skills, costs and class trainer spells, and bakes the hand-transcribed benchmark route. It
writes chunked Lua files into `AzerothOracle_Data` plus `manifest.json` (build, input checksums, output checksums).
Every data file records its build; the addon compares it with `GetBuildInfo()` and warns on every card when the data
is older than the client. Rerunning the bake after a patch is the update.

Precedence at run time: the live game (captured difficulty, grey and trainer data) beats Blizzard hotfix posts (a
hand-kept `hotfixes.json`, baked as separate overrides so reconciliation compares raw data), which beat the client
tables. Learnability, first that exists: trainer capture, recipe item, benchmark band, What's Training (secondary,
flagged), else flagged unverified. ForeverDB's Wowhead-derived delta is bundled with provenance (A1); a bake flag
builds without it.

## Packaging

`python3 scripts/package.py --os <darwin|linux|win32> --arch <arm64|x64> [--smoke]` writes one archive a player can
use without installing anything: `AddOns/` (the two folders to copy into the game), `Helper/` (a launcher, `runtime/`
with Node and LuaJIT, `app/` with the helper's tracked source), `INSTALL.txt` and the licences. The decision was
between that and a single executable built with Node's single-executable feature. The archive won:

- The packaged helper runs the same files through the same `node companion/src/main.ts` as a checkout, so the test
  suite covers what ships. A single executable needs a bundler and a second code path for reading the Lua and data
  files out of the binary.
- Node comes from nodejs.org unchanged, checked against a pinned sha256 (`scripts/runtime.json`), and keeps the
  Node.js project's signature on macOS and Windows. Injecting a payload into it would break that signature.
- The LuaJIT host starts one process per request, so a `luajit` binary has to sit on disk either way. It is built
  from a pinned commit of the upstream repository, statically linked.
- Nothing new enters the helper: no dependency, no build step for its source.

The cost is size (about 47 MB packed, nearly all of it Node) and a folder instead of one file. The tree is taken
from the commit with `git archive`, never from the working files, because a played-on checkout has answers in
`AzerothOracle/Inbox.lua`. The packaged `config.json` differs in two values: `luajit` points at the bundled binary and
`dataDir` is `@user`, so the log and ledger go to the per-user folder (contracts 12.3) and the Helper folder stays
read-only in use. `--smoke` starts the packaged helper with an empty `PATH` apart from the system folders, loads the
page, runs a lookup and a profession plan through the bundled LuaJIT and fails if a file or folder under `Helper`
was added, removed or rewritten.

Limit: the bundled `luajit` carries no Apple or Microsoft developer signature. A downloaded macOS archive is
quarantined, and macOS stops the binary until the user clears the flag once (`INSTALL.txt` gives the command, and
the launcher prints it if macOS lets the launcher itself run). Windows may show its SmartScreen notice for the launcher. Signing and
notarising need the owner's developer accounts and are not done.

`.github/workflows/ci.yml` runs `scripts/check.sh` on every pull request, after `scripts/fetch_cache.py` has fetched
the pinned sources the checks read. Those checks run on Linux. Beside them, the helper's tests run on Windows with
the LuaJIT the Windows package ships, built on that runner; `scripts/tap_gate.py` fails the job for any test that did
not run, except two named tests of POSIX file modes. It builds and smoke-tests the four archives on a `v*` tag, or on
a pull request labelled `package`, and a tag ends in a draft release for a person to publish.

## Unverified until the in-game checklist runs

- Interface 16001 and the plain TOC; `AddonCompartmentFunc` on Forever; paste length limits.
- `GetRecipeInfo` before the profession window opens; `maxTrivialLevel` as grey; colour mapping.
- `AUCTION_HOUSE_SHOW`, the `SendSearchQuery` result path, any hardware-event rule on searches.
- Trainer tooltip spell ids, the merchant API path, Auctionator per-unit prices, `IsPlayerSpell`.
- `ReloadUI` from a click handler; `Inbox.lua` read again after the companion rewrites it.
- The window and card drawing: `ButtonFrameTemplate` with `SetTitle`/`SetPortraitToAsset`, `InputBoxInstructionsTemplate`,
  `OnArrowPressed` on a single-line box, `OnHyperlinkEnter`/`Click` with `SetItemRef`, `GameTooltip:SetHyperlink`,
  `C_Item.GetItemIconByID`, `C_Spell.GetSpellTexture`, `C_Item.GetItemInfo` and `C_Spell.GetSpellLink` for the link a
  shift-click puts in chat, `ITEM_QUALITY_COLORS`, coin atlases in `|A` markup,
  `FontString:IsTruncated`, and `AddonCompartmentFuncOnEnter`/`OnLeave`.
- "Show on map" (contracts 9.5.1), none of it tried in the game: `C_Map.CanSetUserWaypointOnMap`,
  `C_Map.SetUserWaypoint`, `UiMapPoint.CreateFromCoordinates` (its file loads for game type `mainline`; that this
  covers Forever is inferred), `C_SuperTrack.SetSuperTrackedUserWaypoint`, and `OpenWorldMap` called from an addon's
  click. With OpenMap: `OpenMapAPI.IsStitched`, `WorldFromMap` and `ShowWorld`, read from its API document only, and
  whether its stitched map is already up in the frame the world map opens.
- The skill-up rule (`classic-linear-v1` is a named assumption), rank caps and trainer levels,
  derived gear stats, ForeverDB quest levels and drop rates, What's Training's data provenance.
- Outside the game: the packaged helper on Windows and Linux beyond the CI smoke test, a double-clicked launcher,
  how macOS and Windows treat a freshly downloaded archive, and a Windows Helper folder whose path has characters
  outside the system code page (LuaJIT takes its arguments in that code page).
