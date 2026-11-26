import { test } from "node:test";
import assert from "node:assert/strict";
import { checkNewsUrl, fetchBlizzardNews, htmlToText, NewsError } from "../src/fetchnews.ts";
import { makeRedactor } from "../src/redact.ts";

const OK = "https://worldofwarcraft.blizzard.com/en-us/news/24000001";
const html = (b: string, status = 200, headers: Record<string, string> = {}): Response => new Response(b, { status, headers: { "content-type": "text/html; charset=utf-8", ...headers } });
const redirect = (to: string, status = 302): Response => new Response(null, { status, headers: { location: to } });

function router(map: Record<string, () => Response>): { fetch: (u: string, i?: RequestInit) => Promise<Response>; urls: string[]; inits: RequestInit[] } {
  const r = {
    urls: [] as string[],
    inits: [] as RequestInit[],
    fetch: async (u: string, i?: RequestInit): Promise<Response> => {
      r.urls.push(u);
      r.inits.push(i ?? {});
      const h = map[u];
      return h ? h() : new Response("nope", { status: 404 });
    },
  };
  return r;
}

test("the allow-list: https only, the two hosts exactly, no credentials, no port", () => {
  assert.equal(checkNewsUrl(OK).hostname, "worldofwarcraft.blizzard.com");
  assert.equal(checkNewsUrl("https://news.blizzard.com/en-us/").hostname, "news.blizzard.com");
  for (const bad of [
    "http://worldofwarcraft.blizzard.com/x",
    "https://blizzard.com/x",
    "https://www.blizzard.com/x",
    "https://worldofwarcraft.blizzard.com.evil.example/x",
    "https://evil.example/worldofwarcraft.blizzard.com",
    "https://worldofwarcraft.blizzard.com@evil.example/x",
    "https://user:pw@worldofwarcraft.blizzard.com/x",
    "https://worldofwarcraft.blizzard.com:8443/x",
    "ftp://news.blizzard.com/x",
    "file:///etc/passwd",
    "javascript:alert(1)",
    "//news.blizzard.com/x",
    "not a url",
    "",
  ]) assert.throws(() => checkNewsUrl(bad), NewsError, bad);
});

test("a refused URL makes no request", async () => {
  const r = router({});
  await assert.rejects(fetchBlizzardNews("https://evil.example/x", { fetch: r.fetch }), NewsError);
  assert.equal(r.urls.length, 0);
});

test("fetch: GET, redirect handled by hand, untrusted flag, text only, no credentials sent", async () => {
  const r = router({ [OK]: () => html("<html><head><title>t</title><style>x{}</style></head><body><script>evil()</script><h1>Hotfixes</h1><p>Blacksmithing &amp; more&nbsp;changes</p></body></html>") });
  const n = await fetchBlizzardNews(OK, { fetch: r.fetch, now: () => 1_795_392_000_000 });
  assert.deepEqual(n, { url: OK, fetchedAt: 1795392000, untrusted: true, text: "Hotfixes\nBlacksmithing & more changes" });
  assert.equal(r.inits[0].method, "GET");
  assert.equal(r.inits[0].redirect, "manual");
  assert.ok(!JSON.stringify(r.inits[0].headers).toLowerCase().includes("authorization"));
});

test("redirects: followed up to 3 and only to the allowed hosts", async () => {
  const hop = (n: number): string => `https://news.blizzard.com/h${n}`;
  const r = router({ [OK]: () => redirect(hop(1)), [hop(1)]: () => redirect("/h2"), [hop(2)]: () => redirect(hop(3), 301), [hop(3)]: () => html("<p>end</p>") });
  const n = await fetchBlizzardNews(OK, { fetch: r.fetch });
  assert.equal(n.text, "end");
  assert.equal(n.url, hop(3));
  const four = router({ [OK]: () => redirect(hop(1)), [hop(1)]: () => redirect(hop(2)), [hop(2)]: () => redirect(hop(3)), [hop(3)]: () => redirect(hop(4)), [hop(4)]: () => html("x") });
  await assert.rejects(fetchBlizzardNews(OK, { fetch: four.fetch }), /too many/);
  assert.equal(four.urls.length, 4);
});

