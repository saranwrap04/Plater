--[[
    Plater for WoW 3.3.5a - compatibility environment

    Every Lua file of the addon runs in one of two environments (set by the first
    line of each file):

      LibEnv    - the bundled libraries. Global writes stay private, so the copies of
                  LibStub, Ace3, DetailsFramework, ... used here never replace the ones
                  other addons use.
      PlaterEnv - Plater itself. Global writes go to the real _G (Plater, PlaterDB, ...).

    A global read is looked up in:  Private (library globals) -> Shim (3.3.5 versions
    of the modern API) -> _G.  Nothing in _G is replaced, other addons never see the
    shims.
]]

local addonName, ns = ...

local _G = _G
local rawget, rawset, setmetatable, type = rawget, rawset, setmetatable, type

local Private = {}       -- globals created by the bundled libraries
local Shim = {}          -- modern API implemented for 3.3.5
local Real = {}          -- original 3.3.5 functions the shims wrap

ns.Private, ns.Shim, ns.Real = Private, Shim, Real

-- Names that must never resolve to another addon's copy in _G
local BLOCKED = {
    LibStub = true,
    DetailsFramework = true,
    DetailsFrameworkCanLoad = true,
    ChatThrottleLib = true,
    GameCooltip = true,
    GameCooltip2 = true,
    GameCooltipFrame1 = true,
    GameCooltipFrame2 = true,
}
ns.BLOCKED = BLOCKED

