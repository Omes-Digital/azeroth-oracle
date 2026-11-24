local _, ns = ...
ns.Scan = ns.Scan or {}
local Scan = ns.Scan

-- Our own auction scan of a given item list (contract 9.4). Read-only: it calls MakeItemKey, GetItemKeyInfo,
-- SearchForItemKeys, RequestMoreBrowseResults, SendSearchQuery and the browse- and search-result getters of
-- C_AuctionHouse (Has*Results included) and nothing else (no ReplicateItems, no SendBrowseQuery, no buy, bid, post or
-- cancel). It starts only from a click or /oracle scan (Scan.start is reached from nothing else), out of combat, with
-- the auction house open, in two passes:
--
--   1. browse: one SearchForItemKeys for the whole list (and RequestMoreBrowseResults while the rows are not all
--      there) gives every listed item's lowest price and total quantity, the way Auctionator's own scan gets a whole
--      page of items per query. An item without a row has no listings and is not searched again.
--   2. detail, one item at a time, only where the browse row is not enough: commodities (their 50 price levels feed a
--      plan's "Price impact" line) and items where one of the lowest listings may be the player's own:
--
--        resolve -> wait_throttle -> query -> read -> (next item | done)
--
-- When the browse pass gets no answer (a client without SearchForItemKeys, or no results event in BROWSE_TIMEOUT),
-- every item goes through the detail pass as before.
--
-- A scan never busy-waits: every wait is a C_Timer.After or an event. SendSearchQuery is limited by the client
-- (100 per minute, doc text of C_AuctionHouse.SendSearchQuery); we keep to 90 sends in any 60 seconds and also wait
-- for IsThrottledMessageSystemReady / AUCTION_HOUSE_THROTTLED_SYSTEM_READY, which is the client's own pacing. (40 a
-- minute made an 80-item list take over two minutes where Auctionator took seconds.) It aborts on combat, on the auction
-- house closing and on a second /oracle scan; what was read until then is kept and marked as a partial result.
--
-- Prices are stored in the price book (5.3) of AzerothOracleDB.prices[<Realm>-<Faction>]: per item the lowest unit
-- price, the units listed (`qty`) and, for commodities, up to 50 price levels (`book`) by unit price ascending.
--
-- Unverified until tried in the real client: whether the client accepts SendSearchQuery from a timer or event
-- handler without a fresh hardware event (no doc field says so either way), and which Forever items are
-- commodities (we ask GetItemKeyInfo(...).isCommodity per item and handle both result paths).

local MAX_IDS = 80
local MAX_ROWS = 50 -- price levels of a commodity book (5.3)
local ITEM_ROWS = 100 -- listings read for a single-item auction
local SEND_LIMIT = 90 -- sends per SEND_WINDOW seconds, under the documented 100 per minute
local SEND_WINDOW = 60
Scan.SEND_LIMIT = SEND_LIMIT
local RESOLVE_TIMEOUT = 2
local QUERY_TIMEOUT = 3
local RECHECK = 1 -- a quiet re-check while the throttle is not ready (its event normally comes first)
local BROWSE_TIMEOUT = 5 -- seconds without a browse results event before the detail pass takes every item
local MAX_PAGES = 10 -- RequestMoreBrowseResults calls in one browse pass
local MAX_LISTED = 10 -- names in a summary line

local EVENTS = {
	"AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "ITEM_KEY_ITEM_INFO_RECEIVED", "COMMODITY_SEARCH_RESULTS_UPDATED",
	"ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
	"AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
}
Scan.EVENTS = EVENTS

local REASONS = {
	combat = "combat started",
	closed = "the auction house closed",
	again = "you scanned again",
	unavailable = "the auction house could not be read",
}

local run -- the scan in flight
-- GetTime() of every SendSearchQuery in the last SEND_WINDOW seconds. Kept for the session, not per scan: the client
-- limit counts every send, so a stopped and restarted scan must not start a fresh budget.
local sends = {}
local ahOpen = false
local frame
Scan.last = nil -- the result of the last scan: { found, noResult, unresolved, total, reason, partial }

local function S()
	return ns.Safe
end

local function isInt(v)
	return type(v) == "number" and v == math.floor(v)
end

local function ahShown()
	if ahOpen then
		return true
	end
	local frameRef = S().global("AuctionHouseFrame")
	if type(frameRef) ~= "table" or type(frameRef.IsShown) ~= "function" then
		return false
	end
	local ok, shown = pcall(frameRef.IsShown, frameRef)
	return ok and shown == true
