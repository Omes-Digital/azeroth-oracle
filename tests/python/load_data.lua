-- Tiny loader for the baked data addon: runs each TOC file in a sandbox whose only
-- writable global is AzerothOracleData, then prints per-table counts as JSON-like text.
-- usage: luajit tests/python/load_data.lua <data folder> [file ...]
local root = arg[1] or "AzerothOracle_Data"
local env = { AzerothOracleData = false }
local sandbox = setmetatable({}, {
  __index = function(_, k)
    if k == "AzerothOracleData" then return rawget(env, k) or nil end
    error("data file read an undeclared global: " .. tostring(k), 2)
  end,
  __newindex = function(_, k, v)
    if k ~= "AzerothOracleData" then error("data file wrote a global: " .. tostring(k), 2) end
    env.AzerothOracleData = v
  end,
})
local files = {}
for i = 2, #arg do files[#files + 1] = arg[i] end
if #files == 0 then
  for line in io.lines(root .. "/AzerothOracle_Data.toc") do
    if line:match("%.lua$") then files[#files + 1] = line end
  end
end
for _, name in ipairs(files) do
  local chunk, err = loadfile(root .. "/" .. name)
  if not chunk then io.stderr:write("LOAD FAIL " .. name .. ": " .. err .. "\n"); os.exit(1) end
  setfenv(chunk, sandbox)
  local ok, e = pcall(chunk)
  if not ok then io.stderr:write("RUN FAIL " .. name .. ": " .. tostring(e) .. "\n"); os.exit(1) end
end
local D = env.AzerothOracleData
local function n(t) local c = 0; for _ in pairs(t) do c = c + 1 end; return c end
local names = {}
for k in pairs(D) do names[#names + 1] = k end
table.sort(names)
for _, k in ipairs(names) do
  local v = D[k]
  print(k, type(v) == "table" and n(v) or tostring(v))
end
local recipes = 0
for _, p in pairs(D.professions or {}) do recipes = recipes + n(p.recipes) end
print("recipes", recipes)
