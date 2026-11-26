// Azeroth Oracle helper page. Plain JavaScript, no libraries, no external requests. Text from the API is put on the
// page with textContent. The only innerHTML is the cards' `html`, which the server builds with every string escaped
// (companion/src/render.ts); the page also runs under a CSP that allows no inline script and no inline style.
"use strict";

const token = document.querySelector('meta[name="oracle-token"]').content;
const SVG_NS = document.querySelector("svg.sprite").namespaceURI;
const $ = (id) => document.getElementById(id);
let status = null;
let settings = null;
let models = [];
let modelsLoaded = false;
let selectedModel = null;
let currentView = null;
let openStepName = null;
let askBusy = false;

async function api(method, path, body) {
  const init = { method, headers: { "X-Oracle-Token": token } };
  if (body !== undefined) {
    init.headers["Content-Type"] = "application/json";
    init.body = JSON.stringify(body);
  }
  const res = await fetch(path, init);
  let data = null;
  try {
    data = await res.json();
  } catch {
    data = null;
  }
  if (!res.ok) {
    const e = new Error((data && data.error && data.error.message) || "Request failed (" + res.status + ").");
    e.code = data && data.error && data.error.code;
    e.status = res.status;
    throw e;
  }
  return data;
}

function say(id, text, kind) {
  const el = $(id);
  el.textContent = text;
  el.className = "state" + (kind ? " " + kind : "");
}

function el(tag, cls, text) {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text !== undefined) e.textContent = text;
  return e;
}

function glyph(name, cls) {
  const svg = document.createElementNS(SVG_NS, "svg");
  svg.setAttribute("class", cls);
  svg.setAttribute("aria-hidden", "true");
  svg.setAttribute("focusable", "false");
  const use = document.createElementNS(SVG_NS, "use");
  use.setAttribute("href", "#g-" + name);
  svg.appendChild(use);
  return svg;
}

function eur(n) {
  return "€" + (Number.isFinite(n) ? n.toFixed(n > 0 && n < 1 ? 4 : 2) : "0.00");
}

function ago(sec) {
  if (sec < 90) return "just now";
  if (sec < 5400) return Math.round(sec / 60) + " minutes ago";
  if (sec < 172800) return Math.round(sec / 3600) + " hours ago";
  return Math.round(sec / 86400) + " days ago";
}

