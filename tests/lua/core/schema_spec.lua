local helper = require("tests.lua.helper")

-- Fixture files tests/fixtures/cards/{valid,invalid}-*.json hold {value, expectPath?, schema?}; schema defaults to
-- "card". An invalid fixture passes when expectPath is among the returned error paths (rule 4.9).
local function cardFixtures()
	local names = {}
	local p = io.popen("ls tests/fixtures/cards")
	for name in p:lines() do
		if name:match("%.json$") then
			names[#names + 1] = name
		end
	end
	p:close()
	table.sort(names)
	return names
end

local function paths(errors)
	local out = {}
	for _, e in ipairs(errors) do
		out[#out + 1] = e.path
	end
	return out
end

local function contains(list, x)
	for _, v in ipairs(list) do
		if v == x then
			return true
		end
	end
	return false
end

describe("Schema", function()
	local ns, Schema, Json
	before_each(function()
		ns = helper.loadAddon()
		Schema, Json = ns.Schema, ns.Json
	end)

	describe("fixtures in tests/fixtures/cards", function()
		local names = cardFixtures()
		it("has both valid and invalid fixtures", function()
			local v, i = 0, 0
			for _, n in ipairs(names) do
				if n:match("^valid%-") then
					v = v + 1
				elseif n:match("^invalid%-") then
					i = i + 1
				end
			end
			assert.is_true(v >= 10 and i >= 20)
		end)
		for _, name in ipairs(names) do
			it(name, function()
				local f = helper.readJson(ns, "tests/fixtures/cards/" .. name)
				local ok, errors = Schema.validate(f.schema or "card", f.value)
				if name:match("^valid%-") then
					assert.are.same({}, paths(errors))
					assert.is_true(ok)
				else
					assert.is_false(ok)
					assert.is_true(contains(paths(errors), f.expectPath),
						"expected " .. tostring(f.expectPath) .. " among " .. table.concat(paths(errors), ", "))
				end
			end)
		end
	end)

	it("counts title length in code points: 120 non-ASCII code points pass, 121 fail", function()
		local t120 = string.rep("\195\169\240\159\152\128a", 40)
		local card = helper.readJson(ns, "tests/fixtures/cards/valid-card-example.json").value
		card.title = t120
		assert.is_true((Schema.validate("card", card)))
		card.title = t120 .. "\240\159\144\137"
		local ok, errors = Schema.validate("card", card)
		assert.is_false(ok)
		assert.are.equal("/title", errors[1].path)
	end)

	it("accepts the kinds training and pending and the actions ask_reload and load_answer", function()
		for _, name in ipairs({ "valid-card-training", "valid-card-pending", "valid-card-ask-reload" }) do
			local f = helper.readJson(ns, "tests/fixtures/cards/" .. name .. ".json")
			assert.is_true((Schema.validate("card", f.value)), name)
		end
	end)

	it("accepts answer.questionId only in the id pattern", function()
		local f = helper.readJson(ns, "tests/fixtures/cards/valid-answer-question-id.json")
		assert.is_true((Schema.validate("answer", f.value)))
		f.value.questionId = "bad id with spaces"
		local ok, errors = Schema.validate("answer", f.value)
		assert.is_false(ok)
		assert.is_true(contains(paths(errors), "/questionId"))
	end)

	it("validates snapshot spells", function()
		local f = helper.readJson(ns, "tests/fixtures/cards/valid-snapshot-spells.json")
		assert.is_true((Schema.validate("snapshot", f.value)))
		f.value.spells.known[2] = "772"
		local ok, errors = Schema.validate("snapshot", f.value)
		assert.is_false(ok)
		assert.is_true(contains(paths(errors), "/spells/known/1"))
	end)

	it("accepts plain Lua tables as well as decoded ones", function()
		local card = {
			v = 1, kind = "help", title = "Help", at = 1, sections = {}, actions = {}, warnings = {},
			sources = { { name = "Azeroth Oracle" } },
		}
		assert.is_true((Schema.validate("card", card)))
	end)

	it("rejects an empty JSON object where an array belongs, and the null sentinel anywhere", function()
		local card = helper.readJson(ns, "tests/fixtures/cards/valid-card-example.json").value
		card.warnings = Json.object({})
		local ok, errors = Schema.validate("card", card)
		assert.is_false(ok)
		assert.are.equal("/warnings", errors[1].path)
		card.warnings = Json.array({})
		card.subtitle = Json.null
		ok, errors = Schema.validate("card", card)
		assert.is_false(ok)
		assert.are.equal("/subtitle", errors[1].path)
	end)

	it("collects every error, sorted by path", function()
		local ok, errors = Schema.validate("card", { v = 2, kind = "nope", at = -1 })
		assert.is_false(ok)
		assert.are.same({ "/actions", "/at", "/kind", "/sections", "/sources", "/title", "/v", "/warnings" },
			paths(errors))
	end)

	it("answers an unknown schema name with an error, without raising", function()
		local ok, errors = Schema.validate("nope", {})
		assert.is_false(ok)
		assert.are.equal("", errors[1].path)
		for _, bad in ipairs({ 1, "x", true, Json.null }) do
			local okBad = Schema.validate("card", bad)
			assert.is_false(okBad)
		end
	end)

	it("an ask may carry a price book, and only a valid one (9.8)", function()
		local ask = helper.readJson(ns, "tests/fixtures/codec/valid-ask.json")
		local q = ask.value or ask
		q.prices = { v = 1, at = 1795392000, realm = "Synthetic", faction = "Alliance",
			items = { { id = 2840, source = "scan", unit = 45, at = 1795392000, qty = 3 } } }
		local ok, errors = Schema.validate("ask", q)
		assert.is_true(ok, errors and errors[1] and errors[1].path)
		q.prices.items[1].unit = 0
		ok, errors = Schema.validate("ask", q)
		assert.is_false(ok)
		assert.is_true(contains(paths(errors), "/prices/items/0/unit"))
	end)

	it("an ask may carry a thread of one to four turns, each a question and an answer (9.8)", function()
		local q = helper.readJson(ns, "tests/fixtures/codec/valid-ask.json")
		q = q.value or q
		local function turnOf(i)
			return { question = "question " .. i, answer = "answer " .. i }
		end
		q.thread = { turnOf(1), turnOf(2), turnOf(3), turnOf(4) }
		local ok, errors = Schema.validate("ask", q)
		assert.is_true(ok, errors and errors[1] and errors[1].path)
		q.thread[5] = turnOf(5)
		assert.is_false((Schema.validate("ask", q)))
		q.thread = { { question = "q", answer = string.rep("a", 1501) } }
		ok, errors = Schema.validate("ask", q)
		assert.is_false(ok)
		assert.is_true(contains(paths(errors), "/thread/0/answer"))
		q.thread = { { question = "q" } }
		assert.is_false((Schema.validate("ask", q)))
		q.thread = Json.array({})
		assert.is_false((Schema.validate("ask", q)))
	end)

	it("answer lookups: up to four, a lower-case tool name and an object of args (9.8)", function()
		local function answer(lookups)
			return Json.decode(Json.encode({ v = 1, answerId = "aaaaaaaa", createdAt = 1795392000, build = "x",
				cards = { { v = 1, kind = "answer", title = "t", at = 1795392000, sections = { { lines = { "x" } } },
					actions = Json.array({}), sources = { { name = "x" } }, warnings = Json.array({}) } },
				lookups = lookups }))
		end
		local one = { tool = "price_check", args = { item = "Copper Bar" } }
		local ok, errors = Schema.validate("answer", answer({ one, { tool = "what_next", args = Json.object({}) } }))
		assert.is_true(ok, errors and errors[1] and errors[1].message)
		assert.is_false((Schema.validate("answer", answer({ one, one, one, one, one }))))
		assert.is_false((Schema.validate("answer", answer({ { tool = "Price Check", args = Json.object({}) } }))))
		assert.is_false((Schema.validate("answer", answer({ { tool = "price_check", args = { 1, 2 } } }))))
		assert.is_false((Schema.validate("answer", answer({ { tool = "price_check" } }))))
	end)
end)
