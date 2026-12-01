-- Spec: #577
-- The guild leader controls' key for a guild (#496) never reads the realm:
-- live Forever answers GetRealmName() with "" (the owner, 1 Dec 2026), and
-- a key built with it found no guild at all. The key is the guild's name,
-- as GetGuildInfo("player") gives it, and settings saved under the old
-- "realm:Guild Name" key move to it at load, with nothing dropped.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local PREFIX = "FriendlyFvr"
local NAME = "Friends Forever"
local OLD = "Forever Realm:" .. NAME
local ME = "Me"
local GM, OFFICER, MEMBER, STRANGER = "Gina-Moss", "Otto-Bell", "Mia-Tern", "Sly-Fox"
local RANKS = { [GM] = 0, [OFFICER] = 1, [MEMBER] = 4 }
local ROSTER = { ME, GM, OFFICER, MEMBER }
local PEOPLE = {
    [GM] = { name = "Gina", surname = "Moss" }, [OFFICER] = { name = "Otto", surname = "Bell" },
    [MEMBER] = { name = "Mia", surname = "Tern" },
}

local function copy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do out[k] = copy(v) end
    return out
end

local function receive(text, sender)
    wow.fire("CHAT_MSG_ADDON", PREFIX, text, "GUILD", sender, "", 0, 0, "", 0)
end

local function caps(sender, version, items)
    return table.concat({ "1", "GCAPS", sender, tostring(version), "1", "1", items }, ";")
end

local function setRanks(state)
    state.guildRoster = ROSTER
    for name, rank in pairs(RANKS) do state.guildRanks[name] = rank end
end

-- This copy alone, a member of rank 4, with the realm as live answers it
-- unless opts.before says otherwise.
local function Solo(opts)
    opts = opts or {}
    local ns = wow.boot({ guildSync = true, db = opts.db, before = function(state)
        setRanks(state)
        state.realm = ""
        if opts.before then opts.before(state) end
    end })
    ns.GuildLead.random = function() return 0 end
    wow.fire("GUILD_ROSTER_UPDATE")
    return ns
end

local function Client(full)
    local p = PEOPLE[full]
    local c = wow.newClient({ name = p.name, surname = p.surname, guildSync = true, before = function(state)
        setRanks(state)
        state.realm = ""
    end })
    c.ns.GuildLead.random = function() return 0 end
    wow.fire("GUILD_ROSTER_UPDATE")
    return c
end

local function on(c, fn)
    wow.use(c)
    return fn(c.ns)
end

local function sent(pattern)
    local n = 0
    for _, m in ipairs(wow.addonSent) do
        if m.text:find(pattern, 1, true) then n = n + 1 end
    end
    return n
end

-- The /friendly status line about the guild leader controls.
local function statusLine()
    wow.printed = {}
    _G.SlashCmdList.FRIENDLYFOREVER("status")
    for _, line in ipairs(wow.printed) do
        if line:find("guild leader controls:", 1, true) then return line end
    end
end

-- A whole guild record, as 1.7.1 saved it under the old key.
local function Record(used)
    return {
        used = used, asked = true,
        mates = { [GM] = { version = "1.7.1", seen = 1700000000 }, [MEMBER] = { version = "1.7.0", seen = 1690000000 } },
        ranks = { version = 1700000001, items = { "1" } },
        caps = { version = 1700000002, items = { "g2", "h0" } },
        vetoes = { version = 1700000003, items = { "bld1", "c0badf00d" } },
    }
end

