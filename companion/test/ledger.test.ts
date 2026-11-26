import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";
import { Ledger, monthOf, SpendError, worstCaseEur, worstCaseUsdFromUsage } from "../src/ledger.ts";
import type { LedgerRow } from "../src/ledger.ts";
import { parseModelsListing, priceBounds, toolCapable } from "../src/models.ts";
import type { ModelInfo } from "../src/models.ts";
import { chat } from "../src/openrouter.ts";
import { readJson, rmrf, tmpDir } from "./support.ts";

const listing = parseModelsListing(readJson("openrouter", "models.json"));
const byId = (id: string): ModelInfo => listing.find((m) => m.id === id)!;
const DEEPSEEK = byId("deepseek/deepseek-v4.1-flash-1017");
const NOW = Date.UTC(2026, 10, 23, 12, 0, 0); // 2026-11-23 12:00 UTC

function row(over: Partial<LedgerRow> = {}): LedgerRow {
  return {
    ts: new Date(NOW).toISOString(), month: monthOf(NOW), questionId: "q1795392000-7", round: 1, genId: "gen-1", model: "m/x",
    promptTokens: 1000, completionTokens: 100, reasoningTokens: 0, cachedTokens: 0, cacheWriteTokens: 0, webSearchCalls: 0,
    costUsd: 0.5, costEur: 0.5, costSource: "usage", estimated: false, ...over,
  };
}

function setup(cap: number): { dir: string; ledger: Ledger; done: () => void } {
  const dir = tmpDir();
  return { dir, ledger: new Ledger(path.join(dir, "data", "ledger.jsonl"), { capEur: cap }), done: () => rmrf(dir) };
}

/** A fake transport: counts calls, answers with the usage.cost fixture after a tick. */
function fakeTransport(costUsd = 0.5): { calls: number; run: (ledger: Ledger, questionId: string) => Promise<void> } {
  const t = {
    calls: 0,
    async run(ledger: Ledger, questionId: string): Promise<void> {
      t.calls++;
      await new Promise((r) => setTimeout(r, 15));
      const resp = readJson("openrouter", "chat-tool-call.json");
      resp.usage.cost = costUsd;
      ledger.record(row({ questionId, costUsd: resp.usage.cost, costEur: resp.usage.cost }));
    },
  };
  return t;
}

test("models listing: only tool-capable models are offered", () => {
  assert.equal(listing.length, 4);
  assert.deepEqual(toolCapable(listing).map((m) => m.id), ["anthropic/claude-sonnet-5.5", "deepseek/deepseek-v4.1-flash-1017", "example/no-prices"]);
  assert.equal(DEEPSEEK.contextLength, 131072);
  assert.ok(DEEPSEEK.supportedParameters.includes("reasoning"));
});

test("priceBounds takes the highest time-of-day tier for prompt and completion", () => {
  const b = priceBounds(DEEPSEEK, undefined, 0.02)!;
  assert.equal(b.promptMax, 0.00000056);
  assert.equal(b.completionMax, 0.00000112);
  assert.equal(b.requestMax, 0);
  assert.equal(b.webSearch, 0.02, "a listed 0 falls back to webSearchUsdFallback");
});

test("priceBounds: cache-write prices count towards the prompt bound; listed web_search is used", () => {
  const b = priceBounds(byId("anthropic/claude-sonnet-5.5"))!;
  assert.equal(b.promptMax, 0.00000375);
  assert.equal(b.completionMax, 0.000015);
  assert.equal(b.webSearch, 0.01);
  const x = priceBounds({ pricing: { prompt: "0.000001", completion: "0.000002", input_cache_write_1h: "0.000004", internal_reasoning: "0.000009", request: "0.001" } })!;
  assert.deepEqual([x.promptMax, x.completionMax, x.requestMax], [0.000004, 0.000009, 0.001]);
});

test("priceBounds: no listed prices gives null; extras.pricing stands in only then", () => {
  const none = byId("example/no-prices");
  assert.equal(priceBounds(none), null);
  assert.equal(priceBounds({ pricing: { prompt: "-1", completion: "-1" } }), null);
  assert.equal(priceBounds(null), null);
  const b = priceBounds(none, { pricing: { prompt: 0.000001, completion: 0.000002 } }, 0.03)!;
  assert.deepEqual(b, { promptMax: 0.000001, completionMax: 0.000002, requestMax: 0, webSearch: 0.03 });
  // the listing wins when it has prices
  assert.equal(priceBounds(DEEPSEEK, { pricing: { prompt: 1, completion: 1 } })!.promptMax, 0.00000056);
});

