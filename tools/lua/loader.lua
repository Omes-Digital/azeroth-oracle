-- Loads the addon's Core files and the data addon outside the game (LuaJIT or Lua 5.1).
--
--   local loader = dofile("tools/lua/loader.lua")
--   local ns, env = loader.loadAddon(root)      -- root: the repo, or the AzerothOracle folder itself
--   local data = loader.loadData(root)          -- root: the repo, or a folder holding AzerothOracle_Data.toc
--
-- Both return nil, message on failure. Core files run with setfenv in a sandbox holding only the globals of
-- contract 2.1; reading or writing any other global raises. The library tables are copies whose missing fields
-- also raise, and math.random / math.randomseed are left out (2.1: no math.random). `env` is that sandbox, so
-- a spec can swap env.pcall (tests/lua/helper.lua lua51Pcall). Data files run in an environment whose only
-- global is AzerothOracleData.

local M = {}

M.ADDON = "AzerothOracle"
M.DATA_ADDON = "AzerothOracle_Data"

M.CORE_GLOBALS = {
	"string", "table", "math", "coroutine", "pairs", "ipairs", "next", "type", "tostring", "tonumber", "select",
	"error", "pcall", "xpcall", "assert", "setmetatable", "getmetatable", "rawget", "rawset", "rawequal", "unpack",
}
local LIBS = { string = true, table = true, math = true, coroutine = true }
local LEFT_OUT = { math = { random = true, randomseed = true } }

local function readFile(path)
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local s = f:read("*a")
	f:close()
	return s
end
M.readFile = readFile

local function exists(path)
	local f = io.open(path, "rb")
	if f then
		f:close()
		return true
	end
	return false
end

-- TOC lines that name files, in order (## metadata, # comments and blank lines skipped; CR stripped).
function M.tocFiles(tocText)
	local files = {}
	for line in (tocText .. "\n"):gmatch("([^\n]*)\n") do
		line = line:gsub("\r$", ""):gsub("^%s+", ""):gsub("%s+$", "")
		if line ~= "" and line:sub(1, 1) ~= "#" then
			files[#files + 1] = line
		end
	end
	return files
end

local function strictLib(name, lib)
	local copy = {}
	for k, v in pairs(lib) do
		if not (LEFT_OUT[name] and LEFT_OUT[name][k]) then
			copy[k] = v
		end
	end
	return setmetatable(copy, {
		__index = function(_, k)
			error("Azeroth Oracle sandbox: " .. name .. "." .. tostring(k) .. " is not available to Core", 2)
		end,
	})
end

-- A fresh Core sandbox.
function M.coreEnv()
	local env = {}
	for _, name in ipairs(M.CORE_GLOBALS) do
		local value = _G[name]
		if LIBS[name] then
			value = strictLib(name, value)
		end
		env[name] = value
	end
	return setmetatable(env, {
		__index = function(_, k)
			error("Azeroth Oracle sandbox: Core read the global '" .. tostring(k) .. "'", 2)
		end,
		__newindex = function(_, k)
			error("Azeroth Oracle sandbox: Core wrote the global '" .. tostring(k) .. "'", 2)
		end,
	})
end

local function runFile(path, env, ...)
	local chunk, err = loadfile(path)
	if not chunk then
		return nil, err
	end
	setfenv(chunk, env)
	local args = { n = select("#", ...), ... }
	local ok, res = xpcall(function()
		return chunk(unpack(args, 1, args.n))
	end, debug.traceback)
	if not ok then
		return nil, path .. ": " .. tostring(res)
	end
	return true
end

local function locate(root, folder, toc)
	root = (root or "."):gsub("/+$", "")
	if root == "" then
		root = "/"
	end
	if exists(root .. "/" .. toc) then
		return root
	end
	if exists(root .. "/" .. folder .. "/" .. toc) then
		return root .. "/" .. folder
	end
	return nil
end

-- loadAddon(root, opts?) -> ns, env | nil, message. Only TOC lines starting with `Core\` are loaded.
-- opts.ns: an existing private table to load into; opts.env: a sandbox from coreEnv().
-- opts.skip: a set of TOC lines to leave out, for example { ["Core\\Tools.lua"] = true } for an empty registry.
function M.loadAddon(root, opts)
	opts = opts or {}
	local dir = locate(root, M.ADDON, M.ADDON .. ".toc")
	if not dir then
		return nil, "no " .. M.ADDON .. ".toc under " .. tostring(root)
	end
	local toc = readFile(dir .. "/" .. M.ADDON .. ".toc")
	local ns = opts.ns or {}
	local env = opts.env or M.coreEnv()
	for _, line in ipairs(M.tocFiles(toc)) do
		if line:sub(1, 5) == "Core\\" and not (opts.skip and opts.skip[line]) then
			local ok, err = runFile(dir .. "/" .. line:gsub("\\", "/"), env, M.ADDON, ns)
			if not ok then
				return nil, err
			end
		end
	end
	return ns, env
end

-- A fresh data environment: AzerothOracleData is the only global that can be read or written.
function M.dataEnv()
	return setmetatable({}, {
		__index = function(_, k)
			if k == "AzerothOracleData" then
				return nil
			end
			error("Azeroth Oracle data sandbox: read of the global '" .. tostring(k) .. "'", 2)
		end,
		__newindex = function(t, k, v)
			if k ~= "AzerothOracleData" then
				error("Azeroth Oracle data sandbox: write of the global '" .. tostring(k) .. "'", 2)
			end
			rawset(t, k, v)
		end,
	})
end

-- loadData(root) -> AzerothOracleData | nil, message
function M.loadData(root)
	local dir = locate(root, M.DATA_ADDON, M.DATA_ADDON .. ".toc")
	if not dir then
		return nil, "no " .. M.DATA_ADDON .. ".toc under " .. tostring(root)
	end
	local toc = readFile(dir .. "/" .. M.DATA_ADDON .. ".toc")
	local env = M.dataEnv()
	for _, line in ipairs(M.tocFiles(toc)) do
		local ok, err = runFile(dir .. "/" .. line:gsub("\\", "/"), env, M.DATA_ADDON, {})
		if not ok then
			return nil, err
		end
	end
	local data = rawget(env, "AzerothOracleData")
	if type(data) ~= "table" then
		return nil, "the data files did not set AzerothOracleData"
	end
	return data
end

return M
