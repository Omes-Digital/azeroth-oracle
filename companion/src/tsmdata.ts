// TradeSkillMaster's public price files (contract 12.9). Off until the player picks a region and a realm type. The
// helper then fetches at most three files (one per faction it has seen a character of, and the region file) from one
// fixed host, each at most once per update, parses them strictly, keeps numbers only under `dataDir`, and adds them to
// the price book of a question (5.3). Every request is built from a constant template and enumerated words: nothing
// of the player, no key and no path of this computer goes into it. The files are untrusted data: they are parsed,
// never executed, and item names in them are thrown away.

import * as fs from "node:fs";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import { prepare, raceAbort } from "./http.ts";
import type { FetchLike } from "./http.ts";
import type { OutboundRecord } from "./outlog.ts";
import type { Redactor } from "./redact.ts";
import { writeFresh } from "./platform.ts";
import { TSM_REALMS, TSM_REGIONS } from "./settings.ts";

export const TSM_HOST = "public-data.tradeskillmaster.com";
export { TSM_REALMS, TSM_REGIONS };
export const TSM_FACTIONS: readonly string[] = ["horde", "alliance"];
/** The credit TradeSkillMaster asks for wherever its data is shown. */
export const TSM_CREDIT = "Pricing data from TradeSkillMaster";

/** Every limit of this module in one place. The value ranges are what the files held on 2026-11-24 (preflight 04, 2.3). */
export const TSM_LIMITS = {
  /** A realm file is not asked for again within this long of the last answer. */
  realmIntervalSec: 3 * 3600,
  /** The same for the region file. */
  regionIntervalSec: 24 * 3600,
  /** A longer `cache-control: max-age` is honoured up to this. */
  maxAgeCapSec: 48 * 3600,
  /** After a failure the next try waits at least this long; the wait doubles per failure in a row, up to `failureMaxSec`. */
  failureWaitSec: 30 * 60,
  failureMaxSec: 24 * 3600,
  maxBytes: 16 * 1024 * 1024,
  timeoutMs: 20000,
  maxRows: 60000,
  /** More than this share of bad rows and the file is refused. */
  maxBadShare: 0.2,
  maxItemId: 2 ** 31 - 1,
  /** Prices are copper, integers from 0 (no value) to this. */
  maxPrice: 2 ** 40,
  /** `saleRate` is a fraction: above this the format has changed. */
  maxSaleRate: 1,
  /** `soldPerDay` is a count of items: above this the format has changed. */
  maxSoldPerDay: 1_000_000,
  /** The game's copy holds at most this many items a part (12.9); a larger file is used by the helper only. */
  maxGameRows: 20000,
  /** `updatedAt` may be this far in the future, no further. */
  futureSec: 86400,
  /** A character counts as seen when its snapshot was saved within this long. */
  seenSec: 30 * 86400,
} as const;

export const REALM_HEADER: readonly string[] = ["itemId", "name", "marketValue", "minBuyout", "recent", "historical", "updatedAt"];
export const REGION_HEADER: readonly string[] = ["itemId", "name", "marketValue", "historical", "avgSalePrice", "saleRate", "soldPerDay", "updatedAt"];

function helperVersion(): string {
  try {
    const file = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "package.json");
    const v = (JSON.parse(fs.readFileSync(file, "utf8")) as { version?: unknown }).version;
    if (typeof v === "string" && /^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$/.test(v)) return v;
  } catch {
    // fall through
  }
  return "0.0.0";
}

/** The helper's name and version, nothing else. */
export const TSM_USER_AGENT = `azeroth-oracle-helper/${helperVersion()}`;

export class TsmError extends Error {
  code: string;
  constructor(code: string, message: string) {
    super(message);
    this.name = "TsmError";
    this.code = code;
  }
}

// ---------------------------------------------------------------------------------------------
// which file, and its address

/** A realm file (`realm` and `faction` set) or the region file (both null). */
export interface FileRef {
  region: string;
  realm: string | null;
  faction: string | null;
}

const isRegionRef = (ref: FileRef): boolean => ref.realm === null && ref.faction === null;

function checkRef(ref: FileRef): void {
  if (!TSM_REGIONS.includes(ref.region)) throw new TsmError("bad_file", "That region is not one of TradeSkillMaster's.");
  if (isRegionRef(ref)) return;
  if (ref.realm === null || !TSM_REALMS.includes(ref.realm)) throw new TsmError("bad_file", "That realm type is not one of TradeSkillMaster's.");
  if (ref.faction === null || !TSM_FACTIONS.includes(ref.faction)) throw new TsmError("bad_file", "That faction is not Horde or Alliance.");
}

/** `eu/realm/normal-horde` or `eu/region`: the variable part of the address, and the key of the state file. */
export function fileKey(ref: FileRef): string {
  checkRef(ref);
  return isRegionRef(ref) ? `${ref.region}/region` : `${ref.region}/realm/${ref.realm}-${ref.faction}`;
}

const PATH_PATTERN = new RegExp(
  `^/forever/(${TSM_REGIONS.join("|")})/(region|realm/(${TSM_REALMS.join("|")})-(${TSM_FACTIONS.join("|")}))/items\\.csv$`,
);

