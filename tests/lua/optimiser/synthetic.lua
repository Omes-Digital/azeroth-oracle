-- A seeded synthetic profession in the shape of a classic crafting line (unit C performance and simulation specs).
--
--   local synthetic = require("tests.lua.optimiser.synthetic")
--   local problem = synthetic.problem(ns, { seed = 7, objective = "gold" })
--
-- 40 bought base items in five tiers; `perTier` intermediates per tier (default 3) made by maker recipes that are
-- also skill-up recipes with their own windows (tier 1 known, later tiers with learn costs and later learn skills),
-- most of them also buyable (with perTier = 1, the odd tiers); products spread over skill 1 to 290 needing base
-- items and intermediates (of any tier up to their own, or only their own with crossTier = false), with vendor
-- values (a share `profitable`, default 0.05, above their reagent cost, so some steps have a negative cost), learn
-- costs and an occasional skillUps of 2. Chance is Rules classic-linear-v1. Same seed and options, same instance.

local M = {}

local function generator(seed)
	local state = seed % 2147483646 + 1
	local function nextUnit()
		state = (state * 48271) % 2147483647
		return state / 2147483647
	end
	local function int(lo, hi)
		return lo + math.floor(nextUnit() * (hi - lo + 1))
	end
	local function real(lo, hi)
		return lo + nextUnit() * (hi - lo)
	end
	return int, real
end

function M.problem(ns, opts)
	opts = opts or {}
	local int, real = generator(opts.seed or 20261123)
	local total = opts.recipes or 150
	local from, to = opts.from or 1, opts.to or 300
	local price, vendor, recipes = {}, {}, {}

	-- Base items 1..40, tier = ceil(i / 8).
	local baseCost = {}
	for i = 1, 40 do
		local tier = math.ceil(i / 8)
		baseCost[i] = math.floor(5 * 3 ^ (tier - 1) * real(0.8, 1.5))
		price[i] = baseCost[i]
	end
	local function baseOfTier(tier)
		return (tier - 1) * 8 + int(1, 8)
	end

	-- Intermediates, `perTier` per tier (item 100 + j), each made by a maker recipe 5000 + j.
	local perTier = opts.perTier or 3
	local interCost = {}
	for j = 1, 5 * perTier do
		local tier = math.ceil(j / perTier)
		local item = 100 + j
		local reagents, cost = {}, 0
		local a = baseOfTier(tier)
		local qa = int(1, 2)
		reagents[1] = { item = a, qty = qa }
		cost = cost + qa * baseCost[a]
		if int(1, 2) == 2 then
			local b = baseOfTier(tier)
			if b ~= a then
				reagents[2] = { item = b, qty = 1 }
				cost = cost + baseCost[b]
			end
		end
		local outQty = int(1, 3) == 3 and 2 or 1
		interCost[item] = cost / outQty
		if j % perTier ~= 0 or perTier == 1 and tier % 2 == 1 then
			price[item] = math.floor(interCost[item] * real(1.1, 1.6)) + 1
		end
		vendor[item] = math.floor(interCost[item] * 0.2)
		local learnAt = (tier - 1) * 60 + 1
		local yellow = learnAt + int(15, 25)
		recipes[#recipes + 1] = {
			id = 5000 + j,
			learnAt = learnAt,
			yellow = yellow,
			grey = yellow + 25,
			skillUps = 1,
			learnCost = tier == 1 and 0 or 50 * tier * tier,
			known = tier == 1,
			reagents = reagents,
			output = { item = item, qty = outQty },
		}
	end

	-- Products.
	local products = total - 5 * perTier
	for i = 1, products do
		local learnAt = 1 + math.floor((i - 1) * 290 / products)
		local tier = math.min(5, math.floor(learnAt / 60) + 1)
		local reagents, cost, used = {}, 0, {}
		for _ = 1, int(1, 3) do
			local b = baseOfTier(tier)
			if not used[b] then
				used[b] = true
				local q = int(1, 4)
				reagents[#reagents + 1] = { item = b, qty = q }
				cost = cost + q * baseCost[b]
			end
		end
		for _ = 1, int(0, 2) do
			local from_tier = opts.crossTier == false and tier or int(1, tier)
			local it = 100 + (from_tier - 1) * perTier + int(1, perTier)
			if not used[it] then
				used[it] = true
				local q = int(1, 2)
				reagents[#reagents + 1] = { item = it, qty = q }
				cost = cost + q * interCost[it]
			end
		end
		local item = 10000 + i
		local profitable = int(1, 1000) <= (opts.profitable or 0.05) * 1000
		local ratio = profitable and real(1.05, 1.3) or real(0.25, 0.6)
		vendor[item] = math.floor(cost * ratio)
		local yellow = learnAt + int(10, 30)
		recipes[#recipes + 1] = {
			id = 6000 + i,
			learnAt = learnAt,
			yellow = yellow,
			grey = yellow + int(20, 40),
			skillUps = int(1, 10) == 1 and 2 or 1,
			learnCost = learnAt <= 10 and 0 or math.floor(10 * learnAt * real(0.5, 1.5)),
			known = learnAt <= 10,
			reagents = reagents,
			output = { item = item, qty = 1 },
		}
	end

	return {
		from = from,
		to = to,
		objective = opts.objective or "gold",
		recipes = recipes,
		price = price,
		vendor = vendor,
		chance = ns.Rules.get(ns.Rules.DEFAULT),
		maxLabels = opts.maxLabels,
		epsilon = opts.epsilon,
		checkpoint = opts.checkpoint,
	}
end

return M
