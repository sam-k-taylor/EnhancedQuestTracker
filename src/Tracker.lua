local _, ns = ...

local Tracker = {}
ns.Tracker = Tracker

local PADDING = 8
-- Row heights, indents and item sizes are for 100% font size; Layout scales
-- them with ns:Scale.
local ZONE_HEIGHT = 18
local QUEST_HEIGHT = 16
local OBJECTIVE_HEIGHT = 14
local OBJECTIVE_INDENT = 14
local QUEST_INDENT = 14 -- quests sit this far in from their zone header
-- Quest item buttons span the quest name row and the row below it.
local ITEM_SIZE = QUEST_HEIGHT + OBJECTIVE_HEIGHT
-- The item border art extends ~9px past the button, so leave room for it.
local ITEM_GAP = 12
-- Space after each quest; quests with an item need more room for its border.
local QUEST_SPACING = 2
local ITEM_QUEST_SPACING = 6
local ZONE_SPACING = 8 -- after each zone's quests
local MIN_WIDTH, MAX_WIDTH = 180, 600
-- With Fit Height to Contents on (ns.db.autoHeight), the resize grip only
-- changes the width and the height fits the contents, up to the bottom of the
-- screen. With it off, the grip sets the height too. Either way, a list taller
-- than the window scrolls.
local MIN_HEIGHT, MAX_HEIGHT = 40, 4000
local SCROLL_STEP = 30

-- Default look: sizes and art from Blizzard's objective tracker
-- (Blizzard_ObjectiveTracker in the forever UI source). Also for 100% font size.
local BLIZZ_HEADER_ATLAS = "ui-questtracker-primary-objective-header"
local BLIZZ_ZONE_ATLAS = "UI-QuestTracker-Secondary-Objective-Header"
local BLIZZ_HEADER_HEIGHT = 32
local BLIZZ_HEADER_GAP = 6 -- between the top header and the first zone header
local BLIZZ_ZONE_HEIGHT = 26
local BLIZZ_ZONE_TEXT_X = 7
local BLIZZ_BLOCK_X = 30 -- quest text inset; the POI bubble sits in this space
local BLIZZ_HEADER_TO_BLOCK = 10 -- zone header to first quest
local BLIZZ_BLOCK_SPACING = 10 -- between quests
local BLIZZ_ZONE_SPACING = 10 -- after each zone's quests
local BLIZZ_LINE_SPACING = 4
local BLIZZ_MIN_LINE_HEIGHT = 12
local BLIZZ_POI_SIZE = 20
local BLIZZ_POI_X, BLIZZ_POI_Y = -7, 5 -- POI bubble's top-right, from the quest text's top-left
local BLIZZ_CHECK_SIZE = 16
local BLIZZ_CHECK_X, BLIZZ_CHECK_Y = -10, 2 -- check mark's top-left, from the objective dash's
local BLIZZ_ITEM_SIZE = 26
local BLIZZ_ITEM_BORDER = 8 -- item border art extends this far past the button
local BLIZZ_RIGHT_PADDING = 8
local BLIZZ_WAYPOINT_SIZE = 14
-- Blizzard's OBJECTIVE_TRACKER_COLOR values.
local BLIZZ_OBJECTIVE_COLOR = { 0.8, 0.8, 0.8 }
local BLIZZ_COMPLETE_COLOR = { 0.6, 0.6, 0.6 }
local BLIZZ_HEADER_COLOR = { 1, 0.82, 0 }
-- Header settings cog: Blizzard's quest log settings icon (15x16), or the
-- world map's gear where the client doesn't have that atlas.
local SETTINGS_ATLAS = "questlog-icon-setting"
local SETTINGS_TEXTURE = "Interface\\WorldMap\\Gear_64Grey"
local SETTINGS_ICON_WIDTH, SETTINGS_ICON_HEIGHT = 15, 16

local WAYPOINT_ICON = "Interface\\Icons\\INV_Misc_Map_01"
local WAYPOINT_CANCEL_ICON = "Interface\\Buttons\\UI-GroupLoot-Pass-Up"

-- Simple row pools so we don't create frames on every refresh.
local zoneRows, questRows, objectiveRows = {}, {}, {} -- objective rows are { text, dash, check }
local used = { zone = 0, quest = 0, objective = 0 }
-- Timer lines shown by the current layout: { text, timer, prefix }.
local timerLines = {}
local TIMER_UPDATE_INTERVAL = 0.2
local TIMER_PREFIX = (TIME_REMAINING or "Time Remaining:") .. " "

-- The tracker is moved and resized in Edit Mode (see EditMode.lua), never in
-- combat: the secure quest item buttons are anchored to the tracker.
local function CanMoveOrResize()
	return ns.EditMode:IsActive() and not InCombatLockdown()
end

-- Matches the quest log: the server's relative difficulty decides the colour,
-- which can differ from the client-side level formula near the grey cutoff.
local function QuestColor(quest)
	if GetDifficultyColor and C_PlayerInfo and C_PlayerInfo.GetContentDifficultyQuestForPlayer then
		local difficulty = C_PlayerInfo.GetContentDifficultyQuestForPlayer(quest.questID)
		if difficulty then
			local c = GetDifficultyColor(difficulty)
			if c then return c.r, c.g, c.b end
		end
	end
	if GetQuestDifficultyColor then
		local c = GetQuestDifficultyColor(quest.level)
		if c then return c.r, c.g, c.b end
	end
	return 1, 0.82, 0
end

-- What Blizzard's tracker shows under a complete quest: the quest log's
-- completion text ("Return to ..."), or "Ready for turn-in" when there's none.
-- Returns the text and whether it's the fallback.
local function GetCompletionLine(quest)
	local text = GetQuestLogCompletionText and GetQuestLogCompletionText(quest.logIndex)
	if text and text ~= "" then return text, false end
	return QUEST_WATCH_QUEST_READY or "Ready for turn-in", true
end

-- Blizzard's timer bar colours: white, fading to yellow below 66% left and to
-- red below 33%.
-- Without the quest's total time, it's white until the last minute.
local function TimerColor(timer, remaining)
	if not timer.duration then
		if remaining > 60 then return 1, 1, 1 end
		return 1, 0, 0
	end
	local left = remaining / timer.duration
	if left > 0.66 then
		return 1, 1, 1
	elseif left > 0.33 then
		return 1, 1, (left - 0.33) / 0.33
	end
	return 1, math.max(left, 0) / 0.33, 0
end

-- Returns whether the timer is still running (or held at 0 for a moment).
local function UpdateTimerLine(line)
	local remaining = line.timer.endTime - GetTime()
	line.text:SetFormattedText("%s%s", line.prefix, SecondsToClock(math.max(remaining, 0)))
	line.text:SetTextColor(TimerColor(line.timer, remaining))
	return remaining > -1
end

