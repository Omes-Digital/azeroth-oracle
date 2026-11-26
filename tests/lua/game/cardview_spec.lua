local S = require("tests.lua.stub.support")
local helper = require("tests.lua.helper")

-- Card rendering: every valid card fixture draws without raising; escaping, columns and the visible actions.

local function validFixtures()
	local out = {}
	local p = io.popen('ls tests/fixtures/cards/valid-*.json')
	for line in p:lines() do
		out[#out + 1] = line
	end
	p:close()
	return out
end

-- The cards inside a fixture: a card, or the cards of an answer; nothing for asks, prices and snapshots.
local function cardsOf(w, path)
	local doc = helper.readJson(w.ns, path)
	local value = doc.value
	if type(value) ~= "table" then
		return {}
	end
	if doc.schema == nil and value.kind and value.sections then
		return { value }
	end
	if value.cards then
		return value.cards
	end
	return {}
end

describe("CardView", function()
	local w

	before_each(function()
		w = S.login()
	end)

	describe("rendering", function()
		it("draws every card of every valid fixture through the window without an error", function()
			local files = validFixtures()
			assert.is_true(#files >= 10, "fixtures found: " .. #files)
			local drawn = 0
			for _, path in ipairs(files) do
				for i, card in ipairs(cardsOf(w, path)) do
					assert.is_true(w.ns.Cards.validate(card), path .. " card " .. i .. " is valid")
					assert.has_no.errors(function()
						w.ns.UI.Window.addCard(w.ns.Util.copy(card), { show = true })
					end, path)
					local shown = w.ns.UI.Window.cards()[1]
					assert.are.equal(card.title, shown.title, path)
					assert.is_true(w:hasText(card.title), path .. " draws its title")
					drawn = drawn + 1
				end
			end
			assert.is_true(drawn >= 10, "cards drawn: " .. drawn)
		end)

		it("a title of 120 characters and a table, columns and warnings all appear as text", function()
			local card = S.card(w, string.rep("T", 120))
			card.warnings = { "Beware the thing." }
			card.sections[2] = {
				heading = "Table",
				table = { columns = { "Item", "Price" }, rows = { { "Copper Bar", "10s" }, { "Tin Bar", "1g" } } },
			}
			card.sections[3] = {
				heading = "Two",
				columns = { { lines = w.ns.Json.array({ "left one" }) }, { lines = w.ns.Json.array({ "right one" }) } },
			}
			assert.is_true(w.ns.Cards.validate(card))
			w.ns.UI.Window.addCard(card, { show = true })
			assert.is_true(w:hasText(string.rep("T", 120)))
			assert.is_true(w:hasText("Beware the thing."))
			assert.is_false(w:hasText("Warning: "), "the warnings box needs no prefix")
			assert.is_true(w:hasText("Copper Bar"))
			assert.is_true(w:hasText("1g"))
			assert.is_true(w:hasText("left one"))
			assert.is_true(w:hasText("made 0s ago"))
			assert.is_true(w:hasText("Companion"), "the sources line")
		end)

		it("doubles pipes so a game text cannot start a color or link escape", function()
			assert.are.equal("a||cffff0000red||r", w.ns.UI.CardView.escape("a|cffff0000red|r"))
			local card = S.card(w, "Pipes")
			card.sections[1].lines = w.ns.Json.array({ "|cffff0000not red|r" })
			w.ns.UI.Window.addCard(card, { show = true })
			assert.is_true(w:hasText("||cffff0000not red||r"))
			-- with every doubled pipe taken out, no drawn text that holds the line has a pipe left
			for _, text in ipairs(w:allText()) do
				if string.find(text, "not red", 1, true) then
					assert.is_nil(string.find((string.gsub(text, "||", "")), "|", 1, true), text)
				end
			end
		end)

		it("an invalid card becomes a fail card instead of an error", function()
			assert.has_no.errors(function()
				w.ns.UI.Window.addCard({ title = "no kind", v = 1 }, { show = true })
			end)
			assert.are.equal("error", w.ns.UI.Window.cards()[1].kind)
		end)

		it("keeps ten cards, newest first", function()
			for i = 1, 12 do
				w.ns.UI.Window.addCard(S.card(w, "Card " .. i), { show = true })
			end
			assert.are.equal(10, #w.ns.UI.Window.cards())
			assert.are.equal("Card 12", w.ns.UI.Window.cards()[1].title)
			assert.are.equal("Card 3", w.ns.UI.Window.cards()[10].title)
		end)
	end)

	describe("drawing", function()
		-- The shown FontString whose text contains `needle` (plain), or nil.
		local function fontString(needle)
			for _, region in ipairs(w.regions) do
				if region._shown and region._text:find(needle, 1, true) then
					return region
				end
			end
		end
		-- Shown textures of a frame.
		local function textures(frame)
			local out = {}
			for _, region in ipairs(frame._regions) do
				if region._type == "Texture" and region._shown then
					out[#out + 1] = region
				end
			end
			return out
		end
		local function hasTexture(frame, path)
			for _, t in ipairs(textures(frame)) do
				if t._texture == path then
					return true
				end
			end
			return false
		end

		local function refCard()
			local card = S.card(w, "Bronze plan", "profession")
			card.subtitle = "Blacksmithing 95 to 150"
			card.sections[1] = { heading = "Bronze Bar", lines = w.ns.Json.array({ "Smelt Bronze Bar for 40c each." }) }
			card.sections[2] = {
				heading = "Shopping list",
				table = {
					columns = { "Item", "Qty", "Unit" },
					rows = {
						{ "Bronze Bar (2841)", "12", "1g 00s 00c" },
						{ "Copper Bar", "4", "40c" },
						{ string.rep("Very long reagent name ", 4), "1", "7s 00c" },
					},
				},
			}
			card.sections[3] = { heading = "Coverage", lines = w.ns.Json.array({ "Prices for 3 of 3 items." }) }
			w.ns.Cards.addRef(card, "item", 2841, "Bronze Bar", 2)
			w.ns.Cards.addRef(card, "item", 2840, "Copper Bar", 1)
			assert.is_true(w.ns.Cards.validate(card))
			return card
		end

		it("draws a header with the kind's icon, the title in the large gold font and a grey subtitle", function()
			w.ns.UI.Window.addCard(refCard(), { show = true })
			local title = fontString("Bronze plan")
			assert.are.equal("GameFontNormalLarge", title._font)
			local sub = fontString("Blacksmithing 95 to 150")
			assert.are.equal("GameFontHighlightSmall", sub._font)
			assert.is_true(sub._color[1] < 0.8)
			local content = title._parent
			assert.is_true(hasTexture(content, "Interface\\Icons\\INV_SideTab_Professions_c60"))
			assert.is_true(hasTexture(content, "Interface\\Common\\UI-TooltipDivider-Transparent"))
		end)

		it("every kind has an icon", function()
			for _, kind in ipairs({ "profession", "gear", "whatnext", "training", "lookup", "price", "snapshot", "answer",
				"pending", "missing", "error", "help" }) do
				assert.is_string(w.ns.UI.CardView.KIND_ICONS[kind], kind)
			end
		end)

		it("names from refs become links in headings, lines and cells; money gets coins; numbers align right", function()
			w.ns.UI.Window.addCard(refCard(), { show = true })
			local link = "|cff1eff00|Hitem:2841|h[Bronze Bar]|h|r"
			assert.is_not_nil(fontString("|T133217:14:14:0:0|t " .. link .. " (2841)"), "the cell")
			assert.is_not_nil(fontString("Smelt |T133217:14:14:0:0|t " .. link .. " for 40|A:coin-copper"), "the line")
			local heading = fontString(link)
			assert.is_not_nil(heading)
			assert.is_not_nil(fontString("|cffffffff|Hitem:2840|h[Copper Bar]|h|r"))
			local gold = fontString("1|A:coin-gold:12:12:1:0|a 00|A:coin-silver")
			assert.is_not_nil(gold, "money in a cell")
			assert.are.equal("RIGHT", gold._justifyH)
			assert.are.equal("RIGHT", fontString("Unit")._justifyH)
			assert.are.equal("LEFT", fontString("Item")._justifyH)
			assert.are.equal("GameFontNormal", fontString("Shopping list")._font)
		end)

		it("a Coverage section is small grey fine print", function()
			w.ns.UI.Window.addCard(refCard(), { show = true })
			local fs = fontString("Prices for 3 of 3 items.")
			assert.are.equal("GameFontDisableSmall", fs._font)
			assert.are.equal("GameFontDisableSmall", fontString("Coverage")._font)
		end)

		it("a row whose cells are cut shows the full row in a tooltip; a row that fits has none", function()
			w.ns.UI.Window.addCard(refCard(), { show = true })
			local long = fontString("Very long reagent name")
			local row = long._parent
			assert.are.equal("Button", row._type)
			assert.is_true(long:IsTruncated())
			row:Hover()
			assert.is_true(w.tooltip.shown)
			assert.is_truthy(table.concat(w.tooltip.lines, "\n"):find("Item:|r Very long reagent name", 1, true))
			row:Unhover()
			assert.is_false(w.tooltip.shown)
			local short = fontString("[Copper Bar]")._parent
			assert.is_nil(short._scripts.OnEnter)
			assert.are.equal("Interface\\QuestFrame\\UI-QuestTitleHighlight", short._highlight)
		end)

		it("hovering a link shows the game's tooltip, leaving hides it, a click goes to SetItemRef", function()
			w.ns.UI.Window.addCard(refCard(), { show = true })
			local row = fontString("[Bronze Bar]")._parent
			assert.is_true(row._hyperlinks)
			row._scripts.OnHyperlinkEnter(row, "item:2841", "|Hitem:2841|h[Bronze Bar]|h")
			assert.is_true(w.tooltip.shown)
			assert.are.equal("item:2841", w.tooltip.link)
			row._scripts.OnHyperlinkLeave(row)
			assert.is_false(w.tooltip.shown)
			row._scripts.OnHyperlinkClick(row, "item:2841", "|Hitem:2841|h[Bronze Bar]|h", "LeftButton")
			assert.are.same({ "item:2841", w.state.links.item[2841], "LeftButton" }, w.itemRefs[1])
			local content = fontString("Bronze plan")._parent
			assert.is_true(content._hyperlinks)
			content._scripts.OnHyperlinkEnter(content, "garrmission:5", "x")
			content._scripts.OnHyperlinkClick(content, "garrmission:5", "x", "LeftButton")
			assert.is_false(w.tooltip.shown)
			assert.are.equal(1, #w.itemRefs)
		end)

		it("a click hands chat the client's own link, never the label the card gave the id", function()
			w.ns.UI.Window.addCard(refCard(), { show = true })
			local row = fontString("[Bronze Bar]")._parent
			-- a pasted card may label an id with another item's name (5.1)
			row._scripts.OnHyperlinkClick(row, "item:2841", "|Hitem:2841|h[Thunderfury]|h", "LeftButton")
			assert.are.equal(w.state.links.item[2841], w.itemRefs[1][2])
			row._scripts.OnHyperlinkClick(row, "spell:2660", "|Hspell:2660|h[Fireball]|h", "LeftButton")
			assert.are.equal(w.state.links.spell[2660], w.itemRefs[2][2])
			-- the client has no record of the id yet: a link that names only the id
			row._scripts.OnHyperlinkClick(row, "item:777", "|Hitem:777|h[Thunderfury]|h", "LeftButton")
			assert.are.same({ "item:777", "|Hitem:777|h[item:777]|h", "LeftButton" }, w.itemRefs[3])
			-- a client link for another id is not passed on
			w.state.links.item[778] = "|cffff8000|Hitem:19019::::::::|h[Thunderfury]|h|r"
			row._scripts.OnHyperlinkClick(row, "item:778", "|Hitem:778|h[x]|h", "LeftButton")
			assert.are.equal("|Hitem:778|h[item:778]|h", w.itemRefs[4][2])
		end)

		it("warnings sit in one box with the alert icon, one per line", function()
			local card = refCard()
			card.warnings = { "First thing.", "Second thing." }
			w.ns.UI.Window.addCard(card, { show = true })
			local fs = fontString("First thing.\nSecond thing.")
			assert.is_not_nil(fs)
			assert.is_true(hasTexture(fs._parent, "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew"))
		end)

		it("a pending card shows the three steps above its lines and keeps its button", function()
			w.ns.UI.Window.addCard(w.ns.Ask.pendingCard({ id = "q1795392000-1", text = "why", askedAt = S.NOW }),
				{ show = true })
			for _, step in ipairs({ "1 Sent", "2 The helper answers", "3 Load the answer" }) do
				assert.is_not_nil(fontString(step), step)
			end
			assert.is_not_nil(fontString("Question: why"))
			assert.is_not_nil(S.cardButton(w, "Load the answer"))
			w.ns.UI.Window.addCard(refCard(), { show = true })
			assert.is_nil(fontString("2 The helper answers"))
		end)

		it("the footer names the sources, then the age", function()
			w.ns.UI.Window.addCard(refCard(), { show = true })
			local fs = fontString("Sources: Companion (Test) · made 0s ago")
			assert.is_not_nil(fs)
			assert.are.equal("GameFontDisableSmall", fs._font)
		end)
	end)

	describe("column widths", function()
		it("are proportional to the longest cell, at least 20 pixels, and fit the width", function()
			local widths = w.ns.UI.CardView.columnWidths({ "A", "Long heading" }, { { "x", "y" } }, 500)
			assert.are.equal(2, #widths)
			assert.is_true(widths[2] > widths[1])
			assert.is_true(widths[1] >= 20)
			local sum = 0
			for _, n in ipairs(widths) do
				sum = sum + n
			end
			assert.is_true(sum <= 500)
		end)
	end)

	describe("actions", function()
		local function card(actions)
			local c = S.card(w, "Actions")
			c.actions = actions
			assert.is_true(w.ns.Cards.validate(c))
			return c
		end

		it("shows copy, ask and companion actions, hides scan without Scan.start", function()
			local c = card({
				{ type = "copy", label = "Copy it", data = { text = "t" } },
				{ type = "scan", label = "Scan prices", data = { items = { 1 } } },
			})
			w.ns.Scan.start = nil
			w.ns.UI.Window.addCard(c, { show = true })
			assert.is_not_nil(S.cardButton(w, "Copy it"))
			assert.is_nil(S.cardButton(w, "Scan prices"))
			w.ns.Scan.start = function() end
			w.ns.UI.Window.addCard(c, { show = true })
			assert.is_not_nil(S.cardButton(w, "Scan prices"))
		end)

		it("hides the Auctionator and TomTom actions unless the addon and adapter are there", function()
			local c = card({
				{ type = "auctionator_list", label = "Shopping list", requires = "Auctionator",
					data = { name = "AO", items = { { name = "Bronze Bar", qty = 2 } } } },
				{ type = "tomtom_waypoint", label = "Waypoint", requires = "TomTom",
					data = { map = 1453, x = 5000, y = 6000, title = "Here" } },
			})
			w.ns.UI.Window.addCard(c, { show = true })
			assert.is_nil(S.cardButton(w, "Shopping list"))
			assert.is_nil(S.cardButton(w, "Waypoint"))
			local calls = {}
			w.addons.TomTom = true
			rawset(w.env, "TomTom", {
				AddWaypoint = function(_, map, x, y, opts) calls[#calls + 1] = { map, x, y, opts } end,
			})
			w.ns.UI.Window.addCard(c, { show = true })
			local button = S.cardButton(w, "Waypoint")
			assert.is_not_nil(button)
			w:click(button)
			assert.are.equal(1, #calls)
			assert.are.equal(1453, calls[1][1])
			assert.are.equal(0.5, calls[1][2])
			assert.are.equal(0.6, calls[1][3])
			assert.are.equal("Here", calls[1][4].title)
		end)

		it("shows Show on map without TomTom and without OpenMap; a click reaches the map adapter", function()
			local c = card({
				{ type = "map_show", label = "Show on map: Here", data = { map = 1453, x = 5000, y = 6000, title = "Here" } },
				{ type = "tomtom_waypoint", label = "Waypoint: Here", requires = "TomTom",
					data = { map = 1453, x = 5000, y = 6000, title = "Here" } },
			})
			assert.is_nil(w.addons.TomTom)
			assert.is_nil(rawget(w.env, "OpenMapAPI"))
			local calls = {}
			w.ns.Adapters.Map.show = function(...) calls[#calls + 1] = { n = select("#", ...), ... } end
			w.ns.UI.Window.addCard(c, { show = true })
			local button = S.cardButton(w, "Show on map: Here")
			assert.is_not_nil(button)
			assert.is_nil(S.cardButton(w, "Waypoint: Here"))
			assert.are.equal(0, #calls)
			w:click(button)
			assert.are.same({ { n = 4, 1453, 0.5, 0.6, "Here" } }, calls)
		end)

		it("hides Show on map when the map adapter is not available or not there", function()
			local c = card({
				{ type = "map_show", label = "Show on map: Here", data = { map = 1453, x = 5000, y = 6000, title = "Here" } },
			})
			local adapter = w.ns.Adapters.Map
			adapter.available = function() return false end
			w.ns.UI.Window.addCard(c, { show = true })
			assert.is_nil(S.cardButton(w, "Show on map: Here"))
			w.ns.Adapters.Map = nil
			w.ns.UI.Window.addCard(c, { show = true })
			assert.is_nil(S.cardButton(w, "Show on map: Here"))
			w.ns.Adapters.Map = adapter
			adapter.available = function() return true end
			w.ns.UI.Window.addCard(c, { show = true })
			assert.is_not_nil(S.cardButton(w, "Show on map: Here"))
		end)

		it("a map adapter that raises on click prints a line and nothing else", function()
			w.ns.Adapters.Map.show = function() error("no map for you") end
			w.ns.UI.Window.addCard(card({
				{ type = "map_show", label = "Show on map: Here", data = { map = 1453, x = 5000, y = 6000, title = "Here" } },
			}), { show = true })
			assert.has_no.errors(function() w:click(S.cardButton(w, "Show on map: Here")) end)
			assert.is_true(S.printedContains(w, "that action failed"))
		end)

		it("an adapter that raises on click prints a line and nothing else", function()
			w.addons.Auctionator = true
			w.ns.Adapters.Auctionator.available = function() return true end
			w.ns.Adapters.Auctionator.createList = function() error("no list for you") end
			w.ns.UI.Window.addCard(card({
				{ type = "auctionator_list", label = "Shopping list", requires = "Auctionator",
					data = { name = "AO", items = { { name = "Bronze Bar", qty = 2 } } } },
			}), { show = true })
			assert.has_no.errors(function() w:click(S.cardButton(w, "Shopping list")) end)
			assert.is_true(S.printedContains(w, "that action failed"))
		end)

		it("copy opens the copy box with the text", function()
			w.ns.UI.Window.addCard(card({ { type = "copy", label = "Copy it", data = { text = "hello" } } }), { show = true })
			w:click(S.cardButton(w, "Copy it"))
			assert.are.equal("hello", S.named(w, "AzerothOracleCopyFrameEdit"):GetText())
		end)
	end)
end)
