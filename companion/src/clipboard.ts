// The clipboard bridge (contract 12.10). Off until the player turns it on in the page's Settings. While on, a small
// watcher process looks at the system clipboard twice a second and tells the helper only two things: the text of a
// question copied from the game (`AO1.ask...`), or "~" when the clipboard changed to anything else. Whatever else
// is on the clipboard stays inside that process: the helper never receives it, stores it or logs it. The helper
// answers the question and puts the answer (`AO1.cards...`) on the clipboard, for the Paste box in the game.

import { spawn } from "node:child_process";
import type { ChildProcess } from "node:child_process";
import * as path from "node:path";
import * as readline from "node:readline";
import type { PlatformInfo } from "./platform.ts";

/** A question as the watcher hands it over: the AO1 text without white space. */
export const ASK_LINE = /^AO1\.ask\.[0-9]+\.[0-9a-f]{8}\.[A-Za-z0-9_-]+$/;
/** The longest question text taken (the codec's own bound is 1 MiB). */
export const ASK_MAX = 1_500_000;
/** The watcher's line for "the clipboard changed to something that is not a question". */
export const OTHER = "~";
/** The macOS watcher's line when the system refuses it the pasteboard. */
export const DENIED = "denied";

export interface ClipboardIo {
  /** Starts the watcher. `onLine` gets each line it prints, `onExit` its end. Returns a function that stops it. */
  watch(onLine: (line: string) => void, onExit: (code: number | null) => void): () => void;
  /**
   * Puts `text` (an AO1 answer, ASCII only) on the clipboard, only while the clipboard holds a question
   * (`AO1.ask.` after white space) unless `always`. Resolves false when it did not, because the player copied something
   * else; that check runs inside the writer, so no clipboard text reaches the helper. Rejects when the write failed.
   */
  write(text: string, opts?: { always?: boolean }): Promise<boolean>;
}

// ---- the watchers ------------------------------------------------------------------------------

/**
 * macOS, JavaScript for Automation. Reads the pasteboard only when its change count moves. The text that was there
 * when it started is never handed over: a question counts when it is copied while the bridge is on. Stops when its
 * parent (the helper) is gone. `argv[0]` names a private pasteboard for the live check; empty is the system one.
 */
export const MAC_WATCH = `ObjC.import("AppKit"); ObjC.import("unistd");
function run(argv) {
  var name = argv[0] || "";
  var pb = name ? $.NSPasteboard.pasteboardWithName(name) : $.NSPasteboard.generalPasteboard;
  var out = $.NSFileHandle.fileHandleWithStandardOutput;
  var say = function (s) { out.writeData($(s + "\\n").dataUsingEncoding($.NSUTF8StringEncoding)); };
  var parent = $.getppid();
  var last = pb.changeCount;
  say("ready");
  if (!name && Number(pb.accessBehavior) === 3) say("${DENIED}");
  while (true) {
    delay(0.5);
    if ($.getppid() !== parent) return "";
    var c = pb.changeCount;
    if (c === last) continue;
    last = c;
    var s = pb.stringForType($.NSPasteboardTypeString);
    var head = s.isNil() ? "" : (s.length > 64 ? s.substringToIndex(64).js : s.js);
    if (/^\\s*AO1\\.ask\\./.test(head)) {
      var t = s.js.replace(/\\s+/g, "");
      say(t.length <= ${ASK_MAX} ? t : "${OTHER}");
    } else {
      say("${OTHER}");
    }
  }
}`;

/**
 * macOS: puts standard input on the pasteboard (`argv[0]` as for the watcher). Unless `argv[1]` is "always", it exits
 * 3 without writing when the pasteboard does not hold a question. A failed write throws, so the exit code is not 0.
 */
export const MAC_WRITE = `ObjC.import("AppKit"); ObjC.import("stdlib");
function run(argv) {
  var name = argv[0] || "";
  var pb = name ? $.NSPasteboard.pasteboardWithName(name) : $.NSPasteboard.generalPasteboard;
  if (argv[1] !== "always") {
    var cur = pb.stringForType($.NSPasteboardTypeString);
    var head = cur.isNil() ? "" : (cur.length > 64 ? cur.substringToIndex(64).js : cur.js);
    if (!/^\\s*AO1\\.ask\\./.test(head)) $.exit(3);
  }
  var data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
  var s = $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding);
  pb.clearContents;
  if (!pb.setStringForType(s, $.NSPasteboardTypeString)) throw new Error("not written");
  return "ok";
}`;

