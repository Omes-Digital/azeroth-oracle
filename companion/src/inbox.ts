// Pending questions and the inbox writer (contract 12.7, game side 9.8). Questions asked from inside the game arrive
// through SavedVariables (`pending`); each id is answered at most once (state file under `dataDir`), the answer is shown
// on the page and written to `<game folder>/Interface/AddOns/AzerothOracle/Inbox.lua` from a fixed template whose only
// variable parts are checked against strict patterns, so no received text can become Lua code.

import * as crypto from "node:crypto";
import * as fs from "node:fs";
import * as path from "node:path";
import { answer as runAnswer } from "./agent.ts";
import type { AgentDeps, AnswerResult, Question } from "./agent.ts";
import { CodecError, encode, NEWER_ADDON, NEWER_PRICES } from "./codec.ts";
import type { Config } from "./config.ts";
import { HostError } from "./lua.ts";
import { SpendError } from "./ledger.ts";
import { ProviderError } from "./http.ts";
import { checkWowDir, platformInfo, writeFresh } from "./platform.ts";
import type { PlatformInfo } from "./platform.ts";
import { makeKeyScrubber } from "./redact.ts";
import { validate } from "./schema.ts";
import type { Entries, PendingRecord, PricesEntry } from "./savedvars.ts";

export const ID_PATTERN = /^[A-Za-z0-9_-]{8,40}$/;
export const ANSWER_PATTERN = /^AO1\.cards\.[0-9]+\.[0-9a-f]{8}\.[A-Za-z0-9_-]+$/;
const KEEP_SECONDS = 30 * 86400;
const MAX_VIEWS = 50;

export interface InboxEntry {
  id: string;
  answeredAt: number;
  answer: string;
}

/** The shipped stub (9.8): exactly two lines, LF, final newline. */
export function stubText(): string {
  return "local _, ns = ...\nns.inboxData = { v = 1 }\n";
}

/** The three-line answer file (9.8). Throws when any variable part breaks its pattern. */
export function inboxText(e: InboxEntry): string {
  if (e === null || typeof e !== "object") throw new Error("inbox entry: not an object");
  if (typeof e.id !== "string" || !ID_PATTERN.test(e.id)) throw new Error("inbox entry: bad id");
  if (typeof e.answeredAt !== "number" || !Number.isSafeInteger(e.answeredAt) || e.answeredAt < 0) throw new Error("inbox entry: bad answeredAt");
  if (typeof e.answer !== "string" || !ANSWER_PATTERN.test(e.answer)) throw new Error("inbox entry: bad answer text");
  return (
    "local _, ns = ...\n" +
    "-- Written by the Azeroth Oracle companion. Data only.\n" +
    `ns.inboxData = { v = 1, id = "${e.id}", answeredAt = ${e.answeredAt}, answer = "${e.answer}" }\n`
  );
}

const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));

/** The files the helper may write into the addon folder (12.7, 12.9). */
export const ADDON_FILES: readonly string[] = ["Inbox.lua", "PublicPrices.lua"];

/**
 * Atomic write of one of `ADDON_FILES` into the addon folder: a new temp file of a random name in the same folder
 * (`writeFresh`), then rename (retried on Windows). The caller has built `text` from a fixed template and checked it.
 */
export async function writeAddonFile(addonDir: string, name: string, text: string, opts: { retryMs?: number } = {}): Promise<void> {
  if (!ADDON_FILES.includes(name)) throw new Error("addon file: not a file the helper writes");
  if (path.basename(addonDir) !== "AzerothOracle") throw new Error("inbox: not an AzerothOracle addon folder");
  if (!fs.statSync(addonDir).isDirectory()) throw new Error("inbox: the addon folder does not exist");
  const target = path.join(addonDir, name);
  const tmp = writeFresh(target, text);
  try {
    for (let attempt = 0; ; attempt++) {
      try {
        fs.renameSync(tmp, target);
        return;
      } catch (err) {
        const code = (err as NodeJS.ErrnoException).code;
        if (process.platform === "win32" && (code === "EPERM" || code === "EBUSY") && attempt < 5) {
          await sleep(opts.retryMs ?? 200);
          continue;
        }
        throw err;
      }
    }
  } catch (err) {
    try {
      fs.rmSync(tmp, { force: true });
    } catch {
      // ignore
    }
    throw err;
  }
}

