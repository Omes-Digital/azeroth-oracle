-- Unit X: the exhaustive search of docs/optimiser-model.md, checked by hand, then compared with
-- ns.Optimiser.solve on seeded random instances and on every hand-made instance in tests/fixtures/optimiser/.

local helper = require("tests.lua.helper")
local X = require("tests.lua.optimiser.exhaustive")
local RI = require("tests.lua.optimiser.random_instances")

local W = X.CRAFT_WEIGHT
-- The environment override exists only to exercise the fixture loader against a scratch directory.
local FIXTURE_DIR = os.getenv("AO_OPTIMISER_FIXTURES") or "tests/fixtures/optimiser"

local function close(a, b)
	if a == b then
		return true
	end
	if type(a) ~= "number" or type(b) ~= "number" then
		return false
	end
	return math.abs(a - b) <= 1e-9 * math.max(1, math.abs(a), math.abs(b))
end

-- Chance used by the hand instances: recipe field `p` (default 1).
local function pChance(r)
	if r.p ~= nil then
		return r.p
	end
	return 1
end

local function recipe(id, fields)
	local r = { id = id, learnAt = 1, yellow = 1000, grey = 2000, skillUps = 1, learnCost = 0, known = true }
	r.reagents = {}
	for k, v in pairs(fields or {}) do
		r[k] = v
	end
	return r
end

local function problem(fields)
	local p = { from = 1, to = 2, objective = "gold", recipes = {}, price = {}, vendor = {}, chance = pChance }
	p.epsilon = 0
	for k, v in pairs(fields) do
		p[k] = v
	end
	return p
end

local function with(p, fields)
	local q = {}
	for k, v in pairs(p) do
		q[k] = v
	end
	for k, v in pairs(fields) do
		q[k] = v
	end
	return q
end

local function planOf(...)
	local plan = {}
	for i, s in ipairs({ ... }) do
		plan[i] = { skill = s[1], recipe = s[2], makers = s[3] or {} }
	end
	return plan
end

local function expectOptimum(p, objective, gold, crafts, plan)
	local r = X.search(p)
	assert.is_true(r.feasible)
	assert.is_true(close(r.objective, objective), "objective " .. tostring(r.objective) .. " ~= " .. objective)
	assert.is_true(close(r.gold, gold), "gold " .. tostring(r.gold) .. " ~= " .. gold)
	assert.is_true(close(r.crafts, crafts), "crafts " .. tostring(r.crafts) .. " ~= " .. crafts)
	if plan then
		assert.are.same(plan, r.plan)
	end
	local e = X.evaluate(p, r.plan)
	assert.is_true(e.feasible and close(e.objective, r.objective), "evaluate of the search plan")
	return r
end

-- Hand instances. Each optimum is derived in the comment above it by listing every plan.

-- H1. One recipe, reagent 10 x2 at 5c, chance 1, skill 1 -> 3: two steps of 10c. J = 20, 2 crafts.
local H1 = problem({
	to = 3,
	recipes = { recipe(1, { reagents = { { item = 10, qty = 2 } } }) },
	price = { [10] = 5 },
})

-- H2. R1 known, reagent at 10c. R2 not known, learnCost 15, reagent at 2c. Skill 1 -> 3.
--   R1,R1 = 20; R2,R2 = 15 + 2 + 2 = 19; R2,R1 = 15 + 2 + 10 = 27; R1,R2 = 10 + 15 + 2 = 27.
--   Gold: 19 (R2,R2). Crafts: every plan has 2 crafts, so J = 2e9 + 19.
--   forced[2] = 1: R1,R1 = 20 and R2,R1 = 27, so 20 (R1,R1).
local H2 = problem({
	to = 3,
	recipes = {
		recipe(1, { reagents = { { item = 11, qty = 1 } } }),
		recipe(2, { known = false, learnCost = 15, reagents = { { item = 12, qty = 1 } } }),
	},
	price = { [11] = 10, [12] = 2 },
})

