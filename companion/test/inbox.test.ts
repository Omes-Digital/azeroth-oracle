import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";
import { decode, encode } from "../src/codec.ts";
import type { AnswerResult, Question } from "../src/agent.ts";
import { inboxText, PendingQueue, pickPrices, stubText, writeInbox } from "../src/inbox.ts";
import type { Entries } from "../src/savedvars.ts";
import { readEntries } from "../src/savedvars.ts";
import { validate } from "../src/schema.ts";
import { chatFixture, reply, TEST_KEY } from "./harness.ts";
import { makeKit, parseInbox, queueAnswer } from "./serverkit.ts";
import { fixture, readJson, readText, repoRoot, tmpDir, rmrf, walk } from "./support.ts";

const ID = "q1795392000-7";
const STUB_FROM_CONTRACT = "local _, ns = ...\nns.inboxData = { v = 1 }\n";

test("inboxText(answer-input.json) equals inbox/answer.lua byte for byte", () => {
  const input = readJson("inbox", "answer-input.json");
  assert.equal(inboxText(input), readText("inbox", "answer.lua"));
  assert.deepEqual(Object.keys(input).sort(), ["answeredAt", "answer", "id"].sort());
});

test("stubText() is the two lines of the contract and equals AzerothOracle/Inbox.lua when the game branch has it", () => {
  assert.equal(stubText(), STUB_FROM_CONTRACT);
  const shipped = path.join(repoRoot, "AzerothOracle", "Inbox.lua");
  // the shipped stub arrives with the game branch; until it merges there is nothing to compare
  if (fs.existsSync(shipped)) assert.equal(fs.readFileSync(shipped, "utf8"), stubText());
});

test("inboxText validates every variable part and rejects anything that could leave the Lua string", () => {
  const ok = readJson("inbox", "answer-input.json");
  const bad = (patch: Record<string, unknown>): void => assert.throws(() => inboxText({ ...ok, ...patch }), undefined, JSON.stringify(patch).slice(0, 60));
  for (const id of ["", "short", "a".repeat(41), 'q1795392000-7"', "q1795392000-7\n", "q1795392000 7", "q1795392000-7]]", "q1795392000-é7", 7, null]) bad({ id });
  for (const answeredAt of [1.5, -1, NaN, Infinity, "1795392042", null, 1e300]) bad({ answeredAt });
  const a = ok.answer as string;
  for (const answer of [
    a + "\n",
    a + '"',
    `${a}" .. os.execute("x") .. "`,
    a.replace("AO1.cards", "AO1.snap"),
    a.replace(/\.[0-9a-f]{8}\./, ".ABCDEF01."),
    a.slice(0, 20) + "]]" + a.slice(20),
    a + "\\",
    "",
    5,
    null,
  ]) {
    bad({ answer });
  }
  assert.throws(() => inboxText(null as never));
});

test("writeInbox: atomic replace, no temp file left, refuses a folder that is not the addon folder", async () => {
  const dir = tmpDir();
  try {
    const addon = path.join(dir, "AzerothOracle");
    fs.mkdirSync(addon);
    fs.writeFileSync(path.join(addon, "Inbox.lua"), stubText());
    const input = readJson("inbox", "answer-input.json");
    await writeInbox(addon, input);
    assert.equal(fs.readFileSync(path.join(addon, "Inbox.lua"), "utf8"), readText("inbox", "answer.lua"));
    assert.deepEqual(walk(addon), ["Inbox.lua"]);
    await assert.rejects(() => writeInbox(addon, { ...input, id: "bad id" }));
    assert.equal(fs.readFileSync(path.join(addon, "Inbox.lua"), "utf8"), readText("inbox", "answer.lua"), "a rejected entry leaves the file alone");
    const other = path.join(dir, "Elsewhere");
    fs.mkdirSync(other);
    await assert.rejects(() => writeInbox(other, input), /addon folder/);
    assert.deepEqual(walk(other), []);
    await assert.rejects(() => writeInbox(path.join(dir, "Missing", "AzerothOracle"), input));
  } finally {
    rmrf(dir);
  }
});

