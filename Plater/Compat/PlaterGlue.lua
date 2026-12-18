--[[
    Parts of the 3.3.5 layer that talk to Plater itself.
]]
local _, ns = ...
local NP = ns.NamePlates

-- a plate is built again (full Plater setup) at most once a second: a plate whose GUID is taken and given
-- back between units of the same name would otherwise be rebuilt on every check. The rebuild runs on the
-- next frame like before; one asked for again within the second waits for the rest of it.
local REBUILD_GAP = 1
local lastRebuild = {}      -- plate -> time of its last rebuild
local pendingWant = {}      -- plate -> GUID the plate must still have when the rebuild runs ("" = none)
local pendingToken = {}     -- plate -> its nameplate token
local due = {}
local rebuildStats = { drops = 0, rebuilds = 0, delayed = 0 }
NP.RebuildStats = rebuildStats
local rebuilder = ns.Real.CreateFrame("Frame")
rebuilder:Hide()
rebuilder:SetScript("OnUpdate", function(self)
    local now = GetTime()
    local n = 0
    for plateFrame in pairs(pendingWant) do
        if not lastRebuild[plateFrame] or now - lastRebuild[plateFrame] >= REBUILD_GAP then n = n + 1 due[n] = plateFrame end
    end
    for i = 1, n do
        local plateFrame = due[i]
        due[i] = nil
        local want, token = pendingWant[plateFrame], pendingToken[plateFrame]
        pendingWant[plateFrame], pendingToken[plateFrame] = nil, nil
        local unitFrame = plateFrame.unitFrame
        if want and unitFrame and unitFrame.PlaterOnScreen and plateFrame.namePlateUnitGUID == want then
            lastRebuild[plateFrame] = now
            rebuildStats.rebuilds = rebuildStats.rebuilds + 1
            ns.FireEvent("NAME_PLATE_UNIT_REMOVED", token)
            ns.FireEvent("NAME_PLATE_UNIT_ADDED", token)
        end
    end
    if not next(pendingWant) then self:Hide() end
end)
local function queueRebuild(plateFrame, token, want)
    if pendingWant[plateFrame] == nil and lastRebuild[plateFrame] and GetTime() - lastRebuild[plateFrame] < REBUILD_GAP then
        rebuildStats.delayed = rebuildStats.delayed + 1
    end
    pendingWant[plateFrame], pendingToken[plateFrame] = want, token
    rebuilder:Show()
end

-- a plate's unit became known (target, mouseover, group member): store the GUID and the npc id.
-- When the npc id differs from the one guessed by name, the plate is set up again so npc colors,
-- renames and scripts apply.
NP.OnGUIDLearned = function(plateFrame, token, guid)
    local Plater = _G.Plater
    local unitFrame = plateFrame.unitFrame
    if not Plater or not unitFrame or not unitFrame.PlaterOnScreen then return end
    if plateFrame.namePlateUnitGUID == guid then return end
    local oldNpcId = plateFrame.namePlateNpcId
    plateFrame.namePlateUnitGUID = guid
    unitFrame.namePlateUnitGUID = guid
    local npcId = _G.PlaterCompat.NpcIDFromGUID(guid)
    if npcId and npcId ~= oldNpcId then queueRebuild(plateFrame, token, guid) end
end

-- a GUID found to belong to another unit of the same name: the plate is built again without it (its auras,
-- cast and raid mark came from that unit)
NP.OnGUIDDropped = function(plateFrame, token)
    local unitFrame = plateFrame.unitFrame
    if not _G.Plater or not unitFrame or not unitFrame.PlaterOnScreen then return end
    plateFrame.namePlateUnitGUID = ""
    unitFrame.namePlateUnitGUID = ""
    rebuildStats.drops = rebuildStats.drops + 1
    queueRebuild(plateFrame, token, "")
end