/** Atomic write of `Inbox.lua` into the addon folder. */
export async function writeInbox(addonDir: string, e: InboxEntry, opts: { retryMs?: number } = {}): Promise<void> {
  const text = inboxText(e); // validates before anything touches the disk
  await writeAddonFile(addonDir, "Inbox.lua", text, opts);
}

// ---------------------------------------------------------------------------------------------
// Which price book goes with a snapshot

const normRealm = (s: string): string => s.replace(/[^A-Za-z0-9]/g, "");

/**
 * The newest price book for the snapshot's realm and faction, or null. Book keys are `<realm>-<faction>`: raw
 * `GetNormalizedRealmName()` in SavedVariables, stripped to letters and digits for a pasted book, so the realm is
 * compared both ways. Auction houses are split by faction: the other faction's book is never used; a book without a
 * faction (`Any`, `Neutral`) is the fallback, and a snapshot without a faction takes any book of its realm.
 */
export function pickPrices(entries: Pick<Entries, "prices"> | null, snapshot: Record<string, unknown> | null): PricesEntry | null {
  if (!entries || !snapshot) return null;
  const ch = snapshot.character as Record<string, unknown> | undefined;
  if (!ch || typeof ch.realm !== "string") return null;
  const realm = ch.realm;
  const stripped = normRealm(realm);
  const faction = typeof ch.faction === "string" ? ch.faction : "";
  const split = (key: string): { realm: string; faction: string } | null => {
    const i = key.lastIndexOf("-");
    return i > 0 ? { realm: key.slice(0, i), faction: key.slice(i + 1) } : null;
  };
  const sameRealm = Object.values(entries.prices).flatMap((p) => {
    const k = split(p.key);
    return k && (k.realm === realm || (stripped !== "" && normRealm(k.realm) === stripped)) ? [{ p, faction: k.faction }] : [];
  });
  let pool = sameRealm.filter((b) => b.faction === faction);
  if (pool.length === 0) pool = faction === "" ? sameRealm : sameRealm.filter((b) => b.faction === "Any" || b.faction === "Neutral");
  pool.sort((a, b) => b.p.at - a.p.at);
  return pool[0]?.p ?? null;
}

/**
 * Whether the price book this snapshot's answer would have used is one a newer addon wrote and this helper could not
 * read. Another realm's book, or the other faction's, is none of this character's business.
 */
export function pricesUnreadable(entries: Pick<Entries, "prices" | "newerKeys"> | null, snapshot: Record<string, unknown> | null): boolean {
  const keys = entries?.newerKeys?.prices ?? [];
  if (!entries || !snapshot || keys.length === 0) return false;
  // such a book counts as the newest of its key: a newer addon wrote it
  const unread = Number.MAX_SAFE_INTEGER;
  const all: Record<string, PricesEntry> = { ...entries.prices };
  for (const key of keys) if (!Object.hasOwn(all, key)) all[key] = { key, at: unread, text: "", payload: {} };
  return pickPrices({ prices: all }, snapshot)?.at === unread;
}

/**
 * An answer that says why the helper could not answer: one `error` card that costs nothing (12.7). Used for a pending
 * question and for one the clipboard bridge picked up (12.10); `questionId` only for a pending question.
 */
export function errorAnswer(
  message: string,
  nowSec: number,
  questionId?: string,
): { text: string; payload: { answerId: string; cards: Record<string, unknown>[] } & Record<string, unknown> } {
  const payload = {
    v: 1,
    answerId: `a${crypto.randomBytes(12).toString("base64url")}`,
    createdAt: nowSec,
    build: "unknown",
    ...(questionId !== undefined ? { questionId } : {}),
    cards: [
      {
        v: 1,
        kind: "error",
        title: "The helper could not answer",
        at: nowSec,
        sections: [{ lines: [message] }],
        actions: [],
        sources: [{ name: "Azeroth Oracle helper" }],
        warnings: [],
      },
    ],
  };
  if (validate("answer", payload).length > 0) throw new Error("internal: the error answer does not validate");
  return { text: encode("cards", payload), payload };
}

