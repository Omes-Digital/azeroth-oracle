local _, ns = ...
ns.Codec = ns.Codec or {}
local Codec = ns.Codec
local Json = ns.Json
local Schema = ns.Schema

-- AO1.<kind>.<len>.<crc>.<body> (contract section 6). CRC-32 and base64url in plain arithmetic: no `bit`.

local byte, char, sub, find, gsub, format = string.byte, string.char, string.sub, string.find, string.gsub,
	string.format
local floor = math.floor
local concat = table.concat

local MAX_LEN = 1048576
local SCHEMA_OF = { snap = "snapshot", ask = "ask", cards = "answer", prices = "prices" }

local function fail(code, message, path)
	return { code = code, message = message, path = path }
end

---------------------------------------------------------------------------------------------------
-- byte xor from a 16 x 16 nibble table

local XOR4 = {}
for a = 0, 15 do
	for b = 0, 15 do
		local r, bit, x, y = 0, 1, a, b
		for _ = 1, 4 do
			if x % 2 ~= y % 2 then
				r = r + bit
			end
			x, y, bit = floor(x / 2), floor(y / 2), bit * 2
		end
		XOR4[a * 16 + b] = r
	end
end

local function xor8(a, b)
	return XOR4[(a % 16) * 16 + b % 16] + 16 * XOR4[floor(a / 16) * 16 + floor(b / 16)]
end

---------------------------------------------------------------------------------------------------
-- CRC-32/IEEE, reflected 0xEDB88320. The table holds each entry as four bytes, low byte first.

local T0, T1, T2, T3 = {}, {}, {}, {}
do
	local P = { 0x20, 0x83, 0xB8, 0xED } -- 0xEDB88320, low byte first
	for n = 0, 255 do
		local c0, c1, c2, c3 = n, 0, 0, 0
		for _ = 1, 8 do
			local odd = c0 % 2 == 1
			-- shift the 32-bit value right by one
			c0 = floor(c0 / 2) + (c1 % 2) * 128
			c1 = floor(c1 / 2) + (c2 % 2) * 128
			c2 = floor(c2 / 2) + (c3 % 2) * 128
			c3 = floor(c3 / 2)
			if odd then
				c0, c1, c2, c3 = xor8(c0, P[1]), xor8(c1, P[2]), xor8(c2, P[3]), xor8(c3, P[4])
			end
		end
		T0[n], T1[n], T2[n], T3[n] = c0, c1, c2, c3
	end
end

function Codec.crc32(s)
	local c0, c1, c2, c3 = 255, 255, 255, 255
	local n = #s
	local i = 1
	while i <= n do
		local last = i + 4095
		if last > n then
			last = n
		end
		local bytes = { byte(s, i, last) }
		for j = 1, #bytes do
			local idx = xor8(c0, bytes[j])
			c0 = xor8(c1, T0[idx])
			c1 = xor8(c2, T1[idx])
			c2 = xor8(c3, T2[idx])
			c3 = T3[idx]
		end
		i = last + 1
	end
	return (255 - c3) * 16777216 + (255 - c2) * 65536 + (255 - c1) * 256 + (255 - c0)
end

local HEX = "0123456789abcdef"
local function hex8(n)
	local out = {}
	for i = 8, 1, -1 do
		local d = n % 16
		out[i] = sub(HEX, d + 1, d + 1)
		n = floor(n / 16)
	end
	return concat(out)
end

---------------------------------------------------------------------------------------------------
-- base64url (RFC 4648 section 5), no padding

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local ENC = {}
local DEC = {}
for i = 1, 64 do
	ENC[i - 1] = sub(ALPHABET, i, i)
	DEC[byte(ALPHABET, i)] = i - 1
end

