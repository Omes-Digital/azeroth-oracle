import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import { parseJson } from "../src/json.ts";

export const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..");
export const fixture = (...p: string[]): string => path.join(repoRoot, "tests", "fixtures", ...p);
export const readText = (...p: string[]): string => fs.readFileSync(fixture(...p), "utf8");
export const readJson = (...p: string[]): any => parseJson(readText(...p));

export function tmpDir(prefix = "oracle-test-"): string {
  return fs.mkdtempSync(path.join(os.tmpdir(), prefix));
}

export function rmrf(dir: string): void {
  fs.rmSync(dir, { recursive: true, force: true });
}

export function copyDir(from: string, to: string): void {
  fs.cpSync(from, to, { recursive: true });
}

/** Every file under a directory, relative paths with "/" on every system, sorted. */
export function walk(dir: string): string[] {
  const out: string[] = [];
  const rec = (d: string): void => {
    for (const e of fs.readdirSync(d, { withFileTypes: true })) {
      const p = path.join(d, e.name);
      if (e.isDirectory()) rec(p);
      else out.push(path.relative(dir, p).split(path.sep).join("/"));
    }
  };
  rec(dir);
  return out.sort();
}