end

---------------------------------------------------------------------------------------------------
-- progress and timers

local function progress(r)
	local window = ns.UI and ns.UI.Window
	if window and type(window.setProgress) == "function" then
		local text, done, total
		if r and r.state == "browse" then
			text, done, total = "Scanning " .. #r.all .. " items", 0, #r.all
		elseif r and r.base > 0 then
			text, done, total = "Price levels " .. r.idx .. "/" .. #r.ids, r.idx, #r.ids
		elseif r then
			text, done, total = "Scanning " .. r.idx .. "/" .. #r.ids, r.idx, #r.ids
		end
		window.setProgress(text, done, total)
	end
end

-- Runs fn(r) after `seconds` unless the scan moved on (every state change bumps the token) or ended.
local function arm(r, seconds, fn)
	r.token = r.token + 1
	local token = r.token
	C_Timer.After(seconds, function()
		if run == r and r.token == token then
			fn(r)
		end
	end)
end

local function bump(r)
	r.token = r.token + 1
end

---------------------------------------------------------------------------------------------------
-- the summary

local function itemName(id)
	local data = ns.DataLoader.peek()
	local item = data and type(data.items) == "table" and data.items[id]
	if type(item) == "table" and type(item.n) == "string" then
		return item.n .. " (" .. id .. ")"
	end
	return "item " .. id
end

