import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import { TEST_KEY } from "./harness.ts";

test("a full fake ask and a provider error echoing the key write nothing to stdout or stderr", () => {
  const child = path.join(path.dirname(fileURLToPath(import.meta.url)), "child-ask.ts");
  const r = spawnSync(process.execPath, [child], { encoding: "utf8", env: { PATH: process.env.PATH ?? "" } });
  assert.equal(r.status, 0, r.stderr);
  assert.equal(r.stdout, "done\n");
  assert.equal(r.stderr, "");
  assert.ok(!r.stdout.includes(TEST_KEY) && !r.stderr.includes(TEST_KEY));
});
