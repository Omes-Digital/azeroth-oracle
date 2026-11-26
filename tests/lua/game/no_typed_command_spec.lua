local S = require("tests.lua.stub.support")
local wow = require("tests.lua.stub.wow")
local helper = require("tests.lua.helper")

-- The owner's rule (9.6): nothing the addon shows tells the player to type a command. The one place that names
-- "/oracle" is the section "Typed shortcuts" of the Help card. This spec reads what the addon produces, not its
-- source: every card that reaches the window, every chat line, every drawn text and every tooltip, over the ways
-- through the addon below. A text that names a slash command anywhere else fails here.

local SHORTCUTS = "Typed shortcuts"

-- A command in a text: "/oracle", "/reload", or any "type /word".
local function command(text)
	if type(text) ~= "string" then
		return nil
	end
	local lower = text:lower()
	return lower:match("/oracle") or lower:match("/reload") or lower:match("/rl%f[%A]") or lower:match("type%s+/%a+")
end

local function Collector()
	local c = { texts = {}, n = 0, cards = 0 }

	function c.add(where, text)
		if type(text) == "string" and text ~= "" then
			c.n = c.n + 1
			c.texts[#c.texts + 1] = { where = where, text = text }
		end
	end

	-- Every string of a card. The lines of the Help card's shortcut section are the one exemption.
	function c.card(card, where)
		c.cards = c.cards + 1
		where = where or ("card '" .. tostring(card.title) .. "'")
		c.add(where, card.title)
		c.add(where, card.subtitle)
		local function section(s, exempt)
			c.add(where, s.heading)
			for _, line in ipairs(s.lines or {}) do
				if not exempt then
					c.add(where, line)
				end
			end
			if s.table then
				for _, name in ipairs(s.table.columns) do
					c.add(where, name)
				end
				for _, row in ipairs(s.table.rows) do
					for _, cell in ipairs(row) do
						c.add(where, cell)
					end
				end
			end
			for _, inner in ipairs(s.columns or {}) do
				section(inner, false)
			end
		end
		for _, s in ipairs(card.sections or {}) do
			section(s, card.kind == "help" and card.title == "Azeroth Oracle help" and s.heading == SHORTCUTS)
		end
		for _, warning in ipairs(card.warnings or {}) do
			c.add(where, warning)
		end
		for _, action in ipairs(card.actions or {}) do
			c.add(where, action.label)
			if action.type == "copy" and type(action.data) == "table" then
				c.add(where, action.data.text)
			end
		end
		for _, source in ipairs(card.sources or {}) do
			c.add(where, source.name)
			c.add(where, source.note)
		end
	end

	-- Hooks a world: every card handed to the window is read.
	function c.watch(w)
		local addCard = w.ns.UI.Window.addCard
		w.ns.UI.Window.addCard = function(card, opts)
			local shown = addCard(card, opts)
			c.card(shown)
			return shown
		end
	end

	-- What the world printed, what its window draws apart from a card's own text, and every tooltip. The drawn
	-- text is read on Home, where no card is drawn: the cards are read whole as they arrive.
	function c.sweep(w, label)
		for _, line in ipairs(w.printed) do
			c.add(label .. " chat", line)
		end
		local Window = w.ns.UI.Window
		Window.showHome()
		for _, text in ipairs(w:allText()) do
			c.add(label .. " drawn", text)
		end
		for _, frame in ipairs(w.frames) do
			if frame._scripts.OnEnter and frame._shown and (frame._enabled or frame._motionWhileDisabled) then
				w.tooltip.lines = {}
				frame._scripts.OnEnter(frame)
				for _, line in ipairs(w.tooltip.lines) do
					c.add(label .. " tooltip", line)
				end
				if frame._scripts.OnLeave then
					frame._scripts.OnLeave(frame)
				end
			end
		end
	end

	function c.offenders()
		local out = {}
		for _, t in ipairs(c.texts) do
			local hit = command(t.text)
			if hit then
				out[#out + 1] = t.where .. ": " .. t.text
			end
		end
		return out
	end

	return c
end

describe("no text tells the player to type a command (9.6)", function()
	it("the check itself finds a command where there is one", function()
		assert.is_truthy(command("Type /oracle cancel to drop the question."))
		assert.is_truthy(command("then type /reload."))
		assert.is_truthy(command("Then Type  /foo now"))
		assert.is_truthy(command("another /oracle scan continues"))
		assert.is_nil(command("Click Cancel to drop the question."))
		assert.is_nil(command("Priced 2 of 3 items. 50/50."))
		local c = Collector()
		c.card({ kind = "help", title = "Azeroth Oracle help", sections = {
			{ heading = SHORTCUTS, lines = { "/oracle help  shows this card" } },
			{ heading = "Status", lines = { "use /oracle transport paste" } },
		} })
		assert.are.same({ "card 'Azeroth Oracle help': use /oracle transport paste" }, c.offenders())
		-- the exemption is the Help card's alone
		c = Collector()
		c.card({ kind = "answer", title = "Other", sections = { { heading = SHORTCUTS, lines = { "/oracle x" } } } })
		assert.are.equal(1, #c.offenders())
	end)

	it("in the game: login, Home, Help, every way to ask, every built-in route, the scan", function()
		local c = Collector()

		-- a first login ever, the window, Home, Help, both transports, a stored and a waiting question
		local w = S.login()
		c.watch(w)
		w:slash("")
		w:click(w:findButton("Help"))
		-- every section of the window, the first steps brought back, and the suggestions under the box
		for _, name in ipairs({ "market", "character", "settings", "help", "home" }) do
			w.ns.UI.Window.showSection(name)
			c.sweep(w, "section " .. name)
		end
		w.ns.UI.Window.firstSteps()
		local box = S.named(w, "AzerothOracleFrameQuestion")
		box:Type("wha")
		assert.is_true(#w.ns.UI.Window.suggestions() > 0)
		c.sweep(w, "suggestions")
		box:Type("")
		w:slash("should I respec to fury")
		w:click(w:findButton("Questions: reload"))
		w:slash("should I respec to fury")
		w:click(S.cardButton(w, "Ask")) -- the copy box
		w:click(w:findButton("Questions: copy and paste"))
		w:slash("transport")
		w:slash("cancel")
		w:slash("ask " .. string.rep("x", 501))
		w:slash("scan") -- nothing to scan
		w:slash("copy")
		w:slash("paste")
		w:click(S.named(w, "AzerothOracleCopyFrameDecode")) -- an empty paste
		w:slash("ask will this reload")
		w:click(S.cardButton(w, "Ask")) -- the stub does not reload: the card of a blocked reload
		c.sweep(w, "first world")
		local waiting = S.login(nil, S.db(w))
		c.watch(waiting)
		waiting.ns.UI.Window.addCard(waiting.ns.Ask.pendingCard(S.db(waiting).pending, "The answer file could not be "
			.. "read: crc."), { show = true })
		waiting:click(S.cardButton(waiting, "Cancel"))
		c.sweep(waiting, "waiting world")

		-- an answer file that cannot be read
		local bad = S.login(nil, S.db(w))
		c.watch(bad)
		S.db(bad).pending = { id = "q1795392000-9", text = "broken", askedAt = S.NOW }
		bad.ns.inboxData = { v = 1, id = "q1795392000-9", answeredAt = S.NOW, answer = "AO1.cards.9.00000000.x" }
		bad.ns.Ask.onLogin()
		c.sweep(bad, "bad answer")

		-- a character whose name the client hides
		local hidden = S.login()
		c.watch(hidden)
		hidden:slash("ask anything")
		hidden.state.name = nil
		hidden:click(S.cardButton(hidden, "Ask"))
		c.sweep(hidden, "hidden name")

		-- combat, and a client without the game data
		for label, opts in pairs({ combat = { combat = true }, ["no data"] = { data = "missing" } }) do
			local x = S.login(opts)
			c.watch(x)
			for _, text in ipairs({ "", "help", "scan", "copy", "ask x", "blacksmithing 1 to 200", "my auctions" }) do
				x:slash(text)
				x:run()
			end
			local refresh = x.ns.UI.Window.homeWidgets()
			if refresh then
				x.ns.UI.Window.showHome()
				x:click(refresh.refresh)
			end
			c.sweep(x, label)
		end

		-- every question of the parser's cases through the real runner, and the Home tiles and examples
		local cases = helper.readJson(w.ns, "tests/fixtures/parser-cases.json")
		assert.is_true(#cases >= 200)
		local r = S.login()
		c.watch(r)
		local before = c.cards
		for _, case in ipairs(cases) do
			r:slash(case.text)
			r:run()
		end
		-- one case is the empty text, which opens the window and asks nothing
		assert.is_true(c.cards - before >= #cases - 1, "every question gave a card")
		r.ns.UI.Window.showHome()
		for _, tile in ipairs(r.ns.UI.Window.homeWidgets().tiles) do
			r:click(tile)
			r:run()
			r.ns.UI.Window.showHome()
		end
		r:click(r.ns.UI.Window.homeWidgets().refresh)
		c.sweep(r, "runner world")

		-- the scan: a summary with items left out, a stop, and no auction house
		local a = S.auctionLogin()
		c.watch(a)
		a.auction.items[2835] = S.commodity({ { unit = 40, qty = 20 } })
		a.ns.Scan.start({ 2835, 2841 }, { leftOut = 3 })
		a:run()
		a.auction.items[2840] = S.commodity({ { unit = 5, qty = 1 } }, { silent = true })
		a.ns.Scan.start({ 2840 })
		a:slash("scan")
		a.auction.close()
		a.ns.Scan.start({ 2835 })
		a:run()
		c.sweep(a, "scan world")

		assert.is_true(c.n > 2000, "texts read: " .. c.n)
		assert.are.same({}, c.offenders())
	end)

	it("on the helper: every tool without a character, without prices and with empty arguments", function()
		local c = Collector()
		local ns = helper.loadAddon()
		local data = helper.dataMini()
		local argsFor = {
			profession_plan = { { profession = "Blacksmithing" }, { profession = "Blacksmithing", target = 300 },
				{ profession = "Nonsense" } },
			price_check = { { items = { "Copper Bar" } }, { items = { "No Such Thing" } } },
			sell_advice = { {}, { scope = "bags" }, { items = { "Copper Bar" } } },
			craft_profit = { {}, { profession = "Blacksmithing" } },
			lookup = { { query = "copper ore" }, { query = "zzzz" } },
			gear_upgrade = { {}, { slot = "chest" } },
			spells_to_train = { {}, { level = 10 } },
		}
		local ran = 0
		for _, record in ipairs(ns.Registry.list()) do
			if record.host == "lua" then
				for _, args in ipairs(argsFor[record.name] or { {} }) do
					for _, overrides in ipairs({ { data = data }, { data = false } }) do
						local ctx = helper.ctx(ns, overrides)
						local card = ns.Registry.run(ctx, record.name, ns.Json.object(args))
						assert.are.equal("table", type(card), record.name)
						c.card(card, "helper " .. record.name)
						ran = ran + 1
					end
				end
			end
		end
		assert.is_true(ran >= 30, "tools run: " .. ran)
		assert.are.same({}, c.offenders())
	end)
end)
