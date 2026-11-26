// Ledger and cap (contract 12.4). `<dataDir>/ledger.jsonl`, one row per provider HTTP response. The cap check and
// the call run under one in-process mutex, so two concurrent asks cannot both pass the check.
// Times are epoch milliseconds (`Date.now()`); months are UTC.

import * as fs from "node:fs";
import * as path from "node:path";
import type { PriceBounds } from "./models.ts";

export interface LedgerRow {
  ts: string;
  month: string;
  questionId: string | null;
  round: number;
  genId: string | null;
  model: string;
  promptTokens: number;
  completionTokens: number;
  reasoningTokens: number;
  cachedTokens: number;
  cacheWriteTokens: number;
  webSearchCalls: number;
  costUsd: number;
  costEur: number;
  costSource: "usage" | "generation" | "worst-case";
  estimated: boolean;
}

export class SpendError extends Error {
  code: "no_prices" | "cap_reached";
  constructor(code: SpendError["code"], message: string) {
    super(message);
    this.name = "SpendError";
    this.code = code;
  }
}

/** "YYYY-MM" in UTC for an epoch in milliseconds. */
export function monthOf(nowMs: number): string {
  return new Date(nowMs).toISOString().slice(0, 7);
}

export interface WorstCaseInput {
  model: string;
  bounds: PriceBounds | null;
  /** Length of the serialized request body in bytes. */
  bodyBytes: number;
  maxTokens: number;
  webSearchOn: boolean;
  webSearchMaxCalls: number;
  usdToEur: number;
}

/**
 * `((bodyBytes + 4096) * promptMax + maxTokens * completionMax + requestMax + (webSearch on ? maxCalls * webSearch : 0))
 * * usdToEur`. Without listed prices it throws `SpendError("no_prices")` and the caller must not send the request.
 */
export function worstCaseEur(a: WorstCaseInput): number {
  const b = a.bounds;
  if (!b) throw new SpendError("no_prices", `No listed prices for ${a.model}; cannot keep the spend cap`);
  const usd =
    (a.bodyBytes + 4096) * b.promptMax +
    a.maxTokens * b.completionMax +
    b.requestMax +
    (a.webSearchOn ? a.webSearchMaxCalls * b.webSearch : 0);
  return usd * a.usdToEur;
}

/** Cost of a response with usage but no reported cost: the model's highest prices on the counted tokens. */
export function worstCaseUsdFromUsage(
  bounds: PriceBounds,
  u: { promptTokens: number; completionTokens: number; webSearchCalls: number },
): number {
  return u.promptTokens * bounds.promptMax + u.completionTokens * bounds.completionMax + bounds.requestMax + u.webSearchCalls * bounds.webSearch;
}

export interface LedgerConfig {
  capEur: number;
}

export type Guarded<T> = { ok: true; value: T } | { ok: false; mtdEur: number; capEur: number };

const toMicro = (eur: number): number => Math.round(eur * 1e9);

export class Ledger {
  file: string;
  cfg: LedgerConfig | (() => LedgerConfig);
  private tail: Promise<unknown> = Promise.resolve();

  constructor(file: string, cfg: LedgerConfig | (() => LedgerConfig)) {
    this.file = file;
    this.cfg = cfg;
  }

  private capEur(): number {
    return typeof this.cfg === "function" ? this.cfg().capEur : this.cfg.capEur;
  }

  /** Every readable row (a damaged line is skipped). */
  rows(): LedgerRow[] {
    let text: string;
    try {
      text = fs.readFileSync(this.file, "utf8");
    } catch {
      return [];
    }
    const out: LedgerRow[] = [];
    for (const line of text.split("\n")) {
      if (!line.trim()) continue;
      try {
        const r = JSON.parse(line) as LedgerRow;
        if (r && typeof r.month === "string" && typeof r.costEur === "number") out.push(r);
      } catch {
        // skip
      }
    }
    return out;
  }

  monthRows(nowMs: number): LedgerRow[] {
    const m = monthOf(nowMs);
    return this.rows().filter((r) => r.month === m);
  }

  monthToDateEur(nowMs: number): number {
    return this.monthRows(nowMs).reduce((sum, r) => sum + r.costEur, 0);
  }

  /** Cost of the rows of one question (the page shows each answer's own cost). */
  questionCostEur(questionId: string): number {
    return this.rows().filter((r) => r.questionId === questionId).reduce((s, r) => s + r.costEur, 0);
  }

  /** Refuses when `monthToDateEur + worstEur > capEur`. */
  check(worstEur: number, nowMs: number): { ok: boolean; mtdEur: number; capEur: number } {
    const mtdEur = this.monthToDateEur(nowMs);
    const capEur = this.capEur();
    return { ok: toMicro(mtdEur) + toMicro(worstEur) <= toMicro(capEur), mtdEur, capEur };
  }

  record(row: LedgerRow): void {
    fs.mkdirSync(path.dirname(this.file), { recursive: true, mode: 0o700 });
    fs.appendFileSync(this.file, JSON.stringify(row) + "\n", { mode: 0o600 });
  }

  /** Runs `fn` under the process-wide model-call mutex (also for the cost lookup and the ledger write). */
  async locked<T>(fn: () => Promise<T>): Promise<T> {
    const prev = this.tail;
    let release!: () => void;
    this.tail = new Promise<void>((r) => (release = r));
    await prev.catch(() => {});
    try {
      return await fn();
    } finally {
      release();
    }
  }

  /**
   * Cap check and call as one step: under the mutex, refuse (without calling `fn`) when the worst case would pass
   * the cap, else run `fn`, which makes the request and records its row before the lock is released.
   */
  guarded<T>(worstEur: number, nowMs: () => number, fn: () => Promise<T>): Promise<Guarded<T>> {
    return this.locked(async () => {
      const c = this.check(worstEur, nowMs());
      if (!c.ok) return { ok: false as const, mtdEur: c.mtdEur, capEur: c.capEur };
      return { ok: true as const, value: await fn() };
    });
  }
}
