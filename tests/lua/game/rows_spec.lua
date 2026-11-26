local S = require("tests.lua.stub.support")

-- Item rows and small bars on a card (9.8): a table may say which item each row is about (`items`), give each row
-- a whole percentage (`shares`), and a section may say how far along it is (`progress`). The window draws them
-- with the client's own icon, the game's own tooltip and plain textures. The figures here are made up.

local function tableCard(w, tbl, section)
	local Json = w.ns.Json
	local card = w.ns.Cards.new({ now = S.NOW }, "price", "Rows")
	tbl.columns, tbl.rows = Json.array(tbl.columns), Json.array(tbl.rows)
	section = section or {}
	section.heading = section.heading or "Prices"
	section.table = tbl
	card.sections[1] = section
	card.sources[1] = { name = "Test" }
	assert.is_true(w.ns.Cards.validate(card))
	return w.ns.UI.Window.addCard(card, { show = true })
end

local function open()
	local w = S.login()
	return w, w.ns.UI.Window
end

describe("item rows and small bars (9.8)", function()
	describe("B7, a row that is about an item", function()
		it("shows the item's icon and the game's own tooltip, whatever the row's text is", function()
			local w, Window = open()
			tableCard(w, {
				columns = { "Item", "Unit" },
				rows = { { "Bronze Bar (plan)", "1s 20c" }, { "A thing the client has no icon for", "3c" },
					{ "Total", "1s 23c" } },
				items = { 2841, 2840, 0 },
			})
			local rows = Window.rows()
			assert.are.equal(3, #rows)
			-- row one: the client's icon by id, and the tooltip of item 2841
			assert.are.equal(2841, rows[1].item)
			assert.is_true(rows[1].icon:IsShown())
			assert.are.equal(133217, rows[1].icon._texture)
			rows[1]:Hover()
			assert.are.equal("item:2841", w.tooltip.link)
			assert.is_true(w.tooltip.shown)
			rows[1]:Unhover()
			assert.is_false(w.tooltip.shown)
			-- row two: no icon known, still the game's tooltip
			assert.is_false(rows[2].icon:IsShown())
			w.tooltip.link = nil
			rows[2]:Hover()
			assert.are.equal("item:2840", w.tooltip.link)
			rows[2]:Unhover()
			-- row three is about no item: no icon, no tooltip
			assert.is_nil(rawget(rows[3], "item"))
			assert.is_false(rows[3].icon:IsShown())
			w.tooltip.link = nil
			rows[3]:Hover()
			assert.is_nil(w.tooltip.link)
			-- the price keeps its coin icons
			assert.is_truthy(rows[1].cells[2]:GetText():find("coin-silver", 1, true))
		end)

		it("draws one icon, not two, when the cell is also a link by name", function()
			local w, Window = open()
			local Json = w.ns.Json
			local card = w.ns.Cards.new({ now = S.NOW }, "price", "Rows")
			card.sections[1] = { heading = "Prices", table = { columns = Json.array({ "Item", "Unit" }),
				rows = Json.array({ { "Bronze Bar", "1s" } }), items = Json.array({ 2841 }) } }
			card.refs = Json.array({ { type = "item", id = 2841, name = "Bronze Bar", quality = 1 } })
			card.sources[1] = { name = "Test" }
			Window.addCard(card, { show = true })
			local row = Window.rows()[1]
			local cell = row.cells[1]:GetText()
			assert.is_truthy(cell:find("|Hitem:2841|h[Bronze Bar]|h", 1, true), cell)
			assert.is_nil(cell:find("|T", 1, true), "the icon is the row's own, not a second one in the text")
			assert.is_true(row.icon:IsShown())
		end)

		it("a table without item ids is drawn as before, and a reused row forgets its item", function()
			local w, Window = open()
			tableCard(w, { columns = { "Item", "Unit" }, rows = { { "Bronze Bar", "1s" } }, items = { 2841 } })
			assert.are.equal(2841, Window.rows()[1].item)
			tableCard(w, { columns = { "Part", "Age" }, rows = { { "bags", "1 minute" } } })
			local row = Window.rows()[1]
			assert.is_nil(rawget(row, "item"))
			assert.is_false(row.icon:IsShown())
			w.tooltip.link = nil
			row:Hover()
			assert.is_nil(w.tooltip.link)
		end)

		it("escapes the text of an item row as every other text", function()
			local w, Window = open()
			tableCard(w, { columns = { "Item" }, rows = { { "|cffff0000Red|r |Hitem:1|h[x]|h" } }, items = { 2841 } })
			local cell = Window.rows()[1].cells[1]:GetText()
			assert.is_truthy(cell:find("||cffff0000Red||r ||Hitem:1||h[x]||h", 1, true), cell)
			assert.is_nil(cell:gsub("||", ""):find("|", 1, true), "no pipe of the card is left to act")
		end)

		it("draws a card of 50 item rows in a few milliseconds", function()
			local w, Window = open()
			local rows, items = {}, {}
			for i = 1, 50 do
				rows[i] = { "Made-up item " .. i, tostring(i), i .. "g " .. (i % 100) .. "s", "scan", "2 hours", "ok" }
				items[i] = 2800 + i
			end
			local card = tableCard(w, { columns = { "Item", "Qty", "Unit", "Source", "Age", "Supply" }, rows = rows,
				items = items })
			assert.are.equal(50, #Window.rows())
			local pane = Window.panes()
			local pool = w.ns.UI.CardView.newPool(pane)
			local n = 20
			local t = os.clock()
			for _ = 1, n do
				pool:reset()
				w.ns.UI.CardView.render(pool, card, 620, 0)
			end
			local each = (os.clock() - t) / n * 1000
			print(("rows: drawing a card of 50 item rows: %.2f ms"):format(each))
			assert.is_true(each < 50, "ms per card: " .. each)
		end)
	end)

	describe("A3, small bars", function()
		it("draws a row's share as a bar of that length, and nothing for a row without one", function()
			local w, Window = open()
			tableCard(w, { columns = { "Part", "Age" }, rows = { { "bags", "1 day" }, { "bank", "7 days" },
				{ "mail", "-" }, { "zone", "now" } }, shares = { 14, 100, -1, 0 } })
			local gauges = Window.gauges()
			assert.are.equal(3, #gauges)
			assert.are.same({ "share", 14 }, { gauges[1].kind, gauges[1].value })
			local full = gauges[2].fill:GetWidth()
			assert.are.equal(50, full, "a full bar is the whole track")
			assert.are.equal(math.floor(full * 14 / 100), gauges[1].fill:GetWidth())
			assert.is_true(gauges[1].fill:IsShown())
			-- a share of nothing has its track and no fill
			assert.are.equal(0, gauges[3].value)
			assert.is_false(gauges[3].fill:IsShown())
			for _ = 1, 30 do
				w:frame() -- the new card's fade ends (Feel.fadeIn): its handler goes with it
			end
			assert.are.equal(0, #w:updating(), "a small bar needs no frame handler")
		end)

		it("draws how far along a section is, with the counted percentage", function()
			local w, Window = open()
			tableCard(w, { columns = { "Step" }, rows = { { "Go there" } } },
				{ heading = "Summary", lines = w.ns.Json.array({ "Step 3 of 10." }), progress = { done = 3, total = 10 } })
			local gauges = Window.gauges()
			assert.are.equal(1, #gauges)
			assert.are.same({ "progress", 30 }, { gauges[1].kind, gauges[1].value })
			assert.is_true(w:hasText("30%"))
			assert.is_true(gauges[1].fill:IsShown())
			-- the next card has none: nothing of the last one stays
			tableCard(w, { columns = { "Step" }, rows = { { "Go there" } } })
			assert.are.equal(0, #Window.gauges())
			assert.is_false(w:hasText("30%"))
		end)
	end)
end)
