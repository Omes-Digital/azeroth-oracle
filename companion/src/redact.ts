// Redaction (contract 12.5). Applied to every outbound body and URL and to all log text, in this order: the API
// key itself; then the exact strings (wowDir, home, account folder names) longest first, in plain, forward-slash,
// JSON-escaped and URL-encoded forms; then the account-id, BattleTag and path patterns.

export interface RedactSpec {
  accounts: string[];
  home: string;
  wowDir: string | null;
  key: string | null;
  platform: string;
}

export interface RedactCounts {
  key: number;
  account: number;
  battletag: number;
  path: number;
}

export type Redactor = (text: string) => { text: string; counts: RedactCounts };

/** Account folder names shorter than this are not matched as plain text (they would shred ordinary words). */
const MIN_ACCOUNT_LEN = 3;

const reEscape = (s: string): string => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

function alt(plain: string): string {
  const forms = new Set([plain, encodeURIComponent(plain), encodeURI(plain), JSON.stringify(plain).slice(1, -1)]);
  return forms.size === 1 ? reEscape(plain) : "(?:" + [...forms].map(reEscape).join("|") + ")";
}

/** A path matches however its separators are written: `\`, `/`, or backslashes doubled by JSON escaping (any depth). */
function pathRegex(p: string, flags: string): RegExp | null {
  const trimmed = p.replace(/[\\/]+$/, "");
  if (trimmed.length < 2) return null;
  const segments = trimmed.split(/[\\/]+/);
  return new RegExp(segments.map(alt).join("(?:\\\\+|/)"), flags);
}

export function emptyCounts(): RedactCounts {
  return { key: 0, account: 0, battletag: 0, path: 0 };
}

const TAIL = String.raw`(?:[^\s"'\\]|\\(?!["']))*`;
const PATH_PATTERNS: RegExp[] = [
  new RegExp(String.raw`(?:/Users|/Volumes|/private|/var|/home|/mnt|/media|/run/media|/tmp)/${TAIL}`, "g"),
  new RegExp(String.raw`~/${TAIL}`, "g"),
  new RegExp(String.raw`(?<![A-Za-z0-9])[A-Za-z]:\\${TAIL}`, "g"),
  new RegExp(String.raw`(?<![A-Za-z0-9])[A-Za-z]:/(?!/)${TAIL}`, "g"),
  new RegExp(String.raw`\\{2,}[^\s"'\\]+\\+${TAIL}`, "g"),
];
const ACCOUNT_ID = /\b\d{6,12}#\d{1,2}\b/g;
const BATTLETAG = /(?<![\p{L}\p{N}_])[\p{L}][\p{L}\p{N}]{2,11}#\d{4,6}(?![\p{L}\p{N}_])/gu;

function keyForms(key: string | null): string[] {
  return key ? [...new Set([key, JSON.stringify(key).slice(1, -1), encodeURIComponent(key)])] : [];
}

/** Replaces the key in every form it can take (plain, JSON-escaped, URL-encoded) and nothing else. */
export function makeKeyScrubber(key: string | null): (text: string) => string {
  const forms = keyForms(key);
  return (text) => forms.reduce((t, f) => (f && t.includes(f) ? t.split(f).join("[key]") : t), text);
}

export function makeRedactor(s: RedactSpec): Redactor {
  const win = s.platform === "win32";
  const flags = win ? "gi" : "g";
  const keyForm = keyForms(s.key);

  const exact: Array<{ len: number; kind: "path" | "account"; re: RegExp }> = [];
  for (const dir of [s.wowDir, s.home]) {
    if (!dir) continue;
    const re = pathRegex(dir, flags);
    if (re) exact.push({ len: dir.length, kind: "path", re });
  }
  for (const a of s.accounts) {
    if (!a || [...a].length < MIN_ACCOUNT_LEN) continue;
    exact.push({ len: a.length, kind: "account", re: new RegExp(alt(a), flags) });
  }
  exact.sort((a, b) => b.len - a.len);

  return (text: string) => {
    const counts = emptyCounts();
    let out = text;
    for (const form of keyForm) {
      if (form && out.includes(form)) {
        const parts = out.split(form);
        counts.key += parts.length - 1;
        out = parts.join("[key]");
      }
    }
    for (const e of exact) {
      const token = e.kind === "path" ? "[path]" : "[account]";
      out = out.replace(e.re, () => {
        counts[e.kind]++;
        return token;
      });
    }
    out = out.replace(ACCOUNT_ID, () => {
      counts.account++;
      return "[account]";
    });
    out = out.replace(BATTLETAG, () => {
      counts.battletag++;
      return "[battletag]";
    });
    for (const re of PATH_PATTERNS) {
      out = out.replace(re, () => {
        counts.path++;
        return "[path]";
      });
    }
    return { text: out, counts };
  };
}

export function addCounts(a: RedactCounts, b: RedactCounts): RedactCounts {
  return { key: a.key + b.key, account: a.account + b.account, battletag: a.battletag + b.battletag, path: a.path + b.path };
}

export function totalCount(c: RedactCounts): number {
  return c.key + c.account + c.battletag + c.path;
}

/**
 * Redacts a serialized JSON body leaf by leaf and serializes it again, so the result is still valid JSON whatever
 * the replacement does to escapes. A body that does not parse is redacted as plain text.
 */
export function redactJsonBody(redact: Redactor, body: string): { text: string; counts: RedactCounts } {
  let parsed: unknown;
  try {
    parsed = JSON.parse(body);
  } catch {
    return redact(body);
  }
  let counts = emptyCounts();
  const str = (v: string): string => {
    const r = redact(v);
    counts = addCounts(counts, r.counts);
    return r.text;
  };
  const walk = (v: unknown): unknown => {
    if (typeof v === "string") return str(v);
    if (Array.isArray(v)) return v.map(walk);
    if (v !== null && typeof v === "object") {
      const o: Record<string, unknown> = {};
      for (const k of Object.keys(v)) Object.defineProperty(o, str(k), { value: walk((v as Record<string, unknown>)[k]), enumerable: true, writable: true, configurable: true });
      return o;
    }
    return v;
  };
  const text = JSON.stringify(walk(parsed));
  return { text, counts };
}
