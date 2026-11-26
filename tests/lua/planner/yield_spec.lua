local helper = require("tests.lua.helper")

-- Contract 2.1: no Core code calls ctx.checkpoint inside pcall, xpcall, a table.sort comparator or a string.gsub
-- callback. helper.lua51Pcall() makes the sandbox's pcall and xpcall call through a string.gsub callback, so a
-- checkpoint reached under one fails here the way it would in WoW's Lua 5.1. Each tool runs through Registry.run
-- inside a driving coroutine, with a checkpoint that yields on every call.
describe("planner tools under the Lua 5.1 pcall emulation", function()
	local ns, env, restore, snap, prices

	before_each(function()
		ns, env = helper.loadAddon()
		restore = helper.lua51Pcall(env)
		snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
		prices = helper.readJson(ns, "tests/fixtures/price-book-synthetic.json")
	end)
	after_each(function()
		restore()
	end)

	local ARGS = {
		character_snapshot = {},
		gear_upgrade = {},
		what_next = {},
		price_check = { items = { "bronze bar", "copper", "iron" } },
		lookup = { query = "e" },
		spells_to_train = { level = 60 },
		guide_check = {},
	}
	local ORDER = { "character_snapshot", "gear_upgrade", "what_next", "price_check", "lookup", "spells_to_train",
		"guide_check" }

	local function drive(ctx, name, args)
		local co = coroutine.create(function()
			return ns.Registry.run(ctx, name, args)
		end)
		local resumes = 0
		local ok, card, data = coroutine.resume(co)
		while ok and coroutine.status(co) == "suspended" do
			resumes = resumes + 1
			ok, card, data = coroutine.resume(co)
		end
		assert.is_true(ok, tostring(card))
		return card, data, resumes
	end

	local function firstLine(card)
		return tostring(card.sections[1].lines and card.sections[1].lines[1])
	end

	local function yieldingCtx(data)
		local calls = 0
		local ctx = helper.ctx(ns, {
			data = data,
			snapshot = snap,
			prices = prices,
			checkpoint = function()
				calls = calls + 1
				coroutine.yield(ns.Registry.YIELD)
			end,
		})
		return ctx, function()
			return calls
		end
	end

	it("the emulation is in effect", function()
		local ok, err = coroutine.wrap(function()
			return env.pcall(function()
				coroutine.yield(1)
			end)
		end)()
		assert.is_false(ok)
		assert.is_truthy(tostring(err):find("yield across", 1, true))
	end)

	it("returns the normal card, not an error, for every tool on data-mini", function()
		local data = helper.dataMini()
		for _, name in ipairs(ORDER) do
			local ctx = yieldingCtx(data)
			local card = drive(ctx, name, ns.Json.object(ARGS[name]))
			assert.are_not.equal("error", card.kind, name .. ": " .. firstLine(card))
			assert.is_true(ns.Cards.validate(card), name)
		end
	end)

	it("checkpoints in the long loops of the real data and still returns the normal card #integration", function()
		local data = helper.loadData(helper.root .. "/AzerothOracle_Data")
		for _, name in ipairs({ "gear_upgrade", "what_next", "price_check", "lookup" }) do
			local ctx, calls = yieldingCtx(data)
			local card, _, resumes = drive(ctx, name, ns.Json.object(ARGS[name]))
			assert.are_not.equal("error", card.kind, name .. ": " .. firstLine(card))
			assert.is_true(ns.Cards.validate(card), name)
			assert.is_true(calls() > 0, name .. " never reached the checkpoint")
			assert.are.equal(calls(), resumes, name)
		end
	end)

	it("does the same for lookups of each kind on the real data #integration", function()
		local data = helper.loadData(helper.root .. "/AzerothOracle_Data")
		for _, kind in ipairs({ "recipe", "item", "quest", "npc", "spell" }) do
			local ctx, calls = yieldingCtx(data)
			local card = drive(ctx, "lookup", ns.Json.object({ query = "a", kind = kind }))
			assert.are.equal("lookup", card.kind, kind)
			assert.is_true(calls() > 0 or kind == "spell", kind)
		end
	end)

	-- profession_plan: problem build, two solves under the default work budget, two simulations, the card.
	it("returns the profession_plan card, not an error, on data-mini", function()
		local data = helper.dataMini()
		for _, args in ipairs({ { profession = "Blacksmithing" }, { profession = "Blacksmithing", from = 1, target = 200 },
			{ profession = "Tailoring" } }) do
			local ctx = yieldingCtx(data)
			local card = drive(ctx, "profession_plan", ns.Json.object(args))
			assert.are_not.equal("error", card.kind, firstLine(card))
			assert.is_true(ns.Cards.validate(card))
		end
		local card = drive(yieldingCtx(data), "profession_plan", ns.Json.object({ profession = "Blacksmithing" }))
		assert.are.equal("profession", card.kind)
	end)

	it("checkpoints through a full profession_plan on the real data and still returns the card #integration", function()
		local data = helper.loadData(helper.root .. "/AzerothOracle_Data")
		-- Tailoring 1 to 120 has no plan on this book (110 to 120 is infeasible), which the game's budget cannot
		-- prove from 1: the answer is a missing card that says so, after the budget, not an error or a hang.
		for _, case in ipairs({ { "profession", { profession = "Blacksmithing" } },
			{ "profession", { profession = "Leatherworking", from = 150 } },
			{ "missing", { profession = "Tailoring", from = 1, target = 120 } } }) do
			local args = case[2]
			local ctx, calls = yieldingCtx(data)
			ctx.host = "game"
			local card, _, resumes = drive(ctx, "profession_plan", ns.Json.object(args))
			assert.are.equal(case[1], card.kind, args.profession .. ": " .. firstLine(card))
			assert.is_true(ns.Cards.validate(card), args.profession)
			assert.is_true(calls() > 0, args.profession .. " never reached the checkpoint")
			assert.are.equal(calls(), resumes, args.profession)
		end
	end)

	-- The game's checkpoint yields after 8 ms of work, so no stretch between two calls may be long. Counts Lua VM
	-- instructions between consecutive calls (a count hook, JIT off so it sees every instruction) through a whole
	-- profession_plan on the game's budget: problem build, both solves, both simulations and the card. Before the
	-- checkpoints of review finding 6 the longest stretch here was several million instructions.
	it("never runs long between two checkpoint calls in a full profession_plan #integration", function()
		local MAX_GAP, TICK = 150000, 100
		local data = helper.loadData(helper.root .. "/AzerothOracle_Data")
		local count, maxGap, calls = 0, 0, 0
		local ctx = helper.ctx(ns, { data = data, snapshot = snap, prices = prices, host = "game",
			checkpoint = function()
				calls = calls + 1
				if count > maxGap then
					maxGap = count
				end
				count = 0
			end })
		local jitWasOn = jit and jit.status()
		if jit then
			jit.off()
			jit.flush()
		end
		local hook, mask, n = debug.gethook()
		debug.sethook(function()
			count = count + TICK
		end, "", TICK)
		local ok, card = pcall(ns.Registry.run, ctx, "profession_plan",
			ns.Json.object({ profession = "Leatherworking", from = 1, target = 300 }))
		debug.sethook(hook, mask, n)
		if jitWasOn then
			jit.on()
		end
		assert.is_true(ok, tostring(card))
		if count > maxGap then
			maxGap = count
		end
		assert.are.equal("profession", card.kind, firstLine(card))
		assert.is_true(calls > 1000)
		assert.is_true(maxGap <= MAX_GAP, ("%d instructions between two checkpoint calls"):format(maxGap))
	end)
end)
