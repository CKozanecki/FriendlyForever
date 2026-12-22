-- Spec: #623, #611
-- Favours, requests and passers-by never cast over another paladin's
-- Blessing, whatever its time left (#623, the owner's decision 15 on #611):
-- a copy of a buff with a family that you didn't cast counts as worn, a
-- caster that can't be read fails closed, and your own Blessing keeps its
-- renew share (#269) and the passers-by half (#39).
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local KINGS, MIGHT = 20217, 19740
local MOTW = 9885
local HOUR = 3600

local function slash(text) _G.SlashCmdList.FRIENDLYFOREVER(text) end

-- The storm's seeds: each reaches, for a favour and for a passer-by alike,
-- a case only the guard decides with another's caster that can be read and
-- with one that can't, and your own low copy renewed (the storm checks all
-- three); so a mutant that weakens the guard on one path, for one kind of
-- caster, fails every seed.
local STORM_SEEDS = { 1, 2, 3, 4, 5 }

describe("Another paladin's Blessing is never cast over (#623)", function()
    local ns

    -- A paladin who knows Kings and Might (unless known says), offering
    -- Kings first (unless order says).
    local function boot(opts)
        opts = opts or {}
        ns = wow.boot({ before = function(state)
            state.class = opts.class or "PALADIN"
            state.knownSpells = opts.known or { [KINGS] = true, [MIGHT] = true }
        end })
        ns.BuffButton.Frame()
        if not opts.class then ns.db.buffBack.buffOrder = opts.order or { "kings", "might" } end
    end

    -- Bob Stone, a warrior on nameplate1, wearing each { id, source, left }:
    -- source as the simulated client takes it (a token, false for a caster
    -- the game doesn't name, or a secret), left the seconds left of an hour.
    local function bob(wearing)
        wow.addUnit("nameplate1", { name = "Bob", surname = "Stone", id = "Bob-Stone", class = "WARRIOR" })
        local u = wow.state.units.nameplate1
        for i, aura in ipairs(wearing or {}) do
            wow.wearBuff("nameplate1", aura[1], { duration = HOUR })
            u.auraSources[i] = aura[2]
            u.auraExpires[i] = wow.now + (aura[3] or HOUR)
        end
        return u
    end

    -- Bob buffs you: a favour is owed.
    local function favour()
        wow.gainBuff({ sourceUnit = "nameplate1", name = "Mark of the Wild", spellId = MOTW })
        assert.are.equal(1, ns.Offers.Count())
    end

    -- Buff mode on with passers-by: what the button offers the passers-by.
    local function passerBy()
        ns.db.buffBack.passersBy = true
        slash("buffmode on")
        ns.PassersBy.Fresh()
        return ns.PassersBy.Next()
    end

    describe("favours (white)", function()
        it("someone wearing another paladin's Kings with 30 seconds left is offered Might, your next", function()
            boot()
            bob({ { KINGS, "nameplate2", 30 } })
            favour()
            assert.are.equal("Blessing of Might", ns.Offers.Current().spell)
        end)

        it("with Kings your only Blessing, nothing: theirs isn't replaced", function()
            boot({ known = { [KINGS] = true }, order = { "kings" } })
            bob({ { KINGS, "nameplate2", 30 } })
            favour()
            local offer, why = ns.Offers.Current()
            assert.is_nil(offer)
            assert.are.equal("Bob Stone: they already have your buffs", why)
        end)

        it("a low Kings whose caster the game doesn't name is another's too", function()
            boot({ known = { [KINGS] = true }, order = { "kings" } })
            bob({ { KINGS, false, 30 } })
            favour()
            assert.is_nil(ns.Offers.Current())
        end)

        it("a low Kings whose caster can't be read fails closed: no Blessing", function()
            boot()
            bob({ { KINGS, wow.secret("player"), 30 } })
            favour()
            local offer, why = ns.Offers.Current()
            assert.is_nil(offer)
            assert.are.equal("Bob Stone: can't tell whose Blessing they have", why)
        end)

        it("your own Kings keeps its renew share: renewed when low, not before", function()
            boot()
            bob({ { KINGS, "player", 30 } })
            favour()
            assert.are.equal("Blessing of Kings", ns.Offers.Current().spell)
            -- Above the renew share (70% by default): worn, and Might
            -- would replace it, so nothing.
            boot()
            bob({ { KINGS, "player", HOUR * 0.8 } })
            favour()
            assert.is_nil(ns.Offers.Current())
        end)
    end)

    describe("a buff of no family (white)", function()
        it("another druid's low Mark of the Wild is still renewed, for a favour and a passer-by", function()
            boot({ class = "DRUID", known = { [MOTW] = true } })
            bob({ { MOTW, "nameplate2", 30 } })
            favour()
            assert.are.equal("Mark of the Wild", (ns.Offers.Current() or {}).spell)
            boot({ class = "DRUID", known = { [MOTW] = true } })
            bob({ { MOTW, "nameplate2", 30 } })
            assert.are.equal("Mark of the Wild", (passerBy() or {}).spell)
        end)
    end)

    describe("requests (white)", function()
        it("a request for Kings over another paladin's low Kings is refused", function()
            boot()
            ns.Requests.SetEnabled(true)
            bob({ { KINGS, "nameplate2", 30 } })
            wow.whisper("kings pls", "Bob-Stone")
            assert.is_nil(ns.Offers.Current())
            -- Over your own low Kings, it's renewed.
            boot()
            ns.Requests.SetEnabled(true)
            bob({ { KINGS, "player", 30 } })
            wow.whisper("kings pls", "Bob-Stone")
            assert.are.equal("Blessing of Kings", ns.Offers.Current().spell)
        end)
    end)

    describe("passers-by (white)", function()
        it("a passer-by wearing another paladin's Kings with 30 seconds left is offered Might, your next", function()
            boot()
            bob({ { KINGS, "nameplate2", 30 } })
            assert.are.equal("Blessing of Might", passerBy().spell)
        end)

        it("with Kings your only Blessing, nothing", function()
            boot({ known = { [KINGS] = true }, order = { "kings" } })
            bob({ { KINGS, "nameplate2", 30 } })
            assert.is_nil(passerBy())
            -- Nor when the game doesn't name the caster, or it can't be read.
            boot({ known = { [KINGS] = true }, order = { "kings" } })
            local u = bob({ { KINGS, false, 30 } })
            assert.is_nil(passerBy())
            u.auraSources[1] = wow.secret("player")
            assert.is_nil(passerBy())
        end)

        it("your own Kings keeps the half: topped up under it, not over it", function()
            boot()
            local u = bob({ { KINGS, "player", HOUR / 2 - 60 } })
            assert.are.equal("Blessing of Kings", passerBy().spell)
            u.auraExpires[1] = wow.now + HOUR / 2 + 60
            assert.is_nil(passerBy(), "Might would replace your Kings")
        end)
    end)

    describe("a storm over caster, time left and readability (red)", function()
        -- Casters as the simulated client takes them; "player" alone is you.
        -- Another's: a token, or false (the game names no caster); one that
        -- can't be read: a secret, or a value that isn't a token.
        local SOURCES = { "player", "player", "nameplate2", false, "secret", 42 }
        local OTHERS = { "nameplate2", false, "secret", 42 }
        local BLESSINGS = {
            { key = "kings", id = KINGS, spell = "Blessing of Kings" },
            { key = "might", id = MIGHT, spell = "Blessing of Might" },
        }

        local function randomSetup()
            local known, order = {}, {}
            for _, key in ipairs(random.random() < 0.5 and { "kings", "might" } or { "might", "kings" }) do
                order[#order + 1] = key
            end
            known[KINGS] = random.random() < 0.85 or nil
            known[MIGHT] = random.random() < 0.85 or nil
            if not known[KINGS] and not known[MIGHT] then known[KINGS] = true end
            return { known = known, order = order }
        end

        -- The first Blessing setup knows, in its order.
        local function firstKnown(setup)
            for _, key in ipairs(setup.order) do
                for _, b in ipairs(BLESSINGS) do
                    if b.key == key and setup.known[b.id] then return b end
                end
            end
        end

        local function caster(source)
            if source == "secret" then return wow.secret("player") end
            return source
        end

        -- A random Bob for setup and the share the path renews at (#269's
        -- 70% for favours, the half for passers-by). A third of the time,
        -- one the guard alone decides: he wears only the first Blessing you
        -- know, readable and under the share, cast by another. Otherwise each
        -- Blessing is worn or not, by a random caster, with a random time
        -- left; sometimes all his buffs, or their times, can't be read.
        -- Returns, worked out from the client's own state: the spells he
        -- wears that aren't yours (a plain "player" caster); the case only
        -- the guard decides, if this is one ("other" for a caster that is
        -- another's and can be read, "unreadable" for one that can't), when
        -- nothing else he wears stops your first Blessing; and your own
        -- copies under the share, when his buffs can be read.
        local function randomBob(share, setup)
            local wearing, others, own = {}, {}, {}
            local first = firstKnown(setup)
            if random.random() < 1 / 3 then
                wearing[1] = { first.id, caster(OTHERS[random.random(#OTHERS)]),
                    random.random(0, math.floor(HOUR * share) - 1) }
            else
                for _, b in ipairs(BLESSINGS) do
                    if random.random() < 0.75 then
                        wearing[#wearing + 1] = { b.id, caster(SOURCES[random.random(#SOURCES)]), random.random(0, HOUR) }
                    end
                end
            end
            local u = bob(wearing)
            local r = random.random()
            if r < 0.1 then
                u.secrets = { auras = true }
            elseif r < 0.2 then
                u.secrets = { auraTimes = true }
            end
            local decides
            for _, worn in ipairs(wearing) do
                local id, source, left = worn[1], worn[2], worn[3]
                local spell = id == KINGS and "Blessing of Kings" or "Blessing of Might"
                if source ~= "player" then others[spell] = true end
                if not u.secrets and left < HOUR * share then
                    if source == "player" then
                        own[spell] = true
                    elseif #wearing == 1 and id == first.id then
                        decides = (source == false or type(source) == "string") and "other" or "unreadable"
                    end
                end
            end
            return others, decides, own
        end

        for _, seed in ipairs(STORM_SEEDS) do
            it("never offers a Blessing over another paladin's copy, seed " .. seed, function()
                random.seed(seed)
                -- What the storm reached, per path: a case only the guard
                -- decides, with another's caster that can be read and with one
                -- that can't, and your own low copy renewed.
                local reached = { favour = {}, passerBy = {} }
                local function note(path, decides, own, offer)
                    local r = reached[path]
                    if decides then r[decides] = true end
                    r.renewed = r.renewed or (offer ~= nil and own[offer.spell] == true)
                end
                for step = 1, 30 do
                    local where = ("seed %d, step %d"):format(seed, step)
                    -- A favour...
                    local setup = randomSetup()
                    boot(setup)
                    local others, decides, own = randomBob(0.7, setup)
                    favour()
                    local offer = ns.Offers.Current()
                    if offer then
                        assert.is_nil(others[offer.spell], where .. ": a favour over another's " .. offer.spell)
                    end
                    note("favour", decides, own, offer)
                    assert.are.same({}, wow.errors, where .. ", the favour")
                    -- ...and a passer-by.
                    setup = randomSetup()
                    boot(setup)
                    others, decides, own = randomBob(0.5, setup)
                    local passing = passerBy()
                    if passing then
                        assert.is_nil(others[passing.spell], where .. ": a passer-by over another's " .. passing.spell)
                    end
                    note("passerBy", decides, own, passing)
                    assert.are.same({}, wow.errors, where .. ", the passer-by")
                end
                for path, r in pairs(reached) do
                    assert.is_true(r.other or false, path .. ": the storm reached another's low copy, only the guard deciding")
                    assert.is_true(r.unreadable or false,
                        path .. ": the storm reached a low copy whose caster can't be read, only the guard deciding")
                    assert.is_true(r.renewed or false, path .. ": the storm renewed your own low copy")
                end
            end)
        end
    end)
end)
