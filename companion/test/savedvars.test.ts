import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";
import { LuaParseError, mergeEntries, parseLuaFile, readEntries, watch } from "../src/savedvars.ts";
import type { Entries } from "../src/savedvars.ts";
import { canonicalStringify } from "../src/json.ts";
import { copyDir, fixture, readJson, readText, rmrf, tmpDir } from "./support.ts";

const KEY = "Synthetic-Testchar";
const sv = (f: string): string => fixture("savedvars", f);
const quiet = (): { log: (r: string) => void; lines: string[] } => {
  const lines: string[] = [];
  return { log: (r) => lines.push(r), lines };
};
const codeOf = (fn: () => unknown): string => {
  try {
    fn();
  } catch (e) {
    if (e instanceof LuaParseError) return e.code;
    throw e;
  }
  return "none";
};
const snapJson = readText("codec", "valid-snap.json");

test("good.lua: one snapshot and one price book, no pending", () => {
  const q = quiet();
  const e = readEntries(sv("good.lua"), q);
  assert.deepEqual(Object.keys(e.snapshots), [KEY]);
  assert.equal(e.snapshots[KEY].savedAt, 1795392000);
  assert.equal(canonicalStringify(e.snapshots[KEY].payload), snapJson);
  assert.deepEqual(Object.keys(e.prices), ["Synthetic-Alliance"]);
  assert.equal(e.prices["Synthetic-Alliance"].at, 1795392000);
  assert.deepEqual(e.pending, []);
  assert.deepEqual(q.lines, []);
});

test("bom.lua and crlf.lua read exactly like good.lua", () => {
  const good = readEntries(sv("good.lua"), quiet());
  assert.equal(fs.readFileSync(sv("bom.lua"))[0], 0xef);
  assert.ok(fs.readFileSync(sv("crlf.lua"), "utf8").includes("\r\n"));
  for (const f of ["bom.lua", "crlf.lua"]) assert.deepEqual(readEntries(sv(f), quiet()), good, f);
});

test("partial.lua (a write in progress) is rejected with 'partial'", () => {
  assert.throws(() => readEntries(sv("partial.lua"), quiet()), (e: unknown) => e instanceof LuaParseError && e.code === "partial");
});

test("pending.lua: a valid pending record whose snapshot decodes", () => {
  const e = readEntries(sv("pending.lua"), { ...quiet(), fileIndex: 3 });
  assert.equal(e.pending.length, 1);
  const p = e.pending[0];
  assert.equal(p.id, "q1795392000-7");
  assert.equal(p.text, "Where should I level Blacksmithing from 95?");
  assert.equal(p.askedAt, 1795392000);
  assert.equal(p.key, KEY);
  assert.equal(p.fileIndex, 3);
  // the AO1.snap of snapshot-synthetic.json (contract 13)
  assert.equal(canonicalStringify(p.snapshot), canonicalStringify(readJson("snapshot-synthetic.json")));
});

test("pending-stale.lua reads as valid; its age is the queue's business (askedAt is old against the test clock)", () => {
  const e = readEntries(sv("pending-stale.lua"), quiet());
  assert.equal(e.pending.length, 1);
  const testClock = 1795392100;
  assert.ok(testClock - e.pending[0].askedAt > 21600);
});

test("pending-bad.lua: the record is skipped with a logged reason; snapshots still load", () => {
  const q = quiet();
  const e = readEntries(sv("pending-bad.lua"), q);
  assert.deepEqual(e.pending, []);
  assert.deepEqual(Object.keys(e.snapshots), [KEY]);
  assert.deepEqual(q.lines, ["skipped a pending question: bad id"]);
});

test("bad-entries.lua: each invalid AO1 entry is skipped with its code, no path or key text in the log", () => {
  const q = quiet();
  const e = readEntries(sv("bad-entries.lua"), q);
  assert.deepEqual(Object.keys(e.snapshots), [KEY]);
  assert.deepEqual(Object.keys(e.prices), ["Synthetic-Alliance"]);
  assert.deepEqual(q.lines.sort(), [
    "skipped a price book entry: wrong_kind",
    "skipped a snapshot entry: crc",
    "skipped a snapshot entry: not_oracle",
    "skipped a snapshot entry: wrong_kind",
  ]);
  for (const l of q.lines) assert.ok(!l.includes("Synthetic") && !l.includes(path.sep + "tests"));
});

