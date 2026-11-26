local _, ns = ...
ns.ProfessionProblem = ns.ProfessionProblem or {}
local ProfessionProblem = ns.ProfessionProblem
local Util = ns.Util
local Rules = ns.Rules
local Prices = ns.Prices

-- Builds the optimiser problem (docs/optimiser-model.md) for one profession from the baked data, the snapshot and
-- the price book (contract 11.2).
--
--   ProfessionProblem.build(ctx, args, objective, opts) -> problem, info | nil, missing
--
-- args = { profession = name, from = int?, target = int? }; opts = { forced = {[skill] = spell}?,
-- include = {[spell] = true}?, from = int?, to = int?, noSnapshot = bool? } (from/to override args for the
-- benchmark). `missing` = { title, what, how } for Cards.missing.
--
-- info = { skillLine, name, from, to, flags = {[spell] = {code, ...}}, learnSource = {[spell] = source},
--          excluded = {{spell, name, reason}} (in range only, spell ascending), outOfRange = n,
--          warnings = {...}, recipes = {[spell] = baked record}, priceIds = {...}, noPrice = {[item] = true},
--          captured = { recipes = record?, trainer = record? }, level = n? }
--
-- Learnability order (11.2 step 5): known (in the recipe capture, or a trainer service in state "used"), trainer
-- capture, plan item, benchmark band start (LB), What's Training (WT), else learnable at yellow (L?). Flags: LB,
-- WT, L?, C?, PV?, TH, LV, $? (a reagent with no price that no recipe of the problem makes).

local floor, min = math.floor, math.min

local CAP = 300

local function tableOr(t)
	return type(t) == "table" and t or nil
end

local function isInt(x)
	return type(x) == "number" and x == floor(x) and x > -2 ^ 53 and x < 2 ^ 53
end

-- Work budget of one solve (Optimiser maxWork) when ctx.limits.maxWork is not set, per ctx.host, so no call can
-- run without end. Measured on LuaJIT: the companion's 1,000,000 units stop a solve in about 1 to 3 s; the game's
-- 100,000 in well under a second of LuaJIT time (several times that in the client's Lua 5.1, spread over frames by
-- ctx.checkpoint). The greedy first search and the bound tables come on top (tens of thousands of units on a full
-- line). Unknown hosts get the game's figure.
ProfessionProblem.MAX_WORK = { companion = 1000000, game = 100000 }

-- skillLine, profession record for a name matched without case.
function ProfessionProblem.line(data, name)
	if type(name) ~= "string" or type(data) ~= "table" or type(data.professions) ~= "table" then
		return nil
	end
	local want = string.lower(Util.trim(name))
	local keys = Util.sortedKeys(data.professions)
	for i = 1, #keys do
		local p = data.professions[keys[i]]
		if type(p) == "table" and type(p.name) == "string" and string.lower(p.name) == want then
			return keys[i], p
		end
	end
	return nil
end

-- The entry of a snapshot `bySkillLine` list for one line.
local function byLine(part, sl)
	local list = tableOr(part) and tableOr(part.bySkillLine)
	if not list then
		return nil
	end
	for i = 1, #list do
		if type(list[i]) == "table" and list[i].skillLine == sl then
			return list[i]
		end
	end
	return nil
end

local function snapSkill(snap, sl)
	local profs = tableOr(snap) and tableOr(snap.professions)
	local list = profs and tableOr(profs.list)
	if not list then
		return nil
	end
	for i = 1, #list do
		local p = list[i]
		if type(p) == "table" and p.skillLine == sl and isInt(p.skill) then
			return p.skill
		end
	end
	return nil
end

local function hotfixFor(data, sl, spell, field)
	local list = tableOr(data.hotfixes)
	if not list then
		return nil
	end
	for i = 1, #list do
		local h = list[i]
		if type(h) == "table" and h.sl == sl and h.spell == spell and h.field == field and isInt(h.value) then
			return h.value
		end
	end
	return nil
end

