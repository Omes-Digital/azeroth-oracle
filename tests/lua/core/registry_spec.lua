local helper = require("tests.lua.helper")

describe("Registry", function()
	local ns, Registry, Cards, Json
	before_each(function()
		ns = helper.loadAddon(nil, helper.NO_TOOLS)
		Registry, Cards, Json = ns.Registry, ns.Cards, ns.Json
	end)

	local function goodCard(ctx)
		local card = Cards.new(ctx, "help", "Help")
		card.sections[1] = { lines = { "hello" } }
		card.sources[1] = { name = "Test" }
		return card
	end

	local function plan(params, run)
		return {
			name = "profession_plan",
			description = "Plan a profession.",
			host = "lua",
			params = params or {
				{ name = "profession", type = "string", required = true, description = "Profession name" },
				{ name = "target", type = "integer", minimum = 2, maximum = 350, description = "Target skill" },
			},
			run = run or function(ctx)
				return goodCard(ctx), { gold = 1.5 }
			end,
		}
	end

	it("registers a tool once and refuses a duplicate", function()
		assert.is_true(Registry.register(plan()))
		local ok, err = Registry.register(plan())
		assert.is_nil(ok)
		assert.are.equal("duplicate", err.code)
		assert.are.equal("profession_plan", Registry.get("profession_plan").name)
		assert.is_nil(Registry.get("nope"))
	end)

	it("refuses bad definitions and bad params", function()
		local cases = {
			{ "bad_def", { name = "Bad-Name", description = "d", host = "lua", run = print } },
			{ "bad_def", { name = "x", description = "", host = "lua", run = print } },
			{ "bad_def", { name = "x", description = "d", host = "web", run = print } },
			{ "bad_def", { name = "x", description = "d", host = "lua" } },
			{ "bad_def", { name = "x", description = "d", host = "companion", run = print } },
			{ "bad_params", { name = "x", description = "d", host = "lua", run = print,
				params = { { name = "a", type = "float", description = "d" } } } },
			{ "bad_params", { name = "x", description = "d", host = "lua", run = print,
				params = { { name = "a", type = "array", description = "d" } } } },
			{ "bad_params", { name = "x", description = "d", host = "lua", run = print,
				params = { { name = "a", type = "string" } } } },
			{ "bad_params", { name = "x", description = "d", host = "lua", run = print,
				params = { { name = "a", type = "integer", minimum = 5, maximum = 1, description = "d" } } } },
			{ "bad_params", { name = "x", description = "d", host = "lua", run = print,
				params = { { name = "a", type = "string", description = "d" }, { name = "a", type = "string",
					description = "d" } } } },
			{ "bad_params", { name = "x", description = "d", host = "lua", run = print,
				params = { { name = "a", type = "string", enum = { 1 }, description = "d" } } } },
		}
		for i, c in ipairs(cases) do
			local ok, err = Registry.register(c[2])
			assert.is_nil(ok, "case " .. i)
			assert.are.equal(c[1], err.code, "case " .. i)
		end
	end)

	it("lists tools by name with JSON Schema parameters (3.3)", function()
		assert.is_true(Registry.register(plan()))
		assert.is_true(Registry.register({
			name = "price_check", description = "Prices.", host = "lua", run = goodCard,
			params = { { name = "items", type = "array", items = "string", required = true, minimum = 1, maximum = 20,
				description = "Item names or ids" } },
		}))
		assert.is_true(Registry.register({
			name = "gear_upgrade", description = "Gear.", host = "lua", run = goodCard,
			params = { { name = "slot", type = "string", enum = { "head", "neck" }, description = "Slot" },
				{ name = "query", type = "string", minimum = 1, maximum = 80, description = "Q" } },
		}))
		assert.is_true(Registry.register({ name = "fetch_blizzard_news", description = "News.", host = "companion",
			params = { { name = "url", type = "string", required = true, description = "URL" } } }))
		assert.is_true(Registry.register({ name = "what_next", description = "Next.", host = "lua", run = goodCard }))
		assert.are.equal(
			'[{"description":"News.","host":"companion","name":"fetch_blizzard_news","parameters":{"additionalProperties":false,'
			.. '"properties":{"url":{"description":"URL","type":"string"}},"required":["url"],"type":"object"}},'
			.. '{"description":"Gear.","host":"lua","name":"gear_upgrade","parameters":{"additionalProperties":false,'
			.. '"properties":{"query":{"description":"Q","maxLength":80,"minLength":1,"type":"string"},'
			.. '"slot":{"description":"Slot","enum":["head","neck"],"type":"string"}},"required":[],"type":"object"}},'
			.. '{"description":"Prices.","host":"lua","name":"price_check","parameters":{"additionalProperties":false,'
			.. '"properties":{"items":{"description":"Item names or ids","items":{"type":"string"},"maxItems":20,'
			.. '"minItems":1,"type":"array"}},"required":["items"],"type":"object"}},'
			.. '{"description":"Plan a profession.","host":"lua","name":"profession_plan","parameters":'
			.. '{"additionalProperties":false,"properties":{"profession":{"description":"Profession name","type":"string"},'
			.. '"target":{"description":"Target skill","maximum":350,"minimum":2,"type":"integer"}},'
			.. '"required":["profession"],"type":"object"}},'
			.. '{"description":"Next.","host":"lua","name":"what_next","parameters":{"additionalProperties":false,'
			.. '"properties":{},"required":[],"type":"object"}}]',
			Json.encode(Registry.list()))
	end)

	it("validates args with the same bounds, JSON Pointer paths", function()
		assert.is_true(Registry.register(plan()))
		assert.is_true(Registry.register({
			name = "price_check", description = "Prices.", host = "lua", run = goodCard,
			params = { { name = "items", type = "array", items = "string", required = true, minimum = 1, maximum = 2,
				description = "Items" }, { name = "q", type = "string", maximum = 3, description = "Q" } },
		}))
		local function paths(name, args)
			local ok, errors = Registry.validateArgs(name, args)
			local out = {}
			for _, e in ipairs(errors) do
				out[#out + 1] = e.path
			end
			return ok, out
		end
		assert.are.same({ true, {} }, { paths("profession_plan", { profession = "Mining", target = 350 }) })
		assert.are.same({ false, { "/profession" } }, { paths("profession_plan", Json.object({})) })
		assert.are.same({ false, { "/target" } }, { paths("profession_plan", { profession = "Mining", target = 351 }) })
		assert.are.same({ false, { "/target" } }, { paths("profession_plan", { profession = "Mining", target = 2.5 }) })
		assert.are.same({ false, { "/extra" } }, { paths("profession_plan", { profession = "Mining", extra = 1 }) })
		assert.are.same({ false, { "/items" } }, { paths("price_check", { items = {} }) })
		assert.are.same({ false, { "/items" } }, { paths("price_check", { items = { "a", "b", "c" } }) })
		assert.are.same({ false, { "/items/1" } }, { paths("price_check", { items = { "a", 2 } }) })
		assert.are.same({ false, { "/items" } }, { paths("price_check", { items = Json.object({}) }) })
		-- string bounds count code points: 3 two-byte characters pass, 4 fail
		assert.are.same({ true, {} }, { paths("price_check", { items = { "a" }, q = "\195\169\195\169\195\169" }) })
		assert.are.same({ false, { "/q" } }, { paths("price_check", { items = { "a" }, q = "abcd" }) })
		assert.are.same({ false, { "" } }, { paths("nope", {}) })
		assert.are.same({ false, { "" } }, { paths("price_check", { 1, 2 }) })
	end)

	describe("run", function()
		it("returns the tool's card and data", function()
			assert.is_true(Registry.register(plan()))
			local card, data = Registry.run(helper.ctx(ns), "profession_plan", { profession = "Mining" })
			assert.are.equal("help", card.kind)
			assert.are.same({ gold = 1.5 }, data)
		end)

		it("turns invalid args, unknown tools and companion tools into Cards.fail", function()
			assert.is_true(Registry.register(plan()))
			assert.is_true(Registry.register({ name = "fetch_blizzard_news", description = "News.", host = "companion" }))
			local ctx = helper.ctx(ns, { data = false })
			for _, call in ipairs({
				{ "profession_plan", { target = 3 } },
				{ "nope", {} },
				{ "fetch_blizzard_news", {} },
			}) do
				local card, data = Registry.run(ctx, call[1], call[2])
				assert.are.equal("error", card.kind)
				assert.is_nil(data)
				assert.is_true((Cards.validate(card)))
			end
		end)

		it("turns a tool error into Cards.fail", function()
			assert.is_true(Registry.register(plan(nil, function()
				error("kaput")
			end)))
			local card = Registry.run(helper.ctx(ns), "profession_plan", { profession = "Mining" })
			assert.are.equal("error", card.kind)
			assert.is_truthy(card.sections[1].lines[1]:find("kaput", 1, true))
		end)

		it("turns an invalid card into Cards.fail, also with ctx.data = nil", function()
			assert.is_true(Registry.register(plan(nil, function(ctx)
				local card = Cards.new(ctx, "help", "No sources") -- the tool forgot its source
				card.sections[1] = { lines = { "x" } }
				return card, { kept = false }
			end)))
			local ctx = helper.ctx(ns, { data = false })
			local card, data = Registry.run(ctx, "profession_plan", { profession = "Mining" })
			assert.are.equal("error", card.kind)
			assert.is_nil(data)
			assert.is_true((Cards.validate(card)))
			assert.is_truthy(card.sections[1].lines[1]:find("/sources", 1, true))
		end)

		it("turns a card with a reference cycle into Cards.fail instead of raising", function()
			assert.is_true(Registry.register(plan(nil, function(ctx)
				local card = goodCard(ctx)
				local s = { heading = "h" }
				s.columns = { s, s }
				card.sections[2] = s
				return card
			end)))
			local ok, card, data = pcall(Registry.run, helper.ctx(ns), "profession_plan", { profession = "Mining" })
			assert.is_true(ok, tostring(card))
			assert.are.equal("error", card.kind)
			assert.is_nil(data)
			assert.is_true((Cards.validate(card)))
		end)

		it("turns a missing card and a foreign yield into Cards.fail", function()
			assert.is_true(Registry.register(plan(nil, function()
				return nil
			end)))
			assert.are.equal("error", Registry.run(helper.ctx(ns), "profession_plan", { profession = "M" }).kind)
			local other = plan(nil, function()
				coroutine.yield("something else")
			end)
			other.name = "other_tool"
			assert.is_true(Registry.register(other))
			assert.are.equal("error", Registry.run(helper.ctx(ns), "other_tool", { profession = "M" }).kind)
		end)

		it("resumes through checkpoint yields when not itself in a coroutine", function()
			assert.is_true(Registry.register(plan(nil, function(ctx)
				for _ = 1, 10 do
					ctx.checkpoint()
				end
				return goodCard(ctx)
			end)))
			local ctx = helper.ctx(ns, {
				checkpoint = function()
					coroutine.yield(Registry.YIELD)
				end,
			})
			assert.are.equal("help", Registry.run(ctx, "profession_plan", { profession = "Mining" }).kind)
		end)
	end)
end)
