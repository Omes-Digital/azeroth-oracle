local S = require("tests.lua.stub.support")
local wow = require("tests.lua.stub.wow")
local helper = require("tests.lua.helper")

-- The hard rules for the Game files: ReloadUI only from our three click handlers, no legacy API, the globals we
-- write.

local function gameFiles()
	local out = {}
	for _, entry in ipairs(wow.tocLines()) do
		if entry.kind == "game" or entry.kind == "inbox" then
			out[#out + 1] = entry.path
		end
	end
	return out
end

describe("ReloadUI and the global namespace", function()
	it("firing every registered event and every slash command never calls ReloadUI", function()
		local w = S.login()
		local events = w:fireAll()
		assert.is_true(#events >= 8, "events registered: " .. table.concat(events, ","))
		local commands = {
			"", "help", "paste", "copy", "scan", "transport", "transport reload", "transport paste", "cancel",
			"ask anything at all", "blacksmithing 1-200", "what should I do next", "lookup rough stone",
			"gibberish words go here",
		}
		for _, command in ipairs(commands) do
			w:slash(command)
			w:run()
		end
		w:fireAll()
		w:logout()
		w:run()
		-- with a pending question stored and answered text in the inbox
		w.ns.inboxData = { v = 1, id = "q1795392000-1", answeredAt = S.NOW, answer = "AO1.cards.9.00000000.x" }
		w:fire("PLAYER_LOGIN")
		w:advance(5)
		assert.are.equal(0, w.reloads)
	end)

	it("the same holds in combat and with a missing data addon", function()
		for _, opts in ipairs({ { combat = true }, { data = "missing" } }) do
			local w = S.login(opts)
			w:fireAll()
			for _, command in ipairs({ "help", "scan", "copy", "paste", "ask x", "something else" }) do
				w:slash(command)
				w:run()
			end
			assert.are.equal(0, w.reloads)
		end
	end)

	-- Ask.submit and Ask.loadAnswer call it by name; Ask.reload, the window's Reload button, fetches it through
	-- Safe.api, so the name is also one entry of Safe.manifest.
	it("ReloadUI appears in exactly three places in Game/Ask.lua, and once in the manifest", function()
		local sites = {}
		for _, path in ipairs(gameFiles()) do
			local n = 0
			for line in io.lines(path) do
				if line:find("ReloadUI", 1, true) and not line:match("^%s*%-%-") then
					n = n + 1
				end
			end
			if n > 0 then
				sites[path] = n
			end
		end
		assert.are.same({ ["AzerothOracle/Game/Ask.lua"] = 3, ["AzerothOracle/Game/Safe.lua"] = 1 }, sites)
		local manifest = 0
		for line in io.lines("AzerothOracle/Game/Safe.lua") do
			if line:find("ReloadUI", 1, true) and not line:match("^%s*%-%-") then
				assert.is_truthy(line:match('^%s*"ReloadUI",%s*$'), "the manifest entry and nothing else: " .. line)
				manifest = manifest + 1
			end
		end
		assert.are.equal(1, manifest)
	end)

	it("ReloadUI is called directly in the body of Ask.submit and Ask.loadAnswer, through Safe.api", function()
		local text = helper.readFile("AzerothOracle/Game/Ask.lua")
		for _, fn in ipairs({ "Ask.submit", "Ask.loadAnswer" }) do
			local body = text:match("function " .. fn:gsub("%.", "%%.") .. "%b()(.-)\nend\n")
			assert.is_not_nil(body, fn)
			assert.is_truthy(body:find('local reload = ns.Safe.api(nil, "ReloadUI")', 1, true), fn)
			assert.is_truthy(body:find("\n%s*reload%(%)"), fn)
			assert.is_nil(body:find("C_Timer", 1, true), fn)
		end
	end)

	it("the third place is the body of Ask.reload, the click handler of the Reload button", function()
		local text = helper.readFile("AzerothOracle/Game/Ask.lua")
		local body = text:match("function Ask%.reload%b()(.-)\nend\n")
		assert.is_not_nil(body)
		assert.is_truthy(body:find("ReloadUI", 1, true))
		assert.is_nil(body:find("C_Timer", 1, true))
		local outside = text:gsub("function Ask%.reload%b().-\nend\n", "")
		local n = 0
		for line in (outside .. "\n"):gmatch("(.-)\n") do
			if line:find("ReloadUI", 1, true) and not line:match("^%s*%-%-") then
				n = n + 1
			end
		end
		assert.are.equal(2, n, "outside Ask.reload only Ask.submit and Ask.loadAnswer name it")
	end)

	it("the addon writes only the contract's globals", function()
		local w = S.login()
		w:fireAll()
		for _, c in ipairs({ "help", "copy", "paste", "ask q", "transport paste" }) do
			w:slash(c)
		end
		local allowed = {
			AzerothOracleDB = true, SLASH_ORACLE1 = true, AzerothOracle_OnCompartmentClick = true,
			-- frames are globals by name, as the client makes them
			AzerothOracleFrame = true, AzerothOracleFrameScroll = true, AzerothOracleFrameQuestion = true,
			AzerothOracleCopyFrame = true, AzerothOracleCopyFrameScroll = true, AzerothOracleCopyFrameEdit = true,
			AzerothOracleCopyFrameDecode = true, AzerothOracleMinimapButton = true, UIParent = true, Minimap = true,
			UISpecialFrames = true, SlashCmdList = true,
		}
		for name in pairs(w.written) do
			assert.is_true(allowed[name] == true or tostring(name):find("^AzerothOracle") ~= nil,
				"unexpected global written: " .. tostring(name))
		end
		assert.is_true(w.written.SLASH_ORACLE1 == true)
		assert.is_true(w.written.AzerothOracle_OnCompartmentClick == true)
	end)

	it("no Game file calls a legacy API this client lacks", function()
		local banned = { "GetItemInfo", "GetItemInfoInstant", "GetAddOnMetadata", "IsAddOnLoaded", "LoadAddOn",
			"GetContainerItemInfo", "GetContainerNumSlots", "GetSpellInfo", "GetNumAddOns", "GetAddOnInfo",
			"UnitAura", "GetAuctionItemInfo", "loadstring", "setfenv", "dofile", "require" }
		for _, path in ipairs(gameFiles()) do
			local lineNo = 0
			for line in io.lines(path) do
				lineNo = lineNo + 1
				local code = line:gsub("%-%-.*$", "")
				for _, name in ipairs(banned) do
					local from = 1
					while true do
						local s, e = code:find(name, from, true)
						if not s then
							break
						end
						local before = s > 1 and code:sub(s - 1, s - 1) or ""
						local after = code:sub(e + 1, e + 1)
						local bare = not before:match("[%w_%.:\"']") and not after:match("[%w_]")
						assert.is_false(bare, ("%s:%d uses the banned %s"):format(path, lineNo, name))
						from = e + 1
					end
				end
			end
		end
	end)

	it("the Game files load in TOC order and the world runs from a clean start", function()
		local w = wow.new()
		local order = w.loadOrder
		assert.are.equal("Inbox.lua", order[#order])
		local expected = {}
		for _, entry in ipairs(wow.tocLines()) do
			expected[#expected + 1] = entry.line
		end
		assert.are.same(expected, order)
		assert.are.equal(0, w.reloads)
	end)
end)
