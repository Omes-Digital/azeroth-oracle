local S = require("tests.lua.stub.support")
local wow = require("tests.lua.stub.wow")

-- The client side of the fix pass after the review of the whole stack (G1 to G8, rows 74 and 75 of contract 14).
-- Each block began as the reviewer's probe and failed before the fix.

local function settingsChecks(w)
	w.ns.UI.Window.showSection("settings")
	return w.ns.UI.Window.sectionWidgets().checks
end

local function sectionOf(card, heading)
	for _, sec in ipairs(card.sections) do
		if sec.heading == heading then
			return sec
		end
	end
end

describe("G1: only the run's own card ends the working state", function()
	local function slowWorld()
		local w = S.login()
		S.tool(w, "slow_tool", function(ctx)
			for _ = 1, 40 do
				ctx.checkpoint()
			end
			local card = w.ns.Cards.new(ctx, "whatnext", "Slow result")
			card.sections[1] = { lines = w.ns.Json.array({ "done" }) }
			card.sources[1] = { name = "Test" }
			return card, {}
		end)
		w.profileStep = 10 -- every checkpoint yields: the run takes a frame a step
		return w
	end

	it("Help, a card of the window and an Ask card leave the bar and Working ... as they are", function()
		local w = slowWorld()
		local Window = w.ns.UI.Window
		assert.is_true(w.ns.Runner.run("slow_tool", {}))
		w:frame()
		local bar = Window.progress()
		assert.are.equal("busy", bar.mode)
		Window.showSection("help")
		assert.is_true(w.ns.Runner.busy())
		assert.are.equal("busy", bar.mode)
		assert.is_true(bar.bar._shown)
		assert.is_true(Window.working())
		Window.addCard(S.card(w, "A scan summary", "price"), { show = true })
		w.ns.Slash.askCard("should I respec to fury")
		assert.is_true(Window.working())
		assert.are.equal("busy", bar.mode)
		w:frame()
		assert.are.equal("busy", bar.mode)
		w:run(1000)
		assert.is_false(w.ns.Runner.busy())
		assert.is_false(Window.working())
		assert.are.equal("Slow result", Window.cards()[1].title)
		assert.are.equal("idle", bar.mode)
		assert.is_false(bar.bar._shown)
	end)

	it("the refusal of Refresh names what runs", function()
		local w = slowWorld()
		local Window = w.ns.UI.Window
		w.ns.Runner.run("slow_tool", {})
		w:frame()
		Window.showSection("home")
		w:click(Window.homeWidgets().refresh)
		assert.are.equal("Busy with a tool: try again when its card is there.", Window.homeWidgets().note._text)
		w:run(1000)
		-- a question in plain words runs a tool too, and the note says it is a question
		w.ns.Runner.run("slow_tool", {}, "a slow question")
		w:frame()
		Window.showSection("home")
		w:click(Window.homeWidgets().refresh)
		assert.are.equal("Busy with a question: try again when the answer is there.", Window.homeWidgets().note._text)
		assert.are.equal("question", w.ns.Runner.running())
		w:run(1000)
		assert.is_nil(w.ns.Runner.running())
	end)

	it("an abort ends it", function()
		local w = slowWorld()
		w.ns.Runner.run("slow_tool", {})
		w:frame()
		assert.is_true(w.ns.UI.Window.working())
		w.ns.Runner.abort("combat")
		assert.is_false(w.ns.UI.Window.working())
		assert.are.equal("idle", w.ns.UI.Window.progress().mode)
	end)
end)

