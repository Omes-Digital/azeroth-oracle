local S = require("tests.lua.stub.support")

-- Model first (9.8): every question and every lookup tile goes to the helper's model. The game answers nothing
-- itself; it runs the lookups the model names (lookups_spec).

local function paste()
	return S.login(nil, { v = 1, settings = { transport = "paste" } })
end

-- The question of the AO1.ask text in the copy box, or nil.
local function copiedQuestion(w)
	local edit = S.named(w, "AzerothOracleCopyFrameEdit")
	local text = edit and edit:GetText()
	if type(text) ~= "string" or not string.find(text, "^AO1%.ask%.") then
		return nil
	end
	local kind, payload = w.ns.Codec.decode(text, "ask")
	return kind and payload.question or nil
end

-- Counts every tool run and every parser call.
local function watch(w)
	local seen = { runs = 0, parses = 0 }
	local run, parse = w.ns.Runner.run, w.ns.Parser.parse
	w.ns.Runner.run = function(...)
		seen.runs = seen.runs + 1
		return run(...)
	end
	w.ns.Parser.parse = function(...)
		seen.parses = seen.parses + 1
		return parse(...)
	end
	return seen
end

describe("Model first (9.8)", function()
	it("a question typed in the box goes to the helper in copy and paste mode: the copy box opens with it", function()
		local w = paste()
		local seen = watch(w)
		w.ns.UI.Window.show()
		local box = S.named(w, "AzerothOracleFrameQuestion")
		box:SetText("how much is Bronze Bar")
		w.ns.UI.Window.askFromBox()
		assert.are.equal("how much is Bronze Bar", copiedQuestion(w))
		assert.are.equal(0, seen.runs)
		assert.are.equal(0, seen.parses)
	end)

	it("in reload mode a typed question gives the Ask card, whose click sends it", function()
		local w = S.login()
		local seen = watch(w)
		w:slash("where can I find copper ore")
		local card = w.ns.UI.Window.cards()[1]
		assert.are.equal("Ask the helper", card.title)
		assert.is_true(w:hasText("Ask sends this to the helper on your computer."))
		assert.is_false(w:hasText("built-in answers"))
		assert.are.equal(0, seen.runs)
		assert.are.equal(0, seen.parses)
	end)

	it("every Home example goes to the helper as its own words", function()
		for i, example in ipairs(S.login().ns.UI.Window.EXAMPLES) do
			local w = paste()
			local seen = watch(w)
			w:slash("")
			w:click(w.ns.UI.Window.homeWidgets().examples[i])
			assert.are.equal(example.text, copiedQuestion(w), example.text)
			assert.are.equal(0, seen.runs, example.text)
		end
	end)

	it("every tile of Home, Market and Character that ran a tool now sends a question in plain words", function()
		local w = paste()
		local seen = watch(w)
		local tiles = {}
		for _, t in ipairs(w.ns.UI.Window.quickAnswers()) do
			tiles[#tiles + 1] = t
		end
		for _, section in ipairs({ "market", "character" }) do
			for _, t in ipairs(w.ns.UI.Window.sectionTiles(section)) do
				tiles[#tiles + 1] = t
			end
		end
		local asked = 0
		for _, t in ipairs(tiles) do
			if t.question and not t.disabled then
				t.run()
				local q = copiedQuestion(w)
				assert.are.equal(t.question, q, t.title)
				assert.is_true(#q >= 8, t.title)
				asked = asked + 1
			end
		end
		assert.is_true(asked >= 4, "tiles that ask: " .. asked)
		assert.are.equal(0, seen.runs)
	end)

	it("the profession tile asks for a plan of that profession by its English name", function()
		local w = paste()
		for _, t in ipairs(w.ns.UI.Window.quickAnswers()) do
			if t.tool == "profession_plan" and not t.disabled then
				assert.is_truthy(string.find(t.question, "^Plan how I level %a"), t.question)
			end
		end
	end)

	it("box suggestions are offered without the parser", function()
		local w = paste()
		local seen = watch(w)
		w.ns.UI.Window.suggestPhrases(nil)
		assert.are.equal(0, seen.parses)
	end)

	it("a copied question carries the newest prices of the stored book, at most 100 (9.8)", function()
		local w = paste()
		local entries = {}
		for i = 1, 150 do
			entries[i] = { id = 1000 + i, source = "scan", unit = 10 + i, at = S.NOW - 1000 + i, qty = 2 }
		end
		assert(w.ns.PriceSources.save("Synthetic-Alliance", "Synthetic", "Alliance", entries, S.NOW))
		w.ns.Ask.copyOut("what is copper worth")
		local text = S.named(w, "AzerothOracleCopyFrameEdit"):GetText()
		local kind, payload = w.ns.Codec.decode(text, "ask")
		assert.are.equal("ask", kind)
		assert.are.equal(100, #payload.prices.items)
		local ids = {}
		for _, e in ipairs(payload.prices.items) do
			ids[e.id] = true
		end
		assert.is_true(ids[1150], "the newest is kept")
		assert.is_nil(ids[1001], "the oldest is cut")
		assert.are.equal("Synthetic", payload.prices.realm)
		assert.is_true((w.ns.Schema.validate("ask", payload)))
	end)

	it("a copied question without a stored book has no prices", function()
		local w = paste()
		w.ns.Ask.copyOut("what is copper worth")
		local _, payload = w.ns.Codec.decode(S.named(w, "AzerothOracleCopyFrameEdit"):GetText(), "ask")
		assert.are.equal("what is copper worth", payload.question)
		assert.is_nil(payload.prices)
	end)

	it("nothing in the game calls the parser", function()
		local p = io.popen("grep -rln 'Parser%.parse\\|Parser.parse' AzerothOracle/Game")
		local found = p:read("*a")
		p:close()
		assert.are.equal("", found)
	end)
end)
