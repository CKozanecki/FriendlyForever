-- Favours you owe: players outside your group who buffed you, waiting for a
-- buff of yours back. The buff-back button (BuffButton.lua) shows the newest
-- one you can return and casts on a press; nothing here casts anything.
--
-- For each favour the buff is chosen fresh: your class's buffs you know, in
-- order, skipping ones that can't go to a stranger (Battle Shout),
-- ones their class has no use for (Intellect to a warrior), and ones they
-- already wear when the game lets us see. A buff they wear with under the
-- renew setting's share of its time left (#269), of a rank yours can
-- replace, counts as missing, so you can renew it.
--
-- Safety: buffing a player flagged for PvP flags you too. A favour is offered
-- only when you are flagged yourself, or the game shows them right now (on a
-- nameplate, as your target, focus or under your mouse) and says they aren't
-- flagged. The one exception is the owner's rule (#306, #316): a member of
-- your group, once you're inside a dungeon or raid with every member of it
-- in there with you (GroupBuffs.FlaggedMayBeBuffed, the rule buff mode
-- follows), since nobody can attack you there. A player outside your group
-- never is. The flag and the rule are read each time the button is armed,
-- which includes the moment you press it; an earlier reading is never
-- trusted, since anyone can flag at any time.
--
-- Favours are kept in memory only: a /reload or logout forgets them.
--
-- Requests (#40, Requests.lua): a player who asks for one of your buffs in
-- chat waits here too, as an entry with the buff they asked for
-- (requested) and no ledger entry. It is offered by the same rules as a
-- favour (seen, in reach, the PvP rule), but only with that buff, which they
-- mustn't already wear. One per player; at most MAX_REQUESTS at once, the
-- oldest going first; they expire like favours. A favour already owed to
-- them keeps its place and notes the buff they asked for. Returning a
-- request tells their copy nothing (it answers no buff of theirs).
--
-- Someone who has left (#270, the owner's decision): a favour whose player
-- the game doesn't show right now, or whom the game says your buff can't
-- reach, doesn't hold the button. The next favour is offered, or the button
-- hides. The favour is kept, and offered again once they're back, within
-- the owed time.
--
-- One round each way (#37): every buff of yours the game says went to a
-- player (UNIT_SPELLCAST_SENT names them), from the button or cast by hand,
-- is remembered. Their buff back within RETURNED_RECENTLY answers yours, so
-- it isn't owed. A hand-cast buff that reaches someone you owe returns their
-- favour, as the button would. And when you return a favour, your copy tells
-- theirs over the hidden channel (Comm.lua) that this buff answers theirs,
-- so their copy doesn't owe you one back, however long the favour waited.
--
-- Rank and level (#459): the buff is cast at the highest rank you know that
-- their level allows (BuffData.CastFor): your highest by its plain name, a
-- lower one by name and rank. A player whose level
-- the game won't give isn't offered one, and says why; one too low for every
-- rank of a buff is offered your next buff instead. After a refusal by the
-- game about them (#483: out of range, out of sight, too low level), their
-- favour waits HELD_BACK_SECONDS before it's offered again; one about you
-- (no mana, the global cooldown) holds nobody.
local _, ns = ...
local Util = ns.Util
local Read = Util.ReadGameValues

local Offers = {}
ns.Offers = Offers

Offers.MAX = 20                 -- favours kept at once; the oldest goes first
Offers.MAX_AURAS = 40           -- buffs read per player when checking what they wear
Offers.RETURNED_RECENTLY = 600  -- seconds after you buff someone that their buff back isn't a new one
Offers.MAX_NAMEPLATES = 40      -- nameplate tokens looked through for a player
Offers.MAX_REMEMBERED = 200     -- players whose buff from you is remembered at once; the oldest goes first
Offers.CAST_WAIT = 15           -- seconds a hand-cast buff of yours may take to land after it is sent
Offers.MAX_CASTS_WAITING = 8    -- hand-cast buffs remembered as sent; the oldest goes first
-- A copy's "this answers yours" mark and the buff it marks arrive apart, in
-- either order: they belong together within this many seconds.
Offers.MARK_SECONDS = 30
Offers.MAX_MARKS = 50           -- marks waiting for their buff at once; the oldest goes first
Offers.MAX_REQUESTS = 5         -- requests in chat waiting at once (#40); the oldest goes first
Offers.HELD_BACK_SECONDS = 15   -- refused for a reason about them (#459, #483), their favour waits this long

local favours = {}          -- newest last: { name, unit, class, owedAt, ledgerEntry, requested, request }
local buffedAt = {}         -- [full name] = GetTime() a buff of yours last reached them
local marks = {}            -- [full name] = GetTime() their copy said their buff answers yours
local castsWaiting = {}     -- newest last: { guid, name, buff, spell, at }, hand-cast buffs sent
local heldBack = {}         -- [full name] = GetTime() the game refused the button's cast to them (#459)
local listeners = {}
local oweListeners = {}

-- Call fn() whenever the favours change (the buff-back button re-arms).
function Offers.OnChange(fn)
    listeners[#listeners + 1] = fn
end

-- Call fn() each time someone outside your group buffs you and is owed one
-- back (buff mode may turn on: BuffModeAuto.lua).
function Offers.OnOwe(fn)
    oweListeners[#oweListeners + 1] = fn
end

local function Changed()
    for _, fn in ipairs(listeners) do fn() end
end

-- Whether your rules leave a buff of yours for this favour (#408): one of
-- your buffs for others that their class can use and your Buff Back rule
-- gives them (a class that can't be read may yet show one). A request, or a
-- favour that asked for a buff, always may: a request is given whatever the
-- rules say. While the #408 choice is pending the rules give everyone
-- everything (BuffRules.AllowsStranger), as in 1.3.3, but a favour none of
-- your buffs suit still isn't counted (#419). One your rules leave nothing
-- for isn't counted (Count), holds no place on the button (Current) and
-- turns nothing on (OnOwe), so buff mode never lends its key for a favour
-- the button can't return (#366's lesson).
local function Givable(favour)
    if favour.request or (favour.requested and ns.Requests.Listening()) then
        return true
    end
    for _, buff in ipairs(ns.BuffData.Offerable()) do
        if not buff.selfCast and ns.BuffData.Useful(buff, favour.class)
            and ns.BuffRules.AllowsStranger(buff, favour.class) ~= false then
            return true
        end
    end
    return false
end

-- A favour whose player was too low for every buff of yours that suits
-- them (#459, tooLowAt: their level then) and still is: their level reads
-- no higher, or can't be read now. It isn't counted and turns nothing on,
-- as Givable's rule (#366's lesson): buff mode never lends its key for it.
-- The button still looks at it, so a level-up brings it back.
local function StillTooLow(favour)
    if not favour.tooLowAt then return false end
    local unit = Offers.UnitFor(favour.name)
    local level = unit and ns.BuffData.LevelOf(unit)
    return not level or level <= favour.tooLowAt
end

local ChooseBuff -- below: the buff to give a favour

local function IndexOf(name)
    for i, favour in ipairs(favours) do
        if favour.name == name then return i end
    end
end

-- Tokens that may show them, in the order they're checked: you can target
-- or mouse over them, and they may show on a nameplate (whose numbers the
-- game hands out afresh all the time).
-- Last, your group's slots (#40: a group member may ask for a buff in
-- chat), which name a member wherever they are: they count only while the
-- game says it shows them (UnitIsVisible).
local LOOKUP_TOKENS = { "target", "mouseover", "focus" }
for i = 1, Offers.MAX_NAMEPLATES do LOOKUP_TOKENS[#LOOKUP_TOKENS + 1] = "nameplate" .. i end
local GROUP_TOKENS = {}
for i = 1, 4 do GROUP_TOKENS["party" .. i] = true end
for i = 1, 40 do GROUP_TOKENS["raid" .. i] = true end
for i = 1, 4 do LOOKUP_TOKENS[#LOOKUP_TOKENS + 1] = "party" .. i end
for i = 1, 40 do LOOKUP_TOKENS[#LOOKUP_TOKENS + 1] = "raid" .. i end

-- The full name of the player token shows now, or nil. A group slot that
-- the game doesn't say is shown (out of sight, another zone, or it won't
-- say) shows nobody.
local function Shown(token)
    if GROUP_TOKENS[token] and Read(UnitIsVisible, token) ~= true then return nil end
    return Util.UnitFullName(token)
end

-- Who the game shows right now: [full name] = the unit tokens showing them.
-- Read once per check of the favours, not once per favour.
local function VisiblePlayers()
    local visible = {}
    for _, token in ipairs(LOOKUP_TOKENS) do
        local name = Shown(token)
        if name then
            visible[name] = visible[name] or {}
            table.insert(visible[name], token)
        end
    end
    return visible
end

-- The unit tokens that are them now: the one they were last seen under, and
-- any other showing them (the first becomes the one they were seen under).
-- Empty if none is.
local function LiveUnits(favour, visible)
    local units = {}
    if favour.unit and Shown(favour.unit) == favour.name then units[1] = favour.unit end
    for _, token in ipairs((visible or VisiblePlayers())[favour.name] or {}) do
        if token ~= units[1] then units[#units + 1] = token end
    end
    if units[1] then favour.unit = units[1] end
    return units
end

-- A unit token that is them right now (your target first), or nil.
function Offers.UnitFor(name)
    local units = VisiblePlayers()[name]
    return units and units[1] or nil
end

-- Read what we can about them now. Returns a unit token that is them (or
-- nil), and whether they're flagged for PvP: true if any token showing them
-- says so, false if every one says not, nil if none can say.
local function Observe(favour, visible)
    local units = LiveUnits(favour, visible)
    local unit = units[1]
    if not unit then return nil, nil end
    if not favour.class then favour.class = select(2, Util.UnitClassIf(unit, favour.name)) end
    local flagged
    for _, token in ipairs(units) do
        local pvp = Read(UnitIsPVP, token)
        if pvp == true then return unit, true end
        if pvp == false then flagged = false end
    end
    return unit, flagged
end

-- true / false whether the unit wears this buff (any rank, group version or
-- blocker), or nil when the game won't say (no unit, or hidden in a fight).
-- With true, the aura that counts comes second.
-- runningLow (optional): function(aura, buff) saying a readable aura of it
-- doesn't count, as it's running out (buff back's renewal, #269).
function Offers.Wears(unit, buff, runningLow)
    local api = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    if not unit or not api then return nil end
    for i = 1, Offers.MAX_AURAS do
        local ok, aura = pcall(api, unit, i, "HELPFUL")
        if not ok or Util.IsSecret(aura) then return nil end
        if aura == nil then return false end
        local id = aura.spellId
        if Util.IsSecret(id) then return nil end
        if ns.BuffData.Covers(buff, id) and not (runningLow and runningLow(aura, buff)) then return true, aura end
    end
    return false
end

-- The renew setting (#269) as a fraction, read defensively: settings
-- damaged mid-session mustn't stop the button.
local function RenewShare()
    local limits = ns.Config.LIMITS.renewPercent
    return Util.ClampNumber(ns.db.buffBack.renewPercent, limits.min, limits.max,
        ns.Config.DEFAULTS.buffBack.renewPercent) / 100
end

-- The aura's full time and time left in seconds, or nil when they can't be
-- read (secret, not numbers, or it never runs out). Secrets are never compared.
local function TimesOf(aura)
    local duration, expires = aura.duration, aura.expirationTime
    if Util.IsSecret(duration) or Util.IsSecret(expires) then return nil end
    if type(duration) ~= "number" or type(expires) ~= "number" then return nil end
    -- Each test says yes only for a real number, so NaN is a no. An expiry
    -- of 0 is an aura that never runs out.
    if not (duration > 0 and expires > 0) then return nil end
    return duration, expires - GetTime()
end

-- Whether spellId is one of buff's own single ranks (not a group version).
local function IsSingleRank(buff, spellId)
    for _, id in ipairs(buff.ranks) do
        if id == spellId then return true end
    end
    return false
end

-- Whether aura (readable, wearing buff) is partly worn off for buff back
-- (#269): under the renew setting's share of its full time left, and a rank
-- your cast can replace (never over a stronger one: #41, #206, #253). Only a
-- single rank: a group version lasts longer than your single cast, so
-- renewing it would leave them with less time. A time that can't be read is
-- never worn off.
local function WornOff(aura, buff)
    return Offers.WornOffBelow(aura, buff, RenewShare())
end

-- The same test with the share given: under share of its full time left.
-- Passers-by use a half (#39, the owner's Q4). Only your own copy of a
-- Blessing (a buff with a family) is ever worn off: another paladin's is
-- theirs, whatever its time left, and one whose caster can't be read fails
-- closed (#623, the owner's decision 15 on #611, as GroupBuffs keeps it).
function Offers.WornOffBelow(aura, buff, share)
    if not IsSingleRank(buff, aura.spellId) then return false end
    if buff.family and Util.CastByYou(aura.sourceUnit) ~= true then return false end
    local duration, left = TimesOf(aura)
    if not duration then return false end
    if left >= duration * share then return false end
    return ns.BuffData.CanReplace(buff, aura.spellId)
end

-- For the debug log: how much of aura's time is left, as text.
local function LeftText(aura)
    local duration, left = TimesOf(aura)
    if not duration then return "time left can't be read" end
    left = math.max(0, math.floor(left))
    return string.format("%dm %02ds left, %d%%", math.floor(left / 60), left % 60,
        math.floor(left / duration * 100))
end

-- Room for name in a [name] = time table that holds at most limit: when it
-- is full, the oldest goes. Old entries otherwise stay until pushed out;
-- Within ignores them.
local function MakeRoom(times, name, limit)
    if times[name] then return end
    local count, oldest = 0, nil
    for who, at in pairs(times) do
        count = count + 1
        if not oldest or at < times[oldest] then oldest = who end
    end
    if count >= limit then times[oldest] = nil end
end

-- Whether the time at is at most maxAge seconds before now (never after it).
local function Within(at, maxAge, now)
    return at ~= nil and now >= at and now - at <= maxAge
end

-- Let go, without a note, of anything owed to a player on the ignore list,
-- whatever the case of either name (Ignore.Has, #353). Ignore.Add lets
-- theirs go itself (Offers.Forget), but an import, another addon or a /run
-- can put them on the list without it. Run wherever the favours are read,
-- as Expire is, so nothing counts or offers a favour that is never given:
-- not the button, not buff mode's "nothing left to do", not the status.
local function DropIgnored()
    for i = #favours, 1, -1 do
        if ns.Ignore.Has(favours[i].name) then table.remove(favours, i) end
    end
end

-- Someone outside your group buffed you. unit: the token they were seen
-- under, if any; ledgerEntry: their ledger entry, marked when you return it.
function Offers.Owe(name, unit, ledgerEntry)
    local now = GetTime()
    local marked = Within(marks[name], Offers.MARK_SECONDS, now)
    if marked or Within(buffedAt[name], Offers.RETURNED_RECENTLY, now) then
        -- Their buff answers yours: owing it back would trade buffs forever.
        -- A mark answers one buff.
        if marked then marks[name] = nil end
        if ledgerEntry then ns.Ledger.NoteNotReturned(ledgerEntry, "it answered your buff to them") end
        ns.Diag.Log("buffBack", "not owing %s: their buff answers yours%s", name,
            marked and " (their copy said so)" or "")
        return
    end
    -- An ignored player's favour takes no room (#353): it goes before a
    -- real one is pushed out.
    DropIgnored()
    local i = IndexOf(name)
    local old = i and table.remove(favours, i)
    -- A buff they asked for in chat (#40) is still the one they'd like.
    local favour = { name = name, unit = unit, owedAt = now, ledgerEntry = ledgerEntry,
        requested = old and old.requested or nil }
    Observe(favour)
    favours[#favours + 1] = favour
    -- Over the limit, the oldest request goes first (#40: requests never
    -- take a favour's room), then the oldest favour.
    while #favours > Offers.MAX do
        local oldest = 1
        for j, entry in ipairs(favours) do
            if entry.request then
                oldest = j
                break
            end
        end
        table.remove(favours, oldest)
    end
    ns.Diag.Log("buffBack", "you owe %s a buff", name)
    Changed()
    if not Givable(favour) then
        ns.Diag.Log("buffBack", "your rules for strangers leave %s nothing: not offered", name)
        return
    end
    -- Too low for every buff of yours (#459): owed, but not counted, so
    -- the trigger below finds nothing to do (BuffModeAuto's Settled).
    local myBuffs, held = ns.Water.Filter(ns.BuffData.Offerable())
    favour.tooLowAt = select(5, ChooseBuff(favour, myBuffs, held))
    if StillTooLow(favour) then
        ns.Diag.Log("buffBack", "%s is too low level for every buff of yours: not counted", name)
    end
    for _, fn in ipairs(oweListeners) do fn() end
end

-- Forget favours older than the setting. Returns true if any went.
local function Expire(now)
    -- Read defensively: settings damaged mid-session mustn't stop the button.
    local limits = ns.Config.LIMITS.owedMinutes
    local minutes = Util.ClampNumber(ns.db.buffBack.owedMinutes, limits.min, limits.max,
        ns.Config.DEFAULTS.buffBack.owedMinutes)
    local limit = minutes * 60
    local any = false
    for i = #favours, 1, -1 do
        if now - favours[i].owedAt > limit then
            local favour = table.remove(favours, i)
            if favour.ledgerEntry then
                ns.Ledger.NoteNotReturned(favour.ledgerEntry, "the time to return it ran out")
            end
            any = true
        end
    end
    return any
end

-- Whether the game says your buff can't reach them (out of range).
local function OutOfReach(buff, unit)
    local spell = buff and ns.BuffData.SpellName(buff)
    return spell ~= nil and Util.InSpellRange(spell, unit) == false
end

-- A player asked for buff in chat (Requests.lua, #40). One request per
-- player: a second one while theirs waits is refused, so asking again never
-- moves them up. A favour already owed to them keeps its place and notes
-- the buff. At most MAX_REQUESTS wait at once (the oldest goes first), and
-- a request never pushes out a favour. Returns true if queued, or false and
-- why not.
function Offers.Request(name, buff)
    -- An expired request mustn't block a fresh one, or count against the
    -- limit; nor one of an ignored player's. Both go before the index below
    -- is taken: removing an entry ahead of theirs would move it.
    Expire(GetTime())
    DropIgnored()
    local i = IndexOf(name)
    if i then
        local favour = favours[i]
        if favour.requested then return false, "they already have a request waiting" end
        favour.requested = buff
        Changed()
        return true
    end
    local count, oldest = 0, nil
    for j, favour in ipairs(favours) do
        if favour.request then
            count = count + 1
            oldest = oldest or j
        end
    end
    if count >= Offers.MAX_REQUESTS then
        local dropped = table.remove(favours, oldest)
        ns.Diag.Log("requests", "dropped %s's request: %d are waiting", dropped.name, count)
    elseif #favours >= Offers.MAX then
        return false, "the button already holds as many as it keeps"
    end
    local favour = { name = name, owedAt = GetTime(), requested = buff, request = true }
    Observe(favour)
    favours[#favours + 1] = favour
    Changed()
    return true
end

-- Let every request in chat go (#40: requests were turned off, by any
-- path: ns.RefreshEvents). A favour that noted a request keeps its place,
-- without the asked-for buff.
function Offers.DropRequests()
    local any = false
    for i = #favours, 1, -1 do
        local favour = favours[i]
        if favour.request then
            table.remove(favours, i)
            any = true
        elseif favour.requested then
            favour.requested = nil
        end
    end
    if any then Changed() end
end

-- How many of the entries waiting are requests in chat (#40).
function Offers.RequestCount()
    DropIgnored()
    local count = 0
    for _, favour in ipairs(favours) do
        if favour.request then count = count + 1 end
    end
    return count
end

-- Whether a favour may go to them though they're flagged for PvP, or their
-- flag can't be read: you're flagged too, or by the owner's rule (#316)
-- they're a member of your group and GroupBuffs.FlaggedMayBeBuffed holds
-- (you're inside a dungeon or raid with every member in there with you).
-- Membership counts only when the game names them in one of your group's
-- slots; anything it won't say leaves the favour refused. The rule comes
-- first: it holds only when the game says whether you're in a raid, which
-- Greeter.IsInMyGroup reads as it is.
local function FlaggedMayBeBuffed(favour)
    if Read(UnitIsPVP, "player") == true then return true end
    return ns.GroupBuffs.FlaggedMayBeBuffed() == true and ns.Greeter.IsInMyGroup(favour.name) == true
end

-- The buff a request asks for, if it can be given now: one you still know
-- and give when asked (BuffData.Requestable: "never offer" and your rules
-- for who gets it don't stop a request, #408; one offered only on request,
-- #350, counts; a water buff isn't held for water, as they asked), that
-- their class can use, and not one they wear, unless
-- theirs is partly worn off (#269). nil and why not; away is true, with no
-- reason, when the game says your buff can't reach them.
local function Requested(favour, unit)
    local buff = favour.requested
    local spell = ns.BuffData.SpellName(buff) or buff.key
    local offered = false
    for _, mine in ipairs(ns.BuffData.Requestable()) do
        if mine == buff then
            offered = true
            break
        end
    end
    if not offered then return nil, "they asked for " .. spell .. ", which you don't offer" end
    -- A request is granted whatever your rules and Never offer say (the
    -- owner, #408), but never a buff their class can't use.
    if not ns.BuffData.Useful(buff, favour.class) then return nil, "their class can't use " .. spell end
    -- Unknown (hidden in a fight) counts as not wearing it, as for favours.
    if Offers.Wears(unit, buff, WornOff) == true then return nil, "they already have " .. spell end
    if OutOfReach(buff, unit) then return nil, nil, true end
    -- The rank their level allows (#459): a request asks for that buff only.
    local cast, why, low = ns.BuffData.CastFor(buff, unit)
    if not cast then return nil, why, nil, nil, low and ns.BuffData.LevelOf(unit) or nil end
    return buff, nil, nil, cast
end

-- The buff to give this favour, or nil and why not. away is true, with no
-- reason, when they've left (#270): the game doesn't show them, or says
-- your buff can't reach them. Fourth, with the buff: what to cast it as
-- (BuffData.CastFor, #459: the rank their level allows). Fifth, with no buff: their level,
-- when the only reason is that it's too low for every rank of each buff
-- that suits them, none of them worn (they can't have one from you until
-- they level up).
function ChooseBuff(favour, myBuffs, held, visible)
    local unit, flagged = Observe(favour, visible)
    if not unit or OutOfReach(myBuffs[1], unit) then return nil, nil, true end
    if Read(UnitIsDeadOrGhost, unit) == true then return nil, "they're dead" end
    if flagged ~= false and not FlaggedMayBeBuffed(favour) then
        if flagged then return nil, "they're flagged for PvP and you aren't" end
        return nil, "can't see whether they're flagged for PvP (target them, or show friendly nameplates)"
    end
    -- The buff they asked for (#40): only that one for a request; a favour
    -- whose asked-for buff can't be given now gets the usual choice. With
    -- the setting off (or damaged), a request holds nothing, and a favour's
    -- asked-for buff is passed over. (A player ignored since never gets
    -- here: Offers.Current lets theirs go first, #353.)
    if favour.request and not ns.Requests.Listening() then return nil, nil, true end
    if favour.requested and ns.Requests.Listening() then
        local buff, reason, away, cast, lowAt = Requested(favour, unit)
        if buff or favour.request then return buff, reason, away, cast, lowAt end
    end
    if #myBuffs == 0 then
        if held then return nil, ns.Water.HeldReason(held) end
        if #ns.BuffData.Mine() > 0 then return nil, "you've marked all your buffs never offer" end
        return nil, "you know no buffs to give"
    end
    local suitable, unsure, whose, notCast, allLow = 0, false, false, nil, true
    for _, buff in ipairs(myBuffs) do
        -- Your Buff Back rule for the buff (#408): everyone, chosen
        -- classes, or off. A class that can't be read gets no buff by class.
        local usable = not buff.selfCast and ns.BuffData.Useful(buff, favour.class)
        local rule = usable and ns.BuffRules.AllowsStranger(buff, favour.class)
        local allowed = rule == true
        if usable and rule == nil then unsure = true end
        if allowed then
            suitable = suitable + 1
            -- Unknown (hidden in a fight) counts as not wearing it.
            local wears, aura = Offers.Wears(unit, buff, WornOff)
            -- One Blessing of yours per player (#422), as buff mode and
            -- passers-by keep it (GroupBuffs.WearsMyFamily): another of
            -- yours they wear would be replaced. A caster that can't be
            -- read leaves this buff unchosen; a buff of no family is still
            -- offered.
            local other = false
            if wears ~= true and buff.family then
                other = ns.GroupBuffs.WearsMyFamily(unit, buff.family, buff)
                if other == nil then whose = true end
            end
            if wears ~= true and other == false then
                if OutOfReach(buff, unit) then return nil, nil, true end
                -- The rank their level allows (#459). When none can be cast
                -- (too low for every rank, or their level unreadable), your
                -- next buff is tried, and the first reason kept.
                local cast, why, low = ns.BuffData.CastFor(buff, unit)
                if cast then return buff, nil, nil, cast end
                notCast = notCast or why
                allLow = allLow and low == true
            else
                -- Worn, or another of your Blessings is: wanted again once it
                -- wears off, so a level too low for the rest settles nothing.
                allLow = false
            end
            -- Said once per favour and buff: the button re-arms often.
            favour.skipLogged = favour.skipLogged or {}
            if wears == true and not favour.skipLogged[buff.key] then
                favour.skipLogged[buff.key] = true
                local stronger = not ns.BuffData.CanReplace(buff, aura.spellId)
                ns.Diag.Log("buffBack", "skipping %s for %s: they wear %s (%s)",
                    ns.BuffData.SpellName(buff) or buff.key, favour.name,
                    stronger and "one yours can't replace" or "it", LeftText(aura))
            elseif other == true and not favour.skipLogged[buff.key .. "\1family"] then
                favour.skipLogged[buff.key .. "\1family"] = true
                ns.Diag.Log("buffBack", "skipping %s for %s: they wear another of your %s buffs",
                    ns.BuffData.SpellName(buff) or buff.key, favour.name, buff.family)
            end
        end
    end
    if whose then return nil, "can't tell whose Blessing they have" end
    -- Settled as too low only when every buff that may suit them is: none
    -- worn now, none whose rule can't tell their class yet.
    if unsure then allLow = false end
    if notCast then return nil, notCast, nil, nil, allLow and ns.BuffData.LevelOf(unit) or nil end
    if suitable > 0 then return nil, "they already have your buffs" end
    -- (A favour your rules leave nothing for isn't here: Givable.)
    if unsure then return nil, "can't see their class" end
    return nil, "none of your buffs suit them"
end

-- What the button should offer now: { name, buff, spell }, or nil and why
-- not. Newest favour first. With a list (#43), every favour the button
-- could offer is appended to it, newest first, instead of stopping at the
-- first, so the clickable list is made by these same rules. A favour whose
-- player has left gives no reason (#270); when every favour is so, the
-- third value is true: nothing owed is worth the button's face.
-- A favour or request whose player is on the ignore list is let go first,
-- however they got there (DropIgnored, #353): it's never offered.
function Offers.Current(list)
    if not ns.db or not ns.db.enabled then return nil, "the addon is off" end
    -- A section lost mid-session reads as off (#384): the button's refresh
    -- comes here, and must not raise an error.
    local buffBack = ns.db.buffBack
    if type(buffBack) ~= "table" or not buffBack.enabled then return nil, "offering your buff back is off" end
    -- No Changed() here: the button is the caller, and would re-enter.
    Expire(GetTime())
    DropIgnored()
    if #favours == 0 then return nil, "nobody is owed a buff" end
    -- Water breathing waits for water (Water.lua).
    local myBuffs, held = ns.Water.Filter(ns.BuffData.Offerable())
    local visible = VisiblePlayers()
    local firstReason, first, owed = nil, nil, false
    for name, at in pairs(heldBack) do
        if not Within(at, Offers.HELD_BACK_SECONDS, GetTime()) then heldBack[name] = nil end
    end
    for i = #favours, 1, -1 do
        local favour = favours[i]
        local buff, reason, away, cast, lowAt
        if not Givable(favour) then
            away = true -- your rules leave them nothing: it holds no place (#408)
        elseif heldBack[favour.name] then
            -- The game refused the button's last cast to them (#459).
            owed, reason = true, "the game refused your last cast to them"
        else
            owed = true
            buff, reason, away, cast, lowAt = ChooseBuff(favour, myBuffs, held, visible)
            favour.tooLowAt = lowAt
        end
        local spell = buff and ns.BuffData.SpellName(buff)
        if spell and cast then
            -- spell names the buff; cast is what the press casts, with its rank.
            local offer = { name = favour.name, buff = buff, spell = spell, castSpell = cast,
                request = favour.request }
            if not list then return offer end
            first = first or offer
            list[#list + 1] = offer
        elseif not away then
            firstReason = firstReason
                or (Util.DisplayName(favour.name) .. ": " .. (reason or "the spell's name isn't known"))
        end
    end
    if first then return first end
    if not owed then return nil, "nobody is owed a buff" end
    if not firstReason then return nil, "everyone you owe is out of sight or out of range", true end
    return nil, firstReason
end

-- The game refused the button's cast to them, for a reason about them
-- (#459, #483: BuffButton.RefusalKind): their favour or request waits HELD_BACK_SECONDS, so the button doesn't go back
-- to them at every press.
function Offers.NoteRefused(name)
    if type(name) ~= "string" then return end
    MakeRoom(heldBack, name, Offers.MAX)
    heldBack[name] = GetTime()
end

-- A buff of yours (spell) reached them, from the button or by hand. Their
-- buff back within RETURNED_RECENTLY answers it. If you owed them, the
-- favour is returned and their copy is told this buff answers theirs.
-- false if they weren't owed (it expired or was let go before the cast landed).
-- A request in chat (#40) counts as returned too, with true second: it
-- answers no buff of theirs, so their copy isn't told it does.
function Offers.MarkReturned(name, spell)
    local now = GetTime()
    MakeRoom(buffedAt, name, Offers.MAX_REMEMBERED)
    buffedAt[name] = now
    ns.Exchange.NoteGiven(name)
    local i = IndexOf(name)
    if not i then return false end
    local favour = table.remove(favours, i)
    if favour.ledgerEntry then ns.Ledger.Returned(favour.ledgerEntry, spell) end
    if favour.request then
        Changed()
        return true, true
    end
    ns.Comm.SendAnswer(name)
    Changed()
    return true, false
end

-- Their copy says the buff they just gave you answers yours (Comm.lua's
-- ANSWER). Untrusted, but it can only stop you owing the sender. A favour
-- owed for their buff a moment ago is let go; otherwise the mark waits for
-- their buff.
function Offers.OnAnswerMark(name)
    local now = GetTime()
    local i = IndexOf(name)
    -- A request in chat (#40) is no buff of theirs: their mark can't answer it.
    if i and not favours[i].request and Within(favours[i].owedAt, Offers.MARK_SECONDS, now) then
        local favour = table.remove(favours, i)
        if favour.ledgerEntry then ns.Ledger.NoteNotReturned(favour.ledgerEntry, "it answered your buff to them") end
        ns.Diag.Log("buffBack", "not owing %s: their copy says their buff answers yours", name)
        Changed()
        return
    end
    MakeRoom(marks, name, Offers.MAX_MARKS)
    marks[name] = now
end

-- Tokens a hand cast can go to that the game may name only by first name.
local CAST_TARGET_TOKENS = { "target", "mouseover", "focus", "softfriend" }
-- Players a cast can reach without those tokens (a self-cast, an @party1
-- macro): one of them sharing the first name makes it ambiguous.
local CAST_OTHER_TOKENS = { "player" }
for i = 1, 4 do CAST_OTHER_TOKENS[#CAST_OTHER_TOKENS + 1] = "party" .. i end
for i = 1, 40 do CAST_OTHER_TOKENS[#CAST_OTHER_TOKENS + 1] = "raid" .. i end

-- The full name of the player UNIT_SPELLCAST_SENT says a cast went to, or
-- nil. The game may give "First", "First Surname" or "First-Surname". A
-- first name alone counts only when exactly one player of that name is your
-- target, mouseover, focus or soft target, and neither you nor anyone in
-- your group has it: guessing could block a real favour from someone else
-- of that name.
function Offers.CastTarget(reported)
    local full = Util.FullName(reported)
    if not full or full:find("-", 1, true) then return full end
    local found
    for _, token in ipairs(CAST_TARGET_TOKENS) do
        local name = Util.UnitFullName(token)
        if name and Util.FirstName(name) == full then
            if found and found ~= name then return nil end
            found = name
        end
    end
    for _, token in ipairs(CAST_OTHER_TOKENS) do
        local name = Util.UnitFullName(token)
        if name and name ~= found and Util.FirstName(name) == full then return nil end
    end
    return found
end

-- A text the game gave that is usable as a key: a non-empty string, not secret.
local function ReadableText(value)
    if Util.IsSecret(value) or type(value) ~= "string" or value == "" then return nil end
    return value
end

-- UNIT_SPELLCAST_SENT for a cast of yours no press of the button sent (one
-- cast by hand): a buff to a player the game names waits to land. Unreadable
-- details remember nothing.
function Offers.OnCastSent(unit, castTargetName, castGUID, spellId)
    if unit ~= "player" or Util.IsSecret(spellId) or type(spellId) ~= "number" then return end
    local buff = ns.BuffData.ForCast(spellId)
    -- A self-buff (#44) reaches nobody's favour, whoever the game names as
    -- its target (your target, say: unconfirmed, #326).
    if not buff or buff.selfCast then return end
    local guid, name = ReadableText(castGUID), Offers.CastTarget(castTargetName)
    if not guid or not name then
        ns.Diag.Log("buffBack", "a buff cast by hand: can't tell which player it went to")
        return
    end
    local cast = { guid = guid, name = name, buff = buff, spell = ns.BuffData.SpellName(buff), at = GetTime() }
    castsWaiting[#castsWaiting + 1] = cast
    if #castsWaiting > Offers.MAX_CASTS_WAITING then table.remove(castsWaiting, 1) end
end

-- UNIT_SPELLCAST_SUCCEEDED for a cast no press of the button answers: a
-- hand-cast buff sent to a player has reached them, if it landed in time.
-- Their copy hears it was you (#138), once: the cast is then forgotten.
function Offers.OnCastLanded(unit, castGUID)
    local guid = ReadableText(castGUID)
    if unit ~= "player" or not guid or not ns.db or not ns.db.enabled then return end
    for i, cast in ipairs(castsWaiting) do
        if cast.guid == guid and Within(cast.at, Offers.CAST_WAIT, GetTime()) then
            table.remove(castsWaiting, i)
            ns.Receipts.Send(cast.name, cast.buff)
            local buffBack = ns.db.buffBack -- lost mid-session reads as off (#387)
            if type(buffBack) == "table" and buffBack.enabled and Offers.MarkReturned(cast.name, cast.spell) then
                ns.Diag.Log("buffBack", "returned %s's favour by hand", cast.name)
            end
            return
        end
    end
end

-- Let a favour go (right-click on the button).
function Offers.LetGo(name)
    local i = IndexOf(name)
    if not i then return false end
    local favour = table.remove(favours, i)
    if favour.ledgerEntry then ns.Ledger.NoteNotReturned(favour.ledgerEntry, "you let it go") end
    Changed()
    return true
end

-- Drop what is owed to a player without a note (they were ignored): their
-- favour or request, matched as the ignore list matches names, whatever
-- their case (#353: "bob-stone" lets Bob-Stone's go).
function Offers.Forget(name)
    local key = ns.Config.IgnoreKey(name)
    local any = false
    for i = #favours, 1, -1 do
        if ns.Config.IgnoreKey(favours[i].name) == key then
            table.remove(favours, i)
            any = true
        end
    end
    if any then Changed() end
end

-- Whether a favour or a request waits for them (passers-by leave them to
-- these, #39).
function Offers.Has(name)
    return IndexOf(name) ~= nil
end

-- How many are owed: none to a player on the ignore list, and none your
-- rules leave nothing for (Givable, #408).
function Offers.Count()
    DropIgnored()
    local n = 0
    for _, favour in ipairs(favours) do
        if Givable(favour) and not StillTooLow(favour) then n = n + 1 end
    end
    return n
end
