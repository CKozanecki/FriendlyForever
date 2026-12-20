-- Group versions in buff mode (#41): Arcane Brilliance, the Prayers and Gift
-- of the Wild cover a whole party in one cast, and in WoW Forever a whole
-- raid (#611: the owner, 2026-12-20; every subgroup, not only the target's).
-- When you know the group version, the game says you can cast it, and enough
-- of the members it would cover are missing the buff, buff mode offers it before
-- the single buff. Otherwise the single buff is offered as before, with the
-- reason.
--
-- Nothing here casts: this only chooses what the buff-back button holds, and
-- the button casts only on your press, through its secure macro, aimed at a
-- member who passed the same checks as for a single buff.
--
-- Never worse than single buffs. A group version is offered only if every
-- member it would cover (the target's whole party, or in a raid the whole
-- raid, you included) passes the checks below. Anything that can't be read
-- fails them, and the single buff is offered instead:
--   - not flagged for PvP, unless you are, or your whole group is inside
--     a dungeon or raid with you (#306; GroupBuffs says when): the cast
--     would flag you;
--   - allowed the buff by your rules (BuffRules.lua);
--   - not wearing a higher rank of the buff from you than the group
--     version's (it would replace it);
--   - among those it would renew, none missing it only because a stronger
--     buff, from anyone, is running low (#206): the game keeps the stronger
--     one, so the single buff renews them.
-- In a raid only the members the cast can reach count (#611, the owner): it
-- is offered when Enough() of them are missing the buff, or when fewer than
-- that are missing it in the whole raid (the last ones) and one it can
-- reach is; otherwise the single buff goes to whoever needs it, as in a
-- party. Nothing is remembered about who was out of range.
--
-- Whether the group version can be cast is the game's answer
-- (C_Spell.IsSpellUsable), not a count of its reagent (#611, the owner): a
-- Legacy perk makes the group buffs need none. An answer that can't be
-- read gives the single buff. Greater Blessings (class-wide) are otherwise
-- unchanged.
local _, ns = ...
local Util = ns.Util
local Read = Util.ReadGameValues

local GroupCasts = {}
ns.GroupCasts = GroupCasts

-- Right-click skips a group for this long (as a member is skipped).
GroupCasts.SKIP_SECONDS = 300

-- What a class is called in "Warriors (6 missing)", by class file name. A
-- class that isn't here is a class we can't name: unreadable.
local CLASS_PLURAL = {
    WARRIOR = "Warriors", PALADIN = "Paladins", HUNTER = "Hunters", ROGUE = "Rogues", PRIEST = "Priests",
    SHAMAN = "Shamans", MAGE = "Mages", WARLOCK = "Warlocks", DRUID = "Druids",
}

local skipped = {} -- [buff key .. "\1" .. group key] = GetTime() you right-clicked it

-- A group version the game refused for a reason about you (#611): the game
-- said it could be cast, but the press failed, most likely for a missing
-- reagent if the game's answer doesn't count reagents (#613). As for a
-- weapon buff (#420), it waits HELD_BACK_SECONDS after one refusal and stops
-- for STOP_SECONDS after REFUSALS_TO_STOP in a row, single buffs going out
-- meanwhile; one that lands starts the count again. Nobody is held back.
GroupCasts.HELD_BACK_SECONDS = 15
GroupCasts.REFUSALS_TO_STOP = 2
GroupCasts.STOP_SECONDS = 300
local refused = {} -- [buff key] = { count, at = GetTime() }

local function Recently(at, seconds)
    return at ~= nil and GetTime() - at < seconds
end

-- Whether group versions are on: a damaged value reads as the default (on).
function GroupCasts.Enabled()
    local value = ns.db and type(ns.db.buffBack) == "table" and ns.db.buffBack.groupVersions
    if type(value) == "boolean" then return value end
    return ns.Config.DEFAULTS.buffBack.groupVersions
end

-- How many members must be missing a buff before its group version is
-- offered, read defensively.
function GroupCasts.Enough()
    local limits = ns.Config.LIMITS.groupEnough
    return Util.ClampNumber(ns.db and type(ns.db.buffBack) == "table" and ns.db.buffBack.groupEnough,
        limits.min, limits.max, ns.Config.DEFAULTS.buffBack.groupEnough)
end

-- Whether the game says you can cast spell (the group version you know)
-- now: true, false, or nil when it won't say. The game
-- decides, not a count of the reagent (#611, the owner): a Legacy perk
-- (Reagent Economy) makes the group buffs need none. Not enough mana is no
-- reason here: the single buff isn't held back for it either, and a press
-- the game refuses for it holds nobody (BuffButton.RefusalKind).
-- C_Spell.IsSpellUsable, or IsUsableSpell on an older client.
local function UsableAnswer(spell)
    local fn = C_Spell and C_Spell.IsSpellUsable
    if type(fn) ~= "function" then fn = IsUsableSpell end
    return Read(fn, spell.id)
end

local function Usable(spell)
    local usable, noPower = UsableAnswer(spell)
    if usable == true then return true end
    if usable ~= false then return nil end
    -- Not usable: only short of power, or for another reason (no reagent),
    -- or nil when which can't be read.
    if noPower == true then return true end
    if noPower == false then return false end
    return nil
end

local function ReagentName(item)
    local name = Read(C_Item and C_Item.GetItemNameByID, item)
    if type(name) == "string" and name ~= "" then return Util.StripChat(name) end
    return ns.BuffData.REAGENTS[item] or "reagent"
end

-- Everyone in your group with the group a cast would cover them in: { unit,
-- name, class, group = key, label }, you included (a group version covers
-- you too), or nil and why when it can't be told: a slot that can't be read
-- as holding someone or empty leaves everyone unknown. A party-wide version
-- (scope "party"): everyone is one group, your party or, in a raid, the
-- whole raid, whatever their subgroup (#611: in Forever the group versions
-- cover the raid). A class-wide one (scope "class"): a member's class.
local function Roster(units, inRaid, scope)
    local out = {}
    local me = Util.UnitFullName("player")
    local sawMe = false
    for _, unit in ipairs(units) do
        -- Only a slot the game says is empty is left out (#302). One whose
        -- existence can't be read (a secret, or no answer) may hold a member
        -- the cast would cover with nothing here having checked them: their
        -- PvP flag, your rules, the buffs they wear. Nobody can be told to
        -- be covered safely, so every group is unknown.
        local exists = Read(UnitExists, unit)
        if exists ~= true and exists ~= false then return nil, "can't read a group member" end
        if exists then
            local name = Util.UnitFullName(unit)
            local isMe = (name ~= nil and name == me) or Read(UnitIsUnit, unit, "player") == true
            sawMe = sawMe or isMe
            local entry = { unit = unit, name = name, isMe = isMe,
                class = select(2, Read(UnitClass, unit)) }
            if scope == "class" then
                -- Every member of the target's class (Greater Blessings): a
                -- class that can't be read or named leaves every class unknown.
                local plural = type(entry.class) == "string" and CLASS_PLURAL[entry.class]
                if not plural then return nil, "can't read a group member's class" end
                entry.group, entry.label = entry.class, plural
            elseif inRaid then
                entry.group, entry.label = "raid", "Raid"
            else
                entry.group, entry.label = "party", "your party"
            end
            out[#out + 1] = entry
        end
    end
    -- In a party you aren't one of its slots, but a group version covers
    -- you too: your rules and your own buffs count like anyone's. (In a raid
    -- the game gives you a slot.)
    if not inRaid and not sawMe then
        out[#out + 1] = { unit = "player", name = me, isMe = true, group = "party", label = "your party",
            class = select(2, Read(UnitClass, "player")) }
    end
    return out
end

-- Whether unit wears, from you (from anyone, with anyone), a higher rank of
-- buff than `equals` (the single-target rank the group version matches), a
-- group version counting as the rank it equals (#206): true, false, or nil
-- when their buffs, or who cast one, can't be read.
local function WearsHigherRank(unit, buff, equals, anyone)
    local api = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    if not api then return nil end
    local equalsAt = ns.BuffData.RankOf(buff, equals)
    if not equalsAt then return nil end
    for i = 1, ns.Offers.MAX_AURAS do
        local ok, aura = pcall(api, unit, i, "HELPFUL")
        if not ok or Util.IsSecret(aura) then return nil end
        if aura == nil then return false end
        local id = aura.spellId
        if Util.IsSecret(id) then return nil end
        local at = ns.BuffData.RankOf(buff, id)
        if at and at < equalsAt then
            if anyone then return true end
            local mine = Util.CastByYou(aura.sourceUnit)
            if mine == nil then return nil end
            if mine then return true end
        end
    end
    return false
end

-- The other Blessing of yours (a buff of buff's family, but not buff) unit
-- wears: that buff, false when none, or nil when their buffs, or who cast
-- one, can't be read. A Greater Blessing replaces the Blessing of yours on
-- everyone it covers, so nobody's Might may be turned into Kings.
local function WearsOtherBlessing(unit, buff)
    local api = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    if not api then return nil end
    for i = 1, ns.Offers.MAX_AURAS do
        local ok, aura = pcall(api, unit, i, "HELPFUL")
        if not ok or Util.IsSecret(aura) then return nil end
        if aura == nil then return false end
        local id = aura.spellId
        if Util.IsSecret(id) then return nil end
        local other = ns.BuffData.ForAura(id)
        if other and other.family == buff.family and other.key ~= buff.key then
            local mine = Util.CastByYou(aura.sourceUnit)
            if mine == nil then return nil end
            if mine then return other end
        end
    end
    return false
end

-- Why the group version can't renew these missing members, or nil: one of
-- them is missing it only because a stronger buff (from anyone) is running
-- low (#206), which the weaker cast can't replace. The single buff, at least
-- as strong (BuffData.CanReplace), renews them instead.
local function Weaker(buff, spell, missing)
    for _, m in ipairs(missing) do
        local stronger = WearsHigherRank(m.unit, buff, spell.equals, true)
        local who = m.self and "you" or Util.DisplayName(m.name)
        if stronger == nil then return "can't tell whose buff " .. who .. " wears" end
        if stronger then
            return (m.self and "Your" or (who .. "'s")) .. " buff is stronger than your " .. spell.name
        end
    end
end

local function Cap(text)
    return (text:gsub("^%l", string.upper))
end

-- Why the group version can't go to this group, or nil if it can: every
-- member it would cover has to pass. flaggedOk: a member flagged for PvP
-- may be covered (ctx.flaggedOk), so nobody's flag is asked for.
local function WhyNot(buff, spell, members, flaggedOk, ctx)
    for _, m in ipairs(members) do
        local who = m.isMe and "you" or m.name and Util.DisplayName(m.name) or "a group member"
        if Read(UnitIsConnected, m.unit) ~= false then
            -- Reading it for the dead too: a flagged player who is down
            -- may be back up by the time the cast goes out.
            if not flaggedOk then
                local flagged = Read(UnitIsPVP, m.unit)
                if flagged == true then return Cap(who) .. " is flagged for PvP and you aren't" end
                if flagged == nil then return "can't see whether " .. who .. " is flagged for PvP" end
            end
        end
        if not m.name and not m.isMe then return "a group member's name can't be read" end
        -- (Your own name is only for the Always and Never lists.)
        local allowed, ruleWhy = ns.BuffRules.Allows(buff, { unit = m.unit, name = m.name or "", class = m.class },
            ctx and ctx.places)
        if allowed == nil then return ruleWhy and (Cap(who) .. ": " .. ruleWhy) or "a rule can't be applied" end
        if allowed ~= true then return "your rules leave " .. who .. " out" end
        if buff.family then
            local other = WearsOtherBlessing(m.unit, buff)
            if other == nil then return "can't tell whose Blessing " .. who .. " wears" end
            if other then
                return Cap(who) .. (m.isMe and " wear" or " wears") .. " your "
                    .. (ns.BuffData.SpellName(other) or "other Blessing") .. ", which it would replace"
            end
        end
        local higher = WearsHigherRank(m.unit, buff, spell.equals)
        if higher == nil then return "can't tell whose buff " .. who .. " wears" end
        if higher then return Cap(who) .. (m.isMe and " wear" or " wears") .. " a higher rank of yours" end
        -- A buff of theirs it would replace that isn't for buff mode to
        -- cast over (#256: GroupBuffs says whose).
        local kept = ctx and ctx.Blocked and ctx.Blocked(m, spell.equals)
        if kept then return Cap(kept) end
    end
end

-- The group version to offer for buff now, or nil and why not (said on the
-- button when the single buff is offered instead; nil, nil when group
-- versions don't apply: off, or the buff has none).
--   members  the group members who may be buffed now (GroupBuffs.Candidates),
--            and you first when you're offered the buff too (#198)
--   ctx      { units = the group's unit tokens, inRaid, Needs = function(member)
--            true if they're missing the buff and may have it, InRange =
--            function(spell, unit) false if the spell can't reach them,
--            Blocked = function(entry, equals) why the cast (as strong as
--            the single rank `equals`) mustn't cover that member (#256), or nil,
--            flaggedOk = true when a member flagged for PvP may be covered:
--            you're flagged too, or everyone is inside a dungeon or raid
--            (#306). Anything else, or left out, and a flagged member, or
--            one whose flag can't be read, stops the cast; places = whose
--            rules apply (BuffRules.Place, #408), read now when left out;
--            away = the raid members left out but still there to need it
--            (all but the offline), for the raid's count (#611) }
-- The reason comes with a third value, true for one worth only a line in the
-- button's tooltip, not its face (a group version you haven't learned, which
-- stays true for a long time).
-- Returns { name = the member to aim at, buff, spell = the group version's
-- name, group = true, cast = { key, label, count, covers = { names } } }.
function GroupCasts.Offer(buff, members, ctx)
    if not buff.groupCast or not GroupCasts.Enabled() then return nil end
    local spell = ns.BuffData.KnownGroupCast(buff)
    local groupName = spell and spell.name or ns.BuffData.GroupCastName(buff) or "the group version"
    local function Single(why) return nil, why .. ": buffing one at a time" end
    if not spell then
        local _, why = Single("You haven't learned " .. groupName)
        return nil, why, true
    end

    -- Class-wide versions (Greater Blessings) are for a raid: in a party the
    -- single Blessing is just as fast, so nothing is said about them.
    if spell.scope == "class" and not ctx.inRaid then return nil end
    -- A rule by role never gets a class-wide cast (#41: Greater Blessing of
    -- Kings is never offered with "Kings: tanks only"; #408: any role
    -- without Everyone): the single Blessing goes to each member it suits.
    if spell.scope == "class" and not ns.BuffRules.ClassWideOk(buff, ctx.places) then return nil end

    -- In a raid a party-wide version reaches the whole raid (#611): only
    -- the members it can reach count, and are covered (you always are). It
    -- is offered when Enough() of them are missing the buff, or when fewer
    -- than Enough() are missing it in the whole raid, those left out (ctx.away)
    -- included, and one it can reach is (the owner, #611: the last ones; it
    -- renews everyone). Nothing is remembered between looks. In a party,
    -- everyone missing it counts, as before.
    local raidWide = ctx.inRaid == true and spell.scope == "party"
    local missing, total = {}, 0
    for _, member in ipairs(members) do
        if ctx.Needs(member) then
            total = total + 1
            if not raidWide or member.self or ctx.InRange(spell.name, member.unit) ~= false then
                missing[#missing + 1] = member
            end
        end
    end
    if #missing == 0 then return nil end
    local enough = GroupCasts.Enough()
    if raidWide then
        for _, member in ipairs(ctx.away or {}) do
            if ctx.Needs(member) then total = total + 1 end
        end
    end
    local lastOnes = raidWide and total < enough
    local function Short(n) return n < enough and not lastOnes end
    local fewWhy = string.format(raidWide and "Only %d in range missing it, %s needs %d"
        or "Only %d missing, %s needs %d", #missing, groupName, enough)
    if Short(#missing) then return Single(fewWhy) end

    local usable = Usable(spell)
    if usable == nil then return Single("Can't tell whether you can cast " .. groupName .. " now") end
    if usable == false then
        return Single("Can't cast " .. groupName .. " now (no " .. ReagentName(spell.reagent) .. "?)")
    end
    local refusal = refused[buff.key]
    if refusal and refusal.count >= GroupCasts.REFUSALS_TO_STOP and Recently(refusal.at, GroupCasts.STOP_SECONDS) then
        return Single("The game refused " .. groupName .. " twice (no " .. ReagentName(spell.reagent)
            .. "?), trying again in a few minutes")
    elseif refusal and Recently(refusal.at, GroupCasts.HELD_BACK_SECONDS) then
        return Single("The game refused your last " .. groupName)
    end

    local roster, why = Roster(ctx.units, ctx.inRaid, spell.scope)
    if not roster then return Single(why) end
    local groups, order = {}, {}
    for _, entry in ipairs(roster) do
        local g = groups[entry.group]
        if not g then
            g = { key = entry.group, label = entry.label, members = {}, missing = {} }
            groups[entry.group] = g
            order[#order + 1] = g
        end
        g.members[#g.members + 1] = entry
    end
    local byName = {}
    for _, entry in ipairs(roster) do
        if entry.name then byName[entry.name] = entry end
    end
    for _, member in ipairs(missing) do
        local entry = byName[member.name]
        if entry then
            local g = groups[entry.group]
            g.missing[#g.missing + 1] = member
        end
    end
    -- The group with the most members missing the buff first; ties keep
    -- group order.
    local ranked = {}
    for i, g in ipairs(order) do
        if #g.missing > 0 then ranked[#ranked + 1] = { g = g, at = i } end
    end
    table.sort(ranked, function(a, b)
        if #a.g.missing ~= #b.g.missing then return #a.g.missing > #b.g.missing end
        return a.at < b.at
    end)

    local flaggedOk = ctx.flaggedOk == true
    local firstWhy
    for _, r in ipairs(ranked) do
        local g = r.g
        if Short(#g.missing) then break end
        if Recently(skipped[buff.key .. "\1" .. g.key], GroupCasts.SKIP_SECONDS) then
            firstWhy = firstWhy or ("You skipped " .. g.label)
        else
            local blocked = WhyNot(buff, spell, g.members, flaggedOk, ctx) or Weaker(buff, spell, g.missing)
            if blocked then
                firstWhy = firstWhy or blocked
            else
                -- Aimed at the first missing member the spell can reach: never
                -- at you (a cast aimed at yourself is the single buff's job),
                -- though the group version covers you too.
                for _, member in ipairs(g.missing) do
                    if not member.self and ctx.InRange(spell.name, member.unit) ~= false then
                        local names, coversSelf = {}, false
                        for i, m in ipairs(g.missing) do
                            names[i] = m.name
                            coversSelf = coversSelf or m.self == true
                        end
                        return { name = member.name, buff = buff, spell = spell.name, group = true,
                            cast = { key = buff.key .. "\1" .. g.key, label = g.label, count = #g.missing,
                                covers = names, coversSelf = coversSelf } }
                    end
                end
                firstWhy = firstWhy or "nobody it covers is in range"
            end
        end
    end
    return Single(firstWhy or "Not enough in one group")
end

-- Right-click on a group cast: leave that group out of the group version
-- for a while. The members are still offered the single buff.
function GroupCasts.Skip(castKey)
    skipped[castKey] = GetTime()
end

-- The game refused buff's group version for a reason about you (a refusal
-- about its aim holds that member instead: BuffButton).
function GroupCasts.NoteRefused(buff)
    -- Short of mana isn't counted (#611): the group version is offered then,
    -- as the single buff is, and the button stays on it with the game's reason.
    local spell = ns.BuffData.KnownGroupCast(buff)
    if spell and select(2, UsableAnswer(spell)) == true then return end
    local last = refused[buff.key]
    local count = 1
    if last and Recently(last.at, GroupCasts.STOP_SECONDS) then count = last.count + 1 end
    refused[buff.key] = { count = count, at = GetTime() }
end

-- buff's group version landed: the count starts again.
function GroupCasts.NoteCast(buff)
    refused[buff.key] = nil
end

-- How many skipped groups are remembered (for the specs).
function GroupCasts.Remembered()
    local n = 0
    for _ in pairs(skipped) do n = n + 1 end
    return n
end

function GroupCasts.Prune()
    for key, at in pairs(skipped) do
        if not Recently(at, GroupCasts.SKIP_SECONDS) then skipped[key] = nil end
    end
end