test("worst case: the formula, with the highest tier, web search on and off", () => {
  const bounds = priceBounds(DEEPSEEK, undefined, 0.02);
  const base = { model: DEEPSEEK.id, bounds, bodyBytes: 10000, maxTokens: 8000, webSearchMaxCalls: 5, usdToEur: 0.9 };
  const on = worstCaseEur({ ...base, webSearchOn: true });
  const off = worstCaseEur({ ...base, webSearchOn: false });
  const peakOnly = (10000 + 4096) * 0.00000056 + 8000 * 0.00000112;
  assert.ok(Math.abs(off - peakOnly * 0.9) < 1e-12, `${off}`);
  assert.ok(Math.abs(on - (peakOnly + 5 * 0.02) * 0.9) < 1e-12, `${on}`);
  const baseOnly = ((10000 + 4096) * 0.00000014 + 8000 * 0.00000028) * 0.9;
  assert.ok(off > 3.9 * baseOnly, "the base tier would under-count the peak tier by 4x");
});

test("a model without listed prices is refused before any fetch", async () => {
  const s = setup(100);
  try {
    const bounds = priceBounds(byId("example/no-prices"));
    assert.throws(
      () => worstCaseEur({ model: "example/no-prices", bounds, bodyBytes: 1, maxTokens: 1, webSearchOn: false, webSearchMaxCalls: 5, usdToEur: 1 }),
      (e: unknown) => e instanceof SpendError && e.code === "no_prices" && e.message === "No listed prices for example/no-prices; cannot keep the spend cap",
    );
    // the real call path: the stub counts every request it is handed
    let fetches = 0;
    const fetchStub = async (): Promise<Response> => {
      fetches++;
      return new Response(JSON.stringify(readJson("openrouter", "chat-no-tool-call.json")), { status: 200 });
    };
    await assert.rejects(
      chat(
        { model: "example/no-prices", max_tokens: 1, messages: [{ role: "user", content: "hi" }] },
        {
          fetch: fetchStub,
          ledger: s.ledger,
          redact: (text) => ({ text, counts: { key: 0, account: 0, battletag: 0, path: 0 } }),
          cfg: { baseUrl: "https://openrouter.ai/api/v1", usdToEur: 1, webSearchMaxCalls: 5, webSearchUsdFallback: 0.02, requestTimeoutMs: 1000 },
          model: byId("example/no-prices"),
          getKey: () => "sk-test-not-a-key",
          now: () => NOW,
        },
      ),
      (e: unknown) => e instanceof SpendError && e.code === "no_prices",
    );
    assert.equal(fetches, 0, "refused before any fetch");
    assert.equal(s.ledger.rows().length, 0);
  } finally {
    s.done();
  }
});

test("worstCaseUsdFromUsage applies the highest prices to the counted tokens and searches", () => {
  const b = priceBounds(DEEPSEEK, undefined, 0.02)!;
  const usd = worstCaseUsdFromUsage(b, { promptTokens: 1000, completionTokens: 200, webSearchCalls: 2 });
  assert.ok(Math.abs(usd - (1000 * 0.00000056 + 200 * 0.00000112 + 2 * 0.02)) < 1e-12);
});

test("the cap refuses the next call without calling fetch", async () => {
  const s = setup(1.0);
  try {
    const t = fakeTransport(0.5);
    const bounds = priceBounds(DEEPSEEK, undefined, 0.02);
    const worst = worstCaseEur({ model: DEEPSEEK.id, bounds, bodyBytes: 20000, maxTokens: 8000, webSearchOn: true, webSearchMaxCalls: 5, usdToEur: 1 });
    assert.ok(worst > 0.1 && worst < 0.5);
    // month to date 0.5 + worst < 1.0: allowed; the transport adds 0.5
    const first = await s.ledger.guarded(worst, () => NOW, () => t.run(s.ledger, "q1"));
    assert.equal(first.ok, true);
    assert.equal(t.calls, 1);
    assert.ok(Math.abs(s.ledger.monthToDateEur(NOW) - 0.5) < 1e-12);
    // 0.5 + worst > ... make the next one not fit: add spend to 0.95
    s.ledger.record(row({ costEur: 0.45, costUsd: 0.45 }));
    const second = await s.ledger.guarded(worst, () => NOW, () => t.run(s.ledger, "q2"));
    assert.equal(second.ok, false);
    if (!second.ok) {
      assert.ok(Math.abs(second.mtdEur - 0.95) < 1e-12);
      assert.equal(second.capEur, 1.0);
    }
    assert.equal(t.calls, 1, "no fetch for the refused call");
  } finally {
    s.done();
  }
});

