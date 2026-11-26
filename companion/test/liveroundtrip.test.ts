// The decision logic of `scripts/live-roundtrip.ts` (acceptance check 6), on the fake transport: no network, no key.
import { test } from "node:test";
import assert from "node:assert/strict";
import { answer } from "../src/agent.ts";
import { HostError } from "../src/lua.ts";
import { recordingRunTool, roundTripFailures, toolResultCarried } from "../scripts/live-roundtrip.ts";
import { chatFixture, fakeLua, makeEnv, SNAPSHOT } from "./harness.ts";
import type { Env } from "./harness.ts";
import { rmrf } from "./support.ts";

/** Runs one question the way the script does, with the given host behaviour, and returns the script's evidence. */
async function run(host: Env["lua"]["runTool"]): Promise<{ failures: string[]; hostResults: string[]; bodies: string[] }> {
  const e = makeEnv({ webSearch: false });
  try {
    const hostResults: string[] = [];
    e.deps.tools = { ...e.lua, runTool: recordingRunTool(host!, hostResults) };
    e.fake.chat.push(chatFixture("chat-tool-call.json"), chatFixture("chat-no-tool-call.json"));
    const r = await answer({ question: "Plan Blacksmithing to 150.", snapshot: SNAPSHOT }, e.deps);
    const bodies = e.fake.chatCalls().map((s) => s.body!);
    const failures = roundTripFailures({ hostResults, requestBodies: bodies, toolsCalled: r.toolsCalled, rowsAdded: e.ledger.rows(), cardsText: r.text });
    return { failures, hostResults, bodies };
  } finally {
    rmrf(e.dir);
  }
}

test("live round trip: a host result carried back in the next request passes", async () => {
  const r = await run(fakeLua().runTool);
  assert.deepEqual(r.hostResults, ["profession_plan"]);
  assert.deepEqual(r.failures, []);
});

test("live round trip: a host call that failed is not counted and the check fails", async () => {
  const r = await run(async () => {
    throw new HostError("internal", "boom", 2);
  });
  assert.deepEqual(r.hostResults, [], "the failed call is not counted");
  assert.ok(r.bodies.some((b) => JSON.parse(b).messages.some((m: any) => m.role === "tool")), "the error still went back as a tool message");
  assert.deepEqual(r.failures, ["no tool call produced a result through the LuaJIT host"]);
});

test("toolResultCarried: only a tool message answering a host tool call with a card counts", () => {
  const call = (id: string, name: string) => ({ role: "assistant", content: "", tool_calls: [{ id, type: "function", function: { name, arguments: "{}" } }] });
  const body = (...messages: unknown[]) => JSON.stringify({ messages });
  const host = new Set(["profession_plan"]);
  const card = JSON.stringify({ card: { title: "t" }, data: {} });
  assert.equal(toolResultCarried([body(call("c1", "profession_plan"), { role: "tool", tool_call_id: "c1", content: card })], host), true);
  assert.equal(toolResultCarried([body(call("c1", "profession_plan"), { role: "tool", tool_call_id: "c1", content: `${card.slice(0, 20)}\n[truncated: 9 more characters were cut]` })], host), true, "a cut result still counts");
  assert.equal(toolResultCarried([body(call("c1", "profession_plan"), { role: "tool", tool_call_id: "c1", content: '{"error":"the tool failed (internal): boom"}' })], host), false, "an error result");
  assert.equal(toolResultCarried([body(call("c1", "nope"), { role: "tool", tool_call_id: "c1", content: card })], host), false, "not a host tool");
  assert.equal(toolResultCarried([body(call("c1", "profession_plan"), { role: "tool", tool_call_id: "c2", content: card })], host), false, "another call id");
  assert.equal(toolResultCarried([body({ role: "tool", tool_call_id: "c1", content: card })], host), false, "no assistant call before it");
  assert.equal(toolResultCarried(["not json"], host), false);
});

test("roundTripFailures: no ledger row and an undecodable answer are failures", () => {
  const f = roundTripFailures({ hostResults: [], requestBodies: [], toolsCalled: [], rowsAdded: [], cardsText: "AO1.cards.nope" });
  assert.equal(f.length, 3);
  assert.equal(f[0], "no tool call produced a result through the LuaJIT host");
  assert.equal(f[1], "no cost was recorded in the ledger");
  assert.match(f[2], /^the final AO1\.cards does not decode/);
});
