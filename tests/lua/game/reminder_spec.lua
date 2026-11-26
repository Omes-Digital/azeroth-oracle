local S = require("tests.lua.stub.support")

-- The reminder of the Home view (contract 9.6). While the character rests in a city or an inn and Home is shown,
-- one quiet line names the window parts that were not read lately: bank and mailbox older than 7 days or never
-- read, the guild bank only when it has a record and the character is in a guild, and any of them whose window
-- closed on an unread change. Nothing in chat, no sound, no pop-up, and nothing when the character does not rest.
-- No timer: the line is worked out when Home is shown, when the client says that the resting state changed, and
-- after a read or a close of the bank, the mailbox or the guild bank while Home shows.

describe("Home: the reminder while resting", function()
	local DAY = 86400
	local w, x, guild

	-- `member`: what IsInGuild answers (default true); "no function" for a client without it.
	local function open(resting, chars, opts, member)
		w = S.login(opts)
		x = w:enableXp({ xp = 4200, max = 21300, rested = 6390, resting = resting })
		if resting == nil then
			x.resting = true
		end
		w:enableBank()
		w:enableMail()
		if member ~= "no function" then
			guild = w:enableGuild({ member = member == nil or member })
		end
		if chars then
			S.db(w).chars[S.KEY] = chars
		end
		w:slash("")
		return w
	end

	local function note()
		local fs = w.ns.UI.Window.homeWidgets().note
		return fs._shown and fs:GetText() or nil
	end

	local function bank(days, extra)
		local rec = { at = S.NOW - days * DAY, items = { { id = 2841, count = 14 } } }
		for k, v in pairs(extra or {}) do
			rec[k] = v
		end
		return rec
	end

	local function mail(days, extra)
		local rec = { at = S.NOW - days * DAY, mails = 1, money = 0, items = {} }
		for k, v in pairs(extra or {}) do
			rec[k] = v
		end
		return rec
	end

	local function guildBank(days, extra)
		local rec = { tabs = { [1] = { at = S.NOW - days * DAY, items = {} } } }
		for k, v in pairs(extra or {}) do
			rec[k] = v
		end
		return rec
	end

	it("names bank and mailbox that were never read", function()
		open(true)
		assert.are.equal("Not read lately: bank (never), mailbox (never)", note())
	end)

	it("does not ask for a part the player switched off in Settings (9.8)", function()
		open(true)
		S.db(w).settings.parts.bank = false
		w.ns.UI.Window.homeLine()
		assert.are.equal("Not read lately: mailbox (never)", note())
		S.db(w).settings.parts.mail = false
		w.ns.UI.Window.homeLine()
		assert.is_nil(note())
		S.db(w).settings.parts.bank = nil
		w.ns.UI.Window.homeLine()
		assert.are.equal("Not read lately: bank (never)", note())
	end)

	it("names the parts older than 7 days, the oldest first, and one never read last", function()
		open(true, { bank = bank(9) })
		assert.are.equal("Not read lately: bank (9 days), mailbox (never)", note())
		open(true, { bank = bank(9), mail = mail(30) })
		assert.are.equal("Not read lately: mailbox (30 days), bank (9 days)", note())
	end)

	it("says nothing of a part read in the last 7 days", function()
		open(true, { bank = bank(7), mail = mail(8) })
		assert.are.equal("Not read lately: mailbox (8 days)", note())
		open(true, { bank = bank(1), mail = mail(0) })
		assert.is_nil(note())
	end)

	it("names the guild bank only when it has a record, and goes by its oldest tab", function()
		open(true, { bank = bank(1), mail = mail(1) })
		assert.is_nil(note())
		open(true, { bank = bank(1), mail = mail(1), guildBank = guildBank(3) })
		assert.is_nil(note())
		local g = guildBank(1)
		g.tabs[3] = { at = S.NOW - 12 * DAY, items = {} }
		open(true, { bank = bank(1), mail = mail(1), guildBank = g })
		assert.are.equal("Not read lately: guild bank (12 days)", note())
	end)

	it("names the guild bank only for a character that is in a guild", function()
		local function line(member)
			open(true, { bank = bank(1), mail = mail(1), guildBank = guildBank(12) }, nil, member)
			return note()
		end
		assert.are.equal("Not read lately: guild bank (12 days)", line(true))
		assert.is_nil(line(false), "the character left its guild: the tabs of the old one are not asked for")
		assert.is_nil(line("no function"), "a client that cannot say")
		assert.is_nil(line("yes"), "an answer that is no yes")
		assert.are.equal("Not read lately: guild bank (12 days)", line(1)) -- some clients answer 1
		open(true, { bank = bank(1), mail = mail(1), guildBank = guildBank(12) })
		guild.member = w:secret(true)
		w.ns.UI.Window.showHome()
		assert.is_nil(note(), "a secret answer")
		-- a missed change does not bring it back either
		open(true, { bank = bank(1), mail = mail(1), guildBank = guildBank(1, { late = true }) }, nil, false)
		assert.is_nil(note())
	end)

	it("does not ask about the guild when no guild bank tab is stored", function()
		open(true, { bank = bank(9), mail = mail(1) })
		local asked = 0
		rawset(w.env, "IsInGuild", function()
			asked = asked + 1
			return true
		end)
		w.ns.UI.Window.showHome()
		assert.are.equal("Not read lately: bank (9 days)", note())
		assert.are.equal(0, asked)
	end)

	it("names at most three parts, on one line", function()
		open(true, { bank = bank(20), mail = mail(40), guildBank = guildBank(10) })
		assert.are.equal("Not read lately: mailbox (40 days), bank (20 days), guild bank (10 days)", note())
		assert.is_nil(note():find("\n", 1, true))
	end)

	it("names a part whose window closed on a change that was not read, whatever its age", function()
		open(true, { bank = bank(0, { late = true }), mail = mail(1) })
		assert.are.equal("Not read lately: bank (changed as you closed it)", note())
		open(true, { bank = bank(2), mail = mail(9), guildBank = guildBank(1, { late = true }) })
		assert.are.equal("Not read lately: mailbox (9 days), guild bank (changed as you closed it)", note())
	end)

	it("names a mailbox whose window closed on a change that was not read", function()
		open(true, { bank = bank(1), mail = mail(1, { late = true }) })
		assert.are.equal("Not read lately: mailbox (changed as you closed it)", note())
		open(true, { bank = bank(1), mail = mail(1, { late = 1 }) })
		assert.is_nil(note(), "only true is the flag")
	end)

	it("counts whole days and drops the rest", function()
		open(true, { bank = { at = S.NOW - (9 * DAY - 1), items = {} }, mail = mail(1) })
		assert.are.equal("Not read lately: bank (8 days)", note())
		open(true, { bank = { at = S.NOW - (7 * DAY + 1), items = {} }, mail = mail(1) })
		assert.are.equal("Not read lately: bank (7 days)", note())
	end)

	it("says nothing when the character does not rest", function()
		open(false, { bank = bank(90) })
		assert.is_nil(note())
	end)

	it("says nothing when the client cannot say whether the character rests", function()
		open(true, { bank = bank(90) })
		x.resting = w:secret(true)
		w.ns.UI.Window.showHome()
		assert.is_nil(note())
		x.resting = "yes"
		w.ns.UI.Window.showHome()
		assert.is_nil(note())
		x.resting = 1 -- some clients answer 1
		w.ns.UI.Window.showHome()
		assert.are.equal("Not read lately: bank (90 days), mailbox (never)", note())
	end)

	it("says nothing on a client without IsResting", function()
		w = S.login()
		S.db(w).chars[S.KEY] = { bank = bank(90) }
		w:slash("")
		assert.is_nil(note())
	end)

	it("does not name a part this client has no functions to read", function()
		w = S.login()
		w:enableXp({ xp = 1, max = 2, resting = true })
		w:slash("")
		assert.is_nil(note(), "no bank and no mailbox functions: nothing to open")
		w = S.login()
		w:enableXp({ xp = 1, max = 2, resting = true })
		w:enableMail()
		w:slash("")
		assert.are.equal("Not read lately: mailbox (never)", note())
	end)

	it("ignores a stored record of another shape", function()
		open(true, { bank = "text", mail = { at = "yesterday" }, guildBank = { tabs = "none" } })
		assert.are.equal("Not read lately: bank (never), mailbox (never)", note())
	end)

	it("holds a mail record of another shape for a mailbox never read", function()
		local function line(record)
			open(true, { bank = bank(1), mail = record })
			return note()
		end
		local old = S.NOW - 30 * DAY
		assert.are.equal("Not read lately: mailbox (30 days)", line({ at = old, mails = 1, money = 0, items = {} }))
		assert.are.equal("Not read lately: mailbox (never)", line({ at = old, mails = "many", money = 0, items = {} }))
		assert.are.equal("Not read lately: mailbox (never)", line({ at = old, mails = 100001, money = 0, items = {} }))
		assert.are.equal("Not read lately: mailbox (never)", line({ at = old, mails = 1, money = -1, items = {} }))
		assert.are.equal("Not read lately: mailbox (never)", line({ at = old, mails = 1, money = 0.5, items = {} }))
		assert.are.equal("Not read lately: mailbox (never)", line({ at = old, mails = 1, items = {} }))
	end)

	it("prints nothing in chat, plays no sound and opens no pop-up", function()
		w = S.login()
		w:enableXp({ xp = 1, max = 2, resting = true })
		w:enableMail()
		local before = #w.printed
		w:slash("")
		assert.are.equal("Not read lately: mailbox (never)", note())
		assert.are.equal(before, #w.printed)
		assert.are.equal(0, #w.timers, "no timer")
		assert.are.same({}, w.sounds) -- the stub has the client's PlaySound since the window got its click sound
		assert.is_nil(rawget(w.env, "StaticPopup_Show"))
	end)

	describe("when the resting state changes", function()
		it("the line comes and goes while Home is open", function()
			open(false, { bank = bank(9) })
			assert.is_nil(note())
			x.resting = true
			w:fire("PLAYER_UPDATE_RESTING")
			assert.are.equal("Not read lately: bank (9 days), mailbox (never)", note())
			x.resting = false
			w:fire("PLAYER_UPDATE_RESTING")
			assert.is_nil(note())
		end)

		it("nothing is worked out while the window is hidden or shows an answer", function()
			open(false, { bank = bank(9) })
			local reads = 0
			local isResting = rawget(w.env, "IsResting")
			rawset(w.env, "IsResting", function()
				reads = reads + 1
				return isResting()
			end)
			w.ns.UI.Window.hide()
			x.resting = true
			w:fire("PLAYER_UPDATE_RESTING")
			assert.are.equal(0, reads)
			w.ns.UI.Window.show()
			assert.are.equal("Not read lately: bank (9 days), mailbox (never)", note())
			reads = 0
			w.ns.UI.Window.addCard(S.card(w, "An answer"), { show = true })
			w:fire("PLAYER_UPDATE_RESTING")
			assert.are.equal(0, reads)
		end)

		it("the line follows a read: after the bank was opened it names the bank no more", function()
			open(true, { bank = bank(9), mail = mail(1) })
			assert.are.equal("Not read lately: bank (9 days)", note())
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			w:fire("BANKFRAME_CLOSED")
			w.ns.UI.Window.showHome()
			assert.is_nil(note())
		end)
	end)

	describe("after a read, while Home stays open", function()
		it("names the bank no more once it was read", function()
			open(true, { bank = bank(9), mail = mail(1) })
			assert.are.equal("Not read lately: bank (9 days)", note())
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			assert.are.equal("home", w.ns.UI.Window.view())
			assert.is_nil(note())
		end)

		it("names the mailbox no more once it was read", function()
			open(true, { bank = bank(1), mail = mail(9) })
			assert.are.equal("Not read lately: mailbox (9 days)", note())
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			assert.is_nil(note())
		end)

		it("names the guild bank no more once every stored tab was read", function()
			open(true, { bank = bank(1), mail = mail(1), guildBank = guildBank(9) })
			local g = w:enableGuildBank()
			assert.are.equal("Not read lately: guild bank (9 days)", note())
			w:fire("GUILDBANKFRAME_OPENED")
			g.tab = 1
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			assert.is_nil(note())
		end)

		it("says at the close that a change was not read", function()
			open(true, { bank = bank(1), mail = mail(1) })
			assert.is_nil(note())
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:fire("MAIL_CLOSED")
			assert.are.equal("Not read lately: mailbox (changed as you closed it)", note())
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			assert.is_nil(note())
		end)

		it("works nothing out for a read while the window is hidden or shows an answer", function()
			open(true, { bank = bank(9), mail = mail(1) })
			local lines = 0
			local reminder = w.ns.Parts.reminder
			w.ns.Parts.reminder = function(...)
				lines = lines + 1
				return reminder(...)
			end
			w.ns.UI.Window.hide()
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			w:fire("BANKFRAME_CLOSED")
			assert.are.equal(0, lines)
			w.ns.UI.Window.addCard(S.card(w, "An answer"), { show = true })
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			w:fire("MAIL_CLOSED")
			assert.are.equal(0, lines)
			w.ns.UI.Window.showHome()
			assert.are.equal(1, lines)
			assert.is_nil(note())
		end)
	end)

	it("the line is text of the window: a name in it could not start a colour or a link", function()
		open(true, { bank = bank(9) })
		assert.is_nil(note():find("|", 1, true))
	end)

	it("shows a line that holds a pipe with the pipe doubled, so it starts no colour and no link", function()
		open(true, { bank = bank(9) })
		w.ns.Parts.reminder = function()
			return "Not read lately: |cffff0000bank|r |Hitem:1|h[x]|h"
		end
		w.ns.UI.Window.showHome()
		assert.are.equal("Not read lately: ||cffff0000bank||r ||Hitem:1||h[x]||h", note())
	end)
end)
