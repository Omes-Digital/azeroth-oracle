local S = require("tests.lua.stub.support")

-- The Home view (9.6): greeting, getting started (until "Got it"), quick answer tiles that ask the helper (9.8),
-- example questions, and the first-login chat line.

local READY = "Azeroth Oracle is ready. Click the book at the minimap."

local function tileTitles(w)
	local out = {}
	for _, b in ipairs(w.ns.UI.Window.homeWidgets().tiles) do
		if b._shown then
			out[#out + 1] = b.title:GetText()
		end
	end
	return out
end

local function tile(w, title)
	for _, b in ipairs(w.ns.UI.Window.homeWidgets().tiles) do
		if b._shown and b.title:GetText() == title then
			return b
		end
	end
end

describe("Home", function()
	local w, runs, asked

	local function open(opts, saved)
		w = S.login(opts, saved)
		runs, asked = {}, {}
		w.ns.Runner.run = function(name, args, question)
			runs[#runs + 1] = { name = name, args = args, question = question }
			return true
		end
		w.ns.Slash.query = function(text)
			asked[#asked + 1] = text
			return true
		end
		w:slash("")
		return w
	end

	it("greets the character by name, level and class", function()
		open()
		assert.is_true(w:hasText("Welcome, Testchar. Level 24 Warrior."))
	end)

	it("a greeting without a readable name or class still reads well", function()
		w = S.login()
		w.state.name, w.state.className = nil, nil
		w:slash("")
		assert.is_true(w:hasText("Welcome. Level 24."))
	end)

	describe("quick answers", function()
		it("has a Level tile per profession, then the four character tools", function()
			open()
			assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Spells to train",
				"My character" }, tileTitles(w))
			assert.is_true(w:hasText("Skill 95 of 150. What to craft, and what it costs."))
		end)

		it("a click asks the helper the tile's question and runs no tool (9.8)", function()
			open()
			w:click(tile(w, "Level Blacksmithing"))
			w:click(tile(w, "Gear upgrades"))
			w:click(tile(w, "What to do next"))
			w:click(tile(w, "Spells to train"))
			w:click(tile(w, "My character"))
			assert.are.same({ "Plan how I level Blacksmithing", "Which gear upgrades should I get for my slots?",
				"What should I do next at my level?", "Which spells can I train now, and which come next?",
				"What can the addon see of my character?" }, asked)
			assert.are.equal(0, #runs)
		end)

		it("in reload mode a click gives the Ask card with the tile's question", function()
			w = S.login()
			w:slash("")
			w:click(tile(w, "My character"))
			local card = w.ns.UI.Window.cards()[1]
			assert.are.equal("Ask the helper", card.title)
			assert.are.equal("What can the addon see of my character?", card.actions[1].data.question)
			assert.are.equal("answer", w.ns.UI.Window.view())
		end)

		it("gives a tile to professions that craft, not to gathering skills", function()
			w = S.login()
			w.state.professions = {
				[1] = { name = "Herbalism", skill = 40, max = 75, skillLine = 182 },
				[2] = { name = "Skinning", skill = 40, max = 75, skillLine = 393 },
				[4] = { name = "Fishing", skill = 10, max = 75, skillLine = 356 },
				[6] = { name = "First Aid", skill = 30, max = 75, skillLine = 129 },
			}
			w:slash("")
			assert.are.same({ "Level First Aid", "Gear upgrades", "What to do next", "Spells to train", "My character" },
				tileTitles(w))
		end)

		it("asks the planner by the profession's English name, whatever the client calls it", function()
			w = S.login()
			w.state.professions = { { name = "Schmiedekunst", skill = 95, max = 150, skillLine = 164 } }
			local seen = {}
			w.ns.Slash.query = function(text)
				seen[#seen + 1] = text
			end
			w:slash("")
			w:click(tile(w, "Level Schmiedekunst"))
			assert.are.same({ "Plan how I level Blacksmithing" }, seen)
		end)

		it("the crafting tiles pass the name the shipped data files that skill line under", function()
			-- gathering lines have a few recipes in the data too (and rogues have Poisons); they level by gathering
			local crafting = { [129] = true, [164] = true, [165] = true, [171] = true, [185] = true, [186] = true,
				[197] = true, [202] = true, [333] = true }
			local helper = require("tests.lua.helper")
			local data = helper.loadData(helper.root .. "/AzerothOracle_Data")
			for skillLine in pairs(crafting) do
				assert.is_not_nil(next(data.professions[skillLine].recipes), tostring(skillLine))
			end
			for skillLine, p in pairs(data.professions) do
				w = S.login()
				w.state.professions = { { name = "Lokal", skill = 1, max = 75, skillLine = skillLine } }
				local seen = {}
				w.ns.Slash.query = function(text)
					seen[#seen + 1] = text
				end
				w:slash("")
				local t = tile(w, "Level Lokal")
				assert.are.equal(crafting[skillLine] or false, t ~= nil, p.name)
				if t then
					w:click(t)
					assert.are.same({ "Plan how I level " .. p.name }, seen)
				end
			end
		end)

		it("a tile's tooltip goes away when its click leaves Home", function()
			w = S.login()
			w:slash("")
			local b = tile(w, "My character")
			b:Hover()
			assert.is_true(w.tooltip.shown)
			w:click(b)
			assert.are.equal("answer", w.ns.UI.Window.view())
			assert.is_false(w.tooltip.shown)
		end)

		it("the tooltip also goes without the game data: the question still goes to the helper", function()
			w = S.login({ data = "missing" })
			w:slash("")
			local b = tile(w, "My character")
			b:Hover()
			w:click(b)
			assert.are.equal("answer", w.ns.UI.Window.view())
			assert.is_false(w.tooltip.shown)
		end)

		it("a tile's tooltip stays when the click is refused in combat and Home stays", function()
			w = S.login()
			w:slash("")
			w.state.combat = true
			local b = tile(w, "My character")
			b:Hover()
			w:click(b)
			assert.are.equal("home", w.ns.UI.Window.view())
			assert.is_true(w.tooltip.shown)
		end)

		it("showing Home again while it shows keeps a tile's tooltip", function()
			w = S.login()
			w:slash("")
			tile(w, "My character"):Hover()
			w.ns.UI.Window.showHome()
			assert.is_true(w.tooltip.shown)
		end)

		it("a view change leaves alone a tooltip that is not on the view that left", function()
			w = S.login()
			w:slash("")
			-- the game's own tooltip, on a bag item say
			local foreign = {}
			w.env.GameTooltip:SetOwner(foreign, "ANCHOR_RIGHT")
			w.env.GameTooltip:Show()
			w.ns.UI.Window.addCard(S.card(w, "One"), { show = true })
			assert.are.equal("answer", w.ns.UI.Window.view())
			assert.is_true(w.tooltip.shown)
			-- the Home button sits on the bar, in neither view: its tooltip stays under the pointer
			local home
			for _, f in ipairs(w.frames) do
				if f._type == "Button" and f._text == "Home" then
					home = f
				end
			end
			home:Hover()
			w:click(home)
			assert.are.equal("home", w.ns.UI.Window.view())
			assert.is_true(w.tooltip.shown)
			assert.are.equal(home, w.tooltip.owner)
		end)

		it("shows at most four profession tiles", function()
			w = S.login()
			w.state.professions = {
				{ name = "Blacksmithing", skill = 95, max = 150, skillLine = 164 },
				{ name = "Mining", skill = 80, max = 150, skillLine = 186 },
				{ name = "Tailoring", skill = 1, max = 75, skillLine = 197 },
				{ name = "Alchemy", skill = 10, max = 75, skillLine = 171 },
				{ name = "Cooking", skill = 20, max = 75, skillLine = 185 },
				{ name = "First Aid", skill = 30, max = 75, skillLine = 129 },
			}
			w:slash("")
			assert.are.same({ "Level Blacksmithing", "Level Mining", "Level Tailoring", "Level Alchemy",
				"Gear upgrades", "What to do next", "Spells to train", "My character" }, tileTitles(w))
		end)

		it("no profession gives one disabled tile that still explains itself", function()
			w = S.login()
			w.state.professions = {}
			w:slash("")
			local none = tile(w, "No crafting profession yet")
			assert.is_not_nil(none)
			assert.is_false(none:IsEnabled())
			none:Hover()
			assert.is_true(w.tooltip.shown)
			assert.are.equal("No crafting profession yet", w.tooltip.lines[1])
		end)

		it("tiles highlight on hover and have tooltips", function()
			open()
			for _, title in ipairs(tileTitles(w)) do
				local b = tile(w, title)
				assert.are.equal(w.ns.UI.CardView.ROW_HIGHLIGHT, b._highlight, title)
				b:Hover()
				assert.are.equal(title, w.tooltip.lines[1])
				assert.is_true(#w.tooltip.lines >= 2, title)
				b:Unhover()
				assert.is_false(w.tooltip.shown)
			end
		end)

		it("follows the character: a profession learned later gets its tile on the next Home", function()
			open()
			w.state.professions[2] = { name = "Mining", skill = 1, max = 75, skillLine = 186 }
			w.ns.UI.Window.showHome()
			assert.are.same("Level Mining", tileTitles(w)[2])
		end)
	end)

	describe("try asking", function()
		it("has five examples, none marked: each is a question for the helper (9.8)", function()
			w = S.login()
			local examples = w.ns.UI.Window.EXAMPLES
			assert.are.equal(5, #examples)
			for _, example in ipairs(examples) do
				assert.is_nil(example.helper, example.text)
			end
		end)

		it("each example is drawn and a click asks it", function()
			open()
			for _, example in ipairs(w.ns.UI.Window.EXAMPLES) do
				assert.is_true(w:hasText(example.text), example.text)
			end
			assert.is_false(w:hasText("(asks the helper)"))
			for _, b in ipairs(w.ns.UI.Window.homeWidgets().examples) do
				w:click(b)
			end
			assert.are.equal(5, #asked)
			assert.are.equal("where can I find copper ore", asked[1])
			assert.are.equal(0, #runs)
		end)

		it("the real path: an example gives the Ask card in reload mode", function()
			w = S.login()
			w:slash("")
			w:click(w.ns.UI.Window.homeWidgets().examples[1])
			local card = w.ns.UI.Window.cards()[1]
			assert.are.equal("Ask the helper", card.title)
			assert.are.equal("where can I find copper ore", card.actions[1].data.question)
		end)
	end)

	describe("getting started", function()
		it("shows three numbered steps until Got it, and remembers the click", function()
			open()
			-- the three steps (9.8): the helper, ask, Refresh
			assert.is_true(w:hasText("1. Start the Azeroth Oracle helper on your computer. It answers every question "
				.. "and every quick answer."))
			assert.is_true(w:hasText("2. Type a question in the box below and press Enter, or click a quick answer. You "
				.. "copy the question with Ctrl+C and paste the answer with Ctrl+V; nothing reloads. The Questions "
				.. "button in Settings switches."))
			assert.is_true(w:hasText("3. Click Refresh. It reads your character and shows what the addon knows."))
			assert.is_false(S.db(w).settings.window.welcomed)
			w:click(w:findButton("Got it"))
			assert.is_true(S.db(w).settings.window.welcomed)
			assert.is_false(w:hasText("1. Start the Azeroth Oracle helper"))
			assert.is_nil(w:findButton("Got it"))
			local again = S.login(nil, S.db(w))
			again:slash("")
			assert.is_false(again:hasText("1. Start the Azeroth Oracle helper"))
			assert.is_nil(again:findButton("Got it"))
		end)

		it("a damaged welcomed setting becomes false", function()
			local again = S.login(nil, { settings = { window = { welcomed = "yes" } } })
			assert.is_false(S.db(again).settings.window.welcomed)
		end)
	end)

	describe("first login", function()
		it("prints the ready line once ever", function()
			w = S.login()
			assert.is_true(S.printedContains(w, READY))
			assert.is_true(S.db(w).settings.greeted)
			local again = S.login(nil, S.db(w))
			assert.is_false(S.printedContains(again, READY))
		end)

		it("does not greet a player who already had the addon before this version", function()
			local old = S.login(nil, { v = 1, settings = { transport = "reload", window = { point = "CENTER", x = 0, y = 0 } } })
			assert.is_false(S.printedContains(old, READY))
			assert.is_true(S.db(old).settings.greeted)
		end)
	end)
end)
