local _, ns = ...
ns.Registry = ns.Registry or {}
local Registry = ns.Registry
local Util = ns.Util
local Json = ns.Json
local Cards = ns.Cards


local floor = math.floor
local find = string.find

-- What ctx.checkpoint yields (2.1). Any other yield from a tool is an error.
Registry.YIELD = setmetatable({}, {
	__tostring = function()
		return "Registry.YIELD"
	end,
})

local defs = {}

local TYPES = { string = true, integer = true, boolean = true, array = true }
local ITEM_TYPES = { string = true, integer = true, boolean = true }

local function err(code, message, path)
	return { code = code, message = message, path = path }
end

local function arrayLength(v)
	if type(v) ~= "table" or v == Json.null or Json.mark(v) == "object" then
		return nil
	end
	local n, max = 0, 0
	for k in pairs(v) do
		if type(k) ~= "number" or k ~= floor(k) or k < 1 then
			return nil
		end
		n = n + 1
		if k > max then
			max = k
		end
	end
	if max ~= n then
		return nil
	end
	return n
end

local function isObject(v)
	if type(v) ~= "table" or v == Json.null or Json.mark(v) == "array" then
		return false
	end
	for k in pairs(v) do
		if type(k) ~= "string" then
			return false
		end
	end
	return true
end

local function scalarOk(t, v)
	if t == "string" then
		return type(v) == "string" and Util.utf8Valid(v)
	elseif t == "integer" then
		return Util.isInteger(v)
	elseif t == "boolean" then
		return type(v) == "boolean"
	end
	return false
end

local function checkParam(p, seen)
	if type(p) ~= "table" then
		return "a param is not a table"
	end
	if type(p.name) ~= "string" or not find(p.name, "^[A-Za-z][A-Za-z0-9_]*$") then
		return "param name must match ^[A-Za-z][A-Za-z0-9_]*$"
	end
	if seen[p.name] then
		return "param " .. p.name .. " is listed twice"
	end
	seen[p.name] = true
	if not TYPES[p.type] then
		return "param " .. p.name .. " has an unknown type"
	end
	if p.required ~= nil and type(p.required) ~= "boolean" then
		return "param " .. p.name .. ": required must be a boolean"
	end
	if type(p.description) ~= "string" or p.description == "" then
		return "param " .. p.name .. " needs a description"
	end
	if p.type == "array" then
		if not ITEM_TYPES[p.items] then
			return "param " .. p.name .. ": items must be string, integer or boolean"
		end
	elseif p.items ~= nil then
		return "param " .. p.name .. ": items is only for arrays"
	end
	for _, b in ipairs({ "minimum", "maximum" }) do
		if p[b] ~= nil then
			if not Util.isInteger(p[b]) or p.type == "boolean" then
				return "param " .. p.name .. ": " .. b .. " must be an integer (not on booleans)"
			end
		end
	end
	if p.minimum and p.maximum and p.minimum > p.maximum then
		return "param " .. p.name .. ": minimum is above maximum"
	end
	if p.enum ~= nil then
		local n = arrayLength(p.enum)
		if not n or n == 0 or p.type == "boolean" then
			return "param " .. p.name .. ": enum must be a non-empty array (not on booleans)"
		end
		local et = p.type == "array" and p.items or p.type
		for i = 1, n do
			if not scalarOk(et, p.enum[i]) then
				return "param " .. p.name .. ": enum value " .. i .. " is not a " .. et
			end
		end
	end
	return nil
end

