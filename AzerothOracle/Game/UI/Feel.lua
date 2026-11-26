local _, ns = ...
ns.UI = ns.UI or {}
ns.UI.Feel = ns.UI.Feel or {}
local Feel = ns.UI.Feel

-- How the window answers the hand (9.8, "How the panel feels"): the click sound, the fade of a new card, the press
-- of a tile, and the one progress bar. Everything here is the client's own: a StatusBar
-- (Blizzard_APIDocumentationGenerated/SimpleStatusBarAPIDocumentation.lua:229 SetMinMaxValues, :355 SetValue, :318
-- SetStatusBarTexture, :282 SetStatusBarColor; Blizzard_Menu/Compositor.lua:191 creates one by that name), its
-- texture Interface\TargetingFrame\UI-StatusBar (Blizzard_RaidUI/Mainline/Blizzard_RaidUI.xml:381), PlaySound
-- (Blizzard_APIDocumentationGenerated/SoundDocumentation.lua:52) with SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON
-- (Blizzard_SharedXML/Mainline/SoundKitConstants.lua:48), as Blizzard_SharedXML/HelpTip.lua:386 plays it. No file
-- of the addon holds a sound or a picture. The fade is the frame's own OnUpdate and SetAlpha, not Blizzard's
-- UIFrameFadeIn: that one keeps a list shared with Blizzard's own frames, which code of an addon should not touch.
-- Nothing runs per frame unless a bar moves or a card fades, and a bar moves only while it is visible (Feel.pause,
-- Feel.resume); a fade's handler goes when the fade is done.

local BAR_TEXTURE = "Interface\\TargetingFrame\\UI-StatusBar"
local BLOCK = 0.3 -- the moving block, as a share of the bar's width
local SPEED = 0.8 -- bar widths a second

local function settings()
	return ns.Init.db().settings
end

function Feel.soundOn()
	return settings().sound ~= false
end

function Feel.lessMotion()
	return settings().lessMotion == true
end

-- The click sound of the window's own controls (tiles, example rows, suggestions, tick boxes). The client's panel
-- buttons bring their own.
function Feel.click()
	if not Feel.soundOn() then
		return false
	end
	local kit = ns.Safe.global("SOUNDKIT")
	local id = type(kit) == "table" and kit.IG_MAINMENU_OPTION_CHECKBOX_ON
	local play = ns.Safe.api(nil, "PlaySound")
	if type(id) ~= "number" or not play then
		return false
	end
	return (pcall(play, id))
end

-- A click handler that sounds first.
function Feel.clicked(fn)
	return function(...)
		Feel.click()
		if fn then
			return fn(...)
		end
	end
end

Feel.FADE_SECONDS = 0.2

-- A new card fades in over a fifth of a second: the frame's alpha goes from 0 to 1 in its own OnUpdate, which the
-- client runs only while the frame is visible, and which is taken off once the alpha is 1. Not with Less motion,
-- and not while nobody can see it. The frame must have no OnUpdate of its own (the card pane has none).
function Feel.fadeIn(frame)
	if Feel.lessMotion() or not frame:IsVisible() then
		frame:SetScript("OnUpdate", nil)
		frame:SetAlpha(1)
		return false
	end
	local done = 0
	frame:SetAlpha(0)
	frame:SetScript("OnUpdate", function(self, elapsed)
		done = done + (type(elapsed) == "number" and elapsed or 0)
		if done >= Feel.FADE_SECONDS then
			self:SetAlpha(1)
			self:SetScript("OnUpdate", nil)
		else
			self:SetAlpha(done / Feel.FADE_SECONDS)
		end
	end)
	return true
end

-- A tile or a row darkens its back while the mouse button is down on it.
function Feel.pressable(button, back, rest, down)
	button:SetScript("OnMouseDown", function()
		if button:IsEnabled() then
			back:SetColorTexture(1, 1, 1, down)
		end
	end)
	button:SetScript("OnMouseUp", function()
		back:SetColorTexture(1, 1, 1, rest)
	end)
end

---------------------------------------------------------------------------------------------------
-- the progress bar

local Bar = {}
Bar.__index = Bar

-- The share of the way, as a whole percentage, or nil when there is no counted total.
function Feel.percent(done, total)
	if type(done) ~= "number" or type(total) ~= "number" or total <= 0 or done < 0 then
		return nil
	end
	return math.floor(math.min(done, total) / total * 100)
end