/**
 * Windows PowerShell. One line with single quotes only, so it passes as a plain `-Command` argument (no encoded
 * command). The text that was there at the start is never handed over; it stops when the helper's process is gone.
 */
export function winWatch(parentPid: number): string {
  if (!Number.isInteger(parentPid) || parentPid <= 0) throw new Error("internal: bad parent pid");
  return [
    "$ErrorActionPreference='Stop'",
    // holding the handle keeps the pid from being reused while the watcher runs
    `$p=[System.Diagnostics.Process]::GetProcessById(${parentPid})`,
    "$null=$p.Handle",
    "$last=$null",
    "try { $last=Get-Clipboard -Raw } catch {}",
    "[Console]::Out.WriteLine('ready')",
    "while ($true) { Start-Sleep -Milliseconds 500; if ($p.HasExited) { exit 0 }; " +
      "try { $t=Get-Clipboard -Raw } catch { continue }; if ($t -ceq $last) { continue }; $last=$t; " +
      "if ($t -and $t.TrimStart().StartsWith('AO1.ask.', [StringComparison]::Ordinal)) { $s=$t -replace '\\s',''; " +
      `if ($s.Length -le ${ASK_MAX}) { [Console]::Out.WriteLine($s) } else { [Console]::Out.WriteLine('${OTHER}') } } ` +
      `else { [Console]::Out.WriteLine('${OTHER}') } }`,
  ].join("; ");
}

/** Windows PowerShell: puts standard input on the clipboard; as `MAC_WRITE`, exit 3 when no question is there. */
export function winWrite(always: boolean): string {
  return [
    "$ErrorActionPreference='Stop'",
    "[Console]::InputEncoding=[Text.Encoding]::UTF8",
    "$t=[Console]::In.ReadToEnd()",
    ...(always
      ? []
      : ["$c=$null", "try { $c=Get-Clipboard -Raw } catch {}", "if (-not ($c -and $c.TrimStart().StartsWith('AO1.ask.', [StringComparison]::Ordinal))) { exit 3 }"]),
    "Set-Clipboard -Value $t",
  ].join("; ");
}

type Cmd = { cmd: string; args: string[] };

/** How the watcher and the writers are started on this system, or null where the bridge is not offered. */
export function clipboardCommands(
  p: PlatformInfo,
  env: Record<string, string | undefined>,
  parentPid: number,
  pasteboard = "",
): { watch: Cmd; write: Cmd; writeAlways: Cmd } | null {
  if (p.platform === "darwin") {
    const osa = "/usr/bin/osascript";
    return {
      watch: { cmd: osa, args: ["-l", "JavaScript", "-e", MAC_WATCH, pasteboard] },
      write: { cmd: osa, args: ["-l", "JavaScript", "-e", MAC_WRITE, pasteboard, "question"] },
      writeAlways: { cmd: osa, args: ["-l", "JavaScript", "-e", MAC_WRITE, pasteboard, "always"] },
    };
  }
  if (p.platform === "win32") {
    // full paths under the system folder, so no program of the same name earlier on the PATH is started
    const root = env.SystemRoot && /^[A-Za-z]:\\/.test(env.SystemRoot) ? env.SystemRoot : "C:\\Windows";
    const ps = path.win32.join(root, "System32", "WindowsPowerShell", "v1.0", "powershell.exe");
    const run = (script: string): Cmd => ({ cmd: ps, args: ["-NoProfile", "-NonInteractive", "-Command", script] });
    return { watch: run(winWatch(parentPid)), write: run(winWrite(false)), writeAlways: run(winWrite(true)) };
  }
  return null;
}