test("two-accounts: the newest snapshot per key wins, every key is kept, pending records carry their file index", () => {
  const tmp = tmpDir();
  try {
    copyDir(sv("two-accounts"), tmp);
    const dirs = ["ACCT1", "ACCT2"].map((a) => path.join(tmp, "WTF", "Account", a, "SavedVariables", "AzerothOracle.lua"));
    const list = dirs.map((f, i) => readEntries(f, { ...quiet(), fileIndex: i }));
    const merged = mergeEntries(list);
    assert.deepEqual(Object.keys(merged.snapshots).sort(), ["Synthetic-Altchar", KEY]);
    assert.equal(merged.snapshots[KEY].savedAt, 1795392600, "ACCT2 is newer");
    assert.equal((merged.snapshots[KEY].payload as any).money.copper, 200000);
    assert.deepEqual(Object.keys(merged.prices), ["Synthetic-Alliance"]);
    // order of the files does not matter
    assert.equal(mergeEntries([...list].reverse()).snapshots[KEY].savedAt, 1795392600);
  } finally {
    rmrf(tmp);
  }
});

test("parser: accepted syntax", () => {
  const v = parseLuaFile(
    '-- a comment\nA = 1\nB = {\n\t["s"] = "x\\n\\"q\\"\\\\ \\65\\066\\0",\n\t[9] = true, -- [1]\n\t"pos", -0x10, 1.5e2, -2,\n}\nC = nil\nD = { }\nE = {1, 2, 3}\n',
  ) as any;
  assert.equal(v.A, 1);
  assert.equal(v.B.s, 'x\n"q"\\ AB\u0000');
  assert.equal(v.B["9"], true);
  assert.equal(v.B["1"], "pos");
  assert.equal(v.B["2"], -16);
  assert.equal(v.B["3"], 150);
  assert.equal(v.B["4"], -2);
  assert.equal("C" in v, false);
  assert.deepEqual(v.D, {});
  assert.deepEqual(v.E, [1, 2, 3]);
});

test("parser: every string escape of the contract, and backslash-newline", () => {
  const v = parseLuaFile('S = "\\a\\b\\f\\n\\r\\t\\v\\\\\\"\\0\\065x\\\nY"') as any;
  assert.equal(v.S, '\x07\b\f\n\r\t\v\\"\x00Ax\nY');
  const crlf = parseLuaFile('S = "a\\\r\nb"') as any;
  assert.equal(crlf.S, "a\nb");
});

test("parser: decimal byte escapes make UTF-8, raw non-ASCII is kept", () => {
  assert.equal((parseLuaFile('S = "\\195\\169"') as any).S, "é");
  assert.equal((parseLuaFile('S = "é\u{1F600}"') as any).S, "é\u{1F600}");
});

test("parser: LF, CRLF, BOM and several statements", () => {
  assert.deepEqual(parseLuaFile("﻿A = 1\r\nB = 2\r\n"), { A: 1, B: 2 });
  assert.deepEqual(parseLuaFile(Buffer.from([0xef, 0xbb, 0xbf, 0x41, 0x3d, 0x31])), { A: 1 });
  assert.deepEqual(parseLuaFile(""), {});
  assert.deepEqual(parseLuaFile("-- only a comment"), {});
});

