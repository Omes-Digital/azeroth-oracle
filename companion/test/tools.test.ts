import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { execute, limitResult, loadRegistry, newSession, toolSpecs, validateArgs } from "../src/tools.ts";
import type { ToolDeps } from "../src/tools.ts";
import { HostError } from "../src/lua.ts";
import { fakeLua, TOOL_LIST } from "./harness.ts";

const sessionFor = async (deps: ToolDeps, max = 60000) => newSession(await loadRegistry(deps), { snapshot: { v: 1 }, now: 1795392000, deps, toolResultMaxChars: max });
const call = (name: string, args: unknown): any => ({ id: "c1", type: "function", function: { name, arguments: typeof args === "string" ? args : JSON.stringify(args) } });

test("toolSpecs: OpenRouter function tools from the host list, the companion tool always present", async () => {
  const specs = await toolSpecs(fakeLua());
  assert.deepEqual(specs.map((s) => s.type), ["function", "function", "function"]);
  assert.deepEqual(specs.map((s) => s.function.name), ["character_snapshot", "profession_plan", "fetch_blizzard_news"]);
  assert.deepEqual(specs[1].function.parameters, TOOL_LIST[1].parameters);
  const only = await toolSpecs({ listTools: async () => [TOOL_LIST[0]] });
  assert.deepEqual(only.map((s) => s.function.name), ["character_snapshot", "fetch_blizzard_news"]);
});

test("toolSpecs: entries with a bad name, no parameters, an unknown host or a foreign companion tool are dropped", async () => {
  const specs = await toolSpecs({
    listTools: async () => [
      { name: "Bad-Name", host: "lua", parameters: { type: "object" } },
      { name: "no_params", host: "lua" },
      { name: "weird_host", host: "remote", parameters: { type: "object" } },
      { name: "evil_companion", host: "companion", parameters: { type: "object" } },
      { name: "ok_tool", host: "lua", parameters: { type: "object", properties: {}, required: [] } },
      { name: "ok_tool", host: "lua", parameters: { type: "object", properties: {}, required: [] } },
      null,
      "x",
    ],
  });
  assert.deepEqual(specs.map((s) => s.function.name), ["ok_tool", "fetch_blizzard_news"]);
});

test("execute: a registered lua tool with valid arguments runs through the host and returns card and data as JSON text", async () => {
  const lua = fakeLua();
  const s = await sessionFor(lua);
  const out = JSON.parse(await execute(call("profession_plan", { profession: "Blacksmithing", target: 150 }), s));
  assert.equal(out.card.title, "Result of profession_plan");
  assert.deepEqual(out.data, { n: 1 });
  assert.deepEqual(lua.calls[0].ctx, { snapshot: { v: 1 }, now: 1795392000 });
  assert.deepEqual([s.called, s.luaCalls, s.calls], [["profession_plan"], 1, 1]);
});

test("execute: a card from a lua tool keeps its refs in the result text", async () => {
  const lua = fakeLua();
  const refs = [{ type: "item", id: 2841, name: "Bronze Bar", quality: 1 }, { type: "spell", id: 2018, name: "Blacksmithing" }];
  lua.runTool = async () => ({ card: { title: "t", refs }, data: { n: 1 } });
  const s = await sessionFor(lua);
  const out = JSON.parse(await execute(call("profession_plan", { profession: "Blacksmithing", target: 150 }), s));
  assert.deepEqual(out.card.refs, refs);
});

test("execute: unknown names, arrays of arguments, bad JSON and failed validation never run anything", async () => {
  const lua = fakeLua();
  const s = await sessionFor(lua);
  const cases: Array<[any, RegExp]> = [
    [call("teleport_player", {}), /^unknown tool teleport_player$/],
    [call("__proto__", {}), /^unknown tool __proto__$/],
    [call("constructor", {}), /^unknown tool constructor$/],
    [{ id: "x", function: {} }, /unknown tool \(no name\)/],
    [call("profession_plan", "{not json"), /not valid JSON/],
    [call("profession_plan", "[1]"), /invalid arguments/],
    [call("profession_plan", {}), /invalid arguments/],
    [call("profession_plan", { profession: "x", target: 1 }), /invalid arguments/],
    [call("profession_plan", { profession: "x", target: 351 }), /invalid arguments/],
    [call("profession_plan", { profession: "x", target: 1.5 }), /invalid arguments/],
    [call("profession_plan", { profession: 5 }), /invalid arguments/],
    [call("profession_plan", { profession: "x", extra: true }), /invalid arguments/],
    [call("character_snapshot", { anything: 1 }), /invalid arguments/],
  ];
  for (const [c, re] of cases) {
    const r = JSON.parse(await execute(c, s));
    assert.match(r.error, re);
  }
  assert.equal(lua.calls.length, 0);
  assert.equal(s.calls, 0);
});

