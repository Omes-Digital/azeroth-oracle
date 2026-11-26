// A snapshot or a price book that fails only because it holds fields this helper does not know comes from an addon
// newer than the helper. The helper then says so and says to update the helper, in place of a schema error.

import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import { b64encode, CodecError, crc32, decode, NEWER_ADDON, NEWER_PRICES, NEWER_SAVED } from "../src/codec.ts";
import type { Kind } from "../src/codec.ts";
import { canonicalStringify } from "../src/json.ts";
import { pricesUnreadable } from "../src/inbox.ts";
import { entriesFromDb, mergeEntries } from "../src/savedvars.ts";
import { validate } from "../src/schema.ts";
import { makeKit, parseInbox, queueAnswer } from "./serverkit.ts";
import { readText } from "./support.ts";

const hex8 = (n: number): string => (n >>> 0).toString(16).padStart(8, "0");
/** AO1 text of a payload that the schema would refuse to encode. */
function envelope(kind: Kind, payload: unknown): string {
  const bytes = Buffer.from(canonicalStringify(payload), "utf8");
  return `AO1.${kind}.${bytes.length}.${hex8(crc32(bytes))}.${b64encode(bytes)}`;
}
const snapshot = (): Record<string, any> => decode(readText("codec", "valid-snap-auctions.ao1"), "snap").payload as Record<string, any>;
const prices = (): Record<string, any> => decode(readText("codec", "valid-prices-tsm.ao1"), "prices").payload as Record<string, any>;

/** A snapshot as a newer addon would write it: a field in the auctions part and one at the top that this helper lacks. */
function newerSnapshot(): string {
  const s = snapshot();
  s.auctions.soldToday = 3;
  s.futurePart = { at: s.savedAt };
  return envelope("snap", s);
}
function newerPrices(): string {
  const p = prices();
  p.items[0].saleRate = 12;
  return envelope("prices", p);
}
function codecError(fn: () => unknown): CodecError {
  try {
    fn();
  } catch (e) {
    if (e instanceof CodecError) return e;
    throw e;
  }
  throw new Error("did not throw");
}
const pending = (snap: string): Record<string, unknown> => ({ id: "q1795392000-7", text: "What should I list?", askedAt: 1795392000, key: "Synthetic-Testchar", snapshot: snap });

test("decode marks a text that fails only on unknown fields, and nothing else", () => {
  const a = codecError(() => decode(newerSnapshot(), "snap"));
  assert.equal(a.code, "schema");
  assert.equal(a.newer, true);
  const b = codecError(() => decode(newerPrices(), "prices"));
  assert.equal(b.code, "schema");
  assert.equal(b.newer, true);
  // an unknown field beside a wrong value is a damaged text, not a newer addon
  const s = snapshot();
  s.auctions.soldToday = 3;
  s.auctions.items[0].count = 0;
  assert.notEqual(codecError(() => decode(envelope("snap", s), "snap")).newer, true);
  const p = prices();
  p.v = 2;
  assert.notEqual(codecError(() => decode(envelope("prices", p), "prices")).newer, true);
  assert.equal(validate("snapshot", snapshot()).length, 0);
});

test("the two texts say what to do and name no schema", () => {
  assert.equal(NEWER_ADDON, "The addon in the game is newer than this helper and sent data the helper cannot read. Update the helper, then ask again.");
  assert.equal(NEWER_PRICES, "The addon in the game is newer than this helper, so the helper could not read your prices. Update the helper.");
});

test("paste: a newer snapshot or price book is refused with that text, a damaged one with the old one", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    for (const text of [newerSnapshot(), newerPrices()]) {
      const r = await k.call("POST", "/api/paste", { text });
      assert.equal(r.status, 400);
      assert.deepEqual(r.json.error, { code: "newer_addon", message: NEWER_ADDON });
    }
    const bad = prices();
    bad.v = 2;
    const r = await k.call("POST", "/api/paste", { text: envelope("prices", bad) });
    assert.equal(r.status, 400);
    assert.equal(r.json.error.code, "bad_data");
  } finally {
    await k.close();
  }
});