-- Modern API names that the 3.3.5 client does not have. Other addons (API emulation packs) may put their
-- own versions in _G; the addon must not pick those up: it uses its shims, or runs its 3.3.5 code path.
local FOREIGN = {}
for name in ([[
    ALPHA_BLEND_AMOUNT ALTERNATE_POWER_INDEX AbbreviateLargeNumbers AbbreviateNumbers Accumulate AccumulateOp
    AceGUIEditBoxInsertLink AceGUIMultiLineEditBoxInsertLink ActionButton_GetOverlayGlow
    ActionButton_HideOverlayGlow ActionButton_OverlayGlowAnimInFinished
    ActionButton_OverlayGlowAnimOutFinished ActionButton_OverlayGlowOnUpdate ActionButton_ShowOverlayGlow
    ActorPoolMixin ActorPool_Hide ActorPool_HideAndClearModel AddonCompartmentFrame Ambiguate AnchorUtil
    ApproximatelyEqual AreColorsEqual AsyncCallbackAPIType AsyncCallbackSystemMixin AuraContainerSortDirection
    AuraContainerSortMethod AuraUtil BACKDROP_ACHIEVEMENTS_0_64 BACKDROP_ARENA_32_32
    BACKDROP_CALLOUT_GLOW_0_16 BACKDROP_CALLOUT_GLOW_0_20 BACKDROP_CHARACTER_CREATE_TOOLTIP_32_32
    BACKDROP_DARK_DIALOG_32_32 BACKDROP_DIALOG_32_32 BACKDROP_DIALOG_EDGE_32 BACKDROP_GOLD_DIALOG_32_32
    BACKDROP_MISTS_CHARACTER_CREATE_TOOLTIP_32_32 BACKDROP_PARTY_32_32 BACKDROP_SLIDER_8_8
    BACKDROP_TEXT_PANEL_0_16 BACKDROP_TOAST_12_12 BACKDROP_TOOLTIP_8_12_1111 BACKDROP_TUTORIAL_16_16
    BACKDROP_WATERMARK_DIALOG_0_16 BACKDROP_WRATH_CHARACTER_CREATE_TOOLTIP_32_32 BackdropTemplateMixin
    BagSearch_OnChar BagSearch_OnHide BagSearch_OnTextChanged BankFrame_Open BreakUpLargeNumbers
    ButtonFrameTemplate_HideAttic ButtonFrameTemplate_HideButtonBar ButtonFrameTemplate_HidePortrait
    ButtonFrameTemplate_ShowAttic ButtonFrameTemplate_ShowButtonBar ButtonFrameTemplate_ShowPortrait
    C_AddOnProfiler C_AddOns C_AlliedRaces C_AuctionHouse C_BattleNet C_CVar C_ChallengeMode C_ChatInfo
    C_ClassColor C_ClassTalents C_CloseDropDownMenus C_ColorUtil C_Container C_CopyTable C_CreatureInfo
    C_CurveUtil C_DropDownList1Button C_DurationUtil C_EasyMenu C_EasyMenu_Initialize C_EncodingUtil
    C_EncounterJournal C_EquipmentSet C_EventUtils C_FriendList C_GameRules C_GetAddOnInfo C_GetInstanceInfo
    C_GetSpellInfo C_GetSpellTexture C_GossipInfo C_HideDropDownMenu C_Item C_Map C_NamePlate
    C_NamePlateManager C_NewItems C_OPEN_DROPDOWNMENUS C_PaperDollInfo C_PlayerInfo C_PvP C_QuestLog
    C_RaidLocks C_Secrets C_SpecializationInfo C_Spell C_SpellBook C_StringUtil C_TaskQuest C_Texture C_Timer
    C_ToggleDropDownMenu C_TooltipInfo C_Traits C_UI C_UIDROPDOWNMENU_DEFAULT_TEXT_HEIGHT
    C_UIDROPDOWNMENU_INIT_MENU C_UIDROPDOWNMENU_MAXBUTTONS C_UIDROPDOWNMENU_MAXLEVELS
    C_UIDROPDOWNMENU_MENU_LEVEL C_UIDROPDOWNMENU_MENU_VALUE C_UIDROPDOWNMENU_MINBUTTONS
    C_UIDROPDOWNMENU_OPEN_MENU C_UIDropDownMenuButton_C_OpenColorPicker C_UIDropDownMenuButton_GetChecked
    C_UIDropDownMenuButton_GetName C_UIDropDownMenuButton_OnClick C_UIDropDownMenuDelegate_OnAttributeChanged
    C_UIDropDownMenu_AddButton C_UIDropDownMenu_ClearAll C_UIDropDownMenu_CreateFrames
    C_UIDropDownMenu_CreateInfo C_UIDropDownMenu_DisableButton C_UIDropDownMenu_DisableDropDown
    C_UIDropDownMenu_EnableButton C_UIDropDownMenu_EnableDropDown C_UIDropDownMenu_GetCurrentDropDown
    C_UIDropDownMenu_GetSelectedID C_UIDropDownMenu_GetSelectedName C_UIDropDownMenu_GetSelectedValue
    C_UIDropDownMenu_GetText C_UIDropDownMenu_GetValue C_UIDropDownMenu_Initialize
    C_UIDropDownMenu_InitializeHelper C_UIDropDownMenu_IsEnabled C_UIDropDownMenu_JustifyText
    C_UIDropDownMenu_OnHide C_UIDropDownMenu_OnUpdate C_UIDropDownMenu_Refresh C_UIDropDownMenu_SetAnchor
    C_UIDropDownMenu_SetButtonText C_UIDropDownMenu_SetButtonWidth C_UIDropDownMenu_SetSelectedID
    C_UIDropDownMenu_SetSelectedName C_UIDropDownMenu_SetSelectedValue C_UIDropDownMenu_SetText
    C_UIDropDownMenu_SetWidth C_UIDropDownMenu_StartCounting C_UIDropDownMenu_StopCounting C_UnitAura
    C_UnitAuras C_UnitBuff C_UnitCastingInfo C_UnitChannelInfo C_UnitDebuff C_UnitGroupRolesAssigned
    C_UnitInRange C_UnitRace C_XMLUtil CalculateAngleBetween CalculateDistance CalculateDistanceSq
    CallErrorHandler CallbackRegistryMixin CanBeRaidTarget CapProgressBar_SetNotches CapProgressBar_Update
    CastingInfo ChannelInfo ChatFrameUtil Clamp ClampDegrees ClampMod ClampedPercentageBetween
    ClassTalentFrame ClassTalentFrame_LoadUI ClassTalentImportExportMixin ClassicExpansionAtLeast
    ClearClampedTextureRotation ColorMixin CombatLogGetCurrentEventInfo CompactUnitFrame_UnregisterEvents
    CompactUnitFrame_UtilShouldDisplayDebuff Constants ContainsIf CooldownFrame_Clear CooldownFrame_Set
    CooldownFrame_SetDisplayAsPercentage CopyTransformedValuesAsKeys CopyValuesAsKeys CreateAbbreviateConfig
    CreateActorPool CreateAndInitFromMixin CreateAtlasMarkup CreateAtlasMarkupWithAtlasSize CreateColor
    CreateColorFromBytes CreateColorFromHexString CreateCounter CreateFixedSizeFramePoolCollection
    CreateFontStringPool CreateFontStringPoolCollection CreateFramePool CreateFramePoolCollection
    CreateFromMixins CreateMaskPool CreateObjectPool CreateTableEnumerator CreateTableReverseEnumerator
    CreateTextureMarkup CreateTexturePool CreateUnitHealPredictionCalculator CreateVector2D CurveConstants
    CustomAuraContainerAuraProcessingPolicy DEBUFF_TYPE_BLEED_COLOR DEBUFF_TYPE_CURSE_COLOR
    DEBUFF_TYPE_DISEASE_COLOR DEBUFF_TYPE_MAGIC_COLOR DEBUFF_TYPE_NONE_COLOR DEBUFF_TYPE_POISON_COLOR
    DECIMAL_SEPERATOR DefaultCompactNamePlateEnemyFrameOptions DefaultCompactNamePlateFrameSetUpOptions
    DefaultCompactNamePlateFriendlyFrameOptions DeltaLerp DetailsPlaterFrame DoesSpellExist DoesTemplateExist
    EJ_GetCreatureInfo EJ_GetEncounterInfo EJ_GetEncounterInfoByIndex EJ_GetInstanceByIndex
    EJ_GetInstanceForMap EJ_GetInstanceInfo EJ_GetNumLoot EJ_GetNumTiers EJ_GetSectionInfo EJ_SelectEncounter
    EJ_SelectInstance EJ_SelectTier EJ_SetDifficulty EncounterJournal_LoadUI Enum EnumUtil EventHandler_Define
    EventRegistry ExportUtil ExtractColorValueFromHex FindInTableIf FindSortedIndex FindValueInTableIf
    FixedSizeFramePoolCollectionMixin FlashClientIcon FontStringPoolCollectionMixin FontStringPoolMixin
    FontStringPool_Hide FontStringPool_HideAndClearAnchors FormatLargeNumber FrameDeltaLerp
    FramePoolCollectionMixin FramePoolMixin FramePool_Hide FramePool_HideAndClearAnchors GAME_LOCALE
    GameLimitedMode_IsActive GetAddOnEnableState GetArenaOpponentSpec GetCVarNumberOrDefault GetClassColor
    GetClassColorObj GetClassColoredTextForUnit GetClassInfo GetCreatureNameFromIDFinderTooltip
    GetCurrentRegion GetCurrentRegionName GetDifficultyColor GetDifficultyInfo GetDisplayedAllyFrames
    GetFactionColor GetFinalNameFromTextureKit GetFlyoutInfo GetFlyoutSlotInfo GetGroupMemberCountsForDisplay
    GetKeysArray GetLooseMacroIcons GetLooseMacroItemIcons GetMacroIcons GetMacroItemIcons
    GetNormalizedRealmName GetNumArenaOpponentSpecs GetNumGroupMembers GetNumSpecializationsForClassID
    GetNumSubgroupMembers GetOrCreateTableEntry GetOrCreateTableEntryByCallback GetOverrideSpell GetPairsArray
    GetPhysicalScreenSize GetPvpTalentInfoByID GetRandomArrayEntry GetRandomTableValue
    GetRelativeDifficultyColor GetServerTime GetShapeshiftFormID GetSpecialization GetSpecializationInfo
    GetSpecializationInfoByID GetSpecializationInfoForClassID GetSpecializationRole GetSpellBaseCooldown
    GetSpellBookItemInfo GetSpellBookItemName GetSpellBookItemTexture GetSpellCharges GetSpellDescription
    GetSpellSubtext GetTalentGroupRole GetTalentInfoByID GetTexCoordsForRoleSmallCircle GetTextureInfo
    GetTimePreciseSec GetUnitChargedPowerPoints GetUnitEmpowerHoldAtMaxTime GetUnitEmpowerStageDuration
    GetUnitPowerBarInfoByID GetUnitSpeed GetValuesArray HasOverrideActionBar HasVehicleActionBar
    HelpPlate_Hide HelpPlate_IsShowing HelpPlate_Show HookSecureFunc INLINE_DAMAGER_ICON INLINE_HEALER_ICON
    INLINE_TANK_ICON INVTYPE_NON_EQUIP IS_WOW_PROJECT_CLASSIC_WRATH ITEM_SEARCHBAR_LIST InGlue
    InputBoxInstructions_OnDisable InputBoxInstructions_OnEnable InputBoxInstructions_OnTextChanged
    InputBoxInstructions_UpdateColorForEnabledState IsAddonVersionCheckEnabled IsBetaBuild IsEquippedItemType
    IsEveryoneAssistant IsInGroup IsInRaid IsPlayerSpell IsSpellKnownOrOverridesKnown IsTargetLoose
    IsTrialAccount IsVeteranTrialAccount Item ItemEventListener ItemLocation ItemLocationMixin ItemMixin
    ItemTransmogInfoMixin LARGE_NUMBER_SEPERATOR LE_EXPANSION_LEVEL_CURRENT LE_EXPANSION_MISTS_OF_PANDARIA
    LE_EXPANSION_WRATH_OF_THE_LICH_KING LE_PARTY_CATEGORY_HOME LE_PARTY_CATEGORY_INSTANCE Lerp
    MagicButton_OnLoad MailFrame_Hide MailFrame_Show MaskPoolMixin MaskPool_Hide MaskPool_HideAndClearAnchors
    MerchantFrame_MerchantClosed MerchantFrame_MerchantShow MergeTable MicroButtonAlert_SetText Mixin
    NamePlateDriverFrame NamePlateFriendlyFrameOptions NamePlatePreviewMixin NamePlateUnitFrameMixin NegateIf
    NineSlicePanelMixin NineSliceUtil ObjectPoolMixin PANEL_DEFAULT_HEIGHT PANEL_DEFAULT_WIDTH
    PANEL_INSET_ATTIC_OFFSET PANEL_INSET_BOTTOM_BUTTON_OFFSET PANEL_INSET_BOTTOM_OFFSET
    PANEL_INSET_LEFT_OFFSET PANEL_INSET_RIGHT_OFFSET PANEL_INSET_TOP_OFFSET PartyUtil PassClickToParent
    PercentageBetween PickupSpellBookItem PixelUtil PlayerCastingBarFrame PlayerInteractionFrameManager
    PlayerInteractionFrameManagerMixin PlayerLocationMixin PlayerUtil PostAuction PropagateTooltipMouseClicks
    RandomFloatInRange RegisterAddonMessagePrefix Round SMALL_FLOAT SOUNDKIT SPEC_WARLOCK_DESTRUCTION
    SPELL_POWER_ALTERNATE_POWER SPELL_POWER_ARCANE_CHARGES SPELL_POWER_CHI SPELL_POWER_COMBO_POINTS
    SPELL_POWER_ESSENCE SPELL_POWER_FURY SPELL_POWER_HOLY_POWER SPELL_POWER_INSANITY SPELL_POWER_LUNAR_POWER
    SPELL_POWER_MAELSTROM SPELL_POWER_OBSOLETE SPELL_POWER_OBSOLETE2 SPELL_POWER_PAIN SPELL_POWER_SOUL_SHARDS
    SQUARE_BUTTON_TEXCOORDS SafePack SafeUnpack Saturate ScrollBar_AdjustAnchors
    SearchBoxTemplateClearButton_OnClick SearchBoxTemplate_OnEditFocusGained SearchBoxTemplate_OnEditFocusLost
    SearchBoxTemplate_OnLoad SearchBoxTemplate_OnTextChanged SetCVarToDefault SetClampedTextureRotation
    SetEveryoneIsAssistant SetTablePairsToTable SetUnitCursorTexture Settings SettingsPanel
    SetupAtlasesOnRegions SetupTextureKitOnFrame SetupTextureKitOnFrames SetupTextureKitOnRegions
    SetupTextureKitsFromRegionInfo SmoothStatusBarMixin Spell SpellAppliesOnlyYourself SpellCanApplyAura
    SpellEventListener SpellGetVisibilityInfo SpellIsPriorityAura SpellIsSelfBuff SpellMixin
    SpellRangeCheckListBySpec Square SquareButton_SetIcon StopSound SwapTableEntries TabardFrame_Open
    TableHasAnyEntries TableIsEmpty TableUtil TextureKitConstants TextureLoadingGroupMixin TexturePoolMixin
    TexturePool_Hide TexturePool_HideAndClearAnchors TextureUtil TransmogLocationMixin
    TransmogPendingInfoMixin TruncatedButton_OnEnter TruncatedButton_OnLeave UIObject
    UNIT_SPELLCAST_CHANNEL_STOP UNIT_SPELLCAST_STOP UnitAuraBySlot UnitAuraSlots UnitCastingDuration
    UnitChannelDuration UnitDistanceSquared UnitEffectiveLevel UnitEmpoweredChannelDuration UnitFullName
    UnitGetDetailedHealPrediction UnitGetIncomingHeals UnitGetTotalAbsorbs UnitGetTotalHealAbsorbs
    UnitHasIncomingResurrection UnitHasPowerType UnitHealthMissing UnitHealthPercent UnitInOtherParty
    UnitInPhase UnitIsBattlePet UnitIsBossMob UnitIsGameObject UnitIsGroupAssistant UnitIsGroupLeader
    UnitIsLieutenant UnitIsMinion UnitIsOtherPlayersPet UnitIsQuestBoss UnitIsTapDenied UnitNameFromGUID
    UnitNameplateShowsWidgetsOnly UnitOwnerGUID UnitPartialPower UnitPhaseReason UnitPosition UnitPowerBarID
    UnitPowerDisplayMod UnitPowerMissing UnitPowerPercent UnitShouldDisplayName UnitSpellTargetClass
    UnitSpellTargetName UnitTokenFromGUID Vector2DMixin Vector3DMixin WOW_PROJECT_BURNING_CRUSADE_CLASSIC
    WOW_PROJECT_CATACLYSM_CLASSIC WOW_PROJECT_CLASSIC WOW_PROJECT_ID WOW_PROJECT_MAINLINE
    WOW_PROJECT_MISTS_CLASSIC WOW_PROJECT_WRATH_CLASSIC Wrap WrapTextInColorCode XML_NineSlice
    XML_UseParentLevel
    LIB_OPEN_RAID_COOLDOWNS_INFO LIB_OPEN_RAID_CROWDCONTROL
]]):gmatch("%S+") do FOREIGN[name] = true end
ns.FOREIGN = FOREIGN
local OWN = {}           -- globals the addon itself created

