// The price file for the game (contract 12.9, 9.9): the fixed template, its guards, when it is written, and the
// limits at 20,000 items a faction. Every number here is made up; nothing comes from a real price file.

import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import * as fs from "node:fs";
import * as path from "node:path";
import { loadConfig } from "../src/config.ts";
import { inGitWorkTree } from "../src/platform.ts";
import { PriceFeed } from "../src/pricefeed.ts";
import { checkPriceFileText, GIT_TREE_NOTE, MAX_PART_ROWS, metaLine, priceFileNote, priceFileText, priceStubText, ROWS_PER_STRING, STRINGS_PER_FUNCTION, syncPriceFile, tooLargeNote } from "../src/pricefile.ts";
import type { PriceFileInput } from "../src/pricefile.ts";
import { makeRedactor } from "../src/redact.ts";
import { loadUserConfig, saveUserConfig } from "../src/settings.ts";
import { mergePublic, REALM_HEADER, REGION_HEADER, TsmData } from "../src/tsmdata.ts";
import type { RealmData, RegionData } from "../src/tsmdata.ts";
import { repoRoot, rmrf, tmpDir, walk } from "./support.ts";

const NOW = 1795392000;
const AT = NOW - 7200;
const realm = (items: number[][], updatedAt = AT): RealmData => ({ v: 1, kind: "realm", updatedAt, bad: 0, items });
const region = (items: number[][], updatedAt = AT - 80000): RegionData => ({ v: 1, kind: "region", updatedAt, bad: 0, rates: true, items });
const SMALL: PriceFileInput = {
  region: "eu",
  realm: "roleplay-pvp",
  horde: realm([[774, 0, 0, 0, 0], [2589, 40, 0, 35, 45], [2840, 1000, 900, 980, 950]]),
  alliance: null,
  regionData: region([[2589, 50, 0, 0, 0, 0], [2840, 1100, 1050, 950, 412, 8200500], [9999, 400, 0, 380, -1, -1]]),
};

// The one test that reads the price file of this checkout: what is committed is the stub, exactly its two lines.
// (In a checkout the game is played from, with the developer's override on, the helper writes that file and this
// test says so; README, "For developers".)
test("the stub is exactly two lines", () => {
  assert.equal(priceStubText(), "local _, ns = ...\nns.publicPrices = { v = 1 }\n");
  assert.equal(fs.readFileSync(path.join(repoRoot, "AzerothOracle", "PublicPrices.lua"), "utf8"), priceStubText());
});

test("the file is the fixed template: digits, commas and semicolons in quoted strings, and the enumerated words", () => {
  assert.equal(
    priceFileText(SMALL),
    [
      "local _, ns = ...",
      "-- Written by the Azeroth Oracle helper. Data only. Pricing data from TradeSkillMaster (tradeskillmaster.com).",
      `local P = { v = 1, region = "eu", realm = "roleplay-pvp", horde = ${AT}, alliance = 0, regionAt = ${AT - 80000} }`,
      "ns.publicPrices = P",
      `P.Horde = { at = ${AT}, n = 3, first = {}, rows = {} }`,
      ";(function(f, r)",
      "f[1]=774",
      'r[1]=";774,,,,;2589,40,,35,45;2840,1000,900,980,950;"',
      "end)(P.Horde.first, P.Horde.rows)",
      `P.Region = { at = ${AT - 80000}, n = 3, first = {}, rows = {} }`,
      ";(function(f, r)",
      "f[1]=2589",
      'r[1]=";2589,50,,,0,0;2840,1100,1050,950,412,8200500;9999,400,,380,,;"',
      "end)(P.Region.first, P.Region.rows)",
      "",
    ].join("\n"),
  );
});

test("anything that is not a whole number, a known word or sorted ids is refused before a file exists", () => {
  const bad: Array<[string, PriceFileInput]> = [
    ["region word", { ...SMALL, region: 'eu" } os.exit() --' }],
    ["region case", { ...SMALL, region: "EU" }],
    ["realm word", { ...SMALL, realm: "hardcore" }],
    ["realm code", { ...SMALL, realm: 'normal"\nos.execute("x")' }],
    ["fraction", { ...SMALL, horde: realm([[5, 1.5, 0, 0, 0]]) }],
    ["negative", { ...SMALL, horde: realm([[5, -1, 0, 0, 0]]) }],
    ["NaN", { ...SMALL, horde: realm([[5, NaN, 0, 0, 0]]) }],
    ["Infinity", { ...SMALL, horde: realm([[5, Infinity, 0, 0, 0]]) }],
    ["text", { ...SMALL, horde: realm([[5, '1";os.exit()--' as unknown as number, 0, 0, 0]]) }],
    ["text id", { ...SMALL, horde: realm([['5]]' as unknown as number, 1, 0, 0, 0]]) }],
    ["unsorted", { ...SMALL, horde: realm([[6, 1, 0, 0, 0], [5, 1, 0, 0, 0]]) }],
    ["duplicate", { ...SMALL, horde: realm([[5, 1, 0, 0, 0], [5, 1, 0, 0, 0]]) }],
    ["row width", { ...SMALL, horde: realm([[5, 1, 0, 0]]) }],
    ["region width", { ...SMALL, regionData: region([[5, 1, 0, 0, 0]]) }],
    ["updatedAt", { ...SMALL, horde: realm([[5, 1, 0, 0, 0]], -5) }],
    ["updatedAt text", { ...SMALL, horde: realm([[5, 1, 0, 0, 0]], "0 } os.exit() --" as unknown as number) }],
    ["region rate -2", { ...SMALL, regionData: region([[5, 1, 0, 0, -2, 0]]) }],
  ];
  for (const [what, input] of bad) assert.throws(() => priceFileText(input), /price file/, what);
});

