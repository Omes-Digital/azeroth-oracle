import os
import shutil
import tempfile
import unittest

import helpers
from tools.bake import bake, luaout, reconcile, wt
from tools.bake.errors import BakeError

FIX = helpers.WT_FIXTURE
RECIPES = os.path.join(FIX, "Crafting", "Recipes", "Camelot")
CLASSES = os.path.join(FIX, "Classes", "Camelot")


class FixtureExtraction(unittest.TestCase):
    def test_recipe_rows(self):
        line, rows = wt.recipe_rows(os.path.join(RECIPES, "Blacksmithing.lua"))
        self.assertEqual(line, 164)
        by = {r["spell"]: r for r in rows}
        self.assertEqual(sorted(by), [2660, 2662, 3321, 999999, 1301422])
        self.assertEqual(by[2660], {"spell": 2660, "skill": 1, "source": []})
        self.assertEqual(by[2662], {"spell": 2662, "skill": 15, "cost": 50, "source": ["trainer"]})
        self.assertEqual(by[3321]["source"], ["drop", "quest"])  # nested quests table ignored
        # the row with `reputation = { 2758, 5, ns.L.FACTION_2758 }` is read, the opaque token never evaluated
        self.assertEqual(by[1301422], {"spell": 1301422, "skill": 50, "source": ["vendor"]})

    def test_class_spells_sorted_with_requirements(self):
        token, rows = wt.class_spells(os.path.join(CLASSES, "Warrior.lua"))
        self.assertEqual(token, "WARRIOR")
        self.assertEqual(rows[0], (1, 6673, 10, None, None, None))
        self.assertEqual(rows, sorted(rows, key=lambda r: (r[0], r[1])))
        self.assertIn((8, 284, 200, [78], None, None), rows)
        token, rows = wt.class_spells(os.path.join(CLASSES, "Mage.lua"))
        self.assertEqual(token, "MAGE")
        self.assertIn((6, 143, 100, [133], None, None), rows)
        # the local helper tables before spellsByLevel are not mistaken for spells
        self.assertNotIn(6672, [r[1] for r in rows])

    def test_attach_wt_and_count_unmatched(self):
        data = wt.load(FIX, class_names=("Warrior", "Mage"))
        professions = {164: {"name": "Blacksmithing", "recipes": {s: {"n": "x"} for s in (2660, 2662, 3321, 1301422)}}}
        matched, unmatched = wt.attach(professions, data["recipes"])
        self.assertEqual((matched, unmatched), (4, 1 + 3))  # 999999 plus the three Cooking rows (no profession 185)
        r = professions[164]["recipes"]
        self.assertEqual(r[2660]["wt"], {"skill": 1, "src": []})
        self.assertEqual(r[2662]["wt"], {"skill": 15, "cost": 50, "src": ["trainer"]})
        self.assertEqual(r[3321]["wt"]["src"], ["drop", "quest"])
        self.assertNotIn(999999, r)
        self.assertEqual(sorted(data["classes"]), ["MAGE", "WARRIOR"])
        self.assertEqual(len(data["hashes"]), 4)

    def test_faction_and_race_are_read(self):
        tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, tmp, True)
        path = os.path.join(tmp, "Mage.lua")
        text = helpers.read_text(os.path.join(CLASSES, "Mage.lua"))
        text = text.replace("{id = 122, cost = 300}", '{id = 122, cost = 300, faction = "Horde"}')
        text = text.replace("{id = 5143, cost = 200}", "{id = 5143, cost = 200, race = 7}")
        text = text.replace("{id = 118, cost = 200}", '{id = 118, cost = 200, requiredIds = {5143}, faction = "Alliance", race = 1}')
        helpers.write_text(path, text)
        _, rows = wt.class_spells(path)
        self.assertIn((10, 122, 300, None, "Horde", None), rows)
        self.assertIn((8, 5143, 200, None, None, 7), rows)
        self.assertIn((8, 118, 200, [5143], "Alliance", 1), rows)
        self.assertIn((8, 205, 200, [116], None, None), rows)


