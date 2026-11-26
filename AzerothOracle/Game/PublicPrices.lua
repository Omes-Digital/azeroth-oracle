local _, ns = ...
ns.PublicPrices = ns.PublicPrices or {}
local PublicPrices = ns.PublicPrices

-- TradeSkillMaster's public price files in the game (contract 9.9). The helper writes them into PublicPrices.lua
-- beside this addon (12.9); the client reads that file at load and leaves a table in ns.publicPrices. Nothing here
-- reaches a client function except the player's faction. The table is data: it is checked where it is read, never
-- called, never saved (not in SavedVariables, not in a snapshot, not in a stored price book).
--
-- A part ({ at, n, first, rows }) holds its items in strings of up to 128 rows, ";id,v,v,v,v;id,...;", sorted by
-- id; first[i] is the first id of rows[i]. An item is found by a binary search over `first` and one plain find in
-- one string, so no table per item is built and nothing loops over all items. A realm row is
-- "market,min,recent,historical", a region row "regionMarket,regionHistorical,regionSale,saleRate,soldPerDay"
-- (the last two in thousandths, 5.3); an empty field is "no value".
--
-- A part is adopted only when it is whole and its date makes sense: `n` is the number of rows the helper wrote and
-- must be the number of rows there (a file cut short, or with rows added, is not read), and `at` is a whole number
-- of seconds, at most a day ahead of the clock and at most 30 days behind it. Its first row must also be readable:
-- the id first[1] names is found in rows[1] with values of the part's shape. Only then the Help card calls it
-- loaded (9.9).

local floor = math.floor
local find, sub, match, gsub = string.find, string.sub, string.match, string.gsub

local REGIONS = { us = true, eu = true, kr = true, tw = true, cn = true }
local REALMS = { normal = true, pvp = true, roleplay = true, ["roleplay-pvp"] = true }
local MAX_COPPER = 1099511627776 -- 2^40, the helper's own limit (12.9)
local MAX_AHEAD = 86400 -- a date further ahead of the clock than this is no date of a file
local MAX_AGE = 30 * 86400 -- a part older than this is not adopted

local kept -- false: nothing usable was loaded; table: { region, realm, faction, own = part | nil, wide = part | nil }

local function isCount(v)
	return type(v) == "number" and v == floor(v) and v >= 0
end

-- The number of rows in a part's strings, or nil when one of them is no string of rows. Every row ends in ";"
-- and a string begins with one, so a string of k rows holds k + 1 of them. One pass at login, no table built.
local function rowCount(rows)
	local total = 0
	for i = 1, #rows do
		local chunk = rows[i]
		if type(chunk) ~= "string" then
			return nil
		end
		local _, marks = gsub(chunk, ";", ";")
		if marks < 2 then
			return nil
		end
		total = total + marks - 1
	end
	return total
end

local rowOf

-- The shape of a row's values: four fields in a realm part, five in the region part.
local REALM_ROW = "^%d*,%d*,%d*,%d*$"
local REGION_ROW = "^%d*,%d*,%d*,%d*,%d*$"

-- A part of the file when it has the shape this module reads, is whole, is dated sensibly and its first row can
-- be read (the id `first[1]` names, with values of the shape `shape`), else nil.
local function part(t, now, shape)
	if type(t) ~= "table" or not isCount(t.at) or t.at < now - MAX_AGE or t.at > now + MAX_AHEAD
		or type(t.first) ~= "table" or type(t.rows) ~= "table" or #t.first == 0 or #t.first ~= #t.rows
		or not isCount(t.n) or rowCount(t.rows) ~= t.n then
		return nil
	end
	local id = t.first[1]
	local row = isCount(id) and id >= 1 and rowOf(t, id) or nil
	if not (row and find(row, shape)) then
		return nil
	end
	return t
end

-- Reads ns.publicPrices once the player's faction is known: keeps that faction's part and the region part and
-- lets everything else go. Safe to call again; it does nothing once it has adopted. `now` (epoch seconds) is the
-- clock the dates are held against; the client's own when left out.
function PublicPrices.adopt(faction, now)
	if kept ~= nil then
		return kept ~= false
	end
	if faction == nil then
		local S = ns.Safe
		faction = S.read("prices.faction", S.api(nil, "UnitFactionGroup"), "player")
	end
	if faction ~= "Horde" and faction ~= "Alliance" then
		return false -- not known yet (before login), or a faction without an auction house of its own
	end
	local raw = ns.publicPrices
	ns.publicPrices = nil -- the other faction's part has no other holder and is collected
	kept = false
	if type(raw) ~= "table" or raw.v ~= 1 or not REGIONS[raw.region] or not REALMS[raw.realm] then
		return false
	end
	now = now or time()
	if type(now) ~= "number" then
		return false
	end
	local own, wide = part(raw[faction], now, REALM_ROW), part(raw.Region, now, REGION_ROW)
	if not own and not wide then
		return false
	end
	kept = { region = raw.region, realm = raw.realm, faction = faction, own = own, wide = wide }
	return true