function Codec.b64encode(s)
	local out = {}
	local n = #s
	local i = 1
	while i + 2 <= n do
		local a, b, c = byte(s, i, i + 2)
		local v = a * 65536 + b * 256 + c
		out[#out + 1] = ENC[floor(v / 262144)] .. ENC[floor(v / 4096) % 64] .. ENC[floor(v / 64) % 64] .. ENC[v % 64]
		i = i + 3
	end
	local rest = n - i + 1
	if rest == 1 then
		local a = byte(s, i)
		out[#out + 1] = ENC[floor(a / 4)] .. ENC[(a % 4) * 16]
	elseif rest == 2 then
		local a, b = byte(s, i, i + 1)
		local v = a * 256 + b
		out[#out + 1] = ENC[floor(v / 1024)] .. ENC[floor(v / 16) % 64] .. ENC[(v % 16) * 4]
	end
	return concat(out)
end

-- b64decode(s) -> bytes | nil, err (codes `alphabet`, `body`, as decode steps 4)
function Codec.b64decode(s)
	if type(s) ~= "string" then
		return nil, fail("alphabet", "body is not a string")
	end
	local bad = find(s, "[^A-Za-z0-9_%-]")
	if bad then
		return nil, fail("alphabet", "character " .. format("%q", sub(s, bad, bad)) .. " at body position " .. bad ..
			" is not base64url")
	end
	local n = #s
	local rest = n % 4
	if rest == 1 then
		return nil, fail("body", "body length " .. n .. " is not a possible base64url length")
	end
	local out = {}
	local i = 1
	local full = n - rest
	while i <= full do
		local a, b, c, d = byte(s, i, i + 3)
		local v = DEC[a] * 262144 + DEC[b] * 4096 + DEC[c] * 64 + DEC[d]
		out[#out + 1] = char(floor(v / 65536), floor(v / 256) % 256, v % 256)
		i = i + 4
	end
	if rest == 2 then
		local a, b = DEC[byte(s, i)], DEC[byte(s, i + 1)]
		if b % 16 ~= 0 then
			return nil, fail("body", "nonzero unused bits in the last body character")
		end
		out[#out + 1] = char(a * 4 + floor(b / 16))
	elseif rest == 3 then
		local a, b, c = DEC[byte(s, i)], DEC[byte(s, i + 1)], DEC[byte(s, i + 2)]
		if c % 4 ~= 0 then
			return nil, fail("body", "nonzero unused bits in the last body character")
		end
		local v = a * 1024 + b * 16 + floor(c / 4)
		out[#out + 1] = char(floor(v / 256), v % 256)
	end
	return concat(out)
end

---------------------------------------------------------------------------------------------------
-- envelope

function Codec.encode(kind, payload)
	local schema = SCHEMA_OF[kind]
	if not schema then
		return nil, fail("kind", "unknown kind " .. tostring(kind) .. " (snap, ask, cards, prices)")
	end
	local ok, errors = Schema.validate(schema, payload)
	if not ok then
		return nil, fail("schema", errors[1].message, errors[1].path)
	end
	local json, err = Json.encode(payload)
	if not json then
		return nil, fail("json", err.code .. ": " .. err.message, err.path)
	end
	if #json > MAX_LEN then
		return nil, fail("too_large", "payload is " .. #json .. " bytes, the limit is " .. MAX_LEN)
	end
	return "AO1." .. kind .. "." .. #json .. "." .. hex8(Codec.crc32(json)) .. "." .. Codec.b64encode(json)
end

-- decode(text, expectedKind?) -> kind, payload | nil, err (codes and order of contract section 6)
function Codec.decode(text, expectedKind)
	if type(text) ~= "string" then
		return nil, fail("empty", "no text")
	end
	-- 1. whitespace anywhere
	text = gsub(text, "[ \t\r\n]", "")
	if text == "" then
		return nil, fail("empty", "the text is empty")
	end
	-- 2. magic and version
	if sub(text, 1, 2) ~= "AO" then
		return nil, fail("not_oracle", "this is not Azeroth Oracle text (it should start with AO1.)")
	end
	if sub(text, 1, 4) ~= "AO1." then
		local found = sub(text, 1, (find(text, ".", 1, true) or (#text + 1)) - 1)
		if #found > 12 then
			found = sub(found, 1, 12) .. "..."
		end
		return nil, fail("version", "format version " .. found .. " is not supported; this addon reads AO1")
	end
	-- 3. fields
	local fields = {}
	local pos = 1
	while true do
		local dot = find(text, ".", pos, true)
		if not dot then
			fields[#fields + 1] = sub(text, pos)
			break
		end
		fields[#fields + 1] = sub(text, pos, dot - 1)
		pos = dot + 1
		if #fields > 5 then
			break
		end
	end
	if #fields ~= 5 then
		return nil, fail("format", "expected AO1.<kind>.<len>.<crc>.<body>")
	end
	local kind, lenText, crcText, body = fields[2], fields[3], fields[4], fields[5]
	if not SCHEMA_OF[kind] then
		return nil, fail("kind", "unknown kind " .. format("%q", sub(kind, 1, 20)))
	end
	if expectedKind ~= nil and kind ~= expectedKind then
		return nil, fail("wrong_kind", "expected " .. tostring(expectedKind) .. " text, got " .. kind)
	end
	if not find(lenText, "^[1-9][0-9]*$") then
		return nil, fail("format", "length field is not a positive decimal number")
	end
	if not find(crcText, "^[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]$") then
		return nil, fail("format", "checksum field is not 8 lowercase hex digits")
	end
	if #lenText > 7 or tonumber(lenText) > MAX_LEN then
		return nil, fail("too_large", "payload length " .. lenText .. " is over the limit of " .. MAX_LEN)
	end
	local len = tonumber(lenText)
	-- 4. body
	local bytes, err = Codec.b64decode(body)
	if not bytes then
		return nil, err
	end
	-- 5. length
	if #bytes < len then
		return nil, fail("truncated", "the text was cut off: " .. #bytes .. " of " .. len .. " bytes")
	elseif #bytes ~= len then
		return nil, fail("length", "payload is " .. #bytes .. " bytes, the header says " .. len)
	end
	-- 6. checksum, JSON, schema
	if hex8(Codec.crc32(bytes)) ~= crcText then
		return nil, fail("crc", "checksum mismatch: the text was changed or damaged")
	end
	local payload, jerr = Json.decode(bytes)
	if payload == nil then
		return nil, fail("json", jerr.code .. ": " .. jerr.message)
	end
	local ok, errors = Schema.validate(SCHEMA_OF[kind], payload)
	if not ok then
		return nil, fail("schema", errors[1].message, errors[1].path)
	end
	return kind, payload
end
