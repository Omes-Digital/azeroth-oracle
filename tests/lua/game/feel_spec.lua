local S = require("tests.lua.stub.support")

-- How the panel feels (9.8): the progress bar, the waiting line, press, sound and fade. The stub's StatusBar and
-- CheckButton take the client's method names only (tests/lua/stub/frames.lua).

local function open(opts, db)
	local w = S.login(opts, db)
	w:slash("")
	return w, w.ns.UI.Window
end

describe("how the panel feels (9.8)", function()
	describe("A1, the progress bar", function()
		it("shows a counted share with its percentage, and never a number without a total", function()
			local w, Window = open()
			local p = Window.progress()
			assert.are.equal("StatusBar", p.bar:GetObjectType())
			assert.is_false(p.bar:IsShown())
			Window.setProgress("Scanning 3/40", 3, 40)
			assert.is_true(p.bar:IsShown())
			assert.are.same({ 0, 40 }, { p.bar:GetMinMaxValues() })
			assert.are.equal(3, p.bar:GetValue())
			assert.are.equal("7%", p.label:GetText())
			assert.is_true(w:hasText("Scanning 3/40"))
			assert.are.equal(0, #w:updating(), "a counted bar needs no frame handler")
			Window.setProgress("Scanning 40/40", 40, 40)
			assert.are.equal("100%", p.label:GetText())
			Window.setProgress(nil)
			assert.is_false(p.bar:IsShown())
			-- a text without numbers that were counted gives no bar and no percentage
			Window.setProgress("Scanning")
			assert.is_false(p.bar:IsShown())
			for _, bad in ipairs({ { 1, 0 }, { -1, 5 }, { "1", 5 }, { 1 } }) do
				Window.setProgress("Scanning", bad[1], bad[2])
				assert.is_false(p.bar:IsShown())
			end
			Window.setProgress(nil)
			assert.is_nil(w.ns.UI.Feel.percent(1, 0))
			assert.are.equal(33, w.ns.UI.Feel.percent(1, 3))
			assert.are.equal(100, w.ns.UI.Feel.percent(9, 3))
		end)

		it("follows a real scan", function()
			local w = S.auctionLogin()
			w:slash("")
			local p = w.ns.UI.Window.progress()
			for _, id in ipairs({ 2835, 2840, 2841 }) do
				w.auction.items[id] = S.commodity({ { unit = 40, qty = 20 } })
			end
			w.ns.Scan.start({ 2835, 2840, 2841 })
			assert.is_true(p.bar:IsShown())
			assert.are.same({ 0, 3 }, { p.bar:GetMinMaxValues() })
			assert.are.equal("33%", p.label:GetText())
			w:run()
			assert.is_false(p.bar:IsShown())
		end)

		it("moves without a number while a tool runs, and only while the window shows", function()
			local w, Window = open()
			local p = Window.progress()
			w.profileStep = 10 -- every look at the clock is 10 ms later, so the tool yields and runs over frames
			S.run(w, "profession_plan", { profession = "Blacksmithing", target = 100 })
			assert.are.equal("busy", p.mode)
			assert.is_true(p.bar:IsShown())
			assert.is_nil(p.label:GetText():match("%d"), "no number that was not counted")
			assert.are.equal(1, #w:updating())
			local before = { p.bar.block:GetPoint() }
			w:frame()
			local after = { p.bar.block:GetPoint() }
			assert.are_not.equal(before[4], after[4])
			-- the window hides: no handler; it comes back: the bar moves again
			Window.hide()
			assert.are.equal(0, #w:updating())
			Window.show()
			assert.are.equal(1, #w:updating())
			w:run()
			assert.are.equal("idle", p.mode)
			assert.is_false(p.bar:IsShown())
			for _ = 1, 30 do
				w:frame() -- the card's fade ends (Feel.fadeIn): its handler goes with it
			end
			assert.are.equal(0, #w:updating())
		end)

		it("stands still with Less motion", function()
			local w, Window = open()
			S.db(w).settings.lessMotion = true
			w.profileStep = 10
			S.run(w, "profession_plan", { profession = "Blacksmithing", target = 100 })
			local p = Window.progress()
			assert.are.equal("busy", p.mode)
			assert.is_true(p.bar:IsShown())
			assert.are.equal(0, #w:updating())
			w:run()
			assert.is_false(p.bar:IsShown())
		end)

		it("counts the older saves of other characters after a Refresh", function()
			local w, Window = open()
			local p = Window.progress()
			Window.setOthers(3)
			assert.are.same({ 0, 3 }, { p.bar:GetMinMaxValues() })
			assert.are.equal("0%", p.label:GetText())
			assert.is_true(w:hasText("Other characters 0/3"))
			Window.setOthers(1, true) -- as a step of Game/Parts.lua reports it
			assert.are.equal(2, p.bar:GetValue())
			assert.are.equal("66%", p.label:GetText())
			Window.setOthers(0, true)
			assert.is_false(p.bar:IsShown())
			assert.is_false(w:hasText("Other characters"))
			-- a step that no Refresh started a count for shows nothing
			Window.setOthers(2, true)
			assert.is_false(p.bar:IsShown())
		end)

		it("one frame of the moving bar costs next to nothing", function()
			local w, Window = open()
			w.profileStep = 10
			S.run(w, "profession_plan", { profession = "Blacksmithing", target = 100 })
			local p = Window.progress()
			assert.are.equal("busy", p.mode)
			local t = os.clock()
			for _ = 1, 10000 do
				p:step(1 / 60)
			end
			local each = (os.clock() - t) / 10000 * 1000
			print(("feel: one frame of the moving bar: %.4f ms"):format(each))
			assert.is_true(each < 0.5, "ms per frame: " .. each)
		end)
	end)

	describe("A2, waiting for the helper", function()
		local function waiting()
			local w = S.login()
			w:slash("ask will this wait")
			w:click(S.cardButton(w, "Ask"))
			local again = S.login(nil, S.db(w))
			return again, again.ns.UI.Window
		end

		it("counts the seconds since the question was asked, beside Cancel", function()
			local w, Window = waiting()
			assert.is_true(Window.isShown())
			assert.is_true(w:hasText("Waiting for the helper: 0 s"))
			assert.is_truthy(S.cardButton(w, "Cancel"))
			w.epoch = w.epoch + 3
			w:advance(1)
			assert.is_true(w:hasText("Waiting for the helper: 3 s"))
			w.epoch = w.epoch + 62
			w:advance(1)
			assert.is_true(w:hasText("Waiting for the helper: 65 s"))
		end)

		it("stops counting while the window is hidden or shows another view, and after Cancel", function()
			local w, Window = waiting()
			Window.hide()
			w:advance(1)
			w:advance(1)
			assert.are.equal(0, #w.timers, "no timer while the window is hidden")
			Window.show()
			assert.are.equal(1, #w.timers)
			Window.showHome()
			w:advance(1)
			w:advance(1)
			assert.are.equal(0, #w.timers, "no timer while Home shows")
			assert.is_false(w:hasText("Waiting for the helper:"))
			w:click(Window.sectionWidgets().page)
			assert.is_true(w:hasText("Waiting for the helper:"))
			w:click(S.cardButton(w, "Cancel"))
			w:advance(1)
			w:advance(1)
			assert.is_false(w:hasText("Waiting for the helper:"))
			assert.are.equal(0, #w.timers)
		end)
	end)

	describe("A4, press, sound and fade", function()
		it("a tile darkens while pressed and sounds when clicked", function()
			local w, Window = open()
			local tile = Window.homeWidgets().tiles[2]
			local rest = tile.back._colorTexture[4]
			tile:Press()
			assert.is_true(tile.back._colorTexture[4] > rest)
			tile:Release()
			assert.are.equal(rest, tile.back._colorTexture[4])
			assert.is_truthy(tile._highlight, "and lights up under the mouse")
			assert.are.equal(0, #w.sounds)
			w:click(tile)
			assert.are.same({ 856 }, w.sounds)
			w:run()
			Window.showHome()
			w:click(Window.homeWidgets().examples[1])
			assert.are.equal(2, #w.sounds)
		end)

		it("is silent with Sound off, and plays only the client's own sound", function()
			local w, Window = open()
			S.db(w).settings.sound = false
			w:click(Window.homeWidgets().tiles[2])
			assert.are.same({}, w.sounds)
			-- no sound or picture file ships with the addon
			local handle = io.popen("find AzerothOracle AzerothOracle_Data -type f ! -name '*.lua' ! -name '*.toc' "
				.. "! -name '*.md' ! -name '*.txt' ! -name '*.json'")
			local extra = handle:read("*a")
			handle:close()
			assert.are.equal("", extra)
		end)

		it("a new card fades in, when someone can see it and motion is wanted", function()
			local w, Window = open()
			local pane = Window.panes()
			-- the fade is the pane's own handler (G6 of the stack review): a fade runs while the pane has it
			local function fading()
				return S.contains(w:updating(), pane)
			end
			local function settle()
				for _ = 1, 30 do
					w:frame()
				end
			end
			Window.addCard(S.card(w, "One"))
			assert.is_true(fading())
			assert.are.equal(0, pane:GetAlpha())
			assert.is_true(w.ns.UI.Feel.FADE_SECONDS <= 0.3)
			settle()
			assert.is_false(fading())
			assert.are.equal(1, pane:GetAlpha())
			-- turning a page fades nothing: only a new card does
			Window.addCard(S.card(w, "Two"))
			settle()
			w:click(Window.sectionWidgets().next)
			assert.is_false(fading())
			Window.hide()
			Window.addCard(S.card(w, "Hidden"))
			assert.is_false(fading(), "nothing animates while the window is hidden")
			Window.show()
			S.db(w).settings.lessMotion = true
			Window.addCard(S.card(w, "Still"))
			assert.is_false(fading())
			assert.are.same({}, w.fades, "Blizzard's UIFrameFadeIn is never called")
			assert.are.equal(1, pane:GetAlpha())
		end)
	end)

	describe("B10, the helper light and the mark of an unseen answer", function()
		local function tip(w, light)
			w.tooltip.lines = {}
			light:Hover()
			return w.tooltip.lines
		end

		it("says what the last load read of the helper, and never that the helper runs", function()
			local w, Window = open()
			local light = Window.helperLight()
			assert.is_true(light:IsShown())
			assert.are.same({ 0.5, 0.5, 0.5, 1 }, light.dot._colorTexture)
			local lines = tip(w, light)
			assert.are.equal("The helper", lines[1])
			assert.are.equal("The helper last wrote an answer the game has read: never.", lines[2])
			assert.are.equal("Its price file: none.", lines[3])
			assert.are.equal("Read when your interface last loaded. The game cannot see whether the helper runs now.",
				lines[4])
			-- an answer file written 12 minutes before now
			S.inbox(w, "q1795392000-9", "AO1.cards.9.00000000.x", S.NOW - 12 * 60)
			assert.are.equal("The helper last wrote an answer the game has read: 12 minutes ago.", tip(w, light)[2])
			Window.hide()
			Window.show()
			assert.are.same({ 1, 0.82, 0, 1 }, light.dot._colorTexture)
			for seconds, words in pairs({ [30] = "less than a minute ago", [60] = "1 minute ago", [7200] = "2 hours ago",
				[86400] = "1 day ago", [3 * 86400] = "3 days ago" }) do
				S.inbox(w, "q1795392000-9", "x", S.NOW - seconds)
				assert.is_truthy(tip(w, light)[2]:find(words, 1, true), words)
			end
			-- a file that is not the helper's shape counts for nothing
			w.ns.inboxData = { v = 2, id = "x", answeredAt = "soon" }
			assert.is_truthy(tip(w, light)[2]:find("never", 1, true))
			for _, line in ipairs(tip(w, light)) do
				assert.is_nil(line:lower():find("is running", 1, true))
				assert.is_nil(line:lower():find("online", 1, true))
			end
		end)

		it("marks the minimap button while a card arrived that nobody saw", function()
			local w = S.login()
			local Window, Minimap = w.ns.UI.Window, w.ns.UI.Minimap
			assert.is_false(Minimap.marked())
			Window.addCard(S.card(w, "Arrived while closed"))
			assert.is_false(Window.isShown())
			assert.is_true(Window.unseen())
			assert.is_true(Minimap.marked())
			w:click(S.named(w, "AzerothOracleMinimapButton"))
			assert.is_true(Window.isShown())
			assert.is_false(Window.unseen())
			assert.is_false(Minimap.marked())
			-- a card that arrives in sight, or that opens the window, marks nothing
			Window.addCard(S.card(w, "Seen"))
			assert.is_false(Minimap.marked())
			Window.hide()
			Window.addCard(S.card(w, "Opens"), { show = true })
			assert.is_false(Minimap.marked())
		end)
	end)
end)
