// Config (contract 12.3). Precedence, highest first: environment (also the git-ignored repo `.env`), the user
// config file, the tracked defaults (`companion/config.json`, `companion/models.json`). The API key is not part of
// `Config`; ask `loadKey` at the moment of use so a key pasted on the page takes effect at once.

import * as fs from "node:fs";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import { configDir, platformInfo, userDataDir } from "./platform.ts";
import type { PlatformInfo } from "./platform.ts";
import { loadUserConfig, resolveKey } from "./settings.ts";
import type { UserConfig } from "./settings.ts";
import type { ModelsFile } from "./models.ts";

export interface Config {
  repoRoot: string;
  companionDir: string;
  dotenvFile: string | null;
  configDir: string;
  dataDir: string;
  port: number;
  capEur: number;
  usdToEur: number;
  maxRounds: number;
  maxTokens: number;
  reasoningEffort: string;
  maxToolCalls: number;
  toolResultMaxChars: number;
  requestTimeoutMs: number;
  baseUrl: string;
  webSearch: boolean;
  webSearchMaxResults: number;
  webSearchMaxCalls: number;
  webSearchUsdFallback: number;
  modelsCacheSec: number;
  pendingMaxAgeSec: number;
  wowDir: string | null;
  /** TradeSkillMaster's public price files (12.9): the region and the realm type, each "" until the player chooses. */
  tsmRegion: string;
  tsmRealm: string;
  /** From the settings file only (12.3): the price file may be written into an addon folder inside a git checkout. */
  priceFileInGitTree: boolean;
  /** The clipboard bridge (12.10): from the settings file only, off unless the player turned it on. */
  clipboardBridge: boolean;
  luajit: string;
  model: string;
  parserModel: string;
  models: ModelsFile;
}

export interface LoadOptions {
  /** Directory holding `config.json` and `models.json`; default the folder above this file. */
  companionDir?: string;
  /** The `.env` file; default `<repo>/.env`; `null` reads none. */
  dotenvFile?: string | null;
}

export class ConfigError extends Error {
  variable: string;
  constructor(variable: string, message: string) {
    super(message);
    this.name = "ConfigError";
    this.variable = variable;
  }
}

export const OPENROUTER_BASE_URL = "https://openrouter.ai/api/v1";

function defaultCompanionDir(): string {
  return path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
}