test("the line check refuses any line that is not the template's", () => {
  const good = priceFileText(SMALL);
  checkPriceFileText(good);
  for (const [from, to] of [
    ['r[1]=";774,,,,;', 'r[1]=";774,,,,";os.exit();x=";'],
    ["f[1]=774", "f[1]=774 os.exit()"],
    ["ns.publicPrices = P", "ns.publicPrices = P; os.exit()"],
    [";(function(f, r)", ";(function(f, r) os.exit()"],
    ["end)(P.Horde.first, P.Horde.rows)", "end)(P.Horde.first, P.Region.rows)"],
    ["end)(P.Horde.first, P.Horde.rows)", "end)(P.Horde.first, P.Horde.rows)\nos.exit()"],
    ['region = "eu"', 'region = "xx"'],
    ["Data only.", "Data only.\nos.exit()"],
  ] as const) {
    assert.ok(good.includes(from), from);
    assert.throws(() => checkPriceFileText(good.replace(from, to)), /price file/, to);
  }
  assert.throws(() => checkPriceFileText(good.slice(0, -1)), /final newline/);
});

// ---------------------------------------------------------------------------------------------
// when it is written

const STAMP = "2026-11-22T22:00:00Z";
const csv = (header: readonly string[], rows: string[]): Response =>
  new Response([header.join(","), ...rows].join("\n") + "\n", { status: 200, headers: { etag: '"e1"' } });

function world(o: { noAddon?: boolean; linkedInto?: string } = {}) {
  // the real path: on macOS the temporary folder is itself behind a link
  const dir = fs.realpathSync(tmpDir("oracle-pricefile-"));
  const wow = path.join(dir, "wow");
  const addonDir = path.join(wow, "Interface", "AddOns", "AzerothOracle");
  fs.mkdirSync(path.join(wow, "WTF", "Account", "WOWACC77", "SavedVariables"), { recursive: true });
  if (o.linkedInto !== undefined) {
    // the addon folder of the game is a link to the folder of a checkout, as a developer sets it up
    const real = path.join(dir, o.linkedInto, "AzerothOracle");
    fs.mkdirSync(real, { recursive: true });
    fs.writeFileSync(path.join(real, "PublicPrices.lua"), priceStubText());
    fs.mkdirSync(path.dirname(addonDir), { recursive: true });
    fs.symlinkSync(real, addonDir);
  } else if (!o.noAddon) {
    fs.mkdirSync(addonDir, { recursive: true });
    fs.writeFileSync(path.join(addonDir, "PublicPrices.lua"), priceStubText());
  }
  const cfg = { dataDir: path.join(dir, "data"), tsmRegion: "eu", tsmRealm: "normal", wowDir: wow as string | null, priceFileInGitTree: false };
  const clock = { sec: NOW };
  const reply = { rows: [`2840,Copper Bar,1000,900,980,950,${STAMP}`] };
  const logs: string[] = [];
  const tsm = new TsmData({
    cfg,
    redact: makeRedactor({ accounts: [], home: "/Users/testuser", wowDir: wow, key: null, platform: process.platform }),
    now: () => clock.sec * 1000,
    fetch: async (url) => (url.includes("/region/") ? csv(REGION_HEADER, [`2840,Copper Bar,1100,1050,950,0.4,12.5,${STAMP}`]) : csv(REALM_HEADER, reply.rows)),
  });
  const platform = { platform: process.platform, env: {}, homedir: dir };
  const sync = (opts?: { factions?: readonly string[] }) => syncPriceFile({ cfg, tsm, platform, log: (r) => logs.push(r) }, opts);
  const note = (factions?: readonly string[]) => priceFileNote({ cfg, tsm, platform }, factions);
  return { dir, wow, addonDir, file: path.join(addonDir, "PublicPrices.lua"), cfg, clock, reply, tsm, platform, sync, note, logs, close: () => rmrf(dir) };
}

