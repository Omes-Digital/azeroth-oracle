import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

import helpers
from tools.bake import reconcile

NEEDS = unittest.skipUnless(os.path.isdir(helpers.DATA) and helpers.have_cache(),
                            "baked data or input caches missing")


@NEEDS
class ReconcileBites(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.data = helpers.copy_data(os.path.join(self.tmp, "data"))

    def run_reconcile(self, sample=0, wt_sample=0, class_sample=0, seed=20261123):
        buf = io.StringIO()
        result = reconcile.run(self.data, helpers.CACHE, helpers.VERSION, helpers.WT_CACHE,
                               sample, seed, wt_sample, class_sample, out=buf)
        return result, buf.getvalue()

    def corrupt(self, name, old, new):
        path = os.path.join(self.data, name)
        text = helpers.read_text(path)
        self.assertIn(old, text)
        helpers.write_text(path, text.replace(old, new, 1))

    def test_clean_data_passes_with_the_contract_counts(self):
        self.assertEqual(self.run_reconcile(30, 10, 10)[0], (58, 0))

    def test_fixed_fixtures_and_the_set_checks_alone_pass(self):
        # 3 fixed recipes, the pinned output, the output quantity floor, the recipe set, wt coverage, class rows
        self.assertEqual(self.run_reconcile()[0], (8, 0))

    def test_one_corrupted_yellow_fails_exactly_one_check(self):
        self.corrupt("Professions.lua", 't[3326]={n="Coarse Grinding Stone",y=50,', 't[3326]={n="Coarse Grinding Stone",y=51,')
        (checked, failed), log = self.run_reconcile()
        self.assertEqual((checked, failed), (8, 1))
        self.assertIn("3326", log)

    def test_one_corrupted_grey_fails_exactly_one_check(self):
        self.corrupt("Professions.lua", 'Silver Skeleton Key",y=75,g=95,', 'Silver Skeleton Key",y=75,g=96,')
        self.assertEqual(self.run_reconcile()[0][1], 1)

    def assert_one_failure_naming(self, recipe, *wrong):
        (checked, failed), log = self.run_reconcile()
        self.assertEqual(failed, 1, log)
        self.assertIn(recipe, log)
        for w in wrong:
            self.assertIn(w, log)

    def test_corrupted_name_is_caught(self):
        self.corrupt("Professions.lua", 'n="Rough Bronze Leggings"', 'n="Rough Bronze Legging"')
        self.assert_one_failure_naming("2668", '"n": "Rough Bronze Legging"')

    def test_corrupted_reagent_quantity_is_caught(self):
        self.corrupt("Professions.lua", "r={{2841,6}},o={2865,1}", "r={{2841,7}},o={2865,1}")
        self.assert_one_failure_naming("2668", '"r": [[2841, 7]]')

    def test_corrupted_output_quantity_is_caught(self):
        self.corrupt("Professions.lua", "r={{2841,6}},o={2865,1}", "r={{2841,6}},o={2865,2}")
        self.assert_one_failure_naming("2668", '"o": [2865, 2]')

    def test_a_baked_output_quantity_of_zero_is_caught(self):
        self.corrupt("Professions.lua", "o={260784,1}", "o={260784,0}")
        (checked, failed), log = self.run_reconcile()
        self.assertEqual(failed, 2, log)  # the pinned SAF-T Tabs output and the floor
        self.assertIn("1266893", log)
        self.assertIn("output quantity below 1", log)

    def test_a_whole_dropped_profession_line_is_caught(self):
        path = os.path.join(self.data, "Professions.lua")
        lines = helpers.read_text(path).split("\n")
        start = lines.index('D.professions[129]={name="First Aid",recipes={}}')
        end = lines.index("end)(D.professions[129].recipes)")
        del lines[start:end + 1]  # the sampled recipes would still all match; only the set check can notice
        helpers.write_text(path, "\n".join(lines))
        (checked, failed), log = self.run_reconcile()
        self.assertEqual(failed, 1, log)
        self.assertIn("client recipes are not baked", log)
        self.assertIn("129", log)

    def test_one_dropped_recipe_is_caught(self):
        path = os.path.join(self.data, "Professions.lua")
        lines = helpers.read_text(path).split("\n")
        i = next(n for n, l in enumerate(lines) if l.startswith("t[3326]={"))
        del lines[i]
        helpers.write_text(path, "\n".join(lines))
        (checked, failed), log = self.run_reconcile()
        self.assertEqual(failed, 2, log)  # the pinned fixed recipe and the recipe set
        self.assertIn("client recipes are not baked", log)

    def test_wt_stripped_from_a_baked_recipe_is_caught(self):
        self.corrupt("Professions.lua", ',wt={skill=15,cost=50,src={"trainer"}}', "")
        (checked, failed), log = self.run_reconcile()
        self.assertEqual(failed, 1, log)
        self.assertIn("has a What's Training row but no baked wt", log)

    def test_a_dropped_class_row_is_caught(self):
        path = os.path.join(self.data, "Training.lua")
        lines = helpers.read_text(path).split("\n")
        i = next(n for n, l in enumerate(lines) if l.startswith("t[1]={1,6673,10,"))
        del lines[i]
        helpers.write_text(path, "\n".join(lines))
        (checked, failed), log = self.run_reconcile()
        self.assertEqual(failed, 1, log)
        self.assertIn("WARRIOR", log)
        self.assertIn("baked class rows", log)

    def test_corruption_anywhere_is_caught_when_the_sample_covers_everything(self):
        self.corrupt("Professions.lua", "t[2835]={n=\"Deadly Poison\",y=175,", "t[2835]={n=\"Deadly Poison\",y=176,")
        self.assertEqual(self.run_reconcile(sample=100000)[0][1], 1)

    def test_corrupted_plan_item_is_caught(self):
        text = helpers.read_text(os.path.join(self.data, "Professions.lua"))
        marker = "plan={item="
        self.assertIn(marker, text)
        i = text.index(marker) + len(marker)
        j = i
        while text[j].isdigit():
            j += 1
        bad = text[:i] + str(int(text[i:j]) + 1) + text[j:]
        helpers.write_text(os.path.join(self.data, "Professions.lua"), bad)
        self.assertEqual(self.run_reconcile(sample=100000)[0][1], 1)

    def test_manifest_hash_mismatch_is_reported(self):
        path = os.path.join(self.data, "manifest.json")
        m = json.loads(helpers.read_text(path))
        m["tables"]["SpellName"]["sha256"] = "0" * 64
        helpers.write_text(path, json.dumps(m))
        self.assertEqual(self.run_reconcile()[0][1], 1)

    def test_command_line_prints_the_counts_last(self):
        r = subprocess.run([sys.executable, "-m", "tools.bake.reconcile", "--version", helpers.VERSION,
                            "--sample", "30", "--seed", "20261123", "--data", self.data],
                           capture_output=True, text=True, cwd=helpers.ROOT)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(r.stdout.strip().splitlines()[-1], '{"checked":58,"failed":0}')

    def test_command_line_exits_1_on_corruption(self):
        self.corrupt("Professions.lua", 'Silver Skeleton Key",y=75,g=95,', 'Silver Skeleton Key",y=75,g=94,')
        r = subprocess.run([sys.executable, "-m", "tools.bake.reconcile", "--version", helpers.VERSION,
                            "--sample", "30", "--seed", "20261123", "--data", self.data],
                           capture_output=True, text=True, cwd=helpers.ROOT)
        self.assertEqual(r.returncode, 1)
        self.assertRegex(r.stdout.strip().splitlines()[-1], r'^\{"checked":58,"failed":[1-9]\d*\}$')


@unittest.skipUnless(os.path.isdir(helpers.CACHE), "client table cache missing")
class ReconcileIsIndependent(unittest.TestCase):
    def test_imports_nothing_from_the_bake(self):
        import ast
        tree = ast.parse(helpers.read_text(os.path.join(helpers.ROOT, "tools", "bake", "reconcile.py")))
        for node in ast.walk(tree):
            if isinstance(node, ast.ImportFrom):
                self.assertEqual(node.level, 0, "relative import")
                self.assertFalse((node.module or "").startswith("tools"), node.module)
            elif isinstance(node, ast.Import):
                for alias in node.names:
                    self.assertFalse(alias.name.startswith("tools"), alias.name)


if __name__ == "__main__":
    unittest.main()
