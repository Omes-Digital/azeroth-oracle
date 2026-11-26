local _, ns = ...
ns.Capture = ns.Capture or {}
local Capture = ns.Capture

-- Reads the profession window, the trainer, the merchant, the bank, the mailbox, the guild bank and the player's
-- own auctions while the player has them open (9.3). Every read runs 0.3 s after the last update event. Nothing
-- here changes a filter, opens a window, buys anything, asks the server for mail, a guild bank tab or a list of
-- auctions, takes mail, moves an item, or posts or cancels an auction.

local DELAY = 0.3
local MAX_MERCHANT = 2000
local DIFFICULTY = { [0] = "orange", [1] = "yellow", [2] = "green", [3] = "grey" }

local armed = { profession = false, trainer = false, merchant = false, bank = false, mail = false,
	guildBank = false, auctions = false }
local timers = {}
local changeWaits = {} -- kind -> a waiting read was asked for by a change, not only by the window opening
local missed = {} -- kind -> a read that a change asked for landed in combat, and no read stored a record since
local printed = {} -- last chat line per profession line, so repeated updates stay quiet

-- What the last attempt of each capture did, for /oracle help.
Capture.status = { profession = "never", trainer = "never", merchant = "never", bank = "never", mail = "never",
	guildBank = "never", auctions = "never" }

local function Safe()
	return ns.Safe
end

local function isInt(v)
	return ns.Util.isInteger(v)
end

local function set(kind, text)
	Capture.status[kind] = text
end

-- Cancels the read that waits for `kind`. Returns whether a read asked for by a change was waiting.
local function cancel(kind)
	local timer = timers[kind]
	local changed = timer ~= nil and changeWaits[kind] == true
	timers[kind], changeWaits[kind] = nil, nil
	if timer and type(timer.Cancel) == "function" then
		timer:Cancel()
	end
	return changed
end

-- Runs fn 0.3 s after the last call for `kind`. `changed`: an update event asked for the read (the contents may
-- have changed), not the window's own opening. fn is told whether a change asked for it.
local function debounce(kind, fn, changed)
	local before = cancel(kind)
	changeWaits[kind] = (before or changed == true) or nil
	timers[kind] = C_Timer.NewTimer(DELAY, function()
		local asked = changeWaits[kind] == true
		timers[kind], changeWaits[kind] = nil, nil
		fn(asked)
	end)
end

-- The line beside the Refresh button follows a read and a close while the window shows Home (9.6).
local function homeLine()
	local window = ns.UI and ns.UI.Window
	if window and type(window.homeLine) == "function" then
		window.homeLine()
	end
end

local function record()
	local key = ns.Snapshot.key()
	if not key then
		return nil
	end
	return ns.Snapshot.chars(key, true)
end

local function afterCapture()
	local ok, err = ns.Snapshot.save()
	if not ok then
		Safe().say("the snapshot could not be saved: " .. tostring(err and err.message))
	end
end

---------------------------------------------------------------------------------------------------
-- profession window

-- true when the function is absent (nil), or returns `wanted`. `path` names it in the hidden list.
local function gate(path, f, wanted)
	if not f then
		return true
	end
	return Safe().read("capture." .. path, f) == wanted
end

local function lineOf(data, info)
	local S = Safe()
	local parent = S.field("capture.profession", info, "parentProfessionID")
	local own = S.field("capture.profession", info, "professionID")
	if isInt(parent) and data.professions[parent] then
		return parent
	end
	if isInt(own) and data.professions[own] then
		return own
	end
	return nil
end

