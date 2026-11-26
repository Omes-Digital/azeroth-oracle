local helper = require("tests.lua.helper")

-- profession_plan for every profession of the real data from a low skill, with the synthetic price book and with
-- no prices at all. Each answer is a valid card (a plan, or a missing card naming what to scan), never an error,
-- and the host's default work budget keeps every call short. Both hosts' budgets are exercised.
describe("profession_plan for every profession #integration", function()
	local ns, data, prices

	setup(function()
		ns = helper.loadAddon()
		data = helper.loadData(helper.root .. "/AzerothOracle_Data")
		prices = helper.readJson(ns, "tests/fixtures/price-book-synthetic.json")
	end)

	local function names()
		local list = {}
		for _, p in pairs(data.professions) do
			if type(p) == "table" and type(p.name) == "string" then
				list[#list + 1] = p.name
			end
		end
		table.sort(list)
		return list
	end

	-- Both columns are plans of the same problem. "Lowest gold" never shows more gold than the "Fewest crafts"
	-- plan beside it, and "Fewest crafts" is never worse on its objective than the "Lowest gold" plan, even when a solve
	-- stopped on its budget; a stated lower bound stays below the plan.
	local function rel(x)
		return 1e-9 * math.max(1, math.abs(x))
	end
	local function checkColumns(d, label)
		local g, c = d.gold, d.crafts
		if not (g.feasible and c.feasible) then
			return
		end
		assert.is_true(g.gold <= c.gold + rel(c.gold), ("%s: Lowest gold %.1f c above Fewest crafts %.1f c"):format(
			label, g.gold, c.gold))
		-- the crafts objective: crafts weighted by Optimiser.CRAFT_WEIGHT, plus copper
		local W = ns.Optimiser.CRAFT_WEIGHT
		local cj, gj = c.crafts * W + c.gold, g.crafts * W + g.gold
		assert.is_true(cj <= gj + rel(gj), ("%s: Fewest crafts %.4f crafts above Lowest gold %.4f"):format(
			label, c.crafts, g.crafts))
		if g.lowerBound then
			assert.is_true(g.lowerBound <= g.gold + rel(g.gold), label .. ": gold lower bound above the plan")
		end
	end

	local function check(host, book, from)
		local seen = {}
		for _, name in ipairs(names()) do
			local ctx = helper.ctx(ns, { data = data, prices = book, host = host })
			local t = os.clock()
			local card, d = ns.Registry.run(ctx, "profession_plan", ns.Json.object({ profession = name, from = from }))
			local seconds = os.clock() - t
			local label = ("%s from %d on %s"):format(name, from, host)
			assert.are_not.equal("error", card.kind, label .. ": " .. tostring(card.sections[1].lines
				and card.sections[1].lines[1]))
			assert.is_true(ns.Cards.validate(card), label)
			assert.is_true(card.kind == "profession" or card.kind == "missing", label .. ": kind " .. card.kind)
			assert.is_true(seconds < 20, ("%s took %.1f s"):format(label, seconds))
			if card.kind == "profession" then
				assert.are.equal(from, d.from)
				assert.are.equal(from + 50, d.to)
				checkColumns(d, label)
			end
			seen[#seen + 1] = ("%s %s %.2fs%s"):format(name, card.kind, seconds,
				card.kind == "profession" and (d.exact and " exact" or " best-found") or "")
		end
		return seen
	end

	it("answers every profession from 1 with the synthetic book (companion budget)", function()
		local seen = check("companion", prices, 1)
		assert.is_true(#seen >= 8)
		io.stderr:write("\n  " .. table.concat(seen, "\n  ") .. "\n")
	end)

	it("answers every profession from 100 with the synthetic book (game budget)", function()
		check("game", prices, 100)
	end)

	-- Leatherworking 150 and Engineering 200 stop on the work budget on this book (best plan found, gap stated).
	it("answers every profession from 150 and 200 on both hosts' budgets", function()
		for _, host in ipairs({ "companion", "game" }) do
			for _, from in ipairs({ 150, 200 }) do
				check(host, prices, from)
			end
		end
	end)

	-- Leatherworking 100 to 300 on the game's budget: both solves stop on the budget, and the crafts solve finds a
	-- plan that also costs less gold than the gold solve's own best.
	it("never heads a plan 'Lowest gold' when the plan beside it costs less (game budget)", function()
		local ctx = helper.ctx(ns, { data = data, prices = prices, host = "game" })
		local card, d = ns.Registry.run(ctx, "profession_plan", ns.Json.object({ profession = "Leatherworking",
			from = 100, target = 300 }))
		assert.are.equal("profession", card.kind)
		assert.is_true(ns.Cards.validate(card))
		assert.is_false(d.gold.exact)
		assert.is_number(d.gold.lowerBound)
		checkColumns(d, "Leatherworking 100 to 300 on game")
	end)

	it("answers every profession from 1 with no prices: a missing card or a plan, never an error", function()
		check("companion", { v = 1, at = helper.NOW, items = {} }, 1)
	end)
end)
