import json
import os
import re
import shutil
import tempfile
import unittest

import helpers
from tools.bake import bake, luaout
from tools.bake.luatable import LuaTable, parse_value


class LuaWriter(unittest.TestCase):
    def test_strings_are_escaped(self):
        self.assertEqual(luaout.lua_string('a"b\\c\nd\x01'), '"a\\"b\\\\c\\nd\\001"')
        self.assertEqual(luaout.lua_string("Kil'hala é"), "\"Kil'hala é\"")

    def test_numbers(self):
        self.assertEqual(luaout.lua_number(5), "5")
        self.assertEqual(luaout.lua_number(5.0), "5")
        self.assertEqual(luaout.lua_number(0.5), "0.5")
        self.assertEqual(luaout.lua_number(1 / 3), "0.3333")  # at most 4 decimals
        self.assertEqual(luaout.lua_number(-2.00004), "-2")
        self.assertEqual(luaout.lua_number(1e-7), "0")

    def test_keys(self):
        self.assertEqual(luaout.lua_value({"a": 1, 5: 2, "end": 3, "has space": 4}),
                         '{a=1,[5]=2,["end"]=3,["has space"]=4}')

    def test_values_round_trip_through_the_parser(self):
        v = {"n": "x\"y", "r": [[1, 2], [3, 4]], "f": 0.25, "t": True, "neg": -7}
        t = parse_value(luaout.lua_value(v))
        self.assertEqual(t.hash["n"], 'x"y')
        self.assertEqual(t.hash["r"].array[1].array, [3, 4])
        self.assertEqual((t.hash["f"], t.hash["t"], t.hash["neg"]), (0.25, True, -7))

    def test_chunk_record_limit(self):
        lines = luaout.chunked("D.x", [(i, {"a": 1}) for i in range(1, 2502)])
        self.assertEqual(lines.count(";(function(t)"), 3)
        self.assertEqual(lines.count("end)(D.x)"), 3)
        self.assertEqual(len([ln for ln in lines if ln.startswith("t[")]), 2501)

    def test_chunk_constant_limit(self):
        # each record brings 160 new distinct strings: 16000 / 160 = 100 records per chunk
        recs = [(i, ["s%d_%d" % (i, j) for j in range(160)]) for i in range(1, 251)]
        lines = luaout.chunked("D.y", recs)
        self.assertEqual(lines.count(";(function(t)"), 3)
        # keys count as constants too, and shared constants are counted once
        shared = [(i, ["same"]) for i in range(1, 900)]
        self.assertEqual(luaout.chunked("D.z", shared).count(";(function(t)"), 1)

    def test_empty_table_has_no_chunk(self):
        self.assertEqual(luaout.chunked("D.x", []), [])


