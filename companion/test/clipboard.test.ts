// The clipboard bridge (12.10): a question copied in the game is answered and the answer put on the clipboard. These
// tests drive the real server and agent with a fake clipboard; the real watchers are checked by
// `companion/scripts/clipboard-live.ts` on the system that has them.

import { test } from "node:test";
import assert from "node:assert/strict";
import { ASK_LINE, clipboardCommands, ClipboardBridge, DENIED, MAC_WATCH, MAC_WRITE, OTHER, winWatch, winWrite } from "../src/clipboard.ts";
import { cardLine, errorAnswer } from "../src/inbox.ts";
import type { ClipboardIo } from "../src/clipboard.ts";
import { decode, encode } from "../src/codec.ts";
import { loadUserConfig } from "../src/settings.ts";
import { chatFixture } from "./harness.ts";
import { makeKit, queueAnswer } from "./serverkit.ts";
import { readJson, readText } from "./support.ts";

const ASK = readText("codec", "valid-ask.ao1").replace(/\s+/g, "");
const ASK_PAYLOAD = readJson("codec", "valid-ask.json");

/** A clipboard that records what is written and lets a test print watcher lines. */
function fakeClipboard() {
  const c = {
    watching: 0,
    starts: 0,
    writes: [] as string[],
    /** What the writer finds on the clipboard: true while a question is there. */
    question: true,
    fail: false,
    line: (_l: string): void => {},
    exit: (_c: number | null): void => {},
    io: null as unknown as ClipboardIo,
  };
  c.io = {
    watch(onLine, onExit) {
      c.starts++;
      c.watching++;
      c.line = onLine;
      c.exit = (code) => {
        c.watching--;
        onExit(code);
      };
      return () => {
        c.watching--;
        c.line = () => {};
      };
    },
    async write(text) {
      if (c.fail) throw new Error("writer failed");
      if (!c.question) return false;
      c.writes.push(text);
      return true;
    },
  };
  return c;
}

const until = async (cond: () => boolean, what: string): Promise<void> => {
  for (let i = 0; i < 400 && !cond(); i++) await new Promise((r) => setTimeout(r, 5));
  assert.ok(cond(), what);
};

const askText = (question: string): string => encode("ask", { ...ASK_PAYLOAD, question });

test("off by default: no watcher runs, the page says so, and the setting is the player's to turn on", async () => {
  const clip = fakeClipboard();
  const k = await makeKit({ clipboard: clip.io });
  try {
    assert.equal(clip.starts, 0);
    const s = (await k.call("GET", "/api/settings")).json;
    assert.equal(s.clipboardBridge, false);
    assert.equal(s.clipboardBridgeAvailable, true);
    assert.deepEqual((await k.call("GET", "/api/status")).json.bridge, { on: false, available: true, running: false });
    const on = await k.call("POST", "/api/settings", { clipboardBridge: true });
    assert.equal(on.status, 200);
    assert.equal(on.json.clipboardBridge, true);
    assert.equal(clip.watching, 1);
    assert.equal(loadUserConfig(k.e.cfg.configDir).clipboardBridge, true);
    assert.equal((await k.call("POST", "/api/settings", { clipboardBridge: "yes" })).json.error.code, "bad_value");
    const off = await k.call("POST", "/api/settings", { clipboardBridge: false });
    assert.equal(off.json.clipboardBridge, false);
    assert.equal(clip.watching, 0);
    assert.equal(loadUserConfig(k.e.cfg.configDir).clipboardBridge, false);
  } finally {
    await k.close();
  }
});

test("a system without a bridge refuses to turn it on", async () => {
  const k = await makeKit({ clipboard: null });
  try {
    assert.equal((await k.call("GET", "/api/settings")).json.clipboardBridgeAvailable, false);
    const r = await k.call("POST", "/api/settings", { clipboardBridge: true });
    assert.equal(r.status, 400);
    assert.equal(r.json.error.field, "clipboardBridge");
    assert.equal(loadUserConfig(k.e.cfg.configDir).clipboardBridge, undefined);
  } finally {
    await k.close();
  }
});

