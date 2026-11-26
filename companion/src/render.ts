// Cards to HTML and to plain text (contract 12.1). Everything that comes from the model or from SavedVariables is
// untrusted: every string is escaped, no attribute is built from card text except a link target that parses as an
// http: or https: URL, and no card field ever becomes markup, script or style.

type Obj = Record<string, unknown>;
const isObj = (v: unknown): v is Obj => v !== null && typeof v === "object" && !Array.isArray(v);
const str = (v: unknown): string => (typeof v === "string" ? v : typeof v === "number" && Number.isFinite(v) ? String(v) : "");
const arr = (v: unknown): unknown[] => (Array.isArray(v) ? v : []);

const ESC: Record<string, string> = { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;", "`": "&#96;" };
export function esc(s: unknown): string {
  return str(s).replace(/[&<>"'`]/g, (c) => ESC[c]);
}

/** The URL when the whole text is one http: or https: URL, else null. `javascript:`, `data:` and the rest are never links. */
export function safeUrl(text: unknown): string | null {
  const t = str(text).trim();
  if (t === "" || /[\s\u0000-\u001f]/.test(t)) return null;
  try {
    const u = new URL(t);
    if (u.protocol !== "http:" && u.protocol !== "https:") return null;
    if (u.username || u.password) return null;
    return u.href;
  } catch {
    return null;
  }
}

// ---- decoration: item and spell refs, money tokens, numeric columns -------------------------------

export interface Ref {
  type: "item" | "spell";
  id: number;
  name: string;
  quality?: number;
}

/** The well-formed refs of a card (5.1), first of each name kept; anything else is dropped, never rendered. */
export function cleanRefs(v: unknown): Ref[] {
  const out: Ref[] = [];
  const seen = new Set<string>();
  for (const r of arr(v)) {
    if (!isObj(r) || (r.type !== "item" && r.type !== "spell")) continue;
    if (typeof r.id !== "number" || !Number.isInteger(r.id) || r.id < 1 || r.id > 2147483647) continue;
    if (typeof r.name !== "string" || r.name === "" || r.name.length > 120 || /[\u0000-\u001f\u007f]/.test(r.name)) continue;
    let quality: number | undefined;
    if (r.quality !== undefined) {
      if (r.type !== "item" || typeof r.quality !== "number" || !Number.isInteger(r.quality) || r.quality < 0 || r.quality > 7) continue;
      quality = r.quality;
    }
    if (seen.has(r.name)) continue;
    seen.add(r.name);
    out.push({ type: r.type, id: r.id, name: r.name, ...(quality !== undefined ? { quality } : {}) });
  }
  return out;
}

export type Segment =
  | { t: "text"; s: string }
  | { t: "ref"; s: string; ref: Ref }
  | { t: "money"; s: string; sign: string; parts: Array<{ n: string; unit: "g" | "s" | "c" }> };

const WORD = /[\p{L}\p{N}_]/u;
// the planners' money format (Util.money): "12g 40s 05c", "7s 00c", "40c", with an optional minus; whole tokens only
// (never the tail of a malformed one such as "12g 4s 05c")
const MONEY = /(?<![\p{L}\p{N}_.-])(?<!\d[gs] )(-?)(?:(\d+)g (\d{2})s (\d{2})c|(\d+)s (\d{2})c|(\d+)c)(?![\p{L}\p{N}_])/gu;

function moneySegments(text: string): Segment[] {
  const out: Segment[] = [];
  let at = 0;
  for (const m of text.matchAll(MONEY)) {
    const start = m.index ?? 0;
    if (start > at) out.push({ t: "text", s: text.slice(at, start) });
    const parts: Array<{ n: string; unit: "g" | "s" | "c" }> =
      m[2] !== undefined
        ? [{ n: m[2], unit: "g" }, { n: m[3], unit: "s" }, { n: m[4], unit: "c" }]
        : m[5] !== undefined
          ? [{ n: m[5], unit: "s" }, { n: m[6], unit: "c" }]
          : [{ n: m[7], unit: "c" }];
    out.push({ t: "money", s: m[0], sign: m[1], parts });
    at = start + m[0].length;
  }
  if (at < text.length) out.push({ t: "text", s: text.slice(at) });
  return out;
}

/**
 * Splits displayed text into plain runs, ref names and money tokens. Ref names match as whole words (no letter, digit
 * or underscore on either side), longest name first, never overlapping; money tokens are found in what is left.
 * The segments always join back to the text unchanged.
 */
