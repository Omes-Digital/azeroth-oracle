// The snapshot part `guide` (contract 5.2, 12.5, 12.6) holds the player's RestedXP steps. The step list never leaves
// the computer: it reaches the local Lua host and stops there. What a model receives is the guide check's result
// card, which carries the guide's title and names the quests and items the check found something about, at most 15
// rows a section and 60 in all, from the request that follows a call of `guide_check` on. A model that has the card
// can repeat what is on it, in a later tool call or its answer: the last test shows that, and that nothing else of
// the guide goes with it.
//
// Every id of the guide built here has ten digits and starts with 21, so none can be part of another number of a
// request (times start with 17, the data's own ids have six digits at most) and no id is left out of a search for
// being short.

import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { answer, snapshotSummary } from "../src/agent.ts";
import { decode, encode } from "../src/codec.ts";
import { validate } from "../src/schema.ts";
import { chatFixture, makeEnv, TOOL_LIST } from "./harness.ts";
import type { Env } from "./harness.ts";
import { fixture, readJson, rmrf } from "./support.ts";

const GUIDE_TOOL = {
  name: "guide_check",
  description: "Check the active RestedXP guide.",
  host: "lua",
  parameters: { type: "object", properties: {}, required: [], additionalProperties: false },
};

const NAME = "Zqx Fixture Route 21-27";
const quest = (n: number): number => 2100000000 + n;
const item = (n: number): number => 2120000000 + n;
const flight = (n: number): number => 2140000000 + n;

/**
 * A snapshot whose guide names 240 quests, 130 items and 70 flight points that the fixture data does not know.
 * Steps 1 to 20 hold a hand-in the character cannot make and an item the bags lack: the check lists the first 15 of
 * each and counts the rest. Everything after that is something the check has nothing to say about.
 */
function snapshot(): any {
  const s = readJson("codec", "valid-snap-guide.json");
  const steps: any[] = [];
  const step = (els: any[], extra: object = {}): void => {
    steps.push({ i: steps.length + 1, shown: true, skipped: false, done: false, els, ...extra });
  };
  for (let n = 1; n <= 20; n++) {
    step([
      n % 2 === 1 ? { t: "turnin", quest: quest(n) } : { t: "complete", quest: quest(n), obj: 1 },
      n % 2 === 1 ? { t: "bankwithdraw", item: item(n) } : { t: "collect", item: item(n), qty: 3, bank: true },
    ]);
  }
  for (let n = 1; n <= 40; n++) {
    // picked up by the guide before it is handed in; banked by the guide before it is taken out
    step([
      { t: "accept", quest: quest(100 + n) },
      { t: "bankdeposit", item: item(200 + n) },
      { t: "collect", item: item(100 + n), qty: 5, quest: quest(100 + n) },
      { t: "fp", fp: flight(n) },
      { t: "isQuestTurnedIn", quest: quest(300 + n), account: true },
      { t: "isOnQuest", quest: quest(400 + n) },
      { t: "daily", quest: quest(500 + n) },
    ]);
    step([{ t: "turnin", quest: quest(100 + n) }, { t: "bankwithdraw", item: item(200 + n) }, { t: "dailyturnin", quest: quest(500 + n) }, { t: "xp", level: 25 }, { t: "fly" }], {
      level: 24,
    });
  }
  for (let n = 1; n <= 30; n++) {
    // steps the guide has closed: done, skipped or not shown
    const closed = [{ done: true }, { skipped: true }, { shown: false }][n % 3];
    step([{ t: "turnin", quest: quest(600 + n) }, { t: "bankwithdraw", item: item(300 + n) }], closed);
  }
  const accountDone: number[] = [];
  for (let n = 1; n <= 40; n += 2) accountDone.push(quest(300 + n));
  for (let n = 1; n <= 30; n++) accountDone.push(quest(700 + n));
  const flights: number[] = [];
  for (let n = 41; n <= 70; n++) flights.push(flight(n));
  s.guide = { at: s.savedAt - 60, name: NAME, current: 1, total: steps.length, steps, flights, accountDone, partial: true };
  return s;
}

