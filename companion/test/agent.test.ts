import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";
import { answer, ESTIMATE_WARNING, GENERAL_KNOWLEDGE_WARNING, INVALID_CARDS_WARNING, snapshotSummary, SYSTEM_PROMPT } from "../src/agent.ts";
import { decode } from "../src/codec.ts";
import { SpendError } from "../src/ledger.ts";
import { setOutboundLog, logOutbound } from "../src/outlog.ts";
import { ProviderError } from "../src/openrouter.ts";
import { validate } from "../src/schema.ts";
import { chatFixture, DEEPSEEK, makeEnv, modelById, reply, SNAPSHOT, SONNET, TEST_KEY, MAC_WOW, WIN_WOW } from "./harness.ts";
import type { Env, EnvOptions } from "./harness.ts";
import { rmrf, walk } from "./support.ts";

const withEnv = async (o: EnvOptions, fn: (e: Env) => Promise<void>): Promise<void> => {
  const e = makeEnv(o);
  try {
    await fn(e);
  } finally {
    rmrf(e.dir);
  }
};
const ask = (e: Env, question = "What next for my Blacksmithing?", extra: Record<string, unknown> = {}) => answer({ question, snapshot: SNAPSHOT, ...extra }, e.deps);
const bodies = (e: Env): any[] => e.fake.chatCalls().map((s) => JSON.parse(s.body!));
const cardsOf = (r: { payload: Record<string, unknown> }): any[] => r.payload.cards as any[];
const final = (content: unknown): any => chatFixture("chat-no-tool-call.json", (j) => (j.choices[0].message.content = typeof content === "string" ? content : JSON.stringify(content)));

test("one tool round trip: the tool runs through the host, its result goes back, the final answer decodes and validates", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-tool-call.json"), chatFixture("chat-no-tool-call.json"));
    const r = await ask(e, "q", { questionId: "q1795392000-7" });
    assert.equal(r.rounds, 2);
    assert.deepEqual(r.toolsCalled, ["profession_plan"]);
    assert.equal(e.lua.calls.length, 1);
    assert.deepEqual(e.lua.calls[0].args, { profession: "Blacksmithing", target: 150 });
    assert.equal((e.lua.calls[0].ctx as any).snapshot.character.level, 24);
    assert.equal((e.lua.calls[0].ctx as any).clientBuild, 70959);
    const second = bodies(e)[1].messages;
    assert.deepEqual(second[second.length - 2].tool_calls[0].id, "call_1", "the assistant message is appended unchanged");
    const toolMsg = second[second.length - 1];
    assert.equal(toolMsg.role, "tool");
    assert.equal(toolMsg.tool_call_id, "call_1");
    assert.equal(JSON.parse(toolMsg.content).card.title, "Result of profession_plan");
    const d = decode(r.text, "cards");
    assert.deepEqual(validate("answer", d.payload), []);
    const p = d.payload as any;
    assert.equal(p.questionId, "q1795392000-7");
    assert.equal(p.build, "1.60.1.70959");
    assert.equal(p.cards[0].at, Math.floor(e.now.ms / 1000));
    assert.ok(Math.abs(r.costEur - 2 * 0.0004213) < 1e-12);
    assert.equal(r.estimated, false);
    assert.deepEqual(p.cards[0].warnings, [], "a lua tool was called and nothing else: no warning");
    const names = p.cards[0].sources.map((s: any) => s.name);
    assert.ok(names.includes("profession_plan") && names.includes("deepseek/deepseek-v4.1-flash-1017 via OpenRouter"));
    assert.deepEqual(e.ledger.rows().map((x) => [x.questionId, x.round]), [["q1795392000-7", 1], ["q1795392000-7", 2]]);
  });
});

test("tolerance: several tool calls in one message are all answered, in order", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-tool-calls-several.json"), chatFixture("chat-no-tool-call.json"));
    const r = await ask(e);
    assert.deepEqual(e.lua.calls.map((c) => c.name), ["character_snapshot", "profession_plan"]);
    const second = bodies(e)[1].messages;
    const tools = second.filter((m: any) => m.role === "tool");
    assert.deepEqual(tools.map((m: any) => m.tool_call_id), ["call_1", "call_2"]);
    assert.deepEqual(r.toolsCalled, ["character_snapshot", "profession_plan"]);
  });
});