/** The parsed URL when it is one of the files this module may fetch, else a `TsmError`. */
export function checkTsmUrl(raw: string): URL {
  let u: URL;
  try {
    u = new URL(raw);
  } catch {
    throw new TsmError("bad_url", "The address is not valid.");
  }
  // a query or a fragment, also an empty one (`?`, `#`), which `URL` reports as none
  if (typeof raw !== "string" || raw.includes("?") || raw.includes("#")) throw new TsmError("bad_url", "Only TradeSkillMaster's public price files may be fetched.");
  if (u.protocol !== "https:" || u.hostname !== TSM_HOST || u.port !== "" || u.username !== "" || u.password !== "" || u.search !== "" || u.hash !== "" || !PATH_PATTERN.test(u.pathname)) {
    throw new TsmError("bad_url", "Only TradeSkillMaster's public price files may be fetched.");
  }
  if (u.href !== raw) throw new TsmError("bad_url", "Only TradeSkillMaster's public price files may be fetched.");
  return u;
}

/** The address of a file: a constant template and enumerated words, nothing else. */
export function tsmUrl(ref: FileRef): string {
  const url = `https://${TSM_HOST}/forever/${fileKey(ref)}/items.csv`;
  return checkTsmUrl(url).href;
}

// ---------------------------------------------------------------------------------------------
// CSV

/**
 * Rows of a CSV text (RFC 4180): quoted fields, doubled quotes, commas and line breaks inside quotes, LF or CRLF.
 * A row that breaks the quoting rules is `null`. Stops with a `TsmError` after `maxRows` rows beside the first.
 */
export function parseCsv(text: string, maxRows: number = TSM_LIMITS.maxRows): Array<string[] | null> {
  const rows: Array<string[] | null> = [];
  const n = text.length;
  let i = text.charCodeAt(0) === 0xfeff ? 1 : 0;
  while (i < n) {
    const row: string[] = [];
    let bad = false;
    for (;;) {
      let field = "";
      if (text[i] === '"') {
        i++;
        let closed = false;
        while (i < n) {
          const c = text[i];
          if (c === '"') {
            if (text[i + 1] === '"') {
              field += '"';
              i += 2;
            } else {
              i++;
              closed = true;
              break;
            }
          } else {
            field += c;
            i++;
          }
        }
        if (!closed) bad = true;
        // after the closing quote only a comma or the end of the line may follow
        if (i < n && text[i] !== "," && text[i] !== "\n" && text[i] !== "\r") {
          bad = true;
          while (i < n && text[i] !== "," && text[i] !== "\n" && text[i] !== "\r") i++;
        }
      } else {
        const start = i;
        while (i < n && text[i] !== "," && text[i] !== "\n" && text[i] !== "\r") {
          if (text[i] === '"') bad = true;
          i++;
        }
        field = text.slice(start, i);
      }
      row.push(field);
      if (text[i] === ",") {
        i++;
        continue;
      }
      break;
    }
    if (text[i] === "\r" && text[i + 1] === "\n") i += 2;
    else if (text[i] === "\n" || text[i] === "\r") i++;
    if (rows.length > maxRows) throw new TsmError("too_many_rows", `The file has more than ${maxRows} rows.`);
    rows.push(bad ? null : row);
  }
  return rows;
}

/** Numbers only. `items` rows are `[id, marketValue, minBuyout, recent, historical]`, sorted by id; 0 is "no value". */
export interface RealmData {
  v: 1;
  kind: "realm";
  /** Epoch seconds: the oldest `updatedAt` of the rows kept (one value per file in every file seen). */
  updatedAt: number;
  bad: number;
  items: number[][];
}

/**
 * Numbers only. `items` rows are `[id, marketValue, historical, avgSalePrice, saleRate, soldPerDay]`, sorted by id; the
 * last two are thousandths, or -1 when `rates` is false (the two columns no longer fit and were left out).
 */
export interface RegionData {
  v: 1;
  kind: "region";
  updatedAt: number;
  bad: number;
  rates: boolean;
  items: number[][];
}

/** The two sale figures as they are kept: thousandths. */
const MAX_RATE_STORED = TSM_LIMITS.maxSaleRate * 1000;
const MAX_SOLD_STORED = TSM_LIMITS.maxSoldPerDay * 1000;

const ID_TEXT = /^[1-9][0-9]{0,9}$/;
const PRICE_TEXT = /^(0|[1-9][0-9]{0,12})$/;
const DECIMAL_TEXT = /^(0|[1-9][0-9]{0,11})(\.[0-9]{1,9})?$/;
const DATE_TEXT = /^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z$/;

function itemId(s: string): number | null {
  if (!ID_TEXT.test(s)) return null;
  const n = Number(s);
  return n >= 1 && n <= TSM_LIMITS.maxItemId ? n : null;
}

function price(s: string): number | null {
  if (!PRICE_TEXT.test(s)) return null;
  const n = Number(s);
  return n <= TSM_LIMITS.maxPrice ? n : null;
}

