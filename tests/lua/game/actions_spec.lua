local S = require("tests.lua.stub.support")

-- Card actions that reach other addons or the client's map: the Auctionator shopping list (9.5), the TomTom waypoint
-- (5.1, 7) and Show on map (9.5.1). Each runs only from a click and only through pcall.

local function listCard(w)
	local card = S.card(w, "Shopping", "profession")
	card.actions = {
		{ type = "auctionator_list", label = "Shopping list", requires = "Auctionator",
			data = { name = "Oracle: Blacksmithing 1-200", items = {
				{ name = "Rough Stone", qty = 12 }, { name = "Weak Flux", qty = 3 } } } },
	}
	return card
end

local function installAuctionator(w, extra)
	local log = { convert = {}, create = {} }
	local v1 = {
		ConvertToSearchString = function(caller, term)
			log.convert[#log.convert + 1] = { caller = caller, term = term }
			return '"' .. term.searchString .. '";;;;;;;;;;;;;' .. term.quantity
		end,
		CreateShoppingList = function(caller, name, strings)
			log.create[#log.create + 1] = { caller = caller, name = name, strings = strings }
		end,
	}
	for k, v in pairs(extra or {}) do
		v1[k] = v
	end
	w.env.Auctionator = { API = { v1 = v1 } }
	w.addons.Auctionator = true
	return log
end

describe("the Auctionator shopping list action", function()
	local w

	before_each(function()
		w = S.login()
	end)

	it("is hidden without Auctionator", function()
		w.ns.UI.Window.addCard(listCard(w), { show = true })
		assert.is_nil(S.cardButton(w, "Shopping list"))
	end)

	it("does nothing until the button is clicked, then creates the list once", function()
		local log = installAuctionator(w)
		w.ns.UI.Window.addCard(listCard(w), { show = true })
		w:run()
		assert.are.equal(0, #log.create)
		assert.are.equal(0, #log.convert)
		w:click(S.cardButton(w, "Shopping list"))
		assert.are.equal(1, #log.create)
		assert.are.equal("AzerothOracle", log.create[1].caller)
		assert.are.equal("Oracle: Blacksmithing 1-200", log.create[1].name)
		assert.are.equal(2, #log.create[1].strings)
		assert.are.same({ searchString = "Rough Stone", isExact = true, quantity = 12 }, log.convert[1].term)
		assert.are.equal("AzerothOracle", log.convert[1].caller)
		assert.is_true(S.printedContains(w, "shopping list \"Oracle: Blacksmithing 1-200\" created in Auctionator"))
	end)

	it("an error inside Auctionator is a chat line, not a Lua error", function()
		installAuctionator(w, { CreateShoppingList = function() error("list exploded") end })
		w.ns.UI.Window.addCard(listCard(w), { show = true })
		assert.has_no.errors(function()
			w:click(S.cardButton(w, "Shopping list"))
		end)
		assert.is_true(S.printedContains(w, "Auctionator did not accept the shopping list."))
	end)

	it("search strings that are nil, secret or not strings are left out; none left means no list", function()
		local log = installAuctionator(w, { ConvertToSearchString = function() return nil end })
		w.ns.UI.Window.addCard(listCard(w), { show = true })
		w:click(S.cardButton(w, "Shopping list"))
		assert.are.equal(0, #log.create)
		assert.is_true(S.printedContains(w, "the shopping list could not be built."))
		local log2 = installAuctionator(w, { ConvertToSearchString = function() return w:secret("x") end })
		w:click(S.cardButton(w, "Shopping list"))
		assert.are.equal(0, #log2.create)
	end)

	-- CreateShoppingList deletes a list of the same name first (Auctionator's ShoppingLists.lua), and a pasted or
	-- model-written card can name any list: the adapter only ever writes inside the "Oracle: " prefix.
	it("puts every list name inside the Oracle: prefix, so a user's own list is never replaced", function()
		local lists = { Herbs = { "Peacebloom (user)" } }
		local log = installAuctionator(w, {
			CreateShoppingList = function(_, name, strings)
				lists[name] = strings
			end,
		})
		assert.is_true(w.ns.Adapters.Auctionator.createList("Herbs", { { name = "Earthroot", qty = 5 } }))
		assert.are.same({ "Peacebloom (user)" }, lists.Herbs)
		assert.is_not_nil(lists["Oracle: Herbs"])
		assert.is_true(S.printedContains(w, "shopping list \"Oracle: Herbs\" created in Auctionator"))
		-- an Oracle list is replaced in place, not prefixed twice
		assert.is_true(w.ns.Adapters.Auctionator.createList("Oracle: Herbs", { { name = "Earthroot", qty = 6 } }))
		assert.is_nil(lists["Oracle: Oracle: Herbs"])
		assert.are.equal(1, #lists["Oracle: Herbs"])
		assert.are.equal(0, #log.create)
	end)

	it("never creates a list from a bad action", function()
		local log = installAuctionator(w)
		assert.is_false(w.ns.Adapters.Auctionator.createList("", { { name = "x", qty = 1 } }))
		assert.is_false(w.ns.Adapters.Auctionator.createList("name", "nope"))
		assert.are.equal(0, #log.create)
	end)

	it("is only run by a click: no event or slash command creates a list", function()
		local log = installAuctionator(w)
		w:fireAll()
		for _, c in ipairs({ "", "help", "scan", "copy", "blacksmithing 1-200", "lookup rough stone" }) do
			w:slash(c)
			w:run()
		end
		assert.are.equal(0, #log.create)
	end)
end)

describe("the TomTom waypoint action", function()
	local w

	before_each(function()
		w = S.login()
	end)

	local function installTomTom()
		local calls = {}
		local tomtom = {}
		function tomtom.AddWaypoint(self, map, x, y, opts)
			calls[#calls + 1] = { self = self, map = map, x = x, y = y, opts = opts }
		end
		w.env.TomTom = tomtom
		w.addons.TomTom = true
		return calls, tomtom
	end

	it("converts the baked uiMap position (0..1000) exactly once: Core x10, the click divides by 10000", function()
		local calls, tomtom = installTomTom()
		S.run(w, "lookup", { kind = "npc", query = "grimand elmore" })
		w:run()
		local card = w.ns.UI.Window.cards()[1]
		local action
		for _, a in ipairs(card.actions) do
			if a.type == "tomtom_waypoint" then
				action = a
			end
		end
		assert.are.same(5160, action.data.x) -- baked x = 516 (51.6 percent), hundredths of a percent
		assert.are.same(1250, action.data.y)
		w:click(S.cardButton(w, action.label))
		assert.are.equal(1, #calls)
		assert.are.equal(tomtom, calls[1].self)
		assert.are.equal(1453, calls[1].map)
		assert.is_true(math.abs(calls[1].x - 0.516) < 1e-9)
		assert.is_true(math.abs(calls[1].y - 0.125) < 1e-9)
		assert.are.equal("Grimand Elmore", calls[1].opts.title)
	end)

	it("is hidden without TomTom and does nothing until clicked", function()
		local calls = installTomTom()
		S.run(w, "lookup", { kind = "npc", query = "grimand elmore" })
		w:run()
		assert.are.equal(0, #calls)
		w.addons.TomTom = nil
		w.ns.UI.Window.refresh()
		assert.is_nil(S.cardButton(w, "Waypoint: Grimand Elmore"))
	end)

	it("an error inside TomTom is a chat line, not a Lua error", function()
		local calls, tomtom = installTomTom()
		function tomtom.AddWaypoint() error("no map") end
		S.run(w, "lookup", { kind = "npc", query = "grimand elmore" })
		w:run()
		assert.has_no.errors(function()
			w:click(S.cardButton(w, "Waypoint: Grimand Elmore"))
		end)
		assert.are.equal(0, #calls)
		assert.is_true(S.printedContains(w, "that action failed"))
	end)
end)

describe("the Show on map action", function()
	local w

	before_each(function()
		w = S.login()
	end)

	local function ask()
		S.run(w, "lookup", { kind = "npc", query = "grimand elmore" })
		w:run()
		return w.ns.UI.Window.cards()[1]
	end

	it("is on the card before the TomTom waypoint and shows without TomTom and without OpenMap", function()
		local card = ask()
		assert.are.same({ "map_show", "tomtom_waypoint" }, S.actionTypes(card))
		assert.is_not_nil(S.cardButton(w, "Show on map: Grimand Elmore"))
		assert.is_nil(S.cardButton(w, "Waypoint: Grimand Elmore"))
	end)

	it("converts the baked uiMap position exactly once: Core x10, the click divides by 10000", function()
		ask()
		assert.are.same({}, w.mapCalls) -- nothing until the click
		w:click(S.cardButton(w, "Show on map: Grimand Elmore"))
		local point = w.state.map.waypoint
		assert.are.equal(1453, point.uiMapID)
		assert.is_true(math.abs(point.position.x - 0.516) < 1e-9)
		assert.is_true(math.abs(point.position.y - 0.125) < 1e-9)
		assert.is_true(w.state.map.tracked)
		assert.are.equal(1453, w.state.map.open)
	end)

	it("with OpenMap's stitched map the click also glides it to the spot", function()
		local om = w:installOpenMap()
		ask()
		w:click(S.cardButton(w, "Show on map: Grimand Elmore"))
		assert.is_true(math.abs(om.view.u - 0.3016) < 1e-9)
		assert.is_true(math.abs(om.view.v - 0.5125) < 1e-9)
		assert.are.equal("OpenMapAPI.ShowWorld", w.mapCalls[#w.mapCalls][1])
	end)

	it("sits beside the TomTom waypoint when TomTom is there, and each button does its own thing", function()
		local calls = {}
		w.env.TomTom = { AddWaypoint = function(_, map) calls[#calls + 1] = map end }
		w.addons.TomTom = true
		ask()
		assert.is_not_nil(S.cardButton(w, "Waypoint: Grimand Elmore"))
		w:click(S.cardButton(w, "Show on map: Grimand Elmore"))
		assert.are.equal(0, #calls)
		assert.are.equal(1453, w.state.map.open)
		w:click(S.cardButton(w, "Waypoint: Grimand Elmore"))
		assert.are.same({ 1453 }, calls)
	end)

	it("does nothing in combat but say so", function()
		ask()
		local button = S.cardButton(w, "Show on map: Grimand Elmore")
		w.state.combat = true
		w:click(button)
		assert.are.same({}, w.mapCalls)
		assert.is_nil(w.state.map.waypoint)
		assert.is_true(S.printedContains(w, "Azeroth Oracle: not in combat."))
	end)

	it("an error inside OpenMap is not a Lua error and the client's own steps still happen", function()
		local om = w:installOpenMap()
		om.raise.WorldFromMap = true
		ask()
		assert.has_no.errors(function()
			w:click(S.cardButton(w, "Show on map: Grimand Elmore"))
		end)
		assert.are.equal(1453, w.state.map.open)
		assert.is_false(S.printedContains(w, "that action failed"))
	end)

	-- A pasted or helper-written card keeps only its copy actions (5.1): the place could be invented.
	it("a pasted card's Show on map is dropped, as every action but copy", function()
		local card = S.card(w, "From the helper")
		card.actions[1] = { type = "map_show", label = "Show on map: Here",
			data = { title = "Here", map = 1429, x = 2500, y = 7500 } }
		local kind, payload = w.ns.Codec.decode(S.answerText(w, { cards = { card } }), "cards")
		assert.are.equal("cards", kind)
		w.ns.Ask.acceptAnswer(payload, "paste")
		assert.is_true(w:hasText("From the helper"))
		assert.is_nil(S.cardButton(w, "Show on map: Here"))
		assert.are.same({}, w.mapCalls)
		assert.is_nil(w.state.map.open)
		assert.is_nil(w.state.map.waypoint)
	end)
end)