test("written after new data, left alone while it is current, written again when the data moves on", async () => {
  const w = world();
  try {
    assert.equal(await w.sync(), "nothing", "no data yet: the stub stays");
    assert.equal(fs.readFileSync(w.file, "utf8"), priceStubText());
    await w.tsm.refresh(["horde"]);
    assert.equal(await w.sync(), "written");
    const first = fs.readFileSync(w.file, "utf8");
    checkPriceFileText(first);
    assert.match(first, /P\.Horde = /);
    assert.match(first, /P\.Region = /);
    assert.ok(!first.includes("P.Alliance"), "only what the helper holds");
    assert.ok(!first.includes("Copper"), "no name from the file");
    const mtime = fs.statSync(w.file).mtimeMs;
    assert.equal(await w.sync(), "current");
    assert.equal(fs.statSync(w.file).mtimeMs, mtime, "not rewritten");
    // a newer file from TradeSkillMaster
    w.reply.rows = [`2840,Copper Bar,1000,880,980,950,2026-11-23T01:00:00Z`];
    w.clock.sec = NOW + 3 * 3600;
    await w.tsm.refresh(["horde"]);
    assert.equal(await w.sync(), "written");
    assert.match(fs.readFileSync(w.file, "utf8"), /;2840,1000,880,980,950;/);
    assert.deepEqual(walk(w.addonDir), ["PublicPrices.lua"], "no temporary file is left");
  } finally {
    w.close();
  }
});

test("a stub an addon update put back is repaired at the next start, and so is a file of another realm type", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde", "alliance"]);
    assert.equal(await w.sync(), "written");
    const good = fs.readFileSync(w.file, "utf8");
    assert.match(good, /P\.Alliance = /);
    fs.writeFileSync(w.file, priceStubText());
    assert.equal(await w.sync(), "written");
    assert.equal(fs.readFileSync(w.file, "utf8"), good);
    fs.rmSync(w.file);
    assert.equal(await w.sync(), "written");
    fs.writeFileSync(w.file, good.replace('realm = "normal"', 'realm = "pvp"'));
    assert.equal(await w.sync(), "written");
    assert.equal(fs.readFileSync(w.file, "utf8"), good);
  } finally {
    w.close();
  }
});

test("the same guards as the inbox writer: a checked game folder and an existing addon folder", async () => {
  const none = world({ noAddon: true });
  try {
    await none.tsm.refresh(["horde"]);
    assert.equal(await none.sync(), "no_folder");
    assert.equal(fs.existsSync(path.join(none.wow, "Interface")), false, "no folder is made");
    none.cfg.wowDir = null;
    assert.equal(await none.sync(), "no_folder");
    none.cfg.wowDir = path.join(none.dir, "not-a-game-folder");
    fs.mkdirSync(path.join(none.cfg.wowDir, "Interface", "AddOns", "AzerothOracle"), { recursive: true });
    assert.equal(await none.sync(), "no_folder", "no WTF/Account, so not a game folder");
    assert.deepEqual(walk(none.cfg.wowDir), []);
  } finally {
    none.close();
  }
});

test("off: no price is written, and a file the helper wrote goes back to the stub at the next look, whoever turned it off", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde"]);
    await w.sync();
    const written = fs.readFileSync(w.file, "utf8");
    assert.match(written, /P\.Horde = /);
    // turned off in the settings file while the helper was not running: no page told it
    w.cfg.tsmRegion = "";
    assert.equal(await w.sync(), "stub");
    assert.equal(fs.readFileSync(w.file, "utf8"), priceStubText());
    const mtime = fs.statSync(w.file).mtimeMs;
    assert.equal(await w.sync(), "nothing", "the stub is not rewritten");
    assert.equal(fs.statSync(w.file).mtimeMs, mtime);
    // only the helper's own file: anything else there is left alone
    fs.writeFileSync(w.file, "-- something else\n");
    assert.equal(await w.sync(), "nothing");
    assert.equal(fs.readFileSync(w.file, "utf8"), "-- something else\n");
    fs.rmSync(w.file);
    assert.equal(await w.sync(), "nothing");
    assert.equal(fs.existsSync(w.file), false, "no file is made with the feature off");
  } finally {
    w.close();
  }
});

test("a file that was cut short or edited by hand is written again: it is compared whole, length first", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde"]);
    assert.equal(await w.sync(), "written");
    const good = fs.readFileSync(w.file, "utf8");
    const harms: Array<[string, string]> = [
      ["cut to six lines", good.split("\n").slice(0, 6).join("\n") + "\n"],
      ["cut in the middle of a line", good.slice(0, good.length - 40)],
      ["a price added", good.replace(";2840,", ";2840,9999999,")],
      ["a digit changed, the length the same", good.replace(";2840,1000,900,", ";2840,1000,901,")],
      ["a line added at the end", good + "os.exit()\n"],
      ["an empty file", ""],
    ];
    for (const [name, text] of harms) {
      assert.notEqual(text, good, name);
      fs.writeFileSync(w.file, text);
      assert.equal(await w.sync(), "written", name);
      assert.equal(fs.readFileSync(w.file, "utf8"), good, name);
      assert.equal(await w.sync(), "current", name);
    }
  } finally {
    w.close();
  }
});

