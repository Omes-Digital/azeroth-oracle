// scripts/benchmark.ts on a SavedVariables file holding an AO1.prices string built from price-book-synthetic.json.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import * as fs from "node:fs";
import * as path from "node:path";
import { encode } from "../src/codec.ts";
import { formatMoney } from "../scripts/benchmark.ts";
import { readJson, repoRoot, tmpDir, rmrf } from "./support.ts";

const script = path.join(repoRoot, "companion", "scripts", "benchmark.ts");

function wowWith(prices: Record<string, unknown>): { dir: string; wow: string; cfg: string } {
  const dir = tmpDir("oracle-bench-");
  const wow = path.join(dir, "wow");
  const sv = path.join(wow, "WTF", "Account", "ACCT1", "SavedVariables");
  fs.mkdirSync(sv, { recursive: true });
  const lines = Object.entries(prices).map(([k, v]) => `\t\t[${JSON.stringify(k)}] = ${JSON.stringify(encode("prices", v))},`);
  fs.writeFileSync(path.join(sv, "AzerothOracle.lua"), `AzerothOracleDB = {\n\t["v"] = 1,\n\t["snapshots"] = {\n\t},\n\t["prices"] = {\n${lines.join("\n")}\n\t},\n}\n`);
  return { dir, wow, cfg: path.join(dir, "cfg") };
}

function run(w: { wow: string; cfg: string }, args: string[] = [], wowDir: string | null = w.wow): { status: number | null; out: string; err: string } {
  const env: Record<string, string> = { PATH: process.env.PATH ?? "", ORACLE_CONFIG_DIR: w.cfg };
  if (wowDir) env.ORACLE_WOW_DIR = wowDir;
  const r = spawnSync(process.execPath, [script, ...args], { encoding: "utf8", env, cwd: repoRoot });
  return { status: r.status, out: r.stdout, err: r.stderr };
}

const book = (): any => readJson("price-book-synthetic.json");

test("formatMoney writes copper as gold, silver and copper", () => {
  assert.equal(formatMoney(0), "0g 0s 0c");
  assert.equal(formatMoney(154321), "15g 43s 21c");
  assert.equal(formatMoney(-105), "-0g 1s 5c");
  assert.equal(formatMoney(12.4), "0g 0s 12c");
  assert.equal(formatMoney(undefined), "unknown");
  assert.equal(formatMoney(NaN), "unknown");
});

test("on a real price book: prints the realm key, the book's age and both plans, the free one no dearer and both exact", () => {
  const w = wowWith({ "Synthetic-Alliance": book() });
  try {
    const r = run(w);
    assert.equal(r.err, "");
    assert.equal(r.status, 0, r.out);
    assert.match(r.out, /^Realm key: Synthetic-Alliance$/m);
    assert.match(r.out, /^Price book age: .+ \(built 20\d\d-\d\d-\d\dT/m);
    // The lines of contract 12.1: free plan no dearer than the forced one, both solved exactly.
    const free = /^Free plan: (\d+)g (\d+)s (\d+)c, (\d+(?:\.\d+)?) expected crafts, exact: (true|false)$/m.exec(r.out);
    const forced = /^Forced benchmark plan: (\d+)g (\d+)s (\d+)c, (\d+(?:\.\d+)?) expected crafts, exact: (true|false)$/m.exec(r.out);
    assert.ok(free && forced, r.out);
    const copper = (m: RegExpExecArray): number => Number(m[1]) * 10000 + Number(m[2]) * 100 + Number(m[3]);
    assert.ok(copper(free) <= copper(forced), "the free plan costs no more than the forced benchmark");
    assert.equal(free[5], "true");
    assert.equal(forced[5], "true");
  } finally {
    rmrf(w.dir);
  }
});

test("exit 2 when no price book exists or no game folder is set; --realm-key picks one of several", () => {
  const none = wowWith({});
  try {
    const r = run(none);
    assert.equal(r.status, 2);
    assert.match(r.out, /No price book found/);
    assert.equal(run(none, [], null).status, 2, "no game folder");
    assert.match(run(none, [], null).out, /No game folder is set/);
    assert.equal(run(none, [], path.join(none.dir, "missing")).status, 2);
  } finally {
    rmrf(none.dir);
  }
  const two = wowWith({ "Synthetic-Alliance": book(), "Synthetic-Horde": book() });
  try {
    const a = run(two);
    assert.equal(a.status, 1, "two keys and no --realm-key is an error");
    assert.match(a.out, /--realm-key/);
    assert.match(a.out, /Synthetic-Alliance, Synthetic-Horde/);
    const unknown = run(two, ["--realm-key", "Nowhere-Horde"]);
    assert.equal(unknown.status, 2);
    const picked = run(two, ["--realm-key", "Synthetic-Horde"]);
    assert.match(picked.out, /^Realm key: Synthetic-Horde$/m);
    assert.ok([0, 1].includes(picked.status ?? -1));
  } finally {
    rmrf(two.dir);
  }
});
