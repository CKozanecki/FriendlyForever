-- The Buffs tab (#408): who gets each of your buffs, and where. A tab of the
-- options panel (Options.lua), shown in place of a message type's rows.
--
-- At the top, for every place: your buffs in the order they're offered,
-- each with its icon, Up and Down, and Never offer; then the self-buff,
-- water-breathing, form and group-version options (passers-by moved to the
-- Favours tab, #491), and buff mode's key, when it turns on and off by
-- itself and top-up (from the Buff Back tab, #491; made by Options.lua's
-- CreateBuffMode). Below, a sub-tab for each place
-- (BuffRules.PLACES): Strangers (who buff you), Party, Raid and
-- PvP (battlegrounds and arenas), each with a row per buff for others: its
-- icon, its name, and a labelled "who gets it" button whose list ticks
-- Everyone, a role (not for strangers) or classes, or turns it Off; and, but
-- for strangers, its Always and Never names, opened under its row. Each
-- place's own options follow its rows.
--
-- Until the player chooses how to start (BuffRules.Pending), each sub-tab
-- shows the choice, "Keep my settings" or "Use the new defaults", and the
-- rules in force greyed: nothing changes that the player didn't press (the
-- owner, #408). Everything saves at once and refreshes the button.
local _, ns = ...

local BuffsTab = {}
ns.BuffsTab = BuffsTab

BuffsTab.PLACE_TEXT = { strangers = "Strangers", party = "Party", raid = "Raid", pvp = "PvP" }
BuffsTab.PLACE_HELP = {
    strangers = "Strangers: players outside your group who buff you. A stranger's role can't be seen, so it's "
        .. "by class. Passers-by get these rules too. Returning the favour, its line and timing are on the "
        .. "Favours tab.",
    party = "Party: buff mode in a party, and on yourself when you're not in a group.",
    raid = "Raid: buff mode in a raid group.",
    pvp = "PvP: battlegrounds (before the gates open) and arenas. Every buff is off here unless you turn it on.",
}
BuffsTab.ROLE_TEXT = { tanks = "Tanks", healers = "Healers", damage = "Damage" }
BuffsTab.INTRO = "Who gets your buffs, and where. These rules are for strangers (who buff you, or pass by) "
    .. "and for buff mode (your party, raid, battleground or arena), whose key and switches are below. "
    .. "Thanks, returning favours and passers-by are on the Favours tab."
BuffsTab.CHOICE_TEXT = "Your buff rules haven't moved to the new places yet. Until you choose, buff mode "
    .. "and returning favours work exactly as before."
BuffsTab.KEEP_NOTE = "copies your rules to Party and Raid; PvP starts off"
BuffsTab.NEW_NOTE = "recommended if you never changed them, or aren't sure"
-- A Names button's tooltip while pending.
BuffsTab.PENDING_NAMES = "Your Always and Never names for this buff, in force everywhere until you choose. "
    .. "\"Keep my settings\" carries them to Party and Raid; \"Use the new defaults\" starts without them."
-- The longest summary the who-gets button shows; a longer one is counted.
BuffsTab.SUMMARY_LETTERS = 24
-- The buffBack settings this tab shows. The Favours tab's Reset leaves
-- them as they are (Core.lua's ns.ResetType): it's for that tab's settings.
-- Passers-by is the Favours tab's (#491), so its Reset resets it; buff
-- mode's key, triggers and top-up are this tab's (#491), so it doesn't.
BuffsTab.FIELDS = { "buffOrder", "neverOffer", "whoGets", "whoChoice", "whoStrangers", "whoParty", "whoRaid",
    "whoPvP", "selfBuffs", "soloOwnBuffs", "groupVersions", "groupEnough", "raidSplit", "bgPrepBuff",
    "breathNearWater", "fastCastInForm", "resurrect", "buffModeKey", "autoOnJoin", "autoOnDeath", "autoOnBuffed",
    "autoOnMissing", "autoOnCampfire", "autoOffPull", "autoOffDone", "autoOffMinutes", "topUpMinutes" }
-- "Fast-cast buffs in form" (#452, the owner's words; Ghost Wolf too, #466).
BuffsTab.FAST_CAST_TOOLTIP = "For druid forms and Ghost Wolf. In a form, buff mode's key doesn't cast your buffs, "
    .. "so scrolling never takes you out of the form; a click on the button still does. On: the key casts them "
    .. "in a form too, and the game takes you out of the form; once everyone who needed a buff then is done, the "
    .. "button offers your form back, before anyone who turns up later. Weapon buffs always work with the key."
-- "Resurrect button" (#606, the owner's decisions of 2026-12-10; first
-- #599's "Resurrect with buff button").
BuffsTab.RESURRECT_LABEL = "Resurrect button"
-- Built when the tab is, so a file missing after an update (#606: restart
-- the game) can't stop this one loading.
function BuffsTab.ResurrectTooltip()
    return "Priests, paladins, shamans and druids. Out of combat, a button of its own, just above the buff button, "
        .. "offers your resurrection spell (Resurrection, Redemption, Ancestral Spirit or Revive, never Rebirth) to a "
        .. "dead party or raid member in range, released ones too, when you have the mana for it, buff mode or not. "
        .. "First those who can resurrect, then the tank, then everyone else, the nearest first where the game says. "
        .. "It casts only when you click it or press its key (Key Bindings > Friendly Forever, none by default); buff "
        .. "mode's key never does. Never in combat, in a battleground or while you ride. Right-click dismisses it for "
        .. ns.ResurrectButton.DISMISS_SECONDS .. " seconds. Off by default."
end
-- The who-gets list's height, from the top: Everyone (6 + 32), the roles
-- (2 + 32), "Classes:" (4 + 12), three rows of classes (3 x (2 + 32)), Off
-- (4 + 22) and a margin of 8. Its shade covers all it holds (#408's review).
BuffsTab.LIST_HEIGHT = 6 + 32 + 2 + 32 + 4 + 12 + 3 * (2 + 32) + 4 + 22 + 8
-- Its width, from the left: the class boxes start at 8, three columns of a
-- box (32) and 90 between them put the third's label at about 286, and its
-- longest ("Shaman", about 46) needs room to about 332, plus a margin.
BuffsTab.LIST_WIDTH = 350
BuffsTab.WHO_WIDTH = 200
-- A who-gets row, from the content's left: the icon's 40, the name, the
-- button (6 + 200) and Names (6 + 90): 572, inside the narrowest content
-- (600). The name holds "Power Word: Fortitude (not known yet)" on one line,
-- as the simulated client measures it: the rows are too close for two (the UI
-- simulator, spec/layout_spec.lua). So "Who gets it:" heads the column once.
BuffsTab.WHO_NAME_WIDTH = 230

local area           -- the tab's frame
local w              -- Options.widgets
local place = "party" -- the sub-tab shown
local namesKey       -- the buff whose Always and Never boxes are open, or nil
local listKey        -- the buff whose who-gets list is open, or nil

local function UI() return ns.Options.UI end

local function BuffBack() return UI().BuffBack() end

-- Your class's buffs in your order (read checked, #330).
local function OrderedClassBuffs()
    return ns.BuffData.InOrder(ns.BuffData.ClassBuffs(), ns.Config.Field("buffBack", "buffOrder"))
end

-- Self-buffs (#44) have no rule: only you get them. Nor has a buff offered
-- only when asked for (Water Walking, #350): whoever asks gets it.
local function HasWho(buff)
    return not buff.selfCast and not buff.requestOnly
end

local function NameText(buff)
    local name = ns.BuffData.SpellName(buff) or buff.key
    if buff.selfCast then name = name .. " " .. ns.Colours.Text("muted", "(you only)") end
    if buff.requestOnly then name = name .. " " .. ns.Colours.Text("muted", "(when asked)") end
    if not ns.BuffData.IsKnown(buff) then name = name .. " " .. ns.Colours.Text("muted", "(not known yet)") end
    return name
end

local function Count(names)
    local n = 0
    for _ in pairs(type(names) == "table" and names or {}) do n = n + 1 end
    return n
end

-- A rule as the who-gets button shows it: a short summary, and the whole
-- rule for its tooltip.
function BuffsTab.Summary(entry)
    local always = Count(entry.always)
    local tail = always > 0 and (", " .. always .. (always == 1 and " name" or " names")) or ""
    if entry.everyone == true then return "Everyone" .. tail, "Everyone" .. tail end
    local parts, roles, classes = {}, 0, 0
    for _, tick in ipairs(ns.BuffRules.ROLE_TICKS) do
        if entry[tick] == true then
            parts[#parts + 1] = BuffsTab.ROLE_TEXT[tick]
            roles = roles + 1
        end
    end
    for _, class in ipairs(ns.BuffRules.CLASSES) do
        if type(entry.classes) == "table" and entry.classes[class] == true then
            parts[#parts + 1] = UI().ClassText(class)
            classes = classes + 1
        end
    end
    local full = (#parts == 0 and "Off" or table.concat(parts, ", ")) .. tail
    if #full <= BuffsTab.SUMMARY_LETTERS then return full, full end
    local short = {}
    if roles > 0 then short[#short + 1] = roles .. (roles == 1 and " role" or " roles") end
    if classes > 0 then short[#short + 1] = classes .. (classes == 1 and " class" or " classes") end
    return table.concat(short, ", ") .. tail, full
end

-- What the who-gets button says before the choice: the 1.3.3 rule in force.
local function PendingSummary(buff)
    if place == "strangers" then return "Anyone who can use it" end
    return ns.BuffRules.RULE_TEXT[ns.BuffRules.Rule(buff)]
end

------------------------------------------------------------------------
-- The who-gets list: one, shown under the row it was opened from
------------------------------------------------------------------------

local function CloseList()
    listKey = nil
    if w.whoList then w.whoList:Hide() end
end

-- After a change from the list or a box: the button and the tab show it.
local function Changed(ok, why)
    if ok == false and why then ns.Print("who gets it not changed: " .. why .. ".") end
    ns.Options.Refresh()
end

function BuffsTab.SetTick(tick, on)
    if not listKey then return end
    Changed(ns.BuffRules.SetTick(listKey, place, tick, on))
end

function BuffsTab.SetClass(class, on)
    if not listKey then return end
    Changed(ns.BuffRules.SetPlaceClass(listKey, place, class, on))
end

function BuffsTab.SetOff()
    if not listKey then return end
    Changed(ns.BuffRules.SetOff(listKey, place))
end

-- Open (or close, when it's open for key) the list for key's row.
function BuffsTab.ToggleList(key)
    UI().ClearEditFocus()
    if listKey == key and w.whoList:IsShown() then return CloseList() end
    listKey = key
    w.whoList.Layer()
    w.whoList:Show()
    ns.Options.Refresh()
end

-- At the row's right end, so it stays inside the page: below the row, or
-- above it when the view shows too little below and more above (a row near
-- the bottom of the view would hang its list off the screen; the UI
-- simulator). Edges the game can't give yet leave it below. The row is
-- measured by its who button, always shown when the list can open (Names
-- isn't, for strangers); both are 22 high, side by side.
local function PlaceList(list, row)
    list:ClearAllPoints()
    local scroll = ns.Options.widgets.scroll
    local rowTop, viewTop = row.who:GetTop(), scroll and scroll:GetTop()
    local up = false
    if type(rowTop) == "number" and type(viewTop) == "number" then
        local below = rowTop - row.who:GetHeight() - (viewTop - scroll:GetHeight())
        local above = viewTop - rowTop
        up = below < BuffsTab.LIST_HEIGHT + 2 and above > below
    end
    if up then
        list:SetPoint("BOTTOMRIGHT", row.names, "TOPRIGHT", 0, 2)
    else
        list:SetPoint("TOPRIGHT", row.names, "BOTTOMRIGHT", 0, -2)
    end
end

local function FillList(row)
    local list = w.whoList
    if not listKey or not row then return list:Hide() end
    local buff = ns.BuffData.ByKey(listKey)
    if not buff then return CloseList() end
    PlaceList(list, row)
    local entry = ns.BuffRules.PlaceEntry(buff, place)
    list.everyone:SetChecked(entry.everyone == true)
    local strangers = place == "strangers"
    for _, tick in ipairs(ns.BuffRules.ROLE_TICKS) do
        list[tick]:SetShown(not strangers)
        list[tick]:SetChecked(entry[tick] == true)
    end
    for _, class in ipairs(ns.BuffRules.CLASSES) do
        list.classes[class]:SetChecked(type(entry.classes) == "table" and entry.classes[class] == true)
    end
end

local function CreateList()
    local ui = UI()
    -- It floats over the rows, so it isn't part of the tab's height (#482).
    local list = ns.Options.Floating(CreateFrame("Frame", nil, area))
    list:SetFrameStrata("DIALOG")
    list:SetSize(BuffsTab.LIST_WIDTH, BuffsTab.LIST_HEIGHT)
    list:Hide()
    -- Two layers of the palette's shade: dark enough to read over the rows.
    for _, layer in ipairs({ "BACKGROUND", "BORDER" }) do
        local shade = list:CreateTexture(nil, layer)
        shade:SetAllPoints(list)
        shade:SetColorTexture(ns.Colours.RGBA("shade"))
    end
    -- Behind the list: a click anywhere else closes it, as the dropdown's does (#274).
    local catcher = CreateFrame("Button", nil, list)
    catcher:SetAllPoints(UIParent)
    catcher:EnableMouse(true)
    catcher:SetScript("OnClick", CloseList)
    list.catcher = catcher
    list.everyone = ui.Checkbox(list, "Everyone", function(on) BuffsTab.SetTick("everyone", on) end)
    list.everyone:SetPoint("TOPLEFT", list, "TOPLEFT", 8, -6)
    local prev
    for i, tick in ipairs(ns.BuffRules.ROLE_TICKS) do
        local cb = ui.Checkbox(list, BuffsTab.ROLE_TEXT[tick], function(on) BuffsTab.SetTick(tick, on) end)
        if i == 1 then
            cb:SetPoint("TOPLEFT", list.everyone, "BOTTOMLEFT", 0, -2)
        else
            cb:SetPoint("LEFT", prev.label, "RIGHT", 16, 0)
        end
        list[tick] = cb
        prev = cb
    end
    list.classesLabel = ui.Label(list, "Classes:", "GameFontNormalSmall")
    list.classesLabel:SetPoint("TOPLEFT", list.tanks, "BOTTOMLEFT", 4, -4)
    list.classes = {}
    local rowStart
    for i, class in ipairs(ns.BuffRules.CLASSES) do
        local cb = ui.Checkbox(list, ui.ClassText(class), function(on) BuffsTab.SetClass(class, on) end)
        if (i - 1) % 3 == 0 then
            cb:SetPoint("TOPLEFT", rowStart or list.classesLabel, "BOTTOMLEFT", rowStart and 0 or -4, -2)
            rowStart = cb
        else
            cb:SetPoint("LEFT", prev, "RIGHT", 90, 0)
        end
        list.classes[class] = cb
        prev = cb
    end
    list.off = ui.Button(list, "Off", 60, function() BuffsTab.SetOff() end)
    list.off:SetPoint("TOPLEFT", rowStart, "BOTTOMLEFT", 4, -4)
    ui.Tooltip(list.off, "Nobody gets it here: every tick cleared. Always names still get it.")
    -- The catcher and these controls are children of one list, so they share
    -- a frame level, and the game doesn't say which takes a click where they
    -- overlap: the catcher could take a tick's click and close the list
    -- without saving (#427, as in the options dropdowns). Put the controls
    -- above it, each time the list opens.
    function list.Layer()
        local base = list:GetFrameLevel()
        catcher:SetFrameLevel(base)
        list.everyone:SetFrameLevel(base + 2)
        for _, tick in ipairs(ns.BuffRules.ROLE_TICKS) do list[tick]:SetFrameLevel(base + 2) end
        for _, class in ipairs(ns.BuffRules.CLASSES) do list.classes[class]:SetFrameLevel(base + 2) end
        list.off:SetFrameLevel(base + 2)
    end
    list:SetScript("OnShow", list.Layer)
    list:SetScript("OnHide", function() listKey = nil end)
    w.whoList = list
end

------------------------------------------------------------------------
-- Always and Never names: one pair of boxes, under the row they're for
------------------------------------------------------------------------

function BuffsTab.ToggleNames(key)
    UI().ClearEditFocus()
    namesKey = namesKey ~= key and key or nil
    CloseList()
    ns.Options.Refresh()
end

-- A box lost focus: save it to the buff and place it was opened for, or say
-- why not and show what's kept. Unchanged text isn't saved.
function BuffsTab.SetNames(key, forPlace, list, text)
    if not key or not forPlace or text == ns.BuffRules.NamesText(key, list, forPlace) then
        return ns.Options.Refresh()
    end
    local ok, why = ns.BuffRules.SetNames(key, list, text, forPlace)
    if not ok then ns.Print((list == "always" and "Always" or "Never") .. " list not saved: " .. why .. ".") end
    ns.Options.Refresh()
end

------------------------------------------------------------------------
-- Paladins: the Blessings given in this raid (Raid sub-tab; not saved)
------------------------------------------------------------------------

function BuffsTab.SetRaidBlessing()
    BuffBack() -- the button then refreshes from it: never a damaged section (#330)
    local keys = {}
    for _, cb in ipairs(w.who.raidBlessings) do
        if cb:IsShown() and cb.key and cb:GetChecked() then keys[#keys + 1] = cb.key end
    end
    local ok, why = ns.BuffRules.SetRaidBlessings(keys)
    if not ok then ns.Print("Blessings for this raid not changed: " .. why .. ".") end
    ns.Options.Refresh()
end

local function FillRaidBlessings(shown, last)
    local who = w.who
    local mine = shown and ns.BuffRules.MyBlessings() or {}
    -- Whether you're in a raid, as buff mode reads it (#372): true or false,
    -- or nil when the game won't say or its answer and the raid's slots
    -- disagree. Only true lets the boxes change the choice (BuffRules.
    -- SetRaidBlessings takes a new one only in a raid); a choice kept while
    -- the answer can't be read still shows ticked, under a header that says
    -- so (the owner's decision on #372).
    local inRaid = ns.GroupBuffs.RaidAnswer()
    who.raidHeader:SetShown(#mine > 0)
    for i, cb in ipairs(who.raidBlessings) do
        local buff = mine[i]
        cb:SetShown(buff ~= nil)
        cb.key = buff and buff.key
        if buff then
            cb.label:SetText(ns.BuffData.SpellName(buff) or buff.key)
            cb:SetChecked(ns.BuffRules.CoversInRaid(buff))
            cb:SetEnabled(inRaid == true)
        end
    end
    if #mine == 0 then return last end
    who.raidHeader:ClearAllPoints()
    who.raidHeader:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, -12)
    who.raidHeader:SetText("Blessings I give in this raid:  "
        .. ns.Colours.Text("muted", inRaid == true and "(until you leave it)"
            or inRaid == nil and "(can't tell if you're in a raid)" or "(join a raid to choose)"))
    return who.raidBlessings[1]
end

------------------------------------------------------------------------
-- Making and filling the tab
------------------------------------------------------------------------

-- The most rows any class needs: its buffs, and those with a rule.
local function MostRows()
    local most, mostWho = 0, 0
    for _, list in pairs(ns.BuffData.CLASSES) do
        local who = 0
        for _, buff in ipairs(list) do
            if HasWho(buff) then who = who + 1 end
        end
        most, mostWho = math.max(most, #list), math.max(mostWho, who)
    end
    return most, mostWho
end

local function Icon(parent)
    local icon = parent:CreateTexture(nil, "ARTWORK")
    icon:SetSize(18, 18)
    return ns.Options.Noted(icon, parent)
end

local function Check(field, text, tooltip, after)
    local cb = UI().Checkbox(area, text, function(on)
        BuffBack()[field] = on
        if after then after() end
        ns.BuffButton.Refresh()
    end)
    if tooltip then UI().Tooltip(cb, tooltip) end
    return cb
end

-- Makes the tab's rows in content, below the tabs (tabsBottom).
function BuffsTab.Create(content, tabsBottom)
    local ui = UI()
    w = ns.Options.widgets
    -- The panel's own scrolling content: the rows are its children, noted
    -- (Options.Collect) so the tab shows them.
    area = content

    w.buffsHeader = ui.Label(area, "Buffs", "GameFontNormal")
    w.buffsHeader:SetPoint("TOPLEFT", tabsBottom, "BOTTOMLEFT", 0, -16)
    w.buffsHelp = ui.Label(area, BuffsTab.INTRO, "GameFontHighlightSmall")
    w.buffsHelp:SetPoint("TOPLEFT", w.buffsHeader, "BOTTOMLEFT", 0, -4)
    w.buffsHelp:SetPoint("RIGHT", area, "RIGHT", -24, 0)
    w.buffsHelp:SetWordWrap(true)

    -- The buff order, one row per buff of your class (the most any class has).
    w.buffOrderHeader = ui.Label(area, "", "GameFontNormalSmall")
    w.buffOrderHeader:SetPoint("TOPLEFT", w.buffsHelp, "BOTTOMLEFT", 0, -12)
    local most, mostWho = MostRows()
    w.buffRows = {}
    local above = w.buffOrderHeader
    for i = 1, most do
        local row = {}
        row.icon = Icon(area)
        row.icon:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -8)
        row.name = ui.Label(area, "", "GameFontHighlightSmall")
        row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.name:SetWidth(220)
        row.up = ui.Button(area, "Up", 44, function() if row.key then ns.Options.MoveBuff(row.key, -1) end end)
        row.up:SetPoint("LEFT", row.name, "RIGHT", 6, 0)
        ui.Tooltip(row.up, "Offer this buff before the one above it.")
        row.down = ui.Button(area, "Down", 54, function() if row.key then ns.Options.MoveBuff(row.key, 1) end end)
        row.down:SetPoint("LEFT", row.up, "RIGHT", 4, 0)
        ui.Tooltip(row.down, "Offer this buff after the one below it.")
        row.never = ui.Checkbox(area, "Never offer", function(on)
            if row.key then ns.Options.SetNeverOffer(row.key, on) end
        end)
        row.never:SetPoint("LEFT", row.down, "RIGHT", 10, 0)
        ui.Tooltip(row.never, "Never offered, anywhere: not to strangers, not in buff mode. "
            .. "A player who asks for it in chat still gets it.")
        w.buffRows[i] = row
        above = row.icon
    end

    w.selfBuffs = Check("selfBuffs", "Offer my self-buffs in buff mode, after everyone else",
        ns.Options.SELF_BUFFS_TOOLTIP)
    w.breathNearWater = Check("breathNearWater", "Water breathing: only near water", ns.Options.BREATH_TOOLTIP)
    w.breathNearWater:SetPoint("TOPLEFT", w.selfBuffs, "BOTTOMLEFT", 0, -2)
    w.groupVersions = Check("groupVersions", "Use group versions (Arcane Brilliance, the Prayers, Gift of the Wild)",
        ns.Options.GROUP_VERSIONS_TOOLTIP)
    w.fastCastInForm = Check("fastCastInForm", "Fast-cast buffs in form", BuffsTab.FAST_CAST_TOOLTIP)
    w.fastCastInForm:SetPoint("TOPLEFT", w.breathNearWater, "BOTTOMLEFT", 0, -2)
    w.resurrect = Check("resurrect", BuffsTab.RESURRECT_LABEL, BuffsTab.ResurrectTooltip())
    w.resurrect:SetPoint("TOPLEFT", w.fastCastInForm, "BOTTOMLEFT", 0, -2)
    w.groupVersions:SetPoint("TOPLEFT", w.resurrect, "BOTTOMLEFT", 0, -2)
    local enough = ui.Stepper(area, "...when at least this many are missing the buff:", "groupEnough", "buffBack")
    enough.label:SetPoint("TOPLEFT", w.groupVersions, "BOTTOMLEFT", 4, -8)
    w.steppers.groupEnough = enough
    -- Buff mode's rows, for every place (#491).
    local buffModeLast = ns.Options.CreateBuffMode(area, enough.label)

    -- The places' sub-tabs.
    w.placeTabs = {}
    local prev
    for i, p in ipairs(ns.BuffRules.PLACES) do
        local tab = ui.Button(area, BuffsTab.PLACE_TEXT[p], 90, function() BuffsTab.SelectPlace(p) end)
        if i == 1 then
            tab:SetPoint("TOPLEFT", buffModeLast, "BOTTOMLEFT", 0, -18)
        else
            tab:SetPoint("LEFT", prev, "RIGHT", 6, 0)
        end
        w.placeTabs[p] = tab
        prev = tab
    end
    w.placeHelp = ui.Label(area, "", "GameFontHighlightSmall")
    w.placeHelp:SetPoint("TOPLEFT", w.placeTabs[ns.BuffRules.PLACES[1]], "BOTTOMLEFT", 0, -8)
    w.placeHelp:SetPoint("RIGHT", area, "RIGHT", -24, 0)
    w.placeHelp:SetWordWrap(true)

    -- The choice, before it's made.
    w.choice = {}
    w.choice.text = ui.Label(area, ns.Colours.Text("warn", BuffsTab.CHOICE_TEXT), "GameFontHighlightSmall")
    w.choice.text:SetPoint("RIGHT", area, "RIGHT", -24, 0)
    w.choice.text:SetWordWrap(true)
    w.choice.keep = ui.Button(area, "Keep my settings", 160, function() BuffsTab.Choose("kept") end)
    w.choice.keep:SetPoint("TOPLEFT", w.choice.text, "BOTTOMLEFT", 0, -6)
    w.choice.keepNote = ui.Label(area, BuffsTab.KEEP_NOTE, "GameFontHighlightSmall")
    -- Each note sits under its button, pinned on both sides so it wraps
    -- inside the content (#567); what hangs below follows its height.
    w.choice.keepNote:SetPoint("TOPLEFT", w.choice.keep, "BOTTOMLEFT", 0, -2)
    w.choice.keepNote:SetPoint("RIGHT", area, "RIGHT", -24, 0)
    w.choice.keepNote:SetWordWrap(true)
    w.choice.new = ui.Button(area, "Use the new defaults", 160, function() BuffsTab.Choose("new") end)
    w.choice.new:SetPoint("TOPLEFT", w.choice.keepNote, "BOTTOMLEFT", 0, -6)
    w.choice.newNote = ui.Label(area, BuffsTab.NEW_NOTE, "GameFontHighlightSmall")
    w.choice.newNote:SetPoint("TOPLEFT", w.choice.new, "BOTTOMLEFT", 0, -2)
    w.choice.newNote:SetPoint("RIGHT", area, "RIGHT", -24, 0)
    w.choice.newNote:SetWordWrap(true)

    -- A row per buff with a rule (anchored in Fill).
    w.whoRows = {}
    for i = 1, mostWho do
        local row = {}
        row.icon = Icon(area)
        row.name = ui.Label(area, "", "GameFontHighlightSmall")
        row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.name:SetWidth(BuffsTab.WHO_NAME_WIDTH)
        row.who = ui.Button(area, "", BuffsTab.WHO_WIDTH, function()
            if row.key then BuffsTab.ToggleList(row.key) end
        end)
        row.who:SetPoint("LEFT", row.name, "RIGHT", 6, 0)
        row.names = ui.Button(area, "", 90, function() if row.key then BuffsTab.ToggleNames(row.key) end end)
        row.names:SetPoint("LEFT", row.who, "RIGHT", 6, 0)
        w.whoRows[i] = row
    end
    -- The who-gets column's heading, over the first row's button (anchored in Fill).
    w.whoHeader = ui.Label(area, "Who gets it:", "GameFontNormalSmall")
    CreateList()

    -- The Always and Never boxes, under their row (anchored in Fill).
    local who = { raidBlessings = {} }
    w.who = who
    local function NamesBox(list, labelText)
        local label = ui.Label(area, labelText, "GameFontHighlightSmall")
        label:SetWidth(60)
        local box = ui.TextBox(area, 380, ns.BuffRules.MAX_LIST_LETTERS)
        box:SetPoint("LEFT", label, "RIGHT", 6, 0)
        box:SetScript("OnEditFocusGained", function(self) self.buffKey, self.place = namesKey, place end)
        box:SetScript("OnEditFocusLost", function(self)
            local key, forPlace = self.buffKey, self.place
            self.buffKey, self.place = nil, nil
            BuffsTab.SetNames(key, forPlace, list, self:GetText())
        end)
        return label, box
    end
    who.alwaysLabel, who.always = NamesBox("always", "Always:")
    who.neverLabel, who.never = NamesBox("never", "Never:")
    who.neverLabel:SetPoint("TOPLEFT", who.alwaysLabel, "BOTTOMLEFT", 0, -12)
    -- Under the boxes, back in the icons' column: what follows them anchors here.
    who.below = area:CreateTexture(nil, "ARTWORK")
    who.below:SetSize(1, 1)
    who.below:Hide()

    -- Each place's own options.
    w.openFavours = ui.Button(area, "Open the Favours tab", 170, function()
        ns.Options.SelectType(ns.Options.FAVOURS_TAB)
    end)
    w.soloOwnBuffs = Check("soloOwnBuffs", "Offer my own buffs when I'm not in a group",
        ns.Options.SOLO_OWN_BUFFS_TOOLTIP)
    w.raidSplit = Check("raidSplit", "Share out Blessings with other paladins in raids",
        ns.Options.RAID_SPLIT_TOOLTIP)
    who.raidHeader = ui.Label(area, "", "GameFontNormalSmall")
    local mostBlessings = 0
    for _, list in pairs(ns.BuffData.CLASSES) do
        local n = 0
        for _, buff in ipairs(list) do if buff.family == "blessing" then n = n + 1 end end
        mostBlessings = math.max(mostBlessings, n)
    end
    for i = 1, mostBlessings do
        local cb = ui.Checkbox(area, "", function() BuffsTab.SetRaidBlessing() end)
        if i == 1 then
            cb:SetPoint("TOPLEFT", who.raidHeader, "BOTTOMLEFT", -4, -2)
        else
            cb:SetPoint("LEFT", who.raidBlessings[i - 1].label, "RIGHT", 12, 0)
        end
        who.raidBlessings[i] = cb
    end
    w.bgPrepBuff = Check("bgPrepBuff", "Buff in a battleground's preparation phase", nil,
        function() ns.Battleground.Update() end)
end

-- Whether frame is one of the tab's rows, or in one (a checkbox's label).
function BuffsTab.Owns(frame)
    for _, row in ipairs(ns.Options.BuffsRows()) do
        local f = frame
        while f do
            if f == row then return true end
            f = f.GetParent and f:GetParent() or nil
        end
    end
    return false
end

-- Another tab is shown: the list closes.
function BuffsTab.Close()
    if w and w.whoList then CloseList() end
end
function BuffsTab.Place() return place end

-- Show place's sub-tab.
function BuffsTab.SelectPlace(p)
    if not ns.BuffRules.PLACE_FIELD[p] then return end
    UI().ClearEditFocus()
    place, namesKey = p, nil
    CloseList()
    ns.Options.Refresh()
end

-- Make the choice (#408) from the tab's buttons.
function BuffsTab.Choose(choice)
    UI().ClearEditFocus()
    CloseList()
    local ok, why = ns.BuffRules.Choose(choice)
    if not ok then ns.Print("buff rules not changed: " .. why .. ".") end
    ns.Options.Refresh()
end

local function FillOrder(buffs)
    w.buffOrderHeader:SetText(#buffs == 0 and "Your class has no buffs to offer."
        or "Your buffs, in the order they're offered (every place):")
    for i, row in ipairs(w.buffRows) do
        local buff = buffs[i]
        for _, part in ipairs({ row.icon, row.name, row.up, row.down, row.never }) do part:SetShown(buff ~= nil) end
        row.key = buff and buff.key
        if buff then
            row.icon:SetTexture(ns.BuffData.Icon(buff))
            row.name:SetText(i .. ". " .. NameText(buff))
            row.up:SetEnabled(i > 1)
            row.down:SetEnabled(i < #buffs)
            row.never:SetChecked(ns.BuffData.NeverOffered(buff))
        end
    end
    -- Moved only when the row above it changes (the class read differently):
    -- a needless move would lay every row below it out again on each fill.
    local last = buffs[1] and w.buffRows[#buffs].icon or w.buffOrderHeader
    -- No anchor yet on the first fill: the game may refuse GetPoint past the
    -- last anchor, so it's asked only when there is one (#491's review).
    local above = w.selfBuffs:GetNumPoints() > 0 and select(2, w.selfBuffs:GetPoint(1)) or nil
    if above ~= last then
        w.selfBuffs:ClearAllPoints()
        w.selfBuffs:SetPoint("TOPLEFT", last, "BOTTOMLEFT", -4, -10)
    end
    local b = ns.db.buffBack
    w.selfBuffs:SetChecked(b.selfBuffs == true)
    w.breathNearWater:SetChecked(b.breathNearWater == true)
    w.fastCastInForm:SetChecked(b.fastCastInForm == true)
    w.resurrect:SetChecked(b.resurrect == true)
    w.groupVersions:SetChecked(b.groupVersions == true)
    UI().FillBox(w.steppers.groupEnough.box, tostring(b.groupEnough))
    ns.Options.FillBuffMode()
end

-- The names boxes' labels sit this far in from their row's icon.
local NAMES_INDENT = 24

-- The rows of the place shown; returns what the place's options anchor to.
-- Under open names boxes, that's who.below: back in the icons' column, so
-- the rows and options after them stay in it (#408's testing review).
local function FillRows(buffs, pending, last)
    local who, named, listRow = w.who, ns.BuffRules.NAMED_PLACES[place], nil
    local rules = {}
    for _, buff in ipairs(buffs) do
        if HasWho(buff) then rules[#rules + 1] = buff end
    end
    if namesKey and (pending or not named) then namesKey = nil end
    local namesShown = false
    for i, row in ipairs(w.whoRows) do
        local buff = rules[i]
        for _, part in ipairs({ row.icon, row.name, row.who }) do part:SetShown(buff ~= nil) end
        row.names:SetShown(buff ~= nil and named == true)
        row.key = buff and buff.key
        if buff then
            row.icon:ClearAllPoints()
            -- The first row leaves room above it for the column's heading.
            row.icon:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, i == 1 and -26 or -8)
            row.icon:SetTexture(ns.BuffData.Icon(buff))
            row.name:SetText(NameText(buff))
            local short, full
            if pending then
                short = PendingSummary(buff)
                full = short
            else
                short, full = BuffsTab.Summary(ns.BuffRules.PlaceEntry(buff, place))
            end
            row.who:SetText(short)
            UI().Tooltip(row.who, pending and "Choose how to start, above, to change who gets it."
                or ("Who gets " .. (ns.BuffData.SpellName(buff) or buff.key) .. " here: " .. full
                .. ". Click to change it."))
            row.who:SetEnabled(not pending)
            row.names:SetEnabled(not pending)
            if named then
                -- While pending, the names in force: 1.3.3's, which Keep carries over.
                row.names:SetText("Names (" .. ns.BuffRules.NamesCount(buff.key, not pending and place or nil) .. ")")
                UI().Tooltip(row.names, pending and BuffsTab.PENDING_NAMES
                    or "Players named here: Always get it, whatever the rule; Never don't.")
            end
            if buff.key == listKey then listRow = row end
            last = row.icon
            if buff.key == namesKey and named then
                namesShown = true
                who.alwaysLabel:ClearAllPoints()
                who.alwaysLabel:SetPoint("TOPLEFT", row.icon, "BOTTOMLEFT", NAMES_INDENT, -10)
                UI().FillBox(who.always, ns.BuffRules.NamesText(buff.key, "always", place))
                UI().FillBox(who.never, ns.BuffRules.NamesText(buff.key, "never", place))
                who.below:ClearAllPoints()
                who.below:SetPoint("TOPLEFT", who.neverLabel, "BOTTOMLEFT", -NAMES_INDENT, 1)
                last = who.below
            end
        end
    end
    for _, part in ipairs({ who.alwaysLabel, who.always, who.neverLabel, who.never, who.below }) do
        part:SetShown(namesShown)
    end
    w.whoHeader:SetShown(#rules > 0)
    if #rules > 0 then
        w.whoHeader:ClearAllPoints()
        w.whoHeader:SetPoint("BOTTOMLEFT", w.whoRows[1].who, "TOPLEFT", 0, 3)
    end
    if not namesShown then namesKey = nil end
    if pending or not listRow then CloseList() else FillList(listRow) end
    return last, #rules
end

-- A place's own options, after its rows.
local function FillOptions(last)
    local b = ns.db.buffBack
    local function Below(frame, shown, x, y)
        frame:SetShown(shown)
        if not shown then return end
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", last, "BOTTOMLEFT", x or 0, y or -10)
        last = frame
    end
    Below(w.openFavours, place == "strangers", 0, -12)
    Below(w.soloOwnBuffs, place == "party", -4)
    if place == "party" then w.soloOwnBuffs:SetChecked(b.soloOwnBuffs == true) end
    Below(w.raidSplit, place == "raid", -4)
    if place == "raid" then w.raidSplit:SetChecked(ns.RaidSplit.Enabled()) end
    last = FillRaidBlessings(place == "raid", last)
    Below(w.bgPrepBuff, place == "pvp", -4)
    if place == "pvp" then w.bgPrepBuff:SetChecked(b.bgPrepBuff == true) end
    return last
end

function BuffsTab.Fill()
    if not area then return end
    local buffs = OrderedClassBuffs()
    FillOrder(buffs)
    local pending = ns.BuffRules.Pending()
    for p, tab in pairs(w.placeTabs) do tab:SetEnabled(p ~= place) end
    w.placeHelp:SetText(BuffsTab.PLACE_HELP[place])
    local last = w.placeHelp
    for _, part in pairs(w.choice) do part:SetShown(pending) end
    if pending then
        w.choice.text:ClearAllPoints()
        w.choice.text:SetPoint("TOPLEFT", w.placeHelp, "BOTTOMLEFT", 0, -10)
        -- ClearAllPoints took its right edge too: put it back, or it never wraps (#567).
        w.choice.text:SetPoint("RIGHT", area, "RIGHT", -24, 0)
        last = w.choice.newNote
    end
    local rules
    last, rules = FillRows(buffs, pending, last)
    if rules == 0 and #buffs > 0 then
        w.placeHelp:SetText(BuffsTab.PLACE_HELP[place] .. "  "
            .. ns.Colours.Text("muted", "(your class has no buffs for others)"))
    end
    FillOptions(last)
end
