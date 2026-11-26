local _, ns = ...
ns.UI = ns.UI or {}
ns.UI.Window = ns.UI.Window or {}
local Window = ns.UI.Window

-- AzerothOracleFrame (9.6, 9.8): a portrait window (ButtonFrameTemplate, Blizzard_SharedXML/Mainline/
-- SharedUIPanelTemplates.xml:711) with one scroll frame and five sections: Home (greeting, first steps, quick
-- answers, example questions), Market and Character (a tile per tool), Settings, and Help (the Help card). The
-- Answer view shows one card of the session's last 10, newest is page 1. A bar under the title holds the section
-- buttons and the pager; the bottom area holds the question box, New topic, Ask, the tool buttons (Scan
-- prices, Copy, Paste, Reload), the progress bar and a status line. Every command of Game/Slash.lua has its
-- control here.
-- Position, shown state and the dismissed first steps are saved in AzerothOracleDB.settings.window. Nothing runs
-- per frame unless the progress bar moves, and it moves only while the window shows (Game/UI/Feel.lua).

local NAME = "AzerothOracleFrame"
local MAX_CARDS = 10
local MAX_HISTORY = 20
local CONTENT_WIDTH = 616
local BOOK = "Interface\\Icons\\INV_Misc_Book_09"
local PLACEHOLDER = "Ask anything: level blacksmithing, gear upgrades, where is copper ore ..."
-- Pager arrows as the mail inbox draws them (Blizzard_MailFrame/MailFrame.xml:414-417, 439-442).
local PAGE = "Interface\\Buttons\\UI-SpellbookIcon-%sPage-%s"
local MOUSE_HIGHLIGHT = "Interface\\Buttons\\UI-Common-MouseHilight"

local frame, scroll, content, cardPane, homePane, pool, box
local scanButton, progressText, statusText, prevButton, nextButton, pageButton, workingText, emptyText
local transportButton
local sectionPane, settingsPane, progress, waitText
local tabs, sectionButtons, checks, checkLabels, settingHeads = {}, {}, {}, {}, {}
local scanCount, olderSaves -- what the bar counts: { done, total } of a scan, of the older saves
local waitTimer = false -- whether the one-second timer of the waiting line is set
local scanning, working, auctionOpen = false, false, false
local cards = {}
local view = "home"
local page = 1
local history, historyAt = {}, nil
local lastScanAt = false -- false: not read yet; nil: no scan stored
local home -- Home view widgets, made on first layout
local refused -- why the last Refresh click read nothing, while that still holds: "combat" or "busy"
local known -- the card of the Refresh button that is among `cards`, if one is

local function settings()
	return ns.Init.db().settings.window
end

local light -- the helper light of the bar
local unseen = false -- an answer arrived while the window was closed

local function CardView()
	return ns.UI.CardView
end

local function Feel()
	return ns.UI.Feel
end

---------------------------------------------------------------------------------------------------
-- auction house and the Scan prices button

local function ahShown()
	if auctionOpen then
		return true
	end
	local ah = ns.Safe.global("AuctionHouseFrame")
	return type(ah) == "table" and type(ah.IsShown) == "function" and ah:IsShown() == true
end

local function updateScanButton()
	if not scanButton then
		return
	end
	local canScan = type(ns.Scan) == "table" and type(ns.Scan.start) == "function" and (ahShown() or scanning)
	scanButton:SetEnabled(canScan)
end

local function savePosition()
	local point, _, _, x, y = frame:GetPoint()
	local s = settings()
	if type(point) == "string" and type(x) == "number" and type(y) == "number" then
		s.point, s.x, s.y = point, x, y
	end
end

---------------------------------------------------------------------------------------------------
-- status line

-- Time of the newest scanned price in this realm's stored book, or nil. Decoding the book is not cheap, so this
-- runs when the window opens and when a scan ends, not on every card.
local function newestScan()
	local PS = ns.PriceSources
	if type(PS) ~= "table" or type(PS.key) ~= "function" or type(PS.stored) ~= "function" then
		return nil
	end
	local ok, book = pcall(function()
		return PS.stored(PS.key())
	end)
	if not ok or type(book) ~= "table" or type(book.items) ~= "table" then
		return nil
	end
	local newest
	for _, e in ipairs(book.items) do
		if type(e) == "table" and e.source == "scan" and type(e.at) == "number" and (newest == nil or e.at > newest) then
			newest = e.at
		end
	end
	return newest
end

-- "Game data: build 1.60.1.70959  ·  Prices scanned: 3h ago  ·  Questions go by reload". rescan reads the price
-- book again.
function Window.updateStatus(rescan)
	if not frame then
		return
	end
	if rescan or lastScanAt == false then
		lastScanAt = newestScan()
	end
	local status = ns.DataLoader.status()
	local data = status.loaded and ("build " .. tostring(status.build))
		or status.reason and "did not load" or "not loaded yet"
	local prices = lastScanAt and (ns.Util.age(time() - lastScanAt) .. " ago") or "never"
	local travel = ns.Ask.transport() == "paste" and "by copy and paste" or "by reload"
	statusText:SetText("Game data: " .. data .. "  ·  Prices scanned: " .. prices .. "  ·  Questions go " .. travel)
end

---------------------------------------------------------------------------------------------------
-- Home view

local GOLD = { 1, 0.82, 0 }
local GREY = { 0.62, 0.62, 0.62 }
local TILE_HEIGHT = 44
local TILE_GAP = 6
local EXAMPLE_HEIGHT = 18

local WELCOME = {
	"1. Start the Azeroth Oracle helper on your computer. It answers every question and every quick answer.",
	"2. Type a question in the box below and press Enter, or click a quick answer. You copy the question with Ctrl+C "
		.. "and paste the answer with Ctrl+V; nothing reloads. The Questions button in Settings switches.",
	"3. Click Refresh. It reads your character and shows what the addon knows.",
}

-- Example questions; each goes to the helper's model like a typed one (9.8).
Window.EXAMPLES = {
	{ text = "where can I find copper ore" },
	{ text = "how much is Bronze Bar" },
	{ text = "best chest upgrade for tanking" },
	{ text = "how do I make Heavy Grinding Stone" },
	{ text = "which talents should I take" },
}

local function icon(kind)
	return CardView().KIND_ICONS[kind]
end

-- Name, level and display class of the character, each nil when the client does not give it.
local function character()
	local S = ns.Safe
	local name = S.read("character.name", S.api(nil, "UnitName"), "player")
	local className = S.read("character.class", S.api(nil, "UnitClass"), "player")
	local level = S.read("character.level", S.api(nil, "UnitLevel"), "player")
	return type(name) == "string" and name ~= "" and name or nil,
		ns.Util.isInteger(level) and level or nil,
		type(className) == "string" and className ~= "" and className or nil
end

