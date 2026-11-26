local _, ns = ...
ns.Adapters = ns.Adapters or {}
ns.Adapters.Auctionator = ns.Adapters.Auctionator or {}
local Adapter = ns.Adapters.Auctionator

-- Auctionator's public API (docs/preflight/04-addon-apis.md section 1, contract 9.5). Auctionator is All Rights
-- Reserved: we only call its published functions at run time, every call under pcall, and copy nothing from it.
-- Any error, a missing function, nil or a secret value means "no price" for that item, never a Lua error here.
--
-- Unverified until tried in the real client:
--  * GetAuctionPriceByItemID returns copper. For commodities the mirror's selling code stores the commodity
--    `unitPrice` (a per-unit price). For single-item auctions it stores the listing's `buyoutAmount`, which can be
--    a whole stack. We treat the value as per unit everywhere, as 9.5 says, and the card source says so.
--  * GetAuctionAgeByItemID returns whole days (0 = seen today) or nil when the data is older than 21 days or the
--    item was never seen. A nil age drops the price: a shown price always has an age (11.1).
--  * RegisterForDBUpdate may not be loaded on Forever (the TOC only loads it for some game types); it is not
--    used here.

local CALLER = "AzerothOracle"
local LIST_PREFIX = "Oracle: " -- every list we write is named inside this prefix (11.3 names start with it)
local DAY = 86400

Adapter.CALLER = CALLER

-- Auctionator.API.v1 when it is there and the addon is loaded, else nil.
local function api()
	if not ns.Safe.isAddOnLoaded("Auctionator") then
		return nil
	end
	local root = ns.Safe.addon("Auctionator")
	if not root then
		return nil
	end
	local ok, v1 = pcall(function()
		local a = root.API
		return type(a) == "table" and a.v1 or nil
	end)
	if ok and type(v1) == "table" then
		return v1
	end
	return nil
end

function Adapter.available()
	return api() ~= nil
end

-- pcall(Auctionator.API.v1[name], CALLER, ...) -> ok, first return. A secret return counts as nothing.
local function call(name, ...)
	local v1 = api()
	if not v1 then
		return false
	end
	local ok, fn = pcall(function()
		return v1[name]
	end)
	if not ok or type(fn) ~= "function" then
		return false
	end
	local ok2, value = pcall(fn, CALLER, ...)
	if not ok2 or ns.Safe.isSecret(value) then
		return false
	end
	return true, value
end

local function positiveInteger(v)
	if type(v) ~= "number" or v ~= v or v < 1 or v == math.huge then
		return nil
	end
	return ns.Util.round(v)
end

-- Copper price per unit (see the header) or nil.
function Adapter.price(itemId)
	local ok, value = call("GetAuctionPriceByItemID", itemId)
	if ok then
		return positiveInteger(value)
	end
	return nil
end

-- Whole days since Auctionator last saw the item, or nil (also for a negative, fractional or secret value).
function Adapter.ageDays(itemId)
	local ok, value = call("GetAuctionAgeByItemID", itemId)
	if ok and ns.Util.isInteger(value) and value >= 0 then
		return value
	end
	return nil
end

-- Price book entry { id, source = "auctionator", unit, at = now - days * 86400 }, or nil without a price or an age.
function Adapter.entry(itemId, now)
	local unit = Adapter.price(itemId)
	if not unit then
		return nil
	end
	local days = Adapter.ageDays(itemId)
	if not days then
		return nil
	end
	return { id = itemId, source = "auctionator", unit = unit, at = math.max(0, now - days * DAY) }
end

-- Copper vendor price from Auctionator's own cache, or nil. It has no age, so no price book entry is made from
-- it; the merchant captures (9.3) are the vendor source.
function Adapter.vendorPrice(itemId)
	local ok, value = call("GetVendorPriceByItemID", itemId)
	if ok then
		return positiveInteger(value)
	end
	return nil
end

-- Shopping list from `items` = { { name, qty }, ... }. Only the click handler of an auctionator_list action calls
-- it (CardView.activate). CreateShoppingList replaces a list of the same name, and a pasted or model-written card can
-- carry any name, so the name always goes inside the "Oracle: " prefix: a user's own list is never replaced. Returns
-- true when it was created.
function Adapter.createList(name, items)
	if type(name) ~= "string" or name == "" or type(items) ~= "table" then
		return false
	end
	if string.sub(name, 1, #LIST_PREFIX) ~= LIST_PREFIX then
		name = LIST_PREFIX .. name
	end
	local v1 = api()
	if not v1 then
		ns.Safe.say("Auctionator is not available.")
		return false
	end
	local strings = {}
	for _, item in ipairs(items) do
		if type(item) == "table" and type(item.name) == "string" and item.name ~= "" then
			local ok, text = call("ConvertToSearchString",
				{ searchString = item.name, isExact = true, quantity = item.qty })
			if ok and type(text) == "string" and text ~= "" then
				strings[#strings + 1] = text
			end
		end
	end
	if #strings == 0 then
		ns.Safe.say("the shopping list could not be built.")
		return false
	end
	local ok = call("CreateShoppingList", name, strings)
	if not ok then
		ns.Safe.say("Auctionator did not accept the shopping list.")
		return false
	end
	ns.Safe.say("shopping list \"" .. name .. "\" created in Auctionator (" .. #strings .. " items).")
	return true
end
