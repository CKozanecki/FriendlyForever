-- A small simulation of the WoW client API, enough to load the addon exactly
-- as the game does (TOC order, (addonName, ns) varargs) and drive it with
-- events. It mirrors the real restrictions that matter to us: /say outside
-- instances needs a hardware event, chat is blocked during lockdown, sent
-- text may not contain "|" or exceed 255 bytes, and secret values exist.
local M = {}

M.ADDON_NAME = "FriendlyForever"
M.ROOT = debug.getinfo(1, "S").source:sub(2):match("^(.*)spec/support/wow%.lua$") or "./"

------------------------------------------------------------------------
-- Secret values
------------------------------------------------------------------------

-- Real secrets raise an error when addon code indexes, compares, measures
-- or does arithmetic on them. (Lua 5.1 can't intercept # on a table.) (A plain `if secret then` can't be made to error
-- in plain Lua: there it just counts as true, so tests check that code never
-- acts on a secret instead.)
local function forbidden() error("attempted to use a secret value", 2) end
local SecretMT = {
    __tostring = function() return "<secret>" end,
    __index = forbidden, __newindex = forbidden, __call = forbidden,
    __eq = forbidden, __lt = forbidden, __le = forbidden,
    __add = forbidden, __sub = forbidden, __mul = forbidden, __div = forbidden, __unm = forbidden,
}

function M.secret(value)
    return setmetatable({ value = value }, SecretMT)
end

local function isSecret(v)
    return type(v) == "table" and getmetatable(v) == SecretMT
end

-- An aura as a locked event payload: secret, but its instance ID readable
-- (auraInstanceID is NeverSecret in the real API).
function M.lockedAura(id)
    return setmetatable({ auraInstanceID = id }, SecretMT)
end

------------------------------------------------------------------------
-- Frames
------------------------------------------------------------------------

local methods = {}
local function noop() end
-- Unknown widget API methods (capitalised, e.g. SetJustifyH) are accepted as
-- no-ops; unset data fields (lowercase) stay nil so tests can't be fooled.
local FrameMT = {
    __index = function(_, key)
        if methods[key] then return methods[key] end
        if type(key) == "string" and key:find("^%u") then return noop end
        return nil
    end,
}

