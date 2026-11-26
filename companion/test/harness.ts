// Shared test harness for the provider tests: a fake transport (no network), fake Lua tools, and a way to build
// `AgentDeps` over a temp `dataDir`. The test key is obviously fake and is asserted on where it may and may not appear.

import * as path from "node:path";
import { loadConfig } from "../src/config.ts";
import type { Config } from "../src/config.ts";
import { Ledger } from "../src/ledger.ts";
import { parseModelsListing } from "../src/models.ts";
import type { ModelExtras, ModelInfo } from "../src/models.ts";
import type { OutboundRecord } from "../src/outlog.ts";
import { makeRedactor } from "../src/redact.ts";
import type { AgentDeps } from "../src/agent.ts";
import type { ToolDeps } from "../src/tools.ts";
import { TsmData } from "../src/tsmdata.ts";
import { readJson, tmpDir } from "./support.ts";

export const TEST_KEY = "sk-or-v1-FAKE-TEST-KEY-not-a-real-key-0f1e2d3c";
export const MAC_WOW = "/Applications/World of Warcraft/_classic_";
export const MAC_HOME = "/Users/testuser";
export const WIN_WOW = "C:\\Program Files (x86)\\World of Warcraft\\_classic_";
export const ACCOUNTS = ["WOWACC77", "12345678#1"];

export interface Seen {
  url: string;
  method: string;
  headers: Record<string, string>;
  body: string | null;
}

export type Reply = Response | Record<string, unknown> | ((req: Seen) => Response | Record<string, unknown> | Promise<Response | Record<string, unknown>>);

export const reply = (json: unknown, status = 200, headers: Record<string, string> = {}): Response =>
  new Response(JSON.stringify(json), { status, headers: { "content-type": "application/json", ...headers } });

const toResponse = (r: Response | Record<string, unknown>): Response => (r instanceof Response ? r.clone() : reply(r));

export const fixtureJson = (name: string): any => readJson("openrouter", name);

export interface Fake {
  fetch: (url: string, init?: RequestInit) => Promise<Response>;
  seen: Seen[];
  /** Queue of replies for `POST .../chat/completions` (consumed in order; the last one repeats when `repeatLast`). */
  chat: Reply[];
  generation: Reply[];
  models: Reply[];
  /** Replies for `GET .../key` (the key check). */
  key: Reply[];
  /** Replies for requests to TradeSkillMaster's public price files (12.9); with none queued the answer is 404. */
  tsm: Reply[];
  chatCalls(): Seen[];
}

export function fakeTransport(): Fake {
  const f: Fake = {
    seen: [],
    chat: [],
    generation: [],
    models: [],
    key: [],
    tsm: [],
    chatCalls: () => f.seen.filter((s) => s.method === "POST" && s.url.endsWith("/chat/completions")),
    fetch: async (url, init) => {
      const headers: Record<string, string> = {};
      const h = init?.headers as Record<string, string> | undefined;
      if (h) for (const k of Object.keys(h)) headers[k] = h[k];
      const seen: Seen = { url, method: init?.method ?? "GET", headers, body: typeof init?.body === "string" ? init.body : null };
      f.seen.push(seen);
      const pick = async (q: Reply[], what: string): Promise<Response> => {
        const next = q.length > 1 ? q.shift() : q[0];
        if (next === undefined) return reply({ error: { message: `fake transport: nothing queued for ${what}` } }, 500);
        return toResponse(typeof next === "function" ? await next(seen) : next);
      };
      if (seen.method === "POST" && url.endsWith("/chat/completions")) return pick(f.chat, "chat");
      if (url.includes("/generation?")) return pick(f.generation, "generation");
      if (url.endsWith("/models")) return pick(f.models, "models");
      if (url.endsWith("/key")) return pick(f.key, "key");
      if (url.startsWith("https://public-data.tradeskillmaster.com/") && f.tsm.length > 0) return pick(f.tsm, "tsm");
      return reply({ error: { message: "fake transport: unexpected request" } }, 404);
    },
  };
  return f;
}

export const LISTING = parseModelsListing(readJson("openrouter", "models.json"));
export const modelById = (id: string): ModelInfo => LISTING.find((m) => m.id === id)!;
export const DEEPSEEK = modelById("deepseek/deepseek-v4.1-flash-1017");
export const SONNET = modelById("anthropic/claude-sonnet-5.5");

export const TOOL_LIST = [
  { name: "character_snapshot", description: "Snapshot of the character.", host: "lua", parameters: { type: "object", properties: {}, required: [], additionalProperties: false } },
  {
    name: "profession_plan",
    description: "Plan a profession.",
    host: "lua",
    parameters: {
      type: "object",
      properties: {
        profession: { type: "string", description: "Profession name." },
        target: { type: "integer", description: "Target skill.", minimum: 2, maximum: 350 },
      },
      required: ["profession"],
      additionalProperties: false,
    },
  },
  {
    name: "fetch_blizzard_news",
    description: "Fetch a Blizzard news page.",
    host: "companion",
    parameters: { type: "object", properties: { url: { type: "string", description: "URL.", minLength: 1, maxLength: 500 } }, required: ["url"], additionalProperties: false },
  },
];

