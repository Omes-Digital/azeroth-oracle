// The price files in the running helper (contract 12.2, 12.3, 12.5, 12.6, 12.9): the settings, what leaves the
// machine with the feature on and off, the merged price book of a question, and the feed that keeps the files and
// the game's copy current. No test downloads anything: every reply comes from the fake transport, and every number
// is made up.

import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as http from "node:http";
import * as path from "node:path";
import { spawn } from "node:child_process";
import { answer } from "../src/agent.ts";
import { loadConfig } from "../src/config.ts";
import { NEWS_HOSTS } from "../src/fetchnews.ts";
import { PriceFeed } from "../src/pricefeed.ts";
import { checkPriceFileText, GIT_TREE_NOTE, priceStubText } from "../src/pricefile.ts";
import { makeRedactor } from "../src/redact.ts";
import { loadUserConfig } from "../src/settings.ts";
import { REALM_HEADER, REGION_HEADER, TSM_HOST, TSM_USER_AGENT, TsmData } from "../src/tsmdata.ts";
import { chatFixture, fixtureJson, makeEnv, SNAPSHOT, TEST_KEY } from "./harness.ts";
import type { Seen } from "./harness.ts";
import { makeKit } from "./serverkit.ts";
import type { Kit } from "./serverkit.ts";
import { readText, repoRoot, rmrf, tmpDir, walk } from "./support.ts";

const STAMP = "2026-11-22T22:00:00Z";
const STAMP_SEC = Date.parse(STAMP) / 1000;
const realmCsv = (rows: string[] = [`2840,Copper Bar,1000,900,980,950,${STAMP}`, `2589,Linen Cloth,40,0,35,45,${STAMP}`]): string => [REALM_HEADER.join(","), ...rows].join("\n") + "\n";
const regionCsv = (rows: string[] = [`2840,Copper Bar,1100,1050,950,0.412,8200.5,${STAMP}`, `9999,Made Up,400,0,380,0.05,3.1,${STAMP}`]): string =>
  [REGION_HEADER.join(","), ...rows].join("\n") + "\n";

/** Answers the price file requests of the fake transport: a CSV with an ETag, 304 to a conditional request. */
function serveFiles(k: { e: { fake: { tsm: unknown[] } } }): void {
  k.e.fake.tsm.push((req: Seen) => {
    if (req.headers["If-None-Match"]) return new Response(null, { status: 304 });
    return new Response(req.url.endsWith("/region/items.csv") ? regionCsv() : realmCsv(), { status: 200, headers: { "content-type": "text/csv", etag: '"v1"' } });
  });
}

const tsmSeen = (k: Kit): Seen[] => k.e.fake.seen.filter((s) => s.url.includes("tradeskillmaster"));
const stubFile = (k: Kit): string => path.join(k.addonDir, "PublicPrices.lua");

async function withKit(o: Parameters<typeof makeKit>[0], fn: (k: Kit, feed: PriceFeed) => Promise<void>): Promise<void> {
  const k = await makeKit(o);
  fs.writeFileSync(stubFile(k), priceStubText());
  const feed = new PriceFeed({ cfg: k.e.cfg, tsm: k.e.deps.tsm!, getEntries: () => k.entries.value, platform: { platform: process.platform, env: {}, homedir: k.e.dir }, now: () => k.e.now.ms, log: () => {} });
  try {
    await fn(k, feed);
  } finally {
    feed.stop();
    await k.close();
  }
}

// ---------------------------------------------------------------------------------------------
// settings

test("settings: the price files are off by default; region and realm type are validated, saved and removed", async () => {
  await withKit({ savedvars: "pending.lua" }, async (k) => {
    const g = (await k.call("GET", "/api/settings")).json;
    assert.equal(g.tsmRegion, "");
    assert.equal(g.tsmRealm, "");
    assert.deepEqual(g.tsm, { credit: "Pricing data from TradeSkillMaster", files: [], factions: ["alliance"], gameFile: null });
    assert.equal(k.e.deps.tsm!.enabled(), false);

    for (const [body, field] of [
      [{ tsmRegion: "xx" }, "tsmRegion"],
      [{ tsmRegion: "EU" }, "tsmRegion"],
      [{ tsmRegion: 5 }, "tsmRegion"],
      [{ tsmRegion: null }, "tsmRegion"],
      [{ tsmRegion: "eu/../x" }, "tsmRegion"],
      [{ tsmRealm: "hardcore" }, "tsmRealm"],
      [{ tsmRealm: ["normal"] }, "tsmRealm"],
      [{ tsmRegion: "eu", tsmRealm: "nope" }, "tsmRealm"],
    ] as const) {
      const r = await k.call("POST", "/api/settings", body);
      assert.equal(r.status, 400, JSON.stringify(body));
      assert.equal(r.json.error.field, field);
    }
    assert.equal(k.e.cfg.tsmRegion, "", "a refused value changes nothing");
    assert.equal(loadUserConfig(k.e.cfg.configDir).tsmRegion, undefined);

    // one of the two is not enough to turn it on
    assert.equal((await k.call("POST", "/api/settings", { tsmRegion: "eu" })).json.tsmRegion, "eu");
    assert.equal(k.e.deps.tsm!.enabled(), false);
    const on = (await k.call("POST", "/api/settings", { tsmRealm: "roleplay-pvp" })).json;
    assert.deepEqual([on.tsmRegion, on.tsmRealm], ["eu", "roleplay-pvp"]);
    assert.equal(k.e.deps.tsm!.enabled(), true);
    assert.deepEqual([loadUserConfig(k.e.cfg.configDir).tsmRegion, loadUserConfig(k.e.cfg.configDir).tsmRealm], ["eu", "roleplay-pvp"]);
    // the next start reads them from the user config
    const again = loadConfig({ ORACLE_CONFIG_DIR: k.e.cfg.configDir }, { platform: "darwin", env: {}, homedir: k.e.dir }, { dotenvFile: null });
    assert.deepEqual([again.tsmRegion, again.tsmRealm], ["eu", "roleplay-pvp"]);

    // "" turns it off and removes the choice
    const off = (await k.call("POST", "/api/settings", { tsmRegion: "", tsmRealm: "" })).json;
    assert.deepEqual([off.tsmRegion, off.tsmRealm], ["", ""]);
    assert.equal(k.e.deps.tsm!.enabled(), false);
    assert.equal(loadUserConfig(k.e.cfg.configDir).tsmRegion, undefined);
    assert.equal(loadUserConfig(k.e.cfg.configDir).tsmRealm, undefined);
    assert.equal(tsmSeen(k).length, 0, "saving a setting fetches nothing by itself in this kit");
  });
});

