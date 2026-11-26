local _, ns = ...
ns.UI = ns.UI or {}
ns.UI.CopyBox = ns.UI.CopyBox or {}
local CopyBox = ns.UI.CopyBox

-- AzerothOracleCopyFrame (9.6): a multi-line EditBox in a scroll frame. Copy mode shows a text selected for Ctrl+C;
-- a question's copy box also has a Paste answer button that turns it into the paste box (12.10). Paste mode starts
-- empty and has a Decode button that accepts AO1.cards only; an answer pasted into it is read at once.

local NAME = "AzerothOracleCopyFrame"
local mode = "copy"
local frame, edit, info, count, status, decode, pasteAnswer
local forAnswer = false -- the box shows a question, so an answer pasted over it is read as well

local NOT_YET = "That is your question, not the answer yet. Wait a few seconds, then press Ctrl+V again."

local function currentText()
	local value = edit:GetText()
	if ns.Safe.isSecret(value) or type(value) ~= "string" then
		return ""
	end
	return value
end

local function updateCount()
	count:SetText(#currentText() .. " bytes")
end

-- The question pasted back: the helper has not put its answer on the clipboard yet.
local function isQuestion(value)
	return string.find(value, "^%s*AO1%.ask%.") ~= nil
end

local function accept(payload)
	status:SetText("")
	ns.Ask.acceptAnswer(payload, "paste")
	frame:Hide()
	return true
end

local function onDecode()
	local value = currentText()
	if isQuestion(value) then
		status:SetText(NOT_YET)
		return false
	end
	local kind, payload = ns.Codec.decode(value, "cards")
	if not kind then
		status:SetText(ns.UI.CardView.escape("Could not read this text: " .. tostring(payload.code) .. ": "
			.. tostring(payload.message)))
		return false
	end
	return accept(payload)
end

function CopyBox.create()
	if frame then
		return frame
	end
	frame = CreateFrame("Frame", NAME, UIParent, "BasicFrameTemplateWithInset")
	frame:SetSize(520, 320)
	frame:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	frame:SetFrameStrata("DIALOG")
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", function(self)
		self:StartMoving()
	end)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
	end)
	frame:Hide()
	table.insert(UISpecialFrames, NAME)

	info = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	info:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -30)
	info:SetWidth(490)
	info:SetJustifyH("LEFT")

	local scroll = CreateFrame("ScrollFrame", NAME .. "Scroll", frame, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -64)
	scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -32, 44)

	edit = CreateFrame("EditBox", NAME .. "Edit", scroll)
	edit:SetMultiLine(true)
	edit:SetFontObject("ChatFontNormal")
	edit:SetWidth(470)
	edit:SetHeight(210)
	edit:SetAutoFocus(false)
	edit:SetMaxLetters(0)
	edit:SetScript("OnEscapePressed", function(self)
		self:ClearFocus()
	end)
	edit:SetScript("OnMouseUp", function(self)
		if mode == "copy" then
			self:HighlightText()
		end
	end)
	edit:SetScript("OnTextChanged", function(_, userInput)
		updateCount()
		-- a paste in paste mode, or over the question of a question's copy box: an answer is read at once. In paste
		-- mode the question pasted back empties the box for the next paste. Anything else waits for Decode, so
		-- nothing shows an error while it is typed.
		if not userInput or (mode ~= "paste" and not forAnswer) then
			return
		end
		local value = currentText()
		if mode == "paste" and isQuestion(value) then
			edit:SetText("")
			status:SetText(NOT_YET)
		elseif string.find(value, "^%s*AO1%.cards%.") then
			local kind, payload = ns.Codec.decode(value, "cards")
			if kind then
				accept(payload)
			end
		end
	end)
	scroll:SetScrollChild(edit)

	count = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	count:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 16, 16)

	status = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	status:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 110, 16)
	status:SetWidth(300)
	status:SetJustifyH("LEFT")
	status:SetTextColor(1, 0.3, 0.3)

	decode = CreateFrame("Button", NAME .. "Decode", frame, "UIPanelButtonTemplate")
	decode:SetSize(90, 22)
	decode:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -14, 10)
	decode:SetText("Decode")
	decode:SetScript("OnClick", onDecode)

	pasteAnswer = CreateFrame("Button", NAME .. "PasteAnswer", frame, "UIPanelButtonTemplate")
	pasteAnswer:SetSize(110, 22)
	pasteAnswer:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -14, 10)
	pasteAnswer:SetText("Paste answer")
	pasteAnswer:SetScript("OnClick", function()
		CopyBox.showPaste()
	end)
	pasteAnswer:Hide()
	return frame
end

-- Copy mode: the text is selected so Ctrl+C copies it. opts.answer: the text is a question, so the box offers
-- Paste answer.
function CopyBox.showCopy(text, label, opts)
	CopyBox.create()
	mode = "copy"
	frame.TitleText:SetText("Azeroth Oracle: copy")
	info:SetText(ns.UI.CardView.escape(label or "Copy this text with Ctrl+C"))
	status:SetText("")
	decode:Hide()
	forAnswer = opts ~= nil and opts.answer == true
	if forAnswer then
		pasteAnswer:Show()
	else
		pasteAnswer:Hide()
	end
	edit:SetText(text)
	updateCount()
	frame:Show()
	edit:SetFocus()
	edit:HighlightText()
	return true
end

-- Paste mode: empty box, Decode accepts an AO1.cards answer.
function CopyBox.showPaste()
	CopyBox.create()
	mode = "paste"
	frame.TitleText:SetText("Azeroth Oracle: paste")
	info:SetText("Paste the answer from the helper here with Ctrl+V. It shows at once; if not, press Decode.")
	status:SetText("")
	decode:Show()
	pasteAnswer:Hide()
	forAnswer = false
	edit:SetText("")
	updateCount()
	frame:Show()
	edit:SetFocus()
	return true
end

function CopyBox.hide()
	if frame then
		frame:Hide()
	end
end

function CopyBox.isShown()
	return frame ~= nil and frame:IsShown()
end

CopyBox.decode = function()
	if not frame then
		return false
	end
	return onDecode()
end
