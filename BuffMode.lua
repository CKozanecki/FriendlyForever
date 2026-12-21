-- Buff mode: while it's on, a key of your choice (the mouse wheel, say, to
-- buff a raid quickly) also presses the buff button. The key is lent
-- with an override binding, so when buff mode ends it does what it did
-- before. Buff mode never casts by itself: it only changes which key
-- presses the button, and the button still casts only on your press.
--
-- Override bindings can't be changed in a fight. Turning buff mode on or off
-- in one waits for the fight to end. The lent key is handed back as a fight
-- starts (PLAYER_REGEN_DISABLED, when the game still allows it), so it does
-- its own job in the fight while the button is empty, and lent again after.
-- The button's refresh (BuffButton.Refresh) keeps the binding in step with
-- what's wanted, so switching the addon or Buff Back off hands the key back.
--
-- The key is lent only while it can cast what the button holds (#612, the
-- owner): the button's action for the key (BuffButton.KeyCasts). Whenever
-- it can't, the key is handed back and does its own job (the wheel zooms the
-- camera): the button empty or waiting (everyone has your buffs, whoever
-- lacks one is out of range, your own buff waits for mana), something shown
-- that needs a click (your food, a weapon buff from an item), a form the key
-- waits for (#452), or mounted or on a flight path (Util.Riding, #597; the
-- button is hidden then, #589).
-- Buff mode itself stays on, at work (BuffMode.Active), and the button's
-- re-check lends the key again within RECHECK_SECONDS once it can cast.
-- Nothing is said in chat as the key goes back or is lent again.
--
-- Buff mode is off after a login or reload: the game drops override
-- bindings then anyway. Once a battleground's battle has started it is off
-- until you leave (Battleground.lua).
local _, ns = ...
local Util = ns.Util

local BuffMode = {}
ns.BuffMode = BuffMode

BuffMode.DEFAULT_KEY = "MOUSEWHEELUP"
BuffMode.MAX_KEY_LENGTH = 40
BuffMode.BINDING = "FRIENDLYFOREVER_BUFFMODE"
-- Keys never lent: without them you couldn't close a window, chat, type a
-- slash command, or click, turn and move with the mouse in the world.
BuffMode.BLOCKED_KEYS = {
    ESCAPE = true, ENTER = true, NUMPADENTER = true, ["/"] = true, BUTTON1 = true, BUTTON2 = true,
}
-- Punctuation keys, which the game names by the character itself ("-", and
-- with Shift "SHIFT--"; the keypad's is "NUMPADMINUS").
BuffMode.PUNCTUATION_KEYS = {
    ["-"] = true, ["`"] = true, [","] = true, ["."] = true, ["/"] = true, [";"] = true, ["'"] = true,
    ["["] = true, ["]"] = true, ["\\"] = true, ["="] = true,
}
-- Modifier keys alone aren't keys to lend.
BuffMode.MODIFIER_KEYS = {
    LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true,
    LMETA = true, RMETA = true,
}

_G["BINDING_NAME_" .. BuffMode.BINDING] = "Friendly Forever: buff mode on/off"

local owner              -- the frame the override binding belongs to
local wanted = false     -- what you asked for; applied out of combat
local auto = false       -- this buff mode was turned on by a trigger (BuffModeAuto.lua)
local active = false     -- buff mode at work: on, out of a fight, not riding, the button made
local lentKey            -- the key lent right now, or nil
local told               -- the key line last said ("the saved key isn't ..."), so it's said once (#612)
local refusedKey         -- the key the game last wouldn't lend: not asked for again until turned on or set (#612)
local autoHintShown = false -- said where the triggers live, this session

-- Whether key is a key name the game can bind, optionally with ALT-, CTRL-
-- and SHIFT- in front ("SHIFT-MOUSEWHEELUP"), that buff mode may lend.
function BuffMode.IsValidKey(key)
    if type(key) ~= "string" or #key > BuffMode.MAX_KEY_LENGTH then return false end
    local base = key:gsub("^ALT%-", ""):gsub("^CTRL%-", ""):gsub("^SHIFT%-", "")
    -- Letters and digits ("F", "MOUSEWHEELUP", "BUTTON4"), or one punctuation key.
    if not base:find("^[%u%d]+$") and not BuffMode.PUNCTUATION_KEYS[base] then return false end
    return not BuffMode.BLOCKED_KEYS[base] and not BuffMode.MODIFIER_KEYS[base]
end

-- The key to lend: the saved one, or the default (and why) if it isn't usable.
function BuffMode.Key()
    local key = ns.db and type(ns.db.buffBack) == "table" and ns.db.buffBack.buffModeKey
    if BuffMode.IsValidKey(key) then return key end
    return BuffMode.DEFAULT_KEY, "the saved key isn't one that can be used"
end

-- The key as the game shows it ("Mouse Wheel Up"), for messages.
function BuffMode.KeyText(key)
    local text = Util.ReadGameValues(GetBindingText, key)
    if type(text) == "string" and text ~= "" then return Util.StripChat(text) end
    return key
end

function BuffMode.IsOn() return wanted end
function BuffMode.LentKey() return lentKey end
-- Whether buff mode is at work (#612): on, out of a fight, not mounted or on
-- a flight path, with the button made. The button offers buff mode's buffs
-- then, whether or not the key is lent (it is only while it can cast them).
function BuffMode.Active() return active end

local function HandBack()
    if lentKey then ClearOverrideBindings(owner) end
    lentKey = nil
end

-- The key presses the button as a button of its own (BuffButton.KEY_BUTTON,
-- #452), not as a left click: the button then holds a separate action for
-- it, empty while it waits (a druid's buff in a form), whatever a click does.
local function Lend(key)
    local ok, err = pcall(SetOverrideBindingClick, owner, true, key, ns.BuffButton.FRAME_NAME,
        ns.BuffButton.KEY_BUTTON)
    if ok then
        lentKey = key
        return true
    end
    return false, tostring(err)
end

-- Buff Back's settings damaged mid-session (not a table: another addon, a
-- bad /run) read as switched off, so buff mode ends and hands its key back
-- (#384). Settings are checked at load, so only such damage gets here.
local function Allowed()
    local buffBack = ns.db.buffBack
    return ns.db.enabled and type(buffBack) == "table" and buffBack.enabled
end

-- Say a line about the key once, until buff mode turns on again or another
-- key is chosen (#612): the key is lent again every time it can cast, and
-- chat gets no line each time.
local function Tell(line)
    if told == line then return end
    told = line
    ns.Print(line)
end

-- Work out whether buff mode is at work: called first by BuffButton.Refresh,
-- so out of combat whenever anything changes, before the button is armed.
-- Out of work, the key goes back now. Cheap when nothing has changed.
function BuffMode.Apply()
    if not owner or InCombatLockdown() then return end
    if wanted and not Allowed() then
        -- Switching the addon or Buff Back off ends buff mode: it doesn't
        -- quietly take the key again when they come back on.
        wanted = false
        ns.Print("buff mode off: the addon or \"Offer my buff back\" (Favours tab) is switched off.")
    elseif wanted and ns.Battleground.Quiet() then
        wanted, auto = false, false
        ns.Diag.Log("buffMode", "turned off: %s", ns.Battleground.QuietReason())
        ns.Print("buff mode off: " .. ns.Battleground.QuietReason() .. ".")
    end
    -- Riding (#597): the key goes back to its own job until you're off.
    active = (wanted and ns.BuffButton.Frame() and not Util.Riding()) and true or false
    -- Out of work, the key goes back here, first, so nothing that fails
    -- later in the refresh can leave it lent (FitKey would, after arming).
    if not active then HandBack() end
end

-- Lend the key or hand it back, by what the button now holds for it (#612):
-- called by BuffButton.Refresh just after the button is armed, out of
-- combat. Lent only while buff mode is at work and the key can cast. True
-- when no key could be lent at all, so buff mode has just ended: the
-- button is armed again without its offers.
function BuffMode.FitKey()
    if not owner or InCombatLockdown() then return end
    if not (active and ns.BuffButton.KeyCasts()) then
        if lentKey and active then
            ns.Diag.Log("buffMode", "%s handed back: it can't cast what the button holds", lentKey)
        end
        return HandBack()
    end
    local key, why = BuffMode.Key()
    if why then Tell("buff mode: " .. why .. "; using " .. BuffMode.KeyText(key) .. ".") end
    -- A key the game refused isn't asked for again on every refresh (#612).
    if key == refusedKey then key = BuffMode.DEFAULT_KEY end
    if lentKey == key then return end
    HandBack()
    local ok, err = Lend(key)
    if not ok and key ~= BuffMode.DEFAULT_KEY then
        refusedKey = key
        ns.Diag.Log("buffMode", "couldn't lend %s: %s", key, err)
        Tell("buff mode: the game wouldn't lend " .. BuffMode.KeyText(key) .. "; using "
            .. BuffMode.KeyText(BuffMode.DEFAULT_KEY) .. ".")
        ok, err = Lend(BuffMode.DEFAULT_KEY)
    end
    if ok then ns.Diag.Log("buffMode", "%s lent: it can cast what the button holds", lentKey) end
    if not ok then
        ns.Diag.Log("buffMode", "couldn't lend the default key: %s", err)
        wanted, active = false, false
        ns.Print("buff mode is off: the game wouldn't lend a key to the buff button.")
        return true
    end
end

-- The key buff mode lends, or would lend once it can cast: for messages.
local function KeyShown() return lentKey or (BuffMode.Key()) end

-- Turn buff mode on or off. In a fight, it happens when the fight ends.
-- how (optional): { auto = true } when a trigger does it, and why = words
-- for the message ("you joined a group"); { yours = true } when you did it
-- (the key binding, /friendly buffmode). Turning it on or off yourself
-- makes it yours: triggers then never turn it off. Turning it off yourself
-- tells the missing-buff trigger what you dismissed (#397).
function BuffMode.Set(on, how)
    on = on and true or false
    how = how or {}
    -- Off for now: a trigger says nothing; you're told why.
    if on and (not Allowed() or ns.Battleground.Quiet()) then
        if how.auto then return end
        if not Allowed() then
            return ns.Print("buff mode needs the addon and \"Offer my buff back\" (Favours tab) switched on.")
        end
        return ns.Print("buff mode stays off: " .. ns.Battleground.QuietReason() .. ".")
    end
    local changed = wanted ~= on
    wanted = on
    auto = on and how.auto == true
    -- Turned on again: a line about the key may be said again (#612).
    if changed and on then told, refusedKey = nil, nil end
    if changed and not on and how.yours then ns.BuffModeAuto.OnTurnedOffByYou() end
    if InCombatLockdown() then
        if changed then
            ns.Print(on and "buff mode will turn on when this fight ends."
                or "buff mode will turn off when this fight ends.")
        end
        return
    end
    ns.BuffButton.Refresh()
    if not changed then return end
    local because = how.why and (" (" .. how.why .. ")") or ""
    if wanted and active then
        -- In a form the key waits for (#452), or for a buff that needs a
        -- click (#544), the line says to click (#485). The key is lent only
        -- while it can cast (#612), but the line is the same as before it was.
        local waits = ns.BuffButton.KeyWaitsNow()
        if waits then
            ns.Print("buff mode on" .. because .. ": click the buff button to buff (" .. waits .. ").")
        else
            ns.Print("buff mode on" .. because .. ": " .. BuffMode.KeyText(KeyShown()) .. " presses the buff button.")
        end
        -- The triggers are on by default, so say once a session where they live.
        if auto and not autoHintShown then
            autoHintShown = true
            ns.Print("buff mode turns itself on and off: choose when on the Buffs tab (/friendly).")
        end
    elseif wanted and Util.Riding() then
        -- Riding (#597): the key is lent once you're off.
        ns.Print("buff mode on" .. because .. ": " .. BuffMode.KeyText((BuffMode.Key()))
            .. " presses the buff button once you dismount or land.")
    elseif not wanted then
        ns.Print("buff mode off" .. because .. ".")
    end
end

-- A fight is starting and a trigger's buff mode ends with it. Called during
-- PLAYER_REGEN_DISABLED: it hands the key back but doesn't refresh the
-- button, which must stay empty for the fight (BuffButton.OnCombatStart).
function BuffMode.EndForFight(why)
    if not (wanted and auto) then return end
    wanted, auto = false, false
    if not InCombatLockdown() then HandBack() end
    ns.Print("buff mode off (" .. why .. ").")
end

-- Whether buff mode is on because a trigger turned it on.
function BuffMode.IsAuto() return wanted and auto end

function BuffMode.Toggle()
    BuffMode.Set(not wanted, { yours = true })
end

-- A fight is starting: hand the key back while the game still allows it.
-- Buff mode is out of work through the fight (#612), so nothing offers its
-- buffs; the refresh after it puts it back to work.
function BuffMode.OnCombatStart()
    active = false
    if InCombatLockdown() then return end
    HandBack()
end

-- Choose the key to lend. Returns true, or false and why not.
function BuffMode.SetKey(key)
    if type(key) == "string" then key = key:upper() end
    if not BuffMode.IsValidKey(key) then return false, "that isn't a key buff mode can use" end
    if Util.ReadGameValues(GetBindingAction, key) == BuffMode.BINDING then
        return false, "that key turns buff mode on and off"
    end
    -- Through Config.Section: a section damaged mid-session is healed, never
    -- written into (#330, #384).
    ns.Config.Section("buffBack").buffModeKey = key
    told, refusedKey = nil, nil
    ns.BuffButton.Refresh()
    return true
end

function BuffMode.StatusLine()
    local on = "buff mode: on" .. (auto and " (turned on by itself)" or "") .. ", "
    if lentKey then
        -- In a form the key waits for (#452), click the button (#485).
        local waits = ns.BuffButton.KeyWaitsNow()
        -- A refused shift back into your form waits too (#495), in its own words.
        local armed = ns.BuffButton.ArmedOffer()
        if waits and armed and armed.formReturn then return on .. ns.BuffButton.ShiftBackText(waits) end
        if waits then return on .. "click the button to buff (" .. waits .. ")" end
        return on .. BuffMode.KeyText(lentKey) .. " presses the button"
    end
    if wanted and InCombatLockdown() then return "buff mode: on, waiting for the fight to end" end
    if wanted and Util.Riding() then
        return "buff mode: on; " .. BuffMode.KeyText((BuffMode.Key())) .. " does its own job until you dismount or land"
    end
    if active then
        -- At work with the key handed back (#612): why it can't cast.
        local own = BuffMode.KeyText((BuffMode.Key())) .. " does its own job"
        local armed = ns.BuffButton.ArmedOffer()
        if armed and armed.keyWaits and armed.formReturn then
            return on .. ns.BuffButton.ShiftBackText(armed.keyWaits) .. "; " .. own
        end
        if armed and armed.keyWaits then
            return on .. "click the button to buff (" .. armed.keyWaits .. "); " .. own
        end
        if armed and armed.keyIdle then return on .. own .. " for now (" .. armed.keyIdle .. ")" end
        return on .. own .. " until the button has a buff for it (" .. ns.BuffButton.NotArmedReason() .. ")"
    end
    if wanted then return "buff mode: on, waiting for the button" end
    return "buff mode: off (key: " .. BuffMode.KeyText((BuffMode.Key())) .. ")"
end

-- The frame the override binding belongs to. BuffButton calls
-- OnCombatStart and (through Refresh) Apply on the fight's events.
function BuffMode.Create()
    if owner then return end
    owner = CreateFrame("Frame")
end

-- The key binding in Key Bindings > Friendly Forever (Bindings.xml) calls this.
function FriendlyForever_ToggleBuffMode()
    if not ns.db then return end
    ns.Diag.Call(BuffMode.Toggle)
end
