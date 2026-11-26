-- luacheck configuration for Azeroth Oracle. Run from the repository root: luacheck .
-- Generated Blizzard globals: tools/luacheck/forever_globals.lua (see tools/luacheck/README.md).
-- Hand-reviewed additions: tools/luacheck/allowlist.lua.

local gen = dofile("tools/luacheck/forever_globals.lua")
local allow = dofile("tools/luacheck/allowlist.lua")
local ext = gen._std_extensions
gen._std_extensions = nil

local function set(list)
	local s = {}
	for _, v in ipairs(list) do s[v] = true end
	return s
end

local function fields(list)
	local f = {}
	for _, v in ipairs(list) do f[v] = {} end
	return { fields = f }
end

local function merge(into, list)
	for _, v in ipairs(list) do into[#into + 1] = v end
	return into
end

-- Lua 5.1 base that also exists inside WoW (shared by every std).
local BASE = {
	"assert", "error", "ipairs", "next", "pairs", "pcall", "select", "tonumber", "tostring", "type", "unpack",
	"setmetatable", "getmetatable", "rawget", "rawset", "rawequal", "xpcall",
}
local STRING = {
	"byte", "char", "dump", "find", "format", "gmatch", "gsub", "len", "lower", "match", "rep", "reverse", "sub", "upper",
}
local MATH = {
	"abs", "acos", "asin", "atan", "atan2", "ceil", "cos", "cosh", "deg", "exp", "floor", "fmod", "frexp", "huge",
	"ldexp", "log", "log10", "max", "min", "modf", "pi", "pow", "rad", "random", "randomseed", "sin", "sinh", "sqrt",
	"tan", "tanh",
}

-- Core std: pure modules, the globals of docs/contracts.md 2.1 only. No WoW global, no bit, no math.random,
-- no io/os/require/debug/load*/print/collectgarbage/getfenv/setfenv.
local CORE_MATH = {}
for _, name in ipairs(MATH) do
	if name ~= "random" and name ~= "randomseed" then CORE_MATH[#CORE_MATH + 1] = name end
end
stds.ao_core = {
	read_globals = merge({
		string = fields(STRING),
		table = fields({ "concat", "insert", "remove", "sort" }),
		math = fields(CORE_MATH),
		coroutine = fields({ "create", "resume", "running", "status", "wrap", "yield" }),
	}, BASE),
}

-- Game std: Lua base plus coroutine/print/loadstring, then every Blizzard global the generator found
-- (read-only) and the allow-list (writable names are the only assignable globals).
local writable = set(allow.writable)
local game_read = merge({}, BASE)
merge(game_read, { "print", "loadstring" })
local overridden = set({ "string", "table", "math", "bit", "coroutine" })
for k, v in pairs(gen) do
	if type(k) == "number" then
		if not writable[v] then game_read[#game_read + 1] = v end
	elseif not overridden[k] then
		game_read[k] = v
	end
end
for _, name in ipairs(allow.readable) do
	if not name:find(".", 1, true) then game_read[#game_read + 1] = name end -- "Namespace.Function" entries are spec-checked
end
local function with_ext(base, lib)
	local f = fields(base)
	for _, name in ipairs(ext[lib] or {}) do f.fields[name] = {} end
	return f
end
game_read.string = with_ext(STRING, "string")
game_read.table = with_ext({ "concat", "insert", "maxn", "remove", "sort" }, "table")
game_read.math = with_ext(MATH, "math")
game_read.bit = gen.bit
game_read.coroutine = fields({ "create", "resume", "running", "status", "wrap", "yield" })

stds.ao_game = { read_globals = game_read, globals = merge({}, allow.writable) }

-- Data addon: one writable global, nothing else.
stds.ao_data = { globals = { "AzerothOracleData" } }

-- Tests: busted plus the WoW stubs. Stubs are assigned by tests, so the Blizzard names are writable here.
local stub = { globals = {} }
for k, v in pairs(game_read) do
	if type(k) == "number" then
		stub.globals[#stub.globals + 1] = v
	elseif not set({ "string", "table", "math", "bit", "coroutine" })[k] then
		stub.globals[k] = v
	end
end
merge(stub.globals, allow.writable)
stds.ao_wowstub = stub

std = "ao_game"
max_line_length = 120
ignore = { "212/_", "211/ADDON" } -- unused argument named _; the addon name from `local ADDON, ns = ...`
exclude_files = { ".cache/**", ".claude/**", ".git/**", "tests/fixtures/**" }

files["AzerothOracle/Core/**"] = { std = "ao_core" }
files["AzerothOracle_Data/**"] = { std = "ao_data", max_line_length = false }
files["tests/lua/**"] = { std = "luajit+busted+ao_wowstub" }
files["tests/lua/stub/**"] = { std = "luajit+busted+ao_wowstub", ignore = { "212/self", "212/world" } } -- stub methods
files["tools/lua/**"] = { std = "lua51+luajit" }
files["tests/python/**"] = { std = "lua51+luajit" }
