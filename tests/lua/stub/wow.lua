-- A stubbed WoW client for the Game specs (unit E, docs/contracts.md 13).
--
--   local wow = require("tests.lua.stub.wow")
--   local w = wow.new()            -- a fresh world: the Core files and every Game\ line of the TOC plus Inbox.lua
--                                  -- are loaded in order, as the client does
--   w.ns                           -- the addon's private table
--   w.state                        -- the simulated character, windows and combat flag (tests/lua/stub/api.lua)
--   w.reloads                      -- number of ReloadUI calls
--   w.printed                      -- lines print() received
--   w:fire(event, ...)             -- OnEvent on every frame that registered `event`; returns the handler count
--   w:fireAll()                    -- every registered event of every frame, once, with plausible arguments
--   w:slash("blacksmithing")       -- SlashCmdList.ORACLE
--   w:frame() / w:run(maxFrames)   -- one simulated frame of C_Timer callbacks / frames until no timer is left
--   w:advance(seconds)             -- moves the clock, runs timers that come due (the 0.3 s capture debounce)
--   w:secret(v), w:secretTable(t)  -- opaque values for issecretvalue / issecrettable (api.lua)
--   w:click(frame, button)         -- the player clicks a button: OnClick runs
--   w:findButton(text), w:allText() -- look into what the Game files drew
--
-- Options: wow.new{ data = "mini" | "missing", combat = true, extensions = {"tests.lua.stub.auction"}, load = false,
-- noTools = true }. noTools leaves Core\Tools.lua out (as helper.NO_TOOLS does for the core): the registry is empty,
-- for specs that register a stand-in tool of their own. Every other spec uses the real tools.
-- Extensions are modules returning function(world) that add APIs (the auction house stubs live in
-- tests/lua/stub/auction.lua, written with Game/Scan.lua); one that does not exist is skipped.
--
-- Safe.api, Safe.global and Safe.addon raise (Safe.onUndeclared) for a name that is not in Safe.manifest.
-- The Game environment is strict: reading a global the stub does not define raises (as a legacy API the client
-- lacks would be a nil call). `world.written` lists the globals the addon assigned.

local helper = require("tests.lua.helper")
local frames = require("tests.lua.stub.frames")
local api = require("tests.lua.stub.api")

local M = {}

-- Every event the Game files register, each one found in Blizzard_APIDocumentationGenerated. An extension adds its
-- own. Registering any other name raises, as on the client.
local KNOWN_EVENTS = {
	"ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_LOGOUT", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
	"TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED", "TRADE_SKILL_CLOSE",
	"TRAINER_SHOW", "TRAINER_UPDATE", "TRAINER_SERVICE_INFO_NAME_UPDATE", "TRAINER_CLOSED",
	"MERCHANT_SHOW", "MERCHANT_UPDATE", "MERCHANT_CLOSED", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED",
	-- bank, mailbox and guild bank (BankDocumentation.lua:382-414, ContainerDocumentation.lua:661,
	-- MailInfoDocumentation.lua:95-148, GuildBankDocumentation.lua:70-82)
	"BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED", "BANK_TABS_CHANGED", "BAG_UPDATE",
	"MAIL_SHOW", "MAIL_INBOX_UPDATE", "MAIL_CLOSED",
	"GUILDBANKFRAME_OPENED", "GUILDBANKFRAME_CLOSED", "GUILDBANKBAGSLOTS_CHANGED",
	-- the change of the resting state (UnitDocumentation.lua:3992, Blizzard_StatusTrackingBar/Shared/ExpBar.lua:122)
	"PLAYER_UPDATE_RESTING",
}

-- Arguments for events fired by world:fireAll().
local EVENT_ARGS = { ADDON_LOADED = { "AzerothOracle" } }

local BASE_GLOBALS = {
	"string", "table", "math", "coroutine", "pairs", "ipairs", "next", "type", "tostring", "tonumber", "select",
	"error", "pcall", "xpcall", "assert", "setmetatable", "getmetatable", "rawget", "rawset", "rawequal", "unpack",
	"bit",
}

local function readFile(path)
	return helper.readFile(path)
end

-- The price file as the addon ships it (9.9). A world loads this text in the place of AzerothOracle/PublicPrices.lua:
-- in a checkout the game is played from, the helper has written TradeSkillMaster's prices into that file, and no
-- spec may read them. companion/test/pricefile.test.ts holds the shipped file against the same two lines.
M.PRICE_STUB = "local _, ns = ...\nns.publicPrices = { v = 1 }\n"

