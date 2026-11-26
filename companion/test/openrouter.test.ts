import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import { chat, generationCost, ProviderError, verifyKey } from "../src/openrouter.ts";
import type { ChatBody } from "../src/openrouter.ts";
import { SpendError, worstCaseEur, worstCaseUsdFromUsage } from "../src/ledger.ts";
import { priceBounds } from "../src/models.ts";
import { chatFixture, DEEPSEEK, makeEnv, modelById, reply, TEST_KEY } from "./harness.ts";
import type { Env } from "./harness.ts";
import { rmrf } from "./support.ts";

const body = (over: Partial<ChatBody> = {}): ChatBody => ({
  model: DEEPSEEK.id,
  max_tokens: 8000,
  messages: [{ role: "user", content: "hello" }],
  tools: [],
  ...over,
});
const withEnv = async (o: Parameters<typeof makeEnv>[0], fn: (e: Env) => Promise<void>): Promise<void> => {
  const e = makeEnv(o);
  try {
    await fn(e);
  } finally {
    rmrf(e.dir);
  }
};
const ctx = (e: Env) => ({ ...e.deps, cfg: e.cfg });

test("the cap refuses the next call without calling fetch; worstEur uses the highest time-of-day override", async () => {
  const b = body();
  const bytes = Buffer.byteLength(JSON.stringify(b));
  const bounds = priceBounds(DEEPSEEK, undefined, 0.02)!;
  assert.equal(bounds.promptMax, 0.00000056, "the highest override, not the base price");
  const worst = worstCaseEur({ model: DEEPSEEK.id, bounds, bodyBytes: bytes, maxTokens: 8000, webSearchOn: false, webSearchMaxCalls: 5, usdToEur: 1 });
  await withEnv({ capEur: worst * 0.999 }, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    await assert.rejects(chat(b, ctx(e)), (x: unknown) => x instanceof SpendError && x.code === "cap_reached");
    assert.equal(e.fake.seen.length, 0, "no fetch at all");
    assert.equal(e.ledger.rows().length, 0);
  });
  await withEnv({ capEur: worst * 1.001 }, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    const r = await chat(b, ctx(e));
    assert.equal(e.fake.seen.length, 1);
    assert.equal(r.costSource, "usage");
    assert.equal(r.costUsd, 0.0004213);
  });
});

test("the cap check counts what is already spent this month", async () => {
  await withEnv({ capEur: 0.01 }, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    e.ledger.record({ ts: "", month: "2026-11", questionId: null, round: 1, genId: null, model: "m", promptTokens: 0, completionTokens: 0, reasoningTokens: 0, cachedTokens: 0, cacheWriteTokens: 0, webSearchCalls: 0, costUsd: 0.0099, costEur: 0.0099, costSource: "usage", estimated: false });
    await assert.rejects(chat(body(), ctx(e)), (x: unknown) => x instanceof SpendError && x.code === "cap_reached");
    assert.equal(e.fake.seen.length, 0);
  });
});

test("a model without listed prices is refused before any fetch", async () => {
  await withEnv({ model: modelById("example/no-prices") }, async (e) => {
    await assert.rejects(chat(body({ model: "example/no-prices" }), ctx(e)), (x: unknown) => x instanceof SpendError && x.code === "no_prices" && /No listed prices for example\/no-prices/.test(x.message));
    assert.equal(e.fake.seen.length, 0);
  });
});

test("two asks race at the cap boundary: exactly one calls fetch", async () => {
  const b = body();
  const bounds = priceBounds(DEEPSEEK, undefined, 0.02)!;
  const worst = worstCaseEur({ model: DEEPSEEK.id, bounds, bodyBytes: Buffer.byteLength(JSON.stringify(b)), maxTokens: 8000, webSearchOn: false, webSearchMaxCalls: 5, usdToEur: 1 });
  await withEnv({ capEur: worst * 1.5 }, async (e) => {
    e.fake.chat.push(async () => {
      await new Promise((r) => setTimeout(r, 20));
      return chatFixture("chat-no-tool-call.json", (j) => (j.usage.cost = worst * 0.9));
    });
    const results = await Promise.allSettled([chat(b, ctx(e)), chat(b, ctx(e))]);
    assert.equal(results.filter((r) => r.status === "fulfilled").length, 1);
    assert.equal(results.filter((r) => r.status === "rejected").length, 1);
    assert.equal(e.fake.chatCalls().length, 1);
  });
});

