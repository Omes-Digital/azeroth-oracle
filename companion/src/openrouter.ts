// Provider client (contract 12.4, 12.5, 12.6): one chat request through the cap check, retries, error mapping and
// cost resolution. The ledger row of a response is written inside the guarded callback, under the model-call mutex.
// The API key is read at the moment of use and goes only into the `Authorization` header (http.ts).

import { Ledger, monthOf, SpendError, worstCaseEur, worstCaseUsdFromUsage } from "./ledger.ts";
import type { LedgerRow } from "./ledger.ts";
import { priceBounds } from "./models.ts";
import type { ModelExtras, ModelInfo, PriceBounds } from "./models.ts";
import { prepare, ProviderError, simpleRequest, transmit } from "./http.ts";
import type { FetchLike, HttpDeps, HttpResult } from "./http.ts";
import type { OutboundRecord } from "./outlog.ts";
import type { Redactor } from "./redact.ts";
import type { Config } from "./config.ts";

export { ProviderError } from "./http.ts";
export type { FetchLike } from "./http.ts";

/** The JSON body of `POST /chat/completions` (built by agent.ts from `requestOptions`). */
export type ChatBody = Record<string, unknown> & { model: string; messages: unknown[]; max_tokens: number; tools?: unknown[] };

export interface ChatDeps {
  fetch: FetchLike;
  ledger: Ledger;
  redact: Redactor;
  log?: (rec: OutboundRecord) => void;
  cfg: Pick<
    Config,
    "baseUrl" | "usdToEur" | "webSearchMaxCalls" | "webSearchUsdFallback" | "requestTimeoutMs"
  >;
  model: ModelInfo;
  extras?: ModelExtras | null;
  /** Asked at the moment of use, so a key pasted on the page takes effect at once. */
  getKey: () => string | null;
  /** Epoch milliseconds; default `Date.now`. */
  now?: () => number;
  /** Waits between retries and lookups; tests replace it. */
  sleep?: (ms: number) => Promise<void>;
  questionId?: string | null;
  round?: number;
}

export interface Citation {
  url: string;
  title?: string;
}

export type CostSource = "usage" | "generation" | "worst-case";

export interface Usage {
  promptTokens: number;
  completionTokens: number;
  reasoningTokens: number;
  cachedTokens: number;
  cacheWriteTokens: number;
  webSearchCalls: number | null;
}

export interface ChatResult {
  /** The assistant message exactly as received (append it unchanged to the conversation). */
  message: Record<string, unknown>;
  finishReason: string | null;
  usage?: Usage;
  genId?: string;
  costUsd: number;
  costEur: number;
  costSource: CostSource;
  estimated: boolean;
  annotations: Citation[];
}

const defaultSleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const isObj = (v: unknown): v is Record<string, unknown> => v !== null && typeof v === "object" && !Array.isArray(v);
const num = (v: unknown): number => (typeof v === "number" && Number.isFinite(v) && v >= 0 ? v : 0);

const KEY_HINT = "Check your OpenRouter key on the helper page";
const MAX_RETRY_WAIT_MS = 30000;

function httpDeps(d: ChatDeps): HttpDeps {
  return { fetch: d.fetch, redact: d.redact, log: d.log, cfg: d.cfg };
}

/** The provider's own error text, scrubbed (key first, then paths and names) and cut. */
function providerText(redact: Redactor, text: string): string {
  let msg = text;
  try {
    const j = JSON.parse(text) as unknown;
    if (isObj(j)) {
      const e = j.error;
      if (isObj(e) && typeof e.message === "string") msg = e.message;
      else if (typeof e === "string") msg = e;
      else if (typeof j.message === "string") msg = j.message;
    }
  } catch {
    // keep the raw text
  }
  const clean = redact(msg.replace(/\s+/g, " ").trim()).text;
  return clean.length > 300 ? clean.slice(0, 300) + "..." : clean;
}

function retryAfterMs(headers: Headers, attempt: number): number {
  const raw = headers.get("retry-after");
  if (raw) {
    const secs = Number(raw);
    if (Number.isFinite(secs) && secs >= 0) return Math.min(secs * 1000, MAX_RETRY_WAIT_MS);
    const at = Date.parse(raw);
    if (Number.isFinite(at)) return Math.min(Math.max(at - Date.now(), 0), MAX_RETRY_WAIT_MS);
  }
  return 1000 * 2 ** attempt;
}