-- TOC lines in order (loader.tocFiles), as { kind = "core" | "game" | "inbox", path = ... }. "inbox" is a data
-- file the helper rewrites: Inbox.lua and PublicPrices.lua.
local function tocLines()
	local toc = readFile("AzerothOracle/AzerothOracle.toc")
	local out = {}
	for _, line in ipairs(helper.loader.tocFiles(toc)) do
		local kind = line:sub(1, 5) == "Core\\" and "core" or line:sub(1, 5) == "Game\\" and "game"
			or (line == "Inbox.lua" or line == "PublicPrices.lua") and "inbox" or nil
		if kind then
			out[#out + 1] = { kind = kind, path = "AzerothOracle/" .. line:gsub("\\", "/"), line = line }
		end
	end
	return out
end
M.tocLines = tocLines

function M.new(opts)
	opts = opts or {}
	local world = {
		printed = {}, reloads = 0, frames = {}, regions = {}, timers = {}, written = {}, loaded = {},
		now = 1000, epoch = helper.NOW, profileMs = 0, profileStep = 0, addons = {}, knownEvents = {},
		dataMode = opts.data or "mini", loadOrder = {},
	}
	for _, e in ipairs(KNOWN_EVENTS) do
		world.knownEvents[e] = true
	end

	-- the Game environment ------------------------------------------------------------------------
	local env = {}
	world.env = env
	setmetatable(env, {
		__index = function(_, k)
			if k == "AzerothOracleDB" or k == "AzerothOracleData" then
				return nil -- our own globals: nil until the client or the data addon sets them
			end
			error("stub: the Game files read the global '" .. tostring(k) .. "', which this client does not define "
				.. "(a legacy API, a typo, or a stub that still needs it)", 2)
		end,
		__newindex = function(t, k, v)
			world.written[k] = true
			rawset(t, k, v)
		end,
	})
	for _, name in ipairs(BASE_GLOBALS) do
		rawset(env, name, _G[name])
	end
	rawset(env, "_G", env)
	rawset(env, "print", function(...)
		local parts = {}
		for i = 1, select("#", ...) do
			parts[#parts + 1] = tostring((select(i, ...)))
		end
		world.printed[#world.printed + 1] = table.concat(parts, " ")
	end)
	rawset(env, "time", function() return world.epoch end)
	rawset(env, "date", function(...) return os.date(...) end)
	rawset(env, "GetTime", function() return world.now end)
	rawset(env, "debugprofilestop", function()
		world.profileMs = world.profileMs + world.profileStep
		return world.profileMs
	end)
	rawset(env, "ReloadUI", function() world.reloads = world.reloads + 1 end)
	-- sounds and fades: what was asked of the client, for the specs (Blizzard_SharedXML/Mainline/
	-- SoundKitConstants.lua:48-49; Blizzard_SharedXMLBase/FrameUtil.lua:373)
	world.sounds, world.fades = {}, {}
	rawset(env, "SOUNDKIT", { IG_MAINMENU_OPTION_CHECKBOX_ON = 856, IG_MAINMENU_OPTION_CHECKBOX_OFF = 857 })
	rawset(env, "PlaySound", function(id) world.sounds[#world.sounds + 1] = id end)
	rawset(env, "UIFrameFadeIn", function(frame, seconds, from, to)
		world.fades[#world.fades + 1] = { frame = frame, seconds = seconds, from = from, to = to }
		frame:SetAlpha(to)
	end)

	world.state = api.defaultState(world)
	if opts.combat then
		world.state.combat = true
	end

	-- timers: C_Timer.After and NewTimer, run by world:frame() ------------------------------------------
	local function schedule(seconds, fn)
		local timer = { due = world.now + seconds, fn = fn, cancelled = false }
		world.timers[#world.timers + 1] = timer
		return timer
	end
	rawset(env, "C_Timer", {
		After = function(seconds, fn) schedule(seconds, fn) end,
		NewTimer = function(seconds, fn)
			local timer = schedule(seconds, fn)
			return {
				Cancel = function() timer.cancelled = true end,
				IsCancelled = function() return timer.cancelled end,
			}
		end,
	})

	-- addons ------------------------------------------------------------------------------------------
	world.addons.AzerothOracle = true
	rawset(env, "C_AddOns", {
		IsAddOnLoaded = function(name) return world.addons[name] == true, world.addons[name] == true end,
		LoadAddOn = function(name)
			if name == "AzerothOracle_Data" then
				if world.dataMode == "missing" then
					return nil, "MISSING"
				end
				if not world.addons[name] then
					rawset(env, "AzerothOracleData", helper.dataMini())
					world.addons[name] = true
				end
				return true
			end
			return nil, "MISSING"
		end,
	})

	-- frames ----------------------------------------------------------------------------------------------
	local createFrame = frames.new(world)
	rawset(env, "CreateFrame", createFrame)
	rawset(env, "UIParent", createFrame("Frame", "UIParent"))
	local minimap = createFrame("Frame", "Minimap", env.UIParent)
	minimap:SetSize(140, 140)
	rawset(env, "UISpecialFrames", {})
	rawset(env, "SlashCmdList", {})
	rawset(env, "tinsert", table.insert)
	rawset(env, "tremove", table.remove)

	api.install(world)

	for _, extension in ipairs(opts.extensions or { "tests.lua.stub.auction" }) do
		local ok, mod = pcall(require, extension)
		if ok and type(mod) == "function" then
			mod(world)
		elseif not ok and not tostring(mod):find("module '" .. extension .. "' not found", 1, true) then
			error(mod)
		end
	end

	-- methods ---------------------------------------------------------------------------------------------
	function world:fire(event, ...)
		local count = 0
		local snapshot = { unpack(self.frames) }
		for _, frame in ipairs(snapshot) do
			if frame._events[event] and frame._scripts.OnEvent then
				frame._scripts.OnEvent(frame, event, ...)
				count = count + 1
			end
		end
		return count
	end

	-- Every event any frame registered, fired once with plausible arguments. Returns the event names fired.
	function world:fireAll()
		local seen, names = {}, {}
		for _, frame in ipairs(self.frames) do
			for event in pairs(frame._events) do
				if not seen[event] then
					seen[event] = true
					names[#names + 1] = event
				end
			end
		end
		table.sort(names)
		for _, event in ipairs(names) do
			self:fire(event, unpack(EVENT_ARGS[event] or {}))
		end
		return names
	end

	-- The client's start-up: the SavedVariables table is set (nil on a first run), ADDON_LOADED, then PLAYER_LOGIN.
	-- A login with no SavedVariables is an install that asks by reload: most specs were written for reload mode,
	-- the default before copy and paste (9.8). `opts.freshInstall` logs in with nothing saved at all, as a new install
	-- does (init_spec checks the real default that way).
	function world:login(savedVariables)
		if savedVariables == nil and not opts.freshInstall then
			savedVariables = { settings = { transport = "reload" } }
		end
		rawset(env, "AzerothOracleDB", savedVariables)
		self:fire("ADDON_LOADED", "AzerothOracle")
		self:fire("PLAYER_LOGIN")
	end

	function world:logout()
		self:fire("PLAYER_LOGOUT")
	end

	function world:slash(message)
		return env.SlashCmdList.ORACLE(message)
	end

	function world:frame()
		local due = {}
		for _, timer in ipairs(self.timers) do
			if not timer.cancelled and not timer.done and timer.due <= self.now then
				due[#due + 1] = timer
			end
		end
		for _, timer in ipairs(due) do
			timer.done = true
			timer.fn()
		end
		local keep = {}
		for _, timer in ipairs(self.timers) do
			if not timer.cancelled and not timer.done then
				keep[#keep + 1] = timer
			end
		end
		self.timers = keep
		-- OnUpdate runs once a frame on every frame that has the script and is visible
		for _, f in ipairs(self.frames) do
			local update = f._scripts.OnUpdate
			if update and f:IsVisible() then
				update(f, 1 / 60)
			end
		end
		self.now = self.now + 1 / 60
	end

	-- The frames that have an OnUpdate script right now.
	function world:updating()
		local out = {}
		for _, f in ipairs(self.frames) do
			if f._scripts.OnUpdate then
				out[#out + 1] = f
			end
		end
		return out
	end

	-- Frames until no timer is left (or maxFrames). Returns the number of frames run.
	function world:run(maxFrames)
		local n = 0
		while #self.timers > 0 and n < (maxFrames or 10000) do
			self:frame()
			n = n + 1
		end
		return n
	end

	function world:advance(seconds)
		self.now = self.now + seconds
		self:frame()
	end

	function world:click(button, mouse)
		button:Click(mouse)
	end

	-- Every string drawn so far (FontString and button texts), for assertions on what the player would read.
	function world:allText()
		local out = {}
		for _, region in ipairs(self.regions) do
			if region._shown and region._text ~= "" then
				out[#out + 1] = region._text
			end
		end
		for _, frame in ipairs(self.frames) do
			if frame._type == "Button" and frame._shown and frame._text ~= "" then
				out[#out + 1] = frame._text
			end
		end
		return out
	end

	function world:hasText(needle)
		for _, text in ipairs(self:allText()) do
			if text:find(needle, 1, true) then
				return true
			end
		end
		return false
	end

	-- A shown button whose text equals `text`.
	function world:findButton(text)
		for _, frame in ipairs(self.frames) do
			if frame._type == "Button" and frame._shown and frame._text == text then
				return frame
			end
		end
		return nil
	end

	-- Loading ------------------------------------------------------------------------------------------------
	local ns = {}
	world.ns = ns
	local coreEnv = helper.loader.coreEnv()
	world.coreEnv = coreEnv
	local function run(entry)
		local chunk, err
		if entry.line == "PublicPrices.lua" then
			chunk, err = loadstring(M.PRICE_STUB, "=PublicPrices.lua")
		else
			chunk, err = loadfile(entry.path)
		end
		assert(chunk, err)
		setfenv(chunk, entry.kind == "core" and coreEnv or env)
		chunk("AzerothOracle", ns)
		world.loadOrder[#world.loadOrder + 1] = entry.line
	end
	function world:load()
		for _, entry in ipairs(tocLines()) do
			if not (opts.noTools and entry.line == "Core\\Tools.lua") then
				run(entry)
			end
		end
		-- A lookup of a name that is not in Safe.manifest fails the spec that made it (see api_manifest_spec.lua).
		if type(ns.Safe) == "table" then
			ns.Safe.onUndeclared = function(description)
				error("stub: the Game files looked up '" .. description .. "', which is not in Safe.manifest", 0)
			end
		end
	end
	if opts.load ~= false then
		world:load()
	end
	return world
end

return M
