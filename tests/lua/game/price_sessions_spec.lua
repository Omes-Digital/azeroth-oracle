local S = require("tests.lua.stub.support")
local helper = require("tests.lua.helper")

-- Prices across sessions (contract 9.5, 11.1, 11.10): what the logout saves, what it removes by age, and what the
-- helper, which has the saved book and nothing else, then answers. The game answers the same questions live.

local BOOK_KEY = "Synthetic-Alliance"
local DAY = 86400

local function auctionator(w, prices, days)
	w.env.Auctionator = { API = { v1 = {
		GetAuctionPriceByItemID = function(_, id) return prices[id] end,
		GetAuctionAgeByItemID = function(_, id) return days and days[id] or 0 end,
	} } }
	w.addons.Auctionator = true
end

local function stored(w)
	return w.ns.PriceSources.stored(BOOK_KEY)
end

-- "<id> <source>[/<basis>] <unit> <age in days>" per entry of the saved book
local function saved(w)
	local out = {}
	for _, e in ipairs(stored(w).items) do
		out[#out + 1] = string.format("%d %s%s %d %dd", e.id, e.source, e.basis and ("/" .. e.basis) or "", e.unit,
			(w.epoch - e.at) / DAY)
	end
	return out
end

-- the helper: the saved book and nothing else, no ctx.tsm
local function helperRun(w, tool, args, snapshot)
	local c = helper.ctx(w.ns, { data = w.ns.DataLoader.peek(), prices = stored(w), now = w.epoch + 60,
		snapshot = snapshot })
	return w.ns.Registry.run(c, tool, w.ns.Json.object(args))
end

local function gameRun(w, tool, args)
	assert.is_true(w.ns.Runner.run(tool, w.ns.Json.object(args)))
	w:run(400)
	return w.ns.UI.Window.cards()[1]
end