function Feel.newBar(parent, width, height)
	local self = setmetatable({ mode = "idle", width = width, at = 0 }, Bar)
	local bar = CreateFrame("StatusBar", nil, parent)
	bar:SetSize(width, height)
	bar:SetStatusBarTexture(BAR_TEXTURE)
	bar:SetStatusBarColor(0.9, 0.7, 0.1, 1)
	bar:SetMinMaxValues(0, 1)
	bar:SetValue(0)
	bar.back = bar:CreateTexture(nil, "BACKGROUND")
	bar.back:SetAllPoints()
	bar.back:SetColorTexture(0, 0, 0, 0.5)
	bar.block = bar:CreateTexture(nil, "ARTWORK")
	bar.block:SetTexture(BAR_TEXTURE)
	bar.block:SetVertexColor(0.9, 0.7, 0.1, 0.9)
	bar.block:SetSize(math.floor(width * BLOCK), height)
	bar.block:Hide()
	self.label = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.label:SetPoint("CENTER", bar, "CENTER", 0, 0)
	bar:Hide()
	self.bar = bar
	return self
end

local function placeBlock(self)
	local span = self.width * (1 + BLOCK)
	local x = (self.at % 1) * span - self.width * BLOCK
	self.bar.block:ClearAllPoints()
	self.bar.block:SetPoint("LEFT", self.bar, "LEFT", math.floor(x), 0)
end

-- One frame of the moving block (measured in tests/lua/game/feel_spec.lua).
function Bar:step(elapsed)
	self.at = self.at + elapsed * SPEED / (1 + BLOCK)
	placeBlock(self)
end

local function arm(self)
	local moving = self.mode == "busy" and not self.paused and not Feel.lessMotion()
	if moving and not self.armed then
		self.bar:SetScript("OnUpdate", function(_, elapsed)
			self:step(elapsed)
		end)
		self.armed = true
	elseif not moving and self.armed then
		self.bar:SetScript("OnUpdate", nil)
		self.armed = false
	end
end

-- A counted share: "7%". Returns false, and shows nothing, when there is no real total.
function Bar:count(done, total)
	local percent = Feel.percent(done, total)
	if not percent then
		return false
	end
	self.mode = "count"
	self.bar.block:Hide()
	self.bar:SetMinMaxValues(0, total)
	self.bar:SetValue(math.min(done, total))
	self.label:SetText(percent .. "%")
	self.bar:Show()
	arm(self)
	return true
end

-- Something runs and nobody counted how much: a block that moves, or with Less motion a block that stands. No
-- number is shown.
function Bar:busy(text)
	self.mode = "busy"
	self.bar:SetMinMaxValues(0, 1)
	self.bar:SetValue(0)
	self.label:SetText(text or "")
	if Feel.lessMotion() then
		self.at = 0.5
	end
	placeBlock(self)
	self.bar.block:Show()
	self.bar:Show()
	arm(self)
end

function Bar:stop()
	self.mode = "idle"
	self.label:SetText("")
	self.bar.block:Hide()
	self.bar:Hide()
	arm(self)
end

-- The window hid or came back: a hidden bar has no handler.
function Bar:pause(paused)
	self.paused = paused and true or false
	arm(self)
end

---------------------------------------------------------------------------------------------------
-- tick boxes on steps (9.8). A tick is a short key in AzerothOracleDB.chars[<character>].ticks, a list of at most
-- MAX_TICKS keys with the oldest first. It is the player's own note: Game/Snapshot.lua does not read that field,
-- so no snapshot, no saved text and no question holds it (tests/lua/game/ticks_spec.lua).

Feel.MAX_TICKS = 300
-- The kind of key the list holds. Up to 0.2 a table row's key was made of its first cell alone; those keys go
-- once, silently, the first time the list is read (`tickKeys` is then 2).
Feel.TICK_KEYS = 2

local function tickList(create)
	local key = ns.Snapshot.key()
	local record = key and ns.Snapshot.chars(key, create)
	if type(record) ~= "table" then
		return nil
	end
	if record.tickKeys ~= Feel.TICK_KEYS and (record.ticks ~= nil or create) then
		record.ticks = nil
		record.tickKeys = Feel.TICK_KEYS
	end
	if type(record.ticks) ~= "table" then
		if not create then
			return nil
		end
		record.ticks = {}
	end
	return record.ticks
end

-- The key of a step: the card's kind, and a checksum of its title, the heading and the step's own text.
function Feel.tickKey(card, heading, text)
	local crc = ns.Codec.crc32(tostring(card.title) .. "\1" .. tostring(heading) .. "\1" .. tostring(text))
	return tostring(card.kind) .. ":" .. string.format("%08x", crc)
end

function Feel.ticked(key)
	for _, k in ipairs(tickList(false) or {}) do
		if k == key then
			return true
		end
	end
	return false
end

function Feel.setTick(key, on)
	local list = tickList(true)
	if not list or type(key) ~= "string" then
		return false
	end
	for i = #list, 1, -1 do
		if list[i] == key or type(list[i]) ~= "string" then
			table.remove(list, i)
		end
	end
	if on then
		list[#list + 1] = key
		while #list > Feel.MAX_TICKS do
			table.remove(list, 1)
		end
	end
	return true
end
