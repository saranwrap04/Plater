--[[
    Plater for WoW 3.3.5a - modern API implemented with the 3.3.5 one.
    Only seen by this addon (see Env.lua).
]]

local addonName, ns = ...
local O, Real = ns.Shim, ns.Real
local _G = _G

local type, select, pairs, ipairs, next, tostring, tonumber, unpack, pcall, error = type, select, pairs, ipairs, next, tostring, tonumber, unpack, pcall, error
local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
local tinsert, tremove, wipe = table.insert, table.remove, wipe
local strmatch, strfind, strsub, strlower, strupper, format, gsub = string.match, string.find, string.sub, string.lower, string.upper, string.format, string.gsub
local GetTime = GetTime

for _, k in ipairs({ "GetSpellInfo", "UnitAura", "UnitBuff", "UnitDebuff", "UnitCastingInfo", "UnitChannelInfo", "CreateFrame", "xpcall",
    "GetCVar", "SetCVar", "GetCVarBool", "GetCVarDefault", "UnitName", "UnitGUID", "GetItemInfo", "SendAddonMessage", "UnitClass",
    "GetTalentTabInfo", "UnitIsTapped", "UnitIsTappedByPlayer", "GetSpellTexture", "GetSpellLink", "GetRaidTargetIndex" }) do
    ns.Real[k] = _G[k]
end

local noop = function() end
local function returnFalse() return false end
local function returnNil() return nil end
local function returnZero() return 0 end
ns.noop = noop

---------------------------------------------------------------------------
-- Lua
---------------------------------------------------------------------------

-- 3.3.5's xpcall does not pass arguments to the function. Mods and scripts run through here on every
-- plate update, so no table or closure is made per call: the arguments wait in a table kept for each
-- nesting depth, and one function made once runs the call of the current depth.
do
    local realxpcall = _G.xpcall
    local select, unpack = select, unpack
    local argsByDepth, funcByDepth, countByDepth = {}, {}, {}
    local depth = 0
    local function runCurrent()
        local d = depth
        return funcByDepth[d](unpack(argsByDepth[d], 1, countByDepth[d]))
    end
    local function finish(d, ...)
        local args = argsByDepth[d]
        for i = 1, countByDepth[d] do args[i] = nil end
        funcByDepth[d] = nil
        depth = d - 1
        return ...
    end
    O.xpcall = function(func, handler, ...)
        local n = select("#", ...)
        if n == 0 then return realxpcall(func, handler) end
        local d = depth + 1
        depth = d
        local args = argsByDepth[d]
        if not args then args = {} argsByDepth[d] = args end
        if n <= 8 then
            args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8] = ...
        else
            for i = 1, n do args[i] = (select(i, ...)) end
        end
        funcByDepth[d], countByDepth[d] = func, n
        return finish(d, realxpcall(runCurrent, handler))
    end
end
local xpcall = O.xpcall

