-- Widget stub for the Game specs (unit E). Every method name below is a real widget method (checked against
-- Blizzard_APIDocumentationGenerated/Simple*APIDocumentation.lua at build 1.60.1.70959); calling any other method
-- raises, so a typo or an invented method fails a spec the way it would fail in the game.
--
--   local frames = require("tests.lua.stub.frames")
--   local createFrame = frames.new(world)  -- world carries env, frames, regions, knownEvents

local M = {}

local TEMPLATE_KEYS = { TitleText = true, CloseButton = true, ScrollBar = true, Inset = true, Instructions = true }
-- StatusBar and CheckButton: Blizzard_Menu/Compositor.lua:190-191 create both by these names.
local KINDS = { Frame = true, Button = true, EditBox = true, ScrollFrame = true, Slider = true, StatusBar = true,
	CheckButton = true }

local function fail(obj, name)
	error(("stub widget %s: method %s is not implemented (is it a real widget method? add it in frames.lua)")
		:format(tostring(rawget(obj, "_type")), tostring(name)), 3)
end

-- Rough text metrics: 7 px per character, 12 px per line.
local function lineCount(text, width, wrap)
	local lines = 0
	local perLine = math.max(1, math.floor(width / 7))
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		if wrap and #line > perLine then
			lines = lines + math.ceil(#line / perLine)
		else
			lines = lines + 1
		end
	end
	return lines
end

function M.new(world)
	local Widget = {}
	local createFrame

	local mt = {
		__index = function(t, k)
			local m = Widget[k]
			if m ~= nil then
				return m
			end
			if type(k) == "string" and (k:sub(1, 1) == "_" or TEMPLATE_KEYS[k]) then
				return nil
			end
			fail(t, k)
		end,
	}

	local function widget(kind, name, parent)
		return setmetatable({
			_type = kind, _name = name, _parent = parent, _shown = true, _points = {}, _scripts = {}, _events = {},
			_children = {}, _regions = {}, _w = 0, _h = 0, _text = "", _enabled = true, _alpha = 1,
		}, mt)
	end

	-- identity and tree
	function Widget:GetName() return self._name end
	function Widget:GetObjectType() return self._type end
	function Widget:GetParent() return self._parent end
	function Widget:SetParent(p) self._parent = p end
	function Widget:GetChildren() return unpack(self._children) end
	function Widget:GetRegions() return unpack(self._regions) end

	-- size and anchors
	function Widget:SetSize(w, h) self._w, self._h = w, h end
	function Widget:SetWidth(w) self._w = w end
	function Widget:SetHeight(h) self._h = h end
	function Widget:GetWidth() return self._w end
	function Widget:GetHeight() return self._h end
	function Widget:GetSize() return self._w, self._h end
	function Widget:SetPoint(point, rel, relPoint, x, y)
		if type(rel) == "number" then
			rel, relPoint, x, y = nil, nil, rel, relPoint
		end
		self._points[#self._points + 1] = { point, rel or self._parent, relPoint or point, x or 0, y or 0 }
	end
	function Widget:SetAllPoints() self._points = { { "TOPLEFT" }, { "BOTTOMRIGHT" } } end
	function Widget:ClearAllPoints() self._points = {} end
	function Widget:GetNumPoints() return #self._points end
	function Widget:GetPoint(i)
		local p = self._points[i or 1]
		if not p then
			return nil
		end
		return p[1], p[2], p[3], p[4], p[5]
	end
	function Widget:GetCenter() return self._cx or 400, self._cy or 300 end
	function Widget:GetEffectiveScale() return 1 end
	function Widget:SetScale() end
	function Widget:SetAlpha(a) self._alpha = a end
	function Widget:GetAlpha() return self._alpha end

	-- visibility
	function Widget:Show()
		local was = self._shown
		self._shown = true
		if not was and self._scripts.OnShow then
			self._scripts.OnShow(self)
		end
	end
	function Widget:Hide()
		local was = self._shown
		self._shown = false
		if was and self._scripts.OnHide then
			self._scripts.OnHide(self)
		end
	end
	function Widget:SetShown(s) if s then self:Show() else self:Hide() end end
	function Widget:IsShown() return self._shown end
	function Widget:IsVisible()
		local p = self
		while p do
			if not p._shown then
				return false
			end
			p = p._parent
		end
		return true
	end

	-- frame behaviour
	function Widget:SetFrameStrata(s) self._strata = s end
	function Widget:SetFrameLevel(l) self._level = l end
	function Widget:GetFrameLevel() return self._level or 1 end
	function Widget:SetMovable(m) self._movable = m end
	function Widget:SetClampedToScreen(c) self._clamped = c end
	function Widget:EnableMouse() end
	function Widget:EnableMouseWheel() end
	function Widget:RegisterForDrag() end
	function Widget:RegisterForClicks() end
	function Widget:StartMoving() self._moving = true end
	function Widget:StopMovingOrSizing() self._moving = false end

	-- events and scripts
	function Widget:RegisterEvent(event)
		if not world.knownEvents[event] then
			error(('Frame:RegisterEvent(): Attempt to register unknown event "%s"'):format(tostring(event)), 2)
		end
		self._events[event] = true
	end
	function Widget:UnregisterEvent(event) self._events[event] = nil end
	function Widget:UnregisterAllEvents() self._events = {} end
	function Widget:IsEventRegistered(event) return self._events[event] == true end
	function Widget:SetScript(name, fn) self._scripts[name] = fn end
	function Widget:GetScript(name) return self._scripts[name] end
	function Widget:HookScript(name, fn)
		local old = self._scripts[name]
		self._scripts[name] = function(...)
			if old then
				old(...)
			end
			fn(...)
		end
	end

	-- regions
	function Widget:CreateFontString(name, layer, template)
		local fs = widget("FontString", name, self)
		fs._layer, fs._template = layer, template
		self._regions[#self._regions + 1] = fs
		world.regions[#world.regions + 1] = fs
		return fs
	end
	function Widget:CreateTexture(name, layer)
		local t = widget("Texture", name, self)
		t._layer = layer
		self._regions[#self._regions + 1] = t
		return t
	end
	function Widget:SetTexture(path) self._texture = path end
	function Widget:SetHighlightTexture(path) self._highlight = path end
	-- Button (SimpleButtonAPIDocumentation.lua:433, 465, 325, 423)
	function Widget:SetNormalTexture(path) self._normal = path end
	function Widget:SetPushedTexture(path) self._pushed = path end
	function Widget:SetDisabledTexture(path) self._disabled = path end
	function Widget:SetNormalFontObject(f) self._font = f end
	-- Texture (SimpleTextureBaseAPIDocumentation.lua:403, 580; SimpleRegionAPIDocumentation.lua:191)
	function Widget:SetColorTexture(r, g, b, a) self._colorTexture = { r, g, b, a } end
	function Widget:SetTexCoord(...) self._texCoord = { ... } end
	function Widget:SetVertexColor(r, g, b, a) self._vertex = { r, g, b, a } end

	-- text (FontString, Button, EditBox)
	-- An EditBox fires OnTextChanged on SetText, as the client does (userInput false).
	function Widget:SetText(t)
		self._text = t == nil and "" or t
		if self._type == "EditBox" and self._scripts.OnTextChanged then
			self._scripts.OnTextChanged(self, false)
		end
	end
	function Widget:GetText() return self._text end
	function Widget:SetFontObject(f) self._font = f end
	function Widget:SetJustifyH(j) self._justifyH = j end
	function Widget:SetJustifyV(j) self._justifyV = j end
	function Widget:SetWordWrap(w) self._wrap = w end
	function Widget:SetTextColor(r, g, b) self._color = { r, g, b } end
	function Widget:SetSpacing(n) self._spacing = n end -- SimpleFontStringAPIDocumentation.lua
	function Widget:SetDrawLayer(layer) self._layer = layer end -- SimpleRegionAPIDocumentation.lua
	function Widget:GetStringHeight()
		return lineCount(self._text, self._w > 0 and self._w or 400, self._wrap ~= false) * 12
	end
	-- SimpleFontStringAPIDocumentation.lua:339, 442. Width counts the visible characters only (escape sequences
	-- such as |cff..., |r, |H...|h, |T...|t and |A...|a draw no letters; a texture counts as two).
	local function visible(text)
		local t = text:gsub("|T.-|t", "  "):gsub("|A.-|a", "  "):gsub("|H.-|h", ""):gsub("|h", "")
			:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("||", "|")
		return t
	end
	function Widget:GetStringWidth()
		local widest = 0
		for line in (visible(self._text) .. "\n"):gmatch("([^\n]*)\n") do
			widest = math.max(widest, #line * 7)
		end
		return widest
	end
	function Widget:IsTruncated()
		return self._wrap == false and self._w > 0 and self:GetStringWidth() > self._w
	end

	-- Button
	function Widget:Enable() self._enabled = true end
	function Widget:Disable() self._enabled = false end
	function Widget:IsEnabled() return self._enabled end
	function Widget:SetEnabled(e) self._enabled = e and true or false end
	-- SimpleButtonAPIDocumentation.lua:403: OnEnter and OnLeave still run while the button is disabled.
	function Widget:SetMotionScriptsWhileDisabled(m) self._motionWhileDisabled = m end
	-- Hover(): what the player's mouse does; OnEnter, unless the button is disabled without motion scripts.
	function Widget:Hover()
		if (self._enabled or self._motionWhileDisabled) and self._scripts.OnEnter then
			self._scripts.OnEnter(self)
		end
	end
	function Widget:Unhover()
		if (self._enabled or self._motionWhileDisabled) and self._scripts.OnLeave then
			self._scripts.OnLeave(self)
		end
	end
	-- Frame (SimpleFrameAPIDocumentation.lua:1341)
	function Widget:SetHyperlinksEnabled(e) self._hyperlinks = e end
	-- Click(button): what the player's click does; fires OnClick the way the client does.
	function Widget:Click(button)
		if self._enabled and self._type == "CheckButton" then
			self._checked = not self._checked -- the client flips the box before OnClick runs
		end
		if self._enabled and self._scripts.OnClick then
			self._scripts.OnClick(self, button or "LeftButton", false)
		end
	end
	-- Press() and Release(): the mouse button going down and up over a button (OnMouseDown, OnMouseUp).
	function Widget:Press()
		if self._enabled and self._scripts.OnMouseDown then
			self._scripts.OnMouseDown(self, "LeftButton")
		end
	end
	function Widget:Release()
		if self._enabled and self._scripts.OnMouseUp then
			self._scripts.OnMouseUp(self, "LeftButton")
		end
	end
	-- Button (SimpleButtonAPIDocumentation.lua: LockHighlight, UnlockHighlight)
	function Widget:LockHighlight() self._locked = true end
	function Widget:UnlockHighlight() self._locked = false end
	-- CheckButton (SimpleCheckboxAPIDocumentation.lua:10, 49)
	function Widget:SetChecked(c) self._checked = c and true or false end
	function Widget:GetChecked() return self._checked == true end
	-- StatusBar (SimpleStatusBarAPIDocumentation.lua:162, 229, 282, 318, 355)
	function Widget:SetMinMaxValues(lo, hi) self._min, self._max = lo, hi end
	function Widget:GetMinMaxValues() return self._min or 0, self._max or 1 end
	function Widget:SetValue(v) self._value = v end
	function Widget:GetValue() return self._value or 0 end
	function Widget:SetStatusBarTexture(path) self._barTexture = path end
	function Widget:SetStatusBarColor(r, g, b, a) self._barColor = { r, g, b, a } end
	-- EditBox: Tab() is the player's Tab key in a focused box (OnTabPressed, EventEditBox.xml:12)
	function Widget:Tab()
		if self._scripts.OnTabPressed then
			self._scripts.OnTabPressed(self)
		end
	end
	-- Type(text): the player types; OnTextChanged runs with userInput true (InputBoxTemplates.lua:131)
	function Widget:Type(text)
		self._text = text
		if self._scripts.OnTextChanged then
			self._scripts.OnTextChanged(self, true)
		end
	end

	-- EditBox
	function Widget:SetMultiLine(m) self._multi = m end
	function Widget:SetMaxLetters(n) self._maxLetters = n end
	function Widget:SetAutoFocus(a) self._autoFocus = a end
	function Widget:SetFocus() self._focus = true end
	function Widget:ClearFocus() self._focus = false end
	function Widget:HasFocus() return self._focus == true end
	function Widget:HighlightText() self._highlighted = true end
	-- Arrow(key): what the player's Up or Down arrow does in a focused box ("UP"/"DOWN", as LFGList.lua:3034 reads).
	function Widget:Arrow(key)
		if self._scripts.OnArrowPressed then
			self._scripts.OnArrowPressed(self, key)
		end
	end

	-- ScrollFrame
	function Widget:SetScrollChild(c) self._scrollChild = c end
	function Widget:GetScrollChild() return self._scrollChild end
	function Widget:SetVerticalScroll(v) self._vscroll = v end
	function Widget:GetVerticalScroll() return self._vscroll or 0 end

	createFrame = function(kind, name, parent, template)
		if not KINDS[kind] then
			error("stub CreateFrame: frame type " .. tostring(kind) .. " is not implemented", 3)
		end
		local w = widget(kind, name, parent)
		if parent then
			parent._children[#parent._children + 1] = w
		end
		w._template = template
		if template and template:find("BasicFrameTemplate", 1, true) then
			rawset(w, "TitleText", w:CreateFontString(nil, "OVERLAY", "GameFontNormal"))
			rawset(w, "CloseButton", createFrame("Button", nil, w))
		end
		-- ButtonFrameTemplate (Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.xml:687-720): an Inset frame, a
		-- close button and PortraitFrameMixin's SetTitle and SetPortraitToAsset (Blizzard_SharedXML/PortraitFrame.lua
		-- 12, 47).
		if template == "ButtonFrameTemplate" then
			rawset(w, "Inset", createFrame("Frame", name and (name .. "Inset") or nil, w))
			rawset(w, "CloseButton", createFrame("Button", name and (name .. "CloseButton") or nil, w))
			rawset(w, "SetTitle", function(self, title) self._title = title end)
			rawset(w, "SetPortraitToAsset", function(self, texture) self._portrait = texture end)
		end
		-- InputBoxInstructionsTemplate (Shared/InputBox/InputBoxTemplates.xml:180-205): the Instructions FontString,
		-- shown while the box is empty (InputBoxInstructions_OnTextChanged, InputBoxTemplates.lua:131).
		if template == "InputBoxInstructionsTemplate" then
			rawset(w, "Instructions", w:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"))
			w._scripts.OnTextChanged = function(self)
				self.Instructions:SetShown(self:GetText() == "")
			end
		end
		if template == "UIPanelScrollFrameTemplate" then
			rawset(w, "ScrollBar", createFrame("Slider", name and (name .. "ScrollBar") or nil, w))
		end
		if name then
			rawset(world.env, name, w)
		end
		world.frames[#world.frames + 1] = w
		return w
	end

	return createFrame
end

return M
