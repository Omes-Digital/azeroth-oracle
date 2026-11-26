local S = require("tests.lua.stub.support")

-- Bank, mailbox and guild bank captures (contract 9.3): armed by the window's own event, read 0.3 s after the last
-- update, nothing in combat, read-only, and kept per character for the snapshot parts `bank`, `mail` and
-- `guildBank` (5.2).

local function part(w, name)
	local snap = assert(w.ns.Snapshot.build({}))
	local ok, errors = w.ns.Schema.validate("snapshot", snap)
	assert(ok, errors and errors[1] and (errors[1].path .. ": " .. errors[1].message))
	return snap[name]
end

-- Everything this addon keeps for the character, as one text: its record and the saved snapshot as plain JSON.
local function saved(w)
	local text = S.db(w).snapshots[S.KEY]
	local kind, payload = w.ns.Codec.decode(text, "snap")
	assert(kind == "snap", "the saved snapshot does not decode")
	return assert(w.ns.Json.encode(S.db(w).chars)) .. "\n" .. assert(w.ns.Json.encode(payload))
end

describe("Capture: bank, mailbox and guild bank", function()
	local w

	before_each(function()
		w = S.login()
	end)

	it("starts with no capture and says so in /oracle help", function()
		assert.are.equal("never", w.ns.Capture.status.bank)
		assert.are.equal("never", w.ns.Capture.status.mail)
		assert.are.equal("never", w.ns.Capture.status.guildBank)
		local card = w.ns.Slash.helpCard()
		local text = table.concat(card.sections[4].lines, "\n")
		assert.is_truthy(text:find("bank never; mail never; guild bank never.", 1, true))
	end)

	it("registers the events of the three windows", function()
		for _, event in ipairs({ "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED", "BANK_TABS_CHANGED",
			"BAG_UPDATE", "MAIL_SHOW", "MAIL_INBOX_UPDATE", "MAIL_CLOSED", "GUILDBANKFRAME_OPENED",
			"GUILDBANKFRAME_CLOSED", "GUILDBANKBAGSLOTS_CHANGED" }) do
			assert.is_true(S.contains(w.ns.Capture.EVENTS, event), event)
		end
		assert.are.same({}, w.ns.Safe.failedEvents())
	end)

	describe("bank", function()
		it("reads the bank 0.3 s after it opens: item ids and counts, summed over the tabs", function()
			w:enableBank()
			assert.are.equal(1, w:fire("BANKFRAME_OPENED"))
			w:advance(0.2)
			assert.is_nil(S.db(w).chars[S.KEY])
			w:advance(0.2)
			assert.are.same({ at = S.NOW, items = { { id = 2841, count = 14 }, { id = 2842, count = 60 } } },
				S.db(w).chars[S.KEY].bank)
			assert.are.equal("captured 2 kinds of item", w.ns.Capture.status.bank)
			assert.are.same({ at = S.NOW, items = { { id = 2841, count = 14 }, { id = 2842, count = 60 } } }, part(w, "bank"))
		end)

		it("puts the part into the saved snapshot and keeps its age afterwards", function()
			w:enableBank()
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			w:fire("BANKFRAME_CLOSED") -- the save runs when the window closes (9.3)
			assert.is_truthy(saved(w):find('"bank":{"at":' .. S.NOW, 1, true))
			w.epoch = S.NOW + 7200
			assert.are.equal(S.NOW, part(w, "bank").at)
		end)

		it("reads again after a change while the bank is open, and not once it is closed", function()
			local b = w:enableBank()
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			b.tabs[1].items[9] = { itemID = 2835, stackCount = 2 }
			for _, event in ipairs({ "BAG_UPDATE", "PLAYERBANKSLOTS_CHANGED", "BANK_TABS_CHANGED" }) do
				w:fire(event)
			end
			w:advance(0.4)
			assert.are.equal(3, #S.db(w).chars[S.KEY].bank.items)
			w:fire("BANKFRAME_CLOSED")
			b.open = false
			w:fire("BAG_UPDATE")
			w:advance(0.4)
			assert.are.equal(3, #S.db(w).chars[S.KEY].bank.items, "a bag update with the bank closed reads nothing")
		end)

		it("reads nothing when the bank closes before the delay is over", function()
			w:enableBank()
			w:fire("BANKFRAME_OPENED")
			w:advance(0.1)
			w:fire("BANKFRAME_CLOSED")
			w:advance(0.4)
			assert.is_nil(S.db(w).chars[S.KEY])
			assert.are.equal("never", w.ns.Capture.status.bank)
		end)

		it("reads nothing in combat", function()
			w:enableBank()
			w.state.combat = true
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			assert.is_nil(S.db(w).chars[S.KEY])
			assert.are.equal("skipped: in combat", w.ns.Capture.status.bank)
		end)

		it("keeps what it had when the tabs show no slots", function()
			local b = w:enableBank()
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			b.open = false -- the client no longer shows the slots, but no close event came
			w:fire("BAG_UPDATE")
			w:advance(0.4)
			assert.are.equal(2, #S.db(w).chars[S.KEY].bank.items)
			assert.are.equal("skipped: the bank slots are not readable", w.ns.Capture.status.bank)
		end)

		it("asks for the character's own bank only and never keeps a tab's name", function()
			local b = w:enableBank()
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			assert.are.same({ 0 }, b.calls)
			w:fire("BANKFRAME_CLOSED")
			local text = saved(w)
			assert.is_nil(text:find("Private tab words", 1, true))
			assert.is_nil(text:find("More private words", 1, true))
		end)

		it("skips a slot it cannot read and says how many", function()
			local b = w:enableBank()
			b.tabs[1].items[1].itemID = w:secret(2841)
			b.tabs[1].items[4].stackCount = "many"
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			assert.are.same({ { id = 2841, count = 4 } }, S.db(w).chars[S.KEY].bank.items)
			assert.are.equal("captured 1 kinds of item (partial: 2 could not be read)", w.ns.Capture.status.bank)
		end)

		it("stops at 600 kinds of item and says so", function()
			local b = w:enableBank({ tabs = {} })
			for tab = 1, 7 do
				local items = {}
				for slot = 1, 98 do
					items[slot] = { itemID = 10000 + tab * 100 + slot, stackCount = 1 }
				end
				b.tabs[tab] = { ID = 5 + tab, name = "t", items = items }
			end
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			local bank = part(w, "bank")
			assert.are.equal(600, #bank.items)
			assert.is_true(bank.truncated)
			assert.are.equal(10101, bank.items[1].id)
			assert.are.equal("captured 600 kinds of item (the first 600)", w.ns.Capture.status.bank)
		end)

		it("says that the client has no bank functions, and stores nothing", function()
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			assert.are.equal("skipped: this client has no bank tab functions", w.ns.Capture.status.bank)
			assert.is_nil(S.db(w).chars[S.KEY])
		end)

		it("drops stored rows of a wrong shape when the part is built", function()
			S.db(w).chars[S.KEY] = { bank = { at = S.NOW - 5, items = { { id = 5, count = 2 }, { id = "x", count = 1 },
				{ id = 3, count = 0 }, { id = 5, count = 1 }, "junk", { id = 2, count = 1 } } } }
			assert.are.same({ at = S.NOW - 5, items = { { id = 2, count = 1 }, { id = 5, count = 3 } } }, part(w, "bank"))
			S.db(w).chars[S.KEY].bank.at = "yesterday"
			assert.is_nil(part(w, "bank"))
		end)
	end)

	describe("mail", function()
		it("reads the inbox 0.3 s after the mailbox lists it: mails, money and items", function()
			w:enableMail()
			w:fire("MAIL_SHOW")
			w:advance(0.4)
			assert.is_nil(S.db(w).chars[S.KEY], "opening alone reads nothing: the list has not arrived")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.2)
			assert.is_nil(S.db(w).chars[S.KEY])
			w:advance(0.2)
			local want = { at = S.NOW, mails = 2, money = 15000,
				items = { { id = 2840, count = 23 }, { id = 2841, count = 5 } } }
			assert.are.same(want, S.db(w).chars[S.KEY].mail)
			assert.are.same(want, part(w, "mail"))
			assert.are.equal("captured 2 mails, 2 kinds of item", w.ns.Capture.status.mail)
		end)

		it("ignores an inbox update while the mailbox is not open", function()
			w:enableMail()
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			assert.is_nil(S.db(w).chars[S.KEY])
			w:fire("MAIL_SHOW")
			w:fire("MAIL_CLOSED")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			assert.is_nil(S.db(w).chars[S.KEY])
		end)

		it("keeps no sender, no subject and no item name, and never tests them for secrecy", function()
			w:enableMail()
			local tested = {}
			local isSecret = w.env.issecretvalue
			rawset(w.env, "issecretvalue", function(v)
				tested[#tested + 1] = v
				return isSecret(v)
			end)
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			assert.are.equal(2, S.db(w).chars[S.KEY].mail.mails)
			w:fire("MAIL_CLOSED")
			local text = saved(w)
			for _, private in ipairs({ "Sendername", "Otherperson", "Subject words", "More subject words", "Item name" }) do
				assert.is_nil(text:find(private, 1, true), private)
				assert.is_false(S.contains(tested, private), private)
			end
		end)

		it("reads nothing in combat", function()
			w:enableMail()
			w.state.combat = true
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			assert.is_nil(S.db(w).chars[S.KEY])
			assert.are.equal("skipped: in combat", w.ns.Capture.status.mail)
		end)

		it("leaves currency out and reads attachments after a gap", function()
			local m = w:enableMail({ mails = { { sender = "A", subject = "B", money = 5, itemCount = 2,
				items = { [1] = { id = 2840, count = 1 }, [2] = { id = 99, count = 300, currency = true },
					[9] = { id = 2842, count = 4 } } } } })
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			assert.are.same({ { id = 2840, count = 1 }, { id = 2842, count = 4 } }, S.db(w).chars[S.KEY].mail.items)
			assert.are.equal(1, #m.mails)
		end)

		it("says partial when the mailbox shows only part of the mail", function()
			w:enableMail({ total = 73 })
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			assert.is_true(part(w, "mail").partial)
			assert.are.equal("captured 2 mails, 2 kinds of item (the mailbox shows only part of your mail)",
				w.ns.Capture.status.mail)
		end)

		it("skips a mail it cannot read and says how many", function()
			local m = w:enableMail()
			m.mails[1].money = w:secret(15000)
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			assert.are.same({ at = S.NOW, mails = 2, money = 0, items = { { id = 2840, count = 3 } } },
				S.db(w).chars[S.KEY].mail)
			assert.are.equal("captured 2 mails, 1 kinds of item (partial: 1 could not be read)", w.ns.Capture.status.mail)
		end)

		it("stops at 200 kinds of item and says so", function()
			local mails = {}
			for i = 1, 20 do
				local items = {}
				for j = 1, 16 do
					items[j] = { id = 20000 + i * 100 + j, count = 2 }
				end
				mails[i] = { sender = "S", subject = "T", money = 1, items = items }
			end
			w:enableMail({ mails = mails })
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			local mail = part(w, "mail")
			assert.are.equal(200, #mail.items)
			assert.is_true(mail.truncated)
			assert.are.equal(20, mail.mails)
			assert.are.equal(20, mail.money)
		end)

		it("says that the client has no inbox functions, and stores nothing", function()
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			assert.are.equal("skipped: this client has no inbox functions", w.ns.Capture.status.mail)
			assert.is_nil(S.db(w).chars[S.KEY])
		end)
	end)

	describe("guild bank", function()
		it("reads the tab the player looks at, 0.3 s after its slots arrive", function()
			local g = w:enableGuildBank()
			w:fire("GUILDBANKFRAME_OPENED")
			w:advance(0.4)
			assert.is_nil(S.db(w).chars[S.KEY], "opening alone reads nothing")
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			assert.are.same({ tabs = { [1] = { at = S.NOW, items = { { id = 2835, count = 40 }, { id = 2880, count = 5 } } } } },
				S.db(w).chars[S.KEY].guildBank)
			assert.are.same({ [1] = true }, g.read, "no other tab was read")
			assert.are.equal("captured tab 1: 2 kinds of item", w.ns.Capture.status.guildBank)
		end)

		it("adds a tab when the player switches to it and keeps the tabs seen before", function()
			local g = w:enableGuildBank()
			w:fire("GUILDBANKFRAME_OPENED")
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			w.epoch = S.NOW + 60
			g.tab = 2
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			assert.are.same({
				at = S.NOW + 60,
				tabs = {
					{ tab = 1, at = S.NOW, items = { { id = 2835, count = 40 }, { id = 2880, count = 5 } } },
					{ tab = 2, at = S.NOW + 60, items = { { id = 2841, count = 9 } } },
				},
			}, part(w, "guildBank"))
		end)

		it("ignores updates while the guild bank is not open, and reads nothing in combat", function()
			w:enableGuildBank()
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			assert.is_nil(S.db(w).chars[S.KEY])
			w:fire("GUILDBANKFRAME_OPENED")
			w:fire("GUILDBANKFRAME_CLOSED")
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			assert.is_nil(S.db(w).chars[S.KEY])
			w.state.combat = true
			w:fire("GUILDBANKFRAME_OPENED")
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			assert.is_nil(S.db(w).chars[S.KEY])
			assert.are.equal("skipped: in combat", w.ns.Capture.status.guildBank)
		end)

		it("reads no tab beyond the guild's item tabs", function()
			local g = w:enableGuildBank()
			g.tab = 3 -- numTabs is 2: the window shows something that is no item tab
			w:fire("GUILDBANKFRAME_OPENED")
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			assert.is_nil(S.db(w).chars[S.KEY])
			assert.are.equal("skipped: no item tab is shown", w.ns.Capture.status.guildBank)
			assert.are.same({}, g.read)
		end)

		it("skips a slot whose link names no item and says how many", function()
			local g = w:enableGuildBank()
			g.tabs[1][7].link = "|cffffffff|Hbattlepet:1:1|h[Pet]|h|r"
			g.tabs[1][98].count = w:secret(5)
			w:fire("GUILDBANKFRAME_OPENED")
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			assert.are.same({ { id = 2835, count = 20 } }, S.db(w).chars[S.KEY].guildBank.tabs[1].items)
			assert.are.equal("captured tab 1: 1 kinds of item (partial: 1 could not be read)",
				w.ns.Capture.status.guildBank)
		end)

		it("holds at most 1,000 item rows over all tabs and says so", function()
			local tabs = {}
			for tab = 1, 8 do
				local items = {}
				for i = 1, 140 do
					items[i] = { id = 30000 + tab * 1000 + i, count = 1 }
				end
				tabs[tab] = { at = S.NOW - tab, items = items }
			end
			tabs[9] = { at = S.NOW, items = { { id = 1, count = 1 } } }
			S.db(w).chars[S.KEY] = { guildBank = { tabs = tabs } }
			local bank = part(w, "guildBank")
			assert.are.equal(8, #bank.tabs)
			local rows = 0
			for _, tab in ipairs(bank.tabs) do
				rows = rows + #tab.items
			end
			assert.are.equal(1000, rows)
			assert.is_true(bank.truncated)
			assert.are.equal(20, #bank.tabs[8].items)
			assert.are.equal(S.NOW - 1, bank.at)
		end)

		it("says that the client has no guild bank functions, and stores nothing", function()
			w:fire("GUILDBANKFRAME_OPENED")
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			assert.are.equal("skipped: this client has no guild bank functions", w.ns.Capture.status.guildBank)
			assert.is_nil(S.db(w).chars[S.KEY])
		end)
	end)

	it("makes no undeclared lookup and no error when every event fires on a client without the functions", function()
		w:fireAll()
		w:run()
		assert.are.same({}, w.ns.Safe.undeclared())
		assert.is_nil(S.db(w).chars[S.KEY] and S.db(w).chars[S.KEY].bank)
	end)
end)
