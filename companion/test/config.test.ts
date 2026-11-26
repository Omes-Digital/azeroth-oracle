import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";
import { ConfigError, loadConfig, loadKey, parseDotenv } from "../src/config.ts";
import { clearKey, configFile, loadUserConfig, resolveKey, saveUserConfig, setKey, SettingsError } from "../src/settings.ts";
import { rmrf, tmpDir, walk } from "./support.ts";

const TEST_KEY = "sk-or-test-0123456789abcdef";
const isWin = process.platform === "win32";

function setup(): { dir: string; env: Record<string, string>; done: () => void } {
  const dir = tmpDir();
  return { dir, env: { ORACLE_CONFIG_DIR: path.join(dir, "cfg") }, done: () => rmrf(dir) };
}

test("tracked defaults load (12.3)", () => {
  const s = setup();
  try {
    const c = loadConfig(s.env, undefined, { dotenvFile: null });
    assert.equal(c.port, 4747);
    assert.equal(c.capEur, 20);
    assert.equal(c.usdToEur, 1);
    assert.equal(c.maxRounds, 6);
    assert.equal(c.maxTokens, 8000);
    assert.equal(c.baseUrl, "https://openrouter.ai/api/v1");
    assert.equal(c.webSearch, true);
    assert.equal(c.wowDir, null);
    assert.equal(c.model, "deepseek/deepseek-v4.1-flash-1017");
    assert.equal(c.models.extras["anthropic/claude-sonnet-5.5"].cacheControl, true);
    assert.ok(path.isAbsolute(c.dataDir) && c.dataDir.endsWith(path.join("companion", ".data")));
    assert.equal(c.configDir, path.join(s.dir, "cfg"));
  } finally {
    s.done();
  }
});

/** A copy of the tracked companion folder's two config files, with `patch` laid over `config.json`. */
function companionCopy(dir: string, patch: Record<string, unknown>): string {
  const src = path.resolve(import.meta.dirname, "..");
  const out = path.join(dir, "app", "companion");
  fs.mkdirSync(out, { recursive: true });
  const defaults = JSON.parse(fs.readFileSync(path.join(src, "config.json"), "utf8")) as Record<string, unknown>;
  fs.writeFileSync(path.join(out, "config.json"), JSON.stringify({ ...defaults, ...patch }));
  fs.copyFileSync(path.join(src, "models.json"), path.join(out, "models.json"));
  return out;
}

test("dataDir: a packaged build (`@user`) keeps its files in the per-user folder, not beside the program", () => {
  const s = setup();
  try {
    const companionDir = companionCopy(s.dir, { dataDir: "@user" });
    const mac = { platform: "darwin", env: s.env, homedir: "/Users/tester" };
    const c = loadConfig(s.env, mac, { dotenvFile: null, companionDir });
    assert.equal(c.dataDir, "/Users/tester/Library/Application Support/azeroth-oracle");
    // run from source, the tracked default stays inside the repository
    const fromSource = loadConfig(s.env, mac, { dotenvFile: null });
    assert.ok(fromSource.dataDir.endsWith(path.join("companion", ".data")));
  } finally {
    s.done();
  }
});

test("dataDir: ORACLE_DATA_DIR wins in both layouts and must be absolute", () => {
  const s = setup();
  try {
    const custom = path.join(s.dir, "my data");
    const env = { ...s.env, ORACLE_DATA_DIR: custom };
    assert.equal(loadConfig(env, undefined, { dotenvFile: null }).dataDir, custom);
    const companionDir = companionCopy(s.dir, { dataDir: "@user" });
    assert.equal(loadConfig(env, undefined, { dotenvFile: null, companionDir }).dataDir, custom);
    assert.throws(
      () => loadConfig({ ...s.env, ORACLE_DATA_DIR: "relative/dir" }, undefined, { dotenvFile: null }),
      (e: unknown) => e instanceof ConfigError && e.variable === "ORACLE_DATA_DIR",
    );
  } finally {
    s.done();
  }
});

