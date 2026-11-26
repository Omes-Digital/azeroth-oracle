// Canonical JSON (contract section 4): no whitespace, keys sorted bytewise, integers as plain digits,
// escapes exactly as JSON.stringify, strict UTF-8 both ways. Twin of AzerothOracle/Core/Json.lua.

export class JsonError extends Error {
  code: string;
  path?: string;
  constructor(code: string, message: string, path?: string) {
    super(message);
    this.name = "JsonError";
    this.code = code;
    this.path = path;
  }
}

const MAX_DEPTH = 512;
const LONE_SURROGATE = /[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/;

export function hasLoneSurrogate(s: string): boolean {
  return LONE_SURROGATE.test(s);
}

/** Number of Unicode code points, or null when the string holds a lone surrogate (not valid UTF-8). */
export function codePointLength(s: string): number | null {
  if (hasLoneSurrogate(s)) return null;
  let n = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c >= 0xd800 && c <= 0xdbff) i++;
    n++;
  }
  return n;
}

/** Cut to n code points, never splitting a surrogate pair. */
export function cutCodePoints(s: string, n: number): string {
  let count = 0;
  let i = 0;
  while (i < s.length) {
    if (count === n) return s.slice(0, i);
    const c = s.charCodeAt(i);
    i += c >= 0xd800 && c <= 0xdbff ? 2 : 1;
    count++;
  }
  return s;
}

/** Bytewise (UTF-8) comparison, the order of Lua `Util.bytesLess`. */
export function compareBytes(a: string, b: string): number {
  return Buffer.compare(Buffer.from(a, "utf8"), Buffer.from(b, "utf8"));
}

export function setOwn(o: Record<string, unknown>, k: string, v: unknown): void {
  Object.defineProperty(o, k, { value: v, enumerable: true, writable: true, configurable: true });
}

const ESC: Record<string, string> = {
  '"': '\\"',
  "\\": "\\\\",
  "\b": "\\b",
  "\f": "\\f",
  "\n": "\\n",
  "\r": "\\r",
  "\t": "\\t",
};

