// The local HTTP server (contract 12.2). It binds 127.0.0.1 only and spends the user's money, so:
//   - every request must carry a Host of `127.0.0.1:<port>` or `localhost:<port>` (DNS rebinding) and, when it has an
//     Origin, the page's own origin (cross-site requests);
//   - every `/api/*` request must carry the per-run token in `X-Oracle-Token`;
//   - bodies are limited to 2 MB and must be JSON;
//   - no CORS headers are ever sent, the page runs under a CSP that allows only this server's own files;
//   - nothing from a request (body, headers) is logged, and the API key is never part of any response.

import * as crypto from "node:crypto";
import * as fs from "node:fs";
import * as http from "node:http";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import { answer as runAnswer, dataBuild, withPublicPrices } from "./agent.ts";
import type { AgentDeps, AnswerResult, Question } from "./agent.ts";
import { ClipboardBridge, systemClipboard } from "./clipboard.ts";
import type { BridgeAnswer, ClipboardIo } from "./clipboard.ts";
import { decode, CodecError, NEWER_ADDON, NEWER_PRICES, NEWER_SAVED } from "./codec.ts";
import { isOpenRouter, loadKey, readDotenv } from "./config.ts";
import type { Config } from "./config.ts";
import { codePointLength } from "./json.ts";
import { ProviderError } from "./http.ts";
import { cardLine, errorAnswer, PendingQueue, pickPrices, pricesUnreadable } from "./inbox.ts";
import type { PendingView } from "./inbox.ts";
import { SpendError } from "./ledger.ts";
import { HostError, runTool as hostRunTool } from "./lua.ts";
import { loadModels, priceBounds, resolveModel, toolCapable } from "./models.ts";
import type { ModelInfo, ModelsDeps } from "./models.ts";
import { verifyKey } from "./openrouter.ts";
import { checkWowDir, platformInfo, wowDirCandidates } from "./platform.ts";
import type { PlatformInfo } from "./platform.ts";
import { priceFileNote } from "./pricefile.ts";
import { makeKeyScrubber } from "./redact.ts";
import { cardsToHtml, cardsToText } from "./render.ts";
import { clearKey, isValidKey, saveUserConfig, setKey, SettingsError, TSM_REALMS, TSM_REGIONS } from "./settings.ts";
import type { UserConfigPatch } from "./settings.ts";
import { seenFactions, TSM_CREDIT } from "./tsmdata.ts";
import { SOURCES, validate } from "./schema.ts";
import type { Entries, PricesEntry, SnapshotEntry } from "./savedvars.ts";
import { ThreadError, threadOf } from "./thread.ts";
import type { Turn } from "./thread.ts";

export const MAX_BODY_BYTES = 2 * 1024 * 1024;
const PENDING_ID = /^q[0-9]{10}-[0-9]{1,6}$/;
const STATIC_FILES: Record<string, { file: string; type: string }> = {
  "/app.js": { file: "app.js", type: "text/javascript; charset=utf-8" },
  "/app.css": { file: "app.css", type: "text/css; charset=utf-8" },
};
const CSP = [
  "default-src 'none'",
  "script-src 'self'",
  "style-src 'self'",
  "connect-src 'self'",
  "img-src 'self'",
  "base-uri 'none'",
  "form-action 'none'",
  "frame-ancestors 'none'",
].join("; ");

export interface ServerOptions {
  env?: Record<string, string | undefined>;
  platform?: PlatformInfo;
  now?: () => number;
  /** Pending questions from the game (12.7). */
  queue?: PendingQueue;
  /** The latest merged SavedVariables entries (from `savedvars.watch`). */
  getEntries?: () => Entries | null;
  /** Called after `wowDir` changed through the settings route, so the caller can restart its watcher. */
  onWowDir?: (dir: string) => void;
  /**
   * Called after the region or the realm type of the price files changed through the settings route (12.9), so the
   * caller can fetch what is due, or put the game's stub back when the feature was turned off. Not awaited.
   */
  onPriceFiles?: (change: { off: boolean }) => void | Promise<void>;
  /** Replaceable in tests. */
  answer?: (q: Question, deps: AgentDeps) => Promise<AnswerResult>;
  /** The clipboard of the clipboard bridge (12.10); default the system's, null for none. Replaceable in tests. */
  clipboard?: ClipboardIo | null;
  publicDir?: string;
}

export interface RunningServer {
  port: number;
  /** The per-run token. Held by the caller only for tests; main never prints it. */
  token: string;
  close(): Promise<void>;
}

class ApiError extends Error {
  status: number;
  code: string;
  field?: string;
  constructor(status: number, code: string, message: string, field?: string) {
    super(message);
    this.status = status;
    this.code = code;
    this.field = field;
  }
}

const isObj = (v: unknown): v is Record<string, unknown> => v !== null && typeof v === "object" && !Array.isArray(v);
const normRealm = (s: string): string => s.replace(/[^A-Za-z0-9]/g, "");

function snapshotKey(snapshot: Record<string, unknown>): string {
  const ch = (isObj(snapshot.character) ? snapshot.character : {}) as Record<string, unknown>;
  return `${normRealm(String(ch.realm ?? "Unknown"))}-${String(ch.name ?? "Unknown")}`;
}

