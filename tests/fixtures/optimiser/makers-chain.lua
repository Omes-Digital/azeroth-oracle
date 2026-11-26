-- Makers learned for a step, one of them through another maker. Ore (1) 10, bar (2) 30, plate (3) 50.
-- Skill 1 to 4.
--   1101 smelt: 1 ore -> 1 bar, learnAt 2, learnCost 15, not known, chance 0 (only ever a maker)
--   1102 press: 1 bar -> 1 plate, learnAt 1, learnCost 5, not known, chance 0 (only ever a maker)
--   1103 needs 1 plate, known, chance 1
-- Makers of 1103: 1102 (plate is a reagent) and 1101 (bar, needed through 1102). 1101 is learnable from 2.
-- unit(plate): nothing learned 50; 1102 only 30 (1 off-plan craft); both 10 (2 off-plan crafts).
-- Gold plans (per step: makers learned, cost):
--   skill 1 learn 1102: 5 + 30 = 35 (2 crafts); skill 2 learn 1101: 15 + 10 = 25 (3); skill 3: 10 (3) = 70, 8
--   skill 1 nothing: 50 (1); skill 2 learn both: 20 + 10 = 30 (3); skill 3: 10 (3) = 90
--   skill 1 learn 1102: 35; skill 2 nothing: 30; skill 3 learn 1101: 25 = 90
--   nothing at all: 150 (3)
-- Gold optimum 70, 8 crafts. Crafts: buying a plate costs 0 crafts and making one at least 1e9, so no maker is
-- worth learning: 3e9 + 150, gold 150, 3 crafts.
local chance = { [1101] = 0, [1102] = 0, [1103] = 1 }
return {
	name = "makers-chain",
	covers = { "learn costs", "recipes not learnable at the start", "intermediates that can also be bought",
		"both objectives" },
	problem = {
		from = 1,
		to = 4,
		objective = "gold",
		recipes = {
			{ id = 1101, learnAt = 2, yellow = 1, grey = 1, skillUps = 1, learnCost = 15, known = false,
				reagents = { { item = 1, qty = 1 } }, output = { item = 2, qty = 1 } },
			{ id = 1102, learnAt = 1, yellow = 1, grey = 1, skillUps = 1, learnCost = 5, known = false,
				reagents = { { item = 2, qty = 1 } }, output = { item = 3, qty = 1 } },
			{ id = 1103, learnAt = 1, yellow = 50, grey = 90, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 3, qty = 1 } } },
		},
		price = { [1] = 10, [2] = 30, [3] = 50 },
		vendor = {},
		chance = function(recipe)
			return chance[recipe.id]
		end,
	},
	expected = {
		gold = { feasible = true, objective = 70, gold = 70, crafts = 8, recipes = { 1103, 1103, 1103 } },
		crafts = { feasible = true, objective = 3e9 + 150, gold = 150, crafts = 3, recipes = { 1103, 1103, 1103 } },
	},
}
