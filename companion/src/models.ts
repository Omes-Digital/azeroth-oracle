// Model listing, cache and request options (contract 12.3, 12.4, 12.6): the types, the pure price helpers, the
// listing fetch (public, sent without a key) with its cache under `dataDir`, and `requestOptions`.

import * as fs from "node:fs";
import * as path from "node:path";
import { isOpenRouter } from "./config.ts";
import type { Config } from "./config.ts";
import { ProviderError, simpleRequest } from "./http.ts";
import type { FetchLike } from "./http.ts";
import type { OutboundRecord } from "./outlog.ts";
import type { Redactor } from "./redact.ts";
import { writeFresh } from "./platform.ts";

export interface ModelExtras {
  reasoningEffort?: string | null;
  provider?: Record<string, unknown>;
  cacheControl?: boolean;
  maxTokens?: number;
  /** USD per token, used only when the listing has no prices (for example behind a gateway). */
  pricing?: { prompt?: number; completion?: number; webSearch?: number; request?: number };
}

export interface ModelsFile {
  defaults: { answer: string; parser: string };
  extras: Record<string, ModelExtras>;
}

export interface ModelInfo {
  id: string;
  name: string;
  contextLength: number;
  /** The listing's `pricing` object as published: USD per token as decimal strings, plus `overrides[]`. */
  pricing: Record<string, unknown> | null;
  supportedParameters: string[];
}

export interface PriceBounds {
  /** USD per token. */
  promptMax: number;
  completionMax: number;
  /** USD per request. */
  requestMax: number;
  /** USD per web search call. */
  webSearch: number;
}

/** A price field as a non-negative number, or null when absent or not a valid price (OpenRouter uses "-1"). */
function priceOf(v: unknown): number | null {
  if (v === undefined || v === null || v === "") return null;
  const n = typeof v === "number" ? v : typeof v === "string" ? Number(v) : NaN;
  return Number.isFinite(n) && n >= 0 ? n : null;
}

function maxOf(...vals: Array<number | null>): number | null {
  let best: number | null = null;
  for (const v of vals) if (v !== null && (best === null || v > best)) best = v;
  return best;
}

/**
 * Upper bounds from the listing entry (or `extras.pricing` when the listing has no prices): every base price and
 * every `pricing.overrides[]` entry (time-of-day tiers) counts, so the bound holds at any hour. No prompt and no
 * completion price at all gives null and the caller refuses the call.
 */
export function priceBounds(
  info: Pick<ModelInfo, "pricing"> | null | undefined,
  extras?: ModelExtras | null,
  webSearchUsdFallback = 0.02,
): PriceBounds | null {
  const pricing = info?.pricing ?? null;
  const tiers: Array<Record<string, unknown>> = [];
  if (pricing) {
    tiers.push(pricing);
    const overrides = pricing.overrides;
    if (Array.isArray(overrides)) {
      for (const o of overrides) if (o !== null && typeof o === "object") tiers.push(o as Record<string, unknown>);
    }
  }
  const hasListed = tiers.some((t) => priceOf(t.prompt) !== null || priceOf(t.completion) !== null);
  if (hasListed) {
    const promptMax = maxOf(
      ...tiers.flatMap((t) => [priceOf(t.prompt), priceOf(t.input_cache_write), priceOf(t.input_cache_write_1h)]),
    );
    const completionMax = maxOf(...tiers.flatMap((t) => [priceOf(t.completion), priceOf(t.internal_reasoning)]));
    const requestMax = maxOf(...tiers.map((t) => priceOf(t.request))) ?? 0;
    // a listed 0 is not trusted (the search tool is billed apart from the model): the fallback stands in for it
    const listedSearch = maxOf(...tiers.map((t) => priceOf(t.web_search)));
    const webSearch = listedSearch !== null && listedSearch > 0 ? listedSearch : webSearchUsdFallback;
    return { promptMax: promptMax ?? 0, completionMax: completionMax ?? 0, requestMax, webSearch };
  }
  const x = extras?.pricing;
  if (x && (priceOf(x.prompt) !== null || priceOf(x.completion) !== null)) {
    return {
      promptMax: priceOf(x.prompt) ?? 0,
      completionMax: priceOf(x.completion) ?? 0,
      requestMax: priceOf(x.request) ?? 0,
      webSearch: (priceOf(x.webSearch) ?? 0) > 0 ? (priceOf(x.webSearch) as number) : webSearchUsdFallback,
    };
  }
  return null;
}