function quote(s: string): string {
  return (
    '"' +
    s.replace(/[\u0000-\u001f"\\]/g, (c) => ESC[c] ?? "\\u" + c.charCodeAt(0).toString(16).padStart(4, "0")) +
    '"'
  );
}

export interface StringifyOptions {
  /** Allow non-integer numbers (host protocol only); written as JS shortest round-trip text. */
  allowFloats?: boolean;
}

function isPlain(v: object): boolean {
  const proto = Object.getPrototypeOf(v);
  return proto === Object.prototype || proto === null;
}

function enc(v: unknown, path: string, depth: number, stack: Set<object>, opts: StringifyOptions): string {
  if (v === null) return "null";
  switch (typeof v) {
    case "string":
      if (hasLoneSurrogate(v)) throw new JsonError("json_utf8", "string is not valid UTF-8", path);
      return quote(v);
    case "boolean":
      return v ? "true" : "false";
    case "number": {
      if (!Number.isFinite(v)) throw new JsonError("json_number", "NaN and infinities have no JSON form", path);
      if (Object.is(v, -0)) throw new JsonError("json_number", "-0 is not allowed", path);
      if (Number.isInteger(v) && Math.abs(v) < 2 ** 53) return String(v);
      if (opts.allowFloats) return String(v);
      throw new JsonError("json_number", "wire numbers are integers", path);
    }
    case "object": {
      if (depth > MAX_DEPTH) throw new JsonError("json_depth", `nesting deeper than ${MAX_DEPTH}`, path);
      if (stack.has(v)) throw new JsonError("json_table", "value contains itself", path);
      stack.add(v);
      let out: string;
      if (Array.isArray(v)) {
        const parts: string[] = [];
        for (let i = 0; i < v.length; i++) {
          if (!(i in v) || v[i] === undefined) throw new JsonError("json_type", "undefined in array", `${path}/${i}`);
          parts.push(enc(v[i], `${path}/${i}`, depth + 1, stack, opts));
        }
        out = "[" + parts.join(",") + "]";
      } else {
        if (!isPlain(v)) throw new JsonError("json_type", "cannot encode this kind of object", path);
        const keys = Object.keys(v).filter((k) => (v as Record<string, unknown>)[k] !== undefined);
        keys.sort(compareBytes);
        const parts: string[] = [];
        for (const k of keys) {
          const kpath = `${path}/${k.replace(/~/g, "~0").replace(/\//g, "~1")}`;
          if (hasLoneSurrogate(k)) throw new JsonError("json_utf8", "key is not valid UTF-8", kpath);
          parts.push(quote(k) + ":" + enc((v as Record<string, unknown>)[k], kpath, depth + 1, stack, opts));
        }
        out = "{" + parts.join(",") + "}";
      }
      stack.delete(v);
      return out;
    }
    default:
      throw new JsonError("json_type", `cannot encode a value of type ${typeof v}`, path);
  }
}

export function canonicalStringify(v: unknown, opts: StringifyOptions = {}): string {
  return enc(v, "", 1, new Set(), opts);
}

// ---------------------------------------------------------------------------------------------
// parse

function syntax(pos: number, what: string): JsonError {
  return new JsonError("json_syntax", `${what} at offset ${pos}`);
}

class Parser {
  s: string;
  constructor(s: string) {
    this.s = s;
  }

  skip(pos: number): number {
    const s = this.s;
    while (pos < s.length) {
      const c = s.charCodeAt(pos);
      if (c === 0x20 || c === 0x09 || c === 0x0a || c === 0x0d) pos++;
      else break;
    }
    return pos;
  }

  hex4(pos: number): number | null {
    const h = this.s.slice(pos, pos + 4);
    return /^[0-9a-fA-F]{4}$/.test(h) ? parseInt(h, 16) : null;
  }

  string(pos: number): [string, number] {
    const s = this.s;
    let out = "";
    let start = pos;
    for (;;) {
      if (pos >= s.length) throw syntax(pos, "unterminated string");
      const c = s.charCodeAt(pos);
      if (c === 0x22) {
        out += s.slice(start, pos);
        return [out, pos + 1];
      }
      if (c < 0x20) throw syntax(pos, "control character in string");
      if (c !== 0x5c) {
        pos++;
        continue;
      }
      out += s.slice(start, pos);
      const e = s[pos + 1];
      switch (e) {
        case '"': out += '"'; pos += 2; break;
        case "\\": out += "\\"; pos += 2; break;
        case "/": out += "/"; pos += 2; break;
        case "b": out += "\b"; pos += 2; break;
        case "f": out += "\f"; pos += 2; break;
        case "n": out += "\n"; pos += 2; break;
        case "r": out += "\r"; pos += 2; break;
        case "t": out += "\t"; pos += 2; break;
        case "u": {
          const cp = this.hex4(pos + 2);
          if (cp === null) throw syntax(pos, "bad \\u escape");
          if (cp >= 0xd800 && cp <= 0xdbff) {
            const lo = s.slice(pos + 6, pos + 8) === "\\u" ? this.hex4(pos + 8) : null;
            if (lo === null || lo < 0xdc00 || lo > 0xdfff) {
              throw new JsonError("json_utf8", `unpaired surrogate escape at offset ${pos}`);
            }
            out += String.fromCharCode(cp, lo);
            pos += 12;
          } else if (cp >= 0xdc00 && cp <= 0xdfff) {
            throw new JsonError("json_utf8", `unpaired surrogate escape at offset ${pos}`);
          } else {
            out += String.fromCharCode(cp);
            pos += 6;
          }
          break;
        }
        default:
          throw syntax(pos, "bad escape");
      }
      start = pos;
    }
  }

  number(pos: number): [number, number] {
    const m = /^-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/.exec(this.s.slice(pos, pos + 400));
    if (!m) throw syntax(pos, "bad number");
    return [Number(m[0]), pos + m[0].length];
  }

  value(pos: number, depth: number): [unknown, number] {
    if (depth > MAX_DEPTH) throw new JsonError("json_depth", `nesting deeper than ${MAX_DEPTH}`);
    const s = this.s;
    pos = this.skip(pos);
    if (pos >= s.length) throw syntax(pos, "unexpected end of input");
    const c = s[pos];
    if (c === "{") {
      const obj: Record<string, unknown> = {};
      pos = this.skip(pos + 1);
      if (s[pos] === "}") return [obj, pos + 1];
      for (;;) {
        if (s[pos] !== '"') throw syntax(pos, "expected a key");
        const [key, afterKey] = this.string(pos + 1);
        pos = this.skip(afterKey);
        if (s[pos] !== ":") throw syntax(pos, "expected ':'");
        const [val, afterVal] = this.value(pos + 1, depth + 1);
        if (Object.hasOwn(obj, key)) throw new JsonError("json_duplicate", `duplicate key ${quote(key)}`);
        setOwn(obj, key, val);
        pos = this.skip(afterVal);
        if (s[pos] === ",") pos = this.skip(pos + 1);
        else if (s[pos] === "}") return [obj, pos + 1];
        else throw syntax(pos, "expected ',' or '}'");
      }
    }
    if (c === "[") {
      const arr: unknown[] = [];
      pos = this.skip(pos + 1);
      if (s[pos] === "]") return [arr, pos + 1];
      for (;;) {
        const [val, after] = this.value(pos, depth + 1);
        arr.push(val);
        pos = this.skip(after);
        if (s[pos] === ",") pos++;
        else if (s[pos] === "]") return [arr, pos + 1];
        else throw syntax(pos, "expected ',' or ']'");
      }
    }
    if (c === '"') return this.string(pos + 1);
    if (s.startsWith("true", pos)) return [true, pos + 4];
    if (s.startsWith("false", pos)) return [false, pos + 5];
    if (s.startsWith("null", pos)) return [null, pos + 4];
    if (c === "-" || (c >= "0" && c <= "9")) return this.number(pos);
    throw syntax(pos, "unexpected character");
  }
}

export function parseJson(s: string): unknown {
  if (typeof s !== "string") throw new JsonError("json_syntax", "input is not a string");
  if (hasLoneSurrogate(s)) throw new JsonError("json_utf8", "input is not valid UTF-8");
  const p = new Parser(s);
  const [value, end] = p.value(0, 1);
  const rest = p.skip(end);
  if (rest < s.length) throw syntax(rest, "trailing characters");
  return value;
}

const strictUtf8 = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });

/** Strict UTF-8 decode (rejects overlongs, surrogates, > U+10FFFF); null when invalid. A BOM is kept. */
export function decodeUtf8(bytes: Uint8Array): string | null {
  try {
    return strictUtf8.decode(bytes);
  } catch {
    return null;
  }
}
