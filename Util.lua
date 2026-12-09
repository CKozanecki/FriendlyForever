-- Pure helpers with no game state. Everything that turns untrusted text
-- (system messages, user-edited templates, player and spell names) into
-- something we send to chat goes through here.
local _, ns = ...

local Util = {}
ns.Util = Util

-- Hard limit the server enforces on a single chat message, in bytes.
Util.MAX_CHAT_BYTES = 255

-- Midnight-era clients can hand addons "secret" values in restricted
-- contexts. They must never be compared, concatenated or sent.
function Util.IsSecret(value)
    if value == nil then return false end
    if issecretvalue and issecretvalue(value) then return true end
    if type(value) == "table" and issecrettable and issecrettable(value) then return true end
    return false
end

-- value, or nil plus true when it is secret. Testing a secret in an `if`,
-- comparing it or indexing it raises an error, so read every field of
-- game data through this before using it.
function Util.Readable(value)
    if Util.IsSecret(value) then return nil, true end
    return value, false
end

-- Convert a Blizzard format string such as ERR_GUILD_JOIN_S ("%s has joined
-- the guild.") into an anchored Lua pattern with one capture per %s, so
-- system messages are recognised in every client language.
function Util.FormatToPattern(fmt)
    if type(fmt) ~= "string" or fmt == "" then return nil end
    local p = fmt:gsub("%%%d*%$?s", "\001"):gsub("%%%d*%$?d", "\002")
    p = p:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
    p = p:gsub("\001", "(.-)"):gsub("\002", "%%d+")
    return "^" .. p .. "$"
end

-- Remove anything the chat system could interpret: "|" starts UI escape
-- sequences (links, colours, textures) and is rejected or abused in sent
-- messages, and control characters have no business in chat.
function Util.StripChat(text)
    if type(text) ~= "string" then return "" end
    text = text:gsub("|", ""):gsub("[%z\1-\31\127]", " ")
    text = text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return text
end

-- Cut a string to at most maxBytes without splitting a UTF-8 character.
function Util.Utf8Truncate(text, maxBytes)
    if #text <= maxBytes then return text end
    local cut = maxBytes
    while cut > 0 do
        local nextByte = text:byte(cut + 1)
        -- 0x80-0xBF are continuation bytes: the character straddles the cut.
        if nextByte < 0x80 or nextByte >= 0xC0 then break end
        cut = cut - 1
    end
    return text:sub(1, cut)
end

-- {"A"} -> "A", {"A", "B"} -> "A and B", {"A", "B", "C"} -> "A, B and C"
function Util.JoinList(items, conjunction)
    local n = #items
    if n == 0 then return "" end
    if n == 1 then return items[1] end
    return table.concat(items, ", ", 1, n - 1) .. " " .. (conjunction or "and") .. " " .. items[n]
end

-- What a known placeholder says when a message has no value for it (or only
-- a blank one), so it never reaches chat unfilled (#319). The flavour
-- placeholders have their own (Flavour.FALLBACK).
Util.PLACEHOLDER_FALLBACKS = { buff = "buff", name = "friend", fullname = "friend" }

-- Fill {placeholders} in a template, whatever their case: {Buff}, {BUFF} and
-- {buff} are one placeholder (#319). Every var is named in lower case.
-- Unknown placeholders are left as typed, so a typo shows in the preview.
-- Values are inserted literally (no pattern or escape interpretation), and
-- the result is sanitised and cut to the chat length limit.
function Util.Render(template, vars)
    if type(template) ~= "string" then return nil end
    local out = template:gsub("{(%a+)}", function(key)
        key = key:lower()
        local value = vars[key]
        if value ~= nil then value = Util.StripChat(tostring(value)) end
        if value == nil or value == "" then return Util.PLACEHOLDER_FALLBACKS[key] or value end
        return value
    end)
    out = Util.StripChat(out)
    if out == "" then return nil end
    return Util.Utf8Truncate(out, Util.MAX_CHAT_BYTES)
end

-- WoW Forever characters have a first name AND a surname ("Nikki-Shifts");
-- the pair is the player's identity (there are no realms). Never shorten a
-- name to its first part except for display: the game can't find "Nikki".

-- One part of a name: letters only (may be multi-byte), 2-12 characters.
local function ValidNamePart(part)
    return type(part) == "string" and #part >= 2 and #part <= 48 and not part:find("[%s%c%p%d]")
end

-- Canonical full name, "First-Surname" (or "First" if the game gave no
-- surname), or nil if missing, secret or not a plausible player name.
-- Accepts "First-Surname", "First Surname", or the first name with the
-- surname as a separate value (UnitName's second return). A second value
-- that isn't a plausible surname is ignored rather than trusted.
function Util.FullName(name, surname)
    if Util.IsSecret(name) or type(name) ~= "string" then return nil end
    local first, last = name:match("^([^%-%s]+)[%-%s]([^%-%s]+)$")
    if not first then first = name end
    if not ValidNamePart(first) then return nil end
    if last then
        if not ValidNamePart(last) then return nil end
    elseif not Util.IsSecret(surname) and ValidNamePart(surname) then
        last = surname
    end
    return last and (first .. "-" .. last) or first
end

-- "Nikki" from "Nikki-Shifts": for addressing someone in a message only.
function Util.FirstName(fullName)
    return (fullName:match("^[^%-]+"))
end

-- "Nikki Shifts" from "Nikki-Shifts": the name as players see it.
function Util.DisplayName(fullName)
    return (fullName:gsub("%-", " "))
end

-- Placeholder values for a player: {name} is the first name, {fullname}
-- the whole name.
function Util.NameVars(fullName)
    return { name = Util.FirstName(fullName), fullname = Util.DisplayName(fullName) }
end

-- The name the client gives a unit whose details haven't loaded yet (a
-- player who just joined your group): UNKNOWNOBJECT, "Unknown" in English.
-- It is nobody's name. "Unknown" when the global is missing or unreadable.
local function UnloadedName()
    local text = Util.Readable(UNKNOWNOBJECT)
    if type(text) ~= "string" or text == "" then return "Unknown" end
    return text
end

-- Full name of a unit token ("player", "target", ...), or nil, also while
-- the client still calls them UNKNOWNOBJECT (#99).
function Util.UnitFullName(unit)
    local name, surname = UnitName(unit)
    local full = Util.FullName(name, surname)
    -- A name came back, so the first value is plain text: safe to compare.
    if full == nil or name == UnloadedName() then return nil end
    return full
end

-- Up to three values from a game function, for reads that may fail: each is
-- nil when secret, and all are nil when the function is missing or throws.
function Util.ReadGameValues(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c = pcall(fn, ...)
    if not ok then return nil end
    if Util.IsSecret(a) then a = nil end
    if Util.IsSecret(b) then b = nil end
    if Util.IsSecret(c) then c = nil end
    return a, b, c
end

-- Whether one of your own buffs is plainly a mount's (#589). A mount shows
-- on you as a buff of its spell, and C_MountJournal.GetMountFromSpell
-- names the mount a spell summons (nil for any other spell). It only ever
-- adds a yes to IsMounted(): a buff, a spell ID or an answer that can't be
-- read (a secret, an error, a missing API, junk) is passed over, so buffs
-- that can't be read keep the rules they have elsewhere (#466).
local function WearsMount()
    local auras = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    local mountFrom = C_MountJournal and C_MountJournal.GetMountFromSpell
    if type(auras) ~= "function" or type(mountFrom) ~= "function" then return false end
    for i = 1, ns.Offers.MAX_AURAS do
        local ok, aura = pcall(auras, "player", i, "HELPFUL")
        if not ok or aura == nil then return false end
        -- Read with no test of its own: "x and aura.spellId or nil" would
        -- test a secret spell ID for truth, which raises in the game.
        local id
        if type(aura) == "table" and not Util.IsSecret(aura) then id = aura.spellId end
        if not Util.IsSecret(id) and type(id) == "number" then
            local _, mount = pcall(mountFrom, id) -- an error gives its message: not a number
            if not Util.IsSecret(mount) and type(mount) == "number" then return true end
        end
    end
    return false
end

-- Why you're riding (#589): mounted or on a flight path, or nil when you're
-- not; and whether it passes by itself (true: "can't tell", not settled).
-- A press now would take you off your mount, so the buff button offers
-- nothing while this says anything (BuffButton's NextOffer), and self-,
-- weapon and food buffs hold theirs (#44, #45, #544). Three signals, and
-- any one says so: UnitOnTaxi("player"), IsMounted() (true on a flight
-- path too: the owner, in game, #589), and a mount's buff on you
-- (WearsMount), for a mount IsMounted() might not count. A flight path is
-- named first, so the button says which. IsMounted() and UnitOnTaxi must
-- each answer exactly false for "not": one that can't be read counts as
-- riding (the pessimistic side: a stray press costs your mount). The
-- mount's buff only adds a yes.
function Util.Riding()
    local taxi = Util.ReadGameValues(UnitOnTaxi, "player")
    if taxi == true then return "you're on a flight path", false end
    local mounted = Util.ReadGameValues(IsMounted)
    if mounted == true then return "you're mounted", false end
    if mounted ~= false then return "can't tell whether you're mounted", true end
    if taxi ~= false then return "can't tell whether you're on a flight path", true end
    if WearsMount() then return "you're mounted", false end
end

-- Whether your spell can reach the unit: false when the game says it
-- can't, true when it says it can, nil when it won't say (a secret, or no
-- answer). Shared by buff mode (GroupBuffs.lua) and buff back (#270).
function Util.InSpellRange(spell, unit)
    local inRange = Util.ReadGameValues(C_Spell and C_Spell.IsSpellInRange, spell, unit)
    if inRange == nil then inRange = Util.ReadGameValues(IsSpellInRange, spell, unit) end
    if inRange == false or inRange == 0 then return false end
    if inRange == true or inRange == 1 then return true end
end

-- Whether you put up a buff whose caster the game gives as source (an
-- aura's sourceUnit): true, false, or nil when that can't be read. A caster
-- the game doesn't name (nil) is someone outside your group, not you (the
-- owner's decision on #256: the game names a group member's caster). A
-- secret is never compared.
function Util.CastByYou(source)
    if source == nil then return false end
    if Util.IsSecret(source) or type(source) ~= "string" then return nil end
    return Util.ReadGameValues(UnitIsUnit, source, "player")
end

-- A unit's class, only while the unit is still the expected player (unit
-- tokens such as nameplates are reused): the name players read ("Mage") and
-- the file name ("MAGE"), each nil when unknown.
function Util.UnitClassIf(unit, expectedFullName)
    if not unit or Util.UnitFullName(unit) ~= expectedFullName then return nil end
    local name, file = Util.ReadGameValues(UnitClass, unit)
    if type(name) ~= "string" or name == "" then name = nil end
    if type(file) ~= "string" or file == "" then file = nil end
    return name, file
end

-- A copy of a value, tables copied all the way down (plain data only).
function Util.DeepCopy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = Util.DeepCopy(v) end
    return out
end

-- Whole number within [min, max]; anything that isn't a number gets default.
function Util.ClampNumber(value, min, max, default)
    if type(value) ~= "number" or value ~= value then return default end
    value = math.floor(value)
    if value < min then return min end
    if value > max then return max end
    return value
end
