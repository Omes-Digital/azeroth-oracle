local _, ns = ...
ns.Cards = ns.Cards or {}
local Cards = ns.Cards
local Util = ns.Util
local Json = ns.Json
local Schema = ns.Schema

local gsub, find = string.gsub, string.find

local BUILTIN_SOURCE = { name = "Azeroth Oracle", note = "Built-in answer" }

function Cards.validate(card)
	return Schema.validate("card", card)
end

local function epoch(ctx)
	local now = type(ctx) == "table" and ctx.now
	if Util.isInteger(now) and now >= 0 then
		return now
	end
	return 0
end

-- Any value to a non-empty single-line string of at most max code points, or fallback.
local function clean(value, max, fallback)
	if value == nil then
		return fallback
	end
	local ok, s = pcall(tostring, value)
	if not ok or type(s) ~= "string" then
		return fallback
	end
	s = Util.utf8Sanitize(s)
	s = Util.trim((gsub(s, "[%z\1-\31\127]", " ")))
	s = Util.utf8Cut(s, max)
	if s == "" then
		return fallback
	end
	return s
end

function Cards.dataSource(ctx)
	local data = type(ctx) == "table" and ctx.data
	if type(data) ~= "table" or type(data.meta) ~= "table" then
		return nil
	end
	local src = { name = "Client tables (wago.tools)" }
	if type(data.meta.build) == "string" and Util.utf8Valid(data.meta.build) then
		src.build = data.meta.build
	end
	return src
end

function Cards.new(ctx, kind, title)
	return {
		v = 1,
		kind = kind,
		title = title,
		at = ctx.now,
		sections = Json.array({}),
		actions = Json.array({}),
		sources = Json.array({}),
		warnings = Json.array({}),
	}
end

local function builtin(ctx, kind, title, lines)
	local card = {
		v = 1,
		kind = kind,
		title = title,
		at = epoch(ctx),
		sections = Json.array({ { lines = Json.array(lines) } }),
		actions = Json.array({}),
		sources = Json.array({ { name = BUILTIN_SOURCE.name, note = BUILTIN_SOURCE.note } }),
		warnings = Json.array({}),
	}
	local ok, src = pcall(Cards.dataSource, ctx)
	if ok and src then
		card.sources[2] = src
	end
	return card
end

local MAX_REFS = 200
local MAX_ID = 2147483647

-- Records that the card text mentions the item or spell `name` (card field `refs`, contract 5.1). `name` is the exact
-- text the card shows for it. The first entry per (type, name) wins, only the first 200 are kept, and the array is
-- created on first use, so a card without refs has no field. Input the schema would reject is skipped. A quality
-- outside 0..7, or any quality on a spell, is dropped and the ref kept. Returns true when an entry was added.
function Cards.addRef(card, refType, id, name, quality)
	if refType ~= "item" and refType ~= "spell" then
		return false
	end
	if not Util.isInteger(id) or id < 1 or id > MAX_ID then
		return false
	end
	if type(name) ~= "string" or find(name, "[%z\1-\31\127]") then
		return false
	end
	local len = Util.utf8Len(name)
	if not len or len < 1 or len > 120 then
		return false
	end
	local refs = card.refs
	if refs and #refs >= MAX_REFS then
		return false
	end
	if refs then
		for i = 1, #refs do
			if refs[i].type == refType and refs[i].name == name then
				return false
			end
		end
	end
	local ref = { type = refType, id = id, name = name }
	if refType == "item" and Util.isInteger(quality) and quality >= 0 and quality <= 7 then
		ref.quality = quality
	end
	if not refs then
		refs = Json.array({})
		card.refs = refs
	end
	refs[#refs + 1] = ref
	return true
end

-- A card of kind `missing`: what is missing and how to get it. Always valid, also without ctx.data.
function Cards.missing(ctx, title, what, how)
	local lines = {}
	lines[#lines + 1] = clean(what, 400, nil)
	lines[#lines + 1] = clean(how, 400, nil)
	if #lines == 0 then
		lines[1] = "Some information is missing."
	end
	return builtin(ctx, "missing", clean(title, 120, "Missing information"), lines)
end

-- A card of kind `error`; the message is cut to 400 chars. Always valid, also without ctx.data.
function Cards.fail(ctx, message)
	return builtin(ctx, "error", "Azeroth Oracle could not answer", { clean(message, 400, "Unknown error.") })
end
