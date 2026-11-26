// Cross check of the two codecs (contract 13, check 5): every codec fixture is encoded by the Lua host and decoded
// here, and encoded here and decoded by the Lua host, comparing canonical bytes. Invalid fixtures must be refused
// with the same code by both. Prints one line `{"pairs":N,"failed":F}` last; exit 0 when F is 0, 1 otherwise,
// 3 when the Lua host cannot run.

import * as fs from "node:fs";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import { CodecError, decode, encode } from "../src/codec.ts";
import type { Kind } from "../src/codec.ts";
import { canonicalStringify, parseJson } from "../src/json.ts";
import { decodeWithHost, encodeWithHost, HostError } from "../src/lua.ts";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..");
const dir = path.join(root, "tests", "fixtures", "codec");
const read = (f: string): string => fs.readFileSync(path.join(dir, f), "utf8");

interface Entry {
  name: string;
  kind: Kind;
  valid: boolean;
  error?: string;
  expect?: Kind;
}

let pairs = 0;
let failed = 0;
const fail = (name: string, what: string): void => {
  failed++;
  process.stderr.write(`FAIL ${name}: ${what}\n`);
};

async function main(): Promise<void> {
  const index = parseJson(read("index.json")) as Entry[];
  for (const f of index) {
    if (f.valid) {
      const json = read(f.name + ".json");
      const payload = parseJson(json);
      const stripped = read(f.name + ".ao1").replace(/[ \t\r\n]/g, "");

      // Lua encodes, TypeScript decodes
      pairs++;
      try {
        const luaText = await encodeWithHost(f.kind, payload);
        const d = decode(luaText, f.kind);
        if (luaText !== stripped) fail(f.name, "Lua encode differs from the fixture text");
        else if (canonicalStringify(d.payload) !== json) fail(f.name, "TS decode of the Lua text differs from the payload bytes");
      } catch (e) {
        if (e instanceof HostError && ["no_luajit", "spawn", "timeout", "no_reply"].includes(e.code)) throw e;
        fail(f.name, `Lua encode then TS decode: ${(e as Error).message}`);
      }

      // TypeScript encodes, Lua decodes
      pairs++;
      try {
        const tsText = encode(f.kind, payload);
        const r = await decodeWithHost(tsText, f.kind);
        if (!r.ok) fail(f.name, `Lua decode refused the TS text: ${r.error.code}`);
        else if (tsText !== stripped) fail(f.name, "TS encode differs from the fixture text");
        else if (canonicalStringify(r.payload, { allowFloats: true }) !== json) fail(f.name, "Lua decode of the TS text differs from the payload bytes");
      } catch (e) {
        if (e instanceof HostError && ["no_luajit", "spawn", "timeout", "no_reply"].includes(e.code)) throw e;
        fail(f.name, `TS encode then Lua decode: ${(e as Error).message}`);
      }
    } else {
      pairs++;
      const text = read(f.name + ".ao1");
      let tsCode = "none";
      try {
        decode(text, f.expect);
      } catch (e) {
        tsCode = e instanceof CodecError ? e.code : "exception";
      }
      const r = await decodeWithHost(text, f.expect);
      const luaCode = r.ok ? "none" : r.error.code;
      if (tsCode !== f.error) fail(f.name, `TS gave ${tsCode}, expected ${f.error}`);
      else if (luaCode !== f.error) fail(f.name, `Lua gave ${luaCode}, expected ${f.error}`);
    }
  }
  console.log(JSON.stringify({ pairs, failed }));
  process.exit(failed === 0 ? 0 : 1);
}

main().catch((e: Error) => {
  process.stderr.write(`codec-cross: ${e.message}\n`);
  console.log(JSON.stringify({ pairs, failed: failed + 1 }));
  process.exit(e instanceof HostError ? 3 : 1);
});
