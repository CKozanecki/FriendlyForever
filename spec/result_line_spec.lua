-- Spec: #636, #645, #651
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

    -- The screen's bottom edge (#645). The simulated client lays nothing out,
    -- so a spec says where the edges are, and reads the line's anchors.
    local function lineHeight() return ns.BuffButton.RESULT_LINES * wow.LINE_HEIGHT.GameFontHighlightSmall end

    -- The buff button with its bottom `above` the screen's, showing a result.
    local function atHeight(above)
        _G.UIParent.bottom, button.bottom = 0, above
        ns.BuffButton.Refresh()
        assert.matches("to Bob Stone", button.result:GetText(), 1, true)
    end

    -- Where two lines of the result end, from the screen's bottom.
    local function lineBottom()
        local point, to, toPoint, _, y = button.result:GetPoint(1)
        if point == "TOP" then
            assert.are.equal(button, to)
            assert.are.equal("BOTTOM", toPoint)
            return button.bottom + y - lineHeight()
        end
        -- Above the button: by its top, or by its mode line's.
        assert.are.equal("BOTTOM", point)
        assert.is_true(to == button or to == button.mode)
        assert.are.equal("TOP", toPoint)
        assert.is_true(y >= 0)
        return button.bottom + button:GetHeight() + y
    end

    local function gave()
        druid()
        wow.press(button)
    end

    it("with the buff button against the screen's bottom, its result line is on screen, above the button and "
        .. "its mode line (white)", function()
        gave()
        atHeight(0)
        assert.is_true(lineBottom() >= 0, "the result line ends below the screen")
        local point, to, toPoint = button.result:GetPoint(1)
        assert.are.same({ "BOTTOM", button.mode, "TOP" }, { point, to, toPoint })
        assert.are.equal(1, button.result:GetNumPoints())
    end)

    it("with no mode line, the line above sits on the button itself, and moves onto the mode line when buff mode "
        .. "brings one (white)", function()
        gave()
        slash("buffmode off")
        wow.advance(0.1)
        _G.UIParent.bottom, button.bottom = 0, 0
        ns.BuffButton.Refresh()
        assert.are.equal("", button.mode:GetText())
        local point, to, toPoint = button.result:GetPoint(1)
        assert.are.same({ "BOTTOM", button, "TOP" }, { point, to, toPoint })
        slash("buffmode on")
        ns.BuffButton.Refresh()
        assert.are_not.equal("", button.mode:GetText())
        assert.are.equal(button.mode, select(2, button.result:GetPoint(1)))
        assert.are.equal(1, button.result:GetNumPoints())
        assert.are.same({}, wow.errors)
    end)

    it("the line stays under the button while two lines of it fit there, and goes back under it when the button "
        .. "is dragged up (white)", function()
        gave()
        local room = ns.BuffButton.RESULT_ROOM
        assert.is_true(room >= 2 + lineHeight())
        atHeight(room)
        assert.are.equal("TOP", (button.result:GetPoint(1)), "just room: below")
        assert.is_true(lineBottom() >= 0)
        atHeight(room - 1)
        assert.are.equal("BOTTOM", (button.result:GetPoint(1)), "no room: above")
        -- A drag's end places it at once.
        button.bottom = 300
        button:GetScript("OnDragStop")(button)
        assert.are.equal("TOP", (button.result:GetPoint(1)))
        assert.are.equal(1, button.result:GetNumPoints())
        button.bottom = 0
        button:GetScript("OnDragStop")(button)
        assert.are.equal("BOTTOM", (button.result:GetPoint(1)))
        assert.are.same({}, wow.errors)
    end)

    -- The tooltip under the pointer after a click must not hide the line.
    it("with the line above the button, the button's tooltip opens above the line, and as usual once it is under "
        .. "the button again (white)", function()
        gave()
        local function hover()
            button:GetScript("OnEnter")(button)
            return _G.GameTooltip.anchorType
        end
        atHeight(0)
        assert.are.equal("ANCHOR_NONE", hover())
        local point, to, toPoint, _, y = _G.GameTooltip:GetPoint(1)
        assert.are.same({ "BOTTOM", button, "TOP" }, { point, to, toPoint })
        local mode = 2 + ns.BuffButton.MODE_LINES * wow.LINE_HEIGHT.GameFontHighlightSmall
        assert.is_true(y >= mode + 2 + lineHeight(), "the tooltip is over the result line: " .. y)
        slash("buffmode off")
        wow.advance(0.1)
        ns.BuffButton.Refresh()
        hover()
        y = select(5, _G.GameTooltip:GetPoint(1))
        assert.are.equal(ns.BuffButton.RESULT_ROOM, y, "no mode line: just above the result line")
        _G.UIParent.bottom, button.bottom = 0, 300
        ns.BuffButton.Refresh()
        assert.are.equal("ANCHOR_TOP", hover())
        assert.are.equal(0, _G.GameTooltip:GetNumPoints())
        assert.are.same({}, wow.errors)
    end)

    -- The resurrect button's tooltip (#651).
    local function hoverRez()
        rez:GetScript("OnEnter")(rez)
        return _G.GameTooltip.anchorType
    end

    local function tooltipAt()
        local point, to, toPoint, x, y = _G.GameTooltip:GetPoint(1)
        return point, to, toPoint, x, y
    end

    -- The resurrect button above the buff button, its top `below` under the
    -- screen's, and a tooltip `height` tall.
    local function rezAt(below, height)
        priest()
        _G.UIParent.top, _G.UIParent.right = 768, 1024
        rez.top, rez.right = 768 - below, 500
        _G.GameTooltip.height, _G.GameTooltip.width = height, 200
    end

    it("with the resurrect button's result line above it, its tooltip opens above the line (white)", function()
        rezAt(500, 150)
        assert.are.equal("ANCHOR_NONE", hoverRez())
        local point, to, toPoint, _, y = tooltipAt()
        assert.are.same({ "BOTTOM", rez, "TOP" }, { point, to, toPoint })
        assert.is_true(y >= 2 + lineHeight(), "the tooltip is over the result line: " .. y)
        assert.are.equal(1, _G.GameTooltip:GetNumPoints())
        assert.are.same({}, wow.errors)
    end)

    it("near the screen's top, where it can't go above the line, the resurrect tooltip opens beside the button "
        .. "(white)", function()
        rezAt(ns.ResurrectButton.RESULT_ROOM + 150, 150)
        hoverRez()
        assert.are.equal("BOTTOM", (tooltipAt()), "just room: above")
        _G.GameTooltip.height = 151
        hoverRez()
        local point, to, toPoint = tooltipAt()
        assert.are.same({ "TOPLEFT", rez, "TOPRIGHT" }, { point, to, toPoint })
        assert.are.equal(1, _G.GameTooltip:GetNumPoints())
        -- At the screen's right edge, on the left.
        rez.right = 825
        hoverRez()
        point, to, toPoint = tooltipAt()
        assert.are.same({ "TOPRIGHT", rez, "TOPLEFT" }, { point, to, toPoint })
        rez.right = 824
        hoverRez()
        assert.are.equal("TOPLEFT", (tooltipAt()), "just room: on the right")
    end)

    it("with the resurrect button below the buff button, its line under it, the tooltip opens above as usual "
        .. "(white)", function()
        priest()
        local room = ns.ResurrectButton.GAP + rez:GetHeight() + ns.ResurrectButton.RESULT_ROOM
        _G.UIParent.top, button.top = 768, 768 - room + 1
        ns.ResurrectButton.Refresh()
        assert.are.equal("TOP", (rez:GetPoint(1)))
        rez.top, _G.GameTooltip.height = 768, 500
        assert.are.equal("ANCHOR_TOP", hoverRez())
        assert.are.equal(0, _G.GameTooltip:GetNumPoints())
    end)

    it("with both buttons' lines above, at the screen's bottom, the resurrect tooltip clears its own line (white)",
        function()
        priest()
        _G.UIParent.bottom, button.bottom = 0, 0
        ns.BuffButton.Refresh()
        _G.UIParent.top, rez.top, _G.GameTooltip.height = 768, 200, 150
        assert.are.equal("ANCHOR_NONE", hoverRez())
        assert.are.equal("BOTTOM", (tooltipAt()))
    end)

    it("an edge or size the game won't say leaves the resurrect tooltip above the line (black)", function()
        local unreadable = { function() return wow.secret(1) end, function() end, function() error("no") end,
            function() return 0 / 0 end }
        for _, answer in ipairs(unreadable) do
            for _, what in ipairs({ { "rez", "GetTop" }, { "UIParent", "GetTop" }, { "GameTooltip", "GetHeight" } }) do
                rezAt(0, 500)
                local frame = what[1] == "rez" and rez or _G[what[1]]
                frame[what[2]] = answer
                hoverRez()
                assert.are.equal("BOTTOM", (tooltipAt()), what[1] .. " " .. what[2])
                assert.are.same({}, wow.errors)
            end
        end
    end)

    it("an edge the game won't say keeps the line under the button (black)", function()
        gave()
        for _, bad in ipairs({ "nil", "secret", "string", "nan" }) do
            local value
            if bad == "secret" then value = wow.secret(0) elseif bad == "string" then value = "0"
            elseif bad == "nan" then value = 0 / 0 end
            _G.UIParent.bottom, button.bottom = 0, value
            ns.BuffButton.Refresh()
            assert.are.equal("TOP", (button.result:GetPoint(1)), bad)
            _G.UIParent.bottom, button.bottom = value, 0
            ns.BuffButton.Refresh()
            assert.are.equal("TOP", (button.result:GetPoint(1)), bad .. " screen")
        end
        -- A secret number is a number to type(): it is still not compared.
        local real = _G.issecretvalue
        _G.issecretvalue = function(value) return value == -7.5 or (real and real(value)) or false end
        _G.UIParent.bottom, button.bottom = 0, -7.5
        ns.BuffButton.Refresh()
        _G.issecretvalue = real
        assert.are.equal("TOP", (button.result:GetPoint(1)), "a secret number")
        assert.are.same({}, wow.errors)
    end)

    it("in combat nothing of it moves, the buff button and the resurrect button included (black)", function()
        gave()
        atHeight(300)
        local before = { button.result:GetPoint(1) }
        local buttonAt = { button:GetPoint(1) }
        wow.enterCombat()
        button.bottom = 0
        button:GetScript("OnDragStop")(button)
        ns.BuffButton.Refresh()
        assert.are.same(before, { button.result:GetPoint(1) })
        assert.are.same(buttonAt, { button:GetPoint(1) })
        assert.are.same({}, wow.errors)
        wow.leaveCombat()
        assert.are.equal("BOTTOM", (button.result:GetPoint(1)))
    end)

    -- The simulated client lets a protected frame's anchors change in combat,
    -- so the anchors themselves are read.
    it("in combat the resurrect button isn't moved either, up or down, and is moved once the fight ends "
        .. "(black)", function()
        priest()
        _G.UIParent.top, _G.UIParent.bottom = 768, 0
        local function drag(bottom)
            button.top, button.bottom = bottom + 44, bottom
            button:GetScript("OnDragStop")(button)
            ns.ResurrectButton.Refresh()
        end
        for _, to in ipairs({ 724, 0 }) do
            drag(300)
            local before = { rez:GetPoint(1) }
            wow.enterCombat()
            drag(to)
            assert.are.same(before, { rez:GetPoint(1) }, "moved in combat: " .. to)
            wow.leaveCombat()
            ns.BuffButton.Refresh()
            assert.are_not.same(before, { rez:GetPoint(1) }, "not moved after the fight: " .. to)
        end
        assert.are.same({}, wow.errors)
    end)

    it("the buff button stays where it was dragged, and the resurrect button moves up clear of the line above it "
        .. "(white)", function()
        priest()
        _G.UIParent.top, _G.UIParent.bottom = 768, 0
        button.top, button.bottom = 44, 0
        local buttonAt = { button:GetPoint(1) }
        button:GetScript("OnDragStop")(button)
        assert.are.same(buttonAt, { button:GetPoint(1) })
        local _, to, _, _, y = rez:GetPoint(1)
        assert.are.equal(button, to)
        -- Two lines of the mode line, then two of the result, each 2 up.
        local mode = 2 + ns.BuffButton.MODE_LINES * wow.LINE_HEIGHT.GameFontHighlightSmall
        assert.is_true(y >= mode + 2 + lineHeight(), "the resurrect button is over the result line: " .. y)
        assert.are.equal("BOTTOM", (rez:GetPoint(1)))
        button.top, button.bottom = 344, 300
        button:GetScript("OnDragStop")(button)
        assert.are.equal(ns.ResurrectButton.GAP, select(5, rez:GetPoint(1)))
        assert.are.same({}, wow.errors)
    end)

    it("on a screen too short for both, the resurrect button stays above: there is no room under the buff button "
        .. "either (black)", function()
        priest()
        _G.UIParent.top, _G.UIParent.bottom = 100, 0
        button.top, button.bottom = 44, 0
        button:GetScript("OnDragStop")(button)
        assert.are.equal("BOTTOM", (rez:GetPoint(1)))
        assert.are.same({}, wow.errors)
    end)
end)
