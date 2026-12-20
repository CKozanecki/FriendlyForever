-- Spec: #52, #64, #112, #197, #208, #41, #209, #270, #44, #346, #408, #491, #611
-- Layout: the buff-back button's text stays inside the button, and on each
-- options tab the message list follows the last row that tab shows. The
-- checks work from the simulated client's own anchors and text widths
-- (spec/support/wow.lua), not from the addon's layout code.
local wow = require("spec.support.wow")

local MOTW, MOTW_1 = 9885, 1126
local FORTITUDE, FORTITUDE_1 = 10938, 1243
local KINGS, MIGHT_1, WISDOM_1 = 20217, 19740, 19742

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

-- Whether a text line on the button draws inside it, on one line. Returns
-- what it draws, and why not if it spills.
local function insideButton(button, fs)
    local drawn = wow.drawnText(fs, button)
    if drawn.lines ~= 1 then return false, drawn, "wraps onto " .. drawn.lines .. " lines" end
    if drawn.left < 0 or drawn.right > button:GetWidth() then
        return false, drawn, ("draws from %d to %d, outside 0 to %d"):format(drawn.left, drawn.right, button:GetWidth())
    end
    return true, drawn
end

local function assertInside(button, fs, label)
    local ok, drawn, why = insideButton(button, fs)
    assert.is_true(ok, label .. " '" .. drawn.text:sub(1, 60) .. "' " .. tostring(why))
    return drawn
end

