-- Lost Ghost Alert: warns when one of the watched NPCs (the Duskwood "Lost" quest
-- ghosts, Hillsbrad's Shadowy Assassins, Riverglades' Ghostmaw) shows up on a nameplate, as a vignette,
-- or under the mouse.
local ADDON = ...

local REALERT_SECONDS = 120 -- don't re-alert for the same unit within this window

-- Each zone is recognised by map ID (retail and classic IDs; Forever's are
-- unverified) or by its English zone name as a fallback.
local ZONES = {
	{
		zone = "Duskwood", mapIDs = { [47] = true, [1431] = true },
		names = { "Lost Watcher", "Lost Knight", "Lost Defender", "Lost Stalker" },
	},
	{
		zone = "Hillsbrad Foothills", mapIDs = { [25] = true, [1424] = true },
		names = { "Shadowy Assassin" },
		-- Spawn points from RXPGuides' Forever dangerous-mob data (stealthed, lvl 37-38).
		spots = {
			{ x = 49.0, y = 55.2, label = "Shadowy Assassin" },
			{ x = 52.2, y = 56.0, label = "Shadowy Assassin" },
			{ x = 51.6, y = 62.4, label = "Shadowy Assassin" },
			{ x = 49.4, y = 59.0, label = "Shadowy Assassin" },
		},
	},
	{
		zone = "Riverglades", mapIDs = { [2548] = true }, -- WoW Forever zone
		names = { "Ghostmaw" },
		-- Elite crocolisk (lvl 42, "WANTED: Ghostmaw"); spot from OneForAll's tame data.
		spots = {
			{ x = 52.0, y = 54.1, label = "Ghostmaw" },
		},
	},
}

local defaults = {
	extra = {}, -- names added with /lga add; watched in every zone above
	ignore = {}, -- built-in names switched off with /lga remove
	log = {}, -- investigation log lines, newest last (see /lga log)
	crierAlert = false, -- alert when the Town Crier speaks in Hillsbrad (off unless /lga crier)
	anywhere = false, -- false = only alert in the zones above
	sound = true,
	flash = true,
	mark = true, -- put a skull on the NPC
	pins = true, -- show known spawn points on the world map
}

local db
local lastAlert = {} -- key (GUID or name) -> GetTime()

local function Print(msg)
	print("|cff88ccffLost Ghost Alert:|r " .. msg)
end

local function IsSecret(v)
	return issecretvalue and issecretvalue(v)
end

local function ZoneForMap(mapID)
	if not mapID then return end
	for _, z in ipairs(ZONES) do
		if z.mapIDs[mapID] then return z end
	end
	local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
	if info and info.mapType == Enum.UIMapType.Zone then
		for _, z in ipairs(ZONES) do
			if info.name == z.zone then return z end
		end
	end
end

local function CurrentZone()
	local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	local z = ZoneForMap(mapID)
	if z then return z end
	local zoneText = GetRealZoneText and GetRealZoneText()
	for _, zz in ipairs(ZONES) do
		if zoneText == zz.zone then return zz end
	end
end

local function ZoneOK()
	return db.anywhere or CurrentZone() ~= nil
end

local function InList(lower, list)
	for _, n in ipairs(list) do
		if lower == n:lower() then return true end
	end
	return false
end

local function Matches(name)
	if type(name) ~= "string" or IsSecret(name) then return false end
	local lower = name:lower()
	if InList(lower, db.ignore) then return false end
	if InList(lower, db.extra) then return true end
	if db.anywhere then
		for _, z in ipairs(ZONES) do
			if InList(lower, z.names) then return true end
		end
		return false
	end
	local z = CurrentZone()
	return z ~= nil and InList(lower, z.names)
end

