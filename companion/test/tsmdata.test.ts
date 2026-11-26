// TradeSkillMaster's public price files (contract 12.9). Nothing here touches the network: every file is a small CSV
// written in this test (made-up items and prices) and every request goes to a fake fetch.

import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";
import {
  checkTsmUrl,
  fileKey,
  mergePublic,
  parseCsv,
  parseRealmCsv,
  parseRegionCsv,
  REALM_HEADER,
  REGION_HEADER,
  seenFactions,
  TSM_FACTIONS,
  TSM_HOST,
  TSM_LIMITS,
  TSM_REALMS,
  TSM_REGIONS,
  TSM_UNWRITABLE,
  TSM_USER_AGENT,
  TsmData,
  TsmError,
  tsmUrl,
} from "../src/tsmdata.ts";
import type { RealmData, RegionData } from "../src/tsmdata.ts";
import type { OutboundRecord } from "../src/outlog.ts";
import { makeRedactor } from "../src/redact.ts";
import { validate } from "../src/schema.ts";
import { readJson, rmrf, tmpDir, walk } from "./support.ts";

const NOW = 1795392000; // 2026-11-23T00:00:00Z
const STAMP = "2026-11-22T22:00:00Z";
const STAMP_SEC = NOW - 7200;

const realmCsv = (rows: string[], header = REALM_HEADER.join(",")): string => [header, ...rows].join("\n") + "\n";
const regionCsv = (rows: string[], header = REGION_HEADER.join(",")): string => [header, ...rows].join("\n") + "\n";
const REALM_ROWS = [`2840,Copper Bar,1000,900,980,950,${STAMP}`, `2589,Linen Cloth,40,0,35,45,${STAMP}`, `2841,"Bar, ""Bronze""",5000,0,0,4000,${STAMP}`, `774,Malachite,0,0,0,0,${STAMP}`];
const REGION_ROWS = [`2840,Copper Bar,1100,1050,950,0.412,8200.5,${STAMP}`, `2589,Linen Cloth,50,0,0,0,0,${STAMP}`, `9999,Region Only,400,0,380,1,3.1,${STAMP}`];

// ---------------------------------------------------------------------------------------------
// the address

test("address: a constant template and the enumerated words, on the one host", () => {
  assert.equal(TSM_HOST, "public-data.tradeskillmaster.com");
  assert.deepEqual([...TSM_REGIONS], ["us", "eu", "kr", "tw", "cn"]);
  assert.deepEqual([...TSM_REALMS], ["normal", "pvp", "roleplay", "roleplay-pvp"]);
  assert.equal(tsmUrl({ region: "eu", realm: "normal", faction: "horde" }), "https://public-data.tradeskillmaster.com/forever/eu/realm/normal-horde/items.csv");
  assert.equal(tsmUrl({ region: "us", realm: "roleplay-pvp", faction: "alliance" }), "https://public-data.tradeskillmaster.com/forever/us/realm/roleplay-pvp-alliance/items.csv");
  assert.equal(tsmUrl({ region: "cn", realm: null, faction: null }), "https://public-data.tradeskillmaster.com/forever/cn/region/items.csv");
  let n = 0;
  for (const region of TSM_REGIONS) {
    for (const realm of TSM_REALMS) for (const faction of TSM_FACTIONS) n += checkTsmUrl(tsmUrl({ region, realm, faction })).hostname === TSM_HOST ? 1 : 0;
    n += checkTsmUrl(tsmUrl({ region, realm: null, faction: null })).hostname === TSM_HOST ? 1 : 0;
  }
  assert.equal(n, 45);
});

test("address: any other word is refused before a URL exists", () => {
  for (const ref of [
    { region: "EU", realm: "normal", faction: "horde" },
    { region: "eu/../x", realm: "normal", faction: "horde" },
    { region: "eu", realm: "hardcore", faction: "horde" },
    { region: "eu", realm: "normal", faction: "neutral" },
    { region: "eu", realm: "normal", faction: null },
    { region: "eu", realm: null, faction: "horde" },
    { region: "", realm: null, faction: null },
    { region: "eu?x=1", realm: null, faction: null },
  ]) {
    assert.throws(() => tsmUrl(ref), TsmError, JSON.stringify(ref));
    assert.throws(() => fileKey(ref), TsmError, JSON.stringify(ref));
  }
});

test("address: only https, the exact host, the default port, no credentials, no query, the known paths", () => {
  const ok = "https://public-data.tradeskillmaster.com/forever/eu/region/items.csv";
  assert.equal(checkTsmUrl(ok).href, ok);
  for (const bad of [
    "http://public-data.tradeskillmaster.com/forever/eu/region/items.csv",
    "https://tradeskillmaster.com/forever/eu/region/items.csv",
    "https://www.tradeskillmaster.com/forever/eu/region/items.csv",
    "https://api.tradeskillmaster.com/forever/eu/region/items.csv",
    "https://public-data.tradeskillmaster.com.evil.example/forever/eu/region/items.csv",
    "https://public-data.tradeskillmaster.com@evil.example/forever/eu/region/items.csv",
    "https://user:pw@public-data.tradeskillmaster.com/forever/eu/region/items.csv",
    "https://public-data.tradeskillmaster.com:8443/forever/eu/region/items.csv",
    "https://public-data.tradeskillmaster.com/forever/eu/region/items.csv?who=me",
    "https://public-data.tradeskillmaster.com/forever/eu/region/items.csv#x",
    // an empty query and an empty fragment are a query and a fragment too
    "https://public-data.tradeskillmaster.com/forever/eu/region/items.csv?",
    "https://public-data.tradeskillmaster.com/forever/eu/region/items.csv#",
    "https://public-data.tradeskillmaster.com/forever/eu/region/items.csv?#",
    "https://public-data.tradeskillmaster.com/forever/eu/region/other.csv",
    "https://public-data.tradeskillmaster.com/retail/eu/region/items.csv",
    "https://public-data.tradeskillmaster.com/forever/eu/realm/normal-horde/../../region/items.csv",
    "https://public-data.tradeskillmaster.com/",
    "not a url",
    "",
  ]) assert.throws(() => checkTsmUrl(bad), TsmError, bad);
});

// ---------------------------------------------------------------------------------------------
// CSV

test("csv: quoted fields, doubled quotes, commas and line breaks in quotes, LF and CRLF, a byte order mark", () => {
  assert.deepEqual(parseCsv('a,b,c\n1,"x, y",3\n'), [["a", "b", "c"], ["1", "x, y", "3"]]);
  assert.deepEqual(parseCsv('a,b\r\n1,"say ""hi"""\r\n2,\r\n'), [["a", "b"], ["1", 'say "hi"'], ["2", ""]]);
  assert.deepEqual(parseCsv('1,"two\nlines",3'), [["1", "two\nlines", "3"]]);
  assert.deepEqual(parseCsv("﻿a,b\n"), [["a", "b"]]);
  assert.deepEqual(parseCsv(""), []);
  assert.deepEqual(parseCsv('"",""\n'), [["", ""]]);
});

test("csv: a row that breaks the quoting rules is marked, and the rows after it are still read", () => {
  assert.deepEqual(parseCsv('1,ab"c,3\n4,5,6\n'), [null, ["4", "5", "6"]]);
  assert.deepEqual(parseCsv('1,"abc"x,3\n4,5,6\n'), [null, ["4", "5", "6"]]);
  assert.deepEqual(parseCsv('1,2\n3,"never closed\n5,6\n'), [["1", "2"], null]);
});

test("csv: stops after the row limit", () => {
  assert.equal(parseCsv("h\n" + "1\n".repeat(5), 5).length, 6);
  assert.throws(() => parseCsv("h\n" + "1\n".repeat(6), 5), /more than 5 rows/);
});

// ---------------------------------------------------------------------------------------------
// the realm file

test("realm file: numbers only, sorted by id, the name thrown away, the file's updatedAt", () => {
  const d = parseRealmCsv(realmCsv(REALM_ROWS), NOW);
  assert.deepEqual(d, {
    v: 1,
    kind: "realm",
    updatedAt: STAMP_SEC,
    bad: 0,
    items: [[774, 0, 0, 0, 0], [2589, 40, 0, 35, 45], [2840, 1000, 900, 980, 950], [2841, 5000, 0, 0, 4000]],
  });
  assert.ok(!/[A-Za-z]{4,}/.test(JSON.stringify(d.items)), "no name is kept");
  assert.deepEqual(parseRealmCsv(realmCsv(REALM_ROWS).replace(/\n/g, "\r\n"), NOW).items, d.items);
});

test("realm file: the header must be exactly the known columns", () => {
  for (const header of [
    "itemId,name,marketValue,minBuyout,recent,historical",
    "itemId,name,marketValue,minBuyout,recent,historical,updatedAt,extra",
    "itemId,name,minBuyout,marketValue,recent,historical,updatedAt",
    "ItemId,name,marketValue,minBuyout,recent,historical,updatedAt",
    REGION_HEADER.join(","),
    "<!doctype html>",
    "",
  ]) {
    assert.throws(() => parseRealmCsv(realmCsv(REALM_ROWS, header), NOW), (e: unknown) => e instanceof TsmError && e.code === "bad_header", header);
  }
  assert.throws(() => parseRealmCsv("", NOW), TsmError);
  assert.throws(() => parseRealmCsv('{"error":"not found"}', NOW), TsmError);
});