test("pending.lua + shipped stub + mocked model: Inbox.lua holds id q1795392000-7 and an answer whose questionId is that id", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    queueAnswer(k.e);
    assert.equal(fs.readFileSync(k.inboxFile, "utf8"), stubText());
    k.feed("pending.lua");
    await k.queue.whenIdle();
    const parsed = parseInbox(fs.readFileSync(k.inboxFile, "utf8"));
    assert.ok(parsed, "the file is exactly the three-line template");
    assert.equal(parsed.id, ID);
    assert.equal(parsed.answeredAt, Math.floor(k.e.now.ms / 1000));
    const d = decode(parsed.answer, "cards");
    assert.deepEqual(validate("answer", d.payload), []);
    assert.equal((d.payload as any).questionId, ID);
    assert.equal(k.e.fake.chatCalls().length, 1);
    // the model saw the question and the pending record's own snapshot, with the key only in the header
    const body = JSON.parse(k.e.fake.chatCalls()[0].body!);
    assert.ok(JSON.stringify(body.messages).includes("Where should I level Blacksmithing from 95?"));
    assert.ok(JSON.stringify(body.messages).includes("professions: Blacksmithing 95/150"), "the summary of the pending record's own snapshot");
    assert.ok(!JSON.stringify(body.messages).includes("Testchar"), "the character name is not sent");
    assert.equal(k.e.fake.chatCalls()[0].headers.Authorization, `Bearer ${TEST_KEY}`);
    const view = k.queue.list().find((v) => v.id === ID)!;
    assert.equal(view.state, "answered");
    assert.ok(view.answer && view.answer.cards.length === 1 && typeof view.answer.costEur === "number");
    assert.ok(view.answer.html?.includes("<article"));
    assert.deepEqual(k.e.ledger.rows().map((r) => r.questionId), [ID]);
    const state = JSON.parse(fs.readFileSync(path.join(k.e.dataDir, "inbox-state.json"), "utf8"));
    assert.equal(state.v, 1);
    assert.equal(state.items[ID].state, "answered");
    assert.equal(typeof state.items[ID].answerId, "string");
    // nothing else in the game folder changed
    assert.deepEqual(walk(k.wow), ["Interface/AddOns/AzerothOracle/AzerothOracle.toc", "Interface/AddOns/AzerothOracle/Inbox.lua", "WTF/Account/WOWACC77/SavedVariables/AzerothOracle.lua"]);
  } finally {
    await k.close();
  }
});

test("a second change event with the same id calls the model no more, also after a restart (state file)", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    queueAnswer(k.e);
    k.feed("pending.lua");
    await k.queue.whenIdle();
    assert.equal(k.e.fake.chatCalls().length, 1);
    const first = fs.readFileSync(k.inboxFile, "utf8");
    k.feed("pending.lua");
    k.queue.onEntries(k.entries.value!);
    await k.queue.whenIdle();
    assert.equal(k.e.fake.chatCalls().length, 1);
    // a new process: a new queue over the same data folder
    const again = new PendingQueue({ agent: k.e.deps, cfg: k.e.cfg, now: () => k.e.now.ms, log: () => {} });
    again.onEntries(k.entries.value!);
    await again.whenIdle();
    assert.equal(k.e.fake.chatCalls().length, 1, "no double charge after a restart");
    assert.equal(again.list()[0].state, "answered");
    assert.equal(fs.readFileSync(k.inboxFile, "utf8"), first);
    // the pending record leaving the file marks the item shown, and nothing is deleted
    const gone = { ...k.entries.value!, pending: [] };
    k.queue.onEntries(gone);
    assert.equal(k.queue.list()[0].shown, true);
    assert.equal(fs.readFileSync(k.inboxFile, "utf8"), first);
  } finally {
    await k.close();
  }
});

test("two change events while the first answer is still running make one model call", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    let release: () => void = () => {};
    const gate = new Promise<void>((r) => (release = r));
    k.e.fake.chat.push(async () => {
      await gate;
      return chatFixture("chat-no-tool-call.json");
    });
    k.feed("pending.lua");
    k.queue.onEntries(k.entries.value!);
    await new Promise((r) => setTimeout(r, 20));
    k.queue.onEntries(k.entries.value!);
    assert.equal(k.queue.list()[0].state, "answering");
    release();
    await k.queue.whenIdle();
    assert.equal(k.e.fake.chatCalls().length, 1);
  } finally {
    await k.close();
  }
});