local function listed(ids)
	local parts = {}
	for i = 1, math.min(#ids, MAX_LISTED) do
		parts[i] = itemName(ids[i])
	end
	local text = table.concat(parts, ", ")
	if #ids > MAX_LISTED then
		text = text .. " and " .. (#ids - MAX_LISTED) .. " more"
	end
	return text
end

local function summaryCard(r, reason, saved, saveError)
	local found, none, unresolved = #r.entries, #r.noResult, #r.unresolved
	local done = r.done
	local total = #r.all
	local partial = reason ~= nil
	local title = partial and "Auction scan stopped" or "Auction scan finished"
	local lines = { "Priced " .. found .. " of " .. total .. " items." }
	if none > 0 then
		lines[#lines + 1] = "No listings: " .. listed(r.noResult) .. "."
	end
	if unresolved > 0 then
		lines[#lines + 1] = "Not recognised by the auction house: " .. listed(r.unresolved) .. "."
	end
	if r.leftOut > 0 then
		lines[#lines + 1] = r.leftOut .. " more items were left out; click Scan prices again to continue with them."
	end
	if found > 0 and saved then
		lines[#lines + 1] = "The prices are saved with the time of this scan."
	end
	local card = ns.Cards.new({ now = time() }, "price", title)
	card.sections[1] = { heading = "Result", lines = ns.Json.array(lines) }
	card.sources[1] = { name = "Auction house scan", note = "Lowest listed unit prices" }
	if partial then
		card.warnings[#card.warnings + 1] = "Partial result: the scan stopped after " .. done .. " of " .. total
			.. " items (" .. (REASONS[reason] or reason) .. ")."
	end
	if saveError then
		card.warnings[#card.warnings + 1] = "The prices could not be saved: " .. ns.Util.utf8Cut(tostring(saveError), 120)
	end
	return card
end

local function finish(r, reason)
	run = nil
	r.token = r.token + 1
	progress(nil)
	local now = time()
	local saved, saveError = false, nil
	if #r.entries > 0 then
		saved, saveError = ns.PriceSources.save(r.realmKey, r.realm, r.faction, r.entries, now)
	end
	Scan.last = {
		found = #r.entries, noResult = r.noResult, unresolved = r.unresolved, total = #r.all, done = r.done,
		browsed = r.base,
		reason = reason, partial = reason ~= nil, saved = saved,
	}
	ns.UI.Window.addCard(summaryCard(r, reason, saved, saveError), { show = reason ~= "combat" })
	if reason == "combat" then
		S().say("scan stopped, combat started.")
	end
end

---------------------------------------------------------------------------------------------------
-- reading results (9.4 read)

local function round(v)
	return ns.Util.round(v)
end

local function field(info, key)
	return S().field("scan.result", info, key)
end

-- Commodity book: rows 1..min(50, n) of GetCommoditySearchResultInfo; unit = unitPrice, qty = quantity minus our
-- own units. Returns the price book entry or nil.
local function readCommodity(id)
	local getNum = S().api("C_AuctionHouse", "GetNumCommoditySearchResults")
	local getRow = S().api("C_AuctionHouse", "GetCommoditySearchResultInfo")
	local getQty = S().api("C_AuctionHouse", "GetCommoditySearchResultsQuantity")
	local n = S().read("scan.count", getNum, id)
	if not isInt(n) or n < 1 then
		return nil
	end
	local rows = {}
	for i = 1, math.min(MAX_ROWS, n) do
		local info = S().read("scan.row", getRow, id, i)
		local unit, quantity, own = field(info, "unitPrice"), field(info, "quantity"), field(info, "numOwnerItems")
		if type(own) ~= "number" then
			own = 0
		end
		if type(unit) == "number" and unit >= 1 and type(quantity) == "number" and quantity - own >= 1 then
			rows[#rows + 1] = { unit = round(unit), qty = round(quantity - own), order = i }
		end
	end
	if #rows == 0 then
		return nil
	end
	table.sort(rows, function(a, b)
		if a.unit ~= b.unit then
			return a.unit < b.unit
		end
		return a.order < b.order
	end)
	local book, sum = ns.Json.array({}), 0
	for i, row in ipairs(rows) do
		book[i] = { unit = row.unit, qty = row.qty }
		sum = sum + row.qty
	end
	local total = S().read("scan.total", getQty, id)
	if type(total) ~= "number" or total < sum then
		total = sum
	end
	return { id = id, source = "scan", unit = book[1].unit, at = time(), qty = round(total), book = book }
end

-- Single-item auctions: the cheapest buyout per unit over the listings (buyoutAmount / quantity); listings of ours
-- and bid-only listings are skipped. No `book`.
local function readItem(r, id)
	local key = r.key
	local getNum = S().api("C_AuctionHouse", "GetNumItemSearchResults")
	local getRow = S().api("C_AuctionHouse", "GetItemSearchResultInfo")
	local getQty = S().api("C_AuctionHouse", "GetItemSearchResultsQuantity")
	local n = S().read("scan.count", getNum, key)
	if not isInt(n) or n < 1 then
		return nil
	end
	local best, sum = nil, 0
	for i = 1, math.min(ITEM_ROWS, n) do
		local info = S().read("scan.row", getRow, key, i)
		local buyout, quantity, own = field(info, "buyoutAmount"), field(info, "quantity"), field(info, "containsOwnerItem")
		if own ~= true and type(buyout) == "number" and buyout >= 1 and type(quantity) == "number" and quantity >= 1 then
			local unit = round(buyout / quantity)
			if unit >= 1 and (not best or unit < best) then
				best = unit
			end
			sum = sum + quantity
		end
	end
	if not best then
		return nil
	end
	local total = S().read("scan.total", getQty, key)
	if type(total) ~= "number" or total < sum then
		total = sum
	end
	return { id = id, source = "scan", unit = best, at = time(), qty = round(total) }
end

---------------------------------------------------------------------------------------------------
-- the state machine

local resolve, waitThrottle

local function advance(r)
	r.done = r.base + r.idx
	r.idx = r.idx + 1
	r.retried = false
	if r.idx > #r.ids then
		r.idx = #r.ids
		return finish(r, nil)
	end
	return resolve(r)
end

-- An item of the detail pass that the browse pass already priced keeps that price when its own search fails, and
-- has it replaced when the search reads one.
local function keepOrNone(r, id, entry)
	local slot = r.slot[id]
	if entry and slot then
		r.entries[slot] = entry
	elseif entry then
		r.entries[#r.entries + 1] = entry
	elseif not slot then
		r.noResult[#r.noResult + 1] = id
	end
end

-- false (after stopping the scan) when combat started or the auction house is not open.
local function guard()
	if not S().outOfCombat() then
		Scan.abort("combat")
		return false
	end
	if not ahShown() then
		Scan.abort("closed")
		return false
	end
	return true
end

-- true while the results of the current search have not arrived: HasSearchResults is false, or HasFull*SearchResults
-- is false with no row loaded yet (the client fires the results event before the rows come; Blizzard's lists show
-- "results pending" then, and Auctionator searches again). A missing function or a secret answer counts as arrived,
-- so a client without these functions reads at the first event.
local function resultsPending(r, id)
	local has = S().read("scan.ready", S().api("C_AuctionHouse", "HasSearchResults"), r.key)
	if has == false then
		return true
	end
	local full, n
	if r.commodity then
		full = S().read("scan.ready", S().api("C_AuctionHouse", "HasFullCommoditySearchResults"), id)
		n = S().read("scan.count", S().api("C_AuctionHouse", "GetNumCommoditySearchResults"), id)
	else
		full = S().read("scan.ready", S().api("C_AuctionHouse", "HasFullItemSearchResults"), r.key)
		n = S().read("scan.count", S().api("C_AuctionHouse", "GetNumItemSearchResults"), r.key)
	end
	return full == false and n == 0
end

local function readResult(r)
	local id = r.ids[r.idx]
	bump(r)
	r.state = "read"
	local ok, entry = pcall(function()
		if r.commodity then
			return readCommodity(id)
		end
		return readItem(r, id)
	end)
	keepOrNone(r, id, ok and entry or nil)
	return advance(r)
end

local function onQueryTimeout(r)
	-- one retry, but not for an item the browse pass already priced: its price is kept instead
	if not r.retried and not r.slot[r.ids[r.idx]] then
		r.retried = true
		return waitThrottle(r)
	end
	keepOrNone(r, r.ids[r.idx], nil)
	return advance(r)
end

-- The sorts of a search. Commodity results come cheapest first with none, as Blizzard's commodity buy flow sends
-- them ({}). Single-item results come in pages and only the first page is read (no RequestMore...), so they ask for
-- the cheapest buyout first, as Blizzard's item contexts do: { { sortOrder = Enum.AuctionHouseSortOrder.Buyout,
-- reverseSort = false } }. A client without that enum value gets {} as before.
local function sortsFor(r)
	if r.commodity then
		return {}
	end
	local orders = S().field("scan.sort", S().global("Enum"), "AuctionHouseSortOrder")
	local buyout = S().field("scan.sort", orders, "Buyout")
	if not isInt(buyout) then
		return {}
	end
	return { { sortOrder = buyout, reverseSort = false } }
end

-- Drops the sends that left the window.
local function pruneSends(now)
	while sends[1] and now - sends[1] >= SEND_WINDOW do
		table.remove(sends, 1)
	end
end

local function sendQuery(r)
	if not guard() then
		return
	end
	bump(r)
	r.state = "query"
	local send = S().api("C_AuctionHouse", "SendSearchQuery")
	sends[#sends + 1] = GetTime()
	-- separateOwnerItems = false: our own listings are counted out of the rows instead
	local ok = send and pcall(send, r.key, sortsFor(r), false)
	if not ok then
		return onQueryTimeout(r)
	end
	arm(r, QUERY_TIMEOUT, onQueryTimeout)
end

waitThrottle = function(r)
	if not guard() then
		return
	end
	bump(r)
	r.state = "wait_throttle"
	local now = GetTime()
	pruneSends(now)
	if #sends >= SEND_LIMIT then
		return arm(r, math.max(0.05, sends[1] + SEND_WINDOW - now + 0.05), waitThrottle)
	end
	local ready = S().api("C_AuctionHouse", "IsThrottledMessageSystemReady")
	if ready and S().read("scan.throttle", ready) ~= true then
		return arm(r, RECHECK, waitThrottle)
	end
	return sendQuery(r)
end

local function lookup(r)
	local getInfo = S().api("C_AuctionHouse", "GetItemKeyInfo")
	local info = S().table(S().read("scan.info", getInfo, r.key))
	if not info then
		return nil
	end
	return info
end

local function resolved(r, info)
	r.commodity = field(info, "isCommodity") == true
	return waitThrottle(r)
end

local function onResolveTimeout(r)
	local info = lookup(r)
	if info then
		return resolved(r, info)
	end
	if not r.slot[r.ids[r.idx]] then
		r.unresolved[#r.unresolved + 1] = r.ids[r.idx]
	end
	return advance(r)
end

resolve = function(r)
	if not guard() then
		return
	end
	bump(r)
	r.state = "resolve"
	progress(r)
	local id = r.ids[r.idx]
	local key = S().read("scan.key", S().api("C_AuctionHouse", "MakeItemKey"), id)
	if type(key) ~= "table" then
		if not r.slot[id] then
			r.unresolved[#r.unresolved + 1] = id
		end
		return advance(r)
	end
	r.key = key
	local info = lookup(r)
	if info then
		return resolved(r, info)
	end
	return arm(r, RESOLVE_TIMEOUT, onResolveTimeout)
end

---------------------------------------------------------------------------------------------------
-- the browse pass

-- The sorts of the browse query: cheapest first when the client has that enum value, else none.
local function browseSorts()
	local orders = S().field("scan.sort", S().global("Enum"), "AuctionHouseSortOrder")
	local price = S().field("scan.sort", orders, "Price")
	if not isInt(price) then
		return {}
	end
	return { { sortOrder = price, reverseSort = false } }
end

-- Starts the detail pass over `ids` (r.ids becomes that list), or finishes when it is empty.
local function detail(r, ids)
	r.ids = ids
	r.idx = 1
	r.retried = false
	if #ids == 0 then
		r.idx = 0
		r.done = #r.all
		return finish(r, nil)
	end
	return resolve(r)
end

-- No usable browse answer: every item goes through the detail pass, as before the browse pass existed.
local function browseFallback(r)
	r.base = 0
	r.entries, r.slot, r.noResult, r.unresolved = {}, {}, {}, {}
	return detail(r, r.all)
end

-- Reads every browse row, then picks the items the detail pass still has to search.
local function browseDone(r)
	bump(r)
	local rows = S().table(S().read("scan.browse", S().api("C_AuctionHouse", "GetBrowseResults")))
	if not rows then
		return browseFallback(r)
	end
	local now, byId = time(), {}
	for i = 1, #rows do
		local row = S().table(rows[i])
		local id = S().field("scan.itemKey", field(row, "itemKey"), "itemID")
		local unit, qty = field(row, "minPrice"), field(row, "totalQuantity")
		if r.wanted[id] and type(unit) == "number" and unit >= 1 and type(qty) == "number" and qty >= 1 then
			local seen = byId[id]
			if not seen or unit < seen.unit then
				byId[id] = { unit = round(unit), qty = round(qty), own = field(row, "containsOwnerItem") == true }
			end
		end
	end
	local queue = {}
	for _, id in ipairs(r.all) do
		local b = byId[id]
		if b then
			r.entries[#r.entries + 1] = { id = id, source = "scan", unit = b.unit, at = now, qty = b.qty }
			r.slot[id] = #r.entries
			local info = S().table(S().read("scan.info", S().api("C_AuctionHouse", "GetItemKeyInfo"), r.keys[id]))
			if b.own or (info and field(info, "isCommodity") == true) then
				queue[#queue + 1] = id
			end
		elseif r.keys[id] then
			r.noResult[#r.noResult + 1] = id
		end
	end
	r.base = #r.all - #queue
	r.done = r.base
	return detail(r, queue)
end

local function browseCheck(r)
	if not guard() then
		return
	end
	local full = S().read("scan.ready", S().api("C_AuctionHouse", "HasFullBrowseResults"))
	if full == false and r.pages < MAX_PAGES then
		local more = S().api("C_AuctionHouse", "RequestMoreBrowseResults")
		if more and pcall(more) then
			r.pages = r.pages + 1
			sends[#sends + 1] = GetTime()
			bump(r)
			return arm(r, BROWSE_TIMEOUT, browseDone)
		end
	end
	return browseDone(r)
end

local function browseSend(r)
	if not guard() then
		return
	end
	bump(r)
	local now = GetTime()
	pruneSends(now)
	if #sends >= SEND_LIMIT then
		return arm(r, math.max(0.05, sends[1] + SEND_WINDOW - now + 0.05), browseSend)
	end
	local ready = S().api("C_AuctionHouse", "IsThrottledMessageSystemReady")
	if ready and S().read("scan.throttle", ready) ~= true then
		r.browseWaiting = true
		return arm(r, RECHECK, browseSend)
	end
	r.browseWaiting = false
	local keys = {}
	for _, id in ipairs(r.all) do
		if r.keys[id] then
			keys[#keys + 1] = r.keys[id]
		end
	end
	if #keys == 0 then
		return detail(r, {})
	end
	local search = S().api("C_AuctionHouse", "SearchForItemKeys")
	sends[#sends + 1] = GetTime()
	if not (search and pcall(search, keys, browseSorts())) then
		return browseFallback(r)
	end
	r.browseSent = true
	return arm(r, BROWSE_TIMEOUT, function(rr)
		if rr.browseRows then
			return browseDone(rr) -- rows came but HasFullBrowseResults never turned true
		end
		return browseFallback(rr)
	end)
end

local function browse(r)
	r.state = "browse"
	progress(r)
	for _, id in ipairs(r.all) do
		local key = S().read("scan.key", S().api("C_AuctionHouse", "MakeItemKey"), id)
		if type(key) == "table" then
			r.keys[id] = key
		else
			r.unresolved[#r.unresolved + 1] = id
		end
	end
	return browseSend(r)
end

---------------------------------------------------------------------------------------------------
-- events

local function onEvent(_, event, arg1)
	if event == "AUCTION_HOUSE_SHOW" then
		ahOpen = true
		return
	elseif event == "AUCTION_HOUSE_CLOSED" then
		ahOpen = false
		Scan.abort("closed")
		return
	end
	local r = run
	if not r or S().isSecret(arg1) then
		return
	end
	local id = r.ids[r.idx]
	if event == "ITEM_KEY_ITEM_INFO_RECEIVED" then
		if r.state == "resolve" and arg1 == id then
			local info = lookup(r)
			if info then
				return resolved(r, info)
			end
		end
	elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
		-- not arrived yet: stay in query; the armed timeout (and its one retry) still ends a search that never comes
		if r.state == "query" and r.commodity and arg1 == id and not resultsPending(r, id) then
			return readResult(r)
		end
	elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
		if r.state == "query" and not r.commodity and S().field("scan.itemKey", arg1, "itemID") == id
			and not resultsPending(r, id) then
			return readResult(r)
		end
	elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
		if r.state == "wait_throttle" then
			return waitThrottle(r)
		elseif r.state == "browse" and r.browseWaiting then
			return browseSend(r)
		end
	elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
		if r.state == "browse" and r.browseSent then
			r.browseRows = true
			return browseCheck(r)
		end
	end
end

---------------------------------------------------------------------------------------------------
-- public

-- Whether the auction house is open (Game/Capture.lua asks before it reads the player's own auctions).
Scan.isOpen = ahShown

function Scan.running()
	return run ~= nil
end

-- { running, state, index, total, sends } for the specs and /oracle help.
function Scan.status()
	pruneSends(GetTime())
	if not run then
		return { running = false, sends = #sends }
	end
	return { running = true, state = run.state, index = run.idx, total = #run.ids, sends = #sends }
end

-- Stops a scan in flight and keeps what it read. Returns true when one was running.
function Scan.abort(reason)
	local r = run
	if not r then
		return false
	end
	finish(r, reason or "again")
	return true
end

-- Scan.start(itemIds, opts) -> true when a scan began. opts.leftOut = items the caller could not fit (Slash).
-- A second call while a scan runs stops it (9.4: aborted on /oracle scan again).
function Scan.start(itemIds, opts)
	if run then
		Scan.abort("again")
		return false
	end
	if not S().outOfCombat() then
		S().say("not in combat.")
		return false
	end
	if not ahShown() then
		S().say("open the auction house first.")
		return false
	end
	local required = {
		MakeItemKey = S().api("C_AuctionHouse", "MakeItemKey"),
		GetItemKeyInfo = S().api("C_AuctionHouse", "GetItemKeyInfo"),
		SendSearchQuery = S().api("C_AuctionHouse", "SendSearchQuery"),
	}
	for _, name in ipairs({ "MakeItemKey", "GetItemKeyInfo", "SendSearchQuery" }) do
		if not required[name] then
			S().say("this client has no auction house search (" .. name .. ").")
			return false
		end
	end
	local key, realm, faction = ns.PriceSources.key()
	if not key then
		S().say("the realm could not be read, so the prices cannot be saved.")
		return false
	end
	local ids, seen, over = {}, {}, 0
	for _, id in ipairs(type(itemIds) == "table" and itemIds or {}) do
		if isInt(id) and id > 0 and not seen[id] then
			seen[id] = true
			if #ids < MAX_IDS then
				ids[#ids + 1] = id
			else
				over = over + 1
			end
		end
	end
	if #ids == 0 then
		S().say("nothing to scan.")
		return false
	end
	local leftOut = (opts and isInt(opts.leftOut) and opts.leftOut or 0) + over
	local wanted = {}
	for _, id in ipairs(ids) do
		wanted[id] = true
	end
	run = {
		all = ids, ids = ids, idx = 1, done = 0, base = 0, token = 0, state = "idle", retried = false,
		entries = {}, slot = {}, keys = {}, wanted = wanted, pages = 0,
		noResult = {}, unresolved = {}, realmKey = key, realm = realm, faction = faction, leftOut = leftOut,
	}
	local r = run
	local canBrowse = S().api("C_AuctionHouse", "SearchForItemKeys") and S().api("C_AuctionHouse", "GetBrowseResults")
	if canBrowse then
		browse(r)
	else
		resolve(r)
	end
	return true
end

function Scan.listen()
	if frame then
		return
	end
	frame = CreateFrame("Frame")
	frame:SetScript("OnEvent", onEvent)
	for _, event in ipairs(EVENTS) do
		S().registerEvent(frame, event)
	end
end

Scan.listen()
