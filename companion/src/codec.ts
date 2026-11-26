// AO1.<kind>.<len>.<crc>.<body> (contract section 6), twin of AzerothOracle/Core/Codec.lua.

import { canonicalStringify, decodeUtf8, JsonError, parseJson } from "./json.ts";
import { validate } from "./schema.ts";
import type { SchemaName } from "./schema.ts";

export type Kind = "snap" | "ask" | "cards" | "prices";

export class CodecError extends Error {
  code: string;
  path?: string;
  /** With code `schema`: the text failed only on fields this helper does not know, so a newer addon wrote it. */
  newer?: boolean;
  constructor(code: string, message: string, path?: string) {
    super(message);
    this.name = "CodecError";
    this.code = code;
    this.path = path;
  }
}

/** What the player reads in place of a schema error when the addon is newer than the helper. */
export const NEWER_ADDON = "The addon in the game is newer than this helper and sent data the helper cannot read. Update the helper, then ask again.";
/** What the page reads for a character whose saved snapshot the helper could not read for that reason. */
export const NEWER_SAVED = "The addon in the game is newer than this helper, so the helper cannot read this character's saved data. Update the helper.";
/** The warning on an answer that had to do without the price book for that reason. */
export const NEWER_PRICES = "The addon in the game is newer than this helper, so the helper could not read your prices. Update the helper.";

export const MAX_LEN = 1048576;
const SCHEMA_OF: Record<Kind, SchemaName> = { snap: "snapshot", ask: "ask", cards: "answer", prices: "prices" };
export const kinds: Kind[] = ["snap", "ask", "cards", "prices"];

const CRC_TABLE = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c >>> 0;
  }
  return t;
})();

/** CRC-32/IEEE; crc32("123456789") = 0xcbf43926. */
export function crc32(b: Uint8Array): number {
  let c = 0xffffffff;
  for (let i = 0; i < b.length; i++) c = CRC_TABLE[(c ^ b[i]) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function hex8(n: number): string {
  return n.toString(16).padStart(8, "0");
}

const ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
const DEC = new Int16Array(128).fill(-1);
for (let i = 0; i < 64; i++) DEC[ALPHABET.charCodeAt(i)] = i;

export function b64encode(bytes: Uint8Array): string {
  return Buffer.from(bytes).toString("base64url");
}

/** Strict base64url (no padding). Codes `alphabet` and `body` as decode step 4. */
export function b64decode(s: string): Uint8Array {
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c >= 128 || DEC[c] < 0) {
      throw new CodecError("alphabet", `character at body position ${i + 1} is not base64url`);
    }
  }
  const n = s.length;
  const rest = n % 4;
  if (rest === 1) throw new CodecError("body", `body length ${n} is not a possible base64url length`);
  if (rest === 2 && DEC[s.charCodeAt(n - 1)] % 16 !== 0) {
    throw new CodecError("body", "nonzero unused bits in the last body character");
  }
  if (rest === 3 && DEC[s.charCodeAt(n - 1)] % 4 !== 0) {
    throw new CodecError("body", "nonzero unused bits in the last body character");
  }
  return new Uint8Array(Buffer.from(s, "base64url"));
}

export function encode(kind: Kind, payload: unknown): string {
  if (!Object.hasOwn(SCHEMA_OF, kind)) throw new CodecError("kind", `unknown kind ${String(kind)} (snap, ask, cards, prices)`);
  const issues = validate(SCHEMA_OF[kind], payload);
  if (issues.length > 0) throw new CodecError("schema", issues[0].message, issues[0].path);
  let json: string;
  try {
    json = canonicalStringify(payload);
  } catch (e) {
    if (e instanceof JsonError) throw new CodecError("json", `${e.code}: ${e.message}`, e.path);
    throw e;
  }
  const bytes = Buffer.from(json, "utf8");
  if (bytes.length > MAX_LEN) throw new CodecError("too_large", `payload is ${bytes.length} bytes, the limit is ${MAX_LEN}`);
  return `AO1.${kind}.${bytes.length}.${hex8(crc32(bytes))}.${b64encode(bytes)}`;
}

export function decode(text: string, expected?: Kind): { kind: Kind; payload: unknown } {
  if (typeof text !== "string") throw new CodecError("empty", "no text");
  // 1. whitespace anywhere
  text = text.replace(/[ \t\r\n]/g, "");
  if (text === "") throw new CodecError("empty", "the text is empty");
  // 2. magic and version
  if (!text.startsWith("AO")) throw new CodecError("not_oracle", "this is not Azeroth Oracle text (it should start with AO1.)");
  if (!text.startsWith("AO1.")) {
    const dot = text.indexOf(".");
    let found = dot < 0 ? text : text.slice(0, dot);
    if (found.length > 12) found = found.slice(0, 12) + "...";
    throw new CodecError("version", `format version ${found} is not supported; this reader takes AO1`);
  }
  // 3. fields
  const fields = text.split(".");
  if (fields.length !== 5) throw new CodecError("format", "expected AO1.<kind>.<len>.<crc>.<body>");
  const [, kind, lenText, crcText, body] = fields;
  if (!Object.hasOwn(SCHEMA_OF, kind)) throw new CodecError("kind", `unknown kind "${kind.slice(0, 20)}"`);
  if (expected !== undefined && kind !== expected) throw new CodecError("wrong_kind", `expected ${expected} text, got ${kind}`);
  if (!/^[1-9][0-9]*$/.test(lenText)) throw new CodecError("format", "length field is not a positive decimal number");
  if (!/^[0-9a-f]{8}$/.test(crcText)) throw new CodecError("format", "checksum field is not 8 lowercase hex digits");
  if (lenText.length > 7 || Number(lenText) > MAX_LEN) {
    throw new CodecError("too_large", `payload length ${lenText} is over the limit of ${MAX_LEN}`);
  }
  const len = Number(lenText);
  // 4. body
  const bytes = b64decode(body);
  // 5. length
  if (bytes.length < len) throw new CodecError("truncated", `the text was cut off: ${bytes.length} of ${len} bytes`);
  if (bytes.length !== len) throw new CodecError("length", `payload is ${bytes.length} bytes, the header says ${len}`);
  // 6. checksum, JSON, schema
  if (hex8(crc32(bytes)) !== crcText) throw new CodecError("crc", "checksum mismatch: the text was changed or damaged");
  const json = decodeUtf8(bytes);
  if (json === null) throw new CodecError("json", "json_utf8: input is not valid UTF-8");
  let payload: unknown;
  try {
    payload = parseJson(json);
  } catch (e) {
    if (e instanceof JsonError) throw new CodecError("json", `${e.code}: ${e.message}`);
    throw e;
  }
  const issues = validate(SCHEMA_OF[kind as Kind], payload);
  if (issues.length > 0) {
    const err = new CodecError("schema", issues[0].message, issues[0].path);
    if (issues.every((i) => i.message === "unknown field")) err.newer = true;
    throw err;
  }
  return { kind: kind as Kind, payload };
}
