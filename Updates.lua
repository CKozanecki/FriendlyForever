-- Says when a newer version of the addon is out (#641). An addon can't reach
-- the internet, so it learns of one from other players' copies: the guild's
-- check-ins (GuildLead.lua keeps each guildmate's version), and a HELLO each
-- copy says to its party or raid (Comm.lua) after joining, after someone
-- joins, and every hour.
--
-- Everything heard is another player's word, so it is untrusted:
-- - a version counts only from your guild or group, by the route the game
--   vouches for: never from a whisper, and never from someone you ignore;
-- - it must be three plain numbers, within reach of yours (Parse,
--   Plausible): anything else is ignored;
-- - at least MIN_REPORTERS different players must be on that version or a
--   newer one, so one player alone never triggers it;
-- - the line is fixed text. Nothing of theirs is ever shown, and nothing
--   here casts, sends chat or changes a setting.
-- Two players working together, or one with two characters, can still make
-- it show when nothing is out: one line, at most once per login and hour,
-- that names only CurseForge, for at most REMEMBER after they were last heard.
--
-- It checks after login, after you join a group and every hour, and says the
-- line at most once per login or hour. The version is kept in the saved
-- settings (db.newerVersion), so the next login can say it with nobody
-- else on; it goes once you've updated, or REMEMBER after it was last heard.
local _, ns = ...
local Util = ns.Util

local Updates = {}
ns.Updates = Updates

Updates.LINE = "A newer Friendly Forever is out. You can update it on CurseForge."
Updates.MIN_REPORTERS = 2
Updates.MAX_REPORTERS = 50       -- group members' newer versions kept at once; the one heard longest ago goes first
Updates.MAX_MAJOR_AHEAD = 5      -- a first number further ahead of ours than this isn't believed
Updates.MAX_PART = 99            -- nor a second or third number above this
Updates.EVERY = 3600             -- seconds between checks, and between two of the line
Updates.LOGIN_WAIT = 15          -- seconds after login before the first check
Updates.REMEMBER = 14 * 86400    -- seconds a version is believed after it was last heard
Updates.CLOCK_SLACK = 86400      -- a time this far in the future is still read as now (two clocks)
-- A HELLO to the group waits a random time, so a raid's copies, all told of
-- the same new member, spread theirs out: a burst would trip the limit on
-- everyone's messages together (Comm.AllowIncoming), which guild hellos'
-- cap relies on. And at most one per HELLO_GAP, however many join.
Updates.HELLO_WAIT_MIN = 5
Updates.HELLO_WAIT_MAX = 30
Updates.HELLO_GAP = 120
Updates.JOIN_WAIT = 45           -- seconds after joining a group before checking: past their HELLOs

-- Overridable so tests can make the waits deterministic: () -> [0, 1).
Updates.random = math.random

-- Newer versions heard from your group this session:
-- [full name] = { version = { major, minor, patch }, seen = the clock then }.
local reports, reportCount = {}, 0
local saidAt -- GetTime() of the last line this session

------------------------------------------------------------------------
-- Versions
------------------------------------------------------------------------

-- "1.10.0" as { 1, 10, 0 }, or nil for anything but three plain numbers of
-- at most three digits each, without leading zeros.
local function Parse(text)
    if Util.IsSecret(text) or type(text) ~= "string" or #text > 11 then return nil end
    local parts = { text:match("^(%d+)%.(%d+)%.(%d+)$") }
    if #parts ~= 3 then return nil end
    for i, digits in ipairs(parts) do
        if #digits > 3 or digits:find("^0%d") then return nil end
        parts[i] = tonumber(digits)
    end
    return parts
end
Updates.Parse = Parse

-- -1, 0 or 1 as version a is older than, the same as or newer than b: by
-- number, so 1.10.0 is newer than 1.9.0.
local function Compare(a, b)
    for i = 1, 3 do
        if a[i] ~= b[i] then return a[i] < b[i] and -1 or 1 end
    end
    return 0
end
Updates.Compare = Compare

-- Another copy's version, parsed, when it is newer than ours and one we
-- could believe. Nil when it isn't, or when ours can't be read.
local function NewerThanOurs(text)
    local mine, theirs = Parse(ns.VERSION), Parse(text)
    if not mine or not theirs or Compare(theirs, mine) <= 0 then return nil end
    if theirs[1] - mine[1] > Updates.MAX_MAJOR_AHEAD then return nil end
    if theirs[2] > Updates.MAX_PART or theirs[3] > Updates.MAX_PART then return nil end
    return theirs
end

------------------------------------------------------------------------
-- What has been heard
------------------------------------------------------------------------

-- Whether a time on the clock GuildLead keeps is recent enough to count.
-- False while the clock can't be read (0).
local function Recent(seen, now)
    return type(seen) == "number" and seen - now <= Updates.CLOCK_SLACK and now - seen <= Updates.REMEMBER
end

-- A version heard from someone in your group (Comm.lua's HELLO). sender and
-- route are the server's. Only a newer one is kept; an older or unbelievable
-- one forgets what they said before.
function Updates.OnHello(sender, text, route)
    if route == "WHISPER" then return end
    local version = NewerThanOurs(text)
    if not version then
        if reports[sender] then
            reports[sender] = nil
            reportCount = reportCount - 1
        end
        return
    end
    if not reports[sender] then
        if reportCount >= Updates.MAX_REPORTERS then
            local oldest
            for name, report in pairs(reports) do
                if not oldest or report.seen < reports[oldest].seen then oldest = name end
            end
            reports[oldest] = nil
            reportCount = reportCount - 1
        end
        reportCount = reportCount + 1
    end
    reports[sender] = { version = version, seen = ns.GuildLead.Now() }
end

-- How many group members' newer versions are kept (at most MAX_REPORTERS).
function Updates.ReportCount()
    return reportCount
end

-- Every newer version heard, one per player: { version, seen }.
local function Heard(now)
    local byName = {}
    for name, mate in pairs(ns.GuildLead.Mates()) do
        if type(name) == "string" and type(mate) == "table" and Recent(mate.seen, now) then
            local version = NewerThanOurs(mate.version)
            if version then byName[name] = { version = version, seen = mate.seen } end
        end
    end
    -- Your group's: heard this session, so at least as new as the guild's.
    for name, report in pairs(reports) do
        if Recent(report.seen, now) then byName[name] = report end
    end
    local me, out = Util.UnitFullName("player"), {}
    for name, entry in pairs(byName) do
        if name ~= me and not ns.Ignore.Has(name) then out[#out + 1] = entry end
    end
    return out
end

-- The newest version at least MIN_REPORTERS players are on, or past, and
-- when that was last so: version, seen. Nil when there is none.
local function Vouched(now)
    local heard = Heard(now)
    if #heard < Updates.MIN_REPORTERS then return nil end
    table.sort(heard, function(a, b) return Compare(a.version, b.version) > 0 end)
    local version, times = heard[Updates.MIN_REPORTERS].version, {}
    for _, entry in ipairs(heard) do
        if Compare(entry.version, version) >= 0 then times[#times + 1] = entry.seen end
    end
    table.sort(times, function(a, b) return a > b end)
    return version, times[Updates.MIN_REPORTERS]
end

-- A checked copy of the saved version, { version, heard, said }, or nil when
-- there is none, it's damaged, or it's no longer newer than ours.
-- heard: the clock when enough players were last heard on it; said: the
-- clock when the line was last said, kept so a /reload doesn't repeat it.
local function Checked(saved)
    if type(saved) ~= "table" or not NewerThanOurs(saved.version) then return nil end
    local function Time(value)
        if type(value) == "number" and value == math.floor(value) and value >= 1
            and value <= ns.Versioned.MAX_VERSION then
            return value
        end
    end
    local heard = Time(saved.heard)
    if not heard then return nil end
    return { version = saved.version, heard = heard, said = Time(saved.said) }
end

-- For Config.ValidateSettings: a damaged or outdated entry goes.
function Updates.Validate(db)
    db.newerVersion = Checked(db.newerVersion)
end

-- Bring the saved version up to date with what has been heard, and return
-- it, or nil when no newer version is known. What was heard last wins, even
-- when it's the lower of the two, so a false version goes once those who said
-- it no longer count (they said another, or REMEMBER passed) and a true one
-- is heard.
function Updates.Remember()
    if type(ns.db) ~= "table" then return nil end
    local now = ns.GuildLead.Now()
    local saved = Checked(ns.db.newerVersion)
    if saved and now > 0 and not Recent(saved.heard, now) then saved = nil end
    local version, seen = Vouched(now)
    if version and (not saved or seen >= saved.heard) then
        saved = { version = table.concat(version, "."), heard = seen, said = saved and saved.said }
    end
    ns.db.newerVersion = saved
    return saved
end

------------------------------------------------------------------------
-- Saying so
------------------------------------------------------------------------

-- The setting, a damaged one read as its default.
function Updates.On()
    local value = ns.db.newVersionNotice
    if type(value) == "boolean" then return value end
    return ns.Config.DEFAULTS.newVersionNotice
end

local function Active()
    return type(ns.db) == "table" and ns.db.enabled == true and Updates.On()
end

-- Whether the line was said within the last EVERY: this session, or before
-- a /reload, by the clock saved with it (OnLogin clears that at a login).
local function SaidLately(saved)
    if saidAt then
        local now = GetTime()
        return now >= saidAt and now - saidAt < Updates.EVERY
    end
    local now = ns.GuildLead.Now()
    return saved.said ~= nil and now >= saved.said and now - saved.said < Updates.EVERY
end

-- Say the line if a newer version is known and it's time. True when said.
function Updates.Check()
    if not Active() then return false end
    local saved = Updates.Remember()
    if not saved or SaidLately(saved) then return false end
    saidAt = GetTime()
    local now = ns.GuildLead.Now()
    saved.said = now > 0 and now or nil
    ns.Print(Updates.LINE)
    return true
end

-- One line for /friendly status and the bug report: never the version.
function Updates.StatusLine()
    if not Updates.On() then return "newer version: not checked (switched off)" end
    return "newer version: " .. (Updates.Remember() and "yes, other players have one" or "none heard of")
end

------------------------------------------------------------------------
-- Telling your group your version
------------------------------------------------------------------------

local helloWaiting -- a HELLO waiting to go
local lastHello    -- GetTime() of our last one
local groupSize = 0 -- how many the group held when last read: 0 out of one

-- Tell your group this copy's version. Never inside an instance, or when the
-- game won't say: addons may not message other players there (#32). Comm
-- sends nothing while the addon is off or chat is locked down.
function Updates.SayHello()
    if not Active() or Util.ReadGameValues(IsInInstance) ~= false then return false end
    local route = ns.Greeter.GroupChannel()
    if not route then return false end
    lastHello = GetTime()
    return (ns.Comm.SayHello(route))
end

local function ScheduleHello()
    if helloWaiting then return end
    local wait = Updates.HELLO_WAIT_MIN
        + Updates.random() * (Updates.HELLO_WAIT_MAX - Updates.HELLO_WAIT_MIN)
    local now = GetTime()
    -- Later still when one went out lately: the random part stays, so
    -- copies that share a last HELLO don't send the next together.
    if lastHello and now >= lastHello then wait = wait + math.max(0, lastHello + Updates.HELLO_GAP - now) end
    local token = {}
    helloWaiting = token
    C_Timer.After(wait, ns.Diag.Wrap(function()
        if helloWaiting ~= token then return end
        helloWaiting = nil
        Updates.SayHello()
    end))
end

-- Someone joined, or you did: tell the group. You joining: check once their
-- copies have had time to say theirs. A group that can't be read changes
-- nothing; the hourly HELLO and check still come.
function Updates.OnGroupRosterUpdate()
    local size = ns.Greeter.GroupSize()
    if not size then return end
    local before = groupSize
    groupSize = size
    if size <= before then return end
    ScheduleHello()
    if before == 0 then C_Timer.After(Updates.JOIN_WAIT, ns.Diag.Wrap(Updates.Check)) end
end

-- At login or after a /reload (Core.lua): the group as it is, the first
-- check soon, then a HELLO and a check every hour. A second call (a chaos
-- test's) replaces the first's timers.
local run
function Updates.OnLogin(isReload)
    local saved = type(ns.db) == "table" and ns.db.newerVersion
    if not isReload and type(saved) == "table" then saved.said = nil end
    local mine = {}
    run = mine
    saidAt, helloWaiting, groupSize = nil, nil, 0
    Updates.OnGroupRosterUpdate()
    local function Tick(first)
        if run ~= mine then return end
        C_Timer.After(Updates.EVERY, ns.Diag.Wrap(Tick))
        if not first then ScheduleHello() end -- after a random wait too: groups form for many at once
        Updates.Check()
    end
    C_Timer.After(Updates.LOGIN_WAIT, ns.Diag.Wrap(function() Tick(true) end))
end