class ClassRowsInTheBake(unittest.TestCase):
    """The rows the bake writes: {level, id, cost, name, req?, fac=?, race=?} (contract 7.1)."""

    def emit(self, classes):
        names = {6673: "Battle Shout", 284: "Heroic Strike R2", 3561: "Teleport: Stormwind", 1277371: "Racial"}
        rows = bake.training_rows(classes, lambda sid: names[sid])
        return {t: [luaout.lua_value(r) for r in rs] for t, rs in rows.items()}

    def test_shape_with_name_req_and_restrictions(self):
        out = self.emit({"WARRIOR": [(1, 6673, 10, None, None, None), (8, 284, 200, [78], None, None)],
                         "MAGE": [(20, 3561, 2000, None, "Alliance", None), (20, 1277371, 1500, [1277370], None, 1),
                                  (30, 6673, 5, None, "Horde", 4)]})
        self.assertEqual(out["WARRIOR"], ['{1,6673,10,"Battle Shout"}', '{8,284,200,"Heroic Strike R2",{78}}'])
        self.assertEqual(out["MAGE"], ['{20,3561,2000,"Teleport: Stormwind",fac="Alliance"}',
                                       '{20,1277371,1500,"Racial",{1277370},race=1}',
                                       '{30,6673,5,"Battle Shout",fac="Horde",race=4}'])

    def test_the_committed_training_file_has_the_same_shape(self):
        if not os.path.isdir(helpers.DATA):
            self.skipTest("baked data missing")
        text = helpers.read_text(os.path.join(helpers.DATA, "Training.lua"))
        warrior = text[text.index("D.classSpells.WARRIOR = {}"):]
        first = warrior[warrior.index("t[1]="):].splitlines()[0]
        self.assertRegex(first, r'^t\[1\]=\{1,6673,10,"[^"]+"\}$')
        self.assertRegex(text, r't\[\d+\]=\{\d+,\d+,\d+,"[^"]+",\{\d+(,\d+)*\}\}')
        self.assertIn('{20,3561,2000,"Teleport: Stormwind",fac="Alliance"}', text)
        self.assertRegex(text, r'\{60,1277640,60000,"Contingency Plan",\{1277639\},race=7\}')