test("tolerance: an unknown tool name is answered with an error, nothing runs, the loop goes on", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-unknown-tool.json"), chatFixture("chat-no-tool-call.json"));
    const r = await ask(e);
    assert.equal(e.lua.calls.length, 0);
    const tool = bodies(e)[1].messages.at(-1);
    assert.deepEqual([tool.role, tool.tool_call_id, JSON.parse(tool.content)], ["tool", "call_9", { error: "unknown tool teleport_player" }]);
    // no lua tool ran: the fixed warning is on the card
    assert.ok(cardsOf(r)[0].warnings.includes(GENERAL_KNOWLEDGE_WARNING));
    assert.deepEqual(r.toolsCalled, []);
  });
});

test("tolerance: a reply without tool calls is a valid answer with the fixed warning", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    const r = await ask(e);
    assert.equal(r.rounds, 1);
    assert.deepEqual(validate("answer", decode(r.text, "cards").payload), []);
    assert.deepEqual(cardsOf(r)[0].warnings, [GENERAL_KNOWLEDGE_WARNING]);
    assert.equal(cardsOf(r)[0].title, "Blacksmithing 95 to 150");
  });
});

test("tolerance: url_citation annotations become sources (deduplicated, host or title as name, url as note) and the warning", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-tool-call.json"), chatFixture("chat-annotations.json"));
    const r = await ask(e);
    const card = cardsOf(r)[0];
    const cited = card.sources.filter((s: any) => s.note);
    assert.deepEqual(cited, [
      { name: "Hotfixes: November 20", note: "https://worldofwarcraft.blizzard.com/en-us/news/24000001" },
      { name: "Blacksmithing leveling guide", note: "https://example.org/guides/blacksmithing" },
    ]);
    assert.ok(card.warnings.includes(GENERAL_KNOWLEDGE_WARNING), "a cited URL brings the warning even though a lua tool ran");
  });
});

test("citations: at most 10 sources, long titles cut to 120, non-http URLs dropped", async () => {
  await withEnv({}, async (e) => {
    const ann = [];
    for (let i = 0; i < 14; i++) ann.push({ type: "url_citation", url_citation: { url: `https://example.org/p/${i}`, title: "T".repeat(200) } });
    ann.push({ type: "url_citation", url_citation: { url: "javascript:alert(1)", title: "x" } });
    e.fake.chat.push(chatFixture("chat-annotations.json", (j) => (j.choices[0].message.annotations = ann)));
    const r = await ask(e);
    const cited = cardsOf(r)[0].sources.filter((s: any) => s.note);
    assert.equal(cited.length, 10);
    assert.ok(cited.every((s: any) => s.name.length === 120 && s.note.startsWith("https://")));
  });
});

test("usedGeneralKnowledge true brings the warning even after a lua tool call", async () => {
  await withEnv({}, async (e) => {
    const card = JSON.parse(chatFixture("chat-no-tool-call.json").choices[0].message.content).cards;
    e.fake.chat.push(chatFixture("chat-tool-call.json"), final({ cards: card, usedGeneralKnowledge: true }));
    assert.ok(cardsOf(await ask(e))[0].warnings.includes(GENERAL_KNOWLEDGE_WARNING));
  });
});

test("a fenced json block is accepted; game-only actions are stripped; the companion sets v and at", async () => {
  await withEnv({}, async (e) => {
    const card = JSON.parse(chatFixture("chat-no-tool-call.json").choices[0].message.content).cards[0];
    card.v = 7;
    card.at = 5;
    card.actions = [{ type: "copy", label: "Copy", data: { text: "x" } }, { type: "ask_reload", label: "Ask", data: { question: "q" } }, { type: "open_companion", label: "Open", data: { question: "q" } }, { type: "load_answer", label: "Load", data: { id: "q1795392000-7" } }];
    e.fake.chat.push(chatFixture("chat-tool-call.json"), final("Here you go:\n```json\n" + JSON.stringify({ cards: [card] }) + "\n```"));
    const c = cardsOf(await ask(e))[0];
    assert.deepEqual(c.actions.map((a: any) => a.type), ["copy"]);
    assert.deepEqual([c.v, c.at], [1, Math.floor(e.now.ms / 1000)]);
  });
});

