import unittest

import helpers  # noqa: F401  (puts the repository root on sys.path)
from tools.bake.luatable import LuaError, LuaTable, Opaque, parse_record_line, parse_table_assignment, parse_value


class LuaTableTests(unittest.TestCase):
    def test_positional_named_and_keyed_values(self):
        t = parse_value('{ 1, "two", three = 3, [4] = 4, ["five"] = 5, }')
        self.assertEqual(t.array, [1, "two"])
        self.assertEqual(t.hash, {"three": 3, 4: 4, "five": 5})

    def test_nil_keeps_positions(self):
        t = parse_value("{1, nil, 3}")
        self.assertEqual(t.array, [1, None, 3])
        self.assertEqual(t.get(3), 3)

    def test_strings_quotes_and_escapes(self):
        t = parse_value(r'''{"a\"b", 'c\'d', "line\nbreak", "\65\x42"}''')
        self.assertEqual(t.array, ['a"b', "c'd", "line\nbreak", "AB"])

    def test_numbers(self):
        t = parse_value("{-5, 2.5, 1e2, 0x10, 8589934770}")
        self.assertEqual(t.array, [-5, 2.5, 100.0, 16, 8589934770])
        self.assertIsInstance(t.array[0], int)

    def test_comments_are_skipped(self):
        t = parse_value("{ -- one\n 1, --[[ block\n comment ]] 2, --[==[ x ]==] 3 }")
        self.assertEqual(t.array, [1, 2, 3])

    def test_dashes_inside_strings_are_not_comments(self):
        self.assertEqual(parse_value('{"a -- b"}').array, ["a -- b"])

    def test_nested_tables(self):
        t = parse_value("{ {1, {2, {3}}}, x = { y = { z = true } } }")
        self.assertEqual(t.array[0].array[1].array[1].array, [3])
        self.assertIs(t.hash["x"].hash["y"].hash["z"], True)

    def test_unknown_expressions_stay_opaque_and_are_never_evaluated(self):
        t = parse_value("{ rep = { 2758, 5, ns.L.FACTION_2758 }, mul = 5 * 60, call = f(1, {2}), neg = -x }")
        self.assertEqual(t.hash["rep"].array[2], Opaque("ns.L.FACTION_2758"))
        self.assertEqual(t.hash["mul"], Opaque("5 * 60"))
        self.assertIsInstance(t.hash["call"], Opaque)
        self.assertIsInstance(t.hash["neg"], Opaque)
        self.assertEqual(t.hash["rep"].array[:2], [2758, 5])

    def test_opaque_does_not_swallow_following_siblings(self):
        t = parse_value("{ a = ns.X, b = 2, ns.Y, 3 }")
        self.assertEqual(t.hash["a"], Opaque("ns.X"))
        self.assertEqual(t.hash["b"], 2)
        self.assertEqual(t.array, [Opaque("ns.Y"), 3])

    def test_assignment_lookup_ignores_surrounding_code(self):
        text = "local x = {9}\nlocal _, ns = ...\nns.Recipes[164] = {\n { spell = 1 },\n}\nother = {2}\n"
        t = parse_table_assignment(text, "ns.Recipes[164]")
        self.assertEqual(t.array[0].hash["spell"], 1)
        self.assertIsNone(parse_table_assignment(text, "ns.Recipes[1]"))

    def test_record_line(self):
        self.assertEqual(parse_record_line('t[7]={"x",nil,2}')[0], 7)
        key, val = parse_record_line('t["c12"]={{0,-10,5}}')
        self.assertEqual(key, "c12")
        self.assertEqual(val.array[0].array, [0, -10, 5])
        self.assertIsNone(parse_record_line("D.x = D.x or {}"))

    def test_unterminated_table_is_an_error(self):
        with self.assertRaises(LuaError):
            parse_value("{ 1, 2")


if __name__ == "__main__":
    unittest.main()