/** Every id of the guide part, as text. */
function guideIds(): string[] {
  const g = snapshot().guide;
  const out = new Set<string>();
  for (const st of g.steps) for (const el of st.els) for (const k of ["quest", "item", "fp"]) if (typeof el[k] === "number") out.add(String(el[k]));
  for (const id of [...g.accountDone, ...g.flights]) out.add(String(id));
  return [...out].sort();
}

/** The ids the check puts on its card: the first 15 hand-ins and the first 15 items, in the guide's order. */
function listedIds(): string[] {
  const out: string[] = [];
  for (let n = 1; n <= 15; n++) out.push(String(quest(n)), String(item(n)));
  return out.sort();
}

/** Field names and tags that only the guide part holds. */
const STRUCTURE = ["accountDone", "flights", "skipped", "shown", "truncated", "isQuestTurnedIn", "isOnQuest", "bankwithdraw", "bankdeposit", "dailyturnin"];

const callsGuideCheck = (): any =>
  chatFixture("chat-tool-call.json", (j) => {
    j.choices[0].message.tool_calls[0].function.name = "guide_check";
    j.choices[0].message.tool_calls[0].function.arguments = "{}";
  });

function assertHolds(label: string, text: string, none: string[]): void {
  for (const n of none) assert.ok(!text.includes(n), `${label} holds "${n}" of the guide part`);
}

/** Nothing of the guide at all: no id, no field name, no tag, not its title. */
function assertClean(label: string, text: string): void {
  assertHolds(label, text, [...guideIds(), ...STRUCTURE, NAME]);
}

/** A request body, with what its tool messages hold taken out and handed back apart. */
function splitToolResults(body: string): { outside: string; results: string[] } {
  const j = JSON.parse(body);
  const results: string[] = [];
  for (const m of j.messages ?? []) {
    if (m.role === "tool") {
      results.push(String(m.content));
      m.content = "";
    }
  }
  return { outside: JSON.stringify(j), results };
}

const sent = (e: Env): string => e.fake.seen.map((s) => `${s.url}\n${JSON.stringify(s.headers)}\n${s.body ?? ""}`).join("\n");

/** The outbound log as text. `id` is a random request id and `sha256` a digest: neither is content. */
const logText = (e: Env, body: (b: string) => string = (b) => b): string =>
  JSON.stringify(e.logs.map((r) => ({ ...r, id: "", sha256: "", body: body(r.body) })));

test("the fixture guide is a valid snapshot part, and every id in it can be told from any other number", () => {
  const s = snapshot();
  assert.deepEqual(validate("snapshot", s), []);
  const ids = guideIds();
  assert.equal(ids.length, 20 + 20 + 40 * 7 + 30 * 2 + 30 + 30);
  for (const id of ids) assert.match(id, /^21\d{8}$/);
  const rest = JSON.stringify({ ...s, guide: null }) + readJson("codec", "valid-snap-guide.json").guide.name;
  assert.ok(!/21\d{8}/.test(rest), "no other number of the snapshot looks like an id of the guide");
  assert.equal(listedIds().length, 30);
  assert.deepEqual(decode(encode("snap", s), "snap").payload, s);
});

test("the snapshot summary names nothing of the guide", () => {
  const text = snapshotSummary(snapshot(), 1795392600);
  assertClean("the summary", text);
  assert.ok(!/guide/i.test(text));
  assert.match(text, /level 24 Human WARRIOR/);
});

