local helper = require("tests.lua.helper")

-- Contract 11.7 on data-mini, per kind, with the synthetic snapshot (completed quests {166, 94369}; in log 93089;
-- Blacksmithing recipes known: 2660 2661 2662 2663 2666 3320) and the synthetic price book.
describe("Lookup.find", function()
	local ns, data, snap, prices

	before_each(function()
		ns = helper.loadAddon()
		data = helper.dataMini()
		snap = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json")
		prices = helper.readJson(ns, "tests/fixtures/price-book-synthetic.json")
	end)

	local function find(args, overrides)
		local ctx = helper.ctx(ns, overrides or { data = data, snapshot = snap, prices = prices })
		return ns.Lookup.find(ctx, args)
	end

	local function section(card, heading)
		for _, s in ipairs(card.sections) do
			if s.heading == heading then
				return s
			end
		end
	end

	local function hasLine(sec, text)
		for _, l in ipairs(sec.lines or {}) do
			if l:find(text, 1, true) then
				return true
			end
		end
		return false
	end

	local function action(card, kind)
		for _, a in ipairs(card.actions) do
			if a.type == kind then
				return a
			end
		end
	end

	local function actionTypes(card)
		local out = {}
		for i, a in ipairs(card.actions) do
			out[i] = a.type
		end
		return out
	end

	local function sourceNames(card)
		local out = {}
		for _, s in ipairs(card.sources) do
			out[#out + 1] = s.name
		end
		return table.concat(out, "|")
	end

	describe("every card", function()
		it("is a valid lookup card titled with the query, with the coverage line and a data source", function()
			for _, q in ipairs({ { query = "copper" }, { query = "zzzz" }, { query = "2841" }, { query = "rend" } }) do
				local card, d = find(q)
				assert.is_true(ns.Cards.validate(card), q.query)
				assert.are.equal("lookup", card.kind)
				assert.are.equal("Lookup: " .. q.query, card.title)
				local cov = card.sections[#card.sections]
				assert.are.equal("Coverage", cov.heading)
				assert.is_truthy(cov.lines[1]:find("Not covered: other items, quest objectives and texts", 1, true))
				assert.are.equal("Client tables (wago.tools)", card.sources[1].name)
				assert.are.equal(q.query, d.query)
				assert.is_number(d.matches)
			end
		end)

		it("answers with a missing card when the data is absent and never raises", function()
			local card, d = find({ query = "copper" }, { data = false })
			assert.are.equal("missing", card.kind)
			assert.is_true(ns.Cards.validate(card))
			assert.are.equal(0, d.matches)
		end)
	end)

	describe("no match", function()
		it("is a normal card with matches == 0", function()
			local card, d = find({ query = "zzzz" })
			assert.are.equal("lookup", card.kind)
			assert.are.equal(0, d.matches)
			assert.are.equal(0, #d.ids)
			assert.are.equal("No match in the built-in data for 'zzzz'.", card.sections[1].lines[1])
			assert.is_true(ns.Cards.validate(card))
		end)
		it("also for a kind and for an id that exists in no table", function()
			local _, d = find({ query = "999999999", kind = "quest" })
			assert.are.equal(0, d.matches)
		end)
	end)

	describe("matching", function()
		it("ignores case and a leading 'the' on both sides, and takes substrings", function()
			local _, a = find({ query = "the cirrusfly queen", kind = "quest" })
			local _, b = find({ query = "CIRRUSFLY", kind = "quest" })
			assert.are.same({ 92463 }, a.ids)
			assert.are.same({ 92463 }, b.ids)
			local _, c = find({ query = "Cirrusfly Queen", kind = "quest" })
			assert.are.same({ 92463 }, c.ids)
		end)

		it("matches an all-digit query on the id exactly", function()
			local _, d = find({ query = "2841", kind = "item" })
			assert.are.same({ 2841 }, d.ids)
			local _, d2 = find({ query = "284", kind = "item" })
			assert.are.equal(0, d2.matches) -- not a prefix of 2841
		end)

		it("puts exact name matches first, then shorter names, then ids; at most 5 per kind", function()
			local _, d = find({ query = "copper", kind = "item" })
			assert.are.equal(5, #d.ids)
			assert.is_true(d.matches > 5)
			assert.are.equal(2840, d.ids[1] == 2840 and 2840 or d.ids[1]) -- "Copper Bar" is the shortest name
			local _, d2 = find({ query = "bronze bar", kind = "item" })
			assert.are.equal(2841, d2.ids[1]) -- exact
		end)

		it("holds up to 3 matches per kind without a kind, in the order recipe item quest npc spell", function()
			data.quests[995001] = { n = "Copper Quest", lvl = 5, min = 1, side = 0, zone = 12, giver = { npc = 1, name = "X",
				k = "w", map = 0, x = 1, y = 1 } }
			data.npcs[995002] = { n = "Copper Merchant", lo = 5, hi = 5, k = "u", map = 1453, x = 1, y = 1 }
			data.classSpells.WARRIOR[#data.classSpells.WARRIOR + 1] = { level = 2, id = 995003, cost = 1, name = "Copper Fury" }
			local card, d = find({ query = "copper" })
			local kindOf = function(s)
				if s.heading and s.heading:find("%(Blacksmithing%)") then
					return "recipe"
				elseif s.lines and s.lines[1] and (s.lines[1]:find("^Quality") or s.lines[1]:find("^Item ")) then
					return "item"
				elseif s.heading == "Copper Quest" then
					return "quest"
				elseif s.heading == "Copper Merchant" then
					return "npc"
				elseif s.heading == "Class spells" then
					return "spell"
				end
			end
			local order, count = {}, {}
			for _, s in ipairs(card.sections) do
				local k = kindOf(s)
				if k then
					count[k] = (count[k] or 0) + 1
					if order[#order] ~= k then
						order[#order + 1] = k
					end
				end
			end
			assert.are.same({ "recipe", "item", "quest", "npc", "spell" }, order)
			assert.are.equal(3, count.recipe)
			assert.are.equal(3, count.item)
			assert.is_true(d.matches > 3)
			assert.is_true(ns.Cards.validate(card))
		end)
	end)

	describe("recipe", function()
		it("answers 'how do I make X': what it makes, colours, learn source and reagents", function()
			local card, d = find({ query = "copper chain belt", kind = "recipe" })
			assert.are.same({ 2661 }, d.ids)
			local s = card.sections[1]
			assert.are.equal("Copper Chain Belt (Blacksmithing)", s.heading)
			assert.are.equal("Makes: Copper Chain Belt x1", s.lines[1])
			assert.are.equal("Colours: orange below 70, yellow from 70, green from 90, grey at 110", s.lines[2])
			assert.is_true(hasLine(s, "Known")) -- the snapshot has learned 2661
			assert.are.same({ "Reagent", "Qty", "Unit", "Source" }, s.table.columns)
			assert.are.equal("Copper Bar", s.table.rows[1][1])
			assert.are.equal("6", s.table.rows[1][2])
			-- the item of each row (5.1)
			assert.are.equal(#s.table.rows, #s.table.items)
			assert.are.equal(2840, s.table.items[1])
		end)

		it("prices reagents as 11.1 does (market vs client vendor price), with source and age", function()
			local card = find({ query = "rough bronze leggings", kind = "recipe" })
			local row = card.sections[1].table.rows[1] -- 6 Bronze Bar, priced in the synthetic book
			assert.are.equal("Bronze Bar", row[1])
			assert.are.equal(ns.Util.money(ns.Prices.best(prices, data, 2841, helper.NOW).unit), row[3])
			assert.is_truthy(row[4]:find("^synthetic, 1h"))
			-- a vendor reagent that the book prices higher is read from the client table
			local card2 = find({ query = "bronze axe", kind = "recipe" })
			local flux
			for _, r in ipairs(card2.sections[1].table.rows) do
				if r[1] == "Weak Flux" then
					flux = r
				end
			end
			assert.are.equal("1s 00c", flux[3])
			assert.is_truthy(flux[4]:find("vendor, client data 1.60.1.70959", 1, true))
		end)

		it("names a TSM average in the source of a reagent: TSM recent, TSM market value (11.1)", function()
			local function sourceOf(basis)
				local book = { v = 1, at = helper.NOW, items = {
					{ id = 2840, source = "tsm", unit = 77, at = helper.NOW - 60, basis = basis },
				} }
				local card = find({ query = "copper chain belt", kind = "recipe" }, { data = data, prices = book })
				return card.sections[1].table.rows[1]
			end
			assert.are.same({ "Copper Bar", "6", "77c", "TSM recent, TSM's last update" }, sourceOf("recent"))
			assert.are.same({ "Copper Bar", "6", "77c", "TSM market value, TSM's last update" }, sourceOf("market"))
			assert.are.same({ "Copper Bar", "6", "77c", "tsm, TSM's last update" }, sourceOf("min"))
		end)

		it("says 'no price' for an unpriced reagent and works without a book", function()
			local card = find({ query = "copper chain belt", kind = "recipe" }, { data = data })
			assert.are.same({ "Copper Bar", "6", "?", "no price" }, card.sections[1].table.rows[1])
		end)

		it("gives a scan action for the reagent ids", function()
			local card = find({ query = "patterned bronze bracers", kind = "recipe" })
			local a = action(card, "scan")
			assert.are.same({ 2841, 3478 }, a.data.items)
		end)

		it("uses hotfixed colour thresholds", function()
			local card = find({ query = "patterned bronze bracers", kind = "recipe" })
			-- hotfix: g 155 -> 160 (data-mini)
			assert.are.equal("Colours: orange below 125, yellow from 125, green from 142, grey at 160",
				card.sections[1].lines[2])
		end)

		it("uses a captured grey value over the client one", function()
			snap.recipes.bySkillLine[1].known[#snap.recipes.bySkillLine[1].known + 1] = { spell = 2672, difficulty = "yellow",
				grey = 170 }
			local card = find({ query = "patterned bronze bracers", kind = "recipe" })
			assert.is_truthy(card.sections[1].lines[2]:find("grey at 170", 1, true))
		end)

		it("states the learn source by the 11.2 order: trainer, plan, benchmark, What's Training, none", function()
			-- plan item (Copper Chain Vest)
			local plan = find({ query = "copper chain vest", kind = "recipe" })
			local learn
			for _, l in ipairs(plan.sections[1].lines) do
				if l:find("^Learn:") then
					learn = l
				end
			end
			assert.is_truthy(learn:find("plan Plans: Copper Chain Vest, needs skill 30", 1, true))
			assert.is_truthy(learn:find("Vendor Grimand Elmore (Stormwind City)", 1, true))
			assert.is_truthy(learn:find("buy price 1s 00c", 1, true))
			-- benchmark band (Silver Skeleton Key 19666 starts at 75)
			local bm = find({ query = "silver skeleton key", kind = "recipe" })
			assert.is_truthy(table.concat(bm.sections[1].lines, "\n"):find("Learn: benchmark route starts it at skill 75", 1,
				true))
			-- What's Training only (Copper Mace 2737 is not in the route)
			local wt = find({ query = "copper mace", kind = "recipe" })
			local txt = table.concat(wt.sections[1].lines, "\n")
			assert.is_truthy(txt:find("Learn: What's Training data says skill 15, cost 50c, from trainer (secondary)", 1, true))
			assert.is_truthy(sourceNames(wt):find("What's Training data (MIT)", 1, true))
			-- nothing known
			data.professions[164].recipes[2737].wt = nil
			local none = find({ query = "copper mace", kind = "recipe" })
			assert.is_truthy(table.concat(none.sections[1].lines, "\n"):find("Learn: learn skill unverified", 1, true))
			assert.is_nil(sourceNames(none):find("What's Training", 1, true))
			-- trainer capture wins over all of them
			snap.trainer = { bySkillLine = { { skillLine = 164, at = helper.NOW, partial = false, services = {
				{ name = "Copper Chain Vest", spell = 3321, mapped = "tooltip", skillReq = 31, levelReq = 6, cost = 250,
					state = "available" } } } } }
			local tr = find({ query = "copper chain vest", kind = "recipe" })
			assert.is_truthy(table.concat(tr.sections[1].lines, "\n"):find(
				"Learn: trainer, needs skill 31, level 6, cost 2s 50c", 1, true))
		end)

		it("finds a recipe by the id of the item it makes", function()
			local _, d = find({ query = "2865", kind = "recipe" })
			assert.are.same({ 2668 }, d.ids)
		end)

		it("finds a recipe by the name of the item it makes", function()
			data.items[2865].n = "Bronze Leg Guards"
			local _, d = find({ query = "leg guards", kind = "recipe" })
			assert.are.same({ 2668 }, d.ids)
		end)

		it("does not say Known for a recipe the character has not learned", function()
			local card = find({ query = "copper mace", kind = "recipe" })
			assert.is_false(hasLine(card.sections[1], "Known"))
		end)
	end)

	describe("item", function()
		it("shows quality, vendor prices, 'Sold by vendors', used-in recipes and sources", function()
			local card, d = find({ query = "bronze bar", kind = "item" })
			assert.are.same({ 2841 }, d.ids)
			local s = card.sections[1]
			assert.are.equal("Bronze Bar", s.heading)
			assert.are.equal("Quality: Common (item 2841)", s.lines[1])
			assert.is_true(hasLine(s, "Vendor buy price: 2s 00c, sell price: 50c"))
			assert.is_true(hasLine(s, "Used in: "))
			assert.is_true(hasLine(s, "Rough Bronze Leggings"))
			assert.is_false(hasLine(s, "Sold by vendors")) -- not in vendorSold
		end)

		it("tells which items vendors sell and prices from the book with its age", function()
			local card = find({ query = "weak flux", kind = "item" })
			local s = card.sections[1]
			assert.is_true(hasLine(s, "Sold by vendors"))
			assert.are.same({ "Source", "Where", "Detail" }, s.table.columns)
			assert.are.same({ "Vendor", "Stormwind City", "Grimand Elmore" }, s.table.rows[1])
			assert.is_true(hasLine(s, "Price: ")) -- the book or the vendor, with source and age
			assert.is_true(hasLine(s, "(synthetic, 1h)") or hasLine(s, "(vendor, client data 1.60.1.70959)"))
		end)

		it("names a TSM average in the price line of an item: TSM recent, TSM market value (11.1)", function()
			local function priceLine(basis)
				local book = { v = 1, at = helper.NOW, items = {
					{ id = 2841, source = "tsm", unit = 345, at = helper.NOW - 60, basis = basis },
				} }
				local card = find({ query = "bronze bar", kind = "item" }, { data = data, snapshot = snap, prices = book })
				for _, l in ipairs(card.sections[1].lines) do
					if l:find("^Price: ") then
						return l
					end
				end
			end
			assert.are.equal("Price: 3s 45c per item (TSM recent, TSM's last update)", priceLine("recent"))
			assert.are.equal("Price: 3s 45c per item (TSM market value, TSM's last update)", priceLine("market"))
			assert.are.equal("Price: 3s 45c per item (tsm, TSM's last update)", priceLine("min"))
		end)

		it("describes craft, drop (dungeon and rate), quest and vendor sources", function()
			local function rows(q)
				local card = find({ query = q, kind = "item" })
				return card.sections[1].table.rows
			end
			assert.are.same({ { "Craft", "Blacksmithing", "Bronze Axe, yellow 120" } }, rows("2849"))
			assert.are.same({ { "Drop", "Deadmines", "Edwin VanCleef, 30%" } }, rows("5193"))
			assert.are.same({ { "Drop", "Elwynn Forest", "Hogger, 1.5%" } }, rows("2835"))
			assert.are.same({ { "Quest", "Zephras Isle", "The Cirrusfly Queen, level 3" } }, rows("263408"))
			local vendorAndDrop = rows("3609")
			assert.are.same({ "Vendor", "Stormwind City", "Grimand Elmore" }, vendorAndDrop[1])
			assert.are.same({ "Drop", "Elwynn Forest", "Defias Bandit, rate unknown" }, vendorAndDrop[2])
		end)

		it("shows gear facts for gear items", function()
			local card = find({ query = "5193", kind = "item" })
			assert.is_true(hasLine(card.sections[1], "Equips in: back, requires level 19, item level 24"))
		end)

		it("lists at most 10 recipes under 'Used in'", function()
			for i = 1, 14 do
				data.professions[164].recipes[870000 + i] = { n = "Use " .. string.format("%02d", i), y = 1, g = 2, k = 1,
					r = { { 3575, 1 } } }
			end
			local card = find({ query = "3575", kind = "item" })
			local line
			for _, l in ipairs(card.sections[1].lines) do
				if l:find("^Used in:") then
					line = l
				end
			end
			local _, commas = line:gsub(", ", "")
			assert.are.equal(9, commas)
			assert.is_truthy(line:find("and more", 1, true))
		end)

		it("shows an estimated level for an item stored with RequiredLevel 0", function()
			data.gear[999010] = { n = "Fixture Scaled Wand", slot = 15, lvl = 0, ilvl = 40, q = 3, cls = 2, sub = 19 }
			local card = find({ query = "fixture scaled wand", kind = "item" })
			assert.is_true(hasLine(card.sections[1], "requires level ~35, item level 40"))
			data.gear[999010].lvl = 20
			card = find({ query = "fixture scaled wand", kind = "item" })
			assert.is_true(hasLine(card.sections[1], "requires level 20, item level 40"))
		end)

		it("says a real zero-price item cannot be sold, and keeps 'fallback record' for fb records", function()
			data.items[999011] = { n = "Fixture Soulbound Charm", sell = 0, buy = 0, vs = 1, q = 4 }
			local card = find({ query = "fixture soulbound charm", kind = "item" })
			assert.is_true(hasLine(card.sections[1], "No vendor price (cannot be sold to a vendor)"))
			assert.is_false(hasLine(card.sections[1], "fallback record"))
			data.items[999011].fb = true
			card = find({ query = "fixture soulbound charm", kind = "item" })
			assert.is_true(hasLine(card.sections[1], "Vendor prices: not known (fallback record)"))
		end)

		it("calls fallback records unpriced", function()
			data.items[999002] = { n = "Fallback Helm", sell = 0, buy = 0, vs = 0, q = 2, fb = true }
			local card = find({ query = "fallback helm", kind = "item" })
			assert.is_true(hasLine(card.sections[1], "Vendor prices: not known"))
		end)
	end)

	describe("quest", function()
		it("puts a world-position giver on the giver's own map, never in the quest's dungeon zone", function()
			data.quests[950001] = { n = "Fixture: Dungeon Errand", lvl = 20, min = 14, side = 1, zone = 1581,
				giver = { npc = 920003, name = "Fixture Sentinel", k = "w", map = 0, x = -10509, y = 1045 } }
			local card = find({ query = "dungeon errand", kind = "quest" })
			local s = card.sections[1]
			assert.is_true(hasLine(s, "Zone: The Deadmines"))
			local giver
			for _, l in ipairs(s.lines) do
				if l:find("^Giver: ") then
					giver = l
				end
			end
			assert.are.equal("Giver: Fixture Sentinel, world position on map 0 (no map coordinates)", giver)
			assert.is_nil(giver:find("Deadmines", 1, true))
			-- on a dungeon map the dungeon is named, as the npc card does
			data.quests[950001].giver.map = 36
			local s2 = find({ query = "dungeon errand", kind = "quest" }).sections[1]
			assert.is_true(hasLine(s2, "Giver: Fixture Sentinel, world position on map Deadmines (no map coordinates)"))
		end)

		it("shows level, minimum level, side, zone, giver with one-decimal coordinates, rewards", function()
			local card, d = find({ query = "the cirrusfly queen", kind = "quest" })
			assert.are.same({ 92463 }, d.ids)
			local s = card.sections[1]
			assert.are.same({ "Level: 3", "Minimum level: 2", "Side: both factions", "Zone: Zephras Isle",
				"Giver: Fixture Scout, Zephras Isle 40.2, 38.0" }, { s.lines[1], s.lines[2], s.lines[3], s.lines[4],
				s.lines[5] })
			assert.is_true(hasLine(s, "Rewards: Exterminator's Vest, Gardening Pants, Watcher's Mail Chest"))
			assert.is_true(ns.Cards.validate(card))
			assert.is_truthy(sourceNames(card):find("ForeverDB (GPLv3)", 1, true))
		end)

		it("adds a TomTom waypoint for a giver with map coordinates (hundredths of a percent)", function()
			local card = find({ query = "cirrusfly queen", kind = "quest" })
			local a = action(card, "tomtom_waypoint")
			assert.are.equal("TomTom", a.requires)
			assert.are.same({ title = "Fixture Scout", map = 2521, x = 4020, y = 3800 }, a.data)
		end)

		it("puts Show on map before the TomTom waypoint, for the same spot and without `requires`", function()
			local card = find({ query = "cirrusfly queen", kind = "quest" })
			assert.are.same({ "map_show", "tomtom_waypoint" }, actionTypes(card))
			local a = action(card, "map_show")
			assert.are.equal("Show on map: Fixture Scout", a.label)
			assert.is_nil(a.requires)
			assert.are.same({ title = "Fixture Scout", map = 2521, x = 4020, y = 3800 }, a.data)
			assert.are.same(action(card, "tomtom_waypoint").data, a.data)
			assert.are_not.equal(action(card, "tomtom_waypoint").data, a.data) -- two tables, not one shared
			assert.is_true(ns.Cards.validate(card))
		end)

		it("names the item a quest starts from when it has no giver", function()
			local card = find({ query = "red bandanas", kind = "quest" })
			assert.is_true(hasLine(card.sections[1], "Starts from item Fixture Quest Start Letter"))
			assert.is_nil(action(card, "tomtom_waypoint"))
			assert.is_nil(action(card, "map_show"))
		end)

		it("walks the pre and next chain with Done from the completed list", function()
			local card = find({ query = "what comes next", kind = "quest" })
			local chain = section(card, "Chain")
			assert.are.same({ "Step", "Quest", "Lvl", "Done" }, chain.table.columns)
			assert.are.same({
				{ "1", "Fixture: Before What Comes Next", "11", "yes" },
				{ "2", "What Comes Next (this quest)", "13", "no" },
				{ "3", "Fixture: After What Comes Next", "15", "no" },
			}, chain.table.rows)
		end)

		it("shows '?' for Done without completed quests", function()
			snap.quests.completed = nil
			local card = find({ query = "what comes next", kind = "quest" })
			for _, row in ipairs(section(card, "Chain").table.rows) do
				assert.are.equal("?", row[4])
			end
			local card2 = find({ query = "what comes next", kind = "quest" }, { data = data })
			for _, row in ipairs(section(card2, "Chain").table.rows) do
				assert.are.equal("?", row[4])
			end
		end)

		it("follows a chain at most 10 steps each way and survives a cycle", function()
			for i = 1, 14 do
				data.quests[960000 + i] = { n = "Link " .. i, lvl = 5, min = 1, side = 0, zone = 12, giver = { npc = 1,
					name = "X", k = "w", map = 0, x = 1, y = 1 }, pre = i > 1 and (960000 + i - 1) or nil,
					next = i < 14 and (960000 + i + 1) or nil }
			end
			local card = find({ query = "link 7", kind = "quest" })
			local rows = section(card, "Chain").table.rows
			assert.are.equal(14, #rows) -- 6 back + this + 7 forward fits in 10 each way
			data.quests[960001].pre = 960014 -- a loop
			local card2 = find({ query = "link 7", kind = "quest" })
			assert.is_true(ns.Cards.validate(card2))
			assert.is_true(#section(card2, "Chain").table.rows <= 21)
			local card3 = find({ query = "link 1", kind = "quest" })
			assert.is_true(#section(card3, "Chain").table.rows <= 21)
			-- a long chain is cut at 10 steps each way
			for i = 1, 30 do
				data.quests[970000 + i] = { n = "Long " .. i, lvl = 5, min = 1, side = 0, zone = 12, giver = { npc = 1,
					name = "X", k = "w", map = 0, x = 1, y = 1 }, pre = i > 1 and (970000 + i - 1) or nil,
					next = i < 30 and (970000 + i + 1) or nil }
			end
			local card4 = find({ query = "long 15", kind = "quest" })
			assert.are.equal(21, #section(card4, "Chain").table.rows)
		end)

		it("answers 'which prequest do I need for <dungeon>' with the dungeon's quests and their prequest", function()
			local card = find({ query = "the deadmines", kind = "quest" })
			local sec = section(card, "Quests in Deadmines")
			assert.are.same({ "Quest", "Lvl", "Prequest needed" }, sec.table.columns)
			assert.are.same({ "Fixture: Red Bandanas", "20", "none" }, sec.table.rows[1])
			-- 930001 needs 166, which is completed: none
			assert.are.same({ "Fixture: Into the Deadmines", "24", "none" }, sec.table.rows[2])
		end)

		it("names the first quest of the pre chain that is not completed", function()
			snap.quests.completed = { 94369 }
			local card = find({ query = "deadmines", kind = "quest" })
			assert.are.equal("The Defias Brotherhood", section(card, "Quests in Deadmines").table.rows[2][3])
			-- Blackfathom Deeps: 930003 needs 94946 <- 93089 <- 94369 (done): the next one to do is 93089
			local bfd = find({ query = "blackfathom deeps", kind = "quest" })
			local bfdRows = section(bfd, "Quests in Blackfathom Deeps").table.rows
			assert.are.same({ "Fixture: Deep Waters", "24", "What Comes Next" }, bfdRows[1])
		end)

		it("says the completion is unknown when the snapshot has no completed list", function()
			snap.quests.completed = nil
			local card = find({ query = "deadmines", kind = "quest" })
			assert.are.equal("The Defias Brotherhood (completion unknown)",
				section(card, "Quests in Deadmines").table.rows[2][3])
		end)

		it("is found without a kind, and a dungeon with no quests gets a line, not an error", function()
			local card, d = find({ query = "deadmines" })
			assert.is_truthy(section(card, "Quests in Deadmines"))
			assert.is_true(d.matches >= 2)
			data.quests[930001], data.quests[930002] = nil, nil
			local card2 = find({ query = "deadmines", kind = "quest" })
			assert.is_truthy(section(card2, "Quests in Deadmines").lines[1]:find("No quests", 1, true))
			assert.is_true(ns.Cards.validate(card2))
		end)

		it("finds a dungeon's quests by its zone name when the baked `area` is not the id the quests carry", function()
			data.dungeons[36].area = 206 -- the real data: Deadmines is 206, its quests carry 1581
			local card = find({ query = "deadmines", kind = "quest" })
			assert.are.equal(2, #section(card, "Quests in Deadmines").table.rows)
			data.dungeons[36].area = nil
			local card2 = find({ query = "deadmines", kind = "quest" })
			assert.are.equal(2, #section(card2, "Quests in Deadmines").table.rows)
		end)

		it("cuts the dungeon table at 40 quests", function()
			for i = 1, 50 do
				data.quests[980000 + i] = { n = "Dungeon Quest " .. string.format("%02d", i), lvl = 20, min = 10, side = 0,
					zone = 1581, giver = { npc = 1, name = "X", k = "w", map = 0, x = 1, y = 1 } }
			end
			local card = find({ query = "deadmines", kind = "quest" })
			local sec = section(card, "Quests in Deadmines")
			assert.are.equal(40, #sec.table.rows)
			assert.is_truthy(sec.lines[1]:find("Showing 40 of", 1, true))
			assert.is_true(ns.Cards.validate(card))
		end)
	end)

	describe("npc", function()
		it("answers 'where is X' with level, uiMap location, what it sells and gives", function()
			local card, d = find({ query = "grimand elmore", kind = "npc" })
			assert.are.same({ 1416 }, d.ids)
			local s = card.sections[1]
			assert.are.equal("Grimand Elmore", s.heading)
			assert.are.equal("Level 30", s.lines[1])
			assert.are.equal("Location: Stormwind City 51.6, 12.5", s.lines[2])
			assert.is_true(hasLine(s, "Sells 3 items"))
			local a = action(card, "tomtom_waypoint")
			assert.are.same({ title = "Grimand Elmore", map = 1453, x = 5160, y = 1250 }, a.data)
		end)

		it("offers Show on map first, then the TomTom waypoint, with the same data", function()
			local card = find({ query = "grimand elmore", kind = "npc" })
			assert.are.same({ "map_show", "tomtom_waypoint" }, actionTypes(card))
			local a = action(card, "map_show")
			assert.are.equal("Show on map: Grimand Elmore", a.label)
			assert.is_nil(a.requires)
			assert.are.same({ title = "Grimand Elmore", map = 1453, x = 5160, y = 1250 }, a.data)
			assert.is_true(ns.Cards.validate(card))
		end)

		it("clips the Show on map label to 40 characters", function()
			data.npcs[990001] = { n = "Capfix With A Name That Is Far Too Long For A Button", lo = 1, hi = 1, k = "u",
				map = 1453, x = 100, y = 200 }
			local card = find({ query = "capfix with a name", kind = "npc" })
			local a = action(card, "map_show")
			assert.are.equal("Show on map: Capfix With A Name That Is ", a.label)
			assert.are.equal(40, #a.label)
			assert.are.equal("Capfix With A Name That Is Far Too Long For A Button", a.data.title)
			assert.is_true(ns.Cards.validate(card))
		end)

		-- 5.1: a card holds 8 actions. Five NPCs with a spot would be 10; Show on map works for every player, so
		-- the TomTom waypoint is the one that gives way, the last one first.
		it("keeps every Show on map and drops TomTom waypoints, last first, when a card would pass 8 actions", function()
			for i = 1, 5 do
				data.npcs[990000 + i] = { n = "Capfix " .. i, lo = 1, hi = 1, k = "u", map = 1453, x = 100 * i, y = 200 }
			end
			local card = find({ query = "capfix", kind = "npc" })
			assert.are.same({ "map_show", "tomtom_waypoint", "map_show", "tomtom_waypoint", "map_show", "tomtom_waypoint",
				"map_show", "map_show" }, actionTypes(card))
			local shown, waypoints = {}, {}
			for _, a in ipairs(card.actions) do
				local list = a.type == "map_show" and shown or waypoints
				list[#list + 1] = a.data.title
			end
			assert.are.same({ "Capfix 1", "Capfix 2", "Capfix 3", "Capfix 4", "Capfix 5" }, shown)
			assert.are.same({ "Capfix 1", "Capfix 2", "Capfix 3" }, waypoints)
			assert.is_true(ns.Cards.validate(card))
		end)

		it("quests and NPCs on one card: twelve actions become eight, every Show on map kept", function()
			for i = 1, 3 do
				data.npcs[990000 + i] = { n = "Capfix " .. i, lo = 1, hi = 1, k = "u", map = 1453, x = 100 * i, y = 200 }
				data.quests[990000 + i] = { n = "Capfix quest " .. i, lvl = 5, side = 0, zone = 12,
					giver = { npc = 990000 + i, name = "Capfix giver " .. i, k = "u", map = 1453, x = 10 * i, y = 20 } }
			end
			local card = find({ query = "capfix" })
			assert.are.same({ "map_show", "tomtom_waypoint", "map_show", "tomtom_waypoint", "map_show", "map_show",
				"map_show", "map_show" }, actionTypes(card))
			assert.are.equal("Capfix giver 2", card.actions[4].data.title) -- the waypoints left are the first two
			assert.is_true(ns.Cards.validate(card))
		end)

		it("at 8 actions with no TomTom waypoint left to drop, a further action is left out", function()
			-- "copper" matches three recipes (three scan actions); with three quests and three NPCs that is nine
			-- actions that are not TomTom waypoints
			for i = 1, 3 do
				data.npcs[990000 + i] = { n = "Copper" .. i, lo = 1, hi = 1, k = "u", map = 1453, x = 100 * i, y = 200 }
				data.quests[990000 + i] = { n = "Copper" .. i, lvl = 5, side = 0, zone = 12,
					giver = { npc = 990000 + i, name = "Copper giver " .. i, k = "u", map = 1453, x = 10 * i, y = 20 } }
			end
			local card = find({ query = "copper" })
			assert.are.same({ "scan", "scan", "scan", "map_show", "map_show", "map_show", "map_show", "map_show" },
				actionTypes(card))
			assert.are.same({ "Copper giver 1", "Copper giver 2", "Copper giver 3", "Copper1", "Copper2" },
				{ card.actions[4].data.title, card.actions[5].data.title, card.actions[6].data.title,
					card.actions[7].data.title, card.actions[8].data.title })
			assert.is_true(ns.Cards.validate(card))
		end)

		it("counts and names the quests an NPC gives", function()
			local card = find({ query = "fixture watcher", kind = "npc" })
			local s = card.sections[1]
			assert.is_true(hasLine(s, "Gives 5 quests"))
			assert.is_true(hasLine(s, "Quests: Fixture: Deep Waters"))
			assert.is_false(hasLine(s, "and more")) -- five quests are all named
			assert.is_truthy(sourceNames(card):find("ForeverDB", 1, true))
		end)

		it("describes a world position as such, with the dungeon name, and gives no waypoint", function()
			local card = find({ query = "edwin vancleef", kind = "npc" })
			assert.is_true(hasLine(card.sections[1], "Location: world position on map Deadmines"))
			assert.is_nil(action(card, "tomtom_waypoint"))
			assert.is_nil(action(card, "map_show"))
			assert.are.equal("Level 21", card.sections[1].lines[1])
		end)

		it("gives a level range", function()
			local card = find({ query = "defias bandit", kind = "npc" })
			assert.are.equal("Level 9-10", card.sections[1].lines[1])
		end)
	end)

	describe("spell", function()
		it("lists every rank as Class, Spell, Level, Cost", function()
			local card, d = find({ query = "mortal strike", kind = "spell" })
			local s = card.sections[1]
			assert.are.same({ "Class", "Spell", "Level", "Cost" }, s.table.columns)
			assert.are.same({
				{ "Warrior", "Mortal Strike", "48", "3g 30s 00c" },
				{ "Warrior", "Mortal Strike", "54", "4g 00s 00c" },
				{ "Warrior", "Mortal Strike", "60", "4g 90s 00c" },
			}, s.table.rows)
			assert.are.same({ 21551, 21552, 21553 }, { d.ids[1], d.ids[2], d.ids[3] })
			assert.is_truthy(sourceNames(card):find("What's Training data (MIT)", 1, true))
		end)

		it("puts the character's own class first", function()
			data.classSpells.MAGE = { { level = 1, id = 133, cost = 10, name = "Fireball" },
				{ level = 8, id = 7000, cost = 10, name = "Fire Shield" } }
			data.classSpells.WARRIOR[#data.classSpells.WARRIOR + 1] = { level = 40, id = 7001, cost = 10, name = "Fire Stomp" }
			local card = find({ query = "fire", kind = "spell" })
			assert.are.equal("Warrior", card.sections[1].table.rows[1][1])
			snap.character.class = "MAGE"
			local card2 = find({ query = "fire", kind = "spell" })
			assert.are.equal("Mage", card2.sections[1].table.rows[1][1])
		end)

		it("marks a spell only one side or race can learn", function()
			local card = find({ query = "fixture", kind = "spell" })
			local byName = {}
			for _, row in ipairs(card.sections[1].table.rows) do
				byName[row[2]] = true
			end
			assert.is_true(byName["Fixture Alliance Rally (Alliance only)"])
			assert.is_true(byName["Fixture Horde Stomp (Horde only)"])
			assert.is_true(byName["Fixture Orc Fury (race-restricted)"])
		end)

		it("matches a spell id and reads the baked positional rows", function()
			data.classSpells.ROGUE = { { 1, 1752, 10, "Sinister Strike" } }
			local card, d = find({ query = "1752", kind = "spell" })
			assert.are.same({ 1752 }, d.ids)
			assert.are.same({ "Rogue", "Sinister Strike", "1", "10c" }, card.sections[1].table.rows[1])
		end)
	end)

	describe("sections and actions limits", function()
		it("never exceeds 30 sections or 8 actions, even for a broad query", function()
			for i = 1, 20 do
				data.quests[990000 + i] = { n = "Broad Quest " .. i, lvl = 10, min = 1, side = 0, zone = 12, giver = {
					npc = 920001, name = "Fixture Quartermaster", k = "u", map = 2521, x = 455, y = 512 } }
			end
			local card = find({ query = "e" })
			assert.is_true(#card.sections <= 30)
			assert.is_true(#card.actions <= 8)
			assert.is_true(ns.Cards.validate(card))
		end)
	end)

	describe("on the real data #integration", function()
		local real
		setup(function()
			real = helper.loadData(helper.root .. "/AzerothOracle_Data")
		end)

		local function findReal(args)
			return ns.Lookup.find(helper.ctx(ns, { data = real }), args)
		end

		it("answers the dungeon question for the Deadmines, whose baked area differs from the quests' zone", function()
			local card, d = findReal({ query = "the deadmines", kind = "quest" })
			assert.is_true(ns.Cards.validate(card))
			local sec
			for _, s in ipairs(card.sections) do
				if s.heading == "Quests in Deadmines" then
					sec = s
				end
			end
			assert.is_truthy(sec and sec.table, "no dungeon table")
			assert.is_true(#sec.table.rows >= 3)
			assert.is_true(d.matches >= 1)
		end)

		it("answers every kind with a real name", function()
			for _, q in ipairs({ { "copper chain belt", "recipe" }, { "copper bar", "item" }, { "defias brotherhood", "quest" },
				{ "hogger", "npc" }, { "mortal strike", "spell" } }) do
				local card, d = findReal({ query = q[1], kind = q[2] })
				assert.is_true(ns.Cards.validate(card), q[1])
				assert.is_true(d.matches >= 1, q[1])
			end
		end)

		it("reads the baked positional class spell rows", function()
			local card = findReal({ query = "mortal strike", kind = "spell" })
			assert.are.equal("Warrior", card.sections[1].table.rows[1][1])
		end)
	end)
end)

describe("Lookup.find refs (5.1)", function()
	local ns, ctx

	before_each(function()
		ns = helper.loadAddon()
		ctx = helper.ctx(ns, { data = helper.dataMini(),
			snapshot = helper.readJson(ns, "tests/fixtures/snapshot-synthetic.json"),
			prices = helper.readJson(ns, "tests/fixtures/price-book-synthetic.json") })
	end)

	it("a recipe names its spell, the item it makes and its reagents", function()
		local card = ns.Lookup.find(ctx, { query = "Bronze Axe" })
		local refs, byKey = helper.checkRefs(ns, card)
		assert.are.same({ type = "spell", id = 2741, name = "Bronze Axe" }, byKey["spell:Bronze Axe"])
		assert.are.same({ type = "item", id = 2849, name = "Bronze Axe", quality = 2 }, byKey["item:Bronze Axe"])
		assert.are.same({ type = "item", id = 2841, name = "Bronze Bar", quality = 1 }, byKey["item:Bronze Bar"])
		assert.are.same({ type = "item", id = 2880, name = "Weak Flux", quality = 1 }, byKey["item:Weak Flux"])
		assert.are.equal("spell", refs[1].type) -- the recipe section comes first
	end)

	it("an item section names the item itself", function()
		local card = ns.Lookup.find(ctx, { query = "Bronze Bar" })
		local refs = helper.checkRefs(ns, card)
		assert.are.same({ { type = "item", id = 2841, name = "Bronze Bar", quality = 1 } }, refs)
	end)

	it("a class spell names its spell", function()
		local card = ns.Lookup.find(ctx, { query = "Rend" })
		local _, byKey = helper.checkRefs(ns, card)
		assert.are.same({ type = "spell", id = 772, name = "Rend" }, byKey["spell:Rend"])
	end)

	it("quest rewards are named as items", function()
		local data = ctx.data
		local qid, quest
		for id, q in pairs(data.quests) do
			if type(q) == "table" and type(q.rewards) == "table" and #q.rewards > 0 and (not qid or id < qid) then
				qid, quest = id, q
			end
		end
		assert.is_truthy(quest, "data-mini has no quest with rewards")
		local card = ns.Lookup.find(ctx, { query = quest.n })
		local _, byKey = helper.checkRefs(ns, card)
		local reward = quest.rewards[1]
		local name = ns.Gear.itemName(data, reward)
		assert.are.equal(reward, byKey["item:" .. name].id)
	end)

	it("a lookup with no match has no refs", function()
		local card = ns.Lookup.find(ctx, { query = "zzzz nothing here" })
		assert.is_nil(card.refs)
		assert.is_true(ns.Cards.validate(card))
	end)
end)
