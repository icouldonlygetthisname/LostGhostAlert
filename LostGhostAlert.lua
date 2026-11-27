-- Lost Ghost Alert: warns when one of the watched NPCs (the Duskwood "Lost" quest
-- ghosts, Hillsbrad's Shadowy Assassins) shows up on a nameplate, as a vignette,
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
	},
}

local defaults = {
	extra = {}, -- names added with /lga add; watched in every zone above
	ignore = {}, -- built-in names switched off with /lga remove
	anywhere = false, -- false = only alert in the zones above
	sound = true,
	flash = true,
	mark = true, -- put a skull on the NPC
}

local db
local lastAlert = {} -- key (GUID or name) -> GetTime()

local function Print(msg)
	print("|cff88ccffLost Ghost Alert:|r " .. msg)
end

local function IsSecret(v)
	return issecretvalue and issecretvalue(v)
end

local function CurrentZone()
	local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	local zoneText = GetRealZoneText and GetRealZoneText()
	for _, z in ipairs(ZONES) do
		if (mapID and z.mapIDs[mapID]) or zoneText == z.zone then return z end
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

local function Alert(name, key, unit, how)
	if not key or IsSecret(key) then key = name end
	local now = GetTime()
	if lastAlert[key] and now - lastAlert[key] < REALERT_SECONDS then return end
	lastAlert[key] = now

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

f:SetScript("OnEvent", function(_, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 ~= ADDON then return end
		LostGhostAlertDB = LostGhostAlertDB or {}
		db = LostGhostAlertDB
		db.prefixes = nil -- v1.0.0 matched any "Lost " prefix; now exact names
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
	else -- entering world / zone change / vignettes refreshed
		ScanAll()
	end
end)

-- Backstop re-scan in case an event was missed.
C_Timer.NewTicker(3, function() if db then ScanAll() end end)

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
	elseif cmd == "reset" then
		wipe(lastAlert)
		Print("Cleared alert cooldowns.")
	else
		Print("/lga list - show watched NPCs per zone")
		Print("/lga plates - turn on NPC nameplates (do this once)")
		Print("/lga test | anywhere | sound | flash | mark | reset")
		Print("/lga add <full name> | remove <full name>")
	end
end