test("settings: a user config with an unknown region or realm type leaves the feature off", () => {
  const dir = tmpDir("oracle-tsmcfg-");
  try {
    fs.writeFileSync(path.join(dir, "config.json"), JSON.stringify({ v: 1, tsmRegion: "eu; rm -rf", tsmRealm: 7 }));
    const c = loadConfig({ ORACLE_CONFIG_DIR: dir }, { platform: "darwin", env: {}, homedir: dir }, { dotenvFile: null });
    assert.deepEqual([c.tsmRegion, c.tsmRealm], ["", ""]);
  } finally {
    rmrf(dir);
  }
});

test("settings: the page is told when the choice changed, and whether it was turned off", async () => {
  const k = await makeKit({ savedvars: "pending.lua" });
  const changes: Array<{ off: boolean }> = [];
  const { startServer } = await import("../src/server.ts");
  const srv = await startServer(k.e.cfg, k.e.deps, { env: {}, platform: { platform: process.platform, env: {}, homedir: k.e.dir }, now: () => k.e.now.ms, onPriceFiles: (c) => void changes.push(c) });
  try {
    const post = (body: unknown): Promise<Response> =>
      fetch(`http://127.0.0.1:${srv.port}/api/settings`, { method: "POST", headers: { "X-Oracle-Token": srv.token, "Content-Type": "application/json" }, body: JSON.stringify(body) });
    assert.equal((await post({ capEur: 5 })).status, 200);
    assert.deepEqual(changes, [], "another setting is not a change of the price files");
    assert.equal((await post({ tsmRegion: "us", tsmRealm: "normal" })).status, 200);
    assert.deepEqual(changes, [{ off: false }]);
    assert.equal((await post({ tsmRealm: "" })).status, 200);
    assert.deepEqual(changes, [{ off: false }, { off: true }]);
  } finally {
    await srv.close();
    await k.close();
  }
});

// ---------------------------------------------------------------------------------------------
// off: no new host, no new file

const hostOf = (url: string): string => new URL(url).host;

test("off (the default): asks, tool calls, a question from the game and the feed contact no new host and write no new file", async () => {
  await withKit({ savedvars: null }, async (k, feed) => {
    serveFiles(k); // a file would be served if anything asked for one
    k.e.fake.models.push(fixtureJson("models.json"));
    k.e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    feed.start();
    await feed.run();
    assert.equal((await k.call("POST", "/api/paste", { text: readText("codec", "valid-snap.ao1") })).status, 200);
    assert.equal((await k.call("POST", "/api/tool", { name: "profession_plan", args: { profession: "Blacksmithing" }, key: "Synthetic-Testchar" })).status, 200);
    assert.equal((await k.call("POST", "/api/ask", { question: "what next?", key: "Synthetic-Testchar" })).status, 200);
    k.feed("pending.lua");
    await k.queue.whenIdle();
    await feed.run();
    await feed.run();
    assert.equal((await k.call("GET", "/api/settings")).status, 200);

    assert.ok(k.e.fake.seen.length > 0);
    assert.deepEqual([...new Set(k.e.fake.seen.map((s) => hostOf(s.url)))], [hostOf(k.e.cfg.baseUrl)], "the model provider and nothing else");
    assert.ok(k.e.logs.every((r) => !r.url.includes("tradeskillmaster")));
    const files = walk(k.e.dataDir);
    assert.ok(!files.some((f) => f.startsWith("tsm")), files.join(","));
    assert.deepEqual(files.sort(), ["inbox-state.json", "ledger.jsonl"].filter((f) => files.includes(f)).sort(), "nothing but what the helper wrote before this unit: " + files.join(","));
    assert.equal(fs.readFileSync(stubFile(k), "utf8"), priceStubText(), "the shipped stub is untouched");
    assert.deepEqual(walk(k.addonDir).sort(), ["AzerothOracle.toc", "Inbox.lua", "PublicPrices.lua"]);
    // the price book of the tool call is the game's own, or none
    for (const c of (k.e.lua as any).calls) assert.equal(c.ctx.prices, undefined);
  });
});