/** The real clipboard of this system, or null where the bridge is not offered (Linux and others). */
export function systemClipboard(p: PlatformInfo, env: Record<string, string | undefined> = process.env, pasteboard = ""): ClipboardIo | null {
  const cmds = clipboardCommands(p, env, process.pid, pasteboard);
  if (!cmds) return null;
  return {
    watch(onLine, onExit) {
      let child: ChildProcess;
      try {
        child = spawn(cmds.watch.cmd, cmds.watch.args, { stdio: ["ignore", "pipe", "ignore"], windowsHide: true });
      } catch {
        queueMicrotask(() => onExit(null));
        return () => {};
      }
      let ended = false;
      const end = (code: number | null): void => {
        if (ended) return;
        ended = true;
        onExit(code);
      };
      child.on("error", () => end(null));
      child.on("exit", (code) => end(code));
      const rl = readline.createInterface({ input: child.stdout! });
      rl.on("line", (line) => {
        if (!ended) onLine(line);
      });
      return () => {
        ended = true;
        rl.close();
        child.kill();
      };
    },
    write(text, opts) {
      const w = opts?.always ? cmds.writeAlways : cmds.write;
      return new Promise((resolve, reject) => {
        let child: ChildProcess;
        try {
          child = spawn(w.cmd, w.args, { stdio: ["pipe", "ignore", "ignore"], windowsHide: true });
        } catch (e) {
          reject(e);
          return;
        }
        child.on("error", reject);
        child.on("exit", (code) => (code === 0 ? resolve(true) : code === 3 ? resolve(false) : reject(new Error(`the clipboard writer ended with ${code}`))));
        child.stdin!.on("error", () => undefined);
        child.stdin!.end(text);
      });
    },
  };
}

// ---- the bridge --------------------------------------------------------------------------------

export interface BridgeAnswer {
  /** The `AO1.cards` text that goes on the clipboard. */
  text: string;
  question: string;
  costEur: number;
}

export interface BridgeItem {
  question: string | null;
  state: "answering" | "answered" | "failed";
  at: number;
  costEur?: number;
  error?: string;
  /** Why the answer is not on the clipboard although it is ready. */
  note?: string;
}

export interface BridgeView {
  on: boolean;
  /** False where this system has no bridge (Linux and others). */
  available: boolean;
  running: boolean;
  note?: string;
  last?: BridgeItem;
}

export interface BridgeOptions {
  io: ClipboardIo | null;
  /** Answers an `AO1.ask` text; throws when it cannot. */
  answer: (askText: string) => Promise<BridgeAnswer>;
  /** The `AO1.cards` text of an error card for what `answer` threw, and its message. */
  failure: (e: unknown) => { text: string; message: string };
  now?: () => number;
  log?: (reason: string) => void;
  /** Waits before each restart of a watcher that ended; when used up, the bridge stays stopped. */
  restartDelaysMs?: number[];
}

const MOVED = "The clipboard changed before the answer was ready, so the helper left it alone. Copy the question in the game again to get the answer.";
const NOT_WRITTEN = "The answer could not be put on the clipboard. Copy the question in the game again to try once more.";
const DENIED_NOTE = "macOS does not let the helper read the clipboard. Allow it for the app that runs the helper in System Settings, under Privacy & Security, then turn the bridge off and on.";
const STOPPED = "The clipboard watcher stopped and could not be started again. Turn the bridge off and on to try again.";
const CACHE = 20;

interface Entry {
  text: string;
  item: BridgeItem;
  moved: boolean;
}

export class ClipboardBridge {
  private o: BridgeOptions;
  private on = false;
  private stopWatch: (() => void) | null = null;
  private running = false;
  private note: string | undefined;
  private restarts = 0;
  private restartTimer: ReturnType<typeof setTimeout> | null = null;
  private startedAt = 0;
  /** The question whose answer may go on the clipboard; null after the bridge is turned off or stopped. */
  private current: Entry | null = null;
  /** The questions being answered, by text: copying one of them again makes no second call. */
  private inFlight = new Map<string, Entry>();
  /** Answers already made this run, by question text: the same question copied again costs nothing. */
  private answers = new Map<string, { text: string; item: BridgeItem }>();

  constructor(o: BridgeOptions) {
    this.o = o;
  }

  private now(): number {
    return (this.o.now ?? Date.now)();
  }

  view(): BridgeView {
    const last = this.current?.item;
    return {
      on: this.on,
      available: this.o.io !== null,
      running: this.running,
      ...(this.note ? { note: this.note } : {}),
      ...(last ? { last: { ...last } } : {}),
    };
  }