test("a faction whose file is no longer fetched loses its part at the next write", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde", "alliance"]);
    assert.equal(await w.sync({ factions: ["horde", "alliance"] }), "written");
    const both = fs.readFileSync(w.file, "utf8");
    assert.match(both, /P\.Horde = /);
    assert.match(both, /P\.Alliance = /);
    // without a list the helper does not know yet which factions are played: every part held stays
    assert.equal(await w.sync(), "current");
    assert.equal(await w.sync({ factions: ["alliance"] }), "written");
    const one = fs.readFileSync(w.file, "utf8");
    checkPriceFileText(one);
    assert.ok(!one.includes("P.Horde"), "the Horde part is gone");
    assert.match(one, /^local P = \{ v = 1, region = "eu", realm = "normal", horde = 0, alliance = [1-9][0-9]*, regionAt = [1-9][0-9]* \}$/m);
    assert.match(one, /P\.Alliance = /);
    assert.match(one, /P\.Region = /);
    assert.equal(await w.sync({ factions: ["alliance"] }), "current");
    // no faction played any more: nothing to write, and the helper's file goes back to the stub
    assert.equal(await w.sync({ factions: [] }), "stub");
    assert.equal(fs.readFileSync(w.file, "utf8"), priceStubText());
    assert.equal(await w.sync({ factions: [] }), "nothing");
    // the data itself is kept: a faction played again has its part back without a download
    assert.equal(await w.sync({ factions: ["horde"] }), "written");
    assert.match(fs.readFileSync(w.file, "utf8"), /P\.Horde = /);
  } finally {
    w.close();
  }
});

test("the feed: a faction not played for 30 days is no longer fetched, and its part leaves the game's file", async () => {
  const w = world();
  try {
    const entries = { snapshots: { h: { savedAt: NOW, payload: { character: { faction: "Horde" } } }, a: { savedAt: NOW, payload: { character: { faction: "Alliance" } } } } };
    let known: typeof entries | null = null;
    const feed = new PriceFeed({ cfg: w.cfg, tsm: w.tsm, getEntries: () => known as never, platform: w.platform, now: () => w.clock.sec * 1000, log: () => {} });
    const meta = (): string => fs.readFileSync(w.file, "utf8").split("\n")[2];
    // before the game's saved data was read once: nothing fetched, nothing written
    assert.equal(await feed.run(), "nothing");
    known = entries;
    assert.equal(await feed.run(), "written");
    assert.match(meta(), /horde = [1-9][0-9]*, alliance = [1-9][0-9]*, regionAt = [1-9]/);
    // only the Alliance character is played from here on
    for (const day of [29, 30]) {
      w.clock.sec = NOW + day * 86400;
      entries.snapshots.a.savedAt = w.clock.sec;
      await feed.run();
      assert.match(meta(), /horde = [1-9]/, `day ${day}: still seen within 30 days`);
    }
    w.clock.sec = NOW + 31 * 86400;
    entries.snapshots.a.savedAt = w.clock.sec;
    assert.equal(await feed.run(), "written");
    assert.match(meta(), /horde = 0, alliance = [1-9][0-9]*, regionAt = [1-9]/);
    assert.ok(!fs.readFileSync(w.file, "utf8").includes("P.Horde"));
  } finally {
    w.close();
  }
});

test("the feed: with the feature off, a look at the start puts the stub back over prices the helper left", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde"]);
    await w.sync();
    assert.match(fs.readFileSync(w.file, "utf8"), /P\.Horde = /);
    // the helper stops; the choice is taken out of the settings file by hand; the helper starts
    w.cfg.tsmRegion = "";
    const feed = new PriceFeed({ cfg: w.cfg, tsm: w.tsm, getEntries: () => null, platform: w.platform, now: () => w.clock.sec * 1000, log: () => {} });
    feed.start();
    try {
      for (let i = 0; i < 200 && fs.readFileSync(w.file, "utf8") !== priceStubText(); i++) await new Promise((r) => setTimeout(r, 10));
      assert.equal(fs.readFileSync(w.file, "utf8"), priceStubText());
    } finally {
      feed.stop();
    }
  } finally {
    w.close();
  }
});

// ---------------------------------------------------------------------------------------------
// an addon folder inside a git checkout

test("inGitWorkTree: a .git entry, folder or file, in the folder or above it, by the real path", () => {
  const dir = fs.realpathSync(tmpDir("oracle-git-"));
  try {
    const plain = path.join(dir, "plain", "a", "b");
    fs.mkdirSync(plain, { recursive: true });
    assert.equal(inGitWorkTree(plain), false);
    assert.equal(inGitWorkTree(path.join(dir, "not-there")), false);
    const repo = path.join(dir, "repo");
    fs.mkdirSync(path.join(repo, ".git"), { recursive: true });
    fs.mkdirSync(path.join(repo, "x", "y"), { recursive: true });
    assert.equal(inGitWorkTree(repo), true);
    assert.equal(inGitWorkTree(path.join(repo, "x", "y")), true);
    // a linked working tree and a submodule have a file named .git
    const tree = path.join(dir, "tree");
    fs.mkdirSync(path.join(tree, "x"), { recursive: true });
    fs.writeFileSync(path.join(tree, ".git"), "gitdir: /somewhere/else\n");
    assert.equal(inGitWorkTree(path.join(tree, "x")), true);
    // a link from a plain folder into the checkout counts by where it leads
    fs.symlinkSync(path.join(repo, "x"), path.join(plain, "link"));
    assert.equal(inGitWorkTree(path.join(plain, "link")), true);
    assert.equal(inGitWorkTree(path.join(plain, "link", "y")), true);
  } finally {
    rmrf(dir);
  }
});