test("SavedVariables: a newer entry is skipped with its own reason and remembered", () => {
  const lines: string[] = [];
  const ent = entriesFromDb(
    { v: 1, snapshots: { "Synthetic-Testchar": newerSnapshot() }, prices: { "Synthetic-Alliance": newerPrices() }, pending: pending(newerSnapshot()) },
    { log: (r) => lines.push(r) },
  );
  assert.deepEqual(lines, ["skipped a snapshot entry: newer addon", "skipped a price book entry: newer addon", "a pending question has a snapshot from a newer addon"]);
  assert.deepEqual(ent.snapshots, {});
  assert.deepEqual(ent.prices, {});
  assert.deepEqual(ent.newer, ["prices", "snapshot"]);
  assert.equal(ent.pending.length, 1);
  assert.equal(ent.pending[0].newer, true);
  assert.deepEqual(ent.pending[0].snapshot, {});
  // a file without such entries says nothing
  const plain = entriesFromDb({ v: 1, snapshots: {}, prices: {} }, { log: (r) => lines.push(r) });
  assert.equal(plain.newer, undefined);
  assert.deepEqual(mergeEntries([plain, ent]).newer, ["prices", "snapshot"]);
  assert.equal(mergeEntries([plain, plain]).newer, undefined);
});

test("a pending question whose snapshot is from a newer addon gets a card that says to update the helper, at no cost", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    queueAnswer(k.e);
    k.queue.onEntries(entriesFromDb({ v: 1, pending: pending(newerSnapshot()) }, { log: () => {} }));
    await k.queue.whenIdle();
    const view = k.queue.list()[0];
    assert.equal(view.state, "failed");
    assert.equal(view.error, NEWER_ADDON);
    assert.equal(k.e.fake.seen.length, 0, "the model is never called");
    assert.equal(k.e.ledger.rows().length, 0);
    const parsed = parseInbox(fs.readFileSync(k.inboxFile, "utf8"))!;
    assert.equal(parsed.id, "q1795392000-7");
    const d = decode(parsed.answer, "cards").payload as any;
    assert.equal(d.cards[0].kind, "error");
    assert.deepEqual(d.cards[0].sections, [{ lines: [NEWER_ADDON] }]);
    assert.ok(!JSON.stringify(d).includes("unknown field"));
  } finally {
    await k.close();
  }
});

test("a pending question beside a price book from a newer addon is answered, with a warning on every card", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    queueAnswer(k.e);
    const good = readText("codec", "valid-snap.ao1").trim();
    k.queue.onEntries(entriesFromDb({ v: 1, prices: { "Synthetic-Alliance": newerPrices() }, pending: pending(good) }, { log: () => {} }));
    await k.queue.whenIdle();
    const view = k.queue.list()[0];
    assert.equal(view.state, "answered");
    assert.equal(k.e.fake.chatCalls().length, 1);
    const d = decode(parseInbox(fs.readFileSync(k.inboxFile, "utf8"))!.answer, "cards").payload as any;
    assert.ok(d.cards.length >= 1);
    for (const card of d.cards) assert.ok(card.warnings.includes(NEWER_PRICES), "the card says why it has no prices");
    // without such a book there is no such warning
    const k2 = await makeKit({ savedvars: null });
    try {
      queueAnswer(k2.e);
      k2.queue.onEntries(entriesFromDb({ v: 1, pending: pending(good) }, { log: () => {} }));
      await k2.queue.whenIdle();
      const d2 = decode(parseInbox(fs.readFileSync(k2.inboxFile, "utf8"))!.answer, "cards").payload as any;
      for (const card of d2.cards) assert.ok(!card.warnings.includes(NEWER_PRICES));
    } finally {
      await k2.close();
    }
  } finally {
    await k.close();
  }
});

// ---- which character the newer addon wrote for ------------------------------------------------------------------

const goodSnapText = readText("codec", "valid-snap.ao1").trim(); // Testchar, realm Synthetic, Alliance
const goodPricesText = readText("codec", "valid-prices-tsm.ao1").trim();
/** A price book for another realm and faction, as a newer addon would write it. */
function newerPricesOf(realm: string, faction: string): string {
  const p = prices();
  p.realm = realm;
  p.faction = faction;
  p.extra = 1;
  return envelope("prices", p);
}

