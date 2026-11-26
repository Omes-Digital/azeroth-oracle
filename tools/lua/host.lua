-- LuaJIT host (contract 3.4): reads one JSON request from stdin, writes one JSON reply plus "\n" to stdout.
--
--   luajit tools/lua/host.lua --root <repo> [--data <dir>]
--
-- --data names the data addon (a folder holding AzerothOracle_Data.toc, or a repo root); the default is
-- <root>/AzerothOracle_Data. The data addon is loaded only by the ops that read it (run, parse, benchmark).
-- Exit codes: 0 op completed; 1 request or codec error; 2 internal Lua error; 3 addon or data failed to load.
-- Only the reply goes to stdout; diagnostics go to stderr.

local scriptDir = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."

local function usage(message)
	io.stderr:write("host.lua: " .. message .. "\nusage: luajit tools/lua/host.lua --root <repo> [--data <dir>]\n")
end

local root, dataRoot
do
	local i = 1
	while arg and arg[i] do
		local a = arg[i]
		if a == "--root" and arg[i + 1] then
			root = arg[i + 1]
			i = i + 2
		elseif a == "--data" and arg[i + 1] then
			dataRoot = arg[i + 1]
			i = i + 2
		else
			usage("unknown argument " .. a)
			i = i + 1
		end
	end
end
root = root or (scriptDir .. "/../..")

local loader = dofile(scriptDir .. "/loader.lua")

-- Minimal JSON writer for replies sent before the addon's Json module is available.
local function plainError(code, message)
	local function q(s)
		return '"' .. tostring(s):gsub('[%z\1-\31"\\]', function(c)
			local map = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
			return map[c] or string.format("\\u%04x", c:byte())
		end) .. '"'
	end
	return '{"error":{"code":' .. q(code) .. ',"message":' .. q(message) .. '},"ok":false}'
end

local function finish(text, code)
	io.stdout:write(text, "\n")
	io.stdout:flush()
	os.exit(code)
end

local ns, loadErr = loader.loadAddon(root)
if not ns then
	io.stderr:write(tostring(loadErr), "\n")
	finish(plainError("load", "the addon failed to load: " .. tostring(loadErr)), 3)
end
local Json = ns.Json

local function reply(value, code)
	local text, err = Json.encode(value)
	if not text then
		io.stderr:write("reply could not be encoded: ", err.code, " ", err.message, " at ", tostring(err.path), "\n")
		finish(plainError("internal", "reply could not be encoded: " .. err.message .. " at " .. tostring(err.path)), 2)
	end
	finish(text, code)
end

local function failWith(code, message, path, exitCode)
	reply({ ok = false, error = { code = code, message = message, path = path } }, exitCode or 1)
end

local data
local function needData()
	if data then
		return data
	end
	local d, err = loader.loadData(dataRoot or (root .. "/AzerothOracle_Data"))
	if not d then
		io.stderr:write(tostring(err), "\n")
		failWith("load", "the data addon failed to load: " .. tostring(err), nil, 3)
	end
	data = d
	return data
end

local function isInt(v)
	return type(v) == "number" and v == math.floor(v) and math.abs(v) < 2 ^ 53
end

local function asObject(v)
	if v == nil then
		return Json.object({})
	end
	return v
end

local function baseCtx(req)
	local c = type(req.ctx) == "table" and req.ctx or {}
	if not isInt(c.now) then
		failWith("bad_request", "ctx.now must be an integer epoch", "/ctx/now")
	end
	local Rules = ns.Rules or {}
	return {
		data = needData(),
		snapshot = c.snapshot,
		prices = c.prices,
		now = c.now,
		clientBuild = isInt(c.clientBuild) and c.clientBuild or nil,
		host = "companion",
		rules = { skillUp = Rules.DEFAULT or "classic-linear-v1" },
		limits = { maxLabels = nil, simRuns = 500, simSeed = 20261123 },
		checkpoint = nil,
	}