-- The button's second line (#270): its whole text, never cut short, on as
-- many lines as it wraps onto, all inside the button. Worked out from the
-- simulated client's own anchors, text widths and line heights.
local function assertWhole(button, fs, label)
    local drawn = wow.drawnText(fs, button)
    local plain = (fs:GetText() or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local shown = label .. " '" .. plain:sub(1, 60) .. "'"
    assert.are.equal(plain, drawn.text, shown .. " is cut short")
    assert.is_true(drawn.left >= 0 and drawn.right <= button:GetWidth(), shown .. " spills across")
    local point, relativeTo, relativePoint, _, y = fs:GetPoint(1)
    assert.are.equal(button, relativeTo, "the line hangs from the button")
    assert.truthy(point:find("TOP", 1, true) and relativePoint:find("TOP", 1, true), "the line hangs from the top")
    local bottom = -y + drawn.lines * wow.LINE_HEIGHT[fs.font]
    assert.is_true(bottom <= button:GetHeight(), ("%s: %d lines reach %d below the top, the button is %d tall")
        :format(shown, drawn.lines, bottom, button:GetHeight()))
    return drawn
end

describe("Layout", function()
    describe("the buff-back button", function()
        local ns, button

        local function boot(class, known)
            ns = wow.boot({ before = function(state)
                state.class = class
                state.knownSpells = known
            end })
            button = ns.BuffButton.Frame()
        end

        it("keeps the /friendly move hint inside it, whole, while unlocked", function()
            boot("DRUID", { [MOTW_1] = true, [MOTW] = true })
            slash("move")
            assert.is_true(button:IsShown())
            assertInside(button, button.title, "the title")
            local hint = assertInside(button, button.subtitle, "the hint")
            assert.are.equal(button.subtitle:GetText(), hint.text, "the shortened hint fits without being cut")
            assert.truthy(hint.text:find("/friendly move", 1, true), "it still names the command")
        end)

        it("keeps a favour inside it: buffed you - give Mark of the Wild", function()
            boot("DRUID", { [MOTW_1] = true, [MOTW] = true })
            wow.addUnit("nameplate1", { name = "Bob", surname = "Stone", class = "WARRIOR", id = "Bob-Stone" })
            wow.gainBuff({ sourceUnit = "nameplate1", name = "Arcane Intellect", spellId = 10157 })
            assert.are.equal("buffed you - give Mark of the Wild", button.subtitle:GetText())
            assertInside(button, button.title, "the name")
            assertWhole(button, button.subtitle, "the favour")
        end)

        it("wraps a long favour whole inside it, never cut short: missing your Power Word: Fortitude", function()
            boot("PRIEST", { [FORTITUDE_1] = true, [FORTITUDE] = true })
            slash("buffmode on")
            wow.setGroup("party", { "Ann-Vale" })
            wow.fire("GROUP_ROSTER_UPDATE")
            wow.advance(0)
            assert.are.equal("missing your Power Word: Fortitude", button.subtitle:GetText())
            assertInside(button, button.title, "the name")
            local favour = assertWhole(button, button.subtitle, "the favour")
            -- Too long for one line in the pessimistic font: it wraps (#270).
            assert.is_true(favour.lines > 1, "it wraps")
        end)

        it("shows a group cast whole: who it reaches on the title, the spell on the subtitle (#41)", function()
            local PRAYER_SHADOW, SHADOW_3 = 27683, 10958
            boot("PRIEST", { [SHADOW_3] = true, [PRAYER_SHADOW] = true })
            wow.state.items[wow.ITEM.sacredCandle] = 5
            slash("buffmode on")
            local names = {}
            -- A full raid: 39 others, and you in raid40 (#346: one slot is always you).
            for i = 1, 39 do names[i] = "Nam" .. string.char(96 + i % 20 + 1) .. string.char(96 + math.floor(i / 20) + 1) .. "-Surname" end
            wow.setGroup("raid", names)
            -- In all eight subgroups: the group version covers the whole raid (#611).
            for i = 1, 40 do wow.state.units["raid" .. i].subgroup = (i - 1) % 8 + 1 end
            wow.fire("GROUP_ROSTER_UPDATE")
            wow.advance(0)
            assert.are.equal("Raid (39 missing)", button.title:GetText(), button.subtitle:GetText())
            assert.are.equal("Prayer of Shadow Protection", button.subtitle:GetText())
            for _, fs in ipairs({ button.title, button.subtitle }) do
                local drawn = assertInside(button, fs, "the group cast")
                assert.are.equal(fs:GetText(), drawn.text, "not cut short")
            end
        end)

        it("keeps text damaged into a very long string inside it: the name cut on one line, the rest wrapped", function()
            boot("DRUID", { [MOTW_1] = true, [MOTW] = true })
            slash("move")
            local long = string.rep("Wolfgangamadeus", 40)
            button.title:SetText(long)
            button.subtitle:SetText("|cffff0000" .. string.rep("Ünïcödé ", 60) .. "|r")
            local title = assertInside(button, button.title, "the title")
            assert.are.equal("…", title.text:sub(-#"…"))
            -- The button fits its text whenever it re-arms.
            ns.BuffButton.Refresh()
            button.subtitle:SetText("|cffff0000" .. string.rep("Ünïcödé ", 60) .. "|r")
            button:SetHeight(ns.BuffButton.HeightFor(button.subtitle))
            assertWhole(button, button.subtitle, "the hint")
        end)

        it("shows a reason too long for one line wrapped on the button, and in full in its tooltip", function()
            boot("PRIEST", { [FORTITUDE_1] = true, [FORTITUDE] = true })
            slash("buffmode on")
            -- A member whose buffs the game won't show (a secret).
            wow.setGroup("party", { "Ann-Vale" })
            wow.state.units.party1.secrets = { auras = true }
            wow.fire("GROUP_ROSTER_UPDATE")
            wow.advance(0)
            local reason = button.subtitle:GetText()
            local drawn = assertWhole(button, button.subtitle, "the reason")
            assert.is_true(drawn.lines > 1, "the reason is too long for one line: '" .. reason .. "'")
            wow.run(button, "OnEnter")
            assert.truthy(_G.GameTooltip.lines, "the tooltip has lines")
            local found = false
            for _, line in ipairs(_G.GameTooltip.lines) do found = found or line == reason end
            assert.is_true(found, "the tooltip shows '" .. reason .. "' whole")
            -- An empty line on the button adds no blank line to the tooltip.
            button.subtitle:SetText("")
            wow.run(button, "OnEnter")
            for _, line in ipairs(_G.GameTooltip.lines) do assert.are_not.equal("", line) end
        end)

        it("keeps a favour from a player with the longest name a player can have inside it", function()
            boot("DRUID", { [MOTW_1] = true, [MOTW] = true })
            -- 12 letters, and a realm name as long.
            wow.addUnit("nameplate1", { name = "Wolfgangamad", surname = "Wolfgangamad", class = "WARRIOR",
                id = "Wolfgangamad-Wolfgangamad" })
            wow.gainBuff({ sourceUnit = "nameplate1", name = "Arcane Intellect", spellId = 10157 })
            assert.are.equal("Wolfgangamad Wolfgangamad", button.title:GetText())
            assertInside(button, button.title, "the name")
            assertWhole(button, button.subtitle, "the favour")
        end)
    end)

    describe("the Favour Ledger page", function()
        it("keeps each row on one line, cut with …, so a long one can't push the rows below it off the page", function()
            local ns = wow.boot()
            local entry = ns.Ledger.Received("Aerendhiliel-Stormwhisper", "Power Word: Fortitude")
            ns.Ledger.AddBuff(entry, "Divine Spirit")
            ns.Ledger.AddBuff(entry, "Shadow Protection")
            ns.Ledger.Settle(entry, false, "too many messages waiting")
            ns.Ledger.NoteNotReturned(entry, "the time to return it ran out")
            ns.Options.FillLedger()
            local _, page = ns.Options.Pages()
            page:SetWidth(665) -- as the Settings panel sizes it in the UI simulator (LAYOUT 573..1238)
            local row = ns.Options.widgets.ledger.rows[1]
            local drawn = wow.drawnText(row, page)
            assert.are.equal(1, drawn.lines)
            assert.truthy(drawn.text:find("…", 1, true), "a row longer than the page is cut, not wrapped")
            assert.truthy(row:GetText():find("Shadow Protection", 1, true), "the row still holds the whole line")
        end)
    end)

    describe("the copy window", function()
        -- A line of the small font the hint uses, in pixels: the UI simulator
        -- draws two of them 33 px tall (docs/ui-simulator.md), so 17 is the
        -- pessimistic choice. The game's real height was confirmed in game at launch.
        local SMALL_LINE = 17

        it("keeps its hint to two lines, above the text box, for export, import and the bug report", function()
            local ns = wow.boot()
            for _, command in ipairs({ "export", "import", "report" }) do
                slash(command)
                local window = ns.Window.Frame()
                local drawn = wow.drawnText(window.hint, window)
                assert.is_true(drawn.lines <= 2, command .. ": the hint wraps onto " .. drawn.lines .. " lines")
                local _, _, _, _, hintTop = window.hint:GetPoint(1)
                local _, _, _, _, boxTop = window.scroll:GetPoint(1)
                assert.is_true(boxTop <= hintTop - 2 * SMALL_LINE - 4,
                    ("%s: the text box starts at %d, inside the hint's two lines from %d"):format(command, boxTop, hintTop))
            end
        end)

        it("cuts a hint too long for two lines, rather than running into the text box", function()
            local ns = wow.boot()
            ns.Window.Show({ title = "Test", hint = string.rep("a very long hint ", 40) })
            assert.are.equal(2, wow.drawnText(ns.Window.Frame().hint, ns.Window.Frame()).lines)
        end)
    end)

    -- Each tab's help line, as wide as the game draws it, stays inside the
    -- panel's content: a long one wraps at its right edge rather than
    -- running past it (#112, found by the UI simulator's tab checks).
    describe("the help line on each options tab", function()
        it("stays inside the panel, wrapping when it's long", function()
            local ns = wow.boot()
            local w = ns.Options.widgets
            local width = w.content:GetWidth()
            local wrapped = 0
            -- A favour's help is its lines' sub-tab's on the Favours tab (#491),
            -- with where they're sent beside it (drawn without its colour).
            for _, msgType in ipairs(ns.Config.TYPES) do
                local info = ns.Config.TYPE_INFO[msgType]
                local help, expected = w.help, info.help
                if info.favours then
                    wow.run(w.tabs[ns.Options.FAVOURS_TAB], "OnClick")
                    wow.run(w.linesTabs[msgType], "OnClick")
                    help = w.linesHelp
                    expected = info.help .. "  (sent to " .. info.channel .. ")"
                else
                    wow.run(w.tabs[msgType], "OnClick")
                end
                assert.is_true(help:IsVisible(), msgType .. ": help is shown")
                local drawn = wow.drawnText(help, w.content)
                assert.is_true(drawn.left >= 0 and drawn.right <= width, ("%s: help draws from %d to %d, outside 0 to %d")
                    :format(msgType, drawn.left, drawn.right, width))
                assert.are.equal(expected, drawn.text, msgType .. ": help is cut")
                if drawn.lines > 1 then wrapped = wrapped + 1 end
            end
            assert.is_true(wrapped > 0, "no tab's help is long enough to wrap: the test checks nothing")
            -- The rows below hang from it, so a wrapped help pushes them down.
            local _, below = w.enabled:GetPoint(1)
            assert.are.equal(w.help, below)
            wow.run(w.tabs[ns.Options.FAVOURS_TAB], "OnClick")
            assert.are.equal(w.linesHelp, select(2, w.msgHeader:GetPoint(1)), "and on Favours, from its lines' help")
        end)
    end)

    -- The Buffs tab's buff rows (#44, #408): with the self-buffs in the table,
    -- a paladin's rows run to "11. Shadow Resistance Aura (you only) (not
    -- known yet)", wider than the name's 220 pixels. A name wraps, centred on
    -- its row; it must be shown whole, inside the panel, and never reach the
    -- name of the row above or below.
    describe("the buff rows on the Buffs tab", function()
        it("show every class's buffs whole, inside the panel, each name clear of the next row's", function()
            local wrapped = 0
            for class in pairs(wow.boot().BuffData.CLASSES) do
                -- Knowing none of them: every row also says "(not known yet)".
                local ns = wow.boot({ before = function(state)
                    state.class = class
                    state.knownSpells = {}
                end })
                local w = ns.Options.widgets
                wow.run(w.tabs.buffs, "OnClick")
                local width = w.content:GetWidth()
                local shown = {}
                for _, row in ipairs(w.buffRows) do
                    if row.name:IsShown() then shown[#shown + 1] = row end
                end
                assert.are.equal(#ns.BuffData.CLASSES[class], #shown, class)
                for i, row in ipairs(shown) do
                    local label = class .. " row " .. i
                    local drawn = wow.drawnText(row.name, w.content)
                    assert.are.equal((row.name:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")), drawn.text,
                        label .. ": its name is cut")
                    assert.is_true(drawn.left >= 0 and drawn.right <= width, ("%s: draws from %d to %d, outside 0 to %d")
                        :format(label, drawn.left, drawn.right, width))
                    if drawn.lines > 1 then wrapped = wrapped + 1 end
                    local nextRow = shown[i + 1]
                    if nextRow then
                        -- Rows hang one below another: the gap below a row's
                        -- icon, then the next icon's height.
                        local point, above, relativePoint, _, gap = nextRow.icon:GetPoint(1)
                        assert.are.same({ "TOPLEFT", row.icon, "BOTTOMLEFT" }, { point, above, relativePoint }, label)
                        local pitch = row.icon:GetHeight() - gap
                        local nextLines = wow.drawnText(nextRow.name, w.content).lines
                        local reach = (drawn.lines + nextLines) * wow.LINE_HEIGHT[row.name.font] / 2
                        assert.is_true(reach <= pitch, ("%s: its name (%d lines) reaches the next row's (%d lines): "
                            .. "%d of %d pixels"):format(label, drawn.lines, nextLines, reach, pitch))
                    end
                end
            end
            assert.is_true(wrapped > 0, "no row is long enough to wrap: the test checks nothing")
        end)

        -- The who-gets rows sit too close for a second line: every class's
        -- names, "(not known yet)" included, stay on one, and each row ends
        -- inside the panel (#408's UI simulator run: 170 pixels wrapped).
        it("keep every class's who-gets names on one line, and each row inside the panel", function()
            local checked = 0
            for class in pairs(wow.boot().BuffData.CLASSES) do
                local ns = wow.boot({ before = function(state)
                    state.class = class
                    state.knownSpells = {}
                end })
                local w = ns.Options.widgets
                wow.run(w.tabs.buffs, "OnClick")
                local width = w.content:GetWidth()
                for _, place in ipairs({ "strangers", "party" }) do
                    wow.run(w.placeTabs[place], "OnClick")
                    for i, row in ipairs(w.whoRows) do
                        if row.name:IsVisible() then
                            local label = ("%s, %s row %d"):format(class, place, i)
                            local drawn = wow.drawnText(row.name, w.content)
                            assert.are.equal(1, drawn.lines, label .. ": " .. drawn.text .. " wraps")
                            assert.is_true(drawn.text:find("(not known yet)", 1, true) ~= nil, label)
                            local _, right = wow.horizontalEdges(row.names, w.content)
                            assert.is_true(right <= width, ("%s: ends at %d, past %d"):format(label, right, width))
                            checked = checked + 1
                        end
                    end
                end
            end
            assert.is_true(checked > 0, "no who-gets row was shown: the test checks nothing")
            -- The who-gets list opens inside the panel too.
            local ns = wow.boot({ before = function(state) state.class = "PRIEST" end })
            assert.is_true(ns.BuffRules.Choose("new"))
            local w = ns.Options.widgets
            wow.run(w.tabs.buffs, "OnClick")
            wow.run(w.placeTabs.party, "OnClick")
            wow.run(w.whoRows[1].who, "OnClick")
            assert.is_true(w.whoList:IsVisible())
            local left, right = wow.horizontalEdges(w.whoList, w.content)
            assert.is_true(left >= 0 and right <= w.content:GetWidth(),
                ("the list spans %d to %d, outside 0 to %d"):format(left, right, w.content:GetWidth()))
        end)

        -- #408's testing review: rows after an open Names box moved 24
        -- pixels right, out of their column, and the place's options with them.
        it("keeps the who-gets rows and the place's options in their column with a Names box open", function()
          -- A priest, and a paladin who knows a Blessing: the Raid place's
          -- Blessings rows come after the split's box (the testing review).
          for _, class in ipairs({ "PRIEST", "PALADIN" }) do
            local ns = wow.boot({ before = function(state)
                state.class = class
                if class == "PALADIN" then state.knownSpells = { [20217] = true, [19740] = true, [19742] = true } end
            end })
            assert.is_true(ns.BuffRules.Choose("new"))
            local w = ns.Options.widgets
            wow.run(w.tabs.buffs, "OnClick")
            wow.run(w.placeTabs.raid, "OnClick")
            local function lefts()
                local out = {}
                for _, row in ipairs(w.whoRows) do
                    if row.icon:IsVisible() then out[#out + 1] = (wow.horizontalEdges(row.icon, w.content)) end
                end
                out[#out + 1] = (wow.horizontalEdges(w.raidSplit, w.content))
                if class == "PALADIN" then
                    assert.is_true(w.who.raidHeader:IsVisible(), "the paladin's Blessings rows")
                    out[#out + 1] = (wow.horizontalEdges(w.who.raidHeader, w.content))
                    out[#out + 1] = (wow.horizontalEdges(w.who.raidBlessings[1], w.content))
                end
                return out
            end
            local closed = lefts()
            assert.is_true(#closed >= 3, "too few rows to check")
            local shown = {}
            for _, row in ipairs(w.whoRows) do
                if row.icon:IsVisible() then shown[#shown + 1] = row end
            end
            for _, which in ipairs({ 1, #shown }) do
                wow.run(shown[which].names, "OnClick")
                assert.is_true(w.who.always:IsVisible(), "row " .. which .. "'s names open")
                assert.are.same(closed, lefts(), class .. ", row " .. which .. "'s names open")
                wow.run(shown[which].names, "OnClick")
            end
            assert.are.same(closed, lefts(), class .. ", closed again")
          end
        end)

        -- The UI simulator's run: a row near the bottom of the view hung its
        -- list off the screen. It opens above when there's more room there.
        it("opens the who-gets list above a row near the bottom of the view, below otherwise", function()
            local ns = wow.boot({ before = function(state) state.class = "PRIEST" end })
            assert.is_true(ns.BuffRules.Choose("new"))
            local w = ns.Options.widgets
            wow.run(w.tabs.buffs, "OnClick")
            wow.run(w.placeTabs.party, "OnClick")
            local row = w.whoRows[1]
            w.scroll.top = 700
            w.scroll:SetHeight(500) -- the view: 700 down to 200
            local function open(top)
                row.who.top = top
                if w.whoList:IsShown() then wow.run(row.who, "OnClick") end
                wow.run(row.who, "OnClick")
                assert.is_true(w.whoList:IsShown())
                local point, to, relative = w.whoList:GetPoint(1)
                assert.are.equal(row.names, to)
                return point .. " " .. relative
            end
            assert.are.equal("TOPRIGHT BOTTOMRIGHT", open(650), "near the top: below")
            -- 226 below (to 200) and 2 to spare: still below.
            assert.are.equal("TOPRIGHT BOTTOMRIGHT", open(200 + 22 + ns.BuffsTab.LIST_HEIGHT + 2))
            assert.are.equal("BOTTOMRIGHT TOPRIGHT", open(200 + 22 + ns.BuffsTab.LIST_HEIGHT + 1), "one short: above")
            assert.are.equal("BOTTOMRIGHT TOPRIGHT", open(240), "near the bottom: above")
            -- Off the bottom of a view too short for it either side: the side with more room.
            w.scroll:SetHeight(150)
            assert.are.equal("TOPRIGHT BOTTOMRIGHT", open(690), "more room below")
            assert.are.equal("BOTTOMRIGHT TOPRIGHT", open(600), "more room above")
            -- Strangers have no Names button shown: the who button measures the row.
            w.scroll:SetHeight(500)
            wow.run(w.whoRows[1].who, "OnClick")
            wow.run(w.placeTabs.strangers, "OnClick")
            assert.is_false(row.names:IsVisible())
            assert.are.equal("BOTTOMRIGHT TOPRIGHT", open(240), "strangers, near the bottom: above")
            -- Edges not laid out yet: below.
            row.who.top = nil
            wow.run(row.who, "OnClick")
            wow.run(row.who, "OnClick")
            assert.are.equal("TOPRIGHT", (w.whoList:GetPoint(1)))
        end)
    end)

    describe("the message list on each options tab", function()
        local ns, w

        -- Whether a region and every parent up to the scrolling content are shown.
        local function shownIn(region, content)
            local f = region
            while f and f ~= content do
                if type(f) ~= "table" or not f.shown then return false end
                f = f.parent
            end
            return f == content
        end

        -- The first hidden region a region hangs from, through any of its
        -- anchors, if any. A hidden region still takes its space, so a row
        -- below one leaves an empty gap.
        local function hiddenAbove(region, content)
            for i = 1, region:GetNumPoints() do
                local _, relativeTo = region:GetPoint(i)
                if type(relativeTo) == "table" and relativeTo ~= content then
                    if not shownIn(relativeTo, content) then return relativeTo end
                    local hidden = hiddenAbove(relativeTo, content)
                    if hidden then return hidden end
                end
            end
        end

        -- Which row a region is on, counted from the top of the content:
        -- a region whose top hangs from another's bottom is one row below
        -- it; one pinned beside another (left, right, top to top) is on its
        -- row; one pinned to the content itself is on row 0.
        local function rowOf(region, content)
            local row = 0
            for i = 1, region:GetNumPoints() do
                local point, relativeTo, relativePoint = region:GetPoint(i)
                if type(relativeTo) == "table" and relativeTo ~= content then
                    local below = point:find("^TOP") and relativePoint:find("^BOTTOM") and 1 or 0
                    row = math.max(row, rowOf(relativeTo, content) + below)
                end
            end
            return row
        end

        -- Whether a region hangs, through any of its anchors, from target.
        local function hangsFrom(region, target)
            for i = 1, region:GetNumPoints() do
                local _, relativeTo = region:GetPoint(i)
                if relativeTo == target then return true end
                if type(relativeTo) == "table" and hangsFrom(relativeTo, target) then return true end
            end
            return false
        end

        local function describeRegion(region)
            return tostring(region.text ~= "" and region.text or (region.label and region.label.text) or region.kind)
        end

        -- Checked on the tab as it is now.
        local function checkTab(label)
            local content = w.content
            local header = w.msgHeader
            assert.is_true(shownIn(header, content), label .. ": the message list is shown")
            for _, f in ipairs(wow.frames) do
                if shownIn(f, content) then
                    local hidden = hiddenAbove(f, content)
                    assert.is_nil(hidden, label .. ": '" .. describeRegion(f) .. "' sits below hidden '"
                        .. describeRegion(hidden or {}) .. "', leaving a gap")
                end
            end
            -- Every other shown row is above the message list: no row but
            -- the list itself (and what hangs from it) is lower than its anchor.
            local _, above = header:GetPoint(1)
            local lastRow = rowOf(above, content)
            assert.are.equal(lastRow + 1, rowOf(header, content), label .. ": the list hangs below its anchor")
            for _, f in ipairs(wow.frames) do
                if f ~= header and shownIn(f, content) and f:GetNumPoints() > 0 and not hangsFrom(f, header) then
                    assert.is_true(rowOf(f, content) <= lastRow, label .. ": '" .. describeRegion(f)
                        .. "' is below the row the message list follows")
                end
            end
        end

        -- Each message type's lines: its tab, or for a favour the Favours
        -- tab at its lines' sub-tab (#491).
        local function eachTab(label)
            for _, msgType in ipairs(ns.Config.TYPES) do
                if ns.Config.TYPE_INFO[msgType].favours then
                    wow.run(w.tabs[ns.Options.FAVOURS_TAB], "OnClick")
                    wow.run(w.linesTabs[msgType], "OnClick")
                else
                    wow.run(w.tabs[msgType], "OnClick")
                end
                checkTab(label .. ", " .. msgType)
            end
        end

        it("follows the last row each tab shows, with friendly nameplates on or off", function()
            ns = wow.boot()
            w = ns.Options.widgets
            eachTab("nameplates on")
            wow.state.cvars.nameplateShowFriendlyPlayers = "0"
            eachTab("nameplates off")
            wow.run(w.tabs.favours, "OnClick")
            assert.is_true(w.nameplateWarning:IsShown(), "the warning row is shown")
            assert.are.equal(w.nameplateButton, select(2, w.buttonHeader:GetPoint()), "the rows below follow it")
            assert.are.equal(w.linesHelp, select(2, w.msgHeader:GetPoint()))
        end)

        it("follows the last row each tab shows for a paladin", function()
            ns = wow.boot({ before = function(state)
                state.class = "PALADIN"
                state.knownSpells = { [KINGS] = true, [WISDOM_1] = true, [MIGHT_1] = true }
            end })
            w = ns.Options.widgets
            ns.db.buffBack.buffOrder = { "kings", "might", "wisdom" }
            eachTab("paladin")
        end)

        it("follows the last row each tab shows for a class with no buffs to offer", function()
            ns = wow.boot({ before = function(state)
                state.class = "ROGUE"
                state.knownSpells = {}
            end })
            w = ns.Options.widgets
            eachTab("rogue")
        end)
    end)
end)