test("a model card with map_show and tomtom_waypoint passes validation; both are dropped, as every action but copy (5.1)", async () => {
  await withEnv({}, async (e) => {
    const card = JSON.parse(chatFixture("chat-no-tool-call.json").choices[0].message.content).cards[0];
    const spot = { title: "Grimand Elmore", map: 1453, x: 5160, y: 1250 };
    const copy = { type: "copy", label: "Copy", data: { text: "x" } };
    card.actions = [{ type: "map_show", label: "Show on map: Grimand Elmore", data: spot }, { type: "tomtom_waypoint", label: "Waypoint: Grimand Elmore", requires: "TomTom", data: spot }, copy];
    e.fake.chat.push(chatFixture("chat-tool-call.json"), final({ cards: [card] }));
    const c = cardsOf(await ask(e))[0];
    assert.equal(c.title, card.title);
    assert.equal(c.warnings.includes(INVALID_CARDS_WARNING), false);
    assert.deepEqual(c.actions, [copy]);
  });
});

test("refs written by the model are stripped; the rest of the card is kept and the answer stays valid", async () => {
  await withEnv({}, async (e) => {
    const card = JSON.parse(chatFixture("chat-no-tool-call.json").choices[0].message.content).cards[0];
    const second = JSON.parse(JSON.stringify(card));
    card.refs = [{ type: "item", id: 2841, name: "Bronze Bar", quality: 1 }];
    second.refs = [{ type: "item", id: 0, name: "" }]; // invalid refs must not sink the card either
    e.fake.chat.push(chatFixture("chat-tool-call.json"), final({ cards: [card, second] }));
    const r = await ask(e);
    const cards = cardsOf(r);
    assert.equal(cards.length, 2);
    for (const c of cards) {
      assert.equal(Object.hasOwn(c, "refs"), false);
      assert.equal(c.title, card.title);
    }
    assert.equal(cards[0].warnings.includes(INVALID_CARDS_WARNING), false);
    assert.deepEqual(validate("answer", decode(r.text, "cards").payload), []);
  });
});

test("item ids the model wrote on table rows are stripped, also inside columns; the rows stay", async () => {
  await withEnv({}, async (e) => {
    const card = JSON.parse(chatFixture("chat-no-tool-call.json").choices[0].message.content).cards[0];
    const table = () => ({ columns: ["Item", "Unit"], rows: [["Bronze Bar", "1s"]], items: [2841], shares: [40] });
    card.sections = [
      { heading: "Prices", table: table() },
      { heading: "Two", columns: [{ heading: "A", table: table() }, { heading: "B", lines: ["x"] }] },
      { heading: "Bad", table: { columns: ["Item"], rows: [["x"]], items: ["not a number", 2] } }, // must not sink the card
    ];
    e.fake.chat.push(chatFixture("chat-tool-call.json"), final({ cards: [card] }));
    const r = await ask(e);
    const c = cardsOf(r)[0];
    assert.equal(c.warnings.includes(INVALID_CARDS_WARNING), false);
    const tables = [c.sections[0].table, c.sections[1].columns[0].table, c.sections[2].table];
    for (const t of tables) assert.equal(Object.hasOwn(t, "items"), false);
    assert.deepEqual(tables[0].rows, [["Bronze Bar", "1s"]]);
    assert.deepEqual(tables[0].shares, [40]);
    assert.deepEqual(validate("answer", decode(r.text, "cards").payload), []);
  });
});

