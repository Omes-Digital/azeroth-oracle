#!/usr/bin/env python3
"""Run the six acceptance checks (docs/contracts.md section 13).

Writes build/check/<n>.log and build/check/summary.json, prints one line per
command and exits 1 when any command has status FAIL.

PASS needs exit code 0, an executed count above zero and nothing skipped, todo
or pending: tests that were only collected, skipped or filtered away do not
count, and a command that left some out does not pass. NOT RUN is never PASS.

--only <n> runs one check and writes build/check/summary-only-<n>.json, so the
last full run's summary.json stays as it was.
"""
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "build", "check")

# the build the committed data was baked from: check 3 reconciles against that build's client tables
with open(os.path.join(ROOT, "AzerothOracle_Data", "manifest.json"), "r", encoding="utf-8") as _f:
    VERSION = json.load(_f)["build"]

# (check number, command, how the executed count is read)
COMMANDS = [
    (1, "luacheck AzerothOracle AzerothOracle_Data", "luacheck"),
    (2, "busted --output=json", "busted"),
    (3, "python3 -m tools.bake.reconcile --version %s --sample 30 --seed 20261123" % VERSION, "reconcile"),
    (3, "python3 -m unittest discover -s tests/python -v", "unittest"),
    (4, "busted --tags=optimiser,benchmark --output=json", "busted"),
    (5, "python3 tests/fixtures/codec/gen.py --check", "gen"),
    (5, "busted --tags=codec --output=json", "busted"),
    (5, "node --test --test-reporter=tap companion/test/codec.test.ts", "tap"),
    (5, "node companion/scripts/codec-cross.ts", "cross"),
    (6, 'node --test --test-reporter=tap "companion/test/*.test.ts"', "tap"),
    (6, "node companion/scripts/live-roundtrip.ts", "live"),
    (6, "node companion/scripts/clipboard-live.ts", "live"),
]

RECONCILE_EXPECTED = 58  # 30 sampled recipes, 3 fixed, 10 wt, 10 classSpells, pinned output, output floor, 3 set checks


def last_json_object(text):
    """The last line of the output that parses as a JSON object, or None."""
    for line in reversed(text.splitlines()):
        line = line.strip()
        if line.startswith("{") and line.endswith("}"):
            try:
                value = json.loads(line)
            except ValueError:
                continue
            if isinstance(value, dict):
                return value
    return None


def count_luacheck(text, code):
    m = re.search(r"Total: (\d+) warnings? / (\d+) errors? in (\d+) files?", text)
    if not m:
        return 0, "no Total line"
    return int(m.group(3)), "%s warnings, %s errors" % (m.group(1), m.group(2))


def count_busted(text, code):
    obj = last_json_object(text)
    if obj is None or "successes" not in obj:
        return 0, "no busted JSON"
    ok, fail, err = (len(obj.get(k) or []) for k in ("successes", "failures", "errors"))
    pend = len(obj.get("pendings") or [])
    note = "%d ok, %d failed, %d errors, %d pending" % (ok, fail, err, pend)
    if fail or err or pend:
        # A pending spec is a check that did not run, so the command does not pass.
        return ok + fail + err, note, False
    return ok + fail + err, note


def count_reconcile(text, code):
    obj = last_json_object(text)
    if obj is None or "checked" not in obj:
        return 0, "no result line"
    note = json.dumps(obj, separators=(",", ":"))
    good = obj.get("failed") == 0 and obj.get("checked") == RECONCILE_EXPECTED
    return int(obj["checked"]), note, good


def count_unittest(text, code):
    m = re.search(r"^Ran (\d+) tests?", text, re.M)
    if not m:
        return 0, "no Ran line"
    ran = int(m.group(1))
    s = re.search(r"skipped=(\d+)", text)
    skipped = int(s.group(1)) if s else 0
    # A skipped test is a check that did not run, so the command does not pass.
    return ran - skipped, "ran %d, skipped %d" % (ran, skipped), skipped == 0


def count_gen(text, code):
    obj = last_json_object(text)
    if obj:
        for key in ("fixtures", "checked", "files"):
            if isinstance(obj.get(key), int):
                return obj[key], json.dumps(obj, separators=(",", ":"))
    m = re.search(r"checked (\d+) files?, (\d+) differ", text)
    if m:
        return int(m.group(1)), m.group(0), m.group(2) == "0"
    return (1 if code == 0 else 0), "no count printed"


def count_tap(text, code):
    def field(name):
        m = re.search(r"^# %s (\d+)" % name, text, re.M)
        return int(m.group(1)) if m else None

    tests = field("tests")
    if tests is None:
        return 0, "no TAP summary"
    skipped, todo, failed = field("skipped") or 0, field("todo") or 0, field("fail") or 0
    note = "%d tests, %d failed, %d skipped, %d todo" % (tests, failed, skipped, todo)
    # Skipped and todo tests did not run, so the command does not pass with any.
    return tests - skipped - todo, note, not (skipped or todo or failed)


def count_cross(text, code):
    obj = last_json_object(text)
    if obj is None or "pairs" not in obj:
        return 0, "no result line"
    return int(obj["pairs"]), json.dumps(obj, separators=(",", ":")), obj.get("failed") == 0


def count_live(text, code):
    return (1 if code == 0 else 0), ("ran" if code == 0 else "exit %d" % code)


COUNTERS = {
    "luacheck": count_luacheck, "busted": count_busted, "reconcile": count_reconcile,
    "unittest": count_unittest, "gen": count_gen, "tap": count_tap, "cross": count_cross,
    "live": count_live,
}


def main(argv):
    only = None
    if len(argv) == 2 and argv[0] == "--only":
        only = int(argv[1])
    elif argv:
        print("usage: scripts/check.sh [--only <check number>]", file=sys.stderr)
        return 2

    os.makedirs(OUT, exist_ok=True)
    env = dict(os.environ)
    env["PATH"] = os.path.expanduser("~/.luarocks/bin") + os.pathsep + env.get("PATH", "")
    env["NO_COLOR"] = "1"

    summary = []
    seen = set()
    for check, command, kind in COMMANDS:
        if only is not None and check != only:
            continue
        log_path = os.path.join(OUT, "%d.log" % check)
        mode = "a" if check in seen else "w"
        seen.add(check)
        proc = subprocess.run(command, shell=True, cwd=ROOT, env=env,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        text = proc.stdout.decode("utf-8", "replace")
        with open(log_path, mode, encoding="utf-8") as log:
            log.write("$ %s\n%s\n[exit %d]\n\n" % (command, text, proc.returncode))

        counted = COUNTERS[kind](text, proc.returncode)
        executed, note = counted[0], counted[1]
        content_ok = counted[2] if len(counted) > 2 else True

        if kind == "live" and proc.returncode == 3:
            status = "NOT RUN"
            said = [l[len("NOT RUN:"):].strip() for l in text.splitlines() if l.startswith("NOT RUN:")]
            note = said[0] if said else "no OpenRouter key found; rerun the command with a key set"
        elif proc.returncode == 0 and executed > 0 and content_ok:
            status = "PASS"
        else:
            status = "FAIL"

        summary.append({"check": check, "command": command, "exit": proc.returncode,
                        "executed": executed, "status": status, "note": note})
        print("%-7s check %d  exit %d  executed %d  %s  (%s)"
              % (status, check, proc.returncode, executed, command, note))

    name = "summary.json" if only is None else "summary-only-%d.json" % only
    with open(os.path.join(OUT, name), "w", encoding="utf-8") as f:
        json.dump(summary, f, indent=2)
        f.write("\n")

    return 1 if any(row["status"] == "FAIL" for row in summary) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
