-- Spec: #557, #555, #611, #619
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

        it("does nothing when the count, no-match or too-long line is clicked, and keeps the search", function()
            local f = ns.Options.widgets.find
            for _, text in ipairs({ "buff", "zzzzzz", string.rep("a", ns.OptionsIndex.MAX_QUERY + 1) }) do
                Type(ns, text)
                local before = wow.settings.opened
                local last = Shown(ns)
                local row = f.rows[#last]
                assert.is_nil(row.entry)
                row:Click()
                assert.are.equal(before, wow.settings.opened)
                assert.are.equal(text, f.box:GetText())
                assert.are.equal(#last, #Shown(ns))
            end
            assert.are.same({}, wow.errors)
        end)

        -- Where each page text's results open, written out here, not read from TARGETS.
        it("opens the right page or tab for every page text in the table", function()
            local general, ledger, weapon, guild = ns.Options.Pages()
            local PAGES = {
                ["the General page"] = general, ["the Favour Ledger page"] = ledger,
                ["the Start here page"] = ns.Options.StartPage(), ["the Weapon and food buffs page"] = weapon,
                ["the Guild page"] = guild }
            local TABS = {
                ["the Guild Login tab"] = "guildLogin", ["the Favours tab"] = "favours",
                ["the Buffs tab"] = "buffs", ["the Buffs tab's Party place"] = "buffs",
                ["the Buffs tab's PvP place"] = "buffs",
                ["the Buffs tab's Strangers place"] = "buffs",
                ["the Buffs tab's Party, Raid and PvP places"] = "buffs" }
            local seen, count = {}, 0
            for _, entry in ipairs(ns.OptionsIndex.SETTINGS) do
                if not seen[entry.page] then
                    seen[entry.page] = true
                    count = count + 1
                    ns.Options.SelectType("levelUp")
                    wow.settings.opened = nil
                    Type(ns, entry.name:sub(1, ns.OptionsIndex.MAX_QUERY))
                    local row
                    for _, r in ipairs(ns.Options.widgets.find.rows) do
                        if r:IsShown() and r.entry == entry then row = r break end
                    end
                    assert.is_truthy(row, entry.name)
                    row:Click()
                    if PAGES[entry.page] then
                        assert.is_truthy(PAGES[entry.page], entry.page)
                        assert.are.equal(PAGES[entry.page].category:GetID(), wow.settings.opened, entry.page)
                    elseif TABS[entry.page] then
                        assert.are.equal(TABS[entry.page], ns.Options.CurrentType(), entry.page)
                    else
                        -- on every tab, or every message tab: stays on the message tab it's on
                        assert.are.equal("levelUp", ns.Options.CurrentType(), entry.page)
                    end
                end
            end
            assert.are.equal(15, count)
        end)

        it("opens a message tab, not the Favours tab, for a setting on every message tab", function()
            ns.Options.SelectType("favours")
            Type(ns, "delay after event")
            Click(ns, 1)
            local info = ns.Config.TYPE_INFO[ns.Options.CurrentType()]
            assert.is_truthy(info)
            assert.is_falsy(info.favours)
        end)

        it("shows the same lines as /friendly find at the count limit", function()
            -- a word matching exactly MAX_RESULTS settings: no "and 0 more" line. Each
            -- word's prefixes of 3 letters or more are tried too (a search matches
            -- part of a word), so the boundary is met however the index changes (#619).
            local words = {}
            for _, entry in ipairs(ns.OptionsIndex.SETTINGS) do
                for word in (entry.name .. " " .. entry.keywords .. " " .. entry.page):lower():gmatch("%a+") do
                    for n = math.min(3, #word), #word do words[word:sub(1, n)] = true end
                end
            end
            local exact = 0
            for word in pairs(words) do
                Type(ns, word)
                local shown, command = Shown(ns), CommandLines(word)
                assert.are.equal(#command, #shown, word)
                for i, line in ipairs(shown) do assert.are.equal(command[i], "  " .. line, word) end
                if #ns.OptionsIndex.Find(word) == ns.OptionsIndex.MAX_RESULTS then exact = exact + 1 end
            end
            assert.is_true(exact > 0, "no word matches exactly MAX_RESULTS settings: the boundary isn't tested")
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
            -- Reading any entry's field counts: ipairs reads the table directly in Lua 5.1,
            -- so each entry is a table that counts its reads.
            local reads = 0
            local counting = setmetatable({}, { __index = function() reads = reads + 1 return "" end })
            local real = ns.OptionsIndex.SETTINGS
            ns.OptionsIndex.SETTINGS = { counting }
            Type(ns, "a")
            assert.is_true(reads > 0, "the stub counts a search")
            reads = 0
            Type(ns, string.rep("a", ns.OptionsIndex.MAX_QUERY + 1))
            local shown = Shown(ns)
            ns.OptionsIndex.SETTINGS = real
            assert.are.equal(0, reads)
            assert.are.same({ string.format(ns.Options.FIND_LONG, ns.OptionsIndex.MAX_QUERY) }, shown)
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
                local clicks = 0
                for _ = 1, 300 do
                    local roll = random.random(6)
                    local f = ns.Options.widgets.find
                    if roll <= 2 then
                        Type(ns, WORDS[random.random(#WORDS)] .. (random.random(4) == 1 and string.rep("x", 45) or ""))
                    elseif roll == 3 then
                        f.clear.scripts.OnClick(f.clear)
                    elseif roll == 4 then
                        -- type a word and click one of its results at once
                        Type(ns, WORDS[random.random(#WORDS)])
                        local row = f.rows[random.random(#f.rows)]
                        if row:IsShown() and row.entry then
                            clicks = clicks + 1
                            row:Click()
                        end
                    elseif roll == 5 then
                        wow.searchSettings(WORDS[random.random(#WORDS)])
                    else
                        ns.Options.Open()
                    end
                end
                assert.is_true(clicks >= 3, "the storm clicked " .. clicks .. " results")
                assert.are.equal(before, Snapshot(ns.db))
                assert.are.same({}, wow.errors)
                assert.are.same({}, wow.settings.taint)
                assert.are.same({}, wow.settings.forbidden)
            end)
        end
    end)
end)
