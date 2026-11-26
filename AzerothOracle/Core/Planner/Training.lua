local _, ns = ...
ns.Training = ns.Training or {}
local Training = ns.Training
local Util = ns.Util
local Json = ns.Json
local Cards = ns.Cards
local Gear = ns.Gear

local min = math.min

-- Spells to train (contract 11.6).

local COVERAGE = "Covers class trainer spells and their costs from What's Training data (secondary, its sources are "
	.. "not stated). Not covered: spells taught by quests or items, pet and demon abilities, talents, racial spells."

local MAX_ROWS = 60

-- Rows of data.classSpells come as { level, id, cost, name, req?, fac = "Alliance"|"Horde"?, race = raceId? } (the
-- baked shape: the first five positional, fac and race named) or with every field named. This is the one reader
-- of those rows.
local function entry(row)
	if type(row) ~= "table" then
		return nil
	end
	return {
		level = row.level or row[1],
		id = row.id or row[2],
		cost = row.cost or row[3] or 0,
		name = row.name or row[4],
		req = row.req or row[5],
		fac = row.fac,
		race = row.race,
	}
end
Training.entry = entry

-- restriction(e) -> "(Alliance only)" | "(Horde only)" | "(race-restricted)" | nil, for a spell only some
-- characters can learn.
function Training.restriction(e)
	if e.race ~= nil then
		return "(race-restricted)"
	elseif e.fac == "Alliance" or e.fac == "Horde" then
		return "(" .. e.fac .. " only)"
	elseif e.fac ~= nil then
		return "(race-restricted)"
	end
	return nil
end

