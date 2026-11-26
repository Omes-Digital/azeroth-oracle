// SavedVariables reader (contract 8, 12.7). Lua data is parsed as text by a strict parser of our own; nothing
// from the file is ever executed. Only `AzerothOracleDB.snapshots`, `.prices` and `.pending` are used.

import * as fs from "node:fs";
import * as path from "node:path";
import { CodecError, decode } from "./codec.ts";
import { codePointLength, decodeUtf8, setOwn } from "./json.ts";
import { platformInfo, realFs, savedVariablesFiles } from "./platform.ts";
import type { FsLike, PlatformInfo } from "./platform.ts";
import { validate } from "./schema.ts";
import { threadOf } from "./thread.ts";
import type { Turn } from "./thread.ts";

export const MAX_FILE_BYTES = 64 * 1024 * 1024;
const MAX_DEPTH = 200;

export class LuaParseError extends Error {
  code: "too_large" | "partial" | "syntax" | "utf8" | "unsupported" | "depth";
  offset: number;
  constructor(code: LuaParseError["code"], message: string, offset: number) {
    super(message);
    this.name = "LuaParseError";
    this.code = code;
    this.offset = offset;
  }
}

// The parser works on a latin1 view of the bytes (one char per byte); string contents are collected as bytes and
// validated as UTF-8 afterwards.

class LuaParser {
  s: string;
  i = 0;
  constructor(latin1: string) {
    this.s = latin1;
  }

  fail(code: LuaParseError["code"], message: string): never {
    throw new LuaParseError(code, message, this.i);
  }