test("realm file: a bad row is dropped and counted", () => {
  const good = Array.from({ length: 20 }, (_, i) => `${100 + i},Item ${i},${i + 1},0,0,0,${STAMP}`);
  const bad = [
    `0,Zero id,1,1,1,1,${STAMP}`,
    `2147483648,Id too large,1,1,1,1,${STAMP}`,
    `12.5,Fraction id,1,1,1,1,${STAMP}`,
    `-5,Negative id,1,1,1,1,${STAMP}`,
    `0x10,Hex id,1,1,1,1,${STAMP}`,
    `301,Negative price,-1,1,1,1,${STAMP}`,
    `302,Fraction price,1.5,1,1,1,${STAMP}`,
    `303,Price too large,1099511627777,1,1,1,${STAMP}`,
    `304,Exponent,1e3,1,1,1,${STAMP}`,
    `305,Empty price,,1,1,1,${STAMP}`,
    `306,Not a date,1,1,1,1,yesterday`,
    `307,Too far ahead,1,1,1,1,2026-11-24T00:00:01Z`,
    `308,No zone,1,1,1,1,2026-11-22T22:00:00`,
    `309,Too few fields,1,1,1,1`,
    `310,Too many fields,1,1,1,1,${STAMP},9`,
    `311,Broken "quote,1,1,1,1,${STAMP}`,
    `100,Second row of an id,5,5,5,5,${STAMP}`,
  ];
  const all = [...good, ...bad];
  // 17 bad of 85: at the 20% limit, not over it
  while (all.length < 85) all.push(`${1000 + all.length},Filler,1,0,0,0,${STAMP}`);
  const d = parseRealmCsv(realmCsv(all), NOW);
  assert.equal(d.bad, 17);
  assert.equal(d.items.length, 68);
  assert.deepEqual(d.items[0], [100, 1, 0, 0, 0], "the first row of an id is the one kept");
  assert.ok(d.items.every((r) => r.every((x) => Number.isSafeInteger(x) && x >= 0)));
  // the largest values allowed are kept
  const edge = parseRealmCsv(realmCsv([`2147483647,Max,1099511627776,0,0,0,2026-11-24T00:00:00Z`]), NOW);
  assert.deepEqual(edge.items, [[2147483647, 1099511627776, 0, 0, 0]]);
});

test("realm file: a date that does not exist is a bad row", () => {
  const good = Array.from({ length: 20 }, (_, i) => `${100 + i},Item ${i},${i + 1},0,0,0,${STAMP}`);
  for (const date of ["2026-02-30T10:00:00Z", "2026-11-31T10:00:00Z", "2025-02-29T10:00:00Z", "2026-11-22T24:00:00Z", "2026-11-22T10:60:00Z", "2026-11-22T10:00:60Z", "2026-00-10T10:00:00Z", "2026-13-01T10:00:00Z"]) {
    const d = parseRealmCsv(realmCsv([...good, `5,Odd date,1,1,1,1,${date}`]), NOW);
    assert.equal(d.bad, 1, date);
    assert.equal(d.items.length, 20, date);
  }
  // a leap day that exists, and fractions of a second, are read
  const leap = parseRealmCsv(realmCsv([`5,Leap,1,1,1,1,2024-02-29T10:00:00Z`, `6,Millis,1,1,1,1,2026-11-22T22:00:00.250Z`]), NOW);
  assert.equal(leap.bad, 0);
  assert.equal(leap.updatedAt, Date.parse("2024-02-29T10:00:00Z") / 1000);
});

test("realm file: more than 20% bad rows, no rows, or more than 60,000 rows, and the file is refused", () => {
  const rows = [`1,A,1,1,1,1,${STAMP}`, `2,B,1,1,1,1,${STAMP}`, `3,C,1,1,1,1,${STAMP}`, `4,D,1,1,1,1,${STAMP}`, `x,E,1,1,1,1,${STAMP}`];
  assert.equal(parseRealmCsv(realmCsv(rows), NOW).bad, 1);
  assert.throws(() => parseRealmCsv(realmCsv([...rows.slice(1), `y,F,1,1,1,1,${STAMP}`]), NOW), (e: unknown) => e instanceof TsmError && e.code === "bad_rows");
  assert.throws(() => parseRealmCsv(realmCsv([]), NOW), (e: unknown) => e instanceof TsmError && e.code === "no_rows");
  assert.equal(TSM_LIMITS.maxRows, 60000);
  const many = Array.from({ length: 60001 }, (_, i) => `${i + 1},X,1,0,0,0,${STAMP}`);
  assert.throws(() => parseRealmCsv(realmCsv(many), NOW), (e: unknown) => e instanceof TsmError && e.code === "too_many_rows");
  assert.equal(parseRealmCsv(realmCsv(many.slice(0, 60000)), NOW).items.length, 60000);
});

test("realm file: when rows carry different dates the file is as old as its oldest row", () => {
  const d = parseRealmCsv(realmCsv([`1,A,1,1,1,1,${STAMP}`, `2,B,1,1,1,1,2026-11-21T22:00:00Z`]), NOW);
  assert.equal(d.updatedAt, STAMP_SEC - 86400);
});

// ---------------------------------------------------------------------------------------------
// the region file

test("region file: the two sale figures are kept in thousandths, and 0 is a value", () => {
  const d = parseRegionCsv(regionCsv(REGION_ROWS), NOW);
  assert.deepEqual(d, {
    v: 1,
    kind: "region",
    updatedAt: STAMP_SEC,
    bad: 0,
    rates: true,
    items: [[2589, 50, 0, 0, 0, 0], [2840, 1100, 1050, 950, 412, 8200500], [9999, 400, 0, 380, 1000, 3100]],
  });
  assert.throws(() => parseRegionCsv(realmCsv(REALM_ROWS), NOW), (e: unknown) => e instanceof TsmError && e.code === "bad_header");
});

test("region file: a sale rate above 1 or an impossible count means the format changed; the two columns go, the rest stays", () => {
  assert.equal(TSM_LIMITS.maxSaleRate, 1);
  const percent = parseRegionCsv(regionCsv([`1,A,100,90,80,41.2,5,${STAMP}`, `2,B,10,9,8,0.5,1,${STAMP}`]), NOW);
  assert.equal(percent.rates, false);
  assert.deepEqual(percent.items, [[1, 100, 90, 80, -1, -1], [2, 10, 9, 8, -1, -1]]);
  assert.equal(percent.bad, 0);
  const count = parseRegionCsv(regionCsv([`1,A,100,90,80,0.4,1000000.5,${STAMP}`]), NOW);
  assert.equal(count.rates, false);
  assert.equal(parseRegionCsv(regionCsv([`1,A,100,90,80,1,1000000,${STAMP}`]), NOW).rates, true);
});

test("region file: a figure is rounded to thousandths before its range is checked", () => {
  const one = (rate: string, sold: string): RegionData => parseRegionCsv(regionCsv([`1,A,100,90,80,${rate},${sold},${STAMP}`]), NOW);
  // 1.0004 is 1.000 in thousandths, which is in range; 1.0005 rounds to 1.001, which is not
  assert.deepEqual([one("1.0004", "5").rates, one("1.0004", "5").items[0][4]], [true, 1000]);
  assert.equal(one("1.0005", "5").rates, false);
  assert.equal(one("1.001", "5").rates, false);
  assert.deepEqual([one("0.5", "1000000.0004").rates, one("0.5", "1000000.0004").items[0][5]], [true, 1000000000]);
  assert.equal(one("0.5", "1000000.0005").rates, false);
  assert.equal(one("0.5", "1000000.001").rates, false);
});

test("region file: only a row that is kept can turn the sale figures off", () => {
  const rows = [`1,A,1,1,1,0.1,1,${STAMP}`, `2,B,1,1,1,0.1,1,${STAMP}`, `3,C,1,1,1,0.1,1,${STAMP}`, `4,D,1,1,1,0.1,1,${STAMP}`, `5,E,1,1,1,0.1,1,${STAMP}`];
  // the second row of an id is dropped, so its sale rate of 5 says nothing about the format
  const dup = parseRegionCsv(regionCsv([...rows, `1,A again,1,1,1,5,1,${STAMP}`]), NOW);
  assert.equal(dup.bad, 1);
  assert.equal(dup.rates, true);
  assert.deepEqual(dup.items[0], [1, 1, 1, 1, 100, 1000]);
  // and so does a row dropped for another field
  const bad = parseRegionCsv(regionCsv([...rows, `6,F,1.5,1,1,41.2,2000000,${STAMP}`]), NOW);
  assert.equal(bad.bad, 1);
  assert.equal(bad.rates, true);
  // the first row of an id is the one kept: its figure counts
  assert.equal(parseRegionCsv(regionCsv([`1,A,1,1,1,5,1,${STAMP}`, ...rows]), NOW).rates, false);
});

