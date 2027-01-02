-- Guild logins, guild joins and party joins.
local _, ns = ...
local Util = ns.Util

local Greeter = {}
ns.Greeter = Greeter

-- How long an "X has come online" line may wait for a roster refresh to
-- confirm X is a guild member (the same line is used for friends).
Greeter.PENDING_TIMEOUT = 30
Greeter.MAX_PENDING = 100

local members = {} -- [full name] = their class as players read it ("warrior"), or true
-- [full name] = the zone an online member is in, from the last readable
-- roster update (#486): plain text, never a secret, at most MAX_ZONE_BYTES.
local zones = {}
-- [full name] = the rank index the last readable roster update gave them
-- (#496): a whole number, 0 for the guild master. Nobody's while the
-- roster can't be read, so no one counts as a guild leader then.
local ranks = {}
local pendingOnline = {}
local pendingCount = 0

-- A yes-or-no answer from the game (IsInGroup, IsInRaid, IsInGuild): true,
-- false, or nil when it can't be read (an error, a secret, anything but a
-- boolean). A nil is never taken as either answer: each reader picks the
-- pessimistic side for what it decides (#400).
local function Flag(fn, ...)
    local value = Util.ReadGameValues(fn, ...)
    if type(value) == "boolean" then return value end
end

local function GuildChannel()
    if Flag(IsInGuild) == true then return "GUILD" end
end

-- IsInGroup(nil) means any group, so a missing constant must not get there.
-- True, false, or nil when the game's answer can't be read.
local function InInstanceGroup()
    if LE_PARTY_CATEGORY_INSTANCE == nil then return false end
    return Flag(IsInGroup, LE_PARTY_CATEGORY_INSTANCE)
end

-- The group's chat route, or nil: not grouped, or a group the game won't
-- describe, where a line could go to a route it doesn't accept (#400).
function Greeter.GroupChannel()
    local instance = InInstanceGroup()
    if instance ~= false then return instance and "INSTANCE_CHAT" or nil end
    local raid = Flag(IsInRaid)
    if raid ~= false then return raid and "RAID" or nil end
    if Flag(IsInGroup) == true then return "PARTY" end
end

local function IsMe(name)
    return name == Util.UnitFullName("player")
end

-- The unit tokens of my group's other members' slots: party1..4, or
-- raid1..40 in a raid (which include me). Built once, so walking the group
-- doesn't build a token string per slot.
local PARTY_UNITS, RAID_UNITS = {}, {}
for i = 1, 4 do PARTY_UNITS[i] = "party" .. i end
for i = 1, 40 do RAID_UNITS[i] = "raid" .. i end

-- Nil when the game won't say whether this is a raid (#400).
local function GroupUnits()
    local raid = Flag(IsInRaid)
    if raid == nil then return nil end
    return raid and RAID_UNITS or PARTY_UNITS
end

-- Is this full name in my group right now? Walks the actual group slots
-- and compares the names the game reports for them, so it never depends on
-- which name format a by-name query happens to accept. Returns true, false,
-- or nil when it can't tell (names are restricted, e.g. in combat).
function Greeter.IsInMyGroup(name)
    local units = GroupUnits()
    if not units then return nil end
    local unreadable = false
    for _, unit in ipairs(units) do
        local exists, secret = Util.Readable(UnitExists(unit))
        if secret then
            unreadable = true
        elseif exists then
            local member, nameSecret = Util.Readable(UnitName(unit))
            if nameSecret then
                unreadable = true
            elseif member and Util.UnitFullName(unit) == name then
                return true
            end
        end
    end
    if unreadable then return nil end
    return false
end

-- How many of the group's slots hold someone (in a raid, you included): 0
-- out of a group, or nil while the group or any slot can't be read.
function Greeter.GroupSize()
    local inGroup = Flag(IsInGroup)
    if inGroup == false then return 0 end
    local units = GroupUnits()
    if inGroup == nil or not units then return nil end
    local n = 0
    for _, unit in ipairs(units) do
        local exists = Flag(UnitExists, unit)
        if exists == nil then return nil end
        if exists then n = n + 1 end
    end
    return n
end

function Greeter.IsGuildMember(name)
    return members[name] ~= nil
end

function Greeter.MemberCount()
    local n = 0
    for _ in pairs(members) do n = n + 1 end
    return n
end

function Greeter.RequestRoster()
    if C_GuildInfo and C_GuildInfo.GuildRoster then
        C_GuildInfo.GuildRoster()
    elseif GuildRoster then
        GuildRoster()
    end
end

-- Players on the ignore list are never greeted or welcomed.
local function Ignored(msgType, name)
    if not ns.Ignore.Has(name) then return false end
    ns.Diag.Log(msgType, "not sending for %s: on your ignore list", name)
    return true
end

-- Checked again just before sending: they may have been ignored meanwhile.
local function NotIgnored(name)
    return function()
        if ns.Ignore.Has(name) then return false, "on your ignore list" end
        return true
    end
end

-- A guild message's moment (#486): {zone} is the guildmate's own zone, read
-- from the roster as the line goes out, or nil when it can't be read.
local function GuildContext(name)
    return { zone = zones[name] }
end

function Greeter.MemberZone(name)
    return zones[name]
end

-- A guildmate's rank index from the last readable roster update (#496):
-- 0 for the guild master, or nil when it isn't known.
function Greeter.MemberRank(name)
    return ranks[name]
end

-- A copy of every guildmate's rank index from the last readable roster
-- update (#496): [full name] = rank. The Guild page lists who is at each.
function Greeter.MemberRanks()
    local out = {}
    for name, rank in pairs(ranks) do out[name] = rank end
    return out
end

-- {name}, {fullname} and, when the roster says, {class}.
local function MemberVars(name)
    local vars = ns.Config.NameVars("guildLogin", name)
    if type(members[name]) == "string" then vars.class = members[name] end
    return vars
end

-- A new member is welcomed once. The game reports them coming online as
-- well as joining, and the two are one arrival (owner's decision on #196):
-- when a guild welcome is scheduled for someone, the first login hello for
-- them after it, or one already waiting to go out, is dropped. That consumes
-- the record, so a later login greets as usual. The record also expires after
-- this many seconds, so a welcome whose login never came can't silence a
-- genuine login later.
Greeter.WELCOME_QUIET = 120
Greeter.MAX_WELCOMED = 100

local welcomed = {} -- [full name] = GetTime() their welcome was scheduled
local welcomedCount = 0

-- Is this name inside its quiet window? A time stamp in the future (the
-- clock went backwards) counts as over, so it can never silence anyone for long.
local function InWelcomeQuiet(name)
    local t = welcomed[name]
    if not t then return false end
    local age = GetTime() - t
    return age >= 0 and age < Greeter.WELCOME_QUIET
end

local function ForgetWelcomed(name)
    welcomed[name] = nil
    welcomedCount = welcomedCount - 1
end

local function RememberWelcomed(name)
    local now = GetTime()
    if welcomed[name] then
        welcomed[name] = now
        return
    end
    -- Bounded: drop what is over, and if the table is still full, the oldest.
    if welcomedCount >= Greeter.MAX_WELCOMED then
        local oldest, oldestT
        for n, t in pairs(welcomed) do
            if not InWelcomeQuiet(n) then
                ForgetWelcomed(n)
            elseif not oldestT or t < oldestT then
                oldest, oldestT = n, t
            end
        end
        if welcomedCount >= Greeter.MAX_WELCOMED and oldest then ForgetWelcomed(oldest) end
    end
    welcomed[name] = now
    welcomedCount = welcomedCount + 1
end

function Greeter.WelcomedCount()
    return welcomedCount
end

-- True, and the record is used up, when this login belongs to a welcome.
local function TakeWelcome(name)
    if not InWelcomeQuiet(name) then return false end
    ForgetWelcomed(name)
    return true
end

-- A member who logs straight back in after a disconnect isn't greeted again
-- (owner's decision on #290): a login hello is remembered for this many
-- seconds, from the moment it was sent. Kept in memory only, so a /reload
-- forgets it. Keyed by the full name parsed from the login line, always a string.
Greeter.HELLO_QUIET = 1800
Greeter.MAX_HELLOED = 200

local helloed = {} -- [full name] = GetTime() our last login hello to them went out
local helloedCount = 0

-- Seconds since the last hello to this name, or nil when it is over, never
-- was, or its time stamp is from the future (the clock went backwards).
local function HelloAge(name)
    local t = helloed[name]
    if not t then return nil end
    local age = GetTime() - t
    if age >= 0 and age < Greeter.HELLO_QUIET then return age end
    return nil
end

local function RememberHello(name)
    if not helloed[name] then
        if helloedCount >= Greeter.MAX_HELLOED then
            local oldest, oldestT
            for n, t in pairs(helloed) do
                if not HelloAge(n) then
                    helloed[n] = nil
                    helloedCount = helloedCount - 1
                elseif not oldestT or t < oldestT then
                    oldest, oldestT = n, t
                end
            end
            if helloedCount >= Greeter.MAX_HELLOED and oldest then
                helloed[oldest] = nil
                helloedCount = helloedCount - 1
            end
        end
        helloedCount = helloedCount + 1
    end
    helloed[name] = GetTime()
end

function Greeter.HelloedCount()
    return helloedCount
end

local function RecentHelloWhy(name)
    local age = HelloAge(name)
    if age then
        return string.format("greeted %d minutes %d seconds ago, within the last %d minutes",
            math.floor(age / 60), math.floor(age % 60), Greeter.HELLO_QUIET / 60)
    end
end

-- Why the guild's leaders keep guild hellos off (#496), or nil.
local function HellosOffWhy()
    if ns.GuildLead.Caps().hellos == false then return "the guild's leaders have turned guild hellos off" end
end

-- Every copy in the guild greets, a random while apart and with different
-- lines, and at most a few of them (GuildHellos.lua, #38).
local function Greet(name)
    if Ignored("guildLogin", name) then return end
    local off = HellosOffWhy()
    if off then return ns.Diag.Log("guildLogin", "not sending for %s: %s", name, off) end
    if TakeWelcome(name) then
        ns.Diag.Log("guildLogin", "not sending for %s: just welcomed to the guild, one arrival", name)
        return
    end
    local recent = RecentHelloWhy(name)
    if recent then
        ns.Diag.Log("guildLogin", "not sending for %s: %s", name, recent)
        return
    end
    ns.Announcer.Schedule("guildLogin", name, {
        channel = GuildChannel, vars = function() return MemberVars(name) end,
        context = function() return GuildContext(name) end,
        taken = function() return ns.GuildHellos.Announced(name) end,
        isValid = function()
            local ok, why = NotIgnored(name)()
            if not ok then return false, why end
            local hellosOff = HellosOffWhy()
            if hellosOff then return false, hellosOff end
            if TakeWelcome(name) then return false, "just welcomed to the guild, one arrival" end
            local again = RecentHelloWhy(name)
            if again then return false, again end
            return true
        end,
        -- Our hello, or another copy's for this login (we stayed quiet
        -- because the most copies had already announced): either way the
        -- member was greeted, so the window starts.
        onDone = function(sent)
            if sent or (ns.GuildHellos.Heard(name) or 0) > 0 then RememberHello(name) end
        end,
        delay = ns.db.guildLogin.delay + ns.GuildHellos.Stagger(),
        hold = function(go, line, drop) ns.GuildHellos.Hold(name, line, go, drop) end,
    })
end

-- A pending name stays until a roster update confirms it (greeted) or it
-- expires. Roster updates can arrive before the refreshed roster (other
-- addons and the guild frame ask for them too), so an update that doesn't
-- list the name yet proves nothing.
local function Expired(t, now)
    return now - t >= Greeter.PENDING_TIMEOUT
end

local function RemovePending(name)
    pendingOnline[name] = nil
    pendingCount = pendingCount - 1
end

-- Drop an expired name. Never greets: a confirmation that came too late is
-- not worth a greeting.
local function ExpireOne(name)
    if members[name] then
        ns.Diag.Log("guildLogin", "roster confirmed %s too late", name)
    else
        ns.Diag.Log("guildLogin", "%s is not in the guild roster (a friend?)", name)
    end
    RemovePending(name)
end

local function ExpirePending()
    local now = GetTime()
    for name, t in pairs(pendingOnline) do
        if Expired(t, now) then ExpireOne(name) end
    end
end

local function AddPending(name, now)
    if not pendingOnline[name] and pendingCount >= Greeter.MAX_PENDING then
        ns.Diag.Log("guildLogin", "too many logins waiting for the roster; not tracking %s", name)
        return
    end
    if not pendingOnline[name] then pendingCount = pendingCount + 1 end
    pendingOnline[name] = now
    -- Another roster update may never come, so expiry has its own timer. It
    -- is this login's timer: a relog since then has its own, so the time
    -- stamp tells (no comparing GetTime() against the timer's own clock).
    C_Timer.After(Greeter.PENDING_TIMEOUT, ns.Diag.Wrap(function()
        if pendingOnline[name] == now then ExpireOne(name) end
    end))
end

function Greeter.PendingCount()
    return pendingCount
end

local loggedMembers -- the count the last logged roster line gave (#268)
-- Unreadable roster updates in a row: logged once per run, with the count
-- when a readable one ends it, as updates come in bursts (#268, #412).
local unreadableRun = 0

-- The most roster rows one update reads: a bound against a damaged count,
-- far above any guild, so a huge number can't stall the client (#412).
Greeter.MAX_ROSTER_ROWS = 5000

-- A value from the game, or nil when it is a secret.
local function Plain(value)
    if Util.IsSecret(value) then return nil end
    return value
end

-- One roster row's name, class, zone, whether they're online and rank
-- index (its first, fifth, sixth, ninth and third answers; the zone and
-- online for #486, the rank for #496), each nil when it's a secret, and all
-- nil when the game's call fails (#412). One call a row; each value is read
-- on its own, so a secret zone or rank can't lose the member.
local function RosterRow(i)
    local ok, name, _, rank, _, class, zone, _, _, online = pcall(GetGuildRosterInfo, i)
    if not ok then return nil end
    return Plain(name), Plain(class), Plain(zone), Plain(online), Plain(rank)
end

-- The most guild ranks a guild has (Guild Master's 0 to 9).
Greeter.MAX_RANK = 9

-- A roster row's rank index as a whole number from 0 to MAX_RANK, or nil.
local function RosterRank(rank)
    if type(rank) ~= "number" or rank ~= math.floor(rank) or rank < 0 or rank > Greeter.MAX_RANK then return nil end
    return rank
end

-- The longest zone name taken from the roster (#486), in bytes: past every
-- zone's name. A longer one is treated as unreadable, not cut.
Greeter.MAX_ZONE_BYTES = 48

-- A roster row's zone as plain text a message may say, or nil: only for a
-- member the row says is online (an offline row's zone is where they last
-- were), with nothing the chat could read as an escape, and not too long.
local function RosterZone(zone, online)
    if online ~= true or type(zone) ~= "string" then return nil end
    zone = Util.StripChat(zone)
    if zone == "" or #zone > Greeter.MAX_ZONE_BYTES then return nil end
    return zone
end

-- The guild roster as the game gives it now: [full name] = class or true,
-- [full name] = zone for the online members whose zone can be read, and
-- [full name] = rank index for the members whose rank can be read.
-- Out of a guild, or when the game won't say whether you're in one, nobody
-- (#400). Nil when the roster can't be read: the count isn't a readable
-- number, or no row could be read from a guild, which always lists you (#412).
local function ReadRoster()
    if Flag(IsInGuild) ~= true then return {}, {}, {} end
    -- A negative count reads no row, so it's caught below with an empty one.
    local count = Util.ReadGameValues(GetNumGuildMembers)
    if type(count) ~= "number" or count ~= count or count == math.huge then return nil end
    local roster, places, levels, found = {}, {}, {}, false
    for i = 1, math.min(Greeter.MAX_ROSTER_ROWS, count) do
        local rawName, class, zone, online, rank = RosterRow(i)
        local name = Util.FullName(rawName)
        if name then
            roster[name] = type(class) == "string" and class ~= "" and class:lower() or true
            places[name] = RosterZone(zone, online)
            levels[name] = RosterRank(rank)
            found = true
        end
    end
    if not found then return nil end
    return roster, places, levels
end

function Greeter.OnRosterUpdate()
    ns.Diag.Count("rosterUpdates")
    local roster, places, levels = ReadRoster()
    if not roster then
        -- Keep the guildmates already known until a readable update (#412),
        -- but not where they are or their ranks: those can't be told now
        -- (#486, #496).
        zones, ranks = {}, {}
        ns.Diag.Count("rosterUnreadable")
        unreadableRun = unreadableRun + 1
        if unreadableRun == 1 then
            ns.Diag.Log("guild", "roster update couldn't be read; keeping the %s members known", Greeter.MemberCount())
        end
        return
    end
    if unreadableRun > 1 then
        ns.Diag.Log("guild", "%d more unreadable roster updates in that run", unreadableRun - 1)
    end
    unreadableRun = 0
    members, zones, ranks = roster, places, levels

    -- Logged only when the count changes: updates come in bursts (#268).
    local count = Greeter.MemberCount()
    if count ~= loggedMembers then
        loggedMembers = count
        ns.Diag.Log("guild", "roster update: %s members known", count)
    end

    ExpirePending()
    for name in pairs(pendingOnline) do
        if members[name] then
            RemovePending(name)
            Greet(name)
        end
    end
end

-- Battlegrounds put you in an instance group, but Forever may not use the
-- instance category for them, so the zone type is checked too.
-- An instance group the game won't confirm or deny counts as one: quiet.
function Greeter.InBattleground()
    if InInstanceGroup() ~= false then return true end
    return select(2, IsInInstance()) == "pvp"
end

-- Joining someone else's group. There is no "you joined" system message for
-- the joiner, so watch the group appear: not grouped -> grouped, with someone
-- else leading (when I lead, I invited them, and the party welcome covers it).
-- No hello in battlegrounds.
local wasInGroup = false -- nil: the last answer couldn't be read (#400)
local helloedLeaders = {}
local groupChanges = 0 -- bumped on every join and leave, so a stale hello timer can tell

-- Party to raid conversion: the game may announce everyone already in the
-- party as joining the raid. Remember who was in the party just before.
Greeter.CONVERT_WINDOW = 10 -- seconds after a conversion that those names are ignored
local wasInRaid = false
local partyMembers = {}
local convertedMembers, convertedAt = {}, nil

local function PartyNames()
    local names = {}
    for _, unit in ipairs(PARTY_UNITS) do
        local name = Util.UnitFullName(unit)
        if name then names[name] = true end
    end
    return names
end

local lastRaidWelcomeAt -- when the last raid welcome was sent; see RAID_MIN_INTERVAL

local function TrackConversion(inGroup, wasGrouped)
    local inRaid = Flag(IsInRaid)
    -- A party hidden by an answer that couldn't be read may have become
    -- this raid: its members as last seen aren't welcomed again (#400).
    if inRaid and not wasInRaid and inGroup and wasGrouped ~= false then
        convertedMembers, convertedAt = partyMembers, GetTime()
        ns.Diag.Log("partyJoin", "party became a raid; not welcoming its members again")
    end
    wasInRaid = inRaid
    -- Unreadable: the party as last seen stays, so its members still
    -- aren't welcomed again if it turns out to have become a raid (#400).
    if inRaid ~= nil then partyMembers = (inGroup and not inRaid) and PartyNames() or {} end
    -- A new raid needn't wait out the last one's interval.
    if not inGroup then lastRaidWelcomeAt = nil end
end

function Greeter.OnEnteringWorld()
    wasInGroup = Flag(IsInGroup)
    wasInRaid = Flag(IsInRaid)
    -- Party slots are empty out of a group; in a raid the game won't
    -- confirm, they're kept, so nobody in them is welcomed again (#400).
    partyMembers = wasInRaid ~= true and PartyNames() or {}
end

local function HelloOpts(delay, onDone)
    return {
        cooldown = 0,
        delay = delay,
        onDone = onDone,
        channel = Greeter.GroupChannel,
        vars = function() return {} end,
        isValid = function()
            local inGroup = Flag(IsInGroup)
            if inGroup == nil then return false, "can't tell if you're still in the group" end
            if not inGroup then return false, "you left the group" end
            if Greeter.InBattleground() then return false, "in a battleground" end
            return true
        end,
    }
end

-- Runs once the shorter of the two hello delays is over, when the leader is
-- more likely to be readable than on the roster update that showed the group.
-- waited: seconds since joining; the chosen type then waits out the rest.
local function SayHello(waited)
    local key = Greeter.GroupLeaderName()
    if not key then
        -- Without a leader this group can't be told from any other: a plain
        -- hello, and nothing remembered for "hello again".
        ns.Announcer.Schedule("partyHello", "unknown leader",
            HelloOpts(math.max(0, ns.db.partyHello.delay - waited)))
        return
    end
    -- A group is told apart by its leader. Rejoining a leader's group this
    -- session gets a "hello again" line instead (if that type is on).
    -- One repeat timer per leader covers both types, so a rapid leave and
    -- rejoin can't follow a hello with a hello again.
    local last = helloedLeaders[key]
    local msgType = "partyHello"
    if last and ns.db.partyHelloAgain.enabled then msgType = "partyHelloAgain" end
    local cooldown = ns.db[msgType].repeatCooldown
    if last and GetTime() - last < cooldown then
        ns.Diag.Log(msgType, "not sending for %s: rejoined within %ss", key, cooldown)
        return
    end
    local delay = math.max(0, ns.db[msgType].delay - waited)
    local now = GetTime()
    -- A hello that was dropped (you left, a battleground, AFK) was never
    -- said, so it mustn't make the next one a "hello again".
    local function onDone(sent)
        if not sent and helloedLeaders[key] == now then helloedLeaders[key] = last end
    end
    if ns.Announcer.Schedule(msgType, key, HelloOpts(delay, onDone)) then helloedLeaders[key] = now end
end

function Greeter.OnGroupRosterUpdate()
    local inGroup = Flag(IsInGroup)
    local wasGrouped = wasInGroup
    if inGroup ~= wasGrouped then groupChanges = groupChanges + 1 end
    wasInGroup = inGroup
    if inGroup == nil then
        ns.Diag.Log("partyHello", "can't tell whether you're in a group; no hello decided on it")
        return
    end
    -- A join is only seen between two answers that could be read (#400).
    local joined = inGroup and wasGrouped == false
    TrackConversion(inGroup, wasGrouped)
    if not joined then return end

    if Greeter.InBattleground() then
        ns.Diag.Log("partyHello", "joined a battleground group; no hello")
        return
    end
    local leader, secret = Util.Readable(UnitIsGroupLeader("player"))
    if secret then
        ns.Diag.Log("partyHello", "joined a group but can't tell who leads it; no hello")
        return
    end
    if leader then
        ns.Diag.Log("partyHello", "formed a group I lead (someone accepted my invite); no hello")
        return
    end
    if not ns.Announcer.IsActive() then
        ns.Diag.Log("partyHello", "joined a group; no hello: %s", ns.Announcer.ActiveState())
        return
    end
    -- Hello or hello again is decided after a delay (see SayHello).
    local change = groupChanges
    local wait = math.min(ns.db.partyHello.delay, ns.db.partyHelloAgain.delay)
    C_Timer.After(wait, ns.Diag.Wrap(function()
        if change ~= groupChanges then
            ns.Diag.Log("partyHello", "no hello: you left or changed group before the delay ran out")
            return
        end
        SayHello(wait)
    end))
end

-- Full name of whoever leads my group, or nil if no slot can be read.
function Greeter.GroupLeaderName()
    for _, unit in ipairs(GroupUnits() or {}) do
        local leads = Util.Readable(UnitIsGroupLeader(unit))
        if leads then
            local name = Util.UnitFullName(unit)
            if name then return name end
        end
    end
end

-- Joins that arrive close together share one welcome ("Welcome, A, B and
-- C!") instead of a line each. The welcome goes out this long after the
-- first joiner (or after the Party Join delay, if that is longer), and
-- everyone who joins before it is sent is added to it. {name} and {fullname}
-- then list all of them, so every template still reads.
-- A party fills with a few quick invites: 3s is one second more than the
-- default 2s delay. A forming raid takes invites in longer waves.
Greeter.PARTY_MERGE_WINDOW = 3
Greeter.RAID_MERGE_WINDOW = 5
-- A raid forms over minutes, with joins further apart than any merge window,
-- so raid welcomes also go out at most this often. Joiners in between wait
-- and share the next line.
Greeter.RAID_MIN_INTERVAL = 30
-- Names listed in one line before the rest become "and N others", so a long
-- list can't push the end of the line past the chat length limit.
Greeter.MAX_LISTED = 5

local joinBatch -- { names = {}, createdAt = t, expiresAt = t } for the merged welcome waiting to go out

-- A batch normally ends when its welcome is sent or dropped. One still here
-- after its delay plus the queue's longest wait has lost its message (an
-- error, say) and must not hold up new welcomes.
local function BatchExpired(batch)
    return GetTime() > batch.expiresAt
end

-- "A, B, C, D, E and 7 others" past MAX_LISTED names (one extra is listed).
local function ListNames(names)
    if #names <= Greeter.MAX_LISTED + 1 then return Util.JoinList(names) end
    local shown = {}
    for i = 1, Greeter.MAX_LISTED do shown[i] = names[i] end
    shown[#shown + 1] = (#names - Greeter.MAX_LISTED) .. " others"
    return Util.JoinList(shown)
end

-- "X has joined the raid group." lines: when a party becomes a raid, the game
-- may print one for everyone already in the party.
local raidJoinPattern
local function IsRaidJoinLine(msg)
    raidJoinPattern = raidJoinPattern or Util.FormatToPattern(ERR_RAID_MEMBER_ADDED_S) or false
    return raidJoinPattern and msg:match(raidJoinPattern) ~= nil
end

-- Don't welcome someone who already left, or whom you've ignored since they
-- joined. If we can't tell who's in the group (names restricted in combat),
-- keep the welcome.
local function StillInGroup(name)
    return Greeter.IsInMyGroup(name) ~= false and not ns.Ignore.Has(name)
end

local function WelcomeJoin(name, raidLine)
    if Ignored("partyJoin", name) then return end
    local cfg = ns.db.partyJoin
    -- The roster update for the conversion can come before or after these
    -- lines, so check both the party as it is now and as it was just before.
    local converted = convertedAt and GetTime() - convertedAt <= Greeter.CONVERT_WINDOW and convertedMembers[name]
    if raidLine and (partyMembers[name] or converted) then
        ns.Diag.Log("partyJoin", "not welcoming %s: was already in the party before it became a raid", name)
        return
    end
    -- Every addon user in a raid sees the same join lines. Only the leader,
    -- who sent the invites, welcomes, so each line goes out once. A group
    -- the game won't say is a party counts as a raid here (#400).
    local inRaid = raidLine or Flag(IsInRaid) ~= false
    if inRaid and not Util.Readable(UnitIsGroupLeader("player")) then
        ns.Diag.Log("partyJoin", "not welcoming %s: in a raid only the leader welcomes", name)
        return
    end
    local batch = joinBatch
    if batch and BatchExpired(batch) then
        ns.Diag.Log("partyJoin", "a welcome waiting since %ss ago never finished; starting a new one",
            GetTime() - batch.createdAt)
        joinBatch, batch = nil, nil
    end
    if batch then
        for _, n in ipairs(batch.names) do
            if n == name then return end
        end
        -- The same per-player repeat cooldown as a welcome of their own. It is
        -- claimed now, so if the line is dropped they aren't welcomed until it
        -- runs out, as with the first name's claim in Announcer.Schedule.
        if not ns.Cooldowns.TryClaim("partyJoin:" .. name, cfg.repeatCooldown, GetTime()) then
            ns.Diag.Log("partyJoin", "not sending for %s: repeat cooldown (%ss) still running",
                name, cfg.repeatCooldown)
            return
        end
        batch.names[#batch.names + 1] = name
        ns.Diag.Log("partyJoin", "added %s to the welcome already waiting", name)
        return
    end

    local now = GetTime()
    local delay = math.max(cfg.delay, inRaid and Greeter.RAID_MERGE_WINDOW or Greeter.PARTY_MERGE_WINDOW)
    if inRaid and lastRaidWelcomeAt then
        delay = math.max(delay, lastRaidWelcomeAt + Greeter.RAID_MIN_INTERVAL - now)
    end
    batch = { names = { name }, createdAt = now, expiresAt = now + delay + ns.ChatQueue.MAX_AGE }
    joinBatch = batch
    local function Present()
        local present = {}
        for _, n in ipairs(batch.names) do
            if StillInGroup(n) then present[#present + 1] = n end
        end
        return present
    end
    local scheduled = ns.Announcer.Schedule("partyJoin", name, {
        delay = delay,
        channel = Greeter.GroupChannel,
        vars = function()
            local first, full = {}, {}
            for i, n in ipairs(Present()) do
                first[i], full[i] = Util.FirstName(n), Util.DisplayName(n)
            end
            return { name = ListNames(first), fullname = ListNames(full) }
        end,
        isValid = function()
            if Greeter.InBattleground() then return false, "in a battleground" end
            if #Present() == 0 then
                local verb = #batch.names > 1 and " are" or " is"
                return false, Util.JoinList(batch.names) .. verb .. " no longer in your group"
            end
            return true
        end,
        onDone = function(sent)
            if joinBatch == batch then joinBatch = nil end
            if sent and inRaid then lastRaidWelcomeAt = GetTime() end
        end,
    })
    if not scheduled then joinBatch = nil end
end

function Greeter.OnSystemMessage(msg)
    ns.Diag.Count("systemMessages")
    local kind, name = ns.Parser.Parse(msg)
    if kind then ns.Diag.Count("systemMatched") end
    ns.Diag.Log("system", "%s -> %s %s", msg, kind or "not recognised", name or "")

    if not ns.Announcer.IsActive() then
        if kind then ns.Diag.Log(kind, "ignored: %s", ns.Announcer.ActiveState()) end
        return
    end
    if not kind then return end
    if kind == "whisperFailed" then
        ns.BuffTracker.OnWhisperFailed(name)
        return
    end
    if IsMe(name) then return end

    if kind == "guildOnline" then
        if Flag(IsInGuild) ~= true then
            ns.Diag.Log("guildLogin", "ignored %s: you are not in a guild", name)
            return
        end
        ns.GuildHellos.OnLogin(name)
        if members[name] then
            Greet(name)
            -- A fresh roster by the time the hello goes out, for their zone (#486).
            Greeter.RequestRoster()
        else
            ns.Diag.Log("guildLogin", "%s not in cached roster yet; asking the game for a fresh roster", name)
            AddPending(name, GetTime())
            Greeter.RequestRoster()
        end
    elseif kind == "guildJoin" then
        members[name] = members[name] or true
        if Ignored("guildJoin", name) then return end
        local opts = {
            channel = GuildChannel, isValid = NotIgnored(name),
            vars = function() return ns.Config.NameVars("guildJoin", name) end,
            context = function() return GuildContext(name) end,
        }
        -- The guild caps its welcomes (#496): the copies announce and count
        -- as for guild hellos, a random while apart, and at most that many welcome.
        if ns.GuildLead.Caps().welcomes then
            ns.GuildHellos.OnLogin(name, "guildJoin")
            opts.delay = ns.db.guildJoin.delay + ns.GuildHellos.Stagger()
            opts.taken = function() return ns.GuildHellos.Announced(name) end
            opts.hold = function(go, line, drop) ns.GuildHellos.Hold(name, line, go, drop, "guildJoin") end
        end
        if ns.Announcer.Schedule("guildJoin", name, opts) then
            RememberWelcomed(name)
            -- A roster with the new member in it, for their zone (#486).
            Greeter.RequestRoster()
        end
    elseif kind == "partyJoin" then
        -- Every joiner would be welcomed, by every addon user, in /bg.
        if Greeter.InBattleground() then
            ns.Diag.Log("partyJoin", "not welcoming %s: you're in a battleground", name)
            return
        end
        WelcomeJoin(name, IsRaidJoinLine(msg))
    end
end