test("a copied question is answered once and the answer goes on the clipboard; copying it again costs nothing", async () => {
  const clip = fakeClipboard();
  const k = await makeKit({ clipboard: clip.io });
  try {
    await k.call("POST", "/api/settings", { clipboardBridge: true });
    queueAnswer(k.e);
    clip.line(ASK);
    await until(() => clip.writes.length === 1, "the answer is written");
    const dec = decode(clip.writes[0], "cards");
    assert.equal(dec.kind, "cards");
    assert.match(clip.writes[0], /^AO1\.cards\.[0-9]+\.[0-9a-f]{8}\.[A-Za-z0-9_-]+$/);
    assert.equal(k.e.fake.chatCalls().length, 1, "one model call");
    const st = (await k.call("GET", "/api/status")).json.bridge;
    assert.equal(st.running, true);
    assert.equal(st.last.state, "answered");
    assert.equal(st.last.question, ASK_PAYLOAD.question);
    assert.ok(st.last.costEur > 0);
    assert.equal((await k.call("GET", "/api/pending")).json.bridge.last.state, "answered", "the page's quick poll sees it too");
    // the clipboard moves on (our own answer), then the same question is copied again
    clip.line(OTHER);
    clip.line(ASK);
    await until(() => clip.writes.length === 2, "the answer is written again");
    assert.equal(clip.writes[1], clip.writes[0]);
    assert.equal(k.e.fake.chatCalls().length, 1, "no second model call");
    // the question's snapshot is kept for the page, as a pasted one
    const snaps = (await k.call("GET", "/api/status")).json.snapshots;
    assert.ok(snaps.some((s: any) => s.key === "Synthetic-Testchar" && s.origin === "paste"));
  } finally {
    await k.close();
  }
});

test("the clipboard changed before the answer was ready: nothing is overwritten until the question is copied again", async () => {
  const clip = fakeClipboard();
  const k = await makeKit({ clipboard: clip.io });
  try {
    await k.call("POST", "/api/settings", { clipboardBridge: true });
    let release!: () => void;
    const gate = new Promise<void>((r) => (release = r));
    k.e.fake.chat.push(async () => {
      await gate;
      return chatFixture("chat-no-tool-call.json");
    });
    clip.line(ASK);
    clip.line(OTHER); // the player copied something else meanwhile
    await until(() => k.e.fake.chatCalls().length === 1, "the model was called");
    release();
    await until(() => (k.e.fake.chatCalls().length === 1), "the model was called");
    await new Promise((r) => setTimeout(r, 80));
    assert.equal(clip.writes.length, 0, "the player's clipboard is left alone");
    const st = (await k.call("GET", "/api/status")).json.bridge;
    assert.equal(st.last.state, "answered");
    assert.match(st.last.note, /Copy the question in the game again/);
    clip.line(ASK);
    await until(() => clip.writes.length === 1, "the answer is written once the question is back");
    assert.equal(k.e.fake.chatCalls().length, 1);
  } finally {
    await k.close();
  }
});

test("a newer question while one is answered: only the newer answer goes on the clipboard", async () => {
  const clip = fakeClipboard();
  const k = await makeKit({ clipboard: clip.io });
  try {
    await k.call("POST", "/api/settings", { clipboardBridge: true });
    queueAnswer(k.e);
    queueAnswer(k.e);
    clip.line(askText("first question"));
    clip.line(askText("second question"));
    await until(() => k.e.fake.chatCalls().length === 2 && clip.writes.length >= 1, "both answered");
    await new Promise((r) => setTimeout(r, 50));
    assert.equal(clip.writes.length, 1);
    assert.equal((await k.call("GET", "/api/status")).json.bridge.last.question, "second question");
  } finally {
    await k.close();
  }
});

test("the same question copied twice while it is answered makes one model call", async () => {
  const clip = fakeClipboard();
  const k = await makeKit({ clipboard: clip.io });
  try {
    await k.call("POST", "/api/settings", { clipboardBridge: true });
    queueAnswer(k.e);
    clip.line(ASK);
    clip.line(ASK);
    await until(() => clip.writes.length === 1, "answered");
    await new Promise((r) => setTimeout(r, 50));
    assert.equal(k.e.fake.chatCalls().length, 1);
    assert.equal(clip.writes.length, 1);
  } finally {
    await k.close();
  }
});

test("what cannot be answered gets an error card on the clipboard, at no cost: no key, a damaged question", async () => {
  const clip = fakeClipboard();
  const k = await makeKit({ clipboard: clip.io, withKey: false });
  try {
    await k.call("POST", "/api/settings", { clipboardBridge: true });
    clip.line(ASK);
    await until(() => clip.writes.length === 1, "an error card is written");
    const card = (decode(clip.writes[0], "cards").payload as any).cards[0];
    assert.equal(card.kind, "error");
    assert.match(card.sections[0].lines[0], /No OpenRouter key is set/);
    assert.equal((await k.call("GET", "/api/status")).json.bridge.last.state, "failed");
    // a damaged text of the right shape: wrong checksum
    const bad = ASK.replace(/^(AO1\.ask\.[0-9]+\.)[0-9a-f]{8}/, "$100000000");
    clip.line(bad);
    await until(() => clip.writes.length === 2, "a second error card");
    assert.equal((decode(clip.writes[1], "cards").payload as any).cards[0].kind, "error");
    assert.equal(k.e.fake.chatCalls().length, 0, "no model call");
    assert.equal(k.e.deps.ledger.rows().length, 0, "nothing billed");
  } finally {
    await k.close();
  }
});