test("the stale fixture is listed, never answered by itself, and writes nothing; Answer now answers it once", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    queueAnswer(k.e);
    k.feed("pending-stale.lua");
    await k.queue.whenIdle();
    const [v] = k.queue.list();
    assert.equal(v.id, "q1795300000-3");
    assert.equal(v.state, "stale");
    assert.equal(k.e.fake.chatCalls().length, 0);
    assert.equal(fs.readFileSync(k.inboxFile, "utf8"), stubText());
    assert.equal(fs.existsSync(path.join(k.e.dataDir, "inbox-state.json")), false);
    await k.queue.answerNow(v.id);
    assert.equal(k.queue.list()[0].state, "answered");
    assert.equal(k.e.fake.chatCalls().length, 1);
    assert.equal(parseInbox(fs.readFileSync(k.inboxFile, "utf8"))!.id, "q1795300000-3");
    await k.queue.answerNow(v.id); // already answered: no second charge
    assert.equal(k.e.fake.chatCalls().length, 1);
    await assert.rejects(() => k.queue.answerNow("q1111111111-1"));
  } finally {
    await k.close();
  }
});

test("the bad fixture (id breaking the pattern) is skipped: nothing listed, no call, nothing written", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    queueAnswer(k.e);
    const skipped: string[] = [];
    fs.copyFileSync(fixture("savedvars", "pending-bad.lua"), k.svFile);
    const ent = readEntries(k.svFile, { log: (r) => skipped.push(r) });
    assert.deepEqual(skipped, ["skipped a pending question: bad id"]);
    k.queue.onEntries(ent);
    await k.queue.whenIdle();
    assert.deepEqual(k.queue.list(), []);
    assert.equal(k.e.fake.chatCalls().length, 0);
    assert.equal(fs.readFileSync(k.inboxFile, "utf8"), stubText());
  } finally {
    await k.close();
  }
});

test("no key: an error card for that id is written at no cost, the state is failed, the model is never called", async () => {
  const k = await makeKit({ savedvars: null, withKey: false });
  try {
    k.feed("pending.lua");
    await k.queue.whenIdle();
    const view = k.queue.list()[0];
    assert.equal(view.state, "failed");
    assert.match(view.error ?? "", /No OpenRouter key/);
    assert.equal(k.e.fake.seen.length, 0);
    const parsed = parseInbox(fs.readFileSync(k.inboxFile, "utf8"))!;
    assert.equal(parsed.id, ID);
    const d = decode(parsed.answer, "cards");
    assert.deepEqual(validate("answer", d.payload), []);
    assert.equal((d.payload as any).questionId, ID);
    assert.equal((d.payload as any).cards[0].kind, "error");
    assert.equal(k.e.ledger.rows().length, 0);
    // a later explicit Answer now with a key works and replaces the error answer
    const { setKey } = await import("../src/settings.ts");
    setKey(k.e.cfg.configDir, TEST_KEY);
    queueAnswer(k.e);
    await k.queue.answerNow(ID);
    assert.equal(k.queue.list()[0].state, "answered");
    // the model's card, made an answer card by the helper (5.1)
    assert.equal((decode(parseInbox(fs.readFileSync(k.inboxFile, "utf8"))!.answer, "cards").payload as any).cards[0].kind, "answer");
  } finally {
    await k.close();
  }
});

test("cap reached: an error card says why, no fetch is made", async () => {
  const k = await makeKit({ savedvars: null, capEur: 0 });
  try {
    k.feed("pending.lua");
    await k.queue.whenIdle();
    assert.equal(k.queue.list()[0].state, "failed");
    assert.match(k.queue.list()[0].error ?? "", /monthly cap/);
    assert.equal(k.e.fake.chatCalls().length, 0);
    const d = decode(parseInbox(fs.readFileSync(k.inboxFile, "utf8"))!.answer, "cards");
    assert.match((d.payload as any).cards[0].sections[0].lines[0], /monthly cap/);
  } finally {
    await k.close();
  }
});

test("a question that fails after a billed provider response shows that cost, not zero", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    // HTTP 200 with body.error: billed, so it leaves a ledger row (12.4), and the question fails
    k.e.fake.chat.push(reply({ error: { message: "upstream broke" }, usage: { cost: 0.01 } }, 200));
    k.feed("pending.lua");
    await k.queue.whenIdle();
    const view = k.queue.list()[0];
    assert.equal(view.state, "failed");
    const rows = k.e.ledger.rows();
    assert.equal(rows.length, 1);
    assert.ok(rows[0].costEur > 0);
    assert.equal(view.answer?.costEur, rows[0].costEur);
  } finally {
    await k.close();
  }
});

