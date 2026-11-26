import { test } from "node:test";
import assert from "node:assert/strict";
import * as path from "node:path";
import * as fs from "node:fs";
import { accountFolders, checkWowDir, configDir, openerCommand, savedVariablesFiles, userDataDir, wowDirCandidates } from "../src/platform.ts";
import type { FsLike, PlatformInfo } from "../src/platform.ts";
import { copyDir, fixture, rmrf, tmpDir } from "./support.ts";

function fakeFs(flavour: "posix" | "win32", dirs: string[], files: string[] = []): FsLike {
  const P = flavour === "win32" ? path.win32 : path.posix;
  const all = new Set<string>();
  for (const d of dirs) {
    let cur = P.normalize(d);
    while (!all.has(cur)) {
      all.add(cur);
      const parent = P.dirname(cur);
      if (parent === cur) break;
      cur = parent;
    }
  }
  const fileSet = new Set(files.map((f) => P.normalize(f)));
  for (const f of fileSet) {
    let cur = P.dirname(f);
    while (!all.has(cur)) {
      all.add(cur);
      const parent = P.dirname(cur);
      if (parent === cur) break;
      cur = parent;
    }
  }
  return {
    isDir: (p) => all.has(P.normalize(p)),
    isFile: (p) => fileSet.has(P.normalize(p)),
    readdir: (p) => {
      const base = P.normalize(p);
      const names = new Set<string>();
      for (const x of [...all, ...fileSet]) if (x !== base && P.dirname(x) === base) names.add(P.basename(x));
      return [...names];
    },
  };
}

const mac: PlatformInfo = { platform: "darwin", env: {}, homedir: "/Users/tester" };
const lin: PlatformInfo = { platform: "linux", env: {}, homedir: "/home/tester" };
const win: PlatformInfo = { platform: "win32", env: { APPDATA: "C:\\Users\\Tester\\AppData\\Roaming", "ProgramFiles(x86)": "C:\\Program Files (x86)" }, homedir: "C:\\Users\\Tester" };

test("configDir: ORACLE_CONFIG_DIR wins on every platform", () => {
  for (const p of [mac, lin, win]) assert.equal(configDir({ ...p, env: { ...p.env, ORACLE_CONFIG_DIR: "/custom/dir" } }), "/custom/dir");
});

test("configDir: macOS and Linux use XDG_CONFIG_HOME, else ~/.config", () => {
  assert.equal(configDir(mac), "/Users/tester/.config/azeroth-oracle");
  assert.equal(configDir(lin), "/home/tester/.config/azeroth-oracle");
  assert.equal(configDir({ ...lin, env: { XDG_CONFIG_HOME: "/home/tester/xdg" } }), "/home/tester/xdg/azeroth-oracle");
  assert.equal(configDir({ ...lin, env: { XDG_CONFIG_HOME: "relative/xdg" } }), "/home/tester/.config/azeroth-oracle");
});

test("configDir: Windows uses %APPDATA%, else the roaming folder under the profile, with backslashes", () => {
  assert.equal(configDir(win), "C:\\Users\\Tester\\AppData\\Roaming\\azeroth-oracle");
  assert.equal(configDir({ ...win, env: {} }), "C:\\Users\\Tester\\AppData\\Roaming\\azeroth-oracle");
  assert.equal(configDir({ ...win, env: { XDG_CONFIG_HOME: "C:\\x" } }), "C:\\Users\\Tester\\AppData\\Roaming\\azeroth-oracle");
});

test("userDataDir: a per-user folder for the log, ledger and caches on each platform (12.3)", () => {
  assert.equal(userDataDir(mac), "/Users/tester/Library/Application Support/azeroth-oracle");
  assert.equal(userDataDir(lin), "/home/tester/.local/state/azeroth-oracle");
  assert.equal(userDataDir({ ...lin, env: { XDG_STATE_HOME: "/home/tester/st" } }), "/home/tester/st/azeroth-oracle");
  assert.equal(userDataDir({ ...lin, env: { XDG_STATE_HOME: "relative/st" } }), "/home/tester/.local/state/azeroth-oracle");
  // a LOCALAPPDATA that is not the default place, so ignoring the variable fails here
  assert.equal(userDataDir({ ...win, env: { LOCALAPPDATA: "D:\\Profiles\\Tester\\Local" } }), "D:\\Profiles\\Tester\\Local\\azeroth-oracle");
  assert.equal(userDataDir(win), "C:\\Users\\Tester\\AppData\\Local\\azeroth-oracle");
  // XDG variables mean nothing on macOS and Windows
  assert.equal(userDataDir({ ...mac, env: { XDG_STATE_HOME: "/x" } }), "/Users/tester/Library/Application Support/azeroth-oracle");
});

test("openerCommand: the system's own way to show a page, with the address as one argument", () => {
  const url = "http://127.0.0.1:4747";
  assert.deepEqual(openerCommand(mac, url), { cmd: "/usr/bin/open", args: [url] });
  assert.deepEqual(openerCommand(lin, url), { cmd: "xdg-open", args: [url] });
  assert.deepEqual(openerCommand({ ...win, env: { SystemRoot: "D:\\Win" } }, url), { cmd: "D:\\Win\\System32\\rundll32.exe", args: ["url.dll,FileProtocolHandler", url] });
  assert.deepEqual(openerCommand(win, url).cmd, "C:\\Windows\\System32\\rundll32.exe");
});

test("openerCommand refuses anything but the helper's own local address", () => {
  for (const bad of ["https://example.com", "http://127.0.0.1:4747/x y", "http://127.0.0.1:4747 & calc", "file:///etc/passwd", "http://localhost:4747", ""]) {
    assert.equal(openerCommand(mac, bad), null, bad);
    assert.equal(openerCommand(win, bad), null, bad);
  }
});

