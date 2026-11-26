// The helper side of the fix pass after the review of the whole stack (H2 to H4, row 71, the fill action of row 75).
// Each test began as the reviewer's probe and failed before the fix.
import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";
import { answer, createAgentDeps } from "../src/agent.ts";
import { loadConfig } from "../src/config.ts";
import { writeAddonFile, inboxText } from "../src/inbox.ts";
import { writeFresh } from "../src/platform.ts";
import { validate } from "../src/schema.ts";
import { chatFixture, makeEnv, SNAPSHOT } from "./harness.ts";
import { fixture, repoRoot, rmrf, tmpDir } from "./support.ts";

const final = (content: unknown): any => chatFixture("chat-no-tool-call.json", (j) => (j.choices[0].message.content = typeof content === "string" ? content : JSON.stringify(content)));

test("H2: a model card keeps only copy actions, and its kind is answer", async () => {
  const e = makeEnv({});
  try {
    const card = JSON.parse(chatFixture("chat-no-tool-call.json").choices[0].message.content).cards[0];
    card.kind = "profession";
    card.actions = [
      { type: "scan", label: "Scan prices", data: { items: [999999, 2589] } },
      { type: "tomtom_waypoint", label: "Waypoint", requires: "TomTom", data: { title: "There", map: 1429, x: 4000, y: 5000 } },
      { type: "auctionator_list", label: "List", requires: "Auctionator", data: { name: "x", items: [{ name: "Linen Cloth", qty: 1 }] } },
      { type: "fill", label: "Copper Bar", data: { text: "how much is copper bar" } },
      { type: "copy", label: "Copy", data: { text: "x" } },
      { type: "ask_reload", label: "Ask", data: { question: "q" } },
    ];
    e.fake.chat.push(chatFixture("chat-tool-call.json"), final({ cards: [card] }));
    const r = await answer({ question: "q", snapshot: SNAPSHOT }, e.deps);
    const c = (r.payload.cards as any[])[0];
    assert.deepEqual(c.actions.map((a: any) => a.type), ["copy"]);
    assert.equal(c.kind, "answer");
  } finally {
    rmrf(e.dir);
  }
});

test("row 75: the fill action is valid with a text of 1 to 500 characters, in both twins", () => {
  const card = (text: unknown) => ({
    v: 1, kind: "help", title: "t", at: 1795392000, sections: [], sources: [{ name: "x" }], warnings: [],
    actions: [{ type: "fill", label: "Copper Bar", data: { text } }],
  });
  assert.deepEqual(validate("card", card("how much is copper bar")), []);
  assert.notDeepEqual(validate("card", card("")), []);
  assert.notDeepEqual(validate("card", card("a".repeat(501))), []);
  assert.notDeepEqual(validate("card", card(5)), []);
});

test("H3: a link at the old temp name is never followed; the temp name is new each time and opened exclusively", async () => {
  const root = tmpDir("stack-h3");
  try {
    const addon = path.join(root, "game", "AzerothOracle");
    fs.mkdirSync(addon, { recursive: true });
    const outside = path.join(root, "outside.txt");
    fs.writeFileSync(outside, "ORIGINAL\n");
    fs.symlinkSync(outside, path.join(addon, `Inbox.lua.tmp-${process.pid}`));
    const text = inboxText({ id: "q1795392050-7", answer: "AO1.cards.10.0a1b2c3d.QUJD", answeredAt: 1795392050 });
    await writeAddonFile(addon, "Inbox.lua", text);
    assert.equal(fs.readFileSync(outside, "utf8"), "ORIGINAL\n");
    const st = fs.lstatSync(path.join(addon, "Inbox.lua"));
    assert.equal(st.isSymbolicLink(), false);
    assert.equal(st.isFile(), true);
    assert.equal(fs.readFileSync(path.join(addon, "Inbox.lua"), "utf8"), text);
    // writeFresh: a random name beside the target, a plain new file
    const target = path.join(root, "state.json");
    const a = writeFresh(target, "one", { mode: 0o600 });
    const b = writeFresh(target, "two", { mode: 0o600 });
    assert.notEqual(a, b);
    for (const t of [a, b]) {
      assert.equal(path.dirname(t), root);
      assert.match(path.basename(t), /^state\.json\.tmp-[0-9a-f]{16}$/);
      assert.equal(fs.lstatSync(t).isFile(), true);
    }
    assert.equal(fs.readFileSync(b, "utf8"), "two");
  } finally {
    rmrf(root);
  }
});

test("H3: every writer that writes a temp file and renames it uses writeFresh", () => {
  for (const file of ["inbox.ts", "settings.ts", "models.ts", "tsmdata.ts"]) {
    const src = fs.readFileSync(path.join(repoRoot, "companion", "src", file), "utf8");
    assert.equal(src.includes(".tmp-${process.pid}"), false, file);
    assert.ok(src.includes("writeFresh("), file);
  }
});

test("H4: the redactor reads the account folders again after a minute and redacts a new one", async () => {
  const root = tmpDir("stack-h4");
  try {
    const home = path.join(root, "home");
    const wow = path.join(root, "wow", "_forever_");
    fs.mkdirSync(path.join(wow, "WTF", "Account", "OLDACCOUNT"), { recursive: true });
    const platform = { platform: "darwin", env: {}, homedir: home };
    const cfg = loadConfig({ ORACLE_CONFIG_DIR: path.join(home, "cfg"), ORACLE_DATA_DIR: path.join(home, "data") }, platform, { dotenvFile: null });
    cfg.wowDir = wow;
    const listing = fs.readFileSync(fixture("openrouter", "models.json"), "utf8");
    let ms = 1795392000000;
    const deps = await createAgentDeps(cfg, { fetch: async () => new Response(listing, { status: 200 }), platform, env: {}, now: () => ms });
    assert.equal(deps.redact("zone OLDACCOUNT and NEWACCOUNT").text, "zone [account] and NEWACCOUNT");
    fs.mkdirSync(path.join(wow, "WTF", "Account", "NEWACCOUNT"));
    ms += 30_000;
    assert.equal(deps.redact("zone OLDACCOUNT and NEWACCOUNT").text, "zone [account] and NEWACCOUNT", "within the minute the list is not read again");
    ms += 31_000;
    assert.equal(deps.redact("zone OLDACCOUNT and NEWACCOUNT").text, "zone [account] and [account]");
  } finally {
    rmrf(root);
  }
});

test("row 71: the helper's page and its messages name the addon window's controls, never a typed command", () => {
  for (const rel of ["companion/public/index.html", "companion/public/app.js", "companion/src/server.ts"]) {
    const text = fs.readFileSync(path.join(repoRoot, rel), "utf8");
    assert.equal(/\/oracle\b/.test(text), false, `${rel} names /oracle`);
    assert.equal(/\/reload\b/.test(text), false, `${rel} names /reload`);
  }
});
