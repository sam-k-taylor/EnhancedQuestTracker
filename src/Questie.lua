local _, ns = ...

-- Optional Questie compatibility. Questie has its own quest tracker and its own
-- party announcements, so when it's loaded we offer to turn its tracker off and
-- leave announcing to it (see Announce.lua and Options.lua).
local QuestieCompat = {}
ns.Questie = QuestieCompat

local POPUP = "ENHANCEDQUESTTRACKER_DISABLE_QUESTIE_TRACKER"

local function IsAddOnLoaded(name)
	if C_AddOns and C_AddOns.IsAddOnLoaded then
		return C_AddOns.IsAddOnLoaded(name)
	end
	return _G.IsAddOnLoaded and _G.IsAddOnLoaded(name)
end

function QuestieCompat:IsLoaded()
	return IsAddOnLoaded("Questie") and true or false
end

-- Questie's profile settings (AceDB), once Questie has initialised.
local function GetQuestieProfile()
	local questie = _G.Questie
	return questie and questie.db and questie.db.profile
end

function QuestieCompat:IsTrackerEnabled()
	local profile = GetQuestieProfile()
	return profile and profile.trackerEnabled and true or false
end

-- Turns off Questie's tracker the same way its own "Enable Tracker" option does,
-- which reloads the UI.
function QuestieCompat:DisableTracker()
	if InCombatLockdown() then
		ns:Print("Can't disable Questie's tracker in combat. Try again after combat, or turn off Enable Tracker in Questie's options.")
		return
	end
	local tracker = _G.QuestieLoader and _G.QuestieLoader:ImportModule("QuestieTracker")
	if tracker and tracker.Disable then
		tracker:Disable()
		return
	end
	-- Older or changed Questie: flip the setting ourselves. Questie reads it at login.
	local profile = GetQuestieProfile()
	if profile then
		profile.trackerEnabled = false
		ReloadUI()
	end
end

StaticPopupDialogs[POPUP] = {
	text = "Questie's quest tracker is enabled, so you'll see two quest trackers.\n\nDisable Questie's tracker and use Enhanced Quest Tracker instead? This will reload your UI.",
	button1 = "Disable Questie Tracker",
	button2 = "Not Now",
	button3 = "Don't Ask Again",
	OnAccept = function() QuestieCompat:DisableTracker() end,
	OnAlt = function()
		ns.db.questiePromptDismissed = true
		ns:Print("Okay, you won't be asked again. Turn off Enable Tracker in Questie's options to disable its tracker.")
	end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	preferredIndex = 3,
}

-- Called at login: if Questie's tracker is on, ask whether to turn it off.
function QuestieCompat:CheckTracker()
	if not self:IsLoaded() or ns.db.questiePromptDismissed then return end
	-- Give Questie (and the rest of the UI) a moment to finish starting up.
	C_Timer.After(3, function()
		if self:IsTrackerEnabled() then
			StaticPopup_Show(POPUP)
		end
	end)
end
