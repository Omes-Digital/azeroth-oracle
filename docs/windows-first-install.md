# First install on Windows

This is the first time Azeroth Oracle runs on a Windows machine with the game. The Windows archive is built and started by the project's CI, and that is all the proof there is so far. Expect to find something. Part 3 says what to send back when you do.

Part 1 is for the person at the keyboard. Part 2 is what to check when a step fails. Part 4 is for a Claude Code session helping on that machine.

## 1. Install

You need Windows 10 or 11 (64-bit, Intel or AMD), World of Warcraft: Forever installed, and an [OpenRouter](https://openrouter.ai) account with a little credit. Nothing else has to be installed.

**Get the archive.** `AzerothOracle-<version>-win32-x64.zip`, from the project's Releases page once a release is published. Before that it is the `release-win32-x64` artifact of a CI run:

```powershell
gh run download <run id> -n release-win32-x64
```

**Unpack it** to a short, plain path such as `C:\AzerothOracle`. Avoid a folder that OneDrive syncs and a path with accented or non-Latin letters. Before unpacking, right-click the zip, choose Properties and tick **Unblock** if the box is there; that saves you a warning later.

**The addon.** Close the game. Copy the two folders inside `AddOns` into the game's addon folder:

```
<World of Warcraft>\_forever_\Interface\AddOns\AzerothOracle
<World of Warcraft>\_forever_\Interface\AddOns\AzerothOracle_Data
```

Each folder must hold its `.toc` file directly: `AddOns\AzerothOracle\AzerothOracle.toc`, not `AddOns\AzerothOracle\AzerothOracle\AzerothOracle.toc`.

**The helper.** Open the `Helper` folder and double-click `Start Azeroth Oracle.cmd`. A black window opens with two lines:

```
Azeroth Oracle helper is running. Open http://127.0.0.1:4747 in your browser. Press Ctrl+C to stop.
Its request log and spend ledger are kept in C:\Users\<you>\AppData\Local\azeroth-oracle
```

Your browser opens that address. Keep the window open while you play; closing it stops the helper.

**Set up on the page.** Paste your OpenRouter key, pick a model (the default is fine), pick or type the game folder (the one named `_forever_`, which holds `WTF` and `Interface`), and set a monthly cap.

**In the game.** At character select, the AddOns button should list "Azeroth Oracle" and "Azeroth Oracle Data". Log in. A book icon sits at the minimap; click it to open the window. Type `/console scriptErrors 1` once so an error shows instead of failing quietly. Then follow the in-game checklist from section 1 (`IN-GAME-CHECKLIST.md` in the archive, `docs/in-game-checklist.md` in the repository). Skip its "Before you start the game" part, which is for a developer's checkout on a Mac.

## 2. When a step fails

### Starting the helper

| What you see | Cause and fix |
|---|---|
| "Windows protected your PC" | The download is not signed. Choose **More info**, then **Run anyway**. To clear it for the whole folder: `Get-ChildItem -Recurse C:\AzerothOracle \| Unblock-File` in PowerShell. |
| The window flashes and closes, or says it cannot find `runtime\node.exe` | The launcher was started from inside the zip, or the `Helper` folder was split up. Unpack the whole archive and start the launcher from the unpacked `Helper` folder. |
| `Port 4747 is already in use.` | The helper is already running in another window, or another program has the port. Close the other window, or start it on another port: in a Command Prompt in the `Helper` folder run `set ORACLE_PORT=4748` and then `"Start Azeroth Oracle.cmd"`. |
| `Cannot start: ...` | A setting could not be read. The message names it. If it names an `ORACLE_...` variable, that environment variable is set on this machine to something unusable. |
| The window shows the two lines but no browser opens | Open `http://127.0.0.1:4747` yourself. Use `127.0.0.1`, not the machine's name. |
| Antivirus removes `luajit.exe` or `node.exe` | Restore the file and allow the `Helper` folder. `node.exe` is the official Node.js build; `luajit.exe` is compiled from LuaJIT's public source by the project's CI and is not signed. |
| A firewall prompt for Node.js | Not expected: the helper listens on `127.0.0.1` only. You can refuse it; the helper only needs outgoing access to `openrouter.ai`. |

Two quick tests of the bundled programs, from a Command Prompt in the `Helper` folder:

```
runtime\node.exe --version
```

```
runtime\luajit.exe -v
```

The first prints `v26.7.0`, the second a line starting `LuaJIT 2.1`. If `luajit.exe` complains about a missing DLL, send that message back: the build is meant to need none.

### On the page

| What you see | Cause and fix |
|---|---|
| The game folder is not offered | The page looks in `Program Files`, `Program Files (x86)` and `\Games\World of Warcraft` or `\World of Warcraft` on C:, D: and E:. Anywhere else, type the full path, ending in `\_forever_`. |
| "WTF/Account was not found there." | You picked the `World of Warcraft` folder. Pick `_forever_` inside it. If `_forever_\WTF\Account` does not exist yet, log in to the game once and leave again; the game creates it. |
| "Key saved, but the provider refused it." | Check the key at <https://openrouter.ai/keys>. "It could not be checked right now" means the network call failed, not the key. The helper never shows a stored key back, so paste it again rather than looking for it. |
| A tool answer says "LuaJIT was not found" or "could not run LuaJIT" | `Helper\runtime\luajit.exe` is missing or blocked (see antivirus above), or the folder path has letters outside the system's language. Move the archive to `C:\AzerothOracle` and start again. |
| A question is refused because of the cap | This month's spend, plus the most this question could cost, would pass the cap on the settings page. |
| Model answers fail, lookups work | Lookups run on your machine; model answers need the network. Check that `https://openrouter.ai` opens in the browser, and any proxy or VPN. |

### In the game

| What you see | Cause and fix |
|---|---|
| The addon is not in the AddOns list | Wrong folder or one level too deep (see the `.toc` rule above), or it went into `_classic_` or `_retail_` instead of `_forever_`. |
| A line in chat and on every answer: "your game is on build ..., this addon's data is from build ..." | The game was patched after this release was made. The addon still works. Values the patch changed may be out of date; a newer release brings newer data. If anything else fails at the same time, report that as its own problem: this line does not stop the addon. |
| Listed but "out of date" | Tick "Load out of date AddOns" and tell us; the addon declares interface 16001. |
| A Lua error popup | Copy the whole text and send it back. That is the most useful thing this install can produce. |
| **Ask** reloads, but no answer ever arrives | In order: is the helper window still open; is the game folder on the helper's page the one you are playing from; does the page list your question under **Questions from the game**. If it shows the answer there but **Load the answer** in the game shows nothing, the helper could not write `Interface\AddOns\AzerothOracle\Inbox.lua`. That happens when the game sits in a folder your Windows user may not write to. Until that is fixed, use copy and paste: in the window's Settings, click the **Questions** button until it reads copy and paste. |
| The page lists the question as "not answered" | It waited more than six hours before the helper saw it, so the helper did not spend money on it unasked. Answer it from the page or ask again. |

### Where things are

| What | Where |
|---|---|
| Key and settings | `%APPDATA%\azeroth-oracle\config.json` |
| Request log and spend | `%LOCALAPPDATA%\azeroth-oracle\outbound.jsonl` and `ledger.jsonl` |
| What the game saved | `<World of Warcraft>\_forever_\WTF\Account\<account>\SavedVariables\AzerothOracle.lua` |
| The answer file | `<World of Warcraft>\_forever_\Interface\AddOns\AzerothOracle\Inbox.lua` |

To start over, close the helper and delete the two `azeroth-oracle` folders. To remove everything, also delete the two addon folders and the unpacked archive. Nothing is installed anywhere else, and nothing is written to the registry.

## 3. What to send back

- The Windows version (`winver`) and where the archive was unpacked.
- The two lines from the helper's window, or the error it printed instead.
- The output of the two quick tests above.
- For a game problem: the full Lua error text and the step you were on.
- Which checklist steps passed.

Do not send `config.json` (it holds the key), the key itself, or `outbound.jsonl` (it holds your character's data). The account folder name under `WTF\Account` identifies your Battle.net account, so replace it with `<account>` in any path you paste.

## 4. For a Claude Code session on that machine

You are helping a person install and try this on their own Windows PC. They do the steps in the game; you help with files, the helper and diagnosis.

You may:

- Download and unpack the archive, and copy the two addon folders into `_forever_\Interface\AddOns` when the person asks you to.
- Start the helper and read what it prints. Run the two quick tests.
- Check that `http://127.0.0.1:<port>/` answers 200. Every `/api/...` route answers 403 without the page's token, and that is correct; do not go looking for the token.
- Read `SavedVariables\AzerothOracle.lua`, `Inbox.lua` and `ledger.jsonl` to see where a question stopped. Read `outbound.jsonl` only to confirm it holds no account name, and do not copy its contents out.

Do not:

- Read, print or copy `%APPDATA%\azeroth-oracle\config.json`, or ask the person to paste their key into the chat. They paste it into the helper's page themselves.
- Start, control or automate the game, send it keystrokes, or read its memory or its screen.
- Write anything in the game folder other than those two addon folders. Leave `WTF` alone.
- Turn off SmartScreen, Defender or the firewall, run the helper as administrator, or change permissions on the game folder. If one of those looks like the fix, say so and let the person decide.
- Send the log, the snapshot or any path containing the account folder name to another service.

Working from the repository instead of the archive: the helper needs Node.js 26 or newer and a `luajit.exe`. Windows has no standard LuaJIT package, so point the helper at the one from the archive and start it from the repository folder:

```powershell
$env:ORACLE_LUAJIT = "C:\AzerothOracle\Helper\runtime\luajit.exe"
```

```powershell
node companion/src/main.ts
```

`./scripts/check.sh` needs a Unix shell, LuaRocks, busted and luacheck, and has never been run on Windows. Do not spend the session getting it to work there; the Linux CI job runs it on every pull request.

When something fails, collect what part 3 lists and write it up for the person to send. If the fix is a change to the code, describe it and the evidence rather than patching the unpacked archive in place: the next archive would not have your change.
