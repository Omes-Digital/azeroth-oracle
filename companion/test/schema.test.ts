import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import { validate } from "../src/schema.ts";
import type { SchemaName } from "../src/schema.ts";
import { fixture, readJson } from "./support.ts";

const names = fs.readdirSync(fixture("cards")).filter((n) => n.endsWith(".json")).sort();

test("card fixtures exist in both kinds", () => {
  assert.ok(names.filter((n) => n.startsWith("valid-")).length >= 10);
  assert.ok(names.filter((n) => n.startsWith("invalid-")).length >= 20);
});

for (const name of names) {
  test(`fixture ${name}`, () => {
    const f = readJson("cards", name);
    const issues = validate((f.schema ?? "card") as SchemaName, f.value);
    if (name.startsWith("valid-")) {
      assert.deepEqual(issues, []);
    } else {
      assert.ok(issues.length > 0);
      assert.ok(issues.some((i) => i.path === f.expectPath), `expected ${f.expectPath} among ${issues.map((i) => i.path).join(", ")}`);
    }
  });
}

test("title length counts code points: 120 pass, 121 fail", () => {
  const card = readJson("cards", "valid-card-example.json").value;
  card.title = "é\u{1F600}a".repeat(40);
  assert.deepEqual(validate("card", card), []);
  card.title += "\u{1F409}";
  assert.equal(validate("card", card)[0].path, "/title");
});

test("a hidden snapshot path may be absent", () => {
  const snap = readJson("codec", "valid-snap.json");
  delete snap.money;
  assert.equal(validate("snapshot", snap)[0].path, "/money");
  snap.hidden = ["money"];
  assert.deepEqual(validate("snapshot", snap), []);
});

test("every codec payload fixture validates against its kind's schema", () => {
  const schemaOf: Record<string, SchemaName> = { snap: "snapshot", ask: "ask", cards: "answer", prices: "prices" };
  for (const f of readJson("codec", "index.json")) {
    if (!f.valid) continue;
    assert.deepEqual(validate(schemaOf[f.kind], readJson("codec", f.name + ".json")), [], f.name);
  }
});

test("null, unknown fields and non-integers are refused; unknown schema names report", () => {
  const card = readJson("cards", "valid-card-example.json").value;
  assert.equal(validate("card", { ...card, extra: 1 })[0].path, "/extra");
  assert.equal(validate("card", { ...card, subtitle: null })[0].path, "/subtitle");
  assert.equal(validate("card", { ...card, at: 1.5 })[0].path, "/at");
  assert.equal(validate("nope" as SchemaName, {})[0].path, "");
  assert.equal(validate("card", "x")[0].path, "");
});

test("prices: unit must be an integer >= 1 in an entry and in a book row", () => {
  const book = (entry: Record<string, unknown>) => ({ v: 1, at: 1795392000, items: [{ id: 2840, source: "scan", at: 1795392000, ...entry }] });
  assert.deepEqual(validate("prices", book({ unit: 1 })), []);
  assert.deepEqual(validate("prices", book({ unit: 5, qty: 3, book: [{ unit: 1, qty: 3 }] })), []);
  for (const bad of [0, -5]) {
    assert.ok(validate("prices", book({ unit: bad })).some((i) => i.path === "/items/0/unit"), `entry unit ${bad}`);
    assert.ok(validate("prices", book({ unit: 5, qty: 3, book: [{ unit: bad, qty: 3 }] })).some((i) => i.path === "/items/0/book/0/unit"), `book unit ${bad}`);
  }
});

test("ask: may carry a price book (9.8), and only a valid one", () => {
  const ask = readJson("codec", "valid-ask.json");
  const q = ask.value ?? ask;
  q.prices = { v: 1, at: 1795392000, realm: "Synthetic", faction: "Alliance", items: [{ id: 2840, source: "scan", unit: 45, at: 1795392000, qty: 3 }] };
  assert.deepEqual(validate("ask", q), []);
  q.prices.items[0].unit = 0;
  assert.ok(validate("ask", q).some((e) => e.path === "/prices/items/0/unit"));
});

test("ask: may carry a thread of one to four turns (9.8), and only a valid one", () => {
  const ask = readJson("codec", "valid-ask.json");
  const q = ask.value ?? ask;
  q.thread = [{ question: "How do I level mining?", answer: "Mine copper first." }];
  assert.deepEqual(validate("ask", q), []);
  q.thread = [];
  assert.ok(validate("ask", q).some((e) => e.path === "/thread"));
  q.thread = Array.from({ length: 5 }, () => ({ question: "q", answer: "a" }));
  assert.ok(validate("ask", q).some((e) => e.path === "/thread"));
  q.thread = [{ question: "q", answer: "x".repeat(1501) }];
  assert.ok(validate("ask", q).some((e) => e.path === "/thread/0/answer"));
  q.thread = [{ question: "q", answer: "a", extra: 1 }];
  assert.ok(validate("ask", q).length > 0, "no other fields");
});
