-- Hand-made optimiser instances (unit C, docs/optimiser-model.md). Each file returns:
--
--   {
--     name = "...",                 -- equals the file name without .lua
--     covers = { "..." },           -- the model page's instance bullets it exercises
--     problem = { ... },            -- a complete problem (chance is a function of recipe.id and skill),
--                                   -- objective = "gold"; copy it and set objective = "crafts" for the other
--     expected = {
--       gold   = { feasible = true, objective = J, gold = copper, crafts = n, recipes = { id, ... } },
--       crafts = { ... },           -- same fields for objective "crafts" (J = crafts * 1e9 + copper)
--     },
--   }
--
-- `recipes` is the step recipe sequence of the optimum when it is unique. The optimum values are derived by hand
-- in each file's comments. Load with dofile; every load returns fresh tables.
return {
	"chance-and-learn",
	"intermediate-made",
	"buyable-negative",
	"transmute-cycle",
	"gainful-cycle",
	"inside-outside-cycle",
	"forced",
	"makers-chain",
	"infeasible",
}
