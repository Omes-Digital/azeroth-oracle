local _, ns = ...
-- reduced copy for the bake parser tests: two trainer rows, a quest row, a faction row
ns.Recipes = ns.Recipes or {}
ns.Recipes[164] = {
    { spell = 2660, skill = 1, creates = 2862 },
    { spell = 2662, skill = 15, creates = 2852, source = { "trainer" }, cost = 50 },
    { spell = 3321, skill = 30, creates = 3471, teach = 3609, source = { "drop", "quest" }, bound = false, quests = { { id = 1578, area = 1537, faction = "Alliance", level = 1 } } },
    { spell = 1301422, skill = 50, creates = 276993, teach = 276929, source = { "vendor" }, reputation = { 2758, 5, ns.L.FACTION_2758 }, bound = true, vendors = { { npc = 254151, area = 16593 } } },
    -- a row for a spell the bake does not know: counted as unmatched
    { spell = 999999, skill = 77, creates = 1, source = { "drop" } },
}
