-- Ore (1) costs 10; bar (2) can be bought for 8 and vendors for 12; the product (3) has no value. Skill 1 to 3.
--   301 smelt: 1 ore -> 1 bar, known, chance 1: cost 10 - 12 = -2 (negative step cost), inv bar + 1
--   302 craft: 1 bar -> 1 product, known, chance 1
-- unit(bar) = min(8, 1 ore = 10) = 8, bought. In step 302 vendor 12 > alt 8, so inventory is not used: the bar
-- is bought for 8 (cost 8, 1 craft) and the smelted bars stay sold.
-- Plans: 301,301 = -4 (2 crafts); 301,302 = 6; 302,301 = 6; 302,302 = 16.
-- Both objectives: 301 twice, gold -4, 2 crafts.
local chance = { [301] = 1, [302] = 1 }
return {
	name = "buyable-negative",
	covers = { "intermediates that can also be bought", "negative step costs", "both objectives" },
	problem = {
		from = 1,
		to = 3,
		objective = "gold",
		recipes = {
			{ id = 301, learnAt = 1, yellow = 50, grey = 90, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 1, qty = 1 } }, output = { item = 2, qty = 1 } },
			{ id = 302, learnAt = 1, yellow = 50, grey = 90, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 2, qty = 1 } }, output = { item = 3, qty = 1 } },
		},
		price = { [1] = 10, [2] = 8 },
		vendor = { [2] = 12 },
		chance = function(recipe)
			return chance[recipe.id]
		end,
	},
	expected = {
		gold = { feasible = true, objective = -4, gold = -4, crafts = 2, recipes = { 301, 301 } },
		crafts = { feasible = true, objective = 2e9 - 4, gold = -4, crafts = 2, recipes = { 301, 301 } },
	},
}
