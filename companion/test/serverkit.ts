// Test kit for the server and inbox tests: a temp game folder (the shipped stub, an account with SavedVariables), the
// fake transport from harness.ts, a real queue, a real server on an ephemeral port and a raw HTTP helper that can set
// any header (Host included). The test key is only ever given to the fake transport as an Authorization header.

import * as fs from "node:fs";
import * as http from "node:http";
import * as path from "node:path";
import type { ClipboardIo } from "../src/clipboard.ts";
import { loadKey } from "../src/config.ts";
import { PendingQueue, stubText } from "../src/inbox.ts";
import { cardsToHtml } from "../src/render.ts";
import { readEntries } from "../src/savedvars.ts";
import type { Entries } from "../src/savedvars.ts";
import { startServer } from "../src/server.ts";
import type { RunningServer } from "../src/server.ts";
import { setKey } from "../src/settings.ts";
import { chatFixture, makeEnv, MAC_HOME, TEST_KEY } from "./harness.ts";
import type { Env, EnvOptions } from "./harness.ts";
import { fixture, rmrf } from "./support.ts";

export interface Raw {
  status: number;
  headers: http.IncomingHttpHeaders;
  text: string;
  json: any;
}

export interface Kit {
  e: Env;
  wow: string;
  addonDir: string;
  inboxFile: string;
  svFile: string;
  srv: RunningServer;
  queue: PendingQueue;
  entries: { value: Entries | null };
  responses: string[];
  wowDirCalls: string[];
  /** A request with the token and the right Host unless overridden. */
  call(method: string, path: string, body?: unknown, headers?: Record<string, string | null>): Promise<Raw>;
  /** A request exactly as given (no token, no defaults other than Host). */
  raw(method: string, path: string, headers?: Record<string, string>, body?: string | Buffer): Promise<Raw>;
  /** Replaces the SavedVariables file with a fixture and feeds the queue the way `watch` does. */
  feed(fixtureName: string): Entries;
  close(): Promise<void>;
}

export interface KitOptions extends EnvOptions {
  /** Store the test key in the user config (default true). */
  withKey?: boolean;
  /** A `savedvars/` fixture to put in the account folder, or null for none. */
  savedvars?: string | null;
  /** Skip creating Interface/AddOns/AzerothOracle. */
  noAddon?: boolean;
  /** Epoch ms of the clock; default just after the pending fixtures' askedAt. */
  nowMs?: number;
  /** The clipboard bridge's clipboard (12.10); default none, so no test starts a real watcher. */
  clipboard?: ClipboardIo | null;
}

export async function makeKit(o: KitOptions = {}): Promise<Kit> {
  const e = makeEnv(o);
  e.now.ms = o.nowMs ?? 1795392100_000;
  e.cfg.port = 0;
  e.cfg.configDir = path.join(e.dir, "cfg");
  const wow = path.join(e.dir, "wow");
  const svDir = path.join(wow, "WTF", "Account", "WOWACC77", "SavedVariables");
  const addonDir = path.join(wow, "Interface", "AddOns", "AzerothOracle");
  fs.mkdirSync(svDir, { recursive: true });
  if (!o.noAddon) {
    fs.mkdirSync(addonDir, { recursive: true });
    fs.writeFileSync(path.join(addonDir, "Inbox.lua"), stubText());
    fs.writeFileSync(path.join(addonDir, "AzerothOracle.toc"), "## Title: x\n");
  }
  const svFile = path.join(svDir, "AzerothOracle.lua");
  e.cfg.wowDir = wow;
  if (o.withKey !== false) setKey(e.cfg.configDir, TEST_KEY);
  e.deps.getKey = () => loadKey(e.cfg, {}).key;

  const entries: { value: Entries | null } = { value: null };
  const quiet = (): void => {};
  const queue = new PendingQueue({ agent: e.deps, cfg: e.cfg, renderHtml: cardsToHtml, now: () => e.now.ms, log: quiet });
  const responses: string[] = [];
  const wowDirCalls: string[] = [];
  const platform = { platform: process.platform, env: {}, homedir: e.dir };
  const srv = await startServer(e.cfg, e.deps, {
    env: {},
    platform,
    queue,
    getEntries: () => entries.value,
    onWowDir: (d) => wowDirCalls.push(d),
    now: () => e.now.ms,
    clipboard: o.clipboard ?? null,
  });

  const raw: Kit["raw"] = (method, p, headers = {}, body) =>
    new Promise((resolve, reject) => {
      const h: Record<string, string> = { Host: `127.0.0.1:${srv.port}`, ...headers };
      if (body !== undefined && h["Content-Length"] === undefined) h["Content-Length"] = String(Buffer.byteLength(body));
      const req = http.request({ host: "127.0.0.1", port: srv.port, method, path: p, headers: h, setHost: false }, (res) => {
        const chunks: Buffer[] = [];
        res.on("data", (c: Buffer) => chunks.push(c));
        const finish = (): void => {
          const text = Buffer.concat(chunks).toString("utf8");
          responses.push(text);
          let json: any = null;
          try {
            json = JSON.parse(text);
          } catch {
            json = null;
          }
          resolve({ status: res.statusCode ?? 0, headers: res.headers, text, json });
        };
        res.on("end", finish);
        res.on("error", finish);
        res.on("close", () => {
          if (!res.complete) finish();
        });
      });
      req.on("error", (err) => {
        // the server may close the connection on an oversized body after answering; a reply would have resolved already
        reject(err);
      });
      req.end(body);
    });

  const call: Kit["call"] = (method, p, body, headers = {}) => {
    const h: Record<string, string> = { "X-Oracle-Token": srv.token };
    if (body !== undefined) h["Content-Type"] = "application/json";
    for (const [k, v] of Object.entries(headers)) {
      if (v === null) delete h[k];
      else h[k] = v;
    }
    return raw(method, p, h, body === undefined ? undefined : JSON.stringify(body));
  };

  const feed: Kit["feed"] = (name) => {
    fs.copyFileSync(fixture("savedvars", name), svFile);
    const ent = readEntries(svFile, { log: quiet });
    entries.value = ent;
    queue.onEntries(ent);
    return ent;
  };
  if (o.savedvars) feed(o.savedvars);

  return {
    e,
    wow,
    addonDir,
    inboxFile: path.join(addonDir, "Inbox.lua"),
    svFile,
    srv,
    queue,
    entries,
    responses,
    wowDirCalls,
    call,
    raw,
    feed,
    close: async () => {
      await queue.whenIdle();
      await srv.close();
      rmrf(e.dir);
    },
  };
}

/** Queues the plain final answer of the chat fixtures: one model call, no tools. */
export const queueAnswer = (e: Env): void => {
  e.fake.chat.push(chatFixture("chat-no-tool-call.json"));
};

/** Reads the fields of an `Inbox.lua` the companion wrote (three-line template, 9.8). */
export function parseInbox(text: string): { id: string; answeredAt: number; answer: string } | null {
  const m = /^local _, ns = \.\.\.\n-- Written by the Azeroth Oracle companion\. Data only\.\nns\.inboxData = \{ v = 1, id = "([^"]+)", answeredAt = ([0-9]+), answer = "([^"]+)" \}\n$/.exec(text);
  return m ? { id: m[1], answeredAt: Number(m[2]), answer: m[3] } : null;
}
