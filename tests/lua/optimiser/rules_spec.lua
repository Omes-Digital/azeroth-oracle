local helper = require("tests.lua.helper")

-- contracts 2.2: Rules.get, Rules.colour, Rules.DEFAULT and the two named rules.
describe("Rules #optimiser", function()
	local Rules
	before_each(function()
		Rules = helper.loadAddon().Rules
	end)

	it("defaults to classic-linear-v1", function()
		assert.equals("classic-linear-v1", Rules.DEFAULT)
		assert.is_function((Rules.get(Rules.DEFAULT)))
	end)

	it("returns nil and an error for an unknown rule", function()
		local rule, err = Rules.get("classic-linear")
		assert.is_nil(rule)
		assert.equals("unknown_rule", err.code)
		assert.is_string(err.message)
		local none, err2 = Rules.get(nil)
		assert.is_nil(none)
		assert.equals("unknown_rule", err2.code)
	end)

	it("colours by yellow, green start floor((y + g) / 2) and grey", function()
		-- y = 50, g = 90: green from 70
		assert.equals("orange", Rules.colour(50, 90, 1))
		assert.equals("orange", Rules.colour(50, 90, 49))
		assert.equals("yellow", Rules.colour(50, 90, 50))
		assert.equals("yellow", Rules.colour(50, 90, 69))
		assert.equals("green", Rules.colour(50, 90, 70))
		assert.equals("green", Rules.colour(50, 90, 89))
		assert.equals("grey", Rules.colour(50, 90, 90))
		assert.equals("grey", Rules.colour(50, 90, 300))
		-- odd sum: y = 15, g = 55 -> green from floor(35) = 35; y = 16, g = 55 -> floor(35.5) = 35
		assert.equals("yellow", Rules.colour(16, 55, 34))
		assert.equals("green", Rules.colour(16, 55, 35))
	end)

	it("classic-linear-v1: 1 below yellow, (g - skill) / (g - y) up to grey, 0 from grey", function()
		local chance = Rules.get("classic-linear-v1")
		local recipe = { id = 3326, yellow = 50, grey = 90, skillUps = 1 }
		assert.equals(1, chance(recipe, 1))
		assert.equals(1, chance(recipe, 49))
		assert.equals(1, chance(recipe, 50))
		assert.equals(0.5, chance(recipe, 70))
		assert.equals(1 / 40, chance(recipe, 89))
		assert.equals(0, chance(recipe, 90))
		assert.equals(0, chance(recipe, 200))
		assert.near(30 / 40, chance(recipe, 60), 1e-15)
	end)

	it("classic-step-v1: orange 1, yellow 0.75, green 0.25, grey 0", function()
		local chance = Rules.get("classic-step-v1")
		local recipe = { id = 3326, yellow = 50, grey = 90, skillUps = 1 }
		assert.equals(1, chance(recipe, 49))
		assert.equals(0.75, chance(recipe, 50))
		assert.equals(0.75, chance(recipe, 69))
		assert.equals(0.25, chance(recipe, 70))
		assert.equals(0.25, chance(recipe, 89))
		assert.equals(0, chance(recipe, 90))
	end)

	it("reads the problem shape (yellow, grey), not the baked y and g", function()
		local chance = Rules.get("classic-linear-v1")
		assert.is_nil(chance({ y = 50, g = 90 }, 60))
		assert.is_nil((Rules.get("classic-step-v1")({ y = 50, g = 90 }, 60)))
	end)
end)
