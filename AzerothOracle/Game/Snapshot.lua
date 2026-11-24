local _, ns = ...
ns.Snapshot = ns.Snapshot or {}
local Snapshot = ns.Snapshot

-- Builds the character snapshot (5.2, 9.2) from the client APIs. Every part runs in its own pcall and every API
-- value passes through Safe.read, so a secret value or a failed read hides one path instead of the whole snapshot.

local MAX_COPY_CHARS = 65535 -- 9.7
local MAPPED = { tooltip = true, name = true, none = true }
local STATES = { available = true, unavailable = true, used = true }
local DIFFS = { orange = true, yellow = true, green = true, grey = true }
local FACTIONS = { Alliance = true, Horde = true, Neutral = true }

local function Safe()
	return ns.Safe
end

local function isInt(v)
	return ns.Util.isInteger(v)
end

local function text(v)
	if type(v) == "string" and v ~= "" and ns.Util.utf8Valid(v) then
		return v
	end
	return nil
end

local function api(namespace, name)
	return Safe().api(namespace, name)
end

-- Reads a string. `required` fields that cannot be read are listed as hidden.
local function readText(path, fn, ...)
	local v = Safe().read(path, fn, ...)
	local s = text(v)
	if s == nil and v ~= nil then
		Safe().hide(path)
	end
	return s
end

---------------------------------------------------------------------------------------------------
-- parts

local function clientPart(now)
	local S = Safe()
	local version, build, _, interface = S.read("client", api(nil, "GetBuildInfo"))
	local locale = readText("client.locale", api(nil, "GetLocale"))
	local part = { at = now, version = text(version), build = tonumber(build), interface = tonumber(interface),
		locale = locale }
	if part.version == nil then
		S.hide("client.version")
	end
	if part.build == nil then
		S.hide("client.build")
	end
	if part.interface == nil then
		S.hide("client.interface")
	end
	if part.locale == nil then
		S.hide("client.locale")
	end
	return part
end

-- World of Warcraft: Forever has no realms: GetRealmName and GetNormalizedRealmName both return "" and GetRealmID 0
-- (seen in client 1.60.1.71037). The character key and the price book key still need a realm, so a readable but
-- empty realm stands for this one.
Snapshot.NO_REALM = "Forever"

-- The normalized realm name; Snapshot.NO_REALM when the client reads an empty realm; nil (and hidden) when the realm
-- is secret, raises an error or is missing.
local function realmName()
	local S = Safe()
	local normalized = S.read("character.realm", api(nil, "GetNormalizedRealmName"))
	local realm = text(normalized)
	if realm ~= nil then
		return realm
	end
	local plain = S.read("character.realm", api(nil, "GetRealmName"))
	if type(plain) == "string" then
		realm = text((string.gsub(plain, "[%s%-]", "")))
		if realm ~= nil then
			return realm
		end
	end
	if normalized == "" or plain == "" then
		return Snapshot.NO_REALM
	end
	if normalized ~= nil or plain ~= nil then
		S.hide("character.realm")
	end
	return nil
end

function Snapshot.realm()
	return realmName()
end

-- The player's name. Blizzard's clients return the realm as UnitName's second value for other realms' players and
-- nil for the player; Forever returns the character's surname there ("Giga", "Mogged"). The surname is part of the
-- name, so two characters with the same first name keep separate keys.
local function playerName()
	local first, second = Safe().read("character.name", api(nil, "UnitName"), "player")
	local name = text(first)
	if name == nil then
		if first ~= nil then
			Safe().hide("character.name")
		end
		return nil
	end
	local surname = text(second)
	if surname ~= nil and not string.find(surname, "-", 1, true) then
		name = name .. " " .. surname
	end
	return name
end

local function characterPart(now)
	local S = Safe()
	local name = playerName()
	local _, classFile, classId = S.read("character.class", api(nil, "UnitClass"), "player")
	local _, race, raceId = S.read("character.race", api(nil, "UnitRace"), "player")
	local faction = S.read("character.faction", api(nil, "UnitFactionGroup"), "player")
	local level = S.read("character.level", api(nil, "UnitLevel"), "player")
	local part = { at = now, name = name, realm = realmName(), class = text(classFile), classId = classId,
		race = text(race), raceId = raceId, faction = FACTIONS[faction] and faction or nil, level = level }
	for _, k in ipairs({ "class", "race", "faction", "realm" }) do
		if part[k] == nil then
			S.hide("character." .. k)
		end
	end
	for _, k in ipairs({ "classId", "raceId", "level" }) do
		if not isInt(part[k]) then
			part[k] = nil
			S.hide("character." .. k)
		end
	end
	return part