// ---------------------------------------------------------------------------------------------
// The queue

export type PendingState = "new" | "answering" | "answered" | "stale" | "failed";

export interface PendingView {
  id: string;
  text: string;
  askedAt: number;
  state: PendingState;
  answer?: { cards: unknown[]; costEur: number; html?: string };
  error?: string;
  /** True once a later SavedVariables read showed the record gone (the game displayed or dropped it). */
  shown?: boolean;
}

interface StateItem {
  state: "answering" | "answered" | "failed";
  at: number;
  answerId?: string;
  costEur?: number;
}

export interface InboxDeps {
  agent: AgentDeps;
  cfg: Pick<Config, "dataDir" | "pendingMaxAgeSec" | "wowDir">;
  /** Replaceable in tests; default `agent.answer`. */
  answer?: (q: Question, deps: AgentDeps) => Promise<AnswerResult>;
  /** Cards to HTML for the page (render.ts); optional so this module stays free of page code. */
  renderHtml?: (cards: unknown[]) => string;
  now?: () => number;
  platform?: PlatformInfo;
  log?: (reason: string) => void;
}

/** A message for the player, with the key and control characters removed and the length of one card line. */
function plainMessage(deps: InboxDeps, e: unknown): string {
  const scrub = makeKeyScrubber(deps.agent.getKey());
  let msg: string;
  if (e instanceof SpendError || e instanceof ProviderError || e instanceof HostError) msg = e.message;
  else if (e instanceof CodecError && e.newer) msg = NEWER_ADDON;
  else msg = "The helper could not answer this question.";
  return cardLine(scrub(deps.agent.redact(msg).text));
}

/** A message as one line of a card: no control characters, white space collapsed, at most 390 characters. */
export function cardLine(text: string): string {
  let msg = text.replace(/[\u0000-\u001f\u007f]/g, " ").replace(/\s+/g, " ").trim();
  if (msg === "") msg = "The helper could not answer this question.";
  return msg.length > 390 ? msg.slice(0, 389) + "…" : msg;
}

/** The sequence number at the end of a pending id ("q<askedAt>-<seq>"); 0 when it has none. */
function pendingSeq(id: string): number {
  const n = Number(id.slice(id.lastIndexOf("-") + 1));
  return Number.isFinite(n) ? n : 0;
}

/** True when `a` was asked after `b`: later `askedAt`, ties broken by the sequence number in the id. */
function askedLater(a: { id: string; askedAt: number }, b: { id: string; askedAt: number }): boolean {
  return a.askedAt > b.askedAt || (a.askedAt === b.askedAt && pendingSeq(a.id) > pendingSeq(b.id));
}

export class PendingQueue {
  private deps: InboxDeps;
  private views = new Map<string, PendingView>();
  private records = new Map<string, PendingRecord>();
  private flight = new Map<string, Promise<void>>();
  private writes: Promise<unknown> = Promise.resolve();
  private latest: Entries | null = null;
  private state: { v: 1; items: Record<string, StateItem> } | null = null;

  constructor(deps: InboxDeps) {
    this.deps = deps;
  }

  private nowMs(): number {
    return (this.deps.now ?? Date.now)();
  }
  private log(reason: string): void {
    (this.deps.log ?? ((r: string) => process.stderr.write(`inbox: ${r}\n`)))(reason);
  }
  private stateFile(): string {
    return path.join(this.deps.cfg.dataDir, "inbox-state.json");
  }

  private loadState(): { v: 1; items: Record<string, StateItem> } {
    if (this.state) return this.state;
    const empty = { v: 1 as const, items: {} as Record<string, StateItem> };
    try {
      const raw = JSON.parse(fs.readFileSync(this.stateFile(), "utf8")) as { v?: unknown; items?: unknown };
      if (raw.v === 1 && raw.items !== null && typeof raw.items === "object") {
        for (const [id, it] of Object.entries(raw.items as Record<string, StateItem>)) {
          if (ID_PATTERN.test(id) && it && typeof it.at === "number" && ["answering", "answered", "failed"].includes(it.state)) empty.items[id] = it;
        }
      }
    } catch {
      // no state yet
    }
    this.state = empty;
    return empty;
  }

