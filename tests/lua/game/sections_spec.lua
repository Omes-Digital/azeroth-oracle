local S = require("tests.lua.stub.support")

-- The sections of the window, the Settings and the first steps (9.8, "How the panel feels").

local FOUR = {
	{ name = "Blacksmithing", skill = 95, max = 150, skillLine = 164 },
	{ name = "Mining", skill = 80, max = 150, skillLine = 186 },
	{ name = "Tailoring", skill = 1, max = 75, skillLine = 197 },
	{ name = "Alchemy", skill = 10, max = 75, skillLine = 171 },
}
local PRICES = { prices = { [2840] = { DBMinBuyout = 45, DBMarket = 60 } } }

local function open(opts, db)
	local w = S.login(opts, db)
	w:slash("")
	return w, w.ns.UI.Window
end

local function titles(tiles)
	local out = {}
	for i, t in ipairs(tiles) do
		out[i] = t.title
	end
	return out
end

local function tab(Window, name)
	return Window.sectionWidgets().tabs[name]
end

describe("the sections of the window (9.8)", function()
	it("has five, in this order, each a button of the bar with a tooltip", function()
		local w, Window = open()
		local names, texts = {}, {}
		for i, section in ipairs(Window.SECTIONS) do
			names[i] = section.name
			local b = tab(Window, section.name)
			texts[i] = b:GetText()
			assert.is_true(b:IsShown())
			w.tooltip.lines = {}
			b:Hover()
			assert.is_true(#w.tooltip.lines >= 2, section.name)
		end
		assert.are.same({ "home", "market", "character", "settings", "help" }, names)
		assert.are.same({ "Home", "Market", "Character", "Settings", "Help" }, texts)
		assert.are.equal("home", Window.section())
		assert.is_true(tab(Window, "home")._locked)
	end)

	it("puts every tool that runs in the game into exactly one section", function()
		local w, Window = open()
		local where = {}
		for _, section in ipairs(Window.SECTIONS) do
			for _, tool in ipairs(section.tools or {}) do
				assert.is_nil(where[tool], tool .. " is in two sections")
				where[tool] = section.name
			end
		end
		local n = 0
		for _, record in ipairs(w.ns.Registry.list()) do
			if record.host == "lua" then
				n = n + 1
				assert.is_string(where[record.name], record.name .. " is in no section")
				-- and the section draws a tile for it, whatever the character has
				local found = false
				for _, t in ipairs(Window.sectionTiles(where[record.name])) do
					found = found or t.tool == record.name
				end
				assert.is_true(found, record.name .. " has no tile in " .. where[record.name])
			end
		end
		assert.is_true(n >= 10)
		assert.are.equal("market", where.craft_profit)
		assert.are.equal("character", where.lookup)
	end)

	it("Market: every profession, the price of an item, and the three selling tiles with no tile giving way", function()
		local w, Window = open()
		w.state.professions = FOUR
		w:enableTSM(PRICES)
		w.ns.Adapters.RestedXP.active = function() return true end
		-- Home is as it was: eight tiles, and no room for Craft to sell (14, row 63)
		assert.are.equal(8, #Window.quickAnswers())
		assert.is_false(S.contains(titles(Window.quickAnswers()), "Craft to sell"))
		w:click(tab(Window, "market"))
		assert.are.equal("market", Window.section())
		assert.are.same({ "Level Blacksmithing", "Level Mining", "Level Tailoring", "Level Alchemy", "Price of an item",
			"My auctions", "Worth selling", "Craft to sell" }, titles(Window.sectionTiles("market")))
		for _, t in ipairs(Window.sectionTiles("market")) do
			assert.is_nil(t.disabled, t.title)
		end
		assert.is_true(tab(Window, "market")._locked)
		assert.is_false(tab(Window, "home")._locked)
		assert.is_true(w:hasText("Craft to sell"))
		-- the tile runs the tool
		local before = #Window.cards()
		for _, b in ipairs(Window.sectionWidgets().tiles) do
			if b.title:GetText() == "Craft to sell" and b:IsShown() then
				w:click(b)
			end
		end
		w:run(300)
		assert.are.equal(before + 1, #Window.cards())
		assert.are.equal("answer", Window.view())
	end)

	it("Market without prices or a profession still shows each tool, and says what it needs", function()
		local w, Window = open()
		w.state.professions = {}
		local tiles = Window.sectionTiles("market")
		assert.are.same({ "No crafting profession yet", "Price of an item", "My auctions", "Worth selling",
			"Craft to sell" }, titles(tiles))
		assert.is_true(tiles[1].disabled)
		assert.is_nil(tiles[2].disabled)
		for i = 3, 5 do
			assert.is_true(tiles[i].disabled, tiles[i].title)
			assert.is_truthy(table.concat(tiles[i].tooltip, " "):find("TradeSkillMaster", 1, true))
		end
	end)

	it("Character: the tile of what the addon knows does what Refresh does", function()
		local w, Window = open()
		w:click(tab(Window, "character"))
		local tile
		for _, b in ipairs(Window.sectionWidgets().tiles) do
			if b:IsShown() and b.title:GetText() == "What the addon knows" then
				tile = b
			end
		end
		assert.is_truthy(tile)
		w:click(tile)
		assert.are.equal("What the addon knows", Window.cards()[1].title)
		assert.are.equal("answer", Window.view())
		-- it is no tool: no model can ask for it, and the section map names tools only
		assert.is_nil(Window.sectionTiles("character")[7].tool)
		-- in combat it reads nothing and shows Home, whose line says why
		w:click(tab(Window, "character"))
		w.state.combat = true
		local cards = #Window.cards()
		w:click(tile)
		assert.are.equal(cards, #Window.cards())
		assert.are.equal("home", Window.view())
		assert.is_true(w:hasText("In combat: nothing was read."))
	end)

	it("Character: seven tiles; the guide check waits for a guide; a tile that needs words fills the box", function()
		local w, Window = open()
		w:click(tab(Window, "character"))
		local tiles = Window.sectionTiles("character")
		assert.are.same({ "Gear upgrades", "What to do next", "Check my guide", "Spells to train", "My character",
			"Find an item, quest or NPC", "What the addon knows" }, titles(tiles))
		assert.is_true(tiles[3].disabled)
		w.ns.Adapters.RestedXP.active = function() return true end
		assert.is_nil(Window.sectionTiles("character")[3].disabled)
		local box = S.named(w, "AzerothOracleFrameQuestion")
		local before = #Window.cards()
		for _, b in ipairs(Window.sectionWidgets().tiles) do
			if b.title:GetText() == "Find an item, quest or NPC" then
				w:click(b)
			end
		end
		assert.are.equal("where can I find ", box:GetText())
		assert.is_true(box:HasFocus())
		assert.are.equal(before, #Window.cards(), "it asks nothing by itself")
		assert.is_falsy(w.ns.Runner.busy())
	end)

	it("Help is the Help card, and the pager's page button comes back to the answers", function()
		local w, Window = open()
		w:click(tab(Window, "help"))
		assert.are.equal("answer", Window.view())
		assert.are.equal("Azeroth Oracle help", Window.cards()[1].title)
		assert.are.equal("help", Window.section())
		assert.is_true(tab(Window, "help")._locked)
		Window.addCard(S.card(w, "Other"))
		assert.are.equal("answer", Window.section())
		assert.is_false(tab(Window, "help")._locked)
	end)

	it("the Home line of a Refresh in combat goes when the fight ends", function()
		local w, Window = open()
		w.state.combat = true
		w:click(Window.homeWidgets().refresh)
		assert.is_true(w:hasText("In combat: nothing was read."))
		w.state.combat = false
		w:fire("PLAYER_REGEN_ENABLED")
		assert.is_false(w:hasText("In combat: nothing was read."))
	end)
end)

describe("Settings (9.8)", function()
	local PARTS = { "bank", "mail", "guildBank", "others", "reputation", "talents", "achievements", "auctions" }

	local function settingsOf(w)
		local Window = w.ns.UI.Window
		w:click(tab(Window, "settings"))
		return Window.sectionWidgets().checks
	end

	it("has a tick box per part, for sound, for less motion and for the minimap button, and the transport", function()
		local w, Window = open()
		local checks = settingsOf(w)
		assert.are.equal("settings", Window.section())
		for _, name in ipairs(PARTS) do
			assert.are.equal("CheckButton", checks[name]:GetObjectType(), name)
			assert.is_true(checks[name]:GetChecked(), name)
			w.tooltip.lines = {}
			checks[name]:Hover()
			assert.is_true(#w.tooltip.lines >= 2, name)
		end
		assert.is_true(checks.sound:GetChecked())
		assert.is_false(checks.lessMotion:GetChecked())
		assert.is_true(checks.minimap:GetChecked())
		for _, label in ipairs({ "Bank", "Mailbox", "Guild bank", "Other characters", "Reputation", "Talents",
			"Achievements", "Auctions", "Sound", "Less motion", "Minimap button" }) do
			assert.is_true(w:hasText(label), label)
		end
		local questions = w:findButton("Questions: reload")
		assert.is_truthy(questions)
		assert.is_true(questions:IsVisible())
		w:click(tab(Window, "home"))
		assert.is_false(questions:IsVisible(), "the transport is a setting now")
	end)

	it("sound, less motion and the minimap button follow their boxes at once and are saved", function()
		local w = open()
		local checks = settingsOf(w)
		local s = S.db(w).settings
		w:click(checks.sound)
		assert.is_false(s.sound)
		w:click(checks.lessMotion)
		assert.is_true(s.lessMotion)
		local minimap = S.named(w, "AzerothOracleMinimapButton")
		assert.is_true(minimap:IsShown())
		w:click(checks.minimap)
		assert.is_true(s.minimap.hide)
		assert.is_false(minimap:IsShown())
		w:click(checks.minimap)
		assert.is_true(minimap:IsShown())
		-- the next login reads them back
		local again = S.login(nil, S.db(w))
		again:slash("")
		local later = settingsOf(again)
		assert.is_false(later.sound:GetChecked())
		assert.is_true(later.lessMotion:GetChecked())
	end)

	it("a part that is switched off is not read, loses its record at the next save, and its row says so", function()
		local w = S.login()
		w:enableBank()
		w:enableReputation()
		w:fire("BANKFRAME_OPENED")
		w:advance(0.4)
		w:fire("BANKFRAME_CLOSED")
		local key = w.ns.Snapshot.key()
		assert.is_table(S.db(w).chars[key].bank)
		assert.is_table(w.ns.Snapshot.build({}).bank)
		assert.is_table(w.ns.Snapshot.build({}).reputation)
		w:slash("")
		local checks = settingsOf(w)
		w:click(checks.bank)
		w:click(checks.reputation)
		assert.is_false(S.db(w).settings.parts.bank)
		assert.is_false(checks.bank:GetChecked())
		local snap = w.ns.Snapshot.build({})
		assert.is_nil(snap.bank)
		assert.is_nil(snap.reputation)
		-- the bank is not read while it is off
		w:fire("BANKFRAME_OPENED")
		w:advance(0.4)
		w:fire("BANKFRAME_CLOSED")
		assert.is_truthy(tostring(w.ns.Capture.status.bank):find("switched off", 1, true))
		-- Refresh saves: the record goes, and the card says "switched off" without a warning
		w:click(tab(w.ns.UI.Window, "home"))
		w:click(w.ns.UI.Window.homeWidgets().refresh)
		assert.is_nil(S.db(w).chars[key].bank)
		local card = w.ns.UI.Window.cards()[1]
		assert.are.equal("What the addon knows", card.title)
		local rows = {}
		for _, row in ipairs(card.sections[2].table.rows) do
			rows[row[1]] = row[3]
		end
		assert.are.equal("switched off in Settings", rows.bank)
		assert.are.equal("switched off in Settings", rows.reputation)
		assert.are_not.equal("switched off", rows.mail)
		for _, warning in ipairs(card.warnings) do
			assert.is_nil(warning:find("bank", 1, true), warning)
		end
		-- on again: read again
		checks = settingsOf(w)
		w:click(checks.reputation)
		assert.is_nil(S.db(w).settings.parts.reputation)
		assert.is_table(w.ns.Snapshot.build({}).reputation)
	end)

	it("every part has its switch, and no setting reaches a snapshot or a question", function()
		local w = open()
		local checks = settingsOf(w)
		for _, name in ipairs(PARTS) do
			w:click(checks[name])
		end
		w:click(checks.sound)
		w:click(checks.lessMotion)
		local snap = w.ns.Snapshot.build({})
		for _, name in ipairs(PARTS) do
			assert.is_nil(snap[name], name)
		end
		for _, key in ipairs({ "settings", "parts", "sound", "lessMotion", "ticks", "off" }) do
			assert.is_nil(snap[key], key)
		end
		local text = w.ns.Snapshot.encode({})
		assert.is_string(text)
		w:slash("ask what now")
		w:click(S.cardButton(w, "Ask"))
		local pending = S.db(w).pending
		local kind, decoded = w.ns.Codec.decode(pending.snapshot, "snap")
		assert.are.equal("snap", kind)
		assert.is_table(decoded)
		for _, name in ipairs(PARTS) do
			assert.is_nil(decoded[name], name)
		end
		assert.is_nil(pending.settings)
	end)
end)

describe("the first steps (9.8)", function()
	it("show once per account, close with Got it, and come back from the Help card", function()
		local w, Window = open()
		assert.is_true(w:hasText("Getting started"))
		w:click(Window.homeWidgets().gotIt)
		assert.is_false(w:hasText("Getting started"))
		-- another character of the account does not see them again
		local db = S.db(w)
		local other = S.login(nil, db)
		other.state.name = "Otherchar"
		other:slash("")
		assert.is_false(other:hasText("Getting started"))
		-- Help brings them back
		w:click(tab(Window, "help"))
		local again = S.cardButton(w, "Show the first steps")
		assert.is_truthy(again)
		w:click(again)
		assert.are.equal("home", Window.view())
		assert.is_true(w:hasText("Getting started"))
		assert.is_false(db.settings.window.welcomed)
		-- only the Help card carries that button, and it is no action of the card
		assert.are.same({}, S.actionTypes(Window.cards()[1]))
		Window.addCard(S.card(w, "Other", "help"))
		assert.is_nil(S.cardButton(w, "Show the first steps"))
	end)
end)

describe("suggestions while typing (9.8)", function()
	local function labels(rows)
		local out = {}
		for i, row in ipairs(rows) do
			out[i] = row.label:GetText()
		end
		return out
	end

	it("offers at most six questions that start with what was typed; a click or Tab takes one and asks nothing", function()
		local w, Window = open()
		local box = S.named(w, "AzerothOracleFrameQuestion")
		assert.are.same({}, Window.suggestions())
		box:Type("wha")
		local rows = Window.suggestions()
		assert.is_true(#rows >= 2 and #rows <= 6)
		for _, row in ipairs(rows) do
			assert.are.equal("wha", row.value:sub(1, 3))
			assert.is_true(row:IsShown())
		end
		local cards, sounds = #Window.cards(), #w.sounds
		w:click(rows[2])
		assert.are.equal(rows[2].value, box:GetText())
		assert.is_true(box:HasFocus())
		assert.are.same({}, Window.suggestions(), "the list closes")
		assert.are.equal(cards, #Window.cards())
		assert.are.equal(sounds + 1, #w.sounds)
		box:Type("my a")
		assert.are.same({ "my auctions" }, labels(Window.suggestions()))
		box:Tab()
		assert.are.equal("my auctions", box:GetText())
		assert.are.same({}, Window.suggestions())
		-- text the addon itself puts into the box suggests nothing; nor does an empty box
		box:SetText("wha")
		assert.are.same({}, Window.suggestions())
		box:Type("wha")
		box:Type("")
		assert.are.same({}, Window.suggestions())
		box:Type("wha")
		Window.hide()
		Window.show()
		assert.are.same({}, Window.suggestions(), "closing the window closes the list")
	end)

	it("completes item names once the game data is loaded, escaped as every data text", function()
		local w, Window = open()
		local box = S.named(w, "AzerothOracleFrameQuestion")
		box:Type("how much is copper ba")
		assert.are.same({}, Window.suggestions(), "typing loads no game data")
		assert.is_nil(w.ns.DataLoader.peek())
		w.ns.DataLoader.load()
		w.ns.DataLoader.peek().items[999999] = { n = "Evil|cffff0000Thing" }
		box:Type("how much is copper ba")
		assert.are.same({ "how much is Copper Bar" }, labels(Window.suggestions()))
		box:Type("how much is evil")
		local rows = Window.suggestions()
		assert.are.equal("how much is Evil||cffff0000Thing", rows[1].label:GetText())
		assert.are.equal("how much is Evil|cffff0000Thing", rows[1].value)
	end)

	it("names near matches on the card of a lookup, run for a question, that found no name", function()
			local w, Window = open()
			local function section(card, heading)
				for _, sec in ipairs(card.sections) do
					if sec.heading == heading then
						return sec
					end
				end
			end
			-- the Ask card of a typed question has none: the helper reads the words
			w:slash("my auctoins")
			assert.is_nil(section(Window.cards()[1], "Did you mean"))
			-- a lookup that found no name
			w.ns.Runner.run("lookup", w.ns.Json.object({ query = "coper bar" }), "where can I find coper bar")
			w:run(300)
			local card = Window.cards()[1]
			assert.are.equal("lookup", card.kind)
			assert.are.same({ "Copper Bar" }, section(card, "Did you mean").lines)
			assert.is_true(w.ns.Cards.validate(card))
			-- one that found its name has none
			w.ns.Runner.run("lookup", w.ns.Json.object({ query = "copper bar" }), "where can I find copper bar")
			w:run(300)
			assert.is_nil(section(Window.cards()[1], "Did you mean"))
	end)

	it("says Did you mean for a slip", function()
		local w, Window = open()
		local box = S.named(w, "AzerothOracleFrameQuestion")
		box:Type("my auctoins")
		local rows = Window.suggestions()
		assert.are.equal(1, #rows)
		assert.are.equal("Did you mean: my auctions", rows[1].label:GetText())
		w:click(rows[1])
		assert.are.equal("my auctions", box:GetText())
		box:Type("zzzzzzzz")
		assert.are.same({}, Window.suggestions())
	end)

	it("offers every phrase once, the helper's questions too (9.8)", function()
		local w, Window = open()
		local data = w.ns.DataLoader.load()
		local phrases = Window.suggestPhrases(data)
		local seen = {}
		for _, phrase in ipairs(phrases) do
			assert.is_nil(seen[phrase], phrase)
			seen[phrase] = true
		end
		assert.is_true(#phrases >= 12, "phrases: " .. #phrases)
		assert.is_true(seen["blacksmithing 1 to 300"])
		assert.is_true(seen["which talents should I take"])
		-- without game data the phrases that need none are still offered
		assert.is_true(#Window.suggestPhrases(nil) >= 5)
	end)
end)
