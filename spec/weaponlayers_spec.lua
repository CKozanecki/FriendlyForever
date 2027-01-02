-- Spec: #619, #620
-- Two weapon buffs per hand where Forever stacks them: each hand has a stone
-- or oil layer and an imbue layer (a poison, a shaman's imbue, a warlock's
-- Firestone or Spellstone), each chosen on its own. A hand with one layer is
-- offered its missing layer, whatever the pair (the owner, #620), and nothing
-- over an enchant the addon doesn't know or when the layers can't be told
-- apart (fail closed). A pair the game turns out not to keep together isn't
-- offered together again. A warlock carrying no Firestone or Spellstone is offered its
-- Create spell, which buff mode's key may cast; the stone itself is used by a
-- click only (#544). Old settings, one kind per hand, load cleanly.
local wow = require("spec.support.wow")

local W = wow.WEAPON
local ROCKBITER_6 = 16316
local CREATE_FIRESTONE, CREATE_SPELLSTONE = 17953, 17728

-- The pairs Blizzard's deep dives name (docs/forever-facts.md, "Two weapon
-- buffs on one hand"): [imbue's class] = stones and oils. Every other pair is
-- offered on the owner's decision (#620); state.unnamedReplace makes the
-- client take the old one off in those, the other reading.
local NAMED = {
    SHAMAN = { sharpening = true, weightstone = true, wizardOil = true },
    ROGUE = { sharpening = true, weightstone = true },
    WARLOCK = { wizardOil = true },
}
-- Each class's imbue here, the item or spell it is, and its enchant.
local IMBUES = {
    SHAMAN = { kind = "rockbiter", enchant = 1664, macro = "/cast [@player,nodead] Rockbiter Weapon\n/use 16" },
    ROGUE = { kind = "deadlyPoison", enchant = 2630, macro = "/use item:20844\n/use 16" },
    WARLOCK = { kind = "firestone", enchant = 1825, macro = "/use item:13701\n/use 16" },
}
-- Each stone or oil here, its item, its enchant, and the weapon it suits.
local STONES = {
    sharpening = { item = W.denseSharpeningStone, enchant = 1643, gear = wow.GEAR.sword },
    weightstone = { item = W.denseWeightstone, enchant = 1703, gear = wow.GEAR.mace },
    wizardOil = { item = W.brilliantWizardOil, enchant = 2628, gear = wow.GEAR.sword },
    manaOil = { item = W.brilliantManaOil, enchant = 2629, gear = wow.GEAR.sword },
}

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

describe("Two weapon buffs per hand (#619)", function()
    local ns, button

    -- opts: class, stone and imbue (the main hand's kinds), offStone and
    -- offImbue, gear (the main hand's weapon), items, known, before; auto:
    -- buff mode turned on by a trigger, not by you.
    local function boot(opts)
        ns = wow.boot({ autoBuffMode = opts.auto, db = { buffBack = { weaponBuffs = true, weaponMain = opts.stone or "none",
            weaponOff = opts.offStone or "none", weaponMainImbue = opts.imbue or "none",
            weaponOffImbue = opts.offImbue or "none" } }, buffSelf = true, before = function(state)
            state.class = opts.class
            state.knownSpells = {}
            for _, id in ipairs(opts.known or {}) do state.knownSpells[id] = true end
            state.items = opts.items or {}
            state.equipped[16] = opts.gear or wow.GEAR.sword
            if opts.before then opts.before(state) end
        end })
        button = ns.BuffButton.Frame()
        if opts.auto then ns.BuffMode.Set(true, { auto = true, why = "a trigger" }) else slash("buffmode on") end
    end
    local function macro()
        ns.BuffButton.Refresh()
        return button:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText)
    end
    local function press() wow.press(button, "LeftButton") end
    local function pressKey() wow.pressKey("MOUSEWHEELUP") end
    -- Past the moment a hand counts as just given, so its other layer is looked at.
    local function settle() wow.advance(ns.WeaponBuffs.JUST_GIVEN_SECONDS + 1) end
    local function why()
        local _, reason = ns.WeaponBuffs.Next()
        return reason
    end

    -- A class's imbue and a stone or oil, both chosen for the main hand,
    -- with everything for both carried and known.
    local function bootPair(class, stoneKey, before)
        local imbue, stone = IMBUES[class], STONES[stoneKey]
        boot({ class = class, imbue = imbue.kind, stone = stoneKey, gear = stone.gear,
            items = { [stone.item] = 1, [W.deadlyPoison5] = 1, [W.majorFirestone] = 1 },
            known = { ROCKBITER_6 }, before = before })
        return imbue, stone
    end

    describe("every layer combination (white)", function()
        for class, imbue in pairs(IMBUES) do
            for stoneKey, stone in pairs(STONES) do
                local pair = class .. "'s " .. imbue.kind .. " with " .. stoneKey
                local useStone = "/use item:" .. stone.item .. "\n/use 16"

                it(pair .. ": both bare, the imbue first, then the stone or oil, and both stay", function()
                    bootPair(class, stoneKey)
                    assert.are.equal(imbue.macro, macro(), "the imbue first")
                    press()
                    assert.are.equal(imbue.enchant, wow.enchantOn(16, "imbue").id)
                    settle()
                    assert.are.equal(useStone, macro())
                    press()
                    assert.are.equal(stone.enchant, wow.enchantOn(16, "stone").id)
                    assert.are.equal(imbue.enchant, wow.enchantOn(16, "imbue").id, "both on the hand")
                    settle()
                    assert.is_nil(macro(), "nothing more")
                    assert.are.same({}, wow.errors)
                end)

                it(pair .. ": a stone or oil already on, the imbue beside it", function()
                    bootPair(class, stoneKey, function(s)
                        s.weaponEnchants[16] = { id = stone.enchant, expires = 1e9, charges = 0 }
                    end)
                    assert.are.equal(imbue.macro, macro())
                    press()
                    assert.are.equal(imbue.enchant, wow.enchantOn(16, "imbue").id)
                    assert.are.equal(stone.enchant, wow.enchantOn(16, "stone").id, "the stone or oil kept")
                end)

                it(pair .. ": the imbue already on, the stone or oil beside it", function()
                    bootPair(class, stoneKey, function(s)
                        s.weaponImbues[16] = { id = imbue.enchant, expires = 1e9, charges = 0 }
                    end)
                    assert.are.equal(useStone, macro())
                end)

                -- #620, the other reading: at most one weapon buff is lost to
                -- the pair, whichever is on first; never one a press.
                for _, first in ipairs({ "imbue", "stone" }) do
                    it(pair .. ": if the game keeps only one, the " .. first .. " on first is lost once at most", function()
                        bootPair(class, stoneKey, function(s)
                            s.unnamedReplace = true
                            s.items = { [stone.item] = 9, [W.deadlyPoison5] = 9, [W.majorFirestone] = 9 }
                            local on = first == "imbue" and imbue or stone
                            s[first == "imbue" and "weaponImbues" or "weaponEnchants"][16] =
                                { id = on.enchant, expires = 1e9, charges = 0 }
                        end)
                        press()
                        for _ = 1, 6 do
                            settle()
                            press()
                        end
                        assert.are.equal(1, #wow.applied, "one press put one on, and no more")
                        if NAMED[class][stoneKey] then
                            assert.is_truthy(wow.enchantOn(16, "imbue") and wow.enchantOn(16, "stone"), "both stay")
                        else
                            assert.is_nil(wow.enchantOn(16, first), "the first was taken off")
                            local now, other = ns.WeaponBuffs.KINDS[imbue.kind].label, ns.WeaponBuffs.KINDS[stoneKey].label
                            if first == "imbue" then now, other = other, now end
                            assert.are.equal("your " .. now .. " on your main hand doesn't share it with " .. other, why())
                        end
                        assert.are.same({}, wow.errors)
                    end)
                end
            end
        end

        -- The safety net (#620): a pair counts as not sharing a hand only when
        -- the game takes one off as the other goes on, never when the first is
        -- gone for another reason. Tried with a new pair and one Blizzard names.
        for stoneKey, useStone in pairs({ manaOil = "/use item:20748\n/use 16", sharpening = "/use item:12404\n/use 16" }) do
            describe("a poison gone as " .. stoneKey .. " lands (#620)", function()
                local POISON, STONE = 2630, STONES[stoneKey].enchant
                local realInfo

                -- A poison on the main hand, looked at, with the stone or oil offered beside it.
                before_each(function()
                    bootPair("ROGUE", stoneKey, function(s)
                        s.weaponImbues[16] = { id = POISON, expires = 1e9, charges = 0 }
                    end)
                    assert.are.equal(useStone, macro())
                    realInfo = _G.C_Item.GetWeaponEnchantInfo
                end)
                -- The game's own answers, each entry changed by fn.
                local function answers(fn)
                    _G.C_Item.GetWeaponEnchantInfo = function(slot)
                        local list = realInfo(slot)
                        for _, entry in ipairs(list) do fn(entry) end
                        return list
                    end
                end
                -- The stone or oil goes on and takes the poison off, in one change.
                local function replace()
                    wow.state.weaponImbues[16] = nil
                    wow.enchant(16, STONE)
                end
                -- Later, with the poison on and the other layer bare: is the stone or oil offered beside it?
                local function shares()
                    settle()
                    _G.C_Item.GetWeaponEnchantInfo = realInfo
                    wow.state.weaponSecrets, wow.state.inCombat = {}, false
                    wow.state.equipped[16] = wow.GEAR.sword
                    wow.state.weaponEnchants[16] = nil
                    wow.state.weaponImbues[16] = { id = POISON, expires = 1e9, charges = 0 }
                    assert.are.same({}, wow.errors)
                    return macro() == useStone
                end

                it("the game replaced it: not offered together again", function()
                    replace()
                    assert.is_false(shares())
                end)

                it("the game replaced it, and says the weapon changed too, first or last: the same", function()
                    wow.state.weaponImbues[16] = nil
                    wow.state.weaponEnchants[16] = { id = STONE, expires = 1e9, charges = 0 }
                    wow.fire("WEAPON_SLOT_CHANGED")
                    wow.fire("WEAPON_ENCHANT_CHANGED")
                    wow.fire("WEAPON_SLOT_CHANGED")
                    assert.is_false(shares())
                end)

                it("the game replaced it in two steps, either first, or says so a moment late: the same", function()
                    for _, steps in ipairs({
                        function() wow.unenchant(16, "imbue") wow.advance(0.1) wow.enchant(16, STONE) end,
                        function() wow.enchant(16, STONE) wow.advance(0.1) wow.unenchant(16, "imbue") end,
                        function()
                            wow.state.weaponImbues[16] = nil
                            wow.state.weaponEnchants[16] = { id = STONE, expires = 1e9, charges = 0 }
                            ns.WeaponBuffs.Next({})
                            wow.advance(0.1)
                            wow.fire("WEAPON_ENCHANT_CHANGED")
                        end,
                    }) do
                        bootPair("ROGUE", stoneKey, function(s)
                            s.weaponImbues[16] = { id = POISON, expires = 1e9, charges = 0 }
                        end)
                        macro()
                        steps()
                        assert.is_false(shares())
                    end
                end)

                -- [what happened] = how it looks: none of these is the game's doing.
                local function runsOut(left)
                    wow.state.weaponImbues[16].expires = wow.now + left
                    wow.fire("WEAPON_ENCHANT_CHANGED")
                end
                for what, happens in pairs({
                    ["it ran out before"] = function()
                        runsOut(5)
                        wow.advance(6)
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                        wow.advance(1)
                        wow.enchant(16, STONE)
                    end,
                    ["it ran out at that very moment"] = function()
                        runsOut(5)
                        wow.advance(4.5)
                        replace()
                    end,
                    ["it ran out after"] = function()
                        runsOut(5)
                        wow.enchant(16, STONE)
                        wow.advance(6)
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                    end,
                    ["it may have run out: the game doesn't say when it ends"] = function()
                        answers(function(entry) entry.timeLeft = nil end)
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                        replace()
                    end,
                    ["it may have run out: when it ends is a secret"] = function()
                        answers(function(entry) entry.timeLeft = wow.secret(entry.timeLeft) end)
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                        replace()
                    end,
                    ["it may have run out: when it ends is junk"] = function()
                        answers(function(entry) entry.timeLeft = "soon" end)
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                        replace()
                    end,
                    ["you cancelled it just before"] = function()
                        wow.unenchant(16, "imbue")
                        wow.advance(0.3)
                        wow.enchant(16, STONE)
                    end,
                    ["you cancelled it just after"] = function()
                        wow.enchant(16, STONE)
                        wow.advance(0.3)
                        wow.unenchant(16, "imbue")
                    end,
                    ["you put another poison on"] = function()
                        wow.state.weaponImbues[16] = { id = 625, expires = 1e9, charges = 0 }
                        wow.enchant(16, STONE)
                    end,
                    ["you took the weapon off, and put one on with the stone or oil alone"] = function()
                        wow.equip(16, nil)
                        wow.equip(16, wow.GEAR.sword, { stone = STONE })
                    end,
                    ["you swapped the weapon for another with the stone or oil alone"] = function()
                        wow.equip(16, wow.GEAR.dagger, { stone = STONE })
                    end,
                    ["you swapped it for another of the same kind"] = function()
                        wow.equip(16, wow.GEAR.sword, { stone = STONE })
                    end,
                    ["the game won't say which weapon it is"] = function()
                        wow.state.weaponSecrets.guid = true
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                        replace()
                    end,
                    ["the game has no way to say which weapon it is"] = function()
                        _G.ItemLocation = nil
                        ns.WeaponBuffs.OnEnchantChanged() -- straight, so an error shows
                        replace()
                    end,
                    ["which weapon it is can't be read"] = function()
                        wow.state.weaponSecrets.guidError = true
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                        replace()
                    end,
                    ["the hand was a secret meanwhile"] = function()
                        wow.state.weaponSecrets.enchants = true
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                        replace()
                        wow.state.weaponSecrets.enchants = nil
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                    end,
                    ["reading the hand failed meanwhile"] = function()
                        wow.state.weaponSecrets.error = true
                        replace()
                        wow.state.weaponSecrets.error = nil
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                    end,
                    ["you cancelled it, and the hand couldn't be read for a moment before the other landed"] = function()
                        wow.unenchant(16, "imbue")
                        wow.state.weaponSecrets.error = true
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                        wow.state.weaponSecrets.error = nil
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                        wow.enchant(16, STONE)
                    end,
                    ["what went is one the addon doesn't know"] = function()
                        wow.state.weaponImbues[16] = { id = 9999, expires = 1e9, charges = 0 }
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                        replace()
                    end,
                    ["what landed is one the addon doesn't know"] = function()
                        wow.state.weaponImbues[16] = nil
                        wow.state.weaponEnchants[16] = { id = 9999, expires = 1e9, charges = 0 }
                        ns.WeaponBuffs.OnEnchantChanged() -- straight, so an error shows
                    end,
                    ["you turned weapon buffs off, cancelled it, and put the stone or oil on later"] = function()
                        ns.db.buffBack.weaponBuffs = false
                        wow.unenchant(16, "imbue")
                        wow.advance(60)
                        wow.enchant(16, STONE)
                        ns.db.buffBack.weaponBuffs = true
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                    end,
                    ["the same with a change half seen before they went off"] = function()
                        wow.unenchant(16, "imbue")
                        ns.db.buffBack.weaponBuffs = false
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                        ns.db.buffBack.weaponBuffs = true
                        ns.WeaponBuffs.OnWeaponChanged()
                        wow.enchant(16, STONE)
                    end,
                    ["you swapped the weapon, and the game only says the weapon changed"] = function()
                        wow.state.swapFiresSlotOnly = true
                        wow.equip(16, wow.GEAR.sword, { stone = STONE })
                        wow.fire("WEAPON_ENCHANT_CHANGED")
                    end,
                    ["taking the weapon off and back on lost it, and the game only says the weapon changed"] = function()
                        wow.state.swapFiresSlotOnly = true
                        ns.BuffMode.Set(false) -- so nothing else looks at the hand meanwhile
                        local copy = wow.state.weaponCopy[16] or 0
                        wow.equip(16, nil)
                        wow.equip(16, wow.GEAR.sword, { copy = copy })
                        wow.advance(60)
                        wow.enchant(16, STONE)
                        ns.BuffMode.Set(true)
                    end,
                    ["the game says the weapon changed as you cancelled it, and the other landed later"] = function()
                        wow.state.weaponImbues[16] = nil
                        wow.fire("WEAPON_SLOT_CHANGED")
                        wow.advance(60)
                        wow.enchant(16, STONE)
                    end,
                    ["the game only ever says the weapon changed"] = function()
                        wow.state.weaponImbues[16] = nil
                        wow.state.weaponEnchants[16] = { id = STONE, expires = 1e9, charges = 0 }
                        wow.fire("WEAPON_SLOT_CHANGED")
                    end,
                    ["in a fight, where its charges may be used up"] = function()
                        wow.state.inCombat = true
                        replace()
                    end,
                    ["the game never said the enchants changed"] = function()
                        wow.state.weaponImbues[16] = nil
                        wow.state.weaponEnchants[16] = { id = STONE, expires = 1e9, charges = 0 }
                        ns.WeaponBuffs.Next({})
                    end,
                    ["the hand read bare for a moment, and then both were back"] = function()
                        wow.enchant(16, STONE)
                        wow.advance(1)
                        local both = wow.state.weaponImbues[16]
                        wow.unenchant(16, "stone")
                        wow.unenchant(16, "imbue")
                        wow.state.weaponImbues[16] = both
                        wow.enchant(16, STONE)
                    end,
                    ["the hand read bare the other way round, and then both were back"] = function()
                        wow.enchant(16, STONE)
                        wow.advance(1)
                        local both = wow.state.weaponImbues[16]
                        wow.unenchant(16, "imbue")
                        wow.unenchant(16, "stone")
                        wow.state.weaponImbues[16] = both
                        wow.enchant(16, STONE)
                    end,
                }) do
                    it(what .. ": still offered together", function()
                        happens()
                        assert.is_true(shares())
                    end)
                end
            end)
        end

        it("looks at each hand when the game says an enchant changed, only while weapon buffs are on (#620)", function()
            bootPair("ROGUE", "manaOil")
            local looks, real = 0, _G.C_Item.GetWeaponEnchantInfo
            _G.C_Item.GetWeaponEnchantInfo = function(...) looks = looks + 1 return real(...) end
            wow.fire("WEAPON_ENCHANT_CHANGED")
            assert.are.equal(2, looks, "each hand")
            ns.db.buffBack.weaponBuffs = false
            wow.fire("WEAPON_ENCHANT_CHANGED")
            assert.are.equal(2, looks)
        end)

        it("learns a pair, not a hand or a layer: others are still offered together (#620)", function()
            boot({ class = "ROGUE", imbue = "deadlyPoison", stone = "manaOil", offImbue = "deadlyPoison",
                offStone = "wizardOil", items = { [W.brilliantManaOil] = 9, [W.deadlyPoison5] = 9,
                    [W.brilliantWizardOil] = 9 },
                before = function(s)
                    s.unnamedReplace = true
                    s.equipped[17] = wow.GEAR.dagger
                    s.weaponImbues[16] = { id = 2630, expires = 1e9, charges = 0 }
                    s.weaponImbues[17] = { id = 2630, expires = 1e9, charges = 0 }
                end })
            press()
            settle()
            assert.are.equal("/use item:20749\n/use 17", macro(), "wizard oil with a poison isn't known to fail yet")
            ns.db.buffBack.weaponMainImbue = "instantPoison"
            wow.state.items[W.instantPoison6] = 1
            assert.are.equal("/use item:8928\n/use 16", macro(), "nor mana oil with another poison")
        end)

        describe("the off hand, a poison on both (#620)", function()
            local OFF_OIL = "/use item:20748\n/use 17"
            local function on(id) return { id = id, expires = 1e9, charges = 0 } end
            before_each(function()
                boot({ class = "ROGUE", imbue = "deadlyPoison", stone = "manaOil", offImbue = "deadlyPoison",
                    offStone = "manaOil", items = { [W.brilliantManaOil] = 9, [W.deadlyPoison5] = 9 },
                    before = function(s)
                        s.equipped[17] = wow.GEAR.dagger
                        s.weaponImbues[16], s.weaponEnchants[16] = on(2630), on(2629)
                        s.weaponImbues[17] = on(2630)
                    end })
                assert.are.equal(OFF_OIL, macro())
            end)
            -- Later, with the poison back on and the oil gone: is the oil offered beside it?
            local function shares()
                settle()
                wow.state.weaponImbues[17], wow.state.weaponEnchants[17] = on(2630), nil
                assert.are.same({}, wow.errors)
                return macro() == OFF_OIL
            end

            it("swapped for another of its kind with the oil alone: still offered together", function()
                wow.equip(17, wow.GEAR.dagger, { stone = 2629 })
                assert.is_true(shares())
            end)

            it("the oil took the poison off: not offered together again", function()
                wow.state.weaponImbues[17] = nil
                wow.enchant(17, 2629)
                assert.is_false(shares())
            end)
        end)

        it("once learned, keeps the pair apart before the game shows the first, and in one look's list (#620)", function()
            bootPair("ROGUE", "manaOil", function(s)
                s.unnamedReplace = true
                s.items = { [W.brilliantManaOil] = 9, [W.deadlyPoison5] = 9 }
                s.weaponImbues[16] = { id = 2630, expires = 1e9, charges = 0 }
            end)
            press()
            assert.is_nil(wow.enchantOn(16, "imbue"), "the oil took the poison off")
            settle()
            wow.unenchant(16, "stone")
            local out = {}
            ns.WeaponBuffs.Next(out)
            assert.are.equal(1, #out, "a bare hand: the poison alone")
            assert.are.equal("Deadly Poison", out[1].spell)
            _G.C_Item.GetWeaponEnchantInfo = function() return {} end -- slow to show what lands
            press()
            assert.are.equal(2630, wow.enchantOn(16, "imbue").id)
            assert.is_nil(macro(), "the oil would take it off")
            assert.are.same({}, wow.errors)
        end)

        it("never offers a stone or oil over an imbue the addon doesn't know, nor an imbue over such a stone", function()
            bootPair("SHAMAN", "sharpening", function(s)
                s.weaponImbues[16] = { id = 9999, expires = 1e9, charges = 0 }
            end)
            assert.is_nil(macro(), "an unknown imbue shares the hand with nothing")
            bootPair("SHAMAN", "sharpening", function(s)
                s.weaponEnchants[16] = { id = 9999, expires = 1e9, charges = 0 }
            end)
            assert.is_nil(macro(), "an unknown stone or oil shares it with nothing")
            wow.state.weaponImbues[16] = { id = 1664, expires = 1e9, charges = 0 }
            ns.db.buffBack.weaponMain = "none"
            assert.is_nil(why(), "your imbue is on: nothing to say about the other layer")
        end)

        it("gives each hand its own layers: a rogue's off hand too", function()
            boot({ class = "ROGUE", imbue = "deadlyPoison", stone = "sharpening", offImbue = "instantPoison",
                offStone = "manaOil", items = { [W.deadlyPoison5] = 1, [W.instantPoison6] = 1,
                    [W.denseSharpeningStone] = 1, [W.brilliantManaOil] = 1 },
                before = function(s) s.equipped[17] = wow.GEAR.dagger end })
            local out = {}
            ns.WeaponBuffs.Next(out)
            local seen = {}
            for _, offer in ipairs(out) do seen[#seen + 1] = offer.slot .. " " .. offer.spell end
            assert.are.same({ "16 Deadly Poison", "16 Sharpening stone", "17 Instant Poison", "17 Mana oil" }, seen)
        end)

        it("offers the stone or oil when the imbue chosen can't be had (none carried)", function()
            boot({ class = "ROGUE", imbue = "deadlyPoison", stone = "wizardOil",
                items = { [W.brilliantWizardOil] = 1 } })
            assert.are.equal("/use item:20749\n/use 16", macro())
        end)

        it("counts a refusal for its own layer: the other is still offered", function()
            boot({ class = "ROGUE", imbue = "deadlyPoison", stone = "sharpening",
                items = { [W.deadlyPoison5] = 1, [W.denseSharpeningStone] = 1 },
                before = function(s) s.weaponRefusal = "Item can't be enchanted." end })
            assert.are.equal("/use item:20844\n/use 16", macro())
            press()
            assert.are.equal("/use item:12404\n/use 16", macro(), "the poison waits; the stone doesn't")
            press()
            assert.is_nil(macro(), "each layer keeps its own refusal: the stone's doesn't free the poison")
        end)

        it("offers nothing from a kind saved mid-session in the other layer's setting", function()
            boot({ class = "ROGUE", items = { [W.deadlyPoison5] = 1, [W.denseSharpeningStone] = 1 } })
            ns.db.buffBack.weaponMainImbue = "sharpening"
            ns.db.buffBack.weaponMain = "deadlyPoison"
            assert.is_nil(macro())
        end)
    end)

    describe("a weapon buff that just landed (white)", function()
        -- The game slow to show what landed: the hand reads bare.
        local function slow() _G.C_Item.GetWeaponEnchantInfo = function() return {} end end

        it("keeps a trigger's buff mode on for the hand's other layer, offered at once", function()
            boot({ class = "SHAMAN", imbue = "rockbiter", stone = "sharpening", known = { ROCKBITER_6 },
                items = { [W.denseSharpeningStone] = 1 }, auto = true })
            ns.db.buffBack.autoOffDone = true
            assert.is_true(ns.BuffMode.IsAuto())
            assert.are.equal(IMBUES.SHAMAN.macro, macro())
            press()
            ns.BuffButton.Refresh()
            assert.is_true(ns.BuffMode.IsOn(), "the stone is still to come")
            assert.are.equal("/use item:12404\n/use 16", macro())
            press()
            ns.BuffButton.Refresh()
            assert.is_false(ns.BuffMode.IsOn(), "both on: done")
        end)

        it("counts it in its layer until the game shows it: the other layer is offered meanwhile", function()
            boot({ class = "ROGUE", imbue = "deadlyPoison", stone = "sharpening",
                items = { [W.deadlyPoison5] = 2, [W.denseSharpeningStone] = 1 } })
            press()
            slow()
            assert.are.equal("/use item:12404\n/use 16", macro(), "the stone, never the poison again")
            settle()
            assert.are.equal("/use item:20844\n/use 16", macro(), "still not shown: offered again")
        end)

        it("counts each layer that landed apart: a second landing never frees the first", function()
            boot({ class = "ROGUE", imbue = "deadlyPoison", stone = "sharpening",
                items = { [W.deadlyPoison5] = 2, [W.denseSharpeningStone] = 2 } })
            press()
            slow()
            wow.advance(3)
            assert.are.equal("/use item:12404\n/use 16", macro())
            press()
            wow.advance(1)
            assert.is_nil(macro(), "neither again while the game is slow to show them")
            wow.advance(ns.WeaponBuffs.JUST_GIVEN_SECONDS - 3)
            assert.are.equal("/use item:20844\n/use 16", macro(), "the poison's time is up: offered again")
        end)

        it("holds the whole hand for one of a kind it doesn't know", function()
            boot({ class = "ROGUE", imbue = "deadlyPoison", stone = "sharpening",
                items = { [W.deadlyPoison5] = 1, [W.denseSharpeningStone] = 1 } })
            ns.WeaponBuffs.NoteGiven(16, "somethingNew")
            assert.is_nil(macro())
            settle()
            assert.are.equal("/use item:20844\n/use 16", macro())
            -- Beside one of yours too (#620): held, and nothing learned.
            press()
            settle()
            assert.are.equal("/use item:12404\n/use 16", macro())
            ns.WeaponBuffs.NoteGiven(16, "somethingNew")
            assert.is_nil(macro())
            settle()
            assert.are.equal("/use item:12404\n/use 16", macro())
            assert.are.same({}, wow.errors)
        end)

        it("keeps the other layer's refusals when one lands", function()
            boot({ class = "ROGUE", imbue = "deadlyPoison", stone = "sharpening",
                items = { [W.deadlyPoison5] = 1, [W.denseSharpeningStone] = 1 } })
            ns.WeaponBuffs.NoteRefused(16, wow.GEAR.sword, "sharpening")
            ns.WeaponBuffs.NoteRefused(16, wow.GEAR.sword, "sharpening")
            press()
            assert.are.equal(2630, wow.enchantOn(16, "imbue").id)
            settle()
            assert.is_nil(macro(), "the stone stays stopped")
            assert.matches("refused your", why(), 1, true)
        end)
    end)

    describe("reading the two layers (black: fail closed)", function()
        -- The hand's answer replaced by entries, as the game might give them.
        local function answer(entries)
            _G.C_Item.GetWeaponEnchantInfo = function(slot) return slot == 0 and entries or {} end
        end
        local function entry(kind, id, has)
            return { hasEnchant = has ~= false, enchantType = kind, timeLeft = 60000, charges = 0, enchantID = id,
                enchantIconID = 1 }
        end
        before_each(function()
            bootPair("SHAMAN", "sharpening")
        end)

        it("reads a bare hand: no entries, or one that says no enchant", function()
            answer({})
            assert.are.equal(IMBUES.SHAMAN.macro, macro())
            answer({ entry(0, 0, false) })
            assert.are.equal(IMBUES.SHAMAN.macro, macro())
        end)

        it("leaves out a permanent enchant (type 1): it is neither layer", function()
            answer({ entry(1, 1900) })
            assert.are.equal(IMBUES.SHAMAN.macro, macro())
        end)

        it("reads each layer by its type, in either order", function()
            answer({ entry(2, 1643) })
            assert.are.equal(IMBUES.SHAMAN.macro, macro(), "the stone on: the imbue is missing")
            answer({ entry(3, 1664) })
            assert.are.equal("/use item:12404\n/use 16", macro(), "the imbue on: the stone is missing")
            answer({ entry(2, 1643), entry(3, 1664) })
            assert.is_nil(macro(), "both on")
            answer({ entry(3, 1664), entry(2, 1643) })
            assert.is_nil(macro())
        end)

        for name, entries in pairs({
            ["two of one layer"] = { { 2, 1643 }, { 2, 2628 } },
            ["an unknown type"] = { { 4, 1643 } },
            ["a fractional type"] = { { 2.5, 1643 } },
            ["an imbue of ours read as a stone"] = { { 2, 1664 } },
            ["a stone of ours read as an imbue"] = { { 3, 1643 } },
        }) do
            it("offers nothing for the hand on " .. name, function()
                local list = {}
                for _, e in ipairs(entries) do list[#list + 1] = entry(e[1], e[2]) end
                answer(list)
                assert.is_nil(macro())
                assert.are.equal("can't read your main hand's enchants", why())
            end)
        end

        for name, change in pairs({
            ["a secret list"] = function() wow.state.weaponSecrets.enchantList = true end,
            ["secret values"] = function() wow.state.weaponSecrets.enchants = true end,
            ["an error"] = function() wow.state.weaponSecrets.error = true end,
            ["no such function"] = function() _G.C_Item.GetWeaponEnchantInfo = nil end,
            ["a list that isn't one"] = function() answer("junk") end,
            ["an entry that isn't one"] = function() answer({ "junk" }) end,
            ["a flag that isn't a yes or no"] = function() answer({ { hasEnchant = 1, enchantType = 2 } }) end,
            ["a type that isn't a number"] = function() answer({ { hasEnchant = true, enchantType = "2" } }) end,
            ["a secret entry"] = function() answer({ wow.secret(entry(2, 1643)) }) end,
        }) do
            it("offers nothing for the hand on " .. name, function()
                wow.enchant(16, 1643) -- something to read, so a secret value is met
                change()
                assert.is_nil(macro())
                assert.matches("can't read your main hand's enchants", why(), 1, true)
                assert.are.same({}, wow.errors)
            end)
        end
    end)

    describe("a warlock's Firestone and Spellstone (white)", function()
        it("conjures one when none is carried, with buff mode's key too, then a click applies it", function()
            boot({ class = "WARLOCK", imbue = "firestone", known = { CREATE_FIRESTONE } })
            assert.are.equal("/cast Create Firestone", macro())
            assert.is_nil(ns.BuffButton.KeyWaitsNow(), "a spell: the key may cast it")
            pressKey()
            assert.are.equal(1, #wow.created)
            assert.are.equal(W.majorFirestone, wow.created[1].item)
            assert.matches("Cast Create Firestone.", button.result:GetText(), 1, true)
            assert.are.equal("/use item:13701\n/use 16", macro(), "made: now applied, at once")
            assert.are.equal(ns.BuffButton.ITEM_WAITS, ns.BuffButton.KeyWaitsNow())
            pressKey()
            assert.are.equal(0, #wow.applied, "the key never uses the stone")
            press()
            assert.are.equal(1825, wow.enchantOn(16, "imbue").id)
            assert.are.equal(0, wow.state.items[W.majorFirestone])
            settle()
            assert.is_nil(macro())
        end)

        it("conjures a Spellstone the same way", function()
            boot({ class = "WARLOCK", imbue = "spellstone", known = { CREATE_SPELLSTONE } })
            assert.are.equal("/cast Create Spellstone", macro())
            press()
            assert.are.equal("/use item:13603\n/use 16", macro())
            press()
            assert.are.equal(8061, wow.enchantOn(16, "imbue").id)
        end)

        it("holds back a Create spell the game refused, apart from the stone it makes", function()
            boot({ class = "WARLOCK", imbue = "firestone", known = { CREATE_FIRESTONE },
                before = function(s) s.weaponRefusal = "Item can't be enchanted." end })
            assert.are.equal("/cast Create Firestone", macro())
            press()
            assert.are.equal(0, #wow.created)
            assert.is_nil(macro())
            assert.are.equal("the game refused your last Create Firestone on your main hand", why())
        end)

        it("applies the best one carried, never conjuring another", function()
            boot({ class = "WARLOCK", imbue = "firestone", known = { CREATE_FIRESTONE },
                items = { [W.lesserFirestone] = 1 } })
            assert.are.equal("/use item:1254\n/use 16", macro())
        end)

        it("says why when it can neither apply nor conjure one", function()
            boot({ class = "WARLOCK", imbue = "firestone" })
            assert.is_nil(macro())
            assert.are.equal("no Firestone in your bags, and you don't know Create Firestone", why())
            boot({ class = "WARLOCK", imbue = "firestone", known = { CREATE_FIRESTONE },
                before = function(s) s.unusable["Create Firestone"] = "other" end })
            assert.is_nil(macro())
            assert.are.equal("no Firestone in your bags, and can't cast Create Firestone now", why())
        end)

        it("shares the main hand with a stone or oil", function()
            boot({ class = "WARLOCK", imbue = "firestone", stone = "wizardOil",
                items = { [W.majorFirestone] = 1, [W.brilliantWizardOil] = 1 } })
            press()
            settle()
            assert.are.equal("/use item:20749\n/use 16", macro())
            press()
            assert.are.equal(1825, wow.enchantOn(16, "imbue").id)
            assert.are.equal(2628, wow.enchantOn(16, "stone").id)
        end)

        it("is never offered for the off hand (#620)", function()
            boot({ class = "WARLOCK", offImbue = "firestone", items = { [W.majorFirestone] = 1 },
                before = function(s) s.equipped[17] = wow.GEAR.dagger end })
            assert.is_nil(macro())
        end)

        it("builds a Create macro only from a name safe in one", function()
            local Macro = ns.WeaponBuffs.Macro
            assert.are.equal("/cast Create Firestone",
                Macro({ weapon = true, slot = 16, create = true, castName = "Create Firestone" }))
            assert.is_nil(Macro({ weapon = true, slot = 16, create = true, castName = "Create\n/cast Hearthstone" }))
            assert.is_nil(Macro({ weapon = true, slot = 18, create = true, castName = "Create Firestone" }))
        end)
    end)

    describe("old settings (white)", function()
        -- A character's own settings as an older version saved them (one
        -- kind per hand), at its next login.
        local function loaded(settings)
            ns = wow.boot({ db = { schemaVersion = 10 } })
            wow.fire("PLAYER_LOGOUT")
            local db = _G.FriendlyForeverDB
            assert.is_string(db.characterLive)
            settings.weaponBuffs = true
            -- Its record, and the live settings it last logged out with.
            db.characters[db.characterLive].settings = settings
            for _, field in ipairs(ns.Config.WEAPON_FIELDS) do db.buffBack[field] = settings[field] end
            ns = wow.boot({ db = db })
            local b = ns.db.buffBack
            assert.is_true(b.weaponBuffs, "its own settings, loaded")
            return { b.weaponMain, b.weaponMainImbue, b.weaponOff, b.weaponOffImbue }
        end

        it("move an imbue chosen for a hand to that hand's imbue, once", function()
            assert.are.same({ "none", "deadlyPoison", "none", "instantPoison" },
                loaded({ weaponMain = "deadlyPoison", weaponOff = "instantPoison" }))
            assert.are.same({ "none", "windfury", "sharpening", "none" },
                loaded({ weaponMain = "windfury", weaponOff = "sharpening" }))
        end)

        it("keep a stone or oil where it is, and an imbue already set over an old one", function()
            assert.are.same({ "wizardOil", "none", "none", "none" }, loaded({ weaponMain = "wizardOil" }))
            assert.are.same({ "none", "woundPoison", "none", "none" },
                loaded({ weaponMain = "deadlyPoison", weaponMainImbue = "woundPoison" }))
        end)

        it("drop a kind saved in the wrong layer, and junk", function()
            assert.are.same({ "none", "none", "none", "none" },
                loaded({ weaponMainImbue = "sharpening", weaponOffImbue = 42, weaponMain = {} }))
        end)

        -- Log in as a character, with the saved settings db.
        local function login(name, db, nameUnread)
            ns = wow.boot({ db = db, before = function(state)
                state.units.player = { name = name, surname = "Vale", id = name .. "-Vale", isPlayer = true,
                    level = 60 }
                if nameUnread then state.units.player.nameLoading = true end
            end })
        end
        local function logout()
            wow.fire("PLAYER_LOGOUT")
            return _G.FriendlyForeverDB
        end
        after_each(function() _G.FriendlyForeverDB = nil end)

        it("keep each character's imbues its own (#508)", function()
            login("Ann", { schemaVersion = 10 })
            ns.db.buffBack.weaponMainImbue, ns.db.buffBack.weaponOffImbue = "deadlyPoison", "instantPoison"
            login("Bo", logout())
            assert.are.same({ "none", "none" }, { ns.db.buffBack.weaponMainImbue, ns.db.buffBack.weaponOffImbue },
                "Bo's start unset, not Ann's")
            ns.db.buffBack.weaponMainImbue = "windfury"
            login("Ann", logout())
            assert.are.same({ "deadlyPoison", "instantPoison" },
                { ns.db.buffBack.weaponMainImbue, ns.db.buffBack.weaponOffImbue })
            login("Bo", logout())
            assert.are.equal("windfury", ns.db.buffBack.weaponMainImbue)
            assert.are.same({}, wow.errors)
        end)

        it("are off while the character's name can't be read, and come back once it can (#574)", function()
            login("Ann", { schemaVersion = 10 })
            ns.db.buffBack.weaponBuffs, ns.db.buffBack.weaponMainImbue = true, "deadlyPoison"
            login("Ann", logout(), true)
            assert.are.same({ false, "none" }, { ns.db.buffBack.weaponBuffs, ns.db.buffBack.weaponMainImbue },
                "nobody's imbue offered meanwhile")
            wow.state.units.player.nameLoading = nil
            wow.advance(ns.Profiles.RETRY_SECONDS)
            assert.are.same({ true, "deadlyPoison" }, { ns.db.buffBack.weaponBuffs, ns.db.buffBack.weaponMainImbue })
        end)

        it("move an imbue in a character's own saved settings too", function()
            boot({ class = "MAGE" })
            local checked = ns.Config.ValidCharacter({ weaponMain = "rockbiter", weaponOff = "weightstone" })
            assert.are.equal("none", checked.weaponMain)
            assert.are.equal("rockbiter", checked.weaponMainImbue)
            assert.are.equal("weightstone", checked.weaponOff)
            assert.are.equal("none", checked.weaponOffImbue)
        end)
    end)
end)
