local S = require("tests.lua.stub.support")
local wow = require("tests.lua.stub.wow")

-- Start-up, SavedVariables, the window, the minimap button and the data loader.

describe("Init and the UI shell", function()
	describe("SavedVariables", function()
		it("a first run creates every section 8 field", function()
			local w = S.login({ freshInstall = true })
			local db = S.db(w)
			assert.are.equal(1, db.v)
			for _, k in ipairs({ "snapshots", "prices", "chars", "merchant", "shownAnswers" }) do
				assert.are.equal("table", type(db[k]), k)
			end
			assert.are.equal("paste", db.settings.transport, "a new install asks by copy and paste (9.8)")
			assert.are.equal("CENTER", db.settings.window.point)
			assert.are.equal(0, db.askSeq)
			assert.is_nil(db.pending)
		end)

		it("an install that saved reload mode keeps it", function()
			local w = S.login(nil, { v = 1, settings = { transport = "reload" } })
			assert.are.equal("reload", S.db(w).settings.transport)
		end)

		it("repairs damaged values and keeps good ones", function()
			local shown = {}
			for i = 1, 25 do
				shown[i] = "answer-" .. i
			end
			local w = S.login(nil, {
				v = 1, snapshots = "oops", settings = { transport = "pigeon", window = { x = "left" } },
				askSeq = "x", pending = { id = 5 }, shownAnswers = shown, merchant = { [2835] = { unit = 1, at = 2 } },
			})
			local db = S.db(w)
			assert.are.same({}, db.snapshots)
			assert.are.equal("paste", db.settings.transport)
			assert.are.equal(0, db.settings.window.x)
			assert.are.equal(0, db.askSeq)
			assert.is_nil(db.pending)
			assert.are.equal(20, #db.shownAnswers)
			assert.are.equal("answer-6", db.shownAnswers[1])
			assert.are.equal(1, db.merchant[2835].unit)
		end)

		it("logout saves the snapshot", function()
			local w = S.login()
			w:logout()
			assert.is_not_nil(S.db(w).snapshots[S.KEY])
		end)

		it("a failing logout hook does not stop the others and is reported once", function()
			local w = S.login()
			w.ns.Snapshot.save = function() error("disk full") end
			local called = false
			w.ns.PriceSources.onLogout = function() called = true end
			w:logout()
			w:logout()
			assert.is_true(called)
			local n = 0
			for _, line in ipairs(w.printed) do
				if line:find("internal error in snapshot", 1, true) then
					n = n + 1
				end
			end
			assert.are.equal(1, n)
		end)
	end)

	describe("window", function()
		it("opens on the slash toggle and remembers its place", function()
			local w = S.login()
			local frame = S.named(w, "AzerothOracleFrame")
			assert.is_false(frame:IsShown())
			w:slash("")
			assert.is_true(frame:IsShown())
			assert.is_true(S.db(w).settings.window.shown)
			w:slash("")
			assert.is_false(S.db(w).settings.window.shown)
		end)

		it("is in UISpecialFrames so Escape closes it", function()
			local w = S.login()
			assert.is_true(S.contains(w.env.UISpecialFrames, "AzerothOracleFrame"))
		end)

		it("restores an open window and a position from SavedVariables", function()
			local w = S.login(nil, { settings = { window = { point = "TOPLEFT", x = 10, y = -20, shown = true } } })
			local frame = S.named(w, "AzerothOracleFrame")
			assert.is_true(frame:IsShown())
			local point, _, _, x, y = frame:GetPoint(1)
			assert.are.same({ "TOPLEFT", 10, -20 }, { point, x, y })
		end)

		it("the Ask button asks what is in the question box, and an empty box does nothing", function()
			local w = S.login()
			w:slash("")
			local box = S.named(w, "AzerothOracleFrameQuestion")
			box:SetText("   ")
			w:click(w:findButton("Ask"))
			assert.are.same({}, w.ns.UI.Window.cards())
			box:SetText("a plain question")
			w:click(w:findButton("Ask"))
			assert.are.equal("Ask the helper", w.ns.UI.Window.cards()[1].title)
		end)

		it("the Scan prices button is off without an open auction house and on with one", function()
			local w = S.login()
			w.ns.Scan.start = function() end
			w:slash("")
			w.ns.UI.Window.refresh()
			local button = w:findButton("Scan prices")
			assert.is_false(button:IsEnabled())
			w:fire("AUCTION_HOUSE_SHOW")
			assert.is_true(button:IsEnabled())
			w:fire("AUCTION_HOUSE_CLOSED")
			assert.is_false(button:IsEnabled())
			rawset(w.env, "AuctionHouseFrame", w.env.CreateFrame("Frame", "AuctionHouseFrame"))
			w:fire("AUCTION_HOUSE_CLOSED")
			assert.is_true(button:IsEnabled(), "an AuctionHouseFrame that is shown also counts")
		end)
	end)

	describe("minimap button", function()
		it("is created at the saved angle, toggles the window on left click and hides when told to", function()
			local w = S.login()
			local button = S.named(w, "AzerothOracleMinimapButton")
			assert.is_not_nil(button)
			assert.is_true(button:IsShown())
			button._scripts.OnClick(button, "LeftButton")
			assert.is_true(w.ns.UI.Window.isShown())
			local w2 = S.login(nil, { settings = { minimap = { hide = true, angle = 90 } } })
			assert.is_false(S.named(w2, "AzerothOracleMinimapButton"):IsShown())
		end)

		it("right click copies the snapshot", function()
			local w = S.login()
			local button = S.named(w, "AzerothOracleMinimapButton")
			button._scripts.OnClick(button, "RightButton")
			assert.is_truthy(S.named(w, "AzerothOracleCopyFrameEdit"):GetText():find("^AO1%.snap%."))
		end)

		it("the addon compartment click toggles the window", function()
			local w = S.login()
			w.env.AzerothOracle_OnCompartmentClick()
			assert.is_true(w.ns.UI.Window.isShown())
		end)

		it("hovering shows the name and what each mouse action does", function()
			local w = S.login()
			local button = S.named(w, "AzerothOracleMinimapButton")
			button:Hover()
			assert.is_true(w.tooltip.shown)
			assert.are.equal(button, w.tooltip.owner)
			assert.are.equal("ANCHOR_LEFT", w.tooltip.anchor)
			assert.are.same({ "Azeroth Oracle", "Left-click: open", "Right-click: copy your character snapshot",
				"Drag: move" }, w.tooltip.lines)
			button:Unhover()
			assert.is_false(w.tooltip.shown)
		end)

		it("the addon compartment entry shows a tooltip on hover (TOC AddonCompartmentFuncOnEnter/OnLeave)", function()
			local w = S.login()
			local entry = w.env.CreateFrame("Button", nil, w.env.UIParent)
			w.env.AzerothOracle_OnCompartmentEnter("AzerothOracle", entry)
			assert.is_true(w.tooltip.shown)
			assert.are.equal(entry, w.tooltip.owner)
			assert.are.same({ "Azeroth Oracle", "Click: open" }, w.tooltip.lines)
			w.env.AzerothOracle_OnCompartmentLeave("AzerothOracle", entry)
			assert.is_false(w.tooltip.shown)
			local toc = require("tests.lua.helper").readFile("AzerothOracle/AzerothOracle.toc")
			assert.is_truthy(toc:find("## AddonCompartmentFuncOnEnter: AzerothOracle_OnCompartmentEnter\n", 1, true))
			assert.is_truthy(toc:find("## AddonCompartmentFuncOnLeave: AzerothOracle_OnCompartmentLeave\n", 1, true))
		end)
	end)

	describe("data loader", function()
		it("loads the data addon on first use and not before", function()
			local w = S.login()
			assert.is_nil(w.ns.DataLoader.peek())
			assert.is_table(w.ns.DataLoader.load())
			assert.is_table(w.ns.DataLoader.peek())
			assert.is_true(w.ns.DataLoader.status().loaded)
		end)

		it("reports a missing data addon with a reason and tries again next time", function()
			local w = S.login({ data = "missing" })
			local data, why = w.ns.DataLoader.load()
			assert.is_nil(data)
			assert.is_truthy(why:find("did not load", 1, true))
			assert.is_false(w.ns.DataLoader.status().loaded)
			w.dataMode = "mini"
			assert.is_table(w.ns.DataLoader.load())
		end)

		it("warns once when the data is older than the client", function()
			local w = S.login()
			w.state.build = "99999"
			w.ns.DataLoader.load()
			assert.is_true(S.printedContains(w, "this addon's data is from build"))
			assert.is_true(#w.ns.DataLoader.warnings() >= 1)
			local n = #w.printed
			w.ns.DataLoader.load()
			assert.are.equal(n, #w.printed)
		end)
	end)

	it("firing PLAYER_REGEN_DISABLED aborts the scan hook and the runner", function()
		local w = S.login()
		local reason
		w.ns.Scan.abort = function(r) reason = r end
		w:fire("PLAYER_REGEN_DISABLED")
		assert.are.equal("combat", reason)
	end)

	it("a world with the auction extension absent still loads", function()
		assert.are.equal(0, wow.new({ extensions = { "tests.lua.stub.does_not_exist" } }).reloads)
	end)
end)
