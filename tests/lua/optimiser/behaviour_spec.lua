local helper = require("tests.lua.helper")
local fixtures = require("tests.lua.optimiser.fixtures")

-- An instance where skill 2 holds two labels neither of which dominates the other (docs/optimiser-model.md,
-- "Algorithm requirement"). Item 10 costs 10, item 11 costs 1. Skill 1 to 4.
--   1: known, 1 x item 10, chance 1: 10 per step
--   3: learnCost 25, 1 x item 11, chance 1: 1 per step once learned
-- At skill 2: {1} with J 10 and {1, 3} with J 26; 10 + 25 > 26 and 26 > 10, so both stay.
-- Optimum 3,3,3 = 28. Keeping only the cheaper label at skill 2 leaves 1,1,1 = 30.
local function twoLabels(overrides)
	local problem = {
		from = 1,
		to = 4,
		objective = "gold",
		recipes = {
			{ id = 1, learnAt = 1, yellow = 100, grey = 200, skillUps = 1, learnCost = 0, known = true,
				reagents = { { item = 10, qty = 1 } } },
			{ id = 3, learnAt = 1, yellow = 100, grey = 200, skillUps = 1, learnCost = 25, known = false,
				reagents = { { item = 11, qty = 1 } } },
		},
		price = { [10] = 10, [11] = 1 },
		vendor = {},
		chance = function()
			return 1
		end,
	}
	for k, v in pairs(overrides or {}) do
		problem[k] = v
	end
	return problem
end

