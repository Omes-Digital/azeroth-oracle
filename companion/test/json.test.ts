import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import { canonicalStringify, codePointLength, compareBytes, cutCodePoints, JsonError, parseJson } from "../src/json.ts";
import { fixture, readText } from "./support.ts";

const code = (fn: () => unknown): string => {
  try {
    fn();
  } catch (e) {
    return (e as JsonError).code;
  }
  return "none";
};

test("canonicalStringify: no whitespace, keys sorted bytewise, integers plain (rules 1, 2, 5)", () => {
  assert.equal(canonicalStringify({ b: 1, a: [true, false, null, "x"], B: { z: 0, y: -5 } }), '{"B":{"y":-5,"z":0},"a":[true,false,null,"x"],"b":1}');
  assert.equal(canonicalStringify([]), "[]");
  assert.equal(canonicalStringify({}), "{}");
  assert.equal(canonicalStringify(9007199254740991), "9007199254740991");
});

test("canonicalStringify sorts keys by UTF-8 bytes, not UTF-16 units", () => {
  // U+FF5E (3 bytes EF BD 9E) sorts before U+1F600 (4 bytes F0 ...); UTF-16 order puts the emoji first
  const o = { "\u{1F600}": 1, "～": 2 };
  assert.equal(canonicalStringify(o), '{"～":2,"\u{1F600}":1}');
  assert.ok(compareBytes("～", "\u{1F600}") < 0);
});

test("canonicalStringify escapes exactly as JSON.stringify and rejects lone surrogates (rule 6)", () => {
  const s = '"\\/\b\f\n\r\t\u0001\u001f\u007f|é\u{1F600}';
  assert.equal(canonicalStringify(s), JSON.stringify(s));
  assert.equal(canonicalStringify("\u0001"), '"\\u0001"');
  assert.equal(code(() => canonicalStringify("\ud800")), "json_utf8");
  assert.equal(code(() => canonicalStringify({ ["\udc00"]: 1 })), "json_utf8");
});

test("canonicalStringify rejects non-integers, NaN, infinities, -0 and odd values (rule 5)", () => {
  assert.equal(code(() => canonicalStringify(1.5)), "json_number");
  assert.equal(code(() => canonicalStringify(NaN)), "json_number");
  assert.equal(code(() => canonicalStringify(Infinity)), "json_number");
  assert.equal(code(() => canonicalStringify(-0)), "json_number");
  assert.equal(code(() => canonicalStringify(2 ** 53)), "json_number");
  assert.equal(code(() => canonicalStringify(new Date())), "json_type");
  assert.equal(code(() => canonicalStringify(() => 1)), "json_type");
  assert.equal(canonicalStringify(1.5, { allowFloats: true }), "1.5");
  const cyc: any = {};
  cyc.self = cyc;
  assert.equal(code(() => canonicalStringify(cyc)), "json_table");
});

test("canonicalStringify leaves undefined object members out", () => {
  assert.equal(canonicalStringify({ a: 1, b: undefined }), '{"a":1}');
});

test("parseJson: duplicate keys, lone surrogate escapes and bad UTF-16 are refused (rules 1, 6)", () => {
  assert.equal(code(() => parseJson('{"a":1,"a":2}')), "json_duplicate");
  assert.equal(code(() => parseJson('"\\ud800"')), "json_utf8");
  assert.equal(code(() => parseJson('"\\udc00x"')), "json_utf8");
  assert.equal(code(() => parseJson('"\\ud800\\u0041"')), "json_utf8");
  assert.equal(code(() => parseJson('"\ud800"')), "json_utf8");
  assert.equal(parseJson('"\\ud83d\\ude00"'), "\u{1F600}");
  assert.equal(parseJson('"\\u00e9\\/\\b"'), "é/\b");
});

test("parseJson: syntax errors", () => {
  for (const bad of ["", "{", "[1,]", "{\"a\":}", "01", "1.", "-", "\"a", "\"\u0001\"", "[1] x", "nul", "﻿{}", "{'a':1}", "{\"a\" 1}"]) {
    assert.equal(code(() => parseJson(bad)), "json_syntax", JSON.stringify(bad));
  }
  assert.equal(code(() => parseJson("[".repeat(600) + "]".repeat(600))), "json_depth");
});

test("parseJson keeps __proto__ as an ordinary key", () => {
  const v = parseJson('{"__proto__":{"x":1}}') as Record<string, unknown>;
  assert.deepEqual(Object.keys(v), ["__proto__"]);
  assert.equal(Object.getPrototypeOf(v), Object.prototype);
  assert.equal(canonicalStringify(v), '{"__proto__":{"x":1}}');
});

test("code point length counts supplementary characters once; cut never splits a pair (rule 8)", () => {
  assert.equal(codePointLength("a\u{1F600}é"), 3);
  assert.equal(codePointLength("\ud800"), null);
  assert.equal(cutCodePoints("a\u{1F600}b", 2), "a\u{1F600}");
  assert.equal(cutCodePoints("abc", 9), "abc");
});

test("rule 7: canonicalStringify reproduces the bytes of every codec and card fixture", () => {
  let n = 0;
  for (const dir of ["codec", "cards"]) {
    for (const f of fs.readdirSync(fixture(dir)).filter((x) => x.endsWith(".json") && x !== "index.json")) {
      const bytes = readText(dir, f);
      assert.equal(canonicalStringify(parseJson(bytes), { allowFloats: true }), bytes, `${dir}/${f}`);
      n++;
    }
  }
  assert.ok(n >= 50, `only ${n} fixtures`);
});
