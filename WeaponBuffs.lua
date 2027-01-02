-- Weapon buffs (#45, off by default): in buff mode, once the
-- button has nothing left for favours, your group or your own self-buffs,
-- it offers to put a weapon buff on a hand of yours that lacks one. Each
-- hand has two layers (#619): a stone or oil (a sharpening stone, a
-- weightstone, a wizard or mana oil), and an imbue (a rogue's poison, a
-- shaman's weapon imbue, a warlock's Firestone or Spellstone). You choose
-- one kind per layer per hand (buffBack.weaponMain and weaponOff for stones
-- and oils, weaponMainImbue and weaponOffImbue for imbues); the best rank of
-- it you carry and can use is offered, the imbue first. One press, one
-- application, through the same secure button: a click for a stone, oil,
-- poison, Firestone or Spellstone, as buff mode's key never uses an item
-- (the owner, #544: BuffButton.KeyWaits); the key or a click for a spell (a
-- shaman's imbue, or Create Firestone or Create Spellstone when you carry
-- none). Nothing here uses or casts anything.
--
-- The press: "/use item:<id>" then "/use 16" (main hand) or "/use 17" (off
-- hand), built from fixed text and two whole numbers, the item one of the
-- listed IDs below; a shaman's "/cast [@player,nodead] <imbue>" then
-- "/use 16", by the name the client gives the rank you know; or a warlock's
-- "/cast Create Firestone" (or Spellstone) alone. Forever's data gives the
-- imbues (and poisons, Firestones and Spellstones) another enchant effect
-- than Classic's (#409), so whether the game then waits for a weapon to be
-- picked is unknown: "/use 16" picks the main hand if it does, and does
-- nothing if it doesn't, as that weapon has no Use of its own (Q6 holds for
-- imbues too).
--
-- Two layers on one hand (#619; docs/forever-facts.md, "Two weapon buffs on
-- one hand"): an imbue and a stone or oil share a hand; two of the same
-- layer don't, and a layer that holds one is never offered another (the
-- owner, #620). Blizzard names only some of the pairs, so if the game takes
-- the hand's other weapon buff off as one goes on, that pair isn't offered
-- together again until you log in or reload: it costs you one, not one a
-- press (Look and Judge, below, which don't take one that ran out, or that
-- you cancelled, for that). Which kind is on a hand is read from its enchant ID; one
-- that isn't one of ours shares its hand with nothing.
--
-- What it reads, and what "can't tell" does (the owner's decisions on #45):
--   your weapons' enchants: C_Item.GetWeaponEnchantInfo(hand), each hand's
--   list of { hasEnchant, enchantType, enchantID, ... } (#619: Blizzard's
--   own buff frame reads it, one icon per entry). enchantType 2
--   (Temporary) is the stone or oil layer, 3 (Imbue) the imbue layer, 1
--   (Permanent) neither. Only a list whose every entry reads plainly says
--   which layers are bare; a secret, no such function, an error, junk, two
--   of one layer, or a type that is none of these, means can't tell, and
--   nothing is offered for that hand. (The old GetWeaponEnchantInfo() gives
--   one enchant per hand, an imbue before a stone, so it can't tell the
--   layers apart.) A running enchant is never topped up: replacing one
--   makes the game ask "Replace?" (Q4);
--   the weapon in the hand: GetInventoryItemID, and the client must say it
--   is a weapon (item class 2). A shield, a held item or an empty hand gets
--   nothing, silently;
--   its own Use effect (Q6): a weapon with one, or one that can't be read,
--   gets no item, as a "/use 16" the item didn't prepare would fire it;
--   your bags: the item's count (as group versions' reagents, #41), and
--   whether you can use it (an oil's level);
--   resting (#449, the owner's decision): while the game says you're
--   resting (IsResting(): a city, an inn, a town with one), nothing is
--   offered, as a weapon buff costs money and is put on before a fight, not
--   in town. Only an answer of exactly false is "not resting"; anything else
--   (a secret, no such function, an error, junk) counts as resting. It is
--   settled either way, so it never keeps buff mode on. Self-buffs and solo
--   buff mode (#426) don't read it;
--   forms (Q3, the owner's choice B): offered in a form too, a druid's or
--   Ghost Wolf. A press may drop you out of the form to apply it, as using it
--   by hand does (the game's own unshift); the macro never cancels a form
--   itself. If the game refuses instead, the press shows its reason.
--
-- Where the IDs come from: docs/forever-facts.md ("Weapon buffs", and "Two
-- weapon buffs on one hand" for Firestone and Spellstone).
local _, ns = ...
local Util = ns.Util

local WeaponBuffs = {}
ns.WeaponBuffs = WeaponBuffs

-- After a weapon buff lands, how long its hand counts as done even if the
-- game doesn't show it yet.
WeaponBuffs.JUST_GIVEN_SECONDS = 10
-- A weapon buff that left a hand and one that went on this close together are
-- one change, and so is the event that says so (#620).
WeaponBuffs.TOGETHER_SECONDS = 0.2
-- One with less than this left when it went may have run out (#620).
local RAN_OUT_SECONDS = 1
-- Right-click skips your weapon buffs for this long.
WeaponBuffs.SKIP_SECONDS = 300
-- A hand the game refused waits this long, so the next press tries the other.
WeaponBuffs.HELD_BACK_SECONDS = 15
-- Refused this many times in a row for the same weapon and kind (a stone
-- that doesn't suit the weapon, say: which suits which is #409), the hand is
-- left alone for STOP_SECONDS, or until its weapon or its kind changes, and
-- counts as settled meanwhile. A refusal that passes by itself (pressed while
-- moving) costs minutes, not the session: "in a row" ends whenever the hand
-- reads as covered (put on by hand, say), and the stop runs out.
WeaponBuffs.REFUSALS_TO_STOP = 2
WeaponBuffs.STOP_SECONDS = 300

-- The Buff Back settings the Weapon buffs page shows. The Buff Back tab's
-- Reset leaves them as they are (Core.lua's ns.ResetType, #425).
WeaponBuffs.FIELDS = { "weaponBuffs", "weaponMain", "weaponOff", "weaponMainImbue", "weaponOffImbue" }

-- The hands: inventory slot, its place in C_Item.GetWeaponEnchantInfo
-- (Enum.WeaponSlot), the words for it, and its two settings: the stone or
-- oil (field), and the imbue (imbueField).
WeaponBuffs.HANDS = {
    { slot = 16, weaponSlot = 0, words = "main hand", field = "weaponMain", imbueField = "weaponMainImbue" },
    { slot = 17, weaponSlot = 1, words = "off hand", field = "weaponOff", imbueField = "weaponOffImbue" },
}

-- The game's enchant types (Enum.ItemEnchantType) and the layer each is.
local TEMPORARY, IMBUE, PERMANENT = 2, 3, 1

-- What each kind is: its items as { item ID, the spell the item casts },
-- best first; or a shaman's imbue, its spell's ranks, best first; and the
-- enchant ID each item or rank leaves, in the same order. imbue: of the
-- imbue layer (else a stone or oil). class: only that class may choose it;
-- mainHand: the main hand only. create: a warlock's stone's Create spell,
-- its ranks best first, cast when you carry none. Every ID is Forever's own
-- (see the facts file), checked by spec/weaponbuffs_data_spec.lua.
WeaponBuffs.KINDS = {
    sharpening = { label = "Sharpening stone", items = {
        { 18262, 22756 }, { 12404, 16138 }, { 7964, 9900 }, { 2871, 2830 }, { 2863, 2829 }, { 2862, 2828 } },
        enchants = { 2506, 1643, 483, 14, 13, 40 } },
    weightstone = { label = "Weightstone", items = {
        { 12643, 16622 }, { 7965, 9903 }, { 3241, 3114 }, { 3240, 3113 }, { 3239, 3112 } },
        enchants = { 1703, 484, 21, 20, 19 } },
    wizardOil = { label = "Wizard oil", items = {
        { 20749, 25122 }, { 20750, 25121 }, { 20746, 25119 }, { 20744, 25117 } },
        enchants = { 2628, 2627, 2626, 2623 } },
    manaOil = { label = "Mana oil", items = { { 20748, 25123 }, { 20747, 25120 }, { 20745, 25118 } },
        enchants = { 2629, 2625, 2624 } },
    instantPoison = { label = "Instant Poison", class = "ROGUE", imbue = true, items = {
        { 8928, 11340 }, { 8927, 11339 }, { 8926, 11338 }, { 6950, 8688 }, { 6949, 8686 }, { 6947, 8679 } },
        enchants = { 625, 624, 623, 325, 324, 323 } },
    deadlyPoison = { label = "Deadly Poison", class = "ROGUE", imbue = true, items = {
        { 20844, 25351 }, { 8985, 11356 }, { 8984, 11355 }, { 2893, 2824 }, { 2892, 2823 } },
        enchants = { 2630, 627, 626, 8, 7 } },
    cripplingPoison = { label = "Crippling Poison", class = "ROGUE", imbue = true,
        items = { { 3776, 11202 }, { 3775, 3408 } }, enchants = { 603, 22 } },
    mindNumbingPoison = { label = "Mind-numbing Poison", class = "ROGUE", imbue = true, items = {
        { 9186, 11399 }, { 6951, 8693 }, { 5237, 5761 } }, enchants = { 643, 23, 35 } },
    woundPoison = { label = "Wound Poison", class = "ROGUE", imbue = true, items = {
        { 10922, 13227 }, { 10921, 13226 }, { 10920, 13225 }, { 10918, 13219 } }, enchants = { 706, 705, 704, 703 } },
    rockbiter = { label = "Rockbiter Weapon", class = "SHAMAN", mainHand = true, imbue = true,
        ranks = { 16316, 16315, 16314, 10399, 8019, 8018, 8017 }, enchants = { 1664, 683, 1663, 503, 1, 6, 29 } },
    flametongue = { label = "Flametongue Weapon", class = "SHAMAN", mainHand = true, imbue = true,
        ranks = { 16342, 16341, 16339, 8030, 8027, 8024 }, enchants = { 1666, 1665, 523, 3, 4, 5 } },
    frostbrand = { label = "Frostbrand Weapon", class = "SHAMAN", mainHand = true, imbue = true,
        ranks = { 16356, 16355, 10456, 8038, 8033 }, enchants = { 1668, 1667, 524, 12, 2 } },
    windfury = { label = "Windfury Weapon", class = "SHAMAN", mainHand = true, imbue = true,
        ranks = { 16362, 10486, 8235, 8232 }, enchants = { 1669, 525, 284, 283 } },
    -- A Firestone or Spellstone: the main hand only. A warlock has no second
    -- weapon to put one on (#620, docs/forever-facts.md).
    firestone = { label = "Firestone", class = "WARLOCK", mainHand = true, imbue = true, items = {
        { 13701, 17949 }, { 13700, 17947 }, { 13699, 17945 }, { 1254, 758 } }, enchants = { 1825, 1824, 1823, 1803 },
        create = { name = "Create Firestone", ranks = { 17953, 17952, 17951, 6366 } } },
    spellstone = { label = "Spellstone", class = "WARLOCK", mainHand = true, imbue = true, items = {
        { 13603, 1237159 }, { 13602, 1237156 }, { 5522, 1237152 } }, enchants = { 8061, 8060, 8059 },
        create = { name = "Create Spellstone", ranks = { 17728, 17727, 2362 } } },
}
-- [enchant ID] = the kind that leaves it; [create key] = the kind a Create
-- spell makes (an offer's weaponKind for it, so its refusals count apart).
local KIND_OF_ENCHANT, CREATE_OF = {}, {}
for key, kind in pairs(WeaponBuffs.KINDS) do
    kind.key = key
    for _, enchant in ipairs(kind.enchants) do KIND_OF_ENCHANT[enchant] = kind end
    if kind.create then
        kind.create.key = key .. "Create"
        kind.create.handListed = true -- "/cast <name>" only for a rank the client names so (#350)
        CREATE_OF[kind.create.key] = kind
    end
end

-- The listed items, [item ID] = the spell it casts: the only items a macro is built for.
local ITEM_SPELL = {}
for _, kind in pairs(WeaponBuffs.KINDS) do
    for _, pair in ipairs(kind.items or {}) do ITEM_SPELL[pair[1]] = pair[2] end
end

-- The game's item class for weapons (Enum.ItemClass.Weapon).
local WEAPON_CLASS = 2

-- [slot .. layer] = { at = GetTime(), kind } a weapon buff of kind (true:
-- unknown) landed there: until the game shows it, that layer counts as
-- holding it (#619)
local justGiven = {}
-- Pairs the game turned out not to let share a hand (#620; see Look):
-- [imbue's key .. "/" .. stone or oil's key] = true
local apart = {}
local seen = {}      -- [slot] = { layers, ends, weapon }: each hand at its last look; nil when it couldn't be read
local moved = {}     -- [slot] = { lost, came }, each { kind, at = GetTime() }: what last left the hand, and went on
local changedAt      -- GetTime() the game last said a weapon's enchants changed
-- [slot .. layer] = { weapon = item ID, kind = kind key, count, at = GetTime() }: the game's refusals
local refused = {}
local skippedAt      -- GetTime() you right-clicked a weapon buff
local said = {}      -- reasons said in debug, while they hold

-- A kind's layer, by its key or its Create spell's key: true for the imbue layer.
local function LayerOf(key)
    local kind = WeaponBuffs.KINDS[key] or CREATE_OF[key]
    return kind ~= nil and kind.imbue == true
end

-- Where a hand's refusals for a layer are kept: each layer counts its own.
local function RefusalKey(slot, imbue)
    return slot .. (imbue and "imbue" or "stone")
end

local function Recently(at, seconds)
    return at ~= nil and GetTime() - at < seconds
end

-- The kind that landed a moment ago in a hand's layer (imbue: the imbue
-- layer), if any.
local function Landed(slot, imbue)
    local given = justGiven[RefusalKey(slot, imbue)]
    if given and Recently(given.at, WeaponBuffs.JUST_GIVEN_SECONDS) then return given.kind end
    return nil
end

-- An imbue and a stone or oil (kinds, in either order), as apart's key.
local function PairKey(a, b)
    if b.imbue then a, b = b, a end
    return a.key .. "/" .. b.key
end

-- All of fn's answers, as { n = count, ... }, or nil when it can't be asked
-- (no such function, or an error). A secret answer is kept as it is: each
-- use below checks for one before it compares anything.
local function Pack(ok, ...)
    if not ok then return nil end
    return { n = select("#", ...), ... }
end
local function Answers(fn, ...)
    if type(fn) ~= "function" then return nil end
    return Pack(pcall(fn, ...))
end

-- A readable whole number above 0, or nil.
local function Id(value)
    if Util.IsSecret(value) or type(value) ~= "number" then return nil end
    if value ~= value or value < 1 or value ~= math.floor(value) then return nil end
    return value
end

-- A setting of the Buff Back section; one lost mid-session reads as off (#387).
local function Setting(field)
    local cfg = ns.db and ns.db.buffBack
    if type(cfg) ~= "table" then return nil end
    return cfg[field]
end

-- The kind chosen for a hand's layer (imbue: the imbue layer), if your
-- class may use it there.
local function ChosenKind(hand, class, imbue)
    local key = Setting(imbue and hand.imbueField or hand.field)
    local kind = type(key) == "string" and WeaponBuffs.KINDS[key] or nil
    if not kind then return nil end
    if (kind.imbue == true) ~= imbue then return nil end
    if kind.class and kind.class ~= class then return nil end
    if kind.mainHand and hand.slot ~= 16 then return nil end
    return kind
end

-- The kinds of a layer (imbue: the imbue layer) your class may choose for a
-- hand, in the options' order; with no class (it can't be read), every class's.
function WeaponBuffs.KindsFor(class, slot, imbue)
    local out = {}
    for _, key in ipairs(imbue and ns.Config.WEAPON_IMBUE_KINDS or ns.Config.WEAPON_KINDS) do
        local kind = WeaponBuffs.KINDS[key]
        if kind and (kind.imbue == true) == (imbue == true)
            and (class == nil or not kind.class or kind.class == class) and not (kind.mainHand and slot ~= 16) then
            out[#out + 1] = key
        end
    end
    return out
end

-- Why you can't have a weapon buff now (dead, mounted, on a flight path),
-- or nil; and whether that passes by itself (true: not settled). Anything
-- the game won't say is "can't tell", except riding: one that can't be read
-- isn't riding (Util.Riding). A form is no reason (Q3).
local function YouCant()
    local dead = Util.ReadGameValues(UnitIsDeadOrGhost, "player")
    if dead == true then return "you're dead", true end
    if dead ~= false then return "can't tell whether you're dead", true end
    -- Mounted or on a flight path: the one check the button uses (#589).
    -- Settled: you chose to ride. One that can't be read isn't riding.
    local riding = Util.Riding()
    if riding then return riding, false end
end

-- Why nothing is offered while you rest (#449), or nil when the game says
-- you aren't: only false is "not resting" (see the top).
local function Resting()
    local resting = Util.ReadGameValues(IsResting)
    if resting == false then return nil end
    if resting == true then return "you're resting" end
    return "can't tell whether you're resting"
end

-- What a hand's two layers hold, from C_Item.GetWeaponEnchantInfo (see the
-- top): { stone = layer, imbue = layer }, where each is false when bare, or
-- the kind on it (KINDS), or true when it holds an enchant that isn't one of
-- ours or can't be named; nil when the game's answer can't tell them apart.
-- And when each runs out, { stone = GetTime(), imbue = GetTime() }, without
-- one the game doesn't say.
local function Layers(hand)
    local got = Answers(C_Item and C_Item.GetWeaponEnchantInfo, hand.weaponSlot)
    local list = got and got[1]
    if Util.IsSecret(list) or type(list) ~= "table" then return nil end
    local layers, ends = { stone = false, imbue = false }, {}
    for _, entry in pairs(list) do
        if Util.IsSecret(entry) or type(entry) ~= "table" then return nil end
        local has, kind = entry.hasEnchant, entry.enchantType
        if Util.IsSecret(has) or type(has) ~= "boolean" then return nil end
        if has then
            if Util.IsSecret(kind) or type(kind) ~= "number" then return nil end
            if kind ~= PERMANENT then
                local layer = (kind == TEMPORARY and "stone") or (kind == IMBUE and "imbue") or nil
                if not layer or layers[layer] then return nil end
                local id = Id(entry.enchantID)
                local found = id and KIND_OF_ENCHANT[id] or true
                -- One of ours in the other layer: the game's answer isn't the one read here.
                if found ~= true and (found.imbue == true) ~= (layer == "imbue") then return nil end
                layers[layer] = found
                local left = entry.timeLeft -- milliseconds
                if not Util.IsSecret(left) and type(left) == "number" then ends[layer] = GetTime() + left / 1000 end
            end
        end
    end
    return layers, ends
end

-- Which weapon is in a hand, told apart from another of the same kind, or
-- nil when the game won't say.
local function WeaponGUID(hand)
    local at = Answers(ItemLocation and ItemLocation.CreateFromEquipmentSlot, ItemLocation, hand.slot)
    local guid = at and Util.ReadGameValues(C_Item and C_Item.GetItemGUID, at[1])
    return type(guid) == "string" and guid or nil
end

local function Together(a, b)
    return a ~= nil and b ~= nil and math.abs(a - b) <= WeaponBuffs.TOGETHER_SECONDS
end

-- Whether the game just took one weapon buff off a hand as another went on:
-- that pair doesn't share a hand, so it isn't offered together again until
-- you log in or reload (the owner, #620). Only when both happened as the game
-- said the enchants changed, and the first one's layer is bare now. One you
-- cancel has its own change, at its own moment; one you replace with another
-- doesn't leave its layer bare.
local function Judge(slot)
    local lost, came = moved[slot].lost, moved[slot].came
    if not (lost and came and Together(lost.at, came.at) and Together(came.at, changedAt)) then return end
    if seen[slot].layers[lost.kind.imbue and "imbue" or "stone"] ~= false then return end
    local pair = PairKey(lost.kind, came.kind)
    if apart[pair] then return end
    apart[pair] = true
    ns.Reports.OnWeaponPair(slot, lost.kind, came.kind) -- it was offered as one that stays (#642)
end

-- Layers(hand), keeping what left the hand and what went on since the last
-- look (#620). Anything that could have another reason isn't kept: a hand or
-- a weapon that can't be read, then or now; another weapon in the hand; a
-- buff that ran out (or may have: the game doesn't say when it ends); and a
-- fight, where a poison's charges get used up.
local function Look(hand)
    local slot = hand.slot
    local layers, ends = Layers(hand)
    local weapon = layers and WeaponGUID(hand)
    local before = seen[slot]
    seen[slot] = weapon and { layers = layers, ends = ends, weapon = weapon } or nil
    if not (weapon and before and before.weapon == weapon) or InCombatLockdown() then
        moved[slot] = nil
        return layers
    end
    moved[slot] = moved[slot] or {}
    local now = GetTime()
    for layer, is in pairs(layers) do
        local was, ending = before.layers[layer], before.ends[layer]
        if is == false and type(was) == "table" and ending and ending - now > RAN_OUT_SECONDS then
            moved[slot].lost = { kind = was, at = now }
        elseif was == false and type(is) == "table" then
            moved[slot].came = { kind = is, at = now }
        end
    end
    Judge(slot)
    return layers
end

-- Look at both hands. While weapon buffs are off nobody looks, so forget what
-- was seen: what changes meanwhile isn't one change (#620).
local function LookAtHands()
    if Setting("weaponBuffs") ~= true then
        seen = {}
        return
    end
    for _, hand in ipairs(WeaponBuffs.HANDS) do Look(hand) end
end

-- The game says a weapon's enchants changed: look at once, so each change is
-- seen by itself (#620). It doesn't say which hand, or what changed.
function WeaponBuffs.OnEnchantChanged()
    changedAt = GetTime()
    LookAtHands()
end

-- The game says a hand's weapon changed, perhaps without saying that its
-- enchants did: look, but learn nothing from it (#620).
WeaponBuffs.OnWeaponChanged = LookAtHands

-- The weapon in a hand: its item ID; false when the hand holds no weapon;
-- nil when that can't be told.
local function WeaponIn(hand)
    local got = Answers(GetInventoryItemID, "player", hand.slot)
    if not got then return nil end
    local item = got[1]
    if item == nil then return false end
    item = Id(item)
    if not item then return nil end
    local info = Answers(C_Item and C_Item.GetItemInfoInstant, item) or Answers(GetItemInfoInstant, item)
    local class = info and info[6]
    if Util.IsSecret(class) or type(class) ~= "number" then return nil end
    if class ~= WEAPON_CLASS then return false end
    return item
end

-- Whether a weapon has its own Use effect: true, false, or nil (can't tell).
local function HasUse(item)
    local got = Answers(C_Item and C_Item.GetItemSpell, item) or Answers(GetItemSpell, item)
    if not got then return nil end
    local name = got[1]
    if name == nil then return false end
    if Util.IsSecret(name) then return nil end
    return true
end

-- How many of an item you carry, or nil when it can't be read.
local function Count(item)
    local count = Util.ReadGameValues(C_Item and C_Item.GetItemCount, item)
    if count == nil then count = Util.ReadGameValues(GetItemCount, item) end
    if type(count) ~= "number" or count ~= count then return nil end
    return count
end

-- Whether you can use an item: true, false, or nil (can't tell).
local function UsableItem(item)
    local usable = Util.ReadGameValues(C_Item and C_Item.IsUsableItem, item)
    if usable == nil then usable = Util.ReadGameValues(IsUsableItem, item) end
    if usable == true or usable == false then return usable end
    return nil
end

-- The client's name for an item, or the kind's own words.
local function ItemName(item, kind)
    local name = Util.ReadGameValues(C_Item and C_Item.GetItemNameByID, item)
    if type(name) == "string" and name ~= "" then return Util.StripChat(name) end
    return kind.label
end

local function ItemIcon(item)
    local icon = Util.ReadGameValues(C_Item and C_Item.GetItemIconByID, item)
    if icon == nil then icon = Util.ReadGameValues(GetItemIcon, item) end
    if type(icon) == "number" or (type(icon) == "string" and icon ~= "") then return icon end
end

-- The offer to cast a spell on yourself for a hand (spell: a shaman's
-- imbue kind, or a kind's create), or nil, why not, and whether that passes
-- by itself (true: not settled).
local function SpellOffer(me, hand, spell, label)
    local id = ns.BuffData.KnownRank(spell)
    if id == nil then return nil, "you don't know " .. label, false end
    local name = ns.BuffData.CastName(spell)
    if not name then return nil, "the name of " .. label .. " can't be read", false end
    local fn = C_Spell and C_Spell.IsSpellUsable
    if type(fn) ~= "function" then fn = IsUsableSpell end
    local usable, noPower = Util.ReadGameValues(fn, id)
    if usable == false then
        return nil, (noPower == true and "not enough mana for " or "can't cast ") .. name .. " now", noPower == true
    end
    if usable ~= true then return nil, "can't tell whether " .. name .. " can be cast now", true end
    local ids = {}
    for _, rank in ipairs(spell.ranks) do ids[rank] = true end
    return { name = me, self = true, weapon = true, slot = hand.slot, hand = hand.words,
        castName = name, castIds = ids, spell = name, icon = ns.BuffData.Icon(spell) }
end

-- The offer for an item kind on a hand, or nil, why not, and whether that
-- passes by itself (true: not settled). A warlock carrying no stone of the
-- kind is offered its Create spell instead (#619).
local function ItemOffer(me, hand, kind, weapon)
    local hasUse = HasUse(weapon)
    if hasUse == nil then return nil, "can't tell whether your " .. hand.words .. " weapon has a Use", true end
    if hasUse then
        return nil, "your " .. hand.words .. " weapon has its own Use: apply your " .. kind.label .. " by hand", false
    end
    local unread, unreadUse, tooLow = false, nil, nil
    for _, pair in ipairs(kind.items) do
        local item = pair[1]
        local count = Count(item)
        if count == nil then
            unread = true
        elseif count > 0 then
            local usable = UsableItem(item)
            if usable == true then
                return { name = me, self = true, weapon = true, slot = hand.slot, hand = hand.words,
                    item = item, castIds = { [pair[2]] = true }, spell = ItemName(item, kind),
                    icon = ItemIcon(item) }
            elseif usable == nil then
                unreadUse = unreadUse or ItemName(item, kind)
            else
                tooLow = tooLow or ItemName(item, kind)
            end
        end
    end
    if unread then return nil, "can't count your " .. kind.label, true end
    if unreadUse then return nil, "can't tell whether you can use " .. unreadUse, true end
    if tooLow then return nil, "can't use " .. tooLow .. " yet", false end
    if kind.create then
        local offer, why, open = SpellOffer(me, hand, kind.create, kind.create.name)
        if offer then
            offer.create, offer.weaponKind = true, kind.create.key
            return offer
        end
        return nil, "no " .. kind.label .. " in your bags, and " .. why, open
    end
    return nil, "no " .. kind.label .. " in your bags", false
end

-- The offer for a shaman's imbue (on the main hand), or nil, why, open.
local function ImbueOffer(me, hand, kind, weapon)
    local hasUse = HasUse(weapon)
    if hasUse == nil then return nil, "can't tell whether your " .. hand.words .. " weapon has a Use", true end
    if hasUse then
        return nil, "your " .. hand.words .. " weapon has its own Use: cast " .. kind.label .. " by hand", false
    end
    return SpellOffer(me, hand, kind, kind.label)
end

-- An offer held back by the game's refusals of the same kind (an offer's
-- weaponKind: a Create spell counts apart) on the same weapon and layer: for
-- a moment after one, so the next press tries something else, and for
-- STOP_SECONDS after REFUSALS_TO_STOP in a row. Else the offer as it was.
local function Refused(offer, why, waits, key, weapon, kind, hand)
    if not offer then return offer, why, waits end
    local refusal = refused[key]
    local what = offer.weaponKind or kind.key
    if not refusal or refusal.weapon ~= weapon or refusal.kind ~= what then return offer end
    local label = offer.create and kind.create.name or kind.label
    if refusal.count >= WeaponBuffs.REFUSALS_TO_STOP and Recently(refusal.at, WeaponBuffs.STOP_SECONDS) then
        return nil, "the game refused your " .. label .. " on your " .. hand.words
            .. " weapon twice: trying again in a few minutes, or change the weapon or the kind", false
    end
    if Recently(refusal.at, WeaponBuffs.HELD_BACK_SECONDS) then
        return nil, "the game refused your last " .. label .. " on your " .. hand.words, true
    end
    return offer
end

-- Say each reason once in debug while it holds.
local function Say(reasons)
    local now = {}
    for _, why in ipairs(reasons) do
        now[why] = true
        if not said[why] then ns.Diag.Log("buffMode", "weapon buff not offered: %s", why) end
    end
    said = now
end

-- The next weapon buff to offer: { name, self = true, weapon = true, slot,
-- hand, spell, item or castName, castIds, icon }, or nil, why not (nil when
-- there's nothing to say), and whether that's settled: nothing a weapon
-- buff could fix now or soon. With a list, every offer is appended in order
-- (main hand first), as SelfBuffs.Next does.
function WeaponBuffs.Next(out)
    if Setting("weaponBuffs") ~= true then return nil, nil, true end
    local _, class = Util.ReadGameValues(UnitClass, "player")
    if type(class) ~= "string" then class = nil end
    -- Each hand's imbue first, then its stone or oil (#619).
    local hands = {}
    for _, hand in ipairs(WeaponBuffs.HANDS) do
        for _, imbue in ipairs({ true, false }) do
            local kind = ChosenKind(hand, class, imbue)
            if kind then hands[#hands + 1] = { hand = hand, kind = kind } end
        end
    end
    if #hands == 0 then
        Say({})
        return nil, nil, true
    end
    local function Stop(why, open)
        Say({ why })
        return nil, why, not open
    end
    -- Resting first (#449): settled, so it never keeps buff mode on, even
    -- in a fight in town.
    local resting = Resting()
    if resting then return Stop(resting, false) end
    if InCombatLockdown() then return nil, "in combat", false end
    local me = Util.UnitFullName("player")
    if not me then return Stop("your name can't be read", true) end
    if Recently(skippedAt, WeaponBuffs.SKIP_SECONDS) then
        return Stop("your weapon buffs are skipped for now (you right-clicked)", false)
    end
    local cant, cantOpen = YouCant()
    if cant then return Stop(cant, cantOpen) end
    local first, firstWhy, open, reasons = nil, nil, false, {}
    local read, offered = {}, {} -- [slot] = Layers(hand); [slot] = the kind offered for it in this look
    for _, chosen in ipairs(hands) do
        local hand, kind = chosen.hand, chosen.kind
        if read[hand.slot] == nil then read[hand.slot] = Look(hand) or false end
        local layers = read[hand.slot]
        local key = RefusalKey(hand.slot, kind.imbue)
        local mine, other
        if layers then
            mine, other = layers[kind.imbue and "imbue" or "stone"], layers[kind.imbue and "stone" or "imbue"]
            -- A weapon buff that landed a moment ago counts in its layer until
            -- the game shows it; the other layer as it will be once this
            -- look's offer for it lands.
            mine = mine or Landed(hand.slot, kind.imbue)
            other = other or Landed(hand.slot, not kind.imbue) or offered[hand.slot] or false
        end
        local offer, why, waits, weapon
        if mine then refused[key] = nil end
        -- A layer already covered is never topped up (Q4).
        if not layers then
            why, waits = "can't read your " .. hand.words .. "'s enchants", true
        elseif not mine and other and (other == true or apart[PairKey(kind, other)]) then
            why, waits = "your " .. (other == true and "weapon buff" or other.label) .. " on your " .. hand.words
                .. " doesn't share it with " .. kind.label, false
        elseif not mine then
            weapon = WeaponIn(hand)
            if weapon == nil then
                why, waits = "can't tell what's in your " .. hand.words, true
            elseif weapon then
                if kind.items then
                    offer, why, waits = ItemOffer(me, hand, kind, weapon)
                else
                    offer, why, waits = ImbueOffer(me, hand, kind, weapon)
                end
                offer, why, waits = Refused(offer, why, waits, key, weapon, kind, hand)
            end
        end
        if offer then
            offer.weaponItem, offer.weaponKind = weapon, offer.weaponKind or kind.key
            offered[hand.slot] = kind
            -- A look that stops at the first offer saw only some of the
            -- reasons: only a full look says them (as SelfBuffs.Next, #44).
            if not out then return offer end
            first = first or offer
            out[#out + 1] = offer
        elseif why then
            reasons[#reasons + 1] = why
            firstWhy = firstWhy or why
            open = open or waits
        end
    end
    Say(reasons)
    if first then return first end
    return nil, firstWhy, not open
end

-- The macro for a weapon offer, or nil when a part isn't one it may hold:
-- an item only by a listed ID, on slot 16 or 17; an imbue only on the main
-- hand, by a name safe in a macro, then "/use 16"; a Create spell (#619) by
-- a name safe in a macro, alone, as it makes a stone and touches no weapon
-- (see the top).
function WeaponBuffs.Macro(offer)
    if type(offer) ~= "table" or not offer.weapon then return nil end
    local slot = offer.slot
    if slot ~= 16 and slot ~= 17 then return nil end
    if offer.item ~= nil then
        local item = Id(offer.item)
        if not item or not ITEM_SPELL[item] then return nil end
        return string.format("/use item:%d\n/use %d", item, slot)
    end
    local name = offer.castName
    if not ns.BuffButton.IsSafeMacroArgument(name) then return nil end
    if offer.create then return "/cast " .. name end
    if slot ~= 16 then return nil end
    return "/cast [@player,nodead] " .. name .. "\n/use 16"
end

-- A weapon buff of kind (an offer's weaponKind) landed on a hand (the game
-- said so). True when it was a Create spell instead (#619): a stone made,
-- nothing on the hand yet, so its next look offers to apply it.
function WeaponBuffs.NoteGiven(slot, kind)
    if CREATE_OF[kind] then return true end
    -- Its layer's refusals end at the next look, which counts it covered;
    -- the other layer's still hold (#619).
    -- One of unknown kind (true) is kept in the stone layer: it shares the
    -- hand with nothing, so it holds both.
    local given = WeaponBuffs.KINDS[kind]
    justGiven[RefusalKey(slot, given and given.imbue)] = { at = GetTime(), kind = given or true }
    return false
end

-- The game refused a weapon buff of kind (its key, or a Create spell's) on
-- the weapon (item ID) in slot: try something else first for a moment, and
-- count it, in a row for that weapon, kind and layer.
function WeaponBuffs.NoteRefused(slot, weapon, kind)
    local key = RefusalKey(slot, LayerOf(kind))
    local last = refused[key]
    local count = 1
    if last and last.weapon == weapon and last.kind == kind then count = last.count + 1 end
    refused[key] = { weapon = weapon, kind = kind, count = count, at = GetTime() }
end

-- Right-click: leave your weapon buffs out for a while.
function WeaponBuffs.Skip()
    skippedAt = GetTime()
end

-- The readers your food buffs share (FoodBuffs.lua, #544): the same
-- answers, read the same pessimistic way.
WeaponBuffs.Shared = {
    Recently = Recently, Id = Id, Setting = Setting, YouCant = YouCant, Resting = Resting, Count = Count,
    UsableItem = UsableItem, ItemName = ItemName, ItemIcon = ItemIcon,
}
