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

    describe("after a group buff, those it didn't reach wait for it (white)", function()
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

        it("back in range, they get no single buff while the group version could go: it waits for enough", function()
            castWithTwoAway()
            assert.is_nil(armed())
            local none, why, settled = ns.GroupBuffs.Next()
            assert.is_nil(none)
            assert.are.equal("Only 2 in range missing it, Arcane Brilliance waits for 3", why)
            assert.is_true(settled, "nothing to do until then")
            -- Nor in the clickable list, nor as missing for buff mode.
            local list = {}
            ns.GroupBuffs.Next(list)
            assert.are.same({}, list)
            assert.are.same({}, wow.errors)
        end)

        it("once enough in range are missing it, the group version is offered again", function()
            castWithTwoAway()
            wow.state.units.raid3.auras = {}
            assert.are.equal("Cid Rock: Arcane Brilliance", armed())
            assert.are.equal("Raid (3 missing)", button.title:GetText())
        end)

        it("members out of range don't count towards enough, and aren't covered", function()
            castWithTwoAway()
            wow.state.units.raid3.auras = {}
            wow.state.units.raid8.outOfRange = true
            assert.is_nil(armed(), "two in range: it waits")
            assert.is_nil((ns.GroupBuffs.Next()))
            wow.state.units.raid2.auras = {}
            assert.are.equal("Bo Fern: Arcane Brilliance", armed())
            assert.are.equal("Raid (3 missing)", button.title:GetText())
        end)

        it("a member the group version can't reach, though close by, doesn't count towards enough", function()
            -- Close by for the game's group range (UnitInRange), but out of
            -- the spell's own: buff mode still lists them, the cast wouldn't
            -- reach them.
            castWithTwoAway()
            wow.state.units.raid3.auras = {}
            wow.state.units.raid8.outOfSpellRange = true
            assert.is_nil(armed(), "Cid and Gus in reach: it waits")
            assert.is_nil((ns.GroupBuffs.Next()))
            wow.state.units.raid8.outOfSpellRange = nil
            assert.are.equal("Cid Rock: Arcane Brilliance", armed())
            assert.are.equal("Raid (3 missing)", button.title:GetText())
        end)

        it("you always count towards enough, whatever the game says of the spell's reach to you", function()
            castWithTwoAway({ buffSelf = true })
            wow.wearBuff("raid8", INTELLECT, { source = "player" })
            wow.state.units.raid3.auras = {}
            wow.state.playerAuras = {}
            wow.state.units.player.outOfSpellRange = true
            -- You, Cid and Gus: three.
            assert.are.equal("Cid Rock: Arcane Brilliance", armed())
            assert.are.equal("Raid (3 missing)", button.title:GetText())
        end)

        it("your own buff is still offered while it waits", function()
            castWithTwoAway({ buffSelf = true })
            -- You and Gus are missing it: two, fewer than 3.
            wow.wearBuff("raid8", INTELLECT, { source = "player" })
            wow.state.playerAuras = {}
            assert.are.equal("me: Arcane Intellect", armed())
            -- With nothing about the wait on it: that's about the others.
            local offer = ns.GroupBuffs.Next()
            assert.is_nil(offer.note)
            assert.is_nil(offer.hint)
            wow.pressKey("MOUSEWHEELUP")
            wow.advance(2)
            assert.is_nil(armed(), "then Gus waits")
        end)

        it("with no reagent, single buffs work as before", function()
            castWithTwoAway()
            wow.state.items[ITEM.arcanePowder] = 0
            assert.are.equal("Gus Reed: Arcane Intellect", armed())
            assert.is_truthy(button.subtitle:GetText():find("Only 2 missing, Arcane Brilliance needs 3", 1, true))
        end)

        it("with the group version off, single buffs work as before", function()
            castWithTwoAway()
            ns.db.buffBack.groupVersions = false
            assert.are.equal("Gus Reed: Arcane Intellect", armed())
        end)

        it("with a reagent count that can't be read, single buffs work as before", function()
            castWithTwoAway()
            wow.state.itemsSecret = true
            assert.are.equal("Gus Reed: Arcane Intellect", armed())
        end)

        it("with a check failing (a flag), single buffs work as before", function()
            castWithTwoAway()
            wow.state.units.raid5.pvp = true
            assert.are.equal("Gus Reed: Arcane Intellect", armed())
        end)

        it("with the raid's group version skipped by right-click, single buffs work as before", function()
            castWithTwoAway()
            wow.state.units.raid3.auras = {}
            assert.are.equal("Cid Rock: Arcane Brilliance", armed())
            wow.press(button, "RightButton")
            assert.are.equal("Cid Rock: Arcane Intellect", armed())
            assert.is_truthy(button.subtitle:GetText():find("You skipped Raid", 1, true))
        end)

        it("without the group version learned, single buffs work as before", function()
            boot({ known = { INTELLECT } })
            allWearBut(INTELLECT, { "raid7", "raid8" })
            assert.are.equal("Gus Reed: Arcane Intellect", armed())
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
        -- The raid's members in range, alive and online and not wearing
        -- Intellect: worked out from the simulated client's own state.
        local function inRangeMissing()
            local n = 0
            for token, u in pairs(wow.state.units) do
                if token:find("^raid%d") and u ~= wow.state.units.player and not u.outOfRange and not u.dead
                    and not u.offline and not u.hidden then
                    local wears = false
                    for _, id in ipairs(u.auras or {}) do wears = wears or id == INTELLECT or id == BRILLIANCE end
                    if not wears then n = n + 1 end
                end
            end
            return n
        end

        it("a storm across subgroups never flags you, never casts the raid's group version for fewer than "
            .. "enough in range, and never fills in a member singly while it could go", function()
            local reach = { group = 0, held = 0, single = 0 }
            for _, seed in ipairs({ 1, 2, 3, 4, 5, 6, 7, 8 }) do
                random.seed(seed)
                boot()
                local count = random.random(6, 20)
                local names = {}
                for i = 1, count do names[i] = "M" .. string.char(96 + i) .. "-Vale" end
                wow.setGroup("raid", names)
                for i = 1, count do wow.state.units["raid" .. i].subgroup = random.random(1, 8) end
                wow.fire("GROUP_ROSTER_UPDATE")
                wow.advance(0)
                for step = 1, 60 do
                    local roll = random.random(1, 8)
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
                    end
                    wow.advance(random.random(0, 3))
                    -- Reagent to spare, so nothing blocks the group version.
                    wow.state.items[ITEM.arcanePowder] = 5
                    local enough = ns.GroupCasts.Enough()
                    local missing = inRangeMissing()
                    local text = armed()
                    if text and text:find("Arcane Brilliance$") then
                        reach.group = reach.group + 1
                        assert.is_true(missing >= enough, string.format("seed %d step %d: %d in range missing, "
                            .. "enough %d", seed, step, missing, enough))
                    elseif text and not text:find("^me: ") then
                        -- Nothing blocks the group version here (no flags,
                        -- no rules, reagent to spare): no single buff for
                        -- another raid member, ever.
                        reach.single = reach.single + 1
                        error(string.format("seed %d step %d: a single buff while the group version could go: %s",
                            seed, step, text))
                    elseif not text and missing > 0 then
                        reach.held = reach.held + 1
                    end
                    if text and random.random(1, 2) == 1 then
                        wow.pressKey("MOUSEWHEELUP")
                        wow.advance(1)
                    end
                    assert.are.same({}, wow.flaggedBy, "seed " .. seed)
                end
                assert.are.same({}, wow.errors, "seed " .. seed)
            end
            assert.is_true(reach.group > 0, "the group version was never offered")
            assert.is_true(reach.held > 0, "the hold never happened")
        end)
    end)
end)
