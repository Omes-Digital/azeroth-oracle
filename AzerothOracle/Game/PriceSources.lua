local _, ns = ...
ns.PriceSources = ns.PriceSources or {}
local PriceSources = ns.PriceSources

-- Price providers and the price book the tools read (contract 9.5, 5.3, 11.1). A provider is
-- { name, available() -> bool, get(itemIds, now, opts) -> { entries }, chunk? }. The order is fixed: scan (our own
-- stored scan), tsm (TradeSkillMaster, 9.5d), auctionator (for players without TSM), vendor (merchant captures).
-- Every entry carries its source and the time it was observed (`at`); for a tsm entry from the TSM addon that is
-- the moment TSM was asked, because TSM gives no time for its data. Where the addon has nothing for an item, the
-- tsm provider answers from TradeSkillMaster's public price file when one is loaded (PublicPrices.lua, 9.9): such
-- an entry says `tsm.from = "public"` and carries the file's own date. Entries from the file are never saved.
-- Providers run under pcall: one that raises contributes nothing.
-- A provider with `chunk` is asked that many items at a time, and the caller's checkpoint runs between the
-- batches, outside every pcall (9.6). TSM is asked one item at a time, so the checkpoint comes after every item
-- and a frame is never longer than the runner's slice plus one item. Other modules are reached at call time (2.1).

local SOURCE_ORDER = { scan = 1, tsm = 2, auctionator = 3, vendor = 4, synthetic = 5 }
local MAX_ITEMS = 2000 -- entries kept in a stored book (a realm book never grows without bound)
-- What a book that must be cut keeps longest: the player's own scan, then the merchant prices the player saw.
-- Prices collected from TSM and Auctionator go first: those addons can be asked again.
local KEEP_RANK = { scan = 3, vendor = 2 }
local LOGOUT_MS = 150 -- the time the logout collection may spend asking TSM and Auctionator
local LOGOUT_ITEMS = 300 -- the most items it asks when the game gives no usable clock
local CLOCK_STALL = 50 -- a clock whose reading did not go up across this many items is no clock
local EXPIRE = 30 * 86400 -- a collected entry older than this is removed at logout
local COLLECTED = { tsm = true, auctionator = true } -- the sources another addon is asked for

local function db()
	return ns.Init.db()
end

local function isEntry(e)
	return type(e) == "table" and ns.Util.isInteger(e.id) and e.id > 0 and SOURCE_ORDER[e.source] ~= nil
		and ns.Util.isInteger(e.unit) and e.unit > 0 and ns.Util.isInteger(e.at) and e.at >= 0
end

---------------------------------------------------------------------------------------------------
-- realm and faction

-- "<NormalizedRealm>-<FactionTag>", the realm and the faction group ("Alliance", "Horde", "Neutral"), or nil
-- when the realm cannot be read. The realm is the snapshot's (Snapshot.NO_REALM on Forever, which has none). The
-- faction group falls back to "Neutral".
function PriceSources.key()
	local S = ns.Safe
	local realm = ns.Snapshot.realm()
	if type(realm) ~= "string" or realm == "" then
		return nil
	end
	local faction = S.read("prices.faction", S.api(nil, "UnitFactionGroup"), "player")
	if type(faction) ~= "string" or faction == "" then
		faction = "Neutral"
	end
	return realm .. "-" .. faction, realm, faction
end

---------------------------------------------------------------------------------------------------
-- stored book (AzerothOracleDB.prices[key])

-- The stored book of `key` decoded and checked, or nil (missing, corrupt, wrong kind).
function PriceSources.stored(key)
	local text = key and db().prices[key]
	if type(text) ~= "string" then
		return nil
	end
	local kind, book = ns.Codec.decode(text, "prices")
	if kind ~= "prices" or type(book) ~= "table" then
		return nil
	end
	return book
end