export function decorate(text: string, refs: Ref[]): Segment[] {
  const spans: Array<{ start: number; end: number; ref: Ref }> = [];
  const order = refs.map((r, i) => ({ r, i })).sort((a, b) => b.r.name.length - a.r.name.length || a.i - b.i);
  for (const { r } of order) {
    let from = 0;
    for (;;) {
      const start = text.indexOf(r.name, from);
      if (start < 0) break;
      const end = start + r.name.length;
      from = start + 1;
      if (start > 0 && WORD.test(text[start - 1])) continue;
      if (end < text.length && WORD.test(text[end])) continue;
      if (spans.some((s) => start < s.end && end > s.start)) continue;
      spans.push({ start, end, ref: r });
    }
  }
  spans.sort((a, b) => a.start - b.start);
  const out: Segment[] = [];
  let at = 0;
  for (const s of spans) {
    if (s.start > at) out.push(...moneySegments(text.slice(at, s.start)));
    out.push({ t: "ref", s: text.slice(s.start, s.end), ref: s.ref });
    at = s.end;
  }
  if (at < text.length) out.push(...moneySegments(text.slice(at)));
  return out;
}

const COIN: Record<string, string> = { g: "gold", s: "silver", c: "copper" };

/** Escaped html of displayed text with refs and money decorated. The only attributes are the renderer's own. */
export function decoratedHtml(text: unknown, refs: Ref[]): string {
  return decorate(str(text), refs)
    .map((seg) => {
      if (seg.t === "text") return esc(seg.s);
      if (seg.t === "ref") {
        const q = seg.ref.quality !== undefined ? ` q${seg.ref.quality}` : "";
        return `<span class="ref ref-${seg.ref.type}${q}" title="${seg.ref.type} ${seg.ref.id}">${esc(seg.s)}</span>`;
      }
      const coins = seg.parts.map(
        (p) => `${p.n}<span class="coin coin-${p.unit}" aria-hidden="true"></span><span class="vh"> ${COIN[p.unit]}</span>`,
      );
      return `<span class="money">${seg.sign}${coins.join(" ")}</span>`;
    })
    .join("");
}

const NUMERIC_CELL = /^(?:[-+]?(?:\d[\d,]*(?:\.\d+)?|\.\d+)\s?%?|\d+\s?[-\u2013]\s?\d+|-?(?:\d+g \d{2}s \d{2}c|\d+s \d{2}c|\d+c))$/;

/** Per column: true when most of its non-empty cells are numbers, ranges or money (shown right-aligned). */
export function numericColumns(columns: unknown[], rows: unknown[]): boolean[] {
  return columns.map((_, i) => {
    let filled = 0;
    let numeric = 0;
    for (const row of rows) {
      const cell = str(arr(row)[i]).trim();
      if (cell === "") continue;
      filled += 1;
      if (NUMERIC_CELL.test(cell)) numeric += 1;
    }
    return numeric > 0 && numeric * 2 > filled;
  });
}

function timeHtml(at: unknown): string {
  if (typeof at !== "number" || !Number.isInteger(at) || at <= 0 || at > 32503680000) return "";
  const iso = new Date(at * 1000).toISOString();
  return `<time datetime="${iso}">${iso.slice(0, 10)} ${iso.slice(11, 16)} UTC</time>`;
}

function ageText(sec: unknown): string {
  if (typeof sec !== "number" || !Number.isFinite(sec) || sec < 0) return "";
  if (sec < 3600) return `${Math.max(1, Math.round(sec / 60))} min old`;
  if (sec < 172800) return `${Math.round(sec / 3600)} h old`;
  return `${Math.round(sec / 86400)} days old`;
}

function sectionHtml(s: unknown, nested: boolean, refs: Ref[]): string {
  if (!isObj(s)) return "";
  const heading = str(s.heading);
  const coverage = heading === "Coverage" ? " coverage" : "";
  let out = `<section class="card-section${nested ? " nested" : ""}${coverage}">`;
  if (heading !== "") out += `<h3>${decoratedHtml(heading, refs)}</h3>`;
  const lines = arr(s.lines);
  if (lines.length > 0) out += `<ul class="lines">${lines.map((l) => `<li>${decoratedHtml(l, refs)}</li>`).join("")}</ul>`;
  if (isObj(s.table)) {
    const cols = arr(s.table.columns);
    const rows = arr(s.table.rows);
    const num = numericColumns(cols, rows);
    const cls = (i: number): string => (num[i] ? ' class="num"' : "");
    out += '<div class="table-wrap"><table><thead><tr>' + cols.map((c, i) => `<th scope="col"${cls(i)}>${esc(c)}</th>`).join("") + "</tr></thead><tbody>";
    for (const row of rows) out += "<tr>" + arr(row).map((c, i) => `<td${cls(i)}>${decoratedHtml(c, refs)}</td>`).join("") + "</tr>";
    out += "</tbody></table></div>";
  }
  if (!nested && Array.isArray(s.columns)) {
    out += '<div class="columns">' + s.columns.slice(0, 2).map((c) => sectionHtml(c, true, refs)).join("") + "</div>";
  }
  return out + "</section>";
}

