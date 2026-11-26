// The price file for the game (contract 12.9, game side 9.9): `<game folder>/Interface/AddOns/AzerothOracle/
// PublicPrices.lua`, so the addon has TradeSkillMaster's public prices without the TSM addon. It is written from a
// fixed template. The only variable parts are digits, the separators `,` and `;` inside quoted strings, and the
// enumerated region and realm words; every line is checked against a strict pattern before anything touches the
// disk, so nothing received can become Lua code.
//
// Three more rules of 12.9 live here. The file is not written into an addon folder that lies inside a git working
// tree (a linked folder of a developer's checkout), so TradeSkillMaster's data cannot reach a commit. A part holds at
// most 20,000 items. And the file in the game folder is compared whole with what would be written, so a cut or
// hand-edited file is written again.
//
// Shape: per faction and for the region file a table `{ at, n, first, rows }`. `rows[i]` is one string of up to
// `ROWS_PER_STRING` rows, `;id,v,v,v,v;id,...;`, sorted by id, an empty field meaning "no value"; `first[i]` is the
// first id in `rows[i]`. The game finds an item with a binary search over `first` and one plain `string.find`, so
// it never builds a table per item. The strings are set inside small functions (as AzerothOracle_Data/Items.lua
// does), so no function comes near the limit on constants of Lua 5.1 or LuaJIT.

import * as fs from "node:fs";
import * as path from "node:path";
import { writeAddonFile } from "./inbox.ts";
import { checkWowDir, inGitWorkTree, platformInfo } from "./platform.ts";
import type { PlatformInfo } from "./platform.ts";
import { TSM_FACTIONS, TSM_LIMITS, TSM_REALMS, TSM_REGIONS } from "./tsmdata.ts";
import type { RealmData, RegionData, TsmData } from "./tsmdata.ts";

export const PRICE_FILE = "PublicPrices.lua";
export const ROWS_PER_STRING = 128;
export const STRINGS_PER_FUNCTION = 32;
/** A part of the file holds at most this many items; the game's reader is measured up to here (9.9). */
export const MAX_PART_ROWS = TSM_LIMITS.maxGameRows;

/** What the page says while the addon folder lies inside a git checkout. */
export const GIT_TREE_NOTE =
  "The prices are not written into the game folder, because the AzerothOracle addon folder there lies inside a git checkout. Copy the addon into the game folder instead of linking it, and the helper writes them.";
const PART_NAME: Record<string, string> = { Horde: "the Horde file", Alliance: "the Alliance file", Region: "the region file" };
/** What the page says when a part has more items than the game's copy may hold. */
export const tooLargeNote = (table: string): string =>
  `The prices are not written into the game folder: ${PART_NAME[table] ?? "a file"} has more than 20,000 items, more than the game's copy may hold.`;

const LINE_1 = "local _, ns = ...";
const LINE_2 = "-- Written by the Azeroth Oracle helper. Data only. Pricing data from TradeSkillMaster (tradeskillmaster.com).";
const LINE_4 = "ns.publicPrices = P";
const OPEN = ";(function(f, r)";
const TABLES = ["Horde", "Alliance", "Region"] as const;
type TableName = (typeof TABLES)[number];

const META_PATTERN = new RegExp(
  `^local P = \\{ v = 1, region = "(${TSM_REGIONS.join("|")})", realm = "(${TSM_REALMS.join("|")})", horde = [0-9]{1,12}, alliance = [0-9]{1,12}, regionAt = [0-9]{1,12} \\}$`,
);
const TABLE_PATTERN = /^P\.(Horde|Alliance|Region) = \{ at = [0-9]{1,12}, n = [0-9]{1,6}, first = \{\}, rows = \{\} \}$/;
const FIRST_PATTERN = /^f\[[0-9]{1,6}\]=[0-9]{1,10}$/;
const ROWS_PATTERN = /^r\[[0-9]{1,6}\]="[0-9,;]{1,30000}"$/;
const CLOSE_PATTERN = /^end\)\(P\.(Horde|Alliance|Region)\.first, P\.\1\.rows\)$/;

/** The shipped stub (9.9): exactly two lines, LF, final newline. */
export function priceStubText(): string {
  return "local _, ns = ...\nns.publicPrices = { v = 1 }\n";
}

export interface PriceFileInput {
  region: string;
  realm: string;
  horde: RealmData | null;
  alliance: RealmData | null;
  regionData: RegionData | null;
}

function digits(n: unknown, what: string): string {
  if (typeof n !== "number" || !Number.isSafeInteger(n) || n < 0) throw new Error(`price file: ${what} is not a whole number`);
  return String(n);
}

/** A value field: empty for "no value" (`empty`), else its digits. */
function field(n: unknown, empty: number, what: string): string {
  return n === empty ? "" : digits(n, what);
}