/**
 * A plain decimal that is not negative, in thousandths, rounded half up on its digits (so `1.0005` is 1001 whatever
 * a binary fraction makes of it), else null.
 */
function thousandths(s: string): number | null {
  const m = DECIMAL_TEXT.exec(s);
  if (!m) return null;
  const frac = (m[2] ?? ".").slice(1).padEnd(4, "0");
  return Number(m[1]) * 1000 + Number(frac.slice(0, 3)) + (frac.charCodeAt(3) >= 53 ? 1 : 0);
}

function updatedAt(s: string, nowSec: number): number | null {
  if (!DATE_TEXT.test(s)) return null;
  const ms = Date.parse(s);
  if (!Number.isFinite(ms)) return null;
  // a date that does not exist (30 February, 24:00) is moved to a real one by `Date.parse`: refused
  if (new Date(ms).toISOString().slice(0, 19) !== s.slice(0, 19)) return null;
  const sec = Math.floor(ms / 1000);
  return sec >= 1 && sec <= nowSec + TSM_LIMITS.futureSec ? sec : null;
}

function sameHeader(row: string[] | null, want: readonly string[]): boolean {
  return row !== null && row.length === want.length && row.every((c, i) => c === want[i]);
}

function parseFile<T extends number[]>(text: string, header: readonly string[], rowOf: (r: string[]) => { row: T; at: number } | null): { items: T[]; bad: number; updatedAt: number } {
  const rows = parseCsv(text);
  if (rows.length === 0 || !sameHeader(rows[0], header)) {
    throw new TsmError("bad_header", "The file does not have the columns this helper knows. TradeSkillMaster may have changed the format.");
  }
  const total = rows.length - 1;
  if (total === 0) throw new TsmError("no_rows", "The file has no rows.");
  const seen = new Set<number>();
  const items: T[] = [];
  let bad = 0;
  let oldest = Infinity;
  for (let i = 1; i < rows.length; i++) {
    const r = rows[i];
    const parsed = r !== null && r.length === header.length ? rowOf(r) : null;
    if (parsed === null || seen.has(parsed.row[0])) {
      bad++;
      continue;
    }
    seen.add(parsed.row[0]);
    items.push(parsed.row);
    if (parsed.at < oldest) oldest = parsed.at;
  }
  if (bad > total * TSM_LIMITS.maxBadShare) throw new TsmError("bad_rows", `Too many rows of the file could not be read (${bad} of ${total}).`);
  if (items.length === 0) throw new TsmError("no_rows", "The file has no rows.");
  items.sort((a, b) => a[0] - b[0]);
  return { items, bad, updatedAt: oldest };
}

/** A realm file, parsed and checked. Throws `TsmError` when the file as a whole is refused. */
export function parseRealmCsv(text: string, nowSec: number): RealmData {
  const p = parseFile<number[]>(text, REALM_HEADER, (r) => {
    const id = itemId(r[0]);
    const market = price(r[2]);
    const min = price(r[3]);
    const recent = price(r[4]);
    const historical = price(r[5]);
    const at = updatedAt(r[6], nowSec);
    if (id === null || market === null || min === null || recent === null || historical === null || at === null) return null;
    return { row: [id, market, min, recent, historical], at };
  });
  return { v: 1, kind: "realm", updatedAt: p.updatedAt, bad: p.bad, items: p.items };
}

/**
 * The region file, parsed and checked. `saleRate` and `soldPerDay` are kept in thousandths, rounded before their
 * range is checked. When a value of either, in a row that is kept, is outside the range in `TSM_LIMITS` the format
 * has changed: both columns are left out (`rates` false) and the rest of the file is kept. A row that is dropped says
 * nothing about the format.
 */
export function parseRegionCsv(text: string, nowSec: number): RegionData {
  const p = parseFile<number[]>(text, REGION_HEADER, (r) => {
    const id = itemId(r[0]);
    const market = price(r[2]);
    const historical = price(r[3]);
    const sale = price(r[4]);
    const rate = thousandths(r[5]);
    const sold = thousandths(r[6]);
    const at = updatedAt(r[7], nowSec);
    if (id === null || market === null || historical === null || sale === null || rate === null || sold === null || at === null) return null;
    return { row: [id, market, historical, sale, rate, sold], at };
  });
  const rates = p.items.every((row) => row[4] <= MAX_RATE_STORED && row[5] <= MAX_SOLD_STORED);
  if (!rates) for (const row of p.items) row[4] = row[5] = -1;
  return { v: 1, kind: "region", updatedAt: p.updatedAt, bad: p.bad, rates, items: p.items };
}

// ---------------------------------------------------------------------------------------------
// the price book of a question (5.3)

const isObj = (v: unknown): v is Record<string, unknown> => v !== null && typeof v === "object" && !Array.isArray(v);
const SOURCE_RANK: Record<string, number> = { scan: 1, tsm: 2, auctionator: 3, vendor: 4, synthetic: 5 };