/** Maps a non-200 response to the error the page shows. */
function httpError(redact: Redactor, status: number, text: string): ProviderError {
  const detail = providerText(redact, text);
  const withDetail = (m: string): string => (detail ? `${m} (${detail})` : m);
  if (status === 401 || status === 403) {
    return new ProviderError(status === 401 ? "unauthorized" : "forbidden", withDetail(`The provider refused the key (HTTP ${status}). ${KEY_HINT}.`), status);
  }
  if (status === 402) return new ProviderError("payment_required", withDetail("The provider says the account has no credit left (HTTP 402)."), status);
  if (status === 404) {
    if (/no endpoints|data policy|data collection/i.test(detail) || /endpoint/i.test(detail)) {
      return new ProviderError("no_endpoints", "This model is not available with data collection denied; pick another model.", status);
    }
    return new ProviderError("not_found", withDetail("The provider does not know this model or address (HTTP 404)."), status);
  }
  if (status === 429) return new ProviderError("rate_limited", withDetail("The provider is rate limiting requests (HTTP 429); try again shortly."), status);
  if (status >= 500) return new ProviderError("server_error", withDetail(`The provider had a server error (HTTP ${status}).`), status);
  return new ProviderError("bad_request", withDetail(`The provider rejected the request (HTTP ${status}).`), status);
}

function usageOf(u: unknown): Usage | undefined {
  if (!isObj(u)) return undefined;
  const ptd = isObj(u.prompt_tokens_details) ? u.prompt_tokens_details : {};
  const ctd = isObj(u.completion_tokens_details) ? u.completion_tokens_details : {};
  const stu = isObj(u.server_tool_use) ? u.server_tool_use : null;
  return {
    promptTokens: num(u.prompt_tokens),
    completionTokens: num(u.completion_tokens),
    reasoningTokens: num(ctd.reasoning_tokens),
    cachedTokens: num(ptd.cached_tokens),
    cacheWriteTokens: num(ptd.cache_write_tokens),
    webSearchCalls: stu && typeof stu.web_search_requests === "number" ? num(stu.web_search_requests) : null,
  };
}

function citationsOf(message: Record<string, unknown>): Citation[] {
  const out: Citation[] = [];
  if (!Array.isArray(message.annotations)) return out;
  for (const a of message.annotations) {
    if (!isObj(a) || a.type !== "url_citation") continue;
    const c = isObj(a.url_citation) ? a.url_citation : null;
    if (!c || typeof c.url !== "string" || c.url === "") continue;
    out.push({ url: c.url, ...(typeof c.title === "string" && c.title !== "" ? { title: c.title } : {}) });
  }
  return out;
}

/**
 * `GET <baseUrl>/generation?id=<genId>`, `data.total_cost` in USD. Up to 3 tries, waiting 1 s, 2 s and 4 s before
 * them (the record can lag). Null when it never answers with a cost.
 */
export async function generationCost(genId: string, deps: Pick<ChatDeps, "fetch" | "redact" | "log" | "cfg" | "getKey" | "sleep">): Promise<number | null> {
  const key = deps.getKey();
  if (!key) return null;
  const sleep = deps.sleep ?? defaultSleep;
  for (const wait of [1000, 2000, 4000]) {
    await sleep(wait);
    try {
      const r = await simpleRequest(deps as HttpDeps, { url: `${deps.cfg.baseUrl}/generation?id=${encodeURIComponent(genId)}`, key });
      if (r.status === 200) {
        const j = JSON.parse(r.text) as unknown;
        const cost = isObj(j) && isObj(j.data) ? j.data.total_cost : undefined;
        if (typeof cost === "number" && Number.isFinite(cost) && cost >= 0) return cost;
      } else if (r.status === 401 || r.status === 402 || r.status === 403) {
        return null;
      }
    } catch {
      // a failed lookup is tried again, then falls back to the worst case
    }
  }
  return null;
}

/** `GET <baseUrl>/key` with the key: true when accepted, false when refused (401, 403), null when it cannot tell. */
export async function verifyKey(deps: Pick<ChatDeps, "fetch" | "redact" | "log" | "cfg" | "getKey">): Promise<boolean | null> {
  const key = deps.getKey();
  if (!key) return false;
  try {
    const r = await simpleRequest(deps as HttpDeps, { url: `${deps.cfg.baseUrl}/key`, key });
    if (r.status === 200) return true;
    if (r.status === 401 || r.status === 403) return false;
    return null;
  } catch {
    return null;
  }
}

type Attempt = { kind: "done"; result: ChatResult } | { kind: "retry"; waitMs: number; error: ProviderError };