-- Inserts the quest link into an open chat edit box. Returns false if the
-- player isn't typing in chat.
local function InsertQuestLink(questID)
	local link = GetQuestLink and GetQuestLink(questID)
	if not link then return false end
	if ChatFrameUtil and ChatFrameUtil.InsertLink then
		return ChatFrameUtil.InsertLink(link)
	elseif ChatEdit_InsertLink then
		return ChatEdit_InsertLink(link)
	end
	return false
end

local function ShareInChat(questID)
	if InsertQuestLink(questID) then return end
	local link = GetQuestLink and GetQuestLink(questID)
	if link and ChatFrameUtil and ChatFrameUtil.OpenChat then
		ChatFrameUtil.OpenChat(link)
	end
end

local function ShowQuestMenu(owner, questID)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		-- Menu titles mark themselves ignored for gamepad navigation through a
		-- secure setter that blocks addon menus in combat.
		if not InCombatLockdown() then
			root:CreateTitle(C_QuestLog.GetTitleForQuestID(questID) or "")
		end

		if C_SuperTrack.GetSuperTrackedQuestID() ~= questID then
			root:CreateButton("Focus", function() C_SuperTrack.SetSuperTrackedQuestID(questID) end)
		else
			root:CreateButton("Unfocus", function() C_SuperTrack.SetSuperTrackedQuestID(0) end)
		end

		root:CreateButton("Untrack", function()
			C_QuestLog.RemoveQuestWatch(questID)
			ns:RequestRefresh()
		end)

		local share = root:CreateButton("Share Quest", function() QuestUtil.ShareQuest(questID) end)
		share:SetEnabled(IsInGroup() and C_QuestLog.IsPushableQuest(questID))

		root:CreateButton("Share In Chat", function() ShareInChat(questID) end)

		-- Blizzard's handler shows the abandon confirmation popup.
		root:CreateButton("Abandon", function() QuestMapQuestOptions_AbandonQuest(questID) end)
	end)
end

-- Class colour for each player in the party, keyed by name (with and without
-- realm, since tooltip lines may show either).
local function GetGroupClassColors()
	local colors = {}
	local units = { "player" }
	for i = 1, GetNumSubgroupMembers() do
		units[#units + 1] = "party" .. i
	end
	for _, unit in ipairs(units) do
		local _, class = UnitClass(unit)
		local color = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
		if color then
			local name, realm = UnitName(unit)
			if name then
				colors[name] = color
				if realm and realm ~= "" then
					colors[name .. "-" .. realm] = color
				end
			end
		end
	end
	return colors
end

-- Recolours the tooltip lines that are just a group member's name.
local function ColorNamesInTooltip(colors)
	for i = 1, GameTooltip:NumLines() do
		local line = _G["GameTooltipTextLeft" .. i]
		local color = line and colors[line:GetText() or ""]
		if color then
			line:SetTextColor(color.r, color.g, color.b)
		end
	end
end

-- Adds the player's own name and objective progress to the tooltip.
local function AddPlayerProgress(quest, colors)
	local color = colors[UnitName("player")]
	local r, g, b = 1, 1, 1
	if color then r, g, b = color.r, color.g, color.b end
	GameTooltip:AddLine(UnitName("player"), r, g, b)
	if quest.isComplete then
		GameTooltip:AddLine("  Complete", 0.2, 1, 0.2)
		return
	end
	for _, obj in ipairs(quest.objectives) do
		if obj.text and obj.text ~= "" then
			if obj.finished then
				GameTooltip:AddLine("  " .. obj.text, 0.5, 0.5, 0.5)
			else
				GameTooltip:AddLine("  " .. obj.text, 0.9, 0.9, 0.9)
			end
		end
	end
end

-- Adds a reward line: icon, name in its quality colour, and count.
local function AddRewardLine(reward)
	local r, g, b = 1, 1, 1
	local color = reward.quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[reward.quality]
	if color then r, g, b = color.r, color.g, color.b end
	local text = reward.name or RETRIEVING_ITEM_INFO or "Loading..."
	if reward.count > 1 then
		text = ("%s |cffffffffx%d|r"):format(text, reward.count)
	end
	if reward.texture then
		text = ("|T%s:16|t %s"):format(reward.texture, text)
	end
	GameTooltip:AddLine(text, r, g, b)
end

local function AddRewards(rewards)
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine(REWARDS or "Rewards", 1, 0.82, 0)
	if rewards.xp > 0 then
		GameTooltip:AddLine(("%s Experience"):format(BreakUpLargeNumbers and BreakUpLargeNumbers(rewards.xp) or rewards.xp), 1, 1, 1)
	end
	if rewards.money > 0 then
		GameTooltip:AddLine(GetMoneyString(rewards.money), 1, 1, 1)
	end
	for _, reward in ipairs(rewards.items) do
		AddRewardLine(reward)
	end
	if #rewards.choices > 0 then
		GameTooltip:AddLine(REWARD_CHOICES or "You will be able to choose one of these rewards:", 1, 0.82, 0, true)
		for _, reward in ipairs(rewards.choices) do
			AddRewardLine(reward)
		end
	end
end

local ShowQuestTooltip

-- Adds the quest's rewards to the tooltip if the option is on. Returns whether
-- it has any.
local function AddQuestRewards(row)
	local rewards = ns.db.showRewards and ns.Data:GetRewards(row.questID)
	if not rewards then return false end
	AddRewards(rewards)
	-- Redraw once uncached reward items have loaded, if still hovered.
	for _, itemID in ipairs(rewards.pending) do
		Item:CreateFromItemID(itemID):ContinueOnItemLoad(function()
			if GameTooltip:IsOwned(row) then ShowQuestTooltip(row) end
		end)
	end
	return true
end

-- The quest row whose tooltip shows Blizzard's party progress. Blizzard rebuilds
-- that tooltip when party data updates, so class colours and rewards are added
-- in a post call rather than once after setting it.
local partyTooltipRow

local function DecoratePartyTooltip(tooltip)
	local row = partyTooltipRow
	if tooltip ~= GameTooltip or not row or not tooltip:IsOwned(row) then return end
	ColorNamesInTooltip(GetGroupClassColors())
	AddQuestRewards(row)
end

if TooltipDataProcessor and Enum.TooltipDataType and Enum.TooltipDataType.QuestPartyProgress then
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.QuestPartyProgress, DecoratePartyTooltip)
end

-- Lists each party member and our own objective progress ourselves, for when
-- Blizzard's party progress tooltip isn't available.
local function SetPartyFallback(quest)
	local colors = GetGroupClassColors()
	GameTooltip:SetText(quest.title)
	for _, name in ipairs(quest.partyMembers) do
		local color = colors[name]
		if color then
			GameTooltip:AddLine(name, color.r, color.g, color.b)
		else
			GameTooltip:AddLine(name, 1, 1, 1)
		end
	end
	AddPlayerProgress(quest, colors)
end

