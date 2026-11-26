local addonName, ns = ...

-- Options panel under Options > AddOns, built on the Settings API.
local Options = {}
ns.Options = Options

local TITLE = "Enhanced Quest Tracker"

local function AddCheckbox(category, key, name, tooltip, onChanged)
	local setting = Settings.RegisterAddOnSetting(category, addonName .. "_" .. key, key, ns.db,
		Settings.VarType.Boolean, name, ns.defaults[key])
	if onChanged then
		setting:SetValueChangedCallback(onChanged)
	end
	return Settings.CreateCheckbox(category, setting, tooltip)
end

function Options:Init()
	local category, layout = Settings.RegisterVerticalLayoutCategory(TITLE)
	self.category = category

	layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Display Options"))

	AddCheckbox(category, "hideBlizzardTracker", "Hide Blizzard Quest Tracker",
		"Hide the default objective tracker while this addon is enabled.",
		function() ns:UpdateBlizzardTracker() end)

	local styleSetting = Settings.RegisterAddOnSetting(category, addonName .. "_style", "style", ns.db,
		Settings.VarType.String, "Style", ns.defaults.style)
	styleSetting:SetValueChangedCallback(function()
		ns:UpdateTextStyle()
		ns.Tracker:Layout()
		ns.RecipeTracker:Layout()
	end)
	local function GetStyleOptions()
		local container = Settings.CreateControlTextContainer()
		for _, style in ipairs(ns.styles) do
			container:Add(style.key, style.name)
		end
		return container:GetData()
	end
	Settings.CreateDropdown(category, styleSetting, GetStyleOptions,
		"Visual style of the tracker. Default looks like Blizzard's quest tracker; High Contrast outlines all tracker text so it's easier to read over the game world.")

	local fontFaceSetting = Settings.RegisterAddOnSetting(category, addonName .. "_font", "font", ns.db,
		Settings.VarType.String, "Font", ns.defaults.font)
	fontFaceSetting:SetValueChangedCallback(function()
		ns:UpdateTextStyle()
		ns.Tracker:Layout()
		ns.RecipeTracker:Layout()
	end)
	local function GetFontOptions()
		local container = Settings.CreateControlTextContainer()
		for _, name in ipairs(ns:GetFonts()) do
			container:Add(name, name)
		end
		return container:GetData()
	end
	Settings.CreateDropdown(category, fontFaceSetting, GetFontOptions,
		"Font used for all tracker text. Default uses the game's own fonts. Fonts from SharedMedia and similar addons are listed too.")

	local fontSetting = Settings.RegisterAddOnSetting(category, addonName .. "_fontScale", "fontScale", ns.db,
		Settings.VarType.Number, "Font Size", ns.defaults.fontScale)
	fontSetting:SetValueChangedCallback(function()
		ns:UpdateTextStyle()
		ns.Tracker:Layout()
		ns.RecipeTracker:Layout()
	end)
	local fontOptions = Settings.CreateSliderOptions(70, 150, 5)
	if MinimalSliderWithSteppersMixin then
		fontOptions:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, function(value)
			return value .. "%"
		end)
	end
	Settings.CreateSlider(category, fontSetting, fontOptions, "Size of the tracker text, as a percentage of the default.")

	local bgSetting = Settings.RegisterAddOnSetting(category, addonName .. "_bgOpacity", "bgOpacity", ns.db,
		Settings.VarType.Number, "Background Opacity", ns.defaults.bgOpacity)
	bgSetting:SetValueChangedCallback(function()
		ns.Tracker:ApplyBackground()
		ns.RecipeTracker:ApplyBackground()
	end)
	local bgOptions = Settings.CreateSliderOptions(0, 100, 5)
	if MinimalSliderWithSteppersMixin then
		bgOptions:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, function(value)
			return value .. "%"
		end)
	end
	Settings.CreateSlider(category, bgSetting, bgOptions, "Opacity of the tracker's background. 0% is fully transparent.")

	local widthSetting = Settings.RegisterAddOnSetting(category, addonName .. "_width", "width", ns.db,
		Settings.VarType.Number, "Tracker Width", ns.defaults.width)
	widthSetting:SetValueChangedCallback(function()
		ns.Tracker:ApplyWidth()
		ns.RecipeTracker:ApplyWidth()
	end)
	local widthOptions = Settings.CreateSliderOptions(180, 600, 10)
	if MinimalSliderWithSteppersMixin then
		widthOptions:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right)
	end
	Settings.CreateSlider(category, widthSetting, widthOptions, "Width of the quest and profession trackers in pixels.")

	AddCheckbox(category, "groupByZone", "Group Quests by Zone",
		"Group tracked quests under collapsible zone headers. When off, all quests are listed together, sorted by level.",
		function() ns:RequestRefresh() end)

	AddCheckbox(category, "autoHeight", "Fit Height to Contents",
		"Grow and shrink the tracker to fit the quests shown, up to the bottom of the screen. When off, drag the resize grip to set the height yourself.",
		function() ns.Tracker:Layout() end)

	AddCheckbox(category, "currentZoneFirst", "Show Current Zone First",
		"When grouping quests by zone, put the zone you're in at the top of the tracker.",
		function() ns:RequestRefresh() end)

	AddCheckbox(category, "nearbyItemButton", "Show Nearby Quest Item Button",
		"Show a button with a quest's usable item when you're near its objective: the item's target is in range, or you're in the quest's area on the map. Move it in Edit Mode.",
		function() ns.NearbyItem:ApplyEnabled() end)

	AddCheckbox(category, "showRewards", "Show Quest Rewards on Mouse Over",
		"Show a quest's rewards in a tooltip when you mouse over it in the tracker. In a party, they're listed below the party's progress.")

	if ns.TomTom:IsAvailable() then
		AddCheckbox(category, "tomtomButton", "Show TomTom Waypoint Buttons",
			"Show a button next to each quest that sets a TomTom waypoint to it. Quests without a known location have no button.",
			function() ns:RequestRefresh() end)
	end

	-- Party Options: these only apply while in a party (not a raid).
	layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Party Options"))

	-- Questie makes its own party announcements, so ours are greyed out (and
	-- skipped in Announce.lua) while it's loaded.
	local questie = ns.Questie:IsLoaded()
	local questieNote = questie and "\n\n|cffff8000Disabled because Questie is loaded. Use Questie's announcement options instead.|r" or ""
	local function NotQuestie() return not questie end

	AddCheckbox(category, "announceParty", "Announce Completed Quests",
		"When in a party, post a message in party chat when a quest's objectives are complete." .. questieNote)
		:AddModifyPredicate(NotQuestie)

	AddCheckbox(category, "announceAccepted", "Announce Accepted Quests",
		"When in a party, post a message in party chat when you accept a quest." .. questieNote)
		:AddModifyPredicate(NotQuestie)

	AddCheckbox(category, "autoShare", "Auto Share Accepted Quests",
		"When in a party, automatically share quests with party members as you accept them (if the quest can be shared). Quests shared with you aren't shared back.")

	Settings.RegisterAddOnCategory(category)
end

function Options:Open()
	if self.category then
		Settings.OpenToCategory(self.category:GetID())
	end
end
