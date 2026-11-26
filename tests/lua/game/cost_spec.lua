local S = require("tests.lua.stub.support")

-- What the Refresh button, its first data load, a logout save and one step over an older save cost (contract 9.6,
-- 9.7, 9.2), measured here: the test Lua (LuaJIT with the JIT off, as the reviewer measured), a stub client whose
-- functions answer at once, this machine. The real client is not measured by this. Each number is the median of
-- five runs and is printed; the ceilings asserted are loose on purpose, they catch a change that makes one of
-- these many times slower, not a slow machine.

describe("Costs of keeping the character data fresh", function()
	local DAY = 86400
	local RUNS = 5
	local jitWasOn

	setup(function()
		jitWasOn = jit and jit.status()
		if jit then
			jit.off()
			jit.flush()
		end
	end)

	teardown(function()
		if jitWasOn then
			jit.on()
		end
	end)

	local function rows(n, first)
		local items = {}
		for i = 1, n do
			items[i] = { id = first + i, count = 1 }
		end
		return items
	end

	-- A character with every part at its limit (5.2): 5 bags of 200 slots, 3,000 finished quests, 150 factions,
	-- 150 talents, a bank of 600 kinds of item, a mailbox of 200, a guild bank of 8 tabs and 1,000 rows, and 20
	-- other characters with 12 professions each.
	local function atEveryLimit(name)
		local w = S.login()
		if name then
			w.state.name = name
		end
		w:enableXp()
		w:enableAchievements()
		local factions = {}
		for i = 1, 150 do
			factions[i] = { factionID = i, name = "Faction number " .. i, isHeader = false, isHeaderWithRep = false,
				isCollapsed = false, reaction = 5, currentStanding = 4000 + i, currentReactionThreshold = 3000,
				nextReactionThreshold = 9000 }
		end
		w:enableReputation({ factions = factions })
		local nodes = {}
		for i = 1, 150 do
			nodes[i] = { id = 1000 + i, group = 11 + i % 3, ranks = 1 + i % 5, entry = 2000 + i, definition = 3000 + i,
				spell = 12000 + i }
		end
		w:enableTalents({ nodes = nodes })
		local bags = {}
		for bag = 0, 4 do
			bags[bag] = {}
			for slot = 1, 200 do
				bags[bag][slot] = { itemID = 60000 + bag * 200 + slot, stackCount = 1 }
			end
		end
		w.state.bags = bags
		local container = rawget(w.env, "C_Container")
		container.GetContainerNumSlots = function(bag)
			return bags[bag] and 200 or 0
		end
		local done = {}
		for i = 1, 3000 do
			done[i] = 100000 + i
		end
		w.state.completed = done
		local tabs = {}
		for tab = 1, 8 do
			tabs[tab] = { at = S.NOW, items = rows(125, 30000 + tab * 1000) }
		end
		local db = S.db(w)
		db.chars[S.KEY:gsub("Testchar", name or "Testchar")] = {
			bank = { at = S.NOW, items = rows(600, 40000) },
			guildBank = { tabs = tabs },
			mail = { at = S.NOW, mails = 50, money = 1, items = rows(200, 50000) },
		}
		for i = 1, 20 do
			local professions = {}
			for p = 1, 12 do
				professions[p] = { skillLine = 100 + p, name = "Profession " .. p, skill = 300, max = 300 }
			end
			db.chars[string.format("Synthetic-Alt%02d", i)] = { about = { name = string.format("Alt%02d", i),
				realm = "Synthetic", class = "MAGE", level = 60, money = 1234567, professions = professions,
				at = S.NOW - DAY } }
		end
		return w
	end

	local function median(fn, before)
		local times = {}
		for i = 1, RUNS do
			if before then
				before(i)
			end
			collectgarbage()
			local t = os.clock()
			fn(i)
			times[i] = (os.clock() - t) * 1000
		end
		table.sort(times)
		return times[math.ceil(RUNS / 2)], times[1], times[RUNS]
	end

	local function report(what, mid, low, high)
		print(string.format("COST %-58s median %7.2f ms (lowest %.2f, highest %.2f)", what, mid, low, high))
	end

	it("a Refresh click at every limit", function()
		local w = atEveryLimit()
		w:slash("")
		local home = w.ns.UI.Window.homeWidgets()
		local encodes = 0
		local encode = w.ns.Codec.encode
		w.ns.Codec.encode = function(...)
			encodes = encodes + 1
			return encode(...)
		end
		local mid, low, high = median(function()
			w:click(home.refresh)
		end, function(i)
			w.state.money = w.state.money + i -- something changed: the click saves
			w.ns.UI.Window.showHome()
		end)
		assert.are.equal("What the addon knows", w.ns.UI.Window.cards()[1].title)
		assert.is_true(encodes >= RUNS)
		-- the saved snapshot holds every part at its limit, and nothing was left out for size
		local kind, saved = w.ns.Codec.decode(S.db(w).snapshots[S.KEY], "snap")
		assert.are.equal("snap", kind)
		assert.is_nil(saved.omitted)
		assert.are.equal(1000, #saved.bags.items)
		assert.are.equal(3000, #saved.quests.completed)
		assert.are.equal(150, #saved.reputation.factions)
		assert.are.equal(150, #saved.talents.taken)
		assert.are.equal(600, #saved.bank.items)
		assert.are.equal(200, #saved.mail.items)
		assert.are.equal(8, #saved.guildBank.tabs)
		assert.are.equal(20, #saved.others.list)
		assert.are.equal(12, #saved.others.list[1].professions)
		report("Refresh click, something changed (read, encode, card)", mid, low, high)
		assert.is_true(mid < 3000)
		print(string.format("COST   saved text: %d characters; encodes for the %d clicks: %d", #S.db(w).snapshots[S.KEY],
			RUNS, encodes))

		encodes = 0
		mid, low, high = median(function()
			w:click(home.refresh)
		end, function()
			w.ns.UI.Window.showHome()
		end)
		assert.are.equal(0, encodes, "nothing changed: nothing is encoded")
		report("Refresh click, nothing changed (read, card)", mid, low, high)
		assert.is_true(mid < 3000)
	end)

	it("a logout save with nothing changed, and one with a change", function()
		local w = atEveryLimit()
		assert(w.ns.Snapshot.save())
		local text = S.db(w).snapshots[S.KEY]
		local mid, low, high = median(function()
			w:logout()
		end)
		assert.are.equal(text, S.db(w).snapshots[S.KEY]) -- the clock of the stub stood still: the same times
		assert.are.equal(1, S.db(w).chars[S.KEY].seq)
		report("logout save, nothing changed (read, fingerprint, encode)", mid, low, high)
		assert.is_true(mid < 3000)

		mid, low, high = median(function()
			w:logout()
		end, function(i)
			w.state.money = w.state.money + i
		end)
		assert.are_not.equal(text, S.db(w).snapshots[S.KEY])
		report("logout save, something changed (read, encode)", mid, low, high)
		assert.is_true(mid < 3000)

		local snap = assert(w.ns.Snapshot.build({}))
		mid, low, high = median(function()
			w.ns.Snapshot.fingerprint(snap)
		end)
		report("the fingerprint alone", mid, low, high)
	end)

	it("one step over the older save of another character", function()
		-- what a version before this one left behind: the saved text of a character at every limit
		local texts = {}
		for i = 1, RUNS do
			local name = "Old0" .. i
			texts[i] = { key = "Synthetic-" .. name, text = assert(atEveryLimit(name).ns.Snapshot.save()) }
		end
		local w = S.login()
		local db = S.db(w)
		for _, t in ipairs(texts) do
			db.snapshots[t.key] = t.text
		end
		local decodes = 0
		local decode = w.ns.Codec.decode
		w.ns.Codec.decode = function(...)
			decodes = decodes + 1
			return decode(...)
		end
		local mid, low, high = median(function()
			assert.is_true((w.ns.Parts.othersStep()))
		end)
		assert.are.equal(RUNS, decodes, "one decode a step")
		assert.are.equal(0, w.ns.Parts.othersWaiting())
		report("one step: decode one saved text (" .. #texts[1].text .. " characters)", mid, low, high)
		assert.is_true(mid < 3000)

		mid, low, high = median(function()
			w.ns.Parts.othersWaiting()
		end)
		report("counting the saved texts that wait (none decoded)", mid, low, high)
	end)

	-- The first Refresh click of a session loads the game data (Runner.refresh, 9.6); the stub client hands over a
	-- small fixture, so the load of the shipped files is measured here by itself: read, compile and run every file
	-- of AzerothOracle_Data.toc.
	it("the data load the first Refresh click of a session pays for", function()
		local helper = require("tests.lua.helper")
		local data
		local mid, low, high = median(function()
			data = assert(helper.loader.loadData(helper.root .. "/AzerothOracle_Data"))
		end, function()
			data = nil
		end)
		assert.is_table(data.meta)
		assert.is_table(data.professions)
		report("loading the game data (first Refresh click of a session)", mid, low, high)
		assert.is_true(mid < 3000)
	end)

	it("the Home line while resting", function()
		local w = atEveryLimit()
		w:slash("")
		local mid, low, high = median(function()
			w:fire("PLAYER_UPDATE_RESTING")
		end)
		report("the Home line (resting event, stored times only)", mid, low, high)
		assert.is_true(mid < 100)
	end)
end)
