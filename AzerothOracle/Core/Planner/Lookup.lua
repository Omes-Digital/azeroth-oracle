local _, ns = ...
ns.Lookup = ns.Lookup or {}
local Lookup = ns.Lookup
local Util = ns.Util
local Json = ns.Json
local Cards = ns.Cards
local Prices = ns.Prices
local Gear = ns.Gear
local Training = ns.Training

local find, lower, gsub, format = string.find, string.lower, string.gsub, string.format
local floor, min = math.floor, math.min

-- Lookup (contract 11.7): recipes, items, quests (with chains and dungeon prequests), NPCs and class spells.

local COVERAGE = "Covers recipes, reagents and items used by recipes, gear and quests (client tables); quests, quest "
	.. "chains, givers, NPC positions, vendors and drops (ForeverDB, bundled); class trainer spells (What's Training "
	.. "data, secondary). Not covered: other items, quest objectives and texts, NPC titles, world-drop locations, "
	.. "spell effects, talents."

local KINDS = { "recipe", "item", "quest", "npc", "spell" }
local MAX_SECTIONS = 29 -- a card holds 30; the last one is the coverage line
local MAX_ACTIONS = 8
local SIDE = { [0] = "both factions", [1] = "Alliance", [2] = "Horde" }

local clip = Gear.clip

local function norm(s)
	s = lower(s)
	s = gsub(s, "^the ", "")
	return s
end

local function names(data, key)
	return type(data[key]) == "table" and data[key] or {}
end

-- Search ----------------------------------------------------------------------------------------------------

local function tick(st)
	st.n = st.n + 1
	if st.n % 256 == 0 and st.ctx.checkpoint then
		st.ctx.checkpoint()
	end
end

-- matched, exact for a name against the query.
local function nameMatch(st, name)
	if type(name) ~= "string" then
		return false, false
	end
	local n = norm(name)
	if n == st.qn then
		return true, true
	end
	return find(n, st.qn, 1, true) ~= nil, false
end

local function better(a, b)
	if a.exact ~= b.exact then
		return a.exact
	end
	if a.len ~= b.len then
		return a.len < b.len
	end
	return a.id < b.id
end

local function candidate(id, name, exact, extra)
	local c = extra or {}
	c.id, c.name, c.exact, c.len = id, name, exact, #name
	return c
end

