local _, ns = ...
ns.Gear = ns.Gear or {}
local Gear = ns.Gear
local Util = ns.Util
local Json = ns.Json
local Cards = ns.Cards
local Prices = ns.Prices
local GearWeights = ns.GearWeights

local floor, min = math.floor, math.min
local gsub, lower = string.gsub, string.lower

-- Gear upgrades (contract 11.4). Also holds the source description helpers Lookup and WhatNext share.

local COVERAGE = "Covers quest rewards, dungeon and NPC drops, vendors and crafted items from ForeverDB and client "
	.. "tables, and auction prices you have scanned. Not covered: raid drops (pre-raid only), world drops, rewards of "
	.. "most Forever-only quests, random-suffix items. Stats are derived from client tables and approximate."

-- InventoryType -> slot group.
local INV_GROUP = {
	[1] = "head", [2] = "neck", [3] = "shoulder", [16] = "back", [5] = "chest", [20] = "chest", [9] = "wrist",
	[10] = "hands", [6] = "waist", [7] = "legs", [8] = "feet", [11] = "finger", [12] = "trinket", [13] = "mainhand",
	[17] = "mainhand", [21] = "mainhand", [14] = "offhand", [22] = "offhand", [23] = "offhand", [15] = "ranged",
	[25] = "ranged", [26] = "ranged",
}
-- InventoryType -> the other slot group such an item can also sit in: a one-hand weapon in the off hand.
local ALSO_GROUP = { [13] = "offhand" }
-- Groups that two equipped slots share, with those slots.
local TWO_SLOT = { finger = { 11, 12 }, trinket = { 13, 14 } }
-- Equipped slot (1..19) -> slot group.
local EQUIP_GROUP = {
	[1] = "head", [2] = "neck", [3] = "shoulder", [5] = "chest", [6] = "waist", [7] = "legs", [8] = "feet",
	[9] = "wrist", [10] = "hands", [11] = "finger", [12] = "finger", [13] = "trinket", [14] = "trinket", [15] = "back",
	[16] = "mainhand", [17] = "offhand", [18] = "ranged",
}
Gear.SLOT_GROUPS = { "head", "neck", "shoulder", "back", "chest", "wrist", "hands", "waist", "legs", "feet", "finger",
	"trinket", "mainhand", "offhand", "ranged" }
Gear.INV_GROUP = INV_GROUP

-- QuestSort ids (the baked quest `sort`) that are class quests, and the class each belongs to.
Gear.CLASS_SORT = {
	[61] = "WARLOCK", [81] = "WARRIOR", [82] = "SHAMAN", [141] = "PALADIN", [161] = "MAGE", [162] = "ROGUE",
	[261] = "HUNTER", [262] = "PRIEST", [263] = "DRUID",
}
local FACTION_SIDE = { Alliance = 1, Horde = 2 }

local QUALITY = { [0] = "Poor", "Common", "Uncommon", "Rare", "Epic", "Legendary", "Artifact", "Heirloom" }
Gear.QUALITY = QUALITY

-- Shared small helpers ---------------------------------------------------------------------------------------

-- Any value to one clean line of at most n code points.
local function clip(s, n)
	s = Util.utf8Sanitize(tostring(s))
	s = gsub(s, "[%z\1-\31\127]", " ")
	return Util.utf8Cut(s, n)
end
Gear.clip = clip

local function tick(ctx, i, every)
	if i % (every or 256) == 0 and ctx.checkpoint then
		ctx.checkpoint()
	end
end
Gear.tick = tick

local function cap(s)
	return (gsub(lower(s), "^%l", string.upper))
end
Gear.capitalise = cap

function Gear.itemName(data, id)
	local it = type(data.items) == "table" and data.items[id]
	if type(it) == "table" and it.n then
		return it.n
	end
	local g = type(data.gear) == "table" and data.gear[id]
	if type(g) == "table" and g.n then
		return g.n
	end
	return "item " .. id
end

-- Where an NPC is, as words: the dungeon for a world position inside one, else the map name.
function Gear.npcPlace(data, npc)
	if type(npc) ~= "table" then
		return "unknown"
	end
	if npc.k == "w" then
		local d = type(data.dungeons) == "table" and data.dungeons[npc.map]
		if d and d.n then
			return d.n
		end
		return "world map " .. tostring(npc.map)
	end
	local uimaps = type(data.uimaps) == "table" and data.uimaps or {}
	return uimaps[npc.map] or ("map " .. tostring(npc.map))
