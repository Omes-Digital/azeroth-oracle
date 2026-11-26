local helper = require("tests.lua.helper")

-- Acceptance check 4 (contract 13): Blacksmithing 1 to 200 on the real data with the synthetic price book. The
-- free gold plan (every route recipe included) costs no more than the plan forced onto the benchmark route under
-- the same rules; the route's stated crafts are reported beside it, not compared. Every step of both plans is
-- known, verified learnable (trainer or plan) or flagged (LB, WT, L?).
--
-- Both solves run with the companion's default work budget. They finish exact on this instance; if a data change
-- ever makes one stop on its budget, the spec fails rather than accept "best found" for the acceptance number.
-- The numbers go to stderr (stdout carries busted's JSON output).
describe("#benchmark #optimiser Blacksmithing 1 to 200 against the benchmark route", function()
	local ns, data, prices, res, seconds

	setup(function()
		ns = helper.loadAddon()
		data = helper.loadData(helper.root .. "/AzerothOracle_Data")
		prices = helper.readJson(ns, "tests/fixtures/price-book-synthetic.json")
		local ctx = helper.ctx(ns, { data = data, prices = prices })
		local t = os.clock()
		local err
		res, err = ns.Profession.benchmark(ctx, data.benchmark[164])
		seconds = os.clock() - t
		assert(res, err and err.message)
	end)

	local function money(c)
		return ns.Util.money(c)
	end

	it("free gold <= forced gold, both exact, and reports the numbers", function()
		local free, forced = res.free, res.forced
		assert.is_true(free.feasible)
		assert.is_true(forced.feasible)
		assert.is_true(free.gold <= forced.gold + 1e-9 * math.max(1, math.abs(forced.gold)),
			("free %s > forced %s"):format(money(free.gold), money(forced.gold)))
		assert.is_true(free.exact, "free plan not proven cheapest")
		assert.is_true(forced.exact, "forced plan not proven cheapest")
		assert.are.equal(250, res.statedCrafts)
		for _, r in ipairs({ free, forced }) do
			assert.is_true(r.lowerBound <= r.objective)
			assert.is_false(r.budgetExhausted)
		end
		io.stderr:write(("\nbenchmark BS 1-200 (%d recipes, %.2f s both solves)\n"):format(#res.problem.recipes,
			seconds))
		for _, row in ipairs({ { "free", free }, { "forced", forced } }) do
			local r = row[2]
			local line = "  %-6s gold %s (%.1f c), crafts %.2f, exact %s, lowerBound %.1f, gap %.1f, work %.0f, peak %d\n"
			io.stderr:write(line:format(row[1], money(r.gold), r.gold, r.crafts, tostring(r.exact), r.lowerBound,
				r.objective - r.lowerBound, r.work, r.labelsPeak))
		end
		io.stderr:write(("  stated crafts of the route: %d\n"):format(res.statedCrafts))
	end)

	-- "Under the same rules": the forced problem may differ from the free one only in `forced` (and the checkpoint
	-- function). A forced side priced more harshly would make the free plan look cheaper and still pass the check
	-- above, so compare the two problems and re-price the forced plan under the free problem.
	it("prices the forced route under the same rules as the free plan", function()
		local p, fp = res.problem, res.forcedProblem
		local function strip(t)
			local c = {}
			for k, v in pairs(t) do
				if k ~= "forced" and k ~= "checkpoint" then
					c[k] = v
				end
			end
			return c
		end
		assert.is_nil(p.forced)
		assert.is_table(fp.forced)
		assert.are.equal(p.chance, fp.chance)
		assert.are.same(strip(p), strip(fp))
		local again = assert(ns.Optimiser.evaluate(p, res.forced.plan))
		assert.is_true(math.abs(again.gold - res.forced.gold) <= 1e-9 * math.max(1, math.abs(res.forced.gold)),
			("forced %s re-priced under the free problem as %s"):format(money(res.forced.gold), money(again.gold)))
	end)

	it("every step of both plans is known, verified learnable or flagged", function()
		local info = res.info
		for _, row in ipairs({ { "free", res.free }, { "forced", res.forced } }) do
			for _, step in ipairs(row[2].steps) do
				local spell = step.recipe
				local source = info.learnSource[spell]
				local ok = source == "known" or source == "trainer" or source == "plan"
				for _, f in ipairs(info.flags[spell] or {}) do
					if f == "LB" or f == "WT" or f == "L?" then
						ok = true
					end
				end
				assert.is_true(ok, ("%s plan step at %d: recipe %s (%s) is neither verified nor flagged"):format(
					row[1], step.skill, tostring(spell), tostring(source)))
			end
		end
	end)

	it("the forced plan crafts the route's recipe at every skill of the route", function()
		local forced = ns.Profession.forcedMap(data.benchmark[164])
		for _, step in ipairs(res.forced.steps) do
			assert.are.equal(forced[step.skill], step.recipe, "step at " .. step.skill)
		end
	end)
end)
