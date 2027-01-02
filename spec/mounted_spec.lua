-- Spec: #589, #594
-- While you're mounted or on a flight path, the buff button offers nothing
-- that would take you off your mount: no favour, no group buff, none of your
-- own, no request, no passer-by, no shift back into your form. Buff mode's
-- key presses nothing, and the button isn't shown at all, in buff mode too,
-- as in a capital city (the owner, #589); /friendly status says why. Offers
-- and the button come back as soon as you dismount or land. Mounted is read three ways (Util.Riding): IsMounted(),
-- UnitOnTaxi, and a mount's buff on you, for a mount IsMounted() doesn't
-- count. Only a plain yes counts: "if you can't get IsMounted() then you
-- aren't mounted" (the owner, 9 Dec 2026, #589), and UnitOnTaxi the same.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local MOTW, MOTW_1, THORNS = 9885, 1126, 467
local INTELLECT = 10157
local CAT = 768

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

describe("No offers while you're mounted (#589)", function()
    local ns, button

    -- A druid who knows Mark of the Wild and Thorns, solo, offering your own
    -- buffs (#329), in buff mode unless opts.noMode.
    local function boot(opts)
        opts = opts or {}
        ns = wow.boot({ db = opts.db, buffSelf = true, before = function(state)
            state.class = "DRUID"
            state.knownSpells = { [MOTW_1] = true, [MOTW] = true, [THORNS] = true, [CAT] = true }
            if opts.before then opts.before(state) end
        end })
        button = ns.BuffButton.Frame()
        if not opts.noMode then slash("buffmode on") end
    end

    local A = function() return ns.BuffButton.SECURE_ATTRIBUTE end
    local function clickMacro() return button:GetAttribute(A().leftButtonMacroText) end
    local function keyMacro() return button:GetAttribute(A().keyMacroText) end
    local function refresh() ns.BuffButton.Refresh() end
    local function listShown()
        local list = _G[ns.BuffList.FRAME_NAME]
        return list ~= nil and list:IsShown()
    end

    -- A stranger on a nameplate.
    local function stranger(token, name, class)
        wow.addUnit(token, { name = name, surname = "Stone", class = class or "WARRIOR", id = name .. "-Stone",
            auras = {} })
    end

    -- Bob buffed you: you owe him a favour (buff back).
    local function owed()
        stranger("nameplate1", "Bob")
        wow.gainBuff({ sourceUnit = "nameplate1", name = "Arcane Intellect", spellId = INTELLECT })
    end

    -- A party with Ann and Cid, who lack your buffs.
    local function party()
        wow.setGroup("party", { "Ann-Vale", "Cid-Rock" })
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.advance(0)
    end

    -- Every kind of offer at once: a favour, your group, your own, a
    -- request in chat and a passer-by.
    local function everything()
        owed()
        party()
        ns.Requests.SetEnabled(true)
        stranger("nameplate2", "Dee", "PRIEST")
        wow.whisper("thorns pls", "Dee-Stone")
        ns.db.buffBack.passersBy = true
        stranger("nameplate3", "Eve", "ROGUE")
        refresh()
    end

    -- Nothing armed, after a fresh look: no macro for a click or the key.
    local function nothingArmed()
        refresh()
        return clickMacro() == nil and keyMacro() == nil
    end

    -- Riding (#589, the owner): no button at all, buff mode or not, no list,
    -- and /friendly status says why.
    local function hiddenFor(why)
        assert.is_false(button:IsShown(), why .. ": the button is hidden")
        assert.is_false(listShown(), why .. ": no list of offers")
        local status = table.concat(ns.BuffButton.StatusLines(), "\n")
        assert.is_truthy(status:find("not armed: " .. why, 1, true), status)
        return true
    end

    -- Press with the key and with a click: what they cast.
    local function pressBoth()
        local before = #wow.casts
        wow.pressKey("MOUSEWHEELUP")
        wow.press(button)
        return #wow.casts - before
    end

    describe("mounted (white)", function()
        it("offers no one anything (a favour, your group, your own buffs, a request, a passer-by), "
            .. "the key and a click press nothing, and the button says why", function()
            boot()
            everything()
            assert.is_truthy(clickMacro(), "dismounted, the button offers a buff")
            wow.mount()
            assert.is_true(nothingArmed())
            assert.is_true(hiddenFor("you're mounted"))
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions, "no macro line ran while you were mounted")
            assert.are.equal(wow.BROWN_HORSE, wow.state.riding, "still on your mount")
            assert.is_true(ns.BuffMode.IsOn(), "buff mode stays on, its key doing nothing")
        end)

        it("offers your own Thorns and Mark of the Wild on yourself nothing while mounted, solo and in a group "
            .. "(the owner's report)", function()
            for _, grouped in ipairs({ false, true }) do
                boot()
                if grouped then party() end
                refresh()
                assert.matches("^/cast %[@player,nodead%] ", clickMacro(), "dismounted: your own buff first")
                wow.mount()
                assert.is_true(nothingArmed(), grouped and "in a group" or "solo")
                assert.are.equal(0, pressBoth())
                assert.are.same({}, wow.ridingActions)
            end
        end)

        it("offers a favour nothing outside buff mode too: the button hides, and a click casts nothing", function()
            boot({ noMode = true })
            owed()
            refresh()
            assert.is_true(button:IsShown())
            wow.mount()
            assert.is_true(nothingArmed())
            assert.is_false(button:IsShown())
            wow.press(button)
            assert.are.equal(0, #wow.casts)
            assert.are.same({}, wow.ridingActions)
            assert.is_truthy(table.concat(ns.BuffButton.StatusLines(), "\n"):find("not armed: you're mounted", 1, true))
        end)

        it("on a flight path counts as mounted: nothing offered, the button says so, and offers come back "
            .. "on landing", function()
            boot()
            everything()
            wow.flightPath(true)
            assert.is_true(_G.IsMounted(), "IsMounted() is true in flight (the owner, in game)")
            assert.is_true(nothingArmed())
            assert.is_true(hiddenFor("you're on a flight path"))
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
            wow.flightPath(false)
            refresh()
            assert.is_truthy(clickMacro(), "offers come back once you land")
        end)

        it("a buff of yours running out in flight offers nothing until you land (the owner's report)", function()
            boot()
            wow.gainBuff({ spellId = MOTW, sourceUnit = "player" })
            wow.gainBuff({ spellId = THORNS, sourceUnit = "player" })
            refresh()
            assert.is_nil(clickMacro(), "you have your buffs")
            wow.flightPath(true)
            wow.loseBuff(THORNS)
            wow.advance(30)
            assert.is_true(nothingArmed())
            assert.is_true(hiddenFor("you're on a flight path"))
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
            wow.flightPath(false)
            refresh()
            assert.matches("Thorns", clickMacro() or "", 1, true)
        end)

        it("offers come back as soon as you dismount, and the next press buffs", function()
            boot()
            everything()
            wow.mount()
            assert.is_true(nothingArmed())
            wow.dismount()
            refresh()
            assert.is_truthy(clickMacro())
            assert.is_true(button:IsShown(), "back once you dismount")
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal(1, #wow.casts)
            assert.are.same({}, wow.ridingActions)
        end)

        it("a press while mounted reads afresh: a button armed before you mounted casts nothing", function()
            boot()
            everything()
            assert.is_truthy(clickMacro())
            -- Mounted with no refresh since: the press itself re-arms first.
            wow.state.mounted = true
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
        end)

        it("holds the shift back into your form too, until you dismount", function()
            boot({ db = { buffBack = { fastCastInForm = true } }, before = function(s)
                s.form, s.formSpell = wow.FORM_STANCE[CAT], CAT
            end })
            party()
            refresh()
            -- Buff Ann, Cid and yourself out of Cat Form, wearing each buff.
            for _ = 1, 12 do
                local text = clickMacro() or ""
                if text == "" or text:find("^/cast !") then break end
                wow.pressKey("MOUSEWHEELUP")
                local cast = wow.casts[#wow.casts]
                for _, token in ipairs({ "party1", "party2" }) do
                    local u = wow.state.units[token]
                    if u and cast and u.id == cast.target then wow.wearBuff(token, cast.id, { source = "player" }) end
                end
                if cast and cast.target == "Me" then wow.gainBuff({ spellId = cast.id, sourceUnit = "player" }) end
                refresh()
            end
            assert.matches("^/cast !Cat Form", clickMacro() or "", "the shift back waits")
            wow.mount()
            assert.is_true(nothingArmed())
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
            wow.dismount()
            refresh()
            assert.matches("^/cast !Cat Form", clickMacro() or "", "back once you dismount")
        end)

        it("hides in buff mode too, and comes back on the re-check after you dismount or land, "
            .. "with no event of its own", function()
            boot()
            everything()
            assert.is_true(button:IsShown())
            -- Ridden with no event at all: the re-check hides it.
            wow.state.mounted = true
            wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
            assert.is_true(hiddenFor("you're mounted"))
            assert.is_true(ns.BuffMode.IsOn(), "buff mode stays on while you ride")
            wow.state.mounted = false
            wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
            assert.is_true(button:IsShown(), "back on the re-check")
            assert.is_truthy(clickMacro())
            wow.state.onTaxi, wow.state.mounted = true, true
            wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
            assert.is_true(hiddenFor("you're on a flight path"))
            wow.state.onTaxi, wow.state.mounted = false, false
            wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
            assert.is_true(button:IsShown(), "back once you land")
        end)

        it("the game's mount and control events hide it and bring it back at once", function()
            boot()
            everything()
            for _, case in ipairs({
                { "PLAYER_MOUNT_DISPLAY_CHANGED", "mounted", "you're mounted" },
                { "PLAYER_CONTROL_LOST", "onTaxi", "you're on a flight path", "PLAYER_CONTROL_GAINED" },
            }) do
                assert.is_true(button:IsShown(), case[1])
                wow.state[case[2]] = true
                wow.fire(case[1])
                wow.advance(0)
                assert.is_true(hiddenFor(case[3]))
                wow.state[case[2]] = false
                wow.fire(case[4] or case[1])
                wow.advance(0)
                assert.is_true(button:IsShown(), case[1] .. ": back")
            end
        end)

        -- #594: which of these fire, and when, isn't known on Forever; in
        -- retail UnitOnTaxi still says no as PLAYER_CONTROL_LOST fires at
        -- takeoff, and may still say yes at PLAYER_CONTROL_GAINED.
        it("an event that comes before the game's answer changes: a press before the next look casts nothing, and the "
            .. "re-check hides it, and brings it back (#594)", function()
            boot()
            everything()
            for _, case in ipairs({
                { "onTaxi", "you're on a flight path", "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED" },
                { "mounted", "you're mounted", "PLAYER_MOUNT_DISPLAY_CHANGED", "PLAYER_MOUNT_DISPLAY_CHANGED" },
            }) do
                wow.fire(case[3]) -- still on foot, as the game tells it
                wow.advance(0)
                assert.is_true(button:IsShown(), case[1])
                wow.state[case[1]] = true
                assert.are.equal(0, pressBoth(), case[1] .. ": a press before the re-check casts nothing")
                wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
                assert.is_true(hiddenFor(case[2]))
                wow.fire(case[4]) -- still riding, as the game tells it
                wow.advance(0)
                assert.is_true(hiddenFor(case[2]))
                wow.state[case[1]] = false
                wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
                assert.is_true(button:IsShown(), case[1] .. ": back on the re-check")
                assert.is_truthy(clickMacro())
            end
        end)

        it("hides while a result line is showing, and stays hidden through a fight while you ride", function()
            boot()
            -- Your own buffs on, so Bob's favour is all there is to press.
            wow.gainBuff({ spellId = MOTW, sourceUnit = "player" })
            wow.gainBuff({ spellId = THORNS, sourceUnit = "player" })
            owed()
            refresh()
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal("Bob-Stone", wow.casts[1].target)
            wow.advance(1)
            refresh()
            -- A result shows only while the button offers no one else
            -- (#461), so nothing else waits here: the result alone keeps
            -- the button up on foot.
            assert.are_not.equal("", button.result:GetText(), "a result line is showing")
            assert.is_true(button:IsShown(), "on foot, the result keeps the button up")
            wow.mount()
            refresh()
            assert.is_true(nothingArmed())
            assert.is_true(hiddenFor("you're mounted"))
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
            wow.enterCombat()
            assert.is_false(button:IsShown())
            wow.leaveCombat()
            refresh()
            assert.is_true(hiddenFor("you're mounted"))
            wow.dismount()
            refresh()
            assert.is_true(button:IsShown(), "back once you dismount, the result still showing")
        end)

        it("if you can't get IsMounted() you aren't mounted (the owner): on foot with IsMounted() and UnitOnTaxi "
            .. "unreadable, every offer stands and a press casts", function()
            boot()
            everything()
            wow.state.selfSecrets.mounted, wow.state.selfSecrets.taxi = true, true
            assert.is_nil(ns.Util.Riding())
            refresh()
            assert.is_truthy(clickMacro(), "offered as on foot")
            assert.is_true(button:IsShown())
            assert.is_nil(button.subtitle:GetText():find("can't tell whether you're", 1, true))
            assert.is_true(pressBoth() > 0, "a press casts")
            assert.are.same({}, wow.ridingActions)
        end)

        it("leaves a druid's Travel Form and a shaman's Ghost Wolf to their own rules: they aren't mounts", function()
            boot()
            owed()
            wow.setForm(wow.FORM_STANCE[wow.TRAVEL_FORM], wow.TRAVEL_FORM)
            assert.is_nil(ns.Util.Riding())
            refresh()
            assert.is_truthy(clickMacro(), "Travel Form: offered as before")
            local shaman = wow.boot({ before = function(s) s.class = "SHAMAN" end })
            wow.setGhostWolf(true)
            assert.is_nil(shaman.Util.Riding(), "Ghost Wolf, its aura on you: not a mount")
        end)
    end)

    describe("unreadable (black)", function()
        -- What can't be read says nothing (the owner, #589): on foot, each of
        -- these leaves every offer standing.
        local CASES = {
            { "IsMounted() a secret", function(s) s.selfSecrets.mounted = true end },
            { "IsMounted() fails", function() _G.IsMounted = function() error("no") end end },
            { "IsMounted() missing", function() _G.IsMounted = nil end },
            { "IsMounted() junk", function() _G.IsMounted = function() return 1 end end },
            { "UnitOnTaxi a secret", function(s) s.selfSecrets.taxi = true end },
            { "UnitOnTaxi fails", function() _G.UnitOnTaxi = function() error("no") end end },
            { "UnitOnTaxi missing", function() _G.UnitOnTaxi = nil end },
            { "UnitOnTaxi junk", function() _G.UnitOnTaxi = function() return 1 end end },
        }
        for _, case in ipairs(CASES) do
            it(case[1] .. ": you aren't riding, so the offers stand, the button never says it can't tell, "
                .. "and a press casts", function()
                boot()
                everything()
                local before = clickMacro()
                assert.is_truthy(before, "readable, the button offers a buff")
                case[2](wow.state)
                assert.is_nil(ns.Util.Riding())
                refresh()
                assert.are.equal(before, clickMacro(), "the same offer as when it could be read")
                assert.is_truthy(keyMacro())
                assert.is_true(button:IsShown())
                assert.is_nil(button.subtitle:GetText():find("mounted", 1, true))
                assert.is_nil(button.subtitle:GetText():find("flight path", 1, true))
                assert.is_nil(button.subtitle:GetText():find("can't tell", 1, true))
                local casts = #wow.casts
                wow.press(button)
                assert.are.equal(casts + 1, #wow.casts, "the press casts")
            end)
        end

        -- Riding still holds every offer back when any other signal says so.
        it("mounted with IsMounted() unreadable: the mount's buff on you still holds every offer back", function()
            boot()
            everything()
            wow.mount()
            wow.state.selfSecrets.mounted = true
            assert.is_true(nothingArmed())
            assert.is_true(hiddenFor("you're mounted"))
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
        end)

        it("in flight with IsMounted() unreadable: UnitOnTaxi alone holds every offer back", function()
            boot()
            everything()
            wow.flightPath(true)
            wow.state.selfSecrets.mounted = true
            assert.is_true(nothingArmed())
            assert.is_true(hiddenFor("you're on a flight path"))
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
        end)

        it("a flight path IsMounted() doesn't count: UnitOnTaxi alone still holds every offer back", function()
            boot()
            everything()
            wow.state.onTaxi = true -- IsMounted() stays false
            assert.is_true(nothingArmed())
            assert.is_true(hiddenFor("you're on a flight path"))
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
        end)

        it("in flight with UnitOnTaxi unreadable: IsMounted() alone holds every offer back", function()
            boot()
            everything()
            wow.flightPath(true)
            wow.state.selfSecrets.taxi = true
            assert.is_true(nothingArmed())
            assert.is_true(hiddenFor("you're mounted"))
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
        end)

        -- The mount's buff only adds a yes (#589): buffs that can't be read
        -- keep the rules they have elsewhere (#466), and IsMounted() decides.
        local UNREADABLE = {
            { "your buffs restricted", function(s) s.aurasRestricted = true end },
            { "a buff's spell a secret", function(s)
                s.playerAuras[#s.playerAuras + 1] = { isHelpful = true, spellId = wow.secret(MOTW) }
            end },
            { "a buff that isn't a table", function()
                local api = _G.C_UnitAuras.GetAuraDataByIndex
                _G.C_UnitAuras.GetAuraDataByIndex = function(unit, i, f)
                    if unit == "player" and i == 1 then return 7 end
                    return api(unit, i, f)
                end
            end },
            { "a buff that is itself a secret", function()
                local api = _G.C_UnitAuras.GetAuraDataByIndex
                _G.C_UnitAuras.GetAuraDataByIndex = function(unit, i, f)
                    if unit == "player" and i == 1 then return wow.secret({ isHelpful = true, spellId = MOTW }) end
                    return api(unit, i, f)
                end
            end },
            { "more buffs than are looked through", function(s)
                for i = 1, ns.Offers.MAX_AURAS + 1 do
                    s.playerAuras[#s.playerAuras + 1] = { isHelpful = true, spellId = 100000 + i }
                end
            end },
            { "GetMountFromSpell fails", function(s)
                wow.gainBuff({ spellId = THORNS, sourceUnit = "player" })
                s.mountJournalError = true
            end },
            { "GetMountFromSpell a secret, for a mount IsMounted() doesn't count", function(s)
                wow.mount()
                s.mounted = false
                s.selfSecrets.mountJournal = true
            end },
            { "GetMountFromSpell junk", function()
                wow.gainBuff({ spellId = THORNS, sourceUnit = "player" })
                _G.C_MountJournal.GetMountFromSpell = function() return "Brown Horse" end
            end },
            { "C_MountJournal missing", function() _G.C_MountJournal = nil end },
        }
        for _, case in ipairs(UNREADABLE) do
            it(case[1] .. ", IsMounted() false: the buff adds nothing, and a favour is offered as usual; "
                .. "IsMounted() unreadable too: still offered", function()
                boot({ noMode = true })
                owed()
                case[2](wow.state)
                assert.is_nil(ns.Util.Riding())
                refresh()
                assert.is_truthy(clickMacro(), "IsMounted() says no: the favour stands")
                wow.state.selfSecrets.mounted = true
                assert.is_nil(ns.Util.Riding(), "nothing readable says you're riding")
                refresh()
                assert.is_truthy(clickMacro(), "IsMounted() unreadable: the favour still stands")
            end)
        end

        it("a mount's buff among unreadable ones still counts, wherever it is in the list", function()
            boot({ before = function(s) s.mountUncounted = true end })
            everything()
            wow.state.playerAuras[#wow.state.playerAuras + 1] = { isHelpful = true, spellId = wow.secret(MOTW) }
            wow.mount()
            assert.is_true(nothingArmed())
            assert.is_true(hiddenFor("you're mounted"))
        end)

        it("on a mount IsMounted() reads false on, its buff still holds every offer back", function()
            boot({ before = function(s) s.mountUncounted = true end })
            everything()
            wow.mount()
            assert.is_false(_G.IsMounted(), "the game doesn't count this mount")
            assert.are.equal("you're mounted", ns.Util.Riding())
            assert.is_true(nothingArmed())
            assert.is_true(hiddenFor("you're mounted"))
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
            wow.dismount()
            refresh()
            assert.is_truthy(clickMacro(), "offers come back once you dismount")
        end)

        it("a buff that isn't a mount's is no reason: your Thorns on you, offers as usual", function()
            boot()
            owed()
            wow.gainBuff({ spellId = THORNS, sourceUnit = "player" })
            assert.is_nil(ns.Util.Riding())
            refresh()
            assert.is_truthy(clickMacro())
        end)
    end)

    describe("chaos (red)", function()
        local SEEDS = { 3, 17, 42, 58, 77, 101, 589 }
        for _, seed in ipairs(SEEDS) do
            it("seed " .. seed .. ": mounting, dismounting, flight paths, group changes and presses never cast "
                .. "while the game says you're riding, and offers come back after", function()
                random.seed(seed)
                local rnd = random
                boot({ before = function(s) s.mountUncounted = rnd.random(1, 2) == 1 end })
                owed()
                ns.db.buffBack.passersBy = true
                stranger("nameplate3", "Eve", "ROGUE")
                local names = { "Ann-Vale", "Cid-Rock", "Gus-Hill", "Ivy-Moss" }
                -- Reach (#591's testing review): presses made while riding
                -- with something there to offer, by how you ride, all read
                -- from the client's own state: Bob's favour not yet cast,
                -- or you or a party member without Mark of the Wild or Thorns.
                -- unreadable: riding, but nothing the game will say tells
                -- you so (the owner's rule, #589: then you aren't riding).
                local reach = { mount = 0, flight = 0, taxiOnly = 0, unreadable = 0 }
                -- Whether the game says you're riding, from the client's own
                -- state: a flight path or a mount it answers plainly, or a
                -- mount's buff on you (its spell always readable here).
                local function told()
                    local s = wow.state
                    return (s.onTaxi and not s.selfSecrets.taxi) or (s.mounted and not s.selfSecrets.mounted)
                        or s.riding ~= nil
                end
                local function wears(auras, ids)
                    for _, a in ipairs(auras) do
                        local id = type(a) == "table" and a.spellId or a
                        if ids[id] then return true end
                    end
                    return false
                end
                local function somethingToOffer()
                    local paid = false
                    for _, c in ipairs(wow.casts) do if c.target == "Bob-Stone" and not c.failed then paid = true end end
                    if not paid then return true end
                    if not wears(wow.state.playerAuras, { [MOTW] = true, [MOTW_1] = true })
                        or not wears(wow.state.playerAuras, { [THORNS] = true }) then return true end
                    for token, u in pairs(wow.state.units) do
                        if token:find("^party%d") and not wears(u.auras or {}, { [MOTW] = true, [MOTW_1] = true }) then
                            return true
                        end
                    end
                    return false
                end
                local function noteReach()
                    if not somethingToOffer() then return end
                    local s = wow.state
                    if not told() then
                        if s.onTaxi then reach.unreadable = reach.unreadable + 1 end
                    elseif s.riding then reach.mount = reach.mount + 1
                    elseif s.onTaxi and s.mounted then reach.flight = reach.flight + 1
                    elseif s.onTaxi then reach.taxiOnly = reach.taxiOnly + 1 end
                end
                -- A press: while the game says you're riding, no macro line
                -- may run, checked against the client's own record of every
                -- line it ran while you rode, never the addon.
                local function pressChecked(fn)
                    noteReach()
                    local tellsRiding, before = told() and true or false, #wow.ridingActions
                    -- Riding exactly when the game says so: what it won't say is no.
                    assert.are.equal(tellsRiding, ns.Util.Riding() ~= nil, "seed " .. seed .. ": riding as told")
                    fn()
                    if tellsRiding then
                        assert.are.equal(before, #wow.ridingActions, "seed " .. seed .. ": a macro ran while you rode")
                    end
                end
                for _ = 1, 300 do
                    local roll = rnd.random(1, 10)
                    if roll == 1 then
                        if wow.state.riding then wow.dismount() else wow.mount() end
                    elseif roll == 2 then
                        -- A flight path as the game reports it, or UnitOnTaxi alone.
                        if rnd.random(1, 3) == 1 then
                            wow.state.onTaxi = not wow.state.onTaxi
                        else
                            wow.flightPath(not wow.state.onTaxi)
                        end
                    elseif roll == 3 then
                        local n = rnd.random(0, #names)
                        local group = {}
                        for i = 1, n do group[i] = names[i] end
                        wow.setGroup(n > 0 and "party" or nil, group)
                        wow.fire("GROUP_ROSTER_UPDATE")
                    elseif roll == 4 then
                        wow.state.selfSecrets.mounted = rnd.random(1, 4) == 1
                        wow.state.selfSecrets.taxi = rnd.random(1, 4) == 1
                    elseif roll == 5 then
                        wow.advance(rnd.random(1, 6))
                    elseif roll == 6 then
                        pressChecked(function() wow.press(button) end)
                    else
                        pressChecked(function()
                            wow.pressKey(rnd.random(1, 2) == 1 and "MOUSEWHEELUP" or "MOUSEWHEELDOWN")
                        end)
                    end
                end
                local setup = wow.state.mountUncounted and "a mount IsMounted() doesn't count" or "a mount"
                assert.is_true(reach.mount > 0, "seed " .. seed .. ": never pressed on " .. setup)
                assert.is_true(reach.flight > 0, "seed " .. seed .. ": never pressed on a flight path")
                assert.is_true(reach.taxiOnly > 0, "seed " .. seed .. ": never pressed with UnitOnTaxi alone")
                assert.is_true(reach.unreadable > 0, "seed " .. seed .. ": never pressed in flight unreadable")
                -- Heals itself: down, landed, readable, offers come back.
                wow.dismount()
                wow.state.onTaxi = false
                wow.state.selfSecrets.mounted, wow.state.selfSecrets.taxi = false, false
                owed()
                refresh()
                assert.is_truthy(clickMacro(), "offers come back")
                local before = #wow.casts
                wow.pressKey("MOUSEWHEELUP")
                assert.are.equal(before + 1, #wow.casts)
            end)
        end
    end)
end)
