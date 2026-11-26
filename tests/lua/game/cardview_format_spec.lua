local S = require("tests.lua.stub.support")

-- The pure text helpers of CardView: money with coin icons, refs as native links, column alignment.

local GOLD, SILVER, COPPER = "|A:coin-gold:12:12:1:0|a", "|A:coin-silver:12:12:1:0|a", "|A:coin-copper:12:12:1:0|a"

describe("CardView text helpers", function()
	local w, CV

	before_each(function()
		w = S.login()
		CV = w.ns.UI.CardView
	end)

	describe("money", function()
		it("draws coins in place of the letters in the planners' three forms", function()
			assert.are.equal("12" .. GOLD .. " 40" .. SILVER .. " 05" .. COPPER, CV.money("12g 40s 05c"))
			assert.are.equal("7" .. SILVER .. " 00" .. COPPER, CV.money("7s 00c"))
			assert.are.equal("40" .. COPPER, CV.money("40c"))
			assert.are.equal("Expected gold: 1" .. GOLD .. " 02" .. SILVER .. " 03" .. COPPER .. " (p10 to p90)",
				CV.money("Expected gold: 1g 02s 03c (p10 to p90)"))
			assert.are.equal("-5" .. COPPER .. ", +40" .. COPPER, CV.money("-5c, +40c"))
			assert.are.equal("Unit: 3" .. SILVER .. " 10" .. COPPER .. ".", CV.money("Unit: 3s 10c."))
		end)

		it("leaves everything that is not a whole money token as it is", function()
			for _, s in ipairs({ "40cm", "a40c", "1.40c", "Level 40", "12g", "12g 40s", "x7s", "7s",
				"7s 00cx", "40c3", "9c9", "", "no money here", "2841", "|cff00ff00" }) do
				assert.are.equal(s, CV.money(s), s)
			end
		end)

		it("works on escaped text: a doubled pipe stays doubled", function()
			assert.are.equal("||40" .. COPPER, CV.money(CV.escape("|40c")))
		end)

		it("isMoney is true only for a whole token", function()
			assert.is_true(CV.isMoney("12g 40s 05c"))
			assert.is_true(CV.isMoney("-40c"))
			assert.is_false(CV.isMoney("12g 40s 05c each"))
			assert.is_false(CV.isMoney("40"))
		end)
	end)

	describe("refs as links", function()
		local look = {
			icon = function(refType, id)
				if refType == "item" and id == 2841 then
					return 133217
				end
				return nil
			end,
			color = function(q)
				return q == 2 and "|cff1eff00" or "|cffffffff"
			end,
		}
		local refs = {
			{ type = "item", id = 2841, name = "Bronze Bar", quality = 1 },
			{ type = "item", id = 2840, name = "Copper Bar", quality = 1 },
			{ type = "item", id = 2851, name = "Copper Chain Belt", quality = 2 },
			{ type = "spell", id = 2661, name = "Copper Chain Belt" },
			{ type = "spell", id = 2660, name = "Rough Sharpening Stone" },
			{ type = "item", id = 99, name = "Bad|Name" },
			{ type = "item", id = 98, name = "Bar" },
		}

		it("a whole-word name becomes the icon and a coloured item link", function()
			local out = CV.decorate("Buy Bronze Bar (2841) x4", CV.refNames(refs), look)
			assert.are.equal("Buy |T133217:14:14:0:0|t |cffffffff|Hitem:2841|h[Bronze Bar]|h|r (2841) x4", out)
		end)

		it("an item without an icon has no texture, a spell takes the spell link colour", function()
			assert.are.equal("|cffffffff|Hitem:2840|h[Copper Bar]|h|r", CV.decorate("Copper Bar", CV.refNames(refs), look))
			assert.are.equal("Learn |cff71d5ff|Hspell:2660|h[Rough Sharpening Stone]|h|r.",
				CV.decorate("Learn Rough Sharpening Stone.", CV.refNames(refs), look))
		end)

		it("longest name first and no overlap; parts of words are not names", function()
			local out = CV.decorate("Copper Chain Belt and Bars, Bar", CV.refNames(refs), look)
			assert.are.equal("|cff1eff00|Hitem:2851|h[Copper Chain Belt]|h|r and Bars, |cffffffff|Hitem:98|h[Bar]|h|r", out)
		end)

		it("the item wins over a spell of the same name, except in a heading where the first ref wins", function()
			local spellFirst = {
				{ type = "spell", id = 2661, name = "Copper Chain Belt" },
				{ type = "item", id = 2851, name = "Copper Chain Belt", quality = 2 },
			}
			assert.is_truthy(CV.decorate("Copper Chain Belt", CV.refNames(spellFirst), look):find("|Hitem:2851|h", 1, true))
			assert.is_truthy(CV.decorate("Copper Chain Belt (Blacksmithing)", CV.refNames(spellFirst, true), look)
				:find("|Hspell:2661|h", 1, true))
		end)

		it("escapes the text around the links and never decorates a name with a pipe", function()
			local out = CV.decorate("|cffff0000 Bronze Bar|r Bad|Name 40c", CV.refNames(refs), look)
			assert.are.equal("||cffff0000 |T133217:14:14:0:0|t |cffffffff|Hitem:2841|h[Bronze Bar]|h|r||r Bad||Name 40"
				.. COPPER, out)
		end)

		it("without refs it is escape and money only", function()
			assert.are.equal("a||b 40" .. COPPER, CV.decorate("a|b 40c", nil, look))
			assert.are.equal("a||b", CV.decorate("a|b", {}, look))
		end)

		it("unknown quality is common white; the client's colour table is used when it is well formed", function()
			assert.are.equal("|cffffffff", CV.qualityColor(nil))
			assert.are.equal("|cffffffff", CV.qualityColor(42))
			assert.are.equal("|cffa335ee", CV.qualityColor(4))
			w.env.ITEM_QUALITY_COLORS[4] = { hex = "|cff123456" }
			assert.are.equal("|cff123456", CV.qualityColor(4))
			w.env.ITEM_QUALITY_COLORS[4] = { hex = "|Hevil|h" }
			assert.are.equal("|cffa335ee", CV.qualityColor(4))
		end)

		it("the default look reads icons through C_Item and C_Spell", function()
			assert.are.equal(133217, CV.refIcon("item", 2841))
			assert.is_nil(CV.refIcon("item", 1))
			assert.are.equal(136241, CV.refIcon("spell", 2660))
			local names = CV.refNames({ { type = "item", id = 2841, name = "Bronze Bar", quality = 2 } })
			local out = CV.decorate("Bronze Bar", names)
			assert.are.equal("|T133217:14:14:0:0|t |cff1eff00|Hitem:2841|h[Bronze Bar]|h|r", out)
		end)
	end)

	describe("column alignment", function()
		it("right-aligns numbers, ranges, deltas and money; text columns stay left", function()
			local columns = { "Skill", "Recipe", "Crafts", "Cost", "Flags", "Delta", "Note" }
			local rows = {
				{ "95-100", "Copper Bar", "5", "1g 00s 00c", "L?", "+12.5", "ok" },
				{ "100", "Bronze Bar", "12.5", "40c", "", "-3", "-" },
				{ "101 - 110", "Tin", "", "-", "T", "+4%", "2" },
			}
			assert.are.same({ "RIGHT", "LEFT", "RIGHT", "RIGHT", "LEFT", "RIGHT", "LEFT" }, CV.columnAlign(columns, rows))
			assert.are.same({ "LEFT" }, CV.columnAlign({ "Empty" }, { { "" }, { "-" } }))
		end)
	end)
end)