/** Entries of a `GET /models` body (`{data: [...]}`) as `ModelInfo`; entries without a string id are dropped. */
export function parseModelsListing(body: unknown): ModelInfo[] {
  const data = body !== null && typeof body === "object" ? (body as { data?: unknown }).data : undefined;
  if (!Array.isArray(data)) return [];
  const out: ModelInfo[] = [];
  for (const m of data) {
    if (m === null || typeof m !== "object") continue;
    const r = m as Record<string, unknown>;
    if (typeof r.id !== "string" || r.id === "") continue;
    out.push({
      id: r.id,
      name: typeof r.name === "string" ? r.name : r.id,
      contextLength: typeof r.context_length === "number" ? r.context_length : 0,
      pricing: r.pricing !== null && typeof r.pricing === "object" && !Array.isArray(r.pricing) ? (r.pricing as Record<string, unknown>) : null,
      supportedParameters: Array.isArray(r.supported_parameters) ? r.supported_parameters.filter((x): x is string => typeof x === "string") : [],
    });
  }
  return out;
}

/** The picker's list: only models that take `tools`, sorted by name. */
export function toolCapable(models: ModelInfo[]): ModelInfo[] {
  return models
    .filter((m) => m.supportedParameters.includes("tools"))
    .sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : a.id < b.id ? -1 : 1));
}

// ---------------------------------------------------------------------------------------------
// Listing fetch and cache

export interface ModelsDeps {
  fetch: FetchLike;
  redact: Redactor;
  log?: (rec: OutboundRecord) => void;
  cfg: Pick<Config, "baseUrl" | "dataDir" | "modelsCacheSec" | "requestTimeoutMs">;
  /** Epoch milliseconds; default `Date.now`. */
  now?: () => number;
}

export interface ModelsListing {
  /** Epoch milliseconds the listing was fetched. */
  fetchedAt: number;
  /** Every model of the listing (the picker uses `toolCapable`). */
  models: ModelInfo[];
}

let lastListing: ModelInfo[] = [];

export function modelsCacheFile(dataDir: string): string {
  return path.join(dataDir, "models-cache.json");
}

function readCache(deps: ModelsDeps): (ModelsListing & { baseUrl: string }) | null {
  try {
    const raw = JSON.parse(fs.readFileSync(modelsCacheFile(deps.cfg.dataDir), "utf8")) as Record<string, unknown>;
    if (raw.v !== 1 || typeof raw.fetchedAt !== "number" || typeof raw.baseUrl !== "string" || !Array.isArray(raw.models)) return null;
    const models: ModelInfo[] = [];
    for (const m of raw.models as Array<Record<string, unknown>>) {
      if (m === null || typeof m !== "object" || typeof m.id !== "string") continue;
      models.push({
        id: m.id,
        name: typeof m.name === "string" ? m.name : m.id,
        contextLength: typeof m.contextLength === "number" ? m.contextLength : 0,
        pricing: m.pricing !== null && typeof m.pricing === "object" ? (m.pricing as Record<string, unknown>) : null,
        supportedParameters: Array.isArray(m.supportedParameters) ? m.supportedParameters.filter((x): x is string => typeof x === "string") : [],
      });
    }
    return { fetchedAt: raw.fetchedAt, baseUrl: raw.baseUrl, models };
  } catch {
    return null;
  }
}

function writeCache(deps: ModelsDeps, listing: ModelsListing): void {
  const file = modelsCacheFile(deps.cfg.dataDir);
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
  const tmp = writeFresh(file, JSON.stringify({ v: 1, baseUrl: deps.cfg.baseUrl, fetchedAt: listing.fetchedAt, models: listing.models }), { mode: 0o600 });
  try {
    fs.renameSync(tmp, file);
  } catch (e) {
    fs.rmSync(tmp, { force: true });
    throw e;
  }
}

/**
 * The listing, cached in `<dataDir>/models-cache.json` for `modelsCacheSec`. `GET <baseUrl>/models` is public and is
 * sent without a key. When the fetch fails, an older cache for the same `baseUrl` is served instead; with none the
 * error is thrown.
 */
