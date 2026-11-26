local _, ns = ...

-- Moving the addon's frames happens in Blizzard's Edit Mode. Each registered
-- frame gets an overlay with Edit Mode's selection box while Edit Mode is open;
-- drag the overlay to move the frame. Outside Edit Mode the overlays are hidden
-- and the frames can't be moved.
local EditMode = {}
ns.EditMode = EditMode

-- Edit Mode's selection box (EditModeSystemSelectionLayout in
-- Blizzard_EditMode, which isn't global).
local SELECTION_LAYOUT = {
	["TopRightCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = 8, y = 8 },
	["TopLeftCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = -8, y = 8 },
	["BottomLeftCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = -8, y = -8 },
	["BottomRightCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = 8, y = -8 },
	["TopEdge"] = { atlas = "_%s-NineSlice-EdgeTop" },
	["BottomEdge"] = { atlas = "_%s-NineSlice-EdgeBottom" },
	["LeftEdge"] = { atlas = "!%s-NineSlice-EdgeLeft" },
	["RightEdge"] = { atlas = "!%s-NineSlice-EdgeRight" },
	["Center"] = { atlas = "%s-NineSlice-Center", x = -8, y = 8, x1 = 8, y1 = -8 },
}
local HIGHLIGHT_KIT = "editmode-actionbar-highlight"
local SELECTED_KIT = "editmode-actionbar-selected"

local active = false
local registered = {} -- overlays, in registration order
local hooked = false

local function ApplySelection(overlay, kit)
	if NineSliceUtil and overlay.kit ~= kit then
		NineSliceUtil.ApplyLayout(overlay, SELECTION_LAYOUT, kit)
		overlay.kit = kit
	end
end

local function Deselect(overlay)
	ApplySelection(overlay, HIGHLIGHT_KIT)
	overlay.label:Hide()
end

local function UpdateOverlay(overlay)
	local shown = active and (not overlay.opts.isEnabled or overlay.opts.isEnabled())
	Deselect(overlay)
	overlay:SetShown(shown)
end

function EditMode:IsActive()
	return active
end

local function SetActive(value)
	active = value
	for _, overlay in ipairs(registered) do
		UpdateOverlay(overlay)
		if overlay.opts.onToggle then overlay.opts.onToggle(value) end
	end
end

local function Hook()
	if hooked then return end
	hooked = true
	if EventRegistry then
		EventRegistry:RegisterCallback("EditMode.Enter", function() SetActive(true) end, EditMode)
		EventRegistry:RegisterCallback("EditMode.Exit", function() SetActive(false) end, EditMode)
	end
	if EditModeManagerFrame and EditModeManagerFrame.IsEditModeActive and EditModeManagerFrame:IsEditModeActive() then
		active = true
	end
end

-- Adds an Edit Mode overlay to frame (which must be movable). opts:
--   label       name shown below the frame while it's hovered
--   tooltip     description shown in the tooltip
--   onDragStart / onDragStop  called around a move (onDragStop should save)
--   onToggle(active)          called when Edit Mode opens or closes
--   isEnabled() optional; the overlay is only shown while it returns true
-- Returns the overlay.
function EditMode:Register(frame, opts)
	Hook()

	local overlay = CreateFrame("Frame", nil, frame)
	overlay.opts = opts
	overlay:SetAllPoints()
	overlay:SetFrameStrata("MEDIUM")
	overlay:SetFrameLevel(1000)
	overlay:EnableMouse(true)
	overlay:RegisterForDrag("LeftButton")
	overlay:Hide()

	overlay.label = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	overlay.label:SetPoint("TOP", overlay, "BOTTOM", 0, -10)
	overlay.label:SetText(opts.label)
	overlay.label:Hide()

	ApplySelection(overlay, HIGHLIGHT_KIT)

	overlay:SetScript("OnEnter", function(self)
		ApplySelection(self, SELECTED_KIT)
		self.label:Show()
		GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
		GameTooltip:SetText(opts.label)
		if opts.tooltip then
			GameTooltip:AddLine(opts.tooltip, 1, 1, 1, true)
		end
		GameTooltip:Show()
	end)
	overlay:SetScript("OnLeave", function(self)
		if not self.moving then Deselect(self) end
		GameTooltip_Hide()
	end)
	overlay:SetScript("OnDragStart", function(self)
		if InCombatLockdown() then return end
		self.moving = true
		GameTooltip_Hide()
		frame:StartMoving()
		if opts.onDragStart then opts.onDragStart() end
	end)
	overlay:SetScript("OnDragStop", function(self)
		if not self.moving then return end
		self.moving = false
		frame:StopMovingOrSizing()
		if opts.onDragStop then opts.onDragStop() end
		if not self:IsMouseOver() then Deselect(self) end
	end)

	registered[#registered + 1] = overlay
	UpdateOverlay(overlay)
	return overlay
end

-- Re-checks whether an overlay should be shown (after its isEnabled changes).
function EditMode:Update(overlay)
	if overlay then UpdateOverlay(overlay) end
end
