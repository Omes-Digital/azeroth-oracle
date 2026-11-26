import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import { b64decode, b64encode, CodecError, crc32, decode, encode, MAX_LEN } from "../src/codec.ts";
import type { Kind } from "../src/codec.ts";
import { canonicalStringify } from "../src/json.ts";
import { readJson, readText } from "./support.ts";

const REF_PAYLOAD = '{"at":1795392000,"items":[{"at":1795392000,"id":2835,"source":"synthetic","unit":40}],"v":1}';
const REF_TEXT =
  "AO1.prices.92.f9113fce.eyJhdCI6MTc5NTM5MjAwMCwiaXRlbXMiOlt7ImF0IjoxNzk1MzkyMDAwLCJpZCI6MjgzNSwic291cmNlIjoic3ludGhldGljIiwidW5pdCI6NDB9XSwidiI6MX0";

const codeOf = (fn: () => unknown): { code: string; path?: string } => {
  try {
    fn();
  } catch (e) {
    if (e instanceof CodecError) return { code: e.code, path: e.path };
    throw e;
  }
  return { code: "none" };
};

test("#codec crc32 check value", () => {
  assert.equal(crc32(Buffer.from("123456789")).toString(16), "cbf43926");
  assert.equal(crc32(new Uint8Array(0)), 0);
});

test("#codec reference vector, both directions", () => {
  const payload = JSON.parse(REF_PAYLOAD);
  assert.equal(encode("prices", payload), REF_TEXT);
  const d = decode(REF_TEXT);
  assert.equal(d.kind, "prices");
  assert.equal(canonicalStringify(d.payload), REF_PAYLOAD);
});

test("#codec base64url helpers", () => {
  for (const s of ["", "a", "ab", "abc", "abcd", "ÿ\u0000þ"]) {
    const bytes = Buffer.from(s, "latin1");
    assert.equal(b64encode(bytes), bytes.toString("base64url"));
    assert.deepEqual(Buffer.from(b64decode(b64encode(bytes))), bytes);
  }
  assert.equal(codeOf(() => b64decode("ab+d")).code, "alphabet");
  assert.equal(codeOf(() => b64decode("abcde")).code, "body");
  assert.equal(codeOf(() => b64decode("ab")).code, "body"); // b has nonzero unused bits
  assert.equal(codeOf(() => b64decode("abc=")).code, "alphabet");
});

const index: Array<{ name: string; kind: Kind; valid: boolean; error?: string; expect?: Kind }> = readJson("codec", "index.json");

test("#codec the index covers every error code of section 6", () => {
  const want = ["empty", "not_oracle", "version", "format", "kind", "wrong_kind", "too_large", "alphabet", "body", "truncated", "length", "crc", "json", "schema"];
  const have = new Set(index.filter((f) => !f.valid).map((f) => f.error));
  for (const c of want) assert.ok(have.has(c), `no fixture for ${c}`);
  assert.ok(index.filter((f) => f.valid).length >= 8);
});

for (const f of index) {
  if (f.valid) {
    test(`#codec valid fixture ${f.name}: decode and encode`, () => {
      const text = readText("codec", f.name + ".ao1");
      const json = readText("codec", f.name + ".json");
      const d = decode(text, f.expect);
      assert.equal(d.kind, f.kind);
      assert.equal(canonicalStringify(d.payload), json);
      assert.equal(encode(f.kind, d.payload), text.replace(/[ \t\r\n]/g, ""));
    });
  } else {
    test(`#codec invalid fixture ${f.name}: ${f.error}`, () => {
      const text = readText("codec", f.name + ".ao1");
      const r = codeOf(() => decode(text, f.expect));
      assert.equal(r.code, f.error);
      if (f.error === "schema") assert.ok(typeof r.path === "string");
    });
  }
}

test("#codec the 200 KB snapshot is under the limit and round-trips", () => {
  const json = readText("codec", "valid-snap-200k.json");
  assert.ok(Buffer.byteLength(json) > 190000);
  assert.equal(canonicalStringify(decode(readText("codec", "valid-snap-200k.ao1")).payload), json);
});

test("#codec whitespace inside the text is ignored, anywhere", () => {
  const spaced = REF_TEXT.replace(/(.{7})/g, "$1 \t\r\n");
  assert.equal(decode(spaced).kind, "prices");
});

test("#codec decode order: wrong kind before length and crc checks, version message names the version", () => {
  assert.equal(codeOf(() => decode(REF_TEXT, "snap")).code, "wrong_kind");
  const v2 = codeOf(() => decode("AO2.prices.1.00000000.AA"));
  assert.equal(v2.code, "version");
  assert.equal(codeOf(() => decode("")).code, "empty");
  assert.equal(codeOf(() => decode("  \n ")).code, "empty");
  assert.equal(codeOf(() => decode("hello")).code, "not_oracle");
  assert.equal(codeOf(() => decode(`AO1.prices.${MAX_LEN + 1}.00000000.AA`)).code, "too_large");
  assert.equal(codeOf(() => decode("AO1.prices.01.00000000.AA")).code, "format");
  assert.equal(codeOf(() => decode("AO1.prices.1.0000000G.AA")).code, "format");
});

test("#codec encode refuses an unknown kind, an invalid payload and an oversize one", () => {
  assert.equal(codeOf(() => encode("nope" as Kind, {})).code, "kind");
  const bad = codeOf(() => encode("prices", { v: 1, at: 1, items: [{ id: 1, source: "x", unit: 1, at: 1 }] }));
  assert.equal(bad.code, "schema");
  assert.equal(bad.path, "/items/0/source");
  const big = readJson("codec", "valid-snap.json");
  big.hidden = Array.from({ length: 60000 }, (_, i) => "x".repeat(20) + i);
  assert.equal(codeOf(() => encode("snap", big)).code, "too_large");
  assert.equal(codeOf(() => encode("prices", { v: 1, at: 1.5, items: [] })).code, "schema");
});

test("#codec supplementary-plane and escape payloads survive both ways", () => {
  const p = readJson("codec", "valid-escapes.json");
  assert.deepEqual(decode(encode("cards", p)).payload, p);
});
