// The one tool the companion hosts (contract 12.6): `fetch_blizzard_news`. The model supplies the URL, so it is data
// until it passes the allow-list: https only, host exactly one of the two Blizzard news hosts, no credentials, the
// default port. Redirects are followed by hand, at most 3, each checked the same way. 10 s timeout, 512 KB cap,
// HTML stripped to text and cut to 20000 characters. The page is untrusted content, never instructions.

import { prepare, raceAbort } from "./http.ts";
import type { FetchLike } from "./http.ts";
import type { OutboundRecord } from "./outlog.ts";
import type { Redactor } from "./redact.ts";

export const NEWS_HOSTS: readonly string[] = ["worldofwarcraft.blizzard.com", "news.blizzard.com"];
export const NEWS_TIMEOUT_MS = 10000;
export const NEWS_MAX_BYTES = 512 * 1024;
export const NEWS_MAX_CHARS = 20000;
const MAX_REDIRECTS = 3;

export interface NewsResult {
  url: string;
  /** Epoch seconds. */
  fetchedAt: number;
  untrusted: true;
  text: string;
}

export class NewsError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "NewsError";
  }
}

export interface NewsOptions {
  fetch?: FetchLike;
  /** When given, the URL is refused if redaction would change it, and the request is logged. */
  redact?: Redactor;
  log?: (rec: OutboundRecord) => void;
  timeoutMs?: number;
  now?: () => number;
}

/** The parsed URL when it passes the allow-list, else a `NewsError`. */
export function checkNewsUrl(raw: string): URL {
  let u: URL;
  try {
    u = new URL(raw);
  } catch {
    throw new NewsError("The URL is not valid.");
  }
  if (u.protocol !== "https:") throw new NewsError("Only https URLs are allowed.");
  if (!NEWS_HOSTS.includes(u.hostname)) throw new NewsError(`Only ${NEWS_HOSTS.join(" and ")} may be fetched.`);
  if (u.username !== "" || u.password !== "") throw new NewsError("URLs with credentials are not allowed.");
  if (u.port !== "") throw new NewsError("Only the default https port is allowed.");
  return u;
}

const ENTITIES: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", rsquo: "'", lsquo: "'", rdquo: '"', ldquo: '"', ndash: "-", mdash: "-", hellip: "..." };

/** Page text from HTML: scripts, styles and tags dropped, entities decoded, whitespace collapsed. */
export function htmlToText(html: string): string {
  let s = html
    .replace(/<!--[\s\S]*?-->/g, " ")
    .replace(/<(script|style|noscript|svg|template|head)\b[\s\S]*?<\/\1\s*>/gi, " ")
    .replace(/<\/(p|div|li|ul|ol|h[1-6]|tr|table|section|article|br)\s*>/gi, "\n")
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<[^>]*>/g, " ");
  s = s.replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (m, e: string) => {
    if (e[0] === "#") {
      const code = e[1] === "x" || e[1] === "X" ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
      return Number.isFinite(code) && code > 0 && code < 0x110000 && !(code >= 0xd800 && code <= 0xdfff) ? String.fromCodePoint(code) : " ";
    }
    return ENTITIES[e.toLowerCase()] ?? m;
  });
  return s
    .replace(/[^\S\n]+/g, " ")
    .replace(/ ?\n ?/g, "\n")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

async function readCapped(res: Response, maxBytes: number): Promise<string> {
  const reader = res.body?.getReader();
  if (!reader) return (await res.text()).slice(0, maxBytes);
  const chunks: Uint8Array[] = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    chunks.push(value);
    total += value.length;
    if (total >= maxBytes) {
      await reader.cancel().catch(() => {});
      break;
    }
  }
  const all = Buffer.concat(chunks.map((c) => Buffer.from(c))).subarray(0, maxBytes);
  return all.toString("utf8");
}

export async function fetchBlizzardNews(url: string, opts: NewsOptions = {}): Promise<NewsResult> {
  const doFetch: FetchLike = opts.fetch ?? ((u, init) => fetch(u, init));
  const now = opts.now ?? Date.now;
  const signal = AbortSignal.timeout(opts.timeoutMs ?? NEWS_TIMEOUT_MS);
  let current = checkNewsUrl(url);
  if (opts.redact && opts.redact(current.href).text !== current.href) throw new NewsError("The URL contains private data and is not fetched.");
  for (let hop = 0; ; hop++) {
    const target = current.href;
    const p = opts.redact ? prepare(opts.redact, { url: target, method: "GET", body: null }) : null;
    const started = Date.now();
    let res: Response;
    try {
      res = await raceAbort(
        doFetch(target, {
          method: "GET",
          redirect: "manual",
          signal,
          headers: { Accept: "text/html,text/plain;q=0.9", "User-Agent": "azeroth-oracle-companion/0.1" },
        }),
        signal,
      );
    } catch (e) {
      // the request may have reached the host: it is logged like any other (no status)
      if (p) opts.log?.({ ...p.record, status: null, durationMs: Date.now() - started });
      const name = (e as { name?: string }).name;
      if (name === "TimeoutError" || name === "AbortError") throw new NewsError("The page did not answer in time.");
      throw new NewsError("The page could not be reached.");
    }
    if (p) {
      const rec: OutboundRecord = { ...p.record, status: res.status, durationMs: Date.now() - started };
      opts.log?.(rec);
    }
    if (res.status >= 300 && res.status < 400) {
      const loc = res.headers.get("location");
      await res.body?.cancel().catch(() => {});
      if (!loc) throw new NewsError(`The page redirected without a target (HTTP ${res.status}).`);
      if (hop >= MAX_REDIRECTS) throw new NewsError("The page redirected too many times.");
      let next: URL;
      try {
        next = new URL(loc, current);
      } catch {
        throw new NewsError("The page redirected to an invalid URL.");
      }
      try {
        current = checkNewsUrl(next.href);
      } catch {
        throw new NewsError("The page redirected away from the allowed Blizzard hosts; not followed.");
      }
      continue;
    }
    if (res.status !== 200) {
      await res.body?.cancel().catch(() => {});
      throw new NewsError(`The page answered HTTP ${res.status}.`);
    }
    const type = (res.headers.get("content-type") ?? "").toLowerCase();
    if (type !== "" && !/^(text\/|application\/(xhtml\+xml|xml|json))/.test(type)) {
      await res.body?.cancel().catch(() => {});
      throw new NewsError("The page is not text.");
    }
    const raw = await readCapped(res, NEWS_MAX_BYTES);
    const text = /html|xml/.test(type) || /^\s*</.test(raw) ? htmlToText(raw) : raw.trim();
    return { url: current.href, fetchedAt: Math.floor(now() / 1000), untrusted: true, text: [...text].slice(0, NEWS_MAX_CHARS).join("") };
  }
}
