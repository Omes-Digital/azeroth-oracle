// Platform, config directory and game-folder handling (contract 12.1, 12.3, 8). Every function takes the
// platform info explicitly and joins with node:path's win32 or posix flavour, so Windows cases run on any
// machine. File system access goes through `FsLike`, which tests replace.

import * as nodeCrypto from "node:crypto";
import * as nodeFs from "node:fs";
import * as nodeOs from "node:os";
import * as nodePath from "node:path";

export interface PlatformInfo {
  platform: string;
  env: Record<string, string | undefined>;
  homedir: string;
}

export function platformInfo(): PlatformInfo {
  return { platform: process.platform, env: process.env, homedir: nodeOs.homedir() };
}

export function pathFor(p: PlatformInfo): typeof nodePath.posix {
  return p.platform === "win32" ? nodePath.win32 : nodePath.posix;
}

export interface FsLike {
  isDir(path: string): boolean;
  isFile(path: string): boolean;
  readdir(path: string): string[];
}

export const realFs: FsLike = {
  isDir(path) {
    try {
      return nodeFs.statSync(path).isDirectory();
    } catch {
      return false;
    }
  },
  isFile(path) {
    try {
      return nodeFs.statSync(path).isFile();
    } catch {
      return false;
    }
  },
  readdir(path) {
    try {
      return nodeFs.readdirSync(path);
    } catch {
      return [];
    }
  },
};

/** `ORACLE_CONFIG_DIR`; Windows `%APPDATA%\azeroth-oracle`; else `$XDG_CONFIG_HOME` or `~/.config`, plus `azeroth-oracle`. */
export function configDir(p: PlatformInfo): string {
  const P = pathFor(p);
  const override = p.env.ORACLE_CONFIG_DIR;
  if (override) return override;
  if (p.platform === "win32") {
    const base = p.env.APPDATA || P.join(p.homedir, "AppData", "Roaming");
    return P.join(base, "azeroth-oracle");
  }
  const xdg = p.env.XDG_CONFIG_HOME;
  const base = xdg && P.isAbsolute(xdg) ? xdg : P.join(p.homedir, ".config");
  return P.join(base, "azeroth-oracle");
}

/**
 * The per-user folder a packaged build keeps its log, ledger and caches in (12.3): Windows `%LOCALAPPDATA%`, macOS
 * `~/Library/Application Support`, elsewhere `$XDG_STATE_HOME` or `~/.local/state`, plus `azeroth-oracle`.
 */
export function userDataDir(p: PlatformInfo): string {
  const P = pathFor(p);
  if (p.platform === "win32") {
    const base = p.env.LOCALAPPDATA || P.join(p.homedir, "AppData", "Local");
    return P.join(base, "azeroth-oracle");
  }
  if (p.platform === "darwin") return P.join(p.homedir, "Library", "Application Support", "azeroth-oracle");
  const xdg = p.env.XDG_STATE_HOME;
  const base = xdg && P.isAbsolute(xdg) ? xdg : P.join(p.homedir, ".local", "state");
  return P.join(base, "azeroth-oracle");
}

/**
 * The command that shows the helper's page in the default browser, or null when `url` is not exactly the helper's
 * own `http://127.0.0.1:<port>` address. The address is one argument and no shell is involved.
 */
export function openerCommand(p: PlatformInfo, url: string): { cmd: string; args: string[] } | null {
  if (!/^http:\/\/127\.0\.0\.1:\d{1,5}$/.test(url)) return null;
  if (p.platform === "darwin") return { cmd: "/usr/bin/open", args: [url] };
  if (p.platform === "win32") {
    const root = p.env.SystemRoot || p.env.SYSTEMROOT || "C:\\Windows";
    return { cmd: pathFor(p).join(root, "System32", "rundll32.exe"), args: ["url.dll,FileProtocolHandler", url] };
  }
  return { cmd: "xdg-open", args: [url] };
}

// Forever first: it is the game this helper is for. The others are offered because their layout is the same.
const FLAVOURS = ["_forever_", "_classic_", "_classic_era_", "_anniversary_", "_retail_"];

function baseFolders(p: PlatformInfo): string[] {
  const P = pathFor(p);
  const out: string[] = [];
  if (p.platform === "darwin") {
    out.push("/Applications/World of Warcraft");
    out.push(P.join(p.homedir, "Applications", "World of Warcraft"));
    out.push("/Users/Shared/Battle.net/World of Warcraft");
  } else if (p.platform === "win32") {
    const roots = [p.env["ProgramFiles(x86)"], p.env.ProgramFiles, p.env.ProgramW6432, "C:\\Program Files (x86)", "C:\\Program Files"];
    for (const r of roots) if (r) out.push(P.join(r, "World of Warcraft"));
    for (const drive of ["C:", "D:", "E:"]) {
      out.push(P.join(drive + "\\", "Games", "World of Warcraft"));
      out.push(P.join(drive + "\\", "World of Warcraft"));
    }
  } else {
    const h = p.homedir;
    out.push(P.join(h, "Games", "world-of-warcraft"));
    out.push(P.join(h, "Games", "world-of-warcraft", "drive_c", "Program Files (x86)", "World of Warcraft"));
    out.push(P.join(h, "Games", "battlenet", "drive_c", "Program Files (x86)", "World of Warcraft"));
    out.push(P.join(h, ".wine", "drive_c", "Program Files (x86)", "World of Warcraft"));
  }
  return [...new Set(out)];
}