test("a provider error that echoes the key puts no key in the page view or in Inbox.lua", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    k.e.fake.chat.push(reply({ error: { message: `rejected ${TEST_KEY}` } }, 401));
    k.feed("pending.lua");
    await k.queue.whenIdle();
    const view = k.queue.list()[0];
    assert.equal(view.state, "failed");
    assert.ok(!JSON.stringify(view).includes(TEST_KEY));
    assert.ok(!fs.readFileSync(k.inboxFile, "utf8").includes(TEST_KEY));
  } finally {
    await k.close();
  }
});

test("without the addon folder nothing is written; the answer stays on the page with a note", async () => {
  const k = await makeKit({ savedvars: null, noAddon: true });
  try {
    queueAnswer(k.e);
    k.feed("pending.lua");
    await k.queue.whenIdle();
    const view = k.queue.list()[0];
    assert.equal(view.state, "answered");
    assert.match(view.error ?? "", /addon folder was not found/);
    assert.deepEqual(walk(k.wow), ["WTF/Account/WOWACC77/SavedVariables/AzerothOracle.lua"]);
  } finally {
    await k.close();
  }
});

/** A queue over the kit's game folder whose model is a stub: each question id waits for its own gate, or fails. */
function stubQueue(k: Awaited<ReturnType<typeof makeKit>>, behaviour: Record<string, Promise<void> | "fail">): { queue: PendingQueue; asked: string[] } {
  const asked: string[] = [];
  const answer = async (q: Question): Promise<AnswerResult> => {
    const id = q.questionId!;
    asked.push(id);
    const b = behaviour[id];
    if (b === "fail") throw new Error("model failed");
    await b;
    const payload = {
      v: 1,
      answerId: `a-${id}`,
      createdAt: 1795392100,
      build: "1.60.1.70959",
      questionId: id,
      cards: [{ v: 1, kind: "answer", title: `Answer to ${id}`, at: 1795392100, sections: [{ lines: ["ok"] }], actions: [], sources: [{ name: "x" }], warnings: [] }],
    };
    return { payload, text: encode("cards", payload), costEur: 0, costUsd: 0, rounds: 1, estimated: false, costSources: ["usage"], toolsCalled: [], model: "m" };
  };
  const queue = new PendingQueue({ agent: k.e.deps, cfg: k.e.cfg, answer, now: () => k.e.now.ms, log: () => {} });
  return { queue, asked };
}

function pendingEntries(base: Entries, ...ids: Array<[string, number]>): Entries {
  const rec = base.pending[0];
  return { ...base, pending: ids.map(([id, askedAt]) => ({ ...rec, id, askedAt })) };
}

test("an older answer that finishes after a newer question does not overwrite the newer answer in Inbox.lua", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    const base = k.feed("pending.lua");
    await k.queue.whenIdle();
    let releaseA: () => void = () => {};
    const gateA = new Promise<void>((r) => (releaseA = r));
    const { queue, asked } = stubQueue(k, { "q1795392000-1": gateA, "q1795392050-2": Promise.resolve() });
    queue.onEntries(pendingEntries(base, ["q1795392000-1", 1795392000]));
    await new Promise((r) => setTimeout(r, 10));
    queue.onEntries(pendingEntries(base, ["q1795392050-2", 1795392050])); // the game replaced A with B
    await new Promise((r) => setTimeout(r, 10));
    assert.equal(parseInbox(fs.readFileSync(k.inboxFile, "utf8"))!.id, "q1795392050-2", "B is written first");
    releaseA();
    await queue.whenIdle();
    assert.deepEqual(asked, ["q1795392000-1", "q1795392050-2"]);
    assert.equal(parseInbox(fs.readFileSync(k.inboxFile, "utf8"))!.id, "q1795392050-2", "the game's pending id still owns Inbox.lua");
    const a = queue.list().find((v) => v.id === "q1795392000-1")!;
    assert.equal(a.state, "answered");
    assert.match(a.error ?? "", /newer question/);
  } finally {
    await k.close();
  }
});

test("two account files: the older question's answer never replaces the newer question's answer in Inbox.lua", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    const base = k.feed("pending.lua");
    await k.queue.whenIdle();
    let releaseA: () => void = () => {};
    const gateA = new Promise<void>((r) => (releaseA = r));
    const { queue } = stubQueue(k, { "q1795392000-1": gateA, "q1795392050-2": Promise.resolve() });
    const A: [string, number] = ["q1795392000-1", 1795392000];
    const B: [string, number] = ["q1795392050-2", 1795392050];
    queue.onEntries(pendingEntries(base, A));
    await new Promise((r) => setTimeout(r, 10));
    queue.onEntries(pendingEntries(base, A, B)); // another account's file asks B; A stays pending in its own file
    await new Promise((r) => setTimeout(r, 10));
    assert.equal(parseInbox(fs.readFileSync(k.inboxFile, "utf8"))!.id, B[0], "B is written first");
    releaseA();
    await queue.whenIdle();
    assert.equal(parseInbox(fs.readFileSync(k.inboxFile, "utf8"))!.id, B[0], "the newest pending question owns Inbox.lua");
    const a = queue.list().find((v) => v.id === A[0])!;
    assert.equal(a.state, "answered");
    assert.match(a.error ?? "", /newer question/);
  } finally {
    await k.close();
  }
});

