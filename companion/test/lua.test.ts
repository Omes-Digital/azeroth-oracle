import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import * as fs from "node:fs";
import * as path from "node:path";
import { decodeWithHost, encodeWithHost, host, HostError, listTools, parse, runTool } from "../src/lua.ts";
import { readJson, readText, rmrf, tmpDir } from "./support.ts";

const hasLuajit = spawnSync("luajit", ["-v"]).status === 0;
const lua = { skip: hasLuajit ? false : "luajit is not installed" };

const fakeHost = (js: string): { opts: { luajit: string; hostScript: string; timeoutMs: number }; done: () => void } => {
  const dir = tmpDir();
  const file = path.join(dir, "fake-host.js");
  fs.writeFileSync(file, js);
  return { opts: { luajit: process.execPath, hostScript: file, timeoutMs: 3000 }, done: () => rmrf(dir) };
};

test("a host that never answers is killed at the timeout", async () => {
  const f = fakeHost("setInterval(() => {}, 1000);");
  try {
    const t0 = Date.now();
    await assert.rejects(host({ op: "list" }, { ...f.opts, timeoutMs: 250 }), (e: unknown) => e instanceof HostError && e.code === "timeout");
    assert.ok(Date.now() - t0 < 2500);
  } finally {
    f.done();
  }
});

test("a host that crashes or prints junk gives a HostError, and the next call starts a fresh process", async () => {
  const crash = fakeHost('process.stderr.write("boom\\n"); process.exit(2);');
  const junk = fakeHost('process.stdin.resume(); process.stdin.on("end", () => { console.log("not json"); });');
  const good = fakeHost('let b = ""; process.stdin.on("data", (d) => (b += d)); process.stdin.on("end", () => console.log(JSON.stringify({ ok: true, echo: JSON.parse(b) })));');
  try {
    await assert.rejects(host({ op: "list" }, crash.opts), (e: unknown) => e instanceof HostError && e.code === "no_reply" && e.exitCode === 2 && /boom/.test(e.message));
    await assert.rejects(host({ op: "list" }, junk.opts), (e: unknown) => e instanceof HostError && e.code === "bad_reply");
    const r = await host({ op: "x", n: 1 }, good.opts);
    assert.deepEqual(r, { ok: true, echo: { op: "x", n: 1 } });
  } finally {
    crash.done();
    junk.done();
    good.done();
  }
});

test("a missing LuaJIT is reported as such", async () => {
  await assert.rejects(host({ op: "list" }, { luajit: "definitely-not-a-luajit-binary" }), (e: unknown) => e instanceof HostError && e.code === "no_luajit");
});

test("the child gets no API key or other secrets from the parent environment", async () => {
  const f = fakeHost('process.stdin.resume(); process.stdin.on("end", () => console.log(JSON.stringify({ ok: true, keys: Object.keys(process.env) })));');
  process.env.OPENROUTER_API_KEY = "sk-test-not-for-children";
  try {
    const r = (await host({ op: "list" }, f.opts)) as { ok: true; keys: string[] };
    assert.ok(!r.keys.includes("OPENROUTER_API_KEY"));
  } finally {
    delete process.env.OPENROUTER_API_KEY;
    f.done();
  }
});

test("a request that cannot be encoded is refused before spawning", async () => {
  await assert.rejects(host({ op: "x", bad: "\ud800" }), (e: unknown) => e instanceof HostError && e.code === "request");
});

test("host: list and parse through the real LuaJIT host", lua, async () => {
  const tools = await listTools();
  assert.ok(Array.isArray(tools));
  assert.deepEqual(await parse("zzzz nothing matches this sentence 12345"), { unknown: true });
});

test("host: encode and decode agree with the codec fixtures", lua, async () => {
  const payload = readJson("codec", "valid-prices.json");
  const text = await encodeWithHost("prices", payload);
  assert.equal(text, readText("codec", "valid-prices.ao1").trim());
  const r = await decodeWithHost(text, "prices");
  assert.equal(r.ok, true);
  const bad = await decodeWithHost(readText("codec", "invalid-crc.ao1"));
  assert.deepEqual(bad.ok === false && bad.error.code, "crc");
  const wrong = await host({ op: "encode", kind: "nope", payload: {} });
  assert.equal(wrong.ok === false && wrong.error.code, "kind");
});

test("host: the 200 KB fixture crosses the pipe in both directions", lua, async () => {
  const payload = readJson("codec", "valid-snap-200k.json");
  const text = await encodeWithHost("snap", payload);
  assert.equal(text, readText("codec", "valid-snap-200k.ao1").trim());
});

test("host: errors keep the host's code and shape; unknown tools throw HostError", lua, async () => {
  const r = await host({ op: "nope" });
  assert.deepEqual(r, { ok: false, error: { code: "unknown_op", message: "unknown op nope", path: "/op" } });
  await assert.rejects(runTool("no_such_tool", {}, { now: 1795392000 }), (e: unknown) => e instanceof HostError && e.code === "unknown_tool");
});

test("host: validate op", lua, async () => {
  const r = (await host({ op: "validate", schema: "card", value: { v: 2 } })) as { ok: true; valid: boolean; errors: unknown[] };
  assert.equal(r.valid, false);
  assert.ok(r.errors.length > 0);
});
