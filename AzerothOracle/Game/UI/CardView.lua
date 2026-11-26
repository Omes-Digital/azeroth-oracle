local _, ns = ...
ns.UI = ns.UI or {}
ns.UI.CardView = ns.UI.CardView or {}
local CardView = ns.UI.CardView

-- Draws a result card (5.1) into a content frame, the way the game draws its own panels: a header (kind icon, title,
-- subtitle, divider), sections with gold headings over a faint rule, tables with a header band, striped rows that
-- highlight on hover and one FontString per cell, a warnings box, the actions as buttons and one grey footer line.
-- Every displayed string has its pipes doubled before anything is added (CardView.decorate), so card text cannot
-- start an escape; items and spells named by `card.refs` become native links, money gets coin icons. Widgets are
-- pooled: Window resets the pool and renders again instead of creating new ones.

local LINE = 14 -- height of one text line
local ROW = 16 -- height of a table row
local GAP = 6
local COLUMN_GAP = 10
local BUTTON_HEIGHT = 22
local ICON = 36
local ITEM_ICON = 14 -- the icon of an item row
local GAUGE = 50 -- width of a row's small bar
local FONT = {
	title = "GameFontNormalLarge",
	heading = "GameFontNormal",
	body = "GameFontHighlight",
	small = "GameFontNormalSmall",
	smallBody = "GameFontHighlightSmall",
	fine = "GameFontDisableSmall",
}
CardView.FONT = FONT

-- Header icons by card kind; every name appears in Blizzard's interface source (see docs/contracts.md 9.6).
CardView.KIND_ICONS = {
	profession = "Interface\\Icons\\INV_SideTab_Professions_c60",
	gear = "Interface\\Icons\\UI_Transmog_ShowEquippedGear",
	whatnext = "Interface\\Icons\\inv_misc_map02",
	training = "Interface\\Icons\\inv_misc_scrollunrolled01",
	lookup = "Interface\\Icons\\inv_misc_spyglass_03",
	price = "Interface\\Icons\\INV_SideTab_Currency_c60",
	snapshot = "Interface\\Icons\\INV_SideTab_Stats_c60",
	answer = "Interface\\Icons\\UI_Chat",
	pending = "Interface\\Icons\\inv_misc_notepicture1c",
	missing = "Interface\\Icons\\Inv_misc_bag_08",
	error = "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew",
	help = "Interface\\Icons\\INV_Misc_QuestionMark",
}
CardView.ALERT_ICON = "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew"
CardView.DIVIDER = "Interface\\Common\\UI-TooltipDivider-Transparent"
CardView.ROW_HIGHLIGHT = "Interface\\QuestFrame\\UI-QuestTitleHighlight"

local function Safe()
	return ns.Safe
end

---------------------------------------------------------------------------------------------------
-- pure helpers

-- WoW shows `||` as one `|`.
function CardView.escape(s)
	return (string.gsub(tostring(s), "|", "||"))
end