end

function Gear.zoneName(data, quest)
	local zones = type(data.zones) == "table" and data.zones or {}
	if quest and quest.zone and zones[quest.zone] then
		return zones[quest.zone]
	end
	return nil
end

local function rate(c)
	if type(c) ~= "number" or c <= 0 then
		return "rate unknown"
	end
	local s = Util.fmt1(c / 100)
	s = gsub(s, "%.0$", "")
	return s .. "%"
end

local function professionOf(data, sl)
	local p = type(data.professions) == "table" and data.professions[sl]
	return type(p) == "table" and p.name or ("skill line " .. tostring(sl))
end

-- One baked source entry as three cells: kind, where, detail (contract 11.4 and 11.7).
function Gear.describeSource(data, src)
	local npcs = type(data.npcs) == "table" and data.npcs or {}
	if src.t == "quest" then
		local q = type(data.quests) == "table" and data.quests[src.q]
		if q then
			return "Quest", Gear.zoneName(data, q) or "unknown zone", (q.n or ("quest " .. src.q)) .. ", level "
				.. tostring(q.lvl or "?")
		end
		return "Quest", "unknown zone", "quest " .. tostring(src.q)
	elseif src.t == "vendor" then
		local npc = npcs[src.npc]
		return "Vendor", Gear.npcPlace(data, npc), npc and npc.n or ("NPC " .. tostring(src.npc))
	elseif src.t == "drop" then
		local npc = npcs[src.npc]
		return "Drop", Gear.npcPlace(data, npc), (npc and npc.n or ("NPC " .. tostring(src.npc))) .. ", " .. rate(src.c)
	elseif src.t == "craft" then
		local rec = type(data.professions) == "table" and data.professions[src.sl]
		rec = rec and rec.recipes and rec.recipes[src.spell]
		local name = rec and rec.n or ("spell " .. tostring(src.spell))
		return "Craft", professionOf(data, src.sl), name .. (rec and rec.y and (", yellow " .. rec.y) or "")
	end
	return "Other", "", tostring(src.t)
end

-- A short phrase for a row of the gear table.
local function sourcePhrase(data, src)
	local kind, where, detail = Gear.describeSource(data, src)
	if src.t == "craft" then
		return "Craft " .. where .. ": " .. detail
	end
	return kind .. " " .. detail .. " (" .. where .. ")"
end

-- Scoring ---------------------------------------------------------------------------------------------------

local function statPair(s)
	if type(s) ~= "table" then
		return nil, 0
	end
	return s[1] or s.stat, s[2] or s.value or 0
end

-- score(gearRecord, weights) -> number: sum of weight * value over stats, plus armor and dps.
function Gear.score(rec, weights)
	if type(rec) ~= "table" or type(weights) ~= "table" then
		return 0
	end
	local total = 0
	local w = weights.stats or {}
	local stats = rec.stats or {}
	for i = 1, #stats do
		local id, value = statPair(stats[i])
		if id and w[id] then
			total = total + w[id] * value
		end
	end
	total = total + (weights.armor or 0) * (rec.armor or 0) + (weights.dps or 0) * (rec.dps or 0)
	return total
end

local function toSet(list)
	local s = {}
	for i = 1, #(list or {}) do
		s[list[i]] = true
	end
	return s
end

-- The armour subclasses a class can wear, from the kinds its roles prefer (GearWeights `armorSub`): body armour (1
-- cloth, 2 leather, 3 mail, 4 plate) up to the heaviest kind in the list, and every other kind in the list (shield,
-- libram, idol, totem).
local function wearable(list)
	local s = toSet(list)
	local heaviest = 0
	for sub = 1, 4 do
		if s[sub] then
			heaviest = sub
		end
	end
	for sub = 1, heaviest do
		s[sub] = true
	end
	return s
end