test("luajit: a bare name is looked up on PATH, a relative path is resolved against the companion folder", () => {
  const s = setup();
  try {
    assert.equal(loadConfig(s.env, undefined, { dotenvFile: null }).luajit, "luajit");
    const rel = ["..", "..", "runtime", isWin ? "luajit.exe" : "luajit"].join("/");
    const companionDir = companionCopy(s.dir, { luajit: rel });
    const c = loadConfig(s.env, undefined, { dotenvFile: null, companionDir });
    assert.equal(c.luajit, path.join(s.dir, "runtime", isWin ? "luajit.exe" : "luajit"));
    // the environment value is used as given
    assert.equal(loadConfig({ ...s.env, ORACLE_LUAJIT: "bin/luajit" }, undefined, { dotenvFile: null, companionDir }).luajit, "bin/luajit");
  } finally {
    s.done();
  }
});

test("precedence: environment over user config over defaults", () => {
  const s = setup();
  try {
    saveUserConfig(s.env.ORACLE_CONFIG_DIR, { model: "user/model", capEur: 5, usdToEur: 0.9, wowDir: "/user/wow", webSearch: false, baseUrl: "https://gw.example/v1/" });
    let c = loadConfig(s.env, undefined, { dotenvFile: null });
    assert.deepEqual([c.model, c.capEur, c.usdToEur, c.wowDir, c.webSearch, c.baseUrl], ["user/model", 5, 0.9, "/user/wow", false, "https://gw.example/v1"]);
    c = loadConfig({ ...s.env, ORACLE_MODEL: "env/model", ORACLE_CAP_EUR: "7", ORACLE_USD_TO_EUR: "0.5", ORACLE_WOW_DIR: "/env/wow", ORACLE_PORT: "5000", ORACLE_BASE_URL: "http://localhost:8080/v1" }, undefined, { dotenvFile: null });
    assert.deepEqual([c.model, c.capEur, c.usdToEur, c.wowDir, c.port, c.baseUrl], ["env/model", 7, 0.5, "/env/wow", 5000, "http://localhost:8080/v1"]);
  } finally {
    s.done();
  }
});

test("the .env file sits between the process environment and the user config", () => {
  const s = setup();
  try {
    const envFile = path.join(s.dir, ".env");
    fs.writeFileSync(envFile, "ORACLE_MODEL=dotenv/model\nORACLE_CAP_EUR=3\n");
    saveUserConfig(s.env.ORACLE_CONFIG_DIR, { model: "user/model", capEur: 5 });
    let c = loadConfig(s.env, undefined, { dotenvFile: envFile });
    assert.deepEqual([c.model, c.capEur], ["dotenv/model", 3]);
    c = loadConfig({ ...s.env, ORACLE_MODEL: "env/model" }, undefined, { dotenvFile: envFile });
    assert.equal(c.model, "env/model");
  } finally {
    s.done();
  }
});

test("bad environment values are named, never silently ignored", () => {
  const s = setup();
  try {
    for (const [k, v] of [["ORACLE_PORT", "70000"], ["ORACLE_CAP_EUR", "-1"], ["ORACLE_USD_TO_EUR", "0"], ["ORACLE_BASE_URL", "ftp://x"], ["ORACLE_CAP_EUR", "lots"]]) {
      assert.throws(() => loadConfig({ ...s.env, [k]: v }, undefined, { dotenvFile: null }), (e: unknown) => e instanceof ConfigError && e.variable === k);
    }
  } finally {
    s.done();
  }
});

test("parseDotenv: comments, export, quotes", () => {
  assert.deepEqual(parseDotenv('# c\nexport A=1\nB="two words"\nC=\'x\'\nD=val # tail\n\nbad line\nE=\n'), { A: "1", B: "two words", C: "x", D: "val", E: "" });
});