test("an addon folder linked into a git checkout gets no price: the file there stays the stub, and the page is told why", async () => {
  for (const kind of ["folder", "file"] as const) {
    const w = world({ linkedInto: "checkout" });
    try {
      const repo = path.join(w.dir, "checkout");
      if (kind === "folder") fs.mkdirSync(path.join(repo, ".git"));
      else fs.writeFileSync(path.join(repo, ".git"), "gitdir: /somewhere/else\n");
      const tracked = path.join(repo, "AzerothOracle", "PublicPrices.lua");
      await w.tsm.refresh(["horde"]);
      assert.equal(await w.sync(), "git_tree", kind);
      assert.equal(fs.readFileSync(tracked, "utf8"), priceStubText(), "the tracked file is untouched");
      assert.deepEqual(walk(path.join(repo, "AzerothOracle")), ["PublicPrices.lua"], "and no temporary file was made beside it");
      assert.equal(w.note(), GIT_TREE_NOTE);
      assert.deepEqual(w.logs, []);
      // the data is held all the same: the helper's own answers use it
      assert.ok(w.tsm.filesFor("Horde")!.realmData);
    } finally {
      w.close();
    }
  }
  assert.equal(
    GIT_TREE_NOTE,
    "The prices are not written into the game folder, because the AzerothOracle addon folder there lies inside a git checkout. Copy the addon into the game folder instead of linking it, and the helper writes them.",
  );
});

test("a game folder that itself lies inside a git checkout gets no price either; a copied addon outside one does", async () => {
  const inside = world();
  const outside = world({ linkedInto: "elsewhere" });
  try {
    fs.mkdirSync(path.join(inside.dir, ".git"));
    await inside.tsm.refresh(["horde"]);
    assert.equal(await inside.sync(), "git_tree");
    assert.equal(fs.readFileSync(inside.file, "utf8"), priceStubText());
    // a link to a folder that is in no checkout is written through
    await outside.tsm.refresh(["horde"]);
    assert.equal(await outside.sync(), "written");
    assert.equal(outside.note(), null);
    assert.match(fs.readFileSync(path.join(outside.dir, "elsewhere", "AzerothOracle", "PublicPrices.lua"), "utf8"), /P\.Horde = /);
  } finally {
    inside.close();
    outside.close();
  }
});

test("the developer's override: with priceFileInGitTree the file is written into the checkout, and without it prices written earlier go back to the stub", async () => {
  const w = world({ linkedInto: "checkout" });
  try {
    fs.mkdirSync(path.join(w.dir, "checkout", ".git"));
    const tracked = path.join(w.dir, "checkout", "AzerothOracle", "PublicPrices.lua");
    await w.tsm.refresh(["horde"]);
    w.cfg.priceFileInGitTree = true;
    assert.equal(w.note(), null);
    assert.equal(await w.sync(), "written");
    assert.match(fs.readFileSync(tracked, "utf8"), /P\.Horde = /);
    assert.equal(await w.sync(), "current");
    // the override is taken away: the prices leave the checkout
    w.cfg.priceFileInGitTree = false;
    assert.equal(await w.sync(), "git_tree");
    assert.equal(fs.readFileSync(tracked, "utf8"), priceStubText());
    assert.equal(w.note(), GIT_TREE_NOTE);
    // a file that is not the helper's is left as it is
    fs.writeFileSync(tracked, "-- something else\n");
    assert.equal(await w.sync(), "git_tree");
    assert.equal(fs.readFileSync(tracked, "utf8"), "-- something else\n");
  } finally {
    w.close();
  }
});

