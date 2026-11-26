local _, ns = ...
ns.Parts = ns.Parts or {}
local Parts = ns.Parts

-- The wider character data of the snapshot (5.2, 9.2, 9.3): experience, talents, reputation and achievements, read
-- on every build; the bank, the mailbox, the guild bank and the player's own auctions, read by Game/Capture.lua
-- while the player has the window open and kept in AzerothOracleDB.chars[key]; and the player's other characters,
-- from what this addon saved for them.
--
-- Everything here reads. Nothing opens, closes, sorts or expands a window or a header, asks the server for a tab
-- or a list of auctions, takes mail, moves an item, or posts, cancels, bids on or buys an auction. Every client
-- function is looked up through Safe.api, so a client without it gives no part and no error. Each one names the
-- Blizzard file that calls it, under Interface/AddOns of build 71037. Whether a function exists on Forever is known
-- only where a Camelot or Shared file calls it; the others are unverified until tried in the real client
-- (docs/contracts.md 14, rows 40 to 45a, 46 and 47).

local MAX_ID = 2147483647
local MAX_NAME = 80 -- characters of a name kept
local MAX_NAME_BYTES = 512 -- bytes of a raw name looked at
local MAX_CLASS = 40
local MAX_TREES = 8
local MAX_TALENTS = 150
local MAX_NODES = 2000 -- talent nodes looked at
local MAX_FACTIONS = 150
local MAX_FACTION_ROWS = 1000 -- rows of the reputation list looked at
local MAX_BANK = 600
local MAX_BANK_TABS = 12
local MAX_BAG_SLOTS = 200
local MAX_MAIL = 200
local MAX_MAILS = 500 -- mails looked at
local MAX_ATTACHMENTS = 16 -- ATTACHMENTS_MAX_RECEIVE, Blizzard_MailFrame/MailFrame.lua:7
local MAX_GUILD_BANK = 1000
local MAX_GUILD_TABS = 8 -- MAX_GUILDBANK_TABS, Blizzard_FrameXMLBase/Constants.lua:293
local GUILD_TAB_SLOTS = 98 -- MAX_GUILDBANK_SLOTS_PER_TAB, Blizzard_GuildBankUI/Mainline/Blizzard_GuildBankUI.lua:1
local MAX_OTHERS = 20
local MAX_OTHER_PROFESSIONS = 12
local MAX_AUCTIONS = 200
local MAX_AUCTION_ROWS = 2000 -- owned auctions looked at
local MAX_COPPER = 9007199254740991
local OTHERS_SECONDS = 180 * 86400 -- another character is listed for 180 days after its last save
local MAX_MARK = 40 -- characters of the mark kept for a saved text that gives no record

local function Safe()
	return ns.Safe
end

local function isInt(v)
	return ns.Util.isInteger(v)
end

-- A whole number from lo to hi.
local function within(v, lo, hi)
	return isInt(v) and v >= lo and v <= hi
end

-- A name without colour codes, textures, pipes and control characters, at most `max` (80) characters, or nil.
local function clean(v, max)
	if type(v) ~= "string" then
		return nil
	end
	local s = #v > MAX_NAME_BYTES and v:sub(1, MAX_NAME_BYTES) or v
	s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|T.-|t", ""):gsub("|[rR]", ""):gsub("|[nN]", " "):gsub("|", "")
	s = ns.Util.utf8Sanitize(s):gsub("[%z\1-\31\127]", " "):gsub("%s+", " ")
	s = ns.Util.trim(ns.Util.utf8Cut(ns.Util.trim(s), max or MAX_NAME))
	return s ~= "" and s or nil
end

-- The first value a client function returns. A call that raises or a secret value sets st.bad and gives nil, so a
-- value that is absent can be told from one that may not be read.
local function call(st, fn, ...)
	local ok, v = pcall(fn, ...)
	if not ok or Safe().isSecret(v) then
		st.bad = true
		return nil
	end
	return v
end

-- t[key] of a table the client returned, with the same rule. A nil table gives nil and is not bad.
local function get(st, t, key)
	if t == nil then
		return nil
	end
	local tbl = Safe().table(t)
	if not tbl then
		st.bad = true
		return nil
	end
	local ok, v = pcall(function()
		return tbl[key]
	end)
	if not ok or Safe().isSecret(v) then
		st.bad = true
		return nil
	end
	return v
end

