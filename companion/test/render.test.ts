import { test } from "node:test";
import assert from "node:assert/strict";
import { cardsToHtml, cardsToText, cleanRefs, decorate, numericColumns, safeUrl } from "../src/render.ts";
import { readJson } from "./support.ts";

const ALLOWED_TAGS = new Set(["article", "header", "h2", "h3", "h4", "p", "section", "ul", "li", "div", "table", "thead", "tbody", "tr", "th", "td", "pre", "span", "a", "footer", "time"]);
/** The text a reader gets from the html: tags dropped, entities decoded. */
const textOf = (html: string): string =>
  html.replace(/<[^>]*>/g, "").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&#96;/g, "`").replace(/&amp;/g, "&");
const tagsOf = (html: string): string[] => [...html.matchAll(/<\/?([a-zA-Z][a-zA-Z0-9]*)/g)].map((m) => m[1].toLowerCase());

const hostile = {
  v: 1,
  kind: 'answer" onmouseover="alert(1)',
  title: "<script>alert('title')</script>",
  subtitle: '<img src=x onerror="alert(2)">',
  at: 1795392000,
  sections: [
    {
      heading: "</h3><script>alert(3)</script>",
      lines: ["<script>alert(4)</script>", "a & b < c > d \"quoted\" 'single' `tick`"],
      table: { columns: ["<b>c1</b>", "c2"], rows: [["<script>x</script>", "javascript:alert(5)"]] },
      columns: [{ lines: ["<iframe src=//evil></iframe>"] }, { heading: "<svg onload=alert(6)>" }],
    },
  ],
  actions: [{ type: "copy", label: "<b>copy</b>", data: { text: "<script>copy()</script>" } }],
  warnings: ["<script>warn()</script>"],
  sources: [
    { name: "javascript:alert(7)", note: "javascript:alert(8)" },
    { name: "data:text/html,<script>alert(9)</script>", note: "data:text/html;base64,PHNjcmlwdD4=" },
    { name: "vbscript:msgbox(1)", note: "JaVaScRiPt:alert(10)" },
    { name: '" onclick="alert(11)', note: 'https://example.com/"onclick="alert(12)' },
    { name: "Wowhead", note: "https://www.wowhead.com/classic/guide?x=1&y=2" },
    { name: "plain", note: "http://example.org/a b" },
    { name: "ftp", note: "ftp://example.org/x" },
    { name: "creds", note: "https://user:pass@example.org/" },
    { name: "x", build: "<script>b</script>", age: 7200, note: "n" },
  ],
};