test("only a question or the change mark counts: other lines from the watcher are ignored", () => {
  let asked = 0;
  const b = new ClipboardBridge({
    io: fakeClipboard().io,
    answer: async () => {
      asked++;
      return { text: "AO1.cards.1.00000000.e30", question: "q", costEur: 0 };
    },
    failure: () => ({ text: "", message: "" }),
  });
  b.setOn(true);
  for (const l of ["ready", "", "hello", "AO1.cards.3.abcdef01.QUJD", "AO1.ask.3.ABCDEF01.QUJD", "AO1.ask.x.abcdef01.QUJD", "AO1.ask.3.abcdef01.QU JD", "AO2.ask.3.abcdef01.QUJD"]) b.onLine(l);
  assert.equal(asked, 0);
  b.onLine("AO1.ask.3.abcdef01.QUJD");
  assert.equal(asked, 1);
});

test("a watcher that ends is started again a few times, then the bridge says it stopped", async () => {
  const clip = fakeClipboard();
  const b = new ClipboardBridge({
    io: clip.io,
    answer: async () => ({ text: "", question: "", costEur: 0 }),
    failure: () => ({ text: "", message: "" }),
    restartDelaysMs: [1, 1],
  });
  b.setOn(true);
  assert.equal(clip.starts, 1);
  clip.exit(1);
  assert.equal(b.view().running, false);
  await until(() => clip.starts === 2, "restarted once");
  clip.exit(1);
  await until(() => clip.starts === 3, "restarted twice");
  clip.exit(1);
  await new Promise((r) => setTimeout(r, 20));
  assert.equal(clip.starts, 3);
  assert.equal(b.view().running, false);
  assert.match(b.view().note ?? "", /stopped/);
  b.setOn(false);
  b.setOn(true);
  assert.equal(clip.starts, 4, "turning it off and on starts it again");
  assert.equal(b.view().note, undefined);
  b.stop();
});

test("turning the bridge off while a question is answered leaves the clipboard alone", async () => {
  const clip = fakeClipboard();
  let finish!: () => void;
  const b = new ClipboardBridge({
    io: clip.io,
    answer: () => new Promise((r) => (finish = () => r({ text: "AO1.cards.1.00000000.e30", question: "q", costEur: 0 }))),
    failure: () => ({ text: "", message: "" }),
  });
  b.setOn(true);
  b.onLine("AO1.ask.3.abcdef01.QUJD");
  b.setOn(false);
  finish();
  await new Promise((r) => setTimeout(r, 10));
  assert.deepEqual(clip.writes, []);
});