-- options bound to a client setting 3.3.5 does not have are left out of the menus, and so are the section
-- titles left with nothing under them
do
    local DF = ns.Private.DetailsFramework
    local buildMenu = DF and DF.BuildMenu
    local SPACERS = { blank = true, breakline = true }
    -- client settings 3.3.5 has under one name only: minions are the client's guardians (an option of their own
    -- would be a second box for the same setting)
    local SAME_AS_ANOTHER = { nameplateShowEnemyMinions = true, nameplateShowFriendlyMinions = true }
    local function hideFakeCVarOptions(menu)
        for _, widget in ipairs(menu) do
            if type(widget) == "table" and widget.get and not widget.hidden and widget.type ~= "label" and not SPACERS[widget.type] then
                ns.FakeCVarRead = nil
                ns.CVarReads = {}
                pcall(widget.get)
                if ns.FakeCVarRead then widget.hidden = true end
                for _, k in ipairs(ns.CVarReads) do if SAME_AS_ANOTHER[k] then widget.hidden = true end end
                ns.CVarReads = nil
            end
        end
        ns.FakeCVarRead = nil
    end
    local function hideEmptySections(menu)
        local n = #menu
        for i = 1, n do
            local label = menu[i]
            if type(label) == "table" and label.type == "label" and not label.hidden then
                local options, shown = 0, 0
                for j = i + 1, n do
                    local w = menu[j]
                    if type(w) ~= "table" or w.type == "label" or w.type == "breakline" then break end
                    if w.type ~= "blank" then
                        options = options + 1
                        if not w.hidden then shown = shown + 1 end
                    end
                end
                if options > 0 and shown == 0 then label.hidden = true end
            end
        end
    end
    -- options of features 3.3.5 does not have, by the profile setting they show: absorb shields and heal
    -- prediction (no absorb or incoming heal values), specialization icons (no specializations), the
    -- "important" aura flag (not given by 3.3.5 aura queries), soft targeting and game object plates (no
    -- soft targeting), and the automations of the "only names" and "always show nameplates" client settings
    -- (3.3.5 has neither), and the look of the cooldown spiral on aura icons
    local NOT_ON_THIS_CLIENT = {
        indicator_shield = true, indicator_spec = true, indicator_friendlyspec = true,
        show_health_prediction = true, show_shield_prediction = true,
        aura_show_important = true, ["aura_border_colors.is_show_all"] = true,
        show_healthbars_on_softinteract = true, ignore_softinteract_objects = true, hide_name_on_game_objects = true,
        name_on_game_object_color = true, show_softinteract_icons = true,
        ["auto_toggle_combat.blizz_healthbar_ic"] = true, ["auto_toggle_combat.blizz_healthbar_ooc"] = true,
        ["auto_toggle_combat.always_show_ic"] = true, ["auto_toggle_combat.always_show_ooc"] = true,
        auto_toggle_always_show_enabled = true, auto_toggle_always_show = true,
        -- the 3.3.5 cooldown spiral has no edge line and cannot be given another texture or left out
        aura_cooldown_edge_texture = true, aura_cooldown_show_swipe = true,
        extra_icon_cooldown_edge_texture = true, extra_icon_show_swipe = true,
        -- the click area of a plate is the client's own plate frame (its size stays the client's)
        click_space = true, click_space_friendly = true, click_space_always_show = true,
        -- frame levels: each plate keeps its own depth order (the nearer unit, a casting unit and the target
        -- in front), which these offsets would break
        ui_parent_cast_level = true, ui_parent_buff_level = true, ui_parent_buff2_level = true, ui_parent_buff_special_level = true,
        -- units of the "minus" classification (minor units): 3.3.5 has none
        minor_width_scale = true, minor_height_scale = true,
        -- the client's "larger nameplates" font: 3.3.5 has no larger nameplates
        blizzard_nameplate_large_font = true, blizzard_nameplate_large_font_outline = true, blizzard_nameplate_large_font_size = true,
    }
    ns.OptionsNotOnThisClient = NOT_ON_THIS_CLIENT
    -- the profile settings an option reads: its get function runs on a stand-in profile that notes the keys
    local readPaths = {}
    local function pathProxy(path)
        return setmetatable({}, {
            __index = function(_, k)
                local p = path and (path .. "." .. tostring(k)) or tostring(k)
                readPaths[#readPaths + 1] = p
                return pathProxy(p)
            end,
            __call = function() return nil end,
        })
    end
    local function settingsRead(get)
        local Plater = _G.Plater
        local db = Plater and Plater.db
        if not db or type(db.profile) ~= "table" then return nil end
        wipe(readPaths)
        local real = rawget(db, "profile")
        if real == nil then return nil end
        rawset(db, "profile", pathProxy(nil))
        pcall(get)
        rawset(db, "profile", real)
        return readPaths
    end
    local function hideMissingFeatures(menu)
        for _, widget in ipairs(menu) do
            if type(widget) == "table" and type(widget.get) == "function" and not widget.hidden and widget.type ~= "label" and not SPACERS[widget.type] then
                local paths = settingsRead(widget.get)
                for i = 1, paths and #paths or 0 do
                    local p = paths[i]
                    local first = p:match("^[^.]+")
                    if NOT_ON_THIS_CLIENT[p] or NOT_ON_THIS_CLIENT[first] then widget.hidden = true break end
                    if p == "plate_config.friendlyplayer.click_through" and not ns.FriendlyClickThroughSupported() then widget.hidden = true break end
                end
            end
        end
    end
    -- the stacking option points to the vertical spacing option, which needs a client setting some
    -- awesome_wotlk builds add (nameplateBandY)
    local STACKING_DESC_NO_SPACING = "If enabled, nameplates won't overlap with each other.\n\n|cFFFF7700[*]|r |cFFa0a0a0CVar, saved within Plater profile and restored when loading the profile.|r\n\n|cFFFFFF00Important |r: this client has no setting for the space between stacked nameplates (patched clients that add the setting nameplateBandY have it: the Nameplate Overlap (V) option in the Advanced tab).\nPlease check the Auto tab settings to setup automatic toggling of this option."
    local STACKING_DESC_SPACING = "If enabled, nameplates won't overlap with each other.\n\n|cFFFF7700[*]|r |cFFa0a0a0CVar, saved within Plater profile and restored when loading the profile.|r\n\n|cFFFFFF00Important |r: to set the space between stacked nameplates see the 'Nameplate Overlap (V)' and '(H)' options in the Advanced tab.\nPlease check the Auto tab settings to setup automatic toggling of this option."
    local STACKING_DESC_MOD = "If enabled, nameplates won't overlap with each other.\n\n|cFFFF7700[*]|r |cFFa0a0a0CVar, saved within Plater profile and restored when loading the profile.|r\n\n|cFFFFFF00Important |r: on this client the stacking is done by the client mod's own stacking (setting nameplateStacking; a mode chosen in its own settings, like enemies only or smart stacking, is kept). Space between stacked nameplates: 'Nameplate Overlap (V)' and '(H)' in the Advanced tab.\nPlease check the Auto tab settings to setup automatic toggling of this option."
    -- the spacing options on clients with the client mod's stacking: its ranges and meaning
    local SPACING_MOD = {
        V = { min = 0.1, max = 1.5, desc = "Vertical space between stacked nameplates, as a fraction of their height.\n\n|cFFFFFFFFDefault: 1.00|r\n\nWorks while stacking is enabled (General Settings)." },
        H = { min = 0.1, max = 1, desc = "How close nameplates can be sideways before they stack, as a fraction of their width. Lower values let nameplates overlap more sideways before they stack.\n\n|cFFFFFFFFDefault: 0.70|r\n\nWorks while stacking is enabled (General Settings)." },
    }
    local CVAR_SUFFIX = "\n\n|cFFFF7700[*]|r |cFFa0a0a0CVar, saved within Plater profile and restored when loading the profile.|r"
    local function fixTexts(menu)
        local mod = ns.ModStacking and ns.ModStacking()
        for _, widget in ipairs(menu) do
            if type(widget) == "table" and widget.desc == "OPTIONS_NAMEPLATES_STACKING_DESC" then
                widget.desc = mod and STACKING_DESC_MOD or ns.CVarExists("nameplateOverlapV") and STACKING_DESC_SPACING or STACKING_DESC_NO_SPACING
            elseif mod and type(widget) == "table" and widget.type == "range" and type(widget.name) == "string" then
                local which = widget.name:match("^Nameplate Overlap %((%a)%)")
                local m = which and SPACING_MOD[which]
                if m then
                    widget.min, widget.max, widget.step = m.min, m.max, 0.05
                    widget.desc = m.desc .. CVAR_SUFFIX
                end
            end
        end
    end
    -- spacers left next to each other (or at the top of a column) by the options taken out
    local function hideExtraSpacers(menu)
        local last, hiddenSince = "breakline", false
        for _, widget in ipairs(menu) do
            if type(widget) == "table" then
                if widget.hidden then
                    hiddenSince = true
                elseif widget.type == "blank" and (last == "blank" or last == "breakline") and hiddenSince then
                    widget.hidden = true
                else
                    if widget.type ~= "blank" then hiddenSince = false end
                    last = widget.type
                end
            end
        end
    end
    -- option groups: their outline is placed from the positions of its options while the menu is built, which
    -- the 3.3.5 client has not laid out yet (the outlines float in the wrong place); the options stay, without it
    local function hideGroupOutlines(menu)
        for _, widget in ipairs(menu) do
            if type(widget) == "table" and widget.type == "group" then widget.hidden = true end
        end
    end
    ns.CleanOptionsMenu = function(menu)
        if type(menu) ~= "table" then return end
        hideGroupOutlines(menu)
        hideFakeCVarOptions(menu)
        hideMissingFeatures(menu)
        fixTexts(menu)
        hideEmptySections(menu)
        hideExtraSpacers(menu)
    end
    if buildMenu then
        DF.BuildMenu = function(self, parent, menu, ...)
            ns.CleanOptionsMenu(menu)
            return buildMenu(self, parent, menu, ...)
        end
    end
end

-- tooltip frames built at load start shown; nothing is on them until they are used
for _, name in ipairs({ "PlaterCooltipFrame1", "PlaterCooltipFrame2", "PlaterNamePlateAuraTooltip" }) do
    local f = _G[name]
    if f and f.Hide then f:Hide() end
end

-- aura durations seen on targeted units are kept in the account-wide settings
do
    local f = ns.Real.CreateFrame("Frame")
    f:RegisterEvent("PLAYER_LOGIN")
    f:RegisterEvent("VARIABLES_LOADED")
    f:RegisterEvent("PLAYER_ENTERING_WORLD")
    -- clients with their own stacking (awesome_wotlk "nameplateStacking"): the client's old stacking turned on
    -- (by Plater before 1.0.24, the client's interface options or another addon) means stacking is wanted, and
    -- the client mod's stacking is used instead (Compat/API.lua: one of them moves the plates)
    local function moveStackingToMod()
        if not (ns.ModStacking and ns.ModStacking()) then return end
        if InCombatLockdown() then ns.Shim.C_Timer.After(2, moveStackingToMod) return end
        if ns.Real.GetCVar("nameplateAllowOverlap") == "0" then
            pcall(ns.Shim.SetCVar, "nameplateMotion", "1")
        end
    end
    local overlapChecked
    f:SetScript("OnEvent", function(self, event)
        local Plater = _G.Plater
        local db = Plater and Plater.db and Plater.db.global
        if not db then return end
        if event == "PLAYER_LOGIN" then
            db.compat_aura_durations = db.compat_aura_durations or {}
            NP.SetAuraDurationStore(db.compat_aura_durations)
            return
        end
        -- the character's own settings (nameplateAllowOverlap among them) are in from VARIABLES_LOADED on, which
        -- on 3.x comes after PLAYER_LOGIN (settings changed before it are replaced by the character's): the
        -- checks below wait for it, Plater's own settings pass included (PLAYER_ENTERING_WORLD: in case it
        -- came first)
        if event == "VARIABLES_LOADED" then self:UnregisterEvent("VARIABLES_LOADED") end
        if event == "PLAYER_ENTERING_WORLD" then self:UnregisterEvent("PLAYER_ENTERING_WORLD") end
        ns.Shim.C_Timer.After(event == "VARIABLES_LOADED" and 1 or 3, function()
            -- the 3.3.5 stacking moves plates anywhere to make room (down onto the unit's feet too), so
            -- the default lets plates overlap above their units; the nearer plate is drawn in front.
            -- Set once (1.0.5); later changes in the options are kept.
            if not overlapChecked and not db.compat_overlap_set and not InCombatLockdown() then
                overlapChecked = true
                db.compat_overlap_set = true
                if ns.Real.GetCVar("nameplateAllowOverlap") ~= nil then
                    pcall(ns.Real.SetCVar, "nameplateAllowOverlap", "1")
                end
            end
            moveStackingToMod()
        end)
    end)
end

-- settings of features the 3.3.5 client cannot run are kept off (their options are not in the menus, but a
-- profile made on another client or before this version can still have them on). Applied before Plater
-- reads the profile, every time it does.
do
    local function off(t, key) if type(t) == "table" and t[key] then t[key] = false end end
    local function exists(spellId)
        return type(spellId) == "number" and GetSpellInfo(spellId) ~= nil
    end
    -- spell lists: ids this client does not have can never match, they only fill the lists in the options
    local function pruneById(list, byKey)
        if type(list) ~= "table" then return end
        for k, v in pairs(list) do
            local id = byKey and k or v
            if type(id) == "number" and not exists(id) then list[k] = nil end
        end
    end
    local function pruneArray(list)
        if type(list) ~= "table" then return end
        for i = #list, 1, -1 do
            if type(list[i]) == "number" and not exists(list[i]) then table.remove(list, i) end
        end
    end
    local CURRENT_ONLY_NAMES = { ["Rescind"] = true, ["Breath of Eons"] = true, ["Plague Bomb"] = true, ["Serrated Bone Spike"] = true,
        ["Violent Detonation"] = true }
    -- spell lists: ids this client does not have (the default profile was made on a current client) never match
    -- and show as "unknown aura" in the lists
    local function cleanSpellLists(profile)
        local tracker = profile.aura_tracker
        if type(tracker) == "table" then
            for _, key in ipairs({ "buff_banned", "debuff_banned", "buff_tracked", "debuff_tracked" }) do pruneById(tracker[key], true) end
            for _, key in ipairs({ "buff", "debuff" }) do
                local l = tracker[key]
                if type(l) == "table" and #l > 0 then pruneArray(l) else pruneById(l, true) end
            end
        end
        pruneArray(profile.extra_icon_auras)
        pruneById(profile.extra_icon_auras_mine, true)
        pruneById(profile.spell_animation_list, true)
        -- names in the default profile of spells from current expansions
        local list = profile.extra_icon_auras
        if type(list) == "table" then
            for i = #list, 1, -1 do if CURRENT_ONLY_NAMES[list[i]] then table.remove(list, i) end end
        end
        local mine = profile.extra_icon_auras_mine
        if type(mine) == "table" then for name in pairs(CURRENT_ONLY_NAMES) do mine[name] = nil end end
    end
    -- the defaults as well: the profile database fills a profile's lists from them again at every login
    local defaults = _G.PLATER_DEFAULT_SETTINGS and _G.PLATER_DEFAULT_SETTINGS.profile
    if type(defaults) == "table" then cleanSpellLists(defaults) end
    -- the lists of the default profile were rebuilt for 3.3.5a (Buff Special, manual tracking). The profile database
    -- merges list entries by position, so a profile saved before keeps a mix of old and new entries: once per
    -- profile, every default entry is put back in order, followed by the profile's own entries.
    local OLD_DEFAULTS = {
        extra_icon_auras = { [22703] = true, [1330] = true },
        buff = { [66235] = true, [41450] = true, [23333] = true, [29166] = true, [34976] = true, [69369] = true },
        debuff = {},
    }
    local function rebuildList(list, defaultList, old)
        if type(list) ~= "table" or type(defaultList) ~= "table" then return end
        local out, seen = {}, {}
        for _, v in ipairs(defaultList) do
            if not seen[v] then seen[v] = true; out[#out + 1] = v end
        end
        for _, v in ipairs(list) do
            if not seen[v] and not old[v] then seen[v] = true; out[#out + 1] = v end
        end
        for i = #list, 1, -1 do list[i] = nil end
        for i, v in ipairs(out) do list[i] = v end
    end
    local function wotlkLists(profile)
        if type(defaults) ~= "table" then return end
        rebuildList(profile.extra_icon_auras, defaults.extra_icon_auras, OLD_DEFAULTS.extra_icon_auras)
        local tracker, defaultTracker = profile.aura_tracker, defaults.aura_tracker
        if type(tracker) == "table" and type(defaultTracker) == "table" then
            rebuildList(tracker.buff, defaultTracker.buff, OLD_DEFAULTS.buff)
            rebuildList(tracker.debuff, defaultTracker.debuff, OLD_DEFAULTS.debuff)
        end
    end
    local cleanedThisSession = setmetatable({}, { __mode = "k" })
    local function cleanOnce(profile)
        -- default mods made for clients this one is not: units of the "minus" kind do not exist on 3.3.5
        for _, mod in ipairs(profile.hook_data or {}) do
            if mod.Name == "Minor Units Scaling" then mod.Enabled = false end
        end
    end
    local function sanitize(profile)
        if type(profile) ~= "table" then return end
        -- no absorbs, heal prediction, specializations, soft targeting or important-aura flags on 3.3.5 (the
        -- options of these are not in the menus)
        off(profile, "indicator_shield")
        off(profile, "indicator_spec")
        off(profile, "indicator_friendlyspec")
        off(profile, "show_health_prediction")
        off(profile, "show_shield_prediction")
        off(profile, "aura_show_important")
        off(profile, "show_healthbars_on_softinteract")
        off(profile, "show_softinteract_icons")
        if not ns.FriendlyClickThroughSupported() then off(profile.plate_config and profile.plate_config.friendlyplayer, "click_through") end
        off(profile.resources_settings and profile.resources_settings.global_settings, "personal_bar")
        -- client settings 3.3.5 does not have
        local combat = profile.auto_toggle_combat
        off(combat, "blizz_healthbar_ic") off(combat, "blizz_healthbar_ooc") off(combat, "always_show_ic") off(combat, "always_show_ooc")
        off(profile, "auto_toggle_always_show_enabled")
        if not cleanedThisSession[profile] then
            cleanedThisSession[profile] = true
            cleanSpellLists(profile)
            if not profile.compat_wotlk_lists then
                profile.compat_wotlk_lists = true
                wotlkLists(profile)
            end
        end
        if not profile.compat_cleaned then
            profile.compat_cleaned = true
            cleanOnce(profile)
        end
    end
    ns.SanitizeProfile = sanitize
    local Plater = _G.Plater
    if Plater and Plater.RefreshDBUpvalues then
        local refresh = Plater.RefreshDBUpvalues
        Plater.RefreshDBUpvalues = function(...)
            if Plater.db and Plater.db.profile then sanitize(Plater.db.profile) end
            return refresh(...)
        end
    end
end