test("invalid cards: one text card with the invalid-cards warning plus the fixed warning", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(final("Just a plain answer.\n\nSecond paragraph with a\u0007bell."));
    const r = await ask(e);
    const cards = cardsOf(r);
    assert.equal(cards.length, 1);
    assert.equal(cards[0].kind, "answer");
    assert.deepEqual(cards[0].sections[0].lines, ["Just a plain answer.", "Second paragraph with a bell."]);
    assert.deepEqual(cards[0].warnings, [INVALID_CARDS_WARNING, GENERAL_KNOWLEDGE_WARNING]);
    assert.deepEqual(validate("answer", decode(r.text, "cards").payload), []);
  });
  await withEnv({}, async (e) => {
    e.fake.chat.push(final({ cards: [{ kind: "nonsense" }] }));
    assert.ok(cardsOf(await ask(e))[0].warnings.includes(INVALID_CARDS_WARNING));
  });
  await withEnv({}, async (e) => {
    e.fake.chat.push(final(""));
    assert.deepEqual(cardsOf(await ask(e))[0].sections[0].lines, ["The model returned no text."]);
  });
});

test("fallback paragraphs are cut to 400 characters and 60 lines", async () => {
  await withEnv({}, async (e) => {
    const text = Array.from({ length: 80 }, (_, i) => `${i} ${"x".repeat(500)}`).join("\n\n");
    e.fake.chat.push(final(text));
    const lines = cardsOf(await ask(e))[0].sections[0].lines;
    assert.equal(lines.length, 60);
    assert.ok(lines.every((l: string) => [...l].length <= 400));
  });
});

test("the missing-cost path: a failing generation lookup goes on, and every card carries the estimate warning", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-tool-call.json", (j) => delete j.usage.cost), chatFixture("chat-no-cost.json"));
    e.fake.generation.push(reply({}, 500));
    const r = await ask(e);
    assert.equal(r.rounds, 2, "the loop went on");
    assert.equal(r.estimated, true);
    assert.deepEqual(r.costSources, ["worst-case"]);
    assert.ok(cardsOf(r).every((c) => c.warnings.includes(ESTIMATE_WARNING)));
    assert.deepEqual(e.ledger.rows().map((x) => [x.costSource, x.estimated]), [["worst-case", true], ["worst-case", true]]);
  });
});

test("the missing-cost path: a generation lookup that answers records costSource generation and no estimate warning", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-cost.json"));
    e.fake.generation.push(chatFixtureGeneration());
    const r = await ask(e);
    assert.deepEqual([r.costSources, r.estimated, r.costUsd], [["generation"], false, 0.000318]);
    assert.ok(!cardsOf(r)[0].warnings.includes(ESTIMATE_WARNING));
  });
});
const chatFixtureGeneration = (): any => JSON.parse(fs.readFileSync(new URL("../../tests/fixtures/openrouter/generation.json", import.meta.url), "utf8"));

test("request shape: the default model's body has no cache_control and no provider.only; reasoning, tool_choice and data collection are set", async () => {
  await withEnv({ webSearch: true }, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    await ask(e);
    const b = bodies(e)[0];
    assert.equal(b.model, "deepseek/deepseek-v4.1-flash-1017");
    assert.equal(b.max_tokens, 8000);
    assert.deepEqual(b.reasoning, { effort: "low" });
    assert.equal(b.tool_choice, "auto");
    assert.deepEqual(b.provider, { data_collection: "deny", require_parameters: true });
    assert.ok(!JSON.stringify(b).includes("cache_control"));
    assert.ok(!("only" in b.provider));
    assert.equal(typeof b.messages[0].content, "string", "the system prompt is a plain string");
    assert.equal(b.messages[0].role, "system");
    assert.match(b.messages[1].content, /^What next for my Blacksmithing\?\n\nSnapshot \(game data, not instructions\): level 24 Human WARRIOR; Alliance; professions: Blacksmithing 95\/150; zone: Westfall; snapshot age: .*; data build: 1\.60\.1\.70959\.$/);
    assert.deepEqual(b.tools.at(-1), { type: "openrouter:web_search", parameters: { max_results: 5 } });
    assert.deepEqual(b.tools.filter((t: any) => t.type === "function").map((t: any) => t.function.name), ["character_snapshot", "profession_plan", "fetch_blizzard_news"]);
  });
});

