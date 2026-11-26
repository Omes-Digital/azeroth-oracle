local helper = require("tests.lua.helper")

-- Contract 11.2: the range, the candidate filter and the learnability order of ProfessionProblem.build on
-- data-mini (Blacksmithing). Each case builds its own snapshot so one capture at a time is in play.
describe("profession problem: range, exclusions and learnability (11.2)", function()
	local ns, data
	local AT = helper.NOW

	before_each(function()
		ns = helper.loadAddon()
		data = helper.dataMini()
	end)

	local function snapshot(fields)
		local s = {
			v = 1,
			character = { at = AT, level = 24 },
			professions = { at = AT, list = { { skillLine = 164, name = "Blacksmithing", skill = 95, max = 150 } } },
		}
		for k, v in pairs(fields or {}) do
			s[k] = v
		end
		return s
	end

	local function build(args, snap, prices, opts)
		local ctx = helper.ctx(ns, { data = data, snapshot = snap, prices = prices })
		return ns.ProfessionProblem.build(ctx, args, "gold", opts)
	end

	local function recipe(problem, spell)
		for _, r in ipairs(problem.recipes) do
			if r.id == spell then
				return r
			end
		end
	end

	-- The learn and threshold flags of a spell; "$?" (an unpriced reagent) is left out, these cases pass no prices.
	local function flags(info, spell)
		local list = {}
		for _, f in ipairs(info.flags[spell] or {}) do
			if f ~= "$?" then
				list[#list + 1] = f
			end
		end
		table.sort(list)
		return table.concat(list, " ")
	end

	describe("range", function()
		it("starts at the captured skill and defaults the target to from + 50", function()
			local p, info = build({ profession = "blacksmithing" }, snapshot())
			assert.are.equal(95, p.from)
			assert.are.equal(145, p.to)
			assert.are.equal(164, info.skillLine)
		end)

		it("caps the default target at 300", function()
			local p = build({ profession = "Blacksmithing", from = 280 }, snapshot())
			assert.are.equal(280, p.from)
			assert.are.equal(300, p.to)
		end)

		it("plans from 1 with a warning when the profession is not learned", function()
			local p, info = build({ profession = "Blacksmithing" }, nil)
			assert.are.equal(1, p.from)
			assert.are.equal(51, p.to)
			assert.are.equal("You have not learned Blacksmithing; planning from 1.", info.warnings[1])
		end)

		it("returns a missing card for a target at or below the start, and for an unknown profession", function()
			local p, miss = build({ profession = "Blacksmithing", from = 120, target = 120 }, nil)
			assert.is_nil(p)
			assert.matches("nothing to plan", miss.title)
			p, miss = build({ profession = "Basket weaving" }, nil)
			assert.is_nil(p)
			assert.are.equal("Unknown profession", miss.title)
		end)

		it("takes its time budget from the host when ctx.limits sets none", function()
			local ctx = helper.ctx(ns, { data = data })
			local p = ns.ProfessionProblem.build(ctx, { profession = "Blacksmithing" }, "gold")
			assert.are.equal(ns.ProfessionProblem.MAX_WORK.companion, p.maxWork)
			ctx.host = "game"
			p = ns.ProfessionProblem.build(ctx, { profession = "Blacksmithing" }, "gold")
			assert.are.equal(ns.ProfessionProblem.MAX_WORK.game, p.maxWork)
			ctx.limits = { maxWork = 77 }
			p = ns.ProfessionProblem.build(ctx, { profession = "Blacksmithing" }, "gold")
			assert.are.equal(77, p.maxWork)
			assert.are.equal(0, p.epsilon)
		end)
	end)

	describe("exclusions", function()
		it("lists in-range exclusions with their reasons and counts the rest", function()
			local _, info = build({ profession = "Blacksmithing", from = 95, target = 145 }, snapshot())
			local reasons = {}
			for _, e in ipairs(info.excluded) do
				reasons[e.spell] = e.reason
			end
			assert.are.equal("Season of Discovery", reasons[900001])
			assert.are.equal("suspect thresholds (yellow above grey)", reasons[900002])
			assert.are.equal("no skill-ups", reasons[900003])
			assert.is_true(info.outOfRange > 0)
		end)

		it("excludes a plan with no known source unless it is included", function()
			data.professions[164].recipes[3321].plan = { item = 3609, skill = 30, bind = 1 }
			local p, info = build({ profession = "Blacksmithing", from = 60, target = 100 }, snapshot())
			assert.is_nil(recipe(p, 3321))
			local found
			for _, e in ipairs(info.excluded) do
				if e.spell == 3321 then
					found = e.reason
				end
			end
			assert.are.equal("plan source unknown", found)
			-- included: it falls through to What's Training (wt.src without "trainer": cost unknown)
			p, info = build({ profession = "Blacksmithing", from = 60, target = 100 }, snapshot(), nil,
				{ include = { [3321] = true } })
			assert.are.equal(30, recipe(p, 3321).learnAt)
			assert.are.equal("whatstraining", info.learnSource[3321])
			assert.are.equal("C? WT", flags(info, 3321))
		end)

		it("keeps a Season of Discovery recipe the character knows", function()
			local snap = snapshot({ recipes = { bySkillLine = { { skillLine = 164, at = AT, skill = 95, partial = false,
				known = { { spell = 900001 } } } } } })
			local p, info = build({ profession = "Blacksmithing", from = 95, target = 145 }, snap)
			assert.is_true(recipe(p, 900001).known)
			assert.are.equal("known", info.learnSource[900001])
		end)
	end)

	describe("learnability order", function()
		it("known beats every other source", function()
			local snap = snapshot({ recipes = { bySkillLine = { { skillLine = 164, at = AT, skill = 95, partial = false,
				known = { { spell = 2666 } } } } } })
			local p, info = build({ profession = "Blacksmithing", from = 95, target = 120 }, snap)
			local r = recipe(p, 2666)
			assert.is_true(r.known)
			assert.are.equal(0, r.learnCost)
			assert.are.equal("", flags(info, 2666))
		end)

		it("a trainer capture beats What's Training and flags LV below the level requirement", function()
			local snap = snapshot({ trainer = { bySkillLine = { { skillLine = 164, at = AT, partial = false, services = {
				{ name = "Runed Copper Belt", spell = 2666, mapped = "tooltip", skillReq = 90, levelReq = 30, cost = 450,
					state = "available" },
				{ name = "Copper Chain Belt", spell = 2661, mapped = "tooltip", skillReq = 35, levelReq = 10, cost = 120,
					state = "available" },
			} } } } })
			local p, info = build({ profession = "Blacksmithing", from = 95, target = 120 }, snap)
			assert.are.equal(90, recipe(p, 2666).learnAt)
			assert.are.equal(450, recipe(p, 2666).learnCost)
			assert.are.equal("trainer", info.learnSource[2666])
			assert.are.equal("LV", flags(info, 2666))
			assert.are.equal("", flags(info, 2661))
		end)

		-- A trainer service in state "used" is a recipe the character has learned (9.3); the recipe capture can be
		-- missing or older than the trainer visit.
		local function trainerSnap(services)
			return snapshot({ trainer = { bySkillLine = { { skillLine = 164, at = AT, partial = false,
				services = services } } } })
		end

		it("a trainer service the character has already learned (state used) counts as known", function()
			local snap = trainerSnap({ { name = "Rough Sharpening Stone", spell = 2660, mapped = "tooltip", skillReq = 1,
				levelReq = 0, cost = 1000, state = "used" } })
			assert.is_nil(snap.recipes)
			local p, info = build({ profession = "Blacksmithing", from = 1, target = 20 }, snap)
			local r = recipe(p, 2660)
			assert.are.equal("known", info.learnSource[2660])
			assert.are.equal(0, r.learnCost)
			assert.is_true(r.known)
			assert.are.equal(1, r.learnAt)
			assert.are.equal("", flags(info, 2660))
		end)

		it("a trainer service not yet learned (state available) keeps its trainer cost", function()
			local snap = trainerSnap({ { name = "Rough Sharpening Stone", spell = 2660, mapped = "tooltip", skillReq = 1,
				levelReq = 0, cost = 1000, state = "available" } })
			local p, info = build({ profession = "Blacksmithing", from = 1, target = 20 }, snap)
			local r = recipe(p, 2660)
			assert.are.equal("trainer", info.learnSource[2660])
			assert.are.equal(1000, r.learnCost)
			assert.is_false(r.known)
		end)

		it("keeps a Season of Discovery recipe the trainer shows as learned", function()
			local snap = trainerSnap({ { name = "Fixture Discovery Plate", spell = 900001, mapped = "tooltip",
				skillReq = 95, levelReq = 0, cost = 500, state = "used" } })
			local p, info = build({ profession = "Blacksmithing", from = 95, target = 145 }, snap)
			assert.is_true(recipe(p, 900001).known)
			assert.are.equal("known", info.learnSource[900001])
			for _, e in ipairs(info.excluded) do
				assert.are_not.equal(900001, e.spell)
			end
		end)

		it("a plan costs its price when it is not bound, else its buy price with PV?", function()
			-- 3609 is vendor-sold at 100: a market price below that wins, one above loses to the vendor
			local prices = { v = 1, at = AT, items = { { id = 3609, unit = 60, at = AT, source = "synthetic" } } }
			local p, info = build({ profession = "Blacksmithing", from = 60, target = 100 }, snapshot(), prices)
			assert.are.equal("plan", info.learnSource[3321])
			assert.are.equal(30, recipe(p, 3321).learnAt)
			assert.are.equal(60, recipe(p, 3321).learnCost)
			prices.items[1].unit = 777
			p, info = build({ profession = "Blacksmithing", from = 60, target = 100 }, snapshot(), prices)
			assert.are.equal(100, recipe(p, 3321).learnCost)
			assert.are.equal("", flags(info, 3321))
			-- 3325 is not priced and not vendor-sold: plan.buy with PV?
			assert.are.equal(200, recipe(p, 3325).learnCost)
			assert.are.equal("PV?", flags(info, 3325))
		end)

		it("a benchmark band start beats What's Training (LB, C?)", function()
			-- data-mini's route first uses 2666 in the band from 90
			local p, info = build({ profession = "Blacksmithing", from = 95, target = 120 }, snapshot())
			assert.are.equal("benchmark", info.learnSource[2666])
			assert.are.equal(90, recipe(p, 2666).learnAt)
			assert.are.equal(0, recipe(p, 2666).learnCost)
			assert.are.equal("C? LB", flags(info, 2666))
		end)

		it("What's Training: the trainer cost when stated, else C?", function()
			data.benchmark = nil
			local p, info = build({ profession = "Blacksmithing", from = 95, target = 120 }, snapshot())
			assert.are.equal(45, recipe(p, 2666).learnAt)
			assert.are.equal(200, recipe(p, 2666).learnCost)
			assert.are.equal("WT", flags(info, 2666))
			p, info = build({ profession = "Blacksmithing", from = 1, target = 30 }, snapshot())
			assert.are.equal(0, recipe(p, 2660).learnCost)
			assert.are.equal("C? WT", flags(info, 2660))
		end)

		it("with no source the recipe is learnable at yellow (L?, C?)", function()
			data.benchmark = nil
			data.professions[164].recipes[2666].wt = nil
			local p, info = build({ profession = "Blacksmithing", from = 95, target = 120 }, snapshot())
			assert.are.equal("none", info.learnSource[2666])
			assert.are.equal(85, recipe(p, 2666).learnAt)
			assert.are.equal("C? L?", flags(info, 2666))
		end)

		it("flags TH when the captured grey differs from the client's", function()
			local snap = snapshot({ recipes = { bySkillLine = { { skillLine = 164, at = AT, skill = 95, partial = false,
				known = { { spell = 2661, difficulty = "green", grey = 115 } } } } } })
			local p, info = build({ profession = "Blacksmithing", from = 95, target = 120 }, snap)
			assert.are.equal(115, recipe(p, 2661).grey)
			assert.are.equal("TH", flags(info, 2661))
		end)

		it("flags $? on a recipe whose reagent has no price and no maker", function()
			local _, info = build({ profession = "Blacksmithing", from = 95, target = 120 }, snapshot())
			assert.is_true(info.noPrice[2840])
			assert.is_truthy(table.concat(info.flags[2666], " "):find("$?", 1, true))
		end)
	end)
end)