function shortModel(id) {
  const m = models.find((x) => x.id === id);
  if (m && m.name) return m.name.replace(/^[^:]{1,40}:\s*/, "");
  return String(id || "").replace(/^[^/]*\//, "");
}

// ---- views ---------------------------------------------------------------------------------

function show(view, opts) {
  currentView = view;
  for (const v of ["settings", "ask", "spend"]) $("view-" + v).hidden = v !== view;
  for (const b of document.querySelectorAll(".tab")) {
    if (b.dataset.view === view) b.setAttribute("aria-current", "page");
    else b.removeAttribute("aria-current");
  }
  if (view === "settings") loadSetup(opts && opts.step);
  if (view === "spend") loadSpend();
  if (view === "ask") refreshPending();
}

// ---- header pills --------------------------------------------------------------------------

function setPill(id, value, attention) {
  $(id + "-value").textContent = value;
  const b = $(id);
  b.classList.toggle("attention", !!attention);
  const label = b.querySelector(".pill-label").textContent;
  b.setAttribute("aria-label", label + ": " + value + (attention ? ", needs attention. Open the setting." : ". Open the setting."));
}

function renderPills() {
  if (status) {
    setPill("pill-key", status.keyPresent ? "Saved" : "Missing", !status.keyPresent);
    setPill("pill-model", shortModel(status.model) || "Not set", !status.model);
    const l = status.ledger;
    const full = l.capEur <= 0 || l.monthEur >= l.capEur * 0.9;
    setPill("pill-spend", eur(l.monthEur) + " of " + eur(l.capEur), full);
  }
  if (settings) {
    setPill("pill-folder", settings.wowDirOk ? "Found" : "Not set", !settings.wowDirOk);
    $("pending-nofolder").hidden = settings.wowDirOk;
  }
}

function renderStatus() {
  renderPills();
  const sel = $("char-select");
  const before = sel.value;
  sel.textContent = "";
  for (const s of status.snapshots) {
    const o = document.createElement("option");
    o.value = s.key;
    o.textContent = s.key + " (" + ago(s.ageSec) + (s.origin === "paste" ? ", pasted" : "") + ")";
    sel.appendChild(o);
  }
  if (status.snapshots.length === 0) {
    const o = document.createElement("option");
    o.value = "";
    o.textContent = "No character yet";
    sel.appendChild(o);
  }
  if (before && status.snapshots.some((s) => s.key === before)) sel.value = before;
  const none = status.snapshots.length === 0;
  // characters whose saved data a newer addon wrote: the helper cannot read it and says so
  const newer = status.newerAddon;
  let hint = none
    ? "The helper has no character data yet. Log out, or click Reload in the Azeroth Oracle window in the game once, or paste a snapshot under Advanced. You can still ask general questions."
    : "Answers use this character's saved data (data build " + (status.dataBuild || "unknown") + ").";
  if (newer) hint = (none ? "" : hint + " ") + "Not in the list: " + newer.keys.join(", ") + ". " + newer.message;
  $("char-hint").textContent = hint;
  renderPending(status.pending);
  if (status.bridge) renderBridge(status.bridge);
}

async function refreshStatus() {
  status = await api("GET", "/api/status");
  renderStatus();
}

async function refreshSettings() {
  settings = await api("GET", "/api/settings");
  renderPills();
  renderSteps();
}

// ---- settings: the four steps --------------------------------------------------------------

const STEPS = ["key", "model", "folder", "cap"];
const STEP_NAMES = { key: "the key", model: "the model", folder: "the game folder", cap: "the cap" };

function stepDone(name) {
  if (!settings) return false;
  if (name === "key") return settings.keyPresent;
  if (name === "model") return !!settings.model;
  if (name === "folder") return settings.wowDirOk;
  return Number.isFinite(settings.capEur);
}

function stepSummary(name) {
  if (!settings) return "";
  if (name === "key") return settings.keyPresent ? (settings.keySource === "env" ? "Set in the environment" : "Saved") : "No key yet";
  if (name === "model") return shortModel(settings.model) + (settings.model === settings.recommendedModel ? " (recommended)" : "");
  if (name === "folder") return settings.wowDirOk ? settings.wowDir : settings.wowDir ? "Not a game folder" : "Not set";
  return eur(settings.capEur) + " a month, web search " + (settings.webSearch ? "on" : "off");
}

function renderSteps() {
  for (const name of STEPS) {
    const done = stepDone(name);
    const st = $("state-" + name + "-step");
    st.textContent = done ? "Done" : "To do";
    st.className = "step-state " + (done ? "done" : "todo");
    $("step-" + name).classList.toggle("is-done", done);
    $("sum-" + name).textContent = stepSummary(name);
  }
  const firstRun = status ? status.setupNeeded : false;
  $("h-settings").textContent = firstRun ? "Set up the helper" : "Settings";
}

function openStep(name, focus) {
  openStepName = name;
  $("setup-done").hidden = name !== "done";
  for (const s of STEPS) {
    const open = s === name;
    $("body-" + s).hidden = !open;
    $("head-" + s).setAttribute("aria-expanded", open ? "true" : "false");
    $("step-" + s).classList.toggle("is-open", open);
  }
  if (name === "done") {
    const left = STEPS.filter((s) => !stepDone(s)).map((s) => STEP_NAMES[s]);
    $("h-done").textContent = left.length ? "Almost set" : "You are set";
    $("done-todo").textContent = left.length ? "Still to do: " + left.join(" and ") + ". Open the step above to finish it." : "";
    $("done-todo").hidden = left.length === 0;
    if (focus) $("setup-done").focus();
    return;
  }
  if (name === "model" && !modelsLoaded) loadModels(false);
  if (focus) $("head-" + name).focus();
}

async function loadSetup(step) {
  try {
    await refreshSettings();
  } catch (e) {
    say("key-state", e.message, "err");
    return;
  }
  say(
    "key-state",
    settings.keyPresent ? "A key is saved (from the " + { env: "environment or .env file", config: "helper's settings" }[settings.keySource] + ")." : "",
    settings.keyPresent ? "ok" : "",
  );
  $("cap-input").value = String(settings.capEur);
  $("web-input").checked = settings.webSearch;
  $("folder-input").value = settings.wowDir || "";
  say("folder-state", settings.wowDir ? (settings.wowDirOk ? "Game folder found." : "That folder is not a game folder.") : "", settings.wowDirOk ? "ok" : "err");
  renderFolderCandidates();
  renderPriceChoice();
  renderPriceFiles();
  if (modelsLoaded) renderModels();
  showEnvLocks();
  const first = STEPS.find((s) => !stepDone(s));
  openStep(step || first || openStepName || null, !!step);
}

function renderFolderCandidates() {
  const box = $("folder-candidates");
  box.textContent = "";
  for (const c of settings.wowDirCandidates) {
    const label = el("label", "check choice");
    const r = document.createElement("input");
    r.type = "radio";
    r.name = "folder";
    r.value = c;
    r.checked = c === settings.wowDir;
    r.addEventListener("change", () => {
      $("folder-input").value = c;
    });
    label.append(r, el("span", "path", c));
    box.appendChild(label);
  }
  if (settings.wowDirCandidates.length === 0) {
    box.appendChild(el("p", "hint", "No game folder was found in the usual places. Type its path below."));
  }
}

async function loadModels(refresh) {
  // a model locked by the environment keeps its note through loading and through a failed load
  const locked = isLocked("model");
  if (!locked) say("model-state", "Loading the model list...", "");
  try {
    const r = await api("GET", "/api/models" + (refresh ? "?refresh=1" : ""));
    models = r.models;
    modelsLoaded = true;
    renderModels();
    renderPills();
    if (settings) renderSteps();
    // the list loads after the lock notes are shown: a locked model keeps its note
    say("model-state", isLocked("model") ? lockNote("model") : models.length + " models can use the helper's tools.", "");
  } catch (e) {
    const failed = e.message + " Check the internet connection, then reload the list.";
    say("model-state", locked ? lockNote("model") + " " + failed : failed, "err");
  }
}

function usd(v) {
  if (v === null || v === undefined) return "?";
  return "$" + (v === 0 ? "0" : v < 1 ? v.toFixed(3) : v.toFixed(2));
}

function priceText(m) {
  if (!m.priced) return "no listed price, so the cap cannot be kept: it cannot be used";
  let t = usd(m.promptUsdPerMTok) + " in and " + usd(m.completionUsdPerMTok) + " out per million tokens";
  if (m.priceVaries) t += " (the price changes by time of day or prompt size; the cap uses the highest)";
  return t;
}

function renderModels() {
  const f = $("model-filter").value.trim().toLowerCase();
  const box = $("model-list");
  if (!selectedModel) selectedModel = settings && settings.model;
  const rec = settings && settings.recommendedModel;
  box.textContent = "";
  const list = models.filter((m) => !f || m.name.toLowerCase().includes(f) || m.id.toLowerCase().includes(f));
  list.sort((a, b) => (b.id === rec) - (a.id === rec));
  for (const m of list) {
    const label = el("label", "model-row");
    if (!m.priced) label.classList.add("unpriced");
    const r = document.createElement("input");
    r.type = "radio";
    r.name = "model";
    r.value = m.id;
    r.disabled = !m.priced;
    r.checked = m.id === selectedModel;
    r.addEventListener("change", () => {
      selectedModel = m.id;
      showModelDetail();
    });
    const name = el("span", "m-name");
    name.append(el("span", "m-title", m.name));
    if (m.id === rec) name.append(el("span", "badge rec", "Recommended"));
    if (settings && m.id === settings.model) name.append(el("span", "badge cur", "In use"));
    name.append(el("span", "m-id", m.id));
    label.append(r, name, el("span", "num m-price", usd(m.promptUsdPerMTok)), el("span", "num m-price", usd(m.completionUsdPerMTok)));
    box.appendChild(label);
  }
  if (list.length === 0) box.appendChild(el("p", "hint pad", models.length ? "No model matches that search." : "The list is empty. Reload it."));
  showModelDetail();
}

function showModelDetail() {
  const m = models.find((x) => x.id === selectedModel);
  $("model-detail").textContent = m
    ? m.name + ": " + priceText(m) + "; reads up to " + m.contextLength.toLocaleString("en") + " tokens" + (m.reasoning ? "; can reason" : "") + "."
    : "";
}

// ---- settings: the price files (optional) --------------------------------------------------

function renderPriceChoice() {
  $("tsm-region").value = (settings && settings.tsmRegion) || "";
  $("tsm-realm").value = (settings && settings.tsmRealm) || "";
}

// One line per file: how many items, when it was fetched, how old the data is, and the last error in plain words.
function renderPriceFiles() {
  const list = $("tsm-files");
  list.textContent = "";
  if (!settings) return;
  const info = settings.tsm || {};
  const files = Array.isArray(info.files) ? info.files : [];
  if (!settings.tsmRegion || !settings.tsmRealm) {
    list.appendChild(el("li", "hint", "Off. No price file is fetched."));
    return;
  }
  if (files.length === 0) {
    const seen = Array.isArray(info.factions) && info.factions.length > 0;
    list.appendChild(
      el(
        "li",
        "hint",
        seen
          ? "No file fetched yet. The first one arrives within a minute."
          : "No file fetched yet. The helper has to see one of your characters first: set the game folder above, then log in to the game and log out once.",
      ),
    );
  }
  const now = Date.now() / 1000;
  for (const f of files) {
    const li = el("li");
    li.appendChild(el("strong", null, String(f.file)));
    const held = Number.isFinite(f.items) && Number.isFinite(f.fetchedAt) && Number.isFinite(f.updatedAt);
    const text = held
      ? f.items.toLocaleString("en-US") + " items, fetched " + ago(now - f.fetchedAt) + ". The data is from " + ago(now - f.updatedAt) + "."
      : "Not fetched yet.";
    li.appendChild(el("span", "file-info", " " + text));
    if (f.error) li.appendChild(el("span", "file-error", "Last try: " + String(f.error)));
    list.appendChild(li);
  }
  // why the game's copy is not written, in the helper's words
  if (typeof info.gameFile === "string" && info.gameFile !== "") {
    const li = el("li");
    li.appendChild(el("strong", null, "In the game"));
    li.appendChild(el("span", "file-error", info.gameFile));
    list.appendChild(li);
  }
}

// After a change the helper fetches in the background: look again a few times so the list fills in.
function pollPriceFiles() {
  for (const ms of [3000, 10000, 30000]) {
    setTimeout(async () => {
      try {
        const fresh = await api("GET", "/api/settings");
        if (settings) settings.tsm = fresh.tsm;
        renderPriceFiles();
      } catch {
        // the next look, or the next visit to this view, shows it
      }
    }, ms);
  }
}

$("tsm-use").addEventListener("click", async () => {
  const region = $("tsm-region").value;
  const realm = $("tsm-realm").value;
  if ((region === "") !== (realm === "")) return say("tsm-state", "Choose both a region and a realm type, or set both to Off.", "err");
  if (await saveSettings({ tsmRegion: region, tsmRealm: realm }, "tsm-state")) {
    renderPriceChoice();
    renderPriceFiles();
    pollPriceFiles();
  }
});

// a setting an environment variable (or .env) sets cannot be changed here: the server refuses it
const ENV_NAMES = { capEur: "ORACLE_CAP_EUR", model: "ORACLE_MODEL", wowDir: "ORACLE_WOW_DIR" };
const isLocked = (field) => !!settings && Array.isArray(settings.envLocked) && settings.envLocked.includes(field);
const lockNote = (field) => "Set by " + ENV_NAMES[field] + " in the environment or .env; change it there.";
function showEnvLocks() {
  const note = lockNote;
  $("cap-input").disabled = isLocked("capEur");
  $("model-use").disabled = isLocked("model");
  $("folder-use").disabled = isLocked("wowDir");
  $("folder-input").disabled = isLocked("wowDir");
  if (isLocked("capEur")) say("cap-state", note("capEur"), "");
  if (isLocked("model")) say("model-state", note("model"), "");
  if (isLocked("wowDir")) say("folder-state", note("wowDir") + (settings.wowDirOk ? " Game folder found." : ""), settings.wowDirOk ? "ok" : "err");
}

async function saveSettings(patch, stateId) {
  say(stateId, "Saving...", "");
  try {
    settings = await api("POST", "/api/settings", patch);
    say(stateId, "Saved.", "ok");
    renderSteps();
    await refreshStatus();
    return true;
  } catch (e) {
    say(stateId, e.message, "err");
    return false;
  }
}

$("key-form").addEventListener("submit", async (ev) => {
  ev.preventDefault();
  const input = $("key-input");
  const key = input.value.trim();
  if (!key) return say("key-state", "Paste your key first.", "err");
  say("key-state", "Saving and checking the key...", "");
  try {
    const r = await api("POST", "/api/key", { key });
    input.value = "";
    say(
      "key-state",
      r.verified === true
        ? "Key saved, and OpenRouter accepted it."
        : r.verified === false
          ? "Key saved, but OpenRouter refused it. Check that you copied all of it."
          : "Key saved. It could not be checked right now; the first question will tell.",
      r.verified === false ? "err" : "ok",
    );
    await refreshStatus();
    await refreshSettings();
  } catch (e) {
    say("key-state", e.message, "err");
  }
});
$("key-remove").addEventListener("click", async () => {
  try {
    const r = await api("DELETE", "/api/key");
    say("key-state", r.keyPresent ? "The saved key is removed. Another key is still set in the " + r.keySource + "." : "The key is removed.", "ok");
    await refreshStatus();
    await refreshSettings();
  } catch (e) {
    say("key-state", e.message, "err");
  }
});
$("model-filter").addEventListener("input", renderModels);
$("models-refresh").addEventListener("click", () => loadModels(true));
$("model-use").addEventListener("click", async () => {
  const id = selectedModel;
  if (!id) return say("model-state", "Pick a model first.", "err");
  if (await saveSettings({ model: id }, "model-state")) renderModels();
});
$("folder-use").addEventListener("click", () => {
  const dir = $("folder-input").value.trim();
  if (!dir) return say("folder-state", "Pick or type a folder.", "err");
  saveSettings({ wowDir: dir }, "folder-state");
});
$("cap-use").addEventListener("click", () => {
  if (isLocked("capEur")) return saveSettings({ webSearch: $("web-input").checked }, "cap-state");
  const cap = Number($("cap-input").value);
  if ($("cap-input").value.trim() === "" || !Number.isFinite(cap)) return say("cap-state", "Enter a number of euro.", "err");
  saveSettings({ capEur: cap, webSearch: $("web-input").checked }, "cap-state");
});
for (const s of STEPS) {
  $("head-" + s).addEventListener("click", () => openStep(openStepName === s ? null : s, false));
}
for (const b of document.querySelectorAll("[data-next]")) b.addEventListener("click", () => openStep(b.dataset.next, true));
$("pending-set-folder").addEventListener("click", () => show("settings", { step: "folder" }));
$("bridge-input").addEventListener("change", async () => {
  bridgeSaving = true;
  try {
    await saveSettings({ clipboardBridge: $("bridge-input").checked }, "bridge-state");
  } finally {
    bridgeSaving = false;
  }
  if (status.bridge) renderBridge(status.bridge);
});
$("go-ask").addEventListener("click", () => {
  show("ask");
  $("question").focus();
});

// ---- cards ---------------------------------------------------------------------------------

const KINDS = ["profession", "gear", "whatnext", "snapshot", "price", "lookup", "training", "answer", "pending", "missing", "error", "help"];

// The server's card html carries no glyphs and UTC times; this adds the glyph by kind and shows the local time.
function finishCards(root) {
  for (const card of root.querySelectorAll("article.card")) {
    const kind = KINDS.find((k) => card.classList.contains("kind-" + k)) || "answer";
    const header = card.querySelector(":scope > header");
    if (header && !header.querySelector(".card-glyph")) header.prepend(glyph(kind, "card-glyph"));
    for (const t of card.querySelectorAll("time[datetime]")) {
      const d = new Date(t.getAttribute("datetime"));
      if (!Number.isNaN(d.getTime())) t.textContent = d.toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });
    }
  }
}

