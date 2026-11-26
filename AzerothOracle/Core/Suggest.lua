local _, ns = ...
ns.Suggest = ns.Suggest or {}
local Suggest = ns.Suggest

-- Suggestions while the player types a question, and "Did you mean" for a slip (contract 9.8). Pure: no client
-- function, no global. Two sorted lists are built once per data load (Suggest.index): the phrases the window
-- hands in, and the names of the baked items. A keystroke is a binary search and at most six rows
-- (Suggest.match); a slip is an edit distance against at most LOOK candidates of the same first letter
-- (Suggest.near). tests/lua/core/suggest_spec.lua measures both with the full baked data.

local lower, sub, byte, find = string.lower, string.sub, string.byte, string.find
local min, floor = math.min, math.floor
local sort = table.sort

Suggest.MAX = 6 -- rows offered for what was typed
Suggest.NEAR = 3 -- rows of "Did you mean"
Suggest.FAR = 2 -- letters a slip may be off
local LOOK = 400 -- candidates a slip is held against
local MIN_NAME = 2 -- letters of a name before it is completed
local MIN_NEAR = 4 -- letters before a slip is guessed

-- What a name is completed behind. Each is the start of a question the built-in parser answers.
Suggest.LEADS = { "where can I find ", "how much is ", "how do I make " }

local function sorted(texts)
	local list = {}
	for _, text in ipairs(texts) do
		if type(text) == "string" and text ~= "" and #text <= 120 then
			list[#list + 1] = { key = lower(text), text = text }
		end
	end
	sort(list, function(a, b)
		if a.key ~= b.key then
			return a.key < b.key
		end
		return a.text < b.text
	end)
	list.n = #list
	return list
end

-- index(data, phrases) -> { phrases = list, names = list }; a list is sorted by its lower-case key.
function Suggest.index(data, phrases)
	local names, seen = {}, {}
	for _, key in ipairs({ "items", "gear" }) do
		local records = type(data) == "table" and type(data[key]) == "table" and data[key] or {}
		for _, record in pairs(records) do
			local name = type(record) == "table" and record.n
			if type(name) == "string" and not seen[name] then
				seen[name] = true
				names[#names + 1] = name
			end
		end
	end
	return { phrases = sorted(type(phrases) == "table" and phrases or {}), names = sorted(names) }
end

-- The first place in `list` whose key is not below `prefix`.
local function lowerBound(list, prefix)
	local lo, hi = 1, list.n + 1
	while lo < hi do
		local mid = floor((lo + hi) / 2)
		if list[mid].key < prefix then
			lo = mid + 1
		else
			hi = mid
		end
	end
	return lo
end

local function startsWith(s, prefix)
	return sub(s, 1, #prefix) == prefix
end

local function ltrim(s)
	return (string.gsub(s, "^%s+", ""))
end

-- The lead `typed` starts with and what follows it, or nil.
local function leadOf(typed)
	for _, lead in ipairs(Suggest.LEADS) do
		local l = lower(lead)
		if startsWith(typed, l) then
			return lead, sub(typed, #l + 1)
		end
	end
	return nil
end

-- match(index, text) -> at most Suggest.MAX rows { text = the whole question }, phrases first.
function Suggest.match(index, text)
	local out = {}
	if type(index) ~= "table" or type(text) ~= "string" then
		return out
	end
	local typed = lower(ltrim(text))
	if typed == "" then
		return out
	end
	local list = index.phrases
	local i = lowerBound(list, typed)
	while i <= list.n and #out < Suggest.MAX and startsWith(list[i].key, typed) do
		if list[i].key ~= typed then
			out[#out + 1] = { text = list[i].text }
		end
		i = i + 1
	end
	local lead, rest = leadOf(typed)
	if lead and #rest >= MIN_NAME then
		list = index.names
		i = lowerBound(list, rest)
		while i <= list.n and #out < Suggest.MAX and startsWith(list[i].key, rest) do
			if list[i].key ~= rest then
				out[#out + 1] = { text = lead .. list[i].text }
			end
			i = i + 1
		end
	end
	return out
end

-- distance(a, b, limit) -> the edit distance of two strings, or nil when it is above `limit`. One row of the
-- table at a time, and it stops as soon as a whole row is past the limit.
function Suggest.distance(a, b, limit)
	local la, lb = #a, #b
	if la - lb > limit or lb - la > limit then
		return nil
	end
	local row = {}
	for j = 0, lb do
		row[j] = j
	end
	for i = 1, la do
		local previous, best = row[0], i
		row[0] = i
		local ca = byte(a, i)
		for j = 1, lb do
			local cost = ca == byte(b, j) and 0 or 1
			local value = min(row[j] + 1, row[j - 1] + 1, previous + cost)
			previous = row[j]
			row[j] = value
			if value < best then
				best = value
			end
		end
		if best > limit then
			return nil
		end
	end
	return row[lb] <= limit and row[lb] or nil
end

-- The rows of `list` closest to `word`: at most LOOK candidates that share its first letter are held against it.
local function nearest(list, word, make, out)
	local first = sub(word, 1, 1)
	local i = lowerBound(list, first)
	local looked, found = 0, {}
	while i <= list.n and looked < LOOK and startsWith(list[i].key, first) do
		local key = list[i].key
		if #key - #word <= Suggest.FAR and #word - #key <= Suggest.FAR then
			looked = looked + 1
			local d = Suggest.distance(word, key, Suggest.FAR)
			if d and d > 0 then
				found[#found + 1] = { d = d, text = list[i].text }
			end
		end
		i = i + 1
	end
	sort(found, function(x, y)
		if x.d ~= y.d then
			return x.d < y.d
		end
		return x.text < y.text
	end)
	for _, f in ipairs(found) do
		if #out < Suggest.NEAR then
			out[#out + 1] = { text = make(f.text) }
		end
	end
end

-- near(index, text) -> at most Suggest.NEAR rows for a text nothing starts with: a phrase, or a name behind a
-- lead, within Suggest.FAR letters of it.
function Suggest.near(index, text)
	local out = {}
	if type(index) ~= "table" or type(text) ~= "string" then
		return out
	end
	local typed = lower(ltrim(text))
	local lead, rest = leadOf(typed)
	if lead then
		if #rest >= MIN_NEAR and not find(rest, "^%s") then
			nearest(index.names, rest, function(name)
				return lead .. name
			end, out)
		end
	elseif #typed >= MIN_NEAR then
		nearest(index.phrases, typed, function(phrase)
			return phrase
		end, out)
	end
	return out
end

-- nearNames(index, text) -> at most Suggest.NEAR rows of names within Suggest.FAR letters of `text`, for a lookup
-- that found no name. Bounded as near is.
function Suggest.nearNames(index, text)
	local out = {}
	if type(index) ~= "table" or type(text) ~= "string" then
		return out
	end
	local typed = lower(ltrim(text))
	if #typed >= MIN_NEAR then
		nearest(index.names, typed, function(name)
			return name
		end, out)
	end
	return out
end