test("parser: rejects what the contract names", () => {
  const cases: Array<[string, string]> = [
    ['A = {', "partial"],
    ['A = {1,', "partial"],
    ['A = "abc', "partial"],
    ['A = "abc\nd"', "partial"],
    ['A = {["x"] = ', "partial"],
    ['A', "partial"],
    ['A = "\\255"', "utf8"],
    ['A = "\\237\\160\\128"', "utf8"], // encoded surrogate
    ['A = "\\256"', "syntax"],
    ['A = "\\q"', "syntax"],
    ["A = [[long]]", "unsupported"],
    ["A = [==[long]==]", "unsupported"],
    ["A = {[[long]]}", "unsupported"],
    ["--[[ long comment ]]\nA = 1", "unsupported"],
    ["A = 'single'", "unsupported"],
    ["A = foo", "unsupported"],
    ["A = foo()", "unsupported"],
    ["A = print", "unsupported"],
    ["A = nan", "unsupported"],
    ["A = inf", "unsupported"],
    ["A = -inf", "syntax"],
    ["A = 1e999", "syntax"],
    ["A = 12abc", "syntax"],
    ["A = 1..2", "syntax"],
    ["A = {x = 1}", "unsupported"],
    ["A = {1 2}", "syntax"],
    ["A = {[1 = 2}", "syntax"],
    ['A = {["x"] == 2}', "syntax"],
    ["A == 1", "syntax"],
    ["1 = 2", "syntax"],
    ['os.execute("x")', "syntax"],
    ["function f() end", "syntax"],
    ["A = 1; B = 2", "syntax"],
  ];
  for (const [src, code] of cases) assert.equal(codeOf(() => parseLuaFile(src)), code, JSON.stringify(src));
  assert.equal(codeOf(() => parseLuaFile("A = " + "{".repeat(300) + "}".repeat(300))), "depth");
});

test("parser: files over 64 MB are rejected before parsing", () => {
  assert.equal(codeOf(() => parseLuaFile(Buffer.alloc(64 * 1024 * 1024 + 1, 0x20))), "too_large");
});

test("parser never executes anything: code-looking text stays text or is rejected", () => {
  assert.equal((parseLuaFile('A = "os.execute(\\"x\\")"') as any).A, 'os.execute("x")');
  assert.equal(codeOf(() => parseLuaFile('A = (function() return 1 end)()')), "syntax");
  assert.equal(codeOf(() => parseLuaFile('A = 1 .. 2')), "syntax");
});

test("an unknown shape keeps nothing: a file without AzerothOracleDB, a non-table", () => {
  const tmp = tmpDir();
  try {
    const f = path.join(tmp, "x.lua");
    const q = quiet();
    fs.writeFileSync(f, "Other = {}\n");
    assert.deepEqual(readEntries(f, q), { snapshots: {}, prices: {}, pending: [] });
    fs.writeFileSync(f, "AzerothOracleDB = 5\n");
    assert.deepEqual(readEntries(f, q), { snapshots: {}, prices: {}, pending: [] });
    assert.equal(q.lines.length, 2);
  } finally {
    rmrf(tmp);
  }
});

function waitFor(cond: () => boolean, ms = 4000): Promise<void> {
  return new Promise((resolve, reject) => {
    const t0 = Date.now();
    const tick = (): void => {
      if (cond()) resolve();
      else if (Date.now() - t0 > ms) reject(new Error("timed out"));
      else setTimeout(tick, 20);
    };
    tick();
  });
}