local function readProfession()
	local S = Safe()
	if not S.outOfCombat() then
		return set("profession", "skipped: in combat")
	end
	local data, why = ns.DataLoader.load()
	if not data then
		return set("profession", "skipped: game data not loaded (" .. tostring(why) .. ")")
	end
	if not gate("IsTradeSkillReady", S.api("C_TradeSkillUI", "IsTradeSkillReady"), true)
		or not gate("IsDataSourceChanging", S.api("C_TradeSkillUI", "IsDataSourceChanging"), false) then
		return set("profession", "skipped: the profession window is not ready")
	end
	if not (gate("IsTradeSkillLinked", S.api("C_TradeSkillUI", "IsTradeSkillLinked"), false)
		and gate("IsTradeSkillGuild", S.api("C_TradeSkillUI", "IsTradeSkillGuild"), false)
		and gate("IsNPCCrafting", S.api("C_TradeSkillUI", "IsNPCCrafting"), false)) then
		return set("profession", "skipped: linked, guild or NPC crafting view")
	end
	local info = S.read("capture.profession", S.api("C_TradeSkillUI", "GetBaseProfessionInfo"))
	local line = type(data.professions) == "table" and lineOf(data, info) or nil
	local skill = S.field("capture.profession", info, "skillLevel")
	if not line or not isInt(skill) then
		return set("profession", "skipped: this profession is not in the baked data")
	end
	local ids = S.table(S.read("capture.recipes", S.api("C_TradeSkillUI", "GetFilteredRecipeIDs")))
	local getInfo = S.api("C_TradeSkillUI", "GetRecipeInfo")
	if not ids or not getInfo then
		return set("profession", "skipped: the recipe list is not readable")
	end
	local known, seen = {}, {}
	for i = 1, math.min(#ids, 5000) do
		local id = ids[i]
		local steps = 0
		while isInt(id) and not seen[id] and steps < 8 do
			steps = steps + 1
			local recipe = S.read("capture.recipes", getInfo, id)
			if recipe == nil or S.field("capture.recipes", recipe, "learned") ~= true then
				break
			end
			seen[id] = true
			local entry = { spell = id }
			local difficulty = S.field("capture.recipes", recipe, "relativeDifficulty")
			entry.difficulty = isInt(difficulty) and DIFFICULTY[difficulty] or nil
			local ups = S.field("capture.recipes", recipe, "numSkillUps")
			entry.skillUps = isInt(ups) and ups or nil
			local grey = S.field("capture.recipes", recipe, "maxTrivialLevel")
			entry.grey = isInt(grey) and grey > 0 and grey or nil
			known[#known + 1] = entry
			id = S.field("capture.recipes", recipe, "nextRecipeID")
		end
	end
	table.sort(known, function(a, b)
		return a.spell < b.spell
	end)
	local partial = false
	local showLearned = S.api("C_TradeSkillUI", "GetShowLearned")
	if showLearned and S.read("capture.filters", showLearned) == false then
		partial = true
	end
	local makeable = S.api("C_TradeSkillUI", "GetOnlyShowMakeableRecipes")
	if makeable and S.read("capture.filters", makeable) == true then
		partial = true
	end
	local skillUps = S.api("C_TradeSkillUI", "GetOnlyShowSkillUpRecipes")
	if skillUps and S.read("capture.filters", skillUps) == true then
		partial = true
	end

	local rec = record()
	if not rec then
		return set("profession", "skipped: the character name could not be read")
	end
	if type(rec.recipes) ~= "table" then
		rec.recipes = {}
	end
	rec.recipes[line] = { skillLine = line, at = time(), skill = skill, partial = partial, known = known }
	local name = data.professions[line].name or tostring(line)
	set("profession", "captured " .. #known .. " recipes of " .. name .. (partial and " (filters hide some)" or ""))
	local summary = "captured " .. #known .. " known " .. name .. " recipes at skill " .. skill .. "."
	if printed[line] ~= summary then
		printed[line] = summary
		S.say(summary)
		if partial then
			S.say("some recipes may be missing: clear the profession window filters and reopen it.")
		end
	end
	afterCapture()
end

---------------------------------------------------------------------------------------------------
-- trainer

local function recipeByName(data, line, name)
	local prof = data.professions[line]
	local found, count = nil, 0
	if type(prof) == "table" and type(prof.recipes) == "table" then
		for spell, recipe in pairs(prof.recipes) do
			if type(recipe) == "table" and recipe.n == name then
				found = spell
				count = count + 1
			end
		end
	end
	if count == 1 then
		return found
	end
	return nil
end

local function lineByName(data, name)
	if type(name) ~= "string" or type(data.professions) ~= "table" then
		return nil
	end
	local lower = string.lower(name)
	local match
	for line, prof in pairs(data.professions) do
		if type(prof) == "table" and type(prof.name) == "string" and string.lower(prof.name) == lower then
			if match == nil or line < match then
				match = line
			end
		end
	end
	return match
end

local function trainerPartial()
	local f = Safe().api(nil, "GetTrainerServiceTypeFilter")
	if not f then
		return false
	end
	-- Any falsy answer counts as off: the classic form returns 1 or nil, and a failed or secret read is nil.
	for _, which in ipairs({ "available", "unavailable", "used" }) do
		local v = Safe().read("capture.trainer", f, which)
		if not v or v == 0 then
			return true
		end
	end
	return false
end

local function readTrainer()
	local S = Safe()
	if not S.outOfCombat() then
		return set("trainer", "skipped: in combat")
	end
	local data, why = ns.DataLoader.load()
	if not data then
		return set("trainer", "skipped: game data not loaded (" .. tostring(why) .. ")")
	end
	if S.read("capture.trainer", S.api(nil, "IsTradeskillTrainer")) ~= true then
		return set("trainer", "skipped: not a profession trainer")
	end
	local count = S.read("capture.trainer", S.api(nil, "GetNumTrainerServices"))
	if not isInt(count) then
		return set("trainer", "skipped: the service list is not readable")
	end
	local serviceInfo = S.api(nil, "GetTrainerServiceInfo")
	local skillReq = S.api(nil, "GetTrainerServiceSkillReq")
	local cost = S.api(nil, "GetTrainerServiceCost")
	local skillLine = S.api(nil, "GetTrainerServiceSkillLine")
	local stepIndex = S.read("capture.trainer", S.api(nil, "GetTrainerServiceStepIndex"))
	local tooltip = S.api("C_TooltipInfo", "GetTrainerService")
	local enum = S.global("Enum")
	local tooltipTypes = type(enum) == "table" and enum.TooltipDataType
	local spellType = type(tooltipTypes) == "table" and tooltipTypes.Spell or nil
	local byLine, order = {}, {}
	for i = 1, count do
		if i ~= stepIndex then
			local name, state, _, levelReq, sub = S.read("capture.trainer", serviceInfo, i)
			local line = lineByName(data, S.read("capture.trainer", skillLine, i))
			if line and type(name) == "string" and ns.Util.utf8Valid(name) and (state == "available"
				or state == "unavailable" or state == "used") then
				local _, rank = S.read("capture.trainer", skillReq, i)
				local copper = S.read("capture.trainer", cost, i)
				local service = {
					name = name,
					sub = type(sub) == "string" and sub ~= "" and ns.Util.utf8Valid(sub) and sub or nil,
					mapped = "none",
					skillReq = isInt(rank) and rank or 0,
					levelReq = isInt(levelReq) and levelReq or 0,
					cost = isInt(copper) and copper or 0,
					state = state,
				}
				local tip = tooltip and S.read("capture.trainer", tooltip, i)
				if spellType ~= nil and S.field("capture.trainer", tip, "type") == spellType then
					local id = S.field("capture.trainer", tip, "id")
					if isInt(id) then
						service.spell, service.mapped = id, "tooltip"
					end
				end
				if service.mapped == "none" then
					local spell = recipeByName(data, line, name)
					if spell then
						service.spell, service.mapped = spell, "name"
					end
				end
				if not byLine[line] then
					byLine[line] = {}
					order[#order + 1] = line
				end
				local list = byLine[line]
				list[#list + 1] = service
			end
		end
	end
	if #order == 0 then
		return set("trainer", "skipped: no profession recipes in the trainer list")
	end
	local rec = record()
	if not rec then
		return set("trainer", "skipped: the character name could not be read")
	end
	if type(rec.trainer) ~= "table" then
		rec.trainer = {}
	end
	local partial = trainerPartial()
	local total = 0
	for _, line in ipairs(order) do
		rec.trainer[line] = { skillLine = line, at = time(), partial = partial, services = byLine[line] }
		total = total + #byLine[line]
	end
	set("trainer", "captured " .. total .. " trainer services" .. (partial and " (filters hide some)" or ""))
	S.say("captured " .. total .. " trainer services.")
	if partial then
		S.say("the trainer filters hide some services: enable all three filters and reopen the trainer.")
	end
	afterCapture()
end

---------------------------------------------------------------------------------------------------
-- merchant

local function merchantItemId(i)
	local S = Safe()
	local id = S.read("capture.merchant", S.api(nil, "GetMerchantItemID"), i)
	if isInt(id) and id > 0 then
		return id
	end
	local link = S.read("capture.merchant", S.api(nil, "GetMerchantItemLink"), i)
	if type(link) == "string" then
		local found = string.match(link, "item:(%d+)")
		if found then
			return tonumber(found)
		end
	end
	return nil
end

local function trim(merchant)
	local ids = {}
	for id in pairs(merchant) do
		ids[#ids + 1] = id
	end
	if #ids <= MAX_MERCHANT then
		return
	end
	table.sort(ids, function(a, b)
		local x, y = merchant[a].at or 0, merchant[b].at or 0
		if x ~= y then
			return x < y
		end
		return a < b
	end)
	for i = 1, #ids - MAX_MERCHANT do
		merchant[ids[i]] = nil
	end
end

local function readMerchant()
	local S = Safe()
	if not S.outOfCombat() then
		return set("merchant", "skipped: in combat")
	end
	local count = S.read("capture.merchant", S.api(nil, "GetMerchantNumItems"))
	if not isInt(count) then
		return set("merchant", "skipped: the item list is not readable")
	end
	-- The only price getter: GetMerchantItemInfo is not shown to load for this game type, so there is no fallback.
	local getInfo = S.api("C_MerchantFrame", "GetItemInfo")
	if not getInfo then
		return set("merchant", "skipped: this client has no C_MerchantFrame.GetItemInfo")
	end
	local merchant = ns.Init.db().merchant
	local now, stored, unreadable = time(), 0, 0
	for i = 1, count do
		local info = S.table(S.read("capture.merchant", getInfo, i))
		local price = S.field("capture.merchant", info, "price")
		local stack = S.field("capture.merchant", info, "stackCount")
		local extended = S.field("capture.merchant", info, "hasExtendedCost")
		if extended == true then -- an item bought with something other than gold has no gold price
			price = nil
		elseif not info or type(price) ~= "number" then
			unreadable = unreadable + 1
			price = nil
		end
		if isInt(price) and price > 0 then
			local id = merchantItemId(i)
			if id then
				if not isInt(stack) or stack < 1 then
					stack = 1
				end
				merchant[id] = { unit = ns.Util.round(price / stack), at = now }
				stored = stored + 1
			else
				unreadable = unreadable + 1
			end
		end
	end
	trim(merchant)
	set("merchant", "captured " .. stored .. " vendor prices"
		.. (unreadable > 0 and (" (partial: " .. unreadable .. " rows could not be read)") or ""))
end

---------------------------------------------------------------------------------------------------
-- bank, mailbox, guild bank: Game/Parts.lua reads, this file decides when and keeps the record

-- Runs one of the readers of Game/Parts.lua out of combat and keeps what it returns in chars[key][field]. `keep`
-- returns the status and whether it stored a record. `changed`: an update event asked for this read. In combat
-- nothing is read; a read that a change asked for is remembered then, and the close says so on the record (`late`)
-- unless a later read stored one.
local function capture(kind, read, keep, changed)
	if not ns.Init.partOn(kind) then
		return set(kind, "skipped: switched off in Settings")
	end
	if not Safe().outOfCombat() then
		if changed then
			missed[kind] = true
		end
		return set(kind, "skipped: in combat")
	end
	local ok, a, b, c = pcall(read, time())
	if not ok then
		return set(kind, "skipped: the read failed")
	end
	local status, stored = keep(a, b, c)
	if stored then
		missed[kind] = nil
	end
	if status ~= nil then
		set(kind, status)
	end
	homeLine()
end

-- chars[key][field] = rec. Returns nil when the character cannot be named. No save here: a read marks the snapshot
-- as changed, and the window's close event saves it once (saveIfChanged). SavedVariables reach the disk only at
-- logout or reload, where Game/Init.lua saves anyway, so a save per read would buy nothing.
local function store(field, rec)
	local chars = record()
	if not chars then
		return nil
	end
	chars[field] = rec
	ns.Snapshot.touch()
	return true
end

-- At the close of the bank, the mailbox, the guild bank or the auction house: one save when a record changed since
-- the last one.
-- Never in combat; the save at logout covers a close that lands there.
local function saveIfChanged()
	if ns.Snapshot.unsaved() and Safe().outOfCombat() then
		afterCapture()
	end
end

-- The window of `field` closes. A read that still waited is cancelled: after the close the client may answer
-- empty, so nothing is read then. When an update event had asked for that read, a change in the last 0.3 s was
-- therefore never read, and the stored record says so with `late = true` until the next read that stores a
-- record (5.2, 9.3). The same holds for a read that a change asked for and that landed in combat, when no read
-- stored a record after it. A record that does not exist yet gets nothing, and so does a bank that was opened and
-- closed with no update between. Then one save, when something changed.
local function closed(field)
	local waited = cancel(field) or missed[field] == true
	missed[field] = nil
	local key = waited and ns.Snapshot.key()
	local chars = key and ns.Snapshot.chars(key, false)
	local rec = type(chars) == "table" and chars[field] or nil
	if type(rec) == "table" and (field ~= "guildBank" or type(rec.tabs) == "table") and rec.late ~= true then
		rec.late = true
		ns.Snapshot.touch()
	end
	saveIfChanged()
	homeLine()
end

local NO_NAME = "skipped: the character name could not be read"

local function readBank(changed)
	capture("bank", ns.Parts.readBank, function(rec, status)
		if not rec then
			return status
		elseif not store("bank", rec) then
			return NO_NAME
		end
		return status, true
	end, changed)
end

local function readMail(changed)
	capture("mail", ns.Parts.readMail, function(rec, status)
		if not rec then
			return status
		elseif not store("mail", rec) then
			return NO_NAME
		end
		return status, true
	end, changed)
end

-- One tab at a time: the tab the player looks at joins the tabs kept from earlier looks. A tab the client says
-- the character may not view comes back without a record: what was stored of it goes, because the player can no
-- longer see it either.
local function readGuildBank(changed)
	capture("guildBank", ns.Parts.readGuildBankTab, function(tab, rec, status)
		if tab and rec then
			local chars = record()
			if not chars then
				return NO_NAME
			end
			if type(chars.guildBank) ~= "table" or type(chars.guildBank.tabs) ~= "table" then
				chars.guildBank = { tabs = {} }
			end
			chars.guildBank.tabs[tab] = rec
			chars.guildBank.late = nil -- a tab was read: the record is no longer behind a missed read
			ns.Snapshot.touch()
			return status, true
		elseif tab then
			local key = ns.Snapshot.key()
			local chars = key and ns.Snapshot.chars(key, false)
			local guild = type(chars) == "table" and chars.guildBank
			local tabs = type(guild) == "table" and guild.tabs
			if type(tabs) == "table" and tabs[tab] ~= nil then
				tabs[tab] = nil
				ns.Snapshot.touch()
				return status .. " (what was stored of it is dropped)"
			end
		end
		return status
	end, changed)
end

-- The player's own auctions, when the list Blizzard's Auctions tab asked for has arrived. A list that has not
-- loaded gives no record, so what was read before is kept. Like the other window captures it stores and saves
-- nothing: the close of the auction house saves once.
local function readAuctions()
	capture("auctions", ns.Parts.readAuctions, function(rec, status)
		if rec and not store("auctions", rec) then
			return NO_NAME
		end
		return status
	end)
end

-- Whether the auction house is open: its own event armed us, or (should that event not fire on this client)
-- the scan's check of Blizzard's frame says so.
local function auctionHouseOpen()
	if armed.auctions then
		return true
	end
	local scan = ns.Scan
	return type(scan) == "table" and type(scan.isOpen) == "function" and scan.isOpen() == true
end

---------------------------------------------------------------------------------------------------
-- events

local function onEvent(_, event)
	if event == "TRADE_SKILL_SHOW" then
		armed.profession = true
	elseif event == "TRADE_SKILL_LIST_UPDATE" then
		if armed.profession then
			debounce("profession", readProfession)
		end
	elseif event == "TRADE_SKILL_DATA_SOURCE_CHANGED" then
		cancel("profession")
	elseif event == "TRADE_SKILL_CLOSE" then
		armed.profession = false
		cancel("profession")
	elseif event == "TRAINER_SHOW" then
		armed.trainer = true
		debounce("trainer", readTrainer)
	elseif event == "TRAINER_UPDATE" or event == "TRAINER_SERVICE_INFO_NAME_UPDATE" then
		if armed.trainer then
			debounce("trainer", readTrainer)
		end
	elseif event == "TRAINER_CLOSED" then
		armed.trainer = false
		cancel("trainer")
	elseif event == "MERCHANT_SHOW" then
		armed.merchant = true
		debounce("merchant", readMerchant)
	elseif event == "MERCHANT_UPDATE" then
		if armed.merchant then
			debounce("merchant", readMerchant)
		end
	elseif event == "MERCHANT_CLOSED" then
		armed.merchant = false
		cancel("merchant")
	elseif event == "BANKFRAME_OPENED" then
		armed.bank = true
		debounce("bank", readBank)
	elseif event == "PLAYERBANKSLOTS_CHANGED" or event == "BANK_TABS_CHANGED" or event == "BAG_UPDATE" then
		if armed.bank then
			debounce("bank", readBank, true)
		end
	elseif event == "BANKFRAME_CLOSED" then
		armed.bank = false
		closed("bank")
	elseif event == "MAIL_SHOW" then
		armed.mail = true -- the list arrives with MAIL_INBOX_UPDATE; Blizzard's window asks the server for it
	elseif event == "MAIL_INBOX_UPDATE" then
		if armed.mail then
			debounce("mail", readMail, true)
		end
	elseif event == "MAIL_CLOSED" then
		armed.mail = false
		closed("mail")
	elseif event == "GUILDBANKFRAME_OPENED" then
		armed.guildBank = true -- a tab's slots arrive with GUILDBANKBAGSLOTS_CHANGED
	elseif event == "GUILDBANKBAGSLOTS_CHANGED" then
		if armed.guildBank then
			debounce("guildBank", readGuildBank, true)
		end
	elseif event == "GUILDBANKFRAME_CLOSED" then
		armed.guildBank = false
		closed("guildBank")
	elseif event == "AUCTION_HOUSE_SHOW" then
		armed.auctions = true -- the list arrives with OWNED_AUCTIONS_UPDATED; Blizzard's Auctions tab asks for it
	elseif event == "OWNED_AUCTIONS_UPDATED" then
		if auctionHouseOpen() then
			debounce("auctions", readAuctions)
		end
	elseif event == "AUCTION_HOUSE_CLOSED" then
		armed.auctions = false
		cancel("auctions") -- no `late` for this part: a list that was not read leaves the earlier record
		saveIfChanged()
	end
end

Capture.EVENTS = {
	"TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED", "TRADE_SKILL_CLOSE",
	"TRAINER_SHOW", "TRAINER_UPDATE", "TRAINER_SERVICE_INFO_NAME_UPDATE", "TRAINER_CLOSED",
	"MERCHANT_SHOW", "MERCHANT_UPDATE", "MERCHANT_CLOSED",
	-- Blizzard_APIDocumentationGenerated: BankDocumentation.lua:382-414, ContainerDocumentation.lua:661 (BAG_UPDATE),
	-- MailInfoDocumentation.lua:95-148, GuildBankDocumentation.lua:70-82
	"BANKFRAME_OPENED", "PLAYERBANKSLOTS_CHANGED", "BANK_TABS_CHANGED", "BAG_UPDATE", "BANKFRAME_CLOSED",
	"MAIL_SHOW", "MAIL_INBOX_UPDATE", "MAIL_CLOSED",
	"GUILDBANKFRAME_OPENED", "GUILDBANKBAGSLOTS_CHANGED", "GUILDBANKFRAME_CLOSED",
	-- AuctionHouseDocumentation.lua:1485 (OWNED_AUCTIONS_UPDATED); Blizzard's Auctions tab listens for it
	-- (Blizzard_AuctionHouseUI/Shared/Blizzard_AuctionHouseAuctionsFrame.lua:131)
	"AUCTION_HOUSE_SHOW", "OWNED_AUCTIONS_UPDATED", "AUCTION_HOUSE_CLOSED",
}

function Capture.start()
	if Capture.frame then
		return
	end
	local frame = CreateFrame("Frame")
	Capture.frame = frame
	frame:SetScript("OnEvent", onEvent)
	for _, event in ipairs(Capture.EVENTS) do
		ns.Safe.registerEvent(frame, event)
	end
end

-- Direct entry points (the specs and /oracle help use them; the events call the same functions).
Capture.readProfession = readProfession
Capture.readTrainer = readTrainer
Capture.readMerchant = readMerchant
Capture.readBank = readBank
Capture.readMail = readMail
Capture.readGuildBank = readGuildBank
Capture.readAuctions = readAuctions

Capture.start()