-- Party progress at the top (in a party) and rewards below (if enabled).
function ShowQuestTooltip(row)
	local quest = row.quest
	if not quest then return end

	if #quest.partyMembers > 0 then
		GameTooltip:SetOwner(row, "ANCHOR_LEFT")
		if GameTooltip.SetQuestPartyProgress then
			-- Blizzard's tooltip lists every party member's objective progress,
			-- including ours; DecoratePartyTooltip adds the rest.
			partyTooltipRow = row
			GameTooltip:SetQuestPartyProgress(quest.questID)
			if GameTooltip:IsShown() and GameTooltip:IsOwned(row) and GameTooltip:NumLines() > 0 then
				return
			end
			-- No party progress data: it hid the tooltip, so start again.
			partyTooltipRow = nil
			GameTooltip:SetOwner(row, "ANCHOR_LEFT")
		end
		SetPartyFallback(quest)
		AddQuestRewards(row)
		GameTooltip:Show()
	elseif ns.db.showRewards and ns.Data:GetRewards(quest.questID) then
		GameTooltip:SetOwner(row, "ANCHOR_LEFT")
		GameTooltip:SetText(quest.title, QuestColor(quest))
		AddQuestRewards(row)
		GameTooltip:Show()
	end
end

-- Sets an atlas at its own size scaled by the font size option.
local function SetAtlasScaled(texture, atlas)
	texture:SetAtlas(atlas, true)
	local w, h = texture:GetSize()
	texture:SetSize(ns:Scale(w), ns:Scale(h))
end

local function ToggleFocus(questID)
	if C_SuperTrack.GetSuperTrackedQuestID() == questID then
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
		C_SuperTrack.SetSuperTrackedQuestID(0)
	else
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		C_SuperTrack.SetSuperTrackedQuestID(questID)
	end
end

-- Shows the quest row's TomTom waypoint button at the given size if enabled
-- and the quest has a known location. The caller anchors it. Returns whether
-- it's shown.
local function ShowWaypointButton(row, size)
	-- Kept while the quest's waypoint is set, so it can always be cancelled.
	local shown = ns.TomTom:IsEnabled() and (row.quest.hasWaypoint or ns.TomTom:IsActiveFor(row.questID))
	row.waypoint:SetShown(shown)
	if shown then
		-- A red X cancels the quest's waypoint once it's set.
		local icon = ns.TomTom:IsActiveFor(row.questID) and WAYPOINT_CANCEL_ICON or WAYPOINT_ICON
		row.waypoint:SetNormalTexture(icon)
		row.waypoint:SetHighlightTexture(icon, "ADD")
		row.waypoint:ClearAllPoints()
		row.waypoint:SetSize(size, size)
	end
	return shown
end

-- Fallback when the secure opener below didn't open anything: open the quest
-- directly. This taints the map, but a working click matters more.
local function OpenQuestDirect(questID)
	if InCombatLockdown() then return end
	if QuestMapFrame_OpenToQuestDetails then
		QuestMapFrame_OpenToQuestDetails(questID)
	elseif ToggleQuestLog then
		ToggleQuestLog()
	end
end

local function IsMapShown()
	return WorldMapFrame and WorldMapFrame:IsShown() or false
end

-- Right-click menu and shift-click link/untrack. Left-click normally lands on
-- the secure opener below; this only sees it when the opener isn't up.
local function HandleQuestRowClick(row, button)
	if button == "RightButton" then
		ShowQuestMenu(row, row.questID)
	elseif IsShiftKeyDown() then
		if not InsertQuestLink(row.questID) then
			C_QuestLog.RemoveQuestWatch(row.questID)
			ns:RequestRefresh()
		end
	elseif InCombatLockdown() then
		ns:Print("Can't open the quest log in combat.")
	else
		OpenQuestDirect(row.questID)
	end
end

-- Secure quest log opener ------------------------------------------------------
-- Opening the world map from addon code (QuestMapFrame_OpenToQuestDetails etc.)
-- taints it, and its pins then get blocked in combat (Frame:SetPassThroughButtons,
-- Frame:SetPropagateMouseClicks) for the rest of the session. Only a real click on
-- a secure button opens it cleanly, so one secure button is moved over the quest
-- row under the mouse (outside combat) and clicks the quest log micro button.
-- Secure code can't show one quest's details, so the quest is just selected.
-- It's parented to UIParent and placed by screen position rather than anchored
-- to the row, so the tracker isn't restricted in combat (see ItemButtons.lua).
local opener

local function HideOpener()
	if opener and opener:IsShown() and not InCombatLockdown() then
		opener:Hide()
	end
end

local function CreateOpener()
	if opener or not QuestLogMicroButton then return opener end
	opener = CreateFrame("Button", "EnhancedQuestTrackerQuestOpener", UIParent, "SecureActionButtonTemplate")
	opener:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	opener:SetAttribute("type1", "click")
	opener:SetAttribute("clickbutton", QuestLogMicroButton)
	opener:SetAttribute("shift-type1", ATTRIBUTE_NOOP or "")
	opener:SetScript("PreClick", function(self, button)
		self.mapWasShown = IsMapShown()
		if button == "LeftButton" and not IsShiftKeyDown() and self.row then
			C_QuestLog.SetSelectedQuest(self.row.questID)
		end
	end)
	-- Runs after the secure action, so it can't taint it.
	opener:SetScript("PostClick", function(self, button)
		local row = self.row
		if not row then return end
		-- The "click" action silently skips delegates the client marks as
		-- off-limits to scripted input, so check the map actually opened.
		if button == "LeftButton" and not IsShiftKeyDown() then
			if not self.mapWasShown and not IsMapShown() then
				OpenQuestDirect(row.questID)
			end
			return
		end
		HandleQuestRowClick(row, button)
	end)
	-- The opener takes the mouse from the row, so it shows the row's hover
	-- highlight and tooltip itself.
	opener:SetScript("OnEnter", function(self)
		if not self.row then return end
		self.row:LockHighlight()
		ShowQuestTooltip(self.row)
	end)
	opener:SetScript("OnLeave", function(self)
		GameTooltip_Hide()
		if self.row then self.row:UnlockHighlight() end
		HideOpener()
	end)
	opener:SetScript("OnHide", function(self)
		if self.row then self.row:UnlockHighlight() end
		self.row = nil
	end)
	-- Hide before combat lockdown starts: the rows can move in combat, and it
	-- can't be moved or hidden then.
	opener:RegisterEvent("PLAYER_REGEN_DISABLED")
	opener:SetScript("OnEvent", function(self) self:Hide() end)
	opener:Hide()
	return opener
end

-- Covers the quest row with the opener, clipped to the scroll area.
local function ShowOpener(row)
	if InCombatLockdown() or not CreateOpener() then return end
	local scroll = row:GetParent():GetParent()
	local left, right = row:GetLeft(), row:GetRight()
	local top, bottom = row:GetTop(), row:GetBottom()
	local scrollTop, scrollBottom = scroll:GetTop(), scroll:GetBottom()
	if not (left and right and top and bottom and scrollTop and scrollBottom) then return end
	top, bottom = math.min(top, scrollTop), math.max(bottom, scrollBottom)
	if top <= bottom then return end

	-- The row's buttons (POI, waypoint) stay above it; quest item buttons
	-- are higher still.
	local level = row:GetFrameLevel() + 1
	row.poi:SetFrameLevel(level + 1)
	row.waypoint:SetFrameLevel(level + 1)

	local scale = row:GetEffectiveScale() / UIParent:GetEffectiveScale()
	if opener.row and opener.row ~= row then opener.row:UnlockHighlight() end
	opener.row = row
	opener:SetFrameStrata(row:GetFrameStrata())
	opener:SetFrameLevel(level)
	opener:ClearAllPoints()
	opener:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * scale, bottom * scale)
	opener:SetSize((right - left) * scale, (top - bottom) * scale)
	opener:Show()
