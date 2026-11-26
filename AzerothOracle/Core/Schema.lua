local _, ns = ...
ns.Schema = ns.Schema or {}
local Schema = ns.Schema
local Util = ns.Util
local Json = ns.Json

-- Wire schemas v1 (contract section 5). validate(name, value) -> ok, errors; errors = {{path, message}}
-- with JSON Pointer paths (rule 4.9). Every error is collected; the function never raises.
--
-- Readings of the contract made here (listed in the unit B report):
-- * unknown fields are errors (the tables list every field);
-- * Json.null is never accepted (rule 4.4);
-- * a missing required snapshot field is accepted when its dotted path (for example "money.copper"
--   or "zone") is listed in the snapshot's own `hidden` array (9.1: secret values become nil);
-- * section `heading` and table column names are 1..120 and 0..120 chars;
-- * actions of type auctionator_list and tomtom_waypoint need `requires` = "Auctionator" / "TomTom",
--   other types (map_show among them) have no `requires`; every action has the `data` of its type;
-- * snapshot arrays marked "by <field>" are strictly ascending; price items strictly ascending by
--   (id, source order); `qty` and `book` only on `scan` entries, `basis` and `tsm` only on `tsm` entries, every
--   `tsm` entry has a `basis`, and a `tsm` table is never empty; `region` rows strictly ascending by id, never an
--   empty array and never a row without a value.

local floor = math.floor
local find, gsub = string.find, string.gsub

local function isInt(v)
	return type(v) == "number" and v == floor(v) and v < 9007199254740992 and v > -9007199254740992
end

local function token(k)
	return (gsub(gsub(tostring(k), "~", "~0"), "/", "~1"))
end

local function join(path, k)
	return path .. "/" .. token(k)
end

-- A table usable as a JSON array: unmarked 1..n (or empty), or marked array. nil otherwise.
local function arrayLength(v)
	if type(v) ~= "table" or v == Json.null then
		return nil
	end
	local mark = Json.mark(v)
	local n, max = 0, 0
	for k in pairs(v) do
		if type(k) ~= "number" or k ~= floor(k) or k < 1 then
			return nil
		end
		n = n + 1
		if k > max then
			max = k
		end
	end
	if max ~= n or mark == "object" then
		return nil -- a marked object, even an empty one, is not an array
	end
	return n
end

local function isObject(v)
	if type(v) ~= "table" or v == Json.null then
		return false
	end
	if Json.mark(v) == "array" then
		return false
	end
	for k in pairs(v) do
		if type(k) ~= "string" then
			return false
		end
	end
	return true
end

---------------------------------------------------------------------------------------------------
-- spec constructors

local function int(o)
	o = o or {}
	o.t = "int"
	return o
end
local function str(o)
	o = o or {}
	o.t = "str"
	return o
end
local function bool()
	return { t = "bool" }
end
local function arr(item, o)
	o = o or {}
	o.t = "arr"
	o.item = item
	return o
end
-- fields: { name = spec } ; required: list of names ; check: function(v, path, st)
local function obj(fields, required, check)
	local req = {}
	for _, n in ipairs(required or {}) do
		req[n] = true
	end
	return { t = "obj", fields = fields, required = req, check = check }
end
local ANY = { t = "any" }

local EPOCH = int({ min = 0 })

---------------------------------------------------------------------------------------------------
-- engine

local check

