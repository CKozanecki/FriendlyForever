-- Spec: #612, #611, #622
-- Buff mode lends its key only while the key can cast what the button holds
-- (#612, the owner's decisions of 20 Dec 2026): the button's own action for
-- the key (BuffButton.KEY_BUTTON). In every other state the key goes back
-- to its own job (the wheel zooms the camera) on the next refresh: the
-- button empty or waiting, something shown that needs a click (food, a
-- weapon buff from an item), a form the key waits for, riding, a capital
-- city with nothing to offer. Buff mode itself stays on, and the button's
-- re-check lends the key again within RECHECK_SECONDS once it can cast.
-- Fights are unchanged: no binding changes in lockdown, and the button
-- empties. Chat says, as before, whether to click or scroll, and adds no
-- line as the key goes back or is lent again. /friendly status says why the
-- key isn't lent.
--
-- Every check of the key reads the simulated client's own state: its
-- override bindings (state.overrides), what the wheel did (keyActions,
-- casts), and the button's secure attribute for the key.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local MOTW, MOTW_1, THORNS = 9885, 1126, 9910
local INNER_FIRE = 10952
local F, W = wow.FOOD, wow.WEAPON
local CAT = 1
local KEY = "MOUSEWHEELUP"
local KEY_ACTION = "*type-BuffModeKey" -- the button's action for the key, as the game looks it up

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

-- What was said in chat, without the addon's coloured name in front.
local function said()
    local out = {}
    for i, line in ipairs(wow.printed) do out[i] = (line:gsub("^|c%x+Friendly Forever:|r ", "")) end
    return out
end
local function printedHas(fragment)
    for _, line in ipairs(wow.printed) do
        if line:find(fragment, 1, true) then return true end
    end
    return false
end

describe("Buff mode lends its key only while it can cast (#612)", function()
    local ns, button

    -- A druid who knows Mark of the Wild and Thorns, in buff mode (opts.noMode:
    -- not), in a party with Ann and Cid, who lack both (opts.solo: alone).
    -- opts.db: saved settings; opts.class, opts.known: another class.
    local function boot(opts)
        opts = opts or {}
        ns = wow.boot({ db = opts.db, buffSelf = opts.buffSelf, before = function(state)
            state.class = opts.class or "DRUID"
            state.knownSpells = opts.known or { [MOTW_1] = true, [MOTW] = true, [THORNS] = true }
            state.form = opts.form or 0
            if opts.before then opts.before(state) end
        end })
        button = ns.BuffButton.Frame()
        if not opts.solo then
            wow.setGroup("party", { "Ann-Vale", "Cid-Rock" })
            wow.fire("GROUP_ROSTER_UPDATE")
        end
        wow.advance(0)
        if not opts.noMode then slash("buffmode on") end
    end

    -- The client's state alone.
    local function lent() return wow.state.overrides[KEY] end
    local function keyAction() return button:GetAttribute(KEY_ACTION) end
    -- A frame for the refresh an event asks for; one re-check, with no event.
    local function frame() wow.advance(0) end
    local function recheck() wow.advance(ns.BuffButton.RECHECK_SECONDS) end
    -- A scroll of the wheel: true if it cast, false if it did its own job.
    local function scroll()
        local casts, actions = #wow.casts, #wow.keyActions
        wow.pressKey(KEY)
        if #wow.keyActions > actions then
            assert.are.equal(casts, #wow.casts)
            return false
        end
        return #wow.casts > casts
    end
    local function buffAll(spell)
        for _, token in ipairs({ "party1", "party2" }) do
            for _, id in ipairs(spell and { spell } or { MOTW, THORNS }) do
                wow.wearBuff(token, id, { source = "player", duration = 1800 })
            end
        end
    end
    local function status() return table.concat(ns.BuffButton.StatusLines(), "\n") end
    local function friendlyStatus()
        wow.printed = {}
        slash("status")
        return table.concat(wow.printed, "\n")
    end

    describe("the key goes back whenever it can't cast (white)", function()
        it("is lent while the button holds a buff, and goes back once everyone has yours", function()
            boot()
            assert.are.equal("macro", keyAction())
            assert.is_truthy(lent(), "a buff the key can cast: lent")
            assert.are.equal(ns.BuffButton.KEY_BUTTON, lent().mouseButton)
            buffAll() -- no event: the re-check sees it
            recheck()
            assert.is_nil(keyAction(), "nothing for the key to cast")
            assert.is_nil(lent(), "handed back")
            assert.is_true(ns.BuffMode.IsOn(), "buff mode stays on")
            assert.is_true(button:IsShown(), "the button stays up in buff mode")
            assert.are.equal("Buff mode", button.title:GetText())
            assert.is_false(scroll(), "the wheel does its own job")
            assert.are.same({ key = KEY, action = "default" }, wow.keyActions[#wow.keyActions])
        end)

        it("is lent again within one re-check once the key can cast, with no event", function()
            boot()
            buffAll()
            recheck()
            assert.is_nil(lent())
            wow.state.units.party1.auras = {} -- Ann's buffs drop, and the game says nothing
            recheck()
            assert.is_truthy(lent(), "lent again on the re-check")
            assert.is_true(scroll())
            assert.are.equal("Ann-Vale", wow.casts[#wow.casts].target)
        end)

        it("the re-check keeps running while buff mode is on, with nothing owed and the key handed back", function()
            boot()
            buffAll()
            recheck()
            for _ = 1, 24 do recheck() end -- two minutes with nothing to do
            assert.is_nil(lent())
            assert.are.equal(0, ns.Offers.Count(), "nothing owed: only buff mode keeps it running")
            wow.state.units.party2.auras = {}
            recheck()
            assert.is_truthy(lent(), "Cid's buffs drop: lent within one re-check")
        end)

        it("everyone missing a buff out of range: handed back, and lent once they're in range", function()
            boot()
            wow.state.units.party1.outOfRange = true
            wow.state.units.party2.outOfRange = true
            recheck()
            assert.is_nil(keyAction())
            assert.is_nil(lent())
            assert.is_false(scroll())
            wow.state.units.party2.outOfRange = false
            recheck()
            assert.is_truthy(lent())
            assert.is_true(scroll())
            assert.are.equal("Cid-Rock", wow.casts[#wow.casts].target)
        end)

        it("a self-buff waiting for mana: handed back, and lent once you have it", function()
            boot({ class = "PRIEST", known = { [INNER_FIRE] = true }, solo = true, buffSelf = true,
                before = function(s) s.unusable["Inner Fire"] = "power" end })
            assert.is_nil(keyAction(), "the button waits")
            assert.is_nil(lent())
            assert.matches("mana", ns.BuffButton.NotArmedReason(), 1, true)
            wow.state.unusable["Inner Fire"] = nil -- mana back, no event
            recheck()
            assert.is_truthy(lent())
            assert.is_true(scroll())
            assert.are.equal(INNER_FIRE, wow.casts[#wow.casts].id)
        end)

        it("your food, which needs a click: handed back while it shows, and the click eats", function()
            boot({ class = "MAGE", known = {}, solo = true, buffSelf = true,
                db = { buffBack = { foodBuffs = true, foodItem = F.spicedWolfMeat } },
                before = function(s)
                    s.items = { [F.spicedWolfMeat] = 2 }
                    s.itemNames = { [F.spicedWolfMeat] = "Spiced Wolf Meat" }
                end })
            assert.matches("eat Spiced Wolf Meat", button.subtitle:GetText(), 1, true)
            assert.is_truthy(button:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText), "a click can")
            assert.is_nil(keyAction())
            assert.is_nil(lent(), "the key never eats: handed back")
            assert.matches("click to buff (it uses an item)", button.mode:GetText(), 1, true)
            assert.is_false(scroll(), "the wheel zooms")
            assert.are.equal(0, #wow.itemUses)
            wow.press(button)
            assert.are.equal(1, #wow.itemUses, "the click eats")
        end)

        it("a weapon buff from an item, which needs a click: handed back", function()
            boot({ class = "MAGE", known = {}, solo = true, buffSelf = true,
                db = { buffBack = { weaponBuffs = true, weaponMain = "wizardOil", weaponOff = "none" } },
                before = function(s)
                    s.items = { [W.brilliantWizardOil] = 1 }
                    s.itemNames = { [W.brilliantWizardOil] = "Brilliant Wizard Oil" }
                end })
            assert.matches("on your main hand", button.subtitle:GetText(), 1, true)
            assert.is_nil(keyAction())
            assert.is_nil(lent())
            assert.is_false(scroll())
        end)

        it("a form the key waits for: handed back, and lent as you leave it", function()
            boot({ form = CAT })
            assert.matches("Mark of the Wild", button.subtitle:GetText(), 1, true)
            assert.is_nil(lent())
            assert.is_false(scroll())
            assert.are.equal(CAT, wow.state.form, "still in the form")
            wow.setForm(0)
            frame()
            assert.is_truthy(lent(), "lent on the form's event")
            wow.setForm(CAT)
            frame()
            assert.is_nil(lent(), "and back as you shift")
        end)

        it("Moonkin Form holds nothing back: lent", function()
            boot()
            wow.setForm(5, wow.MOONKIN_FORM)
            frame()
            assert.are.equal("macro", keyAction())
            assert.is_truthy(lent())
        end)

        it("riding: handed back, and lent once you're off", function()
            boot()
            wow.mount()
            recheck()
            assert.is_nil(lent())
            assert.is_false(scroll())
            wow.dismount()
            recheck()
            assert.is_truthy(lent())
        end)

        it("in a capital city with only a passer-by around: handed back, and lent for a group member", function()
            boot({ solo = true })
            ns.db.buffBack.passersBy = true
            wow.addUnit("nameplate1", { name = "Bob", surname = "Stone", class = "WARRIOR", id = "Bob-Stone",
                auras = {} })
            ns.PassersBy.Fresh()
            recheck()
            assert.is_truthy(lent(), "out in the world, the passer-by")
            wow.state.mapId = 1453 -- Stormwind City
            wow.fire("ZONE_CHANGED_NEW_AREA")
            recheck()
            assert.is_nil(keyAction(), "passers-by stop in a capital")
            assert.is_nil(lent())
            assert.is_true(ns.BuffMode.IsOn())
            assert.is_false(scroll())
            wow.setGroup("party", { "Ann-Vale" })
            wow.fire("GROUP_ROSTER_UPDATE")
            frame()
            assert.is_truthy(lent(), "Ann lacks your Mark, in the city too")
        end)

        it("the button unlocked for moving: handed back, and lent once it's locked", function()
            boot()
            slash("move")
            assert.is_nil(lent())
            slash("move")
            assert.is_truthy(lent())
        end)

        it("a press that empties the button leaves the key lent only until the next refresh", function()
            boot({ known = { [MOTW_1] = true, [MOTW] = true } })
            wow.wearBuff("party2", MOTW, { source = "player", duration = 1800 })
            recheck()
            assert.is_truthy(lent())
            assert.is_true(scroll()) -- Ann, the last one
            wow.wearBuff("party1", MOTW, { source = "player", duration = 1800 })
            recheck()
            assert.is_nil(lent())
            assert.is_false(scroll(), "running out mid-scroll: the next scroll zooms (decision 8)")
        end)

        it("a scroll in the frame you shift into a form finds no action: no cast, says why, handed back", function()
            boot()
            assert.is_truthy(lent())
            local casts = #wow.casts
            wow.setForm(CAT)
            wow.pressKey(KEY) -- the same frame: the key is still lent
            assert.are.equal(casts, #wow.casts, "nothing cast")
            assert.are.equal("Click the button to buff: you're in a form.", button.result:GetText())
            frame()
            assert.is_nil(lent(), "handed back on the next frame")
            wow.advance(ns.BuffButton.ANSWER_WINDOW_SECONDS + 1)
            assert.is_nil(friendlyStatus():find("No answer", 1, true), "no press to answer")
        end)

        it("a press of the key delivered on release only finds no action too, and says why", function()
            boot()
            assert.is_truthy(lent())
            local casts = #wow.casts
            wow.setForm(CAT) -- the same frame: still lent
            wow.pressHalf(button, ns.BuffButton.KEY_BUTTON, false)
            assert.are.equal(casts, #wow.casts)
            assert.are.equal("Click the button to buff: you're in a form.", button.result:GetText())
            frame()
            assert.is_nil(lent(), "handed back on the next frame")
            wow.advance(ns.BuffButton.ANSWER_WINDOW_SECONDS + 1)
            assert.is_nil(friendlyStatus():find("No answer", 1, true), "no press to answer")
        end)

        it("a scroll that finds nothing to cast hands the key back on the next frame, before the re-check", function()
            boot()
            assert.is_truthy(lent())
            buffAll() -- no event: only the press finds out
            local casts, actions = #wow.casts, #wow.keyActions
            wow.pressKey(KEY)
            assert.are.equal(casts, #wow.casts, "nothing to cast")
            assert.are.equal(actions, #wow.keyActions, "that scroll still went to the button")
            frame()
            assert.is_nil(lent(), "handed back on the next frame")
            assert.is_false(scroll(), "the next scroll zooms")
        end)
    end)

    describe("fights (white)", function()
        it("no binding changes in lockdown; the button empties; lent again after, if it can cast", function()
            boot()
            assert.is_truthy(lent())
            local inFight = 0
            local realSet, realClear = _G.SetOverrideBindingClick, _G.ClearOverrideBindings
            _G.SetOverrideBindingClick = function(...)
                if wow.state.inCombat then inFight = inFight + 1 end
                return realSet(...)
            end
            _G.ClearOverrideBindings = function(...)
                if wow.state.inCombat then inFight = inFight + 1 end
                return realClear(...)
            end
            wow.enterCombat()
            assert.is_nil(lent(), "handed back as the fight starts")
            assert.is_nil(keyAction())
            assert.is_nil(button:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText), "the button empty")
            wow.state.units.party1.auras = {}
            buffAll()
            for _ = 1, 4 do recheck() end
            assert.is_false(scroll(), "the wheel zooms in the fight")
            wow.leaveCombat()
            assert.is_nil(lent(), "everyone buffed: nothing to cast after the fight")
            wow.state.units.party1.auras = {}
            recheck()
            assert.is_truthy(lent())
            assert.are.equal(0, inFight, "no binding changed in the fight")
            _G.SetOverrideBindingClick, _G.ClearOverrideBindings = realSet, realClear
            assert.are.same({}, wow.errors)
        end)
    end)

    describe("chat and status (white)", function()
        it("turning on says scroll for a buff the key casts, and click for one that needs a click", function()
            boot({ noMode = true })
            wow.printed = {}
            slash("buffmode on")
            assert.are.same({ "buff mode on: MOUSEWHEELUP presses the buff button." }, said())
            slash("buffmode off")
            wow.setForm(CAT)
            frame()
            wow.printed = {}
            slash("buffmode on")
            assert.are.same({ "buff mode on: click the buff button to buff (you're in a form)." },
                said())
        end)

        it("says nothing as the key goes back or is lent again", function()
            boot()
            wow.printed = {}
            for _ = 1, 5 do
                buffAll()
                recheck()
                assert.is_nil(lent())
                wow.state.units.party1.auras = {}
                recheck()
                assert.is_truthy(lent())
                wow.setForm(CAT)
                frame()
                assert.is_nil(lent())
                wow.setForm(0)
                frame()
                wow.mount()
                recheck()
                assert.is_nil(lent())
                wow.dismount()
                recheck()
            end
            assert.are.same({}, wow.printed)
        end)

        it("a line about the key is said once while the key comes and goes, and again after buff mode turns on",
            function()
                boot({ noMode = true })
                ns.db.buffBack.buffModeKey = "ESCAPE" -- damaged mid-session
                slash("buffmode on")
                local function count()
                    local n = 0
                    for _, line in ipairs(wow.printed) do
                        if line:find("the saved key isn't one that can be used", 1, true) then n = n + 1 end
                    end
                    return n
                end
                assert.are.equal(1, count())
                for _ = 1, 3 do
                    buffAll()
                    recheck()
                    assert.is_nil(lent())
                    wow.state.units.party1.auras = {}
                    recheck()
                    assert.is_truthy(lent())
                end
                assert.are.equal(1, count(), "not again as the key comes and goes")
                slash("buffmode off")
                slash("buffmode on")
                assert.are.equal(2, count(), "turned on again: said again")
            end)

        it("/friendly status and /friendly buffback say why the key isn't lent", function()
            boot()
            assert.matches("buff mode: on, MOUSEWHEELUP presses the button", friendlyStatus(), 1, true)
            buffAll()
            recheck()
            local why = "buff mode: on, MOUSEWHEELUP does its own job until the button has a buff for it ("
            assert.matches(why, friendlyStatus(), 1, true)
            assert.matches(why, status(), 1, true)
            wow.state.units.party1.auras = {}
            wow.setForm(CAT)
            frame()
            assert.matches("buff mode: on, click the button to buff (you're in a form); MOUSEWHEELUP does its own job",
                friendlyStatus(), 1, true)
            wow.setForm(0)
            wow.mount()
            recheck()
            assert.matches("MOUSEWHEELUP does its own job until you dismount or land", friendlyStatus(), 1, true)
            wow.dismount()
            wow.enterCombat()
            assert.matches("buff mode: on, waiting for the fight to end", friendlyStatus(), 1, true)
            wow.leaveCombat()
        end)
    end)

    -- The architecture review of #618: a buff the game won't cast now (too
    -- little mana, say) is one the key can't cast, so the key goes back, and
    -- the re-check lends it again once the game would cast it.
    describe("what the game won't cast now (white)", function()
        local NO_MANA = "not enough mana for Mark of the Wild"
        local function leftMacro() return button:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText) end
        local function tooltip()
            wow.run(button, "OnEnter")
            return table.concat(_G.GameTooltip.lines, "\n")
        end

        it("the line above the button is no wider than it, on two lines at most (#622)", function()
            boot()
            wow.state.unusable["Mark of the Wild"] = "power"
            recheck()
            local mode = button.mode
            assert.are.equal(ns.BuffButton.WIDTH, mode:GetWidth())
            assert.is_true(mode:CanWordWrap(), "it wraps")
            assert.are.equal(2, mode:GetMaxLines())
            local drawn = wow.drawnText(mode, button)
            assert.are.equal(2, drawn.lines, "this reason takes both lines")
            assert.is_true(drawn.left >= 0 and drawn.right <= button:GetWidth(), "inside the button's width")
        end)

        it("the tooltip and /friendly status give the reason whole (#622)", function()
            boot()
            assert.is_falsy(tooltip():find("Buff mode:", 1, true), "nothing to repeat while the key casts")
            wow.state.unusable["Mark of the Wild"] = "power"
            recheck()
            assert.is_truthy(tooltip():find("waiting (" .. NO_MANA .. ")", 1, true), tooltip())
            assert.is_truthy(friendlyStatus():find(NO_MANA, 1, true))
            wow.state.unusable = {}
            recheck()
            assert.is_falsy(tooltip():find("Buff mode:", 1, true), "gone once it can cast again")
        end)

        it("a party buff with too little mana: handed back, the click kept, lent again once there's mana", function()
            boot()
            assert.is_truthy(lent())
            wow.printed = {}
            wow.state.unusable["Mark of the Wild"] = "power" -- the mana goes, and the game says nothing
            recheck()
            assert.is_nil(keyAction(), "no action for the key")
            assert.is_nil(lent(), "handed back")
            assert.is_true(ns.BuffMode.IsOn(), "buff mode stays on")
            assert.matches("Mark of the Wild", leftMacro(), 1, true)
            assert.matches("waiting (" .. NO_MANA .. ")", button.mode:GetText(), 1, true)
            assert.is_false(scroll(), "the wheel does its own job")
            assert.are.same({}, wow.printed, "no line as the key goes back")
            assert.matches("buff mode: on, MOUSEWHEELUP does its own job for now (" .. NO_MANA .. ")",
                friendlyStatus(), 1, true)
            wow.printed = {}
            wow.state.unusable = {} -- the mana comes back, with no event
            recheck()
            assert.are.equal("macro", keyAction())
            assert.is_truthy(lent(), "lent again within one re-check")
            assert.is_true(scroll())
            assert.are.same({}, wow.printed, "no line as the key is lent again")
        end)

        it("a scroll that finds the mana gone hands the key back the next frame", function()
            boot()
            assert.is_truthy(lent())
            wow.state.unusable["Mark of the Wild"] = "power"
            local casts = #wow.casts
            wow.pressKey(KEY) -- the press re-arms first: nothing for the key
            assert.are.equal(casts, #wow.casts)
            frame()
            assert.is_nil(lent())
        end)

        it("a scroll that meets too little mana is no press: nobody is held back, nothing reported", function()
            boot()
            assert.is_truthy(lent())
            local first = ns.BuffButton.ArmedOffer().name
            wow.printed = {}
            wow.state.unusable["Mark of the Wild"] = "power" -- the last cast spent it; no refresh yet
            wow.pressKey(KEY)
            wow.advance(ns.BuffButton.ANSWER_WINDOW_SECONDS + 1) -- past the wait for an answer
            assert.is_nil(lent())
            assert.are.equal("", button.result:GetText() or "", "no result under the button")
            assert.are.same({}, wow.printed, "nothing in chat")
            assert.are.same({}, wow.errors)
            wow.state.unusable = {}
            recheck()
            assert.are.equal(first, ns.BuffButton.ArmedOffer().name, "still offered: not held back")
            assert.is_truthy(lent())
            assert.is_nil(friendlyStatus():find("No answer", 1, true))
        end)

        it("a buff the game won't cast for another reason says so", function()
            boot()
            wow.state.unusable["Mark of the Wild"] = "other"
            recheck()
            assert.is_nil(lent())
            assert.matches("for now (Mark of the Wild can't be cast now)", friendlyStatus(), 1, true)
        end)

        it("an answer that can't be read keeps the key: only a plain no hands it back", function()
            boot()
            wow.state.unusable["Mark of the Wild"] = "power"
            wow.state.selfSecrets.usable = true
            recheck()
            assert.are.equal("macro", keyAction())
            assert.is_truthy(lent())
            wow.state.selfSecrets.usable = nil
            local realNew, realOld = _G.C_Spell.IsSpellUsable, _G.IsUsableSpell
            _G.C_Spell.IsSpellUsable = function() error("broken") end
            recheck()
            assert.is_truthy(lent(), "an error isn't a no")
            _G.C_Spell.IsSpellUsable = nil
            recheck()
            assert.is_nil(lent(), "the older API is read when the newer one is missing")
            _G.C_Spell.IsSpellUsable, _G.IsUsableSpell = realNew, realOld
            assert.are.same({}, wow.errors)
        end)

        it("reads the spell the button casts: the group version's, and the rank of a cast text", function()
            boot({ known = { [MOTW_1] = true, [MOTW] = true, [THORNS] = true, [21849] = true } })
            local motw = ns.BuffData.ByKey("motw")
            assert.are.equal(MOTW, ns.BuffData.CastId(motw, "Mark of the Wild"), "the plain name: the highest rank")
            assert.are.equal(MOTW_1, ns.BuffData.CastId(motw, "Mark of the Wild(Rank 1)"))
            assert.is_nil(ns.BuffData.CastId(motw, "Thorns"))
            assert.is_nil(ns.BuffData.CastId(motw, nil))
            wow.state.knownSpells[MOTW] = nil
            assert.are.equal(MOTW_1, ns.BuffData.CastId(motw, "Mark of the Wild"), "only a rank you know")
            wow.state.knownSpells[MOTW] = true
            local group = { name = "Ann-Vale", buff = motw, spell = "Gift of the Wild", group = true,
                cast = { key = "x", label = "your party", count = 2 } }
            local single = { name = "Ann-Vale", buff = motw, spell = "Mark of the Wild",
                castSpell = "Mark of the Wild" }
            -- Its reagent, so the game's answer is about mana (#611: no reagent is its own answer).
            wow.state.items[wow.ITEM.wildBerries] = 1
            wow.state.unusable["Gift of the Wild"] = "power"
            assert.are.equal("not enough mana for Gift of the Wild", ns.BuffButton.KeyIdle(group))
            assert.is_nil(ns.BuffButton.KeyIdle(single), "the single rank has its own answer")
            wow.state.unusable = { ["Mark of the Wild"] = "power" }
            assert.is_nil(ns.BuffButton.KeyIdle(group))
            assert.are.equal(NO_MANA, ns.BuffButton.KeyIdle(single))
            wow.state.powerType = "RAGE"
            assert.are.equal("not enough rage for Mark of the Wild", ns.BuffButton.KeyIdle(single))
            -- What waits on its own rules isn't read here.
            for _, kind in ipairs({ "weapon", "food", "formReturn", "selfBuff" }) do
                local offer = { name = "Ann-Vale", buff = motw, spell = "Mark of the Wild",
                    castSpell = "Mark of the Wild", [kind] = true }
                assert.is_nil(ns.BuffButton.KeyIdle(offer), kind)
            end
            assert.is_nil(ns.BuffButton.KeyIdle({ name = "Ann-Vale", spell = "Mark of the Wild" }), "no buff")
            assert.is_nil(ns.BuffButton.KeyIdle(nil))
        end)
    end)

    describe("what goes wrong (black)", function()
        it("a game that won't lend any key ends buff mode, and the button drops its offers at once", function()
            boot({ noMode = true })
            wow.state.unbindable = { [KEY] = true }
            slash("buffmode on")
            assert.is_false(ns.BuffMode.IsOn())
            assert.is_false(ns.BuffMode.Active())
            assert.is_nil(lent())
            assert.is_nil(keyAction())
            assert.is_nil(button:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText),
                "no group buff left on the button with buff mode off")
            assert.is_false(button:IsShown())
            assert.is_true(printedHas("buff mode is off: the game wouldn't lend a key to the buff button."))
            assert.are.same({}, wow.errors)
        end)

        it("a key the game won't lend falls back to the wheel, said once while the key comes and goes", function()
            boot({ noMode = true, db = { buffBack = { buffModeKey = "F" } } })
            wow.state.unbindable = { F = true }
            slash("buffmode on")
            assert.is_truthy(lent())
            local times = 0
            for _ = 1, 3 do
                buffAll()
                recheck()
                wow.state.units.party1.auras = {}
                recheck()
                assert.is_truthy(lent())
            end
            for _, line in ipairs(wow.printed) do
                if line:find("the game wouldn't lend F", 1, true) then times = times + 1 end
            end
            assert.are.equal(1, times)
            -- Another key chosen, then F again: said again.
            assert.is_true(ns.BuffMode.SetKey("H"))
            assert.is_truthy(wow.state.overrides.H)
            assert.is_true(ns.BuffMode.SetKey("F"))
            times = 0
            for _, line in ipairs(wow.printed) do
                if line:find("the game wouldn't lend F", 1, true) then times = times + 1 end
            end
            assert.are.equal(2, times, "F chosen again: said again")
        end)

        it("a key the game won't lend isn't asked for again on every refresh", function()
            boot({ noMode = true, db = { buffBack = { buffModeKey = "F" } } })
            wow.state.unbindable = { F = true }
            local asked, clears = 0, 0
            local realSet, realClear = _G.SetOverrideBindingClick, _G.ClearOverrideBindings
            _G.SetOverrideBindingClick = function(owner, priority, key, ...)
                if key == "F" then asked = asked + 1 end
                return realSet(owner, priority, key, ...)
            end
            _G.ClearOverrideBindings = function(...)
                clears = clears + 1
                return realClear(...)
            end
            slash("buffmode on")
            assert.are.equal(1, asked)
            assert.are.equal(KEY, (next(wow.state.overrides)))
            clears = 0
            for _ = 1, 5 do recheck() end
            assert.are.equal(1, asked, "F not asked for again")
            assert.are.equal(0, clears, "the wheel stays lent: nothing cleared")
            slash("buffmode off")
            slash("buffmode on")
            assert.are.equal(2, asked, "turned on again: asked again")
            assert.is_true(ns.BuffMode.SetKey("F"))
            assert.are.equal(3, asked, "F set again: asked again")
            _G.SetOverrideBindingClick, _G.ClearOverrideBindings = realSet, realClear
            assert.is_truthy(lent())
        end)

        it("turning buff mode off hands the key back even when the rest of the refresh fails", function()
            boot()
            assert.is_truthy(lent())
            local real = ns.GroupBuffs.Prune
            ns.GroupBuffs.Prune = function() error("broken mid-refresh") end
            pcall(slash, "buffmode off")
            ns.GroupBuffs.Prune = real
            assert.is_false(ns.BuffMode.IsOn())
            assert.is_nil(lent(), "handed back before the failure")
        end)
    end)

    describe("storm (red)", function()
        -- Forms, buffs dropping and landing, range, mana, mounts, fights, the
        -- button unlocked, scrolls, clicks, buff mode on and off, at random.
        -- Each state that takes the key away is entered now and then and left
        -- soon, so most steps can lend it. After every step and a re-check,
        -- out of a fight, the key is lent exactly while buff mode is on and
        -- the button holds an action for the key; never in Cat Form, never
        -- while the button's click casts a spell the game says can't be cast
        -- now, never while riding or with the button unlocked: those read off
        -- the simulated client alone. No binding changes in a fight, and steps
        -- that only change the world say nothing in chat. Every seed must
        -- reach each state, each counted only in exactly its own state.
        it("lends the key exactly while it can cast, and never changes a binding in a fight", function()
            for _, seed in ipairs({ 7, 612, 2026, 31337, 90210 }) do
                random.seed(seed)
                boot()
                local reached = { lent = 0, back = 0, fight = 0, form = 0, riding = 0, unlocked = 0, noMana = 0 }
                local inFight = 0
                local realSet, realClear = _G.SetOverrideBindingClick, _G.ClearOverrideBindings
                _G.SetOverrideBindingClick = function(...)
                    if wow.state.inCombat then inFight = inFight + 1 end
                    return realSet(...)
                end
                _G.ClearOverrideBindings = function(...)
                    if wow.state.inCombat then inFight = inFight + 1 end
                    return realClear(...)
                end
                local unlocked = false
                local function member() return ({ "party1", "party2" })[random.random(2)] end
                -- Into a state now and then (one in four), out of it at once.
                local function sometimes() return random.random(4) == 1 end
                local function noMana() return wow.state.unusable["Mark of the Wild"] ~= nil end
                -- Each: a function, and whether it only changes the world (no chat expected).
                local actions = {
                    { function() wow.state.units[member()].auras = {} end, true },
                    { function() wow.state.units[member()].auras = {} end, true },
                    { function() buffAll() end, true },
                    { function() wow.wearBuff(member(), MOTW, { source = "player", duration = 1800 }) end, true },
                    { function()
                        local u = wow.state.units[member()]
                        u.outOfRange = not u.outOfRange and sometimes() or nil
                    end, true },
                    { function()
                        if wow.state.inCombat then return end
                        if wow.state.form ~= 0 then wow.setForm(0) elseif sometimes() then wow.setForm(CAT) end
                    end, true },
                    { function()
                        if wow.state.inCombat then return end
                        if wow.state.mounted then wow.dismount() elseif sometimes() then wow.mount() end
                    end, true },
                    { function()
                        if wow.state.inCombat then wow.leaveCombat() elseif sometimes() then wow.enterCombat() end
                    end, false },
                    { function()
                        if wow.state.inCombat or not (unlocked or sometimes()) then return end
                        unlocked = not unlocked
                        slash("move")
                    end, false },
                    { function()
                        if ns.BuffMode.IsOn() and not sometimes() then return end
                        slash(({ "buffmode", "buffmode on", "buffmode off" })[random.random(3)])
                    end, false },
                    { function()
                        -- Settle: off your mount, the button locked again.
                        if wow.state.inCombat then return end
                        if wow.state.mounted then wow.dismount() end
                        if unlocked then
                            unlocked = false
                            slash("move")
                        end
                    end, false },
                    { function() wow.pressKey(KEY) end, false },
                    { function() wow.press(button) end, false },
                    { function() wow.advance(random.random() * 8) end, true },
                    { function()
                        wow.state.unusable["Mark of the Wild"] = not noMana() and sometimes() and "power" or nil
                    end, true },
                }
                for step = 1, 400 do
                    local which = random.random(#actions)
                    local printed = #wow.printed
                    actions[which][1]()
                    frame()
                    recheck()
                    local at = ("seed %d, step %d (action %d)"):format(seed, step, which)
                    assert.are.same({}, wow.errors, at)
                    if actions[which][2] then
                        assert.are.equal(printed, #wow.printed, at .. ": a line in chat: "
                            .. tostring(wow.printed[#wow.printed]))
                    end
                    local count = 0
                    for _, o in pairs(wow.state.overrides) do
                        count = count + 1
                        assert.are.equal("FriendlyForeverBuffButton", o.button, at)
                        assert.are.equal(ns.BuffButton.KEY_BUTTON, o.mouseButton, at)
                    end
                    local click = button:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText)
                    local castsMotw = click ~= nil and click:find("/cast %[[^%]]*%] Mark of the Wild") ~= nil
                    if wow.state.inCombat then
                        assert.are.equal(0, count, at .. ": a key lent in a fight")
                        reached.fight = reached.fight + 1
                    else
                        local should = ns.BuffMode.IsOn() and keyAction() == "macro"
                        assert.are.equal(should and 1 or 0, count, at .. ": the key doesn't match what it can cast")
                        -- From the client's state alone.
                        if wow.state.form == CAT then assert.are.equal(0, count, at .. ": lent in Cat Form") end
                        if wow.state.mounted then assert.are.equal(0, count, at .. ": lent while riding") end
                        if unlocked then assert.are.equal(0, count, at .. ": lent while unlocked") end
                        if castsMotw and noMana() then
                            assert.are.equal(0, count, at .. ": lent for a buff the game won't cast")
                        end
                        if should then reached.lent = reached.lent + 1 end
                        if ns.BuffMode.IsOn() and not should then
                            reached.back = reached.back + 1
                            local only = not wow.state.mounted and not unlocked
                            if wow.state.form == CAT and click and only then reached.form = reached.form + 1 end
                            if wow.state.mounted then reached.riding = reached.riding + 1 end
                            if unlocked then reached.unlocked = reached.unlocked + 1 end
                            if castsMotw and noMana() and wow.state.form == 0 and only then
                                reached.noMana = reached.noMana + 1
                            end
                        end
                    end
                end
                if wow.state.inCombat then wow.leaveCombat() end
                _G.SetOverrideBindingClick, _G.ClearOverrideBindings = realSet, realClear
                assert.are.equal(0, inFight, "seed " .. seed .. ": a binding changed in a fight")
                for key, n in pairs(reached) do
                    assert.is_true(n > 0, "seed " .. seed .. " never reached " .. key)
                end
                -- The key is lent on a good share of the steps, so the lent side is judged too.
                assert.is_true(reached.lent >= 40, "seed " .. seed .. ": lent on only " .. reached.lent .. " steps")
            end
        end)
    end)
end)