test("the watchers: the system programs by full path, no encoded command, and only a question or the mark leaves them", () => {
  const mac = clipboardCommands({ platform: "darwin", env: {}, homedir: "/Users/x" }, {}, 4242)!;
  assert.equal(mac.watch.cmd, "/usr/bin/osascript");
  assert.deepEqual(mac.watch.args.slice(0, 3), ["-l", "JavaScript", "-e"]);
  assert.equal(mac.watch.args[4], "", "the system pasteboard");
  assert.equal(clipboardCommands({ platform: "darwin", env: {}, homedir: "/Users/x" }, {}, 4242, "ao-test")!.watch.args[4], "ao-test");
  assert.deepEqual(mac.write.args.slice(-2), ["", "question"]);
  assert.deepEqual(mac.writeAlways.args.slice(-2), ["", "always"]);
  const win = clipboardCommands({ platform: "win32", env: {}, homedir: "C:\\Users\\x" }, { SystemRoot: "D:\\Win" }, 4242)!;
  const ps = "D:\\Win\\System32\\WindowsPowerShell\\v1.0\\powershell.exe";
  assert.equal(win.watch.cmd, ps);
  assert.equal(win.write.cmd, ps);
  for (const c of [win.watch, win.write, win.writeAlways]) {
    assert.ok(!c.args.some((a) => /^-e(nc|ncodedcommand)?$/i.test(a)), "no encoded command");
    assert.equal(c.args.at(-2), "-Command");
    assert.ok(!c.args.at(-1)!.includes('"') && !c.args.at(-1)!.includes("\n"), "one line, single quotes only");
  }
  const script = win.watch.args.at(-1)!;
  assert.match(script, /GetProcessById\(4242\); \$null=\$p\.Handle/);
  assert.match(winWrite(false), /exit 3/);
  assert.doesNotMatch(winWrite(true), /exit 3/);
  assert.match(MAC_WRITE, /\$\.exit\(3\)/);
  assert.match(MAC_WRITE, /throw new Error/);
  assert.equal(clipboardCommands({ platform: "win32", env: {}, homedir: "C:\\x" }, { SystemRoot: "..\\evil" }, 1)!.write.cmd, "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe");
  assert.equal(clipboardCommands({ platform: "linux", env: {}, homedir: "/home/x" }, {}, 1), null);
  assert.throws(() => winWatch(0));
  // what each watcher prints: "ready", the question text, or the mark; never the clipboard's other text
  for (const s of [MAC_WATCH, script]) {
    const prints = [...s.matchAll(/(?:say|WriteLine)\(([^)]*)\)/g)].map((m) => m[1].trim());
    assert.ok(prints.length >= 3, "found the print calls");
    for (const p of prints) assert.ok(/^(["']ready["']|["']~["']|"\$\{DENIED\}"|"denied"|t\.length.*|\$s|s|s \+ "\\\\n")$/.test(p), `prints only allowed values: ${p}`);
  }
  assert.ok(ASK_LINE.test(ASK));
});

/** A bridge on a fake clipboard whose answers the test settles by hand. */
function handBridge() {
  const clip = fakeClipboard();
  const calls: { text: string; ok: (t: string) => void; fail: (e: unknown) => void }[] = [];
  const b = new ClipboardBridge({
    io: clip.io,
    answer: (text) =>
      new Promise((resolve, reject) =>
        calls.push({ text, ok: (t) => resolve({ text: t, question: "q", costEur: 0.01 }), fail: reject }),
      ),
    failure: (e) => ({ text: "AO1.cards.1.00000000.ZXJy", message: String((e as Error).message) }),
  });
  b.setOn(true);
  return { clip, calls, b };
}
const tick = (): Promise<void> => new Promise((r) => setTimeout(r, 5));
const Q1 = "AO1.ask.3.abcdef01.UTE";
const Q2 = "AO1.ask.3.abcdef01.UTI";

test("the player copied something else in the last moment: the writer finds no question and the answer waits", async () => {
  const { clip, calls, b } = handBridge();
  b.onLine(Q1);
  clip.question = false;
  calls[0].ok("AO1.cards.1.00000000.QQ");
  await tick();
  assert.deepEqual(clip.writes, []);
  assert.match(b.view().last!.note ?? "", /Copy the question in the game again/);
  clip.question = true;
  b.onLine(Q1);
  await tick();
  assert.deepEqual(clip.writes, ["AO1.cards.1.00000000.QQ"]);
  assert.equal(calls.length, 1);
  assert.equal(b.view().last!.note, undefined);
});

test("a failed write says so on that answer only", async () => {
  const { clip, calls, b } = handBridge();
  clip.fail = true;
  b.onLine(Q1);
  calls[0].ok("AO1.cards.1.00000000.QQ");
  await tick();
  assert.match(b.view().last!.note ?? "", /could not be put on the clipboard/);
  assert.equal(b.view().note, undefined);
  clip.fail = false;
  b.onLine(Q2);
  calls[1].ok("AO1.cards.1.00000000.Qg");
  await tick();
  assert.equal(b.view().last!.note, undefined);
  assert.deepEqual(clip.writes, ["AO1.cards.1.00000000.Qg"]);
});

test("back to a question still being answered: no second call, and its answer goes on the clipboard", async () => {
  const { clip, calls, b } = handBridge();
  b.onLine(Q1);
  b.onLine(Q2);
  b.onLine(Q1);
  assert.equal(calls.length, 2);
  calls[1].ok("AO1.cards.1.00000000.Qg");
  calls[0].ok("AO1.cards.1.00000000.QQ");
  await tick();
  assert.deepEqual(clip.writes, ["AO1.cards.1.00000000.QQ"]);
});

test("off and on again while a question is answered: its answer stays off the clipboard", async () => {
  const { clip, calls, b } = handBridge();
  b.onLine(Q1);
  b.setOn(false);
  b.setOn(true);
  calls[0].ok("AO1.cards.1.00000000.QQ");
  await tick();
  assert.deepEqual(clip.writes, []);
});

test("an error card that cannot be made does not bring the helper down", async () => {
  const clip = fakeClipboard();
  const b = new ClipboardBridge({
    io: clip.io,
    answer: async () => {
      throw new Error("boom");
    },
    failure: () => {
      throw new Error("the card does not validate");
    },
  });
  b.setOn(true);
  b.onLine(Q1);
  await tick();
  assert.equal(b.view().last!.state, "failed");
  assert.deepEqual(clip.writes, []);
  // and the server's message for a card is cleaned first: a host error with a tab and 500 characters is a valid card
  const message = cardLine("the host ended: stack traceback:\n\t[C]: in ?" + "x".repeat(500));
  assert.ok(message.length <= 390 && !/[\u0000-\u001f]/.test(message));
  assert.match(errorAnswer(message, 1795392000).text, /^AO1\.cards\./);
});

test("macOS refusing the pasteboard: the page says what to do", () => {
  const { b } = handBridge();
  b.onLine(DENIED);
  assert.match(b.view().note ?? "", /Privacy & Security/);
});
