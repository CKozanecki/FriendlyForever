-- Spec: #594, #599, #600, #606, #614, #621, #622
-- The resurrect button (#606, the owner's decisions of 2026-12-10; first
-- #599's "Resurrect with buff button"): off by default; on, a secure button
-- of its own, just above the buff button, offers your out-of-combat
-- resurrection spell to a dead party or raid member in range (released ones
-- too) when you have the mana for its own cost, buff mode or not. A click or
-- its key casts it; buff mode's key never does. Never in combat, in a
-- battleground or while riding; never a battle resurrection. Those who can
-- resurrect first, then the tank, then everyone else, nearest first.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local FORT = 10938
local REZ = { PRIEST = 20770, PALADIN = 20773, SHAMAN = 20777, DRUID = 1237951 }
local NAME = { PRIEST = "Resurrection", PALADIN = "Redemption", SHAMAN = "Ancestral Spirit", DRUID = "Revive" }
local REBIRTH = 20748
local BINDING = "CLICK FriendlyForeverResurrectButton:LeftButton"

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

describe("The resurrect button (#606)", function()
    local ns, button, buffButton

    -- A priest who knows Resurrection (rank 5) and Fortitude, with 5000
    -- mana, the setting on (opts.off: as a new install leaves it), buff mode
    -- off unless opts.buffMode. opts.class, opts.known, opts.mana.
    local function boot(opts)
        opts = opts or {}
        local class = opts.class or "PRIEST"
        local db = { buffBack = { resurrect = not opts.off or nil } }
        if opts.off then db = nil end
        ns = wow.boot({ db = db, autoBuffMode = opts.autoBuffMode, before = function(state)
            state.class = class
            state.knownSpells = opts.known or { [REZ[class]] = true, [FORT] = true }
            state.mana = opts.mana or 5000
        end })
        button = ns.ResurrectButton.Frame()
        buffButton = ns.BuffButton.Frame()
        if opts.buffMode then slash("buffmode on") end
    end

    local function macro() return button:GetAttribute(ns.ResurrectButton.SECURE_ATTRIBUTE.macroText) end
    local function buffMacro() return buffButton:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText) end
    local function refresh() ns.ResurrectButton.Refresh() end
    local function group(kind, names)
        wow.setGroup(kind, names)
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.advance(0)
    end
    local function rezMacro(unit, spell) return "/cast [@" .. unit .. ",help,nocombat] " .. (spell or "Resurrection") end
    -- A click on the resurrect button: the cast it made, if any.
    local function press()
        local before = #wow.casts
        wow.press(button, "LeftButton")
        return wow.casts[before + 1]
    end
    local function lastResult()
        for _, line in ipairs(ns.ResurrectButton.StatusLines()) do
            local text = line:match("^resurrect last result: (.*)$")
            if text then return text end
        end
    end
    local function rezCasts()
        local n = 0
        for _, cast in ipairs(wow.casts) do if cast.resurrect then n = n + 1 end end
        return n
    end

    describe("shown and cast (white)", function()
        it("setting on, out of combat, a dead member in range, mana enough: it shows above the buff button, "
            .. "named for its target, and a click casts the resurrection on them, buff mode off", function()
            boot()
            group("party", { "Ann-Vale", "Bob-Reed" })
            assert.is_false(button:IsShown(), "nobody dead: no button")
            wow.killUnit("party2")
            wow.advance(0)
            assert.is_false(ns.BuffMode.IsOn(), "buff mode stays off")
            assert.is_true(button:IsShown())
            assert.are.equal(rezMacro("party2"), macro())
            assert.are.equal("Resurrect Bob", button.title:GetText())
            assert.are.equal("Resurrection on Bob Reed", button.subtitle:GetText())
            local point, relativeTo, relativePoint, x, y = button:GetPoint(1)
            assert.are.same({ "BOTTOM", buffButton, "TOP", 0, ns.ResurrectButton.GAP },
                { point, relativeTo, relativePoint, x, y }, "just above the buff button")
            local cast = press()
            assert.is_truthy(cast)
            assert.are.equal("Bob-Reed", cast.target)
            assert.are.equal(REZ.PRIEST, cast.id)
            assert.is_true(cast.resurrect)
            assert.is_nil(cast.inCombat)
            assert.is_nil(cast.failed)
            -- While it's cast (10 seconds) the button holds: the game would refuse a press.
            refresh()
            assert.is_nil(macro(), "nothing armed while you cast it")
            assert.are.equal("Casting Resurrection", button.title:GetText())
            assert.are.equal("on Bob Reed", button.subtitle:GetText())
            assert.is_nil(press(), "a click meanwhile casts nothing")
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            assert.are.equal(1, #wow.landed)
            assert.are.equal("Cast Resurrection on Bob Reed: they can accept it now.", lastResult())
            -- Waiting for them to accept: not offered again, and nobody else is dead.
            refresh()
            assert.is_nil(macro())
            wow.advance(ns.ResurrectButton.RESULT_SHOWN_SECONDS + 1)
            assert.is_false(button:IsShown(), "gone once its result has shown")
            wow.acceptResurrect("party2")
            wow.advance(0)
            assert.is_false(button:IsShown())
        end)

        it("its key, bound in Key Bindings, casts it too; it is unbound by default", function()
            boot()
            assert.is_nil(_G.GetBindingKey(BINDING), "no key by default")
            assert.are.equal("Friendly Forever: resurrect button", _G["BINDING_NAME_" .. BINDING])
            local xml = assert(io.open(wow.ROOT .. "Bindings.xml")):read("*a")
            local entry = xml:match('<Binding name="' .. BINDING:gsub("%p", "%%%0") .. '"[^>]*>')
            assert.is_truthy(entry, "in Bindings.xml")
            assert.is_nil(entry:find("default", 1, true), "with no default key")
            assert.is_truthy(entry:find('category="BINDING_HEADER_FRIENDLYFOREVER"', 1, true))
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            wow.state.bindings["F7"] = BINDING
            local before = #wow.casts
            wow.pressKey("F7")
            assert.are.equal(before + 1, #wow.casts)
            assert.are.equal("Ann-Vale", wow.casts[#wow.casts].target)
            assert.is_true(wow.casts[#wow.casts].resurrect)
        end)

        it("a released ghost whose corpse is in range: offered, and cast on their slot", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1", { ghost = true })
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
            assert.are.equal("Resurrection on Ann Vale (released)", button.subtitle:GetText())
            local cast = press()
            assert.are.equal("Ann-Vale", cast.target)
            assert.is_true(cast.targetGhost)
            assert.is_nil(cast.failed)
        end)

        it("several dead: each in turn, and your target stays as it is", function()
            boot()
            group("party", { "Ann-Vale", "Bob-Reed", "Cid-Rock" })
            wow.state.units.target = wow.state.units.party2
            wow.state.units.party3.dead = true
            wow.state.units.party1.dead = true
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            refresh()
            assert.are.equal(rezMacro("party3"), macro())
            assert.are.equal(wow.state.units.party2, wow.state.units.target)
        end)
    end)

    describe("who comes first (white)", function()
        -- Ann a mage, Bob a priest, Cid the tank (a warrior), Dot a rogue.
        local function four(opts)
            boot()
            group(opts and opts.raid and "raid" or "party", { "Ann-Vale", "Bob-Reed", "Cid-Rock", "Dot-Fern" })
            local prefix = opts and opts.raid and "raid" or "party"
            local u = function(i) return wow.state.units[prefix .. i] end
            u(1).class, u(2).class, u(3).class, u(4).class = "MAGE", "PRIEST", "WARRIOR", "ROGUE"
            if opts and opts.raid then u(3).mainTank = true else u(3).role = "TANK" end
            for i = 1, 4 do u(i).dead = true end
            refresh()
            return prefix, u
        end
        local function order()
            local out = {}
            ns.Resurrect.Next(out)
            local names = {}
            for i, offer in ipairs(out) do names[i] = offer.name end
            return names
        end

        it("a dead priest before the dead tank, the tank before a dead mage, then the rest in group order", function()
            local prefix = four()
            assert.are.same({ "Bob-Reed", "Cid-Rock", "Ann-Vale", "Dot-Fern" }, order())
            assert.are.equal(rezMacro(prefix .. "2"), macro())
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            refresh()
            assert.are.equal(rezMacro(prefix .. "3"), macro(), "then the tank")
        end)

        it("a raid's Main Tank is the tank too", function()
            four({ raid = true })
            assert.are.same({ "Bob-Reed", "Cid-Rock", "Ann-Vale", "Dot-Fern" }, order())
        end)

        it("each class that can resurrect counts, from the level it learns it; below that, they're the rest", function()
            local _, u = four()
            for _, case in ipairs({ { "PALADIN", 12 }, { "SHAMAN", 12 }, { "DRUID", 12 }, { "PRIEST", 10 } }) do
                u(2).class, u(2).level = case[1], case[2]
                assert.are.equal("Bob-Reed", order()[1], case[1] .. " at " .. case[2])
                u(2).level = case[2] - 1
                assert.are.same({ "Cid-Rock", "Ann-Vale", "Bob-Reed", "Dot-Fern" }, order(), case[1] .. " below it")
            end
            u(2).level = nil
            u(2).secrets = { level = true }
            assert.are.equal("Cid-Rock", order()[1], "a level that can't be read doesn't count")
        end)

        it("a role that can't be read isn't the tank's", function()
            local _, u = four()
            u(3).secrets = { role = true }
            assert.are.same({ "Bob-Reed", "Ann-Vale", "Cid-Rock", "Dot-Fern" }, order())
        end)

        it("within a group: only those in range, the nearest first where the game says", function()
            local _, u = four()
            u(1).distance, u(4).distance = 25, 8
            assert.are.same({ "Bob-Reed", "Cid-Rock", "Dot-Fern", "Ann-Vale" }, order(), "Dot nearer than Ann")
            u(4).outOfSpellRange = true
            assert.are.same({ "Bob-Reed", "Cid-Rock", "Ann-Vale" }, order(), "out of range: not at all")
            u(4).outOfSpellRange = nil
            u(1).distance = nil
            assert.are.same({ "Bob-Reed", "Cid-Rock", "Dot-Fern", "Ann-Vale" }, order(),
                "a distance known before one that isn't")
            u(1).distance, u(4).distance = 3, 8
            u(1).secrets = { distance = true }
            assert.are.same({ "Bob-Reed", "Cid-Rock", "Dot-Fern", "Ann-Vale" }, order(), "a secret distance is none")
            u(1).secrets = nil
            u(1).distance, u(4).distance = 8, 3
            assert.are.same({ "Bob-Reed", "Cid-Rock", "Dot-Fern", "Ann-Vale" }, order(), "outside: Dot nearer")
            wow.state.inInstance, wow.state.instanceType = true, "party"
            assert.are.same({ "Bob-Reed", "Cid-Rock", "Ann-Vale", "Dot-Fern" }, order(),
                "inside, where the game gives no distance: the group's order")
        end)

        it("the order never lets someone through who can't be resurrected now", function()
            local _, u = four()
            u(2).offline = true
            u(3).incomingRez = true
            assert.are.same({ "Ann-Vale", "Dot-Fern" }, order())
        end)
    end)

    describe("dismissing (white)", function()
        it("right-click hides it; it comes back 10 seconds later on the dot while someone's still dead, "
            .. "whenever the click falls between the re-checks", function()
            for _, offBeat in ipairs({ 0, 0.5, 1, 1.5 }) do
                boot()
                group("party", { "Ann-Vale" })
                wow.killUnit("party1")
                wow.advance(0)
                assert.is_true(button:IsShown())
                wow.advance(offBeat)
                local before = #wow.casts
                wow.press(button, "RightButton")
                assert.are.equal(before, #wow.casts, "a right-click casts nothing")
                assert.is_false(button:IsShown())
                assert.is_nil(macro())
                wow.advance(9.9)
                assert.is_false(button:IsShown(), "not yet at 9.9 seconds, " .. offBeat .. " off the beat")
                wow.advance(0.1)
                assert.is_true(button:IsShown(), "back at 10 seconds, " .. offBeat .. " off the beat")
                assert.are.equal(rezMacro("party1"), macro())
            end
        end)

        it("with nobody left to resurrect by then, it stays away (black)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            wow.press(button, "RightButton")
            wow.acceptResurrect("party1") -- someone else brought her back
            wow.advance(ns.ResurrectButton.DISMISS_SECONDS + ns.ResurrectButton.RECHECK_SECONDS + 1)
            assert.is_false(button:IsShown())
        end)

        it("the delay is the owner's 10 seconds, and the settings help says so", function()
            boot()
            assert.are.equal(10, ns.ResurrectButton.DISMISS_SECONDS)
            assert.is_truthy(ns.BuffsTab.ResurrectTooltip():find("dismisses it for 10 seconds", 1, true))
        end)
    end)

    describe("moving the buff button (white)", function()
        it("it hangs from the buff button, so moving that moves it; unlocked, it shows where it goes", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            assert.are.equal(buffButton, select(2, button:GetPoint(1)))
            slash("move")
            assert.is_true(button:IsShown(), "shown while you move the buff button")
            assert.is_nil(macro(), "with nothing to press")
            assert.are.equal("Resurrect button", button.title:GetText())
            press()
            assert.are.equal(0, rezCasts(), "a click while unlocked casts nothing")
            slash("move")
            assert.are.equal(rezMacro("party1"), macro(), "locked again: armed")
            assert.are.equal(buffButton, select(2, button:GetPoint(1)))
        end)
    end)

    describe("the addon's switch, and a class without the spell (black)", function()
        it("with Friendly Forever turned off: hidden, and its key casts nothing; on again, back", function()
            boot()
            wow.state.bindings["F7"] = BINDING
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            assert.is_true(button:IsShown())
            slash("off")
            wow.advance(0)
            assert.is_false(button:IsShown())
            assert.is_nil(macro())
            wow.pressKey("F7")
            assert.are.equal(0, rezCasts())
            slash("on")
            wow.advance(0)
            assert.are.equal(rezMacro("party1"), macro())
        end)

        it("a class with no resurrection spell never sees it, not even unlocked for moving", function()
            boot({ class = "WARRIOR", known = {} })
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            slash("move")
            assert.is_false(button:IsShown())
            slash("move")
        end)
    end)

    describe("where it goes (white, black)", function()
        local function anchor()
            local point, relativeTo, relativePoint = button:GetPoint(1)
            assert.are.equal(1, button:GetNumPoints())
            assert.are.equal(buffButton, relativeTo)
            return point .. ">" .. relativePoint
        end

        it("sits above both lines the buff button's mode line can take (#622)", function()
            boot()
            local line = wow.LINE_HEIGHT.GameFontHighlightSmall
            local _, _, _, _, offset = buffButton.mode:GetPoint(1)
            assert.is_true(ns.ResurrectButton.GAP >= offset + ns.BuffButton.MODE_LINES * line)
        end)

        it("just above the buff button; with no room above (the buff button at the screen's top), just below it, "
            .. "and back above once there's room", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            assert.are.equal("BOTTOM>TOP", anchor())
            _G.UIParent.top, buffButton.top = 768, 768 - ns.ResurrectButton.GAP - 10
            refresh()
            assert.are.equal("TOP>BOTTOM", anchor(), "below, where it can't overlap the buff button")
            assert.are.equal(-ns.ResurrectButton.BELOW_GAP, select(5, button:GetPoint(1)))
            assert.are.equal("TOP", (button.result:GetPoint(1)), "its result line below it then")
            buffButton.top = 400
            refresh()
            assert.are.equal("BOTTOM>TOP", anchor())
            assert.are.equal("BOTTOM", (button.result:GetPoint(1)))
            buffButton.top = nil
            refresh()
            assert.are.equal("BOTTOM>TOP", anchor(), "an edge that can't be read keeps it above")
        end)

        it("dragged against the screen's top while unlocked, its placeholder goes below at once", function()
            boot()
            slash("move")
            assert.is_true(button:IsShown())
            assert.are.equal("BOTTOM>TOP", anchor())
            _G.UIParent.top, buffButton.top = 768, 738
            wow.run(buffButton, "OnDragStop")
            assert.are.equal("TOP>BOTTOM", anchor(), "where it will be once locked")
            slash("move")
            assert.are.equal("TOP>BOTTOM", anchor())
        end)
    end)

    describe("never shown, even unlocked or with a result (black)", function()
        it("unlocked for moving with the setting off, mounted, or in a battleground: no placeholder either", function()
            boot({ off = true })
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            slash("move")
            assert.is_false(button:IsShown(), "setting off")
            slash("move")
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.mount()
            slash("move")
            assert.is_false(button:IsShown(), "mounted")
            wow.dismount()
            wow.state.inInstance, wow.state.instanceType = true, "pvp"
            refresh()
            assert.is_false(button:IsShown(), "in a battleground")
            slash("move")
        end)

        it("a result showing doesn't keep it up once you mount", function()
            boot()
            group("party", { "Ann-Vale", "Bob-Reed" })
            wow.killUnit("party1")
            wow.advance(0)
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            assert.is_truthy(lastResult():find("they can accept it now", 1, true))
            wow.mount()
            refresh()
            assert.is_false(button:IsShown())
        end)

        it("a macro that can't be written safely: nothing shown, nothing cast", function()
            boot()
            group("party", { "Ann-Vale" })
            local was = ns.Resurrect.Macro
            ns.Resurrect.Macro = function() return nil end
            finally(function() ns.Resurrect.Macro = was end)
            wow.killUnit("party1")
            wow.advance(0)
            assert.is_false(button:IsShown())
            assert.is_nil(press())
        end)

        it("alive again then dead again before it looks: the new death is offered at once (UNIT_HEALTH)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            wow.acceptResurrect("party1") -- UNIT_HEALTH: alive
            wow.killUnit("party1") -- and dead again, before any look
            wow.advance(0)
            assert.are.equal(rezMacro("party1"), macro(), "inside the minute: a new death")
        end)
    end)

    describe("the notes and the game's refusals (black)", function()
        it("a health event whose dead-or-alive can't be read doesn't clear \"yours reached them\"", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            wow.declineResurrect("party1") -- the game's answer gone: still dead
            local was = _G.UnitIsDeadOrGhost
            _G.UnitIsDeadOrGhost = function(unit) if unit == "party1" then return wow.secret(true) end return was(unit) end
            wow.fire("UNIT_HEALTH", "party1")
            _G.UnitIsDeadOrGhost = was
            refresh()
            assert.is_nil(macro(), "not offered again inside the accept window")
        end)

        it("a refusal about you (not about them) holds nobody: they're still offered", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            wow.state.castFailures["Ann-Vale"] = "You can't do that right now."
            press()
            assert.are.equal("Couldn't resurrect Ann Vale: You can't do that right now.", lastResult())
            wow.state.castFailures["Ann-Vale"] = nil
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
        end)
    end)

    describe("events look again at once, with no re-check (white, black)", function()
        local function deadAnn(opts)
            boot(opts)
            group("party", { "Ann-Vale", "Bob-Reed" })
            wow.killUnit("party1")
            wow.advance(0)
        end

        it("onto a mount (PLAYER_MOUNT_DISPLAY_CHANGED): hidden; off it: back", function()
            deadAnn()
            assert.is_true(button:IsShown())
            wow.state.mounted = true
            wow.fire("PLAYER_MOUNT_DISPLAY_CHANGED")
            wow.advance(0)
            assert.is_false(button:IsShown())
            wow.state.mounted = false
            wow.fire("PLAYER_MOUNT_DISPLAY_CHANGED")
            wow.advance(0)
            assert.is_true(button:IsShown())
        end)

        it("onto a flight path (PLAYER_CONTROL_LOST): hidden; landed (PLAYER_CONTROL_GAINED): back", function()
            deadAnn()
            wow.state.onTaxi = true
            wow.fire("PLAYER_CONTROL_LOST")
            wow.advance(0)
            assert.is_false(button:IsShown())
            wow.state.onTaxi = false
            wow.fire("PLAYER_CONTROL_GAINED")
            wow.advance(0)
            assert.is_true(button:IsShown())
        end)

        -- #594: in retail, UnitOnTaxi still says no as PLAYER_CONTROL_LOST
        -- fires at takeoff, and may still say yes at PLAYER_CONTROL_GAINED.
        it("an event that comes before the game's answer changes: a click before the next look casts nothing, and the "
            .. "re-check hides it, and brings it back (#594)", function()
            deadAnn()
            for _, case in ipairs({
                { "onTaxi", "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED" },
                { "mounted", "PLAYER_MOUNT_DISPLAY_CHANGED", "PLAYER_MOUNT_DISPLAY_CHANGED" },
            }) do
                wow.fire(case[2]) -- still on foot, as the game tells it
                wow.advance(0)
                assert.is_true(button:IsShown(), case[1])
                wow.state[case[1]] = true
                assert.is_nil(press(), case[1] .. ": a click before the re-check casts nothing")
                wow.advance(ns.ResurrectButton.RECHECK_SECONDS + 0.1)
                assert.is_false(button:IsShown(), case[1] .. ": hidden on the re-check")
                wow.fire(case[3]) -- still riding, as the game tells it
                wow.advance(0)
                assert.is_false(button:IsShown(), case[1])
                wow.state[case[1]] = false
                wow.advance(ns.ResurrectButton.RECHECK_SECONDS + 0.1)
                assert.is_true(button:IsShown(), case[1] .. ": back on the re-check")
            end
        end)

        it("into a battleground's preparation phase, buffing there on (ZONE_CHANGED_NEW_AREA): hidden", function()
            deadAnn()
            ns.db.buffBack.bgPrepBuff = true
            wow.state.inInstance, wow.state.instanceType = true, "pvp" -- no event yet
            wow.startTimer(60) -- the gates' countdown: the preparation phase
            assert.is_true(button:IsShown(), "nothing has looked yet")
            wow.fire("ZONE_CHANGED_NEW_AREA")
            wow.advance(0)
            assert.are.equal("preparation", ns.Battleground.Phase())
            assert.is_false(button:IsShown())
        end)

        it("someone else's resurrection on its way (INCOMING_RESURRECT_CHANGED): the next, or hidden", function()
            deadAnn()
            wow.state.units.party1.incomingRez = true
            wow.fire("INCOMING_RESURRECT_CHANGED", "party1")
            wow.advance(0)
            assert.is_false(button:IsShown())
        end)

        it("the spell learned (SPELLS_CHANGED, through the buff button's refresh): shown", function()
            deadAnn({ known = { [FORT] = true } })
            assert.is_false(button:IsShown())
            wow.state.knownSpells[REZ.PRIEST] = true
            wow.fire("SPELLS_CHANGED")
            wow.advance(0)
            assert.is_true(button:IsShown())
        end)
    end)

    describe("never (black)", function()
        local function deadAnn(opts)
            boot(opts)
            group("party", { "Ann-Vale", "Bob-Reed" })
            wow.killUnit("party1")
            wow.advance(0)
        end
        local function never(what)
            refresh()
            assert.is_nil(macro(), what)
            assert.is_false(button:IsShown(), what)
            assert.is_nil(press(), what .. ": a click casts nothing")
        end

        it("in a battleground, its preparation phase too (buffing there on), or where you are can't be read",
            function()
            boot()
            ns.db.buffBack.bgPrepBuff = true
            wow.enterBattleground({ "Ann-Vale", "Bob-Reed" })
            wow.killUnit("raid1")
            wow.advance(0)
            assert.are.equal("preparation", ns.Battleground.Phase())
            never("the preparation phase")
            wow.loseBuff(wow.PREPARATION_ID)
            assert.are.equal("battle", ns.Battleground.Phase())
            never("the battle")
            wow.state.instanceType = "none"
            wow.state.inInstance = false
            refresh()
            assert.are.equal(rezMacro("raid1"), macro(), "outside: offered")
            wow.state.inInstanceSecret = true
            never("can't tell where you are")
        end)

        it("mounted, or on a flight path: hidden with the buff button; back once you dismount or land", function()
            deadAnn()
            wow.mount()
            wow.advance(0)
            never("mounted")
            wow.dismount()
            wow.advance(ns.ResurrectButton.RECHECK_SECONDS + 1)
            assert.is_true(button:IsShown(), "back once you dismount")
            wow.flightPath(true)
            wow.advance(0)
            never("on a flight path")
            wow.flightPath(false)
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
        end)

        it("with nobody in range", function()
            deadAnn()
            wow.state.units.party1.outOfSpellRange = true
            never("out of range")
        end)

        it("the mouse wheel never resurrects, and the buff button never offers it, buff mode on", function()
            deadAnn({ buffMode = true, known = { [REZ.PRIEST] = true } })
            assert.is_true(ns.BuffMode.IsOn())
            for _ = 1, 5 do wow.pressKey("MOUSEWHEELUP") end
            assert.are.equal(0, rezCasts())
            local text = buffMacro()
            assert.is_falsy(text and text:find("Resurrection", 1, true))
            assert.are.equal(rezMacro("party1"), macro(), "only the resurrect button holds it")
        end)

        it("buff mode doesn't turn on for a death, before a pull, after one, or still dead as a fight ends", function()
            boot({ autoBuffMode = true, known = { [REZ.PRIEST] = true } })
            for _, field in ipairs({ "autoOnJoin", "autoOnBuffed", "autoOnMissing", "autoOnCampfire" }) do
                ns.db.buffBack[field] = false
            end
            assert.is_true(ns.db.buffBack.autoOnDeath)
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            assert.is_false(ns.BuffMode.IsOn(), "a death out of combat")
            assert.is_true(button:IsShown(), "the resurrect button shows anyway")
            wow.enterCombat()
            wow.leaveCombat()
            assert.is_false(ns.BuffMode.IsOn(), "still dead as a fight ends")
        end)
    end)

    describe("each class, and raids (black)", function()
        for _, class in ipairs({ "PALADIN", "SHAMAN", "DRUID" }) do
            it(class:lower() .. ": " .. NAME[class] .. " the same way", function()
                boot({ class = class, known = { [REZ[class]] = true } })
                group("party", { "Ann-Vale" })
                wow.state.units.party1.dead = true
                refresh()
                assert.are.equal(rezMacro("party1", NAME[class]), macro())
                local cast = press()
                assert.are.equal(REZ[class], cast.id)
                assert.is_nil(cast.failed)
            end)
        end

        -- A lower rank only (#599: "all ranks"): offered and cast by name,
        -- the game casting the rank you know, whose cost decides.
        local LOW = { PRIEST = { 2010, 2006 }, PALADIN = { 10322, 7328 }, SHAMAN = { 20609, 2008 },
            DRUID = { 1237948, 437138 } }
        for _, class in ipairs({ "PRIEST", "PALADIN", "SHAMAN", "DRUID" }) do
            it(class:lower() .. ": knowing only lower ranks, the highest of them is offered, with its own cost", function()
                local high, low = LOW[class][1], LOW[class][2]
                local cost = wow.RESURRECT[high].cost
                boot({ class = class, known = { [high] = true, [low] = true }, mana = cost })
                group("party", { "Ann-Vale" })
                wow.state.units.party1.dead = true
                refresh()
                assert.are.equal(rezMacro("party1", NAME[class]), macro(), "the rank 5 cost isn't asked")
                local cast = press()
                assert.are.equal(high, cast.id)
                assert.is_nil(cast.failed)
                -- They decline it; after the window, one short of that rank's cost.
                wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
                wow.declineResurrect("party1")
                wow.advance(ns.Resurrect.ACCEPT_SECONDS)
                wow.state.mana = cost - 1
                refresh()
                assert.is_nil(ns.Resurrect.Next(), "one short of that rank's cost")
                wow.state.mana = cost
                assert.is_truthy(ns.Resurrect.Next(), "exactly that rank's cost")
            end)
        end

        it("a druid with only Rebirth, the battle resurrection: never", function()
            boot({ class = "DRUID", known = { [REBIRTH] = true } })
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            assert.is_false(button:IsShown())
            assert.is_nil(macro())
            assert.is_nil(ns.Resurrect.Spell())
        end)

        it("raid members the same, never your own raid slot", function()
            boot()
            group("raid", { "Ann-Vale", "Bob-Reed" })
            wow.state.units.player.dead = false
            wow.state.units.raid2.dead = true
            refresh()
            assert.are.equal(rezMacro("raid2"), macro())
            assert.are.equal("Bob-Reed", press().target)
        end)

        it("a slot the game won't say isn't you is passed over", function()
            boot()
            group("raid", { "Ann-Vale", "Bob-Reed" })
            wow.state.units.raid2.dead = true
            local was = _G.UnitIsUnit
            _G.UnitIsUnit = function(a, b) if a == "raid2" then return wow.secret(false) end return was(a, b) end
            assert.is_nil(ns.Resurrect.Next())
            _G.UnitIsUnit = was
            assert.is_truthy(ns.Resurrect.Next())
        end)
    end)

    describe("not offered (black)", function()
        local function deadAnn(opts)
            boot(opts)
            group("party", { "Ann-Vale", "Bob-Reed" })
            wow.state.units.party1.dead = true
            refresh()
        end
        local function notOffered(what)
            refresh()
            local text = macro()
            assert.is_falsy(text and text:find("help,nocombat", 1, true), what)
            assert.is_nil(ns.Resurrect.Next(), what)
        end

        it("with the setting off (the default): no button, and the buff button offers its buff as before", function()
            deadAnn({ off = true, buffMode = true })
            assert.is_false(ns.db.buffBack.resurrect, "off by default")
            notOffered("off")
            assert.is_false(button:IsShown())
            ns.BuffButton.Refresh()
            assert.is_truthy(buffMacro():find("/targetexact Bob Reed", 1, true))
        end)

        it("in combat: emptied and hidden as the fight starts; after it, offered", function()
            deadAnn()
            assert.are.equal(rezMacro("party1"), macro())
            assert.is_true(button:IsShown())
            wow.enterCombat()
            assert.is_nil(macro(), "the button empties as the fight starts")
            assert.is_false(button:IsShown(), "and hides")
            local before = #wow.casts
            wow.press(button, "LeftButton")
            assert.are.equal(before, #wow.casts, "a click in the fight casts nothing")
            assert.is_nil(ns.Resurrect.Next())
            wow.leaveCombat()
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
        end)

        it("in combat by the game's word alone, or when it won't say", function()
            deadAnn()
            local lockdown = _G.InCombatLockdown
            _G.InCombatLockdown = function() return true end
            assert.is_nil(ns.Resurrect.Next(), "the lockdown alone")
            _G.InCombatLockdown = lockdown
            wow.state.units.player.inCombat = true
            local was = _G.UnitAffectingCombat
            _G.UnitAffectingCombat = function(unit) if unit == "player" then return true end return was(unit) end
            notOffered("UnitAffectingCombat true")
            _G.UnitAffectingCombat = function(unit) if unit == "player" then return wow.secret(false) end return was(unit) end
            notOffered("UnitAffectingCombat a secret")
            _G.UnitAffectingCombat = was
        end)

        it("without the mana for its own cost (no buffer: exactly the cost is enough)", function()
            local cost = wow.RESURRECT[REZ.PRIEST].cost
            deadAnn({ mana = cost - 1 })
            notOffered("one short")
            assert.is_truthy(button.subtitle:GetText() ~= nil)
            wow.state.mana = cost
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "exactly the cost")
        end)

        it("when your mana or the spell's cost can't be read", function()
            deadAnn()
            wow.state.selfSecrets.mana = true
            notOffered("mana a secret")
            wow.state.selfSecrets.mana = nil
            wow.state.selfSecrets.cost = true
            notOffered("cost a secret")
            wow.state.selfSecrets.cost = nil
            wow.state.costError = true
            notOffered("cost errors")
            wow.state.costError = nil
            -- #614: any entry that can't be read, or anything but a list, refuses.
            local readable = _G.C_Spell.GetSpellPowerCost
            for what, answer in pairs({
                ["an error that says nothing"] = function() error() end, -- not "no answer" (#621)
                ["a secret list"] = function() return wow.secret({}) end,
                ["a list that isn't one"] = function() return "free" end,
                ["a secret entry"] = function() return { wow.secret({ type = 0, cost = 0 }) } end,
                ["an entry that isn't one"] = function() return { "MANA" } end,
                ["a secret kind"] = function() return { { type = wow.secret(0), cost = 0 } } end,
                ["a secret cost"] = function() return { { type = 0, cost = wow.secret(0) } } end,
                ["a secret cost on an entry that isn't mana"] = function()
                    return { { type = 3, cost = wow.secret(10) } }
                end,
                ["a cost that isn't a number"] = function() return { { type = 0, cost = "0" } } end,
                ["a negative cost"] = function() return { { type = 0, cost = -1 } } end,
                ["a cost that is NaN"] = function() return { { type = 0, cost = 0 / 0 } } end,
                ["an unreadable entry before a free one"] = function()
                    return { { type = wow.secret(3), cost = 10 }, { type = 0, cost = 0 } }
                end,
            }) do
                _G.C_Spell.GetSpellPowerCost = answer
                notOffered(what)
            end
            _G.C_Spell.GetSpellPowerCost = readable
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
        end)

        -- #614: The Quick and the Dead (a Legacy perk) makes your spells free
        -- for a minute or two after you're resurrected. However the game says
        -- so (no mana entry, or one of 0), the resurrection is offered with
        -- no mana at all, and casts.
        it("in a free window, with no mana entry, a mana entry of 0 or no answer at all, with no mana: offered, "
            .. "and it casts (#614, #621)", function()
                for _, form in ipairs({ "empty", "zero", "nothing" }) do
                    deadAnn({ mana = 0 })
                    wow.state.freeSpells = form
                    refresh()
                    assert.are.equal(rezMacro("party1"), macro(), form)
                    local cast = press()
                    assert.are.equal(REZ.PRIEST, cast and cast.id, form)
                    assert.is_nil(cast.failed, form)
                    wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
                    assert.are.equal(0, wow.state.mana, form .. ": nothing spent")
                    wow.state.freeSpells = nil
                end
            end)

        -- #621: Blizzard documents that a spell with no cost may be answered
        -- with nothing. That is free only while the game plainly says the
        -- spell can be cast now; the check weighs your mana, so a cost that
        -- is only missing never offers a cast you can't pay for.
        it("no answer about the cost is free only while the game plainly says the spell can be cast (#621)", function()
            deadAnn({ mana = 0 })
            wow.state.freeSpells = "nothing"
            local usable = _G.C_Spell.IsSpellUsable
            local asked
            for what, answer in pairs({
                ["it can't be cast"] = function() return false, false end,
                ["not enough power"] = function() return false, true end,
                ["a secret yes"] = function() return wow.secret(true), false end,
                ["no answer there either"] = function() end,
                ["an error"] = function() error("IsSpellUsable failed") end,
                ["junk"] = function() return "yes" end,
            }) do
                _G.C_Spell.IsSpellUsable = answer
                notOffered(what)
            end
            _G.C_Spell.IsSpellUsable = nil
            notOffered("no such function")
            _G.C_Spell.IsSpellUsable = function(id) asked = id return usable(id) end
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "plainly castable")
            assert.are.equal(REZ.PRIEST, asked, "asked about the rank it casts")
            -- The window over, the cost still unanswered: short of mana, so no.
            _G.C_Spell.IsSpellUsable = usable
            wow.state.freeSpells = nil
            local cost = _G.C_Spell.GetSpellPowerCost
            _G.C_Spell.GetSpellPowerCost = function() end
            notOffered("no answer, and no mana for it")
            _G.C_Spell.GetSpellPowerCost = cost
        end)

        it("a readable list with no mana entry is free, whatever else it holds (#614)", function()
            deadAnn({ mana = 0 })
            wow.state.costs = { [REZ.PRIEST] = { { type = 3, name = "ENERGY", cost = 10 } } }
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "an entry that isn't mana")
            wow.state.costs = { [REZ.PRIEST] = {} }
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "an empty list")
        end)

        it("outside the free window, its mana cost is checked as before (#614)", function()
            local cost = wow.RESURRECT[REZ.PRIEST].cost
            deadAnn({ mana = cost - 1 })
            wow.state.freeSpells = "zero"
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "free")
            wow.state.freeSpells = nil
            notOffered("the window over: one short again")
        end)

        it("out of range, or when the game won't say", function()
            deadAnn()
            wow.state.units.party1.outOfSpellRange = true
            notOffered("out of range")
            wow.state.units.party1.outOfSpellRange = nil
            wow.state.units.party1.spellRangeUnknown = true
            notOffered("range unknown")
        end)

        it("while riding: no button; offered once you dismount", function()
            deadAnn()
            wow.mount()
            refresh()
            assert.is_nil(macro())
            assert.is_false(button:IsShown())
            wow.dismount()
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
        end)

        it("with no resurrection spell, or only a battle resurrection (a druid's Rebirth)", function()
            deadAnn({ known = { [FORT] = true } })
            notOffered("none known")
            assert.is_nil(ns.Resurrect.Spell(), "a spell the client has but you don't know")
            deadAnn({ class = "DRUID", known = { [REBIRTH] = true } })
            notOffered("Rebirth only")
        end)

        it("a spell the client names otherwise is never offered", function()
            deadAnn()
            local was = wow.SPELL_NAMES[REZ.PRIEST]
            wow.SPELL_NAMES[REZ.PRIEST] = "Mind Control"
            notOffered("renamed")
            assert.is_nil(ns.Resurrect.Spell(), "known, but the client names it otherwise")
            wow.SPELL_NAMES[REZ.PRIEST] = was
        end)

        it("on someone with a resurrection already on its way, or when that can't be read", function()
            deadAnn()
            wow.state.units.party1.incomingRez = true
            notOffered("pending")
            wow.state.units.party1.incomingRez = nil
            wow.state.units.party1.secrets = { incomingRez = true }
            notOffered("a secret")
            wow.state.units.party1.secrets = nil
            wow.state.noIncomingRezApi = true
            notOffered("no such API")
        end)

        it("on the living, a hunter feigning death, someone offline, or a name that can't be read", function()
            deadAnn()
            local was = _G.UnitIsDeadOrGhost
            _G.UnitIsDeadOrGhost = function(unit) if unit == "party1" then return wow.secret(true) end return was(unit) end
            notOffered("whether they're dead can't be read")
            _G.UnitIsDeadOrGhost = was
            wow.state.units.party1.dead = false
            notOffered("alive")
            wow.state.units.party1.feigning = true
            notOffered("feigning")
            wow.state.feignError = true
            wow.state.units.party1.feigning = nil
            wow.state.units.party1.dead = true
            notOffered("feigning can't be read")
            wow.state.feignError = nil
            wow.state.units.party1.offline = true
            notOffered("offline")
            wow.state.units.party1.offline = nil
            wow.state.units.party1.nameLoading = true
            notOffered("name loading")
        end)

        it("while you're dead, casting, or flagged rules forbid it", function()
            deadAnn()
            wow.state.units.player.dead = true
            notOffered("you're dead")
            wow.state.units.player.dead = false
            local was = _G.UnitIsDeadOrGhost
            _G.UnitIsDeadOrGhost = function(unit) if unit == "player" then return wow.secret(false) end return was(unit) end
            notOffered("whether you're dead can't be read")
            _G.UnitIsDeadOrGhost = was
            wow.state.casting = { name = "Heal", id = 6064, guid = "x" }
            notOffered("casting")
            wow.state.casting = nil
            wow.state.castingInfoError = true
            notOffered("casting can't be read")
            wow.state.castingInfoError = nil
            wow.state.units.party1.pvp = true
            notOffered("flagged for PvP, you aren't")
            wow.state.units.party1.pvp = nil
            wow.state.units.party1.secrets = { pvp = true }
            notOffered("their PvP flag can't be read")
            wow.state.units.party1.secrets = { offline = true }
            notOffered("whether they're online can't be read")
            wow.state.units.party1.secrets = nil
            wow.state.casting = { name = "Heal", id = 6064, guid = "x" }
            wow.state.selfSecrets.casting = true
            notOffered("what you're casting can't be read")
            wow.state.casting, wow.state.selfSecrets.casting = nil, nil
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "offered again once all can be read")
        end)

        it("a refusal about them holds them a moment, and says why", function()
            deadAnn()
            wow.state.castFailures["Ann-Vale"] = wow.OUT_OF_RANGE_ERROR
            press()
            assert.are.equal("Couldn't resurrect Ann Vale: Out of range.", lastResult())
            notOffered("held back")
            wow.state.castFailures["Ann-Vale"] = nil
            wow.advance(ns.Resurrect.HELD_BACK_SECONDS + 1)
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "offered again after the hold")
        end)

        it("a press the game casts nothing for holds them a moment, and the next press tries the next", function()
            deadAnn()
            wow.state.units.party2.dead = true
            local was = wow.runMacro
            wow.runMacro = function() end -- the game cast nothing (a ghost it won't aim at, say)
            press()
            wow.runMacro = was
            wow.advance(ns.ResurrectButton.ANSWER_SECONDS + 1)
            assert.are.equal("No answer: the game cast nothing on Ann Vale.", lastResult())
            refresh()
            assert.are.equal(rezMacro("party2"), macro(), "Bob next")
        end)

        it("once yours lands, not again while they may accept it, even when the game shows nothing on its way",
            function()
            deadAnn()
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            wow.declineResurrect("party1") -- the game's answer gone: still dead
            notOffered("yours reached them")
            -- A moment the game won't say whether they're dead isn't them alive again.
            local was = _G.UnitIsDeadOrGhost
            _G.UnitIsDeadOrGhost = function(unit) if unit == "party1" then return wow.secret(false) end return was(unit) end
            refresh()
            _G.UnitIsDeadOrGhost = was
            notOffered("still the same death")
            wow.advance(ns.Resurrect.ACCEPT_SECONDS - 2)
            notOffered("still inside the window")
            wow.advance(2)
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "offered again once the window is over")
        end)

        -- #600: facts nobody has confirmed on Forever. The button must be
        -- safe, and still useful, whichever way each turns out.
        it("holds them after yours lands, and no longer, whether the game shows it on its way until they answer "
            .. "or only while it's cast (#600)", function()
            for _, stays in ipairs({ false, true }) do
                local what = stays and "until they answer" or "only while it's cast"
                deadAnn()
                wow.state.rezStaysIncoming = stays
                press()
                wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
                assert.are.equal(stays, UnitHasIncomingResurrection("party1"), what)
                notOffered(what .. ": just landed")
                wow.advance(ns.Resurrect.ACCEPT_SECONDS - 2)
                notOffered(what .. ": still inside the minute")
                wow.declineResurrect("party1")
                wow.advance(2)
                refresh()
                assert.are.equal(rezMacro("party1"), macro(), what .. ": offered again after it")
            end
        end)

        it("a released player: offered only while the game says in range, however far it says they are, and a cast "
            .. "the game refuses or ignores moves on to the next (#600)", function()
            deadAnn()
            wow.state.units.party2.dead = true
            local ann = wow.state.units.party1
            wow.releaseSpirit("party1")
            -- Measured to the ghost or the corpse: the range answer decides, and
            -- the distance only the order.
            for _, far in ipairs({ 5, 4000, false }) do
                ann.distance = far or nil
                ann.outOfSpellRange = true
                refresh()
                assert.are.equal(rezMacro("party2"), macro(), "not in range: Bob")
                ann.outOfSpellRange = nil
                local offers = {}
                ns.Resurrect.Next(offers)
                local seen = {}
                for _, offer in ipairs(offers) do seen[offer.unit] = true end
                assert.are.same({ party1 = true, party2 = true }, seen, "in range: both, at " .. tostring(far))
            end
            ann.distance = 5
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
            -- The game refuses a ghost through their slot after all.
            wow.state.castFailures["Ann-Vale"] = "Invalid target."
            assert.are.equal("Invalid target.", press().failed)
            wow.state.castFailures["Ann-Vale"] = nil
            refresh()
            assert.are.equal(rezMacro("party2"), macro(), "refused: Bob next")
            wow.advance(ns.Resurrect.HELD_BACK_SECONDS + 1)
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
            -- Or casts nothing at all.
            local was = wow.runMacro
            wow.runMacro = function() end
            press()
            wow.runMacro = was
            wow.advance(ns.ResurrectButton.ANSWER_SECONDS + 1)
            refresh()
            assert.are.equal(rezMacro("party2"), macro(), "nothing cast: Bob next")
        end)

        it("a hunter feigning death is never offered, whether the game calls them dead or not (#600)", function()
            deadAnn()
            local ann = wow.state.units.party1
            ann.dead, ann.feigning = false, true
            assert.is_true(UnitIsDeadOrGhost("party1"), "reads as dead")
            notOffered("reads as dead")
            local was = _G.UnitIsDeadOrGhost
            _G.UnitIsDeadOrGhost = function(unit) if unit == "party1" then return false end return was(unit) end
            notOffered("reads as alive")
            _G.UnitIsDeadOrGhost = was
        end)

        it("a second death after they accepted, or after a refusal, is offered at once (white)", function()
            deadAnn()
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            wow.acceptResurrect("party1")
            refresh()
            wow.advance(5)
            wow.killUnit("party1")
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "a new death, inside the minute")
            -- A refusal about them, then someone else brings them back, then they die again.
            wow.state.castFailures["Ann-Vale"] = wow.OUT_OF_RANGE_ERROR
            press()
            wow.state.castFailures["Ann-Vale"] = nil
            notOffered("held back")
            wow.acceptResurrect("party1")
            refresh()
            wow.killUnit("party1")
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "a new death, inside the hold")
        end)

        it("seen alive by the button's own look, with no UNIT_HEALTH from the game, the old notes go too", function()
            deadAnn()
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            local u = wow.state.units.party1
            u.dead, u.ghost, u.incomingRez = false, nil, nil -- no event
            refresh()
            u.dead = true -- no event
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
        end)

        it("its macro takes only a group slot and a safe spell name", function()
            boot()
            local M = ns.Resurrect.Macro
            assert.are.equal("/cast [@raid40,help,nocombat] Revive", M("raid40", "Revive"))
            for _, bad in ipairs({ "player", "target", "party5", "party0", "raid41", "raid0", "raid1;x", "party1 " }) do
                assert.is_nil(M(bad, "Resurrection"), bad)
            end
            assert.is_nil(M("party1", "Resurrection\n/run x()"))
            assert.is_nil(M("party1", "Res;urrection"))
        end)
    end)


    describe("the setting (white, black)", function()
        local STEP = "The resurrect button"
        local LABEL = "Resurrect button"

        it("is on the Buffs tab, unticked on a new install; ticking it turns it on; Find a setting finds it", function()
            ns = wow.boot({})
            assert.is_false(ns.db.buffBack.resurrect)
            ns.Options.OpenTab(ns.Options.BUFFS_TAB, "resurrect")
            local box = ns.Options.widgets.resurrect
            assert.are.equal(LABEL, box.label:GetText())
            assert.is_false(box:GetChecked())
            box:SetChecked(true) -- as a click ticks it
            wow.run(box, "OnClick")
            assert.is_true(ns.db.buffBack.resurrect)
            local found = ns.OptionsIndex.Find("rez")
            assert.are.equal(LABEL, found[1].name)
            assert.are.equal(1, #ns.OptionsIndex.Find("resurrect ghost"))
            for _, word in ipairs({ "revive", "druid", "redemption", "ancestral", "res", "dismiss" }) do
                local hits = ns.OptionsIndex.Find(word)
                local named = false
                for _, hit in ipairs(hits) do named = named or hit.name == LABEL end
                assert.is_true(named, word)
            end
        end)

        it("ticked, a dead member shows the button at once; unticked, it goes", function()
            ns = wow.boot({ before = function(state)
                state.class, state.knownSpells, state.mana = "PRIEST", { [REZ.PRIEST] = true }, 5000
            end })
            button = ns.ResurrectButton.Frame()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            assert.is_false(button:IsShown(), "off by default")
            ns.Options.OpenTab(ns.Options.BUFFS_TAB, "resurrect")
            local box = ns.Options.widgets.resurrect
            box:SetChecked(true)
            wow.run(box, "OnClick")
            wow.advance(0)
            assert.is_true(button:IsShown())
            box:SetChecked(false)
            wow.run(box, "OnClick")
            wow.advance(0)
            assert.is_false(button:IsShown())
            assert.is_nil(macro())
        end)

        it("a damaged value reads as off, and loading heals it", function()
            ns = wow.boot({ db = { buffBack = { resurrect = "yes" } } })
            assert.is_false(ns.db.buffBack.resurrect)
            ns.db.buffBack.resurrect = 1
            assert.is_false(ns.Resurrect.On())
            ns.db.buffBack = nil
            assert.is_false(ns.Resurrect.On(), "a section lost mid-session")
        end)

        it("1.8.0's What's new step shows once after 1.7.3, says it's off, and its button turns it on", function()
            ns = wow.boot({ walkthrough = true, db = { enabled = true, walkthrough = { seen = 7, firstRun = false } } })
            local tour = ns.Walkthrough.Frame()
            assert.is_true(tour:IsShown())
            assert.are.equal("What's new: " .. STEP, tour.title:GetText())
            assert.are.equal(1, ns.Walkthrough.Count(), "only the new step")
            local text = tour.stepText:GetText()
            assert.is_truthy(text:find("\"" .. LABEL .. "\" on the Buffs tab is off.", 1, true), text)
            assert.is_truthy(text:find("just above the buff button", 1, true))
            assert.is_truthy(text:find("Key Bindings > Friendly Forever", 1, true))
            assert.are.equal(ns.Options.BUFFS_TAB, ns.Options.CurrentType(), "it opens the Buffs tab at the box")
            assert.are.equal("Turn on the resurrect button", tour.action:GetText())
            assert.is_true(tour.action:IsShown())
            wow.run(tour.action, "OnClick")
            assert.is_true(ns.db.buffBack.resurrect)
            assert.is_true(ns.Options.widgets.resurrect:GetChecked(), "the box shows it")
            assert.is_truthy(tour.stepText:GetText():find("on the Buffs tab is on.", 1, true), "its words follow")
            wow.run(tour.next, "OnClick")
            assert.are.equal(ns.Config.WALKTHROUGH_VERSION, ns.db.walkthrough.seen)
            local again = wow.boot({ walkthrough = true, db = ns.db })
            assert.is_false(again.Walkthrough.Frame():IsShown(), "not again")
        end)

        it("skipping the step, or Next past it, changes no setting (black)", function()
            for _, how in ipairs({ "skip", "next", "CloseButton" }) do
                ns = wow.boot({ walkthrough = true, db = { enabled = true, walkthrough = { seen = 7, firstRun = false } } })
                local before = ns.Util.DeepCopy(ns.db.buffBack)
                wow.run(ns.Walkthrough.Frame()[how], "OnClick")
                assert.are.same(before, ns.db.buffBack, how)
                assert.is_false(ns.db.buffBack.resurrect, how)
            end
        end)

        it("is in a new install's walkthrough too, before the closing step", function()
            ns = wow.boot({ walkthrough = true })
            local steps = ns.Walkthrough.STEPS
            assert.are.equal(STEP, steps[#steps - 1].title)
            assert.are.equal(8, steps[#steps - 1].since)
            assert.are.equal(8, ns.Config.WALKTHROUGH_VERSION)
        end)
    end)

    for _, newFile in ipairs({ "Resurrect.lua", "ResurrectButton.lua" }) do
        describe("after an update that adds " .. newFile .. " and a /reload (no restart)", function()
            it("asks for a restart instead of erroring, and sends nothing (black)", function()
                wow.reset()
                local loaded = {}
                local _, files = wow.parseToc()
                for _, file in ipairs(files) do
                    if file ~= newFile then assert(loadfile(wow.ROOT .. file))(wow.ADDON_NAME, loaded) end
                end
                wow.fire("ADDON_LOADED", wow.ADDON_NAME)
                wow.fire("PLAYER_ENTERING_WORLD", true, false)
                wow.advance(60)
                _G.SlashCmdList.FRIENDLYFOREVER("buffmode on")
                _G.SlashCmdList.FRIENDLYFOREVER("status")
                wow.keyDown()
                assert.are.same({}, wow.errors)
                assert.are.same({}, wow.sent)
                assert.is_truthy(table.concat(wow.printed, "\n"):find(
                    "this update added files. Restart the game (not /reload) to finish updating.", 1, true))
            end)
        end)
    end

    describe("chaos (red)", function()
        local counted, byClass, byGroup = 0, {}, {}
        for _, seed in ipairs({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 }) do
            it("seed " .. seed .. ": nothing cast without a click, never in combat lockdown, never a battle "
                .. "resurrection, never in a battleground or riding, never on the living or out of range", function()
                random.seed(seed)
                local classes = { "PRIEST", "PALADIN", "SHAMAN", "DRUID" }
                local class = classes[random.random(1, 4)]
                local known = { [REZ[class]] = true, [FORT] = class == "PRIEST" or nil }
                if class == "DRUID" then known[REBIRTH] = true end
                boot({ class = class, known = known, mana = random.random(0, 3000), autoBuffMode = random.random(2) == 1,
                    buffMode = random.random(2) == 1 })
                wow.state.bindings["F7"] = BINDING
                local names = { "Ann-Vale", "Bob-Reed", "Cid-Rock", "Dot-Fern" }
                local kind = random.random(2) == 1 and "party" or "raid"
                group(kind, names)
                local function chance(n) return random.random(1, 100) <= n end
                local function storm()
                    for token, u in pairs(wow.state.units) do
                        if u ~= wow.state.units.player and (token:find("^party") or token:find("^raid")) then
                            u.dead = chance(60)
                            u.ghost = u.dead and chance(40) or nil
                            u.feigning = chance(8) or nil
                            u.outOfSpellRange = chance(15) or nil
                            u.spellRangeUnknown = chance(5) or nil
                            u.offline = chance(8) or nil
                            u.incomingRez = chance(15) or nil
                            u.pvp = chance(5) or nil
                            u.secrets = chance(5) and { incomingRez = true } or nil
                            u.class = classes[random.random(1, 4)]
                            u.role = chance(20) and "TANK" or nil
                            u.distance = chance(70) and random.random(0, 40) or nil
                            if chance(25) then wow.fire("UNIT_HEALTH", token) end
                        end
                    end
                end
                -- What a cast found as the press ran it: riding (read before the
                -- macro runs, as the client takes you off your mount for it),
                -- in a battleground.
                local wasRun = wow.runMacro
                wow.runMacro = function(text)
                    local before = #wow.casts
                    local riding = (wow.state.mounted or wow.state.onTaxi) or nil
                    wasRun(text)
                    for i = before + 1, #wow.casts do
                        wow.casts[i].riding = riding
                        wow.casts[i].pvpInstance = (wow.state.inInstance and wow.state.instanceType == "pvp") or nil
                    end
                end
                for _ = 1, 300 do
                    local before = #wow.casts
                    local clicked = false
                    local roll = random.random(1, 16)
                    if roll <= 3 then storm()
                    elseif roll == 4 then
                        -- Your mana, and The Quick and the Dead's free window, in each form (#621).
                        wow.state.mana = random.random(0, 3000)
                        wow.state.freeSpells = ({ "empty", "zero", "nothing" })[random.random(1, 9)]
                    elseif roll == 5 then
                        if wow.state.inCombat then wow.leaveCombat() elseif chance(33) then wow.enterCombat() end
                    elseif roll == 6 then if wow.state.mounted then wow.dismount() elseif chance(33) then wow.mount() end
                    elseif roll == 7 then
                        local pvp = not (wow.state.inInstance and wow.state.instanceType == "pvp") and chance(30)
                        wow.state.inInstance, wow.state.instanceType = pvp or nil, pvp and "pvp" or nil
                        wow.fire("ZONE_CHANGED_NEW_AREA")
                    elseif roll == 8 then
                        -- The setting, now and then off or damaged: only a plain true is on.
                        local values = { false, "yes", 1 }
                        ns.db.buffBack.resurrect = chance(33) and values[random.random(1, 3)] or true
                    elseif roll == 9 then wow.advance(random.random(1, 12))
                    elseif roll == 10 then refresh()
                    elseif roll == 11 then wow.press(button, "RightButton")
                    elseif roll == 12 then
                        -- Buff mode's key and the buff button: never a resurrection.
                        if chance(50) then wow.pressKey("MOUSEWHEELUP") else wow.press(buffButton, "LeftButton") end
                        for i = before + 1, #wow.casts do
                            assert.is_nil(wow.casts[i].resurrect, "a resurrection by buff mode's key or the buff button")
                        end
                    else
                        clicked = true
                        if chance(50) then wow.pressKey("F7") else wow.press(button, "LeftButton") end
                    end
                    for i = before + 1, #wow.casts do
                        local cast = wow.casts[i]
                        if cast.resurrect then
                            counted = counted + 1
                            byClass[class] = (byClass[class] or 0) + 1
                            byGroup[kind] = (byGroup[kind] or 0) + 1
                            assert.is_true(clicked, "a resurrection without a click or its key")
                            assert.is_true(ns.db.buffBack.resurrect == true, "only with the setting on")
                            assert.is_nil(cast.inCombat, "never in combat")
                            assert.is_nil(cast.battle, "never a battle resurrection")
                            assert.is_nil(cast.riding, "never while riding")
                            assert.is_nil(cast.pvpInstance, "never in a battleground")
                            assert.is_true(cast.mana >= cast.cost, "never short of mana")
                            assert.is_true(cast.targetDead == true and not cast.targetFeigning, "never on the living")
                            assert.is_nil(cast.targetOutOfRange, "never out of range")
                            assert.is_nil(cast.targetIncoming, "never on one already on its way")
                        end
                    end
                    -- Whom it holds, just after a look, is someone dead and in range, out of combat lockdown.
                    if roll == 10 then
                        local armed = ns.ResurrectButton.Armed()
                        if armed then
                            local u = wow.state.units[armed.unit]
                            assert.is_falsy(wow.state.inCombat, "armed in combat")
                            assert.is_true(u.dead == true and not u.feigning, "armed for the living")
                            assert.is_falsy(u.outOfSpellRange or u.spellRangeUnknown, "armed for one out of range")
                            assert.is_true(button:IsShown(), "armed but hidden")
                        end
                    end
                end
                wow.runMacro = wasRun
                assert.are.same({}, wow.errors, "no Lua errors")
            end)
        end
        it("the storms did cast resurrections (the invariants weren't vacuous)", function()
            assert.is_true(counted >= 20, tostring(counted))
            for _, class in ipairs({ "PRIEST", "PALADIN", "SHAMAN", "DRUID" }) do
                assert.is_true((byClass[class] or 0) > 0, class .. " cast none")
            end
            assert.is_true((byGroup.party or 0) > 0 and (byGroup.raid or 0) > 0, "a party and a raid each")
        end)
    end)
end)