test("request: Authorization, Content-Type, title and user agent headers; no HTTP-Referer; key only in the header", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    await chat(body(), ctx(e));
    const s = e.fake.chatCalls()[0];
    assert.equal(s.url, "https://openrouter.ai/api/v1/chat/completions");
    assert.equal(s.headers.Authorization, `Bearer ${TEST_KEY}`);
    assert.equal(s.headers["Content-Type"], "application/json");
    assert.equal(s.headers["X-OpenRouter-Title"], "Azeroth Oracle");
    assert.equal(s.headers["User-Agent"], "azeroth-oracle-companion/0.1");
    assert.ok(!("HTTP-Referer" in s.headers));
    assert.ok(!s.body!.includes(TEST_KEY) && !s.url.includes(TEST_KEY));
    assert.ok(e.logs.every((l) => !JSON.stringify(l).includes(TEST_KEY)));
  });
});

test("no key: refused before any fetch", async () => {
  await withEnv({ key: null }, async (e) => {
    await assert.rejects(chat(body(), ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "no_key");
    assert.equal(e.fake.seen.length, 0);
  });
});

test("cost: usage.cost is used when reported and recorded with its tokens", async () => {
  await withEnv({ usdToEur: 0.9 }, async (e) => {
    e.fake.chat.push(chatFixture("chat-annotations.json"));
    const r = await chat(body(), { ...ctx(e), questionId: "q1795392000-7", round: 2 });
    assert.deepEqual([r.costSource, r.estimated, r.genId], ["usage", false, "gen-1795392005-ffffffffff"]);
    const row = e.ledger.rows()[0];
    assert.equal(row.costUsd, 0.0004213);
    assert.ok(Math.abs(row.costEur - 0.0004213 * 0.9) < 1e-12);
    assert.deepEqual([row.questionId, row.round, row.promptTokens, row.completionTokens, row.reasoningTokens, row.webSearchCalls, row.month], ["q1795392000-7", 2, 1200, 310, 40, 1, "2026-11"]);
    assert.deepEqual(r.annotations.map((a) => a.url), ["https://worldofwarcraft.blizzard.com/en-us/news/24000001", "https://worldofwarcraft.blizzard.com/en-us/news/24000001", "https://example.org/guides/blacksmithing"]);
  });
});

test("missing cost: the generation lookup gives costSource generation", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-cost.json"));
    e.fake.generation.push(fixtureGeneration());
    const r = await chat(body(), ctx(e));
    assert.deepEqual([r.costSource, r.estimated, r.costUsd], ["generation", false, 0.000318]);
    const lookup = e.fake.seen.find((s) => s.url.includes("/generation?"))!;
    assert.equal(lookup.url, "https://openrouter.ai/api/v1/generation?id=gen-1795392004-eeeeeeeeee");
    assert.equal(lookup.headers.Authorization, `Bearer ${TEST_KEY}`);
    assert.deepEqual(e.sleeps, [1000]);
    const row = e.ledger.rows()[0];
    assert.deepEqual([row.costSource, row.estimated, row.costUsd], ["generation", false, 0.000318]);
  });
});

function fixtureGeneration(): Record<string, unknown> {
  return JSON.parse(fs.readFileSync(new URL("../../tests/fixtures/openrouter/generation.json", import.meta.url), "utf8"));
}

