-- Spec: #642
-- Problem reports: what goes wrong in the addon, saved to copy into a bug
-- report that is public. So no report ever holds a player, guild or realm
-- name, chat text or a secret value, wherever they are planted.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local TOC, FILES = wow.parseToc()
local FORM = "https://github.com/CKozanecki/FriendlyForever/issues/new?template=bug_report.yml"
local PATH = "Interface/AddOns/FriendlyForever/"
local READY = "a report of it is ready"

-- Names and chat text planted wherever a report could pick them up. None is
-- a word a report may use.
local PLANTED = { "Ann-Vale", "Ann", "Vale", "Bo-Lake", "Lake", "Night Owls", "Owls", "Firemaw", "meet me at the inn",
    "the inn", "hunter2" }

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end
local function list() return _G.FriendlyForeverDB.reports.list end
local function counter(ns, key) return ns.Diag.Counters()[key] or 0 end

local function ready()
    local n = 0
    for _, text in ipairs(wow.printed) do
        if text:find(READY, 1, true) then n = n + 1 end
    end
    return n
end

-- Every text and key in a saved value, secrets failing outright.
local function texts(value, out)
    out = out or {}
    assert.is_false(_G.issecretvalue(value) == true, "a secret was saved")
    if type(value) == "table" then
        for k, v in pairs(value) do
            texts(k, out)
            texts(v, out)
        end
    elseif type(value) == "string" then
        out[#out + 1] = value
    end
    return out
end

-- No planted name or chat text in the saved reports, the window's text or
-- the chat line.
local function clean(ns, what)
    local all = texts(_G.FriendlyForeverDB.reports)
    all[#all + 1] = ns.Reports.Text()
    for _, text in ipairs(wow.printed) do
        if text:find(READY, 1, true) then all[#all + 1] = text end
    end
    for _, text in ipairs(all) do
        for _, planted in ipairs(PLANTED) do
            assert.is_nil(text:lower():find("%f[%a]" .. planted:lower():gsub("%-", "%%-") .. "%f[%A]"),
                string.format("%s: %q in %q", what or "", planted, text))
        end
    end
end

-- A real error in Core.lua: the command reads a list that isn't there.
local function breakIgnore(ns) ns.Ignore.List = nil end
local function raise() slash("ignore list") end

describe("Problem reports (#642)", function()
    local ns
    before_each(function() ns = wow.boot() end)

    describe("a Lua error (black)", function()
        it("saves one report and prints one line; the same error again only raises its count", function()
            breakIgnore(ns)
            raise()
            assert.are.equal(1, #wow.errors, "the game still shows the error itself")
            assert.are.equal(1, #list())
            assert.are.equal(1, ready())
            local report = list()[1]
            assert.are.equal("error", report.kind)
            assert.are.equal("attempt to call a nil value", report.error)
            assert.is_truthy(report.place:match("^Core%.lua:%d+$"), report.place)
            assert.are.equal(report.place, report.stack[1])
            assert.are.equal(1, report.count)
            for _ = 1, 4 do raise() end
            wow.advance(2 * ns.Reports.NOTICE_GAP)
            raise()
            assert.are.equal(1, #list())
            assert.are.equal(6, list()[1].count)
            assert.are.equal(1, ready())
            assert.are.equal(6, #wow.errors)
        end)

        it("says the addon, the game, the class and level, and which switches were on", function()
            wow.state.class = "MAGE"
            wow.state.units.player.level = 42
            ns.db.buffBack.resurrect = true
            ns.db.guildLogin.enabled = false
            breakIgnore(ns)
            raise()
            local report = list()[1]
            assert.are.equal(TOC.Version, report.addon)
            assert.are.equal("1.60.1", report.game)
            assert.are.equal(71619, report.build)
            assert.are.equal("MAGE", report.class)
            assert.are.equal(42, report.level)
            local on = {}
            for _, name in ipairs(report.on) do on[name] = true end
            assert.is_true(on.enabled and on["buffBack.resurrect"] and on["buff.enabled"])
            assert.is_nil(on["guildLogin.enabled"])
            assert.is_nil(on["buffBack.weaponBuffs"])
            assert.are.equal(report.first, report.last)
            assert.is_truthy(report.expected and report.happened:find(report.place, 1, true))
        end)

        it("is another report when another line raised it, and one line of chat covers a minute of them", function()
            breakIgnore(ns)
            raise()
            ns.Profiles.List = nil
            slash("profile list")
            assert.are.equal(2, #list())
            assert.are.equal(1, ready())
            wow.advance(ns.Reports.NOTICE_GAP)
            ns.Ledger.Summary = nil
            slash("ledger")
            assert.are.equal(3, #list())
            assert.are.equal(2, ready())
        end)

        it("is saved in a fight too, with nothing protected touched", function()
            breakIgnore(ns)
            wow.enterCombat()
            raise()
            assert.are.equal(1, #list())
            assert.are.equal(1, #wow.errors)
            assert.are.equal(0, counter(ns, "actionsBlocked"))
        end)

        it("keeps the first MAX problems, and counts to MAX_COUNT at most", function()
            for line = 1, ns.Reports.MAX + 10 do
                ns.Diag.OnError(PATH .. "Offers.lua:" .. line .. ": attempt to index a nil value")
            end
            assert.are.equal(ns.Reports.MAX, #list())
            assert.are.equal("Offers.lua:1", list()[1].place)
            list()[1].count = ns.Reports.MAX_COUNT
            ns.Diag.OnError(PATH .. "Offers.lua:1: attempt to index a nil value")
            assert.are.equal(ns.Reports.MAX_COUNT, list()[1].count)
        end)
    end)

    describe("a prediction that turned out wrong", function()
        local function bootPair(before)
            ns = wow.boot({ buffSelf = true, db = { buffBack = { weaponBuffs = true, weaponMain = "manaOil",
                weaponMainImbue = "deadlyPoison" } }, before = function(state)
                state.class = "ROGUE"
                state.equipped[16] = wow.GEAR.sword
                state.items = { [wow.WEAPON.brilliantManaOil] = 1 }
                state.weaponImbues[16] = { id = 2630, expires = 1e9, charges = 0 }
                if before then before(state) end
            end })
            slash("buffmode on")
            ns.BuffButton.Refresh()
        end

        it("a weapon buff knocked off by its pair saves a report with both buffs (black)", function()
            bootPair(function(state) state.unnamedReplace = true end)
            wow.press(ns.BuffButton.Frame(), "LeftButton")
            wow.advance(60)
            assert.are.equal(1, #list())
            local report = list()[1]
            assert.are.equal("weapon", report.kind)
            assert.are.equal("deadlyPoison", report.imbue)
            assert.are.equal("manaOil", report.stone)
            assert.are.equal("imbue", report.lost)
            assert.are.equal(16, report.hand)
            assert.are.equal("Deadly Poison and Mana oil both stay on the main hand.", report.expected)
            assert.are.equal("Deadly Poison left the main hand as Mana oil went on.", report.happened)
            assert.are.equal(1, report.count)
            assert.are.equal(1, ready())
            clean(ns)
            assert.are.same({}, wow.errors)
        end)

        it("a weapon buff that stays, or that you took off, saves none", function()
            bootPair()
            wow.press(ns.BuffButton.Frame(), "LeftButton")
            wow.advance(60)
            wow.unenchant(16, "imbue")
            wow.advance(60)
            assert.are.equal(0, #list())
        end)

        -- A priest whose party member died, the button lit for them, the game
        -- refusing the cast with text.
        local function refused(text, before)
            ns = wow.boot({ db = { buffBack = { resurrect = true } }, before = function(state)
                state.class = "PRIEST"
                state.knownSpells = { [20770] = true }
                state.mana = 5000
            end })
            wow.setGroup("party", { "Ann-Vale", "Bo-Lake" })
            wow.fire("GROUP_ROSTER_UPDATE")
            wow.killUnit("party1")
            wow.advance(0)
            wow.state.castFailures["Ann-Vale"] = text
            if before then before() end
            wow.press(ns.ResurrectButton.Frame(), "LeftButton")
            wow.advance(5)
        end

        it("a resurrection refused for something the addon checks itself saves one, with no name in it (black)", function()
            for text, reason in pairs({ ["Target is alive"] = "alive", ["You are mounted."] = "mounted",
                ["You are dead"] = "youDead", ["Spell not learned"] = "notKnown" }) do
                refused(text)
                assert.are.equal(1, #list(), text)
                assert.are.equal("refused", list()[1].kind)
                assert.are.equal("resurrect", list()[1].action)
                assert.are.equal(reason, list()[1].reason)
                clean(ns, text)
                assert.are.same({}, wow.errors)
            end
        end)

        it("one refused for what it couldn't know saves none (black)", function()
            for _, text in ipairs({ wow.OUT_OF_RANGE_ERROR, wow.LINE_OF_SIGHT_ERROR, wow.NO_MANA_ERROR,
                "Can't do that while moving", "You are silenced", "Spell is not ready yet", "Ann-Vale says no",
                "Target has a resurrection pending" }) do -- someone else's: the client can't see it (#600)
                refused(text)
                assert.are.equal(0, #list(), text)
            end
        end)

        it("nor one where something changed between the check and the press (black)", function()
            refused("Target is alive", function()
                wow.killUnit("party2") -- someone else is still dead, and still offered
                -- Up again as the game answers: by then the addon sees it too.
                local report = ns.Reports.OnRefusal
                ns.Reports.OnRefusal = function(...)
                    wow.state.units.party1.dead = false
                    return report(...)
                end
            end)
            assert.are.equal(0, #list())
        end)

        it("the client's own words for a refusal are the ones that count", function()
            _G.SPELL_FAILED_TARGET_NOT_DEAD = "Das Ziel lebt."
            refused("Das Ziel lebt")
            _G.SPELL_FAILED_TARGET_NOT_DEAD = nil
            assert.are.equal("alive", list()[1].reason)
        end)
    end)

    describe("a buff the game refused (black)", function()
        local STRONGER, LOW = "A more powerful spell is already active", "Target is too low level"

        -- A druid in buff mode whose party member lacks a buff, the game
        -- refusing the cast with text. before(ann) changes things first;
        -- returns their unit.
        -- opts.names: the party; opts.known: the spells you know.
        local function refused(text, before, opts)
            opts = opts or {}
            ns = wow.boot({ before = function(state)
                state.class = "DRUID"
                state.knownSpells = {}
                for _, id in ipairs(opts.known or { 9885 }) do state.knownSpells[id] = true end -- Mark of the Wild
                state.mana = 5000
                state.items = { [17026] = 5 } -- Wild Thornroot, for Gift of the Wild
            end })
            wow.setGroup("party", opts.names or { "Ann-Vale" })
            wow.fire("GROUP_ROSTER_UPDATE")
            ns.BuffMode.Set(true)
            wow.advance(3)
            local ann = wow.state.units.party1
            assert.are.equal("Ann-Vale", ns.BuffButton.ArmedOffer().name)
            wow.state.castFailures["Ann-Vale"] = text
            if before then before(ann) end
            wow.press(ns.BuffButton.Frame(), "LeftButton")
            wow.advance(5)
            assert.are.same({}, wow.errors)
            return ann
        end

        it("for something the addon checks itself saves one, with no name in it", function()
            for text, reason in pairs({ [STRONGER] = "stronger", [LOW] = "lowLevel", ["You are mounted."] = "mounted",
                ["Your target is dead"] = "dead", ["Spell not learned"] = "notKnown" }) do
                refused(text)
                assert.are.equal(1, #list(), text)
                local report = list()[1]
                assert.are.equal("refused", report.kind)
                assert.are.equal("buff", report.action)
                assert.are.equal(reason, report.reason)
                assert.are.equal("motw", report.buff)
                clean(ns, text)
            end
        end)

        it("for what it couldn't know saves none", function()
            for _, text in ipairs({ wow.OUT_OF_RANGE_ERROR, wow.LINE_OF_SIGHT_ERROR, wow.NO_MANA_ERROR,
                "Spell is not ready yet", "Invalid target", "Ann-Vale says no" }) do
                refused(text)
                assert.are.equal(0, #list(), text)
            end
        end)

        -- As the game answers, by which time the addon would see it too.
        -- offered: what the button offered when asked then.
        local offered
        local function asItAnswers(change)
            return function(ann)
                local report = ns.Reports.OnRefusal
                ns.Reports.OnRefusal = function(...)
                    change(ann)
                    report(...)
                    offered = ns.BuffButton.ArmedOffer()
                end
            end
        end

        it("after something changed since the press saves none", function()
            refused("Your target is dead", asItAnswers(function(ann) ann.dead = true end))
            assert.are.equal(0, #list(), "they died")
            refused(STRONGER, asItAnswers(function(ann) ann.auras = { 9885 } end))
            assert.are.equal(0, #list(), "someone else buffed them")
            local function marked(ann) ann.auras = { 9885 } end
            refused(STRONGER, asItAnswers(marked), { names = { "Ann-Vale", "Bo-Lake" } })
            assert.are.equal("Bo-Lake", offered.name)
            assert.are.equal(0, #list(), "the button offers someone else now")
            refused(STRONGER, function(ann)
                ann.class, ann.role = "WARRIOR", "TANK" -- Thorns suits them too
                asItAnswers(marked)(ann)
            end, { known = { 9885, 9910 } })
            assert.are.equal("thorns", offered.buff.key)
            assert.are.equal("Ann-Vale", offered.name)
            assert.are.equal(0, #list(), "the button offers them another buff now")
            refused("You are mounted.", asItAnswers(function() wow.mount() end))
            assert.are.equal(0, #list(), "you mounted up")
            refused("Spell not learned", asItAnswers(function() wow.state.inCombat = true end))
            assert.are.equal(0, #list(), "a fight began")
        end)

        it("about what can't be read then saves none", function()
            refused(LOW, asItAnswers(function(ann) ann.secrets = { level = true } end))
            assert.are.equal(0, #list(), "their level")
            refused(STRONGER, asItAnswers(function(ann)
                ann.auras, ann.secrets = { 10157 }, { auras = true }
            end))
            assert.are.equal(0, #list(), "their buffs")
        end)

        it("owed to a stranger whose buffs can't be read, about a stronger one, saves none", function()
            for _, hidden in ipairs({ false, true }) do
                ns = wow.boot({ before = function(state)
                    state.class, state.knownSpells, state.mana = "DRUID", { [9885] = true }, 5000
                end })
                wow.addUnit("nameplate1", { name = "Bob", surname = "Stone", id = "Bob-Stone", class = "WARRIOR",
                    auras = { 10157 }, secrets = { auras = hidden } })
                wow.gainBuff({ sourceUnit = "nameplate1", name = "Arcane Intellect", spellId = 10157 })
                wow.state.castFailures["Bob-Stone"] = STRONGER
                wow.press(ns.BuffButton.Frame(), "LeftButton")
                wow.advance(5)
                assert.are.equal(STRONGER, wow.casts[#wow.casts].failed)
                assert.are.equal(hidden and 0 or 1, #list())
                assert.are.same({}, wow.errors)
            end
        end)

        it("on yourself counts, and a group's buff counts only for what isn't about one member", function()
            ns = wow.boot({ buffSelf = true, before = function(state)
                state.class, state.knownSpells, state.mana = "DRUID", { [9885] = true }, 5000
            end })
            ns.BuffMode.Set(true)
            wow.advance(3)
            assert.is_true(ns.BuffButton.ArmedOffer().self)
            wow.state.castFailures[ns.BuffButton.ArmedOffer().name] = STRONGER
            wow.press(ns.BuffButton.Frame(), "LeftButton")
            wow.advance(5)
            assert.are.equal("stronger", (list()[1] or {}).reason)

            for text, count in pairs({ [STRONGER] = 0, [LOW] = 0, ["You are mounted."] = 1 }) do
                refused(text, function() assert.is_truthy(ns.BuffButton.ArmedOffer().cast, "a group cast") end,
                    { names = { "Ann-Vale", "Bo-Lake", "Cy-Moor" }, known = { 9885, 21850 } })
                assert.are.equal(count, #list(), text)
            end
        end)
    end)

    describe("what a report never holds (red)", function()
        it("names and chat text in an error's text, its path or its quotes", function()
            for _, text in ipairs({
                "Ann-Vale", "", ":", PATH .. "Offers.lua:12: Ann-Vale said meet me at the inn",
                PATH .. "Offers.lua:12: attempt to index field 'Ann-Vale' (a nil value)",
                PATH .. "Offers.lua:12: attempt to concatenate local 'Ann' (a Vale value)",
                PATH .. "Offers.lua:12: bad argument #1 to 'Ann' (Vale expected, got Lake)",
                PATH .. "Offers.lua:12: bad argument #1 to 'format' (number expected, got Ann)",
                PATH .. "Offers.lua:12: attempt to compare Ann with Vale",
                PATH .. "Offers.lua:12: attempt to compare two Vale values",
                PATH .. "Offers.lua:12: attempt to call a nil value\nAnn-Vale: meet me at the inn",
                "Interface/AddOns/Ann/Vale.lua:12: attempt to call a nil value",
                "Interface/AddOns/FriendlyForever/Ann.lua:12: attempt to call a nil value",
                "Ann-Vale/Forever/Offers.lua:12: hunter2", "[string \"Ann-Vale\"]:1: attempt to call a nil value",
            }) do
                ns.Reports.Clear()
                ns.Diag.OnError(text)
                assert.are.equal(1, #list(), text)
                clean(ns, text)
            end
        end)

        it("an error that is a table, a number, nil or a secret", function()
            for what, err in pairs({ table = { "Ann-Vale", name = "Ann" }, number = 12345, secret = wow.secret("Ann-Vale") }) do
                ns.Reports.Clear()
                ns.Diag.OnError(err)
                assert.are.equal(1, #list(), what)
                assert.are.equal(what == "secret" and ns.Reports.SECRET_ERROR or ns.Reports.OTHER_ERROR, list()[1].error)
                clean(ns, what)
            end
            ns.Diag.OnError(nil)
            clean(ns, "nil")
            assert.are.equal(0, counter(ns, "reportErrors"))
        end)

        it("anything planted in the stack, the game's answers, the settings or a saved report", function()
            _G.debugstack = function()
                return "Interface/AddOns/Ann/Core.lua:3: in function 'Vale'\n" .. PATH
                    .. "Offers.lua:77: in function 'Ann-Vale'\n" .. PATH .. "Lake.lua:7: in main chunk\n[C]: meet me at the inn"
            end
            _G.GetBuildInfo = function() return "Ann", "Vale", "Lake" end
            _G.UnitClass = function() return "Ann", "ANN" end
            _G.UnitLevel = function() return "Lake" end
            ns.VERSION = "Night Owls"
            ns.db.buffBack["Ann-Vale"] = true
            ns.db["Night Owls"] = true
            ns.Diag.OnError("Ann-Vale")
            assert.are.same({ "Offers.lua:77" }, list()[1].stack)
            clean(ns)
            for _, field in ipairs({ "class", "level", "game", "build", "addon" }) do assert.is_nil(list()[1][field], field) end
            -- Changed in the file by hand: nothing unchecked is shown.
            local saved = list()[1]
            saved.error, saved.happened, saved.expected, saved.place, saved.stack, saved.on, saved.class, saved.extra =
                "Ann-Vale", "Ann", "Vale", "Ann.lua:1", { "the inn" }, { "Night Owls", "enabled" }, "Lake", "hunter2"
            assert.is_nil(ns.Reports.Text():find("Ann", 1, true))
            wow.advance(ns.Config.REPAIR_INTERVAL_SECONDS)
            ns.Config.Repair()
            clean(ns)
        end)

        -- Every place a name or chat text can be while you play, all at once,
        -- and one report of each kind made among them.
        it("names and chat text everywhere at once: units, guild, realm, lists, notes, lines, profiles, chat", function()
            local names = { ["ann-vale"] = "Ann-Vale", ["bo-lake"] = "Bo-Lake" }
            local line = "Ann-Vale, meet me at the inn, hunter2"
            local messages = {}
            for _, type in ipairs({ "guildLogin", "buff", "guildJoin", "partyJoin", "partyHello", "levelUp" }) do
                messages[type] = { messages = { line } }
            end
            messages.buffBack = { messages = { line }, whoGets = { motw = { always = names }, thorns = { never = names } } }
            messages.ignore = { ["Lake-Vale"] = true }
            messages.profiles = { ["Night Owls"] = {} }
            ns = wow.boot({ db = messages, before = function(state)
                state.class, state.knownSpells, state.mana = "DRUID", { [9885] = true }, 5000
                state.units.player.name, state.units.player.surname = "Lake", "Ann"
                state.inGuild, state.guildName, state.realm = true, "Night Owls", "Firemaw"
                state.guildRoster = { "Ann-Vale", "Bo-Lake" }
            end })
            local roster = _G.GetGuildRosterInfo -- with their guild notes
            _G.GetGuildRosterInfo = function(i)
                local info = { roster(i) }
                info[7], info[8] = line, line
                return unpack(info, 1, 9)
            end
            wow.setGroup("party", { "Ann-Vale", "Bo-Lake" })
            wow.fire("GROUP_ROSTER_UPDATE")
            wow.fire("GUILD_ROSTER_UPDATE")
            for _, say in ipairs({ wow.whisper, wow.say, wow.party, wow.guildChat }) do say(line, "Ann-Vale") end
            ns.BuffMode.Set(true)
            wow.advance(3)
            -- They're really there, in the settings and on the button.
            assert.are.equal(line, ns.db.buffBack.messages[1])
            assert.are.same(names, ns.db.buffBack.whoGets.motw.always)
            assert.is_truthy(ns.db.profiles["Night Owls"])
            assert.is_truthy(next(ns.db.ignore))
            local name = ns.BuffButton.ArmedOffer().name
            assert.is_truthy(name == "Ann-Vale" or name == "Bo-Lake", name)
            -- A cast on them refused, with the game's words.
            wow.state.castFailures[name] = "A more powerful spell is already active"
            wow.press(ns.BuffButton.Frame(), "LeftButton")
            wow.advance(5)
            -- A weapon pair, and two errors: one quotes their name, one the line.
            ns.Reports.OnWeaponPair(16, ns.WeaponBuffs.KINDS.deadlyPoison, ns.WeaponBuffs.KINDS.manaOil)
            ns.Ignore.List = function() error("attempt to index field '" .. name .. "' (a nil value)") end
            raise()
            ns.Ignore.List = function() error(line) end
            raise()
            local kinds = {}
            for _, report in ipairs(list()) do kinds[report.kind] = (kinds[report.kind] or 0) + 1 end
            assert.are.same({ refused = 1, weapon = 1, error = 2 }, kinds)
            assert.is_truthy(wow.errors[1]:find(name, 1, true), "the error itself does quote them: " .. wow.errors[1])
            assert.is_truthy(wow.errors[2]:find(line, 1, true))
            clean(ns)
        end)

        it("secrets in the game's answers or the stack are never read", function()
            _G.debugstack = function() return wow.secret("Ann-Vale") end
            _G.GetBuildInfo = function() return wow.secret("1.60.1"), wow.secret("71619") end
            _G.UnitClass = function() return wow.secret("Mage"), wow.secret("MAGE") end
            _G.UnitLevel = function() return wow.secret(60) end
            ns.Diag.OnError(PATH .. "Offers.lua:12: attempt to compare a secret number value")
            assert.are.equal(1, #list())
            assert.are.equal("attempt to compare a secret value", list()[1].error)
            clean(ns)
            assert.are.equal(0, counter(ns, "reportErrors"))
        end)

        -- The simulated client's secrets are tables; the game's are of their own
        -- type, so a secret text passes a check of its type alone.
        it("a secret text is told apart by the game's own answer, not its type", function()
            local err = PATH .. "Offers.lua:12: attempt to call a nil value"
            local stack = PATH .. "Comm.lua:5: in function <x>"
            local isSecret = _G.issecretvalue
            _G.issecretvalue = function(v) return v == err or v == stack or v == "9.9.9" or isSecret(v) end
            _G.debugstack = function() return stack end
            ns.VERSION = "9.9.9"
            ns.Diag.OnError(err)
            local report = list()[1]
            assert.are.equal(ns.Reports.SECRET_ERROR, report.error)
            assert.is_nil(report.place)
            assert.is_nil(report.stack)
            assert.is_nil(report.addon)
        end)

        it("only the nearest lines of a deep stack are kept, and no long version", function()
            _G.debugstack = function() return (PATH .. "Comm.lua:5: in function <x>\n"):rep(40) end
            ns.VERSION = ("9"):rep(300) .. ".1.1"
            ns.Diag.OnError("x")
            assert.are.equal(ns.Reports.MAX_STACK, #list()[1].stack)
            assert.is_nil(list()[1].addon)
        end)

        it("storms of errors with names in them leave only words of the addon's own", function()
            local parts = { "attempt to index", "attempt to compare", "attempt to call", "bad argument #2 to '", "' (a ",
                "field '", "local '", " with ", " value)", "two ", "a ", "an ", ": ", PATH, "Offers.lua:12: ", "Core.lua:9:",
                "'", "(", " expected, got ", "secret", "nil", "number", "\n", "|cffff0000", "stack overflow", "...yForever/" }
            for seed = 1, 20 do
                ns = wow.boot()
                random.seed(seed)
                for _ = 1, 60 do
                    local text = {}
                    for i = 1, random.random(8) do
                        local from = random.random(2) == 1 and PLANTED or parts
                        text[i] = from[random.random(#from)]
                    end
                    local err, stack = table.concat(text), table.concat(text, "\n", 1, math.ceil(#text / 2))
                    _G.debugstack = function() return stack end
                    ns.Diag.OnError(err)
                    local safe = ns.Reports.SafeError(err)
                    assert.are.equal(safe, ns.Reports.SafeError(safe), "reads back as itself: " .. safe)
                end
                clean(ns, "seed " .. seed)
                assert.is_true(#list() <= ns.Reports.MAX)
                assert.are.equal(0, counter(ns, "reportErrors"), "seed " .. seed)
                assert.are.equal(60, #wow.errors)
            end
        end)
    end)

    describe("an error while saving (red)", function()
        it("is only counted, doesn't loop, and the original is shown", function()
            breakIgnore(ns)
            local breaks = {
                function() ns.BuffRules.CLASSES = nil end,
                function() ns.Print = function() error("no chat") end end,
                function() ns.Config.DEFAULTS = nil end,
                function() ns.GuildLead.Now = function() error("no clock") end end,
                function() _G.debugstack = function() error("no stack") end end,
            }
            for i, damage in ipairs(breaks) do
                ns = wow.boot()
                breakIgnore(ns)
                ns.Config.Repair = function() end
                damage()
                raise()
                assert.are.equal(1, #wow.errors, i)
                assert.is_truthy(wow.errors[1]:find("Core.lua", 1, true), i)
                assert.are.equal(1, counter(ns, "luaErrors"), i)
                assert.are.equal(1, counter(ns, "reportErrors"), i)
            end
        end)

        it("one raised through the error handler itself starts no second report", function()
            breakIgnore(ns)
            local real, calls = ns.GuildLead.Now, 0
            ns.GuildLead.Now = function()
                calls = calls + 1
                ns.Diag.OnError(PATH .. "Offers.lua:5: attempt to index a nil value")
                return real()
            end
            raise()
            assert.are.equal(1, calls)
            assert.are.equal(1, #list())
            assert.are.equal("attempt to call a nil value", list()[1].error)
            assert.are.equal(2, #wow.errors, "both are shown")
            ns.GuildLead.Now = real
            slash("profile list")
            ns.Profiles.List = nil
            slash("profile list")
            assert.are.equal(2, #list(), "and the next one is saved again")
        end)

        it("an error before the settings have loaded saves nothing and raises nothing", function()
            ns.db = nil
            ns.Reports.OnError("x")
            assert.are.equal(0, counter(ns, "reportErrors"))
        end)
    end)

    describe("the copy window and clearing (black)", function()
        local function box() return ns.Window.Frame().box:GetText() end

        it("shows the report and the bug form's address, by the command, the chat line's link or the button", function()
            breakIgnore(ns)
            raise()
            local link
            for _, text in ipairs(wow.printed) do link = link or text:match("|H(.-)|h") end
            for how, open in pairs({
                command = function() slash("problems") end,
                link = function() wow.clickLink(link) end,
                button = function() _G.FriendlyForeverOptionsPanel.generalPage.widgets.problems:Click("LeftButton") end,
            }) do
                ns.Window.Hide()
                open()
                assert.is_true(ns.Window.Frame():IsShown(), how)
                assert.is_truthy(box():find(FORM, 1, true), how)
                assert.is_truthy(box():find("attempt to call a nil value at Core.lua:", 1, true), how)
                assert.is_truthy(box():find("Seen: 1 time\n", 1, true), how)
                ns.Window.Hide()
            end
            wow.clickLink("addon:SomeoneElse:problems")
            wow.clickLink(wow.secret("addon:FriendlyForever:problems"))
            local isSecret = _G.issecretvalue
            _G.issecretvalue = function(v) return v == link or isSecret(v) end
            wow.clickLink(link)
            _G.issecretvalue = isSecret
            assert.is_false(ns.Window.Frame():IsShown(), "only our own link, read plainly")
        end)

        it("clears them by the window's button or the command, and says when there are none", function()
            breakIgnore(ns)
            raise()
            slash("problems")
            ns.Window.Frame().accept:Click("LeftButton")
            assert.are.equal(0, #list())
            assert.is_false(ns.Window.Frame():IsShown())
            raise()
            assert.are.equal(1, #list())
            assert.are.equal(2, ready(), "a new one after clearing is said again")
            slash("problems clear")
            assert.are.equal(0, #list())
            slash("problems")
            assert.is_false(ns.Window.Frame():IsShown())
            assert.is_truthy(wow.printed[#wow.printed]:find("no problem reports are saved", 1, true))
        end)

        it("works on a client without the event registry", function()
            ns = wow.boot({ before = function() _G.EventRegistry = nil end })
            breakIgnore(ns)
            raise()
            slash("problems")
            assert.is_truthy(box():find(FORM, 1, true))
            assert.are.equal(1, #wow.errors)
        end)

        it("/friendly status says how many are saved", function()
            assert.are.equal("problem reports: on, 0 saved", ns.Reports.StatusLine())
            breakIgnore(ns)
            raise()
            assert.are.equal("problem reports: on, 1 saved (/friendly problems)", ns.Reports.StatusLine())
        end)
    end)

    describe("the setting (black)", function()
        it("is on by default, and off saves nothing new but keeps what is there", function()
            assert.is_true(ns.db.problemReports)
            breakIgnore(ns)
            raise()
            ns.db.problemReports = false
            raise()
            ns.Profiles.List = nil
            slash("profile list")
            assert.are.equal(1, #list())
            assert.are.equal(1, list()[1].count)
            assert.are.equal(1, ready())
        end)

        it("a damaged one reads as on and heals; the General page's checkbox sets it", function()
            ns.db.problemReports = "no"
            assert.is_true(ns.Reports.On())
            assert.is_true(wow.boot({ db = { problemReports = 3 } }).db.problemReports)
            ns = wow.boot({ db = { problemReports = false } })
            assert.is_false(ns.db.problemReports)
            local checkbox = _G.FriendlyForeverOptionsPanel.generalPage.widgets.saveReports
            assert.is_false(checkbox:GetChecked())
            checkbox:SetChecked(true)
            checkbox:Click("LeftButton")
            assert.are.equal(checkbox:GetChecked(), ns.db.problemReports)
        end)
    end)

    describe("the saved form (white)", function()
        local function saved(change)
            local report = { kind = "error", error = "attempt to index a nil value", place = "Offers.lua:12",
                stack = { "Offers.lua:12", "Core.lua:9" }, count = 3, first = 1793000000, last = 1793000100,
                addon = TOC.Version, game = "1.60.1", build = 71619, class = "MAGE", level = 60, on = { "enabled" } }
            local store = { form = 1, addon = TOC.Version, list = { report } }
            if change then change(report, store) end
            return { reports = store }
        end

        it("survives a reload as it was, and the same error still counts on", function()
            breakIgnore(ns)
            raise()
            local before = list()[1]
            ns = wow.boot({ db = _G.FriendlyForeverDB })
            assert.are.same(before, list()[1])
            breakIgnore(ns)
            raise()
            assert.are.equal(2, list()[1].count)
        end)

        it("goes after an update, or when its form is another one", function()
            assert.are.equal(1, #wow.boot({ db = saved() }).db.reports.list)
            assert.are.equal(0, #wow.boot({ db = saved(function(_, s) s.addon = "0.0.1" end) }).db.reports.list)
            assert.are.equal(0, #wow.boot({ db = saved(function(_, s) s.form = 2 end) }).db.reports.list)
        end)

        it("damaged reports are repaired or dropped without an error", function()
            for what, case in pairs({
                ["not a table"] = { function(_, s) s.list[1] = "Ann" end, 0 },
                ["no kind"] = { function(r) r.kind = nil end, 0 },
                ["another kind"] = { function(r) r.kind = "Ann" end, 0 },
                ["a weapon report without its buffs"] = { function(r) r.kind = "weapon" end, 0 },
                ["a weapon report of a buff there isn't"] = { function(r)
                    r.kind, r.imbue, r.stone, r.hand, r.lost = "weapon", "Ann", "manaOil", 16, "imbue" end, 0 },
                ["a weapon report with its buffs swapped"] = { function(r)
                    r.kind, r.imbue, r.stone, r.hand, r.lost = "weapon", "manaOil", "deadlyPoison", 16, "imbue" end, 0 },
                ["a refusal without its reason"] = { function(r) r.kind, r.action = "refused", "buff" end, 0 },
                ["a list that isn't one"] = { function(_, s) s.list = 7 end, 0 },
                ["junk count"] = { function(r) r.count = "x" end, 1, "count", 1 },
                ["a huge count"] = { function(r) r.count = 1e300 end, 1, "count", 1 },
                ["half a count"] = { function(r) r.count = 1.5 end, 1, "count", 1 },
                ["not a number"] = { function(r) r.count = 0 / 0 end, 1, "count", 1 },
                ["junk level"] = { function(r) r.level = 900 end, 1, "level", nil },
                ["junk class"] = { function(r) r.class = {} end, 1, "class", nil },
                ["junk game"] = { function(r) r.game = "1.60.1 Ann" end, 1, "game", nil },
                ["junk build"] = { function(r) r.build = -1 end, 1, "build", nil },
                ["junk time"] = { function(r) r.first = "then" end, 1, "first", nil },
                ["a place that isn't ours"] = { function(r) r.place = "Ann.lua:3" end, 1, "place", nil },
                ["a place past any line"] = { function(r) r.place = "Offers.lua:1234567" end, 1, "place", nil },
                ["a place on line 0"] = { function(r) r.place = "Offers.lua:0" end, 1, "place", nil },
                ["junk error"] = { function(r) r.error = {} end, 1, "error", "another kind of error" },
                ["a junk stack"] = { function(r) r.stack = { 1, 2 } end, 1, "stack", nil },
                ["junk switches"] = { function(r) r.on = "Ann" end, 1, "on", {} },
                ["switches that don't exist"] = { function(r) r.on = { "Ann", "enabled" } end, 1, "on", { "enabled" } },
                ["a hand there isn't"] = { function(r)
                    r.kind, r.imbue, r.stone, r.hand, r.lost = "weapon", "frostbrand", "manaOil", "Ann", "imbue" end, 0 },
                ["a buff there isn't"] = { function(r)
                    r.kind, r.action, r.reason, r.buff = "refused", "buff", "alive", "Ann-Vale" end, 1, "buff", nil },
                ["a junk last time"] = { function(r) r.last = "Ann-Vale" end, 1, "last", nil },
                ["an unknown field"] = { function(r) r.name = "Ann" end, 1, "name", nil },
            }) do
                ns = wow.boot({ db = saved(case[1]) })
                assert.are.equal(case[2], #ns.db.reports.list, what)
                if case[3] then assert.are.same(case[4], ns.db.reports.list[1][case[3]], what) end
                ns.Reports.Text()
                clean(ns, what)
                breakIgnore(ns)
                raise()
                assert.are.equal(case[2] + 1, #ns.db.reports.list, what)
                assert.are.equal(1, #wow.errors, what)
                assert.are.equal(0, counter(ns, "reportErrors"), what)
            end
            for _, junk in ipairs({ "x", 5, true, { list = {} } }) do
                ns = wow.boot({ db = { reports = junk } })
                assert.are.same({ form = 1, addon = TOC.Version, list = {} }, ns.db.reports)
            end
        end)

        it("a name planted in any field of any kind is dropped, and never an error (red)", function()
            local kinds = {
                error = function() end,
                weapon = function(r)
                    r.kind, r.imbue, r.stone, r.hand, r.lost = "weapon", "frostbrand", "manaOil", 16, "imbue" end,
                refused = function(r)
                    r.kind, r.action, r.reason, r.buff = "refused", "buff", "alive", "motw" end,
            }
            for kind, make in pairs(kinds) do
                ns = wow.boot({ db = saved(make) })
                -- Every field such a report has, as saved: a new one is covered too.
                local fields = {}
                for field in pairs(ns.db.reports.list[1]) do fields[#fields + 1] = field end
                assert.is_true(#fields >= 14, kind .. " has its fields: " .. #fields)
                for _, field in ipairs(fields) do
                    for _, junk in ipairs({ "Ann-Vale", { "Ann-Vale", ["Ann-Vale"] = "Ann-Vale" } }) do
                        ns = wow.boot({ db = saved(function(r) make(r); r[field] = junk end) })
                        local what = kind .. "." .. field
                        assert.is_table(ns.db, what)
                        assert.are.same({}, wow.errors, what)
                        clean(ns, what)
                    end
                end
            end
        end)

        it("more than MAX saved are cut, and damage while you play heals at the next error", function()
            local db = saved()
            for i = 1, 200 do db.reports.list[i] = db.reports.list[1] end
            assert.are.equal(ns.Reports.MAX, #wow.boot({ db = db }).db.reports.list)
            for _, junk in ipairs({ "x", 5, {}, { list = "x" }, { form = 1, list = { "x" } },
                { form = 1, addon = TOC.Version, list = 5 }, { form = 1, addon = TOC.Version, list = { 5 } } }) do
                ns = wow.boot()
                breakIgnore(ns)
                ns.Config.Repair = function() end -- even without the whole-file repair
                ns.db.reports = junk
                ns.Reports.StatusLine()
                raise()
                assert.are.equal(0, counter(ns, "reportErrors"))
                assert.are.equal(1, ns.Reports.Count())
            end
        end)

        it("is left out of profiles and exports", function()
            breakIgnore(ns)
            raise()
            local text = ns.Profiles.Export()
            assert.is_nil(text:find("problemReports", 1, true))
            assert.is_nil(text:find("Core.lua", 1, true))
        end)
    end)

    describe("which error it was (white)", function()
        it("is one of the known errors, with the kinds of value", function()
            for text, safe in pairs({
                ["attempt to index field 'foo' (a nil value)"] = "attempt to index a nil value",
                ["attempt to index local 'x' (a number value)"] = "attempt to index a number value",
                ["attempt to call method 'Foo' (a nil value)"] = "attempt to call a nil value",
                ["attempt to concatenate a table value"] = "attempt to concatenate a table value",
                ["attempt to perform arithmetic on local 'silverWidth' (a secret value)"] =
                    "attempt to perform arithmetic on a secret value",
                ["attempt to compare local 'w' (a secret number value tainted by 'Ann')"] = "attempt to compare a secret value",
                ["attempt to compare number with nil"] = "attempt to compare number with nil",
                ["attempt to compare two table values"] = "attempt to compare two table values",
                ["bad argument #2 to 'format' (string expected, got nil)"] =
                    "bad argument #2 to 'format' (string expected, got nil)",
                ["bad argument #1 to 'insert' (table expected, got no value)"] =
                    "bad argument #1 to 'insert' (table expected, got no value)",
                ["bad argument #1 to 'SetSecretThing' (Usage: ...)"] = "bad argument #1 to a function",
                ["stack overflow"] = "stack overflow",
                ["Cfg() is read only"] = "another kind of error",
            }) do
                assert.are.equal(safe, ns.Reports.SafeError(PATH .. "Offers.lua:12: " .. text))
                assert.are.equal(safe, ns.Reports.SafeError(safe))
            end
        end)

        it("names the file and line, however the game writes the path", function()
            for _, path in ipairs({ PATH, "...terface/AddOns/FriendlyForever/", "...lyForever/",
                "Interface\\AddOns\\FriendlyForever\\", "[string \"@" .. PATH }) do
                ns.Reports.Clear()
                local close = path:find("[", 1, true) and "\"]" or ""
                ns.Diag.OnError(path .. "Offers.lua" .. close .. ":12: attempt to call a nil value")
                assert.are.equal("Offers.lua:12", list()[1].place, path)
            end
        end)

        it("leaves out another addon's file, also of a folder that ends like ours", function()
            for _, path in ipairs({ "Interface/AddOns/BagnonForever/", "Interface/AddOns/Forever/",
                "Interface/AddOns/NotFriendlyForever/", "...nForever/", "...Forever/", "...otFriendlyForever/",
                "Interface/AddOns/FriendlyForever/Libs/", "[string \"@Interface/AddOns/BagnonForever/" }) do
                ns.Reports.Clear()
                local close = path:find("[", 1, true) and "\"]" or ""
                local at = path .. "Core.lua" .. close .. ":40: "
                -- Theirs raised it, ours called it.
                _G.debugstack = function() return at .. "in function 'x'\n" .. PATH .. "Offers.lua:7: in function 'y'\n" end
                ns.Diag.OnError(at .. "attempt to call a nil value, " .. PATH .. "Offers.lua:12: too")
                assert.is_nil(list()[1].place, path)
                assert.are.same({ "Offers.lua:7" }, list()[1].stack, path)
            end
        end)

        it("takes the place an error starts with, never one later in its text", function()
            ns.Diag.OnError("Interface/AddOns/Other/Lib-1.0.lua:40: " .. PATH .. "Offers.lua:12: too")
            assert.is_nil(list()[1].place)
        end)

        it("knows every file of the addon, and no other", function()
            local known = {}
            for _, file in ipairs(FILES) do known[file] = true end
            assert.are.same(known, ns.Reports.FILES)
        end)
    end)

    it("after an update that adds Reports.lua and a /reload (no restart), the addon stays inert and says so", function()
        local parse = wow.parseToc
        wow.parseToc = function()
            local meta, files = parse()
            for i = #files, 1, -1 do if files[i] == "Reports.lua" then table.remove(files, i) end end
            return meta, files
        end
        wow.reset()
        ns = wow.load()
        wow.parseToc = parse
        wow.fire("ADDON_LOADED", wow.ADDON_NAME)
        assert.is_nil(ns.db)
        assert.is_truthy(table.concat(wow.printed, "\n"):find("Restart the game", 1, true))
        wow.fire("PLAYER_ENTERING_WORLD", true, false)
        assert.are.same({}, wow.errors)
    end)

    it("docs/problem-reports.md describes every field of the saved form", function()
        local doc = wow.readFile("docs/problem-reports.md")
        for _, field in ipairs({ "form", "addon", "list", "kind", "error", "place", "stack", "imbue", "stone", "hand",
            "lost", "action", "reason", "buff", "expected", "happened", "count", "first", "last", "game", "build",
            "class", "level", "on" }) do
            assert.is_truthy(doc:find("`" .. field .. "`", 1, true), field)
        end
        assert.is_truthy(doc:find("form " .. ns.Reports.FORM, 1, true))
    end)
end)
