local S = require("tests.lua.stub.support")

-- The edges of the wider character data (contract 5.2, 9.2, 9.3, 9.7): what a capture keeps when the client shows
-- nothing, which cuts set `truncated`, which rows and mails are left out, how long another character is listed,
-- and that a text given up for size never disagrees with its snapshot.

local function build(w, opts)
	local snap = assert(w.ns.Snapshot.build(opts or {}))
	local ok, errors = w.ns.Schema.validate("snapshot", snap)
	assert(ok, errors and errors[1] and (errors[1].path .. ": " .. errors[1].message))
	return snap
end

local function kept(w)
	return assert(w.ns.Json.encode(S.db(w).chars)) .. "\n" .. assert(w.ns.Json.encode(build(w)))
end

describe("The wider character data: edges", function()
	local w

	before_each(function()
		w = S.login()
	end)

	describe("bank", function()
		local function open()
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
		end

		it("keeps the earlier record when the client lists no tabs", function()
			local b = w:enableBank()
			open()
			b.tabs = {}
			w.epoch = S.NOW + 60
			w:fire("BAG_UPDATE")
			w:advance(0.4)
			assert.are.same({ at = S.NOW, items = { { id = 2841, count = 14 }, { id = 2842, count = 60 } } },
				S.db(w).chars[S.KEY].bank)
			assert.are.equal("skipped: the bank shows no tabs", w.ns.Capture.status.bank)
		end)

		it("stores nothing for a bank without tabs", function()
			w:enableBank({ tabs = {} })
			open()
			assert.is_nil(S.db(w).chars[S.KEY])
			assert.is_nil(build(w).bank)
		end)

		it("stores an empty bank when the tabs report slots and hold nothing", function()
			w:enableBank({ tabs = { { ID = 6, name = "t", items = {} } } })
			open()
			assert.are.same({ at = S.NOW, items = {} }, S.db(w).chars[S.KEY].bank)
			assert.are.equal("captured 0 kinds of item", w.ns.Capture.status.bank)
		end)

		it("reads when the client says the bank may be viewed", function()
			w:enableBank({ canView = true })
			open()
			assert.are.equal(2, #S.db(w).chars[S.KEY].bank.items)
		end)

		it("stores nothing, and keeps the earlier record, when the client says the bank may not be viewed", function()
			local b = w:enableBank({ canView = true })
			open()
			b.canView = false
			b.tabs[1].items[9] = { itemID = 2835, stackCount = 2 }
			w:fire("BAG_UPDATE")
			w:advance(0.4)
			assert.are.equal(2, #S.db(w).chars[S.KEY].bank.items)
			assert.are.equal("skipped: the bank may not be viewed", w.ns.Capture.status.bank)
		end)

		it("stores nothing when the answer cannot be read", function()
			local b = w:enableBank({ canView = true })
			b.canView = w:secret(true)
			open()
			assert.is_nil(S.db(w).chars[S.KEY])
			assert.are.equal("skipped: the bank may not be viewed", w.ns.Capture.status.bank)
		end)

		it("stores nothing for any answer but true", function()
			for _, answer in ipairs({ 1, "yes", 0, "true", {} }) do
				local world = S.login()
				local b = world:enableBank({ canView = true })
				b.canView = answer
				world:fire("BANKFRAME_OPENED")
				world:advance(0.4)
				assert.is_nil(S.db(world).chars[S.KEY], tostring(answer))
				assert.are.equal("skipped: the bank may not be viewed", world.ns.Capture.status.bank, tostring(answer))
			end
		end)

		local function tabs(n, slots)
			local out = {}
			for i = 1, n do
				out[i] = { ID = 5 + i, name = "t", slots = slots, items = { [1] = { itemID = 7000 + i, stackCount = 1 } } }
			end
			return out
		end

		it("says truncated when there is a 13th tab", function()
			w:enableBank({ tabs = tabs(13) })
			open()
			local rec = S.db(w).chars[S.KEY].bank
			assert.are.equal(12, #rec.items)
			assert.is_true(rec.truncated)
			assert.is_true(build(w).bank.truncated)
			assert.are.equal("captured 12 kinds of item (cut at 12 tabs of 200 slots)", w.ns.Capture.status.bank)
		end)

		it("says truncated when a tab has more than 200 slots", function()
			local b = w:enableBank({ tabs = tabs(1, 201) })
			b.tabs[1].items[201] = { itemID = 7999, stackCount = 1 }
			open()
			local rec = S.db(w).chars[S.KEY].bank
			assert.are.same({ { id = 7001, count = 1 } }, rec.items)
			assert.is_true(rec.truncated)
		end)

		it("sets no flag at exactly 12 tabs of 200 slots", function()
			w:enableBank({ tabs = tabs(12, 200) })
			open()
			local rec = S.db(w).chars[S.KEY].bank
			assert.are.equal(12, #rec.items)
			assert.is_nil(rec.truncated)
			assert.are.equal("captured 12 kinds of item", w.ns.Capture.status.bank)
		end)
	end)

	describe("mail", function()
		it("does not count the items of a mail sent cash on delivery", function()
			w:enableMail({ mails = {
				{ sender = "s", subject = "t", money = 0, cod = 50000, items = { { id = 2840, count = 20 } } },
				{ sender = "s", subject = "t", money = 700, items = { { id = 2841, count = 5 } } },
			} })
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			assert.are.same({ at = S.NOW, mails = 2, money = 700, items = { { id = 2841, count = 5 } } },
				S.db(w).chars[S.KEY].mail)
			assert.are.equal("captured 2 mails, 1 kinds of item (1 cash on delivery, not counted)",
				w.ns.Capture.status.mail)
		end)

		it("skips a mail whose cash on delivery amount cannot be read", function()
			local box = w:enableMail()
			box.mails[1].cod = w:secret(5)
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			assert.are.same({ { id = 2840, count = 3 } }, S.db(w).chars[S.KEY].mail.items)
			assert.are.equal("captured 2 mails, 1 kinds of item (partial: 1 could not be read)", w.ns.Capture.status.mail)
		end)
	end)

	describe("guild bank", function()
		local function look(g, tab)
			g.tab = tab
			w:fire("GUILDBANKFRAME_OPENED")
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
		end

		it("skips a tab the character may not view instead of storing it as empty", function()
			local g = w:enableGuildBank({ viewable = { [2] = false } })
			look(g, 1)
			look(g, 2)
			local stored = S.db(w).chars[S.KEY].guildBank.tabs
			assert.are.equal(2, #stored[1].items)
			assert.is_nil(stored[2])
			assert.is_nil(g.read[2], "the slots of a tab without the right are not read")
			assert.are.equal("skipped: this tab may not be viewed", w.ns.Capture.status.guildBank)
		end)

		it("drops what it had of a tab whose right was taken away: the player cannot see it, the addon holds it no more",
			function()
				local g = w:enableGuildBank({ viewable = {} })
				look(g, 1)
				look(g, 2)
				w:fire("GUILDBANKFRAME_CLOSED")
				assert.are.same({ at = S.NOW, items = { { id = 2841, count = 9 } } }, S.db(w).chars[S.KEY].guildBank.tabs[2])
				g.viewable[2] = false
				g.tabs[2] = {}
				g.read = {}
				w.epoch = S.NOW + 60
				look(g, 2)
				local stored = S.db(w).chars[S.KEY].guildBank.tabs
				assert.is_nil(stored[2])
				assert.are.equal(S.NOW, stored[1].at, "the other tab stays as it was")
				assert.are.equal("skipped: this tab may not be viewed (what was stored of it is dropped)",
					w.ns.Capture.status.guildBank)
				assert.is_nil(g.read[2], "nothing is read of it")
				-- the close saves the snapshot without the tab
				w:fire("GUILDBANKFRAME_CLOSED")
				local kind, payload = w.ns.Codec.decode(S.db(w).snapshots[S.KEY], "snap")
				assert.are.equal("snap", kind)
				assert.are.equal(1, #payload.guildBank.tabs)
				assert.are.equal(1, payload.guildBank.tabs[1].tab)
				assert.are.equal(2, payload.seq)
			end)

		it("has no guild bank part left when the only stored tab may no longer be viewed", function()
			local g = w:enableGuildBank({ viewable = {} })
			look(g, 2)
			g.viewable[2] = false
			look(g, 2)
			assert.is_nil(build(w).guildBank)
			assert.are.same({}, S.db(w).chars[S.KEY].guildBank.tabs)
		end)

		it("keeps what it had of a tab whose right could not be read", function()
			local g = w:enableGuildBank({ viewable = {} })
			look(g, 2)
			local tabInfo = rawget(w.env, "GetGuildBankTabInfo")
			rawset(w.env, "GetGuildBankTabInfo", function()
				error("no")
			end)
			w.epoch = S.NOW + 60
			look(g, 2)
			assert.are.equal("skipped: this tab may not be viewed", w.ns.Capture.status.guildBank)
			assert.are.same({ at = S.NOW, items = { { id = 2841, count = 9 } } }, S.db(w).chars[S.KEY].guildBank.tabs[2])
			rawset(w.env, "GetGuildBankTabInfo", function(tab)
				local name, icon = tabInfo(tab)
				return name, icon, w:secret(false)
			end)
			look(g, 2)
			assert.are.equal("skipped: this tab may not be viewed", w.ns.Capture.status.guildBank)
			assert.are.same({ at = S.NOW, items = { { id = 2841, count = 9 } } }, S.db(w).chars[S.KEY].guildBank.tabs[2])
		end)

		it("drops nothing when the tab had no stored record", function()
			local g = w:enableGuildBank({ viewable = { [2] = false } })
			look(g, 1)
			assert.is_true(w.ns.Snapshot.unsaved())
			w:fire("GUILDBANKFRAME_CLOSED")
			assert.is_false(w.ns.Snapshot.unsaved())
			look(g, 2)
			assert.are.equal("skipped: this tab may not be viewed", w.ns.Capture.status.guildBank)
			assert.is_false(w.ns.Snapshot.unsaved(), "nothing changed: nothing to save")
		end)

		it("never keeps the name the guild gave a tab", function()
			local g = w:enableGuildBank({ viewable = {} })
			look(g, 1)
			w:fire("GUILDBANKFRAME_CLOSED")
			assert.is_nil(kept(w):find("Guild tab words", 1, true))
			local kind, payload = w.ns.Codec.decode(S.db(w).snapshots[S.KEY], "snap")
			assert.are.equal("snap", kind)
			assert.is_nil(assert(w.ns.Json.encode(payload)):find("Guild tab words", 1, true))
		end)

		it("skips the tab when the right cannot be read", function()
			local g = w:enableGuildBank({ viewable = {} })
			rawset(w.env, "GetGuildBankTabInfo", function()
				error("no")
			end)
			look(g, 1)
			assert.is_nil(S.db(w).chars[S.KEY])
			assert.are.equal("skipped: this tab may not be viewed", w.ns.Capture.status.guildBank)
		end)
	end)

	describe("xp", function()
		it("says the level cap, with no experience and nothing hidden, when the level needs no experience", function()
			w:enableXp({ xp = 0, max = 0, resting = false })
			local snap = build(w)
			assert.are.same({ at = S.NOW, cap = true, resting = false }, snap.xp)
			assert.is_nil(snap.hidden)
		end)

		it("keeps whether the character rests at the level cap, and reads no rest bonus there", function()
			local x = w:enableXp({ xp = 0, max = 0, rested = 4000, resting = 1 })
			local calls = 0
			local exhaustion = w.env.GetXPExhaustion
			w.env.GetXPExhaustion = function(...)
				calls = calls + 1
				return exhaustion(...)
			end
			assert.are.same({ at = S.NOW, cap = true, resting = true }, build(w).xp)
			assert.are.equal(0, calls)
			x.resting = "yes"
			local snap = build(w)
			assert.is_nil(snap.xp)
			assert.are.same({ "xp" }, snap.hidden)
		end)

		it("reads true or 1 as resting, false or nil as not resting", function()
			local x = w:enableXp()
			for _, case in ipairs({ { true, true }, { 1, true }, { false, false }, { nil, false } }) do
				x.resting = case[1]
				local snap = build(w)
				assert.are.equal(case[2], snap.xp.resting, tostring(case[1]))
				assert.is_nil(snap.hidden)
			end
		end)

		it("is left out and hidden when the resting state has another type", function()
			local x = w:enableXp()
			for _, value in ipairs({ "yes", 0, 2, {} }) do
				x.resting = value
				local snap = build(w)
				assert.is_nil(snap.xp, tostring(value))
				assert.are.same({ "xp" }, snap.hidden)
			end
		end)
	end)

	describe("reputation", function()
		local function withGuild(guildFaction)
			local r = w:enableReputation({ guildFaction = guildFaction })
			r.factions[#r.factions + 1] = { factionID = 1168, name = "Guild name words", isHeader = false,
				isHeaderWithRep = false, isCollapsed = false, reaction = 5, currentStanding = 4000,
				currentReactionThreshold = 3000, nextReactionThreshold = 9000 }
			return r
		end

		it("leaves the row of the player's guild out, so no guild name is kept", function()
			withGuild(1168)
			local part = build(w).reputation
			assert.are.same({ 47, 72 }, { part.factions[1].id, part.factions[2].id })
			assert.are.equal(2, #part.factions)
			assert(w.ns.Snapshot.save())
			assert.is_nil(kept(w):find("Guild name words", 1, true))
		end)

		it("lists every row for a character without a guild", function()
			withGuild(false)
			assert.are.equal(3, #build(w).reputation.factions)
		end)

		it("is left out and hidden when the guild's faction cannot be told", function()
			withGuild(1168)
			local space = rawget(w.env, "C_Reputation")
			for _, answer in ipairs({
				function() error("no") end,
				function() return { factionID = w:secret(1168) } end,
				function() return { name = "Guild name words" } end,
				function() return "1168" end,
			}) do
				space.GetGuildFactionData = answer
				local snap = build(w)
				assert.is_nil(snap.reputation)
				assert.are.same({ "reputation" }, snap.hidden)
			end
		end)
	end)

	describe("others", function()
		local DAY = 86400

		local function about(name, extra)
			local rec = { name = name, realm = "Synthetic", class = "MAGE", level = 5, money = 990000,
				professions = { { skillLine = 171, name = "Alchemy", skill = 120, max = 150 } }, at = S.NOW - DAY }
			for k, v in pairs(extra or {}) do
				rec[k] = v
			end
			return rec
		end

		local function professions(n)
			local many = {}
			for i = 1, n do
				many[i] = { skillLine = 100 + i, name = "Line " .. i, skill = 1, max = 75 }
			end
			return many
		end

		local function countDecodes(world)
			local counter = { n = 0 }
			local decode = world.ns.Codec.decode
			world.ns.Codec.decode = function(...)
				counter.n = counter.n + 1
				return decode(...)
			end
			return counter
		end

		-- what a version before this one left behind for another character: the AO1.snap text only
		local function legacyText(name, savedAt)
			local other = S.login()
			other.state.name = name
			other.epoch = savedAt or S.NOW
			return assert(other.ns.Snapshot.save())
		end

		it("says truncated when a character has more than 12 professions", function()
			S.db(w).chars["Synthetic-Alt"] = { about = about("Alt", { professions = professions(13) }) }
			local part = build(w).others
			assert.are.equal(12, #part.list[1].professions)
			assert.is_true(part.truncated)
			S.db(w).chars["Synthetic-Alt"].about.professions = professions(12)
			assert.is_nil(build(w).others.truncated)
		end)

		it("remembers in the record it saves that the professions were cut", function()
			local snap = build(w)
			snap.professions.list = professions(13)
			local rec = w.ns.Parts.about(snap, S.KEY)
			assert.are.equal(12, #rec.professions)
			assert.is_true(rec.truncated)
			S.db(w).chars["Synthetic-Alt"] = { about = rec }
			local part = build(w).others
			assert.is_true(part.truncated)
			assert.is_nil(part.list[1].truncated)
			snap.professions.list = professions(12)
			assert.is_nil(w.ns.Parts.about(snap, S.KEY).truncated)
		end)

		it("lists a character saved in the last 180 days and not one saved before", function()
			local db = S.db(w)
			db.chars["Synthetic-Fresh"] = { about = about("Fresh", { at = S.NOW - 180 * DAY }) }
			db.chars["Synthetic-Stale"] = { about = about("Stale", { at = S.NOW - 180 * DAY - 1 }) }
			db.snapshots["Synthetic-Stale"] = "AO1.snap.12.00000000.AAAA"
			local part = build(w).others
			assert.are.equal(1, #part.list)
			assert.are.equal("Fresh", part.list[1].name)
			assert.is_nil(part.truncated, "a character that is too old is not a cut")
			-- nothing saved is deleted
			assert.are.equal("Stale", db.chars["Synthetic-Stale"].about.name)
			assert.are.equal("AO1.snap.12.00000000.AAAA", db.snapshots["Synthetic-Stale"])
		end)

		it("has no part when every other character was saved more than 180 days ago", function()
			S.db(w).chars["Synthetic-Stale"] = { about = about("Stale", { at = S.NOW - 400 * DAY }) }
			assert.is_nil(build(w).others)
		end)

		it("does not let an old character take a place among the 20", function()
			local db = S.db(w)
			for i = 1, 20 do
				db.chars[string.format("Synthetic-Alt%02d", i)] = { about = about(string.format("Alt%02d", i)) }
			end
			db.chars["Synthetic-Aaa"] = { about = about("Aaa", { at = S.NOW - 300 * DAY }) }
			local part = build(w).others
			assert.are.equal(20, #part.list)
			assert.are.equal("Alt01", part.list[1].name)
			assert.is_nil(part.truncated)
		end)

		it("keeps the 20 saved last, the same on every build", function()
			local db = S.db(w)
			for i = 1, 25 do
				db.chars[string.format("Synthetic-Alt%02d", i)] =
					{ about = about(string.format("Alt%02d", i), { at = S.NOW - i * DAY }) }
			end
			local first, second = build(w).others, build(w).others
			assert.are.same(first, second)
			assert.are.equal(20, #first.list)
			assert.is_true(first.truncated)
			assert.are.equal("Alt01", first.list[1].name)
			assert.are.equal("Alt20", first.list[20].name)
		end)

		-- The three specs below give the keys an order that is not the order of the times, so "the 20 saved last"
		-- cannot be told from "the first 20 by key" by luck, and the list has to come back in the order of the keys.
		local function names(part)
			local out = {}
			for i, o in ipairs(part.list) do
				out[i] = o.name
			end
			return out
		end

		it("keeps the 20 saved last when the first by key were saved first", function()
			local db = S.db(w)
			for i = 1, 25 do
				-- Alt25 was saved last: the first 20 by key are not the 20 saved last
				db.chars[string.format("Synthetic-Alt%02d", i)] =
					{ about = about(string.format("Alt%02d", i), { at = S.NOW - (26 - i) * DAY }) }
			end
			local part = build(w).others
			local expected = {}
			for i = 6, 25 do
				expected[#expected + 1] = string.format("Alt%02d", i)
			end
			assert.are.same(expected, names(part), "the 20 saved last, in the order of their keys")
			assert.is_true(part.truncated)
		end)

		it("keeps the 20 saved last, in the order of the keys, when the times follow no order", function()
			local db = S.db(w)
			local age = {}
			for i = 1, 25 do
				age[i] = (i * 7) % 25 + 1 -- 1 to 25 days, each once, in an order that is not the order of the keys
				db.chars[string.format("Synthetic-Alt%02d", i)] =
					{ about = about(string.format("Alt%02d", i), { at = S.NOW - age[i] * DAY }) }
			end
			local expected = {}
			for i = 1, 25 do
				if age[i] <= 20 then
					expected[#expected + 1] = string.format("Alt%02d", i)
				end
			end
			assert.are.equal(20, #expected)
			assert.are_not.equal("Alt20", expected[20], "the fixture must not be the first 20 by key")
			local part = build(w).others
			assert.are.same(expected, names(part))
			assert.is_true(part.truncated)
			assert.are.same(part, build(w).others)
		end)

		it("takes the first by key among characters saved at the same time", function()
			local db = S.db(w)
			for i = 1, 22 do
				db.chars[string.format("Synthetic-Alt%02d", i)] = { about = about(string.format("Alt%02d", i)) }
			end
			db.chars["Synthetic-Zed"] = { about = about("Zed", { at = S.NOW }) } -- saved last, last by key
			local part = build(w).others
			local expected = {}
			for i = 1, 19 do
				expected[i] = string.format("Alt%02d", i)
			end
			expected[20] = "Zed"
			assert.are.same(expected, names(part))
		end)

		-- One saved text a build since the steps of others_steps_spec.lua (before: 20 a build).
		it("looks at the same unread character on every first build and says that more are waiting", function()
			local texts = {}
			for i = 1, 23 do
				texts[string.format("Synthetic-Old%02d", i)] = legacyText(string.format("Old%02d", i), S.NOW - i * DAY)
			end
			local function firstBuild()
				local world = S.login()
				for key, text in pairs(texts) do
					S.db(world).snapshots[key] = text
				end
				return build(world).others, world
			end
			local a, world = firstBuild()
			local b = firstBuild()
			assert.are.same(a, b)
			assert.are.equal(1, #a.list)
			assert.are.equal("Old01", a.list[1].name)
			assert.is_true(a.truncated, "22 characters were not looked at yet")
			-- 18 more builds: 19 looked at, four still wait
			local part
			for _ = 1, 18 do
				part = build(world).others
			end
			assert.are.equal(19, #part.list)
			assert.are.equal("Old19", part.list[19].name)
			assert.is_true(part.truncated, "four characters were not looked at yet")
			-- once every text was looked at: the 20 saved last, and three left out
			for _ = 1, 4 do
				part = build(world).others
			end
			assert.are.equal(20, #part.list)
			assert.are.equal("Old01", part.list[1].name)
			assert.are.equal("Old20", part.list[20].name)
			assert.is_true(part.truncated)
		end)

		it("says that a character is waiting while combat keeps its saved text unread", function()
			local db = S.db(w)
			db.chars["Synthetic-Alt"] = { about = about("Alt") }
			db.snapshots["Synthetic-Old"] = legacyText("Old")
			w.state.combat = true
			local part = build(w).others
			assert.are.equal(1, #part.list)
			assert.is_true(part.truncated)
			w.state.combat = false
			part = build(w).others
			assert.are.equal(2, #part.list)
			assert.is_nil(part.truncated)
		end)

		it("remembers across sessions a saved text that gives no record, and tries again only when it changes", function()
			-- a saved snapshot that decodes and names no character: no name inside, and a key without one
			local function nameless(savedAt)
				local other = S.login()
				other.epoch = savedAt
				local snap = assert(other.ns.Snapshot.build({}))
				snap.character.name = nil
				return assert(other.ns.Codec.encode("snap", snap))
			end
			local db = S.db(w)
			db.snapshots["Nodash"] = nameless(S.NOW - 5)
			db.snapshots["Synthetic-Broken"] = "AO1.snap.12.00000000.AAAA"
			local decodes = countDecodes(w)
			assert.is_nil(build(w).others)
			assert.are.equal(1, decodes.n) -- one saved text a build
			assert.is_nil(build(w).others)
			assert.are.equal(2, decodes.n)
			assert.is_nil(build(w).others)
			assert.are.equal(2, decodes.n)
			local mark = db.chars["Nodash"].aboutSkip
			assert.are.equal("string", type(mark))
			assert.is_true(#mark <= 40)

			-- the next session, with the same saved data
			local nextSession = S.login(nil, db)
			local again = countDecodes(nextSession)
			assert.is_nil(build(nextSession).others)
			assert.are.equal(0, again.n)

			-- that character's saved snapshot changed
			db.snapshots["Nodash"] = nameless(S.NOW - 4)
			assert.is_nil(build(nextSession).others)
			assert.are.equal(1, again.n)
			assert.is_nil(build(nextSession).others)
			assert.are.equal(1, again.n)
		end)

		it("forgets the mark once the character has a record", function()
			local db = S.db(w)
			db.snapshots["Synthetic-Old"] = "AO1.snap.12.00000000.AAAA"
			assert.is_nil(build(w).others)
			assert.is_not_nil(db.chars["Synthetic-Old"].aboutSkip)
			db.snapshots["Synthetic-Old"] = legacyText("Old")
			assert.are.equal("Old", build(w).others.list[1].name)
			assert.is_nil(db.chars["Synthetic-Old"].aboutSkip)
		end)
	end)

	describe("size limits (9.7)", function()
		local function rows(n, first)
			local items = {}
			for i = 1, n do
				items[i] = { id = first + i, count = 1 }
			end
			return items
		end

		local function large()
			local tabs = {}
			for tab = 1, 8 do
				tabs[tab] = { at = S.NOW, items = rows(125, 30000 + tab * 1000) }
			end
			S.db(w).chars[S.KEY] = {
				bank = { at = S.NOW, items = rows(600, 40000) },
				guildBank = { tabs = tabs },
				mail = { at = S.NOW, mails = 50, money = 1, items = rows(200, 50000) },
			}
			local many = {}
			for i = 1, 3000 do
				many[i] = 100000 + i
			end
			w.state.completed = many
		end

		-- every encode after the first `good` ones fails with `err`
		local function failAfter(good, err)
			local encode, calls = w.ns.Codec.encode, 0
			w.ns.Codec.encode = function(...)
				calls = calls + 1
				if calls > good then
					return nil, err
				end
				return encode(...)
			end
		end

		local function agree(text, snap)
			local kind, payload = w.ns.Codec.decode(text, "snap")
			assert.are.equal("snap", kind)
			for _, name in ipairs(payload.omitted or {}) do
				assert.is_nil(payload[name], "the text holds " .. name .. " and says it was left out")
			end
			assert.are.same(payload.omitted, snap.omitted)
			for _, name in ipairs({ "guildBank", "bank", "mail" }) do
				assert.are.equal(payload[name] ~= nil, snap[name] ~= nil, name)
			end
			return payload
		end

		it("returns the text of the snapshot it returns when the shorter one does not encode", function()
			large()
			failAfter(1, { code = "internal", message = "injected" })
			local text, snap = w.ns.Snapshot.encode({ forCopy = true })
			assert.is_truthy(text)
			local payload = agree(text, snap)
			assert.is_nil(payload.omitted)
			assert.are.equal(8, #payload.guildBank.tabs)
		end)

		it("returns no text when a snapshot too large for the codec stops encoding after a part was dropped", function()
			large()
			local encode, calls = w.ns.Codec.encode, 0
			w.ns.Codec.encode = function(...)
				calls = calls + 1
				if calls == 1 then
					return nil, { code = "too_large", message = "injected" }
				elseif calls == 2 then
					return nil, { code = "internal", message = "injected" }
				end
				return encode(...)
			end
			local text, err = w.ns.Snapshot.encode({})
			assert.is_nil(text)
			assert.are.equal("internal", err.code)
		end)

		it("keeps text and snapshot in step through every drop", function()
			large()
			local text, snap = w.ns.Snapshot.encode({ forCopy = true })
			local payload = agree(text, snap)
			assert.are.same({ "guildBank" }, payload.omitted)
		end)
	end)

	describe("bags", function()
		it("reads at most 200 slots of a bag, whatever size the client reports", function()
			local container = rawget(w.env, "C_Container")
			for _, size in ipairs({ 100000, 2000000000 }) do
				local asked = 0
				container.GetContainerNumSlots = function(bag)
					return bag == 0 and size or 0
				end
				container.GetContainerItemInfo = function(_, slot)
					asked = asked + 1
					return { itemID = 5000 + slot, stackCount = 1 }
				end
				local bags = build(w).bags
				assert.are.equal(200, asked, "slots asked for at size " .. size)
				assert.are.equal(200, #bags.items)
				assert.are.equal(5200, bags.items[200].id)
			end
		end)
	end)
end)