local function add(st, path, message)
	st.errors[#st.errors + 1] = { path = path, message = message }
end

local function hasControl(s)
	return find(s, "[%z\1-\31\127]") ~= nil
end

local function checkString(spec, v, path, st)
	if type(v) ~= "string" then
		return add(st, path, "expected a string")
	end
	local len = Util.utf8Len(v)
	if not len then
		return add(st, path, "not valid UTF-8")
	end
	if spec.min and len < spec.min then
		add(st, path, "shorter than " .. spec.min .. " chars")
	end
	if spec.max and len > spec.max then
		add(st, path, "longer than " .. spec.max .. " chars")
	end
	if spec.enum then
		local found = false
		for _, e in ipairs(spec.enum) do
			if e == v then
				found = true
				break
			end
		end
		if not found then
			add(st, path, "not one of " .. table.concat(spec.enum, " "))
		end
	end
	if spec.pattern and not find(v, spec.pattern) then
		add(st, path, "does not match " .. spec.pattern)
	end
	if spec.noControl and hasControl(v) then
		add(st, path, "contains a control character")
	end
end

local function checkInt(spec, v, path, st)
	if not isInt(v) then
		return add(st, path, "expected an integer")
	end
	if spec.const and v ~= spec.const then
		add(st, path, "must be " .. spec.const)
	end
	if spec.min and v < spec.min then
		add(st, path, "less than " .. spec.min)
	end
	if spec.max and v > spec.max then
		add(st, path, "greater than " .. spec.max)
	end
end

local function dotted(path)
	return (gsub(gsub(path, "^/", ""), "/", "."))
end

check = function(spec, v, path, st)
	if v == Json.null then
		return add(st, path, "null is not allowed")
	end
	local t = spec.t
	if t == "any" then
		return
	elseif t == "str" then
		return checkString(spec, v, path, st)
	elseif t == "int" then
		return checkInt(spec, v, path, st)
	elseif t == "bool" then
		if type(v) ~= "boolean" then
			add(st, path, "expected a boolean")
		end
		return
	elseif t == "arr" then
		local n = arrayLength(v)
		if not n then
			return add(st, path, "expected an array")
		end
		if spec.min and n < spec.min then
			add(st, path, "fewer than " .. spec.min .. " items")
		end
		if spec.max and n > spec.max then
			add(st, path, "more than " .. spec.max .. " items")
		end
		for i = 1, n do
			check(spec.item, v[i], path .. "/" .. (i - 1), st)
		end
		if spec.order then
			spec.order(v, n, path, st)
		end
		return
	elseif t == "obj" then
		if not isObject(v) then
			return add(st, path, "expected an object")
		end
		for k in pairs(v) do
			if not spec.fields[k] then
				add(st, join(path, k), "unknown field")
			end
		end
		for name, fspec in pairs(spec.fields) do
			local fv = v[name]
			local fpath = join(path, name)
			if fv == nil then
				if spec.required[name] and not (st.hidden and st.hidden[dotted(fpath)]) then
					add(st, fpath, "required")
				end
			else
				check(fspec, fv, fpath, st)
			end
		end
		if spec.check then
			spec.check(v, path, st)
		end
		return
	elseif t == "ref" then
		return check(spec.get(), v, path, st)
	end
	add(st, path, "schema error")
end

-- Strict ascending order of integer field `key` (or of the integer items when key is nil).
local function ascending(key, strict)
	return function(v, n, path, st)
		local prev
		for i = 1, n do
			local item = v[i]
			local x = item
			if key then
				x = type(item) == "table" and item ~= Json.null and item[key] or nil
			end
			if isInt(x) then
				if prev and (x < prev or (strict ~= false and x == prev)) then
					add(st, path .. "/" .. (i - 1), "not sorted" .. (key and (" by " .. key) or ""))
				end
				prev = x
			end
		end
	end
end

---------------------------------------------------------------------------------------------------
-- card (5.1)

local KINDS = {
	"profession", "gear", "whatnext", "snapshot", "price", "lookup", "training", "answer", "pending", "missing",
	"error", "help",
}
local ID = "^[A-Za-z0-9_%-]+$"

-- `items` and `shares` (optional, 9.8) say something about each row, so each has one entry a row: the id of the
-- item the row is about (0: none), and a whole percentage the window draws as a small bar (-1: none).
local TABLE = obj({
	columns = arr(str({ max = 120 }), { min = 1, max = 12 }),
	rows = arr(arr(str({ max = 120 })), { max = 200 }),
	items = arr(int({ min = 0, max = 2147483647 }), { max = 200 }),
	shares = arr(int({ min = -1, max = 100 }), { max = 200 }),
}, { "columns", "rows" }, function(v, path, st)
	local nc = arrayLength(v.columns)
	local nr = arrayLength(v.rows)
	if not nc or not nr then
		return
	end
	for _, field in ipairs({ "items", "shares" }) do
		local n = arrayLength(v[field])
		if n and n ~= nr then
			add(st, path .. "/" .. field, "has " .. n .. " entries, expected one a row: " .. nr)
		end
	end
	for i = 1, nr do
		local row = v.rows[i]
		local len = arrayLength(row)
		if len and len ~= nc then
			add(st, path .. "/rows/" .. (i - 1), "row has " .. len .. " cells, expected " .. nc)
		end
	end
end)

local SECTION
SECTION = obj({
	heading = str({ min = 1, max = 120 }),
	lines = arr(str({ min = 1, max = 400, noControl = true }), { min = 1, max = 60 }),
	table = TABLE,
	columns = arr({ t = "ref", get = function()
		return SECTION
	end }, { min = 2, max = 2 }),
	-- optional (9.8): how far along, counted; the window draws it as a bar under the heading
	progress = obj({ done = int({ min = 0, max = 100000 }), total = int({ min = 1, max = 100000 }) },
		{ "done", "total" }),
}, {}, function(v, path, st)
	if v.lines == nil and v.table == nil and v.columns == nil then
		add(st, path, "needs lines, table or columns")
	end
	local p = v.progress
	if type(p) == "table" and type(p.done) == "number" and type(p.total) == "number" and p.done > p.total then
		add(st, path .. "/progress", "done is more than total")
	end
	local n = arrayLength(v.columns)
	if n then
		for i = 1, n do
			local inner = v.columns[i]
			if type(inner) == "table" and inner ~= Json.null and inner.columns ~= nil then
				add(st, path .. "/columns/" .. (i - 1) .. "/columns", "columns inside columns")
			end
		end
	end
end)

-- A spot on a uiMap, x and y in hundredths of a percent: the data of map_show and of tomtom_waypoint.
local MAP_SPOT = obj({
	title = str({ min = 1 }),
	map = int(),
	x = int({ min = 0, max = 10000 }),
	y = int({ min = 0, max = 10000 }),
}, { "title", "map", "x", "y" })

local ACTION_DATA = {
	auctionator_list = obj({
		name = str({ min = 1, max = 60 }),
		items = arr(obj({ name = str({ min = 1 }), qty = int({ min = 1 }) }, { "name", "qty" }), { min = 1, max = 100 }),
	}, { "name", "items" }),
	map_show = MAP_SPOT,
	tomtom_waypoint = MAP_SPOT,
	copy = obj({ text = str() }, { "text" }),
	fill = obj({ text = str({ min = 1, max = 500 }) }, { "text" }),
	open_companion = obj({ question = str({ min = 1, max = 500 }) }, { "question" }),
	ask_reload = obj({ question = str({ min = 1, max = 500 }) }, { "question" }),
	load_answer = obj({ id = str({ min = 8, max = 40, pattern = ID }) }, { "id" }),
	scan = obj({ items = arr(int(), { min = 1, max = 80 }) }, { "items" }),
}
local ACTION_REQUIRES = { auctionator_list = "Auctionator", tomtom_waypoint = "TomTom" }
local ACTION_TYPES = {}
for k in pairs(ACTION_DATA) do
	ACTION_TYPES[#ACTION_TYPES + 1] = k
end
table.sort(ACTION_TYPES, Util.bytesLess)

local ACTION = obj({
	type = str({ enum = ACTION_TYPES }),
	label = str({ min = 1, max = 40 }),
	requires = str(),
	data = ANY,
}, { "type", "label" }, function(v, path, st)
	local dataSpec = ACTION_DATA[v.type]
	if not dataSpec then
		return
	end
	local want = ACTION_REQUIRES[v.type]
	if want and v.requires ~= want then
		add(st, path .. "/requires", 'must be "' .. want .. '"')
	elseif not want and v.requires ~= nil then
		add(st, path .. "/requires", "not used by " .. v.type)
	end
	if v.data == nil then
		add(st, path .. "/data", "required")
	else
		check(dataSpec, v.data, path .. "/data", st)
	end
end)

local SOURCE = obj({
	name = str({ min = 1, max = 120 }),
	build = str(),
	age = int(),
	note = str({ min = 1, max = 200 }),
}, { "name" })

local REF = obj({
	type = str({ enum = { "item", "spell" } }),
	id = int({ min = 1, max = 2147483647 }),
	name = str({ min = 1, max = 120, noControl = true }),
	quality = int({ min = 0, max = 7 }),
}, { "type", "id", "name" }, function(v, path, st)
	if v.type == "spell" and v.quality ~= nil then
		add(st, path .. "/quality", "not used by spell")
	end
end)

local CARD = obj({
	v = int({ const = 1 }),
	kind = str({ enum = KINDS }),
	title = str({ min = 1, max = 120 }),
	subtitle = str({ min = 1, max = 200 }),
	at = EPOCH,
	sections = arr(SECTION, { max = 30 }),
	actions = arr(ACTION, { max = 8 }),
	sources = arr(SOURCE, { min = 1 }),
	warnings = arr(str({ min = 1, max = 300 }), { max = 20 }),
	refs = arr(REF, { max = 200 }),
}, { "v", "kind", "title", "at", "sections", "actions", "sources", "warnings" })

---------------------------------------------------------------------------------------------------
-- snapshot (5.2)

-- The part `guide`: the player's active RestedXP guide from the current step on, as the game copied it out of
-- RestedXP's tables. Ids and counts only; `name` is the guide's title. `truncated`: steps beyond a limit were not
-- read. `partial`: every step was read, but a limit cut inside a step, in the flight points or in `accountDone`.
local GUIDE_ID = int({ min = 1, max = 2147483647 })
local GUIDE_TAGS = { "accept", "turnin", "daily", "dailyturnin", "complete", "collect", "fp", "fly", "hs", "home",
	"bankdeposit", "bankwithdraw", "xp", "maxlevel", "isQuestTurnedIn", "isQuestAvailable", "isQuestComplete",
	"isQuestNotComplete", "isOnQuest", "isNotOnQuest" }
local GUIDE = obj({
	at = EPOCH,
	name = str({ max = 80 }),
	current = int({ min = 1, max = 4000 }),
	total = int({ min = 1, max = 4000 }),
	truncated = bool(),
	partial = bool(),
	steps = arr(obj({
		i = int({ min = 1, max = 4000 }),
		level = int({ min = 1, max = 1000 }),
		shown = bool(),
		skipped = bool(),
		done = bool(),
		els = arr(obj({
			t = str({ enum = GUIDE_TAGS }),
			quest = GUIDE_ID,
			item = GUIDE_ID,
			fp = GUIDE_ID,
			qty = GUIDE_ID,
			obj = GUIDE_ID,
			level = int({ min = 1, max = 1000 }),
			xp = int({ min = 0, max = 2147483647 }),
			bank = bool(),
			account = bool(),
		}, { "t" }), { max = 12 }),
	}, { "i", "shown", "skipped", "done", "els" }), { max = 2500, order = ascending("i") }),
	flights = arr(GUIDE_ID, { max = 600, order = ascending(nil) }),
	accountDone = arr(GUIDE_ID, { max = 3000, order = ascending(nil) }),
}, { "at", "name", "current", "total", "steps", "flights", "accountDone" })

-- The wider character data (5.2). Every part is optional and carries the time it was read. `items` are item ids
-- with their counts, summed by id. A part holds numbers, flags and the game's own names of talent trees, factions
-- and professions; mail has no field for a sender, a subject or a text, the guild bank none for a tab's name, a
-- member or the log, and `others` none for an account or a BattleTag.
local ITEM_ID = int({ min = 1, max = 2147483647 })
-- A name the game cleaned (9.2): 1 to 80 characters, none of them a control character.
local function gameName(max)
	return str({ min = 1, max = max or 80, noControl = true })
end
local function stock(max)
	return arr(obj({ id = ITEM_ID, count = int({ min = 1, max = 2147483647 }) }, { "id", "count" }),
		{ max = max, order = ascending("id") })
end
-- At the level cap a level needs no experience: the part is { at, resting, cap = true } and holds none of `xp`,
-- `max` and `rested`. Below the cap `xp` and `max` are required and there is no `cap`.
local XP = obj({
	at = EPOCH,
	xp = int({ min = 0, max = 2147483647 }),
	max = int({ min = 1, max = 2147483647 }),
	rested = int({ min = 1, max = 2147483647 }),
	resting = bool(),
	cap = bool(),
}, { "at", "resting" }, function(v, path, st)
	if v.cap == true then
		for _, name in ipairs({ "xp", "max", "rested" }) do
			if v[name] ~= nil then
				add(st, join(path, name), "not at the level cap")
			end
		end
		return
	end
	if v.cap ~= nil then
		add(st, join(path, "cap"), "must be true when present")
	end
	for _, name in ipairs({ "xp", "max" }) do
		local fpath = join(path, name)
		if v[name] == nil and not (st.hidden and st.hidden[dotted(fpath)]) then
			add(st, fpath, "required")
		end
	end
end)
local TALENTS = obj({
	at = EPOCH,
	trees = arr(obj({ name = gameName(), points = int({ min = 0, max = 1000 }) },
		{ "name", "points" }), { max = 8 }),
	taken = arr(obj({ spell = ITEM_ID, rank = int({ min = 1, max = 100 }), tree = int({ min = 1, max = 8 }) },
		{ "spell", "rank" }), { max = 150, order = ascending("spell") }),
	truncated = bool(),
}, { "at", "trees", "taken" })
local REPUTATION = obj({
	at = EPOCH,
	factions = arr(obj({
		id = ITEM_ID,
		name = gameName(),
		standing = int({ min = 1, max = 8 }),
		value = int(),
		min = int(),
		max = int(),
	}, { "id", "name", "standing" }, function(v, path, st)
		-- the progress of a standing: all three or none
		local n = (v.value ~= nil and 1 or 0) + (v.min ~= nil and 1 or 0) + (v.max ~= nil and 1 or 0)
		if n ~= 0 and n ~= 3 then
			add(st, path, "value, min and max go together")
		end
	end), { max = 150, order = ascending("id") }),
	truncated = bool(),
	collapsed = bool(),
}, { "at", "factions" })
local ACHIEVEMENTS = obj({
	at = EPOCH,
	points = int({ min = 0, max = 2147483647 }),
	completed = int({ min = 0, max = 2147483647 }),
}, { "at", "points", "completed" })
-- `late` on bank, mail and guild bank: the window closed while a read still waited, so the last change before
-- the close is not in the part (9.3).
local BANK = obj({ at = EPOCH, items = stock(600), truncated = bool(), late = bool() }, { "at", "items" })
-- The player's own auctions: one row per auction, by item. `unit` is the buyout and `bid` the bid per single item,
-- `timeLeft` seconds. No auction id, no bidder and no name. `truncated`: the player had more than the addon keeps.
-- `partial`: the game did not hand over the whole list.
local COPPER = int({ min = 1 })
local AUCTIONS = obj({
	at = EPOCH,
	items = arr(obj({
		id = ITEM_ID,
		count = int({ min = 1, max = 2147483647 }),
		unit = COPPER,
		bid = COPPER,
		timeLeft = int({ min = 0, max = 2147483647 }),
	}, { "id", "count" }), { max = 200, order = ascending("id", false) }),
	partial = bool(),
	truncated = bool(),
}, { "at", "items" })
local MAIL = obj({
	at = EPOCH,
	mails = int({ min = 0, max = 100000 }),
	money = int({ min = 0 }),
	items = stock(200),
	truncated = bool(),
	partial = bool(),
	late = bool(),
}, { "at", "mails", "money", "items" })
local GUILD_BANK = obj({
	at = EPOCH,
	tabs = arr(obj({ tab = int({ min = 1, max = 8 }), at = EPOCH, items = stock(1000) }, { "tab", "at", "items" }),
		{ min = 1, max = 8, order = ascending("tab") }),
	truncated = bool(),
	late = bool(),
}, { "at", "tabs" }, function(v, path, st)
	-- at most 1,000 item rows over all tabs, and the part's time is the time of its newest tab
	local n = arrayLength(v.tabs)
	if not n then
		return
	end
	local rows, newest = 0, nil
	for i = 1, n do
		local tab = v.tabs[i]
		if isObject(tab) then
			rows = rows + (arrayLength(tab.items) or 0)
			if isInt(tab.at) and (not newest or tab.at > newest) then
				newest = tab.at
			end
		end
	end
	if rows > 1000 then
		add(st, path .. "/tabs", "more than 1000 item rows over all tabs")
	end
	if newest and isInt(v.at) and v.at ~= newest then
		add(st, path .. "/at", "is not the time of the newest tab")
	end
end)
local OTHERS = obj({
	at = EPOCH,
	list = arr(obj({
		name = gameName(),
		realm = gameName(),
		class = gameName(40),
		level = int({ min = 1, max = 1000 }),
		money = int({ min = 0 }),
		professions = arr(obj({
			skillLine = int(),
			name = gameName(),
			skill = int(),
			max = int(),
		}, { "skillLine", "name", "skill", "max" }), { max = 12, order = ascending("skillLine") }),
		at = EPOCH,
	}, { "name", "realm", "class", "level", "professions", "at" }), { max = 20 }),
	truncated = bool(),
}, { "at", "list" })

local SNAPSHOT = obj({
	v = int({ const = 1 }),
	synthetic = bool(),
	seq = int({ min = 0 }),
	savedAt = EPOCH,
	client = obj({ at = EPOCH, build = int(), version = str(), interface = int(), locale = str() },
		{ "at", "build", "version", "interface", "locale" }),
	character = obj({
		at = EPOCH,
		name = str(),
		realm = str(),
		class = str(),
		classId = int(),
		race = str(),
		raceId = int(),
		faction = str({ enum = { "Alliance", "Horde", "Neutral" } }),
		level = int(),
	}, { "at", "realm", "class", "classId", "race", "raceId", "faction", "level" }),
	money = obj({ at = EPOCH, copper = int() }, { "at", "copper" }),
	zone = obj({ at = EPOCH, mapId = int(), name = str() }, { "at" }),
	professions = obj({
		at = EPOCH,
		list = arr(obj({ skillLine = int(), name = str(), skill = int(), max = int() },
			{ "skillLine", "name", "skill", "max" }), { order = ascending("skillLine") }),
	}, { "at", "list" }),
	recipes = obj({
		bySkillLine = arr(obj({
			skillLine = int(),
			at = EPOCH,
			skill = int(),
			partial = bool(),
			known = arr(obj({
				spell = int(),
				difficulty = str({ enum = { "orange", "yellow", "green", "grey" } }),
				skillUps = int(),
				grey = int({ min = 1 }),
			}, { "spell" }), { order = ascending("spell") }),
		}, { "skillLine", "at", "skill", "partial", "known" }), { order = ascending("skillLine") }),
	}, { "bySkillLine" }),
	trainer = obj({
		bySkillLine = arr(obj({
			skillLine = int(),
			at = EPOCH,
			partial = bool(),
			services = arr(obj({
				name = str(),
				sub = str(),
				spell = int(),
				mapped = str({ enum = { "tooltip", "name", "none" } }),
				skillReq = int(),
				levelReq = int(),
				cost = int(),
				state = str({ enum = { "available", "unavailable", "used" } }),
			}, { "name", "mapped", "skillReq", "levelReq", "cost", "state" })),
		}, { "skillLine", "at", "partial", "services" }), { order = ascending("skillLine") }),
	}, { "bySkillLine" }),
	bags = obj({
		at = EPOCH,
		items = arr(obj({ id = int(), count = int() }, { "id", "count" }), { order = ascending("id") }),
	}, { "at", "items" }),
	equipped = obj({
		at = EPOCH,
		slots = arr(obj({ slot = int({ min = 1, max = 19 }), id = int(), link = str() }, { "slot", "id" }),
			{ order = ascending("slot") }),
	}, { "at", "slots" }),
	quests = obj({
		at = EPOCH,
		log = arr(obj({ id = int(), title = str(), level = int(), complete = bool() },
			{ "id", "title", "level", "complete" }), { order = ascending("id") }),
		completed = arr(int(), { order = ascending(nil) }),
	}, { "at", "log" }),
	spells = obj({ at = EPOCH, known = arr(int(), { order = ascending(nil) }) }, { "at", "known" }),
	guide = GUIDE,
	xp = XP,
	talents = TALENTS,
	reputation = REPUTATION,
	achievements = ACHIEVEMENTS,
	bank = BANK,
	mail = MAIL,
	guildBank = GUILD_BANK,
	auctions = AUCTIONS,
	others = OTHERS,
	hidden = arr(str()),
	omitted = arr(str()),
}, { "v", "seq", "savedAt", "client", "character", "money", "professions", "bags", "equipped", "quests" })

---------------------------------------------------------------------------------------------------
-- price book (5.3)

local SOURCES = { "scan", "tsm", "auctionator", "vendor", "synthetic" }
local SOURCE_RANK = {}
for i, s in ipairs(SOURCES) do
	SOURCE_RANK[s] = i
end
-- What TradeSkillMaster knows about an item beside the unit price (9.5d), each in copper per single item, `num`
-- a number of auctions.
local TSM_FIELDS = {
	"market", "recent", "historical", "regionMarket", "regionHistorical", "regionSale", "avgSell", "num",
}
local TSM_SPEC = {}
for _, name in ipairs(TSM_FIELDS) do
	TSM_SPEC[name] = int({ min = 1 })
end
-- What only a public price file knows (12.9): the share of listings that sell and the items sold a day, both in
-- thousandths so they stay integers (4.5); 0 is a value here. `from` says where the entry came from.
local RATE_SPEC = { saleRate = int({ min = 0, max = 1000 }), soldPerDay = int({ min = 0, max = 1000000000 }) }
for name, spec in pairs(RATE_SPEC) do
	TSM_SPEC[name] = spec
end
TSM_SPEC.from = str({ enum = { "addon", "public" } })

-- A row of `region`: the region file's values for an item whose `tsm` entry is not from a price file.
local REGION_VALUES = { "regionMarket", "regionHistorical", "regionSale", "saleRate", "soldPerDay" }
local REGION_ROW = { id = int({ min = 1 }), at = EPOCH }
for _, name in ipairs(REGION_VALUES) do
	REGION_ROW[name] = TSM_SPEC[name]
end

local PRICES = obj({
	v = int({ const = 1 }),
	at = EPOCH,
	realm = str(),
	faction = str(),
	items = arr(obj({
		id = int(),
		source = str({ enum = SOURCES }),
		unit = int({ min = 1 }),
		at = EPOCH,
		qty = int(),
		book = arr(obj({ unit = int({ min = 1 }), qty = int() }, { "unit", "qty" }),
			{ min = 1, max = 50, order = ascending("unit", false) }),
		basis = str({ enum = { "min", "recent", "market" } }),
		tsm = obj(TSM_SPEC, {}, function(v, path, st)
			if next(v) == nil then
				add(st, path, "an empty tsm table is left out")
			end
		end),
	}, { "id", "source", "unit", "at" }, function(v, path, st)
		if v.source ~= "scan" then
			if v.qty ~= nil then
				add(st, path .. "/qty", "only scan entries carry qty")
			end
			if v.book ~= nil then
				add(st, path .. "/book", "only scan entries carry book")
			end
		end
		if v.source ~= "tsm" then
			if v.basis ~= nil then
				add(st, path .. "/basis", "only tsm entries carry basis")
			end
			if v.tsm ~= nil then
				add(st, path .. "/tsm", "only tsm entries carry tsm")
			end
		elseif v.basis == nil then
			add(st, path .. "/basis", "a tsm entry says what its unit is")
		end
	end), {
		order = function(v, n, path, st)
			local prevId, prevRank
			for i = 1, n do
				local e = v[i]
				if type(e) == "table" and isInt(e.id) and SOURCE_RANK[e.source] then
					local id, rank = e.id, SOURCE_RANK[e.source]
					if prevId and (id < prevId or (id == prevId and rank <= prevRank)) then
						add(st, path .. "/" .. (i - 1), "not sorted by id and source, or a duplicate (id, source)")
					end
					prevId, prevRank = id, rank
				end
			end
		end,
	}),
	region = arr(obj(REGION_ROW, { "id", "at" }, function(v, path, st)
		for _, name in ipairs(REGION_VALUES) do
			if v[name] ~= nil then
				return
			end
		end
		add(st, path, "a region row without a value is left out")
	end), { min = 1, order = ascending("id") }),
	public = obj({
		region = str({ enum = { "us", "eu", "kr", "tw", "cn" } }),
		realm = str({ enum = { "normal", "pvp", "roleplay", "roleplay-pvp" } }),
		faction = str({ enum = { "Horde", "Alliance" } }),
		-- the date of the region file whose figures the entries from the realm file carry
		regionAt = EPOCH,
	}, { "region", "realm", "faction" }),
}, { "v", "at", "items" })

---------------------------------------------------------------------------------------------------
-- answer and ask (5.1)

local ANSWER = obj({
	v = int({ const = 1 }),
	answerId = str({ min = 8, max = 40, pattern = ID }),
	createdAt = EPOCH,
	build = str(),
	questionId = str({ min = 8, max = 40, pattern = ID }),
	cards = arr(CARD, { min = 1, max = 10 }),
	-- the tools the model used, which the game runs again with its live data (9.8)
	lookups = arr(obj({ tool = str({ min = 1, max = 40, pattern = "^[a-z_]+$" }), args = ANY }, { "tool", "args" },
		function(v, path, st)
			if not isObject(v.args) then
				add(st, path .. "/args", "expected an object")
			end
		end), { max = 4 }),
}, { "v", "answerId", "createdAt", "build", "cards" })

-- `prices`: the newest entries of the stored book (9.8), so the helper has this session's scans without a reload.
-- `thread`: the newest turns of the topic (9.8), the player's earlier questions and the answers' text.
local THREAD = arr(obj({
	question = str({ min = 1, max = 500 }),
	answer = str({ min = 1, max = 1500 }),
}, { "question", "answer" }), { min = 1, max = 4 })

local ASK = obj({
	v = int({ const = 1 }),
	question = str({ min = 1, max = 500 }),
	snapshot = SNAPSHOT,
	prices = PRICES,
	thread = THREAD,
}, { "v", "question", "snapshot" })

local SCHEMAS = { card = CARD, answer = ANSWER, snapshot = SNAPSHOT, prices = PRICES, ask = ASK }

local function hiddenSet(snapshot)
	if type(snapshot) ~= "table" or snapshot == Json.null then
		return nil
	end
	local n = arrayLength(snapshot.hidden)
	if not n or n == 0 then
		return nil
	end
	local set = {}
	for i = 1, n do
		if type(snapshot.hidden[i]) == "string" then
			set[snapshot.hidden[i]] = true
		end
	end
	return set
end

function Schema.validate(name, value)
	local spec = SCHEMAS[name]
	if not spec then
		return false, { { path = "", message = "unknown schema " .. tostring(name) } }
	end
	local st = { errors = {} }
	if name == "snapshot" then
		st.hidden = hiddenSet(value)
	elseif name == "ask" and type(value) == "table" and value ~= Json.null then
		-- hidden paths are relative to the snapshot; prefix them for the ask document
		local h = hiddenSet(value.snapshot)
		if h then
			st.hidden = {}
			for k in pairs(h) do
				st.hidden["snapshot." .. k] = true
			end
		end
	end
	check(spec, value, "", st)
	table.sort(st.errors, function(a, b)
		if a.path ~= b.path then
			return Util.bytesLess(a.path, b.path)
		end
		return Util.bytesLess(a.message, b.message)
	end)
	return #st.errors == 0, st.errors
end

-- Names accepted by validate (extra helper for the host and specs).
Schema.names = { "card", "answer", "snapshot", "prices", "ask" }
