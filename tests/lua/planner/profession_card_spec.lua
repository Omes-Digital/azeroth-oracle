local helper = require("tests.lua.helper")

-- Contract 11.3: the profession_plan card on data-mini with the synthetic snapshot (Blacksmithing 95) and price book.
describe("profession_plan card (11.3)", function()
	local ns, data, snap, prices

	before_each(function()
		ns = helper.loadAddon()
		data = helper.dataMini()
		snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
		prices = helper.readJson(ns, "tests/fixtures/price-book-synthetic.json")
	end)

	local function run(args, overrides)
		local fields = { data = data, snapshot = snap, prices = prices }
		for k, v in pairs(overrides or {}) do
			fields[k] = v
		end
		return ns.Registry.run(helper.ctx(ns, fields), "profession_plan", ns.Json.object(args))
	end

	local function section(card, heading)
		for _, s in ipairs(card.sections) do
			if s.heading == heading then
				return s
			end
		end
	end

	local function allText(card)
		local out = { card.title }
		local function add(s)
			for _, l in ipairs(s.lines or {}) do
				out[#out + 1] = l
			end
			for _, row in ipairs(s.table and s.table.rows or {}) do
				out[#out + 1] = table.concat(row, " | ")
			end
			for _, inner in ipairs(s.columns or {}) do
				add(inner)
			end
		end
		for _, s in ipairs(card.sections) do
			add(s)
		end
		return table.concat(out, "\n")
	end

	it("is a valid card with the five sections, both objectives side by side and its data", function()
		local card, d = run({ profession = "Blacksmithing" })
		assert.are.equal("profession", card.kind)
		assert.is_true(ns.Cards.validate(card))
		assert.are.equal("Blacksmithing 95 to 145", card.title)
		local headings = {}
		for _, s in ipairs(card.sections) do
			headings[#headings + 1] = s.heading
		end
		assert.are.same({ "Summary", "Steps", "Shopping list", "Training", "Notes" }, headings)
		for _, h in ipairs({ "Summary", "Steps", "Shopping list" }) do
			local cols = section(card, h).columns
			assert.are.equal(2, #cols, h)
			assert.are.equal("Lowest gold", cols[1].heading)
			assert.are.equal("Fewest crafts", cols[2].heading)
		end
		assert.are.same({ "Skill", "Recipe", "Crafts", "Cost", "Flags" }, section(card, "Steps").columns[1].table.columns)
		assert.are.same({ "Item", "Qty", "Unit", "Source", "Age", "Supply" },
			section(card, "Shopping list").columns[1].table.columns)
		-- data (11.3)
		assert.are.equal(95, d.from)
		assert.are.equal(145, d.to)
		assert.is_true(d.exact)
		assert.is_true(d.gold.feasible and d.crafts.feasible)
		assert.is_true(d.gold.gold <= d.crafts.gold)
		assert.is_true(d.crafts.crafts <= d.gold.crafts)
		assert.is_true(d.gold.range.goldP10 <= d.gold.range.goldP90)
	end)

	it("states the rule, the search, the flags, the exclusions, price ages and the P10 to P90 range", function()
		local card = run({ profession = "Blacksmithing" })
		local text = allText(card)
		assert.is_truthy(text:find("Skill-up rule: classic-linear-v1", 1, true))
		assert.is_truthy(text:find("Search (lowest gold): exact.", 1, true))
		assert.is_truthy(text:find("Gold P10 to P90: ", 1, true))
		assert.is_truthy(text:find("LB C?", 1, true))
		assert.is_truthy(text:find("Left out (Season of Discovery): Fixture Discovery Plate", 1, true))
		assert.is_truthy(text:find("Flags: L? learn skill unverified", 1, true))
		local ages = section(card, "Shopping list").columns[1].table.rows
		assert.is_true(#ages > 0)
		assert.are.equal("1h", ages[1][5])
		-- the item of each row (5.1): the name the row shows is that item's
		local items = section(card, "Shopping list").columns[1].table.items
		assert.are.equal(#ages, #items)
		for i, id in ipairs(items) do
			assert.are.equal(1, (ages[i][1]:find(data.items[id].n, 1, true)), ages[i][1])
		end
		local names = {}
		for _, s in ipairs(card.sources) do
			names[#names + 1] = s.name
		end
		assert.is_truthy(table.concat(names, ";"):find("Prices: synthetic", 1, true))
	end)

	it("offers an Auctionator list with whole quantities and a scan of the priced items", function()
		local card = run({ profession = "Blacksmithing" })
		local list, scan
		for _, a in ipairs(card.actions) do
			if a.type == "auctionator_list" then
				list = a
			elseif a.type == "scan" then
				scan = a
			end
		end
		assert.are.equal("Auctionator", list.requires)
		assert.is_true(#list.data.name <= 60)
		for _, it in ipairs(list.data.items) do
			assert.is_true(it.qty >= 1 and it.qty == math.floor(it.qty), it.name)
		end
		assert.is_true(#scan.data.items >= 1 and #scan.data.items <= 80)
	end)

	-- Each plan's steps carry T from its own shopping list: an item the other plan needs more of than the order
	-- book lists does not make this plan's steps thin.
	it("marks thin supply on each plan's steps from that plan's own quantities", function()
		local BRONZE = "Bronze Bar"
		local function shopRow(card, col)
			for _, row in ipairs(section(card, "Shopping list").columns[col].table.rows) do
				if row[1] == BRONZE then
					return row
				end
			end
		end
		local card = run({ profession = "Blacksmithing" })
		local goldRow, craftsRow = shopRow(card, 1), shopRow(card, 2)
		assert.is_table(goldRow, "the gold plan buys no Bronze Bar")
		assert.is_table(craftsRow, "the crafts plan buys no Bronze Bar")
		local goldQty, craftsQty = tonumber(goldRow[2]), tonumber(craftsRow[2])
		assert.is_true(goldQty + 2 < craftsQty, ("gold %s, crafts %s"):format(goldRow[2], craftsRow[2]))
		local entry
		for _, e in ipairs(prices.items) do
			if e.id == 2841 then
				entry = e
			end
		end
		entry.qty = math.floor((goldQty + craftsQty) / 2)
		card = run({ profession = "Blacksmithing" })
		assert.are.equal("ok", shopRow(card, 1)[6])
		assert.are.equal("thin", shopRow(card, 2)[6])
		local function hasT(flagsText)
			for code in flagsText:gmatch("%S+") do
				if code == "T" then
					return true
				end
			end
			return false
		end
		local steps = section(card, "Steps").columns
		for _, row in ipairs(steps[1].table.rows) do
			assert.is_false(hasT(row[5]), "Lowest gold step " .. row[1] .. " " .. row[2] .. " shows T")
		end
		local craftsT = 0
		for _, row in ipairs(steps[2].table.rows) do
			if hasT(row[5]) then
				craftsT = craftsT + 1
			end
		end
		assert.is_true(craftsT > 0, "no Fewest crafts step shows T")
	end)

	-- Stretch item 1: the shopping list re-priced by walking the order book.
	describe("price impact", function()
		local BRONZE = 2841

		local function bronzeQty(card, col)
			for _, row in ipairs(section(card, "Shopping list").columns[col].table.rows) do
				if row[1] == "Bronze Bar" then
					return tonumber(row[2])
				end
			end
		end

		local function impactLine(card, col)
			for _, l in ipairs(section(card, "Summary").columns[col].lines) do
				if l:find("Price impact", 1, true) then
					return l
				end
			end
		end

		-- Bronze Bar as a scanned commodity at its fixture unit price: `first` units at that price, the rest at
		-- `factor` times it.
		local function scanned(first, factor, deep)
			local unit
			for _, e in ipairs(prices.items) do
				if e.id == BRONZE then
					e.source, e.qty = "scan", first + (deep or 100000)
					e.book = { { unit = e.unit, qty = first }, { unit = e.unit * factor, qty = deep or 100000 } }
					unit = e.unit
				end
			end
			return assert(unit, "the fixture book has no Bronze Bar")
		end

		it("says nothing about impact, and that depth is unknown, when no entry has an order book", function()
			local card, d = run({ profession = "Blacksmithing" })
			assert.is_nil(impactLine(card, 1))
			assert.is_nil(impactLine(card, 2))
			assert.is_nil(d.gold.impact)
			assert.is_truthy(allText(card):find("Order-book depth unknown.", 1, true))
		end)

		it("adds what the whole list costs above the unit prices, per plan, from each plan's own quantities", function()
			local plain = run({ profession = "Blacksmithing" })
			local goldQty, craftsQty = bronzeQty(plain, 1), bronzeQty(plain, 2)
			assert.is_true(goldQty > 2 and craftsQty > goldQty)
			local unit = scanned(1, 3)
			local card, d = run({ profession = "Blacksmithing" })
			assert.is_true(ns.Cards.validate(card))
			-- The plan is chosen at unit prices, so it does not change.
			assert.are.same(section(plain, "Steps").columns, section(card, "Steps").columns)
			-- All but the first bar cost twice the unit price more. The Qty cell is rounded to one decimal.
			for col, qty in ipairs({ goldQty, craftsQty }) do
				local got = (col == 1 and d.gold or d.crafts).impact
				local want = 2 * unit * (qty - 1)
				assert.is_true(math.abs(got - want) <= 2 * unit * 0.051, ("column %d: %s, want %s"):format(col, got, want))
				local line = impactLine(card, col)
				assert.is_truthy(line, "column " .. col .. " has no impact line")
				assert.is_truthy(line:find("Price impact: +" .. ns.Util.money(got), 1, true), line)
				assert.is_truthy(line:find("order book read for 1 of ", 1, true), line)
			end
			assert.is_true(d.crafts.impact > d.gold.impact)
			local text = allText(card)
			assert.is_nil(text:find("Order-book depth unknown.", 1, true))
			assert.is_truthy(text:find("chosen at unit prices", 1, true), text)
		end)

		it("says depth is unknown when the only order book is for an item the plans do not buy", function()
			prices.items[#prices.items + 1] = { id = 990900, source = "scan", unit = 5, at = helper.NOW, qty = 9,
				book = { { unit = 5, qty = 9 } } }
			local card, d = run({ profession = "Blacksmithing" })
			assert.is_nil(d.gold.impact)
			assert.is_nil(impactLine(card, 1))
			assert.is_truthy(allText(card):find("Order-book depth unknown.", 1, true))
		end)

		it("says there is no impact when the cheapest row covers the whole list", function()
			scanned(100000, 3)
			local card, d = run({ profession = "Blacksmithing" })
			assert.are.equal(0, d.gold.impact)
			assert.is_truthy(impactLine(card, 1):find("Price impact: none at these quantities", 1, true), impactLine(card, 1))
		end)

		it("says so when the scanned price levels cover less than the plan needs", function()
			scanned(1, 3, 1)
			local card = run({ profession = "Blacksmithing" })
			local line = impactLine(card, 1)
			assert.is_truthy(line:find("at least", 1, true), line)
			assert.is_truthy(line:find("the scanned price levels cover less than you need for 1 item", 1, true), line)
		end)

		-- A scan keeps 50 price levels but counts everything listed, so the levels can run out while Supply is ok.
		it("does not contradict an ok Supply cell when only the price levels run out", function()
			scanned(1, 3, 1)
			for _, e in ipairs(prices.items) do
				if e.id == BRONZE then
					e.qty = 100000
				end
			end
			local card = run({ profession = "Blacksmithing" })
			for _, row in ipairs(section(card, "Shopping list").columns[1].table.rows) do
				if row[1] == "Bronze Bar" then
					assert.are.equal("ok", row[6])
				end
			end
			local line = impactLine(card, 1)
			assert.is_truthy(line:find("the scanned price levels cover less than you need for 1 item", 1, true), line)
			assert.is_nil(line:find("lists less", 1, true), line)
		end)

		-- A booked item that a vendor sells no dearer is priced at the vendor: nothing is walked for it.
		it("walks nothing, and says depth is unknown, for a booked item a vendor sells at the same price", function()
			for _, e in ipairs(prices.items) do
				if e.id == BRONZE then
					e.source, e.qty = "scan", 100
					e.book = { { unit = e.unit, qty = 1 }, { unit = e.unit * 3, qty = 99 } }
					prices.items[#prices.items + 1] = { id = BRONZE, source = "vendor", unit = e.unit, at = helper.NOW }
					break
				end
			end
			local card, d = run({ profession = "Blacksmithing" })
			assert.is_nil(d.gold.impact)
			assert.is_nil(impactLine(card, 1))
			assert.is_truthy(allText(card):find("Order-book depth unknown.", 1, true))
		end)
	end)

	it("marks TSM averages in the shopping list and counts them in one warning", function()
		-- every scanned price of the book becomes a TSM price: a third each recent, market value and lowest listing
		local basis = { [0] = "recent", "market", "min" }
		for _, e in ipairs(prices.items) do
			if e.source ~= "vendor" then
				e.source, e.qty, e.book = "tsm", nil, nil
				e.basis = basis[e.id % 3]
			end
		end
		assert.is_true(ns.Schema.validate("prices", prices))
		local card = run({ profession = "Blacksmithing" })
		assert.is_true(ns.Cards.validate(card))
		assert.are.equal("profession", card.kind)
		local cells, items, distinct = {}, {}, 0
		for _, s in ipairs(card.sections) do
			for _, inner in ipairs(s.columns or { s }) do
				local t = inner.table
				if t and t.columns[4] == "Source" then
					for _, row in ipairs(t.rows) do
						cells[row[4]] = (cells[row[4]] or 0) + 1
						if row[4] == "TSM recent" or row[4] == "TSM market value" then
							assert.are.equal("TSM's last update", row[5])
							if not items[row[1]] then
								items[row[1]] = true
								distinct = distinct + 1
							end
						end
					end
				end
			end
		end
		-- the plan buys items of all three kinds
		assert.is_truthy(cells["tsm"])
		assert.is_truthy(cells["TSM recent"])
		assert.is_truthy(cells["TSM market value"])
		assert.is_true(distinct >= 2)
		local found = 0
		for _, w in ipairs(card.warnings) do
			if w:find("TSM average", 1, true) then
				found = found + 1
				assert.are.equal(distinct .. " prices are TSM averages, not listings.", w)
			end
		end
		assert.are.equal(1, found)
	end)

	it("warns how many shopping-list prices are more than 7 days old, each item counted once", function()
		local function oldWarnings(card)
			local out = {}
			for _, w in ipairs(card.warnings) do
				if w:find("days old", 1, true) then
					out[#out + 1] = w
				end
			end
			return out
		end
		assert.are.same({}, oldWarnings(run({ profession = "Blacksmithing" })))
		-- every market price of the book was read 8 days ago
		for _, e in ipairs(prices.items) do
			if e.source ~= "vendor" then
				e.at = helper.NOW - 8 * 86400
			end
		end
		local card = run({ profession = "Blacksmithing" })
		assert.are.equal("profession", card.kind)
		local items, distinct = {}, 0
		for _, s in ipairs(card.sections) do
			for _, inner in ipairs(s.columns or { s }) do
				local t = inner.table
				if t and t.columns[4] == "Source" then
					for _, row in ipairs(t.rows) do
						if row[4] ~= "vendor" and row[4] ~= "-" and not items[row[1]] then
							items[row[1]] = true
							distinct = distinct + 1
						end
					end
				end
			end
		end
		assert.is_true(distinct >= 2)
		assert.are.same({ distinct .. " prices are more than 7 days old." }, oldWarnings(card))
	end)

	it("has no such warning when every TSM price is a lowest listing", function()
		for _, e in ipairs(prices.items) do
			if e.source ~= "vendor" then
				e.source, e.qty, e.book, e.basis = "tsm", nil, nil, "min"
			end
		end
		local card = run({ profession = "Blacksmithing" })
		assert.are.equal("profession", card.kind)
		for _, w in ipairs(card.warnings) do
			assert.is_nil(w:find("TSM average", 1, true))
		end
	end)

	it("is the same card twice (seeded simulation)", function()
		local a = ns.Json.encode(run({ profession = "Blacksmithing" }))
		local b = ns.Json.encode(run({ profession = "Blacksmithing" }))
		assert.are.equal(a, b)
	end)

	it("says 'best plan found, not proven cheapest' with the gap when a solve is not exact", function()
		local solve = ns.Optimiser.solve
		ns.Optimiser.solve = function(problem)
			local r, err = solve(problem)
			if r and r.feasible then
				r.exact = false
				r.budgetExhausted = true
				r.lowerBound = r.objective - 500
			end
			return r, err
		end
		local ok, card, d = pcall(run, { profession = "Blacksmithing" })
		ns.Optimiser.solve = solve
		assert.is_true(ok, tostring(card))
		assert.is_true(ns.Cards.validate(card))
		assert.is_false(d.exact)
		local text = allText(card)
		assert.is_truthy(text:find("best plan found, not proven cheapest: at most 5s 00c above the cheapest possible", 1,
			true), text)
	end)

	-- Two unproven solves that each return the other objective's optimal plan: each column must show the plan that
	-- is better on its own objective, keep its solve's lower bound and stay "not proven".
	it("shows in each column the better of the two plans when the solves are not exact", function()
		local solve, evaluate = ns.Optimiser.solve, ns.Optimiser.evaluate
		-- The exact solves give the same two plans the mock below makes each column adopt.
		local plain = run({ profession = "Blacksmithing" })
		local real = {}
		ns.Optimiser.solve = function(problem)
			local other = {}
			for k, v in pairs(problem) do
				other[k] = v
			end
			other.objective = problem.objective == "gold" and "crafts" or "gold"
			local own = assert(solve(problem))
			local r = assert(solve(other))
			real[problem.objective] = own
			local ev = assert(evaluate(problem, r.plan))
			ev.exact = false
			ev.budgetExhausted = true
			ev.lowerBound = own.objective - 500
			ev.work, ev.labelsPeak = r.work, r.labelsPeak
			return ev
		end
		local ok, card, d = pcall(run, { profession = "Blacksmithing" })
		ns.Optimiser.solve = solve
		assert.is_true(ok, tostring(card))
		assert.is_true(ns.Cards.validate(card))
		assert.is_true(real.gold.gold < real.crafts.gold, "the two plans do not differ in gold on this fixture")
		assert.are.equal(real.gold.gold, d.gold.gold)
		assert.are.equal(real.gold.crafts, d.gold.crafts)
		assert.are.equal(real.crafts.crafts, d.crafts.crafts)
		assert.are.equal(real.crafts.gold, d.crafts.gold)
		assert.is_false(d.gold.exact)
		assert.is_false(d.crafts.exact)
		assert.are.equal(real.gold.objective - 500, d.gold.lowerBound)
		local text = allText(card)
		assert.is_truthy(text:find("not proven cheapest: at most 5s 00c above the cheapest possible", 1, true), text)
		-- Steps, shopping list and the simulated ranges belong to the plan the column shows.
		for _, h in ipairs({ "Steps", "Shopping list" }) do
			assert.are.same(section(plain, h).columns, section(card, h).columns, h)
		end
		for col = 1, 2 do
			local a, b = section(plain, "Summary").columns[col].lines, section(card, "Summary").columns[col].lines
			for i = 1, 5 do
				assert.are.equal(a[i], b[i], "Summary column " .. col .. " line " .. i)
			end
		end
	end)

	it("gives a missing card naming the unpriced reagents when nothing is priced", function()
		local card = run({ profession = "Blacksmithing" }, { prices = { v = 1, at = helper.NOW, items = {} } })
		assert.are.equal("missing", card.kind)
		assert.is_true(ns.Cards.validate(card))
		assert.is_truthy(allText(card):lower():find("scan", 1, true))
	end)

	it("gives a missing card, not an error, for an unknown profession or a target below the skill", function()
		for _, args in ipairs({ { profession = "Basket weaving" }, { profession = "Blacksmithing", target = 90 } }) do
			local card = run(args)
			assert.are.equal("missing", card.kind)
			assert.is_true(ns.Cards.validate(card))
		end
	end)
end)

describe("profession_plan refs (5.1)", function()
	it("names crafted items from the steps and reagents from the shopping list", function()
		local ns = helper.loadAddon()
		local ctx = helper.ctx(ns, { data = helper.dataMini(),
			snapshot = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json"),
			prices = helper.readJson(ns, "tests/fixtures/price-book-synthetic.json") })
		local card = ns.Registry.run(ctx, "profession_plan", ns.Json.object({ profession = "Blacksmithing" }))
		local _, byKey = helper.checkRefs(ns, card)
		-- a crafted item named in the Steps table (recipe and item share the name)
		assert.are.same({ type = "item", id = 2857, name = "Runed Copper Belt", quality = 2 },
			byKey["item:Runed Copper Belt"])
		-- reagents of the Shopping list
		assert.are.same({ type = "item", id = 2841, name = "Bronze Bar", quality = 1 }, byKey["item:Bronze Bar"])
		assert.are.same({ type = "item", id = 2840, name = "Copper Bar", quality = 1 }, byKey["item:Copper Bar"])
		for _, r in ipairs(card.refs) do
			assert.are.equal("item", r.type)
		end
	end)
end)
