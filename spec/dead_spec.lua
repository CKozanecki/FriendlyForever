-- Spec: #654
-- While you're dead or a ghost the buff button offers nobody (favours,
-- requests, your group's and passers-by), and favours are kept.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local MOTW, MOTW_1, THORNS_1, INTELLECT = 9885, 1126, 467, 10157

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

describe("The buff button while you're dead (#654)", function()
    local ns, button

    local function boot()
        ns = wow.boot({ before = function(state)
            state.class = "DRUID"
            state.knownSpells = { [MOTW_1] = true, [MOTW] = true, [THORNS_1] = true }
        end })
        button = ns.BuffButton.Frame()
    end

    local function macro() return button:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText) end

    local function stranger(token, name)
        wow.addUnit(token, { name = name, surname = "Stone", id = name .. "-Stone", class = "WARRIOR",
            auras = {} })
    end

    local function owe()
        stranger("nameplate1", "Bob")
        wow.gainBuff({ sourceUnit = "nameplate1", name = "Arcane Intellect", spellId = INTELLECT })
    end

    -- Every kind of offer the button can make, by what makes it.
    local KINDS = {
        favour = owe,
        request = function()
            ns.Requests.SetEnabled(true)
            stranger("nameplate1", "Bob")
            wow.whisper("mark pls", "Bob-Stone")
        end,
        ["group member"] = function()
            wow.setGroup("party", { "Ann-Vale" })
            wow.fire("GROUP_ROSTER_UPDATE")
            slash("buffmode on")
        end,
        passerby = function()
            ns.db.buffBack.passersBy = true
            slash("buffmode on")
            stranger("nameplate1", "Bob")
            ns.PassersBy.Fresh()
        end,
    }

    local function die(ghost)
        wow.die()
        wow.state.units.player.ghost = ghost or nil
        wow.advance(0)
    end

    for _, kind in ipairs({ "favour", "request", "group member", "passerby" }) do
        for _, ghost in ipairs({ false, true }) do
            local how = ghost and "a ghost" or "dead"
            it("offers no " .. kind .. " while you're " .. how .. ", gives buff mode's key back and says so "
                .. "(white)", function()
                boot()
                slash("buffmode on")
                KINDS[kind]()
                ns.BuffButton.Refresh()
                assert.is_truthy(macro(), "nothing to offer while alive")
                die(ghost)
                assert.is_nil(macro())
                assert.are.equal("you're dead", ns.BuffButton.NotArmedReason())
                assert.is_nil(next(wow.state.overrides), "the key is still lent")
                wow.press(button)
                assert.are.equal(0, #wow.casts)
                assert.are.same({}, wow.errors)
            end)
        end
    end

    it("says you're dead in buff mode, and hides the button outside it (white)", function()
        boot()
        slash("buffmode on")
        owe()
        die()
        assert.is_true(button:IsShown())
        assert.matches("you're dead", button.subtitle:GetText(), 1, true)
        slash("buffmode off")
        wow.advance(0.1)
        ns.BuffButton.Refresh()
        assert.is_false(button:IsShown())
        assert.are.same({}, wow.errors)
    end)

    it("stops the campfire's passers-by trigger while you're dead (black)", function()
        boot()
        ns.db.buffBack.passersBy = true
        stranger("nameplate1", "Bob")
        ns.PassersBy.Fresh()
        assert.is_true(ns.PassersBy.Waiting())
        die()
        ns.PassersBy.Fresh()
        assert.is_false(ns.PassersBy.Waiting())
    end)

    -- Solo, only the campfire's trigger, passers-by on and "Offer my own
    -- buffs when I'm not in a group" off: nothing of yours is looked at.
    local function campfireSetup()
        ns = wow.boot({ autoBuffMode = true, noBuffMode = true, before = function(state)
            state.class = "DRUID"
            state.knownSpells = { [MOTW_1] = true, [MOTW] = true }
        end })
        button = ns.BuffButton.Frame()
        for _, field in ipairs({ "autoOnJoin", "autoOnDeath", "autoOnBuffed", "autoOnMissing" }) do
            ns.db.buffBack[field] = false
        end
        ns.db.buffBack.soloOwnBuffs = false
        ns.db.buffBack.passersBy = true
    end

    local function sitByFire() wow.gainBuff({ spellId = 1232234, name = "Cozy Fire" }) end

    it("leaves the campfire's buff mode on while you're dead, and offers the passer-by after (black)", function()
        campfireSetup()
        stranger("nameplate1", "Bob")
        sitByFire()
        assert.is_true(ns.BuffMode.IsAuto(), "the campfire turned it on")
        die()
        wow.advance(30) -- past the re-checks
        assert.is_true(ns.BuffMode.IsAuto())
        wow.resurrect()
        wow.advance(1)
        assert.is_true(ns.BuffMode.IsAuto())
        assert.matches("Bob Stone", macro(), 1, true)
        assert.are.same({}, wow.errors)
    end)

    it("doesn't turn the campfire's buff mode on while you're dead with nothing to do (black)", function()
        campfireSetup()
        die()
        sitByFire()
        wow.advance(1)
        assert.is_false(ns.BuffMode.IsAuto())
        assert.are.same({}, wow.errors)
    end)

    it("still turns buff mode off once done when the game won't say whether you're dead (red)", function()
        campfireSetup()
        _G.UnitIsDeadOrGhost = function(unit)
            if unit == "player" then return wow.secret(true) end
            return false
        end
        stranger("nameplate1", "Bob")
        sitByFire()
        assert.is_true(ns.BuffMode.IsAuto(), "the campfire turned it on")
        wow.press(button)
        assert.are.equal("Bob-Stone", wow.casts[#wow.casts].target)
        wow.advance(30)
        assert.is_false(ns.BuffMode.IsAuto())
        assert.are.same({}, wow.errors)
    end)

    for _, atHealer in ipairs({ false, true }) do
        it("offers the favour again once you're alive" .. (atHealer and " as a ghost's return" or "")
            .. " (black)", function()
            boot()
            owe()
            die(atHealer)
            assert.is_nil(macro())
            assert.are.equal(1, ns.Offers.Count(), "the favour is kept")
            wow.resurrect(atHealer)
            wow.state.units.player.ghost = nil
            wow.advance(1)
            assert.matches("Bob Stone", macro(), 1, true)
            wow.press(button)
            assert.are.equal("Bob-Stone", wow.casts[#wow.casts].target)
            assert.are.same({}, wow.errors)
        end)
    end

    it("checks at the press, with no death event (black)", function()
        boot()
        owe()
        assert.is_truthy(macro())
        wow.state.units.player.dead = true
        wow.press(button)
        assert.are.equal(0, #wow.casts)
        assert.is_nil(macro())
    end)

    it("doesn't fade its reason with an \"Already done\" note showing when you die (black)", function()
        boot()
        slash("buffmode on")
        local buff = ns.BuffData.Mine()[1]
        local note = { by = "Ann-Vale", buff = buff }
        ns.GroupBuffs.TakeInStepNote = function()
            local first = note
            note = nil
            return first
        end
        ns.BuffButton.Refresh()
        assert.matches("Already done", button.title:GetText(), 1, true)
        die()
        wow.advance(ns.BuffButton.ALREADY_DONE_SECONDS - ns.BuffButton.ALREADY_DONE_FADE / 2)
        assert.are.equal("you're dead", button.subtitle:GetText())
        assert.are.equal(1, button.title:GetAlpha())
        assert.are.equal(1, button.subtitle:GetAlpha())
    end)

    for seed = 1, 25 do
        it("never casts while you're dead through deaths, returns, fights and new favours, seed " .. seed
            .. " (red)", function()
            random.seed(seed)
            boot()
            slash("buffmode on")
            wow.setGroup("party", { "Ann-Vale" })
            wow.fire("GROUP_ROSTER_UPDATE")
            -- Presses made while dead with someone to offer, so that the
            -- storm can't pass without reaching the case.
            local tried = 0
            local function try(press)
                return function()
                    if wow.state.units.player.dead and not wow.state.inCombat and ns.Offers.Count() > 0 then
                        tried = tried + 1
                    end
                    press()
                end
            end
            -- A new player each time, so there's usually a favour owed.
            local owed = 0
            local function oweSomeoneNew()
                owed = owed + 1
                local token = "nameplate" .. ((owed - 1) % 8 + 1)
                stranger(token, "Bob" .. string.char(97 + owed % 26))
                wow.gainBuff({ sourceUnit = token, name = "Arcane Intellect", spellId = INTELLECT })
            end
            local steps = {
                function() wow.die() end,
                function() wow.die() end,
                function() oweSomeoneNew() end,
                function() wow.resurrect(random.random() < 0.5) end,
                function() wow.state.units.player.dead = not wow.state.units.player.dead end,
                function() oweSomeoneNew() end,
                function() wow.advance(random.random(1, 8)) end,
                try(function() wow.press(button) end),
                try(function() wow.press(button) end),
                try(function() wow.pressKey("MOUSEWHEELUP") end),
                function()
                    if wow.state.inCombat then wow.leaveCombat() else wow.enterCombat() end
                end,
            }
            for _ = 1, 120 do
                local before = #wow.casts
                local dead = wow.state.units.player.dead
                steps[random.random(1, #steps)]()
                if dead and wow.state.units.player.dead then
                    assert.are.equal(before, #wow.casts, "a buff was cast while you were dead")
                end
            end
            assert.is_true(tried > 0, "no press while dead with a favour owed")
            assert.are.same({}, wow.errors)
        end)
    end

    local UNREADABLE = {
        ["a secret"] = function() return wow.secret(true) end,
        ["an error"] = function() error("no") end,
        ["nothing"] = function() end,
    }
    for name, answer in pairs(UNREADABLE) do
        for _, kind in ipairs({ "favour", "request", "group member", "passerby" }) do
            it("offers the " .. kind .. " as before when the game answers " .. name .. " (red)", function()
                boot()
                _G.UnitIsDeadOrGhost = function(unit)
                    if unit == "player" then return answer() end
                    return false
                end
                slash("buffmode on")
                KINDS[kind]()
                ns.BuffButton.Refresh()
                assert.is_truthy(macro())
                wow.press(button)
                assert.are.equal(1, #wow.casts)
                assert.are.same({}, wow.errors)
            end)
        end
    end
end)
