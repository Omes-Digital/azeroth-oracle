local _, ns = ...
ns.Guide = ns.Guide or {}
local Guide = ns.Guide
local Util = ns.Util
local Json = ns.Json
local Cards = ns.Cards
local Gear = ns.Gear

local concat = table.concat

-- Guide check (contract 11.8): what a player who joins a RestedXP guide part-way has to catch up on. Reads the
-- snapshot part `guide` (5.2), which the game copied out of RestedXP's tables, and compares it with the quest log,
-- the finished quests, the bags and the baked quest data. Nothing here changes the guide. The bank counts for the
-- items section when the snapshot holds the part `bank` (5.2): what the bank held when the player last opened it.
-- Without that part the bank is not read, and the card says so. The mail and the guild bank never count.

local MAX_ROWS = 15 -- a section
local MAX_TOTAL = 60 -- all sections
local MAX_CHAIN = 8 -- prequests followed back from one quest
local MAX_ID = 2147483647
local MAX_STEPS = 4000 -- the most steps the game counts in a guide (5.2): a cut guide with this many may be longer

local STANDING_HEAD = "This check reads your active RestedXP guide only, from your current step on. "
local STANDING = STANDING_HEAD .. "Your bank is not read."
local SKIP_RULES = "The guide skips some steps by its own rules, which this check does not read, so a hand-in listed "
	.. "here may be one the guide would pass over."
local LATER_STEPS = "The guide is long: only part of it was read, so later steps are not checked."
local IN_PART = "Part of the guide could not be read in full, so this check may miss or wrongly list a quest or an "
	.. "item."
local NO_GUIDE = "This snapshot holds no RestedXP guide: RestedXP Guides is not installed, no guide is active, or the "
	.. "snapshot is older than the guide."

local function id(v)
	return Util.isInteger(v) and v >= 1 and v <= MAX_ID
end

local function list(v)
	return type(v) == "table" and v ~= Json.null and v or {}
end

local function set(v)
	local s = {}
	for _, x in ipairs(list(v)) do
		s[x] = true
	end
	return s
end

local function names(data, key)
	return type(data[key]) == "table" and data[key] or {}
end

local function noGuide(ctx, snap)
	local what, how = NO_GUIDE, "Load a guide in RestedXP, then ask again in the game."
	for _, path in ipairs(list(type(snap) == "table" and snap.omitted or nil)) do
		if path == "guide" then
			what = "This snapshot left the RestedXP guide out to stay small enough to copy."
			how = "Ask in the game, where the guide is read fresh."
		end
	end
	return Cards.missing(ctx, "No RestedXP guide to check", what, how), { guide = false }
end