O.securecallfunction = function(f, ...) return f(...) end
O.secureexecuterange = function(t, f, ...) for k, v in pairs(t) do f(k, v, ...) end end
O.issecretvalue = function() return false end
O.issecrettable = function() return false end
O.canaccessvalue = function() return true end
O.canaccesstable = function() return true end
O.GetTimePreciseSec = function() return debugprofilestop() / 1000 end
O.tIndexOf = function(t, v) for i = 1, #t do if t[i] == v then return i end end end
O.tInvert = function(t) local r = {} for k, v in pairs(t) do r[v] = k end return r end
O.tFilter = function(t, f, indexed) local r = {} for k, v in pairs(t) do if f(v) then if indexed then r[#r + 1] = v else r[k] = v end end end return r end
O.tCompare = function(a, b, depth)
    depth = depth or 1
    for k, v in pairs(a) do
        if type(v) == "table" and type(b[k]) == "table" and depth > 1 then
            if not O.tCompare(v, b[k], depth - 1) then return false end
        elseif b[k] ~= v then return false end
    end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
O.tAppendAll = function(t, src) for _, v in ipairs(src) do t[#t + 1] = v end end
O.tUnorderedRemove = function(t, i) t[i] = t[#t] t[#t] = nil end
O.tContains = _G.tContains or function(t, v) for _, x in pairs(t) do if x == v then return true end end return false end
O.CopyTable = function(t, shallow)
    local function copy(s)
        local r = {}
        for k, v in pairs(s) do
            if type(v) == "table" and not shallow then r[k] = copy(v) else r[k] = v end
        end
        return r
    end
    return copy(t)
end
O.MergeTable = function(dst, src) for k, v in pairs(src) do dst[k] = v end return dst end
O.SecureMixin = function(obj, ...) return O.Mixin(obj, ...) end
O.Mixin = function(obj, ...)
    for i = 1, select("#", ...) do
        local m = select(i, ...)
        if type(m) == "table" then for k, v in pairs(m) do obj[k] = v end end
    end
    return obj
end
O.CreateFromMixins = function(...) return O.Mixin({}, ...) end
O.CreateAndInitFromMixin = function(mixin, ...) local o = O.CreateFromMixins(mixin) o:Init(...) return o end
O.Round = function(v) if v < 0 then return ceil(v - 0.5) end return floor(v + 0.5) end
O.Clamp = function(v, lo, hi) if v > hi then return hi elseif v < lo then return lo end return v end
O.Saturate = function(v) return O.Clamp(v, 0, 1) end
O.Lerp = function(a, b, t) return a + (b - a) * t end
O.ClampedPercentageBetween = function(v, lo, hi) if hi == lo then return 0 end return O.Saturate((v - lo) / (hi - lo)) end
O.PercentageBetween = function(v, lo, hi) if hi == lo then return 0 end return (v - lo) / (hi - lo) end
O.ApproximatelyEqual = function(a, b, eps) return abs(a - b) < (eps or 0.000001) end
O.FrameDeltaLerp = function(a, b, amount) return O.Lerp(a, b, O.Saturate(amount * 60 / max(GetFramerate(), 1))) end
O.Wrap = function(v, maxv) return (v - 1) % maxv + 1 end
O.Ambiguate = function(name, context) if type(name) ~= "string" then return name end return (name:gsub("%-.*$", "")) end
O.strtrim = _G.strtrim
O.strsplittable = function(delim, str, pieces) return { strsplit(delim, str, pieces) } end
O.string = string
O.math = math
O.table = table
O.SMALL_FLOAT = 0.000001

do
    local units = { "", "K", "M", "B", "T" }
    O.AbbreviateNumbers = function(n)
        n = tonumber(n) or 0
        local i = 1
        while abs(n) >= 1000 and i < #units do n = n / 1000 i = i + 1 end
        if i == 1 then return tostring(floor(n)) end
        return format(abs(n) < 10 and "%.1f%s" or "%d%s", n, units[i])
    end
    O.AbbreviateLargeNumbers = O.AbbreviateNumbers
    O.BreakUpLargeNumbers = function(n)
        local s = tostring(floor(tonumber(n) or 0))
        local r = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
        return (r:gsub("^,", ""):gsub("^%-,", "-"))
    end
    O.FormatLargeNumber = O.BreakUpLargeNumbers
end

-- ColorMixin / CreateColor
do
    local ColorMixin = {}
    function ColorMixin:OnLoad(r, g, b, a) self:SetRGBA(r, g, b, a) end
    function ColorMixin:IsEqualTo(c) return self.r == c.r and self.g == c.g and self.b == c.b and self.a == c.a end
    function ColorMixin:GetRGB() return self.r, self.g, self.b end
    function ColorMixin:GetRGBAsBytes() return O.Round(self.r * 255), O.Round(self.g * 255), O.Round(self.b * 255) end
    function ColorMixin:GetRGBA() return self.r, self.g, self.b, self.a end
    function ColorMixin:GetRGBAAsBytes() return O.Round(self.r * 255), O.Round(self.g * 255), O.Round(self.b * 255), O.Round((self.a or 1) * 255) end
    function ColorMixin:SetRGBA(r, g, b, a) self.r, self.g, self.b, self.a = r, g, b, a end
    function ColorMixin:SetRGB(r, g, b) self:SetRGBA(r, g, b, nil) end
    function ColorMixin:GenerateHexColor() return format("ff%.2x%.2x%.2x", self:GetRGBAsBytes()) end
    function ColorMixin:GenerateHexColorMarkup() return "|c" .. self:GenerateHexColor() end
    function ColorMixin:GenerateHexColorNoAlpha() return format("%.2x%.2x%.2x", self:GetRGBAsBytes()) end
    function ColorMixin:WrapTextInColorCode(text) return "|c" .. self:GenerateHexColor() .. text .. "|r" end
    O.ColorMixin = ColorMixin
    O.CreateColor = function(r, g, b, a) local c = O.CreateFromMixins(ColorMixin) c:OnLoad(r, g, b, a) return c end
    O.CreateColorFromHexString = function(hex)
        if #hex ~= 8 then return nil end
        local a, r, g, b = tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16), tonumber(hex:sub(7, 8), 16)
        return O.CreateColor(r / 255, g / 255, b / 255, a / 255)
    end
    O.WrapTextInColorCode = function(text, hex) return "|c" .. hex .. text .. "|r" end
    O.WHITE_FONT_COLOR = O.CreateColor(1, 1, 1, 1)
    O.NORMAL_FONT_COLOR = O.CreateColor(1, 0.82, 0, 1)
    O.HIGHLIGHT_FONT_COLOR = O.CreateColor(1, 1, 1, 1)
    O.RED_FONT_COLOR = O.CreateColor(1, 0.1, 0.1, 1)
    O.GREEN_FONT_COLOR = O.CreateColor(0.1, 1, 0.1, 1)
    O.GRAY_FONT_COLOR = O.CreateColor(0.5, 0.5, 0.5, 1)
    O.YELLOW_FONT_COLOR = O.CreateColor(1, 1, 0, 1)
    O.ORANGE_FONT_COLOR = O.CreateColor(1, 0.5, 0.25, 1)
    O.DISABLED_FONT_COLOR = O.CreateColor(0.5, 0.5, 0.5, 1)
    O.BLACK_FONT_COLOR = O.CreateColor(0, 0, 0, 1)
    O.LIGHTBLUE_FONT_COLOR = O.CreateColor(0.53, 0.67, 1, 1)
    O.PURE_RED_COLOR = O.CreateColor(1, 0, 0, 1)

    -- class colors get the color methods too (only our copies)
    local classColors = {}
    for class, c in pairs(_G.RAID_CLASS_COLORS) do
        local cc = O.CreateColor(c.r, c.g, c.b, 1)
        cc.colorStr = format("ff%.2x%.2x%.2x", c.r * 255, c.g * 255, c.b * 255)
        classColors[class] = cc
    end
    O.RAID_CLASS_COLORS = classColors
    O.C_ClassColor = {
        GetClassColor = function(class) return classColors[class] end,
    }
    O.GetClassColor = function(class)
        local c = classColors[class]
        if c then return c.r, c.g, c.b, c.colorStr end
        return 1, 1, 1, "ffffffff"
    end
    O.GetClassColorObj = function(class) return classColors[class] end
end

O.CreateVector2D = function(x, y)
    return { x = x, y = y, GetXY = function(self) return self.x, self.y end, SetXY = function(self, a, b) self.x, self.y = a, b end }
end

---------------------------------------------------------------------------
-- Game version
---------------------------------------------------------------------------
O.WOW_PROJECT_MAINLINE = 1
O.WOW_PROJECT_CLASSIC = 2
O.WOW_PROJECT_BURNING_CRUSADE_CLASSIC = 5
O.WOW_PROJECT_WRATH_CLASSIC = 11
O.WOW_PROJECT_CATACLYSM_CLASSIC = 14
O.WOW_PROJECT_MISTS_CLASSIC = 19
O.WOW_PROJECT_ID = O.WOW_PROJECT_WRATH_CLASSIC
O.LE_EXPANSION_CLASSIC = 0
O.LE_EXPANSION_BURNING_CRUSADE = 1
O.LE_EXPANSION_WRATH_OF_THE_LICH_KING = 2
O.LE_EXPANSION_CATACLYSM = 3
O.LE_EXPANSION_MISTS_OF_PANDARIA = 4
O.LE_EXPANSION_LEVEL_CURRENT = 2
O.GetExpansionLevel = function() return 2 end
O.GetClassicExpansionLevel = function() return 2 end
O.ClassicExpansionAtLeast = function(x) return 2 >= x end
O.IsBetaBuild = returnFalse
O.IsTestBuild = returnFalse
O.IsPublicBuild = function() return true end
O.GetCurrentRegion = function() return 1 end
O.GetCurrentRegionName = function() return "US" end
O.GAME_LOCALE = nil
O.LE_PARTY_CATEGORY_HOME = 1
O.LE_PARTY_CATEGORY_INSTANCE = 2

---------------------------------------------------------------------------
-- C_Timer
---------------------------------------------------------------------------
do
    local timers = {}        -- active timers
    local frame = Real.CreateFrame("Frame")
    local running = false
    local Timer = {}
    Timer.__index = Timer
    function Timer:Cancel() self._cancelled = true end
    function Timer:IsCancelled() return self._cancelled and true or false end
    function Timer:Invoke(...) return self._callback(...) end
    function Timer:GetRemainingIterations() return self._iterations end

    -- the timer being fired; C_Timer.After callbacks get no arguments, the others get their timer
    local firing
    local realxpcallT = _G.xpcall
    local function fireCurrent()
        local t = firing
        if t._noArgs then return t._callback() end
        return t._callback(t)
    end
    local function onTimerError(err) geterrorhandler()(err) end

    local function onUpdate()
        local now = GetTime()
        local i = 1
        while i <= #timers do
            local t = timers[i]
            if t._cancelled then
                tremove(timers, i)
            elseif now >= t._fire then
                if t._iterations then t._iterations = t._iterations - 1 end
                -- errors go to the error handler from inside the failing call, so it can read the stack
                firing = t
                realxpcallT(fireCurrent, onTimerError)
                firing = nil
                if t._ticker and not t._cancelled and (not t._iterations or t._iterations > 0) then
                    t._fire = now + t._delay
                    i = i + 1
                else
                    t._cancelled = true
                    tremove(timers, i)
                end
            else
                i = i + 1
            end
        end
        if #timers == 0 then frame:Hide() running = false end
    end
    frame:SetScript("OnUpdate", onUpdate)
    frame:Hide()

    local function add(delay, callback, ticker, iterations)
        if type(callback) ~= "function" then error("C_Timer: callback must be a function", 3) end
        delay = tonumber(delay) or 0
        local t = setmetatable({ _delay = delay, _callback = callback, _ticker = ticker, _iterations = iterations, _fire = GetTime() + delay }, Timer)
        timers[#timers + 1] = t
        if not running then running = true frame:Show() end
        return t
    end

    O.C_Timer = {
        After = function(delay, callback) local t = add(delay, callback) t._noArgs = true end,
        NewTimer = function(delay, callback) return add(delay, callback, false) end,
        NewTicker = function(delay, callback, iterations) return add(delay, callback, true, iterations) end,
        CancelTimer = function(t) if t then t._cancelled = true end end,
    }
end

---------------------------------------------------------------------------
-- CVars
---------------------------------------------------------------------------
do
    -- modern nameplate cvars that 3.3.5 does not have: kept in memory so the
    -- options can read and write them without errors
    local fake = {}
    -- values the current client starts with, for the cvars 3.3.5 does not have
    local FAKE_DEFAULTS = {
        nameplateMaxDistance = "41", nameplatePlayerMaxDistance = "41", nameplateTargetBehindMaxDistance = "15",
        nameplateMaxVerticalDistance = "15", nameplateMaxVerticalDistanceAtMaxRange = "15",
        NamePlateHorizontalScale = "1", NamePlateVerticalScale = "1", NamePlateClassificationScale = "1", nameplateGlobalScale = "1",
        nameplateLargerScale = "1", nameplateMinScale = "1", nameplateMaxScale = "1", nameplateSelectedScale = "1", nameplateSelfScale = "1",
        nameplateSelfAlpha = "1", nameplateMinAlpha = "1", nameplateMaxAlpha = "1", nameplateSelectedAlpha = "1", nameplateNotSelectedAlpha = "1",
        namePlateNotSelectedAlpha = "1", nameplateOccludedAlphaMult = "0.4", nameplateMinAlphaDistance = "10", nameplateMaxAlphaDistance = "40",
        nameplateOverlapH = "0.8", nameplateOverlapV = "1.1", nameplateMotionSpeed = "0.025",
        nameplateOtherTopInset = "0.08", nameplateOtherBottomInset = "0.1", nameplateSelfTopInset = "0.5", nameplateSelfBottomInset = "0.2",
        nameplateTargetRadialPosition = "1", nameplateOtherAtBase = "0", nameplateShowOnlyNames = "0", nameplateShowSelf = "0",
        nameplateResourceOnTarget = "0", nameplateShowAll = "1", nameplateShowOffscreen = "0",
    }
    -- modern names of cvars 3.3.5 has under another name ("invert" when the meaning is reversed)
    local ALIASES = {
        nameplateShowFriendlyPlayers = "nameplateShowFriends", nameplateShowFriendlyNPCs = "nameplateShowFriends",
        nameplateShowFriendlyPlayerPets = "nameplateShowFriendlyPets", nameplateShowFriendlyPlayerGuardians = "nameplateShowFriendlyGuardians",
        nameplateShowFriendlyPlayerTotems = "nameplateShowFriendlyTotems", nameplateShowFriendlyMinions = "nameplateShowFriendlyGuardians",
        nameplateShowEnemyMinions = "nameplateShowEnemyGuardians",
        ShowClassColorInFriendlyNameplate = "ShowClassColorInNameplate",
        nameplateMotion = { "nameplateAllowOverlap", invert = true },
        -- view distance: only on clients with a nameplate distance setting (awesome_wotlk adds
        -- "nameplateDistance"); the stock 3.3.5 client has a fixed range
        nameplateMaxDistance = "nameplateDistance",
        -- awesome_wotlk builds with its own stacking settings: the same meaning under another name (spacing of
        -- stacked plates as a fraction of the plate's height / width, alpha of plates other than the target's,
        -- alpha multiplier of plates out of sight). Used only when the client has them.
        nameplateOverlapV = "nameplateBandY",
        nameplateOverlapH = "nameplateBandX",
        nameplateNotSelectedAlpha = "nameplateNonTargetAlpha",
        namePlateNotSelectedAlpha = "nameplateNonTargetAlpha",
        nameplateOccludedAlphaMult = "nameplateOcclusionAlpha",
    }
    local function exists(k) return Real.GetCVar(k) ~= nil end
    -- stacking: awesome_wotlk builds with their own stacking ("nameplateStacking": 0 = overlapping, 1 = all,
    -- 2 = enemies, 3 = friends, negative = the "smart" modes) place the plates themselves; their spacing settings
    -- (nameplateBandY / nameplateBandX) only work with it on. There Plater's stacking option turns that one on
    -- or off (a mode chosen elsewhere is kept) and the client's own stacking stays off (nameplateAllowOverlap 1),
    -- so one of them moves the plates. Other clients: the client's own stacking (nameplateAllowOverlap 0).
    local function modStacking() return exists("nameplateStacking") end
    local function isMotion(k) return type(k) == "string" and strlower(k) == "nameplatemotion" end
    local function getMotion()
        if modStacking() then return (tonumber(Real.GetCVar("nameplateStacking")) or 0) ~= 0 and "1" or "0" end
        local v = Real.GetCVar("nameplateAllowOverlap")
        if v ~= nil then return (v == "1") and "0" or "1" end
    end
    local function setMotion(v)
        local on = tostring(v) == "1"
        if modStacking() then
            if on then
                if (tonumber(Real.GetCVar("nameplateStacking")) or 0) == 0 then Real.SetCVar("nameplateStacking", "1") end
            else
                Real.SetCVar("nameplateStacking", "0")
            end
            if exists("nameplateAllowOverlap") and Real.GetCVar("nameplateAllowOverlap") ~= "1" then Real.SetCVar("nameplateAllowOverlap", "1") end
            return true
        end
        if exists("nameplateAllowOverlap") then return Real.SetCVar("nameplateAllowOverlap", on and "0" or "1") end
    end
    ns.ModStacking = modStacking
    -- cvar names are not case sensitive (Plater sets "nameplateShowFriendlyNpcs" and reads "...NPCs")
    local ALIASES_LOWER, DEFAULTS_LOWER = {}, {}
    for name, alias in pairs(ALIASES) do ALIASES_LOWER[strlower(name)] = alias end
    for name, v in pairs(FAKE_DEFAULTS) do DEFAULTS_LOWER[strlower(name)] = v end
    local function aliasOf(k) return ALIASES[k] or (type(k) == "string" and ALIASES_LOWER[strlower(k)]) or nil end
    local function fakeKey(k) return type(k) == "string" and strlower(k) or k end
    local function fakeDefault(k) return FAKE_DEFAULTS[k] or DEFAULTS_LOWER[fakeKey(k)] end
    O.GetCVar = function(k)
        if ns.CVarReads then ns.CVarReads[#ns.CVarReads + 1] = k end
        local v = Real.GetCVar(k)
        if v ~= nil then return v end
        if isMotion(k) then
            v = getMotion()
            if v ~= nil then return v end
        end
        local alias = aliasOf(k)
        if alias then
            if type(alias) == "table" then
                v = Real.GetCVar(alias[1])
                if v ~= nil and alias.invert then v = (v == "1") and "0" or "1" end
            else
                v = Real.GetCVar(alias)
            end
            if v ~= nil then return v end
        end
        v = fake[fakeKey(k)]
        if v == nil then v = fakeDefault(k) end
        -- a setting this client does not have (the options bound to it are left out of the menus)
        ns.FakeCVarRead = k
        return v
    end
    -- the V and Shift-V state: the client keeps it apart from the cvar, set both
    local TOGGLES = {
        nameplateShowEnemies = { "ShowNameplates", "HideNameplates" },
        nameplateShowFriends = { "ShowFriendNameplates", "HideFriendNameplates" },
    }
    O.SetCVar = function(k, v)
        if v == nil then return end
        if type(v) == "boolean" then v = v and "1" or "0" end
        local alias = aliasOf(k)
        local toggle = TOGGLES[k] or (type(alias) == "string" and TOGGLES[alias])
        if toggle and not InCombatLockdown() then
            local f = _G[tostring(v) == "1" and toggle[1] or toggle[2]]
            if type(f) == "function" then pcall(f) end
        end
        if exists(k) then return Real.SetCVar(k, v) end
        if isMotion(k) and (modStacking() or exists("nameplateAllowOverlap")) then return setMotion(v) end
        -- Plater sets the retail "non-selected alpha" to -1 at every login (a retail switch); here that name
        -- stands for the client mod's alpha of the plates other than the target (0 to 1): not passed on
        if alias == "nameplateNonTargetAlpha" and (tonumber(v) or 0) < 0 then
            fake[fakeKey(k)] = tostring(v)
            return true
        end
        if alias then
            if type(alias) == "table" then
                if alias.invert then v = (tostring(v) == "1") and "0" or "1" end
                if exists(alias[1]) then return Real.SetCVar(alias[1], v) end
            elseif exists(alias) then
                return Real.SetCVar(alias, v)
            end
        end
        fake[fakeKey(k)] = tostring(v)
        return true
    end
    ns.CVarExists = function(k)
        if exists(k) then return true end
        local alias = aliasOf(k)
        if type(alias) == "table" then return exists(alias[1]) end
        return alias ~= nil and exists(alias)
    end
    -- click-through plates: the 3.3.5 client takes the clicks on its plates itself (turning the mouse off on a
    -- plate frame does not let them through), so friendly click-through is not offered
    ns.FriendlyClickThroughSupported = function() return false end
    O.GetCVarBool = function(k) local v = O.GetCVar(k) return v == "1" or v == 1 or nil end
    -- the 3.3.5 GetCVarDefault raises an error for a CVar the client does not have
    local function realDefault(k)
        if type(k) ~= "string" or not exists(k) or not Real.GetCVarDefault then return nil end
        local ok, v = pcall(Real.GetCVarDefault, k)
        if ok then return v end
    end
    O.GetCVarDefault = function(k) return realDefault(k) or fakeDefault(k) or fake[fakeKey(k)] end
    O.GetCVarNumberOrDefault = function(k) return tonumber(O.GetCVar(k)) or tonumber(O.GetCVarDefault(k)) or 0 end
    O.SetCVarToDefault = function(k) local d = realDefault(k) if d then Real.SetCVar(k, d) end end
    O.GetCVarInfo = function(k)
        local v = O.GetCVar(k)
        if v == nil then return nil end
        -- Plater uses the second value as the view distance slider maximum
        if k == "nameplateMaxDistance" and exists("nameplateDistance") then return v, 60, false, false, false end
        return v, O.GetCVarDefault(k), false, false, false
    end
    O.C_CVar = {
        GetCVar = O.GetCVar,
        SetCVar = O.SetCVar,
        GetCVarBool = O.GetCVarBool,
        GetCVarDefault = O.GetCVarDefault,
        RegisterCVar = function(k, v) if not exists(k) and fake[fakeKey(k)] == nil then fake[fakeKey(k)] = v ~= nil and tostring(v) or nil end end,
        GetCVarInfo = O.GetCVarInfo,
        SetCVarBitfield = noop,
        GetCVarBitfield = returnFalse,
    }
    ns.FakeCVars = fake
end

---------------------------------------------------------------------------
-- Group / player
---------------------------------------------------------------------------
O.IsInRaid = function() return GetNumRaidMembers() > 0 end
O.IsInGroup = function() return GetNumRaidMembers() > 0 or GetNumPartyMembers() > 0 end
O.GetNumSubgroupMembers = function() return GetNumPartyMembers() end
O.GetNumGroupMembers = function()
    local raid = GetNumRaidMembers()
    if raid > 0 then return raid end
    local party = GetNumPartyMembers()
    if party > 0 then return party + 1 end
    return 0
end
O.UnitIsGroupLeader = function(unit)
    if unit == "player" then return IsPartyLeader() or IsRaidLeader() end
    return UnitIsPartyLeader and UnitIsPartyLeader(unit) or false
end
O.UnitIsGroupAssistant = function(unit) return UnitIsRaidOfficer and UnitIsRaidOfficer(unit) or false end
O.IsInInstance = _G.IsInInstance
O.GetSpecialization = function() return GetActiveTalentGroup and GetActiveTalentGroup() or 1 end
O.GetNumSpecializations = function() return 3 end
O.GetSpecializationRole = returnNil
O.GetSpecializationInfo = returnNil
-- these take nameplate tokens too: they go through the token-aware unit functions (O.*, set up by NamePlates.lua)
O.UnitEffectiveLevel = function(unit) return (O.UnitLevel or UnitLevel)(unit) end
O.UnitIsTapDenied = function(unit)
    if not (O.UnitIsTapped or Real.UnitIsTapped)(unit) then return false end
    return not (O.UnitIsTappedByPlayer or Real.UnitIsTappedByPlayer)(unit)
end
-- the client's "Names" interface options (3.3.5 keeps them in these CVars)
O.UnitShouldDisplayName = function(unit)
    local function on(cvar) local v = Real.GetCVar(cvar) return v == nil or v == "1" end
    if (O.UnitIsPlayer or UnitIsPlayer)(unit) then
        if (O.UnitIsUnit or UnitIsUnit)(unit, "player") then return on("UnitNameOwn") end
        if (O.UnitIsFriend or UnitIsFriend)("player", unit) then return on("UnitNameFriendlyPlayerName") end
        return on("UnitNameEnemyPlayerName")
    end
    return on("UnitNameNPC")
end
O.UnitGetTotalAbsorbs = returnZero
O.UnitGetTotalHealAbsorbs = returnZero
O.UnitGetIncomingHeals = _G.UnitGetIncomingHeals or returnZero
O.UnitIsQuestBoss = returnFalse
O.UnitIsBattlePet = returnFalse
O.UnitIsBattlePetCompanion = returnFalse
O.UnitIsWildBattlePet = returnFalse
O.UnitNameplateShowsWidgetsOnly = returnFalse
O.UnitIsOtherPlayersPet = returnFalse
O.UnitIsOwnerOrControllerOfUnit = returnFalse
O.UnitHasPowerType = nil
O.UnitPartialPower = returnZero
O.UnitPowerBarID = returnZero
O.UnitPowerDisplayMod = function() return 1 end
O.UnitIsGameObject = returnFalse
O.UnitInPartyIsAI = returnFalse
O.UnitPhaseReason = returnNil
O.UnitInPhase = function() return true end
O.UnitIsMercenary = returnFalse
O.UnitHasIncomingResurrection = returnFalse
O.UnitPosition = returnNil
O.UnitSpellTargetName = nil
O.UnitSpellTargetClass = nil
O.UnitHealthMissing = function(unit) return (O.UnitHealthMax or UnitHealthMax)(unit) - (O.UnitHealth or UnitHealth)(unit) end
O.UnitHealthPercent = nil
O.UnitPowerMissing = function(unit, t) return (O.UnitPowerMax or UnitPowerMax)(unit, t) - (O.UnitPower or UnitPower)(unit, t) end
O.UnitPowerPercent = nil
O.GetUnitChargedPowerPoints = returnNil
-- the screen size is read again after a display change (and at most every 5 s): pixel snapping asks for it
-- on every bar update
do
    local screenW, screenH, readAt
    local function read()
        local w, h = strmatch(Real.GetCVar("gxResolution") or "", "(%d+)x(%d+)")
        screenW, screenH = tonumber(w) or GetScreenWidth(), tonumber(h) or GetScreenHeight()
        readAt = GetTime()
    end
    local watch = Real.CreateFrame("Frame")
    for _, e in ipairs({ "DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED", "CVAR_UPDATE", "PLAYER_ENTERING_WORLD" }) do pcall(watch.RegisterEvent, watch, e) end
    watch:SetScript("OnEvent", function() readAt = nil end)
    O.GetPhysicalScreenSize = function()
        if not readAt or GetTime() - readAt > 5 then read() end
        return screenW, screenH
    end
end
O.GetShapeshiftFormID = _G.GetShapeshiftFormID or returnNil
O.IsPlayerSpell = function(id) return IsSpellKnown(id) end
O.IsSpellKnownOrOverridesKnown = function(id) return IsSpellKnown(id) end
O.GetOverrideSpell = function(id) return id end
O.GetSpellBaseCooldown = returnNil
O.GetSpellCharges = returnNil
O.GetArenaOpponentSpec = returnNil
O.GetNumArenaOpponentSpecs = returnZero
O.GetPvpTalentInfoByID = returnNil
O.GetTalentInfoByID = returnNil
O.GetSpecializationInfoForClassID = returnNil
O.GetNumSpecializationsForClassID = returnZero
O.GetSpecializationInfoByID = returnNil
O.GetTalentGroupRole = nil
O.FlashClientIcon = _G.FlashClientIcon or noop
O.StopSound = _G.StopSound or noop
O.GetFlyoutInfo = returnNil
O.GetFlyoutSlotInfo = returnNil
O.IsEquippedItemType = _G.IsEquippedItemType or returnFalse

-- class info
do
    local classes = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "DEATHKNIGHT", "SHAMAN", "MAGE", "WARLOCK", "MONK", "DRUID" }
    local classIDs = {}
    for i, c in ipairs(classes) do classIDs[c] = i end
    O.GetNumClasses = function() return 11 end
    O.GetClassInfo = function(id)
        local file = classes[id]
        if not file or file == "MONK" then return nil end
        local name = _G.LOCALIZED_CLASS_NAMES_MALE and _G.LOCALIZED_CLASS_NAMES_MALE[file] or file
        return name, file, id
    end
    O.UnitClassBase = function(unit) local _, file = (O.UnitClass or UnitClass)(unit) return file, classIDs[file] end
    O.UnitClass = function(unit)
        local name, file = Real.UnitClass(unit)
        return name, file, file and classIDs[file]
    end
    ns.ClassIDs = classIDs
end

---------------------------------------------------------------------------
-- Spells: the Wrath Classic return order Plater is written for
---------------------------------------------------------------------------
do
    local realGetSpellInfo = Real.GetSpellInfo
    local nameToID = {}        -- spell name -> highest known id (filled as spells are seen)
    ns.SpellNameToID = nameToID

    -- 3.3.5: name, rank, icon, powerCost, isFunnel, powerType, castTime, minRange, maxRange
    -- Classic: name, rank, icon, castTime, minRange, maxRange, spellId
    O.GetSpellInfo = function(spell)
        if spell == nil then return nil end
        local name, rank, icon, _, _, _, castTime, minRange, maxRange = realGetSpellInfo(spell)
        if not name then return nil end
        local id = type(spell) == "number" and spell or tonumber(spell) or nameToID[name]
        if id and type(spell) == "number" then nameToID[name] = nameToID[name] or id end
        return name, rank, icon, castTime, minRange, maxRange, id, icon
    end
    ns.RememberSpell = function(name, id) if name and id and not nameToID[name] then nameToID[name] = id end end

    O.GetSpellTexture = function(spell, book)
        if book then return Real.GetSpellTexture(spell, book) end
        local _, _, icon = realGetSpellInfo(spell)
        return icon
    end
    O.GetSpellName = _G.GetSpellName
    O.GetSpellLink = function(spell, book) return Real.GetSpellLink(spell, book) end

    local function spellInfoTable(spell)
        local name, rank, icon, castTime, minRange, maxRange, id = O.GetSpellInfo(spell)
        if not name then return nil end
        return { name = name, iconID = icon, originalIconID = icon, castTime = castTime or 0, minRange = minRange or 0, maxRange = maxRange or 0, spellID = id or 0, rank = rank }
    end
    O.C_Spell = {
        GetSpellInfo = spellInfoTable,
        GetSpellName = function(spell) return (realGetSpellInfo(spell)) end,
        GetSpellTexture = function(spell) local _, _, icon = realGetSpellInfo(spell) return icon, icon end,
        GetSpellLink = function(spell) return Real.GetSpellLink(spell) end,
        DoesSpellExist = function(spell) return realGetSpellInfo(spell) ~= nil end,
        IsSpellPassive = function(spell) return IsPassiveSpell and IsPassiveSpell(spell) or false end,
        GetSpellCooldown = function(spell)
            -- 3.3.5 reads a number as a spellbook slot: ids go by name
            if type(spell) == "number" then spell = realGetSpellInfo(spell) if not spell then return nil end end
            local start, duration, enabled = GetSpellCooldown(spell)
            if not start then return nil end
            return { startTime = start, duration = duration, isEnabled = enabled == 1, modRate = 1 }
        end,
        GetSpellCharges = returnNil,
        IsSpellInRange = function(spell, unit)
            local name = type(spell) == "number" and realGetSpellInfo(spell) or spell
            local r = IsSpellInRange(name, unit)
            if r == nil then return nil end
            return r == 1
        end,
        GetOverrideSpell = function(id) return id end,
        GetSpellDescription = function() return "" end,
        GetSpellSubtext = function(spell) return (select(2, realGetSpellInfo(spell))) end,
        IsSpellUsable = function(spell)
            if type(spell) == "number" then spell = realGetSpellInfo(spell) if not spell then return false end end
            return IsUsableSpell(spell)
        end,
        RequestLoadSpellData = noop,
    }
end

---------------------------------------------------------------------------
-- Auras: Wrath Classic return order
---------------------------------------------------------------------------
do
    -- 3.3.5:   name, rank, icon, count, debuffType, duration, expirationTime, caster, isStealable, shouldConsolidate, spellId
    -- Classic: name, icon, count, debuffType, duration, expirationTime, source, isStealable, nameplateShowPersonal, spellId,
    --          canApplyAura, isBossDebuff, castByPlayer, nameplateShowAll, timeMod
    local function convert(name, rank, icon, count, debuffType, duration, expirationTime, caster, isStealable, _, spellId)
        if not name then return nil end
        ns.RememberSpell(name, spellId)
        local byPlayer = caster == "player" or caster == "pet" or caster == "vehicle"
        return name, icon, count, debuffType, duration, expirationTime, caster, isStealable == 1 or isStealable == true, false, spellId,
            byPlayer, false, byPlayer, false, 1
    end
    ns.ConvertAura = convert
    O.UnitAura = function(unit, index, filter) return convert(ns.UnitAura(unit, index, filter)) end
    O.UnitBuff = function(unit, index, filter) return convert(ns.UnitBuff(unit, index, filter)) end
    O.UnitDebuff = function(unit, index, filter) return convert(ns.UnitDebuff(unit, index, filter)) end
    -- these three are replaced by the nameplate layer (to answer for nameplate tokens)
    ns.UnitAura, ns.UnitBuff, ns.UnitDebuff = Real.UnitAura, Real.UnitBuff, Real.UnitDebuff

    -- aura points (tooltip values) are not known on 3.3.5: every aura shares one empty list that ignores writes
    local NO_POINTS = setmetatable({}, { __newindex = function() end })
    -- every field of an aura table, also the ones that can be nil (a table filled again must lose old values)
    local AURA_FIELDS = { "name", "icon", "applications", "dispelName", "duration", "expirationTime", "sourceUnit", "isStealable",
        "spellId", "canApplyAura", "isBossAura", "isFromPlayerOrPlayerPet", "isHarmful", "isHelpful", "nameplateShowAll",
        "nameplateShowPersonal", "timeMod", "points", "auraInstanceID" }
    -- fills t (or a new table) with aura #index of the unit
    local function fillAura(t, unit, index, filter)
        local name, icon, count, debuffType, duration, expirationTime, source, isStealable, _, spellId, canApply, isBoss, byPlayer = O.UnitAura(unit, index, filter)
        if not name then return nil end
        local harmful = filter and filter:find("HARMFUL") and true or false
        t = t or {}
        t.name, t.icon, t.applications, t.dispelName, t.duration, t.expirationTime = name, icon, count or 0, debuffType, duration or 0, expirationTime or 0
        t.sourceUnit, t.isStealable, t.spellId, t.canApplyAura, t.isBossAura, t.isFromPlayerOrPlayerPet = source, isStealable, spellId, canApply, isBoss, byPlayer
        t.isHarmful, t.isHelpful, t.nameplateShowAll, t.nameplateShowPersonal, t.timeMod, t.points = harmful, not harmful, false, false, 1, NO_POINTS
        t.auraInstanceID = nil
        return t
    end
    local function auraTable(unit, index, filter) return fillAura(nil, unit, index, filter) end
    ns.AuraTable = auraTable

    -- C_UnitAuras on top of UnitAura: slots are indexes (harmful ones offset by 1000) and every aura
    -- gets an auraInstanceID that stays the same while the aura is on the unit
    local HARMFUL_OFFSET = 1000
    local idMaps = {}           -- unit key -> { auraKey -> auraInstanceID }
    local nextInstanceID = 0
    -- unit key -> { time, unit, valid, list, byID, bySlot, pool, public }. The tables of a unit are kept and
    -- filled again on the next scan: a 25-man boss with 40 auras that change many times a second made
    -- megabytes of garbage per second when every scan built new ones.
    local scanCache = {}
    local DISPELS = {
        PRIEST = { Magic = true, Disease = true }, PALADIN = { Magic = true, Poison = true, Disease = true },
        SHAMAN = { Poison = true, Disease = true, Curse = true }, DRUID = { Curse = true, Poison = true },
        MAGE = { Curse = true }, WARLOCK = { Magic = true },
    }
    local function unitKey(unit)
        local g = O.UnitGUID and O.UnitGUID(unit) or UnitGUID(unit)
        return g or unit
    end
    local occurrences, seenScratch = {}, {}
    local function scanKind(unit, key, kind, c, seen)
        local map = idMaps[key]
        local list, byID, bySlot, pool = c.list, c.byID, c.bySlot, c.pool
        wipe(occurrences)
        local i = 1
        while true do
            local reuse = pool[#pool]
            local a = fillAura(reuse, unit, i, kind)
            if not a then break end
            if reuse then pool[#pool] = nil end
            local caster = a.sourceUnit and (O.UnitGUID and O.UnitGUID(a.sourceUnit) or a.sourceUnit) or "?"
            local base = kind .. ":" .. tostring(a.spellId or a.name) .. ":" .. tostring(caster)
            local n = (occurrences[base] or 0) + 1
            occurrences[base] = n
            local k = base .. ":" .. n
            local id = map[k]
            if not id then nextInstanceID = nextInstanceID + 1 id = nextInstanceID map[k] = id end
            seen[k] = true
            a.auraInstanceID = id
            a.__slot = (kind == "HARMFUL" and HARMFUL_OFFSET or 0) + i
            a.__index = i
            list[#list + 1] = a
            byID[id] = a
            bySlot[a.__slot] = a
            i = i + 1
        end
    end
    local function scan(unit)
        local key = unitKey(unit)
        local now = GetTime()
        local c = scanCache[key]
        if c and c.valid and c.time == now and c.unit == unit then return c end
        if not c then
            c = { list = {}, byID = {}, bySlot = {}, pool = {}, public = {} }
            scanCache[key] = c
        end
        -- the aura tables of the last scan are filled again
        local list, pool = c.list, c.pool
        for i = #list, 1, -1 do pool[#pool + 1] = list[i] list[i] = nil end
        wipe(c.byID) wipe(c.bySlot)
        idMaps[key] = idMaps[key] or {}
        local seen = seenScratch
        wipe(seen)
        scanKind(unit, key, "HELPFUL", c, seen)
        scanKind(unit, key, "HARMFUL", c, seen)
        local map = idMaps[key]
        for k in pairs(map) do if not seen[k] then map[k] = nil end end
        if not next(map) then idMaps[key] = nil end
        -- auras gone from the unit: their tables handed out are not kept
        local public, byID = c.public, c.byID
        for id in pairs(public) do if not byID[id] then public[id] = nil end end
        c.time, c.unit, c.valid = now, unit, true
        return c
    end
    -- GetTime() does not change within a frame: an aura change in the same frame as an earlier
    -- scan must not return the earlier result
    ns.InvalidateAuraScan = function(key)
        if key then
            local c = scanCache[key]
            if c then c.valid = false end
        else
            for _, c in pairs(scanCache) do c.valid = false end
        end
    end
    local auraWatch = Real.CreateFrame("Frame")
    auraWatch:RegisterEvent("UNIT_AURA")
    auraWatch:SetScript("OnEvent", function(_, _, unit)
        if type(unit) == "string" then
            local c = scanCache[unitKey(unit)]
            if c then c.valid = false end
            c = scanCache[unit]
            if c then c.valid = false end
        end
    end)
    -- frees the maps of units gone from view
    local cleaner = Real.CreateFrame("Frame")
    local elapsedClean = 0
    cleaner:SetScript("OnUpdate", function(_, e)
        elapsedClean = elapsedClean + e
        if elapsedClean < 30 then return end
        elapsedClean = 0
        local now = GetTime()
        for k, c in pairs(scanCache) do if now - (c.time or 0) > 60 then scanCache[k] = nil idMaps[k] = nil end end
    end)
    -- the aura table handed out for an aura: one per aura while it stays on the unit, filled again on each
    -- call. Plater keeps these in its aura cache; a new copy on every call was garbage on the next update.
    local function publicAura(c, a)
        if not a then return nil end
        local id = a.auraInstanceID
        local p = c.public[id]
        if not p then p = {} c.public[id] = p end
        for i = 1, #AURA_FIELDS do local f = AURA_FIELDS[i] p[f] = a[f] end
        return p
    end

    local upperFilter = setmetatable({}, { __index = function(t, k) local v = strupper(k) t[k] = v return v end })
    local function passes(a, filter)
        if not filter or filter == "" then return true end
        local f = upperFilter[filter]
        if strfind(f, "HARMFUL", 1, true) and not a.isHarmful then return false end
        if strfind(f, "HELPFUL", 1, true) and not a.isHelpful then return false end
        if strfind(f, "PLAYER", 1, true) and not strfind(f, "RAID_PLAYER", 1, true) and not a.isFromPlayerOrPlayerPet then return false end
        if strfind(f, "RAID", 1, true) then
            local _, class = UnitClass("player")
            if a.isHarmful then
                local d = DISPELS[class]
                if not (d and a.dispelName and d[a.dispelName]) then return false end
            elseif not a.isFromPlayerOrPlayerPet then
                return false
            end
        end
        return true
    end

    local slotScratch = {}
    local function copy(a)
        if not a then return nil end
        local r = {}
        for k, v in pairs(a) do if k ~= "__slot" and k ~= "__index" then r[k] = v end end
        return r
    end

    O.C_UnitAuras = {
        GetAuraSlots = function(unit, filter, maxSlots, continuationToken)
            local c = scan(unit)
            local out, n = slotScratch, 0
            for _, a in ipairs(c.list) do
                if passes(a, filter) then
                    n = n + 1
                    out[n] = a.__slot
                    if maxSlots and n >= maxSlots then break end
                end
            end
            return nil, unpack(out, 1, n)
        end,
        GetAuraDataBySlot = function(unit, slot)
            if type(slot) ~= "number" then return nil end
            local c = scan(unit)
            return publicAura(c, c.bySlot[slot])
        end,
        GetAuraDataByAuraInstanceID = function(unit, id)
            local c = scan(unit)
            return publicAura(c, c.byID[id])
        end,
        GetAuraDataByIndex = function(unit, index, filter)
            local i = 0
            for _, a in ipairs(scan(unit).list) do
                if passes(a, filter or "HELPFUL") then
                    i = i + 1
                    if i == index then return copy(a) end
                end
            end
            return nil
        end,
        GetBuffDataByIndex = function(unit, index, filter) return O.C_UnitAuras.GetAuraDataByIndex(unit, index, "HELPFUL" .. (filter and ("|" .. filter) or "")) end,
        GetDebuffDataByIndex = function(unit, index, filter) return O.C_UnitAuras.GetAuraDataByIndex(unit, index, "HARMFUL" .. (filter and ("|" .. filter) or "")) end,
        GetAuraDataBySpellName = function(unit, name, filter)
            for _, a in ipairs(scan(unit).list) do if a.name == name and passes(a, filter) then return copy(a) end end
            return nil
        end,
        GetPlayerAuraBySpellID = function(spellId)
            for _, a in ipairs(scan("player").list) do if a.spellId == spellId then return copy(a) end end
            return nil
        end,
        IsAuraFilteredOutByInstanceID = function(unit, id, filter)
            local a = scan(unit).byID[id]
            if not a then return true end
            return not passes(a, filter)
        end,
        GetCooldownAuraBySpellID = function() return nil end,
        AddPrivateAuraAnchor = function() return nil end,
        RemovePrivateAuraAnchor = function() end,
        AddPrivateAuraAppliedSound = function() return nil end,
        RemovePrivateAuraAppliedSound = function() end,
        SetPrivateWarningTextAnchor = function() end,
        WantsAlteredForm = function() return false end,
    }
    ns.ScanAuras = scan
    O.AuraUtil = {
        ForEachAura = function(unit, filter, maxCount, func, usePackedAura)
            local i = 1
            while true do
                if usePackedAura then
                    local a = auraTable(unit, i, filter)
                    if not a then break end
                    if func(a) then break end
                else
                    local r = { O.UnitAura(unit, i, filter) }
                    if not r[1] then break end
                    if func(unpack(r)) then break end
                end
                i = i + 1
                if maxCount and i > maxCount then break end
            end
        end,
        UnpackAuraData = function(a)
            if not a then return nil end
            return a.name, a.icon, a.applications, a.dispelName, a.duration, a.expirationTime, a.sourceUnit, a.isStealable,
                a.nameplateShowPersonal, a.spellId, a.canApplyAura, a.isBossAura, a.isFromPlayerOrPlayerPet, a.nameplateShowAll, a.timeMod
        end,
        AuraUpdateChangedType = { None = 1, Debuff = 2, Buff = 3, Dispel = 4 },
        DispellableDebuffTypes = { Magic = true, Curse = true, Disease = true, Poison = true },
        FindAuraByName = function(name, unit, filter)
            local i = 1
            while true do
                local r = { O.UnitAura(unit, i, filter) }
                if not r[1] then return nil end
                if r[1] == name then return unpack(r) end
                i = i + 1
            end
        end,
    }
end

---------------------------------------------------------------------------
-- Casts: Wrath Classic return order
---------------------------------------------------------------------------
do
    -- 3.3.5:   name, subText, text, texture, startMS, endMS, isTradeSkill, castID, notInterruptible
    -- Classic: name, text, texture, startMS, endMS, isTradeSkill, castID, notInterruptible, spellId
    local function spellIdFor(name)
        return ns.SpellNameToID[name]
    end
    ns.SpellIdForCast = spellIdFor
    O.UnitCastingInfo = function(unit)
        local name, _, text, texture, startMS, endMS, isTradeSkill, castID, notInterruptible = ns.UnitCastingInfo(unit)
        if not name then return nil end
        return name, text, texture, startMS, endMS, isTradeSkill, castID, notInterruptible and true or false, ns.CastSpellID(unit, name)
    end
    -- 3.3.5:   name, subText, text, texture, startMS, endMS, isTradeSkill, notInterruptible
    -- Classic: name, text, texture, startMS, endMS, isTradeSkill, notInterruptible, spellId
    O.UnitChannelInfo = function(unit)
        local name, _, text, texture, startMS, endMS, isTradeSkill, notInterruptible = ns.UnitChannelInfo(unit)
        if not name then return nil end
        return name, text, texture, startMS, endMS, isTradeSkill, notInterruptible and true or false, ns.CastSpellID(unit, name)
    end
    O.CastingInfo = function() return O.UnitCastingInfo("player") end
    O.ChannelInfo = function() return O.UnitChannelInfo("player") end
    ns.UnitCastingInfo, ns.UnitChannelInfo = Real.UnitCastingInfo, Real.UnitChannelInfo
    ns.CastSpellID = function(unit, name) return spellIdFor(name) end
end

---------------------------------------------------------------------------
-- Combat log: CombatLogGetCurrentEventInfo
---------------------------------------------------------------------------
do
    -- 3.3.5 passes: timestamp, event, srcGUID, srcName, srcFlags, dstGUID, dstName, dstFlags, ...
    -- retail:       timestamp, event, hideCaster, srcGUID, srcName, srcFlags, srcRaidFlags, dstGUID, dstName, dstFlags, dstRaidFlags, ...
    local current = {}
    local n = 0
    -- one event is copied once (this runs for every combat log event): the 3.3.5 events have up to 20
    -- values, the named parameters cover them and anything longer is copied from the rest
    local function fill(count, timestamp, event, srcGUID, srcName, srcFlags, dstGUID, dstName, dstFlags,
                        a9, a10, a11, a12, a13, a14, a15, a16, a17, a18, a19, a20, a21, a22, a23, a24, ...)
        local old = n
        n = count + 3
        current[1], current[2], current[3], current[4], current[5], current[6], current[7] = timestamp, event, false, srcGUID, srcName, srcFlags, 0
        current[8], current[9], current[10], current[11] = dstGUID, dstName, dstFlags, 0
        current[12], current[13], current[14], current[15], current[16], current[17], current[18], current[19] = a9, a10, a11, a12, a13, a14, a15, a16
        current[20], current[21], current[22], current[23], current[24], current[25], current[26], current[27] = a17, a18, a19, a20, a21, a22, a23, a24
        if count > 24 then
            for i = 1, count - 24 do current[27 + i] = (select(i, ...)) end
        end
        for i = n + 1, old do current[i] = nil end
        for i = n + 1, 27 do current[i] = nil end
        -- spell ids of the events teach the name -> id table
        if type(a9) == "number" and type(event) == "string" then
            local prefix = strsub(event, 1, 5)
            if prefix == "SPELL" or prefix == "RANGE" then ns.RememberSpell(a10, a9) end
        end
    end
    function ns.SetCurrentCombatLogEvent(...)
        return fill(select("#", ...), ...)
    end
    O.CombatLogGetCurrentEventInfo = function() return unpack(current, 1, n) end
    O.CombatLog_Object_IsA = _G.CombatLog_Object_IsA
end

---------------------------------------------------------------------------
-- Misc namespaces
---------------------------------------------------------------------------
O.C_AddOns = {
    GetAddOnMetadata = function(a, k) return GetAddOnMetadata(a, k) end,
    IsAddOnLoaded = function(a) local l = IsAddOnLoaded(a) return l and true or false, l and true or false end,
    LoadAddOn = function(a) return LoadAddOn(a) end,
    GetNumAddOns = function() return GetNumAddOns() end,
    GetAddOnInfo = function(a) return GetAddOnInfo(a) end,
    EnableAddOn = function(a) return EnableAddOn(a) end,
    DisableAddOn = function(a) return DisableAddOn(a) end,
    GetAddOnEnableState = function(a) return IsAddOnLoaded(a) and 2 or 0 end,
    DoesAddOnExist = function(a) return GetAddOnInfo(a) ~= nil end,
    IsAddOnLoadOnDemand = function(a) return IsAddOnLoadOnDemand(a) end,
}
O.GetAddOnMetadata = _G.GetAddOnMetadata
O.C_AddOnProfiler = nil
O.C_Texture = { GetAtlasInfo = function(atlas) return ns.GetAtlasInfo and ns.GetAtlasInfo(atlas) end }
O.C_Map = {
    GetBestMapForUnit = returnNil,
    GetMapInfo = returnNil,
    GetPlayerMapPosition = returnNil,
}
O.C_PvP = {
    IsWarModeDesired = returnFalse, IsWarModeActive = returnFalse, IsPVPMap = returnFalse, IsBattleground = function() return select(2, IsInInstance()) == "pvp" end,
    IsArena = function() return select(2, IsInInstance()) == "arena" end, IsRatedMap = returnFalse, IsInBrawl = returnFalse, GetZonePVPInfo = function() return GetZonePVPInfo() end,
    IsSoloShuffle = returnFalse, IsInRatedMatchWithDeserterPenalty = returnFalse,
}
O.C_PlayerInfo = { IsPlayerInChromieTime = returnFalse, GetPlayerMythicPlusRatingSummary = returnNil, CanPlayerEnterChromieTime = returnFalse, IsPlayerNPERestricted = returnFalse }
O.C_ChallengeMode = { GetActiveKeystoneInfo = function() return 0, {}, false end, IsChallengeModeActive = returnFalse, GetActiveChallengeMapID = returnNil, GetAffixInfo = returnNil }
O.C_QuestLog = nil
O.C_TaskQuest = nil
O.C_TooltipInfo = nil
O.C_EncodingUtil = nil
O.C_XMLUtil = nil
O.C_Secrets = nil
O.C_CurveUtil = nil
O.C_DurationUtil = nil
O.C_StringUtil = nil
O.C_NamePlateManager = nil
O.C_GameRules = nil
O.C_EventUtils = { IsEventValid = function() return true end }
O.C_FriendList = {
    IsFriend = function(guid) return false end,
    GetNumFriends = function() return (GetNumFriends()) end,
    GetFriendInfoByIndex = function(i) local name, level, class, area, connected = GetFriendInfo(i) if name then return { name = name, level = level, className = class, area = area, connected = connected } end end,
    IsOnIgnoredList = returnFalse,
}
O.C_BattleNet = { GetFriendAccountInfo = returnNil, GetFriendNumGameAccounts = returnZero, GetFriendGameAccountInfo = returnNil }
O.C_CreatureInfo = { GetClassInfo = function(id) local name, file = O.GetClassInfo(id) if name then return { className = name, classFile = file, classID = id } end end, GetRaceInfo = returnNil }
O.C_AlliedRaces = nil
O.C_EncounterJournal = nil
O.C_RaidLocks = nil
O.C_ClassTalents = nil
O.C_Traits = nil
O.C_SpecializationInfo = nil
O.C_PaperDollInfo = { GetMinItemLevel = returnNil }
O.C_Container = {
    GetContainerNumSlots = function(b) return GetContainerNumSlots(b) end,
    GetContainerItemID = function(b, s) return GetContainerItemID and GetContainerItemID(b, s) end,
    GetContainerItemLink = function(b, s) return GetContainerItemLink(b, s) end,
    GetContainerItemInfo = function(b, s)
        local icon, count, locked, quality, readable, lootable, link = GetContainerItemInfo(b, s)
        if not icon then return nil end
        return { iconFileID = icon, stackCount = count, isLocked = locked, quality = quality, isReadable = readable, hasLoot = lootable, hyperlink = link }
    end,
}
O.C_Item = {
    GetItemInfo = function(item) return GetItemInfo(item) end,
    GetItemInfoInstant = function(item)
        local name, link, quality, ilvl, minLevel, itemType, subType, stack, equipLoc, icon = GetItemInfo(item)
        local id = type(item) == "number" and item or (link and tonumber(link:match("item:(%d+)")))
        return id, itemType, subType, equipLoc, icon
    end,
    GetItemIconByID = function(item) return GetItemIcon(item) end,
    GetItemNameByID = function(item) return (GetItemInfo(item)) end,
    GetItemCount = function(item, ...) return GetItemCount(item, ...) end,
    IsEquippedItemType = returnFalse,
    DoesItemExistByID = function(item) return GetItemInfo(item) ~= nil end,
    RequestLoadItemDataByID = noop,
    IsItemDataCachedByID = function(item) return GetItemInfo(item) ~= nil end,
    GetItemSpell = function(item) return GetItemSpell(item) end,
    IsItemInRange = function(item, unit)
        local r = (O.IsItemInRange or IsItemInRange)(item, unit)
        if r == 1 then return true elseif r == 0 then return false end
        return nil
    end,
}
O.GetItemInfoInstant = O.C_Item.GetItemInfoInstant
O.C_ChatInfo = {
    SendAddonMessage = function(prefix, msg, chatType, target)
        if chatType == "WHISPER" and not target then return false end
        Real.SendAddonMessage(prefix, msg, chatType, target)
        return true
    end,
    SendAddonMessageLogged = function(prefix, msg, chatType, target) Real.SendAddonMessage(prefix, msg, chatType, target) return true end,
    RegisterAddonMessagePrefix = function() return true end,
    IsAddonMessagePrefixRegistered = function() return true end,
    GetRegisteredAddonMessagePrefixes = function() return {} end,
    InChatMessagingLockdown = returnFalse,
}
O.RegisterAddonMessagePrefix = function() return true end
O.C_Minimap = { GetNumTrackingTypes = function() return GetNumTrackingTypes and GetNumTrackingTypes() or 0 end }
O.C_LossOfControl = { GetActiveLossOfControlDataCount = returnZero, GetActiveLossOfControlData = returnNil }
O.C_PetBattles = { IsInBattle = returnFalse }
O.C_Covenants = nil
O.C_Soulbinds = nil
O.C_MythicPlus = nil
O.C_ScenarioInfo = nil
O.C_SpellBook = nil
O.C_UI = { Reload = function() ReloadUI() end }
O.C_VoiceChat = nil
O.C_Navigation = nil
O.C_SuperTrack = nil
O.C_Calendar = nil
O.C_DateAndTime = nil
O.C_LFGInfo = nil
O.C_LFGList = nil
O.C_Social = nil
O.C_SocialRestrictions = nil
O.C_StorePublic = nil
O.C_VignetteInfo = nil
O.C_Garrison = nil
O.C_Club = nil
O.C_TradeSkillUI = nil

O.Enum = {
    PowerType = { Mana = 0, Rage = 1, Focus = 2, Energy = 3, ComboPoints = 4, Runes = 5, RunicPower = 6, SoulShards = 7, LunarPower = 8,
        HolyPower = 9, Alternate = 10, Maelstrom = 11, Chi = 12, Insanity = 13, ArcaneCharges = 16, Fury = 17, Pain = 18, Essence = 19 },
    SpellBookSpellBank = { Player = "spell", Pet = "pet" },
    SpellBookItemType = { None = 0, Spell = 1, FutureSpell = 2, PetAction = 3, Flyout = 4 },
    ItemQuality = { Poor = 0, Common = 1, Uncommon = 2, Rare = 3, Epic = 4, Legendary = 5, Artifact = 6, Heirloom = 7 },
    NamePlateType = { Friendly = 0, Enemy = 1 },
    NamePlateStackType = { Friendly = 0, Enemy = 1 },
}
O.Constants = { CurrencyConsts = {}, TraitConsts = {} }

-- power type constants that 3.3.5 does not define
O.SPELL_POWER_MANA = 0
O.SPELL_POWER_RAGE = 1
O.SPELL_POWER_FOCUS = 2
O.SPELL_POWER_ENERGY = 3
O.SPELL_POWER_COMBO_POINTS = 4
O.SPELL_POWER_RUNES = 5
O.SPELL_POWER_RUNIC_POWER = 6
O.SPELL_POWER_SOUL_SHARDS = 7
O.SPELL_POWER_LUNAR_POWER = 8
O.SPELL_POWER_HOLY_POWER = 9
O.SPELL_POWER_ALTERNATE_POWER = 10
O.SPELL_POWER_MAELSTROM = 11
O.SPELL_POWER_CHI = 12
O.SPELL_POWER_INSANITY = 13
O.SPELL_POWER_OBSOLETE = 14
O.SPELL_POWER_OBSOLETE2 = 15
O.SPELL_POWER_ARCANE_CHARGES = 16
O.SPELL_POWER_FURY = 17
O.SPELL_POWER_PAIN = 18
O.SPELL_POWER_ESSENCE = 19
O.ALTERNATE_POWER_INDEX = 10
O.SPEC_WARLOCK_DESTRUCTION = 3

O.DEBUFF_TYPE_MAGIC_COLOR = O.CreateColor(0.2, 0.6, 1, 1)
O.DEBUFF_TYPE_CURSE_COLOR = O.CreateColor(0.6, 0, 1, 1)
O.DEBUFF_TYPE_DISEASE_COLOR = O.CreateColor(0.6, 0.4, 0, 1)
O.DEBUFF_TYPE_POISON_COLOR = O.CreateColor(0, 0.6, 0, 1)
O.DEBUFF_TYPE_BLEED_COLOR = O.CreateColor(0.8, 0, 0, 1)
O.DEBUFF_TYPE_NONE_COLOR = O.CreateColor(0.8, 0, 0, 1)

O.GetDifficultyColor = function(level)
    local c = GetQuestDifficultyColor(level)
    return c
end
O.GetRelativeDifficultyColor = function(unitLevel, challengeLevel) return GetQuestDifficultyColor(challengeLevel) end
O.GetCreatureDifficultyColor = O.GetDifficultyColor

-- items
O.Item = nil
O.ItemLocationMixin = nil
O.PlayerLocationMixin = nil

---------------------------------------------------------------------------
-- hooksecurefunc: functions 3.3.5 does not have are skipped
---------------------------------------------------------------------------
do
    local realHook = _G.hooksecurefunc
    O.hooksecurefunc = function(a, b, c)
        if type(a) == "string" then
            if type(_G[a]) ~= "function" then return end
            return realHook(a, b)
        end
        if type(a) == "table" and type(a[b]) ~= "function" then return end
        return realHook(a, b, c)
    end
end

---------------------------------------------------------------------------
-- spell book (modern names)
---------------------------------------------------------------------------
O.GetSpellBookItemName = function(slot, book)
    if type(book) ~= "string" then book = book == 1 and "pet" or "spell" end
    return GetSpellName(slot, book)
end
O.GetSpellBookItemTexture = function(slot, book)
    if type(book) ~= "string" then book = book == 1 and "pet" or "spell" end
    return GetSpellTexture(slot, book)
end
O.GetSpellBookItemInfo = function(slot, book)
    if type(book) ~= "string" then book = book == 1 and "pet" or "spell" end
    local name = GetSpellName(slot, book)
    if not name then return nil end
    local link = GetSpellLink(slot, book)
    local id = link and tonumber(link:match("spell:(%d+)"))
    if id then ns.RememberSpell(name, id) end
    return "SPELL", id
end
O.HasPetSpells = _G.HasPetSpells
O.GetNumSpellTabs = _G.GetNumSpellTabs
O.GetSpellTabInfo = _G.GetSpellTabInfo
O.IsPassiveSpell = _G.IsPassiveSpell

---------------------------------------------------------------------------
-- object pools (FrameXML Pools.lua)
---------------------------------------------------------------------------
do
    local Pool = {}
    Pool.__index = Pool
    function Pool:Acquire()
        local obj = tremove(self.inactive)
        local isNew = false
        if not obj then obj = self.create(self) isNew = true end
        self.active[obj] = true
        self.numActive = self.numActive + 1
        if isNew and self.init then self.init(obj) end
        return obj, isNew
    end
    function Pool:Release(obj)
        if not self.active[obj] then return false end
        self.active[obj] = nil
        self.numActive = self.numActive - 1
        if self.reset then self.reset(self, obj) end
        tinsert(self.inactive, obj)
        return true
    end
    function Pool:ReleaseAll()
        for obj in pairs(self.active) do self:Release(obj) end
    end
    function Pool:EnumerateActive() return pairs(self.active) end
    function Pool:GetNextActive(current) return (next(self.active, current)) end
    function Pool:IsActive(obj) return self.active[obj] == true end
    function Pool:GetNumActive() return self.numActive end
    function Pool:EnumerateInactive() return ipairs(self.inactive) end
    function Pool:SetResetDisallowedIfNew() end
    local function hideAndClear(pool, obj) obj:Hide() if obj.ClearAllPoints then obj:ClearAllPoints() end end
    local function newPool(create, reset)
        return setmetatable({ create = create, reset = reset, active = {}, inactive = {}, numActive = 0 }, Pool)
    end
    O.CreateObjectPool = function(create, reset) return newPool(create, reset) end
    O.CreateUnsecuredObjectPool = O.CreateObjectPool
    O.CreateFramePool = function(frameType, parent, template, reset, forbidden, init)
        local p = newPool(function() return O.CreateFrame(frameType, nil, parent, template) end, reset or hideAndClear)
        p.init = init
        return p
    end
    O.CreateUnsecuredFramePool = O.CreateFramePool
    O.CreateTexturePool = function(parent, layer, subLayer, template, reset)
        return newPool(function() return parent:CreateTexture(nil, layer, template, subLayer) end, reset or hideAndClear)
    end
    O.CreateFontStringPool = function(parent, layer, subLayer, template, reset)
        return newPool(function() return parent:CreateFontString(nil, layer, template, subLayer) end, reset or hideAndClear)
    end
    O.Pool_HideAndClearAnchors = hideAndClear
    O.FramePool_HideAndClearAnchors = hideAndClear
    O.TexturePool_HideAndClearAnchors = hideAndClear
end

-- blizzard plate option tables (the modern default nameplates do not exist here)
O.TextureLoadingGroupMixin = {
    AddTexture = function(self, key) self.textures[key] = true end,
    RemoveTexture = function(self, key) self.textures[key] = nil end,
    IsEmpty = function(self) return next(self.textures) == nil end,
}
O.DefaultCompactNamePlateFrameSetUpOptions = {}
O.DefaultCompactNamePlateFriendlyFrameOptions = {}
O.DefaultCompactNamePlateEnemyFrameOptions = {}
O.DefaultCompactNamePlatePlayerFrameOptions = {}
O.NamePlateFriendlyFrameOptions = {}
O.NamePlateEnemyFrameOptions = {}

-- quest log in the order the classic clients return it
local RealGetQuestLogTitle = _G.GetQuestLogTitle
O.GetQuestLogTitle = function(index)
    local title, level, questTag, suggestedGroup, isHeader, isCollapsed, isComplete, isDaily, questID, displayQuestID = RealGetQuestLogTitle(index)
    return title, level, suggestedGroup, isHeader, isCollapsed, isComplete, isDaily and 2 or 1, questID, nil, displayQuestID
end
O.IsTargetLoose = returnFalse

-- "<quest title>", "<objective x/y>" lines for a unit, matched by name against the kill objectives of the quest log
do
    local killPattern
    function _G.PlaterCompat.QuestLinesForUnit(unitName, out)
        if type(unitName) ~= "string" or unitName == "" then return out end
        if not killPattern then
            killPattern = "^" .. gsub(gsub(QUEST_MONSTERS_KILLED or "%s slain: %d/%d", "([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"), "%%([sd])", function(c) return c == "s" and "(.+)" or "(%d+)" end) .. "$"
        end
        local n = #out
        for q = 1, GetNumQuestLogEntries() do
            local title, _, _, _, isHeader = RealGetQuestLogTitle(q)
            if title and not isHeader then
                local titleAdded = false
                for i = 1, GetNumQuestLeaderBoards(q) or 0 do
                    local text, kind = GetQuestLogLeaderBoard(i, q)
                    if text and kind == "monster" then
                        local mob, a, b = strmatch(text, killPattern)
                        if mob and (mob == unitName or strfind(mob, unitName, 1, true) == 1) then
                            if not titleAdded then n = n + 1 out[n] = title titleAdded = true end
                            n = n + 1 out[n] = a .. "/" .. b .. " " .. mob
                        end
                    end
                end
            end
        end
        return out
    end
end

-- ItemMixin subset
do
    local ItemProto = {}
    local mt = { __index = ItemProto }
    function ItemProto:GetItemID() return self.itemID end
    function ItemProto:IsItemEmpty() return not self.itemID end
    function ItemProto:IsItemDataCached() return self.itemID ~= nil and GetItemInfo(self.itemID) ~= nil end
    function ItemProto:GetItemName() return (GetItemInfo(self.itemID)) end
    function ItemProto:GetItemLink() return select(2, GetItemInfo(self.itemID)) end
    function ItemProto:GetItemIcon() return GetItemIcon(self.itemID) end
    function ItemProto:GetItemQuality() return select(3, GetItemInfo(self.itemID)) end
    function ItemProto:ContinueOnItemLoad(callback)
        if self:IsItemDataCached() then callback() return end
        local tries = 0
        local function poll()
            tries = tries + 1
            if self:IsItemDataCached() then callback() elseif tries < 20 then O.C_Timer.After(0.5, poll) end
        end
        GameTooltip:SetOwner(UIParent, "ANCHOR_NONE")
        pcall(GameTooltip.SetHyperlink, GameTooltip, "item:" .. self.itemID)
        GameTooltip:Hide()
        O.C_Timer.After(0.2, poll)
    end
    ItemProto.ContinueWithCancelOnItemLoad = function(self, cb) self:ContinueOnItemLoad(cb) return function() end end
    O.Item = {
        CreateFromItemID = function(_, id) return setmetatable({ itemID = tonumber(id) }, mt) end,
        CreateFromItemLink = function(_, link) return setmetatable({ itemID = link and tonumber(strmatch(link, "item:(%d+)")) }, mt) end,
    }
    O.ItemMixin = ItemProto
end

-- PixelUtil (sizes and offsets snapped to physical pixels)
do
    local P = {}
    function P.GetPixelToUIUnitFactor()
        local _, h = O.GetPhysicalScreenSize()
        return 768 / ((h and h > 0) and h or 768)
    end
    function P.GetNearestPixelSize(uiUnitSize, layoutScale, minPixels)
        uiUnitSize = uiUnitSize or 0
        if uiUnitSize == 0 and (not minPixels or minPixels == 0) then return 0 end
        layoutScale = (layoutScale and layoutScale > 0) and layoutScale or 1
        local factor = P.GetPixelToUIUnitFactor()
        local numPixels = O.Round((uiUnitSize * layoutScale) / factor)
        if minPixels then
            if uiUnitSize < 0 then
                if numPixels > -minPixels then numPixels = -minPixels end
            elseif numPixels < minPixels then
                numPixels = minPixels
            end
        end
        return numPixels * factor / layoutScale
    end
    local function scaleOf(region) return region.GetEffectiveScale and region:GetEffectiveScale() or 1 end
    function P.SetWidth(region, width, minPixels) region:SetWidth(P.GetNearestPixelSize(width, scaleOf(region), minPixels)) end
    function P.SetHeight(region, height, minPixels) region:SetHeight(P.GetNearestPixelSize(height, scaleOf(region), minPixels)) end
    function P.SetSize(region, width, height, minW, minH) P.SetWidth(region, width, minW) P.SetHeight(region, height, minH) end
    function P.SetPoint(region, point, relativeTo, relativePoint, offsetX, offsetY, minX, minY)
        local s = scaleOf(region)
        region:SetPoint(point, relativeTo, relativePoint, P.GetNearestPixelSize(offsetX, s, minX), P.GetNearestPixelSize(offsetY, s, minY))
    end
    function P.SetStatusBarValue(bar, value)
        local width = bar:GetWidth()
        if width and width > 0 then
            local lo, hi = bar:GetMinMaxValues()
            local percent = O.ClampedPercentageBetween(value, lo, hi)
            if percent == 0 or percent == 1 then
                bar:SetValue(value)
            else
                local numPixels = P.GetNearestPixelSize(width * percent, scaleOf(bar))
                bar:SetValue(O.Lerp(lo, hi, numPixels / width))
            end
        else
            bar:SetValue(value)
        end
    end
    function P.ConvertPixelsToUI(pixels, frameScale)
        local _, h = O.GetPhysicalScreenSize()
        return (pixels * 768) / (((h and h > 0) and h or 768) * (frameScale or 1))
    end
    function P.ConvertPixelsToUIForRegion(pixels, region) return P.ConvertPixelsToUI(pixels, scaleOf(region)) end
    O.PixelUtil = P
end

O.CooldownFrame_Clear = function(self)
    rawset(self, "__cdStart", nil)
    rawset(self, "__cdDuration", nil)
    if self.Clear then self:Clear() else self:SetCooldown(0, 0) self:Hide() end
end
-- (a cooldown set again with the same times is left running by the frame's own SetCooldown, Frames.lua: the
-- 3.3.5 spiral starts over on every call)
O.CooldownFrame_Set = function(self, start, duration, enable, forceShowDrawEdge, modRate)
    if enable and enable ~= 0 and start and duration and start > 0 and duration > 0 then
        if self.SetDrawEdge then self:SetDrawEdge(forceShowDrawEdge and true or false) end
        self:SetCooldown(start, duration)
        self:Show()
    else
        O.CooldownFrame_Clear(self)
    end
end

-- font objects of the modern default nameplates (Plater sets their face/size; nothing on 3.3.5 uses them)
for _, name in ipairs({ "SystemFont_NamePlate", "SystemFont_NamePlateFixed", "SystemFont_LargeNamePlate", "SystemFont_LargeNamePlateFixed", "SystemFont_NamePlate_Outlined" }) do
    local f = CreateFont("PlaterCompat" .. name)
    f:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 9, "")
    O[name] = f
    if name == "SystemFont_NamePlate" then
        -- the font Plater gives the default nameplates goes to the 3.3.5 plates it does not cover
        local setFont = getmetatable(f).__index.SetFont
        f.SetFont = function(self, ...)
            local r = setFont(self, ...)
            ns.NativePlateFont = self
            if ns.OnNativePlateFontChanged then ns.OnNativePlateFontChanged() end
            return r
        end
    end
end

-- role icons for inline text (the 3.3 dungeon finder art)
O.INLINE_TANK_ICON = "|TInterface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES:16:16:0:0:64:64:0:19:22:41|t"
O.INLINE_HEALER_ICON = "|TInterface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES:16:16:0:0:64:64:20:39:1:20|t"
O.INLINE_DAMAGER_ICON = "|TInterface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES:16:16:0:0:64:64:20:39:22:41|t"

-- combo points as a power type of the player (type 4 is pet happiness on 3.3.5, never a player power)
do
    local realUnitPower, realUnitPowerMax = UnitPower, UnitPowerMax
    local function isPlayerCombo(unit, pt) return pt == 4 and type(unit) == "string" and strlower(unit) == "player" end
    O.UnitPower = function(unit, pt, ...)
        if isPlayerCombo(unit, pt) then return GetComboPoints("player", "target") or 0 end
        return realUnitPower(unit, pt, ...)
    end
    O.UnitPowerMax = function(unit, pt, ...)
        if isPlayerCombo(unit, pt) then return MAX_COMBO_POINTS or 5 end
        return realUnitPowerMax(unit, pt, ...)
    end
end
