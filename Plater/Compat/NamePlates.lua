--[[
    Plater for WoW 3.3.5a - nameplates

    The 3.3.5 client draws nameplates as unnamed children of WorldFrame and gives them
    no unit token. This file:
      - finds those frames and gives each a token ("nameplate1", "nameplate2", ...);
      - raises NAME_PLATE_CREATED / NAME_PLATE_UNIT_ADDED / NAME_PLATE_UNIT_REMOVED;
      - matches a plate to its unit (target, mouseover, focus, group targets, arena,
        boss, or a name only one visible plate has) to know its GUID;
      - answers the unit API for the tokens: from the matched unit when there is one,
        otherwise from what the plate shows (name, level, health, reaction, threat);
      - relays unit events of matched units to the token, and makes events from the
        plate itself (health, threat, reaction) and from the combat log (casts, auras);
      - provides C_NamePlate.
]]

local addonName, ns = ...
local O, Real = ns.Shim, ns.Real
local _G = _G

local type, select, pairs, ipairs, next, tostring, tonumber, unpack, pcall, rawget, rawset =
      type, select, pairs, ipairs, next, tostring, tonumber, unpack, pcall, rawget, rawset
local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local tinsert, tremove, wipe = table.insert, table.remove, wipe
local strfind, strmatch, strsub, strlower, strupper, format = string.find, string.match, string.sub, string.lower, string.upper, string.format
local GetTime = GetTime
local WorldFrame = WorldFrame
local noop = ns.noop

local R = {}  -- real 3.3.5 unit functions
for _, k in ipairs({ "UnitExists", "UnitGUID", "UnitName", "GetUnitName", "UnitHealth", "UnitHealthMax", "UnitLevel", "UnitClass",
    "UnitClassification", "UnitIsPlayer", "UnitPlayerControlled", "UnitReaction", "UnitIsEnemy", "UnitIsFriend", "UnitCanAttack",
    "UnitCanAssist", "UnitIsUnit", "UnitIsDead", "UnitIsDeadOrGhost", "UnitAffectingCombat", "UnitThreatSituation",
    "UnitDetailedThreatSituation", "UnitPower", "UnitPowerMax", "UnitPowerType", "UnitIsTapped", "UnitIsTappedByPlayer",
    "UnitIsTappedByAllThreatList", "UnitSelectionColor", "UnitCreatureType", "UnitCreatureFamily", "UnitFactionGroup", "UnitRace",
    "UnitSex", "UnitIsVisible", "UnitIsConnected", "UnitInRange", "UnitIsPVP", "UnitIsPVPFreeForAll", "UnitIsCharmed", "UnitIsPossessed",
    "GetRaidTargetIndex", "UnitPVPName", "CheckInteractDistance", "IsSpellInRange", "UnitIsTrivial", "UnitIsCorpse", "UnitInParty",
    "UnitInRaid", "UnitIsAFK", "UnitIsGhost", "UnitIsFeignDeath", "UnitCanCooperate", "UnitOnTaxi", "UnitInVehicle",
    "UnitHasVehicleUI", "UnitIsPartyLeader", "IsItemInRange", "UnitStat", "UnitArmor", "UnitBuff", "UnitDebuff", "UnitAura",
    "UnitCastingInfo", "UnitChannelInfo", "UnitIsSameServer", "UnitIsInMyGuild", "UnitPlayerOrPetInRaid", "UnitPlayerOrPetInParty" }) do
    R[k] = _G[k]
end
ns.RealUnit = R

local NP = {}
ns.NamePlates = NP

local plates = {}          -- frame -> data
local byToken = {}         -- "nameplateN" -> frame
local byGUID = {}          -- guid -> frame (visible plates only)
local visible = {}         -- frame -> true
local plateCount = 0
NP.plates, NP.byToken, NP.byGUID, NP.visible = plates, byToken, byGUID, visible

---------------------------------------------------------------------------
-- reading the 3.3.5 plate
---------------------------------------------------------------------------
local BORDER_TEXTURE = "Interface\\Tooltips\\Nameplate-Border"

local function isPlate(f)
    if f:GetName() ~= nil or rawget(f, "__notPlate") then return false end
    if plates[f] then return true end
    local _, border = f:GetRegions()
    if border and border.GetObjectType and border:GetObjectType() == "Texture" and border:GetTexture() == BORDER_TEXTURE then
        return true
    end
    rawset(f, "__notPlate", true)
    return false
end

local function colorReaction(r, g, b)
    -- returns reaction (1..8 like UnitReaction), isPlayer, class
    if r > 0.9 and g < 0.1 and b < 0.1 then return 2, nil end              -- hostile
    if r > 0.9 and g > 0.9 and b < 0.1 then return 4, nil end              -- neutral
    if r < 0.1 and g > 0.9 and b < 0.1 then return 5, nil end              -- friendly npc
    if r < 0.1 and g < 0.1 and b > 0.9 then return 5, true end             -- friendly player
    if abs(r - 0.5) < 0.05 and abs(g - 0.5) < 0.05 and abs(b - 0.5) < 0.05 then return 2, nil, nil, true end  -- tapped
    for class, c in pairs(_G.RAID_CLASS_COLORS) do
        if abs(r - c.r) < 0.02 and abs(g - c.g) < 0.02 and abs(b - c.b) < 0.02 then return 2, true, class end
    end
    return 2, nil
end
NP.ColorReaction = colorReaction

-- what can change while the plate shows the same unit: reaction color, threat glow, raid mark
local function readDynamic(f, d)
    local r, g, b = d.hp:GetStatusBarColor()
    d.reaction, d.isPlayerColor, d.class, d.tapped = colorReaction(r or 1, g or 0, b or 0)
    d.raidIcon = nil
    if d.raid:IsShown() then
        local l, t = d.raid:GetTexCoord()
        if l and t then d.raidIcon = floor(l * 4 + 0.5) + floor(t * 4 + 0.5) * 4 + 1 end
    end
    if d.glow:IsShown() then
        local gr, gg, gb = d.glow:GetVertexColor()
        if gr > 0.9 and gg < 0.1 then d.threat = 3
        elseif gr > 0.9 and gg > 0.5 and gb < 0.1 then d.threat = 2
        elseif gr > 0.9 and gg > 0.9 then d.threat = 1
        else d.threat = 1 end
    else
        d.threat = nil
    end
end
local function readPlate(f, d)
    local hp = d.hp
    local r, g, b = hp:GetStatusBarColor()
    d.reaction, d.isPlayerColor, d.class, d.tapped = colorReaction(r or 1, g or 0, b or 0)
    d.name = d.nameText:GetText()
    local lvl = d.levelText:GetText()
    d.bossIcon = d.boss:IsShown() and true or false
    d.levelNumber = d.bossIcon and -1 or tonumber(lvl) or (lvl and strmatch(lvl, "^(%d+)") and tonumber(strmatch(lvl, "^(%d+)"))) or -1
    d.elite = d.eliteIcon:IsShown() and true or false
    d.levelPlus = lvl and strfind(lvl, "+", 1, true) and true or false
    local _, maxV = hp:GetMinMaxValues()
    d.healthMax = maxV or 1
    d.health = hp:GetValue() or 0
    d.raidIcon = nil
    if d.raid:IsShown() then
        local l, t = d.raid:GetTexCoord()
        if l and t then d.raidIcon = floor(l * 4 + 0.5) + floor(t * 4 + 0.5) * 4 + 1 end
    end
    -- threat glow
    if d.glow:IsShown() then
        local gr, gg, gb = d.glow:GetVertexColor()
        if gr > 0.9 and gg < 0.1 then d.threat = 3
        elseif gr > 0.9 and gg > 0.5 and gb < 0.1 then d.threat = 2
        elseif gr > 0.9 and gg > 0.9 then d.threat = 1
        else d.threat = 1 end
    else
        d.threat = nil
    end
end
NP.ReadPlate = readPlate

---------------------------------------------------------------------------
-- plate <-> unit matching
---------------------------------------------------------------------------
-- real unit tokens that can point to a plate's unit: always-present ones, then party and raid ones
-- (only as many as the group has)
local BASE_TOKENS = { "target", "focus", "mouseover", "targettarget", "focustarget", "pettarget", "boss1", "boss2", "boss3", "boss4",
    "arena1", "arena2", "arena3", "arena4", "arena5", "arenapet1", "arenapet2", "arenapet3", "arenapet4", "arenapet5", "pet" }