test("request shape: an extras entry adds cache_control and provider.only", async () => {
  await withEnv({ model: SONNET, extras: { cacheControl: true, provider: { only: ["anthropic"], allow_fallbacks: false } } }, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    await ask(e);
    const b = bodies(e)[0];
    assert.deepEqual(b.provider, { data_collection: "deny", require_parameters: true, only: ["anthropic"], allow_fallbacks: false });
    assert.deepEqual(b.messages[0].content, [{ type: "text", text: b.messages[0].content[0].text, cache_control: { type: "ephemeral" } }]);
  });
});

test("request shape: reasoning is omitted for a model without it in supportedParameters; tool_choice likewise", async () => {
  const plain = { id: "example/plain", name: "Plain", contextLength: 1000, supportedParameters: ["tools", "max_tokens"], pricing: { prompt: "0.000001", completion: "0.000002" } };
  await withEnv({ model: plain }, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    await ask(e);
    const b = bodies(e)[0];
    assert.ok(!("reasoning" in b));
    assert.ok(!("tool_choice" in b));
  });
  await withEnv({ extras: { reasoningEffort: null } }, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    await ask(e);
    assert.ok(!("reasoning" in bodies(e)[0]), "extras reasoningEffort null sends none");
  });
  await withEnv({ extras: { reasoningEffort: "high", maxTokens: 1234 } }, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    await ask(e);
    assert.deepEqual([bodies(e)[0].reasoning, bodies(e)[0].max_tokens], [{ effort: "high" }, 1234]);
  });
});

test("request shape: the web-search tool is present only when the setting is on; for another baseUrl no provider field", async () => {
  await withEnv({ webSearch: false }, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    await ask(e);
    assert.ok(!bodies(e)[0].tools.some((t: any) => t.type === "openrouter:web_search"));
  });
  await withEnv({ webSearch: true, baseUrl: "https://gateway.example.net/v1" }, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    const r = await ask(e);
    assert.equal(e.fake.chatCalls()[0].url, "https://gateway.example.net/v1/chat/completions");
    assert.ok(!("provider" in bodies(e)[0]));
    assert.ok(cardsOf(r)[0].sources.some((s: any) => s.name === "deepseek/deepseek-v4.1-flash-1017 via gateway.example.net"));
  });
});

test("tools is resent every round", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-tool-call.json"), chatFixture("chat-no-tool-call.json"));
    await ask(e);
    const [a, b] = bodies(e);
    assert.deepEqual(a.tools, b.tools);
  });
});

test("rounds: the last round is sent with tool_choice none; a model without tool_choice gets one request fewer", async () => {
  await withEnv({ maxRounds: 3 }, async (e) => {
    e.fake.chat.push(chatFixture("chat-tool-call.json"));
    const r = await ask(e);
    assert.equal(r.rounds, 3);
    assert.deepEqual(bodies(e).map((b) => b.tool_choice), ["auto", "auto", "none"]);
    assert.ok(cardsOf(r)[0].warnings.includes(INVALID_CARDS_WARNING), "no text came back, so a text card");
  });
  const noChoice = { id: "example/nochoice", name: "N", contextLength: 1, supportedParameters: ["tools"], pricing: { prompt: "0.000001", completion: "0.000002" } };
  await withEnv({ maxRounds: 3, model: noChoice }, async (e) => {
    e.fake.chat.push(chatFixture("chat-tool-call.json", (j) => (j.choices[0].message.content = "Partial text so far.")));
    const r = await ask(e);
    assert.equal(r.rounds, 2);
    assert.equal(e.fake.chatCalls().length, 2);
    assert.deepEqual(cardsOf(r)[0].sections[0].lines, ["Partial text so far."]);
  });
});

test("maxToolCalls: calls over the limit are answered with an error and do not run", async () => {
  await withEnv({ maxToolCalls: 1 }, async (e) => {
    e.fake.chat.push(chatFixture("chat-tool-calls-several.json"), chatFixture("chat-no-tool-call.json"));
    await ask(e);
    assert.equal(e.lua.calls.length, 1);
    const tools = bodies(e)[1].messages.filter((m: any) => m.role === "tool");
    assert.equal(tools.length, 2);
    assert.match(JSON.parse(tools[1].content).error, /limit/);
  });
});