local strsub = string.sub

-- globals the DetailsFramework copies share between addons (widget metatables, callback lists): the bundled
-- copy keeps its own, it never reads or changes the ones of another addon's copy
local function isFrameworkShared(k)
    return type(k) == "string" and (strsub(k, 1, 3) == "DF_" or strsub(k, 1, 17) == "DETAILSFRAMEWORK_")
end

-- how a name is looked up, worked out once per name (every global read of the addon goes through here):
-- 1 = private only (blocked / framework shared), 2 = modern name other addons may define, 3 = plain
local CLASS_PRIVATE, CLASS_FOREIGN, CLASS_PLAIN = 1, 2, 3
local class = setmetatable({}, { __index = function(t, k)
    local c = CLASS_PLAIN
    if BLOCKED[k] or isFrameworkShared(k) then c = CLASS_PRIVATE elseif FOREIGN[k] then c = CLASS_FOREIGN end
    rawset(t, k, c)
    return c
end })

local function index(_, k)
    local v = Private[k]
    if v ~= nil then return v end
    local c = class[k]
    if c == CLASS_PRIVATE then return nil end
    v = Shim[k]
    if v ~= nil then return v end
    if c == CLASS_FOREIGN and not OWN[k] then return nil end
    return _G[k]
end
local function lookup(k) return (index(nil, k)) end

