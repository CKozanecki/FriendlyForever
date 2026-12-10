-- Spec: #548, #599, #606
-- Weapon and food buffs graduate from experimental: no player-facing text
-- calls them experimental (raid assignments still do), they stay off, and
-- one What's new step, seen once, has a button to their page.
local wow = require("spec.support.wow")

local STEP = "Weapon and food buffs are here to stay"

local function stepIndex(ns)
    for i, step in ipairs(ns.Walkthrough.STEPS) do
        if step.title == STEP then return i end
    end
    error("no such step")
end

local function allText(frame, out)
    out = out or {}
    if frame.GetText then out[#out + 1] = tostring(frame:GetText() or "") end
    if frame.GetChildren then
        for _, child in ipairs({ frame:GetChildren() }) do allText(child, out) end
    end
    return out
end

describe("Weapon and food buffs after they graduate (#548)", function()
    describe("the step (white)", function()
        it("shows once after updating from 1.7.0 (walkthrough version 5), and not again", function()
            local ns = wow.boot({ walkthrough = true, db = { enabled = true, walkthrough = { seen = 5, firstRun = false } } })
            local tour = ns.Walkthrough.Frame()
            assert.is_true(tour:IsShown())
            assert.is_true(ns.Walkthrough.WhatsNew())
            assert.are.equal("What's new: " .. STEP, tour.title:GetText())
            assert.matches("no longer experimental", tour.stepText:GetText())
            assert.matches("Well Fed", tour.stepText:GetText())
            assert.matches("5%% more experience", tour.stepText:GetText())
            assert.matches("always needs a click", tour.stepText:GetText())
            assert.is_true(tour.action:IsShown())
            assert.are.equal(270, tour.height, "taller, for the button's row of its own")
            wow.run(tour.skip, "OnClick")
            assert.are.equal(ns.Config.WALKTHROUGH_VERSION, ns.db.walkthrough.seen)
            -- The next login shows nothing.
            local again = wow.boot({ walkthrough = true, db = ns.db })
            assert.is_false(again.Walkthrough.Frame():IsShown())
        end)

        it("its button opens the Weapon and food buffs page", function()
            local ns = wow.boot({ walkthrough = true, db = { enabled = true, walkthrough = { seen = 5, firstRun = false } } })
            local tour = ns.Walkthrough.Frame()
            wow.settings.opened = nil
            wow.run(tour.action, "OnClick")
            local weapon = select(3, ns.Options.Pages())
            assert.are.equal(weapon.category:GetID(), wow.settings.opened)
            assert.are.equal("Open the Weapon and food buffs page", tour.action:GetText())
        end)

        it("is in a new install's first-run walkthrough, before the closing step", function()
            local ns = wow.boot({ walkthrough = true })
            -- Later steps come after it (#599), and the closing step last.
            assert.is_true(stepIndex(ns) < #ns.Walkthrough.STEPS)
            assert.are.equal("That's it", ns.Walkthrough.STEPS[#ns.Walkthrough.STEPS].title)
            local tour = ns.Walkthrough.Frame()
            local found = false
            while ns.Walkthrough.Step() do
                if tour.title:GetText() == STEP then found = true end
                wow.run(tour.next, "OnClick")
            end
            assert.is_true(found)
        end)

        it("only the step's own window shows the button", function()
            local ns = wow.boot({ walkthrough = true })
            local tour = ns.Walkthrough.Frame()
            assert.is_false(tour.action:IsShown())
            local index = stepIndex(ns)
            while ns.Walkthrough.Step() < index do wow.run(tour.next, "OnClick") end
            assert.is_true(tour.action:IsShown())
            assert.are.equal(270, tour.height)
            wow.run(tour.next, "OnClick")
            -- #599's step, next, has a button of its own, with its own words.
            assert.are.equal("Turn on the resurrect button", tour.action:GetText())
            wow.run(tour.next, "OnClick")
            assert.is_false(tour.action:IsShown())
            assert.are.equal(240, tour.height, "back to its height on a step without a button")
        end)
    end)

    describe("nothing changes (black)", function()
        it("weapon and food buffs stay off after the update, and the button and skipping change no setting", function()
            local ns = wow.boot({ walkthrough = true, db = { enabled = true, walkthrough = { seen = 5, firstRun = false } } })
            local tour = ns.Walkthrough.Frame()
            assert.is_false(ns.db.buffBack.weaponBuffs == true)
            assert.is_false(ns.db.buffBack.foodBuffs == true)
            local function settings()
                local copy = ns.Util.DeepCopy(ns.db)
                copy.walkthrough, copy.ledger = nil, nil
                return copy
            end
            local before = settings()
            wow.run(tour.action, "OnClick")
            assert.are.same(before, settings(), "the button changed a setting")
            wow.run(tour.skip, "OnClick")
            assert.are.same(before, settings(), "skipping changed a setting")
            assert.is_false(ns.db.buffBack.weaponBuffs == true)
            assert.is_false(ns.db.buffBack.foodBuffs == true)
        end)
    end)

    describe("the shipped docs (white)", function()
        it("no line of the README or the CurseForge description calls weapon or food buffs experimental; raid assignments still do", function()
            for _, path in ipairs({ "README.md", "docs/curseforge-1.8.md" }) do
                local file = assert(io.open(path, "r"))
                local raid = 0
                for line in file:lines() do
                    local lower = line:lower()
                    if lower:find("experimental", 1, true) then
                        if lower:find("raid", 1, true) and (lower:find("assignment", 1, true)
                            or lower:find("/friendly raid", 1, true)) then
                            raid = raid + 1
                        else
                            assert.is_nil(lower:find("weapon", 1, true) or lower:find("food", 1, true)
                                or lower:find("experimental", 1, true), path .. ": " .. line)
                        end
                    end
                end
                file:close()
                assert.is_true(raid >= 1, path .. " still says raid assignments are experimental")
            end
        end)
    end)

    describe("the shipped strings (white)", function()
        it("no player-facing text calls weapon or food buffs experimental; raid assignments still do", function()
            local ns = wow.boot({ walkthrough = true })
            local texts = {}
            local function add(t) texts[#texts + 1] = tostring(t) end
            add(ns.Options.WEAPON_HELP)
            add(ns.Options.FOOD_HELP)
            for _, step in ipairs(ns.Walkthrough.STEPS) do
                -- The new step itself says they are no longer experimental.
                if step.title ~= STEP then add(step.title) add(step.text()) end
            end
            for _, entry in ipairs(ns.OptionsIndex.SETTINGS) do add(entry.name) add(entry.keywords) end
            local weapon = select(3, ns.Options.Pages())
            for _, t in ipairs(allText(weapon)) do add(t) end
            add(weapon.heading and weapon.heading:GetText())
            for _, t in ipairs(texts) do
                assert.is_nil(t:lower():find("experimental", 1, true), t)
            end
            -- Raid assignments keep the label in /friendly help.
            wow.printed = {}
            _G.SlashCmdList.FRIENDLYFOREVER("help")
            local said = table.concat(wow.printed, "\n")
            assert.matches("/friendly raid [^\n]*%(experimental%)", said)
            for line in said:gmatch("[^\n]+") do
                if not line:find("raid", 1, true) then
                    assert.is_nil(line:lower():find("experimental", 1, true), line)
                end
            end
        end)
    end)
end)