// ---- ask -----------------------------------------------------------------------------------

const isMac = /Mac|iPhone|iPad/.test(navigator.platform || navigator.userAgent);
$("ask-kbd").textContent = (isMac ? "Cmd" : "Ctrl") + "+Enter sends. Each answer costs a little from your OpenRouter credit.";

for (const chip of document.querySelectorAll("#chips .chip")) {
  chip.addEventListener("click", () => {
    $("question").value = chip.textContent;
    $("question").focus();
  });
}
$("question").addEventListener("keydown", (ev) => {
  if (ev.key === "Enter" && (ev.ctrlKey || ev.metaKey)) {
    ev.preventDefault();
    $("ask-form").requestSubmit();
  }
});

function addAnswer(r, question, charKey, model) {
  const entry = el("article", "entry");
  const head = el("div", "entry-head");
  const q = el("p", "entry-q");
  q.append(el("span", "entry-label", "You asked"), document.createTextNode(" " + question));
  head.append(q, el("p", "entry-who", (charKey ? charKey + ", " : "") + new Date().toLocaleTimeString(undefined, { timeStyle: "short" })));
  const cards = el("div", "entry-cards");
  // r.html is built by the server with every string escaped
  cards.innerHTML = r.html;
  finishCards(cards);
  const meta = el(
    "p",
    "entry-meta",
    "Cost " + eur(r.costEur) + (r.estimated ? " (an upper estimate)" : "") + ", " + r.rounds + " model call" + (r.rounds === 1 ? "" : "s") + ", " + model + ".",
  );
  entry.append(head, cards, meta);
  $("thread").prepend(entry);
  $("thread-empty").hidden = true;
  $("copy-text").value = r.answer;
  $("copy-box").hidden = false;
  $("copy-empty").hidden = true;
}