end

local function OnQuestRowEnter(row)
	ShowQuestTooltip(row)
	ShowOpener(row)
end

-- Row factories ---------------------------------------------------------------
-- Rows carry the parts for every look; each look's layout shows the ones it uses.

local function AcquireZoneRow(parent)
	used.zone = used.zone + 1
	local row = zoneRows[used.zone]
	if not row then
		row = CreateFrame("Button", nil, parent)
		row.text = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		row.text:SetJustifyH("LEFT")
		ns:RegisterText(row.text, { blizzard = 14 })

		-- Default look: header bar with a collapse/expand button on the right.
		row.bg = row:CreateTexture(nil, "BACKGROUND")
		row.bg:SetAllPoints()
		row.bg:SetAtlas(BLIZZ_ZONE_ATLAS)
		row.toggle = row:CreateTexture(nil, "ARTWORK")
		row.toggle:SetPoint("RIGHT", 1, 0)
		row.toggleHighlight = row:CreateTexture(nil, "HIGHLIGHT")
		row.toggleHighlight:SetPoint("CENTER", row.toggle)
		row.toggleHighlight:SetBlendMode("ADD")

		row:SetScript("OnClick", function(self)
			local collapsed = ns.db.collapsed
			collapsed[self.zoneName] = not collapsed[self.zoneName] or nil
			Tracker:Refresh()
		end)
		zoneRows[used.zone] = row
	end
	row:Show()
	return row
end

local function AcquireQuestRow(parent)
	used.quest = used.quest + 1
	local row = questRows[used.quest]
	if not row then
		row = CreateFrame("Button", nil, parent)
		row.text = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		row.text:SetJustifyH("LEFT")
		ns:RegisterText(row.text)

		-- Focus indicator: gold highlight behind the row with an accent bar on the left.
		row.focusBg = row:CreateTexture(nil, "BACKGROUND")
		row.focusBg:SetColorTexture(1, 0.82, 0, 0.18)
		row.focusBar = row:CreateTexture(nil, "ARTWORK")
		row.focusBar:SetPoint("TOPLEFT", row.focusBg, "TOPLEFT")
		row.focusBar:SetPoint("BOTTOMLEFT", row.focusBg, "BOTTOMLEFT")
		row.focusBar:SetWidth(2)
		row.focusBar:SetColorTexture(1, 0.82, 0, 0.9)

		-- Faint highlight behind the whole quest while the mouse is over it.
		row.hoverBg = row:CreateTexture(nil, "HIGHLIGHT")
		row.hoverBg:SetPoint("BOTTOMRIGHT")
		row.hoverBg:SetColorTexture(1, 1, 1, 0.08)

		-- Default look: quest POI bubble to the left of the name; click to focus.
		row.poi = CreateFrame("Button", nil, row)
		row.poi.bg = row.poi:CreateTexture(nil, "BACKGROUND")
		row.poi.bg:SetPoint("CENTER")
		row.poi.icon = row.poi:CreateTexture(nil, "ARTWORK")
		row.poi.icon:SetPoint("CENTER")
		row.poi.highlight = row.poi:CreateTexture(nil, "HIGHLIGHT")
		row.poi.highlight:SetPoint("CENTER")
		row.poi.highlight:SetBlendMode("ADD")
		row.poi:SetScript("OnClick", function(self) ToggleFocus(self:GetParent().questID) end)

		-- TomTom waypoint button at the right of the quest name.
		row.waypoint = CreateFrame("Button", nil, row)
		row.waypoint:SetScript("OnClick", function(self)
			local questID = self:GetParent().questID
			PlaySound(ns.TomTom:IsActiveFor(questID) and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF
				or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
			ns.TomTom:Toggle(questID)
			if GameTooltip:IsOwned(self) then self:GetScript("OnEnter")(self) end
		end)
		row.waypoint:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			local active = ns.TomTom:IsActiveFor(self:GetParent().questID)
			GameTooltip:SetText(active and "Cancel TomTom Waypoint" or "Set TomTom Waypoint")
			GameTooltip:Show()
		end)
		row.waypoint:SetScript("OnLeave", GameTooltip_Hide)

		row:SetScript("OnEnter", OnQuestRowEnter)
		row:SetScript("OnLeave", GameTooltip_Hide)
		-- Out of combat clicks land on the secure opener covering the row.
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		row:SetScript("OnClick", HandleQuestRowClick)
		questRows[used.quest] = row
	end
	row:Show()
	return row
end

local function AcquireObjectiveRow(parent)
	used.objective = used.objective + 1
	local line = objectiveRows[used.objective]
	if not line then
		line = {}
		line.text = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		line.text:SetJustifyH("LEFT")
		ns:RegisterText(line.text, { blizzard = 12 })
		-- Default look: separate dash so wrapped lines indent past it, and a check
		-- mark in its place once the objective is done.
		line.dash = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		line.dash:SetText(QUEST_DASH or "- ")
		ns:RegisterText(line.dash, { blizzard = 12 })
		line.check = parent:CreateTexture(nil, "ARTWORK")
		line.check:SetAtlas("ui-questtracker-tracker-check")
		objectiveRows[used.objective] = line
	end
	line.text:Show()
	line.dash:Hide()
	line.check:Hide()
	return line
end

local function ReleaseAll()
	HideOpener() -- its row may be reused for another quest
	for _, r in ipairs(zoneRows) do r:Hide() end
	for _, r in ipairs(questRows) do r:Hide() end
	for _, line in ipairs(objectiveRows) do
		line.text:Hide()
		line.dash:Hide()
		line.check:Hide()
	end
	used.zone, used.quest, used.objective = 0, 0, 0
	wipe(timerLines)
end

