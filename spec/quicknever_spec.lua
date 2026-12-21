-- Spec: #68, #408, #611
-- Quick Never: Shift+right-click on a group buff puts that member on the
-- buff's Never list; a plain right-click still skips them for 5 minutes.
-- (It lived in the spec of "My Blessings in this raid", removed with the
-- raid coordination in #611.)
local wow = require("spec.support.wow")

local KINGS, MIGHT_1, WISDOM_1 = 20217, 19740, 19742

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

describe("Quick Never: Shift+right-click on a group buff (#68)", function()
    local ns, button

    -- A paladin who knows Kings, Wisdom and Might, in buff mode
    -- (unless opts.buffModeOff).
    local function boot(opts)
        opts = opts or {}
        ns = wow.boot({ before = function(state)
            state.class = opts.class or "PALADIN"
            state.knownSpells = opts.known
                or { [KINGS] = true, [WISDOM_1] = true, [MIGHT_1] = true }
        end })
        button = ns.BuffButton.Frame()
        ns.db.buffBack.buffOrder = { "kings", "might", "wisdom" }
        if not opts.buffModeOff then slash("buffmode on") end
    end

    local function macro() return button:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText) end

    local function armed()
        local text = macro()
        if not text then return nil end
        return text:match("/targetexact ([^\n]+)") .. ": " .. text:match("/cast %[help,nodead%] ([^\n]+)")
    end

    local function tokenOf(id)
        for token, u in pairs(wow.state.units) do
            if u.id == id and token ~= "target" then return token end
        end
    end

    -- Scroll once and let the buff show on whoever it reached.
    local function scroll()
        local before = #wow.casts
        wow.pressKey("MOUSEWHEELUP")
        local cast = wow.casts[before + 1]
        if cast and not cast.failed then
            local u = wow.state.units[tokenOf(cast.target)]
            if u then
                u.auras, u.auraSources = u.auras or {}, u.auraSources or {}
                u.auras[#u.auras + 1] = cast.id
                u.auraSources[#u.auras] = "player"
            end
        end
        return cast
    end

    -- Scroll until nothing's left: "Name Spell" for each cast, in order.
    local function buffAll()
        local given = {}
        for _ = 1, 30 do
            local cast = scroll()
            if not cast then break end
            given[#given + 1] = cast.target .. " " .. cast.spell
        end
        return given
    end

    -- A group of rogues (no Wisdom: they don't use mana) and mages.
    local function group(kind, names, classes)
        wow.setGroup(kind, names)
        local prefix = kind == "raid" and "raid" or "party"
        for i in ipairs(names) do
            local u = wow.state.units[prefix .. i]
            u.class, u.role = (classes or {})[i] or "ROGUE", "DAMAGER"
        end
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.advance(0)
        ns.BuffButton.Refresh()
    end

    before_each(function() boot() end)

    describe("Shift+right-click (quick Never)", function()
        it("puts the shown member on that buff's Never list", function()
            group("party", { "Ann-Vale", "Bo-Lake" })
            wow.press(button, "RightButton", { shift = true })
            -- While pending (#408's review): Keep carries the list over.
            assert.are.equal("Ann Vale won't get Blessing of Kings (Never list; \"Keep my settings\" keeps it).",
                button.result:GetText())
            assert.are.equal("Ann-Vale", ns.db.buffBack.whoGets.kings.never["ann-vale"])
            assert.are.equal("Bo Lake: Blessing of Kings", armed())
            assert.are.same({
                "Bo-Lake Blessing of Kings", "Ann-Vale Blessing of Might",
            }, buffAll(), "only that buff: Ann still gets the next Blessing")
        end)

        it("names the buff it was, though the button moves on to another", function()
            group("party", { "Ann-Vale" })
            wow.press(button, "RightButton", { shift = true })
            -- While pending (#408's review): Keep carries the list over.
            assert.are.equal("Ann Vale won't get Blessing of Kings (Never list; \"Keep my settings\" keeps it).",
                button.result:GetText())
            assert.are.equal("Ann Vale: Blessing of Might", armed())
            wow.state.units.party1.auras = { MIGHT_1 }
            ns.BuffButton.Refresh()
            assert.is_nil(macro())
            ns.BuffRules.SetNames("kings", "never", "")
            ns.BuffButton.Refresh()
            assert.is_nil(macro(), "they wear your Might: Kings would replace it")
            wow.state.units.party1.auras = {}
            ns.BuffRules.SetNames("kings", "never", "Ann Vale")
            ns.BuffButton.Refresh()
            wow.press(button, "RightButton", { shift = true }) -- Might, the last thing shown
            assert.are.same({}, wow.errors, "nothing left to show afterwards")
            assert.is_nil(macro())
        end)

        it("keeps the names already on the list, and shows the new one in the panel", function()
            assert.is_true(ns.BuffRules.SetNames("kings", "never", "Cid Rock"))
            group("party", { "Ann-Vale" })
            wow.press(button, "RightButton", { shift = true })
            assert.are.equal("Ann Vale, Cid Rock", ns.BuffRules.NamesText("kings", "never"))
        end)

        it("isn't undone by a Never box left open in the panel", function()
            group("party", { "Ann-Vale" })
            local w = ns.Options.widgets
            assert.is_true(ns.BuffRules.Choose("new"))
            wow.run(w.tabs.buffs, "OnClick")
            assert.are.equal("kings", w.whoRows[1].key, "the box shown is Kings's")
            wow.run(w.whoRows[1].names, "OnClick")
            assert.is_true(w.who.never:IsVisible())
            w.who.never:SetFocus()
            wow.press(button, "RightButton", { shift = true })
            w.who.never:ClearFocus()
            assert.are.equal("Ann Vale", ns.BuffRules.NamesText("kings", "never", "party"))
            assert.are.equal("Ann Vale", w.who.never:GetText(), "and the box shows it")
        end)

        it("an unreadable Shift key is a plain right-click", function()
            group("party", { "Ann-Vale", "Bo-Lake" })
            local real = _G.IsShiftKeyDown
            _G.IsShiftKeyDown = function() error("no") end
            wow.press(button, "RightButton")
            assert.are.equal("Skipping Ann Vale for 5 minutes.", button.result:GetText())
            _G.IsShiftKeyDown = function() return wow.secret(true) end
            wow.press(button, "RightButton")
            assert.are.equal("Skipping Bo Lake for 5 minutes.", button.result:GetText())
            _G.IsShiftKeyDown = real
            assert.are.equal("", ns.BuffRules.NamesText("kings", "never"))
            assert.are.same({}, wow.errors)
        end)

        it("a plain right-click after a Shift one is plain again", function()
            group("party", { "Ann-Vale", "Bo-Lake" })
            wow.press(button, "RightButton", { shift = true })
            wow.press(button, "RightButton")
            assert.are.equal("Skipping Bo Lake for 5 minutes.", button.result:GetText())
            assert.are.equal("Ann Vale", ns.BuffRules.NamesText("kings", "never"))
        end)

        it("AddName refuses what isn't a name, and leaves the list alone", function()
            assert.are.same({ false, "no name" }, { ns.BuffRules.AddName("kings", "never", nil) })
            assert.are.same({ false, "no name" }, { ns.BuffRules.AddName("kings", "never", {}) })
            assert.are.equal("", ns.BuffRules.NamesText("kings", "never"))
        end)

        it("plain right-click still skips for 5 minutes, and adds no one", function()
            group("party", { "Ann-Vale", "Bo-Lake" })
            wow.press(button, "RightButton")
            assert.are.equal("Skipping Ann Vale for 5 minutes.", button.result:GetText())
            assert.are.equal("", ns.BuffRules.NamesText("kings", "never"))
        end)

        it("says why when the name can't be added", function()
            local names = {}
            for i = 1, ns.BuffRules.MAX_NAMES do names[i] = "Pal" .. string.char(96 + (i - 1) % 26 + 1)
                .. string.rep("a", math.floor((i - 1) / 26) + 1) end
            assert.is_true(ns.BuffRules.SetNames("kings", "never", table.concat(names, ", ")))
            group("party", { "Ann-Vale" })
            wow.press(button, "RightButton", { shift = true })
            assert.are.equal("Couldn't add Ann Vale to the Never list: at most " .. ns.BuffRules.MAX_NAMES
                .. " names.", button.result:GetText())
            assert.is_nil(ns.db.buffBack.whoGets.kings.never["ann-vale"])
            assert.are.same({}, wow.errors)
        end)

        it("on a favour (buff back) just lets it go, as right-click does", function()
            wow.addUnit("nameplate1", { name = "Bob", surname = "Stone", class = "WARRIOR", id = "Bob-Stone" })
            wow.gainBuff({ sourceUnit = "nameplate1", name = "Battle Shout", spellId = 6673 })
            assert.is_truthy((macro() or ""):find("Bob Stone", 1, true))
            wow.press(button, "RightButton", { shift = true })
            assert.are.equal("", ns.BuffRules.NamesText("kings", "never"))
            assert.is_falsy((macro() or ""):find("Bob Stone", 1, true), "let go")
        end)
    end)
end)