test("off: main.ts for real leaves the data folder and the game's price file alone", async () => {
  const dir = tmpDir("oracle-main-tsm-");
  try {
    const wow = path.join(dir, "wow");
    const addonDir = path.join(wow, "Interface", "AddOns", "AzerothOracle");
    const sv = path.join(wow, "WTF", "Account", "WOWACC77", "SavedVariables");
    fs.mkdirSync(addonDir, { recursive: true });
    fs.mkdirSync(sv, { recursive: true });
    fs.copyFileSync(path.join(repoRoot, "tests", "fixtures", "savedvars", "pending-stale.lua"), path.join(sv, "AzerothOracle.lua"));
    fs.writeFileSync(path.join(addonDir, "PublicPrices.lua"), priceStubText());
    const env: Record<string, string> = {
      PATH: process.env.PATH ?? "",
      ORACLE_PORT: "0",
      ORACLE_CONFIG_DIR: path.join(dir, "cfg"),
      ORACLE_DATA_DIR: path.join(dir, "data"),
      ORACLE_WOW_DIR: wow,
      ORACLE_BASE_URL: "http://127.0.0.1:9/v1", // nothing listens there: no model call can leave
    };
    const child = spawn(process.execPath, [path.join(repoRoot, "companion", "src", "main.ts")], { env, cwd: repoRoot });
    let out = "";
    let err = "";
    child.stdout.on("data", (d) => (out += d));
    child.stderr.on("data", (d) => (err += d));
    const url = await new Promise<string>((resolve, reject) => {
      const t = setTimeout(() => reject(new Error(`no start line; stderr: ${err}`)), 15000);
      child.stdout.on("data", () => {
        const m = /http:\/\/127\.0\.0\.1:(\d+)/.exec(out);
        if (m) (clearTimeout(t), resolve(m[0]));
      });
      child.on("exit", (c) => reject(new Error(`exited ${c}: ${err}`)));
    });
    const html = await (await fetch(url + "/")).text();
    const token = /name="oracle-token" content="([0-9a-f]{48})"/.exec(html)![1];
    const s = (await (await fetch(url + "/api/settings", { headers: { "X-Oracle-Token": token } })).json()) as any;
    assert.deepEqual([s.tsmRegion, s.tsmRealm, s.tsm.files], ["", "", []]);
    await new Promise((r) => setTimeout(r, 700)); // the watcher has read SavedVariables and the feed has run
    child.kill("SIGTERM");
    await new Promise((r) => child.on("exit", r));
    assert.equal(out.trim().split("\n").length, 2, "two lines on stdout: " + out);
    const files = fs.existsSync(path.join(dir, "data")) ? walk(path.join(dir, "data")) : [];
    assert.ok(!files.some((f) => f.startsWith("tsm")), files.join(","));
    for (const f of files) assert.ok(!fs.readFileSync(path.join(dir, "data", f), "utf8").includes("tradeskillmaster"), f);
    assert.equal(fs.readFileSync(path.join(addonDir, "PublicPrices.lua"), "utf8"), priceStubText());
    assert.deepEqual(walk(addonDir), ["PublicPrices.lua"]);
  } finally {
    rmrf(dir);
  }
});

// ---------------------------------------------------------------------------------------------
// on: what leaves the machine

test("on: requests go to three kinds of host only, and the ones to TradeSkillMaster carry the fixed path and the conditional headers and nothing else", async () => {
  await withKit({ savedvars: "pending.lua" }, async (k, feed) => {
    serveFiles(k);
    k.e.fake.models.push(fixtureJson("models.json"));
    assert.equal((await k.call("POST", "/api/settings", { tsmRegion: "eu", tsmRealm: "normal" })).status, 200);
    await feed.run();
    // the news tool with its real fetch code over the fake transport, so its request is seen like every other
    k.e.deps.tools = { ...k.e.lua, fetchNews: undefined, news: { fetch: k.e.fake.fetch } };
    // a model call that uses a tool, then the Blizzard news tool, then the final answer
    const news = chatFixture("chat-tool-call.json", (j) => (j.choices[0].message.tool_calls = [{ id: "call_n", type: "function", function: { name: "fetch_blizzard_news", arguments: JSON.stringify({ url: "https://worldofwarcraft.blizzard.com/en-us/news/1" }) } }]));
    k.e.fake.chat.push(chatFixture("chat-tool-call.json"), news, chatFixture("chat-no-tool-call.json"));
    assert.equal((await k.call("POST", "/api/ask", { question: `my key is ${TEST_KEY}, what is Copper Bar worth?`, key: "Synthetic-Testchar" })).status, 200);
    assert.equal((await k.call("POST", "/api/tool", { name: "profession_plan", args: { profession: "Blacksmithing" }, key: "Synthetic-Testchar" })).status, 200);
    await k.queue.whenIdle();
    // three hours later the files are due again: conditional requests
    k.e.now.ms += 3 * 3600_000 + 1000;
    await feed.run();
    k.e.now.ms += 24 * 3600_000;
    await feed.run();

    // the three kinds of host: the model provider (baseUrl), Blizzard's news pages (the model's news tool, 12.6),
    // and TradeSkillMaster's public data host
    const hosts = new Set(k.e.fake.seen.map((s) => hostOf(s.url)));
    assert.deepEqual([...hosts].sort(), [hostOf(k.e.cfg.baseUrl), TSM_HOST, "worldofwarcraft.blizzard.com"].sort());
    assert.ok(NEWS_HOSTS.includes("worldofwarcraft.blizzard.com"));
    assert.ok((k.e.lua as any).calls.length >= 2);

    // first look: the realm file and the region file; three hours on: the realm file again; a day on: both
    const tsm = tsmSeen(k);
    assert.equal(tsm.length, 5, `requests to TradeSkillMaster: ${tsm.length}`);
    const allowedUrls = new Set(["https://public-data.tradeskillmaster.com/forever/eu/realm/normal-alliance/items.csv", "https://public-data.tradeskillmaster.com/forever/eu/region/items.csv"]);
    const marks = [TEST_KEY, "Testchar", "Synthetic", "WOWACC77", "Warrior", "WARRIOR", "Human", k.e.dir, k.wow, "Bearer", "question", "Copper"];
    let conditional = 0;
    for (const s of tsm) {
      assert.ok(allowedUrls.has(s.url), s.url);
      assert.equal(s.method, "GET");
      assert.equal(s.body, null, "no body");
      const names = Object.keys(s.headers).sort();
      const extra = names.filter((n) => !["Accept", "User-Agent", "If-None-Match", "If-Modified-Since"].includes(n));
      assert.deepEqual(extra, [], "headers: " + names.join(","));
      assert.equal(s.headers.Accept, "text/csv");
      assert.match(s.headers["User-Agent"], /^azeroth-oracle-helper\/[0-9]+\.[0-9]+\.[0-9]+$/);
      if (s.headers["If-None-Match"]) {
        assert.equal(s.headers["If-None-Match"], '"v1"', "the validator TradeSkillMaster sent, unchanged");
        conditional++;
      }
      const all = `${s.url}\n${JSON.stringify(s.headers)}`;
      for (const m of marks) assert.ok(!all.includes(m), `a request to TradeSkillMaster holds ${m}`);
    }
    assert.equal(conditional, 3, "after the first answer every request is conditional");
    // the Horde file is never asked for: no Horde character was seen
    assert.ok(!tsm.some((s) => s.url.includes("horde")));

    // every one of them is in the outbound log with host, path, status and bytes
    const logged = k.e.logs.filter((r) => r.url.includes(TSM_HOST));
    assert.equal(logged.length, tsm.length);
    for (const r of logged) {
      assert.ok(allowedUrls.has(r.url));
      assert.ok(r.status === 200 || r.status === 304);
      assert.equal(r.bytes, 0, "nothing was sent");
      assert.equal(typeof r.received, "number");
      assert.equal(r.body, "");
    }
    // and the model provider never got a request that names TradeSkillMaster's host or a price file path
    for (const s of k.e.fake.seen.filter((x) => hostOf(x.url) !== TSM_HOST)) assert.ok(!`${s.url}${s.body ?? ""}`.includes("public-data.tradeskillmaster"));
  });
});

