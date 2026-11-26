local addonName, ns = ...

ns.name = addonName

local DEFAULTS = {
	point = { "TOPRIGHT", "UIParent", "TOPRIGHT", -80, -220 },
	width = 260,
	height = 400,
	hideBlizzardTracker = true,
	announceParty = true,
	announceAccepted = false,
	autoShare = false,
	showRewards = false,
	tomtomButton = true, -- only shown when TomTom is installed
	style = "Default",
	font = "Default", -- name from ns:GetFonts(); Default keeps each text's own font
	fontScale = 100, -- percent of the default font sizes
	bgOpacity = 0, -- percent opacity of the tracker background
	groupByZone = true,
	currentZoneFirst = false,
	autoHeight = true, -- fit the tracker's height to its contents (see Tracker:Layout)
	collapsed = {}, -- [zone key] = true (see Data:GetZones)
	-- Profession recipe tracker (see RecipeTracker.lua), below the quest tracker.
	recipePoint = { "TOPRIGHT", "UIParent", "TOPRIGHT", -80, -630 },
	recipesCollapsed = false,
	-- Nearby quest item button (see NearbyItem.lua), moved in Edit Mode.
	nearbyItemButton = true,
	nearbyItemPoint = { "BOTTOM", "UIParent", "BOTTOM", 0, 260 },
	questiePromptDismissed = false, -- "Don't Ask Again" on the Questie tracker popup
}
ns.defaults = DEFAULTS

-- Visual styles for the tracker, in the order shown in the Style dropdown.
-- look picks the tracker's layout and art (see Tracker.lua); textOutline is the
-- font flag applied to all tracker text.
ns.styles = {
	{ key = "Default", name = "Default", look = "blizzard", textOutline = "" },
	{ key = "QuestieLike", name = "QuestieLike", look = "questie", textOutline = "" },
	{ key = "QuestieLikeHighContrast", name = "QuestieLike - High Contrast", look = "questie", textOutline = "OUTLINE" },
}

local function FindStyle(key)
	for _, style in ipairs(ns.styles) do
		if style.key == key then return style end
	end
end

function ns:GetStyle()
	return FindStyle(ns.db.style) or FindStyle(DEFAULTS.style)
end

local function ApplyDefaults(db, defaults)
	for k, v in pairs(defaults) do
		if db[k] == nil then
			db[k] = type(v) == "table" and CopyTable(v) or v
		elseif type(v) == "table" and type(db[k]) == "table" and k ~= "point" and k ~= "recipePoint"
			and k ~= "nearbyItemPoint" then
			ApplyDefaults(db[k], v)
		end
	end
end

function ns:Print(...)
	print("|cff33ff99" .. addonName .. "|r:", ...)
end

-- Debounced refresh: QUEST_LOG_UPDATE can fire many times per second.
local refreshPending = false
function ns:RequestRefresh()
	if refreshPending then return end
	refreshPending = true
	C_Timer.After(0.1, function()
		refreshPending = false
		ns.Announce:Scan()
		ns.TomTom:Update()
		ns.Tracker:Refresh()
		ns.RecipeTracker:Refresh()
		ns.NearbyItem:Refresh()
	end)
end

-- Fonts ---------------------------------------------------------------------

