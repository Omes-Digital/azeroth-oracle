local helper = require("tests.lua.helper")

-- Contract 11.1: price order, vendor rule, age, supply, merging.
describe("Prices", function()
	local ns, data, Prices
	local NOW = helper.NOW

	before_each(function()
		ns = helper.loadAddon()
		data = helper.dataMini()
		Prices = ns.Prices
	end)

	local function book(items)
		return { v = 1, at = NOW, items = items }
	end

	it("ignores an entry whose unit is not at least 1, so it never wins as free", function()
		local b = book({
			{ id = 2840, source = "scan", unit = 0, at = NOW },
			{ id = 2840, source = "vendor", unit = 10, at = NOW },
			{ id = 2841, source = "scan", unit = -5, at = NOW },
		})
		local e = Prices.best(b, data, 2840, NOW)
		assert.are.equal("vendor", e.source)
		assert.are.equal(10, e.unit)
		local e2 = Prices.best(b, data, 2841, NOW)
		assert.is_true(e2 == nil or e2.unit >= 1)
		assert.is_true(Prices.table(b, data, { 2840, 2841 }, NOW)[2840] >= 1)
	end)

	it("takes the market price by source order: scan, then tsm, then auctionator", function()
		local b = book({
			{ id = 2841, source = "scan", unit = 300, at = NOW - 60, qty = 10 },
			{ id = 2841, source = "tsm", unit = 50, at = NOW - 60, basis = "min" },
			{ id = 2841, source = "auctionator", unit = 100, at = NOW - 60 },
		})
		local e = Prices.best(b, data, 2841, NOW)
		assert.are.equal("scan", e.source)
		assert.are.equal(300, e.unit)
		assert.are.equal(60, e.age)
		local without = book({ b.items[2], b.items[3] })
		assert.are.equal("tsm", Prices.best(without, data, 2841, NOW).source)
		assert.are.equal("auctionator", Prices.best(book({ b.items[3] }), data, 2841, NOW).source)
	end)

	it("ranks a TSM average below an Auctionator listing: scan, tsm min, auctionator, tsm recent or market", function()
		local scan = { id = 2841, source = "scan", unit = 90, at = NOW - 60, qty = 1 }
		local listing = { id = 2841, source = "auctionator", unit = 80, at = NOW - 60 }
		local function tsm(basis)
			return { id = 2841, source = "tsm", unit = 50, at = NOW, basis = basis }
		end
		assert.are.equal("tsm", Prices.best(book({ tsm("min"), listing }), data, 2841, NOW).source)
		for _, basis in ipairs({ "recent", "market" }) do
			assert.are.equal("auctionator", Prices.best(book({ tsm(basis), listing }), data, 2841, NOW).source, basis)
			assert.are.equal("scan", Prices.best(book({ scan, tsm(basis), listing }), data, 2841, NOW).source, basis)
			-- the average is still a price when nothing else is known
			assert.are.equal("tsm", Prices.best(book({ tsm(basis) }), data, 2841, NOW).source, basis)
		end
		-- an entry that does not say what its unit is counts as an average
		assert.are.equal("auctionator", Prices.best(book({ tsm(nil), listing }), data, 2841, NOW).source)
		assert.are.equal(80, Prices.table(book({ tsm("market"), listing }), data, { 2841 }, NOW)[2841])
	end)

	it("ranks a market price asked or read more than 7 days ago behind a fresher one, the source order inside each",
		function()
			local DAY = 86400
			assert.are.equal(7 * DAY, Prices.OLD)
			local function e(source, unit, age, basis)
				return { id = 2841, source = source, unit = unit, at = NOW - age, basis = basis,
					qty = source == "scan" and 1 or nil }
			end
			-- a TSM lowest listing asked 90 days ago against an Auctionator listing of today
			local b = book({ e("tsm", 100, 90 * DAY, "min"), e("auctionator", 300, 0) })
			assert.are.equal("auctionator", Prices.best(b, data, 2841, NOW).source)
			assert.are.equal(300, Prices.table(b, data, { 2841 }, NOW)[2841])
			-- exactly 7 days is not old yet; one second more is
			assert.are.equal("tsm", Prices.best(book({ e("tsm", 100, 7 * DAY, "min"), e("auctionator", 300, 0) }), data, 2841,
				NOW).source)
			assert.are.equal("auctionator", Prices.best(book({ e("tsm", 100, 7 * DAY + 1, "min"), e("auctionator", 300, 0) }),
				data, 2841, NOW).source)
			-- the player's own scan is no exception: read 8 days ago, it comes after a TSM average of today
			assert.are.equal("tsm", Prices.best(book({ e("scan", 90, 8 * DAY), e("tsm", 50, 0, "market") }), data, 2841,
				NOW).source)
			-- both old: the source order decides, as before
			assert.are.equal("scan", Prices.best(book({ e("scan", 90, 30 * DAY), e("auctionator", 300, 8 * DAY) }), data, 2841,
				NOW).source)
			assert.are.equal("tsm", Prices.best(book({ e("tsm", 100, 90 * DAY, "min"), e("auctionator", 300, 8 * DAY) }), data,
				2841, NOW).source)
			-- both fresh: the source order
			assert.are.equal("tsm", Prices.best(book({ e("tsm", 100, DAY, "min"), e("auctionator", 300, 0) }), data, 2841,
				NOW).source)
			-- the only price there is stays a price, however old
			assert.are.equal(100, Prices.best(book({ e("tsm", 100, 90 * DAY, "min") }), data, 2841, NOW).unit)
			-- without a clock nothing is old
			assert.are.equal("tsm", Prices.best(book({ e("tsm", 100, 90 * DAY, "min"), e("auctionator", 300, 0) }), data, 2841,
				nil).source)
		end)

	it("walks the order book of the entry the age rule picks", function()
		local DAY = 86400
		local old = { id = 2841, source = "scan", unit = 90, at = NOW - 8 * DAY, qty = 10,
			book = { { unit = 90, qty = 10 } } }
		local fresh = { id = 2841, source = "auctionator", unit = 80, at = NOW }
		-- the fresh Auctionator listing is the price, and it has no order book to walk
		assert.is_nil(Prices.walk(book({ old, fresh }), data, 2841, 5, NOW))
		assert.are.same({ cost = 450, base = 450, short = false }, Prices.walk(book({ old }), data, 2841, 5, NOW))
	end)

	it("says whether a price is old, and counts old prices in one warning", function()
		local DAY = 86400
		assert.is_false(Prices.isOld({ source = "tsm", at = NOW - 7 * DAY }, NOW))
		assert.is_true(Prices.isOld({ source = "tsm", at = NOW - 7 * DAY - 1 }, NOW))
		assert.is_true(Prices.isOld({ source = "scan", age = 8 * DAY }, nil)) -- an entry from Prices.best carries its age
		assert.is_true(Prices.isOld({ source = "auctionator", at = NOW - 8 * DAY }, NOW))
		-- a vendor's price and a client price do not move with the market
		assert.is_false(Prices.isOld({ source = "vendor", at = NOW - 400 * DAY }, NOW))
		assert.is_false(Prices.isOld({ source = "vendor", age = 400 * DAY, client = true }, NOW))
		assert.is_false(Prices.isOld(nil, NOW))
		assert.is_false(Prices.isOld({ source = "tsm" }, NOW))
		assert.are.equal("1 price is more than 7 days old.", Prices.oldWarning(1))
		assert.are.equal("2 prices are more than 7 days old.", Prices.oldWarning(2))
		assert.is_nil(Prices.oldWarning(0))
	end)

	it("says in the source cell when a TSM price is an average and no listing", function()
		assert.are.equal("tsm", Prices.sourceText({ source = "tsm", basis = "min" }))
		assert.are.equal("TSM recent", Prices.sourceText({ source = "tsm", basis = "recent" }))
		assert.are.equal("TSM market value", Prices.sourceText({ source = "tsm", basis = "market" }))
		assert.are.equal("TSM market value", Prices.sourceText({ source = "tsm" }))
		assert.are.equal("scan", Prices.sourceText({ source = "scan" }))
		assert.are.equal("-", Prices.sourceText(nil))
		assert.is_false(Prices.isAverage({ source = "tsm", basis = "min" }))
		assert.is_true(Prices.isAverage({ source = "tsm", basis = "recent" }))
		assert.is_false(Prices.isAverage({ source = "auctionator" }))
		assert.are.equal("3 prices are TSM averages, not listings.", Prices.averagesWarning(3))
		assert.are.equal("2 prices are TSM averages, not listings.", Prices.averagesWarning(2))
		assert.are.equal("1 price is a TSM average, not a listing.", Prices.averagesWarning(1))
		assert.is_nil(Prices.averagesWarning(0))
	end)

	it("never gives a TSM price an age: TSM does not say how old its data is (11.1)", function()
		local b = book({ { id = 2841, source = "tsm", unit = 50, at = NOW, basis = "min" } })
		assert.are.equal("TSM's last update", Prices.ageText(Prices.best(b, data, 2841, NOW), data))
		assert.are.equal("TSM's last update", Prices.ageText(Prices.best(b, data, 2841, NOW + 3600), data))
		-- asked long ago (a book saved at an earlier logout): the text says when, still no age of the data
		assert.are.equal("TSM's last update, asked 3d ago",
			Prices.ageText(Prices.best(b, data, 2841, NOW + 3 * 86400), data))
		assert.are.equal("TSM's last update", Prices.ageText({ source = "tsm", unit = 5 }, data))
		assert.are.same({ name = "Prices: tsm", note = "TSM's last update" }, Prices.cardSource("Prices: ", "tsm", 0))
		assert.are.same({ name = "Prices: tsm", note = "TSM's last update, asked 2d ago" },
			Prices.cardSource("Prices: ", "tsm", 2 * 86400 + 5))
		assert.are.same({ name = "Prices: scan", age = 60 }, Prices.cardSource("Prices: ", "scan", 60.9))
	end)

	it("sorts a merged book with tsm before auctionator, as the schema wants", function()
		local m = Prices.mergeBooks({ v = 1, at = 5, items = {
			{ id = 5, source = "auctionator", unit = 4, at = 1 },
			{ id = 5, source = "vendor", unit = 9, at = 1 },
		} }, { v = 1, at = 6, items = {
			{ id = 5, source = "tsm", unit = 3, at = 2, basis = "market", tsm = { market = 3, num = 2 } },
			{ id = 5, source = "scan", unit = 2, at = 2, qty = 1 },
		} })
		local order = {}
		for i, e in ipairs(m.items) do
			order[i] = e.source
		end
		assert.are.same({ "scan", "tsm", "auctionator", "vendor" }, order)
		assert.are.same({ market = 3, num = 2 }, m.items[2].tsm)
		assert.is_true(ns.Schema.validate("prices", m))
	end)

	it("treats a synthetic entry as the scan", function()
		local b = book({
			{ id = 2841, source = "auctionator", unit = 100, at = NOW },
			{ id = 2841, source = "synthetic", unit = 300, at = NOW - 3600 },
		})
		local e = Prices.best(b, data, 2841, NOW)
		assert.are.equal("synthetic", e.source)
		assert.are.equal(3600, e.age)
	end)

	it("returns the cheaper of market and vendor; the vendor wins ties", function()
		-- Weak Flux (2880): vendorSold, buy 100, vs 1
		local expensive = book({ { id = 2880, source = "scan", unit = 150, at = NOW } })
		local e = Prices.best(expensive, data, 2880, NOW)
		assert.are.equal("vendor", e.source)
		assert.are.equal(100, e.unit)
		local tie = book({ { id = 2880, source = "scan", unit = 100, at = NOW } })
		assert.are.equal("vendor", Prices.best(tie, data, 2880, NOW).source)
		local cheap = book({ { id = 2880, source = "scan", unit = 40, at = NOW } })
		assert.are.equal("scan", Prices.best(cheap, data, 2880, NOW).source)
	end)

	it("prices a vendor item from the client table when the book has no vendor entry, and says so", function()
		local e = Prices.best(nil, data, 2880, NOW)
		assert.are.equal("vendor", e.source)
		assert.are.equal(100, e.unit)
		assert.is_true(e.client)
		assert.are.equal(data.meta.bakedAt, e.at)
		assert.are.equal(NOW - data.meta.bakedAt, e.age)
		assert.are.equal("client price, vendor not confirmed", e.note)
		assert.are.equal("client data 1.60.1.70959", Prices.ageText(e, data))
	end)

	it("prefers a confirmed vendor entry in the book over the client price", function()
		local b = book({ { id = 2880, source = "vendor", unit = 90, at = NOW - 120 } })
		local e = Prices.best(b, data, 2880, NOW)
		assert.are.equal(90, e.unit)
		assert.is_nil(e.client)
		assert.are.equal("2m", Prices.ageText(e, data))
	end)

	it("gives the market price alone, whatever a vendor asks", function()
		-- a vendor the player visited sells Weak Flux for 90c, the auction house lists it at 300c
		local b = book({
			{ id = 2880, source = "vendor", unit = 90, at = NOW - 120 },
			{ id = 2880, source = "tsm", unit = 280, at = NOW - 60, basis = "min" },
			{ id = 2880, source = "scan", unit = 300, at = NOW - 60 },
		})
		local e = Prices.market(b, 2880, NOW)
		assert.are.same({ "scan", 300, 60 }, { e.source, e.unit, e.age })
		assert.are.equal(90, Prices.best(b, data, 2880, NOW).unit)
		-- a copy: the book's entry carries no age
		assert.is_nil(b.items[3].age)
		-- no market entry: nil, not the vendor's price, and never the client's
		assert.is_nil(Prices.market(book({ { id = 2880, source = "vendor", unit = 90, at = NOW } }), 2880, NOW))
		assert.is_nil(Prices.market(nil, 2880, NOW))
	end)

	it("divides the client buy price by the stack size and rounds", function()
		data.items[2880].buy = 205
		data.items[2880].vs = 20
		assert.are.equal(10, Prices.best(nil, data, 2880, NOW).unit)
		data.items[2880].vs = 0 -- max(1, vs)
		assert.are.equal(205, Prices.best(nil, data, 2880, NOW).unit)
	end)

	it("never prices an item with no buy price (fallback records are unknown, not free)", function()
		data.items[999001] = { n = "Fallback", sell = 0, buy = 0, vs = 0, q = 2, fb = true }
		data.vendorSold[999001] = true
		assert.is_nil(Prices.best(nil, data, 999001, NOW))
		assert.is_nil(Prices.best(nil, data, 123456789, NOW))
	end)

	it("returns nil for an item that is neither in the book nor sold by a vendor", function()
		assert.is_nil(Prices.best(book({}), data, 2841, NOW))
	end)

	it("does not change the book", function()
		local entry = { id = 2841, source = "scan", unit = 300, at = NOW - 60 }
		local b = book({ entry })
		Prices.best(b, data, 2841, NOW)
		assert.is_nil(entry.age)
	end)

	it("builds the optimiser's price table and vendor value", function()
		local b = book({ { id = 2841, source = "scan", unit = 300, at = NOW } })
		local t = Prices.table(b, data, { 2841, 2880, 2840, 777 }, NOW)
		assert.are.same({ [2841] = 300, [2880] = 100 }, t)
		assert.are.equal(50, Prices.vendorValue(data, 2841))
		assert.are.equal(0, Prices.vendorValue(data, 777))
	end)

	it("reports supply: unknown without qty, thin when more is needed than listed", function()
		assert.are.equal("unknown", Prices.supply({ unit = 1 }, 5))
		assert.are.equal("unknown", Prices.supply(nil, 5))
		assert.are.equal("thin", Prices.supply({ unit = 1, qty = 4 }, 5))
		assert.are.equal("ok", Prices.supply({ unit = 1, qty = 5 }, 5))
	end)

	-- Stretch item 1: what a quantity costs when the order book is walked row by row.
	describe("walk", function()
		local ID = 990900 -- no client vendor price in data-mini

		local function scan(rows, unit)
			return { id = ID, source = "scan", unit = unit or rows[1].unit, at = NOW, qty = 1000, book = rows }
		end

		it("is nil without an order book, for an unknown item and for a need of nothing", function()
			assert.is_nil(Prices.walk(book({ { id = ID, source = "scan", unit = 10, at = NOW, qty = 5 } }), data, ID, 3))
			assert.is_nil(Prices.walk(book({ { id = ID, source = "auctionator", unit = 10, at = NOW } }), data, ID, 3))
			assert.is_nil(Prices.walk(book({}), data, ID, 3))
			assert.is_nil(Prices.walk(nil, data, ID, 3))
			assert.is_nil(Prices.walk(book({ scan({ { unit = 10, qty = 5 } }) }), data, ID, 0))
			assert.is_nil(Prices.walk(book({ scan({ { unit = 10, qty = 5 } }) }), data, ID, 0 / 0))
			assert.is_nil(Prices.walk(book({ scan({ { unit = 10, qty = 5 } }) }), data, ID, "3"))
			assert.is_nil(Prices.walk(book({ scan({ { unit = 10, qty = 5 } }) }), data, ID, math.huge))
		end)

		it("costs the unit price while the cheapest row covers the need", function()
			local w = Prices.walk(book({ scan({ { unit = 10, qty = 5 }, { unit = 30, qty = 5 } }) }), data, ID, 5)
			assert.are.same({ cost = 50, base = 50, short = false }, w)
		end)

		it("moves up the rows once a row is used up, also for a fractional need", function()
			local b = book({ scan({ { unit = 10, qty = 5 }, { unit = 30, qty = 5 }, { unit = 100, qty = 50 } }) })
			assert.are.same({ cost = 5 * 10 + 5 * 30 + 2 * 100, base = 120, short = false }, Prices.walk(b, data, ID, 12))
			local w = Prices.walk(b, data, ID, 6.5)
			assert.is_true(math.abs(w.cost - (50 + 1.5 * 30)) < 1e-9)
			assert.is_true(math.abs(w.base - 65) < 1e-9)
		end)

		it("prices what the book does not list at its last row and says the book ran short", function()
			local w = Prices.walk(book({ scan({ { unit = 10, qty = 5 }, { unit = 30, qty = 5 } }) }), data, ID, 14)
			assert.are.same({ cost = 50 + 150 + 4 * 30, base = 140, short = true }, w)
		end)

		it("stops climbing at the vendor's price, which has no limit", function()
			local b = book({
				scan({ { unit = 10, qty = 5 }, { unit = 30, qty = 5 }, { unit = 100, qty = 50 } }),
				{ id = ID, source = "vendor", unit = 40, at = NOW },
			})
			assert.are.same({ cost = 50 + 150 + 10 * 40, base = 200, short = false }, Prices.walk(b, data, ID, 20))
		end)

		it("is nil when the vendor is no dearer than the market, as the vendor price is then the one used", function()
			local b = book({
				scan({ { unit = 10, qty = 5 }, { unit = 30, qty = 5 } }),
				{ id = ID, source = "vendor", unit = 10, at = NOW },
			})
			assert.is_nil(Prices.walk(b, data, ID, 8))
		end)

		it("skips rows that are not usable and never raises on a broken book", function()
			local b = book({ scan({ { unit = 10, qty = 0 }, "x", { unit = "a", qty = 3 }, { unit = 10, qty = -5 },
				{ unit = 0.5, qty = 3 }, { unit = 20, qty = 4 } }, 10) })
			assert.are.same({ cost = 60, base = 30, short = false }, Prices.walk(b, data, ID, 3))
			assert.is_nil(Prices.walk(book({ scan({ "x", { qty = 3 } }, 10) }), data, ID, 3))
		end)
	end)

	it("merges two books by (id, source), the newer observation wins, sorted for the schema", function()
		local a = { v = 1, at = 100, realm = "Realm", items = {
			{ id = 5, source = "scan", unit = 10, at = 90, qty = 3 },
			{ id = 2, source = "auctionator", unit = 7, at = 50 },
		} }
		local b = { v = 1, at = 200, items = {
			{ id = 5, source = "scan", unit = 12, at = 150, qty = 9 },
			{ id = 5, source = "auctionator", unit = 4, at = 10 },
			{ id = 2, source = "auctionator", unit = 8, at = 40 },
		} }
		local m = Prices.mergeBooks(a, b)
		assert.are.equal(200, m.at)
		assert.are.equal("Realm", m.realm)
		assert.are.equal(3, #m.items)
		assert.are.same({ 2, "auctionator", 7 }, { m.items[1].id, m.items[1].source, m.items[1].unit })
		assert.are.same({ 5, "scan", 12 }, { m.items[2].id, m.items[2].source, m.items[2].unit })
		assert.are.same({ 5, "auctionator" }, { m.items[3].id, m.items[3].source })
		assert.is_true(ns.Schema.validate("prices", m))
		assert.is_nil(Prices.mergeBooks(nil, nil))
		assert.are.equal(1, #Prices.mergeBooks(a, nil).items - 1)
	end)
end)