test("missing cost: a lag then a good answer; three tries 1, 2 and 4 seconds apart", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-cost.json"));
    e.fake.generation.push(reply({ error: { message: "not found yet" } }, 404), reply({ error: {} }, 404), fixtureGeneration());
    const r = await chat(body(), ctx(e));
    assert.equal(r.costSource, "generation");
    assert.deepEqual(e.sleeps, [1000, 2000, 4000]);
  });
});

test("missing cost: a failing lookup records worst-case, estimated, from the counted tokens", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-cost.json"));
    e.fake.generation.push(reply({ error: { message: "boom" } }, 500));
    const r = await chat(body(), ctx(e));
    assert.deepEqual([r.costSource, r.estimated], ["worst-case", true]);
    const b = priceBounds(DEEPSEEK, undefined, 0.02)!;
    const expected = worstCaseUsdFromUsage(b, { promptTokens: 1200, completionTokens: 310, webSearchCalls: 0 });
    assert.ok(Math.abs(r.costUsd - expected) < 1e-12);
    assert.equal(e.fake.seen.filter((s) => s.url.includes("/generation?")).length, 3);
    const row = e.ledger.rows()[0];
    assert.deepEqual([row.costSource, row.estimated], ["worst-case", true]);
  });
});

test("missing cost and no usage at all: the pre-request worst case stands, flagged estimated", async () => {
  await withEnv({ usdToEur: 0.9 }, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-cost.json", (j) => { delete j.usage; delete j.id; }));
    const b = body();
    const r = await chat(b, ctx(e));
    const bounds = priceBounds(DEEPSEEK, undefined, 0.02)!;
    const worstEur = worstCaseEur({ model: DEEPSEEK.id, bounds, bodyBytes: Buffer.byteLength(JSON.stringify(b)), maxTokens: 8000, webSearchOn: false, webSearchMaxCalls: 5, usdToEur: 0.9 });
    assert.equal(r.costSource, "worst-case");
    assert.ok(Math.abs(r.costEur - worstEur) < 1e-12);
    assert.equal(e.fake.seen.filter((s) => s.url.includes("/generation?")).length, 0, "no id, no lookup");
  });
});

test("worst case with web search on counts the reported searches, else webSearchMaxCalls", async () => {
  const ws = [{ type: "openrouter:web_search", parameters: { max_results: 5 } }];
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-cost.json"));
    e.fake.generation.push(reply({}, 500));
    const r = await chat(body({ tools: ws }), ctx(e));
    const b = priceBounds(DEEPSEEK, undefined, 0.02)!;
    assert.ok(Math.abs(r.costUsd - worstCaseUsdFromUsage(b, { promptTokens: 1200, completionTokens: 310, webSearchCalls: 5 })) < 1e-12);
    assert.equal(e.ledger.rows()[0].webSearchCalls, 5);
  });
});

test("errors: 401 and 403 stop without retry and name the key page; the key is scrubbed from the provider text", async () => {
  for (const status of [401, 403]) {
    await withEnv({}, async (e) => {
      e.fake.chat.push(reply({ error: { message: `bad key ${TEST_KEY} for /Users/testuser/x` } }, status));
      await assert.rejects(chat(body(), ctx(e)), (x: unknown) => {
        assert.ok(x instanceof ProviderError);
        assert.equal(x.status, status);
        assert.match(x.message, /Check your OpenRouter key on the helper page/);
        assert.ok(!x.message.includes(TEST_KEY), "key scrubbed");
        assert.ok(!x.message.includes("/Users/testuser"), "paths scrubbed");
        return true;
      });
      assert.equal(e.fake.chatCalls().length, 1);
      assert.equal(e.ledger.rows().length, 0);
    });
  }
});

