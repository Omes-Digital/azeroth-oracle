local S = require("tests.lua.stub.support")

-- The Refresh button of the Home view (contract 9.6). One click reads every part that needs no open window, saves
-- when something changed, and shows the card "What the addon knows" (11.9). In combat it reads nothing and the
-- line beside the button says so. It opens no window, asks the server nothing, and names no command.

describe("Home: the Refresh button", function()
	local w

	local function open(opts, saved)
		w = S.login(opts, saved)
		w:slash("")
		return w
	end

	local function home()
		return w.ns.UI.Window.homeWidgets()
	end

	local function newest()
		return w.ns.UI.Window.cards()[1]
	end

	local function section(card, heading)
		for _, s in ipairs(card.sections) do
			if s.heading == heading then
				return s
			end
		end
	end

	local function partRow(card, name)
		for _, row in ipairs(section(card, "Parts").table.rows) do
			if row[1] == name then
				return row
			end
		end
	end

	local function decoded(text)
		local kind, payload = w.ns.Codec.decode(text, "snap")
		assert.are.equal("snap", kind)
		return payload
	end

	it("is on Home, with a tooltip that names no command", function()
		open()
		local b = home().refresh
		assert.is_true(b._shown)
		assert.are.equal("Refresh", b:GetText())
		assert.are.equal(w:findButton("Refresh"), b)
		b:Hover()
		assert.is_true(w.tooltip.shown)
		local text = table.concat(w.tooltip.lines, "\n")
		assert.is_truthy(text:find("Reads your character now", 1, true))
		assert.is_nil(text:find("/", 1, true))
	end)

	it("stays on Home after Got it", function()
		open()
		w:click(home().gotIt)
		assert.is_true(home().refresh._shown)
	end)

	it("a click shows the card What the addon knows and saves the character", function()
		open()
		w:enableXp()
		assert.is_nil(S.db(w).snapshots[S.KEY])
		w:click(home().refresh)
		local card = newest()
		assert.are.equal("What the addon knows", card.title)
		assert.are.equal("snapshot", card.kind)
		assert.is_true(w.ns.Cards.validate(card))
		assert.are.equal("answer", w.ns.UI.Window.view())
		assert.are.same({ "Read now: every part that needs no open window.",
			"Saved: something changed since the last save." }, section(card, "Refresh").lines)
		assert.are.same({ "money", "0s", "ok" }, partRow(card, "money"))
		assert.are.same({ "xp", "0s", "ok" }, partRow(card, "xp"))
		assert.are.same({ "bank", "-", "missing: open your bank" }, partRow(card, "bank"))
		assert.are.equal(1, decoded(S.db(w).snapshots[S.KEY]).seq)
		assert.are.equal(0, #w.timers, "nothing is left running")
	end)

	it("a second click with nothing changed saves nothing and says so", function()
		open()
		w:click(home().refresh)
		local text = S.db(w).snapshots[S.KEY]
		w.epoch = w.epoch + 120
		w.ns.UI.Window.showHome()
		w:click(home().refresh)
		assert.are.same({ "Read now: every part that needs no open window.",
			"Not saved: nothing changed since the last save." }, section(newest(), "Refresh").lines)
		assert.are.equal(text, S.db(w).snapshots[S.KEY])
		assert.are.equal(1, S.db(w).chars[S.KEY].seq)
		assert.are.equal(1, #w.ns.UI.Window.cards(), "the new card took the place of the one before")
	end)

	describe("one card at a time", function()
		it("a new card takes the old one's place and goes to the top", function()
			open()
			w:click(home().refresh)
			local first = newest()
			w.ns.UI.Window.addCard(S.card(w, "An answer"), { show = true })
			w.epoch = w.epoch + 60
			w.ns.UI.Window.showHome()
			w:click(home().refresh)
			assert.are.same({ "What the addon knows", "An answer" }, S.titles(w))
			assert.are_not.equal(first, newest())
			assert.are.equal(S.NOW + 60, newest().at)
			assert.are.equal(1, w.ns.UI.Window.page())
			assert.are.equal("answer", w.ns.UI.Window.view())
		end)

		it("no number of clicks pushes another card out", function()
			open()
			local titles = {}
			for i = 10, 1, -1 do
				titles[i] = "Answer " .. (11 - i)
				w.ns.UI.Window.addCard(S.card(w, titles[i]), { show = true })
			end
			assert.are.same(titles, S.titles(w))
			for _ = 1, 12 do
				w.ns.UI.Window.showHome()
				w:click(home().refresh)
			end
			table.insert(titles, 1, "What the addon knows")
			assert.are.same(titles, S.titles(w))
			-- the answers still count to ten among themselves: the next one pushes out the oldest answer
			w.ns.UI.Window.addCard(S.card(w, "Answer 11"), { show = true })
			assert.are.same({ "Answer 11", "What the addon knows", "Answer 10", "Answer 9", "Answer 8", "Answer 7",
				"Answer 6", "Answer 5", "Answer 4", "Answer 3", "Answer 2" }, S.titles(w))
		end)

		it("the card of a click that could not read takes the place too", function()
			open()
			w:click(home().refresh)
			w.ns.Snapshot.build = function()
				return nil, "boom"
			end
			w.ns.UI.Window.showHome()
			w:click(home().refresh)
			assert.are.same({ "No character snapshot" }, S.titles(w))
		end)
	end)

	describe("while a tool runs", function()
		-- the tool runs from no question, so the line names a tool (G1 of the stack review)
		local BUSY = "Busy with a tool: try again when its card is there."

		local function startSlowTool()
			S.tool(w, "slow_tool", function(ctx)
				for _ = 1, 5 do
					coroutine.yield(w.ns.Registry.YIELD)
				end
				local card = w.ns.Cards.new(ctx, "whatnext", "Slow tool result")
				card.sections[1] = { lines = w.ns.Json.array({ "done" }) }
				card.sources[1] = { name = "Test" }
				return card, {}
			end)
			assert(w.ns.Runner.run("slow_tool", {}))
			assert.is_true(w.ns.Runner.busy())
			w.ns.UI.Window.showHome()
		end

		it("the button reads nothing, saves nothing, shows no card, and the line beside it says so", function()
			open()
			startSlowTool()
			local builds, before = 0, #w.printed
			local build = w.ns.Snapshot.build
			w.ns.Snapshot.build = function(...)
				builds = builds + 1
				return build(...)
			end
			w:click(home().refresh)
			assert.are.equal(0, builds)
			assert.are.equal(0, #w.ns.UI.Window.cards())
			assert.is_nil(S.db(w).snapshots[S.KEY])
			assert.are.equal("home", w.ns.UI.Window.view())
			assert.is_true(home().note._shown)
			assert.are.equal(BUSY, home().note:GetText())
			assert.are.equal(before, #w.printed, "nothing in chat")
			assert.is_true(w.ns.Runner.busy(), "the tool goes on")
		end)

		it("the tool's answer arrives as if the button was not clicked", function()
			open()
			startSlowTool()
			w:click(home().refresh)
			w:run()
			assert.is_false(w.ns.Runner.busy())
			assert.are.same({ "Slow tool result" }, S.titles(w))
			assert.are.equal("answer", w.ns.UI.Window.view())
		end)

		it("the line goes once the answer is there, and a click works again", function()
			open()
			startSlowTool()
			w:click(home().refresh)
			w:run()
			w.ns.UI.Window.showHome()
			assert.is_false(home().note._shown)
			w:click(home().refresh)
			assert.are.same({ "What the addon knows", "Slow tool result" }, S.titles(w))
		end)

		it("the line stays while the tool runs, whatever lays Home out again", function()
			open()
			startSlowTool()
			w:click(home().refresh)
			w.ns.UI.Window.showHome()
			assert.are.equal(BUSY, home().note:GetText())
			assert.is_true(home().note._shown)
		end)
	end)

	it("a click after a change saves again", function()
		open()
		w:click(home().refresh)
		w.state.money = w.state.money + 1
		w.ns.UI.Window.showHome()
		w:click(home().refresh)
		assert.are.equal("Saved: something changed since the last save.", section(newest(), "Refresh").lines[2])
		assert.are.equal(2, decoded(S.db(w).snapshots[S.KEY]).seq)
	end)

	it("says the age of a stored part and what to open for it", function()
		open()
		S.db(w).chars[S.KEY] = { bank = { at = S.NOW - 9 * 86400, items = { { id = 2841, count = 14 } } },
			mail = { at = S.NOW - 3600, mails = 1, money = 0, items = {}, late = true } }
		w:click(home().refresh)
		local card = newest()
		assert.are.same({ "bank", "9d", "older than 7 days: open your bank" }, partRow(card, "bank"))
		assert.are.same({ "mail", "1h", "changed as you closed it: open a mailbox again" }, partRow(card, "mail"))
	end)

	it("says the level cap in the row for experience", function()
		open()
		local x = w:enableXp()
		x.xp, x.max, x.rested = 0, 0, nil
		w:click(home().refresh)
		assert.are.same({ "xp", "0s", "at the level cap: no experience to read" }, partRow(newest(), "xp"))
	end)

	describe("in combat", function()
		it("reads nothing, saves nothing, shows no card, and the line beside the button says so", function()
			open()
			w.state.combat = true
			local builds = 0
			local build = w.ns.Snapshot.build
			w.ns.Snapshot.build = function(...)
				builds = builds + 1
				return build(...)
			end
			w:click(home().refresh)
			assert.are.equal(0, builds)
			assert.are.equal(0, #w.ns.UI.Window.cards())
			assert.is_nil(S.db(w).snapshots[S.KEY])
			assert.are.equal("home", w.ns.UI.Window.view())
			assert.is_true(home().note._shown)
			assert.are.equal("In combat: nothing was read. Click Refresh again after the fight.", home().note:GetText())
		end)

		it("prints nothing in chat", function()
			open()
			local before = #w.printed
			w.state.combat = true
			w:click(home().refresh)
			assert.are.equal(before, #w.printed)
		end)

		it("the line goes once a click out of combat worked", function()
			open()
			w.state.combat = true
			w:click(home().refresh)
			w.state.combat = false
			w:click(home().refresh)
			assert.are.equal("What the addon knows", newest().title)
			w.ns.UI.Window.showHome()
			assert.are_not.equal("In combat: nothing was read. Click Refresh again after the fight.",
				home().note:GetText())
		end)

		it("the line goes when Home is shown again after the fight", function()
			open()
			w.state.combat = true
			w:click(home().refresh)
			w.state.combat = false
			w.ns.UI.Window.showHome()
			assert.is_false(home().note._shown)
		end)
	end)

	it("says the age of the player's own auctions, read at the auction house before the click", function()
		open()
		w:click(home().refresh)
		assert.are.same({ "auctions", "-", "missing: open the Auctions tab at the auction house" },
			partRow(newest(), "auctions"))
		local o = w:enableOwnedAuctions()
		w.auction.open()
		w.auction.ownedUpdated()
		w:advance(0.4)
		w.auction.close()
		local read = { GetNumOwnedAuctions = o.calls.GetNumOwnedAuctions, GetOwnedAuctionInfo = o.calls.GetOwnedAuctionInfo,
			HasFullOwnedAuctionResults = o.calls.HasFullOwnedAuctionResults }
		w.epoch = w.epoch + 7200
		w:click(home().refresh)
		assert.are.same({ "auctions", "2h", "ok" }, partRow(newest(), "auctions"))
		-- the click asks the client for no auction: it shows the record of the last read
		assert.are.same(read, o.calls)
		assert.are.same({}, w.auction.forbidden)
		-- nothing changed since the close saved it
		assert.is_truthy(table.concat(section(newest(), "Refresh").lines, "\n"):find(
			"Not saved: nothing changed since the last save.", 1, true))
	end)

	it("Home shows the button, its line and the tile My auctions together", function()
		w = S.login()
		w:enableTSM({ prices = { [2840] = { DBMinBuyout = 45, DBMarket = 60 } } })
		w:enableXp({ xp = 4200, max = 21300, rested = 6390, resting = true })
		w:enableBank()
		w:enableMail()
		w:slash("")
		assert.is_true(home().refresh._shown)
		assert.is_true(w:hasText("My auctions"))
		assert.is_true(home().note._shown)
		assert.are.equal("Not read lately: bank (never), mailbox (never)", home().note:GetText())
		local titles = {}
		for _, t in ipairs(w.ns.UI.Window.quickAnswers()) do
			titles[#titles + 1] = t.title
		end
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Spells to train", "My auctions",
			"Worth selling", "Craft to sell", "My character" }, titles)
		-- a click on Refresh leaves the tile where it is
		w:click(home().refresh)
		assert.are.equal("What the addon knows", newest().title)
		w.ns.UI.Window.showHome()
		assert.is_true(w:hasText("My auctions"))
		assert.is_true(home().refresh._shown)
		assert.are.equal("Not read lately: bank (never), mailbox (never)", home().note:GetText())
	end)

	it("reads only: no bank, mailbox or guild bank function is called, and nothing is asked of the server", function()
		open()
		local b, box, g = w:enableBank(), w:enableMail(), w:enableGuildBank()
		local calls = 0
		for _, name in ipairs({ "GetInboxNumItems", "GetInboxHeaderInfo", "GetInboxItem", "GetCurrentGuildBankTab",
			"GetGuildBankItemInfo", "GetGuildBankItemLink" }) do
			local f = rawget(w.env, name)
			rawset(w.env, name, function(...)
				calls = calls + 1
				return f(...)
			end)
		end
		w:click(home().refresh)
		assert.are.equal(0, calls)
		assert.are.equal(0, #b.calls)
		assert.are.equal(0, #g.read)
		assert.is_not_nil(box)
		assert.are.equal("What the addon knows", newest().title)
	end)

	it("shows a card about the save when the character cannot be named", function()
		open()
		w.state.name = nil
		w:click(home().refresh)
		local card = newest()
		assert.is_true(w.ns.Cards.validate(card))
		assert.is_nil(S.db(w).snapshots[S.KEY])
		-- what could be read is shown, although it could not be saved
		assert.are.equal("snapshot", card.kind)
		assert.are.equal("What the addon knows", card.title)
		assert.are.same({ "Read now: every part that needs no open window.",
			"Not saved: the character name or realm could not be read." }, section(card, "Refresh").lines)
		assert.are.same({ "money", "0s", "ok" }, partRow(card, "money"))
	end)

	it("shows the card without the game data addon too", function()
		open({ data = "missing" })
		w:click(home().refresh)
		assert.are.equal("What the addon knows", newest().title)
		assert.are.same({ "spells", "-", "missing: reload with the data addon loaded" }, partRow(newest(), "spells"))
	end)

	describe("older saves of other characters", function()
		local function legacyText(name)
			local other = S.login()
			other.state.name = name
			return assert(other.ns.Snapshot.save())
		end

		it("a click decodes one, says how many still wait, and starts the steps again", function()
			local db = S.db(S.login())
			for i = 1, 4 do
				db.snapshots["Synthetic-Old0" .. i] = legacyText("Old0" .. i)
			end
			open(nil, db)
			w.state.combat = true -- the steps after login stop at a fight
			w:advance(w.ns.Parts.OTHERS_SETTLE + 1)
			assert.are.equal(0, #w.timers)
			w.state.combat = false
			local decodes = 0
			local decode = w.ns.Codec.decode
			w.ns.Codec.decode = function(...)
				decodes = decodes + 1
				return decode(...)
			end
			w:click(home().refresh)
			assert.are.equal(1, decodes, "the click's one build decodes one saved text")
			assert.are.equal("Other characters: 3 older saves are still to be read, one at a time. Click Refresh again "
				.. "in a moment.", section(newest(), "Refresh").lines[3])
			assert.are.equal(1, #w.timers, "the steps run again")
			w:run()
			assert.are.equal(4, decodes)
			w.ns.UI.Window.showHome()
			w:click(home().refresh)
			assert.is_nil(section(newest(), "Refresh").lines[3])
			assert.are.equal(4, decodes)
		end)
	end)

	it("adds no slash command", function()
		open()
		local names = {}
		for name in pairs(w.env.SlashCmdList) do
			names[#names + 1] = name
		end
		assert.are.same({ "ORACLE" }, names)
		w:slash("refresh")
		w:run()
		assert.is_false(S.contains(S.titles(w), "What the addon knows"))
	end)
end)
