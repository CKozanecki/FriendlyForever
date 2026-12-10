-- Spec: #599, #602
-- Resurrect with buff button (the owner's decisions of 2026-12-09): off by
-- default; on, buff mode offers your out-of-combat resurrection spell to a
-- dead party or raid member in range (released ones too), before any buff,
-- when you have the mana for its own cost. Cast only by the secure button
-- on your press, never in combat, never a battle resurrection.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local FORT = 10938
local REZ = { PRIEST = 20770, PALADIN = 20773, SHAMAN = 20777, DRUID = 1237951 }
local NAME = { PRIEST = "Resurrection", PALADIN = "Redemption", SHAMAN = "Ancestral Spirit", DRUID = "Revive" }
local REBIRTH = 20748

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

describe("Resurrect with buff button (#599)", function()
    local ns, button

    -- A priest who knows Resurrection (rank 5) and Fortitude, with 5000
    -- mana, the setting on (opts.off: as a new install leaves it), in buff
    -- mode unless opts.buffMode is false. opts.class, opts.known, opts.mana.
    local function boot(opts)
        opts = opts or {}
        local class = opts.class or "PRIEST"
        local db = { buffBack = { resurrect = not opts.off or nil } }
        if opts.off then db = nil end
        ns = wow.boot({ db = db, autoBuffMode = opts.autoBuffMode, before = function(state)
            state.class = class
            state.knownSpells = opts.known or { [REZ[class]] = true, [FORT] = true }
            state.mana = opts.mana or 5000
        end })
        button = ns.BuffButton.Frame()
        if opts.buffMode ~= false then slash("buffmode on") end
    end

    local function macro() return button:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText) end
    local function refresh() ns.BuffButton.Refresh() end
    local function group(kind, names)
        wow.setGroup(kind, names)
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.advance(0)
    end
    local function rezMacro(unit, spell) return "/cast [@" .. unit .. ",help,nocombat] " .. (spell or "Resurrection") end
    local function press()
        local before = #wow.casts
        wow.pressKey("MOUSEWHEELUP")
        return wow.casts[before + 1]
    end

    describe("offered and cast (white)", function()
        it("a priest out of combat with enough mana: a dead party member in range is offered Resurrection before "
            .. "any buff, and pressing casts it", function()
            boot()
            group("party", { "Ann-Vale", "Bob-Reed" })
            wow.state.units.party2.dead = true
            refresh()
            assert.are.equal(rezMacro("party2"), macro(), "before Ann's Fortitude")
            assert.are.equal("Resurrect Bob", button.title:GetText())
            assert.are.equal("Resurrection on Bob Reed", button.subtitle:GetText())
            local cast = press()
            assert.is_truthy(cast)
            assert.are.equal("Bob-Reed", cast.target)
            assert.are.equal(REZ.PRIEST, cast.id)
            assert.is_true(cast.resurrect)
            assert.is_nil(cast.inCombat)
            assert.is_nil(cast.failed)
            -- While it's cast (10 seconds) the button holds every offer: the
            -- game would refuse any press then.
            refresh()
            assert.is_nil(macro(), "nothing armed while you cast it")
            assert.are.equal("casting Resurrection", button.subtitle:GetText())
            local casts = #wow.casts
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal(casts, #wow.casts, "a scroll meanwhile casts nothing")
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            assert.are.equal(1, #wow.landed)
            assert.are.equal("Cast Resurrection on Bob Reed: they can accept it now.", wow.lastResult(ns))
            -- Waiting for them to accept: still not offered; the buffs come next.
            refresh()
            assert.is_truthy(macro():find("/targetexact Ann Vale", 1, true), "then Ann's buff")
            wow.acceptResurrect("party2")
            refresh()
            assert.is_falsy(macro():find("Resurrection", 1, true))
        end)

        it("comes before a favour owed to a stranger too", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.addUnit("nameplate1", { name = "Cid", surname = "Rock", class = "WARRIOR", id = "Cid-Rock" })
            wow.gainBuff({ sourceUnit = "nameplate1", name = "Power Word: Fortitude", spellId = FORT })
            wow.state.units.party1.dead = true
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            refresh()
            assert.is_truthy(macro():find("/targetexact Cid Rock", 1, true), "then the favour")
        end)

        it("offers a released ghost whose corpse is in range, and casts on their slot", function()
            boot()
            group("party", { "Ann-Vale" })
            wow.killUnit("party1", { ghost = true })
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
            assert.are.equal("Resurrection on Ann Vale (released)", button.subtitle:GetText())
            local cast = press()
            assert.are.equal("Ann-Vale", cast.target)
            assert.is_true(cast.targetGhost)
            assert.is_nil(cast.failed)
        end)

        it("several dead: the group's order, each in turn", function()
            boot()
            group("party", { "Ann-Vale", "Bob-Reed", "Cid-Rock" })
            wow.state.units.party3.dead = true
            wow.state.units.party1.dead = true
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            refresh()
            assert.are.equal(rezMacro("party3"), macro())
        end)

        it("a click casts it too, and your target stays as it is", function()
            boot()
            group("party", { "Ann-Vale", "Bob-Reed" })
            wow.state.units.target = wow.state.units.party1
            wow.state.units.party2.dead = true
            refresh()
            local before = #wow.casts
            wow.press(button, "LeftButton")
            assert.are.equal("Bob-Reed", wow.casts[before + 1].target)
            assert.are.equal(wow.state.units.party1, wow.state.units.target)
        end)
    end)

    describe("each class, and raids (black)", function()
        for _, class in ipairs({ "PALADIN", "SHAMAN", "DRUID" }) do
            it(class:lower() .. ": " .. NAME[class] .. " the same way", function()
                boot({ class = class, known = { [REZ[class]] = true } })
                group("party", { "Ann-Vale" })
                wow.state.units.party1.dead = true
                refresh()
                assert.are.equal(rezMacro("party1", NAME[class]), macro())
                local cast = press()
                assert.are.equal(REZ[class], cast.id)
                assert.is_nil(cast.failed)
            end)
        end

        -- A lower rank only (#599: "all ranks"): offered and cast by name,
        -- the game casting the rank you know, whose cost decides.
        local LOW = { PRIEST = { 2010, 2006 }, PALADIN = { 10322, 7328 }, SHAMAN = { 20609, 2008 },
            DRUID = { 1237948, 437138 } }
        for _, class in ipairs({ "PRIEST", "PALADIN", "SHAMAN", "DRUID" }) do
            it(class:lower() .. ": knowing only lower ranks, the highest of them is offered, with its own cost", function()
                local high, low = LOW[class][1], LOW[class][2]
                local cost = wow.RESURRECT[high].cost
                boot({ class = class, known = { [high] = true, [low] = true }, mana = cost })
                group("party", { "Ann-Vale" })
                wow.state.units.party1.dead = true
                refresh()
                assert.are.equal(rezMacro("party1", NAME[class]), macro(), "the rank 5 cost isn't asked")
                local cast = press()
                assert.are.equal(high, cast.id)
                assert.is_nil(cast.failed)
                -- They decline it; after the window, one short of that rank's cost.
                wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
                wow.declineResurrect("party1")
                wow.advance(ns.Resurrect.ACCEPT_SECONDS)
                wow.state.mana = cost - 1
                refresh()
                assert.is_nil(ns.Resurrect.Next(), "one short of that rank's cost")
                wow.state.mana = cost
                assert.is_truthy(ns.Resurrect.Next(), "exactly that rank's cost")
            end)
        end

        it("raid members the same, never your own raid slot", function()
            boot()
            group("raid", { "Ann-Vale", "Bob-Reed" })
            wow.state.units.player.dead = false
            wow.state.units.raid2.dead = true
            refresh()
            assert.are.equal(rezMacro("raid2"), macro())
            assert.are.equal("Bob-Reed", press().target)
        end)

        it("a slot the game won't say isn't you is passed over", function()
            boot()
            group("raid", { "Ann-Vale", "Bob-Reed" })
            wow.state.units.raid2.dead = true
            local was = _G.UnitIsUnit
            _G.UnitIsUnit = function(a, b) if a == "raid2" then return wow.secret(false) end return was(a, b) end
            assert.is_nil(ns.Resurrect.Next())
            _G.UnitIsUnit = was
            assert.is_truthy(ns.Resurrect.Next())
        end)
    end)

    describe("not offered (black)", function()
        local function deadAnn(opts)
            boot(opts)
            group("party", { "Ann-Vale", "Bob-Reed" })
            wow.state.units.party1.dead = true
            refresh()
        end
        local function notOffered(what)
            refresh()
            local text = macro()
            assert.is_falsy(text and text:find("help,nocombat", 1, true), what)
            assert.is_nil(ns.Resurrect.Next(), what)
        end

        it("with the setting off (the default): no offer, and the buff is offered as before", function()
            deadAnn({ off = true })
            assert.is_false(ns.db.buffBack.resurrect, "off by default")
            notOffered("off")
            assert.is_truthy(macro():find("/targetexact Bob Reed", 1, true))
        end)

        it("in combat: nothing armed in the fight; after it, offered", function()
            deadAnn()
            assert.are.equal(rezMacro("party1"), macro())
            wow.enterCombat()
            assert.is_nil(macro(), "the button empties as the fight starts")
            assert.is_nil(ns.Resurrect.Next())
            wow.leaveCombat()
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
        end)

        it("in combat by the game's word alone, or when it won't say", function()
            deadAnn()
            local lockdown = _G.InCombatLockdown
            _G.InCombatLockdown = function() return true end
            assert.is_nil(ns.Resurrect.Next(), "the lockdown alone")
            _G.InCombatLockdown = lockdown
            wow.state.units.player.inCombat = true
            local was = _G.UnitAffectingCombat
            _G.UnitAffectingCombat = function(unit) if unit == "player" then return true end return was(unit) end
            notOffered("UnitAffectingCombat true")
            _G.UnitAffectingCombat = function(unit) if unit == "player" then return wow.secret(false) end return was(unit) end
            notOffered("UnitAffectingCombat a secret")
            _G.UnitAffectingCombat = was
        end)

        it("without the mana for its own cost (no buffer: exactly the cost is enough)", function()
            local cost = wow.RESURRECT[REZ.PRIEST].cost
            deadAnn({ mana = cost - 1 })
            notOffered("one short")
            assert.is_truthy(button.subtitle:GetText() ~= nil)
            wow.state.mana = cost
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "exactly the cost")
        end)

        it("when your mana or the spell's cost can't be read", function()
            deadAnn()
            wow.state.selfSecrets.mana = true
            notOffered("mana a secret")
            wow.state.selfSecrets.mana = nil
            wow.state.selfSecrets.cost = true
            notOffered("cost a secret")
            wow.state.selfSecrets.cost = nil
            wow.state.costError = true
            notOffered("cost errors")
            wow.state.costError = nil
            wow.state.costs = { [REZ.PRIEST] = {} }
            notOffered("no cost entry")
            wow.state.costs = { [REZ.PRIEST] = { { type = 3, name = "ENERGY", cost = 10 } } }
            notOffered("a cost that isn't mana")
            wow.state.costs = nil
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
        end)

        it("out of range, or when the game won't say", function()
            deadAnn()
            wow.state.units.party1.outOfSpellRange = true
            notOffered("out of range")
            wow.state.units.party1.outOfSpellRange = nil
            wow.state.units.party1.spellRangeUnknown = true
            notOffered("range unknown")
        end)

        it("while riding: no button; offered once you dismount", function()
            deadAnn()
            wow.mount()
            refresh()
            assert.is_nil(macro())
            assert.is_false(button:IsShown())
            wow.dismount()
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
        end)

        it("with no resurrection spell, or only a battle resurrection (a druid's Rebirth)", function()
            deadAnn({ known = { [FORT] = true } })
            notOffered("none known")
            assert.is_nil(ns.Resurrect.Spell(), "a spell the client has but you don't know")
            deadAnn({ class = "DRUID", known = { [REBIRTH] = true } })
            notOffered("Rebirth only")
        end)

        it("a spell the client names otherwise is never offered", function()
            deadAnn()
            local was = wow.SPELL_NAMES[REZ.PRIEST]
            wow.SPELL_NAMES[REZ.PRIEST] = "Mind Control"
            notOffered("renamed")
            assert.is_nil(ns.Resurrect.Spell(), "known, but the client names it otherwise")
            wow.SPELL_NAMES[REZ.PRIEST] = was
        end)

        it("on someone with a resurrection already on its way, or when that can't be read", function()
            deadAnn()
            wow.state.units.party1.incomingRez = true
            notOffered("pending")
            wow.state.units.party1.incomingRez = nil
            wow.state.units.party1.secrets = { incomingRez = true }
            notOffered("a secret")
            wow.state.units.party1.secrets = nil
            wow.state.noIncomingRezApi = true
            notOffered("no such API")
        end)

        it("on the living, a hunter feigning death, someone offline, or a name that can't be read", function()
            deadAnn()
            local was = _G.UnitIsDeadOrGhost
            _G.UnitIsDeadOrGhost = function(unit) if unit == "party1" then return wow.secret(true) end return was(unit) end
            notOffered("whether they're dead can't be read")
            _G.UnitIsDeadOrGhost = was
            wow.state.units.party1.dead = false
            notOffered("alive")
            wow.state.units.party1.feigning = true
            notOffered("feigning")
            wow.state.feignError = true
            wow.state.units.party1.feigning = nil
            wow.state.units.party1.dead = true
            notOffered("feigning can't be read")
            wow.state.feignError = nil
            wow.state.units.party1.offline = true
            notOffered("offline")
            wow.state.units.party1.offline = nil
            wow.state.units.party1.nameLoading = true
            notOffered("name loading")
        end)

        it("while you're dead, casting, or flagged rules forbid it", function()
            deadAnn()
            wow.state.units.player.dead = true
            notOffered("you're dead")
            wow.state.units.player.dead = false
            local was = _G.UnitIsDeadOrGhost
            _G.UnitIsDeadOrGhost = function(unit) if unit == "player" then return wow.secret(false) end return was(unit) end
            notOffered("whether you're dead can't be read")
            _G.UnitIsDeadOrGhost = was
            wow.state.casting = { name = "Heal", id = 6064, guid = "x" }
            notOffered("casting")
            wow.state.casting = nil
            wow.state.castingInfoError = true
            notOffered("casting can't be read")
            wow.state.castingInfoError = nil
            wow.state.units.party1.pvp = true
            notOffered("flagged for PvP, you aren't")
            wow.state.units.party1.pvp = nil
            wow.state.units.party1.secrets = { pvp = true }
            notOffered("their PvP flag can't be read")
            wow.state.units.party1.secrets = { offline = true }
            notOffered("whether they're online can't be read")
            wow.state.units.party1.secrets = nil
            wow.state.casting = { name = "Heal", id = 6064, guid = "x" }
            wow.state.selfSecrets.casting = true
            notOffered("what you're casting can't be read")
            wow.state.casting, wow.state.selfSecrets.casting = nil, nil
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "offered again once all can be read")
        end)

        it("right-click leaves them for a while; a refusal about them holds them a moment", function()
            deadAnn()
            wow.press(button, "RightButton")
            assert.are.equal("Not resurrecting Ann Vale for 5 minutes.", button.result:GetText())
            notOffered("skipped")
            wow.advance(ns.Resurrect.SKIP_SECONDS + 1)
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
            wow.state.castFailures["Ann-Vale"] = wow.OUT_OF_RANGE_ERROR
            press()
            assert.are.equal("Couldn't resurrect Ann Vale: Out of range.", wow.lastResult(ns))
            notOffered("held back")
        end)

        it("once yours lands, not again while they may accept it, even when the game shows nothing on its way",
            function()
            deadAnn()
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            wow.declineResurrect("party1") -- the game's answer gone: still dead
            notOffered("yours reached them")
            -- A moment the game won't say whether they're dead isn't them alive again.
            local was = _G.UnitIsDeadOrGhost
            _G.UnitIsDeadOrGhost = function(unit) if unit == "party1" then return wow.secret(false) end return was(unit) end
            refresh()
            _G.UnitIsDeadOrGhost = was
            notOffered("still the same death")
            wow.advance(ns.Resurrect.ACCEPT_SECONDS - 2)
            notOffered("still inside the window")
            wow.advance(2)
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "offered again once the window is over")
        end)

        it("a second death after they accepted, or after a refusal, is offered at once (white)", function()
            deadAnn()
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            wow.acceptResurrect("party1")
            refresh()
            wow.advance(5)
            wow.killUnit("party1")
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "a new death, inside the minute")
            -- A refusal about them, then someone else brings them back, then they die again.
            wow.state.castFailures["Ann-Vale"] = wow.OUT_OF_RANGE_ERROR
            press()
            wow.state.castFailures["Ann-Vale"] = nil
            notOffered("held back")
            wow.acceptResurrect("party1")
            refresh()
            wow.killUnit("party1")
            refresh()
            assert.are.equal(rezMacro("party1"), macro(), "a new death, inside the hold")
        end)

        it("seen alive by the button's own look, with no UNIT_HEALTH from the game, the old notes go too", function()
            deadAnn()
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            local u = wow.state.units.party1
            u.dead, u.ghost, u.incomingRez = false, nil, nil -- no event
            refresh()
            u.dead = true -- no event
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
        end)

        it("its macro takes only a group slot and a safe spell name", function()
            boot()
            local M = ns.Resurrect.Macro
            assert.are.equal("/cast [@raid40,help,nocombat] Revive", M("raid40", "Revive"))
            for _, bad in ipairs({ "player", "target", "party5", "party0", "raid41", "raid0", "raid1;x", "party1 " }) do
                assert.is_nil(M(bad, "Resurrection"), bad)
            end
            assert.is_nil(M("party1", "Resurrection\n/run x()"))
            assert.is_nil(M("party1", "Res;urrection"))
        end)
    end)

    describe("buff mode's triggers", function()
        -- Only the death trigger on; nothing missing. opts.fort: you know
        -- Fortitude too, so a dead member also waits for your buff.
        local function auto(opts)
            boot({ off = opts.off, autoBuffMode = true, buffMode = false,
                known = { [REZ.PRIEST] = true, [FORT] = opts.fort or nil } })
            for _, field in ipairs({ "autoOnJoin", "autoOnBuffed", "autoOnMissing", "autoOnCampfire" }) do
                ns.db.buffBack[field] = false
            end
            group("party", { "Ann-Vale" })
            refresh()
        end

        it("(white) on: a death out of combat, before any pull, turns buff mode on and it offers the "
            .. "resurrection; it stays on until they're up", function()
            auto({})
            assert.is_false(ns.BuffMode.IsOn())
            wow.killUnit("party1")
            assert.is_true(ns.BuffMode.IsAuto())
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
            for _ = 1, 3 do wow.advance(ns.BuffButton.RECHECK_SECONDS) end
            assert.is_true(ns.BuffMode.IsOn(), "a resurrection still waits")
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            wow.acceptResurrect("party1")
            refresh()
            assert.is_false(ns.BuffMode.IsOn(), "done")
        end)

        it("(white) on: a member still dead as a fight ends turns it on", function()
            auto({})
            wow.state.units.party1.dead = true -- dead from before, not a new death
            wow.enterCombat()
            wow.leaveCombat()
            assert.is_true(ns.BuffMode.IsAuto())
        end)

        it("(white) on: they accept, buff mode ends, and a second death inside the minute turns it on again "
            .. "and is offered", function()
            auto({})
            wow.killUnit("party1")
            assert.is_true(ns.BuffMode.IsAuto())
            refresh()
            press()
            wow.advance(wow.RESURRECT_CAST_SECONDS + 1)
            refresh()
            assert.is_false(ns.BuffMode.IsOn(), "yours landed: done")
            wow.advance(2)
            wow.acceptResurrect("party1")
            wow.advance(1)
            wow.enterCombat()
            wow.killUnit("party1")
            wow.leaveCombat()
            assert.is_true(ns.BuffMode.IsAuto(), "the second death turned it on")
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
        end)

        it("(black) on, but mounted or on a flight path: a death turns nothing on (#597)", function()
            auto({})
            wow.mount()
            wow.killUnit("party1")
            assert.is_false(ns.BuffMode.IsOn(), "mounted")
            wow.dismount()
            wow.state.units.party1.dead = false
            wow.fire("UNIT_HEALTH", "party1")
            wow.flightPath(true)
            wow.killUnit("party1")
            assert.is_false(ns.BuffMode.IsOn(), "on a flight path")
            wow.flightPath(false)
        end)

        it("(black) off: the same death before any pull turns nothing on, a buff waiting for them or not", function()
            auto({ off = true, fort = true })
            wow.killUnit("party1")
            assert.is_false(ns.BuffMode.IsOn(), "with a buff waiting for them too")
            auto({ off = true })
            wow.killUnit("party1")
            assert.is_false(ns.BuffMode.IsOn())
            wow.state.units.party1.dead = true
            wow.enterCombat()
            wow.leaveCombat()
            assert.is_false(ns.BuffMode.IsOn())
        end)
    end)

    -- #602: buff mode's regular look (every WATCH_SECONDS out of combat)
    -- turns it on when a dead member first becomes one your resurrection
    -- can reach. Once per death; not again after you turn it off yourself.
    describe("a dead member reachable later (#602)", function()
        local function look() wow.advance(ns.BuffModeAuto.WATCH_SECONDS) end
        -- The death trigger alone on, Ann in the party, nothing missing.
        local function auto(opts)
            opts = opts or {}
            boot({ off = opts.off, autoBuffMode = true, buffMode = false,
                known = { [REZ.PRIEST] = true, [FORT] = opts.fort or nil } })
            for _, field in ipairs({ "autoOnJoin", "autoOnBuffed", "autoOnMissing", "autoOnCampfire" }) do
                ns.db.buffBack[field] = false
            end
            group("party", { "Ann-Vale" })
            refresh()
        end
        -- Ann dies where your resurrection can't reach her: nothing turns on.
        local function deadOutOfRange(opts)
            wow.state.units.party1.outOfSpellRange = true
            wow.killUnit("party1", opts)
            look()
            assert.is_false(ns.BuffMode.IsOn(), "out of range: nothing to do yet")
        end

        -- The test's own looks counted unit's old death, and the trigger works
        -- on. First, still dead, out of range and back with a look each: a
        -- missing baseline would show here, as the out-of-range look would
        -- take an empty one and the next would turn buff mode on. Then alive,
        -- a new death out of range, then in range, turns it on.
        local function laterDeathCounts(unit)
            unit = unit or "party1"
            wow.state.units[unit].outOfSpellRange = true
            look()
            wow.state.units[unit].outOfSpellRange = nil
            look()
            assert.is_false(ns.BuffMode.IsOn(), "the old death was counted: back in range, it doesn't turn it on")
            wow.state.units[unit].outOfSpellRange = true
            wow.acceptResurrect(unit)
            wow.killUnit(unit)
            look()
            assert.is_false(ns.BuffMode.IsOn(), "the new death, out of range")
            wow.state.units[unit].outOfSpellRange = nil
            look()
            assert.is_true(ns.BuffMode.IsAuto(), "a later look noted: the new death counts")
        end

        it("(white) walking into range of a dead member's corpse turns buff mode on and offers them", function()
            auto()
            deadOutOfRange()
            wow.state.units.party1.outOfSpellRange = nil
            look()
            assert.is_true(ns.BuffMode.IsAuto())
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
            assert.are.equal("Resurrect Ann", button.title:GetText())
        end)

        it("(white) a raid member: walking into range turns buff mode on, your own raid slot read as yours", function()
            auto()
            group("raid", { "Ann-Vale", "Bob-Reed" })
            assert.are.equal("Ann-Vale", ns.Util.UnitFullName("raid1"))
            assert.is_true(UnitIsUnit("raid3", "player"), "your own raid slot")
            wow.reloadInPlace(false, { keepTimers = true })
            look()
            ns.db.buffBack.autoOnDeath = false -- only the look, not the death trigger
            wow.state.units.raid1.outOfSpellRange = true
            wow.killUnit("raid1")
            ns.db.buffBack.autoOnDeath = true
            look()
            assert.is_false(ns.BuffMode.IsOn(), "out of range")
            wow.state.units.raid1.outOfSpellRange = nil
            look()
            assert.is_true(ns.BuffMode.IsAuto(), "Ann reachable now")
            refresh()
            assert.are.equal(rezMacro("raid1"), macro())
        end)

        it("(black) a raid member dead and reachable since before a /reload doesn't turn it on", function()
            auto()
            group("raid", { "Ann-Vale", "Bob-Reed" })
            ns.db.buffBack.autoOnDeath = false
            wow.killUnit("raid1")
            ns.db.buffBack.autoOnDeath = true
            wow.reloadInPlace(false, { keepTimers = true })
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn())
            laterDeathCounts("raid1")
        end)

        it("(white) a released ghost who runs back into range: the same", function()
            auto()
            deadOutOfRange({ ghost = true })
            wow.state.units.party1.outOfSpellRange = nil
            look()
            assert.is_true(ns.BuffMode.IsAuto())
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
        end)

        it("(white) mana regenerating past the cost does the same", function()
            auto()
            local cost = wow.RESURRECT[REZ.PRIEST].cost
            wow.state.mana = 0
            wow.killUnit("party1")
            look()
            assert.is_false(ns.BuffMode.IsOn(), "not enough mana")
            wow.state.mana = cost - 1
            look()
            assert.is_false(ns.BuffMode.IsOn(), "one short")
            wow.state.mana = 5000
            look()
            assert.is_true(ns.BuffMode.IsAuto())
            refresh()
            assert.are.equal(rezMacro("party1"), macro())
        end)

        it("(black) turned off by you: it stays off for that death, until they're alive and die again", function()
            auto()
            deadOutOfRange()
            wow.state.units.party1.outOfSpellRange = nil
            look()
            assert.is_true(ns.BuffMode.IsAuto())
            slash("buffmode off")
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn(), "still reachable, still off")
            wow.state.units.party1.outOfSpellRange = true
            look()
            wow.state.units.party1.outOfSpellRange = nil
            look()
            assert.is_false(ns.BuffMode.IsOn(), "out of range and back: the same death")
            -- Alive (UNIT_HEALTH says so), then dead again before any look:
            -- a new death counts.
            wow.acceptResurrect("party1")
            deadOutOfRange()
            wow.state.units.party1.outOfSpellRange = nil
            look()
            assert.is_true(ns.BuffMode.IsAuto(), "the second death counts")
        end)

        it("(black) alive again with no UNIT_HEALTH: a look that sees them alive forgets the death", function()
            auto()
            deadOutOfRange()
            wow.state.units.party1.outOfSpellRange = nil
            look()
            slash("buffmode off")
            wow.state.units.party1.dead = false -- the game sends no event
            look()
            wow.state.units.party1.outOfSpellRange = true
            wow.killUnit("party1")
            look()
            wow.state.units.party1.outOfSpellRange = nil
            look()
            assert.is_true(ns.BuffMode.IsAuto(), "the second death counts")
        end)

        it("(black) turned off by you before they could be reached: it stays off for that death", function()
            auto()
            deadOutOfRange()
            slash("buffmode on")
            slash("buffmode off")
            wow.state.units.party1.outOfSpellRange = nil
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn())
        end)

        it("(black) turned off by you: a death the game never announced counts as seen too", function()
            auto()
            wow.state.units.party1.outOfSpellRange = true
            wow.state.units.party1.dead = true -- no UNIT_HEALTH
            slash("buffmode on")
            slash("buffmode off")
            wow.state.units.party1.outOfSpellRange = nil
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn())
        end)

        -- The game function api answers secrets for unit while fn runs.
        local function unreadable(api, unit, fn)
            local real = _G[api]
            _G[api] = function(u, ...)
                if u ~= unit then return real(u, ...) end
                local a, b = real(u, ...)
                return wow.secret(a), b ~= nil and wow.secret(b) or nil
            end
            local ok, err = pcall(fn)
            _G[api] = real
            assert(ok, err)
        end
        local function deathUnreadable(unit, fn) unreadable("UnitIsDeadOrGhost", unit, fn) end

        it("(black) turned off by you while their death can't be read, and never announced: it counts", function()
            auto()
            wow.state.units.party1.outOfSpellRange = true
            wow.state.units.party1.dead = true -- no UNIT_HEALTH
            slash("buffmode on")
            deathUnreadable("party1", function() slash("buffmode off") end)
            wow.state.units.party1.outOfSpellRange = nil
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn())
        end)

        it("(black) a look that can't read whether they're dead doesn't forget the death", function()
            auto()
            deadOutOfRange()
            wow.state.units.party1.outOfSpellRange = nil
            look()
            slash("buffmode off")
            deathUnreadable("party1", look)
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn())
        end)

        it("(black) turned off by you while the group's slots can't be told: the dead last seen count", function()
            auto()
            deadOutOfRange()
            slash("buffmode on")
            wow.state.inRaidUnreadable = true
            slash("buffmode off")
            wow.state.inRaidUnreadable = nil
            wow.state.units.party1.outOfSpellRange = nil
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn())
        end)

        it("(black) a timeout ends it: the same death doesn't turn it on again", function()
            auto()
            ns.db.buffBack.autoOffMinutes = 1
            deadOutOfRange()
            wow.state.units.party1.outOfSpellRange = nil
            look()
            assert.is_true(ns.BuffMode.IsAuto())
            wow.advance(61)
            assert.is_false(ns.BuffMode.IsOn(), "the timeout")
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn(), "counted once")
        end)

        it("(black) setting off: nothing changes", function()
            auto({ off = true })
            deadOutOfRange()
            wow.state.units.party1.outOfSpellRange = nil
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn(), "in range")
            wow.state.mana = 0
            look()
            wow.state.mana = 5000
            look()
            assert.is_false(ns.BuffMode.IsOn(), "mana back")
        end)

        it("(black) \"after a death in my group\" off: nothing changes", function()
            auto()
            ns.db.buffBack.autoOnDeath = false
            deadOutOfRange()
            wow.state.units.party1.outOfSpellRange = nil
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn())
        end)

        it("(black) never while riding: the first look once you dismount or land turns it on", function()
            for _, ride in ipairs({ "mount", "flight path" }) do
                auto()
                deadOutOfRange()
                if ride == "mount" then wow.mount() else wow.flightPath(true) end
                wow.state.units.party1.outOfSpellRange = nil
                for _ = 1, 3 do look() end
                assert.is_false(ns.BuffMode.IsOn(), ride)
                if ride == "mount" then wow.dismount() else wow.flightPath(false) end
                look()
                assert.is_true(ns.BuffMode.IsAuto(), ride .. ": off it")
            end
        end)

        it("(black) never in a fight", function()
            auto()
            deadOutOfRange()
            wow.enterCombat()
            wow.state.units.party1.outOfSpellRange = nil
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn())
            wow.leaveCombat()
        end)

        it("(black) never in a battleground's battle", function()
            auto({ fort = true })
            -- A buff given there, so only the battle holds it back (#408).
            ns.db.buffBack.whoPvP.fortitude = { everyone = true }
            wow.enterBattleground({ "Ann-Vale" }, { preparation = false })
            assert.is_true(ns.Battleground.Quiet())
            wow.state.units.raid1.outOfSpellRange = true
            wow.killUnit("raid1")
            look()
            wow.state.units.raid1.outOfSpellRange = nil
            assert.is_truthy(ns.Resurrect.Next(), "your resurrection reaches her")
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn())
        end)

        it("(white) a /reload while mounted: a death during the ride turns it on once you dismount", function()
            auto()
            wow.mount()
            wow.reloadInPlace(false, { keepTimers = true })
            look()
            wow.killUnit("party1") -- in range, but riding: the death trigger skips it
            look()
            assert.is_false(ns.BuffMode.IsOn(), "mounted")
            wow.dismount()
            look()
            assert.is_true(ns.BuffMode.IsAuto(), "off the mount")
        end)

        it("(black) after a /reload, a first look that can't read the group notes nothing: the next one notes", function()
            auto()
            ns.db.buffBack.autoOnDeath = false
            wow.killUnit("party1")
            ns.db.buffBack.autoOnDeath = true
            wow.reloadInPlace(false, { keepTimers = true })
            wow.state.inRaidUnreadable = true
            look()
            wow.state.inRaidUnreadable = nil
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn(), "dead and reachable since before the reload")
            laterDeathCounts()
        end)

        it("(black) after a /reload, a first look while you're casting notes nothing: the next one notes", function()
            auto()
            ns.db.buffBack.autoOnDeath = false
            wow.killUnit("party1")
            ns.db.buffBack.autoOnDeath = true
            wow.reloadInPlace(false, { keepTimers = true })
            local real = _G.UnitCastingInfo
            _G.UnitCastingInfo = function() return "Summon Felsteed" end
            look()
            _G.UnitCastingInfo = real
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn(), "dead and reachable since before the reload")
            laterDeathCounts()
        end)

        it("(white) after a /reload, a member dead out of range then is new once reachable; so is another death "
            .. "while the first stays reachable", function()
            auto()
            group("party", { "Ann-Vale", "Bob-Reed" })
            wow.state.units.party1.outOfSpellRange = true
            ns.db.buffBack.autoOnDeath = false
            wow.killUnit("party1")
            wow.killUnit("party2")
            ns.db.buffBack.autoOnDeath = true
            wow.reloadInPlace(false, { keepTimers = true })
            look()
            assert.is_false(ns.BuffMode.IsOn(), "the first look only notes Bob")
            wow.state.units.party1.outOfSpellRange = nil
            look()
            assert.is_true(ns.BuffMode.IsAuto(), "Ann reachable now")
        end)

        it("(white) after a /reload with one member reachable, another death reachable later counts", function()
            auto()
            group("party", { "Ann-Vale", "Bob-Reed" })
            ns.db.buffBack.autoOnDeath = false
            wow.killUnit("party1")
            ns.db.buffBack.autoOnDeath = true
            wow.reloadInPlace(false, { keepTimers = true })
            look()
            wow.state.units.party2.outOfSpellRange = true
            wow.state.units.party2.dead = true -- no UNIT_HEALTH: the death trigger doesn't see it
            look()
            assert.is_false(ns.BuffMode.IsOn())
            wow.state.units.party2.outOfSpellRange = nil
            look()
            assert.is_true(ns.BuffMode.IsAuto(), "Bob reachable now")
        end)

        for _, api in ipairs({ "UnitExists", "UnitIsUnit", "UnitIsDeadOrGhost", "UnitName" }) do
            it("(black) after a /reload, a first look that can't read one member's " .. api .. " notes nothing: "
                .. "the next one notes", function()
                auto()
                ns.db.buffBack.autoOnDeath = false
                wow.killUnit("party1")
                ns.db.buffBack.autoOnDeath = true
                wow.reloadInPlace(false, { keepTimers = true })
                unreadable(api, "party1", look)
                for _ = 1, 3 do look() end
                assert.is_false(ns.BuffMode.IsOn(), "dead and reachable since before the reload")
                laterDeathCounts()
            end)
        end

        it("(black) after a /reload, a first look that reaches Bob but can't read Ann's slot notes nothing", function()
            auto()
            group("party", { "Ann-Vale", "Bob-Reed" })
            ns.db.buffBack.autoOnDeath = false
            wow.killUnit("party1")
            wow.killUnit("party2")
            ns.db.buffBack.autoOnDeath = true
            wow.reloadInPlace(false, { keepTimers = true })
            unreadable("UnitExists", "party1", look)
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn(), "both dead and reachable since before the reload")
        end)

        it("(black) counted while buff mode is on: after #599's trigger and its timeout, the look doesn't "
            .. "turn it on again for that death", function()
            auto()
            ns.db.buffBack.autoOffMinutes = 1
            look()
            wow.killUnit("party1") -- in range: the death trigger turns it on
            assert.is_true(ns.BuffMode.IsAuto())
            wow.advance(61)
            assert.is_false(ns.BuffMode.IsOn(), "the timeout")
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn(), "counted once")
        end)

        it("(black) after a login or /reload, the first look only notes who it can reach", function()
            auto()
            ns.db.buffBack.autoOnDeath = false
            wow.killUnit("party1")
            ns.db.buffBack.autoOnDeath = true
            -- The addon's state goes with a real reload; its looks go on.
            wow.reloadInPlace(false, { keepTimers = true })
            for _ = 1, 3 do look() end
            assert.is_false(ns.BuffMode.IsOn(), "reachable before the reload")
            wow.state.units.party1.outOfSpellRange = true
            wow.acceptResurrect("party1")
            look()
            deadOutOfRange()
            wow.state.units.party1.outOfSpellRange = nil
            look()
            assert.is_true(ns.BuffMode.IsAuto(), "a death after it counts")
        end)
    end)

    describe("the setting (white, black)", function()
        local STEP = "Resurrect with the buff button"

        it("is on the Buffs tab, unticked on a new install; ticking it turns it on; Find a setting finds it", function()
            ns = wow.boot({})
            assert.is_false(ns.db.buffBack.resurrect)
            ns.Options.OpenTab(ns.Options.BUFFS_TAB, "resurrect")
            local box = ns.Options.widgets.resurrect
            assert.are.equal("Resurrect with buff button", box.label:GetText())
            assert.is_false(box:GetChecked())
            box:SetChecked(true) -- as a click ticks it
            wow.run(box, "OnClick")
            assert.is_true(ns.db.buffBack.resurrect)
            local found = ns.OptionsIndex.Find("rez")
            assert.are.equal("Resurrect with buff button", found[1].name)
            assert.are.equal(1, #ns.OptionsIndex.Find("resurrect ghost"))
            for _, word in ipairs({ "revive", "druid", "redemption", "ancestral", "res" }) do
                local hits = ns.OptionsIndex.Find(word)
                local named = false
                for _, hit in ipairs(hits) do named = named or hit.name == "Resurrect with buff button" end
                assert.is_true(named, word)
            end
        end)

        it("a damaged value reads as off, and loading heals it", function()
            ns = wow.boot({ db = { buffBack = { resurrect = "yes" } } })
            assert.is_false(ns.db.buffBack.resurrect)
            ns.db.buffBack.resurrect = 1
            assert.is_false(ns.Resurrect.On())
            ns.db.buffBack = nil
            assert.is_false(ns.Resurrect.On(), "a section lost mid-session")
        end)

        it("1.8.0's What's new step shows once after 1.7.3, says it's off, and its button turns it on", function()
            ns = wow.boot({ walkthrough = true, db = { enabled = true, walkthrough = { seen = 7, firstRun = false } } })
            local tour = ns.Walkthrough.Frame()
            assert.is_true(tour:IsShown())
            assert.are.equal("What's new: " .. STEP, tour.title:GetText())
            assert.are.equal(1, ns.Walkthrough.Count(), "only the new step")
            local text = tour.stepText:GetText()
            assert.is_truthy(text:find("\"Resurrect with buff button\" on the Buffs tab is off.", 1, true), text)
            assert.is_truthy(text:find("never in combat", 1, true))
            assert.are.equal(ns.Options.BUFFS_TAB, ns.Options.CurrentType(), "it opens the Buffs tab at the box")
            assert.are.equal("Turn on Resurrect with buff button", tour.action:GetText())
            assert.is_true(tour.action:IsShown())
            wow.run(tour.action, "OnClick")
            assert.is_true(ns.db.buffBack.resurrect)
            assert.is_true(ns.Options.widgets.resurrect:GetChecked(), "the box shows it")
            assert.is_truthy(tour.stepText:GetText():find("on the Buffs tab is on.", 1, true), "its words follow")
            wow.run(tour.next, "OnClick")
            assert.are.equal(ns.Config.WALKTHROUGH_VERSION, ns.db.walkthrough.seen)
            local again = wow.boot({ walkthrough = true, db = ns.db })
            assert.is_false(again.Walkthrough.Frame():IsShown(), "not again")
        end)

        it("skipping the step, or Next past it, changes no setting (black)", function()
            for _, how in ipairs({ "skip", "next", "CloseButton" }) do
                ns = wow.boot({ walkthrough = true, db = { enabled = true, walkthrough = { seen = 7, firstRun = false } } })
                local before = ns.Util.DeepCopy(ns.db.buffBack)
                wow.run(ns.Walkthrough.Frame()[how], "OnClick")
                assert.are.same(before, ns.db.buffBack, how)
                assert.is_false(ns.db.buffBack.resurrect, how)
            end
        end)

        it("is in a new install's walkthrough too, before the closing step", function()
            ns = wow.boot({ walkthrough = true })
            local steps = ns.Walkthrough.STEPS
            assert.are.equal(STEP, steps[#steps - 1].title)
            assert.are.equal(8, steps[#steps - 1].since)
            assert.are.equal(8, ns.Config.WALKTHROUGH_VERSION)
        end)
    end)

    describe("after an update that adds Resurrect.lua and a /reload (no restart)", function()
        it("asks for a restart instead of erroring, and sends nothing (black)", function()
            wow.reset()
            local loaded = {}
            local _, files = wow.parseToc()
            for _, file in ipairs(files) do
                if file ~= "Resurrect.lua" then assert(loadfile(wow.ROOT .. file))(wow.ADDON_NAME, loaded) end
            end
            wow.fire("ADDON_LOADED", wow.ADDON_NAME)
            wow.fire("PLAYER_ENTERING_WORLD", true, false)
            wow.advance(60)
            _G.SlashCmdList.FRIENDLYFOREVER("buffmode on")
            _G.SlashCmdList.FRIENDLYFOREVER("status")
            wow.keyDown()
            assert.are.same({}, wow.errors)
            assert.are.same({}, wow.sent)
            assert.is_truthy(table.concat(wow.printed, "\n"):find(
                "this update added files. Restart the game (not /reload) to finish updating.", 1, true))
        end)
    end)

    describe("chaos (red)", function()
        local rezCasts, byClass, byGroup = 0, {}, {}
        for _, seed in ipairs({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 }) do
            it("seed " .. seed .. ": nothing cast without a press, never in combat, never a battle resurrection, "
                .. "never short of mana, never on the living or out of range", function()
                random.seed(seed)
                local classes = { "PRIEST", "PALADIN", "SHAMAN", "DRUID" }
                local class = classes[random.random(1, 4)]
                local known = { [REZ[class]] = true, [FORT] = class == "PRIEST" or nil }
                if class == "DRUID" then known[REBIRTH] = true end
                boot({ class = class, known = known, mana = random.random(0, 3000), autoBuffMode = random.random(2) == 1 })
                local names = { "Ann-Vale", "Bob-Reed", "Cid-Rock", "Dot-Fern" }
                local kind = random.random(2) == 1 and "party" or "raid"
                group(kind, names)
                local pressed
                local function storm()
                    for token, u in pairs(wow.state.units) do
                        if u ~= wow.state.units.player and (token:find("^party") or token:find("^raid")) then
                            local function chance(n) return random.random(1, 100) <= n end
                            u.dead = chance(60)
                            u.ghost = u.dead and chance(40) or nil
                            u.feigning = chance(8) or nil
                            u.outOfSpellRange = chance(15) or nil
                            u.spellRangeUnknown = chance(5) or nil
                            u.offline = chance(8) or nil
                            u.incomingRez = chance(15) or nil
                            u.pvp = chance(5) or nil
                            u.secrets = chance(5) and { incomingRez = true } or nil
                            if random.random(4) == 1 then wow.fire("UNIT_HEALTH", token) end
                        end
                    end
                end
                for _ = 1, 300 do
                    local before = #wow.casts
                    pressed = false
                    local roll = random.random(1, 14)
                    if roll <= 3 then storm()
                    elseif roll == 4 then wow.state.mana = random.random(0, 3000)
                    elseif roll == 5 then
                        if wow.state.inCombat then wow.leaveCombat() elseif random.random(3) == 1 then wow.enterCombat() end
                    elseif roll == 6 then if wow.state.mounted then wow.dismount() elseif random.random(3) == 1 then wow.mount() end
                    elseif roll == 7 then wow.state.selfSecrets.mana = random.random(3) == 1 or nil
                    elseif roll == 8 then
                        -- The setting, now and then off or damaged: only a plain true is on.
                        local values = { false, "yes", 1 }
                        ns.db.buffBack.resurrect = random.random(3) == 1 and values[random.random(1, 3)] or true
                    elseif roll == 9 then wow.advance(random.random(1, 12))
                    elseif roll == 10 then refresh()
                    else
                        pressed = true
                        if random.random(2) == 1 then wow.pressKey("MOUSEWHEELUP")
                        else wow.press(button, random.random(4) == 1 and "RightButton" or "LeftButton") end
                    end
                    -- Every cast came from a press (the sim records each as it goes out).
                    assert.is_true(#wow.casts == before or pressed, "a cast without a press")
                    for _, cast in ipairs(wow.casts) do
                        if cast.resurrect and not cast.rezChecked then
                            cast.rezChecked = true
                            rezCasts = rezCasts + 1
                            byClass[class] = (byClass[class] or 0) + 1
                            byGroup[kind] = (byGroup[kind] or 0) + 1
                            assert.is_true(ns.db.buffBack.resurrect == true, "only with the setting on")
                            assert.is_nil(cast.inCombat, "never in combat")
                            assert.is_nil(cast.battle, "never a battle resurrection")
                            assert.is_true(cast.mana >= cast.cost, "never short of mana")
                            assert.is_true(cast.targetDead == true and not cast.targetFeigning, "never on the living")
                            assert.is_nil(cast.targetOutOfRange, "never out of range")
                            assert.is_nil(cast.targetIncoming, "never on one already on its way")
                        end
                    end
                end
                assert.are.same({}, wow.errors, "no Lua errors")
            end)
        end
        it("the storms did cast resurrections (the invariants weren't vacuous)", function()
            assert.is_true(rezCasts >= 20, tostring(rezCasts))
            for _, class in ipairs({ "PRIEST", "PALADIN", "SHAMAN", "DRUID" }) do
                assert.is_true((byClass[class] or 0) > 0, class .. " cast none")
            end
            assert.is_true((byGroup.party or 0) > 0 and (byGroup.raid or 0) > 0, "a party and a raid each")
        end)
    end)
end)