test("errors: 402 stops without retry; 404 no endpoints names data collection", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(reply({ error: { message: "Insufficient credits" } }, 402));
    await assert.rejects(chat(body(), ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "payment_required" && /no credit/.test(x.message));
    assert.equal(e.fake.chatCalls().length, 1);
  });
  await withEnv({}, async (e) => {
    e.fake.chat.push(reply({ error: { message: "No endpoints found matching your data policy (Zero data retention)" } }, 404));
    await assert.rejects(chat(body(), ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "no_endpoints" && x.message === "This model is not available with data collection denied; pick another model.");
  });
});

test("errors: 429, 502 and 503 retry twice honouring Retry-After, then succeed or give up", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(reply({ error: { message: "slow down" } }, 429, { "Retry-After": "3" }), reply({ error: {} }, 502), chatFixture("chat-no-tool-call.json"));
    const r = await chat(body(), ctx(e));
    assert.equal(r.costSource, "usage");
    assert.equal(e.fake.chatCalls().length, 3);
    assert.equal(e.sleeps[0], 3000, "Retry-After honoured");
    assert.equal(e.ledger.rows().length, 1, "only the answered response is a row");
  });
  await withEnv({}, async (e) => {
    e.fake.chat.push(reply({ error: { message: "down" } }, 503));
    await assert.rejects(chat(body(), ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "server_error");
    assert.equal(e.fake.chatCalls().length, 3, "one try and two retries");
  });
});

test("each retry passes the cap check again", async () => {
  const b = body();
  const worst = worstCaseEur({ model: DEEPSEEK.id, bounds: priceBounds(DEEPSEEK, undefined, 0.02)!, bodyBytes: Buffer.byteLength(JSON.stringify(b)), maxTokens: 8000, webSearchOn: false, webSearchMaxCalls: 5, usdToEur: 1 });
  await withEnv({ capEur: worst * 1.01 }, async (e) => {
    e.fake.chat.push(async () => {
      // another request spends the budget while this one waits to retry
      e.ledger.record({ ts: "", month: "2026-11", questionId: null, round: 1, genId: null, model: "m", promptTokens: 0, completionTokens: 0, reasoningTokens: 0, cachedTokens: 0, cacheWriteTokens: 0, webSearchCalls: 0, costUsd: worst, costEur: worst, costSource: "usage", estimated: false });
      return reply({ error: {} }, 429);
    });
    await assert.rejects(chat(b, ctx(e)), (x: unknown) => x instanceof SpendError && x.code === "cap_reached");
    assert.equal(e.fake.chatCalls().length, 1);
  });
});

test("HTTP 200 with body.error ends the question with one worst-case row; finish_reason length with no content is an error but billed", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(reply({ error: { message: "upstream blew up", code: 500 } }));
    const b = body();
    await assert.rejects(chat(b, ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "provider_error" && /upstream blew up/.test(x.message));
    const rows = e.ledger.rows();
    assert.equal(rows.length, 1, "a 200 response may be billed: it gets a row");
    assert.deepEqual([rows[0].costSource, rows[0].estimated], ["worst-case", true]);
    assert.ok(Math.abs(rows[0].costEur - preRequestWorstEur(b)) < 1e-12, "no usage: the pre-request worst case");
  });
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json", (j) => { j.choices[0].finish_reason = "length"; j.choices[0].message.content = ""; }));
    await assert.rejects(chat(body(), ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "length");
    assert.equal(e.ledger.rows().length, 1, "tokens were spent");
  });
});

