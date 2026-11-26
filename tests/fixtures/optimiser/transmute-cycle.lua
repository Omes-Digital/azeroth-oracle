-- Two 1:1 transmute cycles. X (41) costs 50; Y (42), P (43) and Q (44) cannot be bought. Skill 1 to 3.
--   401 X -> Y, 402 Y -> X, 403 P -> Q, 404 Q -> P: known, chance 0 (never a step recipe)
--   405 needs 1 Y, 406 needs 1 P: known, chance 1
-- unit(Y) = via 401 with X: unit(X | Y on the stack) = min(50, via 402: Y is on the stack, infinite) = 50,
-- so Y costs 50 and 1 off-plan craft. unit(P) = via 404 with Q, Q via 403 needs P (on the stack): infinite.
-- No tree for P has a bought leaf, so 406 can never be used (the fixed point of the unit equation would also
-- admit 0 here). Only 405: 50 copper and 2 crafts per step.
-- Gold: 405 twice = 100, 4 crafts. Crafts: the same plan, 4e9 + 100.
local chance = { [401] = 0, [402] = 0, [403] = 0, [404] = 0, [405] = 1, [406] = 1 }
local function r(id, input, output)
	return { id = id, learnAt = 1, yellow = 1, grey = 1, skillUps = 1, learnCost = 0, known = true,
		reagents = { { item = input, qty = 1 } }, output = output and { item = output, qty = 1 } or nil }
end
return {
	name = "transmute-cycle",
	covers = { "a 1:1 cycle", "both objectives" },
	problem = {
		from = 1,
		to = 3,
		objective = "gold",
		recipes = { r(401, 41, 42), r(402, 42, 41), r(403, 43, 44), r(404, 44, 43), r(405, 42), r(406, 43) },
		price = { [41] = 50 },
		vendor = {},
		chance = function(recipe)
			return chance[recipe.id]
		end,
	},
	expected = {
		gold = { feasible = true, objective = 100, gold = 100, crafts = 4, recipes = { 405, 405 } },
		crafts = { feasible = true, objective = 4e9 + 100, gold = 100, crafts = 4, recipes = { 405, 405 } },
	},
}
