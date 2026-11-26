local S = require("tests.lua.stub.support")

-- The RestedXP adapter (contract 9.5c), the snapshot part `guide` it fills (5.2, 9.7) and the guide check in the
-- game (11.8). The stub's RXP and RXPCData (tests/lua/stub/api.lua) have the field names read in RestedXP's own
-- files; how the real addon behaves in the client is unverified until tried there. Every step, quest id and name
-- below is made up for the test: nothing of a real guide is in this file.

-- A guide in RestedXP's shape: eight steps, the player on the second.
local function model()
	return {
		guide = {
			name = "|cff00ff00Fixture|r Guide 20-30", displayname = "not used", key = "fixture",
			steps = {
				{ elements = { { tag = "accept", questId = 940001, text = "never read" } }, completed = true },
				{ level = 22, elements = { { tag = "turnin", questId = 940001 }, { tag = "accept", questId = 94946 },
					{ tag = "goto", x = 10, y = 20, zone = 1436 } } },
				{ elements = { { tag = "goto", x = 1, y = 2 }, { tag = "text", text = "words of the guide" } } },
				{ elements = { { tag = "complete", questId = 94946, obj = 1 },
					{ tag = "collect", id = 2841, ids = "2841", qty = 20, questId = 94946, includeBank = true, objFlags = 0,
						subtract = false, checkObjectives = false, ignoreTurnIn = false, text = "never read" } } },
				{ elements = { { tag = "fp", fpId = 2 }, { tag = "fly", location = "SOMEWHERE" }, { tag = "hs" },
					{ tag = "home", location = "An Inn" } } },
				{ completed = true, elements = { { tag = "bankdeposit", items = { 2835, "An Item Name" } },
					{ tag = "bankwithdraw", items = { 2840, 2836 } }, { tag = "bankwithdraw", items = { "Words" } } } },
				{ elements = { { tag = "xp", level = 26, xp = 0.5 }, { tag = "xp", level = 26, xp = 1500 },
					{ tag = "maxlevel", level = 30, xp = 0 } } },
				{ elements = { { tag = "isQuestTurnedIn", questIds = { 166, 940002 }, account = true },
					{ tag = "isQuestComplete", questId = 7, account = true }, { tag = "isOnQuest", questIds = { 8 } },
					{ tag = "daily", ids = { 9, 10 } }, { tag = "dailyturnin", questId = 9 },
					{ tag = "isQuestAvailable", questIds = { 11 }, account = "yes" } } },
			},
		},
		current = 2,
		stepSkip = { [5] = true },
		flightPaths = { [4] = "A Town", [2] = "A City", [1.5] = "half", name = "word" },
	}
end

local function step(i, els, extra)
	local s = { i = i, shown = true, skipped = false, done = false, els = els }
	for k, v in pairs(extra or {}) do
		s[k] = v
	end
	return s
end

-- What the adapter makes of model().
local function expected()
	return {
		at = S.NOW, name = "Fixture Guide 20-30", current = 2, total = 8,
		steps = {
			step(2, { { t = "turnin", quest = 940001 }, { t = "accept", quest = 94946 } }, { level = 22 }),
			step(4, { { t = "complete", quest = 94946, obj = 1 },
				{ t = "collect", item = 2841, qty = 20, quest = 94946, bank = true } }),
			step(5, { { t = "fp", fp = 2 }, { t = "fly" }, { t = "hs" }, { t = "home" } }, { skipped = true }),
			step(6, { { t = "bankdeposit", item = 2835 }, { t = "bankwithdraw", item = 2840 },
				{ t = "bankwithdraw", item = 2836 }, { t = "bankwithdraw" } }, { done = true }),
			step(7, { { t = "xp", level = 26 }, { t = "xp", level = 26, xp = 1500 },
				{ t = "maxlevel", level = 30, xp = 0 } }),
			step(8, { { t = "isQuestTurnedIn", quest = 166, account = true },
				{ t = "isQuestTurnedIn", quest = 940002, account = true }, { t = "isQuestComplete", quest = 7, account = true },
				{ t = "isOnQuest", quest = 8 }, { t = "daily", quest = 9 }, { t = "daily", quest = 10 },
				{ t = "dailyturnin", quest = 9 }, { t = "isQuestAvailable", quest = 11 } }),
		},
		flights = { 2, 4 },
		accountDone = {},
	}
end

-- Every value the code under test asks issecretvalue or issecrettable about. The adapter asks about each value it
-- reads before it looks at it, so a value that is not in here was not looked at.
local function probe(w)
	local seen = {}
	for _, name in ipairs({ "issecretvalue", "issecrettable" }) do
		local real = w.env[name]
		rawset(w.env, name, function(v)
			if v ~= nil then
				seen[v] = true
			end
			return real(v)
		end)
	end
	return seen
end