function sourceHtml(src: unknown): string {
  if (!isObj(src)) return "";
  const parts: string[] = [];
  const name = str(src.name);
  const nameUrl = safeUrl(name);
  parts.push(nameUrl ? `<a href="${esc(nameUrl)}" rel="noopener noreferrer nofollow" target="_blank">${esc(name)}</a>` : `<span class="src-name">${esc(name)}</span>`);
  const meta: string[] = [];
  if (str(src.build) !== "") meta.push(`build ${esc(src.build)}`);
  const age = ageText(src.age);
  if (age !== "") meta.push(esc(age));
  if (meta.length > 0) parts.push(`<span class="src-meta">${meta.join(", ")}</span>`);
  const note = str(src.note);
  if (note !== "") {
    const url = safeUrl(note);
    parts.push(url ? `<a href="${esc(url)}" rel="noopener noreferrer nofollow" target="_blank">${esc(note)}</a>` : `<span class="src-note">${esc(note)}</span>`);
  }
  return `<li>${parts.join(" ")}</li>`;
}

export function cardToHtml(card: unknown): string {
  if (!isObj(card)) return "";
  const kind = /^[a-z]{1,16}$/.test(str(card.kind)) ? str(card.kind) : "card";
  const refs = cleanRefs(card.refs);
  let out = `<article class="card kind-${kind}"><header><h2>${esc(card.title)}</h2>`;
  if (str(card.subtitle) !== "") out += `<p class="subtitle">${esc(card.subtitle)}</p>`;
  out += "</header>";
  for (const s of arr(card.sections)) out += sectionHtml(s, false, refs);
  // `copy` actions carry text the player can paste; every other action is made only for the game window
  for (const a of arr(card.actions)) {
    if (isObj(a) && a.type === "copy" && isObj(a.data) && str(a.data.text) !== "") {
      out += `<div class="copy-action"><span>${esc(a.label)}</span><pre>${esc(a.data.text)}</pre></div>`;
    }
  }
  const warnings = arr(card.warnings).filter((w) => str(w) !== "");
  if (warnings.length > 0) out += `<ul class="warnings">${warnings.map((w) => `<li>${esc(w)}</li>`).join("")}</ul>`;
  const sources = arr(card.sources).map(sourceHtml).join("");
  const time = timeHtml(card.at);
  if (sources !== "" || time !== "") {
    out += "<footer>";
    if (sources !== "") out += `<h4>Sources</h4><ul class="sources">${sources}</ul>`;
    if (time !== "") out += `<p class="card-time">Made ${time}</p>`;
    out += "</footer>";
  }
  return out + "</article>";
}

/** The cards of an answer as HTML. Escapes everything; the only attributes it builds are class names it derives itself and validated links. */
export function cardsToHtml(cards: unknown): string {
  return arr(cards).map(cardToHtml).join("");
}

function sectionText(s: unknown, indent = ""): string[] {
  if (!isObj(s)) return [];
  const out: string[] = [];
  if (str(s.heading) !== "") out.push(`${indent}${str(s.heading)}`);
  for (const l of arr(s.lines)) out.push(`${indent}- ${str(l)}`);
  if (isObj(s.table)) {
    out.push(indent + arr(s.table.columns).map(str).join(" | "));
    for (const row of arr(s.table.rows)) out.push(indent + arr(row).map(str).join(" | "));
  }
  if (Array.isArray(s.columns)) for (const c of s.columns.slice(0, 2)) out.push(...sectionText(c, indent + "  "));
  return out;
}

/** Plain text of the cards (the copy button and the terminal). */
export function cardsToText(cards: unknown): string {
  const blocks: string[] = [];
  for (const card of arr(cards)) {
    if (!isObj(card)) continue;
    const lines: string[] = [str(card.title)];
    if (str(card.subtitle) !== "") lines.push(str(card.subtitle));
    for (const s of arr(card.sections)) {
      lines.push("");
      lines.push(...sectionText(s));
    }
    for (const w of arr(card.warnings)) if (str(w) !== "") lines.push("", `Warning: ${str(w)}`);
    const sources = arr(card.sources)
      .filter(isObj)
      .map((s) => [str(s.name), str(s.note)].filter((x) => x !== "").join(" - "));
    if (sources.length > 0) lines.push("", `Sources: ${sources.join("; ")}`);
    blocks.push(lines.join("\n"));
  }
  return blocks.join("\n\n");
}
