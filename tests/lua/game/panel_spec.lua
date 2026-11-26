local S = require("tests.lua.stub.support")
local helper = require("tests.lua.helper")

-- Every function in the panel (9.6): what a player had to type has a control in the window. The transport setting,
-- Cancel on the card of a waiting question, a way to send any typed question to the helper, and the Reload button.

local function boxOf(w)
	return S.named(w, "AzerothOracleFrameQuestion")
end

describe("the panel has a control for what the commands do (9.6)", function()
	local w, Window

	before_each(function()
		w = S.login()
		Window = w.ns.UI.Window
		w:slash("")
	end)

	describe("how questions reach the helper", function()
		it("a button names the transport and a click switches it", function()
			local button = w:findButton("Questions: reload")
			assert.is_not_nil(button)
			local printed = #w.printed
			w:click(button)
			assert.are.equal("paste", S.db(w).settings.transport)
			assert.is_nil(w:findButton("Questions: reload"))
			assert.is_not_nil(w:findButton("Questions: copy and paste"))
			assert.is_true(w:hasText("Questions go by copy and paste"))
			w:click(w:findButton("Questions: copy and paste"))
			assert.are.equal("reload", S.db(w).settings.transport)
			assert.is_true(w:hasText("Questions go by reload"))
			assert.are.equal(0, w.reloads)
			assert.are.equal(printed, #w.printed, "the panel says it in the panel, not in chat")
		end)

		it("its tooltip holds the line the command prints, and follows a click", function()
			local button = w:findButton("Questions: reload")
			button:Hover()
			assert.are.equal("Questions", w.tooltip.lines[1])
			assert.is_true(S.contains(w.tooltip.lines, "Questions go to the helper by reload."))
			assert.is_true(S.contains(w.tooltip.lines, "Click to switch to copy and paste."))
			w:click(button)
			assert.is_true(w.tooltip.shown)
			assert.is_true(S.contains(w.tooltip.lines, "Questions go to the helper by copy and paste."))
			assert.is_true(S.contains(w.tooltip.lines, "Click to switch to reload."))
			button:Unhover()
			assert.is_false(w.tooltip.shown)
		end)

		it("follows the typed shortcut and a saved setting", function()
			w:slash("transport paste")
			assert.is_not_nil(w:findButton("Questions: copy and paste"))
			local saved = S.db(w)
			local w2 = S.login(nil, saved)
			w2:slash("")
			assert.is_not_nil(w2:findButton("Questions: copy and paste"))
		end)

		it("the Ask card made after a click uses the new transport", function()
			w:click(w:findButton("Questions: reload"))
			w.ns.Slash.askCard("should I respec to fury")
			assert.are.same({ "open_companion" }, S.actionTypes(Window.cards()[1]))
		end)
	end)

	describe("Cancel on the card of a waiting question", function()
		local function waiting(question)
			w:slash("ask " .. question)
			w:click(S.cardButton(w, "Ask"))
			local w2 = S.login(nil, S.db(w))
			assert.are.equal("pending", w2.ns.UI.Window.cards()[1].kind)
			return w2
		end

		it("drops the question without a reload and takes the card away", function()
			local w2 = waiting("drop me")
			local cancel = S.cardButton(w2, "Cancel")
			assert.is_not_nil(cancel, "the waiting card has a Cancel button")
			assert.is_true(w2:hasText("Click Cancel to drop the question."))
			w2:click(cancel)
			assert.is_nil(S.db(w2).pending)
			assert.are.equal(0, w2.reloads)
			assert.are.same({}, w2.ns.UI.Window.cards())
			assert.are.equal("home", w2.ns.UI.Window.view())
			assert.is_true(w2.ns.UI.Window.isShown())
			assert.are.equal("Azeroth Oracle: question dropped.", S.lastPrinted(w2))
		end)

		it("leaves the other answers where they are", function()
			local w2 = waiting("keep the rest")
			local W2 = w2.ns.UI.Window
			W2.addCard(S.card(w2, "An answer"), { show = true })
			assert.are.same({ "An answer", "Waiting for the helper" }, S.titles(w2))
			W2.addCard(w2.ns.Ask.pendingCard(S.db(w2).pending), { show = true })
			w2:click(S.cardButton(w2, "Cancel"))
			assert.are.same({ "An answer" }, S.titles(w2))
			assert.are.equal("answer", W2.view())
			assert.is_true(w2:hasText("An answer"))
		end)

		it("the typed shortcut takes the card away too", function()
			local w2 = waiting("typed")
			w2:slash("cancel")
			assert.are.same({}, w2.ns.UI.Window.cards())
		end)

		it("a card of kind pending that came from outside gets no Cancel button", function()
			local card = S.card(w, "Looks like waiting", "pending")
			Window.addCard(card, { show = true })
			assert.is_nil(S.cardButton(w, "Cancel"))
		end)

		it("the card's own actions stay what they were: Cancel is drawn, not stored", function()
			local w2 = waiting("stored")
			local card = w2.ns.UI.Window.cards()[1]
			assert.are.same({ "load_answer" }, S.actionTypes(card))
			assert.is_true(w2.ns.Cards.validate(card))
		end)
	end)

	describe("the Ask button", function()
		it("sends what is in the box to the helper; no tool runs (9.8)", function()
			local runs = 0
			w.ns.Runner.run = function()
				runs = runs + 1
				return true
			end
			boxOf(w):SetText("  blacksmithing 1 to 200 ")
			w:click(w:findButton("Ask"))
			assert.are.equal(0, runs, "no tool runs for a question")
			local card = Window.cards()[1]
			assert.are.equal("Ask the helper", card.title)
			assert.are.equal("blacksmithing 1 to 200", card.actions[1].data.question)
			assert.are.same({ "ask_reload" }, S.actionTypes(card))
			assert.is_true(w:hasText("Question: blacksmithing 1 to 200"))
			assert.is_true(w:hasText("Ask sends this to the helper on your computer."))
			assert.are.equal("", boxOf(w):GetText())
			assert.are.equal(0, w.reloads, "nothing is sent before the click on the card")
		end)

		it("the question is in the history of the box", function()
			boxOf(w):SetText("which talents should I take")
			w:click(w:findButton("Ask"))
			boxOf(w):Arrow("UP")
			assert.are.equal("which talents should I take", boxOf(w):GetText())
		end)

		it("does nothing with an empty box", function()
			boxOf(w):SetText("   ")
			w:click(w:findButton("Ask"))
			assert.are.same({}, Window.cards())
		end)

		it("works without the game data", function()
			local w2 = S.login({ data = "missing" })
			w2:slash("")
			boxOf(w2):SetText("what now")
			w2:click(w2:findButton("Ask"))
			assert.are.equal("Ask the helper", w2.ns.UI.Window.cards()[1].title)
		end)
	end)

	describe("Reload", function()
		it("reloads the interface on the player's click", function()
			w:click(w:findButton("Reload"))
			assert.are.equal(1, w.reloads)
		end)

		it("does nothing in combat and says so", function()
			w.state.combat = true
			w:click(w:findButton("Reload"))
			assert.are.equal(0, w.reloads)
			assert.are.equal("Azeroth Oracle: not in combat.", S.lastPrinted(w))
		end)

		it("is reached through the manifest, and nothing but a click reaches it", function()
			assert.is_true(S.contains(w.ns.Safe.manifest.functions, "ReloadUI"))
			local text = helper.readFile("AzerothOracle/Game/Ask.lua")
			local body = text:match("function Ask%.reload%b()(.-)\nend\n")
			assert.is_not_nil(body)
			assert.is_truthy(body:find('api(nil, "ReloadUI")', 1, true))
			assert.is_nil(body:find("C_Timer", 1, true))
			-- one caller in the Game files, and it is a click handler of the window
			local callers = {}
			for _, entry in ipairs(require("tests.lua.stub.wow").tocLines()) do
				if entry.kind == "game" then
					local n = 0
					for line in io.lines(entry.path) do
						if line:find("Ask.reload(", 1, true) and not line:match("^%s*%-%-") and not line:match("^function ") then
							n = n + 1
						end
					end
					if n > 0 then
						callers[entry.path] = n
					end
				end
			end
			assert.are.same({ ["AzerothOracle/Game/UI/Window.lua"] = 1 }, callers)
		end)

		it("a reload that did not happen names the button, not a command", function()
			w:slash("ask blocked")
			w:click(S.cardButton(w, "Ask"))
			assert.are.equal("Question stored", Window.cards()[1].title)
			assert.is_true(w:hasText("Your interface did not reload. Click Reload to send the question."))
		end)
	end)

	it("every new button has a tooltip of two to four lines", function()
		for _, label in ipairs({ "Ask", "Questions: reload", "Reload" }) do
			local button = w:findButton(label)
			assert.is_not_nil(button, label)
			button:Hover()
			assert.is_true(w.tooltip.shown, label)
			assert.is_true(#w.tooltip.lines >= 2 and #w.tooltip.lines <= 4, label)
			button:Unhover()
			assert.is_false(w.tooltip.shown, label)
		end
	end)

	it("the Refresh tooltip names the auctions among the parts read while open", function()
		Window.homeWidgets().refresh:Hover()
		assert.is_true(S.contains(w.tooltip.lines, "Bank, mailbox, guild bank and auctions are read while you have them open."))
	end)
end)

describe("the Help card (9.6)", function()
	local w, card

	local function section(heading)
		for _, s in ipairs(card.sections) do
			if s.heading == heading then
				return s
			end
		end
	end

	local function has(s, needle)
		for _, line in ipairs(s.lines) do
			if line:find(needle, 1, true) then
				return true
			end
		end
		return false
	end

	before_each(function()
		w = S.login()
		w:slash("help")
		card = w.ns.UI.Window.cards()[1]
	end)

	it("leads with the window, then the tools, then the typed shortcuts", function()
		local headings = {}
		for i, s in ipairs(card.sections) do
			headings[i] = s.heading
		end
		assert.are.same({ "In this window", "Tools", "Typed shortcuts", "Status", "Privacy" }, headings)
		assert.is_true(w.ns.Cards.validate(card))
	end)

	it("names every control of the window", function()
		local s = section("In this window")
		for _, name in ipairs({ "Home", "Ask", "Scan prices", "Copy", "Paste", "Questions", "Reload",
			"Refresh", "Cancel", "Help" }) do
			assert.is_true(has(s, name), name)
		end
		for _, line in ipairs(s.lines) do
			assert.is_nil(line:find("/oracle", 1, true), line)
		end
	end)

	it("has a line for every tool that runs in the game, with its way in and no command", function()
		local s = section("Tools")
		assert.is_true(has(s, "Home, Craft to sell  compares what your recipes cost to make with what their items "
			.. "sell for (needs TradeSkillMaster). Or ask in the question box: what should I craft to sell"))
		assert.are.equal(#w.ns.Slash.TOOL_HELP, #s.lines)
		local covered = {}
		for _, entry in ipairs(w.ns.Slash.TOOL_HELP) do
			covered[entry.tool] = true
		end
		local tools = 0
		for _, record in ipairs(w.ns.Registry.list()) do
			if record.host == "lua" then
				tools = tools + 1
				assert.is_true(covered[record.name] == true, record.name .. " has no line on the Help card")
			end
		end
		assert.is_true(tools >= 10, "the registry lists the tools")
		for _, line in ipairs(s.lines) do
			assert.is_nil(line:find("/oracle", 1, true), line)
		end
	end)

	it("every example on the Help card reaches the tool it stands with", function()
		local data = w.ns.DataLoader.load()
		for _, entry in ipairs(w.ns.Slash.TOOL_HELP) do
			local result = w.ns.Parser.parse(entry.ask, data)
			assert.are.equal(entry.tool, result.tool, entry.ask)
		end
	end)

	it("keeps every command, under a heading that calls them shortcuts", function()
		local s = section("Typed shortcuts")
		assert.is_nil(section("Commands"))
		assert.is_truthy(s.lines[1]:find("also works typed into chat", 1, true))
		for _, command in ipairs({ "/oracle  ", "/oracle home  ", "/oracle <question>  ",
			"/oracle ask <text>  ", "/oracle paste  ", "/oracle copy  ", "/oracle scan  ", "/oracle transport reload  ",
			"/oracle cancel  ", "/oracle help  " }) do
			assert.is_true(has(s, command), command)
		end
	end)

	it("says whether a price file from the helper is loaded", function()
		assert.is_true(has(section("Status"), "TSM price file from the helper: not loaded."))
	end)

	it("names a loaded price file and its age (made-up figures)", function()
		local at = S.NOW - 3 * 3600 - 20
		local w2 = require("tests.lua.stub.wow").new()
		w2.ns.publicPrices = {
			v = 1, region = "eu", realm = "normal", horde = 0, alliance = at, regionAt = 0,
			Alliance = { at = at, n = 1, first = { 2840 }, rows = { ";2840,1000,900,980,950;" } },
		}
		w2:login()
		w2:slash("help")
		card = w2.ns.UI.Window.cards()[1]
		assert.is_true(has(section("Status"), "TSM price file from the helper: loaded (eu, normal, Alliance), 3h old."))
	end)

	it("names a region file that came alone", function()
		local at = S.NOW - 2 * 86400
		local w2 = require("tests.lua.stub.wow").new()
		w2.ns.publicPrices = {
			v = 1, region = "eu", realm = "normal", horde = 0, alliance = 0, regionAt = at,
			Region = { at = at, n = 1, first = { 2840 }, rows = { ";2840,1100,1050,950,412,8200500;" } },
		}
		w2:login()
		w2:slash("help")
		card = w2.ns.UI.Window.cards()[1]
		assert.is_true(has(section("Status"), "TSM price file from the helper: region prices only (eu), 2d old."))
	end)
end)
