local _, ns = ...
ns.Prices = ns.Prices or {}
local Prices = ns.Prices
local Util = ns.Util

-- Price lookups over a price book (contract 5.3) and the baked client prices (11.1).
-- Market sources in order of trust: the lowest listing first, then Auctionator's listing, then TradeSkillMaster's
-- averages (basis `recent` or `market`): an average is no listing, so it never outranks one. The lowest listing is
-- the addon's own scan (it has the order book) or TradeSkillMaster's lowest listing (basis `min`), by one rule that
-- Sell.values follows too (Prices.scanFirst): the newer wins, and a scan within Prices.SCAN_FRESH wins a tie, as
-- does a scan as new as TSM's entry. `synthetic` stands in for `scan` in fixtures.
-- Age counts before the source: a market price asked or read more than Prices.OLD ago ranks behind every price
-- that is not that old, and the order above holds among the old ones and among the others.
local LISTINGS = { "scan", "synthetic" }
Prices.OLD = 7 * 86400
-- A scan this young (seconds) counts as new as any TSM listing. TSM's own `at` is the moment it was asked, not the
-- age of its data (below), so a scan of the last hour is not passed over for an entry asked a minute later.
Prices.SCAN_FRESH = 3600
local MARKET_SOURCE = { scan = true, synthetic = true, tsm = true, auctionator = true }
-- What the Source cell of a card says for a TSM price that is an average.
local TSM_SOURCE = { recent = "TSM recent", market = "TSM market value" }
-- Source order of the price book schema, used to sort merged books.
local ORDER = { scan = 1, tsm = 2, auctionator = 3, vendor = 4, synthetic = 5 }

-- TSM gives no time for its data (11.1): a tsm entry's `at` is the moment TSM was asked, so its age says how long
-- ago that was and nothing about how old the price is. The cards say this instead of an age.
local TSM_AGE = "TSM's last update"
local TSM_ASKED_LATELY = 3600 -- asked within the hour: the plain text; older: the text says when it was asked