  /** Skips whitespace and `--` line comments; long comments are not supported. */
  skip(): void {
    const s = this.s;
    for (;;) {
      const c = s.charCodeAt(this.i);
      if (c === 0x20 || c === 0x09 || c === 0x0a || c === 0x0d) {
        this.i++;
      } else if (c === 0x2d && s.charCodeAt(this.i + 1) === 0x2d) {
        if (s.charCodeAt(this.i + 2) === 0x5b && /^\[=*\[/.test(s.slice(this.i + 2, this.i + 40))) {
          this.fail("unsupported", "long comments are not supported");
        }
        while (this.i < s.length && s.charCodeAt(this.i) !== 0x0a && s.charCodeAt(this.i) !== 0x0d) this.i++;
      } else {
        return;
      }
    }
  }

  atEnd(): boolean {
    return this.i >= this.s.length;
  }

  file(): Record<string, unknown> {
    const out: Record<string, unknown> = {};
    this.skip();
    while (!this.atEnd()) {
      const m = /^[A-Za-z_][A-Za-z0-9_]*/.exec(this.s.slice(this.i, this.i + 200));
      if (!m) this.fail("syntax", "expected a variable name");
      this.i += m[0].length;
      this.skip();
      if (this.atEnd()) this.fail("partial", "the file ends after a name");
      if (this.s[this.i] !== "=" || this.s[this.i + 1] === "=") this.fail("syntax", "expected '='");
      this.i++;
      const v = this.value(1);
      if (v === undefined) delete out[m[0]];
      else setOwn(out, m[0], v);
      this.skip();
    }
    return out;
  }

  value(depth: number): unknown {
    if (depth > MAX_DEPTH) this.fail("depth", "tables nested too deeply");
    this.skip();
    if (this.atEnd()) this.fail("partial", "the file ends where a value should be");
    const s = this.s;
    const c = s[this.i];
    if (c === "{") return this.table(depth);
    if (c === '"') return this.string();
    if (c === "-" || (c >= "0" && c <= "9")) return this.number();
    if (/[A-Za-z_]/.test(c)) {
      const m = /^[A-Za-z_][A-Za-z0-9_]*/.exec(s.slice(this.i, this.i + 200))!;
      if (m[0] === "true") return (this.i += 4), true;
      if (m[0] === "false") return (this.i += 5), false;
      if (m[0] === "nil") return (this.i += 3), undefined;
      this.fail("unsupported", "identifiers and calls are not allowed");
    }
    if (c === "[" && /^\[=*\[/.test(s.slice(this.i, this.i + 40))) this.fail("unsupported", "long strings are not supported");
    if (c === "'") this.fail("unsupported", "single-quoted strings are not supported");
    this.fail("syntax", "unexpected character");
  }

  number(): number {
    const m = /^-?(?:0[xX][0-9a-fA-F]+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)/.exec(this.s.slice(this.i, this.i + 400));
    if (!m) this.fail("syntax", "bad number");
    const after = this.s.charCodeAt(this.i + m[0].length);
    if (/[A-Za-z0-9_.]/.test(String.fromCharCode(after || 0x20))) this.fail("syntax", "bad number");
    this.i += m[0].length;
    const neg = m[0].startsWith("-");
    const body = neg ? m[0].slice(1) : m[0];
    const n = /^0[xX]/.test(body) ? parseInt(body.slice(2), 16) : Number(body);
    if (!Number.isFinite(n)) this.fail("syntax", "number out of range");
    return neg ? -n : n;
  }

  string(): string {
    const s = this.s;
    const bytes: number[] = [];
    this.i++; // opening quote
    for (;;) {
      if (this.i >= s.length) this.fail("partial", "unterminated string");
      const c = s.charCodeAt(this.i);
      if (c === 0x22) {
        this.i++;
        break;
      }
      if (c === 0x0a || c === 0x0d) this.fail("partial", "unterminated string");
      if (c !== 0x5c) {
        bytes.push(c);
        this.i++;
        continue;
      }
      const e = s[this.i + 1];
      if (e === undefined) this.fail("partial", "unterminated string");
      this.i += 2;
      switch (e) {
        case "\\": bytes.push(0x5c); break;
        case '"': bytes.push(0x22); break;
        case "n": bytes.push(0x0a); break;
        case "r": bytes.push(0x0d); break;
        case "t": bytes.push(0x09); break;
        case "a": bytes.push(0x07); break;
        case "b": bytes.push(0x08); break;
        case "f": bytes.push(0x0c); break;
        case "v": bytes.push(0x0b); break;
        case "\n":
          bytes.push(0x0a);
          if (s[this.i] === "\r") this.i++;
          break;
        case "\r":
          bytes.push(0x0a);
          if (s[this.i] === "\n") this.i++;
          break;
        default: {
          if (e >= "0" && e <= "9") {
            let digits = e;
            while (digits.length < 3 && s[this.i] >= "0" && s[this.i] <= "9") digits += s[this.i++];
            const n = Number(digits);
            if (n > 255) this.fail("syntax", "decimal escape over 255");
            bytes.push(n);
          } else {
            this.fail("syntax", "unsupported escape");
          }
        }
      }
    }
    const text = decodeUtf8(Uint8Array.from(bytes));
    if (text === null) this.fail("utf8", "string is not valid UTF-8");
    return text;
  }

  table(depth: number): unknown {
    this.i++; // {
    const entries = new Map<string, unknown>();
    let positional = 0;
    let onlyInts = true;
    for (;;) {
      this.skip();
      if (this.atEnd()) this.fail("partial", "unterminated table");
      if (this.s[this.i] === "}") {
        this.i++;
        break;
      }
      let key: string;
      if (this.s[this.i] === "[" && this.s[this.i + 1] !== "[" && this.s[this.i + 1] !== "=") {
        this.i++;
        this.skip();
        const k = this.s[this.i] === '"' ? this.string() : this.s[this.i] === "-" || (this.s[this.i] >= "0" && this.s[this.i] <= "9") ? this.number() : this.fail("syntax", "bad table key");
        this.skip();
        if (this.atEnd()) this.fail("partial", "unterminated table");
        if (this.s[this.i] !== "]") this.fail("syntax", "expected ']'");
        this.i++;
        this.skip();
        if (this.atEnd()) this.fail("partial", "unterminated table");
        if (this.s[this.i] !== "=" || this.s[this.i + 1] === "=") this.fail("syntax", "expected '='");
        this.i++;
        if (typeof k === "number") {
          key = String(k);
        } else {
          key = k;
          onlyInts = false;
        }
        const v = this.value(depth + 1);
        if (v === undefined) entries.delete(key);
        else entries.set(key, v);
      } else {
        positional++;
        key = String(positional);
        const v = this.value(depth + 1);
        if (v === undefined) entries.delete(key);
        else entries.set(key, v);
      }
      this.skip();
      if (this.atEnd()) this.fail("partial", "unterminated table");
      const sep = this.s[this.i];
      if (sep === ",") this.i++;
      else if (sep !== "}") this.fail("syntax", "expected ',' or '}'");
    }
    // 1..n integer keys only: an array
    if (onlyInts && entries.size > 0) {
      const keys = [...entries.keys()].map(Number);
      const max = Math.max(...keys);
      if (keys.every((k) => Number.isInteger(k) && k >= 1) && max === entries.size) {
        const arr: unknown[] = new Array(max);
        for (const [k, v] of entries) arr[Number(k) - 1] = v;
        return arr;
      }
    }
    const obj: Record<string, unknown> = {};
    for (const [k, v] of entries) setOwn(obj, k, v);
    return obj;
  }
}

/** Parses `Name = <value>` statements. Strict: throws `LuaParseError` on anything outside the accepted subset. */
export function parseLuaFile(text: string | Uint8Array): Record<string, unknown> {
  let bytes = typeof text === "string" ? Buffer.from(text, "utf8") : Buffer.from(text);
  if (bytes.length > MAX_FILE_BYTES) throw new LuaParseError("too_large", "the file is over 64 MB", 0);
  if (bytes.length >= 3 && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf) bytes = bytes.subarray(3);
  return new LuaParser(bytes.toString("latin1")).file();
}

// ---------------------------------------------------------------------------------------------
// entries

export interface SnapshotEntry {
  key: string;
  savedAt: number;
  text: string;
  payload: Record<string, unknown>;
}
export interface PricesEntry {
  key: string;
  at: number;
  text: string;
  payload: Record<string, unknown>;
}
export interface PendingRecord {
  id: string;
  text: string;
  askedAt: number;
  key: string;
  snapshotText: string;
  snapshot: Record<string, unknown>;
  /** The snapshot failed only on fields this helper does not know (a newer addon): `snapshot` is empty, the answer says to update the helper. */
  newer?: boolean;
  /** The earlier turns of the topic (9.8), the newest four; absent when there are none or they did not validate. */
  thread?: Turn[];
  /** Index of the SavedVariables file it came from. Internal: never logged or sent. */
  fileIndex: number;
}
export interface Entries {
  snapshots: Record<string, SnapshotEntry>;
  prices: Record<string, PricesEntry>;
  /** One validated record per account file that holds one (12.7). */
  pending: PendingRecord[];
  /** The kinds of entry ("prices", "snapshot") that were skipped because a newer addon wrote them; absent when none. */
  newer?: string[];
  /** The keys of those entries, per kind, that no file holds a readable entry for; absent when there are none. */
  newerKeys?: { snapshots: string[]; prices: string[] };
}

export interface ReadOptions {
  /** Where skipped entries are reported (a reason, never a path). Default: stderr. */
  log?: (reason: string) => void;
  fileIndex?: number;
}

const defaultLog = (reason: string): void => {
  process.stderr.write(`savedvars: ${reason}\n`);
};

function isObj(v: unknown): v is Record<string, unknown> {
  return v !== null && typeof v === "object" && !Array.isArray(v);
}

export function entriesFromDb(db: unknown, opts: ReadOptions = {}): Entries {
  const log = opts.log ?? defaultLog;
  const out: Entries = { snapshots: {}, prices: {}, pending: [] };
  const newer = new Set<string>();
  const newerKeys = { snapshots: [] as string[], prices: [] as string[] };
  if (!isObj(db)) {
    log("AzerothOracleDB is not a table");
    return out;
  }
  if (isObj(db.snapshots)) {
    for (const key of Object.keys(db.snapshots).sort()) {
      const text = db.snapshots[key];
      try {
        if (typeof text !== "string") throw new Error("not text");
        const { payload } = decode(text, "snap");
        const p = payload as Record<string, unknown>;
        out.snapshots[key] = { key, savedAt: p.savedAt as number, text, payload: p };
      } catch (e) {
        if (e instanceof CodecError && e.newer) {
          newer.add("snapshot");
          newerKeys.snapshots.push(key);
        }
        log(`skipped a snapshot entry: ${skipReason(e)}`);
      }
    }
  }
  if (isObj(db.prices)) {
    for (const key of Object.keys(db.prices).sort()) {
      const text = db.prices[key];
      try {
        if (typeof text !== "string") throw new Error("not text");
        const { payload } = decode(text, "prices");
        const p = payload as Record<string, unknown>;
        out.prices[key] = { key, at: p.at as number, text, payload: p };
      } catch (e) {
        if (e instanceof CodecError && e.newer) {
          newer.add("prices");
          newerKeys.prices.push(key);
        }
        log(`skipped a price book entry: ${skipReason(e)}`);
      }
    }
  }
  if (db.pending !== undefined) {
    const rec = pendingFrom(db.pending, opts.fileIndex ?? 0, log);
    if (rec) out.pending.push(rec);
  }
  if (newer.size > 0) out.newer = [...newer].sort();
  if (newerKeys.snapshots.length + newerKeys.prices.length > 0) out.newerKeys = newerKeys;
  return out;
}

const skipReason = (e: unknown): string => (e instanceof CodecError && e.newer ? "newer addon" : ((e as { code?: string }).code ?? "unreadable"));

function pendingFrom(v: unknown, fileIndex: number, log: (r: string) => void): PendingRecord | null {
  if (!isObj(v)) {
    log("skipped a pending question: not a table");
    return null;
  }
  const { id, text, askedAt, key, snapshot } = v;
  if (typeof id !== "string" || !/^q[0-9]{10}-[0-9]{1,6}$/.test(id)) {
    log("skipped a pending question: bad id");
    return null;
  }
  const len = typeof text === "string" ? codePointLength(text) : null;
  if (typeof text !== "string" || len === null || len < 1 || len > 500) {
    log("skipped a pending question: bad text");
    return null;
  }
  if (typeof askedAt !== "number" || !Number.isInteger(askedAt) || askedAt < 0) {
    log("skipped a pending question: bad askedAt");
    return null;
  }
  if (typeof key !== "string") {
    log("skipped a pending question: bad key");
    return null;
  }
  if (typeof snapshot !== "string") {
    log("skipped a pending question: no snapshot");
    return null;
  }
  let thread: Turn[] | undefined;
  try {
    thread = threadOf(v.thread);
  } catch {
    log("a pending question's thread is not valid: asked without it");
  }
  const withThread = thread ? { thread } : {};
  try {
    const dec = decode(snapshot, "snap");
    if (validate("snapshot", dec.payload).length > 0) throw new Error("schema");
    return { id, text, askedAt, key, snapshotText: snapshot, snapshot: dec.payload as Record<string, unknown>, fileIndex, ...withThread };
  } catch (e) {
    if (e instanceof CodecError && e.newer) {
      // not skipped: the player waits for an answer, and gets one that says to update the helper
      log("a pending question has a snapshot from a newer addon");
      return { id, text, askedAt, key, snapshotText: snapshot, snapshot: {}, newer: true, fileIndex, ...withThread };
    }
    log(`skipped a pending question: snapshot ${(e as { code?: string }).code ?? "unreadable"}`);
    return null;
  }
}

/** Reads one SavedVariables file. Throws `LuaParseError` (or an fs error) so the caller keeps its last good result. */
export function readEntries(file: string, opts: ReadOptions = {}): Entries {
  const size = fs.statSync(file).size;
  if (size > MAX_FILE_BYTES) throw new LuaParseError("too_large", "the file is over 64 MB", 0);
  const parsed = parseLuaFile(fs.readFileSync(file));
  if (!Object.hasOwn(parsed, "AzerothOracleDB")) {
    (opts.log ?? defaultLog)("the file has no AzerothOracleDB");
    return { snapshots: {}, prices: {}, pending: [] };
  }
  return entriesFromDb(parsed.AzerothOracleDB, opts);
}

/** Across accounts the snapshot with the highest `savedAt` per key wins (and the newest price book per key). */
export function mergeEntries(list: Entries[]): Entries {
  const out: Entries = { snapshots: {}, prices: {}, pending: [] };
  const newer = new Set<string>();
  const newerSnapshots = new Set<string>();
  const newerPrices = new Set<string>();
  for (const e of list) {
    for (const [k, s] of Object.entries(e.snapshots)) {
      const cur = out.snapshots[k];
      if (!cur || s.savedAt > cur.savedAt) out.snapshots[k] = s;
    }
    for (const [k, s] of Object.entries(e.prices)) {
      const cur = out.prices[k];
      if (!cur || s.at > cur.at) out.prices[k] = s;
    }
    out.pending.push(...e.pending);
    for (const kind of e.newer ?? []) newer.add(kind);
    for (const k of e.newerKeys?.snapshots ?? []) newerSnapshots.add(k);
    for (const k of e.newerKeys?.prices ?? []) newerPrices.add(k);
  }
  if (newer.size > 0) out.newer = [...newer].sort();
  if (newerSnapshots.size + newerPrices.size > 0) {
    // another account's file may hold the same key in a form this helper reads
    out.newerKeys = {
      snapshots: [...newerSnapshots].filter((k) => !Object.hasOwn(out.snapshots, k)).sort(),
      prices: [...newerPrices].filter((k) => !Object.hasOwn(out.prices, k)).sort(),
    };
  }
  return out;
}

export interface WatchOptions {
  debounceMs?: number;
  pollMs?: number;
  platform?: PlatformInfo;
  fs?: FsLike;
  log?: (reason: string) => void;
}

/**
 * Watches every SavedVariables folder found under `wowDir`. `onChange` receives the merged entries once at start
 * and after each change. A file that fails to parse (a write in progress) keeps its last good entries and is read
 * again at the next event or poll: its signature is recorded only after a good parse.
 */
export function watch(wowDir: string, onChange: (e: Entries) => void, opts: WatchOptions = {}): () => void {
  const debounceMs = opts.debounceMs ?? 500;
  const pollMs = opts.pollMs ?? 5000;
  const p = opts.platform ?? platformInfo();
  const vfs = opts.fs ?? realFs;
  const log = opts.log ?? defaultLog;
  const good = new Map<string, { sig: string; entries: Entries }>();
  const watchers = new Map<string, fs.FSWatcher>();
  let timer: ReturnType<typeof setTimeout> | null = null;
  let stopped = false;

  const signature = (file: string): string | null => {
    try {
      const st = fs.statSync(file);
      return `${st.mtimeMs}:${st.size}`;
    } catch {
      return null;
    }
  };

  const rescan = (force: boolean): void => {
    if (stopped) return;
    const files = savedVariablesFiles(wowDir, p, vfs);
    let changed = force;
    for (const f of [...good.keys()]) {
      if (!files.includes(f)) {
        good.delete(f);
        changed = true;
      }
    }
    files.forEach((file, index) => {
      const sig = signature(file);
      if (sig === null) return;
      const prev = good.get(file);
      if (prev && prev.sig === sig) return;
      try {
        const entries = readEntries(file, { log, fileIndex: index });
        good.set(file, { sig, entries });
        changed = true;
      } catch (e) {
        log(`kept the last good result: ${(e as { code?: string }).code ?? "unreadable file"}`);
      }
    });
    // watch each SavedVariables folder (directories appear later when a character first logs out)
    for (const file of files) {
      const dir = path.dirname(file);
      if (watchers.has(dir)) continue;
      try {
        // The folder's real, long-form path: on Windows, libuv aborts the whole process when a folder watched under
        // an 8.3 short name (C:\Users\RUNNER~1\...) reports a change, because it expands the changed file to its long
        // name and asserts the folder is a prefix of it.
        const w = fs.watch(fs.realpathSync.native(dir), () => schedule());
        w.on("error", () => {
          w.close();
          watchers.delete(dir);
        });
        watchers.set(dir, w);
      } catch {
        // the poll covers it
      }
    }
    if (changed) {
      const ordered = files.filter((f) => good.has(f)).map((f, index) => {
        const e = good.get(f)!.entries;
        return { ...e, pending: e.pending.map((r) => ({ ...r, fileIndex: index })) };
      });
      onChange(mergeEntries(ordered));
    }
  };

  const schedule = (): void => {
    if (stopped) return;
    if (timer) clearTimeout(timer);
    timer = setTimeout(() => {
      timer = null;
      rescan(false);
    }, debounceMs);
  };

  const poll = setInterval(() => rescan(false), pollMs);
  poll.unref();
  rescan(true);

  return () => {
    stopped = true;
    clearInterval(poll);
    if (timer) clearTimeout(timer);
    for (const w of watchers.values()) w.close();
    watchers.clear();
  };
}