test("region file: a sale figure that is not a plain number is a bad row", () => {
  const rows = [`1,A,1,1,1,0.1,1,${STAMP}`, `2,B,1,1,1,0.1,1,${STAMP}`, `3,C,1,1,1,0.1,1,${STAMP}`, `4,D,1,1,1,0.1,1,${STAMP}`, `5,E,1,1,1,0.1,1,${STAMP}`];
  for (const bad of ["-0.1", "NaN", "Infinity", "1e-3", "41%", "", ".5", "0,5"]) {
    const d = parseRegionCsv(regionCsv([...rows, `6,F,1,1,1,"${bad}",1,${STAMP}`]), NOW);
    assert.equal(d.bad, 1, bad);
    assert.equal(d.rates, true, bad);
    const e = parseRegionCsv(regionCsv([...rows, `6,F,1,1,1,0.1,"${bad}",${STAMP}`]), NOW);
    assert.equal(e.bad, 1, bad);
  }
});

// ---------------------------------------------------------------------------------------------
// fetching

interface Call {
  url: string;
  init: RequestInit;
}

function world(o: { region?: string; realm?: string; accounts?: string[] } = {}) {
  const dir = tmpDir("oracle-tsm-");
  const cfg = { dataDir: path.join(dir, "data"), tsmRegion: o.region ?? "eu", tsmRealm: o.realm ?? "normal" };
  const clock = { sec: NOW };
  const calls: Call[] = [];
  const logs: OutboundRecord[] = [];
  const routes: { reply: (url: string, init: RequestInit) => Response | Promise<Response> } = {
    reply: (url) => csvReply(url.includes("/region/") ? regionCsv(REGION_ROWS) : realmCsv(REALM_ROWS)),
  };
  const redact = makeRedactor({ accounts: o.accounts ?? ["WOWACC77"], home: "/Users/testuser", wowDir: "/Applications/World of Warcraft/_forever_", key: "sk-or-v1-FAKE", platform: "darwin" });
  const make = (): TsmData =>
    new TsmData({
      cfg,
      redact,
      log: (r) => logs.push(r),
      now: () => clock.sec * 1000,
      fetch: async (url, init) => {
        calls.push({ url, init: init ?? {} });
        return routes.reply(url, init ?? {});
      },
    });
  return { dir, cfg, clock, calls, logs, routes, make, tsm: make(), close: () => rmrf(dir) };
}

const csvReply = (text: string, headers: Record<string, string> = {}): Response =>
  new Response(text, { status: 200, headers: { "content-type": "text/csv; charset=utf-8", etag: '"abc123"', "last-modified": "Mon, 23 Nov 2026 10:05:00 GMT", ...headers } });
const headersOf = (c: Call): Record<string, string> => c.init.headers as Record<string, string>;
const HORDE = { region: "eu", realm: "normal", faction: "horde" };
const REGION = { region: "eu", realm: null, faction: null };
type World = ReturnType<typeof world>;
const stateFile = (w: World): string => path.join(w.cfg.dataDir, "tsm-state.json");
const hordeFile = (w: World): string => path.join(w.cfg.dataDir, "tsm", "eu-realm-normal-horde.json");
const regionFile = (w: World): string => path.join(w.cfg.dataDir, "tsm", "eu-region.json");
/** The stored files were written at the time the test's clock shows, as they are outside a test. */
const datedNow = (w: World, sec = w.clock.sec): void => {
  for (const f of [hordeFile(w), regionFile(w)]) fs.utimesSync(f, sec, sec);
};
const editJson = (file: string, f: (d: any) => void): void => {
  const d = JSON.parse(fs.readFileSync(file, "utf8"));
  f(d);
  fs.writeFileSync(file, JSON.stringify(d));
};

test("off by default: no request and no file, whatever characters were seen", async () => {
  for (const o of [{ region: "", realm: "" }, { region: "eu", realm: "" }, { region: "", realm: "normal" }, { region: "xx", realm: "normal" }]) {
    const w = world(o);
    try {
      assert.equal(w.tsm.enabled(), false);
      assert.deepEqual(await w.tsm.refresh(["horde", "alliance"]), []);
      assert.equal(w.calls.length, 0);
      assert.equal(fs.existsSync(w.cfg.dataDir), false, "nothing was written");
      assert.deepEqual(w.tsm.status(), []);
      assert.equal(w.tsm.book({ character: { faction: "Horde" } }, null), null);
    } finally {
      w.close();
    }
  }
});

test("on, but no character seen: nothing is fetched", async () => {
  const w = world();
  try {
    assert.deepEqual(await w.tsm.refresh([]), []);
    assert.deepEqual(await w.tsm.refresh(["neutral"]), []);
    assert.equal(w.calls.length, 0);
  } finally {
    w.close();
  }
});

test("one faction seen: its realm file and the region file, by GET, with nothing in the request but the fixed path", async () => {
  const w = world();
  try {
    const r = await w.tsm.refresh(["horde"]);
    assert.deepEqual(r, [{ key: "eu/realm/normal-horde", result: "fresh" }, { key: "eu/region", result: "fresh" }]);
    assert.deepEqual(w.calls.map((c) => c.url), [
      "https://public-data.tradeskillmaster.com/forever/eu/realm/normal-horde/items.csv",
      "https://public-data.tradeskillmaster.com/forever/eu/region/items.csv",
    ]);
    for (const c of w.calls) {
      assert.equal(c.init.method, "GET");
      assert.equal(c.init.redirect, "manual");
      assert.equal(c.init.credentials, "omit");
      assert.equal(c.init.body, undefined);
      assert.deepEqual(headersOf(c), { Accept: "text/csv", "User-Agent": TSM_USER_AGENT }, "the first request is not conditional");
    }
    assert.equal(TSM_USER_AGENT, `azeroth-oracle-helper/${JSON.parse(fs.readFileSync(path.join(import.meta.dirname, "..", "package.json"), "utf8")).version}`);
    assert.match(TSM_USER_AGENT, /^azeroth-oracle-helper\/[0-9]+\.[0-9]+\.[0-9]+$/);
  } finally {
    w.close();
  }
});

test("both factions seen: at most three files", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["alliance", "horde", "horde"]);
    assert.deepEqual(w.calls.map((c) => new URL(c.url).pathname), ["/forever/eu/realm/normal-horde/items.csv", "/forever/eu/realm/normal-alliance/items.csv", "/forever/eu/region/items.csv"]);
  } finally {
    w.close();
  }
});

test("stored parsed, numbers only: the raw CSV and the item names are not kept", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde"]);
    const files = walk(w.cfg.dataDir);
    assert.deepEqual(files, ["tsm-state.json", "tsm/eu-realm-normal-horde.json", "tsm/eu-region.json"]);
    for (const f of files) {
      const text = fs.readFileSync(path.join(w.cfg.dataDir, f), "utf8");
      for (const name of ["Copper Bar", "Linen", "Bronze", "Malachite", "Region Only", "itemId,name"]) assert.ok(!text.includes(name), `${f} holds ${name}`);
    }
    const realm = JSON.parse(fs.readFileSync(path.join(w.cfg.dataDir, "tsm", "eu-realm-normal-horde.json"), "utf8"));
    assert.deepEqual(realm, parseRealmCsv(realmCsv(REALM_ROWS), NOW));
    assert.deepEqual(w.tsm.data(HORDE), realm);
    assert.equal((w.tsm.data(REGION) as RegionData).rates, true);
    if (process.platform !== "win32") assert.equal(fs.statSync(path.join(w.cfg.dataDir, "tsm-state.json")).mode & 0o777, 0o600);
  } finally {
    w.close();
  }
});

test("a realm file is not asked for again within 3 hours of the last answer, the region file not within 24", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde"]);
    assert.equal(w.calls.length, 2);
    w.clock.sec = NOW + 3 * 3600 - 1;
    assert.deepEqual((await w.tsm.refresh(["horde"])).map((r) => r.result), ["not_due", "not_due"]);
    assert.equal(w.calls.length, 2);
    w.clock.sec = NOW + 3 * 3600;
    assert.deepEqual((await w.tsm.refresh(["horde"])).map((r) => r.result), ["fresh", "not_due"]);
    assert.equal(w.calls.length, 3);
    assert.match(w.calls[2].url, /normal-horde/);
    w.clock.sec = NOW + 24 * 3600 - 1;
    await w.tsm.refresh(["horde"]);
    assert.ok(w.calls.every((c, i) => i < 2 || !c.url.includes("/region/")), "the region file was asked once");
    w.clock.sec = NOW + 24 * 3600;
    await w.tsm.refresh(["horde"]);
    assert.equal(w.calls.filter((c) => c.url.includes("/region/")).length, 2);
  } finally {
    w.close();
  }
});

