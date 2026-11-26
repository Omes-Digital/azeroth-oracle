-- Shared spec helper (unit B). Specs run from the repo root under busted on LuaJIT:
--
--   local helper = require("tests.lua.helper")
--   local ns, env = helper.loadAddon()          -- fresh Core load in the 2.1 sandbox (new ns each call)
--   local data = helper.dataMini()              -- tests/fixtures/data-mini, loaded fresh
--   local ctx = helper.ctx(ns, { data = data }) -- a companion-style ctx (3.1); fields override
--   helper.lua51Pcall()                         -- Lua 5.1 pcall emulation in the last loaded sandbox
--   helper.readFile(path), helper.readJson(ns, path), helper.fixture("codec/index.json")

local helper = {}

helper.root = "."
helper.loader = dofile(helper.root .. "/tools/lua/loader.lua")

local lastEnv

-- Loads every `Core\` file of the TOC into a fresh ns and sandbox. Raises on failure.
-- opts.skip (see the loader) leaves files out: helper.NO_TOOLS gives a core with an empty tool registry.
helper.NO_TOOLS = { skip = { ["Core\\Tools.lua"] = true } }
function helper.loadAddon(root, opts)
	local ns, env = helper.loader.loadAddon(root or helper.root, opts)
	assert(ns, env)
	lastEnv = env
	return ns, env
end

function helper.loadData(dir)
	local data, err = helper.loader.loadData(dir)
	assert(data, err)
	return data
end

function helper.dataMini()
	return helper.loadData(helper.root .. "/tests/fixtures/data-mini")
end

function helper.readFile(path)
	local s = helper.loader.readFile(path)
	assert(s, "cannot read " .. path)
	return s
end

function helper.fixture(rel)
	return helper.readFile(helper.root .. "/tests/fixtures/" .. rel)
end

function helper.readJson(ns, path)
	local value, err = ns.Json.decode(helper.readFile(path))
	assert(value ~= nil, err and (err.code .. ": " .. err.message))
	return value
end

helper.NOW = 1795392000

-- ctx as 3.1 describes it, host "companion"; overrides replace fields (pass data = false for no data).
function helper.ctx(ns, overrides)
	overrides = overrides or {}
	local ctx = {
		now = helper.NOW,
		host = "companion",
		rules = { skillUp = (ns and ns.Rules and ns.Rules.DEFAULT) or "classic-linear-v1" },
		limits = { simRuns = 500, simSeed = 20261123 },
	}
	for k, v in pairs(overrides) do
		ctx[k] = v
	end
	if ctx.data == false then
		ctx.data = nil
	end
	return ctx
end

-- Replaces pcall and xpcall in the sandbox (default: the last one helper.loadAddon made) with wrappers that make
-- the call from inside a string.gsub callback. LuaJIT cannot yield across that C boundary, just as WoW's Lua 5.1
-- cannot yield across pcall, so a yield under a Core pcall fails here the way it would in the game (2.1).
-- Returns a function that restores the originals.
function helper.lua51Pcall(env)
	env = env or lastEnv
	assert(env, "load the addon first")
	local realPcall, realXpcall = rawget(env, "pcall"), rawget(env, "xpcall")
	local unpack = unpack or table.unpack

	local function throughGsub(fn)
		local results
		string.gsub("x", "x", function()
			results = fn()
			return ""
		end)
		return unpack(results, 1, results.n)
	end
	local function pack(...)
		return { n = select("#", ...), ... }
	end

	rawset(env, "pcall", function(f, ...)
		local args = pack(...)
		return throughGsub(function()
			return pack(realPcall(f, unpack(args, 1, args.n)))
		end)
	end)
	rawset(env, "xpcall", function(f, handler, ...)
		local args = pack(...)
		return throughGsub(function()
			return pack(realXpcall(f, handler, unpack(args, 1, args.n)))
		end)
	end)
	return function()
		rawset(env, "pcall", realPcall)
		rawset(env, "xpcall", realXpcall)
	end
end

-- Canonical bytes of a value (for comparing decoded structures independent of key order).
function helper.canon(ns, value)
	local s, err = ns.Json.encode(value)
	assert(s, err and (err.code .. ": " .. err.message .. " at " .. tostring(err.path)))
	return s
end

-- All text a card displays (title, subtitle, headings, lines, table cells, warnings, nested columns), one per line.
function helper.cardText(card)
	local out = { card.title, card.subtitle }
	local function add(s)
		out[#out + 1] = s.heading
		for _, l in ipairs(s.lines or {}) do
			out[#out + 1] = l
		end
		for _, row in ipairs(s.table and s.table.rows or {}) do
			for _, cell in ipairs(row) do
				out[#out + 1] = cell
			end
		end
		for _, inner in ipairs(s.columns or {}) do
			add(inner)
		end
	end
	for _, s in ipairs(card.sections) do
		add(s)
	end
	for _, w in ipairs(card.warnings) do
		out[#out + 1] = w
	end
	return table.concat(out, "\n")
end

-- Asserts the producer rules for card.refs (contract 5.1) and returns the refs as a list: the card is valid, there is
-- at least one ref, every name occurs in the card's text, no (type, name) pair repeats. Returns a map "type:name" ->
-- ref as the second result.
function helper.checkRefs(ns, card)
	local ok, errors = ns.Cards.validate(card)
	local msg = {}
	for _, e in ipairs(errors) do
		msg[#msg + 1] = e.path .. " " .. e.message
	end
	assert(ok, table.concat(msg, "; "))
	assert(card.refs and #card.refs > 0, "card has no refs")
	local text = helper.cardText(card)
	local seen = {}
	for _, r in ipairs(card.refs) do
		assert(text:find(r.name, 1, true), "ref name not in the card text: " .. r.name)
		local key = r.type .. ":" .. r.name
		assert(not seen[key], "duplicate ref " .. key)
		seen[key] = r
	end
	return card.refs, seen
end

return helper