end

local ops = {}

function ops.list()
	reply({ ok = true, tools = ns.Registry.list() }, 0)
end

function ops.run(req)
	if type(req.tool) ~= "string" or not ns.Registry.get(req.tool) then
		failWith("unknown_tool", "no tool named " .. tostring(req.tool), "/tool")
	end
	local args = asObject(req.args)
	local ctx = baseCtx(req)
	local card, toolData = ns.Registry.run(ctx, req.tool, args)
	reply({ ok = true, card = card, data = toolData }, 0)
end

function ops.parse(req)
	if type(req.text) ~= "string" then
		failWith("bad_request", "text must be a string", "/text")
	end
	reply({ ok = true, result = ns.Parser.parse(req.text, needData()) }, 0)
end

function ops.encode(req)
	local text, err = ns.Codec.encode(req.kind, req.payload)
	if not text then
		failWith(err.code, err.message, err.path)
	end
	reply({ ok = true, text = text }, 0)
end

function ops.decode(req)
	local kind, payload = ns.Codec.decode(req.text, req.kind)
	if not kind then
		failWith(payload.code, payload.message, payload.path)
	end
	reply({ ok = true, kind = kind, payload = payload }, 0)
end

function ops.validate(req)
	local known = false
	for _, n in ipairs(ns.Schema.names) do
		if n == req.schema then
			known = true
		end
	end
	if not known then
		failWith("unknown_schema", "schema must be one of card answer snapshot prices ask", "/schema")
	end
	local ok, errors = ns.Schema.validate(req.schema, req.value)
	reply({ ok = true, valid = ok, errors = Json.array(errors) }, 0)
end

function ops.benchmark(req)
	local profession = req.profession == nil and "Blacksmithing" or req.profession
	if type(profession) ~= "string" then
		failWith("bad_request", "profession must be a string", "/profession")
	end
	local ctx = baseCtx(req)
	ctx.snapshot = nil
	local line
	for sl, p in pairs(ctx.data.professions or {}) do
		if type(p) == "table" and type(p.name) == "string" and p.name:lower() == profession:lower() then
			line = sl
		end
	end
	if not line then
		failWith("unknown_profession", "no profession named " .. profession, "/profession")
	end
	local route = ctx.data.benchmark and ctx.data.benchmark[line]
	if not route then
		failWith("no_route", "no benchmark route for " .. profession, "/profession")
	end
	if not (ns.Profession and ns.Profession.benchmark) then
		failWith("internal", "Profession.benchmark is not loaded", nil, 2)
	end
	local res, berr = ns.Profession.benchmark(ctx, route)
	if not res then
		failWith(berr and berr.code or "internal", berr and berr.message or "the benchmark could not be built")
	end
	-- An infeasible side has no gold or crafts (infinite in the result; JSON has no form for them).
	local function finite(x)
		return type(x) == "number" and x == x and x > -math.huge and x < math.huge and x or nil
	end
	local function pick(r)
		r = r or {}
		return { feasible = r.feasible, exact = r.exact, gold = finite(r.gold), crafts = finite(r.crafts),
			steps = Json.array(r.steps or {}) }
	end
	reply({ ok = true, free = pick(res.free), forced = pick(res.forced) }, 0)
end

local input = io.read("*a") or ""
local req, jerr = Json.decode(input)
if req == nil then
	failWith(jerr.code, "request is not JSON: " .. jerr.message)
end
if type(req) ~= "table" or Json.mark(req) ~= "object" then
	failWith("bad_request", "the request must be a JSON object")
end
local op = ops[req.op]
if not op then
	failWith("unknown_op", "unknown op " .. tostring(req.op), "/op")
end

local ok, trace = xpcall(function()
	op(req)
end, debug.traceback)
if not ok then
	io.stderr:write(tostring(trace), "\n")
	failWith("internal", tostring(trace), nil, 2)
end
