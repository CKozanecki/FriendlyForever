-- Spec: #555, #557
-- The Settings panel isn't tainted by the addon: nothing of ours goes into
-- its shared list of settings, so Blizzard's own pages (the Social page's
-- Discord button, which makes a protected call when drawn) never have their
-- calls blocked and blamed on Friendly Forever. The simulated client's taint
-- model is in spec/support/wow.lua (ASSUMPTIONS, "Settings panel taint").
local wow = require("spec.support.wow")
local random = require("spec.support.random")

-- Words a player might type into the panel's search box: the start of our
-- name letter by letter (as the report's three errors suggest), Discord's,
-- and our settings' words.
local SEARCHES = { "f", "fr", "fri", "friendly", "friendly forever", "discord", "sign in", "reset",
    "snooze", "buff", "nameplate" }

-- Every page the addon opens with Settings.OpenToCategory.
local function OpenEveryPage(ns)
    ns.Options.Open()
    ns.Options.OpenStart()
    for _, page in ipairs({ ns.Options.Pages() }) do ns.Options.OpenPage(page) end
end

local function Has(list, value)
    for _, v in ipairs(list) do if v == value then return true end end
    return false
end

-- The panel stayed clean: nothing of ours was written into it, and no
-- protected call was blocked. Worked out from the simulated client's own
-- records, not from the addon.
local function AssertClean()
    assert.are.same({}, wow.settings.taint)
    assert.are.same({}, wow.settings.forbidden)
end

-- An addon source file's code with its comments taken out.
local function Code(file)
    local lines = {}
    for line in wow.readFile(file):gmatch("[^\n]*") do
        lines[#lines + 1] = (line:gsub("%-%-.*$", ""))
    end
    return table.concat(lines, "\n")
end

describe("The Settings panel isn't tainted by Friendly Forever (#555)", function()
    local ns

    before_each(function()
        -- The client has the vertical pages' API (as Forever's does), so the
        -- addon could use it.
        ns = wow.boot()
    end)

    describe("the options (white)", function()
        it("load with nothing of ours in the panel's shared list: canvas pages only", function()
            assert.is_function(_G.Settings.RegisterVerticalLayoutSubcategory)
            assert.is_function(_G.CreateSettingsListSectionHeaderInitializer)
            assert.are.same({}, wow.settings.vertical)
            assert.is_true(#wow.settings.categories >= 1)
            assert.is_true(#wow.settings.subcategories >= 1)
            for _, c in ipairs(wow.settings.categories) do assert.is_nil(c.layout.vertical, c.name) end
            for _, c in ipairs(wow.settings.subcategories) do
                assert.is_nil(c.layout.vertical, c.name)
                assert.is_truthy(c.panel, c.name)
            end
            assert.is_nil(ns.OptionsIndex.RegisterSearch)
            assert.is_nil(ns.OptionsIndex.SEARCH_PAGE)
            AssertClean()
        end)

        it("call only the Settings API that keeps the panel clean, in every addon file", function()
            -- Registering canvas pages and opening one go through Blizzard's
            -- secure delegate or an event; everything else in Settings builds
            -- the shared list from our code.
            local allowed = { RegisterCanvasLayoutCategory = true, RegisterAddOnCategory = true,
                RegisterCanvasLayoutSubcategory = true, OpenToCategory = true }
            local _, files = wow.parseToc()
            local luaFiles = 0
            for _, file in ipairs(files) do
                if file:match("%.lua$") then
                    luaFiles = luaFiles + 1
                    local code = " " .. Code(file) .. " "
                    for name in code:gmatch("Settings%s*%.%s*([%w_]+)") do
                        assert.is_true(allowed[name] == true, file .. " calls Settings." .. name)
                    end
                    for _, banned in ipairs({ "CreateSettingsList", "AddSearchTags", "AddInitializer",
                        "RegisterVerticalLayout", "CreateElementInitializer", "[^%w_]SettingsPanel[^%w_]", "SettingsInbound",
                        "Settings%s*%[", "_G%s*%[%s*[\"']Settings" }) do
                        assert.is_nil(code:find(banned), file .. " uses " .. banned)
                    end
                end
            end
            assert.is_true(luaFiles > 10)
        end)

        it("leave the search box drawing Blizzard's Discord button, unblocked, for every search", function()
            OpenEveryPage(ns)
            wow.printed = {}
            local calls = wow.settings.protectedCalls or 0
            for _, text in ipairs(SEARCHES) do
                local shown, taint = wow.searchSettings(text)
                assert.is_nil(taint, text)
                if text == "f" or text == "discord" or text == "sign in" then
                    assert.is_true(Has(shown, "Discord"), text)
                end
            end
            -- "f", "discord" and "sign in" drew the button, each with its call
            assert.are.equal(calls + 3, wow.settings.protectedCalls)
            AssertClean()
            assert.are.same({}, wow.printed)
            assert.is_nil(ns.Diag.Counters().actionsBlocked)
        end)

        it("leave Blizzard's Social page drawing cleanly after every page of ours is opened", function()
            OpenEveryPage(ns)
            local shown, taint = wow.showSettingsCategory(wow.settings.social)
            assert.is_nil(taint)
            assert.are.same({ "Reset Chat Positions", "Discord" }, shown)
            -- and our own pages, drawn as canvas pages, read nothing of Blizzard's
            for _, c in ipairs(wow.settings.subcategories) do
                local rows, pageTaint = wow.showSettingsCategory(c)
                assert.are.same({}, rows)
                assert.is_nil(pageTaint)
            end
            AssertClean()
        end)

        it("search for a setting in the Find a setting box without touching it (#557)", function()
            OpenEveryPage(ns)
            ns.Options.Open()
            local f = ns.Options.widgets.find
            for _, text in ipairs({ "snooze", "buff", "nameplate", "f", "discord" }) do
                f.box:SetText(text)
                f.box:GetScript("OnTextChanged")(f.box, true)
                assert.is_true(f.list:IsShown(), text)
                for _, row in ipairs(f.rows) do
                    if row:IsShown() and row.entry then row.scripts.OnClick(row) break end
                end
                local _, taint = wow.searchSettings(text)
                assert.is_nil(taint, text)
            end
            AssertClean()
        end)

        it("still find a setting with /friendly find", function()
            wow.printed = {}
            _G.SlashCmdList.FRIENDLYFOREVER("find snooze")
            assert.is_truthy(table.concat(wow.printed, "\n"):find("Snooze: on the General page", 1, true))
        end)
    end)

    describe("the game's report of a blocked call (black)", function()
        it("is told once in chat and counted, without an error, when something does taint the panel", function()
            -- Not our code: rows written into the shared list from an
            -- addon's code, as the "Find a setting" page did before #555.
            -- The model blames the addon and blocks Discord's call, as the
            -- game did for the player.
            local sub, layout = _G.Settings.RegisterVerticalLayoutSubcategory(wow.settings.categories[1], "Rows")
            assert.is_truthy(sub)
            local init = _G.CreateSettingsListSectionHeaderInitializer("Snooze")
            init:AddSearchTags("Snooze")
            layout:AddInitializer(init)
            assert.is_true(#wow.settings.taint >= 3)
            wow.printed = {}
            local shown, taint = wow.searchSettings("f")
            assert.is_truthy(taint)
            assert.is_true(Has(shown, "Discord"))
            assert.are.same({ { call = "IsUserOAuthed()", taint = taint } }, wow.settings.forbidden)
            -- Core's handler: counted, one line in chat, no error
            assert.are.equal(1, ns.Diag.Counters().actionsBlocked)
            assert.are.equal(1, #wow.printed)
            assert.is_truthy(wow.printed[1]:find("IsUserOAuthed()", 1, true))
            assert.are.same({}, wow.errors)
        end)

        it("taints only from the addon's code: Blizzard's own rows, made the same way, don't", function()
            wow.secureSettings(function()
                local _, layout = _G.Settings.RegisterVerticalLayoutSubcategory(wow.settings.social, "Blizzard rows")
                local init = _G.CreateSettingsListSectionHeaderInitializer("Chat")
                init:AddSearchTags("Chat")
                layout:AddInitializer(init)
            end)
            local shown, taint = wow.searchSettings("chat")
            assert.is_nil(taint)
            assert.is_true(Has(shown, "Chat"))
            AssertClean()
        end)

        it("searches with odd text, and a client without the vertical pages, still taint nothing", function()
            for _, text in ipairs({ "", " ", "%", "(", "[a-", "\0", "\255", string.rep("x", 300), ",,," }) do
                local _, taint = wow.searchSettings(text)
                assert.is_nil(taint)
            end
            ns = wow.boot({ before = function(state) state.settingsSearch = false end })
            assert.is_nil(_G.Settings.RegisterVerticalLayoutSubcategory)
            assert.is_nil(_G.CreateSettingsListSectionHeaderInitializer)
            OpenEveryPage(ns)
            local _, taint = wow.searchSettings("discord")
            assert.is_nil(taint)
            AssertClean()
            assert.are.same({}, wow.errors)
        end)
    end)

    describe("random use of the options and the panel (red)", function()
        local BYTES = { "f", "r", "i", "e", "n", "d", "s", "c", "o", " ", "%", "(", "\0", "\255" }

        local SETTING_WORDS = { "snooze", "buff", "campfire", "login", "ignore", "" }

        local function RandomText()
            local parts = {}
            for i = 1, random.random(0, 12) do parts[i] = BYTES[random.random(#BYTES)] end
            return table.concat(parts)
        end

        for _, seed in ipairs({ 555, 1, 2, 3, 4, 5, 6, 7, 8, 9 }) do
            it("never taints the panel or blocks a call, seed " .. seed, function()
                random.seed(seed)
                local pages = { ns.Options.StartPage(), ns.Options.Pages() }
                for _ = 1, 200 do
                    local roll = random.random(9)
                    if roll == 1 then
                        wow.searchSettings(RandomText())
                    elseif roll == 2 then
                        wow.showSettingsCategory(wow.settings.social)
                    elseif roll == 3 then
                        ns.Options.OpenPage(pages[random.random(#pages)])
                    elseif roll == 4 then
                        ns.Options.Open()
                    elseif roll == 5 then
                        ns.Options.Refresh()
                    elseif roll == 6 then
                        _G.SlashCmdList.FRIENDLYFOREVER("find " .. RandomText())
                    elseif roll == 7 then
                        -- typing in the Find a setting box (#557), and clearing it
                        local f = ns.Options.widgets.find
                        f.box:SetText(random.random(4) == 1 and "" or RandomText() .. SETTING_WORDS[random.random(#SETTING_WORDS)])
                        f.box:GetScript("OnTextChanged")(f.box, true)
                    elseif roll == 8 then
                        -- clicking a result of it, if there is one
                        local f = ns.Options.widgets.find
                        local row = f.rows[random.random(#f.rows)]
                        if row:IsShown() then row.scripts.OnClick(row) end
                    else
                        wow.fire("CVAR_UPDATE", "nameplateShowFriends", "1")
                    end
                end
                -- and a full search afterwards draws Discord's button cleanly
                local shown, taint = wow.searchSettings("discord")
                assert.is_nil(taint)
                assert.is_true(Has(shown, "Discord"))
                AssertClean()
                assert.are.same({}, wow.errors)
            end)
        end
    end)
end)
