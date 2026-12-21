-- Spec: #28, #76, #46, #384, #491, #612
-- Buff mode: a key of your choice lent to the buff-back button while it's
-- on, handed back when it ends and during fights.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local MOTW, MOTW_1 = 9885, 1126
local INTELLECT = 10157

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

local function printedHas(fragment)
    for _, line in ipairs(wow.printed) do
        if line:find(fragment, 1, true) then return true end
    end
    return false
end

-- The keys lent right now: { [key] = button name }.
local function lent()
    local out = {}
    for key, o in pairs(wow.state.overrides) do out[key] = o.button end
    return out
end

describe("Buff mode", function()
    local ns, button

    local function boot(db)
        ns = wow.boot({ db = db, before = function(state)
            state.class = "DRUID"
            state.knownSpells = { [MOTW_1] = true, [MOTW] = true }
        end })
        button = ns.BuffButton.Frame()
    end

    -- Someone owes you a favour, so the button holds a cast.
    local function owed(name)
        name = name or "Bob"
        wow.addUnit("nameplate1", { name = name, surname = "Stone", class = "WARRIOR", id = name .. "-Stone" })
        wow.gainBuff({ sourceUnit = "nameplate1", name = "Arcane Intellect", spellId = INTELLECT })
    end

    before_each(function() boot() end)

    describe("lending the key", function()
        it("lends the mouse wheel to the button while on, and gives it back when off", function()
            owed()
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal(0, #wow.casts, "off: the wheel does its own job")
            assert.are.same({ key = "MOUSEWHEELUP", action = "default" }, wow.keyActions[1])
            slash("buffmode on")
            assert.are.same({ MOUSEWHEELUP = "FriendlyForeverBuffButton" }, lent())
            assert.is_true(wow.state.overrides.MOUSEWHEELUP.priority)
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal(1, #wow.casts, "on: the wheel presses the button")
            assert.are.equal("Bob-Stone", wow.casts[1].target)
            slash("buffmode off")
            assert.are.same({}, lent(), "no override left")
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal(1, #wow.casts)
            assert.are.equal("default", wow.keyActions[2].action)
        end)

        it("never casts by itself: only a press of the lent key does", function()
            owed()
            slash("buffmode on")
            wow.advance(60)
            assert.are.equal(0, #wow.casts)
        end)

        it("switches with no argument, and with its key binding", function()
            slash("buffmode")
            assert.is_true(ns.BuffMode.IsOn())
            _G.FriendlyForever_ToggleBuffMode()
            assert.is_false(ns.BuffMode.IsOn())
            assert.are.same({}, lent())
            local xml = wow.readFile("Bindings.xml")
            assert.is_truthy(xml:find('<Binding name="FRIENDLYFOREVER_BUFFMODE" category="BINDING_HEADER_FRIENDLYFOREVER">'
                .. "FriendlyForever_ToggleBuffMode()</Binding>", 1, true))
            assert.are.equal("Friendly Forever: buff mode on/off", _G.BINDING_NAME_FRIENDLYFOREVER_BUFFMODE)
        end)

        it("says what it did", function()
            slash("buffmode on")
            assert.is_true(printedHas("buff mode on: MOUSEWHEELUP presses the buff button."))
            slash("buffmode off")
            assert.is_true(printedHas("buff mode off."))
            wow.printed = {}
            slash("buffmode sideways")
            assert.is_true(printedHas("/friendly buffmode [on | off | key <key>]"))
        end)

        it("uses the game's name for the key in messages", function()
            wow.state.bindingText = { MOUSEWHEELUP = "Mouse Wheel Up" }
            slash("buffmode on")
            assert.is_true(printedHas("buff mode on: Mouse Wheel Up presses the buff button."))
            assert.are.equal(ns.Colours.Text("title", "Buff mode:") .. " Mouse Wheel Up", button.mode:GetText())
        end)

        it("lends the key once, not again on every re-check", function()
            owed()
            local calls = 0
            local real = _G.SetOverrideBindingClick
            _G.SetOverrideBindingClick = function(...) calls = calls + 1; return real(...) end
            slash("buffmode on")
            wow.advance(60)
            wow.fire("PLAYER_TARGET_CHANGED")
            assert.are.equal(1, calls)
        end)

        it("is off after a reload, with no key lent", function()
            slash("buffmode on")
            boot(_G.FriendlyForeverDB)
            assert.is_false(ns.BuffMode.IsOn())
            assert.are.same({}, lent())
        end)
    end)

    describe("the button", function()
        it("shows buff mode above it, and stays up saying why when there's nothing to buff", function()
            assert.is_false(button:IsShown())
            slash("buffmode on")
            assert.is_true(button:IsShown())
            assert.are.equal(ns.Colours.Text("title", "Buff mode:") .. " MOUSEWHEELUP", button.mode:GetText())
            assert.are.equal("Buff mode", button.title:GetText())
            assert.are.equal("you're not in a group", button.subtitle:GetText())
            owed()
            assert.are.equal("Bob Stone", button.title:GetText(), "a favour shows as usual")
            slash("buffmode off")
            assert.are.equal("", button.mode:GetText())
        end)

        it("hides again when buff mode ends with nothing to buff", function()
            slash("buffmode on")
            slash("buffmode off")
            assert.is_false(button:IsShown())
        end)

        it("is in /friendly buffback", function()
            slash("buffback")
            assert.is_true(printedHas("buff mode: off (key: MOUSEWHEELUP)"))
            owed() -- something the key can cast (#612)
            slash("buffmode on")
            wow.printed = {}
            slash("buffback")
            assert.is_true(printedHas("buff mode: on, MOUSEWHEELUP presses the button"))
        end)
    end)

    describe("choosing the key", function()
        local function chooser() return ns.Options.widgets.buffModeKey end

        it("takes the next key you press, with modifiers, and lends that one", function()
            wow.run(ns.Options.widgets.tabs.buffs, "OnClick")
            assert.is_true(chooser():IsShown())
            assert.are.equal("Buff mode key: MOUSEWHEELUP", chooser():GetText())
            owed() -- something the key can cast (#612)
            slash("buffmode on")
            wow.run(chooser(), "OnClick")
            assert.are.equal(ns.Options.KEY_PROMPT, chooser():GetText())
            wow.state.mods = { shift = true }
            wow.keyDown("LSHIFT") -- a modifier alone isn't a key
            wow.keyDown("F")
            assert.are.equal("SHIFT-F", ns.db.buffBack.buffModeKey)
            assert.are.equal("Buff mode key: SHIFT-F", chooser():GetText())
            assert.are.same({ ["SHIFT-F"] = "FriendlyForeverBuffButton" }, lent(), "the new key, and only it")
        end)

        it("takes the mouse wheel and side mouse buttons", function()
            wow.run(chooser(), "OnClick")
            wow.wheel(-1)
            assert.are.equal("MOUSEWHEELDOWN", ns.db.buffBack.buffModeKey)
            wow.run(chooser(), "OnClick")
            wow.run(ns.Options.widgets.keyCapture, "OnMouseDown", "Button4")
            assert.are.equal("BUTTON4", ns.db.buffBack.buffModeKey)
            wow.run(chooser(), "OnClick")
            wow.run(ns.Options.widgets.keyCapture, "OnMouseDown", "LeftButton")
            assert.are.equal(ns.Options.KEY_PROMPT, chooser():GetText(), "left and right clicks are ignored")
        end)

        it("cancels with Esc, and stops listening once done", function()
            wow.run(chooser(), "OnClick")
            wow.keyDown("ESCAPE")
            assert.are.equal("MOUSEWHEELUP", ns.db.buffBack.buffModeKey)
            assert.are.equal("Buff mode key: MOUSEWHEELUP", chooser():GetText())
            assert.is_false(ns.Options.widgets.keyCapture.keyboard)
            wow.keyDown("G")
            assert.are.equal("MOUSEWHEELUP", ns.db.buffBack.buffModeKey)
        end)

        it("doesn't start in a fight", function()
            wow.run(ns.Options.widgets.tabs.buffs, "OnClick") -- where the button is (#491)
            wow.enterCombat()
            wow.run(chooser(), "OnClick")
            assert.are.equal("Buff mode key: MOUSEWHEELUP", chooser():GetText())
            assert.is_true(printedHas("keys can't be changed in a fight."))
            assert.are.same({}, wow.errors)
        end)

        it("can be set with /friendly buffmode key, and refuses keys it mustn't lend", function()
            slash("buffmode key mousewheeldown")
            assert.are.equal("MOUSEWHEELDOWN", ns.db.buffBack.buffModeKey)
            for _, bad in ipairs({ "ESCAPE", "SHIFT-ENTER", "LSHIFT", "a b", "CTRL-", "F|cff", "BUTTON1",
                "CTRL-BUTTON2", "/", "--", "..", "SHIFT-", string.rep("A", 41) }) do
                local ok, why = ns.BuffMode.SetKey(bad)
                assert.is_false(ok, bad)
                assert.are.equal("that isn't a key buff mode can use", why)
            end
            for _, good in ipairs({ "-", "SHIFT--", ",", "SHIFT-.", "`", "\\", "=", "ALT-CTRL-SHIFT-F12", "BUTTON5" }) do
                assert.is_true(ns.BuffMode.SetKey(good), good)
            end
            wow.state.bindings.F9 = "FRIENDLYFOREVER_BUFFMODE"
            assert.are.same({ false, "that key turns buff mode on and off" }, { ns.BuffMode.SetKey("F9") })
            assert.are.equal("BUTTON5", ns.db.buffBack.buffModeKey)
        end)

        it("stops waiting for a key when a fight starts, so your keys reach your abilities", function()
            wow.run(chooser(), "OnClick")
            assert.is_true(ns.Options.widgets.keyCapture.mouse)
            wow.enterCombat()
            assert.is_false(ns.Options.widgets.keyCapture.keyboard)
            assert.is_false(ns.Options.widgets.keyCapture.mouse)
            assert.are.equal("Buff mode key: MOUSEWHEELUP", chooser():GetText())
            wow.keyDown("1")
            assert.are.equal("MOUSEWHEELUP", ns.db.buffBack.buffModeKey)
            -- Even a key that reached it in the fight is ignored.
            wow.run(ns.Options.widgets.keyCapture, "OnKeyDown", "2")
            assert.are.equal("MOUSEWHEELUP", ns.db.buffBack.buffModeKey)
            assert.are.same({}, wow.errors)
        end)
    end)

    describe("fights", function()
        it("hands the key back as a fight starts, and lends it again after", function()
            owed()
            slash("buffmode on")
            wow.enterCombat()
            assert.are.same({}, lent())
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal(0, #wow.casts)
            assert.are.equal("default", wow.keyActions[#wow.keyActions].action, "the wheel zooms in the fight")
            wow.leaveCombat()
            assert.are.same({ MOUSEWHEELUP = "FriendlyForeverBuffButton" }, lent())
            assert.are.same({}, wow.errors)
        end)

        it("turning it on in a fight waits for the fight to end, without an error", function()
            owed() -- something the key can cast (#612)
            wow.enterCombat()
            slash("buffmode on")
            assert.are.same({}, lent())
            assert.is_true(printedHas("buff mode will turn on when this fight ends."))
            slash("buffback")
            assert.is_true(printedHas("buff mode: on, waiting for the fight to end"))
            wow.advance(30)
            assert.are.same({}, lent())
            wow.leaveCombat()
            assert.are.same({ MOUSEWHEELUP = "FriendlyForeverBuffButton" }, lent())
            assert.are.same({}, wow.errors)
        end)

        it("turning it off in a fight takes effect when it ends", function()
            slash("buffmode on")
            wow.enterCombat()
            _G.FriendlyForever_ToggleBuffMode()
            assert.is_true(printedHas("buff mode will turn off when this fight ends."))
            wow.leaveCombat()
            assert.are.same({}, lent())
            assert.are.same({}, wow.errors)
        end)

        it("after a reload mid-fight, waits for the button before lending", function()
            boot()
            wow.reset()
            ns = wow.boot({ before = function(state)
                state.inCombat = true
                state.class = "DRUID"
                state.knownSpells = { [MOTW_1] = true, [MOTW] = true }
            end })
            slash("buffmode on")
            assert.is_nil(ns.BuffButton.Frame())
            wow.state.inCombat = false
            wow.fire("PLAYER_REGEN_ENABLED")
            assert.is_truthy(ns.BuffButton.Frame())
            -- Nothing the key can cast yet (#612): it does its own job.
            assert.are.same({}, lent())
            owed()
            wow.advance(0)
            assert.are.same({ MOUSEWHEELUP = "FriendlyForeverBuffButton" }, lent())
            assert.are.same({}, wow.errors)
        end)
    end)

    describe("unusable keys and settings", function()
        it("repairs a damaged saved key to the mouse wheel", function()
            for _, damaged in ipairs({ 42, "ESCAPE", "", "not a key", {} }) do
                boot({ buffBack = { buffModeKey = damaged } })
                assert.are.equal("MOUSEWHEELUP", ns.db.buffBack.buffModeKey)
            end
            boot({ buffBack = { buffModeKey = "CTRL-BUTTON4" } })
            assert.are.equal("CTRL-BUTTON4", ns.db.buffBack.buffModeKey)
        end)

        it("falls back to the mouse wheel, with a message, for a key damaged mid-session", function()
            ns.db.buffBack.buffModeKey = "ESCAPE"
            owed() -- something the key can cast (#612)
            slash("buffmode on")
            assert.are.same({ MOUSEWHEELUP = "FriendlyForeverBuffButton" }, lent())
            assert.is_true(printedHas("buff mode: the saved key isn't one that can be used; using MOUSEWHEELUP."))
            wow.printed = {}
            wow.advance(30) -- re-checks don't repeat the message
            assert.is_false(printedHas("saved key"))
        end)

        it("falls back to the mouse wheel when the game won't lend a key, and turns off if it won't lend that", function()
            ns.db.buffBack.buffModeKey = "F"
            wow.state.unbindable = { F = true }
            owed() -- something the key can cast (#612)
            slash("buffmode on")
            assert.are.same({ MOUSEWHEELUP = "FriendlyForeverBuffButton" }, lent())
            assert.is_true(printedHas("buff mode: the game wouldn't lend F; using MOUSEWHEELUP."))
            slash("buffmode off")
            wow.state.unbindable.MOUSEWHEELUP = true
            slash("buffmode on")
            assert.are.same({}, lent())
            assert.is_false(ns.BuffMode.IsOn())
            assert.is_true(printedHas("buff mode is off: the game wouldn't lend a key to the buff button."))
            assert.are.same({}, wow.errors)
        end)

        it("ends when the addon or Offer my buff back is switched off, saying so, and won't turn on then", function()
            slash("buffmode on")
            slash("off")
            assert.are.same({}, lent())
            assert.is_false(ns.BuffMode.IsOn())
            assert.is_true(printedHas("buff mode off: the addon or \"Offer my buff back\" (Favours tab) is switched off."))
            slash("on")
            assert.are.same({}, lent(), "it doesn't quietly take the key again")
            slash("buffmode on")
            ns.db.buffBack.enabled = false
            ns.BuffButton.Refresh()
            assert.are.same({}, lent())
            assert.is_false(ns.BuffMode.IsOn())
            slash("buffback")
            assert.is_true(printedHas("buff mode: off (key: MOUSEWHEELUP)"))
            slash("buffmode on")
            assert.is_false(ns.BuffMode.IsOn())
            assert.is_true(printedHas("buff mode needs the addon and \"Offer my buff back\" (Favours tab) switched on."))
        end)

        it("keeps working when Buff Back's settings are damaged mid-session", function()
            owed() -- something the key can cast (#612)
            slash("buffmode on")
            ns.db.buffBack.buffModeKey = { "x" }
            ns.BuffButton.Refresh()
            assert.are.same({ MOUSEWHEELUP = "FriendlyForeverBuffButton" }, lent())
            assert.are.same({}, wow.errors)
        end)

        -- #384: Buff Back's whole settings section lost or damaged mid-session.
        local LOST = {} -- stands for nil, which ipairs can't hold
        local DAMAGES = { LOST, "x", 42, true }
        local function damage(value) ns.db.buffBack = value ~= LOST and value or nil end
        local function label(value) return value == LOST and "nil" or tostring(value) end

        it("ends, hands its key back and never errors when Buff Back's settings are lost mid-session (black)",
            function()
                for _, value in ipairs(DAMAGES) do
                    boot()
                    owed() -- a favour waiting: the refresh reads the offers too
                    slash("buffmode on")
                    assert.are.same({ MOUSEWHEELUP = "FriendlyForeverBuffButton" }, lent(), label(value))
                    wow.printed = {}
                    damage(value)
                    ns.BuffButton.Refresh()
                    assert.are.same({}, wow.errors, label(value))
                    assert.are.same({}, lent(), label(value) .. ": no key lent")
                    wow.pressKey("MOUSEWHEELUP")
                    wow.press(button)
                    assert.are.equal(0, #wow.casts, label(value) .. ": nothing cast")
                    assert.are_not.equal("Drag, then /friendly move", button.subtitle:GetText(),
                        label(value) .. ": a lost section reads as locked, not unlocked for moving")
                    assert.is_false(ns.BuffMode.IsOn(), label(value))
                    assert.is_true(printedHas("buff mode off: the addon or \"Offer my buff back\" (Favours tab) is switched off."), label(value))
                    -- It stays off while the damage lasts, and says why.
                    slash("buffmode on")
                    _G.FriendlyForever_ToggleBuffMode()
                    assert.are.same({}, lent(), label(value))
                    assert.is_false(ns.BuffMode.IsOn(), label(value))
                    assert.is_true(printedHas("buff mode needs the addon and \"Offer my buff back\" (Favours tab) switched on."), label(value))
                    assert.are.same({}, wow.errors, label(value))
                end
            end)

        it("a press of the lent key before the next refresh never errors when Buff Back's settings are lost (black)",
            function()
                for _, value in ipairs(DAMAGES) do
                    for _, favour in ipairs({ false, true }) do
                        boot()
                        if favour then owed() end
                        slash("buffmode on")
                        local where = label(value) .. (favour and ", a favour owed" or ", nothing owed")
                        -- Lent only with something the key can cast (#612).
                        assert.are.same(favour and { MOUSEWHEELUP = "FriendlyForeverBuffButton" } or {}, lent(), where)
                        damage(value)
                        wow.pressKey("MOUSEWHEELUP") -- no refresh in between
                        assert.are.same({}, wow.errors, where)
                        assert.are.equal(0, #wow.casts, where .. ": nothing cast")
                        -- Read as locked: the button says it's in buff mode with nothing to
                        -- press, not the favour it held before.
                        assert.are.equal("Buff mode", button.title:GetText(), where)
                    end
                end
            end)

        it("lends no key after a fight in which Buff Back's settings were lost (black)", function()
            for _, value in ipairs(DAMAGES) do
                boot()
                slash("buffmode on")
                wow.enterCombat()
                assert.are.same({}, lent(), label(value))
                damage(value)
                wow.leaveCombat()
                assert.are.same({}, wow.errors, label(value))
                assert.are.same({}, lent(), label(value) .. ": no key lent after the fight")
                assert.is_false(ns.BuffMode.IsOn(), label(value))
            end
        end)

        it("choosing a key heals lost Buff Back settings instead of raising an error (black)", function()
            for _, value in ipairs(DAMAGES) do
                boot()
                damage(value)
                assert.is_true(ns.BuffMode.SetKey("F"), label(value))
                assert.are.same({}, wow.errors, label(value))
                assert.is_table(ns.db.buffBack, label(value))
                assert.are.equal("F", ns.db.buffBack.buffModeKey, label(value))
                damage(value)
                slash("buffmode key SHIFT-F")
                assert.are.same({}, wow.errors, label(value))
                assert.are.equal("SHIFT-F", ns.db.buffBack.buffModeKey, label(value))
                assert.is_true(printedHas("buff mode key: SHIFT-F."), label(value))
            end
        end)
    end)

    describe("chaos (red tests)", function()
        it("never leaves a stray key lent and never changes a binding in a fight", function()
            local keys = { "MOUSEWHEELUP", "MOUSEWHEELDOWN", "SHIFT-F", "BUTTON4", "ESCAPE", 42, "F" }
            local lostWhileLent = 0 -- #384: damage that met a lent key out of a fight
            local pressedWhileLost = 0 -- #384: a lent key pressed before the refresh that ends buff mode
            for _, seed in ipairs({ 3, 28, 99, 512, 2026 }) do
                random.seed(seed)
                boot()
                local inFight = 0
                local realSet, realClear = _G.SetOverrideBindingClick, _G.ClearOverrideBindings
                local function guard()
                    if wow.state.inCombat then inFight = inFight + 1 end
                end
                local function wrap()
                    _G.SetOverrideBindingClick = function(...) guard(); return realSet(...) end
                    _G.ClearOverrideBindings = function(...) guard(); return realClear(...) end
                end
                wrap()
                local function intact() return type(ns.db.buffBack) == "table" end
                local actions = {
                    function() slash(({ "buffmode", "buffmode on", "buffmode off" })[random.random(3)]) end,
                    function() _G.FriendlyForever_ToggleBuffMode() end,
                    function()
                        if wow.state.inCombat then return wow.leaveCombat() end
                        -- A fight starting with the section lost raises an error
                        -- outside buff mode (BuffModeAuto.lua, #387), which heals it.
                        if intact() then wow.enterCombat() end
                    end,
                    function() ns.BuffMode.SetKey(keys[random.random(#keys)]) end,
                    function()
                        if not intact() then return end
                        ns.db.buffBack.buffModeKey = keys[random.random(#keys)]
                    end,
                    function() slash(random.random() < 0.7 and "on" or "off") end,
                    function()
                        if not intact() then return end
                        ns.db.buffBack.enabled = random.random() < 0.8
                        ns.BuffButton.Refresh()
                    end,
                    function() wow.state.unbindable = random.random() < 0.2 and { F = true } or nil end,
                    function()
                        -- A favour while the section is lost raises an error
                        -- outside buff mode (BuffTracker.lua), which heals it.
                        if not intact() then return end
                        owed(({ "Bob", "Ann" })[random.random(2)])
                    end,
                    function()
                        -- #384: the whole section lost mid-session, then a refresh,
                        -- sometimes after a press of the lent key that comes first.
                        local wasLent = ns.BuffMode.LentKey() ~= nil
                        ns.db.buffBack = ({ nil, "x", 42, true })[random.random(4)]
                        local key = next(wow.state.overrides)
                        if key and random.random() < 0.5 then
                            wow.pressKey(key)
                            assert.are.same({}, wow.errors, "seed " .. seed .. ": a press with the section lost")
                            pressedWhileLost = pressedWhileLost + 1
                        end
                        ns.BuffButton.Refresh()
                        if not wow.state.inCombat then
                            assert.is_false(ns.BuffMode.IsOn(), "seed " .. seed .. ": on with the section lost")
                            if wasLent then lostWhileLent = lostWhileLent + 1 end
                        end
                    end,
                    function() wow.pressKey(({ "MOUSEWHEELUP", "SHIFT-F", "F" })[random.random(3)]) end,
                    function() wow.advance(random.random() * 10) end,
                    function()
                        wow.state.inCombat = false
                        boot(_G.FriendlyForeverDB)
                        wrap()
                    end,
                }
                for step = 1, 400 do
                    local which = random.random(#actions)
                    actions[which]()
                    local where = ("seed %d, step %d (action %d)"):format(seed, step, which)
                    -- Every step: a reload (boot) would clear what came before it.
                    assert.are.same({}, wow.errors, where)
                    local count, owner = 0, nil
                    for _, o in pairs(wow.state.overrides) do
                        count = count + 1
                        assert.are.equal("FriendlyForeverBuffButton", o.button, where)
                        assert.is_true(owner == nil or owner == o.owner, where .. ": two owners")
                        owner = o.owner
                    end
                    assert.is_true(count <= 1, where .. ": more than one key lent")
                    if wow.state.inCombat then
                        assert.are.equal(0, count, where .. ": a key lent in a fight")
                    else
                        local allowed = ns.db.enabled and intact() and ns.db.buffBack.enabled
                        -- Lent only while the key can cast what the button holds
                        -- (#612): the button's own action for it, read off the button.
                        local b = ns.BuffButton.Frame()
                        local casts = b ~= nil and b:GetAttribute("*type-BuffModeKey") == "macro"
                        local should = ns.BuffMode.IsOn() and allowed and casts
                        assert.are.equal(should and 1 or 0, count, where .. ": lent doesn't match buff mode")
                        if should then
                            assert.is_truthy(wow.state.overrides[ns.BuffMode.LentKey()], where)
                        end
                    end
                end
                assert.are.equal(0, inFight, "seed " .. seed .. ": a binding changed in a fight")
                assert.are.same({}, wow.errors, "seed " .. seed)
            end
            assert.is_true(lostWhileLent > 0, "the section was never lost while a key was lent")
            assert.is_true(pressedWhileLost > 0, "the lent key was never pressed with the section lost")
        end)
    end)
end)
