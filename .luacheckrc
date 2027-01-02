-- luacheck configuration. WoW runs Lua 5.1; anything the addon writes to the
-- global environment must be listed in `globals`, so accidental global leaks
-- (which can taint Blizzard UI code) fail the lint.
std = "lua51"
max_line_length = 120
-- .claude/worktrees holds other checkouts of this repo (Claude Code side sessions).
exclude_files = { ".tools/**", "dist/**", ".release/**", ".claude/**" }

-- The addon may only create these globals.
globals = {
    "FriendlyForeverDB",
    "FriendlyForeverTextWindow",
    "FriendlyForeverGeneralPage", -- the options pages, named for the UI simulator's scenarios (#52)
    "FriendlyForeverLedgerPage",
    "FriendlyForeverBuffButton",
    "FriendlyForever_ToggleBuffMode", -- called by its key binding (Bindings.xml)
    "SLASH_FRIENDLYFOREVER1",
    "SLASH_FRIENDLYFOREVER2",
    SlashCmdList = { fields = { "FRIENDLYFOREVER" } },
}

-- WoW API the addon reads.
read_globals = {
    "C_ChatInfo", "UnitFullName", "GetUnitName", "C_GuildInfo", "C_Timer", "CreateFrame",
    "DEFAULT_CHAT_FRAME", "GameTooltip", "GetCursorPosition", "GetGuildRosterInfo", "GetGuildInfo", "GetServerTime",
    "GetNumGuildMembers", "GetTime", "GuildControlGetNumRanks", "GuildControlGetRankName", "GuildRoster",
    "InCombatLockdown",
    "InterfaceOptionsFrame_OpenToCategory", "InterfaceOptions_AddCategory",
    "IsInGroup", "IsInGuild", "IsInInstance", "IsInRaid", "LE_PARTY_CATEGORY_INSTANCE", "LE_PARTY_CATEGORY_HOME",
    "Minimap", "SendChatMessage", "Settings", "UIParent", "UnitCanAttack",
    "UnitInParty", "UnitInRaid", "UnitIsGroupLeader", "UnitIsPlayer", "UnitIsUnit", "UnitName", "UnitExists",
    "UnitLevel", "UnitIsAFK", "GetRealmName", "UNKNOWNOBJECT",
    "issecretvalue", "issecrettable", "date", "C_UnitAuras", "C_MountJournal", "C_AddOns", "C_Map", "geterrorhandler",
    "debugstack", "GetBuildInfo", "EventRegistry",
    "ERR_FRIEND_ONLINE_SS", "ERR_GUILD_JOIN_S", "ERR_JOINED_GROUP_S",
    "ERR_RAID_MEMBER_ADDED_S", "ERR_INSTANCE_GROUP_ADDED_S", "ERR_CHAT_PLAYER_NOT_FOUND_S",
    "C_CVar", "GetCVar", "SetCVar",
    "time", "DoEmote", "UnitClass", "UnitRace", "UnitFactionGroup", "GetRealZoneText", "GetZoneText", "IsIndoors",
    "GetGameTime", "IsResting", "AddonCompartmentFrame", "UISpecialFrames",
    "IsSwimming", "IsSubmerged", "GetMirrorTimerInfo", "GetInstanceInfo",
    "C_Spell", "C_SpellBook", "Enum", "GetCVarBool", "GetSpellInfo", "GetSpellTexture", "GetSpellSubtext", "IsSpellKnown",
    "IsPlayerSpell",
    "UnitIsDeadOrGhost", "UnitIsPVP", "GetRaidRosterInfo", "GetItemCount", "C_Item", "ItemLocation",
    "SetOverrideBindingClick", "ClearOverrideBindings", "GetBindingText", "GetBindingAction", "GetBindingKey",
    "IsShiftKeyDown", "IsControlKeyDown", "IsAltKeyDown",
    "UnitInRange", "UnitIsConnected", "UnitIsVisible", "IsSpellInRange",
    -- Self-buffs (#44): whether you can have one now.
    "IsMounted", "UnitOnTaxi", "GetShapeshiftForm", "GetShapeshiftFormInfo", "GetShapeshiftFormID",
    "IsUsableSpell", "UnitPowerType",
    "UnitGroupRolesAssigned", "GetPartyAssignment", "GetBattlefieldWinner",
    -- Passers-by (#39): whether you can help a stranger, and whether they're fighting.
    "UnitCanAssist", "UnitAffectingCombat",
    -- Resurrect with buff button (#599).
    "UnitPower", "UnitCastingInfo", "UnitIsFeignDeath", "UnitHasIncomingResurrection", "UnitIsGhost",
    "UnitIsDead",
    -- The resurrect button's order (#606): how far a dead member is.
    "UnitDistanceSquared",
    -- Not CreateSettingsListSectionHeaderInitializer or any other part of the
    -- Settings panel's shared list: what we'd add there taints it (#555).
    -- Weapon buffs (#45): your weapons, their enchants, and the items for them.
    "GetWeaponEnchantInfo", "GetInventoryItemID", "GetItemInfoInstant", "GetItemSpell", "IsUsableItem",
    "GetItemIcon",
}

-- Tests run in plain Lua with busted and install the mock WoW API globally.
files["spec/**"] = {
    std = "+busted",
    globals = { "_G" },
    allow_defined_top = true,
    max_line_length = false,
    ignore = { "122", "142", "143" }, -- tests set fields on global tables
}

-- The stand-in test runner the workflow uses to run the scenarios at other
-- screen sizes (#148): it defines what the simulator's runner provides.
files["scripts/ui-sim-harness.lua"] = {
    globals = { "test", "assertTrue", "assertEquals", "assertNotNil", "assertType",
        "FriendlyForeverHarnessFinish" },
    read_globals = { "A_Print", "print" },
}

-- UI scenarios run inside the wow-ui-sim simulator (issue #49), which
-- provides the test functions and A_Print.
files["uitests/**"] = {
    -- C_SpellBook and C_Spell: the spellbook fixture in button_states.lua
    -- answers for one spell while a scenario runs (#83), and pages.lua names
    -- the Buff Back tab's buffs (#158).
    -- FriendlyForeverDB: pages.lua fills the saved settings the phase 1 pages
    -- show, and puts them back (#52).
    globals = { "_G", "DEFAULT_CHAT_FRAME", "C_SpellBook", "C_Spell", "FriendlyForeverUIStates",
        "FriendlyForeverUIPages", "FriendlyForeverDB" },
    read_globals = {
        "test", "assertTrue", "assertType", "assertEquals", "assertNotNil",
        "print", "A_Print", "A_Admin", "UIParent",
        "SLASH_FRIENDLYFOREVER1", "SlashCmdList",
        "GetTime", "UnitClass", "UnitInRange", "UnitExists", "UnitName", "UnitLevel", "InCombatLockdown",
        "C_UnitAuras",
        "geterrorhandler", "seterrorhandler", "debugprofilestop",
        "Settings", "time", "date", "GetPhysicalScreenSize",
        -- The simulator facts scenario (#160).
        "GetBuildInfo", "GetScreenWidth", "GetScreenHeight", "GetNumGroupMembers", "C_Map", "IsSpellKnown",
        "CreateFrame", "C_VoiceChat",
        -- The resurrect state (#599) notes your mana to put it back.
        "UnitPowerMax",
    },
}
