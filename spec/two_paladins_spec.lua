-- Spec: #611
-- Two paladins in a raid sort themselves out, with nothing shared between
-- their copies (#611, the owner's decision 15, 2026-12-21: the raid
-- Blessing split, the hand-set raid Blessings and the raid leader's
-- assignments are gone). In WoW Forever a player keeps one Blessing from
-- each paladin (#615), so buff mode's one-Blessing rule is enough: you give
-- each member one Blessing of yours, in your buff order, and a Blessing
-- another member (the other paladin) put up counts as worn, so it's left
-- alone and you give them your next one.
--
-- The other paladin here is Bob, raid1, whose copy follows the same rule.
-- The game isn't asked what Bob does: the spec plays him, and lands every
-- Blessing itself (the simulated client lands only group versions), as the
-- game does: a paladin's new Blessing replaces their old one on that player,
-- and the same Blessing from someone else replaces theirs.
local wow = require("spec.support.wow")
local random = require("spec.support.random")

local KINGS, WISDOM_1, MIGHT_1 = 20217, 19742, 19740
local ID = { kings = KINGS, wisdom = WISDOM_1, might = MIGHT_1 }
local KEY = { [KINGS] = "kings", [WISDOM_1] = "wisdom", [MIGHT_1] = "might" }
local MEMBERS = { "Bob-Lake", "Ann-Vale", "Cid-Rock", "Dot-Fern" }
local BOB = "raid1"

describe("Two paladins in a raid sort themselves out, sharing nothing (#611)", function()
    local ns
    -- model[token] = { [caster] = Blessing key }: what each member wears,
    -- the spec's own record, pushed into the game by Apply; since[token] =
    -- { [caster] = when it went up }. A caster is "player" (you), BOB, or
    -- STRANGER: a paladin outside the group, whom the game doesn't name.
    local model, since
    local TOKENS = { "player", "raid1", "raid2", "raid3", "raid4" }
    local STRANGER = "stranger"
    local FULL = 3600 -- a Blessing's time

    -- The caster as the game gives it: nil for the stranger.
    local function sourceOf(source)
        if source == STRANGER then return nil end
        return source
    end

    -- Put a member's Blessings into the game: on you, your own auras; on the
    -- others, their unit's.
    local function Apply(token)
        if token == "player" then
            for i = #wow.state.playerAuras, 1, -1 do
                if KEY[wow.state.playerAuras[i].spellId] then table.remove(wow.state.playerAuras, i) end
            end
            for source, key in pairs(model.player) do
                wow.gainBuff({ spellId = ID[key], sourceUnit = sourceOf(source), duration = FULL,
                    expirationTime = since.player[source] + FULL })
            end
            return
        end
        local u = wow.state.units[token]
        u.auras, u.auraSources, u.auraDurations, u.auraExpires = {}, {}, {}, {}
        for source, key in pairs(model[token]) do
            wow.wearBuff(token, ID[key], { source = sourceOf(source) or false, duration = FULL })
            for i, id in ipairs(u.auras) do
                if id == ID[key] then u.auraExpires[i] = since[token][source] + FULL end
            end
        end
    end

    -- Blessings whose time is up are gone, from the record as from the game.
    local function Prune()
        for _, token in ipairs(TOKENS) do
            local gone = false
            for source in pairs(model[token]) do
                if since[token][source] + FULL <= wow.now then
                    model[token][source], since[token][source], gone = nil, nil, true
                end
            end
            if gone then Apply(token) end
        end
    end

    -- source gives key to token, as the game lands it.
    local function Land(token, key, source)
        local worn = model[token]
        worn[source] = nil -- one Blessing from each paladin
        for other, k in pairs(worn) do
            if k == key then worn[other] = nil end -- the same Blessing from you replaces theirs
        end
        worn[source] = key
        since[token][source] = wow.now
        Apply(token)
    end

    local function boot(order)
        ns = wow.boot({ buffSelf = true, before = function(state)
            state.class = "PALADIN"
            state.knownSpells = { [KINGS] = true, [WISDOM_1] = true, [MIGHT_1] = true }
        end })
        ns.db.buffBack.buffOrder = order or { "kings", "wisdom", "might" }
        ns.db.buffBack.whoChoice = "new"
        for key in pairs(ID) do ns.db.buffBack.whoRaid[key] = { everyone = true } end
        _G.SlashCmdList.FRIENDLYFOREVER("buffmode on")
        wow.setGroup("raid", MEMBERS)
        for i = 1, #MEMBERS do
            local u = wow.state.units["raid" .. i]
            u.class, u.role = "PALADIN", "DAMAGER"
        end
        model, since = {}, {}
        for _, token in ipairs(TOKENS) do model[token], since[token] = {}, {} end
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.advance(0)
        ns.BuffButton.Refresh()
    end

    local function tokenOf(id)
        if id == wow.state.units.player.id then return "player" end
        for _, token in ipairs(TOKENS) do
            if wow.state.units[token].id == id then return token end
        end
    end

    -- One press of buff mode's key. A cast that went off lands, from you;
    -- returns { token, key, wore = what they wore before, left = each
    -- copy's time left then } or nil when nothing was cast.
    local function press()
        local before, now = #wow.casts, wow.now
        local record = {}
        for _, token in ipairs(TOKENS) do
            record[token] = { wore = {}, left = {} }
            for source, k in pairs(model[token]) do
                record[token].wore[source] = k
                record[token].left[source] = since[token][source] + FULL - now
                record[token].since = record[token].since or {}
                record[token].since[source] = since[token][source]
            end
        end
        wow.pressKey("MOUSEWHEELUP")
        local cast = wow.casts[before + 1]
        wow.advance(1)
        if not cast or cast.failed then return nil end
        local token = tokenOf(cast.target)
        assert.is_not_nil(token, "cast at someone not in the raid: " .. tostring(cast.target))
        local given = { token = token, key = KEY[cast.id], wore = record[token].wore, left = record[token].left,
            since = record[token].since or {} }
        Land(token, given.key, "player")
        ns.BuffButton.Refresh()
        return given
    end

    -- Bob's copy, by the same rule: his first Blessing in his order that
    -- token doesn't wear, unless they wear one of his already. Returns
    -- whether he gave one.
    local function bobGives(token, order)
        if model[token][BOB] then return false end
        for _, key in ipairs(order) do
            local worn = false
            for _, k in pairs(model[token]) do
                if k == key then worn = true end
            end
            if not worn then
                Land(token, key, BOB)
                ns.BuffButton.Refresh()
                return true
            end
        end
        return false
    end

    -- Everyone ends with one Blessing from you and one from Bob, different.
    local function settledWell(label)
        for _, token in ipairs(TOKENS) do
            local mine, his = model[token].player, model[token][BOB]
            assert.is_not_nil(mine, label .. ": " .. token .. " has none of yours")
            assert.is_not_nil(his, label .. ": " .. token .. " has none of Bob's")
            assert.are_not.equal(mine, his, label .. ": " .. token)
        end
    end

    it("Bob gave everyone Kings first: you give your next Blessing, never Kings over his (white)", function()
        boot()
        for _, token in ipairs(TOKENS) do Land(token, "kings", BOB) end
        ns.BuffButton.Refresh()
        local given = {}
        for _ = 1, 8 do
            local g = press()
            if not g then break end
            given[#given + 1] = g.key
        end
        assert.are.same({ "wisdom", "wisdom", "wisdom", "wisdom", "wisdom" }, given)
        assert.is_nil(press(), "everyone has one of yours")
        settledWell("after you")
        assert.are.same({}, wow.errors)
    end)

    it("you gave first: Bob's copy gives another, and your button has nothing left to give (white)", function()
        boot()
        for _ = 1, 8 do
            if not press() then break end
        end
        for _, token in ipairs(TOKENS) do assert.are.equal("kings", model[token].player, token) end
        for _, token in ipairs(TOKENS) do assert.is_true(bobGives(token, { "kings", "wisdom", "might" }), token) end
        for _, token in ipairs(TOKENS) do assert.are.equal("wisdom", model[token][BOB], token) end
        assert.is_nil(press(), "Bob's Wisdom is left alone, and Might would replace your Kings")
        settledWell("after both")
    end)

    it("both gave Kings at once, and Bob's landed last: you give another, never Kings over his again (white)",
        function()
        boot()
        local first = press()
        assert.are.same({ "player", "kings" }, { first.token, first.key }, "you come first (#198)")
        Land("player", "kings", BOB) -- his press landed after yours, and replaced it
        ns.BuffButton.Refresh()
        local again = press()
        assert.is_not_nil(again)
        if again.token == "player" then
            assert.are.equal("wisdom", again.key, "Kings is his now: yours is Wisdom")
        end
        for _ = 1, 8 do
            if not press() then break end
        end
        assert.are_not.equal("kings", model.player.player)
        assert.are.equal("kings", model.player[BOB])
    end)

    it("Bob's Kings running low is still his: you give Wisdom, never Kings over it (white, top-up #42)", function()
        boot()
        for _, token in ipairs(TOKENS) do Land(token, "kings", BOB) end
        wow.advance(3400) -- 200 s left: under the Top up time
        ns.BuffButton.Refresh()
        for _ = 1, 5 do
            local g = press()
            assert.is_not_nil(g)
            assert.are.equal("wisdom", g.key, g.token)
        end
        assert.is_nil(press())
    end)

    it("a round doesn't recast Bob's Kings: you give Wisdom (white, rounds #256)", function()
        boot()
        for _, token in ipairs(TOKENS) do Land(token, "kings", BOB) end
        wow.advance(1200) -- his went up 20 minutes before the round
        wow.enterDungeon(409, "Molten Core", "raid")
        wow.advance(0)
        ns.BuffButton.Refresh()
        for _ = 1, 5 do
            local g = press()
            assert.is_not_nil(g)
            assert.are.equal("wisdom", g.key, g.token)
        end
        assert.is_nil(press())
    end)

    it("your aura on them is no Blessing of yours: they're still given one (white)", function()
        boot()
        -- Devotion Aura (rank 1, 465) shows on everyone in its reach, cast
        -- by you; it's another family, so it never counts as your Blessing.
        for _, token in ipairs(TOKENS) do
            if token == "player" then
                wow.gainBuff({ spellId = 465, sourceUnit = "player", duration = 0, expirationTime = 0 })
            else
                wow.wearBuff(token, 465, { source = "player", duration = 0 })
            end
        end
        local first = press()
        assert.are.same({ "player", "kings" }, { first.token, first.key })
        assert.are.same({ "raid1", "kings" }, { press().token, model.raid1.player })
    end)

    it("a storm of presses, in any order, with races, a stranger, time passing and a round, never casts over "
        .. "another's Blessing, and ends with each member wearing one from each paladin, different (red)", function()
        local reach = { mine = 0, bob = 0, race = 0, replacedYours = 0, stranger = 0, bobLow = 0, bobLowFirst = 0,
            bobRound = 0, bobRoundFirst = 0, topUp = 0, dispelled = 0 }
        local ORDERS = {
            { "kings", "wisdom", "might" }, { "wisdom", "kings", "might" }, { "might", "wisdom", "kings" },
            { "kings", "might", "wisdom" },
        }
        local LOW = 300 -- the Top up time, and how far before a round a buff is old (SYNCED_SECONDS)
        local function rank(order, key)
            for i, k in ipairs(order) do
                if k == key then return i end
            end
        end
        for _, seed in ipairs({ 1, 2, 3, 4, 5, 6 }) do
            random.seed(seed)
            local myOrder, bobOrder = ORDERS[random.random(#ORDERS)], ORDERS[random.random(#ORDERS)]
            boot(myOrder)
            local roundAt -- when you entered the raid instance (a round began; nobody pulls, so it lasts)
            local roundFirst = 0 -- this seed's presses in the round case (below)

            -- One press, judged on what they wore before the cast, from the spec's record.
            local function judgedPress(label)
                local g = press()
                if not g then return nil end
                reach.mine = reach.mine + 1
                label = string.format("seed %d %s: you gave %s to %s", seed, label, g.key, g.token)
                -- Your own copy may be topped up; never another of yours on top.
                assert.is_true(g.wore.player == nil or g.wore.player == g.key,
                    label .. " over your " .. tostring(g.wore.player))
                if g.wore.player == g.key then reach.topUp = reach.topUp + 1 end
                for source, k in pairs(g.wore) do
                    if source ~= "player" then
                        assert.are_not.equal(g.key, k, label .. " over " .. source .. "'s")
                        -- The states the rule must hold in, giving them a new one of
                        -- yours: Bob's copy running low or old at a round, or a
                        -- stranger's. "First": his key comes before the one you
                        -- gave in your order, so a cast over his would have given it.
                        if g.wore.player == nil then
                            local first = rank(myOrder, k) < rank(myOrder, g.key)
                            if source == BOB and g.left[source] < LOW then
                                reach.bobLow = reach.bobLow + 1
                                if first then reach.bobLowFirst = reach.bobLowFirst + 1 end
                            end
                            if source == BOB and roundAt and g.since[source] < roundAt - LOW then
                                reach.bobRound = reach.bobRound + 1
                                if first then
                                    reach.bobRoundFirst = reach.bobRoundFirst + 1
                                    roundFirst = roundFirst + 1
                                end
                            end
                            if source == STRANGER then reach.stranger = reach.stranger + 1 end
                        end
                    end
                end
                return g
            end

            -- Someone loses yours and wears Bob's copy of your first Blessing,
            -- put up before the round and far from running low: the round case.
            local function stageRound()
                local token = TOKENS[random.random(#TOKENS)]
                local at = roundAt - LOW - random.random(30, 600)
                if at + FULL - wow.now < 2 * LOW then return end -- it would be running low
                model[token].player, since[token].player = nil, nil
                Land(token, myOrder[1], BOB)
                since[token][BOB] = at
                Apply(token)
                ns.BuffButton.Refresh()
                -- You press on, as anyone entering an instance does; a note
                -- ("Already done by Bob") holds the key a moment, so look again.
                for i = 1, #TOKENS do
                    if not judgedPress("in the round, press " .. i) then
                        wow.advance(ns.BuffButton.RECHECK_SECONDS)
                        ns.BuffButton.Refresh()
                        if not judgedPress("in the round, press " .. i .. ", again") then break end
                    end
                end
            end

            local function enterRound()
                roundAt = wow.now
                wow.enterDungeon(409, "Molten Core", "raid")
                wow.advance(0)
                stageRound()
            end

            for step = 1, 60 do
                Prune()
                if step == 30 and not roundAt then enterRound() end
                local roll = random.random(1, 12)
                if roll <= 4 then
                    judgedPress("step " .. step)
                elseif roll <= 6 then
                    if bobGives(TOKENS[random.random(#TOKENS)], bobOrder) then reach.bob = reach.bob + 1 end
                elseif roll == 7 then
                    -- A race: Bob's press went out before he saw yours, so his
                    -- first Blessing lands whatever you gave (and may replace it).
                    local token = TOKENS[random.random(#TOKENS)]
                    if not model[token][BOB] then
                        if model[token].player == bobOrder[1] then reach.replacedYours = reach.replacedYours + 1 end
                        Land(token, bobOrder[1], BOB)
                        ns.BuffButton.Refresh()
                        reach.race = reach.race + 1
                    end
                elseif roll == 8 then
                    -- A paladin outside the group, with no addon, gives anyone any Blessing.
                    local token = TOKENS[random.random(#TOKENS)]
                    Land(token, ORDERS[1][random.random(3)], STRANGER)
                    ns.BuffButton.Refresh()
                elseif roll == 9 then
                    -- Time passes: up to most of a Blessing's hour.
                    wow.advance(random.random(60, FULL - 200))
                    Prune()
                    ns.BuffButton.Refresh()
                elseif roll == 10 then
                    if not roundAt then enterRound() else stageRound() end
                elseif roll == 11 then
                    -- Someone loses your Blessing (dispelled, or cancelled).
                    local token = TOKENS[random.random(#TOKENS)]
                    if model[token].player then
                        model[token].player, since[token].player = nil, nil
                        Apply(token)
                        ns.BuffButton.Refresh()
                        reach.dispelled = reach.dispelled + 1
                    end
                else
                    -- Someone wears a Blessing Bob gave them long ago (before
                    -- they joined, say), near its end, and lost yours.
                    local token = TOKENS[random.random(#TOKENS)]
                    if not model[token][BOB] then
                        model[token].player, since[token].player = nil, nil
                        Land(token, ORDERS[1][random.random(3)], BOB)
                        since[token][BOB] = wow.now - FULL + random.random(20, LOW - 20)
                        Apply(token)
                        ns.BuffButton.Refresh()
                    end
                end
            end
            -- Then both finish, Bob as his copy would and you by the key. A
            -- note ("Already done by Bob") holds the key for a moment, so look
            -- again before deciding nothing is left.
            for round = 1, 20 do
                Prune()
                local any = false
                for _, token in ipairs(TOKENS) do
                    if bobGives(token, bobOrder) then any = true end
                end
                while judgedPress("settling " .. round) do any = true end
                if not any then
                    wow.advance(ns.BuffButton.RECHECK_SECONDS)
                    Prune()
                    ns.BuffButton.Refresh()
                    while judgedPress("settling " .. round .. ", again") do any = true end
                end
                if not any then break end
            end
            assert.is_true(roundFirst > 0, "seed " .. seed .. ": the round case never happened")
            settledWell("seed " .. seed)
            for _, cast in ipairs(wow.casts) do assert.is_nil(cast.failed, "seed " .. seed) end
            assert.are.same({}, wow.errors, "seed " .. seed)
        end
        for what, n in pairs(reach) do assert.is_true(n > 0, what .. " never happened") end
    end)
end)
