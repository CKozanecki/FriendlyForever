-- The resurrect button (#606, the owner's decisions of 2026-12-10): its own
-- secure button, just above the buff button, that casts your out-of-combat
-- resurrection spell on a dead party or raid member when you click it or
-- press its key (Key Bindings > Friendly Forever, unbound by default).
-- Resurrect.lua decides whom; this only shows it and lets the game cast it.
--
--   It shows while the setting is on ("Resurrect button" on the Buffs tab,
--   off by default) and someone in your group is dead, whether or not buff
--   mode is on; buff mode's key (the mouse wheel by default) never presses
--   it, and nothing here turns buff mode on. Lit, a click resurrects; when
--   nobody can be resurrected now it is dimmed, holds nothing to cast, and
--   says why above it, such as "(out of range)" (the owner, #640).
--   Never in combat, in a battleground (its preparation phase too), or
--   while you're mounted, on a flight path or dead (Resurrect.Never): it
--   empties and hides. A fight's start empties it while the game still
--   allows it.
--   Right-click dismisses it; it comes back after DISMISS_SECONDS while
--   anyone is still there to resurrect.
--   It hangs from the buff button's top (above its "Buff mode:" line, and
--   above its result line where that is up there too, #645), or, where the
--   screen's top leaves no room there, from its bottom (below its result
--   line), so moving the buff button moves it (Place).
--
-- The game only lets an addon cast through a secure button the player
-- presses, and secure buttons can't be changed in a fight: everything here
-- that writes the button runs out of combat only.
local _, ns = ...
local Util = ns.Util

local ResurrectButton = {}
ns.ResurrectButton = ResurrectButton

ResurrectButton.FRAME_NAME = "FriendlyForeverResurrectButton"
-- Dismissed (a right-click), it stays away this long, then comes back while
-- anyone is still there to resurrect (the owner's "a few seconds", #606).
ResurrectButton.DISMISS_SECONDS = 10
-- While you could resurrect someone in your group (Resurrect.Watching), how
-- often it looks again: someone dies, they come into range, or your mana
-- comes back, as you move and rest.
ResurrectButton.RECHECK_SECONDS = 2
-- Its bottom sits this far above the buff button's top, clear of the
-- "Buff mode:" line there, which takes up to two lines (#622); and
-- BuffButton.RESULT_ROOM further while its result line is above that (#645).
ResurrectButton.GAP = 28
-- After a press, a cast going out this soon is its answer; once out, the
-- cast's 10 seconds and the server's answer; the game's error text this
-- soon after a press or a failed cast is about it; a result shows this long.
ResurrectButton.ANSWER_SECONDS = 3
ResurrectButton.SENT_ANSWER_SECONDS = 25
ResurrectButton.ERROR_ANSWER_SECONDS = 0.5
ResurrectButton.RESULT_SHOWN_SECONDS = 4
-- How faint it is with nobody to resurrect now (#640).
ResurrectButton.DIMMED_ALPHA = 0.5

-- The secure template's attributes for a left click, which is also what
-- the key binding "CLICK <name>:LeftButton" presses ("*": any modifiers).
-- No other is ever written: no plain "type", and nothing for buff mode's
-- key (BuffButton.KEY_BUTTON) or a right-click, so they cast nothing.
local SECURE_ATTRIBUTE = { actionType = "*type1", macroText = "*macrotext1" }
ResurrectButton.SECURE_ATTRIBUTE = SECURE_ATTRIBUTE

-- Its key's text in Key Bindings > Friendly Forever (Bindings.xml).
_G["BINDING_NAME_CLICK " .. ResurrectButton.FRAME_NAME .. ":LeftButton"] = "Friendly Forever: resurrect button"

local button, eventFrame
local armed           -- what it holds: { name, unit, spell, castIds, ghost, macroText }
local appliedText     -- the macro last written to it
local notArmedReason  -- why it's empty, for /friendly buffback
local dimmed          -- there with nobody to resurrect now (#640): { label (the reason above it), who }
local dismissal       -- the last right-click's: { over } (its own timer ends it)
local shownResult     -- { text, shownAt }
local lastResultText = "nothing pressed yet"
local recheckScheduled, refreshSoonScheduled = false, false
local deadSeen = {}   -- [group slot] = true while the game said dead (UNIT_HEALTH)
local presses = {}    -- presses waiting for the game's answer, newest last
local pressFromDownHalf

------------------------------------------------------------------------
-- Arming
------------------------------------------------------------------------

local function SetMacro(text)
    if text == appliedText then return end
    button:SetAttribute(SECURE_ATTRIBUTE.actionType, text and "macro" or nil)
    button:SetAttribute(SECURE_ATTRIBUTE.macroText, text)
    appliedText = text
end

-- Just above the buff button (the owner, #606); where the screen's top
-- leaves no room for it there, just below it instead, under the buff
-- button's result line, so the two never overlap (the clamp to the screen
-- would push it onto the buff button: #606's architecture review). Out of
-- combat only, as every caller is. An edge that can't be read keeps it above.
ResurrectButton.BELOW_GAP = 28 -- the buff button's result line takes up to two lines (#636)
-- Its own result line above it: 2 up, then two lines. No room for that on
-- the screen counts as no room above (#636).
ResurrectButton.RESULT_ROOM = 28
local placedBelow -- nil until placed: true below, false above
local placedGap   -- above the buff button's top, while placed above
local function Place()
    local buffButton = ns.BuffButton.Frame()
    if not buffButton then return end
    local Measured = ns.BuffButton.Measured
    local lineAbove = ns.BuffButton.PlaceResult()
    local gap = ResurrectButton.GAP + (lineAbove and ns.BuffButton.RESULT_ROOM or 0)
    local top, screenTop = Measured(buffButton, "GetTop"), Measured(UIParent, "GetTop")
    local height = Measured(button, "GetHeight") or ns.BuffButton.MIN_HEIGHT
    -- Never below with the line above: there is no room under the buff button.
    local below = not lineAbove and top ~= nil and screenTop ~= nil
        and top + ResurrectButton.GAP + height + ResurrectButton.RESULT_ROOM > screenTop
    if below == placedBelow and gap == placedGap then return end
    placedBelow, placedGap = below, gap
    button:ClearAllPoints()
    button.result:ClearAllPoints()
    if below then
        button:SetPoint("TOP", buffButton, "BOTTOM", 0, -ResurrectButton.BELOW_GAP)
        button.result:SetPoint("TOP", button, "BOTTOM", 0, -2)
    else
        button:SetPoint("BOTTOM", buffButton, "TOP", 0, gap)
        button.result:SetPoint("BOTTOM", button, "TOP", 0, 2)
    end
end

local function SetLabels(title, subtitle)
    button.title:SetText(title or "")
    button.subtitle:SetText(subtitle or "")
    -- As tall as its words (the buff button's rule, #270); never in a fight.
    if not InCombatLockdown() then
        local height = ns.BuffButton.HeightFor(button.subtitle)
        if button:GetHeight() ~= height then button:SetHeight(height) end
    end
end

-- Lit (nil), or dimmed for blocked (Resurrect.Next's third answer, #640).
-- Its words and icon only: the reason above stays bright.
local function Dim(blocked)
    dimmed = blocked and { label = blocked.label,
        who = blocked.member.name and Util.DisplayName(blocked.member.name) or "a group member" } or nil
    local alpha = blocked and ResurrectButton.DIMMED_ALPHA or 1
    button.icon:SetAlpha(alpha)
    button.title:SetAlpha(alpha)
    button.subtitle:SetAlpha(alpha)
end

-- Whether a result is still being shown by it (and show it).
local function ShowRecentResult()
    if shownResult and GetTime() - shownResult.shownAt <= ResurrectButton.RESULT_SHOWN_SECONDS then
        button.result:SetText(shownResult.text)
        return true
    end
    shownResult = nil
    button.result:SetText("")
    return false
end

-- Nothing to press: no macro, and hidden unless keepShown. The button is
-- protected, so in a fight the game blocks showing or hiding it; the
-- fight's PLAYER_REGEN_DISABLED comes before the lockdown, so this already
-- ran then.
local function Empty(reason, keepShown)
    armed = nil
    notArmedReason = reason
    Dim(nil)
    SetMacro(nil)
    if not InCombatLockdown() then button:SetShown(keepShown and true or false) end
end

local function Dismissed()
    return dismissal ~= nil and not dismissal.over
end

-- The newest press whose cast went out: whom it's on.
local function Casting()
    for i = #presses, 1, -1 do
        if presses[i].sent then return presses[i] end
    end
end

-- Whom it's about: the first name on the first line (a long whole name is
-- cut short there, #264); the whole name below, wrapping. A ghost has
-- released. A name not loaded yet is "a group member".
local function ShowMember(member)
    local first = member.name and Util.FirstName(member.name) or "a group member"
    button.icon:SetTexture(member.icon or ns.BuffButton.PLACEHOLDER_ICON)
    SetLabels("Resurrect " .. first, member.spell .. " on "
        .. (member.name and Util.DisplayName(member.name) or first) .. (member.ghost and " (released)" or ""))
end

-- Write whom to resurrect next onto the button, or empty it. Out of combat
-- only. A press re-arms first (OnPreClick), so the moment of the press
-- decides.
local function Arm()
    if not button or InCombatLockdown() then return end
    local showingResult = ShowRecentResult()
    if not ns.Resurrect.On() then return Empty("the resurrect button is off") end
    local never = ns.Resurrect.Never()
    if never then return Empty(never) end
    -- The setting is every character's: one with no resurrection spell
    -- never sees the button, not even where it would go.
    if not ns.Resurrect.Spell() then return Empty("you have no resurrection spell") end
    Place()
    -- The buff button unlocked for moving (#606: this one moves with it):
    -- shown, so you see where it goes, with nothing to press.
    local buffBack = ns.db.buffBack
    if type(buffBack) == "table" and buffBack.unlocked then
        Empty("the buff button is unlocked for moving", true)
        SetLabels("Resurrect button", "Moves with the buff button")
        button.icon:SetTexture(ns.BuffButton.PLACEHOLDER_ICON)
        return
    end
    if Dismissed() then return Empty("dismissed: back in a few seconds while anyone is still dead") end
    -- Your resurrection under way (10 seconds): nothing to press, as the
    -- game would refuse it ("Another action is in progress").
    local raising = ns.Resurrect.CastingNow()
    if raising then
        local press = Casting()
        Empty("casting " .. raising, true)
        SetLabels("Casting " .. raising, press and ("on " .. Util.DisplayName(press.name)) or "")
        return
    end
    local offer, reason, blocked = ns.Resurrect.Next()
    if not offer and blocked then
        -- Someone is dead, and nobody can be resurrected now (#640).
        Empty(reason, true)
        Dim(blocked)
        ShowMember(blocked.member)
        if not showingResult then button.result:SetText("(" .. blocked.label .. ")") end
        return
    end
    if not offer then return Empty(reason or "nobody to resurrect", showingResult) end
    local macroText = ns.Resurrect.Macro(offer.unit, offer.spell)
    if not macroText then return Empty("the name or spell can't be put in a macro safely", showingResult) end
    SetMacro(macroText)
    armed = { name = offer.name, unit = offer.unit, spell = offer.spell, castIds = offer.castIds,
        ghost = offer.ghost, macroText = macroText }
    notArmedReason = nil
    Dim(nil)
    ShowMember(offer)
    button:SetShown(true)
end

local function ScheduleRecheck()
    if recheckScheduled then return end
    recheckScheduled = true
    C_Timer.After(ResurrectButton.RECHECK_SECONDS, ns.Diag.Wrap(function()
        recheckScheduled = false
        ResurrectButton.Refresh()
    end))
end

-- Re-arm now (out of combat), and keep looking while there's a reason to:
-- someone in your group could die or be resurrected (Resurrect.Watching), a
-- result showing, a press waiting or a dismissal running out.
function ResurrectButton.Refresh()
    if not button then return end
    ns.Resurrect.Prune()
    -- Before the look, so an error in it can't end the re-checks (#640).
    if ns.Resurrect.On() and (ns.Resurrect.Watching() or shownResult or #presses > 0 or Dismissed()) then
        ScheduleRecheck()
    end
    Arm()
end

-- One refresh on the next frame for any number of events now. Nothing
-- while the setting is off: turning it on refreshes (BuffButton.Refresh).
local function RefreshSoon()
    if refreshSoonScheduled or not button or not ns.Resurrect.On() then return end
    refreshSoonScheduled = true
    C_Timer.After(0, ns.Diag.Wrap(function()
        refreshSoonScheduled = false
        ResurrectButton.Refresh()
    end))
end

-- A fight is starting: empty and hide it while the game still allows it.
function ResurrectButton.OnCombatStart()
    pressFromDownHalf = nil
    if button then Empty("in combat", false) end
end

------------------------------------------------------------------------
-- Pressing, and the game's answer
------------------------------------------------------------------------

-- The same line goes to chat once, however often the press is repeated:
-- again only after RESULT_SHOWN_SECONDS without it. By its text, so two
-- members refused in turn, each put behind the other (#640), fold too.
local saidInChat = {} -- [text] = when it last came up
local function SayOnce(text)
    local now = GetTime()
    for line, at in pairs(saidInChat) do
        if now - at >= ResurrectButton.RESULT_SHOWN_SECONDS then saidInChat[line] = nil end
    end
    if saidInChat[text] == nil then ns.Print(text) end
    saidInChat[text] = now
end

local function ShowResult(text, alsoInChat)
    shownResult = { text = text, shownAt = GetTime() }
    lastResultText = text
    ns.Diag.LogFolded("result", "resurrect", "%s", text)
    if alsoInChat then SayOnce(text) end
end

local function ForgetPress(press)
    for i, waiting in ipairs(presses) do
        if waiting == press then
            table.remove(presses, i)
            return true
        end
    end
    return false
end

-- The game cast nothing for a press (it found nobody to cast on: the [dead]
-- check, say): they go last a moment, so the next press tries the next.
local function Ignored(press)
    ns.Resurrect.NoteRefused(press.name)
    ShowResult("No answer: the game cast nothing on " .. Util.DisplayName(press.name) .. ".", true)
end

-- No answer in time. A press the game cast nothing for is Ignored; a failed
-- cast gave no reason; a cast that went out but was never answered may have
-- landed.
local function Unanswered(press)
    if not ForgetPress(press) then return end
    local who = Util.DisplayName(press.name)
    if press.failed then
        ShowResult("Couldn't resurrect " .. who .. " (the game gave no reason).", true)
    elseif press.sent then
        ShowResult("No word back on " .. press.spell .. " for " .. who .. ".")
    else
        Ignored(press)
    end
    ResurrectButton.Refresh()
end

local function WatchForAnswer(press, seconds)
    local watch = {}
    press.watch = watch
    C_Timer.After(seconds + 0.1, ns.Diag.Wrap(function()
        if press.watch == watch then Unanswered(press) end
    end))
end

local function Take(press)
    press.name, press.unit, press.spell, press.castIds = armed.name, armed.unit, armed.spell, armed.castIds
    ns.Diag.LogFolded("press", "resurrect", "pressed: %s", armed.macroText)
    return press
end

local function AddPress()
    local newest = presses[#presses]
    if newest and not newest.sent then table.remove(presses) end
    local press = Take({ at = GetTime() })
    presses[#presses + 1] = press
    while #presses > ns.BuffButton.MAX_PRESSES_WATCHED do table.remove(presses, 1) end
    WatchForAnswer(press, ResurrectButton.ANSWER_SECONDS)
    return press
end

-- A new press, with the last one still not sent: the game says a cast is sent
-- (or refuses it) as the press runs, so after ERROR_ANSWER_SECONDS it cast
-- nothing. Settled now, or clicking faster than ANSWER_SECONDS would try the
-- same member for ever (#640).
local function SettleIgnored()
    local newest = presses[#presses]
    if not newest or newest.sent or GetTime() - newest.at <= ResurrectButton.ERROR_ANSWER_SECONDS then return end
    ForgetPress(newest)
    Ignored(newest)
end

-- A press while it's dimmed (#640).
local function SayWhyNot()
    ShowResult("Can't resurrect " .. dimmed.who .. ": " .. dimmed.label .. ".")
    ShowRecentResult()
end

-- Before the secure action runs, for each half of a left click or a press
-- of its key: re-arm at the last moment, and note the press (on its down
-- half, or its up half when no down half came first). If the button holds
-- someone else by the up half, and nothing went out yet, that's whom the
-- press is about. Any other mouse button has no secure action. Still dimmed
-- after that look, it has nothing to cast: it says why not, once a press
-- (#640).
local dimmedPressSaid = false
local function OnPreClick(_, mouseButton, isDown)
    if mouseButton ~= "LeftButton" then return end
    -- The up half of a press held down isn't a new one: it may be the half
    -- that casts.
    if isDown == true or not pressFromDownHalf then SettleIgnored() end
    Arm()
    if isDown == true then
        pressFromDownHalf = armed and AddPress() or nil
        dimmedPressSaid = not armed and dimmed ~= nil
        if dimmedPressSaid then SayWhyNot() end
        return
    end
    local press = pressFromDownHalf
    pressFromDownHalf = nil
    if not press then
        if armed then AddPress() elseif dimmed and not dimmedPressSaid then SayWhyNot() end
        dimmedPressSaid = false
        return
    end
    if not press.sent and armed and (armed.name ~= press.name or armed.spell ~= press.spell) then
        Take(press)
        press.at = GetTime()
        WatchForAnswer(press, ResurrectButton.ANSWER_SECONDS)
    end
end

-- Right-click dismisses it (on the press's last half): it comes back after
-- DISMISS_SECONDS while anyone is still there to resurrect.
local function OnPostClick(_, mouseButton, isDown)
    -- The down half of a press is the player's hardware event: a /say line
    -- held for one goes now (#271, ChatQueue.OnHardwareEvent), as the buff
    -- button's does. After the secure action, so the cast never waits.
    if isDown == true then ns.ChatQueue.OnHardwareEvent() end
    if mouseButton ~= "RightButton" or isDown == true then return end
    -- Its own timer brings it back at DISMISS_SECONDS on the dot (the
    -- owner's 10 seconds, #606), not at the next re-check; comparing the
    -- clock's difference with the time could fall short by a rounding error.
    local this = { over = false }
    dismissal = this
    C_Timer.After(ResurrectButton.DISMISS_SECONDS, ns.Diag.Wrap(function()
        this.over = true
        ResurrectButton.Refresh()
    end))
    ShowResult(string.format("Dismissed: back in %d seconds while anyone is still dead.",
        ResurrectButton.DISMISS_SECONDS))
    GameTooltip:Hide()
    ResurrectButton.Refresh()
end

-- The newest waiting press a cast of spellId answers, for which wanted holds.
local function PressFor(unit, spellId, wanted)
    if unit ~= "player" or Util.IsSecret(spellId) or type(spellId) ~= "number" then return nil end
    for i = #presses, 1, -1 do
        local press = presses[i]
        if press.castIds[spellId] and wanted(press) then return press end
    end
end

local function Readable(value)
    if Util.IsSecret(value) or type(value) ~= "string" or value == "" then return nil end
    return value
end

-- The cast answering a press: by its GUID, or when the game gave none, the
-- newest press sent without one.
local function PressForCast(unit, castGUID, spellId)
    local guid = Readable(castGUID)
    if guid then
        local press = PressFor(unit, spellId, function(p) return p.castGUID == guid end)
        if press then return press end
    end
    return PressFor(unit, spellId, function(p) return p.sent and p.castGUID == nil end)
end

function ResurrectButton.OnSpellcastSent(unit, _, castGUID, spellId)
    local press = PressFor(unit, spellId, function(p) return not p.sent end)
    if not press then return end
    press.sent = true
    press.castGUID = Readable(castGUID)
    WatchForAnswer(press, ResurrectButton.SENT_ANSWER_SECONDS)
    RefreshSoon()
end

-- It landed: they can accept it now, and aren't offered it again meanwhile.
function ResurrectButton.OnSpellcastSucceeded(unit, castGUID, spellId)
    local press = PressForCast(unit, castGUID, spellId)
    if not press then return end
    ForgetPress(press)
    ns.Resurrect.NoteGiven(press.name)
    ShowResult("Cast " .. press.spell .. " on " .. Util.DisplayName(press.name) .. ": they can accept it now.")
    ResurrectButton.Refresh()
end

-- Whether a refusal is about them, not you: the buff button's list, or any
-- text that names the target ("Target has a resurrection pending", "Target
-- cannot be resurrected", "Target is alive", "Target must be in this
-- instance": the client's own, docs/forever-facts.md).
local function AboutThem(kind, text)
    return kind == "target" or text:lower():find("%f[%a]target%f[%A]") ~= nil
end

local function ReportRefusal(press, text)
    ForgetPress(press)
    local kind = ns.BuffButton.RefusalKind(text)
    if kind == "cooldown" then return ResurrectButton.Refresh() end
    -- Before the note below, which changes whom it would offer (#642).
    ns.Reports.OnRefusal("resurrect", text, function() return ns.Resurrect.Offers(press.name) end)
    -- Only a refusal about them puts them last (out of range, out of
    -- sight); one about you (mana, moving) nobody.
    if AboutThem(kind, text) then ns.Resurrect.NoteRefused(press.name) end
    ShowResult("Couldn't resurrect " .. Util.DisplayName(press.name) .. ": " .. Util.StripChat(text), true)
    ResurrectButton.Refresh()
end

-- The cast failed: its reason is the game's error text, which follows (or
-- came just before); without one, Unanswered says so.
local unclaimedError
function ResurrectButton.OnSpellcastFailed(unit, castGUID, spellId)
    local press = PressForCast(unit, castGUID, spellId)
    if not press then return end
    local now = GetTime()
    press.sent, press.failed, press.failedAt = true, true, now
    local recent = unclaimedError
    unclaimedError = nil
    if recent and recent.at >= press.at and now - recent.at <= ResurrectButton.ERROR_ANSWER_SECONDS then
        return ReportRefusal(press, recent.text)
    end
    WatchForAnswer(press, ResurrectButton.ERROR_ANSWER_SECONDS)
end

-- Stopped with nothing to say (you moved, or cancelled it): answered.
function ResurrectButton.OnSpellcastStopped(unit, castGUID, spellId)
    local press = PressForCast(unit, castGUID, spellId)
    if not press or press.failed then return end
    ForgetPress(press)
    lastResultText = "the cast of " .. press.spell .. " stopped"
    ResurrectButton.Refresh()
end

function ResurrectButton.OnUIError(_, message)
    local text = Readable(message)
    if not text then return end
    local now = GetTime()
    local press
    for i = #presses, 1, -1 do
        local p = presses[i]
        if p.failed and now - p.failedAt <= ResurrectButton.ERROR_ANSWER_SECONDS then press = p break end
    end
    local newest = presses[#presses]
    if not press and newest and not newest.sent and now - newest.at <= ResurrectButton.ERROR_ANSWER_SECONDS then
        press = newest
    end
    if press then return ReportRefusal(press, text) end
    unclaimedError = { text = text, at = now }
end

-- A group member's health changed: alive again forgets the notes about
-- their last death (Resurrect.Forget), and a death, or a return to life,
-- re-arms soon. In a fight nothing arms: the fight's end looks again.
function ResurrectButton.OnUnitHealth(unit)
    if type(unit) ~= "string" or not (unit:match("^party%d$") or unit:match("^raid%d%d?$")) then return end
    local dead = Util.ReadGameValues(UnitIsDeadOrGhost, unit)
    if dead == false then
        local name = Util.UnitFullName(unit)
        if name then ns.Resurrect.Forget(name) end
    end
    if (dead == true) ~= (deadSeen[unit] == true) then
        deadSeen[unit] = dead == true or nil
        if not InCombatLockdown() then RefreshSoon() end
    end
end

------------------------------------------------------------------------
-- Creating
------------------------------------------------------------------------

-- Where the tooltip opens (#651, as the buff button's, #645): while the
-- result line is above the button, above the line, so a click's result isn't
-- behind the tooltip under the pointer. With the button below the buff
-- button the line is under it, and the tooltip opens above as usual.
local function OwnTooltip(self)
    if placedBelow then return GameTooltip:SetOwner(self, "ANCHOR_TOP") end
    GameTooltip:SetOwner(self, "ANCHOR_NONE")
    GameTooltip:SetPoint("BOTTOM", self, "TOP", 0, ResurrectButton.RESULT_ROOM)
end

-- Near the screen's top there may be no room above the line for the tooltip,
-- and the game would push it back down over the line. It then opens beside
-- the button (the line is no wider than it): on the right, or on the left
-- where the right has no room. Its size is read once it is filled; anything
-- the game won't say leaves it above.
local function KeepLineClear(self)
    if placedBelow then return end
    local Measured = ns.BuffButton.Measured
    local top, screenTop = Measured(self, "GetTop"), Measured(UIParent, "GetTop")
    local height = Measured(GameTooltip, "GetHeight")
    if not (top and screenTop and height) or top + ResurrectButton.RESULT_ROOM + height <= screenTop then return end
    local right, screenRight = Measured(self, "GetRight"), Measured(UIParent, "GetRight")
    local width = Measured(GameTooltip, "GetWidth")
    local left = right and screenRight and width and right + width > screenRight
    GameTooltip:ClearAllPoints()
    GameTooltip:SetPoint(left and "TOPRIGHT" or "TOPLEFT", self, left and "TOPLEFT" or "TOPRIGHT", 0, 0)
end

local function ShowTooltip(self)
    OwnTooltip(self)
    GameTooltip:AddLine(ns.TITLE .. ": resurrect button")
    local r, g, b = ns.Colours.RGB("title")
    local subtitle = button.subtitle:GetText()
    if subtitle and subtitle ~= "" then GameTooltip:AddLine(subtitle, r, g, b, true) end
    r, g, b = ns.Colours.RGB("bright")
    if armed then
        GameTooltip:AddLine("Casts " .. armed.spell .. " on " .. Util.DisplayName(armed.name)
            .. "; your target stays as it is. They choose whether to accept it.", r, g, b, true)
    elseif dimmed then
        GameTooltip:AddLine("Nobody can be resurrected now (" .. dimmed.label
            .. "). It lights up by itself when someone can.", r, g, b, true)
    end
    r, g, b = ns.Colours.RGB("text")
    GameTooltip:AddLine("First those who can resurrect, then the tank, then everyone else; the nearest first "
        .. "where the game says.", r, g, b, true)
    GameTooltip:AddLine(string.format("Click, or its key in Key Bindings > Friendly Forever, to cast. Right-click to "
        .. "dismiss it for %d seconds.", ResurrectButton.DISMISS_SECONDS), r, g, b, true)
    GameTooltip:Show()
    KeepLineClear(self)
end

local function CreateEventFrame()
    eventFrame = CreateFrame("Frame")
    local handlers = {
        UNIT_SPELLCAST_SENT = ResurrectButton.OnSpellcastSent,
        UNIT_SPELLCAST_SUCCEEDED = ResurrectButton.OnSpellcastSucceeded,
        UNIT_SPELLCAST_FAILED = ResurrectButton.OnSpellcastFailed,
        UNIT_SPELLCAST_FAILED_QUIET = ResurrectButton.OnSpellcastStopped,
        UNIT_SPELLCAST_INTERRUPTED = ResurrectButton.OnSpellcastStopped,
        UI_ERROR_MESSAGE = ResurrectButton.OnUIError,
        PLAYER_REGEN_DISABLED = ResurrectButton.OnCombatStart,
        PLAYER_REGEN_ENABLED = ResurrectButton.Refresh,
        UNIT_HEALTH = ResurrectButton.OnUnitHealth,
        GROUP_ROSTER_UPDATE = function()
            deadSeen = {}
            RefreshSoon()
        end,
        INCOMING_RESURRECT_CHANGED = RefreshSoon,
        -- SPELLS_CHANGED needs nothing here: the buff button's handler
        -- refreshes, and its Refresh refreshes this one.
        -- Your own death and return (#640), into or out of a battleground,
        -- onto a mount or a flight path and off it: the re-check is what's
        -- relied on (#594), these make it sooner.
        PLAYER_DEAD = RefreshSoon,
        PLAYER_ALIVE = RefreshSoon,
        PLAYER_UNGHOST = RefreshSoon,
        ZONE_CHANGED_NEW_AREA = RefreshSoon,
        PLAYER_MOUNT_DISPLAY_CHANGED = RefreshSoon,
        PLAYER_CONTROL_LOST = RefreshSoon,
        PLAYER_CONTROL_GAINED = RefreshSoon,
    }
    for event in pairs(handlers) do
        if event:find("^UNIT_SPELLCAST") then
            eventFrame:RegisterUnitEvent(event, "player")
        else
            eventFrame:RegisterEvent(event)
        end
    end
    eventFrame:SetScript("OnEvent", function(_, event, ...) ns.Diag.Call(handlers[event], ...) end)
end

-- Made with the buff button (BuffButton.Create), out of combat, since it
-- hangs from it.
function ResurrectButton.Create(buffButton)
    if button or not buffButton or InCombatLockdown() then return end
    button = CreateFrame("Button", ResurrectButton.FRAME_NAME, UIParent, "SecureActionButtonTemplate")
    button:SetSize(ns.BuffButton.WIDTH, ns.BuffButton.MIN_HEIGHT)
    button:SetFrameStrata("MEDIUM")
    button:SetClampedToScreen(true)
    -- Both halves of a press arrive; the secure template acts on the one
    -- the game's key-down setting says (as the buff button's).
    button:RegisterForClicks("AnyUp", "AnyDown")
    button:SetScript("PreClick", ns.Diag.Wrap(OnPreClick))
    button:SetScript("PostClick", ns.Diag.Wrap(OnPostClick))
    button:SetScript("OnEnter", ShowTooltip)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(ns.Colours.RGBA("shade"))
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetSize(36, 36)
    button.icon:SetPoint("TOPLEFT", 4, -4)
    button.title = button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    button.title:SetPoint("TOPLEFT", button.icon, "TOPRIGHT", 6, -2)
    button.title:SetPoint("TOPRIGHT", button, "TOPRIGHT", -6, -6)
    button.title:SetJustifyH("LEFT")
    button.title:SetWordWrap(false)
    button.subtitle = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    button.subtitle:SetPoint("TOPLEFT", button, "TOPLEFT", ns.BuffButton.TEXT_LEFT, -ns.BuffButton.SUBTITLE_TOP)
    button.subtitle:SetPoint("TOPRIGHT", button, "TOPRIGHT", -ns.BuffButton.TEXT_RIGHT, -ns.BuffButton.SUBTITLE_TOP)
    button.subtitle:SetJustifyH("LEFT")
    button.subtitle:SetJustifyV("TOP")
    button.subtitle:SetWordWrap(true)
    -- A result goes on the side away from the buff button (Place).
    button.result = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    button.result:SetWidth(ns.BuffButton.WIDTH)
    button.result:SetWordWrap(true)
    button.result:SetMaxLines(ns.BuffButton.RESULT_LINES)
    Place()
    button:Hide()

    CreateEventFrame()
    ResurrectButton.Refresh()
end

------------------------------------------------------------------------
-- For /friendly buffback and the tests
------------------------------------------------------------------------

function ResurrectButton.Frame() return button end
function ResurrectButton.Armed() return armed end

-- As BuffButton.LastResultLine (#636).
function ResurrectButton.LastResultLine() return "resurrect last result: " .. lastResultText end

function ResurrectButton.StatusLines()
    local out = {}
    out[#out + 1] = "resurrect button: " .. (ns.Resurrect.On() and "on" or "off")
    if armed then
        out[#out + 1] = "resurrect: " .. armed.spell .. " on " .. Util.DisplayName(armed.name)
        out[#out + 1] = "resurrect macro: " .. armed.macroText
    else
        out[#out + 1] = "resurrect: " .. tostring(notArmedReason or "nobody to resurrect")
            .. (dimmed and " (shown dimmed)" or "")
    end
    -- Each dead member and why (#640).
    for _, line in ipairs(ns.Resurrect.Lines()) do out[#out + 1] = "resurrect: " .. line end
    out[#out + 1] = ResurrectButton.LastResultLine()
    return out
end
