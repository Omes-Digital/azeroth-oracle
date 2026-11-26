-- Regenerates tests/fixtures/price-book-synthetic.json (contract 13).
--
--   luajit tests/lua/planner/make_price_book.lua [--data AzerothOracle_Data] [--out <file>]
--
-- The default output is tests/fixtures/price-book-synthetic.json.
--
-- Run from the repository root. One `synthetic` entry for every reagent and plan item of the Blacksmithing recipes
-- with y <= 225 in the baked data, of every recipe that makes a reagent of those (recursively), and of every recipe
-- the benchmark route uses. Prices are invented: they rise with the skill at which an item is first needed and with
-- its quality, so higher material tiers cost more. Nothing here is a market observation.

local helper = dofile("tests/lua/helper.lua")

local dataDir, outPath = "AzerothOracle_Data", "tests/fixtures/price-book-synthetic.json"
local i = 1
while arg and arg[i] do
	if arg[i] == "--data" then
		dataDir, i = arg[i + 1], i + 2
	elseif arg[i] == "--out" then
		outPath, i = arg[i + 1], i + 2
	else
		error("unknown argument " .. tostring(arg[i]))
	end
end

local NOW = helper.NOW
local OBSERVED = NOW - 3600 -- the invented observations are one hour old
local SKILL_LINE = 164
local MAX_Y = 225

local ns = helper.loadAddon()
local data = helper.loadData(dataDir)
local recipes = data.professions[SKILL_LINE].recipes

-- Recipes in scope: y <= MAX_Y, the benchmark route's, and (recursively) the makers of any reagent of those.
local makers = {}
for spell, r in pairs(recipes) do
	if r.o then
		makers[r.o[1]] = makers[r.o[1]] or {}
		makers[r.o[1]][#makers[r.o[1]] + 1] = spell
	end
end
local inScope, queue = {}, {}
local function add(spell)
	if recipes[spell] and not inScope[spell] then
		inScope[spell] = true
		queue[#queue + 1] = spell
	end
end
for spell, r in pairs(recipes) do
	if r.y <= MAX_Y then
		add(spell)
	end
end
for _, band in ipairs(data.benchmark[SKILL_LINE].bands) do
	add(band.spell)
end
local head = 1
while head <= #queue do
	local r = recipes[queue[head]]
	head = head + 1
	for _, reagent in ipairs(r.r or {}) do
		for _, maker in ipairs(makers[reagent[1]] or {}) do
			add(maker)
		end
	end
end

-- Items to price and the lowest skill at which each is first needed.
local firstNeeded = {}
local function need(id, skill)
	if not firstNeeded[id] or skill < firstNeeded[id] then
		firstNeeded[id] = skill
	end
end
for spell in pairs(inScope) do
	local r = recipes[spell]
	for _, reagent in ipairs(r.r or {}) do
		need(reagent[1], r.y)
	end
	if r.plan and r.plan.item then
		need(r.plan.item, r.plan.skill or r.y)
	end
end

local MULT = { [0] = 1, 1, 1.5, 3, 5 }
local function priceOf(id)
	local item = data.items[id] or {}
	local y = firstNeeded[id]
	local base = 5 + 0.04 * y * y
	local unit = base * (MULT[item.q or 1] or 1)
	-- a plan or other item the client sells for a known price costs at least that much
	if (item.buy or 0) > 0 and data.vendorSold[id] then
		unit = math.max(unit, item.buy)
	end
	return math.floor(unit + 0.5)
end

local ids = {}
for id in pairs(firstNeeded) do
	ids[#ids + 1] = id
end
table.sort(ids)
local entries = {}
for k, id in ipairs(ids) do
	entries[k] = { id = id, source = "synthetic", unit = priceOf(id), at = OBSERVED }
end
local book = { v = 1, at = NOW, realm = "Synthetic", faction = "Alliance", items = entries }

local ok, errors = ns.Schema.validate("prices", book)
assert(ok, errors and errors[1] and (errors[1].path .. ": " .. errors[1].message) or "invalid book")
local text = assert(ns.Json.encode(book))
local f = assert(io.open(outPath, "wb"))
f:write(text)
f:close()
io.stderr:write(string.format("wrote %s: %d items, %d recipes in scope\n", outPath, #entries, #queue))