test("every request after the first is conditional, and a 304 keeps the data", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde"]);
    const before = w.tsm.data(HORDE);
    w.routes.reply = (_u, init) => {
      const h = init.headers as Record<string, string>;
      assert.equal(h["If-None-Match"], '"abc123"');
      assert.equal(h["If-Modified-Since"], "Mon, 23 Nov 2026 10:05:00 GMT");
      return new Response(null, { status: 304 });
    };
    w.clock.sec = NOW + 3 * 3600;
    assert.deepEqual(await w.tsm.refresh(["horde"]), [{ key: "eu/realm/normal-horde", result: "unchanged" }, { key: "eu/region", result: "not_due" }]);
    assert.deepEqual(Object.keys(headersOf(w.calls[2])).sort(), ["Accept", "If-Modified-Since", "If-None-Match", "User-Agent"]);
    assert.deepEqual(w.tsm.data(HORDE), before);
    const st = w.tsm.status().find((s) => s.kind === "realm")!;
    assert.equal(st.checkedAt, NOW + 3 * 3600);
    assert.equal(st.fetchedAt, NOW, "the data is still the one fetched first");
    // and a 304 is an answer: not asked again for 3 hours
    w.clock.sec = NOW + 6 * 3600 - 1;
    await w.tsm.refresh(["horde"]);
    assert.equal(w.calls.length, 3);
  } finally {
    w.close();
  }
});

test("validators that are not well formed are not stored or sent back; without held data a request is not conditional", async () => {
  const w = world();
  try {
    // a Response cannot carry a line break in a header, so the first reply is one a Response can hold and the
    // second is a plain object with the same parts, whose headers say anything
    const odd = (headers: Record<string, string>): Response => {
      const body = Buffer.from(realmCsv(REALM_ROWS));
      return { status: 200, headers: { get: (k: string) => headers[k.toLowerCase()] ?? null }, body: null, arrayBuffer: async () => body } as unknown as Response;
    };
    const replies = [
      () => csvReply(realmCsv(REALM_ROWS), { etag: "abc def", "last-modified": "yesterday" }),
      () => odd({ etag: '"abc"\r\nX-Evil: 1', "last-modified": "Mon, 23 Nov 2026 10:05:00 GMT\r\nX-Evil: 1" }),
      () => odd({ etag: "W/abc", "last-modified": "2026-11-23T10:05:00Z" }),
      () => odd({ etag: `"${"x".repeat(201)}"`, "last-modified": "Mon, 23 Nov 2026 10:05:00 GMT " }),
    ];
    for (const reply of replies) {
      w.routes.reply = reply;
      const r = await w.tsm.refresh(["horde"]);
      assert.equal(r[0].result, "fresh", "the reply was built and read");
      const st = JSON.parse(fs.readFileSync(path.join(w.cfg.dataDir, "tsm-state.json"), "utf8")).files["eu/realm/normal-horde"];
      assert.equal(st.etag, undefined, "no ETag that is not one is stored");
      assert.equal(st.lastModified, undefined, "no date that is not one is stored");
      w.clock.sec += 24 * 3600;
    }
    await w.tsm.refresh(["horde"]);
    assert.equal(w.calls.length, 2 * replies.length + 2);
    for (const c of w.calls) assert.deepEqual(Object.keys(headersOf(c)).sort(), ["Accept", "User-Agent"]);
    // good validators, but the parsed file is gone: ask for the whole file
    w.routes.reply = () => csvReply(realmCsv(REALM_ROWS));
    w.clock.sec += 24 * 3600;
    await w.tsm.refresh(["horde"]);
    fs.rmSync(path.join(w.cfg.dataDir, "tsm"), { recursive: true });
    const fresh = w.make();
    w.clock.sec += 24 * 3600;
    const n = w.calls.length;
    await fresh.refresh(["horde"]);
    assert.deepEqual(Object.keys(headersOf(w.calls[n])).sort(), ["Accept", "User-Agent"]);
  } finally {
    w.close();
  }
});

test("a longer max-age is honoured, up to 48 hours; a shorter one changes nothing", async () => {
  // a max-age of any length is capped, never ignored
  for (const [maxAge, wait] of [[14400, 14400], [600, 3 * 3600], [100 * 3600, 48 * 3600], ["999999999", 48 * 3600], ["99999999999", 48 * 3600], ["9".repeat(400), 48 * 3600]] as const) {
    const w = world();
    try {
      w.routes.reply = () => csvReply(realmCsv(REALM_ROWS), { "cache-control": `public, max-age=${maxAge}` });
      await w.tsm.refresh(["horde"]);
      w.clock.sec = NOW + wait - 1;
      await w.tsm.refresh(["horde"]);
      assert.equal(w.calls.filter((c) => c.url.includes("normal-horde")).length, 1, `max-age ${maxAge}`);
      w.clock.sec = NOW + wait;
      await w.tsm.refresh(["horde"]);
      assert.equal(w.calls.filter((c) => c.url.includes("normal-horde")).length, 2, `max-age ${maxAge}`);
    } finally {
      w.close();
    }
  }
});

test("after a failure the next try waits at least 30 minutes, longer each time, and the old data stays", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde"]);
    const before = w.tsm.data(HORDE);
    w.routes.reply = () => new Response("Service Unavailable", { status: 503 });
    w.clock.sec = NOW + 24 * 3600;
    const r = await w.tsm.refresh(["horde"]);
    assert.deepEqual(r.map((x) => x.result), ["failed", "failed"]);
    assert.equal(r[0].error, "TradeSkillMaster answered with an error (HTTP 503).");
    assert.deepEqual(w.tsm.data(HORDE), before);
    const n = w.calls.length;
    w.clock.sec += 30 * 60 - 1;
    await w.tsm.refresh(["horde"]);
    assert.equal(w.calls.length, n, "not before 30 minutes");
    w.clock.sec += 1;
    await w.tsm.refresh(["horde"]);
    assert.equal(w.calls.length, n + 2);
    w.clock.sec += 60 * 60 - 1;
    await w.tsm.refresh(["horde"]);
    assert.equal(w.calls.length, n + 2, "the second wait is an hour");
    w.clock.sec += 1;
    await w.tsm.refresh(["horde"]);
    assert.equal(w.calls.length, n + 4);
    // ten more failures: the wait stops growing at a day
    for (let i = 0; i < 10; i++) {
      w.clock.sec += 24 * 3600;
      await w.tsm.refresh(["horde"]);
    }
    const m = w.calls.length;
    w.clock.sec += 24 * 3600 - 1;
    await w.tsm.refresh(["horde"]);
    assert.equal(w.calls.length, m);
    w.clock.sec += 1;
    // an answer clears the failure
    w.routes.reply = (url) => csvReply(url.includes("/region/") ? regionCsv(REGION_ROWS) : realmCsv(REALM_ROWS));
    assert.deepEqual((await w.tsm.refresh(["horde"])).map((x) => x.result), ["fresh", "fresh"]);
    assert.equal(w.tsm.status()[0].error, null);
  } finally {
    w.close();
  }
});

test("a network error and a timeout are failures in plain words", async () => {
  const w = world();
  try {
    w.routes.reply = () => {
      throw Object.assign(new TypeError("fetch failed"), { cause: { code: "ENOTFOUND", hostname: "x" } });
    };
    assert.equal((await w.tsm.refresh(["horde"]))[0].error, "TradeSkillMaster could not be reached.");
    w.clock.sec += 3600;
    w.routes.reply = () => {
      throw Object.assign(new Error("timed out"), { name: "TimeoutError" });
    };
    assert.equal((await w.tsm.refresh(["horde"]))[0].error, "TradeSkillMaster did not answer in time.");
    assert.equal(w.tsm.data(HORDE), null);
    assert.ok(w.logs.length >= 2 && w.logs.every((l) => l.status === null), "a request that may have left is logged without a status");
  } finally {
    w.close();
  }
});

test("the times hold across a restart", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde"]);
    const again = w.make();
    w.clock.sec = NOW + 3 * 3600 - 1;
    assert.deepEqual((await again.refresh(["horde"])).map((r) => r.result), ["not_due", "not_due"]);
    assert.equal(w.calls.length, 2);
    assert.deepEqual(again.data(HORDE), w.tsm.data(HORDE));
    w.clock.sec = NOW + 3 * 3600;
    await again.refresh(["horde"]);
    assert.equal(headersOf(w.calls[2])["If-None-Match"], '"abc123"', "the validators are remembered too");
    // a failure is remembered as well
    w.routes.reply = () => new Response("no", { status: 500 });
    w.clock.sec = NOW + 24 * 3600;
    await again.refresh(["horde"]);
    const n = w.calls.length;
    const third = w.make();
    w.clock.sec += 30 * 60 - 1;
    await third.refresh(["horde"]);
    assert.equal(w.calls.length, n);
  } finally {
    w.close();
  }
});

test("a state file that is not the helper's own is ignored, field by field", async () => {
  const w = world();
  try {
    fs.mkdirSync(w.cfg.dataDir, { recursive: true });
    fs.writeFileSync(
      path.join(w.cfg.dataDir, "tsm-state.json"),
      JSON.stringify({ v: 1, files: { "eu/realm/normal-horde": { nextAt: "never", etag: "x\r\ny", lastModified: 5, error: 7 }, "../../etc": { nextAt: NOW + 999999 }, "eu/region": { nextAt: NOW + 10 } } }),
    );
    const r = await w.tsm.refresh(["horde"]);
    assert.deepEqual(r.map((x) => x.result), ["fresh", "not_due"]);
    assert.deepEqual(Object.keys(headersOf(w.calls[0])).sort(), ["Accept", "User-Agent"]);
    // a key that names no file of TradeSkillMaster's is dropped when the state is read, so it is not written back
    const saved = JSON.parse(fs.readFileSync(path.join(w.cfg.dataDir, "tsm-state.json"), "utf8"));
    assert.deepEqual(Object.keys(saved.files).sort(), ["eu/realm/normal-horde", "eu/region"]);
  } finally {
    w.close();
  }
});