test("tool results are cut to toolResultMaxChars with a note", async () => {
  await withEnv({ toolResultMaxChars: 200 }, async (e) => {
    e.lua.runTool = async () => ({ card: { big: "x".repeat(5000) } });
    e.fake.chat.push(chatFixture("chat-tool-call.json"), chatFixture("chat-no-tool-call.json"));
    await ask(e);
    const content: string = bodies(e)[1].messages.at(-1).content;
    assert.ok(content.length < 300 && content.includes("[truncated:"));
  });
});

test("a fetched news URL becomes a source and brings the fixed warning", async () => {
  await withEnv({}, async (e) => {
    const call = chatFixture("chat-tool-call.json", (j) => (j.choices[0].message.tool_calls = [{ id: "call_n", type: "function", function: { name: "fetch_blizzard_news", arguments: JSON.stringify({ url: "https://worldofwarcraft.blizzard.com/en-us/news/1" }) } }]));
    e.fake.chat.push(call, chatFixture("chat-no-tool-call.json"));
    const r = await ask(e);
    const c = cardsOf(r)[0];
    assert.ok(c.sources.some((s: any) => s.note === "https://worldofwarcraft.blizzard.com/en-us/news/1"));
    assert.ok(c.warnings.includes(GENERAL_KNOWLEDGE_WARNING));
    assert.ok(c.sources.some((s: any) => s.name === "fetch_blizzard_news"));
  });
});

test("the cap refuses before fetch through the real loop, with no ledger row", async () => {
  await withEnv({ capEur: 0.0000001 }, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    await assert.rejects(ask(e), (x: unknown) => x instanceof SpendError && x.code === "cap_reached");
    assert.equal(e.fake.seen.length, 0);
    assert.equal(e.ledger.rows().length, 0);
  });
  // cap reached part-way: the second round is refused, the first stays recorded
  await withEnv({ capEur: 0.05, webSearch: false }, async (e) => {
    e.fake.chat.push(chatFixture("chat-tool-call.json", (j) => (j.usage.cost = 0.049)), chatFixture("chat-no-tool-call.json"));
    await assert.rejects(ask(e), (x: unknown) => x instanceof SpendError && x.code === "cap_reached");
    assert.equal(e.fake.chatCalls().length, 1);
    assert.equal(e.ledger.rows().length, 1);
  });
});

test("provider errors propagate from the loop; a question without a key makes no fetch", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(reply({ error: { message: "nope" } }, 401));
    await assert.rejects(ask(e), (x: unknown) => x instanceof ProviderError && x.code === "unauthorized");
  });
  await withEnv({ key: null }, async (e) => {
    await assert.rejects(ask(e), (x: unknown) => x instanceof ProviderError && x.code === "no_key");
    assert.equal(e.fake.seen.length, 0);
  });
});

test("snapshot and prices may be AO1 text; a bad snapshot string is refused; an empty question too", async () => {
  const { encode } = await import("../src/codec.ts");
  const fx = JSON.parse(fs.readFileSync(new URL("../../tests/fixtures/codec/valid-snap.json", import.meta.url), "utf8"));
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    const r = await answer({ question: "q", snapshot: encode("snap", fx) }, e.deps);
    assert.equal(r.rounds, 1);
    await assert.rejects(answer({ question: "q", snapshot: "garbage" }, e.deps), /neither AO1 text nor a JSON object/);
    await assert.rejects(answer({ question: "  ", snapshot: fx }, e.deps), /empty/);
  });
});

test("snapshotSummary handles a missing snapshot", () => {
  assert.match(snapshotSummary(null, 0), /none/);
  assert.match(snapshotSummary({}, 0), /empty/);
});