let workingTimer = null;
function working(on, text) {
  clearInterval(workingTimer);
  $("working").hidden = !on;
  if (!on) return;
  const started = Date.now();
  $("working-text").textContent = text;
  $("working-secs").textContent = "0";
  workingTimer = setInterval(() => {
    $("working-secs").textContent = String(Math.floor((Date.now() - started) / 1000));
  }, 1000);
}

// What a failed question means for the player, and what to do about it.
function explain(e) {
  const c = e.code || "";
  const goto = (label, step) => ({ label, run: () => show("settings", { step }) });
  if (c === "no_key") return { title: "No OpenRouter key yet", next: "The helper needs your key to ask a model. Add it in Settings.", actions: [goto("Add your key", "key")] };
  if (c === "unauthorized" || c === "forbidden")
    return { title: "OpenRouter refused the key", next: "The key may be mistyped, revoked or out of credit. Paste it again in Settings.", actions: [goto("Check the key", "key")] };
  if (c === "cap_reached")
    return { title: "This month's cap is reached", next: "The helper stops before a question could take the month past your cap. Raise the cap, or wait for next month.", actions: [goto("Raise the cap", "cap"), { label: "See the spend", run: () => show("spend") }] };
  if (c === "no_prices") return { title: "This model has no listed price", next: "Without a price the helper cannot keep your cap. Pick another model.", actions: [goto("Pick a model", "model")] };
  if (c === "payment_required") return { title: "Your OpenRouter account has no credit left", next: "Add credit on openrouter.ai, then ask again.", actions: [] };
  if (["no_endpoints", "not_found", "length", "provider_error", "bad_response", "bad_request"].includes(c))
    return { title: "The model could not answer", next: "This model refused or failed on the question. Ask again, or pick another model in Settings.", actions: [goto("Pick another model", "model")] };
  if (["rate_limited", "server_error", "timeout", "network"].includes(c))
    return { title: "OpenRouter did not answer in time", next: "This is usually brief. Wait a moment and ask again.", actions: [] };
  if (c === "newer_addon") return { title: "The helper is older than the addon", next: "The addon in the game was updated and this helper was not. Update the helper, then ask again.", actions: [] };
  if (c === "no_snapshot") {
    if (settings && !settings.wowDirOk)
      return { title: "The helper cannot find the game folder", next: "Without it the helper cannot read your character. Set the game folder in Settings.", actions: [goto("Set the game folder", "folder")] };
    return { title: "No saved data for that character", next: "In the game, log out or click Reload in the Azeroth Oracle window once so the game saves your character, then ask again.", actions: [] };
  }
  if (c.startsWith("host_"))
    return { title: "The helper could not run its game-data tools", next: "LuaJIT may be missing or blocked. The README's install steps say how to fix it.", actions: [] };
  if (c === "bad_value") return { title: "The question could not be sent", next: "Questions are 1 to 500 characters.", actions: [] };
  return { title: "Something went wrong", next: "Ask again. If it keeps failing, the message below says more.", actions: [] };
}

