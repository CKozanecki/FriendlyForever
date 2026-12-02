-- Spec: #581
-- Moving the buff button from the options (Favours tab, "The buff button"):
-- the same move /friendly move does, and a reset to the default place.
local wow = require("spec.support.wow")

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

describe("Moving the buff button from the options (#581)", function()
    local ns, w, button

    local function boot(db)
        ns = wow.boot({ db = db })
        w = ns.Options.widgets
        button = ns.BuffButton.Frame()
        ns.Options.Open()
        wow.run(w.tabs.favours, "OnClick")
    end
    local function click(b) wow.run(b, "OnClick") end
    local function printedHas(text)
        for _, line in ipairs(wow.printed) do
            if line:find(text, 1, true) then return true end
        end
        return false
    end
    local function drag(point, x, y)
        button:ClearAllPoints()
        button:SetPoint(point, _G.UIParent, point, x, y)
    end
    local DEFAULT = { point = "CENTER", x = 0, y = -180 }

    before_each(function() boot() end)

    describe("the Move button (white)", function()
        it("unlocks and locks like /friendly move, and says what it does", function()
            assert.is_true(w.moveButton:IsShown())
            assert.are.equal("Move the buff button", w.moveButton:GetText())
            click(w.moveButton)
            assert.is_true(ns.db.buffBack.unlocked)
            assert.are.equal("Lock the buff button", w.moveButton:GetText())
            assert.is_true(button:IsShown(), "the button shows that it can be dragged")
            click(w.moveButton)
            assert.is_false(ns.db.buffBack.unlocked)
            assert.are.equal("Move the buff button", w.moveButton:GetText())
        end)

        it("matches the slash command in both directions", function()
            click(w.moveButton)
            local viaOptions = ns.db.buffBack.unlocked
            slash("move")
            assert.is_true(viaOptions)
            assert.is_false(ns.db.buffBack.unlocked, "the slash command locks what the button unlocked")
            slash("move")
            click(w.moveButton)
            assert.is_false(ns.db.buffBack.unlocked, "and the button locks what the slash command unlocked")
        end)

        it("saves the place when locking, through a reload and a relog", function()
            click(w.moveButton)
            drag("TOPLEFT", 100.4, -50.6)
            click(w.moveButton)
            assert.are.same({ point = "TOPLEFT", x = 100, y = -51 }, ns.db.buffBack.position)
            local saved = ns.db
            boot(saved)
            assert.are.same({ point = "TOPLEFT", x = 100, y = -51 }, ns.db.buffBack.position)
            local point, _, _, x, y = ns.BuffButton.Frame():GetPoint()
            assert.are.same({ "TOPLEFT", 100, -51 }, { point, x, y })
            assert.is_false(ns.db.buffBack.unlocked)
        end)

        it("shows Lock when it opens while the button is unlocked", function()
            slash("move")
            assert.are.equal("Lock the buff button", w.moveButton:GetText(), "with the options open already")
            slash("move")
            assert.are.equal("Move the buff button", w.moveButton:GetText())
        end)
    end)

    describe("Reset position (white)", function()
        it("puts the button back at the default place and locks it", function()
            click(w.moveButton)
            drag("TOPLEFT", 300, -20)
            click(w.resetPosition)
            assert.are.same(DEFAULT, ns.db.buffBack.position)
            assert.is_false(ns.db.buffBack.unlocked)
            local point, _, _, x, y = button:GetPoint()
            assert.are.same({ "CENTER", 0, -180 }, { point, x, y })
            assert.are.equal("Move the buff button", w.moveButton:GetText())
        end)

        it("matches Config.DEFAULTS, and gives a copy that changing can't spoil", function()
            click(w.resetPosition)
            local default = ns.Config.DEFAULTS.buffBack.position
            assert.are.same(default, ns.db.buffBack.position)
            assert.are_not.equal(default, ns.db.buffBack.position)
        end)
    end)

    describe("in combat (black)", function()
        it("refuses both with the message /friendly move gives, and changes nothing", function()
            slash("move")
            drag("TOPLEFT", 40, -40)
            slash("move")
            local before = { ns.db.buffBack.position.point, ns.db.buffBack.position.x, ns.db.buffBack.unlocked }
            wow.enterCombat()
            wow.printed = {}
            slash("move")
            local slashLine = wow.printed[#wow.printed]
            wow.printed = {}
            click(w.moveButton)
            assert.is_true(printedHas("can't move the buff button: it can't be moved in combat"))
            assert.is_truthy(slashLine:find("can't move the buff button: it can't be moved in combat", 1, true))
            wow.printed = {}
            click(w.resetPosition)
            assert.is_true(printedHas("can't move the buff button: it can't be moved in combat"))
            assert.are.same(before, { ns.db.buffBack.position.point, ns.db.buffBack.position.x,
                ns.db.buffBack.unlocked })
            assert.is_false(ns.db.buffBack.unlocked)
            wow.leaveCombat()
            assert.is_false(ns.db.buffBack.unlocked, "nothing waits to run after the fight")
            assert.are.equal("TOPLEFT", ns.db.buffBack.position.point)
        end)

        it("refuses an unlocked button's lock in combat, leaving it unlocked", function()
            click(w.moveButton)
            wow.enterCombat()
            click(w.moveButton)
            assert.is_true(ns.db.buffBack.unlocked)
            click(w.resetPosition)
            assert.is_true(ns.db.buffBack.unlocked)
            wow.leaveCombat()
        end)
    end)

    describe("damaged saved position (black)", function()
        it("is cleaned when the button is locked", function()
            boot({ buffBack = { position = { point = "TOP", x = 1 / 0, y = "up" } } })
            click(w.moveButton)
            click(w.moveButton)
            assert.are.same({ point = "TOP", x = ns.Config.MAX_OFFSET, y = 0 }, ns.db.buffBack.position)
        end)

        it("a section lost mid-session is healed by the Move click, which still works", function()
            for _, lost in ipairs({ "gone", 5, false }) do
                boot()
                ns.db.buffBack = lost
                click(w.moveButton)
                assert.is_true(ns.db.buffBack.unlocked, tostring(lost))
                assert.are.equal("Lock the buff button", w.moveButton:GetText())
                assert.are.same({}, wow.errors)
            end
        end)

        it("never stops a reset", function()
            for _, bad in ipairs({ "nope", 5, { point = "NOWHERE" }, { point = "TOP", x = 0 / 0 } }) do
                boot()
                ns.db.buffBack.position = bad
                click(w.resetPosition)
                assert.are.same(DEFAULT, ns.db.buffBack.position)
            end
            boot()
            ns.db.buffBack = "gone"
            click(w.resetPosition)
            assert.are.same(DEFAULT, ns.db.buffBack.position)
            assert.is_false(ns.db.buffBack.unlocked)
        end)
    end)

    describe("before the button exists (black)", function()
        it("still resets the saved place and lock", function()
            local frame, set = ns.BuffButton.Frame, ns.BuffButton.SetUnlocked
            ns.BuffButton.Frame = function() return nil end
            ns.BuffButton.SetUnlocked = function() return false, "the button isn't ready yet" end
            ns.db.buffBack.position = { point = "TOP", x = 9, y = 9 }
            ns.db.buffBack.unlocked = true
            click(w.resetPosition)
            ns.BuffButton.Frame, ns.BuffButton.SetUnlocked = frame, set
            assert.are.same(DEFAULT, ns.db.buffBack.position)
            assert.is_false(ns.db.buffBack.unlocked)
        end)
    end)

    describe("finding it (white)", function()
        it("/friendly find move lists the controls, and Start here mentions them", function()
            wow.printed = {}
            slash("find move")
            assert.is_true(printedHas("Move the buff button"))
            wow.printed = {}
            slash("find reset position")
            assert.is_true(printedHas("Reset position"))
            ns.Options.OpenStart()
            local text = ns.Options.widgets.start.moveNote:GetText()
            assert.is_truthy(text:find("move the buff button", 1, true))
            assert.is_truthy(text:find("Favours tab", 1, true))
        end)

        it("only shows on the Favours tab", function()
            for _, tab in ipairs(ns.Options.TABS) do
                if tab ~= ns.Options.FAVOURS_TAB then
                    click(w.tabs[tab])
                    assert.is_false(w.moveButton:IsShown(), tab)
                    assert.is_false(w.resetPosition:IsShown(), tab)
                end
            end
        end)
    end)

    it("adds no saved fields", function()
        local before = {}
        for k in pairs(ns.db.buffBack) do before[k] = true end
        click(w.moveButton)
        click(w.moveButton)
        click(w.resetPosition)
        for k in pairs(ns.db.buffBack) do assert.is_true(before[k], "new field " .. k) end
    end)
end)