local function searchRecipes(st)
	local data, out = st.data, {}
	local items = names(data, "items")
	for sl, prof in pairs(names(data, "professions")) do
		for spell, r in pairs(type(prof) == "table" and prof.recipes or {}) do
			tick(st)
			if type(r) == "table" and type(r.n) == "string" then
				local hit, exact
				if st.qid then
					hit = spell == st.qid or (r.o and r.o[1] == st.qid)
					exact = hit
				else
					local h1, e1 = nameMatch(st, r.n)
					local out1 = r.o and items[r.o[1]]
					local h2, e2 = false, false
					if out1 then
						h2, e2 = nameMatch(st, out1.n)
					end
					hit, exact = h1 or h2, e1 or e2
				end
				if hit then
					out[#out + 1] = candidate(spell, r.n, exact, { sl = sl, rec = r })
				end
			end
		end
	end
	return out
end

local function searchItems(st)
	local data, out = st.data, {}
	local items, gear = names(data, "items"), names(data, "gear")
	local function consider(id, rec)
		tick(st)
		if type(rec) == "table" and type(rec.n) == "string" then
			local hit, exact
			if st.qid then
				hit, exact = id == st.qid, id == st.qid
			else
				hit, exact = nameMatch(st, rec.n)
			end
			if hit then
				out[#out + 1] = candidate(id, rec.n, exact)
			end
		end
	end
	for id, rec in pairs(items) do
		consider(id, rec)
	end
	for id, rec in pairs(gear) do
		if not items[id] then
			consider(id, rec)
		end
	end
	return out
end

local function searchQuests(st)
	local out = {}
	for id, q in pairs(names(st.data, "quests")) do
		tick(st)
		if type(q) == "table" and type(q.n) == "string" then
			local hit, exact
			if st.qid then
				hit, exact = id == st.qid, id == st.qid
			else
				hit, exact = nameMatch(st, q.n)
			end
			if hit then
				out[#out + 1] = candidate(id, q.n, exact)
			end
		end
	end
	return out
end

local function searchNpcs(st)
	local out = {}
	for id, n in pairs(names(st.data, "npcs")) do
		tick(st)
		if type(n) == "table" and type(n.n) == "string" then
			local hit, exact
			if st.qid then
				hit, exact = id == st.qid, id == st.qid
			else
				hit, exact = nameMatch(st, n.n)
			end
			if hit then
				out[#out + 1] = candidate(id, n.n, exact)
			end
		end
	end
	return out
end

-- Class spells: one candidate per distinct spell name (or id), carrying every rank row that matches.
local function searchSpells(st)
	local byName, order = {}, {}
	for class, rows in pairs(names(st.data, "classSpells")) do
		for _, row in ipairs(type(rows) == "table" and rows or {}) do
			tick(st)
			local e = Training.entry(row)
			if e and type(e.id) == "number" and type(e.name) == "string" then
				local hit, exact
				if st.qid then
					hit, exact = e.id == st.qid, e.id == st.qid
				else
					hit, exact = nameMatch(st, e.name)
				end
				if hit then
					local key = lower(e.name)
					local c = byName[key]
					if not c then
						c = candidate(e.id, e.name, exact, { rows = {} })
						byName[key] = c
						order[#order + 1] = c
					elseif e.id < c.id then
						c.id = e.id
					end
					c.rows[#c.rows + 1] = { class = class, e = e }
				end
			end
		end
	end
	return order
end

local SEARCH = {
	recipe = searchRecipes, item = searchItems, quest = searchQuests, npc = searchNpcs, spell = searchSpells,
}

-- Card parts -------------------------------------------------------------------------------------------------

local function pos(npcLike)
	return Util.fmt1(npcLike.x / 10) .. ", " .. Util.fmt1(npcLike.y / 10)
end

local function clampCoord(v)
	v = floor(v)
	if v < 0 then
		return 0
	elseif v > 10000 then
		return 10000
	end
	return v
end

-- A card holds 8 actions (5.1). On a full card a TomTom waypoint is not added, and any other action takes the place
-- of the last TomTom waypoint: map_show works for every player, the waypoint only with TomTom. With no waypoint
-- left to give way, the action is left out.
local function addAction(st, action)
	local actions = st.card.actions
	if #actions >= MAX_ACTIONS then
		if action.type == "tomtom_waypoint" then
			return
		end
		local last
		for i = #actions, 1, -1 do
			if actions[i].type == "tomtom_waypoint" then
				last = i
				break
			end
		end
		if not last then
			return
		end
		table.remove(actions, last)
	end
	actions[#actions + 1] = action
end

-- A spot on a uiMap gets two actions with the same data: map_show first, then the TomTom waypoint.
local function addWaypoint(st, title, loc)
	if loc and loc.k == "u" and type(loc.x) == "number" and type(loc.y) == "number" and type(loc.map) == "number" then
		local function spot()
			return { title = clip(title, 120), map = loc.map, x = clampCoord(loc.x * 10), y = clampCoord(loc.y * 10) }
		end
		addAction(st, { type = "map_show", label = clip("Show on map: " .. title, 40), data = spot() })
		addAction(st, {
			type = "tomtom_waypoint",
			label = clip("Waypoint: " .. title, 40),
			requires = "TomTom",
			data = spot(),
		})
	end
end

-- Refs of one section (contract 5.1): collected while the section is built, added to the card only when the section
-- is. `name` must occur verbatim in `shown`, the text the card displays for it; otherwise (clipped) it is skipped.
local function mention(pending, shown, refType, id, name, quality)
	if type(name) == "string" and name ~= "" and string.find(shown, name, 1, true) then
		pending[#pending + 1] = { refType, id, name, quality }
	end
end

local function itemQuality(data, id)
	local it, g = names(data, "items")[id], names(data, "gear")[id]
	return (it and it.q) or (g and g.q) or nil
end

local function addSection(st, section, pending)
	if #st.card.sections < MAX_SECTIONS then
		st.card.sections[#st.card.sections + 1] = section
		for _, r in ipairs(pending or {}) do
			Cards.addRef(st.card, r[1], r[2], r[3], r[4])
		end
		return true
	end
	st.truncated = true
	return false
end

local function snapshotPart(st, key)
	local snap = st.ctx.snapshot
	return type(snap) == "table" and snap[key] or nil
end

local function isKnownRecipe(st, sl, spell)
	local part = snapshotPart(st, "recipes")
	for _, line in ipairs(part and part.bySkillLine or {}) do
		if line.skillLine == sl then
			for _, k in ipairs(line.known or {}) do
				if k.spell == spell then
					return true, k, line
				end
			end
		end
	end
	return false
end

-- y and g after hotfixes and captured values (11.2 step 3).
local function thresholds(st, sl, spell, r)
	local data = st.data
	local y, g = r.y, r.g
	local hy, hg
	for _, h in ipairs(type(data.hotfixes) == "table" and data.hotfixes or {}) do
		if h.sl == sl and h.spell == spell then
			if h.field == "y" then
				hy = h.value
			elseif h.field == "g" then
				hg = h.value
			end
		end
	end
	y = hy or y
	local _, known = isKnownRecipe(st, sl, spell)
	if known and Util.isInteger(known.grey) and y and known.grey > y then
		g = known.grey
	else
		g = hg or g
	end
	return y, g
end

local function trainerService(st, sl, spell, r)
	local part = snapshotPart(st, "trainer")
	for _, line in ipairs(part and part.bySkillLine or {}) do
		if line.skillLine == sl then
			for _, s in ipairs(line.services or {}) do
				if s.spell == spell or (s.mapped ~= "none" and type(s.name) == "string" and lower(s.name) == lower(r.n)) then
					return s
				end
			end
		end
	end
	return nil
end

local function learnLine(st, sl, spell, r)
	local data = st.data
	local s = trainerService(st, sl, spell, r)
	if s then
		return format("Learn: trainer, needs skill %d, level %d, cost %s (read from your trainer visit)", s.skillReq or 0,
			s.levelReq or 0, Util.money(s.cost or 0))
	end
	if type(r.plan) == "table" and r.plan.item then
		local p = r.plan
		local parts = {}
		for i, src in ipairs(type(data.sources) == "table" and data.sources[p.item] or {}) do
			if i > 2 then
				break
			end
			local kind, where, detail = Gear.describeSource(data, src)
			parts[#parts + 1] = kind .. " " .. detail .. " (" .. where .. ")"
		end
		local line = format("Learn: plan %s, needs skill %s", Gear.itemName(data, p.item), tostring(p.skill or "?"))
		if #parts > 0 then
			line = line .. "; " .. table.concat(parts, "; ")
		end
		if type(p.buy) == "number" and p.buy > 0 then
			line = line .. "; buy price " .. Util.money(p.buy)
		end
		return line
	end
	local route = type(data.benchmark) == "table" and data.benchmark[sl]
	for _, band in ipairs(route and route.bands or {}) do
		if band.spell == spell then
			return format("Learn: benchmark route starts it at skill %d (secondary guide, unverified)", band.from)
		end
	end
	if type(r.wt) == "table" then
		st.usesWT = true
		local line = "Learn: What's Training data says skill " .. tostring(r.wt.skill or "?")
		if type(r.wt.cost) == "number" then
			line = line .. ", cost " .. Util.money(r.wt.cost)
		end
		local src = r.wt.src
		if type(src) == "table" and #src > 0 then
			line = line .. ", from " .. table.concat(src, ", ")
		end
		return line .. " (secondary)"
	end
	return "Learn: learn skill unverified"
end

local function recipeSection(st, m)
	local ctx, data = st.ctx, st.data
	local r, sl = m.rec, m.sl
	local prof = data.professions[sl]
	local items = names(data, "items")
	local lines = {}
	local pending = {}
	local heading = clip(r.n .. " (" .. (prof.name or "?") .. ")", 120)
	mention(pending, heading, "spell", m.id, r.n)
	if type(r.o) == "table" and r.o[1] then
		local it = items[r.o[1]]
		local made = it and it.n or ("item " .. r.o[1])
		lines[#lines + 1] = format("Makes: %s x%d", made, r.o[2] or 1)
		mention(pending, lines[#lines], "item", r.o[1], made, itemQuality(data, r.o[1]))
	end
	local y, g = thresholds(st, sl, m.id, r)
	if y and g then
		lines[#lines + 1] = format("Colours: orange below %d, yellow from %d, green from %d, grey at %d", y, y,
			floor((y + g) / 2), g)
	end
	lines[#lines + 1] = learnLine(st, sl, m.id, r)
	if isKnownRecipe(st, sl, m.id) then
		lines[#lines + 1] = "Known"
	end

	local rows, ids, priced, total = {}, {}, 0, 0
	for i, reagent in ipairs(r.r or {}) do
		local id, qty = reagent[1], reagent[2] or 1
		ids[#ids + 1] = id
		local e = Prices.best(ctx.prices, data, id, ctx.now)
		local unit, source = "?", "no price"
		if e then
			unit = Util.money(e.unit)
			source = Prices.sourceText(e) .. ", " .. Prices.ageText(e, data)
			priced = priced + 1
			total = total + e.unit * qty
		end
		rows[i] = { clip(Gear.itemName(data, id), 120), tostring(qty), unit, clip(source, 120) }
		mention(pending, rows[i][1], "item", id, Gear.itemName(data, id), itemQuality(data, id))
	end
	if #rows > 0 then
		lines[#lines + 1] = format("Reagent cost per craft: %s (%d of %d reagents priced)", Util.money(total), priced,
			#rows)
	end
	addSection(st, {
		heading = heading,
		lines = lines,
		table = #rows > 0 and { columns = { "Reagent", "Qty", "Unit", "Source" }, rows = rows,
			items = Util.copy(ids) } or nil,
	}, pending)
	if #ids > 0 then
		local scan = {}
		for i = 1, min(#ids, 80) do
			scan[i] = ids[i]
		end
		addAction(st, { type = "scan", label = "Scan reagent prices", data = { items = scan } })
	end
end

-- Recipe names that use each wanted item as a reagent.
local function usedIn(st, wanted)
	local out = {}
	for id in pairs(wanted) do
		out[id] = {}
	end
	for _, prof in pairs(names(st.data, "professions")) do
		for _, r in pairs(type(prof) == "table" and prof.recipes or {}) do
			tick(st)
			for _, reagent in ipairs(type(r) == "table" and r.r or {}) do
				local list = out[reagent[1]]
				if list then
					list[#list + 1] = r.n
				end
			end
		end
	end
	for _, list in pairs(out) do
		table.sort(list, Util.bytesLess)
	end
	return out
end

local function itemSection(st, m, used)
	local ctx, data = st.ctx, st.data
	local id = m.id
	local it = names(data, "items")[id]
	local g = names(data, "gear")[id]
	local lines = {}
	local pending = {}
	local heading = clip(m.name, 120)
	mention(pending, heading, "item", id, m.name, (it and it.q) or (g and g.q))
	local q = (it and it.q) or (g and g.q)
	if q and Gear.QUALITY[q] then
		lines[#lines + 1] = "Quality: " .. Gear.QUALITY[q] .. " (item " .. id .. ")"
	else
		lines[#lines + 1] = "Item " .. id
	end
	if g then
		local group = Gear.INV_GROUP[g.slot]
		local req, estimated = Gear.requiredLevel(g)
		lines[#lines + 1] = format("Equips in: %s, requires level %s%d, item level %d",
			group or ("slot " .. tostring(g.slot)), estimated and "~" or "", req, g.ilvl or 0)
	end
	if it then
		if it.fb then
			lines[#lines + 1] = "Vendor prices: not known (fallback record)"
		elseif (it.buy or 0) == 0 and (it.sell or 0) == 0 then
			lines[#lines + 1] = "No vendor price (cannot be sold to a vendor)"
		else
			lines[#lines + 1] = "Vendor buy price: " .. Util.money(it.buy or 0) .. ", sell price: " ..
				Util.money(it.sell or 0)
		end
	end
	if names(data, "vendorSold")[id] then
		lines[#lines + 1] = "Sold by vendors"
	end
	if used[id] and #used[id] > 0 then
		local shown = {}
		for i = 1, min(#used[id], 10) do
			shown[i] = used[id][i]
		end
		lines[#lines + 1] = "Used in: " .. table.concat(shown, ", ") .. (#used[id] > 10 and " and more" or "")
	end
	if ctx.prices then
		local e = Prices.best(ctx.prices, data, id, ctx.now)
		if e then
			lines[#lines + 1] = "Price: " .. Util.money(e.unit) .. " per item (" .. Prices.sourceText(e) .. ", " ..
				Prices.ageText(e, data) .. ")"
		end
	end
	local rows = {}
	for _, src in ipairs(names(data, "sources")[id] or {}) do
		local kind, where, detail = Gear.describeSource(data, src)
		rows[#rows + 1] = { clip(kind, 120), clip(where, 120), clip(detail, 120) }
		if src.t == "quest" or src.t == "vendor" or src.t == "drop" then
			st.usesForever = true
		end
	end
	addSection(st, {
		heading = heading,
		lines = lines,
		table = #rows > 0 and { columns = { "Source", "Where", "Detail" }, rows = rows } or nil,
	}, pending)
end

local function giverLine(st, q)
	local data = st.data
	local gv = q.giver
	if gv then
		if gv.k == "u" then
			local map = names(data, "uimaps")[gv.map] or ("map " .. tostring(gv.map))
			return format("Giver: %s, %s %s", gv.name or "unknown", map, pos(gv))
		end
		-- Where the giver stands is its own map: the quest's zone is the objective zone, not the giver's place.
		local map = names(data, "dungeons")[gv.map]
		return "Giver: " .. (gv.name or "unknown") .. ", world position on map " .. (map and map.n or tostring(gv.map)) ..
			" (no map coordinates)"
	elseif q.start then
		return "Starts from item " .. Gear.itemName(data, q.start)
	end
	return nil
end

local function completedSet(st)
	local part = snapshotPart(st, "quests")
	if type(part) ~= "table" or type(part.completed) ~= "table" then
		return nil
	end
	if not st.completed then
		st.completed = {}
		for _, id in ipairs(part.completed) do
			st.completed[id] = true
		end
	end
	return st.completed
end

-- The pre chain of quest q (oldest first, at most 10 steps back).
local function preChain(st, q)
	local quests = names(st.data, "quests")
	local back, seen = {}, {}
	local cur = q
	for _ = 1, 10 do
		local p = cur.pre
		if not p or seen[p] then
			break
		end
		seen[p] = true
		back[#back + 1] = p
		cur = quests[p]
		if not cur then
			break
		end
	end
	local out = {}
	for i = #back, 1, -1 do
		out[#out + 1] = back[i]
	end
	return out
end

local function questName(st, id)
	local q = names(st.data, "quests")[id]
	return q and q.n or ("quest " .. id)
end

local function doneText(st, id)
	local done = completedSet(st)
	if not done then
		return "?"
	end
	return done[id] and "yes" or "no"
end

local function questSection(st, m)
	local data = st.data
	local quests = names(data, "quests")
	local q = quests[m.id]
	local lines = {
		"Level: " .. tostring(q.lvl or "?"),
		"Minimum level: " .. tostring(q.min or "?"),
		"Side: " .. (SIDE[q.side or 0] or "unknown"),
	}
	local zone = Gear.zoneName(data, q)
	lines[#lines + 1] = "Zone: " .. (zone or "unknown")
	local gl = giverLine(st, q)
	if gl then
		lines[#lines + 1] = gl
	end
	local pending = {}
	if type(q.rewards) == "table" and #q.rewards > 0 then
		local shown = {}
		for i = 1, min(#q.rewards, 10) do
			shown[i] = Gear.itemName(data, q.rewards[i])
		end
		lines[#lines + 1] = "Rewards: " .. table.concat(shown, ", ") .. (#q.rewards > 10 and " and more" or "")
		for i = 1, #shown do
			mention(pending, lines[#lines], "item", q.rewards[i], shown[i], itemQuality(data, q.rewards[i]))
		end
	end
	if q.xp or (q.money and q.money > 0) then
		local bits = {}
		if q.xp then
			bits[#bits + 1] = q.xp .. " experience"
		end
		if q.money and q.money > 0 then
			bits[#bits + 1] = Util.money(q.money)
		end
		lines[#lines + 1] = "Reward: " .. table.concat(bits, ", ")
	end
	st.usesForever = true
	addSection(st, { heading = clip(q.n, 120), lines = lines }, pending)

	-- Chain: back along `pre`, forward along `next`, ten steps each way.
	local chain = preChain(st, q)
	local nBack = #chain
	chain[#chain + 1] = m.id
	local seen = {}
	for _, id in ipairs(chain) do
		seen[id] = true
	end
	local cur = q
	for _ = 1, 10 do
		local nx = cur.next
		if not nx or seen[nx] then
			break
		end
		seen[nx] = true
		chain[#chain + 1] = nx
		cur = quests[nx]
		if not cur then
			break
		end
	end
	local rows = {}
	for i, id in ipairs(chain) do
		local cq = quests[id]
		rows[i] = { tostring(i), clip(questName(st, id) .. (i == nBack + 1 and " (this quest)" or ""), 120),
			tostring(cq and cq.lvl or "?"), doneText(st, id) }
	end
	addSection(st, { heading = "Chain", table = { columns = { "Step", "Quest", "Lvl", "Done" }, rows = rows } })
	if q.giver then
		addWaypoint(st, q.giver.name or q.n, q.giver)
	end
end

-- The first quest on the pre chain of q that the character has not completed.
local function prequestNeeded(st, q)
	local chain = preChain(st, q)
	if #chain == 0 then
		return "none"
	end
	local done = completedSet(st)
	if not done then
		return clip(questName(st, chain[1]) .. " (completion unknown)", 120)
	end
	for _, id in ipairs(chain) do
		if not done[id] then
			return clip(questName(st, id), 120)
		end
	end
	return "none"
end

local MAX_DUNGEON_ROWS = 40

local function dungeonSection(st, d)
	local rows, list = {}, {}
	-- The zone ids of the dungeon: its `area`, and every zone of the same name. The baked `area` is the lowest
	-- AreaTable id of the map, which is not always the id ForeverDB quests carry (Deadmines: 206 against 1581).
	local zoneIds = {}
	if d.area then
		zoneIds[d.area] = true
	end
	local want = norm(d.n)
	for zid, zname in pairs(names(st.data, "zones")) do
		if type(zname) == "string" and norm(zname) == want then
			zoneIds[zid] = true
		end
	end
	if next(zoneIds) then
		for id, q in pairs(names(st.data, "quests")) do
			tick(st)
			if type(q) == "table" and q.zone and zoneIds[q.zone] then
				list[#list + 1] = { id = id, q = q }
			end
		end
		table.sort(list, function(a, b)
			if (a.q.lvl or 0) ~= (b.q.lvl or 0) then
				return (a.q.lvl or 0) < (b.q.lvl or 0)
			end
			if a.q.n ~= b.q.n then
				return Util.bytesLess(tostring(a.q.n), tostring(b.q.n))
			end
			return a.id < b.id
		end)
	end
	for i = 1, min(#list, MAX_DUNGEON_ROWS) do
		local e = list[i]
		rows[i] = { clip(e.q.n or ("quest " .. e.id), 120), tostring(e.q.lvl or "?"), prequestNeeded(st, e.q) }
	end
	local section = { heading = clip("Quests in " .. d.n, 120) }
	if #rows > 0 then
		section.table = { columns = { "Quest", "Lvl", "Prequest needed" }, rows = rows }
		if #list > MAX_DUNGEON_ROWS then
			section.lines = { "Showing " .. MAX_DUNGEON_ROWS .. " of " .. #list .. " quests." }
		end
		st.usesForever = true
	else
		section.lines = { next(zoneIds) and ("No quests in the built-in data are tied to " .. d.n .. ".")
			or ("The built-in data has no zone id for " .. d.n .. ", so I cannot list its quests.") }
	end
	addSection(st, section)
	return list
end

local function npcSection(st, m, extra)
	local data = st.data
	local n = names(data, "npcs")[m.id]
	local lines = {}
	if n.lo then
		lines[#lines + 1] = n.lo == n.hi and ("Level " .. n.lo)
			or format("Level %s-%s", tostring(n.lo), tostring(n.hi or n.lo))
	end
	if n.k == "u" then
		lines[#lines + 1] = "Location: " .. (names(data, "uimaps")[n.map] or ("map " .. tostring(n.map))) .. " " .. pos(n)
	else
		local map = names(data, "dungeons")[n.map]
		lines[#lines + 1] = "Location: world position on map " .. (map and map.n or tostring(n.map)) ..
			" (no map coordinates)"
	end
	local sells = extra.sells[m.id] or 0
	if sells > 0 then
		lines[#lines + 1] = "Sells " .. sells .. " items"
	end
	local gives = extra.gives[m.id]
	if gives and #gives > 0 then
		lines[#lines + 1] = "Gives " .. #gives .. " quests"
		local shown = {}
		for i = 1, min(#gives, 5) do
			shown[i] = gives[i]
		end
		lines[#lines + 1] = "Quests: " .. table.concat(shown, ", ") .. (#gives > 5 and " and more" or "")
	end
	st.usesForever = true
	addSection(st, { heading = clip(n.n, 120), lines = lines })
	addWaypoint(st, n.n, n)
end

local function npcFacts(st, ids)
	local wanted = {}
	for _, m in ipairs(ids) do
		wanted[m.id] = true
	end
	local sells, gives = {}, {}
	for _, list in pairs(names(st.data, "sources")) do
		tick(st)
		for _, src in ipairs(type(list) == "table" and list or {}) do
			if src.t == "vendor" and wanted[src.npc] then
				sells[src.npc] = (sells[src.npc] or 0) + 1
			end
		end
	end
	for _, q in pairs(names(st.data, "quests")) do
		tick(st)
		local npc = type(q) == "table" and q.giver and q.giver.npc
		if npc and wanted[npc] then
			gives[npc] = gives[npc] or {}
			gives[npc][#gives[npc] + 1] = q.n
		end
	end
	for _, list in pairs(gives) do
		table.sort(list, Util.bytesLess)
	end
	return { sells = sells, gives = gives }
end

local function spellSection(st, matches)
	local snap = st.ctx.snapshot
	local own = type(snap) == "table" and type(snap.character) == "table" and snap.character.class or nil
	local rows = {}
	for _, m in ipairs(matches) do
		for _, row in ipairs(m.rows) do
			rows[#rows + 1] = row
		end
	end
	table.sort(rows, function(a, b)
		local ao, bo = a.class == own, b.class == own
		if ao ~= bo then
			return ao
		end
		if a.class ~= b.class then
			return Util.bytesLess(a.class, b.class)
		end
		if a.e.name ~= b.e.name then
			return Util.bytesLess(a.e.name, b.e.name)
		end
		if a.e.level ~= b.e.level then
			return a.e.level < b.e.level
		end
		return a.e.id < b.e.id
	end)
	local cells, pending = {}, {}
	for i = 1, min(#rows, 60) do
		local e = rows[i].e
		local restriction = Training.restriction(e)
		cells[i] = { Gear.capitalise(rows[i].class), clip(restriction and (e.name .. " " .. restriction) or e.name, 120),
			tostring(e.level), Util.money(e.cost) }
		mention(pending, cells[i][2], "spell", e.id, e.name)
	end
	st.usesWT = true
	addSection(st, {
		heading = "Class spells",
		table = { columns = { "Class", "Spell", "Level", "Cost" }, rows = cells },
	}, pending)
end

-- search --------------------------------------------------------------------------------------------------

-- The ranked matches of a lookup, shared by the card (Lookup.find) and by the price list (Lookup.priceIds), so the
-- two always agree. Returns kinds, perKind, byKind (kind -> top matches), total and dungeonHits.
local function search(st, args)
	local kinds = KINDS
	local perKind = 3
	if args.kind then
		kinds = { args.kind }
		perKind = 5
	end
	local total = 0
	local byKind = {}
	local dungeonHits = {}
	for _, kind in ipairs(kinds) do
		local found = SEARCH[kind] and SEARCH[kind](st) or {}
		table.sort(found, better)
		total = total + #found
		local top = {}
		for i = 1, min(#found, perKind) do
			top[i] = found[i]
		end
		byKind[kind] = top
		if kind == "quest" and not st.qid then
			for map, d in pairs(names(st.data, "dungeons")) do
				if type(d) == "table" and type(d.n) == "string" and nameMatch(st, d.n) then
					dungeonHits[#dungeonHits + 1] = { map = map, d = d }
				end
			end
			table.sort(dungeonHits, function(a, b)
				if a.d.n ~= b.d.n then
					return Util.bytesLess(a.d.n, b.d.n)
				end
				return a.map < b.map
			end)
			total = total + #dungeonHits
		end
	end
	return kinds, perKind, byKind, total, dungeonHits
end

local function newState(ctx, data, query)
	return {
		ctx = ctx,
		data = data,
		qn = norm(query),
		qid = find(query, "^%d+$") and tonumber(query) or nil,
		n = 0,
		usesForever = false,
		usesWT = false,
	}
end

-- matches(data, args) -> byKind: kind -> the matches the lookup card shows (recipes carry `rec` and `sl`, the other
-- kinds `id` and `name`). Pure.
function Lookup.matches(data, args)
	args = args or {}
	local query = type(args.query) == "string" and Util.trim(args.query) or ""
	if type(data) ~= "table" or query == "" then
		return {}
	end
	local _, _, byKind = search(newState({}, data, query), args)
	return byKind
end

-- priceIds(data, args) -> ascending item ids the lookup card prices: the reagents of each recipe section and the
-- item of each item section.
function Lookup.priceIds(data, args)
	local set = {}
	local byKind = Lookup.matches(data, args)
	for _, m in ipairs(byKind.recipe or {}) do
		for _, reagent in ipairs(m.rec.r or {}) do
			set[reagent[1]] = true
		end
	end
	for _, m in ipairs(byKind.item or {}) do
		set[m.id] = true
	end
	local out = {}
	for id in pairs(set) do
		out[#out + 1] = id
	end
	table.sort(out)
	return out
end

-- find ------------------------------------------------------------------------------------------------------

-- find(ctx, args) -> card, data. args = { query = string, kind = recipe|item|quest|npc|spell|nil }
function Lookup.find(ctx, args)
	args = args or {}
	local query = type(args.query) == "string" and Util.trim(args.query) or ""
	if type(ctx.data) ~= "table" then
		return Cards.missing(ctx, "Game data is not loaded", "The baked game data is not available.",
			"Reload the game so the data addon loads. If that does not help, install AzerothOracle_Data again."),
			{ kind = args.kind, query = query, matches = 0, ids = Json.array({}) }
	end
	if query == "" then
		return Cards.missing(ctx, "Lookup needs something to look up", "No search text was given.",
			"Ask for a recipe, item, quest, NPC or class spell by name or id."), { query = query, matches = 0,
			ids = Json.array({}) }
	end
	local st = newState(ctx, ctx.data, query)
	st.card = Cards.new(ctx, "lookup", clip("Lookup: " .. query, 120))
	local kinds, perKind, byKind, total, dungeonHits = search(st, args)
	local ids = Json.array({})

	local used
	if byKind.item and #byKind.item > 0 then
		local wanted = {}
		for _, m in ipairs(byKind.item) do
			wanted[m.id] = true
		end
		used = usedIn(st, wanted)
	end
	local npcExtra
	if byKind.npc and #byKind.npc > 0 then
		npcExtra = npcFacts(st, byKind.npc)
	end

	for _, kind in ipairs(kinds) do
		local top = byKind[kind] or {}
		if kind == "recipe" then
			for _, m in ipairs(top) do
				recipeSection(st, m)
			end
		elseif kind == "item" then
			for _, m in ipairs(top) do
				itemSection(st, m, used or {})
			end
		elseif kind == "quest" then
			for _, m in ipairs(top) do
				questSection(st, m)
			end
			for i = 1, min(#dungeonHits, perKind) do
				local h = dungeonHits[i]
				dungeonSection(st, h.d)
				byKind.dungeons = byKind.dungeons or {}
				byKind.dungeons[#byKind.dungeons + 1] = h.map
			end
		elseif kind == "npc" then
			for _, m in ipairs(top) do
				npcSection(st, m, npcExtra)
			end
		elseif kind == "spell" and #top > 0 then
			spellSection(st, top)
		end
		for _, m in ipairs(top) do
			if kind == "spell" then
				for _, row in ipairs(m.rows) do
					ids[#ids + 1] = row.e.id
				end
			else
				ids[#ids + 1] = m.id
			end
		end
	end

	local card = st.card
	if total == 0 then
		card.sections[#card.sections + 1] = { lines = { "No match in the built-in data for '" .. clip(query, 80) .. "'." } }
	end
	card.sections[#card.sections + 1] = { heading = "Coverage", lines = { COVERAGE } }
	local src = Cards.dataSource(ctx)
	if src then
		card.sources[#card.sources + 1] = src
	end
	if st.usesForever then
		card.sources[#card.sources + 1] = { name = "ForeverDB (GPLv3)", note = "Quests, givers, NPCs, vendors and drops" }
	end
	if st.usesWT then
		card.sources[#card.sources + 1] = { name = "What's Training data (MIT)", note = "secondary" }
	end
	if #card.sources == 0 then
		card.sources[1] = { name = "Azeroth Oracle", note = "Built-in answer" }
	end
	if st.truncated then
		card.warnings[#card.warnings + 1] = "Some matches are not shown; ask for a narrower name or one kind."
	end

	local data = { kind = args.kind, query = query, matches = total, ids = ids,
		dungeons = Json.array(byKind.dungeons or {}) }
	return card, data
end
