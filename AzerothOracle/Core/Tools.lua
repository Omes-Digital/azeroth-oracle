local _, ns = ...
ns.Tools = ns.Tools or {}
local Tools = ns.Tools
local Util = ns.Util
local Json = ns.Json
local Cards = ns.Cards
local Registry = ns.Registry
local Prices = ns.Prices
local Gear = ns.Gear
local Training = ns.Training
local Lookup = ns.Lookup
local WhatNext = ns.WhatNext
local Guide = ns.Guide
local Sell = ns.Sell
local Craft = ns.Craft

local find, lower, gsub, format = string.find, string.lower, string.gsub, string.format
local min = math.min

-- Every tool of contract 3.3: parameters, descriptions and run functions. The planners live in Core/Planner.

local WEEK = 7 * 86400

local SLOTS = { "head", "neck", "shoulder", "back", "chest", "wrist", "hands", "waist", "legs", "feet", "finger",
	"trinket", "mainhand", "offhand", "ranged" }
local ROLES = { "tank", "healer", "melee", "ranged", "caster" }
local KINDS = { "recipe", "item", "quest", "npc", "spell" }
local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }

local clip = Gear.clip

local function names(data, key)
	return type(data) == "table" and type(data[key]) == "table" and data[key] or {}
end

local function tick(ctx, n)
	if n % 256 == 0 and ctx and ctx.checkpoint then
		ctx.checkpoint()
	end
end

-- Item resolution (price_check, scan lists) -----------------------------------------------------------------

local function norm(s)
	s = lower(s)
	s = gsub(s, "^the ", "")
	return s
end