test("a question with a guide in the snapshot: no request and no log line holds the guide; the local tool gets all of it", async () => {
  for (const form of ["object", "AO1 text"]) {
    const e = makeEnv({});
    try {
      e.lua.listTools = async () => [...TOOL_LIST, GUIDE_TOOL];
      e.fake.chat.push(callsGuideCheck(), chatFixture("chat-no-tool-call.json"));
      const given = form === "object" ? snapshot() : encode("snap", snapshot());
      const r = await answer({ question: "Where do I stand in my guide?", snapshot: given }, e.deps);

      assert.deepEqual(r.toolsCalled, ["guide_check"]);
      assert.equal(e.fake.chatCalls().length, 2);
      // the stand-in tool puts nothing of the guide on its result, so nothing of the guide may be anywhere
      assertClean(`a request (${form})`, sent(e));
      assertClean(`the outbound log (${form})`, logText(e));
      assertClean(`the answer (${form})`, r.text + JSON.stringify(r.payload));
      const second = JSON.parse(e.fake.chatCalls()[1].body!).messages;
      const tool = second[second.length - 1];
      assert.equal(tool.role, "tool");
      assert.deepEqual(Object.keys(JSON.parse(tool.content)).sort(), ["card", "data"]);
      // the whole part reached the local host
      assert.deepEqual((e.lua.calls[0].ctx as any).snapshot.guide, snapshot().guide);
    } finally {
      rmrf(e.dir);
    }
  }
});

test("a question that calls another tool sends nothing of the guide either", async () => {
  const e = makeEnv({});
  try {
    e.fake.chat.push(chatFixture("chat-tool-calls-several.json"), chatFixture("chat-no-tool-call.json"));
    await answer({ question: "What next for my Blacksmithing?", snapshot: snapshot() }, e.deps);
    assert.deepEqual(e.lua.calls.map((c) => c.name), ["character_snapshot", "profession_plan"]);
    assertClean("a request", sent(e));
    assertClean("the outbound log", logText(e));
  } finally {
    rmrf(e.dir);
  }
});

const hasLuajit = spawnSync("luajit", ["-v"]).status === 0;
const lua = { skip: hasLuajit ? false : "luajit is not installed" };

