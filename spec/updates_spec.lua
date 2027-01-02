-- Spec: #641
-- Saying when a newer version of the addon is out, learned from other
-- players' copies: the guild's check-ins and a HELLO to the group.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local HOUR, DAY = 3600, 86400
local LINE = "A newer Friendly Forever is out. You can update it on CurseForge."

-- Our version, as the TOC has it, and one whole minor version on or back.
local TOC = wow.parseToc().Version
local MAJOR, MINOR = TOC:match("^(%d+)%.(%d+)%.(%d+)$")
MAJOR, MINOR = tonumber(MAJOR), tonumber(MINOR)
local function ver(major, minor, patch) return string.format("%d.%d.%d", major, minor, patch) end
local NEWER = ver(MAJOR, MINOR + 1, 0)
local NEWEST = ver(MAJOR, MINOR + 2, 0)
local OLDER = ver(MAJOR - 1, 99, 99)

-- How often the line was printed, and that it was the line and only it.
local function said()
    local n = 0
    for _, text in ipairs(wow.printed) do
        if text:find("newer", 1, true) then
            -- The addon's own title, the line, and not a character more.
            local plain = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
            assert.are.equal("Friendly Forever: " .. LINE, plain)
            n = n + 1
        end
    end
    return n
end

local function count(ns, key) return ns.Diag.Counters()[key] or 0 end

local function noErrors(ns)
    assert.are.same({}, wow.errors)
    assert.are.equal(0, count(ns, "luaErrors"))
end

local function hello(sender, version, route, as)
    wow.fire("CHAT_MSG_ADDON", "FriendlyFvr", table.concat({ "1", "HELLO", as or sender, version, "0" }, ";"),
        route or "PARTY", sender, "", 0, 0, "", 0)
end

local function checkIn(sender, version)
    wow.fire("CHAT_MSG_ADDON", "FriendlyFvr", table.concat({ "1", "GCHECK", sender, version, "0", "0", "0" }, ";"),
        "GUILD", sender, "", 0, 0, "", 0)
end

local PARTY = { "Ann-Vale", "Bo-Lake", "Cy-Moor" }

-- Logged in, in a party of four (or opts.group = false: alone), before the first check.
local function boot(opts)
    opts = opts or {}
    return wow.boot({ db = opts.db, noGrace = true, updates = true, before = function(state)
        if opts.group ~= false then wow.setGroup("party", PARTY) end
        state.guildRoster = { "Ann-Vale", "Bo-Lake", "Cy-Moor", "Me" }
        if opts.before then opts.before(state) end
    end })
end

-- What the saved file holds, as the game writes it at logout and reads it back.
local function logout()
    wow.fire("PLAYER_LOGOUT")
    return _G.FriendlyForeverDB
end