/** The region file's values of one row, as the fields of 5.3; empty when it has none. */
function regionFields(row: number[] | undefined): Record<string, number> {
  const out: Record<string, number> = {};
  if (!row) return out;
  if (row[1] > 0) out.regionMarket = row[1];
  if (row[2] > 0) out.regionHistorical = row[2];
  if (row[3] > 0) out.regionSale = row[3];
  if (row[4] >= 0) out.saleRate = row[4];
  if (row[5] >= 0) out.soldPerDay = row[5];
  return out;
}

export interface PublicFiles {
  region: string;
  realm: string;
  /** `Horde` or `Alliance`, as the snapshot spells it. */
  faction: string;
  realmData: RealmData | null;
  regionData: RegionData | null;
}

/**
 * `book` (the game's price book, or null) with the public prices added, as a new object; `book` itself when there is
 * nothing to add. One `tsm` entry per item: a realm row gives an entry with `from = "public"`, its `at` the file's
 * `updatedAt`. Of that entry and one the TSM addon gave the newer wins (`at`; the file's on a tie): the file's
 * entry takes over the addon's `avgSell` and `num`, a newer entry of the addon stays as it is. Entries of other
 * sources stay. The region file's values of every item without an entry from the file travel in `region`;
 * `public` names the realm file and gives the region file's date (`regionAt`).
 */
export function mergePublic(book: Record<string, unknown> | null, files: PublicFiles, nowSec: number, realmName?: string): Record<string, unknown> | null {
  const { realmData, regionData } = files;
  if (!realmData && !regionData) return book;
  const regionById = new Map<number, number[]>();
  if (regionData) for (const row of regionData.items) regionById.set(row[0], row);

  const pub = new Map<number, Record<string, unknown>>();
  if (realmData) {
    for (const [id, market, min, recent, historical] of realmData.items) {
      const basis = min > 0 ? "min" : recent > 0 ? "recent" : market > 0 ? "market" : null;
      if (basis === null) continue;
      const tsm: Record<string, unknown> = { from: "public" };
      if (market > 0) tsm.market = market;
      if (recent > 0) tsm.recent = recent;
      if (historical > 0) tsm.historical = historical;
      Object.assign(tsm, regionFields(regionById.get(id)));
      pub.set(id, { id, source: "tsm", unit: basis === "min" ? min : basis === "recent" ? recent : market, at: realmData.updatedAt, basis, tsm });
    }
  }

  const items: Array<Record<string, unknown>> = [];
  const old = book && Array.isArray(book.items) ? (book.items as unknown[]) : [];
  for (const e of old) {
    if (!isObj(e)) continue;
    const mine = e.source === "tsm" && typeof e.id === "number" ? pub.get(e.id) : undefined;
    if (!mine) {
      items.push(e);
      continue;
    }
    // of the two the newer wins: an entry the addon gave after the file's date stays, and the file's goes
    if (typeof e.at === "number" && e.at > (mine.at as number)) {
      pub.delete(e.id as number);
      items.push(e);
      continue;
    }
    // the fields only the TSM addon has
    if (isObj(e.tsm)) {
      const t = mine.tsm as Record<string, unknown>;
      if (typeof e.tsm.avgSell === "number") t.avgSell = e.tsm.avgSell;
      if (typeof e.tsm.num === "number") t.num = e.tsm.num;
    }
  }
  for (const e of pub.values()) items.push(e);
  items.sort((a, b) => (a.id as number) - (b.id as number) || (SOURCE_RANK[a.source as string] ?? 99) - (SOURCE_RANK[b.source as string] ?? 99));

  const region: Array<Record<string, unknown>> = [];
  if (regionData) {
    for (const row of regionData.items) {
      if (pub.has(row[0])) continue;
      const f = regionFields(row);
      if (Object.keys(f).length > 0) region.push({ id: row[0], at: regionData.updatedAt, ...f });
    }
  }

  const out: Record<string, unknown> = book ? { ...book } : { v: 1, at: nowSec, ...(realmName ? { realm: realmName } : {}), faction: files.faction };
  out.items = items;
  if (region.length > 0) out.region = region;
  if (realmData) out.public = { region: files.region, realm: files.realm, faction: files.faction, ...(regionData ? { regionAt: regionData.updatedAt } : {}) };
  return out;
}

/** `horde` and `alliance` of the characters whose snapshot was saved in the last 30 days. */
export function seenFactions(entries: { snapshots: Record<string, { savedAt: number; payload: Record<string, unknown> }> } | null, nowSec: number): string[] {
  const out = new Set<string>();
  if (entries) {
    for (const s of Object.values(entries.snapshots)) {
      if (typeof s.savedAt !== "number" || s.savedAt < nowSec - TSM_LIMITS.seenSec) continue;
      const ch = isObj(s.payload) && isObj(s.payload.character) ? s.payload.character : null;
      const f = ch && typeof ch.faction === "string" ? ch.faction.toLowerCase() : "";
      if (TSM_FACTIONS.includes(f)) out.add(f);
    }
  }
  return TSM_FACTIONS.filter((f) => out.has(f));
}

// ---------------------------------------------------------------------------------------------
// fetching, at most once per update

