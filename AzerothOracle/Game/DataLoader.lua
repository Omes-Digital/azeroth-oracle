local _, ns = ...
ns.DataLoader = ns.DataLoader or {}
local DataLoader = ns.DataLoader

-- Loads AzerothOracle_Data (LoadOnDemand) and checks its age against the client (9.7).

local DATA_ADDON = "AzerothOracle_Data"

local state = { data = nil, reason = nil, warnings = {}, printed = false }

local function check(data)
	local warnings = {}
	local meta = data.meta
	local client = ns.Safe.clientBuild()
	state.clientBuild = client
	if type(meta) == "table" and type(meta.buildNumber) == "number" and client and meta.buildNumber < client then
		-- for a player, not a developer: the addon keeps working, and the remedy is a newer release
		warnings[#warnings + 1] = "Azeroth Oracle: your game is on build " .. client
			.. ", this addon's data is from build " .. meta.buildNumber .. ". It still works; "
			.. "anything a patch changed since may be out of date. Check for a newer Azeroth Oracle release."
	end
	if type(meta) == "table" and type(data.fileBuild) == "table" then
		for _, build in pairs(data.fileBuild) do
			if build ~= meta.buildNumber then
				warnings[#warnings + 1] = "Data files come from different builds."
				break
			end
		end
	end
	state.warnings = warnings
	if not state.printed then
		state.printed = true
		for _, w in ipairs(warnings) do
			print(w)
		end
	end
end

local function fail(reason)
	state.data = nil
	state.reason = reason
	return nil, reason
end

-- The data table (AzerothOracleData), loading the data addon on first use. nil, reason on failure; a failed
-- load is tried again on the next call.
function DataLoader.load()
	if state.data then
		return state.data
	end
	local loadAddOn = ns.Safe.api("C_AddOns", "LoadAddOn")
	if not ns.Safe.isAddOnLoaded(DATA_ADDON) then
		if not loadAddOn then
			return fail("this client has no C_AddOns.LoadAddOn")
		end
		local ok, loaded, why = pcall(loadAddOn, DATA_ADDON)
		if not ok then
			return fail("loading " .. DATA_ADDON .. " raised an error")
		end
		if not loaded then
			return fail(DATA_ADDON .. " did not load" .. (type(why) == "string" and (": " .. why) or ""))
		end
	end
	local data = ns.Safe.global("AzerothOracleData")
	if type(data) ~= "table" or type(data.meta) ~= "table" then
		return fail(DATA_ADDON .. " loaded but holds no data")
	end
	state.data = data
	state.reason = nil
	check(data)
	return data
end

-- The data table when it is already loaded, without loading it.
function DataLoader.peek()
	return state.data
end

-- Warning strings that go on every card (9.7).
function DataLoader.warnings()
	return state.warnings
end

local MAX_WARNINGS = 20 -- a card holds at most 20 warnings (5.1)

-- Appends each warning of DataLoader.warnings() that card.warnings does not hold yet, up to 20 in all. Returns true
-- when it added one. Window.addCard calls it for every card.
function DataLoader.addWarnings(card)
	if type(card) ~= "table" or type(card.warnings) ~= "table" then
		return false
	end
	local added = false
	for _, w in ipairs(state.warnings) do
		if #card.warnings >= MAX_WARNINGS then
			break
		end
		local present = false
		for _, have in ipairs(card.warnings) do
			if have == w then
				present = true
				break
			end
		end
		if not present then
			card.warnings[#card.warnings + 1] = w
			added = true
		end
	end
	return added
end

-- { loaded, reason, build, clientBuild } for /oracle help.
function DataLoader.status()
	local meta = state.data and state.data.meta
	return {
		loaded = state.data ~= nil,
		reason = state.reason,
		build = type(meta) == "table" and meta.build or nil,
		buildNumber = type(meta) == "table" and meta.buildNumber or nil,
		clientBuild = state.clientBuild or ns.Safe.clientBuild(),
	}
end
