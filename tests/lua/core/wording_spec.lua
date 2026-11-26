local helper = require("tests.lua.helper")

-- What a player reads names the program on their computer "helper" (9.8, 12.1), the same word the helper's page uses.
-- Identifiers (the `open_companion` action, `host = "companion"`, the `companion/` folder) keep the old name. This
-- spec reads every sentence in the addon's code: a string literal with a space in it.

local function addonFiles()
	local out = {}
	local pipe = assert(io.popen("find AzerothOracle -name '*.lua' | sort"))
	for path in pipe:lines() do
		out[#out + 1] = path
	end
	pipe:close()
	assert(#out > 20, "the addon files were not found; run busted from the repository root")
	return out
end

local function sentences(line)
	local out = {}
	local code = line:gsub("%-%-.*$", "")
	for text in code:gmatch('"([^"]*)"') do
		if text:find("%s") then
			out[#out + 1] = text
		end
	end
	return out
end

describe("wording", function()
	it("no sentence a player reads says companion", function()
		local bad = {}
		for _, path in ipairs(addonFiles()) do
			local n = 0
			for line in (helper.readFile(path) .. "\n"):gmatch("(.-)\r?\n") do
				n = n + 1
				-- a tool definition's own errors are for whoever writes a tool, and name the host value
				if not line:find("bad_def", 1, true) then
					for _, text in ipairs(sentences(line)) do
						if text:lower():find("%f[%a]companion%f[%A]") then
							bad[#bad + 1] = path .. ":" .. n .. ": " .. text
						end
					end
				end
			end
		end
		assert.are.same({}, bad)
	end)

	it("finds a sentence with the old word, and leaves identifiers alone", function()
		assert.are.same({ "Ask the companion" }, sentences('local card = newCard("help", "Ask the companion")'))
		assert.are.same({}, sentences('def.host == "companion" -- runs in the companion'))
	end)
end)