interface FileState {
  /** Epoch seconds of the last answer (200 or 304). */
  checkedAt?: number;
  /** No request before this. */
  nextAt?: number;
  /** When the data held was downloaded. */
  fetchedAt?: number;
  etag?: string;
  lastModified?: string;
  updatedAt?: number;
  items?: number;
  bad?: number;
  error?: string;
  failures?: number;
}

export interface FileStatus {
  /** `eu, normal, Horde` or `eu, region`. */
  file: string;
  kind: "realm" | "region";
  checkedAt: number | null;
  fetchedAt: number | null;
  updatedAt: number | null;
  items: number | null;
  error: string | null;
}

export type RefreshResult = { key: string; result: "fresh" | "unchanged" | "not_due" | "refused" | "failed"; error?: string };

export interface TsmDeps {
  cfg: { dataDir: string; tsmRegion: string; tsmRealm: string };
  fetch: FetchLike;
  redact: Redactor;
  log?: (rec: OutboundRecord) => void;
  /** Epoch milliseconds; default `Date.now`. */
  now?: () => number;
  /** Called after a refresh that stored new data. */
  onData?: () => void | Promise<void>;
}

const ETAG_PATTERN = /^(W\/)?"[\x21\x23-\x7e]{1,200}"$/;
const HTTP_DATE_PATTERN = /^[A-Z][a-z]{2}, [0-9]{2} [A-Z][a-z]{2} [0-9]{4} [0-9]{2}:[0-9]{2}:[0-9]{2} GMT$/;
const KEY_PATTERN = new RegExp(`^(${TSM_REGIONS.join("|")})/(region|realm/(${TSM_REALMS.join("|")})-(${TSM_FACTIONS.join("|")}))$`);
const FACTION_NAME: Record<string, string> = { horde: "Horde", alliance: "Alliance" };

const isCount = (v: unknown): v is number => typeof v === "number" && Number.isSafeInteger(v) && v >= 0;

/** `max-age` of the answer in seconds, at most `maxAgeCapSec`: a value of any length is capped, never ignored. */
function maxAge(res: Response): number {
  const m = /(?:^|[,\s])max-age=([0-9]+)(?:[,\s]|$)/i.exec(res.headers.get("cache-control") ?? "");
  return m ? Math.min(Number(m[1]), TSM_LIMITS.maxAgeCapSec) : 0;
}

/** The body as text, or null when it is over `maxBytes`. */
/** Lets go of a response body nobody reads. Not awaited: a body that never finishes closing must hold nothing up. */
function discard(res: Response): void {
  try {
    void res.body?.cancel().catch(() => {});
  } catch {
    // already locked or closed
  }
}

async function readCapped(res: Response, maxBytes: number): Promise<{ text: string; bytes: number } | null> {
  const declared = Number(res.headers.get("content-length") ?? "");
  if (Number.isFinite(declared) && declared > maxBytes) {
    discard(res);
    return null;
  }
  const reader = res.body?.getReader();
  const chunks: Buffer[] = [];
  let total = 0;
  if (!reader) {
    const buf = Buffer.from(await res.arrayBuffer());
    if (buf.length > maxBytes) return null;
    return { text: buf.toString("utf8"), bytes: buf.length };
  }
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.length;
    if (total > maxBytes) {
      void reader.cancel().catch(() => {});
      return null;
    }
    chunks.push(Buffer.from(value));
  }
  return { text: Buffer.concat(chunks).toString("utf8"), bytes: total };
}

const inRange = (x: unknown, min: number, max: number): boolean => typeof x === "number" && Number.isSafeInteger(x) && x >= min && x <= max;

/**
 * True when `v` is the rows of a stored file as `parseRealmCsv` or `parseRegionCsv` leaves them: whole numbers, ids
 * rising, every value in the range the parser allows. `rates`: the region file's two sale figures (null: a realm
 * file); with `rates` false both are -1 in every row.
 */
function validRows(v: unknown, rates: boolean | null): v is number[][] {
  if (!Array.isArray(v) || v.length === 0 || v.length > TSM_LIMITS.maxRows) return false;
  const prices = rates === null ? 4 : 3;
  const width = rates === null ? 5 : 6;
  let prev = 0;
  for (const row of v) {
    if (!Array.isArray(row) || row.length !== width) return false;
    if (!inRange(row[0], prev + 1, TSM_LIMITS.maxItemId)) return false;
    prev = row[0];
    for (let i = 1; i <= prices; i++) if (!inRange(row[i], 0, TSM_LIMITS.maxPrice)) return false;
    if (rates === true && (!inRange(row[4], 0, MAX_RATE_STORED) || !inRange(row[5], 0, MAX_SOLD_STORED))) return false;
    if (rates === false && (row[4] !== -1 || row[5] !== -1)) return false;
  }
  return true;
}

/** What the page is told when the state cannot be saved: without it "at most once per update" cannot be kept. */
export const TSM_UNWRITABLE = "The helper's data folder cannot be written, so no price file is fetched.";

