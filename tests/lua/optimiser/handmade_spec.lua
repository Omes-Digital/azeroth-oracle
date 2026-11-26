local helper = require("tests.lua.helper")
local fixtures = require("tests.lua.optimiser.fixtures")

-- Hand-derived optima (tests/fixtures/optimiser, derivations in each file) under both objectives, and the
-- properties docs/optimiser-model.md requires of every solve: result == evaluate of its own plan, determinism
-- under a different recipe order, exact without epsilon or cap, and a lower bound never above the optimum.
local function near(expected, actual)
	local tol = 1e-9 * math.max(1, math.abs(expected))
	return math.abs(expected - actual) <= tol
end

local function recipeSeq(result)
	local seq = {}
	for i, st in ipairs(result.steps) do
		seq[i] = st.recipe
	end
	return seq
end

describe("Optimiser hand-made instances #optimiser", function()
	local ns
	before_each(function()
		ns = helper.loadAddon()
	end)

	it("covers every instance bullet of the model page", function()
		local need = {
			"chances below 1", "recipes not learnable at the start", "learn costs",
			"intermediates made and consumed", "intermediates that can also be bought", "a 1:1 cycle",
			"a gainful cycle", "an item reachable inside and outside a cycle", "negative step costs",
			"skillUps > 1", "both objectives", "forced steps", "an infeasible target",
		}
		local have = {}
		for _, name in ipairs(fixtures.names()) do
			local fx = fixtures.load(name)
			assert.equals(name, fx.name)
			for _, c in ipairs(fx.covers) do
				have[c] = true
			end
		end
		for _, c in ipairs(need) do
			assert.is_true(have[c], "no instance covers: " .. c)
		end
	end)

	for _, name in ipairs(fixtures.names()) do
		for _, objective in ipairs({ "gold", "crafts" }) do
			describe(name .. " (" .. objective .. ")", function()
				local fx = fixtures.load(name)
				local want = fx.expected[objective]

				it("finds the hand-derived optimum", function()
					local result, err = ns.Optimiser.solve(fixtures.problem(fx, objective))
					assert.is_table(result, err and err.message)
					assert.equals(want.feasible, result.feasible)
					assert.is_true(result.exact)
					if not want.feasible then
						assert.equals(0, #result.steps)
						return
					end
					assert.is_true(near(want.objective, result.objective),
						("objective %.17g, want %.17g"):format(result.objective, want.objective))
					assert.is_true(near(want.gold, result.gold), ("gold %.17g, want %.17g"):format(result.gold, want.gold))
					assert.is_true(near(want.crafts, result.crafts),
						("crafts %.17g, want %.17g"):format(result.crafts, want.crafts))
					if want.recipes then
						assert.same(want.recipes, recipeSeq(result))
					end
				end)

				it("equals evaluate of its own plan", function()
					local problem = fixtures.problem(fx, objective)
					local result = ns.Optimiser.solve(problem)
					if not result.feasible then
						-- no plan to evaluate: the result must say so in every field
						assert.is_false(want.feasible, "the fixture expects a plan")
						assert.equals(0, #result.steps)
						assert.equals(0, #result.plan)
						assert.equals(math.huge, result.objective)
						return
					end
					local again, err = ns.Optimiser.evaluate(problem, result.plan)
					assert.is_table(again, err and err.message)
					assert.equals(result.objective, again.objective)
					assert.equals(result.gold, again.gold)
					assert.equals(result.crafts, again.crafts)
					assert.same(result.steps, again.steps)
					-- the result's steps are a plan as well (learnedNow in place of makers)
					local fromSteps = ns.Optimiser.evaluate(problem, result.steps)
					assert.equals(result.objective, fromSteps.objective)
				end)

				it("returns the same plan for other recipe orders", function()
					local base = ns.Optimiser.solve(fixtures.problem(fx, objective))
					local n = #fx.problem.recipes
					local orders = { { "reverse" } }
					for k = 1, n - 1 do
						orders[#orders + 1] = { "rotate", k }
					end
					for _, o in ipairs(orders) do
						local problem = fixtures.reordered(fixtures.problem(fx, objective), o[1], o[2])
						local other = ns.Optimiser.solve(problem)
						assert.equals(base.feasible, other.feasible)
						assert.equals(base.objective, other.objective)
						assert.same(base.plan, other.plan)
						assert.equals(base.lowerBound, other.lowerBound)
						assert.equals(base.labelsPeak, other.labelsPeak)
					end
				end)

				it("reports a lower bound that is not above the optimum", function()
					local result = ns.Optimiser.solve(fixtures.problem(fx, objective))
					assert.is_number(result.lowerBound)
					if result.feasible then
						assert.is_true(result.lowerBound <= result.objective + 1e-9 * math.max(1, math.abs(result.objective)),
							("lower bound %.17g above %.17g"):format(result.lowerBound, result.objective))
					end
				end)
			end)
		end
	end

	it("prices the negative-cost instance's lower bound at or below -4", function()
		local fx = fixtures.load("buyable-negative")
		local result = ns.Optimiser.solve(fixtures.problem(fx, "gold"))
		assert.equals(-4, result.objective)
		assert.is_true(result.lowerBound <= -4)
	end)

	it("uses inventory for a made intermediate and makes it off-plan otherwise", function()
		local fx = fixtures.load("intermediate-made")
		local result = ns.Optimiser.solve(fixtures.problem(fx, "gold"))
		local s1, s2 = result.steps[1], result.steps[2]
		assert.same({ item = 2, qty = 1, credit = 4 }, s1.output)
		assert.equals(1, s2.supply[1].fromInventory)
		assert.equals(0, s2.supply[1].bought)
		assert.equals(0, s2.supply[1].made)
		assert.equals(4, s2.cost)
		-- evaluating 202 first makes the bar off-plan from bought ore
		local other = ns.Optimiser.evaluate(fixtures.problem(fx, "gold"), {
			{ skill = 1, recipe = 202 }, { skill = 2, recipe = 201 },
		})
		local sup = other.steps[1].supply[1]
		assert.same({ 0, 0, 1, 10 }, { sup.fromInventory, sup.bought, sup.made, sup.unitCost })
		assert.same({ { item = 1, qty = 1 } }, other.steps[1].purchases)
		assert.equals(1, other.steps[1].offPlanCrafts)
		assert.equals(16, other.gold)
		assert.equals(3, other.crafts)
	end)

	it("learns makers at the steps the hand derivation names", function()
		local fx = fixtures.load("makers-chain")
		local result = ns.Optimiser.solve(fixtures.problem(fx, "gold"))
		assert.same({ 1102 }, result.steps[1].learnedNow)
		assert.same({ 1101 }, result.steps[2].learnedNow)
		assert.same({}, result.steps[3].learnedNow)
		assert.same({ 35, 25, 10 }, { result.steps[1].cost, result.steps[2].cost, result.steps[3].cost })
		assert.same({ { item = 1, qty = 1 } }, result.steps[3].purchases)
	end)
end)
