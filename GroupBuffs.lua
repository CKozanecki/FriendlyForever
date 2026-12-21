-- Buffing your group in buff mode: while buff mode is on, the buff-back
-- button also offers your buffs to group members who are missing them, one
-- per press. Favours owed to strangers come first. Nothing here casts.
--
-- The same safety rules as buff back: a member flagged for PvP is skipped
-- unless you're flagged too, or your whole group is inside a dungeon or raid
-- with you (#306: FlaggedMayBeBuffed; read each time the button is armed, so
-- at the press), as are the dead, the offline, and anyone out of range (of the
-- spell, when the game says) or too far for the game to show. The game can't
-- say whether they're in line of sight: a cast it refuses holds that member
-- back for a moment, so the next press goes to the next member.
--
-- A paladin keeps one Blessing on each player: a member wearing one of yours
-- has theirs, and isn't offered another (it would replace it). A member whose name or buffs can't be
-- read is skipped too, and the button says why; so is one whose flag can't
-- be read, unless flagged members may be buffed (FlaggedMayBeBuffed: nobody's
-- flag is asked for then). Your rules for who gets
-- each buff (by place, #408: roles, chosen classes, named players:
-- BuffRules.lua) apply here; buff back has its own (Offers.lua). Group buffs never say a line and are never thanked.
--
-- You are a group member too (#198): for each buff you give, that buff is
-- offered on you first, if you are missing it, and then to the group
-- (GroupBuffs.SELF_ORDER says where you come in), under the same rules: your buff order, Never lists,
-- who gets each buff, top-up timing. It is cast on you with [@player], so
-- your target stays as it is. You are left out when dead or unreadable (the
-- reason is named); range and PvP flag don't apply to your own buffs.
--
-- Solo (#329): in no group, buff mode still offers you your own copy of the
-- buffs you give, by the same rules (the owner, on by default:
-- buffBack.soloOwnBuffs), single versions only, never a group version.
-- Someone else's copy on you counts as yours until it runs low: there's no
-- group to keep in step, so it's never recast over at once. Only when the
-- game says you're in no group: one that won't say offers nothing (#322).
--
-- Top-up timing (#42): a buff you give (whoever cast it) with less than the
-- set time left (buffBack.topUpMinutes) counts as missing, so you can renew
-- it before it runs out. A buff whose base time is 10 minutes or less
-- (Thorns) counts at SHORT_LOW_SECONDS left instead (#397, the owner); a Top
-- up of 0 still means never, for every buff. The same rule tells buff mode's
-- trigger a buff is running low (GroupBuffs.Missing). Only a rank you can replace, or a group version
-- (Prayers, Arcane Brilliance, Gift of the Wild, Greater Blessings) no
-- stronger than a rank you know (#206; BuffData.CanReplace), and only when
-- the game shows how long it has left: a time that can't be read (secret,
-- missing) means it isn't missing. Strangers (buff back) are never topped up.
--
-- Whose buff it is (#256). A buff someone outside your group put up doesn't
-- count: yours is offered over it, so every member's buff is yours, on your
-- timer (not a Blessing: another paladin's is always left alone, below). A
-- buff a group member put up is left alone. The game names a group
-- member's caster, so a caster it doesn't name (sourceUnit nil) is someone
-- outside the group (the owner's decision). A caster it gives as a secret
-- can't be read: that buff is never cast over, and the member isn't done.
-- In the round that starts as you enter a dungeon or raid with your group
-- (GroupBuffs.StartRound, from BuffModeAuto.lua) and ends at the first pull
-- or when you leave, "whoever buffs first" (the owner, 2026-11-12): a buff
-- of yours or another member's put up more than SYNCED_SECONDS before you
-- entered is offered again once, so everyone's timer is fresh; one put up
-- since then is already in step and left be. When it was put up comes from
-- the aura's own times; a time that can't be read is never recast over.
-- Outside the round a member's buff is left alone until it runs low (top-up).
-- Never over anything stronger than a rank you know
-- (BuffData.CanReplace: #41's rule, and the game would refuse it), and the
-- one-Blessing rule stands. Two paladins need no split (#611): a Blessing
-- another paladin put up is a buff the member wears, running low or not
-- and in a round too (Wears), so each of you gives them a different one,
-- and nothing is shared out between copies.
local _, ns = ...
local Util = ns.Util
local Read = Util.ReadGameValues

local GroupBuffs = {}
ns.GroupBuffs = GroupBuffs

-- After your buff lands on them, how long they count as having it even if
-- their buffs don't show it yet (the game updates them a moment later).
GroupBuffs.JUST_GIVEN_SECONDS = 10
-- Right-click skips a member for this long.
GroupBuffs.SKIP_SECONDS = 300
-- A member whose cast the game refused, for a reason about them (#459, #483), waits this long.
GroupBuffs.HELD_BACK_SECONDS = 15

-- Where you come in (#198): your own copy of each buff you give is offered
-- before the group's copy of that buff ("first", the default, the owner's
-- choice), or after it ("last"); your first buff still goes before anyone's
-- second. "off" leaves you out (specs that predate #198 start with it:
-- wow.boot). Only this line decides; the rest of the file follows it.
GroupBuffs.SELF_ORDER = "first"

-- Top-up timing for short buffs (#397, the owner): a spell whose base time is
-- 10 minutes or less (BuffTable's shortSpells, from Forever's data: never the
-- aura's own time, which Permanence lengthens, #617) counts as running low
-- with SHORT_LOW_SECONDS left, not the Top up time (which would offer Thorns
-- half-way through).
local SHORT = {}
for _, id in ipairs(ns.BuffTable and ns.BuffTable.shortSpells or {}) do SHORT[id] = true end
GroupBuffs.SHORT_LOW_SECONDS = 60

-- Solo (#329): what the button says once you have all your own buffs.
GroupBuffs.SOLO_DONE = "you have your buffs"

-- Whether buff mode offers you your own buffs when you're in no group
-- (#329): "Offer my own buffs when I'm not in a group" (buffBack.soloOwnBuffs,
-- on by default; damaged mid-session, it reads as off, as "Offer my
-- self-buffs" does, and loading puts the default back: Config.lua), and only
-- while you are offered your own buffs at all (SELF_ORDER).
function GroupBuffs.SoloOn()
    if GroupBuffs.SELF_ORDER == "off" then return false end
    return ns.db ~= nil and type(ns.db.buffBack) == "table" and ns.db.buffBack.soloOwnBuffs == true
end

local PARTY_UNITS, RAID_UNITS = {}, {}
for i = 1, 4 do PARTY_UNITS[i] = "party" .. i end
for i = 1, 40 do RAID_UNITS[i] = "raid" .. i end

local justGiven = {} -- [name .. "\1" .. buff key] = GetTime()
local skipped = {}   -- [name] = GetTime() you right-clicked them
local heldBack = {}  -- [name] = GetTime() the game refused a cast to them
local lastSelfWhy        -- why you were last left out of the offers (said once in debug)
-- While GroupBuffs.Missing asks (#272): any copy of a buff counts as worn
-- (anyone's), except one running low that the button would top up (#397),
-- and only a member close by and known to be online can be missing one.
-- While it asks, this is the table of pairs seen worn ([name .. "\1" ..
-- buff key] = when the copy was put up, or true when that can't be read),
-- and presentLow the pairs seen running low (= when put up); otherwise
-- false.
local presentOnly = false
local presentLow = false
-- The dungeon-or-raid round (#256), or nil: { started = GetTime(), given =
-- { [name .. "\1" .. buff key] = true }, inStep = { [buff key] = { buff,
-- at, by } } (the newest member's buff it left alone as in step), order = {
-- buff keys as first noted }, shown = { [buff key] = true } }.
local round

-- In the round, a buff put up less than this long before you entered (or
-- since) is in step with everyone's and isn't recast (#256, the owner).
GroupBuffs.SYNCED_SECONDS = 300

-- Whether you're in a raid, as far as the game's answer can be believed:
-- true or false, or nil when IsInRaid() can't be read (#322) or the group's
-- slots disagree with it (#335, #346). In a party (or no group) raid1 is
-- empty, and in a raid one of raid1..40 is you. A raid taken for a party
-- would have only your own subgroup looked at (party1..4), and a party
-- taken for a raid would read 40 empty slots as nobody missing.
local function RaidAnswer()
    local inRaid = Read(IsInRaid)
    if inRaid == false then
        if Read(UnitExists, "raid1") ~= false then return nil end
        return false
    end
    if inRaid ~= true then return nil end
    for _, unit in ipairs(RAID_UNITS) do
        if Read(UnitIsUnit, unit, "player") == true then return true end
    end
    return nil
end
-- Shared with buff mode's triggers (#359: BuffModeAuto.lua), so every look
-- at the group reads the raid the same way.
GroupBuffs.RaidAnswer = RaidAnswer

-- The slots to look through: raid1..40 in a raid (one of them is you),
-- party1..4 in a party. Empty when you're in no group. Also whether the
-- game said which: when IsInRaid() or IsInGroup() can't be read (#322), or
-- IsInRaid()'s answer and the slots disagree (#346: RaidAnswer), a raid may
-- be taken for a party (party1..4 are only your own subgroup), so Next is
-- never settled then and offers no group version. An answer that can't be
-- believed is treated as one that can't be read: party1..4, when you're in
-- a group.
local function GroupUnits()
    local inRaid, inGroup = RaidAnswer(), Read(IsInGroup)
    local known = inRaid ~= nil and (inGroup == true or inGroup == false)
    if inRaid == true then return RAID_UNITS, known, inRaid end
    if inGroup == true then return PARTY_UNITS, known, inRaid end
    return {}, known, inRaid
end

local function Recently(at, seconds)
    return at ~= nil and GetTime() - at < seconds
end

-- In a dungeon or raid instance (#256), and which: not in a battleground or
-- arena, and never when the game won't say.
function GroupBuffs.InDungeonOrRaid()
    local _, kind = Read(IsInInstance)
    if kind == "party" then return true, "dungeon" end
    if kind == "raid" then return true, "raid" end
    return false
end

-- Whether every other group member is in here with you: connected and shown
-- by the game. A member whose connection or visibility can't be read isn't
-- (#256), and neither is a slot that can't be read as holding someone or
-- empty, or as you or someone else (#306); a member whose name can't be
-- read leaves Next unsettled anyway. When the game won't say whether you're
-- in a raid, nobody is taken to be inside, nor when its answer and the
-- slots disagree (#335). Buff mode's wait in a dungeon or raid (BuffModeAuto.lua) and the
-- PvP rule below share this one test.
function GroupBuffs.EveryoneInside()
    -- Which slots hold your group has to be readable too (#306), and
    -- believed only when the slots agree (#335): RaidAnswer.
    local inRaid = RaidAnswer()
    if inRaid == nil then return false end
    for _, unit in ipairs(inRaid and RAID_UNITS or PARTY_UNITS) do
        local exists = Read(UnitExists, unit)
        if exists ~= false and Read(UnitIsUnit, unit, "player") ~= true then
            if exists ~= true then return false end
            if Read(UnitIsConnected, unit) ~= true then return false end
            if Read(UnitIsVisible, unit) ~= true then return false end
        end
    end
    return true
end

-- Whether a member flagged for PvP may be buffed now. When you're flagged
-- too, buffing them changes nothing for you. Otherwise only by the owner's
-- rule (#306): inside a dungeon or raid, once every member of your group is
-- in there with you, nobody can attack you, and that is the only time it's
-- safe. Everywhere else (the open world, cities, battlegrounds, arenas),
-- while anyone is outside or can't be read, and when the game won't say
-- where you are, a flagged member is never buffed. Read each time the
-- button is armed, so at the press. Buff back's favours to members of your
-- group follow the same rule (#316: Offers.lua).
function GroupBuffs.FlaggedMayBeBuffed()
    if Read(UnitIsPVP, "player") == true then return true end
    local inside = GroupBuffs.InDungeonOrRaid()
    return inside and GroupBuffs.EveryoneInside()
end

-- Whether the game says this member can't be buffed now, and why.
local function Unreachable(unit)
    if Read(UnitIsConnected, unit) == false then return "offline" end
    if Read(UnitIsDeadOrGhost, unit) == true then return "dead" end
    if Read(UnitIsVisible, unit) == false then return "out of sight" end
    local inRange, checked = Read(UnitInRange, unit)
    if checked == true and inRange == false then return "out of range" end
end

-- false when the game says the spell can't reach them; nil when it won't say.
local InSpellRange = Util.InSpellRange

-- Your top-up time in seconds (0: never), read defensively: settings
-- damaged mid-session mustn't stop the button.
local function TopUpSeconds()
    local limits = ns.Config.LIMITS.topUpMinutes
    return Util.ClampNumber(ns.db.buffBack.topUpMinutes, limits.min, limits.max,
        ns.Config.DEFAULTS.buffBack.topUpMinutes) * 60
end

-- The "running low" time in seconds for an aura of spell spellId: the Top up
-- time, or SHORT_LOW_SECONDS for a short spell (#397, #617); 0 when Top up is
-- 0 (never). One that can't be read isn't short. The one rule for group buffs
-- and self-buffs (#402).
function GroupBuffs.LowSeconds(spellId)
    local threshold = TopUpSeconds()
    if threshold > 0 and not Util.IsSecret(spellId) and SHORT[spellId] then threshold = GroupBuffs.SHORT_LOW_SECONDS end
    return threshold
end

-- Whether aura (readable, wearing buff) is yours to top up now: a rank you
-- can replace with less than the top-up time left, or SHORT_LOW_SECONDS for
-- a short spell (#397, #617). Its duration must
-- be longer than that time, or a fresh one would be offered again at once.
-- No, whenever its times are secret or not numbers: they're never compared.
local function RunningLow(aura, buff)
    -- 0 needs no test of its own: only a buff whose time has passed would count.
    local duration, expires = aura.duration, aura.expirationTime
    if Util.IsSecret(duration) or Util.IsSecret(expires) then return false end
    if type(duration) ~= "number" or type(expires) ~= "number" then return false end
    local threshold = GroupBuffs.LowSeconds(aura.spellId)
    -- Each test says yes only for a real number, so NaN is a no. An expiry
    -- of 0 is an aura that never runs out.
    if not (duration > threshold and expires > 0 and expires - GetTime() < threshold) then return false end
    return ns.BuffData.CanReplace(buff, aura.spellId)
end

-- Who put up an aura with this caster (#256): "you", "group" (another
-- member), "outside" (not in your group, or a caster the game doesn't name),
-- or nil when it can't be read.
local function CasterOf(source, units)
    if source == nil then return "outside" end
    local me = Util.CastByYou(source)
    if me == nil then return nil end
    if me then return "you" end
    -- The game names a group member (or their pet) by a group token...
    if source:find("^party%d+$") or source:find("^raid%d+$") or source:find("^partypet%d+$")
        or source:find("^raidpet%d+$") then
        return "group"
    end
    -- ...or by another token that is one (a nameplate, your target).
    for _, unit in ipairs(units) do
        local same = Read(UnitIsUnit, source, unit)
        if same == nil then return nil end
        if same then return "group" end
    end
    return "outside"
end

-- When aura was put up (GetTime() clock), from its own times, or nil when
-- they can't be read or it never runs out. Secrets are never compared.
local function AppliedAt(aura)
    local duration, expires = aura.duration, aura.expirationTime
    if Util.IsSecret(duration) or Util.IsSecret(expires) then return nil end
    if type(duration) ~= "number" or type(expires) ~= "number" then return nil end
    -- Each test is true only for a real number, so NaN is a no.
    if not (duration > 0 and expires > 0) then return nil end
    return expires - duration
end

-- Whether the round recasts aura (yours or a group member's, covering buff)
-- on the member called name: put up more than SYNCED_SECONDS before the
-- round began, and not given to them yet this round. A time that can't be
-- read: no.
local function RoundRecasts(name, buff, aura)
    if not round or round.given[name .. "\1" .. buff.key] then return false end
    local at = AppliedAt(aura)
    return at ~= nil and at < round.started - GroupBuffs.SYNCED_SECONDS
end

-- A member's buff the round leaves alone because it's in step (#256, rule 2):
-- remember the newest per buff and who cast it, for the button's "Already
-- done by" note. Not one whose time can't be read, nor one old enough that
-- only an earlier cast this round kept it.
local function NoteInStep(buff, aura)
    if not round then return end
    local at = AppliedAt(aura)
    if at == nil or at < round.started - GroupBuffs.SYNCED_SECONDS then return end
    local seen = round.inStep[buff.key]
    if seen and seen.at >= at then return end
    if not seen then round.order[#round.order + 1] = buff.key end
    -- The caster's name, if the game gives it (a readable token here).
    round.inStep[buff.key] = { buff = buff, at = at, by = Util.UnitFullName(aura.sourceUnit) }
end

-- Whether your cast of buff would renew aura (readable, covering buff) on
-- member rather than leave it be (#256): true when someone outside the group
-- put it up, or the round recasts it (yours or a member's, old enough);
-- false otherwise, and for anything stronger than a rank you know; nil when
-- who cast it can't be read. Never asked for another paladin's Blessing:
-- Wears leaves those be (#611).
local function Renews(member, buff, aura, units)
    if not ns.BuffData.CanReplace(buff, aura.spellId) then return false end
    local who = CasterOf(aura.sourceUnit, units)
    if who == nil then return nil end
    -- Solo (#329), no group slots: nobody's buff is kept in step, so
    -- another's copy is left be until it runs low (Wears tops it up).
    if who == "outside" then return #units > 0 end
    local recasts = RoundRecasts(member.name, buff, aura)
    if not recasts and who == "group" then NoteInStep(buff, aura) end
    return recasts
end

-- Whether member wears buff so that nothing is left to give: true, false
-- (missing it, running low, or wearing one your cast renews), or nil when
-- their buffs, or who cast the one that counts, can't be read; then why.
local function Wears(member, buff, units)
    local api = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    if not api then return nil, "can't see their buffs" end
    for i = 1, ns.Offers.MAX_AURAS do
        local ok, aura = pcall(api, member.unit, i, "HELPFUL")
        if not ok or Util.IsSecret(aura) then return nil, "can't see their buffs" end
        if aura == nil then return false end
        local id = aura.spellId
        if Util.IsSecret(id) then return nil, "can't see their buffs" end
        if ns.BuffData.Covers(buff, id) then
            -- Running low, it's renewed (top-up, #42), but never over a
            -- caster that can't be read (#256). For Missing too (#397):
            -- what the button would top up is running low.
            local renews
            -- Another paladin's Blessing is theirs, low or not, and in a
            -- round too: none is cast over a Blessing already there (#611,
            -- the owner's decision 15). They get your next one. A caster
            -- that can't be read goes the usual way, which fails closed.
            local caster = buff.family and CasterOf(aura.sourceUnit, units)
            local others = caster == "group" or caster == "outside"
            if not others and RunningLow(aura, buff) then
                renews = CasterOf(aura.sourceUnit, units) ~= nil or nil
                if renews and presentOnly then
                    -- When it was put up, so a recast can be told (#397).
                    local key, at = member.name .. "\1" .. buff.key, AppliedAt(aura)
                    if not presentLow[key] or (at and at > presentLow[key]) then presentLow[key] = at end
                end
            elseif presentOnly then
                -- Any other copy at all is worn when only a missing (or
                -- low) buff counts (#272), noting when it was put up.
                presentOnly[member.name .. "\1" .. buff.key] = AppliedAt(aura) or true
                return true
            elseif others then
                return true
            else
                renews = Renews(member, buff, aura, units)
            end
            if renews == nil then return nil, "can't tell who cast their buff" end
            if not renews then return true end
        end
    end
    return false
end

-- Why a group version of buff mustn't cover this member (#256), or nil: it
-- would replace a buff of theirs whose caster can't be read, another
-- paladin's Blessing (#611), or another member's buff that isn't running
-- low (and the round doesn't recast), or they
-- wear buffs that can't be read at all. A group version covers everyone in its
-- party (in a raid, the whole raid: #611) or class, not only those missing
-- the buff.
local function CoverBlocked(entry, buff, units, equals)
    -- Only a buff the cast would replace counts: one no stronger than the
    -- single rank the group version equals. The game keeps a stronger one.
    local equalsAt = ns.BuffData.RankOf(buff, equals)
    local api = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    local who = entry.isMe and "your" or ((entry.name and Util.DisplayName(entry.name) or "a group member") .. "'s")
    if not api then return "can't see " .. who .. " buffs" end
    for i = 1, ns.Offers.MAX_AURAS do
        local ok, aura = pcall(api, entry.unit, i, "HELPFUL")
        if not ok or Util.IsSecret(aura) then return "can't see " .. who .. " buffs" end
        if aura == nil then return nil end
        local id = aura.spellId
        if Util.IsSecret(id) then return "can't see " .. who .. " buffs" end
        local at = ns.BuffData.RankOf(buff, id)
        if ns.BuffData.Covers(buff, id) and not (at and equalsAt and at < equalsAt) then
            local caster = CasterOf(aura.sourceUnit, units)
            if caster == nil then return "can't tell who cast " .. who .. " buff" end
            -- Another paladin's Blessing is always theirs (#611, decision 15).
            if buff.family and caster ~= "you" then return who .. " Blessing is another paladin's" end
            -- Another member's buff is theirs until it runs low, or the
            -- round recasts it (#256, the owner).
            if caster == "group" and not RunningLow(aura, buff)
                and not (entry.name and RoundRecasts(entry.name, buff, aura)) then
                return who .. " buff is another group member's"
            end
        end
    end
end

-- Whether they wear another buff of this family (another Blessing) that you
-- cast: true, false, or nil when the game won't say (their buffs, or who
-- cast one, can't be read). Another paladin's Blessing doesn't count: it is
-- a buff they wear (Wears), so you give them your next one instead (#611).
-- offered itself is Wears's to judge (running low, or renewed: #256).
local function WearsMyFamily(unit, family, offered)
    local api = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    if not api then return nil end
    for i = 1, ns.Offers.MAX_AURAS do
        local ok, aura = pcall(api, unit, i, "HELPFUL")
        if not ok or Util.IsSecret(aura) then return nil end
        if aura == nil then return false end
        local id = aura.spellId
        if Util.IsSecret(id) then return nil end
        local buff = ns.BuffData.ForAura(id)
        if buff and buff.family == family and buff.key ~= offered.key then
            local mine = Util.CastByYou(aura.sourceUnit)
            if mine == nil then return nil end
            if mine then return true end
        end
    end
    return false
end

-- Passers-by (#39) keep the one-Blessing rule too.
GroupBuffs.WearsMyFamily = WearsMyFamily

-- Reasons a member is left out that still leave a buff of yours to give
-- once they can have it (they're dead, out of reach for now, or can't be
-- read). Offline, out of sight, flagged when you aren't, or skipped by you
-- leave nothing to do now: "everyone has your buffs" can still be true.
local OPEN_REASONS = {
    ["dead"] = true, ["out of range"] = true,
    ["can't see whether they're flagged for PvP"] = true,
    ["the game refused your last cast to them"] = true,
}

-- Why this member can't have a buff now, or nil if they may. flaggedOk:
-- a member flagged for PvP may be buffed (FlaggedMayBeBuffed), so their flag
-- isn't asked for.
local function CantBuff(unit, flaggedOk)
    local why = Unreachable(unit)
    if why then return why end
    if not flaggedOk then
        local flagged = Read(UnitIsPVP, unit)
        if flagged == true then return "flagged for PvP and you aren't" end
        if flagged == nil then return "can't see whether they're flagged for PvP" end
    end
end

-- The members who may be buffed now, in group order: { unit, name, class },
-- the first reason one was left out, and whether one left out may still
-- need a buff (OPEN_REASONS, or a slot or name that can't be read). Also
-- whether a member flagged for PvP may be buffed, for the group versions,
-- and the members left out who are still there to need a buff (out of
-- range or sight, dead, held back, skipped: everyone but the offline), in
-- the same form: a raid's group version counts those missing it among the
-- whole raid's (#611). Not in Missing's look, where a member left out is in
-- neither of its lists.
local function Candidates(units)
    local me = Util.UnitFullName("player")
    local flaggedOk = GroupBuffs.FlaggedMayBeBuffed()
    local out, seen, firstReason, open = {}, {}, nil, false
    local away = {}
    for _, unit in ipairs(units) do
        local name = Util.UnitFullName(unit)
        local isMe = (name ~= nil and name == me) or Read(UnitIsUnit, unit, "player") == true
        -- Only a slot the game says is empty is passed over (#259). One whose
        -- existence can't be read (a secret, or no answer) is a member who
        -- can't be read: never offered a buff, and never done.
        local exists = Read(UnitExists, unit)
        if exists ~= false and not isMe then
            if exists ~= true then
                firstReason = firstReason or "a group member can't be read"
                open = true
            elseif not name then
                firstReason = firstReason or "a group member's name can't be read"
                open = true
            elseif not seen[name] then
                seen[name] = true
                local why = CantBuff(unit, flaggedOk)
                -- Missing (#272): only someone close by (the game's ~40-yard
                -- group range) and known to be online; a range or connection
                -- the game won't give isn't.
                if presentOnly and not why then
                    if Read(UnitIsConnected, unit) ~= true then
                        why = "can't tell whether they're online"
                    elseif Read(UnitInRange, unit) ~= true then
                        why = "not close by"
                    end
                end
                if Recently(skipped[name], GroupBuffs.SKIP_SECONDS) then
                    why = "skipped for now (you right-clicked them)"
                elseif Recently(heldBack[name], GroupBuffs.HELD_BACK_SECONDS) then
                    why = why or "the game refused your last cast to them"
                end
                if why then
                    firstReason = firstReason or (Util.DisplayName(name) .. ": " .. why)
                    open = open or OPEN_REASONS[why] == true
                    if why ~= "offline" and not presentOnly then
                        away[#away + 1] = { unit = unit, name = name, class = select(2, Read(UnitClass, unit)) }
                    end
                else
                    out[#out + 1] = { unit = unit, name = name, class = select(2, Read(UnitClass, unit)) }
                end
            end
        end
    end
    return out, firstReason, open, flaggedOk, away
end

-- You as a member to buff (#198): { unit = "player", name, class, self = true },
-- or nil, why not, and whether that leaves a buff to give later (dead, name
-- unreadable). Range and the PvP flag are about other people: a buff on
-- yourself can't be out of range or flag you.
local function SelfMember()
    local name = Util.UnitFullName("player")
    if not name then return nil, "your name can't be read", true end
    if Recently(skipped[name], GroupBuffs.SKIP_SECONDS) then
        return nil, "skipped for now (you right-clicked it)", false
    end
    if Recently(heldBack[name], GroupBuffs.HELD_BACK_SECONDS) then
        return nil, "the game refused your last cast on you", true
    end
    if Read(UnitIsDeadOrGhost, "player") == true then return nil, "you're dead", true end
    return { unit = "player", name = name, class = select(2, Read(UnitClass, "player")), self = true }
end

-- The next group member to buff: { name, buff, spell, group = true }, or
-- nil, why not, and whether that's settled: nothing left that a buff of
-- yours could fix now or soon (not in a group, or everyone you could buff
-- has them; nobody dead, out of reach or unreadable; never while the game
-- won't say whether you're in a raid or a group, #322, or its answer and the
-- slots disagree, #346); when that's because
-- your water buff waits for water, that buff too. Your first buff
-- goes to everyone missing it before your second buff goes to anyone.
-- With a list (#43), each member the button would offer to is appended to
-- it once, in the order the button would reach them, with what it would
-- offer, instead of stopping at the first: the clickable list is made by
-- these same rules. Each offer is an entry of its own, by its player and
-- buff: a member's every single buff (#313), and a group offer beside its
-- aim's single offer (#252) and any other group offer aimed at them (#305);
-- the button keeps one row per player (BuffButton.lua).
-- (Next's look, over units as GroupUnits read them, groupKnown being whether
-- the game said which slots: Missing reads them itself, to say so, #370.
-- inRaid is the raid answer they were read by, for the place, #408.)
local function Look(out, units, groupKnown, inRaid)
    local first, listed = nil, {}
    -- One offer found: the first is returned at once, or with a list kept.
    local function Found(offer)
        if not out then return true end
        first = first or offer
        -- Every offer is listed once by its player and buff. In the button's list
        -- a group offer is an entry apart from its aim's single offer of that
        -- buff, so the aim keeps their single row when the button drops the
        -- group cast (its macro can't be built, #252); a second group cast aimed
        -- at them keeps its own when the first is dropped (#305); and a member's
        -- later single buff keeps its own when their first is dropped (#313).
        -- The button keeps one row per player (BuffButton.lua). In Missing a
        -- group offer and its aim's single offer are one entry, the pair.
        local id = offer.name .. "\1" .. offer.buff.key
        if offer.cast and not presentOnly then id = id .. "\1group" end
        if not listed[id] then
            listed[id] = true
            out[#out + 1] = offer
        end
        return false
    end
    local unknownWhy = "the game won't say whether you're in a raid or a group"
    -- Solo (#329): the game says you're in no group, and you're offered your
    -- own buffs (SoloOn); the look below is then of you alone. For Missing
    -- too (#426, the owner): solo, a missing or running-low buff of your own
    -- turns buff mode on, as a member's does in a group (#272).
    local solo = false
    if #units == 0 then
        if not groupKnown then return nil, unknownWhy, false end
        if not GroupBuffs.SoloOn() then return nil, "you're not in a group", true end
        solo = true
    end
    -- Water breathing waits for water (Water.lua): nothing to do now, and
    -- the buff held back is named (4th value) for buff mode's message.
    local myBuffs, held = ns.Water.Filter(ns.BuffData.Offerable())
    if #myBuffs == 0 then
        if held then return nil, ns.Water.HeldReason(held), groupKnown, held end
        if solo then return nil, "you're not in a group", true end
        -- Self-buffs (#44) are never the group's: SelfBuffs.lua offers them.
        local why = "you have no buffs to offer"
        if #ns.BuffData.MySelfBuffs() > 0 then why = "you have no buffs for your group" end
        return nil, why, groupKnown
    end
    local members, firstReason, open, flaggedOk, away = Candidates(units)
    -- Whose rules apply (#408): read once for the look, by the same raid
    -- answer as its slots (#346).
    local places = ns.BuffRules.Place(inRaid)
    local unreadable, outOfRange = {}, {}
    local family = {} -- [name .. buff key] = whether they wear another of yours (read once)
    -- Every reason a member is passed over here leaves a buff to give.
    local function Why(member, why)
        if member.self then
            -- The reasons are worded for someone else.
            why = why:gsub("they're", "you're"):gsub("they have", "you have"):gsub("their", "your")
        end
        firstReason = firstReason or ((member.self and "You" or Util.DisplayName(member.name)) .. ": " .. why)
        open = true
    end
    -- Whether member is missing buff and may have it (the rules allow it,
    -- nothing says they have it or just got it): true, or false. Anything
    -- that keeps a buff from them is said (Why) when it should be. Read once
    -- per member and buff: the group version asks too.
    local needs = {}
    local function Needs(buff, member)
        local nkey = member.name .. "\1" .. buff.key
        if needs[nkey] ~= nil then return needs[nkey] end
        local result = false
        -- Your rules for who gets the buff (BuffRules.lua). A member they
        -- leave out is passed over quietly: nothing is owed them.
        local allowed, ruleWhy = false, nil
        if not unreadable[member.name] and ns.BuffData.Useful(buff, member.class) then
            allowed, ruleWhy = ns.BuffRules.Allows(buff, member, places)
        end
        if allowed ~= false then
            local wears, wearsWhy = Wears(member, buff, units)
            local key = member.name .. "\1" .. buff.key
            if wears == nil then
                unreadable[member.name] = true
                Why(member, wearsWhy)
            elseif wears then
                if presentOnly then presentOnly[key] = presentOnly[key] or true else justGiven[key] = nil end
            elseif allowed == nil then
                -- The rules can't tell (an unreadable role or class):
                -- said, and not settled, only for a member missing it.
                Why(member, ruleWhy)
            elseif not Recently(justGiven[key], GroupBuffs.JUST_GIVEN_SECONDS) then
                local covered = false
                if buff.family then
                    local fkey = member.name .. "\1" .. buff.key
                    if family[fkey] == nil then
                        local mine = WearsMyFamily(member.unit, buff.family, buff)
                        if mine == nil then Why(member, "can't tell whose Blessing they have") end
                        family[fkey] = mine ~= false
                    end
                    covered = family[fkey]
                end
                result = not covered
            end
        end
        needs[nkey] = result
        return result
    end
    -- Raid or party as GroupUnits read it, never asked again (#346): a second
    -- answer that disagreed would read a raid's slots as one party.
    local groupCtx = { units = units, inRaid = units == RAID_UNITS, InRange = InSpellRange,
        flaggedOk = flaggedOk, places = places, away = away }
    -- The buffs for one list of members, in your buff order (the first
    -- buff goes to all of them before the second goes to any).
    local function Pass(list)
        for _, buff in ipairs(myBuffs) do
            local spell = not buff.selfCast and ns.BuffData.SpellName(buff)
            -- The group version comes before the single buff when enough of
            -- the group is missing it (GroupCasts.lua); if not, the single
            -- buff carries the reason. You still come first (#198) unless
            -- the group version covers you too.
            local note, quiet
            -- Solo, single versions only (#329): never a group version.
            if spell and groupKnown and not solo then
                groupCtx.Needs = function(member) return Needs(buff, member) end
                groupCtx.Blocked = function(entry, equals) return CoverBlocked(entry, buff, units, equals) end
                local groupOffer
                groupOffer, note, quiet = ns.GroupCasts.Offer(buff, list, groupCtx)
                if groupOffer then
                    local mineFirst = list[1] and list[1].self and not groupOffer.cast.coversSelf
                        and Needs(buff, list[1])
                    -- Your own copy (#459): the highest rank you know, by
                    -- its plain name.
                    local mineCast = mineFirst and ns.BuffData.CastFor(buff, "player", true)
                    if mineCast then
                        local offer = { name = list[1].name, buff = buff, spell = spell, castSpell = mineCast,
                            group = true, self = true }
                        if Found(offer) then return offer end
                    elseif mineFirst then
                        Why(list[1], "the game won't name " .. spell)
                    end
                    if Found(groupOffer) then return groupOffer end
                end
            end
            for _, member in ipairs(spell and list or {}) do
                if Needs(buff, member) then
                    -- Range is about other people: you are always in reach of yourself.
                    -- The rank their level allows (#459): your highest by its
                    -- plain name, a lower one by name and rank.
                    local cast, levelWhy, tooLow
                    if not member.self and InSpellRange(spell, member.unit) == false then
                        if not outOfRange[member.name] then Why(member, "out of range") end
                        outOfRange[member.name] = true
                    else
                        cast, levelWhy, tooLow = ns.BuffData.CastFor(buff, member.unit, member.self)
                    end
                    if cast then
                        local offer = { name = member.name, buff = buff, spell = spell, castSpell = cast,
                            group = true, self = member.self, note = not quiet and note or nil,
                            hint = quiet and note or nil }
                        if Found(offer) then return offer end
                    elseif tooLow then
                        -- Too low for every rank you know: nothing to give
                        -- them until they level, so it's said but settled
                        -- (not missing: buff mode doesn't wait for them).
                        firstReason = firstReason or (Util.DisplayName(member.name) .. ": " .. levelWhy)
                    elseif levelWhy then
                        Why(member, levelWhy)
                    end
                end
            end
        end
        return nil
    end
    -- You come first in each buff's round, before the group (SELF_ORDER,
    -- #198): your first buff still goes before anyone's second.
    local mine, mineWhy, mineOpen
    if GroupBuffs.SELF_ORDER ~= "off" then mine, mineWhy, mineOpen = SelfMember() end
    local list = members
    if mine then
        table.insert(list, GroupBuffs.SELF_ORDER == "last" and #list + 1 or 1, mine)
    elseif mineWhy then
        firstReason = firstReason or ("You: " .. mineWhy)
        open = open or mineOpen
        -- Debug says so once per reason, not at every refresh.
        if mineWhy ~= lastSelfWhy then ns.Diag.Log("buffMode", "not buffing you: %s", mineWhy) end
    end
    lastSelfWhy = mine == nil and mineWhy or nil
    local offer = Pass(list)
    if offer then return offer end
    if first then return first end
    if not groupKnown then return nil, firstReason or unknownWhy, false end
    if solo then return nil, firstReason or GroupBuffs.SOLO_DONE, not open end
    return nil, firstReason or "everyone in your group has your buffs", not open
end

-- The look above, with the group read once here.
function GroupBuffs.Next(out)
    return Look(out, GroupUnits())
end

-- The members missing a buff of yours (#272) or whose buff of yours is
-- running low (#397), in the order the button would reach them: { name,
-- buff, ... } as Next lists them. Missing means no copy at all, whoever cast
-- it: never cast, or fully faded. Running low means every copy is one the
-- button would top up (RunningLow: under the Top up time, or a minute for a
-- short buff, with a caster that can be read). Next's rules hold (your Buff Back rules, water,
-- the one-Blessing rule), and a member counts only when close
-- by, online and readable: one whose buffs, name, connection or range can't
-- be read is never missing one. Each buff a member lacks is listed. Also
-- the pairs seen worn, { [name .. "\1" .. buff key] = true }: a member left
-- out of this look (out of range, say) is in neither. And whether the group's
-- slots were known (#370): false when IsInRaid() or IsInGroup() couldn't be
-- read or believed (GroupUnits), so an empty list may only mean nobody was
-- looked at. Worn's values say when the copy seen was put up (GetTime()
-- clock), or true when that can't be read. Last, the listed pairs that are
-- only running low, { [name .. "\1" .. buff key] = when the newest low
-- copy was put up }. Buff mode tells a recast by them (#397). Nothing here
-- casts.
function GroupBuffs.Missing()
    local list, worn, low = {}, {}, {}
    local units, groupKnown, inRaid = GroupUnits()
    presentOnly, presentLow = worn, low
    local ok, err = pcall(Look, list, units, groupKnown, inRaid)
    presentOnly, presentLow = false, false
    if not ok then error(err, 0) end
    -- Only a listed pair: one seen low may also wear a fresh copy.
    local listedLow = {}
    for _, offer in ipairs(list) do
        local key = offer.name .. "\1" .. offer.buff.key
        listedLow[key] = low[key]
    end
    return list, worn, groupKnown == true, listedLow
end

-- Your buff reached them (the game said so).
function GroupBuffs.NoteGiven(name, buff)
    justGiven[name .. "\1" .. buff.key] = GetTime()
    if round then round.given[name .. "\1" .. buff.key] = true end
end

-- Your press of a group buff went out but the game didn't say whom it
-- reached (BuffButton): the round counts it as given all the same, so the
-- same member isn't offered it on every press until the pull (#256). At
-- worst those it was for (everyone a group version covered) keep their
-- earlier buff, yours or another member's.
function GroupBuffs.NoteRoundCast(name, buff)
    if round then round.given[name .. "\1" .. buff.key] = true end
end

-- The dungeon-or-raid round (#256): from entering one with your group until
-- the first pull or leaving, "whoever buffs first" (the owner): a buff of
-- yours or another member's put up more than SYNCED_SECONDS before you
-- entered is offered once more; one put up since is in step and left alone
-- (and named once on the button, rule 2); one whose time can't be read is
-- never recast over.
function GroupBuffs.StartRound()
    round = { started = GetTime(), given = {}, inStep = {}, order = {}, shown = {} }
end

-- The next buff the round left alone as in step and hasn't shown yet (#256,
-- rule 2: once per buff each time you enter): { buff, by = the caster's
-- full name or nil }, or nil. Taking it marks it shown.
function GroupBuffs.TakeInStepNote()
    if not round then return nil end
    for _, key in ipairs(round.order) do
        if not round.shown[key] then
            round.shown[key] = true
            local seen = round.inStep[key]
            return { buff = seen.buff, by = seen.by }
        end
    end
end
function GroupBuffs.EndRound() round = nil end
function GroupBuffs.InRound() return round ~= nil end
-- The current round itself, to tell one round from the next (a note shown
-- for one ends with it), or nil.
function GroupBuffs.Round() return round end

-- The game refused a cast to them, for a reason about them (#459, #483,
-- the owner: BuffButton.RefusalKind; a refusal about you, such as no mana,
-- holds nobody): try the others first for a moment.
function GroupBuffs.NoteRefused(name)
    heldBack[name] = GetTime()
end

-- Right-click: leave them out for a while.
function GroupBuffs.Skip(name)
    skipped[name] = GetTime()
end

-- Forget what's out of date, so the tables stay small in a long session.
function GroupBuffs.Prune()
    for key, at in pairs(justGiven) do
        if not Recently(at, GroupBuffs.JUST_GIVEN_SECONDS) then justGiven[key] = nil end
    end
    for name, at in pairs(skipped) do
        if not Recently(at, GroupBuffs.SKIP_SECONDS) then skipped[name] = nil end
    end
    for name, at in pairs(heldBack) do
        if not Recently(at, GroupBuffs.HELD_BACK_SECONDS) then heldBack[name] = nil end
    end
    ns.GroupCasts.Prune()
end