-- Fonts offered by the Font option, besides Default (each text's own font, which
-- has the right glyphs for the client's language). Fonts the client can't load
-- are left out (see ns:GetFonts), so bundled fonts can be optional files.
local FONTS = {
	{ name = "Friz Quadrata", path = "Fonts\\FRIZQT__.TTF" },
	{ name = "Arial Narrow", path = "Fonts\\ARIALN.TTF" },
	{ name = "Skurri", path = "Fonts\\skurri.ttf" },
	{ name = "Morpheus", path = "Fonts\\MORPHEUS.ttf" },
	{ name = "2002", path = "Fonts\\2002.ttf" },
	{ name = "2002 Bold", path = "Fonts\\2002B.ttf" },
	{ name = "DorisPP", path = "Interface\\AddOns\\" .. addonName .. "\\media\\fonts\\DORISBR.ttf" },
}
local DEFAULT_FONT = "Default"

-- The client loads font files from addons asynchronously: the first SetFont
-- with a new file starts loading it and fails, and later calls succeed once
-- it's loaded. Missing files keep failing. So a font that fails is retried for
-- a while (see WatchFont), and the tracker text is restyled when it loads.
local FONT_RETRY_INTERVAL = 0.25
local FONT_RETRY_LIMIT = 40 -- 10 seconds

local fontLoads = {} -- [path] = true once it has loaded
local fontProbes = {} -- [path] = font string used to load it
local fontRetries = {} -- [path] = attempts left, while it's still loading
local fontTicker

-- Returns whether path has loaded, trying to load it if not.
local function CanLoadFont(path)
	if fontLoads[path] then return true end
	local probe = fontProbes[path]
	if not probe then
		probe = UIParent:CreateFontString(nil, "BACKGROUND")
		fontProbes[path] = probe
	end
	if probe:SetFont(path, 12, "") then
		fontLoads[path] = true
		fontRetries[path] = nil
		return true
	end
	return false
end

-- Keeps trying fonts that failed to load until they load or run out of
-- attempts; when one loads, the tracker text is restyled.
local function RetryFonts()
	local loaded, pending = false, false
	for path, left in pairs(fontRetries) do
		if CanLoadFont(path) then
			loaded = true
		elseif left <= 1 then
			fontRetries[path] = nil
		else
			fontRetries[path] = left - 1
			pending = true
		end
	end
	if not pending and fontTicker then
		fontTicker:Cancel()
		fontTicker = nil
	end
	if loaded and ns.db and ns.Tracker then
		ns:UpdateTextStyle()
		ns.Tracker:Layout()
		ns.RecipeTracker:Layout()
	end
end

local function WatchFont(path)
	if CanLoadFont(path) or fontRetries[path] then return end
	fontRetries[path] = FONT_RETRY_LIMIT
	fontTicker = fontTicker or C_Timer.NewTicker(FONT_RETRY_INTERVAL, RetryFonts)
end

local function GetSharedMedia()
	return LibStub and LibStub("LibSharedMedia-3.0", true)
end

-- Returns the font file for a font name, or nil for Default or a font that's
-- no longer available. Fonts registered with LibSharedMedia (by SharedMedia
-- and similar addons) are offered too.
function ns:GetFontPath(name)
	if not name or name == DEFAULT_FONT then return end
	for _, font in ipairs(FONTS) do
		if font.name == name and CanLoadFont(font.path) then
			return font.path
		end
	end
	-- Not one of ours (or ours failed to load): another addon may have it.
	local lsm = GetSharedMedia()
	local path = lsm and lsm:IsValid("font", name) and lsm:Fetch("font", name)
	return path and CanLoadFont(path) and path or nil
end

-- Starts loading the bundled fonts and any fonts other addons have registered,
-- so they're ready by the time they're picked. Called again at login, once the
-- other addons have registered theirs.
function ns:PreloadFonts()
	for _, font in ipairs(FONTS) do WatchFont(font.path) end
	local lsm = GetSharedMedia()
	if lsm then
		for _, name in ipairs(lsm:List("font")) do
			local path = lsm:Fetch("font", name)
			if path then WatchFont(path) end
		end
	end
end
ns:PreloadFonts()

-- Prints whether each bundled and game font loads, for /eqt fonts.
function ns:PrintFonts()
	for _, font in ipairs(FONTS) do
		local state = CanLoadFont(font.path) and "|cff00ff00loaded|r"
			or fontRetries[font.path] and "|cffffff00loading|r" or "|cffff0000failed|r"
		ns:Print(font.name, state, font.path)
	end
	ns:Print("Selected:", ns.db.font, ns:GetFontPath(ns.db.font) or "(Default)")
end

-- Names of the fonts that can be picked, Default first.
function ns:GetFonts()
	-- seen holds names and (lower-cased) paths, so a font another addon
	-- registered under a different name isn't listed twice.
	local names, seen = { DEFAULT_FONT }, { [DEFAULT_FONT] = true }
	for _, font in ipairs(FONTS) do
		if CanLoadFont(font.path) then
			names[#names + 1] = font.name
			seen[font.name] = true
			seen[font.path:lower()] = true
		end
	end
	local lsm = GetSharedMedia()
	if lsm then
		local extra = {}
		for _, name in ipairs(lsm:List("font")) do
			local path = not seen[name] and ns:GetFontPath(name)
			if path and not seen[path:lower()] then
				extra[#extra + 1] = name
				seen[name] = true
				seen[path:lower()] = true
			end
		end
		table.sort(extra)
		for _, name in ipairs(extra) do names[#names + 1] = name end
	end
	return names
end

-- Text styling ----------------------------------------------------------------

-- Every tracker font string is registered here, with its template's font and
-- size, so the font, style's text outline and font size options can be applied
-- to existing text. A font string can use a different base size per look.
local styledText = {} -- [fontString] = { font = template font, size = base font size, looks = { [look] = size } }

-- Scales a font-relative size (row heights, indents) by the font size option.
function ns:Scale(value)
	return math.floor(value * ns.db.fontScale / 100 + 0.5)
end

local function ApplyTextStyle(fontString, info)
	local style = ns:GetStyle()
	local size = info.looks and info.looks[style.look] or info.size
	local font = ns:GetFontPath(ns.db.font) or info.font
	fontString:SetFont(font, size * ns.db.fontScale / 100, style.textOutline)
end

-- lookSizes: optional { [look] = base font size } overriding the template's size.
function ns:RegisterText(fontString, lookSizes)
	local font, size = fontString:GetFont()
	local info = { font = font, size = size, looks = lookSizes }
	styledText[fontString] = info
	ApplyTextStyle(fontString, info)
end

function ns:UpdateTextStyle()
	for fontString, info in pairs(styledText) do
		ApplyTextStyle(fontString, info)
	end
end

-- Blizzard tracker hiding ---------------------------------------------------

local hiddenParent = CreateFrame("Frame")
hiddenParent:Hide()

local originalParent -- where Blizzard had the tracker before we hid it
local hooked = false
local updating = false

function ns:UpdateBlizzardTracker()
	local blizz = ObjectiveTrackerFrame
	if not blizz or updating then return end

	-- Blizzard's managed frame / Edit Mode layout re-parents the tracker during
	-- login, which would undo our hiding, so re-apply whenever that happens.
	if not hooked then
		hooked = true
		hooksecurefunc(blizz, "SetParent", function(_, parent)
			if parent ~= hiddenParent then
				originalParent = parent
				if ns.db.hideBlizzardTracker then ns:UpdateBlizzardTracker() end
			end
		end)
	end

	if InCombatLockdown() then return end -- retried on PLAYER_REGEN_ENABLED

	updating = true
	if ns.db.hideBlizzardTracker then
		if blizz:GetParent() ~= hiddenParent then
			originalParent = blizz:GetParent()
			blizz:SetParent(hiddenParent)
		end
	elseif blizz:GetParent() == hiddenParent then
		blizz:SetParent(originalParent or UIParent)
	end
	updating = false
end

-- Events --------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("QUEST_LOG_UPDATE")
events:RegisterEvent("QUEST_ACCEPTED")
events:RegisterEvent("QUEST_DETAIL")
events:RegisterEvent("QUEST_POI_UPDATE") -- quest locations loaded, for TomTom buttons
events:RegisterEvent("QUEST_REMOVED")
events:RegisterEvent("QUEST_WATCH_LIST_CHANGED")
events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
events:RegisterEvent("SUPER_TRACKING_CHANGED")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("UNIT_QUEST_LOG_CHANGED")
events:RegisterEvent("BAG_UPDATE_DELAYED")
events:RegisterEvent("BAG_UPDATE_COOLDOWN")
events:RegisterEvent("TRACKED_RECIPE_UPDATE")
events:RegisterEvent("CURRENCY_DISPLAY_UPDATE") -- reagents can be currencies

events:SetScript("OnEvent", function(_, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == addonName then
			EnhancedQuestTrackerDB = EnhancedQuestTrackerDB or {}
			ns.db = EnhancedQuestTrackerDB
			-- The old High Contrast Mode checkbox is now a style. Players from before
			-- styles existed keep the QuestieLike look they had.
			if ns.db.highContrast ~= nil then
				if ns.db.style == nil then
					ns.db.style = ns.db.highContrast and "QuestieLikeHighContrast" or "QuestieLike"
				end
				ns.db.highContrast = nil
			end
			-- The background used to be fixed per style: none for Default, 35% for
			-- QuestieLike. Players from before the opacity option keep what they had.
			if ns.db.bgOpacity == nil and ns.db.style ~= nil and ns.db.style ~= "Default" then
				ns.db.bgOpacity = 35
			end
			-- Moving the trackers is now done in Edit Mode, so there's nothing to lock.
			ns.db.locked = nil
			ApplyDefaults(ns.db, DEFAULTS)
			ns.Options:Init()
		elseif arg1 == "Blizzard_ObjectiveTracker" and ns.db then
			ns:UpdateBlizzardTracker()
		end
	elseif event == "PLAYER_LOGIN" then
		ns:PreloadFonts()
		ns.Tracker:Init()
		ns.RecipeTracker:Init()
		ns.NearbyItem:Init()
		ns:UpdateBlizzardTracker()
		ns:RequestRefresh()
		ns.Questie:CheckTracker()
	elseif event == "PLAYER_ENTERING_WORLD" then
		ns:UpdateBlizzardTracker()
		ns:RequestRefresh()
	elseif event == "PLAYER_REGEN_ENABLED" then
		ns:UpdateBlizzardTracker()
		ns.ItemButtons:OnCombatEnded()
		ns.NearbyItem:OnCombatEnded()
	elseif event == "QUEST_DETAIL" then
		ns.Announce:OnQuestDetail()
	elseif event == "QUEST_ACCEPTED" then
		ns.Announce:OnQuestAccepted(arg1)
		ns:RequestRefresh()
	elseif event == "SUPER_TRACKING_CHANGED" then
		ns.TomTom:OnSuperTrackingChanged()
		ns:RequestRefresh()
	elseif event == "BAG_UPDATE_COOLDOWN" then
		ns.ItemButtons:UpdateCooldowns()
		ns.NearbyItem:UpdateCooldowns()
	else
		ns:RequestRefresh()
	end
end)

-- Slash commands ------------------------------------------------------------

SLASH_ENHANCEDQUESTTRACKER1 = "/eqt"
SLASH_ENHANCEDQUESTTRACKER2 = "/enhancedquesttracker"
SlashCmdList.ENHANCEDQUESTTRACKER = function(msg)
	local cmd = strtrim(msg or ""):lower()
	if cmd == "move" or cmd == "lock" then
		if EditModeManagerFrame and not InCombatLockdown() then
			ShowUIPanel(EditModeManagerFrame)
		else
			ns:Print("Open Edit Mode to move or resize the trackers.")
		end
	elseif cmd == "blizz" then
		ns.db.hideBlizzardTracker = not ns.db.hideBlizzardTracker
		ns:UpdateBlizzardTracker()
		ns:Print(ns.db.hideBlizzardTracker and "Blizzard tracker hidden." or "Blizzard tracker shown.")
	elseif (cmd == "announce" or cmd == "announceaccept") and ns.Questie:IsLoaded() then
		ns:Print("Party announcements are handled by Questie while it's loaded.")
	elseif cmd == "announce" then
		ns.db.announceParty = not ns.db.announceParty
		ns:Print(ns.db.announceParty and "Party quest completion announcements on." or "Party quest completion announcements off.")
	elseif cmd == "announceaccept" then
		ns.db.announceAccepted = not ns.db.announceAccepted
		ns:Print(ns.db.announceAccepted and "Party quest accepted announcements on." or "Party quest accepted announcements off.")
	elseif cmd == "share" then
		ns.db.autoShare = not ns.db.autoShare
		ns:Print(ns.db.autoShare and "Auto-sharing accepted quests with party on." or "Auto-sharing accepted quests with party off.")
	elseif cmd == "expand" then
		wipe(ns.db.collapsed)
		ns:RequestRefresh()
	elseif cmd == "reset" then
		ns.db.point = CopyTable(DEFAULTS.point)
		ns.db.width, ns.db.height = DEFAULTS.width, DEFAULTS.height
		ns.Tracker:RestoreSize()
		ns.Tracker:RestorePosition()
		ns.db.recipePoint = CopyTable(DEFAULTS.recipePoint)
		ns.RecipeTracker:ApplyWidth()
		ns.RecipeTracker:RestorePosition()
		ns.db.nearbyItemPoint = CopyTable(DEFAULTS.nearbyItemPoint)
		ns.NearbyItem:RestorePosition()
	elseif cmd == "fonts" then
		ns:PrintFonts()
	elseif cmd == "options" or cmd == "config" then
		ns.Options:Open()
	elseif cmd == "toggle" or cmd == "" then
		ns.Tracker:Toggle()
	else
		ns:Print("Commands: toggle, options, move, blizz, announce, announceaccept, share, expand, reset")
	end
end