-- Starts counting down a timer line; Tracker's OnUpdate keeps it current.
local function AddTimerLine(fs, timer, prefix)
	local line = { text = fs, timer = timer, prefix = prefix or "" }
	timerLines[#timerLines + 1] = line
	UpdateTimerLine(line)
end

local function UpdateTimers(f, elapsed)
	f.timerElapsed = (f.timerElapsed or 0) + elapsed
	if f.timerElapsed < TIMER_UPDATE_INTERVAL then return end
	f.timerElapsed = 0
	for _, line in ipairs(timerLines) do
		if not UpdateTimerLine(line) then
			-- Out of time: the quest log will have the quest as failed now.
			Tracker:Refresh()
			return
		end
	end
end

-- Frame -----------------------------------------------------------------------

function Tracker:Init()
	local f = CreateFrame("Frame", "EnhancedQuestTrackerFrame", UIParent, "BackdropTemplate")
	f:SetWidth(ns.db.width)
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	if f.SetBackdrop then
		f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8" })
	end

	-- QuestieLike title.
	f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.title:SetPoint("TOPLEFT", PADDING, -PADDING)
	f.title:SetText("Quests")
	ns:RegisterText(f.title)

	-- Default look title: header bar with a collapse/expand all button.
	f.header = CreateFrame("Frame", nil, f)
	f.header.bg = f.header:CreateTexture(nil, "BACKGROUND")
	f.header.bg:SetAllPoints()
	f.header.bg:SetAtlas(BLIZZ_HEADER_ATLAS)
	f.header.text = f.header:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	f.header.text:SetPoint("LEFT", BLIZZ_ZONE_TEXT_X, 0)
	f.header.text:SetText("Quests")
	f.header.text:SetTextColor(unpack(BLIZZ_HEADER_COLOR))
	ns:RegisterText(f.header.text, { blizzard = 14 })
	f.header.toggle = CreateFrame("Button", nil, f.header)
	f.header.toggle:SetPoint("RIGHT", -1, 0)
	f.header.toggle:SetScript("OnClick", function() Tracker:ToggleAllZones() end)

	-- Settings cog, left of the collapse button: opens the addon's options.
	local settings = CreateFrame("Button", nil, f.header)
	settings:SetPoint("RIGHT", f.header.toggle, "LEFT", -2, 0)
	settings.icon = settings:CreateTexture(nil, "ARTWORK")
	settings.icon:SetPoint("CENTER")
	settings.highlight = settings:CreateTexture(nil, "HIGHLIGHT")
	settings.highlight:SetAllPoints(settings.icon)
	settings.highlight:SetBlendMode("ADD")
	settings.highlight:SetAlpha(0.4)
	if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(SETTINGS_ATLAS) then
		settings.icon:SetAtlas(SETTINGS_ATLAS)
		settings.highlight:SetAtlas(SETTINGS_ATLAS)
	else
		settings.icon:SetTexture(SETTINGS_TEXTURE)
		settings.highlight:SetTexture(SETTINGS_TEXTURE)
	end
	-- Nudge the cog down while pressed, like Blizzard's icon buttons.
	settings:SetScript("OnMouseDown", function(self) self.icon:SetPoint("CENTER", 1, -1) end)
	settings:SetScript("OnMouseUp", function(self) self.icon:SetPoint("CENTER") end)
	settings:SetScript("OnClick", function() ns.Options:Open() end)
	settings:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(SETTINGS or "Options")
		GameTooltip:Show()
	end)
	settings:SetScript("OnLeave", GameTooltip_Hide)
	f.header.settings = settings

	-- Quest rows live in a scroll child so the window can be shorter than its content.
	f.scroll = CreateFrame("ScrollFrame", nil, f)
	f.scroll:EnableMouseWheel(true)
	f.scroll:SetScript("OnMouseWheel", function(self, delta)
		local offset = self:GetVerticalScroll() - delta * SCROLL_STEP
		offset = math.max(0, math.min(offset, self:GetVerticalScrollRange()))
		self:SetVerticalScroll(offset)
		HideOpener()
		Tracker:UpdateItemButtons()
	end)

	f.content = CreateFrame("Frame", nil, f.scroll)
	f.content:SetSize(1, 1)
	f.scroll:SetScrollChild(f.content)

	-- Bottom-right resize grip.
	f:SetResizable(true)
	if f.SetResizeBounds then
		f:SetResizeBounds(MIN_WIDTH, MIN_HEIGHT, MAX_WIDTH, MAX_HEIGHT)
	else
		f:SetMinResize(MIN_WIDTH, MIN_HEIGHT)
		f:SetMaxResize(MAX_WIDTH, MAX_HEIGHT)
	end

	local grip = CreateFrame("Button", nil, f)
	grip:SetSize(16, 16)
	grip:SetPoint("BOTTOMRIGHT", -2, 2)
	-- Above the Edit Mode overlay.
	grip:SetFrameStrata("MEDIUM")
	grip:SetFrameLevel(1001)
	grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
	grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
	grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
	grip:SetScript("OnMouseDown", function()
		if CanMoveOrResize() then
			Tracker.sizing = true
			f:StartSizing(ns.db.autoHeight and "RIGHT" or "BOTTOMRIGHT")
		end
	end)
	grip:SetScript("OnMouseUp", function()
		if not Tracker.sizing then return end
		Tracker.sizing = nil
		f:StopMovingOrSizing()
		ns.db.width = math.floor(f:GetWidth() + 0.5)
		if not ns.db.autoHeight then
			ns.db.height = math.floor(f:GetHeight() + 0.5)
		end
		Tracker:SavePosition()
		ns.RecipeTracker:ApplyWidth()
	end)
	f.grip = grip

	-- Edit Mode: drag the selection box to move the tracker; the grip is only
	-- shown then. The item buttons aren't anchored to the tracker (see
	-- ItemButtons.lua), so move them along while it's dragged.
	local mover = CreateFrame("Frame", nil, f)
	ns.EditMode:Register(f, {
		label = "Quest Tracker",
		tooltip = "Drag to move. Drag the bottom-right corner to resize.",
		onDragStart = function()
			mover:SetScript("OnUpdate", function() Tracker:UpdateItemButtons() end)
		end,
		onDragStop = function()
			mover:SetScript("OnUpdate", nil)
			Tracker:SavePosition()
			Tracker:Layout() -- the room below the tracker has changed
		end,
		onToggle = function(active)
			if not active then grip:GetScript("OnMouseUp")() end
			grip:SetShown(active)
		end,
	})
	grip:SetShown(ns.EditMode:IsActive())
	f:HookScript("OnHide", HideOpener)

	-- Only a width change affects the rows. Height changes come from fitting
	-- the contents (or the grip), so just keep the scroll position valid.
	f:SetScript("OnSizeChanged", function(self, width)
		if Tracker.layoutWidth ~= width then
			Tracker:Layout()
		else
			Tracker:UpdateScroll()
		end
	end)

	self.frame = f
	f:SetHeight(ns.db.height)
	self:RestorePosition()
end

-- Shows the title, background and scroll area for the current look. Re-applied
-- when the look or font size changes.
function Tracker:ApplyChrome(look)
	local f = self.frame
	local key = look .. ns.db.fontScale
	if self.chromeKey == key then return end
	self.chromeKey = key

	local isBlizzard = look == "blizzard"
	f.title:SetShown(not isBlizzard)
	f.header:SetShown(isBlizzard)
	self:ApplyBackground()

	f.scroll:ClearAllPoints()
	if isBlizzard then
		f.header:SetPoint("TOPLEFT")
		f.header:SetPoint("TOPRIGHT")
		f.header:SetHeight(ns:Scale(BLIZZ_HEADER_HEIGHT))
		f.scroll:SetPoint("TOPLEFT", f.header, "BOTTOMLEFT", 0, -ns:Scale(BLIZZ_HEADER_GAP))
		f.scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -BLIZZ_RIGHT_PADDING, PADDING)
	else
		f.scroll:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -4)
		f.scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PADDING, PADDING)
	end