test("at most once per update: when the state cannot be saved nothing is asked for, and the status says so", async () => {
  const w = world();
  try {
    // a folder where the state file should be: reading it gives nothing, writing it fails
    fs.mkdirSync(stateFile(w), { recursive: true });
    for (let i = 0; i < 12; i++) {
      // a restart before every look, as a helper that is started again and again
      const t = w.make();
      assert.deepEqual(await t.refresh(["horde"]), [
        { key: "eu/realm/normal-horde", result: "failed", error: TSM_UNWRITABLE },
        { key: "eu/region", result: "failed", error: TSM_UNWRITABLE },
      ]);
      assert.deepEqual(t.status().map((s) => [s.kind, s.error, s.items]), [["realm", TSM_UNWRITABLE, null], ["region", TSM_UNWRITABLE, null]]);
      w.clock.sec += 600;
    }
    assert.equal(w.calls.length, 0, "no download that could not be remembered");
    assert.equal(w.logs.length, 0);
    assert.equal(TSM_UNWRITABLE, "The helper's data folder cannot be written, so no price file is fetched.");
    assert.deepEqual(fs.readdirSync(w.cfg.dataDir), ["tsm-state.json"], "no temporary file is left");
    // one running helper, 24 hours of looks
    for (let i = 0; i < 24 * 6; i++) {
      await w.tsm.refresh(["horde"]);
      w.clock.sec += 600;
    }
    assert.equal(w.calls.length, 0);
    // the folder can be written again: the next look fetches, and the message goes
    fs.rmdirSync(stateFile(w));
    assert.deepEqual((await w.tsm.refresh(["horde"])).map((r) => r.result), ["fresh", "fresh"]);
    assert.deepEqual(w.tsm.status().map((s) => s.error), [null, null]);
    assert.equal(w.calls.length, 2);
  } finally {
    w.close();
  }
});

test("at most once per update: a data folder that is read-only is not downloaded into", { skip: process.platform === "win32" || process.getuid?.() === 0 }, async () => {
  const w = world();
  try {
    fs.mkdirSync(w.cfg.dataDir, { recursive: true });
    fs.chmodSync(w.cfg.dataDir, 0o500);
    for (let i = 0; i < 12; i++) {
      assert.deepEqual((await w.make().refresh(["horde"])).map((r) => r.error), [TSM_UNWRITABLE, TSM_UNWRITABLE]);
      w.clock.sec += 600;
    }
    assert.equal(w.calls.length, 0);
  } finally {
    fs.chmodSync(w.cfg.dataDir, 0o700);
    w.close();
  }
});

test("at most once per update: the state is saved before the request leaves, with the earliest time of a next try", async () => {
  const w = world();
  try {
    let during: Record<string, any> | null = null;
    w.routes.reply = (url) => {
      if (!url.includes("/region/")) during = JSON.parse(fs.readFileSync(stateFile(w), "utf8")).files["eu/realm/normal-horde"];
      // the helper dies here: the answer never comes
      return new Promise<Response>(() => {});
    };
    void w.tsm.refresh(["horde"]);
    await new Promise((r) => setTimeout(r, 20));
    assert.deepEqual(during, { nextAt: NOW + 30 * 60 });
    // started again: nothing before that time
    const again = w.make();
    w.routes.reply = (url) => csvReply(url.includes("/region/") ? regionCsv(REGION_ROWS) : realmCsv(REALM_ROWS));
    w.clock.sec = NOW + 30 * 60 - 1;
    assert.equal((await again.refresh(["horde"]))[0].result, "not_due");
    assert.equal(w.calls.filter((c) => c.url.includes("normal-horde")).length, 1);
    w.clock.sec = NOW + 30 * 60;
    assert.equal((await again.refresh(["horde"]))[0].result, "fresh");
    assert.equal(w.calls.filter((c) => c.url.includes("normal-horde")).length, 2);
  } finally {
    w.close();
  }
});

test("at most once per update: with the state file lost, the stored file's own time is the last fetch", async () => {
  const harms: Array<[string, (f: string) => void]> = [
    ["deleted", (f) => fs.rmSync(f, { force: true })],
    ["not JSON", (f) => fs.writeFileSync(f, "{not json")],
    ["another version", (f) => fs.writeFileSync(f, JSON.stringify({ v: 2, files: {} }))],
    ["an array", (f) => fs.writeFileSync(f, "[]")],
    ["no times", (f) => fs.writeFileSync(f, JSON.stringify({ v: 1, files: { "eu/realm/normal-horde": {}, "eu/region": { checkedAt: "x", nextAt: -1 } } }))],
  ];
  for (const [name, harm] of harms) {
    const w = world();
    try {
      await w.tsm.refresh(["horde"]);
      datedNow(w);
      // six restarts inside the interval, the state lost before each
      for (let i = 0; i < 6; i++) {
        harm(stateFile(w));
        w.clock.sec = NOW + i * 600;
        assert.deepEqual((await w.make().refresh(["horde"])).map((r) => r.result), ["not_due", "not_due"], name);
      }
      assert.equal(w.calls.length, 2, `${name}: no second download inside the interval`);
      harm(stateFile(w));
      assert.deepEqual(w.make().status(), [
        { file: "eu, normal, Horde", kind: "realm", checkedAt: NOW, fetchedAt: NOW, updatedAt: STAMP_SEC, items: 4, error: null },
        { file: "eu, region", kind: "region", checkedAt: NOW, fetchedAt: NOW, updatedAt: STAMP_SEC, items: 3, error: null },
      ], name);
      // the interval counts from the stored file's time
      w.clock.sec = NOW + 3 * 3600 - 1;
      assert.deepEqual((await w.make().refresh(["horde"])).map((r) => r.result), ["not_due", "not_due"], name);
      w.clock.sec = NOW + 3 * 3600;
      assert.deepEqual((await w.make().refresh(["horde"])).map((r) => r.result), ["fresh", "not_due"], name);
      assert.equal(w.calls.length, 3, name);
    } finally {
      w.close();
    }
  }
});

test("at most once per update: a next time edited by hand does not bring a request inside the interval", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde"]);
    for (let i = 0; i < 6; i++) {
      editJson(stateFile(w), (s) => {
        for (const k of Object.keys(s.files)) s.files[k].nextAt = 0;
      });
      w.clock.sec = NOW + i * 600;
      assert.deepEqual((await w.make().refresh(["horde"])).map((r) => r.result), ["not_due", "not_due"]);
    }
    editJson(stateFile(w), (s) => {
      for (const k of Object.keys(s.files)) delete s.files[k].nextAt;
    });
    w.clock.sec = NOW + 3 * 3600 - 1;
    await w.make().refresh(["horde"]);
    assert.equal(w.calls.length, 2);
    w.clock.sec = NOW + 3 * 3600;
    await w.make().refresh(["horde"]);
    assert.equal(w.calls.length, 3);
    assert.equal(headersOf(w.calls[2])["If-None-Match"], '"abc123"', "and the request after the interval is conditional");
  } finally {
    w.close();
  }
});

test("at most once per update: a next time is never more than 48 hours away, so a clock that was a year ahead does not stop the fetching", async () => {
  const w = world();
  try {
    w.clock.sec = NOW + 365 * 86400;
    await w.tsm.refresh(["horde"]);
    assert.equal(w.calls.length, 2);
    // the clock is set right
    w.clock.sec = NOW;
    datedNow(w);
    assert.deepEqual((await w.tsm.refresh(["horde"])).map((r) => r.result), ["not_due", "not_due"]);
    const saved = JSON.parse(fs.readFileSync(stateFile(w), "utf8")).files;
    for (const key of ["eu/realm/normal-horde", "eu/region"]) {
      assert.equal(saved[key].nextAt, NOW + 48 * 3600, key);
      assert.equal(saved[key].checkedAt, NOW, `${key}: no time ahead of the clock is kept`);
      assert.equal(saved[key].fetchedAt, NOW, key);
    }
    assert.deepEqual(w.tsm.status().map((s) => [s.checkedAt, s.fetchedAt, s.items]), [[NOW, NOW, 4], [NOW, NOW, 3]]);
    // looks every ten minutes, with a restart now and then: nothing for 48 hours, then both files again
    for (let i = 1; i < 48 * 6; i++) {
      w.clock.sec = NOW + i * 600;
      await (i % 7 === 0 ? w.make() : w.tsm).refresh(["horde"]);
    }
    assert.equal(w.calls.length, 2);
    w.clock.sec = NOW + 48 * 3600;
    assert.deepEqual((await w.make().refresh(["horde"])).map((r) => r.result), ["fresh", "fresh"]);
    assert.equal(w.calls.length, 4);
    assert.ok(headersOf(w.calls[2])["If-None-Match"], "conditional");
  } finally {
    w.close();
  }
});

