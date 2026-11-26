-- Ore (1) costs 10; bar (2) costs 25 to buy and vendors for 4; the product (3) has no value. Skill 1 to 3.
--   201 smelt: 1 ore -> 1 bar, known, chance 1
--   202 craft: 1 bar -> 1 product, known, chance 1
-- unit(bar) = min(25, 1 ore = 10) = 10 with 1 off-plan craft.
-- Step 201: ore 10, bar credit 4: cost 6, 1 craft, inv bar + 1.
-- Step 202 without inventory: bar at 10 (off-plan smelt): cost 10, 2 crafts.
-- Step 202 with a bar in inventory: vendor 4 <= alt 10, so it uses the bar at 4: cost 4, 1 craft.
-- Plans: 201,201 = 12 (2); 201,202 = 6 + 4 = 10 (2); 202,201 = 10 + 6 = 16 (3); 202,202 = 20 (4).
-- Both objectives: 201 then 202, gold 10, 2 crafts.
local chance = { [201] = 1, [202] = 1 }
return {
	name = "intermediate-made",
	covers = { "intermediates made and consumed", "intermediates that can also be bought", "both objectives" },
	problem = {
		from = 1,
		to = 3,
		objective = "gold",
		recipes = {
			{ id = 201, learnAt = 1, yellow = 50, grey = 90, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 1, qty = 1 } }, output = { item = 2, qty = 1 } },
			{ id = 202, learnAt = 1, yellow = 50, grey = 90, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 2, qty = 1 } }, output = { item = 3, qty = 1 } },
		},
		price = { [1] = 10, [2] = 25 },
		vendor = { [2] = 4 },
		chance = function(recipe)
			return chance[recipe.id]
		end,
	},
	expected = {
		gold = { feasible = true, objective = 10, gold = 10, crafts = 2, recipes = { 201, 202 } },
		crafts = { feasible = true, objective = 2e9 + 10, gold = 10, crafts = 2, recipes = { 201, 202 } },
	},
}
