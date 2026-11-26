-- problem.checkpoint is "called often, so a host can yield" (docs/optimiser-model.md). The game's checkpoint yields
-- after 8 ms of work (contracts 3.1), so a stretch of work with no checkpoint call is a frame the game cannot give
-- back. This spec counts Lua VM instructions between consecutive checkpoint calls (a count hook, with the JIT off
-- so the hook sees every instruction) through solve, simulate and evaluate on the long synthetic line, and bounds
-- the largest stretch. Counting instructions keeps the check deterministic where a wall-clock limit would not be.
--
-- MAX_GAP: 100,000 VM instructions, a fraction of the 8 ms slice even in WoW's Lua 5.1 interpreter. Before the
-- checkpoints of review finding 6 the largest stretch here was 1.4 million on the 150-recipe lines (the end of
-- prepare to the first bound table; label sorts, dominance passes and label expansions of 150,000 to 500,000) and
-- 6.5 million on the 600-recipe line. Afterwards it is under 85,000 on all three.

local helper = require("tests.lua.helper")
local synthetic = require("tests.lua.optimiser.synthetic")

local MAX_GAP = 100000
local TICK = 100

describe("#optimiser checkpoint spacing", function()
	local ns, Opt
	before_each(function()
		ns = helper.loadAddon()
		Opt = ns.Optimiser
	end)

	-- Runs fn with a checkpoint that records the largest instruction count between two calls (from the first call
	-- on; also the stretch after the last one). Returns fn's results, the largest gap and the number of calls.
	local function measure(problem, fn)
		local count, maxGap, calls = 0, 0, 0
		problem.checkpoint = function()
			calls = calls + 1
			if calls > 1 and count > maxGap then
				maxGap = count
			end
			count = 0
		end
		local jitWasOn = jit and jit.status()
		if jit then
			jit.off()
			jit.flush()
		end
		local hook, mask, n = debug.gethook()
		debug.sethook(function()
			count = count + TICK
		end, "", TICK)
		local ok, a, b = pcall(fn)
		debug.sethook(hook, mask, n)
		if jitWasOn then
			jit.on()
		end
		problem.checkpoint = nil
		assert(ok, a)
		if count > maxGap then
			maxGap = count
		end
		return a, b, maxGap, calls
	end

	local CASES = {
		-- reaches the uncapped search 3 (incumbent_spec: search 2 completes at about 299,300 work units)
		{ name = "perTier 1, maxWork 400,000", opts = { perTier = 1, crossTier = false, profitable = 0 }, maxWork = 400000 },
		-- three intermediates per tier: more maker subsets per step
		{ name = "perTier 3, maxWork 200,000", opts = { perTier = 3, crossTier = false, profitable = 0 }, maxWork = 200000 },
		-- 600 recipes: many allowed recipes per skill value, so one label's expansion is long
		{ name = "600 recipes, perTier 3, maxWork 100,000", opts = { perTier = 3, crossTier = false, profitable = 0,
			recipes = 600 }, maxWork = 100000 },
	}

	for _, case in ipairs(CASES) do
		it("calls the checkpoint at least every " .. MAX_GAP .. " VM instructions (" .. case.name .. ")", function()
			local problem = synthetic.problem(ns, case.opts)
			problem.maxWork = case.maxWork
			local res, _, gap, calls = measure(problem, function()
				return assert(Opt.solve(problem))
			end)
			assert.is_true(res.feasible)
			assert.is_true(calls > 100)
			assert.is_true(gap <= MAX_GAP, ("solve: %d instructions between two checkpoint calls"):format(gap))
			local sim
			sim, _, gap = measure(problem, function()
				return assert(Opt.simulate(problem, res.plan, 500, 20261123))
			end)
			assert.are.equal(0, sim.failedRuns)
			assert.is_true(gap <= MAX_GAP, ("simulate: %d instructions between two checkpoint calls"):format(gap))
			local ev
			ev, _, gap = measure(problem, function()
				return assert(Opt.evaluate(problem, res.plan))
			end)
			assert.are.equal(res.objective, ev.objective)
			assert.is_true(gap <= MAX_GAP, ("evaluate: %d instructions between two checkpoint calls"):format(gap))
		end)
	end

	-- Checkpoints only yield; the answer is the same with and without one.
	it("returns the same result with and without a checkpoint function", function()
		for _, case in ipairs(CASES) do
			local problem = synthetic.problem(ns, case.opts)
			problem.maxWork = case.maxWork
			local a = assert(Opt.solve(problem))
			local calls = 0
			problem.checkpoint = function()
				calls = calls + 1
			end
			local b = assert(Opt.solve(problem))
			assert.is_true(calls > 0, case.name)
			for _, k in ipairs({ "objective", "gold", "crafts", "exact", "budgetExhausted", "work", "labelsPeak",
				"labelsCreated", "lowerBound" }) do
				assert.are.equal(a[k], b[k], case.name .. ": " .. k)
			end
			assert.are.same(a.plan, b.plan, case.name)
			problem.checkpoint = nil
			local sa = assert(Opt.simulate(problem, a.plan, 200, 7))
			problem.checkpoint = function() end
			local sb = assert(Opt.simulate(problem, a.plan, 200, 7))
			assert.are.same(sa, sb, case.name)
		end
	end)
end)
