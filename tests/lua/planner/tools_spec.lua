local helper = require("tests.lua.helper")

-- Contract 3.3: every tool is registered with parameters and description, validates its arguments and returns a
-- schema-valid card; Tools.priceItems; the parser's output is accepted by the tools it names.
describe("Tools", function()
	local ns, data, snap, prices, Registry

	before_each(function()
		ns = helper.loadAddon()
		Registry = ns.Registry
		data = helper.dataMini()
		snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
		prices = helper.readJson(ns, "tests/fixtures/price-book-synthetic.json")
	end)

	local function ctx(overrides)
		return helper.ctx(ns, overrides or { data = data, snapshot = snap, prices = prices })
	end

	local function find(list, name)
		for _, t in ipairs(list) do
			if t.name == name then
				return t
			end
		end
	end

	local NAMES = { "character_snapshot", "craft_profit", "fetch_blizzard_news", "gear_upgrade", "guide_check", "lookup",
		"price_check", "profession_plan", "sell_advice", "spells_to_train", "what_next" }
	local LUA_TOOLS = { "character_snapshot", "craft_profit", "gear_upgrade", "guide_check", "lookup", "price_check",
		"profession_plan", "sell_advice", "spells_to_train", "what_next" }

	-- one valid argument set per tool
	local SAMPLE = {
		character_snapshot = {},
		profession_plan = { profession = "Blacksmithing", target = 120 },
		gear_upgrade = { slot = "chest", role = "tank" },
		what_next = {},
		price_check = { items = { "bronze bar", "2841", "nothing like this" } },
		lookup = { query = "copper chain belt", kind = "recipe" },
		spells_to_train = { level = 30, class = "WARRIOR" },
		guide_check = {},
		sell_advice = { items = { "copper bar" } },
		craft_profit = { profession = "Blacksmithing", limit = 5 },
	}

	describe("registry", function()
		it("registers every tool of 3.3, sorted by name, with description and host", function()
			local list = Registry.list()
			local got = {}
			for _, t in ipairs(list) do
				got[#got + 1] = t.name
				assert.is_string(t.description)
				assert.is_true(#t.description > 20, t.name)
				assert.are.equal("object", t.parameters.type)
				assert.is_false(t.parameters.additionalProperties)
			end
			assert.are.same(NAMES, got)
			assert.are.equal("companion", find(list, "fetch_blizzard_news").host)
			for _, n in ipairs(LUA_TOOLS) do
				assert.are.equal("lua", find(list, n).host, n)
			end
		end)

		it("emits the parameters the contract names, with their bounds", function()
			local list = Registry.list()
			local function props(n)
				return find(list, n).parameters.properties
			end
			local function required(n)
				return find(list, n).parameters.required
			end
			assert.are.same({ "profession" }, required("profession_plan"))
			assert.are.same({ type = "integer", minimum = 2, maximum = 350 },
				{ type = props("profession_plan").target.type, minimum = props("profession_plan").target.minimum,
					maximum = props("profession_plan").target.maximum })
			assert.are.equal(1, props("profession_plan").from.minimum)
			assert.are.equal(349, props("profession_plan").from.maximum)
			assert.are.same({ "head", "neck", "shoulder", "back", "chest", "wrist", "hands", "waist", "legs", "feet",
				"finger", "trinket", "mainhand", "offhand", "ranged" }, props("gear_upgrade").slot.enum)
			assert.are.same({ "tank", "healer", "melee", "ranged", "caster" }, props("gear_upgrade").role.enum)
			assert.are.same({}, required("gear_upgrade"))
			assert.are.same({}, required("what_next"))
			assert.are.same({}, required("character_snapshot"))
			assert.are.same({ "items" }, required("price_check"))
			assert.are.equal("array", props("price_check").items.type)
			assert.are.same({ type = "string" }, { type = props("price_check").items.items.type })
			assert.are.equal(1, props("price_check").items.minItems)
			assert.are.equal(20, props("price_check").items.maxItems)
			assert.are.same({ "query" }, required("lookup"))
			assert.are.equal(1, props("lookup").query.minLength)
			assert.are.equal(80, props("lookup").query.maxLength)
			assert.are.same({ "recipe", "item", "quest", "npc", "spell" }, props("lookup").kind.enum)
			assert.are.equal(1, props("spells_to_train").level.minimum)
			assert.are.equal(60, props("spells_to_train").level.maximum)
			assert.are.same({ "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" },
				props("spells_to_train").class.enum)
			assert.are.same({ "url" }, required("fetch_blizzard_news"))
			for _, t in ipairs(list) do
				for name, p in pairs(t.parameters.properties) do
					assert.is_string(p.description, t.name .. "." .. name)
				end
			end
		end)

		it("encodes the list as JSON", function()
			assert.is_string(ns.Json.encode(Registry.list()))
		end)

		it("validates arguments with the same bounds", function()
			local function ok(name, args)
				return (Registry.validateArgs(name, args))
			end
			for name, args in pairs(SAMPLE) do
				assert.is_true(ok(name, ns.Json.object(args)), name)
			end
			assert.is_false(ok("profession_plan", { target = 100 })) -- profession required
			assert.is_false(ok("profession_plan", { profession = "Mining", target = 1 }))
			assert.is_false(ok("profession_plan", { profession = "Mining", target = 351 }))
			assert.is_false(ok("profession_plan", { profession = "Mining", from = 350 }))
			assert.is_false(ok("gear_upgrade", { slot = "belt" }))
			assert.is_false(ok("gear_upgrade", { role = "dps" }))
			assert.is_false(ok("lookup", { query = "" }))
			assert.is_false(ok("lookup", { query = string.rep("x", 81) }))
			assert.is_false(ok("lookup", { query = "x", kind = "zone" }))
			assert.is_false(ok("price_check", { items = {} }))
			local many = {}
			for i = 1, 21 do
				many[i] = "item " .. i
			end
			assert.is_false(ok("price_check", { items = many }))
			assert.is_false(ok("spells_to_train", { level = 61 }))
			assert.is_false(ok("spells_to_train", { class = "DEATHKNIGHT" }))
			assert.is_false(ok("what_next", { extra = 1 }))
			assert.is_false(ok("fetch_blizzard_news", {}))
		end)
	end)

	describe("run on data-mini", function()
		it("returns a schema-valid card for every Lua tool (never an error card)", function()
			for _, name in ipairs(LUA_TOOLS) do
				local card = Registry.run(ctx(), name, ns.Json.object(SAMPLE[name]))
				assert.is_true(ns.Cards.validate(card), name)
				assert.are_not.equal("error", card.kind, name .. ": " .. tostring(card.sections[1] and card.sections[1].lines
					and card.sections[1].lines[1]))
			end
		end)

		it("returns a valid card for every Lua tool with no data, no snapshot and no prices (never raises)", function()
			for _, name in ipairs(LUA_TOOLS) do
				local c = ctx({ data = false })
				local card = Registry.run(c, name, ns.Json.object(SAMPLE[name]))
				assert.is_true(ns.Cards.validate(card), name)
			end
			for _, name in ipairs(LUA_TOOLS) do
				local card = Registry.run(ctx({ data = data }), name, ns.Json.object(SAMPLE[name]))
				assert.is_true(ns.Cards.validate(card), name)
			end
		end)

		it("turns invalid arguments into an error card and refuses to run the companion tool here", function()
			local card = Registry.run(ctx(), "lookup", ns.Json.object({ query = "" }))
			assert.are.equal("error", card.kind)
			assert.is_true(ns.Cards.validate(card))
			local card2 = Registry.run(ctx(), "fetch_blizzard_news", ns.Json.object({ url = "https://news.blizzard.com/x" }))
			assert.are.equal("error", card2.kind)
		end)

		it("returns the kind each contract section names", function()
			local kinds = { character_snapshot = "snapshot", gear_upgrade = "gear", what_next = "whatnext",
				price_check = "price", lookup = "lookup", spells_to_train = "training",
				guide_check = "missing", -- the synthetic snapshot holds no guide (11.8)
				sell_advice = "price", -- from the synthetic listings: the advice needs no TradeSkillMaster price (11.10)
				craft_profit = "missing" } -- the comparison of 11.11 needs one, and the synthetic price book has none
			for name, kind in pairs(kinds) do
				local card = Registry.run(ctx(), name, ns.Json.object(SAMPLE[name]))
				assert.are.equal(kind, card.kind, name)
			end
		end)
	end)

	describe("profession_plan", function()
		it("calls ns.Profession.plan resolved at call time and returns its card and data", function()
			local seen
			ns.Profession = ns.Profession or {}
			ns.Profession.plan = function(c, args)
				seen = { ctx = c, args = args }
				local card = ns.Cards.new(c, "profession", "Stub plan")
				card.sections[1] = { lines = { "stub" } }
				card.sources[1] = { name = "Stub" }
				return card, { gold = 1 }
			end
			local c = ctx()
			local card, d = Registry.run(c, "profession_plan", ns.Json.object({ profession = "Blacksmithing" }))
			assert.are.equal("Stub plan", card.title)
			assert.are.same({ gold = 1 }, d)
			assert.are.equal(c, seen.ctx)
			assert.are.equal("Blacksmithing", seen.args.profession)
			-- replaced later, still resolved at call time
			ns.Profession.plan = function(cc)
				local x = ns.Cards.new(cc, "profession", "Second plan")
				x.sections[1] = { lines = { "stub" } }
				x.sources[1] = { name = "Stub" }
				return x
			end
			local second = Registry.run(c, "profession_plan", ns.Json.object({ profession = "Mining" }))
			assert.are.equal("Second plan", second.title)
		end)

		it("answers with a missing card while the planner is not available", function()
			ns.Profession = ns.Profession or {}
			ns.Profession.plan = nil
			local card = Registry.run(ctx(), "profession_plan", ns.Json.object({ profession = "Blacksmithing" }))
			assert.are.equal("missing", card.kind)
			assert.is_true(ns.Cards.validate(card))
			assert.is_truthy(card.sections[1].lines[1]:find("not available", 1, true))
			ns.Profession = nil
			local card2 = Registry.run(ctx(), "profession_plan", ns.Json.object({ profession = "Blacksmithing" }))
			assert.are.equal("missing", card2.kind)
		end)
	end)

	describe("price_check", function()
		local function rows(card)
			return card.sections[1].table.rows
		end

		local function S_contains(list, value)
			for _, v in ipairs(list or {}) do
				if v == value then
					return true
				end
			end
			return false
		end

		it("prices by name and by id, with unit, source, age and supply", function()
			local card, d = Registry.run(ctx(), "price_check", ns.Json.object({ items = { "bronze bar", "2841" } }))
			assert.are.same({ "Item", "Unit", "Source", "Age", "Supply" }, card.sections[1].table.columns)
			assert.are.equal(1, #rows(card)) -- both name the same item once
			local row = rows(card)[1]
			local entry = ns.Prices.best(prices, data, 2841, helper.NOW)
			assert.are.same({ "Bronze Bar (2841)", ns.Util.money(entry.unit), "synthetic", "1h", "unknown" }, row)
			assert.are.equal(2841, d.items[1].id)
			assert.are.equal(entry.unit, d.items[1].unit)
			assert.are.equal("synthetic", d.items[1].source)
			assert.are.equal(3600, d.items[1].age)
		end)

		it("says when a TSM price is an average, and gives a TSM price no age in the card or the data", function()
			local function check(basis)
				local book = { v = 1, at = helper.NOW, items = {
					{ id = 2841, source = "tsm", unit = 250, at = helper.NOW - 7200, basis = basis } } }
				local card, d = Registry.run(ctx({ data = data, prices = book }), "price_check",
					ns.Json.object({ items = { "bronze bar" } }))
				return rows(card)[1], d.items[1], card
			end
			local row, item = check("market")
			assert.are.same({ "TSM market value", "TSM's last update, asked 2h ago" }, { row[3], row[4] })
			-- the time of a tsm entry is when TSM was asked, so the data gives no age and says what it is instead
			assert.are.same({ id = 2841, name = "Bronze Bar", unit = 250, source = "tsm", basis = "market",
				ageText = "TSM's last update, asked 2h ago", askedAt = helper.NOW - 7200, supply = "unknown" }, item)
			row, item = check("recent")
			assert.are.equal("TSM recent", row[3])
			assert.are.equal("recent", item.basis)
			local card
			row, item, card = check("min")
			assert.are.equal("tsm", row[3])
			assert.is_nil(item.age)
			assert.is_nil(item.at)
			assert.are.equal("min", item.basis)
			for _, w in ipairs(card.warnings) do
				assert.is_nil(w:find("TSM average", 1, true))
			end
			local _, _, averageCard = check("market")
			assert.is_true(S_contains(averageCard.warnings, "1 price is a TSM average, not a listing."))
		end)

		it("warns how many of its prices are more than 7 days old, one warning for all", function()
			local DAY = 86400
			local function check(ages)
				local items = {}
				for id, age in pairs(ages) do
					items[#items + 1] = { id = id, source = "auctionator", unit = 100, at = helper.NOW - age }
				end
				table.sort(items, function(a, b) return a.id < b.id end)
				local card = Registry.run(ctx({ data = data, prices = { v = 1, at = helper.NOW, items = items } }),
					"price_check", ns.Json.object({ items = { "2840", "2841", "2842" } }))
				local found = {}
				for _, w in ipairs(card.warnings) do
					if w:find("days old", 1, true) then
						found[#found + 1] = w
					end
				end
				return found
			end
			assert.are.same({}, check({ [2840] = 7 * DAY, [2841] = 60, [2842] = DAY }))
			assert.are.same({ "1 price is more than 7 days old." }, check({ [2840] = 7 * DAY + 1, [2841] = 60, [2842] = DAY }))
			assert.are.same({ "2 prices are more than 7 days old." },
				check({ [2840] = 200 * DAY, [2841] = 8 * DAY, [2842] = 0 }))
		end)

		it("says 'Order-book depth unknown' unless an entry has a book, and gives a scan action", function()
			local card = Registry.run(ctx(), "price_check", ns.Json.object({ items = { "bronze bar" } }))
			assert.are.equal("Order-book depth unknown.", card.sections[2].lines[1])
			assert.are.equal("scan", card.actions[1].type)
			assert.are.same({ 2841 }, card.actions[1].data.items)
			local book = { v = 1, at = helper.NOW, items = { { id = 2841, source = "scan", unit = 250, at = helper.NOW - 30,
				qty = 3, book = { { unit = 250, qty = 3 }, { unit = 300, qty = 10 } } } } }
			local card2, d2 = Registry.run(ctx({ data = data, prices = book }), "price_check",
				ns.Json.object({ items = { "bronze bar" } }))
			assert.is_nil(card2.sections[2].lines[1]:find("Order%-book depth unknown"))
			assert.are.equal("ok", rows(card2)[1][5])
			assert.are.equal("30s", rows(card2)[1][4])
			assert.are.same({ 2841 }, card2.sections[1].table.items)
			assert.are.equal("ok", d2.items[1].supply)
		end)

		it("shows a client vendor price with 'client data <build>' as the age", function()
			local card = Registry.run(ctx({ data = data }), "price_check", ns.Json.object({ items = { "weak flux" } }))
			assert.are.same({ "Weak Flux (2880)", "1s 00c", "vendor", "client data 1.60.1.70959", "unknown" }, rows(card)[1])
			assert.is_truthy(card.warnings[1]:find("No auction prices yet", 1, true))
		end)

		it("reports an item it cannot find and an item with no price", function()
			local card, d = Registry.run(ctx(), "price_check", ns.Json.object({ items = { "nothing like this", "cruel barb" } }))
			assert.are.same({ "nothing like this", "no match", "-", "-", "-" }, rows(card)[1])
			assert.are.same({ "nothing like this" }, d.unresolved)
			assert.are.equal("no price", rows(card)[2][2]) -- Cruel Barb: not in the book, no vendor
			-- the item of each row (5.1): none for the name that matched nothing
			assert.are.same({ 0, d.items[1].id }, card.sections[1].table.items)
		end)

		it("is valid when nothing resolves", function()
			local card = Registry.run(ctx(), "price_check", ns.Json.object({ items = { "zzz" } }))
			assert.is_true(ns.Cards.validate(card))
			assert.are.equal(0, #card.actions)
		end)

		it("lists a source per price book source used, with the oldest age", function()
			local card = Registry.run(ctx(), "price_check", ns.Json.object({ items = { "bronze bar", "silver bar" } }))
			local found
			for _, s in ipairs(card.sources) do
				if s.name == "Price book: synthetic" then
					found = s
				end
			end
			assert.are.equal(3600, found.age)
		end)
	end)

	describe("character_snapshot", function()
		it("tells what to open when a part is missing, with each part's age", function()
			local card = Registry.run(ctx(), "character_snapshot", ns.Json.object({}))
			local text = table.concat(card.warnings, "\n")
			assert.is_truthy(text:find("Visit a Blacksmithing trainer to read recipe costs.", 1, true))
			assert.is_false(text:find("Open your Blacksmithing window", 1, true) ~= nil)
			local parts
			for _, s in ipairs(card.sections) do
				if s.heading == "Parts" then
					parts = s.table.rows
				end
			end
			assert.are.same({ "character", "0s", "ok" }, parts[1])
		end)

		it("flags a part older than 7 days and a missing recipe capture", function()
			snap.bags.at = helper.NOW - 8 * 86400
			snap.recipes = nil
			local card = Registry.run(ctx(), "character_snapshot", ns.Json.object({}))
			local text = table.concat(card.warnings, "\n")
			assert.is_truthy(text:find("Open your Blacksmithing window so I can see which recipes you know.", 1, true))
			assert.is_truthy(text:find("Snapshot part bags is older than 7 days", 1, true))
		end)

		it("answers with a missing card when there is no snapshot", function()
			local card = Registry.run(ctx({ data = data }), "character_snapshot", ns.Json.object({}))
			assert.are.equal("missing", card.kind)
			assert.is_true(ns.Cards.validate(card))
		end)
	end)

	describe("priceItems", function()
		local function has(list, id)
			for _, v in ipairs(list) do
				if v == id then
					return true
				end
			end
			return false
		end

		it("gives the reagents and plan items of a profession's recipes up to the target, ascending and unique", function()
			local ids = ns.Tools.priceItems(data, "profession_plan", { profession = "blacksmithing", target = 100 })
			assert.is_true(has(ids, 2840)) -- Copper Bar
			assert.is_true(has(ids, 3609)) -- Plans: Copper Chain Vest
			assert.is_false(has(ids, 3860)) -- Mithril Bar: its recipe needs skill 200
			for i = 2, #ids do
				assert.is_true(ids[i - 1] < ids[i])
			end
		end)

		it("leaves out recipes the player already out-levelled when `from` is given", function()
			local all = ns.Tools.priceItems(data, "profession_plan", { profession = "Blacksmithing", target = 100 })
			local fromHigh = ns.Tools.priceItems(data, "profession_plan", { profession = "Blacksmithing", target = 100,
				from = 90 })
			assert.is_true(#fromHigh < #all)
		end)

		-- A scan book holding exactly `ids`.
		local function bookOf(ids)
			local items = {}
			for i, id in ipairs(ids) do
				items[i] = { id = id, source = "scan", unit = 7, at = helper.NOW }
			end
			return { v = 1, at = helper.NOW, items = items }
		end

		describe("covers what the lookup card shows", function()
			local QUERIES = {
				{ query = "copper", kind = "recipe" },
				{ query = "copper" },
				{ query = "2841" },
				{ query = "bronze bar", kind = "item" },
				{ query = "bronze" },
				{ query = "belt" },
				{ query = "copper chain belt" },
				{ query = "the copper" },
			}
			for _, args in ipairs(QUERIES) do
				it(string.format("%s%s", args.query, args.kind and (" (" .. args.kind .. ")") or ""), function()
					local ids = ns.Tools.priceItems(data, "lookup", args)
					local card = ns.Lookup.find(ctx({ data = data, snapshot = snap, prices = bookOf(ids) }), args)
					local inPriced = {}
					for _, id in ipairs(ids) do
						inPriced[id] = true
					end
					local sections = 0
					for _, s in ipairs(card.sections) do
						local isItem = s.lines and s.lines[1] and (s.lines[1]:find("^Quality: ") or s.lines[1]:find("^Item %d"))
						if isItem then
							sections = sections + 1
							local priced = false
							for _, line in ipairs(s.lines) do
								priced = priced or line:find("^Price: ") ~= nil
							end
							assert.is_true(priced, "item section " .. s.heading .. " has no price")
						end
						if s.table and s.table.columns[1] == "Reagent" then
							sections = sections + 1
							for _, row in ipairs(s.table.rows) do
								assert.are_not.equal("no price", row[4], s.heading .. ": " .. row[1])
							end
						end
					end
					for _, a in ipairs(card.actions) do
						if a.type == "scan" then
							for _, id in ipairs(a.data.items) do
								assert.is_true(inPriced[id], "scan id " .. id)
							end
						end
					end
					assert.is_true(sections > 0 or #ids == 0)
				end)
			end

			it("returns ascending unique ids", function()
				local ids = ns.Tools.priceItems(data, "lookup", { query = "copper" })
				assert.is_true(#ids > 0)
				for i = 2, #ids do
					assert.is_true(ids[i - 1] < ids[i])
				end
			end)
		end)

		it("prices the items of the gear card when it is given the snapshot", function()
			local ids = ns.Tools.priceItems(data, "gear_upgrade", { slot = "mainhand" }, snap)
			assert.is_true(#ids > 0)
			local _, d = ns.Gear.upgrades(ctx({ data = data, snapshot = snap }), { slot = "mainhand" })
			local want = {}
			for _, u in ipairs(d.upgrades) do
				want[#want + 1] = u.id
			end
			table.sort(want)
			assert.are.same(want, ids)
			assert.are.same({}, ns.Tools.priceItems(data, "gear_upgrade", { slot = "mainhand" })) -- no snapshot
		end)

		it("resolves price_check items and a recipe lookup's reagents; other tools price nothing", function()
			assert.are.same({ 2841 }, ns.Tools.priceItems(data, "price_check", { items = { "2841" } }))
			-- the recipe's reagent (2840) and the item section the lookup card shows for the same name (2851)
			assert.are.same({ 2840, 2851 }, ns.Tools.priceItems(data, "lookup", { query = "copper chain belt" }))
			assert.are.same({}, ns.Tools.priceItems(data, "what_next", {}))
			assert.are.same({}, ns.Tools.priceItems(data, "gear_upgrade", {}))
			assert.are.same({}, ns.Tools.priceItems(data, "profession_plan", { profession = "Nonsense" }))
		end)
	end)

	describe("parser to tool", function()
		it("accepts the args of every parser example that names one of these tools", function()
			local cases = helper.readJson(ns, "tests/fixtures/parser-cases.json")
			local mine = {}
			for _, n in ipairs(LUA_TOOLS) do
				mine[n] = true
			end
			local checked = 0
			for _, case in ipairs(cases) do
				if case.expect.tool and mine[case.expect.tool] then
					local result = ns.Parser.parse(case.text, data)
					assert.are.equal(case.expect.tool, result.tool, case.text)
					local ok, errors = Registry.validateArgs(result.tool, result.args)
					assert.is_true(ok, case.text .. ": " .. (errors[1] and (errors[1].path .. " " .. errors[1].message) or ""))
					local card = Registry.run(ctx(), result.tool, result.args)
					assert.is_true(ns.Cards.validate(card), case.text)
					assert.are_not.equal("error", card.kind, case.text)
					checked = checked + 1
				end
			end
			assert.is_true(checked >= 25, "checked " .. checked)
		end)
	end)

	describe("on the real data #integration", function()
		local real

		setup(function()
			real = helper.loadData(helper.root .. "/AzerothOracle_Data")
		end)

		it("returns a schema-valid card for every Lua tool", function()
			for _, name in ipairs(LUA_TOOLS) do
				local card = Registry.run(helper.ctx(ns, { data = real, snapshot = snap, prices = prices }), name,
					ns.Json.object(SAMPLE[name]))
				assert.is_true(ns.Cards.validate(card), name)
				assert.are_not.equal("error", card.kind, name)
			end
		end)

		it("answers every parser example that names one of these tools", function()
			local cases = helper.readJson(ns, "tests/fixtures/parser-cases.json")
			for _, case in ipairs(cases) do
				if case.expect.tool and case.expect.tool ~= "profession_plan" and Registry.get(case.expect.tool) then
					local result = ns.Parser.parse(case.text, real)
					local card = Registry.run(helper.ctx(ns, { data = real, snapshot = snap, prices = prices }), result.tool,
						result.args)
					assert.is_true(ns.Cards.validate(card), case.text)
					assert.are_not.equal("error", card.kind, case.text)
				end
			end
		end)

		it("prices the reagents of Blacksmithing recipes up to 225", function()
			local ids = ns.Tools.priceItems(real, "profession_plan", { profession = "Blacksmithing", target = 225 })
			assert.is_true(#ids > 100)
			for i = 2, #ids do
				assert.is_true(ids[i - 1] < ids[i])
			end
		end)
	end)
end)

describe("price_check refs (5.1)", function()
	it("names each priced item once, with its id and quality", function()
		local ns = helper.loadAddon()
		local ctx = helper.ctx(ns, { data = helper.dataMini(),
			snapshot = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json"),
			prices = helper.readJson(ns, "tests/fixtures/price-book-synthetic.json") })
		local card = ns.Registry.run(ctx, "price_check",
			ns.Json.object({ items = { "bronze bar", "2841", "Copper Chain Belt", "no such thing" } }))
		local refs = helper.checkRefs(ns, card)
		assert.are.same({
			{ type = "item", id = 2841, name = "Bronze Bar", quality = 1 },
			{ type = "item", id = 2851, name = "Copper Chain Belt", quality = 2 },
		}, refs)
	end)

	it("has no refs when nothing resolves", function()
		local ns = helper.loadAddon()
		local ctx = helper.ctx(ns, { data = helper.dataMini() })
		local card = ns.Registry.run(ctx, "price_check", ns.Json.object({ items = { "no such thing" } }))
		assert.is_nil(card.refs)
	end)
end)
