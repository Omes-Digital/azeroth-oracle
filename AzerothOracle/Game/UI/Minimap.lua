local _, ns = ...
ns.UI = ns.UI or {}
ns.UI.Minimap = ns.UI.Minimap or {}
local Minimap_ = ns.UI.Minimap

-- AzerothOracleMinimapButton (9.6): 31x31 on the minimap rim; the angle is saved. Left click toggles the window,
-- right click opens the copy box with a fresh snapshot; hovering shows what each mouse action does.
-- AzerothOracle_OnCompartmentClick (TOC AddonCompartmentFunc) toggles the window too; the compartment entry's tooltip
-- comes from the TOC's AddonCompartmentFuncOnEnter/OnLeave functions (Blizzard_Minimap/Mainline/AddonCompartment.lua
-- 131-143 calls them with the addon name and the entry's button).

local NAME = "AzerothOracleMinimapButton"
local ICON = "Interface\\Icons\\INV_Misc_Book_09"
local button

local function settings()
	return ns.Init.db().settings.minimap
end

-- Places the button on the rim of the minimap at `angle` degrees (0 = east, counter clockwise).
function Minimap_.place(angle)
	if not button then
		return
	end
	local radius = (Minimap:GetWidth() / 2) + 5
	local rad = math.rad(angle)
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", math.cos(rad) * radius, math.sin(rad) * radius)
end

local function dragging()
	local mx, my = Minimap:GetCenter()
	local cx, cy = GetCursorPosition()
	local scale = Minimap:GetEffectiveScale()
	if not mx or not cx or not scale or scale == 0 then
		return
	end
	local angle = math.deg(math.atan2(cy / scale - my, cx / scale - mx)) % 360
	settings().angle = angle
	Minimap_.place(angle)
end

function Minimap_.create()
	if button then
		return button
	end
	button = CreateFrame("Button", NAME, Minimap)
	button:SetSize(31, 31)
	button:SetFrameStrata("MEDIUM")
	button:SetFrameLevel(8)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:RegisterForDrag("LeftButton")

	local icon = button:CreateTexture(nil, "BACKGROUND")
	icon:SetTexture(ICON)
	icon:SetSize(20, 20)
	icon:SetPoint("CENTER", button, "CENTER", 0, 1)
	local border = button:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetSize(53, 53)
	border:SetPoint("TOPLEFT", button, "TOPLEFT", 0, 0)
	button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

	button:SetScript("OnClick", function(_, mouse)
		if mouse == "RightButton" then
			ns.Slash.copy()
		else
			ns.UI.Window.toggle()
		end
	end)
	ns.UI.CardView.attachTooltip(button, "Azeroth Oracle",
		{ "Left-click: open", "Right-click: copy your character snapshot", "Drag: move" }, "ANCHOR_LEFT")
	button:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", dragging)
	end)
	button:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil)
	end)

	-- a mark for an answer the player has not seen (9.8): a small gold square at the button's corner
	button.mark = button:CreateTexture(nil, "OVERLAY")
	button.mark:SetColorTexture(1, 0.82, 0, 1)
	button.mark:SetSize(8, 8)
	button.mark:SetPoint("TOPRIGHT", button, "TOPRIGHT", -2, -2)
	button.mark:Hide()

	Minimap_.place(settings().angle)
	if settings().hide then
		button:Hide()
	end
	return button
end

-- Shows or hides the button as Settings says (9.8).
function Minimap_.update()
	if button then
		button:SetShown(not settings().hide)
	end
end

-- The mark of an unseen answer.
function Minimap_.mark(on)
	if button then
		button.mark:SetShown(on and true or false)
	end
end

function Minimap_.marked()
	return button ~= nil and button.mark:IsShown()
end

-- Called by the client when the addon compartment entry is clicked (TOC AddonCompartmentFunc).
function AzerothOracle_OnCompartmentClick()
	ns.UI.Window.toggle()
end

-- TOC AddonCompartmentFuncOnEnter / OnLeave: the compartment entry's tooltip. A compartment click only toggles the
-- window, so the tooltip says just that.
function AzerothOracle_OnCompartmentEnter(_, entry)
	ns.UI.CardView.tooltip(entry, "Azeroth Oracle", { "Click: open" })
end

function AzerothOracle_OnCompartmentLeave()
	ns.UI.CardView.hideTooltip()
end