  setOn(on: boolean): void {
    if (on === this.on) return;
    this.on = on;
    this.restarts = 0;
    this.note = undefined;
    if (on) this.startWatch();
    else this.stop();
  }

  /** Stops the watcher. An answer still being made no longer goes on the clipboard. */
  stop(): void {
    if (this.restartTimer) clearTimeout(this.restartTimer);
    this.restartTimer = null;
    this.current = null;
    const s = this.stopWatch;
    this.stopWatch = null;
    this.running = false;
    s?.();
  }

  private startWatch(): void {
    const io = this.o.io;
    if (!io || !this.on || this.stopWatch) return;
    this.startedAt = this.now();
    this.running = true;
    let mine = true;
    const stop = io.watch(
      (line) => {
        if (mine) this.onLine(line);
      },
      (code) => {
        if (!mine) return;
        mine = false;
        this.stopWatch = null;
        this.running = false;
        if (!this.on) return;
        // a watcher that ran a minute or more starts over with the full set of restarts
        if (this.now() - this.startedAt >= 60_000) this.restarts = 0;
        const delays = this.o.restartDelaysMs ?? [1000, 5000, 30000];
        if (this.restarts >= delays.length) {
          this.note = STOPPED;
          this.o.log?.(`clipboard watcher ended (${code ?? "error"}); not restarted`);
          return;
        }
        const wait = delays[this.restarts++];
        this.o.log?.(`clipboard watcher ended (${code ?? "error"}); restarting`);
        this.restartTimer = setTimeout(() => {
          this.restartTimer = null;
          this.startWatch();
        }, wait);
        this.restartTimer.unref?.();
      },
    );
    this.stopWatch = () => {
      mine = false;
      stop();
    };
  }

  /** Writes only while the clipboard holds a question (checked in the writer); the outcome goes on the entry. */
  private write(entry: Entry, text: string): void {
    const io = this.o.io;
    if (!io) return;
    io.write(text).then(
      (written) => {
        if (!written) entry.item.note = MOVED;
      },
      () => {
        entry.item.note = NOT_WRITTEN;
        this.o.log?.("clipboard write failed");
      },
    );
  }

  /** One line from the watcher. Anything that is not a question, "~" or "denied" is ignored. */
  onLine(raw: string): void {
    const line = raw.trim();
    if (line === OTHER) {
      if (this.current && this.current.item.state === "answering") this.current.moved = true;
      return;
    }
    if (line === DENIED) {
      this.note = DENIED_NOTE;
      return;
    }
    if (line.length > ASK_MAX || !ASK_LINE.test(line)) return;
    const busy = this.inFlight.get(line);
    if (busy) {
      // the question is on the clipboard again, so its answer may go there
      busy.moved = false;
      busy.item.note = undefined;
      this.current = busy;
      return;
    }
    const done = this.answers.get(line);
    if (done) {
      const entry: Entry = { text: line, item: { ...done.item, note: undefined }, moved: false };
      this.current = entry;
      this.write(entry, done.text);
      return;
    }
    const entry: Entry = { text: line, item: { question: null, state: "answering", at: this.now() }, moved: false };
    this.current = entry;
    this.inFlight.set(line, entry);
    this.o
      .answer(line)
      .then(
        (r) => {
          entry.item.state = "answered";
          entry.item.question = r.question;
          entry.item.costEur = r.costEur;
          this.answers.set(line, { text: r.text, item: { ...entry.item } });
          while (this.answers.size > CACHE) this.answers.delete(this.answers.keys().next().value!);
          return r.text;
        },
        (e) => {
          const f = this.o.failure(e);
          entry.item.state = "failed";
          entry.item.error = f.message;
          return f.text;
        },
      )
      .then(
        (text) => this.deliver(entry, text),
        () => {
          // the error card itself could not be made: nothing goes on the clipboard, the page says why
          entry.item.state = "failed";
          entry.item.error = "The helper could not answer this question.";
        },
      )
      .finally(() => {
        if (this.inFlight.get(line) === entry) this.inFlight.delete(line);
      });
  }

  private deliver(entry: Entry, text: string): void {
    if (this.current !== entry || !this.on) return; // a newer question took its place, or the bridge was turned off
    if (entry.moved) {
      entry.item.note = MOVED;
      return;
    }
    this.write(entry, text);
  }
}
