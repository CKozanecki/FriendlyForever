-- Spec: #557, #52, #112, #158, #47, #169, #208, #209, #254, #160, #44, #343, #362, #383, #408, #45, #491, #508, #521, #496, #497, #561, #577, #574, #581, #599, #606
-- The UI simulator's fill (uitests/pages.lua), loaded against the simulated
-- client. The addon checks saved settings when it uses them and repairs what
-- it can't trust, so a fill it would throw away leaves the simulator's
-- worst-case pages showing the defaults. The expected counts come from the
-- fill's own constants, not from the addon.
local wow = require("spec.support.wow")

describe("the UI simulator's page fill", function()
    local ns, Pages, undo

    before_each(function()
        ns = wow.boot()
        dofile("uitests/pages.lua")
        Pages = _G.FriendlyForeverUIPages
        undo = Pages.Fill()
    end)

    after_each(function()
        _G.FriendlyForeverUIPages = nil
    end)

    it("is kept whole by the addon: every name, profile and entry", function()
        assert.are.equal(Pages.IGNORED, #ns.Ignore.List())
        assert.are.equal(Pages.PROFILES, #ns.Profiles.List())
        assert.are.equal("Raid nights in Naxxramas, team 1", ns.Profiles.Active())
        assert.are.equal(Pages.ENTRIES, #ns.Ledger.Lines(Pages.ENTRIES + 5))
    end)

    it("fills more than the General page lists, at the longest names allowed", function()
        assert.is_true(Pages.IGNORED > ns.Options.IGNORE_SHOWN)
        assert.is_true(Pages.PROFILES > ns.Options.PROFILES_SHOWN)
        local longest = 0
        for _, name in ipairs(ns.Profiles.List()) do longest = math.max(longest, #name) end
        assert.are.equal(ns.Profiles.MAX_NAME, longest)
        ns.Options.FillGeneral()
        local text = ns.Options.widgets.general.profileState:GetText()
        assert.is_truthy(text:find("and 3 more", 1, true))
    end)

    it("puts back the settings it changed", function()
        undo()
        assert.are.equal(0, #ns.Ignore.List())
        assert.are.same({ "Default" }, ns.Profiles.List())
        assert.are.equal(0, #ns.Ledger.Lines(5))
    end)
end)

-- The main panel's tabs (#112): one screenshot and set of LAYOUT lines per
-- tab, so the fixture's list must be the panel's, in its order.
describe("the UI simulator's options tabs", function()
    local ns, Pages, printed

    before_each(function()
        ns = wow.boot()
        printed = {}
        _G.A_Print = function(text) printed[#printed + 1] = text end
        dofile("uitests/pages.lua")
        Pages = _G.FriendlyForeverUIPages
    end)

    after_each(function()
        _G.FriendlyForeverUIPages = nil
        _G.A_Print = nil
    end)

    -- The Buffs tab apart: its shots are its own (BUFFS_SHOTS). Favours (#491)
    -- has no header naming it, and is the only tab without one.
    it("names every tab the panel has, by its button's text, in the panel's order (white)", function()
        local panelTabs = {}
        for _, name in ipairs(ns.Options.TABS) do
            if name ~= ns.Options.BUFFS_TAB then panelTabs[#panelTabs + 1] = name end
        end
        assert.are.equal(#panelTabs, #Pages.TABS)
        local names = {}
        for i, name in ipairs(panelTabs) do
            local tab = Pages.TABS[i]
            assert.are.equal(ns.Options.widgets.tabs[name]:GetText(), tab.label)
            assert.are.equal(name == ns.Options.FAVOURS_TAB, tab.noHeader == true, tab.name .. ": noHeader")
            -- Plain names: they become file names the publish job accepts.
            assert.is_truthy(tab.name:find("^[a-z][a-z-]*$"), tab.name)
            assert.is_nil(names[tab.name], "two tabs called " .. tab.name)
            names[tab.name] = true
        end
    end)

    -- The Buffs tab (#408): not a message type, so its own list of shots.
    it("has the screenshot job shoot every Buffs tab shot, each from its own script (white, #408)", function()
        local workflow = wow.readFile(".github/workflows/ui-sim.yml")
        assert.are.equal(table.concat(Pages.BUFFS_SHOTS, " "), workflow:match("\n%s*BUFFS_SHOTS: ([^\n]-)%s*\n"))
        assert.is_truthy(workflow:find('for shot in $BUFFS_SHOTS; do\n%s*shoot "options%-buffs%-$shot" '
            .. '%-%-exec%-lua "@/shot%-lua/buffs%-$shot%.lua"\n'))
        assert.is_truthy(workflow:find('FriendlyForeverUIPages.ShowBuffs("%s")', 1, true), "the scripts")
        local places = {}
        for _, p in ipairs(Pages.BUFFS_PLACES) do places[p.name] = true end
        for _, shot in ipairs(Pages.BUFFS_SHOTS) do
            local place = shot:match("^[a-z]+")
            -- "top" and "buff-mode" are the tab at no place of its own (#472, #474;
            -- buff mode's rows show at every place, #491); passers-by moved to the
            -- Favours tab (#491).
            assert.is_true(shot == "top" or shot == "buff-mode" or places[place] == true, shot .. " names no place")
        end
    end)

    it("answers a Buffs place it doesn't know with a message, not a Lua error (black, #408)", function()
        local panel = _G.FriendlyForeverOptionsPanel
        local tab = ns.Options.widgets.tabs.buffs
        panel.GetChildren = function() return tab end
        tab.GetObjectType = function() return "Button" end
        local ok, content, why = pcall(Pages.OpenBuffs, "nowhere")
        assert.is_true(ok, tostring(content))
        assert.is_nil(content)
        assert.are.equal("no such place", why)
        assert.are.equal("no Buffs place called nowhere", printed[#printed])
        assert.are.equal("buffs", ns.Options.CurrentType(), "the tab was opened by its button")
    end)

    -- The hover shot (#441): the pointer goes over message line 4, not another wide box.
    it("hovers message line 4 for the tooltip shot, whatever wide boxes come first (white, #441)", function()
        assert.are.equal(ns.Config.NUM_MESSAGES, Pages.MESSAGE_LINES)
        -- The simulated panel has no tab buttons, so OpenTab is given the tab's content.
        ns.Options.Open()
        local edits = ns.Options.widgets.edits
        local content = edits[1]:GetParent()
        -- The simulated frames list no children: give the content the real ones, after two
        -- wide boxes of another kind (as the tab has) and a narrow number box.
        local children = {}
        for _, stand in ipairs({ { 400 }, { 300 }, { 60 } }) do
            children[#children + 1] = { GetObjectType = function() return "EditBox" end,
                GetWidth = function() return stand[1] end, IsShown = function() return false end }
        end
        for _, edit in ipairs(edits) do
            edit.GetObjectType = function() return "EditBox" end
            children[#children + 1] = edit
        end
        content.GetChildren = function() return unpack(children) end
        Pages.OpenTab = function() return content end
        -- The line is scrolled into view before the pointer arrives (#491's testing
        -- review): on the Favours tab the lines sit below the first view.
        local shown = {}
        local realShowFrameAt = Pages.ShowFrameAt
        Pages.ShowFrameAt = function(c, frame, at)
            shown[#shown + 1] = { c, frame, at }
            return realShowFrameAt(c, frame, at)
        end
        local box = Pages.ShowMessageHover("favours")
        Pages.ShowFrameAt = realShowFrameAt
        assert.are.equal(ns.Options.widgets.edits[4], box)
        assert.is_true(#shown >= 1, "the hovered line is scrolled into view")
        assert.are.same({ content, box, "top" }, shown[1])
        assert.are.equal(Pages.HOVER_LINE, box:GetText())
        assert.is_truthy(table.concat(_G.GameTooltip.lines, "\n"):find("{greeting} can be:", 1, true))
        Pages.OpenTab = function() return nil end
        assert.is_nil(Pages.ShowMessageHover("nowhere"))
    end)

    it("shows the Find a setting box with results for its shot (white, #557)", function()
        local box = ns.Options.widgets.find.box
        local opened
        box.GetObjectType = function() return "EditBox" end
        Pages.OpenTab = function(name)
            opened = name
            ns.Options.Open()
            return { GetChildren = function() return box end }
        end
        assert.is_truthy(Pages.ShowFind())
        assert.are.equal("guild-login", opened)
        assert.are.equal(Pages.FIND_WORD, box:GetText())
        assert.are.equal(Pages.FIND_BOX_WIDTH, box:GetWidth())
        assert.is_true(ns.Options.widgets.find.list:IsShown())
        assert.is_true(#ns.OptionsIndex.Find(Pages.FIND_WORD) > ns.OptionsIndex.MAX_RESULTS)
        local workflow = wow.readFile(".github/workflows/ui-sim.yml")
        assert.is_truthy(workflow:find("FriendlyForeverUIPages.ShowFind()", 1, true))
        assert.is_truthy(workflow:find('shoot options-find --exec-lua "@/shot-lua/tab-find.lua"', 1, true))
        Pages.OpenTab = function() return nil end
        assert.is_nil(Pages.ShowFind())
    end)

    it("shows the Favours tab with the passers-by note, friendly nameplates off, for its shot (white, #521)",
        function()
        local cvar, global = _G.C_CVar.GetCVar, _G.GetCVar
        -- The simulated frames list no children, so the tab is opened here, as its button would.
        local opened
        Pages.OpenTab = function(name)
            opened = name
            ns.Options.Open()
            ns.Options.OpenTab(ns.Options.FAVOURS_TAB)
            return {}
        end
        local content = Pages.ShowPassersByNameplates()
        local note = ns.Options.widgets.passersByNote
        local shown, text = note:IsShown(), note:GetText() or ""
        _G.C_CVar.GetCVar, _G.GetCVar = cvar, global
        assert.is_truthy(content)
        assert.are.equal("favours", opened)
        assert.is_true(ns.db.buffBack.passersBy)
        assert.is_true(shown, "the note shows")
        assert.is_truthy(text:find("Not working now: friendly nameplates are off.", 1, true), text)
        local workflow = wow.readFile(".github/workflows/ui-sim.yml")
        assert.is_truthy(workflow:find("FriendlyForeverUIPages.ShowPassersByNameplates()", 1, true))
        assert.is_truthy(workflow:find(
            'shoot options-favours-nameplates --exec-lua "@/shot-lua/tab-favours-nameplates.lua"', 1, true))
    end)

    it("shows the buff button's move controls locked and unlocked for the screenshot job (#581, white)", function()
        Pages.OpenTab = function()
            ns.Options.Open()
            ns.Options.OpenTab(ns.Options.FAVOURS_TAB)
            return {}
        end
        Pages.ScrollToRow = function() end
        local text = ns.Options.widgets.moveButton
        assert.is_truthy(Pages.ShowMoveButton("locked"), "a fresh, locked button stays locked")
        assert.is_false(ns.db.buffBack.unlocked)
        assert.are.equal("Move the buff button", text:GetText())
        assert.is_truthy(Pages.ShowMoveButton("unlocked"))
        assert.is_true(ns.db.buffBack.unlocked)
        assert.are.equal("Lock the buff button", text:GetText())
        assert.is_truthy(Pages.ShowMoveButton("locked"))
        assert.is_false(ns.db.buffBack.unlocked)
        assert.are.equal("Move the buff button", text:GetText())
        -- A refused move stops the fixture instead of shooting the wrong state.
        wow.enterCombat()
        assert.has_error(function() Pages.ShowMoveButton("unlocked") end)
        wow.leaveCombat()
        local workflow = wow.readFile(".github/workflows/ui-sim.yml")
        assert.is_truthy(workflow:find("FriendlyForeverUIPages.ShowMoveButton(", 1, true))
        assert.is_truthy(workflow:find(
            'shoot options-favours-move-unlocked --exec-lua "@/shot-lua/tab-favours-move-unlocked.lua"', 1, true))
    end)

    it("has the screenshot job shoot every tab, each named after it (white)", function()
        local workflow = wow.readFile(".github/workflows/ui-sim.yml")
        local names = {}
        for i, tab in ipairs(Pages.TABS) do names[i] = tab.name end
        assert.are.equal(table.concat(names, " "), workflow:match("\n%s*OPTIONS_TABS: ([^\n]-)%s*\n"))
        -- The loop that writes each tab's script, whole: every tab, its own name, its own file.
        assert.is_truthy(workflow:find('\n%s*for tab in $OPTIONS_TABS; do\n'
            .. '%s*{ cat uitests/pages%.lua; printf \'\\nFriendlyForeverUIPages%.ShowTab%("%%s"%)\\n\' "$tab"; } \\\n'
            .. '%s*> "$states/tab%-$tab%.lua"\n%s*done\n'), "the loop writing each tab's script")
        assert.is_truthy(workflow:find('for tab in $OPTIONS_TABS; do\n%s*shoot "options%-$tab" %-%-exec%-lua "@/shot%-lua/tab%-$tab%.lua"\n'))
    end)

    -- The step's own loop, run as the workflow runs it (with comments
    -- dropped), into a scratch folder: one script per tab, each this file
    -- then ShowTab for that tab, and nothing else.
    it("writes each tab's screenshot script, named after the tab, ending with that tab (white)", function()
        local workflow = wow.readFile(".github/workflows/ui-sim.yml")
        local tabs = workflow:match("\n%s*OPTIONS_TABS: ([^\n]-)%s*\n")
        local loop = workflow:match("\n(%s*for tab in %$OPTIONS_TABS; do\n.-\n%s*done)\n")
        assert.is_truthy(tabs and loop, "the tab list or the loop writing the scripts is missing")
        assert.is_falsy(loop:find("shoot", 1, true), "found the shoot loop, not the one writing the scripts")
        local dir = os.tmpname()
        os.remove(dir)
        assert.is_true(os.execute("mkdir -p '" .. dir .. "'") == 0)
        local script = dir .. "/run.sh"
        local f = assert(io.open(script, "w"))
        f:write("set -eu\nstates='" .. dir .. "/out'\nmkdir -p \"$states\"\nOPTIONS_TABS='" .. tabs .. "'\n"
            .. loop .. "\n")
        f:close()
        local ok = os.execute("bash '" .. script .. "'")
        local pages = wow.readFile("uitests/pages.lua")
        local listed = io.popen("ls '" .. dir .. "/out'"):read("*a")
        local files = {}
        for name in listed:gmatch("[^\n]+") do files[#files + 1] = name end
        local written = {}
        for _, tab in ipairs(Pages.TABS) do
            local path = dir .. "/out/tab-" .. tab.name .. ".lua"
            local file = io.open(path)
            written[tab.name] = file and file:read("*a")
            if file then file:close() end
        end
        os.execute("rm -rf '" .. dir .. "'")
        assert.are.equal(0, ok)
        assert.are.equal(#Pages.TABS, #files, "scripts written: " .. listed)
        for _, tab in ipairs(Pages.TABS) do
            assert.are.equal(pages .. '\nFriendlyForeverUIPages.ShowTab("' .. tab.name .. '")\n', written[tab.name],
                tab.name)
        end
    end)

    it("answers a tab name it doesn't know with a message, not a Lua error (black)", function()
        -- The Buff Thanks and Buff Back tabs' names too: one Favours tab now (#491).
        for _, name in ipairs({ "", "Buff Back", "buffBack", "buff-back", "buff-thanks", "general", 42, true,
            { "buff-back" } }) do
            local ok, opened, why = pcall(Pages.OpenTab, name)
            assert.is_true(ok, tostring(opened))
            assert.is_nil(opened)
            assert.is_truthy(why:find("no options tab called " .. tostring(name), 1, true), why)
            assert.is_truthy(why:find("guild-login, guild-join", 1, true), why)
            assert.are.equal(why, printed[#printed])
        end
        local ok, opened, why = pcall(Pages.OpenTab, nil)
        assert.is_true(ok, tostring(opened))
        assert.is_nil(opened)
        assert.is_truthy(why:find("no options tab called nil", 1, true), why)
        -- ShowTab, as the screenshot job calls it, answers the same way.
        assert.is_true(pcall(Pages.ShowTab, "nope"))
        assert.is_truthy(printed[#printed]:find("no options tab called nope", 1, true))
    end)
end)

-- The Buffs tab's buffs by their Forever names (#158), so the tab's
-- LAYOUT lines measure what a player reads. The simulator has Forever's
-- spell data since #160 and names them itself; pages.lua lists the names
-- the tab must show and checks the client gives them.
describe("the UI simulator's buff names", function()
    local ns, Pages, original

    before_each(function()
        ns = wow.boot({ before = function(state) state.class = "PALADIN" end })
        _G.A_Print = function() end -- OpenTab's message: the simulated panel has no tab buttons
        dofile("uitests/pages.lua")
        Pages = _G.FriendlyForeverUIPages
        original = _G.C_Spell.GetSpellName
    end)

    after_each(function()
        _G.C_Spell.GetSpellName = original
        _G.FriendlyForeverUIPages = nil
        _G.A_Print = nil
    end)

    -- The row texts the Buffs tab shows now (#408).
    local function rows()
        ns.Options.SelectType("buffs")
        local texts = {}
        for _, row in ipairs(ns.Options.widgets.buffRows) do
            if row.name:IsVisible() then texts[#texts + 1] = row.name:GetText() end
        end
        return texts
    end

    -- #343: the workflow adds the self-buffs' spells (#44) to the
    -- simulator's spell data, so the list covers every paladin buff.
    it("names every paladin buff BuffData lists, self-buffs included, at every one of its ranks (white)", function()
        local paladin = ns.BuffData.CLASSES.PALADIN
        assert.are.equal(11, #paladin)
        assert.are.equal(#paladin, #Pages.BUFF_NAMES)
        local selfBuffs = 0
        for i, buff in ipairs(paladin) do
            assert.are.equal(buff.key, Pages.BUFF_NAMES[i].key)
            assert.are.equal(buff.name, Pages.BUFF_NAMES[i].name)
            assert.are.same(buff.ranks, Pages.BUFF_NAMES[i].ranks, buff.key)
            if buff.selfCast then selfBuffs = selfBuffs + 1 end
        end
        assert.are.equal(8, selfBuffs)
    end)

    -- #160: the simulator names Forever's buffs itself now, so nothing here
    -- answers for it. UnnamedBuff says whether the client does, and the tab
    -- scenarios fail on its message: rows of buff keys would pass every
    -- layout check on text far shorter than a player reads (#158).
    it("says nothing is unnamed when the client names every rank as on Forever (white)", function()
        _G.C_Spell.GetSpellName = function(id)
            for _, buff in ipairs(Pages.BUFF_NAMES) do
                for _, rank in ipairs(buff.ranks) do
                    if rank == id then return buff.name end
                end
            end
        end
        assert.is_nil(Pages.UnnamedBuff())
    end)

    it("shows each row of the Buffs tab with the name the client gives, the longest Blessing of Wisdom (white)", function()
        local names = {}
        for _, buff in ipairs(Pages.BUFF_NAMES) do
            for _, rank in ipairs(buff.ranks) do names[rank] = buff.name end
        end
        _G.C_Spell.GetSpellName = function(id) return names[id] end
        assert.is_nil(Pages.UnnamedBuff())
        local seen = rows()
        assert.are.equal(#ns.BuffData.CLASSES.PALADIN, #seen)
        for i, buff in ipairs(Pages.BUFF_NAMES) do
            assert.are.equal(i .. ". " .. buff.name, seen[i]:match("^(.-) |c") or seen[i])
        end
        assert.are.equal("2. Blessing of Wisdom", seen[2]:match("^(.-) |c") or seen[2])
        -- The self-buffs follow, by name too (#343).
        assert.are.equal("4. Righteous Fury", seen[4]:match("^(.-) |c") or seen[4])
        assert.are.equal("8. Shadow Resistance Aura", seen[8]:match("^(.-) |c") or seen[8])
    end)

    it("names the first rank the client has no name for, or another name, with what it should be (black)", function()
        local names = {}
        for _, buff in ipairs(Pages.BUFF_NAMES) do
            for _, rank in ipairs(buff.ranks) do names[rank] = buff.name end
        end
        _G.C_Spell.GetSpellName = function(id) return names[id] end
        -- Each rank in turn: nothing, the buff key (what the tab showed
        -- before #158), a number, and the name of another buff.
        for _, buff in ipairs(Pages.BUFF_NAMES) do
            for _, rank in ipairs(buff.ranks) do
                local right = names[rank]
                for _, wrong in ipairs({ false, buff.key, 7, "Blessing of Sanctuary" }) do
                    names[rank] = wrong or nil
                    local said = Pages.UnnamedBuff()
                    assert.is_truthy(said, "rank " .. rank .. " named " .. tostring(wrong) .. " passes")
                    assert.is_truthy(said:find("spell " .. rank .. " ", 1, true), said)
                    assert.is_truthy(said:find('not "' .. buff.name .. '"', 1, true), said)
                    if type(wrong) == "string" then
                        assert.is_truthy(said:find('"' .. wrong .. '"', 1, true), said)
                    else
                        assert.is_truthy(said:find("nothing", 1, true), said)
                    end
                end
                names[rank] = right
            end
        end
        assert.is_nil(Pages.UnnamedBuff())
    end)

    it("says a buff is unnamed when the client has no GetSpellName, or it errors, and changes nothing (black)", function()
        _G.C_Spell.GetSpellName = nil
        assert.is_truthy(Pages.UnnamedBuff():find("spell 20217 nothing", 1, true))
        assert.is_nil(_G.C_Spell.GetSpellName)
        local erroring = function() error("no spell data") end
        _G.C_Spell.GetSpellName = erroring
        assert.is_truthy(Pages.UnnamedBuff():find("spell 20217 nothing", 1, true))
        assert.are.equal(erroring, _G.C_Spell.GetSpellName)
    end)

    it("no longer answers for the client: showing a tab leaves its GetSpellName alone (white)", function()
        assert.is_nil(Pages.NameBuffs)
        assert.is_nil(Pages.WithBuffNames)
        Pages.ShowTab("favours")
        assert.are.equal(original, _G.C_Spell.GetSpellName)
    end)

    -- The workflow's staging commands, run as it runs them (comments dropped)
    -- in a scratch folder, and its shoot lines read without comments: the
    -- Favours tab's middle script and its lines' scripts (#491, in place of
    -- the Buff Back tab's lower and middle ones) are written next to the tab
    -- scripts, each of which is left as it was, and their shots are taken in
    -- shoot_all, so at both sizes.
    it("stages the middle and lines scripts beside the tab scripts, leaving each of theirs as it was, and shoots them at both sizes (white and black, #254, #383, #491)", function()
        local workflow = wow.readFile(".github/workflows/ui-sim.yml"):gsub("\n%s*#[^\n]*", "")
        local tabs = workflow:match("\n%s*OPTIONS_TABS: ([^\n]-)%s*\n")
        local loop = workflow:match("\n(%s*for tab in %$OPTIONS_TABS; do\n.-\n%s*done)\n")
        local middle = workflow:match("\n(%s*{ cat uitests/pages%.lua; printf '\\nFriendlyForeverUIPages%.ShowTabMiddle%(\"favours\"%)\\n'; } \\\n%s*> \"%$states/tab%-favours%-middle%.lua\")\n")
        local lineNames = workflow:match("\n%s*FAVOURS_LINES: ([^\n]-)%s*\n")
        local linesLoop = workflow:match("\n(%s*for lines in %$FAVOURS_LINES; do\n.-\n%s*done)\n")
        assert.is_truthy(tabs and loop and middle and lineNames and linesLoop,
            "the tab list, the tab loop, the middle script's command or the lines' list or loop is missing")
        assert.is_falsy(linesLoop:find("shoot", 1, true), "found the shoot loop, not the one writing the scripts")
        local names = {}
        for i, lines in ipairs(Pages.FAVOURS_LINES) do names[i] = lines.name end
        assert.are.equal(table.concat(names, " "), lineNames)
        local dir = os.tmpname()
        os.remove(dir)
        assert.is_true(os.execute("mkdir -p '" .. dir .. "'") == 0)
        local f = assert(io.open(dir .. "/run.sh", "w"))
        f:write("set -eu\nstates='" .. dir .. "/out'\nmkdir -p \"$states\"\nOPTIONS_TABS='" .. tabs .. "'\n"
            .. "FAVOURS_LINES='" .. lineNames .. "'\n" .. loop .. "\n" .. middle .. "\n" .. linesLoop .. "\n")
        f:close()
        local ok = os.execute("bash '" .. dir .. "/run.sh'")
        local pages = wow.readFile("uitests/pages.lua")
        local listed = io.popen("ls '" .. dir .. "/out'"):read("*a")
        local function written(name)
            local file = io.open(dir .. "/out/" .. name)
            local text = file and file:read("*a")
            if file then file:close() end
            return text
        end
        local middleText = written("tab-favours-middle.lua")
        local favoursText = written("tab-favours.lua")
        local linesText = {}
        for _, name in ipairs(names) do linesText[name] = written("favours-lines-" .. name .. ".lua") end
        os.execute("rm -rf '" .. dir .. "'")
        assert.are.equal(0, ok)
        assert.are.equal(#Pages.TABS + 1 + #names, select(2, listed:gsub("[^\n]+", "")), "files written: " .. listed)
        assert.are.equal(pages .. '\nFriendlyForeverUIPages.ShowTabMiddle("favours")\n', middleText)
        assert.are.equal(pages .. '\nFriendlyForeverUIPages.ShowTab("favours")\n', favoursText)
        for _, name in ipairs(names) do
            assert.are.equal(pages .. '\nFriendlyForeverUIPages.ShowFavoursLines("' .. name .. '")\n', linesText[name],
                name)
        end
        -- Inside shoot_all, so both passes (and their suffixes) take them.
        local all = workflow:match("shoot_all%(%) {\n(.-)\n%s*}\n%s*for size in")
        assert.is_truthy(all and all:find('\n%s*shoot options%-favours%-middle %-%-exec%-lua "@/shot%-lua/tab%-favours%-middle%.lua"\n'),
            "the middle shot isn't taken in shoot_all (#383)")
        assert.is_truthy(all:find('\n%s*for lines in $FAVOURS_LINES; do\n%s*shoot "options%-favours%-lines%-$lines" '
            .. '%-%-exec%-lua "@/shot%-lua/favours%-lines%-$lines%.lua"\n', 1), "the lines' shots aren't taken in shoot_all")
    end)

    it("answers no panel to scroll with a message, not a Lua error (black, #254, #383)", function()
        _G.FriendlyForeverOptionsPanel = nil
        assert.is_string(Pages.MIDDLE_ROW)
        local ok, undo, why = pcall(Pages.ScrollToRow, Pages.MIDDLE_ROW)
        assert.is_true(ok)
        assert.is_nil(undo)
        assert.is_truthy(why)
        -- The lines' shots (#491) too.
        local shown
        ok, shown = pcall(Pages.ShowFavoursLines, Pages.FAVOURS_LINES[1].name)
        assert.is_true(ok, tostring(shown))
        assert.is_nil(shown)
    end)

    it("leaves the names in place for the screenshot taken after ShowTab (white)", function()
        Pages.ShowTab("favours")
        assert.are.equal("Blessing of Wisdom", _G.C_Spell.GetSpellName(19742))
    end)
end)

-- The walkthrough's steps the screenshots show (#47), taken again from the
-- Start here page as a player would.
describe("the UI simulator's walkthrough steps", function()
    local ns, Pages, printed

    before_each(function()
        ns = wow.boot({ walkthrough = true })
        printed = {}
        _G.A_Print = function(text) printed[#printed + 1] = text end
        -- The simulator's event call, as the game's would arrive (#362).
        _G.A_Admin = { FireEvent = function(event, ...) wow.fire(event, ...) end }
        dofile("uitests/pages.lua")
        Pages = _G.FriendlyForeverUIPages
    end)

    after_each(function()
        _G.FriendlyForeverUIPages = nil
        _G.A_Print = nil
        _G.A_Admin = nil
    end)

    it("reaches each step by its title, from the Start here page's button or, for What's new, a login (white)", function()
        local whatsNew = 0
        for _, step in ipairs(Pages.WALKTHROUGH_STEPS) do
            local walkthrough = Pages.OpenWalkthrough(step.name)
            assert.are.equal(ns.Walkthrough.Frame(), walkthrough, step.name)
            assert.is_true(walkthrough:IsShown())
            assert.is_truthy(walkthrough.title:GetText():find(step.title, 1, true), step.name)
            assert.is_truthy(step.name:find("^[a-z][a-z-]*$"), step.name)
            assert.are.equal(step.whatsNew == true, ns.Walkthrough.WhatsNew(), step.name)
            if step.whatsNew then
                whatsNew = whatsNew + 1
                assert.are.equal("What's new: " .. step.title, walkthrough.title:GetText())
            end
        end
        assert.are.equal(7, whatsNew,
            "the What's new steps shot: buff requests, the Buffs tab, Favours, each character's own buffs (#508), "
                .. "weapon and food buffs (#548), the resurrect button (#599, #606) and their saving again (#574)")
        -- #599's step opens the Buffs tab at its box, and #574's after it opens nothing.
        assert.are.equal(4242, wow.settings.opened, "the last step shot leaves the main panel open (#599)")
        assert.are.equal(ns.Options.BUFFS_TAB, ns.Options.CurrentType(), "at the Buffs tab (#599)")
    end)

    -- #362: the buff requests step, as a returning player who finished the
    -- walkthrough before it was added sees it after logging in.
    it("shows the buff requests step as What's new to a player who finished version 1, and leaves it seen (white)", function()
        local walkthrough = Pages.OpenWalkthrough("whats-new-requests")
        assert.are.equal("What's new: Buff requests in chat", walkthrough.title:GetText())
        -- Only the steps added since version 1: the requests step is the first.
        assert.are.equal(1, ns.Walkthrough.Step())
        assert.are.equal(#ns.Walkthrough.StepsSince(Pages.WHATS_NEW_SEEN), ns.Walkthrough.Count())
        for _, info in ipairs(ns.Walkthrough.STEPS) do
            if info.title == "Buff requests in chat" then
                assert.are.equal(Pages.WHATS_NEW_SEEN + 1, info.since, "the step's version moved")
            end
        end
        Pages.SkipWalkthrough()
        assert.are.equal(ns.Config.WALKTHROUGH_VERSION, ns.db.walkthrough.seen)
        assert.is_false(walkthrough:IsShown())
    end)

    -- #408: the Buffs tab step, as a returning player whose buff rules wait
    -- for the keep-or-reset choice sees it; the scenario puts the choice back.
    it("shows the Buffs tab step with its choice offered, and puts the saved choice back (white)", function()
        ns.db.buffBack.whoChoice = "new"
        local walkthrough = Pages.OpenWalkthrough("whats-new-buffs")
        assert.are.equal("What's new: Your buffs have a tab of their own", walkthrough.title:GetText())
        assert.are.equal("pending", ns.BuffRules.Choice())
        assert.is_true(walkthrough.keep:IsShown() and walkthrough.new:IsShown())
        Pages.SkipWalkthrough()
        Pages.PutBackChoice()
        assert.are.equal("new", ns.db.buffBack.whoChoice)
        -- A choice made while it was shown stays made.
        ns.db.buffBack.whoChoice = "new"
        walkthrough = Pages.OpenWalkthrough("whats-new-buffs")
        walkthrough.keep:Click()
        Pages.PutBackChoice()
        assert.are.equal("kept", ns.db.buffBack.whoChoice)
    end)

    it("fails loudly, rather than shoot the wrong step, when the simulator can't fire the login (black)", function()
        _G.A_Admin = nil
        assert.has_error(function() Pages.OpenWalkthrough("whats-new-requests") end, "the simulator has no A_Admin.FireEvent")
    end)

    -- The simulated client has no child lists, layout or ranges: this gives
    -- the options panel a scroll frame holding the real "Show the button in
    -- capital cities" check box (the middle shot's row on the Favours tab,
    -- #491), 700 px down a 2000 px child, in a 600 px view.
    local function Layout()
        local scroll = ns.Options.widgets.scroll
        local content = ns.Options.widgets.content
        local row = ns.Options.widgets.showInCities
        scroll.scrollRange = 1500
        scroll.GetHeight = function() return 600 end
        scroll.GetScrollChild = function() return content end
        content.GetHeight = function() return 2000 end
        content.GetTop = function() return 1000 end
        content.GetChildren = function() return row end
        content.GetRegions = function() return end
        row.GetTop = function() return 1000 - 700 end
        _G.FriendlyForeverOptionsPanel.GetChildren = function() return scroll end
        return scroll, row
    end

    it("scrolls the Favours tab to its middle row, and the undo puts the scroll back (white, #254, #491)", function()
        ns.Options.OpenTab(ns.Options.FAVOURS_TAB)
        local scroll = Layout()
        scroll:SetVerticalScroll(40)
        local undo = Pages.ScrollToRow(Pages.MIDDLE_ROW)
        assert.are.equal(700 - 12, scroll:GetVerticalScroll())
        undo()
        assert.are.equal(40, scroll:GetVerticalScroll())
    end)

    it("doesn't scroll again on the next frame once the scroll was put back (white, #254)", function()
        ns.Options.OpenTab(ns.Options.FAVOURS_TAB)
        local scroll = Layout()
        local later = {}
        _G.C_Timer = { After = function(_, fn) later[#later + 1] = fn end }
        scroll:SetVerticalScroll(40)
        local undo = Pages.ScrollToRow(Pages.MIDDLE_ROW)
        undo()
        for _, fn in ipairs(later) do fn() end
        assert.are.equal(#later > 0, true, "the frame-later scroll was queued")
        assert.are.equal(40, scroll:GetVerticalScroll())
    end)

    it("keeps the offset inside the child less the view, and inside the range (black, #254)", function()
        ns.Options.OpenTab(ns.Options.FAVOURS_TAB)
        local scroll, row = Layout()
        row.GetTop = function() return 1000 - 1900 end
        Pages.ScrollToRow(Pages.MIDDLE_ROW)
        assert.are.equal(1400, scroll:GetVerticalScroll(), "the child's 2000 less the view's 600")
        scroll.scrollRange = 900
        Pages.ScrollToRow(Pages.MIDDLE_ROW)
        assert.are.equal(900, scroll:GetVerticalScroll(), "the range, where it is smaller")
    end)

    it("names no row it can't find, with a message and no Lua error (black, #254)", function()
        ns.Options.OpenTab(ns.Options.FAVOURS_TAB)
        Layout()
        local ok, undo, why = pcall(Pages.ScrollToRow, "No such row")
        assert.is_true(ok)
        assert.is_nil(undo)
        assert.is_truthy(why)
        assert.are.equal(why, printed[#printed])
    end)

    -- #383, #491: the middle shot starts at the buff button's first row on the
    -- Favours tab, below the first view's rows (passers-by, #493), not at any
    -- row above it.
    it("scrolls the Favours tab to the buff button's rows for the middle shot, past the first view's rows (white, #383, #491)", function()
        ns.Options.OpenTab(ns.Options.FAVOURS_TAB)
        local scroll = Layout()
        local content = ns.Options.widgets.content
        local middleRow, firstViewRow = ns.Options.widgets.showInCities, ns.Options.widgets.passersBy
        assert.is_truthy(middleRow.label:GetText():find(Pages.MIDDLE_ROW, 1, true) == 1, middleRow.label:GetText())
        firstViewRow.GetTop = function() return 1000 - 400 end
        content.GetChildren = function() return firstViewRow, middleRow end
        local undo = Pages.ShowTabMiddle("favours")
        assert.is_function(undo)
        assert.are.equal(700 - 12, scroll:GetVerticalScroll())
        undo()
        assert.are.equal(0, scroll:GetVerticalScroll(), "put back")
    end)

    it("answers a tab with no middle row with a message, not a Lua error, for the middle shot (black, #383)", function()
        ns.Options.OpenTab(ns.Options.FAVOURS_TAB)
        Layout()
        local content = ns.Options.widgets.content
        local other = ns.Options.widgets.buffRequests
        content.GetChildren = function() return other end
        local ok, undo, why = pcall(Pages.ShowTabMiddle, "favours")
        assert.is_true(ok)
        assert.is_nil(undo)
        assert.are.equal("the options panel has no row \"Show the button in capital cities\" to scroll to", why)
        assert.are.equal(why, printed[#printed])
    end)

    it("shows the middle Favours tab from the tab's own script, with the buffs named (white, #254, #491)", function()
        ns.Options.OpenTab(ns.Options.FAVOURS_TAB)
        local scroll = Layout()
        local undo = Pages.ShowTabMiddle("favours")
        assert.is_function(undo)
        assert.are.equal(700 - 12, scroll:GetVerticalScroll())
        assert.are.equal("Blessing of Wisdom", _G.C_Spell.GetSpellName(19742))
    end)

    it("skips the walkthrough a new install opened, by its button, before showing a page or tab", function()
        assert.is_true(ns.Walkthrough.Frame():IsShown())
        assert.is_false(ns.db.enabled)
        Pages.Open("general")
        assert.is_false(ns.Walkthrough.Frame():IsShown())
        assert.is_true(ns.db.enabled, "skipping a first run turns the addon on, as for a player")
        ns.Walkthrough.Start()
        Pages.OpenTab("favours")
        assert.is_false(ns.Walkthrough.Frame():IsShown())
        assert.are.same({ seen = ns.Config.WALKTHROUGH_VERSION, firstRun = false }, ns.db.walkthrough)
        assert.are.equal(ns.Options.StartPage(), Pages.Open("start"))
    end)

    it("answers a step name it doesn't know with a message, not a Lua error (black)", function()
        for _, name in ipairs({ "", "Welcome", "welcome ", 3, true, { "welcome" } }) do
            local ok, opened, why = pcall(Pages.OpenWalkthrough, name)
            assert.is_true(ok, tostring(opened))
            assert.is_nil(opened)
            assert.are.equal("no walkthrough step called " .. tostring(name), why)
            assert.are.equal(why, printed[#printed])
        end
        assert.is_true(pcall(Pages.ShowWalkthrough, nil))
        assert.are.equal("no walkthrough step called nil", printed[#printed])
    end)

    it("has the screenshot job shoot every step, each named after it, from its own script (white)", function()
        local workflow = wow.readFile(".github/workflows/ui-sim.yml")
        local names = {}
        for i, step in ipairs(Pages.WALKTHROUGH_STEPS) do names[i] = step.name end
        local steps = workflow:match("\n%s*WALKTHROUGH_STEPS: ([^\n]-)%s*\n")
        assert.are.equal(table.concat(names, " "), steps)
        assert.is_truthy(workflow:find('for step in $WALKTHROUGH_STEPS; do\n%s*shoot "walkthrough%-$step" '
            .. '%-%-exec%-lua "@/shot%-lua/walkthrough%-$step%.lua"\n'))
        assert.is_truthy(workflow:find("\n%s*for page in general ledger start weapon guild; do\n"), "Start here's script")
        assert.is_truthy(workflow:find("\n%s*shoot options%-weapon %-%-exec%-lua @/shot%-lua/page%-weapon%.lua\n"),
            "the Weapon buffs page's shot (#45)")
        assert.is_truthy(workflow:find("\n%s*shoot options%-start %-%-exec%-lua @/shot%-lua/page%-start%.lua\n"))
        -- The loop writing each step's script, run as the workflow runs it.
        local loop = workflow:match("\n(%s*for step in %$WALKTHROUGH_STEPS; do\n.-\n%s*done)\n")
        assert.is_falsy(loop:find("shoot", 1, true), "found the shoot loop, not the one writing the scripts")
        local dir = os.tmpname()
        os.remove(dir)
        assert.is_true(os.execute("mkdir -p '" .. dir .. "'") == 0)
        local script = dir .. "/run.sh"
        local f = assert(io.open(script, "w"))
        f:write("set -eu\nstates='" .. dir .. "/out'\nmkdir -p \"$states\"\nWALKTHROUGH_STEPS='" .. steps .. "'\n"
            .. loop .. "\n")
        f:close()
        local ok = os.execute("bash '" .. script .. "'")
        local pages = wow.readFile("uitests/pages.lua")
        local written = {}
        for _, name in ipairs(names) do
            local file = io.open(dir .. "/out/walkthrough-" .. name .. ".lua")
            written[name] = file and file:read("*a")
            if file then file:close() end
        end
        local listed = io.popen("ls '" .. dir .. "/out'"):read("*a")
        os.execute("rm -rf '" .. dir .. "'")
        assert.are.equal(0, ok)
        assert.are.equal(#names, select(2, listed:gsub("\n", "")), "scripts written: " .. listed)
        for _, name in ipairs(names) do
            assert.are.equal(pages .. '\nFriendlyForeverUIPages.ShowWalkthrough("' .. name .. '")\n', written[name])
        end
    end)
end)

-- #160: the simulator's Forever profile prints the game's "Interface action
-- failed because of an AddOn" line in the shots that open the main panel.
-- pages.lua says who was blamed: the two events the client fires, and the
-- callers of Blizzard's own function for the line, which fires neither.
describe("the UI simulator's blocked-action report (#160)", function()
    local Pages, printed, shown

    before_each(function()
        wow.boot()
        printed, shown = {}, {}
        _G.A_Print = function(text) printed[#printed + 1] = text end
        _G.DisplayInterfaceActionBlockedMessage = function(...) shown[#shown + 1] = select("#", ...) end
        _G.debugstack = function(start, top, bottom)
            return ("first caller %d %d %d\nsecond caller\r\n\n"):format(start, top, bottom)
        end
    end)

    after_each(function()
        _G.FriendlyForeverUIPages = nil
        _G.A_Print = nil
        _G.DisplayInterfaceActionBlockedMessage = nil
        _G.debugstack = nil
    end)

    local function load()
        dofile("uitests/pages.lua")
        Pages = _G.FriendlyForeverUIPages
    end

    it("records each blocked or forbidden action in order, counts repeats and prints a new one once (white)", function()
        load()
        wow.fire("ADDON_ACTION_BLOCKED", "FriendlyForever", "Button:Show()")
        wow.fire("ADDON_ACTION_FORBIDDEN", "OtherAddon", "CastSpellByName()")
        wow.fire("ADDON_ACTION_BLOCKED", "FriendlyForever", "Button:Show()")
        assert.are.same({ "ADDON_ACTION_BLOCKED FriendlyForever Button:Show()",
            "ADDON_ACTION_FORBIDDEN OtherAddon CastSpellByName()" }, Pages.blocked.order)
        assert.are.equal(2, Pages.blocked.count["ADDON_ACTION_BLOCKED FriendlyForever Button:Show()"])
        assert.are.equal(1, Pages.blocked.count["ADDON_ACTION_FORBIDDEN OtherAddon CastSpellByName()"])
        assert.are.same({ "FACT sim blocked action, as it happens: ADDON_ACTION_BLOCKED FriendlyForever Button:Show()",
            "FACT sim blocked action, as it happens: ADDON_ACTION_FORBIDDEN OtherAddon CastSpellByName()" }, printed)
    end)

    it("records nothing while nothing is blocked (black)", function()
        load()
        wow.fire("PLAYER_REGEN_DISABLED")
        assert.are.same({}, Pages.blocked.order)
        assert.are.same({}, Pages.blockedMessage)
        assert.are.same({}, printed)
    end)

    it("prints who called the client's chat line, from the caller up, and still shows the line (white)", function()
        local original = _G.DisplayInterfaceActionBlockedMessage
        load()
        assert.are_not.equal(original, _G.DisplayInterfaceActionBlockedMessage)
        _G.DisplayInterfaceActionBlockedMessage("one", "two")
        assert.are.same({ 2 }, shown, "the client's function ran once, with what it was given")
        assert.are.same({ "first caller 2 12 0", "second caller" }, Pages.blockedMessage)
        assert.are.same({ "FACT sim the blocked-action chat line, called from: first caller 2 12 0",
            "FACT sim the blocked-action chat line, called from: second caller" }, printed)
    end)

    it("puts the client's function back before running it, so only the first call is reported (white)", function()
        local original = _G.DisplayInterfaceActionBlockedMessage
        load()
        _G.DisplayInterfaceActionBlockedMessage()
        assert.are.equal(original, _G.DisplayInterfaceActionBlockedMessage)
        _G.DisplayInterfaceActionBlockedMessage()
        assert.are.same({ 0, 0 }, shown)
        assert.are.equal(2, #Pages.blockedMessage)
    end)

    it("keeps a replacement the client's function makes of itself, as Blizzard's does (white)", function()
        local quiet = function() end
        _G.DisplayInterfaceActionBlockedMessage = function()
            shown[#shown + 1] = 0
            _G.DisplayInterfaceActionBlockedMessage = quiet
        end
        load()
        _G.DisplayInterfaceActionBlockedMessage()
        assert.are.equal(quiet, _G.DisplayInterfaceActionBlockedMessage)
        assert.are.same({ 0 }, shown)
    end)

    it("says so when the client gives no call stack, and still shows the line (black)", function()
        for _, broken in ipairs({ false, function() error("no stack") end, function() return "" end, function() return 7 end }) do
            printed, shown = {}, {}
            _G.DisplayInterfaceActionBlockedMessage = function() shown[#shown + 1] = 0 end
            _G.debugstack = broken or nil
            load()
            _G.DisplayInterfaceActionBlockedMessage()
            assert.are.same({ "(the client gave no call stack)" }, Pages.blockedMessage)
            assert.are.same({ 0 }, shown)
        end
    end)

    it("loads where the client has no such function, and reports no caller (black)", function()
        _G.DisplayInterfaceActionBlockedMessage = nil
        load()
        assert.is_nil(_G.DisplayInterfaceActionBlockedMessage)
        assert.are.same({}, Pages.blockedMessage)
    end)
end)

-- The Guild page's shots (#496): the guild the fixture sets up, through the
-- addon's own handlers, in each view, and put back after.
describe("the UI simulator's Guild page (#496)", function()
    local ns, Pages

    before_each(function()
        ns = wow.boot()
        _G.A_Print = function() end
        _G.A_Admin = { FireEvent = function(event, ...) wow.fire(event, ...) end }
        dofile("uitests/pages.lua")
        Pages = _G.FriendlyForeverUIPages
    end)

    after_each(function()
        _G.FriendlyForeverUIPages = nil
        _G.A_Print = nil
        _G.A_Admin = nil
    end)

    local function Shown(rows)
        local n = 0
        for _, row in ipairs(rows) do if row:IsShown() then n = n + 1 end end
        return n
    end

    it("shows the guild master's view: the ranks, the limits, more lines and guildmates than a page, the vetoes (white)",
        function()
            local undo = Pages.FillGuild("leader")
            local page = Pages.Open("guild")
            assert.is_true(page:IsVisible())
            assert.are.equal("master", ns.GuildPanel.Role())
            local f = ns.GuildPanel.frames
            assert.are.equal(Pages.GUILD_RANKS[2], f.ranks[1].label:GetText())
            assert.is_true(f.ranks[1]:GetChecked())
            assert.is_false(f.ask:IsShown())
            assert.are.equal("3", f.greeters.value:GetText())
            assert.are.equal("2", f.welcomes.value:GetText())
            assert.are.equal(ns.GuildPanel.ROWS, Shown(f.lines))
            assert.is_true(f.linesPager:IsShown())
            assert.are.equal("1 to 8 of " .. Pages.GUILD_LINES, f.linesPager.count:GetText())
            -- The newest line is the custom one, with the words guild chat showed.
            assert.truthy(f.lines[1].words:GetText():find(Pages.GUILD_CUSTOM_WORDS:sub(1, 40), 1, true))
            assert.are.equal("Undo", f.lines[1].button:GetText())
            assert.are.equal(ns.GuildPanel.ROWS, Shown(f.mates))
            assert.truthy(f.matesCount:GetText():find(tostring(Pages.GUILD_MATES), 1, true))
            assert.are.equal(4, Shown(f.vetoes))
            undo()
        end)

    it("asks the guild master on a first look, and shows a member everything read-only with no lines (white)", function()
        Pages.FillGuild("ask")
        Pages.Open("guild")
        local f, w = ns.GuildPanel.frames, ns.Options.widgets.guild
        assert.is_true(f.ask:IsShown())
        assert.is_true(w.onlyMe:IsShown())
        Pages.FillGuild("member")
        Pages.Open("guild")
        assert.are.equal("member", ns.GuildPanel.Role())
        assert.is_false(f.ask:IsShown())
        assert.is_false(w.greeters.minus:IsEnabled())
        assert.is_false(f.ranks[1]:IsEnabled())
        assert.are.equal(0, Shown(f.lines))
        assert.are.equal(4, Shown(f.vetoes))
        for _, row in ipairs(f.vetoes) do
            if row:IsShown() then assert.is_false(row.button:IsShown()) end
        end
    end)

    it("shows the Guild Login tab's note to a member the guild limits (white)", function()
        -- The shipped lines, as the simulator's new install has them.
        for i, line in ipairs(ns.DefaultMessages.guildLogin) do ns.db.guildLogin.messages[i] = line end
        Pages.ShowGuildTab()
        local note = ns.Options.widgets.guildNote
        assert.is_true(note:IsShown())
        assert.truthy(note:GetText():find("at most 3 greet one login", 1, true), note:GetText())
        assert.truthy(note:GetText():find("vetoed by your guild", 1, true), note:GetText())
    end)

    it("puts the game's guild reads and the saved guild back (white)", function()
        local real = _G.GetGuildRosterInfo
        local key = Pages.GUILD_NAME
        local undo = Pages.FillGuild("leader")
        assert.are_not.equal(real, _G.GetGuildRosterInfo)
        assert.is_truthy(_G.FriendlyForeverDB.guilds[key])
        undo()
        assert.are.equal(real, _G.GetGuildRosterInfo)
        assert.is_nil(_G.FriendlyForeverDB.guilds[key])
        assert.is_nil(ns.GuildPanel.Role() == "master" or nil)
    end)

    -- #536's testing review: versions taken from the clock were thrown away
    -- in the simulator, whose clock may be small or not a whole number.
    for _, clock in ipairs({ 500, 123456.5, 0 }) do
        it("keeps the guild's settings whatever the simulator's clock reads (" .. clock .. ") (black)", function()
            _G.GetServerTime = function() return clock end
            _G.time = function() return clock end
            Pages.FillGuild("leader")
            Pages.Open("guild")
            local f = ns.GuildPanel.frames
            assert.are.equal("3", f.greeters.value:GetText())
            assert.are.equal("2", f.welcomes.value:GetText())
            assert.is_true(f.ranks[1]:GetChecked())
            assert.are.equal(4, #ns.GuildPanel.VetoList())
            assert.are.equal("Undo", f.lines[1].button:GetText())
        end)
    end

    it("fails loudly, rather than shoot a page without them, when the addon refuses a section the fixture set (black)",
        function()
            Pages.GUILD_CUSTOM_TOKEN = "not a token"
            assert.has_error(function() Pages.FillGuild("leader") end,
                "the addon didn't keep the guild's vetoes section the fixture set")
            -- And it put the game's reads back.
            assert.is_false(ns.GuildPanel.Role() == "master")
        end)

    it("scrolls the guild master's page to its lines said recently for their shot (white)", function()
        local content = Pages.ShowGuildLines()
        assert.is_truthy(content)
        assert.are.equal(ns.GuildPanel.Page().content, content)
        local f = ns.GuildPanel.frames
        assert.are.equal(Pages.GUILD_LINES_HEADER, f.linesHeader:GetText())
        assert.is_true(f.lines[1]:IsShown())
        -- And the guild can be put back after, as the scenarios do.
        local real = _G.GetGuildRosterInfo
        Pages.PutBackGuild()
        assert.are_not.equal(real, _G.GetGuildRosterInfo)
        assert.is_nil(_G.FriendlyForeverDB.guilds[Pages.GUILD_NAME])
        assert.has_no.errors(function() Pages.PutBackGuild() end)
    end)

    -- #536's testing review: on a new install the addon is off until its
    -- walkthrough is skipped, and takes no addon message until then.
    it("on a first start, skips the walkthrough before the guild's messages, so the lines shot has lines (white)",
        function()
            ns = wow.boot({ walkthrough = true })
            dofile("uitests/pages.lua")
            Pages = _G.FriendlyForeverUIPages
            assert.is_false(_G.FriendlyForeverDB.enabled == true)
            assert.is_truthy(Pages.ShowGuildLines())
            assert.is_true(_G.FriendlyForeverDB.enabled)
            local f = ns.GuildPanel.frames
            local veto, undo = 0, 0
            for _, row in ipairs(f.lines) do
                if row:IsShown() then
                    if row.button:GetText() == "Veto" then veto = veto + 1 else undo = undo + 1 end
                end
            end
            assert.is_true(veto >= 1)
            assert.is_true(undo >= 1)
            -- The guildmate's check-in arrived: its version is the one it sent.
            local key = Pages.GUILD_NAME
            local mate = _G.FriendlyForeverDB.guilds[key].mates[Pages.guildCheckIn]
            assert.are.equal(Pages.GUILD_CHECK_IN_VERSION, mate.version)
        end)

    -- #536's testing review: the ui-sim scenarios fill the guild in one
    -- session with almost no game time between, and one guildmate's
    -- check-in in every fill was dropped by the fifth (Comm.PEER_BURST), so
    -- the Guild tab scenario failed before its checks. Its fills, in
    -- uitests/scenarios.lua's order: the page as leader, ask and member, the
    -- lines (leader), then the tab (member).
    it("takes every fill the scenarios make in one session, with no time between (black)", function()
        local before = wow.now
        local key = Pages.GUILD_NAME
        local senders = {}
        for step, fill in ipairs({
            function() return Pages.FillGuild("leader") end,
            function() return Pages.FillGuild("ask") end,
            function() return Pages.FillGuild("member") end,
            function() return Pages.ShowGuildLines() end,
            function() return Pages.ShowGuildTab() end,
        }) do
            local ok, err = pcall(fill)
            assert(ok, ("fill %d: %s"):format(step, tostring(err)))
            local mate = _G.FriendlyForeverDB.guilds[key].mates[Pages.guildCheckIn]
            assert.are.equal(Pages.GUILD_CHECK_IN_VERSION, mate.version)
            senders[Pages.guildCheckIn] = (senders[Pages.guildCheckIn] or 0) + 1
            Pages.PutBackGuild()
        end
        assert.are.equal(before, wow.now)
        -- Each fill's check-in came from a guildmate of its own.
        for name, n in pairs(senders) do assert.are.equal(1, n, name) end
    end)

    it("fails loudly when the addon stays off, rather than shoot a page its messages never reached (black)", function()
        ns.db.enabled = false
        assert.has_error(function() Pages.FillGuild("leader") end,
            "the addon is off, so it would take none of the guild's messages")
        assert.is_false(ns.GuildPanel.Role() == "master")
    end)

    it("fails loudly when the guildmate's check-in isn't taken, as a message dropped in the simulator would be (black)",
        function()
            _G.A_Admin = { FireEvent = function(event, ...)
                if event ~= "CHAT_MSG_ADDON" then wow.fire(event, ...) end
            end }
            assert.has_error(function() Pages.FillGuild("member") end,
                "the addon didn't take the guildmate's check-in, so nothing shows it kept the guild's settings")
        end)

    it("fails loudly, rather than shoot an empty page, when the simulator can't fire events (black)", function()
        _G.A_Admin = nil
        assert.has_error(function() Pages.FillGuild("leader") end, "the simulator has no A_Admin.FireEvent")
    end)
end)

describe("the UI simulator's raid assignments window (#497)", function()
    local ns, Pages

    before_each(function()
        ns = wow.boot()
        dofile("uitests/pages.lua")
        Pages = _G.FriendlyForeverUIPages
    end)

    after_each(function()
        _G.FriendlyForeverUIPages = nil
    end)

    it("opens the raid assignments window read only, or filled and enabled as the leader's copy shows it (#497)",
        function()
        local window = Pages.ShowRaidWindow("member")
        assert.are.equal(_G[Pages.RAID_WINDOW], window)
        assert.is_true(window:IsShown())
        assert.is_false(window.save:IsEnabled())
        window:Hide()
        window = Pages.ShowRaidWindow("leader")
        assert.is_true(window.save:IsEnabled())
        for i, row in ipairs(window.rows) do
            assert.is_true(row.box:IsEnabled())
            assert.is_truthy(row.box:GetText():find(" ", 1, true), "line " .. i .. " names a whole name")
        end
        window:Hide()
        -- As a member sees those lines: read only, the pointer over the first.
        window = Pages.ShowRaidWindow("member-hover")
        assert.is_false(window.save:IsEnabled())
        assert.is_false(window.rows[1].box:IsEnabled())
        assert.is_true(_G.GameTooltip:IsShown())
        assert.same({ window.rows[1].box:GetText() }, _G.GameTooltip.lines)
        _G.GameTooltip:Hide()
        -- Only the widgets: the addon keeps no assignments from it.
        assert.are.equal(0, #ns.RaidLead.Items())
        window:Hide()
    end)
end)

-- #561: pages.lua counts the errors the client's error handler gets, the
-- script time limits' by kind and every one by its first line, for the
-- scenarios' last FACT lines, and passes each on to the handler it found.
describe("the UI simulator's error count (#561)", function()
    local installed

    before_each(function()
        wow.boot()
        _G.A_Print = function() end
        installed = nil
        _G.seterrorhandler = function(fn) installed = fn end
        dofile("uitests/pages.lua")
    end)

    after_each(function()
        _G.FriendlyForeverUIPages = nil
        _G.A_Print = nil
        _G.seterrorhandler = nil
    end)

    it("counts each kind of time limit and each error by its first line, and passes every one on (white)", function()
        local Pages = _G.FriendlyForeverUIPages
        assert.is_function(installed)
        installed("Interface/AddOns/X.lua:1: script ran too long\nstack")
        installed("insecure scripts exceeded execution limit for addon FriendlyForever")
        installed("Interface/AddOns/X.lua:1: script ran too long\nother stack")
        installed("attempt to index a nil value")
        assert.are.same({ "script ran too long", "insecure scripts exceeded execution limit for addon FriendlyForever" },
            Pages.scriptLimits.order)
        assert.are.equal(2, Pages.scriptLimits.count["script ran too long"])
        assert.are.same({ "Interface/AddOns/X.lua:1: script ran too long",
            "insecure scripts exceeded execution limit for addon FriendlyForever", "attempt to index a nil value" },
            Pages.errors.order)
        assert.are.equal(2, Pages.errors.count["Interface/AddOns/X.lua:1: script ran too long"])
        -- The client's own handler got all four, unchanged.
        assert.are.equal(4, #wow.errors)
        assert.are.equal("Interface/AddOns/X.lua:1: script ran too long\nstack", wow.errors[1])
    end)

    it("counts an error that isn't a string by its text, and shortens a long first line (black)", function()
        local Pages = _G.FriendlyForeverUIPages
        installed({})
        installed(string.rep("x", 300))
        assert.are.equal(2, #Pages.errors.order)
        assert.are.equal(200, #Pages.errors.order[2])
        assert.are.equal(0, #Pages.scriptLimits.order)
        assert.are.equal(2, #wow.errors)
    end)
end)

-- #561: at wow-ui-sim f244c42 a text line pinned on both sides keeps the
-- height it measured before its anchors, so the fill measures the pages
-- again (Pages.Remeasure) wherever they open, the walkthrough's steps and
-- the two shots made by inline Lua before included.
describe("the UI simulator's text measured again (#561)", function()
    local Pages

    before_each(function()
        wow.boot({ walkthrough = true })
        _G.A_Print = function() end
        _G.A_Admin = { FireEvent = function(event, ...) wow.fire(event, ...) end }
        dofile("uitests/pages.lua")
        Pages = _G.FriendlyForeverUIPages
    end)

    after_each(function()
        _G.FriendlyForeverUIPages = nil
        _G.A_Print = nil
        _G.A_Admin = nil
    end)

    it("sets each text line's own text again, then sizes a scrolling page's content again (white)", function()
        local set, fitted = {}, {}
        local function text(value)
            return { GetObjectType = function() return "FontString" end, GetText = function() return value end,
                SetText = function(_, t) set[#set + 1] = t end }
        end
        local art = { GetObjectType = function() return "Texture" end }
        local scroll = { GetObjectType = function() return "ScrollFrame" end,
            GetScript = function(_, name) return name == "OnShow" and function(s) fitted[#fitted + 1] = s end end }
        local content = { GetRegions = function() return text("A note that wraps"), art, text(""), text("Two") end,
            GetParent = function() return scroll end }
        Pages.Remeasure(content)
        assert.are.same({ "A note that wraps", "Two" }, set)
        assert.are.same({ scroll }, fitted)
    end)

    it("sizes nothing again on a page that doesn't scroll, and takes no frame without an error (black)", function()
        local set = {}
        local page = { GetRegions = function()
            return { GetObjectType = function() return "FontString" end, GetText = function() return "Note" end,
                SetText = function(_, t) set[#set + 1] = t end }
        end, GetParent = function() return { GetObjectType = function() return "Frame" end,
            GetScript = function() error("a page that doesn't scroll was sized as one") end } end }
        Pages.Remeasure(page)
        assert.are.same({ "Note" }, set)
        assert.is_true(pcall(Pages.Remeasure, nil))
        assert.is_true(pcall(Pages.Remeasure, {}))
    end)

    it("measures the Weapon and food buffs page and the Favour Ledger themselves, the General page's content (white)",
        function()
        local measured = {}
        Pages.Remeasure = function(frame) measured[#measured + 1] = frame end
        for _, which in ipairs({ "weapon", "ledger" }) do
            local page = Pages.Open(which)
            assert.is_nil(page.content, which .. " has no scrolling content")
            assert.are.equal(page, measured[#measured], which)
        end
        local general = Pages.Open("general")
        assert.is_truthy(general.content)
        assert.are.equal(general.content, measured[#measured])
    end)

    it("measures every options page now shown, and none hidden (white)", function()
        local measured = {}
        local weapon = Pages.Open("weapon")
        local ledger = _G[Pages.LEDGER]
        ledger:Hide()
        assert.is_true(weapon:IsVisible())
        assert.is_false(ledger:IsVisible())
        Pages.Remeasure = function(frame) measured[#measured + 1] = frame end
        Pages.RemeasureShown()
        local got = {}
        for _, frame in ipairs(measured) do got[frame] = true end
        assert.is_true(got[weapon], "the Weapon and food buffs page, shown, isn't measured")
        assert.is_nil(got[ledger], "the Favour Ledger, hidden, is measured")
    end)

    it("measures the main panel's scrolling content while the panel shows, and nothing of it hidden (white, black)",
        function()
        local measured = {}
        Pages.Remeasure = function(frame) measured[#measured + 1] = frame end
        local content, visible = {}, true
        local scroll = { GetScrollChild = function() return content end }
        local other = {}
        local real = _G[Pages.PANEL]
        _G[Pages.PANEL] = { IsVisible = function() return visible end,
            GetChildren = function() return scroll, other end }
        local ok, err = pcall(function()
            Pages.RemeasureShown()
            local got = {}
            for _, frame in ipairs(measured) do got[frame] = (got[frame] or 0) + 1 end
            assert.are.equal(1, got[content], "the panel's scrolling content")
            assert.is_nil(got[other], "a child with no scrolling content")
            assert.is_nil(got[scroll], "the scroll frame itself")
            measured, visible = {}, false
            Pages.RemeasureShown()
            for _, frame in ipairs(measured) do assert.are_not.equal(content, frame, "measured while hidden") end
        end)
        _G[Pages.PANEL] = real
        assert.is_true(ok, tostring(err))
    end)

    it("measures a step's pages again and takes the step again from the one before (white)", function()
        local calls = {}
        Pages.RemeasureShown = function() calls[#calls + 1] = "measure" end
        local walkthrough = _G[Pages.WALKTHROUGH]
        for _, name in ipairs({ "back", "next" }) do
            local button = walkthrough[name]
            local click = button.Click
            button.Click = function(self, ...)
                calls[#calls + 1] = name
                return click(self, ...)
            end
        end
        local reached = Pages.OpenWalkthrough("buff-mode-triggers")
        assert.are.equal(walkthrough, reached)
        assert.is_truthy(reached.title:GetText():find("turns on and off", 1, true))
        assert.are.same({ "measure", "back", "measure", "next", "measure" }, { unpack(calls, #calls - 4) })
    end)

    it("doesn't step back from the first step, where Back is off, but still measures its pages (black)", function()
        local calls = {}
        Pages.RemeasureShown = function() calls[#calls + 1] = "measure" end
        local back = _G[Pages.WALKTHROUGH].back
        local click = back.Click
        back.Click = function(self, ...)
            calls[#calls + 1] = "back"
            return click(self, ...)
        end
        assert.is_truthy(Pages.OpenWalkthrough("welcome"))
        assert.are.same({ "measure" }, calls)
    end)

    it("shows the Favours tab with thank-with both, and the General page as a new install has it, for their shots (white)",
        function()
        local opened
        Pages.OpenTab = function(name)
            opened = name
            return {}
        end
        Pages.ShowFavoursThankBoth()
        assert.are.equal("favours", opened)
        assert.are.equal("both", _G.FriendlyForeverDB.buff.thankStyle)
        Pages.ShowGeneralNew()
        assert.are.equal(_G[Pages.GENERAL].category:GetID(), wow.settings.opened)
        assert.is_true(_G[Pages.GENERAL]:IsShown())
        -- Both shots are made from pages.lua, so their text is measured again.
        local workflow = wow.readFile(".github/workflows/ui-sim.yml")
        assert.is_truthy(workflow:find("printf '\\nFriendlyForeverUIPages.ShowFavoursThankBoth()\\n'; } \\\n"
            .. '            > "$states/tab-favours-both.lua"', 1, true))
        assert.is_truthy(workflow:find("printf '\\nFriendlyForeverUIPages.ShowGeneralNew()\\n'; } \\\n"
            .. '            > "$states/page-general-new.lua"', 1, true))
        assert.is_truthy(workflow:find("\n%s*shoot options%-buff %-%-exec%-lua @/shot%-lua/tab%-favours%-both%.lua\n"))
        assert.is_truthy(workflow:find("\n%s*shoot general %-%-exec%-lua @/shot%-lua/page%-general%-new%.lua\n"))
    end)
end)