export class TsmData {
  private deps: TsmDeps;
  private state: { v: 1; files: Record<string, FileState> } | null = null;
  private cache = new Map<string, RealmData | RegionData | null>();
  private chain: Promise<unknown> = Promise.resolve();

  constructor(deps: TsmDeps) {
    this.deps = deps;
  }

  private nowSec(): number {
    return Math.floor((this.deps.now ?? Date.now)() / 1000);
  }

  /** True when the player has picked a region and a realm type. */
  enabled(): boolean {
    return TSM_REGIONS.includes(this.deps.cfg.tsmRegion) && TSM_REALMS.includes(this.deps.cfg.tsmRealm);
  }

  private stateFile(): string {
    return path.join(this.deps.cfg.dataDir, "tsm-state.json");
  }

  private dataFile(key: string): string {
    return path.join(this.deps.cfg.dataDir, "tsm", key.replace(/\//g, "-") + ".json");
  }

  private loadState(): { v: 1; files: Record<string, FileState> } {
    if (this.state) return this.state;
    const st = { v: 1 as const, files: {} as Record<string, FileState> };
    try {
      const raw = JSON.parse(fs.readFileSync(this.stateFile(), "utf8")) as { v?: unknown; files?: unknown };
      if (raw.v === 1 && isObj(raw.files)) {
        for (const [key, f] of Object.entries(raw.files)) {
          if (!KEY_PATTERN.test(key) || !isObj(f)) continue;
          const out: FileState = {};
          for (const k of ["checkedAt", "nextAt", "fetchedAt", "updatedAt", "items", "bad", "failures"] as const) if (isCount(f[k])) out[k] = f[k] as number;
          if (typeof f.etag === "string" && ETAG_PATTERN.test(f.etag)) out.etag = f.etag;
          if (typeof f.lastModified === "string" && HTTP_DATE_PATTERN.test(f.lastModified)) out.lastModified = f.lastModified;
          if (typeof f.error === "string" && f.error.length <= 300) out.error = f.error;
          st.files[key] = out;
        }
      }
    } catch {
      // no state yet
    }
    this.state = st;
    return st;
  }

  private saveState(): void {
    const file = this.stateFile();
    fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
    const tmp = writeFresh(file, JSON.stringify(this.loadState()), { mode: 0o600 });
    try {
      fs.renameSync(tmp, file);
    } catch (e) {
      fs.rmSync(tmp, { force: true });
      throw e;
    }
  }

  /**
   * The parsed file held for `ref`, or null. A file that is not what this module wrote counts as absent: the wrong
   * kind, a row of another shape, ids out of order, a value outside the range the parser allows, or a date that is 0
   * or more than a day ahead of the clock. Only the fields this module knows are taken from it.
   */
  data(ref: FileRef): RealmData | RegionData | null {
    const key = fileKey(ref);
    let out: RealmData | RegionData | null = null;
    if (this.cache.has(key)) {
      out = this.cache.get(key) ?? null;
    } else {
      try {
        const raw = JSON.parse(fs.readFileSync(this.dataFile(key), "utf8")) as Record<string, unknown>;
        if (isObj(raw) && raw.v === 1 && isCount(raw.updatedAt) && raw.updatedAt >= 1 && isCount(raw.bad)) {
          const { updatedAt, bad, items } = raw;
          if (isRegionRef(ref)) {
            if (raw.kind === "region" && typeof raw.rates === "boolean" && validRows(items, raw.rates)) out = { v: 1, kind: "region", updatedAt, bad, rates: raw.rates, items };
          } else if (raw.kind === "realm" && validRows(items, null)) {
            out = { v: 1, kind: "realm", updatedAt, bad, items };
          }
        }
      } catch {
        out = null;
      }
      this.cache.set(key, out);
    }
    return out !== null && out.updatedAt <= this.nowSec() + TSM_LIMITS.futureSec ? out : null;
  }

  /** When the stored file of `key` was written (epoch seconds), or null. */
  private dataTime(key: string): number | null {
    try {
      return Math.floor(fs.statSync(this.dataFile(key)).mtimeMs / 1000);
    } catch {
      return null;
    }
  }

  /**
   * The state of a file as the rules read it, or null when the file was never asked for and is not held. A time
   * ahead of the clock counts as now (`moved` then: the caller saves it, so the time stands still). Without a time
   * of the last answer (no state file, an unreadable one, a hand-edited one) while its data is held, the data file's
   * own time counts as the last fetch, so a lost state file does not make the helper download again.
   */
  private record(ref: FileRef): { cur: FileState; moved: boolean } | null {
    const key = fileKey(ref);
    const now = this.nowSec();
    const known = this.loadState().files[key];
    const cur: FileState = { ...(known ?? {}) };
    if (cur.checkedAt === undefined && this.data(ref) !== null) {
      const at = cur.fetchedAt ?? this.dataTime(key);
      if (at !== null) {
        cur.checkedAt = at;
        cur.fetchedAt = cur.fetchedAt ?? at;
      }
    }
    if (known === undefined && cur.checkedAt === undefined) return null;
    let moved = false;
    for (const k of ["checkedAt", "fetchedAt"] as const) {
      if (cur[k] !== undefined && (cur[k] as number) > now) {
        cur[k] = now;
        moved = true;
      }
    }
    return { cur, moved };
  }

  private store(key: string, data: RealmData | RegionData): void {
    const file = this.dataFile(key);
    fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
    const tmp = writeFresh(file, JSON.stringify(data), { mode: 0o600 });
    try {
      fs.renameSync(tmp, file);
    } catch (e) {
      fs.rmSync(tmp, { force: true });
      throw e;
    }
    this.cache.set(key, data);
  }

  /** The files to hold for these factions (`horde`, `alliance`) under the settings in force: at most three. */
  wanted(factions: readonly string[]): FileRef[] {
    if (!this.enabled()) return [];
    const { tsmRegion: region, tsmRealm: realm } = this.deps.cfg;
    const refs: FileRef[] = TSM_FACTIONS.filter((f) => factions.includes(f)).map((faction) => ({ region, realm, faction }));
    if (refs.length > 0) refs.push({ region, realm: null, faction: null });
    return refs;
  }

  /**
   * Asks for every wanted file that is due. Never throws: a failure is recorded and shown on the page, and the data
   * held stays. Calls run one after another.
   */
  refresh(factions: readonly string[]): Promise<RefreshResult[]> {
    const job = this.chain.then(async () => {
      const results: RefreshResult[] = [];
      for (const ref of this.wanted(factions)) results.push(await this.fetchOne(ref));
      if (results.some((r) => r.result === "fresh")) {
        try {
          await this.deps.onData?.();
        } catch {
          // the writer reports its own failures
        }
      }
      return results;
    });
    this.chain = job.catch(() => undefined);
    return job;
  }

  private async fetchOne(ref: FileRef): Promise<RefreshResult> {
    const key = fileKey(ref);
    const st = this.loadState();
    const now = this.nowSec();
    const base = isRegionRef(ref) ? TSM_LIMITS.regionIntervalSec : TSM_LIMITS.realmIntervalSec;
    const read = this.record(ref);
    const cur: FileState = read ? read.cur : {};
    let moved = read !== null && read.moved;
    // Not before `nextAt`, and not within the interval of the last answer whatever `nextAt` says (a state file edited
    // by hand). Never later than 48 hours from now: a time further ahead comes from a clock that was wrong. Times
    // that were brought back are saved, so the wait ends.
    let due = Math.max(cur.nextAt ?? 0, cur.checkedAt !== undefined ? cur.checkedAt + base : 0);
    if (due > now + TSM_LIMITS.maxAgeCapSec) {
      due = now + TSM_LIMITS.maxAgeCapSec;
      cur.nextAt = due;
      moved = true;
    }
    if (moved) {
      st.files[key] = { ...cur };
      try {
        this.saveState();
      } catch {
        // kept in memory; nothing is asked for before the state can be saved
      }
    }
    if (now < due) return { key, result: "not_due" };

    const done = (next: FileState, result: RefreshResult["result"]): RefreshResult => {
      st.files[key] = next;
      try {
        this.saveState();
      } catch {
        // the state then lives in memory until the next save works
      }
      return { key, result, ...(next.error ? { error: next.error } : {}) };
    };
    const failed = (error: string): RefreshResult => {
      const failures = (cur.failures ?? 0) + 1;
      const wait = Math.min(TSM_LIMITS.failureMaxSec, TSM_LIMITS.failureWaitSec * 2 ** Math.min(failures - 1, 10));
      return done({ ...cur, failures, error, nextAt: now + wait }, "failed");
    };

    let url: string;
    try {
      url = tsmUrl(ref);
    } catch (e) {
      return failed((e as Error).message);
    }
    const p = prepare(this.deps.redact, { url, method: "GET", body: null });
    if (p.url !== url) return failed("The request was not sent: its address held private data.");
    // The state is saved before the request, with the earliest time of a next try. When that fails nothing is asked
    // for: a helper that cannot remember its last request would make it again after every start.
    st.files[key] = { ...cur, nextAt: now + TSM_LIMITS.failureWaitSec };
    try {
      this.saveState();
    } catch {
      st.files[key] = { ...cur, error: TSM_UNWRITABLE };
      return { key, result: "failed", error: TSM_UNWRITABLE };
    }
    const held = this.data(ref) !== null;
    const headers: Record<string, string> = { Accept: "text/csv", "User-Agent": TSM_USER_AGENT };
    // every request after the first asks only for a newer file
    if (held && cur.etag) headers["If-None-Match"] = cur.etag;
    if (held && cur.lastModified) headers["If-Modified-Since"] = cur.lastModified;
    const conditional = headers["If-None-Match"] !== undefined || headers["If-Modified-Since"] !== undefined;

    const started = Date.now();
    const signal = AbortSignal.timeout(TSM_LIMITS.timeoutMs);
    const log = (status: number | null, received?: number): void => {
      this.deps.log?.({ ...p.record, status, durationMs: Date.now() - started, ...(received !== undefined ? { received } : {}) });
    };
    let res: Response;
    try {
      res = await raceAbort(this.deps.fetch(url, { method: "GET", redirect: "manual", credentials: "omit", signal, headers }), signal);
    } catch (e) {
      log(null);
      const name = (e as { name?: string }).name;
      return failed(name === "TimeoutError" || name === "AbortError" ? "TradeSkillMaster did not answer in time." : "TradeSkillMaster could not be reached.");
    }
    const interval = Math.max(base, Math.min(maxAge(res), TSM_LIMITS.maxAgeCapSec));

    if (res.status === 304 && conditional) {
      discard(res);
      log(304, 0);
      const { error: _e, failures: _f, ...rest } = cur;
      return done({ ...rest, checkedAt: now, nextAt: now + interval }, "unchanged");
    }
    if (res.status !== 200) {
      discard(res);
      log(res.status);
      // a redirect is never followed: the address is fixed
      if (res.status >= 300 && res.status < 400) return failed(`TradeSkillMaster sent the helper to another address, which it does not follow (HTTP ${res.status}).`);
      return failed(`TradeSkillMaster answered with an error (HTTP ${res.status}).`);
    }

    // an answer: whatever is in it, the file is not asked for again before the interval is over
    const refused = (error: string): RefreshResult => {
      const { failures: _f, ...rest } = cur;
      return done({ ...rest, checkedAt: now, nextAt: now + interval, error }, "refused");
    };
    let body: { text: string; bytes: number } | null;
    try {
      body = await raceAbort(readCapped(res, TSM_LIMITS.maxBytes), signal);
    } catch {
      log(200);
      return failed("TradeSkillMaster's answer was cut off.");
    }
    if (body === null) {
      log(200);
      return refused("The file is larger than 16 MB and was not read.");
    }
    log(200, body.bytes);
    let data: RealmData | RegionData;
    try {
      data = isRegionRef(ref) ? parseRegionCsv(body.text, now) : parseRealmCsv(body.text, now);
    } catch (e) {
      return refused(e instanceof TsmError ? e.message : "The file could not be read.");
    }
    try {
      this.store(key, data);
    } catch (e) {
      return failed(`The price file could not be saved (${(e as NodeJS.ErrnoException).code ?? "error"}).`);
    }
    const etag = res.headers.get("etag");
    const lastModified = res.headers.get("last-modified");
    const next: FileState = { checkedAt: now, fetchedAt: now, nextAt: now + interval, updatedAt: data.updatedAt, items: data.items.length, bad: data.bad };
    if (etag !== null && ETAG_PATTERN.test(etag)) next.etag = etag;
    if (lastModified !== null && HTTP_DATE_PATTERN.test(lastModified)) next.lastModified = lastModified;
    if (data.kind === "region" && !data.rates) next.error = "TradeSkillMaster's sale figures no longer fit the format this helper knows, so they are left out. The prices are used.";
    return done(next, "fresh");
  }

  /** What the settings page shows per file: the files of the settings in force that were asked for at least once or are held. */
  status(): FileStatus[] {
    if (!this.enabled()) return [];
    const { tsmRegion: region, tsmRealm: realm } = this.deps.cfg;
    const refs: FileRef[] = [...TSM_FACTIONS.map((faction) => ({ region, realm, faction })), { region, realm: null, faction: null }];
    const out: FileStatus[] = [];
    for (const ref of refs) {
      const f = this.record(ref)?.cur;
      if (!f) continue;
      const held = this.data(ref);
      out.push({
        file: ref.faction ? `${region}, ${realm}, ${FACTION_NAME[ref.faction]}` : `${region}, region`,
        kind: ref.faction ? "realm" : "region",
        checkedAt: f.checkedAt ?? null,
        fetchedAt: held ? f.fetchedAt ?? null : null,
        updatedAt: held ? held.updatedAt : null,
        items: held ? held.items.length : null,
        error: f.error ?? null,
      });
    }
    return out;
  }

  /** The files held for a faction (`Horde`, `Alliance`) under the settings in force, or null when the feature is off. */
  filesFor(faction: string): PublicFiles | null {
    if (!this.enabled()) return null;
    const f = faction.toLowerCase();
    if (!TSM_FACTIONS.includes(f)) return null;
    const { tsmRegion: region, tsmRealm: realm } = this.deps.cfg;
    return {
      region,
      realm,
      faction: FACTION_NAME[f],
      realmData: this.data({ region, realm, faction: f }) as RealmData | null,
      regionData: this.data({ region, realm: null, faction: null }) as RegionData | null,
    };
  }

  /** The price book of a question with the public prices of the snapshot's faction added (see `mergePublic`). */
  book(snapshot: Record<string, unknown> | null | undefined, book: Record<string, unknown> | null | undefined): Record<string, unknown> | null {
    const given = book ?? null;
    const ch = snapshot && isObj(snapshot.character) ? snapshot.character : null;
    if (!ch || typeof ch.faction !== "string") return given;
    const files = this.filesFor(ch.faction);
    if (!files) return given;
    return mergePublic(given, files, this.nowSec(), typeof ch.realm === "string" ? ch.realm : undefined);
  }
}
