local _, ns = ...
ns.Profession = ns.Profession or {}
local Profession = ns.Profession
local Util = ns.Util
local Cards = ns.Cards
local Prices = ns.Prices
local Optimiser = ns.Optimiser
local ProfessionProblem = ns.ProfessionProblem

-- The profession card (contract 11.3) and the benchmark comparison (11.2, 13).
--
--   Profession.plan(ctx, args)          -> card, data
--   Profession.benchmark(ctx, route)    -> { free = result, forced = result, problem, forcedProblem, info,
--                                            statedCrafts }
--
-- Two solves (lowest gold, fewest crafts), one seeded simulation each. When a solve is not proven and the other
-- solve's plan is better on its objective, its column shows that plan (adopt). Every step is known, verified
-- learnable (trainer capture or plan item) or flagged (LB, WT, L?, C?, PV?).

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local format = string.format

local W = Optimiser.CRAFT_WEIGHT
local INF = math.huge

local RULE_NOTE = {
	["classic-linear-v1"] = "Skill-up rule: classic-linear-v1 (assumption, not established for Forever)",
}

local FLAG_LEGEND = "Flags: L? learn skill unverified; LB learn skill from the benchmark route; C? learn cost unknown; "
	.. "PV? plan vendor unverified; T thin supply; $? a reagent has no price; TH thresholds differ from the game; "
	.. "LV needs a higher character level; WT learn skill (and cost, when shown) from What's Training data, secondary."

local function clip(s, n)
	s = tostring(s)
	if Util.utf8Len(s) <= n then
		return s
	end
	return Util.utf8Cut(s, n - 3) .. "..."
end

local function recipeName(info, spell)
	local r = info.recipes[spell]
	return type(r) == "table" and type(r.n) == "string" and r.n or ("Spell " .. spell)
end

local function itemName(data, id)
	local it = type(data.items) == "table" and data.items[id]
	return type(it) == "table" and type(it.n) == "string" and it.n or ("Item " .. id)
end

local function finite(x)
	return type(x) == "number" and x == x and x > -INF and x < INF
end

local function qtyText(q)
	if math.abs(q - floor(q + 0.5)) < 1e-9 then
		return tostring(floor(q + 0.5))
	end
	return Util.fmt1(q)
end