test("two account files: Answer now on the older, still pending question leaves the newer answer in Inbox.lua", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    const base = k.feed("pending.lua");
    await k.queue.whenIdle();
    const behaviour: Record<string, Promise<void> | "fail"> = { "q1795392000-1": "fail", "q1795392050-2": Promise.resolve() };
    const { queue } = stubQueue(k, behaviour);
    const A: [string, number] = ["q1795392000-1", 1795392000];
    const B: [string, number] = ["q1795392050-2", 1795392050];
    queue.onEntries(pendingEntries(base, A, B));
    await queue.whenIdle();
    const newer = fs.readFileSync(k.inboxFile, "utf8");
    assert.equal(parseInbox(newer)!.id, B[0]);
    behaviour[A[0]] = Promise.resolve();
    await queue.answerNow(A[0]);
    assert.equal(queue.list().find((v) => v.id === A[0])!.state, "answered", "the answer is on the page");
    assert.equal(fs.readFileSync(k.inboxFile, "utf8"), newer, "Inbox.lua still holds the newer answer");
  } finally {
    await k.close();
  }
});

test("Answer now on an older question is written when the newer pending question was never answered", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    const base = k.feed("pending.lua");
    await k.queue.whenIdle();
    const nowSec = Math.floor(k.e.now.ms / 1000);
    // both asked more than the stale limit ago (another account's file holds the newer one): neither is answered
    const A: [string, number] = [`q${nowSec - 200000}-1`, nowSec - 200000];
    const B: [string, number] = [`q${nowSec - 100000}-4`, nowSec - 100000];
    const { queue, asked } = stubQueue(k, { [A[0]]: Promise.resolve(), [B[0]]: Promise.resolve() });
    queue.onEntries(pendingEntries(base, A, B));
    await queue.whenIdle();
    assert.deepEqual(queue.list().map((v) => v.state).sort(), ["stale", "stale"]);
    assert.deepEqual(asked, []);
    await queue.answerNow(A[0]);
    const a = queue.list().find((v) => v.id === A[0])!;
    assert.equal(a.state, "answered");
    assert.equal(a.error, undefined, "no 'newer question' note: B holds no answer to protect");
    assert.equal(parseInbox(fs.readFileSync(k.inboxFile, "utf8"))!.id, A[0]);
    // answering the newer one afterwards still takes the file: the newest answered question wins
    await queue.answerNow(B[0]);
    assert.equal(parseInbox(fs.readFileSync(k.inboxFile, "utf8"))!.id, B[0]);
  } finally {
    await k.close();
  }
});

test("pending questions asked in the same second: the higher sequence number is the newer one", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    const base = k.feed("pending.lua");
    await k.queue.whenIdle();
    let releaseA: () => void = () => {};
    const gateA = new Promise<void>((r) => (releaseA = r));
    const { queue } = stubQueue(k, { "q1795392000-9": gateA, "q1795392000-10": Promise.resolve() });
    queue.onEntries(pendingEntries(base, ["q1795392000-9", 1795392000], ["q1795392000-10", 1795392000]));
    await new Promise((r) => setTimeout(r, 10));
    releaseA();
    await queue.whenIdle();
    assert.equal(parseInbox(fs.readFileSync(k.inboxFile, "utf8"))!.id, "q1795392000-10");
  } finally {
    await k.close();
  }
});

