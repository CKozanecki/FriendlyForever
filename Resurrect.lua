-- The resurrect button's rules (#606, the owner's decisions of 2026-12-10;
-- first built on the buff button by #599): whom your out-of-combat
-- resurrection spell goes to next, out of combat, with the setting on
-- (buffBack.resurrect, "Resurrect button" on the Buffs tab, off by
-- default). Nothing here casts: only the resurrect button does, a secure
-- button, on your click or its key (ResurrectButton.lua). Buff mode has no
-- part in it: it shows with buff mode off, and never turns buff mode on.
--
-- The button is there whenever someone in your group is dead and you're out
-- of combat (the owner, #640): lit when your resurrection can go to someone
-- now, dimmed with the reason above it when it can't. It is never there at
-- all, whoever is dead, when:
--   the setting is off, or you don't know your class's resurrection spell
--   (the out-of-combat ones only: Resurrection, Redemption, Ancestral
--   Spirit, and Forever's Revive for druids; never a battle resurrection
--   such as Rebirth);
--   you're in combat, mounted or on a flight path (#589), or in a
--   battleground, its preparation phase included (the owner, #605, #606);
--   you're dead yourself.
--
-- Someone dead (or released, a ghost: the owner) in your party or raid is
-- passed over only for a plain reason: offline, a resurrection on its way to
-- them or waiting for them to accept, out of range, or flagged for PvP when
-- a buff wouldn't go to them either (GroupBuffs). An answer the game doesn't
-- give is no reason (#640): on Forever your own mana is always a secret
-- value, and waiting for a plain number hid the button from everyone. A
-- press the game refuses costs nothing, says why, and the next press tries
-- the next member. The exceptions are combat, where you are, and a PvP flag:
-- those must be read plainly.
--
-- Who comes first (the owner, #606):
--   1. members who can resurrect others: a priest, paladin, shaman or druid
--      at the level their class learns it (LEARNED_AT);
--   2. the tank (BuffRules.IsTank: the group role, or a raid's Main Tank);
--   3. everyone else.
-- Within each, the nearest first where the game gives a distance
-- (UnitDistanceSquared, which it gives only outside instances), then those
-- it gives none for, in the group's order (party1..4, raid1..40). Before
-- all that: those the game plainly says are in range come before those it
-- gives no range for, and one it just refused comes last (#640).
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
-- A refusal about them (out of range, out of sight), or a press the game
-- cast nothing for, puts them last for this long, so the next press tries
-- the next member. Last, not left out (#640): with nobody else to try, a
-- press tries them again at once, as you step closer.
Resurrect.HELD_BACK_SECONDS = 10
-- The level each class learns its resurrection spell: its first rank's,
-- from Forever's data (docs/forever-facts.md, "Resurrection (#599)"). A
-- dead member of one of these classes at that level or above can resurrect
-- others, and comes first (#606). A level that can't be read doesn't count.
Resurrect.LEARNED_AT = { PRIEST = 10, PALADIN = 12, SHAMAN = 12, DRUID = 12 }

-- Why a dead member can't have your resurrection now: label, above the
-- dimmed button in brackets (the owner's wording, #640), and why, for
-- /friendly buffback. The one the button shows is the first here that holds
-- for anyone, in the order #640 lists them.
local REASONS = {
    { key = "range", label = "out of range", why = "out of range" },
    { key = "incoming", label = "already being resurrected", why = "a resurrection is on its way" },
    { key = "given", label = "waiting for them to accept", why = "yours reached them" },
    { key = "pvp", label = "flagged for PvP", why = "flagged for PvP" },
    { key = "offline", label = "offline", why = "not online" },
    { key = "name", label = "name not loaded yet", why = "a name can't be read" },
}
local REASON = {}
for order, reason in ipairs(REASONS) do
    reason.order = order
    REASON[reason.key] = reason
end
-- And why you can't cast it at all now.
local NO_MANA = { label = "not enough mana", why = "not enough mana" }
local CASTING = { label = "you're casting", why = "you're casting" }

local given = {}    -- [name] = when your resurrection reached them
local heldBack = {} -- [name] = when the game refused your cast to them

local function Recently(at, seconds)
    return at ~= nil and GetTime() - at >= 0 and GetTime() - at < seconds
end

-- The setting, while the addon is on (/friendly off, or the minimap
-- button's right-click, turns everything off: #606's architecture review);
-- a section lost mid-session reads as off (#387).
function Resurrect.On()
    local cfg = ns.db and ns.db.buffBack
    return ns.db ~= nil and ns.db.enabled == true and type(cfg) == "table" and cfg.resurrect == true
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
        if Util.IsSecret(info) or type(info) ~= "table" then return nil end
        name = info.name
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

-- Whether you're plainly short of mana for the rank "/cast <name>" casts, by
-- the game's own answer (IsSpellUsable's second). Your mana is never read:
-- on Forever it is always a secret value to an addon (#640), and a free
-- spell's cost may be no list at all (#621). No plain answer isn't short: a
-- press then is only refused.
local function ShortOfMana(rank)
    local fn = C_Spell and C_Spell.IsSpellUsable
    if type(fn) ~= "function" then fn = IsUsableSpell end
    local _, noPower = Read(fn, rank)
    return noPower == true
end

-- Whether you're casting: any answer at all (a name, or a secret) is a cast
-- under way.
local function Casting()
    if type(UnitCastingInfo) ~= "function" then return false end
    local ok, name = pcall(UnitCastingInfo, "player")
    return ok and name ~= nil
end

-- The resurrection spell's name while you're casting a rank of it (the
-- game's own answer, UnitCastingInfo's spell ID), or nil: the resurrect
-- button holds meanwhile (ResurrectButton.lua), as the game would refuse
-- any press with "Another action is in progress". An answer that can't be
-- read holds nothing: a press then is only refused.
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

-- Why the resurrect button can't be there at all now, or nil (the owner,
-- #606): in combat, in a battleground (its preparation phase too, #605),
-- mounted or on a flight path (#589, as the buff button), or while you're
-- dead yourself. Only a plain answer about a fight and where you are lets it
-- show; riding (Util.Riding, as the buff button) and being dead are believed
-- only on a plain yes.
function Resurrect.Never()
    if InCombatLockdown() then return "you're in combat" end
    local fighting = Read(UnitAffectingCombat, "player")
    if fighting ~= false then return fighting and "you're in combat" or "can't tell whether you're in combat" end
    local _, kind = Read(IsInInstance)
    if type(kind) ~= "string" then return "can't tell whether you're in a battleground" end
    if kind == "pvp" then return "you're in a battleground" end
    if Read(UnitIsDeadOrGhost, "player") == true then return "you're dead" end
    return Util.Riding()
end

-- Whether your resurrection reaches them: true, false, or nil when the game
-- won't say. Its own range check for the spell, by the rank's ID and then by
-- name. With no answer, a body the game plainly says isn't in view is out of
-- range; a released player's isn't judged so, since it may be their ghost
-- that's out of view.
local function InReach(spell, unit)
    local inRange = Util.InSpellRange(spell.rank, unit)
    if inRange == nil then inRange = Util.InSpellRange(spell.name, unit) end
    if inRange == nil and Read(UnitIsVisible, unit) == false and Read(UnitIsGhost, unit) == false then
        return false
    end
    return inRange
end

-- Why this dead member can't be resurrected now (one of REASONS), or nil if
-- they may.
local function TheyCant(unit, name, inRange, flaggedOk)
    if name == nil then return REASON.name end
    if Read(UnitIsConnected, unit) == false then return REASON.offline end
    -- Yours first: the game may still say one is on its way while they decide.
    if Recently(given[name], Resurrect.ACCEPT_SECONDS) then return REASON.given end
    -- No resurrection on its way may be a nil (#640), so only a plain yes counts.
    if Read(UnitHasIncomingResurrection, unit) == true then return REASON.incoming end
    if not flaggedOk and Read(UnitIsPVP, unit) ~= false then return REASON.pvp end
    if inRange == false then return REASON.range end
end

-- The group's slots: raid1..40 in a raid, party1..4 in a party, none solo.
-- Whether it's a raid that can't be read is settled by a first raid slot;
-- any slot of either kind holds a member of your group (#640).
local function Slots()
    if Read(IsInRaid) == true or Read(UnitExists, "raid1") == true then return "raid", 40 end
    if Read(IsInGroup) == false then return nil, 0 end
    return "party", 4
end

-- The slots of the members the game plainly says are dead (or released),
-- in group order, you left out; and those of hunters plainly feigning death,
-- who aren't dead (but may read as dead). A member the game plainly says is
-- alive is forgotten by the notes about a death of theirs: a second death
-- after they accepted, or after a refusal, is a new one, offered at once.
local function DeadSlots()
    local prefix, count = Slots()
    local noted = next(given) ~= nil or next(heldBack) ~= nil
    local units, feigning = {}, {}
    for i = 1, count do
        local unit = prefix .. i
        if Read(UnitExists, unit) == true and Read(UnitIsUnit, unit, "player") ~= true then
            local dead = Read(UnitIsDeadOrGhost, unit)
            if dead == true and Read(UnitIsFeignDeath, unit) == true then
                feigning[#feigning + 1] = unit
            elseif dead == true then
                units[#units + 1] = unit
            elseif dead == false and noted then
                local name = Util.UnitFullName(unit)
                if name then Resurrect.Forget(name) end
            end
        end
    end
    return units, feigning
end

-- Whether the resurrect button keeps looking (ResurrectButton.Refresh): all
-- the while you could resurrect someone, in any group, since no event is sure
-- to tell of every death (#640). Only a plain no stops it: turning the
-- setting on, learning the spell and joining a group each look again.
function Resurrect.Watching()
    return Resurrect.On() and Read(IsInGroup) ~= false and Resurrect.Spell() ~= nil
end

-- Whether a dead member can resurrect others (#606): their class has a
-- resurrection spell here, and they're at the level it's learned.
local function CanResurrect(unit)
    local _, class = Read(UnitClass, unit)
    local at = type(class) == "string" and Resurrect.LEARNED_AT[class] or nil
    if not at then return false end
    local level = Read(UnitLevel, unit)
    return type(level) == "number" and level >= at
end

-- Which of the owner's groups a dead member is in (#606): 1, those who can
-- resurrect others; 2, the tank; 3, everyone else. A role that can't be
-- read isn't a tank's: it only decides the order, never whether.
function Resurrect.Rank(unit)
    if CanResurrect(unit) then return 1 end
    if ns.BuffRules.IsTank(unit) == true then return 2 end
    return 3
end

-- How far a member is, squared, where the game says (UnitDistanceSquared's
-- second answer true; it gives none inside an instance), else nil.
function Resurrect.Distance(unit)
    local distance, checked = Read(UnitDistanceSquared, unit)
    if checked ~= true or type(distance) ~= "number" or distance ~= distance or distance < 0 then return nil end
    return distance
end

-- The order: one the game just refused last, the longest ago first; those
-- plainly in range before those whose range it won't say (#640). Then the
-- owner's (#606): the group first, then the nearest where the distance is
-- known, those with none after them, then the group's order.
local function Before(a, b)
    if (a.held ~= nil) ~= (b.held ~= nil) then return a.held == nil end
    if a.held and a.held ~= b.held then return a.held < b.held end
    if a.inRange ~= b.inRange then return a.inRange end
    if a.rank ~= b.rank then return a.rank < b.rank end
    if (a.distance ~= nil) ~= (b.distance ~= nil) then return a.distance ~= nil end
    if a.distance and a.distance ~= b.distance then return a.distance < b.distance end
    return a.slot < b.slot
end

-- Every dead member, in that order: { name, unit, spell, icon, castIds,
-- ghost, rank, inRange (true only when the game plainly says so), cant (one of
-- REASONS, or nil when they may be resurrected) }.
local function Dead(spell, units)
    local flaggedOk = ns.GroupBuffs.FlaggedMayBeBuffed()
    local dead = {}
    for slot, unit in ipairs(units) do
        local name = Util.UnitFullName(unit)
        local inRange = InReach(spell, unit)
        local held = heldBack[name]
        dead[slot] = { name = name, unit = unit, spell = spell.name, icon = spell.icon, castIds = spell.ids,
            ghost = Read(UnitIsGhost, unit) == true, rank = Resurrect.Rank(unit),
            distance = Resurrect.Distance(unit), slot = slot, inRange = inRange == true,
            held = Recently(held, Resurrect.HELD_BACK_SECONDS) and held or nil,
            cant = TheyCant(unit, name, inRange, flaggedOk) }
    end
    table.sort(dead, Before)
    return dead
end

-- Whom to resurrect now: the first of the dead members your resurrection may
-- go to, in order, each appended to out (when given). Otherwise nil, why not
-- (nil when the setting is off, you have no resurrection spell, or nobody is
-- dead: then there is nothing to say), and, when the button is there dimmed
-- (#640), whom it shows and the label above it: { member, label }.
function Resurrect.Next(out)
    if not Resurrect.On() then return nil end
    local spell = Resurrect.Spell()
    if not spell then return nil end
    -- Anyone dead at all, before reading anything about you.
    local units = DeadSlots()
    if #units == 0 then return nil end
    local never = Resurrect.Never()
    if never then return nil, never end
    local first, blocked
    local casting, short = Casting(), ShortOfMana(spell.rank)
    for _, member in ipairs(Dead(spell, units)) do
        if member.cant then
            if not blocked or member.cant.order < blocked.cant.order then blocked = member end
        else
            first = first or member
            if out and not casting and not short then out[#out + 1] = member end
        end
    end
    if first then
        local you = casting and CASTING or short and NO_MANA or nil
        if not you then return first end
        return nil, you.why, { member = first, label = you.label }
    end
    return nil, (blocked.name and Util.DisplayName(blocked.name) or "a dead member") .. ": " .. blocked.cant.why,
        { member = blocked, label = blocked.cant.label }
end

-- Whether the addon's own checks say your resurrection may go to them now.
function Resurrect.Offers(name)
    local offered = {}
    Resurrect.Next(offered)
    for _, member in ipairs(offered) do
        if member.name == name then return true end
    end
    return false
end

-- For /friendly buffback (#640): a line for each dead member, whether your
-- resurrection may go to them now or why not, and what the game said about
-- their range; then one for your mana. Nothing when there is nobody, or you
-- have no resurrection spell.
function Resurrect.Lines()
    local lines = {}
    local spell = Resurrect.Spell()
    if not spell then return lines end
    local units, feigning = DeadSlots()
    for _, member in ipairs(Dead(spell, units)) do
        local range = InReach(spell, member.unit)
        lines[#lines + 1] = string.format("%s (%s%s): %s; in range: %s",
            member.name and Util.DisplayName(member.name) or "a dead member", member.unit,
            member.ghost and ", released" or "",
            member.cant and member.cant.why or "can be resurrected" .. (member.held and ", just refused" or ""),
            range == nil and "the game won't say" or range and "yes" or "no")
    end
    for _, unit in ipairs(feigning) do
        local name = Util.UnitFullName(unit)
        lines[#lines + 1] = (name and Util.DisplayName(name) or "a member") .. " (" .. unit .. "): feigning death"
    end
    if #units > 0 then
        lines[#lines + 1] = "mana for " .. spell.name .. ": " .. (ShortOfMana(spell.rank) and "not enough" or "enough")
    end
    return lines
end

-- Your resurrection reached them (the game said so): not offered again
-- while they may accept it.
function Resurrect.NoteGiven(name) given[name] = GetTime() end
-- The game refused it for a reason about them (out of range, say), or cast
-- nothing for the press: last for a moment, so the next press tries the next.
function Resurrect.NoteRefused(name) heldBack[name] = GetTime() end
-- The game plainly shows them alive: the notes about a death of theirs go,
-- so another death is offered at once. Called by Next's scan and on every
-- UNIT_HEALTH the resurrect button hears (ResurrectButton.lua).
function Resurrect.Forget(name) given[name], heldBack[name] = nil, nil end

-- The macro that casts spellName on the group member in slot unit: aimed
-- with [@unit], so your target stays as it is and a released player (a
-- ghost, whom you can't see to target by name) is reached through their
-- slot. [dead] casts only on someone dead or released (the game's
-- UnitIsDeadOrGhost; whether [help] holds for a ghost isn't known, #640),
-- and [nocombat] never in a fight (the button also empties as one starts).
-- The slot is read again at every press (ResurrectButton re-arms before
-- each). nil when a part isn't safe.
function Resurrect.Macro(unit, spellName)
    if type(unit) ~= "string" or not (unit:match("^party[1-4]$") or unit:match("^raid[1-9]%d?$")) then return nil end
    if unit:match("^raid(%d+)$") and tonumber(unit:match("^raid(%d+)$")) > 40 then return nil end
    if not ns.BuffButton.IsSafeMacroArgument(spellName) then return nil end
    local text = "/cast [@" .. unit .. ",dead,nocombat] " .. spellName
    if #text > ns.BuffButton.MACRO_MAX_LENGTH then return nil end
    return text
end

-- Forget the old notes.
function Resurrect.Prune()
    for _, list in ipairs({ given, heldBack }) do
        for name, at in pairs(list) do
            if not Recently(at, Resurrect.ACCEPT_SECONDS) then list[name] = nil end
        end
    end
end
