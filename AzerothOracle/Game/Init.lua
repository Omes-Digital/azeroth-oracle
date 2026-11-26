local ADDON, ns = ...
ns.Init = ns.Init or {}
local Init = ns.Init

-- SavedVariables (section 8) and the lifecycle events. AzerothOracleDB is loaded by the client after the
-- files run and before ADDON_LOADED, so it is only touched from handlers and functions, never at load.

local MAX_SHOWN_ANSWERS = 20


-- The parts of the character a player can switch off in Settings (9.8), by the name of their snapshot field.
Init.PARTS = { bank = true, mail = true, guildBank = true, others = true, reputation = true, talents = true,
	achievements = true, auctions = true }

-- Whether the part is read. Before the saved variables are there, everything is.
function Init.partOn(name)
	local db = AzerothOracleDB
	local parts = type(db) == "table" and type(db.settings) == "table" and db.settings.parts
	return not (type(parts) == "table" and parts[name] == false)
end

local function table_(parent, key)
	if type(parent[key]) ~= "table" then
		parent[key] = {}
	end
	return parent[key]
end

local function validPending(p)
	return type(p) == "table" and type(p.id) == "string" and type(p.text) == "string"
		and type(p.askedAt) == "number" and p.askedAt == math.floor(p.askedAt)
end

-- The database with every section 8 field present and well shaped. Safe to call at any time.
function Init.db()
	local db = AzerothOracleDB
	if type(db) ~= "table" then
		db = {}
		AzerothOracleDB = db
	end
	-- a database without a version is new: the addon has never run for this account
	local fresh = db.v == nil
	if fresh then
		db.v = 1
	end
	table_(db, "snapshots")
	table_(db, "prices")
	table_(db, "chars")
	table_(db, "merchant")
	local settings = table_(db, "settings")
	local window = table_(settings, "window")
	if type(window.point) ~= "string" then
		window.point = "CENTER"
	end
	if type(window.x) ~= "number" then
		window.x = 0
	end
	if type(window.y) ~= "number" then
		window.y = 0
	end
	if type(window.shown) ~= "boolean" then
		window.shown = false
	end
	if type(window.welcomed) ~= "boolean" then
		window.welcomed = false
	end
	local minimap = table_(settings, "minimap")
	if type(minimap.angle) ~= "number" then
		minimap.angle = 200
	end
	if type(minimap.hide) ~= "boolean" then
		minimap.hide = false
	end
	if settings.transport ~= "reload" and settings.transport ~= "paste" then
		settings.transport = "paste" -- a new install asks by copy and paste (9.8)
	end
	-- Settings of the window (9.8): a part of the character that is switched off (parts[name] == false; absent
	-- means read), the click sound, less motion. Account-wide, and never part of a snapshot or a question.
	local parts = table_(settings, "parts")
	for name, value in pairs(parts) do
		if value ~= false or not Init.PARTS[name] then
			parts[name] = nil
		end
	end
	if type(settings.sound) ~= "boolean" then
		settings.sound = true
	end
	if type(settings.lessMotion) ~= "boolean" then
		settings.lessMotion = false
	end
	-- the first login line is for a new player, not for one who had the addon before this setting existed
	if type(settings.greeted) ~= "boolean" then
		settings.greeted = not fresh
	end
	if type(db.askSeq) ~= "number" then
		db.askSeq = 0
	end
	-- how long the last answers took, in seconds, oldest first (9.8): integers 0 to 3600, at most 5
	local times = {}
	for _, t in ipairs(type(db.answerTimes) == "table" and db.answerTimes or {}) do
		if ns.Util.isInteger(t) and t >= 0 and t <= 3600 then
			times[#times + 1] = t
		end
	end
	while #times > 5 do
		table.remove(times, 1)
	end
	db.answerTimes = times
	local shown = table_(db, "shownAnswers")
	while #shown > MAX_SHOWN_ANSWERS do
		table.remove(shown, 1)
	end
	if db.pending ~= nil and not validPending(db.pending) then
		db.pending = nil
	end
	return db
end

-- Runs fn(...) and reports a failure once as a chat line instead of letting one handler stop the others.
local reported = {}
function Init.try(label, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok and not reported[label] then
		reported[label] = true
		ns.Safe.say("internal error in " .. label .. ": " .. tostring(err))
	end
	return ok
end

local function onLogin()
	Init.db()
	Init.try("window", function()
		ns.UI.Window.create()
		ns.UI.Window.restore()
	end)
	Init.try("minimap", function()
		ns.UI.Minimap.create()
	end)
	Init.try("login", function()
		ns.Ask.onLogin()
	end)
	-- The price file (9.9): keep this faction's prices and let the other faction's go.
	Init.try("price file", function()
		ns.PublicPrices.adopt()
	end)
	-- Older saves of other characters are looked at one a step, once login has settled (9.2). No timer is set when
	-- none waits.
	Init.try("others", function()
		ns.Parts.othersStart(ns.Parts.OTHERS_SETTLE)
	end)
	-- The first login ever gets one chat line (settings.greeted, section 8).
	local settings = Init.db().settings
	if not settings.greeted then
		settings.greeted = true
		print("Azeroth Oracle is ready. Click the book at the minimap.")
	end
end

local function onLogout()
	Init.db()
	-- The logout save writes the text with the times of now also when nothing changed (9.7): the helper tells a
	-- snapshot's age by its savedAt, and the 180 days of `others` count from the last time the character was
	-- played. One encode a session, behind the logout screen. A saved text of another character that may still
	-- hold a part switched off in Settings goes with it (9.8).
	Init.try("snapshot", function()
		ns.Snapshot.save({ fresh = true, logout = true })
	end)
	Init.try("prices", function()
		local ps = ns.PriceSources
		if ps and type(ps.onLogout) == "function" then
			ps.onLogout()
		end
	end)
end

local function onCombatStart()
	Init.try("combat", function()
		local scan = ns.Scan
		if scan and type(scan.abort) == "function" then
			scan.abort("combat")
		end
		ns.Runner.abort("combat")
	end)
end

local function onCombatEnd()
	Init.try("others", function()
		ns.Parts.othersResume()
	end)
end

local function onEvent(_, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON then
			Init.db()
		end
	elseif event == "PLAYER_LOGIN" then
		onLogin()
	elseif event == "PLAYER_LOGOUT" then
		onLogout()
	elseif event == "PLAYER_REGEN_DISABLED" then
		onCombatStart()
	elseif event == "PLAYER_REGEN_ENABLED" then
		onCombatEnd()
	end
end

function Init.start()
	if Init.frame then
		return
	end
	local frame = CreateFrame("Frame")
	Init.frame = frame
	frame:SetScript("OnEvent", onEvent)
	-- PLAYER_REGEN_ENABLED: Blizzard_APIDocumentationGenerated/UnitDocumentation.lua:3893.
	for _, event in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_LOGOUT", "PLAYER_REGEN_DISABLED",
		"PLAYER_REGEN_ENABLED" }) do
		ns.Safe.registerEvent(frame, event)
	end
end

Init.start()
