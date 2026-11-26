-- Auction house stub for the Game specs (unit E): C_AuctionHouse as Forever documents it
-- (Blizzard_APIDocumentationGenerated/AuctionHouseDocumentation.lua) and the events the scan listens for.
-- Loaded by tests/lua/stub/wow.lua as the optional extension "tests.lua.stub.auction"; S = support.lua builds items.
--   w.auction.items[id] = S.commodity(rows)      rows = { { unit = 40, qty = 20, own = 0 }, ... } cheapest first
--   w.auction.items[id] = S.item(listings)       listings = { { buyout = 500, qty = 1, own = false }, ... }
--   w.auction.items[id] = S.item({}, { delayed = true })   the item info is nil until w.auction.deliverInfo(id)
--   w.auction.items[id].silent = true            the search never answers (a timeout)
--   w.auction.items[id].unloaded = true          the results have not arrived: no rows, HasFull*SearchResults false
--                                                (HasSearchResults stays true unless `hasResults = false`)
--   w.auction.ready = false                      IsThrottledMessageSystemReady() is false until set true
--   w.auction.open(), w.auction.close()          fire AUCTION_HOUSE_SHOW / AUCTION_HOUSE_CLOSED
--   w.auction.sent                               one { id, at } per SendSearchQuery, at = the stub clock
--   w.auction.forbidden                          C_AuctionHouse names reached for that a read-only scan must never
--                                                call (buy, post, cancel, query the owned list, replicate, ...)
--   w:enableOwnedAuctions(model)                 the player's own auctions (off by default: without it the three
--                                                readers do not exist). model = { full = true, rows = { { id, qty,
--                                                buyout, bid, timeLeftSeconds, status (0 active, 1 sold) }, ... } };
--                                                a row may be `raw = <anything>` (returned as it is) or
--                                                `raises = true`. model.calls counts the calls per function.
--   w.auction.ownedUpdated()                     fires OWNED_AUCTIONS_UPDATED, as the client does when the list
--                                                Blizzard's Auctions tab asked for has arrived
--
-- A search is answered by the event the client fires (COMMODITY_SEARCH_RESULTS_UPDATED(itemID) for a commodity,
-- ITEM_SEARCH_RESULTS_UPDATED(itemKey) otherwise) 0.1 s later through C_Timer, unless the item is `silent`.

local ALLOWED = {
	MakeItemKey = true, GetItemKeyInfo = true, SendSearchQuery = true, IsThrottledMessageSystemReady = true,
	GetNumCommoditySearchResults = true, GetCommoditySearchResultInfo = true, GetCommoditySearchResultsQuantity = true,
	GetNumItemSearchResults = true, GetItemSearchResultInfo = true, GetItemSearchResultsQuantity = true,
	HasSearchResults = true, HasFullCommoditySearchResults = true, HasFullItemSearchResults = true,
	-- the readers of the player's own auctions (AuctionHouseDocumentation.lua:543, :561, :761); QueryOwnedAuctions,
	-- which asks the server, is not here: reaching for it is noted in w.auction.forbidden
	GetNumOwnedAuctions = true, GetOwnedAuctionInfo = true, HasFullOwnedAuctionResults = true,
}