-- Shopping list of one plan: { {id, qty, plan = bool}, ... } by quantity descending, then id.
local function shopping(result, info)
	local need, isPlan = {}, {}
	for i = 1, #result.steps do
		local st = result.steps[i]
		for j = 1, #(st.purchases or {}) do
			local p = st.purchases[j]
			need[p.item] = (need[p.item] or 0) + p.qty
		end
		for j = 1, #(st.learnedNow or {}) do
			local spell = st.learnedNow[j]
			local r = info.recipes[spell]
			if info.learnSource[spell] == "plan" and type(r) == "table" and type(r.plan) == "table" then
				need[r.plan.item] = (need[r.plan.item] or 0) + 1
				isPlan[r.plan.item] = true
			end
		end
	end
	local list = {}
	for id, q in pairs(need) do
		if q > 1e-9 then
			list[#list + 1] = { id = id, qty = q, plan = isPlan[id] or false }
		end
	end
	table.sort(list, function(a, b)
		if a.qty ~= b.qty then
			return a.qty > b.qty
		end
		return a.id < b.id
	end)
	return list
end

-- Steps merged into bands of one recipe: { from, to, recipe, crafts, cost, learned = {spells}, items = {ids} }.
local function bands(result)
	local out = {}
	for i = 1, #result.steps do
		local st = result.steps[i]
		local last = out[#out]
		local nextSkill = result.steps[i + 1] and result.steps[i + 1].skill or nil
		if last and last.recipe == st.recipe then
			last.crafts = last.crafts + st.crafts + (st.offPlanCrafts or 0)
			last.cost = last.cost + st.cost
		else
			last = { from = st.skill, recipe = st.recipe, crafts = st.crafts + (st.offPlanCrafts or 0), cost = st.cost,
				learned = {}, items = {} }
			out[#out + 1] = last
		end
		last.to = nextSkill
		for j = 1, #(st.learnedNow or {}) do
			last.learned[#last.learned + 1] = st.learnedNow[j]
		end
		for j = 1, #(st.purchases or {}) do
			last.items[#last.items + 1] = st.purchases[j].item
		end
	end
	return out
end

local function flagText(info, band, thin)
	local seen, list = {}, {}
	local function add(code)
		if not seen[code] then
			seen[code] = true
			list[#list + 1] = code
		end
	end
	local spells = { band.recipe }
	for i = 1, #band.learned do
		spells[#spells + 1] = band.learned[i]
	end
	for i = 1, #spells do
		local f = info.flags[spells[i]]
		for j = 1, #(f or {}) do
			add(f[j])
		end
	end
	for i = 1, #band.items do
		if thin[band.items[i]] then
			add("T")
		end
	end
	return table.concat(list, " ")
end

-- Collects { id, name, q } for the refs of one table (added to the card later, in section order). `name` must be
-- shown verbatim inside `cell`.
local function wantRef(refs, data, id, name, cell)
	if refs and type(id) == "number" and string.find(cell, name, 1, true) then
		local it = type(data.items) == "table" and data.items[id]
		refs[#refs + 1] = { id = id, name = name, q = type(it) == "table" and it.q or nil }
	end
end

local function stepsTable(result, info, to, thin, refs, data)
	local rows = {}
	local list = bands(result)
	for i = 1, #list do
		local b = list[i]
		local name = recipeName(info, b.recipe)
		local learnedOther = {}
		local learnsStep = false
		for j = 1, #b.learned do
			if b.learned[j] == b.recipe then
				learnsStep = true
			else
				learnedOther[#learnedOther + 1] = recipeName(info, b.learned[j])
			end
		end
		if learnsStep then
			name = name .. " (learn)"
		end
		if #learnedOther > 0 then
			name = name .. " + learn " .. table.concat(learnedOther, ", ")
		end
		local range = b.from .. "-" .. (b.to or to)
		local cell = clip(name, 120)
		rows[#rows + 1] = { range, cell, Util.fmt1(b.crafts), Util.money(b.cost), flagText(info, b, thin) }
		-- The crafted item is named in the cell only when the recipe carries the item's own name.
		local rec = info.recipes[b.recipe]
		local out = type(rec) == "table" and type(rec.o) == "table" and rec.o[1] or nil
		if out and itemName(data, out) == recipeName(info, b.recipe) then
			wantRef(refs, data, out, itemName(data, out), cell)
		end
		if #rows == 200 then
			break
		end
	end
	return { columns = { "Skill", "Recipe", "Crafts", "Cost", "Flags" }, rows = rows }
end

local function shoppingTable(ctx, list, thin, refs)
	local data = ctx.data
	local rows, items = {}, {}
	for i = 1, min(#list, 200) do
		local e = list[i]
		items[i] = e.id
		local entry = Prices.best(ctx.prices, data, e.id, ctx.now)
		local supply = entry and Prices.supply(entry, e.qty) or "unknown"
		if supply == "thin" then
			thin[e.id] = true
		end
		local cell = clip(itemName(data, e.id) .. (e.plan and " (plan)" or ""), 120)
		wantRef(refs, data, e.id, itemName(data, e.id), cell)
		rows[#rows + 1] = {
			cell,
			qtyText(e.qty),
			entry and Util.money(entry.unit) or "no price",
			Prices.sourceText(entry),
			Prices.ageText(entry, data),
			supply,
		}
	end
	-- the item of each row (5.1): the window draws its icon and the game's tooltip
	return { columns = { "Item", "Qty", "Unit", "Source", "Age", "Supply" }, rows = rows,
		items = #rows > 0 and items or nil }
end

-- Price impact of one plan's shopping list (stretch item 1): what buying the whole list at once costs above the
-- unit prices, from walking the order book of every item that has one. nil when no item on the list has a book.
-- The plan itself is chosen at unit prices; this is added afterwards and never changes the plan.
local function priceImpact(ctx, list, cp)
	local extra, walked, short = 0, 0, 0
	for i = 1, #list do
		if i % 25 == 0 then
			cp() -- a walk reads up to 50 rows; never under pcall
		end
		local w = Prices.walk(ctx.prices, ctx.data, list[i].id, list[i].qty, ctx.now)
		if w then
			walked = walked + 1
			extra = extra + max(0, w.cost - w.base)
			if w.short then
				short = short + 1
			end
		end
	end
	if walked == 0 then
		return nil
	end
	return { extra = extra, walked = walked, short = short, items = #list }
end

local function impactLine(impact)
	local where = format("order book read for %d of %d item%s", impact.walked, impact.items,
		impact.items == 1 and "" or "s")
	if impact.short > 0 then
		return format("Price impact: at least +%s if you buy the whole list at once (%s; the scanned price levels "
			.. "cover less than you need for %d item%s).", Util.money(impact.extra), where, impact.short,
			impact.short == 1 and "" or "s")
	end
	if Util.round(impact.extra) <= 0 then
		return format("Price impact: none at these quantities (%s).", where)
	end
	return format("Price impact: +%s if you buy the whole list at once (%s).", Util.money(impact.extra), where)
end

local function rangeText(p, money)
	if not p then
		return "unknown"
	end
	if money then
		return Util.money(p.p10) .. " to " .. Util.money(p.p90)
	end
	return Util.fmt1(p.p10) .. " to " .. Util.fmt1(p.p90)
end

local function learnCosts(result)
	local sum = 0
	for i = 1, #result.steps do
		sum = sum + (result.steps[i].learnCost or 0)
	end
	return sum
end

-- How far a result may be from the optimum of its objective, as text, or nil when it is proven optimal.
local function gapText(result, objective)
	if result.exact then
		return nil
	end
	local lb = result.lowerBound
	if not finite(lb) then
		return "best plan found, not proven cheapest (no useful lower bound)"
	end
	local gap = result.objective - lb
	if objective == "crafts" then
		-- The objective is copper + W * crafts, so the gap bounds crafts and, at equal crafts, gold.
		return "best plan found, not proven fewest crafts: at most " .. Util.fmt1(max(0, gap / W))
			.. " crafts above the best possible (at equal crafts, at most " .. Util.money(max(0, gap)) .. " more gold)"
	end
	return "best plan found, not proven cheapest: at most " .. Util.money(max(0, gap)) .. " above the cheapest possible"
end

local function summaryLines(result, sim, objective, impact)
	if not result.feasible then
		return { result.budgetExhausted and "No plan found within the search budget." or "No plan reaches the target." }
	end
	local lines = {
		"Expected gold: " .. Util.money(result.gold),
		"Gold P10 to P90: " .. rangeText(sim and sim.gold, true),
		"Expected crafts: " .. Util.fmt1(result.crafts),
		"Crafts P10 to P90: " .. rangeText(sim and sim.crafts, false),
		"Learn costs: " .. Util.money(learnCosts(result)),
	}
	local gap = gapText(result, objective)
	lines[#lines + 1] = gap and ("Search: " .. gap) or "Search: exact (proven optimal under the model)"
	if impact then
		lines[#lines + 1] = clip(impactLine(impact), 400)
	end
	return lines
end

local function simulate(ctx, problem, result)
	if not result.feasible then
		return nil
	end
	local limits = type(ctx.limits) == "table" and ctx.limits or {}
	local sim = Optimiser.simulate(problem, result.plan, limits.simRuns or 500, limits.simSeed or 20261123)
	return sim
end

local function copyProblem(problem, objective)
	local out = {}
	for k, v in pairs(problem) do
		out[k] = v
	end
	out.objective = objective
	return out
end

local function solve(problem)
	local result, err = Optimiser.solve(problem)
	if not result then
		return nil, err
	end
	return result
end

-- The other objective's plan, priced under `problem`, when it beats the result of an unproven solve of `problem`
-- (one that found no plan counts as worse); else nil. It keeps the solve's lower bound (still valid: it bounds
-- every plan of the problem), so the stated gap only shrinks, and it is exact only when it meets that bound.
local function adopt(problem, result, other)
	if result.exact or not other.feasible then
		return nil
	end
	local ev = Optimiser.evaluate(problem, other.plan)
	if not ev or not ev.feasible or ev.objective >= result.objective then
		return nil
	end
	local lb = result.lowerBound
	ev.exact = finite(lb) and lb >= ev.objective - 1e-9 * max(1, math.abs(ev.objective)) or false
	ev.lowerBound = lb
	ev.budgetExhausted = result.budgetExhausted
	ev.labelsPeak = result.labelsPeak
	ev.labelsCreated = result.labelsCreated
	ev.work = result.work
	return ev
end

local function sourcesFor(ctx, card, info, results)
	local data = ctx.data
	local src = Cards.dataSource(ctx)
	if src then
		card.sources[#card.sources + 1] = src
	end
	-- price sources used by the plans, with the oldest age of each
	local oldest, client = {}, false
	local average, averages = {}, 0 -- items priced by a TSM average, counted once
	local aged, old = {}, 0 -- items priced by a market price more than Prices.OLD old, counted once
	for r = 1, #results do
		local res = results[r]
		if res and res.feasible then
			local list = shopping(res, info)
			for i = 1, #list do
				local e = Prices.best(ctx.prices, data, list[i].id, ctx.now)
				if e then
					local key = Prices.sourceKey(e)
					if Prices.isAverage(e) and not average[list[i].id] then
						average[list[i].id] = true
						averages = averages + 1
					end
					if Prices.isOld(e) and not aged[list[i].id] then
						aged[list[i].id] = true
						old = old + 1
					end
					if e.client then
						client = true
					elseif type(e.age) == "number" then
						oldest[key] = max(oldest[key] or 0, e.age)
					else
						oldest[key] = oldest[key] or 0
					end
				end
			end
		end
	end
	local names = Util.sortedKeys(oldest)
	for i = 1, #names do
		card.sources[#card.sources + 1] = Prices.cardSource("Prices: ", names[i], oldest[names[i]], ctx.prices)
	end
	if client then
		card.sources[#card.sources + 1] = { name = "Client vendor prices", note = "client price, vendor not confirmed" }
	end
	local lb, wt = false, false
	for r = 1, #results do
		local res = results[r]
		for i = 1, #(res and res.steps or {}) do
			local st = res.steps[i]
			local spells = { st.recipe }
			for j = 1, #(st.learnedNow or {}) do
				spells[#spells + 1] = st.learnedNow[j]
			end
			for j = 1, #spells do
				local s = info.learnSource[spells[j]]
				lb = lb or s == "benchmark"
				wt = wt or s == "whatstraining"
			end
		end
	end
	if lb then
		card.sources[#card.sources + 1] = { name = "Benchmark route (Wowhead guide, hand transcription)",
			note = "Wowhead guide 4 Nov 2026, hand transcription, secondary" }
	end
	if wt then
		card.sources[#card.sources + 1] = { name = "What's Training data (MIT)", note = "secondary" }
	end
	local cap = info.captured
	if cap.recipes and type(cap.recipes.at) == "number" then
		card.sources[#card.sources + 1] = { name = "Profession window capture", age = max(0, ctx.now - cap.recipes.at) }
	end
	if cap.trainer and type(cap.trainer.at) == "number" then
		card.sources[#card.sources + 1] = { name = "Trainer capture", age = max(0, ctx.now - cap.trainer.at) }
	end
	return averages, old
end

local function trainingLines(ctx, info, warnings)
	local ranks = type(ctx.data.ranks) == "table" and ctx.data.ranks.list or nil
	local lines = {}
	for i = 1, #(ranks or {}) do
		local r = ranks[i]
		if type(r) == "table" and type(r.trainAt) == "number" and info.from <= r.trainAt and r.trainAt < info.to then
			lines[#lines + 1] = format("Train %s at skill %d (character level %s, cost unknown; reported, unverified)",
				tostring(r.name), r.trainAt, tostring(r.level))
			if type(info.level) == "number" and type(r.level) == "number" and info.level < r.level then
				warnings[#warnings + 1] = format("%s training needs character level %d (reported); you are level %d.",
					tostring(r.name), r.level, info.level)
			end
		end
	end
	return lines
end

local function excludedLines(info)
	local lines = {}
	local byReason, order = {}, {}
	for i = 1, #info.excluded do
		local e = info.excluded[i]
		if not byReason[e.reason] then
			byReason[e.reason] = {}
			order[#order + 1] = e.reason
		end
		local list = byReason[e.reason]
		list[#list + 1] = tostring(e.name or ("Spell " .. e.spell))
	end
	table.sort(order, Util.bytesLess)
	lines[#lines + 1] = format("Recipes left out: %d in range (listed below), %d outside %d-%d.", #info.excluded,
		info.outOfRange, info.from, info.to)
	for i = 1, #order do
		local names = byReason[order[i]]
		lines[#lines + 1] = clip(format("Left out (%s): %s", order[i], table.concat(names, ", ")), 400)
	end
	return lines
end

local function noPriceNames(ctx, info)
	local ids = Util.sortedKeys(info.noPrice)
	local names = {}
	for i = 1, min(#ids, 8) do
		names[#names + 1] = itemName(ctx.data, ids[i])
	end
	return #ids, table.concat(names, ", ")
end

local function missingPlanCard(ctx, info, result)
	local title = clip(format("%s %d to %d", info.name, info.from, info.to), 120)
	if result and result.budgetExhausted then
		return Cards.missing(ctx, title, "I could not find a plan within the search budget.",
			"Ask for a shorter range (for example 50 points), or ask the helper, which searches longer.")
	end
	local n, names = noPriceNames(ctx, info)
	local what = "No recipe sequence reaches " .. info.to .. " with the prices I have."
	if n > 0 then
		what = what .. " " .. n .. " reagents have no price: " .. names .. (n > 8 and ", ..." or "") .. "."
	end
	return Cards.missing(ctx, title, what,
		"Open the auction house in the game and click Scan prices in the addon's window, then ask again. Opening "
			.. "your profession window and a trainer also helps.")
end

local function actionsFor(ctx, card, info, gold, crafts, notes)
	local data = ctx.data
	if gold and gold.feasible then
		local list = shopping(gold, info)
		local items = {}
		for i = 1, min(#list, 100) do
			items[#items + 1] = { name = clip(itemName(data, list[i].id), 120), qty = max(1, ceil(list[i].qty - 1e-9)) }
		end
		if #items > 0 then
			card.actions[#card.actions + 1] = {
				type = "auctionator_list",
				label = "Auctionator list",
				requires = "Auctionator",
				data = { name = clip(format("Oracle: %s %d-%d", info.name, info.from, info.to), 60), items = items },
			}
		end
	end
	local qty, ids = {}, {}
	for _, res in ipairs({ gold, crafts }) do
		if res and res.feasible then
			local list = shopping(res, info)
			for i = 1, #list do
				local id = list[i].id
				local q = list[i].plan and 1 or list[i].qty
				if not qty[id] then
					ids[#ids + 1] = id
					qty[id] = q
				elseif q > qty[id] then
					qty[id] = q
				end
			end
		end
	end
	table.sort(ids, function(a, b)
		if qty[a] ~= qty[b] then
			return qty[a] > qty[b]
		end
		return a < b
	end)
	local scan = {}
	for i = 1, min(#ids, 80) do
		scan[i] = ids[i]
	end
	if #ids > 80 then
		notes[#notes + 1] = (#ids - 80) .. " items were left out of the scan list (at most 80)."
	end
	if #scan > 0 then
		card.actions[#card.actions + 1] = { type = "scan", label = "Scan prices", data = { items = scan } }
	end
end

local function summaryData(result, sim, impact)
	if not result or not result.feasible then
		return { feasible = false }
	end
	local out = { feasible = true, gold = result.gold, crafts = result.crafts, exact = result.exact }
	if finite(result.lowerBound) then
		out.lowerBound = result.lowerBound
	end
	if sim then
		out.range = { goldP10 = sim.gold.p10, goldP90 = sim.gold.p90, craftsP10 = sim.crafts.p10,
			craftsP90 = sim.crafts.p90 }
	end
	if impact then
		out.impact = impact.extra
	end
	return out
end

-- Profession.plan(ctx, args) -> card, data (contract 11.3).
function Profession.plan(ctx, args)
	args = args or {}
	local problem, info = ProfessionProblem.build(ctx, args, "gold")
	if not problem then
		return Cards.missing(ctx, info.title, info.what, info.how), {}
	end
	local gold, gerr = solve(problem)
	if not gold then
		return Cards.fail(ctx, "The profession planner could not solve this problem: " .. tostring(gerr and gerr.message)), {}
	end
	if not gold.feasible then
		return missingPlanCard(ctx, info, gold), { feasible = false, from = info.from, to = info.to }
	end
	local craftsProblem = copyProblem(problem, "crafts")
	local crafts = solve(craftsProblem)
	if crafts then
		-- Both solves return plans of the same problem. When one stopped on its budget, the other's plan can be better
		-- on its objective; each column then shows that plan, so neither is worse than one the planner holds.
		local g2 = adopt(problem, gold, crafts)
		local c2 = adopt(craftsProblem, crafts, gold)
		gold, crafts = g2 or gold, c2 or crafts
	end
	-- ctx.checkpoint between the phases of the card (each is bounded by the plan's length), never under pcall.
	local cp = ctx.checkpoint or function() end
	local goldSim = simulate(ctx, problem, gold)
	cp()
	local craftsSim = crafts and simulate(ctx, craftsProblem, crafts) or nil
	cp()

	local card = Cards.new(ctx, "profession", clip(format("%s %d to %d", info.name, info.from, info.to), 120))
	local warnings = {}
	for i = 1, #info.warnings do
		warnings[#warnings + 1] = info.warnings[i]
	end

	-- Shopping lists first: each plan's list marks thin supply on that plan's steps.
	local thinGold, thinCrafts = {}, {}
	local goldList = shopping(gold, info)
	local refs = { goldSteps = {}, craftsSteps = {}, goldShop = {}, craftsShop = {} }
	local goldShop = shoppingTable(ctx, goldList, thinGold, refs.goldShop)
	cp()
	local goldImpact = priceImpact(ctx, goldList, cp)
	cp()
	local craftsList = crafts and crafts.feasible and shopping(crafts, info) or nil
	local craftsShop = craftsList and shoppingTable(ctx, craftsList, thinCrafts, refs.craftsShop) or nil
	cp()
	local craftsImpact = craftsList and priceImpact(ctx, craftsList, cp) or nil
	cp()

	card.sections[#card.sections + 1] = { heading = "Summary", columns = {
		{ heading = "Lowest gold", lines = summaryLines(gold, goldSim, "gold", goldImpact) },
		{ heading = "Fewest crafts", lines = crafts and summaryLines(crafts, craftsSim, "crafts", craftsImpact)
			or { "No plan." } },
	} }
	local noRows = { columns = { "Skill", "Recipe", "Crafts", "Cost", "Flags" }, rows = {} }
	local goldSteps = stepsTable(gold, info, info.to, thinGold, refs.goldSteps, ctx.data)
	cp()
	local craftsSteps = noRows
	if crafts and crafts.feasible then
		craftsSteps = stepsTable(crafts, info, info.to, thinCrafts, refs.craftsSteps, ctx.data)
	end
	cp()
	card.sections[#card.sections + 1] = { heading = "Steps", columns = {
		{ heading = "Lowest gold", table = goldSteps },
		{ heading = "Fewest crafts", table = craftsSteps },
	} }
	card.sections[#card.sections + 1] = { heading = "Shopping list", columns = {
		{ heading = "Lowest gold", table = goldShop },
		{ heading = "Fewest crafts", table = craftsShop
			or { columns = { "Item", "Qty", "Unit", "Source", "Age", "Supply" }, rows = {} } },
	} }
	for _, group in ipairs({ refs.goldSteps, refs.craftsSteps, refs.goldShop, refs.craftsShop }) do
		for _, r in ipairs(group) do
			Cards.addRef(card, "item", r.id, r.name, r.q)
		end
	end
	local training = trainingLines(ctx, info, warnings)
	if #training > 0 then
		card.sections[#card.sections + 1] = { heading = "Training", lines = training }
	end

	local notes = {}
	local rule = ctx.rules and ctx.rules.skillUp or "classic-linear-v1"
	notes[#notes + 1] = RULE_NOTE[rule] or ("Skill-up rule: " .. tostring(rule) .. " (assumption)")
	local function searchNote(label, res, objective)
		if not res or not res.feasible then
			return
		end
		local gap = gapText(res, objective)
		if gap then
			local how = res.budgetExhausted and "search budget reached" or ("label cap " .. tostring(problem.maxLabels))
			notes[#notes + 1] = format("Search (%s): %s (%s).", label, gap, how)
			warnings[#warnings + 1] = clip(format("The %s plan is the best found, not proven optimal (%s).", label, how), 300)
		else
			notes[#notes + 1] = format("Search (%s): exact.", label)
		end
	end
	searchNote("lowest gold", gold, "gold")
	searchNote("fewest crafts", crafts, "crafts")
	if goldImpact or craftsImpact then
		notes[#notes + 1] = "Price impact: the plan is chosen at unit prices; what the whole shopping list costs above "
			.. "them is added afterwards from the scanned order book. Items without an order book are not counted."
	else
		notes[#notes + 1] = "Order-book depth unknown."
	end
	notes[#notes + 1] = "Vendor value of crafted items is credited; auction resale is ignored."
	notes[#notes + 1] = "Assumed: recipes you have not learned are learnable as flagged in the Flags column; rank "
		.. "training is outside the plan (see Training)."
	notes[#notes + 1] = FLAG_LEGEND
	local excl = excludedLines(info)
	for i = 1, #excl do
		notes[#notes + 1] = excl[i]
	end
	local nNo, noNames = noPriceNames(ctx, info)
	if nNo > 0 then
		notes[#notes + 1] = clip(format("%d reagents have no price and cannot be bought: %s%s.", nNo, noNames,
			nNo > 8 and ", ..." or ""), 400)
	end
	cp()
	actionsFor(ctx, card, info, gold, crafts, notes)
	cp()
	local lines = {}
	for i = 1, min(#notes, 60) do
		lines[i] = clip(notes[i], 400)
	end
	card.sections[#card.sections + 1] = { heading = "Notes", lines = lines }

	local averages, old = sourcesFor(ctx, card, info, { gold, crafts })
	cp()
	if Prices.averagesWarning(averages) then
		warnings[#warnings + 1] = Prices.averagesWarning(averages)
	end
	if Prices.oldWarning(old) then
		warnings[#warnings + 1] = Prices.oldWarning(old)
	end
	if goldSim and goldSim.failedRuns > 0 then
		warnings[#warnings + 1] = goldSim.failedRuns .. " simulated runs could not get a reagent."
	end
	for i = 1, min(#warnings, 20) do
		card.warnings[#card.warnings + 1] = clip(warnings[i], 300)
	end

	local data = {
		profession = info.name,
		from = info.from,
		to = info.to,
		exact = gold.exact and (crafts == nil or not crafts.feasible or crafts.exact) or false,
		gold = summaryData(gold, goldSim, goldImpact),
		crafts = summaryData(crafts, craftsSim, craftsImpact),
	}
	return card, data
end

-- The forced map of a route: forced[s] = spell for from <= s < to of each band.
function Profession.forcedMap(route)
	local forced, include = {}, {}
	for _, band in ipairs(route.bands or {}) do
		include[band.spell] = true
		for s = band.from, band.to - 1 do
			forced[s] = band.spell
		end
	end
	return forced, include
end

-- Profession.benchmark(ctx, route) -> { free, forced, problem, forcedProblem, info, statedCrafts } or nil, err.
-- Both problems include every route recipe, so the free recipe set is a superset of the forced one.
function Profession.benchmark(ctx, route)
	if type(route) ~= "table" or type(route.bands) ~= "table" then
		return nil, { code = "no_route", message = "no benchmark route" }
	end
	local forced, include = Profession.forcedMap(route)
	local args = { profession = route.profession }
	local opts = { include = include, from = route.from, to = route.to }
	local problem, info = ProfessionProblem.build(ctx, args, "gold", opts)
	if not problem then
		return nil, { code = "missing", message = info.what }
	end
	local fopts = { include = include, from = route.from, to = route.to, forced = forced }
	local forcedProblem = ProfessionProblem.build(ctx, args, "gold", fopts)
	local stated = 0
	for _, band in ipairs(route.bands) do
		stated = stated + (band.statedCrafts or 0)
	end
	local free, ferr = Optimiser.solve(problem)
	if not free then
		return nil, ferr
	end
	local forcedResult, err = Optimiser.solve(forcedProblem)
	if not forcedResult then
		return nil, err
	end
	return { free = free, forced = forcedResult, problem = problem, forcedProblem = forcedProblem, info = info,
		statedCrafts = stated }
end