describe("A newer version is out (#641)", function()
    describe("the line (black)", function()
        it("shows at login with two players on a newer version, then at most once an hour", function()
            local ns = boot()
            hello("Ann-Vale", NEWER)
            hello("Bo-Lake", NEWER)
            assert.are.equal(0, said(), "not on hearing it, only at a check")
            wow.advance(ns.Updates.LOGIN_WAIT)
            assert.are.equal(1, said())
            wow.advance(HOUR - 1)
            assert.are.equal(1, said(), "under an hour later")
            wow.advance(1)
            assert.are.equal(2, said(), "an hour later")
            wow.advance(3 * HOUR)
            assert.are.equal(5, said(), "once each hour after that")
            noErrors(ns)
        end)

        it("never shows with the same or an older version", function()
            local ns = boot()
            for _, version in ipairs({ TOC, OLDER, "?" }) do
                for _, name in ipairs(PARTY) do hello(name, version); checkIn(name, version) end
                wow.advance(HOUR)
            end
            wow.advance(2 * HOUR)
            assert.are.equal(0, said())
            noErrors(ns)
        end)

        it("counts the versions guildmates' copies check in with", function()
            local ns = boot({ group = false })
            wow.fire("GUILD_ROSTER_UPDATE")
            checkIn("Ann-Vale", NEWER)
            checkIn("Bo-Lake", NEWEST)
            wow.advance(ns.Updates.LOGIN_WAIT)
            assert.are.equal(1, said())
        end)

        it("counts a guildmate and a group member together, and one player heard both ways once", function()
            local ns = boot()
            wow.fire("GUILD_ROSTER_UPDATE")
            checkIn("Ann-Vale", NEWER)
            hello("Ann-Vale", NEWER)
            wow.advance(ns.Updates.LOGIN_WAIT)
            assert.are.equal(0, said(), "one player, heard by both routes")
            hello("Cy-Moor", NEWER)
            wow.advance(HOUR)
            assert.are.equal(1, said())
        end)

        it("checks after you join a group, unless it was said within the hour", function()
            local ns = boot({ group = false })
            wow.advance(ns.Updates.LOGIN_WAIT + 60)
            wow.setGroup("party", PARTY)
            wow.fire("GROUP_ROSTER_UPDATE")
            hello("Ann-Vale", NEWER)
            hello("Bo-Lake", NEWER)
            wow.advance(ns.Updates.JOIN_WAIT - 1)
            assert.are.equal(0, said())
            wow.advance(1)
            assert.are.equal(1, said())
            wow.setGroup(nil, {})
            wow.fire("GROUP_ROSTER_UPDATE")
            wow.setGroup("party", PARTY)
            wow.fire("GROUP_ROSTER_UPDATE")
            wow.advance(ns.Updates.JOIN_WAIT)
            assert.are.equal(1, said(), "the next group within the hour")
        end)

        it("isn't said again by a /reload within the hour, but is by a login", function()
            local ns = boot()
            hello("Ann-Vale", NEWER)
            hello("Bo-Lake", NEWER)
            wow.advance(ns.Updates.LOGIN_WAIT)
            assert.are.equal(1, said())
            wow.fire("PLAYER_ENTERING_WORLD", false, true)
            wow.advance(ns.Updates.LOGIN_WAIT)
            assert.are.equal(1, said(), "a /reload")
            wow.fire("PLAYER_ENTERING_WORLD", true, false)
            wow.advance(ns.Updates.LOGIN_WAIT)
            assert.are.equal(2, said(), "a login")
        end)
    end)

    describe("remembering it (black)", function()
        -- Two copies heard, the session ends, and the next login is alone.
        local function nextLogin(change)
            boot()
            hello("Ann-Vale", NEWER)
            hello("Bo-Lake", NEWER)
            local db = logout()
            if change then change(db) end
            local ns = boot({ db = db, group = false, before = function(state)
                state.inGuild = false
                state.clock = state.clock + (db.testLater or HOUR)
            end })
            wow.advance(ns.Updates.LOGIN_WAIT)
            return ns
        end

        it("a newer version heard earlier is said at the next login with nobody online", function()
            local ns = nextLogin()
            assert.are.equal(1, said())
            noErrors(ns)
        end)

        it("isn't said after updating to it", function()
            local read = wow.parseToc
            boot()
            hello("Ann-Vale", NEWER)
            hello("Bo-Lake", NEWER)
            local db = logout()
            assert.are.equal(NEWER, db.newerVersion.version)
            local ns = boot({ db = db, group = false, before = function()
                wow.parseToc = function()
                    local meta, files = read()
                    meta.Version = NEWER
                    return meta, files
                end
            end })
            wow.parseToc = read
            assert.are.equal(NEWER, ns.VERSION, "the spec's update took")
            assert.is_nil(ns.db.newerVersion)
            wow.advance(3 * HOUR)
            assert.are.equal(0, said())
        end)

        it("is forgotten two weeks after it was last heard", function()
            nextLogin(function(db) db.testLater = 13 * DAY end)
            assert.are.equal(1, said(), "13 days on")
            local ns = nextLogin(function(db) db.testLater = 15 * DAY end)
            assert.are.equal(0, said(), "15 days on")
            assert.is_nil(ns.db.newerVersion)
        end)

        it("a guildmate's saved version is forgotten two weeks after they were last seen too", function()
            for days, lines in pairs({ [1] = 1, [13] = 1, [15] = 0 }) do
                boot({ group = false })
                wow.fire("GUILD_ROSTER_UPDATE")
                checkIn("Ann-Vale", NEWER)
                checkIn("Bo-Lake", NEWER)
                local db = logout()
                db.newerVersion = nil -- only the guild's memory is left
                local ns = boot({ db = db, group = false, before = function(state)
                    state.clock = state.clock + days * DAY
                end })
                wow.fire("GUILD_ROSTER_UPDATE")
                assert.is_truthy(ns.GuildLead.Mates()["Ann-Vale"], "still in the guild's memory")
                wow.advance(ns.Updates.LOGIN_WAIT)
                assert.are.equal(lines, said(), days .. " days on")
                noErrors(ns)
            end
        end)

        it("counts as heard when the second player was last heard, so one alone can't keep it alive", function()
            boot()
            hello("Ann-Vale", NEWER)
            local annsTime = _G.time()
            wow.state.clock = wow.state.clock + 13 * DAY
            hello("Bo-Lake", NEWER)
            assert.are.equal(annsTime, logout().newerVersion.heard)
        end)

        it("one player's version is never kept", function()
            boot()
            hello("Ann-Vale", NEWER)
            assert.is_nil(logout().newerVersion)
        end)

        it("keeps the version two players vouch for, not one player's higher claim", function()
            boot()
            hello("Ann-Vale", ver(MAJOR, 99, 99))
            hello("Bo-Lake", NEWER)
            assert.are.equal(NEWER, logout().newerVersion.version)
        end)

        it("what was heard last replaces a higher one kept before", function()
            local ns = boot()
            ns.db.newerVersion = { version = ver(MAJOR, 99, 99), heard = _G.time() - DAY }
            hello("Ann-Vale", NEWER)
            hello("Bo-Lake", NEWER)
            assert.are.equal(NEWER, logout().newerVersion.version)
        end)
    end)

    describe("untrusted versions (red)", function()
        it("one player alone never triggers it, however often or whatever they claim", function()
            local ns = boot()
            wow.fire("GUILD_ROSTER_UPDATE")
            for i = 1, 30 do
                hello("Ann-Vale", ver(MAJOR, MINOR + i, 0))
                checkIn("Ann-Vale", NEWER)
                hello("Bo-Lake", NEWER, "PARTY", "Cy-Moor") -- about someone else: spoofed
                hello("Bo-Lake", NEWER, "WHISPER")           -- a whisper vouches for no group
                wow.advance(HOUR / 4)
            end
            assert.are.equal(0, said())
            assert.is_nil(ns.db.newerVersion)
            noErrors(ns)
        end)

        it("a malformed, secret or absurd version never triggers it", function()
            local ns = boot()
            wow.fire("GUILD_ROSTER_UPDATE")
            local bad = { "", "9", "9.9", "9.9.9.9", "v9.9.9", "9.9.9-beta", "-1.9.9", "9.9.x", "0" .. NEWER,
                ver(MAJOR, MINOR + 1, 0) .. " ", ver(MAJOR + 6, 0, 0), ver(MAJOR, 100, 0), ver(MAJOR, MINOR + 1, 100),
                "99999999999.0.0", "1e9.0.0", "|cffff0000x|r", wow.secret(NEWER), 9, true, {} }
            for _, version in ipairs(bad) do
                for _, name in ipairs(PARTY) do
                    if type(version) == "string" then hello(name, version); checkIn(name, version) end
                    -- Past Comm's own checks, straight to the module.
                    ns.Updates.OnHello(name, version, "PARTY")
                end
                assert.are.equal(0, ns.Updates.ReportCount(), tostring(version))
                wow.advance(HOUR)
            end
            -- The whole message a secret.
            wow.fire("CHAT_MSG_ADDON", "FriendlyFvr", wow.secret("1;HELLO;Ann-Vale;" .. NEWER .. ";0"), "PARTY",
                "Ann-Vale")
            wow.advance(HOUR)
            assert.are.equal(0, said())
            noErrors(ns)
        end)

        -- A real secret string says "string" to type(): only issecretvalue
        -- tells, and measuring or matching it raises. Here one plain string
        -- plays it, so keeping it at all shows it was read.
        it("a version the game marks secret is never read", function()
            local ns = boot()
            local real = _G.issecretvalue
            _G.issecretvalue = function(v) return v == NEWEST or real(v) end
            ns.Updates.OnHello("Ann-Vale", NEWEST, "PARTY")
            ns.Updates.OnHello("Bo-Lake", NEWEST, "PARTY")
            assert.are.equal(0, ns.Updates.ReportCount())
        end)

        it("a damaged saved version is dropped as it loads, and a good one kept (white)", function()
            local now = 1793000000 -- the simulated clock as it starts
            for what, saved in pairs({
                ["not a table"] = "x", ["no time"] = { version = NEWER }, ["half a second"] = { version = NEWER, heard = now + 0.5 },
                ["time as text"] = { version = NEWER, heard = tostring(now) }, ["time too big"] = { version = NEWER, heard = 1e13 },
                ["time zero"] = { version = NEWER, heard = 0 }, ["no version"] = { heard = now },
                ["version as a number"] = { version = 9.9, heard = now }, ["our version"] = { version = TOC, heard = now },
                ["absurd version"] = { version = ver(MAJOR + 6, 0, 0), heard = now },
            }) do
                local ns = boot({ db = { newerVersion = saved }, group = false })
                assert.is_nil(ns.db.newerVersion, what)
                wow.advance(HOUR + 60)
                assert.are.equal(0, said(), what)
                noErrors(ns)
            end
            local ns = boot({ db = { newerVersion = { version = NEWER, heard = now, said = "x", junk = 1 } } })
            assert.are.same({ version = NEWER, heard = now }, ns.db.newerVersion)
        end)

        it("a saved version heard far in the future isn't believed for ever", function()
            local ns = boot({ db = { newerVersion = { version = NEWER, heard = 1793000000 + 30 * DAY } }, group = false })
            wow.advance(HOUR + 60)
            assert.are.equal(0, said())
            noErrors(ns)
        end)

        it("a guild memory damaged while you play raises no error", function()
            local ns = boot({ group = false })
            wow.fire("GUILD_ROSTER_UPDATE")
            checkIn("Ann-Vale", NEWER)
            local mates = ns.GuildLead.Memory().mates -- the live one
            for _, key in ipairs({ 5, true }) do mates[key] = { version = NEWER, seen = _G.time() } end
            wow.advance(ns.Updates.LOGIN_WAIT)
            ns.Updates.StatusLine()
            logout()
            assert.are.equal(0, said(), "a damaged entry is nobody")
            noErrors(ns)
        end)

        it("players on your ignore list don't count", function()
            local ns = boot()
            ns.Ignore.Add("Ann Vale")
            hello("Ann-Vale", NEWER)
            hello("Bo-Lake", NEWER)
            wow.advance(ns.Updates.LOGIN_WAIT)
            assert.are.equal(0, said())
        end)

        it("someone who goes back to your version no longer counts", function()
            local ns = boot()
            hello("Ann-Vale", NEWER)
            hello("Bo-Lake", NEWER)
            hello("Bo-Lake", TOC)
            assert.are.equal(1, ns.Updates.ReportCount())
            wow.advance(ns.Updates.LOGIN_WAIT)
            assert.are.equal(0, said())
        end)

        it("a flood stays bounded, says the line at most once an hour and prints nothing of theirs", function()
            local ns = boot()
            local function name(i)
                return "Zz" .. string.char(97 + i % 26) .. string.char(97 + math.floor(i / 26) % 26) .. "-Flood"
            end
            for i = 1, 600 do
                hello(name(i), ver(MAJOR, MINOR + 1 + i % 20, i % 90), "RAID")
                if i % 20 == 0 then wow.advance(5) end
            end
            assert.are.equal(ns.Updates.MAX_REPORTERS, ns.Updates.ReportCount())
            wow.advance(3 * HOUR - 150)
            assert.are.equal(3, said())
            for _, text in ipairs(wow.printed) do assert.is_nil(text:find("Flood", 1, true)) end
            noErrors(ns)
        end)

        it("random storms of messages, groups, reloads and damage never error or say it too often", function()
            local total, reloads = 0, 0
            for seed = 1, 30 do
                random.seed(seed)
                local rng = random.random
                local pick = function(list) return list[rng(#list)] end
                local ns = boot()
                -- Every line, against the one before it.
                local lastSaid, realPrint = nil, ns.Print
                ns.Print = function(text, ...)
                    if text == LINE then
                        assert(not lastSaid or wow.now - lastSaid >= HOUR, "said again too soon, seed " .. seed)
                        lastSaid = wow.now
                    end
                    return realPrint(text, ...)
                end
                local junk = { false, 7, "x", {}, { version = "x" }, { version = NEWER }, { version = 5, heard = 1 },
                    { version = NEWER, heard = 0 / 0 }, { version = NEWER, heard = math.huge, said = "x" },
                    { version = NEWER, heard = 9e15, said = -1 }, { version = NEWER, heard = _G.time(), said = 9e11 } }
                local versions = { NEWER, NEWEST, TOC, OLDER, "?", "9.9", ver(MAJOR + 9, 0, 0), "" }
                -- Damage can lose when the line was last said, and a /reload then
                -- rightly says it again: none until it has been said since.
                local lostSaid = false
                for _ = 1, 80 do
                    local step = rng(8)
                    if step <= 2 then hello(pick(PARTY), pick(versions), pick({ "PARTY", "RAID", "WHISPER", "GUILD" }))
                    elseif step == 3 then checkIn(pick(PARTY), pick(versions))
                    elseif step == 4 then ns.db.newerVersion, lostSaid = pick(junk), true
                    elseif step == 5 then
                        wow.setGroup(pick({ "party", "raid" }), rng(2) == 1 and PARTY or { PARTY[1] })
                        wow.state.unitsRestricted = rng(4) == 1
                        wow.state.inGroupUnreadable = rng(4) == 1
                        wow.fire("GROUP_ROSTER_UPDATE")
                    elseif step == 6 then ns.db.newVersionNotice = pick({ true, true, "x", 3 })
                    elseif step == 7 then wow.fire("PLAYER_LOGOUT")
                    elseif not lostSaid then
                        if lastSaid and wow.now - lastSaid < HOUR then reloads = reloads + 1 end
                        wow.fire("PLAYER_LOGOUT")
                        wow.fire("PLAYER_ENTERING_WORLD", false, true)
                    end
                    local before, from = said(), wow.now
                    wow.advance(rng(1500))
                    assert.is_true(said() - before <= 1 + math.floor((wow.now - from) / HOUR), "seed " .. seed)
                    if said() > before then lostSaid = false end
                end
                assert.is_true(said() <= 1 + math.ceil((wow.now - 1000) / HOUR), "seed " .. seed)
                total = total + said()
                noErrors(ns)
            end
            assert.is_true(total > 30, "the storms reach the line: " .. total)
            assert.is_true(reloads > 10, "and /reloads within an hour of it: " .. reloads)
        end)
    end)

    describe("comparing versions (white)", function()
        it("compares as numbers, so 1.10.0 is newer than 1.9.0", function()
            local U = boot().Updates
            local order = { "0.9.9", "1.0.0", "1.2.9", "1.2.10", "1.9.0", "1.10.0", "1.10.1", "2.0.0", "10.0.0" }
            for i, a in ipairs(order) do
                for j, b in ipairs(order) do
                    assert.are.equal(i < j and -1 or i > j and 1 or 0, U.Compare(U.Parse(a), U.Parse(b)),
                        a .. " against " .. b)
                end
            end
        end)

        -- Written out, not taken from the TOC: only across 9 to 10 do the
        -- order of numbers and that of text differ (#658).
        it("says so across 1.9 and 1.10 by number, heard from the group or the guild", function()
            for _, case in ipairs({ { "1.9.1", "1.10.0", 1 }, { "1.9.9", "1.10.0", 1 }, { "1.10.0", "1.9.1", 0 },
                { "1.10.0", "1.9.9", 0 }, { "1.10.0", "1.10.0", 0 }, { "1.10.9", "1.10.10", 1 },
                { "1.10.10", "1.10.9", 0 } }) do
                for route, tell in pairs({ group = hello, guild = checkIn }) do
                    local ns = boot()
                    ns.VERSION = case[1]
                    wow.fire("GUILD_ROSTER_UPDATE") -- a check-in counts once the guild is known
                    tell("Ann-Vale", case[2])
                    tell("Bo-Lake", case[2])
                    wow.advance(ns.Updates.LOGIN_WAIT)
                    assert.are.equal(case[3], said(), case[1] .. " hearing " .. case[2] .. " from the " .. route)
                    noErrors(ns)
                end
            end
        end)

        it("an own version that can't be read says nothing", function()
            local ns = boot()
            ns.VERSION = "@project-version@"
            hello("Ann-Vale", NEWER)
            hello("Bo-Lake", NEWER)
            wow.advance(2 * HOUR)
            assert.are.equal(0, said())
            noErrors(ns)
        end)
    end)

    describe("the setting (black)", function()
        it("is on by default, and off it says and sends nothing", function()
            local ns = boot()
            assert.is_true(ns.db.newVersionNotice)
            ns.Options.FillGeneral()
            local box = ns.Options.widgets.general.newVersion
            assert.is_true(box:GetChecked())
            box:SetChecked(false)
            wow.run(box, "OnClick")
            assert.is_false(ns.db.newVersionNotice)
            hello("Ann-Vale", NEWER)
            hello("Bo-Lake", NEWER)
            wow.advance(3 * HOUR)
            assert.are.equal(0, said())
            assert.are.same({}, wow.addonSent)
            box:SetChecked(true)
            wow.run(box, "OnClick")
            wow.advance(HOUR)
            assert.are.equal(1, said(), "on again")
        end)

        it("a damaged value reads as on, and loads as on", function()
            local ns = boot({ db = { newVersionNotice = "no" } })
            assert.is_true(ns.db.newVersionNotice)
            ns.db.newVersionNotice = {}
            assert.is_true(ns.Updates.On())
            assert.is_false(boot({ db = { newVersionNotice = false } }).db.newVersionNotice)
        end)

        it("says and sends nothing while the addon is off", function()
            local ns = boot({ db = { enabled = false } })
            hello("Ann-Vale", NEWER)
            hello("Bo-Lake", NEWER)
            ns.db.newerVersion = { version = NEWER, heard = _G.time() }
            wow.advance(3 * HOUR)
            assert.are.equal(0, said())
            assert.are.same({}, wow.addonSent)
        end)

        it("/friendly status says whether one is known, never which", function()
            local ns = boot()
            assert.are.equal("newer version: none heard of", ns.Updates.StatusLine())
            hello("Ann-Vale", NEWER)
            hello("Bo-Lake", NEWER)
            assert.are.equal("newer version: yes, other players have one", ns.Updates.StatusLine())
            assert.is_truthy(ns.BugReport():find("newer version: yes", 1, true))
            ns.db.newVersionNotice = false
            assert.are.equal("newer version: not checked (switched off)", ns.Updates.StatusLine())
        end)
    end)

    describe("the HELLO to your group", function()
        local function hellos()
            local out = {}
            for _, m in ipairs(wow.addonSent) do
                if m.text:find(";HELLO;", 1, true) then out[#out + 1] = m end
            end
            return out
        end

        -- White: two copies, one newer than the other, learn of each other.
        it("says our version to the party after you join, and once more for a run of joins (white)", function()
            local ns = boot({ group = false })
            ns.Updates.random = function() return 0 end
            wow.advance(60)
            assert.are.equal(0, #hellos(), "alone")
            wow.setGroup("party", { PARTY[1] })
            wow.fire("GROUP_ROSTER_UPDATE")
            wow.advance(ns.Updates.HELLO_WAIT_MIN)
            assert.are.equal(1, #hellos())
            assert.are.equal("1;HELLO;Me;" .. TOC .. ";0", hellos()[1].text)
            assert.are.equal("PARTY", hellos()[1].channel)
            wow.fire("GROUP_ROSTER_UPDATE") -- nobody new
            wow.advance(ns.Updates.HELLO_GAP * 2)
            assert.are.equal(1, #hellos(), "an update with nobody new")
            for i = 2, 3 do
                wow.setGroup("party", { PARTY[1], PARTY[2], i == 3 and PARTY[3] or nil })
                wow.fire("GROUP_ROSTER_UPDATE")
                wow.advance(1)
            end
            wow.advance(ns.Updates.HELLO_GAP)
            assert.are.equal(2, #hellos(), "two joins close together")
        end)

        it("says it every hour, on the raid's route in a raid", function()
            local ns = boot({ before = function() wow.setGroup("raid", PARTY) end })
            wow.advance(60)
            assert.are.equal(1, #hellos())
            wow.advance(3 * HOUR)
            assert.are.equal(4, #hellos())
            for _, m in ipairs(hellos()) do assert.are.equal("RAID", m.channel) end
            noErrors(ns)
        end)

        it("keeps the gap between the hourly one and one for someone joining just before it", function()
            local ns = boot({ group = false })
            ns.Updates.random = function() return 0 end
            wow.advance(HOUR + ns.Updates.LOGIN_WAIT - 10) -- 10 s before the hourly one
            wow.setGroup("party", PARTY)
            wow.fire("GROUP_ROSTER_UPDATE")
            wow.advance(ns.Updates.HELLO_WAIT_MIN)
            assert.are.equal(1, #hellos())
            wow.advance(ns.Updates.HELLO_GAP - 1)
            assert.are.equal(1, #hellos(), "under the gap")
            wow.advance(ns.Updates.HELLO_WAIT_MIN + 11)
            assert.are.equal(2, #hellos(), "then the hourly one")
        end)

        it("each copy's version is one debug line, until it changes", function()
            local ns = boot({ db = { debug = true } })
            local function lines()
                local n = 0
                for _, line in ipairs(ns.db.diagLog) do
                    if line:find("Ann-Vale runs Friendly Forever", 1, true) then n = n + 1 end
                end
                return n
            end
            for _ = 1, 5 do hello("Ann-Vale", TOC) end
            assert.are.equal(1, lines())
            hello("Ann-Vale", NEWER)
            assert.are.equal(2, lines())
        end)

        it("sends none inside an instance, when the game won't say, in lockdown or unreadable groups (black)", function()
            for what, set in pairs({
                instance = function(s) s.inInstance = true end,
                unreadable = function(s) s.inInstanceSecret = true end,
                lockdown = function(s) s.lockdown = true end,
                group = function(s) s.inGroupUnreadable = true end,
                raid = function(s) s.inRaidUnreadable = true end,
            }) do
                local ns = boot({ before = set })
                wow.advance(2 * HOUR)
                wow.fire("GROUP_ROSTER_UPDATE")
                wow.advance(HOUR)
                assert.are.equal(0, #hellos(), what)
                noErrors(ns)
            end
        end)

        it("a full raid's answers to one new member never trip the limit guild hellos rely on", function()
            local ns = boot()
            local U = ns.Updates
            random.seed(641)
            local rng = random.random
            -- 39 copies each wait as ScheduleHello does; ours hears them all.
            local times = {}
            for i = 1, 39 do
                times[i] = U.HELLO_WAIT_MIN + rng(1000) / 1000 * (U.HELLO_WAIT_MAX - U.HELLO_WAIT_MIN)
            end
            table.sort(times)
            local at = 0
            for i, t in ipairs(times) do
                wow.advance(t - at)
                at = t
                hello("Zz" .. string.char(97 + i % 26) .. string.char(97 + math.floor(i / 26)) .. "-Raid", TOC, "RAID")
            end
            assert.are.equal(0, ns.Comm.CrowdDrops())
        end)

        it("two newer copies in your party are enough for the line, end to end", function()
            local function client(name)
                return wow.newClient({ name = name, surname = "Vale", updates = true, noGrace = true,
                    before = function()
                        local others = {}
                        for _, other in ipairs({ "Ann", "Bo", "Cy" }) do
                            if other ~= name then others[#others + 1] = other .. "-Vale" end
                        end
                        wow.setGroup("party", others)
                    end })
            end
            local a, b, c = client("Ann"), client("Bo"), client("Cy")
            a.ns.VERSION, b.ns.VERSION = NEWER, NEWER
            local net = wow.network({ a, b, c })
            wow.advanceAll(net, HOUR + 60, 5)
            for _, who in ipairs({ a, b, c }) do
                wow.use(who)
                assert.are.equal(who == c and 1 or 0, said(), who.full)
                noErrors(who.ns)
            end
        end)
    end)

    it("after an update that adds Updates.lua and a /reload (no restart), the addon stays inert and says so", function()
        local parse = wow.parseToc
        wow.parseToc = function()
            local meta, files = parse()
            for i = #files, 1, -1 do if files[i] == "Updates.lua" then table.remove(files, i) end end
            return meta, files
        end
        wow.reset()
        local ns = wow.load()
        wow.parseToc = parse
        wow.fire("ADDON_LOADED", wow.ADDON_NAME)
        assert.is_nil(ns.db)
        assert.is_truthy(table.concat(wow.printed, "\n"):find("Restart the game", 1, true))
        wow.fire("PLAYER_ENTERING_WORLD", true, false)
        assert.are.same({}, wow.errors)
    end)
end)
