local S = require("tests.lua.stub.support")

-- The fingerprint against a plain comparison of content (contract 9.7). Each round changes a fixture snapshot in
-- one to three seeded steps: a value moved, swapped, removed, copied, counted up or down, renamed, a flag set, a
-- time moved. The fingerprint has to differ exactly when the content differs, where content is everything but the
-- fields `at` at any depth and `savedAt` and `seq` at the top. Two mutants with different content must not share
-- a fingerprint either. The walk goes by sorted names, so a seed gives the same rounds in every run.

describe("Snapshot: the fingerprint against a comparison of content", function()
	local w = S.login()
	local Json, fingerprint = w.ns.Json, w.ns.Snapshot.fingerprint
	local ROUNDS = 1500

	local function readFixture(path)
		local f = assert(io.open(path, "rb"))
		local text = f:read("*a")
		f:close()
		local doc = assert(Json.decode(text))
		return doc.value or doc
	end

	local function isList(v)
		return v[1] ~= nil or next(v) == nil
	end

	local function deep(v)
		if type(v) ~= "table" then
			return v
		end
		local out = {}
		for k, x in pairs(v) do
			out[k] = deep(x)
		end
		return out
	end

	local function sortedKeys(t)
		local keys = {}
		for k in pairs(t) do
			keys[#keys + 1] = k
		end
		table.sort(keys, function(a, b)
			return tostring(a) < tostring(b)
		end)
		return keys
	end

	-- The content as a text: `at` nowhere, `savedAt` and `seq` not at the top. A table left with nothing is the
	-- empty list, as it is for the fingerprint.
	local function canon(v, top)
		local t = type(v)
		if t ~= "table" then
			return t .. ":" .. tostring(v)
		end
		local parts = {}
		if isList(v) then
			for i = 1, #v do
				parts[i] = canon(v[i])
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		for _, k in ipairs(sortedKeys(v)) do
			if k ~= "at" and not (top and (k == "savedAt" or k == "seq")) then
				parts[#parts + 1] = tostring(k) .. "=" .. canon(v[k])
			end
		end
		if #parts == 0 then
			return "[]"
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end

	local function nodes(root)
		local out = {}
		local function walk(v)
			out[#out + 1] = v
			for _, k in ipairs(sortedKeys(v)) do
				if type(v[k]) == "table" then
					walk(v[k])
				end
			end
		end
		walk(root)
		return out
	end

	local FLAGS = { "late", "truncated", "partial", "cap", "collapsed", "synthetic", "hidden", "omitted", "at", "seq",
		"savedAt" }

	local function fuzz(path, seed)
		local function rnd(n)
			seed = (seed * 1103515245 + 12345) % 2147483648
			return seed % n + 1
		end

		local function mutate(root)
			local all = nodes(root)
			local t = all[rnd(#all)]
			local kind = rnd(12)
			if isList(t) and #t > 0 then
				local i, j = rnd(#t), rnd(#t)
				if kind <= 3 then
					t[i], t[j] = t[j], t[i]
				elseif kind <= 5 then
					table.remove(t, i)
				elseif kind <= 6 then
					table.insert(t, i, deep(t[j]))
				elseif kind <= 8 and type(t[i]) == "number" then
					t[i] = t[i] + (rnd(2) == 1 and 1 or -1)
				elseif kind <= 9 and type(t[i]) == "number" then
					t[i] = t[i] + 0.5
				elseif type(t[i]) == "number" then
					t[i] = tostring(t[i])
				elseif type(t[i]) == "table" then
					-- a row of this list goes to another list of rows, as an item goes to another tab
					local lists = {}
					for _, node in ipairs(all) do
						if node ~= t and isList(node) and type(node[1]) == "table" then
							lists[#lists + 1] = node
						end
					end
					if #lists > 0 then
						local other = lists[rnd(#lists)]
						table.insert(other, rnd(#other + 1), table.remove(t, i))
					end
				end
				return
			end
			local keys = sortedKeys(t)
			if #keys == 0 then
				t[FLAGS[rnd(#FLAGS)]] = true
				return
			end
			local k, k2 = keys[rnd(#keys)], keys[rnd(#keys)]
			local v = t[k]
			if kind == 1 then
				t[k] = nil
			elseif kind == 2 then
				t[FLAGS[rnd(#FLAGS)]] = (rnd(2) == 1)
			elseif kind == 3 then
				t[k], t[k2] = t[k2], t[k]
			elseif kind == 4 and type(v) == "number" then
				t[k] = v + 1
			elseif kind == 5 and type(v) == "number" then
				t[k] = v - 1
			elseif kind == 6 and type(v) == "number" then
				t[k] = -v
			elseif kind == 7 and type(v) == "number" then
				t[k] = 4294967291 - 65610 - v -- the same first sum for a whole number on its own
			elseif kind == 8 and type(v) == "number" then
				t[k] = 4294967279 - 69080 - v -- the same second sum
			elseif kind == 9 and type(v) == "boolean" then
				t[k] = not v
			elseif kind == 10 and type(v) == "string" then
				t[k] = v .. " "
			elseif kind == 11 and type(v) == "string" then
				t[k] = v:sub(2) .. v:sub(1, 1)
			elseif kind == 12 then
				t[k .. "x"] = v
				t[k] = nil
			else
				t.at = (type(t.at) == "number" and t.at or 0) + 7
			end
		end

		local base = readFixture(path)
		local baseText, basePrint = canon(base, true), fingerprint(base)
		local seen = { [basePrint] = baseText }
		local result = { same = 0, other = 0, falseChange = 0, missed = 0, shared = 0 }
		for _ = 1, ROUNDS do
			local m = deep(base)
			for _ = 1, rnd(3) do
				mutate(m)
			end
			local text, print_ = canon(m, true), fingerprint(m)
			if text == baseText then
				result.same = result.same + 1
				if print_ ~= basePrint then
					result.falseChange = result.falseChange + 1
				end
			else
				result.other = result.other + 1
				if print_ == basePrint then
					result.missed = result.missed + 1
				end
			end
			if seen[print_] and seen[print_] ~= text then
				result.shared = result.shared + 1
			end
			seen[print_] = text
		end
		return result
	end

	local FIXTURES = { "valid-snapshot-more", "valid-snapshot-guide", "valid-snapshot-late", "valid-snapshot-xp-cap" }
	for i, name in ipairs(FIXTURES) do
		it("differs exactly when the content differs: " .. name, function()
			local r = fuzz("tests/fixtures/cards/" .. name .. ".json", 20261124 + i)
			-- the rounds are worth something only when both kinds came up often
			assert.is_true(r.same >= 200, "rounds with the same content: " .. r.same)
			assert.is_true(r.other >= 600, "rounds with other content: " .. r.other)
			assert.are.equal(0, r.falseChange, "the same content with another fingerprint")
			assert.are.equal(0, r.missed, "other content with the fingerprint of the fixture")
			assert.are.equal(0, r.shared, "two mutants with different content and one fingerprint")
		end)
	end
end)