test("the boundary: month to date plus worst case equal to the cap is allowed, one cent over is not", () => {
  const s = setup(1.0);
  try {
    s.ledger.record(row({ costEur: 0.75, costUsd: 0.75 }));
    assert.equal(s.ledger.check(0.25, NOW).ok, true);
    assert.equal(s.ledger.check(0.26, NOW).ok, false);
    const zero = new Ledger(path.join(s.dir, "z.jsonl"), { capEur: 0 });
    assert.equal(zero.check(0.000001, NOW).ok, false);
  } finally {
    s.done();
  }
});

test("the concurrent-ask race cannot overshoot: two asks at the boundary, exactly one calls fetch", async () => {
  const s = setup(0.6);
  try {
    const t = fakeTransport(0.5);
    const worst = 0.2;
    const results = await Promise.all([
      s.ledger.guarded(worst, () => NOW, () => t.run(s.ledger, "qA")),
      s.ledger.guarded(worst, () => NOW, () => t.run(s.ledger, "qB")),
    ]);
    assert.equal(t.calls, 1);
    assert.deepEqual(results.map((r) => r.ok).sort(), [false, true]);
    assert.ok(s.ledger.monthToDateEur(NOW) <= 0.6);
  } finally {
    s.done();
  }
});

test("many concurrent asks are serialized: calls never overlap and spend stays within cap plus one request", async () => {
  const s = setup(2.0);
  try {
    let active = 0;
    let maxActive = 0;
    let calls = 0;
    const call = async (q: string): Promise<void> => {
      active++;
      maxActive = Math.max(maxActive, active);
      calls++;
      await new Promise((r) => setTimeout(r, 5));
      s.ledger.record(row({ questionId: q, costEur: 0.5, costUsd: 0.5 }));
      active--;
    };
    const rs = await Promise.all(Array.from({ length: 10 }, (_, i) => s.ledger.guarded(0.5, () => NOW, () => call("q" + i))));
    assert.equal(maxActive, 1);
    assert.equal(calls, 4);
    assert.equal(rs.filter((r) => r.ok).length, 4);
    assert.ok(s.ledger.monthToDateEur(NOW) <= 2.0);
  } finally {
    s.done();
  }
});

test("a failing call releases the mutex", async () => {
  const s = setup(10);
  try {
    await assert.rejects(s.ledger.guarded(1, () => NOW, async () => { throw new Error("boom"); }), /boom/);
    const r = await s.ledger.guarded(1, () => NOW, async () => 7);
    assert.deepEqual(r, { ok: true, value: 7 });
  } finally {
    s.done();
  }
});

test("month to date is per UTC month; damaged lines are skipped; questions are summed", () => {
  const s = setup(10);
  try {
    s.ledger.record(row({ costEur: 1 }));
    s.ledger.record(row({ month: "2026-10", costEur: 5 }));
    s.ledger.record(row({ month: "2026-11", costEur: 2, questionId: "q-other" }));
    fs.appendFileSync(s.ledger.file, "{not json\n\n");
    assert.equal(s.ledger.monthToDateEur(NOW), 3);
    assert.equal(s.ledger.monthToDateEur(Date.UTC(2026, 9, 31, 23, 59, 59)), 5);
    assert.equal(s.ledger.monthToDateEur(Date.UTC(2026, 11, 1, 0, 0, 0)), 0);
    assert.equal(s.ledger.questionCostEur("q1795392000-7"), 6);
    assert.equal(monthOf(Date.UTC(2026, 10, 30, 23, 59, 59)), "2026-11");
    assert.equal(monthOf(Date.UTC(2026, 11, 1, 0, 0, 0)), "2026-12");
    assert.equal(new Ledger(path.join(s.dir, "none.jsonl"), { capEur: 1 }).monthToDateEur(NOW), 0);
  } finally {
    s.done();
  }
});

test("the cap is read at each check, so a changed setting applies at once; the file is private", () => {
  const dir = tmpDir();
  try {
    let cap = 1;
    const l = new Ledger(path.join(dir, "d", "ledger.jsonl"), () => ({ capEur: cap }));
    l.record(row({ costEur: 0.9 }));
    assert.equal(l.check(0.2, NOW).ok, false);
    cap = 5;
    assert.equal(l.check(0.2, NOW).ok, true);
    if (process.platform !== "win32") assert.equal(fs.statSync(l.file).mode & 0o077, 0);
    const keys = Object.keys(JSON.parse(fs.readFileSync(l.file, "utf8").trim()));
    for (const k of ["ts", "month", "questionId", "round", "genId", "model", "promptTokens", "completionTokens", "reasoningTokens", "cachedTokens", "cacheWriteTokens", "webSearchCalls", "costUsd", "costEur", "costSource", "estimated"]) {
      assert.ok(keys.includes(k), k);
    }
  } finally {
    rmrf(dir);
  }
});
