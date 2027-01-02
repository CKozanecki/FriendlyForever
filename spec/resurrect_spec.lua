-- Spec: #594, #599, #600, #606, #614, #621, #622, #640
-- The resurrect button (#606, the owner's decisions of 2026-12-10; first
-- #599's "Resurrect with buff button"): off by default; on, a secure button
-- of its own, just above the buff button, offers your out-of-combat
-- resurrection spell to a dead party or raid member in range (released ones
-- too) when you have the mana for its own cost, buff mode or not. A click or
-- its key casts it; buff mode's key never does. With someone dead and nobody
-- to resurrect now, it's there dimmed, the reason above it (#640). Never in
-- combat, in a battleground or while riding; never a battle resurrection. Those who can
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
    local function rezMacro(unit, spell) return "/cast [@" .. unit .. ",dead,nocombat] " .. (spell or "Resurrection") end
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
    -- There, with nothing to cast, the reason above it (#640).
    local function dimmed(label, what)
        assert.is_nil(ns.ResurrectButton.Armed(), what)
        assert.is_nil(macro(), what)
        assert.is_true(button:IsShown(), what)
        assert.are.equal("(" .. label .. ")", button.result:GetText(), what)
        for _, part in ipairs({ "icon", "title", "subtitle" }) do
            assert.are.equal(ns.ResurrectButton.DIMMED_ALPHA, button[part]:GetAlpha(), part)
        end
    end
    local function lit(unit, what)
        assert.are.equal(rezMacro(unit, ns.Resurrect.Spell().name), macro(), what)
        assert.is_true(button:IsShown(), what)
        for _, part in ipairs({ "icon", "title", "subtitle" }) do
            assert.are.equal(1, button[part]:GetAlpha(), part)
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
            dimmed("waiting for them to accept", "once its result has shown (#640)")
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

        it("a refusal about you (not about them) holds nobody: they're still offered, and first", function()
            boot()
            group("party", { "Ann-Vale", "Bob-Reed" })
            wow.killUnit("party1")
            wow.killUnit("party2")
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

        it("someone else's resurrection on its way (INCOMING_RESURRECT_CHANGED): dimmed, or the next (#640)", function()
            deadAnn()
            wow.state.units.party1.incomingRez = true
            wow.fire("INCOMING_RESURRECT_CHANGED", "party1")
            wow.advance(0)
            dimmed("already being resurrected")
            wow.state.units.party2.dead = true
            wow.fire("INCOMING_RESURRECT_CHANGED", "party1")
            wow.advance(0)
            lit("party2")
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

        it("a dead slot the game won't say isn't you is someone else, since you're alive (#640)", function()
            boot()
            group("raid", { "Ann-Vale", "Bob-Reed" })
            wow.state.units.raid2.dead = true
            local was = _G.UnitIsUnit
            _G.UnitIsUnit = function(a, b) if a == "raid2" then return wow.secret(false) end return was(a, b) end
            assert.are.equal("raid2", ns.Resurrect.Next().unit)
            wow.state.units.player.dead = true -- your own slot is dead with you
            _G.UnitIsUnit = was
            assert.is_nil(ns.Resurrect.Next())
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
            assert.is_falsy(text and text:find("dead,nocombat", 1, true), what)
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

        -- #640: on Forever your mana is always a secret value, so the button
        -- that waited for a plain number never showed. #621: a free spell's
        -- cost may be no list at all. Neither is read now.
        it("your mana, a secret as on Forever, and a cost that can't be read hide nobody (#640, #621)", function()
            deadAnn()
            assert.is_true(_G.issecretvalue(UnitPower("player", 0)), "the client keeps your mana from addons")
            lit("party1", "mana a secret")
            _G.UnitPower = function() error("your mana is never asked for") end
            for what, answer in pairs({
                ["no list"] = function() return nil end,
                ["a secret list"] = function() return wow.secret({}) end,
                ["a secret cost"] = function() return { { type = 0, cost = wow.secret(0) } } end,
                ["an error"] = function() error("no cost") end,
            }) do
                _G.C_Spell.GetSpellPowerCost = answer
                refresh()
                lit("party1", what)
            end
        end)

        it("only the game's plain word that you're short of mana counts (IsSpellUsable's second answer)", function()
            deadAnn()
            local asked
            for what, case in pairs({
                ["usable"] = { function() return true, false end, true },
                ["not usable, mana not named"] = { function() return false, false end, true },
                ["short"] = { function(id) asked = id return false, true end, false },
                ["a secret"] = { function() return wow.secret(false), wow.secret(true) end, true },
                ["nothing"] = { function() return nil end, true },
                ["an error"] = { function() error("no answer") end, true },
            }) do
                _G.C_Spell.IsSpellUsable = case[1]
                refresh()
                if case[2] then lit("party1", what) else dimmed("not enough mana", what) end
            end
            assert.are.equal(REZ.PRIEST, asked, "asked of the rank the cast uses")
            _G.C_Spell.IsSpellUsable = nil
            _G.IsUsableSpell = function() return false, true end
            refresh()
            dimmed("not enough mana", "the older function")
            _G.IsUsableSpell = nil
            refresh()
            lit("party1", "neither function")
        end)

        -- #614: The Quick and the Dead (a Legacy perk) makes your spells free
        -- for a minute or two after you're resurrected. However the game says
        -- so (no list at all, #621; no mana entry, or one of 0), the resurrection is offered with
        -- no mana at all, and casts.
        it("in a free window, whatever form its cost takes, with no mana: offered, and it casts (#614, #621)",
            function()
                for _, form in ipairs({ "nil", "empty", "zero" }) do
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

        it("outside the free window, its mana cost is checked as before (#614)", function()
            local cost = wow.RESURRECT[REZ.PRIEST].cost
            deadAnn({ mana = cost - 1 })
            wow.state.freeSpells = "zero"
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "free")
            wow.state.freeSpells = nil
            notOffered("the window over: one short again")
        end)

        it("out of range: nothing to cast", function()
            deadAnn()
            wow.state.units.party1.outOfSpellRange = true
            notOffered("out of range")
            dimmed("out of range")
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

        it("on someone with a resurrection already on its way; no answer to that is no reason (#640)", function()
            deadAnn()
            wow.state.units.party1.incomingRez = true
            notOffered("pending")
            dimmed("already being resurrected")
            wow.state.units.party1.incomingRez = nil
            assert.is_nil(UnitHasIncomingResurrection("party1"), "no is a nil in the game")
            refresh()
            lit("party1", "none")
            wow.state.units.party1.secrets = { incomingRez = true }
            refresh()
            lit("party1", "a secret")
            wow.state.units.party1.secrets = nil
            wow.state.noIncomingRezApi = true
            refresh()
            lit("party1", "no such API")
        end)

        it("on the living, a hunter feigning death, someone offline, or a name that can't be read", function()
            deadAnn()
            local was = _G.UnitIsDeadOrGhost
            _G.UnitIsDeadOrGhost = function(unit) if unit == "party1" then return wow.secret(true) end return was(unit) end
            notOffered("whether they're dead can't be read")
            _G.UnitIsDeadOrGhost = was
            wow.state.units.party1.dead = false
            notOffered("alive")
            assert.is_false(button:IsShown(), "alive")
            wow.state.units.party1.feigning = true
            notOffered("feigning")
            assert.is_false(button:IsShown(), "feigning is no death (#640)")
            wow.state.feignError = true
            wow.state.units.party1.feigning = nil
            wow.state.units.party1.dead = true
            refresh()
            lit("party1", "feigning can't be read (#640)")
            wow.state.feignError = nil
            wow.state.units.party1.offline = true
            notOffered("offline")
            dimmed("offline")
            wow.state.units.party1.offline = nil
            wow.state.units.party1.nameLoading = true
            notOffered("name loading")
            dimmed("name not loaded yet")
            assert.are.equal("Resurrect a group member", button.title:GetText())
        end)

        it("while you're dead, casting, or flagged rules forbid it; only a plain yes counts for the first two (#640)",
            function()
            deadAnn()
            wow.state.units.player.dead = true
            notOffered("you're dead")
            assert.is_false(button:IsShown(), "hidden while you're dead")
            wow.state.units.player.dead = false
            local was = _G.UnitIsDeadOrGhost
            _G.UnitIsDeadOrGhost = function(unit) if unit == "player" then return wow.secret(false) end return was(unit) end
            refresh()
            lit("party1", "whether you're dead can't be read")
            _G.UnitIsDeadOrGhost = was
            wow.state.casting = { name = "Heal", id = 6064, guid = "x" }
            notOffered("casting")
            dimmed("you're casting")
            wow.state.casting = nil
            wow.state.castingInfoError = true
            refresh()
            lit("party1", "casting can't be read")
            wow.state.castingInfoError = nil
            wow.state.units.party1.pvp = true
            notOffered("flagged for PvP, you aren't")
            dimmed("flagged for PvP")
            wow.state.units.party1.pvp = nil
            wow.state.units.party1.secrets = { pvp = true }
            notOffered("their PvP flag can't be read")
            wow.state.units.party1.secrets = { offline = true }
            refresh()
            lit("party1", "whether they're online can't be read")
            wow.state.units.party1.secrets = nil
            wow.state.casting = { name = "Heal", id = 6064, guid = "x" }
            wow.state.selfSecrets.casting = true
            notOffered("what you're casting can't be read: still a cast")
            wow.state.casting, wow.state.selfSecrets.casting = nil, nil
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "offered again once all can be read")
        end)

        it("a refusal about them puts them last a moment, and says why; alone, they're tried again at once (#640)",
            function()
            deadAnn()
            wow.state.castFailures["Ann-Vale"] = wow.OUT_OF_RANGE_ERROR
            press()
            assert.are.equal("Couldn't resurrect Ann Vale: Out of range.", lastResult())
            refresh()
            lit("party1", "nobody else: still there to press")
            wow.state.units.party2.dead = true
            refresh()
            lit("party2", "someone else first")
            wow.state.castFailures["Bob-Reed"] = wow.LINE_OF_SIGHT_ERROR
            wow.advance(1)
            press()
            lit("party1", "both refused: the longest ago first")
            wow.state.castFailures = {}
            assert.are.equal("Ann-Vale", press().target)
            wow.declineResurrect("party1")
            wow.advance(ns.Resurrect.HELD_BACK_SECONDS + ns.Resurrect.ACCEPT_SECONDS + 1)
            refresh()
            lit("party1", "the group's order again after the hold")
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

        -- #600: facts research couldn't settle. The button must be safe, and
        -- still useful, whichever way each turns out.
        it("holds them after yours lands, and no longer, whether the game shows it on its way until they answer "
            .. "or only while it's cast (#600)", function()
            for _, stays in ipairs({ false, true }) do
                local what = stays and "until they answer" or "only while it's cast"
                deadAnn()
                wow.state.rezStaysIncoming = stays
                press()
                wow.advance(wow.RESURRECT_CAST_SECONDS + ns.ResurrectButton.RESULT_SHOWN_SECONDS + 1)
                assert.are.equal(stays, UnitHasIncomingResurrection("party1") == true, what)
                refresh()
                dimmed("waiting for them to accept", what)
                wow.advance(ns.Resurrect.ACCEPT_SECONDS - ns.ResurrectButton.RESULT_SHOWN_SECONDS - 2)
                notOffered(what .. ": still inside the minute")
                wow.declineResurrect("party1")
                wow.advance(2)
                refresh()
                lit("party1", what .. ": offered again after it")
            end
        end)

        it("a released player: the range answer decides, the distance only the order, and a cast the game refuses or "
            .. "ignores moves on to the next (#600)", function()
            deadAnn()
            wow.state.units.party2.dead = true
            local ann = wow.state.units.party1
            wow.releaseSpirit("party1")
            for _, far in ipairs({ 5, 4000, false }) do -- measured to the corpse, to the ghost, or not at all
                ann.distance = far or nil
                ann.outOfSpellRange = true
                refresh()
                lit("party2", "Ann not in range: Bob")
                ann.outOfSpellRange = nil
                local offers, seen = {}, {}
                ns.Resurrect.Next(offers)
                for _, offer in ipairs(offers) do seen[offer.unit] = true end
                assert.are.same({ party1 = true, party2 = true }, seen, "in range: both, at " .. tostring(far))
            end
            ann.distance = 5
            refresh()
            lit("party1")
            wow.state.castFailures["Ann-Vale"] = "Invalid target."
            assert.are.equal("Invalid target.", press().failed)
            wow.state.castFailures["Ann-Vale"] = nil
            refresh()
            lit("party2", "refused: Bob next")
            wow.advance(ns.Resurrect.HELD_BACK_SECONDS + 1)
            refresh()
            lit("party1")
            local was = wow.runMacro
            wow.runMacro = function() end
            press()
            wow.runMacro = was
            wow.advance(ns.ResurrectButton.ANSWER_SECONDS + 1)
            refresh()
            lit("party2", "nothing cast: Bob next")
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

        -- BadRotations' author saw IsSpellUsable say yes without the mana.
        it("the game wrongly saying you have the mana: a press is refused, says so, and stays there to try (#621)",
            function()
            deadAnn({ mana = 0 })
            _G.C_Spell.IsSpellUsable = function() return true, false end
            refresh()
            lit("party1")
            assert.are.equal(wow.NO_MANA_ERROR, press().failed)
            assert.are.equal("Couldn't resurrect Ann Vale: " .. wow.NO_MANA_ERROR .. ".",
                (lastResult():gsub("%.?$", ".")))
            lit("party1")
            assert.are.equal(0, #wow.landed)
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
            wow.acceptResurrect("party1")
            refresh()
            wow.killUnit("party1")
            wow.state.units.party2.dead = true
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
            assert.are.equal("/cast [@raid40,dead,nocombat] Revive", M("raid40", "Revive"))
            for _, bad in ipairs({ "player", "target", "party5", "party0", "raid41", "raid0", "raid1;x", "party1 " }) do
                assert.is_nil(M(bad, "Resurrection"), bad)
            end
            assert.is_nil(M("party1", "Resurrection\n/run x()"))
            assert.is_nil(M("party1", "Res;urrection"))
        end)
    end)


    -- #640 (the owner): "It should be appearing on the screen when there are
    -- dead people and we are out of combat, and then allowing me to just click
    -- and have it auto-rez. if its not appearing cause of range then it should
    -- appear and be dimmed and say (out of range) above."
    describe("there whenever someone is dead, out of combat (#640)", function()
        local function chatLines(from, text)
            local n = 0
            for i = from + 1, #wow.printed do
                if wow.printed[i]:find(text, 1, true) then n = n + 1 end
            end
            return n
        end

        for _, case in ipairs({
            { "party", "party1", false }, { "party", "party1", true },
            { "raid", "raid2", false }, { "raid", "raid2", true },
        }) do
            local kind, unit, released = case[1], case[2], case[3]
            it("a " .. kind .. " member in range, " .. (released and "released" or "not released")
                .. ": lit, and a press casts the regular resurrection (black)", function()
                for class, id in pairs(REZ) do
                    boot({ class = class, known = { [id] = true, [REBIRTH] = class == "DRUID" or nil } })
                    group(kind, { "Ann-Vale", "Bob-Reed" })
                    wow.killUnit(unit, { ghost = released })
                    wow.state.units[unit].ghostNoHelp = true -- a macro's [help] may not hold for a ghost
                    wow.advance(0)
                    lit(unit, class)
                    assert.are.equal(released, button.subtitle:GetText():find("(released)", 1, true) ~= nil)
                    local cast = press()
                    assert.are.equal(id, cast.id, class .. ": the regular one, never Rebirth")
                    assert.is_nil(cast.failed)
                    assert.is_nil(cast.battle)
                    wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
                    assert.are.equal(1, #wow.landed, class)
                end
            end)
        end

        it("everyone dead out of range: dimmed, \"(out of range)\" above it; lit within the re-check, with no event, "
            .. "once one is in range, and dimmed again once they're not (black)", function()
            boot()
            group("raid", { "Ann-Vale", "Bob-Reed" })
            for _, unit in ipairs({ "raid1", "raid2" }) do
                wow.state.units[unit].outOfSpellRange = true
                wow.killUnit(unit)
            end
            wow.advance(0)
            dimmed("out of range")
            assert.are.equal("Resurrect Ann", button.title:GetText())
            assert.are.equal("Resurrection on Ann Vale", button.subtitle:GetText())
            local point, relativeTo, relativePoint = button.result:GetPoint(1)
            assert.are.same({ "BOTTOM", "TOP" }, { point:match("^BOTTOM"), relativePoint:match("^TOP") }, "above it")
            assert.are.equal(button, relativeTo)
            assert.is_nil(press(), "nothing to cast")
            wow.advance(ns.ResurrectButton.RESULT_SHOWN_SECONDS + ns.ResurrectButton.RECHECK_SECONDS + 1)
            dimmed("out of range", "the label back once the press's answer has shown")
            wow.state.units.raid2.outOfSpellRange = nil
            wow.advance(ns.ResurrectButton.RECHECK_SECONDS)
            lit("raid2")
            assert.are.equal("", button.result:GetText())
            wow.state.units.raid2.outOfSpellRange = true
            wow.advance(ns.ResurrectButton.RECHECK_SECONDS)
            dimmed("out of range")
        end)

        it("a death the game sends no event for is found by the re-check, however late (white)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.advance(120)
            assert.is_false(button:IsShown())
            wow.state.units.party1.dead = true
            wow.advance(ns.ResurrectButton.RECHECK_SECONDS)
            lit("party1")
        end)

        it("looks again only in a group, with the spell and the setting on (white)", function()
            boot()
            assert.is_false(ns.Resurrect.Watching(), "alone")
            group("party", { "Ann-Vale" })
            assert.is_true(ns.Resurrect.Watching())
            local was = _G.IsInGroup
            _G.IsInGroup = function() return wow.secret(true) end
            assert.is_true(ns.Resurrect.Watching(), "no plain no")
            _G.IsInGroup = was
            wow.state.knownSpells = {}
            assert.is_false(ns.Resurrect.Watching(), "no spell")
            wow.state.knownSpells = { [REZ.PRIEST] = true }
            ns.db.buffBack.resurrect = false
            assert.is_false(ns.Resurrect.Watching(), "off")
        end)

        it("the group kind unreadable: its slots are still read (black)", function()
            for _, kind in ipairs({ "party", "raid" }) do
                boot()
                group(kind, { "Ann-Vale" })
                local unit = kind .. "1"
                wow.killUnit(unit)
                _G.IsInRaid = function() return wow.secret(true) end
                _G.IsInGroup = function() return wow.secret(true) end
                refresh()
                lit(unit, kind)
            end
        end)

        it("only whether there's a raid slot can't be read, in a party: its own slots are read (black)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            local was = _G.UnitExists
            _G.UnitExists = function(unit)
                if unit == "raid1" then return wow.secret(false) end
                return was(unit)
            end
            refresh()
            lit("party1")
        end)

        it("no way to ask what you're casting: lit (black)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            _G.UnitCastingInfo = nil
            refresh()
            lit("party1")
        end)

        it("no range, out of view, and only whether they've released can't be read: lit (black)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.state.units.party1.spellRangeUnknown = true
            wow.killUnit("party1")
            _G.UnitIsVisible = function() return false end
            refresh()
            dimmed("out of range", "plainly not released")
            _G.UnitIsGhost = function() return wow.secret(false) end
            refresh()
            lit("party1")
        end)

        it("no answer on range is not out of range: lit, after those plainly in range (white)", function()
            boot()
            group("party", { "Ann-Vale", "Bob-Reed" })
            wow.state.units.party1.spellRangeUnknown = true
            wow.killUnit("party1")
            wow.advance(0)
            lit("party1")
            wow.killUnit("party2")
            wow.advance(0)
            lit("party2", "known to be in range first")
            wow.state.units.party1.class = "PRIEST"
            refresh()
            lit("party2", "before the owner's order")
        end)

        it("range by the spell's name when its ID gives none; with neither, a body plainly out of view is out of "
            .. "range, a released player's isn't judged by their ghost (white)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            local byName = false
            _G.C_Spell.IsSpellInRange = function(spell)
                if spell == "Resurrection" then return byName end
                return nil
            end
            refresh()
            dimmed("out of range", "by name")
            byName = true
            refresh()
            lit("party1", "by name")
            byName = nil
            refresh()
            lit("party1", "in view")
            _G.UnitIsVisible = function() return false end
            refresh()
            dimmed("out of range", "out of view")
            wow.releaseSpirit("party1")
            refresh()
            lit("party1", "released")
            _G.UnitIsVisible = function() return wow.secret(false) end
            wow.state.units.party1.ghost = nil
            refresh()
            lit("party1", "whether they're in view unreadable")
        end)

        it("the spell's own yes stands, whatever is in view (white)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            _G.UnitIsVisible = function() return false end
            refresh()
            lit("party1")
        end)

        it("flagged for PvP as they are: lit (white)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.state.units.party1.pvp = true
            wow.killUnit("party1")
            wow.advance(0)
            dimmed("flagged for PvP")
            wow.state.pvp = true
            refresh()
            lit("party1")
        end)

        it("every slot of a raid of 40, an empty first one too; never an empty slot, your own, or a group you've "
            .. "left (black)", function()
            boot()
            local names = {}
            for i = 1, 40 do names[i] = ("Aa%s-Vale"):format(string.char(96 + math.ceil(i / 2), 97 + i % 2)) end
            group("raid", names)
            wow.killUnit("raid40")
            wow.advance(0)
            lit("raid40")
            wow.state.units.raid1 = nil
            refresh()
            lit("raid40", "the first slot empty")
            local exists, dead = _G.UnitExists, _G.UnitIsDeadOrGhost
            _G.UnitExists = function(unit) if unit == "raid40" then return false end return exists(unit) end
            refresh()
            assert.is_false(button:IsShown(), "no such slot")
            _G.UnitExists = exists

            group("raid", { "Ann-Vale" })
            wow.state.units.player.dead = true -- raid2 is you
            _G.UnitIsDeadOrGhost = function(unit)
                if unit == "player" then return wow.secret(true) end
                return dead(unit)
            end
            refresh()
            assert.is_false(button:IsShown(), "only your own slot is dead")
            _G.UnitIsDeadOrGhost = dead
            wow.state.units.player.dead = nil

            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            _G.IsInGroup = function() return false end
            refresh()
            assert.is_false(button:IsShown(), "no group")
        end)

        it("a refused member is last for 10 seconds, then in the group's order again (white)", function()
            boot()
            group("party", { "Ann-Vale", "Bob-Reed" })
            wow.killUnit("party1")
            wow.killUnit("party2")
            wow.state.castFailures["Ann-Vale"] = wow.LINE_OF_SIGHT_ERROR
            wow.advance(0)
            press()
            lit("party2")
            wow.advance(ns.Resurrect.HELD_BACK_SECONDS - 1)
            refresh()
            lit("party2")
            wow.advance(1)
            refresh()
            lit("party1")
        end)

        it("one label: the first that holds for anyone, and whoever it's about; anyone who can have it lights it "
            .. "(white)", function()
            boot()
            group("raid", { "Ann-Vale", "Bob-Reed", "Cid-Rock", "Dot-Fern", "Eve-Lake", "Fay-Moor" })
            local u = wow.state.units
            -- Yours reaches Ann first; the rest die after it.
            wow.killUnit("raid1")
            wow.advance(0)
            assert.are.equal("Ann-Vale", press().target)
            wow.advance(wow.RESURRECT_CAST_SECONDS + ns.ResurrectButton.RESULT_SHOWN_SECONDS + 1)
            u.raid2.nameLoading, u.raid3.offline, u.raid4.pvp = true, true, true
            u.raid5.incomingRez, u.raid6.outOfSpellRange = true, true
            for i = 2, 6 do wow.killUnit("raid" .. i) end
            wow.advance(0)
            -- #640's order, each the last in the group still held by it.
            for _, step in ipairs({ { "out of range", 6, "Resurrect Fay" },
                { "already being resurrected", 5, "Resurrect Eve" },
                { "waiting for them to accept", 1, "Resurrect Ann" }, { "flagged for PvP", 4, "Resurrect Dot" },
                { "offline", 3, "Resurrect Cid" }, { "name not loaded yet", 2 } }) do
                dimmed(step[1])
                if step[3] then assert.are.equal(step[3], button.title:GetText()) end
                u["raid" .. step[2]].dead = false
                refresh()
            end
            assert.is_false(button:IsShown(), "nobody dead")
            u.raid3.dead, u.raid6.dead, u.raid4.dead, u.raid4.pvp = true, true, true, nil
            refresh()
            lit("raid4")
        end)

        it("not enough mana or casting: named only when someone could be resurrected otherwise (white)", function()
            boot({ mana = 0 })
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            dimmed("not enough mana")
            wow.state.units.party1.outOfSpellRange = true
            refresh()
            dimmed("out of range")
            wow.state.units.party1.outOfSpellRange = nil
            wow.state.casting = { name = "Heal", id = 6064, guid = "x" }
            refresh()
            dimmed("you're casting")
            local out = {}
            ns.Resurrect.Next(out)
            assert.are.same({}, out, "nobody offered meanwhile")
            wow.state.casting = nil
            wow.state.mana = 5000
            wow.advance(ns.ResurrectButton.RECHECK_SECONDS)
            lit("party1", "mana back: lit by the re-check")
        end)

        it("a press while dimmed looks again first: it casts if someone has just come into range (black)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.state.units.party1.outOfSpellRange = true
            wow.killUnit("party1")
            wow.advance(0)
            dimmed("out of range")
            wow.state.units.party1.outOfSpellRange = nil
            assert.are.equal("Ann-Vale", press().target)
        end)

        it("still dimmed, a press casts nothing and says why not above it, once a press, never in chat (black)",
            function()
            boot()
            group("party", { "Ann-Vale" })
            wow.state.bindings["F7"] = BINDING
            wow.state.units.party1.outOfSpellRange = true
            wow.killUnit("party1")
            wow.advance(0)
            local said, was = 0, ns.Diag.LogFolded
            ns.Diag.LogFolded = function(kind, key, form, text, ...)
                if kind == "result" and tostring(text):find("Can't resurrect", 1, true) then said = said + 1 end
                return was(kind, key, form, text, ...)
            end
            local before = #wow.printed
            for i, go in ipairs({ function() wow.press(button, "LeftButton") end, function() wow.pressKey("F7") end,
                function() button:GetScript("PreClick")(button, "LeftButton", false) end,
                function() button:GetScript("PreClick")(button, "LeftButton", true) end }) do
                wow.advance(ns.ResurrectButton.RESULT_SHOWN_SECONDS + ns.ResurrectButton.RECHECK_SECONDS)
                dimmed("out of range", "the last answer gone")
                go()
                assert.are.equal(i, said, "once a press, both halves of it")
                assert.are.equal("Can't resurrect Ann Vale: out of range.", button.result:GetText())
            end
            button:GetScript("PreClick")(button, "RightButton", true)
            assert.are.equal(4, said, "only a left press")
            ns.Diag.LogFolded = was
            assert.are.equal(before, #wow.printed, "nothing in chat")
            assert.are.equal(0, #wow.casts)
        end)

        it("refused over and over, one or two of them: each reason is in chat once (black)", function()
            for _, both in ipairs({ false, true }) do
                boot()
                group("party", { "Ann-Vale", "Bob-Reed" })
                wow.killUnit("party1")
                if both then wow.killUnit("party2") end
                wow.advance(0)
                wow.state.castFailures = { ["Ann-Vale"] = wow.LINE_OF_SIGHT_ERROR, ["Bob-Reed"] = wow.LINE_OF_SIGHT_ERROR }
                local before = #wow.printed
                for _ = 1, 12 do
                    assert.is_truthy(press(), "still there to press")
                    wow.advance(1)
                end
                assert.are.equal(1, chatLines(before, "Couldn't resurrect Ann Vale"))
                assert.are.equal(both and 1 or 0, chatLines(before, "Couldn't resurrect Bob Reed"))
                -- After a pause, it's news again.
                wow.advance(ns.ResurrectButton.RESULT_SHOWN_SECONDS + 1)
                press()
                press()
                assert.are.equal(2, chatLines(before, "Couldn't resurrect Ann Vale"))
            end
        end)

        it("any refusal that names the target puts them last; one about you, nobody (black)", function()
            for text, last in pairs({ ["Target has a resurrection pending"] = true,
                ["Target cannot be resurrected"] = true, ["Target is alive"] = true,
                ["Target must be in this instance"] = true, ["Your vision of the target is obscured"] = true,
                ["Can't do that while moving"] = false, ["Targeting is off"] = false }) do
                boot()
                group("party", { "Ann-Vale", "Bob-Reed" })
                wow.killUnit("party1")
                wow.killUnit("party2")
                wow.advance(0)
                wow.state.castFailures["Ann-Vale"] = text
                assert.are.equal("Ann-Vale", press().target)
                refresh()
                lit(last and "party2" or "party1", text)
            end
        end)

        it("clicked every second or two while the game casts nothing: each click tries the next (black)", function()
            boot()
            group("party", { "Ann-Vale", "Bob-Reed" })
            wow.killUnit("party1")
            wow.killUnit("party2")
            wow.advance(0)
            local was = wow.runMacro
            local tried = {}
            wow.runMacro = function(text) tried[#tried + 1] = text:match("@(%w+)") end
            for _ = 1, 4 do
                wow.press(button, "LeftButton")
                wow.advance(1)
            end
            assert.are.same({ "party1", "party2", "party1", "party2" }, tried)
            assert.are.equal("No answer: the game cast nothing on Ann Vale.", lastResult())
            -- A double-click is one try, and a key held down isn't two.
            wow.advance(ns.Resurrect.HELD_BACK_SECONDS + ns.ResurrectButton.ANSWER_SECONDS + 1)
            refresh()
            lit("party1")
            wow.press(button, "LeftButton")
            wow.advance(0.3)
            wow.press(button, "LeftButton")
            assert.are.equal("party1", tried[#tried])
            wow.advance(ns.Resurrect.HELD_BACK_SECONDS + ns.ResurrectButton.ANSWER_SECONDS + 1)
            refresh()
            lit("party1")
            local pre = button:GetScript("PreClick")
            pre(button, "LeftButton", true)
            wow.advance(1)
            pre(button, "LeftButton", false)
            lit("party1", "the up half, a second later, may be the one that casts")
            -- Up halves alone, or down halves whose up half never came: each a press.
            for _, isDown in ipairs({ false, true }) do
                wow.advance(ns.Resurrect.HELD_BACK_SECONDS + ns.ResurrectButton.ANSWER_SECONDS + 1)
                pre(button, "LeftButton", false)
                wow.advance(ns.Resurrect.HELD_BACK_SECONDS + ns.ResurrectButton.ANSWER_SECONDS + 1)
                refresh()
                lit("party1")
                pre(button, "LeftButton", isDown)
                lit("party1")
                wow.advance(1)
                pre(button, "LeftButton", isDown)
                lit("party2", isDown and "down halves" or "up halves")
            end
            wow.runMacro = was
        end)

        it("clicking again while yours is being cast says nothing of it, and it lands (black)", function()
            boot()
            group("party", { "Ann-Vale", "Bob-Reed" })
            wow.killUnit("party1")
            wow.killUnit("party2")
            wow.advance(0)
            local before = #wow.printed
            press()
            for _ = 1, 3 do
                wow.advance(1)
                assert.is_nil(press())
            end
            assert.are.equal(0, chatLines(before, "No answer"))
            assert.is_nil((lastResult() or ""):find("No answer", 1, true))
            wow.advance(wow.RESURRECT_CAST_SECONDS)
            assert.are.equal("Ann-Vale", wow.landed[1].target)
            assert.are.equal("Cast Resurrection on Ann Vale: they can accept it now.", lastResult())
        end)

        it("an ignored press the next one settled is over: its own wait says nothing later (black)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            local was = wow.runMacro
            wow.runMacro = function() end
            press()
            wow.runMacro = was
            wow.advance(1)
            wow.state.units.party1.outOfSpellRange = true
            press()
            assert.are.equal("Can't resurrect Ann Vale: out of range.", lastResult())
            wow.advance(ns.ResurrectButton.ANSWER_SECONDS)
            assert.are.equal("Can't resurrect Ann Vale: out of range.", lastResult())
        end)

        it("an error in one look doesn't end the re-checks (black)", function()
            boot()
            group("party", { "Ann-Vale" })
            local was = ns.Resurrect.Next
            ns.Resurrect.Next = function() error("a look that fails") end
            wow.state.units.party1.dead = true
            wow.advance(ns.ResurrectButton.RECHECK_SECONDS + 0.1)
            assert.is_false(button:IsShown())
            ns.Resurrect.Next = was
            wow.advance(ns.ResurrectButton.RECHECK_SECONDS + 0.1)
            lit("party1")
        end)

        it("the spell's name from GetSpellInfo alone, and never from a secret in it (black)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            _G.C_Spell.GetSpellName = nil
            _G.C_Spell.GetSpellInfo = function() return { name = "Resurrection" } end
            refresh()
            lit("party1")
            for what, info in pairs({ ["a secret name"] = { name = wow.secret("Resurrection") },
                ["a secret"] = wow.secret({ name = "Resurrection" }), ["no table"] = "Resurrection" }) do
                _G.C_Spell.GetSpellInfo = function() return info end
                assert.is_nil(ns.Resurrect.Spell(), what)
            end
        end)

        it("pressed over and over with the game casting nothing: in chat once (black)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            local before, was = #wow.printed, wow.runMacro
            wow.runMacro = function() end
            for _ = 1, 4 do
                press()
                wow.advance(ns.ResurrectButton.ANSWER_SECONDS + 0.2)
            end
            wow.runMacro = was
            assert.are.equal(1, chatLines(before, "No answer: the game cast nothing on Ann Vale."))
            lit("party1", "still there to press")
        end)

        it("your own death hides it, and your return brings it back, at once (white)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1")
            wow.advance(0)
            for _, back in ipairs({ "PLAYER_ALIVE", "PLAYER_UNGHOST" }) do
                wow.state.units.player.dead = true
                wow.fire("PLAYER_DEAD")
                wow.advance(0)
                assert.is_false(button:IsShown())
                assert.is_nil(macro())
                wow.state.units.player.dead = nil
                wow.fire(back)
                wow.advance(0)
                lit("party1", back)
            end
        end)

        it("dimmed as a fight starts: hidden; after it, dimmed again; nothing written meanwhile (red)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.state.units.party1.outOfSpellRange = true
            wow.killUnit("party1")
            wow.advance(0)
            dimmed("out of range")
            wow.enterCombat()
            assert.is_false(button:IsShown())
            local wrote = 0
            for _, method in ipairs({ "SetAttribute", "Show", "Hide", "SetShown", "SetPoint", "ClearAllPoints" }) do
                local was = button[method]
                button[method] = function(...) wrote = wrote + 1 return was(...) end
            end
            wow.state.units.party1.outOfSpellRange = nil
            wow.fire("UNIT_HEALTH", "party1")
            wow.fire("PLAYER_ALIVE")
            wow.fire("GROUP_ROSTER_UPDATE")
            wow.press(button, "LeftButton")
            wow.advance(20)
            assert.are.equal(0, wrote, "nothing written in combat")
            assert.are.equal(0, #wow.casts)
            wow.leaveCombat()
            wow.advance(0)
            lit("party1")
        end)

        it("dimmed, it can be dismissed, and comes back (black)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.state.units.party1.outOfSpellRange = true
            wow.killUnit("party1")
            wow.advance(0)
            wow.press(button, "RightButton")
            assert.is_false(button:IsShown())
            wow.advance(ns.ResurrectButton.DISMISS_SECONDS + 0.1)
            dimmed("out of range")
        end)

        it("unlocked for moving, or cast, after being dimmed: its words are bright again (white)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.state.units.party1.outOfSpellRange = true
            wow.killUnit("party1")
            wow.advance(0)
            dimmed("out of range")
            ns.db.buffBack.unlocked = true
            refresh()
            assert.are.equal("Moves with the buff button", button.subtitle:GetText())
            assert.are.equal(1, button.title:GetAlpha())
            assert.are.equal("", button.result:GetText())
        end)

        it("its tooltip says what the dimming means (white)", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.state.units.party1.outOfSpellRange = true
            wow.killUnit("party1")
            wow.advance(0)
            local lines, was = {}, GameTooltip.AddLine
            GameTooltip.AddLine = function(self, text, ...) lines[#lines + 1] = text return was(self, text, ...) end
            button:GetScript("OnEnter")(button)
            GameTooltip.AddLine = was
            assert.is_truthy(table.concat(lines, "\n"):find("Nobody can be resurrected now (out of range). "
                .. "It lights up by itself when someone can.", 1, true))
        end)

        it("/friendly buffback has a line for each dead member, why or why not, and your mana (white)", function()
            boot()
            group("party", { "Ann-Vale", "Bob-Reed", "Cid-Rock", "Dot-Fern" })
            local u = wow.state.units
            u.party1.ghost, u.party1.spellRangeUnknown = true, true
            u.party2.outOfSpellRange = true
            u.party3.incomingRez = true
            u.party4.feigning = true
            for i = 1, 3 do u["party" .. i].dead = true end
            local before = #wow.printed
            slash("buffback")
            for _, line in ipairs({
                "Ann Vale (party1, released): can be resurrected; in range: the game won't say",
                "Bob Reed (party2): out of range; in range: no",
                "Cid Rock (party3): a resurrection is on its way; in range: yes",
                "Dot Fern (party4): feigning death",
                "mana for Resurrection: enough",
            }) do assert.are.equal(1, chatLines(before, line), line) end
            wow.state.castFailures["Ann-Vale"] = wow.LINE_OF_SIGHT_ERROR
            refresh()
            press()
            wow.state.mana, before = 0, #wow.printed
            refresh()
            slash("buffback")
            assert.are.equal(1, chatLines(before, "can be resurrected, just refused;"))
            assert.are.equal(1, chatLines(before, "mana for Resurrection: not enough"))
            assert.are.equal(1, chatLines(before, "(shown dimmed)"))
            wow.state.knownSpells = {}
            assert.are.same({}, ns.Resurrect.Lines(), "no spell: nothing to say")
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
        local counted, byClass, byGroup, litLooks, dimLooks = 0, {}, {}, 0, 0
        for _, seed in ipairs({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 }) do
            it("seed " .. seed .. ": nothing cast without a click, never in combat lockdown, never a battle "
                .. "resurrection, never in a battleground or riding, never on the living or out of range; there whenever "
                .. "someone is dead, lit when one can have it (#640)", function()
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
                            u.ghostNoHelp = chance(50) or nil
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
                -- #640, worked out from the client's own state: whether anyone is
                -- dead, and whether a resurrection could go to one of them now
                -- (nil when a secret or a recent one of yours makes it unsure).
                local lastDismissed = -100
                local function expected()
                    local dead, can, unsure = false, false, false
                    for token, u in pairs(wow.state.units) do
                        if u ~= wow.state.units.player and token:find("^%a+%d") and u.dead and not u.feigning then
                            dead = true
                            if u.secrets then unsure = true end
                            for _, landed in ipairs(wow.landed) do
                                if landed.target == u.id and wow.now - landed.at <= 61 then unsure = true end
                            end
                            -- Out of range only when the game says so: no answer is no reason.
                            local far = u.outOfSpellRange and not u.spellRangeUnknown
                            if not (u.offline or u.incomingRez or u.pvp or far) then can = true end
                        end
                    end
                    if not wow.state.freeSpells and wow.state.mana < wow.RESURRECT[REZ[class]].cost then can = false end
                    return dead, can, unsure
                end
                for _ = 1, 1200 do
                    local before = #wow.casts
                    local clicked = false
                    local roll = random.random(1, 16)
                    if roll <= 3 then storm()
                    elseif roll == 4 then
                        -- Your mana, and The Quick and the Dead's free window, in each form (#621).
                        wow.state.mana = random.random(0, 3000)
                        wow.state.freeSpells = ({ "nil", "empty", "zero" })[random.random(1, 9)]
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
                    elseif roll == 11 then
                        wow.press(button, "RightButton")
                        lastDismissed = wow.now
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
                            local hidden = false -- the game won't say one is on its way: offered (#640)
                            for _, u in pairs(wow.state.units) do
                                if u.id == cast.target and u.secrets then hidden = true end
                            end
                            if not hidden then
                                assert.is_nil(cast.targetIncoming, "never on one plainly on its way")
                            end
                        end
                    end
                    -- Whom it holds, just after a look, is someone dead and in range, out of combat lockdown.
                    if roll == 10 or chance(25) then
                        refresh()
                        local armed = ns.ResurrectButton.Armed()
                        if armed then
                            local u = wow.state.units[armed.unit]
                            assert.is_falsy(wow.state.inCombat, "armed in combat")
                            assert.is_true(u.dead == true and not u.feigning, "armed for the living")
                            assert.is_falsy(u.outOfSpellRange and not u.spellRangeUnknown, "armed for one out of range")
                            assert.is_true(button:IsShown(), "armed but hidden")
                            assert.are.equal(1, button.title:GetAlpha(), "armed but dimmed")
                        end
                        local state = wow.state
                        local away = state.inCombat or state.mounted or state.onTaxi
                            or (state.inInstance and state.instanceType == "pvp") or ns.db.buffBack.resurrect ~= true
                        if away then
                            assert.is_false(button:IsShown(), "shown where it's never there")
                        elseif wow.now - lastDismissed > ns.ResurrectButton.DISMISS_SECONDS + 0.1 then
                            local dead, can, unsure = expected()
                            if dead then assert.is_true(button:IsShown(), "someone is dead and it's hidden") end
                            if dead and not unsure and not state.casting then
                                assert.are.equal(can, armed ~= nil, "lit just when someone can have it")
                                if can then litLooks = litLooks + 1 else dimLooks = dimLooks + 1 end
                                if not can then
                                    assert.are.equal(ns.ResurrectButton.DIMMED_ALPHA, button.title:GetAlpha())
                                    assert.are_not.equal("", button.result:GetText(), "dimmed, and no reason above it")
                                end
                            end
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
            assert.is_true(litLooks >= 20 and dimLooks >= 20, litLooks .. " lit, " .. dimLooks .. " dimmed")
        end)
    end)
end)