test("a transport failure and a timeout are reported, not thrown raw", async () => {
  await withEnv({}, async (e) => {
    e.deps.fetch = async () => { throw new TypeError(`fetch failed for ${TEST_KEY}`); };
    await assert.rejects(chat(body(), ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "network" && !x.message.includes(TEST_KEY));
    e.deps.fetch = async () => { throw Object.assign(new Error("t"), { name: "TimeoutError" }); };
    await assert.rejects(chat(body(), ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "timeout");
  });
});

function preRequestWorstEur(b: ChatBody, usdToEur = 1): number {
  const bounds = priceBounds(DEEPSEEK, undefined, 0.02)!;
  return worstCaseEur({ model: DEEPSEEK.id, bounds, bodyBytes: Buffer.byteLength(JSON.stringify(b)), maxTokens: b.max_tokens, webSearchOn: false, webSearchMaxCalls: 5, usdToEur });
}

const hang: () => Promise<Response> = () => new Promise<Response>(() => {});

test("billed failures: a timeout after sending leaves exactly one estimated row at the pre-request worst case", async () => {
  await withEnv({ usdToEur: 0.9 }, async (e) => {
    e.cfg.requestTimeoutMs = 30;
    e.fake.chat.push(hang);
    const b = body();
    await assert.rejects(chat(b, ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "timeout");
    assert.equal(e.fake.chatCalls().length, 1, "no retry");
    const rows = e.ledger.rows();
    assert.equal(rows.length, 1);
    assert.deepEqual([rows[0].costSource, rows[0].estimated, rows[0].genId], ["worst-case", true, null]);
    assert.ok(Math.abs(rows[0].costEur - preRequestWorstEur(b, 0.9)) < 1e-12);
    assert.ok(Math.abs(rows[0].costUsd - preRequestWorstEur(b, 0.9) / 0.9) < 1e-12);
  });
});

test("billed failures: a body that cannot be read, a truncated 200 body and a 200 without a message each leave one row", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(new Response(new ReadableStream({ start: (c) => c.error(new Error("connection reset")) }), { status: 200 }));
    const b = body();
    await assert.rejects(chat(b, ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "network");
    const rows = e.ledger.rows();
    assert.equal(rows.length, 1);
    assert.deepEqual([rows[0].costSource, rows[0].estimated], ["worst-case", true]);
    assert.ok(Math.abs(rows[0].costEur - preRequestWorstEur(b)) < 1e-12);
  });
  await withEnv({}, async (e) => {
    e.fake.chat.push(new Response(new ReadableStream({ start: (c) => c.error(new Error("connection reset")) }), { status: 401 }));
    await assert.rejects(chat(body(), ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "network");
    assert.equal(e.ledger.rows().length, 0, "a refused (non-200) request is not billed, even when its body is cut off");
  });
  await withEnv({}, async (e) => {
    e.fake.chat.push(new Response('{"id":"gen-cut","choices":[{"message":{"content":"half', { status: 200 }));
    const b = body();
    await assert.rejects(chat(b, ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "bad_response");
    const rows = e.ledger.rows();
    assert.equal(rows.length, 1);
    assert.deepEqual([rows[0].costSource, rows[0].estimated], ["worst-case", true]);
    assert.ok(Math.abs(rows[0].costEur - preRequestWorstEur(b)) < 1e-12);
    assert.equal(e.fake.chatCalls().length, 1);
  });
  await withEnv({}, async (e) => {
    e.fake.chat.push(reply({ id: "gen-nomsg", choices: [], usage: { prompt_tokens: 5000, completion_tokens: 7000 } }));
    await assert.rejects(chat(body(), ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "bad_response");
    const rows = e.ledger.rows();
    assert.equal(rows.length, 1);
    const expected = worstCaseUsdFromUsage(priceBounds(DEEPSEEK, undefined, 0.02)!, { promptTokens: 5000, completionTokens: 7000, webSearchCalls: 0 });
    assert.deepEqual([rows[0].costSource, rows[0].estimated, rows[0].genId, rows[0].promptTokens, rows[0].completionTokens], ["worst-case", true, "gen-nomsg", 5000, 7000]);
    assert.ok(Math.abs(rows[0].costUsd - expected) < 1e-12, "worst case from the reported usage");
    assert.equal(e.fake.seen.filter((s) => s.url.includes("/generation?")).length, 0);
  });
});

test("billed failures: a 200 with body.error and usage.cost records that cost once, not estimated", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(reply({ id: "gen-err", error: { message: "upstream died", code: 502 }, usage: { prompt_tokens: 5000, completion_tokens: 7000, cost: 0.01 } }));
    await assert.rejects(chat(body(), ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "provider_error");
    const rows = e.ledger.rows();
    assert.equal(rows.length, 1);
    assert.deepEqual([rows[0].costUsd, rows[0].costSource, rows[0].estimated, rows[0].genId], [0.01, "usage", false, "gen-err"]);
    assert.equal(e.logs.at(-1)!.costUsd, 0.01, "the outbound log carries the cost");
  });
});

test("billed failures: once failed rows reach the cap the next ask is refused without fetch", async () => {
  const b = body();
  const worst = preRequestWorstEur(b);
  await withEnv({ capEur: worst * 1.5 }, async (e) => {
    e.cfg.requestTimeoutMs = 30;
    e.fake.chat.push(hang);
    await assert.rejects(chat(b, ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "timeout");
    await assert.rejects(chat(b, ctx(e)), (x: unknown) => x instanceof SpendError && x.code === "cap_reached");
    assert.equal(e.fake.chatCalls().length, 1, "the second request is never sent");
    assert.equal(e.ledger.rows().length, 1);
  });
});

test("billed failures: a connection that was never made (refused, DNS) leaves no row", async () => {
  for (const code of ["ECONNREFUSED", "ENOTFOUND"]) {
    await withEnv({}, async (e) => {
      e.deps.fetch = async () => { throw new TypeError("fetch failed", { cause: Object.assign(new Error(code), { code }) }); };
      await assert.rejects(chat(body(), ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "network");
      assert.equal(e.ledger.rows().length, 0, code);
    });
  }
});

test("billed failures: retried 429s add no row, a later timeout adds exactly one", async () => {
  await withEnv({}, async (e) => {
    e.cfg.requestTimeoutMs = 30;
    e.fake.chat.push(reply({ error: {} }, 429), hang);
    await assert.rejects(chat(body(), ctx(e)), (x: unknown) => x instanceof ProviderError && x.code === "timeout");
    assert.equal(e.fake.chatCalls().length, 2);
    assert.equal(e.ledger.rows().length, 1);
  });
});

test("the outbound log keeps the redacted body, no headers, and the cost", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    await chat(body({ messages: [{ role: "user", content: "see /Users/testuser/secret and WOWACC77 and Thrall#1234" }] }), ctx(e));
    const rec = e.logs[0];
    assert.ok(!rec.body.includes("/Users/testuser") && !rec.body.includes("WOWACC77") && !rec.body.includes("Thrall#1234"));
    assert.ok(rec.redactions.path >= 1 && rec.redactions.account >= 1 && rec.redactions.battletag >= 1);
    assert.deepEqual([rec.status, rec.costUsd, rec.genId, rec.model], [200, 0.0004213, "gen-1795392002-cccccccccc", DEEPSEEK.id]);
    assert.ok(!("headers" in rec));
    assert.equal(e.fake.chatCalls()[0].body, rec.body, "what was sent is what was logged");
  });
});

test("generationCost and verifyKey use the key only in the header", async () => {
  await withEnv({}, async (e) => {
    e.fake.generation.push(fixtureGeneration());
    assert.equal(await generationCost("gen-1", ctx(e)), 0.000318);
    e.fake.seen.length = 0;
    e.deps.fetch = async (url, init) => { e.fake.seen.push({ url, method: init?.method ?? "GET", headers: init?.headers as Record<string, string>, body: null }); return reply({ data: {} }, 200); };
    assert.equal(await verifyKey(ctx(e)), true);
    assert.equal(e.fake.seen[0].url, "https://openrouter.ai/api/v1/key");
    assert.equal(e.fake.seen[0].headers.Authorization, `Bearer ${TEST_KEY}`);
    e.deps.fetch = async () => reply({}, 401);
    assert.equal(await verifyKey(ctx(e)), false);
    e.deps.fetch = async () => reply({}, 500);
    assert.equal(await verifyKey(ctx(e)), null);
  });
});