local PARTY_TOKENS = {}
for i = 1, 4 do PARTY_TOKENS[#PARTY_TOKENS + 1] = "party" .. i PARTY_TOKENS[#PARTY_TOKENS + 1] = "party" .. i .. "target" PARTY_TOKENS[#PARTY_TOKENS + 1] = "partypet" .. i end
local RAID_TARGET_TOKENS = {}
for i = 1, 40 do RAID_TARGET_TOKENS[i] = "raid" .. i .. "target" end
local RAID_TOKENS = {}
for i = 1, 40 do RAID_TOKENS[i] = "raid" .. i end

-- frames drawn so far and the time of the current frame (counted by the driver); per-frame answers are
-- kept for the frame they were read in
local frameNo, frameTime = 0, 0

-- calls f(token) for every token worth checking now; stops when f returns true
local function eachToken(f)
    for i = 1, #BASE_TOKENS do if f(BASE_TOKENS[i]) then return end end
    local nParty = GetNumPartyMembers()
    for i = 1, nParty * 3 do if f(PARTY_TOKENS[i]) then return end end
    local nRaid = GetNumRaidMembers()
    for i = 1, nRaid do if f(RAID_TARGET_TOKENS[i]) then return end end
    -- raid members themselves (their plates: class, guild, health from the unit)
    for i = 1, nRaid do if f(RAID_TOKENS[i]) then return end end
end

-- guid -> first real token showing that unit. Rebuilt when the tokens may point elsewhere (target, mouseover,
-- focus, group changes) and at least every 0.2 s; a hit is checked before it is used.
local tokenMap = {}
local tokenMapDirty, tokenMapTime = true, -1
local function addToken(tok)
    local g = R.UnitGUID(tok)
    if g and tokenMap[g] == nil then tokenMap[g] = tok end
end
local function rebuildTokenMap()
    wipe(tokenMap)
    eachToken(addToken)
    tokenMapDirty = false
    tokenMapTime = frameTime
end
-- a hit is checked on every use: a token can point to another unit before the event that says so has
-- reached this code (other handlers of the same event run first)
local function realTokenForGUID(guid)
    if not guid then return nil end
    if tokenMapDirty or frameTime - tokenMapTime > 0.2 then rebuildTokenMap() end
    local tok = tokenMap[guid]
    if tok and R.UnitGUID(tok) ~= guid then
        rebuildTokenMap()
        tok = tokenMap[guid]
    end
    return tok
end
NP.InvalidateTokens = function() tokenMapDirty = true end
NP.RealTokenForGUID = realTokenForGUID

-- sure: learned from the plate itself (target alpha, mouseover highlight). Otherwise the GUID came from
-- a unit with the same name (a raid member's target, the combat log): mobs of one name look alike and the
-- other one may be out of plate range, so such a GUID is checked against the plate's own health bar.
local function setGUID(f, d, guid, sure)
    if d.guid == guid then
        if guid and sure then d.guidSure = true end
        return
    end
    d.guidSure = guid and sure or nil
    d.guidMismatch, d.guidAgree, d.guidLookMismatch, d.lookPlateHealth, d.lookUnitHealth = nil, nil, nil, nil, nil
    d.hitAt, d.hitMiss = nil, nil
    if guid and NP.LearnNpc then NP.LearnNpc(guid, d.name) end
    if d.guid and byGUID[d.guid] == f then byGUID[d.guid] = nil end
    if guid then
        local other = byGUID[guid]
        if other and other ~= f and plates[other] then plates[other].guid = nil end
        byGUID[guid] = f
    end
    d.guid = guid
    d.guidTime = GetTime()
    if guid and visible[f] and NP.OnGUIDLearned then NP.OnGUIDLearned(f, d.token, guid) end
end

-- creatures and vehicles: their health is the same number on the plate and through a unit ID (players
-- outside the group report percentages through unit IDs, so they are not compared)
local strbyte = string.byte
local function isCreatureGUID(guid)
    local b3, b4, b5 = strbyte(guid, 3, 5)
    return (b3 == 70 or b3 == 102) and b4 == 49 and (b5 == 51 or b5 == 53)   -- "F13" / "F15"
end
-- creatures of each name seen lately (combat log, unit IDs): a name tells the unit of a plate only while one
-- unit of that name is about. Another one fighting out of plate range would otherwise get the plate.
local seenByName = {}   -- name -> { guid -> time last seen }
local dropGUID          -- defined with the GUID checks below
local function noteUnit(guid, name)
    if not name or not guid or not isCreatureGUID(guid) then return end
    local t = seenByName[name]
    if not t then t = {} seenByName[name] = t end
    local was = t[guid]
    t[guid] = frameTime
    if not was or frameTime - was >= 30 then
        -- another unit of this name is about now: a plate that took a GUID by its name alone may show this one
        for f in pairs(visible) do
            local d = plates[f]
            if d.name == name and d.guid and d.guid ~= guid and not d.guidSure then dropGUID(f, d) end
        end
    end
end
local function forgetUnit(guid, name)
    local t = name and seenByName[name]
    if t then t[guid] = nil end
end
local function otherUnitNamed(name, guid)
    local t = seenByName[name]
    if not t then return false end
    for g, at in pairs(t) do
        if g ~= guid and frameTime - at < 30 then return true end
    end
    return false
end
local function cleanSeenUnits()
    for name, t in pairs(seenByName) do
        for g, at in pairs(t) do if frameTime - at >= 30 then t[g] = nil end end
        if not next(t) then seenByName[name] = nil end
    end
end
-- each comparison checks itself on plates whose GUID comes from the plate itself (target, mouseover): one
-- this client does not agree on there (another number on the bar, a mark read differently) is left out for
-- the session instead of taking GUIDs from plates again and again
local checkOff = {}
local checkStats = { health = { 0, 0 }, max = { 0, 0 }, mark = { 0, 0 }, level = { 0, 0 }, hit = { 0, 0 } }
local function calibrate(kind, agree)
    local st = checkStats[kind]
    if agree then st[1] = st[1] + 1 else st[2] = st[2] + 1 end
    if st[2] >= 5 and st[2] * 4 > st[1] then checkOff[kind] = true end
end
NP.CheckStats, NP.CheckOff = checkStats, checkOff
-- the unit behind a token can be the plate's unit only if it looks the same as what the plate shows of its
-- own unit: maximum health, raid mark, level (and health, compared where both are read at the same moment)
local function looksLike(tok, d, calib)
    if not checkOff.max then
        local ok = R.UnitHealthMax(tok) == d.healthMax
        if calib then calibrate("max", ok) end
        if not ok then return false end
    end
    if not checkOff.mark then
        local ok = R.GetRaidTargetIndex(tok) == d.raidIcon
        if calib then calibrate("mark", ok) end
        if not ok then return false end
    end
    local plateLevel = d.levelNumber
    if not checkOff.level and plateLevel and plateLevel > 0 then
        local level = R.UnitLevel(tok)
        if level and level > 0 then
            local ok = level == plateLevel
            if calib then calibrate("level", ok) end
            if not ok then return false end
        end
    end
    return true
end
-- without the health comparison two units of one name are told apart by mark and level only: no match then
local function sameHealth(tok, d)
    return not checkOff.health and R.UnitHealth(tok) == d.health and looksLike(tok, d)
end
-- a GUID taken back from a plate is not given to it again for a while
local rejectedPlate, rejectedAt = {}, {}
local function isRejected(guid, f)
    return rejectedPlate[guid] == f and GetTime() - rejectedAt[guid] < 10
end
function dropGUID(f, d)
    local guid = d.guid
    if not guid then return end
    NP.LastDroppedGUID = guid
    rejectedPlate[guid], rejectedAt[guid] = f, GetTime()
    setGUID(f, d, nil)
    if visible[f] and NP.OnGUIDDropped then NP.OnGUIDDropped(f, d.token) end
end
-- the native bar changed: the unit of a GUID that is not sure must show the same health
local function checkGUIDHealth(f, d, health)
    local guid = d.guid
    if not guid or not isCreatureGUID(guid) then return end
    local tok = NP.RealTokenForGUID(guid)
    if not tok then return end
    local calib = d.guidSure
    local healthOk = true
    if not checkOff.health then
        healthOk = R.UnitHealth(tok) == health
        if calib then calibrate("health", healthOk) end
    end
    if healthOk and looksLike(tok, d, calib) then
        d.guidMismatch = nil
        d.guidAgree = (d.guidAgree or 0) + 1
        -- followed the unit through several changes: it is that unit
        if d.guidAgree >= 3 then d.guidSure = true end
    else
        d.guidMismatch = (d.guidMismatch or 0) + 1
        if d.guidMismatch >= 2 then dropGUID(f, d) end
    end
end
-- on the plate updates: a GUID that is not sure yet must keep looking like the plate's unit (a raid mark
-- or level the plate does not show belongs to another unit)
local function checkGUIDLooks(f, d)
    local guid = d.guid
    if not guid or not isCreatureGUID(guid) then return end
    -- the combat log hit this GUID: the plate's own bar must have moved around that time
    local hitAt = d.hitAt
    if hitAt and GetTime() - hitAt > 0.3 then
        d.hitAt = nil
        local changed = d.healthChangedAt
        local moved = changed and changed >= hitAt - 0.25
        if d.guidSure then calibrate("hit", moved and true or false) end
        if moved then
            d.hitMiss = nil
        elseif not checkOff.hit then
            d.hitMiss = (d.hitMiss or 0) + 1
            if d.hitMiss >= 2 then dropGUID(f, d) return end
        end
    end
    local tok = NP.RealTokenForGUID(guid)
    if not tok then return end
    -- health: compared only when neither value changed since the last update (one is read a frame after
    -- the other when they change)
    local plateHealth, unitHealth = d.health, R.UnitHealth(tok)
    local steady = not checkOff.health and d.lookPlateHealth == plateHealth and d.lookUnitHealth == unitHealth
    d.lookPlateHealth, d.lookUnitHealth = plateHealth, unitHealth
    if steady and d.guidSure then
        calibrate("health", plateHealth == unitHealth)
        if checkOff.health then steady = false end
    end
    if looksLike(tok, d, d.guidSure) and not (steady and plateHealth ~= unitHealth) then
        d.guidLookMismatch = nil
    else
        d.guidLookMismatch = (d.guidLookMismatch or 0) + 1
        if d.guidLookMismatch >= 2 then dropGUID(f, d) end
    end
end

-- the target's plate: full alpha while the others are faded
-- the client fades plates that are not the target (no CVar for it on 3.3.5); the alpha the addon
-- reads follows nameplateSelectedAlpha / nameplateNotSelectedAlpha like current clients
local nativeGetAlpha
local function nativeAlpha(f)
    nativeGetAlpha = nativeGetAlpha or getmetatable(f).__index.GetAlpha
    return nativeGetAlpha(f)
end
NP.NativeAlpha = nativeAlpha
local function cvarAlpha(name, fallback)
    local v = tonumber(O.GetCVar(name))
    if not v then return fallback end
    return v < 0 and 0 or v > 1 and 1 or v
end
local function emulatedAlpha(f)
    local a = nativeAlpha(f)
    if not R.UnitExists("target") then return a end
    -- a client without these settings: its own fading
    if not ns.CVarExists("nameplateNotSelectedAlpha") then return a end
    if a >= 0.99 then return cvarAlpha("nameplateSelectedAlpha", a) end
    -- -1 (Plater's setting) turns the non-target alpha off: plates keep the normal alpha
    local v = tonumber(O.GetCVar("nameplateNotSelectedAlpha"))
    if v and v < 0 then return cvarAlpha("nameplateMaxAlpha", 1) end
    return cvarAlpha("nameplateNotSelectedAlpha", a)
end

-- the alphas tell the target only once the client has faded the plates: not in the frame a plate is
-- shown (it keeps the alpha of its last use), and not until two frames after the target changed
local targetChangedFrame = -10
local function alphaSettled(d)
    if d.shownAt and d.shownAt >= GetTime() then return false end
    return frameNo >= targetChangedFrame + 2
end
local function isTargetPlate(f, d)
    if not R.UnitExists("target") then return false end
    if d.guid then return d.guid == R.UnitGUID("target") end
    if nativeAlpha(f) < 0.99 or not alphaSettled(d) then return false end
    return d.name == R.UnitName("target")
end
-- the plate under the mouse, worked out once per frame (every plate asks every frame for its highlight)
local mouseoverStamp, mouseoverPlate = -1, nil
local function currentMouseoverPlate()
    if mouseoverStamp ~= frameNo then
        mouseoverStamp = frameNo
        mouseoverPlate = nil
        if R.UnitExists("mouseover") then
            local mname = R.UnitName("mouseover")
            for f in pairs(visible) do
                local d = plates[f]
                if d.name == mname and d.highlight:IsShown() then mouseoverPlate = f break end
            end
        end
    end
    return mouseoverPlate
end
local function isMouseoverPlate(f, d)
    return currentMouseoverPlate() == f
end
-- GUIDs of target and mouseover, read once per frame
local guidStamp, targetGUIDNow, mouseoverGUIDNow = -1, nil, nil
-- target, mouseover or focus changed during the frame: read them again
local function forgetFrameUnits()
    mouseoverStamp = -1
    guidStamp = -1
end
local function frameGUID(token)
    if guidStamp ~= frameNo then
        guidStamp = frameNo
        targetGUIDNow = R.UnitGUID("target")
        mouseoverGUIDNow = R.UnitGUID("mouseover")
    end
    if token == "target" then return targetGUIDNow end
    return mouseoverGUIDNow
end

NP.targetChangedAt = 0
local nameCount = {}
local uniqueUnmatched = {}   -- name -> plate, for visible plates without a GUID whose name only they show
local function matchToken(tok)
    if tok == "target" or tok == "mouseover" then return end
    local name = R.UnitName(tok)
    local f = name and uniqueUnmatched[name]
    if f then
        local guid = R.UnitGUID(tok)
        if guid then noteUnit(guid, name) end
        if guid and not byGUID[guid] and not isRejected(guid, f) and not otherUnitNamed(name, guid)
            and (not isCreatureGUID(guid) or sameHealth(tok, plates[f])) then
            uniqueUnmatched[name] = nil
            setGUID(f, plates[f], guid, false)
        end
    end
end
local function matchPlates()
    wipe(nameCount)
    for f in pairs(visible) do
        local d = plates[f]
        if d.name then nameCount[d.name] = (nameCount[d.name] or 0) + 1 end
    end
    local targetGUID = R.UnitGUID("target")
    local mouseGUID = R.UnitGUID("mouseover")
    -- target: the one plate at full alpha with the target's name (the client fades the others).
    -- A plate that kept the GUID of another unit (the client reuses plates, and mobs of the same
    -- name look alike) is taken over once the alphas have settled after a target change.
    if targetGUID then
        local tname = R.UnitName("target")
        local current = byGUID[targetGUID]
        local settled = GetTime() - NP.targetChangedAt > 0.15
        if not current or (settled and visible[current] and nativeAlpha(current) < 0.99) then
            local found, count = nil, 0
            for f in pairs(visible) do
                local d = plates[f]
                if d.name == tname and nativeAlpha(f) >= 0.99 and alphaSettled(d) and (settled or not d.guid) then found = f count = count + 1 end
            end
            if count == 1 and found ~= current then
                local faded = 0
                for f in pairs(visible) do if plates[f].name == tname and nativeAlpha(f) < 0.99 then faded = faded + 1 end end
                if nameCount[tname] == 1 or faded == nameCount[tname] - 1 then setGUID(found, plates[found], targetGUID, true) end
            end
        end
    end
    -- mouseover: the highlighted plate
    if mouseGUID and not byGUID[mouseGUID] then
        local mname = R.UnitName("mouseover")
        for f in pairs(visible) do
            local d = plates[f]
            if d.highlight:IsShown() and d.name == mname and not d.guid then setGUID(f, d, mouseGUID, true) break end
        end
    end
    -- units known by token, with a name that only one visible plate has (and no GUID yet)
    local any = false
    wipe(uniqueUnmatched)
    for f in pairs(visible) do
        local d = plates[f]
        if not d.guid and d.name and nameCount[d.name] == 1 then uniqueUnmatched[d.name] = f any = true end
    end
    if any then eachToken(matchToken) end
end
NP.MatchPlates = matchPlates

---------------------------------------------------------------------------
-- tokens
---------------------------------------------------------------------------
local function plateForToken(unit)
    if type(unit) ~= "string" then return nil end
    local f = byToken[unit]
    if f then return f end
    if strsub(unit, 1, 9) == "nameplate" then
        local lower = strlower(unit)
        f = byToken[lower]
        if f then return f end
    end
    return nil
end
NP.PlateForToken = plateForToken

-- for a nameplate token: the real token of the same unit (or nil) and the plate data
local function resolve(unit)
    local f = byToken[unit]
    if not f then return nil end
    local d = plates[f]
    if not visible[f] then return nil, d, f end
    if d.guid then
        local tok = realTokenForGUID(d.guid)
        if tok then return tok, d, f end
    end
    return nil, d, f
end
NP.Resolve = resolve

-- "nameplate3target" style tokens
local function splitToken(unit)
    local base, rest = strmatch(unit, "^(nameplate%d+)(.+)$")
    if base and byToken[base] then return base, rest end
end

---------------------------------------------------------------------------
-- unit API for nameplate tokens
---------------------------------------------------------------------------
local function wrap(name, fromPlate)
    local real = O[name] or R[name]
    if not real then return end
    O[name] = function(unit, ...)
        if type(unit) == "string" and byToken[unit] then
            local tok, d, f = resolve(unit)
            if tok then return real(tok, ...) end
            if d and visible[f] then return fromPlate(d, f, ...) end
            return fromPlate(nil)
        end
        if type(unit) == "string" and strsub(unit, 1, 9) == "nameplate" then
            local base, rest = splitToken(unit)
            if base then
                local tok = resolve(base)
                if tok then return real(tok .. rest, ...) end
                return fromPlate(nil)
            end
        end
        return real(unit, ...)
    end
end

wrap("UnitExists", function(d) return d and 1 or nil end)
wrap("UnitGUID", function(d) return d and d.guid or nil end)
wrap("UnitName", function(d) if d then return d.name end end)
wrap("GetUnitName", function(d) if d then return d.name end end)
wrap("UnitHealth", function(d) return d and d.health or 0 end)
wrap("UnitHealthMax", function(d) return d and d.healthMax or 0 end)
wrap("UnitLevel", function(d) return d and d.levelNumber or 0 end)
wrap("UnitClassification", function(d)
    if not d then return "normal" end
    if d.bossIcon and d.elite then return "worldboss" end
    if d.elite then return "elite" end
    return "normal"
end)
wrap("UnitIsPlayer", function(d) return d and d.isPlayerColor and 1 or nil end)
wrap("UnitPlayerControlled", function(d) return d and d.isPlayerColor and 1 or nil end)
wrap("UnitReaction", function(d) return d and d.reaction or nil end)
wrap("UnitIsEnemy", function(d) return d and d.reaction <= 2 and 1 or nil end)
wrap("UnitIsFriend", function(d) return d and d.reaction >= 5 and 1 or nil end)
wrap("UnitCanAttack", function(d) return d and d.reaction <= 4 and 1 or nil end)
wrap("UnitCanAssist", function(d) return d and d.reaction >= 5 and 1 or nil end)
wrap("UnitCanCooperate", function(d) return d and d.reaction >= 5 and d.isPlayerColor and 1 or nil end)
wrap("UnitIsDead", function(d) return d and d.health <= 0 and 1 or nil end)
wrap("UnitIsDeadOrGhost", function(d) return d and d.health <= 0 and 1 or nil end)
wrap("UnitIsCorpse", function() return nil end)
wrap("UnitIsGhost", function() return nil end)
wrap("UnitIsFeignDeath", function() return nil end)
wrap("UnitAffectingCombat", function(d) return d and (d.threat or d.inCombat) and 1 or nil end)
wrap("UnitIsTapped", function(d) return d and d.tapped and 1 or nil end)
wrap("UnitIsTappedByPlayer", function(d) return nil end)
wrap("UnitIsTappedByAllThreatList", function() return nil end)
wrap("UnitIsTrivial", function() return nil end)
wrap("UnitIsVisible", function(d) return d and 1 or nil end)
wrap("UnitIsConnected", function(d) return d and 1 or nil end)
wrap("UnitInRange", function(d) return nil end)
wrap("UnitIsPVP", function(d) return d and d.isPlayerColor and 1 or nil end)
wrap("UnitIsPVPFreeForAll", function() return nil end)
wrap("UnitIsCharmed", function() return nil end)
wrap("UnitIsPossessed", function() return nil end)
wrap("UnitIsAFK", function() return nil end)
wrap("UnitOnTaxi", function() return nil end)
wrap("UnitInVehicle", function() return nil end)
wrap("UnitHasVehicleUI", function() return nil end)
wrap("UnitInParty", function() return nil end)
wrap("UnitInRaid", function() return nil end)
wrap("UnitIsPartyLeader", function() return nil end)
wrap("UnitIsSameServer", function(d) return d and 1 or nil end)
wrap("UnitIsInMyGuild", function() return nil end)
wrap("UnitPlayerOrPetInRaid", function() return nil end)
wrap("UnitPlayerOrPetInParty", function() return nil end)
wrap("UnitPVPName", function(d) if d then return d.name end end)
wrap("UnitPower", function(d) return 0 end)
wrap("UnitPowerMax", function(d) return 0 end)
wrap("UnitPowerType", function(d) return 0, "MANA" end)
wrap("UnitCreatureType", function(d) return nil end)
wrap("UnitCreatureFamily", function(d) return nil end)
wrap("UnitRace", function(d) return nil end)
wrap("UnitSex", function(d) return 1 end)
wrap("UnitFactionGroup", function(d) return nil end)
wrap("UnitStat", function() return 0, 0, 0, 0 end)
wrap("UnitArmor", function() return 0, 0, 0, 0, 0 end)
wrap("GetRaidTargetIndex", function(d) return d and d.raidIcon or nil end)
wrap("CheckInteractDistance", function() return nil end)
wrap("IsItemInRange", function() return nil end)
wrap("UnitSelectionColor", function(d)
    if not d then return 0, 0, 0, 1 end
    local r, g, b = d.hp:GetStatusBarColor()
    return r, g, b, 1
end)
wrap("UnitClass", function(d)
    if d and d.class then
        local name = _G.LOCALIZED_CLASS_NAMES_MALE and _G.LOCALIZED_CLASS_NAMES_MALE[d.class] or d.class
        return name, d.class, ns.ClassIDs[d.class]
    end
    if d then return nil end
end)
wrap("UnitThreatSituation", function(d, f, mob)
    -- UnitThreatSituation("player", "nameplateN") is handled below
    return nil
end)
wrap("UnitDetailedThreatSituation", function() return nil end)

-- relations between two units, with a plate token on either side (UnitReaction("player", "nameplate3"))
local function wrapPair(name, fromPlate)
    local real = R[name]
    if not real then return end
    local function argOf(u)
        if type(u) ~= "string" then return u, nil end
        if byToken[u] then
            local tok, d, f = resolve(u)
            if tok then return tok, nil end
            return nil, (d and visible[f]) and d or false
        end
        return u, nil
    end
    O[name] = function(a, b, ...)
        local ta, da = argOf(a)
        local tb, db = argOf(b)
        if ta and tb then return real(ta, tb, ...) end
        -- one side is a plate without a token: answered from the plate when the other side is the player
        local d, other = da, tb
        if not ta then d, other = da, tb else d, other = db, ta end
        if not d then return nil end
        if other and (other == "player" or R.UnitIsUnit(other, "player")) then return fromPlate(d) end
        return nil
    end
end
wrapPair("UnitReaction", function(d) return d.reaction end)
wrapPair("UnitIsEnemy", function(d) return d.reaction <= 2 and 1 or nil end)
wrapPair("UnitIsFriend", function(d) return d.reaction >= 5 and 1 or nil end)
wrapPair("UnitCanAttack", function(d) return d.reaction <= 4 and 1 or nil end)
wrapPair("UnitCanAssist", function(d) return d.reaction >= 5 and 1 or nil end)
wrapPair("UnitCanCooperate", function(d) return d.reaction >= 5 and d.isPlayerColor and 1 or nil end)

-- UnitIsUnit with plate tokens on either side
O.UnitIsUnit = function(a, b)
    local fa, fb = byToken[a], byToken[b]
    if not fa and not fb then return R.UnitIsUnit(a, b) end
    if fa and fb then return fa == fb and 1 or nil end
    local f, other = fa or fb, fa and b or a
    if not visible[f] then return nil end
    local d = plates[f]
    if d.guid then
        local og
        if other == "target" or other == "mouseover" then og = frameGUID(other) else og = R.UnitGUID(other) end
        return og ~= nil and og == d.guid and 1 or nil
    end
    local otherLower = other
    if type(other) == "string" and other ~= "target" and other ~= "mouseover" and other ~= "player" then otherLower = strlower(other) end
    if otherLower == "target" then return isTargetPlate(f, d) and 1 or nil end
    if otherLower == "mouseover" then return isMouseoverPlate(f, d) and 1 or nil end
    if otherLower == "player" then return nil end
    -- other tokens: same name and only one plate with that name
    local name = R.UnitName(other)
    if name and name == d.name and nameCount[name] == 1 then return 1 end
    return nil
end

-- threat of "player" (or a group member) on a plate token
local realThreat, realDetailed = R.UnitThreatSituation, R.UnitDetailedThreatSituation
O.UnitThreatSituation = function(unit, mob)
    if mob and byToken[mob] then
        local tok, d, f = resolve(mob)
        if tok then return realThreat(unit, tok) end
        if d and visible[f] and (unit == "player") then return d.threat end
        return nil
    end
    if byToken[unit] then
        local tok = resolve(unit)
        if tok then return realThreat(tok, mob) end
        return nil
    end
    return realThreat(unit, mob)
end
O.UnitDetailedThreatSituation = function(unit, mob)
    if mob and byToken[mob] then
        local tok, d, f = resolve(mob)
        if tok then return realDetailed(unit, tok) end
        if d and visible[f] and unit == "player" and d.threat then
            local status = d.threat
            return status >= 2, status, status >= 2 and 100 or 50, status >= 2 and 100 or 50, 0
        end
        return nil
    end
    if byToken[unit] then
        local tok = resolve(unit)
        if tok then return realDetailed(tok, mob) end
        return nil
    end
    return realDetailed(unit, mob)
end

-- range on nameplate tokens; spell ids are turned into names (3.3.5 reads a number as a spellbook slot)
O.IsSpellInRange = function(spell, bookOrUnit, unit)
    if unit == nil then
        unit = bookOrUnit
        if type(spell) == "number" then spell = Real.GetSpellInfo(spell) if not spell then return nil end end
        if type(unit) == "string" and byToken[unit] then
            local tok = resolve(unit)
            if tok then return R.IsSpellInRange(spell, tok) end
            return nil
        end
        return R.IsSpellInRange(spell, unit)
    end
    if type(unit) == "string" and byToken[unit] then
        local tok = resolve(unit)
        if tok then return R.IsSpellInRange(spell, bookOrUnit, tok) end
        return nil
    end
    return R.IsSpellInRange(spell, bookOrUnit, unit)
end

-- range checks (Plater's transparency by range): read through the unit id of the plate's unit when it has
-- one; a plate without one keeps the range last read for its unit (in range until one was read)
local lastRange, lastRangeAt = {}, {}
_G.PlaterCompat.Range = function(unit, guid, checker)
    if type(unit) == "string" and byToken[unit] and not resolve(unit) then
        local v = guid and lastRange[guid]
        if v == nil then return true end
        return v
    end
    local ok, r = pcall(checker, unit)
    r = ok and r and true or false
    if guid and guid ~= "" then lastRange[guid] = r lastRangeAt[guid] = GetTime() end
    return r
end
NP.CleanRanges = function()
    local now = GetTime()
    for g, at in pairs(lastRangeAt) do
        if now - at > 60 and not byGUID[g] then lastRange[g] = nil lastRangeAt[g] = nil end
    end
end

-- names: GetUnitName(unit, showServer)
O.GetUnitName = function(unit, showServer)
    if type(unit) == "string" and byToken[unit] then
        local tok, d, f = resolve(unit)
        if tok then return R.GetUnitName(tok, showServer) end
        if d and visible[f] then return d.name end
        return nil
    end
    return R.GetUnitName(unit, showServer)
end

---------------------------------------------------------------------------
-- casts on plates: real info when matched, else from the combat log
---------------------------------------------------------------------------
local casts = {}           -- key (guid or "name:<name>") -> cast
NP.casts = casts

local function castKey(d)
    if d.guid then return d.guid end
    if d.name and nameCount[d.name] == 1 then return "name:" .. d.name end
end

ns.UnitCastingInfo = function(unit)
    local f = byToken[unit]
    if f then
        local tok, d = resolve(unit)
        if tok then return R.UnitCastingInfo(tok) end
        if not (d and visible[f]) then return nil end
        local key = castKey(d)
        local c = key and casts[key]
        if c and not c.channel and GetTime() * 1000 < c.endTime then
            return c.name, "", c.name, c.icon, c.startTime, c.endTime, nil, c.castID, c.notInterruptible
        end
        return nil
    end
    return R.UnitCastingInfo(unit)
end
ns.UnitChannelInfo = function(unit)
    local f = byToken[unit]
    if f then
        local tok, d = resolve(unit)
        if tok then return R.UnitChannelInfo(tok) end
        if not (d and visible[f]) then return nil end
        local key = castKey(d)
        local c = key and casts[key]
        if c and c.channel and GetTime() * 1000 < c.endTime then
            return c.name, "", c.name, c.icon, c.startTime, c.endTime, nil, c.notInterruptible
        end
        return nil
    end
    return R.UnitChannelInfo(unit)
end
ns.CastSpellID = function(unit, name)
    local f = byToken[unit]
    if f then
        local d = plates[f]
        local key = d and castKey(d)
        local c = key and casts[key]
        if c and c.name == name then return c.spellId end
    end
    return ns.SpellNameToID[name]
end

---------------------------------------------------------------------------
-- auras on plates: real when matched, else the last known list
---------------------------------------------------------------------------
local auraCache = {}       -- guid -> { list of aura records }
local auraRecordPool = {}  -- records of removed auras, used again
local auraDurations = {}   -- spellId -> duration seen on a real unit
-- keeps the durations between sessions in a saved table
function NP.SetAuraDurationStore(store)
    for k, v in pairs(auraDurations) do store[k] = v end
    auraDurations = store
end
NP.auraCache = auraCache

local AURA_FILTERS = { "HELPFUL", "HARMFUL" }
-- records of a list are used again (aura lists are read again on every aura change of a unit with a token)
local function releaseRecords(list)
    for i = #list, 1, -1 do
        local old = list[i]
        list[i] = nil
        if #auraRecordPool < 200 then wipe(old) auraRecordPool[#auraRecordPool + 1] = old end
    end
end
local function scanAuras(token, guid)
    local list = auraCache[guid] or {}
    releaseRecords(list)
    wipe(list)
    list.touched = frameTime
    for _, filter in ipairs(AURA_FILTERS) do
        local i = 1
        while true do
            local name, rank, icon, count, debuffType, duration, expirationTime, caster, isStealable, consolidate, spellId = R.UnitAura(token, i, filter)
            if not name then break end
            if spellId and duration and duration > 0 then auraDurations[spellId] = duration end
            local a = tremove(auraRecordPool) or {}
            a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[9], a[10], a[11] = name, rank, icon, count, debuffType, duration, expirationTime,
                isStealable, consolidate, spellId
            a[8] = caster and (R.UnitIsUnit(caster, "player") and "player" or R.UnitIsUnit(caster, "pet") and "pet") or nil
            a.harmful = filter == "HARMFUL"
            a.sourceGUID = caster and R.UnitGUID(caster) or nil
            list[#list + 1] = a
            i = i + 1
        end
    end
    auraCache[guid] = list
    return list
end
NP.ScanAuras = scanAuras

local function cachedAura(d, index, filter)
    local guid = d.guid
    local list = guid and auraCache[guid]
    if not list then return nil end
    filter = filter or "HELPFUL"
    local harmful = strfind(filter, "HARMFUL") and true or false
    local mine = strfind(filter, "PLAYER") and true or false
    local now = GetTime()
    local n = 0
    for _, a in ipairs(list) do
        if a.harmful == harmful and (not mine or a[8] == "player" or a[8] == "pet") and (a[7] == 0 or a[7] > now) then
            if type(index) == "string" then
                if a[1] == index then return unpack(a, 1, 11) end
            else
                n = n + 1
                if n == index then return unpack(a, 1, 11) end
            end
        end
    end
end

local function plateAura(kind)
    return function(unit, index, filter)
        local f = byToken[unit]
        if f then
            local tok, d = resolve(unit)
            if tok then return R[kind](tok, index, filter) end
            if not (d and visible[f]) then return nil end
            if kind == "UnitBuff" then filter = "HELPFUL" .. (filter and (" " .. filter) or "")
            elseif kind == "UnitDebuff" then filter = "HARMFUL" .. (filter and (" " .. filter) or "") end
            return cachedAura(d, index, filter)
        end
        return R[kind](unit, index, filter)
    end
end
ns.UnitAura = plateAura("UnitAura")
ns.UnitBuff = plateAura("UnitBuff")
ns.UnitDebuff = plateAura("UnitDebuff")

---------------------------------------------------------------------------
-- events
---------------------------------------------------------------------------
-- debug trace (PlaterCompat.Trace): counts plate events and visibility changes for a few seconds
local trace
local fire = function(event, ...)
    if trace and (event == "NAME_PLATE_UNIT_ADDED" or event == "NAME_PLATE_UNIT_REMOVED") then
        local tok = ...
        local t = trace.events[tok] or {}
        trace.events[tok] = t
        t[event] = (t[event] or 0) + 1
    end
    return ns.FireEvent(event, ...)
end

local function tokenOfGUID(guid)
    local f = guid and byGUID[guid]
    if f and visible[f] then return plates[f].token end
end
NP.TokenOfGUID = tokenOfGUID

local function plateEvent(event, f, ...)
    fire(event, plates[f].token, ...)
end

-- native plate scripts
local function onHealthChanged(hp)
    local f = rawget(hp, "__plate")
    if f and visible[f] then
        local d = plates[f]
        local health = hp:GetValue() or 0
        if health ~= d.health then d.healthChangedAt = GetTime() end
        d.health = health
        -- also for GUIDs learned from the plate itself: the client may give a shown plate to another unit
        -- of the same name, which the name does not tell
        if d.guid then checkGUIDHealth(f, d, health) end
        plateEvent("UNIT_HEALTH", f)
    end
end
local function onHealthMinMax(hp)
    local f = rawget(hp, "__plate")
    if f and visible[f] then
        local d = plates[f]
        local _, m = hp:GetMinMaxValues()
        d.healthMax = m or 1
        plateEvent("UNIT_MAXHEALTH", f)
    end
end

-- pseudo Blizzard unit frame (plateFrame.UnitFrame): hiding it hides the 3.3.5 plate art
-- alpha alone does not keep the client's name and level text hidden: font strings are also
-- narrowed to nothing and textures get an empty tex coord. The raid icon keeps its tex coords,
-- which tell the raid mark apart.
local ZERO_WIDTH = 0.001
-- the client's bars also lose their bar texture (their values and colors are still read)
local function barTexture(bar)
    local t = bar.GetStatusBarTexture and bar:GetStatusBarTexture()
    local path = t and t.GetTexture and t:GetTexture()
    if path ~= "" then return path end
end
local function setArtShown(d, shown)
    local a = shown and 1 or 0
    if d.artShown == shown then return end
    d.artShown = shown
    d.hp:SetAlpha(a)
    d.cb:SetAlpha(a)
    for _, r in ipairs(d.regions) do r:SetAlpha(a) end
    local saved = d.savedArt
    if not shown then
        if not saved then
            saved = { nameW = d.nameText:GetWidth(), levelW = d.levelText:GetWidth(), coords = {},
                hpTex = barTexture(d.hp), cbTex = barTexture(d.cb) }
            d.savedArt = saved
        end
        d.hp:SetStatusBarTexture("")
        d.cb:SetStatusBarTexture("")
        d.nameText:SetWidth(ZERO_WIDTH)
        d.levelText:SetWidth(ZERO_WIDTH)
        for _, r in ipairs(d.regions) do
            if r ~= d.raid and r.SetTexCoord and r.GetObjectType and r:GetObjectType() == "Texture" then
                if not saved.coords[r] then saved.coords[r] = { r:GetTexCoord() } end
                r:SetTexCoord(0, 0, 0, 0)
            end
        end
    elseif saved then
        if saved.hpTex then d.hp:SetStatusBarTexture(saved.hpTex) end
        if saved.cbTex then d.cb:SetStatusBarTexture(saved.cbTex) end
        d.nameText:SetWidth(saved.nameW and saved.nameW > ZERO_WIDTH and saved.nameW or 0)
        d.levelText:SetWidth(saved.levelW and saved.levelW > ZERO_WIDTH and saved.levelW or 0)
        for r, c in pairs(saved.coords) do
            if #c >= 8 then r:SetTexCoord(unpack(c, 1, 8)) else r:SetTexCoord(0, 1, 0, 1) end
        end
        d.savedArt = nil
    end
end
NP.SetArtShown = setArtShown
-- the client may show its art again when it reuses a plate: hide it again while Plater shows its own
local function keepArtHidden(d)
    if d.artShown ~= false then return end
    if d.hp:GetAlpha() > 0 or d.nameText:GetAlpha() > 0 or d.levelText:GetAlpha() > 0 or barTexture(d.hp) then
        d.artShown = true
        setArtShown(d, false)
    end
end
NP.KeepArtHidden = keepArtHidden

local function makeUnitFrame(f, d)
    local uf = Real.CreateFrame("Frame", nil, f)
    uf:SetAllPoints(f)
    uf:EnableMouse(false)
    uf.healthBar = d.hp
    uf.HealthBar = d.hp
    uf.castBar = d.cb
    uf.CastBar = d.cb
    uf.name = d.nameText
    uf.LevelFrame = { levelText = d.levelText }
    uf.RaidTargetFrame = { RaidTargetIcon = d.raid }
    uf.selectionHighlight = d.highlight
    uf.aggroHighlight = d.glow
    uf.BuffFrame = Real.CreateFrame("Frame", nil, uf)
    uf.BuffFrame:Hide()
    uf.IsPlaterPseudoFrame = true
    uf:SetScript("OnShow", function() setArtShown(d, true) end)
    uf:SetScript("OnHide", function() setArtShown(d, false) end)
    d.artShown = true
    return uf
end

local function setupPlate(f)
    plateCount = plateCount + 1
    local token = "nameplate" .. plateCount
    local hp, cb = f:GetChildren()
    local glow, border, cbBorder, cbShield, cbIcon, highlight, nameText, levelText, boss, raid, elite = f:GetRegions()
    -- the two cast bar frame textures are told apart by file, not by order
    local tb = cbBorder and cbBorder.GetTexture and cbBorder:GetTexture()
    if type(tb) == "string" and strfind(strlower(tb), "shield", 1, true) then cbBorder, cbShield = cbShield, cbBorder end
    local d = {
        token = token, index = plateCount, hp = hp, cb = cb, glow = glow, border = border, cbBorder = cbBorder, cbShield = cbShield,
        cbIcon = cbIcon, highlight = highlight, nameText = nameText, levelText = levelText, boss = boss, raid = raid, eliteIcon = elite,
        regions = { glow, border, cbBorder, cbShield, cbIcon, highlight, nameText, levelText, boss, raid, elite },
    }
    plates[f] = d
    byToken[token] = f
    rawset(hp, "__plate", f)
    rawset(cb, "__plate", f)
    -- modern code builds frame names from the plate's name
    local plateName = "NamePlate" .. plateCount
    f.GetName = function() return plateName end
    nativeAlpha(f)
    f.GetAlpha = emulatedAlpha
    f.namePlateUnitToken = token
    f.UnitFrame = makeUnitFrame(f, d)
    f.UnitFrame.unit = token
    f.UnitFrame.displayedUnit = token
    f.UnitFrame.namePlateUnitToken = token
    f.unitToken = token
    hp:HookScript("OnValueChanged", onHealthChanged)
    hp:HookScript("OnMinMaxChanged", onHealthMinMax)
    f:HookScript("OnShow", NP.OnPlateShow)
    f:HookScript("OnHide", NP.OnPlateHide)
    return d
end

-- name font of the plates shown as the client draws them
local function applyNativeFont(d)
    local font = ns.NativePlateFont
    if not font then return end
    local path, size, flags = font:GetFont()
    if path then d.nameText:SetFont(path, size, flags) end
end
ns.OnNativePlateFontChanged = function()
    for f in pairs(visible) do applyNativeFont(plates[f]) end
end

-- the client places its plate frames, and its own health bar inside them, above the unit; a
-- resized plate frame ends up lower or higher than that, so the plate frames keep the client's size
-- (it is also the click area) and Plater's frame follows the client's health bar. The sizes set
-- through C_NamePlate are kept for the getters; friendly click-through turns the mouse off on the
-- plate (out of combat only: the plates are protected in combat).
local plateSize = {}          -- enemy / friendly -> { width, height }
local friendlyClickThrough = false
local sizeQueue = {}
local updateAnchor
local function applyPlateSize(f, d)
    -- the client's own frame (mouse, size, level) is left alone: in 3.3.5 the client does the
    -- clicks on plates itself, and a mouse-enabled plate frame takes the click away from it
    if updateAnchor then updateAnchor(f, d) end
end
-- Plater anchors its unit frame to the plate frame (its size is the click space on current
-- clients). The 3.3.5 client centers its plate frame on the unit's nameplate point (its name text
-- sits there and its health bar below it, over the unit), while current clients put the bottom of
-- the plate there. Plater's frame gets a frame of the click space size with its bottom on the
-- centre of the client's plate, as on current clients.
local function anchorSize(d)
    local friendly = d.reaction and d.reaction >= 5
    local s = friendly and plateSize.friendly or plateSize.enemy
    if s then return s[1], s[2] end
    return 110, 45
end
function updateAnchor(f, d)
    local a = d.anchor
    if not a then return end
    local w, h = anchorSize(d)
    if d.anchorW ~= w or d.anchorH ~= h then
        -- our own frame: no combat restriction
        d.anchorW, d.anchorH = w, h
        a:SetWidth(w > 0.01 and w or 0.01)
        a:SetHeight(h > 0.01 and h or 0.01)
    end
end
local function followNativeBar(f, d)
    local uf = rawget(f, "unitFrame")
    if not uf or rawget(uf, "__compatAnchored") then return end
    rawset(uf, "__compatAnchored", true)
    local a = Real.CreateFrame("Frame", nil, f)
    a:EnableMouse(false)
    d.anchor = a
    updateAnchor(f, d)
    a:SetPoint("BOTTOM", f, "CENTER", 0, 0)
    local setPoint, setAllPoints = uf.SetPoint, uf.SetAllPoints
    rawset(uf, "SetPoint", function(self, point, rel, relPoint, x, y, ...)
        if rel == f then rel = a end
        return setPoint(self, point, rel, relPoint, x, y, ...)
    end)
    rawset(uf, "SetAllPoints", function(self, rel, ...)
        if rel == f then rel = a end
        return setAllPoints(self, rel, ...)
    end)
    -- points already set on the plate
    local n = uf.GetNumPoints and uf:GetNumPoints() or 0
    local pts, moved = {}, false
    for i = 1, n do
        pts[i] = { uf:GetPoint(i) }
        if pts[i][2] == f then moved = true end
    end
    if moved then
        uf:ClearAllPoints()
        for i = 1, n do local pt = pts[i] uf:SetPoint(pt[1], pt[2], pt[3], pt[4], pt[5]) end
    end
end
NP.FollowNativeBar = followNativeBar
local function applyAllSizes()
    for f, d in pairs(plates) do applyPlateSize(f, d) end
end
local function setPlateSize(kind, w, h)
    w, h = tonumber(w), tonumber(h)
    if not w or not h or w <= 0 or h <= 0 then return end
    plateSize[kind] = { w, h }
    applyAllSizes()
end
NP.ApplySizeQueue = function()
    for f in pairs(sizeQueue) do applyPlateSize(f, plates[f]) end
end

-- a plate was shown (or shows another unit): its levels are given on the next frame, not 0.1 s later,
-- so it is not drawn over the target meanwhile
local depthDirty
function NP.OnPlateShow(f)
    local d = plates[f]
    if not d or visible[f] then return end
    applyNativeFont(d)
    readPlate(f, d)
    -- Plater may build its unit frame after NAME_PLATE_CREATED
    followNativeBar(f, d)
    applyPlateSize(f, d)
    visible[f] = true
    d.shownAt = GetTime()
    d.inCombat = nil
    d.castID, d.channelID, d.castName = nil, nil, nil
    setGUID(f, d, nil)
    matchPlates()
    fire("NAME_PLATE_UNIT_ADDED", d.token)
    followNativeBar(f, d)
    -- the client may fill the plate after showing it: check again on the next frame
    d.recheck = 2
    depthDirty = true
end

function NP.OnPlateHide(f)
    local d = plates[f]
    if not d or not visible[f] then return end
    fire("NAME_PLATE_UNIT_REMOVED", d.token)
    visible[f] = nil
    setGUID(f, d, nil)
    d.lastName = nil
end

---------------------------------------------------------------------------
-- scanning WorldFrame and per-frame updates
---------------------------------------------------------------------------
local knownChildren = 0
local driver = Real.CreateFrame("Frame")
NP.Driver = driver

local function scanChildren()
    local n = WorldFrame:GetNumChildren()
    if n == knownChildren then return end
    local children = { WorldFrame:GetChildren() }
    for i = knownChildren + 1, n do
        local f = children[i]
        if f and isPlate(f) and not plates[f] then
            local d = setupPlate(f)
            fire("NAME_PLATE_CREATED", f)
            followNativeBar(f, d)
            if f:IsShown() then
                NP.OnPlateShow(f)
            else
                -- the client already hid it again (it was shown and hidden before this frame): Plater's frame,
                -- created shown, is hidden until the plate shows a unit
                local uf = rawget(f, "unitFrame")
                if uf then uf:Hide() end
            end
        end
    end
    knownChildren = n
end
NP.ScanChildren = scanChildren

-- Plater reads the raid mark on plate add and on RAID_TARGET_UPDATE only; the client fills the
-- plate's mark region a frame later, so a change seen here is passed on
local function refreshRaidMarker(f)
    local P = _G.Plater
    local uf = f and f.unitFrame
    if P and P.UpdatePlateRaidMarker and uf and uf.PlaterOnScreen then pcall(P.UpdatePlateRaidMarker, f) end
end

-- a plate changes when the client reassigns it: watch name, reaction and threat
local function updatePlate(f, d)
    local oldName, oldReaction, oldThreat, oldRaid = d.name, d.reaction, d.threat, d.raidIcon
    -- the whole plate is read when it may show another unit (just shown, or its name changed);
    -- otherwise only what changes while it shows the same unit (health comes from the bar's scripts)
    if d.recheck or d.nameText:GetText() ~= oldName then
        readPlate(f, d)
    else
        readDynamic(f, d)
    end
    keepArtHidden(d)
    if d.name ~= oldName and oldName ~= nil then
        -- another unit now uses this plate
        fire("NAME_PLATE_UNIT_REMOVED", d.token)
        setGUID(f, d, nil)
        d.castID, d.channelID, d.castName = nil, nil, nil
        fire("NAME_PLATE_UNIT_ADDED", d.token)
        depthDirty = true
        return
    end
    if d.reaction ~= oldReaction then applyPlateSize(f, d) plateEvent("UNIT_FACTION", f) end
    if d.threat ~= oldThreat then
        if d.threat then d.inCombat = true end
        plateEvent("UNIT_THREAT_SITUATION_UPDATE", f)
        plateEvent("UNIT_THREAT_LIST_UPDATE", f)
    end
    if d.raidIcon ~= oldRaid then refreshRaidMarker(f) end
    if d.guid then checkGUIDLooks(f, d) end
    if d.recheck then
        d.recheck = d.recheck - 1
        if d.recheck <= 0 then d.recheck = nil plateEvent("UNIT_NAME_UPDATE", f) end
    end
end

-- overlapping plates: the unit nearer the camera is drawn (and clicked) in front. 3.3.5 gives no
-- distance for a plate; a plate lower on screen belongs to a nearer unit.
-- 3.3.5 keeps frame levels in a signed byte (above 127 they wrap), so the parts of each plate get
-- a few levels next to each other instead of Plater's large offsets; the target gets the top ones.
local depthOrder = {}
local MAX_LEVEL = 126
-- levels of one plate: 0-1 body, 1 power bar, 2-3 cast bar, 4 aura frames, 5 icons, 6 their cooldown, stack count
-- and border, 7 timer text and raid mark (each part keeps the order its frames have on a current client)
local PLATE_SPAN = 8
local function byDepth(a, b)
    -- a plate showing a cast bar goes over the others so the cast stays readable
    local ca, cb = plates[a].depthCasting, plates[b].depthCasting
    if ca ~= cb then return cb end
    local ya, yb = plates[a].depthY, plates[b].depthY
    if ya ~= yb then return ya > yb end
    return plates[a].index < plates[b].index
end
-- the client's own SetFrameLevel (levels here are already in range); a level already set is not set again
local realSetLevel, realGetLevel
local function setLevel(f, level)
    if not f or not f.SetFrameLevel then return end
    if not realSetLevel then
        local m = getmetatable(f).__index
        realSetLevel, realGetLevel = m.SetFrameLevel, m.GetFrameLevel
    end
    if realGetLevel(f) ~= level then realSetLevel(f, level) end
end
-- child frames keep the level they were created with: move the whole tree inside the plate's span.
-- Each plate gets a plan: every frame of its tree once, with its level above the plate's base (body,
-- power bar, cast bar, auras, raid mark). The plan is made again when one of the parts gets new
-- children (aura icons are created while playing).
local PARTS = { "healthBar", "powerBar", "castBar", "BuffFrame", "BuffFrame2", "ExtraIconFrame", "PlaterRaidTargetFrame" }
local planCache = setmetatable({}, { __mode = "k" })
local function addTree(plan, f, offset, depth, cap)
    if not f or not f.SetFrameLevel then return end
    local o = offset + depth
    -- aura timer texts: over the cooldown spiral next to them
    if rawget(f, "__compatTopLevel") then o = cap end
    plan[f] = o < cap and o or cap
    local n = f:GetNumChildren()
    if n > 0 then
        local kids = { f:GetChildren() }
        for i = 1, #kids do addTree(plan, kids[i], offset, depth + 1, cap) end
    end
end
local function signature(uf)
    local sig = uf:GetNumChildren()
    for i = 1, #PARTS do
        local p = uf[PARTS[i]]
        if p and p.GetNumChildren then sig = sig * 31 + p:GetNumChildren() end
    end
    return sig
end
local function planOf(uf)
    local sig = signature(uf)
    local c = planCache[uf]
    if c and c.sig == sig then return c end
    local plan = {}
    local top = PLATE_SPAN - 1
    addTree(plan, uf, 0, 0, 1)
    addTree(plan, uf.healthBar, 0, 0, 1)
    addTree(plan, uf.powerBar, 1, 0, 1)
    addTree(plan, uf.castBar, 2, 0, 3)
    addTree(plan, uf.BuffFrame, 4, 0, top)
    addTree(plan, uf.BuffFrame2, 4, 0, top)
    addTree(plan, uf.ExtraIconFrame, 4, 0, top)
    addTree(plan, uf.PlaterRaidTargetFrame, top, 0, top)
    local pf = uf.PlateFrame
    if pf and pf.PlaterAnchorFrame then plan[pf.PlaterAnchorFrame] = 0 end
    c = { sig = sig, frames = {}, offsets = {} }
    for f, o in pairs(plan) do c.frames[#c.frames + 1] = f c.offsets[#c.offsets + 1] = o end
    planCache[uf] = c
    return c
end
local function applyLevels(uf, base)
    local c = planOf(uf)
    local frames, offsets = c.frames, c.offsets
    for i = 1, #frames do setLevel(frames[i], base + offsets[i]) end
end
NP.ApplyPlateLevels = applyLevels
local hooked
-- frames a plate got since its levels were set (aura icons are created while playing) get theirs
local function levelNewParts(uf)
    local base = uf and rawget(uf, "__compatLevel")
    if not base then return end
    local c = planCache[uf]
    if not c or c.sig ~= signature(uf) then applyLevels(uf, base) end
end
-- Plater's own level code is written for the retail range (thousands): here it only sets the strata,
-- the levels stay the ones given below
local function withoutLevels(orig)
    return function(frame, ...)
        ns.HoldFrameLevels = true
        local ok, err = pcall(orig, frame, ...)
        ns.HoldFrameLevels = nil
        if not ok then geterrorhandler()(err) end
        -- unit frame, or the plate frame holding it
        levelNewParts(type(frame) == "table" and rawget(frame, "unitFrame") or frame)
    end
end
local function hookPlater()
    local Plater = _G.Plater
    if hooked or not (Plater and Plater.UpdateUIParentLevels and Plater.UpdateUIParentTargetLevels) then return end
    hooked = true
    Plater.UpdateUIParentLevels = withoutLevels(Plater.UpdateUIParentLevels)
    Plater.UpdateUIParentTargetLevels = withoutLevels(Plater.UpdateUIParentTargetLevels)
    -- the raid mark goes 25 levels over its bar there, over the target plate here
    if Plater.UpdatePlateRaidMarker then Plater.UpdatePlateRaidMarker = withoutLevels(Plater.UpdatePlateRaidMarker) end
end
-- a must be drawn in front of b (same rule as byDepth)
local function inFront(a, b)
    if a.depthCasting ~= b.depthCasting then return a.depthCasting end
    if a.depthY ~= b.depthY then return a.depthY < b.depthY end
    return a.index > b.index
end
-- levels are given again only when two plates that cover each other are drawn in the wrong order (or a
-- plate has no level yet): plates moving on screen without touching keep their levels
local function orderIsValid(n, ceiling)
    -- every plate needs a level before any pair is compared (a plate just shown has none yet)
    for i = 1, n do
        local a = plates[depthOrder[i]]
        if not a.depthLevel or a.depthLevel > ceiling or not a.depthLevelSet then return false end
    end
    for i = 1, n do
        local a = plates[depthOrder[i]]
        local ax, ay, aw, ah = a.depthX, a.depthY, a.depthW, a.depthH
        for j = i + 1, n do
            local b = plates[depthOrder[j]]
            if abs(ax - b.depthX) < (aw + b.depthW) * 0.5 and abs(ay - b.depthY) < (ah + b.depthH) * 0.5 then
                if inFront(a, b) then
                    if a.depthLevel <= b.depthLevel then return false end
                elseif b.depthLevel <= a.depthLevel then
                    return false
                end
            end
        end
    end
    return true
end
local chain = {}
local function sortDepth()
    if not hooked then hookPlater() end
    wipe(depthOrder)
    local target
    for f in pairs(visible) do
        local uf = rawget(f, "unitFrame")
        if uf and uf.namePlateIsTarget then
            target = f
        else
            local x, y = f:GetCenter()
            if y then
                -- small moves do not reorder plates: two plates at almost the same height would
                -- otherwise swap front and back every update and blink
                local dd = plates[f]
                if not dd.depthY or abs(y - dd.depthY) > 4 then dd.depthY = y end
                dd.depthX = x
                -- the area a plate covers (bar, name, cast bar and auras around it)
                local w, h = anchorSize(dd)
                dd.depthW = w > 60 and w or 60
                dd.depthH = (h > 20 and h or 20) + 40
                local cbar = uf and uf.castBar
                dd.depthCasting = (cbar and cbar:IsShown()) and true or false
                dd.depthLevelSet = uf and rawget(uf, "__compatLevel") == dd.depthLevel
                depthOrder[#depthOrder + 1] = f
            end
        end
    end
    local n = #depthOrder
    local top = MAX_LEVEL - PLATE_SPAN          -- reserved for the target
    if target then
        -- the target plate keeps its own level (depthLevel) for when it is not the target anymore
        local uf = rawget(target, "unitFrame")
        if uf and uf.healthBar and rawget(uf, "__compatLevel") ~= top then
            rawset(uf, "__compatLevel", top)
            applyLevels(uf, top)
        end
    end
    -- the highest base of the other plates: all their parts stay under the target's
    local ceiling = top - PLATE_SPAN
    if orderIsValid(n, ceiling) then return end
    table.sort(depthOrder, byDepth)
    -- chain[i]: how many plates covering each other are drawn in front of plate i, one over the other.
    -- Only plates that cover each other need different levels: the others can share levels.
    local longest = 0
    for i = n, 1, -1 do
        local a = plates[depthOrder[i]]
        local ax, ay, aw, ah = a.depthX, a.depthY, a.depthW, a.depthH
        local c = 0
        for j = i + 1, n do
            local cj = chain[j] + 1
            if cj > c then
                local b = plates[depthOrder[j]]
                if abs(ax - b.depthX) < (aw + b.depthW) * 0.5 and abs(ay - b.depthY) < (ah + b.depthH) * 0.5 then c = cj end
            end
        end
        chain[i] = c
        if c > longest then longest = c end
    end
    local step = PLATE_SPAN
    if (longest + 1) * step > ceiling then step = max(1, floor(ceiling / (longest + 1))) end
    -- a plate keeps its level when it is still above the plates it covers that are drawn behind it, with
    -- room left for the ones drawn in front of it: only the plates in the wrong place move
    for i = 1, n do
        local f = depthOrder[i]
        local d = plates[f]
        local lo = 1
        local ax, ay, aw, ah = d.depthX, d.depthY, d.depthW, d.depthH
        for j = 1, i - 1 do
            local b = plates[depthOrder[j]]
            local l = b.depthLevel + step
            if l > lo and abs(ax - b.depthX) < (aw + b.depthW) * 0.5 and abs(ay - b.depthY) < (ah + b.depthH) * 0.5 then lo = l end
        end
        local hi = ceiling - chain[i] * step
        local base = d.depthLevel
        if not base or base < lo then base = lo elseif base > hi then base = hi end
        local uf = rawget(f, "unitFrame")
        if d.depthLevel ~= base or (uf and rawget(uf, "__compatLevel") ~= base) then
            d.depthLevel = base
            if uf and uf.healthBar then
                rawset(uf, "__compatLevel", base)
                applyLevels(uf, base)
            end
        end
    end
end
NP.SortDepth = sortDepth

local lastTargetPlate, lastMouseoverPlate
local castEventArgs   -- defined with the event relay
local function refreshPlateAuras(f)
    local d = f and visible[f] and plates[f]
    if not d then return end
    if d.guid then
        local tok = realTokenForGUID(d.guid)
        if tok then scanAuras(tok, d.guid) end
        if ns.InvalidateAuraScan then ns.InvalidateAuraScan(d.guid) end
    end
    if ns.InvalidateAuraScan then ns.InvalidateAuraScan(d.token) end
    fire("UNIT_AURA", d.token)
end
NP.RefreshPlateAuras = refreshPlateAuras
-- a cast or channel already running when the plate's unit gets a unit ID (target, mouseover):
-- the cast bar picks it up from the unit's real cast info
local function refreshPlateCast(f)
    local d = f and visible[f] and plates[f]
    if not d or not d.guid then return end
    local tok = realTokenForGUID(d.guid)
    if not tok then return end
    local channel = R.UnitChannelInfo(tok)
    if channel then
        fire("UNIT_SPELLCAST_CHANNEL_START", d.token, castEventArgs("UNIT_SPELLCAST_CHANNEL_START", d, tok, channel, ""))
        return
    end
    local cast = R.UnitCastingInfo(tok)
    if cast then
        fire("UNIT_SPELLCAST_START", d.token, castEventArgs("UNIT_SPELLCAST_START", d, tok, cast, ""))
    end
end
local throttle = 0
local function traceFrame()
    local now = GetTime()
    for f in pairs(visible) do
        local d = plates[f]
        local uf = rawget(f, "unitFrame")
        local t = trace.plates[d.token]
        if not t then
            t = { name = d.name, frames = 0, ufHidden = 0, ufFlips = 0, minAlpha = 1, minHealthAlpha = 1, minNative = 1,
                rankChanges = 0, hpHiddenFrames = 0, healthHidden = 0 }
            trace.plates[d.token] = t
        end
        t.frames = t.frames + 1
        if uf then
            local vis = uf:IsVisible() and true or false
            if t.lastVis ~= nil and t.lastVis ~= vis then t.ufFlips = t.ufFlips + 1 end
            t.lastVis = vis
            if not vis then t.ufHidden = t.ufHidden + 1 end
            local a = uf:GetAlpha() or 1
            if a < t.minAlpha then t.minAlpha = a end
            local hb = uf.healthBar
            if hb then
                if not hb:IsVisible() then t.healthHidden = t.healthHidden + 1 end
                local ha = hb:GetAlpha() or 1
                if ha < t.minHealthAlpha then t.minHealthAlpha = ha end
            end
        end
        local na = nativeAlpha(f)
        if na < t.minNative then t.minNative = na end
        if not d.hp:IsShown() then t.hpHiddenFrames = t.hpHiddenFrames + 1 end
        if t.lastRank ~= nil and t.lastRank ~= d.depthLevel then t.rankChanges = t.rankChanges + 1 end
        t.lastRank = d.depthLevel
    end
    if now >= trace.untilTime then
        local db = _G.Plater and _G.Plater.db and _G.Plater.db.global
        trace.untilTime = nil
        if db then db.compat_trace = trace end
        trace = nil
        print("Plater: trace saved. /reload to write it to disk.")
    end
end

local nextSeenClean = 0
driver:SetScript("OnUpdate", function(_, elapsed)
    frameNo = frameNo + 1
    frameTime = GetTime()
    if frameTime >= nextSeenClean then nextSeenClean = frameTime + 10 cleanSeenUnits() NP.CleanAuraCache() end
    if trace then traceFrame() end
    scanChildren()
    throttle = throttle + elapsed
    local full = throttle >= 0.1
    if full then throttle = 0 end
    for f in pairs(visible) do
        local d = plates[f]
        if full or d.recheck then updatePlate(f, d) end
    end
    if full then
        matchPlates()
        depthDirty = nil
        sortDepth()
    elseif depthDirty then
        depthDirty = nil
        sortDepth()
    end
    -- target plate: the client changes alphas one frame after the target changes
    local tp
    if R.UnitExists("target") then
        local tg = R.UnitGUID("target")
        tp = byGUID[tg]
        if not tp then
            for f in pairs(visible) do if isTargetPlate(f, plates[f]) then tp = f break end end
        end
    end
    if tp ~= lastTargetPlate then
        local old = lastTargetPlate
        lastTargetPlate = tp
        forgetFrameUnits()
        if tp and not plates[tp].guid then matchPlates() end
        fire("PLAYER_TARGET_CHANGED")
        sortDepth()
        -- the aura source of both plates changes (unit auras <-> combat log): full aura update
        refreshPlateAuras(old)
        refreshPlateAuras(tp)
        refreshPlateCast(tp)
        if old then refreshRaidMarker(old) end
        if tp then refreshRaidMarker(tp) end
    end
    local mp = currentMouseoverPlate()
    if mp ~= lastMouseoverPlate then
        lastMouseoverPlate = mp
        forgetFrameUnits()
        if mp then
            if not plates[mp].guid then matchPlates() end
            fire("UPDATE_MOUSEOVER_UNIT")
            refreshPlateAuras(mp)
            refreshPlateCast(mp)
        end
    end
end)

-- real unit events relayed to the plate of the same unit
local RELAY = {
    "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_AURA", "UNIT_NAME_UPDATE", "UNIT_LEVEL", "UNIT_FACTION", "UNIT_FLAGS", "UNIT_CLASSIFICATION_CHANGED",
    "UNIT_THREAT_SITUATION_UPDATE", "UNIT_THREAT_LIST_UPDATE", "UNIT_TARGET", "UNIT_DISPLAYPOWER",
    "UNIT_MANA", "UNIT_RAGE", "UNIT_ENERGY", "UNIT_FOCUS", "UNIT_RUNIC_POWER", "UNIT_MAXMANA", "UNIT_MAXRAGE", "UNIT_MAXENERGY", "UNIT_MAXFOCUS", "UNIT_MAXRUNIC_POWER",
    "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_DELAYED",
    "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_UPDATE", "UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_SPELLCAST_INTERRUPTIBLE",
    "UNIT_SPELLCAST_NOT_INTERRUPTIBLE", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED_QUIET", "UNIT_PORTRAIT_UPDATE", "UNIT_DYNAMIC_FLAGS",
    "UNIT_COMBAT", "UNIT_PET",
}
-- 3.3.5 cast events carry (spellName, rank); current clients send (castGUID, spellID) and the
-- cast bar matches the stop/interrupt events to the cast by that id. The id of a cast is the one
-- UnitCastingInfo gives at its start; channels have none in 3.3.5 and use the spell name.
local CHANNEL_EVENTS = { UNIT_SPELLCAST_CHANNEL_START = true, UNIT_SPELLCAST_CHANNEL_UPDATE = true, UNIT_SPELLCAST_CHANNEL_STOP = true }
-- d.channelID is set while a channel runs (cleared when it stops or a cast starts): an interrupt then belongs
-- to the channel. The cast is already over when the interrupt event comes, so UnitCastingInfo cannot tell.
function castEventArgs(event, d, unit, spellName, rank, ...)
    local spellId = type(spellName) == "string" and ns.CastSpellID and ns.CastSpellID(unit, spellName) or nil
    if CHANNEL_EVENTS[event] then
        if event == "UNIT_SPELLCAST_CHANNEL_START" then d.channelID = spellName end
        local id = d.channelID or spellName
        if event == "UNIT_SPELLCAST_CHANNEL_STOP" then d.channelID = nil end
        return id, spellId
    end
    if event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_DELAYED" then
        local castID = select(8, R.UnitCastingInfo(unit))
        if castID then d.castID = castID end
        if event == "UNIT_SPELLCAST_START" then d.channelID = nil d.castName = spellName end
    end
    local id = d.castID or spellName
    if event == "UNIT_SPELLCAST_INTERRUPTED" and d.channelID then
        -- an interrupted channel
        id = d.channelID
    end
    return id, spellId
end

local relayFrame = Real.CreateFrame("Frame")
for _, e in ipairs(RELAY) do relayFrame:RegisterEvent(e) end
relayFrame:RegisterEvent("PLAYER_TARGET_CHANGED")
relayFrame:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
relayFrame:RegisterEvent("PLAYER_FOCUS_CHANGED")
relayFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
relayFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
relayFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
-- the real tokens point to other units after these
local TOKEN_EVENTS = { PARTY_MEMBERS_CHANGED = true, RAID_ROSTER_UPDATE = true, ARENA_OPPONENT_UPDATE = true, INSTANCE_ENCOUNTER_ENGAGE_UNIT = true }
for e in pairs(TOKEN_EVENTS) do pcall(relayFrame.RegisterEvent, relayFrame, e) end

local relaying = {}   -- guard: one relay per event/plate in the same call
local lastFocusPlate
relayFrame:SetScript("OnEvent", function(_, event, unit, ...)
    if event == "COMBAT_LOG_EVENT_UNFILTERED" then return NP.OnCombatLog(unit, ...) end
    if TOKEN_EVENTS[event] then tokenMapDirty = true return end
    if event == "PLAYER_TARGET_CHANGED" or event == "UPDATE_MOUSEOVER_UNIT" or event == "PLAYER_FOCUS_CHANGED" then
        tokenMapDirty = true
        forgetFrameUnits()
        if event == "PLAYER_TARGET_CHANGED" then NP.targetChangedAt = GetTime() targetChangedFrame = frameNo end
        matchPlates()
        if event == "PLAYER_FOCUS_CHANGED" then
            -- the aura and cast source of both plates changes (unit auras <-> combat log), as for the target
            local g = R.UnitGUID("focus")
            local fp = g and byGUID[g]
            if fp ~= lastFocusPlate then
                local old = lastFocusPlate
                lastFocusPlate = fp
                refreshPlateAuras(old)
                refreshPlateAuras(fp)
                refreshPlateCast(fp)
            end
            return
        end
        if event == "UPDATE_MOUSEOVER_UNIT" then
            local g = R.UnitGUID("mouseover")
            local f = g and byGUID[g]
            if f then scanAuras("mouseover", g) end
        elseif event == "PLAYER_TARGET_CHANGED" then
            local g = R.UnitGUID("target")
            if g then scanAuras("target", g) end
        end
        return
    end
    if event == "PLAYER_ENTERING_WORLD" then
        wipe(casts) wipe(auraCache)
        return
    end
    if event == "PLAYER_REGEN_ENABLED" then
        for f in pairs(visible) do plates[f].inCombat = nil end
        NP.ApplySizeQueue()
        return
    end
    if type(unit) ~= "string" or byToken[unit] then return end
    if event == "UNIT_TARGET" or event == "UNIT_PET" then tokenMapDirty = true end
    local guid = R.UnitGUID(unit)
    local f = guid and byGUID[guid]
    if not f or not visible[f] then return end
    local d = plates[f]
    if event == "UNIT_AURA" then
        if ns.InvalidateAuraScan then ns.InvalidateAuraScan(guid) ns.InvalidateAuraScan(d.token) end
        scanAuras(unit, guid)
    end
    if event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START" then
        local key = castKey(d)
        if key then casts[key] = nil end
    end
    -- only once per plate for the same event (several real tokens may point to it)
    local stamp = event .. d.token
    local now = GetTime()
    if relaying[stamp] == now then return end
    relaying[stamp] = now
    if strsub(event, 1, 15) == "UNIT_SPELLCAST_" then
        return fire(event, d.token, castEventArgs(event, d, unit, ...))
    end
    fire(event, d.token, ...)
end)

---------------------------------------------------------------------------
-- combat log: casts and auras of plates that have no real token right now
---------------------------------------------------------------------------
local castCounter = 0
local function findPlateFor(guid, name)
    local f = guid and byGUID[guid]
    if f and visible[f] then return f, guid end
    if name and nameCount[name] == 1 then
        -- another unit of that name is about: the event may be from that one
        if guid and otherUnitNamed(name, guid) then return nil end
        for pf in pairs(visible) do
            local d = plates[pf]
            if d.name == name then
                -- the plate shows another unit of that name
                if guid and d.guid and d.guid ~= guid then return nil end
                if guid and isRejected(guid, pf) then return nil end
                if guid and not d.guid then setGUID(pf, d, guid, false) end
                return pf, d.guid or guid
            end
        end
    end
end

-- 3.3.5 args: timestamp, event, srcGUID, srcName, srcFlags, dstGUID, dstName, dstFlags, ...
---------------------------------------------------------------------------
-- npc ids: from 3.3.5 GUIDs, and by name for plates whose unit is not known
---------------------------------------------------------------------------
local npcByName = {}     -- name -> npc id, or false when several npcs share the name
local function isHexGUID(guid) return type(guid) == "string" and strsub(guid, 1, 2) == "0x" end
local function npcIDFromGUID(guid)
    if not isHexGUID(guid) then return nil end
    local high = strupper(strsub(guid, 3, 5))
    if high ~= "F13" and high ~= "F15" then return nil end
    return tonumber(strsub(guid, 7, 12), 16)
end
-- the combat log names the same units over and over: each GUID is read once
local learnedGUIDs, learnedCount = {}, 0
local function learnNpc(guid, name)
    if not name or not guid or learnedGUIDs[guid] then return end
    if learnedCount > 4000 then wipe(learnedGUIDs) learnedCount = 0 end
    learnedGUIDs[guid] = true
    learnedCount = learnedCount + 1
    local id = npcIDFromGUID(guid)
    if not id then return end
    local known = npcByName[name]
    if known == nil then npcByName[name] = id elseif known and known ~= id then npcByName[name] = false end
end
NP.LearnNpc = learnNpc
_G.PlaterCompat.IsHexGUID = isHexGUID
_G.PlaterCompat.NpcIDFromGUID = npcIDFromGUID
_G.PlaterCompat.NpcIDFromName = function(name) return name and npcByName[name] or nil end

local myGUID
local function playerGUID()
    if not myGUID then myGUID = R.UnitGUID("player") end
    return myGUID
end
local DAMAGE_EVENTS = { SWING_DAMAGE = true, RANGE_DAMAGE = true, SPELL_DAMAGE = true, SPELL_PERIODIC_DAMAGE = true, DAMAGE_SHIELD = true, DAMAGE_SPLIT = true }
function NP.OnCombatLog(timestamp, event, srcGUID, srcName, srcFlags, dstGUID, dstName, dstFlags, spellId, spellName, spellSchool, ...)
    learnNpc(srcGUID, srcName)
    learnNpc(dstGUID, dstName)
    if event == "UNIT_DIED" then
        forgetUnit(dstGUID, dstName)
        if dstGUID and auraCache[dstGUID] then releaseRecords(auraCache[dstGUID]) auraCache[dstGUID] = nil end
    else
        if srcGUID and srcGUID ~= "" then noteUnit(srcGUID, srcName) end
        if dstGUID and dstGUID ~= "" then noteUnit(dstGUID, dstName) end
    end
    if DAMAGE_EVENTS[event] then
        -- a GUID not sure yet: remember the hit, the plate's bar must move (checked on the plate updates)
        local f = dstGUID and byGUID[dstGUID]
        local d = f and visible[f] and plates[f]
        if d and not d.hitAt and isCreatureGUID(dstGUID) then
            local amount, absorbed
            if event == "SWING_DAMAGE" then amount, absorbed = spellId, select(3, ...)
            else amount, absorbed = (...), select(6, ...) end
            if type(amount) == "number" and amount > (tonumber(absorbed) or 0) then d.hitAt = GetTime() end
        end
        return
    end
    if event == "SPELL_CAST_START" then
        local f = findPlateFor(srcGUID, srcName)
        if not f then return end
        local d = plates[f]
        if d.guid and realTokenForGUID(d.guid) then return end -- the real events cover it
        local name, _, icon, _, _, _, castTime = Real.GetSpellInfo(spellId)
        if not name then return end
        castCounter = castCounter + 1
        local now = GetTime() * 1000
        local key = castKey(d) or srcGUID
        casts[key] = { name = name, icon = icon, startTime = now, endTime = now + max(castTime or 0, 0), spellId = spellId, castID = castCounter,
            notInterruptible = false, guid = srcGUID }
        if (castTime or 0) > 0 then
            fire("UNIT_SPELLCAST_START", d.token, castCounter, spellId)
        else
            casts[key] = nil
        end
    elseif event == "SPELL_CAST_SUCCESS" or event == "SPELL_CAST_FAILED" or event == "SPELL_INTERRUPT" or event == "UNIT_DIED" then
        local guid, name = srcGUID, srcName
        if event == "SPELL_INTERRUPT" or event == "UNIT_DIED" then guid, name = dstGUID, dstName end
        local f = findPlateFor(guid, name)
        if not f then return end
        local d = plates[f]
        local key = castKey(d) or guid
        local c = casts[key]
        if not c then
            -- a cast or channel shown from the real events of a token that is gone now (or a raid member's target,
            -- which gets no unit events): its end only shows in the log
            local tok = d.guid and realTokenForGUID(d.guid)
            if tok and (tok == "target" or not strfind(tok, "target", 1, true)) then return end
            if event == "SPELL_INTERRUPT" or event == "UNIT_DIED" then
                if d.channelID then
                    local id = d.channelID
                    if event == "SPELL_INTERRUPT" then fire("UNIT_SPELLCAST_INTERRUPTED", d.token, id, nil) end
                    d.channelID = nil
                    fire("UNIT_SPELLCAST_CHANNEL_STOP", d.token, id, nil)
                elseif d.castID then
                    local id = d.castID
                    d.castID = nil
                    fire(event == "SPELL_INTERRUPT" and "UNIT_SPELLCAST_INTERRUPTED" or "UNIT_SPELLCAST_FAILED", d.token, id, nil)
                    fire("UNIT_SPELLCAST_STOP", d.token, id, nil)
                end
            elseif d.castID and spellName == d.castName then
                -- the cast of that spell finished (a channel's SPELL_CAST_SUCCESS is its start, not its end)
                local id = d.castID
                d.castID = nil
                if event == "SPELL_CAST_SUCCESS" then fire("UNIT_SPELLCAST_SUCCEEDED", d.token, id, spellId)
                else fire("UNIT_SPELLCAST_FAILED", d.token, id, spellId) end
                fire("UNIT_SPELLCAST_STOP", d.token, id, spellId)
            end
            return
        end
        casts[key] = nil
        if event == "SPELL_CAST_SUCCESS" then
            fire("UNIT_SPELLCAST_SUCCEEDED", d.token, c.castID, c.spellId)
            fire("UNIT_SPELLCAST_STOP", d.token, c.castID, c.spellId)
        elseif event == "SPELL_INTERRUPT" then
            fire("UNIT_SPELLCAST_INTERRUPTED", d.token, c.castID, c.spellId)
        else
            fire("UNIT_SPELLCAST_FAILED", d.token, c.castID, c.spellId)
            fire("UNIT_SPELLCAST_STOP", d.token, c.castID, c.spellId)
        end
    elseif event == "SPELL_AURA_APPLIED" or event == "SPELL_AURA_REMOVED" or event == "SPELL_AURA_REFRESH" or event == "SPELL_AURA_APPLIED_DOSE"
        or event == "SPELL_AURA_REMOVED_DOSE" then
        local f, guid = findPlateFor(dstGUID, dstName)
        local d = f and plates[f]
        if not d or not guid then
            -- a unit without a plate now: a list it already has is kept up to date (it is shown again when the
            -- unit comes back in range)
            guid = dstGUID
            if not guid or not auraCache[guid] then return end
        end
        -- the list is kept up to date even while the unit has a real token: the client sends no UNIT_AURA for
        -- some tokens (raid members' targets), and the list is used again once the token is gone. With a token
        -- the plate reads the real auras.
        local auraType = ...
        local list = auraCache[guid]
        if not list then list = {} auraCache[guid] = list end
        list.touched = frameTime
        local mine = srcGUID == playerGUID() and "player" or srcGUID == R.UnitGUID("pet") and "pet" or nil
        local found
        for i, a in ipairs(list) do
            if a[11] == spellId and a.sourceGUID == srcGUID then found = i break end
        end
        if event == "SPELL_AURA_REMOVED" then
            if found then
                local old = tremove(list, found)
                if #auraRecordPool < 200 then wipe(old) auraRecordPool[#auraRecordPool + 1] = old end
            end
        else
            local name, rank, icon = Real.GetSpellInfo(spellId)
            local duration = auraDurations[spellId] or 0
            local now = GetTime()
            local a = found and list[found]
            if not a then
                a = tremove(auraRecordPool) or {}
                a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8], a[9], a[10], a[11] =
                    name, rank, icon, 0, nil, duration, duration > 0 and now + duration or 0, mine, nil, nil, spellId
                a.harmful = auraType == "DEBUFF"
                a.sourceGUID = srcGUID
                list[#list + 1] = a
            else
                a[6] = duration
                a[7] = duration > 0 and now + duration or 0
                if event == "SPELL_AURA_APPLIED_DOSE" or event == "SPELL_AURA_REMOVED_DOSE" then
                    local amount = select(2, ...)
                    a[4] = amount or a[4]
                end
            end
        end
        if not d then return end
        -- a token with unit events (target, focus, mouseover) brings its own UNIT_AURA
        local tok = realTokenForGUID(guid)
        if tok and (tok == "target" or not strfind(tok, "target", 1, true)) then return end
        if ns.InvalidateAuraScan then ns.InvalidateAuraScan(guid) ns.InvalidateAuraScan(d.token) end
        fire("UNIT_AURA", d.token)
    end
end
-- lists of units gone: dead ones right away (UNIT_DIED), others when not used for 10 minutes; ended auras
-- are taken out
function NP.CleanAuraCache()
    NP.CleanRanges()
    local now = GetTime()
    for guid, list in pairs(auraCache) do
        for i = #list, 1, -1 do
            local expires = list[i][7]
            if expires and expires ~= 0 and expires <= now then
                local old = tremove(list, i)
                if #auraRecordPool < 200 then wipe(old) auraRecordPool[#auraRecordPool + 1] = old end
            end
        end
        local f = byGUID[guid]
        if not (f and visible[f]) and (#list == 0 or frameTime - (list.touched or 0) > 600) then
            releaseRecords(list)
            auraCache[guid] = nil
        end
    end
end

---------------------------------------------------------------------------
-- C_NamePlate
---------------------------------------------------------------------------
local function namePlateList()
    local t = {}
    for f in pairs(visible) do t[#t + 1] = f end
    table.sort(t, function(a, b) return plates[a].index < plates[b].index end)
    return t
end
O.C_NamePlate = {
    GetNamePlates = function(includeForbidden) return namePlateList() end,
    GetNamePlateForUnit = function(unit, includeForbidden)
        if type(unit) ~= "string" then return nil end
        local f = byToken[unit]
        if f then return visible[f] and f or nil end
        local guid = R.UnitGUID(unit)
        f = guid and byGUID[guid]
        if f and visible[f] then return f end
        if strlower(unit) == "target" then
            for pf in pairs(visible) do if isTargetPlate(pf, plates[pf]) then return pf end end
        elseif strlower(unit) == "mouseover" then
            for pf in pairs(visible) do if isMouseoverPlate(pf, plates[pf]) then return pf end end
        end
        return nil
    end,
    GetNumNamePlateMotionTypes = function() return 2 end,
    GetNamePlateMotionTypeInfo = function() return "OVERLAP" end,
    SetNamePlateEnemySize = function(w, h) setPlateSize("enemy", w, h) end,
    SetNamePlateFriendlySize = function(w, h) setPlateSize("friendly", w, h) end,
    SetNamePlateSelfSize = noop,
    GetNamePlateEnemySize = function() local s = plateSize.enemy if s then return s[1], s[2] end return 110, 45 end,
    GetNamePlateFriendlySize = function() local s = plateSize.friendly if s then return s[1], s[2] end return 110, 45 end,
    GetNamePlateSelfSize = function() return 110, 45 end,
    SetNamePlateEnemyClickThrough = noop,
    SetNamePlateFriendlyClickThrough = function(v) friendlyClickThrough = v and true or false applyAllSizes() end,
    SetNamePlateSelfClickThrough = noop,
    GetNamePlateEnemyClickThrough = function() return false end, GetNamePlateFriendlyClickThrough = function() return friendlyClickThrough end,
    SetNamePlateEnemyPreferredClickInsets = noop, SetNamePlateFriendlyPreferredClickInsets = noop, SetNamePlateSelfPreferredClickInsets = noop,
    SetTargetClampingInsets = noop,
}
-- the modern driver frame does not exist on 3.3.5: a hidden frame so lookups and hooks on it are harmless
O.NamePlateDriverFrame = Real.CreateFrame("Frame")
O.NamePlateDriverFrame:Hide()

-- debug: /run PlaterCompat.Plates()
-- /run PlaterCompat.Checks(): how often each comparison of a plate with its unit agreed / disagreed, and which
-- ones this client turned off
_G.PlaterCompat.Checks = function()
    local parts = {}
    for _, kind in ipairs({ "health", "max", "hit", "mark", "level" }) do
        local st = checkStats[kind]
        parts[#parts + 1] = kind .. " " .. st[1] .. "/" .. st[2] .. (checkOff[kind] and " (off)" or "")
    end
    print("Plater plate checks (agree/disagree): " .. table.concat(parts, ", "))
    local rs = NP.RebuildStats
    if rs then
        print("Plater plates: " .. rs.drops .. " GUIDs taken back, " .. rs.rebuilds .. " plates rebuilt, " .. rs.delayed .. " rebuilds held back (max 1 per plate per second)")
    end
end
_G.PlaterCompat.Plates = function()
    for f in pairs(visible) do
        local d = plates[f]
        print(d.token, d.name, d.levelNumber, d.guid or "-", "reaction", d.reaction, "threat", d.threat or "-", "hp", d.health, "/", d.healthMax)
    end
end

-- /run PlaterCompat.Client(): what this client offers to nameplate addons (awesome_wotlk adds an API, plate
-- unit ids and settings; which ones depends on its build)
_G.PlaterCompat.Client = function()
    local function has(cvar) return Real.GetCVar(cvar) ~= nil and ("|cFF80FF80" .. cvar .. "=" .. Real.GetCVar(cvar) .. "|r") or ("|cFFFF8080" .. cvar .. " no|r") end
    local cnp = Real.C_NamePlate or _G.C_NamePlate
    print("Plater " .. (_G.PlaterCompat.Version or "") .. " client check:")
    print("  C_NamePlate API: " .. (type(cnp) == "table" and "yes" or "no") .. (type(cnp) == "table" and type(cnp.GetNamePlateByGUID) == "function" and ", GetNamePlateByGUID" or ""))
    local ok, name = pcall(R.UnitName, "nameplate1")
    print("  nameplate unit ids: " .. ((ok and name) and ("yes (nameplate1 = " .. tostring(name) .. ")") or "no answer (show some plates and run again)"))
    local list = {}
    for _, cvar in ipairs({ "nameplateDistance", "nameplateAllowOverlap", "nameplateStacking", "nameplateBandX", "nameplateBandY",
        "nameplateNonTargetAlpha", "nameplateOcclusionAlpha", "nameplateHitboxHeightF", "nameplateClampMode" }) do
        list[#list + 1] = has(cvar)
    end
    print("  settings: " .. table.concat(list, ", "))
end

-- /run PlaterCompat.Auras(): the aura icons on the target's plate, with their timers
_G.PlaterCompat.Auras = function()
    local Plater = _G.Plater
    local profile = Plater and Plater.db and Plater.db.profile
    local tf
    for f in pairs(visible) do if isTargetPlate(f, plates[f]) then tf = f break end end
    local uf = tf and rawget(tf, "unitFrame")
    if not uf then print("Plater: no plate for the target") return end
    print("Plater target auras: timer " .. tostring(profile and profile.aura_timer) .. ", timer size " .. tostring(profile and profile.aura_timer_text_size) .. ", font " .. tostring(profile and profile.aura_timer_text_font))
    for _, bf in ipairs({ uf.BuffFrame, uf.BuffFrame2 }) do
        for _, icon in ipairs(bf and bf.PlaterBuffList or {}) do
            if icon:IsShown() then
                local cd = icon.Cooldown
                local t = cd and cd.Timer
                local r, g, b, a = 1, 1, 1, 1
                if t then r, g, b, a = t:GetTextColor() end
                local font, size = t and t:GetFont()
                print(format("  %s: left %.1f s, timer %s %s '%s' alpha %.2f size %s, levels icon %d cooldown %d timer %d",
                    tostring(icon.SpellName), (icon.ExpirationTime or 0) - GetTime(),
                    t and (t:IsShown() and "shown" or "hidden") or "none", t and (t:IsVisible() and "visible" or "not visible") or "",
                    tostring(t and t:GetText()), a or 1, tostring(size), icon:GetFrameLevel(), cd and cd:GetFrameLevel() or -1,
                    cd and cd.TimerFrame and cd.TimerFrame:GetFrameLevel() or -1))
            end
        end
    end
end

-- /run PlaterCompat.AuraWatch(30): watches the aura icons of the target's plate for 30 seconds (fight as usual
-- meanwhile), then prints what happened to them: spirals started again, icons that went away for a moment,
-- timers not shown, level changes. Also kept in Plater.db.global.compat_aurawatch after a /reload.
_G.PlaterCompat.AuraWatch = function(seconds)
    seconds = tonumber(seconds) or 30
    local Plater = _G.Plater
    if not (Plater and Plater.db) then return end
    local st = { frames = 0, checks = 0, timerMissing = 0, timerUnder = 0, cdHidden = 0, gaps = 0, moves = 0,
        levelChanges = 0, newTarget = 0, setSame = 0, setNew = 0, setRefresh = 0, setOther = 0, examples = {} }
    local last = {}       -- icon -> spell shown last frame
    local seenAt = {}     -- spell -> icon it was on
    local hiddenSince = {} -- spell -> time its icon went away while the aura still ran
    local levels = {}
    local lastSet = {}    -- cooldown -> { start, duration, spell }
    local lastTarget
    local function note(text)
        if #st.examples < 12 then st.examples[#st.examples + 1] = format("%.1f %s", GetTime() - st.t0, text) end
    end
    local function targetIcons()
        for f in pairs(visible) do
            if isTargetPlate(f, plates[f]) then
                local uf = rawget(f, "unitFrame")
                if uf then return uf, f end
            end
        end
    end
    ns.CooldownWatch = function(cd, start, duration)
        local uf = targetIcons()
        if not uf then return end
        local icon = cd:GetParent()
        if not (icon and icon.unitFrame == uf) then return end
        local p = lastSet[cd]
        local spell = icon.SpellName
        if p and p[1] == start and p[2] == duration then
            st.setSame = st.setSame + 1 note("spiral set again, same times: " .. tostring(spell))
        elseif p and p[3] == spell and p[2] == duration then
            st.setRefresh = st.setRefresh + 1
        elseif p and p[3] ~= spell then
            st.setOther = st.setOther + 1 note("icon now shows " .. tostring(spell) .. " (was " .. tostring(p[3]) .. ")")
        else
            st.setNew = st.setNew + 1
        end
        lastSet[cd] = { start, duration, spell }
    end
    local w = CreateFrame("Frame")
    st.t0 = GetTime()
    print(format("Plater: watching the target's aura icons for %d s", seconds))
    w:SetScript("OnUpdate", function(self)
        local now = GetTime()
        local uf, plate = targetIcons()
        st.frames = st.frames + 1
        if plate ~= lastTarget then
            if lastTarget then st.newTarget = st.newTarget + 1 end
            lastTarget = plate
            wipe(last) wipe(seenAt) wipe(hiddenSince) wipe(levels)
        end
        if uf then
            local shownNow = {}
            for _, bf in ipairs({ uf.BuffFrame, uf.BuffFrame2 }) do
                for _, icon in ipairs(bf and bf.PlaterBuffList or {}) do
                    if icon:IsVisible() and icon.SpellName then
                        local spell = icon.SpellName
                        shownNow[spell] = true
                        local left = (icon.ExpirationTime or 0) - now
                        if (icon.Duration or 0) > 0 and left > 0.3 then
                            st.checks = st.checks + 1
                            local cd = icon.Cooldown
                            local t = cd and cd.Timer
                            local txt = t and t:GetText()
                            if Plater.db.profile.aura_timer and not (t and t:IsVisible() and txt and txt ~= "") then
                                st.timerMissing = st.timerMissing + 1 note("no timer text: " .. spell)
                            end
                            local tf = cd and cd.TimerFrame
                            if tf and cd and tf:GetFrameLevel() <= cd:GetFrameLevel() then
                                st.timerUnder = st.timerUnder + 1 note(format("timer level %d not over spiral %d", tf:GetFrameLevel(), cd:GetFrameLevel()))
                            end
                            if cd and not cd:IsShown() then st.cdHidden = st.cdHidden + 1 note("spiral hidden: " .. spell) end
                            for _, part in ipairs({ icon, cd, tf }) do
                                local l = part:GetFrameLevel()
                                if levels[part] and levels[part] ~= l then st.levelChanges = st.levelChanges + 1 end
                                levels[part] = l
                            end
                            if hiddenSince[spell] then
                                st.gaps = st.gaps + 1 note(format("%s was gone %.2f s", spell, now - hiddenSince[spell]))
                                hiddenSince[spell] = nil
                            end
                            if seenAt[spell] and seenAt[spell] ~= icon then st.moves = st.moves + 1 end
                            seenAt[spell] = icon
                            last[spell] = left
                        end
                    end
                end
            end
            -- a spell shown last frame with time left and not shown now: gone for a moment (or ended / removed)
            for spell, left in pairs(last) do
                if not shownNow[spell] then
                    if left > 0.5 then hiddenSince[spell] = hiddenSince[spell] or now end
                    last[spell] = nil
                end
            end
        end
        if now - st.t0 >= seconds then
            self:SetScript("OnUpdate", nil)
            ns.CooldownWatch = nil
            local res = format("%d frames, %d icon checks | spiral set again with the same times %d, refreshed %d, icon got another aura %d, new %d | icons gone for a moment %d, aura moved to another icon %d | timer text missing %d, timer under spiral %d, spiral hidden %d, level changes %d, target changes %d",
                st.frames, st.checks, st.setSame, st.setRefresh, st.setOther, st.setNew, st.gaps, st.moves, st.timerMissing, st.timerUnder, st.cdHidden, st.levelChanges, st.newTarget)
            print("Plater aura watch: " .. res)
            for _, e in ipairs(st.examples) do print("  " .. e) end
            Plater.db.global.compat_aurawatch = { time = date("%Y-%m-%d %H:%M:%S"), version = _G.PlaterCompat.Version, result = res, examples = st.examples }
        end
    end)
end

-- debug: /run PlaterCompat.Art() while native plate art shows behind Plater's plates, then /reload:
-- the state of every visible plate's native bars and regions is saved (compat_art)
_G.PlaterCompat.Art = function()
    local Plater = _G.Plater
    local db = Plater and Plater.db and Plater.db.global
    if not db then return end
    local out = { time = date("%Y-%m-%d %H:%M:%S"), version = _G.PlaterCompat.Version, plates = {} }
    local names = { "glow", "border", "cbBorder", "cbShield", "cbIcon", "highlight", "nameText", "levelText", "boss", "raid", "eliteIcon" }
    for f in pairs(visible) do
        local d = plates[f]
        local uf = rawget(f, "unitFrame")
        local blizz = rawget(f, "UnitFrame")
        local e = { token = d.token, name = d.name, guid = d.guid, artShown = d.artShown, plateAlpha = nativeAlpha(f),
            blizzShown = blizz and blizz:IsShown() and true or false, platerShown = uf and uf:IsShown() and true or false,
            hpAlpha = d.hp:GetAlpha(), hpTexture = barTexture(d.hp), hpShown = d.hp:IsShown() and true or false,
            cbAlpha = d.cb:GetAlpha(), cbTexture = barTexture(d.cb), regions = {} }
        for _, key in ipairs(names) do
            local r = d[key]
            if r then
                local item = { shown = r:IsShown() and true or false, alpha = r:GetAlpha() }
                if r.GetObjectType and r:GetObjectType() == "Texture" then
                    item.texture = r:GetTexture()
                    item.coords = { r:GetTexCoord() }
                elseif r.GetWidth then
                    item.width = r:GetWidth()
                end
                e.regions[key] = item
            end
        end
        out.plates[#out.plates + 1] = e
    end
    db.compat_art = out
    print("Plater: art state saved. /reload to write it to disk.")
end

-- debug: /run PlaterCompat.Layout() with a target, then /reload: the positions of the target's
-- plate parts are saved in Plater's account settings (compat_layout)
_G.PlaterCompat.Layout = function()
    local Plater = _G.Plater
    local db = Plater and Plater.db and Plater.db.global
    if not db then return end
    local out = { time = date("%Y-%m-%d %H:%M:%S"), screen = { GetScreenWidth(), GetScreenHeight() },
        uiScale = UIParent:GetEffectiveScale(), worldScale = WorldFrame:GetEffectiveScale(), plates = {} }
    local function rect(r)
        if not r or not r.GetLeft then return nil end
        local s = r.GetEffectiveScale and r:GetEffectiveScale() or (r.GetParent and r:GetParent() and r:GetParent():GetEffectiveScale()) or 1
        local l, b, w, h = r:GetLeft(), r:GetBottom(), r:GetWidth(), r:GetHeight()
        if not l then return { shown = r:IsShown() and true or false } end
        -- screen pixels at UI scale 1 (768 high)
        return { l = floor(l * s * 10 + 0.5) / 10, b = floor(b * s * 10 + 0.5) / 10, w = floor(w * s * 10 + 0.5) / 10,
            h = floor(h * s * 10 + 0.5) / 10, shown = r:IsShown() and true or false, scale = floor(s * 1000 + 0.5) / 1000 }
    end
    local function points(r)
        local t = {}
        local n = r and r.GetNumPoints and r:GetNumPoints() or 0
        for i = 1, n do
            local p, rel, rp, x, y = r:GetPoint(i)
            t[i] = { p, rel and (rel.GetName and rel:GetName() or tostring(rel)) or "nil", rp, x, y }
        end
        return t
    end
    for f in pairs(visible) do
        local d = plates[f]
        local uf = rawget(f, "unitFrame")
        local e = { token = d.token, name = d.name, target = uf and uf.namePlateIsTarget and true or false,
            plate = rect(f), nativeBar = rect(d.hp), nativeName = rect(d.nameText), anchor = rect(d.anchor),
            anchored = uf and rawget(uf, "__compatAnchored") and true or false, mouse = f:IsMouseEnabled() and true or false,
            plateLevel = f:GetFrameLevel(), plateStrata = f:GetFrameStrata() }
        if uf then
            e.unitFrame = rect(uf) e.unitFramePoints = points(uf)
            e.healthBar = rect(uf.healthBar) e.healthBarPoints = points(uf.healthBar)
            e.castBar = rect(uf.castBar)
            for _, key in ipairs({ "BuffFrame", "BuffFrame2", "ExtraIconFrame" }) do
                local bf = uf[key]
                if bf then
                    local icons = {}
                    for i, ic in ipairs(bf.PlaterBuffList or bf.IconPool or {}) do
                        if ic:IsShown() then
                            icons[#icons + 1] = { spell = ic.SpellName or ic.spellName or ic.spellId, rect = rect(ic), points = points(ic),
                                texture = ic.Icon and ic.Icon:GetTexture() or ic.Texture and ic.Texture:GetTexture() }
                        end
                    end
                    e[key] = { rect = rect(bf), points = points(bf), icons = icons }
                end
            end
        end
        out.plates[#out.plates + 1] = e
    end
    db.compat_layout = out
    print("Plater: plate layout saved (" .. #out.plates .. " plates). /reload to write it to disk.")
end

-- debug: /run PlaterCompat.Trace(20) records plate events and visibility for 20 seconds; then /reload
_G.PlaterCompat.Trace = function(seconds)
    seconds = tonumber(seconds) or 20
    trace = { started = date("%Y-%m-%d %H:%M:%S"), seconds = seconds, untilTime = GetTime() + seconds,
        combat = InCombatLockdown() and true or false, events = {}, plates = {},
        overlap = GetCVar("nameplateAllowOverlap") }
    print("Plater: tracing plates for " .. seconds .. " seconds.")
end

-- debug: /run PlaterCompat.Mouse(15), then move the cursor slowly over a plate (from above the bar
-- to below it); then /reload. Records where the client puts the mouseover for plates.
do
    local probe = Real.CreateFrame("Frame")
    local untilTime, samples, last
    local function box(r)
        if not r or not r.GetLeft then return nil end
        local l, b, w, h = r:GetLeft(), r:GetBottom(), r:GetWidth(), r:GetHeight()
        if not l then return nil end
        local s = r:GetEffectiveScale()
        return floor(l * s + 0.5), floor(b * s + 0.5), floor((l + w) * s + 0.5), floor((b + h) * s + 0.5)
    end
    probe:SetScript("OnUpdate", function()
        if not untilTime then return end
        local x, y = GetCursorPosition()
        x, y = floor(x + 0.5), floor(y + 0.5)
        local mo = R.UnitExists("mouseover") and R.UnitName("mouseover") or "-"
        local focus = GetMouseFocus and GetMouseFocus()
        local fname = focus and (focus.GetName and focus:GetName() or (plates[focus] and "native plate") or tostring(focus)) or "-"
        local key = x .. ":" .. y .. ":" .. mo .. ":" .. fname
        if key ~= last and #samples < 600 then
            last = key
            local e = { x = x, y = y, mouseover = mo, focus = fname, plates = {} }
            for f in pairs(visible) do
                local d = plates[f]
                local uf = rawget(f, "unitFrame")
                local pl, pb, pr, pt = box(f)
                local hl, hb, hr, ht = box(uf and uf.healthBar)
                e.plates[#e.plates + 1] = { name = d.name, highlight = d.highlight:IsShown() and true or false,
                    plate = pl and { pl, pb, pr, pt }, bar = hl and { hl, hb, hr, ht }, mouse = f:IsMouseEnabled() and true or false }
            end
            samples[#samples + 1] = e
        end
        if GetTime() >= untilTime then
            untilTime = nil
            local db = _G.Plater and _G.Plater.db and _G.Plater.db.global
            if db then db.compat_mouse = { time = date("%Y-%m-%d %H:%M:%S"), uiScale = UIParent:GetEffectiveScale(), samples = samples } end
            print("Plater: mouse probe saved (" .. #samples .. " samples). /reload to write it to disk.")
        end
    end)
    _G.PlaterCompat.Mouse = function(seconds)
        samples, last = {}, nil
        untilTime = GetTime() + (tonumber(seconds) or 15)
        print("Plater: move the cursor slowly over a nameplate, from above the bar to below it.")
    end
end