---------------------------------------------------------------------------
-- Alert banner with a secure "Target" button
---------------------------------------------------------------------------
local banner = CreateFrame("Frame", "LostGhostAlertBanner", UIParent, "BackdropTemplate")
banner:SetSize(320, 64)
banner:SetPoint("TOP", UIParent, "TOP", 0, -140)
banner:SetFrameStrata("HIGH")
banner:SetBackdrop({
	bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
	edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
	edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
banner:SetBackdropColor(0.05, 0.05, 0.15, 0.9)
banner:SetBackdropBorderColor(0.5, 0.8, 1)
banner:SetMovable(true)
banner:EnableMouse(true)
banner:RegisterForDrag("LeftButton")
banner:SetScript("OnDragStart", banner.StartMoving)
banner:SetScript("OnDragStop", banner.StopMovingOrSizing)
banner:Hide()

banner.text = banner:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
banner.text:SetPoint("TOP", 0, -10)

local targetBtn = CreateFrame("Button", "LostGhostAlertTargetButton", banner, "SecureActionButtonTemplate, UIPanelButtonTemplate")
targetBtn:SetSize(100, 22)
targetBtn:SetPoint("BOTTOMLEFT", 40, 8)
targetBtn:SetText("Target")
targetBtn:RegisterForClicks("AnyUp", "AnyDown")
targetBtn:SetAttribute("type", "macro")

local closeBtn = CreateFrame("Button", nil, banner, "UIPanelButtonTemplate")
closeBtn:SetSize(100, 22)
closeBtn:SetPoint("BOTTOMRIGHT", -40, 8)
closeBtn:SetText("Dismiss")
closeBtn:SetScript("OnClick", function() banner:Hide() end)

local pendingName -- name changed during combat; apply when combat ends
local function SetTargetName(name)
	if InCombatLockdown() then
		pendingName = name
	else
		-- SetRaidTarget is protected, so the skull goes on via the macro (hardware click).
		local macro = "/targetexact " .. name
		if db and db.mark then macro = macro .. "\n/tm 8" end
		targetBtn:SetAttribute("macrotext", macro)
	end
end

local function RaidWarning(msg)
	if RaidWarningUtil and RaidWarningUtil.AddMessage then
		RaidWarningUtil.AddMessage(msg, ChatTypeInfo["RAID_WARNING"])
	elseif RaidNotice_AddMessage and RaidWarningFrame then
		RaidNotice_AddMessage(RaidWarningFrame, msg, ChatTypeInfo["RAID_WARNING"])
	end
end

---------------------------------------------------------------------------
-- Investigation log: sightings, NPC speech and quest turn-ins in watched
-- zones, timestamped, saved in SavedVariables so spawns can be correlated.
---------------------------------------------------------------------------
local LOG_MAX = 1000

local function Stamp()
	local h, m = GetGameTime()
	return ("%s (server %02d:%02d)"):format(date("%Y-%m-%d %H:%M:%S"), h, m)
end

local function PlayerCoords()
	local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	if not pos then return "?" end
	local x, y = pos:GetXY()
	if IsSecret(x) or IsSecret(y) then return "?" end
	return ("%.1f,%.1f"):format(x * 100, y * 100)
end

local function Log(kind, text)
	if not db then return end
	local zone = CurrentZone()
	table.insert(db.log, ("%s | %s | %s | %s @ %s"):format(
		Stamp(), kind, text, zone and zone.zone or (GetRealZoneText() or "?"), PlayerCoords()))
	while #db.log > LOG_MAX do table.remove(db.log, 1) end
end

-- Creature GUID: Creature-0-server-instance-zoneUID-npcID-spawnUID
local function GUIDInfo(guid)
	if type(guid) ~= "string" or IsSecret(guid) then return "?" end
	local unitType, _, _, _, _, npcID, spawnUID = strsplit("-", guid)
	if unitType ~= "Creature" and unitType ~= "Vehicle" then return unitType or "?" end
	return ("npc %s spawn %s"):format(npcID or "?", spawnUID or "?")
end

local function Alert(name, key, unit, how)
	if not key or IsSecret(key) then key = name end
	local now = GetTime()
	if lastAlert[key] and now - lastAlert[key] < REALERT_SECONDS then return end
	lastAlert[key] = now

	if how ~= "test" then
		Log("SEEN", ("%s (%s, %s)"):format(name, how, GUIDInfo(unit and UnitGUID(unit) or key)))
	end

	local msg = name .. " is nearby!"
	RaidWarning(msg)
	Print(msg .. " (" .. how .. ")")
	banner.text:SetText("|cffffd100" .. name .. "|r")
	SetTargetName(name)
	banner:Show()

	if db.sound then PlaySound(SOUNDKIT.RAID_WARNING, "Master") end
	if db.flash and FlashClientIcon then FlashClientIcon() end
end

local function CheckUnit(unit, how)
	if not ZoneOK() or not UnitExists(unit) or UnitIsPlayer(unit) then return end
	local name = UnitName(unit)
	if Matches(name) then
		Alert(name, UnitGUID(unit), unit, how)
	end
end

local function CheckVignette(guid)
	if not ZoneOK() or not (C_VignetteInfo and C_VignetteInfo.GetVignetteInfo) then return end
	local info = C_VignetteInfo.GetVignetteInfo(guid)
	if info and Matches(info.name) then
		Alert(info.name, info.objectGUID or guid, nil, "vignette")
	end
end

local function ScanAll()
	if not ZoneOK() then return end
	if C_NamePlate and C_NamePlate.GetNamePlates then
		for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
			if plate.namePlateUnitToken then CheckUnit(plate.namePlateUnitToken, "nameplate") end
		end
	end
	if C_VignetteInfo and C_VignetteInfo.GetVignettes then
		for _, guid in ipairs(C_VignetteInfo.GetVignettes()) do CheckVignette(guid) end
	end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("ZONE_CHANGED_NEW_AREA")
f:RegisterEvent("NAME_PLATE_UNIT_ADDED")
f:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
f:RegisterEvent("PLAYER_TARGET_CHANGED")
f:RegisterEvent("VIGNETTE_MINIMAP_UPDATED")
f:RegisterEvent("VIGNETTES_UPDATED")
f:RegisterEvent("PLAYER_REGEN_ENABLED")
f:RegisterEvent("CHAT_MSG_MONSTER_YELL")
f:RegisterEvent("CHAT_MSG_MONSTER_SAY")
f:RegisterEvent("CHAT_MSG_MONSTER_EMOTE")
f:RegisterEvent("CHAT_MSG_RAID_BOSS_EMOTE")
f:RegisterEvent("QUEST_TURNED_IN")
f:RegisterEvent("QUEST_ACCEPTED")

local SPEECH_KIND = {
	CHAT_MSG_MONSTER_YELL = "YELL", CHAT_MSG_MONSTER_SAY = "SAY",
	CHAT_MSG_MONSTER_EMOTE = "EMOTE", CHAT_MSG_RAID_BOSS_EMOTE = "EMOTE",
}

local function OnSpeech(event, text, sender)
	if not CurrentZone() then return end
	if type(text) ~= "string" or IsSecret(text) or IsSecret(sender) then return end
	sender = type(sender) == "string" and sender or "?"
	Log(SPEECH_KIND[event], sender .. ": " .. text)
	if db.crierAlert and CurrentZone().zone == "Hillsbrad Foothills" and sender:lower():find("town crier", 1, true) then
		Print("|cffffd100Town Crier spoke|r - watch for Shadowy Assassins.")
		if db.sound then PlaySound(SOUNDKIT.READY_CHECK, "Master") end
	end
end

local function QuestTitle(questID)
	local title = C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID)
	return ("%s (%d)"):format(title or "?", questID)
end

f:SetScript("OnEvent", function(_, event, arg1, arg2)
	if event == "ADDON_LOADED" then
		if arg1 ~= ADDON then return end
		LostGhostAlertDB = LostGhostAlertDB or {}
		db = LostGhostAlertDB
		db.prefixes = nil -- v1.0.0 matched any "Lost " prefix; now exact names
		db.crier = nil -- replaced by crierAlert, which defaults to off
		for k, v in pairs(defaults) do
			if db[k] == nil then db[k] = type(v) == "table" and { unpack(v) } or v end
		end
		-- v1.1.0 kept one flat name list; keep only the names the user added.
		if db.names then
			for _, n in ipairs(db.names) do
				local builtIn = false
				for _, z in ipairs(ZONES) do
					if InList(n:lower(), z.names) then builtIn = true end
				end
				if not builtIn and not InList(n:lower(), db.extra) then table.insert(db.extra, n) end
			end
			db.names = nil
		end
		f:UnregisterEvent("ADDON_LOADED")
		return
	end
	if not db then return end

	if event == "NAME_PLATE_UNIT_ADDED" then
		CheckUnit(arg1, "nameplate")
	elseif event == "UPDATE_MOUSEOVER_UNIT" then
		CheckUnit("mouseover", "mouseover")
	elseif event == "PLAYER_TARGET_CHANGED" then
		CheckUnit("target", "target")
	elseif event == "VIGNETTE_MINIMAP_UPDATED" then
		if arg1 then CheckVignette(arg1) end
	elseif event == "PLAYER_REGEN_ENABLED" then
		if pendingName then SetTargetName(pendingName); pendingName = nil end
	elseif SPEECH_KIND[event] then
		OnSpeech(event, arg1, arg2)
	elseif event == "QUEST_TURNED_IN" or event == "QUEST_ACCEPTED" then
		-- QUEST_ACCEPTED's payload is (questID) on current clients; older ones sent (logIndex, questID).
		local questID = (event == "QUEST_ACCEPTED" and arg2) or arg1
		if type(questID) == "number" and CurrentZone() then
			Log(event == "QUEST_TURNED_IN" and "TURNIN" or "ACCEPT", QuestTitle(questID))
		end
	else -- entering world / zone change / vignettes refreshed
		ScanAll()
	end
end)

-- Backstop re-scan in case an event was missed.
C_Timer.NewTicker(3, function() if db then ScanAll() end end)

---------------------------------------------------------------------------
-- World map pins for known spawn points
---------------------------------------------------------------------------
local PIN_TEMPLATE = "LostGhostAlertSpotPinTemplate"

-- Mixin for the XML pin template (LostGhostAlert.xml).
LostGhostAlertSpotPinMixin = CreateFromMixins(MapCanvasPinMixin)

function LostGhostAlertSpotPinMixin:OnLoad()
	self:UseFrameLevelType("PIN_FRAME_LEVEL_VIGNETTE")
	self:SetScalingLimits(1, 1.0, 1.4)
end

function LostGhostAlertSpotPinMixin:OnAcquired(spot)
	self.spot = spot
	self:SetPosition(spot.x / 100, spot.y / 100)
end

function LostGhostAlertSpotPinMixin:OnMouseEnter()
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText(self.spot.label)
	GameTooltip:AddLine(("Spawn point %.1f, %.1f"):format(self.spot.x, self.spot.y), 1, 1, 1)
	GameTooltip:AddLine("Lost Ghost Alert", 0.5, 0.8, 1)
	GameTooltip:Show()
end

function LostGhostAlertSpotPinMixin:OnMouseLeave()
	GameTooltip:Hide()
end

-- Protected in combat; the pins don't take clicks, so skip it (see workspace CLAUDE.md).
function LostGhostAlertSpotPinMixin:SetPassThroughButtons() end

local spotProvider = CreateFromMixins(MapCanvasDataProviderMixin)

function spotProvider:RemoveAllData()
	self:GetMap():RemoveAllPinsByTemplate(PIN_TEMPLATE)
end

function spotProvider:RefreshAllData()
	self:RemoveAllData()
	if not (db and db.pins) then return end
	local z = ZoneForMap(self:GetMap():GetMapID())
	if not (z and z.spots) then return end
	for _, spot in ipairs(z.spots) do
		if not InList(spot.label:lower(), db.ignore) then
			self:GetMap():AcquirePin(PIN_TEMPLATE, spot)
		end
	end
end

local function AttachToWorldMap()
	if WorldMapFrame and WorldMapFrame.AddDataProvider and not spotProvider.attached then
		WorldMapFrame:AddDataProvider(spotProvider)
		spotProvider.attached = true
	end
end
AttachToWorldMap()
if not spotProvider.attached then
	local loader = CreateFrame("Frame")
	loader:RegisterEvent("ADDON_LOADED")
	loader:SetScript("OnEvent", function(self, _, name)
		if name == "Blizzard_WorldMap" then
			AttachToWorldMap()
			self:UnregisterAllEvents()
		end
	end)
end

local function RefreshPins()
	if spotProvider.attached and spotProvider:GetMap() then spotProvider:RefreshAllData() end
end

-- Waypoint to the nearest known spawn point in the current zone.
local function WaypointNearest()
	local z = CurrentZone()
	if not (z and z.spots) then
		Print("No known spawn points for this zone.")
		return
	end
	for _, s in ipairs(z.spots) do
		Print(("%s: %.1f, %.1f"):format(s.label, s.x, s.y))
	end
	local mapID = C_Map.GetBestMapForUnit("player")
	local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	if not pos then return end
	local px, py = pos:GetXY()
	if IsSecret(px) or IsSecret(py) then return end
	local best, bestDist
	for _, s in ipairs(z.spots) do
		local dx, dy = s.x / 100 - px, s.y / 100 - py
		local d = dx * dx + dy * dy
		if not bestDist or d < bestDist then best, bestDist = s, d end
	end
	if best and C_Map.CanSetUserWaypointOnMap and C_Map.CanSetUserWaypointOnMap(mapID) and UiMapPoint then
		C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, best.x / 100, best.y / 100))
		if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
			C_SuperTrack.SetSuperTrackedUserWaypoint(true)
		end
		Print(("Waypoint set to the nearest one: %.1f, %.1f"):format(best.x, best.y))
	end
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local function Toggle(key, label)
	db[key] = not db[key]
	Print(label .. ": " .. (db[key] and "|cff00ff00on|r" or "|cffff0000off|r"))
