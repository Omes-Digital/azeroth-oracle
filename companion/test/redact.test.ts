import { test } from "node:test";
import assert from "node:assert/strict";
import * as crypto from "node:crypto";
import * as fs from "node:fs";
import * as path from "node:path";
import { makeKeyScrubber, makeRedactor, redactJsonBody, totalCount } from "../src/redact.ts";
import { logOutbound, prepareOutbound, setOutboundLog } from "../src/outlog.ts";
import { readJson, rmrf, tmpDir } from "./support.ts";

const KEY = 'sk-or-v1-SECRET"key\\9f8e7d';
const MAC_WOW = "/Applications/World of Warcraft/_classic_";
const MAC_HOME = "/Users/alexdoe";
const WIN_WOW = "C:\\Program Files (x86)\\World of Warcraft\\_classic_";
const WIN_HOME = "C:\\Users\\Tester";
const ACCOUNTS = ["WOWACC77", "12345678#1"];
const BTAGS = ["Thrall#1234", "Ärger#12345"];

const mac = makeRedactor({ accounts: ACCOUNTS, home: MAC_HOME, wowDir: MAC_WOW, key: KEY, platform: "darwin" });
const win = makeRedactor({ accounts: ACCOUNTS, home: WIN_HOME, wowDir: WIN_WOW, key: KEY, platform: "win32" });

/** A string in the forms it can take in an outbound body: plain, JSON-escaped, escaped twice. */
const forms = (s: string): string[] => {
  const once = JSON.stringify(s).slice(1, -1);
  const twice = JSON.stringify(once).slice(1, -1);
  return [...new Set([s, once, twice, s.replace(/\\/g, "/")])];
};

test("the API key is replaced first, in plain, JSON-escaped and URL-encoded form", () => {
  for (const f of [KEY, JSON.stringify(KEY).slice(1, -1), encodeURIComponent(KEY)]) {
    const r = mac(`Authorization: Bearer ${f} and again ${f}`);
    assert.equal(r.text, "Authorization: Bearer [key] and again [key]");
    assert.equal(r.counts.key, 2);
  }
  assert.equal(makeRedactor({ accounts: [], home: "", wowDir: null, key: null, platform: "linux" })("nothing here").text, "nothing here");
});

test("macOS: wowDir with a space, its forward-slash and JSON forms, the home folder, account names", () => {
  const r = mac(`open ${MAC_WOW}/WTF/Account/WOWACC77/SavedVariables/AzerothOracle.lua and ${MAC_HOME}/notes.txt, acct 12345678#1`);
  assert.equal(r.text, "open [path]/WTF/Account/[account]/SavedVariables/AzerothOracle.lua and [path]/notes.txt, acct [account]");
  assert.equal(r.counts.path, 2);
  assert.equal(r.counts.account, 2);
  assert.equal(mac("/Applications/World%20of%20Warcraft/_classic_/WTF").text, "[path]/WTF");
});

test("Windows: backslash, forward-slash, JSON-escaped, double-escaped and lowercase forms of wowDir and home", () => {
  const variants = [
    ...forms(WIN_WOW),
    WIN_WOW.toLowerCase(),
    WIN_WOW.toUpperCase(),
    ...forms(WIN_HOME),
    WIN_HOME.toLowerCase(),
    "C:\\\\\\\\Program Files (x86)\\\\\\\\World of Warcraft\\\\\\\\_classic_",
  ];
  for (const v of variants) {
    const r = win(`x ${v}\\WTF y`);
    assert.ok(!r.text.includes("Program Files") && !r.text.includes("Tester") && !r.text.toLowerCase().includes("world of warcraft"), `${v} -> ${r.text}`);
    assert.ok(r.text.includes("[path]"), v);
  }
});

test("Windows account folder names are matched case-insensitively; macOS ones are not", () => {
  assert.equal(win("folder wowacc77 here").text, "folder [account] here");
  assert.equal(mac("folder wowacc77 here").text, "folder wowacc77 here");
});