class MalformedInputsFailTheBake(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.root = os.path.join(self.tmp, "wt")
        shutil.copytree(FIX, self.root)
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def edit(self, rel, old, new):
        path = os.path.join(self.root, rel)
        text = helpers.read_text(path)
        self.assertIn(old, text)
        helpers.write_text(path, text.replace(old, new, 1))

    def load(self):
        return wt.load(self.root, class_names=("Warrior", "Mage"))

    def test_untouched_copy_loads(self):
        self.load()

    def test_non_integer_spell(self):
        self.edit("Crafting/Recipes/Camelot/Blacksmithing.lua", "spell = 2662,", 'spell = "2662",')
        with self.assertRaises(BakeError):
            self.load()

    def test_non_integer_skill(self):
        self.edit("Crafting/Recipes/Camelot/Blacksmithing.lua", "skill = 15,", "skill = ns.L.X,")
        with self.assertRaises(BakeError):
            self.load()

    def test_non_integer_cost(self):
        self.edit("Crafting/Recipes/Camelot/Blacksmithing.lua", "cost = 50", 'cost = "50"')
        with self.assertRaises(BakeError):
            self.load()

    def test_missing_recipe_assignment(self):
        self.edit("Crafting/Recipes/Camelot/Cooking.lua", "ns.Recipes[185] = {", "ns.Recipes_[185] = {")
        with self.assertRaises(BakeError):
            self.load()

    def test_class_row_without_integer_id(self):
        self.edit("Classes/Camelot/Warrior.lua", "{id = 6673, cost = 10}", "{id = abc, cost = 10}")
        with self.assertRaises(BakeError):
            self.load()

    def test_class_row_with_non_integer_level_key(self):
        self.edit("Classes/Camelot/Mage.lua", "[4] = {{id = 5504", "[four] = {{id = 5504")
        with self.assertRaises(BakeError):
            self.load()

    def test_class_row_with_unknown_faction_form(self):
        for bad in ('faction = "Neutral"', "faction = 1", "faction = ns.Faction.Horde"):
            self.edit("Classes/Camelot/Warrior.lua", "{id = 6673, cost = 10}", "{id = 6673, cost = 10, %s}" % bad)
            with self.assertRaises(BakeError, msg=bad):
                self.load()
            self.edit("Classes/Camelot/Warrior.lua", "{id = 6673, cost = 10, %s}" % bad, "{id = 6673, cost = 10}")

    def test_class_row_with_unknown_race_form(self):
        for bad in ('race = "1"', "race = {1, 2}", "race = 0", "race = ns.Race.Human", "races = {1, 3}"):
            self.edit("Classes/Camelot/Warrior.lua", "{id = 6673, cost = 10}", "{id = 6673, cost = 10, %s}" % bad)
            with self.assertRaises(BakeError, msg=bad):
                self.load()
            self.edit("Classes/Camelot/Warrior.lua", "{id = 6673, cost = 10, %s}" % bad, "{id = 6673, cost = 10}")

    def test_class_row_with_a_key_the_bake_does_not_know(self):
        # a restriction the bake cannot carry must stop it, not vanish from the baked row
        for bad in ("classes = {1}", "minLevel = 30", '"positional"'):
            self.edit("Classes/Camelot/Warrior.lua", "{id = 6673, cost = 10}", "{id = 6673, cost = 10, %s}" % bad)
            with self.assertRaises(BakeError, msg=bad):
                self.load()
            self.edit("Classes/Camelot/Warrior.lua", "{id = 6673, cost = 10, %s}" % bad, "{id = 6673, cost = 10}")

    def test_class_file_without_spells_by_level(self):
        self.edit("Classes/Camelot/Mage.lua", "class.spellsByLevel = {", "class.spellsByLevel_ = {")
        with self.assertRaises(BakeError):
            self.load()

    def test_class_file_without_token(self):
        self.edit("Classes/Camelot/Mage.lua", 'wt.forClass("MAGE")', "wt.forClass(MAGE)")
        with self.assertRaises(BakeError):
            self.load()

    def test_missing_class_file(self):
        os.remove(os.path.join(self.root, "Classes", "Camelot", "Mage.lua"))
        with self.assertRaises(BakeError):
            self.load()

    def test_nothing_is_executed(self):
        marker = os.path.join(self.tmp, "ran")
        self.edit("Classes/Camelot/Mage.lua", "local class = wt.forClass",
                  'local _ = io.open("%s", "w")\nlocal class = wt.forClass' % marker)
        self.load()
        self.assertFalse(os.path.exists(marker))


@unittest.skipUnless(os.path.isdir(helpers.WT_CACHE), "What's Training cache missing")
class BakeStopsOnMalformedRow(unittest.TestCase):
    def test_bake_main_returns_1_and_writes_nothing(self):
        tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, tmp, True)
        root = os.path.join(tmp, "wt")
        for sub in ("Crafting/Recipes/Camelot", "Classes/Camelot"):
            shutil.copytree(os.path.join(helpers.WT_CACHE, sub), os.path.join(root, sub))
        shutil.copy(os.path.join(helpers.WT_CACHE, "LICENSE"), root)
        path = os.path.join(root, "Crafting", "Recipes", "Camelot", "Blacksmithing.lua")
        helpers.write_text(path, helpers.read_text(path).replace("{ spell = 2660,", '{ spell = "2660",', 1))
        out = os.path.join(tmp, "out")
        with helpers.quiet():
            rc = bake.main(["--version", helpers.VERSION, "--whatstraining", root, "--out", out, "--cache", helpers.CACHE,
                            "--foreverdb", helpers.FDB_CACHE])
        self.assertEqual(rc, 1)
        self.assertFalse(os.path.exists(out))