local function normalised(rows)
	local out = {}
	for i = 1, #rows do
		local e = entry(rows[i])
		if e and type(e.level) == "number" and type(e.id) == "number" then
			e.name = e.name or ("spell " .. e.id)
			out[#out + 1] = e
		end
	end
	return out
end
Training.rows = normalised

-- list(ctx, args) -> card, data. args = { class = classFile?, level = integer? }
function Training.list(ctx, args)
	args = args or {}
	local snap = ctx.snapshot
	local char = type(snap) == "table" and type(snap.character) == "table" and snap.character or nil
	local class = args.class or (char and char.class)
	if type(class) ~= "string" then
		return Cards.missing(ctx, "Spells to train need a class", "I do not know which class to list spells for.",
			"Log in a character, or name a class: for example spells to train for a warrior."), {}
	end
	local level = char and type(char.level) == "number" and char.level or 1
	local upTo = args.level or min(level + 4, 60)
	local all = type(ctx.data) == "table" and type(ctx.data.classSpells) == "table" and ctx.data.classSpells[class]
	if type(all) ~= "table" then
		return Cards.missing(ctx, "No trainer data for " .. Gear.clip(class, 40),
			"The built-in data has no class trainer spells for " .. Gear.clip(class, 40) .. ".",
			"Check the class name. If it is right, install AzerothOracle_Data again from the release."), {}
	end
	local rows = {}
	local restrictedShown = false
	for _, e in ipairs(normalised(all)) do
		-- A row for another side or race is not for this character. Without that fact (no snapshot) the row stays,
		-- marked, and is left out of the total.
		local wrongSide = e.fac ~= nil and char and char.faction ~= nil and e.fac ~= char.faction
		local wrongRace = e.race ~= nil and char and char.raceId ~= nil and e.race ~= char.raceId
		if not wrongSide and not wrongRace then
			local sideKnown = e.fac == nil or (char and char.faction ~= nil)
			local raceKnown = e.race == nil or (char and char.raceId ~= nil)
			if not (sideKnown and raceKnown) then
				e.restricted = Training.restriction(e)
				restrictedShown = true
			end
			rows[#rows + 1] = e
		end
	end

	local known = {}
	local hasSpellbook = type(snap) == "table" and type(snap.spells) == "table" and type(snap.spells.known) == "table"
	if hasSpellbook then
		for _, id in ipairs(snap.spells.known) do
			known[id] = true
		end
	end
	local names = {}
	for i = 1, #rows do
		names[rows[i].id] = rows[i].name
	end

	local list = {}
	local inList = {}
	for i = 1, #rows do
		local e = rows[i]
		if e.level <= upTo and not known[e.id] then
			list[#list + 1] = e
			inList[e.id] = true
		end
	end
	table.sort(list, function(a, b)
		if a.level ~= b.level then
			return a.level < b.level
		end
		if a.name ~= b.name then
			return Util.bytesLess(a.name, b.name)
		end
		return a.id < b.id
	end)

	local available, coming = {}, {}
	for i = 1, #list do
		local e = list[i]
		if e.level <= level then
			available[#available + 1] = e
		else
			coming[#coming + 1] = e
		end
	end

	-- A req id counts only when it is a row of this class's list (the snapshot tests no other ids, 9.2, so a rank 1
	-- spell taught at level 1 or by a quest is never "known" and must not be reported missing).
	local function note(e)
		local needs = {}
		for _, r in ipairs(type(e.req) == "table" and e.req or {}) do
			if names[r] and not known[r] and not inList[r] then
				needs[#needs + 1] = names[r]
			end
		end
		local parts = {}
		if #needs > 0 then
			parts[1] = "needs " .. table.concat(needs, ", ")
		end
		if e.restricted then
			parts[#parts + 1] = e.restricted
		end
		return table.concat(parts, "; ")
	end

	local shownSpells = {}
	local function tableOf(group)
		local out = {}
		for i = 1, min(#group, MAX_ROWS) do
			local e = group[i]
			local cell = Gear.clip(e.name, 120)
			out[i] = { tostring(e.level), cell, Util.money(e.cost), Gear.clip(note(e), 120) }
			shownSpells[#shownSpells + 1] = { id = e.id, name = cell }
		end
		return { columns = { "Level", "Spell", "Cost", "Note" }, rows = out }
	end

	local total = 0
	for i = 1, #available do
		if not available[i].restricted then
			total = total + available[i].cost
		end
	end
	local availLines = { "Total: " .. Util.money(total) }
	if restrictedShown then
		availLines[#availLines + 1] = "Spells marked Alliance only, Horde only or race-restricted are not in the total."
	end
	if #available > MAX_ROWS then
		availLines[#availLines + 1] = "Showing the first " .. MAX_ROWS .. " of " .. #available .. " spells."
	end
	local comingLines
	if #coming > MAX_ROWS then
		comingLines = { "Showing the first " .. MAX_ROWS .. " of " .. #coming .. " spells." }
	end

	local card = Cards.new(ctx, "training", Gear.capitalise(class) .. " spells to train")
	card.subtitle = "Character level " .. level .. ", looking ahead to level " .. upTo
	card.sections[1] = { heading = "Available now", lines = availLines, table = tableOf(available) }
	card.sections[2] = { heading = "Coming up", lines = comingLines, table = tableOf(coming) }
	card.sections[3] = { heading = "Coverage", lines = { COVERAGE } }
	for i = 1, #shownSpells do
		Cards.addRef(card, "spell", shownSpells[i].id, shownSpells[i].name)
	end
	card.sources[1] = { name = "What's Training data (MIT)", note = "secondary" }
	card.sources[2] = Cards.dataSource(ctx)
	if not hasSpellbook then
		card.warnings[1] = "I cannot see your spellbook yet, so spells you already know are listed too."
	end

	local out = { class = class, level = level, upTo = upTo, available = Json.array({}), coming = Json.array({}) }
	for i = 1, #available do
		out.available[i] = { id = available[i].id, level = available[i].level, cost = available[i].cost }
	end
	for i = 1, #coming do
		out.coming[i] = { id = coming[i].id, level = coming[i].level, cost = coming[i].cost }
	end
	return card, out
end
