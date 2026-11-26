-- Seeded random optimiser problems for the exhaustive-search comparison (unit X).
--
--   local RI = require("tests.lua.optimiser.random_instances")
--   local problem, features = RI.generate(seed)
--   for i, seed in ipairs(RI.seeds()) do ... end      -- RI.COUNT seeds from RI.BASE_SEED
--
-- Own 32-bit linear congruential generator (no math.random), so a seed gives the same problem on every run
-- and every host. Problems are small (2 to 6 skill values, at most 7 recipes) so the exhaustive search
-- finishes quickly. `features` names what the instance exercises; the spec counts them over all seeds.

local RI = {}

RI.BASE_SEED = 20261123
RI.COUNT = 300

function RI.seeds(count, base)
	local out = {}
	for i = 1, count or RI.COUNT do
		out[i] = (base or RI.BASE_SEED) + 7919 * i
	end
	return out
end

local TWO32 = 4294967296

local function lcg(seed)
	local state = seed % TWO32
	local g = {}
	function g.next()
		-- Numerical Recipes constants; 1664525 * 2^32 < 2^53, so every product is exact in a double.
		state = (1664525 * state + 1013904223) % TWO32
		return state
	end
	function g.float()
		return g.next() / TWO32
	end
	function g.int(a, b)
		return a + math.floor(g.float() * (b - a + 1))
	end
	function g.coin(p)
		return g.float() < p
	end
	for _ = 1, 4 do
		g.next()
	end
	return g
end
RI.lcg = lcg

-- The model's classic-linear rule, defined here independently of Core/Rules.lua.
function RI.classicLinear(recipe, skill)
	local y, gr = recipe.yellow, recipe.grey
	if skill < y then
		return 1
	end
	if skill >= gr then
		return 0
	end
	return (gr - skill) / (gr - y)
end

-- Prices: whole copper or halves, so a few instances have exact ties.
local function money(g, lo, hi)
	local v = g.int(lo, hi)
	if g.coin(0.25) then
		v = v + 0.5
	end
	return v
end