test("user config file is mode 0o600 in a 0o700 directory, written atomically", { skip: isWin }, () => {
  const s = setup();
  try {
    const dir = s.env.ORACLE_CONFIG_DIR;
    setKey(dir, TEST_KEY);
    assert.equal(fs.statSync(configFile(dir)).mode & 0o777, 0o600);
    assert.equal(fs.statSync(dir).mode & 0o777, 0o700);
    saveUserConfig(dir, { model: "a/b" });
    assert.equal(fs.statSync(configFile(dir)).mode & 0o777, 0o600);
    assert.deepEqual(walk(dir), ["config.json"], "no temp file is left behind");
    assert.equal(loadUserConfig(dir).apiKey, TEST_KEY);
  } finally {
    s.done();
  }
});

test("saveUserConfig merges, null removes, undefined is ignored, bad values are refused", () => {
  const s = setup();
  try {
    const dir = s.env.ORACLE_CONFIG_DIR;
    saveUserConfig(dir, { model: "a/b", capEur: 3 });
    const u = saveUserConfig(dir, { capEur: null, webSearch: false, wowDir: undefined });
    assert.deepEqual(u, { v: 1, model: "a/b", webSearch: false });
    assert.throws(() => saveUserConfig(dir, { capEur: -2 }), SettingsError);
    assert.throws(() => saveUserConfig(dir, { capEur: 10001 }), SettingsError);
    assert.throws(() => saveUserConfig(dir, { webSearch: "yes" as unknown as boolean }), SettingsError);
    assert.deepEqual(loadUserConfig(dir), { v: 1, model: "a/b", webSearch: false });
  } finally {
    s.done();
  }
});

test("a malformed or missing user config reads as empty", () => {
  const s = setup();
  try {
    const dir = s.env.ORACLE_CONFIG_DIR;
    assert.deepEqual(loadUserConfig(dir), { v: 1 });
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(configFile(dir), "{not json");
    assert.deepEqual(loadUserConfig(dir), { v: 1 });
    fs.writeFileSync(configFile(dir), JSON.stringify({ v: 1, capEur: "x", model: "ok/m", evil: 1 }));
    assert.deepEqual(loadUserConfig(dir), { v: 1, model: "ok/m" });
  } finally {
    s.done();
  }
});

test("an environment key wins over a stored one; .env is the environment too", () => {
  assert.deepEqual(resolveKey({ OPENROUTER_API_KEY: "env-key" }, { OPENROUTER_API_KEY: "dot-key" }, { apiKey: "stored" }), { key: "env-key", source: "env" });
  assert.deepEqual(resolveKey({}, { OPENROUTER_API_KEY: "dot-key" }, { apiKey: "stored" }), { key: "dot-key", source: "env" });
  assert.deepEqual(resolveKey({}, {}, { apiKey: "stored" }), { key: "stored", source: "config" });
  assert.deepEqual(resolveKey({ OPENROUTER_API_KEY: "  " }, null, {}), { key: null, source: "none" });
});

test("setKey, clearKey and loadKey: stored key used only when the environment has none", () => {
  const s = setup();
  try {
    const dir = s.env.ORACLE_CONFIG_DIR;
    const cfg = { configDir: dir, dotenvFile: null };
    assert.equal(loadKey(cfg, {}).source, "none");
    setKey(dir, TEST_KEY);
    assert.deepEqual(loadKey(cfg, {}), { key: TEST_KEY, source: "config" });
    assert.deepEqual(loadKey(cfg, { OPENROUTER_API_KEY: "from-env" }), { key: "from-env", source: "env" });
    clearKey(dir);
    assert.equal(loadKey(cfg, {}).source, "none");
    assert.throws(() => setKey(dir, "has space"), SettingsError);
    assert.throws(() => setKey(dir, ""), SettingsError);
    assert.throws(() => setKey(dir, "x".repeat(513)), SettingsError);
    assert.throws(() => setKey(dir, "caf\u00e9"), SettingsError);
  } finally {
    s.done();
  }
});

test("the key is not part of Config", () => {
  const s = setup();
  try {
    setKey(s.env.ORACLE_CONFIG_DIR, TEST_KEY);
    const c = loadConfig({ ...s.env, OPENROUTER_API_KEY: TEST_KEY }, undefined, { dotenvFile: null });
    assert.equal(JSON.stringify(c).includes(TEST_KEY), false);
  } finally {
    s.done();
  }
});