  private saveState(): void {
    const st = this.loadState();
    const cutoff = this.nowMs() / 1000 - KEEP_SECONDS;
    for (const [id, it] of Object.entries(st.items)) if (it.at < cutoff) delete st.items[id];
    const file = this.stateFile();
    let tmp: string | null = null;
    try {
      fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
      tmp = writeFresh(file, JSON.stringify(st), { mode: 0o600 });
      fs.renameSync(tmp, file);
    } catch (e) {
      if (tmp) fs.rmSync(tmp, { force: true });
      this.log(`could not save the state file: ${(e as NodeJS.ErrnoException).code ?? "error"}`);
    }
  }

  private mark(id: string, item: StateItem): void {
    this.loadState().items[id] = item;
    this.saveState();
  }

  /** Called with every merged `Entries` from `savedvars.watch`. Answering runs in the background; see `whenIdle`. */
  onEntries(e: Entries): void {
    this.latest = e;
    const st = this.loadState();
    const present = new Set<string>();
    const nowSec = Math.floor(this.nowMs() / 1000);
    for (const rec of e.pending) {
      if (present.has(rec.id)) continue;
      present.add(rec.id);
      this.records.set(rec.id, rec);
      if (this.views.has(rec.id) || this.flight.has(rec.id)) continue;
      const known = st.items[rec.id];
      if (known) {
        // never answered again (no double charge after a restart)
        const crashed = known.state === "answering";
        this.views.set(rec.id, {
          id: rec.id,
          text: rec.text,
          askedAt: rec.askedAt,
          state: known.state === "answered" ? "answered" : "failed",
          ...(crashed ? { error: "The helper stopped while answering this question. Use Answer now to try again." } : {}),
        });
        continue;
      }
      if (nowSec - rec.askedAt <= this.deps.cfg.pendingMaxAgeSec) {
        this.views.set(rec.id, { id: rec.id, text: rec.text, askedAt: rec.askedAt, state: "new" });
        void this.start(rec.id);
      } else {
        this.views.set(rec.id, { id: rec.id, text: rec.text, askedAt: rec.askedAt, state: "stale" });
      }
    }
    // a record that is gone from the files: the game has shown or dropped it
    for (const [id, view] of this.views) {
      if (!present.has(id)) {
        if (view.state === "answered" || view.state === "failed") view.shown = true;
        else if (view.state === "stale" || view.state === "new") {
          this.views.delete(id);
          this.records.delete(id);
        }
      }
    }
    while (this.views.size > MAX_VIEWS) {
      const first = this.views.keys().next().value as string;
      this.views.delete(first);
      this.records.delete(first);
    }
  }

  /** Resolves when no answer is in flight and every write has finished (tests and shutdown). */
  async whenIdle(): Promise<void> {
    while (this.flight.size > 0) await Promise.allSettled([...this.flight.values()]);
    await this.writes;
  }

  list(): PendingView[] {
    return [...this.views.values()].map((v) => ({ ...v })).sort((a, b) => b.askedAt - a.askedAt);
  }

  /** Answers a `stale` or `failed` question now. An answered or running one is left alone (no second charge). */
  async answerNow(id: string): Promise<void> {
    const view = this.views.get(id);
    const rec = this.records.get(id);
    if (!view || !rec) throw new Error("There is no such pending question.");
    const running = this.flight.get(id);
    if (running) return running;
    if (view.state === "answered" || view.state === "answering") return;
    view.state = "new";
    await this.start(id);
  }

  private start(id: string): Promise<void> {
    const existing = this.flight.get(id);
    if (existing) return existing;
    const p = this.run(id).finally(() => this.flight.delete(id));
    this.flight.set(id, p);
    return p;
  }

