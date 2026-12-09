-- Spec: #589
-- While you're mounted or on a flight path, the buff button offers nothing
-- that would take you off your mount: no favour, no group buff, none of your
-- own, no request, no passer-by, no shift back into your form. Buff mode's
-- key presses nothing, and the button says why. Offers come back as soon as
-- you dismount. Anything that can't be read counts as mounted (the owner,
-- #589). Mounted is read three ways (Util.Riding): IsMounted(), UnitOnTaxi,
-- and a mount's buff on you, for a mount IsMounted() doesn't count.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local MOTW, MOTW_1, THORNS = 9885, 1126, 467
local INTELLECT = 10157
local CAT = 768

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

describe("No offers while you're mounted (#589)", function()
    local ns, button

    -- A druid who knows Mark of the Wild and Thorns, solo, offering your own
    -- buffs (#329), in buff mode unless opts.noMode.
    local function boot(opts)
        opts = opts or {}
        ns = wow.boot({ db = opts.db, buffSelf = true, before = function(state)
            state.class = "DRUID"
            state.knownSpells = { [MOTW_1] = true, [MOTW] = true, [THORNS] = true, [CAT] = true }
            if opts.before then opts.before(state) end
        end })
        button = ns.BuffButton.Frame()
        if not opts.noMode then slash("buffmode on") end
    end

    local A = function() return ns.BuffButton.SECURE_ATTRIBUTE end
    local function clickMacro() return button:GetAttribute(A().leftButtonMacroText) end
    local function keyMacro() return button:GetAttribute(A().keyMacroText) end
    local function refresh() ns.BuffButton.Refresh() end
    local function listShown()
        local list = _G[ns.BuffList.FRAME_NAME]
        return list ~= nil and list:IsShown()
    end

    -- A stranger on a nameplate.
    local function stranger(token, name, class)
        wow.addUnit(token, { name = name, surname = "Stone", class = class or "WARRIOR", id = name .. "-Stone",
            auras = {} })
    end

    -- Bob buffed you: you owe him a favour (buff back).
    local function owed()
        stranger("nameplate1", "Bob")
        wow.gainBuff({ sourceUnit = "nameplate1", name = "Arcane Intellect", spellId = INTELLECT })
    end

    -- A party with Ann and Cid, who lack your buffs.
    local function party()
        wow.setGroup("party", { "Ann-Vale", "Cid-Rock" })
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.advance(0)
    end

    -- Every kind of offer at once: a favour, your group, your own, a
    -- request in chat and a passer-by.
    local function everything()
        owed()
        party()
        ns.Requests.SetEnabled(true)
        stranger("nameplate2", "Dee", "PRIEST")
        wow.whisper("thorns pls", "Dee-Stone")
        ns.db.buffBack.passersBy = true
        stranger("nameplate3", "Eve", "ROGUE")
        refresh()
    end

    -- Nothing armed, after a fresh look: no macro for a click or the key.
    local function nothingArmed()
        refresh()
        return clickMacro() == nil and keyMacro() == nil
    end

    -- Press with the key and with a click: what they cast.
    local function pressBoth()
        local before = #wow.casts
        wow.pressKey("MOUSEWHEELUP")
        wow.press(button)
        return #wow.casts - before
    end

    describe("mounted (white)", function()
        it("offers no one anything (a favour, your group, your own buffs, a request, a passer-by), "
            .. "the key and a click press nothing, and the button says why", function()
            boot()
            everything()
            assert.is_truthy(clickMacro(), "dismounted, the button offers a buff")
            wow.mount()
            assert.is_true(nothingArmed())
            assert.are.equal("Buff mode", button.title:GetText())
            assert.are.equal("you're mounted", button.subtitle:GetText())
            assert.is_true(button:IsShown(), "buff mode keeps the button up, saying why")
            assert.is_false(listShown(), "no list of offers")
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions, "no macro line ran while you were mounted")
            assert.are.equal(wow.BROWN_HORSE, wow.state.riding, "still on your mount")
            assert.is_true(ns.BuffMode.IsOn(), "buff mode stays on, its key doing nothing")
        end)

        it("offers your own Thorns and Mark of the Wild on yourself nothing while mounted, solo and in a group "
            .. "(the owner's report)", function()
            for _, grouped in ipairs({ false, true }) do
                boot()
                if grouped then party() end
                refresh()
                assert.matches("^/cast %[@player,nodead%] ", clickMacro(), "dismounted: your own buff first")
                wow.mount()
                assert.is_true(nothingArmed(), grouped and "in a group" or "solo")
                assert.are.equal(0, pressBoth())
                assert.are.same({}, wow.ridingActions)
            end
        end)

        it("offers a favour nothing outside buff mode too: the button hides, and a click casts nothing", function()
            boot({ noMode = true })
            owed()
            refresh()
            assert.is_true(button:IsShown())
            wow.mount()
            assert.is_true(nothingArmed())
            assert.is_false(button:IsShown())
            wow.press(button)
            assert.are.equal(0, #wow.casts)
            assert.are.same({}, wow.ridingActions)
            assert.is_truthy(table.concat(ns.BuffButton.StatusLines(), "\n"):find("not armed: you're mounted", 1, true))
        end)

        it("on a flight path counts as mounted: nothing offered, the button says so, and offers come back "
            .. "on landing", function()
            boot()
            everything()
            wow.flightPath(true)
            assert.is_true(_G.IsMounted(), "IsMounted() is true in flight (the owner, in game)")
            assert.is_true(nothingArmed())
            assert.are.equal("you're on a flight path", button.subtitle:GetText())
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
            wow.flightPath(false)
            refresh()
            assert.is_truthy(clickMacro(), "offers come back once you land")
        end)

        it("a buff of yours running out in flight offers nothing until you land (the owner's report)", function()
            boot()
            wow.gainBuff({ spellId = MOTW, sourceUnit = "player" })
            wow.gainBuff({ spellId = THORNS, sourceUnit = "player" })
            refresh()
            assert.is_nil(clickMacro(), "you have your buffs")
            wow.flightPath(true)
            wow.loseBuff(THORNS)
            wow.advance(30)
            assert.is_true(nothingArmed())
            assert.are.equal("you're on a flight path", button.subtitle:GetText())
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
            wow.flightPath(false)
            refresh()
            assert.matches("Thorns", clickMacro() or "", 1, true)
        end)

        it("offers come back as soon as you dismount, and the next press buffs", function()
            boot()
            everything()
            wow.mount()
            assert.is_true(nothingArmed())
            wow.dismount()
            refresh()
            assert.is_truthy(clickMacro())
            assert.is_not.equal("you're mounted", button.subtitle:GetText())
            wow.pressKey("MOUSEWHEELUP")
            assert.are.equal(1, #wow.casts)
            assert.are.same({}, wow.ridingActions)
        end)

        it("a press while mounted reads afresh: a button armed before you mounted casts nothing", function()
            boot()
            everything()
            assert.is_truthy(clickMacro())
            -- Mounted with no refresh since: the press itself re-arms first.
            wow.state.mounted = true
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
        end)

        it("holds the shift back into your form too, until you dismount", function()
            boot({ db = { buffBack = { fastCastInForm = true } }, before = function(s)
                s.form, s.formSpell = wow.FORM_STANCE[CAT], CAT
            end })
            party()
            refresh()
            -- Buff Ann, Cid and yourself out of Cat Form, wearing each buff.
            for _ = 1, 12 do
                local text = clickMacro() or ""
                if text == "" or text:find("^/cast !") then break end
                wow.pressKey("MOUSEWHEELUP")
                local cast = wow.casts[#wow.casts]
                for _, token in ipairs({ "party1", "party2" }) do
                    local u = wow.state.units[token]
                    if u and cast and u.id == cast.target then wow.wearBuff(token, cast.id, { source = "player" }) end
                end
                if cast and cast.target == "Me" then wow.gainBuff({ spellId = cast.id, sourceUnit = "player" }) end
                refresh()
            end
            assert.matches("^/cast !Cat Form", clickMacro() or "", "the shift back waits")
            wow.mount()
            assert.is_true(nothingArmed())
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
            wow.dismount()
            refresh()
            assert.matches("^/cast !Cat Form", clickMacro() or "", "back once you dismount")
        end)

        it("leaves a druid's Travel Form and a shaman's Ghost Wolf to their own rules: they aren't mounts", function()
            boot()
            owed()
            wow.setForm(wow.FORM_STANCE[wow.TRAVEL_FORM], wow.TRAVEL_FORM)
            assert.is_nil(ns.Util.Riding())
            refresh()
            assert.is_truthy(clickMacro(), "Travel Form: offered as before")
            local shaman = wow.boot({ before = function(s) s.class = "SHAMAN" end })
            wow.setGhostWolf(true)
            assert.is_nil(shaman.Util.Riding(), "Ghost Wolf, its aura on you: not a mount")
        end)
    end)

    describe("unreadable (black)", function()
        local CASES = {
            { "IsMounted() a secret", function(s) s.selfSecrets.mounted = true end, "can't tell whether you're mounted" },
            { "IsMounted() fails", function() _G.IsMounted = function() error("no") end end,
                "can't tell whether you're mounted" },
            { "IsMounted() missing", function() _G.IsMounted = nil end, "can't tell whether you're mounted" },
            { "IsMounted() junk", function() _G.IsMounted = function() return 1 end end,
                "can't tell whether you're mounted" },
            { "UnitOnTaxi a secret", function(s) s.selfSecrets.taxi = true end,
                "can't tell whether you're on a flight path" },
            { "UnitOnTaxi fails", function() _G.UnitOnTaxi = function() error("no") end end,
                "can't tell whether you're on a flight path" },
            { "UnitOnTaxi missing", function() _G.UnitOnTaxi = nil end, "can't tell whether you're on a flight path" },
            { "UnitOnTaxi junk", function() _G.UnitOnTaxi = function() return 1 end end,
                "can't tell whether you're on a flight path" },
        }
        for _, case in ipairs(CASES) do
            it(case[1] .. ": nothing is offered, and the button says it can't tell", function()
                boot()
                everything()
                assert.is_truthy(clickMacro(), "readable, the button offers a buff")
                case[2](wow.state)
                assert.is_true(nothingArmed())
                assert.are.equal(case[3], button.subtitle:GetText())
                assert.are.equal(0, pressBoth())
            end)
        end

        it("a flight path IsMounted() doesn't count: UnitOnTaxi alone still holds every offer back", function()
            boot()
            everything()
            wow.state.onTaxi = true -- IsMounted() stays false
            assert.is_true(nothingArmed())
            assert.are.equal("you're on a flight path", button.subtitle:GetText())
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
        end)

        it("in flight with UnitOnTaxi unreadable: IsMounted() alone holds every offer back", function()
            boot()
            everything()
            wow.flightPath(true)
            wow.state.selfSecrets.taxi = true
            assert.is_true(nothingArmed())
            assert.are.equal("you're mounted", button.subtitle:GetText())
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
        end)

        -- The mount's buff only adds a yes (#589): buffs that can't be read
        -- keep the rules they have elsewhere (#466), and IsMounted() decides.
        local UNREADABLE = {
            { "your buffs restricted", function(s) s.aurasRestricted = true end },
            { "a buff's spell a secret", function(s)
                s.playerAuras[#s.playerAuras + 1] = { isHelpful = true, spellId = wow.secret(MOTW) }
            end },
            { "a buff that isn't a table", function()
                local api = _G.C_UnitAuras.GetAuraDataByIndex
                _G.C_UnitAuras.GetAuraDataByIndex = function(unit, i, f)
                    if unit == "player" and i == 1 then return 7 end
                    return api(unit, i, f)
                end
            end },
            { "a buff that is itself a secret", function()
                local api = _G.C_UnitAuras.GetAuraDataByIndex
                _G.C_UnitAuras.GetAuraDataByIndex = function(unit, i, f)
                    if unit == "player" and i == 1 then return wow.secret({ isHelpful = true, spellId = MOTW }) end
                    return api(unit, i, f)
                end
            end },
            { "more buffs than are looked through", function(s)
                for i = 1, ns.Offers.MAX_AURAS + 1 do
                    s.playerAuras[#s.playerAuras + 1] = { isHelpful = true, spellId = 100000 + i }
                end
            end },
            { "GetMountFromSpell fails", function(s)
                wow.gainBuff({ spellId = THORNS, sourceUnit = "player" })
                s.mountJournalError = true
            end },
            { "GetMountFromSpell a secret, for a mount IsMounted() doesn't count", function(s)
                wow.mount()
                s.mounted = false
                s.selfSecrets.mountJournal = true
            end },
            { "GetMountFromSpell junk", function()
                wow.gainBuff({ spellId = THORNS, sourceUnit = "player" })
                _G.C_MountJournal.GetMountFromSpell = function() return "Brown Horse" end
            end },
            { "C_MountJournal missing", function() _G.C_MountJournal = nil end },
        }
        for _, case in ipairs(UNREADABLE) do
            it(case[1] .. ", IsMounted() false: the buff adds nothing, and a favour is offered as usual; "
                .. "IsMounted() unreadable: nothing", function()
                boot({ noMode = true })
                owed()
                case[2](wow.state)
                assert.is_nil(ns.Util.Riding())
                refresh()
                assert.is_truthy(clickMacro(), "IsMounted() says no: the favour stands")
                wow.state.selfSecrets.mounted = true
                assert.is_true(nothingArmed(), "IsMounted() unreadable: nothing")
                assert.are.equal("can't tell whether you're mounted", ns.Util.Riding())
            end)
        end

        it("a mount's buff among unreadable ones still counts, wherever it is in the list", function()
            boot({ before = function(s) s.mountUncounted = true end })
            everything()
            wow.state.playerAuras[#wow.state.playerAuras + 1] = { isHelpful = true, spellId = wow.secret(MOTW) }
            wow.mount()
            assert.is_true(nothingArmed())
            assert.are.equal("you're mounted", button.subtitle:GetText())
        end)

        it("on a mount IsMounted() reads false on, its buff still holds every offer back", function()
            boot({ before = function(s) s.mountUncounted = true end })
            everything()
            wow.mount()
            assert.is_false(_G.IsMounted(), "the game doesn't count this mount")
            local why, open = ns.Util.Riding()
            assert.are.equal("you're mounted", why)
            assert.is_false(open, "settled: your choice, it doesn't pass by itself")
            assert.is_true(nothingArmed())
            assert.are.equal("you're mounted", button.subtitle:GetText())
            assert.are.equal(0, pressBoth())
            assert.are.same({}, wow.ridingActions)
            wow.dismount()
            refresh()
            assert.is_truthy(clickMacro(), "offers come back once you dismount")
        end)

        it("a buff that isn't a mount's is no reason: your Thorns on you, offers as usual", function()
            boot()
            owed()
            wow.gainBuff({ spellId = THORNS, sourceUnit = "player" })
            assert.is_nil(ns.Util.Riding())
            refresh()
            assert.is_truthy(clickMacro())
        end)
    end)

    describe("chaos (red)", function()
        local SEEDS = { 3, 17, 42, 58, 77, 101, 589 }
        for _, seed in ipairs(SEEDS) do
            it("seed " .. seed .. ": mounting, dismounting, flight paths, group changes and presses never cast "
                .. "while you're riding, and offers come back after", function()
                random.seed(seed)
                local rnd = random
                boot({ before = function(s) s.mountUncounted = rnd.random(1, 2) == 1 end })
                owed()
                ns.db.buffBack.passersBy = true
                stranger("nameplate3", "Eve", "ROGUE")
                local names = { "Ann-Vale", "Cid-Rock", "Gus-Hill", "Ivy-Moss" }
                -- Reach (#591's testing review): presses made while riding
                -- with something there to offer, by how you ride, all read
                -- from the client's own state: Bob's favour not yet cast,
                -- or you or a party member without Mark of the Wild or Thorns.
                local reach = { mount = 0, flight = 0, taxiOnly = 0 }
                local function wears(auras, ids)
                    for _, a in ipairs(auras) do
                        local id = type(a) == "table" and a.spellId or a
                        if ids[id] then return true end
                    end
                    return false
                end
                local function somethingToOffer()
                    local paid = false
                    for _, c in ipairs(wow.casts) do if c.target == "Bob-Stone" and not c.failed then paid = true end end
                    if not paid then return true end
                    if not wears(wow.state.playerAuras, { [MOTW] = true, [MOTW_1] = true })
                        or not wears(wow.state.playerAuras, { [THORNS] = true }) then return true end
                    for token, u in pairs(wow.state.units) do
                        if token:find("^party%d") and not wears(u.auras or {}, { [MOTW] = true, [MOTW_1] = true }) then
                            return true
                        end
                    end
                    return false
                end
                local function noteReach()
                    if not somethingToOffer() then return end
                    local s = wow.state
                    if s.riding then reach.mount = reach.mount + 1
                    elseif s.onTaxi and s.mounted then reach.flight = reach.flight + 1
                    elseif s.onTaxi then reach.taxiOnly = reach.taxiOnly + 1 end
                end
                for _ = 1, 300 do
                    local roll = rnd.random(1, 10)
                    if roll == 1 then
                        if wow.state.riding then wow.dismount() else wow.mount() end
                    elseif roll == 2 then
                        -- A flight path as the game reports it, or UnitOnTaxi alone.
                        if rnd.random(1, 3) == 1 then
                            wow.state.onTaxi = not wow.state.onTaxi
                        else
                            wow.flightPath(not wow.state.onTaxi)
                        end
                    elseif roll == 3 then
                        local n = rnd.random(0, #names)
                        local group = {}
                        for i = 1, n do group[i] = names[i] end
                        wow.setGroup(n > 0 and "party" or nil, group)
                        wow.fire("GROUP_ROSTER_UPDATE")
                    elseif roll == 4 then
                        wow.state.selfSecrets.mounted = rnd.random(1, 4) == 1
                        wow.state.selfSecrets.taxi = rnd.random(1, 4) == 1
                    elseif roll == 5 then
                        wow.advance(rnd.random(1, 6))
                    elseif roll == 6 then
                        noteReach()
                        wow.press(button)
                    else
                        noteReach()
                        wow.pressKey(rnd.random(1, 2) == 1 and "MOUSEWHEELUP" or "MOUSEWHEELDOWN")
                    end
                    -- Checked against the simulated client's own record of
                    -- every macro line it ran while you rode, never the addon.
                    assert.are.same({}, wow.ridingActions, "a macro ran while you rode")
                end
                local setup = wow.state.mountUncounted and "a mount IsMounted() doesn't count" or "a mount"
                assert.is_true(reach.mount > 0, "seed " .. seed .. ": never pressed on " .. setup)
                assert.is_true(reach.flight > 0, "seed " .. seed .. ": never pressed on a flight path")
                assert.is_true(reach.taxiOnly > 0, "seed " .. seed .. ": never pressed with UnitOnTaxi alone")
                -- Heals itself: down, landed, readable, offers come back.
                wow.dismount()
                wow.state.onTaxi = false
                wow.state.selfSecrets.mounted, wow.state.selfSecrets.taxi = false, false
                owed()
                refresh()
                assert.is_truthy(clickMacro(), "offers come back")
                local before = #wow.casts
                wow.pressKey("MOUSEWHEELUP")
                assert.are.equal(before + 1, #wow.casts)
            end)
        end
    end)
end)