test("SavedVariables: the keys a newer addon wrote are remembered, and a readable entry of another account clears one", () => {
  const quiet = { log: () => {} };
  const ent = entriesFromDb({ v: 1, snapshots: { "Synthetic-Testchar": newerSnapshot(), "Synthetic-Other": goodSnapText }, prices: { "Synthetic-Alliance": goodPricesText, "Elsewhere-Horde": newerPricesOf("Elsewhere", "Horde") } }, quiet);
  assert.deepEqual(ent.newerKeys, { snapshots: ["Synthetic-Testchar"], prices: ["Elsewhere-Horde"] });
  assert.equal(entriesFromDb({ v: 1, snapshots: { "Synthetic-Other": goodSnapText } }, quiet).newerKeys, undefined);
  // the other account's file holds a readable entry for the same key: nothing is missing for it
  const other = entriesFromDb({ v: 1, snapshots: { "Synthetic-Testchar": goodSnapText }, prices: {} }, quiet);
  assert.deepEqual(mergeEntries([ent, other]).newerKeys, { snapshots: [], prices: ["Elsewhere-Horde"] });
  assert.deepEqual(mergeEntries([other, ent]).newerKeys, { snapshots: [], prices: ["Elsewhere-Horde"] });
  assert.equal(mergeEntries([other, other]).newerKeys, undefined);
});

test("pricesUnreadable: only the book this character's answer would have used", () => {
  const snap = decode(goodSnapText, "snap").payload as Record<string, unknown>;
  const book = { key: "k", at: 5, text: "", payload: {} };
  const of = (pricesKeys: string[], readable: string[] = []) => ({ prices: Object.fromEntries(readable.map((k) => [k, { ...book, key: k }])), newerKeys: { snapshots: [], prices: pricesKeys } });
  assert.equal(pricesUnreadable(of(["Synthetic-Alliance"]), snap), true);
  assert.equal(pricesUnreadable(of(["Elsewhere-Horde"]), snap), false, "another realm");
  assert.equal(pricesUnreadable(of(["Synthetic-Horde"]), snap), false, "the other faction's auction house");
  assert.equal(pricesUnreadable(of(["Elsewhere-Horde"], ["Synthetic-Alliance"]), snap), false);
  // the character's own book is unreadable and only the fallback is left: the answer runs on other prices
  assert.equal(pricesUnreadable(of(["Synthetic-Alliance"], ["Synthetic-Neutral"]), snap), true);
  // a fallback book that cannot be read matters only when there is no book of the character's own faction
  assert.equal(pricesUnreadable(of(["Synthetic-Neutral"], ["Synthetic-Alliance"]), snap), false);
  assert.equal(pricesUnreadable(of(["Synthetic-Neutral"]), snap), true);
  assert.equal(pricesUnreadable(of(["Synthetic-Alliance"]), null), false, "a question without a character uses no book");
  assert.equal(pricesUnreadable(null, snap), false);
  assert.equal(pricesUnreadable({ prices: {} }, snap), false);
});

test("another realm's price book from a newer addon puts no warning on this character's answers (N1)", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    queueAnswer(k.e);
    const ent = entriesFromDb(
      { v: 1, snapshots: { "Synthetic-Testchar": goodSnapText }, prices: { "Synthetic-Alliance": goodPricesText, "Elsewhere-Horde": newerPricesOf("Elsewhere", "Horde") }, pending: pending(goodSnapText) },
      { log: () => {} },
    );
    assert.deepEqual(ent.newer, ["prices"]);
    k.entries.value = ent;
    k.queue.onEntries(ent);
    await k.queue.whenIdle();
    const d = decode(parseInbox(fs.readFileSync(k.inboxFile, "utf8"))!.answer, "cards").payload as any;
    assert.ok(d.cards.length >= 1);
    for (const card of d.cards) assert.equal(card.warnings.includes(NEWER_PRICES), false);
    queueAnswer(k.e);
    const r = await k.call("POST", "/api/ask", { question: "what next", key: "Synthetic-Testchar" });
    assert.equal(r.status, 200);
    for (const card of r.json.cards) assert.equal(card.warnings.includes(NEWER_PRICES), false);
  } finally {
    await k.close();
  }
});

test("the page's question for a character whose price book a newer addon wrote carries the warning, another character's does not", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    k.entries.value = entriesFromDb({ v: 1, snapshots: { "Synthetic-Testchar": goodSnapText }, prices: { "Synthetic-Alliance": newerPrices() } }, { log: () => {} });
    queueAnswer(k.e);
    const r = await k.call("POST", "/api/ask", { question: "what next", key: "Synthetic-Testchar" });
    assert.equal(r.status, 200);
    assert.ok(r.json.cards.length >= 1);
    for (const card of r.json.cards) assert.equal(card.warnings.filter((w: string) => w === NEWER_PRICES).length, 1);
    queueAnswer(k.e);
    const general = await k.call("POST", "/api/ask", { question: "what next" });
    assert.equal(general.status, 200);
    for (const card of general.json.cards) assert.equal(card.warnings.includes(NEWER_PRICES), false);
  } finally {
    await k.close();
  }
});

