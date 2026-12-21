-- Spec: #574, #599, #606, #619
-- Weapon and food buff settings are lost after logging out (1.7.1, #574).
-- The cause: Forever's GetRealmName() answers "" (the owner's in-game check,
-- 1 Dec 2026), and the character's key needed it, so its own settings were
-- never found and its weapon and food buffs went off. The key is now the full
-- name alone, and records kept under "realm:First-Surname" move to it.
-- While a character's name can't be read at login, its own settings
-- can't be found, and its weapon and food buffs are off (#544). A name that
-- loads after login must not leave them off for the session, or lose the
-- ones the player sets meanwhile: the addon looks for the name again, on a
-- timer, when the game says the name changed, and at logout, and then puts
-- the character's own settings (or its profile) back, keeping any weapon or
-- food setting the player changed in between.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local ns

local CHARS = {
    Ann = { name = "Ann", surname = "Vale" },
    Bo = { name = "Bo", surname = "Reed" },
}
local FOOD = 2680 -- Spiced Wolf Meat, one of FoodBuffs.FOODS
local OTHER_FOOD = 2681 -- Roasted Boar Meat

-- Log in as one of CHARS with the saved settings db. opts.nameUnread: the
-- client gives "Unknown" for the name until it loads; opts.secretRealm: the
-- realm is a secret until it isn't.
local function login(who, db, opts)
    local c = CHARS[who]
    opts = opts or {}
    ns = wow.boot({ db = db, before = function(state)
        state.units.player = { name = c.name, surname = c.surname, id = c.name .. "-" .. c.surname,
            isPlayer = true, level = 60 }
        if opts.nameUnread then state.units.player.nameLoading = true end
        if opts.secretRealm then state.secretRealm = true end
    end })
    return ns
end

local function logout()
    wow.fire("PLAYER_LOGOUT")
    return _G.FriendlyForeverDB
end

-- The name and realm load, as the game gives them; no event.
local function nameLoads()
    wow.state.units.player.nameLoading = nil
    wow.state.secretRealm = nil
end

local function key(who) return CHARS[who].name .. "-" .. CHARS[who].surname end
local function rec(who) return ns.db.characters[key(who)] end

-- The weapon and food settings, live or in a table of them.
local function held(t)
    t = t or ns.db.buffBack
    return { t.weaponBuffs, t.weaponMain, t.weaponOff, t.foodBuffs, t.foodItem }
end
local OFF = { false, "none", "none", false, 0 }

-- Set them on the Weapon and food buffs page, as a player does.
local function setOnPage(on, main, food)
    local _, _, page = ns.Options.Pages()
    wow.run(page, "OnShow")
    local w = ns.Options.widgets.weapon
    w.enabled:SetChecked(on)
    wow.run(w.enabled, "OnClick", "LeftButton")
    for _, row in ipairs(w.main.rows) do
        if row.value == main then wow.run(row, "OnClick", "LeftButton") end
    end
    w.foodEnabled:SetChecked(on)
    wow.run(w.foodEnabled, "OnClick", "LeftButton")
    wow.state.items[food] = 1 -- the list shows the foods you carry
    w.food.SetChoices(ns.Options.FoodChoices())
    for _, row in ipairs(w.food.rows) do
        if row.value == food then wow.run(row, "OnClick", "LeftButton") end
    end
end

-- Ann's settings as last saved: weapon and food buffs on, set on the page.
local function annSaved()
    login("Ann", nil)
    nameLoads()
    setOnPage(true, "sharpening", FOOD)
    assert.are.same({ true, "sharpening", "none", true, FOOD }, held(), "set on the page")
    return logout()
end

