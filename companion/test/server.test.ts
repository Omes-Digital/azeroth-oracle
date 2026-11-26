import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as os from "node:os";
import * as net from "node:net";
import * as path from "node:path";
import { decode, encode } from "../src/codec.ts";
import { loadUserConfig } from "../src/settings.ts";
import { MAX_BODY_BYTES } from "../src/server.ts";
import { chatFixture, fixtureJson, reply, TEST_KEY } from "./harness.ts";
import { makeKit, queueAnswer } from "./serverkit.ts";
import type { Kit } from "./serverkit.ts";
import { copyDir, readText } from "./support.ts";

const withKit = async (fn: (k: Kit) => Promise<void>, o: Parameters<typeof makeKit>[0] = {}): Promise<void> => {
  const k = await makeKit(o);
  try {
    await fn(k);
  } finally {
    await k.close();
  }
};
const SNAP_KEY = "Synthetic-Testchar";

// ---------------------------------------------------------------------------------------------
// security

test("every /api route refuses a missing, wrong or truncated token with 403 and no data", async () => {
  await withKit(async (k) => {
    const routes: Array<[string, string, unknown?]> = [
      ["GET", "/api/status"], ["GET", "/api/settings"], ["POST", "/api/settings", { capEur: 5 }], ["GET", "/api/models"],
      ["POST", "/api/key", { key: "x" }], ["DELETE", "/api/key"], ["POST", "/api/paste", { text: "x" }], ["POST", "/api/tool", { name: "lookup" }],
      ["POST", "/api/ask", { question: "q" }], ["GET", "/api/ledger"], ["GET", "/api/pending"], ["POST", "/api/pending/answer", { id: "q1795392000-7" }],
      ["GET", "/api/nope"],
    ];
    for (const [m, p, body] of routes) {
      for (const token of [null, "", "wrong", k.srv.token.slice(0, -1), k.srv.token + "0", k.srv.token.toUpperCase()]) {
        const r = await k.call(m, p, body, { "X-Oracle-Token": token });
        assert.equal(r.status, 403, `${m} ${p} token=${token}`);
        assert.deepEqual(Object.keys(r.json.error).sort(), ["code", "message"]);
      }
    }
    assert.equal(k.e.fake.seen.length, 0, "a refused request never reaches the provider");
    assert.equal(k.e.ledger.rows().length, 0);
    assert.equal(loadUserConfig(k.e.cfg.configDir).capEur, undefined, "a refused settings change is not saved");
    assert.equal(loadUserConfig(k.e.cfg.configDir).apiKey, TEST_KEY, "a refused key change is not applied");
  });
});

test("Host must be 127.0.0.1:<port> or localhost:<port>: rebinding names, other ports and none are refused", async () => {
  await withKit(async (k) => {
    const port = k.srv.port;
    for (const host of ["evil.example", `evil.example:${port}`, `127.0.0.1:${port + 1}`, "127.0.0.1", `localhost`, `[::1]:${port}`, `127.0.0.1.evil.example:${port}`, `localhost:${port}.evil.example`, ""]) {
      const r = await k.call("GET", "/api/status", undefined, { Host: host });
      assert.equal(r.status, 403, `Host ${host}`);
      const page = await k.raw("GET", "/", { Host: host });
      assert.equal(page.status, 403, `page with Host ${host}`);
      assert.ok(!page.text.includes(k.srv.token), "the token never goes to a wrong Host");
    }
    assert.equal((await k.call("GET", "/api/status", undefined, { Host: `localhost:${port}` })).status, 200);
    assert.equal((await k.call("GET", "/api/status", undefined, { Host: `127.0.0.1:${port}` })).status, 200);
  });
});

test("Origin, when present, must be the page's own origin; cross-site and null origins are refused", async () => {
  await withKit(async (k) => {
    const port = k.srv.port;
    for (const origin of ["http://evil.example", `http://evil.example:${port}`, "null", `https://127.0.0.1:${port}`, `http://127.0.0.1:${port + 1}`, `http://localhost:${port}`]) {
      const r = await k.call("POST", "/api/settings", { capEur: 1 }, { Origin: origin });
      assert.equal(r.status, 403, `Origin ${origin}`);
      assert.equal((await k.call("GET", "/api/status", undefined, { Origin: origin })).status, 403);
    }
    assert.equal(k.e.cfg.capEur, 20, "no setting changed");
    assert.equal((await k.call("GET", "/api/status", undefined, { Origin: `http://127.0.0.1:${port}` })).status, 200);
    assert.equal((await k.call("GET", "/api/status", undefined, { Host: `localhost:${port}`, Origin: `http://localhost:${port}` })).status, 200);
  });
});