test("checkWowDir on a macOS layout", () => {
  const dir = "/Applications/World of Warcraft/_classic_";
  const fs1 = fakeFs("posix", [`${dir}/WTF/Account/ACCT1`, `${dir}/WTF/Account/ACCT2`, `${dir}/WTF/Account/SavedVariables`, `${dir}/Interface/AddOns/AzerothOracle`]);
  const r = checkWowDir(dir, mac, fs1);
  assert.equal(r.ok, true);
  assert.equal(r.accounts, 2);
  assert.equal(r.addonDir, `${dir}/Interface/AddOns/AzerothOracle`);
});

test("checkWowDir on a Linux layout without the addon installed", () => {
  const dir = "/home/tester/Games/world-of-warcraft/_classic_";
  const r = checkWowDir(dir, lin, fakeFs("posix", [`${dir}/WTF/Account/ACCT1`]));
  assert.deepEqual({ ok: r.ok, accounts: r.accounts, addonDir: r.addonDir }, { ok: true, accounts: 1, addonDir: null });
});

test("checkWowDir on a Windows layout joins with backslashes", () => {
  const dir = "C:\\Program Files (x86)\\World of Warcraft\\_classic_";
  const f = fakeFs("win32", [`${dir}\\WTF\\Account\\123456#1`, `${dir}\\Interface\\AddOns\\AzerothOracle`]);
  const r = checkWowDir(dir, win, f);
  assert.equal(r.ok, true);
  assert.equal(r.accounts, 1);
  assert.equal(r.addonDir, `${dir}\\Interface\\AddOns\\AzerothOracle`);
});

test("checkWowDir refuses: empty, relative, missing, no WTF/Account, and a POSIX path on Windows", () => {
  const dir = "/g/_classic_";
  const f = fakeFs("posix", [`${dir}/Interface`, "/g/other/WTF"]);
  assert.equal(checkWowDir("", mac, f).ok, false);
  assert.equal(checkWowDir("rel/path", mac, f).ok, false);
  assert.equal(checkWowDir("/nope", mac, f).ok, false);
  const noAccount = checkWowDir(dir, mac, f);
  assert.equal(noAccount.ok, false);
  assert.match(noAccount.reason ?? "", /WTF\/Account/);
  assert.equal(checkWowDir("/g/_classic_", win, fakeFs("win32", [])).ok, false);
});

test("wowDirCandidates lists only existing game folders, per platform", () => {
  const m = "/Applications/World of Warcraft/_classic_";
  assert.deepEqual(wowDirCandidates(mac, fakeFs("posix", [`${m}/WTF/Account/A`, "/Applications/World of Warcraft/_retail_/Interface"])), [m]);
  const l = "/home/tester/.wine/drive_c/Program Files (x86)/World of Warcraft/_classic_era_";
  assert.deepEqual(wowDirCandidates(lin, fakeFs("posix", [`${l}/WTF/Account/A`])), [l]);
  const w = "C:\\Program Files (x86)\\World of Warcraft\\_anniversary_";
  const g = "D:\\Games\\World of Warcraft\\_classic_";
  assert.deepEqual(wowDirCandidates(win, fakeFs("win32", [`${w}\\WTF\\Account\\A`, `${g}\\WTF\\Account\\B`])), [w, g]);
  assert.deepEqual(wowDirCandidates(win, fakeFs("win32", [])), []);
});

test("wowDirCandidates finds the Forever folder, first, and the hint names it", () => {
  const f = "C:\\Program Files (x86)\\World of Warcraft\\_forever_";
  const c = "C:\\Program Files (x86)\\World of Warcraft\\_classic_";
  assert.deepEqual(wowDirCandidates(win, fakeFs("win32", [`${c}\\WTF\\Account\\A`, `${f}\\WTF\\Account\\A`])), [f, c]);
  const m = "/Applications/World of Warcraft/_forever_";
  assert.deepEqual(wowDirCandidates(mac, fakeFs("posix", [`${m}/WTF/Account/A`])), [m]);
  assert.match(checkWowDir("/Applications/World of Warcraft", mac, fakeFs("posix", ["/Applications/World of Warcraft/_forever_"])).reason ?? "", /_forever_/);
});

test("savedVariablesFiles and accountFolders: Windows paths are joined with node:path win32", () => {
  const dir = "C:\\Games\\WoW\\_classic_";
  const base = `${dir}\\WTF\\Account`;
  const f = fakeFs("win32", [`${base}\\AAA111\\SavedVariables`, `${base}\\BBB222`, `${base}\\SavedVariables`], [`${base}\\AAA111\\SavedVariables\\AzerothOracle.lua`]);
  assert.deepEqual(accountFolders(dir, win, f), ["AAA111", "BBB222"]);
  assert.deepEqual(savedVariablesFiles(dir, win, f), [`${base}\\AAA111\\SavedVariables\\AzerothOracle.lua`]);
});

test("real file system: the two-accounts fixture", () => {
  const tmp = tmpDir();
  try {
    copyDir(fixture("savedvars", "two-accounts"), tmp);
    fs.mkdirSync(path.join(tmp, "Interface", "AddOns", "AzerothOracle"), { recursive: true });
    const r = checkWowDir(tmp);
    assert.equal(r.ok, true);
    assert.equal(r.accounts, 2);
    assert.equal(r.addonDir, path.join(tmp, "Interface", "AddOns", "AzerothOracle"));
    const files = savedVariablesFiles(tmp);
    assert.deepEqual(files.map((f) => path.basename(path.dirname(path.dirname(f)))), ["ACCT1", "ACCT2"]);
  } finally {
    rmrf(tmp);
  }
});
