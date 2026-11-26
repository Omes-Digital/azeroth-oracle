local _, ns = ...
ns.Slash = ns.Slash or {}
local Slash = ns.Slash

-- /oracle (9.6). A subcommand matches only when the whole message equals it, case-insensitively; the one prefix
-- command is `ask <text>`. Everything else is a question for the helper (Slash.query). The commands are shortcuts:
-- the window has a control for each, and no text of the addon but the Help card's shortcut list names one.

local MAX_SCAN = 80

local function say(text)
	ns.Safe.say(text)
end

local function show(card)
	ns.UI.Window.addCard(card, { show = true })
end

---------------------------------------------------------------------------------------------------
-- questions

-- The Ask card for `question`, or a chat line when the text does not fit the 1..500 character limit. `near`: names
-- a lookup could not place (Runner), offered as "Did you mean".
function Slash.askCard(question, near)
	local card = ns.Ask.card(question)
	if not card then
		say("a question needs 1 to 500 characters.")
		return false
	end
	if type(near) == "table" and #near > 0 then
		-- the names nearest to what a lookup could not place (9.8), each also a button that puts it into the box
		card.sections[#card.sections + 1] = { heading = "Did you mean", lines = ns.Json.array(near) }
		Slash.addFills(card, near)
	end
	show(card)
	return true
end

-- A `fill` action (5.1) for each text, while the card has room for actions: a click puts the text into the
-- question box and runs nothing. `fillText(text)` gives what goes into the box when that is not the text itself.
function Slash.addFills(card, texts, fillText)
	for _, text in ipairs(texts) do
		if type(card.actions) ~= "table" or #card.actions >= 8 then
			return
		end
		local label = ns.Util.utf8Cut(ns.Util.trim(text), 40)
		local value = ns.Util.utf8Cut(ns.Util.trim(fillText and fillText(text) or text), 500)
		if label ~= "" and value ~= "" then
			card.actions[#card.actions + 1] = { type = "fill", label = label, data = { text = value } }
		end
	end
end

-- Plain words go to the helper's model (9.8): it picks the lookups, and the game runs them again when the answer
-- comes back. Copy and paste opens the copy box at once; reload shows the Ask card, whose click reloads (a reload
-- only ever follows a click on a button made for it). Refused in combat, as a tool run was.
function Slash.query(text)
	if not ns.Safe.outOfCombat() then
		say("not in combat.")
		return false
	end
	if ns.Ask.transport() == "paste" then
		return ns.Ask.copyOut(text)
	end
	return Slash.askCard(text)
end

---------------------------------------------------------------------------------------------------
-- copy, paste

function Slash.copy()
	if not ns.Safe.outOfCombat() then
		say("not in combat.")
		return false
	end
	local text, err = ns.Snapshot.copyText()
	if not text then
		say("the snapshot could not be built: " .. tostring(err and err.message))
		return false
	end
	ns.UI.CopyBox.showCopy(text, "Copy this snapshot (AO1.snap) with Ctrl+C")
	return true
end

function Slash.paste()
	return ns.UI.CopyBox.showPaste()
end

---------------------------------------------------------------------------------------------------
-- scan

-- Items for /oracle scan: the scan action of the last profession card, else the priced items of every profession
-- the character has: unpriced first, then the oldest scan entry, then id, cut to 80. Returns items, leftOut.
function Slash.scanItems()
	local items = ns.UI.Window.lastScanItems()
	local ids, seen = {}, {}
	if items then
		for _, id in ipairs(items) do
			if not seen[id] then
				seen[id] = true
				ids[#ids + 1] = id
			end
		end
	else
		local data = ns.DataLoader.load()
		local Tools, PS = ns.Tools, ns.PriceSources
		local snap = ns.Snapshot.build({ compact = true })
		if not (data and snap and snap.professions and Tools and type(Tools.priceItems) == "function") then
			return {}, 0
		end
		for _, p in ipairs(snap.professions.list) do
			local ok, list = pcall(Tools.priceItems, data, "profession_plan", ns.Json.object({ profession = p.name }))
			if ok and type(list) == "table" then
				for _, id in ipairs(list) do
					if ns.Util.isInteger(id) and not seen[id] then
						seen[id] = true
						ids[#ids + 1] = id
					end
				end
			end
		end
		local scanAt = {}
		if PS and type(PS.collect) == "function" then
			-- only the addon's own scan entries matter here; no other price source is asked
			local ok, book = pcall(PS.collect, ids, time(), { only = "scan" })
			if ok and type(book) == "table" and type(book.items) == "table" then
				for _, e in ipairs(book.items) do
					if e.source == "scan" and (scanAt[e.id] == nil or e.at < scanAt[e.id]) then
						scanAt[e.id] = e.at
					end
				end
			end
		end
		table.sort(ids, function(a, b)
			local x, y = scanAt[a] or -1, scanAt[b] or -1
			if x ~= y then
				return x < y
			end
			return a < b
		end)
	end
	local left = 0
	if #ids > MAX_SCAN then
		left = #ids - MAX_SCAN
		for i = #ids, MAX_SCAN + 1, -1 do
			ids[i] = nil
		end
	end
	return ids, left
end

-- Scan.start belongs to Game/Scan.lua. opts.leftOut tells its summary how many items did not fit.
function Slash.scan()
	if not ns.Safe.outOfCombat() then
		say("not in combat.")
		return false
	end
	local Scan = ns.Scan
	if type(Scan) ~= "table" or type(Scan.start) ~= "function" then
		say("scanning is not available.")
		return false
	end
	if type(Scan.running) == "function" and Scan.running() then
		return Scan.abort("again") -- a second click on Scan prices stops the one in flight (9.4)
	end
	local items, leftOut = Slash.scanItems()
	if #items == 0 then
		say("nothing to scan: ask for a profession plan first.")
		return false
	end
	return Scan.start(items, { leftOut = leftOut })
end

---------------------------------------------------------------------------------------------------
-- help

local function yesNo(found)
	return found and "found" or "not found"
end

Slash.HELP_TITLE = "Azeroth Oracle help"

-- What the Help card says about the window's controls.
local WINDOW_HELP = {
	"Question box  type a question and press Enter, or click Ask. It goes to the helper on your computer, which "
		.. "looks things up; the game shows its own cards for those lookups under the answer.",
	"New topic  your next question goes without the earlier questions and answers (the helper gets the last four)",
	"Home  quick answers in one click, example questions, and Refresh, which reads your character now",
	"Market and Character  a tile for each kind of question; each asks the helper",
	"Settings  what the addon reads, how questions reach the helper, sound, motion and the minimap button",
	"Scan prices  reads auction prices (the auction house must be open). A second click stops the scan.",
	"Copy  copies a snapshot of your character (AO1.snap). Paste  decodes an answer (AO1.cards) from the helper.",
	"Questions  in Settings, chooses how questions reach the helper: by reload, or by copy and paste",
	"Reload  reloads your interface. The game then reads new prices from the helper and loads a waiting answer.",
	"Cancel  on the card of a waiting question, drops the question",
	"Help  shows this card. Show the first steps, under it, brings the three first steps back to Home.",
}

-- One line of the Help card for every tool that runs in the game: where to click, and a question that reaches it
-- (tests/lua/game/panel_spec.lua holds the list to the registry).
Slash.TOOL_HELP = {
	{ tool = "profession_plan", ask = "blacksmithing 1 to 200",
		text = "Home, Level <your profession>  plans the cheapest and the fastest way to level it" },
	{ tool = "gear_upgrade", ask = "best chest upgrade for tanking",
		text = "Home, Gear upgrades  lists better items for your slots, from quests, drops and vendors" },
	{ tool = "what_next", ask = "what should I do next",
		text = "Home, What to do next  lists quests to turn in and the best next quests and places for your level" },
	{ tool = "guide_check", ask = "check my guide",
		text = "Home, Check my guide  says what to catch up on in your RestedXP guide (shown while you follow one)" },
	{ tool = "spells_to_train", ask = "what spells can I train",
		text = "Home, Spells to train  lists the class spells you can train now and those coming up" },
	{ tool = "character_snapshot", ask = "show my character",
		text = "Home, My character  shows what the addon can see. Refresh shows how old each part is" },
	{ tool = "sell_advice", ask = "my auctions",
		text = "Home, My auctions and Worth selling  suggest a price for what you have listed or carry (need "
			.. "TradeSkillMaster)" },
	{ tool = "craft_profit", ask = "what should I craft to sell",
		text = "Home, Craft to sell  compares what your recipes cost to make with what their items sell for (needs "
			.. "TradeSkillMaster)" },
	{ tool = "lookup", ask = "where can I find copper ore",
		text = "Home, Try asking  has a question that finds where an item comes from" },
	{ tool = "price_check", ask = "how much is Bronze Bar",
		text = "Home, Try asking  has a question that gives an item's price from every source the addon has" },
}

-- "TSM price file from the helper: loaded (eu, normal, Horde), 3h old." (9.9)
local function priceFileLine()
	local prices = ns.PublicPrices
	local loaded
	if type(prices) == "table" and type(prices.loaded) == "function" then
		local ok, value = pcall(prices.loaded)
		loaded = ok and type(value) == "table" and value or nil
	end
	local line = "TSM price file from the helper: "
	if not loaded then
		return line .. "not loaded."
	end
	local age = ns.Util.age(time() - loaded.at) .. " old."
	if loaded.faction then
		return line .. "loaded (" .. loaded.region .. ", " .. loaded.realm .. ", " .. loaded.faction .. "), " .. age
	end
	return line .. "region prices only (" .. loaded.region .. "), " .. age
end

function Slash.helpCard()
	local transport = ns.Ask.transport()
	local status = ns.DataLoader.status()
	local card = ns.Cards.new({ now = time(), data = ns.DataLoader.peek() }, "help", Slash.HELP_TITLE)
	card.sections[1] = { heading = "In this window", lines = ns.Json.array(ns.Util.copy(WINDOW_HELP)) }
	local tools = ns.Json.array({})
	for i, entry in ipairs(Slash.TOOL_HELP) do
		tools[i] = entry.text .. ". Or ask in the question box: " .. entry.ask
	end
	card.sections[2] = { heading = "Tools", lines = tools }
	card.sections[3] = {
		heading = "Typed shortcuts",
		lines = ns.Json.array({
			"Everything above also works typed into chat:",
			"/oracle  toggles this window",
			"/oracle home  opens the Home view: quick answers in one click, example questions",
			"/oracle <question>  asks the helper in plain words, for example: blacksmithing 1 to 200",
			"/oracle ask <text>  sends the text to the helper",
			"/oracle paste  decodes an answer (AO1.cards) from the helper",
			"/oracle copy  copies a snapshot of your character (AO1.snap)",
			"/oracle scan  scans auction prices (the auction house must be open)",
			"/oracle transport reload  or  /oracle transport paste  chooses how questions reach the helper",
			"/oracle cancel  drops a question that is waiting for an answer",
			"/oracle help  shows this card",
		}),
	}
	local data
	if status.loaded then
		data = "Game data: build " .. tostring(status.build) .. ", your client is " .. tostring(status.clientBuild)
	else
		data = "Game data: not loaded" .. (status.reason and (" (" .. status.reason .. ")") or " yet")
	end
	-- whether the adapter of another addon reports that addon as there and usable
	local function found(name)
		local adapter = ns.Adapters and ns.Adapters[name]
		return yesNo(type(adapter) == "table" and type(adapter.available) == "function" and adapter.available() == true)
	end
	-- Pawn is of no use to the gear card while it shows no scale (9.5a)
	local function pawnFound()
		local pawn = ns.Adapters and ns.Adapters.Pawn
		local text = found("Pawn")
		if text == yesNo(true) and type(pawn.canJudge) == "function" and pawn.canJudge() ~= true then
			text = text .. ", no scale shown"
		end
		return text
	end
	-- TSM is of no use while it accepts no price key: it may not have loaded its prices yet (9.5d)
	local function tsmFound()
		local tsm = ns.Adapters and ns.Adapters.TSM
		local text = found("TSM")
		if text == yesNo(true) and type(tsm.ready) == "function" and tsm.ready(time()) ~= true then
			text = text .. ", no prices yet"
		end
		return text
	end
	-- what the price collection at the last logout got through (9.5): nil before the first one
	local function logoutPrices()
		local key = ns.Snapshot.key()
		local rec = key and ns.Snapshot.chars(key)
		rec = type(rec) == "table" and rec.logoutPrices
		local isInt = ns.Util.isInteger
		if type(rec) ~= "table" or not isInt(rec.items) or not isInt(rec.asked) or rec.items < 1 or rec.asked < 0 then
			return nil
		end
		if rec.asked >= rec.items then
			return "Prices at the last logout: all " .. rec.items .. " items asked."
		end
		local asked = "Prices at the last logout: " .. rec.asked .. " of " .. rec.items .. " items asked"
		if rec.noClock == true then
			return asked .. ". The game gave no usable clock, so the addon stopped at a fixed count. "
				.. "The others keep their saved prices, if they have one."
		end
		return asked .. ", then time ran out. The others keep their saved prices, if they have one."
	end
	local map = ns.Adapters and ns.Adapters.Map
	local openMap = type(map) == "table" and type(map.openMap) == "function" and map.openMap() == "yes"
	local failed = ns.Safe.failedEvents()
	local cap = ns.Capture and ns.Capture.status or {}
	card.sections[4] = {
		heading = "Status",
		lines = ns.Json.array({
			"Transport: " .. transport .. " (" .. string.gsub(ns.Ask.transportLine(transport), "%.$", "") .. ")",
			data,
			"Auctionator: " .. found("Auctionator") .. ". TomTom: " .. yesNo(ns.Safe.addon("TomTom") ~= nil)
				.. ". Pawn: " .. pawnFound() .. ". GearQuest: " .. found("GearQuest") .. ". RestedXP: "
				.. found("RestedXP") .. ". TSM: " .. tsmFound() .. ". OpenMap: "
				.. yesNo(openMap) .. ".",
			priceFileLine(),
			"Events that failed to register: " .. (#failed > 0 and table.concat(failed, ", ") or "none"),
			"Captures: profession " .. tostring(cap.profession) .. "; trainer " .. tostring(cap.trainer)
				.. "; merchant " .. tostring(cap.merchant) .. ".",
			"Captures: bank " .. tostring(cap.bank) .. "; mail " .. tostring(cap.mail) .. "; guild bank "
				.. tostring(cap.guildBank) .. ".",
			"Captures: auctions " .. tostring(cap.auctions) .. ".",
		}),
	}
	local logout = logoutPrices()
	if logout then
		table.insert(card.sections[4].lines, logout)
	end
	card.sections[5] = {
		heading = "Privacy",
		lines = ns.Json.array({
			"In reload mode your question and a snapshot are stored in SavedVariables until the answer is shown; "
				.. "other addons can read that file.",
		}),
	}
	card.sources[1] = { name = "Azeroth Oracle", note = "Built-in answer" }
	local source = ns.Cards.dataSource({ data = ns.DataLoader.peek() })
	if source then
		card.sources[2] = source
	end
	return card
end

---------------------------------------------------------------------------------------------------
-- the handler

function Slash.handle(message)
	local msg = ns.Util.trim(type(message) == "string" and message or "")
	local lower = string.lower(msg)
	if lower == "" then
		ns.UI.Window.toggle()
	elseif lower == "home" then
		ns.UI.Window.showHome()
	elseif lower == "help" then
		show(Slash.helpCard())
	elseif lower == "paste" then
		Slash.paste()
	elseif lower == "copy" then
		Slash.copy()
	elseif lower == "scan" then
		Slash.scan()
	elseif lower == "transport" then
		say(ns.Ask.transportLine())
	elseif lower == "transport reload" or lower == "transport paste" then
		ns.Ask.setTransport((string.sub(lower, 11)))
		ns.UI.Window.updateTransport()
		say(ns.Ask.transportLine())
	elseif lower == "cancel" then
		ns.Ask.cancel()
	elseif string.sub(lower, 1, 4) == "ask " then
		Slash.query(ns.Util.trim(string.sub(msg, 5)))
	else
		Slash.query(msg)
	end
end

SLASH_ORACLE1 = "/oracle"
SlashCmdList.ORACLE = function(message)
	ns.Init.try("/oracle", Slash.handle, message)
end