describe("The guild's key reads no realm (#577)", function()
    after_each(function() wow.reset() end)

    describe('with GetRealmName() answering "" (white)', function()
        it("the key is the guild's name, and a leader's caps and vetoes reach every copy and apply", function()
            local gm, officer, member = Client(GM), Client(OFFICER), Client(MEMBER)
            local net = wow.network({ gm, officer, member })
            assert.are.equal("", _G.GetRealmName())
            assert.are.equal(NAME, on(member, function(ns) return ns.GuildLead.Key() end))
            assert.is_true(on(gm, function(ns) return ns.GuildLead.Set("ranks", { "1" }) end))
            wow.advanceAll(net, 10, 0.5)
            assert.is_true(on(officer, function(ns) return ns.GuildLead.Set("caps", { "g2", "h0" }) end))
            assert.is_true(on(officer, function(ns) return ns.GuildLead.Set("vetoes", { "bld1" }) end))
            wow.advanceAll(net, 10, 0.5)
            for _, c in ipairs({ gm, officer, member }) do
                wow.use(c)
                assert.are.same({ greeters = 2, hellos = false }, c.ns.GuildLead.Caps(), c.full)
                assert.is_true(c.ns.GuildLead.IsVetoed("bld1"), c.full)
                assert.is_true(c.ns.GuildLead.IsLeader(OFFICER), c.full)
                assert.is_not_nil(_G.FriendlyForeverDB.guilds[NAME], c.full)
            end
            assert.are.same({}, wow.errors)
        end)

        it("copies check in, a leader's copy catches a newcomer up, and a line said is reported to it", function()
            local gm = Client(GM)
            assert.is_true(gm.ns.GuildLead.Set("caps", { "g3" }))
            local member = Client(MEMBER)
            local net = wow.network({ gm, member })
            wow.advanceAll(net, 30, 0.5)
            on(member, function(ns)
                assert.is_true(sent(";GCHECK;") >= 1, "the member's check-in")
                assert.are.same({ greeters = 3, hellos = true }, ns.GuildLead.Caps())
                assert.is_not_nil(ns.GuildLead.Mates()[GM])
                assert.is_true(ns.GuildLead.ReportLine("guildLogin", ns.DefaultMessages.guildLogin[1]))
            end)
            wow.advanceAll(net, 30, 0.5)
            on(gm, function(ns)
                local lines = ns.GuildLead.RecentLines()
                assert.are.equal(1, #lines)
                assert.are.equal(MEMBER, lines[1].sender)
                assert.are.equal("bld1", lines[1].token)
            end)
        end)

        it("/friendly status names the guild the controls found, or says why they found none", function()
            Solo()
            assert.are.equal("guild leader controls: on, for Friends Forever",
                statusLine():match("guild leader controls:.*$"))
            wow.state.guildName = nil
            assert.are.equal("guild leader controls: off, the game won't give your guild's name yet",
                statusLine():match("guild leader controls:.*$"))
            wow.state.guildName = "Pipe|cffff0000"
            assert.are.equal("guild leader controls: on, for Pipe||cffff0000",
                statusLine():match("guild leader controls:.*$"))
            wow.state.inGuild = false
            assert.are.equal("guild leader controls: off, not in a guild (or the game won't say)",
                statusLine():match("guild leader controls:.*$"))
        end)

    end)

    describe("a realm that can't be read changes nothing, and old keys move (black)", function()
        it("a secret, empty, missing or named realm gives the same key and the same settings", function()
            for label, setup in pairs({
                empty = function(s) s.realm = "" end,
                missing = function(s) s.realm = nil end,
                secret = function(s) s.secretRealm = true end,
                named = function(s) s.realm = "Forever Realm" end,
            }) do
                local ns = Solo({ before = setup, db = { enabled = true, guilds = { [NAME] = Record(5) } } })
                assert.are.equal(NAME, ns.GuildLead.Key(), label)
                assert.are.same({ greeters = 2, hellos = false }, ns.GuildLead.Caps(), label)
                assert.is_true(ns.GuildLead.IsLineVetoed("guildLogin", ns.DefaultMessages.guildLogin[1]), label)
                assert.are.same({}, wow.errors, label)
                wow.reset()
            end
        end)

        it("a realm that changes mid-session keeps the same guild's memory", function()
            local ns = Solo()
            local g = ns.GuildLead.Memory()
            for _, realm in ipairs({ "Forever Realm", "" }) do
                wow.state.realm = realm
                assert.are.equal(g, ns.GuildLead.Memory())
            end
            wow.state.secretRealm = true
            assert.are.equal(g, ns.GuildLead.Memory())
        end)

        it("a guild saved under realm:Guild Name keeps every setting after the move", function()
            local before = Record(5)
            local ns = Solo({ db = { enabled = true, guilds = { [OLD] = copy(before) } } })
            local guilds = _G.FriendlyForeverDB.guilds
            assert.is_nil(guilds[OLD])
            assert.are.same(before, guilds[NAME])
            assert.are.same({ greeters = 2, hellos = false }, ns.GuildLead.Caps())
            assert.is_true(ns.GuildLead.IsVetoed("c0badf00d"))
            assert.is_true(ns.GuildLead.IsLeader(OFFICER))
            assert.is_true(ns.GuildLead.RanksAsked())
            assert.are.same(before.mates, ns.GuildLead.Mates())
        end)

        it("the move is done once: loading the moved file again changes nothing", function()
            Solo({ db = { enabled = true, guilds = { [OLD] = Record(5), ["Old Realm:Night Watch"] = Record(4) } } })
            local first = copy(_G.FriendlyForeverDB.guilds)
            assert.are.same({ [NAME] = Record(5), ["Night Watch"] = Record(4) }, first)
            local again = copy(_G.FriendlyForeverDB)
            wow.reset()
            Solo({ db = again })
            assert.are.same(first, _G.FriendlyForeverDB.guilds)
        end)

        it("of two realms with the same guild name, the first by realm moves and the other stays as it was", function()
            local alpha, alphaRealm, beta = Record(1), Record(2), Record(3)
            alpha.caps.items = { "g4" }
            Solo({ db = { enabled = true, guilds = { ["Beta:" .. NAME] = copy(beta),
                ["Alpha Realm:" .. NAME] = copy(alphaRealm), ["Alpha:" .. NAME] = copy(alpha) } } })
            local guilds = _G.FriendlyForeverDB.guilds
            -- "Alpha" comes before "Alpha Realm", though "Alpha:..." sorts after "Alpha Realm:...".
            assert.are.same(alpha, guilds[NAME])
            assert.are.same(alphaRealm, guilds["Alpha Realm:" .. NAME])
            assert.are.same(beta, guilds["Beta:" .. NAME])
            assert.is_nil(guilds["Alpha:" .. NAME])
        end)

        it("a guild already kept under its name stays, and the old key stays beside it", function()
            local kept, old = Record(9), Record(3)
            kept.caps.items = { "w1" }
            Solo({ db = { enabled = true, guilds = { [NAME] = copy(kept), [OLD] = copy(old) } } })
            assert.are.same(kept, _G.FriendlyForeverDB.guilds[NAME])
            assert.are.same(old, _G.FriendlyForeverDB.guilds[OLD])
        end)

        it("only realm:Guild Name keys move; any other key stays as it was", function()
            local guilds = {
                ["A:B:C"] = Record(1), [":Lone"] = Record(2), ["Realm:"] = Record(3),
                ["Junk Realm:Night Watch"] = "not a table", ["Good Realm:Night Watch"] = Record(4),
                ["Old Realm"] = "damaged", ["Some Realm:Old Realm"] = Record(5),
            }
            Solo({ db = { enabled = true, guilds = guilds } })
            local saved = _G.FriendlyForeverDB.guilds
            assert.are.same(Record(1), saved["A:B:C"])
            assert.are.same(Record(2), saved[":Lone"])
            assert.are.same(Record(3), saved["Realm:"])
            assert.is_nil(saved["B:C"])
            assert.is_nil(saved["Lone"])
            -- A damaged entry is dropped, as before #577, and doesn't hold the name.
            assert.is_nil(saved["Junk Realm:Night Watch"])
            assert.are.same(Record(4), saved["Night Watch"])
            assert.is_nil(saved["Good Realm:Night Watch"])
            -- A damaged entry under the name doesn't hold it either.
            assert.are.same(Record(5), saved["Old Realm"])
            assert.is_nil(saved["Some Realm:Old Realm"])
        end)

        it("a moved guild's damaged sections start afresh, as any kept guild's do", function()
            local damaged = Record(5)
            damaged.caps = { version = "high", items = { "g2" } }
            damaged.vetoes.items = { "say this" }
            local ns = Solo({ db = { enabled = true, guilds = { [OLD] = damaged } } })
            local g = _G.FriendlyForeverDB.guilds[NAME]
            assert.are.same({ version = 0, items = {} }, g.caps)
            assert.are.same({ version = 0, items = {} }, g.vetoes)
            assert.are.same({ hellos = true }, ns.GuildLead.Caps())
        end)

        it("a guild name the key can't hold (a ':' or too long) gets no key, and nothing applies", function()
            for _, name in ipairs({ "Odd:Name", string.rep("x", 121) }) do
                local ns = Solo({ before = function(s) s.guildName = name end })
                receive(caps(GM, 1800000000, "g1"), GM)
                assert.is_nil(ns.GuildLead.Key(), name)
                assert.is_nil(ns.GuildLead.Memory(), name)
                assert.are.same({ hellos = true }, ns.GuildLead.Caps(), name)
                assert.are.same({}, _G.FriendlyForeverDB.guilds or {}, name)
                wow.reset()
            end
            local ns = Solo({ before = function(s) s.guildName = string.rep("x", 120) end })
            assert.are.equal(string.rep("x", 120), ns.GuildLead.Key())
        end)

        it("#496's rules hold: only a sender the roster shows as a leader changes anything, and only quieter", function()
            local ns = Solo({ db = { enabled = true, guilds = { [OLD] = Record(5) } } })
            for _, sender in ipairs({ MEMBER, STRANGER }) do
                receive(caps(sender, 1800000000, "g1"), sender)
                assert.are.same({ greeters = 2, hellos = false }, ns.GuildLead.Caps(), sender)
            end
            -- The moved ranks say rank 1 leads; the roster, not the message, says who has it.
            wow.state.guildRanks[OFFICER] = 4
            wow.fire("GUILD_ROSTER_UPDATE")
            receive(caps(OFFICER, 1800000000, "g1"), OFFICER)
            assert.are.same({ greeters = 2, hellos = false }, ns.GuildLead.Caps())
            receive(caps(GM, 1800000000, "g1"), GM)
            assert.are.same({ greeters = 1, hellos = true }, ns.GuildLead.Caps())
            -- A non-leader's newer check-in asks for nothing to be taken from it.
            receive("1;GCHECK;" .. MEMBER .. ";1.7.2;1900000000;1900000000;1900000000", MEMBER)
            wow.advance(60)
            assert.are.equal(0, sent(";GRANKS;") + sent(";GCAPS;") + sent(";GVETO;"))
            assert.are.same({}, wow.errors)
        end)
    end)

    describe("storms of saved keys, realms and guild names (red)", function()
        local REALMS = { "Alpha", "Alpha Realm", "Beta", "Forever Realm" }
        local NAMES = { NAME, "Night Watch", "G" }

        local function pick(list) return list[random.random(#list)] end

        -- A saved guilds table of at most nine entries, each record marked by its
        -- own `used`, with old keys, new keys, and keys and values no move takes.
        local function Saved()
            local guilds, n = {}, random.random(0, 9)
            local function Key(i)
                local roll = random.random(10)
                if roll <= 5 then return pick(REALMS) .. ":" .. pick(NAMES) end
                if roll <= 7 then return pick(NAMES) end
                if roll == 8 then return pick({ "a:b:c", ":x", "y:", "" }) end
                if roll == 9 then return i end
                return pick(REALMS) .. ":" .. string.rep("k", random.random(100, 130))
            end
            for i = 1, n do
                guilds[Key(i)] = random.random(6) == 1 and "junk" or { used = i * 10 }
            end
            return guilds
        end

        -- Where each record should be after loading, worked out here from the
        -- saved table alone: [key] = used.
        local function Expected(guilds)
            local out, old = {}, {}
            for key, g in pairs(guilds) do
                if type(key) == "string" and type(g) == "table" then
                    out[key] = g.used
                    local realm, name = key:match("^([^:]+):([^:]+)$")
                    if realm then old[#old + 1] = { key = key, realm = realm, name = name } end
                end
            end
            table.sort(old, function(a, b)
                if a.realm ~= b.realm then return a.realm < b.realm end
                return a.key < b.key
            end)
            for _, e in ipairs(old) do
                if out[e.name] == nil then
                    out[e.name], out[e.key] = out[e.key], nil
                end
            end
            for key in pairs(out) do
                if key == "" or #key > 120 then out[key] = nil end
            end
            return out
        end

        local function Storm(seed)
            random.seed(seed)
            for step = 1, 25 do
                local guilds = Saved()
                local expected = Expected(guilds)
                local realm, guild = random.random(5), random.random(5)
                local function setup(s)
                    if realm == 1 then s.realm = nil elseif realm == 2 then s.secretRealm = true
                    elseif realm == 3 then s.realm = "Forever Realm" end
                    if guild == 1 then s.guildName = nil elseif guild == 2 then s.guildNameSecret = true
                    elseif guild == 3 then s.guildName = "Night Watch" end
                end
                local ns = Solo({ db = { enabled = true, guilds = guilds }, before = setup })
                local where = string.format("seed %d step %d", seed, step)
                assert.are.same({}, wow.errors, where)
                local want = NAME
                if guild == 1 or guild == 2 then want = nil elseif guild == 3 then want = "Night Watch" end
                assert.are.equal(want, ns.GuildLead.Key(), where)
                local saved = _G.FriendlyForeverDB.guilds
                for key, used in pairs(expected) do
                    assert.is_table(saved[key], where .. ": " .. key)
                    assert.are.equal(used, saved[key].used, where .. ": " .. key)
                end
                for key in pairs(saved) do
                    assert.is_true(expected[key] ~= nil or key == want, where .. ": " .. tostring(key))
                end
                -- Loaded again, as at the next login: nothing moves.
                local first = copy(saved)
                local again = copy(_G.FriendlyForeverDB)
                wow.reset()
                Solo({ db = again, before = setup })
                assert.are.same(first, _G.FriendlyForeverDB.guilds, where .. " reloaded")
                wow.reset()
            end
        end

        for _, seed in ipairs({ 1, 2, 3, 4, 5, 6 }) do
            it("seed " .. seed .. ": every guild kept lands where the move puts it, once, and nothing breaks",
                function() Storm(seed) end)
        end
    end)
end)
