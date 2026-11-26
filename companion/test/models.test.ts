import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";
import { priceBounds, listModels, loadModels, modelInfo, modelsCacheFile, requestOptions, resolveModel } from "../src/models.ts";
import type { ModelsDeps } from "../src/models.ts";
import { makeRedactor } from "../src/redact.ts";
import { DEEPSEEK, fakeTransport, fixtureJson, reply, SONNET, TEST_KEY } from "./harness.ts";
import { rmrf, tmpDir } from "./support.ts";

function setup(over: Partial<ModelsDeps["cfg"]> = {}): { deps: ModelsDeps; fake: ReturnType<typeof fakeTransport>; clock: { ms: number }; dir: string } {
  const dir = tmpDir("oracle-models-");
  const fake = fakeTransport();
  const clock = { ms: 1_800_000_000_000 };
  const deps: ModelsDeps = {
    fetch: fake.fetch,
    redact: makeRedactor({ accounts: [], home: "/Users/testuser", wowDir: null, key: TEST_KEY, platform: "darwin" }),
    cfg: { baseUrl: "https://openrouter.ai/api/v1", dataDir: path.join(dir, "data"), modelsCacheSec: 86400, requestTimeoutMs: 5000, ...over },
    now: () => clock.ms,
  };
  return { deps, fake, clock, dir };
}

test("the models filter keeps only tool-capable models, sorted by name", async () => {
  const s = setup();
  try {
    s.fake.models.push(fixtureJson("models.json"));
    const list = await listModels(s.deps);
    assert.deepEqual(list.map((m) => m.id), ["anthropic/claude-sonnet-5.5", "deepseek/deepseek-v4.1-flash-1017", "example/no-prices"]);
    assert.ok(list.every((m) => m.supportedParameters.includes("tools")));
    assert.ok(!list.some((m) => m.id === "example/chat-only"));
    assert.equal(modelInfo("example/chat-only")?.id, "example/chat-only", "modelInfo still knows unlisted-in-picker models");
    assert.equal(modelInfo("nope/none"), null);
  } finally {
    rmrf(s.dir);
  }
});

test("the listing is fetched without a key, cached under dataDir and reused until it expires", async () => {
  const s = setup({ modelsCacheSec: 100 });
  try {
    s.fake.models.push(fixtureJson("models.json"));
    const a = await loadModels(s.deps);
    assert.equal(s.fake.seen.length, 1);
    const req = s.fake.seen[0];
    assert.equal(req.url, "https://openrouter.ai/api/v1/models");
    assert.ok(!("Authorization" in req.headers), "public: no key");
    assert.ok(fs.existsSync(modelsCacheFile(s.deps.cfg.dataDir)));
    const b = await loadModels(s.deps);
    assert.equal(s.fake.seen.length, 1, "served from the cache");
    assert.deepEqual(b.models, a.models);
    assert.equal(b.fetchedAt, a.fetchedAt);
    s.clock.ms += 99_000;
    await loadModels(s.deps);
    assert.equal(s.fake.seen.length, 1);
    s.clock.ms += 2_000;
    await loadModels(s.deps);
    assert.equal(s.fake.seen.length, 2, "expired: fetched again");
    await loadModels(s.deps, { refresh: true });
    assert.equal(s.fake.seen.length, 3, "refresh forces a fetch");
    assert.ok(!fs.readFileSync(modelsCacheFile(s.deps.cfg.dataDir), "utf8").includes(TEST_KEY));
  } finally {
    rmrf(s.dir);
  }
});

test("the cache survives a process restart and keeps the prices and overrides", async () => {
  const s = setup();
  try {
    s.fake.models.push(fixtureJson("models.json"));
    await loadModels(s.deps);
    const again = setup();
    again.deps.cfg.dataDir = s.deps.cfg.dataDir;
    again.deps.now = s.deps.now;
    const list = await loadModels(again.deps);
    assert.equal(again.fake.seen.length, 0);
    const ds = list.models.find((m) => m.id === DEEPSEEK.id)!;
    assert.deepEqual(ds, DEEPSEEK);
    rmrf(again.dir);
  } finally {
    rmrf(s.dir);
  }
});