  private async run(id: string): Promise<void> {
    const view = this.views.get(id)!;
    const rec = this.records.get(id)!;
    view.state = "answering";
    delete view.error;
    // recorded before the call, so a crash cannot make the next start pay twice
    this.mark(id, { state: "answering", at: Math.floor(this.nowMs() / 1000) });
    const run = this.deps.answer ?? runAnswer;
    let text: string;
    let costEur = 0;
    let answerId: string | undefined;
    let cards: unknown[];
    let failed = false;
    try {
      if (rec.newer) {
        // the snapshot is from a newer addon: no model call, the answer says to update the helper
        const err = new CodecError("schema", "unknown field");
        err.newer = true;
        throw err;
      }
      const warnings = pricesUnreadable(this.latest, rec.snapshot) ? [NEWER_PRICES] : undefined;
      const r = await run(
        {
          question: rec.text,
          snapshot: rec.snapshot,
          prices: pickPrices(this.latest, rec.snapshot)?.payload,
          questionId: id,
          ...(warnings ? { warnings } : {}),
          ...(rec.thread ? { thread: rec.thread } : {}),
        },
        this.deps.agent,
      );
      text = r.text;
      costEur = r.costEur;
      answerId = typeof r.payload.answerId === "string" ? r.payload.answerId : undefined;
      cards = Array.isArray(r.payload.cards) ? r.payload.cards : [];
    } catch (e) {
      failed = true;
      // a provider response that failed after it was billed has a ledger row (12.4): show that cost
      costEur = this.deps.agent.ledger.questionCostEur(id);
      const message = plainMessage(this.deps, e);
      const err = errorAnswer(message, Math.floor(this.nowMs() / 1000), id);
      text = err.text;
      answerId = err.payload.answerId;
      cards = err.payload.cards;
      view.error = message;
    }
    view.answer = { cards, costEur, ...(this.deps.renderHtml ? { html: this.deps.renderHtml(cards) } : {}) };
    view.state = failed ? "failed" : "answered";
    this.mark(id, { state: failed ? "failed" : "answered", at: Math.floor(this.nowMs() / 1000), ...(answerId ? { answerId } : {}), costEur });
    await this.enqueueWrite(view, { id, answeredAt: Math.floor(this.nowMs() / 1000), answer: text });
  }

  private enqueueWrite(view: PendingView, entry: InboxEntry): Promise<void> {
    const job = this.writes.then(async () => {
      // checked when the write runs, against the newest files: the game loads only the answer to its pending id, so an
      // answer to a question it no longer holds must not replace the one it waits for
      // Inbox.lua holds one answer for the whole game folder, and every account file keeps its own pending record, so
      // "still pending" is not enough: a question asked later owns the file once it has, or is about to get, an
      // answer (12.7). One that was never answered (stale, or failed before anything was written) protects nothing.
      const pend = this.latest?.pending ?? [];
      const mine = pend.find((r) => r.id === entry.id);
      const holdsTheFile = (r: PendingRecord): boolean => {
        const v = this.views.get(r.id);
        return v !== undefined && v.state !== "stale" && !(v.state === "failed" && v.answer === undefined);
      };
      if (!mine || pend.some((r) => r.id !== mine.id && askedLater(r, mine) && holdsTheFile(r))) {
        const note = "A newer question replaced this one in the game, so this answer is on this page only.";
        view.error = view.error ? `${view.error} ${note}` : note;
        return;
      }
      const addonDir = this.addonDir();
      if (!addonDir) {
        const note = "The answer is on this page only: the AzerothOracle addon folder was not found in the game folder.";
        view.error = view.error ? `${view.error} ${note}` : note;
        return;
      }
      try {
        await writeInbox(addonDir, entry);
      } catch (e) {
        view.error = `The answer could not be written to the game folder (${(e as NodeJS.ErrnoException).code ?? "error"}).`;
      }
    });
    this.writes = job.catch(() => undefined);
    return job;
  }

  private addonDir(): string | null {
    const dir = this.deps.cfg.wowDir;
    if (!dir) return null;
    try {
      const c = checkWowDir(dir, this.deps.platform ?? platformInfo());
      return c.ok ? c.addonDir : null;
    } catch {
      return null;
    }
  }
}