test("Answer now on a failed question that is no longer pending leaves a newer Inbox.lua unchanged", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    const base = k.feed("pending.lua");
    await k.queue.whenIdle();
    const behaviour: Record<string, Promise<void> | "fail"> = { "q1795392000-1": "fail", "q1795392050-2": Promise.resolve() };
    const { queue } = stubQueue(k, behaviour);
    queue.onEntries(pendingEntries(base, ["q1795392000-1", 1795392000]));
    await queue.whenIdle();
    assert.equal(queue.list()[0].state, "failed");
    queue.onEntries(pendingEntries(base, ["q1795392050-2", 1795392050]));
    await queue.whenIdle();
    const newer = fs.readFileSync(k.inboxFile, "utf8");
    assert.equal(parseInbox(newer)!.id, "q1795392050-2");
    behaviour["q1795392000-1"] = Promise.resolve();
    await queue.answerNow("q1795392000-1");
    assert.equal(queue.list().find((v) => v.id === "q1795392000-1")!.state, "answered", "the answer is on the page");
    assert.equal(fs.readFileSync(k.inboxFile, "utf8"), newer, "Inbox.lua still holds the newer answer");
  } finally {
    await k.close();
  }
});

test("pickPrices: the snapshot's own realm and faction; raw and pasted keys match; never the other faction's book", () => {
  const book = (key: string, at: number) => ({ key, at, text: "", payload: { v: 1, at, items: [] } });
  const books = (...b: ReturnType<typeof book>[]) => ({ prices: Object.fromEntries(b.map((x) => [x.key, x])) });
  const snap = (realm: string, faction?: string) => ({ character: { realm, ...(faction ? { faction } : {}) } });
  // (a) only the other faction scanned on this realm: no book rather than the wrong market
  assert.equal(pickPrices(books(book("Synthetic-Alliance", 10)), snap("Synthetic", "Horde")), null);
  assert.equal(pickPrices(books(book("Synthetic-Alliance", 10), book("Synthetic-Horde", 5)), snap("Synthetic", "Horde"))!.key, "Synthetic-Horde");
  // (b) a realm with an apostrophe: the file key is the raw name, the snapshot realm too
  assert.equal(pickPrices(books(book("Kel'Thuzad-Horde", 10)), snap("Kel'Thuzad", "Horde"))!.key, "Kel'Thuzad-Horde");
  // a pasted book is keyed with the stripped realm; it matches as well
  assert.equal(pickPrices(books(book("KelThuzad-Horde", 10)), snap("Kel'Thuzad", "Horde"))!.key, "KelThuzad-Horde");
  // the newest of the matching books wins
  assert.equal(pickPrices(books(book("Kel'Thuzad-Horde", 10), book("KelThuzad-Horde", 20)), snap("Kel'Thuzad", "Horde"))!.key, "KelThuzad-Horde");
  // a realm that only shares a prefix does not match
  assert.equal(pickPrices(books(book("Kel'Thuzad-Horde", 10)), snap("Kel", "Horde")), null);
  // a pasted book without a faction ("Any") serves either faction when no exact book exists
  assert.equal(pickPrices(books(book("Synthetic-Any", 10)), snap("Synthetic", "Horde"))!.key, "Synthetic-Any");
  assert.equal(pickPrices(books(book("Synthetic-Any", 30), book("Synthetic-Horde", 10)), snap("Synthetic", "Horde"))!.key, "Synthetic-Horde", "the exact faction first");
  // a snapshot without a faction takes the newest book of its realm
  assert.equal(pickPrices(books(book("Synthetic-Alliance", 10), book("Synthetic-Horde", 20)), snap("Synthetic"))!.key, "Synthetic-Horde");
  // a realm name with no ASCII letters is matched on the raw name only
  assert.equal(pickPrices(books(book("Гордунни-Horde", 10)), snap("Пиратская бухта", "Horde")), null);
  assert.equal(pickPrices(books(book("Гордунни-Horde", 10)), snap("Гордунни", "Horde"))!.key, "Гордунни-Horde");
});

test("a pending question's thread goes to the model with it (9.8)", async () => {
  const k = await makeKit({ savedvars: null });
  try {
    const base = k.feed("pending.lua");
    await k.queue.whenIdle();
    const seen: Question[] = [];
    const answer = async (q: Question): Promise<AnswerResult> => {
      seen.push(q);
      throw new Error("model failed");
    };
    const queue = new PendingQueue({ agent: k.e.deps, cfg: k.e.cfg, answer, now: () => k.e.now.ms, log: () => {} });
    const thread = [{ question: "How do I level mining?", answer: "Mine copper first." }];
    const e = pendingEntries(base, ["q1795392050-2", 1795392050]);
    e.pending[0] = { ...e.pending[0], thread };
    queue.onEntries(e);
    await queue.whenIdle();
    assert.equal(seen.length, 1);
    assert.deepEqual(seen[0].thread, thread);
  } finally {
    await k.close();
  }
});