test("on: the key, the snapshot and the config never reach the price files' state or the game's price file", async () => {
  await withKit({ savedvars: "pending.lua" }, async (k, feed) => {
    serveFiles(k);
    await k.call("POST", "/api/settings", { tsmRegion: "eu", tsmRealm: "normal" });
    await feed.run();
    const files = walk(k.e.dataDir).filter((f) => f.startsWith("tsm"));
    assert.deepEqual(files.sort(), ["tsm-state.json", "tsm/eu-realm-normal-alliance.json", "tsm/eu-region.json"].sort());
    for (const f of [...files.map((f) => path.join(k.e.dataDir, f)), stubFile(k)]) {
      const text = fs.readFileSync(f, "utf8");
      for (const m of [TEST_KEY, "Testchar", "Synthetic", "WOWACC77", "Copper", "Linen", "Made Up"]) assert.ok(!text.includes(m), `${path.basename(f)} holds ${m}`);
    }
    checkPriceFileText(fs.readFileSync(stubFile(k), "utf8"));
  });
});

// ---------------------------------------------------------------------------------------------
// the price book of a question

function entryOf(book: any, id: number, source: string): any {
  return (book.items as any[]).find((e) => e.id === id && e.source === source);
}

test("the price book of a tool call, of an ask and of a question from the game carries the file's prices", async () => {
  await withKit({ savedvars: "pending.lua" }, async (k, feed) => {
    serveFiles(k);
    k.e.fake.models.push(fixtureJson("models.json"));
    await k.call("POST", "/api/settings", { tsmRegion: "eu", tsmRealm: "normal" });
    await feed.run();
    const calls = (k.e.lua as any).calls as Array<{ name: string; ctx: any }>;
    const check = (what: string): void => {
      const book = calls[calls.length - 1].ctx.prices;
      assert.ok(book, what);
      assert.deepEqual(entryOf(book, 2840, "tsm"), { id: 2840, source: "tsm", unit: 900, at: STAMP_SEC, basis: "min", tsm: { from: "public", market: 1000, recent: 980, historical: 950, regionMarket: 1100, regionHistorical: 1050, regionSale: 950, saleRate: 412, soldPerDay: 8200500 } }, what);
      assert.equal(entryOf(book, 2589, "tsm").basis, "recent", what);
      assert.deepEqual(book.public, { region: "eu", realm: "normal", faction: "Alliance", regionAt: STAMP_SEC }, what);
      assert.deepEqual(book.region, [{ id: 9999, at: STAMP_SEC, regionMarket: 400, regionSale: 380, saleRate: 50, soldPerDay: 3100 }], what);
    };
    const before = calls.length;
    assert.equal((await k.call("POST", "/api/tool", { name: "profession_plan", args: { profession: "Blacksmithing" }, key: "Synthetic-Testchar" })).status, 200);
    assert.equal(calls.length, before + 1);
    check("the tool route");

    k.e.fake.chat.push(chatFixture("chat-tool-call.json"), chatFixture("chat-no-tool-call.json"));
    const n = calls.length;
    assert.equal((await k.call("POST", "/api/ask", { question: "what is Copper Bar worth?", key: "Synthetic-Testchar" })).status, 200);
    assert.ok(calls.length > n);
    check("the ask route");

    // without a character there is no faction, so no file's prices
    assert.equal((await k.call("POST", "/api/tool", { name: "profession_plan", args: { profession: "Blacksmithing" } })).status, 200);
    assert.equal(calls[calls.length - 1].ctx.prices, undefined);
  });
});