test("the real guide check: the model gets the result card and nothing else of the guide", lua, async () => {
  for (const form of ["object", "AO1 text"]) {
    const e = makeEnv({});
    try {
      // the real registry and the real planner, over the small fixture data, which knows none of the guide's ids
      e.deps.tools = { host: { dataDir: fixture("data-mini") }, fetchNews: e.lua.fetchNews };
      e.fake.chat.push(callsGuideCheck(), chatFixture("chat-no-tool-call.json"));
      const given = form === "object" ? snapshot() : encode("snap", snapshot());
      const r = await answer({ question: "Where do I stand in my guide?", snapshot: given }, e.deps);
      assert.deepEqual(r.toolsCalled, ["guide_check"]);

      const calls = e.fake.chatCalls();
      assert.equal(calls.length, 2);
      // before the tool ran, nothing of the guide is in the request
      assertClean("the first request", `${calls[0].url}\n${JSON.stringify(calls[0].headers)}\n${calls[0].body}`);
      const spec = JSON.parse(calls[0].body!).tools.find((t: any) => t.function.name === "guide_check");
      assert.match(spec.function.description, /active RestedXP guide only/);

      // the second request: one tool message, and it is the only place that holds anything of the guide
      const second = splitToolResults(calls[1].body!);
      assert.equal(second.results.length, 1);
      assertClean("the second request outside the tool result", `${calls[1].url}\n${JSON.stringify(calls[1].headers)}\n${second.outside}`);
      const content = second.results[0];
      const result = JSON.parse(content);
      assert.deepEqual(Object.keys(result).sort(), ["card", "data"]);
      assert.equal(result.card.title, "Guide check");
      assert.equal(result.card.subtitle, NAME);

      // the card names the 15 first hand-ins and the 15 first items, by id since the data has no name for them
      const listed = listedIds();
      const onCard = [...new Set(content.match(/\d{7,}/g) ?? [])].filter((n) => /^21\d{8}$/.test(n)).sort();
      assert.deepEqual(onCard, listed);
      assert.ok(content.includes(`Quest ${quest(1)}`) && content.includes(`item ${item(2)}`));
      const unlisted = guideIds().filter((id) => !listed.includes(id));
      assert.equal(unlisted.length, guideIds().length - 30);
      assert.ok(unlisted.includes(String(quest(16))) && unlisted.includes(String(item(20))), "the hand-ins and items past the row limit are not listed");

      // every id the check does not list is in no request and in no line of the log
      assertHolds("a request", sent(e), unlisted);
      assertHolds("the outbound log", logText(e), unlisted);
      // the listed ones are in the tool result only, in the log too
      assert.equal(e.logs.length, 2);
      assertClean(
        "the outbound log outside the tool result",
        logText(e, (b) => splitToolResults(b).outside),
      );
      const logged = e.logs.flatMap((rec) => splitToolResults(rec.body).results);
      assert.deepEqual(logged, [content]);

      // the row limits: 15 a section, 60 in all
      let rows = 0;
      for (const section of result.card.sections) {
        const n = section.table ? section.table.rows.length : 0;
        assert.ok(n <= 15, `${section.heading} has ${n} rows`);
        rows += n;
      }
      assert.ok(rows <= 60 && onCard.length <= 60);
      const byHeading = (h: string): any => result.card.sections.find((x: any) => x.heading === h);
      assert.equal(byHeading("Hand-ins you cannot make yet").table.rows.length, 15);
      assert.deepEqual(byHeading("Hand-ins you cannot make yet").lines, ["and 5 more."]);
      assert.equal(byHeading("Items the guide counts on").table.rows.length, 15);

      // beside the card: counts and flags, and none of the part's own structure
      assert.deepEqual(result.data, { guide: true, current: 1, total: 130, checked: 130, handIns: 20, blocked: 0, items: 20, unused: 1 });
      assertHolds("the tool result", content, ['"accountDone"', '"flights"', '"skipped"', '"shown"', '"truncated"', '"partial"', '"els"', '"steps"', '"t"', '"quest"', '"fp"']);
      assertHolds("the tool result", content, ["isQuestTurnedIn", "isOnQuest", "bankwithdraw", "bankdeposit", "dailyturnin"]);
    } finally {
      rmrf(e.dir);
    }
  }
});

test("a model that repeats an id of the card sends it again, and still nothing else of the guide", lua, async () => {
  const e = makeEnv({ webSearch: true });
  try {
    e.deps.tools = { host: { dataDir: fixture("data-mini") }, fetchNews: e.lua.fetchNews };
    // the model reads "Quest <id>" on the card and looks that quest up, as a model would for a quest without a name
    const looksUp = chatFixture("chat-tool-call.json", (j) => {
      const call = j.choices[0].message.tool_calls[0];
      call.id = "call_2";
      call.function.name = "lookup";
      call.function.arguments = JSON.stringify({ query: `Quest ${quest(1)}` });
    });
    e.fake.chat.push(callsGuideCheck(), looksUp, chatFixture("chat-no-tool-call.json"));
    const r = await answer({ question: "Where do I stand in my guide?", snapshot: snapshot() }, e.deps);
    assert.deepEqual(r.toolsCalled, ["guide_check", "lookup"]);

    const calls = e.fake.chatCalls();
    assert.equal(calls.length, 3);
    // the model's own tool call is resent with the third request, outside every tool result
    assert.ok(splitToolResults(calls[2].body!).outside.includes(String(quest(1))));
    // what it can repeat is on the card: every other id of the guide is still in no request and no log line
    const listed = listedIds();
    const unlisted = guideIds().filter((id) => !listed.includes(id));
    assertHolds("a request", sent(e), unlisted);
    assertHolds("the outbound log", logText(e), unlisted);
    for (const c of calls) assertHolds("a request outside the tool results", splitToolResults(c.body!).outside, STRUCTURE);
  } finally {
    rmrf(e.dir);
  }
});
