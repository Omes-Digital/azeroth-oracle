local _, ns = ...
ns.Optimiser = ns.Optimiser or {}
local Optimiser = ns.Optimiser
local Util = ns.Util

-- The profession optimiser: pure mathematics over a `problem` table, as docs/optimiser-model.md defines it.
--
--   Optimiser.solve(problem)                      -> result | nil, err   (forward label-setting DP)
--   Optimiser.evaluate(problem, plan)             -> result | nil, err   (the step rules over a given plan)
--   Optimiser.simulate(problem, plan, runs, seed) -> percentiles | nil, err
--
-- A plan is an array of { skill = s, recipe = id, makers = { id, ... } }; `learnedNow` is accepted in place of
-- `makers` so a result's `steps` can be evaluated directly. All money is copper. Under objective "crafts" every
-- value compared is `copper + CRAFT_WEIGHT * crafts` (model page, "Objective").
--
-- Yielding (contracts 2.1): `problem.checkpoint` is called from plain Lua loops only, never under pcall, inside a
-- table.sort comparator or a string.gsub callback. It is called often enough that no stretch of work between two
-- calls is long (tests/lua/optimiser/checkpoint_spec.lua bounds it in VM instructions); with a checkpoint, labels
-- are sorted by a merge sort that calls it (sortLabels). The result never depends on whether it is set.
--
-- Readings of the model page this file commits to:
-- * Makers of a step recipe r: every other recipe whose output is reachable from r's reagents through any recipe
--   of the problem, learned or not, with learnAt <= s and not yet learned (evaluate accepts exactly these). solve
--   enumerates the subsets of those whose output is reachable through recipes that can be learned after the step;
--   the others cannot change the step and learning them later costs the same.
-- * Steps: `crafts` is the step recipe's expected crafts n, `offPlanCrafts` the crafts of making reagents, `cost`
--   copper including learn costs, `objective` the step in objective units, `learnedNow` sorted ids including r
--   when it is learned at the step. The result's crafts and gold include off-plan crafts.
-- * Dominance is applied in label order (J, crafts, step sequence): a label is dropped when a kept label before it
--   dominates it. The tie-break of the page decides between labels; it is not a global search over tied plans.
-- * exact is false whenever epsilon > 0, when a label cap dropped a label that dominance would have kept, or when
--   the work budget (problem.maxWork, an optional field beyond the page) stopped the search, unless the plan
--   found meets the lower bound. Extra result fields: budgetExhausted, labelsCreated, work.
-- * Exact reductions beyond the page's rule: learned recipes that can never be used again (no allowed skill left,
--   not a producer of a reagent) are forgotten, stock above the most later steps can take (P.useCap) is cut, and
--   labels are pruned against the best plan found so far with a valid bound on the remaining cost (boundTables
--   has the proof). Without maxLabels the solver searches greedily first (cap 1), then under INCUMBENT_CAP, then
--   uncapped; see Optimiser.solve.
-- * lowerBound: the largest of the page's sum of b(v) (a reagent no usable recipe outputs priced at unitAll: it
--   can never come from inventory), the bounds of boundTables at `from`, and, after the budget stopped an
--   uncapped search, the bound over the labels not yet expanded. Infinite when some skill value cannot be
--   covered. With exact = true it is clamped to the objective.
-- * Infeasible: feasible = false, objective = gold = crafts = math.huge, no steps. A forced id that names no usable
--   recipe leaves nothing allowed at that skill value.
-- * Bad input: bad_problem also for negative prices, vendor values or learn costs, reagent or output qty <= 0, a
--   duplicate id, and a chance outside [0, 1]. evaluate and simulate return bad_plan for an invalid plan.
--
-- Cost: exact search keeps every label the page's rule does not dominate. On long lines with a stockpilable
-- intermediate and chances below 1 that is thousands of labels per skill value (tests/lua/optimiser/
-- performance_spec.lua has the measurements); incumbent pruning removes many of them, `maxWork` bounds the
-- total and `maxLabels` the labels per skill value.

local floor, huge = math.floor, math.huge
local format, concat, sort = string.format, table.concat, table.sort

local INF = huge
local CRAFT_WEIGHT = 1e9
Optimiser.CRAFT_WEIGHT = CRAFT_WEIGHT

local EMPTY = {}

-- Ids order: numbers ascending, then strings bytewise (Util.sortedKeys order).
local function idLess(a, b)
	local ta, tb = type(a), type(b)
	if ta == "number" then
		if tb == "number" then
			return a < b
		end
		return true
	end
	if tb == "number" then
		return false
	end
	return Util.bytesLess(a, b)
end

local function finite(x)
	return type(x) == "number" and x == x and x > -INF and x < INF
end

local function isInt(x)
	return finite(x) and x == floor(x)
end

local function isId(x)
	return finite(x) or type(x) == "string"
end

local function bad(message, path)
	return nil, { code = "bad_problem", message = message, path = path }
end

local function badPlan(message, path)
	return nil, { code = "bad_plan", message = message, path = path }
end

local function idText(id)
	return type(id) == "string" and id or format("%.17g", id)
end

------------------------------------------------------------------------------------------------------------------
-- Problem preparation
------------------------------------------------------------------------------------------------------------------

local function moneyTable(t, name)
	local out = {}
	if t == nil then
		return out
	end
	if type(t) ~= "table" then
		return bad(name .. " must be a table", name)
	end
	local keys = Util.sortedKeys(t)
	for i = 1, #keys do
		local k = keys[i]
		local v = t[k]
		if not finite(v) or v < 0 then
			return bad(name .. " values must be finite numbers >= 0", name .. "[" .. idText(k) .. "]")
		end
		out[k] = v
	end
	return out
end

local function readRecipe(rec, path)
	if type(rec) ~= "table" then
		return bad("recipe must be a table", path)
	end
	if not isId(rec.id) then
		return bad("recipe id must be a number or a string", path .. ".id")
	end
	if not finite(rec.learnAt) then
		return bad("learnAt must be a number", path .. ".learnAt")
	end
	if not isInt(rec.skillUps) or rec.skillUps < 1 then
		return bad("skillUps must be an integer >= 1", path .. ".skillUps")
	end
	local lc = rec.learnCost
	if lc == nil then
		lc = 0
	end
	if not finite(lc) or lc < 0 then
		return bad("learnCost must be a finite number >= 0", path .. ".learnCost")
	end
	if rec.known ~= nil and type(rec.known) ~= "boolean" then
		return bad("known must be a boolean", path .. ".known")
	end
	local reagents = {}
	if rec.reagents ~= nil then
		if type(rec.reagents) ~= "table" then
			return bad("reagents must be an array", path .. ".reagents")
		end
		for j = 1, #rec.reagents do
			local rg = rec.reagents[j]
			local rp = path .. ".reagents[" .. j .. "]"
			if type(rg) ~= "table" or not isId(rg.item) then
				return bad("reagent needs an item id", rp)
			end
			if not finite(rg.qty) or rg.qty <= 0 then
				return bad("reagent qty must be a finite number > 0", rp .. ".qty")
			end
			reagents[j] = { item = rg.item, qty = rg.qty }
		end
	end
	local out, outQty
	if rec.output ~= nil then
		local o = rec.output
		if type(o) ~= "table" or not isId(o.item) then
			return bad("output needs an item id", path .. ".output")
		end
		if not finite(o.qty) or o.qty <= 0 then
			return bad("output qty must be a finite number > 0", path .. ".output.qty")
		end
		out, outQty = o.item, o.qty
	end
	return {
		id = rec.id,
		learnAt = rec.learnAt,
		k = rec.skillUps,
		lc = lc,
		known = rec.known == true,
		reagents = reagents,
		out = out,
		outQty = outQty,
		src = rec,
	}
end