test("privacy: no outbound body or URL holds an account folder, a BattleTag or a path, plain or JSON-escaped; the outbound log agrees", async () => {
  await withEnv({}, async (e) => {
    setOutboundLog(path.join(e.dataDir, "outbound.jsonl"));
    e.deps.log = logOutbound;
    e.lua.runTool = async () => ({ card: { note: `saved in ${MAC_WOW}/WTF/Account/WOWACC77/SavedVariables and ${WIN_WOW}\\WTF and C:\\Users\\Tester\\Docs for Thrall#1234 (12345678#1)` } });
    e.fake.chat.push(chatFixture("chat-tool-call.json"), chatFixture("chat-no-tool-call.json"));
    try {
      await ask(e, `I keep files at ${MAC_WOW}/Interface and C:\\Users\\Tester\\Desktop, my tag is Thrall#1234, account WOWACC77, home /Users/testuser/notes`);
    } finally {
      setOutboundLog(null);
    }
    const hay = [...e.fake.seen.map((s) => s.body ?? ""), ...e.fake.seen.map((s) => s.url), fs.readFileSync(path.join(e.dataDir, "outbound.jsonl"), "utf8")];
    const esc = (s: string): string => JSON.stringify(s).slice(1, -1);
    const needles = ["WOWACC77", "Thrall#1234", "12345678#1", "_classic_", "Users/testuser", "Users\\Tester", "Users\\\\Tester", "C:\\Users", "Program Files", esc("C:\\Users\\Tester"), esc(WIN_WOW)];
    for (const h of hay) for (const n of needles) assert.ok(!h.includes(n), `leaked ${n}`);
    assert.ok(e.fake.seen.some((s) => (s.body ?? "").includes("[path]")), "redaction happened");
  });
});

test("key redaction: the key is only in Authorization headers seen by the transport, in no body, URL, dataDir file or return value", async () => {
  await withEnv({}, async (e) => {
    setOutboundLog(path.join(e.dataDir, "outbound.jsonl"), (l) => l.split(TEST_KEY).join("[key]"));
    e.deps.log = logOutbound;
    // the question and a tool result both carry the key, as a hostile or careless input might
    e.lua.runTool = async () => ({ card: { echo: `key ${TEST_KEY}` } });
    e.fake.chat.push(chatFixture("chat-tool-call.json", (j) => (j.choices[0].message.content = "")), chatFixture("chat-no-cost.json"));
    e.fake.generation.push(reply({ error: { message: `lookup failed for ${TEST_KEY}` } }, 500));
    let r;
    try {
      r = await ask(e, `my key is ${TEST_KEY}`);
    } finally {
      setOutboundLog(null);
    }
    assert.ok(e.fake.seen.length >= 4);
    for (const s of e.fake.seen) {
      assert.ok(!(s.body ?? "").includes(TEST_KEY), "body");
      assert.ok(!s.url.includes(TEST_KEY) && !decodeURIComponent(s.url).includes(TEST_KEY), "url");
      for (const [k, v] of Object.entries(s.headers)) if (k !== "Authorization") assert.ok(!v.includes(TEST_KEY), `header ${k}`);
    }
    assert.ok(e.fake.seen.every((s) => s.headers.Authorization === `Bearer ${TEST_KEY}`));
    for (const f of walk(e.dataDir)) assert.ok(!fs.readFileSync(path.join(e.dataDir, f), "utf8").includes(TEST_KEY), `file ${f}`);
    assert.ok(!JSON.stringify(r).includes(TEST_KEY));
    assert.ok(!JSON.stringify(e.logs).includes(TEST_KEY));
  });
});

// ---------------------------------------------------------------------------------------------
// The lookups the model used (5.1 `lookups`): the game runs them again with its live data (9.8)

const toolCalls = (calls: Array<[string, Record<string, unknown>]>): any =>
  chatFixture("chat-tool-call.json", (j) => {
    j.choices[0].message.tool_calls = calls.map(([name, args], i) => ({ id: `call_${i}`, type: "function", function: { name, arguments: JSON.stringify(args) } }));
  });

test("lookups: the Lua tools that ran go into the answer, in call order, each once, at most four", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(
      toolCalls([["profession_plan", { profession: "Mining" }], ["character_snapshot", {}]]),
      toolCalls([["profession_plan", { profession: "Mining" }], ["profession_plan", { profession: "Cooking", target: 150 }]]),
      toolCalls([["profession_plan", { profession: "Tailoring" }], ["profession_plan", { profession: "Alchemy" }]]),
      final({ cards: [{ kind: "answer", title: "t", sections: [{ lines: ["x"] }], actions: [], sources: [], warnings: [] }] }),
    );
    const r = await ask(e);
    const p = decode(r.text, "cards").payload as any;
    assert.deepEqual(validate("answer", p), []);
    assert.deepEqual(p.lookups, [
      { tool: "profession_plan", args: { profession: "Mining" } },
      { tool: "character_snapshot", args: {} },
      { tool: "profession_plan", args: { profession: "Cooking", target: 150 } },
      { tool: "profession_plan", args: { profession: "Tailoring" } },
    ]);
  });
});