end

local function moneyPart(now)
	local copper = Safe().read("money.copper", api(nil, "GetMoney"))
	if not isInt(copper) then
		Safe().hide("money.copper")
		copper = nil
	end
	return { at = now, copper = copper }
end

local function zonePart(now)
	local S = Safe()
	local mapId = S.read("zone.mapId", api("C_Map", "GetBestMapForUnit"), "player")
	local name
	if isInt(mapId) then
		local info = S.read("zone.name", api("C_Map", "GetMapInfo"), mapId)
		name = text(S.field("zone.name", info, "name"))
	else
		mapId = nil
	end
	if name == nil then
		name = text(S.read("zone.name", api(nil, "GetRealZoneText")))
	end
	if mapId == nil and name == nil then
		return nil
	end
	return { at = now, mapId = mapId, name = name }
end

local function professionsPart(now)
	local S = Safe()
	local list, seen = {}, {}
	local indexes = { S.read("professions", api(nil, "GetProfessions")) }
	local info = api(nil, "GetProfessionInfo")
	for i = 1, 6 do
		local index = indexes[i]
		if isInt(index) then
			local name, _, rank, maxRank, _, _, skillLine = S.read("professions", info, index)
			if isInt(skillLine) and not seen[skillLine] and text(name) and isInt(rank) and isInt(maxRank) then
				seen[skillLine] = true
				list[#list + 1] = { skillLine = skillLine, name = name, skill = rank, max = maxRank }
			elseif name ~= nil or rank ~= nil then
				S.hide("professions")
			end
		end
	end
	table.sort(list, function(a, b)
		return a.skillLine < b.skillLine
	end)
	return { at = now, list = list }
end

local MAX_BAG_SLOTS = 200 -- slots of one bag looked at, whatever size the client reports (as Game/Parts.lua)

local function bagsPart(now)
	local S = Safe()
	local counts = {}
	local lastBag = tonumber(S.global("NUM_TOTAL_EQUIPPED_BAG_SLOTS")) or 4
	local numSlots = api("C_Container", "GetContainerNumSlots")
	local itemInfo = api("C_Container", "GetContainerItemInfo")
	for bag = 0, lastBag do
		local slots = S.read("bags", numSlots, bag)
		if isInt(slots) then
			for slot = 1, math.min(slots, MAX_BAG_SLOTS) do
				local item = S.read("bags", itemInfo, bag, slot)
				if item ~= nil then
					local id = S.field("bags", item, "itemID")
					local count = S.field("bags", item, "stackCount")
					if isInt(id) and isInt(count) and count > 0 then
						counts[id] = (counts[id] or 0) + count
					end
				end
			end
		end
	end
	local items = {}
	for id, count in pairs(counts) do
		items[#items + 1] = { id = id, count = count }
	end
	table.sort(items, function(a, b)
		return a.id < b.id
	end)
	return { at = now, items = items }
end

local function equippedPart(now)
	local S = Safe()
	local slots = {}
	local getId = api(nil, "GetInventoryItemID")
	local getLink = api(nil, "GetInventoryItemLink")
	for slot = 1, 19 do
		local id = S.read("equipped", getId, "player", slot)
		if isInt(id) and id > 0 then
			local link = S.read("equipped", getLink, "player", slot)
			if type(link) ~= "string" or not ns.Util.utf8Valid(link) or #link > 400 then
				link = nil
			end
			slots[#slots + 1] = { slot = slot, id = id, link = link }
		end
	end
	return { at = now, slots = slots }
end

local function questsPart(now, opts)
	local S = Safe()
	local log, seen = {}, {}
	local shown = S.read("quests", api("C_QuestLog", "GetNumQuestLogEntries"))
	local getInfo = api("C_QuestLog", "GetInfo")
	local isComplete = api("C_QuestLog", "IsComplete")
	if isInt(shown) then
		for i = 1, shown do
			local info = S.read("quests", getInfo, i)
			if info ~= nil then
				local header = S.field("quests", info, "isHeader")
				local hiddenQuest = S.field("quests", info, "isHidden")
				local id = S.field("quests", info, "questID")
				if header ~= true and hiddenQuest ~= true and isInt(id) and not seen[id] then
					seen[id] = true
					local title = text(S.field("quests", info, "title")) or ("Quest " .. id)
					local level = S.field("quests", info, "level")
					local complete = S.read("quests", isComplete, id)
					log[#log + 1] = { id = id, title = title, level = isInt(level) and level or 0,
						complete = complete == true }
				end
			end
		end
	end
	table.sort(log, function(a, b)
		return a.id < b.id
	end)
	local part = { at = now, log = log }
	if not opts.compact then
		local ids = S.read("quests.completed", api("C_QuestLog", "GetAllCompletedQuestIDs"))
		local tbl = S.table(ids)
		if tbl then
			local done, set = {}, {}
			for _, id in ipairs(tbl) do
				if isInt(id) and not set[id] then
					set[id] = true
					done[#done + 1] = id
				end
			end
			table.sort(done)
			part.completed = done
		elseif ids ~= nil then
			S.hide("quests.completed")
		end
	end
	return part
end

local function knownFunction()
	return api("C_SpellBook", "IsSpellKnown")
end

-- chars[key].spells, the part `spells` as the last save that read it left it -> a clean part with its own `at`,
-- or nil.
local function storedSpells(chars)
	local rec = chars and chars.spells
	if type(rec) ~= "table" or not isInt(rec.at) or rec.at < 0 or type(rec.known) ~= "table" then
		return nil
	end
	local out, seen = {}, {}
	for _, id in ipairs(rec.known) do
		if isInt(id) and id > 0 and not seen[id] then
			seen[id] = true
			out[#out + 1] = id
		end
	end
	table.sort(out)
	return { at = rec.at, known = out }
end

-- The class spells need the game data, and nothing loads that at login or at logout. While it is not loaded the
-- part cannot be built, so the one kept from the last save that read it is carried over as it is: a session that
-- asks nothing does not drop the part and bring it back with the next one (9.2, 9.7).
local function spellsPart(now, classFile, chars)
	local data = ns.DataLoader.peek()
	if data == nil then
		return storedSpells(chars)
	end
	if type(data) ~= "table" or type(data.classSpells) ~= "table" or type(classFile) ~= "string" then
		return nil
	end
	local list = data.classSpells[classFile]
	local known = knownFunction()
	if type(list) ~= "table" or not known then
		return nil
	end
	local out, seen = {}, {}
	for _, rec in ipairs(list) do
		-- baked rows are positional { level, id, cost, name, req? } (7.1); a named `id` is read too
		local id = type(rec) == "table" and (rec.id or rec[2])
		if isInt(id) and not seen[id] then
			seen[id] = true
			if Safe().read("spells", known, id) == true then
				out[#out + 1] = id
			end
		end
	end
	table.sort(out)
	return { at = now, known = out }
end

---------------------------------------------------------------------------------------------------
-- stored captures (recipes, trainer): plain tables in AzerothOracleDB.chars[key]

local function recipeRecord(rec)
	if type(rec) ~= "table" or not isInt(rec.skillLine) or not isInt(rec.at) or not isInt(rec.skill)
		or type(rec.known) ~= "table" then
		return nil
	end
	local known, seen = {}, {}
	for _, k in ipairs(rec.known) do
		if type(k) == "table" and isInt(k.spell) and not seen[k.spell] then
			seen[k.spell] = true
			known[#known + 1] = {
				spell = k.spell,
				difficulty = DIFFS[k.difficulty] and k.difficulty or nil,
				skillUps = isInt(k.skillUps) and k.skillUps or nil,
				grey = isInt(k.grey) and k.grey >= 1 and k.grey or nil,
			}
		end
	end
	table.sort(known, function(a, b)
		return a.spell < b.spell
	end)
	return { skillLine = rec.skillLine, at = rec.at, skill = rec.skill, partial = rec.partial == true, known = known }
end

local function trainerRecord(rec)
	if type(rec) ~= "table" or not isInt(rec.skillLine) or not isInt(rec.at) or type(rec.services) ~= "table" then
		return nil
	end
	local services = {}
	for _, s in ipairs(rec.services) do
		if type(s) == "table" and text(s.name) and STATES[s.state] and MAPPED[s.mapped] and isInt(s.skillReq)
			and isInt(s.levelReq) and isInt(s.cost) then
			services[#services + 1] = {
				name = s.name,
				sub = text(s.sub),
				spell = isInt(s.spell) and s.spell or nil,
				mapped = s.mapped,
				skillReq = s.skillReq,
				levelReq = s.levelReq,
				cost = s.cost,
				state = s.state,
			}
		end
	end
	return { skillLine = rec.skillLine, at = rec.at, partial = rec.partial == true, services = services }
end

local function storedPart(chars, field, convert)
	local source = chars and chars[field]
	if type(source) ~= "table" then
		return nil
	end
	local out = {}
	for line, rec in pairs(source) do
		local converted = isInt(line) and convert(rec)
		if converted then
			out[#out + 1] = converted
		end
	end
	if #out == 0 then
		return nil
	end
	table.sort(out, function(a, b)
		return a.skillLine < b.skillLine
	end)
	return { bySkillLine = out }
end

---------------------------------------------------------------------------------------------------
-- build, key, save

-- AzerothOracleDB.chars[key], created when `create` is true.
function Snapshot.chars(key, create)
	local chars = ns.Init.db().chars
	if create and type(chars[key]) ~= "table" then
		chars[key] = {}
	end
	return chars[key]
end

-- "<NormalizedRealm>-<Name>" or nil when either is unreadable. On Forever: "Forever-<Name> <Surname>".
function Snapshot.key()
	local name = playerName()
	local realm = realmName()
	if name and realm then
		return realm .. "-" .. name
	end
	return nil
end

local function guarded(name, fn, ...)
	local ok, part = pcall(fn, ...)
	if not ok then
		Safe().hide(name)
		return nil
	end
	return part
end

-- RestedXP's adapter (9.5c), resolved at call time, or nil.
local function guideAdapter()
	local adapter = ns.Adapters and ns.Adapters.RestedXP
	return type(adapter) == "table" and adapter or nil
end

-- Whether the player follows a RestedXP guide right now, without copying it.
local function hasActiveGuide()
	local adapter = guideAdapter()
	if not adapter or type(adapter.active) ~= "function" then
		return false
	end
	local ok, yes = pcall(adapter.active)
	return ok and yes == true
end

-- The part `guide` (5.2): the player's active RestedXP guide, read fresh on every build that asks for it. nil
-- without RestedXP or without an active guide.
local function guidePart()
	local adapter = guideAdapter()
	return adapter and type(adapter.extract) == "function" and adapter.extract() or nil
end

-- The parts a snapshot gives up to fit a size limit, first to last (9.7): the four parts read from an open window
-- (the player's own auctions last of them) and the long lists of the wider character data go first, then the
-- guide. A tool in the game reads all of them from the built snapshot, so only the helper loses them.
-- `quests.completed` goes last, in a compact build.
local DROP_ORDER = { "guildBank", "bank", "mail", "auctions", "others", "reputation", "talents", "guide" }

-- Takes one part out of a built snapshot and says so in `omitted` (9.7).
local function drop(snapshot, name)
	snapshot[name] = nil
	local omitted = { name }
	for _, path in ipairs(snapshot.omitted or {}) do
		if path ~= name then
			omitted[#omitted + 1] = path
		end
	end
	table.sort(omitted, ns.Util.bytesLess)
	snapshot.omitted = omitted
	return snapshot
end

-- Encodes a built snapshot. While it is too large for the codec (6, `too_large`), or longer than `limit`
-- characters when one is given, the next part of DROP_ORDER that is there is taken out. Returns text | nil, err.
-- The text is always the text of `snapshot` as this function leaves it.
local function encodeFitting(snapshot, limit)
	local out, err = ns.Codec.encode("snap", snapshot)
	for _, name in ipairs(DROP_ORDER) do
		local tooLarge = not out and type(err) == "table" and err.code == "too_large"
		local tooLong = out and limit and #out > limit
		if not (tooLarge or tooLong) then
			break
		end
		if snapshot[name] ~= nil then
			local part, omitted = snapshot[name], snapshot.omitted
			local shorter, shortErr = ns.Codec.encode("snap", drop(snapshot, name))
			if shorter or not out then
				out, err = shorter, shortErr
			else
				-- the snapshot without the part did not encode: the part goes back, so the text returned is the text
				-- of this snapshot and holds no part that `omitted` names
				snapshot[name], snapshot.omitted = part, omitted
				break
			end
		end
	end
	return out, err
end

-- Snapshot.build(opts) -> snapshot. opts.compact leaves out the parts of DROP_ORDER and quests.completed (9.7);
-- opts.guide == false builds no guide part (the runner passes it for every tool but the guide check); opts.seq
-- overrides the stored sequence number (Snapshot.save passes the next one).
function Snapshot.build(opts)
	opts = opts or {}
	local S = Safe()
	local hidden = S.beginHidden()
	local ok, snap = pcall(function()
		local now = time()
		local snapshot = { v = 1, savedAt = now }
		snapshot.client = guarded("client", clientPart, now)
		snapshot.character = guarded("character", characterPart, now)
		snapshot.money = guarded("money", moneyPart, now)
		snapshot.zone = guarded("zone", zonePart, now)
		snapshot.professions = guarded("professions", professionsPart, now)
		snapshot.bags = guarded("bags", bagsPart, now)
		snapshot.equipped = guarded("equipped", equippedPart, now)
		snapshot.quests = guarded("quests", questsPart, now, opts)
		local key = Snapshot.key()
		local chars = key and Snapshot.chars(key) or nil
		local classFile = snapshot.character and snapshot.character.class
		snapshot.spells = guarded("spells", spellsPart, now, classFile, chars)
		snapshot.seq = opts.seq or (chars and isInt(chars.seq) and chars.seq) or 0
		snapshot.recipes = guarded("recipes", storedPart, chars, "recipes", recipeRecord)
		snapshot.trainer = guarded("trainer", storedPart, chars, "trainer", trainerRecord)
		-- the wider character data (Game/Parts.lua): four parts read now, four read while their window was open,
		-- and the player's other characters
		local P = ns.Parts
		snapshot.xp = guarded("xp", P.xp, now)
		-- a part the player switched off in Settings is not read and not built (9.8)
		local on = ns.Init.partOn
		snapshot.talents = on("talents") and guarded("talents", P.talents, now) or nil
		snapshot.reputation = on("reputation") and guarded("reputation", P.reputation, now) or nil
		snapshot.achievements = on("achievements") and guarded("achievements", P.achievements, now) or nil
		snapshot.bank = on("bank") and guarded("bank", P.bank, chars) or nil
		snapshot.mail = on("mail") and guarded("mail", P.mail, chars) or nil
		snapshot.guildBank = on("guildBank") and guarded("guildBank", P.guildBank, chars) or nil
		snapshot.auctions = on("auctions") and guarded("auctions", P.auctions, chars) or nil
		snapshot.others = on("others") and guarded("others", P.others, now, key) or nil
		if opts.compact then
			snapshot.omitted = { "quests.completed" }
			-- omitted names a part only when the character has it, so it never says more was left out than was
			for _, name in ipairs(DROP_ORDER) do
				if snapshot[name] ~= nil then
					drop(snapshot, name)
				end
			end
			if hasActiveGuide() then
				drop(snapshot, "guide") -- not copied at all: omitted says an active guide was left out
			end
		elseif opts.guide ~= false then
			snapshot.guide = guarded("guide", guidePart)
		end
		return snapshot
	end)
	S.endHidden()
	if not ok then
		return nil, tostring(snap)
	end
	if #hidden > 0 then
		table.sort(hidden, ns.Util.bytesLess)
		snap.hidden = hidden
	end
	return snap
end

-- Snapshot.encode(opts) -> text, snapshot | nil, err. opts as build, plus opts.forCopy: above 65535 characters
-- the copy box gets the snapshot without the parts of DROP_ORDER, one after the other until it fits, and the
-- compact snapshot when that is still too long (9.7). Parts that make the snapshot too large for the codec are
-- left out in the same order.
function Snapshot.encode(opts)
	opts = opts or {}
	local snap, err = Snapshot.build(opts)
	if not snap then
		return nil, { code = "build", message = err }
	end
	local out, cerr = encodeFitting(snap, opts.forCopy and not opts.compact and MAX_COPY_CHARS or nil)
	if not out then
		return nil, cerr
	end
	if opts.forCopy and not opts.compact and #out > MAX_COPY_CHARS then
		local compact = Snapshot.build({ compact = true, seq = snap.seq })
		local short = compact and ns.Codec.encode("snap", compact)
		if short then
			return short, compact
		end
	end
	return out, snap
end

-- A record under chars[key] changed and the saved snapshot does not hold it yet (9.3): the bank, mailbox, guild
-- bank and own-auction captures say so with touch() instead of saving at every read, and save once when their
-- window closes.
local unsaved = false

function Snapshot.touch()
	unsaved = true
end

function Snapshot.unsaved()
	return unsaved
end

---------------------------------------------------------------------------------------------------
-- fingerprint: what a snapshot holds, without its times and its sequence number (9.7)

-- Two sums over every value, each below 2^32, kept apart so that two snapshots agree in both only when they hold
-- the same. Plain arithmetic in doubles: a product stays below 2^50.
local M1, M2 = 4294967291, 4294967279
local K1, K2 = 65599, 69069
local floor, byte = math.floor, string.byte

-- a * b mod m for a, b below 2^32, in two halves so that no product leaves the exact range of a double
local function mulmod(a, b, m)
	local high = floor(a / 65536)
	return ((high * b) % m * 65536 + (a - high * 65536) * b) % m
end

-- x * x * x mod m. For both primes this is a one-to-one step (3 does not divide m - 1), and it is not linear:
-- what goes through it no longer adds up with what went through it elsewhere.
local function cube(x, m)
	return mulmod(mulmod(x, x, m), x, m)
end

local function textSums(s, memo)
	local known = memo[s]
	if known then
		return known[1], known[2]
	end
	local a, b = 13 + #s, 13 + #s
	local n = #s
	for from = 1, n, 64 do
		local chunk = { byte(s, from, math.min(from + 63, n)) }
		for i = 1, #chunk do
			a = (a * K1 + chunk[i]) % M1
			b = (b * K2 + chunk[i]) % M2
		end
	end
	memo[s] = { a, b }
	return a, b
end

-- The sums of one value. Every value inside a list or a table is first joined with where it sits (the list so
-- far, or the field's name) and that goes through `cube` before it counts for the list or the table. So a row
-- that moves to another list, or two values that change places, give other sums: no change in one place can be
-- made up for by a change in another. A list goes by the order of its items. A table with names goes by its
-- names, whatever order they were set in: its fields are added up. `at` is left out everywhere, and `savedAt`
-- and `seq` at the top, so the time of a read and the count of saves change nothing. A table left with no field
-- counts as the empty list, which is what an empty table is.
local function sums(v, memo, top)
	local t = type(v)
	if t == "number" then
		if v == floor(v) and v > -9e15 and v < 9e15 then
			local x, y = v % M1, v % M2
			return mulmod(x + 11, x + K1, M1), mulmod(y + 11, y + K2, M2)
		end
		-- a fraction goes by its text, kept apart from the text itself
		local x, y = textSums(tostring(v), memo)
		return (x * K1 + 41) % M1, (y * K2 + 41) % M2
	elseif t == "string" then
		return textSums(v, memo)
	elseif t == "boolean" then
		return v and 17 or 19, v and 17 or 19
	elseif t ~= "table" then
		return 23, 23
	end
	if v[1] ~= nil then
		local a, b = 29, 29
		for i = 1, #v do
			local x, y = sums(v[i], memo)
			a = cube((a * K1 + x) % M1, M1)
			b = cube((b * K2 + y) % M2, M2)
		end
		return a, b
	end
	local a, b, fields = 0, 0, 0
	for k, value in pairs(v) do
		if k ~= "at" and not (top and (k == "savedAt" or k == "seq")) then
			local ka, kb = sums(k, memo)
			local x, y = sums(value, memo)
			a = (a + cube((ka * K1 + x) % M1, M1)) % M1
			b = (b + cube((kb * K2 + y) % M2, M2)) % M2
			fields = fields + 1
		end
	end
	if fields == 0 then
		return 29, 29
	end
	return (37 * K1 + a) % M1, (37 * K2 + b) % M2
end

-- Snapshot.fingerprint(snapshot) -> a text of at most 21 characters, the same for two snapshots that hold the
-- same content: every part and field, the flags, `hidden` and `omitted`, each in its place. It leaves out the
-- time of every read (`at`, in each part, record, tab and listed character), `savedAt` and `seq`. Two sums, each
-- below 2^32: two snapshots with different content share a fingerprint only by chance, about 1 in 2^64 for
-- contents that were not made to collide. It is no protection against values chosen for that.
function Snapshot.fingerprint(snapshot)
	local a, b = sums(snapshot, {}, true)
	return string.format("%.0f.%.0f", a, b)
end

-- Saves the snapshot to AzerothOracleDB.snapshots[key], when its content is new (9.7). A snapshot whose
-- fingerprint equals the one kept with the saved text is not encoded and not written: the saved text, its
-- sequence number and the record `about` stay as they are. New content is saved with the sequence number + 1.
-- opts.fresh (the logout save and the copy box): the text is written in any case, with the times of now, and the
-- sequence number goes up only for new content. Returns text, snapshot, key, changed; or nil, err (also when the
-- character name is not readable). `changed` is false when the content was the saved one.
function Snapshot.save(opts)
	opts = opts or {}
	local key = Snapshot.key()
	if not key then
		return nil, { code = "key", message = "the character name or realm could not be read" }
	end
	local db = ns.Init.db()
	local record = Snapshot.chars(key, true)
	local seq = isInt(record.seq) and record.seq or 0
	-- the stored record of a part that is switched off goes with this save, from every character (9.8)
	ns.Parts.dropOff()
	local snap, err = Snapshot.build({ seq = seq })
	if not snap then
		return nil, { code = "build", message = err }
	end
	-- The spells part as this save read it, for a build that cannot (the game data not loaded). Kept only when the
	-- data is loaded: a build without it handed back this very record.
	if ns.DataLoader.peek() ~= nil then
		local spells = snap.spells
		record.spells = spells and { at = spells.at, known = ns.Util.copy(spells.known) } or nil
	end
	-- taken before a size limit drops a part: the same content gives the same saved text
	local print = Snapshot.fingerprint(snap)
	local saved = db.snapshots[key]
	local same = type(saved) == "string" and record.fingerprint == print
	if same and not opts.fresh then
		unsaved = false
		ns.Parts.markClean(key, saved) -- the same content as now: none of the parts switched off is in it
		Snapshot.cleanOthers(opts)
		return saved, snap, key, false
	end
	if not same then
		snap.seq = seq + 1
	end
	local out, cerr = encodeFitting(snap)
	if not out then
		return nil, cerr
	end
	record.seq = snap.seq
	record.fingerprint = print
	db.snapshots[key] = out
	unsaved = false
	-- what the player's other characters may read of this one (the part `others`, 5.2)
	record.about = ns.Parts.about(snap, key) or record.about
	ns.Parts.markClean(key, out)
	Snapshot.cleanOthers(opts)
	return out, snap, key, not same
end

-- The saved texts of the other characters that may still hold a part switched off in Settings (9.8): the steps
-- of Game/Parts.lua write them again without it, one a step. At logout no step follows, so such a text goes.
function Snapshot.cleanOthers(opts)
	if opts and opts.logout then
		ns.Parts.dropUncleaned()
	elseif ns.Parts.cleanWaiting() > 0 then
		ns.Parts.othersStart()
	end
end

-- Text for the copy box and the paste transport: saves, then returns the (possibly compact) text.
function Snapshot.copyText()
	local full, snap, key = Snapshot.save({ fresh = true })
	if not full then
		return nil, snap
	end
	if #full <= MAX_COPY_CHARS then
		return full, snap, key
	end
	local compact = Snapshot.encode({ forCopy = true, seq = snap.seq })
	return compact or full, snap, key
end
