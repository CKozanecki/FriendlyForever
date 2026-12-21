-- Spec: #597, #612
-- While you're mounted or on a flight path (Util.Riding), the missing-buff
-- trigger (#272, #397, #426) doesn't turn buff mode on: a flight can last
-- 15 minutes, and buff mode would hold your key with the button hidden
-- (#589). A buff that goes missing or runs low during the ride counts as new
-- once you dismount or land, so buff mode turns on then and offers it (the
-- owner, 9 Dec 2026). The owner's later decisions the same day: no trigger
-- turns buff mode on while you ride (a stranger's buff, joining a group, a
-- campfire: skipped, not kept; thank-you chat still goes out), and buff mode
-- that's on hands its key back while you ride and lends it again once you
-- dismount or land.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local FORT, INNER_FIRE = 10938, 10952
local MOTW, MOTW_1 = 9885, 1126

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

local function printedHas(fragment)
    for _, line in ipairs(wow.printed) do
        if line:find(fragment, 1, true) then return true end
    end
    return false
end

-- The three ways to ride, and how to get off each: a mount IsMounted()
-- counts, a flight path, and a mount IsMounted() doesn't count (held by its
-- buff, #589).
local RIDES = {
    { name = "a mount", on = function() wow.mount() end, off = function() wow.dismount() end },
    { name = "a flight path", on = function() wow.flightPath(true) end, off = function() wow.flightPath(false) end },
    { name = "an uncounted mount", uncounted = true, on = function() wow.mount() end,
        off = function() wow.dismount() end },
}

describe("The missing-buff trigger waits while you ride (#597)", function()
    local ns, button

    -- A priest who knows Fortitude (and Inner Fire unless opts.noInnerFire),
    -- solo, wearing each for `duration` seconds (30 minutes unless said),
    -- with "Offer my own buffs when I'm not in a group" (#329) on, buff mode
    -- off and only the missing-buff trigger on. opts.left: seconds left on
    -- each (all of it unless said). opts.uncounted: a mount IsMounted()
    -- doesn't count.
    local function boot(opts)
        opts = opts or {}
        ns = wow.boot({ buffSelf = true, autoBuffMode = true, before = function(state)
            state.class = "PRIEST"
            state.knownSpells = { [FORT] = true, [INNER_FIRE] = not opts.noInnerFire or nil }
            state.mountUncounted = opts.uncounted == true
            if opts.before then opts.before(state) end
        end })
        for _, field in ipairs({ "autoOnJoin", "autoOnDeath", "autoOnBuffed", "autoOnCampfire" }) do
            ns.db.buffBack[field] = false
        end
        local duration = opts.duration or 1800
        for _, id in ipairs(opts.wearing or (opts.noInnerFire and { FORT } or { FORT, INNER_FIRE })) do
            wow.gainBuff({ spellId = id, sourceUnit = "player", duration = duration,
                expirationTime = wow.now + (opts.left or duration) })
        end
        button = ns.BuffButton.Frame()
        -- The login's look only notes what you wear.
        wow.advance(ns.BuffModeAuto.WATCH_SECONDS)
    end

    local function look() wow.advance(ns.BuffModeAuto.WATCH_SECONDS + 0.1) end

    -- The spell the button would cast on you now.
    local function armed()
        ns.BuffButton.Refresh()
        local text = button:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText)
        return text and text:match("^/cast %[@player,nodead%] ([^\n]+)$")
    end

    -- Several looks while riding (a flight's worth of them, well under the
    -- timeout): buff mode stays off, and nothing is cast.
    local function staysOffWhileRiding(what)
        for _ = 1, 12 do look() end
        ns.BuffButton.Refresh()
        assert.is_false(ns.BuffMode.IsOn(), what .. ": buff mode stays off")
        assert.is_nil(ns.BuffMode.LentKey(), what .. ": no key lent")
        assert.are.equal(0, #wow.casts, what .. ": nothing cast")
    end

    describe("solo, your own buffs (white)", function()
        it("your Fortitude fades in flight: buff mode stays off; on landing it turns on and offers Fortitude",
            function()
                boot()
                wow.flightPath(true)
                wow.loseBuff(FORT)
                staysOffWhileRiding("in flight")
                wow.printed = {}
                wow.flightPath(false)
                look()
                assert.is_true(ns.BuffMode.IsAuto(), "landed: on")
                assert.is_true(printedHas("you're missing your Power Word: Fortitude"))
                assert.are.equal("Power Word: Fortitude", armed())
                assert.are.equal(0, #wow.casts, "it never casts by itself")
            end)
    end)

    describe("each way to ride, running low, groups, other triggers (black)", function()
        for _, ride in ipairs(RIDES) do
            it(ride.name .. ": Fortitude fading turns nothing on until you're off, and then it does", function()
                boot({ uncounted = ride.uncounted })
                ride.on()
                assert.is_truthy(ns.Util.Riding(), "riding")
                wow.loseBuff(FORT)
                staysOffWhileRiding(ride.name)
                ride.off()
                assert.is_nil(ns.Util.Riding(), "off")
                look()
                assert.is_true(ns.BuffMode.IsAuto(), ride.name .. ": off it, on")
                assert.are.equal("Power Word: Fortitude", armed())
            end)
        end

        it("your Fortitude running low in flight turns nothing on; on landing it does", function()
            -- 6 minutes left of 30: low once it's under the Top up time (5 minutes).
            boot({ left = 360 })
            assert.is_false(ns.BuffMode.IsOn())
            wow.flightPath(true)
            wow.advance(90)
            staysOffWhileRiding("low in flight")
            wow.flightPath(false)
            look()
            assert.is_true(ns.BuffMode.IsAuto(), "landed: on")
            assert.is_true(printedHas("your Power Word: Fortitude is running low"))
        end)

        it("a self-buff fading in flight is the same: on landing, Inner Fire", function()
            boot()
            wow.flightPath(true)
            wow.loseBuff(INNER_FIRE)
            staysOffWhileRiding("in flight")
            wow.flightPath(false)
            look()
            assert.is_true(ns.BuffMode.IsAuto())
            assert.are.equal("Inner Fire", armed())
        end)

        it("Fortitude recast just before mounting, fading in flight: the ride's looks see the recast, so "
            .. "landing turns it on", function()
            boot()
            wow.loseBuff(FORT)
            look()
            assert.is_true(ns.BuffMode.IsAuto())
            slash("buffmode off")
            -- Recast, and onto the flight path before the next look on foot.
            wow.gainBuff({ spellId = FORT, sourceUnit = "player", duration = 1800, expirationTime = wow.now + 1800 })
            wow.flightPath(true)
            look()
            wow.loseBuff(FORT)
            staysOffWhileRiding("in flight")
            wow.flightPath(false)
            look()
            assert.is_true(ns.BuffMode.IsAuto(), "a new drop: on")
        end)

        it("logging in on a flight path with Fortitude already missing: landing only notes it, as a login's "
            .. "first look on foot does", function()
            boot({ wearing = { INNER_FIRE }, before = function(state) state.onTaxi, state.mounted = true, true end })
            staysOffWhileRiding("in flight after the login")
            wow.flightPath(false)
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn(), "missing since before the login: not new")
            wow.gainBuff({ spellId = FORT, sourceUnit = "player", duration = 1800, expirationTime = wow.now + 1800 })
            look()
            wow.loseBuff(FORT)
            look()
            assert.is_true(ns.BuffMode.IsAuto(), "a fresh drop on foot still counts")
        end)

        describe("a ride that starts with nothing noted (a login, a /reload, leaving a group)", function()
            local function inFlight(state) state.onTaxi, state.mounted = true, true end

            it("reloaded in flight, your Fortitude fades: landing turns it on", function()
                boot({ before = inFlight })
                wow.loseBuff(FORT)
                staysOffWhileRiding("in flight after the reload")
                wow.flightPath(false)
                look()
                assert.is_true(ns.BuffMode.IsAuto(), "landed: on")
                assert.is_true(printedHas("you're missing your Power Word: Fortitude"))
            end)

            it("reloaded in flight, your Inner Fire fades: a look in the ride saw it worn, so landing turns it on",
                function()
                    boot({ before = inFlight })
                    look()
                    wow.loseBuff(INNER_FIRE)
                    staysOffWhileRiding("in flight after the reload")
                    wow.flightPath(false)
                    look()
                    assert.is_true(ns.BuffMode.IsAuto(), "landed: on")
                    assert.are.equal("Inner Fire", armed())
                end)

            it("reloaded in flight without Inner Fire: missing all along, so landing only notes it", function()
                boot({ wearing = { FORT }, before = inFlight })
                staysOffWhileRiding("in flight after the reload")
                wow.flightPath(false)
                for _ = 1, 3 do look() end
                assert.is_false(ns.BuffMode.IsOn(), "missing since before the reload: not new")
                -- Noted on foot now: a fresh drop counts as ever.
                wow.gainBuff({ spellId = INNER_FIRE, sourceUnit = "player", duration = 1800,
                    expirationTime = wow.now + 1800 })
                look()
                wow.loseBuff(INNER_FIRE)
                look()
                assert.is_true(ns.BuffMode.IsAuto())
            end)

            it("leaving a group in a fight while mounted, the fight ends in the saddle with Fortitude gone: the "
                .. "look picks it, and the riding skip stops it", function()
                boot()
                ns.db.debug = true
                wow.setGroup("party", { "Ann-Vale" })
                wow.wearBuff("party1", FORT, { source = "player", duration = 1800 })
                wow.fire("GROUP_ROSTER_UPDATE")
                look()
                look()
                assert.is_false(ns.BuffMode.IsOn())
                wow.mount()
                wow.enterCombat()
                wow.setGroup(nil, {})
                wow.fire("GROUP_ROSTER_UPDATE")
                wow.loseBuff(FORT)
                wow.advance(3)
                -- The fight's end is the first look solo: nothing noted yet.
                wow.leaveCombat()
                assert.is_truthy(ns.Util.Riding())
                assert.is_false(ns.BuffMode.IsOn(), "the fight ended in the saddle: off")
                local reached = false
                for _, line in ipairs(ns.db.diagLog) do
                    if line:find("not turning on (the fight ended and you're missing your Power Word: Fortitude): "
                        .. "riding", 1, true) then reached = true end
                end
                assert.is_true(reached, "the look picked Fortitude as the fight ended, and TurnOn skipped it")
                staysOffWhileRiding("mounted after the fight")
            end)

            it("leaving a group while mounted, Inner Fire fades right after the next look: that look saw it worn",
                function()
                    boot()
                    wow.setGroup("party", { "Ann-Vale" })
                    wow.wearBuff("party1", FORT, { source = "player", duration = 1800 })
                    wow.fire("GROUP_ROSTER_UPDATE")
                    look()
                    wow.mount()
                    wow.setGroup(nil, {})
                    wow.fire("GROUP_ROSTER_UPDATE")
                    -- The first look solo, in the saddle: it notes, and sees Inner Fire.
                    look()
                    wow.loseBuff(INNER_FIRE)
                    wow.dismount()
                    look()
                    assert.is_true(ns.BuffMode.IsAuto(), "dismounted: on")
                    assert.are.equal("Inner Fire", armed())
                end)

            it("reloaded in flight without Inner Fire, a fight ends before the first look on foot: it turns on, "
                .. "as a fight's end does on foot", function()
                    boot({ wearing = { FORT }, before = inFlight })
                    wow.flightPath(false)
                    wow.enterCombat()
                    wow.leaveCombat()
                    assert.is_true(ns.BuffMode.IsAuto(), "the fight ended with Inner Fire missing")
                    assert.are.equal("Inner Fire", armed())
                end)

            describe("your food", function()
                local F = wow.FOOD
                -- A mage with food buffs on, carrying Spiced Wolf Meat, reloaded
                -- in flight; Well Fed on you if fed.
                local function bootFood(fed)
                    ns = wow.boot({ db = { buffBack = { foodBuffs = true, foodItem = F.spicedWolfMeat,
                        autoOnJoin = false, autoOnDeath = false, autoOnBuffed = false, autoOnCampfire = false } },
                        buffSelf = true, autoBuffMode = true, before = function(state)
                            state.class = "MAGE"
                            state.knownSpells = {}
                            state.items = { [F.spicedWolfMeat] = 2 }
                            state.itemNames = { [F.spicedWolfMeat] = "Spiced Wolf Meat" }
                            inFlight(state)
                            if fed then
                                state.playerAuras[#state.playerAuras + 1] = { isHelpful = true, spellId = 1248420,
                                    name = "Well Fed", duration = 900, expirationTime = wow.now + 900,
                                    auraInstanceID = 692001 }
                            end
                        end })
                    button = ns.BuffButton.Frame()
                    wow.advance(ns.BuffModeAuto.WATCH_SECONDS)
                end

                it("not Well Fed since before the reload: landing only notes it", function()
                    bootFood(false)
                    staysOffWhileRiding("in flight after the reload")
                    wow.flightPath(false)
                    for _ = 1, 3 do look() end
                    assert.is_false(ns.BuffMode.IsOn(), "missing since before the reload: not new")
                    -- Noted on foot now: a fresh fade counts as ever.
                    wow.gainBuff({ spellId = 1248420, name = "Well Fed", duration = 900, expirationTime = wow.now + 900 })
                    look()
                    for id in pairs(wow.WELL_FED) do wow.loseBuff(id) end
                    look()
                    assert.is_true(ns.BuffMode.IsAuto())
                end)

                it("Well Fed seen in the ride, then gone: landing turns it on", function()
                    bootFood(true)
                    look()
                    for id in pairs(wow.WELL_FED) do wow.loseBuff(id) end
                    staysOffWhileRiding("in flight, Well Fed gone")
                    wow.printed = {}
                    wow.flightPath(false)
                    look()
                    assert.is_true(ns.BuffMode.IsAuto(), "landed: on")
                    assert.is_true(printedHas("you're no longer Well Fed"))
                end)
            end)

            it("leaving a group while mounted, then your Fortitude fades: dismounting turns it on", function()
                boot()
                wow.setGroup("party", { "Ann-Vale" })
                wow.wearBuff("party1", FORT, { source = "player", duration = 1800 })
                wow.fire("GROUP_ROSTER_UPDATE")
                look()
                assert.is_false(ns.BuffMode.IsOn(), "Ann has your Fortitude")
                wow.mount()
                wow.setGroup(nil, {})
                wow.fire("GROUP_ROSTER_UPDATE")
                look()
                wow.loseBuff(FORT)
                staysOffWhileRiding("mounted, solo again")
                wow.dismount()
                look()
                assert.is_true(ns.BuffMode.IsAuto(), "dismounted: on")
                assert.is_true(printedHas("you're missing your Power Word: Fortitude"))
            end)
        end)

        it("a fight that ends while you're mounted turns nothing on; dismounting does", function()
            boot()
            wow.enterCombat()
            wow.loseBuff(FORT)
            wow.mount()
            wow.leaveCombat()
            staysOffWhileRiding("mounted after the fight")
            wow.dismount()
            look()
            assert.is_true(ns.BuffMode.IsAuto())
        end)

        it("a buff you turned buff mode off for stays dismissed through a ride", function()
            boot()
            wow.loseBuff(FORT)
            look()
            assert.is_true(ns.BuffMode.IsAuto())
            slash("buffmode off")
            wow.mount()
            staysOffWhileRiding("mounted")
            wow.dismount()
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn(), "the same drop you turned it off for")
        end)

        it("a buff you turn buff mode off for while riding stays dismissed after it", function()
            boot()
            wow.mount()
            wow.loseBuff(FORT)
            look()
            slash("buffmode on")
            slash("buffmode off")
            wow.dismount()
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn(), "you turned it off with Fortitude missing")
        end)

        describe("in a group", function()
            local function bootDruid()
                ns = wow.boot({ db = { buffBack = { autoOnJoin = false, autoOnDeath = false, autoOnBuffed = false,
                    autoOnCampfire = false } }, autoBuffMode = true, before = function(state)
                        state.class = "DRUID"
                        state.knownSpells = { [MOTW_1] = true, [MOTW] = true }
                    end })
                button = ns.BuffButton.Frame()
                wow.setGroup("party", { "Ann-Vale", "Cid-Rock" })
                for _, token in ipairs({ "party1", "party2" }) do
                    wow.wearBuff(token, MOTW, { source = "player", duration = 1800 })
                end
                wow.fire("GROUP_ROSTER_UPDATE")
                look()
                assert.is_false(ns.BuffMode.IsOn(), "everyone has your Mark")
            end

            for _, ride in ipairs(RIDES) do
                it(ride.name .. ": a member's Mark fading turns nothing on until you're off, and then it does",
                    function()
                        bootDruid()
                        wow.state.mountUncounted = ride.uncounted == true
                        ride.on()
                        wow.state.units.party1.auras = {}
                        staysOffWhileRiding(ride.name)
                        wow.printed = {}
                        ride.off()
                        look()
                        assert.is_true(ns.BuffMode.IsAuto(), ride.name .. ": off it, on")
                        assert.is_true(printedHas("(Ann Vale is missing your Mark of the Wild)"))
                    end)
            end

            it("a stranger's buff while you ride turns nothing on, and still thanks them; dismounting, Ann's "
                .. "missing Mark does", function()
                bootDruid()
                ns.db.buffBack.autoOnBuffed = true
                ns.db.buff.messages = { "Thanks, {name}!" }
                ns.db.buff.thankStyle = "whisper"
                wow.mount()
                wow.state.units.party1.auras = {}
                staysOffWhileRiding("mounted")
                wow.addUnit("nameplate1", { name = "Bob", surname = "Stone", class = "MAGE", id = "Bob-Stone" })
                wow.gainBuff({ sourceUnit = "nameplate1", name = "Arcane Intellect", spellId = 10157 })
                wow.advance(ns.db.buff.delay + 1)
                assert.is_false(ns.BuffMode.IsOn(), "a stranger's buff while you ride: off")
                assert.are.equal(1, #wow.sentTo("WHISPER"), "the thank-you still goes out")
                staysOffWhileRiding("mounted, thanked")
                wow.dismount()
                look()
                assert.is_true(ns.BuffMode.IsAuto(), "dismounted: on, for Ann's Mark")
            end)

            it("a campfire while you ride turns nothing on", function()
                bootDruid()
                ns.db.buffBack.autoOnCampfire = true
                wow.flightPath(true)
                wow.state.units.party1.auras = {}
                wow.gainBuff({ spellId = 1283391, name = "Campfire Nearby" })
                staysOffWhileRiding("in flight past a campfire")
                assert.is_false(printedHas("you're by a campfire"))
            end)
        end)

        it("joining while you ride, roster update after roster update: the skip is logged once", function()
            ns = wow.boot({ db = { buffBack = { autoOnMissing = false } }, autoBuffMode = true, before = function(state)
                state.class = "DRUID"
                state.knownSpells = { [MOTW_1] = true, [MOTW] = true }
            end })
            ns.db.debug = true
            wow.mount()
            wow.setGroup("party", { "Ann-Vale", "Cid-Rock" })
            wow.fire("GROUP_ROSTER_UPDATE")
            for _ = 1, 20 do
                wow.advance(3)
                wow.fire("GROUP_ROSTER_UPDATE")
            end
            assert.is_false(ns.BuffMode.IsOn())
            local function lines()
                local n = 0
                for _, line in ipairs(ns.db.diagLog) do
                    if line:find("): riding", 1, true) then n = n + 1 end
                end
                return n
            end
            assert.are.equal(1, lines())
            -- A stranger's buff: skipped in the saddle (logged), on foot it
            -- turns buff mode on; turned off, the same skip in the saddle
            -- later is a new one, logged again.
            local strangers = 0
            local function buffedByAStranger()
                strangers = strangers + 1
                local token, first = "nameplate" .. strangers, ({ "Bob", "Dan", "Eve" })[strangers]
                wow.addUnit(token, { name = first, surname = "Stone", class = "MAGE", id = first .. "-Stone" })
                wow.loseBuff(10157)
                wow.gainBuff({ sourceUnit = token, name = "Arcane Intellect", spellId = 10157 })
            end
            buffedByAStranger()
            assert.are.equal(2, lines())
            wow.dismount()
            buffedByAStranger()
            assert.is_true(ns.BuffMode.IsAuto(), "on foot, a stranger's buff turns it on")
            slash("buffmode off")
            wow.mount()
            buffedByAStranger()
            assert.is_false(ns.BuffMode.IsOn())
            assert.are.equal(3, lines())
        end)

        it("joining a group while you ride turns nothing on; once you're off, a member missing your Mark does",
            function()
                ns = wow.boot({ db = { buffBack = { autoOnDeath = false, autoOnBuffed = false, autoOnCampfire = false } },
                    autoBuffMode = true, before = function(state)
                        state.class = "DRUID"
                        state.knownSpells = { [MOTW_1] = true, [MOTW] = true }
                    end })
                button = ns.BuffButton.Frame()
                look()
                assert.is_true(ns.db.buffBack.autoOnJoin)
                wow.mount()
                wow.setGroup("party", { "Ann-Vale", "Cid-Rock" })
                wow.wearBuff("party2", MOTW, { source = "player", duration = 1800 })
                wow.fire("GROUP_ROSTER_UPDATE")
                staysOffWhileRiding("joined while mounted")
                assert.is_false(printedHas("you joined a group"))
                wow.dismount()
                look()
                assert.is_true(ns.BuffMode.IsAuto(), "dismounted: on")
                assert.is_true(printedHas("(Ann Vale is missing your Mark of the Wild)"))
            end)
    end)

    describe("the key while you ride (white, black)", function()
        local KEY = "MOUSEWHEELUP"

        for _, ride in ipairs(RIDES) do
            it(ride.name .. ": buff mode you turned on hands its key back, and lends it again once you're off, with "
                .. "no event of the game's", function()
                -- Inner Fire missing: something the key can cast (#612).
                boot({ uncounted = ride.uncounted, wearing = { FORT } })
                slash("buffmode on")
                assert.are.equal(KEY, ns.BuffMode.LentKey())
                -- Only the client's state: no event says you rode or got off.
                if ride.name == "a flight path" then
                    wow.state.onTaxi, wow.state.mounted = true, true
                else
                    wow.state.riding = wow.BROWN_HORSE
                    wow.state.mounted = not ride.uncounted
                    wow.state.playerAuras[#wow.state.playerAuras + 1] = { isHelpful = true,
                        isFromPlayerOrPlayerPet = true, spellId = wow.BROWN_HORSE, name = "Mount",
                        sourceUnit = "player", duration = 0, expirationTime = 0, auraInstanceID = 690001 }
                end
                wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
                assert.is_nil(ns.BuffMode.LentKey(), "riding: the key does its own job")
                -- The client's own binding, and a press of the wheel (#389's lesson).
                assert.is_nil(wow.state.overrides[KEY], "riding: no override in the client")
                local actions = #wow.keyActions
                wow.pressKey(KEY)
                assert.are.equal(actions + 1, #wow.keyActions, "the wheel did its own job")
                assert.is_true(ns.BuffMode.IsOn(), "buff mode stays on")
                assert.is_false(button:IsShown())
                assert.matches("does its own job until you dismount or land", ns.BuffMode.StatusLine(), 1, true)
                ride.off()
                wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
                assert.are.equal(KEY, ns.BuffMode.LentKey(), "off: lent again")
                assert.is_not_nil(wow.state.overrides[KEY], "off: the client's override is back")
                assert.is_true(ns.BuffMode.IsOn())
            end)
        end

        it("the game's dismount event lends the key at once, before the next re-check", function()
            boot({ wearing = { FORT } }) -- Inner Fire missing: the key can cast it (#612)
            slash("buffmode on")
            wow.mount()
            ns.BuffButton.Refresh()
            assert.is_nil(ns.BuffMode.LentKey())
            wow.state.riding, wow.state.mounted = nil, false
            for i = #wow.state.playerAuras, 1, -1 do
                if wow.state.playerAuras[i].spellId == wow.BROWN_HORSE then table.remove(wow.state.playerAuras, i) end
            end
            wow.fire("PLAYER_MOUNT_DISPLAY_CHANGED")
            wow.advance(0.1)
            assert.are.equal(KEY, ns.BuffMode.LentKey(), "lent on the event, not the re-check")
        end)

        it("buff mode turned on while you ride says the key comes once you're off", function()
            boot({ wearing = { FORT } }) -- Inner Fire missing: the key can cast it (#612)
            wow.mount()
            wow.printed = {}
            slash("buffmode on")
            assert.is_true(ns.BuffMode.IsOn())
            assert.is_nil(ns.BuffMode.LentKey())
            assert.is_true(printedHas("presses the buff button once you dismount or land"))
            wow.dismount()
            wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
            assert.are.equal(KEY, ns.BuffMode.LentKey())
        end)

        it("buff mode on by itself for Inner Fire (#595): the key goes back in flight, and is lent with Inner "
            .. "Fire offered on landing", function()
            boot()
            wow.loseBuff(INNER_FIRE)
            look()
            assert.is_true(ns.BuffMode.IsAuto())
            assert.are.equal(KEY, ns.BuffMode.LentKey())
            wow.flightPath(true)
            wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
            assert.is_nil(ns.BuffMode.LentKey())
            assert.is_true(ns.BuffMode.IsAuto(), "still on")
            wow.flightPath(false)
            wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
            assert.are.equal(KEY, ns.BuffMode.LentKey())
            assert.are.equal("Inner Fire", armed())
        end)
    end)

    describe("a storm of rides (red)", function()
        -- Riding, from the simulated client's own state: a mount (counted by
        -- IsMounted() or held by its buff) or a flight path.
        local function riding(s) return s.riding ~= nil or s.mounted == true or s.onTaxi == true end
        local function wearing(s, id)
            for _, aura in ipairs(s.playerAuras) do
                if aura.spellId == id then return true end
            end
            return false
        end

        it("riding never turns buff mode on through the missing-buff trigger, and a buff that faded during "
            .. "the ride and is still missing when you're off always does", function()
            local reached = { ridesNotOn = 0, onAtLanding = 0, timedOut = 0 }
            for _, seed in ipairs({ 7, 42, 597, 1009, 2026, 65537 }) do
                random.seed(seed)
                -- Fortitude for two hours at a time, so it never runs low in a
                -- storm: only a fade during a ride is a drop here.
                boot({ noInnerFire = true, duration = 7200, uncounted = seed % 2 == 0 })
                local fadedThisRide = false
                for step = 1, 300 do
                    local s = wow.state
                    local wasOn, wasRiding = ns.BuffMode.IsOn(), riding(s)
                    local roll = random.random(1, 9)
                    if roll == 1 then wow.mount()
                    elseif roll == 2 then wow.flightPath(true)
                    elseif roll == 3 then wow.dismount(); wow.flightPath(false)
                    elseif roll == 4 and riding(s) and wearing(s, FORT) then
                        wow.loseBuff(FORT)
                        fadedThisRide = true
                    elseif roll == 5 and not riding(s) then
                        wow.loseBuff(FORT)
                        wow.gainBuff({ spellId = FORT, sourceUnit = "player", duration = 7200,
                            expirationTime = wow.now + 7200 })
                        -- You stand a moment after casting: a look sees it.
                        look()
                    elseif roll == 6 then s.mountUncounted = not s.mountUncounted
                    elseif roll <= 8 then wow.advance(random.random(1, 30))
                    else ns.BuffButton.Refresh()
                    end
                    local nowRiding = riding(s)
                    local at = "seed " .. seed .. " step " .. step
                    if not wasRiding and nowRiding then fadedThisRide = false end
                    -- Ridden from start to end, off at the start: still off.
                    if wasRiding and nowRiding and not wasOn then
                        assert.is_false(ns.BuffMode.IsOn(), at .. ": turned on while riding")
                        reached.ridesNotOn = reached.ridesNotOn + 1
                    end
                    -- Off it, with Fortitude gone during the ride and still
                    -- missing: the next look turns buff mode on, and the button
                    -- offers Fortitude.
                    if wasRiding and not nowRiding and fadedThisRide and not wearing(s, FORT) then
                        look()
                        assert.is_true(ns.BuffMode.IsOn(), at .. ": off the ride, Fortitude missing, still off")
                        assert.are.equal("Power Word: Fortitude", armed(), at .. ": Fortitude not offered")
                        reached.onAtLanding = reached.onAtLanding + 1
                        fadedThisRide = false
                    end
                    if wasOn and not ns.BuffMode.IsOn() and not wearing(s, FORT) then
                        reached.timedOut = reached.timedOut + 1
                    end
                    assert.are.equal(0, #wow.casts, at .. ": nothing casts by itself")
                end
            end
            for key, count in pairs(reached) do
                assert.is_true(count > 0, "the storm never reached " .. key)
            end
        end)

        it("with every trigger on, riding never turns buff mode on and never leaves the key lent; on foot, buff "
            .. "mode that's on has it", function()
            local reached = { ridesNotOn = 0, keyBack = 0, keyLent = 0, keyIdle = 0, turnedOn = 0 }
            for _, seed in ipairs({ 3, 77, 597, 4242, 2026, 99991 }) do
                random.seed(seed)
                boot({ noInnerFire = true, duration = 7200, uncounted = seed % 2 == 1 })
                for _, field in ipairs({ "autoOnJoin", "autoOnBuffed", "autoOnCampfire" }) do
                    ns.db.buffBack[field] = true
                end
                wow.addUnit("nameplate1", { name = "Bob", surname = "Stone", class = "MAGE", id = "Bob-Stone" })
                for step = 1, 250 do
                    local s = wow.state
                    local wasOn, wasRiding = ns.BuffMode.IsOn(), riding(s)
                    local roll = random.random(1, 14)
                    local yours = false
                    if roll == 1 then wow.mount()
                    elseif roll == 2 then wow.flightPath(true)
                    elseif roll == 3 then wow.dismount(); wow.flightPath(false)
                    elseif roll == 4 then wow.loseBuff(FORT)
                    elseif roll == 5 and not riding(s) then
                        wow.loseBuff(FORT)
                        wow.gainBuff({ spellId = FORT, sourceUnit = "player", duration = 7200,
                            expirationTime = wow.now + 7200 })
                    elseif roll == 6 then
                        -- A stranger's buff, put up afresh.
                        wow.loseBuff(10157)
                        wow.gainBuff({ sourceUnit = "nameplate1", name = "Arcane Intellect", spellId = 10157 })
                    elseif roll == 7 then
                        wow.loseBuff(1283391)
                        wow.gainBuff({ spellId = 1283391, name = "Campfire Nearby" })
                    elseif roll == 8 then
                        -- Ann joins, without your Fortitude; or leaves.
                        if s.groupType then wow.setGroup(nil, {}) else wow.setGroup("party", { "Ann-Vale" }) end
                        wow.fire("GROUP_ROSTER_UPDATE")
                    elseif roll == 9 then
                        yours = true
                        slash(ns.BuffMode.IsOn() and "buffmode off" or "buffmode on")
                    elseif roll == 10 then s.mountUncounted = not s.mountUncounted
                    elseif roll <= 12 then wow.advance(random.random(1, 30))
                    else ns.BuffButton.Refresh()
                    end
                    local at = "seed " .. seed .. " step " .. step
                    local nowRiding = riding(s)
                    if not wasOn and ns.BuffMode.IsOn() and not yours then
                        assert.is_false(wasRiding and nowRiding, at .. ": a trigger turned it on while riding")
                        reached.turnedOn = reached.turnedOn + 1
                    end
                    if wasRiding and nowRiding and not wasOn and not yours then
                        reached.ridesNotOn = reached.ridesNotOn + 1
                    end
                    -- Within a re-check, the key matches: handed back while
                    -- riding, lent on foot while buff mode is on and the
                    -- button holds something the key can cast (#612), read
                    -- off the button's own action for it.
                    wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
                    if riding(s) then
                        assert.is_false(not wasOn and ns.BuffMode.IsOn() and not yours,
                            at .. ": turned on while riding, after the re-check")
                        assert.is_nil(ns.BuffMode.LentKey(), at .. ": the key lent while riding")
                        assert.is_nil(wow.state.overrides.MOUSEWHEELUP, at .. ": the client's override kept while riding")
                        if ns.BuffMode.IsOn() then reached.keyBack = reached.keyBack + 1 end
                    elseif ns.BuffMode.IsOn() and button:GetAttribute("*type-BuffModeKey") == "macro" then
                        assert.are.equal("MOUSEWHEELUP", ns.BuffMode.LentKey(), at .. ": on foot, the key not lent")
                        assert.is_not_nil(wow.state.overrides.MOUSEWHEELUP, at .. ": on foot, no override in the client")
                        reached.keyLent = reached.keyLent + 1
                    elseif ns.BuffMode.IsOn() then
                        assert.is_nil(ns.BuffMode.LentKey(), at .. ": on foot, the key lent with nothing to cast")
                        assert.is_nil(wow.state.overrides.MOUSEWHEELUP, at .. ": on foot, an override with nothing to cast")
                        reached.keyIdle = reached.keyIdle + 1
                    end
                    assert.are.equal(0, #wow.casts, at .. ": nothing casts by itself")
                end
            end
            for key, count in pairs(reached) do
                assert.is_true(count > 0, "the storm never reached " .. key)
            end
        end)
    end)
end)