test("no CORS headers anywhere, and a preflight is not answered with permission", async () => {
  await withKit(async (k) => {
    for (const r of [await k.call("GET", "/api/status"), await k.raw("GET", "/"), await k.raw("GET", "/app.js"), await k.raw("GET", "/nope"), await k.call("GET", "/api/nope")]) {
      assert.ok(!Object.keys(r.headers).some((h) => h.startsWith("access-control-")), "no access-control header");
    }
    const pre = await k.raw("OPTIONS", "/api/ask", { Origin: `http://127.0.0.1:${k.srv.port}`, "Access-Control-Request-Method": "POST" });
    assert.ok(pre.status === 403 || pre.status === 404 || pre.status === 405);
    assert.ok(!Object.keys(pre.headers).some((h) => h.startsWith("access-control-")));
    const page = await k.raw("GET", "/");
    assert.match(String(page.headers["content-security-policy"]), /default-src 'none'/);
    assert.match(String(page.headers["content-security-policy"]), /script-src 'self'/);
    assert.equal(page.headers["x-content-type-options"], "nosniff");
  });
});

test("bodies over 2 MB are refused and nothing in them is acted on", async () => {
  await withKit(async (k) => {
    assert.equal(MAX_BODY_BYTES, 2 * 1024 * 1024);
    // declared size over the limit
    const declared = await k.raw("POST", "/api/ask", { "X-Oracle-Token": k.srv.token, "Content-Type": "application/json", "Content-Length": String(MAX_BODY_BYTES + 1) }, "{}");
    assert.equal(declared.status, 413);
    // actual size over the limit
    const big = JSON.stringify({ question: "q", pad: "x".repeat(MAX_BODY_BYTES) });
    const r = await k.raw("POST", "/api/ask", { "X-Oracle-Token": k.srv.token, "Content-Type": "application/json" }, big).catch((e: NodeJS.ErrnoException) => ({ status: -1, err: e.code }));
    assert.ok(r.status === 413 || r.status === -1, "refused with 413 or the connection closed");
    assert.equal(k.e.fake.seen.length, 0, "the model was not called");
    // a body just under the limit is read (and rejected for what it is, not its size)
    const ok = await k.raw("POST", "/api/paste", { "X-Oracle-Token": k.srv.token, "Content-Type": "application/json" }, JSON.stringify({ text: "x".repeat(MAX_BODY_BYTES - 100) }));
    assert.equal(ok.status, 400);
    assert.equal(ok.json.error.code, "bad_value");
  });
});

test("unknown routes are 404, wrong methods 405, non-JSON bodies 415, bad JSON 400", async () => {
  await withKit(async (k) => {
    assert.equal((await k.raw("GET", "/nope")).status, 404);
    assert.equal((await k.raw("GET", "/index.html")).status, 404);
    assert.equal((await k.raw("GET", "/api/")).status, 403, "the token comes before anything else under /api/");
    assert.equal((await k.raw("GET", "/api/anything")).status, 403, "an unknown api route without the token is refused, not 404");
    assert.equal((await k.call("GET", "/api/nope")).status, 404);
    assert.equal((await k.call("GET", "/api/ask")).status, 405);
    assert.equal((await k.call("PUT", "/api/status")).status, 405);
    assert.equal((await k.raw("POST", "/", {})).status, 405);
    assert.equal((await k.raw("POST", "/api/ask", { "X-Oracle-Token": k.srv.token, "Content-Type": "text/plain" }, "question=q")).status, 415);
    assert.equal((await k.raw("POST", "/api/ask", { "X-Oracle-Token": k.srv.token, "Content-Type": "application/json" }, "{nope")).status, 400);
    assert.equal((await k.raw("POST", "/api/ask", { "X-Oracle-Token": k.srv.token, "Content-Type": "application/json" }, "[1]")).status, 400);
  });
});

test("path traversal on static files is refused, encoded or not, and no file outside public/ is ever served", async () => {
  await withKit(async (k) => {
    const secret = "azeroth-oracle-companion";
    for (const p of [
      "/../package.json", "/../../package.json", "/..%2fpackage.json", "/%2e%2e/package.json", "/%2E%2E/%2E%2E/etc/passwd", "/app.js/../../src/server.ts",
      "/app.js%2f..%2f..%2fsrc%2fserver.ts", "/..\\package.json", "/%5c..%5cpackage.json", "/app.js%00.png", "//etc/passwd", "/public/../src/main.ts", "/.%2e/package.json",
    ]) {
      const r = await k.raw("GET", p);
      assert.ok([403, 404, 400].includes(r.status), `${p} -> ${r.status}`);
      assert.ok(!r.text.includes(secret) && !r.text.includes("startServer") && !r.text.includes("root:"), `${p} leaked a file`);
    }
    for (const p of ["/../package.json", "/%2e%2e/package.json", "/app.js/../../src/server.ts"]) assert.equal((await k.raw("GET", p)).status, 403, p);
    // the two real files are served
    const js = await k.raw("GET", "/app.js");
    assert.equal(js.status, 200);
    assert.match(String(js.headers["content-type"]), /text\/javascript/);
    assert.ok(js.text.includes("X-Oracle-Token"));
    assert.equal((await k.raw("GET", "/app.css")).status, 200);
  });
});