test("priceFileInGitTree comes from the settings file only: off by default, true only as the boolean, kept when the page saves", () => {
  const dir = tmpDir("oracle-gitcfg-");
  try {
    const load = () => loadConfig({ ORACLE_CONFIG_DIR: dir }, { platform: "darwin", env: {}, homedir: dir }, { dotenvFile: null });
    assert.equal(load().priceFileInGitTree, false);
    for (const v of ["true", 1, "yes", null, {}, []]) {
      fs.writeFileSync(path.join(dir, "config.json"), JSON.stringify({ v: 1, priceFileInGitTree: v }));
      assert.equal(load().priceFileInGitTree, false, JSON.stringify(v));
    }
    fs.writeFileSync(path.join(dir, "config.json"), JSON.stringify({ v: 1, priceFileInGitTree: true }));
    assert.equal(load().priceFileInGitTree, true);
    // the page saves another setting: the hand-set line is still there
    saveUserConfig(dir, { tsmRegion: "eu", tsmRealm: "normal" });
    assert.equal(loadUserConfig(dir).priceFileInGitTree, true);
    assert.equal(load().priceFileInGitTree, true);
    // no environment variable sets it
    fs.rmSync(path.join(dir, "config.json"));
    const env = loadConfig({ ORACLE_CONFIG_DIR: dir, ORACLE_PRICE_FILE_IN_GIT_TREE: "1", PRICE_FILE_IN_GIT_TREE: "true" }, { platform: "darwin", env: {}, homedir: dir }, { dotenvFile: null });
    assert.equal(env.priceFileInGitTree, false);
  } finally {
    rmrf(dir);
  }
});

// ---------------------------------------------------------------------------------------------
// at most 20,000 items a part

test("a part of more than 20,000 items is not written: the file there stays, and the page is told which file", async () => {
  assert.equal(MAX_PART_ROWS, 20000);
  const w = world();
  try {
    const rows = (n: number): string[] => Array.from({ length: n }, (_, i) => `${i + 1},Item,${i + 10},${i + 9},0,0,${STAMP}`);
    w.reply.rows = rows(20000);
    await w.tsm.refresh(["horde"]);
    assert.equal(w.note(), null);
    assert.equal(await w.sync(), "written");
    const full = fs.readFileSync(w.file, "utf8");
    assert.match(full, /^P\.Horde = \{ at = [0-9]+, n = 20000, first = \{\}, rows = \{\} \}$/m);
    // TradeSkillMaster's next file has one item more
    w.reply.rows = rows(20001);
    w.clock.sec = NOW + 3 * 3600;
    assert.equal((await w.tsm.refresh(["horde"]))[0].result, "fresh");
    assert.equal(await w.sync(), "too_large");
    assert.equal(fs.readFileSync(w.file, "utf8"), full, "the file there stays as it is");
    assert.equal(w.note(), "The prices are not written into the game folder: the Horde file has more than 20,000 items, more than the game's copy may hold.");
    assert.equal(w.note(["alliance"]), null, "a file that is not written for the factions played does not count");
    assert.equal(tooLargeNote("Region"), "The prices are not written into the game folder: the region file has more than 20,000 items, more than the game's copy may hold.");
    // the helper's own answers still use the file
    assert.equal(w.tsm.filesFor("Horde")!.realmData!.items.length, 20001);
    // and the writer itself refuses, whoever calls it
    const big: PriceFileInput = { region: "eu", realm: "normal", horde: w.tsm.filesFor("Horde")!.realmData, alliance: null, regionData: null };
    assert.throws(() => priceFileText(big), /more than 20000 rows/);
  } finally {
    w.close();
  }
});

// ---------------------------------------------------------------------------------------------
// limits at 20,000 items a faction

/** A small deterministic generator (no Math.random: the same file on every run). */
function rng(seed: number): () => number {
  let s = seed >>> 0;
  return () => {
    s = (Math.imul(s, 1664525) + 1013904223) >>> 0;
    return s / 4294967296;
  };
}

function bigInput(n: number): PriceFileInput {
  const r = rng(20261124);
  // prices spread evenly over the digits from 1 copper to 5,000 gold; one value in ten is missing
  const price = (): number => (r() < 0.1 ? 0 : Math.max(1, Math.floor(10 ** (r() * 7.7))));
  const ids = (count: number, seed: number): number[] => {
    const g = rng(seed);
    const set = new Set<number>();
    while (set.size < count) set.add(1 + Math.floor(g() * 250000));
    return [...set].sort((a, b) => a - b);
  };
  const hordeIds = ids(n, 1);
  return {
    region: "eu",
    realm: "normal",
    horde: realm(hordeIds.map((id) => [id, price(), price(), price(), price()])),
    alliance: realm(ids(n, 2).map((id) => [id, price(), price(), price(), price()]), AT - 60),
    // most region items are realm items too; some are in the region file only
    regionData: region([...new Set([...hordeIds.slice(0, n - 1000), ...ids(1000, 3)])].sort((a, b) => a - b).map((id) => [id, price(), price(), price(), Math.floor(r() * 1001), Math.floor(r() * 30000000)])),
  };
}

