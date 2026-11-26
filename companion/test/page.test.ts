// The page's script is plain JavaScript served as it is: nothing compiles it, so a syntax error would reach the
// browser and leave the page dead with every other test green. These tests parse it and hold its element ids to the
// markup.

import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import vm from "node:vm";

const PUBLIC = path.join(import.meta.dirname, "..", "public");
const js = fs.readFileSync(path.join(PUBLIC, "app.js"), "utf8");
const html = fs.readFileSync(path.join(PUBLIC, "index.html"), "utf8");

test("page: app.js parses", () => {
  assert.doesNotThrow(() => new vm.Script(js, { filename: "app.js" }));
});

test("page: every element id the script names with a literal is in the markup", () => {
  const ids = new Set<string>();
  for (const m of js.matchAll(/\$\("([a-z0-9-]+)"\)/g)) ids.add(m[1]);
  assert.ok(ids.size > 30, "the script's ids are found");
  const missing = [...ids].filter((id) => !html.includes(`id="${id}"`));
  assert.deepEqual(missing, []);
});

// ---- contrast (12.1: WCAG AA, 4.5 to 1 for text) ------------------------------------------------

const css = fs.readFileSync(path.join(PUBLIC, "app.css"), "utf8");

function tokens(start: string): Record<string, string> {
  const from = css.indexOf(start);
  assert.ok(from >= 0, start);
  const out: Record<string, string> = {};
  for (const m of css.slice(from, css.indexOf("}", from)).matchAll(/--([a-z0-9-]+):\s*(#[0-9a-fA-F]{6})\b/g)) out[m[1]] = m[2];
  return out;
}

function luminance(hex: string): number {
  const [r, g, b] = [1, 3, 5].map((i) => {
    const c = parseInt(hex.slice(i, i + 2), 16) / 255;
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function contrast(a: string, b: string): number {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
}

test("page: item, spell and body text colours reach 4.5 to 1 on every card background, in both themes", () => {
  const dark = tokens(":root {");
  const light = { ...dark, ...tokens("@media (prefers-color-scheme: light)") };
  // what a card draws text on: its two surface tones and the striped table row
  const backgrounds = ["surface", "surface-2", "row"];
  // "ok" is the "current" badge and the green state lines
  const texts = ["q0", "q1", "q2", "q3", "q4", "q5", "q6", "q7", "spell", "text", "muted", "gold", "ok"];
  const low: string[] = [];
  for (const [theme, t] of [["dark", dark], ["light", light]] as const) {
    for (const fg of texts) {
      for (const bg of backgrounds) {
        assert.ok(t[fg] && t[bg], `${theme} --${fg} and --${bg} are plain hex colours`);
        const r = contrast(t[fg], t[bg]);
        if (r < 4.5) low.push(`${theme} --${fg} on --${bg}: ${r.toFixed(2)}`);
      }
    }
  }
  assert.deepEqual(low, []);
});
