-- The target cannot be reached. Item 10 costs 5; item 20 cannot be bought and nothing makes it. Skill 1 to 5.
--   901 1 x item 10, known: chance 1 below skill 3, 0 from 3 (grey)
--   902 1 x item 20, known, chance 1: never usable, its reagent has no derivation tree
-- From skill 3 no recipe can be used, so 5 is out of reach under both objectives.
return {
	name = "infeasible",
	covers = { "an infeasible target", "both objectives" },
	problem = {
		from = 1,
		to = 5,
		objective = "gold",
		recipes = {
			{ id = 901, learnAt = 1, yellow = 1, grey = 3, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 10, qty = 1 } } },
			{ id = 902, learnAt = 1, yellow = 50, grey = 90, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 20, qty = 1 } } },
		},
		price = { [10] = 5 },
		vendor = {},
		chance = function(recipe, skill)
			if recipe.id == 901 then
				return skill < 3 and 1 or 0
			end
			return 1
		end,
	},
	expected = {
		gold = { feasible = false },
		crafts = { feasible = false },
	},
}
