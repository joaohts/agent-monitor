import Foundation

/// Checks the pure pieces behind the roster and the tiles: who is a standing
/// role, a passing worker or an empty role; the three groupings; folding; the
/// tile orders; the role-file excerpts; the recap record; the stats pass. The only files
/// involved are temporary ones this check writes itself.
@main
struct ValidateRoster {
    static var failures = 0

    static func check(_ ok: Bool, _ what: String, line: UInt = #line) {
        if !ok { failures += 1; print("FAIL (line \(line)): \(what)") }
    }

    static func names(_ entries: [RosterEntry]) -> [String] { entries.map(\.name) }

    @MainActor
    static func main() {
        let now = Fixtures.rosterNow
        let scene = Fixtures.rosterScene()
        let roster = scene.roster

        // ── Who is what ──
        let byName = Dictionary(uniqueKeysWithValues: roster.entries.map { ($0.name, $0) })
        check(roster.entries.count == 11, "eleven lines — got \(roster.entries.count)")
        check(byName["integrator"]?.kind == .role && byName["integrator"]?.tag == nil, "a persistent identity is a standing role")
        check(byName["catalog-filters-one-chip"]?.kind == .worker && byName["catalog-filters-one-chip"]?.tag == "worker",
              "a passing identity is a worker named by its alias")
        check(byName["storefront"]?.kind == .worker && byName["storefront"]?.nameIsFolder == true
              && byName["storefront"]?.tag == "worker, not on comms", "no comms identity: a worker named by its folder")
        let empty = byName["acme-logger"]
        check(empty?.state == .empty && empty?.id == "role:a_acme-logger" && empty?.sessionId == nil,
              "a persistent identity with nothing attached is an empty role")
        check(empty?.folder == "/Users/sample/orgs/acme" && empty?.windowId == Fixtures.backgroundWindow,
              "an empty role keeps the folder and window it was last seen in")
        check(empty?.durationText(at: now) == "since 09:12", "empty since — got \(empty?.durationText(at: now) ?? "nil")")
        check(empty?.rowDetail == "No session attached to this role", "empty role's second line")

        // An attached identity the app has no session for (a service) is not an empty role.
        var withService = scene
        withService.identities.append(RoleIdentity(id: "a_porter", alias: "porter", persistent: true, attached: true))
        check(!names(withService.roster.entries).contains("porter"), "an attached service identity is not listed")
        // A passing identity with nothing attached is nobody.
        withService.identities.append(RoleIdentity(id: "a_gone", alias: "gone", persistent: false, attached: false))
        check(!names(withService.roster.entries).contains("gone"), "a passing identity with no session is not listed")
        // A role is keyed by agent id: the alias shown follows the identity, not a stale event.
        var renamed = scene
        renamed.identities = renamed.identities.map {
            $0.id == "a_cto" ? RoleIdentity(id: $0.id, alias: "chief", persistent: true, attached: true) : $0
        }
        check(names(renamed.roster.entries).contains("chief") && !names(renamed.roster.entries).contains("cto"),
              "a renamed identity shows its new alias")

        // ── Rows ──
        check(byName["integrator"]?.rowDetail == "integrator · Wants to push the queue fix", "role row: folder · what it wants")
        check(byName["catalog-filters-one-chip"]?.rowDetail == "storefront · Merging the catalog filters into one chip",
              "row shows the recap's first sentence — got \(byName["catalog-filters-one-chip"]?.rowDetail ?? "nil")")
        check(byName["storefront"]?.rowDetail == "Fix the packaging switch so it keeps its state after a reload",
              "a worker named by its folder does not repeat it")
        check(byName["integrator"]?.durationText(at: now) == "2 min", "needs-you duration")
        check(byName["debugger"]?.durationText(at: now) == "40 s", "running for seconds — got \(byName["debugger"]?.durationText(at: now) ?? "nil")")
        check(byName["debugger"]?.showsSeconds(at: now) == true && byName["personal"]?.showsSeconds(at: now) == false,
              "only a fresh state needs a tick each second")
        check(byName["integrator"]?.command == "git push origin fix/joao/porter-queue-jam", "pending command while it needs you")
        check(byName["integrator"]?.now?.label == "NOW", "needs you: NOW")
        check(byName["catalog-filters-one-chip"]?.now?.label == "RECAP · 15:02", "recap label carries its time")
        check(byName["storefront"]?.now?.label == "LAST PROMPT", "no recap: last prompt, labelled")
        check(empty?.now?.label == "NO SESSION", "empty role label")
        let meta = byName["integrator"]?.metaLine(machine: "work-mac", windowName: "Work", now: now)
        check(meta == "work-mac · ~/integrator · Claude Code · window Work, tab 1 · attached 09:04", "meta line — got \(meta ?? "nil")")

        // ── Timeline ──
        let rows = byName["integrator"]?.timelineRows(now: now) ?? []
        check(rows.map(\.label) == ["Needs you", "Running", "Idle", "Attached to the role"], "timeline newest first — got \(rows.map(\.label))")
        check(rows.map { Durations.coarse($0.seconds) } == ["2 min", "14 min", "3 h 27 min", "2 h 36 min"],
              "each line lasts until the next — got \(rows.map { Durations.coarse($0.seconds) })")
        check(byName["storefront"]?.timelineRows(now: now).last?.label == "Session started", "a worker's first line")

        // ── Group by window ──
        let windows = roster.groups(by: .window)
        check(windows.map(\.title) == ["Work", "Assistants", "Background"], "named windows in naming order")
        check(windows.map(\.countText) == ["3 agents", "4 agents", "4 agents"], "counts")
        check(names(windows[0].entries) == ["integrator", "catalog-filters-one-chip", "storefront"], "tab order inside a window")
        check(names(windows[2].entries).last == "acme-logger", "the empty role is last in its window")
        check(roster.needsYouBanner == "1 agent is waiting on you.", "banner")
        check(roster.defaultSelection == "integrator", "the card opens on whoever needs you")

        // ── Folding ──
        let assistants = Roster.items(for: windows[1].entries, now: now)
        if case .folded(let folded)? = assistants.last {
            check(names(folded) == ["cto", "bridge"], "roles quiet for half an hour fold")
            check(Roster.foldedSummary(folded, now: now) == "cto, bridge · quiet since this morning",
                  "summary — got \(Roster.foldedSummary(folded, now: now))")
        } else { check(false, "Assistants ends in a folded line") }
        check(assistants.count == 3, "debugger and personal keep their rows")
        let background = Roster.items(for: windows[2].entries, now: now)
        if case .folded(let folded)? = background.first {
            check(Roster.foldedSummary(folded, now: now) == "routines, wpp-poller, globex-logger · quiet since 14:03",
                  "afternoon summary — got \(Roster.foldedSummary(folded, now: now))")
        } else { check(false, "Background starts with the folded line") }
        check(background.count == 2, "folded line, then the empty role")
        check(Roster.items(for: windows[1].entries, now: now, expanded: true).count == 4, "expanded shows every row")
        check(Roster.items(for: windows[1].entries, now: now, keep: "cto").count == 4, "a selected role is never folded away")
        check(Roster.items(for: windows[0].entries, now: now).count == 3, "workers never fold")
        let oneQuiet = windows[1].entries.filter { $0.name != "bridge" }
        check(Roster.items(for: oneQuiet, now: now).count == 3, "a single quiet role keeps its row")

        // ── Group by state and by folder ──
        let states = roster.groups(by: .state)
        check(states.map(\.title) == ["Needs you", "Running", "Idle", "Empty"], "state sections")
        check(states.map(\.entries.count) == [1, 2, 7, 1], "state counts — got \(states.map(\.entries.count))")
        let folders = roster.groups(by: .folder)
        check(folders.first { $0.title == "~/code-repos/storefront" }?.entries.count == 2, "two sessions share a folder")
        check(folders.contains { $0.title == "~/orgs/acme" }, "an empty role sits in its remembered folder")

        // ── Unnamed windows, no window ──
        var loose = Fixtures.rosterUnnamedWindow()
        var cursor = Fixtures.agent("cursor-1", folder: "elsewhere")
        cursor.source = .cursor
        loose.agents.append(cursor)
        let looseGroups = loose.roster.groups(by: .window)
        check(looseGroups.map(\.kind) == [.unnamedWindow(Fixtures.loggersWindow), .noWindow], "one block per unnamed window, then no window")
        check(Fixtures.rosterUnnamedWindow(named: true).roster.groups(by: .window).first?.kind == .namedWindow(Fixtures.loggersWindow),
              "once named it is a group")
        var orphaned = scene
        orphaned.windowNames.remove(Fixtures.backgroundWindow)
        orphaned.agents.removeAll { $0.windowId == Fixtures.backgroundWindow }
        check(orphaned.roster.entries.first { $0.name == "acme-logger" }?.windowId == nil,
              "an empty role whose window is gone has no window")

        // ── Subagents ──
        var withSub = scene
        var sub = Fixtures.agent("sub-1", folder: "integrator", status: .running)
        sub.parentSessionId = "integrator"; sub.agentType = "Explore"
        withSub.agents.append(sub)
        check(withSub.roster.entries.count == 11, "a subagent rides with its parent")

        // ── Tiles ──
        let tiles = Fixtures.rosterScene(tiles: true).roster
        let tabs = tiles.tileWindows
        check(tabs.map(\.name) == ["Work", "Assistants", "Background"], "one tab per named window")
        check(tabs.map(\.entries.count) == [8, 4, 4], "tab counts — got \(tabs.map(\.entries.count))")
        check(tabs.map(\.needsYou) == [true, false, false], "needs-you dot")
        check(tabs[0].summary == "2 running, 1 waiting on you", "summary — got \(tabs[0].summary)")
        check(names(tabs[0].ordered(.tabs)).prefix(3) == ["integrator", "catalog-filters-one-chip", "storefront"], "tab order")
        check(names(tabs[0].ordered(.status)).prefix(4) == ["integrator", "catalog-filters-one-chip", "improving-wish-reads", "storefront"],
              "status order — got \(names(tabs[0].ordered(.status)))")
        check(names(tabs[2].ordered(.status)) == ["wpp-poller", "routines", "globex-logger", "acme-logger"], "empty last by status")
        check(names(tabs[1].ordered(.custom)) == names(tabs[1].ordered(.tabs)), "my order starts as tab order")
        let keys = tabs[1].entries.map(\.orderKey)
        check(keys == ["a_debugger", "a_personal", "a_cto", "a_bridge"], "roles are remembered by comms agent id")
        let moved = Roster.move("a_bridge", onto: "a_debugger", in: keys)
        check(moved == ["a_bridge", "a_debugger", "a_personal", "a_cto"], "drag onto the first tile")
        check(Roster.move("a_debugger", onto: "a_cto", in: keys) == ["a_personal", "a_cto", "a_debugger", "a_bridge"], "drag forward: it takes the target's place")
        check(Roster.move("a_debugger", onto: "a_personal", in: keys) == ["a_personal", "a_debugger", "a_cto", "a_bridge"], "neighbours swap")
        check(Roster.move("a_x", onto: "a_cto", in: keys) == keys, "an unknown key moves nothing")
        check(names(tabs[1].ordered(.custom, saved: moved)) == ["bridge", "debugger", "personal", "cto"], "saved order applies")
        check(Roster.customOrder(saved: ["gone", "a_cto"], current: keys) == ["a_cto", "a_debugger", "a_personal", "a_bridge"],
              "saved keys first, newcomers in tab order, the departed dropped")
        check(loose.roster.tileWindows.map(\.id) == [Fixtures.loggersWindow, TileWindow.otherId],
              "an unnamed window is its own tab, then whoever is in no window")
        check(loose.roster.tileWindows.map(\.name) == ["Window #1", "Not in a Ghostty window"]
              && loose.roster.tileWindows.allSatisfy { !$0.named }, "unnamed tabs carry a description")

        // ── Durations ──
        check(Durations.coarse(12) == "12 s" && Durations.coarse(60) == "1 min" && Durations.coarse(3599) == "59 min", "seconds and minutes")
        check(Durations.coarse(3600) == "1 h" && Durations.coarse(12_420) == "3 h 27 min" && Durations.coarse(12_420, hoursOnly: true) == "3 h", "hours")
        check(Durations.clock(Fixtures.clock("18:40", day: 27), relativeTo: now) == "27/11 18:40", "another day carries its date")
        check(Durations.coarse(86_399) == "23 h 59 min" && Durations.coarse(86_399, hoursOnly: true) == "23 h", "under a day stays in hours")
        check(Durations.coarse(86_400) == "1 d" && Durations.coarse(2741 * 3600.0) == "114 d"
              && Durations.coarse(2741 * 3600.0, hoursOnly: true) == "114 d", "from a day on, whole days — got \(Durations.coarse(2741 * 3600.0))")
        check(formatClock(42) == "0:42" && formatClock(86_399) == "23:59:59" && formatClock(3 * 86_400 + 5) == "3 d", "a run clock past a day reads in days")
        func waitingPill(_ seconds: TimeInterval) -> String? {
            let pills = BubblePills.build(agents: [Fixtures.agent("w", folder: "w", status: .needsAttention, since: seconds)])
            if case .agent(let pill)? = pills.first { return pill.durationText(at: Fixtures.now) }
            return nil
        }
        check(waitingPill(4 * 86_400) == "4 d", "a pill waiting for days — got \(waitingPill(4 * 86_400) ?? "nil")")
        check(waitingPill(3720) == "1 h 2 min" && waitingPill(7200) == "2 h" && waitingPill(20) == "now",
              "a pill waiting for hours — got \(waitingPill(3720) ?? "nil")")

        // ── Sessions whose process is gone ──
        let quiet9 = now.addingTimeInterval(-9 * 60), quiet11 = now.addingTimeInterval(-11 * 60)
        func gone(_ source: AgentSource, _ status: AgentStatus = .inactive, last: Date?,
                  subagent: Bool = false, registry: Set<String>? = [], attached: Set<String> = []) -> Bool {
            SessionLiveness.isGone(id: "s", source: source, status: status, isSubagent: subagent, lastEvent: last, now: now,
                                   facts: SessionLiveness.Facts(claudeRegistry: registry, codexAttached: attached))
        }
        check(gone(.claudeCode, last: quiet11), "Claude: not in the registry and quiet for ten minutes")
        check(gone(.claudeCode, .needsAttention, last: quiet11) && gone(.claudeCode, .running, last: quiet11), "Claude: whatever state it was left in")
        check(!gone(.claudeCode, last: quiet9), "Claude: an event in the last ten minutes keeps it")
        check(!gone(.claudeCode, last: quiet11, registry: ["s"]), "Claude: listed in the registry keeps it, however quiet")
        check(!gone(.claudeCode, last: now.addingTimeInterval(-90 * 86_400), registry: ["s"]), "Claude: a registered session idle for months stays")
        check(!gone(.claudeCode, last: quiet11, registry: nil), "Claude: an unread registry proves nothing")
        check(!gone(.claudeCode, last: quiet11, subagent: true), "subagents keep their own ending")
        check(!gone(.claudeCode, last: nil), "no readable last event: kept")
        let day = 86_400.0
        check(gone(.codex, last: now.addingTimeInterval(-day - 60)), "Codex: inactive and quiet for a day")
        check(!gone(.codex, last: now.addingTimeInterval(-day + 60)), "Codex: under a day is kept")
        check(!gone(.codex, .idle, last: now.addingTimeInterval(-2 * day)) && !gone(.codex, .needsAttention, last: now.addingTimeInterval(-2 * day)),
              "Codex: only an inactive session")
        check(!gone(.codex, last: now.addingTimeInterval(-90 * day), attached: ["s"]), "Codex: attached on the comms node is kept")
        check(!gone(.cursor, last: now.addingTimeInterval(-90 * day)), "Cursor is left as it is")
        check(SessionLiveness.goneAt(id: "s", source: .claudeCode, status: .idle, isSubagent: false, lastEvent: quiet9,
                                     facts: SessionLiveness.Facts(claudeRegistry: [])) == quiet9.addingTimeInterval(600), "the moment it will count as gone")

        // The fixture's dead session: listed if the rule is skipped, absent from the scene the pictures use.
        let dead = Fixtures.rosterDeadSession
        check(SessionLiveness.isGone(dead, now: now, facts: SessionLiveness.Facts(claudeRegistry: [])), "the fixture's old Codex session is gone")
        check(!scene.agents.contains { $0.id == dead.id } && !names(roster.entries).contains("old-experiment"), "a gone session is not in the roster")
        check(!roster.tileWindows.flatMap(\.entries).contains { $0.name == "old-experiment" }, "nor in the tiles")
        check(!names(Fixtures.rosterScene(tiles: true).roster.entries).contains("old-experiment"), "nor in the tiles scene")
        var unfiltered = scene
        unfiltered.agents.append(dead)
        let listed = unfiltered.roster.entries.first { $0.name == "old-experiment" }
        check(listed != nil && unfiltered.roster.entries.count == 12, "without the rule it would be listed")
        check(listed?.durationText(at: now) == "27 d", "and would read in days — got \(listed?.durationText(at: now) ?? "nil")")
        // Its standing role, if it had one, stays as an empty role.
        var roleGone = scene
        roleGone.agents.removeAll { $0.id == "bridge" }
        roleGone.identities = roleGone.identities.map {
            $0.id == "a_bridge" ? RoleIdentity(id: $0.id, alias: $0.alias, persistent: true, attached: false) : $0
        }
        check(roleGone.roster.entries.first { $0.name == "bridge" }?.state == .empty, "a role whose session is gone is an empty role")

        // ── Role memory ──
        var memory = RoleMemory()
        memory.sawAttached("a1", folder: "/x", windowId: "w1")
        memory.sawEmpty("a1", at: now, wasAttached: false)
        check(memory["a1"]?.emptySince == nil, "empty with no attachment witnessed: since unknown")
        memory.sawEmpty("a1", at: now, wasAttached: true)
        let since = memory["a1"]?.emptySince
        memory.sawEmpty("a1", at: now.addingTimeInterval(60), wasAttached: true)
        check(since != nil && memory["a1"]?.emptySince == since, "since is the first sighting")
        memory.sawAttached("a1", folder: nil, windowId: nil)
        check(memory["a1"]?.emptySince == nil && memory["a1"]?.folder == "/x", "attached again: not empty, folder kept")
        memory.setLedger("/x/notes.md", for: "a2")
        check(memory["a2"]?.ledger == "/x/notes.md", "pinned ledger")
        memory.setLedger(nil, for: "a2")
        check(memory["a2"] == nil, "use the default: nothing left to remember")
        memory.setLedger("/x/notes.md", for: "a1")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("roles-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        memory.save(to: file)
        check(RoleMemory.load(from: file) == memory, "memory survives a save and a load")
        check(memory.prune(existing: ["a9"]) && memory["a1"] == nil, "retired identities are forgotten")

        // ── CLAUDE.md: title and first paragraph ──
        let claude = """
        ---
        name: x
        ---
        # Integrator

        The one seat through which branches reach
        staging and production.

        ## Rules
        - never push without the word
        """
        let intro = RoleFiles.intro(markdown: claude)
        check(intro.title == "Integrator", "title — got \(intro.title ?? "nil")")
        check(intro.paragraph == "The one seat through which branches reach staging and production.", "first paragraph, joined")
        check(RoleFiles.intro(markdown: "").title == nil && RoleFiles.intro(markdown: "").paragraph == nil, "an empty file is nothing")
        check(RoleFiles.intro(markdown: "Just text.\n").paragraph == "Just text.", "no heading is fine")

        // ── Ledger: first ## section and the end of the file ──
        let ledger = """
        # Ledger

        preamble

        ## Branches

        - fix/a: rebased
        - feat/b: building

        * third
        fourth
        fifth

        ## Log
        28/11 14:52 — shipped
        28/11 15:07 — took the branch

        28/11 15:21 — asked for the OK
        """
        let excerpt = RoleFiles.ledgerExcerpt(head: ledger)
        check(excerpt.title == "Branches", "first ## heading — got \(excerpt.title ?? "nil")")
        check(excerpt.section == ["fix/a: rebased", "feat/b: building", "third", "fourth"], "first four lines, bullets dropped — got \(excerpt.section)")
        check(excerpt.last == ["28/11 14:52 — shipped", "28/11 15:07 — took the branch", "28/11 15:21 — asked for the OK"], "last three non-empty lines")
        let short = RoleFiles.ledgerExcerpt(head: "## Open\n- one\n- two\n")
        check(short.section == ["one", "two"] && short.last.isEmpty, "a short file does not show its lines twice")
        let headless = RoleFiles.ledgerExcerpt(head: "a\nb\nc\nd\n")
        check(headless.title == nil && headless.section.isEmpty && headless.last == ["b", "c", "d"], "no section: only the end")
        let huge = RoleFiles.ledgerExcerpt(head: "## Top\none\n", tail: "cut line\nx\n\ny\n## Log\nz\n")
        check(huge.section == ["one"] && huge.last == ["x", "y", "z"], "a large file: its tail, minus the cut first line — got \(huge.last)")
        check(RoleFiles.defaultLedgerName(among: ["notes.md", "kb-ledger.md", "LEDGER.md"]) == "LEDGER.md", "LEDGER.md wins")
        check(RoleFiles.defaultLedgerName(among: ["z-Ledger.MD", "a-ledger.md", "ledger.txt"]) == "a-ledger.md", "else the first *ledger*.md")
        check(RoleFiles.defaultLedgerName(among: ["README.md"]) == nil, "no ledger")
        check(RoleFiles.abbreviate("/Users/sample/orgs/acme") == "~/orgs/acme" && RoleFiles.abbreviate("/tmp/x") == "/tmp/x", "home as ~")

        // ── Reading a folder, pinning, and watching only while shown ──
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("role-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try? "# Bridge\n\nRoutes messages.\n".write(to: folder.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        try? "## Waiting\n- nothing\n\n## Log\n13:10 — routed\n".write(to: folder.appendingPathComponent("bridge-ledger.md"), atomically: true, encoding: .utf8)
        try? "## Pinned\n- p\n".write(to: folder.appendingPathComponent("other.md"), atomically: true, encoding: .utf8)
        let read = RoleFiles.read(folder: folder.path, pinnedLedger: nil)
        check(read.intro?.fileName == "AGENTS.md" && read.intro?.paragraph == "Routes messages.", "AGENTS.md when there is no CLAUDE.md")
        check(read.ledger?.heading == "LEDGER · WAITING" && read.ledger?.lastLines == ["13:10 — routed"] && read.ledger?.pinned == false, "default ledger found and read")
        let pinned = RoleFiles.read(folder: folder.path, pinnedLedger: folder.appendingPathComponent("other.md").path)
        check(pinned.ledger?.sectionTitle == "Pinned" && pinned.ledger?.pinned == true, "a pinned file replaces the default")
        check(RoleFiles.read(folder: folder.path, pinnedLedger: "/nonexistent/x.md").missingPinned == "/nonexistent/x.md", "a missing pinned file is said so")
        check(RoleFiles.read(folder: nil, pinnedLedger: nil) == RoleFileContent(), "no folder: nothing")

        let store = RoleFileStore()
        check(store.watchedCount == 0, "nothing watched before anything is shown")
        store.show("k", folder: folder.path, pinnedLedger: nil)
        check(store.content["k"]?.ledger?.sectionTitle == "Waiting" && store.watchedCount == 3, "shown: read, and folder + two files watched — \(store.watchedCount)")
        store.active = false
        check(store.watchedCount == 0, "window not visible: nothing watched")
        store.active = true
        check(store.watchedCount == 3, "visible again: watched again")
        store.hide("k")
        check(store.watchedCount == 0 && store.content["k"] == nil, "hidden: watchers closed, excerpt dropped")

        // ── Recap record ──
        let recap = TranscriptRecap.from(record: ["type": "system", "subtype": "away_summary",
                                                  "content": " Merging the filters. ", "timestamp": "2026-11-28T17:59:07.834Z"])
        check(recap?.text == "Merging the filters." && recap?.at != nil, "away_summary is the recap")
        check(TranscriptRecap.from(record: ["type": "system", "subtype": "compact_boundary", "content": "x"]) == nil, "other system records are not")
        check(TranscriptRecap.from(record: ["type": "user", "subtype": "away_summary", "content": "x"]) == nil, "nor other types")

        let transcript = FileManager.default.temporaryDirectory.appendingPathComponent("transcript-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: transcript) }
        func line(_ o: [String: Any]) -> String {
            String(data: try! JSONSerialization.data(withJSONObject: o), encoding: .utf8)! + "\n"
        }
        func append(_ text: String, mtime: Date) {
            let handle = FileHandle(forWritingAtPath: transcript.path)!
            _ = try? handle.seekToEnd(); try? handle.write(contentsOf: Data(text.utf8)); try? handle.close()
            try? FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: transcript.path)
        }
        FileManager.default.createFile(atPath: transcript.path, contents: nil)
        let reader = TranscriptReader()
        append(line(["type": "user", "message": ["content": "Fix the switch."]])
               + line(["type": "user", "message": ["content": "<task-notification>done</task-notification>"]]),
               mtime: now)
        var info = reader.read(path: transcript.path)
        check(info.recap == nil && info.lastPrompt == "Fix the switch.", "no recap yet: the last typed prompt — got \(info.lastPrompt ?? "nil")")
        append(line(["type": "system", "subtype": "away_summary", "content": "First recap.", "timestamp": "2026-11-28T17:00:00.000Z"])
               + line(["type": "assistant", "message": ["content": [["type": "tool_use", "id": "t1", "name": "Bash",
                                                                      "input": ["command": "git push origin x"]]]]]),
               mtime: now.addingTimeInterval(1))
        info = reader.read(path: transcript.path)
        check(info.recap?.text == "First recap." && info.pendingCommand == "git push origin x", "appended recap and pending command picked up")
        append(line(["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "t1", "content": "ok"]]]])
               + line(["type": "system", "subtype": "away_summary", "content": "Second recap.", "timestamp": "2026-11-28T18:00:00.000Z"]),
               mtime: now.addingTimeInterval(2))
        info = reader.read(path: transcript.path)
        check(info.recap?.text == "Second recap." && info.pendingCommand == nil && info.lastPrompt == "Fix the switch.",
              "the latest recap wins; a finished tool call is no longer pending")
        check(toolCallSummary(name: "Edit", input: ["file_path": "/a/b.swift"]) == "Edit /a/b.swift", "a tool call without a command")

        // ── Stats: a period and the one before it ──
        func ev(_ kind: AgentEventKind, _ sid: String, _ hhmm: String, day: Int = 28, cwd: String = "/Users/sample/integrator") -> AgentEvent {
            AgentEvent(event: kind, sessionId: sid, cwd: cwd,
                       ts: ISO8601.formatter.string(from: Fixtures.clock(hhmm, day: day)), message: nil, transcriptPath: nil)
        }
        let log: [AgentEvent] = [
            ev(.idle, "y", "10:00", day: 27), ev(.started, "y", "10:00", day: 27), ev(.stopped, "y", "10:30", day: 27),
            ev(.cleared, "y", "10:31", day: 27),
            ev(.idle, "a", "14:00"), ev(.started, "a", "14:00"), ev(.needsAttention, "a", "14:40"),
            ev(.started, "a", "14:50"), ev(.stopped, "a", "15:10"),
            ev(.idle, "b", "14:30", cwd: "/Users/sample/code/storefront"), ev(.started, "b", "14:30", cwd: "/Users/sample/code/storefront"),
            ev(.stopped, "b", "14:45", cwd: "/Users/sample/code/storefront"),
        ]
        let statsDay = StatsCompute.compute(events: log, period: .today, now: now)
        check(statsDay.current.totalRunningSec == 75 * 60 && statsDay.previous.totalRunningSec == 30 * 60,
              "running today and yesterday — got \(statsDay.current.totalRunningSec / 60), \(statsDay.previous.totalRunningSec / 60)")
        check(statsDay.current.totalNeedsAttentionSec == 600 && statsDay.current.sessionsCreated == 2 && statsDay.previous.sessionsCreated == 1,
              "waiting time and sessions started")
        check(statsDay.current.maxConcurrentRunning == 2 && statsDay.current.peakAt == Fixtures.clock("14:30"), "the peak and when it was reached")
        check(statsDay.current.runningPerHour[14] == 65 * 60 && statsDay.current.runningPerHour[15] == 10 * 60, "running time by hour")
        let week = StatsCompute.compute(events: log, period: .week, now: now)
        check(week.current.totalRunningSec == 105 * 60 && week.previous.totalRunningSec == 0, "seven days take yesterday in")
        let shown = StatsScreenModel.build(statsDay, period: .today, roleFolders: ["/Users/sample/integrator": "integrator-role"], now: now)
        check(shown.figures.map(\.value) == ["1 h 15 min", "10 min", "2", "2"], "figures — got \(shown.figures.map(\.value))")
        check(shown.figures.map(\.comparison) == ["Yesterday 30 min", "Yesterday 0 min", "Yesterday 1", "At 14:30"],
              "comparison lines — got \(shown.figures.map(\.comparison))")
        check(shown.places.map(\.name) == ["integrator-role", "storefront"] && shown.places.map(\.time) == ["1 h 00 min", "15 min"],
              "places: the role's name where a role lives in the folder, else the folder — got \(shown.places)")
        check(shown.peakHour == 14 && shown.hourTip(14) == "14:00 · 1 h 05 min running", "peak hour and its hover text")
        check(Durations.figure(0) == "0 min" && Durations.figure(40) == "40 s" && Durations.figure(3900) == "1 h 05 min", "stat totals")

        // ── Comms: one conversation per pair of agents, and whether each message arrived ──
        let comms = Fixtures.commsModel()
        check(comms.conversations.map(\.pair) == ["agent-monitor ↔ work-mac:cto", "agent-monitor ↔ comms", "personal ↔ pi:brain",
                                                 "catalog-filters-one-chip ↔ integrator", "bridge ↔ personal"],
              "conversations, the latest first, this machine's agent first — got \(comms.conversations.map(\.pair))")
        let first = comms.conversations.first
        check(first?.countText == "7 messages" && first?.time == "15:48"
              && first?.last == "Retired on work-mac: debug, globex, sentry. Left: nothing.", "a conversation's last message, time and count")
        check(first?.undelivered == true && comms.conversations.dropFirst().allSatisfy { !$0.undelivered },
              "only the conversation holding an undelivered message is marked")
        check(first?.banner == "1 message has not been received by work-mac after 8 tries.", "banner — got \(first?.banner ?? "nil")")
        check(first?.messages.map(\.delivery.text).contains("Not received · 8 tries") == true
              && first?.messages.first?.route == "agent-monitor → cto", "message rows: route and delivery state")
        check(comms.defaultSelection == first?.id, "the screen opens on the conversation with a problem")
        check(Fixtures.commsModel(delivered: true).conversations.allSatisfy { $0.banner == nil && !$0.undelivered }, "all delivered: no banner, no dot")
        check(CommsDelivery(state: "queued", attempts: 0, failure: nil) == .sending
              && CommsDelivery(state: "received", attempts: 1, failure: nil).text == "Not received · 1 try"
              && CommsDelivery(state: "undeliverable", attempts: 1, failure: "agent_ended").text == "Not delivered · agent ended"
              && CommsDelivery(state: "undeliverable", attempts: 1, failure: nil).tries == nil,
              "delivery states: just queued, waiting, given up")

        // ── Settings: hook status from the tools' own configuration, and the node's status line ──
        let hooked = Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/Users/sample/agent-monitor/hooks/agent-monitor-hook.sh Stop"}]}]}}"#.utf8)
        let other = Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/usr/local/bin/other.sh"}]}]},"model":"x"}"#.utf8)
        check(HookStatus.installed(in: hooked) && !HookStatus.installed(in: other) && !HookStatus.installed(in: Data("{}".utf8))
              && !HookStatus.installed(in: Data("not json".utf8)), "hooks installed only when a hook command runs the app's script")
        check(SettingsModel.nodeStatus(version: "0.2.4", brokerConnected: true) == "Running, comms 0.2.4, broker connected"
              && SettingsModel.nodeStatus(version: nil, brokerConnected: false) == "Not running", "node status line")
        check(Fixtures.settings.sizeText == "108%" && Fixtures.settings.unnamedText == "1 window without a name"
              && Fixtures.settings.pairedText == "3 paired", "settings values as text")

        if failures == 0 { print("roster: all checks passed") }
        exit(failures == 0 ? 0 : 1)
    }
}
