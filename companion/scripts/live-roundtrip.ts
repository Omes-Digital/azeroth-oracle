// Acceptance check 6, live part (contract 13): one real tool-use round trip through OpenRouter with the configured
// answer model, web search off, on the fixture snapshot. Run from the repository root:
//   node companion/scripts/live-roundtrip.ts
// Exit 0 only when at least one tool call ran through the LuaJIT host, a later request carried that tool result, a
// cost was recorded in the ledger and the final AO1.cards decodes and validates. Exit 1 otherwise, 3 (NOT RUN) when no
// key is found in the environment, `.env` or the user config. The key is never printed. A host call that failed does
// not count: only a successful LuaJIT result carried back in a later request makes the round trip (`roundTripFailures`).

import * as fs from "node:fs";
import * as path from "node:path";
import { answer, createAgentDeps } from "../src/agent.ts";
import { decode } from "../src/codec.ts";
import { loadConfig, loadKey } from "../src/config.ts";
import { makeKeyScrubber } from "../src/redact.ts";
import { runTool } from "../src/lua.ts";
import { SpendError } from "../src/ledger.ts";
import { ProviderError } from "../src/http.ts";
import type { LedgerRow } from "../src/ledger.ts";

const RERUN = "OPENROUTER_API_KEY=<your key> node companion/scripts/live-roundtrip.ts";
const QUESTION =
  "Use the profession_plan tool to plan Blacksmithing from my current skill to 150, then summarize the plan in one card.";

const isObj = (v: unknown): v is Record<string, unknown> => v !== null && typeof v === "object" && !Array.isArray(v);

/** True when the content of a `tool` message is a successful host result: `{card, data?}`, possibly cut with a note. */
function isHostResult(content: unknown): boolean {
  if (typeof content !== "string") return false;
  try {
    const j = JSON.parse(content) as unknown;
    return isObj(j) && isObj(j.card) && !("error" in j);
  } catch {
    return content.startsWith('{"card":{'); // cut to toolResultMaxChars: still a host result, never an error
  }
}

/**
 * True when some request body carries a `tool` message answering an earlier assistant `tool_calls` entry for one of
 * `hostTools` (tools that returned a result through the LuaJIT host), and that message holds the result, not an error.
 */
export function toolResultCarried(requestBodies: string[], hostTools: ReadonlySet<string>): boolean {
  for (const b of requestBodies) {
    let messages: unknown;
    try {
      messages = (JSON.parse(b) as { messages?: unknown }).messages;
    } catch {
      continue;
    }
    if (!Array.isArray(messages)) continue;
    const hostCallIds = new Set<string>();
    for (const m of messages) {
      if (!isObj(m)) continue;
      if (m.role === "assistant" && Array.isArray(m.tool_calls)) {
        for (const c of m.tool_calls) {
          const fn = isObj(c) && isObj(c.function) ? c.function : null;
          if (isObj(c) && typeof c.id === "string" && fn && typeof fn.name === "string" && hostTools.has(fn.name)) hostCallIds.add(c.id);
        }
      } else if (m.role === "tool" && typeof m.tool_call_id === "string" && hostCallIds.has(m.tool_call_id) && isHostResult(m.content)) {
        return true;
      }
    }
  }
  return false;
}

/** Wraps a host `runTool` so that `results` gets the tool name only after the host returned a result. */
export function recordingRunTool<A extends unknown[], R>(run: (name: string, ...rest: A) => Promise<R>, results: string[]): (name: string, ...rest: A) => Promise<R> {
  return async (name, ...rest) => {
    const result = await run(name, ...rest);
    results.push(name);
    return result;
  };
}

export interface RoundTripEvidence {
  /** Names of the tool calls that returned a result through the LuaJIT host (failed calls are not here). */
  hostResults: string[];
  /** Every chat request body sent, in order. */
  requestBodies: string[];
  /** `answer(...).toolsCalled`: tools that ran successfully. */
  toolsCalled: string[];
  /** Ledger rows added by this run. */
  rowsAdded: LedgerRow[];
  /** The final `AO1.cards` text. */
  cardsText: string;
}

