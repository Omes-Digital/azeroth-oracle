local helper = require("tests.lua.helper")

-- Contract 11.8 on data-mini and the synthetic snapshot: a level 24 Alliance warrior, log with quests 93089 (open)
-- and 930002 (complete), completed {166, 94369}, bags 12 Rough Stone (2835), 40 Copper Bar (2840), 8 Bronze Bar
-- (2841). The guide part is built here in the shape of contract 5.2; no step of a real guide is in this file.
describe("Guide.check", function()
	local ns, data, snap

	before_each(function()
		ns = helper.loadAddon()
		data = helper.dataMini()
		snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
	end)

	-- steps: a list of steps, each a list of elements with the step's own fields beside them
	-- ({ { t = "accept", quest = 1 }, level = 10, done = true }).
	local function guide(steps, extra)
		local g = { at = helper.NOW - 120, name = "Fixture Guide 20-30", current = 1, total = #steps,
			steps = ns.Json.array({}), flights = ns.Json.array({}), accountDone = ns.Json.array({}) }
		for i, s in ipairs(steps) do
			local els = ns.Json.array({})
			for j, el in ipairs(s) do
				els[j] = el
			end
			g.steps[i] = { i = s.i or i, level = s.level, shown = s.shown ~= false, skipped = s.skipped == true,
				done = s.done == true, els = els }
		end
		for k, v in pairs(extra or {}) do
			g[k] = v
		end
		return g
	end

	local function run(g, overrides)
		snap.guide = g
		local ctx = helper.ctx(ns, overrides or { data = data, snapshot = snap })
		local card, out = ns.Guide.check(ctx, {})
		local ok, errors = ns.Cards.validate(card)
		assert.is_true(ok, errors[1] and (errors[1].path .. " " .. errors[1].message))
		return card, out
	end

	local function section(card, heading)
		for _, s in ipairs(card.sections) do
			if s.heading == heading then
				return s
			end
		end
	end

	local function rows(card, heading)
		local s = assert(section(card, heading), "no section " .. heading)
		return s.table and s.table.rows or {}
	end

	local HAND, BLOCKED, ITEMS, UNUSED, LEVEL = "Hand-ins you cannot make yet", "Pick-ups that are blocked",
		"Items the guide counts on", "In your log, not in the guide", "Level"

	describe("without a guide part", function()
		it("gives a short card that says why, never an error", function()
			local card, out = run(nil)
			assert.are.equal("missing", card.kind)
			assert.are.equal("No RestedXP guide to check", card.title)
			local text = helper.cardText(card)
			assert.is_truthy(text:find("RestedXP Guides is not installed, no guide is active, or the snapshot is older "
				.. "than the guide", 1, true))
			assert.are.same({ guide = false }, out)
		end)

		it("says so when the snapshot left the guide out to stay small", function()
			snap.omitted = { "guide" }
			local card = run(nil)
			assert.are.equal("missing", card.kind)
			assert.is_truthy(helper.cardText(card):find("left the RestedXP guide out", 1, true))
		end)

		it("without a snapshot, or with a guide part of another shape, it is still a card", function()
			local card = ns.Guide.check(helper.ctx(ns, { data = data }), {})
			assert.is_true(ns.Cards.validate(card))
			assert.are.equal("missing", card.kind)
			for _, bad in ipairs({ "guide", 7, true, {}, { steps = "x" }, { steps = {}, current = "1" } }) do
				snap.guide = bad
				local c = ns.Guide.check(helper.ctx(ns, { data = data, snapshot = snap }), {})
				assert.is_true(ns.Cards.validate(c))
				assert.are.equal("missing", c.kind)
			end
		end)

		it("without the quest data it says what is missing", function()
			snap.guide = guide({ { { t = "accept", quest = 166 } } })
			local card = ns.Guide.check(helper.ctx(ns, { data = false, snapshot = snap }), {})
			assert.is_true(ns.Cards.validate(card))
			assert.are.equal("missing", card.kind)
			assert.are.equal("Quest data is not loaded", card.title)
		end)
	end)

	describe("the card", function()
		it("is a whatnext card with the six sections, the three sources and the two standing warnings", function()
			local card, out = run(guide({ { { t = "accept", quest = 940001 } } }))
			assert.are.equal("whatnext", card.kind)
			assert.are.equal("Guide check", card.title)
			assert.are.equal("Fixture Guide 20-30", card.subtitle)
			local headings = {}
			for i, s in ipairs(card.sections) do
				headings[i] = s.heading
			end
			assert.are.same({ "Summary", HAND, BLOCKED, ITEMS, UNUSED, LEVEL }, headings)
			local names = {}
			for i, s in ipairs(card.sources) do
				names[i] = s.name
			end
			assert.are.same({ "RestedXP Guides (read from your installed copy)", "ForeverDB (GPLv3)",
				"Character snapshot" }, names)
			assert.are.equal(120, card.sources[1].age)
			local notes = {}
			for i, src in ipairs(card.sources) do
				notes[i] = src.note
			end
			assert.are.same({ "The steps of your active guide", "Quest names, givers, prequests and experience",
				"Level, quest log, finished quests and bags" }, notes)
			assert.are.same({
				"This check reads your active RestedXP guide only, from your current step on. Your bank is not read.",
				"The guide skips some steps by its own rules, which this check does not read, so a hand-in listed here "
					.. "may be one the guide would pass over.",
			}, card.warnings)
			assert.are.same({}, card.actions) -- the Ask action is added in the game (Runner)
			assert.are.same({ guide = true, current = 1, total = 1, checked = 1, handIns = 0, blocked = 0, items = 0,
				unused = 2 }, out)
		end)

		it("has no flight point section: RestedXP's fly step names no flight point id", function()
			local card = run(guide({ { { t = "fly" } }, { { t = "fp", fp = 2 } } }))
			assert.is_nil(helper.cardText(card):lower():find("flight", 1, true))
		end)

		it("a guide without a name still has a subtitle", function()
			local card = run(guide({ { { t = "hs" } } }, { name = "" }))
			assert.are.equal("RestedXP guide", card.subtitle)
		end)

		local LATER = "The guide is long: only part of it was read, so later steps are not checked."
		local IN_PART = "Part of the guide could not be read in full, so this check may miss or wrongly list a quest or "
			.. "an item."

		it("warns when later steps were not read, and when finished quests are unknown", function()
			snap.quests.completed = nil
			local card = run(guide({ { { t = "hs" } } }, { truncated = true, total = 4000 }))
			assert.are.equal(4, #card.warnings)
			assert.are.equal(LATER, card.warnings[3])
			assert.are.equal("I cannot see which quests you have finished, so finished quests may be listed here.",
				card.warnings[4])
			assert.are.equal("Step 1 of at least 4000 in your active RestedXP guide.", section(card, "Summary").lines[1])
			-- no bar for a total that was not counted to its end (5.1, 9.8)
			assert.is_nil(section(card, "Summary").progress)
		end)

		it("gives the exact number of steps when all of them were counted and only the kept ones ran out", function()
			local card = run(guide({ { { t = "hs" } } }, { truncated = true, total = 3000 }))
			assert.are.equal("Step 1 of 3000 in your active RestedXP guide.", section(card, "Summary").lines[1])
			assert.are.same({ done = 0, total = 3000 }, section(card, "Summary").progress)
			assert.are.equal(LATER, card.warnings[3])
			assert.are.equal(3, #card.warnings)
		end)

		it("a cut inside the guide is not a longer guide: one line that part of it was not read in full", function()
			local card = run(guide({ { { t = "accept", quest = 166 } }, { { t = "hs" } } }, { partial = true }))
			assert.are.equal("Step 1 of 2 in your active RestedXP guide.", section(card, "Summary").lines[1])
			assert.are.equal(IN_PART, card.warnings[3])
			assert.are.equal(3, #card.warnings)
			-- both at once: both lines
			card = run(guide({ { { t = "hs" } } }, { partial = true, truncated = true, total = 4000 }))
			assert.are.equal("Step 1 of at least 4000 in your active RestedXP guide.", section(card, "Summary").lines[1])
			assert.are.same({ LATER, IN_PART }, { card.warnings[3], card.warnings[4] })
			-- a flag of another type is no flag
			card = run(guide({ { { t = "hs" } } }, { partial = "yes", truncated = 1, total = 4000 }))
			assert.are.equal("Step 1 of 4000 in your active RestedXP guide.", section(card, "Summary").lines[1])
			assert.are.equal(2, #card.warnings)
		end)

		it("hands the model counts, not the guide: no step list and no quest id in data", function()
			local _, out = run(guide({ { { t = "turnin", quest = 940001 } }, { { t = "accept", quest = 94946 } } }))
			for k, v in pairs(out) do
				assert.is_true(type(v) == "number" or type(v) == "boolean", k)
			end
			assert.is_nil(ns.Json.encode(out):find("94", 1, true))
		end)
	end)

	describe("summary", function()
		it("says where the guide stands, what is already done and how old the reading is", function()
			local g = guide({
				{ { t = "accept", quest = 940001 } },
				{ { t = "accept", quest = 940004 }, done = true },
				{ { t = "hs" }, skipped = true },
				{ { t = "turnin", quest = 940004 }, shown = false },
				{ { t = "turnin", quest = 940001 } },
			}, { current = 2, total = 40 })
			for i, s in ipairs(g.steps) do
				s.i = i + 10 -- kept steps 11..15 of 40, the player stands on 12
			end
			g.current = 12
			local card = run(g)
			assert.are.same({
				"Step 12 of 40 in your active RestedXP guide.",
				"I can check 4 steps from here on; 3 of them are already done, skipped or hidden.",
				"First open step: 15.",
				"The guide was read 2m ago.",
			}, section(card, "Summary").lines)
		end)

		it("nothing open, nothing to check", function()
			local card = run(guide({ { { t = "hs" }, done = true } }))
			assert.are.equal("No open step is left in this guide.", section(card, "Summary").lines[3])
			local g = guide({ { { t = "hs" } } }, { current = 5, total = 9 })
			card = run(g)
			assert.are.same({ "Step 5 of 9 in your active RestedXP guide.",
				"No step from here on has anything I can check.", "No open step is left in this guide.",
				"The guide was read 2m ago." }, section(card, "Summary").lines)
			-- the steps behind the current one, of all (5.1): the window's bar
			assert.are.same({ done = 4, total = 9 }, section(card, "Summary").progress)
		end)
	end)

	describe("hand-ins with nothing to hand in", function()
		it("lists a hand-in whose quest is not done, not in the log and not picked up by the guide first", function()
			local card, out = run(guide({
				{ { t = "turnin", quest = 940001 } },
				{ { t = "complete", quest = 92463, obj = 1 } },
			}))
			local s = section(card, HAND)
			assert.are.same({ "Step", "Quest", "Pick up from", "Where", "Do first" }, s.table.columns)
			assert.are.same({
				{ "1", "Fixture: Westfall Patrol (23)", "Fixture Watcher", "Westfall 56.0, 47.0", "" },
				{ "2", "The Cirrusfly Queen (3)", "Fixture Scout", "Zephras Isle 40.2, 38.0", "" },
			}, s.table.rows)
			assert.is_nil(s.lines)
			assert.are.equal(2, out.handIns)
		end)

		it("leaves out a quest that is done, in the log, or picked up earlier in the guide", function()
			local card, out = run(guide({
				{ { t = "turnin", quest = 166 } }, -- done
				{ { t = "turnin", quest = 93089 } }, -- in the log
				{ { t = "accept", quest = 940004 }, { t = "turnin", quest = 940004 } }, -- picked up in the same step
				{ { t = "accept", quest = 940001 } },
				{ { t = "complete", quest = 940001 }, { t = "turnin", quest = 940001 } },
			}))
			assert.are.same({}, rows(card, HAND))
			assert.are.same({ "Every quest the guide hands in from here on is done, in your log, or picked up by the "
				.. "guide first." }, section(card, HAND).lines)
			assert.are.equal(0, out.handIns)
		end)

		it("a pick-up that comes after the hand-in does not count, and a quest is listed once", function()
			local card = run(guide({
				{ { t = "complete", quest = 940001 } },
				{ { t = "turnin", quest = 940001 } },
				{ { t = "accept", quest = 940001 } },
			}))
			assert.are.same({ { "1", "Fixture: Westfall Patrol (23)", "Fixture Watcher", "Westfall 56.0, 47.0", "" } },
				rows(card, HAND))
		end)

		it("names a quest our data does not hold by its id, and one that starts from an item by the item", function()
			snap.quests.log = { snap.quests.log[1] } -- 930002 (starts from item 910001) is no longer in the log
			data.quests[950030] = { n = "From a letter", lvl = 9, min = 5, side = 0, start = 987654 }
			local card = run(guide({
				{ { t = "turnin", quest = 999999 } },
				{ { t = "turnin", quest = 930002 } },
				{ { t = "turnin", quest = 950030 } },
			}))
			assert.are.same({
				{ "1", "Quest 999999", "?", "?", "" },
				{ "2", "Fixture: Red Bandanas (20)", "item Fixture Quest Start Letter", "The Deadmines", "" },
				{ "3", "From a letter (9)", "item 987654", "?", "" },
			}, rows(card, HAND))
		end)

		it("gives the unfinished prequests in the order to do them", function()
			-- 930003 needs 94946, which needs 93089 (in the log), which needs 94369 (done)
			local card = run(guide({ { { t = "turnin", quest = 930003 } } }))
			assert.are.same({ { "1", "Fixture: Deep Waters (24)", "Fixture Watcher", "Westfall 56.0, 47.0",
				"What Comes Next (in your log), Fixture: After What Comes Next" } }, rows(card, HAND))
		end)

		it("follows a chain eight quests back and says when there is more", function()
			for i = 1, 12 do
				data.quests[950000 + i] = { n = "Chain " .. i, lvl = 20, min = 15, side = 0,
					pre = i > 1 and (950000 + i - 1) or nil }
			end
			local card = run(guide({ { { t = "turnin", quest = 950012 } }, { { t = "turnin", quest = 950009 } } }))
			local got = rows(card, HAND)
			assert.are.equal("earlier quests, Chain 4, Chain 5, Chain 6, Chain 7, Chain 8, Chain 9, Chain 10, Chain 11",
				got[1][5])
			assert.are.equal("Chain 1, Chain 2, Chain 3, Chain 4, Chain 5, Chain 6, Chain 7, Chain 8", got[2][5])
		end)

		it("a cycle in the prequests ends", function()
			data.quests[950020] = { n = "Loop A", lvl = 20, min = 15, side = 0, pre = 950021 }
			data.quests[950021] = { n = "Loop B", lvl = 20, min = 15, side = 0, pre = 950020 }
			data.quests[950022] = { n = "Loop C", lvl = 20, min = 15, side = 0, pre = 950022 }
			local card = run(guide({ { { t = "turnin", quest = 950020 } }, { { t = "turnin", quest = 950022 } } }))
			assert.are.equal("Loop B", rows(card, HAND)[1][5])
			assert.are.equal("", rows(card, HAND)[2][5])
		end)
	end)

	describe("blocked pick-ups", function()
		it("lists a pick-up whose prequest is not done and not handled earlier by the guide", function()
			local card, out = run(guide({
				{ { t = "accept", quest = 94946 } }, -- needs 93089: in the log, not done
				{ { t = "accept", quest = 930003 } }, -- needs 94946: picked up in step 1
				{ { t = "accept", quest = 930001 } }, -- needs 166: done
				{ { t = "accept", quest = 940001 } }, -- needs nothing
			}))
			local s = section(card, BLOCKED)
			assert.are.same({ "Step", "Quest", "Do first" }, s.table.columns)
			assert.are.same({ { "1", "Fixture: After What Comes Next (15)", "What Comes Next (in your log)" } },
				s.table.rows)
			assert.are.equal(1, out.blocked)
		end)

		it("a prequest the guide hands in first does not block", function()
			local card = run(guide({
				{ { t = "turnin", quest = 93089 } },
				{ { t = "accept", quest = 94946 } },
			}))
			assert.are.same({}, rows(card, BLOCKED))
			assert.are.same({ "No pick-up from here on waits for a quest you have not done." },
				section(card, BLOCKED).lines)
		end)

		it("a prequest the guide hands in only later still blocks, and a quest you hold or did is not listed", function()
			snap.quests.completed = { 166 } -- 94369 is open again: 93089 (in the log) waits for it
			local card = run(guide({
				{ { t = "accept", quest = 94946 } },
				{ { t = "turnin", quest = 93089 } },
				{ { t = "accept", quest = 93089 } }, -- in the log already
				{ { t = "accept", quest = 166 } }, -- done already
			}))
			assert.are.same({ { "1", "Fixture: After What Comes Next (15)",
				"Fixture: Before What Comes Next, What Comes Next (in your log)" } }, rows(card, BLOCKED))
		end)
	end)

	describe("account-wide completion", function()
		it("counts only for a quest that an element marked account names", function()
			local steps = {
				{ { t = "isQuestTurnedIn", quest = 940002, account = true }, { t = "turnin", quest = 940002 } },
				{ { t = "turnin", quest = 940001 } },
				{ { t = "accept", quest = 930003 } }, -- needs 94946
			}
			local all = ns.Json.array({ 94946, 940001, 940002 })
			-- 940002 is marked account and done on the account; 940001 and 94946 are done there too, but unmarked
			local card = run(guide(steps, { accountDone = all }))
			assert.are.same({ { "2", "Fixture: Westfall Patrol (23)", "Fixture Watcher", "Westfall 56.0, 47.0", "" } },
				rows(card, HAND))
			assert.are.equal(1, #rows(card, BLOCKED))
			-- not done on the account: the marked hand-in is listed too
			card = run(guide(steps))
			assert.are.equal(2, #rows(card, HAND))
			-- a marked prequest that the account finished does not block
			steps[3][2] = { t = "isQuestComplete", quest = 94946, account = true }
			card = run(guide(steps, { accountDone = all }))
			assert.are.same({}, rows(card, BLOCKED))
		end)
	end)

	describe("steps that do not count", function()
		it("ignores steps that are done, skipped, not shown or before the current step", function()
			local card, out = run(guide({
				{ { t = "turnin", quest = 940001 } }, -- before the current step
				{ { t = "turnin", quest = 940002 }, done = true },
				{ { t = "turnin", quest = 940003 }, skipped = true },
				{ { t = "turnin", quest = 940004 }, shown = false },
				{ { t = "bankwithdraw", item = 2836 }, done = true },
				{ { t = "xp", level = 40 }, skipped = true },
			}, { current = 2 }))
			assert.are.same({}, rows(card, HAND))
			assert.are.same({}, rows(card, ITEMS))
			assert.are.equal("The guide names no level from here on.", section(card, LEVEL).lines[1])
			assert.are.equal(0, out.handIns)
		end)

		it("a pick-up in a finished step is not a pick-up the guide still makes", function()
			local card = run(guide({
				{ { t = "accept", quest = 940001 }, done = true },
				{ { t = "turnin", quest = 940001 } },
			}))
			assert.are.equal(1, #rows(card, HAND))
		end)
	end)

	describe("items the guide counts on", function()
		it("lists what the guide takes from the bank and the bags lack, with what the bags hold", function()
			local card, out = run(guide({
				{ { t = "bankwithdraw", item = 2836 } }, -- none in the bags
				{ { t = "collect", item = 2841, qty = 20, bank = true } }, -- 8 in the bags
				{ { t = "collect", item = 2589, bank = true } }, -- no number: one is enough, none there
			}))
			local s = section(card, ITEMS)
			assert.are.same({ "Step", "Item", "Needs", "In bags" }, s.table.columns)
			assert.are.same({
				{ "1", "Coarse Stone", "from the bank", "0" },
				{ "2", "Bronze Bar", "20", "8" },
				{ "3", "Linen Cloth", "1", "0" },
			}, s.table.rows)
			assert.are.same({ "Your bank is not read, so what is missing here may be in it." }, s.lines)
			assert.are.equal(3, out.items)
			local _, byName = helper.checkRefs(ns, card)
			assert.are.equal(2836, byName["item:Coarse Stone"].id)
			assert.are.equal(2841, byName["item:Bronze Bar"].id)
		end)

		it("leaves out what the bags hold, what the guide banked itself, and collecting without the bank", function()
			local card, out = run(guide({
				{ { t = "bankwithdraw", item = 2835 } }, -- 12 in the bags
				{ { t = "bankdeposit", item = 2836 } },
				{ { t = "bankwithdraw", item = 2836 } }, -- the guide put it there
				{ { t = "collect", item = 2841, qty = 5, bank = true } }, -- 8 in the bags
				{ { t = "collect", item = 2589, qty = 99 } }, -- not from the bank
				{ { t = "bankwithdraw" } }, -- an item RestedXP names in words
			}))
			assert.are.same({}, rows(card, ITEMS))
			assert.are.same({ "The guide takes nothing from the bank that your bags lack. Your bank is not read." },
				section(card, ITEMS).lines)
			assert.is_nil(card.refs)
			assert.are.equal(0, out.items)
		end)

		-- RestedXP holds a collect for met once its quest is handed in or complete, and, when the items count for no
		-- single objective, as soon as the quest is in the log. Log: 93089 open, 930002 complete. Done: 166, 94369.
		it("a collect whose quest is finished, or ready to hand in, is not missing", function()
			local card, out = run(guide({
				{ { t = "collect", item = 2841, qty = 20, quest = 166, bank = true } }, -- handed in
				{ { t = "collect", item = 2841, qty = 20, quest = 930002, obj = 1, bank = true } }, -- complete in the log
				{ { t = "collect", item = 2841, qty = 20, quest = 93089, bank = true } }, -- in the log, any objective
			}))
			assert.are.same({}, rows(card, ITEMS))
			assert.are.equal(0, out.items)
			assert.is_nil(card.refs)
		end)

		it("a collect whose quest is open still counts, and so does one for a single objective of a log quest", function()
			local card = run(guide({
				{ { t = "collect", item = 2841, qty = 20, quest = 940001, bank = true } }, -- not picked up
				{ { t = "collect", item = 2841, qty = 21, quest = 93089, obj = 2, bank = true } }, -- open in the log
				{ { t = "collect", item = 2841, qty = 22, bank = true } }, -- names no quest
			}))
			assert.are.same({ { "1", "Bronze Bar", "20", "8" }, { "2", "Bronze Bar", "21", "8" },
				{ "3", "Bronze Bar", "22", "8" } }, rows(card, ITEMS))
		end)

		it("a collect quest finished on another character counts only when the guide says account", function()
			local steps = { { { t = "collect", item = 2841, qty = 20, quest = 940002, bank = true } } }
			local card = run(guide(steps, { accountDone = ns.Json.array({ 940002 }) }))
			assert.are.same({ { "1", "Bronze Bar", "20", "8" } }, rows(card, ITEMS))
			steps[2] = { { t = "isQuestTurnedIn", quest = 940002, account = true } }
			card = run(guide(steps, { accountDone = ns.Json.array({ 940002 }) }))
			assert.are.same({}, rows(card, ITEMS))
		end)

		it("a deposit after the withdrawal does not cover it, and an unknown item is named by its id", function()
			local card = run(guide({
				{ { t = "bankwithdraw", item = 2836 }, { t = "bankwithdraw", item = 987654 } },
				{ { t = "bankdeposit", item = 2836 } },
			}))
			assert.are.same({ { "1", "Coarse Stone", "from the bank", "0" }, { "1", "item 987654", "from the bank", "0" } },
				rows(card, ITEMS))
		end)
	end)

	describe("log quests the guide never uses", function()
		it("lists them with their state", function()
			local card, out = run(guide({ { { t = "turnin", quest = 93089 } } }))
			local s = section(card, UNUSED)
			assert.are.same({ "Quest", "State" }, s.table.columns)
			assert.are.same({ { "Fixture: Red Bandanas (20)", "ready to hand in" } }, s.table.rows)
			assert.are.equal(1, out.unused)
			card = run(guide({ { { t = "isOnQuest", quest = 930002 } } }))
			assert.are.same({ { "What Comes Next (13)", "open" } }, rows(card, UNUSED))
		end)

		it("says so when every log quest is used, or the log is empty", function()
			local card = run(guide({ { { t = "turnin", quest = 93089 }, { t = "complete", quest = 930002 } } }))
			assert.are.same({}, rows(card, UNUSED))
			assert.are.same({ "The guide uses every quest in your log from here on." }, section(card, UNUSED).lines)
			snap.quests.log = ns.Json.array({})
			card = run(guide({ { { t = "hs" } } }))
			assert.are.same({ "Your quest log is empty." }, section(card, UNUSED).lines)
		end)
	end)

	describe("level", function()
		it("gives the first level the guide names ahead, against yours", function()
			local card = run(guide({ { { t = "hs" } }, { { t = "xp", level = 26, xp = 500 } }, { { t = "xp", level = 30 } } }))
			assert.are.same({ "Step 2 asks for level 26; you are level 24." }, section(card, LEVEL).lines)
			card = run(guide({ { { t = "hs" }, level = 22 }, { { t = "xp", level = 26 } } }))
			assert.are.same({ "Step 1 is written for level 22; you are level 24." }, section(card, LEVEL).lines)
			card = run(guide({ { { t = "maxlevel", level = 20 } } }))
			assert.are.same({ "Step 1 is for level 20 or lower; you are level 24." }, section(card, LEVEL).lines)
		end)

		it("says so when the guide names no level", function()
			local card = run(guide({ { { t = "xp" } }, { { t = "accept", quest = 940001 } } }))
			assert.are.same({ "The guide names no level from here on." }, section(card, LEVEL).lines)
		end)

		it("adds up the experience of hand-ins the character already made", function()
			local card = run(guide({
				{ { t = "turnin", quest = 166 } }, -- done, 1500
				{ { t = "turnin", quest = 94369 }, { t = "turnin", quest = 94369 } }, -- done, 600, counted once
				{ { t = "turnin", quest = 940001 } }, -- not done
				{ { t = "accept", quest = 166 } },
			}))
			assert.are.same({ "The guide names no level from here on.",
				"The guide counted on about 2100 experience from quests that are already done." }, section(card, LEVEL).lines)
		end)
	end)

	describe("limits", function()
		local function many(n, t)
			local steps = {}
			for i = 1, n do
				data.quests[960000 + i] = { n = "Bulk " .. i, lvl = 20, min = 15, side = 0, pre = 950099 }
				steps[i] = { { t = t, quest = 960000 + i } }
			end
			data.quests[950099] = { n = "Bulk start", lvl = 20, min = 15, side = 0 }
			return steps
		end

		it("shows at most 15 rows a section and says how many more there are", function()
			local card, out = run(guide(many(40, "turnin")))
			assert.are.equal(15, #rows(card, HAND))
			assert.are.same({ "and 25 more." }, section(card, HAND).lines)
			assert.are.equal(40, out.handIns)
			card = run(guide(many(16, "accept")))
			assert.are.equal(15, #rows(card, BLOCKED))
			assert.are.same({ "and 1 more." }, section(card, BLOCKED).lines)
		end)

		it("shows at most 60 rows in all", function()
			local steps = many(40, "turnin")
			for i = 1, 40 do
				steps[#steps + 1] = { { t = "accept", quest = 960000 + 100 + i } }
				data.quests[960000 + 100 + i] = { n = "More " .. i, lvl = 20, min = 15, side = 0, pre = 950099 }
				steps[#steps + 1] = { { t = "bankwithdraw", item = 500000 + i } }
			end
			local log = ns.Json.array({})
			for i = 1, 25 do
				log[i] = { id = 970000 + i, title = "Log " .. i, level = 20, complete = false }
			end
			snap.quests.log = log
			local card = run(guide(steps))
			local total = 0
			for _, s in ipairs(card.sections) do
				total = total + (s.table and #s.table.rows or 0)
				assert.is_true((s.table and #s.table.rows or 0) <= 15, s.heading)
			end
			assert.are.equal(60, total)
			assert.are.same({ "and 10 more." }, section(card, UNUSED).lines)
		end)

		it("a guide of 2,500 steps with 12 elements each gives a valid card", function()
			local steps = {}
			for i = 1, 2500 do
				steps[i] = {}
				for j = 1, 12 do
					steps[i][j] = { t = (j % 2 == 0) and "turnin" or "accept", quest = 1000000 + i * 12 + j }
				end
			end
			local card, out = run(guide(steps, { truncated = true }))
			assert.are.equal(15, #rows(card, HAND))
			assert.are.equal(15000, out.handIns)
		end)

		it("yields at the checkpoint in a long guide", function()
			local steps = {}
			for i = 1, 1200 do
				steps[i] = { { t = "turnin", quest = 1000000 + i } }
			end
			snap.guide = guide(steps)
			local calls = 0
			local ctx = helper.ctx(ns, { data = data, snapshot = snap, checkpoint = function()
				calls = calls + 1
			end })
			ns.Guide.check(ctx, {})
			assert.is_true(calls >= 4, "checkpoint calls: " .. calls)
		end)
	end)

	describe("through the registry", function()
		it("guide_check takes no arguments and runs Guide.check", function()
			snap.guide = guide({ { { t = "turnin", quest = 940001 } } })
			local card, out = ns.Registry.run(helper.ctx(ns, { data = data, snapshot = snap }), "guide_check",
				ns.Json.object({}))
			assert.are.equal("Guide check", card.title)
			assert.are.equal(1, out.handIns)
			local def
			for _, t in ipairs(ns.Registry.list()) do
				if t.name == "guide_check" then
					def = t
				end
			end
			assert.are.equal("lua", def.host)
			assert.is_truthy(def.description:find("active RestedXP guide only", 1, true))
			assert.is_nil(def.description:find("%. %u")) -- one sentence
			assert.are.equal("error", ns.Registry.run(helper.ctx(ns, { data = data, snapshot = snap }), "guide_check",
				ns.Json.object({ step = 3 })).kind)
		end)
	end)
end)