test("answer(): the file's prices replace an older entry of the TSM addon for the same item, never a newer one and never the scan", async () => {
  const e = makeEnv();
  try {
    e.cfg.tsmRegion = "eu";
    e.cfg.tsmRealm = "normal";
    e.fake.tsm.push((req: Seen) => new Response(req.url.endsWith("/region/items.csv") ? regionCsv() : realmCsv(), { status: 200 }));
    await e.deps.tsm!.refresh(["alliance"]);
    e.fake.chat.push(chatFixture("chat-tool-call.json"), chatFixture("chat-no-tool-call.json"));
    const book = {
      v: 1, at: 1795392000, realm: "Synthetic", faction: "Alliance",
      items: [
        // asked after the file's date (STAMP_SEC): the addon's entry is the newer one
        { id: 2589, source: "tsm", unit: 33, at: STAMP_SEC + 500, basis: "min", tsm: { market: 41 } },
        { id: 2840, source: "scan", unit: 1234, at: 1795391000, qty: 3 },
        // asked before it: the file's entry is the newer one
        { id: 2840, source: "tsm", unit: 870, at: STAMP_SEC - 500, basis: "min", tsm: { market: 990, avgSell: 1010, num: 12 } },
        { id: 3000, source: "tsm", unit: 5, at: 1795391500, basis: "market" },
      ],
    };
    await answer({ question: "what next?", snapshot: SNAPSHOT, prices: book }, e.deps);
    const got = (e.lua as any).calls[0].ctx.prices;
    assert.deepEqual(entryOf(got, 2840, "scan"), book.items[1]);
    assert.equal(entryOf(got, 2840, "tsm").unit, 900);
    assert.deepEqual([entryOf(got, 2840, "tsm").tsm.from, entryOf(got, 2840, "tsm").tsm.avgSell, entryOf(got, 2840, "tsm").tsm.num], ["public", 1010, 12]);
    assert.deepEqual(entryOf(got, 2589, "tsm"), book.items[0], "an entry the addon gave after the file's date stays");
    assert.deepEqual(entryOf(got, 3000, "tsm"), book.items[3], "an item the file does not have keeps the addon's entry");
    for (const id of [2589, 2840]) assert.equal((got.items as any[]).filter((x) => x.id === id && x.source === "tsm").length, 1, "one tsm entry per item");
    assert.deepEqual(book.items.length, 4, "the book given is not changed");
  } finally {
    rmrf(e.dir);
  }
});

test("answer(): a tool card with TradeSkillMaster's credit puts the credit on every answer card, and no other card gets it", async () => {
  const CREDIT = "Pricing data from TradeSkillMaster (tradeskillmaster.com)";
  const run = async (sources: unknown[], text?: string): Promise<any[]> => {
    const e = makeEnv();
    try {
      e.lua.runTool = async (name) => ({ card: { v: 1, kind: "price", title: `Result of ${name}`, at: 1795392000, sections: [{ lines: ["ok"] }], actions: [], sources, warnings: [] } });
      const last = chatFixture("chat-no-tool-call.json", (j: any) => {
        if (text !== undefined) j.choices[0].message.content = text;
      });
      e.fake.chat.push(chatFixture("chat-tool-call.json"), last);
      const r = await answer({ question: "what is copper worth?", snapshot: SNAPSHOT }, e.deps);
      return r.payload.cards as any[];
    } finally {
      rmrf(e.dir);
    }
  };
  const credit = { name: CREDIT, note: "Price file: eu, normal, Horde" };
  const two = JSON.stringify({ cards: [
    { kind: "answer", title: "One", sections: [{ lines: ["a"] }], actions: [], sources: [], warnings: [] },
    { kind: "answer", title: "Two", sections: [{ lines: ["b"] }], actions: [], sources: [{ name: CREDIT, note: "Price file: eu, normal, Horde" }], warnings: [] },
  ] });
  const cards = await run([{ name: "Client tables" }, credit], two);
  assert.equal(cards.length, 2);
  for (const c of cards) assert.equal(c.sources.filter((s: any) => s.name === CREDIT).length, 1, `once on ${c.title}`);
  assert.deepEqual(cards[0].sources.find((s: any) => s.name === CREDIT), credit);
  // text that is no card: the fallback card carries it too
  const fallback = await run([credit], "plain words, no JSON");
  assert.deepEqual(fallback[0].sources.find((s: any) => s.name === CREDIT), credit);
  // a tool card without the credit: none on the answer
  const none = await run([{ name: "Client tables" }, { name: "Prices: tsm", note: "TSM's last update" }]);
  assert.ok(none.every((c) => c.sources.every((s: any) => s.name !== CREDIT)));
  // a source that only looks like it (another type, a longer name) is not taken over
  const odd = await run([{ name: CREDIT + " and more" }, { name: 7 }, "x"]);
  assert.ok(odd.every((c) => c.sources.every((s: any) => s.name !== CREDIT + " and more")));
});