end

-- Forgets what was adopted (specs).
function PublicPrices.reset()
	kept = nil
end

-- True when a price file of the player's faction, or the region file, is loaded.
function PublicPrices.available()
	return PublicPrices.adopt() == true
end

-- { region, realm, faction, regionAt? } of the realm file in use, or nil. The same goes into a price book's
-- `public` (5.3), so a card can name the file; `regionAt` is the region file's date, when one is loaded, for the
-- region's figures an entry of the realm file carries.
function PublicPrices.info()
	if not PublicPrices.adopt() or not kept.own then
		return nil
	end
	return { region = kept.region, realm = kept.realm, faction = kept.faction,
		regionAt = kept.wide and kept.wide.at or nil }
end

-- What is loaded, for the Help card (9.6): nil when nothing is, else { region, realm?, faction?, at }. With this
-- faction's realm part: its realm type, the faction and the part's date. With the region part alone: the region
-- and that part's date.
function PublicPrices.loaded()
	if not PublicPrices.adopt() then
		return nil
	end
	if kept.own then
		return { region = kept.region, realm = kept.realm, faction = kept.faction, at = kept.own.at }
	end
	return { region = kept.region, at = kept.wide.at }
end

-- The date of the realm file in use, or nil: every entry of PublicPrices.entry carries it.
function PublicPrices.at()
	if not PublicPrices.adopt() or not kept.own then
		return nil
	end
	return kept.own.at
end

-- The text of an item's row in a part (without the id), or nil.
function rowOf(p, id)
	local first, rows = p.first, p.rows
	local lo, hi = 1, #first
	if type(first[1]) ~= "number" or id < first[1] then
		return nil
	end
	while lo < hi do
		local mid = floor((lo + hi + 1) / 2)
		local at = first[mid]
		if type(at) ~= "number" then
			return nil
		end
		if at <= id then
			lo = mid
		else
			hi = mid - 1
		end
	end
	local chunk = rows[lo]
	if type(chunk) ~= "string" then
		return nil
	end
	local _, e = find(chunk, ";" .. id .. ",", 1, true)
	if not e then
		return nil
	end
	local stop = find(chunk, ";", e + 1, true)
	return stop and sub(chunk, e + 1, stop - 1) or nil
end

-- A field as a whole number in 0..limit, or nil for "no value" (empty, malformed or out of range).
local function number(text, limit)
	local n = text ~= nil and text ~= "" and tonumber(text) or nil
	if n and n == floor(n) and n >= 0 and n <= limit then
		return n
	end
	return nil
end

local function positive(text)
	local n = number(text, MAX_COPPER)
	return n and n >= 1 and n or nil
end

-- The region file's values of an item as the fields of 5.3, or nil when it has none.
local function regionFields(id)
	local text = kept.wide and rowOf(kept.wide, id)
	if not text then
		return nil
	end
	local market, historical, sale, rate, sold = match(text, "^(%d*),(%d*),(%d*),(%d*),(%d*)$")
	if not market then
		return nil
	end
	local out = {
		regionMarket = positive(market),
		regionHistorical = positive(historical),
		regionSale = positive(sale),
		saleRate = number(rate, 1000),
		soldPerDay = number(sold, 1000000000),
	}
	if next(out) == nil then
		return nil
	end
	return out
end

-- The price book entry of an item from the realm file (5.3), or nil: source tsm, `from` = "public", `at` the
-- file's date. unit is the lowest listing, else the recent price, else the market price. With `detail` the entry
-- carries the other values of both files too (the listing advice asks for them).
function PublicPrices.entry(itemId, detail)
	if not ns.Util.isInteger(itemId) or itemId < 1 or not PublicPrices.adopt() or not kept.own then
		return nil
	end
	local text = rowOf(kept.own, itemId)
	local market, min, recent, historical
	if text then
		market, min, recent, historical = match(text, "^(%d*),(%d*),(%d*),(%d*)$")
	end
	market, min, recent, historical = positive(market), positive(min), positive(recent), positive(historical)
	local unit, basis = min, "min"
	if not unit then
		unit, basis = recent, "recent"
	end
	if not unit then
		unit, basis = market, "market"
	end
	if not unit then
		return nil
	end
	local tsm = detail and regionFields(itemId) or {}
	tsm.from = "public"
	if detail then
		tsm.market, tsm.recent, tsm.historical = market, recent, historical
	end
	return { id = itemId, source = "tsm", unit = unit, at = kept.own.at, basis = basis, tsm = tsm }
end

-- The region file's values of an item as a row of a price book's `region` (5.3), or nil.
function PublicPrices.regionRow(itemId)
	if not ns.Util.isInteger(itemId) or itemId < 1 or not PublicPrices.adopt() then
		return nil
	end
	local row = regionFields(itemId)
	if not row then
		return nil
	end
	row.id, row.at = itemId, kept.wide.at
	return row
end