local function addFlag(flags, spell, code)
	local list = flags[spell]
	if not list then
		list = {}
		flags[spell] = list
	end
	for i = 1, #list do
		if list[i] == code then
			return
		end
	end
	list[#list + 1] = code
end

local function contains(list, value)
	if type(list) ~= "table" then
		return false
	end
	for i = 1, #list do
		if list[i] == value then
			return true
		end
	end
	return false
end

-- Thresholds after capture and hotfix overrides (11.2 step 3). Returns y, g, th (true when the TH flag applies).
local function thresholds(data, sl, spell, r, cap, capSkill)
	local y = hotfixFor(data, sl, spell, "y") or r.y
	local clientG = hotfixFor(data, sl, spell, "g") or r.g
	local g = clientG
	local th = false
	if cap then
		if isInt(cap.grey) and cap.grey > y then
			g = cap.grey
		end
		if isInt(cap.grey) and cap.grey ~= clientG then
			th = true
		end
		if type(cap.difficulty) == "string" and isInt(capSkill) and type(y) == "number" and type(g) == "number"
			and Rules.colour(y, g, capSkill) ~= cap.difficulty then
			th = true
		end
	end
	return y, g, th
end

-- The first band of the benchmark route that uses a spell.
local function bandStart(route, spell)
	local bands = tableOr(route) and tableOr(route.bands)
	if not bands then
		return nil
	end
	for i = 1, #bands do
		local b = bands[i]
		if type(b) == "table" and b.spell == spell and isInt(b.from) then
			return b.from
		end
	end
	return nil
end

local function trainerService(trainer, spell)
	local services = tableOr(trainer) and tableOr(trainer.services)
	if not services then
		return nil
	end
	for i = 1, #services do
		local sv = services[i]
		if type(sv) == "table" and sv.spell == spell and isInt(sv.skillReq) then
			return sv
		end
	end
	return nil
end

-- Learnability (11.2 step 5). Returns { source, learnAt, learnCost, known, flags = {...} } or nil, reason.
local function learnability(ctx, data, spell, r, y, env)
	if env.known[spell] then
		return { source = "known", learnAt = 1, learnCost = 0, known = true, flags = {} }
	end
	local sv = trainerService(env.trainer, spell)
	if sv then
		local flags = {}
		if isInt(sv.levelReq) and isInt(env.level) and env.level < sv.levelReq then
			flags[#flags + 1] = "LV"
		end
		return { source = "trainer", learnAt = sv.skillReq, learnCost = isInt(sv.cost) and sv.cost or 0, flags = flags,
			levelReq = sv.levelReq }
	end
	local keep = env.include[spell] or env.forcedSet[spell]
	local plan = tableOr(r.plan)
	if plan and isInt(plan.skill) then
		local cost, flags
		if plan.bind == 0 then
			local e = Prices.best(ctx.prices, data, plan.item, ctx.now)
			if e then
				cost = e.unit
				flags = {}
			end
		end
		if not cost and tableOr(data.vendorSold) and data.vendorSold[plan.item] and isInt(plan.buy) then
			cost, flags = plan.buy, {}
		end
		if not cost and isInt(plan.buy) and plan.buy > 0 then
			cost, flags = plan.buy, { "PV?" }
		end
		if cost then
			return { source = "plan", learnAt = plan.skill, learnCost = cost, flags = flags, planItem = plan.item }
		end
		if not keep then
			return nil, "plan source unknown"
		end
	end
	local start = bandStart(env.route, spell)
	if start then
		return { source = "benchmark", learnAt = start, learnCost = 0, flags = { "LB", "C?" } }
	end
	local wt = tableOr(r.wt)
	if wt and isInt(wt.skill) then
		if isInt(wt.cost) and contains(wt.src, "trainer") then
			return { source = "whatstraining", learnAt = wt.skill, learnCost = wt.cost, flags = { "WT" } }
		end
		return { source = "whatstraining", learnAt = wt.skill, learnCost = 0, flags = { "WT", "C?" } }
	end
	return { source = "none", learnAt = y, learnCost = 0, flags = { "L?", "C?" } }
end

local function missingCard(title, what, how)
	return { title = title, what = what, how = how }
end

function ProfessionProblem.build(ctx, args, objective, opts)
	args, opts = args or {}, opts or {}
	local data = tableOr(ctx.data)
	if not data or not tableOr(data.professions) then
		return nil, missingCard("No profession data", "The built-in game data did not load, so I cannot plan a profession.",
			"Enable the Azeroth Oracle Data addon and reload.")
	end
	local sl, prof = ProfessionProblem.line(data, args.profession)
	if not sl then
		return nil, missingCard("Unknown profession", "I do not know a profession called " ..
			Util.utf8Cut(tostring(args.profession), 40) .. ".", "Use the name shown in the game, for example Blacksmithing.")
	end
	local name = prof.name
	local warnings = {}
	local snap = not opts.noSnapshot and tableOr(ctx.snapshot) or nil

	-- 2 range
	local from = opts.from or args.from
	if not isInt(from) then
		from = snapSkill(snap, sl)
		if not from then
			from = 1
			warnings[#warnings + 1] = "You have not learned " .. name .. "; planning from 1."
		end
	end
	local to = opts.to or args.target
	if not isInt(to) then
		to = min(from + 50, CAP)
	end
	if to <= from then
		return nil, missingCard(name .. ": nothing to plan", "The target skill " .. to .. " is not above the start skill "
			.. from .. ".", "Ask for a higher target, for example: plan " .. name .. " to " .. min(from + 50, 350) .. ".")
	end
	if to > CAP then
		warnings[#warnings + 1] = "Skill cap 300 is reported, not verified."
	end

	-- Captures
	local recCap = snap and byLine(snap.recipes, sl)
	local trainer = snap and byLine(snap.trainer, sl)
	local known, capBySpell = {}, {}
	if recCap and tableOr(recCap.known) then
		for i = 1, #recCap.known do
			local k = recCap.known[i]
			if type(k) == "table" and isInt(k.spell) then
				known[k.spell] = true
				capBySpell[k.spell] = k
			end
		end
	end
	-- A trainer service in state "used" is one the character has already learned (9.3). The recipe capture can be
	-- missing or older than the trainer visit, so such a recipe is known too (steps 4 and 5).
	local tsv = tableOr(trainer) and tableOr(trainer.services)
	if tsv then
		for i = 1, #tsv do
			local sv = tsv[i]
			if type(sv) == "table" and isInt(sv.spell) and sv.state == "used" then
				known[sv.spell] = true
			end
		end
	end
	local level = snap and tableOr(snap.character) and snap.character.level or nil
	local route = tableOr(data.benchmark) and data.benchmark[sl] or nil
	local include = tableOr(opts.include) or {}
	local forced = tableOr(opts.forced)
	local forcedSet = {}
	if forced then
		for _, spell in pairs(forced) do
			forcedSet[spell] = true
		end
	end
	local env = { known = known, trainer = trainer, level = level, route = route, include = include,
		forcedSet = forcedSet }

	-- 3 to 5, per recipe in id order
	local recipes = prof.recipes or {}
	local spells = Util.sortedKeys(recipes)
	local flags, learnSource, excluded = {}, {}, {}
	local entries = {}  -- spell -> { y, g, learn, th }
	local outOfRange = 0
	local makersOf = {} -- item -> spells (usable as makers), ascending
	local cp = ctx.checkpoint
	for i = 1, #spells do
		if cp and i % 128 == 0 then
			cp()
		end
		local spell = spells[i]
		local r = recipes[spell]
		if type(r) == "table" and type(r.y) == "number" and type(r.g) == "number" then
			local y, g, th = thresholds(data, sl, spell, r, capBySpell[spell], recCap and recCap.skill)
			local reason
			if r.suspect or y > g then
				reason = "suspect thresholds (yellow above grey)"
			elseif not isInt(r.k) or r.k < 1 then
				reason = "no skill-ups"
			elseif r.sod and not known[spell] then
				reason = "Season of Discovery"
			end
			local learn
			if not reason then
				local why
				learn, why = learnability(ctx, data, spell, r, y, env)
				reason = why
			end
			local learnAt = learn and learn.learnAt or y
			local inRange = (g > from and learnAt < to) or include[spell] or forcedSet[spell]
			if reason then
				if inRange then
					excluded[#excluded + 1] = { spell = spell, name = r.n, reason = reason }
				else
					outOfRange = outOfRange + 1
				end
			else
				entries[spell] = { y = y, g = g, learn = learn, th = th, inRange = inRange and true or false }
				if tableOr(r.o) and (learn.known or learn.learnAt < to) then
					local item = r.o[1]
					makersOf[item] = makersOf[item] or {}
					local list = makersOf[item]
					list[#list + 1] = spell
				end
			end
		end
	end

	-- 4 candidates: in range, plus makers of their reagents (recursively)
	local chosen, order = {}, {}
	local queue = {}
	for i = 1, #spells do
		local e = entries[spells[i]]
		if e and e.inRange then
			chosen[spells[i]] = true
			queue[#queue + 1] = spells[i]
		elseif e then
			outOfRange = outOfRange + 1
		end
	end
	local head = 1
	while head <= #queue do
		local r = recipes[queue[head]]
		head = head + 1
		local rg = tableOr(r.r) or {}
		for j = 1, #rg do
			local makers = makersOf[rg[j][1]]
			if makers then
				for a = 1, #makers do
					local m = makers[a]
					if not chosen[m] then
						chosen[m] = true
						queue[#queue + 1] = m
						if not entries[m].inRange then
							outOfRange = outOfRange - 1
						end
					end
				end
			end
		end
	end
	for i = 1, #spells do
		if chosen[spells[i]] then
			order[#order + 1] = spells[i]
		end
	end

	-- 6 problem
	local chance, rerr = Rules.get(ctx.rules and ctx.rules.skillUp or Rules.DEFAULT)
	if not chance then
		return nil, missingCard("Unknown skill-up rule", rerr.message, "Use classic-linear-v1.")
	end
	local itemSet, outputs = {}, {}
	local problemRecipes = {}
	for i = 1, #order do
		if cp and i % 64 == 0 then
			cp()
		end
		local spell = order[i]
		local r, e = recipes[spell], entries[spell]
		local reagents = {}
		local rg = tableOr(r.r) or {}
		for j = 1, #rg do
			reagents[#reagents + 1] = { item = rg[j][1], qty = rg[j][2] }
			itemSet[rg[j][1]] = true
		end
		local output
		if tableOr(r.o) and isInt(r.o[1]) and type(r.o[2]) == "number" and r.o[2] > 0 then
			output = { item = r.o[1], qty = r.o[2] }
			outputs[r.o[1]] = true
		end
		problemRecipes[#problemRecipes + 1] = {
			id = spell,
			learnAt = e.learn.learnAt,
			yellow = e.y,
			grey = e.g,
			skillUps = r.k,
			learnCost = e.learn.learnCost,
			known = e.learn.known == true,
			reagents = reagents,
			output = output,
		}
		learnSource[spell] = e.learn.source
		for f = 1, #e.learn.flags do
			addFlag(flags, spell, e.learn.flags[f])
		end
		if e.th then
			addFlag(flags, spell, "TH")
		end
	end
	local priceIds = Util.sortedKeys(itemSet)
	if cp then
		cp()
	end
	local price = Prices.table(ctx.prices, data, priceIds, ctx.now)
	if cp then
		cp()
	end
	local vendor = {}
	for id in pairs(itemSet) do
		vendor[id] = Prices.vendorValue(data, id)
	end
	for id in pairs(outputs) do
		vendor[id] = Prices.vendorValue(data, id)
	end
	local noPrice = {}
	for i = 1, #priceIds do
		local id = priceIds[i]
		if not price[id] and not makersOf[id] then
			noPrice[id] = true
		end
	end
	for i = 1, #problemRecipes do
		local pr = problemRecipes[i]
		for j = 1, #pr.reagents do
			if noPrice[pr.reagents[j].item] then
				addFlag(flags, pr.id, "$?")
			end
		end
	end
	if not recCap then
		warnings[#warnings + 1] = "Open your " .. name .. " window so I can see which recipes you know."
	end
	if not trainer then
		warnings[#warnings + 1] = "Visit a " .. name .. " trainer to read recipe costs."
	end

	local limits = tableOr(ctx.limits) or {}
	local problem = {
		from = from,
		to = to,
		objective = objective or "gold",
		recipes = problemRecipes,
		price = price,
		vendor = vendor,
		chance = chance,
		forced = forced,
		epsilon = 0,
		maxLabels = limits.maxLabels,
		maxWork = limits.maxWork or ProfessionProblem.MAX_WORK[ctx.host] or ProfessionProblem.MAX_WORK.game,
		checkpoint = ctx.checkpoint,
	}
	local info = {
		skillLine = sl,
		name = name,
		from = from,
		to = to,
		flags = flags,
		learnSource = learnSource,
		excluded = excluded,
		outOfRange = outOfRange,
		warnings = warnings,
		recipes = recipes,
		priceIds = priceIds,
		noPrice = noPrice,
		captured = { recipes = recCap, trainer = trainer },
		level = level,
		route = route,
	}
	return problem, info
end
