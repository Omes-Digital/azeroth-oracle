local _, ns = ...
ns.Json = ns.Json or {}
local Json = ns.Json
local Util = ns.Util

-- Canonical JSON (contract section 4): no whitespace, keys sorted bytewise, integers as %.0f,
-- escapes exactly as JSON.stringify, UTF-8 checked both ways.

local byte, char, sub, find = string.byte, string.char, string.sub, string.find
local format, gsub = string.format, string.gsub
local floor, huge = math.floor, math.huge
local concat, sort = table.concat, table.sort

local MAX_DEPTH = 512
local TWO53 = 9007199254740992

-- Marks are metatables, so Util.copy keeps them and nothing is stored in the table itself.
local OBJECT_MT = { __jsonMark = "object" }
local ARRAY_MT = { __jsonMark = "array" }

Json.null = setmetatable({}, {
	__tostring = function()
		return "null"
	end,
})

function Json.object(t)
	return setmetatable(t or {}, OBJECT_MT)
end

function Json.array(t)
	return setmetatable(t or {}, ARRAY_MT)
end

-- "object", "array" or nil for an unmarked table (extra helper for Schema and Registry).
function Json.mark(t)
	local mt = getmetatable(t)
	if mt == OBJECT_MT then
		return "object"
	elseif mt == ARRAY_MT then
		return "array"
	end
	return nil
end

local function fail(code, message, path)
	return { code = code, message = message, path = path }
end

local function pointerToken(k)
	return (gsub(gsub(tostring(k), "~", "~0"), "/", "~1"))
end

---------------------------------------------------------------------------------------------------
-- encode

local ESCAPES = {
	['"'] = '\\"',
	["\\"] = "\\\\",
	["\b"] = "\\b",
	["\f"] = "\\f",
	["\n"] = "\\n",
	["\r"] = "\\r",
	["\t"] = "\\t",
}
for i = 0, 31 do
	local c = char(i)
	if not ESCAPES[c] then
		ESCAPES[c] = format("\\u%04x", i)
	end
end

local function quote(s)
	return '"' .. gsub(s, '[%z\1-\31"\\]', ESCAPES) .. '"'
end

-- Classifies a table: "array", n | "object" | nil, message.
local function classify(t)
	local mark = Json.mark(t)
	local n, strings, others, maxIndex = 0, 0, 0, 0
	for k in pairs(t) do
		n = n + 1
		local kt = type(k)
		if kt == "string" then
			strings = strings + 1
		elseif kt == "number" and k == floor(k) and k >= 1 then
			if k > maxIndex then
				maxIndex = k
			end
		else
			others = others + 1
		end
	end
	local isSequence = others == 0 and strings == 0 and maxIndex == n
	if mark == "array" then
		if isSequence then
			return "array", n
		end
		return nil, "marked array has keys other than 1..n"
	elseif mark == "object" then
		if strings == n then
			return "object"
		end
		return nil, "marked object has non-string keys"
	end
	if n == 0 then
		return "array", 0
	end
	if strings == n then
		return "object"
	end
	if isSequence then
		return "array", n
	end
	return nil, "table mixes key types or is a sparse array"
end

local encodeValue

local function encodeNumber(v, path)
	if v ~= v or v == huge or v == -huge then
		return nil, fail("json_number", "NaN and infinities have no JSON form", path)
	end
	if v == 0 and 1 / v < 0 then
		return nil, fail("json_number", "-0 is not allowed", path)
	end
	if v == floor(v) and v < TWO53 and v > -TWO53 then
		return format("%.0f", v)
	end
	return format("%.17g", v)
end

