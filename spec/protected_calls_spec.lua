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
        wow.enterCombat()
        assert.is_false(call(parent, "SetScale"))
        assert.is_false((pcall(other.SetParent, other, button)))
        assert.are.equal(_G.UIParent, other:GetParent())
        assert.is_true(call(other, "SetScale"))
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