test("a failing fetch serves an older cache; with no cache the error is thrown; another baseUrl does not reuse the cache", async () => {
  const s = setup({ modelsCacheSec: 10 });
  try {
    s.fake.models.push(fixtureJson("models.json"));
    await loadModels(s.deps);
    s.clock.ms += 60_000;
    s.fake.models.length = 0;
    s.fake.models.push(reply({ error: "down" }, 503));
    const stale = await loadModels(s.deps);
    assert.equal(stale.models.length, 4);
    const other = { ...s.deps, cfg: { ...s.deps.cfg, baseUrl: "https://gateway.example.net/v1" } };
    await assert.rejects(loadModels(other), /HTTP 503/);
    assert.equal(s.fake.seen.at(-1)!.url, "https://gateway.example.net/v1/models");
  } finally {
    rmrf(s.dir);
  }
});

test("resolveModel: a listed model, an unknown id on OpenRouter (null), a gateway stand-in", async () => {
  const s = setup();
  try {
    s.fake.models.push(fixtureJson("models.json"));
    assert.deepEqual(await resolveModel(s.deps, DEEPSEEK.id), DEEPSEEK);
    assert.equal(await resolveModel(s.deps, "nope/none"), null);
    const gw = { ...s.deps, cfg: { ...s.deps.cfg, baseUrl: "https://gateway.example.net/v1", dataDir: path.join(s.dir, "gw") } };
    s.fake.models.length = 0;
    s.fake.models.push(reply({}, 404));
    const m = await resolveModel(gw, "my/model");
    assert.deepEqual([m?.id, m?.pricing, m?.supportedParameters.includes("tools")], ["my/model", null, true]);
  } finally {
    rmrf(s.dir);
  }
});

const CFG = { maxTokens: 8000, reasoningEffort: "low", baseUrl: "https://openrouter.ai/api/v1" };

test("requestOptions: each field comes from the listing and the extras", () => {
  assert.deepEqual(requestOptions(DEEPSEEK, null, CFG), {
    maxTokens: 8000,
    toolChoice: true,
    cacheControl: false,
    reasoning: { effort: "low" },
    provider: { data_collection: "deny", require_parameters: true },
  });
  const sonnet = requestOptions(SONNET, { cacheControl: true, provider: { only: ["anthropic"], allow_fallbacks: false }, maxTokens: 4000 }, CFG);
  assert.equal(sonnet.cacheControl, true);
  assert.equal(sonnet.maxTokens, 4000);
  assert.deepEqual(sonnet.provider, { data_collection: "deny", require_parameters: true, only: ["anthropic"], allow_fallbacks: false });
  const noReasoning = requestOptions({ supportedParameters: ["tools"] }, null, CFG);
  assert.ok(!("reasoning" in noReasoning) && noReasoning.toolChoice === false);
  assert.ok(!("reasoning" in requestOptions(DEEPSEEK, { reasoningEffort: null }, CFG)));
  assert.deepEqual(requestOptions(DEEPSEEK, { reasoningEffort: "high" }, CFG).reasoning, { effort: "high" });
  assert.ok(!("provider" in requestOptions(DEEPSEEK, { provider: { only: ["x"] } }, { ...CFG, baseUrl: "https://gateway.example.net/v1" })), "no provider field outside OpenRouter");
});

test("priceBounds reads the override fields OpenRouter really publishes (utc_days, utc_start, utc_end, min_prompt_tokens)", () => {
  const ds = DEEPSEEK.pricing as { overrides: Array<Record<string, unknown>> };
  assert.ok(ds.overrides.some((o) => Array.isArray(o.utc_days) && typeof o.utc_start === "number" && typeof o.utc_end === "number"));
  assert.ok(ds.overrides.some((o) => typeof o.min_prompt_tokens === "number"));
  const tiered = { pricing: { prompt: "0.000001", completion: "0.000002", overrides: [{ min_prompt_tokens: 272000, prompt: "0.000016", completion: "0.00006", input_cache_write: "0.00002" }] } };
  assert.deepEqual(priceBounds(tiered, null, 0.02), { promptMax: 0.00002, completionMax: 0.00006, requestMax: 0, webSearch: 0.02 });
});

const cached = new URL("../../.cache/openrouter/models.json", import.meta.url);
test("every tool-capable model in a real public listing (when cached locally) has price bounds", { skip: fs.existsSync(cached) ? false : "no cached listing" }, async () => {
  const { parseModelsListing, priceBounds, toolCapable } = await import("../src/models.ts");
  const list = toolCapable(parseModelsListing(JSON.parse(fs.readFileSync(cached, "utf8"))));
  assert.ok(list.length > 50);
  // routers publish "-1" (price decided per request): they have no bound and the cap refuses them, as 12.4 says
  const noPrice = list.filter((m) => priceBounds(m) === null);
  assert.ok(noPrice.every((m) => (m.pricing as { prompt?: string } | null)?.prompt === "-1"), noPrice.map((m) => m.id).join(", "));
});
