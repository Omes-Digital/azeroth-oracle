local helper = require("tests.lua.helper")

describe("Codec #codec", function()
	local ns, Codec, Json
	setup(function()
		ns = helper.loadAddon()
		Codec, Json = ns.Codec, ns.Json
	end)

	it("computes CRC-32/IEEE with the check value of section 6", function()
		assert.are.equal(0xcbf43926, Codec.crc32("123456789"))
		assert.are.equal(0, Codec.crc32(""))
		assert.are.equal(0xe8b7be43, Codec.crc32("a"))
		assert.are.equal(0x414fa339, Codec.crc32("The quick brown fox jumps over the lazy dog"))
	end)

	it("round-trips base64url without padding for every length", function()
		local vectors = { [""] = "", f = "Zg", fo = "Zm8", foo = "Zm9v", foob = "Zm9vYg", fooba = "Zm9vYmE",
			foobar = "Zm9vYmFy", ["\251\255\191"] = "-_-_" }
		for raw, enc in pairs(vectors) do
			assert.are.equal(enc, Codec.b64encode(raw))
			assert.are.equal(raw, Codec.b64decode(enc))
		end
		local all = {}
		for i = 0, 255 do
			all[#all + 1] = string.char(i)
		end
		local s = table.concat(all)
		for cut = 0, 3 do
			local part = s:sub(1, #s - cut)
			assert.are.equal(part, Codec.b64decode(Codec.b64encode(part)))
		end
	end)

	it("rejects bad base64url bodies with alphabet and body codes", function()
		local _, e1 = Codec.b64decode("Zm9v+")
		assert.are.equal("alphabet", e1.code)
		local _, e2 = Codec.b64decode("Zm9vY")
		assert.are.equal("body", e2.code)
		local _, e3 = Codec.b64decode("Zh") -- 'h' leaves nonzero unused bits
		assert.are.equal("body", e3.code)
		local _, e4 = Codec.b64decode("Zm9=")
		assert.are.equal("alphabet", e4.code)
	end)

	it("reproduces the reference vector of section 6", function()
		local payload = '{"at":1795392000,"items":[{"at":1795392000,"id":2835,"source":"synthetic","unit":40}],"v":1}'
		local text = "AO1.prices.92.f9113fce.eyJhdCI6MTc5NTM5MjAwMCwiaXRlbXMiOlt7ImF0IjoxNzk1MzkyMDAwLCJpZCI6MjgzNSwic291"
			.. "cmNlIjoic3ludGhldGljIiwidW5pdCI6NDB9XSwidiI6MX0"
		assert.are.equal(text, Codec.encode("prices", Json.decode(payload)))
		local kind, value = Codec.decode(text, "prices")
		assert.are.equal("prices", kind)
		assert.are.equal(payload, Json.encode(value))
	end)

	it("refuses to encode an unknown kind or a payload its schema rejects", function()
		local _, e1 = Codec.encode("nope", {})
		assert.are.equal("kind", e1.code)
		local _, e2 = Codec.encode("prices", { v = 2, at = 1, items = {} })
		assert.are.equal("schema", e2.code)
		assert.are.equal("/v", e2.path)
	end)

	describe("fixtures (tests/fixtures/codec/index.json)", function()
		local index = helper.readJson(helper.loadAddon(), "tests/fixtures/codec/index.json")
		local codes = {}

		it("has at least one valid fixture per kind and one invalid fixture per error code", function()
			local kinds = {}
			for _, f in ipairs(index) do
				if f.valid then
					kinds[f.kind] = true
				else
					codes[f.error] = true
				end
			end
			for _, k in ipairs({ "snap", "ask", "cards", "prices" }) do
				assert.is_true(kinds[k], k)
			end
			for _, c in ipairs({ "empty", "not_oracle", "version", "format", "kind", "wrong_kind", "too_large", "alphabet",
				"body", "truncated", "length", "crc", "json", "schema" }) do
				assert.is_true(codes[c], c)
			end
		end)

		for _, f in ipairs(index) do
			if f.valid then
				it(f.name .. " decodes to the canonical payload and encodes back to the same text", function()
					local text = helper.fixture("codec/" .. f.name .. ".ao1")
					local bytes = helper.fixture("codec/" .. f.name .. ".json")
					local kind, payload = Codec.decode(text, f.expect)
					assert.are.equal(f.kind, kind, payload and payload.code)
					assert.are.equal(bytes, Json.encode(payload))
					local again = assert(Codec.encode(f.kind, Json.decode(bytes)))
					assert.are.equal((text:gsub("[ \t\r\n]", "")), again)
				end)
			else
				it(f.name .. " fails with " .. f.error, function()
					local text = helper.fixture("codec/" .. f.name .. ".ao1")
					local kind, err = Codec.decode(text, f.expect)
					assert.is_nil(kind)
					assert.are.equal(f.error, err.code, err.message)
					assert.is_string(err.message)
				end)
			end
		end

		it("the lone surrogate fixture fails at the JSON layer with json_utf8", function()
			local _, err = Json.decode(helper.fixture("codec/invalid-json-lone-surrogate.payload"))
			assert.are.equal("json_utf8", err.code)
		end)

		it("a schema failure carries the JSON Pointer of the field", function()
			local _, err = Codec.decode(helper.fixture("codec/invalid-schema-cards.ao1"))
			assert.are.equal("schema", err.code)
			assert.are.equal("/cards/0/title", err.path)
		end)
	end)

	it("names the found version and AO1 in the version message", function()
		local _, err = Codec.decode("AO7.snap.1.00000000.AA")
		assert.are.equal("version", err.code)
		assert.is_truthy(err.message:find("AO7", 1, true))
		assert.is_truthy(err.message:find("AO1", 1, true))
	end)

	it("names both kinds in the wrong_kind message", function()
		local _, err = Codec.decode(helper.fixture("codec/valid-prices.ao1"), "snap")
		assert.are.equal("wrong_kind", err.code)
		assert.is_truthy(err.message:find("prices", 1, true))
		assert.is_truthy(err.message:find("snap", 1, true))
	end)

	it("decodes non-string input as empty", function()
		local _, err = Codec.decode(nil)
		assert.are.equal("empty", err.code)
	end)
end)