test("numeric account ids and BattleTags, plain and inside longer text", () => {
  assert.equal(mac("id 98765432#2 and 123456#12.").text, "id [account] and [account].");
  for (const b of BTAGS) assert.equal(mac(`player ${b}, hello`).text, "player [battletag], hello");
  assert.equal(mac("Ärger#12345").counts.battletag, 1);
  // not tags: too few digits, too short a name, item numbers
  assert.equal(mac("Thrall#12 ab#1234 item #12345").text, "Thrall#12 ab#1234 item #12345");
});

test("path patterns: unix prefixes, ~/, drive letters in both slash styles, UNC, JSON-escaped forms", () => {
  const cases: Array<[string, string]> = [
    ["see /Users/someone/Documents/x.lua now", "see [path] now"],
    ["/home/u/.wine/drive_c/a", "[path]"],
    ["/Volumes/Data/WoW", "[path]"],
    ["/private/var/folders/x", "[path]"],
    ["/mnt/c/Games", "[path]"],
    ["/run/media/u/disk", "[path]"],
    ["/tmp/x", "[path]"],
    ["~/Library/x", "[path]"],
    ["D:\\Games\\WoW\\file.lua", "[path]"],
    ["D:\\\\Games\\\\WoW\\\\file.lua", "[path]"],
    ["E:/Games/WoW", "[path]"],
    ["\\\\server\\share\\folder\\f.lua", "[path]"],
    ["\\\\\\\\server\\\\share\\\\f.lua", "[path]"],
  ];
  for (const [input, want] of cases) assert.equal(mac(input).text, want, input);
});

test("ordinary text and URLs are left alone", () => {
  for (const s of ["https://openrouter.ai/api/v1/chat/completions", "http://127.0.0.1:4747/api/status", "Level 24 warrior, Blacksmithing 95/150", "a:b c:d", "10:30 pm", "https://worldofwarcraft.blizzard.com/en-us/news/1", "ratio 1:2/3"]) {
    assert.equal(mac(s).text, s, s);
  }
});

test("longest exact string first: a wowDir inside the home folder is one [path]", () => {
  const r = makeRedactor({ accounts: [], home: "/home/t", wowDir: "/home/t/Games/World of Warcraft/_classic_", key: null, platform: "linux" });
  assert.equal(r("/home/t/Games/World of Warcraft/_classic_/WTF").text, "[path]/WTF");
});

test("very short account folder names are not matched as plain text", () => {
  const r = makeRedactor({ accounts: ["ab", "a"], home: "", wowDir: null, key: null, platform: "linux" });
  assert.equal(r("a banana abacus").text, "a banana abacus");
});

test("a URL that redaction would change is detectable", () => {
  const url = "https://worldofwarcraft.blizzard.com/en-us/news/x?p=/Users/boris/secret";
  assert.notEqual(mac(url).text, url);
  assert.equal(mac("https://worldofwarcraft.blizzard.com/en-us/news/x").text, "https://worldofwarcraft.blizzard.com/en-us/news/x");
});

/** The snapshot fixture seeded with every kind of private string, inside an outbound-shaped body. */
function seededBody(wow: string, home: string, extraPaths: string[]): { body: string; seeds: string[] } {
  const snap = readJson("codec", "valid-snap.json");
  const seeds = [wow, home, ...extraPaths, ...ACCOUNTS, ...BTAGS];
  snap.zone = { at: 1795392000, name: `${wow}\\WTF\\Account\\WOWACC77` };
  snap.hidden = seeds;
  snap.quests.log[0].title = `${home}\\Documents\\notes.txt ${BTAGS[0]} ${ACCOUNTS[1]}`;
  const body = {
    model: "m/x",
    messages: [
      { role: "system", content: "static" },
      { role: "user", content: `Where to level? I am ${BTAGS[1]} in ${wow}\n\n${JSON.stringify(snap)}` },
      { role: "tool", tool_call_id: "c1", content: JSON.stringify({ file: `${extraPaths[0]}`, account: "WOWACC77" }) },
    ],
  };
  return { body: JSON.stringify(body), seeds };
}

