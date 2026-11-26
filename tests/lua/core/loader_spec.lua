local helper = require("tests.lua.helper")

describe("tools/lua/loader.lua", function()
	local loader = helper.loader

	it("reads TOC file lines, skipping ## metadata, # comments, blank lines and CR", function()
		local files = loader.tocFiles("## Interface: 16001\r\n# comment\r\n\r\nCore\\Util.lua\r\n  Game\\Safe.lua  \nInbox.lua")
		assert.are.same({ "Core\\Util.lua", "Game\\Safe.lua", "Inbox.lua" }, files)
	end)

	it("loads every Core module named in the TOC onto ns, never as globals", function()
		local ns = helper.loadAddon()
		for _, name in ipairs({ "Util", "Json", "Schema", "Cards", "Registry", "Codec", "Rules", "Prices", "Parser",
			"Optimiser", "ProfessionProblem", "Profession", "GearWeights", "Gear", "WhatNext", "Training", "Lookup",
			"Tools" }) do
			assert.is_table(ns[name], name)
		end
		assert.is_nil(rawget(_G, "Util"))
	end)

	it("the TOC lists the Core, Game and Inbox lines in the order of contract 2.3", function()
		local files = loader.tocFiles(helper.readFile("AzerothOracle/AzerothOracle.toc"))
		local expected = {}
		for w in ("Util Json Schema Cards Registry Codec Rules Prices Parser Planner\\Optimiser "
			.. "Planner\\ProfessionProblem Planner\\Profession Planner\\GearWeights Planner\\Gear Planner\\WhatNext "
			.. "Planner\\Training Planner\\Lookup Planner\\Guide Planner\\Sell Planner\\Craft Tools Suggest"):gmatch("%S+") do
			expected[#expected + 1] = "Core\\" .. w .. ".lua"
		end
		for w in ("Safe Init DataLoader Snapshot Parts Capture PublicPrices PriceSources Adapters\\Auctionator Adapters\\Map "
			.. "Adapters\\Pawn Adapters\\GearQuest Adapters\\RestedXP Adapters\\TSM Scan Runner Ask UI\\CardView "
			.. "UI\\CopyBox UI\\Feel UI\\Window UI\\Minimap Slash"):gmatch("%S+") do
			expected[#expected + 1] = "Game\\" .. w .. ".lua"
		end
		-- the two files the helper rewrites come last, without a folder: the price file (9.9), then the inbox (9.8)
		expected[#expected + 1] = "PublicPrices.lua"
		expected[#expected + 1] = "Inbox.lua"
		assert.are.same(expected, files)
	end)

	describe("the Core sandbox", function()
		local function runIn(env, code)
			local chunk = assert(loadstring(code))
			setfenv(chunk, env)
			return pcall(chunk)
		end

		it("raises on any global outside contract 2.1", function()
			local env = loader.coreEnv()
			for _, g in ipairs({ "print", "os", "io", "require", "debug", "package", "loadstring", "bit", "_G",
				"GetTime", "setfenv", "getfenv", "collectgarbage", "dofile", "load" }) do
				local ok, err = runIn(env, "return " .. g)
				assert.is_false(ok, g)
				assert.is_truthy(tostring(err):find("sandbox", 1, true), g)
			end
		end)

		it("allows exactly the 2.1 globals", function()
			local env = loader.coreEnv()
			for _, g in ipairs(loader.CORE_GLOBALS) do
				local ok, v = runIn(env, "return " .. g)
				assert.is_true(ok, g)
				assert.is_not_nil(v, g)
			end
		end)

		it("raises on math.random and on global writes", function()
			local env = loader.coreEnv()
			assert.is_false((runIn(env, "return math.random")))
			assert.is_false((runIn(env, "return math.randomseed")))
			assert.is_true((runIn(env, "return math.floor(1.5)")))
			assert.is_false((runIn(env, "x = 1")))
		end)

		it("makes a Core file that reads a forbidden global fail to load", function()
			local dir = os.tmpname()
			os.remove(dir)
			assert.is_true(os.execute("mkdir -p '" .. dir .. "/Core'") == 0 or true)
			local function write(path, text)
				local f = assert(io.open(dir .. "/" .. path, "w"))
				f:write(text)
				f:close()
			end
			write("AzerothOracle.toc", "## Title: x\nCore\\Bad.lua\n")
			write("Core/Bad.lua", "local _, ns = ...\nns.Bad = { t = GetTime() }\n")
			local ns, err = loader.loadAddon(dir)
			os.execute("rm -rf '" .. dir .. "'")
			assert.is_nil(ns)
			assert.is_truthy(err:find("GetTime", 1, true))
		end)
	end)

	describe("data", function()
		it("loads data-mini with every table of section 7", function()
			local d = helper.dataMini()
			for _, t in ipairs({ "meta", "fileBuild", "professions", "items", "vendorSold", "gear", "sources", "npcs",
				"quests", "zones", "uimaps", "dungeons", "classSpells", "ranks", "hotfixes", "benchmark" }) do
				assert.is_table(d[t], t)
			end
			assert.are.equal("1.60.1.70959", d.meta.build)
			for stem, build in pairs(d.fileBuild) do
				assert.are.equal(70959, build, stem)
			end
			local names = {}
			for _, p in pairs(d.professions) do
				names[#names + 1] = p.name
			end
			table.sort(names)
			assert.are.same({ "Blacksmithing", "Leatherworking", "Mining", "Tailoring" }, names)
		end)

		it("data-mini's benchmark equals tests/fixtures/benchmark-route.json without _comment and learnSkillSource",
			function()
				local ns = helper.loadAddon()
				local route = helper.readJson(ns, "tests/fixtures/benchmark-route.json")
				route._comment, route.learnSkillSource, route.skillLine = nil, nil, nil
				local d = helper.dataMini()
				assert.are.equal(helper.canon(ns, route), helper.canon(ns, d.benchmark[164]))
				for _, band in ipairs(d.benchmark[164].bands) do
					assert.is_table(d.professions[164].recipes[band.spell], "band spell " .. band.spell)
				end
			end)

		it("data-mini has quests with a pre/next chain, recipes with wt, a dungeon with area and WARRIOR spells", function()
			local d = helper.dataMini()
			assert.are.equal(94369, d.quests[93089].pre)
			assert.are.equal(93089, d.quests[94369].next)
			assert.are.equal(94946, d.quests[93089].next)
			assert.are.equal(93089, d.quests[94946].pre)
			assert.is_table(d.professions[164].recipes[2668].wt)
			assert.are.equal(1581, d.dungeons[36].area)
			assert.is_true(#d.classSpells.WARRIOR > 10)
			for id, r in pairs(d.professions[164].recipes) do
				for _, reagent in ipairs(r.r) do
					assert.is_table(d.items[reagent[1]], "reagent " .. reagent[1] .. " of " .. id)
				end
				if r.o then
					assert.is_table(d.items[r.o[1]], "output of " .. id)
				end
				if r.plan then
					assert.is_table(d.items[r.plan.item], "plan of " .. id)
				end
			end
		end)

		it("data files cannot touch any global but AzerothOracleData", function()
			local env = loader.dataEnv()
			local chunk = assert(loadstring("AzerothOracleData = AzerothOracleData or {}; AzerothOracleData.x = 1"))
			setfenv(chunk, env)
			assert.is_true(pcall(chunk))
			local bad = assert(loadstring("Other = 1"))
			setfenv(bad, env)
			assert.is_false(pcall(bad))
			local read = assert(loadstring("return pairs"))
			setfenv(read, env)
			assert.is_false(pcall(read))
		end)
	end)
end)
