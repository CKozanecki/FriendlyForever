-- Spec: #636
-- The lines under the buff button and by the resurrect button are no wider
-- than their button, on two lines at most, and /friendly status gives them
-- whole. How the game draws them is checked in the UI simulator
-- (uitests/scenarios.lua); here, what the addon asks of the client.

local wow = require("spec.support.wow")

local MOTW, THORNS = 9885, 9910
local FORT, REZ = 10938, 20770
local LONG = "You can't shift into Dire Bear Form while something stops you from changing shape"
local GCD = "Spell is not ready yet."

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

-- The chat lines /friendly status prints that hold text.
local function inStatus(text)
    local from, n = #wow.printed, 0
    slash("status")
    for i = from + 1, #wow.printed do
        if wow.printed[i]:find(text, 1, true) then n = n + 1 end
    end
    return n
end

describe("The result lines (#636)", function()
    local ns, button, rez

    -- A druid with a stranger beside them who lacks both buffs, in buff mode.
    local function druid()
        ns = wow.boot({ before = function(state)
            state.class = "DRUID"
            state.knownSpells = { [MOTW] = true, [THORNS] = true }
        end })
        button = ns.BuffButton.Frame()
        ns.db.buffBack.passersBy = true
        slash("buffmode on")
        wow.addUnit("nameplate1", { name = "Bob", surname = "Stone", id = "Bob-Stone", class = "WARRIOR",
            auras = {} })
        ns.PassersBy.Fresh()
        ns.BuffButton.Refresh()
    end

    -- A priest with a dead party member and the resurrect button on.
    local function priest()
        ns = wow.boot({ db = { buffBack = { resurrect = true } }, before = function(state)
            state.class = "PRIEST"
            state.knownSpells = { [REZ] = true, [FORT] = true }
            state.mana = 5000
        end })
        button, rez = ns.BuffButton.Frame(), ns.ResurrectButton.Frame()
        wow.setGroup("party", { "Ann-Vale" })
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.killUnit("party1")
        wow.advance(0)
    end

    it("each is no wider than its button, and wraps onto two lines before it is cut (white)", function()
        priest()
        for _, each in ipairs({ button, rez }) do
            assert.are.equal(each:GetWidth(), each.result:GetWidth())
            assert.is_true(each.result:CanWordWrap())
            assert.are.equal(2, each.result:GetMaxLines())
        end
    end)

    it("/friendly status gives the last result in full, both buttons' (white)", function()
        druid()
        wow.state.castFailures["Bob-Stone"] = LONG
        wow.press(button)
        local buff = "Couldn't buff Bob Stone: " .. LONG
        assert.are.equal(buff, button.result:GetText())
        assert.are.equal(1, inStatus("last result: " .. buff))

        priest()
        assert.are.equal(1, inStatus("resurrect last result: nothing pressed yet"))
        wow.state.castFailures["Ann-Vale"] = LONG
        wow.press(rez)
        local line = "Couldn't resurrect Ann Vale: " .. LONG
        assert.are.equal(line, rez.result:GetText())
        assert.are.equal(1, inStatus("resurrect last result: " .. line))
        assert.are.same({}, wow.errors)
    end)

    it("a bug report holds each button's last result once (white)", function()
        druid()
        local report = ns.BugReport()
        local _, buff = report:gsub("\nlast result: ", "")
        local _, res = report:gsub("resurrect last result: ", "")
        assert.are.same({ 1, 1 }, { buff, res })
    end)

    it("a press in the global cooldown leaves the last result as it was, whichever of the game's failure and "
        .. "error text comes first (black)", function()
        for _, errorFirst in ipairs({ false, true }) do
            druid()
            wow.press(button)
            local gave = button.result:GetText()
            assert.matches("to Bob Stone", gave, 1, true)
            wow.state.errorBeforeFailed = errorFirst
            wow.state.castFailures["Bob-Stone"] = GCD
            wow.advance(0.1)
            wow.press(button)
            wow.advance(ns.BuffButton.ANSWER_WINDOW_SECONDS + 1)
            assert.are.equal(1, inStatus("last result: " .. gave), "error first: " .. tostring(errorFirst))
        end
    end)

    -- One press answered, then `count` presses the game hasn't answered yet.
    local function waiting(count)
        druid()
        wow.press(button)
        local gave = button.result:GetText()
        wow.state.castLatency = 60
        local casts = {}
        for i = 1, count do
            wow.advance(0.1)
            wow.press(button)
            casts[i] = { guid = wow.lastCastGuid, id = wow.casts[#wow.casts].id }
        end
        return gave, casts
    end

    local function failed(cast) wow.fire("UNIT_SPELLCAST_FAILED", "player", cast.guid, cast.id) end

    it("a cooldown press the game fails twice leaves the last result as it was (black)", function()
        local gave, casts = waiting(1)
        failed(casts[1])
        failed(casts[1])
        wow.uiError(GCD)
        assert.are.equal(1, inStatus("last result: " .. gave))
    end)

    it("a result that arrives before a cooldown press's error text stays the last one (black)", function()
        local gave, casts = waiting(2)
        failed(casts[2])
        wow.fire("UNIT_SPELLCAST_SUCCEEDED", "player", casts[1].guid, casts[1].id)
        local newer = button.result:GetText()
        assert.are_not.equal(gave, newer)
        wow.uiError(GCD)
        assert.are.equal(1, inStatus("last result: " .. newer))
        assert.are.same({}, wow.errors)
    end)

    it("the resurrect button leaves room for two lines of each result, and goes below when its own wouldn't fit "
        .. "above (white)", function()
        priest()
        local two = 2 + ns.BuffButton.RESULT_LINES * wow.LINE_HEIGHT.GameFontHighlightSmall
        assert.is_true(ns.ResurrectButton.BELOW_GAP >= two)
        assert.is_true(ns.ResurrectButton.RESULT_ROOM >= two)
        local room = ns.ResurrectButton.GAP + rez:GetHeight() + ns.ResurrectButton.RESULT_ROOM
        _G.UIParent.top, button.top = 768, 768 - room
        ns.ResurrectButton.Refresh()
        assert.are.equal("BOTTOM", (rez:GetPoint(1)), "just room: above")
        button.top = 768 - room + 1
        ns.ResurrectButton.Refresh()
        assert.are.equal("TOP", (rez:GetPoint(1)), "no room for the line: below")
    end)
end)