export interface LuaCalls {
  calls: Array<{ name: string; args: Record<string, unknown>; ctx: unknown }>;
}

export function fakeLua(result?: (name: string) => string): ToolDeps & LuaCalls {
  const t: ToolDeps & LuaCalls = {
    calls: [],
    listTools: async () => TOOL_LIST,
    runTool: async (name, args, ctx) => {
      t.calls.push({ name, args, ctx });
      return {
        card: { v: 1, kind: "profession", title: `Result of ${name}`, at: 1795392000, sections: [{ lines: [result ? result(name) : "ok"] }], actions: [], sources: [{ name: "x" }], warnings: [] },
        data: { n: 1 },
      };
    },
    fetchNews: async (url) => ({ url, fetchedAt: 1795392000, untrusted: true, text: "news text" }),
  };
  return t;
}

export interface Env {
  dir: string;
  dataDir: string;
  cfg: Config;
  fake: Fake;
  lua: ToolDeps & LuaCalls;
  logs: OutboundRecord[];
  ledger: Ledger;
  sleeps: number[];
  key: { value: string | null };
  deps: AgentDeps;
  now: { ms: number };
}

export interface EnvOptions {
  model?: ModelInfo;
  extras?: ModelExtras | null;
  capEur?: number;
  usdToEur?: number;
  webSearch?: boolean;
  maxRounds?: number;
  maxToolCalls?: number;
  toolResultMaxChars?: number;
  baseUrl?: string;
  key?: string | null;
}

export function makeEnv(o: EnvOptions = {}): Env {
  const dir = tmpDir("oracle-prov-");
  const cfg = loadConfig({ ORACLE_CONFIG_DIR: path.join(dir, "cfg") }, { platform: "darwin", env: {}, homedir: MAC_HOME }, { dotenvFile: null });
  cfg.dataDir = path.join(dir, "data");
  cfg.capEur = o.capEur ?? 20;
  cfg.usdToEur = o.usdToEur ?? 1;
  if (o.webSearch !== undefined) cfg.webSearch = o.webSearch;
  if (o.maxRounds !== undefined) cfg.maxRounds = o.maxRounds;
  if (o.maxToolCalls !== undefined) cfg.maxToolCalls = o.maxToolCalls;
  if (o.toolResultMaxChars !== undefined) cfg.toolResultMaxChars = o.toolResultMaxChars;
  if (o.baseUrl) cfg.baseUrl = o.baseUrl;
  const fake = fakeTransport();
  const lua = fakeLua();
  const logs: OutboundRecord[] = [];
  const sleeps: number[] = [];
  const key = { value: o.key === undefined ? TEST_KEY : o.key };
  const now = { ms: Date.UTC(2026, 10, 23, 12, 0, 0) };
  const ledger = new Ledger(path.join(cfg.dataDir, "ledger.jsonl"), () => ({ capEur: cfg.capEur }));
  const redact = makeRedactor({ accounts: ACCOUNTS, home: MAC_HOME, wowDir: MAC_WOW, key: TEST_KEY, platform: "darwin" });
  const deps: AgentDeps = {
    fetch: fake.fetch,
    ledger,
    redact,
    log: (r) => logs.push(r),
    cfg,
    model: o.model ?? DEEPSEEK,
    extras: o.extras ?? null,
    getKey: () => key.value,
    now: () => now.ms,
    sleep: async (ms) => void sleeps.push(ms),
    tools: lua,
  };
  // the price files (12.9), over the same fake transport: off until a test sets cfg.tsmRegion and cfg.tsmRealm
  deps.tsm = new TsmData({ cfg, fetch: fake.fetch, redact, log: (r) => logs.push(r), now: () => now.ms });
  return { dir, dataDir: cfg.dataDir, cfg, fake, lua, logs, ledger, sleeps, key, deps, now };
}

/** The snapshot fixture shape of 5.2, enough for the summary and the tools. */
export const SNAPSHOT = {
  v: 1,
  savedAt: 1795392000,
  character: { name: "Testchar", realm: "Synthetic", class: "WARRIOR", race: "Human", faction: "Alliance", level: 24 },
  client: { at: 1795392000, build: 70959, version: "1.60.1", interface: 16001, locale: "enUS" },
  professions: { at: 1795392000, list: [{ name: "Blacksmithing", skill: 95, max: 150, skillLine: 164 }] },
  zone: { at: 1795392000, name: "Westfall", mapId: 1436 },
};

/** A chat fixture with its `usage` and message edited. */
export function chatFixture(name: string, patch?: (j: any) => void): any {
  const j = fixtureJson(name);
  patch?.(j);
  return j;
}