describe("G2 and H2: a card from outside the game", function()
	local function outsideCard(w)
		local card = S.card(w, "Model answer", "profession")
		card.sections[2] = { heading = "Sell", table = { columns = { "Item", "Price" },
			rows = { { "Linen Cloth", "5g 00s 00c" } }, items = { 19019 } } }
		card.sections[3] = { heading = "Two", columns = {
			{ heading = "A", table = { columns = { "Item" }, rows = { { "Linen Cloth" } }, items = { 19019 } } },
			{ heading = "B", lines = { "x" } },
		} }
		card.refs = { { type = "item", id = 19019, name = "Linen Cloth", quality = 1 } }
		card.actions = {
			{ type = "scan", label = "Scan prices", data = { items = { 999999, 2589 } } },
			{ type = "tomtom_waypoint", label = "Waypoint", requires = "TomTom",
				data = { title = "There", map = 1429, x = 4000, y = 5000 } },
			{ type = "auctionator_list", label = "List", requires = "Auctionator",
				data = { name = "x", items = { { name = "Linen Cloth", qty = 1 } } } },
			{ type = "fill", label = "Copper Bar", data = { text = "how much is copper bar" } },
			{ type = "copy", label = "Copy", data = { text = "copy me" } },
		}
		return card
	end

	for _, origin in ipairs({ "paste", "inbox" }) do
		it("keeps no refs, no item ids and no action but copy (" .. origin .. ")", function()
			local w = S.login()
			local text = S.answerText(w, { cards = { outsideCard(w) } })
			local kind, payload = w.ns.Codec.decode(text, "cards")
			assert.are.equal("cards", kind)
			assert.are.equal(19019, payload.cards[1].sections[2].table.items[1])
			w.ns.Ask.acceptAnswer(payload, origin)
			local shown = w.ns.UI.Window.cards()[1]
			assert.is_nil(shown.refs)
			assert.is_nil(shown.sections[2].table.items)
			assert.is_nil(shown.sections[3].columns[1].table.items)
			assert.are.same({ "copy" }, S.actionTypes(shown))
			assert.is_nil(w.ns.UI.Window.lastScanItems(), "nothing feeds the Scan prices button")
			local rows = w.ns.UI.Window.rows()
			assert.is_true(#rows >= 1)
			for _, row in ipairs(rows) do
				assert.is_nil(rawget(row, "item"))
				assert.is_nil(row._scripts.OnEnter)
			end
			assert.is_true(w.ns.Cards.validate(shown))
		end)
	end

	it("a card the game made keeps its item ids and actions", function()
		local w = S.login()
		local card = outsideCard(w)
		card.actions = { card.actions[1], card.actions[5] }
		w.ns.UI.Window.addCard(card, { show = true })
		local shown = w.ns.UI.Window.cards()[1]
		assert.are.equal(19019, shown.sections[2].table.items[1])
		assert.are.same({ "scan", "copy" }, S.actionTypes(shown))
	end)
end)

describe("G3: a part switched off goes from every character", function()
	-- Character A (Testchar) has read its mailbox and logged out; B logs in on the same account.
	local function twoCharacters()
		local a = S.login()
		a:enableMail()
		a:fire("MAIL_SHOW")
		a:fire("MAIL_INBOX_UPDATE")
		a:advance(0.4)
		a:fire("MAIL_CLOSED")
		a:advance(0.4)
		local db = S.db(a)
		assert.is_table(db.chars[S.KEY].mail)
		a:logout()
		local _, payload = a.ns.Codec.decode(db.snapshots[S.KEY], "snap")
		assert.is_table(payload.mail)
		local b = wow.new()
		b.state.name = "Bravo"
		b:login(db)
		assert.are_not.equal(S.KEY, b.ns.Snapshot.key())
		return b, db
	end

	local function storedMail(w, db)
		local text = db.snapshots[S.KEY]
		if text == nil then
			return nil
		end
		local kind, payload = w.ns.Codec.decode(text, "snap")
		assert.are.equal("snap", kind)
		return payload.mail, payload
	end

	it("switch Mail off on B, log out at once: neither A's record nor A's stored text holds mail", function()
		local b, db = twoCharacters()
		b:click(settingsChecks(b).mail)
		assert.is_false(db.settings.parts.mail)
		b:logout()
		assert.is_nil(db.chars[S.KEY].mail)
		assert.is_nil(storedMail(b, db))
		assert.is_table(db.chars[S.KEY].about, "what B lists of A stays")
	end)

	it("a save starts the steps, and a step writes A's text again without the part, one text a step", function()
		local b, db = twoCharacters()
		b:click(settingsChecks(b).mail)
		b.ns.UI.Window.showSection("home")
		b:click(b.ns.UI.Window.homeWidgets().refresh)
		assert.is_nil(db.chars[S.KEY].mail, "the record goes with the save")
		local decodes = 0
		local decode = b.ns.Codec.decode
		b.ns.Codec.decode = function(...)
			decodes = decodes + 1
			return decode(...)
		end
		b:run(2000)
		assert.are.equal(1, decodes)
		b.ns.Codec.decode = decode
		local mail, payload = storedMail(b, db)
		assert.is_nil(mail)
		assert.are.equal("Testchar", payload.character.name)
		assert.is_table(payload.bags, "the rest of A's text stays")
		b:logout()
		mail, payload = storedMail(b, db)
		assert.is_nil(mail)
		assert.is_table(payload)
	end)

	it("no step decodes in combat", function()
		local b, db = twoCharacters()
		b:click(settingsChecks(b).mail)
		b.ns.UI.Window.showSection("home")
		b:click(b.ns.UI.Window.homeWidgets().refresh)
		b.state.combat = true
		b:run(2000)
		assert.is_table((storedMail(b, db)))
	end)

	it("the Settings tooltip says it goes from every character", function()
		local w = S.login()
		local check = settingsChecks(w).mail
		w.tooltip.lines = {}
		check:Hover()
		local all = {}
		for _, line in ipairs(w.tooltip.lines) do
			all[#all + 1] = type(line) == "table" and tostring(line.text or line[1]) or tostring(line)
		end
		assert.is_truthy(table.concat(all, " "):find("from every character", 1, true))
	end)
end)

describe("G4: the helper light changes only for an answer file the game takes", function()
	local NOW = S.NOW
	local BAD = {
		"ns.inboxData = { v = 1, id = 'q1795392000-1', answer = 5, answeredAt = 1 }",
		"ns.inboxData = { v = 1, id = string.rep('a', 41), answer = 'x', answeredAt = 1 }",
	}
	for i, src in ipairs(BAD) do
		it("case " .. i, function()
			local w = wow.new()
			assert(loadstring("local ns = ...\n" .. src))(w.ns)
			w:login({ v = 1, pending = { id = "q1795392000-1", text = "q", askedAt = NOW, key = S.KEY, snapshot = "x" } })
			local lines, seen = w.ns.UI.Window.helperLines()
			assert.are.equal("The helper last wrote an answer the game has read: never.", lines[1])
			assert.is_false(seen)
		end)
	end
end)

describe("row 74 and G5: a switched-off part on the tool cards", function()
	it("reaches ctx as a list of part names, and nothing else of the settings does", function()
		local w = S.login({ noTools = true })
		local seen
		S.tool(w, "spy", function(ctx)
			seen = ctx
			local card = w.ns.Cards.new(ctx, "whatnext", "Spy")
			card.sections[1] = { lines = w.ns.Json.array({ "x" }) }
			card.sources[1] = { name = "Test" }
			return card, {}
		end)
		local parts = S.db(w).settings.parts
		parts.mail, parts.auctions = false, false
		S.db(w).settings.sound = false
		w.ns.Runner.run("spy", {})
		w:run(100)
		table.sort(seen.off)
		assert.are.same({ "auctions", "mail" }, seen.off)
		for _, name in ipairs(seen.off) do
			assert.is_string(name)
		end
		assert.is_nil(seen.settings)
		assert.is_nil(seen.sound)
		assert.is_nil(seen.lessMotion)
		parts.mail, parts.auctions = nil, nil
		w.ns.Runner.run("spy", {})
		w:run(100)
		assert.are.same({}, seen.off)
	end)

	it("the snapshot card says switched off in Settings for such a part", function()
		local w = S.login()
		S.db(w).settings.parts.auctions = false
		S.run(w, "character_snapshot")
		w:run(300)
		local card = w.ns.UI.Window.cards()[1]
		assert.are.equal("snapshot", card.kind)
		local rows = {}
		for _, row in ipairs(sectionOf(card, "Parts").table.rows) do
			rows[row[1]] = row[3]
		end
		assert.are.equal("switched off in Settings", rows.auctions)
		for _, warning in ipairs(card.warnings) do
			assert.is_nil(warning:find("auctions", 1, true), warning)
		end
	end)

	it("listing advice for your auctions says switched off in Settings instead of open the Auctions tab", function()
		local w = S.login()
		S.db(w).settings.parts.auctions = false
		S.run(w, "sell_advice")
		w:run(300)
		local text = w.ns.Json.encode(w.ns.UI.Window.cards()[1])
		assert.is_truthy(text:find("switched off in Settings", 1, true), text)
		assert.is_nil(text:find("Auctions tab", 1, true), text)
	end)
end)

describe("G6: a new card fades in by the window's own handler", function()
	it("ramps the alpha in an OnUpdate that runs only while the fade runs", function()
		local w = S.login()
		w:slash("")
		local Window = w.ns.UI.Window
		local pane = Window.panes()
		Window.addCard(S.card(w, "One"))
		assert.are.same({}, w.fades, "Blizzard's UIFrameFadeIn is never called")
		assert.are.equal(0, pane:GetAlpha())
		assert.is_truthy(S.contains(w:updating(), pane))
		for _ = 1, 30 do
			w:frame()
		end
		assert.are.equal(1, pane:GetAlpha())
		assert.is_falsy(S.contains(w:updating(), pane), "the handler goes when the fade is done")
		-- with Less motion, or while nobody sees it: no fade
		S.db(w).settings.lessMotion = true
		Window.addCard(S.card(w, "Still"))
		assert.are.equal(1, pane:GetAlpha())
		assert.is_falsy(S.contains(w:updating(), pane))
	end)

	it("is gone from the manifest and from every Game file", function()
		local w = S.login()
		for _, name in ipairs(w.ns.Safe.manifest.functions) do
			assert.are_not.equal("UIFrameFadeIn", name)
		end
		local handle = io.popen("grep -rlE 'UIFrameFadeIn(\"|\\()' AzerothOracle")
		local found = handle:read("*a")
		handle:close()
		assert.are.equal("", found)
	end)
end)

describe("G7: Ask reaches ReloadUI only through Safe.api", function()
	it("has no bare call of the global", function()
		for _, file in ipairs({ "AzerothOracle/Game/Ask.lua" }) do
			local f = assert(io.open(file, "r"))
			local n = 0
			for line in f:lines() do
				n = n + 1
				local code = line:gsub("%-%-.*$", "")
				assert.is_nil(code:find("[^%w_\"%.]ReloadUI%s*%(") or code:find("^ReloadUI%s*%("), file .. ":" .. n)
			end
			f:close()
		end
	end)

	it("still reloads once on the two clicks", function()
		local w = S.login()
		w.ns.Ask.loadAnswer("q1")
		assert.are.equal(1, w.reloads)
		w.ns.Ask.submit("what should I do next")
		assert.are.equal(2, w.reloads)
	end)
end)

describe("G8: a part of the price file counts as loaded only when its first row can be read", function()
	local old = wow.PRICE_STUB
	after_each(function()
		wow.PRICE_STUB = old
	end)
	local NOW = S.NOW
	local BAD = {
		"Horde = { at = " .. NOW .. ", n = 1, first = { 'a' }, rows = { ';1,2,3,4;' } }",
		"Horde = { at = " .. NOW .. ", n = 1, first = { 5 }, rows = { ';1,2,3,4;' } }",
		"Horde = { at = " .. NOW .. ", n = 2, first = { 1, {} }, rows = { ';1,2,3,4;', ';9,1,1,1;' } }",
	}
	for i, part in ipairs(BAD) do
		it("case " .. i, function()
			wow.PRICE_STUB = "local _, ns = ...\nns.publicPrices = { v = 1, region = 'eu', realm = 'normal', "
				.. part .. " }\n"
			local w = wow.new()
			w.state.faction = "Horde"
			w:login()
			assert.is_false(w.ns.PublicPrices.available())
			w:slash("help")
			local status = sectionOf(w.ns.UI.Window.cards()[1], "Status")
			assert.are.equal("TSM price file from the helper: not loaded.", status.lines[4])
		end)
	end

	it("a part whose first row reads is loaded", function()
		wow.PRICE_STUB = "local _, ns = ...\nns.publicPrices = { v = 1, region = 'eu', realm = 'normal', Horde = { at = "
			.. NOW .. ", n = 2, first = { 1 }, rows = { ';1,2,3,4,;9,1,1,1;' } } }\n"
		local w = wow.new()
		w.state.faction = "Horde"
		w:login()
		assert.is_true(w.ns.PublicPrices.available())
	end)
end)

describe("row 75: a card action that fills the question box", function()
	local function fillCard(w, text)
		local card = S.card(w, "With a fill")
		card.actions = { { type = "fill", label = "Copper Bar", data = { text = text } } }
		return card
	end

	it("is valid with a text of 1 to 500 characters and nothing else", function()
		local w = S.login()
		local V = w.ns.Cards.validate
		assert.is_true(V(fillCard(w, "how much is copper bar")))
		assert.is_falsy(V(fillCard(w, "")))
		assert.is_falsy(V(fillCard(w, string.rep("a", 501))))
		local card = fillCard(w, "x")
		card.actions[1].data.extra = 1
		assert.is_falsy(V(card))
	end)

	it("puts its text into the box and runs nothing; Enter sends it", function()
		local w = S.login()
		w:slash("")
		local Window = w.ns.UI.Window
		Window.addCard(fillCard(w, "how much is copper bar"), { show = true })
		local count = #Window.cards()
		w:click(S.cardButton(w, "Copper Bar"))
		local box = S.named(w, "AzerothOracleFrameQuestion")
		assert.are.equal("how much is copper bar", box:GetText())
		assert.is_false(w.ns.Runner.busy())
		assert.are.equal(count, #Window.cards())
		box._scripts.OnEnterPressed(box)
		assert.are.equal(count + 1, #Window.cards())
		assert.are.equal("Ask the helper", Window.cards()[1].title)
		assert.are.equal("how much is copper bar", Window.cards()[1].actions[1].data.question)
	end)

	it("makes the names of Did you mean clickable on a lookup run for a question", function()
		local w = S.login()
		w.ns.Runner.run("lookup", w.ns.Json.object({ query = "coper bar" }), "where can I find coper bar")
		w:run(300)
		local card = w.ns.UI.Window.cards()[1]
		assert.are.equal("lookup", card.kind)
		local fills = {}
		for _, a in ipairs(card.actions) do
			if a.type == "fill" then
				fills[#fills + 1] = a.data.text
			end
		end
		assert.are.same({ "where can I find Copper Bar" }, fills)
		assert.is_true(w.ns.Cards.validate(card))
	end)
end)
