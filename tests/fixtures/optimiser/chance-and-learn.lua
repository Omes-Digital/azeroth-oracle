-- Item 10 costs 5. Skill 1 to 3.
--   101 known, learnAt 1, 2 x item 10, chance 0.5 (n = 2): cost 2 * 2 * 5 = 20, 2 crafts
--   102 learnAt 2 (not learnable at the start), learnCost 30, 1 x item 10, chance 1: 30 + 5 = 35, 1 craft
--   103 learnAt 1, learnCost 100, skillUps 2, 1 x item 10, chance 1: 100 + 5 = 105, 1 craft, skill +2
-- Plans: 101,101 = 40 (4 crafts); 101,102 = 55 (3); 101,103 = 20 + 105 = 125 (3; skill min(4, 3) = 3);
-- 103 alone = 105 (1 craft). Gold optimum 40; crafts optimum 103 alone, 1e9 + 105.
local chance = { [101] = 0.5, [102] = 1, [103] = 1 }
return {
	name = "chance-and-learn",
	covers = { "chances below 1", "recipes not learnable at the start", "learn costs", "skillUps > 1",
		"both objectives" },
	problem = {
		from = 1,
		to = 3,
		objective = "gold",
		recipes = {
			{ id = 101, learnAt = 1, yellow = 1, grey = 50, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 10, qty = 2 } } },
			{ id = 102, learnAt = 2, yellow = 2, grey = 50, skillUps = 1, learnCost = 30, known = false,
				reagents = { { item = 10, qty = 1 } } },
			{ id = 103, learnAt = 1, yellow = 1, grey = 50, skillUps = 2, learnCost = 100, known = false,
				reagents = { { item = 10, qty = 1 } } },
		},
		price = { [10] = 5 },
		vendor = {},
		chance = function(recipe)
			return chance[recipe.id]
		end,
	},
	expected = {
		gold = { feasible = true, objective = 40, gold = 40, crafts = 4, recipes = { 101, 101 } },
		crafts = { feasible = true, objective = 1e9 + 105, gold = 105, crafts = 1, recipes = { 103 } },
	},
}
