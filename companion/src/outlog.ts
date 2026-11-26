// Outbound log (contract 12.5): `<dataDir>/outbound.jsonl`, one line per outbound request, body already redacted.
// Request headers are never logged. `guard` is a last-resort scrub of the whole line (the key must never appear).

import * as crypto from "node:crypto";
import * as fs from "node:fs";
import * as path from "node:path";
import { addCounts, emptyCounts, redactJsonBody } from "./redact.ts";
import type { RedactCounts, Redactor } from "./redact.ts";

export interface OutboundRecord {
  ts: string;
  id: string;
  url: string;
  method: string;
  model?: string;
  bytes: number;
  sha256: string;
  body: string;
  redactions: RedactCounts;
  status: number | null;
  genId?: string;
  costUsd?: number;
  durationMs: number;
  /** Bytes of the response body read, where the caller counts them (the price files, 12.9). */
  received?: number;
}

let logFile: string | null = null;
let guard: ((line: string) => string) | null = null;

/** Where `logOutbound` writes; call once at start with `<dataDir>/outbound.jsonl`. */
export function setOutboundLog(file: string | null, lineGuard?: (line: string) => string): void {
  logFile = file;
  guard = lineGuard ?? null;
}

export function logOutbound(rec: OutboundRecord): void {
  if (!logFile) return;
  let line = JSON.stringify(rec);
  if (guard) line = guard(line);
  fs.mkdirSync(path.dirname(logFile), { recursive: true, mode: 0o700 });
  fs.appendFileSync(logFile, line + "\n", { mode: 0o600 });
}

/**
 * Builds the record and the body to send: redacts the JSON body (and the URL), then measures what is actually sent.
 * The caller sends `sendBody` and `sendUrl`, then fills `status`, `genId`, `costUsd` and `durationMs`.
 */
export function prepareOutbound(
  redact: Redactor,
  req: { id: string; url: string; method: string; body: string | null; model?: string },
): { sendUrl: string; sendBody: string | null; record: OutboundRecord } {
  const u = redact(req.url);
  let counts = u.counts;
  let sendBody: string | null = null;
  if (req.body !== null) {
    const b = redactJsonBody(redact, req.body);
    sendBody = b.text;
    counts = addCounts(counts, b.counts);
  }
  const bodyText = sendBody ?? "";
  return {
    sendUrl: u.text,
    sendBody,
    record: {
      ts: new Date().toISOString(),
      id: req.id,
      url: u.text,
      method: req.method,
      ...(req.model ? { model: req.model } : {}),
      bytes: Buffer.byteLength(bodyText, "utf8"),
      sha256: crypto.createHash("sha256").update(bodyText, "utf8").digest("hex"),
      body: bodyText,
      redactions: counts ?? emptyCounts(),
      status: null,
      durationMs: 0,
    },
  };
}
