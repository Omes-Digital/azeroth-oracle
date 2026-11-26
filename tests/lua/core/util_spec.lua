local helper = require("tests.lua.helper")

describe("Util", function()
	local Util
	before_each(function()
		Util = helper.loadAddon().Util
	end)

	it("formats money, leaving out leading zero units only", function()
		assert.are.equal("1g 02s 03c", Util.money(10203))
		assert.are.equal("2s 03c", Util.money(203))
		assert.are.equal("3c", Util.money(3))
		assert.are.equal("0c", Util.money(0))
		assert.are.equal("1g 00s 00c", Util.money(10000))
		assert.are.equal("1s 00c", Util.money(100))
		assert.are.equal("123g 45s 06c", Util.money(1234506))
		assert.are.equal("-1g 02s 03c", Util.money(-10203))
		assert.are.equal("-5c", Util.money(-5))
	end)

	it("rounds half up and formats one decimal", function()
		assert.are.equal(3, Util.round(2.5))
		assert.are.equal(2, Util.round(2.49))
		assert.are.equal(-2, Util.round(-2.5))
		assert.are.equal("12.3", Util.fmt1(12.34))
		assert.are.equal("4.0", Util.fmt1(4))
	end)

	it("compares strings bytewise", function()
		assert.is_true(Util.bytesLess("B", "a"))
		assert.is_false(Util.bytesLess("a", "B"))
		assert.is_true(Util.bytesLess("a", "ab"))
		assert.is_false(Util.bytesLess("ab", "ab"))
		assert.is_true(Util.bytesLess("Z", "\195\169"))
		assert.is_true(Util.bytesLess("abcdefghijklmnopqrstuvwxyz0", "abcdefghijklmnopqrstuvwxyz1"))
		assert.is_true(Util.bytesLess("_", "a"))
		assert.is_true(Util.bytesLess("A", "_"))
	end)

	it("sorts keys: numbers ascending, then strings bytewise", function()
		local keys = Util.sortedKeys({ b = 1, [10] = 1, a = 1, [2] = 1, B = 1, [true] = 1 })
		assert.are.same({ 2, 10, "B", "a", "b" }, keys)
	end)

	it("prints ages with floor", function()
		assert.are.equal("45s", Util.age(45))
		assert.are.equal("12m", Util.age(12 * 60 + 59))
		assert.are.equal("3h", Util.age(3 * 3600 + 3599))
		assert.are.equal("2d", Util.age(2 * 86400 + 86399))
		assert.are.equal("0s", Util.age(-5))
	end)

	it("trims, splits plainly and deep-copies", function()
		assert.are.equal("a b", Util.trim("  a b \t\n"))
		assert.are.same({ "a", "", "b" }, Util.split("a,,b", ","))
		assert.are.same({ "a.b" }, Util.split("a.b", "%"))
		assert.are.same({ "x", "y" }, Util.split("x.y", "."))
		local t = { a = { 1, 2 }, b = "s" }
		local c = Util.copy(t)
		assert.are.same(t, c)
		assert.are_not.equal(t.a, c.a)
	end)

	it("counts, checks and cuts UTF-8 by code point", function()
		assert.are.equal(3, Util.utf8Len("a\195\169\240\159\152\128"))
		assert.is_nil(Util.utf8Len("\237\160\128")) -- encoded surrogate
		assert.is_nil(Util.utf8Len("\192\128")) -- overlong
		assert.is_nil(Util.utf8Len("\244\144\128\128")) -- above U+10FFFF
		assert.are.equal("a\195\169", Util.utf8Cut("a\195\169\240\159\152\128", 2))
		assert.are.equal("a?b", (Util.utf8Sanitize("a\255b"):gsub("\239\191\189", "?")))
	end)
end)