end

-- Sets the tracker background's opacity from the Background Opacity option.
function Tracker:ApplyBackground()
	local f = self.frame
	if f and f.SetBackdropColor then
		f:SetBackdropColor(0, 0, 0, ns.db.bgOpacity / 100)
	end
end

-- Collapses every zone, or expands them all if they're all collapsed already.
function Tracker:ToggleAllZones()
	local zones = self.zones or {}
	local collapse = not self:AllZonesCollapsed()
	for _, zone in ipairs(zones) do
		ns.db.collapsed[zone.key] = collapse or nil
	end
	self:Layout()
end

function Tracker:AllZonesCollapsed()
	local zones = self.zones or {}
	for _, zone in ipairs(zones) do
		if not ns.db.collapsed[zone.key] then return false end
	end
	return #zones > 0
end

-- The window grows and shrinks downwards as it fits its contents, so it has to
-- be anchored by its top edge.
function Tracker:SavePosition()
	local f = self.frame
	local point, _, relPoint, x, y = f:GetPoint()
	if not (point and point:find("^TOP")) then
		point, relPoint, x, y = "TOPLEFT", "BOTTOMLEFT", f:GetLeft(), f:GetTop()
		f:ClearAllPoints()
		f:SetPoint(point, UIParent, relPoint, x, y)
	end
	ns.db.point = { point, "UIParent", relPoint, x, y }
end

function Tracker:RestorePosition()
	local f = self.frame
	if not f then return end
	local p = ns.db.point
	f:ClearAllPoints()
	f:SetPoint(p[1], _G[p[2]] or UIParent, p[3], p[4], p[5])
	self:UpdateItemButtons()
end

function Tracker:RestoreSize()
	if not self.frame or InCombatLockdown() then return end
	self.frame:SetWidth(ns.db.width)
	self:Layout()
end

function Tracker:ApplyWidth()
	if not self.frame or InCombatLockdown() then return end
	self.frame:SetWidth(ns.db.width)
end

function Tracker:Toggle()
	if not self.frame then return end
	if InCombatLockdown() then
		ns:Print("Can't show or hide the tracker in combat.")
		return
	end
	self.frame:SetShown(not self.frame:IsShown())
	self:UpdateItemButtons()
	ns.RecipeTracker:Layout()
end

function Tracker:UpdateItemButtons()
	if self.frame and self.itemEntries then
		ns.ItemButtons:Update(self.frame, self.itemEntries)
	end
end

function Tracker:Refresh()
	if not self.frame then return end
	self.zones = ns.Data:GetZones()
	self:Layout()
end

-- QuestieLike look ------------------------------------------------------------
-- Compact rows: zone headers, "[level] title" quest rows and "- objective" lines,
-- with quest item buttons on the left.

-- Each look's layout returns the content width and height and the item button
-- entries (see ItemButtons:Update).

