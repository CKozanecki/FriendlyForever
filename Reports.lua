-- Problem reports (#642): when something in the addon goes wrong, a report
-- is saved for you to copy into the GitHub bug form. Two things count:
--   a Lua error of the addon's own (Diag.OnError);
--   a prediction that turned out wrong: a weapon buff that took its pair off
--   the hand (WeaponBuffs.lua, #620), or a resurrection or buff the button
--   offered and the game refused for a reason the addon checks itself.
-- Nothing is sent to anyone: an addon can't reach the internet, and no
-- message goes to another player. Reports stay in the saved settings
-- (ns.db.reports), for you or a tool outside the game to read. Their saved
-- form is docs/problem-reports.md; a change to it raises FORM.
--
-- The bug form is public, so a report never holds a character, guild or
-- realm name, chat text or a secret value. It isn't cleaned of them: it is
-- built only from things that can't be one. Every text in it is one of the
-- lists below or a key of the addon's own tables, and everything else is a
-- plain number. An error's own text is never kept, only which of the known
-- errors it is (SafeError) and the file and line of ours it came from.
-- What is read back from the saved file goes through the same checks.
--
-- Saving a report never raises an error and never makes another report
-- (Guarded): what goes wrong here is only counted.
local _, ns = ...
local Util = ns.Util

local Reports = {}
ns.Reports = Reports

-- The saved form's version.
Reports.FORM = 1
-- The most reports kept. The first ones stay: what goes wrong first is
-- usually the cause of what follows.
Reports.MAX = 20
Reports.MAX_COUNT = 9999
-- How many of our own lines that led to an error are kept.
Reports.MAX_STACK = 5
-- At most one chat line in this long.
Reports.NOTICE_GAP = 60
Reports.FORM_URL = "https://github.com/CKozanecki/FriendlyForever/issues/new?template=bug_report.yml"
-- Only this much of an error's text or its stack is looked at.
local MAX_READ = 4000

-- The addon's own files: the only ones a report names. As the TOC lists them
-- (spec/reports_spec.lua checks).
local FILES = {}
for name in ([[Colours Util Defaults FlavourText Config Diagnostics Reports Messages Flavour Cooldowns Cities Ignore
    Ledger BuffTable BuffData Water BuffRules Offers PassersBy Requests Serialize Profiles Nameplates RateLimit
    ChatQueue Comm Exchange Receipts GuildHellos Versioned GuildLead Updates Parser Announcer Greeter LevelUps
    BuffTracker Window BuffButton BuffList BuffMode GroupBuffs GroupCasts SelfBuffs WeaponBuffs FoodBuffs
    Resurrect ResurrectButton BuffModeAuto Battleground OptionsIndex Options GuildPanel BuffsTab Walkthrough
    Minimap Core]]):gmatch("%a+") do
    FILES[name .. ".lua"] = true
end
Reports.FILES = FILES

------------------------------------------------------------------------
-- An error's text, made safe
------------------------------------------------------------------------

-- Lua's words for a value's kind. "secret" is the game's, for a value an
-- addon may not read.
local KINDS = { ["nil"] = true, boolean = true, number = true, string = true, table = true, ["function"] = true,
    userdata = true, thread = true, secret = true }

-- The errors a report can name, by words found in the error's text. ofKind:
-- it says what kind of value it was.
local ERRORS = {
    { "attempt to index", ofKind = true },
    { "attempt to call", ofKind = true },
    { "attempt to concatenate", ofKind = true },
    { "attempt to perform arithmetic on", ofKind = true },
    { "attempt to perform boolean test on", ofKind = true },
    { "attempt to perform indexed assignment on", ofKind = true },
    { "attempt to get length of", ofKind = true },
    { "table index is nil" },
    { "table index is NaN" },
    { "table index is secret" },
    { "stack overflow" },
    { "not enough memory" },
    { "string length overflow" },
    { "script ran too long" },
    { "invalid order function for sorting" },
    { "malformed pattern" },
    { "invalid capture index" },
    { "invalid key to 'next'" },
}
-- Lua's own functions, the only ones a "bad argument" names.
local FUNCTIONS = {}
for name in ([[format sub gsub find match gmatch rep byte char len lower upper concat insert remove sort ipairs pairs
    next unpack select tonumber tostring setmetatable getmetatable rawget rawset floor ceil max min random abs
    date time strsplit strtrim wipe]]):gmatch("%a+") do
    FUNCTIONS[name] = true
end

Reports.SECRET_ERROR = "an error whose text the game keeps secret"
Reports.OTHER_ERROR = "another kind of error"

-- "nil" from "a nil value", "a secret number value" and the like, or nil.
local function KindIn(text)
    for word in text:gmatch("%f[%a]an? (%a+)") do
        if KINDS[word] then return word end
    end
end

-- Which known error a text is, in words of our own: nothing in it comes from
-- the text but words of KINDS and FUNCTIONS and one digit. A result reads
-- back as itself, so the saved file is checked with it too.
function Reports.SafeError(text)
    if Util.IsSecret(text) then return Reports.SECRET_ERROR end
    if type(text) ~= "string" then return Reports.OTHER_ERROR end
    if text == Reports.SECRET_ERROR then return text end
    text = text:sub(1, MAX_READ)
    local argument, name = text:match("bad argument #(%d)%f[%D] to '?([%a_]+)")
    if argument then
        local safe = "bad argument #" .. argument .. " to " .. (FUNCTIONS[name] and "'" .. name .. "'" or "a function")
        local wanted, got = text:match("%((%a+) expected, got (%a+)")
        if KINDS[wanted] and (KINDS[got] or got == "no") then
            safe = safe .. " (" .. wanted .. " expected, got " .. (got == "no" and "no value" or got) .. ")"
        end
        return safe
    end
    -- Names in quotes ("field 'x'") could hold anything.
    local plain = text:gsub("'[^']*'", "")
    if plain:find("attempt to compare", 1, true) then
        local a, b = plain:match("attempt to compare (%a+) with (%a+)")
        if KINDS[a] and KINDS[b] then return "attempt to compare " .. a .. " with " .. b end
        local two = plain:match("attempt to compare two (%a+) values")
        if KINDS[two] then return "attempt to compare two " .. two .. " values" end
        local kind = KindIn(plain)
        return "attempt to compare " .. (kind and "a " .. kind .. " value" or "values")
    end
    for _, known in ipairs(ERRORS) do
        if text:find(known[1], 1, true) then
            local kind = known.ofKind and KindIn(plain)
            return known[1] .. (known.ofKind and (kind and " a " .. kind .. " value" or " a value") or "")
        end
    end
    return Reports.OTHER_ERROR
end

-- "Offers.lua:12" when file is one of ours and line a plain line number.
local function Place(file, line)
    line = tonumber(line)
    if not FILES[file] or not line or line < 1 or line > 99999 or line ~= math.floor(line) then return nil end
    return string.format("%s:%d", file, line)
end

-- Whether a path's last folder is ours: another addon's may end in "Forever"
-- too. Lua may cut a long path at the front ("...yForever"): an ending counts
-- only while it shows more than that word.
local FOLDER, SHARED_ENDING = "FriendlyForever", "Forever"
local function OurFolder(folder)
    if folder == FOLDER then return true end
    local ending = folder:match("^%.%.%.(%a+)$")
    return ending ~= nil and #ending > #SHARED_ENDING and FOLDER:sub(-#ending) == ending
end

-- Where a line of an error or a stack says it happened, when that is a file
-- of ours: "Interface/AddOns/FriendlyForever/Offers.lua:12: ...".
local function PlaceIn(text)
    if Util.IsSecret(text) or type(text) ~= "string" then return nil end
    local path, file, line = text:sub(1, MAX_READ):match("^([^\n:]-)[/\\](%a+%.lua)\"?%]?:(%d+):")
    if not path or not OurFolder(path:match("[^/\\\"@]*$")) then return nil end
    return Place(file, line)
end

-- Our own lines in the calls that led here, the nearest first, without the
-- error handling itself (Checked keeps the first MAX_STACK).
local function StackPlaces()
    local stack = type(debugstack) == "function" and debugstack(2) or nil
    local places = {}
    if Util.IsSecret(stack) or type(stack) ~= "string" then return places end
    for line in stack:sub(1, MAX_READ):gmatch("[^\n]+") do
        local place = PlaceIn(line)
        if place and not place:find("^Diagnostics%.lua:") and not place:find("^Reports%.lua:") then
            places[#places + 1] = place
        end
    end
    return places
end

------------------------------------------------------------------------
-- What the game refused
------------------------------------------------------------------------

-- The refusals that answer a check of the addon's own, so it should have
-- known: the client's name for its text, the text in English for a client
-- without it, and how a report says it. Not here: what changes between the
-- check and the press or can't be known (out of range or sight, moving, mana
-- the game keeps secret, silenced, the global cooldown, or someone else's
-- resurrection waiting to be accepted: the client can't see one, #600).
local REFUSALS = {
    { key = "alive", global = "SPELL_FAILED_TARGET_NOT_DEAD", text = "Target is alive",
        says = "the target is alive" },
    { key = "dead", global = "SPELL_FAILED_TARGETS_DEAD", text = "Your target is dead",
        says = "the target is dead" },
    { key = "lowLevel", global = "SPELL_FAILED_LOWLEVEL", text = "Target is too low level",
        says = "the target's level is too low for the rank" },
    { key = "stronger", global = "SPELL_FAILED_AURA_BOUNCED", text = "A more powerful spell is already active",
        says = "the target has a stronger buff" },
    { key = "notKnown", global = "SPELL_FAILED_NOT_KNOWN", text = "Spell not learned",
        says = "you haven't learned the spell" },
    { key = "mounted", global = "SPELL_FAILED_NOT_MOUNTED", text = "You are mounted", says = "you're mounted" },
    { key = "youDead", global = "SPELL_FAILED_CASTER_DEAD", text = "You are dead", says = "you're dead" },
}
local REFUSAL = {}
for _, refusal in ipairs(REFUSALS) do REFUSAL[refusal.key] = refusal end

local function Bare(text)
    return (Util.StripChat(text):lower():gsub("[%s%.!]+$", ""))
end

-- Which of those a refusal's text is, or nil.
local function RefusalOf(text)
    if Util.IsSecret(text) or type(text) ~= "string" then return nil end
    text = Bare(text)
    for _, refusal in ipairs(REFUSALS) do
        local own = Util.Readable(_G[refusal.global])
        if text == Bare(type(own) == "string" and own or refusal.text) then return refusal.key end
    end
end

------------------------------------------------------------------------
-- A report
------------------------------------------------------------------------

-- "1.9.1", or nil for anything but plain numbers.
local function VersionText(value)
    if Util.IsSecret(value) or type(value) ~= "string" or #value > 20 then return nil end
    return value:match("^%d+%.%d+%.%d+$")
end

local function Whole(value, min, max)
    if Util.IsSecret(value) or type(value) ~= "number" or value ~= value then return nil end
    if value < min or value > max or value ~= math.floor(value) then return nil end
    return value
end

local function Class(value)
    if Util.IsSecret(value) or type(value) ~= "string" then return nil end
    for _, class in ipairs(ns.BuffRules.CLASSES) do
        if value == class then return class end
    end
end

-- A key of WeaponBuffs.KINDS whose layer is the one asked for, or nil.
local function WeaponKind(key, imbue)
    local kind = type(key) == "string" and ns.WeaponBuffs.KINDS[key]
    return kind and (kind.imbue == true) == imbue and key or nil
end

-- The switches a report says were on: the addon, each page's own, and every
-- yes-or-no setting of the buff buttons. { name, type, field }.
local switches
local function Switches()
    if switches then return switches end
    switches = { { name = "enabled", field = "enabled" } }
    for _, msgType in ipairs(ns.Config.TYPES) do
        local fields = {}
        for field, default in pairs(ns.Config.DEFAULTS[msgType]) do
            if type(default) == "boolean" and (field == "enabled" or msgType == "buffBack") then
                fields[#fields + 1] = field
            end
        end
        table.sort(fields)
        for _, field in ipairs(fields) do
            switches[#switches + 1] = { name = msgType .. "." .. field, type = msgType, field = field }
        end
    end
    return switches
end

local function SwitchedOn()
    local on = {}
    for _, switch in ipairs(Switches()) do
        local section = ns.db
        if switch.type then section = ns.db[switch.type] end
        if type(section) == "table" and section[switch.field] == true then on[#on + 1] = switch.name end
    end
    return on
end

-- What each kind of report says was expected and what happened, from its
-- checked fields, or nil when they don't make one. hands: [slot] = words.
local HANDS = { [16] = "main hand", [17] = "off hand" }
local ACTIONS = { resurrect = "resurrection", buff = "buff" }
local DESCRIBE = {
    error = function(r)
        return "No error.", "Lua error: " .. r.error .. (r.place and " at " .. r.place or "") .. "."
    end,
    weapon = function(r)
        if not (r.imbue and r.stone and r.hand and (r.lost == "imbue" or r.lost == "stone")) then return nil end
        local imbue, stone = ns.WeaponBuffs.KINDS[r.imbue].label, ns.WeaponBuffs.KINDS[r.stone].label
        local lost, came = stone, imbue
        if r.lost == "imbue" then lost, came = imbue, stone end
        local hand = HANDS[r.hand]
        return imbue .. " and " .. stone .. " both stay on the " .. hand .. ".",
            lost .. " left the " .. hand .. " as " .. came .. " went on."
    end,
    refused = function(r)
        if not (r.action and r.reason) then return nil end
        local what = ACTIONS[r.action] .. (r.buff and " (" .. r.buff .. ")" or "")
        return "The game casts the " .. what .. ": the addon's own checks said it could.",
            "The game refused it: " .. REFUSAL[r.reason].says .. "."
    end,
}

-- A copy of a report with only known fields, each checked, or nil when it
-- isn't one. Both a new report and one read from the saved file go through it.
local function Checked(r)
    if Util.IsSecret(r) or type(r) ~= "table" or not DESCRIBE[r.kind] then return nil end
    local out = { kind = r.kind }
    if r.kind == "error" then
        out.error = Reports.SafeError(r.error)
        if type(r.place) == "string" then out.place = Place(r.place:match("^(%a+%.lua):(%d+)$")) end
        if type(r.stack) == "table" then
            local stack = {}
            for i = 1, Reports.MAX_STACK do
                local at = r.stack[i]
                local place = type(at) == "string" and Place(at:match("^(%a+%.lua):(%d+)$"))
                if not place then break end
                stack[i] = place
            end
            if stack[1] then out.stack = stack end
        end
    elseif r.kind == "weapon" then
        out.imbue, out.stone = WeaponKind(r.imbue, true), WeaponKind(r.stone, false)
        out.hand = HANDS[r.hand] and r.hand
        out.lost = (r.lost == "imbue" or r.lost == "stone") and r.lost or nil
    else
        out.action = ACTIONS[r.action] and r.action
        out.reason = REFUSAL[r.reason] and r.reason
        if type(r.buff) == "string" and ns.BuffData.ByKey(r.buff) then out.buff = r.buff end
    end
    out.expected, out.happened = DESCRIBE[r.kind](out)
    if not out.expected then return nil end
    out.count = Whole(r.count, 1, Reports.MAX_COUNT) or 1
    out.first, out.last = Whole(r.first, 1, 1e11), Whole(r.last, 1, 1e11)
    out.addon, out.game, out.build = VersionText(r.addon), VersionText(r.game), Whole(r.build, 1, 1e8)
    out.class, out.level = Class(r.class), Whole(r.level, 1, ns.BuffData.MAX_LEVEL)
    out.on = {}
    if type(r.on) == "table" then
        local on = {}
        for i = 1, #Switches() do
            local name = r.on[i]
            if type(name) ~= "string" then break end
            on[name] = true
        end
        for _, switch in ipairs(Switches()) do
            if on[switch.name] then out.on[#out.on + 1] = switch.name end
        end
    end
    return out
end

-- What makes two reports the same problem: what happened, where.
local function SameProblem(a, b)
    return a.kind == b.kind and a.happened == b.happened and a.expected == b.expected
        and (a.stack and a.stack[1]) == (b.stack and b.stack[1])
end

-- ns.db.reports, checked: { form, addon (the version that saved them), list }.
-- Reports of another version of the addon go: an update may have fixed them,
-- and their line numbers mean nothing now.
local function CheckedStore(saved)
    local store = { form = Reports.FORM, addon = VersionText(ns.VERSION), list = {} }
    if Util.IsSecret(saved) or type(saved) ~= "table" or type(saved.list) ~= "table" then return store end
    if saved.form ~= Reports.FORM or saved.addon ~= store.addon then return store end
    for i = 1, Reports.MAX do
        local entry = saved.list[i]
        if entry == nil then break end
        local report = Checked(entry)
        if report then store.list[#store.list + 1] = report end
    end
    return store
end

-- For Config.ValidateSettings.
function Reports.Validate(db)
    db.reports = CheckedStore(db.reports)
end

------------------------------------------------------------------------
-- Saving
------------------------------------------------------------------------

-- The setting, a damaged one read as its default.
function Reports.On()
    local value = ns.db.problemReports
    if type(value) == "boolean" then return value end
    return ns.Config.DEFAULTS.problemReports
end

local noticeAt -- GetTime() of the last chat line

-- The link in that line: the game's kind for addons, which tells
-- EventRegistry when it's clicked (docs/forever-facts.md, #642).
local LINK = "addon:FriendlyForever:problems"

-- One line in your own chat window.
local function Notice()
    local now = GetTime()
    if noticeAt and now >= noticeAt and now - noticeAt < Reports.NOTICE_GAP then return end
    noticeAt = now
    ns.Print("something went wrong, and a report of it is ready: |H" .. LINK .. "|h"
        .. ns.Colours.Text("good", "[show it]") .. "|h, or type /friendly problems. Nothing was sent to anyone.")
end

-- Fill in what every report says, and save it: a new problem as a new
-- report, one already there as one more of it.
local function Save(report)
    report.addon = ns.VERSION
    local game, build = Util.ReadGameValues(GetBuildInfo)
    report.game, report.build = game, tonumber(build)
    local _, class = Util.ReadGameValues(UnitClass, "player")
    report.class, report.level = class, Util.ReadGameValues(UnitLevel, "player")
    report.on = SwitchedOn()
    local now = ns.GuildLead.Now()
    report.first, report.last, report.count = now, now, 1
    report = Checked(report)
    if not report then return end
    -- Damaged since it was read (another addon, a bad /run): start again.
    local store = ns.db.reports
    if type(store) ~= "table" or type(store.list) ~= "table" or store.form ~= Reports.FORM
        or store.addon ~= VersionText(ns.VERSION) then
        store = CheckedStore(store)
        ns.db.reports = store
    end
    for i = 1, Reports.MAX do
        local old = store.list[i]
        if old == nil then
            store.list[i] = report
            return Notice()
        end
        if type(old) == "table" and SameProblem(old, report) then
            old.count = math.min((Whole(old.count, 1, Reports.MAX_COUNT) or 1) + 1, Reports.MAX_COUNT)
            old.last = report.last
            return
        end
    end
end

-- Run a save. An error in it goes nowhere, so it can't hide the one being
-- reported, and one save never starts another, so it can't loop.
local saving = false
local function Guarded(fn, ...)
    if saving or type(ns.db) ~= "table" then return end
    saving = true
    local ok = pcall(fn, ...)
    saving = false
    if not ok then ns.Diag.Count("reportErrors") end
end

-- A Lua error of ours (Diag.OnError), called while the calls that led to it
-- can still be listed.
local function SaveError(err)
    if not Reports.On() then return end
    Save({ kind = "error", error = Reports.SafeError(err), place = PlaceIn(err), stack = StackPlaces() })
end
function Reports.OnError(err) Guarded(SaveError, err) end

-- Two weapon buffs turned out not to share a hand (WeaponBuffs.lua's Judge):
-- lost and came are kinds of WeaponBuffs.KINDS.
local function SaveWeaponPair(slot, lost, came)
    if not Reports.On() then return end
    local imbue, stone = came, lost
    if lost.imbue then imbue, stone = lost, came end
    Save({ kind = "weapon", hand = slot, imbue = imbue.key, stone = stone.key,
        lost = lost.imbue and "imbue" or "stone" })
end
function Reports.OnWeaponPair(slot, lost, came) Guarded(SaveWeaponPair, slot, lost, came) end

-- The game refused what a button offered: action is one of ACTIONS, text the
-- game's, buff the buff's key. stillOffered(reason) says whether the addon's
-- own checks would offer the same again now: if not, something changed
-- between the check and the press, and nobody was wrong.
local function SaveRefusal(action, text, stillOffered, buff)
    if not Reports.On() then return end
    local reason = RefusalOf(text)
    if not reason or stillOffered(reason) ~= true then return end
    Save({ kind = "refused", action = action, reason = reason, buff = buff })
end
function Reports.OnRefusal(action, text, stillOffered, buff) Guarded(SaveRefusal, action, text, stillOffered, buff) end

------------------------------------------------------------------------
-- Showing and clearing
------------------------------------------------------------------------

-- The saved reports, checked again: nothing unchecked is ever shown.
function Reports.List()
    return CheckedStore(type(ns.db) == "table" and ns.db.reports or nil).list
end

function Reports.Count() return #Reports.List() end

function Reports.Clear()
    ns.db.reports = CheckedStore(nil)
    noticeAt = nil
end

local function Lines(number, r)
    local lines = { string.format("%d. %s", number, r.happened) }
    local function add(text) lines[#lines + 1] = "   " .. text end
    add("Expected: " .. r.expected)
    add(string.format("Seen: %d time%s", r.count, r.count == 1 and "" or "s"))
    if r.stack then add("Calls: " .. table.concat(r.stack, ", ")) end
    add(string.format("Addon %s, game %s (%s)", r.addon or "?", r.game or "?", r.build or "?"))
    add(string.format("Character: %s, level %s", r.class or "class unknown", r.level or "unknown"))
    add("Switched on: " .. (r.on[1] and table.concat(r.on, ", ") or "nothing"))
    return lines
end

-- Every report as text to paste into the bug form.
function Reports.Text()
    local lines = { ns.TITLE .. " problem reports", "Paste this into a new bug report: " .. Reports.FORM_URL,
        "It holds no character, guild or realm name and no chat text." }
    for number, report in ipairs(Reports.List()) do
        lines[#lines + 1] = ""
        for _, line in ipairs(Lines(number, report)) do lines[#lines + 1] = line end
    end
    return table.concat(lines, "\n")
end

function Reports.Show()
    if Reports.Count() == 0 then return ns.Print("no problem reports are saved.") end
    ns.Window.Show({
        title = ns.TITLE .. ": problem reports",
        hint = "Press Ctrl+C to copy, then paste it into a new bug report. The form's address is in the text.",
        text = Reports.Text(),
        acceptText = "Clear reports",
        copy = true,
        onAccept = function()
            Reports.Clear()
            ns.Window.Hide()
            ns.Print("problem reports cleared.")
        end,
    })
end

-- A click on the chat line's link. Without the game's registry, the line
-- still names the command.
function Reports.Create()
    if type(EventRegistry) ~= "table" or type(EventRegistry.RegisterCallback) ~= "function" then return end
    pcall(EventRegistry.RegisterCallback, EventRegistry, "SetItemRef", function(_, link)
        if Util.IsSecret(link) or link ~= LINK then return end
        ns.Diag.Call(Reports.Show)
    end, Reports)
end

-- /friendly problems [clear]
function Reports.Command(args)
    if args:lower() ~= "clear" then return Reports.Show() end
    Reports.Clear()
    ns.Print("problem reports cleared.")
end

-- For /friendly status.
function Reports.StatusLine()
    local count, failed = Reports.Count(), ns.Diag.Counters().reportErrors or 0
    return string.format("problem reports: %s, %d saved%s%s", Reports.On() and "on" or "off", count,
        count > 0 and " (/friendly problems)" or "", failed > 0 and ", " .. failed .. " couldn't be saved" or "")
end