test("at most once per update: times edited far ahead are brought back once and then stand still", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde"]);
    editJson(stateFile(w), (s) => {
      s.files["eu/realm/normal-horde"].nextAt = NOW + 999999999;
      s.files["eu/region"].checkedAt = NOW + 999999999;
      s.files["eu/region"].nextAt = 0;
    });
    const t = w.make();
    for (let i = 0; i < 48 * 6; i++) {
      w.clock.sec = NOW + i * 600;
      await t.refresh(["horde"]);
    }
    // the region file's last answer counts as the moment it was read: asked again a day later
    assert.deepEqual(w.calls.slice(2).map((c) => new URL(c.url).pathname), ["/forever/eu/region/items.csv"]);
    w.clock.sec = NOW + 48 * 3600;
    await t.refresh(["horde"]);
    assert.deepEqual(w.calls.slice(3).map((c) => new URL(c.url).pathname), ["/forever/eu/realm/normal-horde/items.csv", "/forever/eu/region/items.csv"]);
  } finally {
    w.close();
  }
});

test("a request whose address the redactor would change is not sent", async () => {
  // an account folder named like a word of the address (14, row 62a)
  const w = world({ accounts: ["normal"] });
  try {
    const r = await w.tsm.refresh(["horde"]);
    assert.deepEqual(r, [
      { key: "eu/realm/normal-horde", result: "failed", error: "The request was not sent: its address held private data." },
      { key: "eu/region", result: "fresh" },
    ]);
    assert.deepEqual(w.calls.map((c) => new URL(c.url).pathname), ["/forever/eu/region/items.csv"]);
    assert.deepEqual(w.logs.map((l) => l.url), ["https://public-data.tradeskillmaster.com/forever/eu/region/items.csv"], "and nothing is logged for it");
    assert.equal(w.tsm.data(HORDE), null);
    // it waits like any failure
    w.clock.sec += 30 * 60 - 1;
    await w.tsm.refresh(["horde"]);
    assert.equal(w.calls.length, 1);
  } finally {
    w.close();
  }
});

test("a validator in the state file that is not well formed is not sent, also with the data held", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde"]);
    editJson(stateFile(w), (s) => {
      s.files["eu/realm/normal-horde"].etag = '"abc"\r\nX-Evil: 1';
      s.files["eu/realm/normal-horde"].lastModified = "Mon, 23 Nov 2026 10:05:00 GMT\r\nX-Evil: 1";
      s.files["eu/region"].etag = '"other-1"';
    });
    w.clock.sec = NOW + 24 * 3600;
    await w.make().refresh(["horde"]);
    assert.equal(w.calls.length, 4);
    assert.deepEqual(Object.keys(headersOf(w.calls[2])).sort(), ["Accept", "User-Agent"]);
    // a well formed one is: the check reads the value, it does not drop every edited state
    assert.equal(headersOf(w.calls[3])["If-None-Match"], '"other-1"');
    assert.equal(headersOf(w.calls[3])["If-Modified-Since"], "Mon, 23 Nov 2026 10:05:00 GMT");
  } finally {
    w.close();
  }
});

test("a stored file that is not what the helper wrote counts as absent: kind, row shape, order, range, date", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde"]);
    const good = { horde: fs.readFileSync(hordeFile(w), "utf8"), region: fs.readFileSync(regionFile(w), "utf8") };
    const fresh = (): TsmData => w.make();
    assert.equal((fresh().data(HORDE) as RealmData).items.length, 4);
    assert.equal((fresh().data(REGION) as RegionData).items.length, 3);
    const realmCases: Array<[string, (d: any) => void]> = [
      ["the region file's kind", (d) => { d.kind = "region"; }],
      ["no kind", (d) => { delete d.kind; }],
      ["another version", (d) => { d.v = 2; }],
      ["a row of six", (d) => { d.items[0].push(0); }],
      ["a row of four", (d) => { d.items[0].pop(); }],
      ["a row that is no array", (d) => { d.items[0] = { 0: 774 }; }],
      ["items no array", (d) => { d.items = { length: 0 }; }],
      ["no rows", (d) => { d.items = []; }],
      ["ids out of order", (d) => { d.items.reverse(); }],
      ["an id twice", (d) => { d.items[1][0] = d.items[0][0]; }],
      ["id 0", (d) => { d.items[0][0] = 0; }],
      ["id 2^31", (d) => { d.items[3][0] = 2 ** 31; }],
      ["a price of -1", (d) => { d.items[0][1] = -1; }],
      ["a price of -2", (d) => { d.items[0][2] = -2; }],
      ["a price above 2^40", (d) => { d.items[0][2] = 2 ** 40 + 1; }],
      ["a price of 2^53-1", (d) => { d.items[0][4] = 2 ** 53 - 1; }],
      ["a price of 1.5", (d) => { d.items[0][1] = 1.5; }],
      ["a price as text", (d) => { d.items[0][3] = "900"; }],
      ["a price of null", (d) => { d.items[0][3] = null; }],
      ["updatedAt 0", (d) => { d.updatedAt = 0; }],
      ["updatedAt ten years ahead", (d) => { d.updatedAt = NOW + 10 * 365 * 86400; }],
      ["updatedAt a day and a second ahead", (d) => { d.updatedAt = NOW + 86401; }],
      ["updatedAt as text", (d) => { d.updatedAt = String(NOW); }],
      ["bad as text", (d) => { d.bad = "0"; }],
    ];
    for (const [name, f] of realmCases) {
      fs.writeFileSync(hordeFile(w), good.horde);
      editJson(hordeFile(w), f);
      const t = fresh();
      assert.equal(t.data(HORDE), null, name);
      assert.equal(t.filesFor("Horde")!.realmData, null, name);
    }
    fs.writeFileSync(hordeFile(w), good.horde);
    const regionCases: Array<[string, (d: any) => void]> = [
      ["the realm file's kind", (d) => { d.kind = "realm"; }],
      ["a row of five", (d) => { d.items[0].pop(); }],
      ["ids out of order", (d) => { d.items.reverse(); }],
      ["rates no boolean", (d) => { d.rates = 1; }],
      ["a sale rate of 1001 thousandths", (d) => { d.items[0][4] = 1001; }],
      ["a sale rate of 5000", (d) => { d.items[0][4] = 5000; }],
      ["a sale rate of -1 with the figures in", (d) => { d.items[0][4] = -1; }],
      ["a sale rate of -2", (d) => { d.items[0][4] = -2; }],
      ["sold a day above a million", (d) => { d.items[0][5] = 1000000001; }],
      ["sold a day 2^40", (d) => { d.items[0][5] = 2 ** 40; }],
      ["sold a day -1 with the figures in", (d) => { d.items[0][5] = -1; }],
      ["a figure with the figures left out", (d) => { d.rates = false; }],
      ["a price above 2^40", (d) => { d.items[0][1] = 2 ** 40 + 1; }],
      ["a price of -1", (d) => { d.items[0][3] = -1; }],
      ["updatedAt 0", (d) => { d.updatedAt = 0; }],
      ["updatedAt ten years ahead", (d) => { d.updatedAt = NOW + 10 * 365 * 86400; }],
    ];
    for (const [name, f] of regionCases) {
      fs.writeFileSync(regionFile(w), good.region);
      editJson(regionFile(w), f);
      const t = fresh();
      assert.equal(t.data(REGION), null, name);
      // the book of a question then goes without the region file, and validates
      const book = t.book({ character: { faction: "Horde", realm: "Synthetic" } }, null)!;
      assert.equal(book.region, undefined, name);
      assert.deepEqual(validate("prices", book), [], name);
    }
    // what stays: the edge of every range, the figures left out as the parser leaves them, and unknown keys, which are dropped
    fs.writeFileSync(regionFile(w), good.region);
    editJson(regionFile(w), (d) => {
      d.items = [[1, 0, 2 ** 40, 0, 0, 0], [2 ** 31 - 1, 1, 1, 1, 1000, 1000000000]];
      d.updatedAt = NOW + 86400;
      d.name = "<script>alert(1)</script>";
    });
    assert.deepEqual(fresh().data(REGION), { v: 1, kind: "region", updatedAt: NOW + 86400, bad: 0, rates: true, items: [[1, 0, 2 ** 40, 0, 0, 0], [2 ** 31 - 1, 1, 1, 1, 1000, 1000000000]] });
    editJson(regionFile(w), (d) => {
      d.rates = false;
      d.items = [[5, 1, 1, 1, -1, -1]];
    });
    assert.deepEqual((fresh().data(REGION) as RegionData).items, [[5, 1, 1, 1, -1, -1]]);
    // a file that counts as absent is asked for again without a validator: there is nothing to keep
    fs.writeFileSync(hordeFile(w), "{}");
    w.clock.sec = NOW + 3 * 3600;
    const t = fresh();
    await t.refresh(["horde"]);
    assert.deepEqual(Object.keys(headersOf(w.calls[2])).sort(), ["Accept", "User-Agent"]);
    assert.equal((t.data(HORDE) as RealmData).items.length, 4);
  } finally {
    w.close();
  }
});

