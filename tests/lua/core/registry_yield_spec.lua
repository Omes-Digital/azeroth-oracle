local helper = require("tests.lua.helper")

-- Contract 2.1: WoW's Lua 5.1 cannot yield across pcall. helper.lua51Pcall() makes the sandbox's pcall and xpcall
-- call through a string.gsub callback, which LuaJIT cannot yield across either, so a Core pcall around a yielding
-- tool fails here as it would in the game. Registry.run must not pcall the tool.
describe("Registry.run under the Lua 5.1 pcall emulation", function()
	local ns, env, restore
	before_each(function()
		ns, env = helper.loadAddon(nil, helper.NO_TOOLS)
		restore = helper.lua51Pcall(env)
	end)
	after_each(function()
		restore()
	end)

	local function card(ctx, title)
		local c = ns.Cards.new(ctx, "help", title)
		c.sections[1] = { lines = { "done" } }
		c.sources[1] = { name = "Synthetic tool" }
		return c
	end

	-- Drives Registry.run from a coroutine the way Game/Runner does: every plain yield is resumed.
	local function drive(ctx, name, args)
		local co = coroutine.create(function()
			return ns.Registry.run(ctx, name, args)
		end)
		local resumes = 0
		local ok, a, b = coroutine.resume(co)
		while ok and coroutine.status(co) == "suspended" do
			resumes = resumes + 1
			ok, a, b = coroutine.resume(co)
		end
		assert.is_true(ok, tostring(a))
		return a, b, resumes
	end

	local function ctxWithCheckpoint()
		local calls = 0
		local ctx = helper.ctx(ns, {
			checkpoint = function()
				calls = calls + 1
				coroutine.yield(ns.Registry.YIELD)
			end,
		})
		return ctx, function()
			return calls
		end
	end

	it("the emulation is in effect: a yield inside the sandbox's pcall fails", function()
		local ok, err = coroutine.wrap(function()
			return env.pcall(function()
				coroutine.yield(1)
			end)
		end)()
		assert.is_false(ok)
		assert.is_truthy(tostring(err):find("yield across", 1, true))
		-- and pcall semantics are kept otherwise
		local ok2, v = env.pcall(function(x)
			return x + 1
		end, 41)
		assert.is_true(ok2)
		assert.are.equal(42, v)
	end)

	it("a tool that yields 1000 times in nested calls returns its normal card", function()
		assert.is_true(ns.Registry.register({
			name = "synthetic_yield", description = "Yields a lot.", host = "lua",
			run = function(ctx)
				local function descend(depth, n)
					if n == 0 then
						return 0
					end
					ctx.checkpoint()
					if depth < 50 then
						return 1 + descend(depth + 1, n - 1)
					end
					return 1 + descend(0, n - 1)
				end
				local count = 0
				for _ = 1, 10 do
					count = count + descend(0, 100)
				end
				return card(ctx, "Yielded " .. count .. " times"), { count = count }
			end,
		}))
		local ctx, calls = ctxWithCheckpoint()
		local c, data, resumes = drive(ctx, "synthetic_yield", {})
		assert.are.equal("help", c.kind)
		assert.are.equal("Yielded 1000 times", c.title)
		assert.are.same({ count = 1000 }, data)
		assert.are.equal(1000, calls())
		assert.are.equal(1000, resumes)
	end)

	it("a tool that yields under a Core pcall gets an error card (the failure Registry.run avoids)", function()
		assert.is_true(ns.Registry.register({
			name = "pcall_yield", description = "Yields inside pcall.", host = "lua",
			run = function(ctx)
				local ok, err = env.pcall(ctx.checkpoint)
				if not ok then
					error(err, 0)
				end
				return card(ctx, "unreachable")
			end,
		}))
		local ctx = ctxWithCheckpoint()
		local c = drive(ctx, "pcall_yield", {})
		assert.are.equal("error", c.kind)
		assert.is_truthy(c.sections[1].lines[1]:find("yield across", 1, true))
	end)
end)