local function rows(card)
	local out = {}
	for _, s in ipairs(card.sections) do
		if s.table then
			for _, row in ipairs(s.table.rows) do
				out[#out + 1] = table.concat(row, " | ")
			end
		end
	end
	return out
end

local function oldWarnings(card)
	local out = {}
	for _, text in ipairs(card.warnings) do
		if text:find("days old", 1, true) then
			out[#out + 1] = text
		end
	end
	return out
end

describe("prices across sessions", function()
	local w

	before_each(function()
		w = S.login()
		w.ns.DataLoader.load()
		w.profileStep = 0.001 -- a clock that moves, as the game's does
	end)

	local function professionItems(ids)
		w.ns.PriceSources.professionItems = function()
			return ids
		end
	end

	it("a TSM lowest listing asked 90 days ago does not beat an Auctionator listing of today", function()
		professionItems({ 2840, 2841 })
		w:enableTSM({ prices = { [2840] = { DBMinBuyout = 100, DBMarket = 110 } } })
		auctionator(w, { [2840] = 120 })
		assert.is_true(w.ns.PriceSources.onLogout())
		assert.are.same({ "2840 tsm/min 100 0d" }, saved(w))
		-- 90 days on: TSM is loaded and has nothing for the item, Auctionator saw it today
		w.epoch = w.epoch + 90 * DAY
		w.state.tsm.prices = {}
		auctionator(w, { [2840] = 300 })
		assert.is_true(w.ns.PriceSources.onLogout())
		-- the TSM entry went by its age, not because TSM gave nothing
		assert.are.same({ "2840 auctionator 300 0d" }, saved(w))
		local card, out = helperRun(w, "price_check", { items = { "2840" } })
		assert.are.same({ "Copper Bar (2840) | 3s 00c | auctionator | 1m | unknown" }, rows(card))
		assert.are.same({ 300, "auctionator" }, { out.items[1].unit, out.items[1].source })
		assert.are.same({}, oldWarnings(card))
		-- the game, asked live at the same moment, says the same
		assert.are.same({ "Copper Bar (2840) | 3s 00c | auctionator | 0s | unknown" },
			rows(gameRun(w, "price_check", { items = { "2840" } })))
	end)

	it("the same when TradeSkillMaster was removed after the first session", function()
		professionItems({ 2840 })
		w:enableTSM({ prices = { [2840] = { DBMinBuyout = 100 } } })
		assert.is_true(w.ns.PriceSources.onLogout())
		w.epoch = w.epoch + 200 * DAY
		w.addons.TradeSkillMaster = nil
		rawset(w.env, "TSM_API", nil)
		auctionator(w, { [2840] = 300 })
		assert.are.same({ "scan", "auctionator" }, w.ns.PriceSources.availableNames())
		assert.is_true(w.ns.PriceSources.onLogout())
		assert.are.same({ "2840 auctionator 300 0d" }, saved(w))
		assert.are.same({ "Copper Bar (2840) | 3s 00c | auctionator | 1m | unknown" },
			rows((helperRun(w, "price_check", { items = { "2840" } }))))
	end)

	it("between 7 and 30 days a silent TSM deletes nothing, and the fresher listing is the price", function()
		professionItems({ 2840, 2841 })
		w:enableTSM({ prices = { [2840] = { DBMinBuyout = 100 }, [2841] = { DBMinBuyout = 200 } } })
		assert.is_true(w.ns.PriceSources.onLogout())
		w.epoch = w.epoch + 10 * DAY
		w.state.tsm.prices = {}
		auctionator(w, { [2840] = 300 })
		assert.is_true(w.ns.PriceSources.onLogout())
		assert.are.same({ "2840 tsm/min 100 10d", "2840 auctionator 300 0d", "2841 tsm/min 200 10d" }, saved(w))
		local card = helperRun(w, "price_check", { items = { "2840", "2841" } })
		assert.are.same({
			"Copper Bar (2840) | 3s 00c | auctionator | 1m | unknown",
			"Bronze Bar (2841) | 2s 00c | tsm | TSM's last update, asked 10d ago | unknown",
		}, rows(card))
		-- the one old price the card is built on is counted
		assert.are.same({ "1 price is more than 7 days old." }, oldWarnings(card))
	end)

	it("removes collected entries older than 30 days at logout, and no scan or merchant price", function()
		professionItems({ 2840 })
		local now = S.NOW
		assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance", {
			{ id = 101, source = "tsm", unit = 5, at = now - 30 * DAY, basis = "min" },
			{ id = 102, source = "tsm", unit = 5, at = now - 30 * DAY - 1, basis = "market" },
			{ id = 103, source = "auctionator", unit = 5, at = now - 30 * DAY },
			{ id = 104, source = "auctionator", unit = 5, at = now - 30 * DAY - 1 },
			{ id = 105, source = "scan", unit = 5, at = now - 400 * DAY, qty = 1 },
			{ id = 106, source = "vendor", unit = 5, at = now - 400 * DAY },
		}, now))
		assert.is_true(w.ns.PriceSources.onLogout())
		local kept = {}
		for _, e in ipairs(stored(w).items) do
			kept[#kept + 1] = e.id .. " " .. e.source
		end
		assert.are.same({ "101 tsm", "103 auctionator", "105 scan", "106 vendor" }, kept)
	end)

	it("does not save a price Auctionator itself last saw more than 30 days ago", function()
		professionItems({ 2840, 2841 })
		auctionator(w, { [2840] = 300, [2841] = 400 }, { [2840] = 31, [2841] = 30 })
		assert.is_true(w.ns.PriceSources.onLogout())
		assert.are.same({ "2841 auctionator 400 30d" }, saved(w))
	end)

	it("an item that is a reagent and an own auction gets the same price in the game and in the helper", function()
		professionItems({ 2840, 2841 })
		S.db(w).chars[S.KEY] = S.db(w).chars[S.KEY] or {}
		S.db(w).chars[S.KEY].auctions = { at = S.NOW - 60, items = { { id = 2840, count = 20, unit = 90 } } }
		w:enableTSM({ prices = { [2840] = { DBRecent = 50, DBMarket = 55 }, [2841] = { DBRecent = 50, DBMarket = 55 } } })
		auctionator(w, { [2840] = 80, [2841] = 80 })
		assert.are.same({
			"Copper Bar (2840) | 80c | auctionator | 0s | unknown",
			"Bronze Bar (2841) | 80c | auctionator | 0s | unknown",
		}, rows(gameRun(w, "price_check", { items = { "2840", "2841" } })))
		assert.is_true(w.ns.PriceSources.onLogout())
		-- the own auction keeps TSM's average for its detail, and Auctionator's listing beside it
		assert.are.same({ "2840 tsm/recent 50 0d", "2840 auctionator 80 0d", "2841 auctionator 80 0d" }, saved(w))
		assert.are.same({ market = 55, recent = 50 }, stored(w).items[1].tsm)
		local card = helperRun(w, "price_check", { items = { "2840", "2841" } })
		assert.are.same({
			"Copper Bar (2840) | 80c | auctionator | 1m | unknown",
			"Bronze Bar (2841) | 80c | auctionator | 1m | unknown",
		}, rows(card))
		assert.are.same({}, card.warnings)
	end)

	it("an own auction whose TSM price is an average keeps the stored Auctionator listing when Auctionator is silent",
		function()
			professionItems({})
			S.db(w).chars[S.KEY] = S.db(w).chars[S.KEY] or {}
			S.db(w).chars[S.KEY].auctions = { at = S.NOW - 60, items = { { id = 2840, count = 20, unit = 90 } } }
			assert(w.ns.PriceSources.save(BOOK_KEY, "Synthetic", "Alliance",
				{ { id = 2840, source = "auctionator", unit = 77, at = S.NOW - 900 } }, S.NOW - 900))
			w:enableTSM({ prices = { [2840] = { DBMarket = 55 } } })
			auctionator(w, {})
			assert.is_true(w.ns.PriceSources.onLogout())
			assert.are.same({ "2840 tsm/market 55 0d", "2840 auctionator 77 0d" }, saved(w))
			-- a lowest listing from TSM still replaces it
			w.state.tsm.prices = { [2840] = { DBMinBuyout = 50 } }
			assert.is_true(w.ns.PriceSources.onLogout())
			assert.are.same({ "2840 tsm/min 50 0d" }, saved(w))
		end)

	it("listing advice for a named profession item: the helper answers from the saved listing", function()
		professionItems({ 2840, 2841 })
		w:enableTSM({ prices = { [2841] = { DBMarket = 600, DBRegionSaleAvg = 550 } } })
		auctionator(w, { [2841] = 700 })
		local game = gameRun(w, "sell_advice", { items = { "2841" } })
		assert.are.equal("price", game.kind)
		assert.is_true(w.ns.PriceSources.onLogout())
		assert.are.same({ "2841 auctionator 700 0d" }, saved(w))
		local card, out = helperRun(w, "sell_advice", { items = { "2841" } })
		assert.are.equal("price", card.kind)
		assert.are.same({ "Bronze Bar | Post at 6s 99c | - | 7s 00c (auctionator, 1m) | 7s 00c (lowest listing) | "
			.. "6s 99c | 1c under the lowest listing.", "Bronze Bar | about 6s 64c" }, rows(card))
		assert.are.same({ 699, "undercut", "listing" }, { out.items[1].suggested, out.items[1].rule,
			out.items[1].valueBasis })
	end)

	it("says how old a price is, and counts the old ones, for prices 200 days old", function()
		local data = w.ns.DataLoader.peek()
		local now = S.NOW
		local old = now - 200 * DAY
		local book = { v = 1, at = now, realm = "Synthetic", faction = "Alliance", items = {
			{ id = 2836, source = "scan", unit = 40, at = old, qty = 5 },
			{ id = 2838, source = "tsm", unit = 41, at = old, basis = "min" },
			{ id = 2840, source = "tsm", unit = 42, at = old, basis = "market" },
			{ id = 2841, source = "auctionator", unit = 43, at = old },
			{ id = 2842, source = "tsm", unit = 44, at = now - 1800, basis = "min" },
		} }
		assert.is_true(w.ns.Schema.validate("prices", book))
		local c = helper.ctx(w.ns, { data = data, prices = book, now = now })
		local card = w.ns.Registry.run(c, "price_check",
			w.ns.Json.object({ items = { "2836", "2838", "2840", "2841", "2842" } }))
		assert.are.same({
			"Coarse Stone (2836) | 40c | scan | 200d | ok",
			"Heavy Stone (2838) | 41c | tsm | TSM's last update, asked 200d ago | unknown",
			"Copper Bar (2840) | 42c | TSM market value | TSM's last update, asked 200d ago | unknown",
			"Bronze Bar (2841) | 43c | auctionator | 200d | unknown",
			"Silver Bar (2842) | 44c | tsm | TSM's last update | unknown",
		}, rows(card))
		assert.are.same({ "4 prices are more than 7 days old." }, oldWarnings(card))
		-- listing advice from a TSM entry asked 200 days ago
		local snap = { auctions = { at = now - 60, items = { { id = 2838, count = 5, unit = 600 } } } }
		c = helper.ctx(w.ns, { data = data, now = now, snapshot = snap, prices = { v = 1, at = now, realm = "Synthetic",
			faction = "Alliance", items = {
				{ id = 2838, source = "tsm", unit = 410, at = old, basis = "min", tsm = { market = 500 } } } } })
		card = w.ns.Registry.run(c, "sell_advice", w.ns.Json.object({}))
		-- a lowest listing asked that long ago is not gone under (11.10, rule 2a)
		assert.are.same({ "Heavy Stone", "Repost at 5s 00c", "6s 00c", "4s 10c (TSM, asked 200d ago)",
			"5s 00c (market, asked 200d ago)", "5s 00c",
			"The lowest listing known is 200d old, too old to go under: post at the usual price." },
			card.sections[2].table.rows[1])
		assert.are.same({ "1 price is more than 7 days old." }, oldWarnings(card))
	end)
end)
