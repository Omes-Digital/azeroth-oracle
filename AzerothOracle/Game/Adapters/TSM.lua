local _, ns = ...
ns.Adapters = ns.Adapters or {}
ns.Adapters.TSM = ns.Adapters.TSM or {}
local Adapter = ns.Adapters.TSM

-- TradeSkillMaster as a price source (docs/preflight/04-addon-apis.md section 2, contract 9.5d). TSM is closed
-- source and All Rights Reserved: we call only its documented public table TSM_API at run time, every call under
-- pcall, and copy nothing from it. Three functions are used:
--   TSM_API.ToItemString(item)                    the TSM item string of an item, or nil
--   TSM_API.GetCustomPriceValue(key, itemString)  copper, or nil and an error text
--   TSM_API.IsCustomPriceValid(key)               whether TSM accepts the key
-- A TSM item string is never built here: "item:<id>", the game's own item string, goes to ToItemString and what
-- comes back is passed on unchanged. A missing function, an error, nil or a secret value means "no price" for that
-- item, never a Lua error here.
--
-- Unverified until tried in the real client:
--  * that TSM_API exists on Forever and that each key below is valid there. Only the keys IsCustomPriceValid
--    accepts are used. A yes is remembered for the session; a no or an error is asked again, at most once every
--    30 seconds for a key, so a key Forever lacks costs a call now and then and no error;
--  * that TSM has loaded its price data by the time the first question is asked. Until it accepts a key the Help
--    card reads "TSM: found, no prices yet";
--  * what one call costs. The buy path asks one item string and at most three values per item.
-- TSM gives no time for its data: an entry's `at` is the moment TSM was asked, and the cards say "TSM's last
-- update" instead of an age (11.1).

local ADDON = "TradeSkillMaster"
local MAX_ID = 2147483647
local MAX_COPPER = 9007199254740991

-- What one item costs to buy now, first answer wins: the key and the entry's `basis`.
local UNIT_KEYS = {
	{ "DBMinBuyout", "min" }, -- lowest listing on the realm at TSM's last update
	{ "DBRecent", "recent" },
	{ "DBMarket", "market" }, -- 14-day weighted average of listings
}

-- The detail values of an entry's `tsm` table (5.3): the field and the key. Asked only for listing advice.
local DETAIL_KEYS = {
	{ "market", "DBMarket" },
	{ "recent", "DBRecent" },
	{ "historical", "DBHistorical" }, -- 60-day average
	{ "regionMarket", "DBRegionMarketAvg" },
	{ "regionSale", "DBRegionSaleAvg" }, -- average sale price in the region
	{ "avgSell", "avgSell" }, -- the player's own average sale price (TSM Accounting)
	{ "num", "DBNumAuctions" },
}

local RETRY = 30 -- seconds before a key TSM refused is asked again
local accepted = {} -- key -> true: TSM said yes in this session
local refusedAt = {} -- key -> when TSM last said no, or its check raised

-- TSM_API when the addon is loaded and the table may be read, else nil.
local function root()
	if not ns.Safe.isAddOnLoaded(ADDON) then
		return nil
	end
	return ns.Safe.table(ns.Safe.addon("TSM_API"))
end

local function member(t, name)
	local ok, f = pcall(function()
		return t[name]
	end)
	if ok and type(f) == "function" then
		return f
	end
	return nil
end

-- The three functions, or nil when TSM is not there or lacks one of them.
local function functions()
	local t = root()
	if not t then
		return nil
	end
	local toItemString, getValue, isValid = member(t, "ToItemString"), member(t, "GetCustomPriceValue"),
		member(t, "IsCustomPriceValid")
	if toItemString and getValue and isValid then
		return toItemString, getValue, isValid
	end
	return nil
end

function Adapter.available()
	return functions() ~= nil
end

-- Whether TSM accepts `key`. Only a plain true is a yes, and only a yes is remembered: TSM may not have loaded its
-- prices yet, so a no is asked again once RETRY seconds have passed (or when the clock went back).
local function accepts(isValid, key, now)
	if accepted[key] then
		return true
	end
	local last = refusedAt[key]
	if last and type(now) == "number" and now >= last and now - last < RETRY then
		return false
	end
	local ok, yes = pcall(isValid, key)
	if ok and not ns.Safe.isSecret(yes) and yes == true then
		accepted[key], refusedAt[key] = true, nil
		return true
	end
	refusedAt[key] = type(now) == "number" and now or nil
	return false
end

-- Whether TSM has prices to give: it accepts one of the three unit keys. Asks only the key checks, no price.
function Adapter.ready(now)
	local _, _, isValid = functions()
	if not isValid then
		return false
	end
	for _, k in ipairs(UNIT_KEYS) do
		if accepts(isValid, k[1], now) then
			return true
		end
	end
	return false
end

-- A value counts only as a whole number of copper of at least 1; a float is rounded.
local function copper(v)
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
		return nil
	end
	local n = ns.Util.round(v)
	if n < 1 or n > MAX_COPPER then
		return nil
	end
	return n
end

-- The price book entry of an item, with the detail values when `withDetail`; nil when TSM gives none of the three
-- unit prices.
local function build(itemId, now, withDetail)
	if not ns.Util.isInteger(itemId) or itemId < 1 or itemId > MAX_ID then
		return nil
	end
	local toItemString, getValue, isValid = functions()
	if not toItemString then
		return nil
	end
	local ok, itemString = pcall(toItemString, "item:" .. itemId)
	if not ok or ns.Safe.isSecret(itemString) or type(itemString) ~= "string" or itemString == "" then
		return nil
	end
	local asked = {} -- key -> value or false, so no key is asked twice for one item
	local function value(key)
		if asked[key] == nil then
			local v = false
			if accepts(isValid, key, now) then
				local got, raw = pcall(getValue, key, itemString)
				if got and not ns.Safe.isSecret(raw) then
					v = copper(raw) or false
				end
			end
			asked[key] = v
		end
		return asked[key] or nil
	end
	local unit, basis
	for _, k in ipairs(UNIT_KEYS) do
		unit = value(k[1])
		if unit then
			basis = k[2]
			break
		end
	end
	if not unit then
		return nil
	end
	local entry = { id = itemId, source = "tsm", unit = unit, at = now, basis = basis }
	if withDetail then
		local detail, any = {}, false
		for _, k in ipairs(DETAIL_KEYS) do
			local v = value(k[2])
			if v then
				detail[k[1]] = v
				any = true
			end
		end
		if any then
			entry.tsm = detail
		end
	end
	return entry
end

-- { id, source = "tsm", unit, at = now, basis } for the buy path: one item string and at most three values.
function Adapter.entry(itemId, now)
	return build(itemId, now, false)
end

-- The same entry with its `tsm` table, for the items of the listing advice.
function Adapter.detail(itemId, now)
	return build(itemId, now, true)
end
