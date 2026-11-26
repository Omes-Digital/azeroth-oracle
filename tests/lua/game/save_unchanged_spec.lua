local S = require("tests.lua.stub.support")

-- One save, and only when something changed (contract 9.7). The snapshot has a fingerprint of its content that
-- leaves out the times and the sequence number. A save whose fingerprint equals the saved one keeps the saved
-- record and its `seq` as they are: when the bank, the mailbox or the guild bank closes, after a capture, and for
-- the Refresh button. The logout save and the copy box write a text with the times of now in any case, and count
-- `seq` up only for new content.

describe("Snapshot: saving only what changed", function()
	local w

	local function decoded(text)
		local kind, payload = w.ns.Codec.decode(text, "snap")
		assert.are.equal("snap", kind)
		return payload
	end

	local function saved()
		return S.db(w).snapshots[S.KEY]
	end

	local function countEncodes()
		local counter = { n = 0 }
		local encode = w.ns.Codec.encode
		w.ns.Codec.encode = function(...)
			counter.n = counter.n + 1
			return encode(...)
		end
		return counter
	end

	-- A copy of a table whose keys were set in another order.
	local function reordered(v)
		if type(v) ~= "table" then
			return v
		end
		local keys = {}
		for k in pairs(v) do
			keys[#keys + 1] = k
		end
		table.sort(keys, function(a, b)
			if type(a) ~= type(b) then
				return type(a) > type(b)
			end
			return a > b
		end)
		local out = {}
		for _, k in ipairs(keys) do
			out[k] = reordered(v[k])
		end
		return out
	end

	before_each(function()
		w = S.login()
	end)

	describe("the fingerprint", function()
		local function print_(opts)
			return w.ns.Snapshot.fingerprint(assert(w.ns.Snapshot.build(opts or {})))
		end

		it("is a short text", function()
			local fp = print_()
			assert.are.equal("string", type(fp))
			assert.is_true(#fp >= 8 and #fp <= 40, fp)
			assert.is_nil(fp:find("[^%w%.]"), fp)
		end)

		it("is the same at another time and with another sequence number", function()
			local first = print_()
			w.epoch = w.epoch + 86400
			assert.are.equal(first, print_())
			assert.are.equal(first, print_({ seq = 41 }))
		end)

		it("does not depend on the order in which a table was filled", function()
			w:enableXp()
			w:enableReputation()
			local snap = assert(w.ns.Snapshot.build({}))
			assert.are.equal(w.ns.Snapshot.fingerprint(snap), w.ns.Snapshot.fingerprint(reordered(snap)))
		end)

		it("is another one when money, the zone, a bag, a quest or the experience changed", function()
			local x = w:enableXp()
			local seen = { [print_()] = true }
			local function changed(what)
				local fp = print_()
				assert.is_nil(seen[fp], what)
				seen[fp] = true
			end
			w.state.money = w.state.money + 1
			changed("money")
			w.state.zoneText, w.state.mapName = "Elsewhere", "Elsewhere"
			changed("zone")
			x.xp = x.xp + 1
			changed("experience")
			x.resting = false
			changed("resting")
			w.state.level = w.state.level + 1
			changed("level")
		end)

		it("is another one when a stored record changed, and the same when only its time did", function()
			assert(w.ns.Snapshot.build({}))
			local chars = w.ns.Snapshot.chars(S.KEY, true)
			chars.bank = { at = S.NOW - 50, items = { { id = 2841, count = 14 } } }
			local first = print_()
			chars.bank.at = S.NOW - 10
			assert.are.equal(first, print_())
			chars.bank.items[1].count = 15
			local second = print_()
			assert.are_not.equal(first, second)
			chars.bank.items[2] = { id = 2842, count = 1 }
			assert.are_not.equal(second, print_())
		end)

		it("tells a value from the same value under another name, and a list from its reverse", function()
			local F = w.ns.Snapshot.fingerprint
			assert.are_not.equal(F({ a = 1, b = 2 }), F({ a = 2, b = 1 }))
			assert.are_not.equal(F({ list = { 1, 2 } }), F({ list = { 2, 1 } }))
			assert.are_not.equal(F({ a = "1" }), F({ a = 1 }))
			assert.are_not.equal(F({ a = true }), F({ a = 1 }))
			assert.are_not.equal(F({ a = { b = 1 } }), F({ a = 1, b = 1 }))
			assert.are_not.equal(F({ a = "xy" }), F({ a = "yx" }))
			assert.are.equal(F({ a = 1, at = 5, part = { at = 6, n = 1 } }), F({ a = 1, at = 9, part = { at = 7, n = 1 } }))
			-- savedAt and seq are left out at the top only: deeper they would be content
			assert.are.equal(F({ a = 1, savedAt = 5, seq = 1 }), F({ a = 1, savedAt = 6, seq = 2 }))
			assert.are_not.equal(F({ a = { seq = 1 } }), F({ a = { seq = 2 } }))
		end)

		-- Each pair below had one fingerprint while every row counted the same wherever it sat.
		it("sees a row that moved from one inner list to another", function()
			local F = w.ns.Snapshot.fingerprint
			local function tabs(first, second)
				return { v = 1, guildBank = { tabs = { { tab = 1, items = first }, { tab = 2, items = second } } } }
			end
			assert.are_not.equal(
				F(tabs({ { id = 100, count = 5 }, { id = 200, count = 3 } }, { { id = 300, count = 1 }, { id = 400, count = 2 } })),
				F(tabs({ { id = 200, count = 3 } }, { { id = 100, count = 5 }, { id = 300, count = 1 }, { id = 400, count = 2 } })))
		end)

		it("sees two values that changed places between two inner lists", function()
			local F = w.ns.Snapshot.fingerprint
			local function tabs(a, b)
				return { guildBank = { tabs = {
					{ tab = 1, items = { { id = 1, count = 5 }, { id = 2, count = a } } },
					{ tab = 2, items = { { id = 3, count = b }, { id = 4, count = 1 } } } } } }
			end
			assert.are_not.equal(F(tabs(8, 20)), F(tabs(20, 8)))
			local function recipes(a, b)
				return { recipes = { bySkillLine = {
					{ skillLine = 164, known = { { spell = 1, difficulty = "green" }, { spell = 2, difficulty = a } } },
					{ skillLine = 171, known = { { spell = 3, difficulty = b }, { spell = 4, difficulty = "grey" } } } } } }
			end
			assert.are_not.equal(F(recipes("orange", "yellow")), F(recipes("yellow", "orange")))
		end)

		it("sees a quest that moved from one step of a guide to the next", function()
			local F = w.ns.Snapshot.fingerprint
			local function guide(first, second)
				return { guide = { steps = { { els = { { tag = "accept" }, { tag = "turnin", quest = first } } },
					{ els = { { tag = "goto", quest = second } } } } } }
			end
			assert.are_not.equal(F(guide(94946, nil)), F(guide(nil, 94946)))
		end)

		it("tells two texts apart that differ only after their 64th byte", function()
			local F = w.ns.Snapshot.fingerprint
			local base = string.rep("a", 100)
			local function named(name)
				return F({ v = 3, guide = { name = name } })
			end
			assert.are_not.equal(named(base .. "x"), named(base .. "y"))
			assert.are_not.equal(named(base .. "x"), named(string.rep("a", 64) .. "b" .. string.rep("a", 36)))
			assert.are_not.equal(named(string.rep("a", 128)), named(string.rep("a", 129)))
			assert.are_not.equal(named(string.rep("a", 64) .. "b"), named(string.rep("a", 64) .. "c"))
		end)

		it("needs both of its sums: two whole numbers that one sum alone cannot tell apart", function()
			local F = w.ns.Snapshot.fingerprint
			local M1, M2 = 4294967291, 4294967279
			local function sum(text, n)
				local a, b = text:match("^(%d+)%.(%d+)$")
				return n == 1 and a or b
			end
			-- the same remainder for the first prime, and for the second
			local one, other = F({ a = 5 }), F({ a = 5 + M1 })
			assert.are.equal(sum(one, 1), sum(other, 1))
			assert.are_not.equal(sum(one, 2), sum(other, 2))
			one, other = F({ a = 5 }), F({ a = 5 + M2 })
			assert.are.equal(sum(one, 2), sum(other, 2))
			assert.are_not.equal(sum(one, 1), sum(other, 1))
			-- and the pair of each prime for which a whole number counts the same on its own
			assert.are_not.equal(F({ a = 7 }), F({ a = M1 - 65610 - 7 }))
			assert.are_not.equal(F({ a = 7 }), F({ a = M2 - 69080 - 7 }))
			assert.are_not.equal(F({ list = { 7 } }), F({ list = { M1 - 65610 - 7 } }))
		end)

		it("tells whole numbers, fractions and their texts apart", function()
			local F = w.ns.Snapshot.fingerprint
			local seen = {}
			for _, v in ipairs({ 0, 1, -1, 2, 16, 17, 18, 19, 23, 29, 1.5, 2.5, -1.5, 2147483647, 2147483648, 4294967291,
				4294967292, 8999999999999999, "0", "1", "1.5", "17", true, false }) do
				local print_ = F({ a = v })
				assert.is_nil(seen[print_], tostring(v) .. " and " .. tostring(seen[print_]))
				seen[print_] = v
			end
			assert.are_not.equal(F({ list = { 1, 2 } }), F({ list = { 1, 3 } }))
			assert.are_not.equal(F({ list = { 1.5 } }), F({ list = { "1.5" } }))
			assert.are_not.equal(F({ list = { true } }), F({ list = { {} } }))
		end)

		it("holds a table that has nothing but a time for an empty one", function()
			local F = w.ns.Snapshot.fingerprint
			assert.are.equal(F({ part = {} }), F({ part = { at = 5 } }))
			assert.are_not.equal(F({ part = {} }), F({ part = { at = 5, late = true } }))
			assert.are_not.equal(F({ part = {} }), F({}))
		end)

		it("says so when a part could not be read", function()
			local first = print_()
			w.env.GetMoney = function() error("boom") end
			assert.are_not.equal(first, print_())
		end)
	end)

	describe("a save with nothing changed", function()
		it("keeps the saved text and its sequence number, and encodes nothing", function()
			local text = assert(w.ns.Snapshot.save())
			assert.are.equal(1, decoded(text).seq)
			w.epoch = w.epoch + 3600
			local encodes = countEncodes()
			assert(w.ns.Snapshot.save())
			assert.are.equal(text, saved())
			assert.are.equal(1, S.db(w).chars[S.KEY].seq)
			assert.are.equal(S.NOW, S.db(w).chars[S.KEY].about.at)
			assert.are.equal(0, encodes.n)
		end)

		it("returns the saved text, a snapshot of now with the saved sequence number, and that nothing changed", function()
			local text = assert(w.ns.Snapshot.save())
			w.epoch = w.epoch + 60
			local again, snap, key, changed = w.ns.Snapshot.save()
			assert.are.equal(text, again)
			assert.are.equal(S.KEY, key)
			assert.is_false(changed)
			assert.are.equal(1, snap.seq)
			assert.are.equal(S.NOW + 60, snap.savedAt)
		end)

		it("keeps the record when the mailbox closes after a read that found the same mail", function()
			w:enableMail()
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			w:fire("MAIL_CLOSED")
			local text = saved()
			assert.are.equal(1, decoded(text).seq)
			w.epoch = w.epoch + 600
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			assert.are.equal(S.NOW + 600, S.db(w).chars[S.KEY].mail.at) -- the read is kept for the game
			assert.is_true(w.ns.Snapshot.unsaved())
			w:fire("MAIL_CLOSED")
			assert.are.equal(text, saved())
			assert.are.equal(1, S.db(w).chars[S.KEY].seq)
			assert.is_false(w.ns.Snapshot.unsaved())
		end)

		it("keeps the record at a trainer that shows the same list again", function()
			w:fire("TRAINER_SHOW")
			w:advance(0.4)
			local text = saved()
			w.epoch = w.epoch + 5
			w:fire("TRAINER_UPDATE")
			w:advance(0.4)
			assert.are.equal(text, saved())
			assert.are.equal(1, S.db(w).chars[S.KEY].seq)
		end)
	end)

	describe("the logout save", function()
		it("writes the times of now and keeps the sequence number when nothing changed", function()
			w:enableXp()
			local text = assert(w.ns.Snapshot.save())
			local print = S.db(w).chars[S.KEY].fingerprint
			w.epoch = w.epoch + 3600
			local encodes = countEncodes()
			w:logout()
			assert.are.equal(1, encodes.n)
			assert.are_not.equal(text, saved())
			local snap = decoded(saved())
			assert.are.equal(1, snap.seq)
			assert.are.equal(S.NOW + 3600, snap.savedAt)
			assert.are.equal(S.NOW + 3600, snap.xp.at) -- a part read at every build
			assert.are.equal(1, S.db(w).chars[S.KEY].seq)
			assert.are.equal(print, S.db(w).chars[S.KEY].fingerprint)
			assert.is_false(w.ns.Snapshot.unsaved())
		end)

		it("moves the record other characters read to the logout time, so 180 days count from the last play", function()
			assert(w.ns.Snapshot.save())
			assert.are.equal(S.NOW, S.db(w).chars[S.KEY].about.at)
			w.epoch = w.epoch + 3600
			w:logout()
			assert.are.equal(S.NOW + 3600, S.db(w).chars[S.KEY].about.at)
		end)

		it("keeps the time of a part that is read only while its window is open", function()
			w:enableBank()
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			w:fire("BANKFRAME_CLOSED")
			assert.are.equal(S.NOW, decoded(saved()).bank.at)
			w.epoch = w.epoch + 9 * 86400
			w:logout()
			local snap = decoded(saved())
			assert.are.equal(1, snap.seq)
			assert.are.equal(S.NOW + 9 * 86400, snap.savedAt)
			assert.are.equal(S.NOW, snap.bank.at)
		end)

		it("keeps the sequence number through any number of logouts with nothing changed", function()
			assert(w.ns.Snapshot.save())
			for i = 1, 3 do
				w.epoch = w.epoch + 60
				w:logout()
				assert.are.equal(1, decoded(saved()).seq)
				assert.are.equal(S.NOW + i * 60, decoded(saved()).savedAt)
			end
		end)

		it("is the first save of a character that was never saved", function()
			w:logout()
			assert.are.equal(1, decoded(saved()).seq)
		end)
	end)

	describe("a save with something changed", function()
		it("writes a new text and counts the sequence up by one", function()
			local text = assert(w.ns.Snapshot.save())
			w.epoch = w.epoch + 3600
			w.state.money = w.state.money + 5
			w:logout()
			assert.are_not.equal(text, saved())
			local snap = decoded(saved())
			assert.are.equal(2, snap.seq)
			assert.are.equal(S.NOW + 3600, snap.savedAt)
			assert.are.equal(S.NOW + 3600, S.db(w).chars[S.KEY].about.at)
		end)

		it("says that it changed", function()
			local _, _, _, first = w.ns.Snapshot.save()
			assert.is_true(first)
			w.state.money = w.state.money + 5
			local _, snap, _, changed = w.ns.Snapshot.save()
			assert.is_true(changed)
			assert.are.equal(2, snap.seq)
		end)

		it("saves when the mailbox closes after a mail was taken", function()
			local box = w:enableMail()
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			w:fire("MAIL_CLOSED")
			w:fire("MAIL_SHOW")
			table.remove(box.mails, 1)
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			w:fire("MAIL_CLOSED")
			local snap = decoded(saved())
			assert.are.equal(2, snap.seq)
			assert.are.equal(1, snap.mail.mails)
		end)

		it("keeps a fingerprint of at most 40 characters beside the sequence number", function()
			assert(w.ns.Snapshot.save())
			local record = S.db(w).chars[S.KEY]
			assert.are.equal("string", type(record.fingerprint))
			assert.is_true(#record.fingerprint <= 40)
			assert.are.equal(w.ns.Snapshot.fingerprint(assert(w.ns.Snapshot.build({}))), record.fingerprint)
		end)
	end)

	-- The part `spells` needs the game data, and nothing loads the data at login or at logout. A session that asks
	-- nothing builds no such part: the saved one is carried over, so the content does not come and go with the data.
	describe("the spells part when the game data is not loaded", function()
		local function withData(world)
			assert(world.ns.DataLoader.load())
			return world
		end

		local function nextSession(world)
			w = S.login(nil, S.db(world))
			return w
		end

		it("is the saved one, with its own time, and the sequence number stays", function()
			withData(w)
			w:logout()
			local first = decoded(saved())
			assert.are.same({ at = S.NOW, known = { 100, 6673 } }, first.spells)
			local print = S.db(w).chars[S.KEY].fingerprint

			nextSession(w)
			w.epoch = S.NOW + 3600
			assert.is_nil(w.ns.DataLoader.peek())
			w:logout()
			assert.is_nil(w.ns.DataLoader.peek(), "a logout loads no data")
			local second = decoded(saved())
			assert.are.same({ at = S.NOW, known = { 100, 6673 } }, second.spells)
			assert.are.equal(S.NOW + 3600, second.savedAt)
			assert.are.equal(1, second.seq)
			assert.are.equal(print, S.db(w).chars[S.KEY].fingerprint)

			nextSession(w)
			w.epoch = S.NOW + 7200
			withData(w)
			local _, snap, _, changed = w.ns.Snapshot.save()
			assert.is_false(changed)
			assert.are.same({ at = S.NOW + 7200, known = { 100, 6673 } }, snap.spells)
			assert.are.equal(1, S.db(w).chars[S.KEY].seq)
		end)

		it("is read again once the data is loaded, and a spell learned since then counts", function()
			withData(w)
			w:logout()
			nextSession(w)
			w.state.knownSpells[5242] = true
			w.epoch = S.NOW + 60
			w:logout()
			assert.are.same({ at = S.NOW, known = { 100, 6673 } }, decoded(saved()).spells)
			assert.are.equal(1, decoded(saved()).seq)
			nextSession(w)
			w.state.knownSpells[5242] = true
			local data = withData(w).ns.DataLoader.peek()
			data.classSpells.WARRIOR[#data.classSpells.WARRIOR + 1] = { 14, 5242, 100, "Battle Shout II" }
			w.epoch = S.NOW + 120
			w:logout()
			local snap = decoded(saved())
			assert.are.same({ at = S.NOW + 120, known = { 100, 5242, 6673 } }, snap.spells)
			assert.are.equal(2, snap.seq)
		end)

		it("is in every build of such a session, not only in a save", function()
			withData(w)
			w:logout()
			nextSession(w)
			w.epoch = S.NOW + 60
			local snap = assert(w.ns.Snapshot.build({}))
			assert.are.same({ at = S.NOW, known = { 100, 6673 } }, snap.spells)
			assert.is_nil(snap.hidden)
		end)

		it("is absent while nothing was ever saved with the data loaded", function()
			w:logout()
			assert.is_nil(decoded(saved()).spells)
			assert.is_nil(S.db(w).chars[S.KEY].spells)
			nextSession(w)
			w:logout()
			assert.is_nil(decoded(saved()).spells)
			assert.are.equal(1, decoded(saved()).seq)
		end)

		it("keeps the record of the last save that read the spells, also when that save wrote no new text", function()
			withData(w)
			assert(w.ns.Snapshot.save())
			w.epoch = S.NOW + 300
			assert(w.ns.Snapshot.save()) -- nothing changed: no new text, but the spells were read again
			assert.are.same({ at = S.NOW + 300, known = { 100, 6673 } }, S.db(w).chars[S.KEY].spells)
		end)

		it("drops a stored record of another shape", function()
			for _, record in ipairs({ "text", { at = "then", known = { 100 } }, { at = S.NOW, known = "all" },
				{ at = -1, known = { 100 } }, { known = { 100 } } }) do
				w = S.login()
				S.db(w).chars[S.KEY] = { spells = record }
				assert.is_nil(assert(w.ns.Snapshot.build({})).spells)
			end
		end)

		it("cleans a stored record: whole numbers only, each once, ascending", function()
			S.db(w).chars[S.KEY] = { spells = { at = S.NOW - 50, known = { 6673, "x", 100, 6673, 1.5, -3, 0 },
				extra = "words" } }
			assert.are.same({ at = S.NOW - 50, known = { 100, 6673 } }, assert(w.ns.Snapshot.build({})).spells)
		end)

		it("reads the spells anew when the data is loaded but this class has no list: no part, as before", function()
			withData(w)
			w:logout()
			assert.is_not_nil(S.db(w).chars[S.KEY].spells)
			w.ns.DataLoader.peek().classSpells.WARRIOR = nil
			w.epoch = S.NOW + 60
			w:logout()
			assert.is_nil(decoded(saved()).spells)
			assert.is_nil(S.db(w).chars[S.KEY].spells)
		end)

		it("drops the part once for saved data from before this rule, which has no record beside the text", function()
			withData(w)
			w:logout()
			S.db(w).chars[S.KEY].spells = nil -- what a version before this one left
			nextSession(w)
			w:logout()
			assert.is_nil(decoded(saved()).spells)
			assert.are.equal(2, decoded(saved()).seq)
			nextSession(w)
			withData(w)
			w:logout()
			assert.are.equal(3, decoded(saved()).seq)
			nextSession(w)
			w:logout()
			assert.are.equal(3, decoded(saved()).seq)
			assert.are.same({ 100, 6673 }, decoded(saved()).spells.known)
		end)
	end)

	describe("saved data of another shape", function()
		it("saves once when the saved data has no fingerprint yet (the first save after an update)", function()
			local text = assert(w.ns.Snapshot.save())
			S.db(w).chars[S.KEY].fingerprint = nil
			w.epoch = w.epoch + 60
			w:logout()
			assert.are_not.equal(text, saved())
			assert.are.equal(2, decoded(saved()).seq)
			w.epoch = w.epoch + 60
			w:logout()
			assert.are.equal(2, decoded(saved()).seq)
			local second = saved()
			w.epoch = w.epoch + 60
			assert(w.ns.Snapshot.save())
			assert.are.equal(second, saved())
		end)

		it("saves when the saved text is gone although the fingerprint is the same", function()
			assert(w.ns.Snapshot.save())
			S.db(w).snapshots[S.KEY] = nil
			w:logout()
			assert.are.equal(2, decoded(saved()).seq)
		end)

		it("saves when the fingerprint in the saved data is no text", function()
			assert(w.ns.Snapshot.save())
			S.db(w).chars[S.KEY].fingerprint = 12
			w:logout()
			assert.are.equal(2, decoded(saved()).seq)
		end)
	end)

	describe("the copy box", function()
		it("hands out and saves a text with the time of now, and keeps the sequence number for the same content",
			function()
				local first = assert(w.ns.Snapshot.copyText())
				assert.are.equal(1, decoded(first).seq)
				w.epoch = w.epoch + 900
				local second = assert(w.ns.Snapshot.copyText())
				local snap = decoded(second)
				assert.are.equal(1, snap.seq)
				assert.are.equal(S.NOW + 900, snap.savedAt)
				assert.are.equal(second, saved())
				assert.are.equal(1, S.db(w).chars[S.KEY].seq)
				assert.are.equal(S.NOW + 900, S.db(w).chars[S.KEY].about.at)
			end)

		it("counts the sequence up when the content changed", function()
			assert(w.ns.Snapshot.copyText())
			w.state.money = w.state.money + 1
			assert.are.equal(2, decoded(assert(w.ns.Snapshot.copyText())).seq)
		end)
	end)
end)
