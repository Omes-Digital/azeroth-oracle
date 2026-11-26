-- Items reachable both inside and outside a cycle. X (61) costs 4, Y (62) costs 10. Skill 1 to 3.
--   601 1 X -> 2 Y, 602 1 Y -> 1 X: known, chance 0
--   603 needs 1 X, 604 needs 1.5 Y: known, chance 1
-- Gold, at the top level:
--   unit(X) = min(4, via 602: unit(Y | X on the stack) = min(10, via 601: X on the stack) = 10) = 4, bought.
--   unit(Y) = min(10, via 601: unit(X | Y on the stack) / 2 = min(4, via 602: Y on the stack) / 2 = 2) = 2,
--   with 0.5 off-plan craft.
-- So Y is worth 10 inside X's resolution but 2 outside it, and X is 4 everywhere; an implementation that reuses
-- Y's value from inside the cycle prices 604 at 15, one that reuses Y = 2 inside X's resolution prices X at 2.
-- Step 603: 4 copper, 1 craft. Step 604: 1.5 * 2 = 3 copper, 1 + 0.75 = 1.75 crafts.
-- Gold: 604 twice = 6, 3.5 crafts (603,604 = 7; 603 twice = 8).
-- Crafts (objective units): unit(Y) = min(10, (4 + 1e9) / 2) = 10 bought, so 604 costs 15 copper and 1 craft;
-- unit(X) = 4. 603 twice = 2e9 + 8, gold 8, 2 crafts.
local chance = { [601] = 0, [602] = 0, [603] = 1, [604] = 1 }
return {
	name = "inside-outside-cycle",
	covers = { "an item reachable inside and outside a cycle", "both objectives" },
	problem = {
		from = 1,
		to = 3,
		objective = "gold",
		recipes = {
			{ id = 601, learnAt = 1, yellow = 1, grey = 1, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 61, qty = 1 } }, output = { item = 62, qty = 2 } },
			{ id = 602, learnAt = 1, yellow = 1, grey = 1, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 62, qty = 1 } }, output = { item = 61, qty = 1 } },
			{ id = 603, learnAt = 1, yellow = 50, grey = 90, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 61, qty = 1 } } },
			{ id = 604, learnAt = 1, yellow = 50, grey = 90, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 62, qty = 1.5 } } },
		},
		price = { [61] = 4, [62] = 10 },
		vendor = {},
		chance = function(recipe)
			return chance[recipe.id]
		end,
	},
	expected = {
		gold = { feasible = true, objective = 6, gold = 6, crafts = 3.5, recipes = { 604, 604 } },
		crafts = { feasible = true, objective = 2e9 + 8, gold = 8, crafts = 2, recipes = { 603, 603 } },
	},
}