-- The professions that level by crafting, by skill line, under the English name profession_plan takes (the client's
-- own name is in the player's language). Herbalism, Skinning and Fishing level by gathering, so they get no tile.
local CRAFTS = {
	[129] = "First Aid", [164] = "Blacksmithing", [165] = "Leatherworking", [171] = "Alchemy", [185] = "Cooking",
	[186] = "Mining", [197] = "Tailoring", [202] = "Engineering", [333] = "Enchanting",
}

-- The character's crafting professions in the client's order (primary first), each { name, plan, skill, max }:
-- `name` as the client shows it, `plan` the name for profession_plan.
local function professions()
	local S = ns.Safe
	local out = {}
	local indexes = { S.read("professions", S.api(nil, "GetProfessions")) }
	local info = S.api(nil, "GetProfessionInfo")
	for i = 1, 6 do
		local index = indexes[i]
		if ns.Util.isInteger(index) then
			local name, _, rank, maxRank, _, _, skillLine = S.read("professions", info, index)
			if type(name) == "string" and name ~= "" and CRAFTS[skillLine] then
				out[#out + 1] = { name = name, plan = CRAFTS[skillLine], skill = rank, max = maxRank }
			end
		end
	end
	return out
end

-- A tile asks the helper's model a question in plain words (9.8); the model picks the lookups.
local function asking(question)
	return function()
		ns.Slash.query(question)
	end
end

-- Whether the player follows a RestedXP guide right now: the guide check gets a tile then.
local function hasGuide()
	local adapter = ns.Adapters and ns.Adapters.RestedXP
	if type(adapter) ~= "table" or type(adapter.active) ~= "function" then
		return false
	end
	local ok, yes = pcall(adapter.active)
	return ok and yes == true
end

-- Whether a price of TradeSkillMaster's can be had, from the TSM addon or from a loaded price file (9.9): the
-- listing advice gets its two tiles then. No price is asked.
local function hasTSM()
	local sources = ns.PriceSources
	if type(sources) ~= "table" or type(sources.hasTsmPrices) ~= "function" then
		return false
	end
	local ok, yes = pcall(sources.hasTsmPrices)
	return ok and yes == true
end

-- The tiles, by a short name: title, icon kind, the tool the model will most likely use, description, tooltip,
-- and the question the tile asks the helper (9.8).
local FIXED = {
	gear = { "Gear upgrades", "gear", "gear_upgrade", "Better items for your slots.",
		"Upgrades for your character by weighted stats, from quests, drops and vendors.",
		"Which gear upgrades should I get for my slots?" },
	next = { "What to do next", "whatnext", "what_next", "Quests and places for your level.",
		"Quests to turn in and the best next quests and places for your level.",
		"What should I do next at my level?" },
	guide = { "Check my guide", "whatnext", "guide_check", "What your RestedXP guide expects of you.",
		"What to catch up on when you join your active RestedXP guide part-way: missing hand-ins, "
			.. "blocked pick-ups and items it expects from the bank.",
		"Plan how I catch up with my RestedXP guide" },
	spells = { "Spells to train", "training", "spells_to_train", "What your class trainer has.",
		"Class spells you can train now and those coming up, with their costs.",
		"Which spells can I train now, and which come next?" },
	auctions = { "My auctions", "price", "sell_advice", "A price for what you have listed.",
		"What to list each of your auctions for, from TradeSkillMaster's prices. Open the Auctions tab at the "
			.. "auction house once, so the addon knows what you have listed.",
		"What should I list my auctions for?" },
	bags = { "Worth selling", "price", "sell_advice", "What in your bags would sell, and for how much.",
		"What you carry, ranked by what it would bring at the auction house, against the vendor price. From "
			.. "TradeSkillMaster's prices.",
		"What in my bags is worth selling at the auction house?" },
	craft = { "Craft to sell", "price", "craft_profit", "Which of your recipes sell for more than they cost.",
		"What each recipe you know costs to make against what its item sells for, from TradeSkillMaster's "
			.. "prices. Open each profession window once, so the addon knows your recipes.",
		"Which of my recipes are worth crafting to sell?" },
	character = { "My character", "snapshot", "character_snapshot", "What the addon can see.",
		"Your level, money, professions and gear as the addon reads them.",
		"What can the addon see of my character?" },
}

local ASKS = "Asks the helper on your computer; the game then shows the lookups it used."

-- `needs`: why the tile cannot run now; it is drawn disabled and its tooltip says so.
local function fixedTile(id, needs)
	local f = FIXED[id]
	return { title = f[1], icon = icon(f[2]), tool = f[3], description = f[4], question = f[6],
		tooltip = needs and { needs } or { f[5], ASKS }, disabled = needs and true or nil, run = asking(f[6]) }
end

local function professionTile(p)
	local name = CardView().escape(p.name)
	local skill = ns.Util.isInteger(p.skill) and ns.Util.isInteger(p.max)
		and ("Skill " .. p.skill .. " of " .. p.max .. ". ") or ""
	return {
		title = "Level " .. name, icon = icon("profession"), tool = "profession_plan",
		description = skill .. "What to craft, and what it costs.",
		tooltip = { "The cheapest and the fastest way to level " .. name .. ", with a shopping list.", ASKS },
		question = "Plan how I level " .. p.plan,
		run = asking("Plan how I level " .. p.plan),
	}
end

local function noProfessionTile()
	return {
		title = "No crafting profession yet", icon = icon("profession"), disabled = true, tool = "profession_plan",
		description = "Learn one from a profession trainer.",
		tooltip = { "Once you have a profession that crafts, a tile here plans how to level it.",
			"Gathering skills have nothing to craft." },
	}
end

-- A tile of a tool that needs words: it puts the start of a question into the box and asks nothing.
local function fillTile(title, kind, tool, description, tooltip, lead)
	return { title = title, icon = icon(kind), tool = tool, description = description, tooltip = { tooltip },
		run = function()
			box:SetText(lead)
			box:SetFocus()
		end }
end

-- The quick answer tiles of Home, eight at most: up to four "Level <Profession>" tiles (or one disabled "No
-- crafting profession yet"), then the four character tools. With an active RestedXP guide, "Check my guide"
-- follows "What to do next"; with a price of TradeSkillMaster's, "My auctions" and "Worth selling" come before "My
-- character". Each of the three takes the place of the last profession tile, and one profession tile always
-- stays. "Craft to sell" follows "Worth selling" for a character with a crafting profession while that leaves
-- eight. Home repeats what Market and Character hold in full (Window.sectionTiles), so nothing is out of reach.
function Window.quickAnswers()
	local tiles = {}
	local guide, auctions = hasGuide(), hasTSM()
	local crafts = professions()
	local craft = auctions and not guide and #crafts > 0
	local maxProfessions = math.max(1, 4 - (guide and 1 or 0) - (auctions and 2 or 0) - (craft and 1 or 0))
	for _, p in ipairs(crafts) do
		if #tiles < maxProfessions then
			tiles[#tiles + 1] = professionTile(p)
		end
	end
	if #tiles == 0 then
		tiles[1] = noProfessionTile()
	end
	for _, id in ipairs({ "gear", "next", guide and "guide", "spells", auctions and "auctions", auctions and "bags",
		craft and "craft", "character" }) do
		if id then
			tiles[#tiles + 1] = fixedTile(id)
		end
	end
	return tiles
end

-- The sections of the window (9.8). Every tool that runs in the game is in exactly one of Market and Character
-- (tests/lua/game/sections_spec.lua holds the lists to the registry); Home repeats the most used.
Window.SECTIONS = {
	{ name = "home", title = "Home", tip = "Quick answers, example questions and the first steps." },
	{ name = "market", title = "Market", tip = "Professions, prices and what sells.",
		tools = { "profession_plan", "price_check", "sell_advice", "craft_profit" } },
	{ name = "character", title = "Character", tip = "Gear, quests, spells and what the addon sees of you.",
		tools = { "gear_upgrade", "what_next", "guide_check", "spells_to_train", "character_snapshot", "lookup" } },
	{ name = "settings", title = "Settings",
		tip = "What the addon reads, how questions reach the helper, sound and motion." },
	{ name = "help", title = "Help", tip = "Shows what each button does and what the addon can see and use." },
}

local onRefresh -- the Refresh click, below

local NEEDS_TSM = "Needs TradeSkillMaster's prices: the TradeSkillMaster addon, or a price file from the helper."
local NEEDS_CRAFT = "Needs a profession that crafts."
local NEEDS_GUIDE = "Needs a RestedXP guide that you follow."

-- The tiles of Market or Character. A tool that cannot run now keeps its tile, disabled, and says what it needs:
-- no tile gives way to another here.
function Window.sectionTiles(name)
	local tiles = {}
	if name == "market" then
		local crafts = professions()
		for _, p in ipairs(crafts) do
			tiles[#tiles + 1] = professionTile(p)
		end
		if #crafts == 0 then
			tiles[1] = noProfessionTile()
		end
		tiles[#tiles + 1] = fillTile("Price of an item", "price", "price_check",
			"What an item costs, from every source the addon has.",
			"Puts \"how much is\" into the question box. Add the item's name and press Enter.", "how much is ")
		local needs = not hasTSM() and NEEDS_TSM or nil
		tiles[#tiles + 1] = fixedTile("auctions", needs)
		tiles[#tiles + 1] = fixedTile("bags", needs)
		tiles[#tiles + 1] = fixedTile("craft", needs or (#crafts == 0 and NEEDS_CRAFT or nil))
	elseif name == "character" then
		tiles[1] = fixedTile("gear")
		tiles[2] = fixedTile("next")
		tiles[3] = fixedTile("guide", not hasGuide() and NEEDS_GUIDE or nil)
		tiles[4] = fixedTile("spells")
		tiles[5] = fixedTile("character")
		tiles[6] = fillTile("Find an item, quest or NPC", "lookup", "lookup",
			"Where it is, what drops it, who sells it.",
			"Puts \"where can I find\" into the question box. Add a name and press Enter.", "where can I find ")
		-- no tool: the Refresh button of Home, here too. Refused (combat, a running question), it shows Home, whose
		-- line says why.
		tiles[7] = { title = "What the addon knows", icon = icon("snapshot"),
			description = "Reads your character now and shows how old each part is.",
			tooltip = { "The same as Refresh on Home: reads your character, saves it when something changed, and "
				.. "shows every part with its age." },
			run = function()
				if not onRefresh() then
					Window.showHome()
				end
			end }
	end
	return tiles
end

local function homeText(font, pane)
	local fs = (pane or homePane):CreateFontString(nil, "ARTWORK", font)
	fs:SetJustifyH("LEFT")
	fs:SetJustifyV("TOP")
	return fs
end

local function newHeading(title, pane)
	local fs = homeText("GameFontNormal", pane)
	fs:SetText(title)
	local rule = (pane or homePane):CreateTexture(nil, "ARTWORK")
	rule:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.25)
	return { text = fs, rule = rule }
end

-- A tile lights up under the mouse (its highlight texture), darkens while the button is down (Feel.pressable) and
-- sounds when clicked.
local function newTile(parent)
	local b = CreateFrame("Button", nil, parent or homePane)
	b:SetHighlightTexture(CardView().ROW_HIGHLIGHT, "ADD")
	b.back = b:CreateTexture(nil, "BACKGROUND")
	b.back:SetAllPoints()
	b.back:SetColorTexture(1, 1, 1, 0.05)
	Feel().pressable(b, b.back, 0.05, 0.14)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetSize(32, 32)
	b.icon:SetPoint("LEFT", b, "LEFT", 6, 0)
	b.title = b:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	b.title:SetJustifyH("LEFT")
	b.title:SetWordWrap(false)
	b.title:SetPoint("TOPLEFT", b, "TOPLEFT", 46, -7)
	b.description = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	b.description:SetJustifyH("LEFT")
	b.description:SetWordWrap(false)
	b.description:SetPoint("TOPLEFT", b, "TOPLEFT", 46, -25)
	return b
end

local function newExample()
	local b = CreateFrame("Button", nil, homePane)
	b:SetHighlightTexture(CardView().ROW_HIGHLIGHT, "ADD")
	b:SetHeight(EXAMPLE_HEIGHT)
	b.label = b:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	b.label:SetJustifyH("LEFT")
	b.label:SetWordWrap(false)
	b.label:SetPoint("LEFT", b, "LEFT", 6, 0)
	return b
end

local REFRESH_TIP = {
	"Reads your character now and saves it when something changed.",
	"Then shows what the addon knows and how old each part is.",
	"Bank, mailbox, guild bank and auctions are read while you have them open.",
}
local IN_COMBAT = "In combat: nothing was read. Click Refresh again after the fight."
-- what runs (Runner.running): a tool a typed question started, or one a tile or a card started
local BUSY = {
	question = "Busy with a question: try again when the answer is there.",
	tool = "Busy with a tool: try again when its card is there.",
}
local refusedWhat

-- The quiet line beside the Refresh button: that a click landed in combat or on a running tool, until the fight is
-- over or the tool is done; else, while the character rests in a city or an inn, the parts that were not read
-- lately (Parts.reminder). Stored records and at most two client reads (IsResting, IsInGuild): nothing is built
-- or decoded for it.
local function updateNote()
	if not home then
		return
	end
	local text
	if refused == "combat" and not ns.Safe.outOfCombat() then
		text = IN_COMBAT
	elseif refused == "busy" and ns.Runner.busy() then
		text = BUSY[refusedWhat] or BUSY.tool
	else
		refused = nil
	end
	if not text and ns.Parts.resting() then
		text = ns.Parts.reminder(time())
	end
	home.note:SetText(text and CardView().escape(text) or "")
	home.note:SetShown(text ~= nil)
end

function onRefresh()
	local ok, why, what = ns.Runner.refresh()
	if ok then
		refused = nil
	elseif why == "combat" or why == "busy" then
		refused, refusedWhat = why, what
		updateNote()
	end
	return ok
end

local function makeHome()
	home = { tiles = {}, examples = {} }
	home.greeting = homeText("GameFontNormalLarge")
	home.refresh = CreateFrame("Button", nil, homePane, "UIPanelButtonTemplate")
	home.refresh:SetSize(90, 22)
	home.refresh:SetText("Refresh")
	home.refresh:SetScript("OnClick", onRefresh)
	CardView().attachTooltip(home.refresh, "Refresh", REFRESH_TIP)
	home.note = homeText("GameFontDisableSmall")
	home.note:SetWordWrap(false)
	home.started = newHeading("Getting started")
	home.welcome = {}
	for i, line in ipairs(WELCOME) do
		home.welcome[i] = homeText("GameFontHighlight")
		home.welcome[i]:SetText(line)
		home.welcome[i]:SetSpacing(2)
	end
	home.gotIt = CreateFrame("Button", nil, homePane, "UIPanelButtonTemplate")
	home.gotIt:SetSize(90, 22)
	home.gotIt:SetText("Got it")
	home.gotIt:SetScript("OnClick", function()
		settings().welcomed = true
		Window.refresh()
	end)
	CardView().attachTooltip(home.gotIt, "Got it", { "Hides these steps. The Help card brings them back." })
	home.quick = newHeading("Quick answers")
	home.try = newHeading("Try asking")
	for i, example in ipairs(Window.EXAMPLES) do
		local b = newExample()
		b.label:SetText(example.text)
		b:SetScript("OnClick", Feel().clicked(function()
			ns.Slash.query(example.text)
		end))
		CardView().attachTooltip(b, example.text, { "Asks the helper on your computer." })
		home.examples[i] = b
	end
end

local function place(region, x, y, pane)
	region:ClearAllPoints()
	region:SetPoint("TOPLEFT", pane or homePane, "TOPLEFT", x, -y)
end

local function placeHeading(h, y, pane)
	place(h.text, 0, y, pane)
	h.text:Show()
	h.rule:ClearAllPoints()
	h.rule:SetPoint("TOPLEFT", pane or homePane, "TOPLEFT", 0, -(y + 16))
	h.rule:SetSize(CONTENT_WIDTH, 1)
	h.rule:Show()
	return y + 22
end

local function hideHeading(h)
	h.text:Hide()
	h.rule:Hide()
end

-- Lays out the Home view from the character as it is now; returns its height.
local function layoutHome()
	if not home then
		makeHome()
	end
	local name, level, className = character()
	local greeting = "Welcome" .. (name and (", " .. CardView().escape(name)) or "") .. "."
	if level or className then
		greeting = greeting .. " " .. (level and ("Level " .. level) or "")
			.. (level and className and " " or "") .. CardView().escape(className or "") .. "."
	end
	home.greeting:SetText(greeting)
	home.greeting:SetWidth(CONTENT_WIDTH)
	place(home.greeting, 0, 4)
	local y = 32
	home.refresh:ClearAllPoints()
	home.refresh:SetPoint("TOPLEFT", homePane, "TOPLEFT", 0, -y)
	home.refresh:Show()
	home.note:SetWidth(CONTENT_WIDTH - 104)
	place(home.note, 100, y + 6)
	updateNote()
	y = y + 32

	if settings().welcomed then
		hideHeading(home.started)
		for _, fs in ipairs(home.welcome) do
			fs:Hide()
		end
		home.gotIt:Hide()
	else
		y = placeHeading(home.started, y)
		for _, fs in ipairs(home.welcome) do
			fs:SetWidth(CONTENT_WIDTH - 12)
			fs:SetWordWrap(true)
			place(fs, 6, y)
			fs:Show()
			y = y + fs:GetStringHeight() + 6
		end
		home.gotIt:ClearAllPoints()
		home.gotIt:SetPoint("TOPLEFT", homePane, "TOPLEFT", 6, -y)
		home.gotIt:Show()
		y = y + 34
	end

	y = placeHeading(home.quick, y)
	y = Window.placeTiles(home.tiles, Window.quickAnswers(), homePane, y)

	y = placeHeading(home.try, y)
	for _, b in ipairs(home.examples) do
		b:SetWidth(CONTENT_WIDTH - 12)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", homePane, "TOPLEFT", 6, -y)
		b.label:SetWidth(CONTENT_WIDTH - 24)
		b:Show()
		y = y + EXAMPLE_HEIGHT + 2
	end
	return y + 8
end

-- Draws `tiles` two to a row into `pane` from y down, with the buttons of `buttons`; returns the y below them.
function Window.placeTiles(buttons, tiles, pane, y)
	local tileWidth = math.floor((CONTENT_WIDTH - TILE_GAP) / 2)
	for i, tile in ipairs(tiles) do
		local b = buttons[i] or newTile(pane)
		buttons[i] = b
		b:SetSize(tileWidth, TILE_HEIGHT)
		b:ClearAllPoints()
		local column, row = (i - 1) % 2, math.floor((i - 1) / 2)
		b:SetPoint("TOPLEFT", pane, "TOPLEFT", column * (tileWidth + TILE_GAP), -(y + row * (TILE_HEIGHT + TILE_GAP)))
		b.icon:SetTexture(tile.icon)
		b.title:SetText(tile.title)
		b.title:SetWidth(tileWidth - 52)
		b.description:SetText(tile.description)
		b.description:SetWidth(tileWidth - 52)
		b:SetEnabled(not tile.disabled)
		if tile.disabled then
			b.icon:SetVertexColor(0.5, 0.5, 0.5)
			b.title:SetTextColor(GREY[1], GREY[2], GREY[3])
		else
			b.icon:SetVertexColor(1, 1, 1)
			b.title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
		end
		b:SetScript("OnClick", Feel().clicked(tile.run))
		CardView().attachTooltip(b, tile.title, tile.tooltip)
		b:Show()
	end
	for i = #tiles + 1, #buttons do
		buttons[i]:Hide()
	end
	return y + math.ceil(#tiles / 2) * (TILE_HEIGHT + TILE_GAP) + 8
end

-- The line beside the Refresh button is worked out again, when the window shows Home: the captures of the bank,
-- the mailbox and the guild bank call this after a read and at a close (9.3), so the line follows them while Home
-- stays open. Nothing happens while the window is hidden or shows an answer.
function Window.homeLine()
	if frame and frame:IsShown() and view == "home" then
		updateNote()
	end
end

-- The Home widgets for the specs: { tiles = { Button }, examples = { Button }, gotIt = Button, refresh = Button,
-- note = FontString }.
function Window.homeWidgets()
	return home
end

---------------------------------------------------------------------------------------------------
-- Market and Character: a heading and the section's tiles

local sectionHead

local function layoutSection(name)
	if not sectionHead then
		sectionHead = newHeading("", sectionPane)
	end
	for _, section in ipairs(Window.SECTIONS) do
		if section.name == name then
			sectionHead.text:SetText(section.title)
		end
	end
	local y = placeHeading(sectionHead, 4, sectionPane)
	return Window.placeTiles(sectionButtons, Window.sectionTiles(name), sectionPane, y)
end

---------------------------------------------------------------------------------------------------
-- Settings (9.8): tick boxes (CheckButton with UICheckButtonTemplate, Blizzard_SharedXML/Shared/Button/
-- CheckButtonTemplates.xml:50; SetChecked and GetChecked, SimpleCheckboxAPIDocumentation.lua:49 and :10). They are
-- saved in AzerothOracleDB.settings for the account and never leave the game.

local PART_BOXES = {
	{ "bank", "Bank", "What your bank holds, read while you have it open." },
	{ "mail", "Mailbox",
		"How many mails wait, and the money and items in them. Never who sent them or what they say." },
	{ "guildBank", "Guild bank",
		"The items of the tabs you look at. Never the log, the tab names or who put them there." },
	{ "others", "Other characters", "Level, money and professions of your other characters, from their own saves." },
	{ "reputation", "Reputation", "Your standing with the factions your reputation window lists." },
	{ "talents", "Talents", "The talents you picked." },
	{ "achievements", "Achievements", "Your achievement points and how many you have." },
	{ "auctions", "Auctions", "Your own auctions, read while the Auctions tab is open." },
}
local PART_OFF = "Off: the addon does not read it, and what it had stored of it goes from every character at the "
	.. "next save."
local OTHER_BOXES = {
	{ "sound", "Sound", "The click sound of the tiles, rows and tick boxes of this window." },
	{ "lessMotion", "Less motion", "No fade and no moving bar: the bar stands still while something runs." },
	{ "minimap", "Minimap button",
		"Shows or hides the book at the minimap. The addon list at the minimap keeps its entry." },
}

local function isChecked(name)
	local s = ns.Init.db().settings
	if ns.Init.PARTS[name] then
		return ns.Init.partOn(name)
	elseif name == "minimap" then
		return not s.minimap.hide
	end
	return s[name] == true
end

local function onCheck(self)
	local s = ns.Init.db().settings
	local name, on = self.setting, self:GetChecked() == true
	if ns.Init.PARTS[name] then
		if on then
			s.parts[name] = nil
		else
			s.parts[name] = false
		end
	elseif name == "minimap" then
		s.minimap.hide = not on
		ns.UI.Minimap.update()
	else
		s[name] = on
	end
	Feel().click()
	if name == "lessMotion" then
		Window.updateBar()
	end
end

local function newCheck(name, label, tip)
	local b = CreateFrame("CheckButton", nil, settingsPane, "UICheckButtonTemplate")
	b:SetSize(24, 24)
	b.setting = name
	b:SetScript("OnClick", onCheck)
	CardView().attachTooltip(b, label, { tip, ns.Init.PARTS[name] and PART_OFF or nil })
	checks[name] = b
	checkLabels[name] = homeText("GameFontHighlight", settingsPane)
	checkLabels[name]:SetText(label)
end

local function placeChecks(boxes, y)
	local half = math.floor(CONTENT_WIDTH / 2)
	for i, entry in ipairs(boxes) do
		local name = entry[1]
		if not checks[name] then
			newCheck(name, entry[2], entry[3])
		end
		local column, row = (i - 1) % 2, math.floor((i - 1) / 2)
		local b = checks[name]
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", settingsPane, "TOPLEFT", column * half, -(y + row * 26))
		b:SetChecked(isChecked(name))
		place(checkLabels[name], column * half + 28, y + row * 26 + 6, settingsPane)
	end
	return y + math.ceil(#boxes / 2) * 26 + 10
end

local function layoutSettings()
	if not settingHeads[1] then
		settingHeads[1] = newHeading("Questions", settingsPane)
		settingHeads[2] = newHeading("What the addon reads", settingsPane)
		settingHeads[3] = newHeading("This window", settingsPane)
		settingHeads.note = homeText("GameFontDisableSmall", settingsPane)
		settingHeads.note:SetText("These settings stay in the game: no snapshot and no question holds them.")
	end
	local y = placeHeading(settingHeads[1], 4, settingsPane)
	transportButton:ClearAllPoints()
	transportButton:SetPoint("TOPLEFT", settingsPane, "TOPLEFT", 0, -y)
	y = y + 34
	y = placeHeading(settingHeads[2], y, settingsPane)
	y = placeChecks(PART_BOXES, y)
	y = placeHeading(settingHeads[3], y, settingsPane)
	y = placeChecks(OTHER_BOXES, y)
	settingHeads.note:SetWidth(CONTENT_WIDTH)
	place(settingHeads.note, 0, y, settingsPane)
	return y + 24
end

---------------------------------------------------------------------------------------------------
-- views, pager, drawing

-- Whether `widget` is `pane` or sits inside it. A frame that is not ours may refuse GetParent: that is a no.
local function inside(widget, pane)
	for _ = 1, 12 do
		if type(widget) ~= "table" then
			return false
		end
		if widget == pane then
			return true
		end
		local ok, parent = pcall(function()
			return widget:GetParent()
		end)
		widget = ok and parent or nil
	end
	return false
end

local function paneOf(v)
	return v == "home" and homePane or v == "answer" and cardPane or v == "settings" and settingsPane or sectionPane
end

local function setView(v)
	-- A tooltip whose owner leaves the screen with its view (a tile, a link in a card) goes with it. Any other
	-- tooltip stays: a bar button's, the game's own, another addon's.
	if v ~= view then
		local tip = ns.Safe.global("GameTooltip")
		if type(tip) == "table" and inside(tip:GetOwner(), paneOf(view)) then
			tip:Hide()
		end
	end
	view = v
	cardPane:SetShown(v == "answer")
	homePane:SetShown(v == "home")
	sectionPane:SetShown(v == "market" or v == "character")
	settingsPane:SetShown(v == "settings")
end

-- "home", "market", "character", "settings" or "answer".
function Window.view()
	return view
end

function Window.page()
	return page
end

-- The section the window shows: the view, or "help" while the Help card is the answer on screen, else "answer".
function Window.section()
	if view ~= "answer" then
		return view
	end
	local card = cards[page]
	if not working and card and CardView().isHelp(card) then
		return "help"
	end
	return "answer"
end

-- The pane that draws a card and the scrolled frame around it, for specs.
function Window.panes()
	return cardPane, content
end

-- For specs: { tabs = { name = Button }, tiles = { Button } of Market or Character, checks = { name =
-- CheckButton }, page, next, prev = the pager }.
function Window.sectionWidgets()
	return { tabs = tabs, tiles = sectionButtons, checks = checks, page = pageButton, next = nextButton,
		prev = prevButton }
end

local function updatePager()
	local n = #cards
	page = math.max(1, math.min(page, math.max(n, 1)))
	local shown = n > 0
	prevButton:SetShown(shown)
	nextButton:SetShown(shown)
	pageButton:SetShown(shown)
	if shown then
		pageButton:SetText(page .. " of " .. n)
		prevButton:SetEnabled(page > 1)
		nextButton:SetEnabled(page < n)
	end
end

---------------------------------------------------------------------------------------------------
-- the progress bar and the waiting line (9.8)

-- What the bar shows, in this order: a scan that counts, a tool that runs (no total: the bar moves, or stands
-- with Less motion, and shows no number), the older saves a Refresh counts down. Else nothing.
function Window.updateBar()
	if not progress then
		return
	end
	local text = ""
	if scanCount and progress:count(scanCount[1], scanCount[2]) then
		text = scanCount.text
	elseif scanning then
		progress:stop()
		text = scanCount and scanCount.text or ""
	elseif working then
		progress:busy()
	elseif olderSaves and progress:count(olderSaves[1], olderSaves[2]) then
		text = "Other characters " .. olderSaves[1] .. "/" .. olderSaves[2]
	else
		progress:stop()
	end
	progressText:SetText(text)
end

-- "12 minutes ago", "3 hours ago", "2 days ago": whole units, the largest that fits.
local function ago(seconds)
	seconds = math.max(0, seconds)
	local n, unit
	if seconds < 60 then
		return "less than a minute ago"
	elseif seconds < 3600 then
		n, unit = math.floor(seconds / 60), "minute"
	elseif seconds < 86400 then
		n, unit = math.floor(seconds / 3600), "hour"
	else
		n, unit = math.floor(seconds / 86400), "day"
	end
	return n .. " " .. unit .. (n == 1 and "" or "s") .. " ago"
end

-- What the helper light says: what the last load of the interface read of the helper's two files.
function Window.helperLines()
	local wrote = ns.Ask.helperWrote()
	local prices
	if type(ns.PublicPrices) == "table" and type(ns.PublicPrices.loaded) == "function" then
		local ok, value = pcall(ns.PublicPrices.loaded)
		prices = ok and type(value) == "table" and type(value.at) == "number" and value.at or nil
	end
	local now = time()
	return {
		"The helper last wrote an answer the game has read: " .. (wrote and ago(now - wrote) or "never") .. ".",
		"Its price file: " .. (prices and ("prices from " .. ago(now - prices)) or "none") .. ".",
		"Read when your interface last loaded. The game cannot see whether the helper runs now.",
	}, wrote ~= nil or prices ~= nil
end

local function updateLight()
	local _, seen = Window.helperLines()
	if seen then
		light.dot:SetColorTexture(1, 0.82, 0, 1)
	else
		light.dot:SetColorTexture(0.5, 0.5, 0.5, 1)
	end
end

-- For specs: the helper light, and whether an answer waits unseen.
function Window.helperLight()
	return light
end

function Window.unseen()
	return unseen
end

-- For specs: the tick boxes of the card on screen.
function Window.ticks()
	return view == "answer" and pool and pool:ticks() or {}
end

-- For specs: the table rows and the small bars of the card on screen.
function Window.rows()
	return view == "answer" and pool and pool:rowList() or {}
end

function Window.gauges()
	return view == "answer" and pool and pool.gauges or {}
end

-- For specs: the bar object of Game/UI/Feel.lua ({ bar = StatusBar, label = FontString, mode }).
function Window.progress()
	return progress
end

-- How many older saves of other characters still wait. A Refresh starts the count (its total is what waited
-- then); the steps of Game/Parts.lua count it down with `step` and start none.
function Window.setOthers(left, step)
	if not frame or type(left) ~= "number" then
		return
	end
	if left <= 0 or (step and not olderSaves) then
		olderSaves = nil
	elseif step then
		olderSaves[1] = math.max(0, olderSaves[2] - left)
	else
		olderSaves = { 0, left }
	end
	Window.updateBar()
end

-- The line of a waiting question: the seconds since it was asked. It is worked out again once a second, by one
-- timer that is set only while the window shows that card.
local function waitingCard()
	local card = view == "answer" and not working and cards[page] or nil
	local id = card and CardView().waitingId(card)
	return id and ns.Ask.askedAt(id) or nil
end

local function updateWait()
	local askedAt = frame:IsShown() and waitingCard() or nil
	if not askedAt then
		waitText:Hide()
		return false
	end
	waitText:SetText("Waiting for the helper: " .. math.max(0, time() - askedAt) .. " s")
	waitText:Show()
	return true
end

local function tickWait()
	waitTimer = false
	if frame and updateWait() then
		waitTimer = true
		C_Timer.After(1, tickWait)
	end
end

function Window.refresh()
	if not frame then
		return
	end
	pool:reset()
	updatePager()
	local height
	workingText:Hide()
	emptyText:Hide()
	if view == "home" then
		height = layoutHome()
	elseif view == "settings" then
		height = layoutSettings()
	elseif view ~= "answer" then
		height = layoutSection(view)
	elseif working then
		workingText:Show()
		height = 40
	else
		local card = cards[page]
		emptyText:SetShown(card == nil)
		height = card and CardView().render(pool, card, CONTENT_WIDTH, 4) or 40
	end
	content:SetHeight(math.max(height, 10))
	-- link hovers and clicks reach a pane only inside its own bounds: keep it as tall as what it shows
	cardPane:SetHeight(math.max(height, 10))
	scroll:SetVerticalScroll(0)
	local current = Window.section()
	for name, b in pairs(tabs) do
		if name == current then
			b:LockHighlight()
		else
			b:UnlockHighlight()
		end
	end
	Window.updateBar()
	if updateWait() and not waitTimer then
		waitTimer = true
		C_Timer.After(1, tickWait)
	end
	Window.updateStatus(false)
end

local function turn(delta)
	page = page + delta
	setView("answer")
	Window.refresh()
end

-- Opens the window on a section: "home", "market", "character", "settings", or "help" (the Help card).
function Window.showSection(name)
	Window.create()
	if name == "help" then
		return Window.addCard(ns.Slash.helpCard(), { show = true })
	end
	setView(name)
	if frame:IsShown() then
		Window.refresh()
	else
		frame:Show()
	end
end

-- Opens the window on the Home view (/oracle home).
function Window.showHome()
	Window.showSection("home")
end

-- The Help card's button: the three first steps come back to Home (9.8).
function Window.firstSteps()
	settings().welcomed = false
	Window.showHome()
end

-- While a tool runs the Answer view says "Working ..." and the bar moves; the tool's own card (Window.addCard with
-- opts.run, from Runner) or a stop ends it. Any other card leaves it as it is.
function Window.working()
	return working
end

function Window.setWorking(on)
	Window.create()
	working = on and true or false
	if working then
		setView("answer")
	end
	Window.refresh()
end

---------------------------------------------------------------------------------------------------
-- question box

local function remember(question)
	if history[#history] ~= question then
		history[#history + 1] = question
		if #history > MAX_HISTORY then
			table.remove(history, 1)
		end
	end
	historyAt = nil
end

-- Up and Down walk the questions asked in this session (OnArrowPressed with "UP"/"DOWN", as LFGList.xml:1077 and
-- LFGList.lua:3034 use it). Down past the newest empties the box.
local function onArrow(self, key)
	if #history == 0 then
		return
	end
	if key == "UP" then
		historyAt = historyAt and math.max(1, historyAt - 1) or #history
	elseif key == "DOWN" then
		if not historyAt then
			return
		end
		historyAt = historyAt + 1
		if historyAt > #history then
			historyAt = nil
			self:SetText("")
			return
		end
	else
		return
	end
	self:SetText(history[historyAt])
end

---------------------------------------------------------------------------------------------------
-- suggestions while typing (9.8): Core/Suggest.lua finds them; this draws at most six rows above the box

local suggestFrame, suggestRows, suggestIndex, suggestData = nil, {}, nil, false
local SUGGEST_ROW = 18

-- The phrases offered: a question for every tool (Slash.TOOL_HELP), the examples of Home, and a plan for every
-- crafting profession, each once. The game data no longer decides which (9.8); the argument is kept for callers.
function Window.suggestPhrases(_)
	local all = {}
	for _, entry in ipairs(ns.Slash.TOOL_HELP) do
		all[#all + 1] = entry.ask
	end
	for _, example in ipairs(Window.EXAMPLES) do
		all[#all + 1] = example.text
	end
	local names = {}
	for _, name in pairs(CRAFTS) do
		names[#names + 1] = string.lower(name) .. " 1 to 300"
	end
	table.sort(names)
	for _, phrase in ipairs(names) do
		all[#all + 1] = phrase
	end
	-- every phrase is a question for the helper's model (9.8): none is filtered by what the game could answer
	local out, seen = {}, {}
	for _, phrase in ipairs(all) do
		if not seen[phrase] then
			seen[phrase] = true
			out[#out + 1] = phrase
		end
	end
	return out
end

local function hideSuggestions()
	if suggestFrame then
		suggestFrame:Hide()
		for _, row in ipairs(suggestRows) do
			row:Hide()
		end
	end
end

local function takeSuggestion(value)
	hideSuggestions()
	box:SetText(value)
	box:SetFocus()
end

-- The `fill` action of a card (5.1): the text goes into the question box, which takes the focus. Nothing runs.
function Window.fill(text)
	if type(text) ~= "string" or not box then
		return false
	end
	takeSuggestion(text)
	return true
end

-- For specs: the rows on screen, each a Button with `value` (what a click puts into the box) and `label`.
function Window.suggestions()
	local out = {}
	if suggestFrame and suggestFrame:IsShown() then
		for _, row in ipairs(suggestRows) do
			if row:IsShown() then
				out[#out + 1] = row
			end
		end
	end
	return out
end

-- The index is built once, and again when the game data arrived since: typing loads no data.
local function index()
	local data = ns.DataLoader.peek() or nil
	if not suggestIndex or suggestData ~= data then
		suggestIndex, suggestData = ns.Suggest.index(data, Window.suggestPhrases(data)), data
	end
	return suggestIndex
end

-- "Did you mean" for a card (9.8): the texts nearest to `text` (`names` false), or to the name a lookup did not
-- find (`names` true). At most three, each cleaned to a card line.
function Window.near(text, names)
	local out = {}
	local found = names and ns.Suggest.nearNames(index(), text) or ns.Suggest.near(index(), text)
	for _, entry in ipairs(found) do
		local line = string.gsub(ns.Util.utf8Sanitize(entry.text), "[%z\1-\31\127]", " ")
		if line ~= "" then
			out[#out + 1] = ns.Util.utf8Cut(line, 400)
		end
	end
	return out
end

-- One keystroke.
local function suggest(text)
	index()
	local found = ns.Suggest.match(suggestIndex, text)
	local lead = ""
	if #found == 0 then
		found = ns.Suggest.near(suggestIndex, text)
		lead = "Did you mean: "
	end
	if #found == 0 then
		return hideSuggestions()
	end
	if not suggestFrame then
		suggestFrame = CreateFrame("Frame", nil, frame)
		suggestFrame:SetFrameStrata("DIALOG")
		suggestFrame:SetPoint("BOTTOMLEFT", box, "TOPLEFT", -4, 2)
		suggestFrame.back = suggestFrame:CreateTexture(nil, "BACKGROUND")
		suggestFrame.back:SetAllPoints()
		suggestFrame.back:SetColorTexture(0, 0, 0, 0.9)
	end
	for i = 1, ns.Suggest.MAX do
		local row = suggestRows[i]
		local entry = found[i]
		if entry and not row then
			row = CreateFrame("Button", nil, suggestFrame)
			row:SetSize(420, SUGGEST_ROW)
			row:SetHighlightTexture(CardView().ROW_HIGHLIGHT, "ADD")
			row.label = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
			row.label:SetJustifyH("LEFT")
			row.label:SetWordWrap(false)
			row.label:SetWidth(408)
			row.label:SetPoint("LEFT", row, "LEFT", 6, 0)
			row:SetPoint("BOTTOMLEFT", suggestFrame, "BOTTOMLEFT", 0, (i - 1) * SUGGEST_ROW)
			row:SetScript("OnClick", Feel().clicked(function(self)
				takeSuggestion(self.value)
			end))
			suggestRows[i] = row
		end
		if row then
			if entry then
				row.value = entry.text
				row.label:SetText(lead .. CardView().escape(entry.text)) -- a name of the data is drawn escaped
			end
			row:SetShown(entry ~= nil)
		end
	end
	suggestFrame:SetSize(420, #found * SUGGEST_ROW)
	suggestFrame:Show()
end

-- OnTextChanged of the question box: only what the player types asks for suggestions.
local function onTyped(self, userInput)
	local text = self:GetText()
	if not userInput or type(text) ~= "string" or text == "" or ns.Safe.isSecret(text) then
		return hideSuggestions()
	end
	suggest(text)
end

-- Tab takes the first suggestion.
local function onTab()
	local rows = Window.suggestions()
	if rows[1] then
		takeSuggestion(rows[1].value)
	end
end

-- The question in the box, trimmed; the box is emptied and the question goes into the history. nil for an empty
-- box.
local function takeQuestion()
	local value = box:GetText()
	if ns.Safe.isSecret(value) or type(value) ~= "string" then
		return nil
	end
	value = ns.Util.trim(value)
	if value == "" then
		return nil
	end
	remember(value)
	box:SetText("")
	box:ClearFocus()
	return value
end

function Window.askFromBox()
	local value = takeQuestion()
	if not value then
		return false
	end
	ns.Slash.query(value)
	return true
end


---------------------------------------------------------------------------------------------------
-- how questions travel: the button of settings.transport (9.8)

local TRANSPORT_WORDS = { reload = "reload", paste = "copy and paste" }
local TRANSPORT_MEANS = {
	reload = "Your interface reloads once to send a question and once to load the answer.",
	paste = "You copy the question out of the game and paste the answer in. Nothing reloads.",
}

local function transportTooltip(self)
	local mode = ns.Ask.transport()
	local other = mode == "paste" and "reload" or "paste"
	local line = ns.Ask.transportLine(mode)
	CardView().tooltip(self, "Questions", {
		string.upper(string.sub(line, 1, 1)) .. string.sub(line, 2), -- the line /oracle transport prints
		TRANSPORT_MEANS[mode],
		"Click to switch to " .. TRANSPORT_WORDS[other] .. ".",
	})
end

-- The button and the status line follow settings.transport: after a click, and after /oracle transport.
function Window.updateTransport()
	if not frame then
		return
	end
	transportButton:SetText("Questions: " .. TRANSPORT_WORDS[ns.Ask.transport()])
	Window.updateStatus()
end

local function onTransportClick(self)
	ns.Ask.setTransport(ns.Ask.transport() == "paste" and "reload" or "paste")
	Window.updateTransport()
	transportTooltip(self) -- the mouse is on the button: its tooltip says what is set now
end

---------------------------------------------------------------------------------------------------
-- creation

local function button(label, width, tooltip)
	local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	b:SetSize(width, 22)
	b:SetText(label)
	CardView().attachTooltip(b, label, tooltip)
	return b
end

local function arrow(name, kind, tooltip)
	local b = CreateFrame("Button", NAME .. name, frame)
	b:SetSize(32, 32)
	b:SetNormalTexture(PAGE:format(kind, "Up"))
	b:SetPushedTexture(PAGE:format(kind, "Down"))
	b:SetDisabledTexture(PAGE:format(kind, "Disabled"))
	b:SetHighlightTexture(MOUSE_HIGHLIGHT, "ADD")
	CardView().attachTooltip(b, tooltip[1], { tooltip[2] })
	return b
end

local TAB_WIDTH = { home = 60, market = 70, character = 86, settings = 76, help = 56 }

local function createBar()
	local x = 64
	for _, section in ipairs(Window.SECTIONS) do
		local b = button(section.title, TAB_WIDTH[section.name], { section.tip })
		b:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -30)
		b:SetScript("OnClick", function()
			Window.showSection(section.name)
		end)
		tabs[section.name] = b
		x = x + TAB_WIDTH[section.name] + 2
	end
	-- The helper light (9.8): gold when the last load brought a file of the helper's, grey when it brought none.
	-- It says what was read, never that the helper runs. A plain coloured square: no picture is needed.
	light = CreateFrame("Frame", NAME .. "Helper", frame)
	light:SetSize(10, 10)
	light:SetPoint("TOPLEFT", frame, "TOPLEFT", x + 8, -36)
	light.dot = light:CreateTexture(nil, "ARTWORK")
	light.dot:SetAllPoints()
	light:EnableMouse(true)
	light:SetScript("OnEnter", function(self)
		CardView().tooltip(self, "The helper", Window.helperLines())
	end)
	light:SetScript("OnLeave", function()
		CardView().hideTooltip()
	end)

	nextButton = arrow("Next", "Next", { "Older answer", "Shows the answer before this one." })
	nextButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -25)
	nextButton:SetScript("OnClick", function()
		turn(1)
	end)
	pageButton = CreateFrame("Button", NAME .. "Page", frame)
	pageButton:SetSize(70, 22)
	pageButton:SetNormalFontObject("GameFontHighlight")
	pageButton:SetPoint("RIGHT", nextButton, "LEFT", 0, 0)
	pageButton:SetScript("OnClick", function()
		turn(0)
	end)
	CardView().attachTooltip(pageButton, "Answers", { "This session's answers, newest first. Click to show this one." })
	prevButton = arrow("Prev", "Prev", { "Newer answer", "Shows the answer after this one." })
	prevButton:SetPoint("RIGHT", pageButton, "LEFT", 0, 0)
	prevButton:SetScript("OnClick", function()
		turn(-1)
	end)
end

local function createContent()
	-- The inset ends above the bottom area (its other anchor stays as the template sets it).
	frame.Inset:ClearAllPoints()
	frame.Inset:SetPoint("TOPLEFT", frame, "TOPLEFT", 4, -60)
	frame.Inset:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -6, 84)

	scroll = CreateFrame("ScrollFrame", NAME .. "Scroll", frame, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", frame.Inset, "TOPLEFT", 8, -8)
	scroll:SetPoint("BOTTOMRIGHT", frame.Inset, "BOTTOMRIGHT", -26, 6)
	content = CreateFrame("Frame", nil, scroll)
	content:SetSize(CONTENT_WIDTH, 10)
	scroll:SetScrollChild(content)

	cardPane = CreateFrame("Frame", nil, content)
	cardPane:SetSize(CONTENT_WIDTH, 10)
	cardPane:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
	pool = CardView().newPool(cardPane)
	workingText = cardPane:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	workingText:SetPoint("TOPLEFT", cardPane, "TOPLEFT", 4, -8)
	workingText:SetText("Working ...")
	workingText:Hide()
	emptyText = cardPane:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	emptyText:SetPoint("TOPLEFT", cardPane, "TOPLEFT", 4, -8)
	emptyText:SetText("No answers yet. Ask below, or click a quick answer on Home.")
	emptyText:Hide()

	homePane = CreateFrame("Frame", nil, content)
	homePane:SetSize(CONTENT_WIDTH, 10)
	homePane:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
	sectionPane = CreateFrame("Frame", nil, content)
	sectionPane:SetSize(CONTENT_WIDTH, 10)
	sectionPane:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
	settingsPane = CreateFrame("Frame", nil, content)
	settingsPane:SetSize(CONTENT_WIDTH, 10)
	settingsPane:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
	-- the seconds a question has waited, on the bar of the pending card's three steps
	waitText = cardPane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	waitText:SetPoint("TOPRIGHT", cardPane, "TOPRIGHT", -4, -8)
	waitText:Hide()
end

local function createBottom()
	box = CreateFrame("EditBox", NAME .. "Question", frame, "InputBoxInstructionsTemplate")
	box:SetHeight(22)
	box:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 20, 56)
	box:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -192, 56)
	box:SetAutoFocus(false)
	box:SetMaxLetters(500)
	box.Instructions:SetText(PLACEHOLDER)
	box:SetScript("OnEnterPressed", function()
		Window.askFromBox()
	end)
	box:SetScript("OnEscapePressed", function(self)
		hideSuggestions()
		self:ClearFocus()
	end)
	box:SetScript("OnArrowPressed", onArrow)
	-- the template's own OnTextChanged shows and hides the placeholder: ours is hooked behind it
	-- (OnTabPressed and OnTextChanged: Blizzard_SharedXML/Shared/Frame/EventEditBox.xml:12-13)
	box:HookScript("OnTextChanged", onTyped)
	box:SetScript("OnTabPressed", onTab)

	local ask = button("Ask", 84, { "Sends the question in the box to the helper on your computer.",
		"Its answer comes back with the game's own cards for what it looked up." })
	ask:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 56)
	ask:SetScript("OnClick", function()
		Window.askFromBox()
	end)
	local newTopic = button("New topic", 84, { "Starts a fresh topic: your next question goes to the helper",
		"without the earlier questions and answers of this character." })
	newTopic:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -102, 56)
	newTopic:SetScript("OnClick", function()
		ns.Ask.newTopic()
	end)

	local tools = {
		{ "Scan prices", 104, { "Reads auction prices for the items your profession plans use.",
			"Open the auction house first." }, function() ns.Slash.scan() end },
		{ "Copy", 72, { "Copies a snapshot of your character, to paste into the helper." },
			function() ns.Slash.copy() end },
		{ "Paste", 72, { "Pastes an answer from the helper (AO1.cards) and shows it here." },
			function() ns.Slash.paste() end },
	}
	local x = 14
	for i, t in ipairs(tools) do
		local b = button(t[1], t[2], t[3])
		b:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", x, 28)
		b:SetScript("OnClick", t[4])
		x = x + t[2] + 4
		if i == 1 then
			scanButton = b
		end
	end

	-- how questions reach the helper (settings.transport): the label names what is set, a click switches it. It
	-- sits in the Settings section (layoutSettings places it).
	transportButton = CreateFrame("Button", nil, settingsPane, "UIPanelButtonTemplate")
	transportButton:SetSize(186, 22)
	transportButton:SetScript("OnClick", onTransportClick)
	transportButton:SetScript("OnEnter", transportTooltip)
	transportButton:SetScript("OnLeave", function()
		CardView().hideTooltip()
	end)
	-- the one reload the window offers: a click, never a timer or an event (Ask.reload)
	local reload = button("Reload", 80, { "Reloads your interface now.",
		"The game then reads new prices from the helper and loads a waiting answer." })
	reload:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", x, 28)
	reload:SetScript("OnClick", function()
		ns.Ask.reload()
	end)

	statusText = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	statusText:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 16, 9)
	statusText:SetWidth(520)
	statusText:SetJustifyH("LEFT")
	statusText:SetWordWrap(false)
	progressText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	progressText:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -16, 9)
	progressText:SetText("")
	-- the one progress bar (Game/UI/Feel.lua), in the row of the tool buttons
	progress = Feel().newBar(frame, 150, 14)
	progress.bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -16, 32)
end

function Window.create()
	if frame then
		return frame
	end
	frame = CreateFrame("Frame", NAME, UIParent, "ButtonFrameTemplate")
	frame:SetSize(680, 560)
	frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", function(self)
		self:StartMoving()
	end)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		savePosition()
	end)
	frame:SetTitle("Azeroth Oracle") -- PortraitFrameMixin (Blizzard_SharedXML/PortraitFrame.lua:12)
	frame:SetPortraitToAsset(BOOK) -- PortraitFrame.lua:47
	frame:Hide()
	table.insert(UISpecialFrames, NAME)

	createBar()
	createContent()
	createBottom()
	Window.updateTransport()
	setView("home")

	frame:SetScript("OnShow", function()
		settings().shown = true
		progress:pause(false)
		unseen = false
		ns.UI.Minimap.mark(false)
		updateLight()
		updateScanButton()
		Window.updateStatus(true)
		Window.refresh()
	end)
	frame:SetScript("OnHide", function()
		settings().shown = false
		progress:pause(true) -- nothing moves while nobody looks
		hideSuggestions()
	end)
	frame:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_UPDATE_RESTING" or event == "PLAYER_REGEN_ENABLED" then
			-- the character came into or left a city or an inn, or a fight ended: only the line of a Home view that
			-- shows follows
			Window.homeLine()
			return
		end
		if event == "AUCTION_HOUSE_SHOW" then
			auctionOpen = true
		elseif event == "AUCTION_HOUSE_CLOSED" then
			auctionOpen = false
		end
		updateScanButton()
	end)
	ns.Safe.registerEvent(frame, "AUCTION_HOUSE_SHOW")
	ns.Safe.registerEvent(frame, "AUCTION_HOUSE_CLOSED")
	-- PLAYER_UPDATE_RESTING: Blizzard_APIDocumentationGenerated/UnitDocumentation.lua:3992; Blizzard's own
	-- experience bar registers it in a file every game type loads (Blizzard_StatusTrackingBar/Shared/ExpBar.lua:122).
	ns.Safe.registerEvent(frame, "PLAYER_UPDATE_RESTING")
	-- the fight is over: the line "In combat: nothing was read" has nothing left to say (Game/Init.lua names the
	-- event's proof)
	ns.Safe.registerEvent(frame, "PLAYER_REGEN_ENABLED")
	updateScanButton()
	return frame
end

-- The scan's progress line ("Scanning 3/40") next to the status line; nil clears it. While a scan runs the Scan
-- prices button reads "Stop" (a second click stops the scan, 9.4).
function Window.setProgress(text, done, total)
	Window.create()
	local was = scanning
	scanning = text ~= nil
	scanCount = scanning and { done, total, text = text } or nil
	Window.updateBar()
	scanButton:SetText(scanning and "Stop" or "Scan prices")
	updateScanButton()
	if was and not scanning then
		Window.updateStatus(true)
	end
end

-- Applies the saved position and shown state (PLAYER_LOGIN).
function Window.restore()
	Window.create()
	local s = settings()
	frame:ClearAllPoints()
	frame:SetPoint(s.point, UIParent, s.point, s.x, s.y)
	if s.shown then
		frame:Show()
	end
end

function Window.show()
	Window.create()
	if frame:IsShown() then
		Window.refresh()
	else
		frame:Show()
	end
end

function Window.hide()
	if frame then
		frame:Hide()
	end
end

function Window.toggle()
	Window.create()
	if frame:IsShown() then
		frame:Hide()
	else
		Window.show()
	end
end

function Window.isShown()
	return frame ~= nil and frame:IsShown()
end

-- Adds a card as page 1 (newest first), keeping the last 10, and shows it on the Answer view. opts.show opens the
-- window. Every card gets the data-age warnings (9.7), which loads the data addon if nothing has yet; a card the
-- warnings would make invalid is shown without them. opts.known marks the card of the Refresh button: there is
-- one at a time, the new one takes the place of the one before, and it does not count among the 10, so no
-- number of Refresh clicks pushes an answer out. opts.run marks the card of the run in flight (Runner): only it
-- ends "Working ..." and the moving bar; a card that arrives otherwise during a run leaves them as they are.
function Window.addCard(card, opts)
	Window.create()
	if not ns.Cards.validate(card) then
		card = ns.Cards.fail({ now = time(), data = ns.DataLoader.peek() }, "A card was not valid and was dropped.")
	end
	-- The warnings exist only once the data addon is loaded, and nothing loads it at login: load it when the first
	-- card is shown (a failed load leaves the warnings empty and the card as it is).
	if not ns.DataLoader.peek() then
		ns.DataLoader.load()
	end
	if #ns.DataLoader.warnings() > 0 then
		local warned = ns.Util.copy(card)
		if ns.DataLoader.addWarnings(warned) and ns.Cards.validate(warned) then
			card = warned
		end
	end
	if opts and opts.known and known then
		for i = #cards, 1, -1 do
			if cards[i] == known then
				table.remove(cards, i)
			end
		end
		known = nil
	end
	-- a lookup of an answer goes behind it (`behind` cards from the front), and the window stays on the answer (9.8)
	local at = 1
	if opts and ns.Util.isInteger(opts.behind) and opts.behind > 0 then
		at = math.min(opts.behind + 1, #cards + 1)
	end
	table.insert(cards, at, card)
	if opts and opts.known then
		known = card
	end
	-- the oldest answers go; the card of the Refresh button stays wherever it is
	local others = 0
	for i = 1, #cards do
		if cards[i] ~= known then
			others = others + 1
		end
	end
	for i = #cards, 1, -1 do
		if others <= MAX_CARDS then
			break
		end
		if cards[i] ~= known then
			table.remove(cards, i)
			others = others - 1
		end
	end
	page = 1
	if opts and opts.run then
		working = false
	end
	setView("answer")
	if opts and opts.show and not frame:IsShown() then
		frame:Show()
	else
		Window.refresh()
	end
	Feel().fadeIn(cardPane) -- a new card fades in; a page turned does not
	if not frame:IsShown() then
		-- nobody saw it arrive: the minimap button says so until the window opens
		unseen = true
		ns.UI.Minimap.mark(true)
	end
	return card
end

function Window.cards()
	return cards
end

-- Takes the card of the waiting question `id` out of the window (Ask.cancel): the cards of kind `pending` whose
-- load_answer action names it. The other answers stay where they are; with none left the window shows Home.
function Window.dropWaiting(id)
	local dropped = false
	for i = #cards, 1, -1 do
		local card = cards[i]
		if card.kind == "pending" then
			for _, action in ipairs(card.actions or {}) do
				if action.type == "load_answer" and type(action.data) == "table" and action.data.id == id then
					table.remove(cards, i)
					dropped = true
					break
				end
			end
		end
	end
	if not dropped or not frame then
		return dropped
	end
	page = 1
	if #cards == 0 then
		setView("home")
	end
	Window.refresh()
	return true
end

-- The scan action items of the newest profession card that has one, or nil.
function Window.lastScanItems()
	for _, card in ipairs(cards) do
		if card.kind == "profession" then
			for _, action in ipairs(card.actions or {}) do
				if action.type == "scan" then
					return action.data.items
				end
			end
		end
	end
	return nil
end