test("refused and the old data stays: not 200, not CSV by its header row, over the size cap, too many bad rows", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde"]);
    const before = JSON.stringify(w.tsm.data(HORDE));
    const cases: Array<[() => Response, RegExp, string]> = [
      [() => new Response("<html>blocked</html>", { status: 403 }), /HTTP 403/, "failed"],
      [() => new Response("<html>gone</html>", { status: 404 }), /HTTP 404/, "failed"],
      [() => new Response(null, { status: 302, headers: { location: "https://evil.example/items.csv" } }), /another address/, "failed"],
      [() => new Response(null, { status: 301, headers: { location: "https://public-data.tradeskillmaster.com/v2/items.csv" } }), /another address/, "failed"],
      [() => csvReply("<!doctype html><html><body>Sign in</body></html>"), /columns this helper knows/, "refused"],
      [() => csvReply(realmCsv(REALM_ROWS, "itemId,name,price")), /columns this helper knows/, "refused"],
      [() => csvReply(realmCsv(["x,A,1,1,1,1,z", `1,B,1,1,1,1,${STAMP}`])), /Too many rows .* \(1 of 2\)/, "refused"],
      [() => csvReply(realmCsv([])), /no rows/, "refused"],
      [() => csvReply(REALM_HEADER.join(",") + "\n" + "x".repeat(TSM_LIMITS.maxBytes)), /larger than 16 MB/, "refused"],
      [() => csvReply(realmCsv(REALM_ROWS), { "content-length": String(TSM_LIMITS.maxBytes + 1) }), /larger than 16 MB/, "refused"],
    ];
    for (const [reply, message, result] of cases) {
      w.clock.sec += 48 * 3600;
      const n = w.calls.length;
      w.routes.reply = (url) => (url.includes("/region/") ? new Response(null, { status: 304 }) : reply());
      const r = (await w.tsm.refresh(["horde"]))[0];
      assert.equal(r.result, result, String(message));
      assert.match(r.error ?? "", message);
      assert.equal(JSON.stringify(w.tsm.data(HORDE)), before, `the old data stays: ${message}`);
      assert.equal(w.calls.filter((c, i) => i >= n && c.url.includes("normal-horde")).length, 1, "one request, no redirect followed");
      assert.ok(w.calls.every((c) => new URL(c.url).hostname === TSM_HOST));
      const st = w.tsm.status().find((s) => s.kind === "realm")!;
      assert.match(st.error ?? "", message);
      assert.equal(st.items, 4);
    }
    assert.equal(TSM_LIMITS.maxBytes, 16 * 1024 * 1024);
    // a refused answer is still an answer: the old validators are sent next time, so a file that is unchanged is not read twice
    assert.equal(headersOf(w.calls[w.calls.length - 2])["If-None-Match"], '"abc123"');
  } finally {
    w.close();
  }
});

test("an unexpected 304 to a request that was not conditional is a failure", async () => {
  const w = world();
  try {
    w.routes.reply = () => new Response(null, { status: 304 });
    const r = await w.tsm.refresh(["horde"]);
    assert.deepEqual(r.map((x) => x.result), ["failed", "failed"]);
    assert.equal(w.tsm.data(HORDE), null);
  } finally {
    w.close();
  }
});

test("the region file without its sale figures is kept and the page is told", async () => {
  const w = world();
  try {
    w.routes.reply = (url) => csvReply(url.includes("/region/") ? regionCsv([`2840,Copper Bar,1100,1050,950,41.2,8200.5,${STAMP}`]) : realmCsv(REALM_ROWS));
    await w.tsm.refresh(["horde"]);
    const region = w.tsm.data(REGION) as RegionData;
    assert.equal(region.rates, false);
    assert.match(w.tsm.status().find((s) => s.kind === "region")!.error ?? "", /sale figures no longer fit/);
    const book = w.tsm.book({ character: { faction: "Horde", realm: "Synthetic" } }, null)!;
    const e = (book.items as Array<Record<string, any>>).find((x) => x.id === 2840)!;
    assert.deepEqual(e.tsm, { from: "public", market: 1000, recent: 980, historical: 950, regionMarket: 1100, regionHistorical: 1050, regionSale: 950 });
  } finally {
    w.close();
  }
});

test("every request is logged: host and path, status, bytes; no header, nothing else", async () => {
  const w = world();
  try {
    await w.tsm.refresh(["horde"]);
    w.clock.sec = NOW + 3 * 3600;
    w.routes.reply = () => new Response(null, { status: 304 });
    await w.tsm.refresh(["horde"]);
    w.clock.sec += 3 * 3600;
    w.routes.reply = () => new Response("no", { status: 429 });
    await w.tsm.refresh(["horde"]);
    assert.equal(w.logs.length, w.calls.length);
    assert.deepEqual(w.logs.map((l) => [l.url, l.method, l.status, l.bytes, l.body, l.received]), [
      ["https://public-data.tradeskillmaster.com/forever/eu/realm/normal-horde/items.csv", "GET", 200, 0, "", Buffer.byteLength(realmCsv(REALM_ROWS))],
      ["https://public-data.tradeskillmaster.com/forever/eu/region/items.csv", "GET", 200, 0, "", Buffer.byteLength(regionCsv(REGION_ROWS))],
      ["https://public-data.tradeskillmaster.com/forever/eu/realm/normal-horde/items.csv", "GET", 304, 0, "", 0],
      ["https://public-data.tradeskillmaster.com/forever/eu/realm/normal-horde/items.csv", "GET", 429, 0, "", undefined],
    ]);
    for (const l of w.logs) {
      assert.deepEqual(Object.keys(l).filter((k) => k !== "received").sort(), ["body", "bytes", "durationMs", "id", "method", "redactions", "sha256", "status", "ts", "url"]);
      assert.ok(!JSON.stringify(l).includes("abc123"), "no request header is logged");
    }
  } finally {
    w.close();
  }
});

test("the status the page shows: per file when it was checked and fetched, how old the data is, how many items", async () => {
  const w = world();
  try {
    assert.deepEqual(w.tsm.status(), []);
    await w.tsm.refresh(["horde"]);
    assert.deepEqual(w.tsm.status(), [
      { file: "eu, normal, Horde", kind: "realm", checkedAt: NOW, fetchedAt: NOW, updatedAt: STAMP_SEC, items: 4, error: null },
      { file: "eu, region", kind: "region", checkedAt: NOW, fetchedAt: NOW, updatedAt: STAMP_SEC, items: 3, error: null },
    ]);
    // another realm type has its own files and its own times
    w.cfg.tsmRealm = "pvp";
    assert.deepEqual(w.tsm.status().map((s) => s.file), ["eu, region"]);
    await w.tsm.refresh(["alliance"]);
    assert.deepEqual(w.calls.map((c) => new URL(c.url).pathname).slice(2), ["/forever/eu/realm/pvp-alliance/items.csv"]);
  } finally {
    w.close();
  }
});

// ---------------------------------------------------------------------------------------------
// which characters

test("factions: the characters whose snapshot was saved in the last 30 days", () => {
  const snap = (faction: unknown, savedAt: number) => ({ savedAt, payload: { character: { faction } } });
  assert.deepEqual(seenFactions(null, NOW), []);
  assert.deepEqual(seenFactions({ snapshots: { a: snap("Horde", NOW - 30 * 86400), b: snap("Alliance", NOW - 30 * 86400 - 1) } }, NOW), ["horde"]);
  assert.deepEqual(seenFactions({ snapshots: { a: snap("Alliance", NOW), b: snap("Horde", NOW), c: snap("Horde", NOW) } }, NOW), ["horde", "alliance"]);
  assert.deepEqual(seenFactions({ snapshots: { a: snap("Neutral", NOW), b: snap(7, NOW), c: snap("horde/../x", NOW), d: { savedAt: NOW, payload: {} } } }, NOW), []);
});

// ---------------------------------------------------------------------------------------------
// the price book

const REALM: RealmData = parseRealmCsv(realmCsv(REALM_ROWS), NOW);
const REGIONDATA: RegionData = parseRegionCsv(regionCsv(REGION_ROWS), NOW);
const FILES = { region: "eu", realm: "normal", faction: "Horde", realmData: REALM, regionData: REGIONDATA };

test("book: unit is the lowest listing, else the recent price, else the market price; at is the file's date", () => {
  const b = mergePublic(null, FILES, NOW, "Synthetic")!;
  assert.deepEqual(validate("prices", b), []);
  assert.deepEqual(b, {
    v: 1,
    at: NOW,
    realm: "Synthetic",
    faction: "Horde",
    items: [
      { id: 2589, source: "tsm", unit: 35, at: STAMP_SEC, basis: "recent", tsm: { from: "public", market: 40, recent: 35, historical: 45, regionMarket: 50, saleRate: 0, soldPerDay: 0 } },
      { id: 2840, source: "tsm", unit: 900, at: STAMP_SEC, basis: "min", tsm: { from: "public", market: 1000, recent: 980, historical: 950, regionMarket: 1100, regionHistorical: 1050, regionSale: 950, saleRate: 412, soldPerDay: 8200500 } },
      { id: 2841, source: "tsm", unit: 5000, at: STAMP_SEC, basis: "market", tsm: { from: "public", market: 5000, historical: 4000 } },
    ],
    // an item only the region file has, and nothing for the realm row without any price (774)
    region: [{ id: 9999, at: STAMP_SEC, regionMarket: 400, regionSale: 380, saleRate: 1000, soldPerDay: 3100 }],
    // the realm file's three words, and the region file's own date
    public: { region: "eu", realm: "normal", faction: "Horde", regionAt: STAMP_SEC },
  });
});

