-- Spec: #550, #574, #599
-- An alt that hasn't seen the walkthrough's step about each character's own
-- settings (#508) gets it in a What's new run too (#550): the walkthrough's
-- saved state is the account's, the step's is the character's. After an
-- update that adds a step, such a character sees the new step(s) and "Each
-- character's own buffs" in one run, at that login, in step order, with the
-- welcome's chat line once. Finishing or skipping marks both seen. No
-- setting changes.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local ns

-- The game's characters for these specs, written out here.
local CHARS = {
    Ann = { name = "Ann", surname = "Vale" },
    Bo = { name = "Bo", surname = "Reed" },
    Cy = { name = "Cy", surname = "Dunn" },
    Di = { name = "Di", surname = "Moss" },
    Ed = { name = "Ed", surname = "Rowe" },
    Fi = { name = "Fi", surname = "Lake" },
}
local NAMES = { "Ann", "Bo", "Cy", "Di", "Ed", "Fi" }
local function key(who) return CHARS[who].name .. "-" .. CHARS[who].surname end

-- What the player sees, written out here rather than read from the addon.
local CHARACTER = "Each character's own buffs"
local WELCOME_TEXT = "This character's weapon buffs are its own"   -- the step as the welcome shows it
local NOW_TEXT = "Weapon buffs are now set for each character"      -- the step as 1.5.2's What's new
local WELCOME_LINE = "the walkthrough shows where"                  -- the welcome's chat line
local WHATS_NEW_LINE = "what's new in Friendly Forever"

local V0 = wow.boot().Config.WALKTHROUGH_VERSION -- the shipped walkthrough version

-- A later release's code: the walkthrough at `version`, with one new step
-- for each version above V0, spliced in before "That's it" (as the
-- walkthrough's own spec does). Used as opts.afterLoad.
local function release(version)
    return function(loaded)
        local steps = loaded.Walkthrough.STEPS
        local closing = table.remove(steps)
        for v = V0 + 1, version do
            steps[#steps + 1] = { since = v, title = "New " .. v, text = function() return "text " .. v end }
        end
        steps[#steps + 1] = closing
        loaded.Config.WALKTHROUGH_VERSION = version
    end
end

-- Log in as one of CHARS with the saved settings db, at walkthrough
-- version `version` (V0 unless given), with the walkthrough and the
-- character's welcome as the game has them.
local function login(who, db, version, opts)
    local c = CHARS[who]
    ns = wow.boot({ db = db, walkthrough = true, welcome = true,
        afterLoad = version and version ~= V0 and release(version) or nil,
        before = function(state)
            state.units.player = { name = c.name, surname = c.surname, id = c.name .. "-" .. c.surname,
                isPlayer = true, level = 60 }
            if opts and opts.inCombat then state.inCombat = true end
            if opts and opts.nameUnread then state.units.player.nameLoading = true end
        end })
    return ns
end

local function logout()
    wow.fire("PLAYER_LOGOUT")
    return _G.FriendlyForeverDB
end

local function tour() return ns.Walkthrough.Frame() end

-- How many chat lines said fragment.
local function said(fragment)
    local n = 0
    for _, line in ipairs(wow.printed) do
        if line:find(fragment, 1, true) then n = n + 1 end
    end
    return n
end

-- The titles of the run shown, in order, and each step's text, stepping
-- to its end with Next. Leaves it finished.
local function finish()
    local titles, texts = {}, {}
    while ns.Walkthrough.Step() do
        titles[#titles + 1] = tour().title:GetText()
        texts[#texts + 1] = tour().stepText:GetText()
        wow.run(tour().next, "OnClick")
    end
    return titles, texts
end

-- The titles of the run shown, by stepping through with Next and back with
-- Back, then skipping it from its first step (the window's close button,
-- which skips as the Skip button does).
local function skip()
    local titles = {}
    while true do
        titles[#titles + 1] = tour().title:GetText()
        if ns.Walkthrough.Step() == ns.Walkthrough.Count() then break end
        wow.run(tour().next, "OnClick")
    end
    while ns.Walkthrough.Step() > 1 do wow.run(tour().back, "OnClick") end
    wow.run(tour().CloseButton, "OnClick")
    return titles
end

local function count(list, value)
    local n = 0
    for _, v in ipairs(list) do if v == value then n = n + 1 end end
    return n
end

local function copy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do out[k] = copy(v) end
    return out
end

-- The saved settings, less the walkthrough's own state, the ledger (not a
-- setting, Config.lua) and each character's welcomed mark (walkthrough
-- state, #508).
local function settings(db)
    local out = {}
    for k, v in pairs(db) do
        if k ~= "walkthrough" and k ~= "ledger" then out[k] = copy(v) end
    end
    if type(out.characters) == "table" then
        for _, record in pairs(out.characters) do
            if type(record) == "table" then record.welcomed = nil end
        end
    end
    return out
end

-- An account whose first character, Ann, finished the walkthrough and her
-- welcome at version V0. Returns the saved file at logout.
local function account()
    login("Ann", { enabled = true, walkthrough = { seen = V0, firstRun = false } })
    assert.are.same({ CHARACTER }, finish(), "Ann's own welcome")
    return logout()
end

describe("An unwelcomed alt in a What's new run (#550)", function()
    describe("white", function()
        it("a character not yet welcomed sees the new step and \"Each character's own buffs\" in one run, in "
            .. "step order, and its chat line once", function()
            local db = account()
            login("Bo", db, V0 + 1)
            assert.is_true(tour():IsShown(), "at this login, not the next")
            assert.are.equal(1, said(WELCOME_LINE), "the welcome's chat line, once")
            assert.are.equal(1, said(WHATS_NEW_LINE))
            assert.are.equal(1, said("1 new step in the walkthrough"), "the new step is the one new")
            local titles, texts = finish()
            assert.are.same({ CHARACTER, "What's new: New " .. (V0 + 1) }, titles, "the walkthrough's order")
            assert.is_truthy(texts[1]:find(WELCOME_TEXT, 1, true), "shown as the welcome shows it: " .. texts[1])
            assert.is_falsy(texts[1]:find(NOW_TEXT, 1, true), "not as new to the account")
            assert.are.equal(1, said(WELCOME_LINE), "said once in all")
        end)

        it("a character not yet welcomed after several releases sees each new step and its own, once", function()
            local db = account()
            db.walkthrough = { seen = V0 - 1, firstRun = false } -- the account last finished the version before
            login("Bo", db, V0 + 2)
            local titles = finish()
            assert.are.equal(1, count(titles, CHARACTER))
            assert.are.equal(V0 + 2 - (V0 - 1), #titles - 1, "every step since, and the character's")
            assert.are.equal(CHARACTER, titles[1], "the oldest first: it was added before every new one")
            -- The newest step, then the steps for players updating (#574) added
            -- since the account's version, which come last (none once a later
            -- release, #599's, has moved the version past them).
            local updates = {}
            for _, step in ipairs(ns.Walkthrough.UPDATE_STEPS) do
                if step.since > V0 - 1 then updates[#updates + 1] = step end
            end
            assert.are.equal("What's new: New " .. (V0 + 2), titles[#titles - #updates])
            for i, step in ipairs(updates) do
                assert.are.equal("What's new: " .. step.title, titles[#titles - #updates + i])
            end
            assert.are.equal(1, said(WELCOME_LINE))
        end)

        it("where the step is itself new to the account it is What's new, and shown once", function()
            local db = account()
            db.walkthrough = { seen = 4, firstRun = false } -- before the step about each character's own buffs (5)
            login("Bo", db, V0 + 1)
            assert.are.equal(0, said(WELCOME_LINE), "the run's own line covers it, as before (#550's decision)")
            assert.are.equal(1, said(WHATS_NEW_LINE))
            local titles, texts = finish()
            assert.are.equal(1, count(titles, "What's new: " .. CHARACTER))
            assert.are.equal(0, count(titles, CHARACTER))
            local at
            for i, title in ipairs(titles) do if title == "What's new: " .. CHARACTER then at = i end end
            assert.is_truthy(texts[at]:find(NOW_TEXT, 1, true), texts[at])
        end)

        it("on a shared profile, the step says so as the welcome does, not that weapon buffs are newly reset",
            function()
            login("Bo", { schemaVersion = 8, enabled = true, walkthrough = { seen = V0, firstRun = false },
                buffBack = {}, activeProfile = "Healer",
                charProfiles = { ["Ann-Vale"] = "Healer", ["Bo-Reed"] = "Healer" },
                profiles = { Healer = { schemaVersion = 8 }, Default = { schemaVersion = 8 } } }, V0 + 1)
            assert.are.equal(1, said("this character uses a shared profile's buff settings"))
            local titles, texts = finish()
            assert.are.same({ CHARACTER, "What's new: New " .. (V0 + 1) }, titles)
            assert.is_truthy(texts[1]:find("This character uses the shared profile Healer", 1, true), texts[1])
            assert.is_falsy(texts[1]:find("were reset for every character, this profile's included", 1, true),
                texts[1])
        end)

        it("the replay from Start here after such a run is the whole walkthrough, none of it What's new", function()
            local db = account()
            login("Bo", db, V0 + 1)
            finish()
            wow.run(ns.Options.widgets.start.tour, "OnClick")
            assert.is_false(ns.Walkthrough.WhatsNew())
            local titles, texts = finish()
            assert.are.equal("Welcome to Friendly Forever", titles[1], "from the start")
            assert.are.equal("That's it", titles[#titles], "to the end")
            assert.are.equal(1, count(titles, "New " .. (V0 + 1)))
            for _, title in ipairs(titles) do
                assert.are.equal(nil, title:find("What's new: ", 1, true), title)
            end
            assert.are.equal(1, count(titles, CHARACTER))
            for _, text in ipairs(texts) do assert.is_falsy(text:find(NOW_TEXT, 1, true), text) end
        end)

        it("a character already welcomed sees only the new step, as before, with no welcome line", function()
            local db = account()
            login("Ann", db, V0 + 1)
            assert.are.equal(0, said(WELCOME_LINE))
            assert.are.same({ "What's new: New " .. (V0 + 1) }, finish())
        end)

        it("after finishing, the character is welcomed and neither run comes back at the next login", function()
            local db = account()
            login("Bo", db, V0 + 1)
            finish()
            db = logout()
            assert.is_true(db.characters[key("Bo")].welcomed, "Bo is welcomed")
            assert.are.same({ seen = V0 + 1, firstRun = false }, db.walkthrough)
            login("Bo", db, V0 + 1)
            assert.is_false(tour():IsShown())
            assert.are.equal(0, said(WELCOME_LINE))
            login("Ann", logout(), V0 + 1)
            assert.is_false(tour():IsShown(), "and the account's run is done for Ann too")
        end)

        it("after skipping, the character is welcomed and neither run comes back at the next login", function()
            local db = account()
            login("Bo", db, V0 + 1)
            assert.are.same({ CHARACTER, "What's new: New " .. (V0 + 1) }, skip())
            db = logout()
            assert.is_true(db.characters[key("Bo")].welcomed)
            assert.are.same({ seen = V0 + 1, firstRun = false }, db.walkthrough)
            login("Bo", db, V0 + 1)
            assert.is_false(tour():IsShown())
        end)

        it("closed for a fight, the run comes back whole when it is over, and only then counts", function()
            local db = account()
            login("Bo", db, V0 + 1, { inCombat = true })
            assert.is_false(tour():IsShown())
            assert.are.equal(1, said(WELCOME_LINE))
            wow.leaveCombat()
            assert.are.same({ CHARACTER, "What's new: New " .. (V0 + 1) }, finish())
            assert.is_true(logout().characters[key("Bo")].welcomed)
        end)

        it("logging out mid-run marks nothing: the same run comes back, whole, at the next login", function()
            local db = account()
            login("Bo", db, V0 + 1)
            wow.run(tour().next, "OnClick")
            db = logout()
            assert.is_nil(db.characters[key("Bo")].welcomed)
            assert.are.same({ seen = V0, firstRun = false }, db.walkthrough)
            login("Bo", db, V0 + 1)
            assert.are.same({ CHARACTER, "What's new: New " .. (V0 + 1) }, finish())
        end)

        it("finishing or skipping changes no setting", function()
            for _, close in ipairs({ finish, skip }) do
                local db = account()
                login("Bo", db, V0 + 1)
                local before = settings(_G.FriendlyForeverDB)
                close()
                assert.are.same(before, settings(_G.FriendlyForeverDB))
            end
        end)
    end)

    describe("black", function()
        -- Damaged walkthrough states, as the saved file might hold them: each
        -- is read as never seen, so every step shows once (Config.lua).
        for _, case in ipairs({
            { "a version above the current", { seen = V0 + 5, firstRun = false } },
            { "a version that isn't a number", { seen = "5", firstRun = false } },
            { "a negative version", { seen = -1 } },
            { "a fractional version", { seen = V0 - 0.5 } },
            { "no table", "junk" },
        }) do
            it("a damaged walkthrough state (" .. case[1] .. ") shows the step once, and the run finishes", function()
                local db = account()
                db.walkthrough = case[2]
                login("Bo", db, V0 + 1)
                assert.is_true(tour():IsShown())
                assert.is_false(ns.Walkthrough.WhatsNew(), "the whole walkthrough")
                assert.are.equal(0, said(WELCOME_LINE), "the whole walkthrough has its own chat line")
                local titles = finish()
                assert.are.equal(1, count(titles, CHARACTER))
                assert.is_false(tour():IsShown())
                db = logout()
                assert.are.same({ seen = V0 + 1, firstRun = false }, db.walkthrough)
                assert.is_true(db.characters[key("Bo")].welcomed)
                login("Bo", db, V0 + 1)
                assert.is_false(tour():IsShown(), "it doesn't come back")
            end)
        end

        -- Damaged profile records: one that isn't marked welcomed (or is
        -- marked with something other than true) is not welcomed.
        for _, case in ipairs({
            { "welcomed marked with junk", { welcomed = "yes" } },
            { "a record that isn't a table", 42 },
            { "a record with damaged settings", { settings = "junk", profile = 7, welcomed = 1 } },
        }) do
            it("a damaged profile record (" .. case[1] .. ") shows the step once in the run, and heals", function()
                local db = account()
                db.characters[key("Bo")] = case[2]
                login("Bo", db, V0 + 1)
                local titles = finish()
                assert.are.equal(1, count(titles, CHARACTER))
                assert.are.equal(1, count(titles, "What's new: New " .. (V0 + 1)))
                assert.are.equal(1, said(WELCOME_LINE))
                db = logout()
                assert.is_true(db.characters[key("Bo")].welcomed)
                login("Bo", db, V0 + 1)
                assert.is_false(tour():IsShown())
            end)
        end

        it("a damaged character list shows the step once, and heals", function()
            local db = account()
            db.characters = "junk"
            login("Ann", db, V0 + 1)
            local titles = finish()
            assert.are.equal(1, count(titles, CHARACTER), "Ann is new again, as #508 has it, and sees it once")
            login("Ann", logout(), V0 + 1)
            assert.is_false(tour():IsShown())
        end)

        it("a character whose name can't be read gets the new steps and no welcome, and nothing errors", function()
            local db = account()
            login("Bo", db, V0 + 1, { nameUnread = true })
            assert.are.same({ "What's new: New " .. (V0 + 1) }, finish())
            assert.are.equal(0, said(WELCOME_LINE))
        end)

        it("the step's text read while the walkthrough is closed, after a What's new run, is the welcome's", function()
            local db = account()
            db.walkthrough = { seen = 4, firstRun = false } -- the step is new to the account
            login("Bo", db, V0 + 1)
            finish()
            assert.is_nil(ns.Walkthrough.Step())
            assert.is_false(ns.Walkthrough.StepIsNew(), "no step shown")
            for _, info in ipairs(ns.Walkthrough.STEPS) do
                if info.title == CHARACTER then
                    assert.is_falsy(info.text():find(NOW_TEXT, 1, true))
                end
            end
        end)

        it("started with anything but true or \"character\", it is the whole walkthrough, never What's new", function()
            local db = account()
            login("Ann", db, V0 + 1)
            finish()
            for _, junk in ipairs({ 1, "yes", {}, false }) do
                ns.Walkthrough.Start(junk)
                assert.is_false(ns.Walkthrough.WhatsNew(), tostring(junk))
                local titles = finish()
                assert.are.equal("Welcome to Friendly Forever", titles[1], tostring(junk))
                assert.are.equal(1, count(titles, CHARACTER), tostring(junk))
            end
        end)

        it("the walkthrough state damaged mid-run never shows the step twice", function()
            local db = account()
            login("Bo", db, V0 + 1)
            ns.db.walkthrough = "junk"
            local titles = finish()
            assert.are.equal(1, count(titles, CHARACTER))
            db = logout()
            assert.are.same({ seen = V0 + 1, firstRun = false }, db.walkthrough)
            login("Bo", db, V0 + 1)
            assert.is_false(tour():IsShown())
        end)

        it("Bo's record damaged mid-run is repaired, and the step isn't shown twice", function()
            local db = account()
            login("Bo", db, V0 + 1)
            ns.db.characters[key("Bo")].welcomed = "yes"
            finish()
            db = logout()
            assert.is_true(db.characters[key("Bo")].welcomed)
            login("Bo", db, V0 + 1)
            assert.is_false(tour():IsShown())
        end)
    end)

    describe("red: chaos over releases, characters and logins", function()
        -- How often each path ran, over every seed: each must run.
        -- brought: #550's own case, an unwelcomed character's step brought
        -- along into a What's new run (the account past version 5, behind);
        -- fromOld: a run from version 4, where the step is itself new.
        local reach = { bump = 0, brought = 0, fromOld = 0, alone = 0, newOnly = 0, finished = 0, skipped = 0,
            left = 0, nothing = 0 }

        for _, seed in ipairs({ 1, 7, 52, 550, 2026, 31337 }) do
            it("seed " .. seed .. ": each unwelcomed character sees its step exactly once, every new step shows "
                .. "once at the first login after it, and no setting changes", function()
                random.seed(seed)
                -- The model: what the account and each character have seen,
                -- kept here from what the windows showed, not read from the addon.
                local version = V0
                -- The account finished the shipped walkthrough, or one from
                -- before the step about each character's own buffs (5), for
                -- which that step is new.
                local accountSeen = random.random(4) == 1 and 4 or V0
                local broughtHere = 0           -- this seed's runs of #550's own case
                local welcomedSeen = {}         -- characters who finished or skipped a run with their step
                local shownStep = {}            -- how many finished or skipped runs showed each one its step
                local db = { enabled = true, walkthrough = { seen = accountSeen, firstRun = false } }
                -- Six characters and frequent releases, so characters not yet
                -- welcomed often log in while the account is behind.
                for _ = 1, 16 do
                    if random.random(2) == 1 and version < V0 + 6 then
                        version = version + 1 -- a release that adds a step
                        reach.bump = reach.bump + 1
                    end
                    local who = NAMES[random.random(#NAMES)]
                    login(who, db, version)
                    -- The shipped steps' titles by version (data, not the rule
                    -- under test), and the later releases' own.
                    local titled = {}
                    for _, info in ipairs(ns.Walkthrough.STEPS) do
                        titled[info.since] = titled[info.since] or {}
                        table.insert(titled[info.since], info.title)
                    end
                    -- What should show at this login, from the model alone:
                    -- the character's step brought along when it isn't new,
                    -- then every step added since, What's new.
                    local expected = {}
                    local brought = not welcomedSeen[who] and accountSeen >= 5
                    if brought then expected[#expected + 1] = CHARACTER end
                    for v = accountSeen + 1, version do
                        for _, title in ipairs(titled[v] or {}) do expected[#expected + 1] = "What's new: " .. title end
                    end
                    -- Then the steps for players updating (#574), the last of a run.
                    for _, info in ipairs(ns.Walkthrough.UPDATE_STEPS) do
                        if info.since > accountSeen and info.since <= version then
                            expected[#expected + 1] = "What's new: " .. info.title
                        end
                    end
                    local behind = accountSeen < version
                    if behind and accountSeen < 5 then reach.fromOld = reach.fromOld + 1 end
                    if brought and behind then
                        reach.brought = reach.brought + 1
                        broughtHere = broughtHere + 1
                    end
                    local welcomeLine = brought or (not welcomedSeen[who] and not behind)
                    assert.are.equal(welcomeLine and 1 or 0, said(WELCOME_LINE), who .. "'s welcome line")
                    assert.are.equal(behind and 1 or 0, said(WHATS_NEW_LINE))
                    if #expected == 0 then
                        assert.is_false(tour():IsShown(), who .. " has nothing to see")
                        reach.nothing = reach.nothing + 1
                    else
                        assert.is_true(tour():IsShown(), who .. " sees it at this login")
                        if not welcomedSeen[who] and not behind then reach.alone = reach.alone + 1 end
                        if welcomedSeen[who] then reach.newOnly = reach.newOnly + 1 end
                        local before = settings(_G.FriendlyForeverDB)
                        local how = random.random(3)
                        if how == 3 then
                            -- Leaves mid-run: nothing is marked, and it all comes back.
                            if ns.Walkthrough.Count() > 1 then wow.run(tour().next, "OnClick") end
                            reach.left = reach.left + 1
                        else
                            local titles = how == 1 and finish() or skip()
                            reach[how == 1 and "finished" or "skipped"] = reach[how == 1 and "finished" or "skipped"] + 1
                            assert.are.same(expected, titles, who .. "'s run")
                            assert.is_false(tour():IsShown())
                            if count(titles, CHARACTER) + count(titles, "What's new: " .. CHARACTER) == 1 then
                                shownStep[who] = (shownStep[who] or 0) + 1
                                welcomedSeen[who] = true
                            end
                            accountSeen = version
                            assert.are.same(before, settings(_G.FriendlyForeverDB), "no setting changed")
                        end
                    end
                    db = logout()
                    -- The saved file agrees with the model.
                    assert.are.same({ seen = accountSeen, firstRun = false }, db.walkthrough)
                    for _, name in ipairs(NAMES) do
                        local record = db.characters[key(name)]
                        assert.are.equal(welcomedSeen[name] == true, type(record) == "table" and record.welcomed == true,
                            name .. "'s welcomed mark")
                    end
                end
                for name, n in pairs(shownStep) do
                    assert.are.equal(1, n, name .. " saw the step exactly once")
                end
                assert.is_true(broughtHere > 0, "this seed reached a step brought along into a What's new run")
            end)
        end

        it("every path ran", function()
            for path, n in pairs(reach) do
                assert.is_true(n > 0, path .. " never ran")
            end
        end)
    end)
end)