describe("Weapon and food buffs survive a login whose name loads late (#574)", function()
    after_each(function() _G.FriendlyForeverDB = nil end)

    describe("white", function()
        it("come back once the name loads, without a /reload, and are saved at logout", function()
            login("Ann", annSaved(), { nameUnread = true })
            assert.are.same(OFF, held(), "off while the name can't be read (#544)")
            nameLoads()
            wow.advance(ns.Profiles.RETRY_SECONDS)
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held(), "Ann's own, back")
            assert.are.equal(key("Ann"), ns.db.characterLive)
            login("Ann", logout(), { nameUnread = true })
            nameLoads()
            wow.advance(ns.Profiles.RETRY_SECONDS)
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held(), "still there the next day")
            assert.are.same({}, wow.errors)
        end)

        it("the debug log says whether the login could read the name", function()
            local saved = annSaved()
            saved.debug = true
            login("Ann", saved, { nameUnread = true })
            local log = table.concat(ns.db.diagLog, "\n")
            assert.truthy(log:find("login: your name can't be read", 1, true))
            nameLoads()
            wow.advance(ns.Profiles.RETRY_SECONDS)
            log = table.concat(ns.db.diagLog, "\n")
            assert.truthy(log:find("login: your name read", 1, true))
        end)

        it("the owner's case: settings saved under a realm come back while the realm reads empty, and stay",
            function()
            -- 1.7.1's file: Ann's record under "realm:First-Surname", her
            -- weapon and food buffs on; the realm now reads "".
            local saved = annSaved()
            saved.characters = { ["Old Realm:Ann-Vale"] = saved.characters[key("Ann")] }
            saved.characterLive = "Old Realm:Ann-Vale"
            ns = wow.boot({ db = saved, before = function(state)
                state.units.player = { name = "Ann", surname = "Vale", id = "Ann-Vale", isPlayer = true, level = 60 }
                state.realm = ""
            end })
            local want = { true, "sharpening", "none", true, FOOD }
            assert.are.same(want, held(), "found by her full name")
            assert.is_nil(ns.db.characters["Old Realm:Ann-Vale"], "moved, not copied")
            assert.are.equal(key("Ann"), ns.db.characterLive)
            setOnPage(true, "weightstone", OTHER_FOOD)
            saved = logout()
            ns = wow.boot({ db = saved, before = function(state)
                state.units.player = { name = "Ann", surname = "Vale", id = "Ann-Vale", isPlayer = true, level = 60 }
                state.realm = ""
            end })
            assert.are.same({ true, "weightstone", "none", true, OTHER_FOOD }, held(), "the next day too")
            assert.are.same({}, wow.errors)
        end)

        it("a secret, empty or missing realm never hides the character", function()
            for _, how in ipairs({ "secret", "empty", "none" }) do
                local saved = annSaved()
                ns = wow.boot({ db = saved, before = function(state)
                    state.units.player = { name = "Ann", surname = "Vale", id = "Ann-Vale", isPlayer = true }
                    if how == "secret" then state.secretRealm = true end
                    if how == "empty" then state.realm = "" end
                    if how == "none" then state.realm = nil end
                end })
                assert.are.same({ true, "sharpening", "none", true, FOOD }, held(), how)
            end
            assert.are.same({}, wow.errors)
        end)

        it("every old key moves to its full name, with who is live and whose import can be undone", function()
            local saved = annSaved()
            local ann = saved.characters[key("Ann")]
            saved.characters = { ["R1:Ann-Vale"] = ann, ["R1:Bo-Reed"] = { settings = { weaponBuffs = true,
                weaponMain = "manaOil" }, profile = "Party" } }
            saved.characterLive = "R1:Bo-Reed" -- the live settings are Bo's, as he logged out last
            saved.buffBack.weaponBuffs, saved.buffBack.weaponMain = true, "manaOil"
            saved.profiles = { Party = { schemaVersion = 9 }, Default = { schemaVersion = 9 } }
            saved.importUndo = { profile = "Default", settings = { schemaVersion = 9 }, ignoreAdded = {},
                who = "R1:Ann-Vale" }
            login("Ann", saved)
            assert.are.same({ "Ann-Vale", "Bo-Reed" }, (function()
                local out = {}
                for k in pairs(ns.db.characters) do out[#out + 1] = k end
                table.sort(out)
                return out
            end)())
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held())
            assert.are.equal("Party", rec("Bo").profile)
            assert.is_true(rec("Bo").settings.weaponBuffs)
            assert.are.equal("manaOil", rec("Bo").settings.weaponMain, "Bo's, kept as his when Ann took over")
            assert.is_true(ns.Profiles.CanUndoImport(), "Ann's import, still hers")
            assert.is_true(ns.Profiles.SharedWithOthers() == false)
            assert.are.same({}, wow.errors)
        end)

        it("the same name under two realms: the live one moves, the other stays where it was", function()
            local saved = annSaved()
            local ann = saved.characters[key("Ann")]
            saved.characters = { ["Aaa:Ann-Vale"] = { settings = { weaponBuffs = true, weaponMain = "manaOil" },
                profile = "Party" }, ["Zzz:Ann-Vale"] = ann, ["R1:x"] = { settings = {} }, ["R2:x"] = { settings = {} },
                [string.rep("R", 130) .. ":Ann-Vale"] = { settings = {} } }
            saved.characterLive = "Zzz:Ann-Vale"
            login("Ann", saved)
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held(), "the live one is hers")
            assert.are.equal("manaOil", ns.db.characters["Aaa:Ann-Vale"].settings.weaponMain, "the other, kept")
            assert.is_nil(ns.db.characters["R1:x"], "a key no character can have is dropped")
            assert.is_nil(ns.db.characters["R2:x"])
            assert.is_nil(ns.db.characters["x"])
            assert.is_nil(ns.db.characters[string.rep("R", 130) .. ":Ann-Vale"], "and one too long")
            _G.SlashCmdList.FRIENDLYFOREVER("profile new Party")
            assert.is_true(ns.Profiles.SharedWithOthers(), "the other Ann-Vale chose Party: shared")
            -- Loading again changes nothing.
            ns.Config.Repair()
            assert.are.equal("manaOil", ns.db.characters["Aaa:Ann-Vale"].settings.weaponMain)
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held(rec("Ann").settings))
            assert.are.same({}, wow.errors)
        end)

        it("a profile is shared only by another character's own choice, read under old and new keys alike", function()
            for _, bo in ipairs({ "Bo-Reed", "Zzz:Bo-Reed" }) do
                local saved = annSaved()
                -- Bo's record says Default; 1.5.x remembered him on Party, which his record overrides.
                saved.characters[bo] = { settings = {} }
                if bo ~= "Bo-Reed" then saved.characters["Bo-Reed"] = { settings = {} } end -- so the old key stays
                saved.charProfiles = { ["Bo-Reed"] = "Party" }
                login("Ann", saved)
                _G.SlashCmdList.FRIENDLYFOREVER("profile new Party")
                assert.is_false(ns.Profiles.SharedWithOthers(), bo)
                ns.db.charProfiles["Cy-Dunn"] = "Party" -- remembered by 1.5.x, no record: still counts
                assert.is_true(ns.Profiles.SharedWithOthers(), bo)
            end
            assert.are.same({}, wow.errors)
        end)

        it("the live settings stay the character's when its old record is gone", function()
            local saved = annSaved()
            saved.characters = {}
            saved.characterLive = "R1:Ann-Vale" -- Ann's live settings, her record lost
            login("Ann", saved)
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held(), "kept as hers, not a new start")
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held(rec("Ann").settings))
            assert.is_nil(ns.db.characters["R1:Ann-Vale"])
            -- Her record already under her full name, the live key still old.
            saved = annSaved()
            saved.characterLive = "R1:Ann-Vale"
            saved.characters[key("Ann")].settings.weaponMain = "manaOil" -- stale: the live ones are newer
            login("Ann", saved)
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held(), "the live ones, kept as hers")
            assert.are.same({}, wow.errors)
        end)

        it("with no live one, the first by realm moves; a record already under the full name is never replaced",
            function()
            local saved = annSaved()
            local ann = saved.characters[key("Ann")]
            saved.characters = { ["Zzz:Ann-Vale"] = { settings = { weaponMain = "manaOil" } },
                ["Aaa:Ann-Vale"] = { settings = { weaponMain = "wizardOil" } }, ["Ann-Vale"] = ann }
            saved.characterLive = false
            login("Ann", saved)
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held(), "her full name's record")
            assert.are.equal("wizardOil", ns.db.characters["Aaa:Ann-Vale"].settings.weaponMain)
            assert.are.equal("manaOil", ns.db.characters["Zzz:Ann-Vale"].settings.weaponMain)
            local db2 = annSaved()
            db2.characters = { ["Zzz:Ann-Vale"] = { settings = { weaponBuffs = true, weaponMain = "manaOil" } },
                ["Aaa:Ann-Vale"] = { settings = { weaponBuffs = true, weaponMain = "wizardOil" } } }
            db2.characterLive = false
            login("Ann", db2)
            assert.are.same({ true, "wizardOil" }, { ns.db.buffBack.weaponBuffs, ns.db.buffBack.weaponMain },
                "the first by realm")
            assert.are.equal("manaOil", ns.db.characters["Zzz:Ann-Vale"].settings.weaponMain)
            assert.are.same({}, wow.errors)
        end)

        it("come back at once when the game says the name loaded", function()
            login("Ann", annSaved(), { nameUnread = true })
            nameLoads()
            wow.fire("UNIT_NAME_UPDATE", "player")
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held())
            assert.are.same({}, wow.errors)
        end)

        it("keep looking while the name can't be read, one look at a time", function()
            login("Ann", annSaved(), { nameUnread = true })
            for _ = 1, 5 do
                wow.advance(ns.Profiles.RETRY_SECONDS)
                assert.are.same(OFF, held())
                assert.are.equal(1, #wow.timers, "one look scheduled, never a pile of them")
            end
            wow.fire("UNIT_NAME_UPDATE", "player") -- the name hasn't loaded: nothing changes, no second look
            assert.are.equal(1, #wow.timers)
            nameLoads()
            wow.advance(ns.Profiles.RETRY_SECONDS)
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held())
            assert.are.equal(0, #wow.timers, "no more looks once it is found")
            local runs = 0
            local onLogin = ns.Profiles.OnLogin
            ns.Profiles.OnLogin = function(...) runs = runs + 1 return onLogin(...) end
            wow.fire("UNIT_NAME_UPDATE", "player")
            logout()
            assert.are.equal(0, runs, "found once: the login isn't run again")
            assert.are.same({}, wow.errors)
        end)

        it("a weapon or food setting changed before the name loads is kept, as the character's own", function()
            login("Ann", annSaved(), { nameUnread = true })
            _G.SlashCmdList.FRIENDLYFOREVER("buffmode on")
            local _, _, page = ns.Options.Pages()
            wow.run(page, "OnShow") -- the page open as the name loads
            local w = ns.Options.widgets.weapon
            assert.is_false(w.foodEnabled:GetChecked())
            wow.state.items[FOOD] = 1
            wow.state.items[OTHER_FOOD] = 1
            w.food.SetChoices(ns.Options.FoodChoices())
            for _, row in ipairs(w.food.rows) do
                if row.value == OTHER_FOOD then wow.run(row, "OnClick", "LeftButton") end
            end
            nameLoads()
            wow.advance(ns.Profiles.RETRY_SECONDS)
            assert.are.same({ true, "sharpening", "none", true, OTHER_FOOD }, held(),
                "Ann's own, with the food she picked meanwhile")
            assert.is_true(w.foodEnabled:GetChecked(), "the open page shows them")
            assert.are.equal(ns.FoodBuffs.Name(OTHER_FOOD), w.food:GetText())
            local button = ns.BuffButton.Frame()
            assert.are.equal("/use item:" .. OTHER_FOOD,
                button:GetAttribute(ns.BuffButton.SECURE_ATTRIBUTE.leftButtonMacroText), "and the button offers it")
            assert.are.same({ true, "sharpening", "none", true, OTHER_FOOD }, held(rec("Ann").settings))
            login("Ann", logout())
            assert.are.same({ true, "sharpening", "none", true, OTHER_FOOD }, held())
            assert.are.same({}, wow.errors)
        end)

        it("a second login event before the name has read keeps what was changed meanwhile", function()
            login("Ann", annSaved(), { nameUnread = true })
            ns.db.buffBack.weaponOff = "weightstone"
            wow.fire("PLAYER_ENTERING_WORLD", true, false) -- a loading screen that says login, name still loading
            wow.fire("PLAYER_ENTERING_WORLD", false, true) -- and one that says reload
            assert.are.equal("weightstone", ns.db.buffBack.weaponOff, "not reset again")
            assert.are.equal(1, #wow.timers, "one look scheduled")
            nameLoads()
            wow.advance(ns.Profiles.RETRY_SECONDS)
            assert.are.same({ true, "sharpening", "weightstone", true, FOOD }, held(), "her own, with her change")
            assert.are.same({}, wow.errors)
        end)

        it("a name that loads only by logout: what was set meanwhile is saved as the character's own", function()
            login("Ann", annSaved(), { nameUnread = true })
            ns.Profiles.RETRY_SECONDS = 1e9 -- no timed look comes before logout
            setOnPage(true, "weightstone", FOOD)
            nameLoads()
            local saved = logout()
            assert.are.same({ true, "weightstone", "none", true, FOOD }, held(saved.characters[key("Ann")].settings))
            login("Ann", saved)
            assert.are.same({ true, "weightstone", "none", true, FOOD }, held())
            assert.are.same({}, wow.errors)
        end)

        it("a character on a shared profile goes back to it once the name loads", function()
            login("Ann", nil)
            nameLoads()
            _G.SlashCmdList.FRIENDLYFOREVER("profile new Party")
            setOnPage(true, "sharpening", FOOD)
            ns.db.guildLogin.delay = 9
            login("Ann", logout(), { nameUnread = true })
            assert.are.equal("Default", ns.Profiles.Active(), "Default while the name can't be read")
            nameLoads()
            wow.advance(ns.Profiles.RETRY_SECONDS)
            assert.are.equal("Party", ns.Profiles.Active())
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held())
            assert.are.equal(9, ns.db.guildLogin.delay)
            assert.are.same({}, wow.errors)
        end)
    end)

    describe("white: death, release and loading screens (#574, mid-session)", function()
        -- The name or realm reading nil while you're dead or a ghost, or on a
        -- loading screen; pessimistically, every loading screen's
        -- PLAYER_ENTERING_WORLD says login or reload too.
        local function unreadableNow()
            wow.state.units.player.nameLoading = true
            wow.state.secretRealm = true
        end
        local function loadingScreen(isLogin, isReload)
            unreadableNow()
            wow.fire("PLAYER_ENTERING_WORLD", isLogin, isReload)
            wow.fire("ZONE_CHANGED_NEW_AREA")
        end

        for _, late in ipairs({ false, true }) do
            it("dying, releasing and coming back changes nothing" .. (late and ", after a late name" or ""), function()
                login("Ann", annSaved(), { nameUnread = late })
                if late then
                    nameLoads()
                    wow.advance(ns.Profiles.RETRY_SECONDS)
                end
                local want = { true, "sharpening", "none", true, FOOD }
                assert.are.same(want, held())
                wow.die()
                unreadableNow()
                assert.are.same(want, held(), "dead")
                loadingScreen(false, false) -- released: the spirit healer's loading screen
                assert.are.same(want, held(), "a ghost")
                loadingScreen(true, false)
                assert.are.same(want, held(), "a loading screen that says login")
                loadingScreen(false, true)
                assert.are.same(want, held(), "a loading screen that says reload")
                wow.advance(ns.Profiles.RETRY_SECONDS * 3)
                wow.resurrect(true)
                assert.are.same(want, held(), "back to life")
                nameLoads()
                wow.fire("UNIT_NAME_UPDATE", "player")
                assert.are.same(want, held())
                login("Ann", logout())
                assert.are.same(want, held(), "and saved at logout")
                assert.are.same({}, wow.errors)
            end)
        end

        it("a setting changed while a ghost, its name unreadable, is kept and saved", function()
            login("Ann", annSaved())
            wow.die()
            loadingScreen(true, true)
            setOnPage(true, "weightstone", OTHER_FOOD)
            wow.resurrect(false)
            local saved = logout() -- the name still unreadable at logout
            assert.are.same({ true, "weightstone", "none", true, OTHER_FOOD },
                held(saved.characters[key("Ann")].settings))
            login("Ann", saved)
            assert.are.same({ true, "weightstone", "none", true, OTHER_FOOD }, held())
            assert.are.same({}, wow.errors)
        end)

        it("a surname that reads nil or secret later in the session changes nothing", function()
            login("Ann", annSaved())
            for _, how in ipairs({ "secret", "none" }) do
                if how == "secret" then wow.state.units.player.secrets = { surname = true }
                else wow.state.units.player.surname = nil end
                wow.fire("PLAYER_ENTERING_WORLD", true, false)
                assert.are.same({ true, "sharpening", "none", true, FOOD }, held(), how)
                assert.is_nil(ns.db.characters.Ann, how .. ": no record under the first name alone")
                assert.are.equal(key("Ann"), ns.db.characterLive, how)
            end
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held(logout().characters[key("Ann")].settings))
            assert.are.same({}, wow.errors)
        end)

        it("a shared profile's character stays on it through a loading screen that says login", function()
            login("Ann", nil)
            nameLoads()
            _G.SlashCmdList.FRIENDLYFOREVER("profile new Party")
            setOnPage(true, "sharpening", FOOD)
            loadingScreen(true, false)
            assert.are.equal("Party", ns.Profiles.Active())
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held())
            assert.are.same({}, wow.errors)
        end)
    end)

    describe("white: the settings every character shared while realm reads failed (#574)", function()
        -- A file 1.7.1 saved on live Forever: schema 9, the records under
        -- "realm:First-Surname" from before realm reads failed, and the live
        -- settings nobody's (characterLive false), changed since and saved
        -- at the last logout, weapon and food buffs included.
        local SHARED = { true, "weightstone", "none", true, OTHER_FOOD }
        local function v171(opts)
            opts = opts or {}
            local db = annSaved()
            local ann = db.characters[key("Ann")]
            ann.settings.weaponBuffs, ann.settings.weaponMain = false, "none" -- from before: stale
            ann.settings.foodBuffs, ann.settings.foodItem = false, 0
            ann.settings.buffModeKey = "F"
            db.characters = { ["Old Realm:Bo-Reed"] = { settings = { buffModeKey = "B", weaponBuffs = true,
                weaponMain = "manaOil" } } }
            if not opts.noRecord then db.characters["Old Realm:Ann-Vale"] = ann end
            db.characterLive = opts.live or false
            db.schemaVersion = opts.schema or 9
            db.buffBack.weaponBuffs, db.buffBack.weaponMain, db.buffBack.weaponOff = true, "weightstone", "none"
            db.buffBack.foodBuffs, db.buffBack.foodItem = true, OTHER_FOOD
            db.buffBack.buffModeKey = "G"
            return db
        end
        local function bootAs(who, db, opts)
            local c = CHARS[who]
            ns = wow.boot({ db = db, before = function(state)
                state.units.player = { name = c.name, surname = c.surname, id = c.name .. "-" .. c.surname,
                    isPlayer = true, level = 60 }
                state.realm = ""
                if opts and opts.nameUnread then state.units.player.nameLoading = true end
            end })
        end

        it("the first character to log in takes them as its own; the others keep their own", function()
            bootAs("Ann", v171())
            assert.are.same(SHARED, held(), "the weapon and food buffs set last session")
            assert.are.equal("G", ns.db.buffBack.buffModeKey, "and the other settings changed since")
            assert.are.same(SHARED, held(rec("Ann").settings), "saved as hers")
            assert.is_nil(ns.db.characterAdopt, "once")
            bootAs("Bo", logout())
            assert.are.same({ "B", true, "manaOil" }, { ns.db.buffBack.buffModeKey, ns.db.buffBack.weaponBuffs,
                ns.db.buffBack.weaponMain }, "Bo's own, from before")
            bootAs("Ann", logout())
            assert.are.same(SHARED, held())
            assert.are.equal("G", ns.db.buffBack.buffModeKey)
            assert.are.same({}, wow.errors)
        end)

        it("a character with no record takes them too, never the seed or unset", function()
            bootAs("Ann", v171({ noRecord = true }))
            assert.are.same(SHARED, held())
            assert.are.equal("G", ns.db.buffBack.buffModeKey)
            assert.are.same(SHARED, held(rec("Ann").settings))
            assert.are.same({}, wow.errors)
        end)

        it("whoever logs in first takes them: the next one gets its own from before", function()
            bootAs("Bo", v171())
            assert.are.same(SHARED, held(), "Bo first: the shared ones are his now")
            bootAs("Ann", logout())
            assert.are.same({ false, "none", "none", false, 0 }, held(), "Ann's from before")
            assert.are.equal("F", ns.db.buffBack.buffModeKey)
            assert.are.same({}, wow.errors)
        end)

        it("a second login event before the name has read: the shared weapon and food buffs still become its own",
            function()
            bootAs("Ann", v171(), { nameUnread = true })
            wow.fire("PLAYER_ENTERING_WORLD", true, false)
            nameLoads()
            wow.advance(ns.Profiles.RETRY_SECONDS)
            assert.are.same(SHARED, held())
            assert.are.same(SHARED, held(rec("Ann").settings))
            assert.are.same({}, wow.errors)
        end)

        it("a name that loads late at that first login: the shared weapon and food buffs still become its own",
            function()
            bootAs("Ann", v171(), { nameUnread = true })
            assert.are.same(OFF, held(), "off while the name can't be read (#544)")
            ns.db.buffBack.weaponOff = "sharpening" -- changed meanwhile: kept over the shared one
            nameLoads()
            wow.advance(ns.Profiles.RETRY_SECONDS)
            assert.are.same({ true, "weightstone", "sharpening", true, OTHER_FOOD }, held())
            assert.are.same({ true, "weightstone", "sharpening", true, OTHER_FOOD }, held(rec("Ann").settings))
            assert.is_nil(ns.db.characterAdopt)
            assert.are.same({}, wow.errors)
        end)
    end)

    describe("black: no adoption", function()
        local function bootAnn(db)
            ns = wow.boot({ db = db, before = function(state)
                state.units.player = { name = "Ann", surname = "Vale", id = "Ann-Vale", isPlayer = true, level = 60 }
                state.realm = ""
            end })
        end
        local function copy(t)
            local out = {}
            for k, v in pairs(t) do out[k] = type(v) == "table" and copy(v) or v end
            return out
        end
        -- A file whose Ann record differs from the live settings: live is
        -- whether those were hers (realm reads worked), profile a shared
        -- profile in use.
        local function file(live, schema, profile)
            local db = annSaved()
            local ann = db.characters[key("Ann")]
            ann.settings.weaponMain = "manaOil"
            db.characters = { ["Old Realm:Ann-Vale"] = ann }
            db.characterLive = live and "Old Realm:Ann-Vale" or false
            db.schemaVersion = schema
            if profile then
                db.activeProfile = profile
                db.profiles = { [profile] = { schemaVersion = schema, buffBack = copy(db.buffBack) },
                    Default = { schemaVersion = schema } }
                ann.profile = profile
            end
            return db
        end

        it("when realm reads still worked (the live settings were a character's), each record is used as ever",
            function()
            bootAnn(file(true, 9))
            assert.is_nil(ns.db.characterAdopt)
            assert.are.equal("sharpening", ns.db.buffBack.weaponMain, "the live ones were hers: kept as hers")
            -- The live ones Bo's, as he logged out last: Ann gets her own, Bo keeps his.
            local db = file(false, 9)
            db.characters["Old Realm:Bo-Reed"] = { settings = { weaponMain = "wizardOil" } }
            db.characterLive = "Old Realm:Bo-Reed"
            bootAnn(db)
            assert.are.equal("manaOil", ns.db.buffBack.weaponMain, "Ann's own")
            assert.are.equal("sharpening", rec("Bo").settings.weaponMain, "the live ones, kept as Bo's")
            assert.are.same({}, wow.errors)
        end)

        it("when a shared profile was in use, or the file is already this version's", function()
            bootAnn(file(false, 9, "Party"))
            assert.is_nil(ns.db.characterAdopt, "a shared profile")
            assert.are.equal("Party", ns.Profiles.Active())
            assert.are.equal("manaOil", rec("Ann").settings.weaponMain, "her own record, untouched")
            -- A shared profile in use, and Ann's record on Default: she goes
            -- back to her own, never the profile's settings as hers.
            local db = file(false, 9, "Party")
            db.characters["Old Realm:Ann-Vale"].profile = nil
            bootAnn(db)
            assert.are.equal("Default", ns.Profiles.Active())
            assert.are.equal("manaOil", ns.db.buffBack.weaponMain, "her own")
            -- A shared profile in use and Ann's name loading late: the login
            -- goes to Default while it can't read it, and still adopts nothing.
            ns = wow.boot({ db = file(false, 9, "Party"), before = function(state)
                state.units.player = { name = "Ann", surname = "Vale", id = "Ann-Vale", isPlayer = true, level = 60,
                    nameLoading = true }
                state.realm = ""
            end })
            assert.are.equal("Default", ns.Profiles.Active(), "Default while her name can't be read")
            nameLoads()
            wow.advance(ns.Profiles.RETRY_SECONDS)
            assert.are.equal("Party", ns.Profiles.Active(), "back on Party once it can")
            assert.are.equal("manaOil", rec("Ann").settings.weaponMain, "her own record, never Party's")
            _G.SlashCmdList.FRIENDLYFOREVER("profile use Default")
            assert.are.equal("manaOil", ns.db.buffBack.weaponMain, "her own on Default")
            bootAnn(file(false, 10))
            assert.is_nil(ns.db.characterAdopt, "schema 10: an unreadable session under this version")
            assert.are.equal("manaOil", ns.db.buffBack.weaponMain, "her record")
            assert.are.same({}, wow.errors)
        end)

        it("a damaged adoption mark is dropped", function()
            for _, junk in ipairs({ "yes", 1, {} }) do
                local db = file(false, 10)
                db.characterAdopt = junk
                bootAnn(db)
                assert.is_nil(ns.db.characterAdopt)
                assert.are.equal("manaOil", ns.db.buffBack.weaponMain)
            end
            assert.are.same({}, wow.errors)
        end)
    end)

    describe("black", function()
        it("a name that never loads changes no character's saved settings", function()
            local saved = annSaved()
            login("Ann", saved, { nameUnread = true })
            wow.advance(ns.Profiles.RETRY_SECONDS * 3)
            saved = logout()
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held(saved.characters[key("Ann")].settings))
            login("Ann", saved)
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held(), "back at the next readable login")
            assert.are.same({}, wow.errors)
        end)

        it("another character whose name loads late gets its own, never the last character's", function()
            local saved = annSaved()
            login("Bo", saved, { nameUnread = true })
            nameLoads()
            wow.advance(ns.Profiles.RETRY_SECONDS)
            assert.are.same(OFF, held(), "Bo is new: his start unset")
            assert.are.same({ true, "sharpening", "none", true, FOOD }, held(rec("Ann").settings), "Ann's are hers")
            assert.are.same({}, wow.errors)
        end)

        it("a profile the player picks before the name loads stands", function()
            login("Ann", nil)
            nameLoads()
            _G.SlashCmdList.FRIENDLYFOREVER("profile new Party")
            _G.SlashCmdList.FRIENDLYFOREVER("profile use Default")
            login("Ann", logout(), { nameUnread = true })
            _G.SlashCmdList.FRIENDLYFOREVER("profile use Party")
            nameLoads()
            wow.advance(ns.Profiles.RETRY_SECONDS)
            wow.fire("UNIT_NAME_UPDATE", "player")
            assert.are.equal("Party", ns.Profiles.Active())
            _G.SlashCmdList.FRIENDLYFOREVER("profile new Raid")
            assert.are.equal("Raid", ns.Profiles.Active(), "a new profile stands too")
            wow.advance(ns.Profiles.RETRY_SECONDS)
            assert.are.equal("Raid", ns.Profiles.Active())
            assert.are.same({}, wow.errors)
        end)

        it("a new profile made before the name loads stands, with the settings it was made with", function()
            login("Ann", annSaved(), { nameUnread = true })
            _G.SlashCmdList.FRIENDLYFOREVER("profile new Raid")
            nameLoads()
            wow.advance(ns.Profiles.RETRY_SECONDS)
            wow.fire("UNIT_NAME_UPDATE", "player")
            assert.are.equal("Raid", ns.Profiles.Active())
            assert.are.same(OFF, held(), "the settings Raid was made with")
            assert.are.equal(0, #wow.timers, "no look left once the player chose")
            assert.are.same({}, wow.errors)
        end)

        it("a damaged weapon or food value set meanwhile gets its default, never kept as it is", function()
            login("Ann", annSaved(), { nameUnread = true })
            ns.db.buffBack.foodItem = "junk"
            ns.db.buffBack.weaponMain = {}
            nameLoads()
            ns.Config.Repair() -- the file was just checked: the next whole-file check waits a second
            ns.db.buffBack.foodItem = "junk"
            ns.db.buffBack.weaponMain = {}
            wow.fire("UNIT_NAME_UPDATE", "player")
            assert.are.same({ true, "none", "none", true, 0 }, held())
            assert.are.same({ true, "none", "none", true, 0 }, held(rec("Ann").settings))
            assert.are.same({}, wow.errors)
        end)
    end)

    describe("What's new: weapon and food buffs save again (the owner's request)", function()
        local TITLE = "Weapon and food buffs save again"
        -- A file 1.7.2 saved: walkthrough version 6 finished, the realm now
        -- read as "". shared: the live settings were every character's
        -- (characterLive false), so this login keeps them.
        local function updated(shared)
            local db = annSaved()
            db.walkthrough = { seen = 6, firstRun = false }
            db.schemaVersion = 9
            if shared then
                db.characters = { ["Old Realm:Ann-Vale"] = db.characters[key("Ann")] }
                db.characterLive = false
            end
            ns = wow.boot({ db = db, walkthrough = true, before = function(state)
                state.units.player = { name = "Ann", surname = "Vale", id = "Ann-Vale", isPlayer = true, level = 60 }
                state.realm = ""
            end })
            -- #599's step (version 8) comes first: update-only steps come last.
            local tour = ns.Walkthrough.Frame()
            if tour:IsShown() and tour.title:GetText() == "What's new: The resurrect button" then
                wow.run(tour.next, "OnClick")
            end
            return tour
        end
        local function settings()
            local copy = ns.Util.DeepCopy(ns.db)
            copy.walkthrough, copy.diagLog = nil, nil
            return copy
        end

        it("shows once after the update, saying this character kept the last session's settings", function()
            local tour = updated(true)
            assert.is_true(tour:IsShown())
            assert.are.equal(2, ns.Walkthrough.Count(), "this step, after #599's")
            assert.are.equal(2, ns.Walkthrough.Step(), "the last")
            assert.are.equal("What's new: " .. TITLE, tour.title:GetText())
            local text = tour.stepText:GetText()
            assert.is_truthy(text:find("now save properly", 1, true))
            assert.is_truthy(text:find("reset when you logged in or after a loading screen", 1, true))
            assert.is_truthy(text:find("This character kept the buff settings from your last session. "
                .. "Your other characters went back to their own.", 1, true))
            assert.is_truthy(text:find("Weapon and food buffs page", 1, true))
            assert.is_truthy(text:find("Skipping this changes nothing.", 1, true))
            assert.is_true(tour.action:IsShown())
            assert.are.equal("Open the Weapon and food buffs page", tour.action:GetText())
            local before = settings()
            wow.settings.opened = nil
            wow.run(tour.action, "OnClick")
            assert.are.equal(select(3, ns.Options.Pages()).category:GetID(), wow.settings.opened, "its button opens the page")
            wow.run(tour.skip, "OnClick")
            assert.is_false(tour:IsShown())
            assert.are.same(before, settings(), "the button and Skip change no setting")
            assert.are.equal(ns.Config.WALKTHROUGH_VERSION, ns.db.walkthrough.seen)
            local again = wow.boot({ db = logout(), walkthrough = true, before = function(state)
                state.units.player = { name = "Ann", surname = "Vale", id = "Ann-Vale", isPlayer = true, level = 60 }
            end })
            assert.is_false(again.Walkthrough.Frame():IsShown(), "not again")
            assert.are.same({}, wow.errors)
        end)

        it("says nothing about kept settings where none were shared", function()
            local tour = updated(false)
            assert.are.equal("What's new: " .. TITLE, tour.title:GetText())
            assert.is_falsy(tour.stepText:GetText():find("kept", 1, true))
            assert.is_truthy(tour.stepText:GetText():find("now save properly", 1, true))
            assert.are.same({}, wow.errors)
        end)

        it("is never in a new install's walkthrough or the replay from Start here", function()
            ns = wow.boot({ walkthrough = true })
            local function titles()
                local out = {}
                local tour = ns.Walkthrough.Frame()
                for _ = 1, 30 do
                    if not tour:IsShown() then break end
                    out[#out + 1] = tour.title:GetText()
                    wow.run(tour.next, "OnClick")
                end
                return table.concat(out, "\n")
            end
            assert.are.equal(#ns.Walkthrough.STEPS, ns.Walkthrough.Count())
            assert.are.equal(#ns.Walkthrough.STEPS, #ns.Walkthrough.StepsSince(nil), "every step of the walkthrough")
            assert.is_falsy(titles():find(TITLE, 1, true), "a new install's")
            ns.Walkthrough.Start()
            assert.are.equal(#ns.Walkthrough.STEPS, ns.Walkthrough.Count())
            assert.is_falsy(titles():find(TITLE, 1, true), "the replay")
            assert.are.same({}, wow.errors)
        end)
    end)

    describe("red", function()
        -- Random days of logins, names that load late or never, settings set
        -- on the page, profile switches and reloads. The model keeps what each
        -- character last set, and what the shared profile holds, by itself.
        local KINDS = { "none", "sharpening", "weightstone" }
        -- What the storms reached, over every seed: logins after a setting
        -- (on a character's own settings or Party's, its name read or late),
        -- and late names that load (on its own or Party's).
        local reach = { readOwn = 0, readShared = 0, lateOwn = 0, lateShared = 0, loadsOwn = 0, loadsShared = 0 }
        for _, seed in ipairs({ 1, 7, 52, 574, 2026, 31337 }) do
            it("seed " .. seed .. ": a character's weapon and food buffs are what it last set, nothing errors", function()
                random.seed(seed)
                local own = { Ann = OFF, Bo = OFF } -- what each character last set, on its own settings
                local shared = { Ann = false, Bo = false } -- on the Party profile
                local party = nil -- Party's, once made
                -- Both characters seen once on Default, readable, before the days begin.
                login("Ann", nil)
                nameLoads()
                login("Bo", logout())
                local db, who, readable = logout(), nil, false
                local changed = { Ann = false, Bo = false } -- set since the character's last login
                local function expected()
                    if shared[who] then return party end
                    return own[who]
                end
                local function check(why)
                    if readable then assert.are.same(expected(), held(), why) else assert.are.same(OFF, held(), why) end
                end
                for step = 1, 40 do
                    local why = "seed " .. seed .. " step " .. step
                    local roll = random.random(10)
                    if not who or roll <= 3 then
                        if who then db = logout() end
                        who = random.random(2) == 1 and "Ann" or "Bo"
                        local late = random.random(2) == 1
                        login(who, db, { nameUnread = late })
                        readable = not late
                        if changed[who] then
                            local kind = (late and "late" or "read") .. (shared[who] and "Shared" or "Own")
                            reach[kind] = reach[kind] + 1
                            changed[who] = false
                        end
                        check(why .. " login")
                    elseif roll <= 5 and not readable then
                        nameLoads()
                        if random.random(2) == 1 then wow.fire("UNIT_NAME_UPDATE", "player")
                        else wow.advance(ns.Profiles.RETRY_SECONDS) end
                        readable = true
                        local kind = shared[who] and "loadsShared" or "loadsOwn"
                        reach[kind] = reach[kind] + 1
                        check(why .. " name loads")
                    elseif roll <= 8 and readable then
                        local on = random.random(2) == 1
                        local main = KINDS[random.random(#KINDS)]
                        local food = random.random(2) == 1 and FOOD or OTHER_FOOD
                        setOnPage(on, main, food)
                        local now = { on, main, "none", on, food }
                        if shared[who] then party = now else own[who] = now end
                        changed[who] = true
                        check(why .. " set")
                    elseif roll == 9 and readable then
                        if shared[who] then
                            _G.SlashCmdList.FRIENDLYFOREVER("profile use Default")
                            shared[who] = false
                        elseif party then
                            _G.SlashCmdList.FRIENDLYFOREVER("profile use Party")
                            shared[who] = true
                        else
                            _G.SlashCmdList.FRIENDLYFOREVER("profile new Party")
                            party = own[who]
                            shared[who] = true
                        end
                        check(why .. " profile")
                    else
                        wow.advance(ns.Profiles.RETRY_SECONDS)
                        check(why .. " time passes")
                    end
                    assert.are.same({}, wow.errors, why)
                end
            end)
        end

        it("the storms reach every case: logins after a setting, read and late, on own and shared settings", function()
            for kind, n in pairs(reach) do assert.is_true(n > 0, kind .. " never reached") end
        end)
    end)
end)
