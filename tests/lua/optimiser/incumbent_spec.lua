-- The pruned searches of Optimiser.solve (incumbent pruning, the uncapped third search, the work budget and
-- the bound that proves a stopped search optimal), checked against the exhaustive search of
-- tests/lua/optimiser/exhaustive.lua on the seeded random instances.
--
-- Random instances are small: the default INCUMBENT_CAP of 32 rarely drops a label, so the third search would
-- go untested. These specs lower the cap to 1, which sends every instance whose greedy search dropped a label
-- through the uncapped search pruned against the greedy plan.

local helper = require("tests.lua.helper")
local X = require("tests.lua.optimiser.exhaustive")
local RI = require("tests.lua.optimiser.random_instances")
local synthetic = require("tests.lua.optimiser.synthetic")

local function close(a, b)
	if a == b then
		return true
	end
	return type(a) == "number" and type(b) == "number"
		and math.abs(a - b) <= 1e-9 * math.max(1, math.abs(a), math.abs(b))
end

local function deepCopy(v)
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in pairs(v) do
		out[k] = deepCopy(x)
	end
	return out
end

local function slack(z)
	return 1e-9 * math.max(1, math.abs(z))
end

describe("#optimiser incumbent pruning and the work budget", function()
	local ns, Opt, savedCap
	before_each(function()
		ns = helper.loadAddon()
		Opt = ns.Optimiser
		savedCap = Opt.INCUMBENT_CAP
	end)
	after_each(function()
		Opt.INCUMBENT_CAP = savedCap
	end)

	local seeds = RI.seeds(120)

	it("matches the exhaustive optimum through the uncapped pruned search (INCUMBENT_CAP = 1)", function()
		Opt.INCUMBENT_CAP = 1
		local thirdRuns = 0
		for _, seed in ipairs(seeds) do
			local p = RI.generate(seed)
			local mine = X.search(deepCopy(p))
			local res = assert(Opt.solve(deepCopy(p)))
			local label = "seed " .. seed
			assert.equals(mine.feasible, res.feasible, label .. ": feasible differs")
			assert.is_true(res.exact, label .. ": exact is not true")
			assert.is_false(res.budgetExhausted, label)
			if mine.feasible then
				assert.is_true(close(mine.objective, res.objective), label .. ": objective differs")
				assert.is_true(close(mine.gold, res.gold), label .. ": gold differs")
				assert.is_true(close(mine.crafts, res.crafts), label .. ": crafts differ")
				assert.is_true(res.lowerBound <= mine.objective + slack(mine.objective),
					label .. ": lower bound above the optimum")
			end
			if res.labelsPeak > 1 then
				thirdRuns = thirdRuns + 1
			end
		end
		-- The third search ran (a peak above the cap of 1) on a fair share of the instances.
		assert.is_true(thirdRuns >= 10, "the uncapped search ran on only " .. thirdRuns .. " instances")
	end)

	it("always returns under a tiny work budget, with a valid lower bound and exact only when proven", function()
		Opt.INCUMBENT_CAP = 1
		local stopped = 0
		for _, seed in ipairs(seeds) do
			local p = RI.generate(seed)
			local mine = X.search(deepCopy(p))
			for _, maxWork in ipairs({ 1, 7, 60 }) do
				local q = deepCopy(p)
				q.maxWork = maxWork
				local res = assert(Opt.solve(q))
				local label = ("seed %d maxWork %d"):format(seed, maxWork)
				if res.budgetExhausted then
					stopped = stopped + 1
				end
				if mine.feasible then
					assert.is_true(res.lowerBound <= mine.objective + slack(mine.objective),
						label .. ": lower bound above the optimum")
					if res.feasible then
						assert.is_true(res.objective >= mine.objective - slack(mine.objective),
							label .. ": beats the exhaustive optimum")
						assert.is_true(res.lowerBound <= res.objective + slack(res.objective), label)
					end
					if res.exact then
						assert.is_true(res.feasible and close(mine.objective, res.objective),
							label .. ": exact but not optimal")
					end
				else
					assert.is_false(res.feasible, label .. ": feasible plan on an infeasible instance")
				end
				if res.budgetExhausted and not res.exact then
					assert.is_true(res.lowerBound < res.objective, label .. ": unproven plan meets its bound")
				end
			end
		end
		assert.is_true(stopped >= 10, "the budget stopped only " .. stopped .. " solves")
	end)

	-- The tiny budgets above are mostly spent by the greedy search and the bound tables, so searches 2 and 3 stop
	-- at the root and the lower bound is the root bound. Budgets sized to each instance (its work at maxWork = 1,
	-- plus a little) stop them in their middle, where lowerBound comes from the labels not yet expanded (the
	-- frontier, used only when no cap dropped a label). That bound must stay at or below the exhaustive optimum.
	it("keeps the frontier bound of a search stopped mid-way at or below the optimum", function()
		local frontierStops, stopped = 0, 0
		for _, cap in ipairs({ 1, savedCap }) do
			Opt.INCUMBENT_CAP = cap
			for _, seed in ipairs(RI.seeds(300)) do
				local p = RI.generate(seed)
				local mine = X.search(deepCopy(p))
				local q0 = deepCopy(p)
				q0.maxWork = 1
				local base = assert(Opt.solve(q0))
				for _, extra in ipairs({ 10, 50, 200 }) do
					local q = deepCopy(p)
					-- a dominance test costs 1/8, so work can be fractional; maxWork must be an integer
					q.maxWork = math.floor(base.work) + extra
					local res = assert(Opt.solve(q))
					local label = ("cap %d seed %d maxWork %d"):format(cap, seed, q.maxWork)
					if mine.feasible then
						assert.is_true(res.lowerBound <= mine.objective + slack(mine.objective),
							("%s: lower bound %.17g above the optimum %.17g"):format(label, res.lowerBound, mine.objective))
						if res.feasible then
							assert.is_true(res.objective >= mine.objective - slack(mine.objective),
								label .. ": beats the exhaustive optimum")
						end
						if res.exact then
							assert.is_true(res.feasible and close(mine.objective, res.objective),
								label .. ": exact but not optimal")
						end
					else
						assert.is_false(res.feasible, label .. ": feasible plan on an infeasible instance")
					end
					if res.budgetExhausted then
						stopped = stopped + 1
						if not res.exact then
							assert.is_true(res.lowerBound < res.objective, label .. ": unproven plan meets its bound")
						end
						if res.lowerBound > base.lowerBound + slack(base.lowerBound) then
							frontierStops = frontierStops + 1
						end
					end
				end
			end
		end
		-- The stops land past the root: the frontier raised the bound above the root bound on a fair share.
		assert.is_true(frontierStops >= 10, ("the frontier bound was used on only %d of %d stopped solves"):format(
			frontierStops, stopped))
	end)

	it("rejects a maxWork that is not a positive integer", function()
		local p = RI.generate(seeds[1])
		for _, bad in ipairs({ 0, -3, 2.5, "10" }) do
			local q = deepCopy(p)
			q.maxWork = bad
			local res, err = Opt.solve(q)
			assert.is_nil(res)
			assert.equals("maxWork", err.path)
		end
	end)

	-- The greedy search and the bound tables run outside the budget (both are bounded: the greedy search keeps
	-- one label per skill value); maxWork = 1 measures them (about 47,700 units on this line). At maxWork = 100,000
	-- the budget stops search 2, the capped one, and the plan is still the greedy one. At 400,000 search 2
	-- completes (about 299,300 units, its cap dropped labels), the uncapped search 3 starts, improves on the greedy
	-- plan and is stopped by the budget. Each search stops within one label expansion of maxWork.
	it("stops a long line on its budget with the best plan found and a bound below it", function()
		local function run(maxWork)
			local problem = synthetic.problem(ns, { perTier = 1, crossTier = false, profitable = 0 })
			problem.maxWork = maxWork
			local t = os.clock()
			local res = assert(Opt.solve(problem))
			return res, os.clock() - t, problem
		end
		local base = run(1)
		assert.is_true(base.feasible)
		local function checkStopped(res, problem, maxWork)
			assert.is_true(res.feasible)
			assert.is_true(res.work <= math.max(base.work, maxWork) + 1000, "work " .. res.work .. " ran past the budget")
			assert.is_true(res.objective <= base.objective)
			if not res.exact then
				assert.is_true(res.budgetExhausted)
				assert.is_true(res.lowerBound < res.objective)
			end
			local again = Opt.evaluate(problem, res.plan)
			assert.equals(res.objective, again.objective)
		end
		-- search 2 stopped
		local res, seconds, problem = run(100000)
		assert.is_true(seconds < 5, ("took %.2f s"):format(seconds))
		checkStopped(res, problem, 100000)
		assert.is_true(res.budgetExhausted, "the budget did not stop search 2")
		-- search 3 started and stopped
		res, seconds, problem = run(400000)
		assert.is_true(seconds < 5, ("took %.2f s"):format(seconds))
		checkStopped(res, problem, 400000)
		assert.is_true(res.budgetExhausted, "the budget did not stop search 3")
		assert.is_true(res.labelsPeak > Opt.INCUMBENT_CAP, "the uncapped search 3 never ran (peak " .. res.labelsPeak .. ")")
		assert.is_true(res.objective < base.objective, "the budget stopped before search 3 improved on the greedy plan")
	end)
end)
