# Enhanced Quest Tracker

Goal is to create a questie style quest tracker UI element.

Core Features
- Collapsable Sections by quest zone (optional), with the current zone optionally first
- Quests ordered by quest level ascending

## Layout

```
EnhancedQuestTracker.toc         Addon manifest (Interface 16001 = WoW Forever 1.60.1)
src/Core.lua                     Namespace, saved variables, events, slash commands
src/QuestData.lua                Reads C_QuestLog into zones -> quests (sorted by level)
src/Questie.lua                  Optional Questie compatibility (tracker popup, announcements)
src/Announce.lua                 Party chat messages for accepted/completed quests, auto-sharing
src/TomTom.lua                   Optional TomTom waypoints to quest locations
src/ItemButtons.lua              Secure buttons for usable quest items
src/Tracker.lua                  Tracker frame, collapsible zone headers, quest/objective rows
src/RecipeData.lua               Reads tracked profession recipes and reagent counts
src/RecipeTracker.lua            Separate tracker window for tracked recipes
src/Options.lua                  Options > AddOns settings panel
```

## Install

Symlink (or copy) this folder into `World of Warcraft/_forever_/Interface/AddOns/EnhancedQuestTracker`.

## Slash commands

`/eqt` toggle · `/eqt options` · `/eqt move` (open Edit Mode) · `/eqt blizz` (toggle hiding Blizzard's tracker) · `/eqt announce` (toggle party completion messages) · `/eqt announceaccept` (toggle party accepted messages) · `/eqt share` (toggle auto-sharing accepted quests) · `/eqt expand` · `/eqt reset` (position and size)

Party: a blue `(+N)` after a quest shows how many party members also have it; hover the quest to see their progress.

Quest items: quests with a usable item show a button at the right of the quest name; click it to use the item. It disappears once the quest is complete. The buttons only update outside combat.

Quest clicks: left-click opens the quest, Shift-click untracks (or links it if you are typing in chat), right-click opens a menu with Focus, Untrack, Share Quest, Share In Chat and Abandon.

Style: Options > AddOns > Enhanced Quest Tracker has a Style dropdown to change how the tracker looks. "Default" looks like Blizzard's quest tracker (header bars, quest map icons you can click to focus a quest, check marks on finished objectives, item buttons on the right) but keeps the zone groups; click a zone's bar to collapse it, or the button on the top bar to collapse or expand every zone; the cog next to it opens the options. "QuestieLike - High Contrast" outlines all tracker text so it's easier to read over the game world.

Options: Options > AddOns > Enhanced Quest Tracker has two sections.
- Display Options: Hide Blizzard Quest Tracker, Style, Font (Default keeps the game's own fonts; also Friz Quadrata, Arial Narrow, Skurri, Morpheus, 2002, 2002 Bold, DorisPP from `media/fonts/DORISBR.ttf`, and any font registered with LibSharedMedia; fonts that fail to load are left out of the list and fall back to Default), Font Size (70–150%; row spacing and quest item buttons scale with it), Background Opacity (0–100%, default 0%), Tracker Width, Fit Height to Contents (on by default), Group Quests by Zone (on by default; when off, `Data:GetZones` returns a single group with no name and no header is drawn), Show Current Zone First (off by default; only applies when grouping by zone), Show Nearby Quest Item Button (on by default; see below), Show Quest Rewards on Mouse Over (off by default; rewards come from `Data:GetRewards` and are added below party progress in the quest tooltip), and Show TomTom Waypoint Buttons (only registered when TomTom is loaded).
- Party Options (party only, not raids): Announce Completed Quests (on by default), Announce Accepted Quests and Auto Share Accepted Quests (both off by default).

Party announcements and sharing: completed quests are detected by `Announce:Scan` on quest log updates; accepted quests come from `QUEST_ACCEPTED`. Auto share skips quests that were shared with you, detected in `QUEST_DETAIL` by the quest giver being a player.

Questie: `Questie` is an `OptionalDeps` in the .toc. When it's loaded and its own tracker is on (`Questie.db.profile.trackerEnabled`), a popup a few seconds after login offers to disable it through `QuestieTracker:Disable()` (the same thing Questie's Enable Tracker option does, which reloads the UI). "Don't Ask Again" saves `questiePromptDismissed`. While Questie is loaded, Announce Completed Quests and Announce Accepted Quests are greyed out and do nothing, because Questie has its own announcements. Your saved choices are kept for when Questie is removed. Auto Share still works.

TomTom: `TomTom` is an `OptionalDeps` in the .toc so it loads first. With TomTom loaded, quests with a known location get a map button at the right of the quest name that sets a TomTom waypoint (and points the arrow) to the quest; while it's set the button shows a red X that removes it. `RemoveWaypoint`/`ClearAllWaypoints` are hooked so the button resets when TomTom removes the waypoint itself (e.g. on arrival). The location comes from `C_QuestLog.GetNextWaypoint`, falling back to the quest's POI in `C_QuestLog.GetQuestsOnMap` for the player's map and its parents. Quests without a location have no button; `QUEST_POI_UPDATE` refreshes the tracker when location data loads. `Waypoint:Update` runs on each debounced refresh: it moves the waypoint when the quest's location changes (an objective updates or it becomes ready to hand in) and removes it once the quest leaves the log (handed in or abandoned). Setting a waypoint also focuses the quest (`C_SuperTrack.SetSuperTrackedQuestID`); on `SUPER_TRACKING_CHANGED`, the waypoint is cancelled if its quest is no longer focused. Cancelling the waypoint leaves the focus alone.

Zone groups: each group has a `key` its collapsed state is saved under in `collapsed` (the zone name, or `*all*` for the single ungrouped list). Show Current Zone First finds the player's zone through `C_Map.GetBestMapForUnit`, moving up from Micro (building) maps to their parent zone, because `GetRealZoneText` gives the building name indoors (e.g. "Lakeshire Inn"). The name is matched against the quest log's zone headers.

Nearby quest item: a single quest item button (`NearbyItem.lua`) that only appears when you're near an objective whose item you can use: the item's target is in range (`IsQuestLogSpecialItemInRange`), or you're inside the quest's objective area (`C_Minimap.IsInsideQuestBlob`). In-range targets win over areas, then the closest quest (`C_QuestLog.GetDistanceSqToQuest`). Every quest in the log counts, tracked or not. Its icon turns red when the item's target is out of range. It's a secure button, so it can't change in combat and catches up when combat ends. In Edit Mode it shows as a placeholder with Edit Mode's selection box; drag it to move it. Its position is saved in `nearbyItemPoint`, and `/eqt reset` puts it back above the action bars.

Profession recipes: recipes tracked from the professions window (`C_TradeSkillUI.GetRecipesTracked`) get their own tracker window, hidden while none are tracked. It lists each recipe's required reagents with how many you have, read with the same `ProfessionsUtil` helpers as forever's Blizzard_ProfessionsRecipeTracker; reagents turn grey (Default look: a check mark) once you have enough. It follows the quest tracker's style, font size, background opacity, width and show/hide, and sizes its height to fit. Left-click opens the recipe, Shift-click untracks (or links it if you are typing in chat), right-click opens a menu with View Recipe and Untrack Recipe; click the title (Default look: the header's button) to collapse it. It's moved in Edit Mode, where it shows even while no recipes are tracked. Its position is saved separately in `recipePoint` and `/eqt reset` puts it back below the quest tracker.

Moving and resizing: open Edit Mode (`/eqt move`). The quest tracker, profession tracker and nearby quest item button each get Edit Mode's selection box (`EditMode.lua`); drag it to move the frame. Outside Edit Mode they can't be moved. The quest tracker's resize grip only shows in Edit Mode. With Fit Height to Contents on (the default), the tracker's height fits its contents, growing and shrinking as quests are tracked and zones are expanded or collapsed, up to the bottom of the screen, and the grip in the bottom-right corner only changes the width. With it off, drag the grip to set the width and height yourself. Either way, scroll with the mouse wheel when the list is taller than the window.