/**
 * One chat request. The cap is checked first with the worst-case formula (a refusal throws `SpendError` and makes no
 * `fetch`; a model without listed prices throws `SpendError("no_prices")`). 429, 502 and 503 are retried twice,
 * each retry passing the cap check again. Every HTTP 200 response gets exactly one ledger row, also when it fails
 * (invalid JSON, `body.error`, no message), and so does a request that timed out or was cut off after it was sent,
 * because the provider may still bill it. A failed one costs `usage.cost`, else the worst case from its usage, else
 * the pre-request worst case (both flagged estimated). Non-200 statuses and connections never made have no row.
 */
export async function chat(body: ChatBody, deps: ChatDeps): Promise<ChatResult> {
  const key = deps.getKey();
  if (!key) throw new ProviderError("no_key", "No OpenRouter key is set. Paste it on the helper page or set OPENROUTER_API_KEY.");
  const now = deps.now ?? Date.now;
  const sleep = deps.sleep ?? defaultSleep;
  const bounds = priceBounds(deps.model, deps.extras, deps.cfg.webSearchUsdFallback);
  const webSearchOn = Array.isArray(body.tools) && body.tools.some((t) => isObj(t) && t.type === "openrouter:web_search");
  const prepared = prepare(deps.redact, { url: `${deps.cfg.baseUrl}/chat/completions`, method: "POST", body: JSON.stringify(body), model: deps.model.id });
  const worstEur = worstCaseEur({
    model: deps.model.id,
    bounds,
    bodyBytes: prepared.record.bytes,
    maxTokens: body.max_tokens,
    webSearchOn,
    webSearchMaxCalls: deps.cfg.webSearchMaxCalls,
    usdToEur: deps.cfg.usdToEur,
  });

  let lastError: ProviderError | null = null;
  for (let attempt = 0; attempt < 3; attempt++) {
    const guarded = await deps.ledger.guarded<Attempt>(worstEur, now, () => oneAttempt(attempt));
    if (!guarded.ok) {
      throw new SpendError(
        "cap_reached",
        `The monthly cap of ${guarded.capEur.toFixed(2)} EUR would be passed (${guarded.mtdEur.toFixed(4)} EUR spent, up to ${worstEur.toFixed(4)} EUR for this request). Raise the cap on the helper page.`,
      );
    }
    if (guarded.value.kind === "done") return guarded.value.result;
    lastError = guarded.value.error;
    if (attempt < 2) await sleep(guarded.value.waitMs);
  }
  throw lastError ?? new ProviderError("server_error", "The provider did not answer.");

  async function oneAttempt(attempt: number): Promise<Attempt> {
    let res: HttpResult;
    try {
      res = await transmit(httpDeps(deps), prepared, { method: "POST", key: key as string });
    } catch (e) {
      // timed out, cut off or reset after sending: the provider may finish and bill it (transmit logged the request);
      // not when the connection was never made, or a non-200 status came back before the body was cut off
      const unbilled = e instanceof ProviderError && (e.notSent || (e.status !== null && e.status !== 200));
      if (!unbilled) recordRow(null, undefined, failedCost(undefined, undefined));
      throw e;
    }
    const rec = res.record;
    const redact = deps.redact;
    if (res.status !== 200) {
      // the provider does not bill a refused request: no row
      deps.log?.(rec);
      const err = httpError(redact, res.status, res.text);
      if (res.status === 429 || res.status === 502 || res.status === 503) return { kind: "retry", waitMs: retryAfterMs(res.headers, attempt), error: err };
      throw err;
    }
    // from here on every exit records exactly one row for this response, failed or not
    const fail = (j: Record<string, unknown> | undefined, genId: string | null, usage: Usage | undefined, err: ProviderError): never => {
      const cost = failedCost(j, usage);
      recordRow(genId, usage, cost);
      rec.costUsd = cost.costUsd;
      deps.log?.(rec);
      throw err;
    };
    let json: unknown;
    try {
      json = JSON.parse(res.text);
    } catch {
      return fail(undefined, null, undefined, new ProviderError("bad_response", "The provider's answer was not valid JSON.", 200));
    }
    const j = isObj(json) ? json : {};
    const genId = typeof j.id === "string" && j.id !== "" ? j.id : null;
    if (genId) rec.genId = genId;
    const usage = usageOf(j.usage);
    const choice = Array.isArray(j.choices) && isObj(j.choices[0]) ? j.choices[0] : null;
    if (j.error !== undefined && j.error !== null && !choice) {
      // HTTP 200 carrying an error: it may still be billed, so it gets a row
      return fail(j, genId, usage, new ProviderError("provider_error", providerText(redact, JSON.stringify({ error: j.error })), 200));
    }
    if (!choice || !isObj(choice.message)) {
      return fail(j, genId, usage, new ProviderError("bad_response", "The provider's answer had no message.", 200));
    }
    const message = choice.message;
    const finishReason = typeof choice.finish_reason === "string" ? choice.finish_reason : null;

    // cost: usage.cost, then the generation lookup, then the worst case (the loop never stops for a missing cost)
    let cost: { costUsd: number; costSource: CostSource };
    const reported = reportedCost(j);
    if (reported !== null) {
      cost = { costUsd: reported, costSource: "usage" };
    } else {
      const looked = genId ? await generationCost(genId, { ...httpDeps(deps), getKey: deps.getKey, sleep, cfg: deps.cfg }) : null;
      cost = looked !== null ? { costUsd: looked, costSource: "generation" } : failedCost(undefined, usage);
    }
    const row = recordRow(genId, usage, cost);
    rec.costUsd = cost.costUsd;
    deps.log?.(rec);

    const content = message.content;
    const hasCalls = Array.isArray(message.tool_calls) && message.tool_calls.length > 0;
    if (finishReason === "length" && !hasCalls && (content === null || content === undefined || content === "")) {
      throw new ProviderError("length", "The model ran out of output tokens before it answered. Pick another model or lower the reasoning effort.", 200);
    }
    return {
      kind: "done",
      result: {
        message,
        finishReason,
        ...(usage ? { usage } : {}),
        ...(genId ? { genId } : {}),
        costUsd: cost.costUsd,
        costEur: row.costEur,
        costSource: cost.costSource,
        estimated: row.estimated,
        annotations: citationsOf(message),
      },
    };
  }

  /** `usage.cost` (USD) when the response reports it. */
  function reportedCost(j: Record<string, unknown> | undefined): number | null {
    const reported = j && isObj(j.usage) ? j.usage.cost : undefined;
    return typeof reported === "number" && Number.isFinite(reported) && reported >= 0 ? reported : null;
  }

  /** Cost without a lookup: `usage.cost`, else the worst case from the usage, else the pre-request worst case. */
  function failedCost(j: Record<string, unknown> | undefined, usage: Usage | undefined): { costUsd: number; costSource: CostSource } {
    const reported = reportedCost(j);
    if (reported !== null) return { costUsd: reported, costSource: "usage" };
    return { costUsd: worstUsd(bounds, usage, worstEur / deps.cfg.usdToEur, webSearchOn, deps.cfg.webSearchMaxCalls), costSource: "worst-case" };
  }

  function recordRow(genId: string | null, usage: Usage | undefined, cost: { costUsd: number; costSource: CostSource }): LedgerRow {
    const nowMs = now();
    const row: LedgerRow = {
      ts: new Date(nowMs).toISOString(),
      month: monthOf(nowMs),
      questionId: deps.questionId ?? null,
      round: deps.round ?? 1,
      genId,
      model: deps.model.id,
      promptTokens: usage?.promptTokens ?? 0,
      completionTokens: usage?.completionTokens ?? 0,
      reasoningTokens: usage?.reasoningTokens ?? 0,
      cachedTokens: usage?.cachedTokens ?? 0,
      cacheWriteTokens: usage?.cacheWriteTokens ?? 0,
      webSearchCalls: usage?.webSearchCalls ?? (cost.costSource === "worst-case" && webSearchOn ? deps.cfg.webSearchMaxCalls : 0),
      costUsd: cost.costUsd,
      costEur: cost.costUsd * deps.cfg.usdToEur,
      costSource: cost.costSource,
      estimated: cost.costSource === "worst-case",
    };
    deps.ledger.record(row);
    return row;
  }
}

function worstUsd(bounds: PriceBounds | null, usage: Usage | undefined, preRequestUsd: number, webSearchOn: boolean, maxCalls: number): number {
  if (!bounds || !usage || (usage.promptTokens === 0 && usage.completionTokens === 0)) return preRequestUsd;
  return worstCaseUsdFromUsage(bounds, {
    promptTokens: usage.promptTokens,
    completionTokens: usage.completionTokens,
    webSearchCalls: usage.webSearchCalls ?? (webSearchOn ? maxCalls : 0),
  });
}