describe("the RestedXP adapter", function()
	local w, RXP

	before_each(function()
		w = S.login()
		RXP = w.ns.Adapters.RestedXP
	end)

	it("absent: not available and no guide", function()
		assert.is_false(RXP.available())
		assert.is_nil(RXP.extract())
	end)

	it("its tables without the addon being loaded are not used", function()
		local r = w:enableRestedXP(model())
		local seen = probe(w)
		w.addons.RXPGuides = nil
		assert.is_false(RXP.available())
		assert.is_false(RXP.active())
		assert.is_nil(RXP.extract())
		assert.is_nil(seen[rawget(w.env, "RXP")])
		assert.is_nil(seen[r.guide])
		w.addons.RXPGuides = true
		assert.is_table(RXP.extract())
		assert.is_true(seen[rawget(w.env, "RXP")]) -- the probe does see what is read
		assert.is_true(seen[r.guide])
	end)

	it("the addon with no guide table has no active guide, and without its own table is not available", function()
		local r = w:enableRestedXP(model())
		r.guide = false
		assert.is_true(RXP.available())
		assert.is_false(RXP.active())
		assert.is_nil(RXP.extract())
		for _, bad in ipairs({ "guide", 7, true }) do
			r.guide = bad
			assert.is_true(RXP.available())
			assert.is_false(RXP.active())
			assert.is_nil(RXP.extract())
		end
		r.guide = model().guide
		assert.is_true(RXP.available())
		assert.is_true(RXP.active())
		for _, root in ipairs({ false, "RXP", 3, w:secretTable({}) }) do
			rawset(w.env, "RXP", root or nil)
			assert.is_false(RXP.available())
			assert.is_false(RXP.active())
			assert.is_nil(RXP.extract())
		end
	end)

	it("RestedXP's empty guide is no guide: available, not active", function()
		w:enableRestedXP({ guide = { empty = true, name = "", steps = { { elements = { { tag = "hs" } } } } } })
		assert.is_true(RXP.available())
		assert.is_false(RXP.active())
		assert.is_nil(RXP.extract())
	end)

	it("active means a guide with steps and a current step among them", function()
		local r = w:enableRestedXP(model())
		assert.is_true(RXP.active())
		for _, bad in ipairs({ 0, 9, 2.5, "2", false }) do
			r.current = bad
			assert.is_false(RXP.active(), tostring(bad))
			assert.is_true(RXP.available())
		end
		r.current = 8
		assert.is_true(RXP.active())
		r.guide = { name = "No steps" }
		assert.is_false(RXP.active())
		assert.is_true(RXP.available())
		r.guide = false
		assert.is_false(RXP.active())
		assert.is_true(RXP.available()) -- RestedXP is there; it has no guide
		r.guide = { name = "Empty list", steps = {} }
		assert.is_false(RXP.active())
		r.guide = model().guide
		assert.is_true(RXP.active())
		rawset(w.env, "RXPCData", nil)
		assert.is_false(RXP.active())
		assert.is_true(RXP.available())
		assert.are.same({}, r.calls)
	end)

	it("copies the active guide from the current step on, as plain data", function()
		w:enableRestedXP(model())
		assert.are.same(expected(), RXP.extract())
	end)

	it("a step without anything we keep is left out, unless the player stands on it", function()
		local m = model()
		m.current = 3
		w:enableRestedXP(m)
		local g = RXP.extract()
		assert.are.equal(3, g.current)
		assert.are.same(step(3, {}), g.steps[1])
		assert.are.equal(4, g.steps[2].i)
		assert.are.equal(6, #g.steps)
	end)

	it("a guide without a title we can read has an empty name, and a long one is cut to 80 characters", function()
		local m = model()
		m.guide.name = nil
		m.guide.displayname = "|cffffffffShown|r |Tpath:0|t\1name"
		local r = w:enableRestedXP(m)
		assert.are.equal("Shown name", RXP.extract().name)
		m.guide.displayname = 12
		assert.are.equal("", RXP.extract().name)
		m.guide.name = string.rep("é", 100)
		assert.are.equal(string.rep("é", 80), RXP.extract().name)
		m.guide.name = w:secret("a secret title")
		m.guide.displayname = w:secret("another")
		assert.are.equal("", RXP.extract().name)
		assert.are.same({}, r.calls)
	end)

	it("looks at the first 256 bytes of a name only, before it cleans it", function()
		local m = model()
		w:enableRestedXP(m)
		-- 300 pipes are cleaned away; the word behind them is past the 256 bytes and never looked at
		m.guide.name = string.rep("|", 300) .. "Tail"
		m.guide.displayname = nil
		assert.are.equal("", RXP.extract().name)
		m.guide.name = string.rep("|", 250) .. "Head and more"
		assert.are.equal("Head a", RXP.extract().name)
		-- a character cut in half by the 256 bytes is dropped, not kept as a broken byte
		local four = "\240\159\152\128" -- one character of four bytes
		m.guide.name = "ab" .. string.rep(four, 70)
		assert.are.equal("ab" .. string.rep(four, 63), RXP.extract().name)
		m.guide.name = "a" .. string.rep("é", 200)
		assert.are.equal("a" .. string.rep("é", 79), RXP.extract().name)
		-- 40,000 bytes of unclosed texture codes: the first 256 are cleaned, at once
		m.guide.name = string.rep("|T", 20000)
		local started = os.clock()
		assert.are.equal(string.rep("T", 80), RXP.extract().name)
		assert.is_true(os.clock() - started < 0.1)
	end)

	it("writes nothing and calls nothing, and never looks at a word of the guide", function()
		local m = model()
		-- RestedXP's IsStepShown writes a setting of its own on this client; the adapter must not call it
		m.isStepShown = function()
			error("IsStepShown changes RestedXP's settings")
		end
		m.fields = { settings = { profile = { phase = 6 } }, SetStep = function() end, ReloadGuide = function() end }
		local r = w:enableRestedXP(m)
		local seen = probe(w)
		local before = r.fingerprint()
		local first = RXP.extract()
		local second = RXP.extract()
		assert.are.same(expected(), first)
		assert.are.same(first, second)
		assert.are.same({}, r.calls)
		assert.are.equal(before, r.fingerprint())
		-- looked at: the guide and its steps. Not looked at: step text, RestedXP's settings, an element's way back
		assert.is_true(seen[m.guide])
		assert.is_true(seen[m.guide.steps[2]])
		assert.is_nil(seen["never read"])
		assert.is_nil(seen["words of the guide"])
		assert.is_nil(seen["SOMEWHERE"])
		assert.is_nil(seen["A City"])
		assert.is_nil(seen[m.fields.settings])
		assert.is_nil(seen["fixture"])
		assert.is_true(RXP.available())
		assert.is_true(RXP.active())
		assert.are.same({}, r.calls)
		assert.are.equal(before, r.fingerprint())
	end)

	it("runs no metamethod of RestedXP's tables: neither __index nor __newindex", function()
		local m = model()
		local r = w:enableRestedXP(m)
		local ran = {}
		local done = {}
		local function watch(t, label)
			if type(t) ~= "table" or done[t] then
				return
			end
			done[t] = true
			for k, v in next, t do
				watch(v, label .. "." .. tostring(k))
			end
			setmetatable(t, {
				__index = function(_, k)
					ran[#ran + 1] = label .. " __index " .. tostring(k)
				end,
				__newindex = function(_, k)
					ran[#ran + 1] = label .. " __newindex " .. tostring(k)
				end,
				__call = function()
					ran[#ran + 1] = label .. " __call"
				end,
			})
		end
		watch(rawget(w.env, "RXP"), "RXP")
		watch(rawget(w.env, "RXPCData"), "RXPCData")
		local before = r.fingerprint()
		assert.are.same(expected(), RXP.extract())
		assert.is_true(RXP.available())
		assert.is_true(RXP.active())
		assert.are.same({}, ran)
		assert.are.same({}, r.calls)
		assert.are.equal(before, r.fingerprint())
		-- a table that keeps its values behind __index reads as empty: no guide, and still nothing runs
		local real = rawget(w.env, "RXP")
		rawset(w.env, "RXP", setmetatable({}, { __index = function(_, k)
			ran[#ran + 1] = "hidden __index " .. tostring(k)
			return rawget(real, k)
		end }))
		assert.is_true(RXP.available())
		assert.is_false(RXP.active())
		assert.is_nil(RXP.extract())
		assert.are.same({}, ran)
	end)

	it("hands back a copy: changing it changes nothing of RestedXP's, and nothing is kept between calls", function()
		local r = w:enableRestedXP(model())
		local before = r.fingerprint()
		local g = RXP.extract()
		g.steps[1].els[1].quest = 1
		g.steps = nil
		g.flights[1] = 99
		assert.are.equal(before, r.fingerprint())
		assert.are.same(expected(), RXP.extract())
		-- RestedXP loads another guide: a new table, other steps, another place
		r:setGuide({ name = "Another Fixture", steps = { { elements = { { tag = "hs" } } },
			{ elements = { { tag = "accept", questId = 5 } } } } })
		r.current = 1
		r.stepSkip = {}
		local other = RXP.extract()
		assert.are.equal("Another Fixture", other.name)
		assert.are.equal(2, other.total)
		assert.are.same({ step(1, { { t = "hs" } }), step(2, { { t = "accept", quest = 5 } }) }, other.steps)
	end)

	describe("hostile shapes", function()
		it("functions in fields are never called and never kept", function()
			local m = model()
			local fn = function()
				error("called")
			end
			m.guide.steps[2].elements[1].questId = fn
			m.guide.steps[2].elements[2].tag = fn
			m.guide.steps[2].level = fn
			m.guide.steps[2].completed = fn
			m.guide.steps[2].xpgate = fn -- a tag function RestedXP keeps on a step
			m.guide.steps[4].elements[2].qty = fn
			m.guide.steps[7].elements = fn
			m.guide.steps[8] = fn
			m.stepSkip[2] = fn
			local r = w:enableRestedXP(m)
			local g = RXP.extract()
			assert.are.same({}, r.calls)
			assert.are.same(step(2, {}), g.steps[1])
			assert.are.same({ t = "collect", item = 2841, quest = 94946, bank = true }, g.steps[2].els[2])
			assert.are.same({ 2, 4, 5, 6 }, { g.steps[1].i, g.steps[2].i, g.steps[3].i, g.steps[4].i })
			assert.are.equal(4, #g.steps)
			assert.are.equal(8, g.total) -- the eighth entry is no step we can read, but it is counted
			assert.is_true(w.ns.Schema.validate("snapshot", w.ns.Snapshot.build({})))
		end)

		it("an element's reference back to its step is never followed", function()
			local m = model()
			local r = w:enableRestedXP(m)
			local el = m.guide.steps[2].elements[1]
			assert.are.equal(m.guide.steps[2], el.step) -- the cycle RestedXP builds
			el.step.elements[1].step.loop = el.step
			local before = r.fingerprint()
			assert.are.same(expected(), RXP.extract())
			assert.are.equal(before, r.fingerprint())
		end)

		it("a secret value counts as absent", function()
			local m = model()
			m.guide.steps[2].elements[1].questId = w:secret(940001)
			m.guide.steps[2].elements[2] = w:secret({ tag = "accept", questId = 94946 })
			m.guide.steps[2].level = w:secret(22)
			m.guide.steps[4] = w:secretTable({ elements = { { tag = "accept", questId = 1 } } })
			m.guide.steps[5].elements = w:secretTable({ { tag = "hs" } })
			m.guide.steps[6].completed = w:secret(true)
			m.guide.steps[8].elements[1].account = w:secret(true)
			m.guide.steps[8].elements[1].questIds[1] = w:secret(166)
			m.stepSkip[5] = w:secret(true)
			m.flightPaths[2] = w:secret("A City")
			local r = w:enableRestedXP(m)
			local g = RXP.extract()
			assert.are.same(step(2, {}), g.steps[1])
			assert.are.same({ 2, 6, 7, 8 }, { g.steps[1].i, g.steps[2].i, g.steps[3].i, g.steps[4].i })
			assert.is_false(g.steps[2].done)
			assert.are.same({ t = "isQuestTurnedIn", quest = 940002 }, g.steps[4].els[1])
			assert.are.same({ 2, 4 }, g.flights) -- the key is read, the value never is
			assert.are.same({}, r.calls)
			assert.is_true(w.ns.Schema.validate("snapshot", w.ns.Snapshot.build({})))
		end)

		it("a secret guide, step list, place or root is no guide", function()
			local m = model()
			local r = w:enableRestedXP(m)
			r.current = w:secret(2)
			assert.is_false(RXP.active())
			assert.is_nil(RXP.extract())
			r.current = 2
			assert.is_true(RXP.active())
			m.guide.steps = w:secretTable(m.guide.steps)
			assert.is_false(RXP.active())
			assert.is_nil(RXP.extract())
			r.guide = w:secretTable(model().guide)
			assert.is_false(RXP.active())
			assert.is_nil(RXP.extract())
			r.guide = w:secret({})
			assert.is_false(RXP.active())
			assert.is_nil(RXP.extract())
			assert.is_true(RXP.available())
			rawset(w.env, "RXP", w:secretTable({ currentGuide = model().guide }))
			assert.is_false(RXP.available())
			assert.is_false(RXP.active())
			assert.is_nil(RXP.extract())
		end)

		it("ids and numbers of another kind are left out", function()
			for _, bad in ipairs({ 0, -3, 1.5, 2147483648, "940001", true, {}, 0 / 0, math.huge }) do
				local m = model()
				m.guide.steps[2].elements[1].questId = bad
				m.guide.steps[2].level = bad
				m.guide.steps[4].elements[1].obj = bad
				m.guide.steps[4].elements[2].id = bad
				m.guide.steps[5].elements[1].fpId = bad
				m.guide.steps[7].elements[2].level = bad
				m.guide.steps[8].elements[3].questIds = { bad }
				w = S.login()
				w:enableRestedXP(m)
				local g = w.ns.Adapters.RestedXP.extract()
				local label = tostring(bad)
				assert.are.same({ { t = "accept", quest = 94946 } }, g.steps[1].els, label)
				assert.is_nil(g.steps[1].level, label)
				assert.are.same({ { t = "complete", quest = 94946 } }, g.steps[2].els, label)
				assert.are.same({ t = "fp" }, g.steps[3].els[1], label)
				-- an xp element without a level it can name is no target: left out
				assert.are.same({ { t = "xp", level = 26 }, { t = "maxlevel", level = 30, xp = 0 } }, g.steps[5].els, label)
				assert.are.equal("daily", g.steps[6].els[4].t, label)
				assert.is_true(w.ns.Schema.validate("snapshot", w.ns.Snapshot.build({})), label)
			end
		end)

		it("keeps an xp element only when it is a plain level target", function()
			local m = model()
			m.guide.steps[7].elements = {
				{ tag = "xp", level = 26, xp = 0 },
				{ tag = "xp", level = 27, xp = 1500 },
				{ tag = "xp", level = 28, xp = 0.25 }, -- a quarter into the level: the level is kept, the part is not
				{ tag = "xp", level = 29, xp = -500 }, -- "500 below level 29" is no level 29 target
				{ tag = "xp", level = 30, xp = 0, skipstep = 1 }, -- a rule that skips the step
				{ tag = "xp", level = 30, xp = 0, skipstep = -1, textOnly = true },
				{ tag = "xp", level = 31, xp = 0, reverseLogic = true }, -- "below level 31"
				{ tag = "xp", level = 32, xp = 0, ref = "label" }, -- tied to another step
				{ tag = "xp", xp = 0 },
				{ tag = "xp", level = 33, xp = "0" },
				{ tag = "xp", level = 34, xp = w:secret(0) },
				{ tag = "maxlevel", level = 30, xp = 0, ref = "label" },
			}
			w:enableRestedXP(m)
			assert.are.same({ { t = "xp", level = 26, xp = 0 }, { t = "xp", level = 27, xp = 1500 }, { t = "xp", level = 28 },
				{ t = "maxlevel", level = 30, xp = 0 } }, RXP.extract().steps[5].els)
		end)

		it("a collect counts on the bank only when it is a plain count of one item", function()
			local function collect(change)
				local el = { tag = "collect", id = 2841, ids = "2841", qty = 5, questId = 94946, includeBank = true,
					objFlags = 0, subtract = false, checkObjectives = false, ignoreTurnIn = false, multiplier = 1 }
				for k, v in pairs(change) do
					el[k] = v ~= "absent" and v or nil
				end
				return { elements = { el } }
			end
			local plain = { t = "collect", item = 2841, qty = 5, quest = 94946, bank = true }
			local noBank = { t = "collect", item = 2841, qty = 5, quest = 94946 }
			local cases = {
				{ {}, plain },
				-- the objectives the items count for: with them, holding the quest is not enough
				{ { objFlags = 3 }, { t = "collect", item = 2841, qty = 5, quest = 94946, obj = 3, bank = true } },
				{ { questId = "absent" }, { t = "collect", item = 2841, qty = 5, bank = true } },
				{ { ids = "2841/2842" }, noBank }, -- any of two items will do
				{ { ids = "2842" }, noBank },
				{ { ids = "absent" }, noBank },
				{ { ids = 2841 }, noBank },
				{ { ids = { 2841 } }, noBank },
				{ { ids = string.rep("2841 ", 40) }, noBank },
				{ { subtract = true }, noBank }, -- the count drops with quest progress
				{ { checkObjectives = true, objFlags = 1 }, { t = "collect", item = 2841, qty = 5, quest = 94946, obj = 1 } },
				{ { ignoreIfNone = true }, noBank },
				{ { ignoreTurnIn = true }, noBank },
				{ { profession = "Mining" }, noBank },
				{ { textOnly = true }, noBank }, -- a line without a tick box: the guide does not wait for the items
				{ { textOnly = false }, plain },
				{ { textOnly = w:secret(true) }, noBank },
				{ { includeBank = false }, noBank },
				{ { includeBank = "absent" }, noBank },
				{ { subtract = w:secret(false) }, noBank },
			}
			local m = { guide = { name = "Fixture", steps = {} } }
			for i, c in ipairs(cases) do
				m.guide.steps[i] = collect(c[1])
			end
			w:enableRestedXP(m)
			local g = RXP.extract()
			assert.are.equal(#cases, #g.steps)
			for i, c in ipairs(cases) do
				assert.are.same({ c[2] }, g.steps[i].els, "case " .. i)
			end
			assert.is_true(w.ns.Schema.validate("snapshot", w.ns.Snapshot.build({})))
		end)

		it("a place that is no step of the guide is no guide", function()
			for _, bad in ipairs({ 0, -1, 9, 2.5, "2", false }) do
				local r = w:enableRestedXP(model())
				r.current = bad
				assert.is_nil(RXP.extract(), tostring(bad))
			end
		end)

		it("tables of another shape give what can be read, never a Lua error", function()
			local m = model()
			m.guide.steps[2].elements = "elements"
			m.guide.steps[4].elements[1] = 12
			m.guide.steps[6].elements[2].items = "2840"
			m.guide.steps[8].elements[1].questIds = 166
			m.guide.steps[8].elements[4].ids = { "nine", {}, 10 }
			m.stepSkip = "none"
			m.flightPaths = 7
			w:enableRestedXP(m)
			local g = RXP.extract()
			assert.are.same(step(2, {}, { level = 22 }), g.steps[1])
			assert.are.same({ { t = "collect", item = 2841, qty = 20, quest = 94946, bank = true } }, g.steps[2].els)
			assert.is_false(g.steps[3].skipped)
			assert.are.same({ t = "bankwithdraw" }, g.steps[4].els[2])
			assert.are.same({ t = "isQuestComplete", quest = 7, account = true }, g.steps[6].els[1])
			assert.are.same({ t = "daily", quest = 10 }, g.steps[6].els[3])
			assert.are.same({}, g.flights)
		end)

		it("a step that is no table is passed over, and the copy says it was read in part", function()
			local m = model()
			m.guide.steps[3] = 7
			w:enableRestedXP(m)
			local g = RXP.extract()
			assert.is_true(g.partial)
			assert.is_nil(g.truncated)
			for _, kept in ipairs(g.steps) do
				assert.are_not.equal(3, kept.i)
			end
			-- the fixture as it is has no such step
			w = S.login()
			w:enableRestedXP(model())
			assert.is_nil(w.ns.Adapters.RestedXP.extract().partial)
		end)

		it("a table that would raise on every read is no guide, and is not made to raise", function()
			local raised = 0
			local raising = setmetatable({}, { __index = function()
				raised = raised + 1
				error("no reading")
			end })
			w:enableRestedXP(model())
			rawset(w.env, "RXP", raising)
			assert.is_false(RXP.active())
			assert.is_nil(RXP.extract())
			w:enableRestedXP(model())
			assert.is_table(RXP.extract())
			rawset(w.env, "RXPCData", raising)
			assert.is_false(RXP.active())
			assert.is_nil(RXP.extract())
			assert.are.equal(0, raised)
		end)
	end)

	describe("account-wide completion", function()
		it("lists the named quests the account finished and this character did not, sorted", function()
			w:enableRestedXP(model())
			w.state.completed = { 166, 7 }
			w.state.accountCompleted = { [166] = true, [940002] = true, [94946] = true, [7] = true, [555] = true }
			assert.are.same({ 94946, 940002 }, RXP.extract().accountDone)
		end)

		it("asks about each named quest once", function()
			w:enableRestedXP(model())
			w.state.questFlagCalls = 0
			RXP.extract()
			-- nine different quests are named from the current step on; two questions each at most
			assert.is_true(w.state.questFlagCalls <= 18, "calls: " .. w.state.questFlagCalls)
			assert.is_true(w.state.questFlagCalls >= 9)
		end)

		it("a function that raises, is missing or answers with a secret counts as not finished", function()
			w:enableRestedXP(model())
			w.state.accountCompleted = { [940002] = w:secret(true), [94946] = "yes", [8] = 1 }
			assert.are.same({}, RXP.extract().accountDone)
			w.env.C_QuestLog.IsQuestFlaggedCompletedOnAccount = function()
				error("no")
			end
			assert.are.same({}, RXP.extract().accountDone)
			w.env.C_QuestLog.IsQuestFlaggedCompletedOnAccount = nil
			w.env.C_QuestLog.IsQuestFlaggedCompleted = nil
			assert.are.same(expected(), RXP.extract())
		end)
	end)

	describe("limits", function()
		local function long(n, perStep)
			local steps = {}
			for i = 1, n do
				local els = {}
				for j = 1, perStep or 1 do
					els[j] = { tag = "accept", questId = 2000000000 + i * 16 + j }
				end
				steps[i] = { elements = els }
			end
			return { guide = { name = "Long Fixture", steps = steps } }
		end

		it("no limit reached: neither truncated nor partial", function()
			w:enableRestedXP(long(2500, 1))
			local g = RXP.extract()
			assert.are.equal(2500, #g.steps)
			assert.are.equal(2500, g.total)
			assert.is_nil(g.truncated)
			assert.is_nil(g.partial)
		end)

		it("reads 4,000 steps and keeps 2,500", function()
			w:enableRestedXP(long(4100, 1))
			local g = RXP.extract()
			assert.are.equal(4000, g.total)
			assert.are.equal(2500, #g.steps)
			assert.are.equal(2500, g.steps[2500].i)
			assert.is_true(g.truncated)
			assert.is_nil(g.partial)
			w = S.login()
			local m = long(4000, 1)
			m.current = 3990
			w:enableRestedXP(m)
			g = w.ns.Adapters.RestedXP.extract()
			assert.are.equal(11, #g.steps)
			assert.is_nil(g.truncated)
			-- every step counted, 2,500 of them kept: later steps were not read, so truncated
			w = S.login()
			w:enableRestedXP(long(3000, 1))
			g = w.ns.Adapters.RestedXP.extract()
			assert.are.equal(3000, g.total)
			assert.are.equal(2500, #g.steps)
			assert.is_true(g.truncated)
			assert.is_nil(g.partial)
		end)

		it("keeps 12 elements a step", function()
			w:enableRestedXP(long(3, 13))
			local g = RXP.extract()
			assert.are.equal(12, #g.steps[1].els)
			assert.are.equal(3, g.total)
			assert.are.equal(3, #g.steps)
			-- a cut inside a step: every step was read, so partial and not truncated
			assert.is_true(g.partial)
			assert.is_nil(g.truncated)
			w = S.login()
			local m = long(1, 1)
			m.guide.steps[1].elements = { { tag = "isQuestTurnedIn", questIds = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13 } } }
			w:enableRestedXP(m)
			g = w.ns.Adapters.RestedXP.extract()
			assert.are.equal(12, #g.steps[1].els)
			assert.is_true(g.partial)
			assert.is_nil(g.truncated)
		end)

		it("keeps the 600 lowest flight ids", function()
			local m = long(1, 1)
			m.flightPaths = {}
			for i = 1, 700 do
				m.flightPaths[i * 3] = "name"
			end
			w:enableRestedXP(m)
			local g = RXP.extract()
			assert.are.equal(600, #g.flights)
			assert.are.equal(3, g.flights[1])
			assert.are.equal(1800, g.flights[600])
			-- no flag: the card has no section on flight points, so a cut there changes nothing a player reads
			assert.is_nil(g.partial)
			assert.is_nil(g.truncated)
		end)

		it("looks at 32 entries of an element's list, and says partial when the list is longer", function()
			local function guideWith(n)
				local items = {}
				for i = 1, n - 1 do
					items[i] = "A Name " .. i
				end
				items[n] = 2836
				return { guide = { name = "Fixture", steps = { { elements = { { tag = "bankwithdraw", items = items } } } } } }
			end
			w:enableRestedXP(guideWith(32))
			local g = RXP.extract()
			assert.are.same({ { t = "bankwithdraw", item = 2836 } }, g.steps[1].els)
			assert.is_nil(g.partial)
			w = S.login()
			w:enableRestedXP(guideWith(33))
			g = w.ns.Adapters.RestedXP.extract()
			assert.are.same({ { t = "bankwithdraw" } }, g.steps[1].els) -- the id at place 33 is not looked at
			assert.is_true(g.partial)
			assert.is_nil(g.truncated)
			-- the same for a list of quests, also in a step that is left out because nothing of it could be kept
			w = S.login()
			local ids = {}
			for i = 1, 33 do
				ids[i] = i <= 32 and "x" or 940001
			end
			w:enableRestedXP({ guide = { name = "Fixture", steps = { { elements = { { tag = "hs" } } },
				{ elements = { { tag = "daily", ids = ids } } } } } })
			g = w.ns.Adapters.RestedXP.extract()
			assert.are.equal(1, #g.steps)
			assert.are.equal(2, g.total)
			assert.is_true(g.partial)
		end)

		it("asks the client about 3,000 named quests at most, and says partial beyond that", function()
			w:enableRestedXP(long(300, 12)) -- 3,600 different quests
			w.state.questFlagCalls = 0
			local g = RXP.extract()
			assert.are.equal(300, #g.steps)
			assert.is_true(w.state.questFlagCalls <= 6000, "calls: " .. w.state.questFlagCalls)
			assert.is_true(g.partial)
			assert.is_nil(g.truncated)
		end)
	end)
end)

describe("the snapshot part guide (5.2, 9.7)", function()
	local w

	before_each(function()
		w = S.login()
	end)

	local function decodeSnap(text)
		local kind, payload = w.ns.Codec.decode(text, "snap")
		assert.are.equal("snap", kind, kind == nil and (payload.code .. ": " .. tostring(payload.message)) or nil)
		return payload
	end

	it("is absent without RestedXP, and with RestedXP but no guide", function()
		assert.is_nil(w.ns.Snapshot.build({}).guide)
		w:enableRestedXP({ guide = { empty = true, steps = {} } })
		local snap = w.ns.Snapshot.build({})
		assert.is_nil(snap.guide)
		assert.is_nil(snap.omitted)
		assert.is_nil(snap.hidden)
		-- no active guide: a compact snapshot left no guide out and does not say it did
		assert.are.same({ "quests.completed" }, w.ns.Snapshot.build({ compact = true }).omitted)
	end)

	it("holds the guide when one is active, is schema-valid and survives the codec", function()
		w:enableRestedXP(model())
		local snap = assert(w.ns.Snapshot.build({}))
		assert.are.same(expected(), snap.guide)
		assert.is_true(w.ns.Schema.validate("snapshot", snap))
		local text = assert(w.ns.Snapshot.encode({}))
		assert.are.same(expected(), decodeSnap(text).guide)
		local _, saved = w.ns.Snapshot.save()
		assert.are.same(expected(), saved.guide)
	end)

	it("is read fresh each time a snapshot is built", function()
		local r = w:enableRestedXP(model())
		assert.are.equal(2, w.ns.Snapshot.build({}).guide.current)
		r.current = 4
		assert.are.equal(4, w.ns.Snapshot.build({}).guide.current)
	end)

	it("an adapter that raises costs the guide part only", function()
		w:enableRestedXP(model())
		w.ns.Adapters.RestedXP.extract = function()
			error("adapter bug")
		end
		local snap = assert(w.ns.Snapshot.build({}))
		assert.is_nil(snap.guide)
		assert.are.equal("Testchar", snap.character.name)
		assert.are.same({ "guide" }, snap.hidden)
		assert.is_true(w.ns.Schema.validate("snapshot", snap))
	end)

	it("the compact snapshot leaves the guide out and says so, without reading it", function()
		local r = w:enableRestedXP(model())
		local before = r.fingerprint()
		w.state.questFlagCalls = 0
		local snap = assert(w.ns.Snapshot.build({ compact = true }))
		assert.is_nil(snap.guide)
		assert.are.same({ "guide", "quests.completed" }, snap.omitted)
		assert.are.equal(0, w.state.questFlagCalls) -- the guide was not copied: no quest was asked about
		assert.are.equal(before, r.fingerprint())
		assert.are.same({}, r.calls)
		assert.is_true(w.ns.Schema.validate("snapshot", snap))
	end)

	it("is built only where it is needed: not for the snapshot of another tool's run", function()
		w:enableRestedXP(model())
		w.state.questFlagCalls = 0
		local snap = assert(w.ns.Snapshot.build({ guide = false }))
		assert.is_nil(snap.guide)
		assert.is_nil(snap.omitted)
		assert.are.equal(0, w.state.questFlagCalls)
		assert.is_true(w.ns.Runner.run("what_next", {}))
		w:run(200)
		assert.are.equal("What to do next", w.ns.UI.Window.cards()[1].title)
		assert.are.equal(0, w.state.questFlagCalls)
		-- the check itself, a saved snapshot and the snapshot that goes with a question do hold it
		assert.is_true(w.ns.Runner.run("guide_check", {}))
		w:run(200)
		assert.are.equal("Guide check", w.ns.UI.Window.cards()[1].title)
		assert.is_true(w.state.questFlagCalls > 0)
		local _, saved = w.ns.Snapshot.save()
		assert.are.same(expected(), saved.guide)
		local _, asked = w.ns.Snapshot.encode({ forCopy = true })
		assert.are.same(expected(), asked.guide)
	end)

	local function bigGuide(steps)
		local m = { guide = { name = "Long Fixture", steps = {} } }
		for i = 1, steps do
			local els = {}
			for j = 1, 12 do
				els[j] = { tag = "accept", questId = 2000000000 + i * 16 + j }
			end
			m.guide.steps[i] = { elements = els }
		end
		return m
	end

	it("the copy text drops the guide first, and quests.completed only when that is not enough", function()
		w:enableRestedXP(bigGuide(200))
		local full = assert(w.ns.Snapshot.encode({}))
		assert.is_true(#full > 65535, "the full snapshot is " .. #full)
		local text = assert(w.ns.Snapshot.copyText())
		assert.is_true(#text <= 65535)
		local snap = decodeSnap(text)
		assert.is_nil(snap.guide)
		assert.are.same({ "guide" }, snap.omitted)
		assert.are.same({ 4, 6 }, snap.quests.completed)
		-- the saved snapshot stays complete
		assert.are.equal(200, #decodeSnap(S.db(w).snapshots[S.KEY]).guide.steps)

		local many = {}
		for i = 1, 20000 do
			many[i] = 100000 + i
		end
		w.state.completed = many
		snap = decodeSnap(assert(w.ns.Snapshot.copyText()))
		assert.are.same({ "guide", "quests.completed" }, snap.omitted)
		assert.is_nil(snap.guide)
		assert.is_nil(snap.quests.completed)
		-- the question's copy text follows the same order
		w.state.completed = { 4, 6 }
		local askText, askSnap = w.ns.Snapshot.encode({ forCopy = true })
		assert.is_true(#askText <= 65535)
		assert.are.same({ "guide" }, askSnap.omitted)
	end)

	it("a guide too large for the codec is left out of the saved snapshot instead of losing the snapshot", function()
		w:enableRestedXP(bigGuide(2500))
		local text, snap, key = w.ns.Snapshot.save()
		assert.is_string(text)
		assert.are.equal(S.KEY, key)
		assert.is_nil(snap.guide)
		assert.are.same({ "guide" }, snap.omitted)
		assert.are.same({ "guide" }, decodeSnap(S.db(w).snapshots[S.KEY]).omitted)
		-- the tool in the game still gets the guide: the runner hands it the built snapshot, not the encoded one
		assert.are.equal(2500, #w.ns.Snapshot.build({}).guide.steps)
	end)
end)

describe("the guide check in the game (11.8)", function()
	local w

	before_each(function()
		w = S.login() -- a level 24 warrior on data-mini, quest 93089 in the log, quests 4 and 6 done
	end)

	local function card()
		assert.is_true(w.ns.Runner.run("guide_check", {}))
		w:run(200)
		local c = w.ns.UI.Window.cards()[1]
		assert.is_true(w.ns.Cards.validate(c))
		return c
	end

	local function section(c, heading)
		for _, s in ipairs(c.sections) do
			if s.heading == heading then
				return s
			end
		end
	end

	it("without RestedXP: a short card that says so, no Ask action, no Lua error", function()
		local c = card()
		assert.are.equal("missing", c.kind)
		assert.are.equal("No RestedXP guide to check", c.title)
		assert.are.same({}, S.actionTypes(c))
	end)

	it("with RestedXP but no active guide: the same card", function()
		w:enableRestedXP({ guide = { empty = true, steps = {} } })
		assert.are.equal("missing", card().kind)
	end)

	it("checks the guide as it is when the tool runs, and offers to ask the helper for the plan", function()
		local r = w:enableRestedXP(model())
		local c = card()
		assert.are.equal("whatnext", c.kind)
		assert.are.equal("Fixture Guide 20-30", c.subtitle)
		assert.are.equal("Step 2 of 8 in your active RestedXP guide.", c.sections[1].lines[1])
		-- step 2 hands in 940001, which the character never picked up; step 4 is open, steps 5 and 6 are not
		assert.are.same({ { "2", "Fixture: Westfall Patrol (23)", "Fixture Watcher", "Westfall 56.0, 47.0", "" } },
			section(c, "Hand-ins you cannot make yet").table.rows)
		assert.are.same({ { "2", "Fixture: After What Comes Next (15)",
			"Fixture: Before What Comes Next, What Comes Next (in your log)" } },
			section(c, "Pick-ups that are blocked").table.rows)
		assert.are.same({ { "4", "Bronze Bar", "20", "3" } }, section(c, "Items the guide counts on").table.rows)
		local action = c.actions[#c.actions]
		assert.are.equal("Ask", action.label)
		assert.is_true(action.type == "ask_reload" or action.type == "open_companion")
		assert.are.equal("Plan how I catch up with my RestedXP guide", action.data.question)
		-- the player moves on in RestedXP: the next run reads the new place
		r.current = 7
		c = card()
		assert.are.equal("Step 7 of 8 in your active RestedXP guide.", c.sections[1].lines[1])
		assert.are.same({}, r.calls)
	end)

	it("counts a quest finished on the account only where the guide says account", function()
		local m = model()
		m.current = 8
		m.guide.steps[8].elements[#m.guide.steps[8].elements + 1] = { tag = "turnin", questId = 940002 }
		m.guide.steps[8].elements[#m.guide.steps[8].elements + 1] = { tag = "turnin", questId = 940004 }
		w:enableRestedXP(m)
		w.state.accountCompleted = { [940002] = true, [940004] = true }
		local rows = section(card(), "Hand-ins you cannot make yet").table.rows
		assert.are.equal(1, #rows)
		assert.are.equal("Fixture: Elwynn Cleanup (25)", rows[1][2])
	end)

	it("/oracle help reports RestedXP beside the other addons", function()
		-- the help card as the addon builds it now, not what an earlier card left on screen
		local function line()
			return w.ns.Json.encode(w.ns.Slash.helpCard()):match("RestedXP: [%a ]+%.")
		end
		w:slash("help")
		assert.is_true(w:hasText("Pawn: not found. GearQuest: not found. RestedXP: not found."))
		assert.are.equal("RestedXP: not found.", line())
		local r = w:enableRestedXP(model())
		w:slash("help")
		assert.is_true(w:hasText("GearQuest: not found. RestedXP: found."))
		assert.are.equal("RestedXP: found.", line())
		-- loaded without an active guide is still found: the line says what is installed
		r.guide = { empty = true, name = "", steps = { {} } }
		assert.are.equal("RestedXP: found.", line())
		r.guide = false
		assert.are.equal("RestedXP: found.", line())
		assert.are.same({}, r.calls)
		w.addons.RXPGuides = nil
		assert.are.equal("RestedXP: not found.", line())
	end)
end)

describe("the Home tile for the guide check (9.6)", function()
	local function titles(w)
		local out = {}
		for _, t in ipairs(w.ns.UI.Window.quickAnswers()) do
			out[#out + 1] = t.title
		end
		return out
	end

	it("is there when RestedXP has an active guide, after What to do next, and runs the check", function()
		local w = S.login()
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Spells to train", "My character" },
			titles(w))
		-- RestedXP loaded with its welcome guide: nothing to check, no tile
		local r = w:enableRestedXP({ guide = { empty = true, name = "", steps = { {} } } })
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Spells to train", "My character" },
			titles(w))
		r.guide = model().guide
		r.current = 2
		assert.are.same({ "Level Blacksmithing", "Gear upgrades", "What to do next", "Check my guide",
			"Spells to train", "My character" }, titles(w))
		local tile = w.ns.UI.Window.quickAnswers()[4]
		assert.are.equal("What your RestedXP guide expects of you.", tile.description)
		assert.is_string(tile.icon)
		assert.are.equal("Plan how I catch up with my RestedXP guide", tile.question)
		S.run(w, tile.tool)
		w:run(200)
		assert.are.equal("Guide check", w.ns.UI.Window.cards()[1].title)
	end)

	it("stays inside the eight tiles: with four profession tiles the last one gives way", function()
		local w = S.login()
		w.state.professions = {
			{ name = "Blacksmithing", skill = 95, max = 150, skillLine = 164 },
			{ name = "Mining", skill = 80, max = 150, skillLine = 186 },
			{ name = "Tailoring", skill = 1, max = 75, skillLine = 197 },
			{ name = "Alchemy", skill = 10, max = 75, skillLine = 171 },
			{ name = "Cooking", skill = 20, max = 75, skillLine = 185 },
		}
		assert.are.equal(8, #titles(w))
		w:enableRestedXP(model())
		assert.are.same({ "Level Blacksmithing", "Level Mining", "Level Tailoring", "Gear upgrades", "What to do next",
			"Check my guide", "Spells to train", "My character" }, titles(w))
		-- drawn on Home as the other tiles are
		w:slash("")
		local drawn = {}
		for _, b in ipairs(w.ns.UI.Window.homeWidgets().tiles) do
			if b:IsShown() then
				drawn[#drawn + 1] = b
			end
		end
		assert.are.equal(8, #drawn)
	end)
end)