test("through the real Lua host: the merged book gives a price with its real age, the file's name, the credit and the sale rate", async () => {
  const { runTool } = await import("../src/lua.ts");
  const e = makeEnv();
  try {
    e.cfg.tsmRegion = "eu";
    e.cfg.tsmRealm = "normal";
    e.fake.tsm.push((req: Seen) => new Response(req.url.endsWith("/region/items.csv") ? regionCsv() : realmCsv(), { status: 200 }));
    await e.deps.tsm!.refresh(["alliance"]);
    const book = e.deps.tsm!.book(SNAPSHOT as Record<string, unknown>, null);
    const nowSec = Math.floor(e.now.ms / 1000);
    const age = nowSec - STAMP_SEC;
    const CREDIT = "Pricing data from TradeSkillMaster (tradeskillmaster.com)";
    const FILE = "TSM price file (eu, normal, Alliance)";

    const price = await runTool("price_check", { items: ["copper bar"] }, { snapshot: SNAPSHOT, prices: book, now: nowSec });
    const card = price.card as any;
    assert.equal(card.kind, "price");
    assert.deepEqual(card.sections[0].table.rows[0].slice(1, 3), ["9s 00c", "tsm"]);
    assert.deepEqual(card.sources.find((x: any) => x.name === `Price book: ${FILE}`), { name: `Price book: ${FILE}`, age });
    assert.deepEqual(card.sources.find((x: any) => x.name === CREDIT), { name: CREDIT, note: "Price file: eu, normal, Alliance" });
    assert.equal((price.data as any).items[0].from, "public");

    const sell = await runTool("sell_advice", { items: ["copper bar", "9999"] }, { snapshot: SNAPSHOT, prices: book, now: nowSec });
    const advice = sell.card as any;
    assert.equal(advice.title, "Listing advice");
    const sells = advice.sections.find((x: any) => x.heading === "How it sells").table;
    assert.equal(sells.rows[0][1], "sells well (41%)");
    assert.equal(sells.rows[0].at(-1), "about 8201 sold a day");
    // an item only the region file has: no price entry, and still a value from the region's figures
    const rows = advice.sections.find((x: any) => x.heading === "Advice").table.rows;
    // the name is the game data's own: the name in the file is never used
    assert.notEqual(rows[1][0], "Made Up");
    // a vendor pays more for this item of the game data than a sale at the region's 4s 00c would leave
    assert.equal(rows[1][1], "Vendor");
    assert.equal(rows[1][4], "4s 00c (region)");
    assert.equal(rows[1][6], "Sell to a vendor: a sale at 4s 00c would leave about 3s 80c.");
    assert.ok(advice.sources.some((x: any) => x.name === CREDIT));

    const carrying = { ...SNAPSHOT, bags: { at: nowSec - 60, items: [{ id: 2840, count: 40 }] } };
    const bags = await runTool("sell_advice", { scope: "bags" }, { snapshot: carrying, prices: book, now: nowSec });
    assert.equal((bags.card as any).title, "Worth selling");
    assert.equal((bags.data as any).scope, "bags");
    assert.deepEqual((bags.data as any).items.map((x: any) => [x.id, x.count]), [[2840, 40]]);
    assert.ok((bags.card as any).sources.some((x: any) => x.name === CREDIT));
  } finally {
    rmrf(e.dir);
  }
});

// ---------------------------------------------------------------------------------------------
// the feed

test("the feed: fetches for the factions seen, writes the game's file, and puts the stub back when the player turns it off", async () => {
  await withKit({ savedvars: null }, async (k, feed) => {
    serveFiles(k);
    await k.call("POST", "/api/settings", { tsmRegion: "eu", tsmRealm: "normal" });
    await feed.run();
    assert.equal(tsmSeen(k).length, 0, "no character seen yet: no faction, no request");
    assert.equal(fs.readFileSync(stubFile(k), "utf8"), priceStubText());

    k.feed("pending.lua");
    await feed.run();
    assert.deepEqual(tsmSeen(k).map((s) => new URL(s.url).pathname), ["/forever/eu/realm/normal-alliance/items.csv", "/forever/eu/region/items.csv"]);
    const text = fs.readFileSync(stubFile(k), "utf8");
    checkPriceFileText(text);
    assert.match(text, /^local P = \{ v = 1, region = "eu", realm = "normal", horde = 0, alliance = [0-9]+, regionAt = [0-9]+ \}$/m);
    assert.match(text, /;2840,1000,900,980,950;/);

    // not due: nothing is asked again, the file is not rewritten
    const mtime = fs.statSync(stubFile(k)).mtimeMs;
    await feed.run();
    assert.equal(tsmSeen(k).length, 2);
    assert.equal(fs.statSync(stubFile(k)).mtimeMs, mtime);

    // the settings page shows each file
    const s = (await k.call("GET", "/api/settings")).json;
    assert.deepEqual(s.tsm.files.map((f: any) => [f.file, f.kind, f.items, f.updatedAt, f.error]), [["eu, normal, Alliance", "realm", 2, STAMP_SEC, null], ["eu, region", "region", 2, STAMP_SEC, null]]);
    assert.equal(typeof s.tsm.files[0].fetchedAt, "number");

    // an addon update put the stub back: repaired at the next run
    fs.writeFileSync(stubFile(k), priceStubText());
    await feed.run();
    assert.equal(fs.readFileSync(stubFile(k), "utf8"), text);

    // turned off: the stub is back, and nothing is asked any more
    await k.call("POST", "/api/settings", { tsmRegion: "" });
    await feed.run();
    assert.equal(fs.readFileSync(stubFile(k), "utf8"), priceStubText());
    k.e.now.ms += 48 * 3600_000;
    await feed.run();
    assert.equal(tsmSeen(k).length, 2);
  });
});

