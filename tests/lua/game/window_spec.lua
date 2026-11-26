local S = require("tests.lua.stub.support")

-- The window (9.6): a portrait frame with two views (Home, Answer), a pager over the session's cards (one card at a
-- time), the question box with its placeholder and history, tool buttons with tooltips and a status line.

local BOOK = "Interface\\Icons\\INV_Misc_Book_09"
local PLACEHOLDER = "Ask anything: level blacksmithing, gear upgrades, where is copper ore ..."

-- The first shown FontString whose text contains `needle`.
local function fontString(w, needle)
	for _, region in ipairs(w.regions) do
		if region._type == "FontString" and region._shown and region._text:find(needle, 1, true) then
			return region
		end
	end
end

describe("Window", function()
	local w, Window

	before_each(function()
		w = S.login()
		Window = w.ns.UI.Window
	end)

	local function add(title)
		return Window.addCard(S.card(w, title), { show = true })
	end

	describe("frame", function()
		it("is a portrait window with the book, the title and a size of 680 x 560", function()
			local frame = S.named(w, "AzerothOracleFrame")
			assert.are.equal("ButtonFrameTemplate", frame._template)
			assert.are.equal(BOOK, frame._portrait)
			assert.are.equal("Azeroth Oracle", frame._title)
			assert.are.same({ 680, 560 }, { frame:GetSize() })
			assert.is_true(frame._movable)
			assert.is_true(frame._clamped)
		end)
	end)

	describe("views and pager", function()
		it("opens on Home when there are no cards, and the pager is hidden", function()
			w:slash("")
			assert.are.equal("home", Window.view())
			assert.is_false(S.named(w, "AzerothOracleFramePrev"):IsShown())
			assert.is_false(S.named(w, "AzerothOracleFrameNext"):IsShown())
			assert.is_nil(w:findButton("1 of 1"))
		end)

		it("addCard shows the new card alone and switches to the Answer view", function()
			w:slash("")
			add("First answer")
			assert.are.equal("answer", Window.view())
			assert.is_true(w:hasText("First answer"))
			add("Second answer")
			assert.is_true(w:hasText("Second answer"))
			assert.is_false(w:hasText("First answer"), "only one card is drawn")
			assert.is_not_nil(w:findButton("1 of 2"))
			assert.are.equal(1, Window.page())
		end)

		it("< and > page between newer and older cards; newest is 1", function()
			add("Oldest")
			add("Middle")
			add("Newest")
			local prev, nxt = S.named(w, "AzerothOracleFramePrev"), S.named(w, "AzerothOracleFrameNext")
			assert.is_false(prev:IsEnabled())
			assert.is_true(nxt:IsEnabled())
			w:click(nxt)
			assert.is_true(w:hasText("Middle"))
			assert.is_not_nil(w:findButton("2 of 3"))
			w:click(nxt)
			assert.is_true(w:hasText("Oldest"))
			assert.is_false(nxt:IsEnabled())
			assert.is_true(prev:IsEnabled())
			w:click(prev)
			w:click(prev)
			assert.is_true(w:hasText("Newest"))
			assert.is_not_nil(w:findButton("1 of 3"))
		end)

		it("Home hides the card; the page label brings it back, an arrow turns the page", function()
			add("Older")
			add("Newer")
			w:click(w:findButton("Home"))
			assert.are.equal("home", Window.view())
			assert.is_false(w:hasText("Newer"))
			assert.is_true(S.named(w, "AzerothOracleFrameNext"):IsShown(), "the pager stays while there are cards")
			w:click(w:findButton("1 of 2"))
			assert.are.equal("answer", Window.view())
			assert.is_true(w:hasText("Newer"))
			w:click(w:findButton("Home"))
			w:click(S.named(w, "AzerothOracleFrameNext"))
			assert.are.equal("answer", Window.view())
			assert.is_true(w:hasText("Older"))
		end)

		it("keeps the last 10 cards, and a new card goes back to page 1", function()
			for i = 1, 12 do
				add("Card " .. i)
			end
			assert.are.equal(10, #Window.cards())
			w:click(S.named(w, "AzerothOracleFrameNext"))
			add("Card 13")
			assert.are.equal(1, Window.page())
			assert.is_not_nil(w:findButton("1 of 10"))
			assert.is_true(w:hasText("Card 13"))
		end)

		it("Window.showHome opens the window on Home", function()
			add("An answer")
			Window.hide()
			Window.showHome()
			assert.is_true(Window.isShown())
			assert.are.equal("home", Window.view())
		end)
	end)

	describe("working state", function()
		it("shows Working ... on the Answer view while a tool runs, replaced by its card", function()
			S.tool(w, "slow_tool", function(ctx)
				for _ = 1, 5 do
					ctx.checkpoint()
				end
				local card = w.ns.Cards.new(ctx, "whatnext", "Slow result")
				card.sections[1] = { lines = w.ns.Json.array({ "done" }) }
				card.sources[1] = { name = "Test" }
				return card, {}
			end)
			add("Before")
			w.profileStep = 10
			w.ns.Runner.run("slow_tool", {})
			assert.are.equal("answer", Window.view())
			assert.is_true(w:hasText("Working ..."))
			assert.is_false(w:hasText("Before"))
			w:run(100)
			assert.is_false(w:hasText("Working ..."))
			assert.is_true(w:hasText("Slow result"))
		end)

		it("a run stopped by combat clears the working state", function()
			add("Before")
			Window.setWorking(true)
			assert.is_true(w:hasText("Working ..."))
			Window.setWorking(false)
			assert.is_false(w:hasText("Working ..."))
			assert.is_true(w:hasText("Before"))
		end)
	end)

	describe("question box", function()
		it("has the grey placeholder, shown only while the box is empty", function()
			local box = S.named(w, "AzerothOracleFrameQuestion")
			assert.are.equal("InputBoxInstructionsTemplate", box._template)
			assert.are.equal(PLACEHOLDER, box.Instructions:GetText())
			assert.is_true(box.Instructions:IsShown())
			box:SetText("mining")
			assert.is_false(box.Instructions:IsShown())
			box:SetText("")
			assert.is_true(box.Instructions:IsShown())
		end)

		it("Enter asks and clears the box, Escape clears the focus", function()
			local asked = {}
			w.ns.Slash.query = function(text) asked[#asked + 1] = text end
			local box = S.named(w, "AzerothOracleFrameQuestion")
			box:SetFocus()
			box:SetText("where is copper ore")
			box._scripts.OnEnterPressed(box)
			assert.are.same({ "where is copper ore" }, asked)
			assert.are.equal("", box:GetText())
			box:SetFocus()
			box._scripts.OnEscapePressed(box)
			assert.is_false(box:HasFocus())
		end)

		it("Up and Down recall the last 20 questions of the session", function()
			w.ns.Slash.query = function() end
			local box = S.named(w, "AzerothOracleFrameQuestion")
			for i = 1, 22 do
				box:SetText("question " .. i)
				w:click(w:findButton("Ask"))
			end
			box:SetText("question 22")
			w:click(w:findButton("Ask")) -- the same question twice in a row is kept once
			box:Arrow("UP")
			assert.are.equal("question 22", box:GetText())
			box:Arrow("UP")
			assert.are.equal("question 21", box:GetText())
			box:Arrow("DOWN")
			assert.are.equal("question 22", box:GetText())
			box:Arrow("DOWN")
			assert.are.equal("", box:GetText())
			for _ = 1, 30 do
				box:Arrow("UP")
			end
			assert.are.equal("question 3", box:GetText(), "only the last 20 are kept")
		end)

		it("Up with no history leaves the box alone", function()
			local box = S.named(w, "AzerothOracleFrameQuestion")
			box:SetText("typed")
			box:Arrow("UP")
			box:Arrow("DOWN")
			assert.are.equal("typed", box:GetText())
		end)
	end)

	describe("buttons", function()
		it("every button of the bar and the bottom area has a one or two line tooltip", function()
			w:slash("")
			for _, label in ipairs({ "Home", "Ask", "Scan prices", "Copy", "Paste", "Help" }) do
				local button = w:findButton(label)
				assert.is_not_nil(button, label)
				button:Hover()
				assert.is_true(w.tooltip.shown, label)
				assert.are.equal(label, w.tooltip.lines[1])
				assert.is_true(#w.tooltip.lines >= 2 and #w.tooltip.lines <= 3, label)
				button:Unhover()
				assert.is_false(w.tooltip.shown, label)
			end
		end)

		it("Scan prices says to open the auction house first, also while it is disabled", function()
			w.ns.Scan.start = function() end
			w:slash("")
			local scan = w:findButton("Scan prices")
			assert.is_false(scan:IsEnabled())
			scan:Hover()
			assert.is_true(S.contains(w.tooltip.lines, "Open the auction house first."))
		end)

		it("Scan prices reads Stop during a scan", function()
			Window.setProgress("Scanning 1/3")
			assert.is_not_nil(w:findButton("Stop"))
			assert.is_true(w:hasText("Scanning 1/3"))
			Window.setProgress(nil)
			assert.is_not_nil(w:findButton("Scan prices"))
			assert.is_nil(w:findButton("Stop"))
		end)

		it("Help shows the help card", function()
			w:click(w:findButton("Help"))
			assert.are.equal("Azeroth Oracle help", Window.cards()[1].title)
		end)
	end)

	describe("an answer of several cards", function()
		it("opens on its first card, the rest behind it in order", function()
			local cards = { S.card(w, "Main answer"), S.card(w, "Second"), S.card(w, "Third") }
			assert.are.equal(3, w.ns.Ask.acceptAnswer({ answerId = "a-order-1", cards = cards }, "paste"))
			assert.are.equal(1, Window.page())
			assert.are.same({ "Main answer", "Second", "Third" },
				{ Window.cards()[1].title, Window.cards()[2].title, Window.cards()[3].title })
			assert.is_true(w:hasText("Main answer"))
			assert.is_false(w:hasText("Third"))
		end)
	end)

	describe("links in card text", function()
		it("the pane that takes link hovers and clicks is as tall as the card", function()
			local card = S.card(w, "Tall")
			local lines = {}
			for i = 1, 30 do
				lines[i] = "Line " .. i
			end
			card.sections[1].lines = w.ns.Json.array(lines)
			Window.addCard(card, { show = true })
			local pane, content = Window.panes()
			assert.is_true(content:GetHeight() > 300)
			assert.are.equal(content:GetHeight(), pane:GetHeight())
		end)
	end)

	describe("status line", function()
		it("names the data build, the last price scan and how questions travel", function()
			w:slash("")
			local line = fontString(w, "Game data:")
			assert.is_not_nil(line)
			assert.are.equal("Game data: not loaded yet  ·  Prices scanned: never  ·  Questions go by reload", line:GetText())
			assert.is_nil(w.ns.DataLoader.peek(), "showing the window does not load the data")
		end)

		describe("a tooltip when the Answer view leaves", function()
		local function onAnswer()
			w:slash("")
			Window.addCard(S.card(w, "One"), { show = true })
			assert.are.equal("answer", Window.view())
		end

		it("goes when it belongs to a link in the card", function()
			onAnswer()
			local pane = Window.panes()
			pane._scripts.OnHyperlinkEnter(pane, "item:2841")
			assert.is_true(w.tooltip.shown)
			Window.showHome()
			assert.are.equal("home", Window.view())
			assert.is_false(w.tooltip.shown)
		end)

		it("goes when it belongs to a widget inside the card", function()
			onAnswer()
			local pane = Window.panes()
			local row = { GetParent = function() return { GetParent = function() return pane end } end }
			w.env.GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
			w.env.GameTooltip:Show()
			Window.showHome()
			assert.is_false(w.tooltip.shown)
		end)

		it("stays when it belongs to a Home tile, to nothing, or to a frame that refuses GetParent", function()
			onAnswer()
			local owners = { Window.homeWidgets().tiles[1], { GetParent = function() error("forbidden") end }, 42 }
			for i = 1, #owners + 1 do
				w.env.GameTooltip:SetOwner(owners[i], "ANCHOR_RIGHT")
				w.env.GameTooltip:Show()
				Window.showHome()
				assert.is_true(w.tooltip.shown, "owner " .. i)
				Window.addCard(S.card(w, "Next"), { show = true })
			end
		end)
	end)

	it("says so when the data addon failed to load", function()
			local broken = S.login({ data = "missing" })
			broken:slash("")
			broken.ns.DataLoader.load()
			broken.ns.UI.Window.updateStatus(false)
			local line = fontString(broken, "Game data:")
			assert.are.equal("Game data: did not load  ·  Prices scanned: never  ·  Questions go by reload", line:GetText())
		end)

		it("follows the data load, a saved scan and the transport", function()
			w.ns.DataLoader.load()
			local ok = w.ns.PriceSources.save("Synthetic-Alliance", "Synthetic", "Alliance",
				{ { id = 2841, source = "scan", unit = 40, at = S.NOW - 3 * 3600, qty = 3 } }, S.NOW)
			assert.is_true(ok)
			w:slash("transport paste")
			w:slash("")
			local text = fontString(w, "Game data:"):GetText()
			assert.is_truthy(text:find("Game data: build " .. w.ns.DataLoader.status().build, 1, true), text)
			assert.is_truthy(text:find("Prices scanned: 3h ago", 1, true), text)
			assert.is_truthy(text:find("Questions go by copy and paste", 1, true), text)
		end)
	end)
end)