function showError(e) {
  const x = explain(e);
  $("ask-error-title").textContent = x.title;
  $("ask-error-next").textContent = x.next;
  $("ask-error-detail").textContent = "Details: " + e.message;
  const box = $("ask-error-actions");
  box.textContent = "";
  for (const a of x.actions) {
    const b = el("button", "secondary", a.label);
    b.type = "button";
    b.addEventListener("click", a.run);
    box.appendChild(b);
  }
  $("ask-error").hidden = false;
  $("ask-error").focus();
}

$("ask-form").addEventListener("submit", async (ev) => {
  ev.preventDefault();
  if (askBusy) return;
  const question = $("question").value.trim();
  $("ask-error").hidden = true;
  if (!question) {
    $("ask-state").textContent = "Type a question first.";
    $("question").focus();
    return;
  }
  const charKey = $("char-select").value || "";
  const model = status ? status.model : "";
  askBusy = true;
  $("ask-button").disabled = true;
  $("ask-state").textContent = "Asking the model. This can take a minute.";
  working(true, "Asking " + shortModel(model) + ". This can take a minute.");
  try {
    const r = await api("POST", "/api/ask", { question, key: charKey || undefined });
    $("ask-state").textContent = "The answer is ready.";
    addAnswer(r, question, charKey, model);
    $("question").value = "";
  } catch (e) {
    $("ask-state").textContent = "";
    showError(e);
  } finally {
    working(false);
    askBusy = false;
    $("ask-button").disabled = false;
    refreshStatus().catch(() => {});
  }
});