-- Pixel widths of the table columns: proportional to the longest cell (3..40 characters), gaps included, the sum
-- is `width`.
function CardView.columnWidths(columns, rows, width)
	local weights, total = {}, 0
	for c = 1, #columns do
		local longest = ns.Util.utf8Len(columns[c])
		for _, row in ipairs(rows) do
			local n = ns.Util.utf8Len(row[c] or "")
			if n > longest then
				longest = n
			end
		end
		weights[c] = math.max(3, math.min(40, longest))
		total = total + weights[c]
	end
	local room = width - COLUMN_GAP * (#columns - 1)
	local widths = {}
	for c = 1, #columns do
		widths[c] = math.max(20, math.floor(room * weights[c] / total))
	end
	return widths
end

-- Money in the planners' format (Util.money: "12g 40s 05c", "7s 00c", "40c") drawn with the coin atlases of
-- Blizzard_MoneyFrame (MoneyFrame.lua:348-350) in place of the letters. Takes text that is already escaped; only
-- whole tokens change: a token preceded by a letter, digit or "." or followed by a letter or digit stays as it is.
local COIN = { g = "coin-gold", s = "coin-silver", c = "coin-copper" }

local function coin(amount, unit)
	-- CreateAtlasMarkup's "|A:%s:%d:%d:%d:%d|a" (Blizzard_SharedXMLBase/TextureUtil.lua:303)
	return amount .. "|A:" .. COIN[unit] .. ":12:12:1:0|a"
end

local function isWordByte(ch)
	return ch ~= "" and (string.find(ch, "^%w") ~= nil or string.byte(ch) >= 128)
end

local function moneyAt(s, i)
	local g, sv, c, e = string.match(s, "^(%d+)g (%d%d)s (%d%d)c()", i)
	if g then
		return e, coin(g, "g") .. " " .. coin(sv, "s") .. " " .. coin(c, "c")
	end
	sv, c, e = string.match(s, "^(%d+)s (%d%d)c()", i)
	if sv then
		return e, coin(sv, "s") .. " " .. coin(c, "c")
	end
	c, e = string.match(s, "^(%d+)c()", i)
	if c then
		return e, coin(c, "c")
	end
	return nil
end

function CardView.money(s)
	local out, last, i, n = {}, 1, 1, #s
	while i <= n do
		local ch = string.sub(s, i, i)
		local before = i > 1 and string.sub(s, i - 1, i - 1) or ""
		if string.find(ch, "^%d") and not isWordByte(before) and before ~= "." then
			local e, drawn = moneyAt(s, i)
			if e and not isWordByte(string.sub(s, e, e)) then
				out[#out + 1] = string.sub(s, last, i - 1)
				out[#out + 1] = drawn
				last, i = e, e
			else
				i = string.find(s, "%D", i) or (n + 1)
			end
		else
			i = i + 1
		end
	end
	out[#out + 1] = string.sub(s, last)
	return table.concat(out)
end

-- Whether a whole cell is one money token.
function CardView.isMoney(s)
	local e = moneyAt(s, (string.find(s, "^%-") and 2 or 1))
	return e ~= nil and e == #s + 1
end

-- Item quality colours: the client's ITEM_QUALITY_COLORS (Blizzard_Colors/Mainline/ColorManager.lua:20-23,
-- `hex` = "|cffrrggbb") when it holds a well-formed entry, else the standard ones.
local QUALITY = {
	[0] = "|cff9d9d9d", [1] = "|cffffffff", [2] = "|cff1eff00", [3] = "|cff0070dd", [4] = "|cffa335ee",
	[5] = "|cffff8000", [6] = "|cffe6cc80", [7] = "|cff00ccff",
}
CardView.SPELL_COLOR = "|cff71d5ff"

function CardView.qualityColor(quality)
	local fallback = QUALITY[quality] or QUALITY[1]
	local colors = Safe().global("ITEM_QUALITY_COLORS")
	local entry = type(colors) == "table" and type(quality) == "number" and colors[quality]
	local hex = type(entry) == "table" and entry.hex
	if type(hex) == "string" and string.find(hex, "^|c%x%x%x%x%x%x%x%x$") then
		return hex
	end
	return fallback
end

-- The icon file id of a ref, or nil: C_Item.GetItemIconByID / C_Spell.GetSpellTexture (both documented).
function CardView.refIcon(refType, id)
	local fn = refType == "item" and Safe().api("C_Item", "GetItemIconByID")
		or refType == "spell" and Safe().api("C_Spell", "GetSpellTexture") or nil
	if not fn then
		return nil
	end
	local icon = Safe().read("ref.icon", fn, id)
	if type(icon) == "number" and icon >= 1 and icon == math.floor(icon) then
		return icon
	end
	return nil
end

local DEFAULT_LOOK = {
	icon = function(refType, id)
		return CardView.refIcon(refType, id)
	end,
	color = function(quality)
		return CardView.qualityColor(quality)
	end,
}

-- A native link for a ref: the icon, then "[name]" as |Hitem:<id>|h or |Hspell:<id>|h in the quality colour (items)
-- or the spell link colour (spells).
function CardView.link(ref, look)
	look = look or DEFAULT_LOOK
	local icon = look.icon and look.icon(ref.type, ref.id)
	local prefix = ""
	if type(icon) == "number" and icon >= 1 and icon == math.floor(icon) then
		prefix = "|T" .. icon .. ":14:14:0:0|t " -- CreateSimpleTextureMarkup's form (TextureUtil.lua:310)
	end
	local color = ref.type == "spell" and CardView.SPELL_COLOR or look.color(ref.quality)
	return prefix .. color .. "|H" .. ref.type .. ":" .. ref.id .. "|h[" .. ref.name .. "]|h|r"
end

local function usableRef(ref)
	return type(ref) == "table" and (ref.type == "item" or ref.type == "spell") and ns.Util.isInteger(ref.id)
		and ref.id >= 1 and type(ref.name) == "string" and ref.name ~= ""
		and not string.find(ref.name, "[|%[%]%z\1-\31]")
end

-- The refs of a card as a list of { name, ref }, longest name first. One ref per name: an item wins over a spell
-- of the same name (a recipe and its product), except in a heading, where the first ref of the card wins.
function CardView.refNames(refs, heading)
	local byName, order = {}, {}
	for _, ref in ipairs(refs or {}) do
		if usableRef(ref) then
			local have = byName[ref.name]
			if not have then
				byName[ref.name] = ref
				order[#order + 1] = ref.name
			elseif not heading and have.type == "spell" and ref.type == "item" then
				byName[ref.name] = ref
			end
		end
	end
	local list = {}
	for i, name in ipairs(order) do
		list[i] = { name = name, ref = byName[name], index = i }
	end
	table.sort(list, function(a, b)
		if #a.name ~= #b.name then
			return #a.name > #b.name
		end
		return a.index < b.index
	end)
	return list
end

-- Card text as the player sees it: pipes doubled, whole-word ref names as native links (longest first, never
-- overlapping), money tokens with coin icons. `names` from CardView.refNames; `look` gives icons and colours
-- (tests pass their own).
function CardView.decorate(text, names, look)
	text = tostring(text)
	if not names or #names == 0 then
		return CardView.money(CardView.escape(text))
	end
	local spans = {}
	local function free(s, e)
		for _, span in ipairs(spans) do
			if s <= span.e and e >= span.s then
				return false
			end
		end
		return true
	end
	for _, entry in ipairs(names) do
		local name = entry.name
		if #name <= #text then
			local from = 1
			while true do
				local s, e = string.find(text, name, from, true)
				if not s then
					break
				end
				local before = s > 1 and string.sub(text, s - 1, s - 1) or ""
				local after = string.sub(text, e + 1, e + 1)
				if not isWordByte(before) and not isWordByte(after) and free(s, e) then
					spans[#spans + 1] = { s = s, e = e, ref = entry.ref }
				end
				from = e + 1
			end
		end
	end
	if #spans == 0 then
		return CardView.money(CardView.escape(text))
	end
	table.sort(spans, function(a, b)
		return a.s < b.s
	end)
	local out, pos = {}, 1
	for _, span in ipairs(spans) do
		out[#out + 1] = CardView.money(CardView.escape(string.sub(text, pos, span.s - 1)))
		out[#out + 1] = CardView.link(span.ref, look)
		pos = span.e + 1
	end
	out[#out + 1] = CardView.money(CardView.escape(string.sub(text, pos)))
	return table.concat(out)
end

-- "RIGHT" for a table column whose non-empty cells are all numbers, levels, ranges, deltas or money; else "LEFT".
local NUMERIC = { "^[%+%-]?%d[%d%.,]*%%?$", "^%d+ ?%- ?%d+$", "^[%+%-]?%d[%d%.]* to [%+%-]?%d[%d%.]*$" }
local NEUTRAL = { [""] = true, ["-"] = true, ["?"] = true }

local function numericCell(cell)
	for _, pattern in ipairs(NUMERIC) do
		if string.find(cell, pattern) then
			return true
		end
	end
	return CardView.isMoney(cell) or CardView.isMoney((string.gsub(cell, "^[%+%-]", "")))
end

function CardView.columnAlign(columns, rows)
	local out = {}
	for c = 1, #columns do
		local numbers = 0
		local right = true
		for _, row in ipairs(rows) do
			local cell = ns.Util.trim(row[c] or "")
			if not NEUTRAL[cell] then
				if numericCell(cell) then
					numbers = numbers + 1
				else
					right = false
					break
				end
			end
		end
		out[c] = (right and numbers > 0) and "RIGHT" or "LEFT"
	end
	return out
end

---------------------------------------------------------------------------------------------------
-- tooltips (GameTooltip: SetOwner, SetText, AddLine, Show, Hide as Blizzard_FriendsFrame/Camelot/FriendsFrame.lua
-- 420-422 and 1021, Blizzard_UIPanels_Game/Camelot/PaperDollFrame.lua:1478 call them). Callers pass display text:
-- anything that came from a card is escaped first.

function CardView.tooltip(owner, title, lines, anchor)
	local tip = Safe().global("GameTooltip")
	if type(tip) ~= "table" then
		return false
	end
	tip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
	tip:SetText(title, 1, 1, 1)
	for _, line in ipairs(lines or {}) do
		tip:AddLine(line, nil, nil, nil, true)
	end
	tip:Show()
	return true
end

function CardView.hideTooltip()
	local tip = Safe().global("GameTooltip")
	if type(tip) == "table" then
		tip:Hide()
	end
end

-- OnEnter shows `title` and `lines`, OnLeave hides the tooltip. Works on disabled buttons too. `anchor` defaults to
-- "ANCHOR_RIGHT"; "ANCHOR_LEFT" as Blizzard_CharacterCreate/Camelot/Blizzard_CharacterCreate.lua:1054.
function CardView.attachTooltip(widget, title, lines, anchor)
	widget:SetScript("OnEnter", function(self)
		CardView.tooltip(self, title, lines, anchor)
	end)
	widget:SetScript("OnLeave", function()
		CardView.hideTooltip()
	end)
	if widget:GetObjectType() == "Button" then
		widget:SetMotionScriptsWhileDisabled(true)
	end
end

-- Whether an action's button is shown (5.1: an action whose addon or adapter is not available is hidden).
function CardView.actionVisible(action)
	local t = action.type
	if t == "auctionator_list" then
		local adapter = ns.Adapters and ns.Adapters.Auctionator
		return Safe().isAddOnLoaded("Auctionator") and type(adapter) == "table"
			and type(adapter.available) == "function" and adapter.available() == true
	elseif t == "map_show" then
		local adapter = ns.Adapters and ns.Adapters.Map
		return type(adapter) == "table" and type(adapter.available) == "function" and adapter.available() == true
	elseif t == "tomtom_waypoint" then
		local tomtom = Safe().addon("TomTom")
		return Safe().isAddOnLoaded("TomTom") and tomtom ~= nil and type(tomtom.AddWaypoint) == "function"
	elseif t == "scan" then
		return type(ns.Scan) == "table" and type(ns.Scan.start) == "function"
	end
	return true
end

function CardView.visibleActions(card)
	local out = {}
	for _, action in ipairs(card.actions or {}) do
		if CardView.actionVisible(action) then
			out[#out + 1] = action
		end
	end
	return out
end

-- The Cancel button of a waiting card (9.6, 9.8). It is drawn after the card's own actions and is no action of the
-- card (5.1): nothing stores or sends it. Only the card of the question that still waits gets it, so a card of
-- kind `pending` that came by paste, or whose question was answered or dropped, has none.
CardView.CANCEL = { type = "cancel_question", label = "Cancel" }

-- The Help card's own button, drawn the same way and no action of the card either: it brings the first steps
-- back to Home (9.8).
CardView.FIRST_STEPS = { type = "first_steps", label = "Show the first steps" }

function CardView.isHelp(card)
	return card.kind == "help" and card.title == ns.Slash.HELP_TITLE
end

function CardView.waitingId(card)
	if card.kind ~= "pending" then
		return nil
	end
	for _, action in ipairs(card.actions or {}) do
		if action.type == "load_answer" and type(action.data) == "table" and ns.Ask.waiting(action.data.id) then
			return action.data.id
		end
	end
	return nil
end

---------------------------------------------------------------------------------------------------
-- clicks. ask_reload and load_answer reach ReloadUI from here and only from here (see Ask.lua).

function CardView.activate(action)
	local t, data = action.type, action.data
	if t == "ask_reload" then
		return ns.Ask.submit(data.question)
	elseif t == "load_answer" then
		return ns.Ask.loadAnswer(data.id)
	elseif t == "open_companion" then
		return ns.Ask.openCompanion(data.question)
	elseif t == "copy" then
		return ns.UI.CopyBox.showCopy(data.text, action.label)
	elseif t == "fill" then
		return ns.UI.Window.fill(data.text) -- runs nothing: Enter or a click on Ask sends it
	elseif t == CardView.CANCEL.type then
		return ns.Ask.cancel()
	elseif t == CardView.FIRST_STEPS.type then
		return ns.UI.Window.firstSteps()
	end
	local ok, err = pcall(function()
		if t == "scan" then
			ns.Scan.start(data.items)
		elseif t == "auctionator_list" then
			ns.Adapters.Auctionator.createList(data.name, data.items)
		elseif t == "map_show" then
			ns.Adapters.Map.show(data.map, data.x / 10000, data.y / 10000, data.title)
		elseif t == "tomtom_waypoint" then
			Safe().addon("TomTom"):AddWaypoint(data.map, data.x / 10000, data.y / 10000, { title = data.title })
		end
	end)
	if not ok then
		Safe().say("that action failed: " .. tostring(err))
	end
end


---------------------------------------------------------------------------------------------------
-- links: a frame with hyperlinks enabled shows the game's own tooltip for an item or spell link, hides it on leave,
-- and hands a click to SetItemRef, the chat frame's handler (shift-click inserts the link into chat). Only the links
-- this file makes (`item:<id>`, `spell:<id>`) are acted on. Blizzard does the same in QuestInfo.lua:101-104 and
-- Blizzard_ObjectiveTrackerShared.lua:311-312. What goes to chat is the client's own link for the id
-- (C_Item.GetItemInfo's second return, C_Spell.GetSpellLink; both documented), never the name a card gave it: a
-- pasted card may label an id with another item's name (5.1).

local function ownLink(link)
	return type(link) == "string" and (string.find(link, "^item:%d+$") or string.find(link, "^spell:%d+$")) ~= nil
end

function CardView.linkEnter(owner, link)
	local tip = Safe().global("GameTooltip")
	if not ownLink(link) or type(tip) ~= "table" then
		return false
	end
	tip:SetOwner(owner, "ANCHOR_CURSOR")
	tip:SetHyperlink(link)
	tip:Show()
	return true
end

-- The client's link text for one of our links; while the client has no record of the id, a link that names the id.
local function clientLink(link)
	local kind, id = string.match(link, "^(%a+):(%d+)$")
	local found
	if kind == "item" then
		local info = Safe().api("C_Item", "GetItemInfo")
		if info then
			local _, itemLink = Safe().read("ref.link", info, tonumber(id))
			found = itemLink
		end
	else
		local spellLink = Safe().api("C_Spell", "GetSpellLink")
		found = spellLink and Safe().read("ref.link", spellLink, tonumber(id)) or nil
	end
	-- taken only when it is a link to this very id
	if type(found) == "string" and string.find(found, "|H" .. link .. "[:|]") then
		return found
	end
	return "|H" .. link .. "|h[" .. link .. "]|h"
end

function CardView.linkClick(owner, link, _, button)
	local setItemRef = Safe().api(nil, "SetItemRef")
	if not ownLink(link) or not setItemRef then
		return false
	end
	local ok, err = pcall(setItemRef, link, clientLink(link), button, owner)
	if not ok then
		Safe().say("that link failed: " .. tostring(err))
	end
	return ok
end

function CardView.enableLinks(frame)
	frame:SetHyperlinksEnabled(true)
	frame:SetScript("OnHyperlinkEnter", function(self, link)
		CardView.linkEnter(self, link)
	end)
	frame:SetScript("OnHyperlinkLeave", function()
		CardView.hideTooltip()
	end)
	frame:SetScript("OnHyperlinkClick", function(self, link, text, button)
		CardView.linkClick(self, link, text, button)
	end)
end

---------------------------------------------------------------------------------------------------
-- pool of FontStrings, textures, table rows and buttons

local Pool = {}
Pool.__index = Pool

function CardView.newPool(parent)
	CardView.enableLinks(parent)
	return setmetatable({ parent = parent, fontStrings = {}, textures = {}, rows = {}, buttons = {}, checks = {},
		gauges = {}, nText = 0, nTexture = 0, nRow = 0, nButton = 0, nCheck = 0 }, Pool)
end

function Pool:reset()
	for i = 1, self.nText do
		local fs = self.fontStrings[i]
		fs:Hide()
		fs:ClearAllPoints()
		fs:SetText("")
	end
	for i = 1, self.nTexture do
		local tex = self.textures[i]
		tex:Hide()
		tex:ClearAllPoints()
	end
	for i = 1, self.nRow do
		local row = self.rows[i]
		row:Hide()
		row:ClearAllPoints()
		for _, cell in ipairs(row.cells) do
			cell:Hide()
			cell:SetText("")
		end
		row.icon:Hide()
		row.item = nil
	end
	self.gauges = {}
	for i = 1, self.nButton do
		local btn = self.buttons[i]
		btn:Hide()
		btn:ClearAllPoints()
		btn:SetScript("OnClick", nil)
	end
	for i = 1, self.nCheck do
		local check = self.checks[i]
		check:Hide()
		check:ClearAllPoints()
		check:SetScript("OnClick", nil)
		check.row = nil
	end
	for i = 1, self.nRow do
		self.rows[i]:SetAlpha(1)
	end
	self.nText, self.nTexture, self.nRow, self.nButton, self.nCheck = 0, 0, 0, 0, 0
end

-- A tick box (CheckButton with UICheckButtonTemplate, Blizzard_SharedXML/Shared/Button/CheckButtonTemplates.xml:50).
function Pool:check()
	self.nCheck = self.nCheck + 1
	local check = self.checks[self.nCheck]
	if not check then
		check = CreateFrame("CheckButton", nil, self.parent, "UICheckButtonTemplate")
		check:SetSize(18, 18)
		self.checks[self.nCheck] = check
	end
	check:Show()
	return check
end

-- For specs: the tick boxes on screen.
function Pool:ticks()
	local out = {}
	for i = 1, self.nCheck do
		out[i] = self.checks[i]
	end
	return out
end

-- For specs: the table rows on screen.
function Pool:rowList()
	local out = {}
	for i = 1, self.nRow do
		out[i] = self.rows[i]
	end
	return out
end

local function setupText(fs, font)
	fs:SetFontObject(font)
	fs:SetJustifyH("LEFT")
	fs:SetJustifyV("TOP")
	fs:SetTextColor(1, 1, 1)
	fs:SetSpacing(0)
	fs:Show()
	return fs
end

function Pool:text(font)
	self.nText = self.nText + 1
	local fs = self.fontStrings[self.nText]
	if not fs then
		fs = self.parent:CreateFontString(nil, "ARTWORK", font)
		self.fontStrings[self.nText] = fs
	end
	return setupText(fs, font)
end

function Pool:texture(layer)
	self.nTexture = self.nTexture + 1
	local tex = self.textures[self.nTexture]
	if not tex then
		tex = self.parent:CreateTexture(nil, "BACKGROUND")
		self.textures[self.nTexture] = tex
	end
	tex:SetDrawLayer(layer or "BACKGROUND")
	tex:SetTexCoord(0, 1, 0, 1)
	tex:SetVertexColor(1, 1, 1, 1)
	tex:Show()
	return tex
end

-- A table row: a Button (so it highlights on hover) with hyperlinks enabled and its own cell FontStrings.
function Pool:row()
	self.nRow = self.nRow + 1
	local row = self.rows[self.nRow]
	if not row then
		row = CreateFrame("Button", nil, self.parent)
		row:SetHeight(ROW)
		row:SetHighlightTexture(CardView.ROW_HIGHLIGHT, "ADD")
		row.stripe = row:CreateTexture(nil, "BACKGROUND")
		row.stripe:SetAllPoints()
		-- the icon of the item the row is about (9.8); a file id from the client, as Blizzard_PVPUI.lua:2604-2605
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(ITEM_ICON, ITEM_ICON)
		row.icon:SetPoint("LEFT", row, "LEFT", 0, 0)
		row.icon:Hide()
		row.cells = {}
		CardView.enableLinks(row)
		self.rows[self.nRow] = row
	end
	row:Show()
	return row
end

-- Cell c of a pooled row (each row keeps its own cells).
function Pool.cell(_, row, c)
	local fs = row.cells[c]
	if not fs then
		fs = row:CreateFontString(nil, "ARTWORK", FONT.body)
		row.cells[c] = fs
	end
	return setupText(fs, FONT.body)
end

function Pool:button()
	self.nButton = self.nButton + 1
	local btn = self.buttons[self.nButton]
	if not btn then
		btn = CreateFrame("Button", nil, self.parent, "UIPanelButtonTemplate")
		btn:SetHeight(BUTTON_HEIGHT)
		self.buttons[self.nButton] = btn
	end
	btn:Show()
	return btn
end

---------------------------------------------------------------------------------------------------
-- drawing. Each draw function takes a render state `r` (pool, card, ref names, cache), the left edge x, the top y
-- (positive downwards) and the width, and returns the new y.

local GOLD = { 1, 0.82, 0 }
local WHITE = { 1, 1, 1 }
local GREY = { 0.62, 0.62, 0.62 }
local GREEN = { 0.25, 1, 0.25 }
local ORANGE = { 1, 0.65, 0.25 }

-- Display text of one card string (escaped, links, money). Cells repeat a lot, so results are cached per render.
-- `own` is the item of the row the text stands in: a link to it gets no icon, the row draws that one itself.
local function shown(r, str, heading, own)
	local key = (heading and "h\1" or own and (own .. "\1") or "t\1") .. str
	local out = r.cache[key]
	if not out then
		local look = own and {
			color = DEFAULT_LOOK.color,
			icon = function(refType, id)
				if refType == "item" and id == own then
					return nil
				end
				return DEFAULT_LOOK.icon(refType, id)
			end,
		} or nil
		out = CardView.decorate(str, heading and r.headingNames or r.names, look)
		r.cache[key] = out
	end
	return out
end

local function text(r, x, y, width, display, font, color, spacing)
	local fs = r.pool:text(font)
	fs:SetWidth(width)
	fs:SetWordWrap(true)
	if spacing then
		fs:SetSpacing(spacing)
	end
	fs:SetPoint("TOPLEFT", r.pool.parent, "TOPLEFT", x, -y)
	fs:SetText(display)
	if color then
		fs:SetTextColor(color[1], color[2], color[3])
	end
	return y + math.max(LINE, fs:GetStringHeight()) + 2, fs
end

local function band(r, x, y, width, height, red, green, blue, alpha)
	local tex = r.pool:texture("BACKGROUND")
	tex:SetColorTexture(red, green, blue, alpha)
	tex:SetPoint("TOPLEFT", r.pool.parent, "TOPLEFT", x, -y)
	tex:SetSize(width, height)
	return tex
end

-- A small bar (9.8): a dark track and a gold fill of `value` percent, both plain textures. Nothing moves.
local function gauge(r, kind, value, x, y, width, height)
	band(r, x, y, width, height, 0, 0, 0, 0.5)
	local fill = r.pool:texture("ARTWORK")
	fill:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.85)
	fill:SetPoint("TOPLEFT", r.pool.parent, "TOPLEFT", x, -y)
	local filled = math.floor(width * value / 100)
	fill:SetSize(math.max(filled, 1), height)
	if filled < 1 then
		fill:Hide()
	end
	r.pool.gauges[#r.pool.gauges + 1] = { kind = kind, value = value, fill = fill }
end

local function wholeIn(v, low, high)
	return type(v) == "number" and v >= low and v <= high and v == math.floor(v)
end

-- The game's own tooltip of the item a row is about; under it the full row, when the cells cut it.
local function itemTooltip(row, id, lines)
	row:SetScript("OnEnter", function(self)
		if not CardView.linkEnter(self, "item:" .. id) or not lines then
			return
		end
		local tip = Safe().global("GameTooltip")
		for _, line in ipairs(lines) do
			tip:AddLine(line, nil, nil, nil, true)
		end
		tip:Show()
	end)
	row:SetScript("OnLeave", function()
		CardView.hideTooltip()
	end)
end

-- The full row for the tooltip of a row whose text the cells cut.
local function rowTooltip(r, tbl, cells)
	local lines = {}
	for c, name in ipairs(tbl.columns) do
		local value = cells[c] or ""
		if value ~= "" then
			lines[#lines + 1] = "|cffffd100" .. CardView.escape(name) .. ":|r " .. shown(r, value)
		end
	end
	return lines
end

-- Which steps get a tick box (9.8): the rows of the Steps tables of a profession plan, and of a what-next card or
-- a guide check every table row and the lines of "Turn in". Returns the heading the ticks are kept under, or nil.
local TICK_WIDTH = 20

function CardView.tickHeading(card, section, parent)
	if card.kind == "profession" then
		return parent and parent.heading == "Steps" and section.table and ("Steps/" .. tostring(section.heading)) or nil
	elseif card.kind == "whatnext" then
		if section.table or section.heading == "Turn in" then
			return tostring(section.heading)
		end
	end
	return nil
end

-- A tick box at (x, y) for the step `step` under `heading`; `faint` is drawn fainter while it is ticked.
local function tickBox(r, x, y, heading, step, faint)
	local Feel = ns.UI.Feel
	local key = Feel.tickKey(r.card, heading, step)
	local check = r.pool:check()
	check:SetPoint("TOPLEFT", r.pool.parent, "TOPLEFT", x, -y)
	check:SetChecked(Feel.ticked(key))
	check.row = faint
	faint:SetAlpha(check:GetChecked() and 0.5 or 1)
	check:SetScript("OnClick", function(self)
		Feel.setTick(key, self:GetChecked())
		Feel.click()
		faint:SetAlpha(self:GetChecked() and 0.5 or 1)
	end)
end

local function drawTable(r, x, y, width, tbl, tick)
	if tick then
		x, width = x + TICK_WIDTH, width - TICK_WIDTH
	end
	-- optional, one entry a row (5.1): the item a row is about, and a share drawn as a small bar at the row's end
	local items = type(tbl.items) == "table" and tbl.items or nil
	local shares = type(tbl.shares) == "table" and tbl.shares or nil
	local pad = items and (ITEM_ICON + 3) or 0
	local full = width
	width = width - pad - (shares and (GAUGE + COLUMN_GAP) or 0)
	local widths = CardView.columnWidths(tbl.columns, tbl.rows, width)
	local align = CardView.columnAlign(tbl.columns, tbl.rows)
	band(r, x, y, full, ROW + 2, 0, 0, 0, 0.45)
	local left = x + pad
	for c, name in ipairs(tbl.columns) do
		local head = r.pool:text(FONT.small)
		head:SetWidth(widths[c])
		head:SetWordWrap(false)
		head:SetJustifyH(align[c])
		head:SetPoint("TOPLEFT", r.pool.parent, "TOPLEFT", left, -(y + 3))
		head:SetText(CardView.escape(name))
		left = left + widths[c] + COLUMN_GAP
	end
	y = y + ROW + 4
	for i, cells in ipairs(tbl.rows) do
		local row = r.pool:row()
		row:SetWidth(full)
		row:SetPoint("TOPLEFT", r.pool.parent, "TOPLEFT", x, -y)
		row.stripe:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.05 or 0)
		local id = items and wholeIn(items[i], 1, 2147483647) and items[i] or nil
		local icon = id and CardView.refIcon("item", id)
		row.item = id
		if icon then
			row.icon:SetTexture(icon)
			row.icon:Show()
		end
		local cellLeft = pad
		local cut = false
		for c = 1, #tbl.columns do
			local fs = r.pool:cell(row, c)
			fs:SetWidth(widths[c])
			fs:SetWordWrap(false)
			fs:SetJustifyH(align[c])
			fs:SetPoint("TOPLEFT", row, "TOPLEFT", cellLeft, -2)
			fs:SetText(shown(r, cells[c] or "", false, icon and id))
			if fs:IsTruncated() then
				cut = true
			end
			cellLeft = cellLeft + widths[c] + COLUMN_GAP
		end
		for c = #tbl.columns + 1, #row.cells do
			row.cells[c]:Hide()
		end
		if id then
			itemTooltip(row, id, cut and rowTooltip(r, tbl, cells) or nil)
		elseif cut then
			local title, lines = shown(r, cells[1] or ""), rowTooltip(r, tbl, cells)
			row:SetScript("OnEnter", function(self)
				CardView.tooltip(self, title, lines)
			end)
			row:SetScript("OnLeave", function()
				CardView.hideTooltip()
			end)
		else
			row:SetScript("OnEnter", nil)
			row:SetScript("OnLeave", nil)
		end
		row.cut = cut
		if shares and wholeIn(shares[i], 0, 100) then
			gauge(r, "share", shares[i], x + full - GAUGE, y + 5, GAUGE, 6)
		end
		if tick then
			-- the whole row: a replan with another recipe for the same skill range is another step
			tickBox(r, x - TICK_WIDTH, y - 1, tick, table.concat(cells, "\1"), row)
		end
		y = y + ROW
	end
	return y + 4
end

local function drawSection(r, x, y, width, section, parent)
	local fine = section.heading == "Coverage"
	local tick = CardView.tickHeading(r.card, section, parent)
	if section.heading then
		y = text(r, x, y, width, shown(r, section.heading, true), fine and FONT.fine or FONT.heading,
			fine and GREY or GOLD)
		if not fine then
			band(r, x, y - 1, width, 1, GOLD[1], GOLD[2], GOLD[3], 0.25)
			y = y + 3
		end
	end
	-- how far along (5.1): a bar with the counted percentage
	local p = section.progress
	local percent = type(p) == "table" and ns.UI.Feel.percent(p.done, p.total) or nil
	if percent then
		gauge(r, "progress", percent, x, y + 3, width - 44, 8)
		local _, fs = text(r, x + width - 40, y, 40, percent .. "%", FONT.small, GREY)
		fs:SetJustifyH("RIGHT")
		y = y + LINE + 2
	end
	if section.lines and tick then
		-- a step a line: each with its tick box
		for _, line in ipairs(section.lines) do
			local top = y
			local after, fs = text(r, x + TICK_WIDTH, y + 2, width - TICK_WIDTH, shown(r, line), FONT.body, WHITE, 3)
			tickBox(r, x, top, tick, line, fs)
			y = math.max(after, top + TICK_WIDTH)
		end
	elseif section.lines then
		local lines = {}
		for i, line in ipairs(section.lines) do
			lines[i] = shown(r, line)
		end
		y = text(r, x, y, width, table.concat(lines, "\n"), fine and FONT.fine or FONT.body, fine and GREY or WHITE,
			fine and 1 or 3)
	end
	if section.table then
		y = drawTable(r, x, y + 2, width, section.table, tick)
	end
	return y
end

local function drawColumns(r, x, y, width, section)
	if section.heading then
		y = text(r, x, y, width, shown(r, section.heading, true), FONT.heading, GOLD)
		band(r, x, y - 1, width, 1, GOLD[1], GOLD[2], GOLD[3], 0.25)
		y = y + 3
	end
	local half = math.floor((width - COLUMN_GAP) / 2)
	local bottom = y
	for i, sub in ipairs(section.columns) do
		local after = drawSection(r, x + (i - 1) * (half + COLUMN_GAP), y, half, sub, section)
		if after > bottom then
			bottom = after
		end
	end
	return bottom
end

local function drawHeader(r, y, width, card)
	local icon = r.pool:texture("ARTWORK")
	icon:SetTexture(CardView.KIND_ICONS[card.kind] or CardView.KIND_ICONS.answer)
	icon:SetSize(ICON, ICON)
	icon:SetPoint("TOPLEFT", r.pool.parent, "TOPLEFT", 0, -y)
	local left = ICON + 8
	local bottom = text(r, left, y + 1, width - left, CardView.escape(card.title), FONT.title, GOLD)
	if card.subtitle then
		bottom = text(r, left, bottom, width - left, shown(r, card.subtitle), FONT.smallBody, GREY)
	end
	y = math.max(y + ICON, bottom) + 4
	local divider = r.pool:texture("ARTWORK")
	divider:SetTexture(CardView.DIVIDER)
	divider:SetSize(width, 8)
	divider:SetPoint("TOPLEFT", r.pool.parent, "TOPLEFT", 0, -y)
	return y + 10
end

-- The pending card's three steps: 1 done, 2 current, 3 to come.
CardView.PENDING_STEPS = { "1 Sent", "2 The helper answers", "3 Load the answer" }

local function drawSteps(r, y, width)
	local colors = { GREEN, GOLD, GREY }
	local third = math.floor(width / 3)
	band(r, 0, y, width, ROW + 6, 1, 1, 1, 0.04)
	for i, label in ipairs(CardView.PENDING_STEPS) do
		local fs = r.pool:text(i == 2 and FONT.small or FONT.smallBody)
		fs:SetWidth(third - 8)
		fs:SetWordWrap(false)
		fs:SetPoint("TOPLEFT", r.pool.parent, "TOPLEFT", (i - 1) * third + 8, -(y + 5))
		fs:SetText(label)
		fs:SetTextColor(colors[i][1], colors[i][2], colors[i][3])
	end
	return y + ROW + 12
end

local function drawWarnings(r, y, width, warnings)
	local lines = {}
	for i, w in ipairs(warnings) do
		lines[i] = shown(r, w)
	end
	local fs = r.pool:text(FONT.smallBody)
	fs:SetWidth(width - 34)
	fs:SetWordWrap(true)
	fs:SetSpacing(2)
	fs:SetPoint("TOPLEFT", r.pool.parent, "TOPLEFT", 28, -(y + 6))
	fs:SetText(table.concat(lines, "\n"))
	fs:SetTextColor(ORANGE[1], ORANGE[2], ORANGE[3])
	local height = math.max(LINE, fs:GetStringHeight()) + 12
	band(r, 0, y, width, height, 1, 0.5, 0, 0.12)
	local icon = r.pool:texture("ARTWORK")
	icon:SetTexture(CardView.ALERT_ICON)
	icon:SetSize(18, 18)
	icon:SetPoint("TOPLEFT", r.pool.parent, "TOPLEFT", 5, -(y + 4))
	return y + height + GAP
end

local function drawActions(r, x, y, width, actions)
	local left, rowTop = 0, y
	for _, action in ipairs(actions) do
		local btn = r.pool:button()
		local w = math.max(90, 16 + 7 * ns.Util.utf8Len(action.label))
		if left > 0 and left + w > width then
			left = 0
			rowTop = rowTop + BUTTON_HEIGHT + GAP
		end
		btn:SetWidth(w)
		btn:SetText(CardView.escape(action.label))
		btn:SetPoint("TOPLEFT", r.pool.parent, "TOPLEFT", x + left, -rowTop)
		btn:SetScript("OnClick", function()
			CardView.activate(action)
		end)
		left = left + w + GAP
	end
	return rowTop + BUTTON_HEIGHT + GAP
end

-- "Sources: A (build 1.60.1.70959); B (age 3h) · made 3m ago"
function CardView.footer(card, now)
	local parts = {}
	for _, s in ipairs(card.sources) do
		local detail = {}
		if s.build then
			detail[#detail + 1] = "build " .. s.build
		end
		if s.age then
			detail[#detail + 1] = "age " .. ns.Util.age(s.age)
		end
		if s.note then
			detail[#detail + 1] = s.note
		end
		parts[#parts + 1] = s.name .. (#detail > 0 and (" (" .. table.concat(detail, ", ") .. ")") or "")
	end
	return "Sources: " .. table.concat(parts, "; ") .. " · made " .. ns.Util.age(now - card.at) .. " ago"
end

-- Draws one card at top y; returns the new y (below the card, with a gap).
function CardView.render(pool, card, width, y)
	y = y or 0
	local r = {
		pool = pool, card = card, cache = {},
		names = CardView.refNames(card.refs), headingNames = CardView.refNames(card.refs, true),
	}
	y = drawHeader(r, y, width, card)
	if card.kind == "pending" then
		y = drawSteps(r, y, width)
	end
	for _, section in ipairs(card.sections) do
		if section.columns then
			y = drawColumns(r, 0, y, width, section)
		else
			y = drawSection(r, 0, y, width, section)
		end
		y = y + GAP
	end
	if #card.warnings > 0 then
		y = drawWarnings(r, y, width, card.warnings)
	end
	local actions = CardView.visibleActions(card)
	if CardView.waitingId(card) then
		actions[#actions + 1] = CardView.CANCEL
	end
	if CardView.isHelp(card) then
		actions[#actions + 1] = CardView.FIRST_STEPS
	end
	if #actions > 0 then
		y = drawActions(r, 0, y, width, actions)
	end
	y = text(r, 0, y + 2, width, CardView.money(CardView.escape(CardView.footer(card, time()))), FONT.fine, GREY)
	return y + GAP * 2
end