-- H3. classic-linear chances, skill 10 -> 12. R1 yellow 10 grey 14, reagent 3c: p(10) = 4/4 = 1,
-- p(11) = 3/4, so n = 4/3 and the step costs 4c. R2 always p = 1 (yellow 100), reagent 4.5c.
--   Gold: at 10 R1 (3 < 4.5), at 11 R1 (4 < 4.5): J = 7, crafts 1 + 4/3 = 7/3.
--   Crafts: at 10 R1 (1e9 + 3 < 1e9 + 4.5), at 11 R2 (1e9 + 4.5 < 4/3e9 + 4): J = 2e9 + 7.5.
local H3 = problem({
	from = 10,
	to = 12,
	chance = RI.classicLinear,
	recipes = {
		recipe(1, { yellow = 10, grey = 14, reagents = { { item = 13, qty = 1 } } }),
		recipe(2, { yellow = 100, grey = 200, reagents = { { item = 14, qty = 1 } } }),
	},
	price = { [13] = 3, [14] = 4.5 },
})

-- H4. R1 needs 2 of item 20, which cannot be bought. Maker M (id 2, not known, learnCost 10, never a
-- skill recipe: p = 0) makes 1 of item 20 from 3 of item 15 at 1c. One step, skill 1 -> 2.
--   Without M the step is impossible. With M: 10 + 2 * 3 = 16 gold, crafts 1 + 2 off-plan = 3.
--   Crafts objective: J = 3e9 + 16. With M.learnAt = 5 (never reached) the target is infeasible.
local H4 = problem({
	recipes = {
		recipe(1, { reagents = { { item = 20, qty = 2 } } }),
		recipe(2, { p = 0, known = false, learnCost = 10, reagents = { { item = 15, qty = 3 } },
			output = { item = 20, qty = 1 } }),
	},
	price = { [15] = 1 },
})

-- H5. Inventory. R1: 1 of item 10 (8c) -> 2 of item 20 (vendor 1c, price 6c). R2: 2 of item 20. Skill 1 -> 3.
--   unit(20) = min(6, 8 / 2 = 4) = 4 under gold (6 under crafts: 0.5e9 + 4 > 6); vendor 1 <= both, so
--   inventory is used. R1 step: 8 - 2 * 1 = 6c, inv += 2. R2 with inv 2: 2 * 1 = 2c; with inv 0: 2 * 4 = 8c
--   and 1 off-plan craft (gold) or 12c (crafts).
--   Gold: R1,R1 = 12 (2 crafts); R1,R2 = 8 (2); R2,R1 = 14 (3); R2,R2 = 16 (4). Optimum 8, R1 then R2.
--   Crafts: R1,R1 = 2e9 + 12; R1,R2 = 2e9 + 8; R2,R1 = 2e9 + 18; R2,R2 = 2e9 + 24. Optimum 2e9 + 8.
local H5 = problem({
	to = 3,
	recipes = {
		recipe(1, { reagents = { { item = 10, qty = 1 } }, output = { item = 20, qty = 2 } }),
		recipe(2, { reagents = { { item = 20, qty = 2 } } }),
	},
	price = { [10] = 8, [20] = 6 },
	vendor = { [20] = 1 },
})

-- H6. Negative step costs. R1: reagent 3c, output (untracked) sells for 10c: -7 per step. R2: reagent 1c.
-- Skill 1 -> 4: R1 three times, J = -21, 3 crafts.
local H6 = problem({
	to = 4,
	recipes = {
		recipe(1, { reagents = { { item = 10, qty = 1 } }, output = { item = 30, qty = 1 } }),
		recipe(2, { reagents = { { item = 11, qty = 1 } } }),
	},
	price = { [10] = 3, [11] = 1 },
	vendor = { [30] = 10 },
})

