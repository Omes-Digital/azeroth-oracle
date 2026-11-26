local helper = require("tests.lua.helper")

describe("Cards", function()
	local ns, Cards
	before_each(function()
		ns = helper.loadAddon()
		Cards = ns.Cards
	end)

	local function assertValid(card)
		local ok, errors = Cards.validate(card)
		local msg = {}
		for _, e in ipairs(errors) do
			msg[#msg + 1] = e.path .. " " .. e.message
		end
		assert.is_true(ok, table.concat(msg, "; "))
	end

	it("new() starts a card with v, kind, title, at and empty lists", function()
		local card = Cards.new({ now = 42 }, "price", "Prices")
		assert.are.equal(1, card.v)
		assert.are.equal("price", card.kind)
		assert.are.equal("Prices", card.title)
		assert.are.equal(42, card.at)
		assert.are.equal('{"actions":[],"at":42,"kind":"price","sections":[],"sources":[],"title":"Prices","v":1,'
			.. '"warnings":[]}', ns.Json.encode(card))
		-- the tool adds a source
		card.sources[1] = { name = "Test" }
		assertValid(card)
	end)

	describe("addRef()", function()
		local function fresh()
			local card = Cards.new({ now = 42 }, "lookup", "Refs")
			card.sources[1] = { name = "Test" }
			return card
		end

		it("adds the array lazily as a JSON array and keeps the card valid", function()
			local card = fresh()
			assert.is_nil(card.refs)
			assert.is_true(Cards.addRef(card, "item", 2841, "Bronze Bar", 1))
			assert.is_true(Cards.addRef(card, "spell", 2018, "Blacksmithing", 3)) -- quality dropped on a spell
			assert.are.same({ { type = "item", id = 2841, name = "Bronze Bar", quality = 1 },
				{ type = "spell", id = 2018, name = "Blacksmithing" } }, card.refs)
			assertValid(card)
			assert.is_truthy(ns.Json.encode(card):find('"refs":[{', 1, true))
		end)

		it("keeps the first entry per (type, name) and allows the same name under another type", function()
			local card = fresh()
			assert.is_true(Cards.addRef(card, "item", 1, "Same"))
			assert.is_false(Cards.addRef(card, "item", 2, "Same", 4))
			assert.is_true(Cards.addRef(card, "spell", 3, "Same"))
			assert.are.equal(2, #card.refs)
			assert.are.equal(1, card.refs[1].id)
			assert.is_nil(card.refs[1].quality)
		end)

		it("keeps the first 200 and stays valid", function()
			local card = fresh()
			for i = 1, 250 do
				Cards.addRef(card, "item", i, "Item " .. i)
			end
			assert.are.equal(200, #card.refs)
			assert.are.equal("Item 200", card.refs[200].name)
			assertValid(card)
		end)

		it("skips input the schema would reject and never creates an empty array", function()
			local card = fresh()
			assert.is_false(Cards.addRef(card, "npc", 1, "X"))
			assert.is_false(Cards.addRef(card, "item", 0, "X"))
			assert.is_false(Cards.addRef(card, "item", 2147483648, "X"))
			assert.is_false(Cards.addRef(card, "item", 1.5, "X"))
			assert.is_false(Cards.addRef(card, "item", 1, ""))
			assert.is_false(Cards.addRef(card, "item", 1, "a\nb"))
			assert.is_false(Cards.addRef(card, "item", 1, string.rep("x", 121)))
			assert.is_false(Cards.addRef(card, "item", 1, nil))
			assert.is_nil(card.refs)
			assert.is_true(Cards.addRef(card, "item", 1, "X", 9)) -- bad quality dropped, ref kept
			assert.is_nil(card.refs[1].quality)
			assertValid(card)
		end)
	end)

	it("dataSource() names the client tables and their build, or nil without data", function()
		local data = helper.dataMini()
		assert.are.same({ name = "Client tables (wago.tools)", build = "1.60.1.70959" }, Cards.dataSource({ data = data }))
		assert.is_nil(Cards.dataSource({ data = nil }))
		assert.is_nil(Cards.dataSource({ data = {} }))
	end)

	it("missing() and fail() are valid with ctx.data = nil and carry the built-in source", function()
		local ctx = helper.ctx(ns, { data = false })
		assert.is_nil(ctx.data)
		local m = Cards.missing(ctx, "No snapshot", "I have not seen your character yet.", "Type /reload.")
		assertValid(m)
		assert.are.equal("missing", m.kind)
		assert.are.equal(1, #m.sections)
		assert.are.same({ { name = "Azeroth Oracle", note = "Built-in answer" } }, m.sources)
		local f = Cards.fail(ctx, "boom")
		assertValid(f)
		assert.are.equal("error", f.kind)
		assert.are.same({ { name = "Azeroth Oracle", note = "Built-in answer" } }, f.sources)
	end)

	it("missing() and fail() add the data source after the built-in one when data is loaded", function()
		local ctx = helper.ctx(ns, { data = helper.dataMini() })
		local f = Cards.fail(ctx, "boom")
		assertValid(f)
		assert.are.equal("Azeroth Oracle", f.sources[1].name)
		assert.are.equal("Client tables (wago.tools)", f.sources[2].name)
	end)

	it("fail() cuts the message to 400 code points", function()
		local msg = string.rep("\195\169", 500)
		local f = Cards.fail(helper.ctx(ns), msg)
		assertValid(f)
		assert.are.equal(400, ns.Util.utf8Len(f.sections[1].lines[1]))
	end)

	it("missing() and fail() stay valid on hostile input", function()
		local weird = setmetatable({}, { __tostring = function()
			error("no")
		end })
		local ctxs = { n = 5, nil, {}, { now = "soon" }, { now = -1 }, { now = 1.5, data = { meta = 1 } } }
		for i = 1, ctxs.n do
			local ctx = ctxs[i]
			assertValid(Cards.fail(ctx, nil))
			assertValid(Cards.fail(ctx, "\255\0bad\nbytes"))
			assertValid(Cards.fail(ctx, weird))
			assertValid(Cards.missing(ctx, nil, nil, nil))
			assertValid(Cards.missing(ctx, string.rep("t", 500), "\n\t", string.rep("x", 1000)))
			assertValid(Cards.missing(ctx, "", "", ""))
		end
	end)
end)