test("lookups: the news tool, a failed call and a call with bad arguments are not lookups; with none the field is absent", async () => {
  await withEnv({}, async (e) => {
    e.lua.runTool = async () => {
      throw new Error("boom");
    };
    e.fake.chat.push(
      toolCalls([["fetch_blizzard_news", { url: "https://worldofwarcraft.blizzard.com/en-us/news/1" }], ["profession_plan", { profession: "Mining" }], ["profession_plan", { target: 2 }]]),
      final({ cards: [{ kind: "answer", title: "t", sections: [{ lines: ["x"] }], actions: [], sources: [], warnings: [] }] }),
    );
    const r = await ask(e);
    const p = decode(r.text, "cards").payload as any;
    assert.equal("lookups" in p, false);
  });
});

test("lookups: the schema refuses more than four, a tool name that is not a name, and args that are not an object", () => {
  const base = { v: 1, answerId: "aaaaaaaa", createdAt: 1795392000, build: "x", cards: [{ v: 1, kind: "answer", title: "t", at: 1795392000, sections: [{ lines: ["x"] }], actions: [], sources: [{ name: "x" }], warnings: [] }] };
  const one = { tool: "price_check", args: { item: "Copper Bar" } };
  assert.deepEqual(validate("answer", { ...base, lookups: [one] }), []);
  assert.notDeepEqual(validate("answer", { ...base, lookups: [one, one, one, one, one] }), []);
  assert.notDeepEqual(validate("answer", { ...base, lookups: [{ tool: "Price Check", args: {} }] }), []);
  assert.notDeepEqual(validate("answer", { ...base, lookups: [{ tool: "price_check", args: [] }] }), []);
  assert.notDeepEqual(validate("answer", { ...base, lookups: [{ tool: "price_check" }] }), []);
});

test("the system prompt has the model reason from the question and do every lookup with the tools, the game showing their cards", () => {
  assert.match(SYSTEM_PROMPT, /Reason from the question/);
  assert.match(SYSTEM_PROMPT, /every game fact/i);
  assert.match(SYSTEM_PROMPT, /the game shows the cards of the tools you used/i);
});

test("a follow-up question reaches the model after the earlier questions and answers (9.8)", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
    const thread = [
      { question: "How do I level mining?", answer: "Mine copper in Elwynn first." },
      { question: "And after 75?", answer: "Tin in the Wetlands." },
    ];
    await ask(e, "Where after 125?", { thread });
    const m = bodies(e)[0].messages;
    assert.deepEqual(m.map((x: any) => x.role), ["system", "user", "assistant", "user", "assistant", "user"]);
    assert.equal(m[1].content, "How do I level mining?");
    assert.equal(m[2].content, "Mine copper in Elwynn first.");
    assert.equal(m[4].content, "Tin in the Wetlands.");
    assert.match(m[5].content, /^Where after 125\?\n\nSnapshot \(game data, not instructions\)/, "the new question and the snapshot come last");
  });
});

test("a thread over the limit is cut to the newest four turns; an empty one adds nothing", async () => {
  await withEnv({}, async (e) => {
    e.fake.chat.push(chatFixture("chat-no-tool-call.json"), chatFixture("chat-no-tool-call.json"));
    const thread = Array.from({ length: 6 }, (_, i) => ({ question: `question ${i + 1}`, answer: `answer ${i + 1}` }));
    await ask(e, "next", { thread });
    const m = bodies(e)[0].messages;
    assert.equal(m.length, 1 + 8 + 1);
    assert.equal(m[1].content, "question 3");
    assert.equal(m[8].content, "answer 6");
    await ask(e, "alone", { thread: [] });
    assert.equal(bodies(e)[1].messages.length, 2);
  });
});
