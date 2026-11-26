// Live check of the clipboard bridge's real watcher and writer (12.10, 13). `node companion/scripts/clipboard-live.ts`
//
// macOS: runs against a private pasteboard named for this run, so the system clipboard is never touched.
// Windows: there is only the one clipboard. Its text is read first and put back at the end; anything on it that is
// not text (an image, files) is lost.
// Elsewhere: exit 3, reported NOT RUN (the bridge is not offered there).
//
// Passes (exit 0) when: other text gives only the change mark, a copied question comes through whole with its white
// space removed, the writer's text reaches the clipboard, the answer writer leaves anything but a question alone, and
// the watcher ends by itself once its parent is gone.

import { execFileSync, spawn } from "node:child_process";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import { OTHER, systemClipboard } from "../src/clipboard.ts";
import type { ClipboardIo } from "../src/clipboard.ts";
import { platformInfo } from "../src/platform.ts";

const p = platformInfo();
if (p.platform !== "darwin" && p.platform !== "win32") {
  process.stdout.write(`NOT RUN: the clipboard bridge is not offered on ${p.platform}. Run this on macOS or Windows.\n`);
  process.exit(3);
}

const board = p.platform === "darwin" ? `ao-live-${process.pid}-${Date.now()}` : "";
const io = systemClipboard(p, process.env, board) as ClipboardIo;
const sleep = (ms: number): Promise<void> => new Promise((r) => setTimeout(r, ms));
const failures: string[] = [];
const check = (ok: boolean, what: string): void => {
  process.stdout.write(`${ok ? "ok  " : "FAIL"} ${what}\n`);
  if (!ok) failures.push(what);
};

const winPs = (script: string, input?: string): string =>
  execFileSync(path.win32.join(process.env.SystemRoot ?? "C:\\Windows", "System32", "WindowsPowerShell", "v1.0", "powershell.exe"), ["-NoProfile", "-NonInteractive", "-Command", script], {
    input,
    encoding: "utf8",
    windowsHide: true,
  });
const saved = p.platform === "win32" ? winPs("[Console]::OutputEncoding=[Text.Encoding]::UTF8; [Console]::Out.Write((Get-Clipboard -Raw))") : null;

const ASK = "AO1.ask.12.0123abcd.eyJxIjoiaGVsbG8ifQ";
const lines: string[] = [];
let exited: number | null | undefined;
const stop = io.watch(
  (l) => lines.push(l),
  (c) => (exited = c),
);
try {
  const ready = async (): Promise<void> => {
    for (let i = 0; i < 100 && !lines.includes("ready"); i++) await sleep(100);
  };
  await ready();
  check(lines.includes("ready"), "the watcher started");
  const after = async (text: string): Promise<string[]> => {
    const n = lines.length;
    await io.write(text, { always: true });
    for (let i = 0; i < 30 && lines.length === n; i++) await sleep(100);
    await sleep(700);
    return lines.slice(n);
  };
  const answerOver = async (text: string): Promise<{ wrote: boolean; seen: string[] }> => {
    await after(text);
    const n = lines.length;
    const wrote = await io.write("AO1.cards.3.0123abcd.e30");
    await sleep(1500);
    return { wrote, seen: lines.slice(n) };
  };
  const other = await after("a private note: password hunter2");
  check(other.length === 1 && other[0] === OTHER, `other text gives only the mark (got ${JSON.stringify(other)})`);
  const q = await after(`  ${ASK.slice(0, 20)}\r\n${ASK.slice(20)}  `);
  check(q.length === 1 && q[0] === ASK, `a copied question comes through whole, white space removed (got ${q.length} line(s))`);
  const cards = await after("AO1.cards.3.0123abcd.e30");
  check(cards.length === 1 && cards[0] === OTHER, "an answer on the clipboard is not a question");
  const same = await after(ASK);
  check(same.length === 1 && same[0] === ASK, "the same question copied again comes through again");
  const overOther = await answerOver("copied a moment ago");
  check(!overOther.wrote && overOther.seen.length === 0, `an answer is not written over other text (wrote ${overOther.wrote}, saw ${JSON.stringify(overOther.seen)})`);
  const overAsk = await answerOver(ASK);
  check(overAsk.wrote && overAsk.seen.length === 1 && overAsk.seen[0] === OTHER, `an answer is written over its question (wrote ${overAsk.wrote}, saw ${JSON.stringify(overAsk.seen)})`);
  check(!lines.some((l) => l.includes("hunter2") || l.includes("moment")), "nothing of the other text left the watcher");
} finally {
  stop();
}
check(exited === undefined, "the watcher ran until it was stopped");

// a watcher whose parent dies ends by itself: a child node starts one, prints the watcher's first line, and is killed
const here = path.dirname(fileURLToPath(import.meta.url));
const child = spawn(process.execPath, ["-e", `
  import(${JSON.stringify("file://" + path.join(here, "..", "src", "clipboard.ts").replace(/\\/g, "/"))}).then((m) => {
    const io = m.systemClipboard(${JSON.stringify(p)}, process.env, ${JSON.stringify(board ? board + "-orphan" : "")});
    io.watch((l) => { if (l === "ready") process.stdout.write("ready\\n"); }, () => {});
  });
`], { stdio: ["ignore", "pipe", "inherit"] });
await new Promise<void>((resolve) => child.stdout.on("data", (d: Buffer) => d.toString().includes("ready") && resolve()));
const pattern = p.platform === "darwin" ? `${board}-orphan` : `GetProcessById\\(${child.pid}\\)`;
const running = (): boolean => {
  try {
    if (p.platform === "darwin") return execFileSync("/usr/bin/pgrep", ["-f", pattern], { encoding: "utf8" }).trim() !== "";
    return winPs(`@(Get-CimInstance Win32_Process | Where-Object { $_.Name -eq 'powershell.exe' -and $_.CommandLine -match '${pattern}' }).Count`).trim() !== "0";
  } catch {
    return false;
  }
};
check(running(), "the orphan check's watcher is running");
child.kill("SIGKILL");
let gone = false;
for (let i = 0; i < 40 && !gone; i++) {
  await sleep(250);
  gone = !running();
}
check(gone, "the watcher ended by itself within 10 s of its parent's end");

if (saved !== null) {
  winPs("[Console]::InputEncoding=[Text.Encoding]::UTF8; $v=[Console]::In.ReadToEnd(); if ($v) { Set-Clipboard -Value $v } else { try { Set-Clipboard -Value $null } catch {} }", saved);
  process.stdout.write("the clipboard's text was put back\n");
}
process.stdout.write(failures.length === 0 ? "PASS\n" : `FAIL: ${failures.length} check(s)\n`);
process.exit(failures.length === 0 ? 0 : 1);