-- Entries of `entries` as a price book v1 (sorted by id, then source; one per (id, source), the first wins).
local function makeBook(entries, now, realm, faction)
	local seen, list = {}, {}
	for _, e in ipairs(entries) do
		if isEntry(e) then
			local k = e.id .. "/" .. e.source
			if not seen[k] then
				seen[k] = true
				list[#list + 1] = e
			end
		end
	end
	table.sort(list, function(a, b)
		if a.id ~= b.id then
			return a.id < b.id
		end
		return SOURCE_ORDER[a.source] < SOURCE_ORDER[b.source]
	end)
	return { v = 1, at = now, realm = realm, faction = faction, items = ns.Json.array(list) }
end

local SHRINK_TRIES = 12 -- encodes tried while a book is over the codec's size limit

local function newestFirst(a, b)
	local ra, rb = KEEP_RANK[a.source] or 1, KEEP_RANK[b.source] or 1
	if ra ~= rb then
		return ra > rb
	end
	if a.at ~= b.at then
		return a.at > b.at
	end
	if a.id ~= b.id then
		return a.id < b.id
	end
	return SOURCE_ORDER[a.source] < SOURCE_ORDER[b.source]
end

-- `count` entries of `items` as a book: scan entries first, then vendor prices, then the rest, the newest first
-- within each, so that the cut takes the oldest collected tsm and auctionator entries before anything else.
local function keepNewest(items, count, at, realm, faction)
	table.sort(items, newestFirst)
	for i = #items, count + 1, -1 do
		items[i] = nil
	end
	return makeBook(items, at, realm, faction)
end

-- How many of `n` entries to keep after an encode refused with too_large: the share that fits, less 5 percent, from
-- the sizes in the codec's message ("payload is <size> bytes, the limit is <limit>"); 90 percent when it has none.
local function fitting(n, message)
	local size, limit = string.match(tostring(message), "payload is (%d+) bytes, the limit is (%d+)")
	local keep
	if size and tonumber(size) > 0 then
		keep = math.floor(n * tonumber(limit) / tonumber(size) * 0.95)
	else
		keep = math.floor(n * 0.9)
	end
	return math.max(1, math.min(n - 1, keep))
end

-- True for an entry that came from the public price file (9.9).
local function fromFile(e)
	return type(e) == "table" and type(e.tsm) == "table" and e.tsm.from == "public"
end

-- `entries` without those from the price file: the file is the helper's to hand out, and a stored book goes back
-- to the helper with every question.
local function storable(entries)
	local out = {}
	for _, e in ipairs(entries) do
		if not fromFile(e) then
			out[#out + 1] = e
		end
	end
	return out
end

-- Merges `entries` (newer (id, source) wins) over the stored book of `key` and saves it encoded. Entries from the
-- price file are left out. Returns true, or
-- false and a reason. At most MAX_ITEMS entries are kept, and fewer when the encoded book would pass the codec's
-- size limit (6): collected tsm and auctionator entries are dropped first, the oldest first, then vendor prices,
-- then scan entries, so a full book still takes new prices and keeps what the player read at the auction house.
-- `replace` = { source, ids?, before? }, or a list of such: the stored entries of that source for those items, and
-- the ones observed before the time `before`, are dropped before the merge.
function PriceSources.save(key, realm, faction, entries, now, replace)
	local old = PriceSources.stored(key)
	if old and type(replace) == "table" then
		local drop, before = {}, {}
		for _, r in ipairs(replace.source and { replace } or replace) do
			if type(r) == "table" and type(r.ids) == "table" then
				for _, id in ipairs(r.ids) do
					drop[tostring(r.source) .. "/" .. tostring(id)] = true
				end
			end
			if type(r) == "table" and type(r.before) == "number" then
				before[tostring(r.source)] = r.before
			end
		end
		local kept = {}
		for _, e in ipairs(old.items) do
			if not drop[e.source .. "/" .. e.id] and not (before[e.source] and e.at < before[e.source]) then
				kept[#kept + 1] = e
			end
		end
		old.items = kept
	end
	local fresh = makeBook(storable(entries), now, realm, faction)
	local merged = ns.Prices.mergeBooks(old, fresh)
	if type(merged) ~= "table" then
		return false, "nothing to save"
	end
	merged.realm, merged.faction = realm, faction
	if #merged.items > MAX_ITEMS then
		merged = keepNewest(merged.items, MAX_ITEMS, merged.at, realm, faction)
	end
	merged.items = ns.Json.array(merged.items)
	local text, err = ns.Codec.encode("prices", merged)
	local tries = 0
	while not text and type(err) == "table" and err.code == "too_large" and #merged.items > 1
		and tries < SHRINK_TRIES do
		tries = tries + 1
		merged = keepNewest(merged.items, fitting(#merged.items, err.message), merged.at, realm, faction)
		text, err = ns.Codec.encode("prices", merged)
	end
	if not text then
		return false, err and err.message or "encode failed"
	end
	db().prices[key] = text
	return true
end

-- The newest `count` entries of this realm's stored book, for a copied question (9.8): the helper reads the saved
-- book only after a reload or a logout, and this carries the session's scans to it. nil without a book.
function PriceSources.forAsk(count)
	local key, realm, faction = PriceSources.key()
	local book = PriceSources.stored(key)
	if type(book) ~= "table" or type(book.items) ~= "table" or #book.items == 0 then
		return nil
	end
	local items = {}
	for i, e in ipairs(book.items) do
		items[i] = e
	end
	return keepNewest(items, count, book.at, realm or book.realm, faction or book.faction)
end

---------------------------------------------------------------------------------------------------
-- providers

local function wanted(itemIds)
	local set = {}
	for _, id in ipairs(itemIds or {}) do
		if ns.Util.isInteger(id) then
			set[id] = true
		end
	end
	return set
end

local scan = {
	name = "scan",
	available = function()
		return PriceSources.key() ~= nil
	end,
	get = function(itemIds)
		local book = PriceSources.stored((PriceSources.key()))
		local out = {}
		if book then
			local want = wanted(itemIds)
			for _, e in ipairs(book.items) do
				if e.source == "scan" and want[e.id] then
					out[#out + 1] = ns.Util.copy(e)
				end
			end
		end
		return out
	end,
}

local auctionator = {
	name = "auctionator",
	chunk = 50,
	available = function()
		local a = ns.Adapters and ns.Adapters.Auctionator
		return type(a) == "table" and type(a.available) == "function" and a.available() == true
	end,
	get = function(itemIds, now)
		local out = {}
		local a = ns.Adapters.Auctionator
		for _, id in ipairs(itemIds or {}) do
			if ns.Util.isInteger(id) then
				local ok, entry = pcall(a.entry, id, now)
				if ok and entry then
					out[#out + 1] = entry
				end
			end
		end
		return out
	end,
}

-- The TSM addon's adapter when the addon can answer, else nil.
local function tsmAddon()
	local a = ns.Adapters and ns.Adapters.TSM
	return type(a) == "table" and type(a.available) == "function" and a.available() == true and a or nil
end

-- The price file's module when a file is loaded, else nil.
local function priceFile()
	local p = ns.PublicPrices
	return type(p) == "table" and type(p.available) == "function" and p.available() == true and p or nil
end

-- TradeSkillMaster: the TSM addon (Adapters/TSM.lua, 9.5d) and the public price file (PublicPrices.lua, 9.9). Of
-- the two the newer entry wins (5.3), as in the helper. The addon's entry is dated the moment it was asked, so
-- it stands unless the file is dated at or after that moment (a file may be dated up to a day ahead); the file's
-- entry then takes over the two values only the addon has. For an item the addon has nothing for, the file
-- answers. The buy path asks the addon one item string and at most three values per item; the detail values are
-- asked only for the items in opts.detail (the listing advice). opts.addonOnly leaves the file out (the logout
-- collection, which is saved).
local tsm = {
	name = "tsm",
	chunk = 1,
	available = function()
		return tsmAddon() ~= nil or priceFile() ~= nil
	end,
	get = function(itemIds, now, opts)
		local out = {}
		opts = type(opts) == "table" and opts or {}
		local okAddon, a = pcall(tsmAddon)
		a = okAddon and a or nil
		local p = not opts.addonOnly and priceFile() or nil
		local okAt, fileAt = pcall(function()
			return p and p.at() or nil
		end)
		fileAt = okAt and type(fileAt) == "number" and fileAt or nil
		local detail = opts.detail
		for _, id in ipairs(itemIds or {}) do
			if ns.Util.isInteger(id) then
				local wantDetail = detail and detail[id] or false
				local ok, entry = false, nil
				if a then
					ok, entry = pcall(wantDetail and a.detail or a.entry, id, now)
				end
				if not (ok and entry) and p then
					ok, entry = pcall(p.entry, id, wantDetail)
				elseif ok and entry and fileAt and type(entry.at) == "number" and fileAt >= entry.at then
					local okFile, newer = pcall(p.entry, id, wantDetail)
					if okFile and newer then
						if type(entry.tsm) == "table" then
							newer.tsm.avgSell, newer.tsm.num = entry.tsm.avgSell, entry.tsm.num
						end
						entry = newer
					end
				end
				if ok and entry then
					out[#out + 1] = entry
				end
			end
		end
		return out
	end,
}

-- Merchant captures (9.3): AzerothOracleDB.merchant[id] = { unit, at }.
local vendor = {
	name = "vendor",
	available = function()
		return next(db().merchant) ~= nil
	end,
	get = function(itemIds)
		local out = {}
		local merchant = db().merchant
		for _, id in ipairs(itemIds or {}) do
			local m = ns.Util.isInteger(id) and merchant[id]
			if type(m) == "table" and ns.Util.isInteger(m.unit) and m.unit > 0 and ns.Util.isInteger(m.at) then
				out[#out + 1] = { id = id, source = "vendor", unit = m.unit, at = m.at }
			end
		end
		return out
	end,
}

PriceSources.providers = { scan, tsm, auctionator, vendor }

-- Names of the providers that are available now, in order (for /oracle help and the specs).
function PriceSources.availableNames()
	local names = {}
	for _, p in ipairs(PriceSources.providers) do
		local ok, avail = pcall(p.available)
		if ok and avail == true then
			names[#names + 1] = p.name
		end
	end
	return names
end

-- Every provider's entries for itemIds, in provider order. A provider that raises is skipped. opts.only names the
-- one provider to ask; opts.detail lists the items whose TSM detail values are wanted; opts.checkpoint is called
-- after every batch of a provider, outside every pcall, so a runner may yield there.
local function gather(itemIds, now, opts)
	itemIds = itemIds or {}
	opts = type(opts) == "table" and opts or {}
	local checkpoint = type(opts.checkpoint) == "function" and opts.checkpoint or nil
	local forProvider = { detail = type(opts.detail) == "table" and wanted(opts.detail) or nil,
		addonOnly = opts.addonOnly == true }
	local n = #itemIds
	local all = {}
	for _, p in ipairs(PriceSources.providers) do
		local ok, avail = false, false
		if opts.only == nil or opts.only == p.name then
			ok, avail = pcall(p.available)
		end
		if ok and avail == true then
			local size = ns.Util.isInteger(p.chunk) and p.chunk >= 1 and p.chunk or math.max(1, n)
			local first = 1
			repeat
				local batch = itemIds
				if size < n then
					batch = {}
					for i = first, math.min(first + size - 1, n) do
						batch[#batch + 1] = itemIds[i]
					end
				end
				local ok2, entries = pcall(p.get, batch, now, forProvider)
				if ok2 and type(entries) == "table" then
					for _, e in ipairs(entries) do
						all[#all + 1] = e
					end
				end
				first = first + size
				if checkpoint then
					checkpoint()
				end
			until first > n
		end
	end
	return all
end

local REGION_BATCH = 50 -- region rows read between two checkpoints

-- What the price file adds to a collected book (5.3): `public`, the file its entries came from, when it has one;
-- and `region`, the region file's values for the detail items whose tsm entry is not from the file (an entry from
-- the file carries them itself). So an item the TSM addon priced, or one only the region file knows, still gets
-- its sale rate.
local function addFile(book, opts)
	if opts.only ~= nil and opts.only ~= "tsm" then
		return
	end
	local ok, p = pcall(priceFile)
	if not ok or not p then
		return
	end
	local covered = {}
	for _, e in ipairs(book.items) do
		if fromFile(e) then
			covered[e.id] = true
			book.public = book.public or p.info()
		end
	end
	if type(opts.detail) ~= "table" then
		return
	end
	local checkpoint = type(opts.checkpoint) == "function" and opts.checkpoint or nil
	local ids = {}
	for id in pairs(wanted(opts.detail)) do
		if not covered[id] then
			ids[#ids + 1] = id
		end
	end
	table.sort(ids)
	local rows = {}
	for i, id in ipairs(ids) do
		local ok2, row = pcall(p.regionRow, id)
		if ok2 and row then
			rows[#rows + 1] = row
		end
		if checkpoint and i % REGION_BATCH == 0 then
			checkpoint()
		end
	end
	if #rows > 0 then
		book.region = ns.Json.array(rows)
	end
end

-- collect(itemIds, now, opts?) -> price book v1 (5.3) with one entry per (id, source). opts as for gather.
function PriceSources.collect(itemIds, now, opts)
	opts = type(opts) == "table" and opts or {}
	local _, realm, faction = PriceSources.key()
	local book = makeBook(gather(itemIds, now, opts), now, realm, faction)
	addFile(book, opts)
	return book
end

-- True when a price of TradeSkillMaster can be had: from the TSM addon or from a loaded price file. The panel
-- shows the selling tiles then (8).
function PriceSources.hasTsmPrices()
	local ok, yes = pcall(tsm.available)
	return ok and yes == true
end

---------------------------------------------------------------------------------------------------
-- logout

-- Item ids that the planner prices for every profession the character has (Tools.priceItems), ascending.
function PriceSources.professionItems(data)
	local Tools = ns.Tools
	local snap = ns.Snapshot.build({ compact = true })
	local seen, ids = {}, {}
	if not (data and snap and snap.professions and Tools and type(Tools.priceItems) == "function") then
		return ids
	end
	for _, p in ipairs(snap.professions.list) do
		local ok, list = pcall(Tools.priceItems, data, "profession_plan", ns.Json.object({ profession = p.name }))
		if ok and type(list) == "table" then
			for _, id in ipairs(list) do
				if ns.Util.isInteger(id) and not seen[id] then
					seen[id] = true
					ids[#ids + 1] = id
				end
			end
		end
	end
	table.sort(ids)
	return ids
end

-- Item ids of the character's own auctions as last captured (the snapshot part `auctions`), ascending.
local function ownAuctionItems()
	local key = ns.Snapshot.key()
	local chars = key and ns.Snapshot.chars(key) or nil
	local ok, part = pcall(ns.Parts.auctions, chars)
	local seen, ids = {}, {}
	if ok and type(part) == "table" then
		for _, row in ipairs(part.items) do
			if not seen[row.id] then
				seen[row.id] = true
				ids[#ids + 1] = row.id
			end
		end
	end
	table.sort(ids)
	return ids
end

-- The provider of that name when it is available now, else nil.
local function usable(name)
	for _, p in ipairs(PriceSources.providers) do
		if p.name == name then
			local ok, avail = pcall(p.available)
			return ok and avail == true and p or nil
		end
	end
	return nil
end

-- The one entry a provider has for an item, or nil. A provider that raises has none.
local function ask(p, id, now, opts)
	local ok, entries = pcall(p.get, { id }, now, opts)
	local e = ok and type(entries) == "table" and entries[1] or nil
	return isEntry(e) and e or nil
end

-- The game's millisecond clock, or nil when it is missing, raises or gives no finite number.
local function clockMs()
	local f = ns.Safe.api(nil, "debugprofilestop")
	if not f then
		return nil
	end
	local ok, v = pcall(f)
	if ok and type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
		return v
	end
	return nil
end

-- The order in which the logout collection asks: the items without a saved collected price first (own auctions,
-- then profession items), then the ones that have one, the oldest first (own auctions, then profession items).
-- So every logout starts where the last one ran out of time, without a cursor to keep. `have[id]` is the time of
-- the newest saved tsm or auctionator entry of the item.
local function askOrder(own, others, have)
	local order = {}
	local function add(list, saved)
		local part = {}
		for _, id in ipairs(list) do
			if (have[id] ~= nil) == saved then
				part[#part + 1] = id
			end
		end
		table.sort(part, function(a, b)
			if saved and have[a] ~= have[b] then
				return have[a] < have[b]
			end
			return a < b
		end)
		for _, id in ipairs(part) do
			order[#order + 1] = id
		end
	end
	add(own, false)
	add(others, false)
	add(own, true)
	add(others, true)
	return order
end

-- PLAYER_LOGOUT (Init): the saved book keeps the scan entries and adds vendor and market entries for the items of
-- the character's own auctions and of every profession the character has. The auction items get TSM's detail
-- values, so the helper can give listing advice (11.10).
--
-- This runs in one go: at logout there is no next frame to yield to. So TSM and Auctionator are asked item by
-- item in the order of askOrder, for LOGOUT_MS at most; what was not asked keeps its stored entries. Without a
-- usable clock (none, or one whose reading does not go up across CLOCK_STALL items) the bound is LOGOUT_ITEMS
-- items instead. An item gets one collected market entry: TSM's when it is a lowest listing, else Auctionator's
-- listing, else TSM's average (the order of 11.1); an own auction whose TSM entry is an average gets Auctionator's
-- listing beside it, because the listing advice reads both. A stored tsm entry goes only when TSM answered for
-- the item just now, a stored auctionator entry only when TSM gave a lowest listing; neither goes because an
-- addon gave nothing. A collected entry older than EXPIRE goes whatever was asked. The price file is not asked:
-- its prices are the helper's own (12.9) and are never saved, and a file that is loaded says nothing about what
-- the TSM addon would answer. Returns whether a book was saved.
function PriceSources.onLogout()
	local key, realm, faction = PriceSources.key()
	if not key then
		return false
	end
	-- the profession items need the baked data; the player's own auctions do not
	local data = ns.DataLoader.peek()
	local now = time()
	local cutoff = now - EXPIRE
	local expiry = { { source = "tsm", before = cutoff }, { source = "auctionator", before = cutoff } }
	local book = PriceSources.stored(key)
	local have, stale = {}, false
	for _, e in ipairs(book and book.items or {}) do
		if COLLECTED[e.source] then
			if e.at < cutoff then
				stale = true
			elseif not have[e.id] or e.at > have[e.id] then
				have[e.id] = e.at
			end
		end
	end
	local own = ownAuctionItems()
	local ownSet = wanted(own)
	local others, ids, seen = {}, {}, {}
	for _, list in ipairs({ own, data and PriceSources.professionItems(data) or {} }) do
		for _, id in ipairs(list) do
			if ns.Util.isInteger(id) and not seen[id] then
				seen[id] = true
				ids[#ids + 1] = id
				if not ownSet[id] then
					others[#others + 1] = id
				end
			end
		end
	end
	if #ids == 0 then
		-- nothing to ask for; the old collected prices still go
		return stale and PriceSources.save(key, realm, faction, {}, now, expiry) or false
	end

	-- the addon's own prices are read from memory and are not on the budget
	local entries = gather(ids, now, { only = "scan" })
	for _, e in ipairs(gather(ids, now, { only = "vendor" })) do
		entries[#entries + 1] = e
	end

	-- only the TSM addon counts here, not the price file behind the same provider
	local okTsm, addon = pcall(tsmAddon)
	local tsmSource = okTsm and addon ~= nil and usable("tsm") or nil
	local auctionatorSource = usable("auctionator")
	local forTsm = { detail = ownSet, addonOnly = true }
	local answered, outranked = {}, {} -- ids TSM answered for; ids whose Auctionator entry gives way to TSM's
	local asked = 0
	if tsmSource or auctionatorSource then
		local start = clockMs()
		local noClock = start == nil
		local high, risenAt = start, 0 -- the highest reading, and how many items were asked when it was read
		for _, id in ipairs(askOrder(own, others, have)) do
			local reading = not noClock and clockMs() or nil
			if not noClock then
				if reading == nil then
					noClock = true
				elseif reading > high then
					high, risenAt = reading, asked
				elseif asked - risenAt >= CLOCK_STALL then
					noClock = true -- it stands still or runs backwards
				end
			end
			if noClock then
				if asked >= LOGOUT_ITEMS then
					break
				end
			elseif reading - start >= LOGOUT_MS then
				break
			end
			asked = asked + 1
			local t = tsmSource and ask(tsmSource, id, now, forTsm) or nil
			if t then
				answered[#answered + 1] = id
			end
			local listing = t ~= nil and t.basis == "min"
			local a = not listing and auctionatorSource and ask(auctionatorSource, id, now) or nil
			if a and a.at < cutoff then
				a = nil -- Auctionator's own price is older than what the book keeps
			end
			if listing then
				outranked[#outranked + 1] = id
			end
			if a then
				entries[#entries + 1] = a
			end
			if t and (not a or ownSet[id]) then
				entries[#entries + 1] = t
			end
		end
		local chars = ns.Snapshot.key() and ns.Snapshot.chars(ns.Snapshot.key(), true)
		if chars then
			chars.logoutPrices = { at = now, items = #ids, asked = asked, noClock = noClock or nil }
		end
	end
	return PriceSources.save(key, realm, faction, entries, now, {
		{ source = "tsm", ids = answered, before = cutoff },
		{ source = "auctionator", ids = outranked, before = cutoff },
	})
end
