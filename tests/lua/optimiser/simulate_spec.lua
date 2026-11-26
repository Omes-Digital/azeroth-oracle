local helper = require("tests.lua.helper")
local fixtures = require("tests.lua.optimiser.fixtures")
local synthetic = require("tests.lua.optimiser.synthetic")

-- docs/optimiser-model.md, "Simulation": whole crafts drawn from the geometric distribution with a seeded
-- generator in plain Lua, the same supply rules, and the 10th, 50th and 90th percentiles of gold and crafts.

-- One recipe at chance 0.5 for 100 skill values; 1 x item 1 at 10 copper. Expected 200 crafts, 2000 copper.
local function coinFlips()
	return {
		from = 1,
		to = 101,
		objective = "gold",
		recipes = {
			{ id = 1, learnAt = 1, yellow = 1, grey = 500, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 1, qty = 1 } } },
		},
		price = { [1] = 10 },
		chance = function()
			return 0.5
		end,
	}
end

describe("Optimiser.simulate #optimiser", function()
	local ns
	before_each(function()
		ns = helper.loadAddon()
	end)

	it("is reproducible for a seed", function()
		local problem = coinFlips()
		local plan = ns.Optimiser.solve(problem).plan
		local a = ns.Optimiser.simulate(problem, plan, 300, 20261123)
		local b = ns.Optimiser.simulate(coinFlips(), plan, 300, 20261123)
		assert.same(a, b)
		local c = ns.Optimiser.simulate(problem, plan, 300, 7)
		assert.are_not.same(a.gold, c.gold)
	end)

	it("returns ordered percentiles of gold and crafts", function()
		local problem = coinFlips()
		local plan = ns.Optimiser.solve(problem).plan
		local sim = ns.Optimiser.simulate(problem, plan, 200, 1)
		assert.equals(200, sim.runs)
		assert.equals(0, sim.failedRuns)
		for _, k in ipairs({ "gold", "crafts" }) do
			assert.is_true(sim[k].p10 <= sim[k].p50 and sim[k].p50 <= sim[k].p90)
			assert.is_true(sim[k].p10 < sim[k].p90)
		end
		-- whole crafts: every craft count is an integer
		assert.equals(math.floor(sim.crafts.p50), sim.crafts.p50)
		assert.equals(sim.crafts.p50 * 10, sim.gold.p50)
	end)

	it("has its median near the expected value", function()
		local problem = coinFlips()
		local result = ns.Optimiser.solve(problem)
		assert.equals(200, result.crafts)
		assert.equals(2000, result.gold)
		local sim = ns.Optimiser.simulate(problem, result.plan, 501, 20261123)
		-- sd of the crafts total is sqrt(100 * 0.5 / 0.25) ~ 14; the sample median is within a few crafts
		assert.is_true(math.abs(sim.crafts.p50 - 200) <= 10, "median crafts " .. sim.crafts.p50)
		assert.is_true(math.abs(sim.gold.p50 - 2000) <= 100, "median gold " .. sim.gold.p50)
		assert.is_true(math.abs(sim.crafts.mean - 200) <= 5, "mean crafts " .. sim.crafts.mean)
	end)

	it("has its median near the expected value on a synthetic profession plan", function()
		local problem = synthetic.problem(ns, { to = 60, perTier = 1, crossTier = false })
		local result = ns.Optimiser.solve(problem)
		assert.is_true(result.feasible)
		local sim = ns.Optimiser.simulate(problem, result.plan, 301, 20261123)
		assert.equals(0, sim.failedRuns)
		assert.is_true(math.abs(sim.gold.p50 - result.gold) <= 0.1 * math.abs(result.gold),
			("median gold %.1f, expected %.1f"):format(sim.gold.p50, result.gold))
		assert.is_true(math.abs(sim.crafts.p50 - result.crafts) <= 0.1 * result.crafts,
			("median crafts %.1f, expected %.1f"):format(sim.crafts.p50, result.crafts))
	end)

	it("gives one value when every chance is 1", function()
		local fx = fixtures.load("intermediate-made")
		local problem = fixtures.problem(fx, "gold")
		local result = ns.Optimiser.solve(problem)
		local sim = ns.Optimiser.simulate(problem, result.plan, 50, 3)
		for _, k in ipairs({ "p10", "p50", "p90", "mean" }) do
			assert.equals(result.gold, sim.gold[k])
			assert.equals(result.crafts, sim.crafts[k])
		end
	end)

	it("rejects bad arguments and bad plans", function()
		local problem = coinFlips()
		local plan = ns.Optimiser.solve(problem).plan
		local r, err = ns.Optimiser.simulate(problem, plan, 0, 1)
		assert.is_nil(r)
		assert.equals("bad_args", err.code)
		r, err = ns.Optimiser.simulate(problem, { { skill = 2, recipe = 1 } }, 10, 1)
		assert.is_nil(r)
		assert.equals("bad_plan", err.code)
		r, err = ns.Optimiser.simulate({ from = 1 }, plan, 10, 1)
		assert.is_nil(r)
		assert.equals("bad_problem", err.code)
	end)
end)