/** The settings an environment variable overrides (12.3), by page field. */
const ENV_SETTINGS: Record<string, string> = {
  capEur: "ORACLE_CAP_EUR",
  usdToEur: "ORACLE_USD_TO_EUR",
  model: "ORACLE_MODEL",
  baseUrl: "ORACLE_BASE_URL",
  wowDir: "ORACLE_WOW_DIR",
};

export async function startServer(cfg: Config, deps: AgentDeps, opts: ServerOptions = {}): Promise<RunningServer> {
  const env = opts.env ?? process.env;
  const platform = opts.platform ?? platformInfo();
  const nowMs = (): number => (opts.now ?? deps.now ?? Date.now)();
  const token = crypto.randomBytes(24).toString("hex");
  const tokenDigest = crypto.createHash("sha256").update(token).digest();
  const publicDir = opts.publicDir ?? path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "public");
  const runAsk = opts.answer ?? runAnswer;
  const pastedSnapshots = new Map<string, SnapshotEntry>();
  const pastedPrices = new Map<string, PricesEntry>();
  let port = 0;

  const keyInfo = (): { key: string | null; source: "env" | "config" | "none" } => loadKey(cfg, env);
  const modelsDeps = (c: Pick<Config, "baseUrl"> = cfg): ModelsDeps => ({
    fetch: deps.fetch,
    redact: deps.redact,
    log: deps.log,
    cfg: { baseUrl: c.baseUrl, dataDir: cfg.dataDir, modelsCacheSec: cfg.modelsCacheSec, requestTimeoutMs: cfg.requestTimeoutMs },
    now: deps.now,
  });

  const snapshots = (): SnapshotEntry[] => {
    const merged = new Map<string, SnapshotEntry & { origin: string }>();
    for (const [k, s] of pastedSnapshots) merged.set(k, { ...s, origin: "paste" });
    const e = opts.getEntries?.() ?? null;
    if (e) for (const [k, s] of Object.entries(e.snapshots)) {
      const cur = merged.get(k);
      if (!cur || s.savedAt >= cur.savedAt) merged.set(k, { ...s, origin: "savedvars" });
    }
    return [...merged.values()];
  };
  const findSnapshot = (key: string): SnapshotEntry | null => snapshots().find((s) => s.key === key) ?? null;
  /** The characters whose saved snapshot a newer addon wrote, and for whom the helper has no snapshot it can read. */
  const newerSnapshotKeys = (): string[] => {
    const have = new Set(snapshots().map((s) => s.key));
    return (opts.getEntries?.()?.newerKeys?.snapshots ?? []).filter((k) => !have.has(k));
  };
  /** The snapshot of `key`. Without one the error says whether a newer addon wrote it or there is none. */
  const snapshotOf = (key: string, none: string): SnapshotEntry => {
    const snap = findSnapshot(key);
    if (snap) return snap;
    if (newerSnapshotKeys().includes(key)) throw new ApiError(409, "newer_addon", NEWER_SAVED, "key");
    throw new ApiError(404, "no_snapshot", none, "key");
  };
  /** Whether this character's price book is one a newer addon wrote, with no pasted book to use in its place. */
  const pricesNewer = (snapshot: Record<string, unknown> | null): boolean =>
    pricesUnreadable(opts.getEntries?.() ?? null, snapshot) && pickPrices({ prices: Object.fromEntries(pastedPrices) }, snapshot) === null;
  const pricesFor = (snapshot: Record<string, unknown> | null): PricesEntry | null => {
    const fromFiles = pickPrices(opts.getEntries?.() ?? null, snapshot);
    const fromPaste = pickPrices({ prices: Object.fromEntries(pastedPrices) }, snapshot);
    // a tie goes to the paste: a book that came with a question holds the saved one too (keepAskPrices)
    if (fromFiles && fromPaste) return fromPaste.at >= fromFiles.at ? fromPaste : fromFiles;
    return fromPaste ?? fromFiles;
  };

  // ---- responses -------------------------------------------------------------------------------

  const guard = (text: string): string => makeKeyScrubber(keyInfo().key)(text);
  const baseHeaders = (): Record<string, string> => ({
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "no-referrer",
    "X-Frame-Options": "DENY",
    "Cross-Origin-Resource-Policy": "same-origin",
    "Cache-Control": "no-store",
  });
  const sendJson = (res: http.ServerResponse, status: number, body: unknown): void => {
    const text = guard(JSON.stringify(body));
    res.writeHead(status, { ...baseHeaders(), "Content-Type": "application/json; charset=utf-8", "Content-Length": Buffer.byteLength(text) });
    res.end(text);
  };
  const sendError = (res: http.ServerResponse, status: number, code: string, message: string, field?: string): void =>
    sendJson(res, status, { error: { code, message, ...(field ? { field } : {}) } });
  const sendText = (res: http.ServerResponse, status: number, type: string, text: string, extra: Record<string, string> = {}): void => {
    res.writeHead(status, { ...baseHeaders(), ...extra, "Content-Type": type, "Content-Length": Buffer.byteLength(text) });
    res.end(text);
  };

  // ---- request body ----------------------------------------------------------------------------

  const readBody = (req: http.IncomingMessage, res: http.ServerResponse): Promise<Record<string, unknown> | null> =>
    new Promise((resolve) => {
      const declared = Number(req.headers["content-length"]);
      const tooBig = (): void => {
        res.setHeader("Connection", "close");
        sendError(res, 413, "too_large", "The request body is over 2 MB.");
        res.once("finish", () => req.destroy());
        resolve(null);
      };
      if (Number.isFinite(declared) && declared > MAX_BODY_BYTES) return tooBig();
      const chunks: Buffer[] = [];
      let size = 0;
      let done = false;
      req.on("data", (c: Buffer) => {
        if (done) return;
        size += c.length;
        if (size > MAX_BODY_BYTES) {
          done = true;
          tooBig();
          return;
        }
        chunks.push(c);
      });
      req.on("end", () => {
        if (done) return;
        done = true;
        const raw = Buffer.concat(chunks).toString("utf8");
        if (raw.trim() === "") return resolve({});
        try {
          const v = JSON.parse(raw) as unknown;
          if (!isObj(v)) throw new Error("not an object");
          resolve(v);
        } catch {
          sendError(res, 400, "bad_json", "The request body is not a JSON object.");
          resolve(null);
        }
      });
      req.on("error", () => {
        if (!done) {
          done = true;
          resolve(null);
        }
      });
    });

  // ---- shared pieces ---------------------------------------------------------------------------

  /**
   * Settings the environment (or the repo `.env`) sets: they win over the user config (12.3), so the page cannot change
   * them. Read at each request, the same way `loadConfig` merges them (an empty value sets nothing).
   */
  const envLocked = (): Record<string, string> => {
    const merged: Record<string, string | undefined> = { ...readDotenv(cfg.dotenvFile) };
    for (const k of Object.keys(env)) if (env[k] !== undefined && env[k] !== "") merged[k] = env[k];
    const out: Record<string, string> = {};
    for (const [field, name] of Object.entries(ENV_SETTINGS)) if ((merged[name] ?? "").trim() !== "") out[field] = name;
    return out;
  };

  /**
   * What the page shows of the price files: the credit, each file's state, the factions files are fetched for, and
   * `gameFile`: why the game's copy is not written (the addon folder inside a git checkout, a file too large), or null.
   */
  const priceFilesView = (): Record<string, unknown> => {
    let files: unknown[] = [];
    try {
      files = deps.tsm?.status() ?? [];
    } catch {
      files = [];
    }
    const entries = opts.getEntries?.() ?? null;
    const factions = seenFactions(entries, Math.floor(nowMs() / 1000));
    const gameFile = deps.tsm ? priceFileNote({ cfg, tsm: deps.tsm, platform }, entries ? factions : undefined) : null;
    return { credit: TSM_CREDIT, files, factions, gameFile };
  };

  const settingsView = (): Record<string, unknown> => {
    const k = keyInfo();
    const check = cfg.wowDir ? checkWowDir(cfg.wowDir, platform) : null;
    return {
      model: cfg.model,
      // the tracked default answer model (models.json), which the page marks as recommended
      recommendedModel: cfg.models.defaults.answer,
      parserModel: cfg.parserModel,
      webSearch: cfg.webSearch,
      capEur: cfg.capEur,
      usdToEur: cfg.usdToEur,
      baseUrl: cfg.baseUrl,
      wowDir: cfg.wowDir,
      wowDirOk: check?.ok === true,
      envLocked: Object.keys(envLocked()),
      wowDirCandidates: wowDirCandidates(platform),
      transportInbox: check?.ok === true && check.addonDir !== null,
      keyPresent: k.key !== null,
      keySource: k.source,
      // TradeSkillMaster's public price files (12.9): "" is off
      tsmRegion: cfg.tsmRegion,
      tsmRealm: cfg.tsmRealm,
      tsm: priceFilesView(),
      clipboardBridge: cfg.clipboardBridge,
      clipboardBridgeAvailable: bridge.view().available,
    };
  };

  const pendingItems = (): PendingView[] => opts.queue?.list() ?? [];

  const statusView = (): Record<string, unknown> => {
    const k = keyInfo();
    const wowOk = cfg.wowDir ? checkWowDir(cfg.wowDir, platform).ok : false;
    const now = nowMs();
    const list = snapshots().sort((a, b) => b.savedAt - a.savedAt);
    const rows = deps.ledger.rows();
    const last = rows.length > 0 ? rows[rows.length - 1] : null;
    const newerKeys = newerSnapshotKeys();
    return {
      dataBuild: list[0] ? dataBuild(list[0].payload) : null,
      keyPresent: k.key !== null,
      keySource: k.source,
      model: cfg.model,
      webSearch: cfg.webSearch,
      setupNeeded: k.key === null || !wowOk,
      ledger: {
        monthEur: deps.ledger.monthToDateEur(now),
        capEur: cfg.capEur,
        ...(last?.questionId ? { lastQuestionEur: deps.ledger.questionCostEur(last.questionId) } : {}),
      },
      snapshots: list.map((s) => ({
        key: s.key,
        savedAt: s.savedAt,
        ageSec: Math.max(0, Math.floor(now / 1000) - s.savedAt),
        origin: (s as SnapshotEntry & { origin?: string }).origin ?? "savedvars",
      })),
      pending: pendingItems(),
      bridge: bridge.view(),
      ...(newerKeys.length > 0 ? { newerAddon: { keys: newerKeys, message: NEWER_SAVED } } : {}),
    };
  };

  const toApiError = (e: unknown): ApiError => {
    if (e instanceof ApiError) return e;
    const clean = (m: string): string => makeKeyScrubber(keyInfo().key)(deps.redact(m).text);
    if (e instanceof SpendError) return new ApiError(e.code === "cap_reached" ? 402 : 409, e.code, clean(e.message));
    if (e instanceof ProviderError) {
      if (e.code === "no_key") return new ApiError(409, "no_key", "No OpenRouter key is set. Paste one in Settings on the helper page.");
      return new ApiError(502, e.code, clean(e.message));
    }
    if (e instanceof HostError) {
      const fatal = ["no_luajit", "spawn", "timeout", "no_reply", "bad_reply"].includes(e.code);
      return new ApiError(fatal ? 500 : 400, "host_" + e.code, clean(e.message));
    }
    if (e instanceof CodecError) return e.newer ? new ApiError(400, "newer_addon", NEWER_ADDON) : new ApiError(400, "bad_data", clean(e.message));
    if (e instanceof SettingsError) return new ApiError(400, "bad_setting", clean(e.message), e.field);
    return new ApiError(500, "internal_error", "Something went wrong inside the helper.");
  };

  const modelView = (m: ModelInfo): Record<string, unknown> => {
    const p = m.pricing ?? {};
    const num = (v: unknown): number | null => {
      const n = typeof v === "number" ? v : typeof v === "string" && v !== "" ? Number(v) : NaN;
      return Number.isFinite(n) && n >= 0 ? n : null;
    };
    const extras = Object.hasOwn(cfg.models.extras, m.id) ? cfg.models.extras[m.id] : null;
    const bounds = priceBounds(m, extras, cfg.webSearchUsdFallback);
    const prompt = num(p.prompt) ?? extras?.pricing?.prompt ?? null;
    const completion = num(p.completion) ?? extras?.pricing?.completion ?? null;
    const web = num(p.web_search);
    return {
      id: m.id,
      name: m.name,
      contextLength: m.contextLength,
      promptUsdPerMTok: prompt === null ? null : Number((prompt * 1e6).toFixed(6)),
      completionUsdPerMTok: completion === null ? null : Number((completion * 1e6).toFixed(6)),
      ...(web !== null && web > 0 ? { webSearchUsd: web } : {}),
      reasoning: m.supportedParameters.includes("reasoning"),
      // true when a time-of-day or long-prompt tier can cost more than the base price shown
      priceVaries: bounds !== null && prompt !== null && completion !== null && (bounds.promptMax > prompt || bounds.completionMax > completion),
      priced: bounds !== null,
    };
  };

  /** A model that was unpriced at start (the listing was down) is looked up again when a question needs it. */
  const refreshStandIn = async (): Promise<void> => {
    if (deps.model.pricing !== null || (Object.hasOwn(cfg.models.extras, deps.model.id) && cfg.models.extras[deps.model.id].pricing)) return;
    try {
      const m = await resolveModel(modelsDeps(), cfg.model);
      if (m && m.pricing !== null) deps.model = m;
    } catch {
      // still down: the ask fails with a clear "no listed prices" message
    }
  };

  /** The question of an `AO1.ask` payload, its snapshot kept as a pasted one (as `POST /api/paste` does). */
  /** Keeps a pasted price book under its realm and faction and returns that key. */
  const keepPrices = (p: Record<string, unknown>, now: number, text: string): string => {
    const key = `${normRealm(String(p.realm ?? "Pasted"))}-${String(p.faction ?? "Any")}`;
    pastedPrices.set(key, { key, at: typeof p.at === "number" ? p.at : now, text, payload: p });
    return key;
  };

  /**
   * The newest entries of the game's book that came with a copied question (9.8), laid over the book the helper
   * already had for that character: an entry of the same item and source is replaced when it is newer, the rest kept.
   */
  const keepAskPrices = (p: Record<string, unknown>, snapshot: Record<string, unknown>, now: number): void => {
    const base = pricesFor(snapshot)?.payload as Record<string, unknown> | undefined;
    const byKey = new Map<string, Record<string, unknown>>();
    for (const book of [base, p]) {
      if (!book || !Array.isArray(book.items)) continue;
      for (const e of book.items as Array<Record<string, unknown>>) {
        const k = `${String(e.id)}/${String(e.source)}`;
        const had = byKey.get(k);
        if (!had || Number(e.at) >= Number(had.at)) byKey.set(k, e);
      }
    }
    const rank = (e: Record<string, unknown>): number => SOURCES.indexOf(String(e.source));
    const items = [...byKey.values()].sort((a, b) => Number(a.id) - Number(b.id) || rank(a) - rank(b));
    const merged = { ...p, at: Math.max(Number(p.at) || 0, Number(base?.at) || 0), items };
    keepPrices(validate("prices", merged).length === 0 ? merged : p, now, "");
  };

  // the thread of the last pasted question per character (9.8): the page's Ask of that same question takes it along
  const pastedThreads = new Map<string, { question: string; thread: Turn[] }>();

  const takeAsk = (payload: unknown, now: number): { key: string; question: string; snap: SnapshotEntry; thread?: Turn[] } => {
    const p = payload as Record<string, unknown>;
    if (validate("ask", p).length > 0 || !isObj(p.snapshot) || typeof p.question !== "string") throw new ApiError(400, "bad_data", "That question is not valid.");
    const s = p.snapshot;
    const key = snapshotKey(s);
    const snap: SnapshotEntry = { key, savedAt: typeof s.savedAt === "number" ? s.savedAt : now, text: "", payload: s };
    pastedSnapshots.set(key, snap);
    // the newest entries of the game's book (9.8): this session's scans, which the saved file has only after a reload
    if (isObj(p.prices)) keepAskPrices(p.prices, s, now);
    const thread = threadOf(p.thread);
    if (thread) pastedThreads.set(key, { question: p.question.trim(), thread });
    else pastedThreads.delete(key);
    return { key, question: p.question, snap, ...(thread ? { thread } : {}) };
  };

  /** One question through the agent with the character's prices, as the page's Ask does. */
  const askWith = async (question: string, snap: SnapshotEntry | null, thread?: Turn[]): Promise<AnswerResult> => {
    await refreshStandIn();
    const prices = pricesFor(snap?.payload ?? null);
    const newer = pricesNewer(snap?.payload ?? null);
    return runAsk(
      { question, snapshot: snap?.payload ?? null, prices: prices?.payload, ...(newer ? { warnings: [NEWER_PRICES] } : {}), ...(thread ? { thread } : {}) },
      deps,
    );
  };

  // the clipboard bridge (12.10): a question copied in the game is answered as if pasted into the page and asked there
  const bridge = new ClipboardBridge({
    io: opts.clipboard !== undefined ? opts.clipboard : systemClipboard(platform, env),
    now: nowMs,
    answer: async (askText: string): Promise<BridgeAnswer> => {
      const dec = decode(askText, "ask");
      const { question, snap, thread } = takeAsk(dec.payload, Math.floor(nowMs() / 1000));
      if (keyInfo().key === null) throw new ApiError(409, "no_key", "No OpenRouter key is set. Paste one in Settings on the helper page.");
      const r = await askWith(question.trim(), snap, thread);
      return { text: r.text, question: question.trim(), costEur: r.costEur };
    },
    failure: (e: unknown) => {
      const message = cardLine(toApiError(e).message);
      return { text: errorAnswer(message, Math.floor(nowMs() / 1000)).text, message };
    },
  });
  if (cfg.clipboardBridge) bridge.setOn(true);

  // ---- routes ----------------------------------------------------------------------------------

  type Handler = (body: Record<string, unknown>, url: URL) => Promise<[number, unknown]> | [number, unknown];
  const routes: Record<string, Handler> = {
    "GET /api/status": () => [200, statusView()],

    "GET /api/settings": () => [200, settingsView()],

    "POST /api/settings": async (body) => {
      const allowed = ["model", "parserModel", "webSearch", "capEur", "usdToEur", "baseUrl", "wowDir", "tsmRegion", "tsmRealm", "clipboardBridge"];
      for (const k of Object.keys(body)) if (!allowed.includes(k)) throw new ApiError(400, "unknown_field", `Unknown setting: ${k}`, k);
      // a value the environment sets would be undone at the next start: refused before anything is saved or applied
      const locked = envLocked();
      for (const k of Object.keys(body)) if (locked[k]) throw new ApiError(400, "bad_setting", `Set by ${locked[k]} in the environment or .env.`, k);
      const patch: UserConfigPatch = {};
      const bad = (field: string, message: string): never => {
        throw new ApiError(400, "bad_value", message, field);
      };
      let baseUrl = cfg.baseUrl;
      if (body.baseUrl !== undefined) {
        if (typeof body.baseUrl !== "string") bad("baseUrl", "The base URL must be text.");
        let u: URL | null = null;
        try {
          u = new URL(body.baseUrl as string);
        } catch {
          // reported below
        }
        if (u === null || (u.protocol !== "https:" && u.protocol !== "http:") || u.username || u.password) bad("baseUrl", "The base URL must be an http or https URL without credentials.");
        baseUrl = (body.baseUrl as string).replace(/\/+$/, "");
        patch.baseUrl = baseUrl;
      }
      if (body.webSearch !== undefined) {
        if (typeof body.webSearch !== "boolean") bad("webSearch", "Web search must be true or false.");
        patch.webSearch = body.webSearch as boolean;
      }
      if (body.clipboardBridge !== undefined) {
        if (typeof body.clipboardBridge !== "boolean") bad("clipboardBridge", "The clipboard bridge must be true or false.");
        if (body.clipboardBridge === true && !bridge.view().available) bad("clipboardBridge", "The clipboard bridge works on Windows and macOS only.");
        patch.clipboardBridge = body.clipboardBridge as boolean;
      }
      if (body.capEur !== undefined) {
        const v = body.capEur;
        if (typeof v !== "number" || !Number.isFinite(v) || v < 0 || v > 10000) bad("capEur", "The monthly cap must be a number from 0 to 10000.");
        patch.capEur = v as number;
      }
      if (body.usdToEur !== undefined) {
        const v = body.usdToEur;
        if (typeof v !== "number" || !Number.isFinite(v) || v <= 0 || v > 100) bad("usdToEur", "The exchange rate must be a number above 0 and up to 100.");
        patch.usdToEur = v as number;
      }
      if (body.parserModel !== undefined) {
        if (typeof body.parserModel !== "string" || body.parserModel === "" || body.parserModel.length > 200) bad("parserModel", "The parser model must be a model id.");
        patch.parserModel = body.parserModel as string;
      }
      // the price files (12.9): one of the listed words, or "" for off. The word becomes part of an address, so
      // nothing but the listed words gets through.
      const priceWord = (field: "tsmRegion" | "tsmRealm", list: readonly string[], what: string): void => {
        const v = body[field];
        if (v === undefined) return;
        if (typeof v !== "string" || (v !== "" && !list.includes(v))) bad(field, `The ${what} must be one of ${list.join(", ")}, or empty for off.`);
        patch[field] = v === "" ? null : (v as string);
      };
      priceWord("tsmRegion", TSM_REGIONS, "region");
      priceWord("tsmRealm", TSM_REALMS, "realm type");
      const pricesBefore = `${cfg.tsmRegion}/${cfg.tsmRealm}`;
      let wowDir: string | null = null;
      if (body.wowDir !== undefined) {
        if (typeof body.wowDir !== "string") bad("wowDir", "The game folder must be text.");
        const dir = (body.wowDir as string).trim();
        const c = checkWowDir(dir, platform);
        if (!c.ok) bad("wowDir", c.reason ?? "That is not a game folder.");
        wowDir = dir;
        patch.wowDir = dir;
      }
      // the model must be in the tool-capable list (12.6) unless the base URL is not OpenRouter's
      const wantModel = body.model !== undefined ? body.model : baseUrl !== cfg.baseUrl ? cfg.model : undefined;
      let resolved: ModelInfo | null = null;
      if (wantModel !== undefined) {
        if (typeof wantModel !== "string" || wantModel === "" || wantModel.length > 200) bad("model", "The model must be a model id.");
        try {
          resolved = await resolveModel(modelsDeps({ baseUrl }), wantModel as string);
        } catch (e) {
          throw e instanceof ProviderError ? new ApiError(502, "models_unavailable", "The model list could not be loaded: " + e.message) : e;
        }
        if (!resolved) bad("model", "That model is not in the provider's list. Pick one from the list.");
        if (isOpenRouter(baseUrl) && !resolved!.supportedParameters.includes("tools")) bad("model", "That model cannot call tools, which the helper needs.");
        if (body.model !== undefined) patch.model = body.model as string;
      }
      if (Object.keys(patch).length > 0) saveUserConfig(cfg.configDir, patch);
      const apply = (c: Record<string, unknown>): void => {
        if (patch.baseUrl !== undefined) c.baseUrl = patch.baseUrl;
        if (patch.webSearch !== undefined) c.webSearch = patch.webSearch;
        if (patch.clipboardBridge !== undefined) c.clipboardBridge = patch.clipboardBridge;
        if (patch.capEur !== undefined) c.capEur = patch.capEur;
        if (patch.usdToEur !== undefined) c.usdToEur = patch.usdToEur;
        if (patch.parserModel !== undefined) c.parserModel = patch.parserModel;
        if (patch.wowDir !== undefined) c.wowDir = patch.wowDir;
        if (patch.model !== undefined) c.model = patch.model;
        if (patch.tsmRegion !== undefined) c.tsmRegion = patch.tsmRegion ?? "";
        if (patch.tsmRealm !== undefined) c.tsmRealm = patch.tsmRealm ?? "";
      };
      apply(cfg as unknown as Record<string, unknown>);
      if (deps.cfg !== (cfg as unknown)) apply(deps.cfg as unknown as Record<string, unknown>);
      if (resolved) {
        deps.model = resolved;
        deps.extras = Object.hasOwn(cfg.models.extras, resolved.id) ? cfg.models.extras[resolved.id] : null;
      }
      if (patch.clipboardBridge !== undefined) bridge.setOn(cfg.clipboardBridge);
      if (wowDir !== null) opts.onWowDir?.(wowDir);
      if (`${cfg.tsmRegion}/${cfg.tsmRealm}` !== pricesBefore && opts.onPriceFiles) {
        const off = cfg.tsmRegion === "" || cfg.tsmRealm === "";
        // not awaited: a download must not hold the page; the page reads the files' state again afterwards
        void Promise.resolve()
          .then(() => opts.onPriceFiles!({ off }))
          .catch(() => undefined);
      }
      return [200, settingsView()];
    },

    "GET /api/models": async (_b, url) => {
      try {
        const listing = await loadModels(modelsDeps(), { refresh: url.searchParams.get("refresh") === "1" });
        return [200, { fetchedAt: listing.fetchedAt, models: toolCapable(listing.models).map(modelView) }];
      } catch (e) {
        throw new ApiError(502, "models_unavailable", "The model list could not be loaded" + (e instanceof ProviderError ? ": " + e.message : "."));
      }
    },

    "POST /api/key": async (body) => {
      const key = body.key;
      if (!isValidKey(key)) throw new ApiError(400, "bad_key", "The key must be 1 to 512 printable characters without spaces.", "key");
      setKey(cfg.configDir, key);
      let verified: boolean | null = null;
      if (isOpenRouter(cfg.baseUrl)) verified = await verifyKey({ fetch: deps.fetch, redact: deps.redact, log: deps.log, cfg, getKey: () => key });
      const k = keyInfo();
      return [200, { keyPresent: k.key !== null, keySource: k.source, verified }];
    },

    "DELETE /api/key": () => {
      clearKey(cfg.configDir);
      const k = keyInfo();
      return [200, { keyPresent: k.key !== null, keySource: k.source }];
    },

    "POST /api/paste": (body) => {
      const text = body.text;
      if (typeof text !== "string" || text.trim() === "" || text.length > 1_500_000) throw new ApiError(400, "bad_value", "Paste the AO1 text from the game.", "text");
      // the kind comes first: an answer is no input here, whatever else is true of its text
      const unsupported = new ApiError(400, "unsupported_kind", "Paste a snapshot, a question or a price book. An answer goes into the game, not here.");
      if (/^AO1\.cards\./.test(text.replace(/[ \t\r\n]/g, ""))) throw unsupported;
      const dec = decode(text.trim());
      const now = Math.floor(nowMs() / 1000);
      if (dec.kind === "snap") {
        const p = dec.payload as Record<string, unknown>;
        if (validate("snapshot", p).length > 0) throw new ApiError(400, "bad_data", "That snapshot is not valid.");
        const key = snapshotKey(p);
        pastedSnapshots.set(key, { key, savedAt: typeof p.savedAt === "number" ? p.savedAt : now, text: text.trim(), payload: p });
        return [200, { kind: "snap", key }];
      }
      if (dec.kind === "ask") {
        const { key, question } = takeAsk(dec.payload, now);
        return [200, { kind: "ask", key, question }];
      }
      if (dec.kind === "prices") {
        const p = dec.payload as Record<string, unknown>;
        if (validate("prices", p).length > 0) throw new ApiError(400, "bad_data", "That price book is not valid.");
        const key = keepPrices(p, now, text.trim());
        return [200, { kind: "prices", key }];
      }
      throw unsupported;
    },

    "POST /api/tool": async (body) => {
      const { name, args, key } = body;
      if (typeof name !== "string" || !/^[a-z_]{1,64}$/.test(name)) throw new ApiError(400, "bad_value", "The tool name is not valid.", "name");
      if (args !== undefined && !isObj(args)) throw new ApiError(400, "bad_value", "The tool arguments must be an object.", "args");
      const snap = typeof key === "string" && key !== "" ? snapshotOf(key, "There is no snapshot for that character.") : null;
      const prices = withPublicPrices(deps, snap?.payload ?? null, pricesFor(snap?.payload ?? null)?.payload ?? null);
      const ctx = {
        snapshot: snap?.payload,
        prices: prices ?? undefined,
        now: Math.floor(nowMs() / 1000),
        ...(snap && isObj(snap.payload.client) && typeof snap.payload.client.build === "number" ? { clientBuild: snap.payload.client.build } : {}),
      };
      const run = deps.tools?.runTool ?? ((n: string, a: Record<string, unknown>, c: typeof ctx) => hostRunTool(n, a, c, { luajit: cfg.luajit }));
      const r = await run(name, (args as Record<string, unknown>) ?? {}, ctx);
      return [200, { card: r.card, html: cardsToHtml([r.card]) }];
    },

    "POST /api/ask": async (body) => {
      const { question, key } = body;
      let thread: Turn[] | undefined;
      try {
        thread = threadOf(body.thread);
      } catch (e) {
        if (e instanceof ThreadError) throw new ApiError(400, "bad_value", "A turn of the thread is not valid.", "thread");
        throw e;
      }
      if (typeof question !== "string" || question.trim() === "" || (codePointLength(question) ?? 1000) > 500) {
        throw new ApiError(400, "bad_value", "The question must be 1 to 500 characters.", "question");
      }
      if (keyInfo().key === null) throw new ApiError(409, "no_key", "No OpenRouter key is set. Paste one in Settings on the helper page.");
      let snap: SnapshotEntry | null = null;
      if (key !== undefined && key !== null && key !== "") {
        if (typeof key !== "string") throw new ApiError(400, "bad_value", "The character key must be text.", "key");
        snap = snapshotOf(key, "There is no snapshot for that character yet. Log out, or click Reload in the Azeroth Oracle window in the game once.");
      }
      // the page asks a pasted question again by its words: the thread that came with it goes along (9.8)
      const pasted = snap ? pastedThreads.get(snap.key) : undefined;
      if (!thread && pasted && pasted.question === question.trim()) thread = pasted.thread;
      const r = await askWith(question.trim(), snap, thread);
      const cards = Array.isArray(r.payload.cards) ? r.payload.cards : [];
      return [
        200,
        { cards, answer: r.text, costEur: r.costEur, rounds: r.rounds, estimated: r.estimated, html: cardsToHtml(cards), text: cardsToText(cards) },
      ];
    },

    "GET /api/ledger": () => {
      const now = nowMs();
      const rows = deps.ledger.monthRows(now);
      return [
        200,
        {
          month: new Date(now).toISOString().slice(0, 7),
          totalEur: deps.ledger.monthToDateEur(now),
          capEur: cfg.capEur,
          rows: rows.slice(-200).reverse(),
        },
      ];
    },

    "GET /api/pending": () => [200, { items: pendingItems(), bridge: bridge.view() }],

    "POST /api/pending/answer": async (body) => {
      const id = body.id;
      if (typeof id !== "string" || !PENDING_ID.test(id)) throw new ApiError(400, "bad_value", "The question id is not valid.", "id");
      const queue = opts.queue;
      const item = queue?.list().find((i) => i.id === id);
      if (!queue || !item) throw new ApiError(404, "not_found", "There is no such pending question.");
      if (keyInfo().key === null) throw new ApiError(409, "no_key", "No OpenRouter key is set. Paste one in Settings on the helper page.");
      await queue.answerNow(id);
      return [200, { item: queue.list().find((i) => i.id === id) }];
    },
  };

  // ---- the server ------------------------------------------------------------------------------

  let indexTemplate: string | null = null;
  const indexHtml = (): string => {
    indexTemplate ??= fs.readFileSync(path.join(publicDir, "index.html"), "utf8");
    return indexTemplate.replace("{{TOKEN}}", token);
  };

  const hostOk = (h: string | undefined): boolean => h === `127.0.0.1:${port}` || h === `localhost:${port}`;

  const handler = async (req: http.IncomingMessage, res: http.ServerResponse): Promise<void> => {
    const rawUrl = req.url ?? "";
    // 1. Host (DNS rebinding) and Origin (cross-site) apply to every request
    if (!hostOk(req.headers.host)) return sendError(res, 403, "bad_host", "Refused.");
    const origin = req.headers.origin;
    if (origin !== undefined && origin !== `http://${req.headers.host}`) return sendError(res, 403, "bad_origin", "Refused.");
    if (!rawUrl.startsWith("/")) return sendError(res, 400, "bad_request", "Bad request.");
    const rawPath = rawUrl.split("?")[0];
    // 2. path traversal and odd encodings are refused outright
    if (/(\.\.|%2e|%2f|%5c|%00|\\|\u0000)/i.test(rawPath) || rawPath.includes("//")) return sendError(res, 403, "bad_path", "Refused.");
    let url: URL;
    try {
      url = new URL(rawUrl, `http://127.0.0.1:${port}`);
    } catch {
      return sendError(res, 400, "bad_request", "Bad request.");
    }
    const method = req.method ?? "GET";
    const pathname = url.pathname;

    if (!pathname.startsWith("/api/")) {
      if (method !== "GET" && method !== "HEAD") return sendError(res, 405, "method_not_allowed", "Method not allowed.");
      if (pathname === "/") {
        return sendText(res, 200, "text/html; charset=utf-8", indexHtml(), { "Content-Security-Policy": CSP });
      }
      const st = Object.hasOwn(STATIC_FILES, pathname) ? STATIC_FILES[pathname] : null;
      if (st) {
        try {
          return sendText(res, 200, st.type, fs.readFileSync(path.join(publicDir, st.file), "utf8"));
        } catch {
          return sendError(res, 404, "not_found", "Not found.");
        }
      }
      return sendError(res, 404, "not_found", "Not found.");
    }

    // 3. the token, constant-time
    const given = req.headers["x-oracle-token"];
    const givenDigest = crypto.createHash("sha256").update(typeof given === "string" ? given : "").digest();
    if (typeof given !== "string" || !crypto.timingSafeEqual(givenDigest, tokenDigest)) return sendError(res, 403, "bad_token", "Refused.");

    const route = Object.hasOwn(routes, `${method} ${pathname}`) ? routes[`${method} ${pathname}`] : null;
    if (!route) {
      const known = Object.keys(routes).some((k) => k.endsWith(` ${pathname}`));
      return known ? sendError(res, 405, "method_not_allowed", "Method not allowed.") : sendError(res, 404, "not_found", "Not found.");
    }
    let body: Record<string, unknown> = {};
    if (method === "POST" || method === "DELETE") {
      const type = req.headers["content-type"] ?? "";
      const len = Number(req.headers["content-length"] ?? 0);
      if (!/^application\/json\b/i.test(type) && (len > 0 || req.headers["transfer-encoding"] !== undefined)) {
        return sendError(res, 415, "unsupported_media_type", "Send application/json.");
      }
      const b = await readBody(req, res);
      if (b === null) return;
      body = b;
    }
    try {
      const [status, payload] = await route(body, url);
      sendJson(res, status, payload);
    } catch (e) {
      const a = toApiError(e);
      sendError(res, a.status, a.code, a.message, a.field);
    }
  };

  const server = http.createServer((req, res) => {
    handler(req, res).catch(() => {
      if (!res.headersSent) sendError(res, 500, "internal_error", "Something went wrong inside the helper.");
      else res.end();
    });
  });
  server.requestTimeout = 600_000;
  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(cfg.port, "127.0.0.1", () => {
      server.off("error", reject);
      resolve();
    });
  });
  port = (server.address() as { port: number }).port;

  return {
    port,
    token,
    close: () =>
      new Promise<void>((resolve) => {
        bridge.stop();
        server.close(() => resolve());
        server.closeAllConnections();
      }),
  };
}
