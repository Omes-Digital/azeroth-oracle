local S = require("tests.lua.stub.support")

-- The older saves of other characters are looked at one a step (contract 9.2). A version before this one kept no
-- record of a character beside its saved snapshot, so the first build after the update has a saved text to decode
-- for every other character. No build decodes more than one. The others are decoded one a step, out of combat,
-- with a pause between two steps; the steps start a while after login and again with the Refresh button.

describe("Other characters: one older save a step", function()
	local DAY = 86400

	-- what a version before this one left behind for another character: the AO1.snap text only
	local function legacyText(name, savedAt)
		local other = S.login()
		other.state.name = name
		other.epoch = savedAt or S.NOW
		return assert(other.ns.Snapshot.save())
	end

	local texts = {}
	for i = 1, 5 do
		texts[string.format("Synthetic-Old%02d", i)] = legacyText(string.format("Old%02d", i), S.NOW - i * DAY)
	end

	-- Saved data with `n` characters that have a saved text and no record.
	local function savedData(n)
		local db = S.db(S.login())
		for i = 1, n do
			local key = string.format("Synthetic-Old%02d", i)
			db.snapshots[key] = texts[key]
		end
		return db
	end

	local function countDecodes(world)
		local counter = { n = 0 }
		local decode = world.ns.Codec.decode
		world.ns.Codec.decode = function(...)
			counter.n = counter.n + 1
			return decode(...)
		end
		return counter
	end

	local function others(world)
		return assert(world.ns.Snapshot.build({})).others
	end

	describe("a build", function()
		it("decodes one saved text and says that the part is not all there is", function()
			local w = S.login()
			local db = savedData(3)
			w.env.AzerothOracleDB = db
			local decodes = countDecodes(w)
			local part = others(w)
			assert.are.equal(1, decodes.n)
			assert.are.equal(1, #part.list)
			assert.are.equal("Old01", part.list[1].name)
			assert.is_true(part.truncated)
			part = others(w)
			assert.are.equal(2, decodes.n)
			assert.are.equal(2, #part.list)
			assert.is_true(part.truncated)
			part = others(w)
			assert.are.equal(3, decodes.n)
			assert.are.equal(3, #part.list)
			assert.is_nil(part.truncated)
			others(w)
			assert.are.equal(3, decodes.n)
		end)

		it("decodes none in combat", function()
			local w = S.login()
			w.env.AzerothOracleDB = savedData(2)
			local decodes = countDecodes(w)
			w.state.combat = true
			assert.is_nil(others(w))
			assert.are.equal(0, decodes.n)
		end)
	end)

	describe("a step", function()
		it("counts the texts that wait without decoding one", function()
			local w = S.login()
			w.env.AzerothOracleDB = savedData(4)
			local decodes = countDecodes(w)
			assert.are.equal(4, w.ns.Parts.othersWaiting())
			assert.are.equal(0, decodes.n)
		end)

		it("does not count this character, a character with a record, or a text that gave none", function()
			local w = S.login()
			local db = savedData(2)
			w.env.AzerothOracleDB = db
			db.snapshots[S.KEY] = texts["Synthetic-Old03"] -- this character's own saved text, without a record
			db.snapshots["Synthetic-Broken"] = "AO1.snap.12.00000000.AAAA"
			assert.are.equal(3, w.ns.Parts.othersWaiting())
			db.chars["Synthetic-Old01"] = { about = { name = "Old01", at = S.NOW } }
			assert.are.equal(2, w.ns.Parts.othersWaiting())
			w.ns.Parts.othersStep() -- the broken text: its mark is kept
			assert.are.equal("string", type(db.chars["Synthetic-Broken"].aboutSkip))
			assert.are.equal(1, w.ns.Parts.othersWaiting())
		end)

		it("decodes one text, the first in the order of the keys, and says how many are left", function()
			local w = S.login()
			local db = savedData(3)
			w.env.AzerothOracleDB = db
			local decodes = countDecodes(w)
			local looked, left = w.ns.Parts.othersStep()
			assert.is_true(looked)
			assert.are.equal(2, left)
			assert.are.equal(1, decodes.n)
			assert.are.equal("Old01", db.chars["Synthetic-Old01"].about.name)
			assert.is_nil(db.chars["Synthetic-Old02"])
			w.ns.Parts.othersStep()
			looked, left = w.ns.Parts.othersStep()
			assert.is_true(looked)
			assert.are.equal(0, left)
			assert.are.equal(3, decodes.n)
			looked, left = w.ns.Parts.othersStep()
			assert.is_false(looked)
			assert.are.equal(0, left)
			assert.are.equal(3, decodes.n)
		end)

		it("does nothing in combat", function()
			local w = S.login()
			w.env.AzerothOracleDB = savedData(2)
			local decodes = countDecodes(w)
			w.state.combat = true
			local looked, left = w.ns.Parts.othersStep()
			assert.is_false(looked)
			assert.are.equal(2, left)
			assert.are.equal(0, decodes.n)
		end)

		it("does nothing while this character's key cannot be read", function()
			local w = S.login()
			w.env.AzerothOracleDB = savedData(2)
			local decodes = countDecodes(w)
			w.state.name = nil
			assert.are.equal(0, w.ns.Parts.othersWaiting())
			assert.is_false((w.ns.Parts.othersStep()))
			assert.is_false(w.ns.Parts.othersStart())
			assert.are.equal(0, decodes.n)
			assert.are.equal(0, #w.timers)
		end)
	end)

	describe("the steps after login", function()
		it("set no timer when no saved text waits", function()
			local w = S.login()
			assert.are.equal(0, #w.timers)
			w:fire("PLAYER_REGEN_ENABLED")
			assert.are.equal(0, #w.timers)
		end)

		it("start after login has settled, and decode one text a step with a pause between two", function()
			local w = S.login(nil, savedData(3))
			local decodes = countDecodes(w)
			local P = w.ns.Parts
			assert.are.equal(1, #w.timers)
			w:advance(P.OTHERS_SETTLE - 0.5)
			assert.are.equal(0, decodes.n)
			w:advance(0.6)
			assert.are.equal(1, decodes.n)
			assert.are.equal(1, #w.timers)
			w:advance(P.OTHERS_PAUSE - 0.2)
			assert.are.equal(1, decodes.n)
			w:advance(0.3)
			assert.are.equal(2, decodes.n)
			w:advance(P.OTHERS_PAUSE + 0.1)
			assert.are.equal(3, decodes.n)
			assert.are.equal(0, #w.timers, "nothing waits: no timer is left")
			local part = others(w)
			assert.are.equal(3, #part.list)
			assert.is_nil(part.truncated)
			assert.are.equal(3, decodes.n)
		end)

		it("wait at least a few seconds after login, and pause between two steps", function()
			local w = S.login()
			assert.is_true(w.ns.Parts.OTHERS_SETTLE >= 5)
			assert.is_true(w.ns.Parts.OTHERS_PAUSE >= 0.2)
		end)

		it("never decode two texts in one frame", function()
			local w = S.login(nil, savedData(5))
			local decodes = countDecodes(w)
			local frames = 0
			while #w.timers > 0 and frames < 5000 do
				local before = decodes.n
				w:frame()
				frames = frames + 1
				assert.is_true(decodes.n - before <= 1)
			end
			assert.are.equal(5, decodes.n)
			assert.are.equal(0, w.ns.Parts.othersWaiting())
		end)

		it("stop in combat without a timer, and go on when the fight is over", function()
			local w = S.login(nil, savedData(3))
			local decodes = countDecodes(w)
			w:advance(w.ns.Parts.OTHERS_SETTLE + 0.1)
			assert.are.equal(1, decodes.n)
			w.state.combat = true
			w:fire("PLAYER_REGEN_DISABLED")
			w:advance(w.ns.Parts.OTHERS_PAUSE + 0.1)
			assert.are.equal(1, decodes.n)
			assert.are.equal(0, #w.timers, "no timer runs through a fight")
			w:advance(60)
			assert.are.equal(1, decodes.n)
			w.state.combat = false
			w:fire("PLAYER_REGEN_ENABLED")
			assert.are.equal(1, decodes.n, "the end of the fight decodes nothing itself")
			assert.are.equal(1, #w.timers)
			w:advance(w.ns.Parts.OTHERS_PAUSE + 0.1)
			assert.are.equal(2, decodes.n)
			w:run()
			assert.are.equal(3, decodes.n)
		end)

		it("do not start again at the end of a fight once every text was looked at", function()
			local w = S.login(nil, savedData(1))
			w:run()
			assert.are.equal(0, w.ns.Parts.othersWaiting())
			w.state.combat = true
			w:fire("PLAYER_REGEN_DISABLED")
			w.state.combat = false
			w:fire("PLAYER_REGEN_ENABLED")
			assert.are.equal(0, #w.timers)
		end)

		it("run once: a second start while they run sets no second timer", function()
			local w = S.login(nil, savedData(3))
			assert.are.equal(1, #w.timers)
			assert.is_true(w.ns.Parts.othersStart())
			assert.is_true(w.ns.Parts.othersStart(0))
			assert.are.equal(1, #w.timers)
		end)

		it("can be started again when a text turns up later", function()
			local w = S.login()
			assert.is_false(w.ns.Parts.othersStart())
			S.db(w).snapshots["Synthetic-Old01"] = texts["Synthetic-Old01"]
			local decodes = countDecodes(w)
			assert.is_true(w.ns.Parts.othersStart())
			assert.are.equal(0, decodes.n, "the start decodes nothing itself")
			w:advance(w.ns.Parts.OTHERS_PAUSE + 0.1)
			assert.are.equal(1, decodes.n)
			assert.are.equal(0, #w.timers)
		end)

		it("keep a failure of one step from stopping the game: the error is reported once", function()
			local w = S.login(nil, savedData(2))
			w.ns.Codec.decode = function() error("boom") end
			w:run(2000)
			assert.are.equal(0, #w.timers)
		end)

		it("are guarded as a whole: a raise the decode's own guard does not catch is one chat line, no error",
			function()
				local w = S.login(nil, savedData(2))
				local about = w.ns.Parts.about
				local raises = 0
				w.ns.Parts.about = function(snap, key)
					if key ~= S.KEY then
						raises = raises + 1
						error("boom")
					end
					return about(snap, key)
				end
				local before = #w.printed
				w:run(2000) -- a raise that left the timer would end the spec here
				assert.are.equal(1, raises)
				assert.are.equal(0, #w.timers, "the chain stops")
				assert.are.equal(before + 1, #w.printed)
				assert.is_truthy(w.printed[#w.printed]:find("^Azeroth Oracle: internal error in others: .*boom$"),
					w.printed[#w.printed])
				-- a second failure of the same kind says nothing more
				assert.is_true(w.ns.Parts.othersStart(0))
				w:run(2000)
				assert.are.equal(2, raises)
				assert.are.equal(before + 1, #w.printed)
			end)
	end)
end)
