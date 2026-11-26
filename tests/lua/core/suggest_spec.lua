local helper = require("tests.lua.helper")

-- Suggestions while typing and "Did you mean" (9.8). Pure code of Core: no client function, bounded, measured here
-- with the full baked data.

describe("Suggest (9.8)", function()
	local ns = helper.loadAddon()
	local Suggest = ns.Suggest
	local data = helper.dataMini()
	local PHRASES = { "what should I do next", "what spells can I train", "blacksmithing 1 to 300", "my auctions",
		"show my character", "what should I craft to sell" }
	local index = Suggest.index(data, PHRASES)

	local function texts(list)
		local out = {}
		for i, entry in ipairs(list) do
			out[i] = entry.text
		end
		return out
	end

	it("offers the phrases that start with what was typed, whatever the case, six at most", function()
		assert.are.same({ "what should I craft to sell", "what should I do next", "what spells can I train" },
			texts(Suggest.match(index, "Wha")))
		assert.are.same({ "my auctions" }, texts(Suggest.match(index, "  MY A")))
		assert.are.same({}, Suggest.match(index, ""))
		assert.are.same({}, Suggest.match(index, "   "))
		assert.are.same({}, Suggest.match(index, "zzz"))
		assert.are.same({}, Suggest.match(index, "my auctions"), "what is typed in full needs no suggestion")
		local many = {}
		for i = 1, 20 do
			many[i] = "show item " .. i
		end
		assert.are.equal(6, #Suggest.match(Suggest.index(nil, many), "show"))
		assert.are.equal(6, Suggest.MAX)
	end)

	it("completes an item's name behind a lead, from the baked data", function()
		local got = texts(Suggest.match(index, "where can I find cop"))
		assert.is_true(#got >= 1 and #got <= 6)
		for _, text in ipairs(got) do
			assert.are.equal("where can i find cop", text:sub(1, 20):lower())
		end
		assert.are.same({ "how much is Copper Bar" }, texts(Suggest.match(index, "How much is copper ba")))
		assert.are.same({}, Suggest.match(index, "how much is c"), "one letter of a name is too little")
		-- a name is never completed without a lead: the list would be the whole item table
		assert.are.same({}, Suggest.match(index, "copper"))
	end)

	it("says Did you mean when nothing starts with it and something is two letters off", function()
		assert.are.same({ "my auctions" }, texts(Suggest.near(index, "my auctoins")))
		assert.are.same({ "how much is Copper Bar" }, texts(Suggest.near(index, "how much is coper bar")))
		assert.are.same({}, Suggest.near(index, "how much is xyzzyx"))
		assert.are.same({}, Suggest.near(index, "wh"), "too short to guess from")
		assert.is_true(#Suggest.near(index, "what should i do nexx") <= 3)
		assert.are.equal(1, Suggest.distance("kitten", "mitten", 2))
		assert.are.equal(2, Suggest.distance("copper", "coppre", 2))
		assert.is_nil(Suggest.distance("copper", "coper b", 2))
		assert.is_nil(Suggest.distance("copper", "silver", 2), "past the limit there is no number")
		assert.are.equal(0, Suggest.distance("same", "same", 2))
	end)

	it("names the nearest item names for a lookup that found none", function()
		assert.are.same({ "Copper Bar" }, texts(Suggest.nearNames(index, "coper bar")))
		assert.are.same({ "Copper Bar" }, texts(Suggest.nearNames(index, "  Copper Bra")))
		assert.are.same({}, Suggest.nearNames(index, "xyzzyx"))
		assert.are.same({}, Suggest.nearNames(index, "cop"), "too short to guess from")
		assert.are.same({}, Suggest.nearNames(index, "copper bar"), "the name itself is no slip")
		assert.are.same({}, Suggest.nearNames(nil, "coper bar"))
		assert.are.same({}, Suggest.nearNames(index, 5))
		assert.is_true(#Suggest.nearNames(index, "coper") <= 3)
	end)

	it("escapes nothing and invents nothing: every suggestion is a phrase or a lead with a name of the data", function()
		local odd = Suggest.index({ items = { [1] = { n = "Bad|cffff0000Name" }, [2] = { n = 7 }, [3] = "x" } }, { 5, "ok phrase" })
		assert.are.same({ "ok phrase" }, texts(Suggest.match(odd, "ok")))
		assert.are.same({ "how much is Bad|cffff0000Name" }, texts(Suggest.match(odd, "how much is ba")))
		assert.are.equal(1, odd.names.n)
		assert.are.equal(0, Suggest.index(nil, nil).names.n)
	end)

	it("is quick with the full baked data: one keystroke, and the index once", function()
		local full = assert(helper.loader.loadData(helper.root .. "/AzerothOracle_Data"))
		local t = os.clock()
		local big = Suggest.index(full, PHRASES)
		local built = (os.clock() - t) * 1000
		assert.is_true(big.names.n > 5000, "names: " .. big.names.n)
		local keys = { "w", "wh", "where can I find co", "where can I find copper o", "how much is ru",
			"how do I make heavy", "blacks", "how much is coper bar" }
		local worst = 0
		for _, text in ipairs(keys) do
			t = os.clock()
			for _ = 1, 50 do
				local found = Suggest.match(big, text)
				if #found == 0 then
					Suggest.near(big, text)
				end
			end
			worst = math.max(worst, (os.clock() - t) / 50 * 1000)
		end
		print(("suggest: index of %d names once: %.1f ms; one keystroke at worst: %.3f ms"):format(big.names.n, built,
			worst))
		assert.is_true(worst < 5, "ms per keystroke: " .. worst)
		assert.is_true(#Suggest.match(big, "where can I find co") == 6)
	end)
end)
