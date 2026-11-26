-- Exhaustive search over the policy space of docs/optimiser-model.md (unit X, the independent checker).
--
-- Written from the model page alone. It enumerates every plan: at every visited skill value every allowed
-- recipe and every subset of learnable makers. Each plan is evaluated with this file's own step rules and its
-- own unit(I) (derivation trees, no item twice on a root-to-leaf path). Suffixes are memoised on the full
-- state (skill, learned set, exact inventory), which is exact because the cost of a suffix depends only on
-- that state. No dominance, no bounds, no pruning.
--
--   local X = require("tests.lua.optimiser.exhaustive")
--   local r = X.search(problem [, { maxNodes = n }])
--   -- r = { feasible, objective, gold, crafts, plan = { { skill, recipe, makers = { ids } }, ... }, nodes }
--   local e = X.evaluate(problem, plan)   -- same totals for a given plan, or { feasible = false, reason }
--
-- Plain LuaJIT; no addon sandbox. Raises on a malformed problem and when maxNodes is exceeded
-- (error object { code = "budget" }).

local X = {}

local INF = math.huge
X.CRAFT_WEIGHT = 1e9
X.DEFAULT_MAX_NODES = 2000000

local EMPTY = {}

local function isInteger(x)
	return type(x) == "number" and x == math.floor(x) and math.abs(x) < 2 ^ 53
end

-- Problem preparation -------------------------------------------------------------------------------

