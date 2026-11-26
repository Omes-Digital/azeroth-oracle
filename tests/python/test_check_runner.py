"""The acceptance runner (scripts/check.py) must not call a command PASS when
some of its tests were skipped, marked todo or failed."""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "scripts"))

import check  # noqa: E402


def tap(tests, failed=0, skipped=0, todo=0):
    return "# tests %d\n# pass %d\n# fail %d\n# skipped %d\n# todo %d\n" % (
        tests, tests - failed - skipped - todo, failed, skipped, todo)


class CountTap(unittest.TestCase):
    def test_all_run_is_ok(self):
        self.assertEqual(check.count_tap(tap(10), 0), (10, "10 tests, 0 failed, 0 skipped, 0 todo", True))

    def test_a_skipped_test_is_not_ok(self):
        executed, _, ok = check.count_tap(tap(10, skipped=1), 0)
        self.assertEqual((executed, ok), (9, False))

    def test_a_todo_test_is_not_ok(self):
        executed, _, ok = check.count_tap(tap(10, todo=1), 0)
        self.assertEqual((executed, ok), (9, False))

    def test_a_failed_test_is_not_ok(self):
        self.assertFalse(check.count_tap(tap(10, failed=1), 1)[2])

    def test_no_summary_counts_nothing(self):
        self.assertEqual(check.count_tap("garbage", 0)[0], 0)


class CountUnittest(unittest.TestCase):
    def test_all_run_is_ok(self):
        self.assertEqual(check.count_unittest("Ran 5 tests in 0.1s\n\nOK\n", 0), (5, "ran 5, skipped 0", True))

    def test_a_skipped_test_is_not_ok(self):
        self.assertEqual(check.count_unittest("Ran 5 tests in 0.1s\n\nOK (skipped=2)\n", 0),
                         (3, "ran 5, skipped 2", False))


class CountBusted(unittest.TestCase):
    def test_a_pending_spec_is_not_ok(self):
        text = '{"successes":[{}],"failures":[],"errors":[],"pendings":[{}]}'
        self.assertFalse(check.count_busted(text, 0)[2])


if __name__ == "__main__":
    unittest.main()