test("a saved snapshot from a newer addon: the status and a question for that character say to update the helper (N2)", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    k.entries.value = entriesFromDb({ v: 1, snapshots: { "Synthetic-Testchar": newerSnapshot() }, prices: {} }, { log: () => {} });
    const st = await k.call("GET", "/api/status");
    assert.deepEqual(st.json.snapshots, []);
    assert.deepEqual(st.json.newerAddon, { keys: ["Synthetic-Testchar"], message: NEWER_SAVED });
    queueAnswer(k.e);
    const ask = await k.call("POST", "/api/ask", { question: "what next", key: "Synthetic-Testchar" });
    assert.equal(ask.status, 409);
    assert.deepEqual(ask.json.error, { code: "newer_addon", message: NEWER_SAVED, field: "key" });
    const tool = await k.call("POST", "/api/tool", { name: "what_next", args: {}, key: "Synthetic-Testchar" });
    assert.equal(tool.status, 409);
    assert.deepEqual(tool.json.error, { code: "newer_addon", message: NEWER_SAVED, field: "key" });
    assert.equal(k.e.fake.chatCalls().length, 0, "the model is not asked");
    // a character the helper never saw keeps the old answer
    const none = await k.call("POST", "/api/ask", { question: "what next", key: "Synthetic-Nobody" });
    assert.equal(none.status, 404);
    assert.equal(none.json.error.code, "no_snapshot");
    // a pasted snapshot of that character is readable data again
    assert.equal((await k.call("POST", "/api/paste", { text: readText("codec", "valid-snap.ao1").trim() })).status, 200);
    const st2 = await k.call("GET", "/api/status");
    assert.deepEqual(st2.json.snapshots.map((s: any) => s.key), ["Synthetic-Testchar"]);
    assert.equal(st2.json.newerAddon, undefined);
  } finally {
    await k.close();
  }
});

test("the status has no newerAddon without such a snapshot", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    k.entries.value = entriesFromDb({ v: 1, snapshots: { "Synthetic-Testchar": goodSnapText }, prices: { "Elsewhere-Horde": newerPricesOf("Elsewhere", "Horde") } }, { log: () => {} });
    assert.equal((await k.call("GET", "/api/status")).json.newerAddon, undefined);
  } finally {
    await k.close();
  }
});

test("the text for a saved snapshot of a newer addon says what to do and tells nobody to type a command", () => {
  assert.equal(NEWER_SAVED, "The addon in the game is newer than this helper, so the helper cannot read this character's saved data. Update the helper.");
});

test("the page shows that text: in the hint under the character list and when a question is refused", () => {
  const js = fs.readFileSync(new URL("../public/app.js", import.meta.url), "utf8");
  assert.ok(js.includes("status.newerAddon"), "the hint reads the status");
  assert.ok(/c === "newer_addon"/.test(js), "the refusal has its own title");
});

test("paste: an answer is refused as an answer, with or without fields this helper does not know (N4)", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    const text = readText("codec", "valid-cards.ao1").trim();
    const want = { code: "unsupported_kind", message: "Paste a snapshot, a question or a price book. An answer goes into the game, not here." };
    const plain = await k.call("POST", "/api/paste", { text });
    assert.equal(plain.status, 400);
    assert.deepEqual(plain.json.error, want);
    const cards = decode(text, "cards").payload as Record<string, unknown>;
    cards.extra = 1;
    const newer = await k.call("POST", "/api/paste", { text: envelope("cards", cards) });
    assert.equal(newer.status, 400);
    assert.deepEqual(newer.json.error, want);
    // a damaged answer is still an answer
    const damaged = await k.call("POST", "/api/paste", { text: text.slice(0, -4) + "AAAA" });
    assert.equal(damaged.status, 400);
    assert.deepEqual(damaged.json.error, want);
    // a question with such a field is from a newer addon, as before
    const askText = readText("codec", "valid-ask.ao1").trim();
    const ask = decode(askText, "ask").payload as Record<string, unknown>;
    ask.extra = 1;
    const r = await k.call("POST", "/api/paste", { text: envelope("ask", ask) });
    assert.deepEqual(r.json.error, { code: "newer_addon", message: NEWER_ADDON });
  } finally {
    await k.close();
  }
});
