local S = require("tests.lua.stub.support")
local helper = require("tests.lua.helper")

-- What to craft to sell, in the game (contract 9.6, 11.11): the Home tile, its run from the panel and the line on
-- the Help card. The stub's profession window knows two Blacksmithing recipes; the prices are made up.

local PRICES = { prices = {
	[2835] = { DBMinBuyout = 10, DBMarket = 12 }, -- Rough Stone
	[2840] = { DBMinBuyout = 45, DBMarket = 60 }, -- Copper Bar
	[2851] = { DBMinBuyout = 1000, DBMarket = 1000, DBRegionSaleAvg = 900 }, -- Copper Chain Belt
	[2862] = { DBMinBuyout = 40, DBMarket = 40 }, -- Rough Sharpening Stone
} }

local FOUR = {
	{ name = "Blacksmithing", skill = 95, max = 150, skillLine = 164 },
	{ name = "Mining", skill = 80, max = 150, skillLine = 186 },
	{ name = "Tailoring", skill = 1, max = 75, skillLine = 197 },
	{ name = "Alchemy", skill = 10, max = 75, skillLine = 171 },
}

local function titles(w)
	local out = {}
	for _, t in ipairs(w.ns.UI.Window.quickAnswers()) do
		out[#out + 1] = t.title
	end
	return out
end

local function tile(w)
	for _, t in ipairs(w.ns.UI.Window.quickAnswers()) do
		if t.title == "Craft to sell" then
			return t
		end
	end
end

local function card(w)
	w:run(200)
	return w.ns.UI.Window.cards()[1]
end

describe("the Home tile for the craft comparison (9.6)", function()
	it("is there with TradeSkillMaster's prices and a crafting profession, after Worth selling", function()
		local w = S.login()
		assert.is_nil(tile(w))
		w:enableTSM(PRICES)
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Spells to train", "My auctions",
			"Worth selling", "Craft to sell", "My character" }, titles(w))
		local t = tile(w)
		assert.are.equal("Which of your recipes sell for more than they cost.", t.description)
		assert.is_string(t.icon)
		assert.is_nil(t.disabled)
	end)

	it("is not there without a profession that crafts", function()
		local w = S.login()
		w:enableTSM(PRICES)
		w.state.professions = {}
		assert.are.same({ "No crafting profession yet", "Gear upgrades", "What to do next", "Spells to train",
			"My auctions", "Worth selling", "My character" }, titles(w))
	end)

	it("asks TradeSkillMaster for no price to decide on the tile", function()
		local w = S.login()
		local t = w:enableTSM(PRICES)
		titles(w)
		assert.are.equal(0, t.count("GetCustomPriceValue"))
	end)

	it("takes the place of a profession tile, and gives way when the eight are full", function()
		local w = S.login()
		w.state.professions = FOUR
		w:enableTSM(PRICES)
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Spells to train", "My auctions",
			"Worth selling", "Craft to sell", "My character" }, titles(w))
		-- with the guide tile as well there are eight without it: the helper still runs the comparison
		w:enableRestedXP({ guide = { name = "A guide", steps = { { elements = {} }, { elements = {} } } }, current = 1 })
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Check my guide", "Spells to train",
			"My auctions", "Worth selling", "My character" }, titles(w))
		w.ns.Capture.readProfession()
		S.run(w, "craft_profit")
		assert.are.equal("Craft to sell", card(w).title)
	end)

	it("says to open the profession window while the recipes were never read", function()
		local w = S.login()
		w:enableTSM(PRICES)
		S.run(w, tile(w).tool)
		local c = card(w)
		assert.are.equal("missing", c.kind)
		assert.are.equal("Your recipes are not known yet", c.title)
		assert.are.same({ "I have not seen which recipes you know in Blacksmithing.",
			"Open your Blacksmithing window once, then ask again." }, c.sections[1].lines)
	end)

	it("runs the comparison on the recipes the profession window showed, with TSM's prices", function()
		local w = S.login()
		local t = w:enableTSM(PRICES)
		w.ns.Capture.readProfession()
		S.run(w, tile(w).tool)
		local c = card(w)
		assert.are.equal("Craft to sell", c.title)
		assert.are.equal("price", c.kind)
		assert.is_true(w.ns.Cards.validate(c))
		assert.are.equal("Blacksmithing: 2 known recipes", c.subtitle)
		assert.are.same({
			{ "Copper Chain Belt", "Copper Chain Belt", "2s 70c", "9s 99c", "about 6s 79c (71%)", "-" },
			{ "Rough Sharpening Stone", "Rough Sharpening Stone", "10c", "39c", "about 27c (72%)", "-" },
		}, c.sections[1].table.rows)
		assert.are.equal("Sells now", c.sections[1].heading)
		-- what the recipes make is priced with TSM's detail values, as the listing advice prices an item
		assert.is_true(t.count("GetCustomPriceValue", "DBRegionSaleAvg") >= 2, "the detail values were not asked")
		-- advice only: nothing that crafts, buys or posts, and no command to type
		assert.are.same({ "scan" }, S.actionTypes(c))
		assert.is_nil(helper.cardText(c):find("/oracle", 1, true))
		assert.are.same({}, w.ns.Safe.undeclared())
	end)
end)

describe("the Help card", function()
	it("names the Craft to sell tile and the question box, not a command", function()
		local w = S.login()
		w:slash("help")
		assert.is_true(w:hasText("Home, Craft to sell  compares what your recipes cost to make with what their items "
			.. "sell for (needs TradeSkillMaster). Or ask in the question box: what should I craft to sell"))
		for _, text in ipairs(w:allText()) do
			assert.is_nil(text:find("/oracle craft", 1, true))
		end
	end)
end)