-- H7. Gainful cycle, no price on X (40) or Y (41). C1 (2): X -> 2 Y; C2 (3): Y -> X; M (4): B (42, 10c) -> X.
-- R (1) needs 1 Y. Trees for Y: C1 over X, where X (Y now on the path) is M over B: 10 / 2 = 5c per Y,
-- crafts 1/2 (C1) + 1/2 (M). C2 under C1 would repeat Y on the path, so it does not count.
--   unit(X) = 10 (M; C2 needs Y, whose only tree repeats X). The equation would also admit 0.
--   Gold: J = 5, crafts 1 + 1 = 2. Crafts: J = 2e9 + 5.
local H7 = problem({
	recipes = {
		recipe(1, { reagents = { { item = 41, qty = 1 } } }),
		recipe(2, { p = 0, reagents = { { item = 40, qty = 1 } }, output = { item = 41, qty = 2 } }),
		recipe(3, { p = 0, reagents = { { item = 41, qty = 1 } }, output = { item = 40, qty = 1 } }),
		recipe(4, { p = 0, reagents = { { item = 42, qty = 1 } }, output = { item = 40, qty = 1 } }),
	},
	price = { [42] = 10 },
})

-- H8. 1:1 transmute cycle. A (50) 10c, B (51) 4c, T1 (2): A -> B, T2 (3): B -> A. R (1) needs 1 A.
--   Gold: unit(A) = min(10, T2 over B = 4) = 4, crafts 1 + 1 = 2, J = 4.
--   Crafts: unit(A) = min(10, 1e9 + 4) = 10 (bought), J = 1e9 + 10, gold 10, crafts 1.
local H8 = problem({
	recipes = {
		recipe(1, { reagents = { { item = 50, qty = 1 } } }),
		recipe(2, { p = 0, reagents = { { item = 50, qty = 1 } }, output = { item = 51, qty = 1 } }),
		recipe(3, { p = 0, reagents = { { item = 51, qty = 1 } }, output = { item = 50, qty = 1 } }),
	},
	price = { [50] = 10, [51] = 4 },
})

-- H9. skillUps > 1. R1 (skillUps 2) reagent 5c, R2 (skillUps 1) reagent 2c, skill 1 -> 4.
--   Plans: R2,R2,R2 = 6 (3 crafts); R1@1,R2@3 = 7 (2); R2@1,R1@2 (2 -> min(4, 4)) = 7 (2); R1@1,R1@3 = 10 (2).
--   Gold: 6. Crafts: 2e9 + 7, a tie between (1,R1),(3,R2) and (1,R2),(2,R1) with equal crafts; the
--   lexicographic rule picks (1,R1) first.
local H9 = problem({
	to = 4,
	recipes = {
		recipe(1, { skillUps = 2, reagents = { { item = 10, qty = 1 } } }),
		recipe(2, { reagents = { { item = 11, qty = 1 } } }),
	},
	price = { [10] = 5, [11] = 2 },
})

-- H10. Makers through other makers. R (1) needs I1 (60), no price. M1 (2): I2 (61) -> I1, learnCost 5.
-- M2 (3): B (62, 3c) -> I2, learnCost 5. M3 (4): 2 B -> I1, learnCost 20. None known, none a skill recipe.
--   Learn {M1, M2}: 10 + 3 = 13, crafts 1 + 2 = 3. Learn {M3}: 20 + 6 = 26. {M1, M2, M3}: 30 + 3 = 33.
--   M1 or M2 alone leaves I1 without a tree. Optimum 13 with makers {2, 3}.
local H10 = problem({
	recipes = {
		recipe(1, { reagents = { { item = 60, qty = 1 } } }),
		recipe(2, { p = 0, known = false, learnCost = 5, reagents = { { item = 61, qty = 1 } },
			output = { item = 60, qty = 1 } }),
		recipe(3, { p = 0, known = false, learnCost = 5, reagents = { { item = 62, qty = 1 } },
			output = { item = 61, qty = 1 } }),
		recipe(4, { p = 0, known = false, learnCost = 20, reagents = { { item = 62, qty = 2 } },
			output = { item = 60, qty = 1 } }),
	},
	price = { [62] = 3 },
})

