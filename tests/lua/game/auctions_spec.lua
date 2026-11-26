local S = require("tests.lua.stub.support")

-- The player's own auctions (contract 9.3, 5.2): the snapshot part `auctions`. Listen only: the addon reads what
-- the client has loaded when OWNED_AUCTIONS_UPDATED fires while the auction house is open. It never asks the
-- server for the list, and never posts, cancels, bids or buys.

local PROTECTED = { "CancelAuction", "ConfirmPostCommodity", "ConfirmPostItem", "PlaceBid", "PostCommodity",
	"PostItem", "StartCommoditiesPurchase" }

local function part(w)
	local snap = assert(w.ns.Snapshot.build({}))
	local ok, errors = w.ns.Schema.validate("snapshot", snap)
	assert(ok, errors and errors[1] and (errors[1].path .. ": " .. errors[1].message))
	return snap.auctions
end

local function stored(w)
	local rec = S.db(w).chars[S.KEY]
	return rec and rec.auctions
end

-- The auction house is open and the list of the player's auctions has just arrived.
local function arrive(w)
	w.auction.ownedUpdated()
	w:advance(0.4)
end

describe("Capture: the player's own auctions", function()
	local w

	before_each(function()
		w = S.auctionLogin()
	end)

	it("starts with no capture and says so in /oracle help", function()
		assert.are.equal("never", w.ns.Capture.status.auctions)
		local text = table.concat(w.ns.Slash.helpCard().sections[4].lines, "\n")
		assert.is_truthy(text:find("Captures: auctions never.", 1, true))
	end)

	it("registers the client's own event for the list and none that failed", function()
		assert.is_true(S.contains(w.ns.Capture.EVENTS, "OWNED_AUCTIONS_UPDATED"))
		assert.is_true(S.contains(w.ns.Capture.EVENTS, "AUCTION_HOUSE_SHOW"))
		assert.is_true(S.contains(w.ns.Capture.EVENTS, "AUCTION_HOUSE_CLOSED"))
		assert.are.same({}, w.ns.Safe.failedEvents())
	end)

	it("reads the list 0.3 s after it arrives: item, count, price per single item, bid and time left", function()
		w:enableOwnedAuctions()
		w.auction.ownedUpdated()
		w:advance(0.2)
		assert.is_nil(stored(w))
		w:advance(0.2)
		local want = { at = S.NOW, items = {
			{ id = 2840, count = 20, unit = 50, timeLeft = 7200 },
			{ id = 2841, count = 1, unit = 450, bid = 300, timeLeft = 600 },
		} }
		assert.are.same(want, stored(w))
		assert.are.same(want, part(w))
		assert.are.equal("captured 2 auctions", w.ns.Capture.status.auctions)
		local text = table.concat(w.ns.Slash.helpCard().sections[4].lines, "\n")
		assert.is_truthy(text:find("Captures: auctions captured 2 auctions.", 1, true))
	end)

	it("puts the part into the saved snapshot when the auction house closes and keeps its age afterwards", function()
		w:enableOwnedAuctions()
		local before = S.db(w).snapshots[S.KEY]
		arrive(w)
		-- a read stores the record and saves nothing; the close saves once (9.3)
		assert.are.equal(before, S.db(w).snapshots[S.KEY])
		assert.is_true(w.ns.Snapshot.unsaved())
		w.auction.close()
		assert.is_false(w.ns.Snapshot.unsaved())
		local kind, payload = w.ns.Codec.decode(S.db(w).snapshots[S.KEY], "snap")
		assert.are.equal("snap", kind)
		assert.are.equal(S.NOW, payload.auctions.at)
		assert.are.equal(2, #payload.auctions.items)
		w.epoch = S.NOW + 7200
		assert.are.equal(S.NOW, part(w).at)
	end)

	describe("and the save that skips what did not change (9.7)", function()
		local function saved()
			return S.db(w).snapshots[S.KEY]
		end

		local function seq()
			return S.db(w).chars[S.KEY].seq
		end

		local function fingerprint()
			return w.ns.Snapshot.fingerprint(assert(w.ns.Snapshot.build({})))
		end

		-- One visit to the auction house: the list arrives, is read, and the window closes.
		local function visit()
			w.auction.open()
			arrive(w)
			w.auction.close()
		end

		it("the part counts in the fingerprint, and the time of its read does not", function()
			local without = fingerprint()
			w:enableOwnedAuctions()
			arrive(w)
			local with = fingerprint()
			assert.are_not.equal(without, with)
			w.epoch = S.NOW + 600
			arrive(w) -- the same list read ten minutes later: only `at` differs
			assert.are.equal(S.NOW + 600, stored(w).at)
			assert.are.equal(with, fingerprint())
		end)

		it("an unchanged list read again is not saved again", function()
			w:enableOwnedAuctions()
			visit()
			local text, n = saved(), seq()
			assert.are.equal(S.NOW, select(2, w.ns.Codec.decode(text, "snap")).auctions.at)
			w.epoch = S.NOW + 600
			visit()
			assert.are.equal(S.NOW + 600, stored(w).at) -- it was read
			assert.are.equal(text, saved()) -- and the saved text is the one from before
			assert.are.equal(n, seq())
			local _, _, _, changed = w.ns.Snapshot.save()
			assert.is_false(changed)
		end)

		for name, change in pairs({
			["a new auction"] = function(rows)
				rows[#rows + 1] = { id = 2842, qty = 5, buyout = 500, timeLeftSeconds = 7200 }
			end,
			["an auction that is gone"] = function(rows)
				table.remove(rows, 1)
			end,
			["another price"] = function(rows)
				rows[1].buyout = 980
			end,
			["another count"] = function(rows)
				rows[1].qty = 19
			end,
			["another bid"] = function(rows)
				rows[2].bid = 320
			end,
			["another time left"] = function(rows)
				rows[1].timeLeftSeconds = 6600
			end,
		}) do
			it("a changed list is saved: " .. name, function()
				local o = w:enableOwnedAuctions()
				visit()
				local text, n, print = saved(), seq(), fingerprint()
				change(o.rows)
				w.epoch = S.NOW + 600
				visit()
				assert.are_not.equal(print, fingerprint())
				assert.are_not.equal(text, saved())
				assert.are.equal(n + 1, seq())
				local payload = select(2, w.ns.Codec.decode(saved(), "snap"))
				assert.are.same(part(w), payload.auctions)
			end)
		end

		it("the flags of the part count too", function()
			local o = w:enableOwnedAuctions()
			arrive(w)
			local print = fingerprint()
			o.full = false
			arrive(w)
			assert.is_true(stored(w).partial)
			assert.are_not.equal(print, fingerprint())
		end)

		it("a close in combat saves nothing, and the logout save holds the part", function()
			w:enableOwnedAuctions()
			arrive(w)
			local before = saved()
			w.state.combat = true
			w.auction.close()
			assert.are.equal(before, saved())
			assert.is_true(w.ns.Snapshot.unsaved())
			w.state.combat = false
			w:fire("PLAYER_LOGOUT")
			assert.are.equal(2, #select(2, w.ns.Codec.decode(saved(), "snap")).auctions.items)
		end)

		it("a close with nothing read saves nothing", function()
			local encode, encodes = w.ns.Codec.encode, 0
			w.ns.Codec.encode = function(...)
				encodes = encodes + 1
				return encode(...)
			end
			local before = saved()
			w.auction.close()
			assert.are.equal(before, saved())
			assert.are.equal(0, encodes)
		end)
	end)

	it("the unit is the buyout divided by the quantity, rounded, and never below 1 copper", function()
		w:enableOwnedAuctions({ rows = {
			{ id = 10, qty = 3, buyout = 100 }, -- 33.33
			{ id = 11, qty = 3, buyout = 101 }, -- 33.67
			{ id = 12, qty = 200, buyout = 50 }, -- 0.25
			{ id = 13, qty = 1, buyout = 12345 },
		} })
		arrive(w)
		local units = {}
		for i, row in ipairs(stored(w).items) do
			units[i] = row.unit
		end
		assert.are.same({ 33, 34, 1, 12345 }, units)
	end)

	it("keeps a row without a buyout with its bid only, and a row with neither as item and count", function()
		w:enableOwnedAuctions({ rows = {
			{ id = 10, qty = 4, bid = 200 },
			{ id = 11, qty = 2 },
			{ id = 12, qty = 1, buyout = 0, bid = 70 },
		} })
		arrive(w)
		assert.are.same({ { id = 10, count = 4, bid = 50 }, { id = 11, count = 2 }, { id = 12, count = 1, bid = 70 } },
			stored(w).items)
		assert.is_nil(stored(w).partial)
		assert.is_table(part(w))
	end)

	it("leaves out auctions that have sold and are only waiting for the money", function()
		w:enableOwnedAuctions({ rows = {
			{ id = 10, qty = 1, buyout = 100, status = 1 },
			{ id = 11, qty = 1, buyout = 200, status = 0 },
		} })
		arrive(w)
		assert.are.same({ { id = 11, count = 1, unit = 200 } }, stored(w).items)
		assert.are.equal("captured 1 auctions (1 sold)", w.ns.Capture.status.auctions)
	end)

	it("keeps every auction of an item as its own row, sorted by item, then price", function()
		w:enableOwnedAuctions({ rows = {
			{ id = 30, qty = 1, buyout = 900 },
			{ id = 20, qty = 5, buyout = 500 },
			{ id = 30, qty = 1, buyout = 700 },
			{ id = 20, qty = 1, bid = 40 },
			{ id = 20, qty = 5, buyout = 250 },
		} })
		arrive(w)
		assert.are.same({
			{ id = 20, count = 5, unit = 50 },
			{ id = 20, count = 5, unit = 100 },
			{ id = 20, count = 1, bid = 40 },
			{ id = 30, count = 1, unit = 700 },
			{ id = 30, count = 1, unit = 900 },
		}, stored(w).items)
		assert.is_table(part(w))
	end)

	it("reads again when the list changes while the auction house is open", function()
		local o = w:enableOwnedAuctions()
		arrive(w)
		o.rows[#o.rows + 1] = { id = 2842, qty = 2, buyout = 600 }
		arrive(w)
		assert.are.equal(3, #stored(w).items)
	end)

	it("an empty list that is complete says the player has no auctions", function()
		w:enableOwnedAuctions({ rows = {} })
		arrive(w)
		assert.are.same({ at = S.NOW, items = {} }, stored(w))
		assert.are.same({ at = S.NOW, items = {} }, part(w))
		assert.are.equal("captured 0 auctions", w.ns.Capture.status.auctions)
	end)

	it("an empty list that has not loaded keeps what it had", function()
		local o = w:enableOwnedAuctions()
		arrive(w)
		o.rows, o.full = {}, false
		arrive(w)
		assert.are.equal(2, #stored(w).items)
		assert.are.equal("skipped: your auctions have not loaded yet", w.ns.Capture.status.auctions)
	end)

	it("says partial when the client holds only part of the list", function()
		w:enableOwnedAuctions({ full = false })
		arrive(w)
		assert.is_true(stored(w).partial)
		assert.is_true(part(w).partial)
		assert.is_nil(stored(w).truncated)
		assert.is_nil(part(w).truncated)
		assert.are.equal("captured 2 auctions (the client holds only part of the list)", w.ns.Capture.status.auctions)
	end)

	it("stops at 200 rows, the lowest item ids, and says so", function()
		local rows = {}
		for i = 1, 230 do
			rows[i] = { id = 5000 - i, qty = 1, buyout = 100 + i }
		end
		w:enableOwnedAuctions({ rows = rows })
		arrive(w)
		assert.are.equal(200, #stored(w).items)
		assert.are.equal(4770, stored(w).items[1].id)
		-- the addon's own limit is `truncated`; `partial` is for a list the game did not hand over whole
		assert.is_true(stored(w).truncated)
		assert.is_nil(stored(w).partial)
		assert.are.equal(200, #part(w).items)
		assert.is_true(part(w).truncated)
		assert.is_nil(part(w).partial)
		assert.are.equal("captured 200 auctions (the first 200 of 230)", w.ns.Capture.status.auctions)
	end)

	it("looks at 2,000 rows and says truncated when the list is longer, also when under 200 of them are up", function()
		local function listOf(n)
			local rows = {}
			for i = 1, n do
				-- the first 1,900 are sold and wait for their money; the rest are up
				rows[i] = { id = 10000 + i, qty = 1, buyout = 100, status = i <= 1900 and 1 or 0 }
			end
			return rows
		end
		local o = w:enableOwnedAuctions({ rows = listOf(2001) })
		arrive(w)
		assert.are.equal(2000, o.calls.GetOwnedAuctionInfo)
		assert.are.equal(100, #stored(w).items)
		assert.are.equal(12000, stored(w).items[100].id)
		assert.is_true(stored(w).truncated)
		assert.is_true(part(w).truncated)
		assert.is_nil(stored(w).partial)
		-- exactly 2,000 rows are all looked at
		o.rows = listOf(2000)
		arrive(w)
		assert.are.equal(100, #stored(w).items)
		assert.is_nil(stored(w).truncated)
		assert.is_nil(part(w).truncated)
	end)

	it("skips a row it cannot read and says how many", function()
		w:enableOwnedAuctions({ rows = {
			{ id = 10, qty = 1, buyout = 100 },
			{ raises = true },
			{ raw = "text" },
			{ raw = { itemKey = w:secretTable({ itemID = 11 }), quantity = 1, buyoutAmount = 5, status = 0 } },
			{ raw = { itemKey = { itemID = 12 }, quantity = w:secret(1), buyoutAmount = 5, status = 0 } },
			{ raw = { itemKey = { itemID = 13 }, quantity = 1, buyoutAmount = w:secret(5), status = 0 } },
			{ id = 0, qty = 1, buyout = 100 },
			{ id = 14, qty = 0, buyout = 100 },
			{ id = 15, qty = 1.5, buyout = 100 },
			{ id = 16, qty = 1, buyout = 200 },
		} })
		assert.has_no.errors(function()
			arrive(w)
		end)
		assert.are.same({ { id = 10, count = 1, unit = 100 }, { id = 16, count = 1, unit = 200 } }, stored(w).items)
		assert.is_true(stored(w).partial)
		assert.are.equal("captured 2 auctions (partial: 8 could not be read)", w.ns.Capture.status.auctions)
	end)

	it("a price or a time that cannot be real is left out, the row stays", function()
		w:enableOwnedAuctions({ rows = {
			{ id = 10, qty = 1, buyout = "100", bid = -5, timeLeftSeconds = -1 },
			{ id = 11, qty = 1, buyout = 0 / 0, bid = 1 / 0, timeLeftSeconds = 12.7 },
		} })
		arrive(w)
		assert.are.same({ { id = 10, count = 1 }, { id = 11, count = 1, timeLeft = 12 } }, stored(w).items)
		assert.is_table(part(w))
	end)

	it("ignores the event while the auction house is not open", function()
		w:enableOwnedAuctions()
		w.auction.close()
		arrive(w)
		assert.is_nil(stored(w))
		assert.are.equal("never", w.ns.Capture.status.auctions)
	end)

	it("reads nothing when the auction house closes before the delay is over", function()
		w:enableOwnedAuctions()
		w.auction.ownedUpdated()
		w:advance(0.1)
		w.auction.close()
		w:advance(0.5)
		assert.is_nil(stored(w))
	end)

	it("reads nothing in combat", function()
		local o = w:enableOwnedAuctions()
		w.state.combat = true
		arrive(w)
		assert.is_nil(stored(w))
		assert.are.equal("skipped: in combat", w.ns.Capture.status.auctions)
		assert.are.equal(0, o.calls.GetOwnedAuctionInfo)
	end)

	it("says that the client has no owned-auction functions, and stores nothing", function()
		arrive(w)
		assert.is_nil(stored(w))
		assert.are.equal("skipped: this client has no owned-auction functions", w.ns.Capture.status.auctions)
		assert.is_nil(part(w))
	end)

	it("a count that is not a whole number stores nothing", function()
		local o = w:enableOwnedAuctions()
		for _, bad in ipairs({ "2", -1, 1.5 }) do
			o.count = bad
			arrive(w)
			assert.is_nil(stored(w))
			assert.are.equal("skipped: the list of your auctions is not readable", w.ns.Capture.status.auctions)
		end
		o.count = function() error("boom") end
		assert.has_no.errors(function()
			arrive(w)
		end)
		assert.is_nil(stored(w))
	end)

	describe("listen only", function()
		it("never reaches for a function that asks the server, posts, cancels, bids or buys", function()
			w:enableOwnedAuctions()
			arrive(w)
			w.auction.close()
			assert.are.same({}, w.auction.forbidden)
			assert.are.same({}, w.ns.Safe.undeclared())
		end)

		it("the manifest holds the three readers and none of the protected functions", function()
			local listed = {}
			for _, name in ipairs(w.ns.Safe.manifest.namespaced.C_AuctionHouse) do
				listed[name] = true
			end
			for _, name in ipairs({ "GetNumOwnedAuctions", "GetOwnedAuctionInfo", "HasFullOwnedAuctionResults" }) do
				assert.is_true(listed[name], name)
			end
			for _, name in ipairs(PROTECTED) do
				assert.is_nil(listed[name], name)
			end
			assert.is_nil(listed.QueryOwnedAuctions)
			for name in pairs(listed) do
				assert.is_nil(name:find("^Post") or name:find("^Cancel") or name:find("^Confirm") or name:find("^PlaceBid")
					or name:find("Purchase"), name)
			end
		end)

		it("calls each reader and nothing else of the auction house", function()
			local o = w:enableOwnedAuctions()
			local before = #w.auction.sent
			arrive(w)
			assert.are.equal(1, o.calls.GetNumOwnedAuctions)
			assert.are.equal(2, o.calls.GetOwnedAuctionInfo)
			assert.are.equal(1, o.calls.HasFullOwnedAuctionResults)
			assert.are.equal(before, #w.auction.sent)
		end)
	end)

	describe("the stored record", function()
		it("drops rows of a wrong shape when the part is built", function()
			S.db(w).chars[S.KEY] = { auctions = { at = S.NOW - 5, items = {
				{ id = 30, count = 1, unit = 9 },
				{ id = 10, count = 2, unit = 4, bid = 3, timeLeft = 60, owner = "Somebody" },
				"text",
				{ id = 0, count = 1, unit = 9 },
				{ id = 12, count = 0, unit = 9 },
				{ id = 13, count = 1, unit = 0.5, bid = "x", timeLeft = -1 },
			} } }
			assert.are.same({ at = S.NOW - 5, items = {
				{ id = 10, count = 2, unit = 4, bid = 3, timeLeft = 60 },
				{ id = 13, count = 1 },
				{ id = 30, count = 1, unit = 9 },
			} }, part(w))
		end)

		it("a record without a time or a list is no part", function()
			S.db(w).chars[S.KEY] = { auctions = { items = {} } }
			assert.is_nil(part(w))
			S.db(w).chars[S.KEY] = { auctions = { at = S.NOW } }
			assert.is_nil(part(w))
			S.db(w).chars[S.KEY] = { auctions = "text" }
			assert.is_nil(part(w))
		end)

		it("cuts a stored list at 200 rows", function()
			local items = {}
			for i = 1, 260 do
				items[i] = { id = i, count = 1, unit = 5 }
			end
			S.db(w).chars[S.KEY] = { auctions = { at = S.NOW, items = items } }
			local p = part(w)
			assert.are.equal(200, #p.items)
			assert.is_true(p.truncated)
			assert.is_nil(p.partial)
			S.db(w).chars[S.KEY].auctions.partial = true
			assert.are.same({ true, true }, { part(w).truncated, part(w).partial })
		end)
	end)

	describe("in the snapshot", function()
		it("a compact snapshot leaves the part out and says so", function()
			w:enableOwnedAuctions()
			arrive(w)
			local compact = w.ns.Snapshot.build({ compact = true })
			assert.is_nil(compact.auctions)
			assert.is_true(S.contains(compact.omitted, "auctions"))
		end)

		it("a character without the part says nothing about it in a compact snapshot", function()
			assert.is_false(S.contains(w.ns.Snapshot.build({ compact = true }).omitted, "auctions"))
		end)

		-- The order of 9.7: guildBank, bank, mail, auctions, others, ... A full bank, guild bank and mailbox, 200
		-- auctions and one other character; the finished quests set how much has to go.
		describe("the copy text that is too long gives the part up in its place", function()
			local function rows(n, first)
				local items = {}
				for i = 1, n do
					items[i] = { id = first + i, count = 1 }
				end
				return items
			end

			local function copied(quests)
				local tabs, auctions, done = {}, {}, {}
				for tab = 1, 8 do
					tabs[tab] = { at = S.NOW, items = rows(125, 30000 + tab * 1000) }
				end
				for i = 1, 200 do
					auctions[i] = { id = 60000 + i, count = 20, unit = 123456, bid = 100000, timeLeft = 172800 }
				end
				S.db(w).chars[S.KEY] = {
					bank = { at = S.NOW, items = rows(600, 40000) },
					guildBank = { tabs = tabs },
					mail = { at = S.NOW, mails = 50, money = 1, items = rows(200, 50000) },
					auctions = { at = S.NOW, items = auctions },
				}
				S.db(w).chars["Synthetic-Bankalt"] = { about = { name = "Bankalt", realm = "Synthetic", class = "MAGE",
					level = 5, professions = {}, at = S.NOW } }
				for i = 1, quests do
					done[i] = 100000 + i
				end
				w.state.completed = done
				local text, snap = w.ns.Snapshot.encode({ forCopy = true })
				assert.is_true(#text <= 65535)
				local kind, payload = w.ns.Codec.decode(text, "snap")
				assert.are.equal("snap", kind)
				assert.are.same(snap.omitted, payload.omitted)
				return payload
			end

			it("after the guild bank, the bank and the mail: it stays while giving those up is enough", function()
				local snap = copied(4900)
				assert.are.same({ "bank", "guildBank", "mail" }, snap.omitted)
				assert.are.equal(200, #snap.auctions.items)
			end)

			it("before the other characters: it goes next, and they stay", function()
				local snap = copied(5200)
				assert.are.same({ "auctions", "bank", "guildBank", "mail" }, snap.omitted)
				assert.is_nil(snap.auctions)
				assert.are.equal(1, #snap.others.list)
				assert.are.equal(5200, #snap.quests.completed)
			end)

			it("the saved snapshot keeps it", function()
				copied(5200)
				assert(w.ns.Snapshot.copyText())
				local _, kept = w.ns.Codec.decode(S.db(w).snapshots[S.KEY], "snap")
				assert.is_nil(kept.omitted)
				assert.are.equal(200, #kept.auctions.items)
			end)
		end)
	end)
end)