export async function loadModels(deps: ModelsDeps, opts: { refresh?: boolean } = {}): Promise<ModelsListing> {
  const now = (deps.now ?? Date.now)();
  const cached = readCache(deps);
  const usable = cached !== null && cached.baseUrl === deps.cfg.baseUrl;
  if (usable && !opts.refresh && now - cached.fetchedAt < deps.cfg.modelsCacheSec * 1000 && cached.fetchedAt <= now) {
    lastListing = cached.models;
    return { fetchedAt: cached.fetchedAt, models: cached.models };
  }
  try {
    const res = await simpleRequest(deps, { url: `${deps.cfg.baseUrl}/models`, key: null });
    if (res.status !== 200) throw new ProviderError("bad_response", `The models listing answered HTTP ${res.status}.`, res.status);
    let body: unknown;
    try {
      body = JSON.parse(res.text);
    } catch {
      throw new ProviderError("bad_response", "The models listing was not valid JSON.", res.status);
    }
    const models = parseModelsListing(body);
    if (models.length === 0) throw new ProviderError("bad_response", "The models listing was empty.", res.status);
    const listing = { fetchedAt: now, models };
    try {
      writeCache(deps, listing);
    } catch {
      // a cache that cannot be written is not an error
    }
    lastListing = models;
    return listing;
  } catch (e) {
    if (usable) {
      lastListing = cached.models;
      return { fetchedAt: cached.fetchedAt, models: cached.models };
    }
    throw e;
  }
}

/** The picker's list (12.6): tool-capable models only, sorted by name, cached. */
export async function listModels(deps: ModelsDeps, opts: { refresh?: boolean } = {}): Promise<ModelInfo[]> {
  return toolCapable((await loadModels(deps, opts)).models);
}

/** An entry of the most recently loaded listing, or null (nothing loaded yet, or an id the listing does not have). */
export function modelInfo(id: string): ModelInfo | null {
  return lastListing.find((m) => m.id === id) ?? null;
}

/**
 * The model to call: its listing entry, or for a model the listing does not have (a gateway behind another
 * `baseUrl`) a stand-in that assumes tools and `tool_choice` and relies on `extras.pricing` for prices.
 * Null when the base URL is OpenRouter's and the id is not listed.
 */
export async function resolveModel(deps: ModelsDeps, id: string): Promise<ModelInfo | null> {
  let listed: ModelInfo | null = null;
  try {
    listed = (await loadModels(deps)).models.find((m) => m.id === id) ?? null;
  } catch (e) {
    if (isOpenRouter(deps.cfg.baseUrl)) throw e;
  }
  if (listed) return listed;
  if (isOpenRouter(deps.cfg.baseUrl)) return null;
  return { id, name: id, contextLength: 0, pricing: null, supportedParameters: ["tools", "tool_choice", "max_tokens"] };
}

// ---------------------------------------------------------------------------------------------
// Request options (12.6): every field is built from the model's listing and its extras

export interface RequestOptions {
  maxTokens: number;
  /** `{effort}` only when the model lists `reasoning` and the effort is not null. */
  reasoning?: { effort: string };
  /** True when the model lists `tool_choice`. */
  toolChoice: boolean;
  /** Only for OpenRouter's own base URL. */
  provider?: Record<string, unknown>;
  /** The system prompt goes as a content block with `cache_control`. */
  cacheControl: boolean;
}

export function requestOptions(
  info: Pick<ModelInfo, "supportedParameters">,
  extras: ModelExtras | null | undefined,
  cfg: Pick<Config, "maxTokens" | "reasoningEffort" | "baseUrl">,
): RequestOptions {
  const effort = extras !== null && extras !== undefined && "reasoningEffort" in extras ? extras.reasoningEffort : cfg.reasoningEffort;
  const out: RequestOptions = {
    maxTokens: extras?.maxTokens ?? cfg.maxTokens,
    toolChoice: info.supportedParameters.includes("tool_choice"),
    cacheControl: extras?.cacheControl === true,
  };
  if (info.supportedParameters.includes("reasoning") && typeof effort === "string" && effort !== "") out.reasoning = { effort };
  if (isOpenRouter(cfg.baseUrl)) out.provider = { data_collection: "deny", require_parameters: true, ...(extras?.provider ?? {}) };
  return out;
}
