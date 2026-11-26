local helper = require("tests.lua.helper")
local wow = require("tests.lua.stub.wow")

-- Acceptance check 1 (docs/contracts.md 13): the addon cannot call a Blizzard function that does not exist in this
-- client. luacheck cannot see a name inside a string, and the Game code reaches almost every Blizzard function by
-- string (Safe.api, Safe.global, Safe.addon). So every such name is declared once, in Safe.manifest, and this spec
-- holds the manifest to the globals generated from the Blizzard source tree plus the reviewed allow-list.

local GENERATED = dofile("tools/luacheck/forever_globals.lua")
local ALLOW = dofile("tools/luacheck/allowlist.lua")
local SOURCE_ROOT = ".cache/wow-ui-source/Interface/AddOns/"

-- Own or third-party names that carry no Blizzard proof line.
local NOT_BLIZZARD = {
	AzerothOracleData = true, Auctionator = true, TomTom = true, GearQuest = true,
	PawnIsReady = true, PawnGetItemData = true, PawnIsItemAnUpgrade = true, PawnGetAllScalesEx = true,
	RXP = true, RXPCData = true, TSM_API = true, OpenMapAPI = true,
}

local function readLines(path)
	local lines = {}
	for line in (helper.readFile(path) .. "\n"):gmatch("(.-)\r?\n") do
		lines[#lines + 1] = line
	end
	return lines
end

local function gameFiles()
	local out = {}
	local pipe = assert(io.popen("find AzerothOracle/Game -name '*.lua' | sort"))
	for path in pipe:lines() do
		out[#out + 1] = path
	end
	pipe:close()
	assert(#out > 10, "the Game files were not found; run busted from the repository root")
	return out
end

local function stripComment(line)
	return (line:gsub("%-%-.*$", ""))
end

local generatedPlain = {}
for _, name in ipairs(GENERATED) do
	generatedPlain[name] = true
end

local function generatedHasNamespaceField(namespace, name)
	local ns = GENERATED[namespace]
	return type(ns) == "table" and type(ns.fields) == "table" and ns.fields[name] ~= nil
end

local function generatedHasGlobal(name)
	return generatedPlain[name] == true or GENERATED[name] ~= nil
end

local allowReadable = {}
for _, name in ipairs(ALLOW.readable) do
	allowReadable[name] = true
end

-- Every manifest entry as { key = "C_Map.GetMapInfo" | "GetMoney", namespace = ..., name = ..., kind = ... }.
local function manifestEntries(manifest)
	local out = {}
	for namespace, names in pairs(manifest.namespaced) do
		for _, name in ipairs(names) do
			out[#out + 1] = { key = namespace .. "." .. name, namespace = namespace, name = name, kind = "namespaced" }
		end
	end
	for _, kind in ipairs({ "functions", "tables", "addons" }) do
		for _, name in ipairs(manifest[kind]) do
			out[#out + 1] = { key = name, name = name, kind = kind }
		end
	end
	table.sort(out, function(a, b) return a.key < b.key end)
	return out
end

describe("the Blizzard API manifest (Safe.manifest)", function()
	local manifest

	setup(function()
		manifest = wow.new().ns.Safe.manifest
	end)

	it("lists only names that Blizzard's tree defines or that the allow-list proves", function()
		local bad = {}
		for _, e in ipairs(manifestEntries(manifest)) do
			local found
			if e.kind == "namespaced" then
				found = generatedHasNamespaceField(e.namespace, e.name)
			else
				found = generatedHasGlobal(e.name)
			end
			if not found and not allowReadable[e.key] then
				bad[#bad + 1] = e.key
			end
		end
		assert.are.same({}, bad, "in neither tools/luacheck/forever_globals.lua nor the allow-list readable")
	end)

	it("has no duplicate entries and no allow-list entry the generator already finds", function()
		local seen, dup = {}, {}
		for _, e in ipairs(manifestEntries(manifest)) do
			if seen[e.key] then
				dup[#dup + 1] = e.key
			end
			seen[e.key] = true
		end
		assert.are.same({}, dup)
		local redundant = {}
		for _, name in ipairs(ALLOW.readable) do
			local namespace, field = name:match("^([%w_]+)%.([%w_]+)$")
			local found
			if namespace then
				found = generatedHasNamespaceField(namespace, field)
			else
				found = generatedHasGlobal(name)
			end
			if found then
				redundant[#redundant + 1] = name
			end
		end
		assert.are.same({}, redundant, "the generator finds these now; delete them from the allow-list")
	end)

	it("uses every allow-list readable entry (no dead entries)", function()
		local used = {}
		for _, e in ipairs(manifestEntries(manifest)) do
			used[e.key] = true
		end
		local dead = {}
		for _, name in ipairs(ALLOW.readable) do
			if not used[name] then
				dead[#dead + 1] = name
			end
		end
		assert.are.same({}, dead, "allow-list readable entries that no manifest entry uses")
	end)

	it("proves every allow-list readable entry: a Blizzard file:line that holds the name, or an own/third-party note",
		function()
			local comments = {}
			local inReadable = false
			for _, line in ipairs(readLines("tools/luacheck/allowlist.lua")) do
				if line:match("^%s*readable%s*=") then
					inReadable = true
				elseif inReadable then
					local name, comment = line:match('^%s*"([^"]+)",%s*%-%-%s*(.+)$')
					if name then
						comments[name] = comment
					end
				end
			end
			local missingCache = io.open(SOURCE_ROOT .. "Blizzard_SharedXML/InterfaceUtil.lua", "r") == nil
			for _, name in ipairs(ALLOW.readable) do
				local comment = comments[name]
				assert.is_truthy(comment, name .. " has no proof comment")
				if not NOT_BLIZZARD[name] then
					local path, lineNo = comment:match("^([%w_/%.]+%.lua):(%d+)")
					assert.is_truthy(path, name .. ": the comment must start with a Blizzard file:line proof")
					if not missingCache then
						local want = name:match("([%w_]+)$")
						local fh = assert(io.open(SOURCE_ROOT .. path, "r"), name .. ": no such file " .. path)
						local n, text = 0, nil
						for l in fh:lines() do
							n = n + 1
							if n == tonumber(lineNo) then
								text = l
								break
							end
						end
						fh:close()
						assert.is_truthy(text and text:find(want, 1, true), name .. ": " .. path .. ":" .. lineNo
							.. " does not mention " .. want)
					end
				end
			end
			if missingCache then
				pending("the Blizzard source clone (.cache/wow-ui-source) is absent: proof lines were not read")
			end
		end)

	describe("the Game source", function()
		local files = gameFiles()
		local lookups = {}

		it("touches _G only inside Safe.api and Safe.global", function()
			local offenders = {}
			for _, path in ipairs(files) do
				local current = nil
				for n, raw in ipairs(readLines(path)) do
					local line = stripComment(raw)
					local fn = line:match("^function%s+([%w_%.]+)") or line:match("^local function%s+([%w_]+)")
					if fn then
						current = fn
					end
					local hits = line:find("rawget%(_G", 1) or line:find("_G%[") or line:find("%f[%w_]_G%f[^%w_]")
					local inSafe = path == "AzerothOracle/Game/Safe.lua" and (current == "Safe.api" or current == "Safe.global")
					if hits and not inSafe then
						offenders[#offenders + 1] = path .. ":" .. n
					end
				end
			end
			assert.are.same({}, offenders)
		end)

		it("passes every looked-up name as a string literal, and every literal is in the manifest", function()
			local declaredNs, declaredFn, declaredGlobal = {}, {}, {}
			for namespace, names in pairs(manifest.namespaced) do
				declaredNs[namespace] = {}
				for _, name in ipairs(names) do
					declaredNs[namespace][name] = true
				end
			end
			for _, name in ipairs(manifest.functions) do
				declaredFn[name] = true
			end
			for _, kind in ipairs({ "tables", "addons" }) do
				for _, name in ipairs(manifest[kind]) do
					declaredGlobal[name] = true
				end
			end
			local problems = {}
			local function flag(path, n, text)
				problems[#problems + 1] = path .. ":" .. n .. ": " .. text
			end
			for _, path in ipairs(files) do
				for n, raw in ipairs(readLines(path)) do
					local line = stripComment(raw)
					-- api(namespace, name): the wrapper in Snapshot.lua forwards variables by design; its call sites
					-- are literal and are checked here like any other.
					for pos in line:gmatch("()api%(") do
						local before = line:sub(1, pos - 1)
						local isCall = not before:match("[%w_]$") and not before:match("function%s+[%w_%.]*$")
						local args = line:sub(pos + 4)
						-- api() with no arguments is Adapters/Auctionator.lua's own helper; the forwarding wrapper of
						-- Snapshot.lua is declared here by its exact text.
						local ownHelper = args:match("^%s*%)") ~= nil
						local wrapper = path == "AzerothOracle/Game/Snapshot.lua"
							and line:match("^%s*return Safe%(%)%.api%(namespace, name%)%s*$") ~= nil
						if isCall and not ownHelper and not wrapper then
							do
								local ns, name = args:match('^%s*"([%w_]+)"%s*,%s*"([%w_]+)"')
								if ns then
									lookups["ns:" .. ns .. "." .. name] = true
									if not (declaredNs[ns] and declaredNs[ns][name]) then
										flag(path, n, ns .. "." .. name .. " is not in Safe.manifest.namespaced")
									end
								else
									name = args:match('^%s*nil%s*,%s*"([%w_]+)"')
									if name then
										lookups["fn:" .. name] = true
										if not declaredFn[name] then
											flag(path, n, name .. " is not in Safe.manifest.functions")
										end
									else
										flag(path, n, "api() with a non-literal name: " .. raw)
									end
								end
							end
						end
					end
					for _, fnName in ipairs({ "global", "addon" }) do
						for pos in line:gmatch("()%." .. fnName .. "%(") do
							local args = line:sub(pos + #fnName + 2)
							local name = args:match('^%s*"([%w_]+)"%s*%)')
							local before = line:sub(1, pos - 1)
							-- the definitions of Safe.global / Safe.addon, and Safe.addon's forward to Safe.global
							local own = before:match("function%s+[%w_]+$") ~= nil
								or (path == "AzerothOracle/Game/Safe.lua"
									and line:match("^%s*local t = Safe%.global%(name%)%s*$") ~= nil)
							if own then
								goto continue
							end
							if name then
								lookups["g:" .. name] = true
								if not declaredGlobal[name] then
									flag(path, n, name .. " is not in Safe.manifest.tables or .addons")
								end
							else
								flag(path, n, fnName .. "() with a non-literal name: " .. raw)
							end
							::continue::
						end
					end
				end
			end
			assert.are.same({}, problems)
		end)

		it("looks up every manifest entry somewhere (no unused declaration)", function()
			local unused = {}
			for _, e in ipairs(manifestEntries(manifest)) do
				local key
				if e.kind == "namespaced" then
					key = "ns:" .. e.key
				elseif e.kind == "functions" then
					key = "fn:" .. e.name
				else
					key = "g:" .. e.name
				end
				if not lookups[key] then
					unused[#unused + 1] = e.key
				end
			end
			assert.are.same({}, unused)
		end)
	end)

	describe("an undeclared lookup", function()
		it("returns nil, is recorded by Safe.undeclared(), and raises in the test stub", function()
			local w = wow.new()
			local Safe = w.ns.Safe
			assert.are.same({}, Safe.undeclared())
			assert.has_error(function() Safe.api("C_Container", "NoSuchFunction") end)
			assert.has_error(function() Safe.api(nil, "NoSuchGlobalFunction") end)
			assert.has_error(function() Safe.global("NoSuchGlobal") end)
			assert.has_error(function() Safe.addon("NoSuchAddon") end)
			Safe.onUndeclared = nil -- the game itself: nil, not an error
			assert.is_nil(Safe.api("C_Container", "NoSuchFunction"))
			assert.is_nil(Safe.global("NoSuchGlobal"))
			assert.are.same({
				"C_Container.NoSuchFunction", "function:NoSuchGlobalFunction", "global:NoSuchGlobal", "addon:NoSuchAddon",
			}, Safe.undeclared())
		end)

		it("is never made by the Game code while the specs run a full session", function()
			local w = wow.new()
			w:login()
			w:fireAll()
			w:run()
			assert.are.same({}, w.ns.Safe.undeclared())
		end)
	end)
end)
