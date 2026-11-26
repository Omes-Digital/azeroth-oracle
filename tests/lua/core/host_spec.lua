local helper = require("tests.lua.helper")

-- Runs `luajit tools/lua/host.lua` as a child process (contract 3.4).
local function host(request, extra)
	local dir = os.tmpname()
	local input, output, code = dir .. ".in", dir .. ".out", dir .. ".code"
	local f = assert(io.open(input, "wb"))
	f:write(request)
	f:close()
	os.execute(string.format("luajit tools/lua/host.lua --root . %s < '%s' > '%s' 2>/dev/null; echo $? > '%s'",
		extra or "--data tests/fixtures/data-mini", input, output, code))
	local out = helper.readFile(output)
	local exit = tonumber((helper.readFile(code):gsub("%s", "")))
	os.remove(dir)
	os.remove(input)
	os.remove(output)
	os.remove(code)
	return out, exit
end

describe("LuaJIT host", function()
	local ns = helper.loadAddon()
	local Json = ns.Json

	local function call(req, extra)
		local out, exit = host(type(req) == "string" and req or Json.encode(req), extra)
		assert.are.equal("\n", out:sub(-1))
		local reply = Json.decode(out:sub(1, -2))
		assert.is_table(reply, out)
		-- exactly one line of canonical JSON
		assert.are.equal(out:sub(1, -2), Json.encode(reply))
		return reply, exit
	end

	it("list: ok with the registry's tools", function()
		local reply, exit = call({ op = "list" })
		assert.are.equal(0, exit)
		assert.is_true(reply.ok)
		assert.is_table(reply.tools)
	end)

	it("parse: answers with args as an object", function()
		local reply, exit = call({ op = "parse", text = "what now" })
		assert.are.equal(0, exit)
		assert.are.equal('{"ok":true,"result":{"args":{},"tool":"what_next"}}', Json.encode(reply))
		reply = call({ op = "parse", text = "should I respec to fury" })
		assert.are.equal('{"ok":true,"result":{"unknown":true}}', Json.encode(reply))
	end)

	it("encode and decode: the reference vector", function()
		local payload = Json.decode(helper.fixture("codec/valid-prices.json"))
		local reply, exit = call({ op = "encode", kind = "prices", payload = payload })
		assert.are.equal(0, exit)
		assert.are.equal(helper.fixture("codec/valid-prices.ao1"), reply.text)
		reply, exit = call({ op = "decode", text = reply.text, kind = "prices" })
		assert.are.equal(0, exit)
		assert.are.equal("prices", reply.kind)
		assert.are.equal(helper.fixture("codec/valid-prices.json"), Json.encode(reply.payload))
	end)

	it("decode failure: exit 1 with the codec code", function()
		local reply, exit = call({ op = "decode", text = helper.fixture("codec/invalid-crc.ao1") })
		assert.are.equal(1, exit)
		assert.is_false(reply.ok)
		assert.are.equal("crc", reply.error.code)
		reply, exit = call({ op = "decode", text = helper.fixture("codec/valid-prices.ao1"), kind = "cards" })
		assert.are.equal(1, exit)
		assert.are.equal("wrong_kind", reply.error.code)
	end)

	it("validate: valid:false is still exit 0, with JSON Pointer paths", function()
		local reply, exit = call({ op = "validate", schema = "card", value = Json.object({ v = 1 }) })
		assert.are.equal(0, exit)
		assert.is_true(reply.ok)
		assert.is_false(reply.valid)
		assert.are.equal("/actions", reply.errors[1].path)
		reply = call({ op = "validate", schema = "prices", value = Json.decode(helper.fixture("codec/valid-prices.json")) })
		assert.are.equal('{"errors":[],"ok":true,"valid":true}', Json.encode(reply))
	end)

	it("request errors exit 1: bad JSON, unknown op, unknown tool, unknown schema", function()
		local cases = {
			{ "{not json", "json_syntax" },
			{ Json.encode({ op = "fly" }), "unknown_op" },
			{ Json.encode({ op = "run", tool = "no_such_tool", args = Json.object({}), ctx = { now = 1 } }), "unknown_tool" },
			{ Json.encode({ op = "validate", schema = "nope", value = 1 }), "unknown_schema" },
			{ "[1,2]", "bad_request" },
		}
		for _, c in ipairs(cases) do
			local reply, exit = call(c[1])
			assert.are.equal(1, exit, c[1])
			assert.are.equal(c[2], reply.error.code, c[1])
		end
	end)

	it("exit 3 when the data addon cannot be loaded", function()
		local reply, exit = call({ op = "parse", text = "bs to 300" }, "--data /nonexistent")
		assert.are.equal(3, exit)
		assert.are.equal("load", reply.error.code)
	end)

	it("benchmark without a route for the line: error no_route", function()
		local reply, exit = call({ op = "benchmark", profession = "Mining", ctx = { now = helper.NOW } })
		assert.are.equal(1, exit)
		assert.are.equal("no_route", reply.error.code)
	end)
end)