-- H11. Infeasible by chance: one recipe, classic-linear yellow 1 grey 2, skill 1 -> 3. p(1) = 1, p(2) = 0.
local H11 = problem({
	to = 3,
	chance = RI.classicLinear,
	recipes = { recipe(1, { yellow = 1, grey = 2, reagents = { { item = 10, qty = 1 } } }) },
	price = { [10] = 1 },
})

describe("#optimiser exhaustive search on hand-derived instances", function()
	it("#optimiser H1 a single recipe", function()
		expectOptimum(H1, 20, 20, 2, planOf({ 1, 1 }, { 2, 1 }))
	end)

	it("#optimiser H2 learn cost, both objectives and forced", function()
		expectOptimum(H2, 19, 19, 2, planOf({ 1, 2 }, { 2, 2 }))
		expectOptimum(with(H2, { objective = "crafts" }), 2 * W + 19, 19, 2, planOf({ 1, 2 }, { 2, 2 }))
		expectOptimum(with(H2, { forced = { [2] = 1 } }), 20, 20, 2, planOf({ 1, 1 }, { 2, 1 }))
	end)

	it("#optimiser H3 chances below 1 under classic-linear", function()
		expectOptimum(H3, 7, 7, 7 / 3, planOf({ 10, 1 }, { 11, 1 }))
		expectOptimum(with(H3, { objective = "crafts" }), 2 * W + 7.5, 7.5, 2, planOf({ 10, 1 }, { 11, 2 }))
	end)

	it("#optimiser H4 a maker learned for an unbuyable reagent, and its infeasible variant", function()
		expectOptimum(H4, 16, 16, 3, planOf({ 1, 1, { 2 } }))
		expectOptimum(with(H4, { objective = "crafts" }), 3 * W + 16, 16, 3, planOf({ 1, 1, { 2 } }))
		local late = with(H4, {})
		late.recipes = { H4.recipes[1], recipe(2, { p = 0, known = false, learnAt = 5, learnCost = 10,
			reagents = { { item = 15, qty = 3 } }, output = { item = 20, qty = 1 } }) }
		assert.is_false(X.search(late).feasible)
	end)

	it("#optimiser H5 inventory from an earlier step", function()
		local r = expectOptimum(H5, 8, 8, 2, planOf({ 1, 1 }, { 2, 2 }))
		assert.are.equal(2, X.evaluate(H5, r.plan).fromInventory)
		expectOptimum(with(H5, { objective = "crafts" }), 2 * W + 8, 8, 2, planOf({ 1, 1 }, { 2, 2 }))
		local e = X.evaluate(H5, planOf({ 2, 2 }, { 3, 1 }))
		assert.is_false(e.feasible) -- wrong skill on the second step
		e = X.evaluate(H5, planOf({ 1, 2 }, { 2, 1 }))
		assert.is_true(close(e.objective, 14) and close(e.crafts, 3))
	end)

	it("#optimiser H6 negative step costs", function()
		expectOptimum(H6, -21, -21, 3, planOf({ 1, 1 }, { 2, 1 }, { 3, 1 }))
	end)

	it("#optimiser H7 a gainful cycle without prices", function()
		local o, g, c = X.unit(H7, { 1, 2, 3, 4 }, 41)
		assert.are.same({ 5, 5, 1 }, { o, g, c })
		o = X.unit(H7, { 1, 2, 3, 4 }, 40)
		assert.are.equal(10, o)
		expectOptimum(H7, 5, 5, 2, planOf({ 1, 1 }))
		expectOptimum(with(H7, { objective = "crafts" }), 2 * W + 5, 5, 2, planOf({ 1, 1 }))
	end)

	it("#optimiser H8 a 1:1 transmute cycle under both objectives", function()
		expectOptimum(H8, 4, 4, 2, planOf({ 1, 1 }))
		expectOptimum(with(H8, { objective = "crafts" }), W + 10, 10, 1, planOf({ 1, 1 }))
	end)

	it("#optimiser H9 skillUps above 1 and the lexicographic tie-break", function()
		expectOptimum(H9, 6, 6, 3, planOf({ 1, 2 }, { 2, 2 }, { 3, 2 }))
		expectOptimum(with(H9, { objective = "crafts" }), 2 * W + 7, 7, 2, planOf({ 1, 1 }, { 3, 2 }))
	end)

	it("#optimiser H10 makers needed through other makers", function()
		expectOptimum(H10, 13, 13, 3, planOf({ 1, 1, { 2, 3 } }))
	end)

	it("#optimiser H11 an unreachable target", function()
		assert.is_false(X.search(H11).feasible)
		assert.is_false(X.search(with(H2, { forced = { [1] = 99 } })).feasible)
	end)

	it("#optimiser seeded random instances cover every listed feature and agree with their own evaluation", function()
		local counts, feasible, infeasible, withInventory, withMakers = {}, 0, 0, 0, 0
		for _, seed in ipairs(RI.seeds()) do
			local p, features = RI.generate(seed)
			local again = RI.generate(seed)
			assert.are.equal(RI.dump(p), RI.dump(again), "generator is not deterministic for seed " .. seed)
			for k in pairs(features) do
				counts[k] = (counts[k] or 0) + 1
			end
			local r = X.search(p)
			if r.feasible then
				feasible = feasible + 1
				local e = X.evaluate(p, r.plan)
				assert.is_true(e.feasible and close(e.objective, r.objective) and close(e.gold, r.gold)
					and close(e.crafts, r.crafts), "self-evaluation differs for seed " .. seed)
				if e.fromInventory > 0 then
					withInventory = withInventory + 1
				end
				if e.makersLearned > 0 then
					withMakers = withMakers + 1
				end
			else
				infeasible = infeasible + 1
			end
		end
		for _, name in ipairs(RI.FEATURES) do
			local n = counts[name] or 0
			assert.is_true(n >= 10, "feature '" .. name .. "' in only " .. n .. " instances")
		end
		assert.is_true(feasible >= 150, "feasible " .. feasible)
		assert.is_true(infeasible >= 10, "infeasible " .. infeasible)
		assert.is_true(withInventory >= 10, "optimum uses inventory in " .. withInventory)
		assert.is_true(withMakers >= 10, "optimum learns makers in " .. withMakers)
	end)
end)