@unittest.skipUnless(os.path.isdir(helpers.DATA) and os.path.isdir(helpers.WT_CACHE), "baked data or cache missing")
class WtReconcileCorruption(unittest.TestCase):
    """The reconcile check must bite on a wt field and on a classSpells entry."""

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.data = helpers.copy_data(os.path.join(self.tmp, "data"))

    def reconcile(self, wt_sample=0, class_sample=0):
        import io
        buf = io.StringIO()
        return reconcile.run(self.data, helpers.CACHE, helpers.VERSION, helpers.WT_CACHE, 0, 1, wt_sample, class_sample, out=buf)

    def corrupt(self, name, old, new):
        path = os.path.join(self.data, name)
        text = helpers.read_text(path)
        self.assertIn(old, text)
        helpers.write_text(path, text.replace(old, new, 1))

    def test_clean_copy_passes(self):
        self.assertEqual(self.reconcile(100000, 100000)[1], 0)

    def test_wt_skill_corruption_is_caught(self):
        self.corrupt("Professions.lua", "wt={skill=15,cost=50,src={\"trainer\"}}", "wt={skill=16,cost=50,src={\"trainer\"}}")
        checked, failed = self.reconcile(wt_sample=100000)
        self.assertEqual(failed, 1)
        self.assertGreater(checked, 3)

    def test_wt_cost_corruption_is_caught(self):
        self.corrupt("Professions.lua", "wt={skill=15,cost=50,", "wt={skill=15,cost=51,")
        self.assertEqual(self.reconcile(wt_sample=100000)[1], 1)

    def test_wt_source_corruption_is_caught(self):
        self.corrupt("Professions.lua", "wt={skill=15,cost=50,src={\"trainer\"}}", "wt={skill=15,cost=50,src={\"vendor\"}}")
        self.assertEqual(self.reconcile(wt_sample=100000)[1], 1)

    def test_class_faction_corruption_is_caught(self):
        self.corrupt("Training.lua", 't[31]={20,3561,2000,"Teleport: Stormwind",fac="Alliance"}',
                     't[31]={20,3561,2000,"Teleport: Stormwind",fac="Horde"}')
        # caught twice: by the sampled row and by the whole-row set check
        self.assertEqual(self.reconcile(class_sample=100000)[1], 2)

    def test_class_faction_dropped_is_caught(self):
        self.corrupt("Training.lua", 't[31]={20,3561,2000,"Teleport: Stormwind",fac="Alliance"}',
                     't[31]={20,3561,2000,"Teleport: Stormwind"}')
        # caught twice: by the sampled row and by the whole-row set check
        self.assertEqual(self.reconcile(class_sample=100000)[1], 2)

    def test_class_faction_dropped_is_caught_without_sampling_that_row(self):
        # the set check sees every row, so no sample has to pick this one
        self.corrupt("Training.lua", 't[31]={20,3561,2000,"Teleport: Stormwind",fac="Alliance"}',
                     't[31]={20,3561,2000,"Teleport: Stormwind"}')
        self.assertEqual(self.reconcile()[1], 1)

    def test_class_cost_corruption_is_caught_without_sampling_that_row(self):
        self.corrupt("Training.lua", "t[1]={1,6673,10,", "t[1]={1,6673,11,")
        self.assertEqual(self.reconcile()[1], 1)

    def test_reference_reader_rejects_the_races_list_form(self):
        src = os.path.join(helpers.WT_FIXTURE, "Classes", "Camelot", "Warrior.lua")
        text = helpers.read_text(src)
        self.assertIn("{id = 6673, cost = 10}", text)
        path = os.path.join(self.tmp, "Warrior.lua")
        helpers.write_text(path, text.replace("{id = 6673, cost = 10}", "{id = 6673, cost = 10, races = {1, 3}}"))
        with self.assertRaises(ValueError):
            reconcile.wt_class_rows(path)

    def test_class_race_corruption_is_caught(self):
        self.corrupt("Training.lua", '"Contingency Plan",{1277639},race=7}', '"Contingency Plan",{1277639},race=6}')
        # caught twice: by the sampled row and by the whole-row set check
        self.assertEqual(self.reconcile(class_sample=100000)[1], 2)

    def test_class_race_dropped_is_caught(self):
        self.corrupt("Training.lua", '"Contingency Plan",{1277639},race=7}', '"Contingency Plan",{1277639}}')
        # caught twice: by the sampled row and by the whole-row set check
        self.assertEqual(self.reconcile(class_sample=100000)[1], 2)

    def test_class_spell_corruption_is_caught(self):
        self.corrupt("Training.lua", "t[1]={1,6673,10,", "t[1]={1,6673,11,")
        # caught twice: by the sampled row and by the whole-row set check
        self.assertEqual(self.reconcile(class_sample=100000)[1], 2)


if __name__ == "__main__":
    unittest.main()