test("execute: empty arguments are an empty object; a tool that throws or a host error is an error result", async () => {
  const lua = fakeLua();
  const s = await sessionFor(lua);
  assert.ok(JSON.parse(await execute(call("character_snapshot", ""), s)).card);
  lua.runTool = async () => { throw new HostError("no_luajit", "LuaJIT was not found"); };
  assert.match(JSON.parse(await execute(call("character_snapshot", {}), s)).error, /no_luajit/);
  lua.runTool = async () => { throw new Error("kaboom"); };
  assert.match(JSON.parse(await execute(call("character_snapshot", {}), s)).error, /kaboom/);
});

test("execute: fetch_blizzard_news goes through the companion fetcher and records the URL; its errors come back as data", async () => {
  const lua = fakeLua();
  const s = await sessionFor(lua);
  const r = JSON.parse(await execute(call("fetch_blizzard_news", { url: "https://news.blizzard.com/en-us/x" }), s));
  assert.deepEqual([r.untrusted, r.text, s.urls], [true, "news text", ["https://news.blizzard.com/en-us/x"]]);
  assert.equal(s.luaCalls, 0);
  const real = await sessionFor({ listTools: async () => [], fetchNews: undefined, news: { fetch: async () => { throw new Error("must not be reached"); } } });
  const bad = JSON.parse(await execute(call("fetch_blizzard_news", { url: "https://evil.example/x" }), real));
  assert.match(bad.error, /Only worldofwarcraft\.blizzard\.com and news\.blizzard\.com/);
  assert.deepEqual(real.urls, []);
});

test("execute: results are cut to toolResultMaxChars with a note", async () => {
  const lua = fakeLua();
  lua.runTool = async () => ({ card: { text: "y".repeat(10000) } });
  const s = await sessionFor(lua, 500);
  const r = await execute(call("character_snapshot", {}), s);
  assert.ok(r.startsWith('{"card":{"text":"yyy'));
  assert.ok(r.length < 600 && /\[truncated: \d+ more characters were cut\]$/.test(r));
  assert.equal(limitResult("short", 10), "short");
});

test("limitResult counts and cuts code points and never splits a surrogate pair (rule 4.8)", () => {
  const text = "x".repeat(9) + "\u{1F600}" + "abc"; // 13 code points, 14 UTF-16 units
  const r = limitResult(text, 10);
  assert.ok(r.isWellFormed(), "no lone surrogate");
  assert.equal(r, "x".repeat(9) + "\u{1F600}\n[truncated: 3 more characters were cut]");
  const at = limitResult("x".repeat(9) + "\u{1F600}", 10);
  assert.equal(at, "x".repeat(9) + "\u{1F600}", "10 code points fit in 10, though they are 11 units");
});

test("validateArgs: strings by code points, arrays with item types and bounds, enums", () => {
  const schema = {
    type: "object",
    properties: {
      q: { type: "string", minLength: 1, maxLength: 3 },
      items: { type: "array", items: { type: "string" }, minItems: 1, maxItems: 2 },
      slot: { type: "string", enum: ["head", "neck"] },
      flag: { type: "boolean" },
    },
    required: ["q"],
    additionalProperties: false,
  };
  assert.deepEqual(validateArgs(schema, { q: "abc", items: ["a"], slot: "head", flag: true }), []);
  assert.deepEqual(validateArgs(schema, { q: "😀😀😀" }), [], "3 code points");
  assert.equal(validateArgs(schema, { q: "abcd" }).length, 1);
  assert.equal(validateArgs(schema, { q: "" }).length, 1);
  assert.equal(validateArgs(schema, { q: "a", items: [] }).length, 1);
  assert.equal(validateArgs(schema, { q: "a", items: ["a", "b", "c"] }).length, 1);
  assert.equal(validateArgs(schema, { q: "a", items: [1] }).length, 1);
  assert.equal(validateArgs(schema, { q: "a", slot: "feet" }).length, 1);
  assert.equal(validateArgs(schema, { q: "a", flag: "yes" }).length, 1);
  assert.equal(validateArgs(schema, null).length, 1);
});

const hasLuajit = spawnSync("luajit", ["-v"]).status === 0;
test("the real Lua host's list is accepted as the registry", { skip: hasLuajit ? false : "luajit is not installed" }, async () => {
  const reg = await loadRegistry();
  assert.ok(reg.hosts.get("fetch_blizzard_news") === "companion");
  for (const s of reg.specs) assert.match(s.function.name, /^[a-z_]+$/);
});
