-- Spec: #595
-- Buff mode that turned itself on for your own buffs (a self-buff, a weapon
-- buff, your food) doesn't end when you mount or take a flight path (the
-- owner, 9 Dec 2026): riding isn't "done" for its turn-off check, so it
-- stays on (the button hidden meanwhile, #589) and offers what's missing
-- once you dismount or land. Riding is never something to do for the
-- turn-on triggers, and the first pull and the timeout still end it.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local FORT, INNER_FIRE = 10938, 10952
local W, F = wow.WEAPON, wow.FOOD
local INNER_FIRE_MACRO = "/cast [@player,nodead] Inner Fire"
local OIL_MACRO = "/use item:20749\n/use 16"
local WOLF_MACRO = "/use item:2680"

describe("Buff mode while you ride (#595)", function()
    local ns, button

    -- A priest who knows Fortitude and Inner Fire, solo, wearing both, with
    -- buff mode off and only the missing-buff trigger on (#426). opts.weapon:
    -- weapon buffs on (wizard oil, one carried); opts.food: food buffs on
    -- (Spiced Wolf Meat, two carried), with Well Fed on you for 15 minutes.
    -- opts.noFort: Fortitude unknown, so only your self-buffs count.
    local function boot(opts)
        opts = opts or {}
        local db = { buffBack = { weaponBuffs = opts.weapon == true, weaponMain = opts.weapon and "wizardOil" or "none",
            weaponOff = "none", foodBuffs = opts.food == true, foodItem = opts.food and F.spicedWolfMeat or nil } }
        ns = wow.boot({ db = db, buffSelf = true, autoBuffMode = true, before = function(state)
            state.class = "PRIEST"
            state.knownSpells = { [FORT] = not opts.noFort or nil, [INNER_FIRE] = true }
            state.items = { [W.brilliantWizardOil] = 1, [F.spicedWolfMeat] = 2 }
            state.itemNames = { [W.brilliantWizardOil] = "Brilliant Wizard Oil", [F.spicedWolfMeat] = "Spiced Wolf Meat" }
            state.expirePlayerAuras = opts.food == true
            if opts.before then opts.before(state) end
        end })
        for _, field in ipairs({ "autoOnJoin", "autoOnDeath", "autoOnBuffed", "autoOnCampfire" }) do
            ns.db.buffBack[field] = false
        end
        for _, id in ipairs({ FORT, INNER_FIRE }) do
            wow.gainBuff({ spellId = id, sourceUnit = "player", duration = 1800, expirationTime = wow.now + 1800 })
        end
        if opts.food then
            wow.gainBuff({ spellId = 1248420, name = "Well Fed", duration = 900, expirationTime = wow.now + 900 })
        end
        button = ns.BuffButton.Frame()
        -- The login's look only notes what you wear.
        wow.advance(ns.BuffModeAuto.WATCH_SECONDS)
    end

    local function look() wow.advance(ns.BuffModeAuto.WATCH_SECONDS) end
    -- The click's macro as the button holds it now (no refresh of our own).
    local function macro() return button:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText) end
    local function refresh() ns.BuffButton.Refresh() end
    local function wear(id)
        wow.loseBuff(id)
        wow.gainBuff({ spellId = id, sourceUnit = "player", duration = 1800, expirationTime = wow.now + 1800 })
    end
    local function printedHas(fragment)
        for _, line in ipairs(wow.printed) do
            if line:find(fragment, 1, true) then return true end
        end
        return false
    end

    -- Solo, your Inner Fire fades: buff mode turns itself on and offers it.
    local function missingInnerFire()
        wow.loseBuff(INNER_FIRE)
        look()
        assert.is_true(ns.BuffMode.IsAuto(), "your Inner Fire turned it on")
        refresh()
        assert.are.equal(INNER_FIRE_MACRO, macro())
    end

    -- Ridden for a while (several button re-checks and looks, well under the
    -- timeout): buff mode is still on, the button hidden, and chat never
    -- said it went off.
    local function staysOnWhileRiding(what)
        wow.printed = {}
        local casts = #wow.casts
        refresh()
        for _ = 1, 6 do wow.advance(ns.BuffButton.RECHECK_SECONDS) end
        refresh()
        assert.is_true(ns.BuffMode.IsAuto(), what .. ": buff mode stays on")
        assert.is_false(button:IsShown(), what .. ": the button is hidden")
        assert.is_nil(macro(), what .. ": nothing armed")
        assert.is_false(printedHas("buff mode off"), what .. ": chat never said it went off")
        assert.are.equal(casts, #wow.casts, what .. ": nothing cast")
    end

    -- Off the mount or the flight path: the button's own re-check (no
    -- refresh here) offers what's missing within a few seconds.
    local function offeredAfter(expected, what)
        wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
        assert.is_true(ns.BuffMode.IsAuto(), what .. ": still on")
        assert.is_true(button:IsShown(), what .. ": the button is back")
        assert.are.equal(expected, macro(), what)
    end

    describe("your self-buff (white)", function()
        it("solo, missing Inner Fire, buff mode on by itself: mounting doesn't end it, and on dismounting "
            .. "Inner Fire is offered", function()
            boot()
            missingInnerFire()
            wow.mount()
            staysOnWhileRiding("mounted")
            wow.dismount()
            offeredAfter(INNER_FIRE_MACRO, "dismounted")
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal(INNER_FIRE, wow.casts[#wow.casts].id)
            refresh()
            assert.is_false(ns.BuffMode.IsOn(), "your Inner Fire is on: done, off")
            assert.is_true(printedHas("you have your buffs"))
        end)
    end)

    describe("flight paths, other mounts, weapon buffs and food (black)", function()
        it("on a flight path: it stays on, and on landing Inner Fire is offered", function()
            boot()
            missingInnerFire()
            wow.flightPath(true)
            staysOnWhileRiding("in flight")
            wow.flightPath(false)
            offeredAfter(INNER_FIRE_MACRO, "landed")
        end)

        it("on a flight path IsMounted() doesn't count: UnitOnTaxi alone holds it on", function()
            boot()
            missingInnerFire()
            wow.state.onTaxi = true
            staysOnWhileRiding("UnitOnTaxi alone")
            wow.state.onTaxi = false
            offeredAfter(INNER_FIRE_MACRO, "landed")
        end)

        it("on a mount IsMounted() doesn't count, held by its buff: it stays on, and on dismounting "
            .. "Inner Fire is offered", function()
            boot({ before = function(s) s.mountUncounted = true end })
            missingInnerFire()
            wow.mount()
            assert.is_false(_G.IsMounted(), "the game doesn't count this mount")
            staysOnWhileRiding("an uncounted mount")
            wow.dismount()
            offeredAfter(INNER_FIRE_MACRO, "dismounted")
        end)

        it("your weapon buff: once Inner Fire is on, the oil it still waits for waits through a ride", function()
            boot({ weapon = true })
            missingInnerFire()
            wow.pressKey("MOUSEWHEELUP")
            refresh()
            assert.is_true(ns.BuffMode.IsAuto(), "the oil is still missing")
            assert.are.equal(OIL_MACRO, macro())
            for _, ride in ipairs({ "mount", "flight" }) do
                if ride == "mount" then wow.mount() else wow.flightPath(true) end
                staysOnWhileRiding(ride)
                if ride == "mount" then wow.dismount() else wow.flightPath(false) end
                offeredAfter(OIL_MACRO, ride .. ": off it")
            end
            wow.press(button, "LeftButton")
            refresh()
            assert.is_false(ns.BuffMode.IsOn(), "oiled: done, off")
        end)

        it("your food: Well Fed ran out, buff mode on for it, waits through a ride", function()
            boot({ food = true })
            wow.advance(900)
            look()
            assert.is_true(ns.BuffMode.IsAuto(), "Well Fed ran out: on")
            refresh()
            assert.are.equal(WOLF_MACRO, macro())
            for _, ride in ipairs({ "mount", "flight" }) do
                if ride == "mount" then wow.mount() else wow.flightPath(true) end
                staysOnWhileRiding(ride)
                if ride == "mount" then wow.dismount() else wow.flightPath(false) end
                offeredAfter(WOLF_MACRO, ride .. ": off it")
            end
        end)

        it("nothing left by the time you dismount: it ends then, saying so", function()
            boot()
            missingInnerFire()
            wow.mount()
            staysOnWhileRiding("mounted")
            -- Inner Fire comes back while you ride (in the simulated client's
            -- state only: nothing here casts it).
            wear(INNER_FIRE)
            staysOnWhileRiding("mounted, Inner Fire on")
            wow.dismount()
            wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
            assert.is_false(ns.BuffMode.IsOn(), "dismounted with nothing missing: off")
            assert.is_true(printedHas("you have your buffs"))
            assert.are.equal(0, #wow.casts)
        end)

        it("the first pull and the timeout still end it while you ride", function()
            boot()
            missingInnerFire()
            wow.mount()
            wow.enterCombat()
            assert.is_false(ns.BuffMode.IsOn(), "the pull, mounted")
            boot()
            missingInnerFire()
            wow.flightPath(true)
            wow.advance(ns.db.buffBack.autoOffMinutes * 60 + 1)
            assert.is_false(ns.BuffMode.IsOn(), "the timeout, in flight")
        end)

        it("riding never turns it on: Inner Fire fading while you ride turns nothing on", function()
            for _, ride in ipairs({ "mount", "flight", "uncounted" }) do
                boot({ before = function(s) s.mountUncounted = ride == "uncounted" end })
                if ride == "flight" then wow.flightPath(true) else wow.mount() end
                wow.loseBuff(INNER_FIRE)
                for _ = 1, 4 do look() end
                refresh()
                assert.is_false(ns.BuffMode.IsOn(), ride .. ": nothing turns on")
                assert.are.equal(0, #wow.casts)
            end
        end)

        it("buff mode you turned on yourself stays on through a ride, as before", function()
            boot()
            _G.SlashCmdList.FRIENDLYFOREVER("buffmode on")
            assert.is_true(ns.BuffMode.IsOn())
            assert.is_false(ns.BuffMode.IsAuto())
            wow.mount()
            wow.advance(ns.db.buffBack.autoOffMinutes * 60 + 1)
            refresh()
            assert.is_true(ns.BuffMode.IsOn())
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

        it("mounting never ends buff mode that's waiting for your own buffs, and never turns it on", function()
            local reached = { heldOn = 0, offeredOnLanding = 0, endedOnFoot = 0, timedOut = 0, ridesNotOn = 0 }
            for _, seed in ipairs({ 5, 23, 101, 595, 2026, 31337 }) do
                random.seed(seed)
                -- Fortitude unknown: its running low over the storm's long
                -- clock would rightly turn buff mode on whether you ride or not.
                boot({ noFort = true, before = function(s) s.mountUncounted = seed % 2 == 0 end })
                -- The earliest buff mode can have come on: the start of the
                -- step it was first seen on in (a step may advance the clock).
                local onAt
                for step = 1, 400 do
                    local s = wow.state
                    local wasAuto, wasRiding, startedAt = ns.BuffMode.IsAuto(), riding(s), wow.now
                    local roll = random.random(1, 10)
                    if roll == 1 then wow.mount()
                    elseif roll == 2 then wow.flightPath(true)
                    elseif roll == 3 then wow.dismount(); wow.flightPath(false)
                    elseif roll == 4 then wow.loseBuff(INNER_FIRE)
                    elseif roll == 5 and not riding(s) then wear(INNER_FIRE)
                    elseif roll == 6 then s.mountUncounted = not s.mountUncounted
                    elseif roll <= 8 then wow.advance(random.random(1, 30))
                    else refresh()
                    end
                    local nowAuto, nowRiding = ns.BuffMode.IsAuto(), riding(s)
                    local at = "seed " .. seed .. " step " .. step
                    if not wasAuto and nowAuto then onAt = startedAt end
                    -- Never on while you ride: a step ridden from start to end turns nothing on.
                    if wasRiding and nowRiding and not wasAuto then
                        assert.is_false(nowAuto, at .. ": turned on while riding")
                        reached.ridesNotOn = reached.ridesNotOn + 1
                    end
                    if wasAuto and not nowAuto then
                        local timedOut = onAt ~= nil and wow.now - onAt >= ns.db.buffBack.autoOffMinutes * 60
                        if timedOut then
                            reached.timedOut = reached.timedOut + 1
                        else
                            -- Ended without the timeout: only on foot, with your Inner Fire on you.
                            assert.is_false(nowRiding, at .. ": ended while riding")
                            assert.is_true(wearing(s, INNER_FIRE), at .. ": ended with Inner Fire missing")
                            reached.endedOnFoot = reached.endedOnFoot + 1
                        end
                    elseif wasAuto and nowAuto and nowRiding then
                        reached.heldOn = reached.heldOn + 1
                    end
                    -- On foot, on and missing Inner Fire: the button's re-check offers it.
                    if nowAuto and not nowRiding and not wearing(s, INNER_FIRE) then
                        wow.advance(ns.BuffButton.RECHECK_SECONDS + 1)
                        if ns.BuffMode.IsAuto() then
                            assert.are.equal(INNER_FIRE_MACRO, macro(), at .. ": on foot, Inner Fire not offered")
                            if wasRiding then reached.offeredOnLanding = reached.offeredOnLanding + 1 end
                        end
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