end

SLASH_LOSTGHOSTALERT1 = "/lga"
SLASH_LOSTGHOSTALERT2 = "/lostghost"
SlashCmdList.LOSTGHOSTALERT = function(input)
	local cmd, rest = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
	cmd = cmd:lower()
	if cmd == "anywhere" then
		Toggle("anywhere", "Alert in every zone")
	elseif cmd == "sound" then
		Toggle("sound", "Sound")
	elseif cmd == "flash" then
		Toggle("flash", "Taskbar flash")
	elseif cmd == "mark" then
		Toggle("mark", "Skull marker")
	elseif cmd == "pins" then
		Toggle("pins", "World map spawn pins")
		RefreshPins()
	elseif cmd == "where" then
		WaypointNearest()
	elseif cmd == "add" and rest ~= "" then
		local lower = rest:lower()
		for i = #db.ignore, 1, -1 do
			if db.ignore[i]:lower() == lower then table.remove(db.ignore, i) end
		end
		if not InList(lower, db.extra) then table.insert(db.extra, rest) end
		Print("Now watching for \"" .. rest .. "\".")
	elseif cmd == "remove" and rest ~= "" then
		local lower = rest:lower()
		for i = #db.extra, 1, -1 do
			if db.extra[i]:lower() == lower then table.remove(db.extra, i) end
		end
		for _, z in ipairs(ZONES) do
			if InList(lower, z.names) and not InList(lower, db.ignore) then table.insert(db.ignore, rest) end
		end
		Print("Stopped watching for \"" .. rest .. "\".")
	elseif cmd == "plates" then
		if InCombatLockdown() then Print("Can't change nameplate settings in combat.") return end
		SetCVar("nameplateShowFriendlyNpcs", 1)
		SetCVar("nameplateShowAll", 1)
		SetCVar("nameplateShowEnemies", 1)
		Print("Turned on enemy and friendly NPC nameplates (needed to spot NPCs at range).")
	elseif cmd == "test" then
		Alert("Lost Test Ghost", "test" .. GetTime(), nil, "test")
	elseif cmd == "list" then
		local function Show(label, list)
			local shown = {}
			for _, n in ipairs(list) do
				if not InList(n:lower(), db.ignore) then table.insert(shown, n) end
			end
			Print(label .. ": " .. (#shown > 0 and table.concat(shown, ", ") or "(none)"))
		end
		for _, z in ipairs(ZONES) do Show(z.zone, z.names) end
		Show("Added (all zones)", db.extra)
		if #db.ignore > 0 then Print("Switched off: " .. table.concat(db.ignore, ", ")) end
		Print(db.anywhere and "Alerting in every zone." or "Alerting only in the zones above.")
	elseif cmd == "crier" then
		Toggle("crierAlert", "Town Crier alert (Hillsbrad only)")
	elseif cmd == "log" then
		local n = tonumber(rest) or 20
		Print(("Last %d of %d log lines:"):format(math.min(n, #db.log), #db.log))
		for i = math.max(1, #db.log - n + 1), #db.log do print(db.log[i]) end
	elseif cmd == "clearlog" then
		wipe(db.log)
		Print("Log cleared.")
	elseif cmd == "note" and rest ~= "" then
		Log("NOTE", rest)
		Print("Noted.")
	elseif cmd == "quests" then
		-- Southshore chain from RXPGuides; only these IDs are known locally.
		for _, q in ipairs({ { 510, "Foreboding Plans" }, { 511, "Encrypted Letter" } }) do
			local done = C_QuestLog.IsQuestFlaggedCompleted(q[1])
			Print(("%s (%d): %s"):format(q[2], q[1], done and "|cff00ff00completed|r" or "|cffff0000not completed|r"))
		end
	elseif cmd == "reset" then
		wipe(lastAlert)
		Print("Cleared alert cooldowns.")
	else
		Print("/lga list - show watched NPCs per zone")
		Print("/lga plates - turn on NPC nameplates (do this once)")
		Print("/lga where - list spawn points here and waypoint the nearest")
		Print("/lga log [n] - show the last n log lines | clearlog | note <text>")
		Print("/lga quests - check the Southshore quest chain")
		Print("/lga test | anywhere | sound | flash | mark | pins | crier | reset")
		Print("/lga add <full name> | remove <full name>")
	end
end