/** Loads a price file as the game does, with the clock at `now`. Fails unless the game adopts it, except with `mayRefuse`. */
function load(file: string, faction: string, ids: number[], o: { now?: number; mayRefuse?: boolean } = {}): { out: Record<string, number>; lines: string[] } {
  const text = execFileSync("luajit", [path.join(import.meta.dirname, "pricefile-load.lua"), file, repoRoot, faction, ids.join(","), String(o.now ?? NOW)], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
  // LuaJIT's stdout is in text mode, so on Windows each line ends in "\r\n"
  const lines = text.trim().split(/\r?\n/);
  const out: Record<string, number> = {};
  for (const l of lines) {
    const m = /^([a-z_]+) ([0-9.]+)$/.exec(l);
    if (m) out[m[1]] = Number(m[2]);
  }
  if (!o.mayRefuse) assert.equal(out.adopted, 1, "the game adopts the file");
  return { out, lines };
}

test("the game reads a file the helper wrote only when it is whole: a file cut after a block, or with a part's count changed, gives no price", () => {
  const input = bigInput(600);
  const text = priceFileText(input);
  const dir = tmpDir("oracle-pricefile-cut-");
  try {
    const file = path.join(dir, "PublicPrices.lua");
    // an item with a price, so the game has an entry for it
    const id = input.horde!.items.find((r) => r[2] > 0)![0];
    const read = (t: string, o: { now?: number } = {}): string[] => {
      fs.writeFileSync(file, t);
      return load(file, "Horde", [id], { ...o, mayRefuse: true }).lines;
    };
    const whole = read(text);
    assert.ok(whole.includes("adopted 1"));
    assert.ok(whole.some((l) => new RegExp(`^entry ${id} [0-9]+ `).test(l)));
    assert.ok(whole.some((l) => l.startsWith(`region ${id} `) || l === `region ${id} -`));
    // cut after the first block of the Horde table: it compiles and runs, and 128 of 600 rows are there
    const lines = text.split("\n");
    const firstClose = lines.findIndex((l) => l.startsWith("end)(P.Horde"));
    const horde = lines.findIndex((l) => l.startsWith("P.Horde = "));
    const blockEnd = lines.findIndex((l, i) => i > horde && l.startsWith('r[1]="'));
    const cutLines = [...lines.slice(0, blockEnd + 1), lines[firstClose], ""];
    const cut = read(cutLines.join("\n"));
    assert.ok(cut.includes("adopted 0"), cut.join(" | "));
    // the Horde part whole and the Region part cut: the Horde prices are read, the region's are not
    const region = lines.findIndex((l) => l.startsWith("P.Region = "));
    const regionRow = lines.findIndex((l, i) => i > region && l.startsWith('r[1]="'));
    const regionClose = lines.findIndex((l) => l.startsWith("end)(P.Region"));
    const half = read([...lines.slice(0, regionRow + 1), lines[regionClose], ""].join("\n"));
    assert.ok(half.includes("adopted 1"));
    assert.ok(half.some((l) => new RegExp(`^entry ${id} [0-9]+ `).test(l)));
    assert.ok(half.includes(`region ${id} -`));
    // the count changed by hand
    assert.ok(read(text.replace(/^(P\.Horde = \{ at = [0-9]+, n = )600,/m, "$1599,").replace(/^(P\.Region = \{ at = [0-9]+, n = )([0-9]+),/m, "$11,")).includes("adopted 0"));
    // the same whole file under another clock. The Horde part is dated AT, the region part 80,000 seconds earlier.
    const early = read(text, { now: AT - 86400 - 1 });
    assert.ok(early.includes("info -") && early.includes(`entry ${id} -`), "more than a day before the Horde part's date: only the region part is read");
    assert.ok(read(text, { now: AT - 80000 - 86400 - 1 }).includes("adopted 0"), "more than a day before both dates");
    const late = read(text, { now: AT - 80000 + 30 * 86400 + 1 });
    assert.ok(late.includes("info eu normal Horde") && late.includes(`region ${id} -`), "the region part is over 30 days old, the Horde part is not");
    assert.ok(read(text, { now: AT + 30 * 86400 + 1 }).includes("adopted 0"), "both over 30 days old");
    assert.ok(read(text, { now: AT + 30 * 86400 }).includes("info eu normal Horde"), "30 days to the second");
  } finally {
    rmrf(dir);
  }
});

test("20,000 items a faction: no function near the limit on constants, under 1.5 MB at rest for one faction, and the game reads what the helper holds", () => {
  const input = bigInput(20000);
  const text = priceFileText(input);
  const dir = tmpDir("oracle-pricefile-big-");
  try {
    const file = path.join(dir, "PublicPrices.lua");
    fs.writeFileSync(file, text);

    // structure: every function sets at most STRINGS_PER_FUNCTION strings, so it has at most 2 * that + 2 constants
    // per kind; Lua 5.1 allows 262,143 constants in a function and LuaJIT 65,536
    let inFn = 0;
    let worst = 0;
    let functions = 0;
    for (const line of text.split("\n")) {
      if (line === ";(function(f, r)") {
        inFn = 0;
        functions++;
      } else if (line.startsWith("end)(")) worst = Math.max(worst, inFn);
      else inFn++;
    }
    assert.equal(worst, 2 * STRINGS_PER_FUNCTION);
    assert.ok(worst * 2 < 1000, "far under either limit");
    assert.ok(functions < 100, `${functions} functions in the main chunk`);
    const longest = Math.max(...text.split("\n").map((l) => l.length));
    assert.ok(longest < 30000, `the longest string literal is ${longest} bytes`);
    assert.equal(ROWS_PER_STRING, 128);

    // a sample of ids: realm and region, realm only, region only, neither
    const horde = input.horde!;
    const regionIds = new Set(input.regionData!.items.map((r) => r[0]));
    const hordeIds = new Set(horde.items.map((r) => r[0]));
    const sample = [
      ...horde.items.filter((_, i) => i % 997 === 0).map((r) => r[0]),
      horde.items[0][0],
      horde.items[horde.items.length - 1][0],
      horde.items[127][0],
      horde.items[128][0],
      ...horde.items.filter((r) => !regionIds.has(r[0])).slice(0, 5).map((r) => r[0]),
      ...input.regionData!.items.filter((r) => !hordeIds.has(r[0])).slice(0, 5).map((r) => r[0]),
      250001,
      1 + horde.items[0][0] * 0,
    ];
    const { out, lines } = load(file, "Horde", sample);
    assert.ok(out.rest_kb < 1500, `memory at rest for one faction: ${out.rest_kb} KB`);
    assert.ok(out.after_lookups_kb < 1500, `and after 20,000 lookups: ${out.after_lookups_kb} KB`);
    assert.ok(out.load_ms < 1000, `load: ${out.load_ms} ms`);
    assert.ok(out.lookup_us < 200, `one lookup: ${out.lookup_us} microseconds`);
    assert.ok(out.adopt_ms < 250, `counting the rows at login: ${out.adopt_ms} ms`);
    assert.ok(lines.includes("info eu normal Horde"));
    // the measurements, for the report
    console.log(`price file at 20,000 items a faction: ${(text.length / 1048576).toFixed(2)} MB on disk, load ${out.load_ms} ms, ${out.loaded_kb} KB with both factions, ${out.rest_kb} KB at rest for one, ${out.lookup_us} microseconds a lookup, ${out.adopt_ms} ms to count the rows of two parts at login`);

    // the game's entries are the helper's own (5.3), item by item
    const book = mergePublic(null, { region: "eu", realm: "normal", faction: "Horde", realmData: horde, regionData: input.regionData }, NOW)!;
    const byId = new Map((book.items as Array<Record<string, any>>).map((e) => [e.id, e]));
    const regionRows = new Map(input.regionData!.items.map((r) => [r[0], r]));
    const show = (v: unknown): string => (v === undefined ? "-" : String(v));
    let entries = 0;
    for (const id of new Set(sample)) {
      const e = byId.get(id);
      const want = e
        ? ["entry", id, e.unit, e.basis, e.at, "public", show(e.tsm.market), show(e.tsm.recent), show(e.tsm.historical), show(e.tsm.regionMarket), show(e.tsm.regionHistorical), show(e.tsm.regionSale), show(e.tsm.saleRate), show(e.tsm.soldPerDay)].join(" ")
        : `entry ${id} -`;
      assert.ok(lines.includes(want), `${want}\n  got: ${lines.find((l) => l.startsWith(`entry ${id} `))}`);
      if (e) entries++;
      const row = regionRows.get(id);
      const wantRegion = row ? ["region", id, input.regionData!.updatedAt, show(row[1] || undefined), show(row[2] || undefined), show(row[3] || undefined), row[4], row[5]].join(" ") : `region ${id} -`;
      assert.ok(lines.includes(wantRegion), `${wantRegion}\n  got: ${lines.find((l) => l.startsWith(`region ${id} `))}`);
    }
    assert.ok(entries > 20);

    // the other faction's table is the one kept for a character of that faction
    const other = load(file, "Alliance", [input.alliance!.items[5][0]]);
    assert.ok(other.lines.includes("info eu normal Alliance"));
    assert.ok(other.out.rest_kb < 1500);
    assert.ok(other.lines.some((l) => l.startsWith(`entry ${input.alliance!.items[5][0]} `) && l.includes(` ${AT - 60} public`)));
  } finally {
    rmrf(dir);
  }
});

test("a realistic file (7,500 items, one faction) measures well inside the limits", () => {
  const input = bigInput(7500);
  const dir = tmpDir("oracle-pricefile-real-");
  try {
    const file = path.join(dir, "PublicPrices.lua");
    fs.writeFileSync(file, priceFileText({ ...input, alliance: null }));
    const { out } = load(file, "Horde", [input.horde!.items[10][0]]);
    assert.ok(out.rest_kb < 700, `${out.rest_kb} KB`);
    console.log(`price file at 7,500 items, one faction: load ${out.load_ms} ms, ${out.rest_kb} KB at rest`);
  } finally {
    rmrf(dir);
  }
});

test("metaLine names the region, the realm type and the date of each part", () => {
  assert.equal(metaLine(SMALL), `local P = { v = 1, region = "eu", realm = "roleplay-pvp", horde = ${AT}, alliance = 0, regionAt = ${AT - 80000} }`);
});