-- State shared by Gear.upgrades and WhatNext: weights, the character and the best equipped score per slot group.
-- Returns state, or nil and { title, what, how } for a missing card.
function Gear.prepare(ctx, role)
	local data = ctx.data
	if type(data) ~= "table" or type(data.gear) ~= "table" then
		return nil, { title = "Gear data is not loaded", what = "The baked gear table is not available.",
			how = "Reload the game so the data addon loads. If that does not help, install AzerothOracle_Data again." }
	end
	local snap = ctx.snapshot
	local char = type(snap) == "table" and snap.character
	if type(char) ~= "table" or type(char.class) ~= "string" then
		return nil, { title = "Gear upgrades need your character",
			what = "No character snapshot is available, so I do not know your class, level or equipped items.",
			how = "Log in a character and ask again in the game, or copy a snapshot with the Copy button of the "
				.. "addon's window." }
	end
	local warnings = {}
	local weights = GearWeights.get(char.class, role)
	local used
	if not weights then
		local default = GearWeights.defaultRole(char.class)
		if not default then
			return nil, { title = "No gear weights for " .. clip(char.class, 40),
				what = "I have no stat weights for the class " .. clip(char.class, 40) .. ".",
				how = "Use a class this addon knows: warrior, paladin, hunter, rogue, priest, shaman, mage, warlock, druid." }
		end
		if role then
			warnings[#warnings + 1] = "The role " .. role .. " is not one a " .. cap(char.class) .. " plays here; using "
				.. default .. " instead."
		end
		used = default
		weights = GearWeights.get(char.class, default)
	else
		used = role or GearWeights.defaultRole(char.class)
	end
	local state = {
		class = char.class,
		side = FACTION_SIDE[char.faction] or 0,
		classId = char.classId or 0,
		level = char.level or 1,
		role = used,
		weights = weights,
		armorSub = toSet(weights.armorSub),
		wearable = wearable(weights.armorSub),
		weaponSub = toSet(weights.weaponSub),
		equippedBest = {},
		equippedIds = {},
		warnings = warnings,
	}
	local slots = type(snap.equipped) == "table" and snap.equipped.slots
	if type(slots) ~= "table" then
		warnings[#warnings + 1] = "I cannot see your equipped items, so every slot counts as empty."
		slots = {}
	end
	local unknown = {}
	local bySlot = {}
	for i = 1, #slots do
		local s = slots[i]
		local group = EQUIP_GROUP[s.slot]
		if group and s.id then
			state.equippedIds[s.id] = true
			local rec = data.gear[s.id]
			local score = 0
			if rec then
				score = Gear.score(rec, weights)
			else
				unknown[#unknown + 1] = Gear.itemName(data, s.id)
			end
			if TWO_SLOT[group] then
				-- Two slots share the group: the best of a new item against the weaker one, an empty slot scoring 0.
				bySlot[s.slot] = score
			elseif state.equippedBest[group] == nil or score > state.equippedBest[group] then
				state.equippedBest[group] = score
			end
		end
	end
	for group, pair in pairs(TWO_SLOT) do
		state.equippedBest[group] = min(bySlot[pair[1]] or 0, bySlot[pair[2]] or 0)
	end
	if #unknown > 0 then
		local shown = {}
		for i = 1, math.min(#unknown, 3) do
			shown[i] = unknown[i]
		end
		warnings[#warnings + 1] = #unknown .. " equipped item" .. (#unknown > 1 and "s are" or " is") ..
			" not in the gear data and score" .. (#unknown > 1 and "" or "s") .. " 0 (" .. table.concat(shown, ", ") .. ")."
	end
	return state
end

-- The level an item needs. The client table holds RequiredLevel 0 for some items that are far above level 1 (quest
-- rewards, for example); for those the item level less 5 (the usual gap in the data) stands in, marked as estimated.
-- Scaled items are stored with RequiredLevel 1 as well as 0, so both count as unknown.
function Gear.requiredLevel(rec)
	local lvl = rec.lvl or 0
	if lvl <= 1 and (rec.ilvl or 0) > 5 then
		local estimate = rec.ilvl - 5
		if estimate > lvl then
			return estimate, true
		end
	end
	return lvl, false
end

-- Whether an item is one for the character. `strict` is this addon's own rule for what it suggests: the level counts
-- also when it is only an estimate, and armour must be of a kind the role prefers. Without it only an item the
-- character cannot use fails: a required level the client table states that is above its own, another class's
-- item, a weapon kind its class does not use, armour its class cannot wear, and what is neither weapon nor armour.
local function fits(state, rec, strict)
	local level, estimated = Gear.requiredLevel(rec)
	if level > state.level and (strict or not estimated) then
		return false
	end
	local classes = rec.classes
	if classes and state.classId > 0 and floor(classes / 2 ^ (state.classId - 1)) % 2 ~= 1 then
		return false
	end
	if rec.cls == 4 then
		local kinds = strict and state.armorSub or state.wearable
		return (kinds[rec.sub] or rec.sub == 0 or rec.slot == 16) and true or false
	elseif rec.cls == 2 then
		return state.weaponSub[rec.sub] and true or false
	end
	return false
end

-- The weighted score gain of item `id` over what is equipped in its slot group, with the group and the score;
-- nil when the character cannot use or has no reason to take the item.
function Gear.delta(state, data, id)
	local rec = data.gear[id]
	if type(rec) ~= "table" then
		return nil
	end
	local group = INV_GROUP[rec.slot]
	if not group or state.equippedIds[id] or not fits(state, rec, true) then
		return nil
	end
	local score = Gear.score(rec, state.weights)
	return score - (state.equippedBest[group] or 0), group, score
end

-- The slot group a pick of gear record `rec`, listed for the group `listed`, is a row in: `listed` when an item of
-- its kind can sit there (its own group or its ALSO_GROUP), else its own group; nil for an item without one.
local function pickGroup(rec, listed)
	local own = INV_GROUP[rec.slot]
	if own and ALSO_GROUP[rec.slot] == listed then
		return listed
	end
	return own
end

-- The delta and score of a picked item in slot group `group`: nil only when the character cannot use the item (it
-- may be one this addon would not suggest).
local function pickDelta(state, rec, group)
	if not fits(state, rec, false) then
		return nil
	end
	local score = Gear.score(rec, state.weights)
	return score - (state.equippedBest[group] or 0), score
end

-- Card ------------------------------------------------------------------------------------------------------

-- Whether the character can get an item from one baked source. Only quest sources are checked: the quest's side,
-- its minimum level and a class quest of another class. Every other kind passes.
local function reachable(state, data, src)
	if type(src) ~= "table" or src.t ~= "quest" then
		return true
	end
	local q = type(data.quests) == "table" and data.quests[src.q]
	if type(q) ~= "table" then
		return true
	end
	local side = q.side or 0
	if side ~= 0 and side ~= state.side then
		return false
	end
	if (q.min or ((q.lvl or 5) - 5)) > state.level then
		return false
	end
	local classSort = q.sort and Gear.CLASS_SORT[q.sort]
	if classSort and classSort ~= state.class then
		return false
	end
	return true
end

-- The baked sources of item `id` the character can use, in data order.
local function reachableSources(state, data, id)
	local out = {}
	local all = type(data.sources) == "table" and data.sources[id]
	for i = 1, type(all) == "table" and #all or 0 do
		if reachable(state, data, all[i]) then
			out[#out + 1] = all[i]
		end
	end
	return out
end

local function snapshotSource(ctx)
	local at = ctx.snapshot and ctx.snapshot.savedAt
	local src = { name = "Character snapshot", note = "Equipped items and level" }
	if type(at) == "number" and ctx.now >= at then
		src.age = ctx.now - at
	end
	return src
end

local function sourcesText(ctx, id, srcs)
	local data = ctx.data
	local parts = {}
	srcs = srcs or data.sources[id] or {}
	for i = 1, math.min(#srcs, 3) do
		parts[#parts + 1] = sourcePhrase(data, srcs[i])
	end
	if ctx.prices then
		local e = Prices.best(ctx.prices, data, id, ctx.now)
		if e and not e.client then
			-- a TSM average keeps its own spelling ("TSM recent"); cap would make it "Tsm recent"
			local label = Prices.isAverage(e) and Prices.sourceText(e) or cap(e.source)
			parts[#parts + 1] = label .. " " .. Util.money(e.unit) .. " (" .. Prices.ageText(e, data) .. ")"
		end
	end
	return table.concat(parts, "; ")
end
Gear.sourcesText = sourcesText

local function missingCard(ctx, p)
	return Cards.missing(ctx, p.title, p.what, p.how), {}
end

-- Hooks (ctx.gear) ------------------------------------------------------------------------------------------

-- ctx.gear = { judge = { name, scale, scales, fn }, picks = { name, fn } }, both optional and set only in the game:
-- the judge scores an item, fn(itemId, group) (Pawn there); picks names more items per slot group, fn(group, max)
-- (GearQuest there). Both functions are another addon's code behind an adapter, so every call is under pcall, a
-- wrong shape counts as no answer and every string is cut and cleaned. Neither call can yield, so the pcall is
-- allowed (2.1); ctx.checkpoint runs between the calls.

local MAX_ID = 2147483647
local MAX_PERCENT = 10000 -- a judge's percentage counts above 0 and below this
local MAX_SCALES = 999
local POOL_PER_GROUP = 6 -- with a judge: our best rows of a slot group, by built-in delta, that it is asked about
local PICKS_PER_GROUP = 3
local ALSO_ROWS = 5
local BY_LABEL = { oracle = "Oracle", gearquest = "GearQuest", both = "both" }
local SOURCE_NAME = { GearQuest = "GearQuest Forever" }

local function label(value, n, fallback)
	if type(value) ~= "string" then
		return fallback
	end
	local s = Util.trim(clip(value, n))
	if s == "" then
		return fallback
	end
	return s
end

-- The usable hooks: judge = { name, scale, scales, fn } or nil, picks = { name, fn } or nil. `scales` is set when the
-- judge works over two or more scales; no single scale is named then.
local function hooks(ctx)
	local gear = ctx.gear
	if type(gear) ~= "table" then
		return nil, nil
	end
	local judge, picks
	local j, p = gear.judge, gear.picks
	if type(j) == "table" and type(j.fn) == "function" then
		local scales = j.scales
		if not (Util.isInteger(scales) and scales >= 2 and scales <= MAX_SCALES) then
			scales = nil
		end
		judge = { name = label(j.name, 40, "Pawn"), scale = not scales and label(j.scale, 60, nil) or nil,
			scales = scales, fn = j.fn }
	end
	if type(p) == "table" and type(p.fn) == "function" then
		picks = { name = label(p.name, 40, "GearQuest"), fn = p.fn }
	end
	return judge, picks
end

-- The judge on item `id`: "yes" and a percentage above 0 and below MAX_PERCENT, "yes" alone for an upgrade whose size
-- it does not state (no percentage, or one that is no such number), "no", or nil when it has not seen the item,
-- raised an error or answered in another shape (`upgrade` neither true nor false).
local function verdict(judge, id, group)
	local ok, upgrade, percent = pcall(function()
		local v = judge.fn(id, group)
		if type(v) ~= "table" then
			return nil
		end
		return v.upgrade, v.percent
	end)
	if not ok then
		return nil
	end
	if upgrade == false then
		return "no"
	end
	if upgrade == true then
		if type(percent) == "number" and percent > 0 and percent < MAX_PERCENT then
			return "yes", percent
		end
		return "yes" -- a NaN fails both comparisons
	end
	return nil
end

-- The usable ones of the first PICKS_PER_GROUP entries of picks.fn(group, max), as { id, where }. Nothing of the
-- answer is kept: only the id and a cleaned copy of the text.
local function pickList(picks, group)
	local out = {}
	pcall(function()
		local list = picks.fn(group, PICKS_PER_GROUP)
		if type(list) ~= "table" then
			return
		end
		for i = 1, PICKS_PER_GROUP do
			local entry = list[i]
			if type(entry) == "table" then
				local id, where = entry.id, entry.where
				if Util.isInteger(id) and id >= 1 and id <= MAX_ID then
					out[#out + 1] = { id = id, where = label(where, 120, "") }
				end
			end
		end
	end)
	return out
end

-- By the larger built-in delta, then the lower id, then the slot group's name (one item can be a row in two groups).
local function byDelta(a, b)
	if a.delta ~= b.delta then
		return a.delta > b.delta
	end
	if a.id ~= b.id then
		return a.id < b.id
	end
	return a.group < b.group
end

-- Rows the judge calls an upgrade: those without a stated size first, then the larger percentage; inside either,
-- the larger built-in delta (a row without one last), then the lower id, then the slot group's name.
local function byVerdict(a, b)
	if (a.percent == nil) ~= (b.percent == nil) then
		return a.percent == nil
	end
	if a.percent ~= b.percent then
		return a.percent > b.percent
	end
	local da, db = a.delta or -math.huge, b.delta or -math.huge
	if da ~= db then
		return da > db
	end
	if a.id ~= b.id then
		return a.id < b.id
	end
	return a.group < b.group
end

-- select(ctx, args) -> state, top, slot, mix | nil, problem. The rows of the upgrade list: Gear.upgrades shows them
-- and Tools.priceItems asks for their ids, so the prices fetched are the prices shown. A row is { id, group, delta?,
-- score?, srcs?, by, where?, percent?, large?, approx? }: `srcs` for a row of ours, `where` for one only the picks
-- named, `percent` when the judge scored it, `large` when the judge calls it an upgrade without a size, `approx`
-- when a judge is there and the built-in delta ranks the row anyway. With picks one id can be in `top` twice, in two
-- groups; without hooks every id is there once. mix is nil without hooks, else { judge = { name, scale, scales }?,
-- picks = { name, count }?, also = { rows without a score } }.
function Gear.select(ctx, args)
	args = args or {}
	local state, problem = Gear.prepare(ctx, args.role)
	if not state then
		return nil, problem
	end
	local data = ctx.data
	local slot = args.slot
	local judge, picks = hooks(ctx)

	-- Ours: what the built-in weights call an upgrade. With a judge the delta need not be positive, so that the judge
	-- can disagree with the weights; then only the best POOL_PER_GROUP of a slot group go on.
	local found = {}
	local n = 0
	for id in pairs(data.gear) do
		n = n + 1
		tick(ctx, n)
		if type(id) == "number" then
			local delta, group, score = Gear.delta(state, data, id)
			if delta and (judge or delta > 0) and (not slot or group == slot) then
				found[#found + 1] = { id = id, group = group, delta = delta, score = score, by = "oracle" }
			end
		end
	end
	table.sort(found, byDelta)
	-- A row is an item in a slot group: `rowOf[group][id]`. One item can be a row in two groups (a one-hand weapon
	-- in either hand), so nothing below may take an id for a row.
	local pool, rowOf, kept = {}, {}, {}
	local function add(row)
		pool[#pool + 1] = row
		rowOf[row.group] = rowOf[row.group] or {}
		rowOf[row.group][row.id] = row
	end
	for i = 1, #found do
		local f = found[i]
		if not judge or (kept[f.group] or 0) < POOL_PER_GROUP then
			local srcs = reachableSources(state, data, f.id)
			if #srcs > 0 then
				f.srcs = srcs
				kept[f.group] = (kept[f.group] or 0) + 1
				add(f)
			end
		end
	end

	-- The picks. An item is a row in the group it was listed for when it can sit there, else in its own group; one
	-- this addon has no record of, in the group it was listed for, without a score. A row of ours that is there
	-- already is the same row; a row of the same item in another group is left alone. No row for a worn item, for
	-- one the character cannot use, or for another slot than the one asked for.
	local received = 0
	if picks then
		local groups = slot and { slot } or Gear.SLOT_GROUPS
		for g = 1, #groups do
			local list = pickList(picks, groups[g])
			tick(ctx, g, 1)
			received = received + #list
			for i = 1, #list do
				local id = list[i].id
				local rec = data.gear[id]
				local known = type(rec) == "table"
				local group = groups[g]
				if known then
					group = pickGroup(rec, group)
				end
				local row = group and rowOf[group] and rowOf[group][id]
				if row then
					if row.by == "oracle" then
						row.by = "both"
					end
				elseif group and not state.equippedIds[id] and (not slot or group == slot) then
					local delta, score
					if known then
						delta, score = pickDelta(state, rec, group)
					end
					if delta or not known then
						add({ id = id, group = group, delta = delta, score = score, by = "gearquest",
							where = list[i].where })
					end
				end
			end
		end
	end

	-- Scores. The judge decides where it has an answer (never for a trinket); else the built-in delta, which must be
	-- positive; a row with neither goes to `also`.
	local judged, estimated, also = {}, {}, {}
	for i = 1, #pool do
		local f = pool[i]
		local answer, percent
		if judge and f.group ~= "trinket" then
			answer, percent = verdict(judge, f.id, f.group)
			tick(ctx, i, 1)
		end
		if answer == "yes" then
			f.percent = percent
			f.large = percent == nil
			judged[#judged + 1] = f
		elseif answer ~= "no" then -- a "no" drops the row, whoever listed it
			if not f.delta then
				if #also < ALSO_ROWS then
					also[#also + 1] = f
				end
			elseif f.delta > 0 then
				f.approx = judge ~= nil
				estimated[#estimated + 1] = f
			end
		end
	end
	table.sort(judged, byVerdict)
	table.sort(estimated, byDelta)
	for i = 1, #estimated do
		judged[#judged + 1] = estimated[i]
	end

	local top, perGroup = {}, {}
	local limit = slot and 3 or 10
	for i = 1, #judged do
		local f = judged[i]
		if #top >= limit then
			break
		end
		if slot or (perGroup[f.group] or 0) < 2 then
			perGroup[f.group] = (perGroup[f.group] or 0) + 1
			top[#top + 1] = f
		end
	end
	local mix
	if judge or picks then
		mix = {
			judge = judge and { name = judge.name, scale = judge.scale, scales = judge.scales } or nil,
			picks = picks and { name = picks.name, count = received } or nil,
			also = also,
		}
	end
	return state, top, slot, mix
end

-- The name a row shows: the gear record's, else the item record's, else the id.
local function rowName(data, id)
	local rec = data.gear[id]
	if type(rec) == "table" and rec.n then
		return rec.n
	end
	local it = type(data.items) == "table" and data.items[id]
	if type(it) == "table" and it.n then
		return it.n
	end
	return "item " .. id
end

-- A whole number of percent, at least 1.
local function percentText(p)
	return math.max(1, floor(p + 0.5)) .. "%"
end

-- upgrades(ctx, args) -> card, data. args = { slot = group?, role = role? }
function Gear.upgrades(ctx, args)
	local state, top, slot, mix = Gear.select(ctx, args)
	if not state then
		return missingCard(ctx, top)
	end
	local data = ctx.data
	local judge = mix and mix.judge
	local picks = mix and mix.picks
	local also = mix and mix.also or {}
	-- the picks are named on the card only when one of their items is on it
	local listed = picks and #also > 0 or false
	for i = 1, #top do
		listed = listed or (picks and top[i].by ~= "oracle") or false
	end

	-- the judge with the number of its scales when there are several: "Pawn (3 scales)"
	local judgeText = judge and (judge.name .. (judge.scales and (" (" .. judge.scales .. " scales)") or ""))

	local card = Cards.new(ctx, "gear", slot and ("Gear upgrades: " .. slot) or "Gear upgrades")
	card.subtitle = clip(cap(state.class) .. ", " .. state.role .. ", level " .. state.level
		.. (judge and (", scored by " .. judgeText) or ""), 200)
	local rows, rowItems = {}, {}
	local unseen, trinkets, large = false, false, false
	for i = 1, #top do
		local f = top[i]
		rowItems[i] = f.id
		local rec = data.gear[f.id]
		local level = "?"
		if rec then
			local req, estimated = Gear.requiredLevel(rec)
			level = (estimated and "~" or "") .. req
		end
		local gain
		if f.percent then
			gain = "+" .. percentText(f.percent)
		elseif f.large then
			gain = "large"
			large = true
		else
			gain = (f.approx and "~" or "") .. "+" .. Util.fmt1(f.delta)
			if f.approx and f.group == "trinket" then
				trinkets = true
			elseif f.approx then
				unseen = true
			end
		end
		local itemText = clip(rowName(data, f.id), 120)
		local row = { itemText, level, gain, f.srcs and clip(sourcesText(ctx, f.id, f.srcs), 120) or f.where }
		if listed then
			row[#row + 1] = BY_LABEL[f.by]
		end
		Cards.addRef(card, "item", f.id, itemText, rec and rec.q)
		if not slot then
			table.insert(row, 1, f.group)
		end
		rows[#rows + 1] = row
	end
	local columns = { "Item", "Lvl", judge and "Gain" or "Delta", "Where" }
	if listed then
		columns[#columns + 1] = "Listed by"
	end
	if not slot then
		table.insert(columns, 1, "Slot")
	end
	local lines = {}
	if #rows == 0 then
		lines[1] = "No upgrade found" .. (slot and (" for " .. slot) or "") .. (mix and "" or " in the built-in data")
			.. " at level " .. state.level .. "."
	elseif judge then
		if judge.scales then
			lines[1] = "Gain is the largest upgrade percentage " .. judgeText .. " gives over what you wear."
		else
			lines[1] = "Gain is " .. judge.name .. "'s upgrade percentage"
				.. (judge.scale and (" for " .. judge.scale) or "") .. " over what you wear."
		end
		if large then
			lines[#lines + 1] = "large: " .. judge.name .. " gives no number, as for a slot with nothing in it."
		end
		if unseen then
			lines[#lines + 1] = "Rows with ~ are this addon's estimate: " .. judge.name
				.. " gave no verdict for those items."
		end
		if trinkets then
			lines[#lines + 1] = judge.name .. " does not score trinkets: their rows, with ~, are this addon's estimate."
		end
	else
		lines[1] = "Delta is the gain in weighted stat points over what you wear in that slot."
	end
	if listed then
		lines[#lines + 1] = picks.name .. "'s top picks per slot are included."
	elseif picks and picks.count == 0 then
		lines[#lines + 1] = picks.name .. " gave no picks; open its window once so it loads your class."
	end
	card.sections[#card.sections + 1] = {
		heading = "Best upgrades",
		lines = lines,
		table = #rows > 0 and { columns = columns, rows = rows, items = rowItems } or nil,
	}
	if #also > 0 then
		local alsoRows, alsoItems = {}, {}
		for i = 1, #also do
			local f = also[i]
			alsoItems[i] = f.id
			local rec = data.gear[f.id]
			local itemText = clip(rowName(data, f.id), 120)
			alsoRows[i] = { f.group, itemText, f.where }
			Cards.addRef(card, "item", f.id, itemText, rec and rec.q)
		end
		card.sections[#card.sections + 1] = {
			heading = picks.name .. " also lists",
			lines = { judge and ("Neither this addon nor " .. judge.name .. " could score these items.")
				or "This addon could not score these items." },
			table = { columns = { "Slot", "Item", "Where" }, rows = alsoRows, items = alsoItems },
		}
	end
	card.sections[#card.sections + 1] = { heading = "Coverage",
		lines = { COVERAGE, listed and (picks.name .. "'s picks follow its own data and rules.") or nil } }
	card.sources[#card.sources + 1] = Cards.dataSource(ctx)
	card.sources[#card.sources + 1] = { name = "ForeverDB (GPLv3)", note = "Quest, drop and vendor sources" }
	card.sources[#card.sources + 1] = snapshotSource(ctx)
	if judge then
		card.sources[#card.sources + 1] = { name = judge.name, note = "Upgrade percentages, read in the game" }
	end
	if listed then
		card.sources[#card.sources + 1] = { name = SOURCE_NAME[picks.name] or picks.name,
			note = "Top picks per slot, read in the game" }
	end
	for i = 1, #state.warnings do
		card.warnings[#card.warnings + 1] = clip(state.warnings[i], 300)
	end
	if not judge or unseen or trinkets then
		-- at least one shown row (every row, without a judge) is ranked by the built-in weights
		card.warnings[#card.warnings + 1] = "Stat weights are approximate (not measured for Forever)."
	end

	local out = { class = state.class, role = state.role, level = state.level, slot = slot, upgrades = Json.array({}) }
	for i = 1, #top do
		local f = top[i]
		local rec = data.gear[f.id]
		local u = { id = f.id, slot = f.group, delta = f.delta, score = f.score }
		if rec then
			u.name = rec.n
			u.level = (Gear.requiredLevel(rec))
		else
			u.name = rowName(data, f.id)
		end
		if mix then
			u.by = f.by
			u.percent = f.percent
		end
		out.upgrades[i] = u
	end
	return card, out
end
