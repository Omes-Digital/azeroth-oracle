// In-game checklist item 5 (contract 13): rerun the benchmark comparison on a real scan. Run from the repository root:
//   node companion/scripts/benchmark.ts [--realm-key <Realm-Faction>] [--profession Blacksmithing] [--wow-dir <folder>]
// Reads `AzerothOracleDB.prices` from the SavedVariables under the game folder (config `wowDir`, `ORACLE_WOW_DIR`, or
// `--wow-dir`), asks the Lua host's `benchmark` op to solve the free and the forced plan on that price book, and prints
// the realm key, the price book's age, and for each plan the gold, the expected crafts and `exact`.
// Exit 0 done, 1 error (including a host error: this never pretends a plan was solved), 2 no price book found.

import { loadConfig } from "../src/config.ts";
import { HostError, benchmark } from "../src/lua.ts";
import type { BenchmarkSide } from "../src/lua.ts";
import { savedVariablesFiles } from "../src/platform.ts";
import { mergeEntries, readEntries } from "../src/savedvars.ts";
import type { Entries } from "../src/savedvars.ts";

/** Copper as "12g 34s 56c" (the addon's `Util.money` style). */
export function formatMoney(copper: unknown): string {
  if (typeof copper !== "number" || !Number.isFinite(copper)) return "unknown";
  const c = Math.round(copper);
  const sign = c < 0 ? "-" : "";
  const a = Math.abs(c);
  const g = Math.floor(a / 10000);
  const s = Math.floor((a % 10000) / 100);
  return `${sign}${g}g ${s}s ${a % 100}c`;
}

function arg(argv: string[], name: string): string | undefined {
  const i = argv.indexOf(name);
  return i >= 0 && i + 1 < argv.length ? argv[i + 1] : undefined;
}

function ageText(sec: number): string {
  if (sec < 120) return `${Math.max(0, Math.round(sec))} seconds`;
  if (sec < 7200) return `${Math.round(sec / 60)} minutes`;
  if (sec < 172800) return `${Math.round(sec / 3600)} hours`;
  return `${Math.round(sec / 86400)} days`;
}

const side = (label: string, s: BenchmarkSide): string =>
  `${label}: ${s.feasible === false ? "not feasible" : `${formatMoney(s.gold)}, ${s.crafts} expected crafts, exact: ${s.exact === true}`}`;

async function main(): Promise<number> {
  const argv = process.argv.slice(2);
  const cfg = loadConfig();
  const wowDir = arg(argv, "--wow-dir") ?? cfg.wowDir;
  const profession = arg(argv, "--profession") ?? "Blacksmithing";
  if (!wowDir) {
    console.log("No game folder is set. Pass --wow-dir <folder>, set ORACLE_WOW_DIR, or choose it on the helper page.");
    return 2;
  }
  const lists: Entries[] = [];
  for (const file of savedVariablesFiles(wowDir)) {
    try {
      lists.push(readEntries(file, { log: () => {} }));
    } catch {
      // an unreadable file (a write in progress) is skipped
    }
  }
  const entries = mergeEntries(lists);
  const keys = Object.keys(entries.prices).sort();
  if (keys.length === 0) {
    console.log("No price book found in SavedVariables. Scan the auction house in the game, then /reload or log out, and run this again.");
    return 2;
  }
  const wanted = arg(argv, "--realm-key");
  let key: string;
  if (wanted !== undefined) {
    if (!keys.includes(wanted)) {
      console.log(`No price book for the realm key ${wanted}. Found: ${keys.join(", ")}.`);
      return 2;
    }
    key = wanted;
  } else if (keys.length === 1) {
    key = keys[0];
  } else {
    console.log(`More than one price book was found. Rerun with --realm-key <key>. Found: ${keys.join(", ")}.`);
    return 1;
  }
  const book = entries.prices[key];
  const now = Math.floor(Date.now() / 1000);
  console.log(`Realm key: ${key}`);
  console.log(`Price book age: ${ageText(now - book.at)} (built ${new Date(book.at * 1000).toISOString()})`);
  try {
    const r = await benchmark(profession, book.payload, now, { luajit: cfg.luajit });
    console.log(`Profession: ${profession}`);
    console.log(side("Free plan", r.free));
    console.log(side("Forced benchmark plan", r.forced));
    return 0;
  } catch (e) {
    if (e instanceof HostError) {
      console.log(`The Lua host could not run the benchmark (${e.code}): ${e.message}`);
      return 1;
    }
    console.log(`The benchmark failed: ${(e as Error).message}`);
    return 1;
  }
}

if (import.meta.main) process.exitCode = await main();
