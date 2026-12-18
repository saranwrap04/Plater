Plater for WoW 3.3.5a
Version 3.3.5-1.0.26 - Interface 30300 (Wrath of the Lich King 3.3.5a, AzerothCore / ChromieCraft)

The Plater nameplate addon running on the 3.3.5a client: the same code, options panel, mods,
scripts and profile import/export, on top of a compatibility layer (the Compat folder) that builds
what the 3.3.5a client does not have. It works on a normal 3.3.5a client and needs no other addon.
API emulation addons such as !!!ClassicAPI can stay installed: Plater uses its own versions.

INSTALL
  1. Close the game.
  2. Copy the Plater folder into World of Warcraft\Interface\AddOns\
  3. Start the game. Open the options with /plater or the minimap button.
  Enemy nameplates: V key. Friendly nameplates: Shift+V.

DEFAULT PROFILE
  New and reset profiles use the look of the "Jundies Plater" profile, with its mods installed:
  Health Formatting, QuestProgress, Target Border Color, Cast Icon Anchor + Border,
  Double Arrow Target, Important Casts, Enhanced Castbar (3.3.5a interrupt list).
  Added for 3.3.5a: Target Height (plates other than your target use a 70% tall health bar; change
  it in the Modding tab) and Mob Type Colors (bosses dark purple, rare elites purple, casters cyan,
  other elites red; threat colors still win in combat).
  Plates stay above their units and may overlap: where they do, the nearer unit's plate is drawn in
  front, a plate showing a cast bar goes over the others, and your target is always on top. The bar
  sits where the game draws its own plate bar, above the unit's head. Plates stay behind the rest of
  the interface. The client does not fade the plates other than the target (unless "Use Blizzard's
  Nameplate Alpha" is on).

OPTIONS ON 3.3.5a
  Every tab is there, the Designer included, except three with nothing to show on 3.3.5a: Personal
  Bar (no personal nameplate), Wago Imports (needs the Wago companion app; wago.io strings import from
  the Profiles, Scripting and Modding tabs) and Plugins.
  - Transparency by range works for plates whose unit has a unit ID: target, focus, mouseover, group
    members and their targets. Other plates keep the range last read for their unit (in range until
    one was read).
  - "Use Blizzard's Nameplate Alpha" follows the client's own fading of the plates other than the
    target (off by default).
  - Client settings show when the client has them. Patched clients (for example awesome_wotlk) add
    some: view distance, vertical and horizontal spacing of stacked plates ("Nameplate Overlap (V)"
    and "(H)" in the Advanced tab), non-target alpha and occluded alpha.
  - Stacking Nameplates: on clients with their own stacking (awesome_wotlk builds with the setting
    nameplateStacking) it turns that stacking on and off, and the spacing options above set its
    spacing (they only work while stacking is on). A stacking mode chosen in the client's own
    settings (enemies only, smart stacking) is kept. Other clients use the client's own stacking.
  - Not shown, as 3.3.5a has no way to do them: shield bar, heal and absorb prediction,
    specialization icons, "important" auras, soft targeting and game object plates, the "always show
    nameplates" and "only names" client settings and their automations, friendly click-through, the
    cooldown spiral's texture and closure, the larger-nameplate font, selection space sizes (the
    client handles the clicks on its plates) and frame level adjustments (each plate keeps its own
    depth order).
  - A profile made elsewhere keeps the settings of these turned off. Spell IDs the 3.3.5a client does
    not have are removed from the aura and animation lists once per profile.
  - Ghost Auras are kept per class (3.3.5a has no specializations).
  - Crowd control, player cooldowns, Buff Special entries and the Buff Tracking lists match every
    rank and raid size of a spell (3.3.5a has one spell ID per rank and per raid size). In Buff
    Tracking, entries added "By ID" match that ID only.

DEFAULT SPELL LISTS
  Made for Wrath of the Lich King, with spell IDs from the 3.3.5a client:
  - Buff Special: buffs of Wrath raid and dungeon bosses (Icecrown Citadel, Ruby Sanctum, Trial of
    the Crusader, Ulduar, Naxxramas and the other raids, dungeons), boss enrages, player immunities
    and reflects.
  - Buff Tracking: raid buffs, auras, seals, presences, aspects, armors, stances and talent debuffs
    are filtered out; healing reduction and armor debuffs from other players, and buffs like
    Innervate, Bloodlust or Pain Suppression from other players, are shown. The manual tracking
    lists hold player cooldowns, battleground flags and the same debuffs.
  - Crowd control and player cooldowns (Buff Special auto types, Buff Settings): the crowd control,
    offensive and defensive cooldowns of the Wrath classes.
  - Spell Feedback: animations for Wrath abilities of every class (shown per class in the tab).
  A profile from an older version gets these lists once; entries added by hand are kept after the
  default ones.

IMPORT / EXPORT
  - Profile, mod and script strings from current Plater versions import, including !PLATER:2! strings.
  - Exports use the older format, which every Plater version can read.

HOW 3.3.5a DIFFERS
  The 3.3.5a client gives nameplates no unit ID. Plates are identified from what they show and from
  the combat log.
  - Target and mouseover are always identified. Focus, boss units and group members' targets are
    identified when only one visible plate has that name and the plate's health, raid mark and level
    match that unit. While another mob of the same name is in combat nearby, plates with that name
    are identified by target or mouseover only.
  - A plate stays identified while its health bar keeps matching that unit; a plate the client passes
    to another unit of the same name is identified again.
  - Cast bars of non-target units come from the combat log (haste not counted, treated as
    interruptible until targeted). Channeled spells show only on units with a unit ID.
  - Auras on non-target units come from the combat log. Timers show once the spell's duration was
    seen on a targeted or moused-over unit (kept between sessions).
  - Threat comes from the plate's threat glow.
  - NPC colors and renames by NPC ID: from the name when the NPC was already seen, or after a
    target or mouseover.
  - Quest mobs come from the kill objectives of the quest log.
  - Important Casts mod: spells with a cast color (Cast Colors tab) count as important.
  - Commands for a bug report:
    /run PlaterCompat.Checks()  how often the plate checks above matched your client, and how many
                                plates were rebuilt (at most once per plate per second)
    /run PlaterCompat.Client()  what your client offers to nameplate addons (API, plate unit IDs,
                                settings)
    /run PlaterCompat.Auras()   the aura icons on your target's plate and their timers
    /run PlaterCompat.AuraWatch(30)   watches the aura icons of your target's plate for 30 seconds
                                while you fight, then prints what happened to them

CREDITS AND LICENSES
  - Plater by Terciob and the Plater contributors.
  - DetailsFramework: LGPL (libs\DF\LICENSE).
  - LibOrbitGlow: libs\LibOrbitGlow-1.0\LICENSE.
  - Fonts: SIL Open Font License (fonts folder).
  - The other libraries in libs keep their own licenses.
  - Default profile look: "Jundies Plater".
