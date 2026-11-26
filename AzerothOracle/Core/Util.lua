local _, ns = ...
ns.Util = ns.Util or {}
local Util = ns.Util

local floor, abs, format = math.floor, math.abs, string.format
local byte, sub, find, gsub = string.byte, string.sub, string.find, string.gsub

-- Money as "1g 02s 03c": leading zero units are left out, lower units are zero padded.
function Util.money(copper)
	copper = Util.round(tonumber(copper) or 0)
	local sign = ""
	if copper < 0 then
		sign = "-"
		copper = -copper
	end
	local g = floor(copper / 10000)
	local s = floor(copper / 100) % 100
	local c = copper % 100
	if g > 0 then
		return format("%s%dg %02ds %02dc", sign, g, s, c)
	elseif s > 0 then
		return format("%s%ds %02dc", sign, s, c)
	end
	if c == 0 then
		return "0c"
	end
	return format("%s%dc", sign, c)
end

function Util.round(x)
	return floor(x + 0.5)
end

function Util.fmt1(x)
	return format("%.1f", x)
end

-- Bytewise a < b. Lua's own < on strings goes through strcoll and depends on the locale.
function Util.bytesLess(a, b)
	if a == b then
		return false
	end
	local la, lb = #a, #b
	local n = la < lb and la or lb
	local i = 1
	-- Skip the common prefix in blocks first.
	while i + 15 <= n and sub(a, i, i + 15) == sub(b, i, i + 15) do
		i = i + 16
	end
	while i <= n do
		local x, y = byte(a, i), byte(b, i)
		if x ~= y then
			return x < y
		end
		i = i + 1
	end
	return la < lb
end

-- Keys of t: numbers ascending, then strings bytewise. Keys of any other type are left out.
function Util.sortedKeys(t)
	local nums, strs = {}, {}
	for k in pairs(t) do
		local kt = type(k)
		if kt == "number" then
			nums[#nums + 1] = k
		elseif kt == "string" then
			strs[#strs + 1] = k
		end
	end
	table.sort(nums)
	table.sort(strs, Util.bytesLess)
	for i = 1, #strs do
		nums[#nums + 1] = strs[i]
	end
	return nums
end

function Util.age(seconds)
	seconds = floor(tonumber(seconds) or 0)
	if seconds < 0 then
		seconds = 0
	end
	if seconds < 60 then
		return seconds .. "s"
	elseif seconds < 3600 then
		return floor(seconds / 60) .. "m"
	elseif seconds < 86400 then
		return floor(seconds / 3600) .. "h"
	end
	return floor(seconds / 86400) .. "d"
end

function Util.trim(s)
	return (gsub(gsub(s, "^%s+", ""), "%s+$", ""))
end

-- Plain (not pattern) split; empty fields are kept: split("a,,b", ",") -> {"a", "", "b"}.
function Util.split(s, sep)
	local out = {}
	if sep == nil or sep == "" then
		out[1] = s
		return out
	end
	local pos = 1
	while true do
		local a, b = find(s, sep, pos, true)
		if not a then
			out[#out + 1] = sub(s, pos)
			return out
		end
		out[#out + 1] = sub(s, pos, a - 1)
		pos = b + 1
	end
end

-- Deep copy. Metatables are shared, not copied, so Json object/array marks survive.
function Util.copy(t, seen)
	if type(t) ~= "table" then
		return t
	end
	seen = seen or {}
	if seen[t] then
		return seen[t]
	end
	local out = {}
	seen[t] = out
	for k, v in pairs(t) do
		out[Util.copy(k, seen)] = Util.copy(v, seen)
	end
	local mt = getmetatable(t)
	if mt then
		setmetatable(out, mt)
	end
	return out
end

-- UTF-8 helpers (rule 4.8 counts code points). Not in the 2.2 table; Json, Schema and Cards share them.

-- Length in bytes of the valid UTF-8 sequence starting at i, or nil.
local function seqLen(s, i)
	local c = byte(s, i)
	if c < 0x80 then
		return 1
	end
	local n, lo, hi
	if c >= 0xC2 and c <= 0xDF then
		n, lo, hi = 2, 0x80, 0xBF
	elseif c == 0xE0 then
		n, lo, hi = 3, 0xA0, 0xBF
	elseif (c >= 0xE1 and c <= 0xEC) or c == 0xEE or c == 0xEF then
		n, lo, hi = 3, 0x80, 0xBF
	elseif c == 0xED then
		n, lo, hi = 3, 0x80, 0x9F
	elseif c == 0xF0 then
		n, lo, hi = 4, 0x90, 0xBF
	elseif c >= 0xF1 and c <= 0xF3 then
		n, lo, hi = 4, 0x80, 0xBF
	elseif c == 0xF4 then
		n, lo, hi = 4, 0x80, 0x8F
	else
		return nil
	end
	local c2 = byte(s, i + 1)
	if not c2 or c2 < lo or c2 > hi then
		return nil
	end
	for j = i + 2, i + n - 1 do
		local cj = byte(s, j)
		if not cj or cj < 0x80 or cj > 0xBF then
			return nil
		end
	end
	return n
end

-- Number of code points of s, or nil when s is not valid UTF-8.
function Util.utf8Len(s)
	if type(s) ~= "string" then
		return nil
	end
	local i, n, count = 1, #s, 0
	while i <= n do
		local j = find(s, "[\128-\255]", i)
		if not j then
			return count + (n - i + 1)
		end
		count = count + (j - i)
		local l = seqLen(s, j)
		if not l then
			return nil
		end
		count = count + 1
		i = j + l
	end
	return count
end

function Util.utf8Valid(s)
	return Util.utf8Len(s) ~= nil
end

-- Replaces every byte that is not part of a valid UTF-8 sequence with U+FFFD.
function Util.utf8Sanitize(s)
	s = tostring(s)
	if Util.utf8Len(s) then
		return s
	end
	local out, i, n = {}, 1, #s
	while i <= n do
		local l = seqLen(s, i)
		if l then
			out[#out + 1] = sub(s, i, i + l - 1)
			i = i + l
		else
			out[#out + 1] = "\239\191\189"
			i = i + 1
		end
	end
	return table.concat(out)
end

-- First n code points of a valid UTF-8 string (never splits a sequence).
function Util.utf8Cut(s, n)
	if #s <= n then
		return s
	end
	local i, count, len = 1, 0, #s
	while i <= len do
		if count == n then
			return sub(s, 1, i - 1)
		end
		i = i + (seqLen(s, i) or 1)
		count = count + 1
	end
	return s
end

-- True when x is an integer as section 0 defines it (|x| < 2^53).
function Util.isInteger(x)
	return type(x) == "number" and x == floor(x) and abs(x) < 9007199254740992
end
