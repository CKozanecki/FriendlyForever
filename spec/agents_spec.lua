-- Spec: #183, #186, #217, #237, #345, #637
-- The drift check for the agents' instruction files. AGENTS.md holds the rules
-- every product follows; CLAUDE.md imports it and adds only Claude's own.
-- Codex reads AGENTS.md (or an AGENTS.override.md, which Claude never reads)
-- up to a size cap. The Codex trial is paused (#183, 2026-11-14), and these
-- checks stay so it can restart without rework. See docs/agent-facts.md.
local wow = require("spec.support.wow")

-- Codex's project_doc_max_bytes default (docs/agent-facts.md).
local CODEX_MAX_BYTES = 32 * 1024

local function splitLines(text)
    local list = {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do list[#list + 1] = (line:gsub("\r$", "")) end
    return list
end

-- The headings of AGENTS.md's safety section: the section's own, and each
-- rule's bold label, such as "Casting:" or "The owner merges.".
local function safetyHeadings(agents)
    local headings, inSection = {}, false
    for _, line in ipairs(splitLines(agents)) do
        local heading = line:match("^##%s+(.-)%s*$")
        if heading then
            inSection = heading == "Standards and safety"
            if inSection then headings[#headings + 1] = heading end
        elseif inSection then
            local label = line:match("^%- %*%*(.-)%*%*")
            if label then headings[#headings + 1] = label end
        end
    end
    return headings
end

-- What's wrong with the pair, as a list. overrides lists every
-- AGENTS.override.md found in the tree.
local function driftProblems(claude, agents, overrides)
    local problems = {}
    local imported = false
    for _, line in ipairs(splitLines(claude)) do
        if line:match("^@AGENTS%.md%s*$") then imported = true end
    end
    if not imported then problems[#problems + 1] = "CLAUDE.md doesn't import @AGENTS.md" end

    local headings = safetyHeadings(agents)
    if #headings < 2 then problems[#problems + 1] = "AGENTS.md has no Standards and safety rules" end
    for at, heading in ipairs(headings) do
        local repeated
        if at == 1 then
            for _, line in ipairs(splitLines(claude)) do
                local title = line:match("^#+%s+(.-)%s*$")
                if title and title:lower() == heading:lower() then repeated = true end
            end
        else
            repeated = claude:find("**" .. heading .. "**", 1, true)
        end
        if repeated then problems[#problems + 1] = "CLAUDE.md repeats AGENTS.md's safety heading: " .. heading end
    end

    for _, path in ipairs(overrides) do problems[#problems + 1] = "AGENTS.override.md exists: " .. path end

    if #agents > CODEX_MAX_BYTES then
        problems[#problems + 1] = ("AGENTS.md is %d bytes, over Codex's cap of %d"):format(#agents, CODEX_MAX_BYTES)
    end
    return problems
end

-- Every AGENTS.override.md under root, tracked or not. Other sessions'
-- worktrees in .claude/worktrees are checkouts of their own, checked there.
local function findOverrides(root)
    local found = {}
    local p = io.popen('cd "' .. root .. '" && find . -path ./.git -prune -o -path ./.claude/worktrees -prune'
        .. ' -o -name AGENTS.override.md -print')
    for line in p:read("*a"):gmatch("[^\n]+") do found[#found + 1] = line end
    p:close()
    return found
end

describe("the agents' instruction files", function()
    local claude = wow.readFile("CLAUDE.md")
    local agents = wow.readFile("AGENTS.md")

    it("pass the drift check: CLAUDE.md imports AGENTS.md, repeats no safety heading, no override, under the cap",
        function()
            assert.are.same({}, driftProblems(claude, agents, findOverrides(wow.ROOT)))
        end)

    it("AGENTS.md holds the shared rules and the handoff format, and no Codex-only rules while the trial is paused (#183)", function()
        for _, heading in ipairs({ "Start here", "Standards and safety", "Shared knowledge", "Starting and stopping",
            "Issues and specs", "Pull requests", "Several sessions at once", "Reviews", "Tests" }) do
            assert.is_truthy(agents:find("\n## " .. heading .. "\n", 1, true), heading)
        end
        assert.is_falsy(agents:find("\n#+%s*Codex%s*\n"), "no Codex section, at any heading level, while the trial is paused")
        assert.is_truthy(agents:find("### Handoff · <product> <model as served> · <UTC time>\n"
            .. "  - State: done | partial | blocked\n  - Branch / commit / PR:\n  - Done:\n  - Left:\n"
            .. "  - Next session must know:\n", 1, true), "the handoff format")
        assert.is_truthy(agents:find("**[CONTRIBUTING.md](CONTRIBUTING.md) is the source of truth.**", 1, true))
        assert.is_truthy(agents:find("the Codex trial is paused", 1, true), "the pause is recorded")
        assert.is_falsy(agents:find("Agent: codex", 1, true), "no Codex commit trailer")
        assert.is_falsy(agents:find("codex/", 1, true), "no codex/ branch rule, however it is written")
        assert.is_falsy(claude:find("AGENTS.md's \"Codex\"", 1, true), "CLAUDE.md points to no Codex section")
        assert.is_truthy(agents:find("name each one `claude/<issue>-<what-it-does>`", 1, true), "the branch prefix")
    end)

    it("AGENTS.md records the owner's word about the game as fact, never hedged (#237)", function()
        assert.is_truthy(agents:find("**The owner's word about the game is a fact.** Record it as a fact, with the owner"
            .. " as the source. Never write \"the owner believes\", \"on the owner's belief\" or a similar hedge in"
            .. " player-facing text or docs.", 1, true))
        assert.is_truthy(agents:find("checks the official patch notes first and tells the coordinator before writing"
            .. " anything public; it doesn't ask the owner to prove it and doesn't publish the doubt", 1, true))
        local _, count = agents:gsub("The owner's word about the game is a fact", "")
        assert.are.equal(1, count)
        assert.is_falsy(claude:find("word about the game is a fact", 1, true), "written once, not repeated in CLAUDE.md")
    end)

    it("CLAUDE.md records the owner's research rule once, under Models and effort (white)", function()
        local _, count = claude:gsub("Research facts with cheap `haiku` subagents", "")
        assert.are.equal(1, count)
        assert.is_truthy(claude:find("It doesn't guess or assume Classic values. What research can't settle is handled"
            .. " as CONTRIBUTING.md's [Unconfirmed game facts](CONTRIBUTING.md#unconfirmed-game-facts) says.", 1, true))
        assert.is_truthy(claude:find("many calls are fine. Split research by question and by source across as many of"
            .. " them as it needs, in parallel (the owner, 2027-01-02: research is cheap). This covers research only,"
            .. " not developer sessions or reviews, and [Plan limits](#plan-limits) still apply.", 1, true))
        assert.is_truthy(claude:find("They answer questions about the game, not only look facts up",
            1, true))
        assert.is_falsy(agents:find("cheap `haiku` subagents", 1, true), "written once, not repeated in AGENTS.md")
    end)

    it("CLAUDE.md lets a developer research its code with subagents that only gather information (white)", function()
        local _, count = claude:gsub("%*%*Research the code too%*%*", "")
        assert.are.equal(1, count)
        assert.is_truthy(claude:find("a developer may also use research subagents to learn the best way to write,"
            .. " optimize or improve its code. They only gather information: they never edit files, commit, push or"
            .. " post, and never work on the change alongside the developer, who decides and writes the code. They"
            .. " don't replace either review.", 1, true))
        assert.is_falsy(agents:find("Research the code too", 1, true), "written once, not repeated in AGENTS.md")
    end)

    it("CLAUDE.md says research subagents never attach a repository, once, under Models and effort (white)", function()
        local _, count = claude:gsub("Research subagents may read public repositories", "")
        assert.are.equal(1, count)
        assert.is_truthy(claude:find("but never call `add_repo`; only the coordinator attaches a repository, with the"
            .. " owner's OK", 1, true))
        assert.is_falsy(agents:find("Research subagents may read", 1, true), "written once, not repeated in AGENTS.md")
    end)

    it("CLAUDE.md says how to wait for CI, once, and after-merge points to it (white)", function()
        local _, count = claude:gsub("%*%*Waiting for CI%*%*", "")
        assert.are.equal(1, count)
        assert.is_truthy(claude:find("never wait with a long timed check-in. Subscribe to the PR's activity with the"
            .. " remote tool `subscribe_pr_activity` right after opening it, or when you take one over", 1, true))
        assert.is_falsy(claude:find("gh api repos", 1, true), "no gh command: sessions may use gh only for search")
        assert.is_truthy(claude:find("A timed check-in is only a fallback for a job that hangs.", 1, true))
        assert.is_falsy(agents:find("Waiting for CI", 1, true), "written once, not repeated in AGENTS.md")
        assert.is_truthy(wow.readFile(".claude/skills/after-merge/SKILL.md"):find("subscribe to the PR's activity first if you"
            .. " aren't yet", 1, true))
    end)

    it("CLAUDE.md keeps only Claude's own sections", function()
        local sections = {}
        for heading in claude:gmatch("\n## ([^\n]*)") do sections[#sections + 1] = heading end
        assert.are.same({ "Agents and skills", "Coordinating sessions", "Plan limits", "Models and effort",
            "Review records" }, sections)
    end)

    describe("the drift check fails", function()
        local overrides = {}

        it("when CLAUDE.md doesn't import AGENTS.md", function()
            for _, text in ipairs({
                (claude:gsub("\n@AGENTS%.md\n", "\n\n")),
                (claude:gsub("\n@AGENTS%.md\n", "\nSee @AGENTS.md for the rules.\n")),
                (claude:gsub("\n@AGENTS%.md\n", "\n@AGENTS.md.bak\n")),
            }) do
                assert.are_not.equal(claude, text)
                assert.are.same({ "CLAUDE.md doesn't import @AGENTS.md" }, driftProblems(text, agents, overrides))
            end
        end)

        it("when a safety heading from AGENTS.md appears again in CLAUDE.md", function()
            local headings = safetyHeadings(agents)
            assert.is_true(#headings >= 10, "found " .. #headings .. " safety headings")
            for at, heading in ipairs(headings) do
                local copies = at == 1 and { "\n## " .. heading:upper() .. "\n", "\n### " .. heading .. "\n",
                    "\n# " .. heading .. "  \n" } or { "\n- **" .. heading .. "** copied.\n" }
                for _, copy in ipairs(copies) do
                    assert.are.same({ "CLAUDE.md repeats AGENTS.md's safety heading: " .. heading },
                        driftProblems(claude .. copy, agents, overrides), copy)
                end
            end
        end)

        it("when AGENTS.md loses its safety section", function()
            local stripped = agents:gsub("\n## Standards and safety\n", "\n## Safety notes\n")
            assert.are.same({ "AGENTS.md has no Standards and safety rules" },
                driftProblems(claude, stripped, overrides))
        end)

        it("when an AGENTS.override.md exists anywhere in the repo", function()
            local root = os.tmpname()
            os.remove(root)
            assert.is_true(os.execute('mkdir -p "' .. root .. '/a/b" "' .. root .. '/.git/x"') == 0)
            assert.are.same({}, findOverrides(root))
            for _, path in ipairs({ "a/b/AGENTS.override.md", ".git/x/AGENTS.override.md" }) do
                local f = assert(io.open(root .. "/" .. path, "w"))
                f:write("override\n")
                f:close()
            end
            local found = findOverrides(root)
            os.execute('rm -rf "' .. root .. '"')
            assert.are.same({ "./a/b/AGENTS.override.md" }, found)
            assert.are.same({ "AGENTS.override.md exists: ./a/b/AGENTS.override.md" },
                driftProblems(claude, agents, found))
        end)

        -- The cap is written out here, and read from docs/agent-facts.md, so
        -- neither the constant nor the recorded source can move alone.
        it("when AGENTS.md is over Codex's size cap of 32768 bytes, as docs/agent-facts.md records", function()
            local facts = wow.readFile("docs/agent-facts.md")
            assert.are.equal("32768", facts:match("32 KiB %((%d+) bytes%)"))
            assert.is_truthy(facts:find("fails if `AGENTS.md` is over 32768 bytes", 1, true))
            local padded = agents .. ("x"):rep(32768 - #agents)
            assert.are.equal(32768, #padded)
            assert.are.same({}, driftProblems(claude, padded, overrides))
            assert.are.same({ "AGENTS.md is 32769 bytes, over Codex's cap of 32768" },
                driftProblems(claude, padded .. "x", overrides))
        end)
    end)
end)

-- The two review-saving rules (#217) are written once, in CONTRIBUTING.md,
-- and every other rule file points there instead of restating them.
describe("the review-saving rules", function()
    local function flat(path) return (wow.readFile(path):gsub("%s+", " ")) end
    local contributing = flat("CONTRIBUTING.md")
    local LINK = "CONTRIBUTING.md#review-loops"

    it("are written once in CONTRIBUTING.md, with the proof and the exceptions", function()
        for _, text in ipairs({
            "**A merge that touches none of the PR's files: CI only.**",
            "`git diff --name-only <old main>..<new main>`",
            "`git diff --name-only origin/main...HEAD`",
            "If the merge was clean (no conflict resolved) and the lists share no file",
            "puts both lists in the description",
            "The reviewers don't confirm.",
            "If any file is in both lists, or a conflict was resolved, the reviewers confirm the merge and the"
                .. " resolution only",
            "**A docs-only pull request: CI plus one review.**",
            "the `lua-architect` and `lua-tester` files run as a single pass",
            "It has no mutation pass and no second loop.",
            "Any `*.lua` change outside comments, any `*.toc` or `*.xml` change and any workflow file is never"
                .. " docs-only",
            "a code PR still gets both review loops once",
            "An approved review is never repeated",
            "**Mutation checks are for safety-critical code only (#217).**",
            "code where a mistake could cast wrongly, mishandle a secret value, or damage saved settings",
            "The testing reviewer checks that list and the tests, and doesn't repeat the list",
            "3 to 5 targeted mutations of its own",
            "A merge confirmation mutates only the lines the merge changed or resolved.",
        }) do
            local _, count = contributing:gsub(text:gsub("%p", "%%%0"), "")
            assert.are.equal(1, count, text)
        end
    end)

    it("are referenced, not restated, by the rules, skills and agent files", function()
        for _, path in ipairs({ "AGENTS.md", ".claude/skills/after-merge/SKILL.md",
            ".claude/skills/coordinator/SKILL.md", ".claude/agents/lua-architect.md",
            ".claude/agents/lua-tester.md" }) do
            local text = flat(path)
            assert.is_truthy(text:find(LINK, 1, true), path .. " doesn't point to the rules")
            assert.is_falsy(text:find("A docs-only pull request: CI plus one review", 1, true), path .. " restates")
            assert.is_falsy(text:find("A merge that touches none of the PR's files: CI only", 1, true), path .. " restates")
            assert.is_falsy(text:find("One combined pass for a merge whose changes don't overlap", 1, true), path .. " restates")
            assert.is_falsy(text:find("Parallel reviews for a PR that isn't safety-critical", 1, true), path .. " restates")
        end
    end)

    it("define safety-critical code once, and AGENTS.md, the tester and the PR template point there", function()
        for _, path in ipairs({ "AGENTS.md", ".claude/agents/lua-tester.md", ".github/pull_request_template.md" }) do
            local text = flat(path)
            assert.is_truthy(text:find("CONTRIBUTING.md#review-loops", 1, true), path)
            assert.is_truthy(text:find("safety-critical", 1, true), path)
            assert.is_falsy(text:find("mishandle a secret value", 1, true), path .. " restates the definition")
        end
        assert.is_falsy(contributing:find("trivial conflict", 1, true), "no trivial-conflict exemption")
    end)

    it("have the skills say how to prove a merge is file-disjoint, and send overlaps and conflicts to the reviewers",
        function()
        for _, path in ipairs({ ".claude/skills/after-merge/SKILL.md", ".claude/skills/coordinator/SKILL.md" }) do
            local text = flat(path)
            assert.is_truthy(text:find("git diff --name-only <old main>..<new main>", 1, true), path)
            assert.is_truthy(text:find("git diff --name-only origin/main...HEAD", 1, true), path)
        end
        local afterMerge = flat(".claude/skills/after-merge/SKILL.md")
        assert.is_truthy(afterMerge:find("If a file is in both lists, or a conflict was resolved, the reviewers"
            .. " confirm the merge and the resolution only", 1, true))
        assert.is_truthy(flat("AGENTS.md"):find("the reviewers confirm the merge, unless it touches none of the PR's"
            .. " files", 1, true))
    end)

    it("never tell the testing reviewer to mutation-check every safety-critical line itself (#217)", function()
        local tester = flat(".claude/agents/lua-tester.md")
        assert.is_falsy(tester:find("Mutation-check every new or changed", 1, true))
        assert.is_falsy(tester:find("Run your own mutations only of the new safety-critical lines", 1, true))
        assert.is_falsy(tester:lower():find("mutate its lines too", 1, true))
        assert.is_truthy(tester:find("3 to 5 targeted mutations", 1, true))
        assert.is_truthy(tester:find("don't re-run the list", 1, true))
        assert.is_truthy(tester:find("developer's mutation list** from the PR", 1, true), "the tester is given the list")
        assert.is_truthy(flat("AGENTS.md"):find("change each new or changed line of it", 1, true))
        assert.is_truthy(flat(".github/pull_request_template.md"):find("every mutation with its result listed", 1, true))
        assert.is_truthy(flat(".claude/skills/after-merge/SKILL.md"):find("mutates only the lines the merge changed"
            .. " or resolved", 1, true))
        assert.is_truthy(flat("AGENTS.md"):find("mutates only the lines the merge changed or resolved", 1, true))
    end)

    it("write the owner's review speed-ups of 2026-11-14 once, and point to them (#217)", function()
        for _, text in ipairs({
            "**One combined pass for a merge whose changes don't overlap:**",
            "Overlapping hunks, or a conflict that was resolved, keep both loops.",
            "**Parallel reviews for a PR that isn't safety-critical.**",
            "the architecture and testing reviews may run at the same time",
            "If the architect requests changes, the tester re-checks only what changed.",
            "keeps the strict order: architecture first, then testing",
            "For a PR that changes only docs, CI, the test harness or UI text",
            "This list is wider than the mutation-check definition below",
            "a PR that changes anything beyond those four kinds keeps the strict order too",
            "`make setup` in a session is a no-op check",
        }) do
            local _, count = contributing:gsub(text:gsub("%p", "%%%0"), "")
            assert.are.equal(1, count, text)
        end
        local agents = flat("AGENTS.md")
        assert.is_truthy(agents:find("**Quick loops while coding:**", 1, true))
        assert.is_truthy(agents:find("Then run the full `make check`, with every spec and every seed, before the"
            .. " reviews", 1, true))
        assert.is_truthy(agents:find("except where CONTRIBUTING.md's [Review loops](CONTRIBUTING.md#review-loops) lets both run"
            .. " at once", 1, true))
        assert.is_falsy(agents:find("may have both run at once", 1, true), "AGENTS.md doesn't widen the rule")
        local tester = flat(".claude/agents/lua-tester.md")
        assert.is_falsy(tester:find("It comes after the Lua architect has approved.", 1, true), "the tester may run in parallel")
        assert.is_truthy(tester:find("it may run at the same time", 1, true))
        assert.is_truthy(flat(".claude/skills/after-merge/SKILL.md"):find("one combined pass confirms it instead", 1, true))
        assert.is_falsy(agents:find("keeps the strict order", 1, true), "AGENTS.md points to the rule, not restates it")
    end)
end)

-- The standing process (#345, owner: tried from 2026-11-14, kept on 2026-11-15): area batches, three or four
-- sessions, and drivers updating and merging their own PRs (auto-merge, or a
-- guarded squash merge). The rules are written once in CONTRIBUTING.md; the
-- others point there.
describe("the process rules (#345)", function()
    local function flat(path) return (wow.readFile(path):gsub("%s+", " ")) end
    local contributing = flat("CONTRIBUTING.md")
    local function once(text)
        local _, count = contributing:gsub(text:gsub("%p", "%%%0"), "")
        return count
    end
    local OTHERS = { "AGENTS.md", "CLAUDE.md", ".claude/skills/after-merge/SKILL.md",
        ".claude/skills/coordinator/SKILL.md", ".claude/skills/merge-order/SKILL.md",
        ".claude/agents/lua-architect.md", ".claude/agents/lua-tester.md" }

    it("CONTRIBUTING.md writes area batches once, as the standing rule, with the full safety rules once per batch (white)", function()
        local batches = contributing:match("### Area batches (.-) ## ") or ""
        for _, text in ipairs({
            "**The standing rule (#345; the maintainer tried it from 2026-11-14 and decided on 2026-11-15 to keep it).**",
            "**One session, one area, one branch.**",
            "works a list of related issues on one branch",
            "**One pull request, one review at the end.**",
            "lists each issue under its own heading, with its keyword",
            "and its acceptance criteria as a checklist",
            "The review loops run once, on the whole batch, and check each issue against its criteria.",
            "**Safety-critical areas keep the full rules, once per batch.**",
            "Both review loops, in order, and the mutation checks of [Review loops](#review-loops) apply",
            "the mutation list covers every safety-critical line any issue in it changed",
            "About three or four sessions run at a time, each on an area chosen so that no two batches change the same file.",
        }) do
            assert.is_truthy(batches:find(text, 1, true), "Area batches lost: " .. text)
            assert.are.equal(1, once(text), text)
        end
    end)

    it("CONTRIBUTING.md lets a driver merge only its own PR, and only when every stop holds (white, black)", function()
        local who = contributing:match("#### Who merges (.-) ## ") or ""
        for _, text in ipairs({
            "The maintainer; the coordinator, under its delegation on #182; and, as the maintainer decided on 2026-11-14 (#345), the session that drives an agent's pull request, for that pull request only.",
            "Each merges only when all of these stops hold:",
            "- the required `check` is green on the pull request's latest commit;",
            "- the branch is up to date with `main`, updated as [Only behind `main`](#only-behind-main) says;",
            "- both review loops have approved, or what [Review loops](#review-loops) allows for it, with every finding fixed;",
            "- it has no open question for the maintainer (#215);",
            "- it is [ready for review](#ready-for-review), and every review conversation is resolved.",
            "How a pull request merges, always as a squash merge:",
            "**Auto-merge first.** The driver turns on auto-merge once every stop holds except the green `check`,"
                .. " which GitHub then waits for",
            -- #351's second architecture review: a push made while auto-merge is
            -- on would merge unreviewed once `check` passed.
            "Auto-merge stays on only while those stops hold: the driver turns it off before any push to the branch"
                .. " (a fix, a merge of `main`), and turns it on again only when the stops hold once more.",
            "The one push it may stay on for is **Update branch** on a pull request only behind `main`, which brings in"
                .. " no file the pull request changes.",
            "**Already clean: merge directly.** When GitHub won't turn on auto-merge because the pull request can"
                .. " already merge, the driver merges it directly once every stop holds, giving the head commit it"
                .. " checked the stops on (`expectedHeadSha`), so a push made since then stops the merge.",
            "**The coordinator merges** when the only job still pending is a report-only one, or a session's own"
                .. " permission check blocks its merge. It checks every stop itself first and gives the head commit it"
                .. " checked (`expectedHeadSha`) too.",
            "Nobody approves, goes around the ruleset, or merges a pull request the stops don't cover. A driver merges"
                .. " only its own pull request.",
        }) do
            assert.is_truthy(who:find(text, 1, true), "Who merges lost: " .. text)
            assert.are.equal(1, once(text), text)
        end
    end)

    it("the other rule files point to the process rules instead of restating them (black)", function()
        for _, path in ipairs(OTHERS) do
            local text = flat(path)
            for _, copy in ipairs({ "Safety-critical areas keep the full rules", "One pull request, one review at the end",
                "the required `check` is green on the pull request's latest commit", "Who merges." }) do
                assert.is_falsy(text:find(copy, 1, true), path .. " restates: " .. copy)
            end
        end
        for _, path in ipairs({ "AGENTS.md", ".claude/skills/coordinator/SKILL.md" }) do
            local text = flat(path)
            assert.is_truthy(text:find("CONTRIBUTING.md#area-batches", 1, true), path .. " doesn't point to Area batches")
            assert.is_truthy(text:find("three or four sessions", 1, true), path .. " lost the session cap")
            assert.is_truthy(text:find("(#345)", 1, true), path .. " doesn't cite #345")
            assert.is_falsy(text:find("(a trial, #345)", 1, true), path .. " still marks #345 as a trial")
        end
        assert.is_truthy(flat("AGENTS.md"):find("About three or four sessions run at once, on areas chosen so that no"
            .. " two share a file.", 1, true))
        assert.is_truthy(flat(".claude/skills/coordinator/SKILL.md"):find("hold back a batch that overlaps a running"
            .. " one", 1, true))
    end)

    it("CLAUDE.md merges only its own PR, by auto-merge or a guarded squash merge, and never another way (white, black)",
        function()
        local claude = flat("CLAUDE.md")
        for _, text in ipairs({
            "- **Merging your PR** (#345), your own PR only, as CONTRIBUTING.md's [Who merges](CONTRIBUTING.md#who-merges)"
                .. " says. When it is only behind `main`, update it with the GitHub tool `update_pull_request_branch`,"
                .. " giving `expectedHeadSha`. Then:",
            "- **auto-merge:** once every stop holds except the green `check`, turn it on with `enable_pr_auto_merge`,"
                .. " `mergeMethod: SQUASH`. Turn it off (`disable_pr_auto_merge`) before any other push to the branch;",
            "- **already clean:** if that tool refuses because the PR can already merge, and every stop holds, call"
                .. " `merge_pull_request` with `merge_method: squash` and `expectedHeadSha` set to the head you checked the"
                .. " stops on;",
            "- **anything else:** if a report-only job is the only one pending, or your permission check blocks the"
                .. " merge, don't find another way: tell the coordinator, which merges it.",
            "you turned on auto-merge or merged your PR, or it needs the coordinator to merge it (say why);",
        }) do
            assert.is_truthy(claude:find(text, 1, true), text)
        end
        -- The coordinator merges only the two delegated cases, guarded the same
        -- way, and steps in on auto-merge without its stops (#351's testing review).
        local coordinator = flat(".claude/skills/coordinator/SKILL.md")
        for _, text in ipairs({
            "and merges a PR itself only when a report-only job is the only one pending or the driver's permission check"
                .. " blocks the merge, after checking every stop, with `merge_pull_request`, `merge_method: squash` and"
                .. " `expectedHeadSha` set to the head it checked.",
            "It steps in when something's off (auto-merge on while a stop other than the pending `check` fails, or on"
                .. " for two PRs that share a file): it turns that PR's auto-merge off (`disable_pr_auto_merge`) and tells"
                .. " its driver why.",
        }) do
            assert.is_truthy(coordinator:find(text, 1, true), "coordinator lost: " .. text)
        end
        assert.is_truthy(flat(".claude/skills/after-merge/SKILL.md"):find("8. **Merge:** once every stop in"
            .. " CONTRIBUTING.md's [Who merges](../../../CONTRIBUTING.md#who-merges) holds, turn auto-merge on again, or"
            .. " merge as CLAUDE.md's \"Merging your PR\" says.", 1, true), "after-merge merges before the stops hold")
        -- Every rule file that names the merge or update tool gives it the head
        -- it checked, so a push made since then stops it.
        for _, path in ipairs(OTHERS) do
            local text = flat(path)
            for _, tool in ipairs({ "merge_pull_request", "update_pull_request_branch" }) do
                for at in text:gmatch("()" .. tool) do
                    assert.is_truthy(text:sub(at, at + 140):find("`expectedHeadSha`", 1, true),
                        path .. " names " .. tool .. " without expectedHeadSha")
                end
            end
        end
    end)
end)