-- Strongly connected components of the item graph over every recipe (item -> reagents of its producers).
-- Items in a component with a cycle get a component number; acyclic items get none.
local function components(P, items)
	local index, low, onStack, stack = {}, {}, {}, {}
	local counter, ncomp = 0, 0
	local scc = {}
	local function strong(v)
		counter = counter + 1
		index[v], low[v] = counter, counter
		stack[#stack + 1] = v
		onStack[v] = true
		local selfLoop = false
		local prods = P.producers[v]
		if prods then
			for i = 1, #prods do
				local rg = P.recipes[prods[i]].reagents
				for j = 1, #rg do
					local w = rg[j].item
					if w == v then
						selfLoop = true
					end
					if index[w] == nil then
						strong(w)
						if low[w] < low[v] then
							low[v] = low[w]
						end
					elseif onStack[w] and index[w] < low[v] then
						low[v] = index[w]
					end
				end
			end
		end
		if low[v] == index[v] then
			local members = {}
			repeat
				local w = stack[#stack]
				stack[#stack] = nil
				onStack[w] = nil
				members[#members + 1] = w
			until w == v
			if #members > 1 or selfLoop then
				ncomp = ncomp + 1
				for i = 1, #members do
					scc[members[i]] = ncomp
				end
			end
		end
	end
	for i = 1, #items do
		if index[items[i]] == nil then
			strong(items[i])
		end
	end
	return scc
end

local function prepare(problem)
	if type(problem) ~= "table" then
		return bad("problem must be a table")
	end
	local from, to = problem.from, problem.to
	if not isInt(from) then
		return bad("from must be an integer", "from")
	end
	if not isInt(to) or to <= from then
		return bad("to must be an integer greater than from", "to")
	end
	local objective = problem.objective
	if objective == nil then
		objective = "gold"
	end
	if objective ~= "gold" and objective ~= "crafts" then
		return bad('objective must be "gold" or "crafts"', "objective")
	end
	if type(problem.chance) ~= "function" then
		return bad("chance must be a function", "chance")
	end
	local eps = problem.epsilon
	if eps == nil then
		eps = 0
	end
	if not finite(eps) or eps < 0 then
		return bad("epsilon must be a finite number >= 0", "epsilon")
	end
	local maxLabels = problem.maxLabels
	if maxLabels ~= nil and (not isInt(maxLabels) or maxLabels < 1) then
		return bad("maxLabels must be an integer >= 1", "maxLabels")
	end
	local cp = problem.checkpoint
	if cp ~= nil and type(cp) ~= "function" then
		return bad("checkpoint must be a function", "checkpoint")
	end
	if problem.forced ~= nil and type(problem.forced) ~= "table" then
		return bad("forced must be a table", "forced")
	end
	if type(problem.recipes) ~= "table" then
		return bad("recipes must be an array", "recipes")
	end
	local price, perr = moneyTable(problem.price, "price")
	if not price then
		return nil, perr
	end
	local vendor, verr = moneyTable(problem.vendor, "vendor")
	if not vendor then
		return nil, verr
	end

	local recipes, seen = {}, {}
	for i = 1, #problem.recipes do
		if cp and i % 64 == 0 then
			cp()
		end
		local R, err = readRecipe(problem.recipes[i], "recipes[" .. i .. "]")
		if not R then
			return nil, err
		end
		if seen[R.id] then
			return bad("duplicate recipe id " .. idText(R.id), "recipes[" .. i .. "].id")
		end
		seen[R.id] = true
		recipes[#recipes + 1] = R
	end
	if cp then
		cp()
	end
	sort(recipes, function(a, b)
		return idLess(a.id, b.id)
	end)
	if cp then
		cp()
	end

	local P = {
		from = from,
		to = to,
		objective = objective,
		W = objective == "crafts" and CRAFT_WEIGHT or 0,
		eps = eps,
		maxLabels = maxLabels,
		checkpoint = cp,
		price = price,
		vendor = vendor,
		recipes = recipes,
		byId = {},
		tracked = {},
		producers = {},
		isProducer = {},
		chance = {},
		allowed = {},
		lastUse = {},
		makerCands = {},
		makerSet = {},
		producedOnPlan = {},
	}
	local nr = #recipes
	for i = 1, nr do
		P.byId[recipes[i].id] = i
		local rg = recipes[i].reagents
		for j = 1, #rg do
			P.tracked[rg[j].item] = true
		end
	end
	for i = 1, nr do
		local out = recipes[i].out
		if out ~= nil and P.tracked[out] then
			local list = P.producers[out]
			if not list then
				list = {}
				P.producers[out] = list
			end
			list[#list + 1] = i
			P.isProducer[i] = true
		end
	end

	-- Chances, validated once; only p > 0 is stored.
	local chance = problem.chance
	for i = 1, nr do
		if cp then
			cp()
		end
		local R = recipes[i]
		local row = {}
		P.chance[i] = row
		local first = from
		if R.learnAt > first then
			first = math.ceil(R.learnAt)
		end
		for s = first, to - 1 do
			local p = chance(R.src, s)
			if type(p) ~= "number" or not (p >= 0 and p <= 1) then
				return bad("chance must return a number in [0, 1] (recipe " .. idText(R.id) .. ", skill " .. s .. ")",
					"chance")
			end
			if p > 0 then
				if 1 / p == INF then
					return bad("chance is too small to invert (recipe " .. idText(R.id) .. ")", "chance")
				end
				row[s] = p
			end
		end
	end

	-- Allowed recipes per skill value, forced respected; ids ascending.
	local forced = {}
	if problem.forced then
		local keys = Util.sortedKeys(problem.forced)
		for i = 1, #keys do
			local s = keys[i]
			if isInt(s) then
				forced[s] = problem.forced[s]
			end
		end
	end
	P.forced = forced
	for i = 1, nr do
		P.lastUse[i] = -INF
	end
	for s = from, to - 1 do
		if cp then
			cp()
		end
		local list = {}
		local f = forced[s]
		if f ~= nil then
			local i = P.byId[f]
			if i and P.chance[i][s] then
				list[1] = i
			end
		else
			for i = 1, nr do
				if P.chance[i][s] then
					list[#list + 1] = i
				end
			end
		end
		for j = 1, #list do
			P.lastUse[list[j]] = s
		end
		P.allowed[s] = list
	end
	for i = 1, nr do
		if P.lastUse[i] >= from and recipes[i].out ~= nil then
			P.producedOnPlan[recipes[i].out] = true
		end
	end

	-- useCap[I][s]: the most of I that steps from skill s on can take from inventory (the sum over skill values
	-- v >= s of the largest need of I by a recipe allowed at v). Inventory above it can never be used.
	local useCap = {}
	for s = to, from, -1 do
		if cp then
			cp()
		end
		local need = {}
		if s < to then
			local list = P.allowed[s]
			for j = 1, #list do
				local R = recipes[list[j]]
				local n = 1 / P.chance[list[j]][s]
				local per = {}
				for b = 1, #R.reagents do
					local it = R.reagents[b].item
					per[it] = (per[it] or 0) + n * R.reagents[b].qty
				end
				for it, q in pairs(per) do
					if q > (need[it] or 0) then
						need[it] = q
					end
				end
			end
		end
		for it in pairs(P.tracked) do
			local row = useCap[it]
			if not row then
				row = {}
				useCap[it] = row
			end
			row[s] = (s < to and row[s + 1] or 0) + (need[it] or 0)
		end
	end
	P.useCap = useCap

	-- Maker candidates: recipes whose output is needed by the reagents, directly or through any other recipe.
	for i = 1, nr do
		if cp then
			cp()
		end
		local need, queue = {}, {}
		local rg = recipes[i].reagents
		for j = 1, #rg do
			if not need[rg[j].item] then
				need[rg[j].item] = true
				queue[#queue + 1] = rg[j].item
			end
		end
		local qi = 1
		while qi <= #queue do
			local prods = P.producers[queue[qi]]
			qi = qi + 1
			if prods then
				for a = 1, #prods do
					local mrg = recipes[prods[a]].reagents
					for b = 1, #mrg do
						local it = mrg[b].item
						if not need[it] then
							need[it] = true
							queue[#queue + 1] = it
						end
					end
				end
			end
		end
		local cands, set = {}, {}
		for m = 1, nr do
			if m ~= i and P.isProducer[m] and need[recipes[m].out] then
				cands[#cands + 1] = m
				set[m] = true
			end
		end
		P.makerCands[i] = cands
		P.makerSet[i] = set
	end

	local items = Util.sortedKeys(P.tracked)
	if cp then
		cp()
	end
	P.scc = components(P, items)
	if cp then
		cp()
	end
	return P
end

------------------------------------------------------------------------------------------------------------------
-- Learned sets and unit costs
------------------------------------------------------------------------------------------------------------------

local function newState(P)
	return { P = P, ls = {}, units = {}, pairs = {}, capDropped = false }
end

-- Interns a learned set given as a sorted array of recipe indices.
local function internLS(S, list)
	local key = concat(list, ",")
	local LS = S.ls[key]
	if LS then
		return LS
	end
	local P = S.P
	local set, prod, prodSet = {}, {}, {}
	for i = 1, #list do
		local m = list[i]
		set[m] = true
		if P.isProducer[m] then
			prod[#prod + 1] = m
			prodSet[m] = true
		end
	end
	local pkey = concat(prod, ",")
	local U = S.units[pkey]
	if not U then
		U = { P = P, W = P.W, learned = prodSet, cache = {}, ccache = {} }
		S.units[pkey] = U
	end
	LS = { key = key, list = list, set = set, U = U, ext = {}, ext1 = {}, proj = {}, mk = {} }
	S.ls[key] = LS
	return LS
end

local function numLess(a, b)
	return a < b
end

local function extendLS(S, LS, adds)
	if #adds == 0 then
		return LS
	end
	if #adds > 1 then
		sort(adds, numLess)
	end
	local akey = concat(adds, ",")
	local got = LS.ext[akey]
	if got then
		return got
	end
	local list = {}
	for i = 1, #LS.list do
		list[i] = LS.list[i]
	end
	for i = 1, #adds do
		if not LS.set[adds[i]] then
			list[#list + 1] = adds[i]
		end
	end
	sort(list, numLess)
	got = internLS(S, list)
	LS.ext[akey] = got
	return got
end

-- Drops recipes that can never matter again from skill s on: not a producer of a reagent and never allowed at a
-- skill >= s. Such a recipe is never used, never a maker and never an off-plan producer, so labels that differ
-- only in it have the same continuations.
local function projectLS(S, LS, s)
	local got = LS.proj[s]
	if got then
		return got
	end
	local P = S.P
	local list, dropped = {}, false
	for i = 1, #LS.list do
		local m = LS.list[i]
		if P.isProducer[m] or P.lastUse[m] >= s then
			list[#list + 1] = m
		else
			dropped = true
		end
	end
	got = dropped and internLS(S, list) or LS
	LS.proj[s] = got
	return got
end

-- unit(X) in the context of `path` (items being resolved above X): the cheapest derivation tree rooted at X whose
-- leaves are bought and whose inner nodes are learned recipes, with no item twice on a root-to-leaf path. Values
-- are compared as (objective units, crafts). Returns obj, copper, crafts, via (0 = buy, recipe index, nil = none).
--
-- Caching: the value of X depends only on the ancestors in X's own strongly connected component (any ancestor X
-- can reach is in it), and those are a suffix of the path. Acyclic items are cached once; cyclic items are cached
-- per set of same-component ancestors. A cut value is therefore never reused in a context it does not belong to.
local resolve
resolve = function(U, X, path, onPath, n)
	local P = U.P
	local comp = P.scc[X]
	local key
	if comp ~= nil and n > 0 and P.scc[path[n]] == comp then
		local anc, i = {}, n
		while i >= 1 and P.scc[path[i]] == comp do
			anc[#anc + 1] = path[i]
			i = i - 1
		end
		sort(anc, idLess)
		for j = 1, #anc do
			anc[j] = idText(anc[j])
		end
		key = idText(X) .. "\0" .. concat(anc, "\0")
		local c = U.ccache[key]
		if c then
			return c[1], c[2], c[3], c[4]
		end
	else
		local c = U.cache[X]
		if c then
			return c[1], c[2], c[3], c[4]
		end
	end

	local W = U.W
	local bo, bc, bk, bv = INF, INF, INF, nil
	local p = P.price[X]
	if p then
		bo, bc, bk, bv = p, p, 0, 0
	end
	local prods = P.producers[X]
	if prods then
		local n1 = n + 1
		path[n1] = X
		onPath[X] = true
		for a = 1, #prods do
			local m = prods[a]
			if U.learned[m] then
				local R = P.recipes[m]
				local rg = R.reagents
				local sc, sk, ok = 0, 0, true
				for b = 1, #rg do
					local J = rg[b].item
					if onPath[J] then
						ok = false
						break
					end
					local o, c, k = resolve(U, J, path, onPath, n1)
					if o == INF then
						ok = false
						break
					end
					sc = sc + rg[b].qty * c
					sk = sk + rg[b].qty * k
				end
				if ok then
					local vc = sc / R.outQty
					local vk = (1 + sk) / R.outQty
					local vo = vc + W * vk
					if vo < bo or (vo == bo and vk < bk) then
						bo, bc, bk, bv = vo, vc, vk, m
					end
				end
			end
		end
		path[n1] = nil
		onPath[X] = nil
	end
	local entry = { bo, bc, bk, bv }
	if key then
		U.ccache[key] = entry
	else
		U.cache[X] = entry
	end
	return bo, bc, bk, bv
end

local function unitOf(U, X)
	local c = U.cache[X]
	if c then
		return c[1], c[2], c[3], c[4]
	end
	return resolve(U, X, {}, {}, 0)
end

-- Leaf purchases of `qty` units of X obtained at unit(X): adds bought quantities per item into `buys`.
local function expand(U, X, qty, path, onPath, n, buys)
	local _, _, _, via = resolve(U, X, path, onPath, n)
	if via == nil then
		return
	end
	if via == 0 then
		buys[X] = (buys[X] or 0) + qty
		return
	end
	local R = U.P.recipes[via]
	local crafts = qty / R.outQty
	local n1 = n + 1
	path[n1] = X
	onPath[X] = true
	for b = 1, #R.reagents do
		expand(U, R.reagents[b].item, crafts * R.reagents[b].qty, path, onPath, n1, buys)
	end
	path[n1] = nil
	onPath[X] = nil
end

------------------------------------------------------------------------------------------------------------------
-- One step
------------------------------------------------------------------------------------------------------------------

local function copyInv(inv)
	local out = {}
	for k, v in pairs(inv) do
		out[k] = v
	end
	return out
end

local function invMeta(inv)
	local keys = {}
	for k in pairs(inv) do
		keys[#keys + 1] = k
	end
	if #keys == 0 then
		return EMPTY, ""
	end
	sort(keys, idLess)
	local parts = {}
	for i = 1, #keys do
		parts[i] = idText(keys[i]) .. "=" .. format("%.17g", inv[keys[i]])
	end
	return keys, concat(parts, ";")
end

-- Caps a label's inventory at what steps from skill s can still use (P.useCap). Every later step takes its
-- full need from a capped stock whenever it would from the real one, so costs are unchanged; labels whose stock
-- differs only above the cap merge. Returns the (possibly new) inventory and whether it changed.
local function capInv(P, inv, s)
	local out
	for item, q in pairs(inv) do
		local cap = P.useCap[item][s]
		if q > cap then
			out = out or copyInv(inv)
			if cap > 0 then
				out[item] = cap
			else
				out[item] = nil
			end
		end
	end
	if out then
		return out, true
	end
	return inv, false
end

local function idList(P, idxs)
	local out = {}
	for i = 1, #idxs do
		out[i] = P.recipes[idxs[i]].id
	end
	return out
end

-- The step rules of the model page at skill s with recipe ri and makers (sorted indices). `n` overrides the
-- expected crafts (simulation). Returns nil when a reagent cannot be obtained; otherwise
-- newLS, newInv, objective, copper, crafts, nextSkill, invChanged, detail.
local function runStep(S, s, LS, inv, ri, makers, wantDetail, n)
	local P = S.P
	local R = P.recipes[ri]
	local learnCost = 0
	local newRecipe = not LS.set[ri]
	local newLS = LS
	if #makers == 0 then
		if newRecipe then
			learnCost = R.lc
			newLS = LS.ext1[ri]
			if not newLS then
				newLS = extendLS(S, LS, { ri })
				LS.ext1[ri] = newLS
			end
		end
	else
		local adds = {}
		if newRecipe then
			learnCost = R.lc
			adds[1] = ri
		end
		for i = 1, #makers do
			learnCost = learnCost + P.recipes[makers[i]].lc
			adds[#adds + 1] = makers[i]
		end
		newLS = extendLS(S, LS, adds)
	end
	local U = newLS.U
	n = n or 1 / P.chance[ri][s]
	local gold, offPlan = learnCost, 0
	local newInv, owned = inv, false
	local supply, buys
	if wantDetail then
		supply, buys = {}, {}
	end
	local reagents = R.reagents
	for i = 1, #reagents do
		local rg = reagents[i]
		local item = rg.item
		local need = n * rg.qty
		local ao, ac, ak, via = unitOf(U, item)
		local v = P.vendor[item] or 0
		local use = 0
		if v <= ao then
			local have = newInv[item]
			if have then
				use = have < need and have or need
				if not owned then
					newInv = copyInv(newInv)
					owned = true
				end
				local left = have - use
				if left > 0 then
					newInv[item] = left
				else
					newInv[item] = nil
				end
			end
		end
		local rest = need - use
		if rest > 0 then
			if ao == INF then
				return nil
			end
			gold = gold + use * v + rest * ac
			offPlan = offPlan + rest * ak
		elseif use > 0 then
			gold = gold + use * v
		end
		if wantDetail then
			local made = 0
			if rest > 0 and via ~= 0 then
				made = rest
			end
			supply[#supply + 1] = {
				item = item,
				need = need,
				fromInventory = use,
				bought = (rest > 0 and via == 0) and rest or 0,
				made = made,
				unitCost = ao < INF and ac or nil,
				unitCrafts = ao < INF and ak or nil,
			}
			if rest > 0 then
				expand(U, item, rest, {}, {}, 0, buys)
			end
		end
	end
	local output
	if R.out ~= nil then
		local made = n * R.outQty
		local vv = P.vendor[R.out] or 0
		gold = gold - made * vv
		if P.tracked[R.out] then
			if not owned then
				newInv = copyInv(newInv)
				owned = true
			end
			newInv[R.out] = (newInv[R.out] or 0) + made
		end
		if wantDetail then
			output = { item = R.out, qty = made, credit = made * vv }
		end
	end
	local crafts = n + offPlan
	local obj = gold + P.W * crafts
	local nextSkill = s + R.k
	if nextSkill > P.to then
		nextSkill = P.to
	end
	local detail
	if wantDetail then
		local learned = {}
		if newRecipe then
			learned[1] = ri
		end
		for i = 1, #makers do
			learned[#learned + 1] = makers[i]
		end
		sort(learned, numLess)
		local purchases = {}
		local bk = {}
		for k in pairs(buys) do
			bk[#bk + 1] = k
		end
		sort(bk, idLess)
		for i = 1, #bk do
			purchases[i] = { item = bk[i], qty = buys[bk[i]] }
		end
		detail = {
			skill = s,
			recipe = R.id,
			crafts = n,
			offPlanCrafts = offPlan,
			cost = gold,
			objective = obj,
			learnCost = learnCost,
			learnedNow = idList(P, learned),
			makers = idList(P, makers),
			supply = supply,
			purchases = purchases,
			output = output,
		}
	end
	return newLS, newInv, obj, gold, crafts, nextSkill, owned, detail
end

------------------------------------------------------------------------------------------------------------------
-- Plans (evaluate, simulate)
------------------------------------------------------------------------------------------------------------------

local function initialLS(S)
	local list = {}
	local recipes = S.P.recipes
	for i = 1, #recipes do
		if recipes[i].known then
			list[#list + 1] = i
		end
	end
	return internLS(S, list)
end

-- Validates one plan step against the state; returns ri, makers (sorted indices) or nil, err.
local function readPlanStep(P, st, s, LS, path)
	if type(st) ~= "table" then
		return badPlan("step must be a table", path)
	end
	if st.skill ~= s then
		return badPlan("step skill " .. tostring(st.skill) .. " is not the current skill " .. s, path .. ".skill")
	end
	local ri = P.byId[st.recipe]
	if not ri then
		return badPlan("unknown recipe " .. tostring(st.recipe), path .. ".recipe")
	end
	local f = P.forced[s]
	if not P.chance[ri][s] or (f ~= nil and f ~= st.recipe) then
		return badPlan("recipe " .. tostring(st.recipe) .. " may not be used at skill " .. s, path .. ".recipe")
	end
	local ids = st.makers
	if ids == nil and type(st.learnedNow) == "table" then
		ids = {}
		for i = 1, #st.learnedNow do
			if st.learnedNow[i] ~= st.recipe then
				ids[#ids + 1] = st.learnedNow[i]
			end
		end
	end
	local makers, seen = {}, {}
	if ids ~= nil then
		if type(ids) ~= "table" then
			return badPlan("makers must be an array", path .. ".makers")
		end
		for i = 1, #ids do
			local m = P.byId[ids[i]]
			local mp = path .. ".makers[" .. i .. "]"
			if not m then
				return badPlan("unknown maker " .. tostring(ids[i]), mp)
			end
			if seen[m] or m == ri or LS.set[m] then
				return badPlan("maker " .. tostring(ids[i]) .. " is already learned or listed", mp)
			end
			if P.recipes[m].learnAt > s or not P.makerSet[ri][m] then
				return badPlan("maker " .. tostring(ids[i]) .. " may not be learned for this step", mp)
			end
			seen[m] = true
			makers[#makers + 1] = m
		end
		sort(makers, numLess)
	end
	return ri, makers
end

-- Runs a plan through the step rules. With wantDetail, returns the result table; otherwise the normalised plan.
local function walk(S, plan, wantDetail)
	local P = S.P
	if type(plan) ~= "table" then
		return badPlan("plan must be an array", "plan")
	end
	local s = P.from
	local LS = initialLS(S)
	local inv = EMPTY
	local J, gold, crafts = 0, 0, 0
	local steps, norm = {}, {}
	for i = 1, #plan do
		local path = "plan[" .. i .. "]"
		if s >= P.to then
			return badPlan("plan continues after reaching skill " .. P.to, path)
		end
		local ri, makers = readPlanStep(P, plan[i], s, LS, path)
		if not ri then
			return nil, makers
		end
		if P.checkpoint then
			P.checkpoint()
		end
		local newLS, newInv, obj, g, c, nextSkill, _, detail = runStep(S, s, LS, inv, ri, makers, wantDetail)
		if not newLS then
			return badPlan("a reagent of recipe " .. idText(P.recipes[ri].id) .. " cannot be obtained at skill " .. s,
				path)
		end
		J, gold, crafts = J + obj, gold + g, crafts + c
		steps[i] = detail
		norm[i] = { s = s, ri = ri, makers = makers }
		LS, inv, s = newLS, newInv, nextSkill
	end
	if s ~= P.to then
		return badPlan("plan ends at skill " .. s .. " before " .. P.to, "plan")
	end
	if not wantDetail then
		return norm
	end
	local planOut = {}
	for i = 1, #norm do
		planOut[i] = { skill = norm[i].s, recipe = P.recipes[norm[i].ri].id, makers = idList(P, norm[i].makers) }
	end
	return {
		feasible = true,
		objective = J,
		gold = gold,
		crafts = crafts,
		steps = steps,
		plan = planOut,
	}
end

function Optimiser.evaluate(problem, plan)
	local P, err = prepare(problem)
	if not P then
		return nil, err
	end
	return walk(newState(P), plan, true)
end

-- Park-Miller minimal standard generator: exact in doubles, so Lua 5.1 and LuaJIT draw the same numbers.
local MODULUS = 2147483647

local function percentiles(values)
	sort(values, numLess)
	local n = #values
	local function at(k)
		local i = floor((n * k + 99) / 100)
		if i < 1 then
			i = 1
		end
		return values[i]
	end
	local sum = 0
	for i = 1, n do
		sum = sum + values[i]
	end
	return { p10 = at(10), p50 = at(50), p90 = at(90), mean = sum / n }
end

function Optimiser.simulate(problem, plan, runs, seed)
	local P, err = prepare(problem)
	if not P then
		return nil, err
	end
	if not isInt(runs) or runs < 1 then
		return nil, { code = "bad_args", message = "runs must be an integer >= 1", path = "runs" }
	end
	if seed == nil then
		seed = 1
	end
	if not finite(seed) then
		return nil, { code = "bad_args", message = "seed must be a number", path = "seed" }
	end
	local S = newState(P)
	local norm, perr = walk(S, plan, false)
	if not norm then
		return nil, perr
	end
	local state = floor(seed) % (MODULUS - 1) + 1
	local golds, craftsList, failed = {}, {}, 0
	local cp = P.checkpoint
	for r = 1, runs do
		if cp then
			cp()
		end
		local LS, inv = initialLS(S), EMPTY
		local gold, crafts = 0, 0
		for i = 1, #norm do
			if cp and i % 32 == 0 then
				cp()
			end
			local st = norm[i]
			local p = P.chance[st.ri][st.s]
			local draws = 1
			while true do
				state = (state * 48271) % MODULUS
				if state / MODULUS < p then
					break
				end
				draws = draws + 1
			end
			local newLS, newInv, _, g, c = runStep(S, st.s, LS, inv, st.ri, st.makers, false, draws)
			if not newLS then
				gold, crafts = INF, INF
				failed = failed + 1
				break
			end
			gold, crafts = gold + g, crafts + c
			LS, inv = newLS, newInv
		end
		golds[r], craftsList[r] = gold, crafts
	end
	return {
		runs = runs,
		seed = seed,
		failedRuns = failed,
		gold = percentiles(golds),
		crafts = percentiles(craftsList),
	}
end

------------------------------------------------------------------------------------------------------------------
-- Labels
------------------------------------------------------------------------------------------------------------------

-- Step order: (skill, recipe id, sorted maker ids); recipe indices follow id order.
local function stepLess(x, y)
	local sx, sy = x.parent.s, y.parent.s
	if sx ~= sy then
		return sx < sy
	end
	if x.ri ~= y.ri then
		return x.ri < y.ri
	end
	local mx, my = x.makers, y.makers
	local n = #mx < #my and #mx or #my
	for i = 1, n do
		if mx[i] ~= my[i] then
			return mx[i] < my[i]
		end
	end
	return #mx < #my
end

-- Lexicographic order of the step sequences of two labels.
local function seqLess(a, b)
	if a == b then
		return false
	end
	local x, y = a, b
	while x.depth > y.depth do
		x = x.parent
	end
	while y.depth > x.depth do
		y = y.parent
	end
	if x == y then
		return a.depth < b.depth
	end
	while x.parent ~= y.parent do
		x, y = x.parent, y.parent
	end
	return stepLess(x, y)
end

-- Label order: J, then expected crafts, then the step sequence.
local function labelLess(a, b)
	if a.J ~= b.J then
		return a.J < b.J
	end
	if a.crafts ~= b.crafts then
		return a.crafts < b.crafts
	end
	return seqLess(a, b)
end

-- Sorts labels by labelLess. With a checkpoint, a bottom-up merge sort that calls it every 256 comparisons: a
-- table.sort of thousands of labels is one long stretch, and the checkpoint must never run inside its comparator
-- (contracts 2.1). labelLess is a strict total order on the labels of one bucket (distinct labels at one skill
-- value differ in J, crafts or step sequence), so both sorts give the same order.
local function sortLabels(list, cp)
	local n = #list
	if not cp or n <= 64 then
		sort(list, labelLess)
		return
	end
	cp()
	local src, dst = list, {}
	local width, count = 1, 0
	while width < n do
		local i = 1
		while i <= n do
			local mid = i + width
			if mid > n + 1 then
				mid = n + 1
			end
			local hi = i + 2 * width
			if hi > n + 1 then
				hi = n + 1
			end
			local a, b, k = i, mid, i
			while a < mid and b < hi do
				count = count + 1
				if count % 256 == 0 then
					cp()
				end
				if labelLess(src[b], src[a]) then
					dst[k] = src[b]
					b = b + 1
				else
					dst[k] = src[a]
					a = a + 1
				end
				k = k + 1
			end
			while a < mid do
				dst[k] = src[a]
				a, k = a + 1, k + 1
			end
			while b < hi do
				dst[k] = src[b]
				b, k = b + 1, k + 1
			end
			i = hi
		end
		src, dst = dst, src
		width = width * 2
	end
	if src ~= list then
		for i = 1, n do
			list[i] = src[i]
		end
	end
	cp()
end

local function pairInfo(S, A, B)
	local row = S.pairs[A]
	if not row then
		row = {}
		S.pairs[A] = row
	end
	local info = row[B]
	if info then
		return info
	end
	local lc, missing = 0, {}
	local recipes = S.P.recipes
	for i = 1, #B.list do
		local m = B.list[i]
		if not A.set[m] then
			lc = lc + recipes[m].lc
			missing[#missing + 1] = m
		end
	end
	info = { lc = lc, missing = missing }
	row[B] = info
	return info
end

-- The model page's dominance rule: A can buy what B has and follow B's continuation.
local function dominates(S, A, B)
	local slack = B.J + S.P.eps - A.J
	if slack < 0 then
		return false
	end
	local info = pairInfo(S, A.LS, B.LS)
	slack = slack - info.lc
	if slack < 0 then
		return false
	end
	local keys = B.invKeys
	if #keys == 0 then
		return true
	end
	local vendor, ainv, binv = S.P.vendor, A.inv, B.inv
	for i = 1, #keys do
		local item = keys[i]
		local d = binv[item] - (ainv[item] or 0)
		if d > 0 then
			local U = info.U
			if not U then
				U = extendLS(S, A.LS, info.missing).U
				info.U = U
			end
			local o = unitOf(U, item)
			if o == INF then
				return false
			end
			local v = vendor[item] or 0
			if o > v then
				slack = slack - d * (o - v)
				if slack < 0 then
					return false
				end
			end
		end
	end
	return true
end

-- Work units (problem.maxWork): one per step evaluated in the search, 1/8 per dominance test (measured: a test
-- costs about an eighth of a step evaluation under LuaJIT).
local DOMINANCE_WORK = 0.125

-- Sorts a skill value's labels, drops dominated ones (each is checked against the kept labels before it in the
-- order) and applies the label cap `cap` (nil = none). Returns nil when the work budget runs out (the caller then
-- treats the whole list as unexpanded).
local function prune(S, list, cap)
	local cp = S.P.checkpoint
	sortLabels(list, cp)
	local budget = S.budget
	local kept, nk = {}, 0
	local tests = 0
	for i = 1, #list do
		if cp and i % 64 == 0 then
			cp()
		end
		if budget and S.work > budget then
			return nil
		end
		local B = list[i]
		local dominated = false
		for j = 1, nk do
			tests = tests + 1
			if cp and tests % 64 == 0 then
				cp()
			end
			S.work = S.work + DOMINANCE_WORK
			if dominates(S, kept[j], B) then
				dominated = true
				break
			end
		end
		if not dominated then
			if cap and nk == cap then
				-- The cap keeps the first `cap` labels in label order; this one is the first it drops.
				S.capDropped = true
				break
			end
			nk = nk + 1
			kept[nk] = B
		end
	end
	return kept
end

-- Makers worth enumerating for recipe ri at skill s: learnable now, and producing an item reachable from ri's
-- reagents through recipes that can be in the learned set after this step. A learnable maker outside that set
-- cannot change this step's costs, so learning it now is dominated by learning it when it matters.
local function relevantMakers(S, LS, ri, s)
	local P = S.P
	local cands = P.makerCands[ri]
	if #cands == 0 then
		return EMPTY
	end
	local byRi = LS.mk[ri]
	if not byRi then
		byRi = {}
		LS.mk[ri] = byRi
	end
	local got = byRi[s]
	if got then
		return got
	end
	local recipes = P.recipes
	local elig, any = {}, false
	for i = 1, #cands do
		local m = cands[i]
		if not LS.set[m] and recipes[m].learnAt <= s then
			elig[m] = true
			any = true
		end
	end
	got = EMPTY
	if any then
		local need, queue = {}, {}
		local rg = recipes[ri].reagents
		for j = 1, #rg do
			if not need[rg[j].item] then
				need[rg[j].item] = true
				queue[#queue + 1] = rg[j].item
			end
		end
		local qi = 1
		while qi <= #queue do
			local prods = P.producers[queue[qi]]
			qi = qi + 1
			if prods then
				for a = 1, #prods do
					local m = prods[a]
					if LS.set[m] or m == ri or elig[m] then
						local mrg = recipes[m].reagents
						for b = 1, #mrg do
							local it = mrg[b].item
							if not need[it] then
								need[it] = true
								queue[#queue + 1] = it
							end
						end
					end
				end
			end
		end
		local list = {}
		for i = 1, #cands do
			local m = cands[i]
			if elig[m] and need[recipes[m].out] then
				list[#list + 1] = m
			end
		end
		if #list > 0 then
			got = list
		end
	end
	byRi[s] = got
	return got
end

local function subset(mk, mask)
	if mask == 0 then
		return EMPTY
	end
	local out, j = {}, 1
	while mask > 0 do
		if mask % 2 == 1 then
			out[#out + 1] = mk[j]
		end
		mask = floor(mask / 2)
		j = j + 1
	end
	return out
end

-- The model page's lower bound from skill `from`: for each value v, the cheapest per-value share of a step that
-- could cover v, with learn costs 0, reagents at min(vendor, unitAll) and the output credited. A reagent that no
-- usable recipe outputs can never be in inventory, so it is priced at unitAll alone (still a valid bound).
local function lowerBound(S)
	local P = S.P
	local all = {}
	for i = 1, #P.recipes do
		all[i] = i
	end
	local U = internLS(S, all).U
	local b = {}
	for v = P.from, P.to - 1 do
		b[v] = INF
	end
	local cp = P.checkpoint
	for s = P.from, P.to - 1 do
		if cp then
			cp()
		end
		local allowed = P.allowed[s]
		for a = 1, #allowed do
			local ri = allowed[a]
			local R = P.recipes[ri]
			local n = 1 / P.chance[ri][s]
			local c = n * P.W
			local ok = true
			for j = 1, #R.reagents do
				local rg = R.reagents[j]
				local u = unitOf(U, rg.item)
				if P.producedOnPlan[rg.item] then
					local v = P.vendor[rg.item] or 0
					if v < u then
						u = v
					end
				end
				if u == INF then
					ok = false
					break
				end
				c = c + n * rg.qty * u
			end
			if ok then
				if R.out ~= nil then
					c = c - n * R.outQty * (P.vendor[R.out] or 0)
				end
				local e = s + R.k
				if e > P.to then
					e = P.to
				end
				local share = c / (e - s)
				for v = s, e - 1 do
					if share < b[v] then
						b[v] = share
					end
				end
			end
		end
	end
	local sum = 0
	for v = P.from, P.to - 1 do
		if b[v] == INF then
			return INF
		end
		sum = sum + b[v]
	end
	return sum
end

-- Incumbent pruning keeps every label whose bound is within this slack of the incumbent, so rounding in long sums
-- can never drop a label on an optimal plan.
local function slack(z)
	local a = z < 0 and -z or z
	return 1e-9 * (a > 1 and a or 1)
end

-- Bounds on the remaining cost of a label, used to prune against an incumbent (a plan already found). For a label
-- L at skill s with inventory inv, and any vector lam with lam[I] >= 0 per tracked item:
--
--   rest(L) >= D_lam[s] - sum over I of lam[I] * inv[I]
--
-- D_lam is a backward dynamic programme over skill alone: D[to] = 0 and D[s] = the minimum over recipes r allowed
-- at s (forced respected) of c_lam(r, s) + D[min(s + r.skillUps, to)], where c_lam(r, s) = n * W, plus n * q *
-- price_lam(I) per reagent, minus n * outQty * credit_lam(out); learn costs count 0. Prices: an item that no
-- allowed recipe outputs (so never in inventory) costs unitAll(I) (unit cost with every recipe learned); an item
-- an allowed recipe outputs costs min(vendor[I] + lam[I], unitAll(I)); the output credit is vendor[out] +
-- lam[out] for a tracked output, else vendor[out]. Proof that the bound is valid:
--
-- * Any continuation of L is a sequence of steps at t1 = s < t2 < ..., each with a recipe allowed at its skill and
--   the next skill min(t + skillUps, to); D_lam minimises over exactly those sequences.
-- * Write the true remaining cost as the same steps with units taken from inventory priced at vendor[I] + lam[I]
--   and produced units of tracked items credited at vendor[I] + lam[I], plus the correction sum over I of
--   lam[I] * (produced(I) - fromInventory(I)). Units from inventory never exceed inv[I] + produced(I), so the
--   correction is >= -sum lam[I] * inv[I].
-- * In that accounting each step costs at least c_lam(r, t): learn costs are >= 0; a unit from inventory costs
--   vendor[I] + lam[I] and any other unit unit(I) >= unitAll(I) (fewer recipes learned), both >= price_lam(I);
--   crafts are at least n; output credits are equal.
-- Learn charges (the "charged" tables): a recipe r not known at the start with lc(r) > 0 adds lc(r) * w / |V(r)|
-- to each of its terms, w = the values the step covers and V(r) the values its steps can cover; for a label the
-- bound then subtracts credit = sum over r in its learned set of lc(r) * cover(r, s) / |V(r)|, cover(r, s) = the
-- values of V(r) steps from s on can cover. Valid: the steps of r in a continuation cover disjoint values of that
-- set, so their charges sum to at most lc(r) * cover(r, s) / |V(r)| <= lc(r). A recipe the label has not learned
-- pays lc(r) when used, which covers its charges; one it has learned pays nothing, and the credit takes back at
-- least its charges.
-- So every lam >= 0 gives a valid bound, with or without the charges; the code keeps several and takes the
-- largest. lam = 0 is the page's
-- c(r, s) summed over whole steps (D0[from] >= the page's sum of b(v)); lam[I] = unitAll(I) - vendor[I] prices
-- intermediates at their full unit cost; after the first plan is found, a subgradient search over lam (refine)
-- adds the vector that gives the largest bound at `from`. lam is only varied in [0, unitAll(I) - vendor[I]] for
-- items an allowed recipe outputs with unitAll(I) finite and above vendor[I]; elsewhere it is 0. All values are
-- in objective units, so this holds for both objectives. D_lam is infinite when no sequence is feasible, and then
-- L has no feasible continuation at all.

-- Static part of the bound: the step terms c_lam(r, s) = base + sum over k of coef[k] * lam[var[k]], per skill.
local function boundTables(S)
	local P = S.P
	local all = {}
	for i = 1, #P.recipes do
		all[i] = i
	end
	local U = internLS(S, all).U
	local fixed, varIndex, vars, hi = {}, {}, {}, {}
	local items = Util.sortedKeys(P.tracked)
	local cp = P.checkpoint
	for i = 1, #items do
		if cp then
			cp()
		end
		local item = items[i]
		local u = unitOf(U, item)
		local v = P.vendor[item] or 0
		if P.producedOnPlan[item] then
			if u < INF and u > v then
				vars[#vars + 1] = item
				varIndex[item] = #vars
				hi[#vars] = u - v
			else
				fixed[item] = v < u and v or u
			end
		else
			fixed[item] = u
		end
	end
	-- Learn charges: a recipe that is not known at the start and has a learn cost spreads it over the skill values
	-- its steps can cover, V(r) = union over allowed t of [t, min(t + skillUps, to)); cover[ri][s] counts the
	-- values of V(r) that steps starting at s or later can cover.
	local cover, size = {}, {}
	for ri = 1, #P.recipes do
		if cp then
			cp()
		end
		local R = P.recipes[ri]
		if R.lc > 0 and not R.known and P.lastUse[ri] >= P.from then
			local covered, row, n = {}, {}, 0
			for s = P.to - 1, P.from, -1 do
				if P.chance[ri][s] then
					local e = s + R.k
					if e > P.to then
						e = P.to
					end
					for v = s, e - 1 do
						if not covered[v] then
							covered[v] = true
							n = n + 1
						end
					end
				end
				row[s] = n
			end
			if n > 0 then
				cover[ri], size[ri] = row, n
			end
		end
	end
	local terms = {}
	for s = P.from, P.to - 1 do
		if cp then
			cp()
		end
		local list = {}
		local allowed = P.allowed[s]
		for a = 1, #allowed do
			local ri = allowed[a]
			local R = P.recipes[ri]
			local n = 1 / P.chance[ri][s]
			local base = n * P.W
			local var, coef = {}, {}
			for j = 1, #R.reagents do
				local rg = R.reagents[j]
				local k = varIndex[rg.item]
				if k then
					base = base + n * rg.qty * (P.vendor[rg.item] or 0)
					var[#var + 1], coef[#coef + 1] = k, n * rg.qty
				else
					base = base + n * rg.qty * fixed[rg.item]
				end
			end
			if base < INF then
				if R.out ~= nil then
					local made = n * R.outQty
					base = base - made * (P.vendor[R.out] or 0)
					local k = varIndex[R.out]
					if k then
						var[#var + 1], coef[#coef + 1] = k, -made
					end
				end
				local e = s + R.k
				if e > P.to then
					e = P.to
				end
				local charge = 0
				if size[ri] then
					charge = R.lc * (e - s) / size[ri]
				end
				list[#list + 1] = { e = e, base = base, charge = charge, var = var, coef = coef }
			end
		end
		terms[s] = list
	end
	local B = { P = P, terms = terms, vars = vars, varIndex = varIndex, hi = hi, tables = {}, cover = cover,
		size = size }
	return B
end

-- What a label's learned set takes off the charged bounds at skill s: the charges of recipes it has already
-- learned that steps from s on could still collect (at most lc(r) * cover / size per recipe).
local function learnedCredit(B, LS, s)
	local c = LS.credit
	if not c then
		c = {}
		LS.credit = c
	end
	local got = c[s]
	if got then
		return got
	end
	got = 0
	local cover, size = B.cover, B.size
	local list = LS.list
	local recipes = B.P.recipes
	for i = 1, #list do
		local ri = list[i]
		local row = cover[ri]
		if row then
			local n = row[s]
			if n and n > 0 then
				got = got + recipes[ri].lc * n / size[ri]
			end
		end
	end
	c[s] = got
	return got
end

-- D_lam for one vector (indexed like B.vars); also the chosen term per skill.
local function boundDP(S, B, lam, charged)
	local P = S.P
	local D, choice = {}, {}
	D[P.to] = 0
	local cp = P.checkpoint
	for s = P.to - 1, P.from, -1 do
		if cp then
			cp()
		end
		local best, pick = INF, nil
		local list = B.terms[s]
		for a = 1, #list do
			local t = list[a]
			local c = t.base
			if charged then
				c = c + t.charge
			end
			local var, coef = t.var, t.coef
			for k = 1, #var do
				c = c + coef[k] * lam[var[k]]
			end
			c = c + D[t.e]
			if c < best then
				best, pick = c, t
			end
		end
		D[s], choice[s] = best, pick
		S.work = S.work + #list * DOMINANCE_WORK
	end
	return D, choice
end

-- Adds the table for one lam vector. byItem maps tracked items to lam[I] for restBound.
local function addTable(S, B, lam, charged)
	local D = boundDP(S, B, lam, charged)
	local byItem, any = {}, false
	for k = 1, #B.vars do
		if lam[k] > 0 then
			byItem[B.vars[k]] = lam[k]
			any = true
		end
	end
	B.tables[#B.tables + 1] = { D = D, lam = any and byItem or nil, charged = charged }
	return D
end

-- The fixed tables: lam = 0 without learn charges (B.D0, also the feasibility test), then with learn charges
-- lam = 0 and lam = unitAll - vendor.
local function initBounds(S, B)
	local zero = {}
	for k = 1, #B.vars do
		zero[k] = 0
	end
	B.D0 = addTable(S, B, zero, false)
	if next(B.size) ~= nil then
		addTable(S, B, zero, true)
	end
	if #B.vars > 0 then
		addTable(S, B, B.hi, true)
	end
end

-- Subgradient ascent on lam for the bound at `from`, with Polyak steps towards the objective Z of a known plan.
-- Deterministic (fixed iteration count, fixed order). Adds the best vector found when it beats the fixed ones.
local REFINE_ROUNDS = 40
local function refineBounds(S, B, Z)
	local P = S.P
	local nv = #B.vars
	if nv == 0 or Z == INF then
		return
	end
	local bestRoot = -INF
	for i = 1, #B.tables do
		local r = B.tables[i].D[P.from]
		if r > bestRoot then
			bestRoot = r
		end
	end
	local lam, bestLam = {}, nil
	for k = 1, nv do
		lam[k] = B.hi[k] / 2
	end
	local alpha, stall = 1, 0
	for _ = 1, REFINE_ROUNDS do
		local D, choice = boundDP(S, B, lam, true)
		local root = D[P.from]
		if root == INF then
			return
		end
		if root > bestRoot then
			bestRoot = root
			bestLam = {}
			for k = 1, nv do
				bestLam[k] = lam[k]
			end
			stall = 0
		else
			stall = stall + 1
			if stall >= 4 then
				alpha, stall = alpha / 2, 0
			end
		end
		local g = {}
		for k = 1, nv do
			g[k] = 0
		end
		local s = P.from
		while s < P.to do
			local t = choice[s]
			for k = 1, #t.var do
				g[t.var[k]] = g[t.var[k]] + t.coef[k]
			end
			s = t.e
		end
		local norm = 0
		for k = 1, nv do
			-- a component pinned at a box edge and pushing outwards does not move
			if (lam[k] <= 0 and g[k] < 0) or (lam[k] >= B.hi[k] and g[k] > 0) then
				g[k] = 0
			end
			norm = norm + g[k] * g[k]
		end
		local gap = Z - root
		if norm == 0 or gap <= 0 then
			break
		end
		local step = alpha * gap / norm
		for k = 1, nv do
			local x = lam[k] + step * g[k]
			if x < 0 then
				x = 0
			elseif x > B.hi[k] then
				x = B.hi[k]
			end
			lam[k] = x
		end
	end
	if bestLam then
		addTable(S, B, bestLam, true)
	end
end

-- The bound on the remaining cost of a label: the largest over the tables of D_lam[s] - sum lam[I] * inv[I].
local function restBound(B, L)
	local s = L.s
	local best = B.D0[s]
	if best == INF then
		return INF
	end
	local keys, inv = L.invKeys, L.inv
	local tables = B.tables
	local credit
	for t = 2, #tables do
		local T = tables[t]
		local d = T.D[s]
		if T.charged then
			credit = credit or learnedCredit(B, L.LS, s)
			d = d - credit
		end
		local lam = T.lam
		if lam then
			for i = 1, #keys do
				local l = lam[keys[i]]
				if l then
					d = d - l * inv[keys[i]]
				end
			end
		end
		if d > best then
			best = d
		end
	end
	return best
end


------------------------------------------------------------------------------------------------------------------
-- Solve
------------------------------------------------------------------------------------------------------------------

-- The label cap of the second search of an uncapped solve (read at call time, so a spec can lower it to force
-- the pruned third search). It improves on the greedy plan; when it drops no label that dominance would keep,
-- that search is already exact and is the answer.
Optimiser.INCUMBENT_CAP = 32

local function insert(buckets, child)
	local b = buckets[child.s]
	if not b then
		b = { list = {}, bySig = {} }
		buckets[child.s] = b
	end
	local sig = child.LS.key .. "|" .. child.invSig
	local old = b.bySig[sig]
	if old then
		if labelLess(child, old) then
			child.slot = old.slot
			b.list[old.slot] = child
			b.bySig[sig] = child
		end
		return
	end
	child.slot = #b.list + 1
	b.list[child.slot] = child
	b.bySig[sig] = child
end

-- One forward search. `cap`: labels kept per skill value (nil = none). `Z`: objective of a plan already found
-- (INF when none); a label is dropped when its objective plus restBound exceeds Z, which cannot lose an optimal
-- plan (restBound is valid, see boundTables), and Z falls whenever a label reaches `to`. S.budget, when set, stops
-- the search once S.work exceeds it. Returns { best = complete label or nil, peak, created, aborted, frontier }:
-- after an abort, frontier = min(Z, objective plus restBound over every label not yet expanded), a valid lower
-- bound on the optimum when no cap dropped a label.
local function search(S, B, cap, Z)
	local P = S.P
	local cp = P.checkpoint
	local budget = S.budget
	S.capDropped = false
	local root = {
		s = P.from,
		LS = projectLS(S, initialLS(S), P.from),
		inv = EMPTY,
		invKeys = EMPTY,
		invSig = "",
		J = 0,
		gold = 0,
		crafts = 0,
		depth = 0,
		makers = EMPTY,
	}
	root.lb = restBound(B, root)
	local out = { peak = 1, created = 1, aborted = false }
	if root.lb == INF then
		return out
	end
	local buckets = {}
	insert(buckets, root)

	local function abort(s, labels, first)
		local lo = Z
		for i = first, #labels do
			if cp and i % 256 == 0 then
				cp()
			end
			local v = labels[i].J + labels[i].lb
			if v < lo then
				lo = v
			end
		end
		for t = s + 1, P.to do
			local b = buckets[t]
			if cp then
				cp()
			end
			if b then
				for i = 1, #b.list do
					if cp and i % 256 == 0 then
						cp()
					end
					local v = b.list[i].J + b.list[i].lb
					if v < lo then
						lo = v
					end
				end
			end
		end
		out.aborted = true
		out.frontier = lo
	end

	for s = P.from, P.to - 1 do
		local b = buckets[s]
		if b then
			buckets[s] = nil
			local labels = prune(S, b.list, cap)
			if not labels then
				abort(s, b.list, 1)
				break
			end
			if #labels > out.peak then
				out.peak = #labels
			end
			local allowed = P.allowed[s]
			for li = 1, #labels do
				local L = labels[li]
				if cp then
					cp()
				end
				if L.J + L.lb <= Z + slack(Z) then
					for a = 1, #allowed do
						if cp then
							cp()
						end
						local ri = allowed[a]
						local mk = relevantMakers(S, L.LS, ri, s)
						for mask = 0, 2 ^ #mk - 1 do
							if cp and mask % 16 == 15 then
								cp()
							end
							local makers = subset(mk, mask)
							local newLS, newInv, obj, g, c, nextSkill, owned = runStep(S, s, L.LS, L.inv, ri, makers)
							S.work = S.work + 1
							if newLS then
								local capped
								newInv, capped = capInv(P, newInv, nextSkill)
								owned = owned or capped
								local child = {
									s = nextSkill,
									LS = projectLS(S, newLS, nextSkill),
									inv = newInv,
									J = L.J + obj,
									gold = L.gold + g,
									crafts = L.crafts + c,
									parent = L,
									ri = ri,
									makers = makers,
									depth = L.depth + 1,
								}
								if owned then
									child.invKeys, child.invSig = invMeta(newInv)
								else
									child.invKeys, child.invSig = L.invKeys, L.invSig
								end
								out.created = out.created + 1
								child.lb = restBound(B, child)
								if child.lb < INF and child.J + child.lb <= Z + slack(Z) then
									insert(buckets, child)
									if nextSkill == P.to and child.J < Z then
										Z = child.J
									end
								end
							end
						end
					end
				end
				if budget and S.work > budget then
					abort(s, labels, li)
					break
				end
			end
			if out.aborted then
				break
			end
		end
	end

	local final = buckets[P.to]
	if final then
		local list = final.list
		sortLabels(list, cp)
		out.best = list[1]
		local n = #list
		if cap and n > cap then
			n = cap
		end
		if n > out.peak then
			out.peak = n
		end
	end
	return out
end

local function planOf(P, label)
	local chain = {}
	local x = label
	while x.parent do
		chain[#chain + 1] = x
		x = x.parent
	end
	local plan = {}
	for i = #chain, 1, -1 do
		local c = chain[i]
		plan[#plan + 1] = { skill = c.parent.s, recipe = P.recipes[c.ri].id, makers = idList(P, c.makers) }
	end
	return plan
end

-- Solve, in up to three searches that share one work counter (S.work: one unit per label created and one per
-- dominance test):
--   1. greedy (label cap 1, never stopped by the budget): a plan quickly, the first incumbent; when the cap
--      dropped nothing, this search is the exact one and the answer;
--   2. with problem.maxLabels: one search under that cap; without it: a search under INCUMBENT_CAP, the answer
--      when its cap dropped nothing;
--   3. without maxLabels, when 2 dropped labels: the uncapped search, pruned against the best plan so far.
-- Searches 2 and 3 stop when S.work (which already holds the work of search 1 and of the bound tables, both
-- bounded without a budget) passes problem.maxWork; the answer is then the best plan found, exact =
-- false, budgetExhausted = true and lowerBound the bound of the labels not yet expanded (when no cap dropped a
-- label and epsilon is 0: epsilon dominance drops labels, so the frontier no longer covers every plan) or the
-- root bound. Every pruning that can lose the optimum (cap, epsilon, budget) sets exact = false.
function Optimiser.solve(problem)
	local P, err = prepare(problem)
	if not P then
		return nil, err
	end
	local maxWork = problem.maxWork
	if maxWork ~= nil and (not isInt(maxWork) or maxWork < 1) then
		return bad("maxWork must be an integer >= 1", "maxWork")
	end
	local S = newState(P)
	S.work = 0
	local B = boundTables(S)
	initBounds(S, B)
	local lb = lowerBound(S)
	local function rootBound()
		for i = 1, #B.tables do
			local r = B.tables[i].D[P.from]
			if r > lb then
				lb = r
			end
		end
	end
	rootBound()

	local best, peak, created = nil, 0, 0
	-- Labels of different searches have different roots, so they compare by (J, crafts) only; `authoritative`
	-- (a completed exact search) replaces the earlier best outright.
	local function take(out, authoritative)
		if out.peak > peak then
			peak = out.peak
		end
		created = created + out.created
		local b = out.best
		if b and (authoritative or not best or b.J < best.J or (b.J == best.J and b.crafts < best.crafts)) then
			best = b
		end
	end
	local function incumbent()
		return best and best.J or INF
	end

	local exact, exhausted = false, false
	S.budget = nil
	local greedy = search(S, B, 1, INF)
	if not S.capDropped then
		take(greedy, true)
		exact = true
	else
		take(greedy)
		S.budget = maxWork
		refineBounds(S, B, incumbent())
		rootBound()
		local cap = P.maxLabels or Optimiser.INCUMBENT_CAP
		local second = search(S, B, cap, incumbent())
		local dropped = S.capDropped
		take(second, not second.aborted and not dropped)
		if second.aborted then
			exhausted = true
			if not dropped and P.eps == 0 and second.frontier > lb then
				lb = second.frontier
			end
		elseif not dropped then
			exact = true
		elseif not P.maxLabels then
			local third = search(S, B, nil, incumbent())
			take(third, not third.aborted)
			if third.aborted then
				exhausted = true
				if P.eps == 0 and third.frontier > lb then
					lb = third.frontier
				end
			else
				exact = true
			end
		end
	end
	exact = exact and P.eps == 0

	-- A plan whose objective meets the lower bound is optimal even when the search stopped early.
	if not exact and best and P.eps == 0 and lb >= best.J - slack(best.J) then
		exact = true
	end

	if not best then
		return {
			feasible = false,
			objective = INF,
			gold = INF,
			crafts = INF,
			steps = {},
			plan = {},
			exact = exact,
			budgetExhausted = exhausted,
			labelsPeak = peak,
			labelsCreated = created,
			work = S.work,
			lowerBound = lb,
		}
	end
	local result, werr = walk(newState(P), planOf(P, best), true)
	if not result then
		return nil, werr
	end
	result.exact = exact
	result.budgetExhausted = exhausted
	result.labelsPeak = peak
	result.labelsCreated = created
	result.work = S.work
	if exact and lb > result.objective then
		lb = result.objective
	end
	result.lowerBound = lb
	return result
end
