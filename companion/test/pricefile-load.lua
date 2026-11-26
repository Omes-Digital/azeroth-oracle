-- Driver for pricefile.test.ts: loads a PublicPrices.lua the helper wrote the way the client does (the file, then
-- Game/PublicPrices.lua, with the addon's private table), and prints what it measured and what the game module reads.
--   <lua> pricefile-load.lua <PublicPrices.lua> <repo root> <Horde|Alliance> <id,id,...> <now>
-- `now` is the clock the file's dates are held against (epoch seconds). Prints "adopted 0" and stops when the game
-- module does not take the file. Plain Lua: runs under LuaJIT and under PUC Lua.
local file, root, faction, idList, now = arg[1], arg[2], arg[3], arg[4] or "", tonumber(arg[5])
assert(now, "the fifth argument is the time of now")

local function settle()
	collectgarbage("collect")
	collectgarbage("collect")
	return collectgarbage("count")
end

local ns = {
	Util = {
		isInteger = function(v)
			return type(v) == "number" and v == math.floor(v)
		end,
	},
	Safe = {},
}
local module = assert(loadfile(root .. "/AzerothOracle/Game/PublicPrices.lua"))
module("AzerothOracle", ns)
local PP = ns.PublicPrices

local base = settle()
local t0 = os.clock()
local chunk, loadErr = loadfile(file)
if not chunk then
	print("compiled 0")
	print("adopted 0")
	io.stderr:write(tostring(loadErr) .. "\n")
	return
end
chunk("AzerothOracle", ns)
local loadMs = (os.clock() - t0) * 1000
chunk = nil
local both = settle() - base
local t2 = os.clock()
local took = PP.adopt(faction, now)
local adoptMs = (os.clock() - t2) * 1000
assert(ns.publicPrices == nil, "the raw table is let go")
local rest = settle() - base
print("adopted " .. (took and 1 or 0))
print(string.format("adopt_ms %.2f", adoptMs))
if not took then
	return
end

print(string.format("load_ms %.1f", loadMs))
print(string.format("loaded_kb %.0f", both))
print(string.format("rest_kb %.0f", rest))
local info = PP.info()
print("info " .. (info and (info.region .. " " .. info.realm .. " " .. info.faction) or "-"))

local function show(v)
	return v == nil and "-" or string.format("%.0f", v)
end
local ids = {}
for id in idList:gmatch("%d+") do
	ids[#ids + 1] = tonumber(id)
end
for _, id in ipairs(ids) do
	local e = PP.entry(id, true)
	if e then
		local t = e.tsm
		print(table.concat({ "entry", show(id), show(e.unit), e.basis, show(e.at), t.from, show(t.market),
			show(t.recent), show(t.historical), show(t.regionMarket), show(t.regionHistorical), show(t.regionSale),
			show(t.saleRate), show(t.soldPerDay) }, " "))
	else
		print("entry " .. show(id) .. " -")
	end
	local r = PP.regionRow(id)
	if r then
		print(table.concat({ "region", show(id), show(r.at), show(r.regionMarket), show(r.regionHistorical),
			show(r.regionSale), show(r.saleRate), show(r.soldPerDay) }, " "))
	else
		print("region " .. show(id) .. " -")
	end
end

-- what one lookup costs, over ids spread across the file
local n, found = 20000, 0
local t1 = os.clock()
for i = 1, n do
	if PP.entry(#ids > 0 and ids[(i % #ids) + 1] or i, true) then
		found = found + 1
	end
end
print(string.format("lookup_us %.2f", (os.clock() - t1) * 1e6 / n))
print("after_lookups_kb " .. string.format("%.0f", settle() - base))
