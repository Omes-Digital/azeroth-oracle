local S = require("tests.lua.stub.support")

-- The 9.1 guards: a secret value is never compared, concatenated or used in arithmetic.

describe("Safe", function()
	local w, Safe

	before_each(function()
		w = S.login()
		Safe = w.ns.Safe
	end)

	it("isSecret is true for secrets, false for plain values, and true when the check itself fails", function()
		assert.is_true(Safe.isSecret(w:secret(1)))
		assert.is_false(Safe.isSecret(1))
		assert.is_false(Safe.isSecret(nil))
		w.env.issecretvalue = function() error("broken") end
		assert.is_true(Safe.isSecret(5))
	end)

	it("table() refuses a secret table and a non-table", function()
		assert.is_nil(Safe.table(w:secretTable({})))
		assert.is_nil(Safe.table("x"))
		local t = {}
		assert.are.equal(t, Safe.table(t))
	end)

	it("read() returns values, turns secrets into nil and names the path hidden for secrets and errors", function()
		local hidden = Safe.beginHidden()
		assert.are.equal(7, Safe.read("a.b", function() return 7 end))
		assert.is_nil(Safe.read("a.secret", function() return w:secret(3) end))
		assert.is_nil(Safe.read("a.error", function() error("x") end))
		assert.is_nil(Safe.read("a.missing", nil))
		Safe.endHidden()
		table.sort(hidden)
		assert.are.same({ "a.error", "a.missing", "a.secret" }, hidden)
	end)

	it("read() returns every value of a multi-value function", function()
		local a, b, c = Safe.read("m", function() return 1, "two", 3 end)
		assert.are.same({ 1, "two", 3 }, { a, b, c })
	end)

	it("field() reads one field of a record, hiding a secret field", function()
		local hidden = Safe.beginHidden()
		assert.are.equal(4, Safe.field("rec", { x = 4 }, "x"))
		assert.is_nil(Safe.field("rec.y", { y = w:secret(1) }, "y"))
		assert.is_nil(Safe.field("rec.z", w:secret({}), "z"))
		assert.is_nil(Safe.field("rec.nil", nil, "z"))
		Safe.endHidden()
		assert.is_true(S.contains(hidden, "rec.y"))
		assert.is_true(S.contains(hidden, "rec.z"))
	end)

	it("outOfCombat follows InCombatLockdown, and counts a failing call as combat", function()
		assert.is_true(Safe.outOfCombat())
		w.state.combat = true
		assert.is_false(Safe.outOfCombat())
		w.state.combat = false
		w.env.InCombatLockdown = function() error("x") end
		assert.is_false(Safe.outOfCombat())
	end)

	it("registerEvent records an event the client refuses and does not raise", function()
		local frame = w.env.CreateFrame("Frame")
		assert.has_no.errors(function() Safe.registerEvent(frame, "NO_SUCH_EVENT_AT_ALL") end)
		assert.is_true(S.contains(Safe.failedEvents(), "NO_SUCH_EVENT_AT_ALL"))
	end)

	it("api() finds a function in a namespace or the globals and returns nil for anything else", function()
		assert.are.equal("function", type(Safe.api("C_Container", "GetContainerNumSlots")))
		assert.are.equal("function", type(Safe.api(nil, "GetMoney")))
		w.env.C_Container.GetContainerNumSlots = nil -- a declared name this client lacks
		assert.is_nil(Safe.api("C_Container", "GetContainerNumSlots"))
		w.env.C_Container = nil -- a declared namespace this client lacks
		assert.is_nil(Safe.api("C_Container", "GetContainerItemInfo"))
		w.env.GetMoney = nil
		assert.is_nil(Safe.api(nil, "GetMoney"))
	end)

	it("api(), global() and addon() refuse a name that is not in the manifest and record it", function()
		Safe.onUndeclared = nil -- the stub raises; the game returns nil
		assert.is_nil(Safe.api("C_Container", "NoSuchFunction"))
		assert.is_nil(Safe.api("C_NoSuchNamespace", "X"))
		assert.is_nil(Safe.api(nil, "GetItemInfo"))
		assert.is_nil(Safe.global("GetItemInfo"))
		assert.are.same({
			"C_Container.NoSuchFunction", "C_NoSuchNamespace.X", "function:GetItemInfo", "global:GetItemInfo",
		}, Safe.undeclared())
	end)

	it("global() reads a declared table, frame or constant", function()
		assert.are.equal(5, Safe.global("NUM_TOTAL_EQUIPPED_BAG_SLOTS"))
		assert.is_table(Safe.global("Enum"))
		assert.is_nil(Safe.global("AuctionHouseFrame"))
	end)

	it("say() prefixes chat lines", function()
		Safe.say("hello")
		assert.are.equal("Azeroth Oracle: hello", S.lastPrinted(w))
	end)

	it("isAddOnLoaded and addon() read C_AddOns and the global table of another addon", function()
		assert.is_false(Safe.isAddOnLoaded("TomTom"))
		w.addons.TomTom = true
		assert.is_true(Safe.isAddOnLoaded("TomTom"))
		assert.is_nil(Safe.addon("TomTom"))
		rawset(w.env, "TomTom", { AddWaypoint = function() end })
		assert.is_table(Safe.addon("TomTom"))
	end)
end)
