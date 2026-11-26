local helper = require("tests.lua.helper")
local synthetic = require("tests.lua.optimiser.synthetic")

-- A realistic profession: 150 recipes, skill 1 to 300, one skill-up intermediate per tier consumed within its
-- tier (those of the odd tiers also buyable), learn costs, no product that vendors above its reagents, chances from
-- classic-linear-v1 (tests/lua/optimiser/synthetic.lua with perTier = 1, crossTier = false, profitable = 0).
--
-- Measured cost of exactness (LuaJIT 2.1, Apple silicon): under the model page's dominance rule, labels of a long
-- line differ in expected stock of the intermediate (fractional once chances drop below 1) and in learned recipes,
-- and the rule keeps them. Exact search on this instance: skill 1 to 30 in 0.02 s (20 labels at peak), 1 to 40 in
-- 0.04 s (112); by skill 46 of a 1 to 60 run it holds 7,693 labels (6,768 distinct stock levels, 96 learned sets)
-- and one skill value takes 3 s to prune; 1 to 300 did not finish in several minutes. So the full range runs with
-- the game's cap (contracts 3.1: limits.maxLabels = 256) and reports exact = false and labelsPeak; exactness is
-- checked on the start of the line. Exactness stays the default (maxLabels = nil).
describe("Optimiser performance #optimiser", function()
	local ns
	before_each(function()
		ns = helper.loadAddon()
	end)

	local function clock()
		return os.clock()
	end

	it("solves 150 recipes from 1 to 300 with the game's label cap in a few seconds", function()
		local problem = synthetic.problem(ns, { perTier = 1, crossTier = false, profitable = 0, maxLabels = 256 })
		assert.equals(150, #problem.recipes)
		local t = clock()
		local result, err = ns.Optimiser.solve(problem)
		local seconds = clock() - t
		assert.is_table(result, err and err.message)
		assert.is_true(result.feasible)
		assert.is_number(result.labelsPeak)
		assert.is_true(result.labelsPeak >= 1 and result.labelsPeak <= 256)
		assert.is_false(result.exact)
		assert.is_true(seconds < 10, ("took %.2f s"):format(seconds))
		assert.is_true(result.lowerBound <= result.objective)
		-- the plan is valid (evaluate rejects one that stops short of 300) and is its own evaluation
		local again = ns.Optimiser.evaluate(problem, result.plan)
		assert.equals(result.objective, again.objective)
		assert.equals(result.gold, again.gold)
		assert.equals(result.crafts, again.crafts)
	end)

	it("is deterministic on the large instance (recipes reversed)", function()
		local problem = synthetic.problem(ns, { perTier = 1, crossTier = false, profitable = 0, maxLabels = 64 })
		local a = ns.Optimiser.solve(problem)
		local reversed = {}
		for i = #problem.recipes, 1, -1 do
			reversed[#reversed + 1] = problem.recipes[i]
		end
		problem.recipes = reversed
		local b = ns.Optimiser.solve(problem)
		assert.equals(a.objective, b.objective)
		assert.same(a.plan, b.plan)
		assert.equals(a.labelsPeak, b.labelsPeak)
	end)

	it("solves the start of the line exactly and quickly, never above the capped search", function()
		local exactProblem = synthetic.problem(ns, { perTier = 1, crossTier = false, profitable = 0, to = 35 })
		local t = clock()
		local exact = ns.Optimiser.solve(exactProblem)
		local seconds = clock() - t
		assert.is_true(exact.exact)
		assert.is_true(exact.feasible)
		assert.is_true(exact.labelsPeak >= 1)
		assert.is_true(seconds < 5, ("took %.2f s"):format(seconds))
		assert.is_true(exact.lowerBound <= exact.objective)
		local capped = ns.Optimiser.solve(synthetic.problem(ns, {
			perTier = 1, crossTier = false, profitable = 0, to = 35, maxLabels = 2,
		}))
		assert.is_true(exact.objective <= capped.objective)
	end)

	it("solves the crafts objective on the large instance with the game's cap", function()
		local problem = synthetic.problem(ns, {
			perTier = 1, crossTier = false, profitable = 0, maxLabels = 256, objective = "crafts",
		})
		local t = clock()
		local result = ns.Optimiser.solve(problem)
		local seconds = clock() - t
		assert.is_true(result.feasible)
		assert.is_true(seconds < 15, ("took %.2f s"):format(seconds))
		assert.is_true(result.lowerBound <= result.objective)
		local weighted = result.crafts * 1e9 + result.gold
		assert.is_true(math.abs(weighted - result.objective) <= 1e-9 * weighted)
	end)
end)
