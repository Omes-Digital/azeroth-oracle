local helper = require("tests.lua.helper")

describe("Json (contract section 4)", function()
	local Json
	before_each(function()
		Json = helper.loadAddon().Json
	end)

	local function encodeError(v)
		local s, err = Json.encode(v)
		assert.is_nil(s)
		return err.code, err.path
	end

	local function decodeError(s)
		local v, err = Json.decode(s)
		assert.is_nil(v)
		return err.code
	end

	it("writes no whitespace and sorts keys bytewise (rules 1, 2)", function()
		assert.are.equal('{"B":1,"_":true,"a":false,"ab":[1,2]}', Json.encode({ a = false, ab = { 1, 2 }, B = 1, _ = true }))
	end)

	it("classifies tables as rule 3 says", function()
		assert.are.equal("[]", Json.encode({}))
		assert.are.equal("{}", Json.encode(Json.object({})))
		assert.are.equal("[]", Json.encode(Json.array({})))
		assert.are.equal("[1,2,3]", Json.encode({ 1, 2, 3 }))
		assert.are.equal('{"1":1}', Json.encode(Json.object({ ["1"] = 1 })))
		assert.are.equal("json_table", (encodeError({ 1, nil, 3 })))
		assert.are.equal("json_table", (encodeError({ 1, x = 2 })))
		assert.are.equal("json_table", (encodeError({ [0] = 1 })))
		assert.are.equal("json_table", (encodeError({ [1.5] = 1 })))
		assert.are.equal("json_table", (encodeError(Json.object({ 1 }))))
		assert.are.equal("json_table", (encodeError(Json.array({ a = 1 }))))
		local t = {}
		t.self = t
		assert.are.equal("json_table", (encodeError(t)))
	end)

	it("reports the JSON Pointer of an encode error", function()
		local code, path = encodeError({ a = { 1, { b = 0 / 0 } } })
		assert.are.equal("json_number", code)
		assert.are.equal("/a/1/b", path)
	end)

	it("writes integers with %.0f and rejects NaN, infinities and -0 (rule 5)", function()
		assert.are.equal("[0,-7,1795392000,9007199254740991]", Json.encode({ 0, -7, 1795392000, 9007199254740991 }))
		assert.are.equal("[0.5]", Json.encode({ 0.5 }))
		assert.are.equal("json_number", (encodeError(1 / 0)))
		assert.are.equal("json_number", (encodeError(-1 / 0)))
		assert.are.equal("json_number", (encodeError(0 / 0)))
		assert.are.equal("json_number", (encodeError(-0.0)))
	end)

	it("escapes exactly as JSON.stringify (rule 6)", function()
		local s = '"\\\b\f\n\r\t\0\1\31\127/|\195\169\240\159\152\128'
		assert.are.equal('"\\"\\\\\\b\\f\\n\\r\\t\\u0000\\u0001\\u001f\127/|\195\169\240\159\152\128"', Json.encode(s))
	end)

	it("rejects invalid UTF-8 on encode, in values and keys", function()
		assert.are.equal("json_utf8", (encodeError("\255")))
		assert.are.equal("json_utf8", (encodeError(Json.object({ ["\192\128"] = 1 }))))
	end)

	it("writes null for the sentinel and rejects other types", function()
		assert.are.equal("[null]", Json.encode({ Json.null }))
		assert.are.equal("json_type", (encodeError(function() end)))
	end)

	it("decodes every JSON escape, including surrogate pairs", function()
		local v = Json.decode('"\\"\\\\\\/\\b\\f\\n\\r\\t\\u00e9\\u4e2d\\ud83d\\ude00\\u0000"')
		assert.are.equal('"\\/\b\f\n\r\t\195\169\228\184\173\240\159\152\128\0', v)
	end)

	it("fails a lone surrogate escape with json_utf8", function()
		assert.are.equal("json_utf8", decodeError('"\\ud800"'))
		assert.are.equal("json_utf8", decodeError('"\\udc00"'))
		assert.are.equal("json_utf8", decodeError('"\\ud800\\u0041"'))
	end)

	it("fails invalid UTF-8 input with json_utf8", function()
		assert.are.equal("json_utf8", decodeError('"\255"'))
	end)

	it("rejects duplicate keys with json_duplicate (rule 1)", function()
		assert.are.equal("json_duplicate", decodeError('{"a":1,"a":2}'))
		assert.are.equal("json_duplicate", decodeError('{"a":1,"\\u0061":2}'))
	end)

	it("rejects malformed JSON with json_syntax", function()
		for _, bad in ipairs({ "", "  ", "{", "[1,]", "{\"a\":1,}", "01", "1.", "-", "+1", ".5", "1e", "tru", "nul",
			"[1 2]", '{"a" 1}', '"\1"', '"abc', "'a'", "[1]x", "{a:1}", '"\\x"' }) do
			assert.are.equal("json_syntax", decodeError(bad), bad)
		end
	end)

	it("accepts whitespace between tokens and returns marked tables", function()
		local v = Json.decode(' { "a" : [ 1 , 2.5 , -3e2 , true , false , null ] , "o" : { } , "e" : [ ] } ')
		assert.are.same({ 1, 2.5, -300, true, false, Json.null }, v.a)
		assert.are.equal("object", Json.mark(v))
		assert.are.equal("object", Json.mark(v.o))
		assert.are.equal("array", Json.mark(v.e))
		assert.are.equal('{"a":[1,2.5,-300,true,false,null],"e":[],"o":{}}', Json.encode(v))
	end)

	it("limits nesting depth", function()
		assert.are.equal("json_depth", decodeError(string.rep("[", 600) .. string.rep("]", 600)))
	end)

	it("round-trips every valid codec fixture byte for byte", function()
		local ns = helper.loadAddon()
		local index = helper.readJson(ns, "tests/fixtures/codec/index.json")
		local n = 0
		for _, f in ipairs(index) do
			if f.valid then
				local bytes = helper.fixture("codec/" .. f.name .. ".json")
				local v = assert(ns.Json.decode(bytes))
				assert.are.equal(bytes, ns.Json.encode(v), f.name)
				n = n + 1
			end
		end
		assert.is_true(n >= 4)
	end)
end)
