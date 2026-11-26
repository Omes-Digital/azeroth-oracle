// Contract 13: after a full fake-transport ask, a pending answer and calls to every /api route, the test key appears
// only in the Authorization header of requests to the fake transport: in no outbound body or URL, no file under
// dataDir, no Inbox.lua, no HTTP response, no page and nothing written to stdout or stderr.
import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";
import { spawn } from "node:child_process";
import { chatFixture, fixtureJson, reply, TEST_KEY } from "./harness.ts";
import { makeKit } from "./serverkit.ts";
import { readText, repoRoot, tmpDir, rmrf, walk } from "./support.ts";

const KEY_FORMS = (k: string): string[] => [k, JSON.stringify(k).slice(1, -1), encodeURIComponent(k), Buffer.from(k).toString("base64")];

function capture(): { stop: () => string } {
  const chunks: string[] = [];
  const o = process.stdout.write.bind(process.stdout);
  const e = process.stderr.write.bind(process.stderr);
  process.stdout.write = ((c: unknown, ...a: unknown[]) => (chunks.push(String(c)), (o as any)(c, ...a))) as typeof process.stdout.write;
  process.stderr.write = ((c: unknown, ...a: unknown[]) => (chunks.push(String(c)), (e as any)(c, ...a))) as typeof process.stderr.write;
  return {
    stop: () => {
      process.stdout.write = o as typeof process.stdout.write;
      process.stderr.write = e as typeof process.stderr.write;
      return chunks.join("");
    },
  };
}

test("the key leaves only as an Authorization header: ask, pending answer and every /api route", async () => {
  const k = await makeKit({ savedvars: null, withKey: false });
  const cap = capture();
  let console_ = "";
  try {
    // the key arrives through the key route, like on the page
    k.e.fake.key.push({ data: {} });
    assert.equal((await k.call("POST", "/api/key", { key: TEST_KEY })).status, 200);
    k.e.fake.models.push(fixtureJson("models.json"));
    k.e.fake.chat.push(chatFixture("chat-tool-call.json"), chatFixture("chat-no-tool-call.json"));

    const calls = [
      await k.raw("GET", "/"),
      await k.raw("GET", "/app.js"),
      await k.raw("GET", "/app.css"),
      await k.call("GET", "/api/status"),
      await k.call("GET", "/api/settings"),
      await k.call("POST", "/api/settings", { capEur: 9, webSearch: false, model: "anthropic/claude-sonnet-5.5" }),
      await k.call("POST", "/api/settings", { capEur: -1 }),
      await k.call("GET", "/api/models"),
      await k.call("GET", "/api/models?refresh=1"),
      await k.call("POST", "/api/paste", { text: readText("codec", "valid-snap.ao1") }),
      await k.call("POST", "/api/paste", { text: `AO1.snap.${TEST_KEY}` }),
      await k.call("POST", "/api/tool", { name: "lookup", args: { query: TEST_KEY }, key: "Synthetic-Testchar" }),
      await k.call("POST", "/api/ask", { question: `my key is ${TEST_KEY}, what next?`, key: "Synthetic-Testchar" }),
      await k.call("GET", "/api/ledger"),
      await k.call("GET", "/api/pending"),
      await k.call("POST", "/api/key", { key: "x".repeat(600) }),
    ];
    assert.ok(calls.every((r) => r.status < 500 || r.status === 502), "no internal error");

    // a provider error that echoes the key, through the ask route
    k.e.fake.chat.length = 0;
    k.e.fake.chat.push(reply({ error: { message: `rejected ${TEST_KEY}` } }, 401));
    const echoed = await k.call("POST", "/api/ask", { question: "q" });
    assert.equal(echoed.status, 502);

    // a pending question from the game, answered and written to Inbox.lua
    k.e.fake.chat.length = 0;
    k.e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    k.feed("pending.lua");
    await k.queue.whenIdle();
    assert.ok(fs.readFileSync(k.inboxFile, "utf8").includes("q1795392000-7"));
    // and one that fails with the key in the provider's message
    k.e.fake.chat.length = 0;
    k.e.fake.chat.push(reply({ error: { message: `rejected ${TEST_KEY}` } }, 401));
    k.feed("pending-stale.lua");
    await k.queue.answerNow("q1795300000-3");
    assert.equal(k.queue.list().find((v) => v.id === "q1795300000-3")!.state, "failed");

    assert.equal((await k.call("POST", "/api/pending/answer", { id: "q1795300000-3" })).status, 200);
    assert.equal((await k.call("DELETE", "/api/key")).status, 200);
    assert.equal((await k.call("GET", "/api/status")).status, 200);
  } finally {
    console_ = cap.stop();
  }
  try {
    const forms = KEY_FORMS(TEST_KEY);
    const has = (text: string): boolean => forms.some((f) => text.includes(f));

    // the fake transport saw the key only in Authorization headers
    assert.ok(k.e.fake.seen.length > 0);
    let withAuth = 0;
    for (const s of k.e.fake.seen) {
      assert.ok(!has(s.url), "url");
      assert.ok(!has(s.body ?? ""), `body of ${s.method} ${s.url.split("/").slice(-1)[0]}`);
      for (const [h, v] of Object.entries(s.headers)) {
        if (h.toLowerCase() === "authorization") {
          assert.ok(v === `Bearer ${TEST_KEY}` || v.startsWith("Bearer sk-"), "bearer form");
          withAuth++;
        } else assert.ok(!has(v), `header ${h}`);
      }
    }
    assert.ok(withAuth > 0);
    assert.ok(k.e.logs.every((r) => !has(JSON.stringify(r))), "the outbound log records");

    // no response and no page
    assert.ok(k.responses.length >= 20);
    for (const r of k.responses) assert.ok(!has(r), "an HTTP response held the key");

    // no file under dataDir, none in the game folder
    const files = walk(k.e.dataDir);
    assert.ok(files.includes("ledger.jsonl") && files.includes("inbox-state.json") && files.includes("models-cache.json"), files.join(","));
    for (const f of files) assert.ok(!has(fs.readFileSync(path.join(k.e.dataDir, f), "utf8")), `dataDir/${f}`);
    for (const f of walk(k.wow)) assert.ok(!has(fs.readFileSync(path.join(k.wow, f), "utf8")), `game folder/${f}`);
    assert.ok(!has(fs.readFileSync(k.inboxFile, "utf8")));
    // the user config file is the one place the key may live, and the DELETE above removed it
    const cfgFile = path.join(k.e.cfg.configDir, "config.json");
    assert.ok(!has(fs.readFileSync(cfgFile, "utf8")), "the key was removed from the user config");

    // nothing on stdout or stderr
    assert.ok(!has(console_), "stdout or stderr held the key");
  } finally {
    await k.close();
  }
});