export interface WowDirCheck {
  ok: boolean;
  accounts: number;
  addonDir: string | null;
  reason?: string;
}

/**
 * True when `dir`, by its real path (links followed), lies inside a git working tree: a `.git` entry, folder or file,
 * in it or in any folder above it. A folder that cannot be resolved counts as not inside one.
 */
export function inGitWorkTree(dir: string): boolean {
  let at: string;
  try {
    at = nodeFs.realpathSync(dir);
  } catch {
    return false;
  }
  for (;;) {
    try {
      nodeFs.lstatSync(nodePath.join(at, ".git"));
      return true;
    } catch {
      // no .git here
    }
    const up = nodePath.dirname(at);
    if (up === at) return false;
    at = up;
  }
}

/** Account folders under `<wowDir>/WTF/Account` (the shared `SavedVariables` folder is not an account). */
export function accountFolders(wowDir: string, p: PlatformInfo = platformInfo(), fs: FsLike = realFs): string[] {
  const P = pathFor(p);
  const root = P.join(wowDir, "WTF", "Account");
  return fs
    .readdir(root)
    .filter((n) => n !== "SavedVariables" && !n.startsWith(".") && fs.isDir(P.join(root, n)))
    .sort();
}

/** Ok when `WTF/Account` exists under the folder; `addonDir` is `Interface/AddOns/AzerothOracle` when present. */
export function checkWowDir(dir: string, p: PlatformInfo = platformInfo(), fs: FsLike = realFs): WowDirCheck {
  const P = pathFor(p);
  if (typeof dir !== "string" || dir.trim() === "") return { ok: false, accounts: 0, addonDir: null, reason: "No folder given." };
  if (!P.isAbsolute(dir)) return { ok: false, accounts: 0, addonDir: null, reason: "The folder must be an absolute path." };
  if (!fs.isDir(dir)) return { ok: false, accounts: 0, addonDir: null, reason: "That folder does not exist." };
  if (!fs.isDir(P.join(dir, "WTF", "Account"))) {
    return {
      ok: false,
      accounts: 0,
      addonDir: null,
      reason: "WTF/Account was not found there. Pick the game version folder, for example the one named _forever_.",
    };
  }
  const addon = P.join(dir, "Interface", "AddOns", "AzerothOracle");
  return {
    ok: true,
    accounts: accountFolders(dir, p, fs).length,
    addonDir: fs.isDir(addon) ? addon : null,
  };
}

/** Existing game version folders found in the usual install places. */
export function wowDirCandidates(p: PlatformInfo = platformInfo(), fs: FsLike = realFs): string[] {
  const P = pathFor(p);
  const found: string[] = [];
  for (const base of baseFolders(p)) {
    for (const dir of [...FLAVOURS.map((f) => P.join(base, f)), base]) {
      if (checkWowDir(dir, p, fs).ok && !found.includes(dir)) found.push(dir);
    }
  }
  return found;
}

/** `<wowDir>/WTF/Account/<account>/SavedVariables/AzerothOracle.lua` for every account that has one. */
export function savedVariablesFiles(wowDir: string, p: PlatformInfo = platformInfo(), fs: FsLike = realFs): string[] {
  const P = pathFor(p);
  const out: string[] = [];
  for (const acct of accountFolders(wowDir, p, fs)) {
    const file = P.join(wowDir, "WTF", "Account", acct, "SavedVariables", "AzerothOracle.lua");
    if (fs.isFile(file)) out.push(file);
  }
  return out;
}

/**
 * The first half of an atomic write: `text` goes into a new file beside `file`, named `<file>.tmp-<16 hex>` with a
 * random suffix, and the name is returned for the caller to rename. A leftover of that name is removed first and the
 * file is opened with `wx`, so the write never follows a link or a file someone put there (12.7).
 */
export function writeFresh(file: string, text: string, opts: { mode?: number } = {}): string {
  const tmp = `${file}.tmp-${nodeCrypto.randomBytes(8).toString("hex")}`;
  nodeFs.rmSync(tmp, { force: true });
  nodeFs.writeFileSync(tmp, text, { encoding: "utf8", flag: "wx", ...(opts.mode !== undefined ? { mode: opts.mode } : {}) });
  return tmp;
}
