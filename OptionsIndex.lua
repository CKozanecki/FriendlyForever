-- Finding a setting (#48): one table of every setting in the options, with
-- the page it's on and words to find it by. /friendly find reads it. A spec
-- checks that every control on every options page is in it, so it can't
-- drift from the pages.
--
-- The game's own Settings search doesn't find these (#555). Search tags can
-- only be added to a heading by calling Blizzard's code from ours, and that
-- writes our taint into the Settings panel's own tables: its search then ran
-- tainted, and Blizzard's protected calls on its own pages (the Social page's
-- Discord button, C_Discord.IsUserOAuthed) were blocked and blamed on us. So
-- nothing of ours goes into the panel's shared settings list: our pages are
-- canvas pages only (Options.lua), and the panel lists them by name.
local _, ns = ...

local OptionsIndex = {}
ns.OptionsIndex = OptionsIndex

OptionsIndex.MAX_RESULTS = 8 -- lines /friendly find prints; the rest are counted
OptionsIndex.MAX_QUERY = 40 -- letters (bytes) a search may have

local MAIN = "the top of the options, every tab"
local EVERY_TAB = "every message tab" -- the greetings' tabs: Favours has its own switches (#491)
local LINES = "every message tab and the Favours tab" -- the lines' rows
local FAVOURS = "the Favours tab" -- #491: thanks and buffing back, which were two tabs
local BUFFS = "the Buffs tab" -- #408
local BUFFS_PARTY = "the Buffs tab's Party place"
local BUFFS_RAID = "the Buffs tab's Raid place"
local BUFFS_PVP = "the Buffs tab's PvP place"
local GENERAL = "the General page"
local LEDGER = "the Favour Ledger page"
local START = "the Start here page"
local WEAPON = "the Weapon and food buffs page" -- #544: food buffs share it
local GUILD = "the Guild page" -- #496

-- Where a click on a result goes (#557), by the page text above. page: one of
-- Options' pages ("start", "general", "ledger", "weapon", "guild"); tab: a tab
-- of the main page (a message type, "favours" or "buffs"); message: a message tab (favours: or the Favours tab too);
-- none of these: the main page as it is. Opens it and nothing more: no scrolling to the setting. A
-- spec checks every entry's page has one.
OptionsIndex.TARGETS = {
    [MAIN] = {},
    [EVERY_TAB] = { message = true }, -- stays on a message tab, else opens the first
    [LINES] = { message = true, favours = true }, -- the same, or the Favours tab
    ["the Guild Login tab"] = { tab = "guildLogin" },
    [FAVOURS] = { tab = "favours" },
    [BUFFS] = { tab = "buffs" },
    [BUFFS_PARTY] = { tab = "buffs" },
    [BUFFS_RAID] = { tab = "buffs" },
    [BUFFS_PVP] = { tab = "buffs" },
    ["the Buffs tab's Strangers place"] = { tab = "buffs" },
    ["the Buffs tab's Party, Raid and PvP places"] = { tab = "buffs" },
    [GENERAL] = { page = "general" },
    [LEDGER] = { page = "ledger" },
    [START] = { page = "start" },
    [WEAPON] = { page = "weapon" },
    [GUILD] = { page = "guild" },
}

-- name: as the page shows it. page: where it is. keywords: more words to find
-- it by, the Favours tab's settings including the old tabs' names, "buff
-- thanks" and "buff back", so a player who knows them still finds them
-- (#491). controls: the Options.widgets paths of its controls ("*" for any
-- row of a list), which the spec checks against the pages.
OptionsIndex.SETTINGS = {
    { name = "Addon enabled", page = MAIN, keywords = "on off master switch enable disable",
        controls = { "master" } },
    { name = "Don't send messages while I'm AFK", page = MAIN, keywords = "afk away skip",
        controls = { "skipAFK" } },
    { name = "Enabled", page = EVERY_TAB,
        keywords = "on off message type switch",
        controls = { "enabled" } },
    { name = "Delay after event", page = EVERY_TAB,
        keywords = "wait seconds timing",
        controls = { "steppers.delay" } },
    { name = "Don't repeat to the same player for", page = EVERY_TAB,
        keywords = "repeat cooldown seconds again",
        controls = { "steppers.repeatCooldown" } },
    { name = "Most players with Friendly Forever who greet one login", page = "the Guild Login tab",
        keywords = "guild login hello greet greeting copies limit others",
        controls = { "steppers.maxGreeters" } },
    { name = "Messages", page = LINES, keywords = "lines text edit greeting thanks random",
        controls = { "edits" } },
    { name = "Preview random", page = LINES, keywords = "test try message lines",
        controls = { "preview" } },
    { name = "Reset this tab to defaults", page = LINES, keywords = "default restore messages lines",
        controls = { "reset" } },
    { name = "Load fantasy lines or casual lines", page = LINES, keywords = "messages set default style",
        controls = { "loadFantasy", "loadCasual" } },

    { name = "Thank them", page = FAVOURS, keywords = "buff thanks thank on off switch enable favour",
        controls = { "thankEnabled" } },
    { name = "Delay before thanking", page = FAVOURS, keywords = "buff thanks delay wait seconds timing",
        controls = { "steppers.thankDelay" } },
    { name = "Don't thank the same player again for", page = FAVOURS,
        keywords = "buff thanks repeat cooldown seconds again",
        controls = { "steppers.thankRepeat" } },
    { name = "Name the buffs in the message", page = FAVOURS, keywords = "buff thanks spell names",
        controls = { "listNames" } },
    { name = "Tell players I buff that it was me", page = FAVOURS, keywords = "buff receipts receipt caster",
        controls = { "receipts" } },
    { name = "Thank them with", page = FAVOURS, keywords = "buff thanks say whisper emote /thank style",
        controls = { "thankStyle" } },
    { name = "If that can't reach them", page = FAVOURS, keywords = "buff thanks fallback unknown name friend",
        controls = { "fallback", "unknownName" } },
    { name = "Stay quiet in capital cities", page = FAVOURS, keywords = "buff thanks quiet city cities capital",
        controls = { "quiet" } },
    { name = "Show friendly player names", page = FAVOURS,
        keywords = "nameplate nameplates names caster passers-by",
        controls = { "nameplateButton" } },

    { name = "Offer my buff back", page = FAVOURS, keywords = "buff back return the favour offer switch on off",
        controls = { "offerEnabled" } },
    { name = "Say a line when my buff lands", page = FAVOURS, keywords = "buff back message thanks line lands",
        controls = { "sayLine" } },
    { name = "Thank-you lines or When my buff lands", page = FAVOURS,
        keywords = "buff thanks buff back lines messages sub-tab",
        controls = { "linesTabs.buff", "linesTabs.buffBack" } },
    { name = "Buff mode key", page = BUFFS, keywords = "buff back buff mode key bind binding mouse wheel",
        controls = { "buffModeKey" } },
    { name = "Offer for (minutes)", page = FAVOURS, keywords = "buff back favour owed time minutes",
        controls = { "steppers.owedMinutes" } },
    { name = "Renew my buff when theirs has under", page = FAVOURS,
        keywords = "buff back renew refresh worn off time left percent already have",
        controls = { "steppers.renewPercent" } },
    { name = "Show the button in capital cities", page = FAVOURS, keywords = "buff back button city cities",
        controls = { "showInCities" } },
    { name = "Move the buff button or Reset position", page = FAVOURS,
        keywords = "buff back button move drag unlock lock reset position place put back where",
        controls = { "moveButton", "resetPosition" } },
    { name = "Who gets which buff, the buff order, Never offer and buff mode are on the Buffs tab", page = FAVOURS,
        keywords = "buff back buffs tab who order never offer link", controls = { "openBuffs" } },
    { name = "Buff order", page = BUFFS, keywords = "buff up down order first",
        controls = { "buffRows.*.up", "buffRows.*.down" } },
    { name = "Never offer a buff", page = BUFFS, keywords = "buff never offer skip",
        controls = { "buffRows.*.never" } },
    { name = "Offer my self-buffs in buff mode", page = BUFFS,
        keywords = "buff mode self buff inner fire armor aspect aura lightning shield battle shout righteous fury",
        controls = { "selfBuffs" } },
    { name = "Fast-cast buffs in form", page = BUFFS,
        keywords = "buff mode druid form shapeshift cat bear travel moonkin shaman ghost wolf wheel scroll click "
            .. "fast cast",
        controls = { "fastCastInForm" } },
    { name = "Resurrect button", page = BUFFS,
        keywords = "resurrect resurrection rez res redemption ancestral spirit revive dead death ghost released "
            .. "priest paladin shaman druid button binding dismiss",
        controls = { "resurrect" } },
    { name = "Water breathing: only near water", page = BUFFS,
        keywords = "buff unending breath water breathing swim underwater",
        controls = { "breathNearWater" } },
    { name = "Use group versions", page = BUFFS,
        keywords = "buff mode group version arcane brilliance prayer fortitude spirit shadow gift wild party raid "
            .. "reagent",
        controls = { "groupVersions", "steppers.groupEnough" } },
    { name = "Who gets each buff, by place", page = BUFFS,
        keywords = "buff who gets everyone tank tanks healer healers damage dps role roles class classes off "
            .. "strangers buff back passers-by party raid pvp battleground arena place",
        controls = { "placeTabs", "whoRows.*.who" } },
    { name = "Always and Never names", page = "the Buffs tab's Party, Raid and PvP places",
        keywords = "buff who always never names players",
        controls = { "whoRows.*.names", "who.always", "who.never" } },
    { name = "Keep my settings or use the new defaults", page = BUFFS,
        keywords = "buff who choice keep settings new defaults reset",
        controls = { "choice.keep", "choice.new" } },
    { name = "Open the Favours tab", page = "the Buffs tab's Strangers place",
        keywords = "buff back favours line timing messages", controls = { "openFavours" } },
    { name = "Offer my own buffs when I'm not in a group", page = BUFFS_PARTY,
        keywords = "buff mode solo alone own buffs myself not in a group",
        controls = { "soloOwnBuffs" } },
    { name = "Share buffs with other copies in raids", page = BUFFS_RAID,
        keywords = "buff mode raid split share priest paladin mage druid blessing other copies",
        controls = { "raidSplit" } },
    { name = "Blessings I give in this raid", page = BUFFS_RAID, keywords = "paladin blessing blessings raid buff",
        controls = { "who.raidBlessings" } },
    { name = "Buff in a battleground's preparation phase", page = BUFFS_PVP,
        keywords = "buff battleground battlegrounds bg pvp preparation gates",
        controls = { "bgPrepBuff" } },
    { name = "Buff mode turns on by itself", page = BUFFS,
        keywords = "buff mode automatic auto group join dungeon raid instance nearby death stranger "
            .. "missing faded fade combat solo alone campfire camp fire cozy",
        controls = { "auto.autoOnJoin", "auto.autoOnDeath", "auto.autoOnBuffed", "auto.autoOnMissing",
            "auto.autoOnCampfire" } },
    { name = "Also offer my buffs to passers-by", page = FAVOURS,
        keywords = "passers-by passersby passer nearby strangers stranger players around buff mode",
        controls = { "passersBy" } },
    { name = "Buff mode turns off again", page = BUFFS, keywords = "buff mode automatic auto pull minutes",
        controls = { "auto.autoOffPull", "auto.autoOffDone", "steppers.autoOffMinutes" } },
    { name = "Top up my buffs with under", page = BUFFS,
        keywords = "buff mode top up renew refresh expire running low minutes left",
        controls = { "steppers.topUpMinutes" } },
    { name = "Offer my buffs to players who ask in chat", page = FAVOURS,
        keywords = "buff request requests ask asked whisper say chat mark int fort",
        controls = { "buffRequests" } },

    { name = "Snooze", page = GENERAL, keywords = "snooze pause mute quiet wake",
        controls = { "general.snooze15", "general.snooze60", "general.wake" } },
    { name = "Lines per minute in each chat", page = GENERAL, keywords = "chat limit rate spam cap",
        controls = { "general.linesPerMinute" } },
    { name = "Never greet or thank", page = GENERAL, keywords = "ignore list block player",
        controls = { "general.ignoreBox", "general.ignoreAdd", "general.ignoreRemove" } },
    { name = "Profiles", page = GENERAL, keywords = "profile new use delete character",
        controls = { "general.profileBox", "general.profileNew", "general.profileUse", "general.profileDelete" } },
    { name = "Share your settings", page = GENERAL, keywords = "export import undo share copy",
        controls = { "general.export", "general.import", "general.undoImport" } },
    { name = "Copy for a bug report", page = GENERAL, keywords = "bug report debug log help",
        controls = { "general.report" } },

    { name = "Offer weapon buffs in buff mode, after my self-buffs", page = WEAPON,
        keywords = "weapon buffs oil stone sharpening weightstone poison imbue rockbiter windfury",
        controls = { "weapon.enabled" } },
    { name = "Main hand", page = WEAPON, keywords = "weapon buffs hand oil stone sharpening weightstone kind choose",
        controls = { "weapon.main" } },
    { name = "Main hand imbue", page = WEAPON,
        keywords = "weapon buffs hand poison imbue firestone spellstone rockbiter windfury kind choose",
        controls = { "weapon.mainImbue" } },
    { name = "Off hand", page = WEAPON, keywords = "weapon buffs hand oil stone sharpening weightstone kind choose",
        controls = { "weapon.off" } },
    { name = "Off hand imbue", page = WEAPON, keywords = "weapon buffs hand poison imbue kind choose",
        controls = { "weapon.offImbue" } },
    { name = "Offer my food in buff mode, after my weapon buffs", page = WEAPON,
        keywords = "food buffs well fed eat cooking cooked experience xp",
        controls = { "weapon.foodEnabled" } },
    { name = "Food", page = WEAPON, keywords = "food well fed eat cooking cooked experience xp choose",
        controls = { "weapon.food" } },
    { name = "Clear the ledger", page = LEDGER, keywords = "favour ledger history clear",
        controls = { "ledger.clear" } },

    -- The Guild page (#496): what a guild's leaders set for every copy in
    -- the guild. Everyone sees it; only leaders can change it.
    { name = "Only me for now", page = GUILD,
        keywords = "guild master leader leaders officer officers rank ranks pick lead",
        controls = { "guild.onlyMe" } },
    { name = "Ranks that lead with the guild master", page = GUILD,
        keywords = "guild master leader leaders officer officers rank ranks pick lead who",
        controls = { "guild.ranks" } },
    { name = "Guild limit: most copies that greet one login", page = GUILD,
        keywords = "guild leader cap limit hello hellos greet greeters login copies",
        controls = { "guild.greeters" } },
    { name = "Guild limit: most copies that welcome a new member", page = GUILD,
        keywords = "guild leader cap limit welcome welcomes join new member copies",
        controls = { "guild.welcomes" } },
    { name = "Guild hellos on for the whole guild", page = GUILD,
        keywords = "guild leader hello hellos greet login off on whole quiet",
        controls = { "guild.hellos" } },
    { name = "Veto a line said recently", page = GUILD,
        keywords = "guild leader veto vetoes line lines said recent block never undo",
        controls = { "guild.lines" } },
    { name = "Vetoed lines: undo a veto", page = GUILD,
        keywords = "guild leader veto vetoes vetoed line lines undo allow again",
        controls = { "guild.vetoes" } },
    { name = "Newer and Older", page = GUILD,
        keywords = "guild who has friendly forever addon version last seen roster lines vetoes page more",
        controls = { "guild.matesPager", "guild.linesPager", "guild.vetoesPager" } },

    -- Start here (#47) changes no setting: it shows them, links to each page
    -- and replays the walkthrough.
    { name = "Take the walkthrough", page = START,
        keywords = "walkthrough tour guide help start new first setup replay settings keys overview",
        controls = { "start.tour" } },
    { name = "Every other page", page = START,
        keywords = "start pages links messages favours buff back general ledger",
        controls = { "start.openMessages", "start.openGeneral", "start.openLedger" } },
    -- Start here also says how to turn buff mode on by hand (shift-click the minimap button, #458): a note
    -- isn't a control, so its words are on its link's entry.
    { name = "Passers-by switch (Favours tab)", page = START,
        keywords = "start passers-by passersby nearby strangers link shift click minimap buff mode on off by hand",
        controls = { "start.openPassersBy" } },
}

-- The page words a setting is found by: its page, or searchPage where the
-- page text names an exception the search shouldn't find it by.
local function SearchPage(entry)
    return entry.searchPage or entry.page
end

-- Everything a setting can be found by, in lower case.
local function Haystack(entry)
    return (entry.name .. " " .. entry.keywords .. " " .. SearchPage(entry)):lower()
end

-- The settings matching every word of query, in table order, or nil and why.
-- Plain matching: chat text is never read as a pattern.
function OptionsIndex.Find(query)
    if type(query) ~= "string" then return nil, "empty" end
    if #query > OptionsIndex.MAX_QUERY then return nil, "long" end
    local words = {}
    for word in query:lower():gmatch("%S+") do words[#words + 1] = word end
    if #words == 0 then return nil, "empty" end
    local found = {}
    for _, entry in ipairs(OptionsIndex.SETTINGS) do
        local haystack, all = Haystack(entry), true
        for _, word in ipairs(words) do
            if not haystack:find(word, 1, true) then all = false break end
        end
        if all then found[#found + 1] = entry end
    end
    return found
end

-- /friendly find <word>: the matching settings and the page each is on.
function OptionsIndex.Command(args)
    local found, why = OptionsIndex.Find(args)
    if not found then
        if why == "long" then
            return ns.Print(string.format("find: search for a word or two, up to %d letters.", OptionsIndex.MAX_QUERY))
        end
        return ns.Print("/friendly find <word> - which settings match, and the page each is on")
    end
    local shown = ns.Util.StripChat(args)
    if #found == 0 then
        return ns.Print("no settings match \"" .. shown .. "\". Try another word, such as buff, snooze or ignore.")
    end
    ns.Print("settings matching \"" .. shown .. "\" (Esc > Options > AddOns > Friendly Forever):")
    for i = 1, math.min(#found, OptionsIndex.MAX_RESULTS) do
        ns.Print("  " .. found[i].name .. ": on " .. found[i].page)
    end
    if #found > OptionsIndex.MAX_RESULTS then
        ns.Print(string.format("  and %d more: add a word to narrow it down.", #found - OptionsIndex.MAX_RESULTS))
    end
end