test("main.ts for real: the local address and the data folder on stdout and nothing else, no key and no token anywhere on stdout or stderr, page and status work", async () => {
  const cfgDir = tmpDir("oracle-main-");
  try {
    const env: Record<string, string> = {
      PATH: process.env.PATH ?? "",
      ORACLE_PORT: "0",
      ORACLE_CONFIG_DIR: cfgDir,
      ORACLE_BASE_URL: "http://127.0.0.1:9/v1", // the listing cannot load: the page must still start
      OPENROUTER_API_KEY: TEST_KEY,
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
    const page = await fetch(url + "/");
    const html = await page.text();
    assert.equal(page.status, 200);
    const token = /name="oracle-token" content="([0-9a-f]{48})"/.exec(html)![1];
    const status = await fetch(url + "/api/status", { headers: { "X-Oracle-Token": token } });
    const sj = (await status.json()) as any;
    assert.equal(status.status, 200);
    assert.equal(sj.keyPresent, true);
    assert.equal(sj.keySource, "env");
    assert.equal(sj.setupNeeded, true, "no game folder yet");
    assert.equal((await fetch(url + "/api/status")).status, 403);
    child.kill("SIGTERM");
    await new Promise((r) => child.on("exit", r));
    const printed = out.trim().split("\n");
    assert.equal(printed.length, 2, "two lines on stdout: " + out);
    assert.match(printed[0], /^Azeroth Oracle helper is running\. Open http:\/\/127\.0\.0\.1:\d+ in your browser\. Press Ctrl\+C to stop\.$/);
    assert.equal(printed[1], `Its request log and spend ledger are kept in ${path.join(repoRoot, "companion", ".data")}`);
    for (const text of [out, err, html, JSON.stringify(sj)]) assert.ok(!text.includes(TEST_KEY), "the key is in an output");
    for (const text of [out, err]) assert.ok(!text.includes(token), "the run token is printed");
  } finally {
    rmrf(cfgDir);
  }
});
