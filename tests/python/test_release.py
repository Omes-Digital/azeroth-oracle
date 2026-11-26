"""The numbers a release carries in more than one file: the addon version, and the client build the
data was baked from. A game patch or a release changes them; these tests name the file left behind."""
import contextlib
import io
import json
import os
import re
import tempfile
import shutil
import unittest

import helpers
from tools.bake import bake, reconcile


def read(*parts):
    with open(os.path.join(helpers.ROOT, *parts), "r", encoding="utf-8") as f:
        return f.read()


class ReleaseNumbersAgree(unittest.TestCase):
    def test_the_addon_the_helper_and_the_contract_carry_one_version(self):
        toc = re.search(r"^## Version: (\S+)$", read("AzerothOracle", "AzerothOracle.toc"), re.M).group(1)
        helper = json.loads(read("companion", "package.json"))["version"]
        contract = re.search(r"^## Version: (\S+)$", read("docs", "contracts.md"), re.M).group(1)
        self.assertEqual((toc, helper, contract), (helper, helper, helper))

    def test_the_readme_names_the_build_the_data_was_baked_from(self):
        builds = re.findall(r"\b\d+\.\d+\.\d+\.\d{5,6}\b", read("README.md"))
        self.assertGreaterEqual(len(builds), 2)
        self.assertEqual(set(builds), {helpers.VERSION})


    def test_the_function_list_was_generated_from_the_data_build(self):
        head = read("tools", "luacheck", "forever_globals.lua")[:2000]
        self.assertEqual(re.search(r"^-- Build\s*:\s*(\S+)$", head, re.M).group(1), helpers.VERSION)

    def test_the_interface_number_follows_the_build(self):
        major, minor, patch = (int(n) for n in helpers.VERSION.split(".")[:3])
        want = "## Interface: %d" % (major * 10000 + minor * 100 + patch)
        self.assertEqual(want, "## Interface: %d" % bake.interface_number(helpers.VERSION))
        self.assertEqual(read("AzerothOracle", "AzerothOracle.toc").splitlines()[0], want)
        self.assertEqual(read("AzerothOracle_Data", "AzerothOracle_Data.toc").splitlines()[0], want)
        self.assertEqual(bake.interface_number("1.61.0.72000"), 16100)
        self.assertEqual(bake.interface_number("2.5.12.80000"), 20512)

    def test_a_release_tag_must_match_the_version_in_the_files(self):
        import importlib.util
        spec = importlib.util.spec_from_file_location("package", os.path.join(helpers.ROOT, "scripts", "package.py"))
        package = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(package)
        files = json.loads(read("companion", "package.json"))["version"]
        self.assertEqual(package.release_version(None), files)
        self.assertEqual(package.release_version(files), files)
        with self.assertRaises(package.PackageError) as stop:
            package.release_version("9.9.9")
        self.assertIn("9.9.9", str(stop.exception))
        self.assertIn(files, str(stop.exception))


class BuildComesFromTheManifest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def manifest(self, text):
        with open(os.path.join(self.tmp, "manifest.json"), "w", encoding="utf-8") as f:
            f.write(text)

    def refused(self, call):
        err = io.StringIO()
        with contextlib.redirect_stderr(err), self.assertRaises(SystemExit) as stop:
            call()
        self.assertEqual(stop.exception.code, 2)
        return err.getvalue()

    def test_bake_takes_the_build_of_the_manifest_in_out(self):
        self.manifest('{"build": "1.60.1.71050"}')
        self.assertEqual(bake.parse_args(["--out", self.tmp]).version, "1.60.1.71050")
        self.assertEqual(bake.parse_args(["--out", self.tmp, "--version", "1.60.1.71099"]).version, "1.60.1.71099")

    def test_bake_says_what_is_wrong_with_the_manifest(self):
        self.assertIn("there is no manifest", self.refused(lambda: bake.parse_args(["--out", self.tmp])))
        for text in ('{"build": ', "[1, 2]", '{"schema": 1}', '{"build": 71037}'):
            self.manifest(text)
            msg = self.refused(lambda: bake.parse_args(["--out", self.tmp]))
            self.assertIn("manifest.json", msg, text)
            self.assertNotIn("there is no manifest", msg, text)

    def test_bake_refuses_a_build_that_is_not_a_full_version(self):
        for build in ("71037", "\uff11.60.1.71037", "1.60.1.71037\n"):  # short, a fullwidth digit, a line end
            self.assertIn("must look like", self.refused(lambda: bake.parse_args(["--out", self.tmp, "--version", build])))
            self.assertIn("must look like", self.refused(lambda: reconcile.main(["--data", self.tmp, "--version", build])))

    def test_reconcile_refuses_a_data_folder_without_a_usable_manifest(self):
        self.assertIn("manifest.json", self.refused(lambda: reconcile.main(["--data", self.tmp])))
        for text in ('{"build": ', '{"schema": 1}', "[1]", '{"build": null}', '{"build": 71037}'):
            self.manifest(text)
            self.assertIn("manifest.json", self.refused(lambda: reconcile.main(["--data", self.tmp])), text)
        for text in ('{"build": ""}', '{"build": "71037"}'):
            self.manifest(text)
            self.assertIn("must look like", self.refused(lambda: reconcile.main(["--data", self.tmp])), text)
        self.assertIn("must look like", self.refused(lambda: reconcile.main(["--data", self.tmp, "--version", "x"])))


if __name__ == "__main__":
    unittest.main()