-- register(def) -> true | nil, err (codes: bad_def, bad_params, duplicate)
function Registry.register(def)
	if type(def) ~= "table" then
		return nil, err("bad_def", "a tool definition must be a table")
	end
	if type(def.name) ~= "string" or not find(def.name, "^[a-z_]+$") then
		return nil, err("bad_def", "tool name must match ^[a-z_]+$")
	end
	if defs[def.name] then
		return nil, err("duplicate", "a tool named " .. def.name .. " is already registered")
	end
	if type(def.description) ~= "string" or def.description == "" then
		return nil, err("bad_def", def.name .. ": description is required")
	end
	if def.host ~= "lua" and def.host ~= "companion" then
		return nil, err("bad_def", def.name .. ': host must be "lua" or "companion"')
	end
	if def.host == "lua" and type(def.run) ~= "function" then
		return nil, err("bad_def", def.name .. ": a lua tool needs run(ctx, args)")
	end
	if def.host == "companion" and def.run ~= nil then
		return nil, err("bad_def", def.name .. ": a companion tool has no run function")
	end
	local params = def.params
	if params == nil then
		params = {}
	end
	local n = arrayLength(params)
	if not n then
		return nil, err("bad_params", def.name .. ": params must be an array")
	end
	local seen = {}
	for i = 1, n do
		local problem = checkParam(params[i], seen)
		if problem then
			return nil, err("bad_params", def.name .. ": " .. problem)
		end
	end
	defs[def.name] = def
	return true
end

function Registry.get(name)
	return defs[name]
end

local function property(p)
	local prop = { type = p.type, description = p.description }
	local enum
	if p.enum then
		enum = Json.array({})
		for i = 1, #p.enum do
			enum[i] = p.enum[i]
		end
	end
	if p.type == "array" then
		prop.items = { type = p.items, enum = enum }
		prop.minItems, prop.maxItems = p.minimum, p.maximum
	else
		prop.enum = enum
		if p.type == "integer" then
			prop.minimum, prop.maximum = p.minimum, p.maximum
		elseif p.type == "string" then
			prop.minLength, prop.maxLength = p.minimum, p.maximum
		end
	end
	return prop
end