$("copy-button").addEventListener("click", async () => {
  const t = $("copy-text");
  try {
    await navigator.clipboard.writeText(t.value);
  } catch {
    t.select();
    document.execCommand("copy");
  }
  say("copy-state", "Copied. In the game, click Paste in the Azeroth Oracle window and paste it.", "ok");
});

$("paste-button").addEventListener("click", async () => {
  const text = $("paste-text").value.trim();
  if (!text) return say("paste-state", "Paste the text first.", "err");
  try {
    const r = await api("POST", "/api/paste", { text });
    $("paste-text").value = "";
    await refreshStatus();
    if (r.kind === "ask") {
      $("char-select").value = r.key;
      $("question").value = r.question;
      say("paste-state", "Question and snapshot read. Press Ask to answer it.", "ok");
      $("question").focus();
    } else {
      if (r.kind === "snap") $("char-select").value = r.key;
      say("paste-state", r.kind === "snap" ? "Snapshot read for " + r.key + "." : "Price book read.", "ok");
    }
  } catch (e) {
    say("paste-state", e.message, "err");
  }
});

// ---- questions from the game ---------------------------------------------------------------

const STATE_TEXT = { new: "waiting", answering: "answering", answered: "answered", stale: "not answered", failed: "failed" };
const shownPending = new Map(); // id -> {sig, node}

