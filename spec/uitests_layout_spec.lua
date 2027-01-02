-- Spec: #35, #52, #90, #112, #148, #158, #47, #173, #208, #160, #177, #343, #362, #482, #561, #567, #627, #650
-- The UI simulator's layout check (uitests/scenarios.lua), run here against
-- stand-in regions whose edges, anchors and text sizes each test sets
-- itself, so the expected answer comes from those numbers and not from the
-- check. The scenarios themselves run only in the simulator.

-- Loads the scenario file the way the simulator does, with test() and
-- A_Print stubbed, and returns its layout checks and what they printed.
local function loadChecks(extra)
    local printed = {}
    local env = setmetatable({
        test = function() end,
        A_Print = function(text) printed[#printed + 1] = text end,
    }, { __index = _G })
    for name, value in pairs(extra or {}) do env[name] = value end
    local chunk = assert(loadfile("uitests/scenarios.lua"))
    setfenv(chunk, env)
    local checks = chunk()
    -- Only what the checks print: loading prints each scenario's start line (#173).
    for i = #printed, 1, -1 do printed[i] = nil end
    return checks, printed
end

-- The buff-back button as the simulator lays it out: 220 by 44, its lines
-- right of the 36-pixel icon, 6 pixels in from its edges.
local BUTTON = { left = 0, right = 220, top = 44, bottom = 0 }

-- A stand-in region. Its methods return the fields given; methods names a
-- method to replace with a function, or to take away with false.
local function region(fields, methods)
    local r = {}
    function r.GetLeft() return fields.left end
    function r.GetRight() return fields.right end
    function r.GetTop() return fields.top end
    function r.GetBottom() return fields.bottom end
    function r.GetNumPoints() return #(fields.points or {}) end
    function r.GetPoint(_, i) return (fields.points or {})[i] end
    if fields.width then function r.GetStringWidth() return fields.width end end
    if fields.height then function r.GetStringHeight() return fields.height end end
    if fields.lines then function r.GetNumLines() return fields.lines end end
    for name, fn in pairs(methods or {}) do r[name] = fn or nil end
    return r
end

-- The hint: pinned by its bottom corners, as tall as its text. One line of
-- it is 12 high; wrapped onto two, 24.
local function hint(lines, methods)
    local height = 12 * lines
    return region({
        left = 46, right = 214, bottom = 6, top = 6 + height,
        points = { "BOTTOMLEFT", "BOTTOMRIGHT" }, width = 150, height = height, lines = lines,
    }, methods)
end

local function fails(fn)
    local ok, err = pcall(fn)
    assert.is_false(ok, "the check passed")
    return tostring(err)
end

describe("UI simulator layout check (TextInside)", function()
    local checks, printed

    before_each(function() checks, printed = loadChecks() end)

    describe("white: the drawn text's top and bottom are checked against its frame", function()
        it("passes a one-line hint inside the button and reports its top and bottom and its line count", function()
            local line = checks.TextInside(region(BUTTON), hint(1), "hint", 1)
            assert.are.equal("LAYOUT hint: text 46..214, frame 0..220; up and down: text 6..18, frame 0..44, 1 line", line)
            assert.are.same({ line }, printed)
        end)

        it("fails a hint that wraps onto two lines, though they still fit inside the button", function()
            local err = fails(function() checks.TextInside(region(BUTTON), hint(2), "long favour", 1) end)
            assert.truthy(err:find("up and down: text 6..30, frame 0..44, 2 lines: wraps onto more lines than 1", 1, true), err)
        end)

        it("passes a hint that wraps when no line limit is asked for", function()
            local line = checks.TextInside(region(BUTTON), hint(2), "hint")
            assert.are.equal("LAYOUT hint: text 46..214, frame 0..220; up and down: text 6..30, frame 0..44", line)
        end)

        -- #362: the walkthrough's text, in a body the addon sizes from the
        -- text's own height. Where the client wraps it onto fewer lines than
        -- the game would (up to wow-ui-sim dbcfbd7 it didn't wrap it at all,
        -- #561), the check's wrap estimate (4 lines for a 1500-pixel paragraph
        -- in 400) outgrows the body sized to the client's 3 lines; the game's
        -- body grows with the wrapped text. grows compares the two as laid out.
        local function walkthroughText(height)
            return region({
                left = 296, right = 696, top = 316, bottom = 316 - height,
                points = { "TOPLEFT", "TOPRIGHT" }, width = 1500, height = height, lines = 3,
            }, { CanWordWrap = function() return true end, GetMaxLines = function() return 0 end })
        end
        local BODY = { left = 296, right = 696, top = 316, bottom = 263 }

        it("compares a text with the body sized from it as the client lays both out, when the body grows (grows)", function()
            local line = checks.TextInside(region(BODY), walkthroughText(45), "walkthrough text", nil, nil, true)
            assert.are.equal("LAYOUT walkthrough text: text 296..696, frame 296..696; up and down: text 271..316, frame 263..316", line)
            -- Without grows, the estimate hangs below the body.
            local err = fails(function() checks.TextInside(region(BODY), walkthroughText(45), "walkthrough text") end)
            assert.truthy(err:find("up and down: text 256..316, frame 263..316: spills out of its frame", 1, true), err)
            -- A text taller than its body as laid out still fails.
            local tall = fails(function()
                checks.TextInside(region(BODY), walkthroughText(60), "walkthrough text", nil, nil, true)
            end)
            assert.truthy(tall:find("up and down: text 256..316, frame 263..316: spills out of its frame", 1, true), tall)
        end)

        it("fails a line pinned on its top whose wrapped text hangs below the frame", function()
            -- The region is one line high, but its text is three: from its top
            -- at 24 down to -12, below the frame's bottom at 0.
            local frame = region({ left = 0, right = 220, top = 30, bottom = 0 })
            local title = region({
                left = 46, right = 214, top = 24, bottom = 12,
                points = { "TOPLEFT", "TOPRIGHT" }, width = 150, height = 36,
            })
            local err = fails(function() checks.TextInside(frame, title, "title") end)
            assert.truthy(err:find("up and down: text -12..24, frame 0..30: spills out of its frame", 1, true), err)
        end)

        it("fails a line pinned on its bottom whose text grows above the frame's top", function()
            -- The region is one line high, but its text is four: up to 54.
            local err = fails(function()
                checks.TextInside(region(BUTTON), hint(1, { GetStringHeight = function() return 48 end }), "hint")
            end)
            assert.truthy(err:find("up and down: text 6..54, frame 0..44: spills out of its frame", 1, true), err)
        end)

        it("fails a line pinned by its middle whose text grows past the frame both ways", function()
            local centred = region({
                left = 46, right = 214, top = 28, bottom = 16,
                points = { "LEFT" }, width = 150, height = 60,
            })
            local err = fails(function() checks.TextInside(region(BUTTON), centred, "centred") end)
            assert.truthy(err:find("up and down: text -8..52, frame 0..44: spills out", 1, true), err)
        end)

        it("allows text a pixel of slack past the frame's top and bottom", function()
            -- Pinned by its bottom at 6, 39 high: its top at 45, one past the frame's 44.
            local line = checks.TextInside(region(BUTTON), hint(1, { GetStringHeight = function() return 39 end }), "hint")
            assert.are.equal("LAYOUT hint: text 46..214, frame 0..220; up and down: text 6..45, frame 0..44", line)
            local low = region({
                left = 46, right = 214, top = 11, bottom = -1,
                points = { "TOPLEFT", "TOPRIGHT" }, width = 150, height = 12,
            })
            line = checks.TextInside(region(BUTTON), low, "title")
            assert.are.equal("LAYOUT title: text 46..214, frame 0..220; up and down: text -1..11, frame 0..44", line)
        end)

        it("passes a line pinned on its top and bottom, which keeps between them however tall its text", function()
            local boxed = region({
                left = 46, right = 214, top = 38, bottom = 6,
                points = { "TOPLEFT", "BOTTOMRIGHT" }, width = 150, height = 200,
            })
            local line = checks.TextInside(region(BUTTON), boxed, "boxed")
            assert.are.equal("LAYOUT boxed: text 46..214, frame 0..220; up and down: text 6..38, frame 0..44", line)
        end)

        it("notes a line pinned on its right whose text is cut short there", function()
            local cut = hint(1, { GetStringWidth = function() return 200 end })
            local line = checks.TextInside(region(BUTTON), cut, "hint")
            assert.are.equal(
                "LAYOUT hint: text 46..214, frame 0..220, cut short (its text is 200 wide); up and down: text 6..18, frame 0..44", line)
        end)

        -- A client that sizes the hint to its whole text (it is pinned to the
        -- icon on one side and the button on the other), so never wraps it,
        -- and says GetNumLines 1, as wow-ui-sim did up to dbcfbd7 (#561). The
        -- game wraps it.
        local function wide(wraps, methods)
            methods = methods or {}
            methods.GetStringWidth = methods.GetStringWidth or function() return 184 end
            methods.CanWordWrap = function() return wraps end
            return hint(1, methods)
        end

        it("fails a hint the game would wrap at its width, though the client counts one line", function()
            local err = fails(function() checks.TextInside(region(BUTTON), wide(true), "long favour", 1) end)
            assert.truthy(err:find(
                "up and down: text 6..30, frame 0..44, 2 lines once wrapped at its width: wraps onto more lines than 1", 1, true), err)
        end)

        it("doesn't call a line the game would wrap cut short", function()
            local err = fails(function() checks.TextInside(region(BUTTON), wide(true), "long favour", 1) end)
            assert.truthy(err:find("LAYOUT long favour: text 46..214, frame 0..220; up and down", 1, true), err)
        end)

        it("doesn't call a line the client wraps itself cut short", function()
            local line = checks.TextInside(region(BUTTON), hint(2, { GetStringWidth = function() return 300 end }), "hint")
            assert.are.equal("LAYOUT hint: text 46..214, frame 0..220; up and down: text 6..30, frame 0..44", line)
        end)

        -- #627: with word wrap off the client (and the game) counts the lines
        -- the whole text would break into, letter by letter, but draws one.
        it("counts one line for a row with word wrap off, and says it is cut short (black, #627)", function()
            local row = wide(false, { GetNumLines = function() return 3 end })
            local line = checks.TextInside(region(BUTTON), row, "row", 1)
            assert.are.equal("LAYOUT row: text 46..214, frame 0..220, cut short (its text is 184 wide)"
                .. "; up and down: text 6..18, frame 0..44, 1 line", line)
        end)

        it("counts no line for an empty row with word wrap off (black, #627)", function()
            local row = wide(false, { GetNumLines = function() return 0 end, GetStringWidth = function() return 0 end })
            assert.truthy(checks.TextInside(region(BUTTON), row, "row", 1):find(", 0 lines$"))
        end)

        it("keeps the client's count when it can't say whether word wrap is on (black, #627)", function()
            local row = hint(2, { CanWordWrap = function() error("no") end })
            local err = fails(function() checks.TextInside(region(BUTTON), row, "row", 1) end)
            assert.truthy(err:find("2 lines: wraps onto more lines than 1", 1, true), err)
        end)

        it("counts the client's own lines when it already wraps as the game would", function()
            local line = checks.TextInside(region(BUTTON), hint(2, { GetStringWidth = function() return 300 end,
                CanWordWrap = function() return true end }), "hint", 2)
            assert.truthy(line:find("up and down: text 6..30, frame 0..44, 2 lines$"), line)
        end)

        it("grows a line the client counts no lines for by all the lines the game wraps onto", function()
            -- 400 wide in a 168 line wraps onto 3: 36 high, from 6 up to 42.
            local line = checks.TextInside(region(BUTTON), hint(1, { GetStringWidth = function() return 400 end,
                GetNumLines = function() return 0 end, CanWordWrap = function() return true end }), "hint", 3)
            assert.truthy(line:find("up and down: text 6..42, frame 0..44, 3 lines once wrapped at its width$"), line)
        end)

        it("reports an empty hint with word wrap on as no lines, not as wrapped", function()
            local empty = hint(1, { GetStringWidth = function() return 0 end, GetNumLines = function() return 0 end,
                CanWordWrap = function() return true end })
            local line = checks.TextInside(region(BUTTON), empty, "empty", 1)
            assert.truthy(line:find(", 0 lines$"), line)
        end)

        it("works out the wrap at the line's own width", function()
            local err = fails(function()
                checks.TextInside(region(BUTTON), wide(true, { GetStringWidth = function() return 337 end }), "hint", 2)
            end)
            assert.truthy(err:find(", 3 lines once wrapped at its width", 1, true), err)
        end)

        it("passes a wide hint with word wrap off, which the game cuts short instead", function()
            local line = checks.TextInside(region(BUTTON), wide(false), "long favour", 1)
            assert.are.equal("LAYOUT long favour: text 46..214, frame 0..220, cut short (its text is 184 wide)"
                .. "; up and down: text 6..18, frame 0..44, 1 line", line)
        end)

        it("passes a wide hint held to one line by its max lines", function()
            local line = checks.TextInside(region(BUTTON), wide(true, { GetMaxLines = function() return 1 end }),
                "long favour", 1)
            assert.truthy(line:find(", 1 line$"), line)
        end)

        it("fails a line pinned on its top that the game would wrap below the frame, though the client doesn't", function()
            local frame = region({ left = 0, right = 220, top = 30, bottom = 0 })
            local title = region({
                left = 46, right = 214, top = 24, bottom = 12,
                points = { "TOPLEFT", "TOPRIGHT" }, width = 400, height = 12, lines = 1,
            }, { CanWordWrap = function() return true end })
            local err = fails(function() checks.TextInside(frame, title, "title") end)
            assert.truthy(err:find("up and down: text -12..24, frame 0..30: spills out of its frame", 1, true), err)
        end)

        it("grows the line's own height when its text height can't be read", function()
            local err = fails(function()
                checks.TextInside(region(BUTTON), wide(true, { GetStringHeight = false,
                    GetStringWidth = function() return 600 end }), "hint")
            end)
            assert.truthy(err:find("up and down: text 6..54, frame 0..44: spills out", 1, true), err)
        end)

        it("allows the line a pixel of slack before it counts as wrapping", function()
            local line = checks.TextInside(region(BUTTON), wide(true, { GetStringWidth = function() return 169 end }),
                "hint", 1)
            assert.truthy(line:find(", 1 line$"), line)
        end)

        it("grows a line the client already wraps by the lines it misses", function()
            -- The client draws 2 lines, 24 high; the game wraps onto 4: 48 high.
            local err = fails(function()
                checks.TextInside(region(BUTTON), hint(2, { CanWordWrap = function() return true end,
                    GetStringWidth = function() return 600 end }), "hint")
            end)
            assert.truthy(err:find("up and down: text 6..54, frame 0..44: spills out", 1, true), err)
        end)

        it("doesn't work out a wrap for a line with no room at all", function()
            local squashed = region({
                left = 46, right = 46, bottom = 6, top = 18,
                points = { "BOTTOMLEFT", "BOTTOMRIGHT" }, width = 100, height = 12, lines = 1,
            }, { CanWordWrap = function() return true end })
            local line = checks.TextInside(region(BUTTON), squashed, "hint", 1)
            assert.truthy(line:find(", 1 line$"), line)
        end)

        it("passes a hint that wraps onto no more lines than its limit", function()
            local line = checks.TextInside(region(BUTTON), wide(true, { GetMaxLines = function() return 0 end }),
                "hint", 2)
            assert.truthy(line:find(", 2 lines once wrapped at its width$"), line)
        end)

        it("passes a hint that fits its line with word wrap on", function()
            local line = checks.TextInside(region(BUTTON), wide(true, { GetStringWidth = function() return 150 end }),
                "hint", 1)
            assert.truthy(line:find(", 1 line$"), line)
        end)

        it("counts lines from the client when it can't say whether the line wraps", function()
            local methods = { GetStringWidth = function() return 184 end }
            local line = checks.TextInside(region(BUTTON),
                hint(1, { GetStringWidth = methods.GetStringWidth, CanWordWrap = function() error("no") end }), "hint", 1)
            assert.truthy(line:find(", 1 line$"), line)
            line = checks.TextInside(region(BUTTON), hint(1, { GetStringWidth = methods.GetStringWidth,
                CanWordWrap = function() return 1 end }), "hint", 1)
            assert.truthy(line:find(", 1 line$"), line)
        end)

        it("counts the wrapped lines when the client can't count them itself", function()
            local err = fails(function()
                checks.TextInside(region(BUTTON), wide(true, { GetNumLines = false }), "hint", 1)
            end)
            assert.truthy(err:find(", 2 lines once wrapped at its width", 1, true), err)
        end)

        it("still fails text that runs past the frame's right edge", function()
            local long = region({
                left = 46, right = 196, top = 38, bottom = 26,
                points = { "TOPLEFT" }, width = 200, height = 12,
            })
            local err = fails(function() checks.TextInside(region(BUTTON), long, "long") end)
            assert.truthy(err:find("text 46..246, frame 0..220", 1, true), err)
        end)
    end)

    describe("black: a frame whose vertical edges can't be read is reported, not passed silently", function()
        local function unreadable()
            return {
                ["missing"] = false,
                ["an error"] = function() error("not here") end,
                ["nothing"] = function() return nil end,
                ["not a number"] = function() return "44" end,
            }
        end

        for what, fn in pairs(unreadable()) do
            it("reports the frame's top giving " .. what .. " in its LAYOUT line", function()
                local frame = region(BUTTON, { GetTop = fn })
                local line = checks.TextInside(frame, hint(1), "hint")
                assert.are.equal("LAYOUT hint: text 46..214, frame 0..220; top and bottom can't be read here", line)
                assert.are.same({ line }, printed)
            end)

            it("reports the text line's bottom giving " .. what .. " in its LAYOUT line", function()
                local line = checks.TextInside(region(BUTTON), hint(1, { GetBottom = fn }), "hint")
                assert.are.equal("LAYOUT hint: text 46..214, frame 0..220; top and bottom can't be read here", line)
            end)

            it("reports a line count giving " .. what .. " in its LAYOUT line", function()
                local line = checks.TextInside(region(BUTTON), hint(1, { GetNumLines = fn }), "hint", 1)
                assert.are.equal(
                    "LAYOUT hint: text 46..214, frame 0..220; up and down: text 6..18, frame 0..44, lines can't be counted here", line)
            end)
        end

        for what, fn in pairs(unreadable()) do
            it("falls back to the line's own top and bottom when its text height gives " .. what, function()
                local line = checks.TextInside(region(BUTTON), hint(1, { GetStringHeight = fn }), "hint")
                assert.are.equal("LAYOUT hint: text 46..214, frame 0..220; up and down: text 6..18, frame 0..44", line)
            end)

            it("counts lines from the client, with word wrap on, when the text width gives " .. what, function()
                local line = checks.TextInside(region(BUTTON),
                    hint(1, { GetStringWidth = fn, CanWordWrap = function() return true end }), "hint", 1)
                assert.truthy(line:find(", 1 line$"), line)
            end)

            it("falls back to the line's own left and right when its text width gives " .. what, function()
                local line = checks.TextInside(region(BUTTON), hint(1, { GetStringWidth = fn }), "hint")
                assert.are.equal("LAYOUT hint: text 46..214, frame 0..220; up and down: text 6..18, frame 0..44", line)
            end)
        end

        it("says lines can't be counted, not that they wrapped, for a fitting line the client can't count", function()
            local line = checks.TextInside(region(BUTTON),
                hint(1, { GetNumLines = false, CanWordWrap = function() return true end }), "hint", 1)
            assert.truthy(line:find(", lines can't be counted here$"), line)
        end)

        for what, fn in pairs(unreadable()) do
            it("treats anchors giving " .. what .. " as none, still reporting the line", function()
                local line = checks.TextInside(region(BUTTON), hint(1, { GetNumPoints = fn, GetPoint = fn }), "hint")
                -- No anchors: the text grows both ways from its middle, 12 high.
                assert.are.equal("LAYOUT hint: text 46..214, frame 0..220; up and down: text 6..18, frame 0..44", line)
            end)
        end

        it("treats an anchor point that errors as none, whatever its error says", function()
            -- Text 24 high: pinned by its bottom it would reach 6..30; with no
            -- anchors it grows both ways from the middle, 12: 0..24.
            local line = checks.TextInside(region(BUTTON), hint(1, {
                GetPoint = function() error("BOTTOMLEFT") end, GetStringHeight = function() return 24 end,
            }), "hint")
            assert.are.equal("LAYOUT hint: text 46..214, frame 0..220; up and down: text 0..24, frame 0..44", line)
        end)

        it("reports a frame whose left and right can't be read, as before", function()
            local line = checks.TextInside(region(BUTTON, { GetLeft = false }), hint(1), "hint", 1)
            assert.are.equal("LAYOUT hint: edges can't be read here", line)
            assert.are.same({ line }, printed)
        end)
    end)
end)

-- #650: the General page's check measures its checkboxes' labels too.
describe("UI simulator layout check for a page (FrameTextInside, #650)", function()
    local checks, printed

    before_each(function() checks, printed = loadChecks() end)

    local function page(checkbox)
        local p = region({ left = 0, right = 600, top = 300, bottom = 0 })
        function p.GetRegions() return end
        function p.GetChildren() return checkbox end
        return p
    end

    -- A checkbox whose label, just right of it, is width wide from 28.
    local function checkbox(label, width)
        local fs = region({ left = 28, right = 28 + width, top = 280, bottom = 268, points = { "TOPLEFT" } }, {
            GetObjectType = function() return "FontString" end,
            IsShown = function() return true end,
            GetText = function() return label end,
            GetStringWidth = function() return width end,
            GetNumLines = function() return 1 end,
            GetMaxLines = function() return 0 end,
            CanWordWrap = function() return true end,
            GetJustifyH = function() return "LEFT" end,
        })
        local cb = region({ left = 0, right = 26, top = 284, bottom = 258 })
        function cb.GetObjectType() return "CheckButton" end
        function cb.IsShown() return true end
        function cb.GetRegions() return fs end
        return cb
    end

    it("prints a LAYOUT line for a checkbox's label (white)", function()
        checks.FrameTextInside(page(checkbox("Tell me when a newer version is out", 200)), "General page")
        assert.are.equal(1, #printed)
        assert.truthy(printed[1]:find('LAYOUT General page checkbox "Tell me when a newer', 1, true), printed[1])
    end)

    it("fails a label that runs past the page (white)", function()
        local err = fails(function()
            checks.FrameTextInside(page(checkbox("A label far too long for the page", 700)), "General page")
        end)
        assert.truthy(err:find("General page checkbox", 1, true), err)
    end)
end)

describe("UI simulator layout check (PushedDownInside)", function()
    local checks, printed

    before_each(function() checks, printed = loadChecks() end)

    -- A page 300 high, 120 wide, its regions and buttons given.
    local function page(regions, children)
        local p = region({ left = 0, right = 120, top = 300, bottom = 0 })
        function p.GetRegions() return unpack(regions) end
        function p.GetChildren() return unpack(children or {}) end
        return p
    end

    -- A shown text line, pinned on its left and right 10 to 110 (100 wide),
    -- one line high from top; its text is width wide, so it wraps at 100.
    local function text(label, top, width)
        return region({ left = 10, right = 110, top = top, bottom = top - 12, points = { "TOPLEFT", "RIGHT" } }, {
            GetObjectType = function() return "FontString" end,
            IsShown = function() return true end,
            GetText = function() return label end,
            CanWordWrap = function() return true end,
            GetStringWidth = function() return width end,
            GetNumLines = function() return 1 end,
            GetMaxLines = function() return 0 end,
        })
    end

    local function button(label, top)
        return region({ left = 10, right = 90, top = top, bottom = top - 22 }, {
            GetObjectType = function() return "Button" end,
            IsShown = function() return true end,
            GetText = function() return label end,
        })
    end

    it("passes a page with no wrapped text, and names its lowest region (white)", function()
        local line = checks.PushedDownInside(page({ text("Heading", 280, 50) }, { button("Clear", 40) }), "page")
        assert.are.equal('LAYOUT page pushed down by wrapped text: lowest "Clear" ends at 18, frame bottom 0', line)
        assert.are.same({ line }, printed)
    end)

    it("fails a button pushed off the page by text that wraps above it (black)", function()
        -- 1000 wide in 100: ten lines, nine extra, 153 px. The button's bottom
        -- at 98 ends at -55.
        local err = fails(function()
            checks.PushedDownInside(page({ text("Long note", 280, 1000) }, { button("Clear", 120) }), "page")
        end)
        assert.truthy(err:find('lowest "Clear" ends at -55, frame bottom 0: would leave its frame in the game', 1, true), err)
    end)

    it("doesn't push a region that is above the wrapping text (white)", function()
        -- The note at 60 wraps to three lines (34 px extra) and ends at 14.
        -- The button above it, at 280, stays where it is.
        local line = checks.PushedDownInside(page({ text("Note", 60, 250) }, { button("Clear", 280) }), "page")
        assert.are.equal('LAYOUT page pushed down by wrapped text: lowest "Note" ends at 14, frame bottom 0', line)
    end)

    it("counts the lowest region's own wrapped lines too (black)", function()
        -- Alone, one line high from 40 to 28, but three lines in the game: it
        -- ends at -6, below the page.
        local err = fails(function() checks.PushedDownInside(page({ text("Note", 40, 250) }), "page") end)
        assert.truthy(err:find('lowest "Note" ends at -6, frame bottom 0', 1, true), err)
    end)

    it("adds the wrapping of every line above, and the region's own (black)", function()
        -- Two notes above wrap one extra line each (34 px); the bottom note at
        -- 80 wraps two extra (34 px) itself: its bottom at 68 ends at 0.
        local line = checks.PushedDownInside(page({ text("A", 280, 150), text("B", 200, 150), text("C", 80, 250) }),
            "page")
        assert.are.equal('LAYOUT page pushed down by wrapped text: lowest "C" ends at 0, frame bottom 0', line)
        -- A pixel of slack, like TextInside's.
        line = checks.PushedDownInside(page({ text("A", 280, 150), text("B", 200, 150), text("C", 79, 250) }), "page")
        assert.are.equal('LAYOUT page pushed down by wrapped text: lowest "C" ends at -1, frame bottom 0', line)
        local err = fails(function()
            checks.PushedDownInside(page({ text("A", 280, 150), text("B", 200, 150), text("C", 77, 250) }), "page")
        end)
        assert.truthy(err:find('lowest "C" ends at -3, frame bottom 0: would leave its frame', 1, true), err)
    end)

    it("doesn't lift a line the client already draws on more lines than it needs (black)", function()
        -- Two lines by a line break, though its text fits on one: nothing to add,
        -- and nothing taken away either.
        local broken = text("Two lines", 40, 50)
        broken.GetNumLines = function() return 2 end
        local line = checks.PushedDownInside(page({ broken }), "page")
        assert.are.equal('LAYOUT page pushed down by wrapped text: lowest "Two lines" ends at 28, frame bottom 0', line)
    end)

    it("adds nothing for a line whose edges can't be read, and raises no error (black)", function()
        local unreadable = text("Note", 40, 1000)
        unreadable.GetLeft = function() error("no") end
        local line = checks.PushedDownInside(page({ text("Heading", 280, 50), unreadable }), "page")
        -- Placed by its top and bottom as the client gives them, with no wrapping added.
        assert.are.equal('LAYOUT page pushed down by wrapped text: lowest "Note" ends at 28, frame bottom 0', line)
    end)

    it("doesn't count a line that can't wrap (white)", function()
        local cut = text("Row", 40, 1000)
        cut.CanWordWrap = function() return false end
        local line = checks.PushedDownInside(page({ text("Heading", 280, 50), cut }), "page")
        assert.are.equal('LAYOUT page pushed down by wrapped text: lowest "Row" ends at 28, frame bottom 0', line)
    end)

    -- #561: wow-ui-sim f244c42 wrapped a line pinned on both sides, and counted
    -- its lines, but kept the height it measured before its anchors: its text
    -- drawn taller than its own box. The game's box grows with it, and so does
    -- the simulator's since 670c1fd (#627); the check stays as a guard.
    local function short(label, top, drawn)
        local r = text(label, top, 50)
        r.GetNumLines = function() return math.max(1, math.ceil(drawn / 15)) end
        r.GetStringHeight = function() return drawn end
        return r
    end

    it("pushes a button down by a note drawn taller than its own box (black)", function()
        -- The note's box is 12 high (100 to 88) but its text 45 (to 55): 33
        -- more, so the button below, its bottom at 20, ends at -13.
        local err = fails(function()
            checks.PushedDownInside(page({ short("Note", 100, 45) }, { button("Clear", 42) }), "page")
        end)
        assert.truthy(err:find('lowest "Clear" ends at -13, frame bottom 0: would leave its frame in the game', 1, true),
            err)
    end)

    it("pushes nothing for a note whose box holds its text, and passes (white)", function()
        local line = checks.PushedDownInside(page({ short("Note", 100, 12) }, { button("Clear", 42) }), "page")
        assert.are.equal('LAYOUT page pushed down by wrapped text: lowest "Clear" ends at 20, frame bottom 0', line)
    end)

    it("doesn't push for a line pinned on its top and bottom, which keeps between them (white)", function()
        local boxed = short("Note", 100, 45)
        boxed.GetNumPoints = function() return 2 end
        boxed.GetPoint = function(_, i) return ({ "TOPLEFT", "BOTTOMRIGHT" })[i] end
        local line = checks.PushedDownInside(page({ boxed }, { button("Clear", 42) }), "page")
        assert.are.equal('LAYOUT page pushed down by wrapped text: lowest "Clear" ends at 20, frame bottom 0', line)
    end)
end)

describe("UI simulator layout check for an options tab (TabTextInside, #112)", function()
    local checks, printed

    before_each(function() checks, printed = loadChecks() end)

    -- A text line pinned on its left only, at left, one line high from top
    -- 280: it grows to its text, width wide, unless it was given a width
    -- (set), as the Buff Back rows' names are (#177).
    local function text(label, left, width, visible, set)
        return region({ left = left, right = left + (set or width), top = 280, bottom = 268, points = { "TOPLEFT" } }, {
            GetObjectType = function() return "FontString" end,
            IsVisible = function() return visible ~= false end,
            GetText = function() return label end,
            GetStringWidth = function() return width end,
            GetNumLines = function() return 1 end,
            GetJustifyH = function() return "LEFT" end,
        })
    end

    -- A frame (a checkbox or a button) 26 wide at left, holding regions.
    local function frame(kind, left, regions, visible, methods)
        local f = region({ left = left, right = left + 26, top = 284, bottom = 258 }, methods)
        function f.GetObjectType() return kind end
        function f.IsVisible() return visible ~= false end
        function f.GetRegions() return unpack(regions or {}) end
        return f
    end

    -- A checkbox at left, its label just right of it.
    local function checkbox(label, left, width, visible)
        return frame("CheckButton", left, { text(label, left + 28, width) }, visible)
    end

    -- A button from left to right, its label width wide from 4 inside it.
    local function button(label, left, right, width)
        local fs = text(label, left + 4, width)
        local b = frame("Button", left, {}, true, { GetFontString = function() return fs end })
        b.GetRight = function() return right end
        return b
    end

    -- The panel's scrolling content: 600 wide, 300 high.
    local function content(regions, children)
        local c = region({ left = 0, right = 600, top = 300, bottom = 0 })
        function c.GetRegions() return unpack(regions or {}) end
        function c.GetChildren() return unpack(children or {}) end
        return c
    end

    local function anyLine(prefix)
        for _, line in ipairs(printed) do
            if line:sub(1, #prefix) == prefix then return line end
        end
    end

    it("passes a tab whose labels, checkboxes and buttons are inside, each LAYOUT line naming the tab (white)", function()
        checks.TabTextInside(content({ text("Buff Back  (sent to /say)", 16, 200) },
            { checkbox("Say a line once my buff lands", 12, 180), button("Up", 300, 344, 20) }), "Buff Back tab")
        assert.are.equal(4, #printed)
        assert.are.equal('LAYOUT Buff Back tab "Buff Back  (sent to /say)": text 16..216, frame 0..600; '
            .. "up and down: text 268..280, frame 0..300", printed[1])
        assert.are.equal('LAYOUT Buff Back tab checkbox "Say a line once my buff lands": text 40..220, '
            .. "frame 0..600; up and down: text 268..280, frame 0..300, 1 line", printed[2])
        assert.truthy(anyLine('LAYOUT Buff Back tab button "Up": text 304..324, frame 300..344'), printed[3])
        assert.truthy(anyLine('LAYOUT Buff Back tab button on the panel "Up": text 304..324, frame 0..600'), printed[4])
    end)

    it("fails a checkbox label that spills out of the panel, naming the tab (black)", function()
        local err = fails(function()
            checks.TabTextInside(content({}, { checkbox("Show the button in capital cities", 400, 300) }),
                "Buff Back tab")
        end)
        assert.truthy(err:find('LAYOUT Buff Back tab checkbox "Show the button in capital cities": text 428..728, '
            .. "frame 0..600", 1, true), err)
        assert.truthy(err:find("spills out of its frame", 1, true), err)
    end)

    it("fails a checkbox label wrapped onto two lines, though inside the panel (black)", function()
        local box = checkbox("Stay quiet in capital cities", 12, 180)
        local label = box.GetRegions()
        label.GetNumLines = function() return 2 end
        local err = fails(function() checks.TabTextInside(content({}, { box }), "Buff Thanks tab") end)
        assert.truthy(err:find('LAYOUT Buff Thanks tab checkbox "Stay quiet in capital cities": text 40..220, '
            .. "frame 0..600; up and down: text 268..280, frame 0..300, 2 lines: wraps onto more lines than 1",
            1, true), err)
    end)

    it("fails a label on the panel that spills out of it (black)", function()
        local err = fails(function()
            checks.TabTextInside(content({ text("Welcomes joiners, several per line", 16, 700) }), "Party Join tab")
        end)
        assert.truthy(err:find('LAYOUT Party Join tab "Welcomes joiners, several per line": text 16..716, '
            .. "frame 0..600", 1, true), err)
    end)

    it("fails a Buffs tab choice note wider than the content, naming the tab (black, #567)", function()
        local err = fails(function()
            checks.TabTextInside(content({ text("copies your rules to Party and Raid; PvP starts off", 100, 700) },
                {}), "Buffs tab, choice offered")
        end)
        assert.truthy(err:find('LAYOUT Buffs tab, choice offered "copies your rules to Party and Raid; ...": '
            .. "text 100..800, frame 0..600", 1, true), err)
    end)

    it("fails a button whose label is wider than the button, though inside the panel (black)", function()
        local err = fails(function()
            checks.TabTextInside(content({}, { button("How to thank: a line and a /thank emote", 100, 390, 300) }),
                "Buff Thanks tab")
        end)
        assert.truthy(err:find('LAYOUT Buff Thanks tab button "How to thank: a line and a /thank emote": text 104..404, '
            .. "frame 100..390", 1, true), err)
        -- The same label is inside the panel: only its button check failed.
        assert.truthy(anyLine('LAYOUT Buff Thanks tab button on the panel "How to thank: a line and a /thank emote": '
            .. "text 104..404, frame 0..600"))
    end)

    it("checks every line before failing, so one spill can't hide another (black)", function()
        local err = fails(function()
            checks.TabTextInside(content({ text("Too wide", 16, 700) }, { checkbox("Also too wide", 500, 200),
                checkbox("Fits", 12, 40) }), "Guild Login tab")
        end)
        assert.truthy(err:find('"Too wide"', 1, true) and err:find('"Also too wide"', 1, true), err)
        assert.are.equal(3, #printed)
    end)

    it("skips what another tab shows, hidden here, even when it would spill (white)", function()
        -- A button with no label (the buff mode key before it's filled) has
        -- nothing to check, even when it sits past the panel's edge.
        checks.TabTextInside(content({ text("Heading", 16, 50), text("Hidden note", 16, 900, false) },
            { checkbox("Hidden box", 500, 300, false), checkbox("Shown box", 12, 60), button("", 590, 900, 300) }),
            "Guild Join tab")
        assert.are.equal(2, #printed)
        assert.is_nil(anyLine('LAYOUT Guild Join tab button'))
        assert.is_nil(anyLine('LAYOUT Guild Join tab "Hidden note"'))
        assert.is_nil(anyLine('LAYOUT Guild Join tab checkbox "Hidden box"'))
    end)

    -- #158: without names for Forever's buffs, the Buff Back tab's rows
    -- show the buff keys. A stand-in row, 7 pixels a letter, 120 from the
    -- panel's edge: the key fits, the longest Forever name the tab must
    -- show (uitests/pages.lua's list) doesn't, and fails.
    it("fails a buff row whose Forever name doesn't fit, though its buff key does (black)", function()
        _G.A_Print = function() end
        dofile("uitests/pages.lua")
        local names = _G.FriendlyForeverUIPages.BUFF_NAMES
        _G.FriendlyForeverUIPages, _G.A_Print = nil, nil
        local longest = names[1]
        for _, buff in ipairs(names) do
            if #buff.name > #longest.name then longest = buff end
        end
        -- A self-buff since #343 put them in the list.
        assert.are.equal("Shadow Resistance Aura", longest.name)
        local function row(name)
            local label = "8. " .. name
            return text(label, 480, 7 * #label)
        end
        checks.TabTextInside(content({ row(longest.key) }), "Buff Back tab")
        local err = fails(function() checks.TabTextInside(content({ row(longest.name) }), "Buff Back tab") end)
        assert.truthy(err:find('LAYOUT Buff Back tab "8. Shadow Resistance Aura": text 480..655, frame 0..600', 1, true),
            err)
        assert.truthy(err:find("spills out of its frame", 1, true), err)
    end)

    -- #177: a name is drawn as wide as its text, not as its fixed-width label.
    -- Stand-in rows at 100, in a label 220 wide as Options.lua's names are,
    -- all inside the 600-wide panel.
    it("reports a Buff Back row's name at its drawn width, not its label's 220 (white)", function()
        checks.TabTextInside(content({ text("1. Blessing of Wisdom", 100, 150, true, 220) }), "Buff Back tab")
        assert.are.equal('LAYOUT Buff Back tab "1. Blessing of Wisdom": text 100..250, frame 0..600; '
            .. "up and down: text 268..280, frame 0..300, 1 line", printed[1])
    end)

    -- #44, #343: a buff row's name may wrap onto a second line, centred on
    -- its row (spec/layout_spec.lua checks it clears the next row's), but no
    -- more. Any other line pinned at one point still keeps to one (#177).
    local function wrapping(r, lines)
        r.CanWordWrap = function() return true end
        r.GetMaxLines = function() return 0 end
        r.GetNumLines = function() return lines or 1 end
        return r
    end

    it("passes a row whose name wraps onto a second line, and says so (white)", function()
        checks.TabTextInside(content({ wrapping(text("8. Shadow Resistance Aura (you only)", 100, 300, true, 220)) }),
            "Buff Back tab")
        assert.truthy(printed[1]:find('LAYOUT Buff Back tab "8. Shadow Resistance Aura (you only)": ', 1, true), printed[1])
        assert.truthy(printed[1]:find("2 lines once wrapped at its width", 1, true), printed[1])
    end)

    it("fails a row whose name would wrap onto a third line, though it's inside the panel (black)", function()
        local err = fails(function()
            checks.TabTextInside(content({ wrapping(text("5. Blessing of Salvation (not known yet)", 100, 480, true, 220)) }),
                "Buff Back tab")
        end)
        assert.truthy(err:find('LAYOUT Buff Back tab "5. Blessing of Salvation (not known yet)": ', 1, true), err)
        assert.truthy(err:find("3 lines once wrapped at its width", 1, true), err)
        assert.truthy(err:find("wraps onto more lines than 2", 1, true), err)
    end)

    it("fails any other line pinned at one point that is wider than its width (black, #177)", function()
        local err = fails(function()
            checks.TabTextInside(content({ text("Whisper them while they're offline", 100, 240, true, 220) }), "Buff Back tab")
        end)
        assert.truthy(err:find("frame 0..600, wider than its width of 220", 1, true), err)
        assert.truthy(err:find("wider than its width, so it wraps onto a second line", 1, true), err)
        assert.is_nil(err:find("spills out of its frame", 1, true), err)
    end)

    it("passes a row whose name fills its label exactly, and panel text that wraps on purpose (white)", function()
        -- The note is pinned on its left and right (16..576) and wraps onto two lines.
        local note = region({ left = 16, right = 576, top = 280, bottom = 256, points = { "TOPLEFT", "RIGHT" } }, {
            GetObjectType = function() return "FontString" end,
            IsVisible = function() return true end,
            GetText = function() return "A note that wraps at the panel's right edge" end,
            GetStringWidth = function() return 700 end,
            GetNumLines = function() return 2 end,
            CanWordWrap = function() return true end,
            GetStringHeight = function() return 24 end,
        })
        checks.TabTextInside(content({ text("2. Blessing of Might", 100, 221, true, 220), note }), "Buff Back tab")
        assert.are.equal(2, #printed)
    end)

    it("places a fixed-width line's text by its justification (white)", function()
        local function numberLabel(justify)
            local r = text("12.", 100, 14, true, 20)
            r.GetJustifyH = justify and function() return justify end or false
            return r
        end
        checks.TabTextInside(content({ numberLabel("RIGHT") }), "Buff Back tab")
        assert.truthy(printed[1]:find('"12.": text 106..120, frame', 1, true), printed[1])
        printed[1] = nil
        checks.TabTextInside(content({ numberLabel("CENTER") }), "Buff Back tab")
        assert.truthy(printed[1]:find('"12.": text 103..117, frame', 1, true), printed[1])
    end)

    it("keeps the label's whole span when its justification can't be read (black)", function()
        local r = text("12.", 100, 14, true, 20)
        r.GetJustifyH = function() error("no") end
        checks.TabTextInside(content({ r }), "Buff Back tab")
        assert.truthy(printed[1]:find('"12.": text 100..120, frame', 1, true), printed[1])
    end)

    it("fails a tab that shows no text at all, rather than passing it (black)", function()
        local err = fails(function()
            checks.TabTextInside(content({ text("", 16, 0) }, { checkbox("Hidden", 12, 60, false) }), "Hello Again tab")
        end)
        assert.truthy(err:find("Hello Again tab: no text to check", 1, true), err)
    end)
end)

describe("UI simulator: the message rows' order and settling a tab's layout (#112)", function()
    local checks, printed

    before_each(function() checks, printed = loadChecks() end)

    -- A visible region on the content with text, top to top - 12.
    local function at(label, top, kind)
        return region({ left = 16, right = 40, top = top, bottom = top - 12 }, {
            GetObjectType = function() return kind or "FontString" end,
            IsVisible = function() return true end,
            GetText = function() return label end,
        })
    end

    -- Rows "1." to "n." 20 px apart from 600 down, except where tops says.
    local function rows(n, tops)
        local list = {}
        for i = 1, n do list[i] = at(i .. ".", (tops or {})[i] or (620 - 20 * i)) end
        return list
    end

    local function content(regions, children)
        local c = region({ left = 0, right = 600, top = 1000, bottom = -900 })
        function c.GetRegions() return unpack(regions) end
        function c.GetChildren() return unpack(children or {}) end
        return c
    end

    it("passes rows drawn top to bottom with the button below the last (white)", function()
        local line = checks.RowsInOrder(content(rows(30), { at("Preview random", -20, "Button") }), "Buff Back tab",
            "Preview random")
        assert.are.equal('LAYOUT Buff Back tab message rows: 1. to 30. in order top to bottom, then "Preview random"',
            line)
        assert.are.same({ line }, printed)
    end)

    it("fails a row left in the last tab's place, above the row before it (black)", function()
        -- As the simulator left Buff Thanks: 17. moved down to 280, 18. stayed at 440.
        local err = fails(function()
            checks.RowsInOrder(content(rows(30, { [17] = 280, [18] = 440 }), { at("Preview random", -20, "Button") }),
                "Buff Thanks tab", "Preview random")
        end)
        assert.truthy(err:find("18. at 440 is not below 17. at 280", 1, true), err)
        assert.truthy(err:find("the layout is stale or out of order", 1, true), err)
    end)

    it("fails a row drawn at the same place as the row before it (black)", function()
        local err = fails(function()
            checks.RowsInOrder(content(rows(30, { [18] = 280 }), { at("Preview random", -20, "Button") }),
                "Guild Join tab", "Preview random")
        end)
        assert.truthy(err:find("18. at 280 is not below 17. at 280", 1, true), err)
    end)

    it("compares a row past an unreadable one with the last row read (black)", function()
        local list = rows(3, { [3] = 650 })
        list[2].GetTop = function() error("no") end
        local err = fails(function()
            checks.RowsInOrder(content(list, { at("Preview random", 0, "Button") }), "tab", "Preview random")
        end)
        assert.truthy(err:find("3. at 650 is not below 1. at 600", 1, true), err)
        -- And the button with the last row read, when the last row can't be.
        list = rows(3)
        list[3].GetTop = function() error("no") end
        err = fails(function()
            checks.RowsInOrder(content(list, { at("Preview random", 590, "Button") }), "tab", "Preview random")
        end)
        assert.truthy(err:find('"Preview random" at 590 is not below 2. at 580', 1, true), err)
    end)

    it("reads only the rows and the visible button, not other text with numbers or a hidden copy (white)", function()
        local list = rows(30)
        -- Other lines with numbers, out of the rows' order.
        list[#list + 1] = at("Offer for (minutes): 10", 900)
        list[#list + 1] = at("10", 900)
        local hidden = at("Preview random", 500, "Button")
        hidden.IsVisible = function() return false end
        local line = checks.RowsInOrder(content(list, { at("Preview random", -20, "Button"), hidden }), "Buff Back tab",
            "Preview random")
        assert.are.equal('LAYOUT Buff Back tab message rows: 1. to 30. in order top to bottom, then "Preview random"',
            line)
    end)

    it("fails a button left above the last row (black)", function()
        local err = fails(function()
            checks.RowsInOrder(content(rows(30), { at("Preview random", 154, "Button") }), "Party Join tab",
                "Preview random")
        end)
        assert.truthy(err:find('"Preview random" at 154 is not below 30. at 20', 1, true), err)
    end)

    it("fails when the rows or the button can't be read or found, rather than passing (black)", function()
        local unreadable = rows(3)
        unreadable[2].GetTop = function() error("no") end
        local err = fails(function()
            checks.RowsInOrder(content(unreadable, { at("Preview random", 0, "Button") }), "tab", "Preview random")
        end)
        assert.truthy(err:find("2. can't be read", 1, true), err)
        err = fails(function() checks.RowsInOrder(content(rows(3)), "tab", "Preview random") end)
        assert.truthy(err:find('"Preview random" can\'t be read', 1, true), err)
        err = fails(function() checks.RowsInOrder(content({ at("Heading", 900) }), "tab", "Preview random") end)
        assert.truthy(err:find("tab: no message rows", 1, true), err)
    end)

    -- A stand-in that records what is done to its anchors.
    local function anchored(name, points, log)
        local r = { points = points }
        function r.GetNumPoints() return #r.points end
        function r.GetPoint(_, i) return unpack(r.points[i], 1, 5) end
        function r.ClearAllPoints() r.points = {}; log[#log + 1] = name .. " clear" end
        function r.SetPoint(_, ...) r.points[#r.points + 1] = { ... }; log[#log + 1] = name .. " set" end
        function r.GetTop() log[#log + 1] = name .. " read"; return 1 end
        function r.GetBottom() return 0 end
        return r
    end

    it("sets every region's anchors again, the same, in order, laying each out before the next (white)", function()
        local log = {}
        local first = anchored("1.", { { "TOPLEFT", "header", "BOTTOMLEFT", 0, -10 } }, log)
        local second = anchored("2.", { { "TOPLEFT", first, "BOTTOMLEFT", 0, -8 } }, log)
        local button = anchored("Preview", { { "TOPLEFT", second, "BOTTOMLEFT", 0, -16 },
            { "RIGHT", "content", "RIGHT", -24, 0 } }, log)
        local loose = anchored("loose", {}, log)
        checks.Settle(content({ first, second, loose }, { button }))
        assert.are.same({ { "TOPLEFT", "header", "BOTTOMLEFT", 0, -10 } }, first.points)
        assert.are.same({ { "TOPLEFT", first, "BOTTOMLEFT", 0, -8 } }, second.points)
        assert.are.same({ { "TOPLEFT", second, "BOTTOMLEFT", 0, -16 }, { "RIGHT", "content", "RIGHT", -24, 0 } },
            button.points)
        local once = { "1. clear", "1. set", "1. read", "2. clear", "2. set", "2. read",
            "Preview clear", "Preview set", "Preview set", "Preview read" }
        local twice = {}
        for _ = 1, 2 do for _, step in ipairs(once) do twice[#twice + 1] = step end end
        assert.are.same(twice, log, "a region with no anchors is left alone")
    end)
end)

describe("UI simulator layout check at more than one resolution (OnScreen, #148)", function()
    -- A screen of the given pixel size, as the simulator's UIParent answers it
    -- at scale 1: one canvas unit a pixel (src/bin/wow_sim/gui_commands.rs).
    local function atResolution(width, height)
        return loadChecks({
            GetPhysicalScreenSize = function() return width, height end,
            UIParent = {
                GetWidth = function() return width end,
                GetHeight = function() return height end,
                GetEffectiveScale = function() return 1 end,
            },
        })
    end

    -- A frame at scale 1 with these edges.
    local function frameAt(left, right, bottom, top)
        local f = region({ left = left, right = right, bottom = bottom, top = top })
        f.GetEffectiveScale = function() return 1 end
        return f
    end

    it("names the resolution in each LAYOUT line (white)", function()
        for _, size in ipairs({ { 1024, 768 }, { 1920, 1080 } }) do
            local checks, printed = atResolution(size[1], size[2])
            checks.OnScreen(frameAt(100, 300, 100, 200), "panel")
            local expected = ("LAYOUT [%dx%d] panel: 100..300 x 100..200, screen %d x %d"):format(
                size[1], size[2], size[1], size[2])
            assert.are.same({ expected }, printed)
        end
    end)

    it("fails a frame that is off screen at 1920 x 1080 and on screen at 2560 x 1440 (black)", function()
        local frame = frameAt(1800, 1925, 100, 200)
        local err = fails(function() atResolution(1920, 1080).OnScreen(frame, "right edge") end)
        assert.truthy(err:find("screen 1920 x 1080", 1, true) and err:find("off the screen", 1, true), err)
        atResolution(2560, 1440).OnScreen(frame, "right edge")
    end)

    it("passes at 1920 x 1080 a frame that is off screen at 1024 x 768, so each size is judged on its own (black)", function()
        local frame = frameAt(1000, 1100, 700, 800)
        local err = fails(function() atResolution(1024, 768).OnScreen(frame, "wide") end)
        assert.truthy(err:find("off the screen", 1, true), err)
        atResolution(1920, 1080).OnScreen(frame, "wide")
    end)

    it("leaves the line as it was when the client gives a width and no height (black)", function()
        local checks, printed = loadChecks({
            GetPhysicalScreenSize = function() return 1920 end,
            UIParent = {
                GetWidth = function() return 1920 end, GetHeight = function() return 1080 end,
                GetEffectiveScale = function() return 1 end,
            },
        })
        checks.OnScreen(frameAt(0, 100, 0, 100), "panel")
        assert.is_truthy(printed[1]:find("^LAYOUT panel: "), printed[1])
    end)

    it("leaves the line as it was where the client can't give a size, as in these specs (white)", function()
        local checks, printed = loadChecks({
            UIParent = {
                GetWidth = function() return 1024 end, GetHeight = function() return 768 end,
                GetEffectiveScale = function() return 1 end,
            },
        })
        checks.OnScreen(frameAt(0, 100, 0, 100), "panel")
        assert.is_truthy(printed[1]:find("^LAYOUT panel: "), printed[1])
    end)
end)

-- The walkthrough's checks (#47): its text area lies across inside its
-- scroll frame, and the row a step scrolls to is in the panel's view, above
-- the walkthrough's window.
describe("UI simulator layout checks for the walkthrough (AcrossInside, RowInView, #47)", function()
    local checks, printed

    before_each(function() checks, printed = loadChecks() end)

    it("passes a text area inside its scroll frame across, however far it runs down (white)", function()
        checks.AcrossInside(region({ left = 14, right = 426, top = 200, bottom = 40 }),
            region({ left = 14, right = 414, top = 200, bottom = -300 }), "area")
        assert.are.equal("LAYOUT area: 14..414 across, inside 14..426", printed[1])
    end)

    it("fails a text area wider than its scroll frame, on either side (black)", function()
        local outer = region({ left = 14, right = 426, top = 200, bottom = 40 })
        local err = fails(function() checks.AcrossInside(outer, region({ left = 14, right = 440 }), "area") end)
        assert.is_truthy(err:find("runs out of its frame", 1, true), err)
        err = fails(function() checks.AcrossInside(outer, region({ left = 2, right = 400 }), "area") end)
        assert.is_truthy(err:find("runs out of its frame", 1, true), err)
    end)

    it("says when the edges can't be read, and fails nothing (black)", function()
        checks.AcrossInside(region({}), region({ left = 0, right = 1 }), "area")
        assert.are.equal("LAYOUT area: edges can't be read here", printed[1])
        checks.RowInView(region({}), region({ top = 700, bottom = 40 }), region({ top = 350 }), "row")
        assert.are.equal("LAYOUT row: edges can't be read here", printed[2])
    end)

    local scroll = region({ top = 700, bottom = 40 })
    local walkthrough = region({ top = 350, bottom = 110 })

    it("passes a row in the panel's view, above the walkthrough (white)", function()
        checks.RowInView(region({ top = 690, bottom = 676 }), scroll, walkthrough, "row")
        assert.are.equal("LAYOUT row: row 676..690, panel's view 40..700, walkthrough's top 350", printed[1])
    end)

    it("fails a row scrolled out of view, or under the walkthrough (black)", function()
        local err = fails(function() checks.RowInView(region({ top = 760, bottom = 746 }), scroll, walkthrough, "row") end)
        assert.is_truthy(err:find("scrolled out of view", 1, true), err)
        err = fails(function() checks.RowInView(region({ top = 30, bottom = 16 }), scroll, walkthrough, "row") end)
        assert.is_truthy(err:find("scrolled out of view", 1, true), err)
        local tall = region({ top = 685, bottom = 110 })
        err = fails(function() checks.RowInView(region({ top = 690, bottom = 676 }), scroll, tall, "row") end)
        assert.is_truthy(err:find("under the walkthrough", 1, true), err)
    end)

    it("says how far the panel is scrolled, of how far it can be, where the client says (white)", function()
        local scrolled = region({ top = 700, bottom = 40 }, {
            GetVerticalScroll = function() return 512 end, GetVerticalScrollRange = function() return 1300 end,
        })
        checks.RowInView(region({ top = 690, bottom = 676 }), scrolled, walkthrough, "row")
        assert.are.equal("LAYOUT row: row 676..690, panel's view 40..700, walkthrough's top 350, scrolled 512 of 1300",
            printed[1])
    end)

    -- A scroll frame as the simulator reads one scrolled by 489: its scroll
    -- child's top reads as the view's own, unscrolled, or (game) 489 above.
    local function scrolledBy(childTop)
        local child = region({ top = childTop, bottom = childTop - 1944 })
        return region({ top = 678, bottom = 85 }, {
            GetVerticalScroll = function() return 489 end, GetVerticalScrollRange = function() return 1944 end,
            GetScrollChild = function() return child end,
        })
    end

    it("adds back a scroll the client's reading leaves out, and only that (white)", function()
        checks.RowInView(region({ top = 177, bottom = 165 }), scrolledBy(678), walkthrough, "row")
        assert.are.equal("LAYOUT row: row 654..666, panel's view 85..678, walkthrough's top 350, scrolled 489 of 1944"
            .. " (489 of it added back: the client read the row unscrolled)", printed[1])
        -- In the game the child's top is already 489 above the view's, and the row reads where it's drawn.
        checks.RowInView(region({ top = 666, bottom = 654 }), scrolledBy(678 + 489), walkthrough, "row")
        assert.are.equal("LAYOUT row: row 654..666, panel's view 85..678, walkthrough's top 350, scrolled 489 of 1944",
            printed[2])
        -- A child reading higher still takes nothing away.
        checks.RowInView(region({ top = 666, bottom = 654 }), scrolledBy(678 + 539), walkthrough, "row")
        assert.are.equal("LAYOUT row: row 654..666, panel's view 85..678, walkthrough's top 350, scrolled 489 of 1944",
            printed[3])
        -- Read unscrolled with no scroll at all, the row stays where it reads, and fails.
        local err = fails(function()
            checks.RowInView(region({ top = 177, bottom = 165 }), region({ top = 678, bottom = 85 }, {
                GetVerticalScroll = function() return 0 end, GetVerticalScrollRange = function() return 1944 end,
                GetScrollChild = function() return region({ top = 678, bottom = -1266 }) end,
            }), walkthrough, "row")
        end)
        assert.is_truthy(err:find("isn't scrolled to the top of the view", 1, true), err)
    end)

    it("fails a row in view but not scrolled to the top, as an unscrolled panel leaves it (black)", function()
        checks.RowInView(region({ top = 660, bottom = 646 }), scroll, walkthrough, "row")
        local err = fails(function() checks.RowInView(region({ top = 659, bottom = 645 }), scroll, walkthrough, "row") end)
        assert.is_truthy(err:find("isn't scrolled to the top of the view", 1, true), err)
    end)
end)

-- #482: a scrolling page's content ends at its last shown row plus 16 px,
-- and has a scroll bar only when it is taller than its view (ScrollFits).
-- The stand-ins give every edge, so the expected answer comes from these
-- numbers, not from the check.
describe("UI simulator layout check (ScrollFits, #482)", function()
    local checks, printed

    before_each(function() checks, printed = loadChecks() end)

    local function row(bottom, fields, methods)
        fields = fields or {}
        local r = region({ left = 0, right = 100, top = bottom + 20, bottom = bottom }, methods)
        r.IsShown = function() return fields.hidden ~= true end
        r.GetFrameStrata = function() return fields.strata or "MEDIUM" end
        r.floating = fields.floating
        return r
    end

    -- content: top 1000; rows, a view height and whether the bar shows.
    local function page(contentBottom, rows, view, barShown)
        local onShows = 0
        local scroll = {
            GetObjectType = function() return "ScrollFrame" end,
            GetHeight = function() return view end,
            GetVerticalScrollRange = function() return 1000 - contentBottom end, -- as the simulator misreads it
            ScrollBar = { IsShown = function() return barShown end },
            GetScript = function(_, name) return name == "OnShow" and function() onShows = onShows + 1 end or nil end,
        }
        local content = region({ left = 0, right = 600, top = 1000, bottom = contentBottom })
        content.GetParent = function() return scroll end
        content.GetFrameStrata = function() return "MEDIUM" end
        content.GetChildren = function() return unpack(rows) end
        content.GetRegions = function() return end
        return content, function() return onShows end
    end

    it("passes a page ending 16 px below its last row, its bar shown as it is taller than its view", function()
        local content = page(400, { row(600), row(416) }, 500, true)
        local line = checks.ScrollFits(content, "page")
        assert.are.equal("LAYOUT page scroll: 16 px below its last row (most 16), content 600, view 500, "
            .. "so a range of 100 (the simulator reads 600), scroll bar shown", line)
        assert.are.same({ line }, printed)
    end)

    it("passes a page that fits its view, with no scroll bar", function()
        local line = checks.ScrollFits(page(700, { row(716) }, 500, false), "short page")
        assert.truthy(line:find("content 300, view 500, so a range of 0", 1, true), line)
    end)

    it("fails an empty tail: 40 px below the last row", function()
        local err = fails(function() checks.ScrollFits(page(400, { row(440) }, 500, true), "page") end)
        assert.truthy(err:find("40 px below its last row (most 16)", 1, true), err)
        assert.truthy(err:find("it scrolls into an empty pane", 1, true), err)
    end)

    it("fails a last row below the content's bottom", function()
        local err = fails(function() checks.ScrollFits(page(400, { row(390) }, 500, true), "page") end)
        assert.truthy(err:find("its last row is cut off", 1, true), err)
    end)

    it("fails a scroll bar on a page that fits, and none on a page that scrolls", function()
        local err = fails(function() checks.ScrollFits(page(700, { row(716) }, 500, true), "page") end)
        assert.truthy(err:find("a page that fits shows a scroll bar", 1, true), err)
        err = fails(function() checks.ScrollFits(page(400, { row(416) }, 300, false), "page") end)
        assert.truthy(err:find("a page that scrolls hides its scroll bar", 1, true), err)
    end)

    it("leaves out hidden rows and a list drawn above the rows", function()
        local rows = {
            row(416),
            row(100, { hidden = true }),
            row(100, { floating = true, strata = "DIALOG" }), -- the who-gets list, open
        }
        local line = checks.ScrollFits(page(400, rows, 500, true), "page")
        assert.truthy(line:find("16 px below its last row", 1, true), line)
    end)

    it("leaves out a frame covering the content, so an empty tail behind it still fails", function()
        local capture = row(400, { floating = true }) -- the key capture: the content's own edges
        capture.GetTop = function() return 1000 end
        local err = fails(function() checks.ScrollFits(page(400, { row(440), capture }, 500, true), "page") end)
        assert.truthy(err:find("40 px below its last row", 1, true), err)
        assert.truthy(err:find("it scrolls into an empty pane", 1, true), err)
    end)

    it("still counts a row marked floating by mistake: same strata, inside the content", function()
        local err = fails(function()
            checks.ScrollFits(page(400, { row(416), row(200, { floating = true }) }, 500, true), "page")
        end)
        assert.truthy(err:find("its last row is cut off", 1, true), err)
    end)

    it("knows a scrolling page's content from any other frame", function()
        assert.is_true(checks.IsScrolled((page(400, {}, 500, true))))
        assert.is_false(checks.IsScrolled(region({})))
    end)

    it("PushedDownInside checks a scrolling page's content with ScrollFits, sized again first", function()
        local content, onShows = page(400, { row(440) }, 500, true)
        local err = fails(function() checks.PushedDownInside(content, "page") end)
        assert.truthy(err:find("LAYOUT page scroll: 40 px below its last row", 1, true), err)
        assert.are.equal(1, onShows(), "the scroll frame wasn't shown again to size the content")
    end)
end)