test("a card full of markup and javascript: URLs renders inert", () => {
  const html = cardsToHtml([hostile]);
  assert.ok(!/<script/i.test(html), "no script element");
  assert.ok(!/<(img|iframe|svg|b)\b/i.test(html), "no element made from card text");
  assert.ok(!/<[^>]*\son[a-z]+\s*=/i.test(html), "no event handler attribute inside any tag");
  assert.ok(!/href="javascript/i.test(html) && !/href="data/i.test(html) && !/href="vbscript/i.test(html));
  assert.ok(html.includes("&lt;script&gt;alert(&#39;title&#39;)&lt;/script&gt;"));
  assert.deepEqual(
    [...new Set(tagsOf(html))].filter((t) => !ALLOWED_TAGS.has(t)),
    [],
    "only the renderer's own tags exist",
  );
  // the kind is a class name derived by the renderer, never the raw text
  assert.ok(html.includes('class="card kind-card"'));
  // every attribute value is escaped: no raw quote can end one early
  for (const m of html.matchAll(/<[a-z0-9]+((?:\s+[a-z-]+="[^"]*")*)>/g)) assert.ok(!m[1].includes("<"));
  const links = [...html.matchAll(/<a href="([^"]*)"/g)].map((m) => m[1]);
  assert.deepEqual(links, ["https://example.com/%22onclick=%22alert(12)", "https://www.wowhead.com/classic/guide?x=1&amp;y=2"]);
  assert.equal((html.match(/rel="noopener noreferrer nofollow"/g) ?? []).length, 2);
});

test("safeUrl accepts only whole http and https URLs", () => {
  assert.equal(safeUrl("https://example.com/x"), "https://example.com/x");
  assert.equal(safeUrl("http://example.com"), "http://example.com/");
  for (const bad of ["javascript:alert(1)", "JAVASCRIPT:alert(1)", " java\nscript:x", "data:text/html,x", "ftp://x/", "//example.com", "example.com", "https://a b/", "https://u:p@x/", "", undefined, 5, "see https://example.com"]) {
    assert.equal(safeUrl(bad), null, String(bad));
  }
});

test("the page draws only copy actions: map_show and tomtom_waypoint are for the game window and leave no trace", () => {
  const card = readJson("cards", "valid-card-all-actions.json").value;
  const types = card.actions.map((a: any) => a.type);
  assert.ok(types.includes("map_show") && types.includes("tomtom_waypoint"));
  const html = cardsToHtml([card]);
  assert.equal(html.match(/class="copy-action"/g)?.length, 1);
  for (const label of ["Show on map", "Waypoint", "Shopping list"]) assert.ok(!textOf(html).includes(label), label);
  assert.ok(!cardsToText([card]).includes("Show on map"));
});

test("the card fixtures render: tables, columns, warnings and sources appear escaped; malformed input is skipped", () => {
  const card = readJson("cards", "valid-card-columns.json");
  const html = cardsToHtml([card.value ?? card, null, 5, "x", { title: 7 }]);
  assert.ok(html.includes('<div class="columns">'));
  assert.equal(cardsToHtml(null), "");
  assert.equal(cardsToHtml("not cards"), "");
  assert.ok(html.startsWith("<article"));
  const text = cardsToText([hostile]);
  assert.ok(text.includes("<script>alert('title')</script>"), "plain text keeps the text as text");
  assert.ok(text.startsWith("<script>alert('title')</script>\n"));
  assert.ok(text.includes("Warning: <script>warn()</script>"));
});

test("refs only decorate: a card reads the same with and without them", () => {
  const card = readJson("cards", "valid-card-refs.json").value;
  const bare = { ...card };
  delete bare.refs;
  assert.ok(card.refs.length > 0);
  assert.equal(textOf(cardsToHtml([card])), textOf(cardsToHtml([bare])));
  assert.equal(cardsToText([card]), cardsToText([bare]));
});

// ---------------------------------------------------------------------------------------------
// decoration helpers (the page redesign): money tokens, refs, numeric columns


const kinds = (segs: ReturnType<typeof decorate>): string[] => segs.map((s) => `${s.t}:${s.s}`);

test("money: whole planner-format tokens become coin parts; partial or glued tokens stay text", () => {
  const segs = decorate("Cost 12g 40s 05c, then 7s 00c and 40c; refund -3c, nothing 0c.", []);
  assert.deepEqual(kinds(segs).filter((k) => k.startsWith("money")), ["money:12g 40s 05c", "money:7s 00c", "money:40c", "money:-3c", "money:0c"]);
  const m = segs.find((s) => s.t === "money" && s.s === "12g 40s 05c");
  assert.deepEqual(m && m.t === "money" ? m.parts : null, [{ n: "12", unit: "g" }, { n: "40", unit: "s" }, { n: "05", unit: "c" }]);
  const neg = segs.find((s) => s.s === "-3c");
  assert.equal(neg && neg.t === "money" ? neg.sign : null, "-");
  assert.equal(segs.map((s) => s.s).join(""), "Cost 12g 40s 05c, then 7s 00c and 40c; refund -3c, nothing 0c.", "segments cover the text exactly");
  for (const plain of ["12g", "40s", "12g 40s", "abc40c", "40cx", "1.40c", "x-40c", "12g 4s 05c", "7s 0c", "40c_"]) {
    assert.deepEqual(kinds(decorate(plain, [])), [`text:${plain}`], plain);
  }
});

test("refs: whole words only, longest name first, no overlap, the first ref wins a shared name, invalid refs ignored", () => {
  const refs = cleanRefs([
    { type: "spell", id: 2018, name: "Copper" },
    { type: "item", id: 2840, name: "Copper Bar", quality: 1 },
    { type: "item", id: 7, name: "Bar", quality: 4 },
    { type: "spell", id: 9, name: "Copper Bar" }, // same name as an earlier ref: the item wins
    { type: "npc", id: 1, name: "Bad" },
    { type: "item", id: 0, name: "Zero" },
    { type: "item", id: 1.5, name: "Half" },
    { type: "item", id: 3, name: "Hi", quality: 8 },
    { type: "spell", id: 4, name: "Q", quality: 2 },
    { type: "item", id: 5, name: "" },
    { type: "item", id: 6, name: "x".repeat(121) },
    "junk",
  ]);
  assert.deepEqual(refs.map((r) => `${r.type} ${r.id}`), ["spell 2018", "item 2840", "item 7"]);
  assert.deepEqual(cleanRefs(undefined), []);
  const segs = decorate("Copper Bar, Copper Ore, Copperhead, a Bar, Crowbar, Bad Half Zero", refs);
  assert.deepEqual(kinds(segs), [
    "ref:Copper Bar", "text:, ", "ref:Copper", "text: Ore, Copperhead, a ", "ref:Bar", "text:, Crowbar, Bad Half Zero",
  ]);
  const first = segs[0];
  assert.equal(first.t === "ref" ? first.ref.id : null, 2840);
  // money inside a text run between refs still becomes coins
  assert.deepEqual(kinds(decorate("Bar 3s 00c", refs)), ["ref:Bar", "text: ", "money:3s 00c"]);
  // a name next to punctuation or at the ends is a whole word; letters of other scripts are not boundaries
  assert.deepEqual(kinds(decorate("(Bar)", refs)), ["text:(", "ref:Bar", "text:)"]);
  assert.deepEqual(kinds(decorate("Baré", refs)), ["text:Baré"]);
});

test("numericColumns: right-align columns of numbers, ranges and money, not text; placeholders do not spoil a column", () => {
  const cols = ["Skill", "Recipe", "Crafts", "Cost", "Flags", "Unit", "Empty"];
  const rows = [
    ["1-30", "Rough Sharpening Stone", "30.0", "1g 20s 00c", "", "no price", ""],
    ["30-45", "Rough Grinding Stone", "15", "40c", "thin", "12s 00c", ""],
    ["45-75", "Copper Chain Belt", "1,200", "0c", "", "3s 50c", ""],
  ];
  assert.deepEqual(numericColumns(cols, rows), [true, false, true, true, false, true, false]);
  assert.deepEqual(numericColumns(["A"], []), [false]);
  assert.deepEqual(numericColumns(["Lvl", "Done"], [["12", "yes"], ["9", "no"]]), [true, false]);
  assert.deepEqual(numericColumns(["Pct"], [["50%"], ["-2"]]), [true]);
});

test("decorated html: ref spans carry only the renderer's class and title, money keeps a text equivalent, all text is escaped", () => {
  const card = {
    v: 1, kind: "profession", title: "T", at: 1795392000,
    refs: [{ type: "item", id: 2840, name: "<b>Ore</b>", quality: 2 }, { type: "spell", id: 2018, name: "Smelting" }],
    sections: [
      { heading: "Smelting", lines: ["Buy <b>Ore</b> for 1g 05s 00c"], table: { columns: ["Item", "Unit"], rows: [["<b>Ore</b>", "40c"]] } },
      { heading: "Coverage", lines: ["What the data covers."] },
    ],
    sources: [{ name: "x" }],
  };
  const html = cardsToHtml([card]);
  assert.ok(html.includes('<span class="ref ref-item q2" title="item 2840">&lt;b&gt;Ore&lt;/b&gt;</span>'));
  assert.ok(html.includes('<h3><span class="ref ref-spell" title="spell 2018">Smelting</span></h3>'));
  assert.ok(!/<b>/.test(html));
  assert.ok(html.includes('<span class="money">1<span class="coin coin-g" aria-hidden="true"></span><span class="vh"> gold</span> 05<span class="coin coin-s" aria-hidden="true"></span><span class="vh"> silver</span> 00<span class="coin coin-c" aria-hidden="true"></span><span class="vh"> copper</span></span>'));
  assert.ok(html.includes('<th scope="col" class="num">Unit</th>'));
  assert.ok(html.includes('<td class="num"><span class="money">40'));
  assert.ok(html.includes('<section class="card-section coverage">'));
  assert.ok(html.includes('<time datetime="2026-11-23T00:00:00.000Z">2026-11-23 00:00 UTC</time>'));
  // the text a reader gets is the same with or without refs
  const bare = { ...card, refs: undefined };
  assert.equal(textOf(cardsToHtml([card])), textOf(cardsToHtml([bare])));
});