/** The reasons check 6 fails; empty means PASS. */
export function roundTripFailures(ev: RoundTripEvidence): string[] {
  const failures: string[] = [];
  if (ev.hostResults.length < 1 || ev.toolsCalled.length < 1) failures.push("no tool call produced a result through the LuaJIT host");
  else if (!toolResultCarried(ev.requestBodies, new Set(ev.hostResults))) failures.push("no later request carried a tool result from the LuaJIT host");
  if (ev.rowsAdded.length < 1 || !ev.rowsAdded.every((row) => typeof row.costUsd === "number" && Number.isFinite(row.costUsd))) failures.push("no cost was recorded in the ledger");
  try {
    decode(ev.cardsText, "cards");
  } catch (e) {
    failures.push(`the final AO1.cards does not decode: ${(e as Error).message}`);
  }
  return failures;
}

async function main(): Promise<number> {
  const cfg = loadConfig();
  const found = loadKey(cfg);
  if (!found.key) {
    console.log("NOT RUN: no OpenRouter key was found in the environment (OPENROUTER_API_KEY), in .env or in the user config.");
    console.log(`Rerun with: ${RERUN}`);
    console.log(`(or paste the key on the helper page, or put it in ${path.join(cfg.repoRoot, ".env")})`);
    return 3;
  }

  const snapshotFile = path.join(cfg.repoRoot, "tests", "fixtures", "snapshot-synthetic.json");
  let snapshot: unknown;
  try {
    snapshot = JSON.parse(fs.readFileSync(snapshotFile, "utf8"));
  } catch (e) {
    console.log(`FAIL: cannot read the fixture snapshot tests/fixtures/snapshot-synthetic.json (${(e as NodeJS.ErrnoException).code ?? "invalid JSON"}).`);
    console.log("It is added by another branch; merge it and run this from the repository root.");
    return 1;
  }

  cfg.webSearch = false;
  const requestBodies: string[] = [];
  const hostResults: string[] = [];
  const realFetch: typeof fetch = (u, init) => fetch(u, init);
  const deps = await createAgentDeps(cfg, {
    fetch: async (url, init) => {
      if (typeof init?.body === "string") requestBodies.push(init.body);
      return realFetch(url, init);
    },
    tools: {
      host: { luajit: cfg.luajit },
      runTool: recordingRunTool((name, args, ctx) => runTool(name, args, ctx, { luajit: cfg.luajit }), hostResults),
    },
  });
  const before = deps.ledger.rows().length;

  const r = await answer({ question: QUESTION, snapshot }, deps);

  const rowsAdded = deps.ledger.rows().slice(before);
  const recorded = rowsAdded.length;
  const failures = roundTripFailures({ hostResults, requestBodies, toolsCalled: r.toolsCalled, rowsAdded, cardsText: r.text });
  const notes: string[] = [];
  const first = (r.payload.cards as Array<{ warnings?: string[] }>)[0];
  if (first?.warnings?.some((w) => w.includes("did not return valid cards"))) notes.push("note: the model's last message was not valid cards, the companion made a text card from it");

  console.log(`model: ${r.model}`);
  console.log(`tools called: ${r.toolsCalled.length ? r.toolsCalled.join(", ") : "(none)"}`);
  console.log(`requests: ${r.rounds}, ledger rows added: ${recorded}`);
  console.log(`cost: ${r.costUsd.toFixed(6)} USD, ${r.costEur.toFixed(6)} EUR, costSource: ${r.costSources.join(", ")}${r.estimated ? " (estimated)" : ""}`);
  for (const n of notes) console.log(n);
  if (failures.length > 0) {
    console.log("FAIL:");
    for (const f of failures) console.log(`  - ${f}`);
    return 1;
  }
  console.log("PASS");
  return 0;

}

if (import.meta.main) main().then(
  (code) => process.exit(code),
  (e: unknown) => {
    let msg = (e as Error)?.message ?? String(e);
    try {
      const key = loadKey(loadConfig()).key;
      msg = makeKeyScrubber(key)(msg);
    } catch {
      // keep the message
    }
    const kind = e instanceof SpendError || e instanceof ProviderError ? `${(e as { code: string }).code}: ` : "";
    console.log(`FAIL: ${kind}${msg}`);
    process.exit(1);
  },
);
