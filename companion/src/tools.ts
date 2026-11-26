// Tool bridge (contract 3.3, 12.1, 12.6). The tool list comes from the Lua host (`list`), so the registry there is the
// one source of names and parameters. Model output is data: a call runs only when its name is registered and its
// arguments validate against the registered parameters. Lua tools run through the host; `fetch_blizzard_news` runs
// here and refuses every URL but the two Blizzard news hosts.

import { HostError, listTools as hostListTools, runTool as hostRunTool } from "./lua.ts";
import type { HostOptions, ToolContext } from "./lua.ts";
import { fetchBlizzardNews, NewsError } from "./fetchnews.ts";
import type { NewsOptions, NewsResult } from "./fetchnews.ts";
import { codePointLength, cutCodePoints } from "./json.ts";
import type { OutboundRecord } from "./outlog.ts";
import type { Redactor } from "./redact.ts";

export interface ToolSpec {
  type: "function";
  function: { name: string; description: string; parameters: Record<string, unknown> };
}

/** Everything that reaches outside this process, replaceable in tests. */
export interface ToolDeps {
  listTools?: () => Promise<unknown[]>;
  runTool?: (name: string, args: Record<string, unknown>, ctx: ToolContext) => Promise<{ card: Record<string, unknown>; data?: unknown }>;
  fetchNews?: (url: string) => Promise<NewsResult>;
  host?: HostOptions;
  news?: NewsOptions;
}

export interface ToolRegistry {
  specs: ToolSpec[];
  /** name -> where it runs */
  hosts: Map<string, "lua" | "companion">;
}

export interface ToolSession {
  registry: ToolRegistry;
  snapshot: unknown;
  prices?: unknown;
  /** Epoch seconds. */
  now: number;
  clientBuild?: number;
  deps?: ToolDeps;
  toolResultMaxChars: number;
  redact?: Redactor;
  /** The outbound log, for the news fetch. */
  log?: (rec: OutboundRecord) => void;
  /** Names of the tools that ran (first call order, no repeats). */
  called: string[];
  /** How many of them ran in the Lua host. */
  luaCalls: number;
  /** Every tool call executed, whatever its tool. */
  calls: number;
  /** URLs fetched with `fetch_blizzard_news`. */
  urls: string[];
  /** TradeSkillMaster's credit line, when a tool card carried it (11.1): the answer's cards then carry it too. */
  credit?: { name: string; note?: string };
  /** The Lua tool calls that returned a card, each once, at most `MAX_LOOKUPS` (5.1): the game runs them again. */
  lookups: Array<{ tool: string; args: Record<string, unknown> }>;
}

/** The most lookups an answer names (5.1). */
export const MAX_LOOKUPS = 4;

/** The credit line a card carries when it shows a figure from one of TradeSkillMaster's price files (11.1). */
export const PRICE_CREDIT = "Pricing data from TradeSkillMaster (tradeskillmaster.com)";

function creditOf(card: unknown): { name: string; note?: string } | null {
  const sources = card !== null && typeof card === "object" ? (card as { sources?: unknown }).sources : null;
  if (!Array.isArray(sources)) return null;
  for (const s of sources) {
    if (s !== null && typeof s === "object" && (s as { name?: unknown }).name === PRICE_CREDIT) {
      const note = (s as { note?: unknown }).note;
      return { name: PRICE_CREDIT, ...(typeof note === "string" && note.length >= 1 && note.length <= 200 ? { note } : {}) };
    }
  }
  return null;
}

const NEWS_TOOL: ToolSpec = {
  type: "function",
  function: {
    name: "fetch_blizzard_news",
    description:
      "Fetch a Blizzard news or patch notes page (worldofwarcraft.blizzard.com or news.blizzard.com only) for questions the built-in data cannot answer. The text is not game data and may be out of date.",
    parameters: {
      type: "object",
      properties: { url: { type: "string", description: "An https URL on worldofwarcraft.blizzard.com or news.blizzard.com.", minLength: 1, maxLength: 500 } },
      required: ["url"],
      additionalProperties: false,
    },
  },
};

const isObj = (v: unknown): v is Record<string, unknown> => v !== null && typeof v === "object" && !Array.isArray(v);
const NAME = /^[a-z_]+$/;