function M.newFrame(kind, name, parent)
    local f = setmetatable({
        kind = kind, name = name, parent = parent,
        events = {}, scripts = {}, shown = true, enabled = true, text = "",
    }, FrameMT)
    -- A new frame takes its parent's strata and sits one level above its
    -- parent, as CreateFrame does (#427; see M.hitTest). Regions (text lines
    -- and textures) have no level of their own.
    if type(parent) == "table" and parent.strata then
        f.strata, f.level = parent.strata, (parent.level or 0) + 1
    else
        f.strata, f.level = "MEDIUM", 0
    end
    M.frames[#M.frames + 1] = f
    if name then _G[name] = f end
    return f
end

function methods:RegisterEvent(event) self.events[event] = true end
function methods:RegisterUnitEvent(event, ...) self.events[event] = { ... } end
function methods:UnregisterEvent(event) self.events[event] = nil end
function methods:IsEventRegistered(event) return self.events[event] ~= nil end
function methods:SetScript(name, fn) self.scripts[name] = fn end
function methods:GetScript(name) return self.scripts[name] end
-- Whether the game restricts a frame in combat (#653): made from a secure
-- template, or implicitly, because a protected frame is its child or is
-- anchored to it, at any depth (Region:IsProtected; see ASSUMPTIONS).
-- Children and regions of a protected frame are not protected by that alone
-- (though moving them is refused, below).
function M.isProtected(frame, seen)
    if type(frame) ~= "table" then return false end
    if frame.protected then return true end
    seen = seen or {}
    if seen[frame] then return false end
    seen[frame] = true
    for _, f in ipairs(M.frames) do
        local holds = f.parent == frame
        for _, anchor in ipairs(f.points or {}) do holds = holds or anchor[2] == frame end
        if holds and M.isProtected(f, seen) then return true end
    end
    return false
end
-- Protected frames can't be shown, hidden, moved or changed in combat.
local function guardProtected(frame, what)
    if M.state.inCombat and M.isProtected(frame) then error(what .. " on a protected frame in combat") end
end
-- Moving one is refused for a protected frame's own children, text lines and
-- textures too: whether the game does is unconfirmed, so the harder side.
local function guardAnchors(region, what)
    if not M.state.inCombat then return end
    local own, f = M.isProtected(region), region.parent
    while not own and type(f) == "table" do
        own, f = f.protected == true, f.parent
    end
    if own then error(what .. " on a protected frame, or part of one, in combat") end
end
function methods:IsProtected() return M.isProtected(self), self.protected == true end
function methods:Show() guardProtected(self, "Show"); self.shown = true end
-- Hiding a shown frame runs its OnHide, and that of every visible frame below
-- it (#274; see ASSUMPTIONS). Showing runs no OnShow here: the panels fill
-- themselves through their own calls, as these specs always did.
local function setShown(self, on)
    local was = self.shown
    self.shown = on
    if was and not on then
        if self.scripts.OnHide then self.scripts.OnHide(self) end
        -- Every shown frame below it, at any depth (its parents shown or not
        -- is decided by the frame itself: a hidden one runs nothing).
        for _, f in ipairs(M.frames) do
            local p, below = f.parent, false
            while type(p) == "table" do
                if p == self then below = true break end
                p = p.parent
            end
            if below and f.shown and f.scripts.OnHide then f.scripts.OnHide(f) end
        end
    end
end
function methods:Hide() guardProtected(self, "Hide"); setShown(self, false) end
function methods:SetShown(on) guardProtected(self, "SetShown"); setShown(self, on and true or false) end
function methods:SetAttribute(key, value)
    guardProtected(self, "SetAttribute")
    self.attributes = self.attributes or {}
    self.attributes[key] = value
end
function methods:GetAttribute(key) return self.attributes and self.attributes[key] end
function methods:RegisterForClicks(...) guardProtected(self, "RegisterForClicks"); self.clicks = { ... } end
function methods:SetAlpha(a) self.alpha = a end
function methods:GetAlpha() return self.alpha or 1 end
function methods:IsShown() return self.shown end
-- Strata (a named layer) and level (a number within it): a frame in a
-- higher strata is above every frame in a lower one, whatever their levels;
-- within a strata the higher level is above (#427; see M.hitTest). Changing
-- a frame's level moves only that frame, not its children.
local STRATA = { BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5,
    FULLSCREEN = 6, FULLSCREEN_DIALOG = 7, TOOLTIP = 8 }
function methods:SetFrameStrata(strata)
    assert(STRATA[strata], "SetFrameStrata: unknown strata " .. tostring(strata))
    guardProtected(self, "SetFrameStrata")
    self.strata = strata
end
function methods:GetFrameStrata() return self.strata end
function methods:SetFrameLevel(level)
    assert(type(level) == "number", "SetFrameLevel needs a number")
    guardProtected(self, "SetFrameLevel")
    self.level = math.max(0, level)
end
function methods:GetFrameLevel() return self.level end
-- The parent frame, or nil. (A string in .parent is the old options API's
-- parent category name, not a frame.)
function methods:GetParent()
    if type(self.parent) == "table" then return self.parent end
end
-- Visible = shown, and every parent shown too. (A string in .parent is the
-- old options API's parent category name, not a frame.)
function methods:IsVisible()
    local f = self
    while type(f) == "table" do
        if not f.shown then return false end
        f = f.parent
    end
    return true
end
-- An edit box keeps at most its max letters (SetMaxLetters; 0 or unset:
-- no limit), cutting longer text as the game does. Counted in bytes here,
-- which for the ASCII the specs use is the same.
function methods:SetMaxLetters(n) self.maxLetters = n end
function methods:GetMaxLetters() return self.maxLetters or 0 end
-- A button's text line, as the button templates have: created on first use,
-- and always showing the button's text (#274).
function methods:GetFontString()
    if self.kind ~= "Button" and self.kind ~= "CheckButton" then return nil end
    if not self.fontString then
        self.fontString = M.newFrame("FontString", nil, self)
        self.fontString.text = self.text
    end
    return self.fontString
end
function methods:SetText(text)
    self.text = tostring(text)
    if self.fontString then self.fontString.text = self.text end
    if self.maxLetters and self.maxLetters > 0 then self.text = self.text:sub(1, self.maxLetters) end
    self.cursor = #self.text -- the game moves an edit box's cursor to the end
end
function methods:SetCursorPosition(pos) self.cursor = pos end
-- Keyboard focus: one edit box at a time, as in the game. Focusing a box
-- takes focus from the last one; gaining focus runs OnEditFocusGained and
-- losing it OnEditFocusLost.
function methods:SetFocus()
    if M.focusedBox == self then return end
    if M.focusedBox then M.focusedBox:ClearFocus() end
    M.focusedBox = self
    if self.scripts.OnEditFocusGained then self.scripts.OnEditFocusGained(self) end
end
function methods:HasFocus() return M.focusedBox == self end
function methods:ClearFocus()
    if M.focusedBox ~= self then return end
    M.focusedBox = nil
    if self.scripts.OnEditFocusLost then self.scripts.OnEditFocusLost(self) end
end
function methods:GetText() return self.text end
-- LockHighlight keeps a button looking hovered (#274).
function methods:LockHighlight() self.highlightLocked = true end
function methods:UnlockHighlight() self.highlightLocked = false end
function methods:SetChecked(on) self.checked = on and true or false end
function methods:GetChecked() return self.checked end
function methods:SetEnabled(on) self.enabled = on and true or false end
function methods:Enable() self.enabled = true end
function methods:Disable() self.enabled = false end
-- A click from code, as the game's Button:Click(button, down) (#285): runs
-- PreClick, OnClick and PostClick, in that order, each with
-- (mouseButton or "LeftButton", down == true), unless the button is disabled.
-- It is no hardware event (M.hardware stays false) and runs no secure action.
function methods:Click(mouseButton, down)
    if not self.enabled then return end
    mouseButton, down = mouseButton or "LeftButton", down == true
    if self.scripts.PreClick then self.scripts.PreClick(self, mouseButton, down) end
    if self.scripts.OnClick then self.scripts.OnClick(self, mouseButton, down) end
    if self.scripts.PostClick then self.scripts.PostClick(self, mouseButton, down) end
end
function methods:IsEnabled() return self.enabled end

-- Which of the given overlapping frames the game gives a click, as far as
-- the rules go (#427; docs/forever-facts.md): only shown frames that take the
-- mouse (a Button does unless EnableMouse(false); another frame only after
-- EnableMouse(true)) count; the highest strata wins, then the highest level.
-- Two at the same strata and level have no defined winner, so a tie returns
-- nil and the list of tied frames: a spec that expects a winner fails on it.
function M.hitTest(frames)
    local best, tied
    for _, f in ipairs(frames) do
        local takes = f.mouse
        if takes == nil then takes = (f.kind == "Button" or f.kind == "CheckButton") end
        if takes and f:IsVisible() then
            local rank = STRATA[f.strata] * 100000 + f.level
            if not best or rank > best.rank then
                best, tied = { frame = f, rank = rank }, { f }
            elseif rank == best.rank then
                tied[#tied + 1] = f
            end
        end
    end
    if not best then return nil, {} end
    if #tied > 1 then return nil, tied end
    return best.frame, tied
end
-- A protected frame's size is locked in combat too (#270).
function methods:SetSize(w, h) guardProtected(self, "SetSize"); self.width, self.height = w, h end
function methods:SetWidth(w) guardProtected(self, "SetWidth"); self.width = w end
function methods:SetHeight(h) guardProtected(self, "SetHeight"); self.height = h end
function methods:GetWidth() return self.width or 0 end
function methods:GetHeight() return self.height or 0 end
function methods:GetCenter() return self.centerX or 0, self.centerY or 0 end
function methods:GetTop() return self.top end
function methods:GetBottom() return self.bottom end
-- A frame's child frames, and its regions (text lines and textures), in the
-- order they were made, as GetChildren and GetRegions give them (#482).
local function kids(self, regions)
    local out = {}
    for _, f in ipairs(M.frames) do
        local isRegion = f.kind == "FontString" or f.kind == "Texture"
        if f.parent == self and isRegion == regions then out[#out + 1] = f end
    end
    return unpack(out)
end
function methods:GetChildren() return kids(self, false) end
function methods:GetRegions() return kids(self, true) end
function methods:GetRight() return self.right end
function methods:SetScrollChild(child) self.scrollChild = child end
function methods:SetVerticalScroll(offset) self.verticalScroll = offset end
function methods:GetVerticalScroll() return self.verticalScroll or 0 end
function methods:GetVerticalScrollRange() return self.scrollRange or 0 end
function methods:GetEffectiveScale() return self.scale or 1 end
function methods:SetDesaturated(on) self.desaturated = on and true or false end
function methods:SetTexture(path) self.texture = path end
function methods:SetTexCoord(...) self.texCoord = { ... } end
-- Anchors as the game keeps them: one per point (setting a point again
-- moves it), until ClearAllPoints. SetPoint(point, x, y) and a missing
-- relative frame or point mean the parent and the same point.
function methods:SetPoint(point, relativeTo, relativePoint, x, y)
    guardAnchors(self, "SetPoint")
    if type(relativeTo) == "number" then relativeTo, relativePoint, x, y = nil, nil, relativeTo, relativePoint end
    local anchor = { point, relativeTo or self.parent, relativePoint or point, x or 0, y or 0 }
    self.points = self.points or {}
    for i, a in ipairs(self.points) do
        if a[1] == point then
            self.points[i] = anchor
            return
        end
    end
    self.points[#self.points + 1] = anchor
end
-- Both opposite corners of relativeTo (the parent, unless given).
function methods:SetAllPoints(relativeTo)
    guardAnchors(self, "SetAllPoints")
    local to = type(relativeTo) == "table" and relativeTo or self.parent
    self.points = { { "TOPLEFT", to, "TOPLEFT", 0, 0 }, { "BOTTOMRIGHT", to, "BOTTOMRIGHT", 0, 0 } }
end
function methods:ClearAllPoints() guardAnchors(self, "ClearAllPoints"); self.points = nil end
function methods:GetNumPoints() return self.points and #self.points or 0 end
-- point, relativeTo, relativePoint, x, y of the index-th anchor (default 1).
-- An index past the last anchor raises an error, the pessimistic choice:
-- whether the game raises or answers nothing is unconfirmed (#504; see
-- ASSUMPTIONS).
function methods:GetPoint(index)
    local a = self.points and self.points[index or 1]
    if not a then error("invalid anchor index " .. tostring(index or 1), 2) end
    return a[1], a[2], a[3], a[4], a[5]
end
function methods:EnableKeyboard(on) guardProtected(self, "EnableKeyboard"); self.keyboard = on and true or false end
function methods:EnableMouseWheel(on)
    guardProtected(self, "EnableMouseWheel")
    self.mouseWheel = on and true or false
end
function methods:EnableMouse(on) guardProtected(self, "EnableMouse"); self.mouse = on and true or false end
-- Dragging a frame (#656): frame.moving while it follows the mouse.
function methods:StartMoving() guardProtected(self, "StartMoving"); self.moving = true end
function methods:StartSizing() guardProtected(self, "StartSizing"); self.moving = true end
function methods:StopMovingOrSizing() guardProtected(self, "StopMovingOrSizing"); self.moving = false end
function methods:RegisterForDrag(...) guardProtected(self, "RegisterForDrag"); self.drag = { ... } end
function methods:SetScale(scale) guardProtected(self, "SetScale"); self.scale = scale end
function methods:GetScale() return self.scale or 1 end
-- The rest of the guarded calls keep nothing the specs read.
for _, name in ipairs({ "SetClampedToScreen", "SetHitRectInsets", "SetID", "SetToplevel", "Raise", "Lower" }) do
    methods[name] = function(self) guardProtected(self, name) end
end
-- A new parent is refused for a protected frame or part of one, and onto one
-- made from a secure template, or onto its parts. Not onto a frame that only
-- holds one, as UIParent does.
function methods:SetParent(parent)
    guardAnchors(self, "SetParent")
    local f = parent
    while M.state.inCombat and type(f) == "table" do
        if f.protected then error("SetParent onto a protected frame, or part of one, in combat") end
        f = f.parent
    end
    self.parent = parent
end
function methods:SetPropagateKeyboardInput(on)
    if M.state.inCombat then error("SetPropagateKeyboardInput is protected in combat") end
    self.propagate = on and true or false
end
function methods:CreateFontString(_, _, font)
    local fs = M.newFrame("FontString", nil, self)
    fs.font = font
    return fs
end
-- Text lines wrap unless told not to, as in the game.
function methods:SetWordWrap(on) self.wordWrap = on and true or false end
function methods:CanWordWrap() return self.wordWrap ~= false end
function methods:SetMaxLines(n) self.maxLines = n end
function methods:GetMaxLines() return self.maxLines or 0 end
-- The width of a text line's whole text (see M.CHAR_WIDTH).
function methods:GetStringWidth() return M.textWidth(self.text, self.font) end
-- A text line's font (#256, #265). The game's FontInstance:SetFontObject takes
-- a Font object or the name of one, and an unknown name is an error;
-- GetFontObject gives the Font object. self.font stays the font's name, which
-- the layout tables below are keyed by.
function methods:SetFontObject(font)
    if type(font) == "table" and type(font.GetName) == "function" then font = font:GetName() end
    assert(type(font) == "string" and M.FONTS[font], "SetFontObject: unknown font " .. tostring(font))
    self.font = font
end
function methods:GetFontObject() return self.font and M.font(self.font) end
function methods:CreateTexture() return M.newFrame("Texture", nil, self) end
function methods:AddLine(text) self.lines = self.lines or {}; self.lines[#self.lines + 1] = text end
-- Giving a tooltip an owner starts it afresh, its anchors included, as in the
-- game.
function methods:SetOwner(owner, anchor) self.owner, self.anchorType, self.points, self.lines = owner, anchor, nil, {} end

------------------------------------------------------------------------
-- Layout
------------------------------------------------------------------------

-- The simulation has no fonts. A character counts as this many pixels wide
-- in each font, a little wider than the game's average (the pessimistic
-- choice); colour codes take no room. Real widths: confirmed in game at launch.
M.CHAR_WIDTH = {
    GameFontNormal = 7, GameFontHighlight = 7, GameFontNormalLarge = 9,
    GameFontNormalSmall = 6, GameFontHighlightSmall = 6,
}

-- A line of text is this many pixels tall in each font (#270): the game's
-- fonts are about 10 to 12 pixels for the small ones, so these are at the
-- tall end. Real heights: see ASSUMPTIONS.
M.LINE_HEIGHT = {
    GameFontNormal = 14, GameFontHighlight = 14, GameFontNormalLarge = 17,
    GameFontNormalSmall = 12, GameFontHighlightSmall = 12,
}

-- The game's font objects the simulation knows (#265): each name is a global
-- Font in the game. M.font(name) gives one object per name, a table with
-- GetName(), as the game's Font does.
M.FONTS = { ChatFontNormal = true }
for name in pairs(M.CHAR_WIDTH) do M.FONTS[name] = true end
local fontObjects = {}
function M.font(name)
    assert(M.FONTS[name], "unknown font " .. tostring(name))
    if not fontObjects[name] then fontObjects[name] = { GetName = function() return name end } end
    return fontObjects[name]
end

local function plainText(text)
    return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("||", "|"))
end

-- Characters, not bytes: UTF-8 continuation bytes don't count.
local function charCount(text) return #text:gsub("[\128-\191]", "") end

function M.textWidth(text, font)
    return charCount(plainText(text)) * (M.CHAR_WIDTH[font] or 7)
end

local LEFT_POINTS = { LEFT = true, TOPLEFT = true, BOTTOMLEFT = true }
local RIGHT_POINTS = { RIGHT = true, TOPRIGHT = true, BOTTOMRIGHT = true }

local function pointX(left, right, point)
    if LEFT_POINTS[point] then return left end
    if RIGHT_POINTS[point] then return right end
    return (left + right) / 2
end

-- A region's left and right edges, measured from root's left edge, worked
-- out from its anchors as the game does: pinned on both sides it spans
-- between them; pinned on one side it is as wide as its width, and a text
-- line with no width set grows to fit its whole text.
function M.horizontalEdges(region, root)
    if region == root then return 0, root:GetWidth() end
    assert(region.points, "a region with no anchors can't be placed")
    local left, right, center
    for _, a in ipairs(region.points) do
        assert(type(a[2]) == "table", "an anchor that never reaches the root frame")
        local relativeLeft, relativeRight = M.horizontalEdges(a[2], root)
        local x = pointX(relativeLeft, relativeRight, a[3]) + a[4]
        if LEFT_POINTS[a[1]] then left = x elseif RIGHT_POINTS[a[1]] then right = x else center = x end
    end
    if left and right then return left, right end
    local width = region.width
    if not width and region.kind == "FontString" then width = region:GetStringWidth() end
    width = width or 0
    if left then return left, left + width end
    if right then return right - width, right end
    return center - width / 2, center + width / 2
end

-- What a text line draws, measured from root's left edge: { left, right,
-- lines, text }. Text too wide for its line wraps onto more lines, unless
-- word wrap is off or it has reached its max lines: then the game cuts it
-- off with "…" (an assumption, confirmed in game at launch).
function M.drawnText(fs, root)
    local left, right = M.horizontalEdges(fs, root)
    local room = right - left
    local text = plainText(fs.text)
    local full = M.textWidth(text, fs.font)
    if full <= room then return { left = left, right = left + full, lines = 1, text = text } end
    local lines = 1
    if fs.wordWrap ~= false and room > 0 then
        lines = math.ceil(full / room)
        if (fs.maxLines or 0) > 0 then lines = math.min(lines, fs.maxLines) end
    end
    if full <= room * lines then return { left = left, right = right, lines = lines, text = text } end
    -- Cut: as many whole characters as fit beside the "…".
    local charWidth = M.CHAR_WIDTH[fs.font] or 7
    local keep = math.max(0, math.floor(room * lines / charWidth) - 1)
    local cut, count = "", 0
    for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if count == keep then break end
        cut, count = cut .. char, count + 1
    end
    return { left = left, right = left + math.min(room, (count + 1) * charWidth), lines = lines, text = cut .. "…" }
end

-- Run a frame script as the game would.
function M.run(frame, script, ...)
    local fn = frame.scripts[script]
    assert(fn, "no " .. script .. " script on frame")
    return fn(frame, ...)
end

function M.fire(event, ...)
    local snapshot = {}
    for i, f in ipairs(M.frames) do snapshot[i] = f end
    for _, f in ipairs(snapshot) do
        local reg = f.events[event]
        local matches = reg == true
        if type(reg) == "table" then
            for _, unit in ipairs(reg) do if unit == (...) then matches = true end end
        end
        if matches and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
    end
end

-- A real key press: the only thing that counts as a hardware event here.
function M.keyDown(key)
    M.hardware = true
    -- state.keyClearsAFK: the press brings me back from AFK before any addon sees it.
    if M.state.keyClearsAFK then M.state.afk = false end
    for _, f in ipairs(M.frames) do
        if f.keyboard and f.shown and f.scripts.OnKeyDown then f.scripts.OnKeyDown(f, key or "W") end
    end
    M.hardware = false
end

-- The mouse wheel over the game: frames listening for it (EnableMouseWheel)
-- get OnMouseWheel(delta), 1 up and -1 down; otherwise the key it is bound to
-- acts (pressKey). A hardware event, like a key press.
function M.wheel(delta)
    for _, f in ipairs(M.frames) do
        if f.mouseWheel and f.shown and f.scripts.OnMouseWheel then
            M.hardware = true
            f.scripts.OnMouseWheel(f, delta)
            M.hardware = false
            return
        end
    end
    M.pressKey(delta > 0 and "MOUSEWHEELUP" or "MOUSEWHEELDOWN")
end

-- A key (or wheel) bound in the game: an override binding (SetOverrideBindingClick)
-- presses its button; a key the player bound to "CLICK <frame>:<button>"
-- in Key Bindings (state.bindings[key], #606) presses that frame with that
-- mouse button, as the game does (confirmed in game for the buff button's,
-- #563); otherwise the key's own action happens, recorded in M.keyActions as
-- { key, action } (state.bindings[key], or "default").
function M.pressKey(key)
    local override = M.state.overrides[key]
    if override then
        local target = _G[override.button]
        if target then M.press(target, override.mouseButton) end
        return
    end
    local frameName, mouseButton = tostring(M.state.bindings[key] or ""):match("^CLICK (.+):(%w+)$")
    if frameName then
        local target = _G[frameName]
        if target then M.press(target, mouseButton) end
        return
    end
    M.keyActions[#M.keyActions + 1] = { key = key, action = M.state.bindings[key] or "default" }
end

------------------------------------------------------------------------
-- Spells and secure buttons
------------------------------------------------------------------------

-- Names of the buff spells the specs use, by ID. Kept apart from the addon's
-- own table (BuffData.lua) so the specs check it rather than echo it.
-- Each list is highest rank first: Forever's spell data has it so
-- (BuffTable.lua's ranks; spec/wow_spec.lua ties the two), and a rank's ID
-- isn't in rank order (Trueshot Aura's ranks 1 and 2 are Forever's own IDs,
-- above rank 5's), so the order is kept apart from the IDs (#434).
M.SPELL_NAMES = {}
-- [spell ID] = { name, rank }: its rank (1 the lowest) under the name it
-- was given here. A spec that names a spell by hand (M.SPELL_NAMES[id] =
-- name) gives it no rank, and one that renames it leaves the rank to the
-- old name.
M.SPELL_RANK = {}
local rankLists = {} -- [name] = its IDs as named, highest rank first
local function nameSpell(name, ids)
    local list = rankLists[name] or {}
    rankLists[name] = list
    for _, id in ipairs(ids) do
        M.SPELL_NAMES[id] = name
        local seen = false
        for _, have in ipairs(list) do seen = seen or have == id end
        if not seen then list[#list + 1] = id end
    end
    for i, id in ipairs(list) do M.SPELL_RANK[id] = { name = name, rank = #list - i + 1 } end
end
nameSpell("Mark of the Wild", { 9885, 9884, 8907, 5234, 6756, 5232, 1126 })
nameSpell("Gift of the Wild", { 21850, 21849 })
nameSpell("Thorns", { 9910, 9756, 8914, 1075, 782, 467 })
nameSpell("Arcane Intellect", { 10157, 10156, 1461, 1460, 1459 })
nameSpell("Arcane Brilliance", { 23028 })
nameSpell("Prayer of Fortitude", { 21564, 21562 })
nameSpell("Prayer of Spirit", { 27681 })
nameSpell("Prayer of Shadow Protection", { 27683 })
-- The forms buff mode can shift you back into (#495), and the rest of a
-- druid's: Classic Era's IDs, which Forever's SpellFlyout.lua shares for
-- the bears; the rest unconfirmed on Forever (docs/forever-facts.md).
nameSpell("Cat Form", { 768 })
nameSpell("Bear Form", { 5487 })
nameSpell("Dire Bear Form", { 9634 })
nameSpell("Travel Form", { 783 })
nameSpell("Aquatic Form", { 1066 })
nameSpell("Moonkin Form", { 24858 })
nameSpell("Ghost Wolf", { 2645 })
-- Resurrection spells (#599; see ASSUMPTIONS): [spell ID] = { cost } in
-- mana, highest rank first, as Forever's spell data gives them
-- (docs/forever-facts.md, "Resurrection"). Kept apart from the addon's
-- own list (Resurrect.lua) so the specs check it rather than echo it.
-- battle: a battle resurrection, which the addon never offers.
M.RESURRECT = {}
local function rezSpell(name, ids, costs, battle)
    nameSpell(name, ids)
    for i, id in ipairs(ids) do M.RESURRECT[id] = { cost = costs[i], battle = battle } end
end
-- What a resurrection costs now: nothing while state.freeSpells is set (the
-- Legacy perk The Quick and the Dead's window, #614; see ASSUMPTIONS).
local function rezCost(rez)
    if M.state.freeSpells then return 0 end
    return rez.cost
end
rezSpell("Resurrection", { 20770, 10881, 10880, 2010, 2006 }, { 1000, 800, 600, 380, 125 })
rezSpell("Redemption", { 20773, 20772, 10324, 10322, 7328 }, { 1000, 800, 600, 380, 125 })
rezSpell("Ancestral Spirit", { 20777, 20776, 20610, 20609, 2008 }, { 1000, 800, 600, 380, 125 })
rezSpell("Revive", { 1237951, 1237950, 1237949, 1237948, 437138 }, { 1000, 800, 600, 380, 125 })
rezSpell("Rebirth", { 20748, 20747, 20742, 20739, 20484 }, { 1000, 800, 600, 380, 125 }, true)
M.RESURRECT_CAST_SECONDS = 10
M.NOT_DEAD_ERROR = "Target is alive"
M.NO_MANA_ERROR = "Not enough mana"
M.IN_PROGRESS_ERROR = "Another action is in progress"
-- The group versions (#41): each covers the target's party (in a raid, the
-- whole raid: WoW Forever's, the owner, 2026-12-20, #611) and uses one
-- reagent, by item ID, as in Classic Era, and as
-- Forever's own data has them (docs/forever-facts.md, #202). Kept apart from the addon's table (BuffData.lua).
M.ITEM = { arcanePowder = 17020, holyCandle = 17028, sacredCandle = 17029, wildBerries = 17021,
    wildThornroot = 17026, symbolOfKings = 21177 }
M.GROUP_CASTS = {
    [23028] = M.ITEM.arcanePowder, [21564] = M.ITEM.sacredCandle, [21562] = M.ITEM.holyCandle,
    [27681] = M.ITEM.sacredCandle, [27683] = M.ITEM.sacredCandle,
    [21850] = M.ITEM.wildThornroot, [21849] = M.ITEM.wildBerries,
    -- Greater Blessings: Symbol of Kings, and they cover the target's class.
    [25898] = M.ITEM.symbolOfKings, [25918] = M.ITEM.symbolOfKings, [25894] = M.ITEM.symbolOfKings,
    [25916] = M.ITEM.symbolOfKings, [25782] = M.ITEM.symbolOfKings,
}
-- Group casts that cover the target's class in the group, not their party.
M.CLASS_CASTS = { [25898] = true, [25918] = true, [25894] = true, [25916] = true, [25782] = true }
-- Each rank's level (#459): [spell ID] = the level it is learned at, as
-- Forever's SpellLevels data has it. Read from the committed data file
-- (scripts/read_spell_levels.py's output), never from the addon's
-- BuffTable.lua, so the specs check the addon's table rather than echo it.
M.SPELL_LEVEL = dofile(M.ROOT .. "scripts/data/forever-spell-levels.lua").levels
-- The server's rank rule (#459; see ASSUMPTIONS): a rank reaches a player
-- whose level plus this is at least the rank's level.
M.LEVEL_MARGIN = 10
M.LOW_LEVEL_ERROR = "Target is too low level"
-- The game's rank text for a spell ID (#459), as GetSpellSubtext gives it:
-- "Rank 3" for a rank of a name with several, "" for a name with one
-- (Forever's data gives Blessing of Kings none), nil for a spell the client
-- doesn't have. state.spellSubtexts[id] overrides it.
function M.spellSubtext(id)
    local name = M.SPELL_NAMES[id]
    if not name then return nil end
    local given = M.state.spellSubtexts and M.state.spellSubtexts[id]
    if given ~= nil then return given end
    -- A spell a spec renamed keeps its rank under its old name.
    local ranked = M.SPELL_RANK[id]
    if not ranked or #(rankLists[ranked.name] or {}) < 2 then return "" end
    return "Rank " .. ranked.rank
end

-- The button's last result (#461): the line under it goes as soon as it
-- offers another player, but /friendly buffback still says it.
function M.lastResult(ns)
    for _, line in ipairs(ns.BuffButton.StatusLines()) do
        local text = line:match("^last result: (.*)$")
        if text then return text end
    end
end
nameSpell("Greater Blessing of Kings", { 25898 })
nameSpell("Greater Blessing of Wisdom", { 25918, 25894 })
nameSpell("Greater Blessing of Might", { 25916, 25782 })
nameSpell("Power Word: Fortitude", { 10938, 10937, 2791, 1245, 1244, 1243 })
nameSpell("Divine Spirit", { 27841, 14819, 14818, 14752 })
nameSpell("Shadow Protection", { 10958, 10957, 976 })
nameSpell("Blessing of Kings", { 20217 })
nameSpell("Blessing of Might", { 25291, 19838, 19837, 19836, 19835, 19834, 19740 })
nameSpell("Blessing of Wisdom", { 25290, 19854, 19853, 19852, 19850, 19742 })
nameSpell("Unending Breath", { 5697 })
nameSpell("Water Breathing", { 131 })
-- Water Walking: the shaman's spell, 546, and the item and potions' effects
-- that give it too (Forever's IDs from Wowhead's Forever pages: owner, #350).
-- Not in the extracted spell data: the addon hand-lists them.
nameSpell("Water Walking", { 546, 1299351, 11319, 1310296 })
nameSpell("Battle Shout", { 25289, 11551, 11550, 11549, 6192, 5242, 6673 })

-- Self-buffs (#44), by their IDs and names: Forever's spell data has each at
-- Classic Era's (docs/forever-facts.md; spec/bufftable_spec.lua checks the
-- generated table against M.SELF_RANKS). M.SELF_SPELLS[id] = { duration
-- (seconds, 0 for a toggle that never runs out), toggle, family }: cast on yourself, each puts its aura on you
-- from you (see cast), replacing one of the same spell and, for a family,
-- any other of that family of yours (the game keeps one Aspect, one aura,
-- one armor). Durations are Classic Era's (#326, item 6), except Trueshot
-- Aura's, which Forever's data gives.
M.SELF_SPELLS = {}
M.SELF_RANKS = {} -- [name] = its IDs, highest rank first
local function selfSpell(name, ids, info)
    nameSpell(name, ids)
    M.SELF_RANKS[name] = ids
    for _, id in ipairs(ids) do M.SELF_SPELLS[id] = info end
end
selfSpell("Battle Shout", { 25289, 11551, 11550, 11549, 6192, 5242, 6673 }, { duration = 120 })
selfSpell("Inner Fire", { 10952, 10951, 1006, 602, 7128, 588 }, { duration = 600 })
selfSpell("Ice Armor", { 10220, 10219, 7320, 7302 }, { duration = 1800, family = "armor" })
selfSpell("Frost Armor", { 7301, 7300, 168 }, { duration = 1800, family = "armor" })
selfSpell("Mage Armor", { 22783, 22782, 6117 }, { duration = 1800, family = "armor" })
selfSpell("Demon Armor", { 11735, 11734, 11733, 1086, 706 }, { duration = 1800, family = "demon" })
selfSpell("Demon Skin", { 696, 687 }, { duration = 1800, family = "demon" })
selfSpell("Lightning Shield", { 10432, 10431, 8134, 945, 905, 325, 324 }, { duration = 600 })
selfSpell("Righteous Fury", { 25780 }, { duration = 1800 })
-- Omen of Clarity is a passive talent on Forever, not a buff to cast (its
-- spell data, #44): named, but not a self-spell.
nameSpell("Omen of Clarity", { 16864 })
for name, ids in pairs({
    ["Aspect of the Hawk"] = { 25296, 14322, 14321, 14320, 14319, 14318, 13165 },
    ["Aspect of the Monkey"] = { 13163 }, ["Aspect of the Wild"] = { 20190, 20043 },
    ["Aspect of the Cheetah"] = { 5118 }, ["Aspect of the Pack"] = { 13159 }, ["Aspect of the Beast"] = { 13161 },
}) do selfSpell(name, ids, { duration = 0, toggle = true, family = "aspect" }) end
-- Trueshot Aura lasts 30 minutes on Forever (its spell data, #44), where
-- Classic's stays on: a timed buff. Forever's ranks 1 and 2 are 1299346 and
-- 1299348 (its spell data, build 1.60.1.70938: docs/forever-facts.md, #379).
selfSpell("Trueshot Aura", { 20906, 20905, 19506, 1299348, 1299346 }, { duration = 1800 })
for name, ids in pairs({
    ["Devotion Aura"] = { 10293, 10292, 1032, 10291, 643, 10290, 465 },
    ["Retribution Aura"] = { 10301, 10300, 10299, 10298, 7294 }, ["Concentration Aura"] = { 19746 },
    ["Shadow Resistance Aura"] = { 19896, 19895, 19876 }, ["Frost Resistance Aura"] = { 19898, 19897, 19888 },
    ["Fire Resistance Aura"] = { 19900, 19899, 19891 }, ["Sanctity Aura"] = { 20218 },
}) do selfSpell(name, ids, { duration = 0, toggle = true, family = "aura" }) end

-- Weapon buffs (#45): some of the stones, oils and poisons, by item ID, with
-- the spell each casts as it goes on and the enchant it leaves, from
-- Forever's own data (docs/forever-facts.md, "Weapon buffs"). Kept apart from
-- the addon's table (WeaponBuffs.lua) so the specs check it rather than echo it.
M.WEAPON = { brilliantWizardOil = 20749, lesserWizardOil = 20746, roughWeightstone = 3239,
    denseWeightstone = 12643, denseSharpeningStone = 12404, instantPoison6 = 8928, deadlyPoison5 = 20844,
    brilliantManaOil = 20748, majorFirestone = 13701, lesserFirestone = 1254, majorSpellstone = 13603 }
-- family: what the game counts it as when two share a hand (#619, below).
-- imbue: of the imbue layer (Forever's enchant effect 360), else a stone or
-- oil (effect 54): docs/forever-facts.md, "Two weapon buffs on one hand".
M.WEAPON_ITEMS = {
    [20749] = { spell = 25122, spellName = "Brilliant Wizard Oil", enchant = 2628, family = "wizardOil" },
    [20746] = { spell = 25119, spellName = "Lesser Wizard Oil", enchant = 2626, family = "wizardOil" },
    [20748] = { spell = 25123, spellName = "Brilliant Mana Oil", enchant = 2629, family = "manaOil" },
    [3239] = { spell = 3112, spellName = "Enhance Blunt Weapon", enchant = 19, fits = "blunt", family = "weightstone" },
    [12643] = { spell = 16622, spellName = "Enhance Blunt Weapon V", enchant = 1703, fits = "blunt",
        family = "weightstone" },
    [12404] = { spell = 16138, spellName = "Sharpen Blade V", enchant = 1643, fits = "blade", family = "sharpening" },
    [8928] = { spell = 11340, spellName = "Instant Poison VI", enchant = 625, family = "poison", imbue = true },
    [20844] = { spell = 25351, spellName = "Deadly Poison V", enchant = 2630, family = "poison", imbue = true },
    [13701] = { spell = 17949, spellName = "Firestone", enchant = 1825, family = "warlock", imbue = true },
    [1254] = { spell = 758, spellName = "Firestone", enchant = 1803, family = "warlock", imbue = true },
    [13603] = { spell = 1237159, spellName = "Spellstone", enchant = 8061, family = "warlock", imbue = true },
}
-- A warlock's Create spells (#619): cast on yourself, each puts one stone
-- in your bags. [spell ID] = the item it makes (Forever's data).
M.CREATES = { [17953] = 13701, [6366] = 1254, [17728] = 13603 }
nameSpell("Create Firestone", { 17953, 6366 })
nameSpell("Create Spellstone", { 17728 })
-- One length for all: the game's are 30 minutes for stones, oils and poisons,
-- an hour or more for imbues (docs/forever-facts.md, #620); the addon
-- reads the time left only for #620's safety net, never to renew one.
M.WEAPON_BUFF_SECONDS = 1800
-- A shaman's imbues: cast on yourself, each puts its enchant on your main hand.
M.IMBUES = {} -- [spell ID] = its enchant ID
for name, ranks in pairs({ ["Rockbiter Weapon"] = { { 16316, 1664 }, { 10399, 503 }, { 8017, 29 } },
    ["Windfury Weapon"] = { { 16362, 1669 }, { 8232, 283 } } }) do
    for _, rank in ipairs(ranks) do
        nameSpell(name, { rank[1] })
        M.IMBUES[rank[1]] = rank[2]
    end
end
-- Two weapon buffs on one hand (#619): [enchant ID] = { family, imbue }, from
-- the lists above. An imbue shares a hand with a stone or oil (#620); with
-- state.unnamedReplace, only in the pairs Blizzard names (M.NAMED_PAIRS,
-- docs/forever-facts.md), and in any other the new one takes the old off.
M.ENCHANT_FAMILY = {}
for _, buff in pairs(M.WEAPON_ITEMS) do M.ENCHANT_FAMILY[buff.enchant] = { family = buff.family, imbue = buff.imbue } end
for _, enchant in pairs(M.IMBUES) do M.ENCHANT_FAMILY[enchant] = { family = "shaman", imbue = true } end
M.NAMED_PAIRS = {
    shaman = { sharpening = true, weightstone = true, wizardOil = true },
    poison = { sharpening = true, weightstone = true },
    warlock = { wizardOil = true },
}
-- Things to wear: [item ID] = { class (2 a weapon, 4 armour), use = the name
-- of its own Use effect, if it has one, edge = "blade" or "blunt" }. A stone
-- goes only on the weapons its spell names (sharpening: a blade; weights: a
-- blunt one), as in Classic: unconfirmed for Forever (#409).
M.GEAR = { sword = 1001, mace = 1002, dagger = 1003, useSword = 1004, shield = 1005, heldItem = 1006 }
M.GEAR_INFO = {
    [1001] = { class = 2, edge = "blade" }, [1002] = { class = 2, edge = "blunt" }, [1003] = { class = 2, edge = "blade" },
    [1004] = { class = 2, use = "Bladestorm", edge = "blade" }, [1005] = { class = 4 }, [1006] = { class = 4 },
}
M.WRONG_WEAPON_ERROR = "Invalid target."

-- Food buffs (#544): some of the foods that give Well Fed, by item ID, with
-- the spell each casts as you eat and the Well Fed it gives, from Forever's
-- own data (docs/forever-facts.md, "Food buffs"). Kept apart from the addon's
-- table (FoodBuffs.lua) so the specs check it rather than echo it.
M.FOOD = { spicedWolfMeat = 2680, roastedBoarMeat = 2681, smokedDesertDumplings = 20452, monsterOmelet = 12218,
    goldthornTea = 10841, candyBar = 7807 }
M.FOOD_ITEMS = {
    [2680] = { spell = 1248378, spellName = "Nutritious Food", wellFed = 1248420, name = "Spiced Wolf Meat" },
    [2681] = { spell = 1248380, spellName = "Nutritious Food", wellFed = 1248422, name = "Roasted Boar Meat" },
    [20452] = { spell = 1248401, spellName = "Nutritious Food", wellFed = 1248422, name = "Smoked Desert Dumplings" },
    [12218] = { spell = 1248394, spellName = "Nutritious Food", wellFed = 1248406, name = "Monster Omelet" },
    [10841] = { spell = 1249906, spellName = "Nutritious Drink", wellFed = 1249907, name = "Goldthorn Tea" },
    [7807] = { spell = 5004, spellName = "Food", wellFed = 19705, name = "Candy Bar" },
}
-- Every Well Fed the client knows: the foods' above, and one Classic Era food
-- of no item here (Smoked Desert Dumplings' old 24799), all named "Well Fed"
-- in Forever's data. A food that gives none: Tough Jerky (117) casts "Food" (433).
M.WELL_FED = { [1248420] = true, [1248422] = true, [1248406] = true, [1249907] = true, [19705] = true,
    [24799] = true }
M.PLAIN_FOOD = 117
M.EATING_AURA = 433 -- "Food": what a buff food's spell puts on you while you eat (Forever's data)
M.EATING_TICK = 10 -- seconds of eating before Well Fed (Forever's data: the effect's 10000 ms)
M.EATING_SECONDS = 30 -- how long a meal lasts at most (unconfirmed: Classic's)
M.WELL_FED_SECONDS = 900 -- how long Well Fed lasts (unconfirmed: 15 minutes, #544's research)
M.ALREADY_FED_ERROR = "You are already Well Fed." -- Forever's SPELL_FAILED_CUSTOM_ERROR_239
M.COMBAT_ERROR = "You can't do that while in combat."

------------------------------------------------------------------------
-- ASSUMPTIONS ABOUT WOW FOREVER. Each is a state setting so specs can try the
-- alternatives; the defaults are guesses, not facts. The launch test pass
-- (Nov 4) checked these in game and they worked, except the four IDs on #207
-- and the Salvation, Mass Salvation and Revoke ones, which Blizzard removed
-- right before launch (#208), and the [@player] cast added since (#198),
-- which is unconfirmed: #213. The simulation stays as it is, as a record of
-- what it models.
--   Errors and stacks (#642, unconfirmed): an addon file's error starts
--                         "Interface/AddOns/<addon>/<file>.lua:<line>: ", and
--                         debugstack(level) lists one call a line, the
--                         nearest first, each starting the same way: M.load
--                         names the files so. Searched: warcraft.wiki.gg's
--                         debugstack page (shows only "file.lua:2: in
--                         function") and Blizzard's Forever UI code at
--                         2b3f093, which doesn't say. The addon also reads
--                         backslashes, [string "@..."] and a path cut at the
--                         front; any other form leaves the file and line out
--                         of a report.
--   Chat links (#642): a click on an addon's own link ("|Haddon:...") only
--                         triggers EventRegistry's "SetItemRef"; M.clickLink
--                         is that click. Source: Blizzard's Forever UI code,
--                         ItemRefHandlersShared.lua (docs/forever-facts.md).
--   Pressing a disabled button (#562; key bindings confirmed in game, #563):
--                         wow.press and wow.pressHalf do nothing on a button
--                         that is disabled (SetEnabled(false) or Disable()):
--                         no PreClick, OnClick or PostClick and no secure
--                         action, as Button:Click does. The mouse case is
--                         standard UI behaviour; that a key binding
--                         (CLICK <name>:LeftButton) also does nothing is
--                         confirmed in game (the owner, 3 Dec 2026, on
--                         1.7.2: #563). Enable() or
--                         SetEnabled(true) makes it work again.
--   GetPoint past the last anchor (#491, unconfirmed: #504): a region's
--                         GetPoint(n) for an n past GetNumPoints() (none
--                         yet, say) raises an error, the pessimistic side:
--                         the addon asks GetNumPoints() first.
--   Chat from players (#40, unconfirmed: #352): CHAT_MSG_WHISPER,
--                         CHAT_MSG_SAY and CHAT_MSG_PARTY (and _LEADER)
--                         name the sender by their whole name,
--                         "First-Surname", as CHAT_MSG_ADDON does (confirmed,
--                         #138), and their text is plain in the open world
--                         (inside an instance it may be secret, #32). Specs
--                         fire them with wow.whisper, wow.say and wow.party; the addon
--                         ignores a sender with no surname, the pessimistic
--                         side.
--   Settings pages (#267, confirmed in game by the owner, 1.1.0): a shown frame
--                         with no parent counts as visible (IsVisible true),
--                         and our pages have no parent until the Settings
--                         window adopts them. The addon hides each page when
--                         it creates it, so none fires OnShow until the window
--                         shows it (a frame already visible fires none: not
--                         confirmed for the first take-in: #289).
--                         Settings.OpenToCategory here adopts the page
--                         (parent = wow.settings.window), shows it, runs its
--                         OnShow if it was hidden, and hides the page shown
--                         before.
--   /cast <name> (#434; unconfirmed on Forever: #437) casts the highest
--                         rank of that name in your spellbook, by rank, as on
--                         Classic Era (a macro without a rank always casts your
--                         highest rank). Never by spell ID: Forever's Trueshot
--                         Aura ranks 1 and 2 have IDs above rank 5's, and some
--                         Classic rank 1s (Battle Shout, Inner Fire, Devotion
--                         Aura) are above rank 2's. Each name's ranks are its
--                         nameSpell list, highest first (M.SPELL_RANK).
--   /cast <name>(<rank text>) (#459; UNCONFIRMED on Forever, #463 says how
--                         to check it) casts exactly the known
--                         spell of that name whose rank text is that, as on
--                         Classic Era; anything else is "Unknown spell".
--                         GetSpellSubtext and C_Spell.GetSpellSubtext give a
--                         spell's rank text: "Rank N" for a name of several
--                         ranks, "" for a name of one (M.spellSubtext).
--   The rank rule (#459; the server's, from cmangos-classic and vmangos
--                         SpellMgr::SelectAuraRankForLevel; Forever's margin
--                         UNCONFIRMED in game: #463): a rank cast on another player
--                         fails with "Target is too low level" when their
--                         level plus 10 is below the rank's level (M.SPELL_LEVEL,
--                         Forever's SpellLevels data). Never for a group
--                         version (not known) or a cast on yourself. A player
--                         is level 60 (state.defaultLevel, set by wow.boot)
--                         unless unit.level says otherwise.
--   state.targetNameForm  how /target and /targetexact spell a two-part
--                         name: "space" ("Nikki Shifts", default) or "hyphen"
--   state.sentTargetForm  what UNIT_SPELLCAST_SENT gives as the target:
--                         "first" (default), "full" or "none"
--   state.cvars.ActionButtonUseKeyDown  "1" (default): secure buttons act
--                         on key down; "0": on key up
--   Passers-by (#39; UNCONFIRMED in game, #414 says how to check each):
--                         a stranger on a nameplate answers UnitIsPlayer,
--                         UnitIsUnit, UnitCanAssist, UnitIsDeadOrGhost,
--                         UnitIsConnected, UnitAffectingCombat and UnitIsPVP
--                         with plain booleans out of combat, and their aura
--                         list and times as a group member's. Unit fields:
--                         cantAssist (UnitCanAssist false: the other faction,
--                         a duel; also fails the macro's [help]), inCombat
--                         (UnitAffectingCombat true); secrets.canAssist and
--                         secrets.combat make those answers secrets. A
--                         hostile unit can't be assisted either.
--   /cast [@player] Spell (#198) casts on that unit without changing your
--                         target; the other conditions ([nodead]) test that unit.
--                         An empty condition list after the @ is fine. SENT
--                         names the unit by its first name, as for any target.
--                         UNCONFIRMED in game: #213 says how to check it.
--   Self-buffs (#44; UNCONFIRMED in game, #326 says how to check each):
--                         the spells in M.SELF_SPELLS, at the IDs and names
--                         Forever's spell data gives (Classic Era's), with
--                         Classic Era's durations, except Trueshot Aura's 30
--                         minutes (Forever's data). A toggle (Aspect, paladin
--                         aura) never runs out (duration and expirationTime 0). Cast on you, the aura goes on from
--                         you, replacing your others of its family. "/cast
--                         !Spell" casts nothing while that toggle of yours is
--                         on; "/cast Spell" without "!" switches it off (the
--                         pessimistic reading). C_Spell.IsSpellUsable and
--                         IsUsableSpell answer from state.unusable[spell name]:
--                         "power" gives false, true (not enough rage or mana),
--                         "other" false, false (Shadowform, a form); the cast
--                         of an unusable spell fails with the game's error. An
--                         unknown spell is not usable. IsMounted, UnitOnTaxi,
--                         GetShapeshiftForm and UnitPowerType answer from
--                         state.mounted, state.onTaxi, state.form (0: none,
--                         unconfirmed on Forever: #454; M.setForm changes it
--                         and fires UPDATE_SHAPESHIFT_FORM, #452; each
--                         form has its spell, #485: M.setForm(n, spellId)
--                         names it, GetShapeshiftFormInfo(n) gives it as its
--                         fourth answer and GetShapeshiftFormID its number
--                         (M.FORM_IDS: Moonkin 24858 is 31), all Classic
--                         Era's, UNCONFIRMED on Forever (#488); a druid in Moonkin Form
--                         casts every buff without leaving it (the owner,
--                         18 Nov), but not a weapon buff (unknown: the
--                         pessimistic side)
--                         and state.powerType ("MANA" unless set);
--                         state.selfSecrets = { mounted, taxi, form, power,
--                         usable } makes those answers secrets. A shaman's
--                         Ghost Wolf (M.setGhostWolf, #466) is form 1 and an
--                         aura of spell 2645 on you, both UNCONFIRMED on
--                         Forever (#467): a spec can give form 0
--                         (state.ghostWolfForm) or no such aura
--                         (state.ghostWolfAura false), and the game still
--                         stops a cast in it. A form's spell (#495; Cat,
--                         Bear, Dire Bear, Travel, Aquatic and Moonkin Form,
--                         Ghost Wolf, by Classic Era's IDs; Forever's
--                         SpellFlyout.lua has the bears') shifts you:
--                         "/cast !Form" does nothing in that form (Classic's
--                         macro rule, from forum posts only), state.formRefusals
--                         refuses it at once with the game's text, and whether
--                         the form changes before or after
--                         UNIT_SPELLCAST_SUCCEEDED (state.formAfterSucceeded)
--                         is a spec's choice: all UNCONFIRMED on Forever
--                         (#498). Your own
--                         buffs stay listed past their time unless
--                         state.expirePlayerAuras is set (then, as a group
--                         member's, one whose time has come is gone).
--   Mounts (#589):        M.mount(spellId) puts you on a mount: IsMounted()
--                         says true and the mount's spell is a buff on you
--                         (no times, as a form's), then UNIT_AURA fires;
--                         M.dismount() takes both away. C_MountJournal.
--                         GetMountFromSpell(id) gives M.MOUNTS[id] (a mount
--                         ID) or nil for any other spell, as Forever's API
--                         docs say (Gethe/wow-ui-source branch forever,
--                         MountJournalDocumentation.lua; state.mountJournal
--                         Error makes it fail, state.selfSecrets.mountJournal
--                         its answer a secret). M.MOUNTS uses Classic Era's
--                         Brown Horse (458). That a mount is a buff of its
--                         summon spell is Forever's own data (#590,
--                         docs/forever-facts.md), not seen in game:
--                         state.mountUncounted makes IsMounted() say false on
--                         a mount, the other way the owner's report could go.
--                         M.flightPath(on) is a flight path as the owner saw
--                         it in game (#589): UnitOnTaxi("player") and
--                         IsMounted() both true in flight, both false once
--                         you land; state.onTaxi set alone is UnitOnTaxi
--                         with IsMounted() false (a second guard).
--                         Any /cast or /use a macro runs while you're mounted
--                         or on a flight path is recorded in M.ridingActions
--                         ({ line, by, at, taxi }), and on a mount it takes
--                         you off it and casts as usual (the pessimistic
--                         reading of the game's auto-dismount); on a flight
--                         path nothing is cast. None of this fires
--                         PLAYER_MOUNT_DISPLAY_CHANGED or PLAYER_CONTROL_LOST
--                         or _GAINED: documented on Forever, but whether they
--                         fire then isn't known (the pessimistic side; a spec
--                         fires them itself, early ones too, #589, #594).
--   Weapon buffs (#45; the IDs are Forever's own data, the rest UNCONFIRMED
--                         in game, #409 says how to check each):
--                         GetWeaponEnchantInfo gives has, ms left, charges
--                         and enchant ID for slots 16, 17 and 18 in turn
--                         (the owner's dump: false at 1, 5 and 9 when bare),
--                         one per hand, an imbue before a stone or oil
--                         (Forever's UI source, #619).
--                         Two layers per hand (#619, #620):
--                         C_Item.GetWeaponEnchantInfo(Enum.WeaponSlot) gives
--                         a list with one entry per enchant on that hand
--                         ({ hasEnchant, enchantType 2 for a stone or oil,
--                         3 for an imbue, timeLeft, charges, enchantID,
--                         enchantIconID }), the imbue first, an empty list
--                         when bare. An imbue shares a hand with a stone or
--                         oil (the owner's decision on #620; Blizzard names
--                         only some pairs, M.NAMED_PAIRS, and no first-hand
--                         test of the rest was found). state.unnamedReplace
--                         is the other reading: in a pair Blizzard doesn't
--                         name, the new one takes the other layer's off. Two
--                         of one layer: the new replaces the old. M.enchant,
--                         and M.unenchant (cancelled) fire
--                         WEAPON_ENCHANT_CHANGED, as Forever's buff frame
--                         expects, one event for one change; whether one
--                         which runs out fires it isn't known, so it doesn't
--                         here. M.equip (another weapon) fires
--                         WEAPON_SLOT_CHANGED, which that frame hears too,
--                         and the enchant event; whether a swap fires both
--                         isn't known, so state.swapFiresSlotOnly keeps the
--                         second back.
--                         C_Item.GetItemGUID(ItemLocation) tells one weapon
--                         from another of its kind (state.weaponCopy);
--                         state.weaponSecrets.guid makes it a secret,
--                         .guidError fails it. A Firestone or Spellstone goes
--                         on as a stone does ("/use item:N" then "/use 16"); "/cast Create
--                         Firestone" (or Spellstone) puts one in your bags,
--                         unless state.unusable names it (no Soul Shard, say).
--                         "/use item:N" then "/use 16" (or 17) puts item N
--                         on that slot in one press, as a cast of the item's
--                         spell; "/use 16" with no item waiting fires the
--                         weapon's own Use. An imbue goes on the main hand
--                         by itself (state.imbuePicks: it waits for a
--                         weapon to be picked, as an item does). Every one lasts 30 minutes (Forever's
--                         data). In a druid's form or Ghost Wolf, with the
--                         autoUnshift setting on (the default, as Classic's;
--                         the same for every buff spell, all "not while
--                         shapeshifted" in Forever's data, #452),
--                         the game cancels the form and carries on: the
--                         pessimistic choice. Off, it refuses with "You
--                         can't do that while shapeshifted." A sharpening
--                         stone goes only on a blade and a weightstone on a
--                         blunt weapon; on another the game refuses at once
--                         ("Invalid target."), as in Classic. A weapon is
--                         item class 2; GetItemSpell names a weapon's own
--                         Use, and nil for none. IsUsableItem answers from
--                         state.unusableItems only, never from how many you
--                         carry (whether Forever's does is unconfirmed: the
--                         pessimistic reading).
--   Food buffs (#544; the IDs and the 10 seconds are Forever's own data, the
--                         rest UNCONFIRMED in game, #545 says how to
--                         check each): "/use item:N" of a food (M.FOOD_ITEMS)
--                         sends and lands a cast of its spell at once (or
--                         after state.castLatency), takes one from your
--                         bags, and puts the eating aura on you ("Food",
--                         433, M.EATING_SECONDS); after M.EATING_TICK
--                         seconds still eating, Well Fed (its spell, as an
--                         aura of yours, lasting M.WELL_FED_SECONDS)
--                         replaces any Well Fed you had: the pessimistic
--                         choice (a food wasted), where Forever may refuse
--                         with M.ALREADY_FED_ERROR (state.alreadyFedRefuses;
--                         state.unlistedWellFed, a Well Fed spell the addon's
--                         list lacks, counts as one).
--                         M.interruptMeal (moving, standing up) ends the
--                         meal with no Well Fed, and so does any cast, a
--                         form or Ghost Wolf changing, or using another item:
--                         any press stands you up (the owner, #544). In combat the game refuses
--                         the food (M.COMBAT_ERROR); state.foodRefusal (text)
--                         makes the server refuse it. In a druid's form or
--                         Ghost Wolf it acts as for a weapon buff's item.
--                         UNIT_SPELLCAST_SENT names the food as its target
--                         (state.foodSentTarget another name), never you.
--                         Dying ends a meal and takes Well Fed away. A food
--                         that gives none (M.PLAIN_FOOD) is eaten with no
--                         Well Fed.
--   Resting (#449; the API is Forever's own UI data, docs/forever-facts.md;
--                         true in an inn, confirmed in game in Brill on 18
--                         Nov; elsewhere unconfirmed, #450 closed unchecked):
--                         IsResting() answers true or false, never nil
--                         (state.resting), and a secret with
--                         state.restingSecret, which the data doesn't
--                         allow for (the pessimistic side).
--                         PLAYER_UPDATE_RESTING fires, with no payload,
--                         after the answer changes (M.rest).
--   /cleartarget then /targetexact X leaves your old target as the "last
--                         target", so /targetlasttarget brings it back (setTarget)
--   Mouse clicks, like key presses, act on the half the key-down setting
--                         picks (Blizzard's 10.x template may act on the up half
--                         for mouse clicks; the addon re-arms on both halves)
--   Text emotes need no key press (owner, in game, 2026-11-09: #236); only
--                         /say and /yell do (see PerformEmote).
--   A press of a button (M.press, and so a key or the wheel bound to it) is
--                         one hardware event, its PreClick and PostClick
--                         included: /say may go from either half (#271).
--                         A click from code (Button:Click) is none: it runs
--                         PreClick, OnClick and PostClick, with down false
--                         unless given, and no secure action (#285). That a
--                         code click runs PreClick and PostClick follows the
--                         game's API docs; check it in game with
--                         /run FriendlyForeverBuffButton:Click() while
--                         /friendly debug on shows the press hooks.
--                         UNCONFIRMED in game: #275 says how to check it.
--   state.errorBeforeFailed  a refused cast's error text (UI_ERROR_MESSAGE)
--                         comes before UNIT_SPELLCAST_FAILED instead of after
--                         (default false); the addon accepts either order
--   state.castLandsOn     a unit token: casts go to that unit instead of your
--                         target (a test hook for "the cast went to someone
--                         else"; nil by default). A PvP flag such a cast
--                         catches goes in M.flaggedElsewhere, not M.flaggedBy:
--                         in the game /targetexact can't land on a player with
--                         another name (#76). A macro's conditions ([help,nodead])
--                         are checked on the unit the cast lands on as well as
--                         on your target, and nothing is cast unless both hold
--                         (#84): in the game they apply to the unit the cast
--                         goes to, and requiring both is the pessimistic choice.
--   GetBindingKey(action) answers the first key, in sorted order, whose
--                         state.bindings entry is that action, or nil. The
--                         game answers every key bound to it; the first is
--                         the one Key Bindings shows first (confirmed in game at launch).
--   CreateFrame with "BasicFrameTemplateWithInset" gives the frame a
--                         CloseButton whose own click only hides the frame
--                         (the game's template does the same; confirmed in game at launch).
--   A guild roster row's zone (#486), GetGuildRosterInfo's sixth answer
--                         (warcraft.wiki.gg's API page; an offline member's is
--                         where they last were): state.guildZones[name], else ""
--                         (not filled in yet). Whether the game fills it in on
--                         the first roster update after a login, and whether it
--                         is ever a secret, is unconfirmed (quality issue #487):
--                         the default is the pessimistic "", and
--                         state.guildZoneSecret makes it a secret.
--   Region edges: GetTop and GetBottom answer region.top and region.bottom,
--                         set by a spec, or nil (not laid out yet, the
--                         pessimistic case). A clamped frame's edges aren't
--                         moved: a spec sets where they are (#645). A scroll frame keeps
--                         SetVerticalScroll's offset, and its range is
--                         frame.scrollRange (0 when unset). SetHeight keeps the height given.
--   Override bindings (SetOverrideBindingClick, ClearOverrideBindings) are
--                         blocked in combat, and allowed in PLAYER_REGEN_DISABLED's
--                         handlers (as secure frames are). state.unbindable[key]:
--                         the game rejects that key (an error here).
--   unit.secrets = { name = true, pvp = true, auras = true }: that one unit's
--                         name, PvP flag or buffs read as secrets (as for a
--                         stranger in a restricted moment); role and mainTank
--                         likewise for its group role and Main Tank assignment;
--                         auraTimes for its buffs' duration and expirationTime
--                         alone (the buffs themselves readable).
--   Guild ranks (#496): GetGuildRosterInfo's third answer is the member's
--                         rank index, 0 for the guild master, and GetGuildInfo
--                         ("player") gives the guild's name, your rank's name
--                         and index (warcraft.wiki.gg's API pages, read through
--                         search results only: the wiki couldn't be reached).
--                         state.guildRanks[name] sets it (M.DEFAULT_GUILD_RANK
--                         otherwise), and state.guildRankSecret (true, or a set
--                         of names) makes it a secret. GetServerTime() is the
--                         server's clock in epoch seconds, here time() plus
--                         state.serverSkew. All unconfirmed on Forever: the
--                         quality issue #523.
--   The guild's key (#577): the guild leader controls key a guild by
--                         GetGuildInfo("player")'s name alone, never the
--                         realm, which live Forever answers as "" (the owner,
--                         1 Dec 2026). The guild specs set state.realm = "".
--   Guild rank names (#496 part 3): GuildControlGetNumRanks() is how many
--                         ranks the guild has, the guild master's included
--                         (state.guildNumRanks, 5 by default; nil makes it
--                         unreadable), and GuildControlGetRankName(i) is rank
--                         i's name, i = 1 the guild master's, so roster rank
--                         index r is name r + 1: state.guildRankNames[i - 1],
--                         else "Rank i"; nothing past the count.
--                         state.guildRankNameSecret makes the names secrets.
--                         Blizzard's Forever UI calls both as globals (its
--                         `forever` branch, 1.60.1.71091); the index base and
--                         whether they can be secret are unconfirmed: #533.
--   The realm (#508): GetRealmName() answers state.realm, "" by default,
--                         as live Forever does (the owner's check, #574,
--                         docs/forever-facts.md). The Classic Era API
--                         (warcraft.wiki.gg); Forever's names carry no realm,
--                         and neither the characters' records (#574) nor the
--                         guild key (#577) read it. A spec that wants one sets
--                         state.realm.
--   Level-ups (#273): UNIT_LEVEL is assumed to fire for party1..4 with that
--                         unit token when a member levels up (unit.level is
--                         what UnitLevel answers). Not yet confirmed in game:
--                         see quality issue #291. The test
--                         helper wow.levelUp(token, level) sets the level and
--                         fires it; unit.secrets.level makes UnitLevel a secret.
--   A group member's buff times (#42): unit.auraDurations[i] and
--                         unit.auraExpires[i] (GetTime() clock; 0: never runs
--                         out) give aura i's duration and expirationTime. Unset,
--                         they're nil: whether Forever shows group members'
--                         buff times, or makes them secret (Midnight hides
--                         some aura durations from addons), was confirmed in
--                         game at launch. A buff whose expiry has come is gone
--                         from GetAuraDataByIndex, with no UNIT_AURA, so the
--                         addon must look again. M.wearBuff puts one on.
--   GetAuraDataByIndex's filter (#471): nil is read as "HELPFUL", as the
--                         game does. "HELPFUL" lists only helpful auras (yours
--                         with isHelpful = true; a group member's unit.auras),
--                         "HARMFUL" only harmful ones (yours with isHarmful =
--                         true, also on your own raid slot; a group member's
--                         unit.harmfulAuras, spell IDs, secret while units are
--                         restricted or unit.secrets.auras is set, as their
--                         helpful auras are). Any other filter,
--                         the game's combined ones ("HELPFUL|PLAYER") among
--                         them, raises an error: the pessimistic choice, so a
--                         misspelt filter fails its spec instead of passing.
--                         Source: warcraft.wiki.gg's C_UnitAuras.GetAuraDataByIndex
--                         page (filter defaults to "HELPFUL").
--   C_Spell.GetSpellInfo(name) and GetSpellTexture(name) answer only for a
--                         spell you know (likewise GetSpellInfo(name)), as the
--                         game's name lookup goes through your spellbook; by
--                         ID it answers for any spell.
--   In a raid, party1..4 are the other members of your own subgroup (#322;
--                         the game's documented unit tokens: "partyN" stays
--                         valid in a raid for your subgroup). They answer as
--                         the same unit as the member's raidN slot, and follow
--                         unit.subgroup. Source: warcraft.wiki.gg's UnitId page.
--                         UNCONFIRMED in game: in a raid, run
--                         /run for i=1,4 do print(i, UnitName("party"..i)) end
--                         and compare with the raid frames' subgroup (#322).
--                         state.inRaidUnreadable and
--                         state.inGroupUnreadable make IsInRaid() and IsInGroup() secrets.
--   UnitGroupRolesAssigned and GetPartyAssignment("MAINTANK") both exist and
--                         answer for group units (unit.role, unit.mainTank;
--                         Main Tank answers false outside a raid);
--                         which of them Forever has was confirmed in game at launch.
--                         Roles are TANK, HEALER, DAMAGER, or NONE until chosen
--                         (HEALER and DAMAGER: the owner's fact, #408).
--   UnitInRange(unit) answers inRange, checkedRange for group units (unit
--                         fields outOfRange, rangeUnknown); in a raid, setGroup
--                         gives you your own raid slot (#255: the game puts you
--                         in one) as raidN+1, the same unit table as "player",
--                         so a spec sets your subgroup with
--                         state.units.player.subgroup (1 unless set), and
--                         setGroup(..., opts) with opts.noPlayer leaves it out.
--                         Where the game puts you among the raidN slots is
--                         unconfirmed (#307); the last slot is a guess, and
--                         addon code must not rely on it.
--   Distance to a member (#606; documented on Forever, its behaviour
--                         unconfirmed in game): UnitDistanceSquared(unit)
--                         answers the distance squared and true for a
--                         member with unit.distance, outside an instance
--                         only; inside one, 0 and false (Blizzard's raid
--                         frames use it only when the second answer is
--                         true; the wiki says it gives nothing inside). For
--                         a released player it is to wherever unit.distance
--                         says: whether the game measures to the ghost or
--                         the corpse is unknown (#600).
--   Resurrection (#599; what #600's research found is in
--                         docs/forever-facts.md): M.RESURRECT's spells, by
--                         Forever's IDs (docs/forever-facts.md); a cast
--                         needs a dead target (a ghost too, reached
--                         through its slot with [@unit]: whether the game
--                         measures to the ghost or the corpse is unknown, so
--                         the unit's own range fields decide) and its cost
--                         in state.mana, else fails with M.NOT_DEAD_ERROR or
--                         M.NO_MANA_ERROR; then you cast for
--                         M.RESURRECT_CAST_SECONDS (UnitCastingInfo answers),
--                         it is on its way meanwhile, and only then
--                         (UnitHasIncomingResurrection, as the wiki says,
--                         #600; state.rezStaysIncoming, the other reading,
--                         keeps it true until they accept or decline,
--                         M.acceptResurrect, M.declineResurrect), and the mana
--                         is spent as it lands. While it is cast, any other
--                         cast is refused with M.IN_PROGRESS_ERROR (Classic's
--                         text). A hunter feigning death
--                         (unit.feigning) reads as dead to UnitIsDeadOrGhost
--                         (pessimistic), and UnitIsFeignDeath says so. The
--                         costs are fixed numbers here; the game's are a
--                         percent of base mana. [nocombat] holds out of a fight.
--                         The Legacy perk The Quick and the Dead (#614):
--                         while state.freeSpells is set, a resurrection costs
--                         no mana, and GetSpellPowerCost gives no list at all
--                         ("nil": Blizzard's documentation, "may return nil if
--                         spell ... has no resource costs", #621), a list with
--                         no mana entry ("empty") or a mana entry of 0
--                         ("zero"); IsSpellUsable says it isn't short.
--                         Your mana (#640): UnitPower("player") is always a
--                         secret to an addon, in a fight or out of it
--                         (Blizzard's SecretWhenUnitPowerRestricted; Forever
--                         addons found it so in game, docs/forever-facts.md).
--                         There is no switch for a plain number, so no test
--                         can pass on one. Whether it's enough is
--                         IsSpellUsable's second answer, which the game never
--                         makes a secret.
--                         No resurrection on its way is nil (the wiki:
--                         "nil/false otherwise"). A released player may not
--                         pass a macro's [help] (unit.ghostNoHelp; unknown),
--                         but does pass [dead].
--   Casts on members out of reach (#260): a cast on a unit that is hidden (out
--                         of sight, or zoneOut) fails with "Target not in line
--                         of sight", and one on a unit marked outOfRange with
--                         "Out of range." (also outOfSpellRange; M.LINE_OF_SIGHT_ERROR,
--                         M.OUT_OF_RANGE_ERROR), as castFailures does; the game
--                         refuses both, though its exact wording is unconfirmed
--                         (#307).
--                         A spell-range check (C_Spell.IsSpellInRange) answers
--                         nil for a hidden unit and false for one outOfRange.
--                         Pessimistic: the real game may let a cast near the
--                         range's edge land.
--   Fonts (#265): the game's FontInstance:SetFontObject takes a Font object or
--                         its name, and an unknown name is an error;
--                         GetFontObject gives the Font object, a table with
--                         GetName(). wow.FONTS lists the names the simulation
--                         knows; wow.font(name) gives the object (one per name).
--   reloadInPlace (#296): a real /reload throws away the Lua state, and every
--                         pending C_Timer callback with it. reloadInPlace drops
--                         the addon's timers, and keeps the simulated game's own
--                         (replies, rosters arriving, the breath bar, addon
--                         message echoes: M.gameAfter). It does NOT reset the
--                         addon's Lua state, which a real reload does, so an
--                         addon flag such as "my timer is running" stays set
--                         with its timer gone. A faithful reload test uses a
--                         fresh copy (wow.newClient, or wow.boot with the
--                         roster arriving at PLAYER_ENTERING_WORLD).
--   Who cast a group member's buff (#256): unit.auraSources[i] is the
--                         caster's unit token. Unset, wow.boot reads it as
--                         "player" (yours): the game names a group member's
--                         caster (confirmed in game at launch) and most specs
--                         mean "they have yours". false means the game names
--                         no caster, which the addon takes as someone outside
--                         the group (the owner's decision on #256);
--                         opts.unnamedCasters makes every unset one so.
--   Members elsewhere (#256): a member outside the instance you're in (or in
--                         another zone) reads as not visible (UnitIsVisible
--                         false) with an unchecked range (UnitInRange false,
--                         false): M.zoneOut, M.zoneIn. A member inside but
--                         farther than the game shows units also reads as not
--                         visible, so the addon can't tell the two apart; it
--                         counts neither as in (the pessimistic reading).
--                         Zoning fires no event here. A member outside the
--                         instance reads as not visible on Forever: confirmed
--                         in game (owner, 2026-11-14, #257). A member inside
--                         but far away: still unconfirmed (#257).
--                         IsInInstance() answers secrets while
--                         state.inInstanceSecret is set; unit.secrets.range
--                         makes UnitInRange's answers secrets.
--   state.castLatency     seconds before the server answers a cast
--                         (SUCCEEDED or FAILED and its error text); 0 (default)
--                         answers inside the press. SENT is always at once.
--   /targetexact skips the "target" token: a player known only as your
--                         target can't be found by name after /cleartarget
--                         (the pessimistic choice; the real client may find them).
--   Text lines (spec/support/wow.lua's Layout): a line pinned on both its
--                         left and right spans between them; with word wrap
--                         off it stays one line and cuts what doesn't fit with
--                         "…". Pinned on one side, it grows to fit its text.
--                         Widths come from M.CHAR_WIDTH (a little wide on
--                         purpose); real fonts: confirmed in game at launch.
--                         A line of text is M.LINE_HEIGHT tall for its font
--                         (#270), as tall as the buff button allows for one;
--                         the game's line heights and how far its wrapped
--                         text reaches: to check in game, #277.
--   A protected frame's size (SetSize, SetWidth, SetHeight) is locked in
--                         combat, like showing it (the game's rule for
--                         secure frames).
--   Moving a protected frame (#653): SetPoint and ClearAllPoints are refused
--                         in combat too. A frame is protected when made from
--                         a secure template, or implicitly while a protected
--                         frame is its child or anchored to it, at any depth
--                         (warcraft.wiki.gg, Secure_Execution_and_Tainting and
--                         API_Region_IsProtected). Moving a child, text
--                         line or texture of a secure frame is refused too: no
--                         source says either way, so the harder side.
--   Other protected calls (#656): StartMoving, StartSizing,
--                         StopMovingOrSizing, SetScale, SetFrameStrata,
--                         SetFrameLevel, Raise, Lower, SetToplevel,
--                         EnableKeyboard, EnableMouse, EnableMouseWheel,
--                         RegisterForClicks, SetClampedToScreen,
--                         SetHitRectInsets and SetID are refused
--                         (IsProtectedFunction in Blizzard's API docs;
--                         docs/forever-facts.md). SetParent and SetAllPoints
--                         are flagged too, and refused as SetPoint is
--                         (SetParent onto a secure frame or its parts as
--                         well, though not onto one that only holds it).
--                         RegisterForDrag is documented without the flag and
--                         refused anyway, the harder side. SetMovable,
--                         SetUserPlaced and SetAlpha are allowed.
--                         Not modelled: combat doesn't end a drag by itself
--                         (unconfirmed whether the game's does).
--   Addon messages (#32): C_ChatInfo.RegisterAddonMessagePrefix and
--                         SendAddonMessage answer with the 10.2.7+ result codes
--                         (Enum.*Result). The game's throttle is a burst of 10
--                         per prefix, then one a second (M.ADDON_BURST,
--                         M.ADDON_REFILL); 255 bytes at most. Lockdown and
--                         state.addonBlocked (an instance under Midnight's
--                         rules) refuse with GeneralError: the real code is
--                         unconfirmed. Group and guild messages come back to
--                         their sender (alone: after M.ADDON_ECHO_DELAY, a
--                         guess at the round trip; #38). state.addonSenderForm: how
--                         CHAT_MSG_ADDON spells the sender ("hyphen", default,
--                         or "space"). An addon whisper reaches anyone by full
--                         name; whether it reaches a stranger was confirmed in
--                         game at launch.
--   Guild chat from outside a guild (#531): the game refuses a GUILD line
--                         from a player in no guild ("You are not in a guild."),
--                         so SendChatMessage marks the line refused (record.refused) when it
--                         is sent, and M.deliver carries it to no one, its
--                         sender included, even if the player joins a guild
--                         later. The error message isn't modelled; the line
--                         is still recorded in wow.sent.
--                         Only state.inGuild == true is a guild, as on the
--                         receiving side (#496): an unset or secret answer is
--                         refused too, the pessimistic reading (a hidden
--                         IsInGuild answer is still a guild in the game).
--   Buffs between clients (#37; deliverBuffs): a buff that lands on another
--                         client arrives there as a new aura (UNIT_AURA's
--                         addedAuras), replacing any of the same spell, even
--                         when it only refreshes one: the pessimistic choice,
--                         since each looks like a new favour. Its caster is
--                         named (sourceUnit) only when the receiver has a unit
--                         token for them. Whether Forever reports a refreshed
--                         buff as added: confirmed in game at launch.
--   Group versions (#41): GetItemCount / C_Item.GetItemCount answer
--                         state.items[id] (0 when unset); GetRaidRosterInfo(i)
--                         answers for the unit "raid"..i, its subgroup third
--                         (unit.subgroup, 1 unless set). A group cast covers
--                         the target's party (in a raid, the whole raid,
--                         every subgroup: a fact, the owner, 2026-12-20,
--                         #611) less anyone
--                         offline, dead, out of range or sight, uses one
--                         reagent, and fails with none: the reagents are
--                         Classic's, and as Forever's own data has them
--                         (docs/forever-facts.md). Whether the slot number is
--                         the raid unit's number, and the counts'
--                         readability, are unconfirmed (#202).
--                         state.reagentFree: the Legacy perk Reagent Economy
--                         (a fact, the owner, 2026-12-20, #611): group casts
--                         need no reagent and use none. C_Spell.IsSpellUsable
--                         and IsUsableSpell answer false, false for a group
--                         version with no reagent (as the wiki and Classic's
--                         addons have it, #613), and true with
--                         the perk; state.usableIgnoresReagents makes them
--                         say true with no reagent, the cast then failing
--                         with "Missing reagent" (the other reading, #613).
--                         state.auraDelay: the covered players' buffs show only
--                         that many seconds after the cast (0 by default);
--                         state.groupBuffSeconds: how long they last (an hour by default).
--   state.mapId           what C_Map.GetBestMapForUnit("player") answers: the
--                         uiMapID, or nil as on a loading screen (1429, Elwynn
--                         Forest, by default). Capitals use Classic Era's
--                         numbers (1453 Stormwind ... 1458 Undercity); Forever's
--                         were confirmed in game at launch; the Skyborne hub's and
--                         Dalaran's aren't checked yet (#207). setMap fires ZONE_CHANGED_NEW_AREA, as
--                         walking into a city does; specs also move without
--                         any zone event, as the addon mustn't rely on one.
--   IsIndoors (#510): state.indoors (false by default), true or false, as
--                         Forever's API documentation gives it (a bool, never
--                         nil: Blizzard_APIDocumentationGenerated's
--                         PlayerScriptDocumentation.lua at the simulator's
--                         pinned UI commit). Whether the game fires an event
--                         when it changes is unconfirmed (#511); this client fires
--                         none (pessimistic), so the addon reads it again at
--                         its next arming.
--   A secret value used as a table key reads as missing (byAuraId[secret]
--                         is nil); the real client may raise an error instead,
--                         which the addon's callers also survive.
--   Battlegrounds (#71; enterBattleground and the helpers after it):
--                         IsInInstance() says "pvp". Before the gates open you
--                         wear the Preparation aura (M.PREPARATION_ID, Classic's
--                         44521) and START_TIMER counts down with TIMER_TYPE_PVP
--                         (1); useStartTimerEnum() switches to the newer
--                         Enum.StartTimerType.PvPBeginTimer (0). Forever may
--                         give either signal, both or neither: confirmed in game at launch. The aura
--                         goes as the gates open. Pessimistically, a
--                         resurrection gives a Preparation aura again (older
--                         clients' spirit healer buff), so it mustn't read as
--                         the gates closing. GetBattlefieldWinner() is nil
--                         until the battleground ends (state.bgWinner). The
--                         battleground's group may arrive (GROUP_ROSTER_UPDATE)
--                         before PLAYER_ENTERING_WORLD, and the aura may
--                         already be on you then, with no UNIT_AURA for it
--                         (the defaults; the other orders are options).
--   Water (#136): IsSwimming() and IsSubmerged() answer state.swimming and
--                         state.submerged (true or false); the breath bar is
--                         mirror timer 2 (GetMirrorTimerInfo(2) names
--                         "BREATH"; 1 is fatigue, 3 feign death, the
--                         documented order, so not the first slot: the
--                         pessimistic choice, M.BREATH_TIMER_SLOT), with MIRROR_TIMER_START on a dive and
--                         MIRROR_TIMER_STOP once it has refilled
--                         (M.BREATH_REFILL_SECONDS after you surface). An unused
--                         timer is named "UNKNOWN". The game has no call for
--                         whether another player is swimming. No event fires
--                         for swimming on the surface or climbing out
--                         (pessimistic: the addon must look). state.waterSecret
--                         makes all three secrets; specs remove the functions
--                         for a client without them. GetInstanceInfo() gives
--                         the instance's name and its ID 8th; in the world, the
--                         continent and "none". Blackfathom Deeps is Classic's
--                         48; The Drowned City's ID is unknown (nil here, the
--                         pessimistic choice); the real one isn't checked yet (#207).
--   unit.nameLoading = true: the client hasn't loaded that unit's details
--                         yet (#99), so UnitName (and UnitFullName,
--                         GetUnitName) gives UNKNOWNOBJECT ("Unknown") as the
--                         first name. Pessimistically the surname still comes,
--                         so the pair looks like a real player's ("Unknown
--                         Vale"). Loading it (nameLoading = nil) fires no
--                         event: pessimistically, the real client's
--                         UNIT_NAME_UPDATE may not come, so the addon must
--                         find the name on its own next check. What Forever's
--                         UnitName returns for a member still loading is
--                         confirmed in game at launch.
--   Frame strata and levels (#427). A new frame takes its parent's strata
--                         and the parent's level + 1 (confirmed: the wiki's
--                         "UIParent's level is 1, children of UIParent are at
--                         level 2"; unconfirmed in game that the same holds
--                         for strata). M.hitTest gives a click to the shown,
--                         mouse-taking frame with the highest strata, then
--                         level (confirmed: a Blizzard developer's post, via
--                         Wowpedia). Frames tied on both have no defined
--                         winner, so hitTest returns none: pessimistic.
--                         SetFrameLevel moves only its own frame; whether
--                         the game moves the children with it is not
--                         documented, so the addon never relies on it.
--   Hide runs OnHide for the frame and every visible frame below it, as the
--                         game does when a shown frame is hidden (#274). The
--                         options dropdown closes its list that way. A frame
--                         already hidden runs nothing. Show runs no OnShow
--                         here. A button's text line (GetFontString, as the
--                         button templates have) mirrors its text, and
--                         LockHighlight records itself (highlightLocked);
--                         both are standard template behaviour. The
--                         dropdown's arrow, Interface\Buttons\Arrow-Down-Up,
--                         is a texture the client has had since Classic
--                         Era; its look is not checked here: #283
--                         asks for one look in game.
--   state.settingsSearch  the Settings panel's shared list (#48, #555): its
--                         vertical pages, Settings.RegisterVerticalLayoutSubcategory
--                         and CreateSettingsListSectionHeaderInitializer.
--                         Forever's client has them (Blizzard's own pages use
--                         them: the forever branch of Blizzard's UI source,
--                         1.60.1), so they're here by default, where an addon
--                         could be tempted to use them; false: a client
--                         without them.
--   Settings panel taint (#555): the panel's search box and its pages are
--                         Blizzard's secure code, run by M.searchSettings and
--                         M.showSettingsCategory. Blizzard's categories,
--                         layouts and list items (initializers) are made by
--                         Blizzard's code (a secure delegate, SettingsInbound
--                         in the UI source), so the addon receives clean ones.
--                         Any write the addon's code makes to one, a field or
--                         a call of a method that changes it (AddInitializer,
--                         AddSearchTags), taints it, as does a heading's data
--                         that CreateSettingsListSectionHeaderInitializer
--                         builds while the addon's code is running
--                         (M.settings.taint lists what). When the search or a
--                         page reads a tainted object, the rest of that run is
--                         tainted, and the protected call a Blizzard row makes
--                         (the Social page's Discord button calls
--                         C_Discord.IsUserOAuthed when it is drawn,
--                         Social.lua:295) raises ADDON_ACTION_FORBIDDEN for
--                         the addon instead (M.settings.forbidden). Pessimistic
--                         where the game is kinder: the game reads a layout's
--                         list through securecallfunction, which a tainted
--                         slot alone wouldn't spoil, but here any
--                         AddInitializer from the addon taints. Canvas pages
--                         (Settings.RegisterCanvasLayoutCategory, RegisterCanvasLayoutSubcategory)
--                         are Blizzard's objects holding our frame, read
--                         without taint, and Settings.OpenToCategory opens
--                         the panel through an event (SETTINGS_PANEL_OPEN),
--                         so neither taints it. The blame and the Discord
--                         call match the player's report on #555; that the
--                         fix ends them is confirmed in game (the owner,
--                         3 Dec 2026, on 1.7.2: #556).
------------------------------------------------------------------------

local function targetableName(u)
    if not u.surname then return u.name end
    return u.name .. (M.state.targetNameForm == "hyphen" and "-" or " ") .. u.surname
end

-- /target matches the start of a name, /targetexact the whole name (both
-- ignoring case), over every unit the client knows, players or not. The
-- first match in token order wins.
local function targetByName(text, exact)
    text = text:lower()
    local tokens = {}
    for token in pairs(M.state.units) do tokens[#tokens + 1] = token end
    table.sort(tokens)
    for _, token in ipairs(tokens) do
        local u = M.state.units[token]
        local name = targetableName(u):lower()
        if token ~= "target" and token ~= "player" and (exact and name == text or not exact and name:sub(1, #text) == text) then
            return u
        end
    end
end

-- Targeting as the game does it: the old target becomes the "last target"
-- (if there was one).
local function setTarget(u)
    if M.state.units.target then M.state.lastTarget = M.state.units.target end
    M.state.units.target = u
end

-- The highest known rank of a spell name, or nil: what the game's
-- /cast <name> casts. By rank (M.SPELL_RANK), never by ID, which isn't in
-- rank order (#434). Only when no known ID of the name has a rank (a spec
-- named them by hand) is the highest ID taken.
local function knownRank(name)
    local best, bestRank
    for id, n in pairs(M.SPELL_NAMES) do
        if n == name and M.state.knownSpells[id] then
            local ranked = M.SPELL_RANK[id]
            local rank = ranked and ranked.name == name and ranked.rank or nil
            if rank and (not bestRank or rank > bestRank) then
                best, bestRank = id, rank
            elseif not rank and not bestRank and (not best or id > best) then
                best = id
            end
        end
    end
    return best
end

-- Macro conditions on a unit: help (friendly; not for a released player
-- while unit.ghostNoHelp is set, since whether the game counts a ghost as one
-- isn't known, #640), nodead, dead.
local CONDITIONS = {
    help = function(t)
        return t ~= nil and not t.hostile and not t.cantAssist and not (t.ghost and t.ghostNoHelp)
    end,
    nodead = function(t) return t ~= nil and not t.dead end,
    -- Dead or released: UnitIsDeadOrGhost (#640, the wiki's Macro
    -- conditionals). A hunter feigning death reads as dead there.
    dead = function(t) return t ~= nil and (t.dead == true or t.feigning == true) end,
    -- Not in a fight (#599): about you, whatever the unit.
    nocombat = function() return not M.state.inCombat end,
}
local function conditionsHold(list, unit)
    for cond in list:gmatch("[^,%s]+") do
        local check = CONDITIONS[cond]
        if not check then error("the simulated client doesn't know the macro condition " .. cond) end
        if not check(unit) then return false end
    end
    return true
end

-- The group members a group version cast on target reaches (#41): the
-- target's party, in a raid the whole raid whatever the subgroup (#611, the
-- owner: WoW Forever's group buffs cover the raid), less anyone offline,
-- dead, out of range or out of sight; a Greater Blessing, the target's
-- class. Unit tokens.
local function groupCovered(target, byClass)
    local inRaid = M.state.groupType == "raid" or M.state.raidSized
    -- A unit's class: yours is the client's.
    local function classOf(u)
        if u == M.state.units.player then return M.state.class end
        return u.class
    end
    local out = {}
    for token, u in pairs(M.state.units) do
        if (token:find("^party%d") or token:find("^raid%d"))
            and not u.offline and not u.dead and not u.outOfRange and not u.hidden then
            local same = true
            if byClass then
                same = classOf(u) ~= nil and classOf(u) == classOf(target)
            end
            if same then out[#out + 1] = token end
        end
    end
    -- In a party you are one of its members, though not one of its slots.
    if not inRaid and M.state.groupType ~= nil
        and (not byClass or M.state.class == classOf(target)) then
        out[#out + 1] = "player"
    end
    table.sort(out)
    return out
end

M.OUT_OF_RANGE_ERROR = "Out of range."
M.LINE_OF_SIGHT_ERROR = "Target not in line of sight"

local castCount = 0
local imbue -- a shaman's imbue (#45), below
local create -- a warlock's Create Firestone or Spellstone (#619), below
local formStops -- whether your form stops an action (#45, #452), below
local shift -- a form's spell (#495), below
local function cast(args)
    -- Any cast stands you up: a meal ends with no Well Fed (#544, the owner).
    M.interruptMeal()
    local conds, name = args:match("^%[(.-)%]%s*(.+)$")
    local elsewhere = M.state.castLandsOn and M.state.units[M.state.castLandsOn]
    -- [@unit] aims the cast at that unit instead of your target, whom the
    -- other conditions then test (#198; see ASSUMPTIONS). Your target is untouched.
    local aimed
    if conds then
        local token
        conds = conds:gsub("@([%w]+)", function(t) token = t return "" end):gsub(",,", ","):gsub("^,", ""):gsub(",$", "")
        if token then
            aimed = M.state.units[token]
            if not aimed then return end -- no such unit: the game casts nothing
        end
    end
    if conds then
        if not conditionsHold(conds, aimed or M.state.units.target) then return end
        -- The conditions apply to the unit the cast goes to (#84).
        if elsewhere and not conditionsHold(conds, elsewhere) then return end
    else
        name = args
    end
    -- "!Spell" (#44): never switches off a toggle that's already on.
    local bang = name:sub(1, 1) == "!"
    if bang then name = name:sub(2) end
    -- "Spell(Rank 3)" (#459) casts exactly the known spell of that name
    -- whose rank text is that; anything else is unknown.
    local id
    local base, rankText = name:match("^(.-)%((.*)%)$")
    if base then
        name = base
        for spellId, n in pairs(M.SPELL_NAMES) do
            if n == base and M.state.knownSpells[spellId] and M.spellSubtext(spellId) == rankText then id = spellId end
        end
    else
        id = knownRank(name)
    end
    if not id then
        M.uiError("Unknown spell")
        return
    end
    -- A shaman's imbue (#45) goes on your main hand.
    if M.IMBUES[id] then return imbue(id) end
    -- A warlock's Create spell (#619) makes a stone.
    if M.CREATES[id] then return create(id, name) end
    -- A form's spell (#495) shifts you.
    if M.FORM_STANCE[id] then return shift(id, bang) end
    -- Every buff here is "not while shapeshifted" in Forever's data (#452):
    -- the game pulls a druid out of a form to cast it, or refuses; but not
    -- out of Moonkin Form, for a buff (#485, the owner).
    if formStops(true) then return end
    -- A helpful spell with no friendly target lands on yourself.
    local target = aimed or M.state.units.target
    if not (target and not target.hostile) then target = M.state.units.player end
    -- A self-buff (#44) always lands on you. A toggle of yours already on:
    -- with "!" nothing is cast; without, the cast switches it off.
    local own = M.SELF_SPELLS[id]
    local toggledOff = false
    if own then
        target = M.state.units.player
        if own.toggle then
            for _, a in ipairs(M.state.playerAuras) do
                if not isSecret(a) and M.SPELL_NAMES[a.spellId] == name and a.sourceUnit == "player" then
                    if bang then return end
                    toggledOff = true
                end
            end
        end
    end
    local redirected = elsewhere ~= nil and elsewhere.id ~= target.id -- another player, not another token
    if elsewhere then target = elsewhere end
    local failure = M.state.castFailures[target.id]
    -- The server's rank rule (#459): a rank above what the target's level
    -- allows is refused. Their real level counts, readable or not; a player
    -- with none set is level 1 unless state.defaultLevel says otherwise
    -- (pessimistic). Not for a group version (unknown: #463)
    -- or a cast on yourself.
    local need = M.SPELL_LEVEL[id]
    if not failure and need and not M.GROUP_CASTS[id] and target ~= M.state.units.player
        and (target.level or M.state.defaultLevel or 1) + M.LEVEL_MARGIN < need then
        failure = M.LOW_LEVEL_ERROR
    end
    -- A spell the game says can't be cast now fails (#44).
    local unusable = M.state.unusable[name]
    if not failure and unusable == "power" then
        failure = "Not enough " .. (({ RAGE = "rage", ENERGY = "energy", FOCUS = "focus" })[M.state.powerType] or "mana")
    elseif not failure and unusable then
        failure = "You can't do that right now."
    end
    -- The game refuses a cast on someone out of range or out of sight (#260).
    -- Hidden wins: a member you can't see is out of sight whatever their range.
    if not failure and target ~= M.state.units.player then
        if target.hidden then failure = M.LINE_OF_SIGHT_ERROR
        elseif target.outOfRange or target.outOfSpellRange then failure = M.OUT_OF_RANGE_ERROR end
    end
    -- A resurrection (#599; see ASSUMPTIONS): only on someone dead (a
    -- ghost too), and only with its cost in mana. Then a cast time, during
    -- which you're casting and it is on its way to them.
    local rez = M.RESURRECT[id]
    -- A cast under way (a resurrection's cast time) refuses any other
    -- (#599; Classic's text, see ASSUMPTIONS).
    if not failure and M.state.casting then failure = M.IN_PROGRESS_ERROR end
    if rez and not failure and not target.dead then failure = M.NOT_DEAD_ERROR end
    if rez and not failure and (M.state.mana or 0) < rezCost(rez) then failure = M.NO_MANA_ERROR end
    -- A group version (#41) uses a reagent and covers the target's party.
    local reagent = M.GROUP_CASTS[id]
    local needsReagent = reagent and not M.state.reagentFree -- Reagent Economy (#611)
    if needsReagent and (M.state.items[reagent] or 0) < 1 then failure = failure or "Missing reagent" end
    local covered = reagent and groupCovered(target, M.CLASS_CASTS[id]) or nil
    local coveredUnits = {}
    for i, token in ipairs(covered or {}) do coveredUnits[i] = M.state.units[token] end
    castCount = castCount + 1
    local guid = "Cast-" .. castCount
    local form = M.state.sentTargetForm
    local sentTo = ""
    if form == "first" then
        sentTo = target.name
    elseif form == "full" then
        sentTo = target.surname and (target.name .. " " .. target.surname) or target.name
    end
    M.fire("UNIT_SPELLCAST_SENT", "player", sentTo, guid, id)
    local record = { spell = name, id = id, target = target.id, failed = failure,
        targetDead = target.dead or nil, targetHostile = target.hostile or nil, bang = bang or nil,
        toggledOff = toggledOff or nil, inCombat = M.state.inCombat or nil,
        resurrect = rez and true or nil, battle = rez and rez.battle or nil, targetGhost = target.ghost or nil,
        targetFeigning = target.feigning or nil, targetIncoming = target.incomingRez or nil,
        mana = rez and M.state.mana or nil, cost = rez and rezCost(rez) or nil,
        targetOutOfRange = (target.outOfRange or target.outOfSpellRange or target.hidden) or nil }
    if covered then
        -- Who it reaches, and what each wore before: for the specs' invariants.
        record.covered, record.before = {}, {}
        for _, token in ipairs(covered) do
            local u = M.state.units[token]
            record.covered[#record.covered + 1] = u.id
            record.beforeSources = record.beforeSources or {}
            if u == M.state.units.player then
                -- Your own raid slot: your buffs are the game's playerAuras.
                record.before[u.id], record.beforeSources[u.id] = {}, {}
                for _, aura in ipairs(M.state.playerAuras) do
                    record.before[u.id][#record.before[u.id] + 1] = aura.spellId
                    record.beforeSources[u.id][#record.before[u.id]] = aura.sourceUnit
                end
            else
                record.before[u.id] = { unpack(u.auras or {}) }
                record.beforeSources[u.id] = { unpack(u.auraSources or {}) }
            end
        end
    end
    M.casts[#M.casts + 1] = record
    M.lastCastGuid = guid -- the newest cast's GUID, for specs that answer it by hand
    -- Helping a player flagged for PvP flags you too (as things stand when
    -- the cast goes out). A group version helps everyone it covers.
    local flags = not failure and target.pvp and target ~= M.state.units.player and not M.state.pvp
    local flagging = {}
    for _, token in ipairs(covered or {}) do
        local u = M.state.units[token]
        if not failure and u.pvp and not M.state.pvp and u ~= M.state.units.player then
            flags = true
            flagging[#flagging + 1] = u.id
        end
    end
    -- The server's answer: at once, or after state.castLatency seconds.
    local function answer()
        -- A reagent used up while the server thought about it fails the cast.
        local failed = failure
        if needsReagent and (M.state.items[reagent] or 0) < 1 then failed = failed or "Missing reagent" end
        if failed then
            if M.state.errorBeforeFailed then M.uiError(failed) end
            M.fire("UNIT_SPELLCAST_FAILED", "player", guid, id)
            if not M.state.errorBeforeFailed then M.uiError(failed) end
            return
        end
        if flags then
            M.state.pvp = true
            local list = redirected and M.flaggedElsewhere or M.flaggedBy
            list[#list + 1] = target.id
            for _, who in ipairs(flagging) do
                if who ~= target.id then list[#list + 1] = who end
            end
        end
        if covered then
            if needsReagent then M.state.items[reagent] = M.state.items[reagent] - 1 end
            -- Everyone it reached (and who is still here when a slow server
            -- answers) now wears it, from you.
            local function wear()
                for i, token in ipairs(covered) do
                    if M.state.units[token] == coveredUnits[i] then
                        if coveredUnits[i] == M.state.units.player then
                            local seconds = M.state.groupBuffSeconds or 3600
                            M.state.playerAuras[#M.state.playerAuras + 1] = { isHelpful = true, spellId = id,
                                sourceUnit = "player", duration = seconds, expirationTime = M.now + seconds,
                                auraInstanceID = 700000 + #M.state.playerAuras }
                        else
                            M.wearBuff(token, id, { source = "player", duration = M.state.groupBuffSeconds })
                        end
                    end
                end
            end
            -- state.auraDelay: their buffs show only this many seconds later.
            if (M.state.auraDelay or 0) > 0 then M.gameAfter(M.state.auraDelay, wear) else wear() end
        end
        M.landed[#M.landed + 1] = { spell = name, id = id, target = target.id, at = M.now }
        M.fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, id)
        if own then
            -- Your own: the same spell, and the rest of its family, give way
            -- (#44); a toggle cast again without "!" is simply off. After the
            -- server's answer, and later still with state.auraDelay.
            local function wearSelf()
                for i = #M.state.playerAuras, 1, -1 do
                    local a = M.state.playerAuras[i]
                    local other = not isSecret(a) and M.SELF_SPELLS[a.spellId]
                    if other and (M.SPELL_NAMES[a.spellId] == name
                        or (own.family and other.family == own.family and a.sourceUnit == "player")) then
                        table.remove(M.state.playerAuras, i)
                    end
                end
                if not toggledOff then
                    local seconds = own.duration
                    M.gainBuff({ spellId = id, sourceUnit = "player", duration = seconds,
                        expirationTime = seconds > 0 and M.now + seconds or 0 })
                end
            end
            if (M.state.auraDelay or 0) > 0 then M.gameAfter(M.state.auraDelay, wearSelf) else wearSelf() end
        end
    end
    local latency = M.state.castLatency or 0
    if rez and not failure then
        -- Cast for RESURRECT_CAST_SECONDS: on its way to them meanwhile.
        -- Then the mana is spent, and the request waits for them to accept
        -- (M.acceptResurrect) or decline (M.declineResurrect).
        local token = M.tokenFor(target)
        M.state.casting = { name = name, id = id, guid = guid }
        target.incomingRez = true
        if token then M.fire("INCOMING_RESURRECT_CHANGED", token) end
        M.gameAfter(M.RESURRECT_CAST_SECONDS + latency, function()
            if not (M.state.casting and M.state.casting.guid == guid) then return end
            M.state.casting = nil
            M.state.mana = (M.state.mana or 0) - rezCost(rez)
            -- Cast: no longer on its way (#600), and said so before the
            -- cast is answered: the pessimistic order.
            if not M.state.rezStaysIncoming then
                target.incomingRez = nil
                if token then M.fire("INCOMING_RESURRECT_CHANGED", token) end
            end
            answer()
        end)
        return
    end
    if latency > 0 then
        M.gameAfter(latency, answer)
    else
        answer()
    end
end

function M.uiError(message)
    M.fire("UI_ERROR_MESSAGE", 0, message)
end

------------------------------------------------------------------------
-- Weapon buffs (#45; see ASSUMPTIONS)
------------------------------------------------------------------------

M.WEAPON_SLOTS = { [16] = 1, [17] = 5 } -- each slot's place in GetWeaponEnchantInfo's answer
M.SHAPESHIFT_ERROR = "You can't do that while shapeshifted."
M.weaponUses = {}      -- each time a weapon's own Use fired: { slot, item } (never by the addon)
M.formsCancelled = 0   -- each time the game cancelled your form for an action (never by the addon)
M.applied = {}         -- each weapon buff that went on: { slot, item or spell, at }
M.weaponCasts = {}     -- each weapon buff sent: { slot, spell, at }

-- The enchant on a slot's layer now (layer "stone", in state.weaponEnchants,
-- or "imbue", in state.weaponImbues, #619), or nil (one past its time is
-- gone). With no layer: the imbue if there is one, else the stone or oil,
-- as the old GetWeaponEnchantInfo() reads it.
local function layerOn(slot, layer)
    local held = layer == "imbue" and M.state.weaponImbues or M.state.weaponEnchants
    local e = held[slot]
    if e and e.expires <= M.now then
        held[slot] = nil
        e = nil
    end
    return e
end
local function enchantOn(slot, layer)
    if layer then return layerOn(slot, layer) end
    return layerOn(slot, "imbue") or layerOn(slot, "stone")
end
function M.enchantOn(slot, layer) return enchantOn(slot, layer) end

-- Put an enchant on a slot (a spec's shortcut, or a weapon buff landing),
-- in its layer (#619): an imbue's own, else the stone or oil's. The other
-- layer's goes if the two don't share a hand: one is an enchant the client
-- here doesn't know, or state.unnamedReplace is set and Blizzard doesn't
-- name the pair (M.NAMED_PAIRS; see ASSUMPTIONS).
function M.enchant(slot, id, seconds, charges)
    local mine = M.ENCHANT_FAMILY[id] or {}
    local layer, other = mine.imbue and "imbue" or "stone", mine.imbue and "stone" or "imbue"
    local there = layerOn(slot, other)
    if there then
        local theirs = M.ENCHANT_FAMILY[there.id] or {}
        local imbued, stoned = mine, theirs
        if theirs.imbue then imbued, stoned = theirs, mine end
        local named = (M.NAMED_PAIRS[imbued.family] or {})[stoned.family or ""]
        if not (imbued.family and stoned.family) or (M.state.unnamedReplace and not named) then
            (other == "imbue" and M.state.weaponImbues or M.state.weaponEnchants)[slot] = nil
        end
    end
    local held = layer == "imbue" and M.state.weaponImbues or M.state.weaponEnchants
    held[slot] = { id = id, expires = M.now + (seconds or 1800), charges = charges or 0 }
    M.fire("WEAPON_ENCHANT_CHANGED")
end

-- You cancel a hand's layer, or it ends by itself: gone, and the game says so.
function M.unenchant(slot, layer)
    (layer == "imbue" and M.state.weaponImbues or M.state.weaponEnchants)[slot] = nil
    M.fire("WEAPON_ENCHANT_CHANGED")
end

-- Put another weapon in a hand (an item ID; the same one is another of its
-- kind), or none, with what's on it: { stone = enchant ID, imbue = enchant ID },
-- and copy = n for that very one (its state.weaponCopy), put back on.
function M.equip(slot, item, on)
    on = on or {}
    M.state.equipped[slot] = item
    M.state.weaponCopy[slot] = on.copy or (M.state.weaponCopy[slot] or 0) + 1
    M.state.weaponEnchants[slot] = on.stone and { id = on.stone, expires = M.now + 1800, charges = 0 } or nil
    M.state.weaponImbues[slot] = on.imbue and { id = on.imbue, expires = M.now + 1800, charges = 0 } or nil
    M.fire("PLAYER_EQUIPMENT_CHANGED", slot, item == nil)
    M.fire("WEAPON_SLOT_CHANGED")
    if not M.state.swapFiresSlotOnly then M.fire("WEAPON_ENCHANT_CHANGED") end
end

-- Whether the game would stop an action for your form: a druid's forms and a
-- shaman's Ghost Wolf. With autoUnshift on, the game cancels the form and
-- carries on (counted in M.formsCancelled); off, it refuses. true: refused.
-- buff: the action is a cast of a buff spell, which a druid casts in Moonkin
-- Form without leaving it (#485, the owner); an item's use (a weapon buff)
-- still stops there (unknown: the pessimistic side).
formStops = function(buff)
    local class = M.state.class
    local shifted = ((M.state.form or 0) ~= 0 and (class == "DRUID" or class == "SHAMAN"))
        or (class == "SHAMAN" and M.state.ghostWolf == true)
    if not shifted then return false end
    if buff and class == "DRUID" and M.state.formSpell == M.MOONKIN_FORM then return false end
    if M.state.cvars.autoUnshift ~= "0" then
        M.formsCancelled = M.formsCancelled + 1
        if class == "SHAMAN" then M.setGhostWolf(false) else M.setForm(0) end
        return false
    end
    M.uiError(M.SHAPESHIFT_ERROR)
    return true
end
M.formStops = formStops

-- Shift into a form (0: back to caster form), as the game does: the form
-- changes, then UPDATE_SHAPESHIFT_FORM fires (#452). spellId: the form's
-- spell (M.MOONKIN_FORM, M.CAT_FORM...), which GetShapeshiftFormInfo and
-- GetShapeshiftFormID read (#485); none for a form a spec doesn't name.
function M.setForm(form, spellId)
    -- A form changing ends a meal (#544; the pessimistic side).
    if form ~= M.state.form then M.interruptMeal() end
    M.state.form = form
    M.state.formSpell = form ~= 0 and spellId or nil
    M.fire("UPDATE_SHAPESHIFT_FORM")
end

-- A druid's forms by spell (Classic Era's IDs, #485), and the number
-- GetShapeshiftFormID gives in each (Blizzard's Classic constants have
-- CAT_FORM 1, BEAR_FORM 5 and MOONKIN_FORM 31; the rest are cmangos-classic's
-- 1.12.1 ShapeshiftForm). Forever's are unconfirmed (#488).
M.MOONKIN_FORM, M.CAT_FORM, M.BEAR_FORM, M.TRAVEL_FORM, M.AQUATIC_FORM = 24858, 768, 5487, 783, 1066
M.FORM_IDS = { [24858] = 31, [768] = 1, [5487] = 5, [9634] = 8, [783] = 3, [1066] = 4 }

-- Ghost Wolf's aura (#466): Classic Era's spell ID, unconfirmed on Forever (#467).
M.GHOST_WOLF = 2645
M.DIRE_BEAR_FORM = 9634

-- Each form spell's place on a druid's stance bar (#495), which is what
-- GetShapeshiftForm gives in it: in the order a druid learns them (Bear,
-- whose place Dire Bear takes, Aquatic, Cat, Travel, Moonkin). The game's
-- order is the stance bar's; a spec that cares sets its own with setForm.
M.FORM_STANCE = { [5487] = 1, [9634] = 1, [1066] = 2, [768] = 3, [783] = 4, [24858] = 5, [2645] = 1 }

-- A form's spell cast (#495), as Classic's: "/cast !Form" while you're in
-- that form does nothing; without "!" it takes you out (forms toggle).
-- state.formRefusals[spell ID] = text: the game refuses it at once with that
-- error (Travel Form indoors, Aquatic Form on land), nothing sent. Otherwise
-- it is sent (UNIT_SPELLCAST_SENT names no target, or state.formSentTarget,
-- as what the game names for a spell on yourself is unconfirmed), and answered
-- at once, or after state.formCastSeconds (a form's own cast time: Ghost
-- Wolf's, #495, unconfirmed on Forever) or else state.castLatency: you shift
-- (UPDATE_SHAPESHIFT_FORM), then UNIT_SPELLCAST_SUCCEEDED; with
-- state.formAfterSucceeded the other way round, as which comes first on
-- Forever is unconfirmed. From one form straight into another is not
-- modelled beyond the shift itself.
shift = function(id, bang)
    local name = M.SPELL_NAMES[id]
    local ghost = id == M.GHOST_WOLF
    local inIt
    if ghost then inIt = M.state.ghostWolf == true else inIt = (M.state.form or 0) ~= 0 and M.state.formSpell == id end
    if inIt then
        if not bang then
            if ghost then M.setGhostWolf(false) else M.setForm(0) end
        end
        return
    end
    local refusal = M.state.formRefusals and M.state.formRefusals[id]
    if refusal then
        M.uiError(refusal)
        return
    end
    castCount = castCount + 1
    local guid = "Cast-" .. castCount
    M.fire("UNIT_SPELLCAST_SENT", "player", M.state.formSentTarget or "", guid, id)
    M.casts[#M.casts + 1] = { spell = name, id = id, target = M.state.units.player.id, form = true,
        bang = bang or nil, inCombat = M.state.inCombat or nil }
    M.lastCastGuid = guid
    local function into()
        if ghost then M.setGhostWolf(true) else M.setForm(M.FORM_STANCE[id], id) end
    end
    local function answer()
        if not M.state.formAfterSucceeded then into() end
        M.landed[#M.landed + 1] = { spell = name, id = id, target = M.state.units.player.id, at = M.now }
        M.fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, id)
        if M.state.formAfterSucceeded then into() end
    end
    local latency = M.state.formCastSeconds or M.state.castLatency or 0
    if latency > 0 then M.gameAfter(latency, answer) else answer() end
end

-- A shaman into Ghost Wolf (on) or out of it, as the game does (#466): your
-- form and Ghost Wolf's aura change, then UNIT_AURA and
-- UPDATE_SHAPESHIFT_FORM fire. How Forever reports it is unconfirmed (#467),
-- so a spec can choose: state.ghostWolfForm is what GetShapeshiftForm gives
-- in it (1 unless set; 0: the game doesn't count it as a form), and
-- state.ghostWolfAura false lists no aura of ID 2645 (Forever's ID differs).
-- The game stops a cast in Ghost Wolf either way (formStops).
function M.setGhostWolf(on)
    if (on and true or false) ~= M.state.ghostWolf then M.interruptMeal() end -- as a form (#544)
    M.state.ghostWolf = on and true or false
    M.state.form = on and (M.state.ghostWolfForm or 1) or 0
    for i = #M.state.playerAuras, 1, -1 do
        if M.state.playerAuras[i].spellId == M.GHOST_WOLF then table.remove(M.state.playerAuras, i) end
    end
    if on and M.state.ghostWolfAura ~= false then
        -- A form's aura never runs out: no times.
        M.state.playerAuras[#M.state.playerAuras + 1] = { isHelpful = true, isFromPlayerOrPlayerPet = true,
            spellId = M.GHOST_WOLF, name = "Ghost Wolf", sourceUnit = "player", duration = 0, expirationTime = 0,
            auraInstanceID = 690000 + #M.state.playerAuras }
    end
    M.fire("UNIT_AURA", "player", { isFullUpdate = true })
    M.fire("UPDATE_SHAPESHIFT_FORM")
end

-- A weapon buff's cast: sent at once, answered at once or after
-- state.castLatency; state.weaponRefusal (text) makes the server refuse it.
local weaponCastCount = 0
local function weaponCast(slot, spellId, onLanded)
    weaponCastCount = weaponCastCount + 1
    local guid = "Weapon-" .. weaponCastCount
    M.weaponCasts[#M.weaponCasts + 1] = { slot = slot, spell = spellId, at = M.now }
    -- What the game names as its target is unconfirmed (#409): the weapon's
    -- name here, never a player's (the pessimistic reading).
    M.fire("UNIT_SPELLCAST_SENT", "player", "Worn Shortsword", guid, spellId)
    local refusal = M.state.weaponRefusal
    local function answer()
        if refusal then
            M.fire("UNIT_SPELLCAST_FAILED", "player", guid, spellId)
            M.uiError(refusal)
            return
        end
        onLanded()
        M.fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, spellId)
    end
    if (M.state.castLatency or 0) > 0 then M.gameAfter(M.state.castLatency, answer) else answer() end
end

-- Food buffs (#544; see ASSUMPTIONS). M.meals: each meal started { item, at };
-- M.fed: each Well Fed that went on { spell, at }; M.foodSends: each food
-- cast sent { item, at } (only a macro, so only a press, sends one).
M.meals, M.fed, M.foodSends = {}, {}, {}
M.itemUses = {} -- each "/use item:N" run: { item, by = what pressed the button, at }

-- The Well Fed you wear now, or nil (one past its time is gone, when the spec
-- expires your auras).
function M.wellFedAura()
    for _, a in ipairs(M.state.playerAuras) do
        -- state.unlistedWellFed: a Well Fed the game has that the addon's
        -- list doesn't (a new one, say), as the game counts it.
        if not isSecret(a) and (M.WELL_FED[a.spellId] or (a.spellId ~= nil and a.spellId == M.state.unlistedWellFed)) then
            local over = M.state.expirePlayerAuras and type(a.expirationTime) == "number" and a.expirationTime > 0
                and M.now >= a.expirationTime
            if not over then return a end
        end
    end
end

-- The meal ends with no Well Fed: you moved, stood up, died.
function M.interruptMeal()
    if not M.state.eating then return end
    M.state.eating = nil
    M.loseBuff(M.EATING_AURA)
end

local foodCastCount = 0
local function eat(item)
    if (M.state.items[item] or 0) < 1 or M.state.useDoesNothing then return end
    if formStops() then return end
    if M.state.inCombat then
        M.uiError(M.COMBAT_ERROR)
        return
    end
    if M.state.unusableItems[item] then
        M.uiError("You can't use that item yet.")
        return
    end
    local food = M.FOOD_ITEMS[item]
    local spell = food and food.spell or M.EATING_AURA
    foodCastCount = foodCastCount + 1
    local guid = "Food-" .. foodCastCount
    -- What the game names as its target is unconfirmed (#545): the food's
    -- name here, never a player's (the pessimistic reading, as a weapon buff's).
    M.fire("UNIT_SPELLCAST_SENT", "player", M.state.foodSentTarget or (food and food.name) or "Tough Jerky", guid,
        spell)
    M.foodSends[#M.foodSends + 1] = { item = item, at = M.now }
    local refusal = M.state.foodRefusal
    if not refusal and M.state.alreadyFedRefuses and food and M.wellFedAura() then refusal = M.ALREADY_FED_ERROR end
    local function answer()
        if refusal then
            M.fire("UNIT_SPELLCAST_FAILED", "player", guid, spell)
            M.uiError(refusal)
            return
        end
        M.state.items[item] = math.max(0, (M.state.items[item] or 0) - 1)
        M.interruptMeal()
        local meal = { item = item, at = M.now }
        M.state.eating = meal
        M.meals[#M.meals + 1] = meal
        M.gainBuff({ spellId = M.EATING_AURA, name = "Food", duration = M.EATING_SECONDS,
            expirationTime = M.now + M.EATING_SECONDS })
        M.fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, spell)
        if not food then return end
        M.gameAfter(M.EATING_TICK, function()
            if M.state.eating ~= meal then return end
            for id in pairs(M.WELL_FED) do M.loseBuff(id) end
            M.gainBuff({ spellId = food.wellFed, name = "Well Fed", duration = M.WELL_FED_SECONDS,
                expirationTime = M.now + M.WELL_FED_SECONDS })
            M.fed[#M.fed + 1] = { spell = food.wellFed, at = M.now }
        end)
        M.gameAfter(M.EATING_SECONDS, function()
            if M.state.eating == meal then M.interruptMeal() end
        end)
    end
    if (M.state.castLatency or 0) > 0 then M.gameAfter(M.state.castLatency, answer) else answer() end
end

-- "/use item:N": eats a food (above), or takes the item up to be put on a
-- weapon (the cursor waits for one). "/use 16" or "/use 17": puts the waiting item on that slot's
-- weapon, or, with none waiting, fires the weapon's own Use, if it has one.
local function use(rest)
    local item = tonumber(rest:match("^item:(%d+)$") or "")
    -- Every "/use item:N" a macro ran, and what pressed it (#544).
    if item then M.itemUses[#M.itemUses + 1] = { item = item, by = M.pressing, at = M.now } end
    if item and (M.FOOD_ITEMS[item] or item == M.PLAIN_FOOD) then
        M.state.itemTargeting = nil
        return eat(item)
    end
    if item then
        M.state.itemTargeting = nil
        -- Using another item stands you up too (#544).
        M.interruptMeal()
        if (M.state.items[item] or 0) < 1 or M.state.useDoesNothing then return end
        if formStops() then return end
        if M.state.unusableItems[item] then
            M.uiError("You can't use that item yet.")
            return
        end
        M.state.itemTargeting = item
        return
    end
    local slot = tonumber(rest:match("^(%d+)$") or "")
    assert(slot == 16 or slot == 17, "the simulated client doesn't know /use " .. rest)
    local waiting = M.state.itemTargeting
    M.state.itemTargeting = nil
    local worn = M.state.equipped[slot]
    local info = worn and M.GEAR_INFO[worn]
    if not waiting then
        if info and info.use then M.weaponUses[#M.weaponUses + 1] = { slot = slot, item = worn } end
        return
    end
    if type(waiting) == "table" then
        -- An imbue waiting for its weapon.
        if not (info and info.class == 2) then
            M.uiError("Item can't be enchanted.")
            return
        end
        weaponCast(slot, waiting.imbue, function()
            M.enchant(slot, M.IMBUES[waiting.imbue], M.WEAPON_BUFF_SECONDS)
            M.applied[#M.applied + 1] = { slot = slot, spell = waiting.imbue, at = M.now }
        end)
        return
    end
    local buff = M.WEAPON_ITEMS[waiting]
    if not (info and info.class == 2) or not buff then
        M.uiError("Item can't be enchanted.")
        return
    end
    -- A stone on a weapon it doesn't suit: the game refuses at once.
    if buff.fits and info.edge ~= buff.fits then
        M.uiError(M.WRONG_WEAPON_ERROR)
        return
    end
    weaponCast(slot, buff.spell, function()
        M.state.items[waiting] = math.max(0, (M.state.items[waiting] or 0) - 1)
        M.enchant(slot, buff.enchant, M.WEAPON_BUFF_SECONDS)
        M.applied[#M.applied + 1] = { slot = slot, item = waiting, at = M.now }
    end)
end

-- A shaman's imbue, cast (on yourself): onto the main hand by itself, or,
-- with state.imbuePicks, it waits for a weapon to be picked as an item does
-- ("/use 16" or "/use 17" then puts it on). Which Forever does is #409.
imbue = function(id)
    if formStops() then return true end
    if M.state.imbuePicks then
        M.state.itemTargeting = { imbue = id }
        return true
    end
    local worn = M.state.equipped[16]
    if not (worn and M.GEAR_INFO[worn] and M.GEAR_INFO[worn].class == 2) then
        M.uiError("You must have a weapon equipped.")
        return true
    end
    weaponCast(16, id, function()
        M.enchant(16, M.IMBUES[id], M.WEAPON_BUFF_SECONDS)
        M.applied[#M.applied + 1] = { slot = 16, spell = id, at = M.now }
    end)
    return true
end

-- A warlock's Create Firestone or Spellstone (#619): one stone in your
-- bags, unless the game says the spell can't be cast now (no Soul Shard).
M.created = {} -- each stone made: { spell, item, at }
create = function(id, name)
    if M.state.unusable[name] then
        M.uiError("You can't do that right now.")
        return true
    end
    weaponCast(nil, id, function()
        local item = M.CREATES[id]
        M.state.items[item] = (M.state.items[item] or 0) + 1
        M.created[#M.created + 1] = { spell = id, item = item, at = M.now }
    end)
    return true
end

function M.installWeaponApi()
    local function read(field, value)
        if M.state.weaponSecrets[field] then return M.secret(value) end
        return value
    end
    -- Each enchant on a hand (#619): Enum.WeaponSlot 0 the main hand, 1 the
    -- off hand, 2 ranged. state.weaponSecrets.enchantList: the list is a
    -- secret; .enchants: every value in it is.
    _G.C_Item.GetWeaponEnchantInfo = function(weaponSlot)
        if M.state.weaponSecrets.error then error("weapon enchants unavailable") end
        local slot = ({ [0] = 16, [1] = 17, [2] = 18 })[weaponSlot]
        assert(slot, "the simulated client doesn't know weapon slot " .. tostring(weaponSlot))
        local list = {}
        for _, layer in ipairs({ { "imbue", 3 }, { "stone", 2 } }) do
            local e = enchantOn(slot, layer[1])
            if e then
                list[#list + 1] = { hasEnchant = read("enchants", true), enchantType = read("enchants", layer[2]),
                    timeLeft = read("enchants", math.floor((e.expires - M.now) * 1000)),
                    charges = read("enchants", e.charges), enchantID = read("enchants", e.id),
                    enchantIconID = read("enchants", 134400) }
            end
        end
        if M.state.weaponSecrets.enchantList then return M.secret(list) end
        return list
    end
    -- One item told apart from another of its kind (#620), by where it's worn.
    _G.ItemLocation = { CreateFromEquipmentSlot = function(_, slot) return { equipmentSlotIndex = slot } end }
    _G.C_Item.GetItemGUID = function(location)
        local slot = type(location) == "table" and location.equipmentSlotIndex
        assert(type(slot) == "number", "GetItemGUID needs an item location")
        if M.state.weaponSecrets.guidError or not M.state.equipped[slot] then error("no item there") end
        return read("guid", "Item-1-0-" .. M.state.equipped[slot] .. "-" .. (M.state.weaponCopy[slot] or 0))
    end
    -- has, ms left, charges, enchant ID for the main hand, off hand and
    -- ranged slot: one per hand, the imbue first (Forever's shim, #619).
    _G.GetWeaponEnchantInfo = function()
        if M.state.weaponSecrets.error then error("weapon enchants unavailable") end
        local out = {}
        for i, slot in ipairs({ 16, 17, 18 }) do
            local at = (i - 1) * 4 -- each slot's four values in turn, with nils where bare
            local e = enchantOn(slot)
            if e then
                local left = math.floor((e.expires - M.now) * 1000)
                out[at + 1], out[at + 2], out[at + 3], out[at + 4] =
                    read("enchants", true), read("enchants", left), read("enchants", e.charges), read("enchants", e.id)
            else
                out[at + 1] = read("enchants", false)
            end
        end
        return unpack(out, 1, 12)
    end
    _G.GetInventoryItemID = function(unit, slot)
        if unit ~= "player" then return nil end
        return read("equipped", M.state.equipped[slot])
    end
    -- itemID, type, subtype, equip location, icon, class ID, subclass ID.
    local function infoInstant(item)
        local gear = M.GEAR_INFO[item]
        local class = gear and gear.class or (M.WEAPON_ITEMS[item] and 0) or nil
        if class == nil then return nil end
        return item, "Item", "Item", "", 134400, read("itemInfo", class), 0
    end
    _G.GetItemInfoInstant = infoInstant
    _G.C_Item.GetItemInfoInstant = infoInstant
    -- The name and ID of the spell an item casts when used.
    local function itemSpell(item)
        local gear = M.GEAR_INFO[item]
        if gear then
            if M.state.weaponSecrets.itemSpell then return M.secret(gear.use), M.secret(99999) end
            if not gear.use then return nil end
            return gear.use, 99999
        end
        local buff = M.WEAPON_ITEMS[item]
        if buff then return read("itemSpell", buff.spellName), buff.spell end
        -- A food's (#544): its spell, by Forever's names.
        local food = M.FOOD_ITEMS[item]
        if food then
            if M.state.foodSecrets and M.state.foodSecrets.itemSpell then return M.secret("Food"), M.secret(food.spell) end
            return food.spellName, food.spell
        end
        return nil
    end
    _G.GetItemSpell = itemSpell
    _G.C_Item.GetItemSpell = itemSpell
    -- Whether you could use an item, whatever you carry: the count is never
    -- a second guard here (the pessimistic reading, #420's testing review).
    local function usableItem(item)
        return read("usable", not M.state.unusableItems[item]), false
    end
    _G.IsUsableItem = usableItem
    _G.C_Item.IsUsableItem = usableItem
    _G.C_Item.GetItemIconByID = function() return 134400 end
    _G.GetItemIcon = function() return 134400 end
end

-- Run a macro's lines as the game would, inside one key press. (255 is the
-- addon's own limit for its macros, checked here too.)
function M.runMacro(text)
    assert(#text <= 255, "macro longer than 255 characters: " .. #text)
    for line in text:gmatch("[^\n]+") do
        local cmd, rest = line:match("^(/%S+)%s*(.-)%s*$")
        if cmd == "/target" or cmd == "/tar" or cmd == "/targetexact" then
            local u = targetByName(rest, cmd == "/targetexact")
            if u then setTarget(u) end
        elseif cmd == "/targetlasttarget" then
            local last = M.state.lastTarget
            if last then setTarget(last) end
        elseif cmd == "/cleartarget" then
            if M.state.units.target then M.state.lastTarget = M.state.units.target end
            M.state.units.target = nil
        elseif cmd == "/cast" or cmd == "/use" then
            -- On a flight path the game casts nothing (#589).
            if not M.ridingAction(line) then
                if cmd == "/cast" then cast(rest) else use(rest) end
            end
        elseif cmd == "/s" or cmd == "/say" then
            _G.SendChatMessage(rest, "SAY")
        else
            error("the simulated client doesn't know " .. tostring(cmd))
        end
    end
end

-- Mounts (#589; see ASSUMPTIONS). The spells that summon a mount, and the
-- mount ID C_MountJournal.GetMountFromSpell gives for each.
M.BROWN_HORSE = 458
M.MOUNTS = { [M.BROWN_HORSE] = 6 }

-- Onto a mount (spellId, Brown Horse unless given), as the game does: you're
-- mounted, the mount's buff goes on, UNIT_AURA fires.
function M.mount(spellId)
    spellId = spellId or M.BROWN_HORSE
    M.dismount(true)
    M.interruptMeal()
    M.state.riding = spellId
    M.state.mounted = not M.state.mountUncounted
    M.state.playerAuras[#M.state.playerAuras + 1] = { isHelpful = true, isFromPlayerOrPlayerPet = true,
        spellId = spellId, name = "Mount", sourceUnit = "player", duration = 0, expirationTime = 0,
        auraInstanceID = 680000 + #M.state.playerAuras }
    M.fire("UNIT_AURA", "player", { isFullUpdate = true })
end

-- Off your mount (quiet: no UNIT_AURA, for M.mount's own swap).
function M.dismount(quiet)
    local spellId = M.state.riding
    M.state.riding, M.state.mounted = nil, false
    if spellId == nil then return end
    for i = #M.state.playerAuras, 1, -1 do
        if M.state.playerAuras[i].spellId == spellId then table.remove(M.state.playerAuras, i) end
    end
    if not quiet then M.fire("UNIT_AURA", "player", { isFullUpdate = true }) end
end

-- Onto a flight path (on) or off it at landing, as the game reports it:
-- UnitOnTaxi("player") and IsMounted() both say true in flight (the owner,
-- in game, #589), then both false once you land. state.onTaxi set alone
-- is UnitOnTaxi with IsMounted() false, for the second guard.
function M.flightPath(on)
    M.dismount(true)
    M.interruptMeal()
    M.state.onTaxi = on and true or false
    M.state.mounted = on and true or false
    M.fire("UNIT_AURA", "player", { isFullUpdate = true })
end

-- A macro's /cast or /use line while you're mounted or on a flight path:
-- recorded, and on a mount it takes you off it (the cast then goes on as
-- usual). true: on a flight path, where nothing is cast.
function M.ridingAction(line)
    local mounted = M.state.mounted == true or M.state.riding ~= nil
    if not (mounted or M.state.onTaxi == true) then return false end
    M.ridingActions[#M.ridingActions + 1] = { line = line, by = M.pressing, at = M.now, taxi = M.state.onTaxi == true }
    if M.state.onTaxi == true then return true end
    M.dismount()
    return false
end

-- The modifier prefix for an attribute lookup ("shift-", "ctrl-shift-"...).
local function modifierPrefix(mods)
    local out = ""
    for _, m in ipairs({ "alt", "ctrl", "shift" }) do
        if mods and mods[m] then out = out .. m .. "-" end
    end
    return out
end

-- Blizzard's secure attribute lookup (SecureButton_GetModifiedAttribute):
-- prefix..name..suffix, "*"..name..suffix, prefix..name.."*",
-- "*"..name.."*", then name alone. The suffix is SecureButton_GetButtonSuffix's
-- (classic_era SecureTemplates.lua, #452): "1" to "3" for the left, right and
-- middle buttons, the number for Button4 to Button31, and "-" before any
-- other name, as a key bound to a button of its own ("BuffModeKey") gives.
local BUTTON_SUFFIX = { LeftButton = "1", RightButton = "2", MiddleButton = "3" }
for n = 4, 31 do BUTTON_SUFFIX["Button" .. n] = tostring(n) end
function M.buttonSuffix(mouseButton)
    if mouseButton == nil or mouseButton == "" then return "" end
    return BUTTON_SUFFIX[mouseButton] or ("-" .. tostring(mouseButton))
end
function M.modifiedAttribute(button, name, mouseButton, mods)
    local a = button.attributes or {}
    local suffix = M.buttonSuffix(mouseButton)
    local prefix = modifierPrefix(mods)
    for _, key in ipairs({ prefix .. name .. suffix, "*" .. name .. suffix, prefix .. name .. "*",
        "*" .. name .. "*", name }) do
        if a[key] ~= nil then return a[key] end
    end
end

local function registeredFor(button, mouseButton, isDown)
    local half = isDown and "Down" or "Up"
    for _, kind in ipairs(button.clicks or {}) do
        if kind == "Any" .. half or kind == mouseButton .. half then return true end
    end
    return false
end

-- One half of a press: the scripts run if the button is registered for it,
-- and the secure action runs on the half the key-down setting chooses.
-- A disabled button does nothing, for the mouse and a key binding alike
-- (#562; see ASSUMPTIONS): no script and no secure action.
local function pressHalf(button, mouseButton, isDown, mods)
    if not button.enabled then return end
    if not registeredFor(button, mouseButton, isDown) then return end
    if button.scripts.PreClick then button.scripts.PreClick(button, mouseButton, isDown) end
    local actsOnDown = M.state.cvars.ActionButtonUseKeyDown ~= "0"
    if button.protected and isDown == actsOnDown then
        if M.modifiedAttribute(button, "type", mouseButton, mods) == "macro" then
            local text = M.modifiedAttribute(button, "macrotext", mouseButton, mods)
            if text then M.runMacro(text) end
        end
    end
    if button.scripts.OnClick then button.scripts.OnClick(button, mouseButton, isDown) end
    if button.scripts.PostClick then button.scripts.PostClick(button, mouseButton, isDown) end
end

-- One half of a press on its own (#495): a key held down (isDown true)
-- and released later, with the game changing in between.
function M.pressHalf(button, mouseButton, isDown)
    M.hardware = true
    pressHalf(button, mouseButton or "LeftButton", isDown)
    M.hardware = false
end

-- A press of a button by a key binding or the mouse: the down half, then the
-- up half. mouseButton defaults to "LeftButton"; mods = { shift = true, ... }.
-- The modifiers are held for the press (IsShiftKeyDown and friends say so).
function M.press(button, mouseButton, mods)
    mouseButton = mouseButton or "LeftButton"
    local held = M.state.mods
    if mods then M.state.mods = mods end
    M.hardware = true
    -- What pressed it, for the macro it runs (#544): "LeftButton" for a
    -- click, "BuffModeKey" for buff mode's key.
    local was = M.pressing
    M.pressing = mouseButton
    pressHalf(button, mouseButton, true, mods)
    pressHalf(button, mouseButton, false, mods)
    M.pressing = was
    M.hardware = false
    M.state.mods = held
end

-- Combat as the game starts and ends it: PLAYER_REGEN_DISABLED fires just
-- before lockdown begins, so its handlers may still change secure frames.
function M.enterCombat()
    M.fire("PLAYER_REGEN_DISABLED")
    M.state.inCombat = true
end

-- Into (true) or out of (false) a rested place: a city, an inn or a town
-- with one (#449). The game flips IsResting, then fires PLAYER_UPDATE_RESTING
-- with no payload (see ASSUMPTIONS).
function M.rest(on)
    M.state.resting = on == true
    M.fire("PLAYER_UPDATE_RESTING")
end

function M.leaveCombat()
    M.state.inCombat = false
    M.fire("PLAYER_REGEN_ENABLED")
end

------------------------------------------------------------------------
-- Time
------------------------------------------------------------------------

-- A timer the simulated game itself runs (a server's answer, a roster arriving),
-- not the addon's: it survives reloadInPlace (#296).
function M.gameAfter(delay, fn)
    M.timers[#M.timers + 1] = { at = M.now + delay, fn = fn, game = true }
end

function M.advance(seconds)
    local target = M.now + seconds
    while true do
        local nextIndex
        for i, t in ipairs(M.timers) do
            if t.at <= target and (not nextIndex or t.at < M.timers[nextIndex].at) then nextIndex = i end
        end
        if not nextIndex then break end
        local timer = table.remove(M.timers, nextIndex)
        if timer.at > M.now then M.now = timer.at end
        timer.fn()
    end
    M.now = target
end

------------------------------------------------------------------------
-- Chat
------------------------------------------------------------------------

local function SendChat(text, channel, _, target)
    if type(text) ~= "string" then error("SendChatMessage: text must be a string") end
    if channel == "WHISPER" and (type(target) ~= "string" or target == "") then
        error("SendChatMessage: whisper needs a target")
    end
    if #text > 255 then error("SendChatMessage: message too long") end
    if text:find("|") then error("SendChatMessage: invalid escape code in chat message") end
    local record = { text = text, channel = channel, target = target, time = M.now }
    if M.state.lockdown then
        M.blocked[#M.blocked + 1] = record
        return
    end
    if (channel == "SAY" or channel == "YELL") and not M.state.inInstance and not M.hardware then
        M.blocked[#M.blocked + 1] = record
        return
    end
    -- A player in no guild is refused ("You are not in a guild.") when the
    -- line is sent, so a later join revives nothing (#531). It stays in
    -- M.sent, marked, and M.deliver carries it to no one.
    if channel == "GUILD" and M.state.inGuild ~= true then record.refused = true end
    M.sent[#M.sent + 1] = record
end

------------------------------------------------------------------------
-- Addon messages
------------------------------------------------------------------------

-- The game's result codes (Enum.SendAddonMessageResult and
-- Enum.RegisterAddonMessagePrefixResult on 10.2.7+).
local SEND_RESULT = {
    Success = 0, InvalidPrefix = 1, InvalidMessage = 2, AddonMessageThrottle = 3, InvalidChatType = 4,
    NotInGroup = 5, TargetRequired = 6, InvalidChannel = 7, ChannelThrottle = 8, GeneralError = 9,
}
local PREFIX_RESULT = { Success = 0, DuplicatePrefix = 1, InvalidPrefix = 2, MaxPrefixes = 3 }

-- The game's throttle per prefix: a burst of 10, then one a second.
M.ADDON_BURST, M.ADDON_REFILL = 10, 1
M.ADDON_MAX_BYTES = 255
-- Seconds before a lone client hears its own group or guild message back:
-- the round trip to the server (#38).
M.ADDON_ECHO_DELAY = 0.2

local function RegisterAddonMessagePrefix(prefix)
    if M.state.noAddonMessages then error("RegisterAddonMessagePrefix: not in this client") end
    if type(prefix) ~= "string" or prefix == "" or #prefix > 16 then return PREFIX_RESULT.InvalidPrefix end
    if M.addonPrefixes[prefix] then return PREFIX_RESULT.DuplicatePrefix end
    M.addonPrefixes[prefix] = true
    return PREFIX_RESULT.Success
end

local ADDON_ROUTES = { WHISPER = true, PARTY = true, RAID = true, INSTANCE_CHAT = true, GUILD = true }

-- Whether I'm in the group or guild a route needs, as the game sees it.
local function routeOpen(route)
    if route == "WHISPER" then return true end
    if route == "GUILD" then return M.state.inGuild == true end
    if route == "RAID" then return _G.IsInRaid() end
    if route == "INSTANCE_CHAT" then return M.state.groupType == "instance" end
    return M.state.groupType ~= nil and M.state.groupType ~= "instance" -- PARTY: my home group
end

-- Sent messages go in M.addonSent; refused ones in M.addonRefused with the
-- code. state.addonBlocked: the game refuses every addon message (as in an
-- instance under Midnight's rules; GeneralError here, unconfirmed).
local function SendAddonMessage(prefix, text, chatType, target)
    if M.state.noAddonMessages then error("SendAddonMessage: not in this client") end
    local record = { prefix = prefix, text = text, channel = chatType, target = target, time = M.now }
    local function refuse(code)
        record.result = code
        M.addonRefused[#M.addonRefused + 1] = record
        return code
    end
    if type(prefix) ~= "string" or prefix == "" or #prefix > 16 then return refuse(SEND_RESULT.InvalidPrefix) end
    if type(text) ~= "string" or #text > M.ADDON_MAX_BYTES or text:find("%z") then
        return refuse(SEND_RESULT.InvalidMessage)
    end
    if not ADDON_ROUTES[chatType] then return refuse(SEND_RESULT.InvalidChatType) end
    if chatType == "WHISPER" and (type(target) ~= "string" or target == "") then
        return refuse(SEND_RESULT.TargetRequired)
    end
    if not routeOpen(chatType) then return refuse(SEND_RESULT.NotInGroup) end
    if M.state.addonBlocked or M.state.lockdown then return refuse(SEND_RESULT.GeneralError) end
    local bucket = M.addonThrottle[prefix]
    if not bucket then
        bucket = { tokens = M.ADDON_BURST, at = M.now }
        M.addonThrottle[prefix] = bucket
    end
    bucket.tokens = math.min(M.ADDON_BURST, bucket.tokens + (M.now - bucket.at) / M.ADDON_REFILL)
    bucket.at = M.now
    if bucket.tokens < 1 then return refuse(SEND_RESULT.AddonMessageThrottle) end
    bucket.tokens = bucket.tokens - 1
    M.addonSent[#M.addonSent + 1] = record
    -- The game sends group and guild messages back to their sender. In a
    -- network, M.deliver does that; alone, the client hears its own after
    -- M.ADDON_ECHO_DELAY (#38).
    if chatType ~= "WHISPER" and not M.state.networked then
        local name, surname = _G.UnitName("player")
        local sender = surname and surname ~= "" and (name .. "-" .. surname) or name
        M.timers[#M.timers + 1] = { at = M.now + M.ADDON_ECHO_DELAY, echo = true, game = true, fn = function()
            if M.addonPrefixes[prefix] then
                M.fire("CHAT_MSG_ADDON", prefix, text, chatType, sender, "", 0, 0, "", 0)
            end
        end }
    end
    return SEND_RESULT.Success
end

------------------------------------------------------------------------
-- Units
------------------------------------------------------------------------

-- spec = { name, surname (UnitName's 2nd return), isPlayer (default true), hostile, inParty, inRaid, id }
function M.addUnit(token, spec)
    spec.id = spec.id or spec.name
    if spec.isPlayer == nil then spec.isPlayer = true end
    M.state.units[token] = spec
end

local function unitField(unit, field)
    local u = M.state.units[unit]
    if not u then return nil end
    local value = u[field]
    -- A name still loading reads as UNKNOWNOBJECT (the surname still comes).
    if u.nameLoading and field == "name" then value = _G.UNKNOWNOBJECT end
    if value ~= nil and (M.state.unitsRestricted or (u.secrets and u.secrets[field])) then return M.secret(value) end
    return value
end

-- "<unit>target" resolves to the unit that unit targets: spec.target holds
-- its token ("player"). spec.targetUnreadable makes the answer a secret.
local function resolveUnit(token)
    local u = M.state.units[token]
    if u or type(token) ~= "string" then return u end
    local base = token:match("^(.+)target$")
    local owner = base and M.state.units[base]
    return owner and owner.target and M.state.units[owner.target] or nil
end

local function targetUnreadable(token)
    local base = type(token) == "string" and not M.state.units[token] and token:match("^(.+)target$")
    local owner = base and M.state.units[base]
    return owner and owner.targetUnreadable == true or false
end

-- Wrap a unit query so it answers with a secret while units are restricted.
local function restricted(fn)
    return function(...)
        local result = fn(...)
        if M.state.unitsRestricted and result ~= nil then return M.secret(result) end
        return result
    end
end


------------------------------------------------------------------------
-- Guild roster
------------------------------------------------------------------------

-- state.guildRoster is the roster the client has cached. With "Show Offline
-- Members" off (state.showOffline == false) it lists only members not in
-- state.guildOffline, as the guild frame does.
function M.visibleRoster()
    local out = {}
    for _, name in ipairs(M.state.guildRoster) do
        if M.state.showOffline ~= false or not M.state.guildOffline[name] then out[#out + 1] = name end
    end
    return out
end

-- A member's rank index (#496): 0 is the guild master, as in the game.
M.DEFAULT_GUILD_RANK = 4
function M.guildRank(name)
    return M.state.guildRanks[name] or M.DEFAULT_GUILD_RANK
end

-- A roster update carrying this snapshot. Updates can be stale or arrive out
-- of order (other addons and the guild frame request them too), so the
-- snapshot may be older than what the client last showed.
function M.rosterUpdate(names)
    local copy = {}
    for i, name in ipairs(names) do copy[i] = name end
    M.state.guildRoster = copy
    M.fire("GUILD_ROSTER_UPDATE")
end

-- A roster update that arrives after `delay` seconds. Queue several with
-- different delays to deliver them out of order.
function M.queueRosterUpdate(names, delay)
    M.gameAfter(delay, function() M.rosterUpdate(names) end)
end

------------------------------------------------------------------------
-- Reset / install
------------------------------------------------------------------------

local ADDON_GLOBALS = {
    "FriendlyForeverDB", "SLASH_FRIENDLYFOREVER1", "SLASH_FRIENDLYFOREVER2",
    "FriendlyForeverMinimapButton", "FriendlyForeverOptionsPanel", "FriendlyForeverTextWindow",
    "FriendlyForeverBuffButton", "BINDING_NAME_CLICK FriendlyForeverBuffButton:LeftButton",
    "FriendlyForeverResurrectButton", "BINDING_NAME_CLICK FriendlyForeverResurrectButton:LeftButton",
    "BINDING_NAME_FRIENDLYFOREVER_BUFFMODE", "FriendlyForever_ToggleBuffMode", "BINDING_HEADER_FRIENDLYFOREVER",
}

function M.reset()
    M.now = 1000
    M.timers, M.frames, M.sent, M.blocked, M.printed = {}, {}, {}, {}, {}
    M.casts = {}
    M.landed = {} -- casts the server said landed: { spell, id, target } (see cast; deliverBuffs)
    M.weaponUses, M.formsCancelled, M.applied, M.weaponCasts, M.created = {}, 0, {}, {}, {} -- weapon buffs (#45, #619)
    M.meals, M.fed, M.foodSends, M.itemUses = {}, {}, {}, {} -- food buffs (#544)
    M.keyActions = {}
    M.ridingActions = {} -- every /cast or /use run while mounted or on a flight path (#589)
    M.flaggedBy = {} -- players whose PvP flag a buff of yours caught (see cast)
    M.flaggedElsewhere = {} -- the same, for casts state.castLandsOn sent elsewhere
    M.hardware = false
    M.focusedBox = nil
    M.rosterRequests = 0
    M.settings = { categories = {}, subcategories = {} }
    M.state = {
        realm = "", -- GetRealmName: live Forever's answer (#574)
        inGuild = true, guildRoster = {},
        -- #496: the guild's name, and each member's rank index (0: the guild
        -- master); a member not in guildRanks has M.DEFAULT_GUILD_RANK.
        guildName = "Friends Forever", guildRanks = {}, guildRankNames = { [0] = "Guild Master", [1] = "Officer" },
        guildNumRanks = 5, -- GuildControlGetNumRanks (#496 part 3)
        groupType = nil, groupMembers = {},
        inInstance = false, lockdown = false, inCombat = false,
        units = {}, cursorX = 0, cursorY = 0,
        playerAuras = {}, aurasRestricted = false,
        today = "2026-10-26", clock = 1793000000,
        knownSpells = {}, castFailures = {}, items = {}, targetNameForm = "space", sentTargetForm = "first",
        -- Self-buffs (#44; see ASSUMPTIONS): what you're doing, and the spells
        -- the game says can't be cast now ([name] = "power" or "other").
        mounted = false, onTaxi = false, form = 0, powerType = "MANA", unusable = {}, selfSecrets = {},
        -- A shaman's Ghost Wolf (#466; M.setGhostWolf says how it reads).
        ghostWolf = false,
        -- Weapon buffs (#45; see ASSUMPTIONS): what you wear in each slot
        -- ([slot] = item ID), the stone or oil on it ([slot] = { expires,
        -- charges, id }), its imbue (the same, #619), items the game won't
        -- let you use yet, and secrets.
        equipped = { [16] = M.GEAR.sword }, weaponEnchants = {}, weaponImbues = {}, weaponCopy = {}, unusableItems = {},
        weaponSecrets = {},
        -- overrides: [key] = { owner, button, mouseButton, priority } (SetOverrideBindingClick).
        -- bindings: [key] = the key's own binding action. mods: modifier keys held now.
        overrides = {}, bindings = {}, mods = {},
        race = "Human", class = "MAGE", faction = "Alliance", zone = "Elwynn Forest", hour = 14, mapId = 1429,
        cvars = { nameplateShowFriendlyPlayers = "1", nameplateShowOnlyNameForFriendlyPlayerUnits = "0",
            ActionButtonUseKeyDown = "1", autoUnshift = "1" },
    }
    -- In a raid, party1..4 are the other members of your own subgroup (#322):
    -- the same unit tables as their raidN slots, found when asked for, so a
    -- spec that moves someone to another subgroup moves them out of partyN
    -- too. They are never keys of state.units, so nothing that walks the
    -- table sees them twice.
    setmetatable(M.state.units, { __index = function(units, token)
        local n = type(token) == "string" and tonumber(token:match("^party([1-4])$"))
        if not n or M.state.groupType == nil or M.state.groupType == "party"
            or not (M.state.groupType == "raid" or M.state.raidSized) then
            return nil
        end
        local me = rawget(units, "player")
        local mine = me and me.subgroup or 1
        local found = 0
        for i = 1, 40 do
            local u = rawget(units, "raid" .. i)
            if u and u ~= me and (u.subgroup or 1) == mine then
                found = found + 1
                if found == n then return u end
            end
        end
        return nil
    end })
    M.addUnit("player", { name = "Me" })
    for _, g in ipairs(ADDON_GLOBALS) do _G[g] = nil end

    _G.GetTime = function() return M.now end
    _G.C_Timer = {
        After = function(delay, fn)
            assert(type(delay) == "number" and delay >= 0, "C_Timer.After: bad delay")
            M.timers[#M.timers + 1] = { at = M.now + delay, fn = fn }
        end,
    }
    _G.issecretvalue = isSecret
    _G.issecrettable = nil
    _G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end

    _G.UIParent = M.newFrame("Frame", "UIParent")
    _G.UISpecialFrames = {}
    _G.Minimap = M.newFrame("Frame", "Minimap")
    _G.Minimap.width = 140
    _G.GameTooltip = M.newFrame("GameTooltip", "GameTooltip")
    _G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) M.printed[#M.printed + 1] = msg end }
    _G.CreateFrame = function(kind, name, parent, template)
        local f = M.newFrame(kind, name, parent)
        f.template = template
        if type(template) == "string" and template:find("Secure") then f.protected = true end
        -- The window templates' close button, whose own click only hides
        -- the window (the pessimistic case: nothing else is told).
        -- The scroll frame template's scroll bar (parentKey ScrollBar, #482).
        if template == "UIPanelScrollFrameTemplate" then f.ScrollBar = M.newFrame("Slider", nil, f) end
        if template == "BasicFrameTemplateWithInset" then
            f.CloseButton = M.newFrame("Button", nil, f)
            f.CloseButton.scripts.OnClick = function() f:Hide() end
        end
        return f
    end
    _G.SlashCmdList = {}

    _G.C_ChatInfo = {
        SendChatMessage = SendChat,
        InChatMessagingLockdown = function() return M.state.lockdown end,
    }
    -- Addon messages (#32): see AddonMessages below. state.noAddonMessages:
    -- this client has none.
    M.addonPrefixes, M.addonSent, M.addonRefused, M.addonThrottle = {}, {}, {}, {}
    _G.Enum = { SendAddonMessageResult = SEND_RESULT, RegisterAddonMessagePrefixResult = PREFIX_RESULT }
    _G.C_ChatInfo.RegisterAddonMessagePrefix = RegisterAddonMessagePrefix
    _G.C_ChatInfo.SendAddonMessage = SendAddonMessage
    _G.SendChatMessage = SendChat

    _G.ERR_FRIEND_ONLINE_SS = "|Hplayer:%s|h[%s]|h has come online."
    _G.ERR_GUILD_JOIN_S = "%s has joined the guild."
    _G.ERR_JOINED_GROUP_S = "%s joins the party."
    _G.ERR_RAID_MEMBER_ADDED_S = "%s has joined the raid group."
    _G.ERR_INSTANCE_GROUP_ADDED_S = "%s has joined the instance group."
    _G.ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
    _G.UNKNOWNOBJECT = "Unknown"
    _G.LE_PARTY_CATEGORY_HOME = 1
    _G.LE_PARTY_CATEGORY_INSTANCE = 2

    _G.UnitName = function(unit) return unitField(unit, "name"), unitField(unit, "surname") end
    _G.UnitFullName = function(unit) return unitField(unit, "name"), unitField(unit, "surname") end
    _G.GetUnitName = function(unit) return unitField(unit, "name") end
    _G.UnitIsPlayer = function(unit) return unitField(unit, "isPlayer") end
    -- unit.level (#273): what UnitLevel answers for that unit; one with none
    -- answers state.defaultLevel (60 from wow.boot, #459), or nil when that
    -- isn't set. unit.secrets.level makes it a secret.
    -- The realm (#508): state.realm, "Forever Realm" unless a spec sets
    -- it (nil: none); state.secretRealm makes it a secret.
    _G.GetRealmName = function()
        if M.state.secretRealm then return M.secret(M.state.realm) end
        return M.state.realm
    end
    _G.UnitLevel = function(unit)
        local u = M.state.units[unit]
        if u and u.level == nil and M.state.defaultLevel ~= nil then
            if M.state.unitsRestricted or (u.secrets and u.secrets.level) then
                return M.secret(M.state.defaultLevel)
            end
            return M.state.defaultLevel
        end
        return unitField(unit, "level")
    end
    _G.UnitIsUnit = restricted(function(a, b)
        local ua, ub = resolveUnit(a), resolveUnit(b)
        local same = ua ~= nil and ub ~= nil and ua.id == ub.id
        if targetUnreadable(a) or targetUnreadable(b) then return M.secret(same) end
        return same
    end)
    _G.UnitCanAttack = restricted(function(_, unit)
        local u = M.state.units[unit]
        return u and u.hostile or false
    end)
    -- Like the real client: these answer for unit tokens only. Passing a name
    -- in the addon's "First-Surname" form gets "not in group" (seen in-game).
    _G.UnitInParty = restricted(function(unit)
        local u = M.state.units[unit]
        if not u then return false end
        if u.inParty ~= nil then return u.inParty end
        return M.state.groupType ~= nil and M.state.groupMembers[u.id] == true
    end)
    _G.UnitInRaid = restricted(function(unit)
        local u = M.state.units[unit]
        if not u then return nil end
        if u.inRaid ~= nil then return u.inRaid end
        if M.state.groupType == "raid" and M.state.groupMembers[u.id] then return 1 end
        return nil
    end)
    _G.UnitExists = restricted(function(unit) return M.state.units[unit] ~= nil end)
    _G.IsInGroup = function(category)
        if M.state.inGroupUnreadable then return M.secret(true) end
        -- IsInGroup(nil) is any group, as in the game.
        if category ~= nil and category == _G.LE_PARTY_CATEGORY_INSTANCE then return M.state.groupType == "instance" end
        if category ~= nil and category == _G.LE_PARTY_CATEGORY_HOME then
            return M.state.groupType ~= nil and M.state.groupType ~= "instance"
        end
        return M.state.groupType ~= nil
    end
    -- state.inRaidUnreadable: IsInRaid() answers a secret (#322; not known to
    -- happen, but nothing may break if it does).
    _G.IsInRaid = function()
        local inRaid = M.state.groupType == "raid" or (M.state.groupType == "instance" and M.state.raidSized == true)
        if M.state.inRaidUnreadable then return M.secret(inRaid) end
        return inRaid
    end
    -- state.isLeader: I lead. state.leader: full name of the group member who does.
    -- state.leaderUnreadable: other members' leadership reads as a secret.
    -- state.isLeaderUnreadable: so does mine.
    _G.UnitIsGroupLeader = restricted(function(unit)
        if M.state.groupType == nil then return false end
        if unit == "player" then
            if M.state.isLeaderUnreadable then return M.secret(M.state.isLeader == true) end
            return M.state.isLeader == true
        end
        if M.state.leaderUnreadable then return M.secret(false) end
        local u = M.state.units[unit]
        return u ~= nil and M.state.leader ~= nil and u.id == M.state.leader
    end)
    -- state.instanceType: "pvp" for a battleground (default "party").
    _G.IsInInstance = function()
        local inside, kind = M.state.inInstance, M.state.inInstance and (M.state.instanceType or "party") or "none"
        if M.state.inInstanceSecret then return M.secret(inside == true), M.secret(kind) end
        return inside, kind
    end
    _G.InCombatLockdown = function() return M.state.inCombat end
    -- state.bgWinner: who won, once the battleground has ended (nil before).
    _G.GetBattlefieldWinner = function() return M.state.bgWinner end
    -- The older START_TIMER type; Enum (set above) has no StartTimerType
    -- until useStartTimerEnum.
    _G.TIMER_TYPE_PVP = 1
    -- Override bindings are protected: changing them in combat is blocked,
    -- here an error (the game blocks the call and blames the addon).
    _G.SetOverrideBindingClick = function(owner, isPriority, key, buttonName, mouseButton)
        if M.state.inCombat then error("SetOverrideBindingClick is protected in combat") end
        assert(type(owner) == "table" and type(key) == "string" and type(buttonName) == "string")
        if M.state.unbindable and M.state.unbindable[key] then error("invalid key: " .. key) end
        M.state.overrides[key] = { owner = owner, button = buttonName, mouseButton = mouseButton or "LeftButton",
            priority = isPriority and true or false }
    end
    _G.ClearOverrideBindings = function(owner)
        if M.state.inCombat then error("ClearOverrideBindings is protected in combat") end
        for key, o in pairs(M.state.overrides) do
            if o.owner == owner then M.state.overrides[key] = nil end
        end
    end
    _G.GetBindingAction = function(key) return M.state.bindings[key] or "" end
    _G.GetBindingKey = function(action)
        local keys = {}
        for key, bound in pairs(M.state.bindings) do
            if bound == action then keys[#keys + 1] = key end
        end
        table.sort(keys)
        return keys[1]
    end
    _G.GetBindingText = function(key) return M.state.bindingText and M.state.bindingText[key] or key end
    _G.IsShiftKeyDown = function() return M.state.mods.shift == true end
    _G.IsControlKeyDown = function() return M.state.mods.ctrl == true end
    _G.IsAltKeyDown = function() return M.state.mods.alt == true end

    _G.IsInGuild = function() return M.state.inGuild end
    M.state.guildOffline = {}
    _G.GetNumGuildMembers = function() return #M.visibleRoster() end
    -- name, rank, rankIndex, level, class, zone, note, officerNote, online.
    -- The zone (#486): state.guildZones[name], else "" (not filled in yet,
    -- the pessimistic case: see ASSUMPTIONS); a secret when
    -- state.guildZoneSecret is true or names them.
    M.state.guildZones = M.state.guildZones or {}
    _G.GetGuildRosterInfo = function(i)
        local name = M.visibleRoster()[i]
        if name == nil then return nil end
        local zone = M.state.guildZones[name] or ""
        local secret = M.state.guildZoneSecret
        if secret == true or (type(secret) == "table" and secret[name]) then zone = M.secret(zone) end
        local rank = M.guildRank(name)
        local rankName = M.state.guildRankNames[rank] or ("Rank " .. rank)
        local rankSecret = M.state.guildRankSecret
        if rankSecret == true or (type(rankSecret) == "table" and rankSecret[name]) then rank = M.secret(rank) end
        return name, rankName, rank, 60, "Warrior", zone, "", "", not M.state.guildOffline[name]
    end
    -- GetGuildInfo(unit) (#496): the guild's name, your rank's name and
    -- index, and no realm (Forever's names carry none), for "player" while
    -- in a guild; nil otherwise. state.guildName (nil: not loaded yet) and
    -- state.guildNameSecret make the name missing or a secret.
    _G.GetGuildInfo = function(unit)
        if unit ~= "player" or M.state.inGuild ~= true then return nil end
        local guild = M.state.guildName
        if guild ~= nil and M.state.guildNameSecret then guild = M.secret(guild) end
        local me = M.state.units.player
        local full = me and me.surname and (me.name .. "-" .. me.surname) or (me and me.name)
        local rank = M.guildRank(full)
        return guild, M.state.guildRankNames[rank] or ("Rank " .. rank), rank, nil
    end
    -- Guild rank names (#496 part 3; see ASSUMPTIONS): i = 1 is the guild
    -- master's, and nothing past the guild's count.
    _G.GuildControlGetNumRanks = function() return M.state.guildNumRanks end
    _G.GuildControlGetRankName = function(i)
        local count = M.state.guildNumRanks
        if type(i) ~= "number" or i < 1 or (type(count) == "number" and i > count) then return nil end
        local name = M.state.guildRankNames[i - 1] or ("Rank " .. i)
        if M.state.guildRankNameSecret then name = M.secret(name) end
        return name
    end
    -- state.rosterReplyDelay: answer a roster request with a roster update
    -- after that many seconds, as the server does.
    _G.C_GuildInfo = {
        GuildRoster = function()
            M.rosterRequests = M.rosterRequests + 1
            local delay = M.state.rosterReplyDelay
            if delay then M.gameAfter(delay, function() M.fire("GUILD_ROSTER_UPDATE") end) end
        end,
    }
    -- state.afk: whether I'm AFK. Secret while units are restricted.
    _G.UnitIsAFK = restricted(function(unit) return unit == "player" and M.state.afk == true end)

    _G.GetCursorPosition = function() return M.state.cursorX, M.state.cursorY end
    -- state.today: what date("%Y-%m-%d") says; anything else is a clock time.
    _G.date = function(fmt)
        if fmt == "%Y-%m-%d" then return M.state.today end
        return "12:00:00"
    end
    -- Wall-clock seconds (time()), which moves with advance() like GetTime().
    _G.time = function() return M.state.clock + (M.now - 1000) end
    -- The server's clock (#496): time() plus state.serverSkew seconds (a
    -- server clock that differs from yours); state.serverTimeSecret makes it
    -- a secret, and a spec removes it for a client without it.
    _G.GetServerTime = function()
        local now = _G.time() + (M.state.serverSkew or 0)
        if M.state.serverTimeSecret then return M.secret(now) end
        return now
    end

    -- Who I am and where: state.race / state.class are the untranslated file
    -- names (UnitRace's and UnitClass's second returns); state.zone, state.hour,
    -- state.resting describe the moment. Other units read spec.race / spec.class.
    local CLASS_NAMES = {
        WARRIOR = "Warrior", MAGE = "Mage", PRIEST = "Priest", DRUID = "Druid", PALADIN = "Paladin",
        WARLOCK = "Warlock", ROGUE = "Rogue", HUNTER = "Hunter", SHAMAN = "Shaman",
    }
    -- state.raceId: UnitRace's third return (95 and 96 are Forever's Skyborne).
    _G.UnitRace = function(unit)
        local race = unit == "player" and M.state.race or unitField(unit, "race")
        if race == nil then return nil end
        return race, race, unit == "player" and M.state.raceId or nil
    end
    _G.UnitClass = function(unit)
        -- Your own raid slot (#255) is you: your class is the client's.
        local me = unit == "player" or (M.state.units[unit] ~= nil and M.state.units[unit] == M.state.units.player)
        local class = me and M.state.class or unitField(unit, "class")
        if class == nil then return nil end
        if M.state.unitsRestricted and unit ~= "player" then return class, class end
        return CLASS_NAMES[class] or class, class
    end
    _G.UnitFactionGroup = function(unit)
        if unit ~= "player" then return nil end
        return M.state.faction, M.state.faction
    end
    _G.GetRealZoneText = function() return M.state.zone end
    -- Indoors or outdoors (#510): state.indoors; a function there answers in
    -- its place (a secret, or an error, for a spec that breaks it).
    _G.IsIndoors = function()
        if type(M.state.indoors) == "function" then return M.state.indoors() end
        return M.state.indoors == true
    end
    _G.GetZoneText = function() return M.state.zone end
    _G.GetGameTime = function() return M.state.hour, 0 end
    -- Resting (#449; see ASSUMPTIONS): true or false, a secret with
    -- state.restingSecret. M.rest changes it and fires PLAYER_UPDATE_RESTING.
    _G.IsResting = function()
        if M.state.restingSecret then return M.secret(M.state.resting == true) end
        return M.state.resting == true
    end
    -- Water (#136; see ASSUMPTIONS): state.swimming, state.submerged, and
    -- state.breath ("draining" underwater, "refilling" after, nil: no bar).
    -- state.waterSecret: all three read as secrets.
    local function water(value)
        if M.state.waterSecret then return M.secret(value) end
        return value
    end
    _G.IsSwimming = function() return water(M.state.swimming == true) end
    _G.IsSubmerged = function() return water(M.state.submerged == true) end
    _G.GetMirrorTimerInfo = function(index)
        assert(type(index) == "number", "GetMirrorTimerInfo: bad index")
        -- Breath is the second timer (1 is fatigue, 3 feign death): see ASSUMPTIONS.
        if index == M.BREATH_TIMER_SLOT and M.state.breath then
            local scale = M.state.breath == "draining" and -1 or 10
            return water("BREATH"), 180000, 180000, scale, 0, "Breath"
        end
        return water("UNKNOWN"), 0, 0, 0, 0, ""
    end
    -- In the world: the continent (Eastern Kingdoms, 0) and "none". In an
    -- instance: state.instanceName and state.instanceId (both nil, as a
    -- name and ID the game didn't give, by default). state.instanceSecret:
    -- everything reads as secrets.
    _G.GetInstanceInfo = function()
        local name, kind, id = "Eastern Kingdoms", "none", 0
        if M.state.inInstance then
            name, kind, id = M.state.instanceName, M.state.instanceType or "party", M.state.instanceId
        end
        if M.state.instanceSecret then
            return M.secret(name), M.secret(kind), M.secret(0), M.secret(""), M.secret(5), M.secret(false),
                M.secret(false), M.secret(id)
        end
        return name, kind, 1, "Normal", 5, false, false, id
    end
    _G.C_Map = {
        GetBestMapForUnit = function(unit)
            assert(type(unit) == "string", "C_Map.GetBestMapForUnit: bad unit")
            if unit ~= "player" then return nil end
            return M.state.mapId
        end,
    }
    -- Text emotes: recorded in M.emotes. Unlike /say they need no key press
    -- (owner, in game, 2026-11-09: #236), so none is ever blocked.
    M.emotes = {}
    local function PerformEmote(token, target)
        local record = { token = token, target = target, time = M.now }
        M.emotes[#M.emotes + 1] = record
        return false
    end
    _G.C_ChatInfo.PerformEmote = PerformEmote

    -- Spells: state.knownSpells[id] = true for spells in my spellbook.
    -- The rank text of a spell ID (#459): state.noSpellSubtext takes both
    -- answers away (nil), state.secretSubtext makes them secrets.
    local function GetSpellSubtext(id)
        if M.state.noSpellSubtext then return nil end
        local text = M.spellSubtext(id)
        if text ~= nil and M.state.secretSubtext then return M.secret(text) end
        return text
    end
    _G.GetSpellSubtext = GetSpellSubtext
    _G.C_Spell = {
        GetSpellName = function(id) return M.SPELL_NAMES[id] end,
        GetSpellSubtext = GetSpellSubtext,
        -- By ID: any spell the client has. By name: only a spell you know
        -- (the game looks names up in your spellbook).
        GetSpellInfo = function(spell)
            local id = spell
            if type(spell) == "string" then id = knownRank(spell) end
            local name = id and M.SPELL_NAMES[id]
            if not name then return nil end
            return { name = name, spellID = id }
        end,
        -- By ID, or by name for a spell you know (as GetSpellInfo).
        GetSpellTexture = function(spell)
            local id = spell
            if type(spell) == "string" then id = knownRank(spell) end
            return id and M.SPELL_NAMES[id] and ("icon:" .. id) or nil
        end,
        -- Unit fields outOfSpellRange (the spell can't reach them) and
        -- spellRangeUnknown (the game won't say: nil).
        IsSpellInRange = function(_, unit)
            local u = M.state.units[unit]
            if not u or u.spellRangeUnknown then return nil end
            -- Someone out of sight (zoneOut) can't be checked; never "in range" (#260).
            if u.hidden then return nil end
            return not (u.outOfSpellRange or u.outOfRange)
        end,
    }
    _G.C_SpellBook = {
        IsSpellInSpellBook = function(id) return M.state.knownSpells[id] == true end,
    }
    -- Self-buffs (#44; see ASSUMPTIONS).
    local function selfRead(field, value)
        if M.state.selfSecrets[field] then return M.secret(value) end
        return value
    end
    _G.IsMounted = function() return selfRead("mounted", M.state.mounted == true) end
    -- Mounts (#589; see ASSUMPTIONS).
    _G.C_MountJournal = {
        GetMountFromSpell = function(spellId)
            if M.state.mountJournalError then error("GetMountFromSpell failed") end
            local mount = M.MOUNTS[spellId]
            if mount == nil then return nil end
            return selfRead("mountJournal", mount)
        end,
    }
    _G.UnitOnTaxi = function(unit)
        if unit ~= "player" then return false end
        return selfRead("taxi", M.state.onTaxi == true)
    end
    _G.GetShapeshiftForm = function() return selfRead("form", M.state.form or 0) end
    -- The form at a stance bar index (#485): icon, active, castable and its
    -- spell. Only the form you're in is listed; state.formInfoError makes
    -- the call fail, and state.selfSecrets.formInfo its spell a secret.
    _G.GetShapeshiftFormInfo = function(index)
        if M.state.formInfoError then error("GetShapeshiftFormInfo failed") end
        local form = M.state.form or 0
        if index ~= form or form == 0 then return nil end
        local spell = M.state.formSpell
        return "Interface\\Icons\\Form", true, true, spell and selfRead("formInfo", spell) or nil
    end
    -- The number of the form you're in (#485), nil in none or one with no
    -- spell named; state.formId overrides it (false: nil), and
    -- state.selfSecrets.formId makes it a secret.
    _G.GetShapeshiftFormID = function()
        local id = M.state.formId
        if id == nil then id = (M.state.form or 0) ~= 0 and M.FORM_IDS[M.state.formSpell or 0] or nil end
        if id == false or id == nil then return nil end
        return selfRead("formId", id)
    end
    _G.UnitPowerType = function(unit)
        if unit ~= "player" then return 0, "MANA" end
        local token = M.state.powerType or "MANA"
        local index = ({ MANA = 0, RAGE = 1, FOCUS = 2, ENERGY = 3 })[token] or 0
        return selfRead("power", index), selfRead("power", token)
    end
    -- isUsable, insufficientPower: by spell ID or (a spell you know) by name.
    local function usable(spell)
        local id = spell
        if type(spell) == "string" then id = knownRank(spell) end
        local name = id and M.SPELL_NAMES[id]
        local yes, noPower = true, false
        local reagent = id and M.GROUP_CASTS[id]
        if not name or not M.state.knownSpells[id] then
            yes = false
        elseif reagent and not M.state.reagentFree and not M.state.usableIgnoresReagents
            and (M.state.items[reagent] or 0) < 1 then
            yes = false -- no reagent (#613)
        elseif M.state.unusable[name] == "power" then
            yes, noPower = false, true
        elseif M.state.unusable[name] then
            yes = false
        elseif M.RESURRECT[id] and (M.state.mana or 0) < rezCost(M.RESURRECT[id]) then
            yes, noPower = false, true -- the game compares the mana it keeps from addons (#640)
        end
        return selfRead("usable", yes), selfRead("usable", noPower)
    end
    _G.C_Spell.IsSpellUsable = usable
    _G.IsUsableSpell = usable
    _G.UnitIsDeadOrGhost = restricted(function(unit)
        local u = M.state.units[unit]
        -- A hunter feigning death reads as dead (#599: the pessimistic side).
        return u ~= nil and (u.dead == true or u.feigning == true)
    end)
    -- Dead or released (#599; see ASSUMPTIONS): unit.dead, and unit.ghost
    -- once released; unit.feigning (Feign Death), unit.incomingRez (a
    -- resurrection on its way or waiting). unit.secrets.<field> makes that
    -- answer a secret; state.noIncomingRezApi removes
    -- UnitHasIncomingResurrection, state.feignError makes UnitIsFeignDeath fail.
    local function unitFlag(field, fn)
        return restricted(function(unit)
            local u = M.state.units[unit]
            local value = u ~= nil and fn(u) or false
            if u and u.secrets and u.secrets[field] then return M.secret(value) end
            return value
        end)
    end
    _G.UnitIsDead = unitFlag("dead", function(u) return u.dead == true and u.ghost ~= true end)
    _G.UnitIsGhost = unitFlag("ghost", function(u) return u.dead == true and u.ghost == true end)
    local feign = unitFlag("feigning", function(u) return u.feigning == true end)
    _G.UnitIsFeignDeath = function(unit)
        if M.state.feignError then error("UnitIsFeignDeath failed") end
        return feign(unit)
    end
    -- No resurrection on its way is nil, the harder of the wiki's "nil/false"
    -- (#640), unless it's a secret.
    local incoming = unitFlag("incomingRez", function(u) return u.incomingRez == true end)
    _G.UnitHasIncomingResurrection = function(unit)
        if M.state.noIncomingRezApi then error("attempt to call a nil value") end
        local answer = incoming(unit)
        if not isSecret(answer) and answer == false then return nil end
        return answer
    end
    -- Your mana (#599): state.mana, always a secret, in a fight or out of it,
    -- as on Forever (#640; see ASSUMPTIONS).
    -- Anyone else's, or another power, is 0.
    _G.UnitPower = function(unit, powerType)
        if unit ~= "player" or (powerType ~= nil and powerType ~= 0) then return 0 end
        return M.secret(M.state.mana or 0)
    end
    -- What you're casting (#599): state.casting = { name, id, guid } while a
    -- cast with a cast time is under way, else nil. state.selfSecrets.casting
    -- makes its name a secret, state.castingInfoError makes the call fail.
    _G.UnitCastingInfo = function(unit)
        if M.state.castingInfoError then error("UnitCastingInfo failed") end
        local c = unit == "player" and M.state.casting
        if not c then return nil end
        return selfRead("casting", c.name), c.name, "icon:" .. c.id, 0, M.RESURRECT_CAST_SECONDS * 1000, false,
            c.guid, false, c.id
    end
    -- A spell's cost (#599), by ID or (a spell you know) by name: a mana
    -- cost for a resurrection spell (M.RESURRECT), nothing for the rest.
    -- state.costError makes it fail, state.selfSecrets.cost makes the
    -- cost a secret, state.costs[id] overrides it ({} for no cost at all,
    -- or a list of entries as the game gives them). state.freeSpells (#614,
    -- The Quick and the Dead's window): "nil", no list at all, what
    -- Blizzard's documentation says for no resource costs (#621); "empty", no
    -- entry at all; "zero", a mana entry of 0.
    _G.C_Spell.GetSpellPowerCost = function(spell)
        if M.state.costError then error("GetSpellPowerCost failed") end
        local id = spell
        if type(spell) == "string" then id = knownRank(spell) end
        if not id or not M.SPELL_NAMES[id] then return nil end
        if M.state.costs and M.state.costs[id] then return M.state.costs[id] end
        local rez = M.RESURRECT[id]
        if not rez or M.state.freeSpells == "nil" then return nil end
        if M.state.freeSpells == "empty" then return {} end
        return { { type = 0, name = "MANA", cost = selfRead("cost", rezCost(rez)), minCost = rezCost(rez), costPercent = 0,
            costPerSec = 0, hasRequiredAura = false, requiredAuraID = 0 } }
    end
    -- Group members: unit fields outOfRange (true: out of range), rangeUnknown
    -- (the game can't tell), offline and hidden (not in sight / not visible).
    -- unit.secrets.range makes UnitInRange's answers secrets (#256).
    _G.UnitInRange = function(unit)
        local u = M.state.units[unit]
        if not u then return false, false end
        if u.rangeUnknown then return false, false end
        if M.state.unitsRestricted or (u.secrets and u.secrets.range) then
            return M.secret(not u.outOfRange), M.secret(true)
        end
        return not u.outOfRange, true
    end
    -- Group roles: unit.role ("TANK", "HEALER", "DAMAGER"; "NONE" when
    -- unset) and, in a raid, unit.mainTank (the Main Tank assignment).
    -- secrets.role / secrets.mainTank make that answer a secret.
    -- How far a member is (#606; see ASSUMPTIONS): unit.distance yards,
    -- answered squared with checkedDistance true, outside an instance only;
    -- inside one, or with no unit.distance, 0 and false.
    -- unit.secrets.distance makes both secret.
    _G.UnitDistanceSquared = function(unit)
        local u = M.state.units[unit]
        if not u or u.distance == nil or M.state.inInstance then return 0, false end
        if M.state.unitsRestricted or (u.secrets and u.secrets.distance) then
            return M.secret(u.distance * u.distance), M.secret(true)
        end
        return u.distance * u.distance, true
    end
    _G.UnitGroupRolesAssigned = function(unit)
        local u = M.state.units[unit]
        if not u then return "NONE" end
        local role = u.role or "NONE"
        if M.state.unitsRestricted or (u.secrets and u.secrets.role) then return M.secret(role) end
        return role
    end
    _G.GetPartyAssignment = function(assignment, unit)
        local u = M.state.units[unit]
        if not u then return false end
        -- A raid assignment: outside a raid nobody has it.
        local inRaid = M.state.groupType == "raid" or M.state.raidSized
        local is = assignment == "MAINTANK" and inRaid and u.mainTank == true
        if M.state.unitsRestricted or (u.secrets and u.secrets.mainTank) then return M.secret(is) end
        return is
    end
    -- unit.secrets.offline / .hidden make that answer a secret (#256).
    _G.UnitIsConnected = restricted(function(unit)
        local u = M.state.units[unit]
        if u and u.secrets and u.secrets.offline then return M.secret(not u.offline) end
        return u ~= nil and not u.offline
    end)
    _G.UnitIsVisible = restricted(function(unit)
        local u = M.state.units[unit]
        if u and u.secrets and u.secrets.hidden then return M.secret(not u.hidden) end
        return u ~= nil and not u.hidden
    end)
    -- Everyone in your group, you included (0 when you're in none).
    _G.GetNumGroupMembers = function()
        if M.state.groupType == nil then return 0 end
        local n = 1
        for _ in pairs(M.state.groupMembers) do n = n + 1 end
        return n
    end
    -- Reagents (#41): state.items[itemId] = how many you carry. state.itemsSecret
    -- makes every count a secret, and specs remove the call for a client without it.
    local function itemCount(item)
        if M.state.itemsSecret then return M.secret(M.state.items[item] or 0) end
        return M.state.items[item] or 0
    end
    _G.GetItemCount = itemCount
    -- state.itemNames[itemId]: the client's name for an item (as GetItemNameByID gives it).
    _G.C_Item = { GetItemCount = itemCount,
        GetItemNameByID = function(item) return M.state.itemNames and M.state.itemNames[item] end }
    M.installWeaponApi()
    -- GetRaidRosterInfo(i) for raid slot i: name, rank, subgroup (unit.subgroup,
    -- 1 unless set), level, class, file name, zone, online, dead. A slot with
    -- no unit answers nothing. unit.secrets.subgroup makes the subgroup a
    -- secret; state.rosterSecret makes the whole answer one; specs remove the
    -- function for a client without it. The slot number is the raid unit's number, as in
    -- the game. Whether Forever behaves so is unconfirmed (#202).
    -- The rank, second (#497): 2 for the raid's leader (you, when
    -- state.isLeader; another, when state.leader names them, as
    -- UnitIsGroupLeader answers), 1 for an assistant (unit.assistant), 0 for
    -- the rest; unit.raidRank sets it outright (even to a value the game
    -- never gives), and unit.secrets.rank makes it a secret, as do
    -- state.isLeaderUnreadable for your own slot and state.leaderUnreadable
    -- for the others' (the pessimistic choice: when the game hides who
    -- leads, it hides the rank too). Unconfirmed on Forever (#528).
    _G.GetRaidRosterInfo = function(i)
        local u = M.state.units["raid" .. tostring(i)]
        if not u then return nil end
        if M.state.rosterSecret then return M.secret(u.name) end
        local subgroup = u.subgroup or 1
        if u.secrets and u.secrets.subgroup then subgroup = M.secret(subgroup) end
        local rank = u.raidRank
        if rank == nil then
            local leads = (u == M.state.units.player and M.state.isLeader == true)
                or (M.state.leader ~= nil and u.id == M.state.leader)
            rank = leads and 2 or u.assistant and 1 or 0
        end
        local mine = u == M.state.units.player
            or (M.state.units.player ~= nil and u.id ~= nil and u.id == M.state.units.player.id)
        if (u.secrets and u.secrets.rank) or (mine and M.state.isLeaderUnreadable)
            or (not mine and M.state.leaderUnreadable) then
            rank = M.secret(rank)
        end
        return u.name, rank, subgroup, 60, u.class, u.class, "Zone", not u.offline, u.dead == true
    end
    -- Passers-by (#39; see ASSUMPTIONS): unit.cantAssist, unit.inCombat.
    _G.UnitCanAssist = restricted(function(_, unit)
        local u = M.state.units[unit]
        local can = u ~= nil and not u.hostile and not u.cantAssist
        if u and u.secrets and u.secrets.canAssist then return M.secret(can) end
        return can
    end)
    _G.UnitAffectingCombat = restricted(function(unit)
        if unit == "player" then return M.state.inCombat == true end
        local u = M.state.units[unit]
        if u and u.secrets and u.secrets.combat then return M.secret(u.inCombat == true) end
        return u ~= nil and u.inCombat == true
    end)
    _G.UnitIsPVP = restricted(function(unit)
        if unit == "player" then return M.state.pvp == true end
        local u = M.state.units[unit]
        if u and u.secrets and u.secrets.pvp then return M.secret(u.pvp == true) end
        return u ~= nil and u.pvp == true
    end)
    -- Game settings. Unknown names return nil; nameplate settings are locked in combat.
    _G.C_CVar = {
        GetCVar = function(name) return M.state.cvars[name] end,
        GetCVarBool = function(name)
            local v = M.state.cvars[name]
            if v == nil then return nil end
            return v == "1"
        end,
        SetCVar = function(name, value)
            if M.state.inCombat and name:find("^nameplate") then error("can't change nameplates in combat") end
            if M.state.cvars[name] == nil then return false end
            M.state.cvars[name] = tostring(value)
            M.cvarWrites[#M.cvarWrites + 1] = name .. "=" .. tostring(value)
            return true
        end,
    }
    M.cvarWrites = {}
    M.errors = {}
    -- The calls that led here, as the game lists them: "<file>:<line>: in ..." (#642).
    _G.debugstack = function(level)
        return (debug.traceback("", (level or 1) + 1):gsub("^\nstack traceback:\n", ""):gsub("\t", ""))
    end
    _G.GetBuildInfo = function() return "1.60.1", "71619", "Dec 15 2026", 16001, "", " " end
    -- Blizzard's event registry: a click on an addon's chat link is its
    -- "SetItemRef" (docs/forever-facts.md). M.clickLink is that click.
    local callbacks = {}
    _G.EventRegistry = { RegisterCallback = function(_, event, fn, owner)
        callbacks[#callbacks + 1] = { event = event, fn = fn, owner = owner }
    end }
    M.clickLink = function(link)
        for _, callback in ipairs(callbacks) do
            if callback.event == "SetItemRef" then callback.fn(callback.owner, link, "", "LeftButton") end
        end
    end
    _G.geterrorhandler = function() return function(err) M.errors[#M.errors + 1] = err end end
    _G.C_AddOns = {
        GetAddOnMetadata = function(name, field)
            if name ~= M.ADDON_NAME then return nil end
            return (M.parseToc())[field]
        end,
    }
    -- Aura queries raise an error while auras are restricted, as on 12.1+.
    -- Harmful auras (#471): yours with isHarmful = true, a group member's
    -- unit.harmfulAuras (spell IDs).
    function M.harmfulAura(unit, index)
        if unit == "player" or M.state.units[unit] == M.state.units.player then
            local harmful = {}
            for _, a in ipairs(M.state.playerAuras) do
                if not isSecret(a) and a.isHarmful == true then harmful[#harmful + 1] = a end
            end
            return harmful[index]
        end
        local u = M.state.units[unit]
        local id = u and u.harmfulAuras and u.harmfulAuras[index]
        if id == nil then return nil end
        if M.state.unitsRestricted or (u.secrets and u.secrets.auras) then return M.secret({ spellId = id }) end
        return { spellId = id, isHelpful = false, isHarmful = true }
    end
    _G.C_UnitAuras = {
        GetAuraDataByIndex = function(unit, index, filter)
            -- The filter (#471; see ASSUMPTIONS): nil is "HELPFUL".
            if filter == nil then filter = "HELPFUL" end
            if filter ~= "HELPFUL" and filter ~= "HARMFUL" then
                error("GetAuraDataByIndex: a filter the simulated client doesn't know: " .. tostring(filter))
            end
            if M.state.aurasRestricted then error("aura data is restricted") end
            if filter == "HARMFUL" then return M.harmfulAura(unit, index) end
            -- (Your own raid slot, if a spec added one, is you.)
            if unit ~= "player" and M.state.units[unit] ~= M.state.units.player then
                -- Other players: spec.auras = { spellId, ... } (secret while units are restricted).
                local u = M.state.units[unit]
                if not (u and u.auras) then return nil end
                -- An aura whose time has run out is gone (unit.auraExpires, #42).
                local i, seen = 0, 0
                repeat
                    i = i + 1
                    if u.auras[i] == nil then return nil end
                    if not M.auraExpired(u, i) then seen = seen + 1 end
                until seen == index
                local id = u.auras[i]
                if M.state.unitsRestricted or (u.secrets and u.secrets.auras) then return M.secret({ spellId = id }) end
                -- spec.auraSources[i]: the unit token of who cast it, if the game says;
                -- false: the game names no caster. Unset: state.auraSourceDefault
                -- (wow.boot makes it "player", #256), or no caster.
                local source = u.auraSources and u.auraSources[i]
                if source == nil then source = M.state.auraSourceDefault end
                if source == false then source = nil end
                local aura = { spellId = id, isHelpful = true, sourceUnit = source }
                -- Its times (#42): unset stays nil; secret per unit.
                local duration = u.auraDurations and u.auraDurations[i]
                local expires = u.auraExpires and u.auraExpires[i]
                if u.secrets and u.secrets.auraTimes then
                    if duration ~= nil then duration = M.secret(duration) end
                    if expires ~= nil then expires = M.secret(expires) end
                end
                aura.duration, aura.expirationTime = duration, expires
                return aura
            end
            local helpful = {}
            for _, a in ipairs(M.state.playerAuras) do
                -- Your own buff whose time has come, when the spec asks for it (#44).
                local over = M.state.expirePlayerAuras and not isSecret(a) and type(a.expirationTime) == "number"
                    and not isSecret(a.expirationTime) and a.expirationTime > 0 and M.now >= a.expirationTime
                if a.isHelpful == true and not over then helpful[#helpful + 1] = a end
            end
            return helpful[index]
        end,
        GetAuraDataByAuraInstanceID = function(unit, id)
            if M.state.aurasRestricted then error("aura data is restricted") end
            if unit ~= "player" then return nil end
            local override = M.state.queryOverride and M.state.queryOverride[id]
            if override then return override end
            for _, a in ipairs(M.state.playerAuras) do
                if a.auraInstanceID == id then return a end
            end
        end,
    }

    -- The Settings panel and its taint (#555, see ASSUMPTIONS).
    M.settings.tainted = setmetatable({}, { __mode = "k" }) -- object -> what tainted it
    M.settings.taint = {} -- what the addon's code wrote, in order
    M.settings.made = setmetatable({}, { __mode = "k" }) -- the objects Blizzard's code made
    M.settings.forbidden = {} -- protected calls the panel's tainted runs made
    M.settings.secure = false
    M.settings.blizzard = {} -- Blizzard's own categories, listed before the addons'
    local function SettingsObject(fields)
        return M.settingsObject(fields)
    end
    local function CanvasCategory(panel, name, id, parent)
        return M.secureSettings(function()
            local layout = SettingsObject({ panel = panel })
            return SettingsObject({ panel = panel, name = name, parent = parent, layout = layout,
                GetID = function() return id end })
        end)
    end
    _G.Settings = {
        RegisterCanvasLayoutCategory = function(panel, name)
            return CanvasCategory(panel, name, 4242)
        end,
        RegisterAddOnCategory = function(category)
            M.settings.categories[#M.settings.categories + 1] = category
        end,
        RegisterCanvasLayoutSubcategory = function(parent, panel, name)
            local sub = CanvasCategory(panel, name, name, parent)
            M.settings.subcategories[#M.settings.subcategories + 1] = sub
            return sub
        end,
        -- Opening adopts the page into the Settings window and shows it, as
        -- the game does (#267, see ASSUMPTIONS): until then a page has no
        -- parent. The page's OnShow runs, as Show does in the game.
        OpenToCategory = function(id)
            M.settings.opened = id
            local target
            for _, c in ipairs(M.settings.categories) do
                if c:GetID() == id then target = c end
            end
            for _, c in ipairs(M.settings.subcategories) do
                if c:GetID() == id then target = c end
            end
            local page = target and target.panel
            if not page then return end
            M.settings.window = M.settings.window or M.newFrame("Frame", "SettingsPanel")
            M.settings.window.shown = true
            if M.settings.page and M.settings.page ~= page then M.settings.page.shown = false end
            local wasVisible = page:IsVisible()
            page.parent = M.settings.window
            page.shown = true
            M.settings.page = page
            -- OnShow runs only when the page goes from hidden to visible.
            if not wasVisible and page.scripts.OnShow then page.scripts.OnShow(page) end
        end,
    }
    _G.CreateSettingsListSectionHeaderInitializer = nil
    -- Blizzard's Social page (Social.lua in the UI source): a button and the
    -- Discord button, which makes a protected call when it is drawn.
    M.settings.social = M.secureSettings(function()
        local layout = M.verticalLayout()
        local reset = M.settingsInitializer({ name = "Reset Chat Positions" })
        reset:AddSearchTags("Reset Chat Positions", "Reset")
        layout:AddInitializer(reset)
        local discord = M.settingsInitializer({ name = "Discord" }, "IsUserOAuthed()")
        discord:AddSearchTags("Enable Discord Functionality", "Sign in with Discord")
        layout:AddInitializer(discord)
        return SettingsObject({ name = "Social", layout = layout, GetID = function() return "Social" end })
    end)
    M.settings.blizzard[1] = M.settings.social
    -- The addon drop-down under the minimap. state.noCompartment: this client has none.
    M.compartment = {}
    _G.AddonCompartmentFrame = {
        RegisterAddon = function(_, info) M.compartment[#M.compartment + 1] = info end,
    }
end

------------------------------------------------------------------------
-- Loading the addon
------------------------------------------------------------------------

function M.readFile(path)
    local f = assert(io.open(M.ROOT .. path, "rb"))
    local data = f:read("*a")
    f:close()
    return data
end

-- Parses the TOC: returns metadata table and the ordered file list.
function M.parseToc()
    local meta, files = {}, {}
    for line in M.readFile(M.ADDON_NAME .. ".toc"):gmatch("[^\r\n]+") do
        local key, value = line:match("^##%s*([%w%-_]+)%s*:%s*(.-)%s*$")
        if key then
            meta[key] = value
        elseif not line:match("^#") and line:match("%S") then
            files[#files + 1] = (line:gsub("\\", "/"):gsub("^%s+", ""):gsub("%s+$", ""))
        end
    end
    return meta, files
end

function M.load()
    local ns = {}
    local _, files = M.parseToc()
    for _, file in ipairs(files) do
        -- Named as the game names them, so errors and stacks read as in the game (#642).
        local chunk = assert(loadstring(M.readFile(file), "@Interface/AddOns/" .. M.ADDON_NAME .. "/" .. file))
        chunk(M.ADDON_NAME, ns)
        -- opts.buffTable (see M.boot): a table to use in place of the
        -- generated BuffTable.lua, e.g. one whose IDs differ from Classic's (#209).
        if file == "BuffTable.lua" and M.buffTableOverride then ns.BuffTable = M.buffTableOverride end
    end
    return ns
end

-- Buff mode's turn-on triggers, which boot switches off for most specs.
M.TURN_ON_TRIGGERS = { "autoOnJoin", "autoOnDeath", "autoOnBuffed", "autoOnMissing", "autoOnCampfire" }

-- The Settings panel's taint (#555, see ASSUMPTIONS) -------------------

-- Records that the addon's code changed object, unless Blizzard's own code is
-- running (M.secureSettings). The first write names what tainted it.
function M.taintSettings(object, what)
    if M.settings.secure or M.settings.tainted[object] then return end
    M.settings.tainted[object] = what
    M.settings.taint[#M.settings.taint + 1] = what
end

-- fn's result, made and run as Blizzard's own secure code.
function M.secureSettings(fn)
    local was = M.settings.secure
    M.settings.secure = true
    local ok, result = pcall(fn)
    M.settings.secure = was
    if not ok then error(result, 0) end
    return result
end

-- One of Blizzard's settings objects, with fields (its methods too). A write
-- to a field from the addon's code taints it.
function M.settingsObject(fields)
    local store = fields or {}
    local object = {}
    setmetatable(object, {
        __index = store,
        __newindex = function(_, key, value)
            M.taintSettings(object, "a write to a settings object's " .. tostring(key))
            store[key] = value
        end,
    })
    if M.settings.secure then M.settings.made[object] = true end
    return object
end

-- A vertical page's layout: its list of rows (initializers).
function M.verticalLayout()
    local list = {}
    return M.settingsObject({
        vertical = true,
        initializers = list,
        AddInitializer = function(self, init)
            M.taintSettings(self, "AddInitializer on a vertical page's layout")
            list[#list + 1] = init
            return init
        end,
    })
end

-- A row of a vertical page, made by Blizzard's code (Settings.CreateElementInitializer),
-- holding data. protected: the protected call it makes when it is drawn.
function M.settingsInitializer(data, protected)
    return M.secureSettings(function()
        return M.settingsObject({
            data = data,
            protected = protected,
            AddSearchTags = function(self, ...)
                M.taintSettings(self, "AddSearchTags on a settings row")
                local tags = self.searchTags
                if not tags then
                    tags = {}
                    self.searchTags = tags
                end
                for i = 1, select("#", ...) do
                    local tag = select(i, ...)
                    if type(tag) == "string" and tag ~= "" then tags[#tags + 1] = tag:upper() end
                end
            end,
        })
    end)
end

-- The vertical pages' API, where the client has it (state.settingsSearch).
function M.addSettingsSearch()
    M.settings.vertical = {}
    _G.Settings.RegisterVerticalLayoutSubcategory = function(parent, name)
        local sub = M.secureSettings(function()
            return M.settingsObject({ name = name, parent = parent, layout = M.verticalLayout(),
                GetID = function() return name end })
        end)
        M.settings.subcategories[#M.settings.subcategories + 1] = sub
        M.settings.vertical[#M.settings.vertical + 1] = sub
        return sub, sub.layout
    end
    -- Blizzard's function builds the heading's data in its caller's run, so
    -- called from the addon's code that data is tainted.
    _G.CreateSettingsListSectionHeaderInitializer = function(name, tooltip)
        local data = { name = name, tooltip = tooltip }
        M.taintSettings(data, "a heading's data built by the addon's code")
        return M.settingsInitializer(data)
    end
end

-- Draws rows as the panel's list does, in a run tainted by taint (or clean):
-- each row's text, and its protected call, which a tainted run can't make.
-- Returns the rows' text and what tainted the run.
local function DrawSettingsRows(rows, taint)
    local shown = {}
    for _, init in ipairs(rows) do
        taint = taint or M.settings.tainted[init] or M.settings.tainted[init.data]
        shown[#shown + 1] = init.data.name
        if init.protected then
            if taint then
                M.settings.forbidden[#M.settings.forbidden + 1] = { call = init.protected, taint = taint }
                M.fire("ADDON_ACTION_FORBIDDEN", M.ADDON_NAME, init.protected)
            else
                M.settings.protectedCalls = (M.settings.protectedCalls or 0) + 1
            end
        end
    end
    return shown, taint
end

-- Every category the panel lists: Blizzard's, then the addon's.
local function AllSettingsCategories()
    local all = {}
    for _, list in ipairs({ M.settings.blizzard, M.settings.categories, M.settings.subcategories }) do
        for _, c in ipairs(list) do all[#all + 1] = c end
    end
    return all
end

-- The player types text into the panel's search box (SettingsPanel's
-- OnSearchTextChanged): every vertical page's rows are read and matched by
-- their search tags (any word, plain, any case), then the matches are drawn.
-- Returns the matching rows' text and what tainted the run (nil: clean).
function M.searchSettings(text)
    local words = { text:upper() }
    for word in text:upper():gmatch("[^, ]+") do words[#words + 1] = word end
    local taint, found = nil, {}
    local function Read(object)
        if object ~= nil then taint = taint or M.settings.tainted[object] end
    end
    M.secureSettings(function()
        for _, category in ipairs(AllSettingsCategories()) do
            Read(category)
            local layout = category.layout
            Read(layout)
            if layout and layout.vertical then
                for _, init in ipairs(layout.initializers) do
                    Read(init)
                    if not M.settings.made[init] then taint = taint or "a row the addon's code made" end
                    local matched = false
                    for _, tag in ipairs(init.searchTags or {}) do
                        for _, word in ipairs(words) do
                            if not matched and tag:find(word, 1, true) then matched = true end
                        end
                    end
                    if matched then found[#found + 1] = init end
                end
            end
        end
    end)
    return DrawSettingsRows(found, taint)
end

-- The player picks a category in the panel's list (SettingsPanel's
-- DisplayCategory): a vertical page's rows are drawn; a canvas page is our
-- frame, which reads nothing of Blizzard's. Returns the rows' text and what
-- tainted the run.
function M.showSettingsCategory(category)
    local taint = M.settings.tainted[category]
    local layout = category.layout
    taint = taint or (layout and M.settings.tainted[layout])
    if not (layout and layout.vertical) then return {}, taint end
    return DrawSettingsRows(layout.initializers, taint)
end

-- Fresh client, addon loaded, logged in and past the login grace period.
-- opts.db: saved variables to start with. opts.noGrace: stop after login.
-- opts.autoBuffMode: keep buff mode's turn-on triggers at their defaults (see below).
-- opts.buffDefaults: keep who gets Wisdom, Might and Thorns at their defaults (#219, see below).
-- opts.newInstall: a first install stays on #408's rules by place ("new"), not pending (see below).
-- opts.settingsClosed: keep the settings pages unopened, as in the game until
-- the player opens them (#267, see below).
-- opts.buffSelf: keep buff mode offering your own copy of your buffs (#198).
-- opts.walkthrough: keep a first install's walkthrough (see below).
-- opts.defaultLevel: the level of a player with no unit.level (60; false for
-- none, #459, see below).
-- opts.afterLoad: called with the addon's namespace once its files are
-- loaded, before its saved settings are (a spec for a later release changes
-- the code here, such as the walkthrough's steps and version, #169).
function M.boot(opts)
    opts = opts or {}
    M.reset()
    -- Every player is level 60 unless a spec says otherwise (#459): the rank
    -- rule then allows every rank, as specs written before it expect. A
    -- spec of levels sets unit.level, or opts.defaultLevel (false: none, so
    -- UnitLevel answers nil and the server takes level 1).
    if opts.defaultLevel ~= false then M.state.defaultLevel = opts.defaultLevel or 60 end
    -- A group member's buff with no caster set reads as yours (#256): the
    -- game names a group member's caster, and most specs put up a buff to
    -- say "they have yours". A caster the game doesn't name now means someone
    -- outside the group, whose buff buff mode recasts over, so specs say so
    -- with auraSources[i] = false, or opts.unnamedCasters for every buff.
    if not opts.unnamedCasters then M.state.auraSourceDefault = "player" end
    if opts.before then opts.before(M.state) end
    if M.state.settingsSearch ~= false then M.addSettingsSearch() end
    -- Which turn-on triggers the given settings set, read before loading
    -- fills in every default (see below).
    local triggersGiven = {}
    local givenBuffBack = type(opts.db) == "table" and type(opts.db.buffBack) == "table" and opts.db.buffBack
    if givenBuffBack then
        for _, field in ipairs(M.TURN_ON_TRIGGERS) do triggersGiven[field] = givenBuffBack[field] end
    end
    local walkthroughGiven = type(opts.db) == "table" and opts.db.walkthrough or nil
    -- Settings given without a schemaVersion are a spec's current settings,
    -- written before #508's migration 9 reset weapon buffs once: their
    -- weapon fields are put back after loading. A spec that gives a
    -- schemaVersion gets the real migration (spec/percharacter_spec.lua).
    local weaponsGiven = {}
    local current = not (type(opts.db) == "table" and opts.db.schemaVersion ~= nil) -- read before loading sets it
    if givenBuffBack and current then
        for _, field in ipairs({ "weaponBuffs", "weaponMain", "weaponOff", "weaponMainImbue", "weaponOffImbue" }) do
            weaponsGiven[field] = givenBuffBack[field]
        end
    end
    _G.FriendlyForeverDB = opts.db
    M.buffTableOverride = opts.buffTable
    local ns = M.load()
    if opts.afterLoad then opts.afterLoad(ns) end
    ns.Messages.random = function() return 1 end
    ns.Flavour.random = function() return 1 end
    -- Buff mode also buffs you (#198). Specs written before that count the
    -- group's casts only, so they start with it off; opts.buffSelf keeps it.
    if not opts.buffSelf then ns.GroupBuffs.SELF_ORDER = "off" end
    -- A guild hello waits the shortest random extra (GuildHellos.STAGGER_MIN,
    -- #38), so specs know when it goes; opts.randomStagger keeps it random.
    if not opts.randomStagger then ns.GuildHellos.random = function() return 0 end end
    -- Guild check-ins and line reports (#496) are addon messages on the guild
    -- route, which specs written before them count: they stay unsent unless
    -- opts.guildSync.
    if not opts.guildSync then
        ns.GuildLead.CheckIn = function() return false end
        ns.GuildLead.ReportLine = function() return false end
    end
    -- So is the HELLO each copy says to its group (#641), on the group's
    -- route, and the hourly check for a newer version leaves a timer waiting:
    -- neither starts unless opts.updates.
    if not opts.updates then
        ns.Updates.OnLogin, ns.Updates.OnGroupRosterUpdate = noop, noop
    end
    -- Each new character sees the walkthrough's step about its own settings
    -- once (#508), which specs don't want at every boot, the walkthrough's
    -- own included: unless opts.welcome, it counts as seen.
    -- spec/percharacter_spec.lua covers it.
    if not opts.welcome then ns.Profiles.NeedsWelcome = function() return false end end
    M.fire("ADDON_LOADED", M.ADDON_NAME)
    for field, value in pairs(weaponsGiven) do ns.db.buffBack[field] = value end
    -- Buff mode's turn-on triggers are on by default (#29), and would lend
    -- a key whenever a spec joins a group or a stranger buffs you. Most specs
    -- check buff back and buffing with buff mode as you leave it, so they
    -- start with the triggers off unless opts.db sets them. spec/
    -- buffmodeauto_spec.lua covers the triggers (opts.autoBuffMode keeps them).
    if not opts.autoBuffMode then
        for _, field in ipairs(M.TURN_ON_TRIGGERS) do
            if triggersGiven[field] == nil then ns.db.buffBack[field] = false end
        end
    end
    -- A first install starts on #408's rules by place ("new"), which most
    -- specs, written against 1.3.3's rules, don't expect: they start pending
    -- (1.3.3's rules) unless the given settings choose. spec/buffplaces_spec.lua
    -- and spec/buffstab_spec.lua cover a first install (opts.newInstall keeps it).
    if not opts.newInstall and not (givenBuffBack and givenBuffBack.whoChoice ~= nil) then
        ns.db.buffBack.whoChoice = "pending"
    end
    -- Wisdom, Might and Thorns start on class and tank rules (#219), which
    -- would leave a spec's rogue or priest out of a buff it is checking for
    -- another reason. Most specs start them at Everyone unless opts.db sets
    -- them; spec/buffrules_spec.lua covers the defaults (opts.buffDefaults).
    if not opts.buffDefaults then
        local given = type(opts.db) == "table" and type(opts.db.buffBack) == "table"
            and type(opts.db.buffBack.whoGets) == "table" and opts.db.buffBack.whoGets or {}
        for _, key in ipairs({ "wisdom", "might", "thorns" }) do
            if given[key] == nil then ns.db.buffBack.whoGets[key] = { rule = "all" } end
        end
    end
    -- Most specs check behaviour, not wording, and were written against the
    -- casual lines: types still on the shipped defaults use those (fixed
    -- text). spec/flavour_spec.lua covers the shipped lines. opts.shippedLines
    -- keeps them.
    if not opts.shippedLines then
        for _, msgType in ipairs(ns.Config.TYPES) do
            local msgs, shipped = ns.db[msgType].messages, ns.DefaultMessages[msgType]
            local untouched = #msgs == #shipped
            for i = 1, #shipped do untouched = untouched and msgs[i] == shipped[i] end
            if untouched then
                local casual = {}
                for i, line in ipairs(ns.CasualMessages[msgType]) do casual[i] = line end
                ns.db[msgType].messages = casual
            end
        end
    end
    -- The walkthrough (#47) opens at login until it's finished or skipped,
    -- and a first install (no saved settings) is off until then, which most
    -- specs don't want. Unless opts.walkthrough, or the given settings set
    -- them, it starts as finished, and a first install as switched on.
    -- spec/walkthrough_spec.lua covers the walkthrough.
    if not opts.walkthrough then
        if walkthroughGiven == nil then
            ns.db.walkthrough = { seen = ns.Config.WALKTHROUGH_VERSION, firstRun = false }
        end
        if opts.db == nil then
            ns.db.enabled = true
            ns.RefreshEvents() -- as switching it on does
        end
    end
    -- Settings given without a schemaVersion (or none) are the spec's current
    -- settings, with the defaults above: each new character copies them
    -- (#508's seed), as it would the account's settings in game.
    if current then ns.db.characterSeed = { settings = ns.Config.CharacterPart(ns.db.buffBack) } end
    M.fire("PLAYER_ENTERING_WORLD", true, false)
    if not opts.noGrace then M.advance(ns.Announcer.LOGIN_GRACE) end
    -- A page nobody has opened has no parent and, parentless, counts as
    -- visible (#267), but the addon fills only pages the player is looking
    -- at. Most specs check what the settings show, so they start with every
    -- page adopted by the Settings window, as when it's open. Pass
    -- opts.settingsClosed for the game's state before the first open.
    if not opts.settingsClosed then
        M.adoptSettingsPages()
        ns.Options.Refresh()
    end
    return ns
end

-- Every page the addon registered, put in the Settings window and shown
-- (the game shows only one at a time: Settings.OpenToCategory does that).
function M.adoptSettingsPages()
    M.settings.window = M.settings.window or M.newFrame("Frame", "SettingsPanel")
    M.settings.window.shown = true
    local function adopt(entry)
        if entry.panel then
            entry.panel.parent = M.settings.window
            entry.panel.shown = true
        end
    end
    for _, c in ipairs(M.settings.categories) do adopt(c) end
    for _, c in ipairs(M.settings.subcategories) do adopt(c) end
end

------------------------------------------------------------------------
-- Event helpers
------------------------------------------------------------------------

-- Put players in your group the way the game does: in party1..4 (or
-- raid1..40) slots, with UnitName returning first name and surname apart.
-- names are full names ("Sorum-Md"). groupType: "party", "raid", "instance".
-- raidSized: an instance group in raid slots, as battlegrounds are.
function M.setGroup(groupType, names, raidSized, opts)
    for token in pairs(M.state.units) do
        if token:find("^party%d") or token:find("^raid%d") then M.state.units[token] = nil end
    end
    M.state.groupType = groupType
    M.state.raidSized = raidSized == true
    M.state.groupMembers = {}
    local prefix = (groupType == "raid" or M.state.raidSized) and "raid" or "party"
    local count = 0
    for i, full in ipairs(names or {}) do
        local first, last = full:match("^([^%-]+)%-(.+)$")
        M.state.groupMembers[full] = true
        M.addUnit(prefix .. i, { name = first or full, surname = last, id = full })
        count = i
    end
    -- In a raid you are one of the raidN units too (#255), the same unit table
    -- as "player", so a spec sets your subgroup with state.units.player.subgroup
    -- (1 unless set). opts.noPlayer leaves the slot out. Party units never
    -- include you.
    -- A full raid of 40 has no slot left for you.
    if prefix == "raid" and M.state.groupType ~= nil and count < 40 and not (opts and opts.noPlayer) then
        M.state.units["raid" .. (count + 1)] = M.state.units.player
    end
end

-- Move to another map (a uiMapID, or nil for one that can't be read), as
-- walking through a city gate does. opts.silent: no zone event.
M.CAPITAL = { stormwind = 1453, orgrimmar = 1454, ironforge = 1455, thunderBluff = 1456,
    darnassus = 1457, undercity = 1458 }
M.ELWYNN = 1429
function M.setMap(id, opts)
    M.state.mapId = id
    if not (opts and opts.silent) then M.fire("ZONE_CHANGED_NEW_AREA") end
end

-- A group member reaches level (#273): their level changes, then UNIT_LEVEL
-- fires for their unit token, as assumed above.
function M.levelUp(token, level)
    local u = assert(M.state.units[token], "no unit " .. tostring(token))
    u.level = level
    M.fire("UNIT_LEVEL", token)
end

-- Chat from another player (#40): CHAT_MSG_WHISPER, CHAT_MSG_SAY or
-- CHAT_MSG_PARTY (CHAT_MSG_PARTY_LEADER from the party's leader), with the
-- game's argument list (text, sender, language, channel, the sender again,
-- flags, zone channel, channel index, channel name, language ID, line ID,
-- GUID, ...). The sender is given as the spec passes it: "First-Surname" is
-- the game's form (ASSUMPTIONS, "Chat from players"). Either may be a secret.
local chatLine = 0
local function playerChat(event, text, sender)
    chatLine = chatLine + 1
    M.fire(event, text, sender, "Common", "", sender, "", 0, 0, "", 7, chatLine, "Player-1-0000" .. chatLine, 0,
        false, false, false, false)
end
function M.whisper(text, sender) playerChat("CHAT_MSG_WHISPER", text, sender) end
-- A guildmate's line in guild chat (#496): CHAT_MSG_GUILD, text and sender first.
function M.guildChat(text, sender) playerChat("CHAT_MSG_GUILD", text, sender) end
function M.say(text, sender) playerChat("CHAT_MSG_SAY", text, sender) end
function M.party(text, sender, leader)
    playerChat(leader and "CHAT_MSG_PARTY_LEADER" or "CHAT_MSG_PARTY", text, sender)
end

function M.systemMessage(text)
    M.fire("CHAT_MSG_SYSTEM", text)
end

-- Whether a group member's aura i has run out (#42): its expiry time,
-- on the GetTime() clock, has come. 0 or unset never runs out.
function M.auraExpired(u, i)
    local expires = u.auraExpires and u.auraExpires[i]
    return type(expires) == "number" and expires > 0 and M.now >= expires
end

-- Put a buff on a group member (#42): spellId, cast by sourceUnit (or
-- nobody the game names), lasting duration seconds from now (default 3600,
-- a Forever Blessing), so expiring at M.now + duration. A buff of the same
-- spell is replaced, as a recast refreshes it.
function M.wearBuff(token, spellId, opts)
    opts = opts or {}
    local u = assert(M.state.units[token], "no unit " .. tostring(token))
    u.auras, u.auraSources = u.auras or {}, u.auraSources or {}
    u.auraDurations, u.auraExpires = u.auraDurations or {}, u.auraExpires or {}
    local i = #u.auras + 1
    for j, id in ipairs(u.auras) do
        if id == spellId then i = j break end
    end
    local duration = opts.duration or 3600
    u.auras[i] = spellId
    u.auraSources[i] = opts.source
    u.auraDurations[i] = duration
    u.auraExpires[i] = duration > 0 and M.now + duration or 0
end

-- The party or raid token of a unit table, or nil (for specs that hold the unit).
function M.tokenFor(u)
    for token, v in pairs(M.state.units) do
        if v == u and (token:find("^party%d") or token:find("^raid%d")) then return token end
    end
end

local nextAuraId = 1
-- Default aura length, like a real buff just cast. Pass duration = 0 and
-- expirationTime = 0 for an aura with no duration.
M.AURA_DURATION = 1800
-- aura fields override the defaults of a helpful buff cast by a player.
function M.gainBuff(aura)
    aura = aura or {}
    local full = { isHelpful = true, isFromPlayerOrPlayerPet = true, auraInstanceID = nextAuraId }
    nextAuraId = nextAuraId + 1
    full.duration, full.expirationTime = M.AURA_DURATION, M.now + M.AURA_DURATION
    for k, v in pairs(aura) do full[k] = v end
    M.state.playerAuras[#M.state.playerAuras + 1] = full
    M.fire("UNIT_AURA", "player", { addedAuras = { full } })
    return full
end

function M.gainBuffs(auras)
    local list = {}
    for i, aura in ipairs(auras) do
        local full = { isHelpful = true, isFromPlayerOrPlayerPet = true, auraInstanceID = nextAuraId }
        nextAuraId = nextAuraId + 1
        full.duration, full.expirationTime = M.AURA_DURATION, M.now + M.AURA_DURATION
        for k, v in pairs(aura) do full[k] = v end
        list[i] = full
        M.state.playerAuras[#M.state.playerAuras + 1] = full
    end
    M.fire("UNIT_AURA", "player", { addedAuras = list })
end

------------------------------------------------------------------------
-- Water (#136; see ASSUMPTIONS)
------------------------------------------------------------------------

-- The mirror timer slot the breath bar is in (#136, see ASSUMPTIONS).
M.BREATH_TIMER_SLOT = 2
-- Seconds your breath bar takes to refill once you surface (from empty or
-- not: kept simple), before the game hides it with MIRROR_TIMER_STOP.
M.BREATH_REFILL_SECONDS = 10
local breathRun = 0 -- which dive's refill is running, so an older one's stop is dropped

-- Swim on the surface (no breath bar).
function M.swim()
    M.state.swimming = true
end

-- Dive: you're underwater, swimming, and your breath bar starts draining.
function M.dive()
    M.state.swimming, M.state.submerged = true, true
    if M.state.breath ~= "draining" then
        breathRun = breathRun + 1
        local fresh = M.state.breath == nil
        M.state.breath = "draining"
        -- A bar already refilling turns round without a new START.
        if fresh then M.fire("MIRROR_TIMER_START", "BREATH", 180000, 180000, -1, 0, "Breath") end
    end
end

-- Come up to the surface: still swimming; the breath bar refills, then goes.
function M.surface()
    M.state.submerged = false
    if M.state.breath ~= "draining" then return end
    M.state.breath = "refilling"
    breathRun = breathRun + 1
    local run = breathRun
    M.timers[#M.timers + 1] = { at = M.now + M.BREATH_REFILL_SECONDS, game = true, fn = function()
        if breathRun ~= run or M.state.breath ~= "refilling" then return end
        M.state.breath = nil
        M.state.breathStoppedAt = M.now
        M.fire("MIRROR_TIMER_STOP", "BREATH")
    end }
end

-- Climb out onto dry land (from the surface or underwater: a bar that was
-- draining refills as above).
function M.leaveWater()
    M.surface()
    M.state.swimming = false
end

-- Whether the client's own state says you're in the water (for specs'
-- invariants): swimming, underwater or with a breath bar showing.
function M.inWater()
    return M.state.swimming == true or M.state.submerged == true or M.state.breath ~= nil
end

-- Zone into a dungeon: inInstance, with this instance ID and name (either
-- may be nil). Fires PLAYER_ENTERING_WORLD, as a loading screen does.
-- kind: IsInInstance's second answer ("party" by default; "raid", "arena").
function M.enterDungeon(id, name, kind)
    M.state.inInstance, M.state.instanceType = true, kind or "party"
    M.state.instanceId, M.state.instanceName = id, name
    M.fire("PLAYER_ENTERING_WORLD", false, false)
end

function M.enterRaid(id, name)
    M.enterDungeon(id, name, "raid")
end

-- A group member somewhere else (#256): in another zone, or outside the
-- instance you're in. The game doesn't show them (UnitIsVisible false) and
-- can't check their range. Zoning fires no event the addon can rely on, so
-- these fire none; zoneIn brings them back in sight and range.
function M.zoneOut(token)
    local u = M.state.units[token]
    u.hidden, u.rangeUnknown = true, true
end

function M.zoneIn(token)
    local u = M.state.units[token]
    u.hidden, u.rangeUnknown = nil, nil
end

function M.leaveDungeon()
    M.state.inInstance, M.state.instanceType, M.state.instanceId, M.state.instanceName = false, nil, nil, nil
    M.fire("PLAYER_ENTERING_WORLD", false, false)
end

------------------------------------------------------------------------
-- Battlegrounds (see ASSUMPTIONS)
------------------------------------------------------------------------

M.PREPARATION_ID = 44521

-- The newer client's START_TIMER types instead of TIMER_TYPE_PVP.
function M.useStartTimerEnum()
    _G.TIMER_TYPE_PVP = nil
    _G.Enum.StartTimerType = { PvPBeginTimer = 0, ChallengeModeCountdown = 1, PlayerCountdown = 2 }
end

local function PvPTimerType()
    if _G.Enum and _G.Enum.StartTimerType then return _G.Enum.StartTimerType.PvPBeginTimer end
    return _G.TIMER_TYPE_PVP
end

-- START_TIMER: timerType (default the battle's), seconds left, total.
function M.startTimer(seconds, timerType)
    M.fire("START_TIMER", timerType or PvPTimerType(), seconds, 120)
end

function M.loseBuff(spellId)
    for i = #M.state.playerAuras, 1, -1 do
        local aura = M.state.playerAuras[i]
        if aura.spellId == spellId then
            table.remove(M.state.playerAuras, i)
            M.fire("UNIT_AURA", "player", { removedAuraInstanceIDs = { aura.auraInstanceID } })
        end
    end
end

-- Zone into a battleground before its gates open, in a raid-sized instance
-- group with names. opts.preparation (default true): you wear the Preparation
-- aura. opts.timer: START_TIMER says this many seconds to the gates. The
-- group arrives first, while the loading screen is up (the phase can't be
-- read yet); opts.rosterLast sends it last. The aura is already on you at
-- PLAYER_ENTERING_WORLD, with no UNIT_AURA for it; opts.auraLate adds it
-- after, with one.
function M.enterBattleground(names, opts)
    opts = opts or {}
    M.state.inInstance, M.state.instanceType = true, "pvp"
    M.state.bgWinner = nil
    M.setGroup("instance", names or {}, true)
    if not opts.rosterLast then M.fire("GROUP_ROSTER_UPDATE") end
    local aura = opts.preparation ~= false
    if aura and not opts.auraLate then
        M.state.playerAuras[#M.state.playerAuras + 1] = { isHelpful = true, spellId = M.PREPARATION_ID,
            name = "Preparation", auraInstanceID = 990000 + #M.state.playerAuras, duration = 120,
            expirationTime = M.now + 120 }
    end
    M.fire("PLAYER_ENTERING_WORLD", false, false)
    M.fire("ZONE_CHANGED_NEW_AREA")
    if aura and opts.auraLate then M.gainBuff({ spellId = M.PREPARATION_ID, name = "Preparation" }) end
    if opts.timer then M.startTimer(opts.timer) end
    if opts.rosterLast then M.fire("GROUP_ROSTER_UPDATE") end
end

-- A /reload (or, with login, a relog) where you are, as PLAYER_ENTERING_WORLD
-- says it: the game's state (auras, group, instance) stays. The battleground
-- phase is read afresh on every PLAYER_ENTERING_WORLD, as after a real reload.
function M.reloadInPlace(login, opts)
    -- A real reload throws away the Lua state, and every pending C_Timer
    -- callback of the addon with it (#296). The game's own timers stay.
    -- opts.keepTimers: leave them, for a chaos step that reloads over and over
    -- and keeps the addon's state, whose "timer scheduled" flags a real reload
    -- clears with the timers; dropping only the timers would wedge those loops.
    if not (opts and opts.keepTimers) then
        local kept = {}
        for _, t in ipairs(M.timers) do
            if t.game then kept[#kept + 1] = t end
        end
        M.timers = kept
    end
    M.fire("PLAYER_ENTERING_WORLD", login == true, login ~= true)
end

-- The gates open: the Preparation aura goes (the timer has run out).
function M.openGates()
    M.loseBuff(M.PREPARATION_ID)
end

function M.die()
    M.state.units.player.dead = true
    -- A meal and Well Fed end (#544; unconfirmed, the issue's research).
    M.interruptMeal()
    for id in pairs(M.WELL_FED) do M.loseBuff(id) end
    M.fire("PLAYER_DEAD")
end

-- Back to life: at the spirit healer (PLAYER_UNGHOST after release) or where
-- you fell (PLAYER_ALIVE), with a Preparation aura either way (pessimistic).
function M.resurrect(atSpiritHealer)
    M.state.units.player.dead = false
    M.fire(atSpiritHealer and "PLAYER_UNGHOST" or "PLAYER_ALIVE")
    M.gainBuff({ spellId = M.PREPARATION_ID, name = "Preparation" })
end

-- A group member dies (#599): UNIT_HEALTH fires for their slot.
-- opts.ghost: already released.
function M.killUnit(token, opts)
    local u = M.state.units[token]
    u.dead, u.ghost = true, (opts and opts.ghost) or nil
    M.fire("UNIT_HEALTH", token)
end

-- They release their spirit (#599): a ghost now, still dead.
function M.releaseSpirit(token)
    M.state.units[token].ghost = true
    M.fire("UNIT_HEALTH", token)
end

-- They accept a resurrection (#599): alive, nothing on its way.
function M.acceptResurrect(token)
    local u = M.state.units[token]
    u.dead, u.ghost, u.incomingRez = false, nil, nil
    M.fire("INCOMING_RESURRECT_CHANGED", token)
    M.fire("UNIT_HEALTH", token)
end

-- They decline it, or it times out (#599): still dead, nothing on its way.
function M.declineResurrect(token)
    M.state.units[token].incomingRez = nil
    M.fire("INCOMING_RESURRECT_CHANGED", token)
end

function M.endBattleground(winner)
    M.state.bgWinner = winner or 0
    M.fire("UPDATE_BATTLEFIELD_STATUS", 1)
end

function M.leaveBattleground()
    M.state.inInstance, M.state.instanceType, M.state.bgWinner = false, nil, nil
    M.state.units.player.dead = false
    M.loseBuff(M.PREPARATION_ID)
    M.setGroup(nil, {})
    M.fire("PLAYER_ENTERING_WORLD", false, false)
    M.fire("ZONE_CHANGED_NEW_AREA")
    M.fire("GROUP_ROSTER_UPDATE")
end

function M.sentTo(channel)
    local out = {}
    for _, s in ipairs(M.sent) do
        if s.channel == channel then out[#out + 1] = s.text end
    end
    return out
end

------------------------------------------------------------------------
-- Several clients (#32)
------------------------------------------------------------------------

-- Each client is a whole simulated game running its own copy of the addon.
-- One is live at a time: M.use(client) puts its globals and simulator state
-- in place, saving the one that was live. A network (M.network) carries
-- what each client's addon sends to the others.

local live -- the live client, or nil before the first M.newClient

local function capture()
    local G, fields = {}, {}
    for k, v in pairs(_G) do G[k] = v end
    for k, v in pairs(M) do
        if type(v) ~= "function" then fields[k] = v end
    end
    return { G = G, fields = fields }
end

local function restore(snap)
    for k in pairs(_G) do
        if snap.G[k] == nil then _G[k] = nil end
    end
    for k, v in pairs(snap.G) do _G[k] = v end
    for k, v in pairs(M) do
        if type(v) ~= "function" and snap.fields[k] == nil then M[k] = nil end
    end
    for k, v in pairs(snap.fields) do M[k] = v end
end

function M.use(client)
    if live == client then return end
    if live then live.snap = capture() end
    restore(client.snap)
    live = client
end

-- A new client, booted like M.boot(opts) and left live, whose player is
-- opts.name and opts.surname. Returns { ns, full = "Name-Surname" }.
function M.newClient(opts)
    if live then live.snap = capture() end
    local bootOpts = {}
    for k, v in pairs(opts) do bootOpts[k] = v end
    local full = opts.name .. "-" .. opts.surname
    bootOpts.before = function(state)
        M.addUnit("player", { name = opts.name, surname = opts.surname, id = full })
        if opts.before then opts.before(state) end
    end
    local client = { full = full, name = opts.name, surname = opts.surname }
    client.ns = M.boot(bootOpts)
    live = client
    return client
end

-- How CHAT_MSG_ADDON names the sender: state.addonSenderForm "hyphen"
-- ("Nikki-Shifts", default) or "space" ("Nikki Shifts"), on the receiving
-- client.
local function senderName(sender)
    if M.state.addonSenderForm == "space" then return sender.name .. " " .. sender.surname end
    return sender.full
end

-- Whether the live client receives a message on a group route sent by
-- `sender`: it must be in that group (with the sender in it) or the guild.
local function receives(route, sender)
    if not routeOpen(route) then return false end
    if route == "GUILD" then return true end
    return M.state.groupMembers[sender.full] == true
end

-- Whether the live client r gets msg, sent by `sender`: a whisper only
-- when it names r; a group or guild message when r is in that group (with
-- the sender) or a guild, and always back to its sender, as in the game.
local function wants(r, sender, msg)
    if msg.channel == "WHISPER" then
        return r ~= sender and (msg.target == r.full or msg.target == r.name .. " " .. r.surname)
    end
    return r == sender or receives(msg.channel, sender)
end

-- net = M.network({ clientA, clientB }). Clients in a guild share it.
-- net.lose = function(msg, sender, receiver) -> true drops that copy of a
-- message on its way (a chaos test's message loss, #36).
function M.network(clients)
    local net = { clients = clients, seen = {}, chatSeen = {} }
    local was = live
    for _, c in ipairs(clients) do
        net.seen[c] = 0
        net.chatSeen[c] = 0
        -- Its own messages now come back through M.deliver.
        M.use(c)
        M.state.networked = true
    end
    if was then M.use(was) end
    return net
end

-- Carry every message sent so far to its recipients, as CHAT_MSG_ADDON,
-- until nothing new is sent (answers included), and every guild chat line
-- to the guild, as CHAT_MSG_GUILD (#496). Leaves the live client as it was. The event's last five arguments are placeholders: the addon reads
-- only the first four.
function M.deliver(net)
    local was = assert(live, "M.deliver: no clients")
    for _ = 1, 1000 do
        -- Lines said in guild chat reach every client in the guild, the
        -- sender's own included, as CHAT_MSG_GUILD (#496).
        local said = {}
        for _, sender in ipairs(net.clients) do
            M.use(sender)
            for i = (net.chatSeen[sender] or 0) + 1, #M.sent do
                -- A line refused at send time reaches no one (#531).
                if M.sent[i].channel == "GUILD" and not M.sent[i].refused then
                    said[#said + 1] = { sender = sender, text = M.sent[i].text }
                end
            end
            net.chatSeen[sender] = #M.sent
        end
        for _, line in ipairs(said) do
            for _, r in ipairs(net.clients) do
                M.use(r)
                if M.state.inGuild == true then M.guildChat(line.text, line.sender.full) end
            end
        end
        local outbox = {}
        for _, sender in ipairs(net.clients) do
            M.use(sender)
            for i = net.seen[sender] + 1, #M.addonSent do outbox[#outbox + 1] = { sender = sender, msg = M.addonSent[i] } end
            net.seen[sender] = #M.addonSent
        end
        if #outbox == 0 then
            M.use(was)
            return
        end
        for _, out in ipairs(outbox) do
            local msg = out.msg
            for _, r in ipairs(net.clients) do
                M.use(r)
                if wants(r, out.sender, msg) and M.addonPrefixes[msg.prefix]
                    and not (net.lose and net.lose(msg, out.sender, r)) then
                    M.fire("CHAT_MSG_ADDON", msg.prefix, msg.text, msg.channel, senderName(out.sender), "", 0, 0, "", 0)
                end
            end
        end
    end
    error("M.deliver: the clients never stopped answering each other")
end

-- Carry every buff that landed so far on another client in the network to
-- that client (#37), as a new aura from the caster: named by the first unit
-- token (in sorted order) that shows the caster there, or by none. Leaves
-- the live client as it was.
function M.deliverBuffs(net)
    local was = assert(live, "M.deliverBuffs: no clients")
    net.landedSeen = net.landedSeen or {}
    local arrivals = {}
    for _, sender in ipairs(net.clients) do
        M.use(sender)
        for i = (net.landedSeen[sender] or 0) + 1, #M.landed do
            arrivals[#arrivals + 1] = { sender = sender, cast = M.landed[i] }
        end
        net.landedSeen[sender] = #M.landed
    end
    for _, arrival in ipairs(arrivals) do
        for _, r in ipairs(net.clients) do
            if r ~= arrival.sender and r.full == arrival.cast.target then
                M.use(r)
                local tokens = {}
                for token, u in pairs(M.state.units) do
                    if u.id == arrival.sender.full then tokens[#tokens + 1] = token end
                end
                table.sort(tokens)
                M.loseBuff(arrival.cast.id)
                M.gainBuff({ sourceUnit = tokens[1], spellId = arrival.cast.id, name = arrival.cast.spell })
            end
        end
    end
    M.use(was)
end

-- Move every client's clock on together, step seconds at a time,
-- delivering messages after each step.
function M.advanceAll(net, seconds, step)
    assert(type(step) == "number" and step > 0, "advanceAll: give a step")
    local was = assert(live, "M.advanceAll: no clients")
    local done = 0
    while done < seconds do
        local dt = math.min(step, seconds - done)
        for _, c in ipairs(net.clients) do
            M.use(c)
            M.advance(dt)
        end
        M.deliver(net)
        done = done + dt
    end
    M.use(was)
end

M.reset()
return M
