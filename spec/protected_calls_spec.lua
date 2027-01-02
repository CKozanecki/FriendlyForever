-- Spec: #656
-- The simulated client refuses the other calls the game protects on a secure
-- button in combat, and a fight ends a drag of the buff button.
local wow = require("spec.support.wow")

describe("The simulated client's other protected calls in combat (#656)", function()
    local button, parent

    before_each(function()
        wow.boot({})
        parent = _G.CreateFrame("Frame", nil, _G.UIParent)
        button = _G.CreateFrame("Button", nil, parent, "SecureActionButtonTemplate")
    end)

    local CALLS = {
        SetParent = { _G.UIParent }, SetAllPoints = {}, SetScale = { 2 }, StartMoving = {}, StartSizing = {},
        StopMovingOrSizing = {}, SetFrameStrata = { "HIGH" }, SetFrameLevel = { 3 }, Raise = {}, Lower = {},
        SetToplevel = { true }, EnableKeyboard = { true }, EnableMouse = { true }, EnableMouseWheel = { true },
        SetClampedToScreen = { true }, SetHitRectInsets = { 0, 0, 0, 0 }, SetID = { 1 },
        RegisterForClicks = { "AnyUp" }, RegisterForDrag = { "LeftButton" },
    }

    local function call(frame, name) return pcall(frame[name], frame, unpack(CALLS[name])) end

    for name in pairs(CALLS) do
        it("refuses " .. name .. " on a secure button in combat only (white)", function()
            assert.is_true(call(button, name))
            wow.enterCombat()
            local ok, err = call(button, name)
            assert.is_false(ok)
            assert.matches(name, err, 1, true)
            wow.leaveCombat()
            assert.is_true(call(button, name))
        end)
    end

    it("refuses scaling a frame that holds a secure button, and parenting onto the button (black)", function()
        local other = _G.CreateFrame("Frame", nil, _G.UIParent)
        local child = _G.CreateFrame("Frame", nil, button)
        wow.enterCombat()
        assert.is_false(call(parent, "SetScale"))
        assert.is_false((pcall(other.SetParent, other, button)))
        assert.is_false((pcall(other.SetParent, other, child)))
        assert.are.equal(_G.UIParent, other:GetParent())
        assert.is_true(call(other, "SetScale"))
        -- UIParent holds the button, and still takes new children in combat.
        assert.is_true((pcall(other.SetParent, other, _G.UIParent)))
    end)

    it("refuses re-anchoring or re-parenting a secure button's own text and textures (black)", function()
        local parts = { button:CreateFontString(), button:CreateTexture() }
        wow.enterCombat()
        for _, part in ipairs(parts) do
            assert.is_false((pcall(part.SetAllPoints, part, button)))
            assert.is_false((pcall(part.SetParent, part, _G.UIParent)))
        end
        wow.leaveCombat()
        for _, part in ipairs(parts) do
            part:SetAllPoints(button)
            part:SetParent(_G.UIParent)
        end
    end)

    it("anchors to the given frame's corners with SetAllPoints (white)", function()
        local other = _G.CreateFrame("Frame", nil, _G.UIParent)
        other:SetAllPoints(button)
        assert.are.equal(2, other:GetNumPoints())
        local _, to = other:GetPoint(2)
        assert.are.equal(button, to)
    end)

    it("allows SetMovable, SetUserPlaced and SetAlpha in combat (black)", function()
        wow.enterCombat()
        button:SetMovable(true)
        button:SetUserPlaced(false)
        button:SetAlpha(0.5)
    end)
end)

describe("Dragging the buff button into a fight (#656)", function()
    local ns, button

    before_each(function()
        ns = wow.boot({})
        button = ns.BuffButton.Frame()
        assert.is_true(ns.BuffButton.SetUnlocked(true))
        wow.run(button, "OnDragStart")
        assert.is_true(button.moving)
    end)

    it("ends the drag as the fight starts, and does nothing at the release (white)", function()
        wow.enterCombat()
        assert.is_false(button.moving)
        wow.run(button, "OnDragStop")
        assert.are.same({}, wow.errors)
    end)

    -- The resurrect button's own handler may run first: nothing of the drag
    -- may show it again in the fight.
    it("doesn't refresh the resurrect button as the fight starts (black)", function()
        local refreshes = 0
        local real = ns.ResurrectButton.Refresh
        ns.ResurrectButton.Refresh = function() refreshes = refreshes + 1; return real() end
        ns.BuffButton.OnCombatStart()
        assert.are.equal(0, refreshes)
        assert.is_false(button.moving)
    end)

    it("ends the drag after the fight when combat locked the button before the event (black)", function()
        wow.state.inCombat = true
        wow.fire("PLAYER_REGEN_DISABLED")
        assert.is_true(button.moving, "nothing protected can be called")
        wow.run(button, "OnDragStop")
        assert.are.same({}, wow.errors)
        local refreshes = 0
        local real = ns.ResurrectButton.Refresh
        ns.ResurrectButton.Refresh = function() refreshes = refreshes + 1; return real() end
        wow.leaveCombat()
        assert.is_false(button.moving)
        assert.is_true(refreshes > 0)
        assert.are.same({}, wow.errors)
    end)

    it("does at the fight's start what the release does: not user-placed, the result line placed (white)", function()
        local placed
        button.SetUserPlaced = function(_, on) placed = on end
        button.bottom, _G.UIParent.bottom = 10, 0
        wow.enterCombat()
        assert.is_false(placed)
        assert.are.equal("BOTTOM", (button.result:GetPoint()), "the line goes above a button at the bottom")
    end)

    it("places the resurrect button after ending a drag the fight's start couldn't (white)", function()
        wow.state.inCombat = true
        ns.BuffButton.OnCombatStart()
        wow.state.inCombat = false
        local refreshes = 0
        ns.ResurrectButton.Refresh = function() refreshes = refreshes + 1 end
        ns.BuffButton.OnCombatEnd()
        assert.is_true(refreshes > 0)
        assert.is_false(button.moving)
    end)

    it("doesn't start a drag in combat, and does again after (black)", function()
        wow.run(button, "OnDragStop")
        wow.enterCombat()
        wow.run(button, "OnDragStart")
        assert.is_false(button.moving)
        assert.are.same({}, wow.errors)
        wow.leaveCombat()
        wow.run(button, "OnDragStart")
        assert.is_true(button.moving)
    end)

    it("doesn't drag a locked button whose drag is still registered (black)", function()
        wow.run(button, "OnDragStop")
        ns.db.buffBack.unlocked = false
        wow.run(button, "OnDragStart")
        assert.is_false(button.moving)
    end)

    it("leaves a finished drag alone when a fight starts (black)", function()
        wow.run(button, "OnDragStop")
        local stops = 0
        button.StopMovingOrSizing = function() stops = stops + 1 end
        wow.enterCombat()
        assert.are.equal(0, stops)
    end)

    it("is harmless to release after the fight, and drags again (black)", function()
        wow.enterCombat()
        wow.leaveCombat()
        wow.run(button, "OnDragStop")
        wow.run(button, "OnDragStart")
        assert.is_true(button.moving)
        wow.run(button, "OnDragStop")
        assert.is_false(button.moving)
        assert.are.same({}, wow.errors)
    end)
end)
