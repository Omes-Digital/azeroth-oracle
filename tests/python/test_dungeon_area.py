import unittest

import helpers  # noqa: F401  (puts the repo root on sys.path)
from tools.bake.client import resolve_dungeon_areas


class DungeonArea(unittest.TestCase):
    def test_deadmines_takes_the_area_its_quests_carry(self):
        dungeons = {36: {"n": "The Deadmines", "area": 206}}
        cands = {36: [(206, 0), (1581, 0), (1582, 1581)]}
        rows = resolve_dungeon_areas(dungeons, cands, {1581: 6, 1: 40}, {1581: "The Deadmines"})
        self.assertEqual(dungeons[36]["area"], 1581)
        self.assertEqual(rows, [(36, "The Deadmines", 1581, 6)])

    def test_tie_prefers_top_level_then_lowest_id(self):
        dungeons = {1: {"n": "X"}}
        cands = {1: [(30, 5), (20, 0), (10, 5), (25, 0)]}
        resolve_dungeon_areas(dungeons, cands, {30: 2, 20: 2, 10: 2, 25: 2}, {})
        self.assertEqual(dungeons[1]["area"], 20)

    def test_no_quests_keeps_old_rule(self):
        dungeons = {2: {"n": "Y", "area": 7}}
        resolve_dungeon_areas(dungeons, {2: [(7, 0), (8, 0)]}, {99: 3}, {99: "Elsewhere"})
        self.assertEqual(dungeons[2]["area"], 7)

    def test_no_quests_uses_unique_zone_named_like_dungeon(self):
        dungeons = {3: {"n": "Z Keep", "area": 7}}
        resolve_dungeon_areas(dungeons, {3: [(7, 0)]}, {55: 4, 56: 1}, {55: "Z Keep", 56: "Other"})
        self.assertEqual(dungeons[3]["area"], 55)

    def test_ambiguous_name_match_keeps_old_rule(self):
        dungeons = {3: {"n": "Z Keep", "area": 7}}
        resolve_dungeon_areas(dungeons, {3: [(7, 0)]}, {55: 4, 56: 1}, {55: "Z Keep", 56: "Z Keep"})
        self.assertEqual(dungeons[3]["area"], 7)


if __name__ == "__main__":
    unittest.main()