-- Up to `limit` item ids for a name or a decimal id: exact name matches, else shortest substring matches.
local function resolveItem(ctx, data, token, limit)
	if find(token, "^%d+$") then
		local id = tonumber(token)
		if names(data, "items")[id] or names(data, "gear")[id] then
			return { id }
		end
		return {}
	end
	local qn = norm(Util.trim(token))
	if qn == "" then
		return {}
	end
	local hits, n = {}, 0
	local items, gear = names(data, "items"), names(data, "gear")
	local function consider(id, rec)
		n = n + 1
		tick(ctx, n)
		if type(rec) == "table" and type(rec.n) == "string" then
			local name = norm(rec.n)
			if name == qn then
				hits[#hits + 1] = { id = id, exact = true, len = #name }
			elseif find(name, qn, 1, true) then
				hits[#hits + 1] = { id = id, exact = false, len = #name }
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
	table.sort(hits, function(a, b)
		if a.exact ~= b.exact then
			return a.exact
		end
		if a.len ~= b.len then
			return a.len < b.len
		end
		return a.id < b.id
	end)
	local out = {}
	for i = 1, min(#hits, limit) do
		out[i] = hits[i].id
	end
	return out
end

-- One item for a name or an id: the best match, and for a plural ("copper bars") the match of the singular.
local function resolveOne(ctx, data, token)
	local found = resolveItem(ctx, data, token, 1)
	if #found == 0 then
		local singular = gsub(Util.trim(token), "[sS]$", "")
		if singular ~= "" and singular ~= Util.trim(token) and not find(singular, "^%d+$") then
			found = resolveItem(ctx, data, singular, 1)
		end
	end
	return found[1]
end

-- character_snapshot ----------------------------------------------------------------------------------------

local LEFT_OUT = "left out to keep the snapshot within its size limit"
-- `late` on bank, mail and guild bank (5.2, 9.3): the window closed while a read still waited.
local LATE = "changed as you closed it"

-- One row of the Parts table. `omitted` is the snapshot's list of parts given up for size (9.7): such a part was
-- read and left out, so its row says that and gives no advice. `at` overrides the part's own time. A part with
-- `late` needs a visit whatever its age.
local function partRow(now, name, part, how, omitted, at)
	if type(part) ~= "table" or type(part.at) ~= "number" then
		for _, path in ipairs(type(omitted) == "table" and omitted or {}) do
			if path == name then
				return { name, "-", LEFT_OUT }
			end
		end
		return { name, "-", "missing: " .. how }
	end
	local age = now - (at or part.at)
	-- the age as a share of the week after which a part counts as old; partsSection moves it to the table
	local share = math.max(0, math.min(100, math.floor(age / WEEK * 100)))
	if part.late == true then
		return { name, Util.age(age), LATE .. ": " .. how .. " again", share = share }
	end
	if age > WEEK then
		return { name, Util.age(age), "older than 7 days: " .. how, share = share }
	end
	return { name, Util.age(age), "ok", share = share }
end

-- Kinds of item and their total in a list of { id, count }.
local function stockTotals(items)
	local total = 0
	for _, it in ipairs(items or {}) do
		total = total + (it.count or 0)
	end
	return #(items or {}) .. " kinds of item, " .. format("%.0f", total) .. " in total"
end

local CUT = " (the list was cut at a limit)"
local LATE_NOTE = " (" .. LATE .. ": the last change is not counted)"

-- The time the oldest tab of a guild bank part was read: its staleness goes by that, so a tab read today does not
-- hide one read months ago. The part's own `at` is the newest tab (5.2).
local function guildBankOldest(guild)
	local oldest = type(guild.at) == "number" and guild.at or nil
	for _, tab in ipairs(guild.tabs or {}) do
		if type(tab) == "table" and type(tab.at) == "number" and (not oldest or tab.at < oldest) then
			oldest = tab.at
		end
	end
	return oldest or 0
end

-- The lines and sections of the wider character data (5.2): experience, reputation and achievements as lines of
-- the Character section; talents, the stored items and the other characters as sections of their own. A part
-- that is not in the snapshot adds nothing here; the Parts table says what to open for it.
local function widerLines(snap, lines)
	local xp = snap.xp
	if type(xp) == "table" and xp.cap == true then
		-- the level cap: a level that needs no experience has none to show, and no rest bonus
		lines[#lines + 1] = "Experience: none to read at the level cap, " .. (xp.resting and "resting now" or "not resting")
	elseif type(xp) == "table" then
		lines[#lines + 1] = "Experience: " .. tostring(xp.xp) .. " of " .. tostring(xp.max) .. " for this level"
		lines[#lines + 1] = "Rested experience: " .. (xp.rested and tostring(xp.rested) or "none") .. ", "
			.. (xp.resting and "resting now" or "not resting")
	end
	local rep = snap.reputation
	if type(rep) == "table" then
		lines[#lines + 1] = "Reputation: " .. #(rep.factions or {}) .. " factions"
			.. (rep.collapsed and " (some headers are collapsed, their factions are not read)" or "")
			.. (rep.truncated and CUT or "")
	end
	local ach = snap.achievements
	if type(ach) == "table" then
		lines[#lines + 1] = "Achievements: " .. tostring(ach.completed) .. " completed, " .. tostring(ach.points)
			.. " points"
	end
end

local function widerSections(snap, now, card)
	local talents = snap.talents
	if type(talents) == "table" then
		local lines = {}
		for _, tree in ipairs(talents.trees or {}) do
			lines[#lines + 1] = clip(tostring(tree.name) .. ": " .. tostring(tree.points) .. " points", 400)
		end
		lines[#lines + 1] = "Talents taken: " .. #(talents.taken or {}) .. (talents.truncated and CUT or "")
		card.sections[#card.sections + 1] = { heading = "Talents", lines = lines }
	end

	local stored = {}
	local bank, mail, guild = snap.bank, snap.mail, snap.guildBank
	if type(bank) == "table" then
		stored[#stored + 1] = "Bank: " .. stockTotals(bank.items) .. ", read " .. Util.age(now - (bank.at or now))
			.. " ago" .. (bank.truncated and CUT or "") .. (bank.late == true and LATE_NOTE or "")
	end
	if type(mail) == "table" then
		stored[#stored + 1] = "Mail: " .. tostring(mail.mails) .. " mails, " .. Util.money(mail.money or 0)
			.. " attached, " .. stockTotals(mail.items) .. ", read " .. Util.age(now - (mail.at or now)) .. " ago"
			.. (mail.partial and " (the mailbox showed only part of your mail)" or "") .. (mail.truncated and CUT or "")
			.. (mail.late == true and LATE_NOTE or "")
	end
	if type(guild) == "table" then
		local all = {}
		local newest, oldest = Util.age(now - (guild.at or now)), Util.age(now - guildBankOldest(guild))
		for _, tab in ipairs(guild.tabs or {}) do
			for _, it in ipairs(tab.items or {}) do
				all[#all + 1] = it
			end
		end
		local kinds = {}
		for _, it in ipairs(all) do
			kinds[it.id] = true
		end
		local n = 0
		for _ in pairs(kinds) do
			n = n + 1
		end
		local total = 0
		for _, it in ipairs(all) do
			total = total + (it.count or 0)
		end
		stored[#stored + 1] = "Guild bank: " .. #(guild.tabs or {}) .. " tabs seen, " .. n .. " kinds of item, "
			.. format("%.0f", total) .. " in total, "
			.. (newest == oldest and ("last read " .. newest) or ("tabs read between " .. newest .. " and " .. oldest))
			.. " ago" .. (guild.truncated and CUT or "") .. (guild.late == true and LATE_NOTE or "")
	end
	if #stored > 0 then
		card.sections[#card.sections + 1] = { heading = "Bank, mail and guild bank", lines = stored }
	end

	-- The player's auctions: how many and how old, never which items (sell_advice shows those).
	local auctions = snap.auctions
	if type(auctions) == "table" then
		local kinds, n, total = {}, 0, 0
		for _, it in ipairs(auctions.items or {}) do
			if not kinds[it.id] then
				kinds[it.id] = true
				n = n + 1
			end
			total = total + (it.count or 0)
		end
		card.sections[#card.sections + 1] = { heading = "Auctions", lines = {
			#(auctions.items or {}) .. " auctions of " .. n .. " kinds of item, " .. format("%.0f", total)
				.. " in total, read " .. Util.age(now - (auctions.at or now)) .. " ago"
				.. (auctions.partial and " (the game held only part of the list)" or "")
				.. (auctions.truncated and " (the addon keeps the first 200)" or ""),
		} }
	end

	local others = snap.others
	if type(others) == "table" and #(others.list or {}) > 0 then
		local rows = {}
		for i, o in ipairs(others.list) do
			if i > 20 then
				break
			end
			local profs = {}
			for _, p in ipairs(o.professions or {}) do
				profs[#profs + 1] = tostring(p.name) .. " " .. tostring(p.skill) .. "/" .. tostring(p.max)
			end
			rows[#rows + 1] = {
				clip(tostring(o.name) .. " (" .. tostring(o.realm) .. ")", 120),
				clip(tostring(o.level) .. " " .. Gear.capitalise(tostring(o.class)), 120),
				type(o.money) == "number" and Util.money(o.money) or "-",
				#profs > 0 and clip(table.concat(profs, ", "), 120) or "-",
				Util.age(now - (o.at or now)) .. " ago",
			}
		end
		card.sections[#card.sections + 1] = {
			heading = "Other characters" .. (others.truncated and " (not complete)" or ""),
			table = { columns = { "Character", "Level", "Money", "Professions", "Saved" }, rows = rows },
		}
	end
end

local AT_CAP = "at the level cap: no experience to read"

-- The Parts table (11.9): a row per part with its age and its state, and what to do or open for a part that is
-- missing or older than 7 days. A part that is stale adds a warning to `warnings`. The snapshot card and the card
-- of the Refresh button (Tools.knownCard) share it, so both say the same of every part.
local OFF = "switched off in Settings"

-- ctx.off (3.1): the parts the player switched off in Settings, a list of names; as a set, or nil.
local function offSet(list)
	if type(list) ~= "table" then
		return nil
	end
	local set = {}
	for _, name in ipairs(list) do
		if type(name) == "string" then
			set[name] = true
		end
	end
	return set
end

local function partsSection(snap, now, warnings, off)
	local parts = {
		partRow(now, "character", snap.character, "log in and ask again"),
		partRow(now, "money", snap.money, "log in and ask again"),
		partRow(now, "zone", snap.zone, "reload the game"),
		partRow(now, "professions", snap.professions, "log in and ask again"),
		partRow(now, "bags", snap.bags, "log in and ask again"),
		partRow(now, "equipped", snap.equipped, "log in and ask again"),
		partRow(now, "quests", snap.quests, "log in and ask again"),
		partRow(now, "spells", snap.spells, "reload with the data addon loaded"),
	}
	-- The wider character data: each part may be missing for good (no guild, no other character, a game type
	-- without achievements), so a missing one gets its row and no warning. One that has grown old warns.
	local omitted = snap.omitted
	local guild = snap.guildBank
	local wider = {
		partRow(now, "xp", snap.xp, "log in and ask again", omitted),
		partRow(now, "talents", snap.talents, "log in and ask again", omitted),
		partRow(now, "reputation", snap.reputation, "log in and ask again", omitted),
		partRow(now, "achievements", snap.achievements, "this game type may have none", omitted),
		partRow(now, "bank", snap.bank, "open your bank", omitted),
		partRow(now, "mail", snap.mail, "open a mailbox", omitted),
		partRow(now, "guildBank", guild, "open your guild bank and look at its tabs", omitted,
			type(guild) == "table" and guildBankOldest(guild) or nil),
		partRow(now, "auctions", snap.auctions, "open the Auctions tab at the auction house", omitted),
		partRow(now, "others", snap.others, "log in your other characters once", omitted),
	}
	local quiet = { zone = true }
	-- at the level cap there is no experience to read, however long ago that was seen: nothing to do, no warning
	if type(snap.xp) == "table" and snap.xp.cap == true and wider[1][2] ~= "-" then
		wider[1][3] = AT_CAP
		quiet.xp = true
	end
	for _, row in ipairs(wider) do
		-- a part the player switched off in Settings (9.8): nothing to do, no warning
		if type(off) == "table" and off[row[1]] == true then
			row[2], row[3], row.share = "-", OFF, nil
			quiet[row[1]] = true
		end
		if find(row[3], "^missing") or row[3] == LEFT_OUT then
			quiet[row[1]] = true
		end
		parts[#parts + 1] = row
	end
	for _, row in ipairs(parts) do
		if row[3] ~= "ok" and not quiet[row[1]] and #warnings < 20 then
			local late = string.sub(row[3], 1, #LATE) == LATE
			warnings[#warnings + 1] = "Snapshot part " .. row[1] .. (late and " " or " is ") .. row[3] .. "."
		end
	end
	-- one share a row (5.1): how much of the 7 days a part has used up, -1 for a part that has no age
	local shares = {}
	for i, row in ipairs(parts) do
		shares[i] = row.share or -1
		row.share = nil
	end
	return { heading = "Parts", table = { columns = { "Part", "Age", "Status" }, rows = parts, shares = shares } }
end

local function snapshotRun(ctx, _)
	local snap = ctx.snapshot
	if type(snap) ~= "table" or type(snap.character) ~= "table" then
		return Cards.missing(ctx, "No character snapshot",
			"I have no snapshot of your character yet, so I cannot tell what you know or carry.",
			"Log in a character in the game and ask again, or paste a snapshot copied with the Copy button of the "
				.. "addon's window."), {}
	end
	local now = ctx.now
	local c = snap.character
	local card = Cards.new(ctx, "snapshot", clip("Character snapshot: " .. tostring(c.name or c.class), 120))
	card.subtitle = clip(string.format("%s %s %s, level %s, %s", tostring(c.faction or "?"), tostring(c.race or "?"),
		Gear.capitalise(tostring(c.class)), tostring(c.level), tostring(c.realm or "?")), 200)

	local lines = {}
	if type(snap.money) == "table" and type(snap.money.copper) == "number" then
		lines[#lines + 1] = "Money: " .. Util.money(snap.money.copper)
	end
	if type(snap.zone) == "table" and snap.zone.name then
		lines[#lines + 1] = "Zone: " .. tostring(snap.zone.name)
	end
	if type(snap.bags) == "table" then
		local count = 0
		for _, it in ipairs(snap.bags.items or {}) do
			count = count + (it.count or 0)
		end
		lines[#lines + 1] = "Bags: " .. #(snap.bags.items or {}) .. " kinds of item, " .. count .. " in total"
	end
	if type(snap.equipped) == "table" then
		lines[#lines + 1] = "Equipped items: " .. #(snap.equipped.slots or {})
	end
	if type(snap.quests) == "table" then
		lines[#lines + 1] = "Quest log: " .. #(snap.quests.log or {}) .. " quests"
		if type(snap.quests.completed) == "table" then
			lines[#lines + 1] = "Completed quests: " .. #snap.quests.completed
		end
	end
	if type(snap.spells) == "table" then
		lines[#lines + 1] = "Class spells known: " .. #(snap.spells.known or {})
	end
	widerLines(snap, lines)
	if snap.synthetic then
		lines[#lines + 1] = "This snapshot is synthetic (a test fixture)."
	end
	card.sections[#card.sections + 1] = { heading = "Character", lines = #lines > 0 and lines or { "No details." } }

	-- Professions with their captures.
	local recipes = type(snap.recipes) == "table" and snap.recipes.bySkillLine or {}
	local trainers = type(snap.trainer) == "table" and snap.trainer.bySkillLine or {}
	local function byLine(list, sl)
		for _, e in ipairs(list) do
			if e.skillLine == sl then
				return e
			end
		end
		return nil
	end
	local rows = {}
	local warnings = {}
	local plist = type(snap.professions) == "table" and snap.professions.list or {}
	for _, p in ipairs(plist) do
		local r, t = byLine(recipes, p.skillLine), byLine(trainers, p.skillLine)
		local rText, tText = "not seen", "not seen"
		if r then
			rText = #(r.known or {}) .. " known" .. (r.partial and " (partial)" or "") .. ", " .. Util.age(now - (r.at or now))
			if now - (r.at or now) > WEEK then
				warnings[#warnings + 1] = "Your " .. p.name .. " recipes were read more than 7 days ago. Open your " ..
					p.name .. " window to refresh them."
			end
		else
			warnings[#warnings + 1] = "Open your " .. p.name .. " window so I can see which recipes you know."
		end
		if t then
			tText = #(t.services or {}) .. " services" .. (t.partial and " (partial)" or "") .. ", " ..
				Util.age(now - (t.at or now))
		else
			warnings[#warnings + 1] = "Visit a " .. p.name .. " trainer to read recipe costs."
		end
		rows[#rows + 1] = { clip(p.name, 120), p.skill .. "/" .. p.max, rText, tText }
	end
	if #rows > 0 then
		card.sections[#card.sections + 1] = { heading = "Professions",
			table = { columns = { "Profession", "Skill", "Recipes", "Trainer" }, rows = rows } }
	else
		card.sections[#card.sections + 1] = { heading = "Professions", lines = { "No professions learned." } }
	end

	widerSections(snap, now, card)

	card.sections[#card.sections + 1] = partsSection(snap, now, warnings, offSet(ctx.off))
	for i = 1, min(#warnings, 20) do
		card.warnings[i] = clip(warnings[i], 300)
	end

	local src = { name = "Character snapshot", note = "Read in the game" }
	if type(snap.savedAt) == "number" and now >= snap.savedAt then
		src.age = now - snap.savedAt
	end
	card.sources[1] = src
	local ds = Cards.dataSource(ctx)
	if ds then
		card.sources[2] = ds
	end
	return card, { class = c.class, level = c.level, savedAt = snap.savedAt }
end

-- "What the addon knows": the card of the window's Refresh button (9.6, 11.9). The game read every part that needs
-- no open window just before; this says what the click did and shows the Parts table of the snapshot card.
-- info.saved is "saved", "unchanged" or "failed" (with info.message); info.waiting is the number of saves of other
-- characters that are still to be read (9.2). It is not a tool: no model can ask for it.
local function cleanLine(text, max)
	local line = Util.utf8Sanitize(tostring(text))
	line = Util.trim((gsub(gsub(line, "[%z\1-\31\127]", " "), "%s+", " ")))
	return clip(line, max)
end

function Tools.knownCard(ctx, info)
	local snap = ctx.snapshot
	info = type(info) == "table" and info or {}
	if type(snap) ~= "table" or type(snap.character) ~= "table" then
		return Cards.missing(ctx, "No character snapshot",
			"I could not read your character just now, so I cannot tell what the addon knows.",
			"Wait until your character has loaded, then click Refresh on Home again.")
	end
	local now = ctx.now
	local c = snap.character
	local card = Cards.new(ctx, "snapshot", "What the addon knows")
	card.subtitle = cleanLine(tostring(c.name or "Your character") .. ", level " .. tostring(c.level) .. " "
		.. Gear.capitalise(tostring(c.class)), 200)
	local lines = { "Read now: every part that needs no open window." }
	if info.saved == "saved" then
		lines[#lines + 1] = "Saved: something changed since the last save."
	elseif info.saved == "unchanged" then
		lines[#lines + 1] = "Not saved: nothing changed since the last save."
	elseif info.saved == "failed" then
		local message = cleanLine(info.message or "the snapshot could not be saved", 300)
		lines[#lines + 1] = "Not saved: " .. (message ~= "" and message or "the snapshot could not be saved") .. "."
	end
	if Util.isInteger(info.waiting) and info.waiting > 0 then
		lines[#lines + 1] = "Other characters: " .. (info.waiting == 1 and "1 older save is still to be read."
			or (info.waiting .. " older saves are still to be read, one at a time."))
			.. " Click Refresh again in a moment."
	end
	card.sections[1] = { heading = "Refresh", lines = lines }
	local warnings = {}
	card.sections[2] = partsSection(snap, now, warnings, info.off)
	for i = 1, min(#warnings, 20) do
		card.warnings[i] = clip(warnings[i], 300)
	end
	card.sources[1] = { name = "Character snapshot", note = "Read in the game", age = 0 }
	local ds = Cards.dataSource(ctx)
	if ds then
		card.sources[2] = ds
	end
	return card
end

-- price_check -----------------------------------------------------------------------------------------------

local function priceRun(ctx, args)
	local data = ctx.data
	if type(data) ~= "table" or type(data.items) ~= "table" then
		return Cards.missing(ctx, "Game data is not loaded", "I cannot match item names without the baked item table.",
			"Reload the game so the data addon loads. If that does not help, install AzerothOracle_Data again."), {}
	end
	local rows, ids, unresolved, seen, refs = {}, {}, {}, {}, {}
	local rowItems = {} -- the item of each row (5.1), 0 for a name that matched nothing
	local out = { items = Json.array({}), unresolved = Json.array({}) }
	local anyBook, usedSources = false, {}
	local averages = 0 -- prices that are TSM averages, not listings
	local old = 0 -- prices asked or read more than Prices.OLD ago
	for _, token in ipairs(args.items) do
		local found = resolveItem(ctx, data, token, 3)
		if #found == 0 then
			unresolved[#unresolved + 1] = token
			rows[#rows + 1] = { clip(token, 120), "no match", "-", "-", "-" }
			rowItems[#rows] = 0
		end
		for _, id in ipairs(found) do
			if not seen[id] then
				seen[id] = true
				ids[#ids + 1] = id
				local e = Prices.best(ctx.prices, data, id, ctx.now)
				local name = Gear.itemName(data, id) .. " (" .. id .. ")"
				local it, g = names(data, "items")[id], names(data, "gear")[id]
				-- The card shows the clipped cell; the ref names the item only when it is shown whole.
				if find(clip(name, 120), Gear.itemName(data, id), 1, true) then
					refs[#refs + 1] = { id = id, name = Gear.itemName(data, id),
						q = (type(it) == "table" and it.q) or (type(g) == "table" and g.q) or nil }
				end
				if e then
					if e.book then
						anyBook = true
					end
					local key = Prices.sourceKey(e)
					local us = usedSources[key]
					if not e.client and (not us or (e.age or 0) > us) then
						usedSources[key] = e.age or 0
					end
					local supply = Prices.supply(e, 1)
					if Prices.isOld(e) then
						old = old + 1
					end
					rows[#rows + 1] = { clip(name, 120), Util.money(e.unit), Prices.sourceText(e), Prices.ageText(e, data),
						supply }
					rowItems[#rows] = id
					local item = { id = id, name = Gear.itemName(data, id), unit = e.unit, source = e.source,
						at = e.at, age = e.age, supply = supply }
					if e.source == "tsm" then
						item.basis = e.basis
						if Prices.fromFile(e) then
							-- a price file's time is the real date of its prices (11.1): it stays
							item.from = "public"
						else
							-- the time of an entry from the TSM addon is when TSM was asked, not the age of the price
							item.at, item.age = nil, nil
							item.askedAt, item.ageText = e.at, Prices.ageText(e, data)
						end
						if Prices.isAverage(e) then
							averages = averages + 1
						end
					end
					out.items[#out.items + 1] = item
				else
					rows[#rows + 1] = { clip(name, 120), "no price", "-", "-", "-" }
					rowItems[#rows] = id
					out.items[#out.items + 1] = { id = id, name = Gear.itemName(data, id) }
				end
			end
		end
	end
	out.unresolved = Json.array(unresolved)

	local card = Cards.new(ctx, "price", "Price check")
	card.sections[1] = { heading = "Prices",
		table = { columns = { "Item", "Unit", "Source", "Age", "Supply" }, rows = rows,
			items = #rows > 0 and rowItems or nil } }
	for _, r in ipairs(refs) do
		Cards.addRef(card, "item", r.id, r.name, r.q)
	end
	local notes = {}
	if not anyBook then
		notes[#notes + 1] = "Order-book depth unknown."
	end
	notes[#notes + 1] = "Unit is copper per single item. A vendor price from the client data is a list price, not "
		.. "confirmed in game."
	card.sections[2] = { heading = "Notes", lines = notes }
	if #ids > 0 then
		local scan = {}
		for i = 1, min(#ids, 80) do
			scan[i] = ids[i]
		end
		card.actions[1] = { type = "scan", label = "Scan these prices", data = { items = scan } }
	end
	local ds = Cards.dataSource(ctx)
	if ds then
		card.sources[#card.sources + 1] = ds
	end
	local sourceNames = {}
	for s in pairs(usedSources) do
		sourceNames[#sourceNames + 1] = s
	end
	table.sort(sourceNames, Util.bytesLess)
	for _, s in ipairs(sourceNames) do
		card.sources[#card.sources + 1] = Prices.cardSource("Price book: ", s, usedSources[s], ctx.prices)
	end
	if #card.sources == 0 then
		card.sources[1] = { name = "Azeroth Oracle", note = "Built-in answer" }
	end
	if not (ctx.prices and ctx.prices.items and #ctx.prices.items > 0) then
		card.warnings[#card.warnings + 1] = "No auction prices yet: scan at the auction house for market prices. "
			.. "Showing client vendor prices only."
	end
	if #unresolved > 0 then
		card.warnings[#card.warnings + 1] = clip("No item found for: " .. table.concat(unresolved, ", "), 300)
	end
	if averages > 0 then
		card.warnings[#card.warnings + 1] = Prices.averagesWarning(averages)
	end
	if old > 0 then
		card.warnings[#card.warnings + 1] = Prices.oldWarning(old)
	end
	return card, out
end

-- priceItems ------------------------------------------------------------------------------------------------

local function sortedUnique(set)
	local out = {}
	for id in pairs(set) do
		out[#out + 1] = id
	end
	table.sort(out)
	return out
end

local function professionLine(data, name)
	if type(name) ~= "string" then
		return nil
	end
	local want = lower(name)
	for sl, p in pairs(names(data, "professions")) do
		if type(p) == "table" and type(p.name) == "string" and lower(p.name) == want then
			return sl, p
		end
	end
	return nil
end

-- priceItems(data, name, args, snapshot?) -> array of item ids the tool's card prices, ascending, and for
-- sell_advice the same array again: the items whose price entries need TradeSkillMaster's detail values (5.3).
-- For craft_profit the second array is what the known recipes make; its first also has what they need.
-- `snapshot` is the character the card is for; gear_upgrade needs it (without it that tool prices nothing), and
-- sell_advice without named items takes the player's auctions from it, or with the scope `bags` what the bags
-- and the bank hold.
function Tools.priceItems(data, name, args, snapshot)
	args = args or {}
	local set = {}
	if name == "sell_advice" then
		if type(args.items) == "table" then
			for _, token in ipairs(args.items) do
				local id = resolveOne(nil, data, token)
				if id then
					set[id] = true
				end
			end
		elseif args.scope == "bags" then
			for _, c in ipairs(Sell.carried(snapshot)) do
				set[c.id] = true
			end
		else
			local _, own = Sell.own(snapshot)
			for _, id in ipairs(Sell.shown(own)) do
				set[id] = true
			end
		end
		local ids = sortedUnique(set)
		return ids, ids
	end
	if name == "craft_profit" then
		return Craft.priceIds(data, args, snapshot)
	end
	if name == "profession_plan" then
		local _, p = professionLine(data, args.profession)
		local to = args.target or 300
		local from = args.from
		for _, r in pairs(p and p.recipes or {}) do
			if type(r) == "table" and not r.suspect and (r.k or 1) >= 1 and (r.y or 0) <= to
			and (not from or (r.g or 0) > from) then
				for _, reagent in ipairs(r.r or {}) do
					set[reagent[1]] = true
				end
				if type(r.plan) == "table" and r.plan.item then
					set[r.plan.item] = true
				end
			end
		end
	elseif name == "price_check" then
		for _, token in ipairs(args.items or {}) do
			for _, id in ipairs(resolveItem(nil, data, token, 3)) do
				set[id] = true
			end
		end
	elseif name == "lookup" and type(args.query) == "string" then
		-- the reagents and items of the sections Lookup.find shows (one search, one ranking)
		for _, id in ipairs(Lookup.priceIds(data, args)) do
			set[id] = true
		end
	elseif name == "gear_upgrade" and type(snapshot) == "table" then
		-- the rows of the upgrade list; they depend on the character, so only when the snapshot is given
		local ctx = { data = data, snapshot = snapshot, now = 0 }
		local state, top = Gear.select(ctx, args)
		for _, f in ipairs(state and top or {}) do
			set[f.id] = true
		end
	end
	return sortedUnique(set)
end

-- sell_advice -----------------------------------------------------------------------------------------------

local function sellRun(ctx, args)
	local data = ctx.data
	if type(args.items) ~= "table" or type(data) ~= "table" or type(data.items) ~= "table" then
		return Sell.advise(ctx, { scope = args.scope })
	end
	local list = {}
	for _, token in ipairs(args.items) do
		local id = resolveOne(ctx, data, token)
		list[#list + 1] = id and { id = id } or { miss = token }
	end
	return Sell.advise(ctx, { list = list })
end

-- profession_plan -------------------------------------------------------------------------------------------

local function professionRun(ctx, args)
	local P = ns.Profession
	if type(P) == "table" and type(P.plan) == "function" then
		return P.plan(ctx, args)
	end
	return Cards.missing(ctx, "Profession planner not available",
		"The profession planner is not available in this build of Azeroth Oracle.",
		"Update the addon, or ask the helper for a profession plan."), {}
end

-- Registration ----------------------------------------------------------------------------------------------

local function register(def)
	local ok, err = Registry.register(def)
	if not ok then
		error("Tools: cannot register " .. tostring(def.name) .. ": " .. tostring(err and err.message))
	end
end

register({
	name = "character_snapshot",
	host = "lua",
	description = "Show what Azeroth Oracle can see of the player's character: class, level, money, professions, "
		.. "recipes and trainer data captured, bags, equipped items, quests and known spells, experience and rested "
		.. "experience, talent points per tree, reputation, achievements, what the bank, the mail and the guild bank "
		.. "held when last opened, how many auctions the player has listed, and the player's other characters, "
		.. "each with its age. "
		.. "Says what to open in the game when a part is missing or older than 7 days.",
	params = {},
	run = snapshotRun,
})

register({
	name = "profession_plan",
	host = "lua",
	description = "Plan the cheapest and the fastest way to level a profession: which recipes to craft at which "
		.. "skill, how many crafts, the shopping list with prices, learn costs and training. Uses auction prices the "
		.. "player has scanned, else client vendor prices. Defaults: from the current skill, 50 points up (at most 300).",
	params = {
		{ name = "profession", type = "string", required = true, minimum = 1, maximum = 40,
			description = "Profession name as in the game, for example Blacksmithing; matched without case." },
		{ name = "target", type = "integer", minimum = 2, maximum = 350,
			description = "Skill level to reach. Default: from + 50, at most 300." },
		{ name = "from", type = "integer", minimum = 1, maximum = 349,
			description = "Skill level to start from. Default: the character's current skill." },
	},
	run = professionRun,
})

register({
	name = "gear_upgrade",
	host = "lua",
	description = "List the best gear upgrades for the player's character by weighted stats (approximate): quest "
		.. "rewards, dungeon drops, vendors and crafted items from the built-in data, with where to get each.",
	params = {
		{ name = "slot", type = "string", enum = SLOTS, description = "Limit to one equipment slot." },
		{ name = "role", type = "string", enum = ROLES,
			description = "Stat priorities to use. Default: the class's usual role." },
	},
	run = function(ctx, args)
		return Gear.upgrades(ctx, args)
	end,
})

register({
	name = "what_next",
	host = "lua",
	description = "Suggest what to do next at the player's level: quests to turn in, the best next quests with their "
		.. "givers, and dungeons near the player's level. Uses the quest log and completed quests when known.",
	params = {},
	run = function(ctx, args)
		return WhatNext.suggest(ctx, args)
	end,
})

register({
	name = "guide_check",
	host = "lua",
	description = "Check the player's active RestedXP guide only, from the current step on, and list what a player "
		.. "who joined it part-way has to catch up on: hand-ins with nothing to hand in, pick-ups blocked by a prequest, "
		.. "items the guide expects from the bank, log quests the guide never uses, and the level it expects.",
	params = {},
	run = function(ctx, args)
		return Guide.check(ctx, args)
	end,
})

register({
	name = "price_check",
	host = "lua",
	description = "Look up the price of up to 20 items by name or item id: unit price in copper, source, age and "
		.. "supply, from scanned auction prices and client vendor prices.",
	params = {
		{ name = "items", type = "array", items = "string", required = true, minimum = 1, maximum = 20,
			description = "Item names or decimal item ids." },
	},
	run = priceRun,
})

register({
	name = "sell_advice",
	host = "lua",
	description = "Suggest what to list items for at the auction house, per single item, from TradeSkillMaster's "
		.. "prices: what to do, the lowest listing, the usual price, a suggested price and why, with how well the "
		.. "item sells and where its price is going when that is known. Without items it looks at the player's own "
		.. "auctions, or with the scope bags at what the character carries: what is worth selling, ranked by what it "
		.. "would bring. A rule of thumb, not a forecast; it posts and changes nothing.",
	params = {
		{ name = "items", type = "array", items = "string", minimum = 1, maximum = 20,
			description = "Item names or decimal item ids. Default: the items the player has listed." },
		{ name = "scope", type = "string", enum = { "auctions", "bags" },
			description = "Without items: auctions (the default) for the player's own auctions, bags for what the "
				.. "character carries in its bags and bank." },
	},
	run = sellRun,
})

register({
	name = "craft_profit",
	host = "lua",
	description = "Compare what the recipes the character knows cost to make with what their items sell for at the "
		.. "auction house: cost of one craft, the price the listing advice would post at, profit a craft after the "
		.. "cut, and how well the item sells. Three groups, each ranked by profit: sells now (a price on the realm "
		.. "today, or a vendor's when a sale would leave no more), not now (the advice is to wait, or the price is "
		.. "falling) and uncertain (a region or old price, an old listing, a capped price, or an item that rarely "
		.. "sells). Recipes that lose money are counted, not listed. Needs "
		.. "TradeSkillMaster's prices. A comparison, not a forecast; it crafts, buys and posts nothing.",
	params = {
		{ name = "profession", type = "string", minimum = 1, maximum = 40,
			description = "Profession name as in the game, matched without case. Default: every profession the "
				.. "character has." },
		{ name = "limit", type = "integer", minimum = 1, maximum = 15, description = "Rows to show. Default: 15." },
	},
	run = function(ctx, args)
		return Craft.profit(ctx, args)
	end,
})

register({
	name = "lookup",
	host = "lua",
	description = "Look up a recipe (how to make something, its reagents and where to learn it), an item (stats, "
		.. "sources, what uses it), a quest (level, giver, chain and prequests, or the quests of a dungeon), an NPC "
		.. "(level and location) or a class spell (level and trainer cost) in the built-in data.",
	params = {
		{ name = "query", type = "string", required = true, minimum = 1, maximum = 80,
			description = "A name, or a decimal id when all digits." },
		{ name = "kind", type = "string", enum = KINDS, description = "Search one kind only. Default: every kind." },
	},
	run = function(ctx, args)
		return Lookup.find(ctx, args)
	end,
})

register({
	name = "spells_to_train",
	host = "lua",
	description = "List the class spells the player can train now and those coming up, with trainer costs, from "
		.. "What's Training data. Spells the player already knows are left out when the spellbook is known.",
	params = {
		{ name = "level", type = "integer", minimum = 1, maximum = 60,
			description = "Look ahead to this level. Default: character level + 4, at most 60." },
		{ name = "class", type = "string", enum = CLASSES, description = "Class file. Default: the character's class." },
	},
	run = function(ctx, args)
		return Training.list(ctx, args)
	end,
})

register({
	name = "fetch_blizzard_news",
	host = "companion",
	description = "Fetch a Blizzard news or patch notes page (worldofwarcraft.blizzard.com or news.blizzard.com only) "
		.. "for questions the built-in data cannot answer. The text is not game data and may be out of date.",
	params = {
		{ name = "url", type = "string", required = true, minimum = 1, maximum = 500,
			description = "An https URL on worldofwarcraft.blizzard.com or news.blizzard.com." },
	},
})