local function prepare(problem)
	assert(type(problem) == "table", "problem must be a table")
	assert(isInteger(problem.from) and isInteger(problem.to) and problem.to > problem.from, "from/to")
	assert(problem.objective == "gold" or problem.objective == "crafts", "objective must be gold or crafts")
	assert(type(problem.chance) == "function", "chance must be a function")

	local P = {
		from = problem.from,
		to = problem.to,
		objective = problem.objective,
		weight = problem.objective == "crafts" and X.CRAFT_WEIGHT or 0,
		price = problem.price or EMPTY,
		vendor = problem.vendor or EMPTY,
		forced = problem.forced or EMPTY,
		chance = problem.chance,
		recipes = {},
		byId = {},
		producers = {}, -- item -> recipes whose output is that item, ids ascending
		tracked = {}, -- item -> true when it is a reagent of some recipe
		trackedList = {},
	}
	for i, r in ipairs(problem.recipes or EMPTY) do
		assert(isInteger(r.id), "recipe id must be an integer")
		assert(P.byId[r.id] == nil, "duplicate recipe id " .. tostring(r.id))
		assert(isInteger(r.skillUps) and r.skillUps >= 1, "skillUps must be an integer >= 1")
		assert(type(r.learnAt) == "number", "learnAt")
		P.recipes[i] = r
		P.byId[r.id] = r
	end
	table.sort(P.recipes, function(a, b)
		return a.id < b.id
	end)
	for _, r in ipairs(P.recipes) do
		for _, rg in ipairs(r.reagents or EMPTY) do
			if not P.tracked[rg.item] then
				P.tracked[rg.item] = true
				P.trackedList[#P.trackedList + 1] = rg.item
			end
		end
		if r.output then
			local list = P.producers[r.output.item]
			if not list then
				list = {}
				P.producers[r.output.item] = list
			end
			list[#list + 1] = r
		end
	end
	table.sort(P.trackedList)
	return P
end

-- unit(I) -------------------------------------------------------------------------------------------

-- Lexicographic (objective units, then crafts): the min in unit() is in objective units; equal values
-- prefer fewer crafts (so buying wins a tie with making).
local function lessOC(o1, c1, o2, c2)
	if o1 ~= o2 then
		return o1 < o2
	end
	return c1 < c2
end

-- Minimum over derivation trees rooted at `item`: every leaf bought, every inner node a learned recipe, no
-- item twice on a root-to-leaf path. Returns objective, gold, crafts per unit (all INF when no tree exists).
-- Plain recursion over the stack; nothing is cached, so no context-dependent value is ever reused.
local function unit(P, learned, item, stack)
	if stack[item] then
		return INF, INF, INF
	end
	local bestO, bestG, bestC = INF, INF, INF
	local price = P.price[item]
	if price ~= nil then
		bestO, bestG, bestC = price, price, 0
	end
	local producers = P.producers[item]
	if producers then
		stack[item] = true
		for _, m in ipairs(producers) do
			if learned[m.id] then
				local g, c, ok = 0, 1, true -- per craft: one craft, plus the reagents
				for _, rg in ipairs(m.reagents or EMPTY) do
					if rg.qty ~= 0 then
						local o, ug, uc = unit(P, learned, rg.item, stack)
						if o == INF then
							ok = false
							break
						end
						g = g + rg.qty * ug
						c = c + rg.qty * uc
					end
				end
				if ok then
					local qty = m.output.qty
					local gu, cu = g / qty, c / qty
					local ou = gu + P.weight * cu
					if lessOC(ou, cu, bestO, bestC) then
						bestO, bestG, bestC = ou, gu, cu
					end
				end
			end
		end
		stack[item] = nil
	end
	return bestO, bestG, bestC
end

X.unit = function(problem, learnedIds, item)
	local P = prepare(problem)
	local learned = {}
	for _, id in ipairs(learnedIds) do
		learned[id] = true
	end
	return unit(P, learned, item, {})
end

-- One step -------------------------------------------------------------------------------------------

local function allowed(P, r, s)
	if r.learnAt > s then
		return false
	end
	local f = P.forced[s]
	if f ~= nil and f ~= r.id then
		return false
	end
	local p = P.chance(r, s)
	return type(p) == "number" and p > 0
end

-- Recipes that are makers for r: output needed by r's reagents, directly or through other makers
-- (closure over every recipe of the problem). Returns ids of those learnable now (learnAt <= s, not in
-- `learned`), ascending.
local function learnableMakers(P, r, s, learned)
	local needed, isMaker, queue = {}, {}, {}
	for _, rg in ipairs(r.reagents or EMPTY) do
		if not needed[rg.item] then
			needed[rg.item] = true
			queue[#queue + 1] = rg.item
		end
	end
	local qi = 1
	while qi <= #queue do
		local item = queue[qi]
		qi = qi + 1
		for _, m in ipairs(P.producers[item] or EMPTY) do
			if not isMaker[m.id] then
				isMaker[m.id] = true
				for _, rg in ipairs(m.reagents or EMPTY) do
					if not needed[rg.item] then
						needed[rg.item] = true
						queue[#queue + 1] = rg.item
					end
				end
			end
		end
	end
	local out = {}
	for _, m in ipairs(P.recipes) do
		if isMaker[m.id] and m.learnAt <= s and not learned[m.id] then
			out[#out + 1] = m.id
		end
	end
	return out
end

-- Applies the step rules. state = { skill, learned = set, inv = map }. Returns the new state, gold, crafts
-- and the quantity taken from inventory; or nil, reason when the step cannot be taken.
local function applyStep(P, state, r, makers)
	local s = state.skill
	if not allowed(P, r, s) then
		return nil, "recipe " .. tostring(r.id) .. " not allowed at " .. s
	end
	local learned = {}
	for id in pairs(state.learned) do
		learned[id] = true
	end
	local gold, crafts, fromInventory = 0, 0, 0
	-- 1. Learn.
	if not learned[r.id] then
		gold = gold + (r.learnCost or 0)
		learned[r.id] = true
	end
	if #makers > 0 then
		local legal = {}
		for _, id in ipairs(learnableMakers(P, r, s, learned)) do
			legal[id] = true
		end
		for _, id in ipairs(makers) do
			if not legal[id] then
				return nil, "maker " .. tostring(id) .. " not learnable with recipe " .. r.id .. " at " .. s
			end
			gold = gold + (P.byId[id].learnCost or 0)
			learned[id] = true
		end
	end
	-- 2. Crafts.
	local n = 1 / P.chance(r, s)
	crafts = crafts + n
	-- 3. Reagents.
	local inv = {}
	for k, v in pairs(state.inv) do
		inv[k] = v
	end
	for _, rg in ipairs(r.reagents or EMPTY) do
		local I = rg.item
		local need = n * rg.qty
		local altO, altG, altC = unit(P, learned, I, {})
		local v = P.vendor[I] or 0
		local use = 0
		if v <= altO then
			use = math.min(inv[I] or 0, need)
			if use > 0 then
				inv[I] = inv[I] - use
				if inv[I] == 0 then
					inv[I] = nil
				end
				gold = gold + use * v
				fromInventory = fromInventory + use
			else
				use = 0
			end
		end
		local rest = need - use
		if rest > 0 then
			if altO == INF then
				return nil, "item " .. tostring(I) .. " cannot be obtained for recipe " .. r.id .. " at " .. s
			end
			gold = gold + rest * altG
			crafts = crafts + rest * altC
		end
	end
	-- 4. Output.
	if r.output then
		local item = r.output.item
		local made = n * r.output.qty
		gold = gold - made * (P.vendor[item] or 0)
		if P.tracked[item] and made ~= 0 then
			inv[item] = (inv[item] or 0) + made
		end
	end
	-- 5. Skill.
	local nextState = { skill = math.min(s + r.skillUps, P.to), learned = learned, inv = inv }
	return nextState, gold, crafts, fromInventory
end

local function initialState(P)
	local learned = {}
	for _, r in ipairs(P.recipes) do
		if r.known then
			learned[r.id] = true
		end
	end
	return { skill = P.from, learned = learned, inv = {} }
end

local function stateKey(P, st)
	local parts = { tostring(st.skill), "|" }
	for _, r in ipairs(P.recipes) do
		if st.learned[r.id] then
			parts[#parts + 1] = tostring(r.id)
			parts[#parts + 1] = ","
		end
	end
	parts[#parts + 1] = "|"
	for _, I in ipairs(P.trackedList) do
		local q = st.inv[I]
		if q and q ~= 0 then
			parts[#parts + 1] = tostring(I) .. "=" .. string.format("%.17g", q) .. ","
		end
	end
	return table.concat(parts)
end

-- Plan comparison -------------------------------------------------------------------------------------

-- Steps are compared as (skill, recipe id, sorted maker ids); sequences lexicographically.
local function cmpIds(a, b)
	for i = 1, math.max(#a, #b) do
		if a[i] == nil then
			return -1
		elseif b[i] == nil then
			return 1
		elseif a[i] ~= b[i] then
			return a[i] < b[i] and -1 or 1
		end
	end
	return 0
end

local function cmpStep(a, b)
	if a.skill ~= b.skill then
		return a.skill < b.skill and -1 or 1
	end
	if a.recipe ~= b.recipe then
		return a.recipe < b.recipe and -1 or 1
	end
	return cmpIds(a.makers, b.makers)
end

-- Suffixes are linked lists { step, rest }.
local function cmpSeq(a, b)
	while a and b do
		local c = cmpStep(a.step, b.step)
		if c ~= 0 then
			return c
		end
		a, b = a.rest, b.rest
	end
	if a then
		return 1
	elseif b then
		return -1
	end
	return 0
end

-- Between plans with equal J prefer fewer expected crafts, then the lexicographically smaller sequence.
local function better(a, b)
	if not b then
		return true
	end
	if a.J ~= b.J then
		return a.J < b.J
	end
	if a.crafts ~= b.crafts then
		return a.crafts < b.crafts
	end
	return cmpSeq(a.seq, b.seq) < 0
end

-- Subsets of a sorted id list, each sorted ascending.
local function subsets(ids)
	local out = { {} }
	for _, id in ipairs(ids) do
		local count = #out
		for i = 1, count do
			local s = {}
			for k, v in ipairs(out[i]) do
				s[k] = v
			end
			s[#s + 1] = id
			out[#out + 1] = s
		end
	end
	return out
end

-- Search -------------------------------------------------------------------------------------------

local function toResult(best, nodes)
	if not best then
		return { feasible = false, nodes = nodes }
	end
	local plan = {}
	local seq = best.seq
	while seq do
		plan[#plan + 1] = seq.step
		seq = seq.rest
	end
	return {
		feasible = true,
		objective = best.J,
		gold = best.gold,
		crafts = best.crafts,
		plan = plan,
		nodes = nodes,
	}
end

function X.search(problem, opts)
	opts = opts or {}
	local P = prepare(problem)
	local maxNodes = opts.maxNodes or X.DEFAULT_MAX_NODES
	local memo = {}
	local nodes = 0

	local function solveFrom(st)
		if st.skill >= P.to then
			return { J = 0, gold = 0, crafts = 0, seq = nil }
		end
		local key = stateKey(P, st)
		local cached = memo[key]
		if cached ~= nil then
			return cached
		end
		local best = false
		for _, r in ipairs(P.recipes) do
			if allowed(P, r, st.skill) then
				local after = {}
				for id in pairs(st.learned) do
					after[id] = true
				end
				after[r.id] = true
				for _, makers in ipairs(subsets(learnableMakers(P, r, st.skill, after))) do
					nodes = nodes + 1
					if nodes > maxNodes then
						error({ code = "budget", message = "exhaustive search exceeded " .. maxNodes .. " steps" })
					end
					local nextSt, g, c = applyStep(P, st, r, makers)
					if nextSt then
						local sub = solveFrom(nextSt)
						if sub then
							local cand = {
								J = (g + P.weight * c) + sub.J,
								gold = g + sub.gold,
								crafts = c + sub.crafts,
								seq = { step = { skill = st.skill, recipe = r.id, makers = makers }, rest = sub.seq },
							}
							if better(cand, best or nil) then
								best = cand
							end
						end
					end
				end
			end
		end
		memo[key] = best
		return best
	end

	return toResult(solveFrom(initialState(P)), nodes)
end

-- Evaluate a given plan with the same step rules: { feasible, objective, gold, crafts, fromInventory,
-- makersLearned } or { feasible = false, reason }.
function X.evaluate(problem, plan)
	local P = prepare(problem)
	local st = initialState(P)
	local J, gold, crafts, fromInventory, makers = 0, 0, 0, 0, 0
	for i, step in ipairs(plan) do
		if st.skill >= P.to then
			return { feasible = false, reason = "step " .. i .. " after reaching the target" }
		end
		if step.skill ~= st.skill then
			local why = "step " .. i .. " at skill " .. tostring(step.skill) .. ", expected " .. st.skill
			return { feasible = false, reason = why }
		end
		local r = P.byId[step.recipe]
		if not r then
			return { feasible = false, reason = "unknown recipe " .. tostring(step.recipe) }
		end
		local nextSt, g, c, used = applyStep(P, st, r, step.makers or EMPTY)
		if not nextSt then
			return { feasible = false, reason = g }
		end
		fromInventory = fromInventory + used
		makers = makers + #(step.makers or EMPTY)
		J = J + (g + P.weight * c)
		gold = gold + g
		crafts = crafts + c
		st = nextSt
	end
	if st.skill < P.to then
		return { feasible = false, reason = "plan ends at skill " .. st.skill }
	end
	return {
		feasible = true,
		objective = J,
		gold = gold,
		crafts = crafts,
		fromInventory = fromInventory, -- statistics for coverage checks
		makersLearned = makers,
	}
end

return X
