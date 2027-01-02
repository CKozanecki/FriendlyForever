-- Spec: #427, #434, #76, #84, #136, #42, #47, #169, #198, #219, #41, #256, #270, #274, #255, #260, #265, #296, #44, #322, #285, #40, #39, #45, #452, #449, #459, #466, #471, #485, #482, #486, #491, #496, #497, #504, #510, #531, #544, #555, #562, #589, #599, #606, #611, #614, #619, #620, #621, #640, #642, #653
-- The simulated client itself, where its test hooks could fool other specs.
local wow = require("spec.support.wow")

local MOTW, MOTW_1 = 9885, 1126
local MACRO = "/targetexact Ann Stone\n/cast [help,nodead] Mark of the Wild"

describe("The simulated client", function()
    describe("frame strata, levels and which frame gets a click (#427, white)", function()
        local function pair()
            local parent = wow.newFrame("Frame", nil, UIParent)
            return parent, wow.newFrame("Button", nil, parent), wow.newFrame("Button", nil, parent)
        end

        it("a new frame takes its parent's strata and sits one level above it", function()
            local parent = pair()
            parent:SetFrameStrata("DIALOG")
            parent:SetFrameLevel(7)
            local child = wow.newFrame("Frame", nil, parent)
            assert.are.equal("DIALOG", child:GetFrameStrata())
            assert.are.equal(8, child:GetFrameLevel())
        end)

        it("siblings tie, a higher level wins, and a higher strata beats any level", function()
            local _, a, b = pair()
            local winner, tied = wow.hitTest({ a, b })
            assert.is_nil(winner)
            assert.are.equal(2, #tied)
            b:SetFrameLevel(a:GetFrameLevel() + 1)
            assert.are.equal(b, (wow.hitTest({ a, b })))
            a:SetFrameStrata("TOOLTIP")
            assert.are.equal(a, (wow.hitTest({ a, b })))
        end)

        it("only shown frames that take the mouse count", function()
            local parent, a, b = pair()
            b:SetFrameLevel(a:GetFrameLevel() + 1)
            b:Hide()
            assert.are.equal(a, (wow.hitTest({ a, b })))
            b:Show()
            b:EnableMouse(false)
            assert.are.equal(a, (wow.hitTest({ a, b })))
            local plain = wow.newFrame("Frame", nil, parent)
            plain:SetFrameLevel(50)
            assert.are.equal(a, (wow.hitTest({ a, plain })))
            plain:EnableMouse(true)
            assert.are.equal(plain, (wow.hitTest({ a, plain })))
        end)

        it("an unknown strata is an error (black)", function()
            local _, a = pair()
            assert.has_error(function() a:SetFrameStrata("TOP") end)
        end)
    end)

    -- #491's architecture review, #504: past the last anchor the game may
    -- raise or answer nothing (unconfirmed); the client raises, the
    -- pessimistic side, so code that asks first is the only code that passes.
    describe("GetPoint past the last anchor (#491, #504, black)", function()
        it("raises for a region with no anchor, and for an index past the last; answers the ones it has", function()
            wow.boot()
            local f = wow.newFrame("Frame", nil, UIParent)
            assert.are.equal(0, f:GetNumPoints())
            assert.has_error(function() f:GetPoint(1) end)
            assert.has_error(function() f:GetPoint() end)
            f:SetPoint("CENTER", UIParent, "CENTER", 3, 4)
            local point, relativeTo, relativePoint, x, y = f:GetPoint(1)
            assert.are.same({ "CENTER", UIParent, "CENTER", 3, 4 }, { point, relativeTo, relativePoint, x, y })
            assert.has_error(function() f:GetPoint(2) end)
            f:ClearAllPoints()
            assert.has_error(function() f:GetPoint(1) end)
        end)
    end)

    describe("hiding and button text (#274, white)", function()
        it("Hide runs OnHide for a shown frame and the shown frames below it, and for no hidden one", function()
            local ran = {}
            local parent = CreateFrame("Frame")
            local child, hiddenChild = CreateFrame("Frame", nil, parent), CreateFrame("Frame", nil, parent)
            for name, f in pairs({ parent = parent, child = child, hiddenChild = hiddenChild }) do
                f:SetScript("OnHide", function() ran[#ran + 1] = name end)
            end
            hiddenChild:Hide()
            ran = {}
            parent:Hide()
            table.sort(ran)
            assert.are.same({ "child", "parent" }, ran)
            ran = {}
            parent:Hide()
            parent:SetShown(false)
            assert.are.same({}, ran)
        end)

        it("Hide reaches frames at any depth below, not only the children", function()
            local ran = 0
            local top = CreateFrame("Frame")
            local deep = CreateFrame("Frame", nil, CreateFrame("Frame", nil, top))
            deep:SetScript("OnHide", function() ran = ran + 1 end)
            top:Hide()
            assert.are.equal(1, ran)
        end)

        it("a button's text line shows the button's text, and LockHighlight records itself", function()
            local button = CreateFrame("Button", nil, UIParent, "UIPanelButtonTemplate")
            button:SetText("one")
            local line = button:GetFontString()
            assert.are.equal("one", line:GetText())
            button:SetText("two")
            assert.are.equal("two", line:GetText())
            assert.are.equal(line, button:GetFontString())
            button:LockHighlight()
            assert.is_true(button.highlightLocked)
            button:UnlockHighlight()
            assert.is_false(button.highlightLocked)
        end)
    end)

    -- A druid who knows Mark of the Wild, near Ann-Stone (not flagged for PvP)
    -- and Dot-Stone (flagged).
    before_each(function()
        wow.boot({ before = function(state)
            state.class = "DRUID"
            state.knownSpells = { [MOTW_1] = true, [MOTW] = true }
        end })
        wow.addUnit("nameplate5", { name = "Ann", surname = "Stone", class = "MAGE", id = "Ann-Stone" })
        wow.addUnit("nameplate4", { name = "Dot", surname = "Stone", class = "MAGE", id = "Dot-Stone", pvp = true })
    end)

    describe("PvP flags from casts state.castLandsOn sent elsewhere (white)", function()
        it("keeps a flag from a redirected cast out of flaggedBy, in flaggedElsewhere", function()
            wow.state.castLandsOn = "nameplate4"
            wow.runMacro(MACRO)
            assert.are.equal("Dot-Stone", wow.casts[1].target, "the cast went to Dot")
            assert.is_true(wow.state.pvp, "helping a flagged player still flags you")
            assert.are.same({}, wow.flaggedBy)
            assert.are.same({ "Dot-Stone" }, wow.flaggedElsewhere)
        end)

        it("does the same when the server answers late", function()
            wow.state.castLandsOn = "nameplate4"
            wow.state.castLatency = 1.5
            wow.runMacro(MACRO)
            assert.is_falsy(wow.state.pvp, "not until the server answers")
            wow.advance(2)
            assert.is_true(wow.state.pvp)
            assert.are.same({}, wow.flaggedBy)
            assert.are.same({ "Dot-Stone" }, wow.flaggedElsewhere)
        end)

        it("still puts a flag from a cast aimed at a flagged player in flaggedBy", function()
            wow.runMacro("/targetexact Dot Stone\n/cast [help,nodead] Mark of the Wild")
            assert.are.same({ "Dot-Stone" }, wow.flaggedBy)
            assert.are.same({}, wow.flaggedElsewhere)
        end)

        it("counts a cast as aimed when state.castLandsOn names the player the macro aimed at", function()
            wow.state.castLandsOn = "nameplate4"
            wow.runMacro("/targetexact Dot Stone\n/cast [help,nodead] Mark of the Wild")
            assert.are.same({ "Dot-Stone" }, wow.flaggedBy)
            assert.are.same({}, wow.flaggedElsewhere)
        end)

        it("counts a cast as aimed when state.castLandsOn names another token for the same player", function()
            wow.addUnit("nameplate7", { name = "Dot", surname = "Stone", class = "MAGE", id = "Dot-Stone", pvp = true })
            wow.state.castLandsOn = "nameplate7"
            wow.runMacro("/targetexact Dot Stone\n/cast [help,nodead] Mark of the Wild")
            assert.are.equal("Dot-Stone", wow.casts[1].target)
            assert.are.same({ "Dot-Stone" }, wow.flaggedBy, "the player the macro aimed at")
            assert.are.same({}, wow.flaggedElsewhere)
        end)

        it("flags nothing when the redirected cast lands on someone unflagged", function()
            wow.state.castLandsOn = "nameplate5"
            wow.runMacro("/targetexact Dot Stone\n/cast [help,nodead] Mark of the Wild")
            assert.are.equal("Ann-Stone", wow.casts[1].target)
            assert.is_falsy(wow.state.pvp)
            assert.are.same({}, wow.flaggedBy)
            assert.are.same({}, wow.flaggedElsewhere)
        end)
    end)

    describe("a macro's conditions on the unit state.castLandsOn sends the cast to (white)", function()
        it("casts nothing for a [help,nodead] macro when the cast would land on a dead unit", function()
            wow.addUnit("nameplate2", { name = "Cid", surname = "Stone", class = "MAGE", id = "Cid-Stone", dead = true })
            wow.state.castLandsOn = "nameplate2"
            wow.runMacro(MACRO)
            assert.are.equal(0, #wow.casts, "no cast on the dead unit")
        end)

        it("casts nothing for a [help,nodead] macro when the cast would land on a hostile unit", function()
            wow.addUnit("nameplate2", { name = "Cid", surname = "Stone", class = "MAGE", id = "Cid-Stone", hostile = true })
            wow.state.castLandsOn = "nameplate2"
            wow.runMacro(MACRO)
            assert.are.equal(0, #wow.casts, "no cast on the hostile unit")
        end)

        it("still lands on a living friendly unit", function()
            wow.state.castLandsOn = "nameplate4"
            wow.runMacro(MACRO)
            assert.are.equal(1, #wow.casts)
            assert.are.equal("Dot-Stone", wow.casts[1].target)
        end)

        it("still checks your target: a dead target casts nothing, wherever the cast would land", function()
            wow.addUnit("nameplate2", { name = "Cid", surname = "Stone", class = "MAGE", id = "Cid-Stone", dead = true })
            wow.state.castLandsOn = "nameplate4"
            wow.runMacro("/targetexact Cid Stone\n/cast [help,nodead] Mark of the Wild")
            assert.are.equal(0, #wow.casts)
        end)
    end)
    describe("water and dungeons (#136, white)", function()
        -- The mirror timer events a frame hears, as "EVENT NAME".
        local heard
        before_each(function()
            heard = {}
            local f = _G.CreateFrame("Frame")
            f:RegisterEvent("MIRROR_TIMER_START")
            f:RegisterEvent("MIRROR_TIMER_STOP")
            f:SetScript("OnEvent", function(_, event, name) heard[#heard + 1] = event .. " " .. tostring(name) end)
        end)

        local function readings()
            return { _G.IsSwimming(), _G.IsSubmerged(), (_G.GetMirrorTimerInfo(2)) }
        end

        it("starts on dry land: not swimming, not underwater, no breath bar", function()
            assert.are.same({ false, false, "UNKNOWN" }, readings())
            assert.is_false(wow.inWater())
            for _, i in ipairs({ 1, 3 }) do assert.are.equal("UNKNOWN", (_G.GetMirrorTimerInfo(i))) end
            wow.dive()
            assert.are.same({ "UNKNOWN", "BREATH", "UNKNOWN" }, { (_G.GetMirrorTimerInfo(1)),
                (_G.GetMirrorTimerInfo(2)), (_G.GetMirrorTimerInfo(3)) }, "breath is the second slot")
        end)

        it("swims, dives, surfaces and climbs out, with the breath bar's events", function()
            wow.swim()
            assert.are.same({ true, false, "UNKNOWN" }, readings())
            assert.are.same({}, heard, "no event for swimming on the surface")
            wow.dive()
            assert.are.same({ true, true, "BREATH" }, readings())
            assert.are.same({ "MIRROR_TIMER_START BREATH" }, heard)
            local _, _, _, scale = _G.GetMirrorTimerInfo(2)
            assert.is_true(scale < 0, "draining")
            wow.surface()
            assert.are.same({ true, false, "BREATH" }, readings())
            _, _, _, scale = _G.GetMirrorTimerInfo(2)
            assert.is_true(scale > 0, "refilling")
            wow.leaveWater()
            assert.are.same({ false, false, "BREATH" }, readings())
            assert.is_true(wow.inWater(), "the bar still shows")
            wow.advance(wow.BREATH_REFILL_SECONDS - 0.5)
            assert.are.equal(1, #heard)
            wow.advance(0.5)
            assert.are.same({ "MIRROR_TIMER_START BREATH", "MIRROR_TIMER_STOP BREATH" }, heard)
            assert.are.equal(wow.now, wow.state.breathStoppedAt)
            assert.is_false(wow.inWater())
        end)

        it("drops an older refill's stop when you dive again before it ends", function()
            wow.dive()
            wow.surface()
            wow.advance(3)
            wow.dive()
            assert.are.equal(1, #heard, "a refilling bar turns round without a new start")
            wow.advance(wow.BREATH_REFILL_SECONDS)
            assert.are.equal("BREATH", (_G.GetMirrorTimerInfo(2)))
            assert.are.equal(1, #heard)
            wow.leaveWater()
            wow.advance(wow.BREATH_REFILL_SECONDS)
            assert.are.equal(2, #heard)
            assert.is_nil(wow.state.breath)
        end)

        it("makes every reading a secret with state.waterSecret", function()
            wow.state.waterSecret = true
            for _, value in ipairs(readings()) do assert.is_true(_G.issecretvalue(value)) end
        end)

        it("answers GetInstanceInfo in the world, in a dungeon, and with secrets", function()
            local name, kind, _, _, _, _, _, id = _G.GetInstanceInfo()
            assert.are.same({ "Eastern Kingdoms", "none", 0 }, { name, kind, id })
            wow.enterDungeon(48, "Blackfathom Deeps")
            assert.is_true(_G.IsInInstance())
            name, kind, _, _, _, _, _, id = _G.GetInstanceInfo()
            assert.are.same({ "Blackfathom Deeps", "party", 48 }, { name, kind, id })
            wow.state.instanceSecret = true
            name, kind, _, _, _, _, _, id = _G.GetInstanceInfo()
            for _, value in ipairs({ name, kind, id }) do assert.is_true(_G.issecretvalue(value)) end
            wow.state.instanceSecret = false
            wow.leaveDungeon()
            assert.is_false(_G.IsInInstance())
            name, kind = _G.GetInstanceInfo()
            assert.are.same({ "Eastern Kingdoms", "none" }, { name, kind })
        end)
    end)

    describe("dungeons, raids and members elsewhere (#256, white)", function()
        local heard
        before_each(function()
            heard = 0
            local f = _G.CreateFrame("Frame")
            for _, e in ipairs({ "GROUP_ROSTER_UPDATE", "ZONE_CHANGED_NEW_AREA", "UNIT_FLAGS" }) do f:RegisterEvent(e) end
            f:SetScript("OnEvent", function() heard = heard + 1 end)
            wow.setGroup("party", { "Ann-Vale" })
        end)

        local function reads(unit)
            local inRange, checked = _G.UnitInRange(unit)
            return { _G.UnitIsConnected(unit), _G.UnitIsVisible(unit), inRange, checked }
        end

        it("enterDungeon takes IsInInstance's kind (a dungeon by default), and enterRaid is a raid", function()
            wow.enterDungeon(36, "The Deadmines")
            assert.are.same({ true, "party" }, { _G.IsInInstance() })
            wow.leaveDungeon()
            wow.enterRaid(409, "Molten Core")
            assert.are.same({ true, "raid" }, { _G.IsInInstance() })
            wow.leaveDungeon()
            wow.enterDungeon(nil, nil, "arena")
            assert.are.same({ true, "arena" }, { _G.IsInInstance() })
            wow.leaveDungeon()
            assert.are.same({ false, "none" }, { _G.IsInInstance() })
        end)

        it("zoneOut hides a member with an unchecked range, zoneIn brings them back, and neither fires an event", function()
            assert.are.same({ true, true, true, true }, reads("party1"))
            wow.zoneOut("party1")
            assert.are.same({ true, false, false, false }, reads("party1"))
            wow.zoneIn("party1")
            assert.are.same({ true, true, true, true }, reads("party1"))
            assert.are.equal(0, heard)
        end)

        it("secrets.hidden, .offline and .range make those answers secrets; inInstanceSecret does IsInInstance's", function()
            local u = wow.state.units.party1
            u.secrets = { hidden = true, offline = true, range = true }
            assert.is_true(_G.issecretvalue(_G.UnitIsVisible("party1")))
            assert.is_true(_G.issecretvalue(_G.UnitIsConnected("party1")))
            local inRange, checked = _G.UnitInRange("party1")
            assert.is_true(_G.issecretvalue(inRange))
            assert.is_true(_G.issecretvalue(checked))
            assert.are.equal("Ann", _G.UnitName("party1"), "the name stays readable")
            wow.enterDungeon(36, "The Deadmines")
            wow.state.inInstanceSecret = true
            local inside, kind = _G.IsInInstance()
            assert.is_true(_G.issecretvalue(inside))
            assert.is_true(_G.issecretvalue(kind))
        end)
    end)

    describe("a group member's buff times (#42, white)", function()
        local function aura(i) return _G.C_UnitAuras.GetAuraDataByIndex("party1", i, "HELPFUL") end

        before_each(function()
            wow.setGroup("party", { "Ann-Vale" })
        end)

        it("gives no times unless a spec sets them", function()
            wow.state.units.party1.auras = { MOTW }
            local a = aura(1)
            assert.are.equal(MOTW, a.spellId)
            assert.is_nil(a.duration)
            assert.is_nil(a.expirationTime)
        end)

        it("puts a buff on with wearBuff, on the game clock, replacing one of the same spell", function()
            wow.wearBuff("party1", MOTW, { duration = 1800, source = "player" })
            wow.wearBuff("party1", MOTW_1)
            assert.are.same({ spellId = MOTW, isHelpful = true, sourceUnit = "player", duration = 1800,
                expirationTime = wow.now + 1800 }, aura(1))
            assert.are.equal(3600, aura(2).duration, "an hour by default")
            assert.are.equal("player", aura(2).sourceUnit, "no caster set reads as yours (#256)")
            wow.wearBuff("party1", MOTW_1, { source = false })
            assert.is_nil(aura(2).sourceUnit, "false: the game names no caster")
        end)

        it("opts.unnamedCasters reads every unset caster as none (#256)", function()
            wow.boot({ unnamedCasters = true })
            wow.setGroup("party", { "Ann-Vale" })
            wow.state.units.party1.auras = { MOTW }
            assert.is_nil(aura(1).sourceUnit)
            wow.state.units.party1.auraSources = { "party1" }
            assert.are.equal("party1", aura(1).sourceUnit, "a caster set is still named")
            wow.advance(100)
            wow.wearBuff("party1", MOTW, { duration = 1800 })
            assert.are.equal(wow.now + 1800, aura(1).expirationTime, "refreshed in its place")
            assert.is_nil(aura(3))
            wow.wearBuff("party1", MOTW_1, { duration = 0 })
            assert.are.equal(0, aura(2).expirationTime, "0: never runs out")
            wow.advance(100000)
            assert.are.equal(MOTW_1, aura(1).spellId, "still there; the Mark ran out")
        end)

        it("takes a buff away once its time has come, with the others moving up", function()
            local start = wow.now
            wow.wearBuff("party1", MOTW, { duration = 60, source = "party1" })
            wow.wearBuff("party1", MOTW_1, { duration = 120, source = "player" })
            wow.advance(59)
            assert.are.equal(MOTW, aura(1).spellId)
            wow.advance(1)
            -- The second moves up whole: its spell, times and caster together.
            assert.are.same({ spellId = MOTW_1, isHelpful = true, sourceUnit = "player", duration = 120,
                expirationTime = start + 120 }, aura(1))
            assert.is_nil(aura(2))
            assert.is_true(wow.auraExpired(wow.state.units.party1, 1))
            wow.advance(60)
            assert.is_nil(aura(1))
        end)

        it("makes only the times secret with secrets.auraTimes", function()
            wow.wearBuff("party1", MOTW, { duration = 1800, source = "player" })
            wow.state.units.party1.secrets = { auraTimes = true }
            local a = aura(1)
            assert.are.equal(MOTW, a.spellId)
            assert.are.equal("player", a.sourceUnit)
            assert.is_true(_G.issecretvalue(a.duration))
            assert.is_true(_G.issecretvalue(a.expirationTime))
            assert.has.errors(function() return a.expirationTime - 1 end)
            wow.state.units.party1.auraDurations[1] = nil
            assert.is_nil(aura(1).duration, "unset stays nil")
        end)
    end)
end)

-- #47: the walkthrough opens at login until it's finished or skipped, and a
-- first install is off until then. boot turns both off for most specs;
-- opts.walkthrough, and given settings that set them, keep them.
describe("The simulated client's boot and the walkthrough (#47)", function()
    local SEEN = { seen = wow.boot().Config.WALKTHROUGH_VERSION, firstRun = false }

    it("starts a first install switched on, its walkthrough finished, unless asked", function()
        local ns = wow.boot()
        assert.are.same(SEEN, ns.db.walkthrough)
        assert.is_true(ns.db.enabled)
        assert.is_false(ns.Walkthrough.Frame():IsShown())
        ns = wow.boot({ walkthrough = true })
        assert.are.same({ seen = 0, firstRun = true }, ns.db.walkthrough)
        assert.is_false(ns.db.enabled)
        assert.is_true(ns.Walkthrough.Frame():IsShown())
    end)

    it("starts given settings without a walkthrough state as finished, and leaves their switch", function()
        local ns = wow.boot({ db = { enabled = false } })
        assert.are.same(SEEN, ns.db.walkthrough)
        assert.is_false(ns.db.enabled)
        assert.is_false(ns.Walkthrough.Frame():IsShown())
    end)

    it("leaves a given walkthrough state alone, so one not yet seen still starts", function()
        local ns = wow.boot({ db = { walkthrough = { seen = 0, firstRun = false } } })
        assert.are.same({ seen = 0, firstRun = false }, ns.db.walkthrough)
        assert.is_true(ns.Walkthrough.Frame():IsShown())
    end)

    it("opts.afterLoad changes the loaded code before the saved settings are checked (#169)", function()
        local seenBy
        local ns = wow.boot({ db = { enabled = true, walkthrough = { seen = 2, firstRun = false } },
            afterLoad = function(loaded)
                seenBy = loaded.db
                loaded.Config.WALKTHROUGH_VERSION = 2
            end })
        assert.is_nil(seenBy, "the settings aren't loaded yet")
        assert.are.equal(2, ns.Config.WALKTHROUGH_VERSION)
        assert.are.same({ seen = 2, firstRun = false }, ns.db.walkthrough, "2 is checked against the new version")
    end)
end)

describe("The simulated client's [@unit] casts and buff-self default (#198)", function()
    local function boot(opts)
        opts = opts or {}
        opts.before = function(state)
            state.class = "DRUID"
            state.knownSpells = { [MOTW_1] = true, [MOTW] = true }
        end
        return wow.boot(opts)
    end

    it("casts on the unit named, leaving your target alone", function()
        boot()
        wow.setGroup("party", { "Ann-Vale" })
        wow.addUnit("target", { name = "Bob", surname = "Stone", id = "Bob-Stone" })
        wow.runMacro("/cast [@party1] Mark of the Wild")
        assert.are.equal("Ann-Vale", wow.casts[1].target)
        assert.are.equal("Bob-Stone", wow.state.units.target.id)
    end)

    it("takes [@player] with the conditions after it, or none", function()
        boot()
        wow.runMacro("/cast [@player] Mark of the Wild")
        wow.runMacro("/cast [@player,nodead] Mark of the Wild")
        assert.are.equal(2, #wow.casts)
        assert.are.equal("Me", wow.casts[2].target)
    end)

    it("tests the other conditions against that unit: nothing on a dead you", function()
        boot()
        wow.state.units.player.dead = true
        wow.runMacro("/cast [@player,nodead] Mark of the Wild")
        assert.are.equal(0, #wow.casts)
    end)

    it("casts nothing for a unit that isn't there", function()
        boot()
        wow.runMacro("/cast [@party3] Mark of the Wild")
        assert.are.equal(0, #wow.casts)
    end)

    it("boots with buff mode not buffing you, unless buffSelf keeps it", function()
        assert.are.equal("off", boot().GroupBuffs.SELF_ORDER)
        assert.are.equal("first", boot({ buffSelf = true }).GroupBuffs.SELF_ORDER)
    end)

    it("boots with Wisdom, Might and Thorns at Everyone, unless saved or buffDefaults keeps the defaults (#219)", function()
        local who = boot().db.buffBack.whoGets
        for _, key in ipairs({ "wisdom", "might", "thorns" }) do assert.are.equal("all", who[key].rule, key) end
        local given = boot({ db = { buffBack = { whoGets = { wisdom = { rule = "tanks" } } } } }).db.buffBack.whoGets
        assert.are.equal("tanks", given.wisdom.rule)
        assert.are.equal("all", given.might.rule)
        local kept = boot({ buffDefaults = true }).db.buffBack.whoGets
        assert.is_nil(kept.wisdom)
        assert.is_nil(kept.thorns)
    end)
end)

describe("The simulated client's group versions (#41)", function()
    local function cast(text) wow.runMacro(text) end

    local function boot(items)
        wow.boot({ before = function(state)
            state.class = "MAGE"
            state.knownSpells = { [10157] = true, [23028] = true }
            state.items = items or { [wow.ITEM.arcanePowder] = 1 }
        end })
        wow.setGroup("raid", { "Ann-Vale", "Bo-Fern", "Cid-Rock", "Dot-Moss" })
        wow.state.units.raid1.subgroup = 2
        wow.state.units.raid2.subgroup = 2
        wow.state.units.raid3.subgroup = 2
        wow.state.units.raid4.subgroup = 1
    end

    it("answers reagent counts, and secrets and failures as asked", function()
        boot({ [17020] = 3 })
        assert.are.equal(3, GetItemCount(17020))
        assert.are.equal(3, C_Item.GetItemCount(17020))
        assert.are.equal(0, GetItemCount(17029))
        wow.state.itemsSecret = true
        assert.is_true(issecretvalue(GetItemCount(17020)))
    end)

    it("answers the raid roster's subgroups by slot", function()
        boot()
        assert.are.equal(2, select(3, GetRaidRosterInfo(1)))
        assert.are.equal(1, select(3, GetRaidRosterInfo(4)))
        assert.are.equal("Me", GetRaidRosterInfo(5), "you have the next slot (#255)")
        assert.is_nil(GetRaidRosterInfo(6))
        wow.state.units.raid1.secrets = { subgroup = true }
        assert.is_true(issecretvalue(select(3, GetRaidRosterInfo(1))))
        wow.state.rosterSecret = true
        assert.is_true(issecretvalue(GetRaidRosterInfo(2)))
    end)

    it("answers the raid roster's ranks: the leader 2, an assistant 1, the rest 0, and hides them as asked (#497)",
        function()
        boot()
        local function rank(i) return select(2, GetRaidRosterInfo(i)) end
        assert.are.equal(0, rank(1))
        assert.are.equal(0, rank(5), "your own slot")
        wow.state.leader = wow.state.units.raid2.id
        assert.are.equal(2, rank(2))
        assert.is_true(UnitIsGroupLeader("raid2"))
        wow.state.units.raid3.assistant = true
        assert.are.equal(1, rank(3))
        wow.state.leader, wow.state.isLeader = nil, true
        assert.are.equal(2, rank(5), "you lead")
        assert.is_true(UnitIsGroupLeader("player"))
        wow.state.units.raid4.raidRank = 7
        assert.are.equal(7, rank(4), "set outright")
        wow.state.units.raid3.secrets = { rank = true }
        assert.is_true(issecretvalue(rank(3)))
        -- Who leads unreadable: the ranks too, your own slot or the others'.
        wow.state.isLeaderUnreadable = true
        assert.is_true(issecretvalue(rank(5)))
        assert.are.equal(0, rank(1))
        wow.state.isLeaderUnreadable, wow.state.leaderUnreadable = false, true
        assert.are.equal(2, rank(5))
        assert.is_true(issecretvalue(rank(1)))
    end)

    it("covers the whole raid, uses a reagent, and puts the buff on those reached (#611)", function()
        boot()
        wow.state.units.raid2.outOfRange = true
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        local record = wow.casts[1]
        assert.are.same({ "Ann-Vale", "Cid-Rock", "Dot-Moss", "Me" }, record.covered)
        assert.are.equal(0, wow.state.items[17020])
        assert.are.same({ 23028 }, wow.state.units.raid1.auras)
        assert.are.equal("player", wow.state.units.raid1.auraSources[1])
        assert.is_nil(wow.state.units.raid2.auras, "out of range: not reached")
        assert.are.same({ 23028 }, wow.state.units.raid4.auras, "another subgroup: reached all the same")
    end)

    it("fails with no reagent, also when it runs out while the server answers", function()
        boot({})
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        assert.is_truthy(wow.casts[1].failed)
        assert.are.equal(0, #wow.landed)
        boot()
        wow.state.castLatency = 1
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        wow.state.items[17020] = 0
        wow.advance(2)
        assert.are.equal(0, #wow.landed)
        assert.are.equal(0, wow.state.items[17020])
    end)

    it("answers the usable check for a group version from its reagent, Reagent Economy and "
        .. "state.usableIgnoresReagents, and casts to match (white, #611, #613)", function()
        local AB = 23028
        -- A reagent: castable, and the cast uses it.
        boot()
        assert.are.same({ true, false }, { C_Spell.IsSpellUsable(AB) })
        assert.are.same({ true, false }, { IsUsableSpell("Arcane Brilliance") })
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        assert.is_nil(wow.casts[1].failed)
        assert.are.equal(0, wow.state.items[17020])
        -- None: not castable, and not for want of power; the cast fails.
        assert.are.same({ false, false }, { C_Spell.IsSpellUsable(AB) })
        assert.are.same({ false, false }, { IsUsableSpell("Arcane Brilliance") })
        boot({})
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        assert.are.equal("Missing reagent", wow.casts[1].failed)
        -- Reagent Economy: castable with none, lands, and uses none,
        -- also with some in the bags, also once the server has answered.
        boot({})
        wow.state.reagentFree = true
        assert.are.same({ true, false }, { C_Spell.IsSpellUsable(AB) })
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        assert.is_nil(wow.casts[1].failed)
        assert.are.same({ AB }, wow.state.units.raid1.auras)
        assert.is_nil(wow.state.items[17020])
        boot({ [17020] = 2 })
        wow.state.reagentFree, wow.state.castLatency = true, 1
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        wow.advance(2)
        assert.are.same({ AB }, wow.state.units.raid1.auras)
        assert.are.equal(2, wow.state.items[17020])
        -- The other reading (#613): the check says yes with none, and the
        -- cast then fails for want of the reagent.
        boot({})
        wow.state.usableIgnoresReagents = true
        assert.are.same({ true, false }, { C_Spell.IsSpellUsable(AB) })
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        assert.are.equal("Missing reagent", wow.casts[1].failed)
        assert.is_nil(wow.state.units.raid1.auras)
        -- No reagent and short of mana: the missing reagent answers first.
        boot({})
        wow.state.unusable["Arcane Brilliance"] = "power"
        assert.are.same({ false, false }, { C_Spell.IsSpellUsable(AB) })
        wow.state.reagentFree = true
        assert.are.same({ false, true }, { C_Spell.IsSpellUsable(AB) })
    end)

    it("flags you for a covered player who is flagged, whoever the target is", function()
        boot()
        wow.state.units.raid3.pvp = true
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        assert.is_true(wow.state.pvp)
        assert.are.same({ "Ann-Vale", "Cid-Rock" }, wow.flaggedBy)
    end)

    it("shows the buff only after state.auraDelay", function()
        boot()
        wow.state.auraDelay = 2
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        assert.is_nil(wow.state.units.raid1.auras)
        wow.advance(2)
        assert.are.same({ 23028 }, wow.state.units.raid1.auras)
    end)

    it("makes the buff last state.groupBuffSeconds, an hour by default", function()
        boot()
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        assert.are.equal(3600, wow.state.units.raid1.auraDurations[1])
        boot()
        wow.state.groupBuffSeconds = 30
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        assert.are.equal(30, wow.state.units.raid1.auraDurations[1])
        assert.is_false(wow.auraExpired(wow.state.units.raid1, 1))
        wow.advance(31)
        assert.is_true(wow.auraExpired(wow.state.units.raid1, 1))
        assert.is_nil(C_UnitAuras.GetAuraDataByIndex("raid1", 1), "gone from the aura list")
    end)

    it("covers you through your own raid slot, whatever its subgroup (#611)", function()
        boot()
        wow.addUnit("raid5", wow.state.units.player)
        wow.state.units.player.subgroup = 2
        wow.state.playerAuras = { { isHelpful = true, spellId = 10938, sourceUnit = "player", auraInstanceID = 1 } }
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        local record = wow.casts[1]
        assert.are.same({ "Ann-Vale", "Bo-Fern", "Cid-Rock", "Dot-Moss", "Me" }, record.covered)
        assert.are.same({ 10938 }, record.before.Me, "what you wore, from your own buffs")
        assert.are.same({ "player" }, record.beforeSources.Me)
        local worn = C_UnitAuras.GetAuraDataByIndex("player", 2)
        assert.are.equal(23028, worn.spellId, "and now you wear it")
        assert.are.same({}, wow.flaggedBy)
        wow.state.units.player.subgroup = 1
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        local found = false
        for _, id in ipairs(wow.casts[2].covered) do found = found or id == "Me" end
        assert.is_true(found, "another subgroup covers you too")
    end)

    it("covers the target's class for a Greater Blessing, and uses a Symbol of Kings", function()
        wow.boot({ before = function(state)
            state.class = "PALADIN"
            state.knownSpells = { [25898] = true }
            state.items = { [wow.ITEM.symbolOfKings] = 2 }
        end })
        wow.setGroup("raid", { "Ann-Vale", "Bo-Fern", "Cid-Rock", "Dot-Moss" })
        for i, class in ipairs({ "WARRIOR", "MAGE", "WARRIOR", "WARRIOR" }) do
            wow.state.units["raid" .. i].class = class
        end
        wow.state.units.raid4.outOfRange = true
        wow.state.units.raid1.subgroup = 5 -- the subgroup doesn't matter to a class cast
        cast("/targetexact Ann Vale\n/cast [help,nodead] Greater Blessing of Kings")
        local record = wow.casts[1]
        assert.are.same({ "Ann-Vale", "Cid-Rock" }, record.covered, "warriors in range, whatever their subgroup")
        assert.are.equal(1, wow.state.items[wow.ITEM.symbolOfKings])
        assert.are.same({ 25898 }, wow.state.units.raid3.auras)
        assert.is_nil(wow.state.units.raid2.auras, "the mage isn't covered")
    end)

    it("covers you in a Greater Blessing when your class is the target's", function()
        wow.boot({ before = function(state)
            state.class = "PALADIN"
            state.knownSpells = { [25898] = true }
            state.items = { [wow.ITEM.symbolOfKings] = 2 }
        end })
        wow.setGroup("party", { "Ann-Vale" })
        wow.state.units.party1.class = "PALADIN"
        cast("/targetexact Ann Vale\n/cast [help,nodead] Greater Blessing of Kings")
        assert.are.same({ "Ann-Vale", "Me" }, wow.casts[1].covered)
        wow.state.units.party1.class = "WARRIOR"
        cast("/targetexact Ann Vale\n/cast [help,nodead] Greater Blessing of Kings")
        assert.are.same({ "Ann-Vale" }, wow.casts[2].covered)
    end)

    it("doesn't touch a unit that left the group before a slow answer", function()
        boot()
        wow.state.castLatency = 1
        cast("/targetexact Ann Vale\n/cast [help,nodead] Arcane Brilliance")
        wow.setGroup(nil, {})
        wow.advance(2)
        assert.are.same({}, wow.errors)
    end)
end)

describe("The simulated client's frame sizes and line heights (#270)", function()
    before_each(function() wow.boot() end)

    local function secure() return _G.CreateFrame("Button", nil, _G.UIParent, "SecureActionButtonTemplate") end
    local function plain() return _G.CreateFrame("Frame", nil, _G.UIParent) end
    local SETTERS = {
        SetSize = function(f) f:SetSize(100, 60) end,
        SetWidth = function(f) f:SetWidth(100) end,
        SetHeight = function(f) f:SetHeight(60) end,
    }

    it("refuses each size change to a protected frame in combat (black)", function()
        local frame = secure()
        wow.enterCombat()
        for name, set in pairs(SETTERS) do
            assert.has_error(function() set(frame) end, name .. " on a protected frame in combat", name)
        end
        wow.leaveCombat()
    end)

    it("allows them out of combat, and on a frame that isn't protected in combat (white)", function()
        local frame, other = secure(), plain()
        for name, set in pairs(SETTERS) do
            assert.has_no.errors(function() set(frame) end, name)
        end
        wow.enterCombat()
        for name, set in pairs(SETTERS) do
            assert.has_no.errors(function() set(other) end, name)
        end
        wow.leaveCombat()
    end)

    it("reads back the height SetHeight or SetSize set, and 0 before either (white)", function()
        local frame = plain()
        assert.are.equal(0, frame:GetHeight())
        frame:SetHeight(37)
        assert.are.equal(37, frame:GetHeight())
        frame:SetSize(10, 52)
        assert.are.equal(52, frame:GetHeight())
        assert.are.equal(10, frame:GetWidth())
    end)

    it("gives every font with a width a line height, at least as tall as the font is wide (white)", function()
        for font, width in pairs(wow.CHAR_WIDTH) do
            assert.is_number(wow.LINE_HEIGHT[font], font)
            assert.is_true(wow.LINE_HEIGHT[font] >= width, font)
        end
    end)
end)

describe("The simulated client's party1..4 in a raid (#322)", function()
    local function raid()
        wow.boot()
        wow.setGroup("raid", { "Ann-Vale", "Bo-Fern", "Cid-Rock", "Dot-Moss", "Eve-Hill" })
    end

    it("are the other members of your own subgroup, the same units as their raid slots (white)", function()
        raid()
        wow.state.units.raid2.subgroup = 2
        wow.state.units.raid4.subgroup = 2
        local names = {}
        for n = 1, 4 do
            local u = wow.state.units["party" .. n]
            names[n] = u and u.id or false
        end
        assert.are.same({ "Ann-Vale", "Cid-Rock", "Eve-Hill", false }, names)
        assert.is_true(_G.UnitIsUnit("party1", "raid1"))
        assert.is_true(_G.UnitExists("party3"))
        assert.is_false(_G.UnitExists("party4"))
        assert.is_false(_G.UnitIsUnit("party1", "player"))
    end)

    it("follow a member who changes subgroup, and your own subgroup (white)", function()
        raid()
        wow.state.units.raid1.subgroup = 2
        assert.are.equal("Bo-Fern", wow.state.units.party1.id)
        wow.state.units.player.subgroup = 2
        assert.are.equal("Ann-Vale", wow.state.units.party1.id)
        assert.is_nil(wow.state.units.party2)
    end)

    it("don't exist in a party's own sense, or with no group (black)", function()
        wow.boot()
        assert.is_nil(wow.state.units.party1)
        wow.setGroup("party", { "Ann-Vale" })
        assert.are.equal("Ann-Vale", wow.state.units.party1.id)
        assert.is_nil(wow.state.units.party2)
        wow.setGroup("raid", {})
        assert.is_nil(wow.state.units.party1)
    end)

    it("are never keys of state.units, so a walk of it sees each member once (black)", function()
        raid()
        for token in pairs(wow.state.units) do assert.is_nil(token:find("^party")) end
    end)
end)

describe("The simulated client's unreadable IsInRaid and IsInGroup (#322)", function()
    it("answer secrets only when their flag is set (white)", function()
        wow.boot()
        wow.setGroup("raid", { "Ann-Vale" })
        assert.is_false(_G.issecretvalue(_G.IsInRaid()))
        assert.is_false(_G.issecretvalue(_G.IsInGroup()))
        assert.is_true(_G.IsInRaid())
        wow.state.inRaidUnreadable = true
        assert.is_true(_G.issecretvalue(_G.IsInRaid()))
        assert.is_false(_G.issecretvalue(_G.IsInGroup()))
        wow.state.inRaidUnreadable = nil
        wow.state.inGroupUnreadable = true
        assert.is_true(_G.issecretvalue(_G.IsInGroup()))
        assert.is_true(_G.issecretvalue(_G.IsInGroup(_G.LE_PARTY_CATEGORY_HOME)))
        assert.is_false(_G.issecretvalue(_G.IsInRaid()))
    end)
end)

describe("The simulated client's Button:Click (#285)", function()
    before_each(function() wow.boot() end)

    it("runs PreClick, OnClick and PostClick in that order, down false by default (white)", function()
        local button = CreateFrame("Button", nil, UIParent)
        local seen = {}
        for _, name in ipairs({ "PreClick", "OnClick", "PostClick" }) do
            button:SetScript(name, function(_, mouseButton, down)
                seen[#seen + 1] = { name, mouseButton, down }
            end)
        end
        button:Click()
        button:Click("RightButton", true)
        assert.are.same({
            { "PreClick", "LeftButton", false }, { "OnClick", "LeftButton", false },
            { "PostClick", "LeftButton", false },
            { "PreClick", "RightButton", true }, { "OnClick", "RightButton", true },
            { "PostClick", "RightButton", true },
        }, seen)
    end)

    it("takes down as true only for true, and is no hardware event (white)", function()
        local button = CreateFrame("Button", nil, UIParent)
        local downs, hardware = {}, {}
        button:SetScript("PreClick", function(_, _, down)
            downs[#downs + 1] = down
            hardware[#hardware + 1] = wow.hardware
        end)
        button:Click("LeftButton", 1)
        button:Click("LeftButton", false)
        assert.are.same({ false, false }, downs)
        assert.are.same({ false, false }, hardware)
    end)

    it("runs nothing on a disabled button, and doesn't mind a button with no scripts (black)", function()
        local button = CreateFrame("Button", nil, UIParent)
        local ran = 0
        button:SetScript("PreClick", function() ran = ran + 1 end)
        button:SetEnabled(false)
        button:Click()
        assert.are.equal(0, ran)
        local bare = CreateFrame("Button", nil, UIParent)
        assert.has_no.errors(function() bare:Click("LeftButton", true) end)
    end)
end)

describe("The simulated client's fidelity fixes (#255, #260, #265, #296)", function()
    local function bootRaid(opts)
        wow.boot({ before = function(state)
            state.class = "MAGE"
            state.knownSpells = { [10157] = true }
        end })
        wow.setGroup("raid", { "Ann-Vale", "Bo-Fern" }, false, opts)
    end

    local function raidSlotsOfPlayer()
        local found = {}
        for n = 1, 40 do
            if _G.UnitExists("raid" .. n) and _G.UnitIsUnit("raid" .. n, "player") then found[#found + 1] = n end
        end
        return found
    end

    describe("your own raid slot (#255)", function()
        it("setGroup gives you exactly one raid slot, with your subgroup, name and class (white)", function()
            bootRaid()
            assert.are.same({ 3 }, raidSlotsOfPlayer())
            assert.are.equal(3, _G.GetNumGroupMembers())
            local name, _, subgroup = _G.GetRaidRosterInfo(3)
            assert.are.equal("Me", name)
            assert.are.equal(1, subgroup, "subgroup 1 unless the spec sets one")
            assert.are.equal("MAGE", select(2, _G.UnitClass("raid3")), "your class, as state.class has it")
            wow.state.units.player.subgroup = 4
            assert.are.equal(4, select(3, _G.GetRaidRosterInfo(3)))
        end)

        it("an instance group in raid slots has your slot too, and a party never does (white)", function()
            wow.boot()
            wow.setGroup("instance", { "Ann-Vale", "Bo-Fern" }, true)
            assert.are.same({ 3 }, raidSlotsOfPlayer())
            wow.setGroup("party", { "Ann-Vale", "Bo-Fern" })
            assert.are.same({}, raidSlotsOfPlayer())
            assert.is_nil(wow.state.units.party3)
            wow.setGroup(nil, {})
            assert.are.same({}, raidSlotsOfPlayer())
        end)

        it("opts.noPlayer leaves the slot out, and a new group drops the old slot (black)", function()
            bootRaid({ noPlayer = true })
            assert.are.same({}, raidSlotsOfPlayer())
            assert.is_nil(_G.GetRaidRosterInfo(3))
            bootRaid()
            wow.setGroup("raid", { "Ann-Vale" })
            assert.are.same({ 2 }, raidSlotsOfPlayer())
            assert.is_nil(wow.state.units.raid3)
        end)
    end)

    describe("casts on members out of sight or range (#260)", function()
        local function castOn(who)
            wow.state.units.player.target = nil
            wow.runMacro("/targetexact " .. who .. "\n/cast [help,nodead] Arcane Intellect")
        end

        it("a cast on a hidden member fails with the line of sight error, and nobody gets the buff (white)", function()
            bootRaid()
            wow.state.knownSpells[1459] = true
            local errors = {}
            local frame = CreateFrame("Frame")
            frame:RegisterEvent("UI_ERROR_MESSAGE")
            frame:SetScript("OnEvent", function(_, _, _, msg) errors[#errors + 1] = msg end)
            wow.zoneOut("raid1")
            castOn("Ann Vale")
            assert.are.same({ wow.LINE_OF_SIGHT_ERROR }, errors)
            assert.are.equal(wow.LINE_OF_SIGHT_ERROR, wow.casts[1].failed)
            assert.are.equal(0, #wow.landed)
        end)

        it("a cast on an out of range member fails with the out of range error (white)", function()
            bootRaid()
            wow.state.knownSpells[1459] = true
            wow.state.units.raid1.outOfRange = true
            castOn("Ann Vale")
            assert.are.equal(wow.OUT_OF_RANGE_ERROR, wow.casts[1].failed)
            assert.are.equal(0, #wow.landed)
            wow.state.units.raid1.outOfRange = nil
            castOn("Ann Vale")
            assert.is_nil(wow.casts[2].failed, "in reach again, it lands")
        end)

        it("a cast on yourself is never out of range, and an explicit castFailure still wins (black)", function()
            bootRaid()
            wow.state.knownSpells[1459] = true
            wow.state.units.player.outOfRange = true
            wow.runMacro("/cast [@player,nodead] Arcane Intellect")
            assert.is_nil(wow.casts[1].failed)
            wow.state.units.raid2.outOfRange = true
            wow.state.castFailures["Bo-Fern"] = "Interrupted"
            castOn("Bo Fern")
            assert.are.equal("Interrupted", wow.casts[2].failed)
        end)

        it("a cast on a member the spell can't reach (outOfSpellRange) is refused too (white)", function()
            bootRaid()
            wow.state.knownSpells[1459] = true
            wow.state.units.raid1.outOfSpellRange = true
            castOn("Ann Vale")
            assert.are.equal(wow.OUT_OF_RANGE_ERROR, wow.casts[1].failed)
            assert.are.equal(0, #wow.landed)
        end)

        it("the spell range check never says true for a zoned out member, and false for one out of range (white)", function()
            bootRaid()
            assert.is_true(C_Spell.IsSpellInRange(10157, "raid1"))
            wow.zoneOut("raid1")
            assert.is_not_true(C_Spell.IsSpellInRange(10157, "raid1"))
            wow.zoneIn("raid1")
            assert.is_true(C_Spell.IsSpellInRange(10157, "raid1"))
            wow.state.units.raid1.outOfRange = true
            assert.is_false(C_Spell.IsSpellInRange(10157, "raid1"))
        end)
    end)

    describe("fonts are objects (#265)", function()
        it("GetFontObject gives a Font object whose name is the font set, by name or by object (white)", function()
            wow.boot()
            local line = CreateFrame("Frame"):CreateFontString(nil, "OVERLAY", "GameFontNormal")
            line:SetFontObject("GameFontNormalSmall")
            local font = line:GetFontObject()
            assert.is_table(font)
            assert.are.equal("GameFontNormalSmall", font:GetName())
            local other = CreateFrame("Frame"):CreateFontString(nil, "OVERLAY", "GameFontNormal")
            other:SetFontObject(font)
            assert.are.equal("GameFontNormalSmall", other:GetFontObject():GetName())
            assert.are.equal(font, other:GetFontObject(), "one object per font")
        end)

        it("an unknown font name, or something that isn't a font, is an error (black)", function()
            wow.boot()
            local line = CreateFrame("Frame"):CreateFontString(nil, "OVERLAY", "GameFontNormal")
            assert.has_error(function() line:SetFontObject("NoSuchFont") end)
            assert.has_error(function() line:SetFontObject(nil) end)
            assert.has_error(function() line:SetFontObject({}) end)
            assert.are.equal("GameFontNormal", line:GetFontObject():GetName(), "the old font stays")
        end)
    end)

    describe("reloadInPlace drops the addon's timers (#296)", function()
        it("a timer scheduled before the reload never fires after it, and one scheduled after does (white)", function()
            wow.boot()
            local fired = {}
            C_Timer.After(5, function() fired[#fired + 1] = "before" end)
            wow.reloadInPlace()
            C_Timer.After(5, function() fired[#fired + 1] = "after" end)
            wow.advance(60)
            assert.are.same({ "after" }, fired)
        end)

        it("keepTimers leaves the addon's timers, and a full raid of 40 has no slot for you (black)", function()
            wow.boot()
            local fired = 0
            C_Timer.After(5, function() fired = fired + 1 end)
            wow.reloadInPlace(false, { keepTimers = true })
            wow.advance(10)
            assert.are.equal(1, fired)
            local names = {}
            for i = 1, 40 do names[i] = "P" .. i .. "-Realm" end
            wow.setGroup("raid", names)
            assert.is_nil(wow.state.units.raid41)
        end)

        it("the game's replies (an echoed addon message, a queued roster update) survive a reload (black)", function()
            wow.boot()
            local heard = { addon = 0, roster = 0 }
            local frame = CreateFrame("Frame")
            frame:RegisterEvent("CHAT_MSG_ADDON")
            frame:RegisterEvent("GUILD_ROSTER_UPDATE")
            frame:SetScript("OnEvent", function(_, event)
                if event == "CHAT_MSG_ADDON" then heard.addon = heard.addon + 1 else heard.roster = heard.roster + 1 end
            end)
            C_ChatInfo.RegisterAddonMessagePrefix("FFTEST")
            C_ChatInfo.SendAddonMessage("FFTEST", "hi", "GUILD")
            wow.queueRosterUpdate({ "Ann-Vale" }, 3)
            wow.reloadInPlace()
            wow.advance(60)
            assert.are.equal(1, heard.addon, "the echo still arrives")
            assert.are.equal(1, heard.roster, "the queued roster update still arrives")
        end)

        it("the game's own timers (a refilling breath bar) survive a reload (black)", function()
            wow.boot()
            wow.dive()
            wow.surface()
            local before = #wow.timers
            assert.is_true(before > 0)
            wow.reloadInPlace(true)
            assert.are.equal(before, #wow.timers)
            wow.advance(wow.BREATH_REFILL_SECONDS + 1)
            assert.is_nil(wow.state.breath)
        end)
    end)
end)

describe("The simulated client's self-buffs (#44)", function()
    local HAWK, MONKEY, DEVOTION, ICE, MAGE_ARMOR, INNER_FIRE = 25296, 13163, 10293, 10220, 22783, 10952
    before_each(function()
        wow.boot({ before = function(state)
            state.knownSpells = { [HAWK] = true, [MONKEY] = true, [DEVOTION] = true, [ICE] = true,
                [MAGE_ARMOR] = true, [INNER_FIRE] = true }
        end })
    end)

    local function mine()
        local out = {}
        for _, a in ipairs(wow.state.playerAuras) do out[#out + 1] = a.spellId end
        return out
    end

    it("answers what you're doing from its state, and as secrets when asked (white)", function()
        assert.is_false(_G.IsMounted())
        assert.is_false(_G.UnitOnTaxi("player"))
        assert.are.equal(0, _G.GetShapeshiftForm())
        assert.are.equal("MANA", select(2, _G.UnitPowerType("player")))
        wow.state.mounted, wow.state.onTaxi, wow.state.form, wow.state.powerType = true, true, 1, "RAGE"
        assert.is_true(_G.IsMounted())
        assert.is_true(_G.UnitOnTaxi("player"))
        assert.are.equal(1, _G.GetShapeshiftForm())
        assert.are.same({ 1, "RAGE" }, { _G.UnitPowerType("player") })
        wow.state.selfSecrets = { mounted = true, taxi = true, form = true, power = true }
        assert.is_true(_G.issecretvalue(_G.IsMounted()))
        assert.is_true(_G.issecretvalue(_G.UnitOnTaxi("player")))
        assert.is_true(_G.issecretvalue(_G.GetShapeshiftForm()))
        assert.is_true(_G.issecretvalue(select(2, _G.UnitPowerType("player"))))
    end)

    it("answers the usable check by ID or known name, from state.unusable (white)", function()
        assert.are.same({ true, false }, { _G.C_Spell.IsSpellUsable(INNER_FIRE) })
        assert.are.same({ true, false }, { _G.IsUsableSpell("Inner Fire") })
        wow.state.unusable["Inner Fire"] = "power"
        assert.are.same({ false, true }, { _G.C_Spell.IsSpellUsable(INNER_FIRE) })
        wow.state.unusable["Inner Fire"] = "other"
        assert.are.same({ false, false }, { _G.C_Spell.IsSpellUsable(INNER_FIRE) })
        assert.are.same({ false, false }, { _G.C_Spell.IsSpellUsable(10220 + 1) }, "a spell nobody knows")
        wow.state.selfSecrets.usable = true
        assert.is_true(_G.issecretvalue(_G.C_Spell.IsSpellUsable(INNER_FIRE)))
    end)

    it("fails the cast of a spell the game says can't be cast now (white)", function()
        wow.state.unusable["Inner Fire"] = "power"
        wow.runMacro("/cast [@player,nodead] Inner Fire")
        assert.are.equal("Not enough mana", wow.casts[#wow.casts].failed)
        assert.are.same({}, mine())
    end)

    it("puts a self-buff on you, from you, replacing others of its family (white)", function()
        wow.runMacro("/cast [@player,nodead] Ice Armor")
        assert.are.same({ ICE }, mine())
        assert.are.equal("player", wow.state.playerAuras[1].sourceUnit)
        assert.are.equal(wow.now + 1800, wow.state.playerAuras[1].expirationTime)
        wow.runMacro("/cast [@player,nodead] Mage Armor")
        assert.are.same({ MAGE_ARMOR }, mine())
        wow.runMacro("/cast [@player,nodead] Inner Fire")
        assert.are.same({ MAGE_ARMOR, INNER_FIRE }, mine())
    end)

    it("a toggle never runs out; \"!\" casts nothing while it's on, and without it the cast switches it off (white)",
        function()
        wow.runMacro("/cast [@player,nodead] !Aspect of the Hawk")
        assert.are.same({ HAWK }, mine())
        assert.are.equal(0, wow.state.playerAuras[1].expirationTime)
        local casts = #wow.casts
        wow.runMacro("/cast [@player,nodead] !Aspect of the Hawk")
        assert.are.equal(casts, #wow.casts)
        assert.are.same({ HAWK }, mine())
        wow.runMacro("/cast [@player,nodead] !Aspect of the Monkey")
        assert.are.same({ MONKEY }, mine(), "one Aspect at a time")
        wow.runMacro("/cast [@player,nodead] Aspect of the Monkey")
        assert.is_true(wow.casts[#wow.casts].toggledOff)
        assert.are.same({}, mine())
    end)

    it("shows the aura only after the server's answer, and later still with state.auraDelay (white)", function()
        wow.state.auraDelay = 2
        wow.runMacro("/cast [@player,nodead] Inner Fire")
        assert.are.same({}, mine())
        wow.advance(2)
        assert.are.same({ INNER_FIRE }, mine())
    end)

    it("drops your own buff past its time only when state.expirePlayerAuras is set (white)", function()
        wow.runMacro("/cast [@player,nodead] Inner Fire")
        wow.advance(601)
        assert.is_not_nil(_G.C_UnitAuras.GetAuraDataByIndex("player", 1, "HELPFUL"))
        wow.state.expirePlayerAuras = true
        assert.is_nil(_G.C_UnitAuras.GetAuraDataByIndex("player", 1, "HELPFUL"))
    end)
end)

describe("The simulated client's chat from players (#40)", function()
    it("fires a whisper and a /say with the game's argument list, text then sender", function()
        wow.boot()
        local seen = {}
        local frame = CreateFrame("Frame")
        frame:RegisterEvent("CHAT_MSG_WHISPER")
        frame:RegisterEvent("CHAT_MSG_SAY")
        frame:SetScript("OnEvent", function(_, event, ...)
            seen[#seen + 1] = { event = event, n = select("#", ...), text = (...), sender = select(2, ...),
                sender2 = select(5, ...) }
        end)
        wow.whisper("mark pls", "Bob-Stone")
        wow.say("int pls", "Ann-Vale")
        assert.are.equal(2, #seen)
        assert.are.same({ event = "CHAT_MSG_WHISPER", n = 17, text = "mark pls", sender = "Bob-Stone",
            sender2 = "Bob-Stone" }, seen[1])
        assert.are.same({ event = "CHAT_MSG_SAY", n = 17, text = "int pls", sender = "Ann-Vale",
            sender2 = "Ann-Vale" }, seen[2])
    end)

    it("fires party chat, from the leader as CHAT_MSG_PARTY_LEADER", function()
        wow.boot()
        local seen = {}
        local frame = CreateFrame("Frame")
        frame:RegisterEvent("CHAT_MSG_PARTY")
        frame:RegisterEvent("CHAT_MSG_PARTY_LEADER")
        frame:SetScript("OnEvent", function(_, event, ...) seen[#seen + 1] = { event, (...), (select(2, ...)) } end)
        wow.party("fort pls", "Ann-Vale")
        wow.party("int pls", "Bob-Stone", true)
        assert.are.same({ { "CHAT_MSG_PARTY", "fort pls", "Ann-Vale" },
            { "CHAT_MSG_PARTY_LEADER", "int pls", "Bob-Stone" } }, seen)
    end)

    it("reaches only frames registered for the event", function()
        wow.boot()
        local count = 0
        local frame = CreateFrame("Frame")
        frame:RegisterEvent("CHAT_MSG_SAY")
        frame:SetScript("OnEvent", function() count = count + 1 end)
        wow.whisper("mark pls", "Bob-Stone")
        assert.are.equal(0, count)
        wow.say("mark pls", "Bob-Stone")
        assert.are.equal(1, count)
        frame:UnregisterEvent("CHAT_MSG_SAY")
        wow.say("mark pls", "Bob-Stone")
        assert.are.equal(1, count)
    end)

    describe("weapon buffs (#45)", function()
        before_each(function() wow.boot() end)

        it("gives four values a slot, false first where bare, as the owner's dump did", function()
            local bare = { _G.GetWeaponEnchantInfo() }
            assert.is_false(bare[1])
            assert.is_false(bare[5])
            assert.is_false(bare[9])
            wow.enchant(17, 19, 60)
            local off = { _G.GetWeaponEnchantInfo() }
            assert.is_false(off[1], "the main hand still bare")
            assert.is_true(off[5])
            assert.are.equal(60000, off[6])
            assert.are.equal(19, off[8])
            assert.is_false(off[9])
        end)

        it("keeps two layers a hand where they share it, and lists each, the imbue first (#619)", function()
            wow.enchant(16, 1643, 60) -- a sharpening stone
            wow.enchant(16, 1664, 30) -- Rockbiter: shares the hand with it
            local list = _G.C_Item.GetWeaponEnchantInfo(0)
            assert.are.equal(2, #list)
            assert.are.same({ hasEnchant = true, enchantType = 3, timeLeft = 30000, charges = 0, enchantID = 1664,
                enchantIconID = 134400 }, list[1])
            assert.are.same({ 2, 1643 }, { list[2].enchantType, list[2].enchantID })
            assert.are.same({}, _G.C_Item.GetWeaponEnchantInfo(1), "the off hand bare")
            local old = { _G.GetWeaponEnchantInfo() }
            assert.are.equal(1664, old[4], "the old reading: one a hand, the imbue first")
            wow.enchant(16, 2629, 60) -- mana oil replaces the stone, and shares the hand with the imbue (#620)
            assert.are.same({ 1664, 2629 }, { wow.enchantOn(16, "imbue").id, wow.enchantOn(16, "stone").id })
            wow.enchant(16, 2630, 60) -- a poison replaces the imbue, and shares it with the oil
            assert.are.same({ 2630, 2629 }, { wow.enchantOn(16, "imbue").id, wow.enchantOn(16, "stone").id })
            -- The other reading: only the pairs Blizzard names share a hand.
            wow.state.unnamedReplace = true
            wow.enchant(16, 2629, 60)
            assert.are.equal(2629, wow.enchantOn(16, "stone").id)
            assert.is_nil(wow.enchantOn(16, "imbue"), "mana oil took the poison off")
            wow.enchant(16, 2630, 60)
            assert.is_nil(wow.enchantOn(16, "stone"), "and the poison the mana oil")
            wow.enchant(16, 1703, 60) -- a weightstone and a poison: a named pair
            assert.are.same({ 2630, 1703 }, { wow.enchantOn(16, "imbue").id, wow.enchantOn(16, "stone").id })
            wow.state.unnamedReplace = nil
            wow.enchant(16, 9999, 60) -- one the client here doesn't know shares it with nothing
            assert.is_nil(wow.enchantOn(16, "imbue"))
            wow.enchant(16, 1703, 60)
            wow.enchant(16, 2630, 60)
            wow.state.weaponSecrets.enchantList = true
            assert.is_true(_G.issecretvalue(_G.C_Item.GetWeaponEnchantInfo(0)))
        end)

        it("says when a weapon's enchants change, and tells one weapon from another of its kind (#620)", function()
            local heard, frame = {}, _G.CreateFrame("Frame")
            frame:RegisterEvent("WEAPON_ENCHANT_CHANGED")
            frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
            frame:RegisterEvent("WEAPON_SLOT_CHANGED")
            frame:SetScript("OnEvent", function(_, event) heard[#heard + 1] = event end)
            local function guid() return _G.C_Item.GetItemGUID(_G.ItemLocation:CreateFromEquipmentSlot(16)) end
            wow.enchant(16, 1643, 60)
            wow.enchant(16, 2630, 60)
            local first = guid()
            wow.unenchant(16, "imbue")
            assert.is_nil(wow.enchantOn(16, "imbue"))
            assert.are.equal(1643, wow.enchantOn(16, "stone").id)
            assert.are.equal(first, guid(), "the same weapon")
            wow.equip(16, wow.GEAR.sword, { imbue = 2630 })
            assert.are.equal(2630, wow.enchantOn(16, "imbue").id)
            assert.is_nil(wow.enchantOn(16, "stone"), "what was on the old one went with it")
            assert.are_not.equal(first, guid())
            assert.are.same({ "WEAPON_ENCHANT_CHANGED", "WEAPON_ENCHANT_CHANGED", "WEAPON_ENCHANT_CHANGED",
                "PLAYER_EQUIPMENT_CHANGED", "WEAPON_SLOT_CHANGED", "WEAPON_ENCHANT_CHANGED" }, heard)
            local copy = wow.state.weaponCopy[16]
            local second = guid()
            wow.state.swapFiresSlotOnly = true
            wow.equip(16, nil)
            wow.equip(16, wow.GEAR.sword, { copy = copy })
            assert.are.equal(second, guid(), "that very weapon put back on")
            assert.are.same({ "WEAPON_SLOT_CHANGED", "PLAYER_EQUIPMENT_CHANGED", "WEAPON_SLOT_CHANGED" },
                { heard[#heard - 2], heard[#heard - 1], heard[#heard] }, "no enchant event")
            wow.state.weaponSecrets.guid = true
            assert.is_true(_G.issecretvalue(guid()))
            wow.equip(16, nil)
            assert.is_false((pcall(guid)), "an empty hand has none")
        end)

        it("makes a stone with a warlock's Create spell, unless the game says it can't be cast (#619)", function()
            wow.state.knownSpells[17953] = true
            wow.runMacro("/cast Create Firestone")
            assert.are.equal(1, wow.state.items[wow.WEAPON.majorFirestone])
            assert.are.equal(1, #wow.created)
            wow.state.unusable["Create Firestone"] = "other"
            wow.runMacro("/cast Create Firestone")
            assert.are.equal(1, wow.state.items[wow.WEAPON.majorFirestone])
            wow.state.equipped[16] = wow.GEAR.sword
            wow.runMacro("/use item:13701\n/use 16")
            assert.are.equal(1825, wow.enchantOn(16, "imbue").id)
            assert.are.equal(0, wow.state.items[wow.WEAPON.majorFirestone])
        end)

        it("puts an item on with /use item then /use 16, and fires a weapon's own Use only with nothing waiting", function()
            wow.state.equipped[16] = wow.GEAR.mace
            wow.state.items[wow.WEAPON.roughWeightstone] = 1
            wow.runMacro("/use item:3239\n/use 16")
            assert.are.equal(19, wow.enchantOn(16).id)
            assert.are.equal(0, wow.state.items[wow.WEAPON.roughWeightstone])
            assert.are.equal(0, #wow.weaponUses)
            wow.state.equipped[16] = wow.GEAR.useSword
            wow.runMacro("/use item:3239\n/use 16")
            assert.are.equal(1, #wow.weaponUses, "none left to use, so the weapon's own Use fired")
        end)

        it("answers IsUsableItem from the item alone, never from how many you carry", function()
            assert.are.equal(0, _G.GetItemCount(wow.WEAPON.brilliantWizardOil), "the case: none carried")
            assert.is_true(_G.IsUsableItem(wow.WEAPON.brilliantWizardOil), "none carried, and still usable")
            assert.is_true(_G.C_Item.IsUsableItem(wow.WEAPON.brilliantWizardOil))
            wow.state.unusableItems[wow.WEAPON.brilliantWizardOil] = true
            assert.is_false(_G.IsUsableItem(wow.WEAPON.brilliantWizardOil))
            wow.state.weaponSecrets.usable = true
            assert.is_true(_G.issecretvalue(_G.IsUsableItem(wow.WEAPON.brilliantWizardOil)))
        end)

        it("refuses a stone on a weapon it doesn't suit, at once", function()
            wow.state.items[wow.WEAPON.roughWeightstone] = 1
            wow.runMacro("/use item:3239\n/use 16")
            assert.is_nil(wow.enchantOn(16), "a weightstone on a sword")
            assert.are.equal(1, wow.state.items[wow.WEAPON.roughWeightstone])
            assert.are.equal(0, #wow.weaponCasts)
        end)

        it("in a druid's form, cancels it with autoUnshift on and refuses with it off", function()
            wow.state.class, wow.state.form = "DRUID", 3
            wow.state.equipped[16] = wow.GEAR.mace
            wow.state.items[wow.WEAPON.roughWeightstone] = 2
            wow.state.cvars.autoUnshift = "0"
            wow.runMacro("/use item:3239\n/use 16")
            assert.are.equal(3, wow.state.form)
            assert.is_nil(wow.enchantOn(16))
            wow.state.cvars.autoUnshift = "1"
            wow.runMacro("/use item:3239\n/use 16")
            assert.are.equal(0, wow.state.form)
            assert.are.equal(1, wow.formsCancelled)
            assert.are.equal(19, wow.enchantOn(16).id)
        end)
    end)
end)

describe("The simulated client's druid forms and button names (#452)", function()
    local events
    before_each(function()
        wow.boot({ before = function(state)
            state.class = "DRUID"
            state.knownSpells = { [MOTW_1] = true, [MOTW] = true }
        end })
        events = 0
        local f = _G.CreateFrame("Frame")
        f:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
        f:SetScript("OnEvent", function() events = events + 1 end)
    end)

    it("setForm changes the form GetShapeshiftForm gives and fires UPDATE_SHAPESHIFT_FORM", function()
        wow.setForm(3)
        assert.are.equal(3, _G.GetShapeshiftForm())
        assert.are.equal(1, events)
        wow.setForm(0)
        assert.are.equal(0, _G.GetShapeshiftForm())
        assert.are.equal(2, events)
    end)

    it("a buff cast in a form, with autoUnshift on, takes the druid out of it and lands", function()
        wow.setForm(1)
        events = 0
        wow.runMacro("/cast [@player,nodead] Mark of the Wild")
        assert.are.equal(0, wow.state.form)
        assert.are.equal(1, wow.formsCancelled)
        assert.are.equal(1, events, "the game's own unshift fires the event")
        assert.are.equal(1, #wow.casts)
        assert.are.equal(MOTW, wow.casts[1].id)
    end)

    it("a buff cast in a form, with autoUnshift off, is refused: still in the form, nothing cast", function()
        wow.setForm(5)
        wow.state.cvars.autoUnshift = "0"
        local errors = {}
        local f = _G.CreateFrame("Frame")
        f:RegisterEvent("UI_ERROR_MESSAGE")
        f:SetScript("OnEvent", function(_, _, _, message) errors[#errors + 1] = message end)
        wow.runMacro("/cast [@player,nodead] Mark of the Wild")
        assert.are.equal(5, wow.state.form)
        assert.are.equal(0, wow.formsCancelled)
        assert.are.equal(0, #wow.casts)
        assert.are.same({ wow.SHAPESHIFT_ERROR }, errors)
    end)

    it("another class's form doesn't stop a cast (a priest's Shadowform)", function()
        wow.state.class = "PRIEST"
        wow.state.form = 1
        wow.state.knownSpells = { [10938] = true }
        wow.runMacro("/cast [@player,nodead] Power Word: Fortitude")
        assert.are.equal(1, wow.state.form)
        assert.are.equal(1, #wow.casts)
    end)

    it("gives a button's attribute suffix as Blizzard's SecureButton_GetButtonSuffix does", function()
        assert.are.equal("1", wow.buttonSuffix("LeftButton"))
        assert.are.equal("2", wow.buttonSuffix("RightButton"))
        assert.are.equal("3", wow.buttonSuffix("MiddleButton"))
        assert.are.equal("5", wow.buttonSuffix("Button5"))
        assert.are.equal("31", wow.buttonSuffix("Button31"))
        assert.are.equal("-BuffModeKey", wow.buttonSuffix("BuffModeKey"))
        assert.are.equal("", wow.buttonSuffix(nil))
        local button = _G.CreateFrame("Button", "WowSpecSecure", nil, "SecureActionButtonTemplate")
        button:SetAttribute("*type1", "macro")
        assert.are.equal("macro", wow.modifiedAttribute(button, "type", "LeftButton"))
        assert.is_nil(wow.modifiedAttribute(button, "type", "BuffModeKey"), "a key's own name finds no click's action")
        button:SetAttribute("*type-BuffModeKey", "macro")
        assert.are.equal("macro", wow.modifiedAttribute(button, "type", "BuffModeKey"))
    end)
end)

describe("The simulated client's form spells (#495)", function()
    local CAT, WOLF = 768, 2645
    local events, errors, sent, landed
    local function listen()
        events, errors, sent, landed = {}, {}, {}, {}
        local f = _G.CreateFrame("Frame")
        f:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
        f:RegisterEvent("UI_ERROR_MESSAGE")
        f:RegisterEvent("UNIT_SPELLCAST_SENT")
        f:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
        f:SetScript("OnEvent", function(_, event, a, b, _, d)
            events[#events + 1] = event
            if event == "UI_ERROR_MESSAGE" then errors[#errors + 1] = b end
            if event == "UNIT_SPELLCAST_SENT" then sent[#sent + 1] = { target = b, id = d } end
            if event == "UNIT_SPELLCAST_SUCCEEDED" then landed[#landed + 1] = a end
        end)
    end
    local function druid()
        wow.boot({ before = function(state)
            state.class = "DRUID"
            state.knownSpells = { [CAT] = true, [MOTW] = true }
        end })
        listen()
    end
    local function shaman()
        wow.boot({ before = function(state)
            state.class = "SHAMAN"
            state.knownSpells = { [WOLF] = true }
        end })
        listen()
    end

    it("/cast !Cat Form shifts a druid in no form into it: sent, the form changes, then it lands", function()
        druid()
        wow.runMacro("/cast !Cat Form")
        assert.are.equal(CAT, wow.state.formSpell)
        assert.are.equal(wow.FORM_STANCE[CAT], _G.GetShapeshiftForm())
        assert.are.same({ "UNIT_SPELLCAST_SENT", "UPDATE_SHAPESHIFT_FORM", "UNIT_SPELLCAST_SUCCEEDED" }, events)
        assert.are.same({ { target = "", id = CAT } }, sent)
        assert.is_true(wow.casts[1].form)
    end)

    it("with formAfterSucceeded, it lands first and the form changes after", function()
        druid()
        wow.state.formAfterSucceeded = true
        wow.runMacro("/cast !Cat Form")
        assert.are.same({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED", "UPDATE_SHAPESHIFT_FORM" }, events)
    end)

    it("with castLatency, the form changes and it lands only that much later", function()
        druid()
        wow.state.castLatency = 2.5
        wow.runMacro("/cast !Cat Form")
        assert.are.same({ "UNIT_SPELLCAST_SENT" }, events)
        assert.are.equal(0, wow.state.form)
        wow.advance(2.5)
        assert.are.equal(CAT, wow.state.formSpell)
        assert.are.equal(1, #landed)
    end)

    it("formCastSeconds delays a form's cast alone, before castLatency", function()
        druid()
        wow.state.castLatency, wow.state.formCastSeconds = 9, 2.5
        wow.runMacro("/cast !Cat Form")
        assert.are.equal(0, wow.state.form)
        wow.advance(2.5)
        assert.are.equal(CAT, wow.state.formSpell)
        assert.are.equal(1, #landed)
    end)

    it("formSentTarget is the target UNIT_SPELLCAST_SENT names", function()
        druid()
        wow.state.formSentTarget = "Ann"
        wow.runMacro("/cast !Cat Form")
        assert.are.equal("Ann", sent[1].target)
    end)

    it("formRefusals refuses at once with the game's text: no cast sent, no form", function()
        druid()
        wow.state.formRefusals = { [CAT] = "Can only use outside." }
        wow.runMacro("/cast !Cat Form")
        assert.are.same({ "Can only use outside." }, errors)
        assert.are.same({ "UI_ERROR_MESSAGE" }, events)
        assert.are.equal(0, #wow.casts)
        assert.are.equal(0, wow.state.form)
    end)

    it("in that form, /cast !Cat Form does nothing; /cast Cat Form takes you out", function()
        druid()
        wow.setForm(wow.FORM_STANCE[CAT], CAT)
        events = {}
        wow.runMacro("/cast !Cat Form")
        assert.are.same({}, events)
        assert.are.equal(CAT, wow.state.formSpell)
        wow.runMacro("/cast Cat Form")
        assert.are.equal(0, wow.state.form)
        assert.are.equal(0, #wow.casts, "leaving a form sends no cast")
    end)

    it("Ghost Wolf: /cast !Ghost Wolf shifts a shaman into it, does nothing in it, and without ! takes them out", function()
        shaman()
        wow.runMacro("/cast !Ghost Wolf")
        assert.is_true(wow.state.ghostWolf)
        assert.are.equal(1, #wow.casts)
        wow.runMacro("/cast !Ghost Wolf")
        assert.is_true(wow.state.ghostWolf)
        assert.are.equal(1, #wow.casts)
        wow.runMacro("/cast Ghost Wolf")
        assert.is_false(wow.state.ghostWolf)
    end)

    it("pressHalf delivers one half of a press, as a hardware event", function()
        druid()
        local b = _G.CreateFrame("Button", "PressHalfTest", _G.UIParent, "SecureActionButtonTemplate")
        b:RegisterForClicks("AnyUp", "AnyDown")
        local halves = {}
        b:SetScript("PreClick", function(_, _, isDown) halves[#halves + 1] = { isDown, wow.hardware } end)
        wow.pressHalf(b, "LeftButton", true)
        wow.pressHalf(b, "LeftButton", false)
        assert.are.same({ { true, true }, { false, true } }, halves)
        assert.is_false(wow.hardware)
    end)
end)

describe("The simulated client's disabled buttons (#562)", function()
    before_each(function()
        wow.boot({ before = function(state)
            state.class = "DRUID"
            state.knownSpells = { [MOTW_1] = true, [MOTW] = true }
        end })
    end)

    local function pressable()
        local b = _G.CreateFrame("Button", "DisabledPressTest", _G.UIParent, "SecureActionButtonTemplate")
        b:RegisterForClicks("AnyUp", "AnyDown")
        b:SetAttribute("type", "macro")
        b:SetAttribute("macrotext", "/cast [@player] Mark of the Wild")
        local ran = {}
        for _, name in ipairs({ "PreClick", "OnClick", "PostClick" }) do
            b:SetScript(name, function() ran[#ran + 1] = name end)
        end
        return b, ran
    end

    it("runs no script and no secure action on press or pressHalf, and an enabled one still does", function()
        local b, ran = pressable()
        local casts = #wow.casts
        wow.press(b, "LeftButton")
        -- Down then up: each half runs the three scripts.
        assert.are.same({ "PreClick", "OnClick", "PostClick", "PreClick", "OnClick", "PostClick" }, ran)
        assert.is_true(#wow.casts > casts, "an enabled button casts")

        for _, off in ipairs({ function() b:SetEnabled(false) end, function() b:Disable() end }) do
            b:Enable()
            off()
            assert.is_false(b:IsEnabled())
            for i = #ran, 1, -1 do ran[i] = nil end
            local before = #wow.casts
            wow.press(b, "LeftButton")
            wow.press(b, "BuffModeKey")
            wow.pressHalf(b, "LeftButton", true)
            wow.pressHalf(b, "LeftButton", false)
            assert.are.same({}, ran)
            assert.are.equal(before, #wow.casts)
            assert.is_false(wow.hardware)
        end
    end)

    it("works again once enabled", function()
        local b, ran = pressable()
        b:SetEnabled(false)
        wow.press(b, "LeftButton")
        assert.are.same({}, ran)
        b:SetEnabled(true)
        wow.press(b, "LeftButton")
        assert.are.equal(6, #ran)
        b:Disable()
        b:Enable()
        for i = #ran, 1, -1 do ran[i] = nil end
        wow.pressHalf(b, "LeftButton", true)
        assert.are.equal(3, #ran)
    end)
end)

describe("The simulated client's form spells and Moonkin Form (#485)", function()
    before_each(function()
        wow.boot({ before = function(state)
            state.class = "DRUID"
            state.knownSpells = { [MOTW_1] = true, [MOTW] = true }
        end })
    end)

    it("GetShapeshiftFormInfo gives the spell of the form you're in, fourth, and nothing for another index", function()
        assert.is_nil(_G.GetShapeshiftFormInfo(1), "in no form")
        wow.setForm(5, wow.MOONKIN_FORM)
        local _, active, castable, spell = _G.GetShapeshiftFormInfo(5)
        assert.are.same({ true, true, 24858 }, { active, castable, spell })
        assert.is_nil(_G.GetShapeshiftFormInfo(1), "another index")
        wow.setForm(2)
        assert.is_nil(select(4, _G.GetShapeshiftFormInfo(2)), "a form with no spell named gives none")
        wow.setForm(0)
        assert.is_nil(_G.GetShapeshiftFormInfo(0))
    end)

    it("GetShapeshiftFormInfo fails with state.formInfoError, and its spell is a secret with selfSecrets.formInfo",
        function()
            wow.setForm(5, wow.MOONKIN_FORM)
            wow.state.formInfoError = true
            assert.is_false((pcall(_G.GetShapeshiftFormInfo, 5)))
            wow.state.formInfoError = nil
            wow.state.selfSecrets.formInfo = true
            assert.is_true(_G.issecretvalue(select(4, _G.GetShapeshiftFormInfo(5))))
        end)

    it("GetShapeshiftFormID gives the form's number from FORM_IDS, state.formId overriding it, nil in none", function()
        assert.is_nil(_G.GetShapeshiftFormID())
        wow.setForm(5, wow.MOONKIN_FORM)
        assert.are.equal(31, _G.GetShapeshiftFormID())
        wow.setForm(1, wow.CAT_FORM)
        assert.are.equal(1, _G.GetShapeshiftFormID())
        wow.setForm(3)
        assert.is_nil(_G.GetShapeshiftFormID(), "a form with no spell named has no number")
        wow.setForm(5, wow.MOONKIN_FORM)
        wow.state.formId = 8
        assert.are.equal(8, _G.GetShapeshiftFormID())
        wow.state.formId = false
        assert.is_nil(_G.GetShapeshiftFormID())
        wow.state.formId = nil
        wow.state.selfSecrets.formId = true
        assert.is_true(_G.issecretvalue(_G.GetShapeshiftFormID()))
    end)

    it("a buff cast in Moonkin Form stays in the form and lands, with autoUnshift on or off", function()
        for _, unshift in ipairs({ "1", "0" }) do
            wow.boot({ before = function(state)
                state.class = "DRUID"
                state.knownSpells = { [MOTW] = true }
            end })
            wow.state.cvars.autoUnshift = unshift
            wow.setForm(5, wow.MOONKIN_FORM)
            wow.runMacro("/cast [@player,nodead] Mark of the Wild")
            assert.are.equal(5, wow.state.form, unshift)
            assert.are.equal(0, wow.formsCancelled, unshift)
            assert.are.equal(1, #wow.casts, unshift)
            assert.is_nil(wow.casts[1].failed, unshift)
        end
    end)

    it("an item's use in Moonkin Form is still stopped: the form is cancelled, or with autoUnshift off refused",
        function()
            wow.state.equipped[16] = wow.GEAR.mace
            wow.state.items[wow.WEAPON.roughWeightstone] = 2
            wow.setForm(5, wow.MOONKIN_FORM)
            wow.runMacro("/use item:3239\n/use 16")
            assert.are.equal(0, wow.state.form, "the game took the druid out of the form")
            assert.are.equal(1, wow.formsCancelled)
            wow.setForm(5, wow.MOONKIN_FORM)
            wow.state.cvars.autoUnshift = "0"
            wow.runMacro("/use item:3239\n/use 16")
            assert.are.equal(5, wow.state.form, "refused: still in the form")
            assert.are.equal(1, wow.formsCancelled)
            assert.are.equal(1, wow.state.items[wow.WEAPON.roughWeightstone], "only the first went on")
        end)

    it("a buff cast in another form with Moonkin's number but not its spell still unshifts", function()
        wow.setForm(1, wow.CAT_FORM)
        wow.state.formId = 31
        wow.runMacro("/cast [@player,nodead] Mark of the Wild")
        assert.are.equal(0, wow.state.form)
        assert.are.equal(1, wow.formsCancelled)
    end)
end)

describe("The simulated client's Ghost Wolf (#466)", function()
    local WATER_BREATHING = 131
    -- The ways the game might report Ghost Wolf (#467).
    local READINGS = {
        { name = "form and aura", form = 1, aura = true },
        { name = "form only", form = 1, aura = false },
        { name = "aura only", form = 0, aura = true },
    }
    local events, auraEvents

    local function boot(reading)
        wow.boot({ before = function(state)
            state.class = "SHAMAN"
            state.knownSpells = { [WATER_BREATHING] = true }
            state.ghostWolfForm, state.ghostWolfAura = reading.form, reading.aura
        end })
        events, auraEvents = 0, 0
        local f = _G.CreateFrame("Frame")
        f:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
        f:RegisterUnitEvent("UNIT_AURA", "player")
        f:SetScript("OnEvent", function(_, event)
            if event == "UNIT_AURA" then auraEvents = auraEvents + 1 else events = events + 1 end
        end)
    end

    -- Whether your buffs, as the game lists them, hold Ghost Wolf's aura.
    local function wearsWolf()
        for i = 1, 40 do
            local aura = _G.C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
            if not aura then return false end
            if aura.spellId == wow.GHOST_WOLF then return true end
        end
        return false
    end

    for _, reading in ipairs(READINGS) do
        it(reading.name .. ": setGhostWolf sets the form and the aura as chosen, and fires both events", function()
            boot(reading)
            wow.setGhostWolf(true)
            assert.is_true(wow.state.ghostWolf)
            assert.are.equal(reading.form, _G.GetShapeshiftForm())
            assert.are.equal(reading.aura, wearsWolf())
            assert.are.equal(1, events)
            assert.are.equal(1, auraEvents)
            wow.setGhostWolf(false)
            assert.is_false(wow.state.ghostWolf)
            assert.are.equal(0, _G.GetShapeshiftForm())
            assert.is_false(wearsWolf())
            assert.are.equal(2, events)
            assert.are.equal(2, auraEvents)
        end)

        it(reading.name .. ": a buff cast in Ghost Wolf, with autoUnshift on, ends Ghost Wolf and lands", function()
            boot(reading)
            wow.setGhostWolf(true)
            events = 0
            wow.runMacro("/cast [@player,nodead] Water Breathing")
            assert.is_false(wow.state.ghostWolf)
            assert.are.equal(0, _G.GetShapeshiftForm())
            assert.is_false(wearsWolf())
            assert.are.equal(1, wow.formsCancelled)
            assert.are.equal(1, events, "the game's own unshift fires the event")
            assert.are.equal(1, #wow.casts)
            assert.are.equal(WATER_BREATHING, wow.casts[1].id)
        end)

        it(reading.name .. ": a buff cast in Ghost Wolf, with autoUnshift off, is refused: still in it, "
            .. "nothing cast", function()
            boot(reading)
            wow.setGhostWolf(true)
            wow.state.cvars.autoUnshift = "0"
            local errors = {}
            local f = _G.CreateFrame("Frame")
            f:RegisterEvent("UI_ERROR_MESSAGE")
            f:SetScript("OnEvent", function(_, _, _, message) errors[#errors + 1] = message end)
            wow.runMacro("/cast [@player,nodead] Water Breathing")
            assert.is_true(wow.state.ghostWolf)
            assert.are.equal(reading.form, _G.GetShapeshiftForm())
            assert.are.equal(reading.aura, wearsWolf())
            assert.are.equal(0, wow.formsCancelled)
            assert.are.equal(0, #wow.casts)
            assert.are.same({ wow.SHAPESHIFT_ERROR }, errors)
        end)
    end

    it("out of Ghost Wolf, a shaman's cast goes ahead, and another class's aura of 2645 stops nothing", function()
        boot(READINGS[1])
        wow.runMacro("/cast [@player,nodead] Water Breathing")
        assert.are.equal(1, #wow.casts)
        assert.are.equal(0, wow.formsCancelled)
        wow.state.class = "DRUID"
        wow.state.ghostWolf = true
        wow.state.knownSpells = { [9885] = true }
        wow.runMacro("/cast [@player,nodead] Mark of the Wild")
        assert.are.equal(2, #wow.casts)
        assert.are.equal(0, wow.formsCancelled)
    end)
end)

describe("The simulated client's strangers on nameplates (#39)", function()
    before_each(function()
        wow.boot({ before = function(state)
            state.class = "DRUID"
            state.knownSpells = { [MOTW_1] = true, [MOTW] = true }
        end })
        wow.addUnit("nameplate1", { name = "Ann", surname = "Stone", class = "MAGE", id = "Ann-Stone" })
    end)

    it("UnitCanAssist is true for a friendly player, false for cantAssist, a hostile unit or nobody", function()
        assert.is_true(_G.UnitCanAssist("player", "nameplate1"))
        wow.state.units.nameplate1.cantAssist = true
        assert.is_false(_G.UnitCanAssist("player", "nameplate1"))
        wow.state.units.nameplate1.cantAssist, wow.state.units.nameplate1.hostile = nil, true
        assert.is_false(_G.UnitCanAssist("player", "nameplate1"))
        assert.is_false(_G.UnitCanAssist("player", "nameplate9"))
    end)

    it("UnitAffectingCombat follows inCombat, and your own fight for you", function()
        assert.is_false(_G.UnitAffectingCombat("nameplate1"))
        wow.state.units.nameplate1.inCombat = true
        assert.is_true(_G.UnitAffectingCombat("nameplate1"))
        assert.is_false(_G.UnitAffectingCombat("player"))
        wow.state.inCombat = true
        assert.is_true(_G.UnitAffectingCombat("player"))
    end)

    it("secrets.canAssist, secrets.combat and restricted units give secrets", function()
        wow.state.units.nameplate1.secrets = { canAssist = true, combat = true }
        assert.is_true(_G.issecretvalue(_G.UnitCanAssist("player", "nameplate1")))
        assert.is_true(_G.issecretvalue(_G.UnitAffectingCombat("nameplate1")))
        wow.state.units.nameplate1.secrets = nil
        wow.state.unitsRestricted = true
        assert.is_true(_G.issecretvalue(_G.UnitCanAssist("player", "nameplate1")))
        assert.is_true(_G.issecretvalue(_G.UnitAffectingCombat("nameplate1")))
    end)

    it("a [help] macro casts nothing on someone you can't assist", function()
        wow.state.units.nameplate1.cantAssist = true
        wow.runMacro(MACRO)
        assert.are.equal(0, #wow.casts)
        wow.state.units.nameplate1.cantAssist = nil
        wow.runMacro(MACRO)
        assert.are.equal(1, #wow.casts)
        assert.are.equal("Ann-Stone", wow.casts[1].target)
    end)
end)

describe("The simulated client casts a spell's highest known rank, not its highest ID (#434)", function()
    local TRUESHOT = { 20906, 20905, 19506, 1299348, 1299346 } -- ranks 5 to 1 (Forever's data, #379)

    local function bootKnowing(ids)
        return wow.boot({ before = function(state)
            state.knownSpells = {}
            for _, id in ipairs(ids) do state.knownSpells[id] = true end
        end })
    end

    local function lastCast() return wow.casts[#wow.casts] end

    local function myAura(id)
        for _, a in ipairs(wow.state.playerAuras) do
            if a.spellId == id then return true end
        end
        return false
    end

    it("a hunter who knows every Trueshot Aura rank casts rank 5 (20906), and wears it (white)", function()
        bootKnowing(TRUESHOT)
        wow.runMacro("/cast [@player,nodead] Trueshot Aura")
        assert.are.equal(20906, lastCast().id)
        assert.is_true(myAura(20906))
        assert.is_false(myAura(1299348), "rank 2, the highest ID, isn't cast")
    end)

    it("a hunter who knows ranks 1 and 2 only casts rank 2, Forever's own ID (white)", function()
        bootKnowing({ 1299346, 1299348 })
        wow.runMacro("/cast [@player,nodead] Trueshot Aura")
        assert.are.equal(1299348, lastCast().id)
    end)

    for _, case in ipairs({
        { "Battle Shout", { 6673, 5242 }, 5242 }, -- ranks 1 and 2: rank 1's ID is higher
        { "Inner Fire", { 588, 7128, 602 }, 602 }, -- ranks 1 to 3: rank 2's ID is the highest
        { "Devotion Aura", { 465, 10290, 643, 10291, 1032 }, 1032 }, -- ranks 1 to 5
        { "Mark of the Wild", { 1126, 5232, 6756, 5234 }, 5234 }, -- ranks 1 to 4: rank 3's ID is higher
    }) do
        it("casts " .. case[1] .. "'s highest known rank, whose ID isn't the highest (white)", function()
            bootKnowing(case[2])
            wow.runMacro("/cast [@player,nodead] " .. case[1])
            assert.are.equal(case[3], lastCast().id)
        end)
    end

    it("names its spells highest rank first, in the order Forever's data has them (BuffTable.lua's ranks)", function()
        local ns = wow.boot({})
        local checked = 0
        for _, list in pairs(ns.BuffTable.classes) do
            for _, buff in ipairs(list) do
                if not buff.handListed then
                    -- One buff can hold two spells' ranks (Ice Armor and Frost
                    -- Armor): each name's IDs, in the table's order.
                    local byName, names = {}, {}
                    for _, id in ipairs(buff.ranks) do
                        local ranked = wow.SPELL_RANK[id]
                        if ranked then
                            if not byName[ranked.name] then
                                byName[ranked.name] = {}
                                names[#names + 1] = ranked.name
                            end
                            table.insert(byName[ranked.name], ranked.rank)
                        end
                    end
                    for _, name in ipairs(names) do
                        local ranks = byName[name]
                        for i, rank in ipairs(ranks) do
                            checked = checked + 1
                            assert.are.equal(#ranks - i + 1, rank, buff.key .. ": " .. name .. " rank " .. i)
                        end
                    end
                end
            end
        end
        assert.is_true(checked >= 100, "most of the table's IDs are named here: " .. checked)
    end)

    it("a name a spec gives by hand, with no rank, falls back to the highest ID (black)", function()
        bootKnowing({ 990001, 990002 })
        wow.SPELL_NAMES[990001], wow.SPELL_NAMES[990002] = "Test Spell", "Test Spell"
        local ok = pcall(wow.runMacro, "/cast [@player,nodead] Test Spell")
        wow.SPELL_NAMES[990001], wow.SPELL_NAMES[990002] = nil, nil
        assert.is_true(ok)
        assert.are.equal(990002, lastCast().id)
    end)

    it("a spell renamed by a spec keeps no rank under its new name (black)", function()
        bootKnowing({ 1126, 5232 })
        local saved = { wow.SPELL_NAMES[1126], wow.SPELL_NAMES[5232] }
        wow.SPELL_NAMES[1126], wow.SPELL_NAMES[5232] = "Renamed", "Renamed"
        wow.runMacro("/cast [@player,nodead] Renamed")
        wow.SPELL_NAMES[1126], wow.SPELL_NAMES[5232] = saved[1], saved[2]
        assert.are.equal(5232, lastCast().id)
    end)
end)

describe("The simulated client's resting (#449)", function()
    it("answers false by default, the new answer inside PLAYER_UPDATE_RESTING, and a secret when told (white)", function()
        wow.boot()
        assert.are.equal(false, _G.IsResting(), "false, never nil")
        local seen = {}
        local frame = _G.CreateFrame("Frame")
        frame:RegisterEvent("PLAYER_UPDATE_RESTING")
        frame:SetScript("OnEvent", function(_, event, ...)
            seen[#seen + 1] = { event = event, resting = _G.IsResting(), payload = select("#", ...) }
        end)
        wow.rest(true)
        wow.rest(false)
        assert.are.same({ { event = "PLAYER_UPDATE_RESTING", resting = true, payload = 0 },
            { event = "PLAYER_UPDATE_RESTING", resting = false, payload = 0 } }, seen)
        wow.state.restingSecret = true
        assert.is_true(_G.issecretvalue(_G.IsResting()))
        wow.state.restingSecret = nil
        assert.is_false(_G.issecretvalue(_G.IsResting()))
    end)
end)

describe("The simulated client's ranks and levels (#459)", function()
    describe("rank levels, the rank rule and ranked casts (#459)", function()
        local ns
        local MOTW_6, GIFT = 9884, 21850

        -- A druid who knows every Mark of the Wild rank, in a party with Ann.
        local function boot(opts)
            opts = opts or {}
            ns = wow.boot({ defaultLevel = opts.defaultLevel, before = function(state)
                state.class = "DRUID"
                state.knownSpells = {}
                for _, id in ipairs({ 9885, 9884, 8907, 5234, 6756, 5232, 1126, GIFT }) do state.knownSpells[id] = true end
                state.items = { [wow.ITEM.wildThornroot] = 5 }
                if opts.before then opts.before(state) end
            end })
            wow.setGroup("party", { "Ann-Vale" })
        end

        local function castOnAnn(spell)
            local before = #wow.casts
            wow.runMacro("/cast [@party1,help,nodead] " .. spell)
            return wow.casts[before + 1]
        end

        it("reads each rank's level from the committed data file, as Forever's data has it (white)", function()
            local data = dofile(wow.ROOT .. "scripts/data/forever-spell-levels.lua")
            assert.are.same(data.levels, wow.SPELL_LEVEL)
            assert.are.same({ 60, 50, 1 }, { wow.SPELL_LEVEL[MOTW], wow.SPELL_LEVEL[MOTW_6], wow.SPELL_LEVEL[MOTW_1] })
        end)

        it("refuses a rank above the target's level + 10, at its edge, and takes one within it (white, black)", function()
            boot()
            wow.state.units.party1.level = 49
            local cast = castOnAnn("Mark of the Wild(Rank 7)")
            assert.are.equal(MOTW, cast.id)
            assert.are.equal(wow.LOW_LEVEL_ERROR, cast.failed, "rank 7 is level 60: 49 + 10 falls short")
            wow.state.units.party1.level = 50
            assert.is_nil(castOnAnn("Mark of the Wild(Rank 7)").failed, "50 + 10 reaches it")
            wow.state.units.party1.level = 1
            assert.is_nil(castOnAnn("Mark of the Wild(Rank 2)").failed, "rank 2 is level 10: 1 + 10 reaches it")
            assert.are.equal(wow.LOW_LEVEL_ERROR, castOnAnn("Mark of the Wild(Rank 3)").failed)
            -- A secret level is still the server's real one.
            wow.state.units.party1.level, wow.state.units.party1.secrets = 50, { level = true }
            assert.is_nil(castOnAnn("Mark of the Wild").failed)
        end)

        it("never refuses a cast on yourself or a group version by level (white)", function()
            boot()
            wow.state.units.player.level = 1
            local before = #wow.casts
            wow.runMacro("/cast [@player,nodead] Mark of the Wild")
            assert.is_nil(wow.casts[before + 1].failed, "on yourself")
            wow.state.units.party1.level = 1
            local gift = castOnAnn("Gift of the Wild")
            assert.are.equal(GIFT, gift.id)
            assert.is_nil(gift.failed, "a group version's rule isn't known (#463): not modelled")
        end)

        it("a player with no level is the boot default, 60, or level 1 to the server with none (white, black)", function()
            boot()
            assert.are.equal(60, UnitLevel("party1"))
            wow.state.units.party1.level = 12
            assert.are.equal(12, UnitLevel("party1"))
            boot({ defaultLevel = false })
            assert.is_nil(UnitLevel("party1"))
            -- No level at all: the server takes level 1 (pessimistic).
            assert.is_nil(castOnAnn("Mark of the Wild(Rank 2)").failed, "rank 2 (10) reaches level 1")
            assert.are.equal(wow.LOW_LEVEL_ERROR, castOnAnn("Mark of the Wild(Rank 3)").failed, "rank 3 (20) doesn't")
        end)

        it("a default level is a secret where the unit's level is, or every answer is restricted (black)", function()
            boot()
            wow.state.units.party1.secrets = { level = true }
            assert.is_true(ns.Util.IsSecret(UnitLevel("party1")))
            wow.state.units.party1.secrets = nil
            wow.state.unitsRestricted = true
            assert.is_true(ns.Util.IsSecret(UnitLevel("party1")))
        end)

        it("/cast Name(Rank N) casts exactly that known rank; an unknown or unlearned rank is Unknown spell (white, black)",
            function()
            boot({ before = function(state) state.knownSpells[5232] = nil end })
            assert.are.equal(MOTW_6, castOnAnn("Mark of the Wild(Rank 6)").id)
            local errors = {}
            local real = wow.uiError
            wow.uiError = function(message) errors[#errors + 1] = message return real(message) end
            finally(function() wow.uiError = real end)
            for _, spell in ipairs({ "Mark of the Wild(Rank 9)", "Mark of the Wild(Rank 2)", "Mark of the Wild()",
                "Mark of the Wild(rank 6)" }) do
                assert.is_nil(castOnAnn(spell), spell)
            end
            assert.are.same({ "Unknown spell", "Unknown spell", "Unknown spell", "Unknown spell" }, errors)
        end)

        it("GetSpellSubtext gives a rank's text, none for a spell of one rank, and can be taken away or made "
            .. "secret (white, black)", function()
            boot()
            for _, get in ipairs({ GetSpellSubtext, C_Spell.GetSpellSubtext }) do
                assert.are.equal("Rank 7", get(MOTW))
                assert.are.equal("Rank 1", get(MOTW_1))
                assert.are.equal("", get(20217), "Blessing of Kings: one rank")
                assert.is_nil(get(123456789), "a spell the client doesn't have")
            end
            wow.state.spellSubtexts = { [MOTW] = "Rang 7" }
            assert.are.equal("Rang 7", GetSpellSubtext(MOTW))
            wow.state.spellSubtexts = nil
            wow.state.secretSubtext = true
            assert.is_true(ns.Util.IsSecret(C_Spell.GetSpellSubtext(MOTW)))
            wow.state.secretSubtext = nil
            wow.state.noSpellSubtext = true
            assert.is_nil(GetSpellSubtext(MOTW))
            assert.is_nil(C_Spell.GetSpellSubtext(MOTW))
        end)
    end)
end)

describe("The simulated client's aura filter (#471)", function()
    local CURSE = 11717
    local function aura(unit, i, filter) return _G.C_UnitAuras.GetAuraDataByIndex(unit, i, filter) end

    -- You with Mark of the Wild and a curse; Ann in your party with the
    -- Mark and a curse of her own.
    local function boot()
        wow.boot()
        wow.gainBuff({ spellId = MOTW, name = "Mark of the Wild" })
        wow.gainBuff({ spellId = CURSE, name = "Curse of Recklessness", isHelpful = false, isHarmful = true })
        wow.setGroup("party", { "Ann-Stone" })
        wow.state.units.party1.auras = { MOTW }
        wow.state.units.party1.harmfulAuras = { CURSE }
    end

    it("\"HARMFUL\" doesn't list your buffs or a group member's, only harmful auras (white)", function()
        boot()
        for _, unit in ipairs({ "player", "party1" }) do
            assert.are.equal(CURSE, aura(unit, 1, "HARMFUL").spellId, unit)
            assert.is_true(aura(unit, 1, "HARMFUL").isHarmful, unit)
            assert.is_nil(aura(unit, 2, "HARMFUL"), unit .. ": the Mark isn't harmful")
        end
    end)

    it("\"HELPFUL\", or no filter, lists only helpful auras (white)", function()
        boot()
        for _, unit in ipairs({ "player", "party1" }) do
            for _, filter in ipairs({ "HELPFUL", false }) do
                local f = filter or nil
                assert.are.equal(MOTW, aura(unit, 1, f).spellId, unit)
                assert.is_nil(aura(unit, 2, f), unit .. ": the curse isn't helpful")
            end
        end
    end)

    it("a harmful aura is a secret while units are restricted, as a helpful one is (black)", function()
        boot()
        wow.state.unitsRestricted = true
        assert.is_true(_G.issecretvalue(aura("party1", 1, "HARMFUL")))
    end)

    it("a member whose auras are marked secret answers \"HARMFUL\" with a secret too, as \"HELPFUL\" (black)", function()
        boot()
        wow.state.units.party1.secrets = { auras = true }
        assert.is_true(_G.issecretvalue(aura("party1", 1, "HARMFUL")))
        assert.is_true(_G.issecretvalue(aura("party1", 1, "HELPFUL")))
    end)

    it("your own raid slot answers \"HARMFUL\" with your harmful auras, as \"HELPFUL\" with your buffs (white)", function()
        boot()
        wow.setGroup("raid", { "Ann-Stone" })
        local mine
        for i = 1, 40 do
            local u = wow.state.units["raid" .. i]
            if u and u == wow.state.units.player then mine = "raid" .. i end
        end
        assert.is_string(mine, "you have a raid slot")
        assert.are.equal(CURSE, aura(mine, 1, "HARMFUL").spellId)
        assert.is_nil(aura(mine, 2, "HARMFUL"), "not your Mark")
        assert.are.equal(MOTW, aura(mine, 1, "HELPFUL").spellId)
    end)

    it("a filter it doesn't know raises an error (black)", function()
        boot()
        for _, filter in ipairs({ "HELPFULL", "helpful", "HELPFUL|PLAYER", "", 7, {} }) do
            assert.has_error(function() aura("player", 1, filter) end, nil, tostring(filter))
            assert.has_error(function() aura("party1", 1, filter) end, nil, tostring(filter))
        end
    end)
end)

describe("The simulated client's guild roster zones (#486)", function()
    before_each(function()
        wow.boot({ before = function(state)
            state.guildRoster = { "Thrall", "Jaina" }
            state.guildZones = { Thrall = "Durotar" }
        end })
    end)

    local function zoneOf(i)
        local _, _, _, _, _, zone, _, _, online = _G.GetGuildRosterInfo(i)
        return zone, online
    end

    it("answers the zone as its sixth value, and an empty one for a zone not set (not filled in yet)", function()
        assert.are.equal("Durotar", (zoneOf(1)))
        assert.are.equal("", (zoneOf(2)))
        assert.is_true(select(2, zoneOf(1)))
    end)

    it("answers a secret zone for everyone (true) or for the members named (a set)", function()
        wow.state.guildZoneSecret = true
        assert.is_true(_G.issecretvalue((zoneOf(1))))
        assert.is_true(_G.issecretvalue((zoneOf(2))))
        wow.state.guildZoneSecret = { Jaina = true }
        assert.are.equal("Durotar", (zoneOf(1)))
        assert.is_true(_G.issecretvalue((zoneOf(2))))
    end)

    it("answers an offline member as not online, with the zone still given", function()
        wow.state.guildOffline = { Thrall = true }
        local zone, online = zoneOf(1)
        assert.are.equal("Durotar", zone)
        assert.is_false(online)
    end)
end)

describe("The simulated client's guild ranks, guild name and server clock (#496)", function()
    before_each(function()
        wow.boot({ before = function(state)
            state.guildRoster = { "Gina-Moss", "Otto-Bell", "Mia-Tern" }
            state.guildRanks = { ["Gina-Moss"] = 0, ["Otto-Bell"] = 1, Me = 2 }
            state.guildRankNames = { [0] = "Guild Master", [1] = "Officer" }
        end })
    end)

    local function rankOf(i)
        local _, name, index = _G.GetGuildRosterInfo(i)
        return index, name
    end

    it("answers each member's rank index as its third value, and its name as the second", function()
        assert.are.same({ 0, "Guild Master" }, { rankOf(1) })
        assert.are.same({ 1, "Officer" }, { rankOf(2) })
        assert.are.same({ wow.DEFAULT_GUILD_RANK, "Rank " .. wow.DEFAULT_GUILD_RANK }, { rankOf(3) })
        assert.are.equal(4, wow.DEFAULT_GUILD_RANK)
    end)

    it("answers a secret rank index for everyone (true) or for the members named (a set)", function()
        wow.state.guildRankSecret = true
        for i = 1, 3 do assert.is_true(_G.issecretvalue((rankOf(i)))) end
        wow.state.guildRankSecret = { ["Otto-Bell"] = true }
        assert.are.equal(0, (rankOf(1)))
        assert.is_true(_G.issecretvalue((rankOf(2))))
        assert.are.equal(wow.DEFAULT_GUILD_RANK, (rankOf(3)))
    end)

    it("GetGuildInfo answers your guild, rank name and index for the player only, and no realm", function()
        assert.are.same({ "Friends Forever", "Rank 2", 2 }, { _G.GetGuildInfo("player") })
        assert.is_nil(select(4, _G.GetGuildInfo("player")))
        assert.is_nil(_G.GetGuildInfo("target"))
        wow.state.guildName = nil
        assert.is_nil((_G.GetGuildInfo("player")))
        wow.state.guildName = "Night Watch"
        wow.state.guildNameSecret = true
        assert.is_true(_G.issecretvalue((_G.GetGuildInfo("player"))))
        wow.state.inGuild = false
        assert.is_nil(_G.GetGuildInfo("player"))
    end)

    it("GetServerTime is time() plus the server's skew, and can be a secret", function()
        assert.are.equal(_G.time(), _G.GetServerTime())
        wow.advance(30)
        assert.are.equal(_G.time(), _G.GetServerTime())
        wow.state.serverSkew = -7
        assert.are.equal(_G.time() - 7, _G.GetServerTime())
        wow.state.serverTimeSecret = true
        assert.is_true(_G.issecretvalue(_G.GetServerTime()))
    end)

    -- #496 part 3: the Guild page names the ranks.
    it("GuildControlGetNumRanks answers the guild's count, and GuildControlGetRankName names rank i from 1, the "
        .. "guild master's", function()
        assert.are.equal(5, _G.GuildControlGetNumRanks())
        assert.are.equal("Guild Master", _G.GuildControlGetRankName(1))
        assert.are.equal("Officer", _G.GuildControlGetRankName(2))
        assert.are.equal("Rank 5", _G.GuildControlGetRankName(5))
        -- Roster rank index r is name r + 1, matching GetGuildRosterInfo's own name.
        local _, rosterName, index = _G.GetGuildRosterInfo(2)
        assert.are.equal(rosterName, _G.GuildControlGetRankName(index + 1))
    end)

    it("GuildControlGetRankName answers nothing past the count or below 1, and secret names when asked", function()
        assert.is_nil(_G.GuildControlGetRankName(6))
        assert.is_nil(_G.GuildControlGetRankName(0))
        assert.is_nil(_G.GuildControlGetRankName("2"))
        wow.state.guildNumRanks = 2
        assert.is_nil(_G.GuildControlGetRankName(3))
        wow.state.guildNumRanks = nil
        assert.is_nil(_G.GuildControlGetNumRanks())
        assert.are.equal("Rank 9", _G.GuildControlGetRankName(9))
        wow.state.guildRankNameSecret = true
        assert.is_true(_G.issecretvalue(_G.GuildControlGetRankName(1)))
    end)
end)

describe("The simulated client's guild chat and guild sync default (#496)", function()
    it("a line said in guild chat reaches every client in the guild, its sender included, and no one else", function()
        local heard = {}
        local function Client(name, surname, inGuild)
            local c = wow.newClient({ name = name, surname = surname, before = function(state)
                state.inGuild = inGuild
            end })
            heard[c.full] = {}
            local f = CreateFrame("Frame")
            f:RegisterEvent("CHAT_MSG_GUILD")
            f:SetScript("OnEvent", function(_, _, text, sender)
                table.insert(heard[c.full], { text = text, sender = sender })
            end)
            return c
        end
        local ann = Client("Ann", "Vale", true)
        local bo = Client("Bo", "Lake", true)
        local cid = Client("Cid", "Moor", false)
        local net = wow.network({ ann, bo, cid })
        wow.use(ann)
        _G.SendChatMessage("Hello guild", "GUILD")
        wow.deliver(net)
        assert.are.same({ { text = "Hello guild", sender = "Ann-Vale" } }, heard["Ann-Vale"])
        assert.are.same({ { text = "Hello guild", sender = "Ann-Vale" } }, heard["Bo-Lake"])
        assert.are.same({}, heard["Cid-Moor"])
        -- Delivering again carries nothing new: each line goes once.
        wow.deliver(net)
        assert.are.equal(1, #heard["Bo-Lake"])
    end)

    it("a guild line from a client in no guild reaches no one, the sender included (#531)", function()
        local heard = {}
        local function Client(name, surname, inGuild)
            local c = wow.newClient({ name = name, surname = surname, before = function(state)
                state.inGuild = inGuild
            end })
            heard[c.full] = 0
            local f = CreateFrame("Frame")
            f:RegisterEvent("CHAT_MSG_GUILD")
            f:SetScript("OnEvent", function() heard[c.full] = heard[c.full] + 1 end)
            return c
        end
        local ann = Client("Ann", "Vale", true)
        local cid = Client("Cid", "Moor", false)
        wow.use(cid)
        _G.SendChatMessage("Anyone?", "GUILD")
        assert.are.equal(1, #wow.sent) -- the call is recorded; the game refuses it
        assert.is_true(wow.sent[1].refused)
        -- Only `true` is a guild: an unset or secret answer is refused too.
        local dee = Client("Dee", "Fen", true)
        local eve = Client("Eve", "Ash", true)
        local net = wow.network({ ann, cid, dee, eve })
        wow.use(dee)
        wow.state.inGuild = nil
        _G.SendChatMessage("Unset", "GUILD")
        wow.use(eve)
        wow.state.inGuild = wow.secret(true)
        _G.SendChatMessage("Secret", "GUILD")
        assert.is_true(wow.sent[1].refused)
        wow.use(dee)
        assert.is_true(wow.sent[1].refused)
        wow.use(ann)
        wow.state.inGuild = true
        wow.use(dee)
        wow.state.inGuild = true
        wow.use(eve)
        wow.state.inGuild = true
        wow.use(cid)
        -- Joining a guild before anything is delivered doesn't revive it.
        wow.state.inGuild = true
        wow.deliver(net)
        assert.are.same({ ["Ann-Vale"] = 0, ["Cid-Moor"] = 0, ["Dee-Fen"] = 0, ["Eve-Ash"] = 0 }, heard)
        -- A guild member's line still goes to the guild.
        wow.use(ann)
        _G.SendChatMessage("Hi", "GUILD")
        wow.deliver(net)
        assert.are.same({ ["Ann-Vale"] = 1, ["Cid-Moor"] = 1, ["Dee-Fen"] = 1, ["Eve-Ash"] = 1 }, heard)
    end)

    it("wow.guildChat fires CHAT_MSG_GUILD with the text and the sender first", function()
        wow.boot()
        local got
        local f = CreateFrame("Frame")
        f:RegisterEvent("CHAT_MSG_GUILD")
        f:SetScript("OnEvent", function(_, event, text, sender) got = { event, text, sender } end)
        wow.guildChat("hi", "Ann-Vale")
        assert.are.same({ "CHAT_MSG_GUILD", "hi", "Ann-Vale" }, got)
    end)

    it("holds back guild check-ins and line reports unless opts.guildSync", function()
        local function guildMessages()
            local n = 0
            for _, msg in ipairs(wow.addonSent) do
                if msg.text:find(";GCHECK;", 1, true) or msg.text:find(";GLINE;", 1, true) then n = n + 1 end
            end
            return n
        end
        local leaderSeen = { enabled = true, guilds = { ["Forever Realm:Friends Forever"] = {
            mates = { ["Gina-Moss"] = { version = "1.6.0", seen = 1793000000 } } } } }
        for _, sync in ipairs({ false, true }) do
            local ns = wow.boot({ guildSync = sync, db = leaderSeen, before = function(state)
                state.guildRoster = { "Me", "Gina-Moss" }
                state.guildRanks = { ["Gina-Moss"] = 0 }
            end })
            ns.GuildLead.random = function() return 0 end
            wow.fire("GUILD_ROSTER_UPDATE")
            ns.GuildLead.ReportLine("guildLogin", "Hi {name}")
            wow.advance(30)
            assert.are.equal(sync and 2 or 0, guildMessages(), tostring(sync))
        end
    end)
end)

describe("The simulated client's layout edges, children and scroll bars (#482)", function()
    before_each(function() wow.boot() end)

    it("GetTop and GetBottom answer what a spec set, else nil (not laid out)", function()
        local f = _G.CreateFrame("Frame")
        assert.is_nil(f:GetTop())
        assert.is_nil(f:GetBottom())
        f.top, f.bottom = 100, 40
        assert.are.equal(100, f:GetTop())
        assert.are.equal(40, f:GetBottom())
    end)

    it("GetChildren gives only a frame's own child frames, in the order made; GetRegions its text and textures", function()
        local parent = _G.CreateFrame("Frame")
        local a = _G.CreateFrame("Button", nil, parent)
        local text = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        local b = _G.CreateFrame("Frame", nil, parent)
        local texture = parent:CreateTexture()
        _G.CreateFrame("Frame", nil, a) -- a grandchild: not the parent's
        a:CreateFontString(nil, "OVERLAY", "GameFontNormal") -- a child's text: not the parent's
        assert.are.same({ a, b }, { parent:GetChildren() })
        assert.are.same({ text, texture }, { parent:GetRegions() })
    end)

    it("gives a ScrollBar to the UIPanelScrollFrameTemplate frame only", function()
        local scroll = _G.CreateFrame("ScrollFrame", nil, nil, "UIPanelScrollFrameTemplate")
        assert.is_table(rawget(scroll, "ScrollBar"))
        assert.are.equal(scroll, scroll.ScrollBar:GetParent())
        -- rawget: a frame answers any unknown method name with a no-op.
        assert.is_nil(rawget(_G.CreateFrame("ScrollFrame"), "ScrollBar"))
        assert.is_nil(rawget(_G.CreateFrame("Frame", nil, nil, "BasicFrameTemplateWithInset"), "ScrollBar"))
    end)
end)

describe("The simulated client's indoors (#510)", function()
    before_each(function() wow.boot() end)

    it("IsIndoors is false by default, and true once state.indoors is", function()
        assert.is_false(_G.IsIndoors())
        wow.state.indoors = true
        assert.is_true(_G.IsIndoors())
        wow.state.indoors = false
        assert.is_false(_G.IsIndoors())
    end)

    it("a function in state.indoors answers in its place: an error, or a secret", function()
        wow.state.indoors = function() error("unreadable") end
        assert.is_false(pcall(_G.IsIndoors))
        wow.state.indoors = function() return wow.secret(true) end
        assert.are.equal("<secret>", tostring(_G.IsIndoors()))
    end)

    it("no event fires when it changes (pessimistic, #511): the addon must read it", function()
        local heard = {}
        local f = _G.CreateFrame("Frame")
        for _, event in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA" }) do
            f:RegisterEvent(event)
        end
        f:SetScript("OnEvent", function(_, event) heard[#heard + 1] = event end)
        wow.state.indoors = true
        wow.advance(5)
        wow.state.indoors = false
        wow.advance(5)
        assert.are.same({}, heard)
    end)
end)

describe("The simulated client's eating and Well Fed (#544)", function()
    local WOLF, WELL_FED_WOLF = 2680, 1248420
    before_each(function()
        wow.boot()
        wow.state.items[WOLF] = 2
        wow.state.expirePlayerAuras = true
    end)

    it("eats with /use item: a cast of the food's spell, one from the bags, the eating aura, Well Fed after 10 s", function()
        wow.runMacro("/use item:" .. WOLF)
        assert.are.equal(1, #wow.foodSends)
        assert.are.equal(1, #wow.meals)
        assert.are.equal(1, wow.state.items[WOLF])
        assert.is_not_nil(wow.state.eating)
        local eating = false
        for _, a in ipairs(wow.state.playerAuras) do if a.spellId == wow.EATING_AURA then eating = true end end
        assert.is_true(eating, "the eating aura")
        wow.advance(wow.EATING_TICK - 1)
        assert.is_nil(wow.wellFedAura(), "not yet")
        wow.advance(1)
        assert.are.equal(WELL_FED_WOLF, wow.wellFedAura().spellId)
        assert.are.equal(1, #wow.fed)
        wow.advance(wow.WELL_FED_SECONDS)
        assert.is_nil(wow.wellFedAura(), "it runs out")
    end)

    it("a new Well Fed replaces the old one", function()
        wow.state.items[wow.FOOD.monsterOmelet] = 1
        wow.runMacro("/use item:" .. WOLF)
        wow.advance(10)
        wow.runMacro("/use item:" .. wow.FOOD.monsterOmelet)
        wow.advance(10)
        local count = 0
        for _, a in ipairs(wow.state.playerAuras) do if wow.WELL_FED[a.spellId] then count = count + 1 end end
        assert.are.equal(1, count)
        assert.are.equal(1248406, wow.wellFedAura().spellId)
    end)

    it("a meal ends with no Well Fed when interrupted, on a cast, a form or Ghost Wolf change, another item or death",
        function()
        local cuts = {
            interrupt = function() wow.interruptMeal() end,
            cast = function()
                wow.state.knownSpells[10157] = true
                wow.runMacro("/cast [@player,nodead] Arcane Intellect")
            end,
            form = function() wow.setForm(1, wow.CAT_FORM) end,
            ghostWolf = function() wow.setGhostWolf(true) end,
            item = function()
                wow.state.items[wow.WEAPON.roughWeightstone] = 1
                wow.runMacro("/use item:" .. wow.WEAPON.roughWeightstone)
            end,
            death = function() wow.die() end,
        }
        for name, cut in pairs(cuts) do
            wow.boot()
            wow.state.items[WOLF] = 1
            wow.runMacro("/use item:" .. WOLF)
            wow.advance(5)
            cut()
            assert.is_nil(wow.state.eating, name)
            wow.advance(10)
            assert.is_nil(wow.wellFedAura(), name .. ": no Well Fed")
        end
    end)

    it("dying takes Well Fed away", function()
        wow.runMacro("/use item:" .. WOLF)
        wow.advance(10)
        assert.is_not_nil(wow.wellFedAura())
        wow.die()
        assert.is_nil(wow.wellFedAura())
    end)

    it("refuses food in combat, and by state.foodRefusal, with the game's text and no meal", function()
        wow.enterCombat()
        wow.runMacro("/use item:" .. WOLF)
        assert.are.equal(0, #wow.meals)
        assert.are.equal(2, wow.state.items[WOLF])
        wow.leaveCombat()
        wow.state.foodRefusal = "You can't do that yet."
        wow.runMacro("/use item:" .. WOLF)
        assert.are.equal(1, #wow.foodSends, "sent, then refused")
        assert.are.equal(0, #wow.meals)
        assert.are.equal(2, wow.state.items[WOLF])
    end)

    it("with state.alreadyFedRefuses, refuses while Well Fed, counting state.unlistedWellFed as one", function()
        wow.state.alreadyFedRefuses = true
        wow.state.unlistedWellFed = 9999999
        wow.gainBuff({ spellId = 9999999, name = "Well Fed" })
        assert.is_not_nil(wow.wellFedAura(), "the game counts it")
        wow.runMacro("/use item:" .. WOLF)
        assert.are.equal(0, #wow.meals)
        wow.state.alreadyFedRefuses = false
        wow.runMacro("/use item:" .. WOLF)
        assert.are.equal(1, #wow.meals, "replaces it otherwise")
    end)

    it("names the food as the cast's target, or state.foodSentTarget", function()
        local heard = {}
        local frame = wow.newFrame("Frame")
        frame:RegisterEvent("UNIT_SPELLCAST_SENT")
        frame:SetScript("OnEvent", function(_, _, _, target) heard[#heard + 1] = target end)
        wow.runMacro("/use item:" .. WOLF)
        wow.state.foodSentTarget = "Bread"
        wow.runMacro("/use item:" .. WOLF)
        assert.are.same({ "Spiced Wolf Meat", "Bread" }, heard)
    end)

    it("records each /use item: with what pressed the button: a click, or buff mode's key", function()
        local b = _G.CreateFrame("Button", "FFFoodTestButton", UIParent, "SecureActionButtonTemplate")
        b:RegisterForClicks("AnyUp", "AnyDown")
        b:SetAttribute("*type1", "macro")
        b:SetAttribute("*macrotext1", "/use item:" .. WOLF)
        b:SetAttribute("*type-BuffModeKey", "macro")
        b:SetAttribute("*macrotext-BuffModeKey", "/use item:" .. WOLF)
        wow.press(b, "LeftButton")
        wow.press(b, "BuffModeKey")
        assert.are.equal(2, #wow.itemUses)
        assert.are.equal("LeftButton", wow.itemUses[1].by)
        assert.are.equal("BuffModeKey", wow.itemUses[2].by)
        wow.runMacro("/use item:" .. WOLF)
        assert.is_nil(wow.itemUses[3].by, "no press: nothing")
    end)
end)

-- #555: the Settings panel's taint model (ASSUMPTIONS, "Settings panel
-- taint"). Each test taints the panel one way only, so each path that
-- decides a taint is the one a test depends on.
describe("The simulated client's Settings panel taint (#555, white)", function()
    local DISCORD = "IsUserOAuthed()"

    before_each(function()
        wow.boot()
    end)

    -- A search for Discord's button: what tainted it, and whether its call was blocked.
    local function SearchDiscord()
        local shown, taint = wow.searchSettings("discord")
        assert.are.same({ "Discord" }, shown)
        return taint
    end

    it("is clean before anything is written: Discord's button makes its call", function()
        local calls = wow.settings.protectedCalls or 0
        assert.is_nil(SearchDiscord())
        assert.are.equal(calls + 1, wow.settings.protectedCalls)
        assert.are.same({}, wow.settings.taint)
        assert.are.same({}, wow.settings.forbidden)
    end)

    it("taints a category the addon's code writes one field of, and a search blames it", function()
        wow.settings.categories[1].ID = 7
        assert.are.same({ "a write to a settings object's ID" }, wow.settings.taint)
        assert.are.equal(7, wow.settings.categories[1].ID)
        local taint = SearchDiscord()
        assert.are.equal("a write to a settings object's ID", taint)
        assert.are.same({ { call = DISCORD, taint = taint } }, wow.settings.forbidden)
    end)

    it("doesn't taint what Blizzard's own code writes", function()
        wow.secureSettings(function() wow.settings.categories[1].ID = 7 end)
        assert.are.same({}, wow.settings.taint)
        assert.is_nil(SearchDiscord())
        assert.are.same({}, wow.settings.forbidden)
    end)

    it("blocks Discord's call when its own page's category alone is tainted and the page is drawn", function()
        wow.settings.social.extra = true
        local shown, taint = wow.showSettingsCategory(wow.settings.social)
        assert.are.same({ "Reset Chat Positions", "Discord" }, shown)
        assert.are.equal("a write to a settings object's extra", taint)
        assert.are.same({ { call = DISCORD, taint = taint } }, wow.settings.forbidden)
    end)

    it("blocks Discord's call when its own page's layout alone is tainted and the page is drawn", function()
        wow.settings.social.layout.extra = true
        local _, taint = wow.showSettingsCategory(wow.settings.social)
        assert.are.equal("a write to a settings object's extra", taint)
        assert.are.same({ { call = DISCORD, taint = taint } }, wow.settings.forbidden)
    end)

    it("taints a search when only a layout is tainted: a Blizzard-made row added by the addon's code", function()
        local layout = wow.secureSettings(function()
            local _, l = _G.Settings.RegisterVerticalLayoutSubcategory(wow.settings.categories[1], "Rows")
            return l
        end)
        local row = wow.secureSettings(function()
            local r = _G.CreateSettingsListSectionHeaderInitializer("Chat")
            r:AddSearchTags("Chat")
            return r
        end)
        layout:AddInitializer(row)
        assert.are.same({ "AddInitializer on a vertical page's layout" }, wow.settings.taint)
        local taint = SearchDiscord()
        assert.are.equal("AddInitializer on a vertical page's layout", taint)
        assert.are.same({ { call = DISCORD, taint = taint } }, wow.settings.forbidden)
    end)

    it("taints a search when only a row is tainted: search tags the addon's code added", function()
        local row = wow.secureSettings(function()
            local _, layout = _G.Settings.RegisterVerticalLayoutSubcategory(wow.settings.categories[1], "Rows")
            local r = _G.CreateSettingsListSectionHeaderInitializer("Chat")
            layout:AddInitializer(r)
            return r
        end)
        row:AddSearchTags("Chat")
        assert.are.same({ "AddSearchTags on a settings row" }, wow.settings.taint)
        -- Discord's search doesn't match the row: reading it is enough
        local taint = SearchDiscord()
        assert.are.equal("AddSearchTags on a settings row", taint)
        assert.are.same({ { call = DISCORD, taint = taint } }, wow.settings.forbidden)
    end)

    it("taints a search when a row the addon's code made is in a clean layout's list", function()
        local layout = wow.secureSettings(function()
            local _, l = _G.Settings.RegisterVerticalLayoutSubcategory(wow.settings.categories[1], "Rows")
            return l
        end)
        table.insert(layout.initializers, { data = { name = "Ours" }, searchTags = { "OURS" } })
        -- no write to any of Blizzard's objects: only the search notices the row
        assert.are.same({}, wow.settings.taint)
        local taint = SearchDiscord()
        assert.are.equal("a row the addon's code made", taint)
        assert.are.same({ { call = DISCORD, taint = taint } }, wow.settings.forbidden)
    end)
end)

describe("The simulated client's mounts and flight paths (#589)", function()
    local INTELLECT = 10157
    local auraEvents
    before_each(function()
        wow.boot({ before = function(s) s.class = "MAGE" s.knownSpells = { [INTELLECT] = true } end })
        auraEvents = 0
        local f = _G.CreateFrame("Frame")
        f:RegisterEvent("UNIT_AURA")
        f:SetScript("OnEvent", function(_, _, unit) if unit == "player" then auraEvents = auraEvents + 1 end end)
    end)

    local function mountBuffs()
        local n = 0
        for _, a in ipairs(wow.state.playerAuras) do if wow.MOUNTS[a.spellId] then n = n + 1 end end
        return n
    end

    it("mounts: IsMounted() true and the mount's buff on you, UNIT_AURA fired; again, still one buff (white)",
        function()
        wow.mount()
        assert.is_true(_G.IsMounted())
        assert.are.equal(1, mountBuffs())
        assert.are.equal(1, auraEvents)
        wow.mount()
        assert.are.equal(1, mountBuffs(), "mounting again leaves one buff")
    end)

    it("a mount IsMounted() doesn't count (state.mountUncounted): false, its buff still on you (white)", function()
        wow.state.mountUncounted = true
        wow.mount()
        assert.is_false(_G.IsMounted())
        assert.are.equal(1, mountBuffs())
    end)

    it("dismounts: both gone, UNIT_AURA fired (white)", function()
        wow.mount()
        wow.dismount()
        assert.is_false(_G.IsMounted())
        assert.are.equal(0, mountBuffs())
        assert.are.equal(2, auraEvents)
    end)

    it("a flight path sets both signals, and landing clears both; state.onTaxi alone is UnitOnTaxi only (white)",
        function()
        wow.flightPath(true)
        assert.is_true(_G.UnitOnTaxi("player"))
        assert.is_true(_G.IsMounted())
        wow.flightPath(false)
        assert.is_false(_G.UnitOnTaxi("player"))
        assert.is_false(_G.IsMounted())
        wow.state.onTaxi = true
        assert.is_true(_G.UnitOnTaxi("player"))
        assert.is_false(_G.IsMounted())
    end)

    it("GetMountFromSpell answers from MOUNTS, nil for any other spell, fails or is a secret when asked (white, black)",
        function()
        assert.are.equal(wow.MOUNTS[wow.BROWN_HORSE], _G.C_MountJournal.GetMountFromSpell(wow.BROWN_HORSE))
        assert.is_nil(_G.C_MountJournal.GetMountFromSpell(INTELLECT))
        wow.state.selfSecrets.mountJournal = true
        assert.is_true(_G.issecretvalue(_G.C_MountJournal.GetMountFromSpell(wow.BROWN_HORSE)))
        assert.is_nil(_G.C_MountJournal.GetMountFromSpell(INTELLECT), "no mount: nil, never a secret")
        wow.state.mountJournalError = true
        assert.has_error(function() _G.C_MountJournal.GetMountFromSpell(wow.BROWN_HORSE) end)
    end)

    it("records every /cast or /use run while riding: a mount takes you off and casts, a flight path casts nothing, "
        .. "and nothing is recorded on foot (white)", function()
        local cast = "/cast [@player] Arcane Intellect"
        wow.runMacro(cast)
        assert.are.same({}, wow.ridingActions, "on foot")
        assert.are.equal(1, #wow.casts)
        wow.mount()
        wow.runMacro(cast)
        assert.are.equal(1, #wow.ridingActions)
        assert.are.equal(cast, wow.ridingActions[1].line)
        assert.is_false(wow.ridingActions[1].taxi)
        assert.is_false(_G.IsMounted(), "taken off the mount")
        assert.are.equal(0, mountBuffs())
        assert.are.equal(2, #wow.casts, "and it casts")
        wow.state.mountUncounted = true
        wow.mount()
        wow.runMacro("/use item:" .. wow.FOOD.monsterOmelet)
        assert.are.equal(2, #wow.ridingActions, "an uncounted mount is recorded too")
        assert.is_nil(wow.state.riding)
        wow.flightPath(true)
        wow.runMacro(cast)
        assert.are.equal(3, #wow.ridingActions)
        assert.is_true(wow.ridingActions[3].taxi)
        assert.are.equal(2, #wow.casts, "nothing cast on a flight path")
        wow.flightPath(false)
        wow.state.onTaxi = true
        wow.runMacro(cast)
        assert.are.equal(4, #wow.ridingActions, "UnitOnTaxi alone is recorded too")
        assert.are.equal(2, #wow.casts)
    end)
end)

describe("The simulated client's resurrection (#599)", function()
    local REZ = 20770
    local function boot(mana)
        local ns = wow.boot({ before = function(state)
            state.class = "PRIEST"
            state.knownSpells = { [REZ] = true }
            state.mana = mana or 5000
        end })
        wow.setGroup("party", { "Ann-Vale", "Bob-Reed" })
        return ns
    end

    it("reads dead, released, feigning and a resurrection on its way, and secrets of each (white)", function()
        boot()
        local u = wow.state.units.party1
        assert.are.same({ false, false, false, false }, { UnitIsDeadOrGhost("party1"), UnitIsDead("party1"),
            UnitIsGhost("party1"), UnitIsFeignDeath("party1") })
        wow.killUnit("party1")
        assert.are.same({ true, true, false }, { UnitIsDeadOrGhost("party1"), UnitIsDead("party1"),
            UnitIsGhost("party1") })
        wow.releaseSpirit("party1")
        assert.are.same({ true, false, true }, { UnitIsDeadOrGhost("party1"), UnitIsDead("party1"),
            UnitIsGhost("party1") })
        u.dead, u.ghost, u.feigning = false, nil, true
        assert.is_true(UnitIsDeadOrGhost("party1"), "a feigning hunter reads as dead (pessimistic)")
        assert.is_true(UnitIsFeignDeath("party1"))
        assert.is_nil(UnitHasIncomingResurrection("party1"), "none is a nil (#640)")
        u.incomingRez = true
        assert.is_true(UnitHasIncomingResurrection("party1"))
        u.secrets = { incomingRez = true, feigning = true }
        assert.is_true(_G.issecretvalue(UnitHasIncomingResurrection("party1")))
        assert.is_true(_G.issecretvalue(UnitIsFeignDeath("party1")))
        wow.state.noIncomingRezApi, wow.state.feignError = true, true
        assert.has_error(function() UnitHasIncomingResurrection("party1") end)
        assert.has_error(function() UnitIsFeignDeath("party1") end)
    end)

    it("answers your mana, a spell's mana cost and what you're casting, with secrets and failures (white)", function()
        boot(1234)
        assert.is_true(_G.issecretvalue(UnitPower("player", 0)), "always a secret, in a fight or not (#640)")
        assert.is_true(_G.issecretvalue(UnitPower("player")))
        assert.are.equal(0, UnitPower("player", 1))
        assert.are.equal(0, UnitPower("party1", 0))
        local cost = C_Spell.GetSpellPowerCost("Resurrection")
        assert.are.equal(0, cost[1].type)
        assert.are.equal(wow.RESURRECT[REZ].cost, cost[1].cost)
        assert.are.same(C_Spell.GetSpellPowerCost(REZ), cost)
        assert.is_nil(C_Spell.GetSpellPowerCost(10938), "a spell with no cost has no list (#621)")
        assert.is_nil(C_Spell.GetSpellPowerCost("Redemption"), "a name you don't know")
        assert.are.same({ true, false }, { C_Spell.IsSpellUsable(REZ) }, "1234 is enough")
        wow.state.mana = wow.RESURRECT[REZ].cost - 1
        assert.are.same({ false, true }, { C_Spell.IsSpellUsable(REZ) }, "short, and the game says so plainly")
        wow.state.freeSpells = "nil"
        assert.are.same({ true, false }, { C_Spell.IsSpellUsable(REZ) }, "free (#614)")
        wow.state.freeSpells = nil
        wow.state.selfSecrets = { cost = true, casting = true }
        assert.is_true(_G.issecretvalue(C_Spell.GetSpellPowerCost(REZ)[1].cost))
        wow.state.costError = true
        assert.has_error(function() C_Spell.GetSpellPowerCost(REZ) end)
        assert.is_nil(UnitCastingInfo("player"))
        wow.state.casting = { name = "Heal", id = 6064, guid = "g" }
        assert.is_true(_G.issecretvalue((UnitCastingInfo("player"))))
        wow.state.castingInfoError = true
        assert.has_error(function() UnitCastingInfo("player") end)
    end)

    it("answers The Quick and the Dead's free window in each form, and spends no mana in it (#614, white)", function()
        boot(0)
        wow.state.freeSpells = "nil"
        assert.is_nil(C_Spell.GetSpellPowerCost(REZ), "nil: no list at all (#621)")
        wow.state.freeSpells = "empty"
        assert.are.same({}, C_Spell.GetSpellPowerCost(REZ), "empty: no entry at all")
        wow.state.freeSpells = "zero"
        local cost = C_Spell.GetSpellPowerCost(REZ)
        assert.are.equal(1, #cost, "zero: one mana entry")
        assert.are.equal(0, cost[1].type)
        assert.are.equal(0, cost[1].cost)
        wow.killUnit("party1", { ghost = true })
        wow.runMacro("/cast [@party1,dead,nocombat] Resurrection")
        assert.is_nil(wow.casts[1].failed, "no mana needed")
        wow.advance(wow.RESURRECT_CAST_SECONDS + 0.1)
        assert.are.equal(0, wow.state.mana)
    end)

    it("casts only on the dead, with the mana, for 10 seconds, on its way meanwhile; then spends the mana (white, black)", function()
        boot()
        local fired = {}
        local frame = CreateFrame("Frame")
        frame:RegisterEvent("INCOMING_RESURRECT_CHANGED")
        frame:SetScript("OnEvent", function(_, _, unit) fired[#fired + 1] = unit end)
        wow.runMacro("/cast [@party1,dead,nocombat] Resurrection")
        assert.are.equal(0, #wow.casts, "[dead]: nothing on the living (#640)")
        wow.runMacro("/cast [@party1,nocombat] Resurrection")
        assert.are.equal(wow.NOT_DEAD_ERROR, wow.casts[1].failed, "not on the living")
        wow.killUnit("party1", { ghost = true })
        wow.state.mana = wow.RESURRECT[REZ].cost - 1
        wow.runMacro("/cast [@party1,dead,nocombat] Resurrection")
        assert.are.equal(wow.NO_MANA_ERROR, wow.casts[2].failed)
        wow.state.mana = wow.RESURRECT[REZ].cost
        wow.runMacro("/cast [@party1,dead,nocombat] Resurrection")
        local cast = wow.casts[3]
        assert.is_nil(cast.failed)
        assert.is_true(cast.resurrect and cast.targetGhost and cast.targetDead)
        assert.are.equal(wow.RESURRECT[REZ].cost, cast.mana)
        assert.are.same({ "party1" }, fired)
        assert.is_true(UnitHasIncomingResurrection("party1"))
        assert.are.equal("Resurrection", (UnitCastingInfo("player")))
        assert.are.equal(0, #wow.landed)
        wow.advance(wow.RESURRECT_CAST_SECONDS + 0.1)
        assert.are.equal(1, #wow.landed)
        assert.is_nil(UnitCastingInfo("player"))
        assert.are.equal(0, wow.state.mana, "spent as it lands")
        assert.is_nil(UnitHasIncomingResurrection("party1"), "cast: no longer on its way (#600)")
        wow.declineResurrect("party1")
        assert.is_true(UnitIsDeadOrGhost("party1"))
        wow.acceptResurrect("party1")
        assert.is_false(UnitIsDeadOrGhost("party1"))
        assert.are.same({ "party1", "party1", "party1", "party1" }, fired)
    end)

    it("keeps a resurrection on its way until they answer with state.rezStaysIncoming, the other reading "
        .. "(#600, white)", function()
        boot()
        wow.state.rezStaysIncoming = true
        wow.killUnit("party1")
        wow.runMacro("/cast [@party1,dead,nocombat] Resurrection")
        wow.advance(wow.RESURRECT_CAST_SECONDS + 0.1)
        assert.are.equal(1, #wow.landed)
        assert.is_true(UnitHasIncomingResurrection("party1"), "waiting for them to accept")
        wow.declineResurrect("party1")
        assert.is_nil(UnitHasIncomingResurrection("party1"))
    end)

    it("[dead] holds for the dead and the released, [help] perhaps not for the released (#640, black)", function()
        boot()
        wow.killUnit("party1", { ghost = true })
        wow.state.units.party1.ghostNoHelp = true
        wow.runMacro("/cast [@party1,help,nocombat] Resurrection")
        assert.are.equal(0, #wow.casts, "[help] fails for this ghost")
        wow.runMacro("/cast [@party1,dead,nocombat] Resurrection")
        assert.are.equal("Ann-Vale", wow.casts[1].target)
    end)

    it("refuses any other cast while one is under way, as the game does (black)", function()
        boot()
        wow.state.knownSpells[10938] = true
        wow.killUnit("party1")
        wow.runMacro("/cast [@party1,dead,nocombat] Resurrection")
        wow.runMacro("/cast [@party2,help] Power Word: Fortitude")
        assert.are.equal(wow.IN_PROGRESS_ERROR, wow.casts[2].failed)
        wow.advance(wow.RESURRECT_CAST_SECONDS + 0.1)
        wow.runMacro("/cast [@party2,help] Power Word: Fortitude")
        assert.is_nil(wow.casts[3].failed, "once it has landed")
    end)

    it("[nocombat] casts nothing in a fight (black)", function()
        boot()
        wow.killUnit("party1")
        wow.enterCombat()
        wow.runMacro("/cast [@party1,dead,nocombat] Resurrection")
        assert.are.equal(0, #wow.casts)
        wow.leaveCombat()
        wow.runMacro("/cast [@party1,dead,nocombat] Resurrection")
        assert.are.equal(1, #wow.casts)
    end)
end)

-- #606: how far a member is, and a key bound to a button by name.
describe("The simulated client's distance to a member and CLICK key bindings (#606)", function()
    it("UnitDistanceSquared: the distance squared and true outside; 0 and false inside, for none, or for "
        .. "nobody; secrets when the unit's distance is (white, black)", function()
        wow.boot()
        wow.setGroup("party", { "Ann-Vale", "Bob-Reed" })
        wow.state.units.party1.distance = 12
        local distance, checked = _G.UnitDistanceSquared("party1")
        assert.are.equal(144, distance)
        assert.is_true(checked)
        assert.are.same({ 0, false }, { _G.UnitDistanceSquared("party2") }, "no distance set")
        assert.are.same({ 0, false }, { _G.UnitDistanceSquared("party4") }, "nobody there")
        wow.state.units.party1.secrets = { distance = true }
        distance, checked = _G.UnitDistanceSquared("party1")
        assert.is_true(_G.issecretvalue(distance))
        assert.is_true(_G.issecretvalue(checked))
        wow.state.units.party1.secrets = nil
        wow.state.inInstance, wow.state.instanceType = true, "party"
        assert.are.same({ 0, false }, { _G.UnitDistanceSquared("party1") }, "inside an instance")
    end)

    it("a key bound to CLICK <frame>:<button> presses that frame with that button; other keys keep their "
        .. "own action (white, black)", function()
        wow.boot()
        local presses = {}
        local frame = CreateFrame("Button", "SimClickTarget", UIParent)
        frame:RegisterForClicks("AnyUp", "AnyDown")
        frame:SetScript("PreClick", function(_, mouseButton, isDown) presses[#presses + 1] = { mouseButton, isDown } end)
        wow.state.bindings["F7"] = "CLICK SimClickTarget:LeftButton"
        wow.state.bindings["F8"] = "CLICK SimClickTarget:RightButton"
        wow.state.bindings["F9"] = "CLICK NoSuchFrame:LeftButton"
        wow.pressKey("F7")
        wow.pressKey("F8")
        assert.are.same({ { "LeftButton", true }, { "LeftButton", false }, { "RightButton", true },
            { "RightButton", false } }, presses)
        local actions = #wow.keyActions
        wow.pressKey("F9")
        assert.are.equal(4, #presses, "a frame that isn't there is pressed by nobody")
        assert.are.equal(actions, #wow.keyActions)
        wow.pressKey("F10")
        assert.are.equal("default", wow.keyActions[#wow.keyActions].action, "an unbound key keeps its own action")
        _G.SimClickTarget = nil
    end)
end)

describe("The simulated client's errors, stacks and chat links (#642, white)", function()
    it("an addon file's error and its stack name the file as the game does", function()
        local ns = wow.boot()
        ns.Ignore.List = nil
        local stack
        local handler = function(err)
            stack = debugstack(2)
            return err
        end
        local _, err = xpcall(function() ns.Ignore.List() end, handler)
        assert.matches("^spec/wow_spec%.lua:%d+: attempt to call", err)
        assert.matches("^spec/wow_spec%.lua:%d+: in function", stack, nil, "the nearest call first, one a line")
        ns.Util.StripChat = nil
        _, err = xpcall(function() ns.BuffButton.RefusalKind("x") end, handler)
        assert.matches("^Interface/AddOns/FriendlyForever/BuffButton%.lua:%d+: attempt to call", err)
        assert.matches("^Interface/AddOns/FriendlyForever/BuffButton%.lua:%d+: in function", stack)
    end)

    it("debugstack's level skips that many calls: 1 is the one asking, 2 its caller", function()
        wow.boot()
        local function line(level) return debug.getinfo(level + 1, "l").currentline end
        local first, second, here
        local function inner() first, second, here = debugstack(1), debugstack(2), line(1) end
        local asked = line(1) + 1
        inner()
        assert.are.equal(here, tonumber(first:match("^spec/wow_spec%.lua:(%d+): in ")))
        assert.are.equal(asked, tonumber(second:match("^spec/wow_spec%.lua:(%d+): in ")))
    end)

    it("a click on an addon's link tells each SetItemRef callback, with its owner first", function()
        wow.boot()
        local heard = {}
        local owner = {}
        EventRegistry:RegisterCallback("SetItemRef", function(...) heard[#heard + 1] = { ... } end, owner)
        EventRegistry:RegisterCallback("Another", function() heard[#heard + 1] = "another" end, owner)
        wow.clickLink("addon:Someone:else")
        assert.are.equal(1, #heard)
        assert.are.equal(owner, heard[1][1])
        assert.are.equal("addon:Someone:else", heard[1][2])
        assert.are.equal("LeftButton", heard[1][4])
    end)
end)

describe("The simulated client's protected frames in combat (#653)", function()
    before_each(function() wow.boot() end)

    local function secure(parent)
        return _G.CreateFrame("Button", nil, parent or _G.UIParent, "SecureActionButtonTemplate")
    end
    local function plain(parent) return _G.CreateFrame("Frame", nil, parent or _G.UIParent) end
    local MOVES = {
        SetPoint = function(f) f:SetPoint("CENTER", _G.UIParent, "CENTER", 1, 1) end,
        ClearAllPoints = function(f) f:ClearAllPoints() end,
    }

    local function refused(frame, what)
        for name, move in pairs(MOVES) do
            local ok, err = pcall(move, frame)
            assert.is_false(ok, name .. " moved " .. what)
            assert.truthy(err:find(name .. " on a protected frame", 1, true), err)
        end
    end

    local function allowed(frame, what)
        for name, move in pairs(MOVES) do
            local ok, err = pcall(move, frame)
            assert.is_true(ok, name .. " on " .. what .. ": " .. tostring(err))
        end
    end

    it("refuses to move a secure button in combat, and moves it out of combat (white)", function()
        local button = secure()
        allowed(button, "a secure button out of combat")
        wow.enterCombat()
        refused(button, "a secure button")
        wow.leaveCombat()
        allowed(button, "a secure button after the fight")
    end)

    it("lets a fight's first event move it, before the lockdown (white)", function()
        local button = secure()
        local listener = plain()
        listener:RegisterEvent("PLAYER_REGEN_DISABLED")
        local moved
        listener:SetScript("OnEvent", function() moved = pcall(MOVES.SetPoint, button) end)
        wow.enterCombat()
        assert.is_true(moved)
    end)

    it("restricts a frame a secure button hangs from or is anchored to, at any depth (black)", function()
        local parent, anchor, outer = plain(), plain(), plain()
        local button = secure(parent)
        button:SetPoint("TOP", anchor, "BOTTOM")
        anchor:SetPoint("TOP", outer, "BOTTOM")
        local free = plain()
        wow.enterCombat()
        refused(parent, "a secure button's parent")
        refused(anchor, "a secure button's anchor")
        refused(outer, "the anchor of a secure button's anchor")
        allowed(free, "a frame with nothing secure")
        assert.are.same({ true, false }, { anchor:IsProtected() })
        assert.are.same({ true, true }, { button:IsProtected() })
        assert.are.same({ false, false }, { free:IsProtected() })
    end)

    it("refuses to move a secure button's own text lines and children, and shows them still (black)", function()
        local button = secure()
        local line = button:CreateFontString()
        local child = plain(button)
        wow.enterCombat()
        refused(line, "its text line")
        refused(child, "its child")
        assert.has_no.errors(function() line:SetText("still") end)
        assert.has_no.errors(function() child:Hide() end)
    end)

    it("restricts showing an implicitly protected frame too (black)", function()
        local parent = plain()
        secure(parent)
        wow.enterCombat()
        assert.has_error(function() parent:Hide() end, "Hide on a protected frame in combat")
    end)
end)
