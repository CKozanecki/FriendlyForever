-- Spec: #154, #223, #209, #160, #362, #424, #500, #521, #589, #599, #606, #611, #619, #627, #640
-- The UI scenarios' game-event helpers (uitests/button_states.lua), run here
-- against a stand-in for the simulator's A_Admin that records each call and
-- event in order. They follow what wow-ui-sim does itself (its admin.rs and
-- admin_party_target_helpers.rs, the same at 936d5f5 as at ac893c6):
-- SetTarget, ClearTarget and SetInCombat fire their own events, after the
-- state change, and LearnSpell fills the spellbook. Since 936d5f5's Forever
-- profile it also names Forever's buffs and answers their range (#160). The
-- scenarios themselves run only in the simulator.

-- Loads button_states.lua with a recording A_Admin; returns its States, the
-- log of calls and events, and the stand-in client tables.
local function load(opts)
    opts = opts or {}
    local log = {}
    local function record(entry) log[#log + 1] = entry end
    local client = {
        inCombat = false,
        class = 2, -- the simulator's player starts as a Paladin
        C_SpellBook = {},
        C_Spell = {},
    }
    local function original(name)
        return function() return "simulator's " .. name end
    end
    client.C_SpellBook.IsSpellInSpellBook = original("IsSpellInSpellBook")
    client.C_Spell.GetSpellName = original("GetSpellName")
    client.C_Spell.IsSpellInRange = original("IsSpellInRange")
    client.originals = {
        IsSpellInSpellBook = client.C_SpellBook.IsSpellInSpellBook,
        GetSpellName = client.C_Spell.GetSpellName,
        IsSpellInRange = client.C_Spell.IsSpellInRange,
    }
    client.fired = {} -- each event fired, with its arguments
    local admin = {
        FireEvent = function(event, ...)
            record("event " .. event)
            client.fired[#client.fired + 1] = { event, ... }
        end,
        SetTarget = function(name) record("SetTarget " .. name) end,
        ClearTarget = function() record("ClearTarget") end,
        SetInCombat = function(on)
            client.inCombat = on
            record("SetInCombat " .. tostring(on))
        end,
        LearnSpell = function(id) record("LearnSpell " .. id) end,
        UnlearnSpell = function(id) record("UnlearnSpell " .. id) end,
        SetPlayerClass = function(class)
            client.class = class
            record("SetPlayerClass " .. class)
        end,
        SetPlayerPower = function(now, max, kind)
            record(("SetPlayerPower %s %s %s"):format(tostring(now), tostring(max), tostring(kind)))
        end,
        -- The aura goes on the player, as the simulator's add_buff puts it (#424).
        AddBuff = function(id, name)
            record("AddBuff " .. id)
            client.auras[#client.auras + 1] = { spellId = id, name = name }
        end,
        -- The simulator matches the exact spell ID (wow-ui-sim's remove_buff).
        RemoveBuff = function(id)
            record("RemoveBuff " .. id)
            if client.stubborn then return end
            for i = #client.auras, 1, -1 do
                if client.auras[i].spellId == id then table.remove(client.auras, i) end
            end
        end,
    }
    client.auras = {} -- the player's helpful auras, as the simulator seeds them
    -- A state's setup makes calls no test here is about (the clock, the
    -- party): they are recorded and ignored.
    if opts.lenient then
        setmetatable(admin, { __index = function(_, name)
            return function(...) record(name .. " " .. select("#", ...)) end
        end })
    end
    client.db = opts.db
    local env = setmetatable({
        FriendlyForeverDB = opts.db,
        A_Admin = admin,
        C_SpellBook = client.C_SpellBook,
        C_Spell = client.C_Spell,
        C_UnitAuras = { GetAuraDataByIndex = function(_, i) return client.auras[i] end },
        UnitClass = function() return "x", "X", client.class end,
        GetTime = function() return 0 end,
        UnitExists = function() return false end,
        UnitName = function() return nil end,
        UnitLevel = function() return 1 end,
        -- The simulator's level 20 player has 500 mana (#627), unless a test says otherwise.
        UnitPower = function(...) if _G.UnitPower then return _G.UnitPower(...) end return 480 end,
        UnitPowerMax = function(...) if _G.UnitPowerMax then return _G.UnitPowerMax(...) end return 500 end,
        SlashCmdList = { FRIENDLYFOREVER = function(text) record("slash " .. text) end },
        UnitInRange = function(unit) return unit == "party1" end,
        InCombatLockdown = function() return client.inCombat end,
    }, { __index = _G })
    local chunk = assert(loadfile("uitests/button_states.lua"))
    setfenv(chunk, env)
    chunk()
    return env.FriendlyForeverUIStates, log, client
end

describe("UI scenarios: game events on wow-ui-sim (#154)", function()
    it("targets and clears the target, leaving PLAYER_TARGET_CHANGED to the simulator (white)", function()
        local States, log = load()
        States.Target("Aria Lindqvist")
        States.Target(nil)
        assert.are.same({ "SetTarget Aria Lindqvist", "ClearTarget" }, log)
    end)

    it("fires PLAYER_REGEN_DISABLED before the lockdown starts, as the game does (white)", function()
        local States, log, client = load()
        States.Combat(true)
        assert.are.same({ "event PLAYER_REGEN_DISABLED", "SetInCombat true" }, log)
        assert.is_true(client.inCombat)
    end)

    it("ends a fight with SetInCombat alone, whose PLAYER_REGEN_ENABLED comes after it (white)", function()
        local States, log, client = load()
        States.Combat(true)
        States.Combat(false)
        assert.are.same({ "event PLAYER_REGEN_DISABLED", "SetInCombat true", "SetInCombat false" }, log)
        assert.is_false(client.inCombat)
    end)
end)

describe("UI scenarios: the spellbook fixture on wow-ui-sim (#154, #160)", function()
    -- The class first (#627): since 670c1fd SetPlayerClass takes away a rank
    -- of the class's spells taught before it.
    -- Buff mode off last (#627): between states the simulator's Paladin knows
    -- his blessings and his party is missing them, so it turns on by itself.
    it("teaches the buff with LearnSpell, as a Priest, says the spells changed, then turns buff mode off (white)", function()
        local States, log, client = load()
        States.Learn()
        assert.are.same({ "SetPlayerClass 5", "LearnSpell 10938", "SetPlayerPower 5000 5000 0",
            "event SPELLS_CHANGED", "slash buffmode off" }, log)
        assert.are.equal(client.originals.IsSpellInSpellBook, client.C_SpellBook.IsSpellInSpellBook,
            "the spellbook is the simulator's own now")
    end)

    -- #160: the Forever profile has Forever's spell data, so the fixture no
    -- longer answers for the simulator: what a scenario reads is its own.
    it("leaves the buff's name and range to the simulator, for the buff and every other spell (white)", function()
        local States, _, client = load()
        States.Learn()
        assert.are.equal(client.originals.GetSpellName, client.C_Spell.GetSpellName)
        assert.are.equal(client.originals.IsSpellInRange, client.C_Spell.IsSpellInRange)
        assert.are.equal("simulator's GetSpellName", client.C_Spell.GetSpellName(10938))
        assert.are.equal("simulator's IsSpellInRange", client.C_Spell.IsSpellInRange("Power Word: Fortitude", "party1"))
        assert.are.equal("simulator's GetSpellName", client.C_Spell.GetSpellName(1243))
    end)

    it("leaves the group spell's name and range to the simulator too, and answers only whether it can be cast "
        .. "(white, #611)", function()
        local States, _, client = load({ lenient = true })
        -- The fixture answers the game's global, which the stand-in lacks, and C_Spell's.
        local before, beforeC = _G.IsUsableSpell, client.C_Spell.IsSpellUsable
        local real = function() return false, false end
        _G.IsUsableSpell, client.C_Spell.IsSpellUsable = real, real
        local ok, err = pcall(function()
            States.ListGroupCast.Set()
            assert.are.equal(client.originals.GetSpellName, client.C_Spell.GetSpellName)
            assert.are.equal(client.originals.IsSpellInRange, client.C_Spell.IsSpellInRange)
            for _, ask in ipairs({ _G.IsUsableSpell, client.C_Spell.IsSpellUsable }) do
                assert.are.same({ true, false }, { ask(States.GROUP_SPELL.id) }, "the group spell")
                assert.are.same({ true, false }, { ask(States.GROUP_SPELL.name) }, "by name too")
                assert.are.same({ false, false }, { ask(10938) }, "any other spell is the simulator's to answer")
            end
            States.ListGroupCast.Undo()
            assert.are.equal(real, _G.IsUsableSpell)
            assert.are.equal(real, client.C_Spell.IsSpellUsable)
            assert.are.equal(client.originals.GetSpellName, client.C_Spell.GetSpellName)
        end)
        _G.IsUsableSpell, client.C_Spell.IsSpellUsable = before, beforeC
        assert.is_true(ok, tostring(err))
    end)

    it("puts everything back on Unlearn: the spell, the class and your mana (white)", function()
        local States, log, client = load()
        States.Learn()
        States.Unlearn()
        assert.are.same({ "SetPlayerClass 5", "LearnSpell 10938", "SetPlayerPower 5000 5000 0",
            "event SPELLS_CHANGED", "slash buffmode off",
            "UnlearnSpell 10938", "SetPlayerClass 2", "SetPlayerPower 480 500 0", "event SPELLS_CHANGED" }, log)
        assert.are.equal(client.originals.GetSpellName, client.C_Spell.GetSpellName)
        assert.are.equal(client.originals.IsSpellInRange, client.C_Spell.IsSpellInRange)
        assert.are.equal(2, client.class)
    end)

    -- #627: a Priest's own spells hold Inner Fire, which the addon would offer
    -- as "You" next to what a state sets up.
    it("turns your self-buffs off while the buff is taught, and puts your own choice back (white, #627)", function()
        for _, yours in ipairs({ true, false }) do
            local db = { buffBack = { selfBuffs = yours } }
            local States = load({ db = db })
            States.Learn()
            assert.is_false(db.buffBack.selfBuffs)
            States.Learn()
            States.Unlearn()
            assert.are.equal(yours, db.buffBack.selfBuffs)
        end
    end)

    it("teaches the buff with no saved settings to change, and with unreadable ones (black, #627)", function()
        for _, db in ipairs({ {}, { buffBack = "broken" } }) do
            local States, log = load({ db = db })
            States.Learn()
            States.Unlearn()
            assert.are.equal(9, #log)
        end
    end)

    -- #627: the taught rank costs more than the simulator's level 20 player
    -- has, and a button short of mana only waits, lending no key.
    it("gives mana enough for the taught rank, by the game's own cost, and for Resurrection (white, #627)", function()
        local States = load()
        local file = assert(io.open("scripts/data/forever-spells-extended.json", "rb"))
        local data = file:read("*a")
        file:close()
        local cost
        local prices = data:match('"SpellPower":(%b{})')
        for power in prices:sub(2):gmatch("%b{}") do
            if power:find('"SpellID":' .. States.SPELL.id .. "}", 1, true) then
                cost = tonumber(power:match('"ManaCost":(%d+)'))
            end
        end
        assert.is_true(type(cost) == "number" and cost > 500, "the taught rank's cost, more than the simulator gives")
        assert.is_true(States.MANA >= cost)
        assert.is_true(States.MANA >= States.REZ.cost)
    end)

    it("does nothing on a second Learn or an Unlearn with nothing learned (black)", function()
        local States, log = load()
        States.Unlearn()
        States.Learn()
        States.Learn()
        assert.are.same({ "SetPlayerClass 5", "LearnSpell 10938", "SetPlayerPower 5000 5000 0",
            "event SPELLS_CHANGED", "slash buffmode off" }, log)
    end)
end)

describe("UI scenarios: the player's seeded buffs on wow-ui-sim (#223)", function()
    it("takes every Fortitude off the player, the simulator's random 21562 too, and no other buff (white)", function()
        local States, log, client = load()
        client.auras = { { spellId = 1459 }, { spellId = 21562 }, { spellId = 10938 }, { spellId = 21564 } }
        States.NoFortitude()
        assert.are.same({ { spellId = 1459 } }, client.auras)
        assert.are.same({ "RemoveBuff 10938", "RemoveBuff 10937", "RemoveBuff 2791", "RemoveBuff 1245",
            "RemoveBuff 1244", "RemoveBuff 1243", "RemoveBuff 21564", "RemoveBuff 21562" }, log)
    end)

    it("does nothing when the player wears none (white)", function()
        local States, _, client = load()
        client.auras = { { spellId = 1459 } }
        States.NoFortitude()
        assert.are.same({ { spellId = 1459 } }, client.auras)
    end)

    it("fails loudly when a Fortitude stays, so a scenario can't pass or fail by chance (black)", function()
        local States, _, client = load()
        client.auras = { { spellId = 1459 }, { spellId = 21562 } }
        client.stubborn = true
        assert.has_error(function() States.NoFortitude() end, "the player still wears Fortitude (21562)")
    end)

    it("is done by the buff mode state's setup, whatever the simulator seeded (white)", function()
        local States, log, client = load({ lenient = true })
        client.auras = { { spellId = 21562 }, { spellId = 1459 } }
        States.GroupMissing.Set()
        assert.are.same({ { spellId = 1459 } }, client.auras, "no Fortitude is left once the state is set")
        assert.is_true(table.concat(log, "\n"):find("RemoveBuff 21562", 1, true) ~= nil)
    end)

    -- #627: since 670c1fd most starts wear a Well Fed the addon counts, which
    -- took the food part off the longest reasons the button can show.
    it("takes the seeded Well Fed off where a state shows the longest reasons (white, #627)", function()
        for _, name in ipairs({ "LongReason", "PassersByNameplates" }) do
            local cvar, global, pvp = _G.C_CVar, _G.GetCVar, _G.UnitIsPVP
            local ok, err = pcall(function()
                local States, log, client = load({ lenient = true, db = { buffBack = {} } })
                client.auras = { { spellId = 19705 }, { spellId = 1459 } }
                States[name].Set()
                for _, aura in ipairs(client.auras) do assert.are_not.equal(19705, aura.spellId, name) end
                assert.are.equal("slash buffmode on", log[#log], name .. ": before buff mode turns on")
            end)
            _G.C_CVar, _G.GetCVar, _G.UnitIsPVP = cvar, global, pvp
            assert(ok, err)
        end
    end)

    -- #627's testing review: the two longest reasons leaned on weapon and food
    -- settings another scenario left on, so their screenshots lacked both parts.
    it("turns weapon and food buffs on itself for the longest reasons, and puts all of it back (white, #627)", function()
        local Pages = setmetatable({}, { __index = _G })
        setfenv(assert(loadfile("uitests/pages.lua")), Pages)()
        for _, name in ipairs({ "LongReason", "PassersByNameplates" }) do
            local cvar, global, pvp, items = _G.C_CVar, _G.GetCVar, _G.UnitIsPVP, _G.C_Item
            local ok, err = pcall(function()
                local real = function(item) return "simulator's " .. item end
                _G.C_Item = { GetItemNameByID = real }
                local function Settings()
                    return { weaponBuffs = false, weaponMain = "none", weaponOff = "none", foodBuffs = false, foodItem = 0 }
                end
                local db = { buffBack = Settings() }
                local States = load({ lenient = true, db = db })
                assert.are.same({ item = Pages.FriendlyForeverUIPages.FOOD, name = Pages.FriendlyForeverUIPages.FOOD_NAME },
                    States.FOOD, "the longest food name, as the options page shows it")
                States[name].Set()
                States[name].Set() -- a second Set keeps the first one's saved settings
                local on = db.buffBack
                assert.are.same({ true, "wizardOil", "sharpening", true, States.FOOD.item },
                    { on.weaponBuffs, on.weaponMain, on.weaponOff, on.foodBuffs, on.foodItem }, name)
                assert.are.equal(States.FOOD.name, C_Item.GetItemNameByID(States.FOOD.item))
                assert.are.equal("simulator's 5", C_Item.GetItemNameByID(5), "every other item is the simulator's")
                States[name].Undo()
                for key, value in pairs(Settings()) do assert.are.equal(value, db.buffBack[key], name .. ": " .. key) end
                assert.are.equal(real, C_Item.GetItemNameByID, name)
            end)
            _G.C_CVar, _G.GetCVar, _G.UnitIsPVP, _G.C_Item = cvar, global, pvp, items
            assert(ok, err)
        end
    end)

    it("fails loudly when the Well Fed stays (black, #627)", function()
        local States, _, client = load()
        client.auras = { { spellId = 19705 } }
        client.stubborn = true
        assert.has_error(function() States.NoWellFed() end, "the player still wears Well Fed (19705)")
    end)

    it("takes off only a Well Fed the addon counts (FoodBuffs.lua) (white, #627)", function()
        local States = load()
        local ns = require("spec.support.wow").boot()
        for _, id in ipairs(States.WELL_FED_IDS) do assert.is_true(ns.FoodBuffs.WELL_FED[id]) end
    end)

    it("removes exactly the IDs the addon counts as Priest Fortitude (BuffData.lua), so a rank change can't leave one (white)", function()
        local States = load()
        local ns = { Util = {} }
        assert(loadfile("BuffTable.lua"))("FriendlyForever", ns)
        assert(loadfile("BuffData.lua"))("FriendlyForever", ns)
        local expected = {}
        for _, buff in ipairs(ns.BuffData.CLASSES.PRIEST) do
            if buff.key == "fortitude" then
                for _, id in ipairs(buff.ranks) do expected[#expected + 1] = id end
                for _, id in ipairs(buff.group) do expected[#expected + 1] = id end
            end
        end
        local removed = {}
        for _, id in ipairs(States.FORTITUDE_IDS) do removed[#removed + 1] = id end
        table.sort(expected)
        table.sort(removed)
        assert.are.same(expected, removed)
    end)
end)

-- #362: the button holding a buff asked for in chat, for its screenshot and
-- scenario. The state switches requests on as the Buff Back tab's checkbox
-- does, and has a stranger you target whisper a request the addon reads.
describe("UI scenarios: a buff asked for in chat (#362)", function()
    it("switches requests on, targets the stranger, then fires their whisper, with their whole name (white)", function()
        local db = { buffBack = { requests = false } }
        local States, log, client = load({ lenient = true, db = db })
        States.Requested.Set()
        assert.is_true(db.buffBack.requests)
        local whole = table.concat(log, "\n")
        local on = whole:find("slash on\n", 1, true)
        local target = whole:find("SetTarget " .. States.ASKER, 1, true)
        local whisper = whole:find("event CHAT_MSG_WHISPER", 1, true)
        assert.is_truthy(on and target and whisper and on < whisper and target < whisper, whole)
        local fired = client.fired[#client.fired]
        assert.are.same({ "CHAT_MSG_WHISPER", States.ASKED, "Ingrid-Halvorsen" }, fired)
    end)

    it("puts the setting back as it was, and lets a request still on the button go (white)", function()
        for _, before in ipairs({ false, true }) do
            local db = { buffBack = { requests = before } }
            local States, log = load({ lenient = true, db = db })
            States.Requested.Set()
            States.Requested.Undo()
            assert.are.equal(before, db.buffBack.requests)
            assert.is_truthy(table.concat(log, "\n"):find("ClearTarget", 1, true))
            -- A second Undo changes nothing.
            db.buffBack.requests = "kept"
            States.Requested.Undo()
            assert.are.equal("kept", db.buffBack.requests)
        end
    end)

    it("is a request the addon reads: the button names who asked over the longest buff name (white)", function()
        local States = load({ lenient = true, db = { buffBack = {} } })
        local wow = require("spec.support.wow")
        local ns = wow.boot({ before = function(state)
            state.class = "PRIEST"
            state.knownSpells = { [States.SPELL.id] = true }
        end })
        ns.Requests.SetEnabled(true)
        local first, last = States.ASKER:match("^(%S+) (%S+)$")
        wow.addUnit("target", { name = first, surname = last, id = first .. "-" .. last, class = "WARRIOR" })
        wow.whisper(States.ASKED, first .. "-" .. last)
        local button = ns.BuffButton.Frame()
        assert.is_true(button:IsShown())
        assert.are.equal(States.ASKER, button.title:GetText())
        assert.are.equal("asked for " .. States.SPELL.name, button.subtitle:GetText())
    end)
end)

-- #424: the button and its list holding a weapon buff (#45), for its
-- screenshot and scenario. The simulator has no bags or weapon enchants to
-- set up, so the state answers those reads for its own items while it's set,
-- and leaves every other question to the simulator.
describe("UI scenarios: a weapon buff picked in the list (#424)", function()
    local NAMES = { "GetWeaponEnchantInfo", "GetInventoryItemID", "GetItemInfoInstant", "GetItemSpell", "GetItemCount",
        "IsUsableItem" }
    local ITEM_NAMES = { "GetItemInfoInstant", "GetItemSpell", "GetItemCount", "IsUsableItem", "GetItemNameByID",
        "GetWeaponEnchantInfo" }

    -- The simulator's own functions, each answering its name, and a list
    -- with your weapon buff's row; put back after fn.
    local function withClient(fn)
        local saved = { C_Item = _G.C_Item, FriendlyForeverBuffList = _G.FriendlyForeverBuffList }
        local originals = { C_Item = {} }
        for _, name in ipairs(NAMES) do
            saved[name] = _G[name]
            originals[name] = function() return "simulator's " .. name end
            _G[name] = originals[name]
        end
        _G.C_Item = {}
        for _, name in ipairs(ITEM_NAMES) do
            originals.C_Item[name] = function() return "simulator's C_Item." .. name end
            _G.C_Item[name] = originals.C_Item[name]
        end
        local clicked = {}
        local function row(text)
            return { text = { GetText = function() return text end }, IsShown = function() return true end,
                GetScript = function() return function() clicked[#clicked + 1] = text end end }
        end
        _G.FriendlyForeverBuffList = { rows = { row("Sigrun Aasen: Power Word: Fortitude"),
            row("You: Elemental Sharpening Stone (main)") } }
        local ok, err = pcall(fn, originals, clicked)
        for name, value in pairs(saved) do _G[name] = value end
        assert.is_true(ok, tostring(err))
    end

    it("answers the weapon reads for its own items only, then picks your row in the list (white)", function()
        withClient(function(originals, clicked)
            local db = { buffBack = { weaponBuffs = false, weaponMain = "none", selfBuffs = true } }
            local States, log = load({ lenient = true, db = db })
            local W = States.WEAPON
            States.WeaponOffer.Set()
            assert.are.same({ true, W.kind, false },
                { db.buffBack.weaponBuffs, db.buffBack.weaponMain, db.buffBack.selfBuffs })
            local enchants = { GetWeaponEnchantInfo() }
            assert.is_false(enchants[1], "the main hand has an enchant")
            assert.is_false(enchants[5], "the off hand has an enchant")
            assert.are.same({}, _G.C_Item.GetWeaponEnchantInfo(0), "the main hand has an enchant (#619)")
            assert.are.same({}, _G.C_Item.GetWeaponEnchantInfo(1), "the off hand has an enchant (#619)")
            assert.are.equal(W.weapon, GetInventoryItemID("player", W.slot))
            assert.are.equal("simulator's GetInventoryItemID", GetInventoryItemID("player", 17))
            assert.are.equal("simulator's GetInventoryItemID", GetInventoryItemID("target", W.slot))
            for _, holder in ipairs({ _G, _G.C_Item }) do
                assert.are.equal(2, select(6, holder.GetItemInfoInstant(W.weapon)), "the axe isn't a weapon")
                assert.are.equal(0, select("#", holder.GetItemSpell(W.weapon)), "the axe has a Use")
                assert.are.equal(W.count, holder.GetItemCount(W.item))
                assert.is_true(holder.IsUsableItem(W.item))
                -- Any other item is the simulator's to count.
                local own = holder == _G and originals or originals.C_Item
                assert.are.equal(own.GetItemCount(), holder.GetItemCount(17020))
            end
            assert.are.equal("simulator's GetItemSpell", GetItemSpell(W.item))
            assert.are.equal("simulator's GetItemInfoInstant", GetItemInfoInstant(W.item))
            assert.are.equal("simulator's IsUsableItem", IsUsableItem(17020))
            assert.are.equal(W.name, _G.C_Item.GetItemNameByID(W.item))
            assert.are.equal("simulator's C_Item.GetItemNameByID", _G.C_Item.GetItemNameByID(17020))
            -- The favour first, then buff mode, then your row picked.
            local whole = table.concat(log, "\n")
            local target = whole:find("SetTarget " .. States.WEAPONSTRANGER, 1, true)
            local aura = whole:find("event UNIT_AURA", 1, true)
            local mode = whole:find("slash buffmode on", 1, true)
            assert.is_truthy(target and aura and mode and target < aura and aura < mode, whole)
            assert.are.same({ "You: Elemental Sharpening Stone (main)" }, clicked)
        end)
    end)

    it("puts every read and setting back on Undo, ends buff mode, and a second Undo changes nothing (white)", function()
        withClient(function(originals)
            local db = { buffBack = { weaponBuffs = false, weaponMain = "none", selfBuffs = true } }
            local States, log = load({ lenient = true, db = db })
            States.WeaponOffer.Set()
            States.WeaponOffer.Set() -- a second Set keeps the first one's saved reads
            States.WeaponOffer.Undo()
            assert.are.same({ weaponBuffs = false, weaponMain = "none", selfBuffs = true }, db.buffBack)
            for _, name in ipairs(NAMES) do assert.are.equal(originals[name], _G[name], name) end
            for _, name in ipairs(ITEM_NAMES) do assert.are.equal(originals.C_Item[name], _G.C_Item[name], name) end
            local whole = table.concat(log, "\n")
            assert.is_truthy(whole:find("slash buffmode off", 1, true), whole)
            assert.is_truthy(whole:find("ClearTarget", 1, true), whole)
            db.buffBack.weaponMain = "kept"
            States.WeaponOffer.Undo()
            assert.are.equal("kept", db.buffBack.weaponMain)
        end)
    end)

    it("fails loudly when the list has no row for your weapon buff (black)", function()
        withClient(function()
            _G.FriendlyForeverBuffList = { rows = {} }
            local States = load({ lenient = true, db = { buffBack = {} } })
            assert.has_error(function() States.WeaponOffer.Set() end, "the list has no row for your weapon buff")
            States.WeaponOffer.Undo()
        end)
    end)

    it("is a state the screenshot job stages and shoots as button-weapon, like every shown state (white)", function()
        local States = load({ lenient = true, db = { buffBack = {} } })
        local workflow = require("spec.support.wow").readFile(".github/workflows/ui-sim.yml")
        local list = workflow:match("\n%s*for state in ([%w ]+); do\n%s*{ cat uitests/button_states%.lua;")
        assert.is_truthy(list, "no staging loop over the button states")
        local staged = {}
        for name in list:gmatch("%S+") do staged[name] = true end
        local shown = {}
        for name in pairs(States.SHOWN) do shown[name] = true end
        assert.are.same(shown, staged, "the staged states aren't the ones Show knows")
        assert.is_true(staged.weapon)
        local all = workflow:match("shoot_all%(%) {\n(.-)\n%s*}\n")
        assert.is_truthy(all, "no shoot_all")
        for name in pairs(shown) do
            assert.is_truthy(all:find("\n%s*shoot button%-" .. name .. " %-%-exec%-lua @/shot%-lua/" .. name .. "%.lua\n"),
                "button-" .. name .. " isn't shot from its staged script")
        end
    end)

    it("is set up and hovered by Show, so the shot has the tooltip; an unknown state is an error (white, black)", function()
        withClient(function(_, clicked)
            local hovered = {}
            local before = _G.FriendlyForeverBuffButton
            _G.FriendlyForeverBuffButton = {
                GetScript = function(_, script) return function() hovered[#hovered + 1] = script end end,
                GetAttribute = function() return nil end, -- holding no macro, for Undo
            }
            local ok, err = pcall(function()
                local db = { buffBack = { weaponBuffs = false } }
                local States = load({ lenient = true, db = db })
                States.Show("weapon")
                assert.is_true(db.buffBack.weaponBuffs)
                assert.are.same({ "You: Elemental Sharpening Stone (main)" }, clicked)
                assert.are.same({ "OnEnter" }, hovered)
                States.WeaponOffer.Undo()
                assert.has_error(function() States.Show("nope") end, "no button state called nope")
            end)
            _G.FriendlyForeverBuffButton = before
            assert.is_true(ok, tostring(err))
        end)
    end)

    it("is the offer the addon makes from those answers: the best stone, and the words the scenario expects (white)", function()
        local States = load({ lenient = true, db = { buffBack = {} } })
        local W = States.WEAPON
        local wow = require("spec.support.wow")
        local ns = wow.boot({ db = { buffBack = { weaponBuffs = true, weaponMain = W.kind, selfBuffs = false } },
            before = function(state)
                state.class = "PRIEST"
                state.items = { [W.item] = W.count }
                state.itemNames = { [W.item] = W.name }
            end })
        -- The stone is the best of its kind, offered first; the hand is the main hand.
        assert.are.equal(W.item, ns.WeaponBuffs.KINDS[W.kind].items[1][1])
        assert.are.same({ W.slot, W.hand }, { ns.WeaponBuffs.HANDS[1].slot, ns.WeaponBuffs.HANDS[1].words })
        SlashCmdList.FRIENDLYFOREVER("buffmode on")
        local button = ns.BuffButton.Frame()
        assert.are.equal("You", button.title:GetText())
        assert.are.equal(W.name .. " on your " .. W.hand, button.subtitle:GetText())
        assert.are.equal(("/use item:%d\n/use %d"):format(W.item, W.slot),
            button:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText))
        local list = ns.BuffList.Frame()
        assert.are.equal(("> You: %s (%s)"):format(W.name, W.row), list.rows[1].text:GetText())
    end)
end)

-- #500: a druid in a form, for the shift back, a refused one and the key's click to buff.
describe("UI scenarios: a druid in a form (#500, #452, #495)", function()
    local function withButton(fn)
        local saved = { button = _G.FriendlyForeverBuffButton, form = _G.GetShapeshiftForm,
            info = _G.GetShapeshiftFormInfo, id = _G.GetShapeshiftFormID, C_Spell = _G.C_Spell }
        local pressed = {}
        _G.FriendlyForeverBuffButton = {
            GetScript = function(_, script)
                return function(_, mouseButton, isDown)
                    pressed[#pressed + 1] = { script, mouseButton, isDown }
                end
            end,
            GetAttribute = function() return nil end,
        }
        _G.GetShapeshiftForm = function() return "simulator's form" end
        _G.GetShapeshiftFormInfo = function() return "simulator's info" end
        _G.GetShapeshiftFormID = function() return "simulator's id" end
        local ok, err = pcall(fn, pressed)
        _G.FriendlyForeverBuffButton, _G.GetShapeshiftForm = saved.button, saved.form
        _G.GetShapeshiftFormInfo, _G.GetShapeshiftFormID, _G.C_Spell = saved.info, saved.id, saved.C_Spell
        assert.is_true(ok, tostring(err))
    end

    it("shows the three states, each staged and shot by name (white)", function()
        local States = load({ lenient = true, db = { buffBack = {} } })
        assert.are.equal(States.FormBack, States.SHOWN.formback)
        assert.are.equal(States.FormRefused, States.SHOWN.formrefused)
        assert.are.equal(States.FormKey, States.SHOWN.formkey)
        -- The tooltip is drawn over the mode line, so only the shift back's shot hovers (#500).
        assert.is_function(States.FormBack.Hover)
        assert.is_nil(States.FormRefused.Hover)
        assert.is_nil(States.FormKey.Hover)
    end)

    it("leaves the form on a buff press, then buffs you, then presses again for the refusal (white)", function()
        withButton(function(pressed)
            local db = { buffBack = { fastCastInForm = false } }
            local States, log = load({ lenient = true, db = db })
            States.FormRefused.Set()
            assert.is_true(db.buffBack.fastCastInForm)
            assert.are.equal(2, #pressed, "a buff press, then a press of the shift back")
            assert.are.same({ "PreClick", "LeftButton", false }, pressed[1])
            local whole = table.concat(log, "\n")
            local sent = whole:find("event UNIT_SPELLCAST_SENT", 1, true)
            local buff = whole:find("AddBuff 9885", 1, true)
            local error = whole:find("event UI_ERROR_MESSAGE", 1, true)
            assert.is_truthy(sent and buff and error and sent < buff and buff < error, whole)
            -- Out of the form by now; the refusal's text is the long one.
            assert.are.equal(0, GetShapeshiftForm())
            States.FormRefused.Undo()
            assert.are.equal("simulator's form", GetShapeshiftForm())
            assert.is_false(db.buffBack.fastCastInForm)
        end)
    end)

    it("answers the form reads for its own form only, and the key's state never presses (white)", function()
        withButton(function(pressed)
            local db = { buffBack = {} }
            local States = load({ lenient = true, db = db })
            States.FormKey.Set()
            assert.are.equal(0, #pressed)
            assert.is_false(db.buffBack.fastCastInForm, "the key waits only with the setting off")
            assert.are.equal(1, GetShapeshiftForm())
            assert.are.equal(States.FORM.spell, select(4, GetShapeshiftFormInfo(1)))
            assert.are.equal("simulator's info", GetShapeshiftFormInfo(2))
            assert.are.equal("Dire Bear Form", States.FORM.name)
            States.FormKey.Undo()
        end)
    end)
end)

describe("UI scenarios: passers-by stopped for want of friendly nameplates (#521)", function()
    it("answers \"0\" for that setting alone, turns passers-by and buff mode on, and Undo puts all back (white)",
        function()
        local cvar, global = _G.C_CVar, _G.GetCVar
        local realGet = function(name) return "1 " .. name end
        local realGlobal = function(name) return "g " .. name end
        _G.C_CVar, _G.GetCVar = { GetCVar = realGet }, realGlobal
        local ok, err = pcall(function()
            local db = { buffBack = { passersBy = false } }
            local States, log = load({ lenient = true, db = db })
            assert.are.equal(States.PassersByNameplates, States.SHOWN.passersby)
            States.PassersByNameplates.Set()
            assert.are.equal("0", _G.C_CVar.GetCVar("nameplateShowFriendlyPlayers"))
            assert.are.equal("0", _G.GetCVar("nameplateShowFriendlyPlayers"))
            assert.are.equal("1 autoLootDefault", _G.C_CVar.GetCVar("autoLootDefault"), "every other setting is the client's")
            assert.is_true(db.buffBack.passersBy)
            local slashes = {}
            for _, entry in ipairs(log) do
                if entry:find("^slash ") then slashes[#slashes + 1] = entry end
            end
            -- Off first by Learn (#627), then on for the state itself.
            assert.are.same({ "slash buffmode off", "slash buffmode on" }, slashes)
            States.PassersByNameplates.Undo()
            assert.are.equal(realGet, _G.C_CVar.GetCVar)
            assert.are.equal(realGlobal, _G.GetCVar)
            assert.is_false(db.buffBack.passersBy)
        end)
        _G.C_CVar, _G.GetCVar = cvar, global
        assert(ok, err)
    end)
end)

-- #599, #606: a dead party member to resurrect, on the resurrect button.
describe("UI scenarios: a dead party member to resurrect (#599, #606)", function()
    local GLOBALS = { "UnitIsDeadOrGhost", "UnitIsGhost", "UnitIsDead", "UnitIsFeignDeath",
        "UnitHasIncomingResurrection", "UnitIsConnected", "UnitIsPVP", "UnitPower" }

    it("kills the member and sets your mana with the simulator's own calls, answers three C_Spell reads for "
        .. "Resurrection alone, replaces no unit global, and Undo puts all back (white)", function()
        local saved = { C_Spell = _G.C_Spell, C_SpellBook = _G.C_SpellBook }
        local originals = {}
        for _, name in ipairs(GLOBALS) do
            saved[name] = _G[name]
            originals[name] = function() return "simulator's " .. name end
            _G[name] = originals[name]
        end
        saved.UnitPowerMax = _G.UnitPowerMax
        _G.UnitPower = function(unit, kind) if unit == "player" and kind == 0 then return 321 end end
        originals.UnitPower = _G.UnitPower
        _G.UnitPowerMax = function(unit, kind) if unit == "player" and kind == 0 then return 4321 end end
        local spell = { GetSpellName = function() return "simulator's GetSpellName" end,
            IsSpellInRange = function() return "simulator's IsSpellInRange" end,
            IsSpellUsable = function() return "simulator's IsSpellUsable" end }
        local book = { IsSpellInSpellBook = function() return "simulator's IsSpellInSpellBook" end }
        local spellCopy, bookCopy = {}, {}
        for k, v in pairs(spell) do spellCopy[k] = v end
        for k, v in pairs(book) do bookCopy[k] = v end
        _G.C_Spell, _G.C_SpellBook = spell, book
        local ok, err = pcall(function()
            local db = { buffBack = { resurrect = false } }
            local States, log = load({ lenient = true, db = db })
            local R = States.REZ
            assert.are.equal(States.Resurrect, States.SHOWN.resurrect)
            States.Resurrect.Set()
            States.Resurrect.Set() -- a second Set keeps the first one's saved reads
            assert.is_true(db.buffBack.resurrect)
            -- No unit global is replaced: Blizzard's frames read them (#601's testing review).
            for _, name in ipairs(GLOBALS) do assert.are.equal(originals[name], _G[name], name) end
            assert.are.same(bookCopy.IsSpellInSpellBook, book.IsSpellInSpellBook, "the spellbook is the simulator's")
            local whole = table.concat(log, "\n")
            for _, call in ipairs({ "LearnSpell " .. R.id, ("SetPlayerPower %d %d 0"):format(R.mana, R.mana), "KillPartyMember 1", "slash buffmode on" }) do
                assert.is_truthy(whole:find(call, 1, true), call .. " in " .. whole)
            end
            assert.are.equal(R.name, C_Spell.GetSpellName(R.id))
            assert.is_true(C_Spell.IsSpellInRange(R.id, "party1"))
            assert.is_true(C_Spell.IsSpellInRange(R.name, "party1"))
            assert.are.same({ true }, { C_Spell.IsSpellUsable(R.id) }, "castable, and not short of mana (#640)")
            -- Everything else is the simulator's.
            assert.are.equal("simulator's GetSpellName", C_Spell.GetSpellName(10938))
            assert.are.equal("simulator's IsSpellInRange", C_Spell.IsSpellInRange(R.id, "party2"))
            assert.are.equal("simulator's IsSpellUsable", C_Spell.IsSpellUsable(10938))
            States.Resurrect.Undo()
            assert.is_false(db.buffBack.resurrect)
            for k, v in pairs(spellCopy) do assert.are.equal(v, spell[k], k) end
            whole = table.concat(log, "\n")
            for _, call in ipairs({ "ResPartyMember 1", "SetPlayerPower 321 4321 0", "UnlearnSpell " .. R.id, "slash buffmode off" }) do
                assert.is_truthy(whole:find(call, 1, true), call)
            end
            db.buffBack.resurrect = "kept"
            States.Resurrect.Undo()
            assert.are.equal("kept", db.buffBack.resurrect, "a second Undo changes nothing")
            -- Out of range (#640), until they come closer; Undo leaves the next state in range.
            assert.are.equal(States.ResurrectDimmed, States.SHOWN.resurrectdimmed)
            States.ResurrectDimmed.Set()
            assert.is_false(C_Spell.IsSpellInRange(R.id, "party1"))
            States.ResurrectDimmed.ComeCloser()
            assert.is_true(C_Spell.IsSpellInRange(R.id, "party1"))
            States.ResurrectDimmed.Undo()
            States.ResurrectDimmed.Set()
            States.ResurrectDimmed.Undo()
            States.Resurrect.Set()
            assert.is_true(C_Spell.IsSpellInRange(R.id, "party1"), "in range again after a dimmed state")
            States.Resurrect.Undo()
        end)
        for name, value in pairs(saved) do _G[name] = value end
        assert.is_true(ok, tostring(err))
    end)

    it("is the offer the addon makes from those answers: the words and macro the scenario expects (white)", function()
        local States = load({ lenient = true, db = { buffBack = {} } })
        local R = States.REZ
        local wow = require("spec.support.wow")
        local first, last = States.DEAD:match("^(%S+) (.+)$")
        local ns = wow.boot({ db = { buffBack = { resurrect = true } }, before = function(state)
            state.class = "PRIEST"
            state.knownSpells = { [R.id] = true }
            state.mana = R.mana
        end })
        wow.setGroup("party", { first .. "-" .. last })
        wow.state.units.party1.dead = true
        assert.are.equal(R.name, wow.SPELL_NAMES[R.id])
        assert.is_true(wow.RESURRECT[R.id].cost <= R.mana)
        SlashCmdList.FRIENDLYFOREVER("buffmode on")
        local button = ns.ResurrectButton.Frame()
        assert.are.equal(_G.FriendlyForeverResurrectButton, button, "the name the scenario finds it by")
        assert.are.equal(States.MACRO_ATTRIBUTE, ns.ResurrectButton.SECURE_ATTRIBUTE.macroText)
        assert.is_true(button:IsShown())
        assert.are.equal("Resurrect " .. first, button.title:GetText())
        assert.are.equal(R.name .. " on " .. States.DEAD, button.subtitle:GetText())
        assert.are.equal("/cast [@party1,dead,nocombat] " .. R.name, button:GetAttribute(States.MACRO_ATTRIBUTE))
        -- Out of range, then closer (#640): what the dimmed scenario expects.
        wow.state.units.party1.outOfSpellRange = true
        ns.ResurrectButton.Refresh()
        assert.are.equal("(out of range)", button.result:GetText())
        assert.are.equal(0.5, button.title:GetAlpha())
        wow.state.units.party1.outOfSpellRange = nil
        assert.is_true(States.REZ_RECHECK_SECONDS > ns.ResurrectButton.RECHECK_SECONDS)
        wow.advance(States.REZ_RECHECK_SECONDS)
        assert.are.equal(1, button.title:GetAlpha())
        local buffMacro = ns.BuffButton.Frame():GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText)
        assert.is_falsy(buffMacro and buffMacro:find(R.name, 1, true), "the buff button holds no resurrection")
        assert.is_true(#first <= 12, "a Forever first name is at most 12 letters")
    end)
end)