encodeValue = function(v, path, depth, stack, out)
	local vt = type(v)
	if v == Json.null then
		out[#out + 1] = "null"
	elseif vt == "string" then
		if not Util.utf8Valid(v) then
			return fail("json_utf8", "string is not valid UTF-8", path)
		end
		out[#out + 1] = quote(v)
	elseif vt == "number" then
		local s, err = encodeNumber(v, path)
		if not s then
			return err
		end
		out[#out + 1] = s
	elseif vt == "boolean" then
		out[#out + 1] = v and "true" or "false"
	elseif vt == "table" then
		if depth > MAX_DEPTH then
			return fail("json_depth", "nesting deeper than " .. MAX_DEPTH, path)
		end
		if stack[v] then
			return fail("json_table", "table contains itself", path)
		end
		local kind, n = classify(v)
		if not kind then
			return fail("json_table", n, path)
		end
		stack[v] = true
		if kind == "array" then
			out[#out + 1] = "["
			for i = 1, n do
				if i > 1 then
					out[#out + 1] = ","
				end
				local err = encodeValue(v[i], path .. "/" .. (i - 1), depth + 1, stack, out)
				if err then
					return err
				end
			end
			out[#out + 1] = "]"
		else
			local keys = {}
			for k in pairs(v) do
				keys[#keys + 1] = k
			end
			sort(keys, Util.bytesLess)
			out[#out + 1] = "{"
			for i = 1, #keys do
				local k = keys[i]
				local kpath = path .. "/" .. pointerToken(k)
				if not Util.utf8Valid(k) then
					return fail("json_utf8", "key is not valid UTF-8", kpath)
				end
				if i > 1 then
					out[#out + 1] = ","
				end
				out[#out + 1] = quote(k)
				out[#out + 1] = ":"
				local err = encodeValue(v[k], kpath, depth + 1, stack, out)
				if err then
					return err
				end
			end
			out[#out + 1] = "}"
		end
		stack[v] = nil
	else
		return fail("json_type", "cannot encode a value of type " .. vt, path)
	end
	return nil
end

function Json.encode(v)
	local out = {}
	local err = encodeValue(v, "", 1, {}, out)
	if err then
		return nil, err
	end
	return concat(out)
end

---------------------------------------------------------------------------------------------------
-- decode

local function utf8Char(cp)
	if cp < 0x80 then
		return char(cp)
	elseif cp < 0x800 then
		return char(0xC0 + floor(cp / 0x40), 0x80 + cp % 0x40)
	elseif cp < 0x10000 then
		return char(0xE0 + floor(cp / 0x1000), 0x80 + floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
	end
	return char(0xF0 + floor(cp / 0x40000), 0x80 + floor(cp / 0x1000) % 0x40, 0x80 + floor(cp / 0x40) % 0x40,
		0x80 + cp % 0x40)
end

local SIMPLE_ESCAPES = {
	[34] = '"',
	[92] = "\\",
	[47] = "/",
	[98] = "\b",
	[102] = "\f",
	[110] = "\n",
	[114] = "\r",
	[116] = "\t",
}

local function syntax(pos, what)
	return fail("json_syntax", what .. " at byte " .. pos)
end

local function skip(s, pos)
	local _, e = find(s, "^[ \t\r\n]*", pos)
	return e + 1
end

local decodeValue

local function hex4(s, pos)
	local h = sub(s, pos, pos + 3)
	if not find(h, "^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$") then
		return nil
	end
	return tonumber(h, 16)
end

local function decodeString(s, pos)
	-- pos is just after the opening quote
	local parts = {}
	while true do
		local j = find(s, '[%z\1-\31"\\]', pos)
		if not j then
			return nil, syntax(pos, "unterminated string")
		end
		if j > pos then
			parts[#parts + 1] = sub(s, pos, j - 1)
		end
		local c = byte(s, j)
		if c == 34 then
			return concat(parts), j + 1
		elseif c == 92 then
			local e = byte(s, j + 1)
			if SIMPLE_ESCAPES[e] then
				parts[#parts + 1] = SIMPLE_ESCAPES[e]
				pos = j + 2
			elseif e == 117 then
				local cp = hex4(s, j + 2)
				if not cp then
					return nil, syntax(j, "bad \\u escape")
				end
				pos = j + 6
				if cp >= 0xD800 and cp <= 0xDBFF then
					local lo
					if sub(s, pos, pos + 1) == "\\u" then
						lo = hex4(s, pos + 2)
					end
					if not lo or lo < 0xDC00 or lo > 0xDFFF then
						return nil, fail("json_utf8", "unpaired surrogate escape at byte " .. j)
					end
					cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00)
					pos = pos + 6
				elseif cp >= 0xDC00 and cp <= 0xDFFF then
					return nil, fail("json_utf8", "unpaired surrogate escape at byte " .. j)
				end
				parts[#parts + 1] = utf8Char(cp)
			else
				return nil, syntax(j, "bad escape")
			end
		else
			return nil, syntax(j, "control character in string")
		end
	end
end

local function decodeNumber(s, pos)
	local i = pos
	if byte(s, i) == 45 then
		i = i + 1
	end
	local c = byte(s, i)
	if c == 48 then
		i = i + 1
	elseif c and c >= 49 and c <= 57 then
		local _, e = find(s, "^%d+", i)
		i = e + 1
	else
		return nil, syntax(pos, "bad number")
	end
	if byte(s, i) == 46 then
		local _, e = find(s, "^%d+", i + 1)
		if not e then
			return nil, syntax(i, "bad fraction")
		end
		i = e + 1
	end
	c = byte(s, i)
	if c == 101 or c == 69 then
		i = i + 1
		c = byte(s, i)
		if c == 43 or c == 45 then
			i = i + 1
		end
		local _, e = find(s, "^%d+", i)
		if not e then
			return nil, syntax(i, "bad exponent")
		end
		i = e + 1
	end
	return tonumber(sub(s, pos, i - 1)), i
end

decodeValue = function(s, pos, depth)
	if depth > MAX_DEPTH then
		return nil, fail("json_depth", "nesting deeper than " .. MAX_DEPTH)
	end
	pos = skip(s, pos)
	local c = byte(s, pos)
	if c == 123 then -- {
		local obj = Json.object({})
		pos = skip(s, pos + 1)
		if byte(s, pos) == 125 then
			return obj, pos + 1
		end
		while true do
			if byte(s, pos) ~= 34 then
				return nil, syntax(pos, "expected a key")
			end
			local key, err = decodeString(s, pos + 1)
			if not key then
				return nil, err
			end
			pos = skip(s, err)
			if byte(s, pos) ~= 58 then
				return nil, syntax(pos, "expected ':'")
			end
			local value
			value, err = decodeValue(s, pos + 1, depth + 1)
			if value == nil then
				return nil, err
			end
			if obj[key] ~= nil then
				return nil, fail("json_duplicate", "duplicate key " .. quote(key))
			end
			obj[key] = value
			pos = skip(s, err)
			c = byte(s, pos)
			if c == 44 then
				pos = skip(s, pos + 1)
			elseif c == 125 then
				return obj, pos + 1
			else
				return nil, syntax(pos, "expected ',' or '}'")
			end
		end
	elseif c == 91 then -- [
		local arr = Json.array({})
		pos = skip(s, pos + 1)
		if byte(s, pos) == 93 then
			return arr, pos + 1
		end
		local n = 0
		while true do
			local value, err = decodeValue(s, pos, depth + 1)
			if value == nil then
				return nil, err
			end
			n = n + 1
			arr[n] = value
			pos = skip(s, err)
			c = byte(s, pos)
			if c == 44 then
				pos = pos + 1
			elseif c == 93 then
				return arr, pos + 1
			else
				return nil, syntax(pos, "expected ',' or ']'")
			end
		end
	elseif c == 34 then
		return decodeString(s, pos + 1)
	elseif c == 116 then
		if sub(s, pos, pos + 3) == "true" then
			return true, pos + 4
		end
	elseif c == 102 then
		if sub(s, pos, pos + 4) == "false" then
			return false, pos + 5
		end
	elseif c == 110 then
		if sub(s, pos, pos + 3) == "null" then
			return Json.null, pos + 4
		end
	elseif c == 45 or (c and c >= 48 and c <= 57) then
		return decodeNumber(s, pos)
	end
	if not c then
		return nil, syntax(pos, "unexpected end of input")
	end
	return nil, syntax(pos, "unexpected character")
end

function Json.decode(s)
	if type(s) ~= "string" then
		return nil, fail("json_syntax", "input is not a string")
	end
	if not Util.utf8Valid(s) then
		return nil, fail("json_utf8", "input is not valid UTF-8")
	end
	local value, pos = decodeValue(s, 1, 1)
	if value == nil then
		return nil, pos
	end
	pos = skip(s, pos)
	if pos <= #s then
		return nil, syntax(pos, "trailing characters")
	end
	return value
end