/** Loads the registry from the host; the companion's own tool is always present. */
export async function loadRegistry(deps: ToolDeps = {}): Promise<ToolRegistry> {
  const list = await (deps.listTools ? deps.listTools() : hostListTools(deps.host));
  const specs: ToolSpec[] = [];
  const hosts = new Map<string, "lua" | "companion">();
  for (const t of list) {
    if (!isObj(t) || typeof t.name !== "string" || !NAME.test(t.name) || !isObj(t.parameters)) continue;
    if (hosts.has(t.name)) continue;
    const where = t.host === "companion" ? "companion" : t.host === "lua" ? "lua" : null;
    if (!where) continue;
    // the companion hosts exactly one tool; a listed companion tool of another name has no implementation here
    if (where === "companion" && t.name !== NEWS_TOOL.function.name) continue;
    hosts.set(t.name, where);
    specs.push({
      type: "function",
      function: { name: t.name, description: typeof t.description === "string" ? t.description : t.name, parameters: t.parameters },
    });
  }
  if (!hosts.has(NEWS_TOOL.function.name)) {
    hosts.set(NEWS_TOOL.function.name, "companion");
    specs.push(NEWS_TOOL);
  }
  return { specs, hosts };
}

/** The `tools` array of the request (OpenRouter's server-side web search is added by the agent, not here). */
export async function toolSpecs(deps: ToolDeps = {}): Promise<ToolSpec[]> {
  return (await loadRegistry(deps)).specs;
}

export function newSession(registry: ToolRegistry, s: Pick<ToolSession, "snapshot" | "now" | "toolResultMaxChars"> & Partial<ToolSession>): ToolSession {
  return { prices: undefined, deps: {}, called: [], luaCalls: 0, calls: 0, urls: [], lookups: [], ...s, registry };
}

// ---------------------------------------------------------------------------------------------
// Argument validation against the registered JSON Schema subset (type, enum, bounds, required, items)

function codePoints(s: string): number {
  let n = 0;
  for (const _ of s) n++;
  return n;
}

export function validateArgs(schema: Record<string, unknown>, args: unknown): string[] {
  const errors: string[] = [];
  if (!isObj(args)) return ["arguments must be a JSON object"];
  const props = isObj(schema.properties) ? schema.properties : {};
  const required = Array.isArray(schema.required) ? schema.required : [];
  for (const r of required) if (typeof r === "string" && !(r in args)) errors.push(`${r} is required`);
  for (const k of Object.keys(args)) {
    const v = args[k];
    const p = Object.hasOwn(props, k) ? props[k] : undefined;
    if (!isObj(p)) {
      if (schema.additionalProperties === false) errors.push(`${k} is not a parameter of this tool`);
      continue;
    }
    checkValue(p, v, k, errors);
  }
  return errors;
}

function checkValue(p: Record<string, unknown>, v: unknown, path: string, errors: string[]): void {
  const num = (k: string): number | null => (typeof p[k] === "number" ? (p[k] as number) : null);
  switch (p.type) {
    case "string": {
      if (typeof v !== "string") return void errors.push(`${path} must be a string`);
      const n = codePoints(v);
      if (num("minLength") !== null && n < (num("minLength") as number)) errors.push(`${path} is shorter than ${num("minLength")}`);
      if (num("maxLength") !== null && n > (num("maxLength") as number)) errors.push(`${path} is longer than ${num("maxLength")}`);
      break;
    }
    case "integer": {
      if (typeof v !== "number" || !Number.isInteger(v)) return void errors.push(`${path} must be an integer`);
      if (num("minimum") !== null && v < (num("minimum") as number)) errors.push(`${path} is below ${num("minimum")}`);
      if (num("maximum") !== null && v > (num("maximum") as number)) errors.push(`${path} is above ${num("maximum")}`);
      break;
    }
    case "boolean":
      if (typeof v !== "boolean") errors.push(`${path} must be true or false`);
      return;
    case "array": {
      if (!Array.isArray(v)) return void errors.push(`${path} must be an array`);
      if (num("minItems") !== null && v.length < (num("minItems") as number)) errors.push(`${path} has fewer than ${num("minItems")} items`);
      if (num("maxItems") !== null && v.length > (num("maxItems") as number)) errors.push(`${path} has more than ${num("maxItems")} items`);
      if (isObj(p.items)) v.forEach((x, i) => checkValue(p.items as Record<string, unknown>, x, `${path}[${i}]`, errors));
      return;
    }
    default:
      errors.push(`${path} has an unsupported type in the registry`);
      return;
  }
  if (Array.isArray(p.enum) && !p.enum.includes(v)) errors.push(`${path} must be one of ${p.enum.join(", ")}`);
}