local function LayoutQuestie(f, zones)
	local content = f.content
	local width = f:GetWidth() - PADDING * 2
	local y = 0

	local zoneHeight, questHeight, objectiveHeight = ns:Scale(ZONE_HEIGHT), ns:Scale(QUEST_HEIGHT), ns:Scale(OBJECTIVE_HEIGHT)
	-- Quests are only indented under zone headers.
	local questIndent = ns.db.groupByZone and ns:Scale(QUEST_INDENT) or 0
	local objectiveIndent = ns:Scale(OBJECTIVE_INDENT)
	local itemSize, itemGap = ns:Scale(ITEM_SIZE), ns:Scale(ITEM_GAP)

	local totalQuests = 0
	local focusedQuestID = C_SuperTrack.GetSuperTrackedQuestID()
	-- topInset: distance from the top of the frame to the top of the scroll area
	-- (matches the title/scroll anchors in ApplyChrome).
	local itemEntries = {
		size = itemSize,
		topInset = PADDING + f.title:GetStringHeight() + 4,
		leftInset = PADDING + questIndent,
	}

	for zoneIndex, zone in ipairs(zones) do
		totalQuests = totalQuests + #zone.quests
		-- Without a header (zone grouping off) there's nothing to expand it with.
		local collapsed = zone.name and ns.db.collapsed[zone.key]

		if zone.name then
			local zr = AcquireZoneRow(content)
			zr.zoneName = zone.key
			zr:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
			zr:SetSize(width, zoneHeight)
			zr.bg:Hide()
			zr.toggle:Hide()
			zr.toggleHighlight:Hide()
			zr.text:ClearAllPoints()
			zr.text:SetPoint("LEFT")
			zr.text:SetTextColor(1, 1, 1) -- white so zone headers stand out from quests
			zr.text:SetFormattedText("%s %s |cff888888(%d)|r", collapsed and "+" or "-", zone.name, #zone.quests)
			y = y + zoneHeight
		end

		if not collapsed then
			for _, quest in ipairs(zone.quests) do
				local qr = AcquireQuestRow(content)
				qr.questID = quest.questID
				qr.quest = quest
				qr:SetPoint("TOPLEFT", content, "TOPLEFT", questIndent, -y)
				qr:SetSize(width - questIndent, questHeight)
				qr.poi:Hide()

				-- Shift the quest's text right to make room for its item button.
				local itemIndent = quest.item and (itemSize + itemGap) or 0
				local blockTop = y
				qr.text:ClearAllPoints()
				-- The row spans the quest's objectives too, so the title sits in its top strip.
				local titleMid = -questHeight / 2
				qr.text:SetPoint("LEFT", qr, "TOPLEFT", itemIndent, titleMid)
				if ShowWaypointButton(qr, questHeight) then
					qr.waypoint:SetPoint("RIGHT", qr, "TOPRIGHT", 0, titleMid)
					qr.text:SetPoint("RIGHT", qr.waypoint, "LEFT", -2, 0)
				else
					qr.text:SetPoint("RIGHT", qr, "TOPRIGHT", 0, titleMid)
				end
				qr.text:SetWordWrap(false)
				-- Focus highlight starts at the quest name, after any item button.
				qr.focusBg:SetPoint("TOPLEFT", qr, "TOPLEFT", itemIndent - 4, 0)
				qr.focusBg:SetPoint("BOTTOMRIGHT", qr, "TOPRIGHT", 0, -questHeight)
				qr.hoverBg:SetPoint("TOPLEFT", qr.focusBg)
				if quest.item then
					itemEntries[#itemEntries + 1] = { quest = quest, y = y }
				end

				local suffix = ""
				if quest.isFailed then
					suffix = " |cffff2020(Failed)|r"
				elseif quest.isComplete then
					suffix = " |cff20ff20(Complete)|r"
				end
				local elite = quest.isElite and "+" or ""
				local party = #quest.partyMembers > 0 and (" |cff66ccff(+%d)|r"):format(#quest.partyMembers) or ""
				local isFocused = quest.questID == focusedQuestID
				qr.focusBg:SetShown(isFocused)
				qr.focusBar:SetShown(isFocused)
				qr.text:SetFormattedText("[%d%s] %s%s%s", quest.level, elite, quest.title, party, suffix)
				qr.text:SetTextColor(QuestColor(quest))
				y = y + questHeight

				if not quest.isComplete then
					for _, obj in ipairs(quest.objectives) do
						if obj.text and obj.text ~= "" then
							local fs = AcquireObjectiveRow(content).text
							local indent = questIndent + math.max(objectiveIndent, itemIndent)
							fs:ClearAllPoints()
							fs:SetPoint("TOPLEFT", content, "TOPLEFT", indent, -y)
							fs:SetWidth(width - indent)
							fs:SetWordWrap(false)
							fs:SetText("- " .. obj.text)
							if obj.finished then
								fs:SetTextColor(0.5, 0.5, 0.5)
							else
								fs:SetTextColor(0.9, 0.9, 0.9)
							end
							y = y + objectiveHeight
						end
					end
				elseif not quest.isFailed then
					-- Same line as the default look; wrapped since it can be a sentence.
					local text, isFallback = GetCompletionLine(quest)
					local fs = AcquireObjectiveRow(content).text
					local indent = questIndent + math.max(objectiveIndent, itemIndent)
					fs:ClearAllPoints()
					fs:SetPoint("TOPLEFT", content, "TOPLEFT", indent, -y)
					fs:SetWidth(width - indent)
					fs:SetWordWrap(true)
					fs:SetText("- " .. text)
					if isFallback then
						fs:SetTextColor(0.5, 0.5, 0.5)
					else
						fs:SetTextColor(0.9, 0.9, 0.9)
					end
					y = y + math.max(fs:GetStringHeight(), objectiveHeight)
				end
				-- Complete quests keep their timer: timed deliveries are complete
				-- as soon as they're accepted, but still have to be handed in in time.
				if quest.timer and not quest.isFailed then
					local fs = AcquireObjectiveRow(content).text
					local indent = questIndent + math.max(objectiveIndent, itemIndent)
					fs:ClearAllPoints()
					fs:SetPoint("TOPLEFT", content, "TOPLEFT", indent, -y)
					fs:SetWidth(width - indent)
					fs:SetWordWrap(false)
					AddTimerLine(fs, quest.timer, "- " .. TIMER_PREFIX)
					y = y + objectiveHeight
				end
				-- Make sure the item button doesn't overlap the next quest.
				if quest.item then
					y = math.max(y, blockTop + itemSize)
				end
				-- Stretch the row over the objectives so hover and clicks cover the whole quest.
				qr:SetHeight(y - blockTop)
				y = y + (quest.item and ITEM_QUEST_SPACING or QUEST_SPACING)
			end
		end
		if zoneIndex < #zones then y = y + ZONE_SPACING end
	end

	f.title:SetFormattedText("Quests |cff888888(%d)|r", totalQuests)
	return width, y, itemEntries
end

-- Default look ----------------------------------------------------------------
-- Blizzard's objective tracker: header bars, quest POI bubbles, wrapped
-- objective lines with check marks and item buttons on the right, plus our
-- collapsible zone groups.

-- Sets a font string's text at the given width and returns its height.
local function SetWrappedText(fs, text, width, maxLines)
	fs:SetWidth(width)
	fs:SetWordWrap(true)
	if fs.SetMaxLines then fs:SetMaxLines(maxLines or 0) end
	fs:SetText(text)
	return math.max(fs:GetStringHeight(), ns:Scale(BLIZZ_MIN_LINE_HEIGHT))
end

local function UpdatePOI(poi, quest, isFocused)
	local size = ns:Scale(BLIZZ_POI_SIZE)
	poi:SetSize(size, size)
	SetAtlasScaled(poi.bg, isFocused and "UI-QuestPoi-QuestNumber-SuperTracked" or "UI-QuestPoi-QuestNumber")
	SetAtlasScaled(poi.highlight, "UI-QuestPoi-InnerGlow")
	if quest.isComplete then
		SetAtlasScaled(poi.icon, "UI-QuestIcon-TurnIn-Normal")
	else
		SetAtlasScaled(poi.icon, isFocused and "Quest-In-Progress-Icon-Brown" or "Quest-In-Progress-Icon-yellow")
	end
	poi:Show()
end

local function LayoutBlizzard(f, zones)
	local content = f.content
	local width = f:GetWidth() - BLIZZ_RIGHT_PADDING
	local y = 0

	local zoneHeight = ns:Scale(BLIZZ_ZONE_HEIGHT)
	local blockX = ns:Scale(BLIZZ_BLOCK_X)
	local lineSpacing = ns:Scale(BLIZZ_LINE_SPACING)
	local itemSize = ns:Scale(BLIZZ_ITEM_SIZE)
	local itemBorder = ns:Scale(BLIZZ_ITEM_BORDER)
	local checkSize = ns:Scale(BLIZZ_CHECK_SIZE)
	local focusedQuestID = C_SuperTrack.GetSuperTrackedQuestID()
	local itemEntries = {
		size = itemSize,
		topInset = ns:Scale(BLIZZ_HEADER_HEIGHT) + ns:Scale(BLIZZ_HEADER_GAP),
		leftInset = 0,
	}

	-- Top header button collapses or expands every zone.
	local toggle = f.header.toggle
	local allCollapsed = Tracker:AllZonesCollapsed()
	local state = allCollapsed and "expand" or "collapse"
	toggle:SetNormalAtlas("ui-questtrackerbutton-" .. state .. "-all")
	toggle:SetPushedAtlas("ui-questtrackerbutton-" .. state .. "-all-pressed")
	toggle:SetHighlightAtlas("ui-questtrackerbutton-red-highlight", "ADD")
	toggle:SetSize(ns:Scale(18), ns:Scale(19))
	local settings = f.header.settings
	settings:SetSize(ns:Scale(18), ns:Scale(19))
	settings.icon:SetSize(ns:Scale(SETTINGS_ICON_WIDTH), ns:Scale(SETTINGS_ICON_HEIGHT))

	for zoneIndex, zone in ipairs(zones) do
		-- Without a header (zone grouping off), the top header's button still collapses it.
		local collapsed = ns.db.collapsed[zone.key]

		if zone.name then
			local zr = AcquireZoneRow(content)
			zr.zoneName = zone.key
			zr:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
			zr:SetSize(width, zoneHeight)
			zr.bg:Show()
			SetAtlasScaled(zr.toggle, collapsed and "ui-questtrackerbutton-secondary-expand" or "ui-questtrackerbutton-secondary-collapse")
			SetAtlasScaled(zr.toggleHighlight, "ui-questtrackerbutton-yellow-highlight")
			zr.toggle:Show()
			zr.toggleHighlight:Show()
			zr.text:ClearAllPoints()
			zr.text:SetPoint("LEFT", ns:Scale(BLIZZ_ZONE_TEXT_X), 0)
			zr.text:SetPoint("RIGHT", zr.toggle, "LEFT", -4, 0)
			zr.text:SetWordWrap(false)
			zr.text:SetTextColor(unpack(BLIZZ_HEADER_COLOR))
			zr.text:SetFormattedText("%s |cffb0b0b0(%d)|r", zone.name, #zone.quests)
			y = y + zoneHeight
		end

		if not collapsed then
			y = y + ns:Scale(BLIZZ_HEADER_TO_BLOCK)
			for i, quest in ipairs(zone.quests) do
				local isFocused = quest.questID == focusedQuestID
				local blockTop = y
				local blockWidth = width - blockX
				-- Lines stop short of the item button, as in Blizzard's tracker.
				local textWidth = blockWidth
				if quest.item then
					textWidth = blockWidth - itemSize - itemBorder * 2
					itemEntries[#itemEntries + 1] = { quest = quest, y = y, x = width - itemSize - itemBorder }
				end

				local qr = AcquireQuestRow(content)
				qr.questID = quest.questID
				qr.quest = quest
				qr.focusBg:Hide()
				qr.focusBar:Hide()
				qr.text:ClearAllPoints()
				qr.text:SetPoint("TOPLEFT")
				qr.hoverBg:SetPoint("TOPLEFT", -2, 0)
				local elite = quest.isElite and "+" or ""
				local party = #quest.partyMembers > 0 and (" |cff66ccff(+%d)|r"):format(#quest.partyMembers) or ""
				local title = ("[%d%s] %s%s"):format(quest.level, elite, quest.title, party)
				local waypointSize = ns:Scale(BLIZZ_WAYPOINT_SIZE)
				local titleWidth = textWidth
				if ShowWaypointButton(qr, waypointSize) then
					qr.waypoint:SetPoint("TOPRIGHT")
					titleWidth = textWidth - waypointSize - 2
				end
				local titleHeight = SetWrappedText(qr.text, title, titleWidth, 2)
				qr.text:SetTextColor(QuestColor(quest))
				qr:SetPoint("TOPLEFT", content, "TOPLEFT", blockX, -y)
				qr:SetSize(textWidth, titleHeight)
				qr.poi:ClearAllPoints()
				qr.poi:SetPoint("TOPRIGHT", qr, "TOPLEFT", ns:Scale(BLIZZ_POI_X), ns:Scale(BLIZZ_POI_Y))
				UpdatePOI(qr.poi, quest, isFocused)
				y = y + titleHeight

				-- text: line text; color: {r, g, b}; dash: "dash", "check" or nil
				local function AddLine(text, color, dash)
					local line = AcquireObjectiveRow(content)
					y = y + lineSpacing
					line.dash:ClearAllPoints()
					line.dash:SetPoint("TOPLEFT", content, "TOPLEFT", blockX, -y + 1)
					local dashWidth = line.dash:GetStringWidth()
					line.dash:SetTextColor(unpack(BLIZZ_OBJECTIVE_COLOR))
					line.dash:SetShown(dash == "dash")
					if dash == "check" then
						line.check:ClearAllPoints()
						line.check:SetPoint("TOPLEFT", line.dash, "TOPLEFT", ns:Scale(BLIZZ_CHECK_X), ns:Scale(BLIZZ_CHECK_Y))
						line.check:SetSize(checkSize, checkSize)
						line.check:Show()
					end
					line.text:ClearAllPoints()
					line.text:SetPoint("TOPLEFT", content, "TOPLEFT", blockX + dashWidth, -y)
					line.text:SetTextColor(unpack(color))
					y = y + SetWrappedText(line.text, text, textWidth - dashWidth)
					return line
				end

				if quest.isFailed then
					AddLine(FAILED or "Failed", { DIM_RED_FONT_COLOR:GetRGB() })
				elseif quest.isComplete then
					local text, isFallback = GetCompletionLine(quest)
					AddLine(text, isFallback and BLIZZ_COMPLETE_COLOR or BLIZZ_OBJECTIVE_COLOR)
				else
					for _, obj in ipairs(quest.objectives) do
						if obj.text and obj.text ~= "" then
							if obj.finished then
								AddLine(obj.text, BLIZZ_COMPLETE_COLOR, "check")
							else
								AddLine(obj.text, BLIZZ_OBJECTIVE_COLOR, "dash")
							end
						end
					end
				end
				-- Complete quests keep their timer: timed deliveries are complete
				-- as soon as they're accepted, but still have to be handed in in time.
				if quest.timer and not quest.isFailed then
					local line = AddLine(TIMER_PREFIX, BLIZZ_OBJECTIVE_COLOR, "dash")
					AddTimerLine(line.text, quest.timer, TIMER_PREFIX)
				end

				-- Make sure the item button doesn't overlap the next quest.
				if quest.item then
					y = math.max(y, blockTop + itemSize + itemBorder)
				end
				-- Stretch the row over the objectives so hover and clicks cover the whole quest.
				qr:SetHeight(y - blockTop)
				if i < #zone.quests then
					y = y + ns:Scale(BLIZZ_BLOCK_SPACING)
				end
			end
		end
		if zoneIndex < #zones then y = y + ns:Scale(BLIZZ_ZONE_SPACING) end
	end

	return width, y, itemEntries
end

local LAYOUTS = { questie = LayoutQuestie, blizzard = LayoutBlizzard }

function Tracker:Layout()
	local f = self.frame
	if not f or not self.zones then return end

	local look = ns:GetStyle().look
	self:ApplyChrome(look)
	ReleaseAll()
	self.layoutWidth = f:GetWidth()
	local width, height, itemEntries = LAYOUTS[look](f, self.zones)
	f.content:SetSize(width, math.max(height, 1))
	f:SetScript("OnUpdate", #timerLines > 0 and UpdateTimers or nil)
	self.itemEntries = itemEntries

	-- Fit the window to its contents, up to the bottom of the screen (the frame
	-- is anchored by its top and parented to UIParent, so GetTop is the room
	-- below it); past that it scrolls. Otherwise use the height set with the
	-- grip, left alone while the grip is being dragged.
	local targetHeight
	if ns.db.autoHeight then
		targetHeight = math.floor(itemEntries.topInset + height + PADDING + 0.5)
		local top = f:GetTop()
		if top then
			targetHeight = math.min(targetHeight, math.max(math.floor(top), MIN_HEIGHT))
		end
	elseif not self.sizing then
		targetHeight = ns.db.height
	end
	if targetHeight and math.abs(f:GetHeight() - targetHeight) >= 1 then
		f:SetHeight(targetHeight)
	end

	self:UpdateScroll()
end

-- Keeps the scroll offset valid when the content shrinks or the window grows.
function Tracker:UpdateScroll()
	local scroll = self.frame.scroll
	scroll:UpdateScrollChildRect()
	if scroll:GetVerticalScroll() > scroll:GetVerticalScrollRange() then
		scroll:SetVerticalScroll(scroll:GetVerticalScrollRange())
	end
	self:UpdateItemButtons()
end
