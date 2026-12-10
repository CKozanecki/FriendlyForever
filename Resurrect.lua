-- Resurrect with buff button (#599, the owner's decisions of 2026-12-09):
-- in buff mode, out of combat, the button offers your resurrection spell to
-- a dead party or raid member, before any buff. Off by default
-- (buffBack.resurrect, "Resurrect with buff button" on the Buffs tab).
-- Nothing here casts: like every offer, it is cast only by the secure
-- button on your press (BuffButton.lua).
--
-- Offered only when every one of these holds; anything that can't be read
-- offers nothing for that member (or nobody, when it's about you):
--   the setting is on, and you know your class's resurrection spell (the
--   out-of-combat ones only: Resurrection, Redemption, Ancestral Spirit,
--   and Forever's Revive for druids; never a battle resurrection such as
--   Rebirth);
--   you're alive, out of combat, and not casting;
--   your mana is at least the spell's own cost (no buffer: the owner);
--   they're in your party or raid, online, and dead or released (a ghost:
--   the owner), not feigning death, with no resurrection already on its
--   way to them (UnitHasIncomingResurrection), and the game's own range
--   check says your spell reaches them;
--   a member flagged for PvP only as a buff would be (GroupBuffs: never
--   while you aren't flagged, except inside with everyone there).
-- Riding (#589) holds it as it holds buffs: the button empties and hides
-- before any offer is read (BuffButton's ArmButton). A battle under way in
-- a battleground keeps the button quiet too (Battleground.lua).
-- Among several, the group's order: party1..4, or raid1..40.
local _, ns = ...
local Util = ns.Util
local Read = Util.ReadGameValues

local Resurrect = {}
ns.Resurrect = Resurrect

-- Each class's out-of-combat resurrection spell, by its English name, and
-- its ranks' spell IDs, highest first (docs/forever-facts.md,
-- "Resurrection"). Only these are ever offered: no battle resurrection
-- (the druid's Rebirth) is listed. The cast is by name, which casts your
-- highest rank, so a rank is only how the game's answers are told apart.
Resurrect.SPELLS = {
    PRIEST = { name = "Resurrection", ranks = { 20770, 10881, 10880, 2010, 2006 } },
    PALADIN = { name = "Redemption", ranks = { 20773, 20772, 10324, 10322, 7328 } },
    SHAMAN = { name = "Ancestral Spirit", ranks = { 20777, 20776, 20610, 20609, 2008 } },
    -- Forever gives druids an out-of-combat resurrection (Blizzard's class
    -- deep dive); Rebirth, their battle resurrection, is never offered.
    DRUID = { name = "Revive", ranks = { 1237951, 1237950, 1237949, 1237948, 437138 } },
}
-- After your resurrection reached them, they aren't offered it again for
-- this long: the time the game gives them to accept (Classic's 60 seconds,
-- unconfirmed on Forever, docs/forever-facts.md), while the game's own
-- answer (UnitHasIncomingResurrection) may not show it yet.
Resurrect.ACCEPT_SECONDS = 60
-- A refusal about them (out of range, out of sight) holds them this long,
-- as a buff's does (GroupBuffs.HELD_BACK_SECONDS); a right-click skips them
-- as long as a group member's skip (GroupBuffs.SKIP_SECONDS).
Resurrect.HELD_BACK_SECONDS = 10
Resurrect.SKIP_SECONDS = 300

local MANA = 0 -- Enum.PowerType.Mana

local given = {}    -- [name] = when your resurrection reached them
local heldBack = {} -- [name] = when the game refused your cast to them
local skipped = {}  -- [name] = when you right-clicked them

local function Recently(at, seconds)
    return at ~= nil and GetTime() - at >= 0 and GetTime() - at < seconds
end

-- The setting; a section lost mid-session reads as off (#387).
function Resurrect.On()
    local cfg = ns.db and ns.db.buffBack
    return type(cfg) == "table" and cfg.resurrect == true
end

-- Whether you know spell id: any of the client's answers that says yes
-- (as BuffData's).
local function Known(id)
    local book = C_SpellBook
    if type(book) == "table" then
        local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
        if Read(book.IsSpellInSpellBook, id, bank, false) == true or Read(book.IsSpellKnown, id, bank) == true then
            return true
        end
    end
    return Read(IsSpellKnown, id) == true or Read(IsPlayerSpell, id) == true
end

-- The client's name for spell id, or nil.
local function NameOf(id)
    local name = Read(C_Spell and C_Spell.GetSpellName, id)
    if type(name) ~= "string" then
        local info = Read(C_Spell and C_Spell.GetSpellInfo, id)
        name = type(info) == "table" and not Util.IsSecret(info) and info.name or nil
    end
    if Util.IsSecret(name) or type(name) ~= "string" then return nil end
    return name
end

-- Your resurrection spell: { name, rank (the highest rank you know, which
-- "/cast <name>" casts), ids = { [rank ID] = true }, icon }, or
-- nil when your class has none or you know no rank of it. A rank counts
-- only when the client names it as the spell (as a hand-listed buff, #350):
-- "/cast <name>" never casts another spell.
function Resurrect.Spell()
    local _, class = Read(UnitClass, "player")
    local spell = type(class) == "string" and Resurrect.SPELLS[class] or nil
    if not spell then return nil end
    local ids, known = {}, nil
    for _, id in ipairs(spell.ranks) do
        ids[id] = true
        if not known and Known(id) and NameOf(id) == spell.name then known = id end
    end
    if not known then return nil end
    local icon = Read(C_Spell and C_Spell.GetSpellTexture, known) or Read(GetSpellTexture, known)
    return { name = spell.name, rank = known, ids = ids, icon = icon }
end

-- Its mana cost as the game gives it for the rank "/cast <name>" casts (by
-- its ID, which the game and the UI simulator both take), or nil when that
-- can't be read: the game's cost entry in mana (its full cost), a plain number.
local function Cost(rank)
    local fn = C_Spell and C_Spell.GetSpellPowerCost
    if type(fn) ~= "function" then return nil end
    local ok, costs = pcall(fn, rank)
    if not ok or Util.IsSecret(costs) or type(costs) ~= "table" then return nil end
    for _, entry in ipairs(costs) do
        if Util.IsSecret(entry) or type(entry) ~= "table" then return nil end
        local kind, cost = entry.type, entry.cost
        if Util.IsSecret(kind) or Util.IsSecret(cost) then return nil end
        if kind == MANA then
            if type(cost) ~= "number" or cost ~= cost or cost < 0 then return nil end
            return cost
        end
    end
    -- No entry in mana: a cost that isn't mana can't be compared with it.
    return nil
end

-- Your mana now, a plain number, or nil.
local function Mana()
    local mana = Read(UnitPower, "player", MANA)
    if type(mana) ~= "number" or mana ~= mana then return nil end
    return mana
end

-- Whether you're casting: true, false, or nil when the game won't say. Any
-- answer at all (a name, or a secret) is a cast under way.
local function Casting()
    if type(UnitCastingInfo) ~= "function" then return nil end
    local ok, name = pcall(UnitCastingInfo, "player")
    if not ok then return nil end
    return name ~= nil
end

-- The resurrection spell's name while you're casting a rank of it (the
-- game's own answer, UnitCastingInfo's spell ID), or nil: the button holds
-- every offer meanwhile (BuffButton.lua), as the game would refuse any
-- press with "Another action is in progress". An answer that can't be read
-- holds nothing: a press then is only refused.
function Resurrect.CastingNow()
    if type(UnitCastingInfo) ~= "function" then return nil end
    local ok, _, _, _, _, _, _, _, _, id = pcall(UnitCastingInfo, "player")
    if not ok or Util.IsSecret(id) or type(id) ~= "number" then return nil end
    for _, spell in pairs(Resurrect.SPELLS) do
        for _, rank in ipairs(spell.ranks) do
            if rank == id then return spell.name end
        end
    end
end

-- Why you can't resurrect anyone now, or nil. Each answer about you that
-- can't be read is a reason too.
local function YouCant(spell)
    if InCombatLockdown() then return "you're in combat" end
    local fighting = Read(UnitAffectingCombat, "player")
    if fighting ~= false then return fighting and "you're in combat" or "can't tell whether you're in combat" end
    local dead = Read(UnitIsDeadOrGhost, "player")
    if dead ~= false then return dead and "you're dead" or "can't tell whether you're alive" end
    local casting = Casting()
    if casting ~= false then return casting and "you're casting" or "can't tell whether you're casting" end
    local cost, mana = Cost(spell.rank), Mana()
    if not cost or not mana then return "can't read your mana or " .. spell.name .. "'s cost" end
    if mana < cost then return string.format("not enough mana for %s (%d of %d)", spell.name, mana, cost) end
end

-- Why this member, already read as dead (Next), can't be resurrected now,
-- or nil if they may. Only a plain answer of the right kind lets them through.
local function TheyCant(unit, name, spell, flaggedOk)
    if Read(UnitIsConnected, unit) ~= true then return "not online" end
    -- A hunter feigning death isn't dead (and may read as dead).
    if Read(UnitIsFeignDeath, unit) ~= false then return "feigning death" end
    if Read(UnitHasIncomingResurrection, unit) ~= false then return "a resurrection is on its way" end
    if Recently(given[name], Resurrect.ACCEPT_SECONDS) then return "yours reached them" end
    if Recently(skipped[name], Resurrect.SKIP_SECONDS) then return "skipped for now (you right-clicked them)" end
    if Recently(heldBack[name], Resurrect.HELD_BACK_SECONDS) then return "the game refused your last cast" end
    if not flaggedOk and Read(UnitIsPVP, unit) ~= false then return "flagged for PvP" end
    if Util.InSpellRange(spell.rank, unit) ~= true then return "out of range" end
end

-- The group's slots: raid1..40 in a raid, party1..4 in a party, none
-- solo; nil when the game won't say which (GroupBuffs.RaidAnswer, #346).
local function Slots()
    local inRaid = ns.GroupBuffs.RaidAnswer()
    if inRaid == true then return "raid", 40 end
    local inGroup = Read(IsInGroup)
    if inRaid == false and inGroup == true then return "party", 4 end
    if inRaid == false and inGroup == false then return nil, 0 end
    return nil
end

-- The dead members your resurrection can reach now, in group order: each
-- { name, unit, spell, icon, castIds, ghost, resurrect = true } appended
-- to out (when given). Returns the first, or nil and why not (nil when the
-- setting is off, or you have no resurrection spell: then nothing is said).
-- Third, true when the look was whole: solo, or the group and you read,
-- every slot's member, whether it's you and whether they're dead read, and
-- (with out given) every dead member's name read and looked at (#602: buff
-- mode's first look after a login notes only from a whole one).
function Resurrect.Next(out)
    if not Resurrect.On() then return nil end
    local spell = Resurrect.Spell()
    if not spell then return nil end
    local prefix, count = Slots()
    if prefix == nil and count == 0 then return nil, nil, true end
    if prefix == nil then return nil, "can't tell who is in your group" end
    -- Anyone dead at all, before reading anything about you. A member the
    -- game plainly says is alive is forgotten by the notes about a death of
    -- theirs: a second death after they accepted, or after a refusal, is a
    -- new one, offered at once.
    local noted = next(given) ~= nil or next(heldBack) ~= nil
    local units, whole = {}, true
    for i = 1, count do
        local unit = prefix .. i
        local exists = Read(UnitExists, unit)
        local me = exists == true and Read(UnitIsUnit, unit, "player")
        if exists == true and me == false then
            local dead = Read(UnitIsDeadOrGhost, unit)
            if dead == true then
                units[#units + 1] = unit
            elseif dead == false then
                local name = noted and Util.UnitFullName(unit)
                if name then Resurrect.Forget(name) end
            else
                whole = false
            end
        elseif exists ~= false and me ~= true then
            -- Whether the slot holds someone else can't be read.
            whole = false
        end
    end
    if #units == 0 then return nil, nil, whole end
    local why = YouCant(spell)
    if why then return nil, "Resurrect: " .. why end
    local flaggedOk = ns.GroupBuffs.FlaggedMayBeBuffed()
    local first, firstWhy
    for _, unit in ipairs(units) do
        local name = Util.UnitFullName(unit)
        if name == nil then whole = false end
        local cant = name == nil and "a name can't be read" or TheyCant(unit, name, spell, flaggedOk)
        if cant then
            firstWhy = firstWhy or ((name and Util.DisplayName(name) or "a dead member") .. ": " .. cant)
        else
            local offer = { name = name, unit = unit, spell = spell.name, icon = spell.icon, castIds = spell.ids,
                ghost = Read(UnitIsGhost, unit) == true, resurrect = true }
            first = first or offer
            if not out then return first end
            out[#out + 1] = offer
        end
    end
    if first then return first, nil, whole end
    return nil, "Resurrect " .. firstWhy, whole
end

-- Whether a dead member is waiting for your resurrection now (buff mode's
-- turn-on and done checks, BuffModeAuto.lua).
function Resurrect.Waiting()
    return Resurrect.Next() ~= nil
end

-- Your resurrection reached them (the game said so): not offered again
-- while they may accept it.
function Resurrect.NoteGiven(name) given[name] = GetTime() end
-- The game refused it for a reason about them (out of range, say).
function Resurrect.NoteRefused(name) heldBack[name] = GetTime() end
-- Right-clicked on the button: skipped for a while.
function Resurrect.Skip(name) skipped[name] = GetTime() end
-- The game plainly shows them alive: the notes about a death of theirs go,
-- so another death is offered at once. Called by Next's scan and by every
-- UNIT_HEALTH buff mode reads (BuffModeAuto.OnUnitHealth), which runs
-- whether or not buff mode is on.
function Resurrect.Forget(name) given[name], heldBack[name] = nil, nil end

-- The macro that casts spellName on the group member in slot unit: aimed
-- with [@unit], so your target stays as it is and a released player (a
-- ghost, whom you can't see to target by name) is reached through their
-- slot. [help] casts only on a friendly unit, and [nocombat] never in a
-- fight (the button also empties as one starts). The slot is read again at
-- every press (BuffButton re-arms before each), and the game refuses a
-- resurrection on anyone alive. nil when a part isn't safe.
function Resurrect.Macro(unit, spellName)
    if type(unit) ~= "string" or not (unit:match("^party[1-4]$") or unit:match("^raid[1-9]%d?$")) then return nil end
    if unit:match("^raid(%d+)$") and tonumber(unit:match("^raid(%d+)$")) > 40 then return nil end
    if not ns.BuffButton.IsSafeMacroArgument(spellName) then return nil end
    local text = "/cast [@" .. unit .. ",help,nocombat] " .. spellName
    if #text > ns.BuffButton.MACRO_MAX_LENGTH then return nil end
    return text
end

-- Forget the old notes.
function Resurrect.Prune()
    for _, list in ipairs({ given, heldBack, skipped }) do
        for name, at in pairs(list) do
            if not Recently(at, math.max(Resurrect.ACCEPT_SECONDS, Resurrect.SKIP_SECONDS)) then list[name] = nil end
        end
    end
end