/** The line that says what the file holds: the region, the realm type and the date of each part (0: not held). */
export function metaLine(input: PriceFileInput): string {
  if (!TSM_REGIONS.includes(input.region)) throw new Error("price file: unknown region");
  if (!TSM_REALMS.includes(input.realm)) throw new Error("price file: unknown realm type");
  const at = (d: RealmData | RegionData | null): string => digits(d ? d.updatedAt : 0, "updatedAt");
  const line = `local P = { v = 1, region = "${input.region}", realm = "${input.realm}", horde = ${at(input.horde)}, alliance = ${at(input.alliance)}, regionAt = ${at(input.regionData)} }`;
  if (!META_PATTERN.test(line)) throw new Error("price file: the header does not fit its pattern");
  return line;
}

function tableLines(name: TableName, updatedAt: number, rows: string[], ids: number[], out: string[]): void {
  if (rows.length > MAX_PART_ROWS) throw new Error(`price file: more than ${MAX_PART_ROWS} rows in a part`);
  out.push(`P.${name} = { at = ${digits(updatedAt, "updatedAt")}, n = ${digits(rows.length, "count")}, first = {}, rows = {} }`);
  let index = 0;
  for (let i = 0; i < rows.length; ) {
    out.push(OPEN);
    for (let k = 0; k < STRINGS_PER_FUNCTION && i < rows.length; k++) {
      const end = Math.min(rows.length, i + ROWS_PER_STRING);
      index++;
      out.push(`f[${index}]=${digits(ids[i], "id")}`);
      out.push(`r[${index}]=";${rows.slice(i, end).join(";")};"`);
      i = end;
    }
    out.push(`end)(P.${name}.first, P.${name}.rows)`);
  }
}

function sortedIds(items: number[][]): number[] {
  let prev = 0;
  return items.map((row) => {
    const id = row[0];
    if (typeof id !== "number" || !Number.isSafeInteger(id) || id <= prev) throw new Error("price file: the items are not sorted by id");
    prev = id;
    return id;
  });
}

/** Throws unless every line of `text` is one of the template's lines. */
export function checkPriceFileText(text: string): void {
  if (!text.endsWith("\n")) throw new Error("price file: no final newline");
  const lines = text.slice(0, -1).split("\n");
  if (lines[0] !== LINE_1 || lines[1] !== LINE_2 || !META_PATTERN.test(lines[2] ?? "") || lines[3] !== LINE_4) throw new Error("price file: the head does not fit the template");
  for (let i = 4; i < lines.length; i++) {
    const l = lines[i];
    if (l === OPEN || FIRST_PATTERN.test(l) || ROWS_PATTERN.test(l) || TABLE_PATTERN.test(l) || CLOSE_PATTERN.test(l)) continue;
    throw new Error(`price file: line ${i + 1} does not fit the template`);
  }
}

/** The whole file. Throws when any variable part breaks its pattern. */
export function priceFileText(input: PriceFileInput): string {
  const out: string[] = [LINE_1, LINE_2, metaLine(input), LINE_4];
  for (const [name, data] of [["Horde", input.horde], ["Alliance", input.alliance]] as const) {
    if (!data) continue;
    const ids = sortedIds(data.items);
    const rows = data.items.map((r) => {
      if (r.length !== 5) throw new Error("price file: a realm row does not have five numbers");
      return `${digits(r[0], "id")},${field(r[1], 0, "price")},${field(r[2], 0, "price")},${field(r[3], 0, "price")},${field(r[4], 0, "price")}`;
    });
    tableLines(name, data.updatedAt, rows, ids, out);
  }
  if (input.regionData) {
    const data = input.regionData;
    const ids = sortedIds(data.items);
    const rows = data.items.map((r) => {
      if (r.length !== 6) throw new Error("price file: a region row does not have six numbers");
      return `${digits(r[0], "id")},${field(r[1], 0, "price")},${field(r[2], 0, "price")},${field(r[3], 0, "price")},${field(r[4], -1, "sale rate")},${field(r[5], -1, "sold a day")}`;
    });
    tableLines("Region", data.updatedAt, rows, ids, out);
  }
  const text = out.join("\n") + "\n";
  checkPriceFileText(text);
  return text;
}

export interface PriceFileDeps {
  /** `priceFileInGitTree`: the developer's override from the settings file (12.3). */
  cfg: { wowDir: string | null; priceFileInGitTree?: boolean };
  tsm: TsmData;
  platform?: PlatformInfo;
  log?: (reason: string) => void;
}

export type SyncResult = "written" | "current" | "stub" | "nothing" | "no_folder" | "git_tree" | "too_large" | "failed";

/** The first lines of the file in the addon folder, or null when there is none. */
function headOf(file: string): string[] | null {
  let fd: number | null = null;
  try {
    fd = fs.openSync(file, "r");
    const buf = Buffer.alloc(600);
    const n = fs.readSync(fd, buf, 0, buf.length, 0);
    return buf.subarray(0, n).toString("utf8").split("\n");
  } catch {
    return null;
  } finally {
    if (fd !== null) fs.closeSync(fd);
  }
}