test("the feed: start() looks at once, without waiting for the timer", async () => {
  await withKit({ savedvars: "pending.lua" }, async (k, feed) => {
    serveFiles(k);
    await k.call("POST", "/api/settings", { tsmRegion: "eu", tsmRealm: "normal" });
    assert.equal(tsmSeen(k).length, 0);
    feed.start();
    // nothing else runs the feed here: the files arrive because start() looked, long before the ten minutes
    for (let i = 0; i < 300 && fs.readFileSync(stubFile(k), "utf8") === priceStubText(); i++) await new Promise((r) => setTimeout(r, 10));
    assert.deepEqual(tsmSeen(k).map((s) => new URL(s.url).pathname), ["/forever/eu/realm/normal-alliance/items.csv", "/forever/eu/region/items.csv"]);
    checkPriceFileText(fs.readFileSync(stubFile(k), "utf8"));
  });
});

test("settings: the page is told why the game's copy is not written, and the override is not the page's to set", async () => {
  await withKit({ savedvars: "pending.lua" }, async (k, feed) => {
    serveFiles(k);
    // the game folder of this kit lies inside a git checkout
    fs.mkdirSync(path.join(k.addonDir, "..", "..", "..", ".git"));
    assert.equal((await k.call("GET", "/api/settings")).json.tsm.gameFile, null, "off: nothing to say");
    const on = (await k.call("POST", "/api/settings", { tsmRegion: "eu", tsmRealm: "normal" })).json;
    assert.equal(on.tsm.gameFile, GIT_TREE_NOTE);
    await feed.run();
    assert.equal(tsmSeen(k).length, 2, "the files are fetched for the helper's own answers");
    assert.equal(fs.readFileSync(stubFile(k), "utf8"), priceStubText(), "and the file in the checkout stays the stub");
    const s = (await k.call("GET", "/api/settings")).json;
    assert.equal(s.tsm.gameFile, GIT_TREE_NOTE);
    assert.equal(s.tsm.files.length, 2);
    assert.ok(!("priceFileInGitTree" in s), "the page is not shown the override");
    // and cannot set it
    const r = await k.call("POST", "/api/settings", { priceFileInGitTree: true });
    assert.equal(r.status, 400);
    assert.equal(r.json.error.code, "unknown_field");
    assert.equal(loadUserConfig(k.e.cfg.configDir).priceFileInGitTree, undefined);
    assert.equal(fs.readFileSync(stubFile(k), "utf8"), priceStubText());
    // the page shows the text
    const js = (await k.raw("GET", "/app.js")).text;
    assert.ok(js.includes("info.gameFile"));
  });
});

test("the wire: every header of a request to TradeSkillMaster, as Node's fetch really sends it", async () => {
  // The helper's own request options go through the real fetch to a server on 127.0.0.1, which writes down what
  // arrived. Nothing is sent to TradeSkillMaster. Contract 12.5 lists these headers; a Node that sends another set
  // fails here, and the contract is then brought in step.
  const seen: Array<{ url: string; method: string; headers: Record<string, string>; raw: string[] }> = [];
  const server = http.createServer((req, res) => {
    seen.push({ url: req.url ?? "", method: req.method ?? "", headers: req.headers as Record<string, string>, raw: req.rawHeaders });
    if (req.headers["if-none-match"]) {
      res.writeHead(304);
      res.end();
      return;
    }
    res.writeHead(200, { "content-type": "text/csv", etag: '"v1"', "last-modified": "Mon, 23 Nov 2026 10:05:00 GMT", "set-cookie": "sid=made-up; Path=/" });
    res.end((req.url ?? "").includes("/region/") ? regionCsv() : realmCsv());
  });
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
  const port = (server.address() as { port: number }).port;
  const dir = tmpDir("oracle-wire-");
  try {
    const clock = { sec: STAMP_SEC + 7200 };
    const tsm = new TsmData({
      cfg: { dataDir: path.join(dir, "data"), tsmRegion: "eu", tsmRealm: "normal" },
      redact: makeRedactor({ accounts: ["WOWACC77"], home: "/Users/testuser", wowDir: "/Applications/World of Warcraft/_forever_", key: TEST_KEY, platform: "darwin" }),
      now: () => clock.sec * 1000,
      fetch: (url, init) => {
        assert.ok(url.startsWith(`https://${TSM_HOST}/forever/`), url);
        return fetch(url.replace(`https://${TSM_HOST}`, `http://127.0.0.1:${port}`), init);
      },
    });
    assert.deepEqual((await tsm.refresh(["horde"])).map((r) => r.result), ["fresh", "fresh"]);
    clock.sec += 24 * 3600;
    assert.deepEqual((await tsm.refresh(["horde"])).map((r) => r.result), ["unchanged", "unchanged"]);
    assert.deepEqual(seen.map((s) => [s.method, s.url]), [
      ["GET", "/forever/eu/realm/normal-horde/items.csv"],
      ["GET", "/forever/eu/region/items.csv"],
      ["GET", "/forever/eu/realm/normal-horde/items.csv"],
      ["GET", "/forever/eu/region/items.csv"],
    ]);
    const host = `127.0.0.1:${port}`;
    // the helper's own two, then what Node's fetch adds by itself
    const first = { host, connection: "keep-alive", accept: "text/csv", "user-agent": TSM_USER_AGENT, "accept-language": "*", "sec-fetch-mode": "cors", "accept-encoding": "gzip, deflate" };
    // a conditional request: the two validators, and Node's fetch adds two more that ask caches on the way not to answer
    const conditional = { ...first, "if-none-match": '"v1"', "if-modified-since": "Mon, 23 Nov 2026 10:05:00 GMT", pragma: "no-cache", "cache-control": "no-cache" };
    for (const [i, want] of [first, first, conditional, conditional].entries()) {
      assert.deepEqual(Object.fromEntries(Object.entries(seen[i].headers).sort()), Object.fromEntries(Object.entries(want).sort()), `request ${i + 1}`);
      assert.equal(seen[i].raw.length, 2 * Object.keys(want).length, "no header twice");
    }
    assert.match(TSM_USER_AGENT, /^azeroth-oracle-helper\/[0-9]+\.[0-9]+\.[0-9]+$/);
    // no cookie comes back although the first answers set one, no referer, no origin, no authorization
    for (const s of seen) for (const h of ["cookie", "referer", "origin", "authorization", "content-length", "content-type"]) assert.equal(s.headers[h], undefined, h);
  } finally {
    server.closeAllConnections();
    await new Promise((r) => server.close(r));
    rmrf(dir);
  }
});