test("a redirect to another host, to http, or with credentials is refused and not requested", async () => {
  for (const to of ["https://evil.example/x", "http://news.blizzard.com/x", "https://news.blizzard.com.evil.example/", "https://a:b@news.blizzard.com/", "file:///etc/passwd"]) {
    const r = router({ [OK]: () => redirect(to) });
    await assert.rejects(fetchBlizzardNews(OK, { fetch: r.fetch }), /redirected away/, to);
    assert.deepEqual(r.urls, [OK]);
  }
});

test("size and length: a 512 KB read cap and 20000 characters of text", async () => {
  const big = "<p>" + "a".repeat(2 * 1024 * 1024) + "</p>";
  let pulled = 0;
  const stream = new ReadableStream({
    pull(c) {
      pulled += 65536;
      c.enqueue(new TextEncoder().encode(big.slice(pulled - 65536, pulled)));
      if (pulled >= big.length) c.close();
    },
  });
  const r = router({ [OK]: () => new Response(stream, { status: 200, headers: { "content-type": "text/html" } }) });
  const n = await fetchBlizzardNews(OK, { fetch: r.fetch });
  assert.equal([...n.text].length, 20000);
  assert.ok(pulled <= 512 * 1024 + 65536, `stopped reading near the cap (read ${pulled})`);
});

test("non-200, non-text and timeout are errors", async () => {
  await assert.rejects(fetchBlizzardNews(OK, { fetch: router({ [OK]: () => html("x", 500) }).fetch }), /HTTP 500/);
  await assert.rejects(fetchBlizzardNews(OK, { fetch: router({ [OK]: () => new Response("x", { status: 200, headers: { "content-type": "image/png" } }) }).fetch }), /not text/);
  await assert.rejects(fetchBlizzardNews(OK, { fetch: () => new Promise(() => {}), timeoutMs: 30 }), /in time/);
});

test("a timeout and a transport failure are each logged once, with the URL and no status", async () => {
  const redact = makeRedactor({ accounts: [], home: "/Users/testuser", wowDir: null, key: null, platform: "darwin" });
  for (const [fetch, msg] of [
    [() => new Promise<Response>(() => {}), /in time/],
    [async () => { throw new TypeError("fetch failed"); }, /could not be reached/],
  ] as const) {
    const logged: any[] = [];
    await assert.rejects(fetchBlizzardNews(OK, { fetch, redact, log: (x) => logged.push(x), timeoutMs: 30 }), msg);
    assert.equal(logged.length, 1);
    assert.deepEqual([logged[0].url, logged[0].method, logged[0].status], [OK, "GET", null]);
    assert.equal(typeof logged[0].durationMs, "number");
  }
});

test("a URL that redaction would change is refused; the request is logged", async () => {
  const redact = makeRedactor({ accounts: [], home: "/Users/testuser", wowDir: null, key: null, platform: "darwin" });
  const r = router({ [OK]: () => html("<p>ok</p>") });
  await assert.rejects(fetchBlizzardNews("https://news.blizzard.com/x?p=/Users/testuser/a", { fetch: r.fetch, redact }), /private data/);
  assert.equal(r.urls.length, 0);
  const logged: unknown[] = [];
  await fetchBlizzardNews(OK, { fetch: r.fetch, redact, log: (x) => logged.push(x) });
  assert.equal(logged.length, 1);
  assert.deepEqual([(logged[0] as any).url, (logged[0] as any).method, (logged[0] as any).status], [OK, "GET", 200]);
});

test("htmlToText: entities, numeric references and block breaks", () => {
  assert.equal(htmlToText("<div>a &lt;b&gt; &#65;&#x42; &bogus;</div><div>c</div>"), "a <b> AB &bogus;\nc");
});