-- The steps that count: from the current one on, each element with its place in the guide's order.
local function remaining(ctx, g)
	local out = { steps = {}, kept = 0, closed = 0 }
	local n = 0
	for _, step in ipairs(g.steps) do
		n = n + 1
		if n % 256 == 0 and ctx.checkpoint then
			ctx.checkpoint()
		end
		if type(step) == "table" and Util.isInteger(step.i) and step.i >= g.current then
			out.kept = out.kept + 1
			if step.shown == false or step.skipped == true or step.done == true then
				out.closed = out.closed + 1
			else
				out.steps[#out.steps + 1] = step
				out.first = out.first or step.i
			end
		end
	end
	return out
end

local function questLabel(quests, q)
	local rec = quests[q]
	if type(rec) == "table" and type(rec.n) == "string" then
		if Util.isInteger(rec.lvl) then
			return rec.n .. " (" .. rec.lvl .. ")"
		end
		return rec.n
	end
	return "Quest " .. q
end

-- The unfinished prequests of quest q, oldest first; `more` is true when the chain goes on past MAX_CHAIN.
local function chain(st, q)
	local back, seen = {}, { [q] = true }
	local cur = st.quests[q]
	local more = false
	while type(cur) == "table" do
		local p = cur.pre
		if not id(p) or seen[p] or st.done(p) then
			break
		end
		if #back == MAX_CHAIN then
			more = true
			break
		end
		seen[p] = true
		back[#back + 1] = p
		cur = st.quests[p]
	end
	local parts = {}
	if more then
		parts[1] = "earlier quests"
	end
	for i = #back, 1, -1 do
		local rec = st.quests[back[i]]
		local name = type(rec) == "table" and type(rec.n) == "string" and rec.n or ("Quest " .. back[i])
		parts[#parts + 1] = name .. (st.inLog[back[i]] and " (in your log)" or "")
	end
	return concat(parts, ", ")
end

local function pickUp(st, q)
	local rec = st.quests[q]
	if type(rec) ~= "table" then
		return "?", "?"
	end
	local zone = names(st.data, "zones")[rec.zone]
	local gv = rec.giver
	if type(gv) == "table" then
		local where = type(zone) == "string" and zone or "?"
		if gv.k == "u" and type(gv.x) == "number" and type(gv.y) == "number" then
			local map = names(st.data, "uimaps")[gv.map]
			where = (type(map) == "string" and map or ("map " .. tostring(gv.map))) .. " " .. Util.fmt1(gv.x / 10) .. ", "
				.. Util.fmt1(gv.y / 10)
		end
		return type(gv.name) == "string" and gv.name or "?", where
	end
	if id(rec.start) then
		local it = names(st.data, "items")[rec.start]
		local name = type(it) == "table" and type(it.n) == "string" and it.n or tostring(rec.start)
		return "item " .. name, type(zone) == "string" and zone or "?"
	end
	return "?", type(zone) == "string" and zone or "?"
end

local function cells(row)
	for i = 1, #row do
		row[i] = Gear.clip(row[i], 120)
	end
	return row
end

-- A section with at most MAX_ROWS of `found` (and what the card's budget still allows), "and N more." after it.
local function tableSection(st, heading, columns, found, none, note)
	local section = { heading = heading }
	local show = math.min(#found, MAX_ROWS, MAX_TOTAL - st.rows)
	local lines = {}
	if #found == 0 then
		lines[1] = none
	else
		if note then
			lines[#lines + 1] = note
		end
		if #found > show then
			lines[#lines + 1] = "and " .. (#found - show) .. " more."
		end
	end
	if show > 0 then
		local rows = {}
		for i = 1, show do
			rows[i] = cells(found[i].row)
			local ref = found[i].ref
			if ref then
				Cards.addRef(st.card, "item", ref.id, rows[i][ref.cell], ref.quality)
			end
		end
		section.table = { columns = columns, rows = rows }
		st.rows = st.rows + show
	end
	if #lines > 0 then
		section.lines = lines
	end
	st.card.sections[#st.card.sections + 1] = section
end

function Guide.check(ctx, args)
	local _ = args
	local snap, data = ctx.snapshot, ctx.data
	if type(snap) ~= "table" then
		return noGuide(ctx, snap)
	end
	local g = snap.guide
	if type(g) ~= "table" or g == Json.null or type(g.steps) ~= "table" or not Util.isInteger(g.current)
		or not Util.isInteger(g.total) then
		return noGuide(ctx, snap)
	end
	if type(data) ~= "table" or type(data.quests) ~= "table" then
		return Cards.missing(ctx, "Quest data is not loaded", "The baked quest table is not available.",
			"Reload the game so the data addon loads. If that does not help, install AzerothOracle_Data again."),
			{ guide = false }
	end

	local char = type(snap.character) == "table" and snap.character or {}
	local questsPart = type(snap.quests) == "table" and snap.quests or {}
	local completed = set(questsPart.completed)
	local accountDone = set(g.accountDone)
	local inLog = {}
	for _, q in ipairs(list(questsPart.log)) do
		if type(q) == "table" and id(q.id) then
			inLog[q.id] = q
		end
	end
	local bags = {}
	for _, it in ipairs(list(type(snap.bags) == "table" and snap.bags.items or nil)) do
		if type(it) == "table" and id(it.id) and Util.isInteger(it.count) then
			bags[it.id] = it.count
		end
	end

	-- The bank as the player last opened it, when the snapshot holds that part with a usable age.
	local bank, bankAge, bankCut, bankLate
	local bankPart = type(snap.bank) == "table" and snap.bank ~= Json.null and snap.bank or nil
	if bankPart and Util.isInteger(bankPart.at) then
		bank = {}
		for _, it in ipairs(list(bankPart.items)) do
			if type(it) == "table" and id(it.id) and Util.isInteger(it.count) then
				bank[it.id] = it.count
			end
		end
		bankAge = Util.age(ctx.now >= bankPart.at and (ctx.now - bankPart.at) or 0)
		bankCut = bankPart.truncated == true
		bankLate = bankPart.late == true -- the bank closed while a read still waited (5.2, 9.3)
	end

	local rem = remaining(ctx, g)

	-- First pass: where the guide first picks up, hands in and banks things, and which quests an element marked
	-- `account` names. The order of an element is its step's place times 100 plus its own place.
	local acceptAt, turninAt, depositAt, accountNamed, used = {}, {}, {}, {}, {}
	for s, step in ipairs(rem.steps) do
		if s % 256 == 0 and ctx.checkpoint then
			ctx.checkpoint()
		end
		for e, el in ipairs(list(step.els)) do
			if type(el) == "table" then
				local at = s * 100 + e
				local q = id(el.quest) and el.quest or nil
				if q then
					used[q] = true
					if el.account == true then
						accountNamed[q] = true
					end
					if (el.t == "accept" or el.t == "daily") and not acceptAt[q] then
						acceptAt[q] = at
					elseif (el.t == "turnin" or el.t == "dailyturnin") and not turninAt[q] then
						turninAt[q] = at
					end
				end
				if el.t == "bankdeposit" and id(el.item) and not depositAt[el.item] then
					depositAt[el.item] = at
				end
			end
		end
	end

	local card = Cards.new(ctx, "whatnext", "Guide check")
	local name = type(g.name) == "string" and Gear.clip(g.name, 200) or ""
	card.subtitle = name ~= "" and name or "RestedXP guide"
	local st = { card = card, data = data, quests = data.quests, inLog = inLog, rows = 0 }
	function st.done(q)
		return completed[q] == true or (accountNamed[q] == true and accountDone[q] == true)
	end

	-- Second pass: the findings, in the guide's order.
	local handIns, blocked, items = {}, {}, {}
	local listed, blockedSeen, xpSeen = {}, {}, {}
	local xpSum = 0
	local levelLine
	local level = Util.isInteger(char.level) and char.level or nil
	local you = level and ("; you are level " .. level .. ".") or "."
	for s, step in ipairs(rem.steps) do
		if s % 256 == 0 and ctx.checkpoint then
			ctx.checkpoint()
		end
		if not levelLine and Util.isInteger(step.level) and step.level >= 1 then
			levelLine = "Step " .. step.i .. " is written for level " .. step.level .. you
		end
		for e, el in ipairs(list(step.els)) do
			if type(el) == "table" then
				local at = s * 100 + e
				local t = el.t
				local q = id(el.quest) and el.quest or nil
				if q and (t == "turnin" or t == "complete") then
					if st.done(q) then
						local rec = data.quests[q]
						if t == "turnin" and not xpSeen[q] and type(rec) == "table" and Util.isInteger(rec.xp) and rec.xp > 0 then
							xpSeen[q] = true
							xpSum = xpSum + rec.xp
						end
					elseif not inLog[q] and not (acceptAt[q] and acceptAt[q] < at) and not listed[q] then
						listed[q] = true
						local from, where = pickUp(st, q)
						handIns[#handIns + 1] = { row = { tostring(step.i), questLabel(data.quests, q), from, where, chain(st, q) } }
					end
				elseif q and t == "accept" and not st.done(q) and not inLog[q] and not blockedSeen[q] then
					local rec = data.quests[q]
					local p = type(rec) == "table" and rec.pre or nil
					if id(p) and not st.done(p) and not (acceptAt[p] and acceptAt[p] < at)
						and not (turninAt[p] and turninAt[p] < at) then
						blockedSeen[q] = true
						blocked[#blocked + 1] = { row = { tostring(step.i), questLabel(data.quests, q), chain(st, q) } }
					end
				elseif (t == "bankwithdraw" or (t == "collect" and el.bank == true)) and id(el.item) then
					local need = t == "collect" and (Util.isInteger(el.qty) and el.qty >= 1 and el.qty or 1) or 1
					local inBags = bags[el.item] or 0
					local inBank = bank and (bank[el.item] or 0) or 0
					local have = inBags + inBank
					local banked = t == "bankwithdraw" and depositAt[el.item] and depositAt[el.item] < at
					-- RestedXP holds a collect for met once its quest is handed in or complete, and, when the items count
					-- for no single objective (no `obj`), as soon as the quest is in the log
					local met = t == "collect" and q ~= nil
						and (st.done(q) or (inLog[q] ~= nil and (inLog[q].complete == true or not id(el.obj))))
					if have < need and not banked and not met then
						local it = names(data, "items")[el.item]
						local known = type(it) == "table" and type(it.n) == "string"
						local row = { tostring(step.i), known and it.n or ("item " .. el.item),
							t == "collect" and tostring(need) or "from the bank", tostring(inBags) }
						if bank then
							row[5] = tostring(inBank)
						end
						items[#items + 1] = { row = row, ref = known and { id = el.item, cell = 2, quality = it.q } or nil }
					end
				elseif (t == "xp" or t == "maxlevel") and not levelLine and Util.isInteger(el.level) and el.level >= 1 then
					levelLine = "Step " .. step.i .. (t == "xp" and " asks for level " .. el.level
						or " is for level " .. el.level .. " or lower") .. you
				end
			end
		end
	end

	local unused = {}
	for _, q in ipairs(list(questsPart.log)) do
		if type(q) == "table" and id(q.id) and not used[q.id] then
			local title = type(q.title) == "string" and q.title ~= "" and q.title or ("Quest " .. q.id)
			unused[#unused + 1] = { row = { title .. (Util.isInteger(q.level) and (" (" .. q.level .. ")") or ""),
				q.complete == true and "ready to hand in" or "open" } }
		end
	end

	-- Summary.
	local summary = {
		-- "at least" only when the count itself stopped at its limit; with fewer steps every one was counted
		"Step " .. g.current .. " of " .. (g.truncated == true and g.total >= MAX_STEPS and "at least " or "")
			.. g.total .. " in your active RestedXP guide.",
	}
	if rem.kept == 0 then
		summary[2] = "No step from here on has anything I can check."
	else
		summary[2] = "I can check " .. rem.kept .. " steps from here on; " .. rem.closed
			.. " of them are already done, skipped or hidden."
	end
	summary[3] = rem.first and ("First open step: " .. rem.first .. ".") or "No open step is left in this guide."
	local age = Util.isInteger(g.at) and ctx.now >= g.at and (ctx.now - g.at) or nil
	if age then
		summary[4] = "The guide was read " .. Util.age(age) .. " ago."
	end
	card.sections[1] = { heading = "Summary", lines = summary }
	-- steps behind the current one, of all (5.1): the window's bar. Not when the count stopped at its limit: the
	-- total is not known then, and no bar is better than a wrong one.
	if not (g.truncated == true and g.total >= MAX_STEPS) and g.current >= 1 and g.current <= g.total then
		card.sections[1].progress = { done = g.current - 1, total = g.total }
	end

	tableSection(st, "Hand-ins you cannot make yet", { "Step", "Quest", "Pick up from", "Where", "Do first" }, handIns,
		"Every quest the guide hands in from here on is done, in your log, or picked up by the guide first.")
	tableSection(st, "Pick-ups that are blocked", { "Step", "Quest", "Do first" }, blocked,
		"No pick-up from here on waits for a quest you have not done.")
	if bank then
		local late = bankLate and (" Your bank changed as you closed it and that change was not read, so the count "
			.. "may be off: open your bank again.") or ""
		tableSection(st, "Items the guide counts on", { "Step", "Item", "Needs", "In bags", "In bank" }, items,
			"Your bags and your bank, as you last opened it " .. bankAge .. " ago, hold everything the guide takes "
				.. "from the bank." .. late,
			"Your bank is counted as you last opened it, " .. bankAge .. " ago. What you put in or took out since is "
				.. "not." .. (bankCut and " The bank list was cut at a limit, so an item may be in the bank without "
				.. "being counted." or "") .. late)
	else
		tableSection(st, "Items the guide counts on", { "Step", "Item", "Needs", "In bags" }, items,
			"The guide takes nothing from the bank that your bags lack. Your bank is not read.",
			"Your bank is not read, so what is missing here may be in it.")
	end
	tableSection(st, "In your log, not in the guide", { "Quest", "State" }, unused,
		#list(questsPart.log) == 0 and "Your quest log is empty." or "The guide uses every quest in your log from here on.")

	local levelLines = { levelLine or "The guide names no level from here on." }
	if xpSum > 0 then
		levelLines[2] = "The guide counted on about " .. xpSum .. " experience from quests that are already done."
	end
	card.sections[#card.sections + 1] = { heading = "Level", lines = levelLines }

	local guideSource = { name = "RestedXP Guides (read from your installed copy)",
		note = "The steps of your active guide" }
	if age then
		guideSource.age = age
	end
	card.sources[1] = guideSource
	card.sources[2] = { name = "ForeverDB (GPLv3)", note = "Quest names, givers, prequests and experience" }
	local src = { name = "Character snapshot",
		note = bank and "Level, quest log, finished quests, bags and bank" or "Level, quest log, finished quests and bags" }
	if Util.isInteger(snap.savedAt) and ctx.now >= snap.savedAt then
		src.age = ctx.now - snap.savedAt
	end
	card.sources[3] = src
	if card.refs then
		card.sources[4] = Cards.dataSource(ctx) -- the item names
	end

	card.warnings[1] = bank and (STANDING_HEAD .. "Your bank is counted as you last opened it, " .. bankAge .. " ago."
		.. (bankLate and " It changed as you closed it, so the count may be off." or "")) or STANDING
	card.warnings[2] = SKIP_RULES
	if g.truncated == true then
		card.warnings[#card.warnings + 1] = LATER_STEPS
	end
	if g.partial == true then
		card.warnings[#card.warnings + 1] = IN_PART
	end
	if type(questsPart.completed) ~= "table" then
		card.warnings[#card.warnings + 1] = "I cannot see which quests you have finished, so finished quests may be "
			.. "listed here."
	end

	return card, { guide = true, current = g.current, total = g.total, checked = rem.kept, handIns = #handIns,
		blocked = #blocked, items = #items, unused = #unused }
end