test("watch: initial entries, a partial write keeps the last good result, the completed write is picked up", async () => {
  const tmp = tmpDir();
  const stop: Array<() => void> = [];
  try {
    const file = path.join(tmp, "WTF", "Account", "ACCT1", "SavedVariables", "AzerothOracle.lua");
    fs.mkdirSync(path.dirname(file), { recursive: true });
    const good = fs.readFileSync(sv("good.lua"), "utf8");
    fs.writeFileSync(file, good);
    const seen: Entries[] = [];
    const q = quiet();
    stop.push(watch(tmp, (e) => seen.push(e), { debounceMs: 30, pollMs: 100, log: q.log }));
    await waitFor(() => seen.length >= 1);
    assert.deepEqual(Object.keys(seen[0].snapshots), [KEY]);
    assert.equal(seen[0].pending.length, 0);

    // a write in progress: the parse fails, nothing is emitted, the last good result stands
    fs.writeFileSync(file, fs.readFileSync(sv("partial.lua"), "utf8"));
    await waitFor(() => q.lines.some((l) => l.includes("kept the last good result")));
    assert.equal(seen.length, 1);

    // the write completes (with a pending question this time)
    fs.writeFileSync(file, fs.readFileSync(sv("pending.lua"), "utf8"));
    await waitFor(() => seen.length >= 2);
    const last = seen[seen.length - 1];
    assert.equal(last.pending[0].id, "q1795392000-7");
    assert.equal(last.snapshots[KEY].savedAt, 1795392000);

    // the same content again: no new emission
    const n = seen.length;
    fs.writeFileSync(file, fs.readFileSync(sv("pending.lua"), "utf8"));
    await new Promise((r) => setTimeout(r, 400));
    assert.ok(seen.length <= n + 1);
  } finally {
    for (const s of stop) s();
    rmrf(tmp);
  }
});

test("watch: a file that appears later is found by the poll", async () => {
  const tmp = tmpDir();
  const stop: Array<() => void> = [];
  try {
    fs.mkdirSync(path.join(tmp, "WTF", "Account", "ACCT1"), { recursive: true });
    const seen: Entries[] = [];
    stop.push(watch(tmp, (e) => seen.push(e), { debounceMs: 30, pollMs: 80, log: () => {} }));
    await waitFor(() => seen.length >= 1);
    assert.deepEqual(seen[0], { snapshots: {}, prices: {}, pending: [] });
    const file = path.join(tmp, "WTF", "Account", "ACCT1", "SavedVariables", "AzerothOracle.lua");
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.copyFileSync(sv("good.lua"), file);
    await waitFor(() => seen.some((e) => Object.keys(e.snapshots).length === 1));
  } finally {
    for (const s of stop) s();
    rmrf(tmp);
  }
});

test("fixtures: the AO1 texts inside the SavedVariables files are the codec fixtures", () => {
  const e = readEntries(sv("good.lua"), quiet());
  assert.equal(e.snapshots[KEY].text, readText("codec", "valid-snap.ao1").trim());
  assert.equal(e.prices["Synthetic-Alliance"].text, readText("codec", "valid-prices.ao1").trim());
  assert.equal(readJson("codec", "valid-snap.json").character.name, "Testchar");
});

const withThread = (thread: string): string => {
  const dir = tmpDir();
  const src = fs.readFileSync(sv("pending.lua"), "utf8");
  const out = src.replace(/(\t\t\["snapshot"\] = "[^"]*",\n)(\t\},\n\t\["askSeq"\])/, `$1${thread}$2`);
  assert.notEqual(out, src, "the thread went into the pending record");
  const p = path.join(dir, "AzerothOracle.lua");
  fs.writeFileSync(p, out);
  return p;
};

test("a pending record carries the thread of its topic (9.8)", () => {
  const file = withThread('\t\t["thread"] = {\n\t\t\t{\n\t\t\t\t["question"] = "How do I level mining?",\n\t\t\t\t["answer"] = "Mine copper first.",\n\t\t\t}, -- [1]\n\t\t},\n');
  try {
    const q = quiet();
    const e = readEntries(file, q);
    assert.deepEqual(e.pending[0].thread, [{ question: "How do I level mining?", answer: "Mine copper first." }]);
    assert.deepEqual(q.lines, []);
  } finally {
    rmrf(path.dirname(file));
  }
});

test("a pending record whose thread does not validate is still asked, without the thread", () => {
  const file = withThread('\t\t["thread"] = {\n\t\t\t{\n\t\t\t\t["question"] = "How do I level mining?",\n\t\t\t}, -- [1]\n\t\t},\n');
  try {
    const q = quiet();
    const e = readEntries(file, q);
    assert.equal(e.pending.length, 1);
    assert.equal(e.pending[0].thread, undefined);
    assert.ok(q.lines.includes("a pending question's thread is not valid: asked without it"));
  } finally {
    rmrf(path.dirname(file));
  }
});
