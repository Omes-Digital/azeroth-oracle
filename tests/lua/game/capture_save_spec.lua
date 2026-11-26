local S = require("tests.lua.stub.support")

-- When the bank, mailbox and guild bank captures save (contract 9.3). A settled read stores its record and marks
-- the snapshot as changed. The snapshot is encoded and saved once, when the window closes, and only when a record
-- changed. SavedVariables reach the disk at logout or reload, where Game/Init.lua saves anyway.

describe("Capture: when the bank, the mailbox and the guild bank save", function()
	local w, saves

	local function decoded(text)
		local kind, payload = w.ns.Codec.decode(text, "snap")
		assert.are.equal("snap", kind)
		return payload
	end

	local function savedSnapshot()
		local text = S.db(w).snapshots[S.KEY]
		return text and decoded(text) or nil
	end

	before_each(function()
		w = S.login()
		saves = 0
		local save = w.ns.Snapshot.save
		w.ns.Snapshot.save = function(...)
			saves = saves + 1
			return save(...)
		end
	end)

	it("taking 50 mails one by one stores 50 reads and saves once, at close", function()
		local box = w:enableMail({ mails = {} })
		for i = 1, 50 do
			box.mails[i] = { sender = "s", subject = "t", money = 1, items = { { id = 3000 + i, count = 1 } } }
		end
		w:fire("MAIL_SHOW")
		w:fire("MAIL_INBOX_UPDATE")
		w:advance(0.4)
		local reads = 1
		for _ = 1, 49 do
			table.remove(box.mails, 1) -- the player takes a mail
			w.epoch = w.epoch + 1
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			reads = reads + 1
			assert.are.equal(51 - reads, S.db(w).chars[S.KEY].mail.mails)
		end
		assert.are.equal(50, reads)
		assert.are.equal(1, S.db(w).chars[S.KEY].mail.mails)
		assert.are.equal(0, saves)
		assert.is_nil(S.db(w).snapshots[S.KEY])
		w:fire("MAIL_CLOSED")
		assert.are.equal(1, saves)
		assert.are.equal(1, savedSnapshot().mail.mails)
	end)

	it("saves the bank and the guild bank at their close, not at each read", function()
		local b = w:enableBank()
		w:fire("BANKFRAME_OPENED")
		w:advance(0.4)
		b.tabs[1].items[9] = { itemID = 2835, stackCount = 2 }
		w:fire("BAG_UPDATE")
		w:advance(0.4)
		assert.are.equal(3, #S.db(w).chars[S.KEY].bank.items)
		assert.are.equal(0, saves)
		w:fire("BANKFRAME_CLOSED")
		assert.are.equal(1, saves)
		assert.are.equal(3, #savedSnapshot().bank.items)

		local g = w:enableGuildBank()
		w:fire("GUILDBANKFRAME_OPENED")
		w:fire("GUILDBANKBAGSLOTS_CHANGED")
		w:advance(0.4)
		g.tab = 2
		w:fire("GUILDBANKBAGSLOTS_CHANGED")
		w:advance(0.4)
		assert.are.equal(1, saves)
		w:fire("GUILDBANKFRAME_CLOSED")
		assert.are.equal(2, saves)
		assert.are.equal(2, #savedSnapshot().guildBank.tabs)
	end)

	it("saves a stack that moved from one guild bank tab to another", function()
		local g = w:enableGuildBank({ tabs = {
			[1] = { [1] = { id = 100, count = 5 }, [2] = { id = 200, count = 3 } },
			[2] = { [1] = { id = 300, count = 1 }, [2] = { id = 400, count = 2 } },
		} })
		local function lookAtBothTabs()
			w:fire("GUILDBANKFRAME_OPENED")
			g.tab = 1
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			g.tab = 2
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			w:fire("GUILDBANKFRAME_CLOSED")
		end
		lookAtBothTabs()
		assert.are.equal(1, savedSnapshot().seq)
		local first = S.db(w).chars[S.KEY].fingerprint
		g.tabs[1][1] = nil
		g.tabs[2][3] = { id = 100, count = 5 }
		w.epoch = w.epoch + 600
		lookAtBothTabs()
		local snap = savedSnapshot()
		assert.are.equal(2, snap.seq)
		assert.are_not.equal(first, S.db(w).chars[S.KEY].fingerprint)
		assert.are.same({ { id = 200, count = 3 } }, snap.guildBank.tabs[1].items)
		assert.are.same({ { id = 100, count = 5 }, { id = 300, count = 1 }, { id = 400, count = 2 } },
			snap.guildBank.tabs[2].items)
		local _, _, _, changed = w.ns.Snapshot.save()
		assert.is_false(changed)
	end)

	it("does not save at close when no read was stored", function()
		w:enableBank()
		w:enableMail()
		w:enableGuildBank()
		w:fire("BANKFRAME_OPENED")
		w:fire("BANKFRAME_CLOSED") -- closed before the delay was over
		w:fire("MAIL_SHOW")
		w:fire("MAIL_CLOSED") -- the list never arrived
		w:fire("GUILDBANKFRAME_OPENED")
		w:fire("GUILDBANKFRAME_CLOSED")
		w:advance(0.4)
		assert.are.equal(0, saves)
		assert.is_nil(S.db(w).snapshots[S.KEY])
	end)

	it("does not save a second time when the window closes again without a new read", function()
		w:enableBank()
		w:fire("BANKFRAME_OPENED")
		w:advance(0.4)
		w:fire("BANKFRAME_CLOSED")
		w:fire("BANKFRAME_CLOSED")
		w:fire("BANKFRAME_OPENED")
		w:fire("BANKFRAME_CLOSED")
		assert.are.equal(1, saves)
	end)

	it("does not save again at close when another save already held the record", function()
		w:enableMail()
		w:fire("MAIL_SHOW")
		w:fire("MAIL_INBOX_UPDATE")
		w:advance(0.4)
		assert(w.ns.Snapshot.copyText()) -- /oracle copy saves
		assert.are.equal(1, saves)
		w:fire("MAIL_CLOSED")
		assert.are.equal(1, saves)
	end)

	it("never saves in combat, and the logout save holds the record", function()
		w:enableBank()
		w:fire("BANKFRAME_OPENED")
		w:advance(0.4)
		w.state.combat = true
		w:fire("BANKFRAME_CLOSED")
		assert.are.equal(0, saves)
		assert.is_nil(S.db(w).snapshots[S.KEY])
		w:logout()
		assert.are.equal(1, saves)
		assert.are.equal(2, #savedSnapshot().bank.items)
	end)

	it("a logout or reload with the window still open loses nothing", function()
		w:enableMail()
		w:fire("MAIL_SHOW")
		w:fire("MAIL_INBOX_UPDATE")
		w:advance(0.4)
		assert.is_nil(S.db(w).snapshots[S.KEY])
		w:logout()
		assert.are.equal(2, savedSnapshot().mail.mails)
		assert.are.equal(2, S.db(w).chars[S.KEY].mail.mails)
	end)

	it("a question asked while the window is open sees the newest record", function()
		local box = w:enableMail()
		w:fire("MAIL_SHOW")
		w:fire("MAIL_INBOX_UPDATE")
		w:advance(0.4)
		table.remove(box.mails, 1)
		w:fire("MAIL_INBOX_UPDATE")
		w:advance(0.4)
		assert.are.equal(0, saves)
		-- what Game/Ask.lua sends and what a tool in the game reads
		local text = assert(w.ns.Snapshot.encode({ forCopy = true }))
		assert.are.equal(1, decoded(text).mail.mails)
		assert.are.equal(1, assert(w.ns.Snapshot.build({})).mail.mails)
	end)

	-- A read runs 0.3 s after the last update event, and a close cancels a read that still waits: reading after
	-- the close is not safe, the client may answer empty. So a change in the last 0.3 s is never read. The stored
	-- record then says so with `late = true`, until the next read that stores a record (contract 5.2, 9.3).
	describe("a change just before the window closes", function()
		local function schemaOk(snap)
			local ok, errors = w.ns.Schema.validate("snapshot", snap)
			assert(ok, errors and errors[1] and (errors[1].path .. ": " .. errors[1].message))
		end

		it("flags the mail record when all mail is taken and the mailbox closes at once", function()
			local box = w:enableMail()
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			w:fire("MAIL_CLOSED")
			assert.is_nil(S.db(w).chars[S.KEY].mail.late)
			assert.is_nil(savedSnapshot().mail.late)
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			box.mails = {} -- the player takes everything
			w.epoch = w.epoch + 30
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.2)
			w:fire("MAIL_CLOSED")
			w:advance(1)
			local rec = S.db(w).chars[S.KEY].mail
			assert.are.equal(2, rec.mails, "the last change was not read")
			assert.are.equal(S.NOW, rec.at)
			assert.is_true(rec.late)
			local snap = savedSnapshot()
			assert.is_true(snap.mail.late, "the close saved the flag")
			schemaOk(snap)
			assert.is_true(assert(w.ns.Snapshot.build({})).mail.late)
		end)

		it("flags the bank record after a deposit in the last moment", function()
			local b = w:enableBank()
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			b.tabs[1].items[9] = { itemID = 2835, stackCount = 2 }
			w:fire("BAG_UPDATE")
			w:advance(0.2)
			w:fire("BANKFRAME_CLOSED")
			w:advance(1)
			local rec = S.db(w).chars[S.KEY].bank
			assert.are.equal(2, #rec.items)
			assert.is_true(rec.late)
			assert.is_true(savedSnapshot().bank.late)
			schemaOk(savedSnapshot())
		end)

		it("flags the guild bank record, not one of its tabs", function()
			w:enableGuildBank()
			w:fire("GUILDBANKFRAME_OPENED")
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.2)
			w:fire("GUILDBANKFRAME_CLOSED")
			w:advance(1)
			local rec = S.db(w).chars[S.KEY].guildBank
			assert.is_true(rec.late)
			assert.is_nil(rec.tabs[1].late)
			local snap = savedSnapshot()
			assert.is_true(snap.guildBank.late)
			assert.is_nil(snap.guildBank.tabs[1].late)
			schemaOk(snap)
		end)

		it("the next read that stores a record clears the flag", function()
			local box = w:enableMail()
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			box.mails = {}
			w:fire("MAIL_INBOX_UPDATE")
			w:fire("MAIL_CLOSED")
			assert.is_true(S.db(w).chars[S.KEY].mail.late)
			w.epoch = w.epoch + 60
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			assert.is_nil(S.db(w).chars[S.KEY].mail.late)
			assert.are.equal(0, S.db(w).chars[S.KEY].mail.mails)
			w:fire("MAIL_CLOSED")
			assert.is_nil(savedSnapshot().mail.late)

			local b = w:enableBank()
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			w:fire("BAG_UPDATE")
			w:fire("BANKFRAME_CLOSED")
			assert.is_true(S.db(w).chars[S.KEY].bank.late)
			b.tabs[1].items[9] = { itemID = 2835, stackCount = 2 }
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			assert.is_nil(S.db(w).chars[S.KEY].bank.late)
			assert.are.equal(3, #S.db(w).chars[S.KEY].bank.items)
		end)

		it("a guild bank tab read clears the flag", function()
			w:enableGuildBank()
			w:fire("GUILDBANKFRAME_OPENED")
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:fire("GUILDBANKFRAME_CLOSED")
			assert.is_true(S.db(w).chars[S.KEY].guildBank.late)
			w:fire("GUILDBANKFRAME_OPENED")
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:advance(0.4)
			assert.is_nil(S.db(w).chars[S.KEY].guildBank.late)
		end)

		it("a read that stores nothing keeps the flag", function()
			local b = w:enableBank()
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			w:fire("BAG_UPDATE")
			w:fire("BANKFRAME_CLOSED")
			b.tabs = {} -- the client lists no tab: the read keeps the record it had
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			assert.are.equal("skipped: the bank shows no tabs", w.ns.Capture.status.bank)
			assert.is_true(S.db(w).chars[S.KEY].bank.late)
		end)

		it("gives nothing to a record that does not exist yet", function()
			w:enableMail()
			w:enableBank()
			w:enableGuildBank()
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:fire("MAIL_CLOSED")
			w:fire("BANKFRAME_OPENED")
			w:fire("BANKFRAME_CLOSED")
			w:fire("GUILDBANKFRAME_OPENED")
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:fire("GUILDBANKFRAME_CLOSED")
			w:advance(1)
			assert.is_nil(S.db(w).chars[S.KEY])
			assert.are.equal(0, saves)
			local snap = assert(w.ns.Snapshot.build({}))
			assert.is_nil(snap.mail)
			assert.is_nil(snap.bank)
			assert.is_nil(snap.guildBank)
		end)

		it("sets no flag when the bank is opened and closed at once with no update between", function()
			w:enableBank()
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			w:fire("BANKFRAME_CLOSED")
			w:fire("BANKFRAME_OPENED")
			w:fire("BANKFRAME_CLOSED") -- the read that waited was the opening's own: nothing is known to have changed
			assert.is_nil(S.db(w).chars[S.KEY].bank.late)
			w:fire("BANKFRAME_OPENED")
			w:fire("BAG_UPDATE")
			w:fire("BANKFRAME_CLOSED")
			assert.is_true(S.db(w).chars[S.KEY].bank.late)
		end)

		it("sets no flag when the window closes with no read waiting", function()
			w:enableMail()
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			w:fire("MAIL_CLOSED")
			w:fire("MAIL_CLOSED")
			assert.is_nil(S.db(w).chars[S.KEY].mail.late)
			assert.are.equal(1, saves)
		end)

		it("flags one part only: a bank read that waits does not flag the mail", function()
			w:enableMail()
			w:enableBank()
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			w:fire("BANKFRAME_OPENED")
			w:advance(0.4)
			w:fire("BAG_UPDATE")
			w:fire("MAIL_CLOSED")
			assert.is_nil(S.db(w).chars[S.KEY].mail.late)
			assert.is_nil(S.db(w).chars[S.KEY].bank.late)
			w:fire("BANKFRAME_CLOSED")
			assert.is_true(S.db(w).chars[S.KEY].bank.late)
			assert.is_nil(S.db(w).chars[S.KEY].mail.late)
		end)

		it("flags the record in combat too, and the logout save holds the flag", function()
			local box = w:enableMail()
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			w:fire("MAIL_CLOSED")
			w:fire("MAIL_SHOW")
			box.mails = {}
			w:fire("MAIL_INBOX_UPDATE")
			w.state.combat = true
			w:fire("MAIL_CLOSED")
			assert.is_true(S.db(w).chars[S.KEY].mail.late)
			assert.is_nil(savedSnapshot().mail.late, "no save in combat")
			w.state.combat = false
			w:logout()
			assert.is_true(savedSnapshot().mail.late)
		end)

		it("holds the flag in the saved text right after the close, before any logout", function()
			local box = w:enableMail()
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:advance(0.4)
			w:fire("MAIL_CLOSED")
			assert.are.equal(1, saves)
			assert.is_nil(savedSnapshot().mail.late)
			w:fire("MAIL_SHOW")
			box.mails = {}
			w:fire("MAIL_INBOX_UPDATE")
			w:fire("MAIL_CLOSED")
			assert.are.equal(2, saves, "the close saves the flag")
			local snap = savedSnapshot()
			assert.is_true(snap.mail.late)
			assert.are.equal(2, snap.seq)
			assert.is_false(w.ns.Snapshot.unsaved())
		end)

		describe("a read that could not run because of combat", function()
			it("flags the mail at the close, like a cancelled one", function()
				local box = w:enableMail()
				w:fire("MAIL_SHOW")
				w:fire("MAIL_INBOX_UPDATE")
				w:advance(0.4)
				assert.are.equal(2, S.db(w).chars[S.KEY].mail.mails)
				box.mails = {}
				w.state.combat = true
				w:fire("MAIL_INBOX_UPDATE")
				w:advance(0.4)
				assert.are.equal("skipped: in combat", w.ns.Capture.status.mail)
				assert.is_nil(S.db(w).chars[S.KEY].mail.late, "not before the close: a read may still follow")
				w.state.combat = false
				w:advance(5)
				w:fire("MAIL_CLOSED")
				local rec = S.db(w).chars[S.KEY].mail
				assert.are.equal(2, rec.mails)
				assert.is_true(rec.late)
				assert.is_true(savedSnapshot().mail.late)
			end)

			it("flags the bank and the guild bank the same way", function()
				local b = w:enableBank()
				w:fire("BANKFRAME_OPENED")
				w:advance(0.4)
				b.tabs[1].items[9] = { itemID = 2835, stackCount = 2 }
				w.state.combat = true
				w:fire("BAG_UPDATE")
				w:advance(0.4)
				assert.are.equal("skipped: in combat", w.ns.Capture.status.bank)
				w:fire("BANKFRAME_CLOSED")
				assert.is_true(S.db(w).chars[S.KEY].bank.late)
				w.state.combat = false

				local g = w:enableGuildBank()
				w:fire("GUILDBANKFRAME_OPENED")
				w:fire("GUILDBANKBAGSLOTS_CHANGED")
				w:advance(0.4)
				g.tabs[1][1] = nil
				w.state.combat = true
				w:fire("GUILDBANKBAGSLOTS_CHANGED")
				w:advance(0.4)
				assert.are.equal("skipped: in combat", w.ns.Capture.status.guildBank)
				w.state.combat = false
				w:fire("GUILDBANKFRAME_CLOSED")
				assert.is_true(S.db(w).chars[S.KEY].guildBank.late)
			end)

			it("sets no flag when a later read of the same visit stored a record", function()
				local box = w:enableMail()
				w:fire("MAIL_SHOW")
				w:fire("MAIL_INBOX_UPDATE")
				w:advance(0.4)
				box.mails = {}
				w.state.combat = true
				w:fire("MAIL_INBOX_UPDATE")
				w:advance(0.4)
				w.state.combat = false
				w:fire("MAIL_INBOX_UPDATE")
				w:advance(0.4)
				assert.are.equal(0, S.db(w).chars[S.KEY].mail.mails)
				w:fire("MAIL_CLOSED")
				assert.is_nil(S.db(w).chars[S.KEY].mail.late)
			end)

			it("sets no flag for the read of the bank's own opening", function()
				w:enableBank()
				w:fire("BANKFRAME_OPENED")
				w:advance(0.4)
				w:fire("BANKFRAME_CLOSED")
				w.state.combat = true
				w:fire("BANKFRAME_OPENED") -- no update asked for this read: nothing is known to have changed
				w:advance(0.4)
				assert.are.equal("skipped: in combat", w.ns.Capture.status.bank)
				w:fire("BANKFRAME_CLOSED")
				assert.is_nil(S.db(w).chars[S.KEY].bank.late)
			end)

			it("does not carry over to the next visit", function()
				local box = w:enableMail()
				w:fire("MAIL_SHOW")
				w:fire("MAIL_INBOX_UPDATE")
				w:advance(0.4)
				w.state.combat = true
				w:fire("MAIL_INBOX_UPDATE")
				w:advance(0.4)
				w.state.combat = false
				w:fire("MAIL_CLOSED")
				assert.is_true(S.db(w).chars[S.KEY].mail.late)
				box.mails = {}
				w:fire("MAIL_SHOW")
				w:fire("MAIL_INBOX_UPDATE")
				w:advance(0.4)
				w:fire("MAIL_CLOSED")
				assert.is_nil(S.db(w).chars[S.KEY].mail.late)
				w:fire("MAIL_SHOW")
				w:fire("MAIL_CLOSED")
				assert.is_nil(S.db(w).chars[S.KEY].mail.late)
			end)

			it("gives nothing to a record that does not exist yet", function()
				w:enableMail()
				w.state.combat = true
				w:fire("MAIL_SHOW")
				w:fire("MAIL_INBOX_UPDATE")
				w:advance(0.4)
				w.state.combat = false
				w:fire("MAIL_CLOSED")
				assert.is_nil(S.db(w).chars[S.KEY])
			end)
		end)

		it("keeps the flag out of a record of another shape", function()
			S.db(w).chars[S.KEY] = { mail = "not a record", guildBank = { tabs = "none" } }
			w:enableMail()
			w:enableGuildBank({ viewable = {} })
			w:fire("MAIL_SHOW")
			w:fire("MAIL_INBOX_UPDATE")
			w:fire("MAIL_CLOSED")
			assert.are.equal("not a record", S.db(w).chars[S.KEY].mail)
			w:fire("GUILDBANKFRAME_OPENED")
			w:fire("GUILDBANKBAGSLOTS_CHANGED")
			w:fire("GUILDBANKFRAME_CLOSED")
			assert.is_nil(S.db(w).chars[S.KEY].guildBank.late)
		end)
	end)

	it("leaves the trainer capture saving at each read", function()
		w:fire("TRAINER_SHOW")
		w:advance(0.4)
		assert.is_truthy(w.ns.Capture.status.trainer:find("^captured"), w.ns.Capture.status.trainer)
		assert.are.equal(1, saves)
		w:fire("TRAINER_UPDATE")
		w:advance(0.4)
		assert.are.equal(2, saves)
	end)
end)