function pendingSig(it) {
  return [it.state, it.shown ? 1 : 0, it.error || "", it.answer ? it.answer.costEur : "", it.answer && it.answer.html ? it.answer.html.length : 0].join("|");
}

function askedText(it) {
  return "Asked " + ago(Math.max(0, Math.floor(Date.now() / 1000) - it.askedAt)) + ".";
}

function pendingNode(it) {
  const div = el("article", "pending-item state-" + it.state);
  div.dataset.id = it.id;
  const head = el("div", "pending-head");
  head.append(el("p", "pending-q", it.text), el("span", "chip-state " + it.state, STATE_TEXT[it.state] || it.state));
  div.appendChild(head);
  if (typeof it.askedAt === "number") {
    div.appendChild(el("p", "hint asked", askedText(it)));
  }
  if (it.error) div.appendChild(el("p", "state err", it.error));
  if (it.state === "stale") div.appendChild(el("p", "hint", "It waited too long to be answered automatically."));
  if (it.state === "answered") {
    if (it.shown) {
      // the save file no longer holds the question: the game loaded the answer or the player dropped it (12.7)
      div.appendChild(el("p", "hint", "The game no longer waits for this answer."));
    } else {
      const p = el("p", "load-hint");
      p.append(glyph("check", "inline-glyph"), document.createTextNode(" In the game, click Load the answer."));
      div.appendChild(p);
    }
    if (it.answer) div.appendChild(el("p", "entry-meta", "Cost " + eur(it.answer.costEur) + "."));
  }
  if ((it.state === "answered" || it.state === "failed") && it.answer && it.answer.html) {
    const d = el("details", "pending-answer");
    d.appendChild(el("summary", "", "Read the answer here"));
    const a = el("div", "entry-cards");
    a.innerHTML = it.answer.html; // escaped by the server
    finishCards(a);
    d.appendChild(a);
    div.appendChild(d);
  }
  if (it.state === "stale" || it.state === "failed") {
    const b = el("button", "secondary", "Answer now");
    b.type = "button";
    // one line for a refused try, reused: the list keeps this node while the question's state stays the same
    const refused = el("p", "state err", "");
    refused.hidden = true;
    b.addEventListener("click", async () => {
      b.disabled = true;
      refused.hidden = true;
      try {
        await api("POST", "/api/pending/answer", { id: it.id });
      } catch (e) {
        refused.textContent = e.message;
        refused.hidden = false;
      }
      // the try is over either way; a second failure with the same message leaves this node in the list
      b.disabled = false;
      refreshStatus().catch(() => {});
    });
    div.append(b, refused);
  }
  return div;
}

// Keyed: an item is rebuilt only when it changed, so an open answer stays open while the list polls.
function renderPending(items) {
  const box = $("pending-list");
  const list = items || [];
  $("pending-empty").hidden = list.length > 0;
  const keep = new Set();
  let prev = null;
  for (const it of list) {
    keep.add(it.id);
    const sig = pendingSig(it);
    let cur = shownPending.get(it.id);
    if (!cur || cur.sig !== sig) {
      const node = pendingNode(it);
      const wasOpen = cur && cur.node.querySelector("details[open]");
      if (wasOpen && node.querySelector("details")) node.querySelector("details").open = true;
      if (cur) cur.node.replaceWith(node);
      cur = { sig, node };
      shownPending.set(it.id, cur);
    } else if (typeof it.askedAt === "number") {
      // a kept node still tells the time
      const asked = cur.node.querySelector(".asked");
      if (asked) asked.textContent = askedText(it);
    }
    const want = prev ? prev.nextSibling : box.firstChild;
    if (cur.node !== want) box.insertBefore(cur.node, want);
    prev = cur.node;
  }
  for (const [id, cur] of shownPending) {
    if (!keep.has(id)) {
      cur.node.remove();
      shownPending.delete(id);
    }
  }
}