function RI.generate(seed)
	local g = lcg(seed)
	local from = g.int(1, 40)
	local spanRoll = g.float()
	local span = spanRoll < 0.2 and 2 or spanRoll < 0.45 and 3 or spanRoll < 0.7 and 4 or spanRoll < 0.9 and 5 or 6
	local to = from + span
	local objective = g.coin(0.5) and "gold" or "crafts"

	local price, vendor = {}, {}
	local base, inter = {}, {}
	for i = 1, g.int(1, 3) do
		local item = 100 + i
		base[i] = item
		if g.coin(0.85) then
			price[item] = money(g, 1, 30)
		end
		if g.coin(0.2) then
			vendor[item] = money(g, 0, 10)
		end
	end
	for i = 1, g.int(0, 2) do
		local item = 200 + i
		inter[i] = item
		if g.coin(0.4) then
			price[item] = money(g, 2, 40)
		end
		if g.coin(0.5) then
			vendor[item] = money(g, 0, 25)
		end
	end

	local recipes = {}
	local nextId = 1000
	local function newRecipe(reagents, output)
		nextId = nextId + g.int(1, 9)
		local learnAt = from
		if g.coin(0.3) then
			learnAt = g.int(from + 1, to - 1)
		end
		local known = learnAt <= from and g.coin(0.5)
		local learnCost = 0
		if not known and g.coin(0.7) then
			learnCost = g.int(1, 60)
		end
		local yellow = from + g.int(-4, span + 1)
		local r = {
			id = nextId,
			learnAt = learnAt,
			yellow = yellow,
			grey = yellow + g.int(1, 6),
			skillUps = g.coin(0.2) and g.int(2, 3) or 1,
			learnCost = learnCost,
			known = known,
			reagents = reagents,
			output = output,
		}
		recipes[#recipes + 1] = r
		return r
	end
	local function pickReagents(pool, maxCount, exclude)
		local list, used = {}, {}
		if exclude then
			used[exclude] = true
		end
		for _ = 1, g.int(1, maxCount) do
			local item = pool[g.int(1, #pool)]
			if not used[item] then
				used[item] = true
				list[#list + 1] = { item = item, qty = g.int(1, 3) }
			end
		end
		return list
	end

	-- Makers for intermediates (sometimes missing, which can make a target infeasible).
	for i, item in ipairs(inter) do
		if g.coin(0.8) then
			local pool = {}
			for _, b in ipairs(base) do
				pool[#pool + 1] = b
			end
			for j = 1, i - 1 do
				pool[#pool + 1] = inter[j] -- chains: a maker that consumes an earlier intermediate
			end
			newRecipe(pickReagents(pool, 2), { item = item, qty = g.int(1, 2) })
		end
	end

	-- Cycles between two items: 1:1 (transmute style) or gainful (one side yields 2).
	if #inter >= 1 and g.coin(0.35) then
		local a = inter[1]
		local b = inter[2] or base[1]
		local gainful = g.coin(0.5)
		newRecipe({ { item = a, qty = 1 } }, { item = b, qty = gainful and 2 or 1 })
		newRecipe({ { item = b, qty = 1 } }, { item = a, qty = 1 })
	end

	-- Skill recipes: reagents from base and intermediates; output a product, an intermediate or nothing.
	local all = {}
	for _, b in ipairs(base) do
		all[#all + 1] = b
	end
	for _, it in ipairs(inter) do
		all[#all + 1] = it
	end
	local productId = 300
	for _ = 1, g.int(1, 4) do
		if #recipes >= 7 then
			break
		end
		local roll = g.float()
		local output
		if roll < 0.45 then
			productId = productId + 1
			output = { item = productId, qty = g.int(1, 2) }
			if g.coin(0.8) then
				vendor[productId] = money(g, 0, 60)
			end
		elseif roll < 0.7 and #inter > 0 then
			output = { item = inter[g.int(1, #inter)], qty = g.int(1, 2) }
		end
		newRecipe(pickReagents(all, 2, output and output.item), output)
	end

	-- A starting recipe usually exists; without one the instance is usually infeasible.
	if g.coin(0.9) then
		local r = recipes[g.int(1, #recipes)]
		r.learnAt = from
	end

	local forced
	if g.coin(0.2) then
		forced = { [g.int(from, to - 1)] = recipes[g.int(1, #recipes)].id }
	end

	local problem = {
		from = from,
		to = to,
		objective = objective,
		recipes = recipes,
		price = price,
		vendor = vendor,
		chance = RI.classicLinear,
		forced = forced,
		epsilon = 0,
	}
	return problem, RI.features(problem)
end

-- What an instance exercises.
function RI.features(problem)
	local f = {}
	f["objective " .. problem.objective] = true
	local isReagent = {}
	for _, r in ipairs(problem.recipes) do
		for _, rg in ipairs(r.reagents) do
			isReagent[rg.item] = true
		end
	end
	local producers = {}
	for _, r in ipairs(problem.recipes) do
		for s = math.max(problem.from, r.learnAt), problem.to - 1 do
			local p = problem.chance(r, s)
			if p > 0 and p < 1 then
				f["chance below 1"] = true
			end
		end
		if r.learnAt > problem.from then
			f["not learnable at start"] = true
		end
		if r.learnCost > 0 then
			f["learn cost"] = true
		end
		if r.skillUps > 1 then
			f["skillUps > 1"] = true
		end
		if r.output then
			local item = r.output.item
			producers[item] = producers[item] or {}
			table.insert(producers[item], r)
			if isReagent[item] then
				f["intermediate"] = true
				if problem.price[item] then
					f["buyable intermediate"] = true
				end
			end
			-- Output worth more at a vendor than the reagents cost to buy: a negative step cost.
			local cost, buyable = 0, true
			for _, rg in ipairs(r.reagents) do
				if problem.price[rg.item] then
					cost = cost + rg.qty * problem.price[rg.item]
				else
					buyable = false
				end
			end
			if buyable and (problem.vendor[item] or 0) * r.output.qty > cost then
				f["negative step cost"] = true
			end
		end
	end
	for _, r in ipairs(problem.recipes) do
		if r.output and #r.reagents == 1 then
			local a, b = r.reagents[1].item, r.output.item
			for _, back in ipairs(producers[a] or {}) do
				if #back.reagents == 1 and back.reagents[1].item == b then
					local gain = (r.output.qty / r.reagents[1].qty) * (back.output.qty / back.reagents[1].qty)
					f[gain > 1 and "gainful cycle" or "1:1 cycle"] = true
				end
			end
		end
	end
	if problem.forced then
		f["forced"] = true
	end
	return f
end

RI.FEATURES = {
	"chance below 1",
	"not learnable at start",
	"learn cost",
	"intermediate",
	"buyable intermediate",
	"1:1 cycle",
	"gainful cycle",
	"negative step cost",
	"skillUps > 1",
	"objective gold",
	"objective crafts",
	"forced",
}

-- A readable Lua literal of a problem (the chance function prints as its rule name).
function RI.dump(value, indent)
	indent = indent or ""
	local t = type(value)
	if t == "function" then
		return value == RI.classicLinear and '"<classic-linear>"' or '"<function>"'
	elseif t == "string" then
		return string.format("%q", value)
	elseif t == "number" then
		return string.format("%.17g", value)
	elseif t ~= "table" then
		return tostring(value)
	end
	local keys = {}
	for k in pairs(value) do
		keys[#keys + 1] = k
	end
	table.sort(keys, function(a, b)
		local ta, tb = type(a), type(b)
		if ta ~= tb then
			return ta < tb
		end
		return a < b
	end)
	local inner = indent .. "  "
	local parts = {}
	for _, k in ipairs(keys) do
		local ks = type(k) == "string" and k:match("^[%a_][%w_]*$") and k or "[" .. RI.dump(k) .. "]"
		parts[#parts + 1] = inner .. ks .. " = " .. RI.dump(value[k], inner)
	end
	if #parts == 0 then
		return "{}"
	end
	return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
end

return RI
