local S = require("tests.lua.stub.support")

-- The auction scan (contract 9.4) over the stubbed C_AuctionHouse: commodity and single-item results, an empty
-- result, the send throttle, aborts, secret values, and the read-only rule.

local BOOK_KEY = "Synthetic-Alliance"

local function entryFor(book, id)
	for _, e in ipairs(book.items) do
		if e.id == id and e.source == "scan" then
			return e
		end
	end
end

local function rows(n, first)
	local out = {}
	for i = 1, n do
		out[i] = { unit = (first or 10) + i, qty = 2 }
	end
	return out
end

describe("Scan (9.4)", function()
	local w

	local function book()
		return w.ns.PriceSources.stored(BOOK_KEY)
	end

	local function summary()
		return w.ns.UI.Window.cards()[1]
	end

	local function text(card)
		local out = {}
		for _, section in ipairs(card.sections) do
			for _, line in ipairs(section.lines or {}) do
				out[#out + 1] = line
			end
		end
		for _, warning in ipairs(card.warnings) do
			out[#out + 1] = warning
		end
		return table.concat(out, "\n")
	end

	before_each(function()
		w = S.auctionLogin()
	end)

	describe("over commodity and single-item results", function()
		before_each(function()
			w.auction.items[2835] = S.commodity({
				{ unit = 40, qty = 20, own = 5 }, { unit = 45, qty = 100 }, { unit = 60, qty = 7 },
			}, { total = 150 })
			w.auction.items[2841] = S.item({
				{ buyout = 900, qty = 3 }, { buyout = 250, qty = 1 }, { buyout = 100, qty = 1, own = true },
				{ qty = 1 },
			})
			w.auction.items[2842] = S.commodity({})
		end)

		it("stores unit prices in the price book shape, with the commodity price levels and the realm key", function()
			assert.is_true(w.ns.Scan.start({ 2835, 2841, 2842 }))
			w:run()
			assert.is_false(w.ns.Scan.running())
			local b = assert(book())
			assert.are.equal(1, b.v)
			assert.are.equal("Synthetic", b.realm)
			assert.are.equal("Alliance", b.faction)
			assert.are.equal(2, #b.items)
			local commodity = assert(entryFor(b, 2835))
			assert.are.equal(40, commodity.unit)
			assert.are.equal(S.NOW, commodity.at)
			assert.are.equal(150, commodity.qty)
			-- our own 5 units are left out of the first level
			assert.are.same({ { unit = 40, qty = 15 }, { unit = 45, qty = 100 }, { unit = 60, qty = 7 } }, commodity.book)
			local single = assert(entryFor(b, 2841))
			assert.are.equal(250, single.unit) -- 900 / 3 = 300 per unit, 250 / 1; our own and bid-only listings skipped
			assert.are.equal(6, single.qty)
			assert.is_nil(single.book)
			assert.is_nil(entryFor(b, 2842), "an empty result stores no price")
			-- the saved text is a valid AO1.prices
			local saved = S.db(w).prices[BOOK_KEY]
			assert.is_truthy(saved:find("^AO1%.prices%."))
		end)

		it("shows Scanning n/N while it runs and a summary card at the end", function()
			assert.is_true(w.ns.Scan.start({ 2835, 2841, 2842 }, { leftOut = 3 }))
			assert.is_true(w:hasText("Scanning 1/3"))
			assert.is_not_nil(w:findButton("Stop"))
			w:advance(0.2)
			assert.is_true(w:hasText("Scanning 2/3"))
			w:run()
			assert.is_false(w:hasText("Scanning"))
			assert.is_not_nil(w:findButton("Scan prices"))
			local card = summary()
			assert.are.equal("Auction scan finished", card.title)
			assert.are.equal("price", card.kind)
			assert.is_true(w.ns.Cards.validate(card))
			local t = text(card)
			assert.is_truthy(t:find("Priced 2 of 3 items.", 1, true))
			assert.is_truthy(t:find("No listings: ", 1, true))
			assert.is_truthy(t:find("3 more items were left out; click Scan prices again to continue with them.", 1, true))
			assert.are.equal(0, #card.warnings)
			assert.is_false(w.ns.Scan.last.partial)
		end)

		it("merges over the stored book: another scan keeps the first entries, a newer one replaces", function()
			w.ns.Scan.start({ 2835 })
			w:run()
			w.epoch = w.epoch + 600
			w.auction.items[2835].rows = { { unit = 30, qty = 4 } }
			w.auction.items[2843] = S.commodity({ { unit = 9, qty = 9 } })
			w.ns.Scan.start({ 2835, 2843 })
			w:run()
			local b = book()
			assert.are.equal(2, #b.items)
			assert.are.equal(30, entryFor(b, 2835).unit)
			assert.are.equal(S.NOW + 600, entryFor(b, 2835).at)
			assert.are.equal(9, entryFor(b, 2843).unit)
		end)

		it("reads at most 50 price levels per commodity and keeps them ascending", function()
			local many = {}
			for i = 1, 60 do
				many[i] = { unit = 1000 - i, qty = 1 } -- the stub hands rows out in the given order: descending
			end
			w.auction.items[2835] = S.commodity(many, { total = 5000 })
			w.ns.Scan.start({ 2835 })
			w:run()
			local e = entryFor(book(), 2835)
			assert.are.equal(50, #e.book)
			assert.are.equal(5000, e.qty)
			for i = 2, #e.book do
				assert.is_true(e.book[i - 1].unit <= e.book[i].unit)
			end
			assert.are.equal(e.book[1].unit, e.unit)
		end)
	end)

	describe("the client's throttle", function()
		it("sends nothing while IsThrottledMessageSystemReady is false and goes on at the throttle event", function()
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } })
			w.auction.ready = false
			w.ns.Scan.start({ 2835 })
			w:advance(0.5)
			w:advance(2)
			assert.are.equal(0, #w.auction.sent)
			assert.are.equal("wait_throttle", w.ns.Scan.status().state)
			w.auction.ready = true
			w:fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
			assert.are.equal(1, #w.auction.sent)
			w:run()
			assert.is_not_nil(entryFor(book(), 2835))
		end)

		it("re-checks on a timer when the event never comes", function()
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } })
			w.auction.ready = false
			w.ns.Scan.start({ 2835 })
			w:advance(3)
			w.auction.ready = true
			w:advance(1.1)
			assert.are.equal(1, #w.auction.sent)
		end)

		it("never sends more than 40 queries in 60 seconds and waits for the window edge", function()
			local ids = {}
			for i = 1, 55 do
				ids[i] = 5000 + i
				w.auction.items[ids[i]] = S.commodity({ { unit = i, qty = 1 } })
			end
			w.ns.Scan.start(ids)
			w:run(20000)
			assert.are.equal(55, #w.auction.sent)
			for i = 1, #w.auction.sent - 40 do
				assert.is_true(w.auction.sent[i + 40].at - w.auction.sent[i].at >= 60,
					"send " .. (i + 40) .. " came too early")
			end
			assert.are.equal(55, #book().items)
		end)

		it("keeps the per-minute budget across stopped and restarted scans", function()
			local LIMIT = w.ns.Scan.SEND_LIMIT
			local function batch(first)
				local ids = {}
				for i = 1, 80 do
					ids[i] = first + i
					w.auction.items[ids[i]] = S.commodity({ { unit = i, qty = 1 } })
				end
				return ids
			end
			local function pass(seconds)
				for _ = 1, seconds * 10 do
					w:advance(0.1)
				end
			end
			local a, b, c = batch(10000), batch(20000), batch(30000)
			w.ns.Scan.start(a)
			pass(10)
			assert.is_true(#w.auction.sent <= LIMIT)
			w.ns.Scan.abort("again") -- the Stop button
			w.ns.Scan.start(b)
			pass(10)
			w:click(w:findButton("Stop"))
			assert.is_false(w.ns.Scan.running())
			w.ns.Scan.start(c)
			pass(10)
			assert.are.equal(LIMIT, #w.auction.sent, "no send within the first minute after the limit")
			w:run(20000)
			assert.is_true(#w.auction.sent > LIMIT)
			for i = 1, #w.auction.sent - 40 do
				assert.is_true(w.auction.sent[i + 40].at - w.auction.sent[i].at >= 60,
					"send " .. (i + 40) .. " came too early")
			end
		end)

		it("does not busy-loop: a waiting scan leaves at most one timer", function()
			w.auction.ready = false
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } })
			w.ns.Scan.start({ 2835 })
			for _ = 1, 5 do
				w:advance(1.2)
			end
			assert.is_true(#w.timers <= 1)
		end)
	end)

	describe("timeouts", function()
		it("retries a silent query once, then counts the item as without result", function()
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } }, { silent = true })
			w.auction.items[2836] = S.commodity({ { unit = 7, qty = 1 } })
			w.ns.Scan.start({ 2835, 2836 })
			w:run()
			assert.are.equal(3, #w.auction.sent)
			assert.are.equal(2835, w.auction.sent[1].id)
			assert.are.equal(2835, w.auction.sent[2].id)
			assert.are.equal(2836, w.auction.sent[3].id)
			assert.is_truthy(text(summary()):find("Priced 1 of 2 items.", 1, true))
			assert.is_truthy(text(summary()):find("No listings: item 2835", 1, true))
		end)

		it("an item the auction house does not know is unresolved after 2 seconds", function()
			w.auction.items[2836] = S.commodity({ { unit = 7, qty = 1 } })
			w.ns.Scan.start({ 777, 2836 })
			w:advance(1)
			assert.are.equal("resolve", w.ns.Scan.status().state)
			w:advance(1.5)
			assert.are.equal(2, w.ns.Scan.status().index)
			w:run()
			assert.is_truthy(text(summary()):find("Not recognised by the auction house: item 777", 1, true))
			assert.are.equal(1, #w.auction.sent)
		end)

		it("item info that arrives by ITEM_KEY_ITEM_INFO_RECEIVED lets the scan go on", function()
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } }, { known = false })
			w.ns.Scan.start({ 2835 })
			w:advance(0.5)
			assert.are.equal(0, #w.auction.sent)
			w.auction.deliverInfo(2835)
			w:run()
			assert.is_not_nil(entryFor(book(), 2835))
		end)

		describe("results that have not finished loading", function()
			it("a commodity event with no rows loaded waits for the next event, then reads", function()
				w.auction.items[2840] = S.commodity({ { unit = 12, qty = 5 } }, { unloaded = true })
				w.ns.Scan.start({ 2840 })
				w:advance(0.15) -- the first COMMODITY_SEARCH_RESULTS_UPDATED, before the rows came
				assert.are.equal("query", w.ns.Scan.status().state)
				w.auction.items[2840].unloaded = false
				w:fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2840)
				w:run()
				assert.are.equal(1, #w.auction.sent)
				assert.are.equal(12, entryFor(book(), 2840).unit)
				assert.is_truthy(text(summary()):find("Priced 1 of 1 items.", 1, true))
			end)

			it("an item event with no listings loaded waits for the next event, then reads", function()
				w.auction.items[2841] = S.item({ { buyout = 300, qty = 1 } }, { unloaded = true })
				w.ns.Scan.start({ 2841 })
				w:advance(0.15)
				assert.are.equal("query", w.ns.Scan.status().state)
				w.auction.items[2841].unloaded = false
				w:fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 2841 })
				w:run()
				assert.are.equal(300, entryFor(book(), 2841).unit)
			end)

			it("HasSearchResults false waits too", function()
				w.auction.items[2840] = S.commodity({ { unit = 12, qty = 5 } }, { hasResults = false })
				w.ns.Scan.start({ 2840 })
				w:advance(0.15)
				assert.are.equal("query", w.ns.Scan.status().state)
				w.auction.items[2840].hasResults = nil
				w:fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2840)
				assert.are.equal(12, entryFor(book(), 2840).unit)
			end)

			it("results that never finish loading end as no result after the timeout and one retry", function()
				w.auction.items[2840] = S.commodity({ { unit = 12, qty = 5 } }, { unloaded = true })
				w.ns.Scan.start({ 2840 })
				w:run()
				assert.are.equal(2, #w.auction.sent)
				assert.is_truthy(text(summary()):find("No listings: item 2840", 1, true))
			end)

			it("a complete empty result is read at once as no listing", function()
				w.auction.items[2842] = S.commodity({})
				w.ns.Scan.start({ 2842 })
				w:advance(0.15)
				assert.is_false(w.ns.Scan.running())
				assert.are.equal(1, #w.auction.sent)
			end)

			it("a client without the Has*SearchResults functions reads at the first event, as before", function()
				for _, name in ipairs({ "HasSearchResults", "HasFullCommoditySearchResults", "HasFullItemSearchResults" }) do
					rawset(w.env.C_AuctionHouse, name, nil)
				end
				w.auction.items[2840] = S.commodity({ { unit = 12, qty = 5 } })
				w.ns.Scan.start({ 2840 })
				w:advance(0.15)
				assert.is_false(w.ns.Scan.running())
				assert.are.equal(12, entryFor(book(), 2840).unit)
				assert.are.same({}, w.auction.forbidden)
			end)

			it("a secret readiness answer counts as ready", function()
				rawset(w.env.C_AuctionHouse, "HasFullCommoditySearchResults", function() return w:secret(false) end)
				rawset(w.env.C_AuctionHouse, "HasSearchResults", function() return w:secret(false) end)
				w.auction.items[2840] = S.commodity({ { unit = 12, qty = 5 } })
				assert.has_no.errors(function()
					w.ns.Scan.start({ 2840 })
					w:advance(0.15)
				end)
				assert.are.equal(12, entryFor(book(), 2840).unit)
			end)
		end)

		it("results for another item do not advance the scan", function()
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } }, { silent = true })
			w.ns.Scan.start({ 2835 })
			w:fire("COMMODITY_SEARCH_RESULTS_UPDATED", 999)
			w:fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 2835 })
			assert.are.equal("query", w.ns.Scan.status().state)
			assert.are.equal(1, w.ns.Scan.status().index)
		end)
	end)

	describe("start", function()
		it("only with the auction house open", function()
			local w2 = S.login()
			w2.ns.Scan.start({ 2835 })
			assert.is_true(S.printedContains(w2, "Azeroth Oracle: open the auction house first."))
			assert.is_false(w2.ns.Scan.running())
			assert.are.equal(0, #w2.auction.sent)
		end)

		it("and AuctionHouseFrame:IsShown() counts when the open event was missed", function()
			local w2 = S.login()
			w2.env.AuctionHouseFrame = { IsShown = function() return true end }
			w2.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } })
			assert.is_true(w2.ns.Scan.start({ 2835 }))
		end)

		it("not in combat", function()
			w.state.combat = true
			assert.is_false(w.ns.Scan.start({ 2835 }))
			assert.is_true(S.printedContains(w, "Azeroth Oracle: not in combat."))
			assert.are.equal(0, #w.auction.sent)
		end)

		it("takes at most 80 distinct positive integer ids and counts the rest as left out", function()
			local ids = { 1, 1, "x", -4, 2.5 }
			for i = 1, 85 do
				ids[#ids + 1] = 100 + i
			end
			w.ns.Scan.start(ids, { leftOut = 2 })
			assert.are.equal(80, w.ns.Scan.status().total)
			w.ns.Scan.abort("again")
			assert.is_truthy(text(summary()):find("8 more items were left out", 1, true))
		end)

		it("says so when there is nothing to scan", function()
			assert.is_false(w.ns.Scan.start({}))
			assert.is_true(S.printedContains(w, "nothing to scan"))
		end)

		it("a second start stops the scan in flight", function()
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } }, { silent = true })
			w.ns.Scan.start({ 2835 })
			assert.is_true(w.ns.Scan.running())
			assert.is_false(w.ns.Scan.start({ 2835 }))
			assert.is_false(w.ns.Scan.running())
			assert.are.equal("Auction scan stopped", summary().title)
			assert.is_truthy(text(summary()):find("you scanned again", 1, true))
		end)

		it("/oracle scan again and the Stop button stop it", function()
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } }, { silent = true })
			w.ns.Scan.start({ 2835 })
			w:slash("scan")
			assert.is_false(w.ns.Scan.running())
			w.ns.Scan.start({ 2835 })
			w:click(w:findButton("Stop"))
			assert.is_false(w.ns.Scan.running())
			assert.is_not_nil(w:findButton("Scan prices"))
		end)

		it("/oracle scan hands the items of the last profession card to the scan", function()
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } })
			local card = S.card(w, "Blacksmithing plan", "profession")
			card.actions = { { type = "scan", label = "Scan prices", data = { items = { 2835 } } } }
			w.ns.UI.Window.addCard(card, { show = true })
			w:slash("scan")
			w:run()
			assert.is_not_nil(entryFor(book(), 2835))
		end)

		it("the scan action button of a card starts it", function()
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } })
			local card = S.card(w, "Blacksmithing plan", "profession")
			card.actions = { { type = "scan", label = "Scan prices", data = { items = { 2835 } } } }
			w.ns.UI.Window.addCard(card, { show = true })
			w:click(S.cardButton(w, "Scan prices"))
			w:run()
			assert.is_not_nil(entryFor(book(), 2835))
		end)
	end)

	describe("aborts and partial results", function()
		before_each(function()
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } })
			w.auction.items[2836] = S.commodity({ { unit = 7, qty = 1 } }, { silent = true })
			w.auction.items[2837] = S.commodity({ { unit = 9, qty = 1 } })
		end)

		it("combat stops the scan, keeps what was read and marks the result partial", function()
			w.ns.Scan.start({ 2835, 2836, 2837 })
			w:advance(0.2)
			assert.are.equal(2, w.ns.Scan.status().index)
			w.state.combat = true
			w:fire("PLAYER_REGEN_DISABLED")
			w:run()
			assert.is_false(w.ns.Scan.running())
			assert.are.equal(2, #w.auction.sent)
			assert.is_not_nil(entryFor(book(), 2835))
			assert.is_nil(entryFor(book(), 2837))
			assert.is_true(w.ns.Scan.last.partial)
			assert.are.equal("combat", w.ns.Scan.last.reason)
			assert.is_true(S.printedContains(w, "scan stopped, combat started."))
			local t = text(summary())
			assert.is_truthy(t:find("Partial result: the scan stopped after 1 of 3 items (combat started).", 1, true))
		end)

		it("combat is noticed at the next step even when its event was missed", function()
			w.ns.Scan.start({ 2835, 2836, 2837 })
			w.state.combat = true
			w:run()
			assert.is_false(w.ns.Scan.running())
			assert.are.equal(1, #w.auction.sent)
			assert.is_true(w.ns.Scan.last.partial)
		end)

		it("closing the auction house stops the scan and marks the result partial", function()
			w.ns.Scan.start({ 2835, 2836, 2837 })
			w:advance(0.2)
			w.auction.close()
			w:run()
			assert.is_false(w.ns.Scan.running())
			assert.is_not_nil(entryFor(book(), 2835))
			assert.are.equal("closed", w.ns.Scan.last.reason)
			assert.is_truthy(text(summary()):find("(the auction house closed)", 1, true))
			assert.are.equal(2, #w.auction.sent)
		end)

		it("a stopped scan with nothing read saves nothing", function()
			w.ns.Scan.start({ 2836 })
			w.auction.close()
			assert.is_nil(S.db(w).prices[BOOK_KEY])
			assert.are.equal("Auction scan stopped", summary().title)
		end)

		it("Scan.abort with nothing running does nothing", function()
			assert.is_false(w.ns.Scan.abort("combat"))
		end)
	end)

	describe("secret values", function()
		it("a secret price level is skipped and a secret item info counts as unresolved", function()
			w.auction.items[2835] = S.commodity({
				{ unit = w:secret(1), qty = 5 }, { unit = 20, qty = w:secret(3) }, { unit = 30, qty = 4 },
			}, { total = w:secret(99) })
			w.auction.items[2836] = S.commodity({ { unit = 1, qty = 1 } })
			w.auction.items[2837] = S.commodity({ { unit = 1, qty = 1 } })
			local real = w.env.C_AuctionHouse.GetItemKeyInfo
			rawset(w.env.C_AuctionHouse, "GetItemKeyInfo", function(key)
				if key.itemID == 2836 then
					return w:secret({})
				end
				return real(key)
			end)
			assert.has_no.errors(function()
				w.ns.Scan.start({ 2835, 2836, 2837 })
				w:run()
			end)
			local b = book()
			assert.are.same({ { unit = 30, qty = 4 } }, entryFor(b, 2835).book)
			assert.are.equal(4, entryFor(b, 2835).qty)
			assert.is_truthy(text(summary()):find("Not recognised by the auction house: item 2836", 1, true))
		end)

		it("a secret listing count or a secret buyout gives no result and no error", function()
			w.auction.items[2835] = S.item({ { buyout = w:secret(10), qty = 1 } })
			w.auction.items[2836] = S.commodity({ { unit = 3, qty = 1 } })
			rawset(w.env.C_AuctionHouse, "GetNumCommoditySearchResults", function()
				return w:secret(1)
			end)
			assert.has_no.errors(function()
				w.ns.Scan.start({ 2835, 2836 })
				w:run()
			end)
			assert.is_nil(S.db(w).prices[BOOK_KEY])
			assert.is_truthy(text(summary()):find("Priced 0 of 2 items.", 1, true))
		end)

		it("a secret event payload is ignored", function()
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } }, { silent = true })
			w.ns.Scan.start({ 2835 })
			assert.has_no.errors(function()
				w:fire("COMMODITY_SEARCH_RESULTS_UPDATED", w:secret(2835))
				w:fire("ITEM_KEY_ITEM_INFO_RECEIVED", w:secret(2835))
			end)
			assert.are.equal("query", w.ns.Scan.status().state)
		end)
	end)

	describe("the hard rules", function()
		it("calls only the read-only search functions and never reloads", function()
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } })
			w.auction.items[2841] = S.item({ { buyout = 10, qty = 1 } })
			w.auction.items[2842] = S.commodity({}, { silent = true })
			w.ns.Scan.start({ 2835, 2841, 2842 })
			w:run()
			assert.are.same({}, w.auction.forbidden)
			assert.are.equal(0, w.reloads)
		end)

		it("sends exactly one query per item with an empty sort table and no owner separation", function()
			local seen
			local send = w.env.C_AuctionHouse.SendSearchQuery
			rawset(w.env.C_AuctionHouse, "SendSearchQuery", function(...)
				seen = { n = select("#", ...), ... }
				return send(...)
			end)
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } })
			w.ns.Scan.start({ 2835 })
			assert.are.equal(3, seen.n)
			assert.are.same({}, seen[2])
			assert.is_false(seen[3])
			assert.are.same({ itemID = 2835, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }, seen[1])
		end)

		-- Single-item results come in pages and the scan reads only the first, so it asks for the cheapest buyout
		-- first, as Blizzard's own item contexts do (Blizzard_AuctionHouseFrame.lua, default sorts). Commodity results
		-- come cheapest first without a sort.
		it("sends a buyout ascending sort for a single-item search and none for a commodity", function()
			local seen = {}
			local send = w.env.C_AuctionHouse.SendSearchQuery
			rawset(w.env.C_AuctionHouse, "SendSearchQuery", function(key, sorts, separate)
				seen[key.itemID] = sorts
				return send(key, sorts, separate)
			end)
			w.auction.items[2835] = S.commodity({ { unit = 5, qty = 1 } })
			w.auction.items[2841] = S.item({ { buyout = 10, qty = 1 } })
			w.ns.Scan.start({ 2835, 2841 })
			w:run()
			assert.are.same({}, seen[2835])
			assert.are.same({ { sortOrder = 4, reverseSort = false } }, seen[2841])
		end)

		it("sends no sort for a single item when the client has no AuctionHouseSortOrder", function()
			local seen
			local send = w.env.C_AuctionHouse.SendSearchQuery
			rawset(w.env.C_AuctionHouse, "SendSearchQuery", function(key, sorts, separate)
				seen = sorts
				return send(key, sorts, separate)
			end)
			w.env.Enum.AuctionHouseSortOrder = nil
			w.auction.items[2841] = S.item({ { buyout = 10, qty = 1 } })
			w.ns.Scan.start({ 2841 })
			w:run()
			assert.are.same({}, seen)
			assert.are.equal(10, entryFor(book(), 2841).unit)
		end)

		it("a client without the search API refuses to start", function()
			rawset(w.env.C_AuctionHouse, "SendSearchQuery", nil)
			-- the metatable answers nil and notes the name, as an undefined function would
			assert.is_false(w.ns.Scan.start({ 2835 }))
			assert.is_true(S.printedContains(w, "this client has no auction house search"))
		end)

		it("the Scan button is enabled only with the auction house open", function()
			local w2 = S.login()
			w2.ns.UI.Window.show()
			assert.is_false(w2:findButton("Scan prices"):IsEnabled())
			w2.auction.open()
			assert.is_true(w2:findButton("Scan prices"):IsEnabled())
			w2.auction.close()
			assert.is_false(w2:findButton("Scan prices"):IsEnabled())
		end)
	end)

	it("a scan item list of 80 ids fits the per-minute budget in one window", function()
		local ids = {}
		for i = 1, 80 do
			ids[i] = 7000 + i
			w.auction.items[ids[i]] = S.commodity(rows(1, i))
		end
		w.ns.Scan.start(ids)
		w:run(20000)
		assert.are.equal(80, #w.auction.sent)
		assert.are.equal(80, #book().items)
	end)
end)