describe("Optimiser behaviour #optimiser", function()
	local ns, env
	before_each(function()
		ns, env = helper.loadAddon()
	end)

	describe("bad problems", function()
		local function base()
			return fixtures.problem(fixtures.load("chance-and-learn"), "gold")
		end
		local cases = {
			{ "skillUps 0", function(p) p.recipes[1].skillUps = 0 end, "recipes[1].skillUps" },
			{ "skillUps 1.5", function(p) p.recipes[2].skillUps = 1.5 end, "recipes[2].skillUps" },
			{ "skillUps missing", function(p) p.recipes[3].skillUps = nil end, "recipes[3].skillUps" },
			{ "to not above from", function(p) p.to = p.from end, "to" },
			{ "from not an integer", function(p) p.from = 1.5 end, "from" },
			{ "unknown objective", function(p) p.objective = "fun" end, "objective" },
			{ "no chance function", function(p) p.chance = nil end, "chance" },
			{ "chance above 1", function(p) p.chance = function() return 1.5 end end, "chance" },
			{ "chance not a number", function(p) p.chance = function() return nil end end, "chance" },
			{ "duplicate recipe id", function(p) p.recipes[2].id = 101 end, "recipes[2].id" },
			{ "negative learn cost", function(p) p.recipes[2].learnCost = -1 end, "recipes[2].learnCost" },
			{ "reagent qty 0", function(p) p.recipes[1].reagents[1].qty = 0 end, "recipes[1].reagents[1].qty" },
			{ "negative price", function(p) p.price[10] = -5 end, "price[10]" },
			{ "negative epsilon", function(p) p.epsilon = -1 end, "epsilon" },
			{ "maxLabels 0", function(p) p.maxLabels = 0 end, "maxLabels" },
		}
		for _, case in ipairs(cases) do
			it("rejects " .. case[1], function()
				local p = base()
				case[2](p)
				local result, err = ns.Optimiser.solve(p)
				assert.is_nil(result)
				assert.equals("bad_problem", err.code)
				assert.equals(case[3], err.path)
				assert.is_string(err.message)
				local r2, e2 = ns.Optimiser.evaluate(p, {})
				assert.is_nil(r2)
				assert.equals("bad_problem", e2.code)
			end)
		end

		it("rejects a non-table problem", function()
			local result, err = ns.Optimiser.solve(nil)
			assert.is_nil(result)
			assert.equals("bad_problem", err.code)
		end)
	end)

	describe("evaluate", function()
		local function problem()
			return fixtures.problem(fixtures.load("chance-and-learn"), "gold")
		end

		it("totals a valid plan by the step rules", function()
			local r = ns.Optimiser.evaluate(problem(), { { skill = 1, recipe = 101 }, { skill = 2, recipe = 102 } })
			assert.equals(55, r.objective)
			assert.equals(55, r.gold)
			assert.equals(3, r.crafts)
			assert.same({ 102 }, r.steps[2].learnedNow)
			assert.equals(30, r.steps[2].learnCost)
			assert.equals(2, r.steps[1].crafts)
		end)

		local bad = {
			{ "a step at the wrong skill", { { skill = 2, recipe = 101 } }, "plan[1].skill" },
			{ "a recipe below its learnAt", { { skill = 1, recipe = 102 } }, "plan[1].recipe" },
			{ "an unknown recipe", { { skill = 1, recipe = 999 } }, "plan[1].recipe" },
			{ "a plan that stops early", { { skill = 1, recipe = 101 } }, "plan" },
			{ "a plan past the target", { { skill = 1, recipe = 103 }, { skill = 3, recipe = 101 } }, "plan[2]" },
			{ "a maker that makes nothing needed", { { skill = 1, recipe = 101, makers = { 103 } } },
				"plan[1].makers[1]" },
		}
		for _, case in ipairs(bad) do
			it("rejects " .. case[1], function()
				local r, err = ns.Optimiser.evaluate(problem(), case[2])
				assert.is_nil(r)
				assert.equals("bad_plan", err.code)
				assert.equals(case[3], err.path)
			end)
		end

		it("rejects a step whose reagent cannot be obtained", function()
			local p = fixtures.problem(fixtures.load("transmute-cycle"), "gold")
			local r, err = ns.Optimiser.evaluate(p, { { skill = 1, recipe = 406 }, { skill = 2, recipe = 405 } })
			assert.is_nil(r)
			assert.equals("bad_plan", err.code)
		end)

		it("rejects a recipe other than the forced one", function()
			local p = fixtures.problem(fixtures.load("forced"), "gold")
			local r, err = ns.Optimiser.evaluate(p, { { skill = 1, recipe = 101 }, { skill = 2, recipe = 101 } })
			assert.is_nil(r)
			assert.equals("bad_plan", err.code)
		end)
	end)

	describe("exactness", function()
		it("is exact with epsilon 0 and no cap", function()
			local r = ns.Optimiser.solve(twoLabels())
			assert.is_true(r.exact)
			assert.equals(28, r.objective)
			assert.is_true(r.labelsPeak >= 2)
		end)

		it("is exact when a cap drops nothing", function()
			local r = ns.Optimiser.solve(twoLabels({ maxLabels = 50 }))
			assert.is_true(r.exact)
			assert.equals(28, r.objective)
		end)

		it("is not exact when the label cap drops a label", function()
			local r = ns.Optimiser.solve(twoLabels({ maxLabels = 1 }))
			assert.is_false(r.exact)
			assert.is_true(r.feasible)
			assert.equals(30, r.objective)
			assert.equals(1, r.labelsPeak)
		end)

		it("is not exact when epsilon prunes", function()
			local r = ns.Optimiser.solve(twoLabels({ epsilon = 10 }))
			assert.is_false(r.exact)
			assert.equals(30, r.objective)
		end)

		it("is not exact with any epsilon > 0", function()
			local r = ns.Optimiser.solve(twoLabels({ epsilon = 0.001 }))
			assert.is_false(r.exact)
			assert.equals(28, r.objective)
		end)

		it("keeps the lower bound valid under a cap", function()
			local r = ns.Optimiser.solve(twoLabels({ maxLabels = 1 }))
			assert.is_true(r.lowerBound <= 28)
		end)
	end)

	describe("checkpoint", function()
		it("is called often and may yield under the Lua 5.1 pcall emulation", function()
			local restore = helper.lua51Pcall(env)
			local plain = ns.Optimiser.solve(fixtures.problem(fixtures.load("makers-chain"), "gold"))
			local calls = 0
			local problem = fixtures.problem(fixtures.load("makers-chain"), "gold", {
				checkpoint = function()
					calls = calls + 1
					coroutine.yield("checkpoint")
				end,
			})
			local co = coroutine.create(function()
				return ns.Optimiser.solve(problem)
			end)
			local ok, a = coroutine.resume(co)
			local resumes = 0
			while ok and coroutine.status(co) == "suspended" do
				assert.equals("checkpoint", a)
				resumes = resumes + 1
				ok, a = coroutine.resume(co)
			end
			restore()
			assert.is_true(ok, tostring(a))
			assert.is_true(resumes > 5)
			assert.equals(calls, resumes)
			assert.equals(plain.objective, a.objective)
			assert.same(plain.plan, a.plan)
		end)

		it("is also called by evaluate and simulate", function()
			local calls = 0
			local problem = fixtures.problem(fixtures.load("chance-and-learn"), "gold", {
				checkpoint = function()
					calls = calls + 1
				end,
			})
			local plan = { { skill = 1, recipe = 101 }, { skill = 2, recipe = 101 } }
			ns.Optimiser.evaluate(problem, plan)
			local afterEvaluate = calls
			assert.is_true(afterEvaluate > 0)
			ns.Optimiser.simulate(problem, plan, 20, 1)
			assert.is_true(calls >= afterEvaluate + 20)
		end)
	end)

	describe("result shape", function()
		it("reports totals, steps, supply and search facts", function()
			local r = ns.Optimiser.solve(fixtures.problem(fixtures.load("intermediate-made"), "crafts"))
			assert.is_true(r.feasible)
			for _, k in ipairs({ "objective", "gold", "crafts", "labelsPeak", "lowerBound" }) do
				assert.is_number(r[k], k)
			end
			assert.is_boolean(r.exact)
			assert.equals(2, #r.steps)
			local st = r.steps[1]
			assert.equals(1, st.skill)
			assert.equals(201, st.recipe)
			assert.equals(1, st.crafts)
			assert.equals(6, st.cost)
			assert.same({}, st.learnedNow)
			assert.same({ item = 1, need = 1, fromInventory = 0, bought = 1, made = 0, unitCost = 10, unitCrafts = 0 },
				st.supply[1])
			assert.same({ { skill = 1, recipe = 201, makers = {} }, { skill = 2, recipe = 202, makers = {} } }, r.plan)
		end)

		it("reports an infeasible target", function()
			local r = ns.Optimiser.solve(fixtures.problem(fixtures.load("infeasible"), "gold"))
			assert.is_false(r.feasible)
			assert.equals(math.huge, r.objective)
			assert.same({}, r.steps)
			assert.is_true(r.exact)
			assert.is_true(r.labelsPeak >= 1)
		end)

		it("reports the step recipe's learn cost and id in learnedNow", function()
			local r = ns.Optimiser.solve(fixtures.problem(fixtures.load("chance-and-learn"), "crafts"))
			assert.same({ 103 }, r.steps[1].learnedNow)
			assert.equals(100, r.steps[1].learnCost)
			assert.equals(105, r.steps[1].cost)
			assert.equals(1e9 + 105, r.steps[1].objective)
		end)
	end)
end)
