"""Reads a node --test TAP report and fails unless every test ran and passed.

    python scripts/tap_gate.py REPORT EXIT_CODE [--allow-skip NAME]...

A skipped or todo test did not run, so it fails the gate, except a skip whose test name is given with --allow-skip:
the tests that cannot run on this system by design (POSIX file modes on Windows). An allowed name that is not
skipped fails too, so the list cannot go stale. Prints one summary line.
"""
import argparse
import re
import sys

SKIP = re.compile(r"^\s*ok \d+ - (.*?) # SKIP\b", re.M)
TODO = re.compile(r"^\s*(?:not )?ok \d+ - (.*?) # TODO\b", re.M)


def field(text, name):
    m = re.search(r"^# %s (\d+)" % name, text, re.M)
    return int(m.group(1)) if m else None


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("report")
    ap.add_argument("exit_code", type=int)
    ap.add_argument("--allow-skip", action="append", default=[])
    a = ap.parse_args(argv)
    with open(a.report, encoding="utf-8", errors="replace") as f:
        text = f.read()
    tests, failed = field(text, "tests"), field(text, "fail")
    if tests is None or failed is None:
        print("FAIL no TAP summary in %s (exit %d)" % (a.report, a.exit_code))
        return 1
    skipped = SKIP.findall(text)
    todo = TODO.findall(text)
    allowed = set(a.allow_skip)
    problems = []
    if a.exit_code != 0:
        problems.append("node exited %d" % a.exit_code)
    if failed:
        problems.append("%d failed" % failed)
    if tests == 0:
        problems.append("no tests")
    problems += ["skipped: " + s for s in skipped if s not in allowed]
    problems += ["allowed skip did not skip: " + s for s in sorted(allowed - set(skipped))]
    problems += ["todo: " + t for t in todo]
    ran = tests - len(skipped) - len(todo)
    line = "%d tests, %d ran, %d failed, %d skipped (%d allowed), %d todo" % (
        tests, ran, failed, len(skipped), len(allowed & set(skipped)), len(todo))
    if problems:
        print("FAIL " + line)
        for p in problems:
            print("  " + p)
        return 1
    print("PASS " + line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
