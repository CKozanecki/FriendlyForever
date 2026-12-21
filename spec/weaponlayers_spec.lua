-- Spec: #619
-- Two weapon buffs per hand where Forever stacks them: each hand has a stone
-- or oil layer and an imbue layer (a poison, a shaman's imbue, a warlock's
-- Firestone or Spellstone), each chosen on its own. A hand with one layer is
-- offered its missing layer only where Blizzard says the two share a hand,
-- and nothing where they don't or the layers can't be told apart (fail
-- closed). A warlock carrying no Firestone or Spellstone is offered its
-- Create spell, which buff mode's key may cast; the stone itself is used by a
-- click only (#544). Old settings, one kind per hand, load cleanly.
local wow = require("spec.support.wow")

local W = wow.WEAPON
local ROCKBITER_6 = 16316
local CREATE_FIRESTONE, CREATE_SPELLSTONE = 17953, 17728

-- The pairs Blizzard's deep dives name (docs/forever-facts.md, "Two weapon
-- buffs on one hand"): [imbue's class] = the stones and oils it shares a
-- hand with. Anything else doesn't stack (the owner, #619).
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
                local stacks = NAMED[class][stoneKey] == true
                local pair = class .. "'s " .. imbue.kind .. " with " .. stoneKey

                it(pair .. ": both bare, the imbue first, then the stone or oil only if they share the hand", function()
                    bootPair(class, stoneKey)
                    assert.are.equal(imbue.macro, macro(), "the imbue first")
                    press()
                    assert.are.equal(imbue.enchant, wow.enchantOn(16, "imbue").id)
                    settle()
                    if stacks then
                        assert.are.equal("/use item:" .. stone.item .. "\n/use 16", macro())
                        press()
                        assert.are.equal(stone.enchant, wow.enchantOn(16, "stone").id)
                        assert.are.equal(imbue.enchant, wow.enchantOn(16, "imbue").id, "both on the hand")
                    else
                        assert.is_nil(macro(), "it would replace the imbue")
                        assert.matches("doesn't share it with", why(), 1, true)
                    end
                    settle()
                    assert.is_nil(macro(), "nothing more")
                    assert.are.same({}, wow.errors)
                end)

                it(pair .. ": a stone or oil already on, the imbue only if they share the hand", function()
                    bootPair(class, stoneKey, function(s)
                        s.weaponEnchants[16] = { id = stone.enchant, expires = 1e9, charges = 0 }
                    end)
                    if stacks then
                        assert.are.equal(imbue.macro, macro())
                        press()
                        assert.are.equal(stone.enchant, wow.enchantOn(16, "stone").id, "the stone or oil kept")
                    else
                        assert.is_nil(macro())
                        assert.matches("doesn't share it with " .. ns.WeaponBuffs.KINDS[imbue.kind].label, why(), 1,
                            true)
                        assert.are.equal(0, #wow.applied)
                    end
                end)

                it(pair .. ": the imbue already on, the stone or oil only if they share the hand", function()
                    bootPair(class, stoneKey, function(s)
                        s.weaponImbues[16] = { id = imbue.enchant, expires = 1e9, charges = 0 }
                    end)
                    if stacks then
                        assert.are.equal("/use item:" .. stone.item .. "\n/use 16", macro())
                    else
                        assert.is_nil(macro())
                        assert.matches("doesn't share it", why(), 1, true)
                    end
                end)
            end
        end

        it("never offers a stone or oil over an imbue the addon doesn't know, nor an imbue over such a stone", function()
            bootPair("SHAMAN", "sharpening", function(s)
                s.weaponImbues[16] = { id = 9999, expires = 1e9, charges = 0 }
            end)
            assert.is_nil(macro(), "an unknown imbue shares the hand with nothing")
            bootPair("SHAMAN", "sharpening", function(s)
                s.weaponEnchants[16] = { id = 9999, expires = 1e9, charges = 0 }
            end)
            assert.is_nil(macro(), "an unknown stone or oil shares it with nothing")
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
            -- Mana oil shares no hand with a poison: it isn't listed beside one.
            assert.are.same({ "16 Deadly Poison", "16 Sharpening stone", "17 Instant Poison" }, seen)
        end)

        it("leaves the stone or oil to wait when an imbue the same look offers wouldn't share the hand", function()
            boot({ class = "ROGUE", imbue = "deadlyPoison", stone = "wizardOil",
                items = { [W.deadlyPoison5] = 1, [W.brilliantWizardOil] = 1 } })
            local out = {}
            ns.WeaponBuffs.Next(out)
            assert.are.equal(1, #out, "the poison alone")
            assert.are.equal(W.deadlyPoison5, out[1].item)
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

        it("counts it in its layer until the game shows it: the other layer only if they share the hand", function()
            boot({ class = "ROGUE", imbue = "deadlyPoison", stone = "sharpening",
                items = { [W.deadlyPoison5] = 2, [W.denseSharpeningStone] = 1 } })
            press()
            slow()
            assert.are.equal("/use item:12404\n/use 16", macro(), "the stone, never the poison again")
            boot({ class = "ROGUE", imbue = "deadlyPoison", stone = "wizardOil",
                items = { [W.deadlyPoison5] = 2, [W.brilliantWizardOil] = 1 } })
            press()
            slow()
            assert.is_nil(macro())
            local _, reason, settled = ns.WeaponBuffs.Next()
            assert.are.equal("your Deadly Poison on your main hand doesn't share it with Wizard oil", reason)
            assert.is_true(settled)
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

        it("shares the main hand with wizard oil only", function()
            boot({ class = "WARLOCK", imbue = "firestone", stone = "wizardOil",
                items = { [W.majorFirestone] = 1, [W.brilliantWizardOil] = 1 } })
            press()
            settle()
            assert.are.equal("/use item:20749\n/use 16", macro())
            press()
            assert.are.equal(1825, wow.enchantOn(16, "imbue").id)
            assert.are.equal(2628, wow.enchantOn(16, "stone").id)
        end)

        it("is never offered for the off hand (#620: the pessimistic choice)", function()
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
