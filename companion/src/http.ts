// The one outbound HTTP path to the provider (contract 12.5, 12.6): every request body and URL is redacted, the
// request is logged locally without headers, and the API key travels only in the `Authorization` header. Used by the
// models listing, the chat call, the generation and key lookups. `fetch` is injected so tests use a fake.

import * as crypto from "node:crypto";
import { prepareOutbound } from "./outlog.ts";
import type { OutboundRecord } from "./outlog.ts";
import type { Redactor } from "./redact.ts";

export type FetchLike = (url: string, init?: RequestInit) => Promise<Response>;

export type ProviderErrorCode =
  | "no_key"
  | "unauthorized"
  | "payment_required"
  | "forbidden"
  | "no_endpoints"
  | "not_found"
  | "rate_limited"
  | "server_error"
  | "bad_request"
  | "timeout"
  | "network"
  | "bad_response"
  | "provider_error"
  | "length";

export class ProviderError extends Error {
  code: ProviderErrorCode;
  status: number | null;
  /** Set by `transmit` when the connection was never made (refused, DNS), so the request cannot have been billed. */
  notSent = false;
  constructor(code: ProviderErrorCode, message: string, status: number | null = null) {
    super(message);
    this.name = "ProviderError";
    this.code = code;
    this.status = status;
  }
}

/** Connection errors raised before any byte of the request reached the provider. */
const NOT_SENT_CODES = new Set(["ECONNREFUSED", "ENOTFOUND", "EAI_AGAIN", "EAI_FAIL", "EAI_NODATA", "EAI_NONAME", "ENETUNREACH", "EHOSTUNREACH", "UND_ERR_CONNECT_TIMEOUT"]);

/** True only when the error says the connection was never made; anything else may have reached the provider. */
function neverSent(e: unknown): boolean {
  const codes: unknown[] = [];
  const cause = (e as { cause?: unknown })?.cause as { code?: unknown; errors?: unknown } | undefined;
  if (cause) {
    codes.push(cause.code);
    if (Array.isArray(cause.errors)) for (const x of cause.errors) codes.push((x as { code?: unknown })?.code);
  }
  codes.push((e as { code?: unknown })?.code);
  const known = codes.filter((c): c is string => typeof c === "string");
  return known.length > 0 && known.every((c) => NOT_SENT_CODES.has(c));
}

export interface HttpDeps {
  fetch: FetchLike;
  redact: Redactor;
  log?: (rec: OutboundRecord) => void;
  cfg: { requestTimeoutMs: number };
}

export interface Prepared {
  url: string;
  body: string | null;
  record: OutboundRecord;
}

export interface HttpResult {
  status: number;
  headers: Headers;
  text: string;
  record: OutboundRecord;
}

/** Rejects with the signal's reason when it aborts first, so a transport that ignores the signal cannot hang. */
export function raceAbort<T>(p: Promise<T>, signal: AbortSignal): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const onAbort = (): void => reject(signal.reason ?? Object.assign(new Error("aborted"), { name: "AbortError" }));
    if (signal.aborted) return onAbort();
    signal.addEventListener("abort", onAbort, { once: true });
    p.then(
      (v) => {
        signal.removeEventListener("abort", onAbort);
        resolve(v);
      },
      (e) => {
        signal.removeEventListener("abort", onAbort);
        reject(e);
      },
    );
  });
}

/** Redacts the URL and the JSON body and builds the log record (not yet logged). */
export function prepare(redact: Redactor, req: { url: string; method: string; body: string | null; model?: string }): Prepared {
  const p = prepareOutbound(redact, { id: crypto.randomUUID(), ...req });
  return { url: p.sendUrl, body: p.sendBody, record: p.record };
}

/** The headers of every request; the key goes in `Authorization` and nowhere else. */
export function requestHeaders(key: string | null, hasBody: boolean): Record<string, string> {
  const h: Record<string, string> = {
    "X-OpenRouter-Title": "Azeroth Oracle",
    "User-Agent": "azeroth-oracle-companion/0.1",
    Accept: "application/json",
  };
  if (hasBody) h["Content-Type"] = "application/json";
  if (key) h.Authorization = `Bearer ${key}`;
  return h;
}

/**
 * Sends a prepared request. A transport failure or timeout is logged and thrown as `ProviderError` (`notSent` when the
 * connection was never made). A response of any status is returned (with `record` filled for status and duration)
 * and the caller logs it, once the cost is known.
 */
export async function transmit(deps: HttpDeps, p: Prepared, req: { method: string; key: string | null }): Promise<HttpResult> {
  const started = Date.now();
  const record: OutboundRecord = { ...p.record, id: crypto.randomUUID(), ts: new Date(started).toISOString() };
  let res: Response;
  const signal = AbortSignal.timeout(deps.cfg.requestTimeoutMs);
  try {
    res = await raceAbort(
      deps.fetch(p.url, {
        method: req.method,
        headers: requestHeaders(req.key, p.body !== null),
        ...(p.body !== null ? { body: p.body } : {}),
        signal,
      }),
      signal,
    );
  } catch (e) {
    record.durationMs = Date.now() - started;
    deps.log?.(record);
    const name = (e as { name?: string }).name;
    if (name === "TimeoutError" || name === "AbortError") {
      throw new ProviderError("timeout", `The provider did not answer within ${Math.round(deps.cfg.requestTimeoutMs / 1000)} seconds.`);
    }
    const err = new ProviderError("network", `Could not reach the provider: ${deps.redact(String((e as Error)?.message ?? e)).text}`);
    err.notSent = neverSent(e);
    throw err;
  }
  let text: string;
  try {
    text = await res.text();
  } catch (e) {
    record.status = res.status;
    record.durationMs = Date.now() - started;
    deps.log?.(record);
    throw new ProviderError("network", `The provider's answer was cut off: ${deps.redact(String((e as Error)?.message ?? e)).text}`, res.status);
  }
  record.status = res.status;
  record.durationMs = Date.now() - started;
  return { status: res.status, headers: res.headers, text, record };
}

/** A GET without a body (models listing, generation, key): prepared, sent, logged. */
export async function simpleRequest(deps: HttpDeps, req: { url: string; key: string | null; method?: string }): Promise<HttpResult> {
  const method = req.method ?? "GET";
  const p = prepare(deps.redact, { url: req.url, method, body: null });
  const r = await transmit(deps, p, { method, key: req.key });
  deps.log?.(r.record);
  return r;
}
