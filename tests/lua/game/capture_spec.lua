local S = require("tests.lua.stub.support")

-- Profession, trainer and merchant captures (contract 9.3): debounced, gated, read-only.

local function chars(w)
	return S.db(w).chars[S.KEY]
end

describe("Capture", function()
	local w

	before_each(function()
		w = S.login()
	end)

	describe("profession window", function()
		it("waits 0.3 s after the last update, then stores the known recipes", function()
			w:fire("TRADE_SKILL_SHOW")
			w:fire("TRADE_SKILL_LIST_UPDATE")
			w:advance(0.2)
			assert.is_nil(S.db(w).chars[S.KEY])
			w:fire("TRADE_SKILL_LIST_UPDATE") -- restarts the wait
			w:advance(0.2)
			assert.is_nil(S.db(w).chars[S.KEY])
			w:advance(0.2)
			local rec = chars(w).recipes[164]
			assert.is_not_nil(rec)
			assert.are.equal(164, rec.skillLine)
			assert.are.equal(95, rec.skill)
			assert.is_false(rec.partial)
			assert.are.same({
				{ spell = 2660, difficulty = "grey", skillUps = 1, grey = 55 },
				{ spell = 2661, difficulty = "yellow", skillUps = 1, grey = 110 },
			}, rec.known)
			assert.is_true(S.printedContains(w, "Azeroth Oracle: captured 2 known Blacksmithing recipes at skill 95."))
			assert.is_not_nil(S.db(w).snapshots[S.KEY], "the snapshot is saved after a capture")
		end)

		it("an update without a show event is ignored", function()
			w:fire("TRADE_SKILL_LIST_UPDATE")
			w:run()
			assert.is_nil(S.db(w).chars[S.KEY])
		end)

		it("closing the window cancels the pending read", function()
			w:fire("TRADE_SKILL_SHOW")
			w:fire("TRADE_SKILL_LIST_UPDATE")
			w:fire("TRADE_SKILL_CLOSE")
			w:run()
			assert.is_nil(S.db(w).chars[S.KEY])
		end)

		it("follows nextRecipeID and skips recipes that are not learned", function()
			local t = w.state.trade
			t.recipeIds = { 2660 }
			t.recipes[2660].nextRecipeID = 2661
			t.recipes[2661].learned = false
			w.ns.Capture.readProfession()
			assert.are.equal(1, #chars(w).recipes[164].known)
			t.recipes[2661].learned = true
			w.ns.Capture.readProfession()
			assert.are.equal(2, #chars(w).recipes[164].known)
		end)

		it("marks the capture partial when a filter hides recipes, and says so", function()
			w.state.trade.onlyMakeable = true
			w.ns.Capture.readProfession()
			assert.is_true(chars(w).recipes[164].partial)
			assert.is_true(S.printedContains(w, "some recipes may be missing"))
			w.state.trade.onlyMakeable = false
			w.state.trade.showLearned = false
			w.ns.Capture.readProfession()
			assert.is_true(chars(w).recipes[164].partial)
		end)

		it("does not capture a linked, guild or NPC view, a changing data source or a window not ready", function()
			for _, flag in ipairs({ "linked", "guild", "npc", "changing" }) do
				w.state.trade[flag] = true
				w.ns.Capture.readProfession()
				assert.is_nil(S.db(w).chars[S.KEY], flag)
				w.state.trade[flag] = false
			end
			w.state.trade.ready = false
			w.ns.Capture.readProfession()
			assert.is_nil(S.db(w).chars[S.KEY])
			assert.is_truthy(w.ns.Capture.status.profession:find("not ready", 1, true))
		end)

		it("does nothing in combat", function()
			w.state.combat = true
			w.ns.Capture.readProfession()
			assert.is_nil(S.db(w).chars[S.KEY])
			assert.are.equal("skipped: in combat", w.ns.Capture.status.profession)
		end)

		it("skips a profession the baked data does not know", function()
			w.state.trade.base = { professionID = 999, professionName = "Cooking", skillLevel = 5, maxSkillLevel = 75 }
			w.ns.Capture.readProfession()
			assert.is_nil(S.db(w).chars[S.KEY])
		end)

		it("a secret value in the recipe info is left out, not compared", function()
			w.state.trade.recipes[2661].relativeDifficulty = w:secret(1)
			w.state.trade.recipes[2660].learned = w:secret(true)
			w.ns.Capture.readProfession()
			local known = chars(w).recipes[164].known
			assert.are.equal(1, #known)
			assert.are.equal(2661, known[1].spell)
			assert.is_nil(known[1].difficulty)
		end)

		it("a missing baked data addon skips the capture and keeps nothing", function()
			local w2 = S.login({ data = "missing" })
			w2.ns.Capture.readProfession()
			assert.is_nil(S.db(w2).chars[S.KEY])
			assert.is_truthy(w2.ns.Capture.status.profession:find("game data not loaded", 1, true))
		end)

		it("the same capture twice prints once", function()
			w.ns.Capture.readProfession()
			local n = #w.printed
			w.ns.Capture.readProfession()
			assert.are.equal(n, #w.printed)
		end)
	end)

	describe("trainer", function()
		it("stores the services of each profession line, mapped by name when the tooltip has no spell", function()
			w:fire("TRAINER_SHOW")
			w:advance(0.4)
			local rec = chars(w).trainer[164]
			assert.is_not_nil(rec)
			assert.is_false(rec.partial)
			assert.are.equal(2, #rec.services)
			local belt = rec.services[1]
			assert.are.equal("Copper Chain Belt", belt.name)
			assert.are.equal(2661, belt.spell)
			assert.are.equal("name", belt.mapped)
			assert.are.equal(30, belt.skillReq)
			assert.are.equal(100, belt.cost)
			assert.are.equal("available", belt.state)
			assert.is_true(S.printedContains(w, "Azeroth Oracle: captured 2 trainer services."))
		end)

		it("uses the spell the tooltip reports", function()
			w.state.trainer.tooltips[1] = { type = 1, id = 2661 }
			w.ns.Capture.readTrainer()
			assert.are.equal("tooltip", chars(w).trainer[164].services[1].mapped)
		end)

		it("leaves the spell empty when nothing maps it", function()
			w.state.trainer.services[1].name = "Unknown Service"
			w.ns.Capture.readTrainer()
			local s = chars(w).trainer[164].services[1]
			assert.is_nil(s.spell)
			assert.are.equal("none", s.mapped)
		end)

		it("skips the step index and a trainer that is not a profession trainer", function()
			w.state.trainer.stepIndex = 1
			w.ns.Capture.readTrainer()
			assert.are.equal(1, #chars(w).trainer[164].services)
			S.db(w).chars = {}
			w.state.trainer.isTradeskill = false
			w.ns.Capture.readTrainer()
			assert.is_nil(S.db(w).chars[S.KEY])
		end)

		it("is partial when a type filter hides services", function()
			w.state.trainer.filters.used = false
			w.ns.Capture.readTrainer()
			assert.is_true(chars(w).trainer[164].partial)
			assert.is_true(S.printedContains(w, "the trainer filters hide some services"))
		end)

		-- The function is undocumented; the classic form answers 1 or nil, and a failed or secret read is nil too.
		for _, case in ipairs({
			{ "nil", function() w.state.trainer.filters.used = nil end },
			{ "a secret", function() w.state.trainer.filters.used = w:secret(true) end },
			{ "0", function() w.state.trainer.filters.used = 0 end },
		}) do
			it("is partial when a type filter reads as " .. case[1], function()
				case[2]()
				w.ns.Capture.readTrainer()
				assert.is_true(chars(w).trainer[164].partial)
				assert.is_true(S.printedContains(w, "the trainer filters hide some services"))
			end)
		end

		it("does nothing in combat and after the window closed", function()
			w:fire("TRAINER_SHOW")
			w:fire("TRAINER_CLOSED")
			w:run()
			assert.is_nil(S.db(w).chars[S.KEY])
			w.state.combat = true
			w.ns.Capture.readTrainer()
			assert.is_nil(S.db(w).chars[S.KEY])
		end)

		it("secret service data is skipped, not compared", function()
			w.state.trainer.services[1].state = w:secret("available")
			w.state.trainer.services[2].cost = w:secret(5)
			w.ns.Capture.readTrainer()
			local services = chars(w).trainer[164].services
			assert.are.equal(1, #services)
			assert.are.equal(0, services[1].cost)
		end)
	end)

	describe("merchant", function()
		it("stores the unit price of gold-only items and skips extended costs", function()
			w:fire("MERCHANT_SHOW")
			w:advance(0.4)
			local m = S.db(w).merchant
			assert.are.equal(100, m[2835].unit)
			assert.are.equal(50, m[2880].unit, "a stack of 10 for 500 is 50 each")
			assert.is_nil(m[12345])
			assert.are.equal(S.NOW, m[2835].at)
			assert.are.equal("captured 2 vendor prices", w.ns.Capture.status.merchant)
		end)

		it("keeps at most 2000 entries and drops the oldest", function()
			local m = S.db(w).merchant
			for i = 1, 2000 do
				m[100000 + i] = { unit = 1, at = 1000 + i }
			end
			w.ns.Capture.readMerchant()
			local n = 0
			for _ in pairs(m) do
				n = n + 1
			end
			assert.are.equal(2000, n)
			assert.is_nil(m[100001])
			assert.is_not_nil(m[2835])
		end)

		it("does nothing in combat; secret prices are skipped", function()
			w.state.combat = true
			w.ns.Capture.readMerchant()
			assert.are.same({}, S.db(w).merchant)
			w.state.combat = false
			w.state.merchant.items[1].price = w:secret(100)
			w.ns.Capture.readMerchant()
			assert.is_nil(S.db(w).merchant[2835])
			assert.is_not_nil(S.db(w).merchant[2880])
		end)

		-- C_MerchantFrame.GetItemInfo is the only price getter (no GetMerchantItemInfo fallback on this client).
		it("without C_MerchantFrame.GetItemInfo is skipped, not reported as a complete capture of 0 prices", function()
			local m = S.db(w).merchant
			m[2835] = { unit = 90, at = S.NOW - 100 }
			for _, remove in ipairs({
				function() w.env.C_MerchantFrame.GetItemInfo = nil end,
				function() w.env.C_MerchantFrame = nil end,
			}) do
				remove()
				w.ns.Capture.readMerchant()
				assert.are.same({ [2835] = { unit = 90, at = S.NOW - 100 } }, m, "the stored prices stay as they were")
				assert.are.equal("skipped: this client has no C_MerchantFrame.GetItemInfo",
					w.ns.Capture.status.merchant)
			end
		end)

		it("rows whose price cannot be read mark the capture partial", function()
			w.state.merchant.items[1].price = w:secret(100)
			w.ns.Capture.readMerchant()
			assert.are.equal("captured 1 vendor prices (partial: 1 rows could not be read)", w.ns.Capture.status.merchant)
			w.state.merchant.items[1].price = 100
			w.ns.Capture.readMerchant()
			assert.are.equal("captured 2 vendor prices", w.ns.Capture.status.merchant)
		end)
	end)

	it("registers every capture event and only reads, never writing a game global", function()
		local frame = w.ns.Capture.frame
		for _, event in ipairs(w.ns.Capture.EVENTS) do
			assert.is_true(frame:IsEventRegistered(event), event)
		end
		w:fireAll()
		w:run()
		assert.are.equal(0, w.reloads)
	end)
end)