-- Item counts summed by id -> { { id, count }, ... } ascending, at most `limit` ids, and whether the limit cut.
local function stock(sum, limit)
	local ids = {}
	for id in pairs(sum) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	local items = {}
	for i = 1, math.min(#ids, limit) do
		items[i] = { id = ids[i], count = sum[ids[i]] }
	end
	return items, #ids > limit
end

local function add(sum, id, count)
	sum[id] = math.min((sum[id] or 0) + count, MAX_ID)
end

-- A stored list of { id, count } -> the counts by id; rows of another shape are dropped.
local function storedSum(list)
	local sum = {}
	if type(list) == "table" then
		for _, it in ipairs(list) do
			if type(it) == "table" and within(it.id, 1, MAX_ID) and within(it.count, 1, MAX_ID) then
				add(sum, it.id, it.count)
			end
		end
	end
	return sum
end

---------------------------------------------------------------------------------------------------
-- xp

-- Experience, the experience the level needs, the rest bonus and whether the character rests.
-- UnitXP, UnitXPMax, GetXPExhaustion: Blizzard_StatusTrackingBar/Shared/ExpBar.lua:126-128 (a Shared file).
-- IsResting: Blizzard_UnitFrame/Mainline/PlayerFrame.lua:505.
-- A level that needs no experience (UnitXPMax 0, the level cap) gives the part { at, resting, cap = true }: there
-- is no experience to read, the rest bonus is not asked for, and nothing is hidden. IsResting answers true or 1
-- for resting, false or nil for not; any other value is unreadable.
function Parts.xp(now)
	local S = Safe()
	local getXp, getMax = S.api(nil, "UnitXP"), S.api(nil, "UnitXPMax")
	local getRested, isResting = S.api(nil, "GetXPExhaustion"), S.api(nil, "IsResting")
	if not (getXp and getMax and getRested and isResting) then
		return nil
	end
	local st = { bad = false }
	local xp, max, resting = call(st, getXp, "player"), call(st, getMax, "player"), call(st, isResting)
	local rests = resting == true or resting == 1
	local atCap = max == 0
	if st.bad or not within(xp, 0, MAX_ID) or not (atCap or within(max, 1, MAX_ID))
		or not (rests or resting == nil or resting == false) then
		S.hide("xp")
		return nil
	end
	if atCap then
		return { at = now, resting = rests, cap = true }
	end
	local part = { at = now, xp = xp, max = max, resting = rests }
	local rested = call(st, getRested) -- nil without a rest bonus
	if within(rested, 1, MAX_ID) then
		part.rested = rested
	elseif st.bad or not (rested == nil or rested == 0) then
		S.hide("xp.rested")
	end
	return part
end

---------------------------------------------------------------------------------------------------
-- talents

-- Points per tree and the talents taken. Forever keeps talents as traits: one configuration per spec group, one
-- tree, and a node group per talent tree of the window.
-- C_SpecializationInfo.GetActiveSpecGroup, GetCombatConfigIDForSpecGroup:
--   Blizzard_PlayerSpells/Camelot/ClassTalents/Blizzard_ClassTalentsFrame.lua:112, :120
-- C_Traits.GetGroupDisplayInfoByTreeID, GetGroupCurrencyInfo: the same file, :95 and :100 (the spent points are
--   currencyInfos[1].spent, :337-339)
-- C_Traits.GetConfigInfo (treeIDs[1]), GetTreeNodes, GetNodeInfo, GetEntryInfo, GetDefinitionInfo:
--   Blizzard_SharedTalentUI/Blizzard_SharedTalentFrame.lua:1315, :1463, :1191, :1219, :1210
-- That the active spec group is the argument GetCombatConfigIDForSpecGroup wants, and that a node's groupIDs name
-- its tree, is read from Blizzard's code and unverified until tried in the real client.
function Parts.talents(now)
	local S = Safe()
	local activeGroup = S.api("C_SpecializationInfo", "GetActiveSpecGroup")
	local configFor = S.api("C_SpecializationInfo", "GetCombatConfigIDForSpecGroup")
	local configInfo = S.api("C_Traits", "GetConfigInfo")
	local groupDisplay = S.api("C_Traits", "GetGroupDisplayInfoByTreeID")
	local groupCurrency = S.api("C_Traits", "GetGroupCurrencyInfo")
	local treeNodes = S.api("C_Traits", "GetTreeNodes")
	local nodeInfo = S.api("C_Traits", "GetNodeInfo")
	local entryInfo = S.api("C_Traits", "GetEntryInfo")
	local definitionInfo = S.api("C_Traits", "GetDefinitionInfo")
	if not (activeGroup and configFor and configInfo and groupDisplay and groupCurrency and treeNodes and nodeInfo
		and entryInfo and definitionInfo) then
		return nil
	end
	local st = { bad = false }
	local function unreadable()
		S.hide("talents")
		return nil
	end
	local group = call(st, activeGroup)
	if st.bad or not isInt(group) then
		return unreadable()
	end
	local configId = call(st, configFor, group)
	if st.bad then
		return unreadable()
	elseif configId == nil then
		return nil -- no talents yet: Blizzard's window shows its overlay for this (the same file, :183)
	elseif not isInt(configId) then
		return unreadable()
	end
	local treeId = get(st, get(st, call(st, configInfo, configId), "treeIDs"), 1)
	if st.bad or not isInt(treeId) then
		return unreadable()
	end

	-- the trees, in the order of the window
	local truncated = false
	local displays = S.table(call(st, groupDisplay, treeId))
	if st.bad or not displays then
		return unreadable()
	end
	local groups, groupIds = {}, {}
	for seq, display in ipairs(displays) do
		if seq > MAX_TREES then
			truncated = true
			break
		end
		local id, order = get(st, display, "groupID"), get(st, display, "orderIndex")
		local name = clean(get(st, display, "displayName"))
		if st.bad or not isInt(id) or not name then
			return unreadable()
		end
		groups[seq] = { id = id, name = name, order = isInt(order) and order or seq, seq = seq, points = 0 }
		groupIds[seq] = id
	end
	table.sort(groups, function(a, b)
		if a.order ~= b.order then
			return a.order < b.order
		end
		return a.seq < b.seq
	end)
	local treeOf = {}
	for i, g in ipairs(groups) do
		treeOf[g.id] = i
	end
	if #groups > 0 then
		local currencies = S.table(call(st, groupCurrency, configId, groupIds))
		if st.bad or not currencies then
			return unreadable()
		end
		for _, currency in ipairs(currencies) do
			local id = get(st, currency, "traitNodeGroupID")
			local spent = get(st, get(st, get(st, currency, "currencyInfos"), 1), "spent")
			if st.bad then
				return unreadable()
			end
			if isInt(id) and treeOf[id] and within(spent, 0, 1000) then
				groups[treeOf[id]].points = spent
			end
		end
	end
	local trees = {}
	for i, g in ipairs(groups) do
		trees[i] = { name = g.name, points = g.points }
	end

	-- the talents taken: the nodes with points bought
	local taken, bySpell, hideTaken = {}, {}, false
	local nodes = S.table(call(st, treeNodes, treeId))
	if st.bad or not nodes then
		hideTaken = true
		nodes = {}
	end
	for seq, nodeId in ipairs(nodes) do
		if seq > MAX_NODES then
			truncated = true
			break
		end
		st.bad = S.isSecret(nodeId)
		local info = not st.bad and call(st, nodeInfo, configId, nodeId) or nil
		local ranks = get(st, info, "ranksPurchased")
		if not st.bad and within(ranks, 1, 100) then
			local entryId = get(st, get(st, info, "activeEntry"), "entryID")
			local definitionId = isInt(entryId) and get(st, call(st, entryInfo, configId, entryId), "definitionID") or nil
			local spell = isInt(definitionId) and get(st, call(st, definitionInfo, definitionId), "spellID") or nil
			local tree
			local nodeGroups = get(st, info, "groupIDs")
			if not st.bad and type(nodeGroups) == "table" then
				for i = 1, 16 do
					local groupId = get(st, nodeGroups, i)
					if groupId == nil then
						break
					elseif treeOf[groupId] then
						tree = treeOf[groupId]
						break
					end
				end
			end
			if not st.bad and within(spell, 1, MAX_ID) then
				local seen = bySpell[spell]
				if not seen then
					seen = { spell = spell, rank = ranks, tree = tree }
					bySpell[spell] = seen
					taken[#taken + 1] = seen
				elseif ranks > seen.rank then
					seen.rank = ranks
				end
			end
		end
		if st.bad then
			hideTaken = true
		end
	end
	table.sort(taken, function(a, b)
		return a.spell < b.spell
	end)
	if #taken > MAX_TALENTS then
		for i = #taken, MAX_TALENTS + 1, -1 do
			taken[i] = nil
		end
		truncated = true
	end
	if hideTaken then
		S.hide("talents.taken")
	end
	return { at = now, trees = trees, taken = taken, truncated = truncated or nil }
end

---------------------------------------------------------------------------------------------------
-- reputation

-- The factions the reputation list shows now, with standing and progress. The list is read as the player left it:
-- the factions under a collapsed header are not rows of the client's list, and no header is expanded for them.
-- `collapsed` says that one was.
-- C_Reputation.GetNumFactions, GetFactionDataByIndex: Blizzard_UIPanels_Game/Camelot/ReputationFrame.lua:201-202;
-- the fields: Blizzard_APIDocumentationGenerated/ReputationInfoDocumentation.lua:341-362.
-- The player's guild can be a row of that list, and its name is the guild's name, which this addon keeps nowhere.
-- C_Reputation.GetGuildFactionData (Blizzard_Communities/GuildRewards.lua:11, a file its TOC loads for every game
-- type; ReputationInfoDocumentation.lua:99) gives the guild's faction, nil without a guild, and the row with that
-- id is left out. When the function is there and its answer cannot be read, the part is left out: no row can then
-- be told from the guild's. Whether Forever shows a guild row at all, and what a client without the function
-- shows, is unverified until tried in the real client (docs/contracts.md 14, row 45a).
function Parts.reputation(now)
	local S = Safe()
	local numFactions = S.api("C_Reputation", "GetNumFactions")
	local byIndex = S.api("C_Reputation", "GetFactionDataByIndex")
	local guildFaction = S.api("C_Reputation", "GetGuildFactionData")
	if not (numFactions and byIndex) then
		return nil
	end
	local st = { bad = false }
	local rows = call(st, numFactions)
	if st.bad or not within(rows, 0, MAX_ID) then
		S.hide("reputation")
		return nil
	end
	local guildId
	if guildFaction then
		local guild = call(st, guildFaction)
		if guild ~= nil then
			guildId = get(st, guild, "factionID")
			if st.bad or not isInt(guildId) then
				S.hide("reputation")
				return nil
			end
		elseif st.bad then
			S.hide("reputation")
			return nil
		end
	end
	local factions, seen = {}, {}
	local collapsed, unreadable = false, false
	local truncated = rows > MAX_FACTION_ROWS
	for i = 1, math.min(rows, MAX_FACTION_ROWS) do
		st.bad = false
		local data = call(st, byIndex, i)
		local header, withStanding = get(st, data, "isHeader"), get(st, data, "isHeaderWithRep")
		if header == true and get(st, data, "isCollapsed") == true then
			collapsed = true
		end
		local id, standing = get(st, data, "factionID"), get(st, data, "reaction")
		local isGuild = guildId ~= nil and id == guildId
		local name = not isGuild and clean(get(st, data, "name")) or nil -- the guild's name is not read
		if st.bad and not isGuild then
			unreadable = true
		elseif data ~= nil and not isGuild and not (header == true and withStanding ~= true) then
			if within(id, 1, MAX_ID) and name and within(standing, 1, 8) then
				if not seen[id] then
					seen[id] = true
					local faction = { id = id, name = name, standing = standing }
					local value = get(st, data, "currentStanding")
					local min, max = get(st, data, "currentReactionThreshold"), get(st, data, "nextReactionThreshold")
					if st.bad then
						unreadable = true
					elseif isInt(value) and isInt(min) and isInt(max) then
						faction.value, faction.min, faction.max = value, min, max
					end
					factions[#factions + 1] = faction
				end
			else
				unreadable = true
			end
		end
	end
	table.sort(factions, function(a, b)
		return a.id < b.id
	end)
	if #factions > MAX_FACTIONS then
		for i = #factions, MAX_FACTIONS + 1, -1 do
			factions[i] = nil
		end
		truncated = true
	end
	if unreadable then
		S.hide("reputation.factions")
	end
	return { at = now, factions = factions, truncated = truncated or nil, collapsed = collapsed or nil }
end

---------------------------------------------------------------------------------------------------
-- achievements

-- Total points and the number completed. Blizzard's Mainline window reads them; Forever shows the window as
-- "Legacy Challenges" behind a game rule, so whether the two globals exist there is unverified until tried in the
-- real client.
-- GetTotalAchievementPoints: Blizzard_AchievementUI/Mainline/Blizzard_AchievementUI.lua:298
-- GetNumCompletedAchievements (total, completed): the same file, :2661
function Parts.achievements(now)
	local S = Safe()
	local getPoints = S.api(nil, "GetTotalAchievementPoints")
	local getCompleted = S.api(nil, "GetNumCompletedAchievements")
	if not (getPoints and getCompleted) then
		return nil
	end
	local points = S.read("achievements", getPoints)
	local _, completed = S.read("achievements", getCompleted, false) -- false: the character's own, not the guild's
	if not within(points, 0, MAX_ID) or not within(completed, 0, MAX_ID) then
		S.hide("achievements")
		return nil
	end
	return { at = now, points = points, completed = completed }
end

---------------------------------------------------------------------------------------------------
-- bank (read while the bank is open; Game/Capture.lua calls this)

-- The character's own bank tabs. Returns record, status; record is nil when nothing could be read, and the
-- capture then keeps the record it had: when the client says the bank may not be viewed, lists no tab, or shows
-- no slot in any tab. Tabs that report slots and hold nothing are an empty bank, and that is stored. `truncated`
-- says that a 13th tab, a slot past 200 in a tab or a 601st kind of item was not read.
-- C_Bank.CanViewBank(Enum.BankType.Character): Blizzard_UIPanels_Game/Camelot/BankFrame.lua:115. Read when the
--   client has it; a client without it is read as before.
-- C_Bank.FetchPurchasedBankTabData(Enum.BankType.Character): Blizzard_UIPanels_Game/Camelot/BankFrame.lua:91; each
--   entry's ID is a bag index (:98). The entry also holds the name the player gave the tab; it is not read.
-- C_Container.GetContainerNumSlots: the same file, :98
-- C_Container.GetContainerItemInfo(tab, slot): Blizzard_UIPanels_Game/Mainline/BankFrameTemplates.lua:465
-- Enum.BankType: Blizzard_APIDocumentationGenerated/ItemConstantsDocumentation.lua:17-25
function Parts.readBank(now)
	local S = Safe()
	local fetch = S.api("C_Bank", "FetchPurchasedBankTabData")
	local canView = S.api("C_Bank", "CanViewBank")
	local numSlots = S.api("C_Container", "GetContainerNumSlots")
	local itemInfo = S.api("C_Container", "GetContainerItemInfo")
	local st = { bad = false }
	local bankType = get(st, get(st, S.global("Enum"), "BankType"), "Character")
	if not (fetch and numSlots and itemInfo) or not isInt(bankType) then
		return nil, "skipped: this client has no bank tab functions"
	end
	if canView then
		local allowed = call(st, canView, bankType)
		if st.bad or allowed ~= true then -- any answer but true stores nothing (9.3)
			return nil, "skipped: the bank may not be viewed"
		end
	end
	local tabs = S.table(call(st, fetch, bankType))
	if st.bad or not tabs then
		return nil, "skipped: the bank tabs are not readable"
	end
	local sum, slots, unreadable, tabCount, cut = {}, 0, 0, 0, false
	for seq, tab in ipairs(tabs) do
		if seq > MAX_BANK_TABS then
			cut = true
			break
		end
		tabCount = seq
		st.bad = false
		local bag = get(st, tab, "ID")
		local size = isInt(bag) and call(st, numSlots, bag) or nil
		if st.bad or not within(size, 0, MAX_ID) then
			unreadable = unreadable + 1
		else
			cut = cut or size > MAX_BAG_SLOTS
			for slot = 1, math.min(size, MAX_BAG_SLOTS) do
				slots = slots + 1
				st.bad = false
				local info = call(st, itemInfo, bag, slot)
				local id, count = get(st, info, "itemID"), get(st, info, "stackCount")
				if st.bad then
					unreadable = unreadable + 1
				elseif info ~= nil then
					if within(id, 1, MAX_ID) and within(count, 1, MAX_ID) then
						add(sum, id, count)
					else
						unreadable = unreadable + 1
					end
				end
			end
		end
	end
	if tabCount == 0 then
		return nil, "skipped: the bank shows no tabs"
	elseif slots == 0 then
		return nil, "skipped: the bank slots are not readable" -- a closed bank shows no slots
	end
	local items, truncated = stock(sum, MAX_BANK)
	local status = "captured " .. #items .. " kinds of item"
		.. (truncated and (" (the first " .. MAX_BANK .. ")") or "")
		.. (cut and (" (cut at " .. MAX_BANK_TABS .. " tabs of " .. MAX_BAG_SLOTS .. " slots)") or "")
		.. (unreadable > 0 and (" (partial: " .. unreadable .. " could not be read)") or "")
	return { at = now, items = items, truncated = (truncated or cut) or nil }, status
end

-- AzerothOracleDB.chars[key].bank -> the part `bank`, or nil.
function Parts.bank(chars)
	local rec = chars and chars.bank
	if type(rec) ~= "table" or not within(rec.at, 0, MAX_ID * 4) then
		return nil
	end
	local items, truncated = stock(storedSum(rec.items), MAX_BANK)
	return { at = rec.at, items = items, truncated = (truncated or rec.truncated == true) or nil,
		late = rec.late == true or nil }
end

---------------------------------------------------------------------------------------------------
-- mail (read while the mailbox is open)

-- The inbox as the mailbox shows it: the number of mails, the money attached and the items attached. No sender, no
-- subject and no text is read: GetInboxHeaderInfo returns the sender and the subject as its third and fourth
-- value, and the two small functions below drop every value but the ones named, so neither is ever held, tested
-- or stored. CheckInbox, which asks the server, is not called: Blizzard's own window does that when it opens.
-- GetInboxNumItems (shown, total): Blizzard_MailFrame/MailFrame.lua:317
-- GetInboxHeaderInfo (.., money, CODAmount, .., itemCount): the same file, :1645 (all values named at :340; the
--   sixth is the cash on delivery amount, read alone at :476). The items of a mail sent cash on delivery are not
--   the player's until it is paid, so they are not counted; the mail is.
-- GetInboxItem (name, itemID, texture, count, quality, canUse, isCurrency): the same file, :712
-- That file's TOC loads it for the game type `mainline`; whether that covers Forever is unverified until tried in
-- the real client.
local function mailMoneyAndCount(header, index)
	local _, _, _, _, money, cod, _, itemCount = header(index)
	return money, itemCount, cod
end

local function mailItem(item, index, attachment)
	local _, id, _, count, _, _, isCurrency = item(index, attachment)
	return id, count, isCurrency
end

function Parts.readMail(now)
	local S = Safe()
	local numItems = S.api(nil, "GetInboxNumItems")
	local header = S.api(nil, "GetInboxHeaderInfo")
	local item = S.api(nil, "GetInboxItem")
	if not (numItems and header and item) then
		return nil, "skipped: this client has no inbox functions"
	end
	local shown, total = S.read("capture.mail", numItems)
	if not within(shown, 0, MAX_ID) then
		return nil, "skipped: the inbox is not readable"
	end
	local sum, money, unreadable, onDelivery = {}, 0, 0, 0
	local partial = (isInt(total) and total > shown) or shown > MAX_MAILS
	for i = 1, math.min(shown, MAX_MAILS) do
		local ok, coins, attachments, cod = pcall(mailMoneyAndCount, header, i)
		if not ok or S.isSecret(coins) or S.isSecret(attachments) or S.isSecret(cod) then
			unreadable = unreadable + 1
		else
			if within(coins, 1, MAX_ID * 4) then
				money = money + coins
			end
			if type(cod) == "number" and cod > 0 then
				onDelivery = onDelivery + 1
			elseif within(attachments, 1, MAX_ID) then
				for j = 1, MAX_ATTACHMENTS do
					local got, id, count, currency = pcall(mailItem, item, i, j)
					if not got or S.isSecret(id) or S.isSecret(count) or S.isSecret(currency) then
						unreadable = unreadable + 1
					elseif id ~= nil and currency ~= true then
						if within(id, 1, MAX_ID) and within(count, 1, MAX_ID) then
							add(sum, id, count)
						else
							unreadable = unreadable + 1
						end
					end
				end
			end
		end
	end
	local items, truncated = stock(sum, MAX_MAIL)
	local status = "captured " .. shown .. " mails, " .. #items .. " kinds of item"
		.. (truncated and (" (the first " .. MAX_MAIL .. ")") or "")
		.. (partial and " (the mailbox shows only part of your mail)" or "")
		.. (onDelivery > 0 and (" (" .. onDelivery .. " cash on delivery, not counted)") or "")
		.. (unreadable > 0 and (" (partial: " .. unreadable .. " could not be read)") or "")
	return { at = now, mails = math.min(shown, 100000), money = money, items = items, truncated = truncated or nil,
		partial = partial or nil }, status
end

-- AzerothOracleDB.chars[key].mail -> the part `mail`, or nil.
function Parts.mail(chars)
	local rec = chars and chars.mail
	if type(rec) ~= "table" or not within(rec.at, 0, MAX_ID * 4) or not within(rec.mails, 0, 100000)
		or not (isInt(rec.money) and rec.money >= 0) then
		return nil
	end
	local items, truncated = stock(storedSum(rec.items), MAX_MAIL)
	return { at = rec.at, mails = rec.mails, money = rec.money, items = items,
		truncated = (truncated or rec.truncated == true) or nil, partial = rec.partial == true or nil,
		late = rec.late == true or nil }
end

---------------------------------------------------------------------------------------------------
-- the player's own auctions (read while the auction house is open, when the client's list has arrived)

-- A copper amount of at least 1 for one item of an auction of `quantity` items, or nil.
local function perItem(amount, quantity)
	if type(amount) ~= "number" or amount ~= amount or amount < 1 or amount > MAX_COPPER then
		return nil
	end
	return math.max(1, ns.Util.round(amount / quantity))
end

-- The price of one item of an owned auction: the buyout divided by the quantity, rounded (5.2). This is the rule
-- the scan uses for an item listing (9.4). Unverified until tried in the real client: the client posts a
-- commodity with a price per unit (PostCommodity(item, duration, quantity, unitPrice),
-- Blizzard_APIDocumentationGenerated/AuctionHouseDocumentation.lua:864-875), so the buyout it hands back for an
-- owned stack of a commodity may already be per unit. Then this division gives a price too low by the size of the
-- stack, and this one function is the place to change (docs/contracts.md 14, row 47).
function Parts.auctionUnit(buyout, quantity)
	return perItem(buyout, quantity)
end

-- One stored row { id, count, unit?, bid?, timeLeft? } from values that were read, or nil when the item or the
-- count is not usable. A price or a time that cannot be real is left out and the row is kept.
local function auctionRow(id, count, unit, bid, timeLeft)
	if not within(id, 1, MAX_ID) or not within(count, 1, MAX_ID) then
		return nil
	end
	local row = { id = id, count = count }
	if within(unit, 1, MAX_COPPER) then
		row.unit = unit
	end
	if within(bid, 1, MAX_COPPER) then
		row.bid = bid
	end
	if type(timeLeft) == "number" and timeLeft == timeLeft and timeLeft >= 0 and timeLeft <= MAX_ID then
		row.timeLeft = math.floor(timeLeft)
	end
	return row
end

-- By item, then the cheapest first; rows without a buyout after those with one.
local function auctionLess(a, b)
	if a.id ~= b.id then
		return a.id < b.id
	end
	local x, y = a.unit or math.huge, b.unit or math.huge
	if x ~= y then
		return x < y
	end
	x, y = a.bid or math.huge, b.bid or math.huge
	if x ~= y then
		return x < y
	end
	return a.count < b.count
end

-- Sorts the rows and keeps the first MAX_AUCTIONS. Returns the rows and whether some were cut.
local function auctionList(rows)
	table.sort(rows, auctionLess)
	local cut = #rows > MAX_AUCTIONS
	for i = #rows, MAX_AUCTIONS + 1, -1 do
		rows[i] = nil
	end
	return rows, cut
end

-- The auctions the player has up, as the client holds them. Returns record, status; record is nil when nothing
-- could be read. Listen only: Blizzard's own Auctions tab asks the server for the list
-- (C_AuctionHouse.QueryOwnedAuctions, Blizzard_AuctionHouseUI/Shared/Blizzard_AuctionHouseFrame.lua:777); this
-- addon never does, and reads what is there when the client says the list arrived (OWNED_AUCTIONS_UPDATED,
-- AuctionHouseDocumentation.lua:1485).
-- C_AuctionHouse.GetOwnedAuctionInfo, GetNumOwnedAuctions, HasFullOwnedAuctionResults: the three functions the
--   Auctions tab hands to its list, Blizzard_AuctionHouseUI/Shared/Blizzard_AuctionHouseAuctionsFrame.lua:236
--   (a Shared file); documented in AuctionHouseDocumentation.lua:561, :543 and :761
-- The row is OwnedAuctionInfo (:1687-1702): itemKey, status, quantity, timeLeftSeconds, bidAmount, buyoutAmount.
--   No other field is read: not the auction id, not the link, not the bidder.
-- Enum.AuctionStatus.Sold (:1514-1522): a sold auction waits for its money and is no listing any more.
-- Blizzard_AuctionHouseUI's TOC names the game types mainline, cata and mists; whether that covers Forever, and
-- whether the event fires there, is unverified until tried in the real client.
function Parts.readAuctions(now)
	local S = Safe()
	local numOwned = S.api("C_AuctionHouse", "GetNumOwnedAuctions")
	local ownedInfo = S.api("C_AuctionHouse", "GetOwnedAuctionInfo")
	local hasFull = S.api("C_AuctionHouse", "HasFullOwnedAuctionResults")
	if not (numOwned and ownedInfo) then
		return nil, "skipped: this client has no owned-auction functions"
	end
	local st = { bad = false }
	local total = call(st, numOwned)
	if st.bad or not within(total, 0, MAX_ID) then
		return nil, "skipped: the list of your auctions is not readable"
	end
	local complete = true
	if hasFull then
		st.bad = false
		complete = call(st, hasFull) == true and not st.bad
	end
	if total == 0 and not complete then
		return nil, "skipped: your auctions have not loaded yet"
	end
	st.bad = false
	local sold = get(st, get(st, S.global("Enum"), "AuctionStatus"), "Sold")
	local rows, unreadable, soldCount = {}, 0, 0
	for i = 1, math.min(total, MAX_AUCTION_ROWS) do
		st.bad = false
		local info = call(st, ownedInfo, i)
		local id = get(st, get(st, info, "itemKey"), "itemID")
		local status, quantity = get(st, info, "status"), get(st, info, "quantity")
		local buyout, bid = get(st, info, "buyoutAmount"), get(st, info, "bidAmount")
		local timeLeft = get(st, info, "timeLeftSeconds")
		if st.bad or info == nil then
			unreadable = unreadable + 1
		elseif isInt(sold) and status == sold then
			soldCount = soldCount + 1
		elseif not within(quantity, 1, MAX_ID) then
			unreadable = unreadable + 1
		else
			local row = auctionRow(id, quantity, Parts.auctionUnit(buyout, quantity), perItem(bid, quantity), timeLeft)
			if row then
				rows[#rows + 1] = row
			else
				unreadable = unreadable + 1
			end
		end
	end
	local found = #rows
	local items, cut = auctionList(rows)
	-- `truncated`: the addon's own limits cut the list. `partial`: the game did not hand over all of it.
	local truncated = cut or total > MAX_AUCTION_ROWS
	local partial = unreadable > 0 or not complete
	local status = "captured " .. #items .. " auctions"
		.. (cut and (" (the first " .. MAX_AUCTIONS .. " of " .. found .. ")") or "")
		.. (soldCount > 0 and (" (" .. soldCount .. " sold)") or "")
		.. (not complete and " (the client holds only part of the list)" or "")
		.. (unreadable > 0 and (" (partial: " .. unreadable .. " could not be read)") or "")
	return { at = now, items = items, partial = partial or nil, truncated = truncated or nil }, status
end

-- AzerothOracleDB.chars[key].auctions -> the part `auctions`, or nil.
function Parts.auctions(chars)
	local rec = chars and chars.auctions
	if type(rec) ~= "table" or not within(rec.at, 0, MAX_ID * 4) or type(rec.items) ~= "table" then
		return nil
	end
	local rows = {}
	for _, it in ipairs(rec.items) do
		local row = type(it) == "table" and auctionRow(it.id, it.count, it.unit, it.bid, it.timeLeft)
		if row then
			rows[#rows + 1] = row
		end
	end
	local items, cut = auctionList(rows)
	return { at = rec.at, items = items, partial = rec.partial == true or nil,
		truncated = (cut or rec.truncated == true) or nil }
end

---------------------------------------------------------------------------------------------------
-- guild bank (read while it is open, one tab at a time)

-- The item tab the player is looking at. Returns tab, record, status; tab is nil when nothing could be read. Only
-- that tab is read: the client holds a tab's slots after Blizzard's window asked the server for them, and this
-- addon never asks (no QueryGuildBankTab). The log, the money and the tab names are not read.
-- GetGuildBankTabInfo (name, icon, isViewable, ..): Blizzard_GuildBankUI/Mainline/Blizzard_GuildBankUI.lua:295 and
--   :532. Its first value is the name the guild gave the tab; the small function below drops every value but the
--   third, so the name is never held, tested or stored. A tab the character may not view is skipped, so it is
--   not stored as an empty tab: it comes back as tab, nil, status, and Game/Capture.lua drops what it had stored
--   of that tab. An answer that cannot be read (an error, a secret value) skips the tab and drops nothing. Read
--   when the client has the function; a client without it is read as before.
-- GetCurrentGuildBankTab: Blizzard_GuildBankUI/Mainline/Blizzard_GuildBankUI.lua:154
-- GetNumGuildBankTabs: the same file, :160
-- GetGuildBankItemInfo (texture, itemCount, ..): the same file, :195
-- GetGuildBankItemLink: the same file, :202
-- That file is loaded for the game type `mainline`; whether that covers Forever is unverified until tried in the
-- real client.
local function tabViewable(info, tab)
	local _, _, viewable = info(tab)
	return viewable
end

function Parts.readGuildBankTab(now)
	local S = Safe()
	local tabInfo = S.api(nil, "GetGuildBankTabInfo")
	local currentTab = S.api(nil, "GetCurrentGuildBankTab")
	local numTabs = S.api(nil, "GetNumGuildBankTabs")
	local itemInfo = S.api(nil, "GetGuildBankItemInfo")
	local itemLink = S.api(nil, "GetGuildBankItemLink")
	if not (currentTab and numTabs and itemInfo and itemLink) then
		return nil, nil, "skipped: this client has no guild bank functions"
	end
	local tab = S.read("capture.guildBank", currentTab)
	local tabs = S.read("capture.guildBank", numTabs)
	if not within(tab, 1, MAX_GUILD_TABS) or not isInt(tabs) or tab > tabs then
		return nil, nil, "skipped: no item tab is shown"
	end
	if tabInfo then
		local ok, viewable = pcall(tabViewable, tabInfo, tab)
		if not ok or S.isSecret(viewable) then
			return nil, nil, "skipped: this tab may not be viewed"
		end
		if not viewable then
			return tab, nil, "skipped: this tab may not be viewed"
		end
	end
	local sum, unreadable = {}, 0
	local st = { bad = false }
	for slot = 1, GUILD_TAB_SLOTS do
		local _, count = S.read("capture.guildBank", itemInfo, tab, slot)
		if within(count, 1, MAX_ID) then
			st.bad = false
			local link = call(st, itemLink, tab, slot)
			local id = not st.bad and type(link) == "string" and tonumber(string.match(link, "item:(%d+)")) or nil
			if within(id, 1, MAX_ID) then
				add(sum, id, count)
			else
				unreadable = unreadable + 1
			end
		end
	end
	local items = stock(sum, MAX_GUILD_BANK)
	local status = "captured tab " .. tab .. ": " .. #items .. " kinds of item"
		.. (unreadable > 0 and (" (partial: " .. unreadable .. " could not be read)") or "")
	return tab, { at = now, items = items }, status
end

-- AzerothOracleDB.chars[key].guildBank -> the part `guildBank`, or nil. At most 1,000 item rows over all tabs: a
-- tab that no longer fits is cut or left out and `truncated` says so.
function Parts.guildBank(chars)
	local rec = chars and chars.guildBank
	local stored = type(rec) == "table" and rec.tabs
	if type(stored) ~= "table" then
		return nil
	end
	local tabs, newest, left, truncated = {}, 0, MAX_GUILD_BANK, false
	for tab = 1, MAX_GUILD_TABS do
		local t = stored[tab]
		if type(t) == "table" and within(t.at, 0, MAX_ID * 4) then
			local items, cut = stock(storedSum(t.items), left)
			if cut then
				truncated = true
			end
			left = left - #items
			tabs[#tabs + 1] = { tab = tab, at = t.at, items = items }
			if t.at > newest then
				newest = t.at
			end
		end
	end
	if #tabs == 0 then
		return nil
	end
	return { at = newest, tabs = tabs, truncated = truncated or nil, late = rec.late == true or nil }
end

---------------------------------------------------------------------------------------------------
-- others: the player's other characters, from what this addon saved for them

-- A profession list -> at most 12 clean rows by skillLine, and whether more were cut.
local function professionList(list)
	local out, seen = {}, {}
	if type(list) == "table" then
		for _, p in ipairs(list) do
			local name = type(p) == "table" and clean(p.name)
			if name and isInt(p.skillLine) and isInt(p.skill) and isInt(p.max) and not seen[p.skillLine] then
				seen[p.skillLine] = true
				out[#out + 1] = { skillLine = p.skillLine, name = name, skill = p.skill, max = p.max }
			end
		end
	end
	table.sort(out, function(a, b)
		return a.skillLine < b.skillLine
	end)
	local cut = #out > MAX_OTHER_PROFESSIONS
	for i = #out, MAX_OTHER_PROFESSIONS + 1, -1 do
		out[i] = nil
	end
	return out, cut
end

-- A record of AzerothOracleDB.chars[key].about -> a clean copy with the named fields only, and whether its
-- professions were cut at 12 (now, or when the record was saved); or nil.
local function aboutRecord(rec)
	if type(rec) ~= "table" then
		return nil
	end
	local name, realm, class = clean(rec.name), clean(rec.realm), clean(rec.class, MAX_CLASS)
	if not (name and realm and class and within(rec.level, 1, 1000) and within(rec.at, 0, MAX_ID * 4)) then
		return nil
	end
	local professions, cut = professionList(rec.professions)
	return { name = name, realm = realm, class = class, level = rec.level,
		money = isInt(rec.money) and rec.money >= 0 and rec.money or nil,
		professions = professions, at = rec.at }, cut or rec.truncated == true
end

-- The record of one character from its snapshot (a built one, or a decoded saved one): name, realm, class, level,
-- money, professions and the time of the snapshot, and `truncated = true` when it had more than 12 professions.
-- `key` ("<Realm>-<Name>") gives the name when the snapshot has none. nil when the character cannot be named.
function Parts.about(snapshot, key)
	if type(snapshot) ~= "table" or type(snapshot.character) ~= "table" then
		return nil
	end
	local c = snapshot.character
	local name = c.name
	if name == nil and type(key) == "string" then
		name = string.match(key, "^[^%-]*%-(.+)$")
	end
	local rec, cut = aboutRecord({
		name = name, realm = c.realm, class = c.class, level = c.level,
		money = type(snapshot.money) == "table" and snapshot.money.copper or nil,
		professions = type(snapshot.professions) == "table" and snapshot.professions.list or nil,
		at = snapshot.savedAt,
	})
	if rec and cut then
		rec.truncated = true
	end
	return rec
end

-- A short mark of a saved AO1.snap text: the length and the checksum its envelope names (6), or its size when it
-- has no envelope. Two texts of one character with the same mark are the same text for this purpose.
local function markOf(saved)
	local mark = string.match(saved, "^AO1%.snap%.(%d+%.%x+)%.") or ("size " .. #saved)
	return string.sub(mark, 1, MAX_MARK)
end

-- Whether the saved text of `key` still has to be looked at: the character has no record, and its text is not one
-- that gave none before. No decode, a few table reads.
local function unread(db, key)
	local saved = db.snapshots[key]
	local chars = db.chars[key]
	if type(saved) ~= "string" or (type(chars) == "table" and chars.about ~= nil) then
		return false
	end
	return not (type(chars) == "table" and chars.aboutSkip == markOf(saved))
end

-- A character saved by a version that kept no record: its saved AO1.snap text is decoded once and the record is
-- kept in chars[key].about, so the text is never decoded for this again. A text that gives no record leaves its
-- mark in chars[key].aboutSkip, in the saved data, and is tried again only when that character's saved text is
-- another one. Not in combat: a decode is slow. Returns record, cut, waiting; `waiting` says the text could not
-- be looked at now. `budget.left` is the number of texts that may still be decoded: one a build, one a step.
local function fromSaved(db, key, budget)
	local saved = db.snapshots[key]
	if type(saved) ~= "string" then
		return nil, false, false
	end
	local chars = db.chars[key]
	local mark = markOf(saved)
	if type(chars) == "table" and chars.aboutSkip == mark then
		return nil, false, false
	end
	if budget.left < 1 or not Safe().outOfCombat() then
		return nil, false, true
	end
	budget.left = budget.left - 1
	local ok, kind, payload = pcall(ns.Codec.decode, saved, "snap")
	local rec = ok and kind == "snap" and Parts.about(payload, key) or nil
	if type(chars) ~= "table" then
		chars = {}
		db.chars[key] = chars
	end
	if not rec then
		chars.aboutSkip = mark
		return nil, false, false
	end
	chars.about, chars.aboutSkip = rec, nil
	local listed, cut = aboutRecord(rec)
	return listed, cut, false
end

-- The keys of AzerothOracleDB other than `ownKey`, in the bytewise order of the keys: the same on every build and
-- every step.
local function otherKeys(db, ownKey)
	local seen, keys = {}, {}
	for _, source in ipairs({ db.chars, db.snapshots }) do
		for key in pairs(source) do
			if type(key) == "string" and key ~= ownKey and not seen[key] then
				seen[key] = true
				keys[#keys + 1] = key
			end
		end
	end
	table.sort(keys, ns.Util.bytesLess)
	return keys
end

-- The part `others`: the characters of AzerothOracleDB other than `ownKey` that were saved in the last 180 days,
-- the 20 saved last, by key. A character saved longer ago is not listed; its saved data stays. `truncated` says
-- that the part is not all there is: a character was left out at 20, the professions of one were cut at 12, or a
-- saved text could not be looked at yet. A build decodes at most one saved text, the first in the order of the
-- keys, and none in combat; the steps below look at the others (9.2). nil when there is none, or while this
-- character's own key cannot be read.
function Parts.others(now, ownKey)
	if type(ownKey) ~= "string" then
		return nil
	end
	local db = ns.Init.db()
	local keys = otherKeys(db, ownKey)
	local found, truncated, budget = {}, false, { left = 1 }
	for _, key in ipairs(keys) do
		local chars = db.chars[key]
		local stored = type(chars) == "table" and chars.about or nil
		local rec, cut = aboutRecord(stored)
		if not rec and stored == nil then
			local waiting
			rec, cut, waiting = fromSaved(db, key, budget)
			truncated = truncated or waiting
		end
		if rec and now - rec.at <= OTHERS_SECONDS then
			found[#found + 1] = { key = key, rec = rec }
			truncated = truncated or cut
		end
	end
	if #found == 0 then
		return nil
	end
	if #found > MAX_OTHERS then
		truncated = true
		table.sort(found, function(a, b)
			if a.rec.at ~= b.rec.at then
				return a.rec.at > b.rec.at
			end
			return ns.Util.bytesLess(a.key, b.key)
		end)
		for i = #found, MAX_OTHERS + 1, -1 do
			found[i] = nil
		end
		table.sort(found, function(a, b)
			return ns.Util.bytesLess(a.key, b.key)
		end)
	end
	local list = {}
	for i, f in ipairs(found) do
		list[i] = f.rec
	end
	return { at = now, list = list, truncated = truncated or nil }
end

---------------------------------------------------------------------------------------------------
-- parts switched off in Settings go from every character (9.8)

local function ownKey()
	local key = ns.Snapshot.key()
	return type(key) == "string" and key or nil
end

-- The parts switched off in Settings, by name, in the order of the names. Runner hands this list to a tool as
-- ctx.off; nothing else of the settings leaves the window.
function Parts.offParts()
	local off = {}
	for name in pairs(ns.Init.PARTS) do
		if not ns.Init.partOn(name) then
			off[#off + 1] = name
		end
	end
	table.sort(off)
	return off
end

-- The parts that keep a record under chars[key]: the four read while their window is open.
Parts.STORED = { "bank", "mail", "guildBank", "auctions" }

-- The stored record of every part switched off goes from the entry of every character (Snapshot.save calls it).
function Parts.dropOff()
	local db = ns.Init.db()
	for _, name in ipairs(Parts.STORED) do
		if not ns.Init.partOn(name) then
			for _, record in pairs(db.chars) do
				if type(record) == "table" then
					record[name] = nil
				end
			end
		end
	end
end

-- The mark of a saved text that holds none of the parts in `off`: the text's own mark and those names. At most 40
-- plus 8 names, so chars[key].cleaned stays short.
local function cleanMark(saved, off)
	return markOf(saved) .. "|" .. table.concat(off, ",")
end

-- Whether the saved text of `key` may still hold a part that is switched off: something is off, and the text is
-- not one that was written or looked at with those parts off. No decode.
local function uncleaned(db, key, off)
	local saved = db.snapshots[key]
	if #off == 0 or type(saved) ~= "string" then
		return false
	end
	local chars = db.chars[key]
	return not (type(chars) == "table" and chars.cleaned == cleanMark(saved, off))
end

-- The save of this character wrote `text` with the parts of now switched off: it holds none of them.
function Parts.markClean(key, text)
	local db = ns.Init.db()
	local chars = db.chars[key]
	if type(chars) == "table" and type(text) == "string" then
		local off = Parts.offParts()
		chars.cleaned = #off > 0 and cleanMark(text, off) or nil
	end
end

-- How many saved texts of other characters may still hold a part that is switched off. No decode.
function Parts.cleanWaiting()
	local own = ownKey()
	local off = Parts.offParts()
	if not own or #off == 0 then
		return 0
	end
	local db = ns.Init.db()
	local n = 0
	for key in pairs(db.snapshots) do
		if type(key) == "string" and key ~= own and uncleaned(db, key, off) then
			n = n + 1
		end
	end
	return n
end

-- One text: decoded, the parts switched off taken out, and written again when one was there. A text that cannot
-- be decoded cannot be looked at, so it goes.
local function cleanText(db, key, off)
	local saved = db.snapshots[key]
	local chars = db.chars[key]
	if type(chars) ~= "table" then
		chars = {}
		db.chars[key] = chars
	end
	local ok, kind, payload = pcall(ns.Codec.decode, saved, "snap")
	if not (ok and kind == "snap" and type(payload) == "table") then
		db.snapshots[key], chars.cleaned = nil, nil
		return
	end
	local changed = false
	for _, name in ipairs(off) do
		if payload[name] ~= nil then
			payload[name] = nil
			changed = true
		end
	end
	if changed then
		local ok2, text = pcall(ns.Codec.encode, "snap", payload)
		if not (ok2 and type(text) == "string") then
			db.snapshots[key], chars.cleaned = nil, nil
			return
		end
		db.snapshots[key] = text
		chars.fingerprint = nil -- the saved text no longer holds what the fingerprint was taken of
		saved = text
	end
	chars.cleaned = cleanMark(saved, off)
end

-- One step: the first saved text in the order of the keys that may still hold a part switched off is looked at.
-- Nothing in combat. Returns whether a text was looked at, and how many still wait.
function Parts.cleanStep()
	local own = ownKey()
	local off = Parts.offParts()
	if not own or #off == 0 or not Safe().outOfCombat() then
		return false, Parts.cleanWaiting()
	end
	local db = ns.Init.db()
	local looked, left = false, 0
	for _, key in ipairs(otherKeys(db, own)) do
		if uncleaned(db, key, off) then
			if looked then
				left = left + 1
			else
				cleanText(db, key, off)
				looked = true
			end
		end
	end
	return looked, left
end

-- The logout save: a text of another character that may still hold a part switched off goes, since no step
-- runs after it.
function Parts.dropUncleaned()
	local own = ownKey()
	local off = Parts.offParts()
	if not own or #off == 0 then
		return 0
	end
	local db = ns.Init.db()
	local n = 0
	for _, key in ipairs(otherKeys(db, own)) do
		if uncleaned(db, key, off) then
			db.snapshots[key] = nil
			if type(db.chars[key]) == "table" then
				db.chars[key].cleaned = nil
			end
			n = n + 1
		end
	end
	return n
end

---------------------------------------------------------------------------------------------------
-- the older saves of other characters, one a step (9.2)

-- The first build after an update would have to decode the saved snapshot of every other character. That is the
-- one heavy job of this file, so it is spread: one text a step, out of combat, with a pause between two steps.
-- The steps start a while after login and again with the Refresh button of the window. A step that lands in
-- combat does nothing and waits for the end of the fight (Game/Init.lua calls othersResume). Nothing runs when no
-- text waits: no timer is set then.
Parts.OTHERS_SETTLE = 10 -- seconds after login before the first step
Parts.OTHERS_PAUSE = 0.5 -- seconds between two steps

local stepping, pausedByCombat = false, false

-- How many saved texts of other characters are still to be looked at. No decode.
function Parts.othersWaiting()
	local own = ownKey()
	if not own then
		return 0
	end
	local db = ns.Init.db()
	local n = 0
	for key in pairs(db.snapshots) do
		if type(key) == "string" and key ~= own and unread(db, key) then
			n = n + 1
		end
	end
	return n
end

-- One step: decodes the first saved text that waits, in the order of the keys, and keeps its record or its mark.
-- Nothing in combat. Returns whether a text was looked at, and how many still wait.
function Parts.othersStep()
	local own = ownKey()
	if not own or not Safe().outOfCombat() then
		return false, Parts.othersWaiting()
	end
	local db = ns.Init.db()
	local looked, left = false, 0
	for _, key in ipairs(otherKeys(db, own)) do
		if unread(db, key) then
			if looked then
				left = left + 1
			else
				fromSaved(db, key, { left = 1 })
				looked = true
			end
		end
	end
	return looked, left
end

local step

local function later(seconds)
	stepping = true
	C_Timer.After(seconds, function()
		ns.Init.try("others", step)
	end)
end

local function othersDue()
	return ns.Init.partOn("others") and Parts.othersWaiting() > 0
end

function step()
	stepping = false
	local cleaning = Parts.cleanWaiting() > 0
	if not cleaning and not ns.Init.partOn("others") then
		return
	end
	if not Safe().outOfCombat() then
		pausedByCombat = true -- no timer in combat: the end of the fight starts the steps again
		return
	end
	-- a text that may hold a part switched off goes first; one decode a step either way
	if cleaning then
		local _, waiting = Parts.cleanStep()
		if waiting > 0 or othersDue() then
			later(Parts.OTHERS_PAUSE)
		end
		return
	end
	local _, left = Parts.othersStep()
	-- the window's bar counts them down, when a Refresh started a count (9.8)
	local window = ns.UI and ns.UI.Window
	if window and type(window.setOthers) == "function" then
		window.setOthers(left, true)
	end
	if left > 0 then
		later(Parts.OTHERS_PAUSE)
	end
end

-- Starts the steps `delay` seconds from now (default: the pause between two steps), unless they run already or
-- nothing waits. Returns whether a step is now due.
function Parts.othersStart(delay)
	pausedByCombat = false
	local cleaning = Parts.cleanWaiting() > 0
	if not cleaning and not ns.Init.partOn("others") then
		return false -- switched off in Settings (9.8): no older save is decoded for its record
	end
	if stepping then
		return true
	end
	if not cleaning and Parts.othersWaiting() == 0 then
		return false
	end
	later(delay or Parts.OTHERS_PAUSE)
	return true
end

-- The fight is over: the steps go on when one was stopped by it.
function Parts.othersResume()
	if pausedByCombat then
		Parts.othersStart()
	end
end

---------------------------------------------------------------------------------------------------
-- the reminder of the Home view (9.6)

local STALE_SECONDS = 7 * 86400 -- as the Parts table of the snapshot card (11.9)
local LATE_WORDS = "changed as you closed it"

-- Whether the character rests in a city or an inn right now. IsResting answers true or 1 for resting; anything
-- else, a secret value or a client without the function is "not known", and that is no.
-- IsResting: Blizzard_UnitFrame/Mainline/PlayerFrame.lua:505.
function Parts.resting()
	local S = Safe()
	local f = S.api(nil, "IsResting")
	if not f then
		return false
	end
	local resting = S.read("home.resting", f)
	return resting == true or resting == 1
end

-- Whether the character is in a guild right now. IsInGuild answers true or 1 for a member; anything else, a
-- secret value or a client without the function is "not known", and that is no.
-- IsInGuild: Blizzard_ChatFrameBase/Shared/ChatFrameEditBox.lua:600, a file its TOC loads for every game type;
-- documented in Blizzard_APIDocumentationGenerated/PlayerScriptDocumentation.lua:1324.
function Parts.inGuild()
	local S = Safe()
	local f = S.api(nil, "IsInGuild")
	if not f then
		return false
	end
	local member = S.read("home.guild", f)
	return member == true or member == 1
end

-- "Not read lately: bank (9 days), mailbox (never)", or nil when there is nothing to say: the parts that are read
-- only while their window is open and were not read lately. Bank and mailbox when their record is older than 7
-- days or does not exist (a part this client has no functions to read is never named); the guild bank only when
-- it has a record and the character is in a guild, by its oldest tab; any of them when its window closed on a
-- change that was not read (`late`). The oldest first, a part never read last, at most three. Reads the stored
-- records, and IsInGuild when a guild bank tab is stored: no decode, nothing built.
function Parts.reminder(now)
	local S = Safe()
	local key = ns.Snapshot.key()
	if type(key) ~= "string" then
		return nil
	end
	local chars = ns.Snapshot.chars(key, false)
	chars = type(chars) == "table" and chars or {}
	local found = {}
	-- a part the player switched off in Settings (9.8) is not asked for
	local function consider(part, label, at, late, readable)
		if not ns.Init.partOn(part) then
			return
		end
		if at == nil then
			if readable then
				found[#found + 1] = { label = label, order = #found }
			end
		elseif late or now - at > STALE_SECONDS then
			found[#found + 1] = { label = label, at = at, late = late, order = #found }
		end
	end
	-- a record counts when Parts.bank, Parts.mail and Parts.guildBank would make a part of it; its items are not
	-- looked at here
	local bank, mail, guild = chars.bank, chars.mail, chars.guildBank
	local hasBank = type(bank) == "table" and within(bank.at, 0, MAX_ID * 4)
	consider("bank", "bank", hasBank and bank.at or nil, hasBank and bank.late == true,
		S.api("C_Bank", "FetchPurchasedBankTabData") ~= nil)
	local hasMail = type(mail) == "table" and within(mail.at, 0, MAX_ID * 4) and within(mail.mails, 0, 100000)
		and isInt(mail.money) and mail.money >= 0
	consider("mail", "mailbox", hasMail and mail.at or nil, hasMail and mail.late == true,
		S.api(nil, "GetInboxNumItems") ~= nil)
	local tabs = type(guild) == "table" and guild.tabs
	if type(tabs) == "table" then
		local oldest
		for tab = 1, MAX_GUILD_TABS do
			local t = tabs[tab]
			if type(t) == "table" and within(t.at, 0, MAX_ID * 4) and (not oldest or t.at < oldest) then
				oldest = t.at
			end
		end
		-- a character that left its guild keeps the tabs it saw; they are not asked for again
		if oldest and Parts.inGuild() then
			consider("guildBank", "guild bank", oldest, guild.late == true, false)
		end
	end
	if #found == 0 then
		return nil
	end
	table.sort(found, function(a, b)
		if (a.at == nil) ~= (b.at == nil) then
			return a.at ~= nil
		end
		if a.at ~= b.at then
			return a.at < b.at
		end
		return a.order < b.order
	end)
	local names = {}
	for i = 1, math.min(#found, 3) do
		local f = found[i]
		-- a part named for its age is older than 7 days, so the days are always several
		names[i] = f.label .. " (" .. (f.at == nil and "never" or f.late and LATE_WORDS
			or (math.floor((now - f.at) / 86400) .. " days")) .. ")"
	end
	return "Not read lately: " .. table.concat(names, ", ")
end

