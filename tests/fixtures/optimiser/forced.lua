-- chance-and-learn with forced = { [2] = 102 }. Skill 1 to 3.
--   101 known, 2 x item 10 (5 each), chance 0.5: 20 copper, 2 crafts
--   102 learnAt 2, learnCost 30, 1 x item 10: 35, 1 craft
--   103 learnAt 1, learnCost 100, skillUps 2, 1 x item 10: 105, 1 craft
-- At skill 2 only 102 may be used. Skill 1 is free: 101 then (forced) 102 = 55, 3 crafts; or 103, which jumps
-- to 3 and never visits skill 2 = 105, 1 craft. Gold 55 (101, 102); crafts 1e9 + 105 (103).
local chance = { [101] = 0.5, [102] = 1, [103] = 1 }
return {
	name = "forced",
	covers = { "forced steps", "chances below 1", "learn costs", "skillUps > 1", "both objectives" },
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
		forced = { [2] = 102 },
		chance = function(recipe)
			return chance[recipe.id]
		end,
	},
	expected = {
		gold = { feasible = true, objective = 55, gold = 55, crafts = 3, recipes = { 101, 102 } },
		crafts = { feasible = true, objective = 1e9 + 105, gold = 105, crafts = 1, recipes = { 103 } },
	},
}