/** True when the file there has exactly the bytes of `text`: its length first, then every byte. */
function holds(file: string, text: string): boolean {
  try {
    const want = Buffer.from(text, "utf8");
    if (fs.statSync(file).size !== want.length) return false;
    return fs.readFileSync(file).equals(want);
  } catch {
    return false;
  }
}

function addonDirOf(deps: PriceFileDeps): string | null {
  try {
    const c = deps.cfg.wowDir ? checkWowDir(deps.cfg.wowDir, deps.platform ?? platformInfo()) : null;
    return c && c.ok ? c.addonDir : null;
  } catch {
    return null;
  }
}

/**
 * What would be written: the parts held for `factions` (`horde`, `alliance`; left out: both), and the region part
 * when a faction is among them. A faction whose file is no longer fetched so loses its part. Null with the feature
 * off.
 */
function inputOf(deps: PriceFileDeps, factions?: readonly string[]): PriceFileInput | null {
  const horde = deps.tsm.filesFor("Horde");
  const alliance = deps.tsm.filesFor("Alliance");
  if (!horde || !alliance) return null;
  const want = (f: string): boolean => (factions ?? TSM_FACTIONS).includes(f);
  return {
    region: horde.region,
    realm: horde.realm,
    horde: want("horde") ? horde.realmData : null,
    alliance: want("alliance") ? alliance.realmData : null,
    regionData: want("horde") || want("alliance") ? horde.regionData : null,
  };
}

/** The first part with more rows than the game's copy may hold, or null. */
function tooLarge(input: PriceFileInput): TableName | null {
  if (input.horde && input.horde.items.length > MAX_PART_ROWS) return "Horde";
  if (input.alliance && input.alliance.items.length > MAX_PART_ROWS) return "Alliance";
  if (input.regionData && input.regionData.items.length > MAX_PART_ROWS) return "Region";
  return null;
}

/**
 * Why the game's copy of the prices is not written although the feature is on and the game folder is known, in one
 * plain text for the page, or null when nothing stands in the way. Reads only; `syncPriceFile` follows the same rules.
 */
export function priceFileNote(deps: PriceFileDeps, factions?: readonly string[]): string | null {
  try {
    if (!deps.tsm.enabled()) return null;
    const addonDir = addonDirOf(deps);
    if (!addonDir) return null;
    if (deps.cfg.priceFileInGitTree !== true && inGitWorkTree(addonDir)) return GIT_TREE_NOTE;
    const input = inputOf(deps, factions);
    const big = input ? tooLarge(input) : null;
    return big ? tooLargeNote(big) : null;
  } catch {
    return null;
  }
}

/**
 * Brings `PublicPrices.lua` in step with the data held. Only with a game folder that passes `checkWowDir` and an
 * existing addon folder.
 * - Feature on: the file is written when the one there is not, byte for byte, what the data gives (a new file from
 *   TradeSkillMaster, another region or realm type, a faction no longer fetched (`factions`), the stub an addon
 *   update put back, a file cut short or edited by hand), and left alone when it is.
 * - Feature off, or on with no part to write: a file the helper wrote goes back to the stub. Any other file is left
 *   alone.
 * - The addon folder inside a git working tree (`git_tree`): no price is written, and a file the helper wrote there
 *   earlier goes back to the stub, unless the settings file says `priceFileInGitTree`.
 * - A part of more than 20,000 items (`too_large`): nothing is written and the file there stays.
 */
export async function syncPriceFile(deps: PriceFileDeps, opts: { factions?: readonly string[] } = {}): Promise<SyncResult> {
  const log = deps.log ?? ((r: string) => process.stderr.write(`price file: ${r}\n`));
  const addonDir = addonDirOf(deps);
  if (!addonDir) return "no_folder";
  const file = path.join(addonDir, PRICE_FILE);
  const head = headOf(file);
  const mine = head !== null && head[1] === LINE_2;
  /** The helper's own file goes: the stub is the text the addon ships. */
  const clear = async (otherwise: SyncResult): Promise<SyncResult> => {
    if (!mine) return otherwise;
    await writeAddonFile(addonDir, PRICE_FILE, priceStubText());
    return "stub";
  };
  try {
    if (!deps.tsm.enabled()) return await clear("nothing");
    if (deps.cfg.priceFileInGitTree !== true && inGitWorkTree(addonDir)) {
      await clear("git_tree");
      return "git_tree";
    }
    const input = inputOf(deps, opts.factions);
    if (!input || (!input.horde && !input.alliance && !input.regionData)) return await clear("nothing");
    if (tooLarge(input)) return "too_large";
    const text = priceFileText(input);
    if (holds(file, text)) return "current";
    await writeAddonFile(addonDir, PRICE_FILE, text);
    return "written";
  } catch (e) {
    log(`not written: ${(e as NodeJS.ErrnoException).code ?? (e as Error).message}`);
    return "failed";
  }
}
