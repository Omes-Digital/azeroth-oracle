// User config file (contract 12.3): `<configDir>/config.json`, written only by the companion, atomically,
// mode 0o600 in a 0o700 directory. The API key lives here or in the environment and nowhere else.

import * as fs from "node:fs";
import * as path from "node:path";
import { writeFresh } from "./platform.ts";

export interface UserConfig {
  v: 1;
  apiKey?: string;
  model?: string;
  parserModel?: string;
  webSearch?: boolean;
  capEur?: number;
  usdToEur?: number;
  baseUrl?: string;
  wowDir?: string;
  /** TradeSkillMaster's public price files (12.9): absent means off. */
  tsmRegion?: string;
  tsmRealm?: string;
  /**
   * For a developer whose addon folder is linked into a git checkout: `true` lets the helper write the price file
   * there all the same (12.9). Set by hand in this file only; the page neither shows nor changes it.
   */
  priceFileInGitTree?: boolean;
  /** The clipboard bridge (12.10): absent means off. */
  clipboardBridge?: boolean;
}

export type UserConfigPatch = { [K in keyof Omit<UserConfig, "v">]?: UserConfig[K] | null };

export class SettingsError extends Error {
  field: string;
  constructor(field: string, message: string) {
    super(message);
    this.name = "SettingsError";
    this.field = field;
  }
}

/** The regions and realm types TradeSkillMaster publishes price files for (12.9). Words of an address: fixed here. */
export const TSM_REGIONS: readonly string[] = ["us", "eu", "kr", "tw", "cn"];
export const TSM_REALMS: readonly string[] = ["normal", "pvp", "roleplay", "roleplay-pvp"];

const KEY_PATTERN = /^[\x21-\x7e]{1,512}$/;
const isStr = (v: unknown, max = 2000): v is string => typeof v === "string" && v.length >= 1 && v.length <= max;

const VALIDATORS: Record<string, (v: unknown) => boolean> = {
  apiKey: (v) => typeof v === "string" && KEY_PATTERN.test(v),
  model: (v) => isStr(v, 200),
  parserModel: (v) => isStr(v, 200),
  webSearch: (v) => typeof v === "boolean",
  capEur: (v) => typeof v === "number" && Number.isFinite(v) && v >= 0 && v <= 10000,
  usdToEur: (v) => typeof v === "number" && Number.isFinite(v) && v > 0 && v <= 100,
  baseUrl: (v) => isStr(v, 500),
  wowDir: (v) => isStr(v, 1000),
  tsmRegion: (v) => typeof v === "string" && TSM_REGIONS.includes(v),
  tsmRealm: (v) => typeof v === "string" && TSM_REALMS.includes(v),
  priceFileInGitTree: (v) => typeof v === "boolean",
  clipboardBridge: (v) => typeof v === "boolean",
};

export function configFile(dir: string): string {
  return path.join(dir, "config.json");
}

/** Reads the file; a missing, unreadable or malformed file gives `{v: 1}`, unknown or ill-typed fields are dropped. */
export function loadUserConfig(dir: string): UserConfig {
  const out: Record<string, unknown> = { v: 1 };
  let raw: unknown;
  try {
    raw = JSON.parse(fs.readFileSync(configFile(dir), "utf8"));
  } catch {
    return out as unknown as UserConfig;
  }
  if (raw === null || typeof raw !== "object" || Array.isArray(raw)) return out as unknown as UserConfig;
  for (const k of Object.keys(VALIDATORS)) {
    const v = (raw as Record<string, unknown>)[k];
    if (v !== undefined && VALIDATORS[k](v)) out[k] = v;
  }
  return out as unknown as UserConfig;
}

function chmodQuiet(target: string, mode: number): void {
  if (process.platform === "win32") return; // not enforced there; %APPDATA% permissions apply
  try {
    fs.chmodSync(target, mode);
  } catch {
    // best effort
  }
}

/** Merges `patch` (`null` removes a field, `undefined` is ignored) and writes atomically. Returns the new config. */
export function saveUserConfig(dir: string, patch: UserConfigPatch): UserConfig {
  const next: Record<string, unknown> = { ...loadUserConfig(dir) };
  for (const k of Object.keys(patch)) {
    if (!Object.hasOwn(VALIDATORS, k)) continue;
    const v = (patch as Record<string, unknown>)[k];
    if (v === undefined) continue;
    if (v === null) {
      delete next[k];
      continue;
    }
    if (!VALIDATORS[k](v)) throw new SettingsError(k, `invalid value for ${k}`);
    next[k] = v;
  }
  next.v = 1;
  const existed = fs.existsSync(dir);
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  if (!existed) chmodQuiet(dir, 0o700);
  const file = configFile(dir);
  const text = JSON.stringify(next, null, 2) + "\n";
  const tmp = writeFresh(file, text, { mode: 0o600 });
  chmodQuiet(tmp, 0o600);
  try {
    fs.renameSync(tmp, file);
  } catch (e) {
    try {
      fs.rmSync(tmp, { force: true });
    } catch {
      // ignore
    }
    throw e;
  }
  chmodQuiet(file, 0o600);
  return next as unknown as UserConfig;
}

const clean = (v: unknown): string | null => (typeof v === "string" && v.trim() !== "" ? v.trim() : null);

/** The key in force: the environment (also the repo `.env`) wins over the stored one. */
export function resolveKey(
  env: Record<string, string | undefined>,
  dotenv: Record<string, string | undefined> | null | undefined,
  user: Pick<UserConfig, "apiKey">,
): { key: string | null; source: "env" | "config" | "none" } {
  const e = clean(env.OPENROUTER_API_KEY) ?? clean(dotenv?.OPENROUTER_API_KEY);
  if (e) return { key: e, source: "env" };
  const u = clean(user.apiKey);
  if (u) return { key: u, source: "config" };
  return { key: null, source: "none" };
}

export function isValidKey(key: unknown): key is string {
  return typeof key === "string" && KEY_PATTERN.test(key);
}

export function setKey(dir: string, key: string): UserConfig {
  if (!isValidKey(key)) throw new SettingsError("apiKey", "the key must be 1 to 512 printable characters without spaces");
  return saveUserConfig(dir, { apiKey: key });
}

export function clearKey(dir: string): UserConfig {
  return saveUserConfig(dir, { apiKey: null });
}