local LibEnv = setmetatable({}, {
    __index = index,
    __newindex = function(_, k, v)
        -- the addon object and its saved variables are public (scripts, other addons, /run)
        if type(k) == "string" and strsub(k, 1, 6) == "Plater" then OWN[k] = true _G[k] = v else Private[k] = v end
    end,
})

local PlaterEnv = setmetatable({}, {
    __index = index,
    __newindex = function(_, k, v)
        if Private[k] ~= nil or BLOCKED[k] or isFrameworkShared(k) then Private[k] = v else OWN[k] = true _G[k] = v end
    end,
})

-- "_G" inside the addon is the environment, so _G["x"] lookups see the shims
Shim._G = nil
Private._G = nil
ns.LibEnv, ns.PlaterEnv = LibEnv, PlaterEnv
rawset(LibEnv, "_G", LibEnv)
rawset(PlaterEnv, "_G", PlaterEnv)

-- used by the first line of every file
ns.__libenv = LibEnv
ns.__platerenv = PlaterEnv

-- the real global table, for code that must write to it on purpose
ns.RealG = _G

-- the environment scripts and mods compiled at runtime receive
ns.ScriptEnv = PlaterEnv

-- path of the addon folder
ns.AddonPath = "Interface\\AddOns\\" .. addonName .. "\\"

-- debug helper: /run PlaterCompat.Lookup("C_Timer")
_G.PlaterCompat = { Lookup = lookup, Shim = Shim, Private = Private, Version = "3.3.5-1.0.26" }
