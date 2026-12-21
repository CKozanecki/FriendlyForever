-- Spec: #45, #619
-- Every ID the weapon buffs use is Forever's own: WeaponBuffs.lua's items,
-- the spells they cast, the enchants they leave and a shaman's imbue ranks
-- are checked against scripts/data/forever-weapon-buffs.lua, which
-- scripts/gen_weapon_data.py generated from Forever's data
-- (docs/forever-facts.md, "Weapon buffs"); a warlock's Firestones,
-- Spellstones and Create spells (#619) against
-- scripts/data/forever-warlock-stones.lua, which scripts/read_warlock_stones.py
-- read from it ("Two weapon buffs on one hand"). Each kind's layer is its
-- enchant effect's: 54 a stone or oil, 360 an imbue. The simulated client's
-- own weapon items are checked against them too.
local wow = require("spec.support.wow")

local DATA = assert(loadfile(wow.ROOT .. "scripts/data/forever-weapon-buffs.lua"))()
local STONES = assert(loadfile(wow.ROOT .. "scripts/data/forever-warlock-stones.lua"))()
local TEMPORARY_EFFECT, IMBUE_EFFECT = 54, 360

-- The data's answer for an item: the spell it casts, and that spell's
-- { name, effect, enchant }.
local function ItemData(item)
    local stone = STONES.stones[item]
    if stone then return stone.spell, { name = stone.spellName, effect = stone.effect, enchant = stone.enchant } end
    local spell = DATA.items[item]
    return spell, spell and DATA.spells[spell]
end

describe("Weapon buffs' IDs", function()
    local ns
    before_each(function() ns = wow.boot() end)

    it("come from Forever's data: every item casts its listed spell, and every spell enchants", function()
        for key, kind in pairs(ns.WeaponBuffs.KINDS) do
            local layer = kind.imbue and IMBUE_EFFECT or TEMPORARY_EFFECT
            assert.are.equal(#(kind.items or kind.ranks), #kind.enchants, key .. ": an enchant for each")
            for i, pair in ipairs(kind.items or {}) do
                local item, spell = pair[1], pair[2]
                local cast, data = ItemData(item)
                assert.are.equal(spell, cast, key .. ": item " .. item)
                assert.is_table(data, key .. ": spell " .. spell)
                assert.are.equal(kind.enchants[i], data.enchant, key .. ": item " .. item .. "'s enchant")
                assert.are.equal(layer, data.effect, key .. ": item " .. item .. "'s layer (#619)")
            end
            for i, rank in ipairs(kind.ranks or {}) do
                local spell = DATA.spells[rank]
                assert.is_table(spell, key .. ": rank " .. rank)
                assert.are.equal(kind.label, spell.name, key .. ": rank " .. rank)
                assert.are.equal(kind.enchants[i], spell.enchant, key .. ": rank " .. rank .. "'s enchant")
                assert.are.equal(layer, spell.effect, key .. ": rank " .. rank .. "'s layer (#619)")
            end
        end
    end)

    it("give a warlock's stones their Create spells, each rank making one of the kind's (#619)", function()
        local listed = {}
        for key, kind in pairs(ns.WeaponBuffs.KINDS) do
            if kind.create then
                local items = {}
                for _, pair in ipairs(kind.items) do items[pair[1]] = true end
                for _, rank in ipairs(kind.create.ranks) do
                    local made = STONES.creates[rank]
                    assert.is_table(made, key .. ": rank " .. rank)
                    assert.are.equal(kind.create.name, made.name, key .. ": rank " .. rank)
                    assert.is_true(items[made.item], key .. ": rank " .. rank .. " makes item " .. made.item)
                    listed[rank] = true
                end
            end
        end
        for rank in pairs(STONES.creates) do assert.is_true(listed[rank], "Create rank " .. rank) end
    end)

    it("leave out nothing in the data, and list nothing twice", function()
        local listedItems, listedSpells = {}, {}
        for _, kind in pairs(ns.WeaponBuffs.KINDS) do
            for _, pair in ipairs(kind.items or {}) do
                assert.is_nil(listedItems[pair[1]], "item " .. pair[1])
                listedItems[pair[1]] = true
                listedSpells[pair[2]] = true
            end
            for _, rank in ipairs(kind.ranks or {}) do
                assert.is_nil(listedSpells[rank], "spell " .. rank)
                listedSpells[rank] = true
            end
        end
        for item in pairs(DATA.items) do assert.is_true(listedItems[item], "item " .. item) end
        for item, stone in pairs(STONES.stones) do
            assert.is_true(listedItems[item], "item " .. item)
            listedSpells[stone.spell] = nil -- not in DATA.spells
        end
        for spell in pairs(DATA.spells) do assert.is_true(listedSpells[spell], "spell " .. spell) end
    end)

    it("name each kind's spells as the kind: poisons, oils, stones", function()
        local patterns = {
            sharpening = "^Sharpen ", weightstone = "^Enhance Blunt Weapon", wizardOil = "Wizard Oil$",
            manaOil = "Mana Oil$", instantPoison = "^Instant Poison", deadlyPoison = "^Deadly Poison",
            cripplingPoison = "^Crippling Poison", mindNumbingPoison = "^Mind%-numbing Poison",
            woundPoison = "^Wound Poison", firestone = "^Firestone$", spellstone = "^Spellstone$",
        }
        for key, kind in pairs(ns.WeaponBuffs.KINDS) do
            for _, pair in ipairs(kind.items or {}) do
                local _, data = ItemData(pair[1])
                assert.is_truthy(data.name:find(patterns[key]), key .. ": " .. data.name)
            end
        end
    end)

    it("are the kinds the settings may hold, each in its layer's list, and no others (#619)", function()
        local settings = {}
        for list, imbue in pairs({ WEAPON_KINDS = false, WEAPON_IMBUE_KINDS = true }) do
            assert.are.equal("none", ns.Config[list][1], list)
            for _, key in ipairs(ns.Config[list]) do
                assert.is_nil(key ~= "none" and settings[key] or nil, key .. " is on both lists")
                settings[key] = true
                local kind = ns.WeaponBuffs.KINDS[key]
                if key ~= "none" then
                    assert.is_table(kind, key)
                    assert.are.equal(imbue, kind.imbue == true, key .. " is on " .. list)
                end
            end
        end
        for key in pairs(ns.WeaponBuffs.KINDS) do assert.is_true(settings[key], key) end
    end)

    it("let only an imbue and a stone or oil share a hand, as Blizzard names them (#619)", function()
        local KINDS = ns.WeaponBuffs.KINDS
        -- docs/forever-facts.md, "Two weapon buffs on one hand": the pairs
        -- Blizzard's deep dives name, and nothing else.
        local NAMED = {
            SHAMAN = { sharpening = true, weightstone = true, wizardOil = true },
            ROGUE = { sharpening = true, weightstone = true },
            WARLOCK = { wizardOil = true },
        }
        for a, kindA in pairs(KINDS) do
            for b, kindB in pairs(KINDS) do
                local imbue, stone = kindA, kindB
                if kindB.imbue then imbue, stone = kindB, kindA end
                local expected = imbue.imbue == true and not stone.imbue and NAMED[imbue.class][stone.key] == true
                assert.are.equal(expected, ns.WeaponBuffs.Stacks(kindA, kindB), a .. " with " .. b)
            end
        end
    end)

    it("match the simulated client's items, spells, enchants and layers", function()
        for item, info in pairs(wow.WEAPON_ITEMS) do
            local spell, data = ItemData(item)
            assert.are.equal(info.spell, spell, "item " .. item)
            assert.are.equal(info.spellName, data.name, "item " .. item)
            assert.are.equal(info.enchant, data.enchant, "item " .. item)
            assert.are.equal(info.imbue and IMBUE_EFFECT or TEMPORARY_EFFECT, data.effect, "item " .. item)
            if not STONES.stones[item] then
                assert.are.equal(wow.WEAPON_BUFF_SECONDS, data.seconds, "item " .. item)
            end
        end
        for spell, item in pairs(wow.CREATES) do
            assert.are.equal(item, STONES.creates[spell].item, "Create " .. spell)
            assert.are.equal(wow.SPELL_NAMES[spell], STONES.creates[spell].name, "Create " .. spell)
        end
        for spell, enchant in pairs(wow.IMBUES) do
            assert.are.equal(enchant, DATA.spells[spell].enchant, "imbue " .. spell)
            assert.are.equal(wow.SPELL_NAMES[spell], DATA.spells[spell].name, "imbue " .. spell)
        end
    end)

    it("include the owner's Rough Weightstone: enchant 19 in game (#45, 15 Nov)", function()
        assert.are.equal(3112, DATA.items[3239])
        assert.are.equal(19, DATA.spells[3112].enchant)
    end)
end)