-- A `tsm` entry from one of TradeSkillMaster's public price files (`tsm.from == "public"`, 5.3) is another matter:
-- its `at` is the time the file gives for its data, so its age is a real age. Where ages are collected per source
-- such an entry goes under Prices.FILE, apart from the TSM addon's. A card that shows a figure from a file carries
-- Prices.CREDIT (TradeSkillMaster's terms ask for it) and names the file, because the game cannot check that the
-- file is the one for the player's realm.
-- The region file is a file of its own with a date of its own: its figures go under Prices.REGION. A card that
-- shows a figure of a file older than Prices.FILE_FRESH says so and how to get a newer one.
Prices.FILE = "tsm file"
Prices.REGION = "tsm region"
Prices.FILE_FRESH = 86400
Prices.CREDIT = "Pricing data from TradeSkillMaster (tradeskillmaster.com)"

local max = math.max

-- Prices.fromFile(entry) -> true when the entry is a `tsm` entry from a public price file.
function Prices.fromFile(entry)
	return type(entry) == "table" and entry.source == "tsm" and type(entry.tsm) == "table"
		and entry.tsm.from == "public"
end

-- The key an entry's age is collected under: its source, or Prices.FILE for an entry from a price file.
function Prices.sourceKey(entry)
	if Prices.fromFile(entry) then
		return Prices.FILE
	end
	return type(entry) == "table" and entry.source or nil
end

-- Books that handed out a figure from a price file since Prices.resetUse (weak: a book is not kept alive), each
-- with the oldest date of the realm file's entries (`realm`) and of the region file's figures (`region`) among
-- them.
local fileUse = setmetatable({}, { __mode = "k" })

local function used(book, kind, at)
	local use = fileUse[book]
	if not use then
		use = {}
		fileUse[book] = use
	end
	if type(at) == "number" and (not use[kind] or at < use[kind]) then
		use[kind] = at
	end
end

local function markFile(book, entry)
	if type(book) == "table" and Prices.fromFile(entry) then
		used(book, "realm", entry.at)
	end
end

-- Prices.regionUsed(book, at): a figure of the region file dated `at` went into an answer. The listing advice
-- says so for the figures it shows; reading a region row alone is not showing one.
function Prices.regionUsed(book, at)
	if type(book) == "table" then
		used(book, "region", at)
	end
end

local function validEntry(e)
	return type(e) == "table" and type(e.id) == "number" and type(e.source) == "string" and type(e.unit) == "number"
		and e.unit >= 1
end

-- id -> { [source] = entry } for one book. Cached per items array (weak), rebuilt when its length changes.
local cache = setmetatable({}, { __mode = "k" })

local function index(book)
	local items = type(book) == "table" and book.items
	if type(items) ~= "table" then
		return nil
	end
	local hit = cache[items]
	if hit and hit.n == #items then
		return hit.map
	end
	local map = {}
	for i = 1, #items do
		local e = items[i]
		if validEntry(e) then
			local per = map[e.id]
			if not per then
				per = {}
				map[e.id] = per
			end
			per[e.source] = e
		end
	end
	cache[items] = { n = #items, map = map }
	return map
end

-- The client table price of an item a vendor sells, or nil. Items with no buy price (fallback records, `fb`) have
-- no price: zero means unknown, never free.
local function clientVendor(data, id)
	if type(data) ~= "table" or type(data.vendorSold) ~= "table" or not data.vendorSold[id] then
		return nil
	end
	local item = type(data.items) == "table" and data.items[id]
	if type(item) ~= "table" or type(item.buy) ~= "number" or item.buy <= 0 then
		return nil
	end
	local vs = type(item.vs) == "number" and item.vs or 1
	return {
		id = id,
		source = "vendor",
		unit = Util.round(item.buy / max(1, vs)),
		at = type(data.meta) == "table" and data.meta.bakedAt or nil,
		note = "client price, vendor not confirmed",
		client = true,
	}
end

-- Whether a market entry was asked or read more than Prices.OLD ago: by its `age` when it carries one (an entry
-- from Prices.best), else by `at` against `now`. A vendor's price does not move with the market and is never old.
function Prices.isOld(entry, now)
	if type(entry) ~= "table" or not MARKET_SOURCE[entry.source] or entry.client then
		return false
	end
	local age = entry.age
	if type(age) ~= "number" and type(now) == "number" and type(entry.at) == "number" then
		age = now - entry.at
	end
	return type(age) == "number" and age > Prices.OLD
end

-- Prices.scanFirst(scan, listing, now) -> true when the scan entry is the lowest listing before TSM's lowest
-- listing `listing`: always without `listing`, never without `scan`. Else when the scan is no older than
-- Prices.SCAN_FRESH, or no older than the listing; and when either has no `at`, as before any dates were kept.
function Prices.scanFirst(scan, listing, now)
	if type(listing) ~= "table" then
		return true
	elseif type(scan) ~= "table" then
		return false
	end
	if type(scan.at) ~= "number" or type(listing.at) ~= "number" then
		return true
	end
	if type(now) == "number" and now - scan.at <= Prices.SCAN_FRESH then
		return true
	end
	return scan.at >= listing.at
end

-- The market entry and the vendor entry of an item, each or nil. Shared with the book (not copies). Marks
-- nothing: the caller that hands an entry out does (Prices.noteUse), so a price file is credited only when its
-- entry is the one shown.
local function pick(book, data, id, now)
	local per
	local map = index(book)
	if map then
		per = map[id]
	end
	local market
	if per then
		local tsm = per.tsm
		local listing = tsm and tsm.basis == "min" and tsm or nil
		local order
		if Prices.scanFirst(per[LISTINGS[1]] or per[LISTINGS[2]], listing, now) then
			order = { per[LISTINGS[1]], per[LISTINGS[2]], listing, per.auctionator, not listing and tsm or nil }
		else
			order = { listing, per[LISTINGS[1]], per[LISTINGS[2]], per.auctionator }
		end
		for i = 1, 5 do
			local e = order[i]
			if e and not market then
				market = e -- the first by source, unless a later one is not old
			end
			if e and not Prices.isOld(e, now) then
				market = e
				break
			end
		end
	end
	return market, per and per.vendor or clientVendor(data, id)
end

-- Prices.noteUse(book, entry): the entry goes into an answer. When it is from a price file the card gets the
-- credit line and, for an old file, the warning (Prices.addCredit).
function Prices.noteUse(book, entry)
	markFile(book, entry)
end

-- Whether an entry is a TSM average (a recent or market value) and no listing.
function Prices.isAverage(entry)
	return type(entry) == "table" and entry.source == "tsm" and entry.basis ~= "min"
end

-- Source cell of a card: the entry's source, and for a TSM average what kind of average it is.
function Prices.sourceText(entry)
	if type(entry) ~= "table" or type(entry.source) ~= "string" then
		return "-"
	end
	if Prices.isAverage(entry) then
		return TSM_SOURCE[entry.basis] or TSM_SOURCE.market
	end
	return entry.source
end

-- The warning of a card built on `count` prices that are old (Prices.isOld), or nil for none.
function Prices.oldWarning(count)
	if type(count) ~= "number" or count < 1 then
		return nil
	end
	local days = Prices.OLD / 86400
	if count == 1 then
		return string.format("1 price is more than %d days old.", days)
	end
	return string.format("%d prices are more than %d days old.", count, days)
end

-- The warning of a card that used `count` TSM averages, or nil for none.
function Prices.averagesWarning(count)
	if type(count) ~= "number" or count < 1 then
		return nil
	end
	if count == 1 then
		return "1 price is a TSM average, not a listing."
	end
	return string.format("%d prices are TSM averages, not listings.", count)
end

-- Prices.entries(book, id) -> { [source] = entry } | nil: every entry the book holds for an item. Shared with the
-- book (not copies); for callers that need one source's own values, as the listing advice does.
function Prices.entries(book, id)
	local map = index(book)
	local per = map and map[id] or nil
	if per then
		markFile(book, per.tsm)
	end
	return per
end

-- id -> row for the `region` rows of a book (5.3): the region's figures for items without a `tsm` entry from a
-- file. Cached per array (weak), like the index of the entries.
local regionCache = setmetatable({}, { __mode = "k" })

-- Prices.regionRow(book, id) -> { id, at, regionMarket?, regionHistorical?, regionSale?, saleRate?, soldPerDay? }
-- | nil. Shared with the book (not a copy).
function Prices.regionRow(book, id)
	local rows = type(book) == "table" and book.region
	if type(rows) ~= "table" then
		return nil
	end
	local hit = regionCache[rows]
	if not (hit and hit.n == #rows) then
		local map = {}
		for i = 1, #rows do
			local r = rows[i]
			if type(r) == "table" and Util.isInteger(r.id) then
				map[r.id] = r
			end
		end
		hit = { n = #rows, map = map }
		regionCache[rows] = hit
	end
	local row = hit.map[id]
	if row then
		used(book, "region", nil) -- the credit line; the row's date counts once a figure of it is shown
	end
	return row
end

-- Prices.fileLabel(book) -> "eu, normal, Horde" | nil: the realm file the book's public prices are from.
function Prices.fileLabel(book)
	local p = type(book) == "table" and book.public
	if type(p) ~= "table" or type(p.region) ~= "string" or type(p.realm) ~= "string" or type(p.faction) ~= "string" then
		return nil
	end
	return p.region .. ", " .. p.realm .. ", " .. p.faction
end

-- The credit line as a card source, with the file's name when the book gives it.
function Prices.creditSource(book)
	local label = Prices.fileLabel(book)
	return { name = Prices.CREDIT, note = label and "Price file: " .. label or nil }
end

-- Prices.resetUse(book) before a tool runs, Prices.fileUsed(book) after it: whether a figure from a price file
-- was handed out in between. Prices.addCredit(book, card, now) then adds the credit source, once, and with `now`
-- the warnings of Prices.fileWarnings. Registry.run does this for every tool, so no card shows a file's figure
-- without the line, or an old one without the warning.
function Prices.resetUse(book)
	if type(book) == "table" then
		fileUse[book] = nil
	end
end

function Prices.fileUsed(book)
	return type(book) == "table" and fileUse[book] ~= nil
end

-- Prices.fileWarnings(book, now) -> the warnings for the figures of a price file handed out since
-- Prices.resetUse that are older than Prices.FILE_FRESH: one for the realm file's prices, one for the region
-- file's figures. Each gives the age and says what updates the file. Empty for none.
function Prices.fileWarnings(book, now)
	local out = {}
	local use = type(book) == "table" and fileUse[book] or nil
	if not use or type(now) ~= "number" then
		return out
	end
	local function add(at, what)
		if type(at) == "number" and now - at > Prices.FILE_FRESH then
			out[#out + 1] = "The " .. what .. " of TradeSkillMaster's price file are " .. Util.age(now - at)
				.. " old: start the helper to update them."
		end
	end
	add(use.realm, "prices")
	add(use.region, "region figures")
	return out
end

function Prices.addCredit(book, card, now)
	if not Prices.fileUsed(book) or type(card) ~= "table" or type(card.sources) ~= "table" then
		return
	end
	if type(card.warnings) == "table" then
		for _, text in ipairs(Prices.fileWarnings(book, now)) do
			local there = false
			for i = 1, #card.warnings do
				there = there or card.warnings[i] == text
			end
			if not there then
				card.warnings[#card.warnings + 1] = text
			end
		end
	end
	for i = 1, #card.sources do
		if type(card.sources[i]) == "table" and card.sources[i].name == Prices.CREDIT then
			return
		end
	end
	card.sources[#card.sources + 1] = Prices.creditSource(book)
end

-- Raw pick: entry, or nil. The entry is shared with the book (not a copy). A market entry handed out is marked.
local function choose(book, data, id, now)
	local market, vendor = pick(book, data, id, now)
	if market and vendor and vendor.unit <= market.unit then
		return vendor
	end
	if market then
		markFile(book, market)
		return market
	end
	return vendor
end

local function stamp(entry, now)
	local out = {}
	for k, v in pairs(entry) do
		out[k] = v
	end
	if type(now) == "number" and type(entry.at) == "number" then
		out.age = now - entry.at
	end
	return out
end

-- Prices.best(book, data, id, now) -> entry | nil (a copy carrying `age`; client prices carry `client = true`).
function Prices.best(book, data, id, now)
	local e = choose(book, data, id, now)
	if not e then
		return nil
	end
	return stamp(e, now)
end

-- Prices.market(book, id, now) -> entry | nil: the market price alone, by the order of sources and the age rule
-- of Prices.best, whatever a vendor asks (a copy carrying `age`). For a caller that weighs a vendor price against
-- it, as 11.11 does; that caller calls Prices.noteUse when it uses the entry, since weighing is not showing.
function Prices.market(book, id, now)
	local e = pick(book, nil, id, now)
	return e and stamp(e, now) or nil
end

-- Prices.table(book, data, ids, now) -> { [id] = unit }; ids without a price are absent.
function Prices.table(book, data, ids, now)
	local out = {}
	for i = 1, #(ids or {}) do
		local id = ids[i]
		local e = choose(book, data, id, now)
		if e then
			out[id] = e.unit
		end
	end
	return out
end

function Prices.vendorValue(data, id)
	local item = type(data) == "table" and type(data.items) == "table" and data.items[id]
	if type(item) == "table" and type(item.sell) == "number" then
		return item.sell
	end
	return 0
end

-- "ok" | "thin" | "unknown": unknown without qty; thin when more is needed than is listed.
function Prices.supply(entry, need)
	if type(entry) ~= "table" or type(entry.qty) ~= "number" then
		return "unknown"
	end
	if type(need) == "number" and need > entry.qty then
		return "thin"
	end
	return "ok"
end

-- Prices.walk(book, data, id, need, now) -> { cost, base, short } | nil: what `need` units cost when the item's order
-- book is bought row by row from the cheapest, against `base`, the same quantity at the unit price. A vendor that
-- sells the item has no limit, so the walk never climbs past the vendor's price. A scan keeps 50 price levels;
-- what they do not cover is priced at the last level and `short` is true: the real cost is then at least `cost`.
-- nil when the market entry has no usable order book, or when the vendor is no dearer than the market (the vendor
-- price is then the one used). `now` as for Prices.best, so that the walk is of the entry the plan is priced by.
function Prices.walk(book, data, id, need, now)
	if type(need) ~= "number" or need ~= need or need <= 0 or need == math.huge then
		return nil
	end
	local market, vendor = pick(book, data, id, now)
	if not market or type(market.book) ~= "table" then
		return nil
	end
	if vendor and vendor.unit <= market.unit then
		return nil
	end
	markFile(book, market)
	local cap = vendor and vendor.unit
	local left, cost, last = need, 0, nil
	for i = 1, #market.book do
		local row = market.book[i]
		if type(row) == "table" and type(row.unit) == "number" and type(row.qty) == "number" and row.unit >= 1
			and row.qty > 0 then
			if cap and row.unit >= cap then
				break
			end
			last = row.unit
			local take = row.qty < left and row.qty or left
			cost = cost + take * row.unit
			left = left - take
			if left <= 0 then
				break
			end
		end
	end
	if not last then
		return nil
	end
	local short = false
	if left > 0 then
		if cap then
			cost = cost + left * cap
		else
			cost = cost + left * last
			short = true
		end
	end
	return { cost = cost, base = market.unit * need, short = short }
end

-- What a card says for the age of a TSM price asked `age` seconds ago: never a plain age, because the age of
-- TSM's own data is not known.
function Prices.tsmAge(age)
	if type(age) == "number" and age > TSM_ASKED_LATELY then
		return TSM_AGE .. ", asked " .. Util.age(age) .. " ago"
	end
	return TSM_AGE
end

-- Age cell of a card: a client-table price reads "client data <build>", a price of the TSM addon "TSM's last
-- update", others (a price from one of TSM's price files too) the age of the observation.
function Prices.ageText(entry, data)
	if type(entry) ~= "table" then
		return "-"
	end
	if entry.client then
		local build = type(data) == "table" and type(data.meta) == "table" and data.meta.build
		return "client data " .. (build or "?")
	end
	if entry.source == "tsm" and not Prices.fromFile(entry) then
		return Prices.tsmAge(entry.age)
	end
	if type(entry.age) ~= "number" then
		return "unknown"
	end
	return Util.age(entry.age)
end

-- The card source of the prices taken from `source` (a key of Prices.sourceKey, or Prices.REGION; `age`: the
-- oldest observation used, in seconds). The TSM addon's source carries a note in place of an age, so it is never
-- shown as fresh. A price file has a real age and is named after `book.public` when the book is given.
function Prices.cardSource(label, source, age, book)
	if source == "tsm" then
		return { name = label .. source, note = Prices.tsmAge(age) }
	end
	local name = source
	if source == Prices.FILE then
		local file = Prices.fileLabel(book)
		name = "TSM price file" .. (file and " (" .. file .. ")" or "")
	elseif source == Prices.REGION then
		local p = type(book) == "table" and type(book.public) == "table" and book.public or {}
		name = "TSM region file" .. (type(p.region) == "string" and " (" .. p.region .. ")" or "")
	end
	return { name = label .. name, age = max(0, math.floor(type(age) == "number" and age or 0)) }
end

-- Union by (id, source); the newer `at` wins, b on a tie. Sorted by id, then by the schema's source order.
function Prices.mergeBooks(a, b)
	if type(a) ~= "table" and type(b) ~= "table" then
		return nil
	end
	a = type(a) == "table" and a or { items = {} }
	b = type(b) == "table" and b or { items = {} }
	local byKey, list = {}, {}
	local function add(book)
		local items = type(book.items) == "table" and book.items or {}
		for i = 1, #items do
			local e = items[i]
			if validEntry(e) then
				local key = e.id .. "/" .. e.source
				local old = byKey[key]
				if not old then
					list[#list + 1] = key
					byKey[key] = e
				elseif (e.at or 0) >= (old.at or 0) then
					byKey[key] = e
				end
			end
		end
	end
	add(a)
	add(b)
	local items = {}
	for i = 1, #list do
		items[i] = Util.copy(byKey[list[i]])
	end
	table.sort(items, function(x, y)
		if x.id ~= y.id then
			return x.id < y.id
		end
		return (ORDER[x.source] or 99) < (ORDER[y.source] or 99)
	end)
	return {
		v = 1,
		at = max(a.at or 0, b.at or 0),
		realm = a.realm or b.realm,
		faction = a.faction or b.faction,
		items = items,
	}
end
