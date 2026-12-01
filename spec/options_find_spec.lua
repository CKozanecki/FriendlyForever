-- Spec: #557, #555
-- The Find a setting box at the top of the main options page. It lists what
-- /friendly find does (OptionsIndex.Find), clicking a result opens its page
-- or tab, and it adds nothing to the game's Settings panel (#555).
local wow = require("spec.support.wow")
local random = require("spec.support.random")

-- What a player's typing does in the game: the box's text changes, and its
-- OnTextChanged runs.
local function Type(ns, text)
    local box = ns.Options.widgets.find.box
    box:SetText(text)
    local script = box:GetScript("OnTextChanged")
    if script then script(box, true) end
end

-- The lines the list shows now, in order.
local function Shown(ns)
    local lines = {}
    local f = ns.Options.widgets.find
    if not f.list:IsShown() then return lines end
    for _, row in ipairs(f.rows) do
        if row:IsShown() then lines[#lines + 1] = row:GetText() end
    end
    return lines
end

-- What /friendly find prints for text, without its heading.
local function CommandLines(text)
    wow.printed = {}
    _G.SlashCmdList.FRIENDLYFOREVER("find " .. text)
    local lines = {}
    for i = 2, #wow.printed do
        -- the chat colours the addon's name; the line is what follows it
        lines[#lines + 1] = (wow.printed[i]:gsub("^|c%x%x%x%x%x%x%x%x[^|]*|r ", ""))
    end
    return lines
end

local function Click(ns, i)
    local row = ns.Options.widgets.find.rows[i]
    row.scripts.OnClick(row)
end

-- A table's contents as text, keys in order, for comparing before and after.
local function Snapshot(t, seen)
    if type(t) ~= "table" then return tostring(t) end
    seen = seen or {}
    if seen[t] then return "<cycle>" end
    seen[t] = true
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. Snapshot(t[k], seen) end
    return "{" .. table.concat(parts, ",") .. "}"
end

describe("Find a setting (#557)", function()
    local ns

    before_each(function()
        ns = wow.boot()
        ns.Options.Open()
    end)

    describe("the box (white)", function()
        it("is at the top of the main page only, and starts with no results", function()
            local f = ns.Options.widgets.find
            assert.is_truthy(f)
            assert.is_false(f.list:IsShown())
            assert.are.same({}, Shown(ns))
            local general, ledger, weapon, guild = ns.Options.Pages()
            for _, page in ipairs({ ns.Options.StartPage(), general, ledger, weapon, guild }) do
                for _, frame in ipairs(wow.frames) do
                    if frame.kind == "EditBox" then assert.are_not.equal(page, frame.parent) end
                end
            end
        end)

        it("lists Snooze on the General page for snooze, as /friendly find does", function()
            Type(ns, "snooze")
            local shown = Shown(ns)
            assert.are.equal("Snooze: on the General page", shown[1])
            assert.are.same(CommandLines("snooze"), { "  " .. shown[1] })
        end)

        it("lists the first matches and a count of the rest for buff, as /friendly find does", function()
            Type(ns, "buff")
            local shown = Shown(ns)
            local found = ns.OptionsIndex.Find("buff")
            assert.is_true(#found > ns.OptionsIndex.MAX_RESULTS)
            assert.are.equal(ns.OptionsIndex.MAX_RESULTS + 1, #shown)
            local command = CommandLines("buff")
            for i = 1, ns.OptionsIndex.MAX_RESULTS do
                assert.are.equal(command[i], "  " .. shown[i])
            end
            assert.are.equal(string.format(ns.Options.FIND_MORE, #found - ns.OptionsIndex.MAX_RESULTS), shown[#shown])
            assert.are.equal(command[#command], "  " .. shown[#shown])
        end)

        it("says so when nothing matches, and clears with the Clear button and Escape", function()
            Type(ns, "zzzzzz")
            assert.are.same({ ns.Options.FIND_NONE }, Shown(ns))
            local f = ns.Options.widgets.find
            f.clear.scripts.OnClick(f.clear)
            assert.are.equal("", f.box:GetText())
            assert.are.same({}, Shown(ns))
            Type(ns, "snooze")
            f.box.scripts.OnEscapePressed(f.box)
            assert.are.same({}, Shown(ns))
        end)

        it("hides its results when the page is hidden", function()
            Type(ns, "snooze")
            _G.FriendlyForeverOptionsPanel:Hide()
            assert.are.same({}, Shown(ns))
            assert.are.equal("", ns.Options.widgets.find.box:GetText())
        end)

        it("maps every page text in the table to a place a click opens", function()
            for _, entry in ipairs(ns.OptionsIndex.SETTINGS) do
                assert.is_table(ns.OptionsIndex.TARGETS[entry.page], entry.name .. ": " .. entry.page)
            end
        end)
    end)

    describe("clicking a result (white)", function()
        it("opens the page the setting is on", function()
            local general, ledger = ns.Options.Pages()
            local cases = {
                { "snooze", general }, { "favour ledger", ledger }, { "start here", ns.Options.StartPage() },
            }
            for _, case in ipairs(cases) do
                wow.settings.opened = nil
                Type(ns, case[1])
                local first = ns.OptionsIndex.Find(case[1])[1]
                assert.is_truthy(first, case[1])
                Click(ns, 1)
                local want = case[2]
                assert.are.equal(want.category:GetID(), wow.settings.opened, case[1] .. ": " .. first.name)
            end
        end)

        it("opens the tab the setting is on, without scrolling", function()
            local scroll = ns.Options.widgets.scroll
            scroll:SetVerticalScroll(37)
            Type(ns, "campfire")
            Click(ns, 1)
            assert.are.equal("buffs", ns.Options.CurrentType())
            assert.are.equal(37, scroll:GetVerticalScroll())
            Type(ns, "login greet limit")
            Click(ns, 1)
            assert.are.equal("guildLogin", ns.Options.CurrentType())
            assert.are.equal(37, scroll:GetVerticalScroll())
        end)

        it("opens a message tab for a setting on every message tab, unless already on one", function()
            ns.Options.SelectType("buffs")
            Type(ns, "delay after event")
            Click(ns, 1)
            local info = ns.Config.TYPE_INFO[ns.Options.CurrentType()]
            assert.is_truthy(info)
            assert.is_falsy(info.favours)
            ns.Options.SelectType("levelUp")
            Type(ns, "delay after event")
            Click(ns, 1)
            assert.are.equal("levelUp", ns.Options.CurrentType())
            -- the lines are on the Favours tab too: stay there
            ns.Options.SelectType("favours")
            Type(ns, "preview random")
            Click(ns, 1)
            assert.are.equal("favours", ns.Options.CurrentType())
            ns.Options.SelectType("buffs")
            Type(ns, "preview random")
            Click(ns, 1)
            assert.is_falsy(ns.Options.CurrentType() == "buffs")
        end)

        it("closes the list and empties the box", function()
            Type(ns, "snooze")
            Click(ns, 1)
            assert.are.equal("", ns.Options.widgets.find.box:GetText())
            assert.are.same({}, Shown(ns))
        end)

        it("does nothing when the count line is clicked", function()
            Type(ns, "buff")
            local f = ns.Options.widgets.find
            local before = wow.settings.opened
            local more = f.rows[ns.OptionsIndex.MAX_RESULTS + 1]
            more.scripts.OnClick(more)
            assert.are.equal(before, wow.settings.opened)
            assert.are.same({}, wow.errors)
        end)
    end)

    describe("text typed in (black)", function()
        it("is read as plain words: pattern characters, control bytes and chat codes", function()
            for _, text in ipairs({ "%", "(", "[a-", ".*", "%s+", "\0", "\1\2\3", "\255\254", "|cffff0000red|r",
                "|Hitem:1:|h[x]|h", "|n|T", "%d%d%d", "^buff$" }) do
                Type(ns, text)
                for _, line in ipairs(Shown(ns)) do
                    assert.is_nil(line:find("|", 1, true), text)
                end
                assert.are.same({}, wow.errors)
            end
        end)

        it("is never shown back, so no code in it reaches the screen as a code", function()
            Type(ns, "|cffff0000zzz|r")
            for _, line in ipairs(Shown(ns)) do
                assert.is_nil(line:find("zzz", 1, true))
                assert.is_nil(line:find("|", 1, true))
            end
        end)

        it("over the limit says so without searching", function()
            local calls = 0
            local real = ns.OptionsIndex.SETTINGS
            ns.OptionsIndex.SETTINGS = setmetatable({}, { __index = function(_, k) calls = calls + 1 return real[k] end,
                __len = function() calls = calls + 1 return #real end })
            Type(ns, string.rep("a", ns.OptionsIndex.MAX_QUERY + 1))
            assert.are.equal(0, calls)
            ns.OptionsIndex.SETTINGS = real
            assert.are.same({ string.format(ns.Options.FIND_LONG, ns.OptionsIndex.MAX_QUERY) }, Shown(ns))
            -- at the limit it searches
            Type(ns, string.rep("a", ns.OptionsIndex.MAX_QUERY))
            assert.are.same({ ns.Options.FIND_NONE }, Shown(ns))
        end)

        it("only spaces shows nothing", function()
            Type(ns, "   ")
            assert.are.same({}, Shown(ns))
        end)

        it("the box takes a few letters past the limit, so a player sees the message", function()
            assert.is_true(ns.Options.widgets.find.box.maxLetters > ns.OptionsIndex.MAX_QUERY)
        end)
    end)

    describe("the Settings panel (white)", function()
        it("takes no Settings API beyond the canvas pages' and puts nothing in the panel", function()
            Type(ns, "snooze")
            Click(ns, 1)
            assert.are.same({}, wow.settings.taint)
            assert.are.same({}, wow.settings.forbidden)
            assert.are.same({}, wow.settings.vertical)
        end)
    end)

    describe("random typing, clearing and clicking (red)", function()
        local WORDS = { "snooze", "buff", "campfire", "login", "ignore", "ledger", "zz", "%", "(", "\0", "|cff", "a b",
            "", " ", "guild", "nameplate", "weapon", "food" }
        for _, seed in ipairs({ 557, 1, 2, 3, 4, 5, 6, 7, 8, 9 }) do
            it("never errors, changes a setting or taints the panel, seed " .. seed, function()
                random.seed(seed)
                local before = Snapshot(ns.db)
                for _ = 1, 300 do
                    local roll = random.random(6)
                    local f = ns.Options.widgets.find
                    if roll <= 2 then
                        Type(ns, WORDS[random.random(#WORDS)] .. (random.random(4) == 1 and string.rep("x", 45) or ""))
                    elseif roll == 3 then
                        f.clear.scripts.OnClick(f.clear)
                    elseif roll == 4 then
                        local row = f.rows[random.random(#f.rows)]
                        if row:IsShown() and row.enabled ~= false then row.scripts.OnClick(row) end
                    elseif roll == 5 then
                        wow.searchSettings(WORDS[random.random(#WORDS)])
                    else
                        ns.Options.Open()
                    end
                end
                assert.are.equal(before, Snapshot(ns.db))
                assert.are.same({}, wow.errors)
                assert.are.same({}, wow.settings.taint)
                assert.are.same({}, wow.settings.forbidden)
            end)
        end
    end)
end)
