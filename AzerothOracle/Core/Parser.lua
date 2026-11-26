local _, ns = ...
ns.Parser = ns.Parser or {}
local Parser = ns.Parser
local Util = ns.Util
local Json = ns.Json

-- Offline parser (contract section 10): parse(text, data?) -> {tool, args} | {unknown = true}.
-- Readings of section 10 made here (listed in the unit B report):
-- * normalising removes commas, so rule 2 splits its items on a second normalisation that keeps `,`;
-- * "after an optional <words>" removes any run of those words, not only one;
-- * every lookup rule (8 and 10 too) gives unknown when the query is empty;
-- * when several trigger, profession, slot or role words occur, the first in the text wins
--   (the longer one at the same position).

local floor = math.floor
local lower, gsub, find, sub, match, gmatch = string.lower, string.gsub, string.find, string.sub, string.match,
	string.gmatch

local function normalise(text, keepComma)
	local s = lower(text)
	if keepComma then
		s = gsub(s, "[^a-z0-9%-' ,]", " ")
		s = gsub(s, ",", " , ")
	else
		s = gsub(s, "[^a-z0-9%-' ]", " ")
	end
	s = gsub(s, " +", " ")
	return Util.trim(s)
end

-- Whole-word helpers on a normalised string.
local function startsWith(s, phrase)
	return s == phrase or sub(s, 1, #phrase + 1) == phrase .. " "
end

-- Position of phrase as whole words, or nil.
local function wordFind(s, phrase, from)
	local padded = " " .. s .. " "
	local a = find(padded, " " .. phrase .. " ", from or 1, true)
	if not a then
		return nil
	end
	return a, a + #phrase - 1 -- positions in s (padded index a = space before the phrase)
end

local function contains(s, phrase)
	return wordFind(s, phrase) ~= nil
end

local function containsAny(s, list)
	for _, p in ipairs(list) do
		if contains(s, p) then
			return true
		end
	end
	return false
end

local function startsAny(s, list)
	for _, p in ipairs(list) do
		if startsWith(s, p) then
			return p
		end
	end
	return nil
end

-- Earliest whole-word occurrence among list (longer phrase wins a tie): phrase, startPos, endPos.
local function firstOf(s, list, from)
	local best, bs, be
	for _, p in ipairs(list) do
		local a, b = wordFind(s, p, from)
		if a and (not bs or a < bs or (a == bs and #p > #best)) then
			best, bs, be = p, a, b
		end
	end
	return best, bs, be
end

local function restAfter(s, prefix)
	return Util.trim(sub(s, #prefix + 1))
end

local function stripLeading(s, words)
	local changed = true
	while changed do
		changed = false
		for _, w in ipairs(words) do
			if startsWith(s, w) then
				s = restAfter(s, w)
				changed = true
			end
		end
	end
	return s
end

local function result(tool, args)
	return { tool = tool, args = Json.object(args or {}) }
end

local function unknown()
	return { unknown = true }
end

---------------------------------------------------------------------------------------------------
-- word lists

local PRICE_STARTS = { "price of", "price for", "how much", "cost of" }
local PRICE_SKIP = { "is", "are", "does", "do", "a", "an", "the" }
local PRICE_TAIL = { "cost" }
-- rule 2a: listing advice. The starts take items as rule 2 does.
local SELL_STARTS = { "what should i sell", "what can i sell", "how much should i sell", "what should i list",
	"how much should i list", "sell price", "price my" }
-- The bags scope of the advice: what is worth selling of what the character carries. BAG_WORTH, and the word
-- `sell` with one of BAG_FROM after it, mean it when the text names no item beside them; with an item they ask
-- for listing advice for that item. BAG_STARTS mean it when nothing but bag words follows.
local BAG_WORTH = "worth selling"
local BAG_FROM = { "from my bags", "from my bag" }
local BAG_STARTS = { "what should i sell", "what can i sell" }
-- What may stand beside a bag word without being an item: where the items are, where they would go and what
-- for (BAG_PHRASES, taken out wherever they stand), and the words of a question around a name (BAG_FILL, taken off
-- both ends of what is left).
local BAG_PHRASES = { "in my bags", "in my bag", "from my bags", "from my bag", "in my inventory", "in my bank",
	"in the bank", "to a vendor", "to the vendor", "to vendors", "at a vendor", "at the vendor", "on the ah",
	"at the ah", "in the ah", "on the auction house", "at the auction house", "in the auction house", "for gold",
	"for money", "right now" }
local BAG_FILL = { "what", "what's", "whats", "which", "is", "are", "it", "there", "anything", "something", "any",
	"my", "the", "a", "an", "how", "much", "price", "of", "for", "i", "have", "do", "does", "here", "now", "today",
	"this", "that", "these", "those", "be", "would", "should", "can", "could", "still", "even", "really", "not",
	"and", "or", "to", "on", "at", "in", "from", "items", "item", "stuff", "things", "loot", "junk", "quest",
	"reward", "rewards", "guide", "please" }
local SELL_SKIP = { "my", "of", "for", "a", "an", "the" }
local SELL_TAIL = { "for", "at" }
-- Words at the end of a question that name no item (C3): they go, with BAG_PHRASES wherever they stand, before the
-- trailing word of a rule's tail ("what can i sell copper bar for on the ah"), and before the strong start below
-- looks for its "for".
local TRAIL_FILL = { "please", "now", "today" }
-- The strong triggers of 2a: a text that holds one is about a listing whatever other word it holds. The two
-- starts always are; the three of SELL_FOR_STARTS are when the text ends in "for" ("what should i sell my old
-- gear for"); the words are when no word of rule 9, 11, 12 or 13 comes before them.
local SELL_STRONG_STARTS = { "sell price", "price my" }
local SELL_FOR_STARTS = { "what should i sell", "how much should i sell", "what should i list",
	"how much should i list" }
-- ("undercutting" alone is no trigger, "undercutting me" is.)
local SELL_STRONG_WORDS = { "my auctions", "undercut", "undercutting me" }
-- Strong too, before the what-next words they hold: "what should i do with my auctions" is about the listings.
local SELL_DO = { "do with my auctions", "do with my listings" }
-- What the bags are worth: the bags card, whatever stands before ("how much are my bags worth").
local BAG_VALUE = { "my bags worth", "my bag worth", "my inventory worth" }
local LISTINGS_GAP = 2 -- words that may stand between "my" and "listings"
local CHAIN_TRIGGERS = { "prequest", "pre-quest", "pre quest", "prereq", "prerequisite", "quest chain", "questline",
	"quest line", "unlock", "unlocks", "attunement" }
local CHAIN_DELIMS = { "for", "of", "to", "unlock", "unlocks" }
local RECIPE_STARTS = { "how do i make", "how do you make", "how can i make", "how to make", "how do i craft",
	"how to craft", "recipe for", "where do i get the recipe for", "where is the recipe for" }
local ARTICLES = { "a", "an", "some", "the" }
local GIVER_STARTS = { "who gives", "who starts", "quest giver for", "where do i pick up" }
local SPELL_STARTS = { "when do i get", "when do i learn", "when can i learn", "what level do i get",
	"what level do i learn", "at what level do i get", "at what level do i learn" }
local NPC_STARTS = { "where is", "where's", "wheres", "who is", "find npc" }
local FIND_STARTS = { "where can i find", "where can i get", "where can i buy", "where do i get", "where do i find",
	"where to find", "where to get", "where to buy", "how do i get" }
local TRAIN_WORDS = { "train", "trainer", "training", "learn", "new spells", "which spells", "what spells" }
local LOOKUP_STARTS = { "look up", "lookup", "what is", "what's", "whats", "tell me about", "info on" }
local LOOKUP_KINDS = { "recipe", "item", "quest", "npc", "spell" }
local GEAR_WORDS = { "upgrade", "upgrades", "gear", "bis" }
local NEXT_WORDS = { "what next", "what's next", "whats next", "what now", "do next", "what should i do", "what to do",
	"where should i go", "which quests" }
-- rule 1a: the guide check. "rested xp" is also the rest bonus, so written apart it means the addon only next to
-- the word "guide"; without it only rules 9 and 11 to 13 apply (rule 1b), since the rest bonus has no tool.
local GUIDE_WORDS = { "guide check", "check my guide", "check the guide", "check guide", "check my rxp",
	"restedxp", "rxp" }
local RESTED_XP_WORDS = { "rested xp", "rested-xp" }
local GUIDE_WORD = { "guide" }
-- rule 1c: what to craft to sell. The words mean it wherever they stand. The start means it when `sell` follows,
-- and "most profitable" when a craft word follows, so "what should i craft to level tailoring" stays a profession
-- plan and "most profitable class" stays unknown. `gold` after the start is not enough: gold is also a bar and an
-- ore. A text about leveling (LEVEL_WORDS or a skill range) is a profession plan, whatever else it says.
local CRAFT_WORDS = { "craft to sell", "craft for profit", "craft for gold", "craft for selling", "crafting profit",
	"crafting profits", "profitable recipe", "profitable recipes", "profitable craft", "profitable crafts",
	"crafts are profitable", "sell or craft", "sell and craft" }
-- Craft words that begin inside a start phrase of 2a ("what should i sell or craft"): the start does not take them.
local CRAFT_IN_START = { ["sell or craft"] = true, ["sell and craft"] = true }
local CRAFT_START = "what should i craft"
local CRAFT_AFTER = { "sell" }
local CRAFT_MOST = "most profitable"
local CRAFT_MOST_AFTER = { "craft", "crafts", "recipe", "recipes" }
local LEVEL_WORDS = { "level", "leveling", "levelling", "skill up" }
-- The start phrases of the rules that take the rest of the text as a name (2a, 2, 4 to 8 and 10).
local NAME_STARTS = { SELL_STARTS, PRICE_STARTS, RECIPE_STARTS, GIVER_STARTS, SPELL_STARTS, NPC_STARTS, FIND_STARTS,
	LOOKUP_STARTS }
local SNAPSHOT_WORDS = { "snapshot", "my character", "show me", "who am i" }
-- Whole questions the snapshot answers (rule 1d); after one only words of fillerOut may follow.
local SNAPSHOT_ASKS = { "how much gold do i have", "how much money do i have", "what's in my bags", "whats in my bags",
	"what is in my bags", "what do i have in my bags" }

local PROFESSION_ALIASES = {
	bs = "Blacksmithing",
	lw = "Leatherworking",
	tailor = "Tailoring",
	engi = "Engineering",
	eng = "Engineering",
	alch = "Alchemy",
	ench = "Enchanting",
	fa = "First Aid",
	cook = "Cooking",
}

local SLOT_GROUPS = {
	{ "head", "helm", "helmet" },
	{ "neck", "amulet", "necklace" },
	{ "shoulder", "shoulders" },
	{ "back", "cloak", "cape" },
	{ "chest", "robe" },
	{ "wrist", "wrists", "bracer", "bracers" },
	{ "hands", "gloves", "gauntlets" },
	{ "waist", "belt" },
	{ "legs", "pants", "leggings" },
	{ "feet", "boots" },
	{ "finger", "ring", "rings" },
	{ "trinket" },
	{ "mainhand", "weapon" },
	{ "offhand", "shield" },
	{ "ranged", "bow", "gun", "wand" },
}
local ROLE_GROUPS = {
	{ "tank", "tanking" },
	{ "healer", "heal", "healing" },
	{ "melee", "dps" },
	{ "ranged", "hunter", "ranged-dps" },
	{ "caster", "spell" },
}

-- word -> canonical, plus the word list, from groups whose first word is the canonical value
local function groupIndex(groups)
	local map, words = {}, {}
	for _, g in ipairs(groups) do
		for _, w in ipairs(g) do
			map[w] = g[1]
			words[#words + 1] = w
		end
	end
	return map, words
end
local SLOT_OF, SLOT_WORDS = groupIndex(SLOT_GROUPS)
local ROLE_OF, ROLE_WORDS = groupIndex(ROLE_GROUPS)

---------------------------------------------------------------------------------------------------
-- rule predicates used out of order (rules 6 to 10 defer to 11, 12 and 13)

local function professionWords(data)
	local map, words = {}, {}
	local profs = type(data) == "table" and data.professions
	if type(profs) == "table" then
		for _, k in ipairs(Util.sortedKeys(profs)) do
			local p = profs[k]
			if type(p) == "table" and type(p.name) == "string" and p.name ~= "" then
				local w = normalise(p.name)
				if w ~= "" and not map[w] then
					map[w] = p.name
					words[#words + 1] = w
				end
			end
		end
	end
	for _, alias in ipairs(Util.sortedKeys(PROFESSION_ALIASES)) do
		if not map[alias] then
			map[alias] = PROFESSION_ALIASES[alias]
			words[#words + 1] = alias
		end
	end
	return map, words
end

local function matchProfession(s, data)
	local map, words = professionWords(data)
	local w = firstOf(s, words)
	if w then
		return map[w]
	end
	return nil
end

-- Words of rules 9 and 11 inside an item name (C8): "fishing pole", "skinning knife". From the baked item names
-- (`data.items[id].n`), each profession or training word with the word after it in that name is a phrase; a
-- phrase found in the text is part of a name, and its first word is not the word of the rule. Built once per items
-- table (weak) over every name in id order: one normalise and one pass over its words a name, about 9,000 names
-- for the baked data. At most Parser.ITEM_WORD_LIMIT phrases are kept; a word after which no name goes on, or a
-- small word ("mining for dummies"), makes none.
Parser.ITEM_WORD_LIMIT = 2000
local NOT_NAME_WORDS = { ["for"] = true, ["of"] = true, ["the"] = true, ["and"] = true, ["to"] = true,
	["with"] = true, ["a"] = true, ["an"] = true, ["in"] = true, ["on"] = true, ["-"] = true }
local wordIndexCache = setmetatable({}, { __mode = "k" })

function Parser.itemWordIndex(data)
	local items = type(data) == "table" and data.items
	if type(items) ~= "table" then
		return nil
	end
	local hit = wordIndexCache[items]
	if hit then
		return hit
	end
	local keys = {}
	local _, professions = professionWords(data)
	for _, list in ipairs({ professions, TRAIN_WORDS }) do
		for _, w in ipairs(list) do
			keys[w] = true
		end
	end
	local phrases, count = {}, 0
	local ids = {}
	for id in pairs(items) do
		if type(id) == "number" then
			ids[#ids + 1] = id
		end
	end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local item = items[id]
		local name = type(item) == "table" and item.n
		if type(name) == "string" then
			local words = {}
			for w in gmatch(normalise(name), "%S+") do
				words[#words + 1] = w
			end
			for i = 1, #words - 1 do
				local key, after = words[i], words[i + 1]
				if not keys[key] and words[i + 2] and keys[key .. " " .. after] then
					key, after = key .. " " .. after, words[i + 2]
				end
				if keys[key] and not NOT_NAME_WORDS[after] then
					local phrase = key .. " " .. after
					if not phrases[phrase] and count < Parser.ITEM_WORD_LIMIT then
						phrases[phrase] = true
						count = count + 1
					end
				end
			end
		end
	end
	hit = { phrases = phrases, count = count }
	wordIndexCache[items] = hit
	return hit
end

-- The text with each profession or training word that is part of an item name (Parser.itemWordIndex) blanked out,
-- letter for letter, so positions stay. Without data, or without such a phrase, the text as it is.
local function maskItemWords(s, data)
	local index = Parser.itemWordIndex(data)
	if not index or index.count == 0 then
		return s
	end
	local words = {}
	for w in gmatch(s, "%S+") do
		words[#words + 1] = w
	end
	local changed = false
	for i = 1, #words - 1 do
		if index.phrases[words[i] .. " " .. words[i + 1]] then
			words[i] = string.rep("_", #words[i])
			changed = true
		elseif words[i + 2] and index.phrases[words[i] .. " " .. words[i + 1] .. " " .. words[i + 2]] then
			words[i] = string.rep("_", #words[i])
			words[i + 1] = string.rep("_", #words[i + 1])
			changed = true
		end
	end
	return changed and table.concat(words, " ") or s
end

local function isGear(s)
	return containsAny(s, GEAR_WORDS)
end

-- Where "my ... listings" starts (at most LISTINGS_GAP words between the two), or nil.
local function myListings(s)
	local words, starts = {}, {}
	for at, w in gmatch(s, "()(%S+)") do
		words[#words + 1], starts[#starts + 1] = w, at
	end
	for i, w in ipairs(words) do
		if w == "my" then
			for j = i + 1, math.min(i + 1 + LISTINGS_GAP, #words) do
				if words[j] == "listings" then
					return starts[i]
				end
			end
		end
	end
	return nil
end

-- 2a, strong: where the first word that means the player's own auctions starts, when no word of rule 9
-- (training), 11 (a profession), 12 (gear) or 13 (what next) comes before it; else nil. The first in the text
-- wins: "undercut my first aid bandages" is about a listing, "blacksmithing 1 to 300 undercut" is a plan.
local function ownAuctionWords(s, data)
	local _, at = firstOf(s, SELL_STRONG_WORDS)
	local listings = myListings(s)
	if listings and (not at or listings < at) then
		at = listings
	end
	if not at then
		return nil
	end
	local _, professions = professionWords(data)
	for _, list in ipairs({ professions, GEAR_WORDS, NEXT_WORDS, TRAIN_WORDS }) do
		local _, other = firstOf(s, list)
		if other and other < at then
			return nil
		end
	end
	return at
end

local function isNext(s)
	return containsAny(s, NEXT_WORDS)
end

-- Where the first craft-to-sell phrase of rule 1c begins, or nil.
local function craftPhrase(s)
	local phrase, at = firstOf(s, CRAFT_WORDS)
	local function follows(start, after)
		local a, e = wordFind(s, start)
		if a and firstOf(s, after, e + 1) and (not at or a < at) then
			phrase, at = start, a
		end
	end
	follows(CRAFT_START, CRAFT_AFTER)
	follows(CRAFT_MOST, CRAFT_MOST_AFTER)
	return at, phrase
end

-- True when a word of the list begins before position `at`.
local function beginsBefore(s, list, at)
	local _, a = firstOf(s, list)
	return a ~= nil and a < at
end

-- A skill range, as rule 11 reads one: "150-225", "from 100", "to 300".
local function hasRange(s)
	local padded = " " .. s .. " "
	return find(s, "%d+ ?%- ?%d+") ~= nil or find(padded, " from %d+ ") ~= nil or find(padded, " to %d+ ") ~= nil
end

-- Rule 1c. It gives way to a text about leveling, and to a question another rule owns: one where a gear, training
-- or what-next word, or the start phrase of a rule that takes a name from the text, begins before the craft phrase.
local function isCraftToSell(s)
	local at, phrase = craftPhrase(s)
	if not at or containsAny(s, LEVEL_WORDS) or hasRange(s) then
		return false
	end
	if beginsBefore(s, GEAR_WORDS, at) or beginsBefore(s, TRAIN_WORDS, at) or beginsBefore(s, NEXT_WORDS, at) then
		return false
	end
	if at > 1 and not CRAFT_IN_START[phrase] then
		for _, starts in ipairs(NAME_STARTS) do
			if startsAny(s, starts) then
				return false
			end
		end
	end
	return true
end

---------------------------------------------------------------------------------------------------
-- rules

local function lookup(query, kind)
	query = Util.trim(query or "")
	-- lookup.query takes 1..80 code points (3.3); a longer question is for the Ask card.
	if query == "" or Util.utf8Len(query) > 80 then
		return unknown()
	end
	local args = { query = query }
	if kind then
		args.kind = kind
	end
	return result("lookup", args)
end

-- `s` padded with spaces and without BAG_PHRASES wherever they stand, a phrase that follows itself too.
local function dropBagPhrases(s)
	local padded, before = " " .. s .. " ", nil
	while padded ~= before do
		before = padded
		for _, phrase in ipairs(BAG_PHRASES) do
			padded = gsub(padded, " " .. gsub(phrase, "%p", "%%%0") .. " ", " ")
		end
	end
	return padded
end

-- The words of `s` without BAG_PHRASES wherever they stand and without TRAIL_FILL words and trailing commas at
-- the end: the words around a name that name nothing (C3).
local function fillerOut(s)
	local padded = dropBagPhrases(s)
	local words = {}
	for w in gmatch(padded, "%S+") do
		words[#words + 1] = w
	end
	local trail = {}
	for _, w in ipairs(TRAIL_FILL) do
		trail[w] = true
	end
	while words[#words] == "," or trail[words[#words]] do
		words[#words] = nil
	end
	return words
end

-- The items after `prefix`: leading `skip` words go, the words of fillerOut go, then one trailing word of `tail`,
-- and the rest splits on "and" and ",".
local function itemList(raw, s, prefix, skip, tail)
	-- Normalising drops commas; a second pass keeps them as their own word so items can split on them.
	local withCommas = normalise(raw, true)
	if not startsWith(withCommas, prefix) then
		withCommas = s
	end
	local rest = stripLeading(restAfter(withCommas, prefix), skip)
	local words = fillerOut(rest)
	for _, t in ipairs(tail) do
		if words[#words] == t then
			words[#words] = nil
			break
		end
	end
	local items, current = Json.array({}), {}
	local function flush()
		if #current > 0 then
			items[#items + 1] = table.concat(current, " ")
		end
		current = {}
	end
	for _, w in ipairs(words) do
		if w == "and" or w == "," then
			flush()
		else
			current[#current + 1] = w
		end
	end
	flush()
	return items
end

local function priceRule(raw, s, prefix)
	local items = itemList(raw, s, prefix, PRICE_SKIP, PRICE_TAIL)
	-- price_check.items takes 1..20 (3.3).
	if #items == 0 or #items > 20 then
		return unknown()
	end
	return result("price_check", { items = items })
end

-- The items a piece of a text with a bag word names: BAG_PHRASES go wherever they stand, BAG_FILL words go from
-- both ends, and what is left splits on the word "and". Empty when it names none. The parser knows no item
-- names (the data may not be loaded when a text is parsed): every other word counts as one.
local function namedBeside(part)
	local padded = dropBagPhrases(part)
	local fill, words = {}, {}
	for _, w in ipairs(BAG_FILL) do
		fill[w] = true
	end
	for w in gmatch(padded, "%S+") do
		words[#words + 1] = w
	end
	local first, last = 1, #words
	while first <= last and fill[words[first]] do
		first = first + 1
	end
	while last >= first and fill[words[last]] do
		last = last - 1
	end
	local items, current = Json.array({}), {}
	for i = first, last + 1 do
		local w = words[i]
		if i > last or w == "and" then
			if #current > 0 then
				items[#items + 1] = table.concat(current, " ")
			end
			current = {}
		else
			current[#current + 1] = w
		end
	end
	return items
end

-- 2a, the bag words: the items a text with a bag word names (an empty list: none, the bags scope), or nil for a
-- text without one. With BAG_WORTH the item stands before the phrase ("is copper bar worth selling") or, when
-- nothing is named there, after it ("is it worth selling linen cloth"); with BAG_FROM between `sell` and it.
local function bagItems(s)
	local a, e = wordFind(s, BAG_WORTH)
	if a then
		local items = namedBeside(sub(s, 1, a - 1))
		if #items == 0 then
			items = namedBeside(sub(s, e + 1))
		end
		return items
	end
	local _, sellEnd = wordFind(s, "sell")
	if sellEnd then
		local _, from = firstOf(s, BAG_FROM, sellEnd + 1)
		if from then
			return namedBeside(sub(s, sellEnd + 1, from - 1))
		end
	end
	return nil
end

-- 2a. Without a start phrase, or with nothing after it, the advice is about the player's own auctions; after one
-- of BAG_STARTS it is about the bags, also when nothing but bag words follows ("what can i sell for gold").
local function sellRule(raw, s, prefix)
	if not prefix then
		return result("sell_advice")
	end
	for _, start in ipairs(BAG_STARTS) do
		if start == prefix and #namedBeside(restAfter(s, prefix)) == 0 then
			return result("sell_advice", { scope = "bags" })
		end
	end
	local items = itemList(raw, s, prefix, SELL_SKIP, SELL_TAIL)
	-- sell_advice.items takes 1..20 (3.3).
	if #items > 20 then
		return unknown()
	end
	if #items == 0 then
		for _, start in ipairs(BAG_STARTS) do
			if start == prefix then
				return result("sell_advice", { scope = "bags" })
			end
		end
		return result("sell_advice")
	end
	return result("sell_advice", { items = items })
end

local function chainRule(s)
	local trigger, _, e = firstOf(s, CHAIN_TRIGGERS)
	local after = Util.trim(sub(s, e + 1))
	local query
	if trigger == "unlock" or trigger == "unlocks" then
		query = after
	else
		local _, _, de = firstOf(s, CHAIN_DELIMS, e + 1)
		if de then
			query = Util.trim(sub(s, de + 1))
		else
			query = after
		end
	end
	query = stripLeading(query, { "quest" })
	return lookup(query, "quest")
end

-- A skill number the profession_plan bounds accept (3.3: from 1..349, target 2..350), else nil: an out of range
-- number is left out, so "blacksmithing 300-375" still asks for a plan from 300.
local function skillIn(text, lo, hi)
	local n = text and tonumber(text)
	if n and n >= lo and n <= hi and n == floor(n) then
		return n
	end
	return nil
end

local function professionRule(s, profession)
	local args = { profession = profession }
	local a, b = match(s, "(%d+) ?%- ?(%d+)")
	local from, target
	if a then
		from, target = a, b
	else
		local padded = " " .. s .. " "
		local f = match(padded, " from (%d+) ")
		local t = match(padded, " to (%d+) ")
		if f or t then
			from, target = f, t
		else
			local numbers = {}
			for n in gmatch(s, "%d+") do
				numbers[#numbers + 1] = n
			end
			if #numbers == 1 then
				target = numbers[1]
			end
		end
	end
	args.from = skillIn(from, 1, 349)
	args.target = skillIn(target, 2, 350)
	return result("profession_plan", args)
end

local function gearRule(s)
	local args = {}
	local slotWord = firstOf(s, SLOT_WORDS)
	if slotWord then
		args.slot = SLOT_OF[slotWord]
	end
	local roleWord = firstOf(s, ROLE_WORDS)
	if roleWord then
		args.role = ROLE_OF[roleWord]
	end
	return result("gear_upgrade", args)
end

-- An item link reads as its name (C4): "|cff1eff00|Hitem:2840::::|h[Copper Bar]|h|r" -> "Copper Bar". Here, so
-- the game and the helper read a pasted link the same.
local function unlink(text)
	text = gsub(text, "|H[^|]*|h%[([^%]]*)%]|h", "%1")
	text = gsub(text, "|c%x%x%x%x%x%x%x%x", "")
	text = gsub(text, "|cn[^:|]*:", "")
	text = gsub(text, "|r", "")
	return text
end

function Parser.parse(text, data)
	if type(text) ~= "string" then
		return unknown()
	end
	text = unlink(text)
	local s = normalise(text)
	-- 1
	if s == "" then
		return unknown()
	end
	-- 1a
	if containsAny(s, GUIDE_WORDS) then
		return result("guide_check")
	end
	-- 1b
	-- "rested xp" is also the rest bonus, which is no item, quest or creature: without the word "guide" the rules
	-- that take the rest of the text as a name (2a to 8, 10) are passed over. The rules for training, a profession,
	-- gear and what to do next (9, 11 to 13) apply, and so does the snapshot (14), which holds the rest bonus
	-- (the part `xp`, 5.2): "show me my rested xp" opens the snapshot card.
	local rested = containsAny(s, RESTED_XP_WORDS)
	if rested and containsAny(s, GUIDE_WORD) then
		return result("guide_check")
	end
	-- the text with the profession and training words that are part of an item name blanked out (C8): what rules
	-- 9 and 11 read, and what keeps 2a from a word of theirs
	local named = maskItemWords(s, data)
	local profession = matchProfession(named, data)
	local training = containsAny(named, TRAIN_WORDS)
	local gear = isGear(s)
	local nextWords = isNext(s)
	-- 1c (before 2a and 11: it has the words "sell" and a profession's name in it). It takes no name from the
	-- text, so "rested xp" does not pass it over.
	if isCraftToSell(s) then
		return result("craft_profit", { profession = profession })
	end
	local p
	-- 2a (before 2, so that "how much should i sell ..." is not a price check). A strong trigger takes the text
	-- whatever other word it holds: "sell price of mining pick" is about a listing and no Mining plan.
	if not rested then
		if containsAny(s, SELL_DO) or ownAuctionWords(named, data) then
			return sellRule(text, s, nil)
		end
		p = startsAny(s, SELL_STRONG_STARTS)
		-- "ends in for", filler after it left out: "what should i list my mining pick for please"
		local words = fillerOut(s)
		if not p and words[#words] == "for" then
			p = startsAny(s, SELL_FOR_STARTS)
		end
		if p then
			return sellRule(text, s, p)
		end
	end
	-- 2a, weak: every other trigger. Not for a text that names a profession or holds the words of rule 9, 12 or
	-- 13: "what should i sell to level blacksmithing" is a plan. (The words of the player's own auctions are all
	-- strong: ownAuctionWords above took every text that holds one and none of those words.)
	if not rested and not profession and not gear and not nextWords and not training then
		if containsAny(s, BAG_VALUE) then
			return result("sell_advice", { scope = "bags" })
		end
		-- a bag word: the bags, or the item the text names beside it
		local beside = bagItems(s)
		if beside then
			if #beside == 0 then
				return result("sell_advice", { scope = "bags" })
			elseif #beside > 20 then
				return unknown()
			end
			return result("sell_advice", { items = beside })
		end
		p = startsAny(s, SELL_STARTS)
		if p then
			return sellRule(text, s, p)
		end
	end
	-- 1d: a whole question the snapshot answers ("how much gold do i have"), before rule 2 takes "how much"
	for _, ask in ipairs(SNAPSHOT_ASKS) do
		if startsWith(s, ask) and #fillerOut(restAfter(s, ask)) == 0 then
			return result("character_snapshot")
		end
	end
	-- 2
	p = not rested and startsAny(s, PRICE_STARTS)
	if p then
		return priceRule(text, s, p)
	end
	-- 3
	if not rested and containsAny(s, CHAIN_TRIGGERS) then
		return chainRule(s)
	end
	-- 4
	p = not rested and startsAny(s, RECIPE_STARTS)
	if p then
		return lookup(stripLeading(restAfter(s, p), ARTICLES), "recipe")
	end
	-- 5
	p = not rested and startsAny(s, GIVER_STARTS)
	if p then
		return lookup(stripLeading(restAfter(s, p), { "quest" }), "quest")
	end
	-- 6
	p = not rested and startsAny(s, SPELL_STARTS)
	if p and not profession then
		return lookup(restAfter(s, p), "spell")
	end
	-- 7
	p = not rested and startsAny(s, NPC_STARTS)
	if p and not gear and not nextWords then
		return lookup(restAfter(s, p), "npc")
	end
	-- 8
	p = not rested and startsAny(s, FIND_STARTS)
	if p and not profession and not gear and not nextWords then
		return lookup(stripLeading(restAfter(s, p), ARTICLES))
	end
	-- 9
	if training and not profession then
		local args = {}
		local level = match(" " .. s .. " ", " level (%d+) ")
		level = tonumber(level)
		if level and level >= 1 and level <= 60 then
			args.level = level
		end
		return result("spells_to_train", args)
	end
	-- 10
	p = not rested and startsAny(s, LOOKUP_STARTS)
	if p and not profession and not gear and not nextWords then
		local rest = restAfter(s, p)
		local kind
		for _, k in ipairs(LOOKUP_KINDS) do
			if startsWith(rest, k) then
				kind = k
				rest = restAfter(rest, k)
				break
			end
		end
		return lookup(rest, kind)
	end
	-- 11
	if profession then
		return professionRule(s, profession)
	end
	-- 12
	if gear then
		return gearRule(s)
	end
	-- 13
	if nextWords then
		return result("what_next")
	end
	-- 14
	if containsAny(s, SNAPSHOT_WORDS) then
		return result("character_snapshot")
	end
	-- 15
	return unknown()
end
