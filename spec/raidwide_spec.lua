-- Spec: #611
-- Group buffs cover the whole raid (#611, the owner, 2026-12-20): in WoW
-- Forever Arcane Brilliance, the Prayers and Gift of the Wild reach every
-- raid member, whatever their subgroup. Buff mode aims and counts them over
-- the whole raid, every group-cast safety check applies to the whole raid,
-- and while the group version could go out, raid members it can't reach,
-- or too few missing it, get no single buff: it comes again once enough in
-- range are missing it. In a party, or solo, nothing changes. The raid
-- split and the leader's assignments keep to Blessings: spec/raidsplit_spec.lua
-- and spec/raidlead_spec.lua.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local ITEM = wow.ITEM
local INTELLECT, BRILLIANCE = 10157, 23028
local FORT_6, FORT_5, PRAYER_FORT_1 = 10938, 10937, 21562
local MOTW, MOTW_6, GIFT_2, GIFT_1 = 9885, 9884, 21850, 21849

-- Eight raid members, one in each subgroup: Ann in 1 ... Hal in 8.
local NAMES = { "Ann-Vale", "Bo-Fern", "Cid-Rock", "Dot-Moss", "Eve-Hill", "Fay-Dale", "Gus-Reed", "Hal-Pike" }

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

describe("Group buffs cover the whole raid (#611)", function()
    local ns, button

    -- opts.class, opts.known (spell IDs), opts.items, opts.db, opts.buffSelf,
    -- opts.party (a party of four instead of the raid), opts.solo.
    local function boot(opts)
        opts = opts or {}
        ns = wow.boot({ db = opts.db, buffSelf = opts.buffSelf, before = function(state)
            state.class = opts.class or "MAGE"
            state.knownSpells = {}
            for _, id in ipairs(opts.known or { INTELLECT, BRILLIANCE }) do state.knownSpells[id] = true end
            state.items = opts.items or { [ITEM.arcanePowder] = 5 }
        end })
        button = ns.BuffButton.Frame()
        slash("buffmode on")
        if opts.party then
            wow.setGroup("party", { "Ann-Vale", "Bo-Fern", "Cid-Rock", "Dot-Moss" })
        elseif not opts.solo then
            wow.setGroup("raid", NAMES)
            for i = 1, #NAMES do wow.state.units["raid" .. i].subgroup = i end
        end
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.advance(0)
    end

    local function macro() return button:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText) end

    -- What the armed button casts, and on whom, after a fresh look.
    local function armed()
        ns.BuffButton.Refresh()
        local text = macro()
        if not text then return nil end
        local self = text:match("/cast %[@player,nodead%] ([^\n]+)")
        if self then return "me: " .. self end
        return text:match("/targetexact ([^\n]+)") .. ": " .. text:match("/cast %[help,nodead%] ([^\n]+)")
    end

    -- The raid slot of each member, and yours.
    local function slots()
        local out = {}
        for token, u in pairs(wow.state.units) do
            if token:find("^raid%d") then out[#out + 1] = token end
            if token:find("^raid%d") and u == wow.state.units.player then out.me = token end
        end
        return out
    end

    -- Everyone but those named wears spell from you.
    local function allWearBut(spell, but)
        local skip = {}
        for _, token in ipairs(but or {}) do skip[token] = true end
        for _, token in ipairs(slots()) do
            if not skip[token] then wow.wearBuff(token, spell, { source = "player" }) end
        end
    end

    describe("aimed at, and counting, the whole raid (white)", function()
        it("one cast reaches all eight subgroups, and you; the button says Raid and counts them all", function()
            boot()
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
            assert.are.equal("Raid (8 missing)", button.title:GetText())
            assert.are.equal("Arcane Brilliance", button.subtitle:GetText())
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal(1, #wow.casts)
            local cast = wow.casts[1]
            assert.are.equal(BRILLIANCE, cast.id)
            local want = {}
            for i, name in ipairs(NAMES) do want[i] = name end
            want[#want + 1] = "Me"
            assert.are.same(want, cast.covered)
            for i = 1, #NAMES do
                assert.are.same({ BRILLIANCE }, wow.state.units["raid" .. i].auras, NAMES[i])
            end
            assert.are.same({}, wow.flaggedBy)
            -- Nothing left to do: settled.
            assert.is_nil((ns.GroupBuffs.Next()))
            assert.are.same({}, wow.errors)
        end)

        it("members of different subgroups count together: three apart are enough", function()
            boot()
            allWearBut(INTELLECT, { "raid1", "raid4", "raid8" })
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
            assert.are.equal("Raid (3 missing)", button.title:GetText())
        end)
    end)

    describe("every safety check applies to the whole raid (black)", function()
        -- Hal is in subgroup 8, far from Ann, the cast's aim in subgroup 1.
        it("a member flagged for PvP in another subgroup stops it, unless you are flagged", function()
            boot()
            wow.state.units.raid8.pvp = true
            assert.are.equal("Ann Vale: Arcane Intellect", armed())
            assert.is_truthy(button.subtitle:GetText():find("Hal Pike is flagged for PvP and you aren't", 1, true))
            wow.state.pvp = true
            assert.are.equal("Ann Vale: Arcane Brilliance", armed(), "flagged yourself: nothing to lose")
        end)

        it("a flagged member who already has it, or is out of range, still stops it", function()
            boot()
            wow.wearBuff("raid8", INTELLECT, { source = "player" })
            wow.state.units.raid8.pvp = true
            assert.are.equal("Ann Vale: Arcane Intellect", armed())
            wow.state.units.raid8.auras = {}
            wow.state.units.raid8.outOfRange = true
            assert.are.equal("Ann Vale: Arcane Intellect", armed())
        end)

        it("a member whose flag can't be read, in another subgroup, stops it", function()
            boot()
            wow.state.units.raid7.secrets = { pvp = true }
            assert.are.equal("Ann Vale: Arcane Intellect", armed())
            assert.is_truthy(button.subtitle:GetText():find("can't see whether", 1, true))
        end)

        it("your rules for a member in another subgroup stop it", function()
            boot({ class = "PRIEST", known = { FORT_6, PRAYER_FORT_1 }, items = { [ITEM.holyCandle] = 5 } })
            assert.are.equal("Ann Vale: Prayer of Fortitude", armed())
            ns.db.buffBack.whoGets = { fortitude = { rule = "notTanks" } }
            wow.state.units.raid8.role = "TANK"
            assert.are.equal("Ann Vale: Power Word: Fortitude", armed())
            assert.is_truthy(button.subtitle:GetText():find("your rules leave Hal Pike out", 1, true))
            -- A role that can't be read stops it too.
            wow.state.units.raid8.role = "NONE"
            wow.state.units.raid8.secrets = { role = true, mainTank = true }
            assert.are.equal("Ann Vale: Power Word: Fortitude", armed())
        end)

        it("a higher rank of yours on a member in another subgroup stops it", function()
            -- Prayer of Fortitude rank 1 matches Power Word: Fortitude rank 5;
            -- rank 6 is higher.
            boot({ class = "PRIEST", known = { FORT_6, FORT_5, PRAYER_FORT_1 }, items = { [ITEM.holyCandle] = 5 } })
            ns.db.buffBack.topUpMinutes = 5
            wow.wearBuff("raid8", FORT_6, { source = "player", duration = 30 })
            wow.state.units.raid8.auraExpires[1] = wow.now + 20 -- running low
            assert.are.equal("Ann Vale: Power Word: Fortitude", armed())
            assert.is_truthy(button.subtitle:GetText():find("Hal Pike wears a higher rank of yours", 1, true))
        end)

        it("a stronger buff running low anywhere in the raid gives single buffs (#206)", function()
            -- You know Mark rank 7 but only Gift rank 1; the raid wears
            -- another druid's Gift rank 2, running low.
            boot({ class = "DRUID", known = { MOTW, MOTW_6, GIFT_1 }, items = { [ITEM.wildBerries] = 5 } })
            for _, token in ipairs(slots()) do
                wow.wearBuff(token, GIFT_2, { source = "raid2" })
                local u = wow.state.units[token]
                u.auraExpires[#u.auras] = wow.now + 60
            end
            assert.are.equal("Ann Vale: Mark of the Wild", armed())
            assert.is_truthy(button.subtitle:GetText():find("stronger than your Gift of the Wild", 1, true))
        end)
    end)

    describe("enough in range, or the last ones in the raid (white)", function()
        -- The group cast lands while Gus and Hal are out of range.
        local function castWithTwoAway(opts)
            boot(opts)
            wow.state.units.raid7.outOfRange = true
            wow.state.units.raid8.outOfRange = true
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
            assert.are.equal(opts and opts.buffSelf and "Raid (7 missing)" or "Raid (6 missing)", button.title:GetText(),
                "only those in range count")
            wow.pressKey("MOUSEWHEELUP")
            local covered = wow.casts[#wow.casts].covered
            for _, name in ipairs(covered) do
                assert.are_not.equal("Gus-Reed", name)
                assert.are_not.equal("Hal-Pike", name)
            end
            assert.is_nil(wow.state.units.raid7.auras)
            -- Past the just-given window, so they're plainly missing it.
            wow.advance(ns.GroupBuffs.JUST_GIVEN_SECONDS + 1)
            wow.state.units.raid7.outOfRange = nil
            wow.state.units.raid8.outOfRange = nil
        end

        it("back in range, the last two get the group version: it refreshes everyone", function()
            castWithTwoAway()
            assert.are.equal("Gus Reed: Arcane Brilliance", armed())
            assert.are.equal("Raid (2 missing)", button.title:GetText())
            wow.pressKey("MOUSEWHEELUP")
            local cast = wow.casts[#wow.casts]
            assert.are.equal(BRILLIANCE, cast.id)
            assert.are.equal(9, #cast.covered, "all eight and you")
            assert.are.same({ BRILLIANCE }, wow.state.units.raid8.auras)
            assert.is_nil((ns.GroupBuffs.Next()))
            assert.are.same({}, wow.errors)
        end)

        it("the last one alone gets it too, once in range; out of range, nothing is offered", function()
            boot()
            allWearBut(INTELLECT, { "raid8" })
            wow.state.units.raid8.outOfRange = true
            assert.is_nil(armed())
            wow.state.units.raid8.outOfRange = nil
            assert.are.equal("Hal Pike: Arcane Brilliance", armed())
            assert.are.equal("Raid (1 missing)", button.title:GetText())
        end)

        it("with enough missing in the raid but fewer in range, single buffs for those in range, and the reason",
            function()
            boot()
            allWearBut(INTELLECT, { "raid1", "raid2", "raid7", "raid8" })
            wow.state.units.raid7.outOfRange = true
            wow.state.units.raid8.outOfRange = true
            assert.are.equal("Ann Vale: Arcane Intellect", armed())
            assert.is_truthy(button.subtitle:GetText():find("Only 2 in range missing it, Arcane Brilliance needs 3",
                1, true), button.subtitle:GetText())
            -- One back in range: three, enough.
            wow.state.units.raid7.outOfRange = nil
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
            assert.are.equal("Raid (3 missing)", button.title:GetText())
        end)

        it("members out of range count towards the raid's total: with them it isn't the last ones", function()
            boot()
            allWearBut(INTELLECT, { "raid1", "raid7", "raid8" })
            wow.state.units.raid7.outOfRange = true
            wow.state.units.raid8.outOfRange = true
            -- Three missing in the raid, one in range: single buffs.
            assert.are.equal("Ann Vale: Arcane Intellect", armed())
            assert.is_truthy(button.subtitle:GetText():find("Only 1 in range missing it", 1, true))
            -- Two of them wearing it now: the last one gets the group version.
            wow.wearBuff("raid7", INTELLECT, { source = "player" })
            wow.wearBuff("raid8", INTELLECT, { source = "player" })
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
        end)

        it("members too far for the game to show, dead, held back or skipped count towards the total too; "
            .. "the offline don't", function()
            local function setup(state)
                boot()
                allWearBut(INTELLECT, { "raid1", "raid2", "raid4", "raid5", "raid6", "raid7", "raid8" })
                for i = 4, 8 do state(wow.state.units["raid" .. i]) end
            end
            -- Five out of sight: seven missing in the raid, two in range.
            setup(function(u) u.hidden = true end)
            assert.are.equal("Ann Vale: Arcane Intellect", armed())
            assert.is_truthy(button.subtitle:GetText():find("Only 2 in range missing it", 1, true))
            setup(function(u) u.dead = true end)
            assert.are.equal("Ann Vale: Arcane Intellect", armed(), "dead")
            -- Offline may never come back: the two are the last ones.
            setup(function(u) u.offline = true end)
            assert.are.equal("Ann Vale: Arcane Brilliance", armed(), "offline")
            assert.are.equal("Raid (2 missing)", button.title:GetText())
            -- Held back after the game refused a cast to them, or right-clicked.
            boot()
            allWearBut(INTELLECT, { "raid1", "raid2", "raid3" })
            ns.GroupBuffs.NoteRefused("Cid-Rock")
            assert.are.equal("Ann Vale: Arcane Intellect", armed(), "held back")
            boot()
            allWearBut(INTELLECT, { "raid1", "raid2", "raid3" })
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
            ns.GroupBuffs.Skip("Cid-Rock")
            assert.are.equal("Ann Vale: Arcane Intellect", armed(), "skipped")
        end)

        it("in buff mode's Missing look, a member out of range is in neither list, though wearing it", function()
            boot()
            wow.wearBuff("raid8", INTELLECT, { source = "player" })
            wow.state.units.raid8.outOfRange = true
            local list, worn = ns.GroupBuffs.Missing()
            assert.is_nil(worn["Hal-Pike\1intellect"])
            for _, entry in ipairs(list) do assert.are_not.equal("Hal-Pike", entry.name) end
            assert.are.equal("Ann-Vale", list[1] and list[1].name, "the others are looked at")
        end)

        it("a member the group version can't reach, though close by, doesn't count as in range", function()
            -- Close by for the game's group range (UnitInRange), but out of
            -- the spell's own: buff mode still lists them, the cast wouldn't
            -- reach them.
            boot()
            allWearBut(INTELLECT, { "raid1", "raid2", "raid3" })
            wow.state.units.raid3.outOfSpellRange = true
            assert.are.equal("Ann Vale: Arcane Intellect", armed())
            assert.is_truthy(button.subtitle:GetText():find("Only 2 in range missing it", 1, true))
            wow.state.units.raid3.outOfSpellRange = nil
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
            assert.are.equal("Raid (3 missing)", button.title:GetText())
        end)

        it("a member the game won't say the spell reaches counts as in range, as the aim treats them", function()
            boot()
            allWearBut(INTELLECT, { "raid1", "raid2", "raid3" })
            wow.state.units.raid3.spellRangeUnknown = true
            -- Ann, Bo and Cid: three in range.
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
            assert.are.equal("Raid (3 missing)", button.title:GetText())
        end)

        it("you always count as in range, whatever the game says of the spell's reach to you", function()
            boot({ buffSelf = true })
            allWearBut(INTELLECT, { "raid3", "raid8" })
            wow.state.playerAuras = {}
            wow.state.units.player.outOfSpellRange = true
            -- You, Cid and Hal: three, in range.
            assert.are.equal("Cid Rock: Arcane Brilliance", armed())
            assert.are.equal("Raid (3 missing)", button.title:GetText())
        end)

        it("you count among the last ones: you and one other get the group version", function()
            boot({ buffSelf = true })
            allWearBut(INTELLECT, { "raid8" })
            wow.state.playerAuras = {}
            assert.are.equal("Hal Pike: Arcane Brilliance", armed())
            assert.are.equal("Raid (2 missing)", button.title:GetText())
        end)

        it("with the group version off, single buffs work as before", function()
            castWithTwoAway()
            ns.db.buffBack.groupVersions = false
            assert.are.equal("Gus Reed: Arcane Intellect", armed())
        end)

        it("with a check failing (a flag), single buffs work as before", function()
            castWithTwoAway()
            wow.state.units.raid5.pvp = true
            assert.are.equal("Gus Reed: Arcane Intellect", armed())
        end)

        it("with the raid's group version skipped by right-click, single buffs work as before", function()
            castWithTwoAway()
            assert.are.equal("Gus Reed: Arcane Brilliance", armed())
            wow.press(button, "RightButton")
            assert.are.equal("Gus Reed: Arcane Intellect", armed())
            assert.is_truthy(button.subtitle:GetText():find("You skipped Raid", 1, true))
        end)

        it("without the group version learned, single buffs work as before", function()
            boot({ known = { INTELLECT } })
            allWearBut(INTELLECT, { "raid7", "raid8" })
            assert.are.equal("Gus Reed: Arcane Intellect", armed())
        end)
    end)

    describe("the game says whether you can cast the group version (#611, #613) (white)", function()
        it("with Reagent Economy and no reagent, the group version is cast, using none", function()
            boot({ items = {} })
            wow.state.reagentFree = true
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal(BRILLIANCE, wow.casts[#wow.casts].id)
            assert.are.same({ BRILLIANCE }, wow.state.units.raid8.auras)
            assert.is_nil(wow.state.items[ITEM.arcanePowder])
            assert.are.same({}, wow.errors)
        end)

        it("without it and no reagent, single buffs, and the reason", function()
            boot({ items = {} })
            assert.are.equal("Ann Vale: Arcane Intellect", armed())
            assert.is_truthy(button.subtitle:GetText():find("Can't cast Arcane Brilliance now (no Arcane Powder?)",
                1, true), button.subtitle:GetText())
        end)

        it("the last ones without a reagent get single buffs too", function()
            boot({ items = {} })
            allWearBut(INTELLECT, { "raid7", "raid8" })
            assert.are.equal("Gus Reed: Arcane Intellect", armed())
            assert.is_truthy(button.subtitle:GetText():find("Can't cast Arcane Brilliance now", 1, true))
        end)

        it("an answer that can't be read gives single buffs, saying so", function()
            boot()
            wow.state.selfSecrets.usable = true
            assert.are.equal("Ann Vale: Arcane Intellect", armed())
            assert.is_truthy(button.subtitle:GetText():find("Can't tell whether you can cast Arcane Brilliance now",
                1, true), button.subtitle:GetText())
        end)

        it("short of mana, the group version is still offered, as the single buff would be", function()
            boot()
            wow.state.unusable["Arcane Brilliance"] = "power"
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
        end)

        it("the game says yes but the press fails for a missing reagent: nobody is held, the group version "
            .. "waits, and after a second refusal it stops for a few minutes", function()
            boot({ items = {} })
            wow.state.usableIgnoresReagents = true
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal("Missing reagent", wow.casts[#wow.casts].failed)
            wow.advance(2)
            -- A refusal about you: Ann isn't held back, and single buffs go out.
            assert.are.equal("Ann Vale: Arcane Intellect", armed())
            assert.is_truthy(button.subtitle:GetText():find("The game refused your last Arcane Brilliance", 1, true),
                button.subtitle:GetText())
            wow.advance(ns.GroupCasts.HELD_BACK_SECONDS)
            assert.are.equal("Ann Vale: Arcane Brilliance", armed(), "tried again after a moment")
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal("Missing reagent", wow.casts[#wow.casts].failed)
            wow.advance(ns.GroupCasts.HELD_BACK_SECONDS + 1)
            -- Twice in a row: single buffs for a few minutes, whoever presses.
            for _ = 1, 3 do
                local text = armed()
                assert.are.equal("Arcane Intellect", text and text:match(": (.+)$"))
                assert.is_truthy(button.subtitle:GetText():find("The game refused Arcane Brilliance twice", 1, true),
                    button.subtitle:GetText())
                wow.pressKey("MOUSEWHEELUP")
                assert.is_nil(wow.casts[#wow.casts].failed)
                wow.advance(30)
            end
            wow.advance(ns.GroupCasts.STOP_SECONDS)
            wow.state.items[ITEM.arcanePowder] = 5
            assert.is_truthy(armed():find("Arcane Brilliance$"), "tried again after the stop")
            wow.pressKey("MOUSEWHEELUP")
            assert.is_nil(wow.casts[#wow.casts].failed)
            assert.are.same({}, wow.errors)
        end)

        it("refusals for mana aren't counted: the group version stays, as the single buff would", function()
            boot()
            wow.state.unusable["Arcane Brilliance"] = "power"
            for _ = 1, 3 do
                assert.are.equal("Ann Vale: Arcane Brilliance", armed())
                wow.pressKey("MOUSEWHEELUP")
                assert.is_truthy(wow.casts[#wow.casts].failed:find("^Not enough mana"))
                wow.advance(ns.GroupCasts.HELD_BACK_SECONDS + 1)
            end
            wow.state.unusable["Arcane Brilliance"] = nil
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
            wow.pressKey("MOUSEWHEELUP")
            assert.is_nil(wow.casts[#wow.casts].failed)
        end)

        it("a refusal a while after the last is a first refusal again", function()
            boot({ items = {} })
            wow.state.usableIgnoresReagents = true
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal("Missing reagent", wow.casts[#wow.casts].failed)
            wow.advance(ns.GroupCasts.STOP_SECONDS + 1)
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal("Missing reagent", wow.casts[#wow.casts].failed)
            wow.advance(ns.GroupCasts.HELD_BACK_SECONDS + 1)
            assert.are.equal("Ann Vale: Arcane Brilliance", armed(), "not stopped")
        end)

        it("a refusal about its aim holds that member, and the group version goes to the next", function()
            boot()
            wow.state.castFailures["Ann-Vale"] = wow.LINE_OF_SIGHT_ERROR
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal(wow.LINE_OF_SIGHT_ERROR, wow.casts[#wow.casts].failed)
            wow.state.castFailures["Ann-Vale"] = nil
            wow.advance(2)
            assert.are.equal("Bo Fern: Arcane Brilliance", armed())
        end)

        it("one that lands starts the count again", function()
            boot({ items = { [ITEM.arcanePowder] = 1 } })
            wow.state.usableIgnoresReagents = true
            wow.state.items[ITEM.arcanePowder] = 0
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal("Missing reagent", wow.casts[#wow.casts].failed)
            wow.advance(ns.GroupCasts.HELD_BACK_SECONDS + 1)
            wow.state.items[ITEM.arcanePowder] = 1
            for i = 1, 8 do wow.state.units["raid" .. i].auras = nil end
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
            wow.pressKey("MOUSEWHEELUP")
            assert.is_nil(wow.casts[#wow.casts].failed)
            wow.advance(ns.GroupBuffs.JUST_GIVEN_SECONDS + 1)
            for i = 1, 8 do wow.state.units["raid" .. i].auras = nil end
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal("Missing reagent", wow.casts[#wow.casts].failed)
            wow.advance(ns.GroupCasts.HELD_BACK_SECONDS + 1)
            -- Once, not twice in a row: the group version again.
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
        end)
    end)

    describe("in a party, or solo, nothing changes (white)", function()
        it("in a party, two missing get single buffs, and the reason", function()
            boot({ party = true })
            wow.wearBuff("party1", INTELLECT, { source = "player" })
            wow.wearBuff("party2", INTELLECT, { source = "player" })
            wow.state.playerAuras = { { isHelpful = true, spellId = INTELLECT, sourceUnit = "player",
                auraInstanceID = 1 } }
            assert.are.equal("Cid Rock: Arcane Intellect", armed())
            assert.is_truthy(button.subtitle:GetText():find("Only 2 missing, Arcane Brilliance needs 3", 1, true))
        end)

        it("in a party, one the group version didn't reach is filled in one by one afterwards", function()
            boot({ party = true })
            wow.state.units.party4.outOfRange = true
            assert.are.equal("Ann Vale: Arcane Brilliance", armed())
            wow.pressKey("MOUSEWHEELUP")
            wow.advance(ns.GroupBuffs.JUST_GIVEN_SECONDS + 1)
            wow.state.units.party4.outOfRange = nil
            assert.are.equal("Dot Moss: Arcane Intellect", armed())
        end)

        it("solo, only your own single buff", function()
            boot({ solo = true, buffSelf = true, db = { buffBack = { soloOwnBuffs = true } } })
            assert.are.equal("me: Arcane Intellect", armed())
            local offer = ns.GroupBuffs.Next()
            assert.is_nil(offer.cast)
            assert.are.same({}, wow.errors)
        end)
    end)

    describe("saved settings from older versions (black)", function()
        it("load cleanly, the raid split's switch on or off, and change nothing for a mage's group version", function()
            for _, value in ipairs({ true, false }) do
                boot({ db = { buffBack = { raidSplit = value, groupVersions = true, groupEnough = 3 } } })
                assert.are.equal(value, ns.db.buffBack.raidSplit)
                assert.are.equal("Ann Vale: Arcane Brilliance", armed())
                assert.are.equal("Raid (8 missing)", button.title:GetText())
                assert.are.same({}, wow.errors)
            end
        end)
    end)

    describe("chaos (red)", function()
        -- The raid's members online who aren't wearing Intellect (the dead
        -- and those out of range or sight count too: #611), and how many of
        -- them are alive, in sight and in range: worked out from the
        -- simulated client's own state.
        -- Members a cast reached a moment ago (the sim's own records) but who
        -- don't wear it now (the storm took it off): the addon rightly
        -- waits for the game's word on them, so a step with one is not judged.
        local given = {}
        local function noteCasts(from)
            for i = from, #wow.casts do
                local c = wow.casts[i]
                if not c.failed then
                    given[c.target] = wow.now
                    for _, id in ipairs(c.covered or {}) do given[id] = wow.now end
                end
            end
        end
        local function missingCounts()
            local total, near, unsure = 0, 0, false
            for token, u in pairs(wow.state.units) do
                if token:find("^raid%d") and u ~= wow.state.units.player and not u.offline then
                    local wears = false
                    for _, id in ipairs(u.auras or {}) do wears = wears or id == INTELLECT or id == BRILLIANCE end
                    if not wears then
                        total = total + 1
                        if not u.outOfRange and not u.dead and not u.hidden then near = near + 1 end
                        if given[u.id] and wow.now - given[u.id] <= ns.GroupBuffs.JUST_GIVEN_SECONDS + 1 then
                            unsure = true
                        end
                    end
                end
            end
            return total, near, unsure
        end

        it("a storm across subgroups never flags you, offers the raid's group version only for enough in range "
            .. "or the last ones, and never fills in a member singly while it could go", function()
            local reach = { group = 0, lastOnes = 0, single = 0, noReagent = 0, judged = 0, steps = 0 }
            for _, seed in ipairs({ 1, 2, 3, 4, 5, 6, 7, 8 }) do
                random.seed(seed)
                boot()
                given = {}
                local count = random.random(6, 20)
                local names = {}
                for i = 1, count do names[i] = "M" .. string.char(96 + i) .. "-Vale" end
                wow.setGroup("raid", names)
                for i = 1, count do wow.state.units["raid" .. i].subgroup = random.random(1, 8) end
                wow.fire("GROUP_ROSTER_UPDATE")
                wow.advance(0)
                for step = 1, 60 do
                    local roll = random.random(1, 9)
                    local token = "raid" .. random.random(1, count)
                    local u = wow.state.units[token]
                    if roll == 1 then
                        u.outOfRange = not u.outOfRange or nil
                    elseif roll == 2 then
                        u.auras = {}
                    elseif roll == 3 then
                        u.subgroup = random.random(1, 8)
                        wow.fire("GROUP_ROSTER_UPDATE")
                    elseif roll == 4 then
                        ns.db.buffBack.groupEnough = random.random(1, 5)
                    elseif roll == 5 then
                        u.dead = not u.dead or nil
                    elseif roll == 6 then
                        wow.state.items[ITEM.arcanePowder] = random.random(0, 2)
                    elseif roll == 7 then
                        wow.state.reagentFree = random.random() < 0.5
                    end
                    wow.advance(random.random(0, 3))
                    -- Whether the game would let the group version go: the
                    -- perk, or a reagent (nothing else blocks it here: no
                    -- flags, no rules).
                    local canCast = wow.state.reagentFree or (wow.state.items[ITEM.arcanePowder] or 0) > 0
                    local enough = ns.GroupCasts.Enough()
                    local total, near, unsure = missingCounts()
                    local groupDue = canCast and near > 0 and (near >= enough or total < enough)
                    local text = armed()
                    reach.steps = reach.steps + 1
                    if unsure then text = nil end
                    local where = string.format("seed %d step %d: %d missing, %d in range, enough %d, %s",
                        seed, step, total, near, enough, tostring(text))
                    if unsure then -- luacheck: ignore 542
                    elseif text and text:find("Arcane Brilliance$") then
                        reach.group = reach.group + 1
                        if near < enough then reach.lastOnes = reach.lastOnes + 1 end
                        assert.is_true(groupDue, where)
                    elseif text and not text:find("^me: ") then
                        reach.single = reach.single + 1
                        if not canCast then reach.noReagent = reach.noReagent + 1 end
                        assert.is_false(groupDue, where)
                    else
                        assert.is_false(groupDue, where)
                    end
                    if not unsure then reach.judged = reach.judged + 1 end
                    text = armed()
                    if text and random.random(1, 2) == 1 then
                        local from = #wow.casts + 1
                        wow.pressKey("MOUSEWHEELUP")
                        noteCasts(from)
                        wow.advance(1)
                    end
                    assert.are.same({}, wow.flaggedBy, "seed " .. seed)
                    assert.is_true((wow.state.items[ITEM.arcanePowder] or 0) >= 0, "reagents never go below 0")
                end
                assert.are.same({}, wow.errors, "seed " .. seed)
            end
            assert.is_true(reach.judged * 3 > reach.steps * 2, "too few steps judged")
            assert.is_true(reach.group > 0, "the group version was never offered")
            assert.is_true(reach.lastOnes > 0, "the last ones never got it")
            assert.is_true(reach.single > 0, "no single buff was ever offered")
            assert.is_true(reach.noReagent > 0, "the group version was never out of reach for want of a reagent")
        end)
    end)
end)