test("only 127.0.0.1 is bound: the server does not answer on any other interface address", async () => {
  await withKit(async (k) => {
    const others = Object.values(os.networkInterfaces())
      .flat()
      .filter((a) => a && a.family === "IPv4" && !a.internal)
      .map((a) => a!.address);
    for (const host of others) {
      const refused = await new Promise<boolean>((resolve) => {
        const s = net.connect({ host, port: k.srv.port, timeout: 1500 });
        s.on("connect", () => (s.destroy(), resolve(false)));
        s.on("error", () => resolve(true));
        s.on("timeout", () => (s.destroy(), resolve(true)));
      });
      assert.ok(refused, `connected via ${host}`);
    }
    const lo = await new Promise<boolean>((resolve) => {
      const s = net.connect({ host: "127.0.0.1", port: k.srv.port });
      s.on("connect", () => (s.destroy(), resolve(true)));
      s.on("error", () => resolve(false));
    });
    assert.ok(lo);
  });
});

// ---------------------------------------------------------------------------------------------
// page

test("GET / carries the per-run token in the meta tag; no external request, no inline script", async () => {
  await withKit(async (k) => {
    const page = await k.raw("GET", "/");
    assert.equal(page.status, 200);
    assert.match(page.text, new RegExp(`<meta name="oracle-token" content="${k.srv.token}">`));
    assert.ok(!page.text.includes("{{TOKEN}}"));
    assert.ok(!/<script(?![^>]*\ssrc=)[^>]*>/i.test(page.text), "no inline script");
    // the one external URL of the page is the credit link to TradeSkillMaster (12.9): a plain link the player may
    // follow, never a request the page makes. It is there exactly once, and nothing else on the page names a host.
    const credit = '<a href="https://tradeskillmaster.com" rel="noopener noreferrer" target="_blank">TradeSkillMaster</a>';
    assert.equal(page.text.split(credit).length - 1, 1, "the credit link, once");
    assert.ok(!/(https?:)?\/\/[a-z0-9.-]+\.[a-z]{2,}/i.test(page.text.replace(/<meta[^>]*>/g, "").replace(credit, "")), "no external URL in the page");
    for (const f of ["/app.js", "/app.css"]) {
      const r = await k.raw("GET", f);
      assert.ok(!/https?:\/\/[^\s"']+/.test(r.text.replace(/http:\/\/127\.0\.0\.1/g, "")), `${f} has no external URL`);
    }
    // two servers have two different tokens
    const k2 = await makeKit();
    try {
      assert.notEqual(k2.srv.token, k.srv.token);
      assert.equal(k.srv.token.length, 48);
    } finally {
      await k2.close();
    }
    // the page script puts text on the page with textContent, never innerHTML except the server's escaped html
    const js = (await k.raw("GET", "/app.js")).text;
    const inner = [...js.matchAll(/\.innerHTML\s*=\s*([^;]+);/g)].map((m) => m[1].trim());
    assert.deepEqual(inner.sort(), ["it.answer.html", "r.html"]);
  });
});

test("page: the web-search setting says that search queries go to OpenRouter's search provider (12.5)", async () => {
  await withKit(async (k) => {
    const page = (await k.raw("GET", "/")).text;
    const box = page.indexOf('id="web-input"');
    const labelEnd = page.indexOf("</label>", box);
    const notice = page.indexOf("OpenRouter's web-search provider", box);
    const save = page.indexOf('id="cap-use"', box);
    assert.ok(box > 0 && labelEnd > box, "the checkbox is there");
    assert.ok(notice > labelEnd && notice < save, "the notice sits right after the checkbox, before Save");
    assert.match(page.slice(labelEnd, save), /search queries based on your question/);
    assert.ok(!page.includes("Nothing is sent anywhere except to OpenRouter"), "the intro does not overstate where data goes");
    // the page disables the fields an environment variable sets
    const js = (await k.raw("GET", "/app.js")).text;
    assert.match(js, /envLocked/);
  });
});

test("page: no inline style (the CSP allows none), the player reads \"helper\", and paste mode sits under Advanced", async () => {
  await withKit(async (k) => {
    const page = (await k.raw("GET", "/")).text;
    assert.ok(!/<style\b/i.test(page) && !/\sstyle\s*=/i.test(page), "no style element or attribute");
    const js = (await k.raw("GET", "/app.js")).text;
    assert.ok(!/setAttribute\(\s*["']style["']/.test(js) && !/\.style\s*=/.test(js), "the script sets no style attribute");
    assert.ok(!/companion/i.test(page.replace(/<meta[^>]*>/g, "")), "the page says helper, not companion");
    const adv = page.indexOf('id="advanced"');
    assert.ok(adv > 0 && page.indexOf("Advanced: copy and paste mode", adv) > adv);
    for (const id of ["paste-text", "copy-text"]) assert.ok(page.indexOf(`id="${id}"`) > adv, `${id} is inside the disclosure`);
    for (const id of ["pill-key", "pill-model", "pill-folder", "pill-spend"]) assert.ok(page.includes(`id="${id}"`), id);
  });
});

// ---------------------------------------------------------------------------------------------
// routes

test("status: setupNeeded follows the key and the game folder; snapshots, ledger and pending are reported", async () => {
  await withKit(async (k) => {
    queueAnswer(k.e);
    k.feed("pending.lua");
    await k.queue.whenIdle();
    const s = (await k.call("GET", "/api/status")).json;
    assert.deepEqual(Object.keys(s).sort(), ["bridge", "dataBuild", "keyPresent", "keySource", "ledger", "model", "pending", "setupNeeded", "snapshots", "webSearch"]);
    assert.equal(s.setupNeeded, false);
    assert.equal(s.keyPresent, true);
    assert.equal(s.keySource, "config");
    assert.equal(s.model, "deepseek/deepseek-v4.1-flash-1017");
    assert.equal(s.dataBuild, "1.60.1.70959");
    assert.deepEqual(s.snapshots, [{ key: SNAP_KEY, savedAt: 1795392000, ageSec: 100, origin: "savedvars" }]);
    assert.equal(s.ledger.capEur, 20);
    assert.ok(s.ledger.monthEur > 0 && s.ledger.lastQuestionEur > 0);
    assert.equal(s.pending[0].id, "q1795392000-7");
    assert.equal(s.pending[0].state, "answered");
  });
  await withKit(async (k) => {
    const s = (await k.call("GET", "/api/status")).json;
    assert.equal(s.setupNeeded, true, "no key");
    assert.equal(s.keyPresent, false);
    assert.equal(s.keySource, "none");
    assert.equal(s.ledger.lastQuestionEur, undefined);
    assert.deepEqual(s.snapshots, []);
  }, { withKey: false });
  await withKit(async (k) => {
    k.e.cfg.wowDir = null;
    assert.equal((await k.call("GET", "/api/status")).json.setupNeeded, true, "no game folder");
  });
});

test("settings: GET shape without the key, POST validates every field and persists to the user config", async () => {
  await withKit(async (k) => {
    k.e.fake.models.push(fixtureJson("models.json"));
    const g = (await k.call("GET", "/api/settings")).json;
    assert.deepEqual(Object.keys(g).sort(), ["baseUrl", "capEur", "clipboardBridge", "clipboardBridgeAvailable", "envLocked", "keyPresent", "keySource", "model", "parserModel", "recommendedModel", "transportInbox", "tsm", "tsmRealm", "tsmRegion", "usdToEur", "webSearch", "wowDir", "wowDirCandidates", "wowDirOk"]);
    assert.deepEqual(g.envLocked, []);
    assert.equal(g.recommendedModel, k.e.cfg.models.defaults.answer, "the tracked default answer model, read-only");
    assert.equal(g.wowDirOk, true);
    assert.equal(g.transportInbox, true);
    assert.ok(!JSON.stringify(g).includes(TEST_KEY));

    const bad = async (body: unknown, field: string, code?: string): Promise<void> => {
      const r = await k.call("POST", "/api/settings", body);
      assert.equal(r.status, 400, JSON.stringify(body));
      assert.equal(r.json.error.field, field, JSON.stringify(body));
      if (code) assert.equal(r.json.error.code, code);
    };
    await bad({ capEur: -1 }, "capEur");
    await bad({ capEur: 10001 }, "capEur");
    await bad({ capEur: "5" }, "capEur");
    await bad({ capEur: null }, "capEur");
    await bad({ usdToEur: 0 }, "usdToEur");
    await bad({ webSearch: "yes" }, "webSearch");
    await bad({ baseUrl: "ftp://x" }, "baseUrl");
    await bad({ baseUrl: "https://u:p@x.example/v1" }, "baseUrl");
    await bad({ wowDir: "relative/dir" }, "wowDir");
    await bad({ wowDir: path.join(k.e.dir, "nonexistent") }, "wowDir");
    await bad({ wowDir: k.e.dir }, "wowDir"); // exists but has no WTF/Account
    await bad({ model: "anthropic/claude-sonnet-5.5x" }, "model");
    await bad({ model: 5 }, "model");
    await bad({ apiKey: "sk-x" }, "apiKey", "unknown_field");
    await bad({ configDir: "/tmp" }, "configDir", "unknown_field");
    await bad({ recommendedModel: "x/y" }, "recommendedModel", "unknown_field");
    assert.equal(k.e.cfg.capEur, 20);
    assert.equal(k.wowDirCalls.length, 0);
    assert.equal(loadUserConfig(k.e.cfg.configDir).capEur, undefined, "nothing was saved");

    const ok = await k.call("POST", "/api/settings", { capEur: 7.5, usdToEur: 0.92, webSearch: false });
    assert.equal(ok.status, 200);
    assert.deepEqual([ok.json.capEur, ok.json.usdToEur, ok.json.webSearch], [7.5, 0.92, false]);
    assert.deepEqual([k.e.cfg.capEur, k.e.cfg.usdToEur, k.e.cfg.webSearch], [7.5, 0.92, false], "applied live");
    const saved = loadUserConfig(k.e.cfg.configDir);
    assert.deepEqual([saved.capEur, saved.usdToEur, saved.webSearch], [7.5, 0.92, false]);
    assert.equal(saved.apiKey, TEST_KEY, "saving settings keeps the stored key");
  });
});

test("settings: a field an environment variable sets is refused, nothing is half-applied, and GET names it", async () => {
  await withKit(async (k) => {
    const dotenv = path.join(k.e.dir, ".env");
    fs.writeFileSync(dotenv, "ORACLE_CAP_EUR=50\nORACLE_WOW_DIR=/somewhere/else\nORACLE_MODEL=\n");
    k.e.cfg.dotenvFile = dotenv;
    const g = (await k.call("GET", "/api/settings")).json;
    assert.deepEqual(g.envLocked, ["capEur", "wowDir"], "an empty ORACLE_MODEL locks nothing");
    for (const [body, field, name] of [
      [{ capEur: 5 }, "capEur", "ORACLE_CAP_EUR"],
      [{ webSearch: false, capEur: 5 }, "capEur", "ORACLE_CAP_EUR"],
      [{ wowDir: k.wow }, "wowDir", "ORACLE_WOW_DIR"],
    ] as const) {
      const r = await k.call("POST", "/api/settings", body);
      assert.equal(r.status, 400, JSON.stringify(body));
      assert.deepEqual([r.json.error.code, r.json.error.field], ["bad_setting", field]);
      assert.equal(r.json.error.message, `Set by ${name} in the environment or .env.`);
    }
    assert.deepEqual([k.e.cfg.capEur, k.e.cfg.webSearch], [20, true], "nothing applied live");
    const saved = loadUserConfig(k.e.cfg.configDir);
    assert.deepEqual([saved.capEur, saved.webSearch, saved.wowDir], [undefined, undefined, undefined], "nothing saved");
    // a field no variable sets still saves
    const ok = await k.call("POST", "/api/settings", { webSearch: false });
    assert.equal(ok.status, 200);
    assert.equal(loadUserConfig(k.e.cfg.configDir).webSearch, false);
  });
});

test("settings: a model must be in the tool-capable list; a good one is used for the next question", async () => {
  await withKit(async (k) => {
    k.e.fake.models.push(fixtureJson("models.json"));
    const listing = fixtureJson("models.json").data as Array<any>;
    const noTools = listing.find((m) => !m.supported_parameters.includes("tools"))!;
    const r1 = await k.call("POST", "/api/settings", { model: noTools.id });
    assert.equal(r1.status, 400);
    assert.equal(r1.json.error.field, "model");
    assert.match(r1.json.error.message, /cannot call tools/);
    assert.equal(k.e.cfg.model, "deepseek/deepseek-v4.1-flash-1017");
    const r2 = await k.call("POST", "/api/settings", { model: "anthropic/claude-sonnet-5.5" });
    assert.equal(r2.status, 200);
    assert.equal(r2.json.model, "anthropic/claude-sonnet-5.5");
    assert.equal(k.e.deps.model.id, "anthropic/claude-sonnet-5.5");
    assert.deepEqual(k.e.deps.extras, { cacheControl: true, provider: { only: ["anthropic"], allow_fallbacks: false } });
    assert.equal(loadUserConfig(k.e.cfg.configDir).model, "anthropic/claude-sonnet-5.5");
    // a changed folder must pass checkWowDir, is saved and reported to the watcher owner
    const other = path.join(k.e.dir, "wow2");
    copyDir(k.wow, other);
    const r3 = await k.call("POST", "/api/settings", { wowDir: other });
    assert.equal(r3.status, 200);
    assert.equal(r3.json.wowDir, other);
    assert.deepEqual(k.wowDirCalls, [other]);
    assert.equal(loadUserConfig(k.e.cfg.configDir).wowDir, other);
  });
});

test("models: tool-capable only, sorted by name, with prices; the listing is fetched without a key", async () => {
  await withKit(async (k) => {
    k.e.fake.models.push(fixtureJson("models.json"));
    const r = await k.call("GET", "/api/models");
    assert.equal(r.status, 200);
    assert.equal(typeof r.json.fetchedAt, "number");
    const names: string[] = r.json.models.map((m: any) => m.name);
    assert.deepEqual(names, [...names].sort());
    const all = fixtureJson("models.json").data as Array<any>;
    const toolIds = all.filter((m) => m.supported_parameters.includes("tools")).map((m) => m.id).sort();
    assert.deepEqual(r.json.models.map((m: any) => m.id).sort(), toolIds);
    const ds = r.json.models.find((m: any) => m.id === "deepseek/deepseek-v4.1-flash-1017");
    assert.deepEqual([ds.promptUsdPerMTok, ds.completionUsdPerMTok, ds.priceVaries, ds.priced], [0.14, 0.28, true, true]);
    assert.deepEqual(Object.keys(ds).sort(), ["completionUsdPerMTok", "contextLength", "id", "name", "priceVaries", "priced", "promptUsdPerMTok", "reasoning"]);
    const listingCall = k.e.fake.seen.find((s) => s.url.endsWith("/models"))!;
    assert.equal(listingCall.headers.Authorization, undefined, "no key on the listing");
    // cached: a second call does not fetch again, refresh=1 does
    await k.call("GET", "/api/models");
    assert.equal(k.e.fake.seen.filter((s) => s.url.endsWith("/models")).length, 1);
    k.e.fake.models.push(fixtureJson("models.json"));
    await k.call("GET", "/api/models?refresh=1");
    assert.equal(k.e.fake.seen.filter((s) => s.url.endsWith("/models")).length, 2);
  });
  await withKit(async (k) => {
    k.e.fake.models.push(reply({ error: { message: "down" } }, 503));
    const r = await k.call("GET", "/api/models");
    assert.equal(r.status, 502);
    assert.equal(r.json.error.code, "models_unavailable");
  });
});

test("key: stored through settings (0600), verified once with the key, never echoed; DELETE removes it", async () => {
  await withKit(async (k) => {
    const NEW = "sk-or-v1-FAKE-SECOND-KEY-aaaaaaaa";
    k.e.fake.key.push({ data: { label: "x" } });
    const r = await k.call("POST", "/api/key", { key: NEW });
    assert.equal(r.status, 200);
    assert.deepEqual(r.json, { keyPresent: true, keySource: "config", verified: true });
    assert.ok(!r.text.includes(NEW));
    const check = k.e.fake.seen.filter((s) => s.url.endsWith("/key"));
    assert.equal(check.length, 1);
    assert.equal(check[0].headers.Authorization, `Bearer ${NEW}`, "the pasted key itself was checked");
    assert.equal(loadUserConfig(k.e.cfg.configDir).apiKey, NEW);
    if (process.platform !== "win32") {
      const file = path.join(k.e.cfg.configDir, "config.json");
      assert.equal(fs.statSync(file).mode & 0o777, 0o600);
    }
    k.e.fake.key.length = 0;
    k.e.fake.key.push(reply({ error: { message: "no" } }, 401));
    assert.equal((await k.call("POST", "/api/key", { key: NEW })).json.verified, false);
    k.e.fake.key.length = 0;
    k.e.fake.key.push(reply({ error: { message: "oops" } }, 500));
    assert.equal((await k.call("POST", "/api/key", { key: NEW })).json.verified, null);
    for (const bad of ["", "has space", "tab\there", "x".repeat(513), 5, null, "é", "line\nbreak"]) {
      const b = await k.call("POST", "/api/key", { key: bad });
      assert.equal(b.status, 400, JSON.stringify(bad));
      assert.equal(b.json.error.field, "key");
    }
    assert.equal(loadUserConfig(k.e.cfg.configDir).apiKey, NEW, "a bad key does not replace the stored one");
    const d = await k.call("DELETE", "/api/key");
    assert.deepEqual(d.json, { keyPresent: false, keySource: "none" });
    assert.equal(loadUserConfig(k.e.cfg.configDir).apiKey, undefined);
  });
});

test("paste: a snapshot, an ask and a price book are accepted, an answer is not; invalid text is refused", async () => {
  await withKit(async (k) => {
    const snap = readText("codec", "valid-snap.ao1").trim();
    const p1 = await k.call("POST", "/api/paste", { text: snap });
    assert.deepEqual(p1.json, { kind: "snap", key: SNAP_KEY });
    const p2 = await k.call("POST", "/api/paste", { text: readText("codec", "valid-ask.ao1") });
    assert.deepEqual(p2.json, { kind: "ask", key: SNAP_KEY, question: "Where should I level Blacksmithing from 95?" });
    const p3 = await k.call("POST", "/api/paste", { text: readText("codec", "valid-prices.ao1") });
    assert.equal(p3.json.kind, "prices");
    const p4 = await k.call("POST", "/api/paste", { text: readText("codec", "valid-cards.ao1") });
    assert.equal(p4.status, 400);
    assert.equal(p4.json.error.code, "unsupported_kind");
    for (const text of ["not oracle text", "AO1.snap.5.00000000.AAAA", readText("codec", "invalid-crc.ao1"), "", 5]) {
      const r = await k.call("POST", "/api/paste", { text });
      assert.equal(r.status, 400, String(text));
    }
    const st = (await k.call("GET", "/api/status")).json;
    assert.deepEqual(st.snapshots.map((s: any) => [s.key, s.origin]), [[SNAP_KEY, "paste"]]);
    // the pasted snapshot can be asked about
    queueAnswer(k.e);
    const ask = await k.call("POST", "/api/ask", { question: "q", key: SNAP_KEY });
    assert.equal(ask.status, 200);
  });
});

test("paste: an ask that carries prices gives the helper that book for its character (9.8)", async () => {
  await withKit(async (k) => {
    k.feed("good.lua");
    const ask = JSON.parse(readText("codec", "valid-ask.json"));
    const payload = ask.value ?? ask;
    payload.prices = { v: 1, at: 1795392000, realm: "Synthetic", faction: "Alliance", items: [{ id: 777001, source: "scan", unit: 45, at: 1795392000, qty: 3 }] };
    const p = await k.call("POST", "/api/paste", { text: encode("ask", payload) });
    assert.equal(p.json.kind, "ask");
    const r = await k.call("POST", "/api/tool", { name: "lookup", args: { query: "x" }, key: SNAP_KEY });
    assert.equal(r.status, 200);
    const items = ((k.e.lua.calls.at(-1)!.ctx as any).prices.items as Array<{ id: number }>).map((e) => e.id);
    assert.ok(items.includes(777001), "the question's entries are used");
    assert.ok(items.includes(2835), "over the book the saved file already had");
  });
});

test("tool: runs a Lua tool with the snapshot, no model and no cost", async () => {
  await withKit(async (k) => {
    k.feed("good.lua");
    const r = await k.call("POST", "/api/tool", { name: "lookup", args: { query: "x" }, key: SNAP_KEY });
    assert.equal(r.status, 200);
    assert.equal(r.json.card.title, "Result of lookup");
    assert.ok(r.json.html.includes("<article"));
    assert.equal(k.e.lua.calls.length, 1);
    assert.equal((k.e.lua.calls[0].ctx as any).snapshot.character.name, "Testchar");
    assert.ok((k.e.lua.calls[0].ctx as any).prices, "the realm's price book goes along");
    assert.equal(k.e.fake.seen.length, 0);
    assert.equal(k.e.ledger.rows().length, 0);
    assert.equal((await k.call("POST", "/api/tool", { name: "Bad Name!", key: SNAP_KEY })).status, 400);
    assert.equal((await k.call("POST", "/api/tool", { name: "lookup", args: [1] })).status, 400);
    assert.equal((await k.call("POST", "/api/tool", { name: "lookup", key: "Nobody-Here" })).status, 404);
  });
});

test("ask: answers with cards, the AO1.cards text, cost and the escaped html; the ledger records it", async () => {
  await withKit(async (k) => {
    k.feed("good.lua");
    queueAnswer(k.e);
    const r = await k.call("POST", "/api/ask", { question: "  What next for my Blacksmithing?  ", key: SNAP_KEY });
    assert.equal(r.status, 200);
    for (const f of ["cards", "answer", "costEur", "rounds", "estimated"]) assert.ok(f in r.json, f);
    assert.equal(r.json.rounds, 1);
    assert.equal(r.json.estimated, false);
    assert.ok(Math.abs(r.json.costEur - 0.0004213) < 1e-12);
    assert.equal(decode(r.json.answer, "cards").kind, "cards");
    assert.equal(r.json.cards[0].kind, "answer"); // the model's card, made an answer card by the helper (5.1)
    assert.ok(r.json.html.startsWith("<article"));
    assert.ok(r.json.text.includes("Blacksmithing 95 to 150"));
    const body = JSON.parse(k.e.fake.chatCalls()[0].body!);
    assert.ok(JSON.stringify(body.messages).includes("What next for my Blacksmithing?"));
    assert.equal(k.e.ledger.rows().length, 1);
    const led = (await k.call("GET", "/api/ledger")).json;
    assert.deepEqual([led.month, led.capEur, led.rows.length], ["2026-11", 20, 1]);
    assert.ok(Math.abs(led.totalEur - 0.0004213) < 1e-12);
    assert.equal(led.rows[0].model, "deepseek/deepseek-v4.1-flash-1017");
  });
});

test("ask: no key is 409 no_key, the cap is 402 cap_reached (no fetch), a bad question or character is 400 or 404", async () => {
  await withKit(async (k) => {
    const r = await k.call("POST", "/api/ask", { question: "q" });
    assert.equal(r.status, 409);
    assert.equal(r.json.error.code, "no_key");
    assert.equal(k.e.fake.seen.length, 0);
  }, { withKey: false });
  await withKit(async (k) => {
    k.e.cfg.capEur = 0;
    const r = await k.call("POST", "/api/ask", { question: "q" });
    assert.equal(r.status, 402);
    assert.equal(r.json.error.code, "cap_reached");
    assert.equal(k.e.fake.chatCalls().length, 0);
  });
  await withKit(async (k) => {
    for (const q of ["", "   ", "x".repeat(501), 5, null]) assert.equal((await k.call("POST", "/api/ask", { question: q })).status, 400, String(q).slice(0, 10));
    assert.equal((await k.call("POST", "/api/ask", { question: "x".repeat(500) , key: "Nobody-Here" })).status, 404);
    assert.equal((await k.call("POST", "/api/ask", { question: "q", key: 5 })).status, 400);
    assert.equal(k.e.fake.seen.length, 0);
    k.e.fake.chat.push(reply({ error: { message: "bad" } }, 401));
    const r = await k.call("POST", "/api/ask", { question: "q" });
    assert.equal(r.status, 502);
    assert.equal(r.json.error.code, "unauthorized");
  });
});

test("pending: listed with the answer once made; Answer now answers a stale one and refuses unknown or invalid ids", async () => {
  await withKit(async (k) => {
    k.feed("pending-stale.lua");
    const list = (await k.call("GET", "/api/pending")).json.items;
    assert.deepEqual(list.map((i: any) => [i.id, i.state]), [["q1795300000-3", "stale"]]);
    assert.equal(k.e.fake.chatCalls().length, 0);
    assert.equal((await k.call("POST", "/api/pending/answer", { id: "nope" })).status, 400);
    assert.equal((await k.call("POST", "/api/pending/answer", { id: "q1111111111-1" })).status, 404);
    queueAnswer(k.e);
    const r = await k.call("POST", "/api/pending/answer", { id: "q1795300000-3" });
    assert.equal(r.status, 200);
    assert.equal(r.json.item.state, "answered");
    assert.ok(r.json.item.answer.html.includes("<article"));
    assert.equal(fs.readFileSync(k.inboxFile, "utf8").includes('id = "q1795300000-3"'), true);
    const again = await k.call("POST", "/api/pending/answer", { id: "q1795300000-3" });
    assert.equal(again.status, 200);
    assert.equal(k.e.fake.chatCalls().length, 1, "no second charge");
  });
  await withKit(async (k) => {
    k.feed("pending-stale.lua");
    const r = await k.call("POST", "/api/pending/answer", { id: "q1795300000-3" });
    assert.equal(r.status, 409);
    assert.equal(r.json.error.code, "no_key");
  }, { withKey: false });
});

test("start with the listing down: the unpriced stand-in refuses to spend, then a question re-reads the listing and works", async () => {
  const { createAgentDeps } = await import("../src/agent.ts");
  await withKit(async (k) => {
    const down = (): Promise<Response> => Promise.resolve(reply({ error: { message: "down" } }, 503));
    const platform = { platform: process.platform, env: {}, homedir: k.e.dir };
    // without the option the start fails; with it the stand-in is used
    await assert.rejects(() => createAgentDeps(k.e.cfg, { fetch: down, env: {}, platform }));
    const standIn = await createAgentDeps(k.e.cfg, { fetch: down, env: {}, platform, tolerateListingFailure: true });
    assert.equal(standIn.model.id, "deepseek/deepseek-v4.1-flash-1017");
    assert.equal(standIn.model.pricing, null);
    // the server over the stand-in: the ask is refused before any chat request
    k.e.deps.model = standIn.model;
    const refused = await k.call("POST", "/api/ask", { question: "q" });
    assert.equal(refused.status, 409);
    assert.equal(refused.json.error.code, "no_prices");
    assert.equal(k.e.fake.chatCalls().length, 0);
    // the listing is back: the next question re-reads it and goes through
    k.e.fake.models.push(fixtureJson("models.json"));
    queueAnswer(k.e);
    const ok = await k.call("POST", "/api/ask", { question: "q" });
    assert.equal(ok.status, 200);
    assert.notEqual(k.e.deps.model.pricing, null);
  });
});

test("ask: a thread turn that does not validate is refused as bad_value, and the model is not called", async () => {
  await withKit(async (k) => {
    k.feed("good.lua");
    for (const thread of [[{ question: "q" }], [{ question: "", answer: "a" }], [{ question: "q", answer: "x".repeat(1501) }], "nope", [{ question: "q", answer: "a", at: 5 }]]) {
      const r = await k.call("POST", "/api/ask", { question: "q", key: SNAP_KEY, thread });
      assert.equal(r.status, 400, JSON.stringify(thread).slice(0, 40));
      assert.equal(r.json.error.code, "bad_value");
      assert.equal(r.json.error.field, "thread");
    }
    assert.equal(k.e.fake.seen.length, 0);
  });
});

test("paste: the thread of a pasted question goes to the model when the page asks that question (9.8)", async () => {
  await withKit(async (k) => {
    k.feed("good.lua");
    const ask = JSON.parse(readText("codec", "valid-ask.json"));
    const payload = ask.value ?? ask;
    payload.thread = [{ question: "How do I level mining?", answer: "Mine copper first." }];
    assert.equal((await k.call("POST", "/api/paste", { text: encode("ask", payload) })).json.kind, "ask");
    queueAnswer(k.e);
    assert.equal((await k.call("POST", "/api/ask", { question: payload.question, key: SNAP_KEY })).status, 200);
    const sent = JSON.parse(k.e.fake.chatCalls().at(-1)!.body!).messages;
    assert.deepEqual(sent.slice(1, 3).map((m: any) => m.content), ["How do I level mining?", "Mine copper first."]);
    queueAnswer(k.e);
    assert.equal((await k.call("POST", "/api/ask", { question: "something else", key: SNAP_KEY })).status, 200);
    assert.equal(JSON.parse(k.e.fake.chatCalls().at(-1)!.body!).messages.length, 2, "another question goes alone");
  });
});
