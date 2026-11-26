local helper = require("tests.lua.helper")

-- Every example of contract section 10 (and the extra edge cases) from tests/fixtures/parser-cases.json, parsed with
-- data-mini (professions Blacksmithing, Tailoring, Leatherworking, Mining).
describe("Parser", function()
	local ns = helper.loadAddon()
	local data = helper.dataMini()
	local cases = helper.readJson(ns, "tests/fixtures/parser-cases.json")

	it("has the 37 examples of section 10 at least", function()
		assert.is_true(#cases >= 37)
	end)

	for _, case in ipairs(cases) do
		it(string.format("%q", case.text), function()
			local result = ns.Parser.parse(case.text, data)
			assert.are.equal(helper.canon(ns, case.expect), helper.canon(ns, result))
		end)
	end

	it("always returns args as a marked object, so empty args encode as {}", function()
		local result = ns.Parser.parse("what now", data)
		assert.are.equal('{"args":{},"tool":"what_next"}', helper.canon(ns, result))
	end)

	it("returns unknown for non-string input and never raises", function()
		assert.are.same({ unknown = true }, ns.Parser.parse(nil, data))
		assert.are.same({ unknown = true }, ns.Parser.parse(42))
	end)

	it("recognises the short profession words without data", function()
		local result = ns.Parser.parse("bs to 300")
		assert.are.equal('{"args":{"profession":"Blacksmithing","target":300},"tool":"profession_plan"}',
			helper.canon(ns, result))
		assert.are.same({ unknown = true }, ns.Parser.parse("mining to 300"))
	end)

	it("produces args every registered parameter check would accept for the shipped examples", function()
		-- the parser only emits the 3.3 parameter names
		local allowed = {
			profession_plan = { profession = true, target = true, from = true },
			gear_upgrade = { slot = true, role = true },
			what_next = {},
			price_check = { items = true },
			sell_advice = { items = true, scope = true },
			craft_profit = { profession = true },
			lookup = { query = true, kind = true },
			spells_to_train = { level = true, class = true },
			character_snapshot = {},
			guide_check = {},
		}
		for _, case in ipairs(cases) do
			local r = ns.Parser.parse(case.text, data)
			if r.tool then
				assert.is_table(allowed[r.tool], r.tool)
				for k in pairs(r.args) do
					assert.is_true(allowed[r.tool][k], r.tool .. "." .. k)
				end
			end
		end
	end)

	describe("never emits args its own target tool rejects", function()
		local long = "What is the fastest way to get from Stormwind to Ironforge for a level 10 human paladin "
			.. "without a flight path?"
		local inputs = {
			long,
			"Where can I find a good place to farm linen cloth and silver ore at level 25 as an Alliance warrior please",
			"blacksmithing 300-375",
			"mining to 1",
			"blacksmithing to 99999999999999999999999",
			"blacksmithing from 400 to 500",
			"blacksmithing 99999999999999999999-5",
		}
		local many = {}
		for i = 1, 21 do
			many[i] = "item" .. i
		end
		inputs[#inputs + 1] = "price of " .. table.concat(many, ", ")

		for _, text in ipairs(inputs) do
			it(string.format("%q", text), function()
				local r = ns.Parser.parse(text, data)
				if r.tool then
					local ok, errors = ns.Registry.validateArgs(r.tool, r.args)
					assert.is_true(ok, errors and errors[1] and (errors[1].path .. " " .. errors[1].message) or "")
				end
			end)
		end

		it("holds for every shipped example", function()
			for _, case in ipairs(cases) do
				local r = ns.Parser.parse(case.text, data)
				if r.tool then
					assert.is_true((ns.Registry.validateArgs(r.tool, r.args)), case.text)
				end
			end
		end)
	end)
end)

-- Rule 2a against the real data, which has the professions data-mini lacks (Skinning, First Aid, Engineering):
-- a strong trigger takes a text whose item name holds a profession, gear, training or what-next word; a weak
-- one leaves such a text to the later rules.
describe("Parser rule 2a with every profession (10)", function()
	local ns = helper.loadAddon()
	local data = helper.loadData(helper.root .. "/AzerothOracle_Data")

	local function advice(...)
		local items = { ... }
		if #items == 0 then
			return '{"args":{},"tool":"sell_advice"}'
		end
		return '{"args":{"items":["' .. table.concat(items, '","') .. '"]},"tool":"sell_advice"}'
	end
	local function plan(profession, target)
		return '{"args":{"profession":"' .. profession .. '"' .. (target and ',"target":' .. target or "")
			.. '},"tool":"profession_plan"}'
	end
	local GEAR, NEXT, TRAIN = '{"args":{},"tool":"gear_upgrade"}', '{"args":{},"tool":"what_next"}',
		'{"args":{},"tool":"spells_to_train"}'

	local STRONG = {
		-- a start that is plainly about a listing
		{ "sell price of mining pick", advice("mining pick") },
		{ "price my skinning knife", advice("skinning knife") },
		{ "sell price of training sword", advice("training sword") },
		{ "sell price of gear", advice("gear") },
		{ "sell price of engineering bag", advice("engineering bag") },
		{ "price my upgrade", advice("upgrade") },
		-- "should i sell ... for" and "what should i list ... for"
		{ "what should I sell my old gear for", advice("old gear") },
		{ "what should I sell my mining pick for", advice("mining pick") },
		{ "how much should I sell mining pick for", advice("mining pick") },
		{ "what should i sell next level gear for", advice("next level gear") },
		{ "what should I list my mining pick for", advice("mining pick") },
		-- a word that means the player's own auctions, before any other word
		{ "undercut my first aid bandages", advice() },
		{ "undercut gear", advice() },
		{ "my auctions in tailoring", advice() },
		{ "my listings of mining picks", advice() },
		{ "my skinning knife listings", advice() },
		{ "show my two training listings", advice() },
	}
	for _, case in ipairs(STRONG) do
		it(string.format("strong: %q", case[1]), function()
			assert.are.equal(case[2], helper.canon(ns, ns.Parser.parse(case[1], data)))
		end)
	end

	local WEAK = {
		-- the nine texts of review round 1 keep their routes
		{ "what should i sell to level blacksmithing", plan("Blacksmithing") },
		{ "what should i list first, leatherworking or tailoring", plan("Leatherworking") },
		{ "blacksmithing 1 to 300 undercut", plan("Blacksmithing", 300) },
		{ "upgrade for my auctions", GEAR },
		{ "what next after my auctions", NEXT },
		{ "train undercut", TRAIN },
		{ "level tailoring with my auctions", plan("Tailoring") },
		{ "gear upgrade undercut", GEAR },
		{ "what should i do next about my listings", NEXT },
		-- a weak start, or "what should i list" without its "for", leaves the text to the later rules
		{ "what should i sell to level skinning", plan("Skinning") },
		{ "what should i sell to train", TRAIN },
		{ "what should i list for first aid", plan("First Aid") },
		{ "what should i sell for gear", GEAR },
		-- three words between "my" and "listings" are no trigger
		{ "my first aid heavy bandage listings", plan("First Aid") },
		-- the rest bonus comes first (1b)
		{ "sell price of rested xp", '{"unknown":true}' },
	}
	for _, case in ipairs(WEAK) do
		it(string.format("weak or none: %q", case[1]), function()
			assert.are.equal(case[2], helper.canon(ns, ns.Parser.parse(case[1], data)))
		end)
	end
end)