test("the feed: a failure is shown in plain words and the next try waits half an hour", async () => {
  await withKit({ savedvars: "pending.lua" }, async (k, feed) => {
    k.e.fake.tsm.push(() => new Response("nope", { status: 503 }));
    await k.call("POST", "/api/settings", { tsmRegion: "eu", tsmRealm: "normal" });
    await feed.run();
    const s = (await k.call("GET", "/api/settings")).json;
    assert.equal(s.tsm.files.length, 2);
    for (const f of s.tsm.files) {
      assert.equal(f.error, "TradeSkillMaster answered with an error (HTTP 503).");
      assert.equal(f.items, null);
    }
    assert.equal(fs.readFileSync(stubFile(k), "utf8"), priceStubText());
    const n = tsmSeen(k).length;
    k.e.now.ms += 29 * 60_000;
    await feed.run();
    assert.equal(tsmSeen(k).length, n);
    k.e.now.ms += 2 * 60_000;
    await feed.run();
    assert.equal(tsmSeen(k).length, n + 2);
  });
});

test("the feed: its timer does not keep the process alive, and stop() ends it", async () => {
  await withKit({ savedvars: null }, async (k, feed) => {
    const real = globalThis.setInterval;
    const made: Array<{ ms: number; unref: number; cleared: boolean }> = [];
    (globalThis as any).setInterval = (fn: () => void, ms: number) => {
      const t = real(fn, 1 << 30);
      const rec = { ms, unref: 0, cleared: false };
      made.push(rec);
      const u = t.unref.bind(t);
      t.unref = () => ((rec.unref++), u());
      return t;
    };
    try {
      feed.start();
      feed.start();
    } finally {
      globalThis.setInterval = real;
    }
    assert.equal(made.length, 1, "one timer however often it is started");
    assert.equal(made[0].ms, 10 * 60_000);
    assert.equal(made[0].unref, 1);
    feed.stop();
    await feed.run();
    assert.equal(tsmSeen(k).length, 0);
  });
});

// ---------------------------------------------------------------------------------------------
// the page

test("page: the price files have their own heading, the one sentence, the choice, the reload note and the credit with a plain link", async () => {
  await withKit({ savedvars: null }, async (k) => {
    const page = (await k.raw("GET", "/")).text;
    const from = page.indexOf('id="price-files"');
    assert.ok(from > page.indexOf('id="step-cap"') && from < page.indexOf('id="view-ask"'), "its own block on the settings view, after the four steps");
    const block = page.slice(from, page.indexOf("</section>", from));
    assert.match(block, /<h3 id="h-prices">Price files/);
    assert.ok(block.includes("the helper fetches price files from public-data.tradeskillmaster.com and sends nothing about you but that region, that realm type and the faction you play (Horde or Alliance)."));
    for (const v of ["us", "eu", "kr", "tw", "cn"]) assert.ok(block.includes(`<option value="${v}">`), v);
    for (const v of ["normal", "pvp", "roleplay", "roleplay-pvp"]) assert.ok(block.includes(`<option value="${v}">`), v);
    assert.equal(block.split('<option value="">Off</option>').length - 1, 2, "off is the first choice of both");
    assert.ok(block.includes("The game reads its copy of these prices when the interface loads."), "the game reads its copy at load");
    assert.ok(block.includes("click Reload in the Azeroth Oracle window in the game"), "the note names the window's button");
    assert.ok(!block.includes("/reload"), "and no typed command");
    // the credit, with the one link the page has; a link is not a request, and no other external URL is on the page
    const anchor = '<a href="https://tradeskillmaster.com" rel="noopener noreferrer" target="_blank">TradeSkillMaster</a>';
    assert.ok(block.includes(`Pricing data from ${anchor}`));
    assert.equal(page.split(anchor).length - 1, 1);
    assert.equal((page.match(/<a\s/g) ?? []).length - (page.match(/<a\s[^>]*href="#/g) ?? []).length, 1, "the only link that leaves the page");
    assert.ok(block.includes("not made or endorsed by TradeSkillMaster"));
    // nothing on the page loads from another host
    assert.ok(!/<(script|link|img|iframe|source|video|audio|embed|object)[^>]*(src|href)="(https?:)?\/\//i.test(page));
    const js = (await k.raw("GET", "/app.js")).text;
    assert.ok(!js.includes("tradeskillmaster.com"), "the script holds no address of TradeSkillMaster");
    assert.ok(js.includes('$("tsm-files")'));
  });
});