-- Array sorted by name of {name, description, host, parameters} (parameters as JSON Schema, 3.3).
function Registry.list()
	local names = {}
	for name in pairs(defs) do
		names[#names + 1] = name
	end
	table.sort(names, Util.bytesLess)
	local out = Json.array({})
	for i, name in ipairs(names) do
		local def = defs[name]
		local properties, required = Json.object({}), Json.array({})
		for _, p in ipairs(def.params or {}) do
			properties[p.name] = property(p)
			if p.required then
				required[#required + 1] = p.name
			end
		end
		out[i] = {
			name = def.name,
			description = def.description,
			host = def.host,
			parameters = { type = "object", properties = properties, required = required, additionalProperties = false },
		}
	end
	return out
end

local function checkValue(p, v, path, errors)
	local function add(message)
		errors[#errors + 1] = { path = path, message = message }
	end
	local function inEnum(x)
		if not p.enum then
			return true
		end
		for i = 1, #p.enum do
			if p.enum[i] == x then
				return true
			end
		end
		return false
	end
	if p.type == "array" then
		local n = arrayLength(v)
		if not n then
			return add("expected an array")
		end
		if p.minimum and n < p.minimum then
			add("needs at least " .. p.minimum .. " items")
		end
		if p.maximum and n > p.maximum then
			add("takes at most " .. p.maximum .. " items")
		end
		for i = 1, n do
			if not scalarOk(p.items, v[i]) then
				errors[#errors + 1] = { path = path .. "/" .. (i - 1), message = "expected " .. p.items }
			elseif not inEnum(v[i]) then
				errors[#errors + 1] = { path = path .. "/" .. (i - 1), message = "not an allowed value" }
			end
		end
		return
	end
	if not scalarOk(p.type, v) then
		return add("expected " .. (p.type == "integer" and "an integer" or "a " .. p.type))
	end
	if not inEnum(v) then
		return add("not one of the allowed values")
	end
	local size = v
	if p.type == "string" then
		size = Util.utf8Len(v)
	end
	if p.minimum and size < p.minimum then
		add(p.type == "string" and ("shorter than " .. p.minimum .. " chars") or ("less than " .. p.minimum))
	end
	if p.maximum and size > p.maximum then
		add(p.type == "string" and ("longer than " .. p.maximum .. " chars") or ("greater than " .. p.maximum))
	end
end

-- validateArgs(name, args) -> ok, errors ({{path, message}}, JSON Pointer paths)
function Registry.validateArgs(name, args)
	local def = defs[name]
	if not def then
		return false, { { path = "", message = "unknown tool " .. tostring(name) } }
	end
	if args == nil then
		args = {}
	end
	if not isObject(args) then
		return false, { { path = "", message = "arguments must be an object" } }
	end
	local errors = {}
	local byName = {}
	for _, p in ipairs(def.params or {}) do
		byName[p.name] = p
	end
	local keys = Util.sortedKeys(args)
	for _, k in ipairs(keys) do
		if not byName[k] then
			errors[#errors + 1] = { path = "/" .. k, message = "unknown argument" }
		end
	end
	for _, p in ipairs(def.params or {}) do
		local v = args[p.name]
		if v == nil then
			if p.required then
				errors[#errors + 1] = { path = "/" .. p.name, message = "required" }
			end
		else
			checkValue(p, v, "/" .. p.name, errors)
		end
	end
	return #errors == 0, errors
end

local function errorText(e)
	if type(e) == "table" and type(e.message) == "string" then
		return e.message
	end
	local ok, s = pcall(tostring, e)
	return ok and s or "unknown error"
end

local function pack(...)
	return { n = select("#", ...), ... }
end

-- run(ctx, name, args) -> card, data. Never raises. The tool runs in a coroutine of its own and is never
-- called under pcall (2.1): a yield of Registry.YIELD is passed out to the caller's coroutine.
function Registry.run(ctx, name, args)
	local def = defs[name]
	if not def then
		return Cards.fail(ctx, "Unknown tool: " .. tostring(name))
	end
	if def.host ~= "lua" or type(def.run) ~= "function" then
		return Cards.fail(ctx, "The tool " .. name .. " runs in the helper, not here.")
	end
	if args == nil then
		args = Json.object({})
	end
	local ok, errors = Registry.validateArgs(name, args)
	if not ok then
		local first = errors[1]
		local where = first.path ~= "" and (first.path .. " ") or ""
		return Cards.fail(ctx, "Invalid arguments for " .. name .. ": " .. where .. first.message .. ".")
	end

	-- A card that shows a figure from one of TradeSkillMaster's price files carries the credit line (11.1).
	local Prices = ns.Prices
	if Prices then
		Prices.resetUse(ctx.prices)
	end

	local co = coroutine.create(def.run)
	local inCoroutine = coroutine.running() ~= nil
	local res = pack(coroutine.resume(co, ctx, args))
	while true do
		if not res[1] then
			return Cards.fail(ctx, "The " .. name .. " tool failed: " .. errorText(res[2]))
		end
		if coroutine.status(co) == "dead" then
			break
		end
		if res[2] ~= Registry.YIELD or res.n ~= 2 then
			return Cards.fail(ctx, "The " .. name .. " tool yielded something other than Registry.YIELD.")
		end
		if inCoroutine then
			coroutine.yield()
		end
		res = pack(coroutine.resume(co))
	end

	local card, data = res[2], res[3]
	if type(card) ~= "table" then
		return Cards.fail(ctx, "The " .. name .. " tool returned no card.")
	end
	if Prices then
		Prices.addCredit(ctx.prices, card, ctx.now)
	end
	-- Validation never yields (2.1), so it may run under pcall: a card with a reference cycle overflows the
	-- validator's stack, and that must come out as an error card, never as a raised error (2.2).
	local okv, valid, problems = pcall(Cards.validate, card)
	if not okv then
		return Cards.fail(ctx, "The " .. name .. " tool made an invalid card.")
	end
	if not valid then
		local p = problems[1]
		return Cards.fail(ctx, "The " .. name .. " tool made an invalid card (" .. (p.path == "" and "/" or p.path) ..
			": " .. p.message .. ").")
	end
	if type(data) ~= "table" then
		data = nil
	end
	return card, data
end