local function install(world)
	local env = world.env
	local auction = { items = {}, sent = {}, forbidden = {}, ready = true, calls = {} }
	world.auction = auction

	for _, event in ipairs({ "ITEM_KEY_ITEM_INFO_RECEIVED", "COMMODITY_SEARCH_RESULTS_UPDATED",
		"ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "OWNED_AUCTIONS_UPDATED" }) do
		world.knownEvents[event] = true
	end

	function auction.open()
		world:fire("AUCTION_HOUSE_SHOW")
	end
	function auction.close()
		world:fire("AUCTION_HOUSE_CLOSED")
	end
	function auction.deliverInfo(id)
		auction.items[id].known = true
		world:fire("ITEM_KEY_ITEM_INFO_RECEIVED", id)
	end

	local function item(id)
		return auction.items[id]
	end
	local function rowsOf(id)
		local it = item(id)
		return it and not it.unloaded and it.rows or {}
	end
	local function listingsOf(key)
		local it = key and item(key.itemID)
		return it and not it.unloaded and it.listings or {}
	end
	local function loaded(it)
		return not (it and it.unloaded)
	end

	local C = {
		MakeItemKey = function(id)
			return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
		end,
		GetItemKeyInfo = function(key)
			local it = item(key.itemID)
			if not it or not it.known then
				return nil
			end
			return { itemID = key.itemID, itemName = "Item " .. key.itemID, quality = 1, iconFileID = 1,
				isPet = false, isCommodity = it.commodity, isEquipment = false }
		end,
		IsThrottledMessageSystemReady = function()
			return auction.ready
		end,
		SendSearchQuery = function(key, sorts, separateOwnerItems)
			assert(type(key) == "table" and type(key.itemID) == "number", "SendSearchQuery wants an item key")
			assert(type(sorts) == "table", "sorts must be a table")
			assert(type(separateOwnerItems) == "boolean", "separateOwnerItems must be a boolean")
			auction.sent[#auction.sent + 1] = { id = key.itemID, at = world.now }
			local it = item(key.itemID)
			if not it or it.silent then
				return
			end
			env.C_Timer.After(0.1, function()
				if it.commodity then
					world:fire("COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID)
				else
					world:fire("ITEM_SEARCH_RESULTS_UPDATED", key)
				end
			end)
		end,
		HasSearchResults = function(key)
			local it = key and item(key.itemID)
			return not (it and it.hasResults == false)
		end,
		HasFullCommoditySearchResults = function(id)
			return loaded(item(id))
		end,
		HasFullItemSearchResults = function(key)
			return loaded(key and item(key.itemID))
		end,
		GetNumCommoditySearchResults = function(id)
			return #rowsOf(id)
		end,
		GetCommoditySearchResultInfo = function(id, index)
			local row = rowsOf(id)[index]
			if not row then
				return nil
			end
			return { itemID = id, quantity = row.qty, unitPrice = row.unit, auctionID = 1000 + index,
				owners = {}, totalNumberOfOwners = 1, numOwnerItems = row.own or 0, containsOwnerItem = (row.own or 0) > 0,
				containsAccountItem = false }
		end,
		GetCommoditySearchResultsQuantity = function(id)
			local it = item(id)
			if it and it.total ~= nil then
				return it.total
			end
			local sum = 0
			for _, row in ipairs(rowsOf(id)) do
				sum = sum + (type(row.qty) == "number" and row.qty or 0)
			end
			return sum
		end,
		GetNumItemSearchResults = function(key)
			return #listingsOf(key)
		end,
		GetItemSearchResultInfo = function(key, index)
			local l = listingsOf(key)[index]
			if not l then
				return nil
			end
			return { itemKey = key, owners = {}, totalNumberOfOwners = 1, timeLeft = 2, auctionID = 2000 + index,
				quantity = l.qty, buyoutAmount = l.buyout, containsOwnerItem = l.own or false,
				containsAccountItem = false, containsSocketedItem = false }
		end,
		GetItemSearchResultsQuantity = function(key)
			local sum = 0
			for _, l in ipairs(listingsOf(key)) do
				sum = sum + (type(l.qty) == "number" and l.qty or 0)
			end
			return sum
		end,
	}
	-- Every function the scan must never use: noted, and absent (nil) as an undefined call would be.
	setmetatable(C, {
		__index = function(_, name)
			if not ALLOWED[name] then
				auction.forbidden[#auction.forbidden + 1] = name
			end
			return nil
		end,
	})
	rawset(env, "C_AuctionHouse", C)

	-- The player's own auctions: GetNumOwnedAuctions, GetOwnedAuctionInfo(index) and HasFullOwnedAuctionResults, the
	-- three functions Blizzard's Auctions tab hands to its list (Blizzard_AuctionHouseUI/Shared/
	-- Blizzard_AuctionHouseAuctionsFrame.lua:236). The structure is OwnedAuctionInfo
	-- (AuctionHouseDocumentation.lua:1687-1702), the status Enum.AuctionStatus (:1514-1522).
	function auction.ownedUpdated()
		world:fire("OWNED_AUCTIONS_UPDATED")
	end
	function world:enableOwnedAuctions(model)
		local o = model or {}
		auction.owned = o
		if o.full == nil then
			o.full = true
		end
		o.rows = o.rows or {
			{ id = 2840, qty = 20, buyout = 1000, timeLeftSeconds = 7200 },
			{ id = 2841, qty = 1, buyout = 450, bid = 300, timeLeftSeconds = 600 },
		}
		o.calls = { GetNumOwnedAuctions = 0, GetOwnedAuctionInfo = 0, HasFullOwnedAuctionResults = 0 }
		rawget(env, "Enum").AuctionStatus = { Active = 0, Sold = 1 }
		rawset(C, "GetNumOwnedAuctions", function()
			o.calls.GetNumOwnedAuctions = o.calls.GetNumOwnedAuctions + 1
			if type(auction.owned.count) == "function" then
				return auction.owned.count()
			end
			return auction.owned.count or #auction.owned.rows
		end)
		rawset(C, "HasFullOwnedAuctionResults", function()
			o.calls.HasFullOwnedAuctionResults = o.calls.HasFullOwnedAuctionResults + 1
			return auction.owned.full
		end)
		rawset(C, "GetOwnedAuctionInfo", function(index)
			o.calls.GetOwnedAuctionInfo = o.calls.GetOwnedAuctionInfo + 1
			local row = auction.owned.rows[index]
			if not row then
				return nil
			end
			if row.raises then
				error("stub: GetOwnedAuctionInfo raised", 0)
			end
			if row.raw ~= nil then
				return row.raw
			end
			return { auctionID = 3000 + index,
				itemKey = { itemID = row.id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 },
				status = row.status or 0, quantity = row.qty, timeLeftSeconds = row.timeLeftSeconds,
				bidAmount = row.bid, buyoutAmount = row.buyout, bidder = row.bidder }
		end)
		return o
	end
end

return install
