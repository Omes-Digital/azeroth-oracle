// What a player reads names the program "helper" and its settings view "Settings" (12.1). Identifiers, routes,
// folder names and the answer file's own header line keep "companion".

import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";

const COMPANION = path.join(import.meta.dirname, "..");

/** The string and template literals of a source file that read as a sentence, with their line numbers. */
function sentences(file: string): Array<{ line: number; text: string }> {
  const out: Array<{ line: number; text: string }> = [];
  fs.readFileSync(file, "utf8")
    .split("\n")
    .forEach((raw, i) => {
      if (/^\s*(\/\/|\/\*|\*)/.test(raw)) return;
      for (const m of raw.matchAll(/"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|`(?:[^`\\]|\\.)*`/g)) {
        const text = m[0].slice(1, -1);
        if (text.startsWith("-- ")) continue; // a line of the answer file the helper writes (9.8)
        if (/\s/.test(text.trim())) out.push({ line: i + 1, text });
      }
    });
  return out;
}

test("wording: no message a player reads says companion or Setup tab", () => {
  const files = [
    ...fs.readdirSync(path.join(COMPANION, "src")).filter((f) => f.endsWith(".ts")).map((f) => path.join(COMPANION, "src", f)),
    path.join(COMPANION, "public", "app.js"),
  ];
  assert.ok(files.length > 10, "the source files are found");
  const bad: string[] = [];
  for (const file of files) {
    for (const s of sentences(file)) {
      if (/\bcompanion\b/i.test(s.text) || /Setup tab/.test(s.text)) bad.push(`${path.basename(file)}:${s.line}: ${s.text}`);
    }
  }
  assert.deepEqual(bad, []);
});