for (const [label, red, wow, home, extra] of [
  ["macOS", mac, MAC_WOW, MAC_HOME, ["/Users/other/Library/x.lua", "C:\\Users\\Tester\\Documents\\x.lua"]],
  ["Windows", win, WIN_WOW, WIN_HOME, ["C:\\Users\\Tester\\Documents\\x.lua", "/Users/other/Library/x.lua"]],
] as const) {
  test(`seeded snapshot body, ${label}: nothing private survives, in plain, JSON-escaped or double-escaped form`, () => {
    const { body, seeds } = seededBody(wow, home, [...extra]);
    const asJson = redactJsonBody(red, body);
    const asText = red(body); // the serialized body treated as plain text
    for (const out of [asJson.text, asText.text]) {
      for (const s of seeds) {
        for (const f of forms(s)) assert.ok(!out.includes(f), `${JSON.stringify(f)} survived`);
        for (const piece of ["WOWACC77", "Thrall", "Ärger", "Tester", "alexdoe", "World of Warcraft", "Program Files", "other"]) {
          assert.ok(!out.includes(piece), `${piece} survived`);
        }
      }
    }
    assert.doesNotThrow(() => JSON.parse(asJson.text), "the redacted body is still valid JSON");
    assert.ok(totalCount(asJson.counts) >= 8);
    assert.ok(asJson.counts.battletag >= 2 && asJson.counts.account >= 3 && asJson.counts.path >= 4);
  });
}

test("redactJsonBody: valid JSON stays valid, keys are redacted, non-JSON falls back to text", () => {
  const r = redactJsonBody(mac, JSON.stringify({ [`${MAC_HOME}/k`]: "v", n: 5, a: [true, null, `${MAC_HOME}\\"q"`] }));
  assert.deepEqual(JSON.parse(r.text), { "[path]/k": "v", n: 5, a: [true, null, "[path]\\\"q\""] });
  assert.equal(redactJsonBody(mac, `not json ${MAC_HOME}/x`).text, "not json [path]/x");
});

test("prepareOutbound and logOutbound: record fields, the sent body is what the log holds, no key, no headers", () => {
  const dir = tmpDir();
  try {
    const file = path.join(dir, "data", "outbound.jsonl");
    setOutboundLog(file, makeKeyScrubber(KEY));
    const url = `https://openrouter.ai/api/v1/chat/completions?x=${MAC_HOME}/y`;
    const body = JSON.stringify({ messages: [{ role: "user", content: `${MAC_WOW} and ${BTAGS[0]}` }] });
    const p = prepareOutbound(mac, { id: "req-1", url, method: "POST", body, model: "m/x" });
    assert.equal(p.sendUrl, "https://openrouter.ai/api/v1/chat/completions?x=[path]/y");
    assert.ok(p.sendBody && !p.sendBody.includes("Warcraft") && !p.sendBody.includes("Thrall"));
    const rec = p.record;
    assert.equal(rec.bytes, Buffer.byteLength(p.sendBody!));
    assert.equal(rec.sha256, crypto.createHash("sha256").update(p.sendBody!).digest("hex"));
    assert.equal(rec.body, p.sendBody);
    assert.deepEqual(rec.redactions, { key: 0, account: 0, battletag: 1, path: 2 });
    rec.status = 200;
    rec.genId = "gen-1";
    rec.costUsd = 0.001;
    rec.durationMs = 12;
    logOutbound(rec);
    logOutbound({ ...rec, id: "req-2", body: `leaked ${KEY}` });
    const lines = fs.readFileSync(file, "utf8").trim().split("\n");
    assert.equal(lines.length, 2);
    const first = JSON.parse(lines[0]);
    assert.deepEqual(Object.keys(first).sort(), ["body", "bytes", "costUsd", "durationMs", "genId", "id", "method", "model", "redactions", "sha256", "status", "ts", "url"]);
    assert.ok(!lines[1].includes("SECRET"));
    // Windows has no POSIX modes; the per-user folder's ACL is what keeps it private there
    if (process.platform !== "win32") assert.equal(fs.statSync(file).mode & 0o777 & 0o077, 0, "not readable by others");
  } finally {
    setOutboundLog(null);
    rmrf(dir);
  }
});

test("prepareOutbound with no body (GET) logs an empty body", () => {
  const p = prepareOutbound(mac, { id: "g1", url: "https://openrouter.ai/api/v1/key", method: "GET", body: null });
  assert.equal(p.sendBody, null);
  assert.equal(p.record.bytes, 0);
});