// ---------------------------------------------------------------------------------------------
// Execution

export interface ToolCall {
  id?: string;
  type?: string;
  function?: { name?: unknown; arguments?: unknown };
}

const err = (message: string, extra?: Record<string, unknown>): string => JSON.stringify({ error: message, ...(extra ?? {}) });

/**
 * The tool result as the JSON text that goes back as a `tool` message, cut to `toolResultMaxChars` code points with a
 * note (rule 4.8: never splits a surrogate pair).
 */
export function limitResult(text: string, max: number): string {
  const n = codePointLength(text) ?? [...text].length;
  if (n <= max) return text;
  return `${cutCodePoints(text, max)}\n[truncated: ${n - max} more characters were cut]`;
}

/** Runs one tool call and returns the text for its `tool` message. Never throws: a failure is an `{"error":...}` result. */
export async function execute(call: ToolCall, session: ToolSession): Promise<string> {
  const max = session.toolResultMaxChars;
  const name = call?.function?.name;
  const host = typeof name === "string" ? session.registry.hosts.get(name) : undefined;
  if (typeof name !== "string" || !host) {
    const shown = typeof name === "string" ? name.replace(/[^\x20-\x7e]/g, "?").slice(0, 60) : "(no name)";
    return limitResult(err(`unknown tool ${shown}`), max);
  }
  let args: unknown = call.function?.arguments;
  if (typeof args === "string") {
    if (args.trim() === "") args = {};
    else {
      try {
        args = JSON.parse(args);
      } catch {
        return limitResult(err("the arguments are not valid JSON"), max);
      }
    }
  } else if (args === undefined || args === null) {
    args = {};
  }
  const spec = session.registry.specs.find((s) => s.function.name === name) as ToolSpec;
  const problems = validateArgs(spec.function.parameters, args);
  if (problems.length > 0) return limitResult(err("invalid arguments", { details: problems.slice(0, 8) }), max);
  const a = args as Record<string, unknown>;
  const deps = session.deps ?? {};

  try {
    let out: string;
    if (host === "lua") {
      const ctx: ToolContext = {
        snapshot: session.snapshot,
        ...(session.prices !== undefined && session.prices !== null ? { prices: session.prices } : {}),
        now: session.now,
        ...(session.clientBuild !== undefined ? { clientBuild: session.clientBuild } : {}),
      };
      const r = await (deps.runTool ? deps.runTool(name, a, ctx) : hostRunTool(name, a, ctx, deps.host));
      session.luaCalls++;
      session.credit = session.credit ?? creditOf(r.card) ?? undefined;
      const same = JSON.stringify(a);
      if (session.lookups.length < MAX_LOOKUPS && !session.lookups.some((l) => l.tool === name && JSON.stringify(l.args) === same)) {
        session.lookups.push({ tool: name, args: JSON.parse(same) as Record<string, unknown> });
      }
      out = JSON.stringify({ card: r.card, ...(r.data !== undefined ? { data: r.data } : {}) });
    } else {
      const url = a.url as string;
      const r = await (deps.fetchNews ? deps.fetchNews(url) : fetchBlizzardNews(url, { ...(deps.news ?? {}), ...(session.redact ? { redact: session.redact } : {}), ...(session.log ? { log: session.log } : {}) }));
      if (!session.urls.includes(r.url)) session.urls.push(r.url);
      out = JSON.stringify(r);
    }
    session.calls++;
    if (!session.called.includes(name)) session.called.push(name);
    return limitResult(out, max);
  } catch (e) {
    if (e instanceof NewsError) return limitResult(err(e.message), max);
    if (e instanceof HostError) return limitResult(err(`the tool failed (${e.code}): ${e.message}`), max);
    return limitResult(err(`the tool failed: ${(e as Error)?.message ?? "unknown error"}`), max);
  }
}
