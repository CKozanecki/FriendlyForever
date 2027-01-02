-- Defaults, limits and validation for the saved settings. The saved file is
-- plain Lua on disk that anyone can edit, so every value is type-checked and
-- clamped on load; nothing from it is trusted as-is. The default message
-- lines live in Defaults.lua.
local _, ns = ...
local Util = ns.Util
-- Missing only when the game was /reloaded after an update that added the
-- file: the client reads the file list at start-up, so it needs a restart.
local DefaultMessages = ns.DefaultMessages
    or error("FriendlyForever: Defaults.lua isn't loaded. Restart the game after updating the addon.")
local CasualMessages = ns.CasualMessages
    or error("FriendlyForever: Defaults.lua is out of date. Restart the game after updating the addon.")

local Config = {}
ns.Config = Config


Config.SCHEMA_VERSION = 10
Config.NUM_MESSAGES = 30
Config.MAX_LOG = 400 -- diagnostic log lines kept in saved variables
Config.MAX_IGNORED = 500
Config.REPAIR_INTERVAL_SECONDS = 1 -- the shortest time between mid-session repairs (Config.Repair)
Config.SNOOZE_MAX_SECONDS = 24 * 60 * 60
-- How to thank someone who buffs you (#101): "message" (a line in /say),
-- "whisper", "emote" (/thank them) or "both" (a line in /say and /thank).
Config.THANK_STYLES = { message = true, whisper = true, emote = true, both = true }
-- What to do when that can't reach them (no name, or the whisper fails):
-- "say" (a line in /say, calling them unknownName), "emote" (/thank instead)
-- or "none".
Config.FALLBACKS = { say = true, emote = true, none = true }

Config.LIMITS = {
    delay          = { min = 0, max = 60 },    -- seconds
    repeatCooldown = { min = 0, max = 3600 },  -- seconds
    unknownName    = { maxBytes = 24 },
    owedMinutes    = { min = 1, max = 60 },  -- how long a favour stays on the buff-back button
    renewPercent   = { min = 0, max = 90 },  -- buff back renews your buff on them under this % of its time left (#269)
    autoOffMinutes = { min = 0, max = 30 },  -- buff mode a trigger turned on ends after this (0: never)
    topUpMinutes   = { min = 0, max = 15 },  -- a group member's buff with less left counts as missing (0: never)
    groupEnough    = { min = 1, max = 40 },  -- members missing a buff before its group version is offered (#41)
    linesPerMinute = { min = 1, max = 10 },  -- the most lines each chat type gets a minute (ChatQueue)
    maxGreeters    = { min = 1, max = 20 },  -- the most copies of the addon that greet one login (#38)
}

-- Order of message types (also the order of the options tabs).
Config.TYPES = { "guildLogin", "buff", "guildJoin", "partyJoin", "partyHello", "partyHelloAgain", "levelUp",
    "buffBack" }

-- The name placeholders for a message type's player: guild greetings name
-- the whole name in {name} too, since many players use their first name as
-- a title (owner, #281); every other type keeps {name} as the first name.
function Config.NameVars(msgType, fullName)
    local vars = ns.Util.NameVars(fullName)
    local info = Config.TYPE_INFO[msgType]
    if info and info.wholeName then vars.name = vars.fullname end
    return vars
end

Config.TYPE_INFO = {
    guildLogin = {
        label   = "Guild Login",
        channel = "Guild chat",
        help    = "Greets guild members when they come online. "
            .. "Placeholders: {name} and {fullname}, both the whole name",
        wholeName = true,
        guild = true, -- {zone} is the guildmate's (#486)
    },
    -- Favours (#491): thanking and buffing back share one tab. label names
    -- the part of it in /friendly status; linesLabel is its lines' sub-tab.
    buff = {
        label   = "Thanks",
        linesLabel = "Thank-you lines",
        favours = true,
        channel = "/say, a whisper or /thank",
        help    = "Said to players outside your group who buff you. Placeholders: {name}, {fullname}, {buff}",
    },
    guildJoin = {
        label   = "Guild Join",
        channel = "Guild chat",
        help    = "Welcomes new members who join the guild. Placeholders: {name} and {fullname}, both the whole name",
        wholeName = true,
        guild = true, -- {zone} is the guildmate's (#486)
    },
    partyJoin = {
        label   = "Party Join",
        channel = "Party chat",
        help    = "Welcomes joiners, several per line; in raids, only the leader. "
            .. "Placeholders: {name} (first name), {fullname}",
    },
    partyHello = {
        label   = "Party Hello",
        channel = "Party chat",
        help    = "Says hello when you join someone else's group (not battlegrounds). Repeat is per group leader.",
    },
    partyHelloAgain = {
        label   = "Hello Again",
        channel = "Party chat",
        help    = "Said instead of Party Hello when you rejoin a group (same leader) this session.",
    },
    levelUp = {
        label   = "Level Up",
        channel = "Party chat",
        help    = "Congratulates a party member who levels up (not in raids, battlegrounds or arenas). "
            .. "Placeholders: {name} (first name), {fullname}",
    },
    -- Queued only once a buff-back is confirmed (each favour is returned once),
    -- so it has no delay or repeat cooldown of its own.
    buffBack = {
        label   = "Return the favour",
        linesLabel = "When my buff lands",
        favours = true,
        channel = "/say, a whisper or /thank, once your buff lands",
        help    = "Said once your buff from the buff button reaches them, if \"Say a line when my buff lands\" "
            .. "is ticked, the way you thank them: in /say, as a whisper, or a /thank for the emote. "
            .. "Placeholders: {name}, {fullname}, {buff} (the spell you cast)",
        noTiming = true,
    },
}

-- Not every entry is a message type (skipWhileAFK isn't), so loop over
-- Config.TYPES for the types, never pairs(Config.DEFAULTS).
Config.DEFAULTS = {
    -- General switch (not a message type): drop automatic messages that
    -- come due while you're AFK, instead of greeting people for hours.
    skipWhileAFK = true,
    -- General: the most lines the addon sends to each chat type (/say,
    -- whispers, emotes, guild, group) in any minute (#35).
    linesPerMinute = 4,
    -- General: say in chat when a newer version is out (Updates.lua, #641).
    -- About this install, not how you talk: profiles and exports leave it out.
    newVersionNotice = true,
    -- General: save a report when something goes wrong (Reports.lua, #642).
    -- About this install too.
    problemReports = true,
    guildLogin = {
        enabled = true,
        -- 15 s so the hello lands after the guildmate has loaded in (#392).
        delay = 15,
        repeatCooldown = 180,
        -- The most copies of the addon in the guild that greet one login
        -- (GuildHellos.lua): the owner's decision on #38.
        maxGreeters = 5,
        messages = DefaultMessages.guildLogin,
    },
    buff = {
        enabled = true,
        delay = 4,
        repeatCooldown = 180,
        listBuffNames = true,
        -- Thank them with (Config.THANK_STYLES), and if that can't reach
        -- them (Config.FALLBACKS). The "say" fallback calls them unknownName.
        thankStyle = "message",
        fallback = "say",
        unknownName = "friend",
        -- No thank-yous in capital cities (Cities.lua), unless buff mode is on.
        quietInCities = true,
        -- Tell players outside your group you buff that it was you (#138):
        -- a hidden addon whisper only their copy of the addon hears.
        receipts = true,
        messages = DefaultMessages.buff,
    },
    guildJoin = {
        enabled = true,
        delay = 4,
        repeatCooldown = 180,
        messages = DefaultMessages.guildJoin,
    },
    partyJoin = {
        enabled = true,
        delay = 2,
        repeatCooldown = 180,
        messages = DefaultMessages.partyJoin,
    },
    -- Repeat cooldowns here are per group leader and only stop a rapid
    -- leave/rejoin from repeating; a new group always gets its hello.
    partyHello = {
        enabled = true,
        delay = 3,
        repeatCooldown = 30,
        messages = DefaultMessages.partyHello,
    },
    partyHelloAgain = {
        enabled = true,
        delay = 3,
        repeatCooldown = 30,
        messages = DefaultMessages.partyHelloAgain,
    },
    -- Congratulates a party member who levels up (LevelUps.lua, #273). The
    -- repeat cooldown is per player: a second level-up inside it is skipped.
    levelUp = {
        enabled = true,
        delay = 3,
        repeatCooldown = 60,
        messages = DefaultMessages.levelUp,
    },
    -- enabled: offer to buff back (show the button). sayLine: say a line once
    -- the buff lands, off unless the player turns it on (#491: the thank-you
    -- lines are the exchange's one voice). No delay or repeat cooldown: one
    -- line per favour returned. The Favours tab shows this section and buff
    -- (#491); the names stay, so saved settings, profiles and settings lines
    -- from before it load unchanged.
    buffBack = {
        enabled = true,
        sayLine = false,
        owedMinutes = 10,
        -- Buff back (Offers.lua, #269): your buff they already wear, with
        -- under this percent of its full time left, counts as missing, so
        -- you renew it. 0: only once it's gone.
        renewPercent = 70,
        unlocked = false,
        -- Show the button in capital cities (Cities.lua); buff mode always does.
        showInCities = false,
        position = { point = "CENTER", x = 0, y = -180 },
        -- The key buff mode lends to the button (BuffMode.lua).
        buffModeKey = "MOUSEWHEELUP",
        -- When buff mode turns on and off by itself (BuffModeAuto.lua). All
        -- on by default: each turn-on says why in chat, and the first one a
        -- session says where to switch them (BuffMode.Set). The walkthrough
        -- (Walkthrough.lua, #47) shows them too. The ones that turn
        -- it off end only buff mode a trigger turned on.
        autoOnJoin = true,
        autoOnDeath = true,
        autoOnBuffed = true,
        autoOnMissing = true,
        -- Gaining the campfire buff (#39, the owner): on by default like the others (#72).
        autoOnCampfire = true,
        autoOffPull = true,
        autoOffDone = true,
        autoOffMinutes = 5,
        -- Top-up timing (GroupBuffs.lua, #42): in buff mode, a group
        -- member's buff of a kind you give, with less than this many minutes
        -- left, counts as missing. 0: only once it's gone.
        topUpMinutes = 5,
        -- Group versions (GroupCasts.lua, #41): in buff mode, offer Arcane
        -- Brilliance, the Prayers and Gift of the Wild when at least
        -- groupEnough members they'd cover are missing the buff.
        groupVersions = true,
        groupEnough = 3,
        -- Battlegrounds (Battleground.lua): buff before the gates open. Off,
        -- the preparation phase is as quiet as the battle.
        bgPrepBuff = true,
        -- Buff requests in chat (Requests.lua, #40): a whisper, /say or party
        -- chat asking for one of your buffs queues that player on the button. Off by
        -- default (the owner's decision on #40).
        requests = false,
        -- Passers-by (PassersBy.lua, #39): in buff mode, also offer your
        -- buffs to players nearby who aren't in your group. Off by default.
        passersBy = false,
        -- Unending Breath and Water Breathing only near water (Water.lua, #136).
        -- Off: offered anywhere, as before.
        breathNearWater = true,
        -- Self-buffs (SelfBuffs.lua, #44): in buff mode, after everyone
        -- else, offer your own missing self-buffs. On by default (the owner).
        selfBuffs = true,
        -- Your own buffs when solo (GroupBuffs.lua, #329): in buff mode, in
        -- no group, offer you your own copy of the buffs you give, as #198
        -- does in a group. On by default (the owner).
        soloOwnBuffs = true,
        -- Fast-cast buffs in form (BuffButton.lua, #452, #466): in a druid's
        -- form or a shaman's Ghost Wolf, buff mode's key presses the button
        -- for your buffs too, which takes you out of the form. Off by default (the owner): then only a click
        -- casts them in a form.
        fastCastInForm = false,
        -- The resurrect button (ResurrectButton.lua, #606; first #599's
        -- "Resurrect with buff button"): out of combat, a button of its own
        -- above the buff button resurrects a dead party or raid member in
        -- range on your click, buff mode or not. Off by default (the owner,
        -- 2026-12-09 and 2026-12-10). Shared by every character: a class
        -- with no resurrection spell is never shown it.
        resurrect = false,
        -- Weapon buffs (WeaponBuffs.lua, #45): in buff mode, after your
        -- self-buffs, offer a stone, oil, poison or imbue for a hand with
        -- none. Off by default (the owner). Each hand's stone or oil,
        -- from Config.WEAPON_KINDS; "none" offers nothing for that layer.
        weaponBuffs = false,
        weaponMain = "none",
        weaponOff = "none",
        -- Each hand's imbue (#619): a poison, a shaman's imbue, a Firestone
        -- or Spellstone, from Config.WEAPON_IMBUE_KINDS; weaponMain and
        -- weaponOff are its stone or oil.
        weaponMainImbue = "none",
        weaponOffImbue = "none",
        -- Food buffs (FoodBuffs.lua, #544): in buff mode, after your weapon
        -- buffs, offer the food you chose while you have no Well Fed.
        -- Off by default (the owner). foodItem: the food's item
        -- ID, one of FoodBuffs.FOODS; 0 is none.
        foodBuffs = false,
        foodItem = 0,
        -- buffOrder: buff keys, offered first in this order (empty: each
        -- class's own order). neverOffer: [buff key] = true, or false for a
        -- buff that's "Never offer" by default and you unticked (Righteous
        -- Fury, #44); unset follows the buff's default. They hold keys
        -- of any class, so a shared profile serves characters of any class;
        -- on Default each character has its own (#508).
        buffOrder = {},
        neverOffer = {},
        -- Who gets each buff in buff mode, 1.3.3's rules (BuffRules.lua):
        -- [buff key] = { rule, classes, always, never }. Empty: every buff
        -- gets everyone. Read only until the choice below is made (#408).
        whoGets = {},
        -- Who gets each buff, by place (BuffRules.lua, #408): [buff key] =
        -- { everyone, tanks, healers, damage, classes, always, never }, for
        -- strangers (no roles or names), parties, raids, and battlegrounds
        -- and arenas. Empty: each place's defaults. Flat fields, not one map
        -- of places: a settings line nests at most 6 deep (Serialize.lua).
        -- whoChoice: "pending" until the player chooses to keep 1.3.3's
        -- rules ("kept") or take the defaults ("new"); "pending" reads
        -- whoGets, as 1.3.3 did. Checked together in BuffRules.Repair.
        whoChoice = "pending",
        whoStrangers = {},
        whoParty = {},
        whoRaid = {},
        whoPvP = {},
        messages = DefaultMessages.buffBack,
    },
}

-- The buffBack settings each character keeps for itself (#508, the owner's
-- decision of 19 Nov 2026): weapon buffs, buff mode's key, self-buffs, the
-- buff order with its "Never offer" marks, and who gets each buff; food
-- buffs too, as weapon buffs (#544). The live
-- ones in ns.db.buffBack are the current character's (Profiles.lua keeps
-- each character's in db.characters), unless it uses a shared profile,
-- whose own they then are.
Config.CHARACTER_FIELDS = { "weaponBuffs", "weaponMain", "weaponOff", "weaponMainImbue", "weaponOffImbue",
    "foodBuffs", "foodItem", "buffModeKey",
    "selfBuffs", "buffOrder", "neverOffer", "whoGets", "whoChoice", "whoStrangers", "whoParty", "whoRaid", "whoPvP" }
Config.MAX_CHARACTERS = 200 -- characters whose own settings are kept, and characters seen
-- The weapon buff settings, reset once for every character by migration 9
-- (the owner's decision on #508, 19 Nov 2026).
Config.WEAPON_FIELDS = { "weaponBuffs", "weaponMain", "weaponOff", "weaponMainImbue", "weaponOffImbue" }

-- Screen anchors a saved frame position may use.
Config.ANCHORS = {
    CENTER = true, TOP = true, BOTTOM = true, LEFT = true, RIGHT = true,
    TOPLEFT = true, TOPRIGHT = true, BOTTOMLEFT = true, BOTTOMRIGHT = true,
}
Config.MAX_OFFSET = 4000 -- pixels from the anchor, either way

-- A saved frame position { point, x, y }, checked; a copy of default if unusable.
function Config.CleanPosition(position, default)
    if type(position) ~= "table" or not Config.ANCHORS[position.point] then
        return { point = default.point, x = default.x, y = default.y }
    end
    local limit = Config.MAX_OFFSET
    return {
        point = position.point,
        x = Util.ClampNumber(type(position.x) == "number" and math.floor(position.x + 0.5) or nil, -limit, limit, 0),
        y = Util.ClampNumber(type(position.y) == "number" and math.floor(position.y + 0.5) or nil, -limit, limit, 0),
    }
end

local function CopyList(list)
    local out = {}
    for i = 1, #list do out[i] = list[i] end
    return out
end

function Config.CleanMessage(text)
    if type(text) ~= "string" then return "" end
    return Util.Utf8Truncate(text, Util.MAX_CHAT_BYTES)
end

function Config.CleanUnknownName(text)
    if type(text) ~= "string" then return Config.DEFAULTS.buff.unknownName end
    return Util.Utf8Truncate(Util.StripChat(text), Config.LIMITS.unknownName.maxBytes)
end

-- How each field of a message type's settings is checked: function(value,
-- default) -> the value to keep. Every field in Config.DEFAULTS must have one
-- (spec/config_spec.lua checks), so a new field can't slip in unchecked.
local function Bool(value, default)
    if type(value) == "boolean" then return value end
    return default
end
-- The weapon buff kinds a hand may be set to (#45), in the options' order:
-- WeaponBuffs.KINDS describes each. "none" first. Each hand has two layers
-- (#619): a stone or oil (WEAPON_KINDS), and an imbue (WEAPON_IMBUE_KINDS).
Config.WEAPON_KINDS = { "none", "sharpening", "weightstone", "wizardOil", "manaOil" }
Config.WEAPON_IMBUE_KINDS = { "none", "instantPoison", "deadlyPoison", "cripplingPoison", "mindNumbingPoison",
    "woundPoison", "rockbiter", "flametongue", "frostbrand", "windfury", "firestone", "spellstone" }
local WEAPON_KIND_SET, WEAPON_IMBUE_SET = {}, {}
for _, key in ipairs(Config.WEAPON_KINDS) do WEAPON_KIND_SET[key] = true end
for _, key in ipairs(Config.WEAPON_IMBUE_KINDS) do WEAPON_IMBUE_SET[key] = true end
local function WeaponKind(value, default)
    if type(value) == "string" and WEAPON_KIND_SET[value] then return value end
    return default
end
-- A hand's imbue (#619). Before, one setting per hand held either layer: an
-- imbue saved there moves here, once, while this one is unset.
local function WeaponImbue(old)
    return function(value, default, src)
        if value == nil and type(src) == "table" then value = src[old] end
        if type(value) == "string" and WEAPON_IMBUE_SET[value] then return value end
        return default
    end
end
-- The food a character chose (#544): 0, or an item ID of FoodBuffs.FOODS;
-- anything else is the default. Read when settings load, after every file
-- has (FoodBuffs.lua comes after this one).
local function FoodItem(value, default)
    if value == 0 then return 0 end
    local foods = ns.FoodBuffs and ns.FoodBuffs.FOODS
    if foods and value ~= nil and foods[value] then return value end
    return default
end

local function Limited(field)
    return function(value, default)
        local limits = Config.LIMITS[field]
        return Util.ClampNumber(value, limits.min, limits.max, default)
    end
end
Config.FIELD_VALIDATORS = {
    enabled = Bool,
    sayLine = Bool,
    autoOnJoin = Bool,
    autoOnDeath = Bool,
    autoOnBuffed = Bool,
    autoOnMissing = Bool,
    autoOnCampfire = Bool,
    autoOffPull = Bool,
    autoOffDone = Bool,
    autoOffMinutes = Limited("autoOffMinutes"),
    topUpMinutes = Limited("topUpMinutes"),
    groupVersions = Bool,
    groupEnough = Limited("groupEnough"),
    bgPrepBuff = Bool,
    breathNearWater = Bool,
    requests = Bool,
    passersBy = Bool,
    selfBuffs = Bool,
    soloOwnBuffs = Bool,
    fastCastInForm = Bool,
    resurrect = Bool,
    weaponBuffs = Bool,
    weaponMain = WeaponKind,
    weaponOff = WeaponKind,
    weaponMainImbue = WeaponImbue("weaponMain"),
    weaponOffImbue = WeaponImbue("weaponOff"),
    foodBuffs = Bool,
    foodItem = FoodItem,
    unlocked = Bool,
    listBuffNames = Bool,
    quietInCities = Bool,
    receipts = Bool,
    showInCities = Bool,
    delay = Limited("delay"),
    repeatCooldown = Limited("repeatCooldown"),
    owedMinutes = Limited("owedMinutes"),
    renewPercent = Limited("renewPercent"),
    maxGreeters = Limited("maxGreeters"),
    thankStyle = function(value, default) return Config.THANK_STYLES[value] and value or default end,
    fallback = function(value, default) return Config.FALLBACKS[value] and value or default end,
    unknownName = function(value, default)
        if value == nil then return default end
        return Config.CleanUnknownName(value)
    end,
    position = function(value, default) return Config.CleanPosition(value, default) end,
    buffModeKey = function(value, default) return ns.BuffMode.IsValidKey(value) and value or default end,
    -- Known buff keys, each once; anything else is dropped. Not a list at
    -- all: the default (every class's own order).
    buffOrder = function(value, default)
        if type(value) ~= "table" then return CopyList(default) end
        local clean, seen = {}, {}
        for _, key in ipairs(value) do
            if type(key) == "string" and ns.BuffData.KEYS[key] and not seen[key] then
                seen[key] = true
                clean[#clean + 1] = key
            end
        end
        return clean
    end,
    neverOffer = function(value)
        local clean = {}
        if type(value) ~= "table" then return clean end
        for key, on in pairs(value) do
            -- false is kept too: it unticks a buff that's never offered by default (#44).
            if type(key) == "string" and ns.BuffData.KEYS[key] and (on == true or on == false) then
                clean[key] = on
            end
        end
        return clean
    end,
    whoGets = function(value) return ns.BuffRules.Clean(value) end,
    -- A damaged choice is worked out from the section's places' rules
    -- (section: the whole section as saved, the one validator that reads it).
    whoChoice = function(value, _, section) return ns.BuffRules.ChoiceFor(value, section) end,
    whoStrangers = function(value) return ns.BuffRules.CleanPlace(value, true) end,
    whoParty = function(value) return ns.BuffRules.CleanPlace(value) end,
    whoRaid = function(value) return ns.BuffRules.CleanPlace(value) end,
    whoPvP = function(value) return ns.BuffRules.CleanPlace(value) end,
    messages = function(value, default)
        if type(value) ~= "table" then return CopyList(default) end
        local clean = {}
        for i = 1, Config.NUM_MESSAGES do clean[i] = Config.CleanMessage(value[i]) end
        return clean
    end,
}

-- A clean copy of one type's settings: exactly the fields its defaults have,
-- each through its validator (given the value, its default, and the section
-- as saved, which only whoChoice reads, #408). Unknown keys (a hand-edited file, a pasted
-- settings line) are dropped, so nothing else can grow the saved file.
local function ValidateType(saved, defaults)
    local src = type(saved) == "table" and saved or {}
    local cfg = {}
    for key, default in pairs(defaults) do
        local validate = Config.FIELD_VALIDATORS[key]
        if validate then
            cfg[key] = validate(src[key], default, src)
        else
            cfg[key] = Util.DeepCopy(default) -- unreachable while the spec holds
        end
    end
    return cfg
end

-- The guild login defaults before 0.5.0 (only the first 10 ever shipped).
local OLD_GUILD_LOGIN = {
    "Welcome back, {name}!",
    "Hey {name}, good to see you online!",
    "Hi {name}! Hope you're having a great day.",
    "{name} is here! Welcome back.",
    "Welcome back, {name}. The guild missed you!",
    "Good to see you, {name}! Have fun out there.",
    "Hello {name}! Ready for some adventure?",
    "Greetings, {name}! Welcome back to Azeroth.",
    "Hey {name}, welcome back! Let us know if you need anything.",
    "o/ {name}! Glad you could join us.",
}

-- Up to 0.8.0, a whisper was a switch beside "how to thank", and the /say
-- fallback another (#101). A whisper replaces the line (an emote alone had
-- no line to whisper), and the fallback switched off is "do nothing". Run on
-- every load, not by version: a settings line written by hand carries no
-- version, and is taken as current. It changes nothing in settings already
-- in the new form, which always have a fallback once loaded.
local function UpgradeThankFields(buff)
    if type(buff) ~= "table" then return end
    if buff.useWhisper == true and (buff.thankStyle == nil or buff.thankStyle == "message"
        or buff.thankStyle == "both") then
        buff.thankStyle = "whisper"
    end
    if buff.fallback == nil and buff.fallbackToSay == false then buff.fallback = "none" end
    -- An emote-only thank-you used to /thank a caster it couldn't name, never
    -- a line in /say: that stays so, rather than starting /say lines (the
    -- owner's decision on #101). Loading drops the old fields afterwards.
    if buff.fallback == nil and buff.thankStyle == "emote" then buff.fallback = "emote" end
end

-- Each entry upgrades a saved file from version (key - 1) to key.
local MIGRATIONS = {
    [10] = function(db)
        -- Forever's GetRealmName() answers "" (#574): 1.5.2 to 1.7.2 keyed
        -- each character by realm and name, so no login found its own
        -- settings. On Default the live settings were then nobody's
        -- (characterLive false), shared by every character, and saved at each
        -- logout, weapon and food buffs included (they went off only at the
        -- next login). As put to the owner on #574: the first character whose name
        -- reads takes them as its own (Profiles.OnLogin, characterAdopt);
        -- every other character keeps its own record. Only on Default:
        -- OnLogin checks that, after loading has checked the profile.
        -- Nothing else changes.
        if db.characterLive == false then db.characterAdopt = true end
    end,
    [9] = function(db)
        -- Some buff settings became each character's own (#508). Weapon
        -- buffs are reset once, for every character: here, and in a stored
        -- profile or settings line from before as it is applied (it carries
        -- its version, so this runs on it then). The Default profile's other
        -- settings, as saved now, are kept as the seed: each character
        -- copies them once, as its own, at its first login since. They are
        -- the live ones, unless the account was on another profile: then
        -- Default's stored copy, brought up to date the same way. Nothing
        -- else changes.
        if type(db.buffBack) == "table" then
            for _, field in ipairs(Config.WEAPON_FIELDS) do
                db.buffBack[field] = Util.DeepCopy(Config.DEFAULTS.buffBack[field])
            end
            local default = db.buffBack
            local stored = type(db.profiles) == "table" and db.profiles.Default
            if db.activeProfile ~= nil and db.activeProfile ~= "Default" and type(stored) == "table" then
                local snapshot = Util.DeepCopy(stored)
                Config.Migrate(snapshot)
                default = type(snapshot.buffBack) == "table" and snapshot.buffBack or {}
            end
            db.characterSeed = { settings = Config.CharacterPart(default) }
        end
    end,
    [8] = function(db)
        -- Who gets each buff became a rule for each place (#408). Settings
        -- saved before it wait for the player's choice: until then the rules
        -- they had (whoGets) apply as they did. Nothing else changes.
        if type(db.buffBack) == "table" and db.buffBack.whoChoice == nil then
            db.buffBack.whoChoice = "pending"
        end
    end,
    [7] = function(db)
        -- The Guild Login delay default went from 3 to 15 seconds (#392). A
        -- saved delay still exactly 3 is the old default and becomes 15; any
        -- other value is the player's own. Runs once, by schema version.
        if type(db.guildLogin) == "table" and db.guildLogin.delay == 3 then
            db.guildLogin.delay = 15
        end
    end,
    [6] = function(db)
        -- 0.8.0 replaced every type's default lines with fantasy ones. A saved
        -- line still exactly the old (casual) default becomes the new one in
        -- its slot; lines you edited stay. The casual set can be loaded again.
        for _, msgType in ipairs(Config.TYPES) do
            local cfg = db[msgType]
            if type(cfg) == "table" and type(cfg.messages) == "table" then
                local old, new = CasualMessages[msgType], DefaultMessages[msgType]
                for i = 1, old and Config.NUM_MESSAGES or 0 do
                    if cfg.messages[i] ~= nil and cfg.messages[i] == old[i] then cfg.messages[i] = new[i] end
                end
            end
        end
    end,
    [5] = function(db)
        -- Guild login lines were rewritten: a saved line still exactly the old
        -- default becomes the 0.5.0 one in its slot; lines you edited stay.
        -- 0.5.0's lines are the casual set, so migration 6 takes it from there.
        if type(db.guildLogin) == "table" and type(db.guildLogin.messages) == "table" then
            local msgs = db.guildLogin.messages
            for i, old in ipairs(OLD_GUILD_LOGIN) do
                if msgs[i] == old then msgs[i] = CasualMessages.guildLogin[i] end
            end
        end
        -- Up to 0.4.2 each type had 10 lines; now 30. Keep the saved 10 (edits
        -- included) and fill the new slots with the 0.5.0 default lines.
        for _, msgType in ipairs(Config.TYPES) do
            local defaults, cfg = CasualMessages[msgType], db[msgType]
            if defaults and type(cfg) == "table" and type(cfg.messages) == "table" then
                for i = 11, #defaults do
                    if cfg.messages[i] == nil then cfg.messages[i] = defaults[i] end
                end
            end
        end
    end,
    [4] = function(db)
        -- 0.4.0 shipped Party Hello with one 180s cooldown for every group,
        -- which skipped the hello for a second group. It is now per leader
        -- and only guards against a rapid rejoin.
        if type(db.partyHello) == "table" and db.partyHello.repeatCooldown == 180 then
            db.partyHello.repeatCooldown = 30
        end
    end,
    [3] = function(db)
        -- Up to 0.2.2 a blank unknown-caster name meant "don't thank them";
        -- that is now the fallbackToSay switch, and the name is just wording.
        if type(db.buff) == "table" and db.buff.unknownName == "" then
            db.buff.fallbackToSay = false
            db.buff.unknownName = nil
        end
    end,
    [2] = function(db)
        -- 0.0.0 had a buff-only "cooldown" (seconds); every type now has repeatCooldown.
        if type(db.buff) == "table" and db.buff.cooldown ~= nil then
            if db.buff.repeatCooldown == nil then db.buff.repeatCooldown = db.buff.cooldown end
            db.buff.cooldown = nil
        end
    end,
}

-- Bring settings saved by an older version up to date. Also used on profile
-- snapshots and pasted settings lines, which carry the version they came from.
function Config.Migrate(db)
    local version = Util.ClampNumber(db.schemaVersion, 1, Config.SCHEMA_VERSION, 1)
    for v = version + 1, Config.SCHEMA_VERSION do
        if MIGRATIONS[v] then MIGRATIONS[v](db) end
    end
    UpgradeThankFields(db.buff)
    db.schemaVersion = Config.SCHEMA_VERSION
end

-- The ignore list's key for a full name: names match whatever their case.
-- (Lua's lower() folds only A-Z: "élodie" and "Élodie" stay different.)
function Config.IgnoreKey(fullName)
    return fullName:lower()
end

-- The full name an ignore-list entry holds, or nil if it is damaged. Entries
-- are [key] = full name, the key being the name's IgnoreKey; [full name] = true
-- (how this list was first saved) is read too.
function Config.IgnoreEntry(key, value)
    if type(key) ~= "string" then return nil end
    if value == true then return Util.FullName(key) end
    local full = type(value) == "string" and Util.FullName(value)
    if full and Config.IgnoreKey(full) == key then return full end
end

-- When lines went to each chat type lately (ChatQueue's cap, #35): [group]
-- = list of { t = GetTime(), w = time() }. Only the newest the cap could
-- ever need are kept. A reading that isn't a usable time becomes now, as the
-- cap reads it, so damage can only hold lines back for a minute, never let
-- more through.
Config.MAX_CAP_GROUPS = 16
local function Reading(value, now)
    if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then return now end
    return value
end
function Config.CleanChatCap(saved)
    local clean, groups = {}, 0
    if type(saved) ~= "table" then return clean end
    for key, list in pairs(saved) do
        if groups >= Config.MAX_CAP_GROUPS then break end
        if type(key) == "string" and #key <= 32 and type(list) == "table" then
            local stamps = {}
            for _, e in ipairs(list) do
                local t, w
                if type(e) == "table" then t, w = e.t, e.w end
                stamps[#stamps + 1] = { t = Reading(t, GetTime()), w = Reading(w, time()) }
            end
            local keep = {}
            for i = math.max(1, #stamps - Config.LIMITS.linesPerMinute.max + 1), #stamps do
                keep[#keep + 1] = stamps[i]
            end
            clean[key] = keep
            groups = groups + 1
        end
    end
    return clean
end

-- Players never greeted or thanked: [lowercased full name] = the full name
-- as typed (shown in lists). Returns a checked copy of list. Keys are rebuilt
-- from the names, so a damaged key can't hide an entry.
function Config.ValidIgnore(list)
    local ignore = {}
    if type(list) == "table" then
        local n = 0
        for key, value in pairs(list) do
            local full = Config.IgnoreEntry(key, value)
            if full and n < Config.MAX_IGNORED and not ignore[Config.IgnoreKey(full)] then
                ignore[Config.IgnoreKey(full)] = full
                n = n + 1
            end
        end
    end
    return ignore
end

-- The walkthrough (#47): db.walkthrough = { seen = the version of the
-- walkthrough last finished or skipped (0: none), firstRun = true while a
-- new install waits for it (the addon is off until it's finished or
-- skipped) }. When a release adds a walkthrough step, give the step this new
-- version as its `since` and raise the version to match: players who finished
-- an older one then see only the new steps (#169). A spec checks that
-- they agree (spec/walkthrough_spec.lua).
Config.WALKTHROUGH_VERSION = 8

-- A checked copy of the saved walkthrough state. None at all (settings from
-- before it): seen 0, so every step shows once, and not a first run, so the
-- switch is left alone. Damaged (no table, no whole number, below 0 or above
-- the current version): the same, every step once (#169). It is never a
-- first run, so damage never touches the addon's switch (the owner's spec on
-- #47): it never switches anyone off, and never switches on an addon the
-- player switched off. Finishing or skipping saves a good version, healing it.
function Config.ValidWalkthrough(saved)
    local latest = Config.WALKTHROUGH_VERSION
    if saved == nil then return { seen = 0, firstRun = false } end
    local seen = type(saved) == "table" and saved.seen
    if type(seen) ~= "number" or seen ~= math.floor(seen) or seen < 0 or seen > latest then
        return { seen = 0, firstRun = false }
    end
    return { seen = seen, firstRun = saved.firstRun == true and seen == 0 }
end


-- Everything in the saved file but the ledger (which checks itself as it's
-- used, and whose live entries a full check would change: see Ledger.Data).
local function ValidateSettings(db)
    if type(db.enabled) ~= "boolean" then db.enabled = true end
    if type(db.skipWhileAFK) ~= "boolean" then db.skipWhileAFK = Config.DEFAULTS.skipWhileAFK end
    local lines = Config.LIMITS.linesPerMinute
    db.linesPerMinute = Util.ClampNumber(db.linesPerMinute, lines.min, lines.max, Config.DEFAULTS.linesPerMinute)
    db.chatCap = Config.CleanChatCap(db.chatCap)
    if type(db.newVersionNotice) ~= "boolean" then db.newVersionNotice = Config.DEFAULTS.newVersionNotice end
    if type(db.problemReports) ~= "boolean" then db.problemReports = Config.DEFAULTS.problemReports end

    if type(db.minimap) ~= "table" then db.minimap = {} end
    db.minimap.angle = Util.ClampNumber(db.minimap.angle, 0, 360, 220)
    if type(db.minimap.hide) ~= "boolean" then db.minimap.hide = false end

    -- Diagnostics: a debug flag and the most recent log lines (strings only).
    if type(db.debug) ~= "boolean" then db.debug = false end
    db.walkthrough = Config.ValidWalkthrough(db.walkthrough)
    local log = {}
    if type(db.diagLog) == "table" then
        for _, line in ipairs(db.diagLog) do
            if type(line) == "string" then log[#log + 1] = Util.Utf8Truncate(line, 500) end
        end
    end
    while #log > Config.MAX_LOG do table.remove(log, 1) end
    db.diagLog = log

    for _, msgType in ipairs(Config.TYPES) do
        db[msgType] = ValidateType(db[msgType], Config.DEFAULTS[msgType])
    end
    -- Who gets each buff: the choice and the name cap, across fields (#408).
    ns.BuffRules.Repair(db.buffBack)

    -- Message rotation (see Messages.lua): line numbers still to use, and the
    -- last one used, per type. Anything malformed just starts a fresh round.
    local bags = {}
    if type(db.messageBags) == "table" then
        for _, msgType in ipairs(Config.TYPES) do
            local bag = db.messageBags[msgType]
            if type(bag) == "table" then
                local left = {}
                if type(bag.left) == "table" then
                    for _, i in ipairs(bag.left) do
                        if type(i) == "number" and i == math.floor(i) and i >= 1 and i <= Config.NUM_MESSAGES then
                            left[#left + 1] = i
                        end
                    end
                end
                local last = bag.last
                if type(last) ~= "number" or last < 1 or last > Config.NUM_MESSAGES then last = nil end
                bags[msgType] = { left = left, last = last }
            end
        end
    end
    db.messageBags = bags

    db.ignore = Config.ValidIgnore(db.ignore)

    ns.Profiles.Validate(db)

    -- Each guild's shared settings and who has the addon (#496).
    ns.GuildLead.Validate(db)

    -- A newer version heard of from other players (#641).
    ns.Updates.Validate(db)

    -- Saved problem reports (#642).
    ns.Reports.Validate(db)

    -- Snooze: wall-clock time (time()) it ends, or nil.
    -- Never further off than the longest snooze (a damaged file, or a clock
    -- that was wrong when you snoozed, mustn't mute the addon for good).
    if type(db.snoozeUntil) ~= "number" or db.snoozeUntil ~= db.snoozeUntil then
        db.snoozeUntil = nil
    else
        db.snoozeUntil = math.min(db.snoozeUntil, time() + Config.SNOOZE_MAX_SECONDS)
    end
end

-- The saved file as loaded: migrated, every value checked. Returns it.
-- No saved file at all is a first install: the addon starts off, and the
-- walkthrough turns it on (#47).
function Config.Load(saved)
    -- A first install has no rules to keep: it starts on the new ones (#408).
    local db = type(saved) == "table" and saved
        or { enabled = false, walkthrough = { seen = 0, firstRun = true }, buffBack = { whoChoice = "new" } }
    Config.Migrate(db)
    ValidateSettings(db)
    db.ledger = ns.Ledger.Validate(db.ledger)
    return db
end

-- Check the live settings again: after an error (Diag.OnError), since damage
-- done mid-session (another addon, a bad /run) can cause one, so it heals at
-- once instead of at the next reload. At most once a second, so an error
-- repeating every frame doesn't re-check the whole file every frame.
local lastRepairAt
function Config.Repair()
    if type(ns.db) ~= "table" then return end
    local now = GetTime()
    if lastRepairAt and now - lastRepairAt < Config.REPAIR_INTERVAL_SECONDS then return end
    lastRepairAt = now
    ValidateSettings(ns.db)
end

-- One message type's live settings section, for the options panel to read
-- and write. A section damaged mid-session (not a table: another addon, a
-- bad /run) would make it raise an error before anything healed it (#166).
-- So a damaged one asks for the whole-file repair, and if that didn't heal
-- it (one ran under a second ago), gets this type's defaults back at once.
function Config.Section(msgType)
    if type(ns.db[msgType]) ~= "table" then
        Config.Repair()
        if type(ns.db[msgType]) ~= "table" then ns.db[msgType] = Config.DefaultsFor(msgType) end
    end
    return ns.db[msgType]
end

-- Whether a field's checked value is the live one, tables by contents. The
-- checked value comes first: it is never cyclic, so the walk ends whatever
-- the live value holds.
local function Same(checked, live)
    if type(checked) ~= "table" or type(live) ~= "table" then return checked == live end
    for key, value in pairs(checked) do
        if not Same(value, live[key]) then return false end
    end
    for key in pairs(live) do
        if checked[key] == nil then return false end
    end
    return true
end

-- One field of a message type's live section, for the options panel to show
-- and write (#330). A field damaged mid-session (the wrong type, or a table
-- holding junk) would make it raise an error. So a field its check would
-- change asks for the whole-file repair, and if that didn't heal it (one ran
-- under a second ago), gets its checked value at once: its default, for
-- junk. A field the type doesn't have is nil.
function Config.Field(msgType, field)
    local default = Config.DEFAULTS[msgType][field]
    if default == nil then return nil end
    local validate = Config.FIELD_VALIDATORS[field]
    local cfg = Config.Section(msgType)
    if Same(validate(cfg[field], default, cfg), cfg[field]) then return cfg[field] end
    Config.Repair()
    cfg = Config.Section(msgType) -- the repair puts a new section in place
    local checked = validate(cfg[field], default, cfg)
    if not Same(checked, cfg[field]) then cfg[field] = checked end
    return cfg[field]
end

-- Check every field of a message type's live section (Config.Field), for
-- the options panel to fill from (#330).
function Config.CheckedSection(msgType)
    for field in pairs(Config.DEFAULTS[msgType]) do Config.Field(msgType, field) end
end

-- A copy of a buffBack section's character settings (#508): exactly
-- Config.CHARACTER_FIELDS, as they are (not checked).
function Config.CharacterPart(section)
    local out = {}
    for _, field in ipairs(Config.CHARACTER_FIELDS) do out[field] = Util.DeepCopy(section[field]) end
    return out
end

-- A checked copy of one character's settings (#508): each field checked as
-- the buffBack section's is, and who gets each buff checked across its
-- fields (BuffRules.Repair). Anything damaged gets its default.
function Config.ValidCharacter(saved)
    local section = ValidateType(type(saved) == "table" and saved or nil, Config.DEFAULTS.buffBack)
    ns.BuffRules.Repair(section)
    return Config.CharacterPart(section)
end

-- A new character's settings (#508): unset, the defaults. Like a first
-- install, it has no 1.3.3 rules to keep, so it starts on the new ones (#408).
function Config.UnsetCharacter()
    return Config.ValidCharacter({ whoChoice = "new" })
end

-- Fresh copy of one type's defaults.
function Config.DefaultsFor(msgType)
    return ValidateType(nil, Config.DEFAULTS[msgType])
end