test("book: a public entry replaces an older one of the TSM addon and takes over avgSell and num; scan and the other sources stay", () => {
  const game = {
    v: 1,
    at: NOW - 60,
    realm: "Synthetic",
    faction: "Horde",
    items: [
      { id: 2589, source: "auctionator", unit: 44, at: NOW - 500 },
      { id: 2840, source: "scan", unit: 880, at: NOW - 300, qty: 40 },
      // asked before the file's date: the file's entry is the newer one
      { id: 2840, source: "tsm", unit: 905, at: STAMP_SEC - 60, basis: "min", tsm: { market: 1010, avgSell: 990, num: 12, regionSale: 1 } },
      { id: 2840, source: "vendor", unit: 2000, at: NOW - 9000 },
      { id: 3000, source: "tsm", unit: 70, at: NOW - 60, basis: "recent", tsm: { recent: 70 } },
      { id: 9999, source: "tsm", unit: 420, at: NOW - 60, basis: "market" },
    ],
  };
  const before = JSON.stringify(game);
  const b = mergePublic(game, FILES, NOW)!;
  assert.equal(JSON.stringify(game), before, "the game's book is not changed");
  assert.deepEqual(validate("prices", b), []);
  const items = b.items as Array<Record<string, any>>;
  assert.deepEqual(items.map((e) => `${e.id}/${e.source}`), ["2589/tsm", "2589/auctionator", "2840/scan", "2840/tsm", "2840/vendor", "2841/tsm", "3000/tsm", "9999/tsm"]);
  const copper = items.find((e) => e.id === 2840 && e.source === "tsm")!;
  assert.equal(copper.unit, 900);
  assert.equal(copper.at, STAMP_SEC);
  assert.deepEqual(copper.tsm, { from: "public", market: 1000, recent: 980, historical: 950, regionMarket: 1100, regionHistorical: 1050, regionSale: 950, saleRate: 412, soldPerDay: 8200500, avgSell: 990, num: 12 });
  assert.deepEqual(items.find((e) => e.id === 2840 && e.source === "scan"), game.items[1]);
  // items the realm file does not price keep the addon's entry; the region file's values travel beside it
  assert.deepEqual(items.find((e) => e.id === 3000), game.items[4]);
  assert.deepEqual(items.find((e) => e.id === 9999), game.items[5]);
  assert.deepEqual(b.region, [{ id: 9999, at: STAMP_SEC, regionMarket: 400, regionSale: 380, saleRate: 1000, soldPerDay: 3100 }]);
  assert.equal(b.at, NOW - 60);
  assert.equal(items.filter((e) => e.source === "tsm" && e.id === 2840).length, 1, "one tsm entry per item");
});

test("book: of an entry of the TSM addon and the file's the newer wins, the file's on a tie", () => {
  const addon = (at: number) => ({ id: 2840, source: "tsm", unit: 905, at, basis: "min", tsm: { market: 1010, avgSell: 990, num: 12 } });
  const merged = (at: number) => mergePublic({ v: 1, at: NOW, realm: "Synthetic", faction: "Horde", items: [addon(at)] }, FILES, NOW)!;
  const tsmOf = (b: Record<string, unknown>, id: number) => (b.items as Array<Record<string, any>>).filter((e) => e.id === id && e.source === "tsm");
  // asked a second after the file's date: the addon's entry stays as the game gave it, and the file's is not added
  const newer = merged(STAMP_SEC + 1);
  assert.deepEqual(validate("prices", newer), []);
  assert.deepEqual(tsmOf(newer, 2840), [addon(STAMP_SEC + 1)]);
  // the region file's values of that item travel beside it, as for every item without an entry from the file
  assert.deepEqual((newer.region as Array<Record<string, unknown>>).map((r) => r.id), [2840, 9999]);
  assert.deepEqual((newer.region as Array<Record<string, unknown>>)[0], { id: 2840, at: STAMP_SEC, regionMarket: 1100, regionHistorical: 1050, regionSale: 950, saleRate: 412, soldPerDay: 8200500 });
  // the other items still come from the file, which is named
  assert.equal(tsmOf(newer, 2589)[0].tsm.from, "public");
  assert.deepEqual(newer.public, { region: "eu", realm: "normal", faction: "Horde", regionAt: STAMP_SEC });
  // the same moment, or before: the file's entry
  for (const at of [STAMP_SEC, STAMP_SEC - 1]) {
    const older = merged(at);
    assert.deepEqual(validate("prices", older), []);
    assert.deepEqual(tsmOf(older, 2840).map((e) => [e.unit, e.at, e.tsm.from, e.tsm.avgSell, e.tsm.num]), [[900, STAMP_SEC, "public", 990, 12]]);
    assert.deepEqual((older.region as Array<Record<string, unknown>>).map((r) => r.id), [9999]);
  }
});

test("book: the region file alone gives region rows and no entry; no file gives the book back as it was", () => {
  const only = mergePublic(null, { ...FILES, realmData: null }, NOW)!;
  assert.deepEqual(validate("prices", only), []);
  assert.deepEqual(only.items, []);
  assert.equal(only.public, undefined);
  assert.deepEqual((only.region as Array<{ id: number }>).map((r) => r.id), [2589, 2840, 9999]);
  const game = { v: 1, at: NOW, items: [] };
  assert.equal(mergePublic(game, { ...FILES, realmData: null, regionData: null }, NOW), game);
  assert.equal(mergePublic(null, { ...FILES, realmData: null, regionData: null }, NOW), null);
  const noRegion = mergePublic(null, { ...FILES, regionData: null }, NOW)!;
  assert.deepEqual(validate("prices", noRegion), []);
  assert.equal(noRegion.region, undefined);
  assert.deepEqual(noRegion.public, { region: "eu", realm: "normal", faction: "Horde" });
});

test("book: the file of the snapshot's own faction, never the other one", async () => {
  const w = world();
  try {
    w.routes.reply = (url) => csvReply(url.includes("/region/") ? regionCsv(REGION_ROWS) : url.includes("alliance") ? realmCsv([`2840,Copper Bar,7,7,7,7,${STAMP}`]) : realmCsv(REALM_ROWS));
    await w.tsm.refresh(["horde", "alliance"]);
    const horde = w.tsm.book({ character: { faction: "Horde", realm: "Synthetic" } }, null)!;
    const alliance = w.tsm.book({ character: { faction: "Alliance", realm: "Synthetic" } }, null)!;
    assert.equal((horde.items as Array<Record<string, any>>).find((e) => e.id === 2840)!.unit, 900);
    assert.equal((alliance.items as Array<Record<string, any>>).find((e) => e.id === 2840)!.unit, 7);
    assert.deepEqual(alliance.public, { region: "eu", realm: "normal", faction: "Alliance", regionAt: STAMP_SEC });
    assert.deepEqual(validate("prices", alliance), []);
    const given = { v: 1, at: NOW, items: [] };
    assert.equal(w.tsm.book({ character: { faction: "Neutral" } }, given), given);
    assert.equal(w.tsm.book(null, given), given);
    assert.equal(w.tsm.book({ character: {} }, null), null);
  } finally {
    w.close();
  }
});

test("book: 7,500 made-up rows give a book that validates, and the committed price fixture names the realm Synthetic", () => {
  const rows = Array.from({ length: 7500 }, (_, i) => `${i + 1},Item ${i},${1000 + i},${900 + i},${950 + i},${980 + i},${STAMP}`);
  const big = parseRealmCsv(realmCsv(rows), NOW);
  const b = mergePublic(null, { ...FILES, realmData: big, regionData: null }, NOW)!;
  assert.equal((b.items as unknown[]).length, 7500);
  assert.deepEqual(validate("prices", b), []);
  // the committed fixtures are synthetic: their realm is "Synthetic" and they name no price file of a real realm
  const fx = readJson("codec", "valid-prices-public.json");
  assert.equal(fx.realm, "Synthetic");
});

test("a response body that never finishes being discarded does not hold the next file or the next look", async () => {
  const w = world();
  try {
    // discarding a body can hang (here: a stream whose cancel never settles); the refusal must not wait for it
    const stuck = (status: number, headers: Record<string, string> = {}): Response =>
      new Response(new ReadableStream({ cancel: () => new Promise<void>(() => {}) }), { status, headers });
    w.routes.reply = () => stuck(503);
    const first = await Promise.race([w.tsm.refresh(["horde"]), new Promise<string>((r) => setTimeout(() => r("held"), 2000))]);
    assert.notEqual(first, "held");
    assert.deepEqual((first as Array<{ result: string }>).map((r) => r.result), ["failed", "failed"]);
    w.clock.sec += 3600;
    w.routes.reply = () => stuck(200, { "content-length": String(17 * 1024 * 1024) });
    const second = await Promise.race([w.tsm.refresh(["horde"]), new Promise<string>((r) => setTimeout(() => r("held"), 2000))]);
    assert.notEqual(second, "held");
    assert.deepEqual((second as Array<{ result: string }>).map((r) => r.result), ["refused", "refused"]);
  } finally {
    w.close();
  }
});