/** `KEY=value` lines; `export` prefix, `#` comments and single or double quotes accepted. Never evaluates anything. */
export function parseDotenv(text: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const rawLine of text.replace(/^﻿/, "").split(/\r?\n/)) {
    const line = rawLine.trim();
    if (line === "" || line.startsWith("#")) continue;
    const m = /^(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$/.exec(line);
    if (!m) continue;
    let v = m[2].trim();
    if (v.length >= 2 && (v[0] === '"' || v[0] === "'") && v.endsWith(v[0])) v = v.slice(1, -1);
    else v = v.replace(/\s+#.*$/, "");
    out[m[1]] = v;
  }
  return out;
}

export function readDotenv(file: string | null): Record<string, string> {
  if (!file) return {};
  try {
    return parseDotenv(fs.readFileSync(file, "utf8"));
  } catch {
    return {};
  }
}

function readJsonFile(file: string): Record<string, unknown> {
  const raw = JSON.parse(fs.readFileSync(file, "utf8"));
  if (raw === null || typeof raw !== "object" || Array.isArray(raw)) throw new Error(`${path.basename(file)} must hold an object`);
  return raw as Record<string, unknown>;
}

function envNumber(env: Record<string, string | undefined>, name: string, ok: (n: number) => boolean, what: string): number | undefined {
  const raw = env[name];
  if (raw === undefined || raw.trim() === "") return undefined;
  const n = Number(raw);
  if (!Number.isFinite(n) || !ok(n)) throw new ConfigError(name, `${name} must be ${what}`);
  return n;
}

function normalizeBaseUrl(name: string, raw: string): string {
  let u: URL;
  try {
    u = new URL(raw);
  } catch {
    throw new ConfigError(name, `${name} must be an http or https URL`);
  }
  if (u.protocol !== "https:" && u.protocol !== "http:") throw new ConfigError(name, `${name} must be an http or https URL`);
  if (u.username || u.password) throw new ConfigError(name, `${name} must not contain credentials`);
  return raw.replace(/\/+$/, "");
}

export function isOpenRouter(baseUrl: string): boolean {
  try {
    return new URL(baseUrl).host === "openrouter.ai";
  } catch {
    return false;
  }
}

export function loadConfig(
  env: Record<string, string | undefined> = process.env,
  p: PlatformInfo = platformInfo(),
  opts: LoadOptions = {},
): Config {
  const companionDir = opts.companionDir ?? defaultCompanionDir();
  const repoRoot = path.resolve(companionDir, "..");
  const dotenvFile = opts.dotenvFile === undefined ? path.join(repoRoot, ".env") : opts.dotenvFile;
  const merged: Record<string, string | undefined> = { ...readDotenv(dotenvFile) };
  // the process environment wins over `.env`; an empty value there does not hide the `.env` one
  for (const k of Object.keys(env)) if (env[k] !== undefined && env[k] !== "") merged[k] = env[k];

  const defaults = readJsonFile(path.join(companionDir, "config.json"));
  const models = readJsonFile(path.join(companionDir, "models.json")) as unknown as ModelsFile;
  const dir = configDir({ ...p, env: merged });
  const user: UserConfig = loadUserConfig(dir);

  const num = (k: string): number => {
    const v = defaults[k];
    if (typeof v !== "number") throw new ConfigError(k, `config.json: ${k} must be a number`);
    return v;
  };
  const str = (k: string): string => {
    const v = defaults[k];
    if (typeof v !== "string") throw new ConfigError(k, `config.json: ${k} must be a string`);
    return v;
  };

  const port = envNumber(merged, "ORACLE_PORT", (n) => Number.isInteger(n) && n >= 0 && n <= 65535, "an integer from 0 to 65535") ?? num("port");
  const capEur =
    envNumber(merged, "ORACLE_CAP_EUR", (n) => n >= 0 && n <= 10000, "a number from 0 to 10000") ?? user.capEur ?? num("capEur");
  const usdToEur = envNumber(merged, "ORACLE_USD_TO_EUR", (n) => n > 0 && n <= 100, "a positive number") ?? user.usdToEur ?? num("usdToEur");
  const baseRaw = merged.ORACLE_BASE_URL?.trim() || user.baseUrl || str("baseUrl");
  const baseUrl = normalizeBaseUrl(merged.ORACLE_BASE_URL?.trim() ? "ORACLE_BASE_URL" : "baseUrl", baseRaw);
  const wowDirRaw = merged.ORACLE_WOW_DIR?.trim() || user.wowDir || (typeof defaults.wowDir === "string" ? defaults.wowDir : null);
  // Where the log, ledger and caches live: ORACLE_DATA_DIR, else the tracked `dataDir`. A packaged build ships
  // `"@user"` there, the per-user folder, so nothing is written beside the program.
  const dataDirEnv = merged.ORACLE_DATA_DIR?.trim();
  if (dataDirEnv && !path.isAbsolute(dataDirEnv)) throw new ConfigError("ORACLE_DATA_DIR", "ORACLE_DATA_DIR must be an absolute path");
  const dataDirRaw = str("dataDir");
  const dataDir =
    dataDirEnv ||
    (dataDirRaw === "@user" ? userDataDir({ ...p, env: merged }) : path.isAbsolute(dataDirRaw) ? dataDirRaw : path.resolve(repoRoot, dataDirRaw));
  // A bare name is found on PATH; a relative path (the packaged build's bundled interpreter) is relative to this folder.
  const luajitRaw = str("luajit");
  const luajit = /[\\/]/.test(luajitRaw) && !path.isAbsolute(luajitRaw) ? path.resolve(companionDir, luajitRaw) : luajitRaw;

  return {
    repoRoot,
    companionDir,
    dotenvFile,
    configDir: dir,
    dataDir,
    port,
    capEur,
    usdToEur,
    maxRounds: num("maxRounds"),
    maxTokens: num("maxTokens"),
    reasoningEffort: str("reasoningEffort"),
    maxToolCalls: num("maxToolCalls"),
    toolResultMaxChars: num("toolResultMaxChars"),
    requestTimeoutMs: num("requestTimeoutMs"),
    baseUrl,
    webSearch: user.webSearch ?? (defaults.webSearch === true),
    webSearchMaxResults: num("webSearchMaxResults"),
    webSearchMaxCalls: num("webSearchMaxCalls"),
    webSearchUsdFallback: num("webSearchUsdFallback"),
    modelsCacheSec: num("modelsCacheSec"),
    pendingMaxAgeSec: num("pendingMaxAgeSec"),
    wowDir: wowDirRaw,
    // only the user config turns the price files on: no tracked default and no environment variable
    tsmRegion: user.tsmRegion ?? "",
    tsmRealm: user.tsmRealm ?? "",
    priceFileInGitTree: user.priceFileInGitTree === true,
    clipboardBridge: user.clipboardBridge === true,
    luajit: merged.ORACLE_LUAJIT?.trim() || luajit,
    model: merged.ORACLE_MODEL?.trim() || user.model || models.defaults.answer,
    parserModel: user.parserModel || models.defaults.parser,
    models,
  };
}

/** The API key in force right now (environment, `.env`, then the user config) and where it came from. */
export function loadKey(
  cfg: Pick<Config, "configDir" | "dotenvFile">,
  env: Record<string, string | undefined> = process.env,
): { key: string | null; source: "env" | "config" | "none" } {
  return resolveKey(env, readDotenv(cfg.dotenvFile), loadUserConfig(cfg.configDir));
}
