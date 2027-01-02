-- The buff-back button's real states, set up in the UI simulator the way the
-- game would make them (#83): someone outside your group buffs you, or a
-- group member is missing your buff. The scenarios (scenarios.lua) check
-- them, and the screenshot job shows them: it runs this file, then
-- FriendlyForeverUIStates.Show("<state>"), through --exec-lua. So this file
-- only defines things, and calls no test().
--
-- The simulator loads the test files in name order, so this one comes before
-- scenarios.lua and FriendlyForeverUIStates is there when they run.
--
-- The simulator (wow-ui-sim 670c1fd, #627; its Forever profile since
-- 936d5f5, #160) plays WoW Forever, with Forever's spell data: it names our
-- buffs and answers their range itself (in range of every unit it shows: it
-- has no distance model). While a state is set up,
-- the spellbook fixture (Learn) only teaches the player the buff, with
-- A_Admin.LearnSpell, as a Priest.
--
-- What it still can't model, and how this file gets around it:
--   - A_Admin.AddBuff fires UNIT_AURA as a full update with no list of what
--     is new, where the game names a buff just put on you in addedAuras. The
--     buff is added with it, as your own, so the aura is real for Blizzard's
--     frames too. Then UNIT_AURA is fired again with that aura in addedAuras,
--     naming the caster's unit token as the game would, or a bad value (#98).
--     Up to f244c42 the aura data couldn't name another caster at all; since
--     670c1fd it names the one given to AddBuff (#627).
--   - A_Admin.SetInCombat fires PLAYER_REGEN_DISABLED after the lockdown
--     starts; the game fires it just before. See Combat.
--   - Time runs on the simulator's manual clock (A_Admin.SetManualClock),
--     moved on only by Advance, so the login grace and the result line under
--     the button pass whatever the runner's speed.
--   - It has no bags to fill and no weapon enchant to set (#424): while the
--     weapon buff state is set, it answers the weapon reads for its own stone
--     and axe (WeaponOffer), and leaves every other question to the simulator.
--
-- Each state's Undo puts back everything its Set did, except what the
-- simulator seeded at random and a Set removed (NoFortitude): no scenario
-- can rely on that.

local States = {}
FriendlyForeverUIStates = States

-- The buff the fixture teaches: Power Word: Fortitude, its highest rank
-- (BuffData.lua). Its hints are the longest the button shows:
-- "buffed you - give Power Word: Fortitude" and "missing your Power Word:
-- Fortitude" (#64).
States.SPELL = { id = 10938, name = "Power Word: Fortitude" }
States.PRIEST, States.WARRIOR = 5, 1 -- class indexes, as A_Admin takes them
States.STRANGER = "Aria Lindqvist"  -- buffs you from outside your group
States.GROUPMATE = "Brenna Holt"    -- in your party, missing your buff
-- Owed a favour in the list scenario: not Aria, whose thank-you the favour
-- scenarios leave waiting on this clock, so a buff from her owes nothing new.
States.LISTSTRANGER = "Eira Solvang"
-- Announcer.LOGIN_GRACE (10 seconds after logging in, nothing is thanked or
-- owed), and a second.
States.LOGIN_GRACE_SECONDS = 11
-- BuffButton.RESULT_SHOWN_SECONDS (4: how long a line such as "Let Aria go."
-- keeps the button up), and a second.
States.RESULT_SECONDS = 5

-- The secure attribute the button's macro is written to (BuffButton.lua).
States.MACRO_ATTRIBUTE = "*macrotext1"

local function Admin(name, ...)
    local fn = A_Admin and A_Admin[name]
    if type(fn) ~= "function" then error("the simulator has no A_Admin." .. name, 2) end
    return fn(...)
end

function States.Fire(event, ...)
    Admin("FireEvent", event, ...)
end

-- The manual clock, switched on once: from then on game time moves only here.
local clockOn, graceOver = false, false
function States.Advance(seconds)
    if not clockOn then
        -- It can be switched on only once; a second try fails, harmlessly.
        pcall(A_Admin.SetManualClock, GetTime())
        clockOn = true
    end
    Admin("AdvanceTime", seconds)
end

function States.PassLoginGrace()
    if graceOver then return end
    States.Advance(States.LOGIN_GRACE_SECONDS)
    graceOver = true
end

------------------------------------------------------------------------
-- The spellbook fixture
------------------------------------------------------------------------

local function Command(text)
    SlashCmdList.FRIENDLYFOREVER(text)
end

-- Mana enough for every rank a state offers: the taught one costs 1695, and
-- since wow-ui-sim 670c1fd the simulator's level 20 player has 500 and
-- C_Spell.IsSpellUsable weighs the cost, so the button would only wait
-- ("not enough mana"), with no key lent (#627's testing review).
States.MANA = 5000

local learned -- what Learn changed: { class, back, selfBuffs, mana, manaMax }

-- Make the player a Priest who knows Power Word: Fortitude. The class comes
-- first: since wow-ui-sim 670c1fd A_Admin.SetPlayerClass teaches the class's
-- own spells for the player's level and takes away its others, a rank taught
-- before it among them (#627). Those spells hold a self-buff (Inner Fire),
-- which would put "You" on the button and in the list next to what a state
-- sets up, and turn buff mode on by itself, so "Offer my self-buffs" is off
-- until Unlearn: the states are about the taught buff alone. Buff mode is
-- turned off last, as by the player: between states the simulator's own
-- player, a Paladin, now knows his blessings, and his party is missing them,
-- so the addon turns it on by itself whenever the clock moves. LearnSpell
-- (#100 item 2, fixed in wow-ui-sim d907b88) puts it in the spellbook the
-- simulator's C_SpellBook.IsSpellInSpellBook and IsSpellKnown read, and
-- fires nothing, so SPELLS_CHANGED is fired here, as the game does when your
-- spells change. The buff's name and range are the simulator's own, from
-- Forever's spell data (#100 items 7 and 8, fixed by wow-ui-sim 936d5f5's
-- Forever profile, #160): nothing answers for it here any more.
function States.Learn()
    if learned then return end
    local _, _, classId = UnitClass("player")
    local back = type(FriendlyForeverDB) == "table" and FriendlyForeverDB.buffBack
    learned = { class = classId, mana = UnitPower("player", 0), manaMax = UnitPowerMax("player", 0) }
    if type(back) == "table" then
        learned.back, learned.selfBuffs = back, back.selfBuffs
        back.selfBuffs = false
    end
    Admin("SetPlayerClass", States.PRIEST)
    Admin("LearnSpell", States.SPELL.id)
    Admin("SetPlayerPower", States.MANA, States.MANA, 0)
    States.Fire("SPELLS_CHANGED")
    Command("buffmode off")
end

function States.Unlearn()
    if not learned then return end
    Admin("UnlearnSpell", States.SPELL.id)
    if learned.class then Admin("SetPlayerClass", learned.class) end
    if type(learned.mana) == "number" and type(learned.manaMax) == "number" then
        Admin("SetPlayerPower", learned.mana, learned.manaMax, 0)
    end
    if learned.back then learned.back.selfBuffs = learned.selfBuffs end
    learned = nil
    States.Fire("SPELLS_CHANGED")
end

------------------------------------------------------------------------
-- Game events
------------------------------------------------------------------------

-- The player's aura for our spell, as the client reports it, or nil.
local function PlayerAura()
    for i = 1, 255 do
        local aura = C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
        if not aura then return nil end
        if aura.spellId == States.SPELL.id then return aura end
    end
end

-- Someone buffs you with our spell. sourceUnit is what the game names as
-- the caster: a unit token, or anything a damaged or unexpected event could
-- carry. The aura is added for real first (with no caster given, the
-- simulator names you), then UNIT_AURA names sourceUnit, as the game does for
-- a buff from your target, say.
function States.BuffedBy(sourceUnit)
    Admin("RemoveBuff", States.SPELL.id)
    Admin("AddBuff", States.SPELL.id, States.SPELL.name, "135987", 3600, 1)
    local real = PlayerAura()
    if not real then error("the simulator didn't add the buff", 2) end
    local aura = {}
    for key, value in pairs(real) do aura[key] = value end
    aura.sourceUnit = sourceUnit
    States.Fire("UNIT_AURA", "player", { isFullUpdate = false, addedAuras = { aura } })
end

function States.Unbuff()
    Admin("RemoveBuff", States.SPELL.id)
end

-- Target a player outside your group (classIndex: a Warrior by default), or
-- no one. SetTarget and ClearTarget fire PLAYER_TARGET_CHANGED themselves
-- (#100 item 4, fixed in wow-ui-sim d907b88).
function States.Target(name, classIndex)
    if name then
        Admin("SetTarget", name, 60, classIndex or States.WARRIOR, false)
    else
        Admin("ClearTarget")
    end
end

-- A fight starts or ends. The game fires PLAYER_REGEN_DISABLED just before
-- the lockdown starts, the addon's last chance to change its secure button,
-- and PLAYER_REGEN_ENABLED just after it ends. SetInCombat fires each after
-- it changes the state (#100 item 3, fixed in wow-ui-sim d907b88): right for
-- the end, too late for the start. So the start's event is fired here first,
-- and the simulator's own copy then comes a second time, in the lockdown.
-- That's kept rather than hidden: an extra event in a fight is the
-- pessimistic case, and the addon must take it in its stride (BuffButton's
-- Empty leaves the protected button's visibility alone in a lockdown).
function States.Combat(on)
    if on then
        States.Fire("PLAYER_REGEN_DISABLED")
    end
    Admin("SetInCombat", on)
end

-- The party as it was before the first change here, to put back: nil
-- until then. Every run starts in a party of four whose members wear buffs
-- (the scenario run too, since wow-ui-sim 936d5f5: #100 item 6, #160).
local savedParty

local function SaveParty()
    if savedParty then return end
    savedParty = {}
    for i = 1, 4 do
        local unit = "party" .. i
        if UnitExists(unit) then
            local _, _, classId = UnitClass(unit)
            savedParty[#savedParty + 1] = { name = UnitName(unit), class = classId, level = UnitLevel(unit) }
        end
    end
end

-- Join a party with one other member, newly made (so wearing no buffs), or
-- (no name) leave it. The simulator fires GROUP_ROSTER_UPDATE itself.
function States.Party(name, classIndex)
    SaveParty()
    Admin("SetPartySize", 0)
    if name then
        Admin("SetPartySize", 1)
        Admin("SetPartyMember", 1, name, classIndex or States.WARRIOR, 60)
    end
end

-- Join a party of these members (names, up to four), newly made, as Party does.
function States.PartyOf(names)
    SaveParty()
    Admin("SetPartySize", 0)
    Admin("SetPartySize", #names)
    for i, name in ipairs(names) do Admin("SetPartyMember", i, name, States.WARRIOR, 60) end
end

-- The auras that count as your own Power Word: Fortitude to the addon
-- (BuffData.lua's Priest "fortitude": every rank and the group version).
local FORTITUDE_IDS = { 10938, 10937, 2791, 1245, 1244, 1243, 21564, 21562 }
States.FORTITUDE_IDS = FORTITUDE_IDS -- for spec/uitests_states_spec.lua

-- The Well Fed the simulator can seed: since wow-ui-sim 670c1fd it is one of
-- those the addon knows (FoodBuffs.lua's WELL_FED_SPELLS), on most starts.
States.WELL_FED_IDS = { 19705 } -- for spec/uitests_states_spec.lua

-- Take every one of these buffs off the player, and fail loudly if one stays.
local function TakeOff(ids, what)
    for _, id in ipairs(ids) do Admin("RemoveBuff", id) end
    for i = 1, 255 do
        local aura = C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
        if not aura then return end
        for _, id in ipairs(ids) do
            if aura.spellId == id then error("the player still wears " .. what .. " (" .. id .. ")", 3) end
        end
    end
end

-- The simulator seeds the player with 4 to 6 random buffs when it starts
-- (docs/ui-simulator.md). Up to wow-ui-sim f244c42 its pool held Power Word:
-- Fortitude (21562), worn one start in five: then buff mode never offers you
-- your own Fortitude, and a scenario that expects "You" first flakes (#223).
-- Since 670c1fd the pool holds none, but a change to it mustn't make a
-- scenario pass or fail by chance, so every Fortitude is still taken off.
function States.NoFortitude()
    TakeOff(FORTITUDE_IDS, "Fortitude")
end

-- Since 670c1fd the pool's Well Fed is one the addon counts, so most starts
-- had nothing to say about your food, and the longest reasons the button can
-- show lost their last part by chance (#627's architecture review).
function States.NoWellFed()
    TakeOff(States.WELL_FED_IDS, "Well Fed")
end

-- Put the party back as it was (its members' names, classes and levels;
-- not their buffs: SetPartyMember now clears a member's auras, #100 item 5,
-- fixed in wow-ui-sim d907b88), if anything here changed it.
function States.RestoreParty()
    if not savedParty then return end
    Admin("SetPartySize", 0)
    if #savedParty > 0 then
        Admin("SetPartySize", #savedParty)
        for i, member in ipairs(savedParty) do
            Admin("SetPartyMember", i, member.name, member.class, member.level)
        end
    end
    savedParty = nil
end

------------------------------------------------------------------------
-- Reading the button
------------------------------------------------------------------------

function States.Button()
    return _G.FriendlyForeverBuffButton
end

-- The resurrect button (#606), and the macro it would run on a click.
function States.ResurrectButton()
    return _G.FriendlyForeverResurrectButton
end
function States.ResurrectMacro()
    local button = States.ResurrectButton()
    return button and button:GetAttribute(States.MACRO_ATTRIBUTE)
end

-- The macro the button would run on a press, or nil when it's empty.
function States.Macro()
    local button = States.Button()
    return button and button:GetAttribute(States.MACRO_ATTRIBUTE)
end

-- The name the button's macro targets, or nil.
function States.MacroTarget()
    local macro = States.Macro()
    return type(macro) == "string" and macro:match("/targetexact ([^\n]+)") or nil
end

-- How many Lua errors the addon has caught in itself, as /friendly status
-- reports it: every one of its event handlers and timers runs through
-- Diag.Call (Diagnostics.lua), which counts them. nil if it can't be read.
function States.AddonErrorCount()
    local chat = DEFAULT_CHAT_FRAME
    local original, count = chat.AddMessage, nil
    chat.AddMessage = function(_, text)
        count = count or tonumber(tostring(text):match("Lua errors in this addon: (%d+)"))
    end
    local ok = pcall(Command, "status")
    chat.AddMessage = original
    return ok and count or nil
end

-- Runs fn and sorts the Lua errors seen meanwhile. Returns two lists of
-- error text:
--   failures  fn's own error; errors the addon caught in itself (its error
--             count went up: the messages handed to the error handler are
--             listed with them); and the simulator stopping the addon for
--             running too long in one frame
--   others    errors the error handler saw while the addon's count stayed
--             put: Blizzard's own UI tripping over what the simulator
--             doesn't model (its TargetFrame, raid frames and voice chat
--             answer some events with errors there)
function States.Watch(fn, ...)
    local seen = {}
    local before = States.AddonErrorCount()
    local previous = geterrorhandler()
    seterrorhandler(function(err) seen[#seen + 1] = tostring(err) end)
    local ok, err = pcall(fn, ...)
    seterrorhandler(previous)
    local after = States.AddonErrorCount()
    local failures, others = {}, {}
    for _, text in ipairs(seen) do
        -- The simulator stops an addon whose code runs too long in one frame,
        -- as the game does: that counts against the addon, whatever its count.
        local list = text:find("budget exhausted for owner 'FriendlyForever'", 1, true) and failures or others
        list[#list + 1] = text
    end
    if not (before and after) then
        table.insert(failures, 1, "the addon's error count can't be read (/friendly status)")
    elseif after > before then
        table.insert(failures, 1, ("the addon caught %d Lua error(s) in itself"):format(after - before))
        for _, text in ipairs(others) do failures[#failures + 1] = text end
        others = {}
    end
    if not ok then failures[#failures + 1] = tostring(err) end
    return failures, others
end

------------------------------------------------------------------------
-- The states
------------------------------------------------------------------------

-- Each state has Set, which sets it up, and Undo, which puts everything
-- back. Undo is safe to run however far Set got, or twice.

-- A favour owed: name (Aria by default), your target, buffs you from
-- outside your group. Each scenario uses its own stranger: a second buff
-- from someone whose thank-you is still waiting joins that thank-you and
-- owes nothing new (BuffTracker.lua), and on this clock their thank-you
-- waits until the scenario moves time on. Undo ends any fight and party a
-- scenario left, lets the favour go with a right-click (the player's way),
-- turns off buff mode (the "someone buffed you" trigger turns it on), and
-- waits out the line under the button.
function States.FavourFrom(name)
    return {
        Set = function()
            States.PassLoginGrace()
            States.Learn()
            States.Target(name)
            States.BuffedBy("target")
        end,
        Undo = function()
            if InCombatLockdown() then States.Combat(false) end
            local button = States.Button()
            if button and States.MacroTarget() == name then button:Click("RightButton") end
            Command("buffmode off")
            States.RestoreParty()
            States.Unbuff()
            States.Target(nil)
            States.Unlearn()
            States.Advance(States.RESULT_SECONDS)
        end,
    }
end
States.Favour = States.FavourFrom(States.STRANGER)

-- Buff mode, in a party with Brenna, who is missing your buff.
States.GroupMissing = {
    Set = function()
        States.PassLoginGrace()
        States.Learn()
        States.NoFortitude()
        States.Party(States.GROUPMATE)
        Command("buffmode on")
    end,
    Undo = function()
        Command("buffmode off")
        States.RestoreParty()
        States.Unlearn()
        States.Advance(States.RESULT_SECONDS)
    end,
}

-- The list beside the button (#43) filled: a favour owed to Eira, and in
-- buff mode three party members, one with a name too long for a row.
States.LONGNAME = "Bartholomewthethirdofhisname Featherstonehaughsmythe"
States.LISTED = { States.GROUPMATE, "Cedric Vane", States.LONGNAME }
States.ListFilled = {
    Set = function()
        States.PassLoginGrace()
        States.Learn()
        States.Target(States.LISTSTRANGER)
        States.BuffedBy("target")
        States.PartyOf(States.LISTED)
        Command("buffmode on")
    end,
    Undo = function()
        if InCombatLockdown() then States.Combat(false) end
        local button = States.Button()
        if button and States.MacroTarget() == States.LISTSTRANGER then button:Click("RightButton") end
        Command("buffmode off")
        States.RestoreParty()
        States.Unbuff()
        States.Target(nil)
        States.Unlearn()
        States.Advance(States.RESULT_SECONDS)
    end,
}

-- The list (#43) with a group cast in it (#227): in buff mode, a party of
-- three missing Fortitude, and the player knows Prayer of Fortitude and the
-- game says it can be cast, so the button holds the group version and the
-- list shows it as one row. The simulator names the group spell and answers
-- its range itself (Forever's spell data, #160); it has no bags, so whether
-- the group spell can be cast (its reagent, #611) is answered here, and put
-- back by Undo.
States.GROUP_SPELL = { id = 21564, name = "Prayer of Fortitude", reagent = 17029 }
States.GROUP_MEMBERS = { States.GROUPMATE, "Cedric Vane", "Dagny Rask" }
local groupSaved
States.ListGroupCast = {
    Set = function()
        States.PassLoginGrace()
        States.Learn()
        local spells = C_Spell
        groupSaved = { usable = _G.IsUsableSpell, cusable = spells and spells.IsSpellUsable }
        local function Answer(real)
            return function(spell, ...)
                if spell == States.GROUP_SPELL.id or spell == States.GROUP_SPELL.name then return true, false end
                if real then return real(spell, ...) end
            end
        end
        _G.IsUsableSpell = Answer(groupSaved.usable)
        if spells then spells.IsSpellUsable = Answer(groupSaved.cusable) end
        Admin("LearnSpell", States.GROUP_SPELL.id)
        States.Fire("SPELLS_CHANGED")
        States.NoFortitude()
        States.PartyOf(States.GROUP_MEMBERS)
        Command("buffmode on")
    end,
    Undo = function()
        if InCombatLockdown() then States.Combat(false) end
        Command("buffmode off")
        States.RestoreParty()
        Admin("UnlearnSpell", States.GROUP_SPELL.id)
        if groupSaved then
            _G.IsUsableSpell = groupSaved.usable
            if C_Spell then C_Spell.IsSpellUsable = groupSaved.cusable end
            groupSaved = nil
        end
        States.Unlearn()
        States.Advance(States.RESULT_SECONDS)
    end,
}

-- "Already done by" (#256, the owner's rule 2): in buff mode you enter a
-- dungeon with your party; Brenna wears Cedric's Fortitude, put up a minute
-- ago, in step, so the button shows "Already done by Bartholomeus" in red for
-- 2 seconds, empty, before the next buff you need. The simulator has no
-- dungeon to enter and can't put a party member's buff on with a caster and
-- times, so while the state is set IsInInstance answers a dungeon and
-- Brenna's first aura is that Fortitude; Undo puts both back.
-- A first name as long as the game allows (12 letters), so the scenario
-- shows the longest note fits.
States.DONE_BY = "Bartholomeus Vane"
local doneSaved
States.AlreadyDone = {
    Set = function()
        States.PassLoginGrace()
        States.Learn()
        States.NoFortitude()
        States.PartyOf({ States.GROUPMATE, States.DONE_BY })
        Command("buffmode on")
        local auras = _G.C_UnitAuras
        doneSaved = { inInstance = _G.IsInInstance, aura = auras.GetAuraDataByIndex }
        local aura = auras.GetAuraDataByIndex
        _G.IsInInstance = function() return true, "party" end
        auras.GetAuraDataByIndex = function(unit, index, filter, ...)
            if unit == "party1" then
                if index ~= 1 then return nil end
                return { spellId = States.SPELL.id, name = States.SPELL.name, isHelpful = true,
                    sourceUnit = "party2", duration = 3600, expirationTime = GetTime() + 3540 }
            end
            return aura(unit, index, filter, ...)
        end
        -- A loading screen into the dungeon.
        States.Fire("PLAYER_ENTERING_WORLD", false, false)
    end,
    Undo = function()
        if InCombatLockdown() then States.Combat(false) end
        if doneSaved then
            _G.IsInInstance, _G.C_UnitAuras.GetAuraDataByIndex = doneSaved.inInstance, doneSaved.aura
            doneSaved = nil
        end
        States.Fire("PLAYER_ENTERING_WORLD", false, false) -- back out
        Command("buffmode off")
        States.RestoreParty()
        States.Unlearn()
        States.Advance(States.RESULT_SECONDS)
    end,
}

-- Replaces holder[key] with make(the function that was there), and notes
-- what to put back. A holder the client lacks is left alone.
local function Replace(saved, holder, key, make)
    if type(holder) ~= "table" then return end
    saved[#saved + 1] = { holder = holder, key = key, value = holder[key] }
    holder[key] = make(holder[key])
end

-- Asks the simulator's own function, if it has one.
local function PassOn(real, ...)
    if type(real) == "function" then return real(...) end
end

-- Out of supplies: weapon and food buffs on, with a kind and the food with the
-- longest name picked, and none of them in the bags (the simulator has none),
-- so the button's reason ends with what you lack, as long as it gets. The
-- seeded Well Fed goes too (NoWellFed). The state sets this itself: a screenshot
-- runs it alone, and a scenario mustn't lean on what an earlier one left (#627).
States.FOOD = { item = 250075, name = "Prehistoric Pulled Raptor" } -- uitests/pages.lua's Pages.FOOD
local suppliesSaved
local function OutOfSupplies()
    local back = type(FriendlyForeverDB) == "table" and FriendlyForeverDB.buffBack
    if type(back) == "table" and not suppliesSaved then
        suppliesSaved = { back = back, reads = {}, settings = { weaponBuffs = back.weaponBuffs,
            weaponMain = back.weaponMain, weaponOff = back.weaponOff, foodBuffs = back.foodBuffs,
            foodItem = back.foodItem } }
        back.weaponBuffs, back.weaponMain, back.weaponOff = true, "wizardOil", "sharpening"
        back.foodBuffs, back.foodItem = true, States.FOOD.item
        Replace(suppliesSaved.reads, _G.C_Item, "GetItemNameByID", function(real)
            return function(item, ...)
                if item == States.FOOD.item then return States.FOOD.name end
                return PassOn(real, item, ...)
            end
        end)
    end
    States.NoWellFed()
end

local function SuppliesBack()
    if not suppliesSaved then return end
    for _, key in ipairs({ "weaponBuffs", "weaponMain", "weaponOff", "foodBuffs", "foodItem" }) do
        suppliesSaved.back[key] = suppliesSaved.settings[key]
    end
    for _, put in ipairs(suppliesSaved.reads) do put.holder[put.key] = put.value end
    suppliesSaved = nil
end

-- A long reason the button shows (#270; the specs try every length): buff
-- mode, alone, and a favour owed to a player with a long name whose PvP flag the game won't
-- read (UnitIsPVP answers nothing for anyone but you while this is set):
-- "<name>: can't see whether they're flagged for PvP (target them, or show
-- friendly nameplates); you have your buffs" (alone, the stranger's
-- Fortitude on you counts as yours, #329), then the weapon oil and the food
-- you're out of (OutOfSupplies). Undo puts UnitIsPVP back,
-- which arms the favour, and lets it go with a right-click.
States.LONGSTRANGER = "Wolfgangamad Featherstonx"
local savedPVP
States.LongReason = {
    Set = function()
        States.PassLoginGrace()
        States.Learn()
        States.Party(nil)
        savedPVP = savedPVP or { fn = _G.UnitIsPVP }
        local real = savedPVP.fn
        _G.UnitIsPVP = function(unit, ...)
            if unit == "player" and real then return real(unit, ...) end
            return nil
        end
        States.Target(States.LONGSTRANGER)
        States.BuffedBy("target")
        OutOfSupplies()
        Command("buffmode on")
    end,
    Undo = function()
        if InCombatLockdown() then States.Combat(false) end
        if savedPVP then
            _G.UnitIsPVP = savedPVP.fn
            savedPVP = nil
        end
        SuppliesBack()
        Command("buffmode off") -- re-arms the button, now the flag can be read
        local button = States.Button()
        if button and States.MacroTarget() == States.LONGSTRANGER then button:Click("RightButton") end
        States.RestoreParty()
        States.Unbuff()
        States.Target(nil)
        States.Unlearn()
        States.Advance(States.RESULT_SECONDS)
    end,
}

-- A buff asked for in chat (#40, #362): buff requests switched on, as the
-- Buff Back tab's checkbox does (the saved setting, then the events
-- re-registered, here by /friendly on, which the addon already is), and a
-- stranger you target whispers "fort pls". The button shows them over
-- "asked for Power Word: Fortitude", the longest buff name a request can ask
-- for. A request needs the sender's whole name, "First-Surname" (Requests.lua).
-- Undo lets the request go with a right-click, as a player would, and puts the
-- setting back, which also drops any request still waiting.
States.ASKER = "Ingrid Halvorsen"
States.ASKED = "fort pls"
local requestsSaved
States.Requested = {
    Set = function()
        States.PassLoginGrace()
        States.Learn()
        local buffBack = FriendlyForeverDB.buffBack
        if requestsSaved == nil then requestsSaved = { value = buffBack.requests } end
        buffBack.requests = true
        Command("on")
        States.Target(States.ASKER)
        States.Fire("CHAT_MSG_WHISPER", States.ASKED, (States.ASKER:gsub(" ", "-")))
    end,
    Undo = function()
        if InCombatLockdown() then States.Combat(false) end
        local button = States.Button()
        if button and States.MacroTarget() == States.ASKER then button:Click("RightButton") end
        if requestsSaved then
            FriendlyForeverDB.buffBack.requests = requestsSaved.value
            requestsSaved = nil
            Command("on")
        end
        States.Target(nil)
        States.Unlearn()
        States.Advance(States.RESULT_SECONDS)
    end,
}

-- A weapon buff offered (#45, #424): weapon buffs on, Sharpening stone
-- chosen for the main hand, a bare main hand, an Elemental Sharpening Stone
-- (the longest item name a weapon buff offers) in your bags, and in buff mode
-- alone a favour owed to a stranger, so the list shows both rows. Weapon
-- buffs come last of all (BuffButton.lua), so the button holds the favour
-- until you pick your weapon buff in the list, as a player would: then it
-- reads "You" over "Elemental Sharpening Stone on your main hand", and its
-- row "> You: Elemental Sharpening Stone (main)": the row names the hand in one
-- word, so the longest item name fits it (BuffList.lua).
--
-- The simulator has no bags or weapon enchants to set up, so while the state
-- is set the game's answers for these reads are given here, and every other
-- question goes to the simulator: GetWeaponEnchantInfo (no temporary enchant
-- on either hand), GetInventoryItemID for the main hand (a two-handed axe,
-- WEAPON.weapon), GetItemInfoInstant for that axe (a weapon, class 2),
-- GetItemSpell for it (no Use of its own), and the stone's count, whether you
-- can use it and its name (C_Item's and the old globals alike). Your own
-- self-buffs are switched off, so none of yours comes before the weapon buff
-- (the list keeps one offer per player); the stranger's Fortitude on you
-- counts as yours alone (#329), so buff mode offers you nothing else. Undo
-- puts every read and setting back, ends buff mode and lets the favour go
-- with a right-click.
States.WEAPON = { item = 18262, name = "Elemental Sharpening Stone", kind = "sharpening", count = 5,
    weapon = 12784, slot = 16, hand = "main hand", row = "main" }
States.WEAPONSTRANGER = "Sigrun Aasen"
local weaponSaved

local function AnswerWeaponReads(saved)
    local W = States.WEAPON
    Replace(saved, _G, "GetWeaponEnchantInfo", function()
        return function() return false, 0, 0, 0, false, 0, 0, 0 end
    end)
    -- What the addon reads (#619): each hand's enchants, none.
    Replace(saved, _G.C_Item, "GetWeaponEnchantInfo", function()
        return function() return {} end
    end)
    Replace(saved, _G, "GetInventoryItemID", function(real)
        return function(unit, slot, ...)
            if unit == "player" and slot == W.slot then return W.weapon end
            return PassOn(real, unit, slot, ...)
        end
    end)
    for _, holder in ipairs({ _G, _G.C_Item }) do
        Replace(saved, holder, "GetItemInfoInstant", function(real)
            return function(item, ...)
                if item == W.weapon then return W.weapon, "Weapon", "Two-Handed Axes", "INVTYPE_2HWEAPON", nil, 2, 1 end
                return PassOn(real, item, ...)
            end
        end)
        Replace(saved, holder, "GetItemSpell", function(real)
            return function(item, ...)
                if item == W.weapon then return end
                return PassOn(real, item, ...)
            end
        end)
        Replace(saved, holder, "GetItemCount", function(real)
            return function(item, ...)
                if item == W.item then return W.count end
                return PassOn(real, item, ...)
            end
        end)
        Replace(saved, holder, "IsUsableItem", function(real)
            return function(item, ...)
                if item == W.item then return true, false end
                return PassOn(real, item, ...)
            end
        end)
    end
    Replace(saved, _G.C_Item, "GetItemNameByID", function(real)
        return function(item, ...)
            if item == W.item then return W.name end
            return PassOn(real, item, ...)
        end
    end)
end

States.WeaponOffer = {
    Set = function()
        States.PassLoginGrace()
        States.Learn()
        States.Party(nil)
        if not weaponSaved then
            local buffBack = FriendlyForeverDB.buffBack
            weaponSaved = { reads = {}, settings = { weaponBuffs = buffBack.weaponBuffs,
                weaponMain = buffBack.weaponMain, selfBuffs = buffBack.selfBuffs } }
            AnswerWeaponReads(weaponSaved.reads)
            buffBack.weaponBuffs, buffBack.weaponMain, buffBack.selfBuffs = true, States.WEAPON.kind, false
        end
        States.Target(States.WEAPONSTRANGER)
        States.BuffedBy("target")
        Command("buffmode on")
        -- Pick your weapon buff in the list, so the button holds it.
        local list = _G.FriendlyForeverBuffList
        local mine
        for _, row in ipairs(list and list.rows or {}) do
            local text = row:IsShown() and row.text:GetText() or ""
            if text:find("^You: ") then mine = row end
        end
        if not mine then error("the list has no row for your weapon buff", 2) end
        mine:GetScript("OnClick")(mine)
    end,
    -- For the shot: the pointer over the button, so its tooltip shows too.
    Hover = function()
        local button = States.Button()
        if button then button:GetScript("OnEnter")(button) end
    end,
    Undo = function()
        if InCombatLockdown() then States.Combat(false) end
        if weaponSaved then
            local buffBack = FriendlyForeverDB.buffBack
            for key, value in pairs(weaponSaved.settings) do buffBack[key] = value end
            for i = #weaponSaved.reads, 1, -1 do
                local put = weaponSaved.reads[i]
                put.holder[put.key] = put.value
            end
            weaponSaved = nil
        end
        if GameTooltip then GameTooltip:Hide() end
        Command("buffmode off")
        local button = States.Button()
        if button and States.MacroTarget() == States.WEAPONSTRANGER then button:Click("RightButton") end
        States.RestoreParty()
        States.Unbuff()
        States.Target(nil)
        States.Unlearn()
        States.Advance(States.RESULT_SECONDS)
    end,
}

-- A druid in a form, in buff mode (#500, for #452's and #495's words on the
-- button): the shift back into your form, a refused one, and the key's "click
-- to buff". The simulator has no shapeshift forms, so while the state is set
-- its form reads are answered here (GetShapeshiftForm and its info, the form's
-- name), and every other question goes to the simulator. The addon's own flow
-- does the rest: a press of the button in the form is noted (PreClick, the
-- cast's SENT and SUCCEEDED events), the form is left (the read now says
-- none), the buff lands, and the button offers the form. The game's refusal
-- is its UI_ERROR_MESSAGE after a press of the shift back.
-- The longest form name the addon goes back into (BuffButton.RETURN_FORMS).
States.FORM = { spell = 9634, name = "Dire Bear Form", number = 8 }
-- The buff a druid casts, its highest rank (BuffData.lua), and every rank
-- the simulator might have seeded on the player.
States.DRUID, States.MOTW = 11, { id = 9885, name = "Mark of the Wild" }
States.MOTW_IDS = { 1126, 5232, 6756, 5234, 8907, 9884, 9885 }
-- A refusal's words that are long (the game's own reasons are short, "Can
-- only use outside."): the mode line is one line, anchored by its bottom only.
States.LONG_REFUSAL = "You can't shift into Dire Bear Form while something stops you from changing shape"
local formSaved
local formIn = false

local function FormReads(saved)
    Replace(saved, _G, "GetShapeshiftForm", function()
        return function() return formIn and 1 or 0 end
    end)
    Replace(saved, _G, "GetShapeshiftFormInfo", function(real)
        return function(index, ...)
            if index == 1 then return 132276, formIn, true, States.FORM.spell end
            return PassOn(real, index, ...)
        end
    end)
    Replace(saved, _G, "GetShapeshiftFormID", function()
        return function() return formIn and States.FORM.number or nil end
    end)
    Replace(saved, _G.C_Spell, "GetSpellName", function(real)
        return function(spell, ...)
            if spell == States.FORM.spell then return States.FORM.name end
            return PassOn(real, spell, ...)
        end
    end)
end

local function Shapeshift(into)
    formIn = into
    States.Fire("UPDATE_SHAPESHIFT_FORM")
end

-- A click as the game delivers it: the button's PreClick, which notes the
-- press and arms the offer. Nothing is cast: the sim runs no secure macro.
local function PressButton()
    local button = States.Button()
    local pre = button and button:GetScript("PreClick")
    if not pre then error("the button has no PreClick", 3) end
    pre(button, "LeftButton", false)
end

-- opts.hover: the pointer over the button, for its tooltip.
-- opts.key: the key's "click to buff" only (the setting off, in the form).
-- opts.refuse: the game's words, for a refused shift back.
local function DruidInForm(opts)
    return {
        Set = function()
            States.PassLoginGrace()
            States.Learn()
            Admin("SetPlayerClass", States.DRUID)
            for _, id in ipairs({ States.MOTW.id, States.FORM.spell }) do Admin("LearnSpell", id) end
            States.Fire("SPELLS_CHANGED")
            States.Party(nil)
            States.Target(nil)
            for _, id in ipairs(States.MOTW_IDS) do Admin("RemoveBuff", id) end
            if not formSaved then
                local buffBack = FriendlyForeverDB.buffBack
                formSaved = { reads = {}, fastCast = buffBack.fastCastInForm }
                FormReads(formSaved.reads)
                buffBack.fastCastInForm = not opts.key
            end
            Shapeshift(true)
            Command("buffmode on")
            if opts.key then return end
            -- A buff press in the form: the game takes you out of it, the buff lands.
            PressButton()
            local guid, id = "Cast-form-" .. tostring(GetTime()), States.MOTW.id
            States.Fire("UNIT_SPELLCAST_SENT", "player", UnitName("player"), guid, id)
            Shapeshift(false)
            Admin("AddBuff", id, States.MOTW.name, "136078", 3600, 1)
            States.Fire("UNIT_AURA", "player", { isFullUpdate = true })
            States.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, id)
            States.Advance(2)
            if opts.refuse then
                PressButton()
                States.Fire("UI_ERROR_MESSAGE", 0, opts.refuse)
                States.Advance(1)
            end
        end,
        -- Only the shift back's shot has the tooltip: it is drawn over the mode line (#500).
        Hover = opts.hover and function()
            local button = States.Button()
            if button then button:GetScript("OnEnter")(button) end
        end or nil,
        Undo = function()
            if InCombatLockdown() then States.Combat(false) end
            if GameTooltip then GameTooltip:Hide() end
            Command("buffmode off")
            for _, id in ipairs(States.MOTW_IDS) do Admin("RemoveBuff", id) end
            if formSaved then
                FriendlyForeverDB.buffBack.fastCastInForm = formSaved.fastCast
                for i = #formSaved.reads, 1, -1 do
                    local put = formSaved.reads[i]
                    put.holder[put.key] = put.value
                end
                formSaved = nil
            end
            formIn = false
            for _, id in ipairs({ States.MOTW.id, States.FORM.spell }) do Admin("UnlearnSpell", id) end
            States.RestoreParty()
            States.Unlearn()
            States.Advance(States.RESULT_SECONDS)
        end,
    }
end
States.FormBack = DruidInForm({ hover = true })
States.FormRefused = DruidInForm({ refuse = States.LONG_REFUSAL })
States.FormKey = DruidInForm({ key = true })

-- Passers-by stopped for want of friendly nameplates (#521): buff mode, alone,
-- wearing your own Fortitude (added by the simulator, which names you as its
-- caster), passers-by on, and the game answering "0" for the friendly
-- nameplate setting (only that one: every other setting is the simulator's).
-- The button says "you have your buffs; Passers-by need friendly nameplates
-- (...)". Undo puts the setting's reads and the switch back.
States.NAMEPLATE_CVAR = "nameplateShowFriendlyPlayers" -- Nameplates.SHOW_FRIENDLY
local savedCVar
local function NameplatesOff()
    savedCVar = savedCVar or { cvar = _G.C_CVar and _G.C_CVar.GetCVar, global = _G.GetCVar }
    local function Off(real)
        return function(name, ...)
            if name == States.NAMEPLATE_CVAR then return "0" end
            if real then return real(name, ...) end
        end
    end
    if _G.C_CVar then _G.C_CVar.GetCVar = Off(savedCVar.cvar) end
    _G.GetCVar = Off(savedCVar.global)
end
local function NameplatesBack()
    if not savedCVar then return end
    if _G.C_CVar then _G.C_CVar.GetCVar = savedCVar.cvar end
    _G.GetCVar = savedCVar.global
    savedCVar = nil
end
States.NameplatesOff, States.NameplatesBack = NameplatesOff, NameplatesBack
local passersBySaved
States.PassersByNameplates = {
    Set = function()
        States.PassLoginGrace()
        States.Learn()
        States.Party(nil)
        Admin("RemoveBuff", States.SPELL.id)
        Admin("AddBuff", States.SPELL.id, States.SPELL.name, "135987", 3600, 1)
        local back = type(FriendlyForeverDB) == "table" and FriendlyForeverDB.buffBack
        if type(back) == "table" then
            passersBySaved = { value = back.passersBy }
            back.passersBy = true
        end
        NameplatesOff()
        OutOfSupplies()
        Command("buffmode on")
    end,
    Undo = function()
        if InCombatLockdown() then States.Combat(false) end
        Command("buffmode off")
        NameplatesBack()
        SuppliesBack()
        local back = type(FriendlyForeverDB) == "table" and FriendlyForeverDB.buffBack
        if passersBySaved and type(back) == "table" then back.passersBy = passersBySaved.value end
        passersBySaved = nil
        States.RestoreParty()
        States.Unbuff()
        States.Unlearn()
        States.Advance(States.RESULT_SECONDS)
    end,
}

-- A dead party member to resurrect (#599, #606): "Resurrect button" on, as
-- a priest who knows Resurrection, in a party of one member
-- with the longest first name a Forever character can have (12 letters)
-- and a long surname. The simulator kills them (A_Admin.KillPartyMember)
-- and sets your mana (A_Admin.SetPlayerPower), and answers who is dead,
-- released, feigning, online, flagged and has a resurrection on its way
-- itself. No unit global is replaced: Blizzard's party frames read those,
-- and a global an addon writes stays tainted for the rest of the run, so
-- their protected updates were blocked in later fights (#601's testing
-- review). Resurrection may not be in its spell data, so while the state is
-- set three C_Spell reads are answered here for that spell alone (its name,
-- its range, and whether you can cast it: #640), and every other question
-- goes to the simulator. The resurrect button (#606), just
-- above the buff button, reads "Resurrect <first name>" over "Resurrection
-- on <whole name>". Buff mode is on, so the buff button and its "Buff mode:"
-- line show beneath it, as a player sees them together. Undo brings them
-- back (A_Admin.ResPartyMember), puts your mana, the reads and the setting
-- back and ends buff mode.
States.REZ = { id = 20770, name = "Resurrection", cost = 1000, mana = 5000 }
States.DEAD = "Wolfgangamad Featherstonhaugh"
States.REZ_RECHECK_SECONDS = 2.5 -- past ResurrectButton.RECHECK_SECONDS
local rezSaved
local rezInRange = true -- whether Resurrection reaches them (#640)

local function AnswerRezReads(saved)
    local R = States.REZ
    local function Ours(spell) return spell == R.id or spell == R.name end
    local function Answer(holder, key, yes)
        Replace(saved, holder, key, function(real)
            return function(first, ...)
                local answer = yes(first, ...)
                if answer ~= nil then return answer end
                return PassOn(real, first, ...)
            end
        end)
    end
    Answer(_G.C_Spell, "GetSpellName", function(id) if id == R.id then return R.name end end)
    Answer(_G.C_Spell, "IsSpellInRange", function(spell, unit)
        if Ours(spell) and unit == "party1" then return rezInRange end
    end)
    Answer(_G.C_Spell, "IsSpellUsable", function(spell) if Ours(spell) then return true end end)
end

States.Resurrect = {
    -- members: the party, the first of them dead (States.DEAD alone by default).
    Set = function(members)
        States.PassLoginGrace()
        States.Learn()
        Admin("LearnSpell", States.REZ.id)
        States.PartyOf(members or { States.DEAD })
        if not rezSaved then
            local buffBack = FriendlyForeverDB.buffBack
            rezSaved = { reads = {}, value = buffBack.resurrect,
                power = { UnitPower("player", 0), UnitPowerMax("player", 0) } }
            AnswerRezReads(rezSaved.reads)
            buffBack.resurrect = true
        end
        Admin("SetPlayerPower", States.REZ.mana, States.REZ.mana, 0)
        Admin("KillPartyMember", 1)
        States.Fire("SPELLS_CHANGED")
        Command("buffmode on")
    end,
    Undo = function()
        if InCombatLockdown() then States.Combat(false) end
        Command("buffmode off")
        if rezSaved then
            Admin("ResPartyMember", 1)
            local power = rezSaved.power
            if type(power[1]) == "number" and type(power[2]) == "number" then
                Admin("SetPlayerPower", power[1], power[2], 0)
            end
            FriendlyForeverDB.buffBack.resurrect = rezSaved.value
            for i = #rezSaved.reads, 1, -1 do
                local put = rezSaved.reads[i]
                put.holder[put.key] = put.value
            end
            rezSaved = nil
            Admin("UnlearnSpell", States.REZ.id)
        end
        States.RestoreParty()
        States.Unlearn()
        States.Advance(States.RESULT_SECONDS)
    end,
}

-- The same member out of range (#640): the button dimmed, "(out of range)"
-- on its far side from the buff button. ComeCloser brings them into range,
-- with no event, as walking up to them does: the button's own re-check lights
-- it.
States.ResurrectDimmed = {
    Set = function()
        rezInRange = false
        States.Resurrect.Set()
    end,
    ComeCloser = function()
        rezInRange = true
        States.Advance(States.REZ_RECHECK_SECONDS)
    end,
    Undo = function()
        rezInRange = true
        States.Resurrect.Undo()
    end,
}

-- A resurrection the game refuses for a long reason (#636): the state above,
-- then a press of the resurrect button and the game's error text, so the
-- line on its far side from the buff button reads "Couldn't resurrect <whole
-- name>: <reason>".
States.ResurrectRefused = {
    Set = function()
        States.Resurrect.Set()
        local button = States.ResurrectButton()
        local pre = button and button:GetScript("PreClick")
        if not pre then error("the resurrect button has no PreClick", 2) end
        pre(button, "LeftButton", false)
        States.Fire("UI_ERROR_MESSAGE", 0, States.LONG_REFUSAL)
    end,
    Undo = States.Resurrect.Undo,
}

-- The buff button against the screen's bottom edge with a result (#645):
-- the resurrect state with a second member who is missing your buff, a press
-- of the buff button the game refuses for the long reason, and the button
-- dragged to the bottom. Its result line then sits above it and its "Buff
-- mode:" line, and the resurrect button above that.
local draggedFrom -- where the buff button was, to put it back

-- Puts the buff button at point, as a drag that ends there would.
function States.DragButton(...)
    local button = States.Button()
    button:ClearAllPoints()
    button:SetPoint(...)
    button:GetScript("OnDragStop")(button)
end

States.ResultAtBottom = {
    Set = function()
        States.Resurrect.Set({ States.DEAD, States.GROUPMATE })
        local button = States.Button()
        local pre = button and button:GetScript("PreClick")
        if not pre then error("the buff button has no PreClick", 2) end
        pre(button, "LeftButton", false)
        States.Fire("UI_ERROR_MESSAGE", 0, States.LONG_REFUSAL)
        draggedFrom = draggedFrom or { button:GetPoint(1) }
        States.DragButton("BOTTOM", UIParent, "BOTTOM", 0, 0)
    end,
    Undo = function()
        if draggedFrom then
            States.DragButton(unpack(draggedFrom))
            draggedFrom = nil
        end
        States.Resurrect.Undo()
    end,
}

-- For the screenshot job: set a state up and leave it.
local SHOWN = { favour = States.Favour, buffmode = States.GroupMissing, bufflist = States.ListFilled,
    buffgroup = States.ListGroupCast, alreadydone = States.AlreadyDone, longreason = States.LongReason,
    asked = States.Requested, weapon = States.WeaponOffer, formback = States.FormBack,
    formrefused = States.FormRefused, formkey = States.FormKey, passersby = States.PassersByNameplates,
    resurrect = States.Resurrect, resurrectdimmed = States.ResurrectDimmed,
    resurrectrefused = States.ResurrectRefused, resultbottom = States.ResultAtBottom }
-- Each is staged and shot as button-<name> (.github/workflows/ui-sim.yml), as
-- spec/uitests_states_spec.lua checks.
States.SHOWN = SHOWN
function States.Show(name)
    local state = SHOWN[name]
    if not state then error("no button state called " .. tostring(name)) end
    -- The simulator starts as a new install: the addon off and its
    -- walkthrough open (#47). Skipped first, by its Skip button, as a player
    -- would, which turns the addon on.
    local walkthrough = _G.FriendlyForeverWalkthrough
    if type(walkthrough) == "table" and walkthrough:IsShown() then walkthrough.skip:Click() end
    state.Set()
    if state.Hover then state.Hover() end
end
