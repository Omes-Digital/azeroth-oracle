-- A gainful cycle. A (51) costs 30; B (52) cannot be bought. Skill 1 to 3.
--   501 1 A -> 2 B, 502 1 B -> 1 A: known, chance 0
--   503 needs 1 B: known, chance 1
-- The unit equation alone admits unit(B) = 0 (B = A / 2, A = B). Over derivation trees without a repeated item:
-- unit(B) = via 501: unit(A | B on the stack) / 2 = min(30, via 502: B on the stack, infinite) / 2 = 15, with
-- 1 / 2 off-plan craft. Under objective crafts: (30 + 1e9) / 2, the same tree.
-- Step 503: 15 copper, 1.5 crafts. Gold: 503 twice = 30, 3 crafts. Crafts: 3e9 + 30.
local chance = { [501] = 0, [502] = 0, [503] = 1 }
return {
	name = "gainful-cycle",
	covers = { "a gainful cycle", "both objectives" },
	problem = {
		from = 1,
		to = 3,
		objective = "gold",
		recipes = {
			{ id = 501, learnAt = 1, yellow = 1, grey = 1, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 51, qty = 1 } }, output = { item = 52, qty = 2 } },
			{ id = 502, learnAt = 1, yellow = 1, grey = 1, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 52, qty = 1 } }, output = { item = 51, qty = 1 } },
			{ id = 503, learnAt = 1, yellow = 50, grey = 90, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 52, qty = 1 } } },
		},
		price = { [51] = 30 },
		vendor = {},
		chance = function(recipe)
			return chance[recipe.id]
		end,
	},
	expected = {
		gold = { feasible = true, objective = 30, gold = 30, crafts = 3, recipes = { 503, 503 } },
		crafts = { feasible = true, objective = 3e9 + 30, gold = 30, crafts = 3, recipes = { 503, 503 } },
	},
}