function refreshPending() {
  return api("GET", "/api/pending")
    .then((r) => {
      renderPending(r.items);
      if (r.bridge) renderBridge(r.bridge);
    })
    .catch(() => {});
}

// ---- the clipboard bridge ------------------------------------------------------------------

let bridgeSaving = false;

function bridgeLine(b) {
  if (!b.available) return ["The clipboard bridge works on Windows and macOS only.", ""];
  if (!b.on) return ["Off.", ""];
  const last = b.last;
  if (last && last.state === "answering") return ["Answering the question you copied...", ""];
  if (last && last.note) return [last.note, "err"];
  if (!b.running) return [b.note || "Starting the clipboard watcher...", b.note ? "err" : ""];
  if (b.note) return [b.note, "err"];
  if (last && last.state === "answered") {
    return ["Answered \u201c" + last.question + "\u201d for " + eur(last.costEur || 0) + ". The answer is on your clipboard: in the game, click Paste answer and press Ctrl+V.", "ok"];
  }
  if (last && last.state === "failed") return ["Could not answer: " + last.error + " The game gets a card that says so when you paste.", "err"];
  return ["On. Copy a question in the game.", "ok"];
}

function renderBridge(b) {
  const input = $("bridge-input");
  if (!bridgeSaving) input.checked = b.on;
  input.disabled = !b.available;
  const [text, kind] = bridgeLine(b);
  if (!bridgeSaving) say("bridge-state", text, kind);
}

// ---- spend ---------------------------------------------------------------------------------

async function loadSpend() {
  try {
    const l = await api("GET", "/api/ledger");
    $("tile-month").textContent = eur(l.totalEur);
    $("tile-cap").textContent = eur(l.capEur);
    $("tile-left").textContent = eur(Math.max(0, l.capEur - l.totalEur));
    const share = l.capEur > 0 ? Math.min(1, l.totalEur / l.capEur) : 1;
    const bar = $("spend-progress");
    bar.value = share;
    bar.textContent = Math.round(share * 100) + "%";
    bar.classList.toggle("high", share >= 0.9);
    $("spend-summary").textContent =
      l.month + ": " + eur(l.totalEur) + " spent of a " + eur(l.capEur) + " cap. " + (l.rows.length ? "The newest model calls come first." : "");
    const body = $("spend-table").querySelector("tbody");
    body.textContent = "";
    for (const r of l.rows) {
      const tr = document.createElement("tr");
      const cells = [r.ts.replace("T", " ").slice(0, 19), r.model, String(r.promptTokens), String(r.completionTokens), eur(r.costEur), r.costSource + (r.estimated ? " (estimate)" : "")];
      cells.forEach((c, i) => {
        const td = document.createElement("td");
        if (i >= 2 && i <= 4) td.className = "num";
        td.textContent = c;
        tr.appendChild(td);
      });
      body.appendChild(tr);
    }
    $("spend-wrap").hidden = l.rows.length === 0;
    $("spend-empty").hidden = l.rows.length > 0;
  } catch (e) {
    $("spend-summary").textContent = e.message;
  }
}

// ---- start ---------------------------------------------------------------------------------

for (const b of document.querySelectorAll(".tab")) b.addEventListener("click", () => show(b.dataset.view));
for (const p of document.querySelectorAll(".pill")) p.addEventListener("click", () => show("settings", { step: p.dataset.step }));

(async () => {
  try {
    await refreshSettings();
    await refreshStatus();
    renderSteps();
    show(status.setupNeeded ? "settings" : "ask");
    // the model list gives the header its short model name; the helper keeps it cached
    if (!modelsLoaded) loadModels(false);
  } catch (e) {
    $("banner").textContent = "The helper did not answer: " + e.message + " Is it still running? Start it again and reload this page.";
    $("banner").hidden = false;
    show("ask");
  }
  setInterval(() => {
    if (document.visibilityState === "visible" && currentView === "ask") refreshPending();
  }, 2000);
  setInterval(() => {
    if (document.visibilityState === "visible") refreshStatus().catch(() => {});
  }, 15000);
})();
