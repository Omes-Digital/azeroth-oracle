// LuaJIT host bridge (contract 3.4, 12.1). `tools/lua/host.lua` reads one JSON request from stdin (to EOF), writes
// one JSON reply plus a newline and exits, so each call is its own process: a hung or crashed host never poisons
// the next call (restart is implicit) and a 30 s timeout kills it.

import { spawn } from "node:child_process";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import { canonicalStringify, JsonError, parseJson } from "./json.ts";

export interface HostOptions {
  /** The LuaJIT executable; default "luajit" (found on PATH, `.exe` included on Windows). */
  luajit?: string;
  /** Repository root holding `AzerothOracle/` and `tools/lua/host.lua`; default the repo this file sits in. */
  root?: string;
  /** Host script; default `<root>/tools/lua/host.lua`. */
  hostScript?: string;
  /** Data addon folder passed as `--data`; default the host's own (`<root>/AzerothOracle_Data`). */
  dataDir?: string;
  timeoutMs?: number;
  /** Extra environment for the child; the parent's environment is not passed on in full. */
  env?: Record<string, string>;
}

export type HostRequest = { op: string; [k: string]: unknown };
export type HostResponse =
  | ({ ok: true } & Record<string, unknown>)
  | { ok: false; error: { code: string; message: string; path?: string } };

export class HostError extends Error {
  code: string;
  exitCode: number | null;
  constructor(code: string, message: string, exitCode: number | null = null) {
    super(message);
    this.name = "HostError";
    this.code = code;
    this.exitCode = exitCode;
  }
}

export const DEFAULT_TIMEOUT_MS = 30000;

export function defaultRoot(): string {
  return path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..");
}

function childEnv(extra?: Record<string, string>): Record<string, string> {
  const env: Record<string, string> = {};
  // only what the interpreter needs to start; no keys or tokens go to the child
  for (const k of ["PATH", "Path", "PATHEXT", "SystemRoot", "SYSTEMROOT", "TEMP", "TMP", "TMPDIR", "HOME", "USERPROFILE", "LANG", "LC_ALL"]) {
    const v = process.env[k];
    if (v !== undefined) env[k] = v;
  }
  return { ...env, ...extra };
}

/** One host round trip. Resolves with the parsed reply (`ok: false` replies resolve too); rejects with `HostError`. */
export function host(req: HostRequest, opts: HostOptions = {}): Promise<HostResponse> {
  const root = opts.root ?? defaultRoot();
  const script = opts.hostScript ?? path.join(root, "tools", "lua", "host.lua");
  const args = [script, "--root", root];
  if (opts.dataDir) args.push("--data", opts.dataDir);
  const timeoutMs = opts.timeoutMs ?? DEFAULT_TIMEOUT_MS;

  let body: string;
  try {
    body = canonicalStringify(req, { allowFloats: true });
  } catch (e) {
    const msg = e instanceof JsonError ? `${e.code}: ${e.message}` : String(e);
    return Promise.reject(new HostError("request", `the request cannot be encoded: ${msg}`));
  }

  return new Promise((resolve, reject) => {
    let child;
    try {
      child = spawn(opts.luajit ?? "luajit", args, { stdio: ["pipe", "pipe", "pipe"], env: childEnv(opts.env), windowsHide: true });
    } catch (e) {
      reject(new HostError("spawn", `could not start LuaJIT: ${(e as Error).message}`));
      return;
    }
    const out: Buffer[] = [];
    const err: Buffer[] = [];
    let settled = false;
    const done = (fn: () => void): void => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      fn();
    };
    const timer = setTimeout(() => {
      child.kill("SIGKILL");
      done(() => reject(new HostError("timeout", `the Lua host did not answer within ${timeoutMs} ms`)));
    }, timeoutMs);
    child.stdout.on("data", (d: Buffer) => out.push(d));
    child.stderr.on("data", (d: Buffer) => {
      if (Buffer.concat(err).length < 65536) err.push(d);
    });
    child.on("error", (e: NodeJS.ErrnoException) => {
      done(() =>
        reject(
          new HostError(
            e.code === "ENOENT" ? "no_luajit" : "spawn",
            e.code === "ENOENT" ? "LuaJIT was not found; install it and put it on PATH" : `could not run LuaJIT: ${e.message}`,
          ),
        ),
      );
    });
    // an early exit closes stdin before we finish writing; that is reported through the exit code
    child.stdin.on("error", () => {});
    child.on("close", (code: number | null) => {
      done(() => {
        const text = Buffer.concat(out).toString("utf8");
        const line = text.split("\n").find((l) => l.trim() !== "");
        if (!line) {
          const tail = Buffer.concat(err).toString("utf8").trim().split("\n").slice(-3).join(" | ");
          reject(new HostError("no_reply", `the Lua host gave no reply (exit ${code})${tail ? ": " + tail : ""}`, code));
          return;
        }
        try {
          const reply = parseJson(line) as HostResponse;
          if (reply === null || typeof reply !== "object" || typeof (reply as { ok?: unknown }).ok !== "boolean") {
            throw new Error("not a host reply");
          }
          resolve(reply);
        } catch {
          reject(new HostError("bad_reply", "the Lua host reply was not valid JSON", code));
        }
      });
    });
    child.stdin.end(body + "\n");
  });
}

function must(reply: HostResponse): Record<string, unknown> {
  if (!reply.ok) throw new HostError(reply.error.code, reply.error.message);
  return reply;
}

export async function listTools(opts?: HostOptions): Promise<unknown[]> {
  return must(await host({ op: "list" }, opts)).tools as unknown[];
}

export interface ToolContext {
  snapshot?: unknown;
  prices?: unknown;
  now: number;
  clientBuild?: number;
}

/** Runs a Lua tool. A `missing` or `error` card is a normal result; a request error throws `HostError`. */
export async function runTool(
  name: string,
  args: Record<string, unknown>,
  ctx: ToolContext,
  opts?: HostOptions,
): Promise<{ card: Record<string, unknown>; data?: unknown }> {
  const r = must(await host({ op: "run", tool: name, args, ctx }, opts));
  return { card: r.card as Record<string, unknown>, data: r.data };
}

export async function parse(text: string, opts?: HostOptions): Promise<{ tool: string; args: Record<string, unknown> } | { unknown: true }> {
  const r = must(await host({ op: "parse", text }, opts));
  return r.result as { tool: string; args: Record<string, unknown> } | { unknown: true };
}

export interface BenchmarkSide {
  feasible: boolean;
  exact: boolean;
  gold: number;
  crafts: number;
  steps: unknown;
}

export async function benchmark(
  profession: string,
  prices: unknown,
  now: number,
  opts?: HostOptions,
): Promise<{ free: BenchmarkSide; forced: BenchmarkSide }> {
  const r = must(await host({ op: "benchmark", profession, ctx: { prices, now } }, opts));
  return { free: r.free as BenchmarkSide, forced: r.forced as BenchmarkSide };
}

export async function encodeWithHost(kind: string, payload: unknown, opts?: HostOptions): Promise<string> {
  return must(await host({ op: "encode", kind, payload }, opts)).text as string;
}

export async function decodeWithHost(text: string, kind?: string, opts?: HostOptions): Promise<HostResponse> {
  return host({ op: "decode", text, ...(kind ? { kind } : {}) }, opts);
}