-- Comparison with ns.Optimiser ----------------------------------------------------------------------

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

-- The optimiser's plan for Optimiser.evaluate: result.plan when present, else result.steps with makers =
-- learnedNow minus the step's own recipe.
local function planFromResult(res)
	if type(res.plan) == "table" then
		return res.plan
	end
	local plan = {}
	for i, st in ipairs(res.steps or {}) do
		local makers = {}
		for _, id in ipairs(st.learnedNow or {}) do
			if id ~= st.recipe then
				makers[#makers + 1] = id
			end
		end
		table.sort(makers)
		plan[i] = { skill = st.skill, recipe = st.recipe, makers = makers }
	end
	return plan
end

local function summary(r)
	if type(r) ~= "table" then
		return r
	end
	return {
		feasible = r.feasible,
		objective = r.objective,
		gold = r.gold,
		crafts = r.crafts,
		exact = r.exact,
		plan = r.plan or (r.steps and planFromResult(r)),
	}
end

-- Compares search and solve on one problem. `approx`: the problem sets epsilon > 0 or maxLabels, so only
-- solve >= optimum is required. `expect`: optional { feasible, objective } stated by a fixture.
-- `budgetPending`: a fixture too large for the search is reported pending (random instances never are).
local function compare(Opt, label, p, opts)
	opts = opts or {}
	local ok, mine = pcall(X.search, p)
	if not ok then
		if opts.budgetPending and type(mine) == "table" and mine.code == "budget" then
			pending(label .. ": too large for the exhaustive search (" .. mine.message .. ")")
			return
		end
		error(type(mine) == "table" and (label .. ": " .. tostring(mine.message)) or mine, 0)
	end
	local res, err = Opt.solve(deepCopy(p))
	local function check(cond, what)
		if not cond then
			assert.is_true(false, label .. ": " .. what
				.. "\nsearch = " .. RI.dump(summary(mine))
				.. "\nsolve = " .. RI.dump(summary(res) or err)
				.. "\nproblem = " .. RI.dump(p))
		end
	end
	if opts.expect then
		check(mine.feasible == (opts.expect.feasible ~= false), "search feasibility differs from the fixture's expect")
		if mine.feasible and opts.expect.objective ~= nil then
			check(close(mine.objective, opts.expect.objective), "search objective differs from the fixture's expect")
		end
	end
	check(type(res) == "table", "solve returned no result")
	check(res.feasible == mine.feasible, "feasible differs")
	if not mine.feasible then
		return
	end
	if opts.approx then
		local floor = mine.objective - 1e-9 * math.max(1, math.abs(mine.objective))
		check(type(res.objective) == "number" and res.objective >= floor,
			"approximate solve beats the exhaustive optimum")
	else
		check(close(res.objective, mine.objective), "objective differs")
		-- Under "crafts" the objective is about 1e9 per craft, so its relative tolerance cannot see a few copper.
		-- Gold and crafts are compared on their own as well (driver addition after the first comparison run).
		check(close(res.gold, mine.gold), "gold differs")
		check(close(res.crafts, mine.crafts), "crafts differ")
		check(res.exact == true, "exact is not true")
	end
	local ev = Opt.evaluate(deepCopy(p), planFromResult(res))
	check(type(ev) == "table", "evaluate of the solve plan returned nothing")
	check(close(ev.objective, res.objective), "evaluate(solve plan).objective differs from solve.objective")
	check(close(ev.gold, res.gold), "evaluate(solve plan).gold differs from solve.gold")
	check(close(ev.crafts, res.crafts), "evaluate(solve plan).crafts differs from solve.crafts")
	-- Cross-check of the step rules on the search's own plan.
	local mineEv = Opt.evaluate(deepCopy(p), deepCopy(mine.plan))
	check(type(mineEv) == "table" and close(mineEv.objective, mine.objective),
		"Optimiser.evaluate of the search plan differs from the search objective")
end

-- Fixture loading -------------------------------------------------------------------------------------

local function listDir(dir)
	local names = {}
	local okLfs, lfs = pcall(require, "lfs")
	if okLfs and lfs.attributes(dir, "mode") == "directory" then
		for name in lfs.dir(dir) do
			names[#names + 1] = name
		end
	elseif not okLfs then
		local pipe = io.popen('ls -1 "' .. dir .. '" 2>/dev/null')
		if pipe then
			for line in pipe:lines() do
				names[#names + 1] = line
			end
			pipe:close()
		end
	end
	local out = {}
	for _, name in ipairs(names) do
		if name:match("%.json$") or name:match("%.lua$") then
			out[#out + 1] = name
		end
	end
	table.sort(out)
	return out
end

local function numericKeys(t)
	if type(t) ~= "table" then
		return nil
	end
	local out = {}
	for k, v in pairs(t) do
		out[tonumber(k) or k] = v
	end
	return out
end

-- chance in a fixture: a function (Lua fixtures), absent or a "classic-linear..." string (the model's
-- default rule on yellow/grey), a number (every recipe at every skill), or a table
-- { [recipeId] = p | { [skill] = p } } whose missing entries fall back to classic-linear.
local function chanceFrom(spec)
	if type(spec) == "function" then
		return spec
	end
	if spec == nil or (type(spec) == "string" and spec:find("^classic%-linear")) then
		return RI.classicLinear
	end
	if type(spec) == "number" then
		return function()
			return spec
		end
	end
	if type(spec) == "table" then
		return function(r, s)
			local e = spec[r.id]
			if e == nil then
				e = spec[tostring(r.id)]
			end
			if type(e) == "number" then
				return e
			elseif type(e) == "table" then
				local v = e[s]
				if v == nil then
					v = e[tostring(s)]
				end
				if type(v) == "number" then
					return v
				end
			end
			return RI.classicLinear(r, s)
		end
	end
	error("unsupported chance in fixture: " .. tostring(spec))
end

local function normaliseFixture(raw)
	local p = raw.problem or raw
	local out = {
		from = p.from,
		to = p.to,
		objective = p.objective or "gold",
		price = numericKeys(p.price) or {},
		vendor = numericKeys(p.vendor) or {},
		forced = numericKeys(p.forced),
		chance = chanceFrom(p.chance),
		epsilon = p.epsilon or 0,
		maxLabels = type(p.maxLabels) == "number" and p.maxLabels or nil,
		recipes = {},
	}
	for i, r in ipairs(p.recipes) do
		local reagents = {}
		for j, rg in ipairs(r.reagents or {}) do
			reagents[j] = { item = rg.item, qty = rg.qty }
		end
		local output
		if type(r.output) == "table" and r.output.item ~= nil then
			output = { item = r.output.item, qty = r.output.qty }
		end
		out.recipes[i] = {
			id = r.id,
			learnAt = r.learnAt,
			yellow = r.yellow,
			grey = r.grey,
			skillUps = r.skillUps or 1,
			learnCost = r.learnCost or 0,
			known = r.known == true,
			reagents = reagents,
			output = output,
		}
	end
	return out, type(raw.expect) == "table" and raw.expect or nil, raw.name
end

describe("#optimiser exhaustive search versus Optimiser.solve", function()
	local ns = helper.loadAddon()
	local Opt = ns.Optimiser
	-- Pending is raised inside a test: a describe-level pending() makes busted's JSON output fail to encode.
	local function pendingTest(name, why)
		it(name, function()
			pending(why)
		end)
	end
	if type(Opt) ~= "table" or type(Opt.solve) ~= "function" then
		local why = "ns.Optimiser.solve is not implemented yet (placeholder)"
		pendingTest("#optimiser random instances against Optimiser.solve", why)
		pendingTest("#optimiser hand-made fixtures against Optimiser.solve", why)
		return
	end

	for i, seed in ipairs(RI.seeds()) do
		it("#optimiser random instance " .. i .. " seed " .. seed, function()
			local p = RI.generate(seed)
			compare(Opt, "seed " .. seed .. " (RI.generate(" .. seed .. ") in tests/lua/optimiser/random_instances.lua)", p)
		end)
	end

	local files = listDir(FIXTURE_DIR)
	if #files == 0 then
		pendingTest("#optimiser hand-made fixtures against Optimiser.solve", FIXTURE_DIR .. "/ has no .json or .lua instance")
	end
	for _, name in ipairs(files) do
		-- index.lua is the list of instance names (see its header), not an instance.
		if name ~= "index.lua" then
		it("#optimiser fixture " .. name, function()
			local path = FIXTURE_DIR .. "/" .. name
			local raw
			if name:match("%.lua$") then
				raw = dofile(path)
			else
				raw = helper.readJson(ns, path)
			end
			assert.is_table(raw, path .. " is not a table")
			local p, expect, title = normaliseFixture(raw)
			local approx = (p.epsilon or 0) > 0 or p.maxLabels ~= nil
			compare(Opt, "fixture " .. path .. (title and (" (" .. tostring(title) .. ")") or ""), p,
				{ approx = approx, expect = expect, budgetPending = true })
			-- The same instance under the other objective (the fixture's expect belongs to its own objective).
			p.objective = (p.objective == "crafts") and "gold" or "crafts"
			compare(Opt, "fixture " .. path .. " under " .. p.objective, p, { approx = approx, budgetPending = true })
		end)
		end
	end
end)