@unittest.skipUnless(helpers.have_cache(), "input caches missing")
class FullBake(unittest.TestCase):
    """Runs the real bake twice into scratch folders (about 15 s each)."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp()
        cls.a = os.path.join(cls.tmp, "a")
        cls.b = os.path.join(cls.tmp, "b")
        base = ["--version", helpers.VERSION, "--foreverdb", helpers.FDB_CACHE, "--whatstraining", helpers.WT_CACHE,
                "--cache", helpers.CACHE]
        with helpers.quiet():
            cls.rc_a = bake.main(base + ["--out", cls.a, "--baked-at", "1700000000"])
            cls.rc_b = bake.main(base + ["--out", cls.b, "--baked-at", "1700000000"])
            # a rerun with the same inputs and no --baked-at keeps the previous bakedAt
            cls.rc_c = bake.main(base + ["--out", cls.a])

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, True)

    def test_runs_succeed(self):
        self.assertEqual((self.rc_a, self.rc_b, self.rc_c), (0, 0, 0))

    def test_two_runs_are_byte_identical(self):
        names = sorted(os.listdir(self.a))
        self.assertEqual(names, sorted(os.listdir(self.b)))
        for n in names:
            with open(os.path.join(self.a, n), "rb") as fa, open(os.path.join(self.b, n), "rb") as fb:
                self.assertEqual(fa.read(), fb.read(), n)

    def test_rerun_without_baked_at_changes_nothing(self):
        self.assertEqual(json.loads(helpers.read_text(os.path.join(self.a, "manifest.json")))["bakedAt"], 1700000000)
        self.assertEqual(helpers.read_text(os.path.join(self.a, "Meta.lua")),
                         helpers.read_text(os.path.join(self.b, "Meta.lua")))

    def test_matches_the_committed_data_apart_from_baked_at(self):
        if not os.path.isdir(helpers.DATA):
            self.skipTest("no committed data")
        for n in sorted(os.listdir(self.a)):
            if n in ("Meta.lua", "manifest.json", "NOTICE.txt"):
                continue
            self.assertEqual(helpers.read_text(os.path.join(self.a, n)),
                             helpers.read_text(os.path.join(helpers.DATA, n)), n)

    def test_fresh_bake_clamps_outputs_and_ships_the_drop_tables_licence(self):
        text = helpers.read_text(os.path.join(self.a, "Professions.lua"))
        self.assertEqual(re.findall(r"o=\{\d+,(?:0|-\d+)\}", text), [])
        self.assertIn("Copyright (c) 2026 Blackthornes", helpers.read_text(os.path.join(self.a, "NOTICE.txt")))
        self.assertIn("Copyright (c) 2026 Blackthornes", helpers.read_text(os.path.join(self.a, "LICENSE-DropTables.txt")))

    def test_no_questie_flag_is_recorded(self):
        out = os.path.join(self.tmp, "c")
        with helpers.quiet():
            rc = bake.main(["--version", helpers.VERSION, "--foreverdb", helpers.FDB_CACHE, "--whatstraining",
                            helpers.WT_CACHE, "--cache", helpers.CACHE, "--out", out, "--baked-at", "1",
                            "--no-questie-generated"])
        self.assertEqual(rc, 0)
        self.assertIn("questieGenerated=false", helpers.read_text(os.path.join(out, "Meta.lua")))


@unittest.skipUnless(os.path.isdir(helpers.DATA), "baked data missing")
class CommittedData(unittest.TestCase):
    FILES = ("Meta", "Professions", "Items", "Gear", "Sources", "Quests", "Zones", "Training")

    def text(self, name):
        return helpers.read_text(os.path.join(helpers.DATA, name))

    def manifest(self):
        return json.loads(self.text("manifest.json"))

    def test_toc_lists_the_files_in_order(self):
        lines = self.text("AzerothOracle_Data.toc").splitlines()
        self.assertEqual(lines[:3], ["## Interface: 16001", "## Title: Azeroth Oracle Data", "## LoadOnDemand: 1"])
        self.assertEqual(lines[3], "## Notes: Baked game data, build " + helpers.VERSION)
        self.assertEqual(lines[4:], [f + ".lua" for f in self.FILES])

    def test_every_file_stamps_its_build(self):
        for f in self.FILES:
            self.assertIn('D.fileBuild["%s"] = %d' % (f, helpers.BUILD_NUMBER), self.text(f + ".lua"))
            self.assertIn("local D = AzerothOracleData", self.text(f + ".lua"))

    def test_chunk_limits_hold_in_every_file(self):
        tok = re.compile(r'"(?:[^"\\]|\\.)*"|(?<![\w.])-?\d+(?:\.\d+)?|\b[A-Za-z_]\w*(?==)')
        for f in self.FILES:
            chunk = None
            for line in self.text(f + ".lua").splitlines():
                if line == ";(function(t)":
                    chunk = {"n": 0, "c": set()}
                elif line.startswith("end)("):
                    self.assertLessEqual(chunk["n"], 1000, f)
                    self.assertLessEqual(len(chunk["c"]), 16000, f)
                    chunk = None
                elif chunk is not None:
                    chunk["n"] += 1
                    chunk["c"].update(tok.findall(line))
            self.assertIsNone(chunk, f)

    def test_floats_have_at_most_four_decimals(self):
        for f in self.FILES:
            for m in re.finditer(r"(?<![\w\"])-?\d+\.(\d+)", re.sub(r'"(?:[^"\\]|\\.)*"', '""', self.text(f + ".lua"))):
                self.assertLessEqual(len(m.group(1)), 4, f)

    def test_keys_ascending_within_each_chunk(self):
        for f in self.FILES:
            last = None
            for line in self.text(f + ".lua").splitlines():
                if line == ";(function(t)":
                    last = None
                m = re.match(r"t\[(-?\d+)\]=", line)
                if m:
                    k = int(m.group(1))
                    if last is not None:
                        self.assertGreater(k, last, f)
                    last = k

    def test_client_values_of_the_three_fixtures(self):
        prof = self.text("Professions.lua")
        lines = {int(m.group(1)): m.group(2) for m in re.finditer(r"(?m)^t\[(\d+)\]=(.*)$", prof)}
        self.assertTrue(lines[3326].startswith('{n="Coarse Grinding Stone",y=50,g=90,'))
        self.assertTrue(lines[2668].startswith('{n="Rough Bronze Leggings",y=120,g=150,k=1,sla=1639,cat=2467,r={{2841,6}},o={2865,1}'))
        self.assertTrue(lines[19666].startswith('{n="Silver Skeleton Key",y=75,g=95,'))

    def test_every_profession_is_baked(self):
        prof = self.text("Professions.lua")
        lines = re.findall(r"(?m)^D\.professions\[(\d+)\]=\{name=\"([^\"]+)\"", prof)
        self.assertEqual({int(i) for i, _ in lines}, {40, 129, 164, 165, 171, 182, 185, 186, 197, 202, 333, 356, 393})
        self.assertNotIn("DNT", prof)

    def test_gear_derivation_matches_preflight_examples(self):
        gear = self.text("Gear.lua")
        self.assertIn('t[3484]={n="Green Iron Boots",slot=8,lvl=24,ilvl=29,q=2,cls=4,sub=3,stats={{7,7},{4,3}},armor=134}', gear)
        self.assertIn('t[3835]={n="Green Iron Bracers",slot=9,lvl=28,ilvl=33,q=2,cls=4,sub=3,stats={{7,5},{4,4}},armor=91}', gear)
        self.assertIn('stats={{7,5},{4,6}},armor=96}', gear)

    def test_quest_two_is_horde_and_start_item_quest(self):
        self.assertIn('t[2]={n="Sharptalon\'s Claw",lvl=30,min=20,side=2,zone=331,start=16305,pre=6383,xp=2500}', self.text("Quests.lua"))

    def test_benchmark_equals_the_fixture(self):
        with open(os.path.join(helpers.ROOT, "tests", "fixtures", "benchmark-route.json"), encoding="utf-8") as f:
            fx = json.load(f)
        line = [ln for ln in self.text("Meta.lua").splitlines() if ln.startswith("D.benchmark = ")][0]
        t = parse_value(line[len("D.benchmark = "):])
        b = t.hash[164]
        self.assertEqual((b.hash["profession"], b.hash["from"], b.hash["to"], b.hash["sourceDate"]),
                         (fx["profession"], fx["from"], fx["to"], fx["sourceDate"]))
        self.assertEqual(len(b.hash["bands"].array), len(fx["bands"]), 17)
        for got, want in zip(b.hash["bands"].array, fx["bands"]):
            self.assertEqual(got.hash, {k: want[k] for k in ("from", "to", "spell", "name", "statedCrafts")})
        self.assertNotIn("learnSkillSource", self.text("Meta.lua"))
        self.assertIn("Benchmark route (Wowhead guide, hand transcription)", self.text("Meta.lua"))

    def test_no_recipe_bakes_an_output_quantity_below_one(self):
        text = self.text("Professions.lua")
        self.assertEqual(re.findall(r"o=\{\d+,(?:0|-\d+)\}", text), [])
        self.assertIn("o={260784,1}", text)  # SAF-T Tabs: client EffectBasePointsF is 0, the game creates one

    def test_manifest_matches_the_files(self):
        m = self.manifest()
        import hashlib
        for name, sha in m["outputs"].items():
            with open(os.path.join(helpers.DATA, name), "rb") as f:
                self.assertEqual(hashlib.sha256(f.read()).hexdigest(), sha, name)
        for key in ("wtRecipes", "wtUnmatched", "classSpells"):
            self.assertIn(key, m["counts"])
        # the manifest, the meta record and every file stamp name one build
        self.assertRegex(m["build"], r"^\d+\.\d+\.\d+\.\d{5,6}$")
        self.assertIn('build="%s",buildNumber=%d,' % (m["build"], helpers.BUILD_NUMBER), self.text("Meta.lua"))
        self.assertEqual(m["foreverdb"]["commit"], "ebc70c0b59c659ca89e779b3505080dd1d49bd40")
        self.assertEqual(m["whatstraining"]["commit"], "0de3283e92421a1339c1e890f4369a1b21a00a78")
        self.assertTrue(all(len(v["sha256"]) == 64 for v in m["tables"].values()))

    def test_notices(self):
        n = self.text("NOTICE.txt")
        for needle in ("GNU General Public License, version 3", "modified work", "ebc70c0b59c659ca89e779b3505080dd1d49bd40",
                       "Drop Tables contributors, https://github.com/valcheffnet/DropTables",
                       "Permission is hereby granted, free of charge", "0de3283e92421a1339c1e890f4369a1b21a00a78",
                       "Recipe learn skills and costs and class trainer spells derived from What's Training data files",
                       "Eric Mauser", "AllTheThings WoW Addon"):
            self.assertIn(needle, n)
        self.assertIn("GNU GENERAL PUBLIC LICENSE", self.text("LICENSE-GPL.txt"))
        # the Blackthornes Farmer MIT notice travels with the drop counts, and the file NOTICE points at is shipped
        self.assertIn("Copyright (c) 2026 Blackthornes", n)
        self.assertIn("Copyright (c) 2026 Blackthornes", self.text("LICENSE-DropTables.txt"))
        self.assertIn("CC BY-SA 4.0", self.text("LICENSE-DropTables.txt"))
        for name in set(re.findall(r"see (LICENSE-[A-Za-z]+\.txt)", n)):  # "of ForeverDB, verbatim" headings are quoted inline
            self.assertTrue(os.path.exists(os.path.join(helpers.DATA, name)), "NOTICE.txt names %s, which is not shipped" % name)
        self.assertIn("LICENSE-DropTables.txt", self.manifest()["outputs"])
        # our own wording never brands the data with the Questie name or logo
        own = n.split("ForeverDB data sources")[0]
        self.assertNotIn("Questie", own)


@unittest.skipUnless(helpers.LUAJIT and os.path.isdir(helpers.DATA), "luajit or baked data missing")
class LuaLoads(unittest.TestCase):
    def test_every_file_loads_in_a_sandbox(self):
        r = helpers.luajit_run(helpers.DATA)
        self.assertEqual(r.returncode, 0, r.stderr)
        counts = dict(line.split("\t") for line in r.stdout.splitlines())
        m = json.loads(helpers.read_text(os.path.join(helpers.DATA, "manifest.json")))["counts"]
        self.assertEqual(int(counts["recipes"]), m["recipes"])
        self.assertEqual(int(counts["items"]), m["items"])
        self.assertEqual(int(counts["gear"]), m["gear"])
        self.assertEqual(int(counts["npcs"]), m["npcs"])
        self.assertEqual(int(counts["quests"]), m["quests"])
        self.assertEqual(int(counts["sources"]), m["sources"])
        self.assertEqual(int(counts["professions"]), m["professions"])

    def test_a_global_write_is_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            helpers.write_text(os.path.join(d, "Bad.lua"), "evil = 1\n")
            r = helpers.luajit_run(d, "Bad.lua")
            self.assertNotEqual(r.returncode, 0)


if __name__ == "__main__":
    unittest.main()
