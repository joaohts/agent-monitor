import Foundation

/// Checks the pure pieces behind the bubbles: the Ghostty listing parser, the
/// window-name store and the function that turns agents into pills. No AppKit
/// view, no Ghostty and no file under ~/.claude is involved.
@main
struct ValidateBubblePills {
    static var failures = 0

    static func check(_ ok: Bool, _ what: String, line: UInt = #line) {
        if !ok { failures += 1; print("FAIL (line \(line)): \(what)") }
    }

    static func labels(_ pills: [BubblePill]) -> [String] {
        pills.map { pill in
            switch pill {
            case .window(let w):
                let dots = w.dots.map { String($0.state.rawValue.prefix(1)) }.joined()
                return "\(w.dimmed ? "dim " : "")[\(w.name) \(dots)]"
            case .agent(let a):
                return "\(a.name)\(a.windowName.map { "·" + $0 } ?? ""):\(a.state.rawValue)"
            }
        }
    }

    static func main() {
        // ── Listing parser ──
        let fs = GhosttyListing.fieldSeparator, rs = GhosttyListing.recordSeparator
        let raw = ["W", "win-1", "first\twindow"].joined(separator: fs) + rs
            + ["T", "t1", "/a", "win-1", "1", "title\nwith newline"].joined(separator: fs) + rs
            + ["T", "t2", "/b", "win-1", "2", "two"].joined(separator: fs) + rs
            + ["W", "win-2", "second"].joined(separator: fs) + rs
            + ["T", "t3", "/c", "win-2", "1", "three"].joined(separator: fs) + rs
        let listing = GhosttyListing.parse(raw)
        check(listing.windows == [GhosttyWindow(id: "win-1", name: "first\twindow"),
                                  GhosttyWindow(id: "win-2", name: "second")], "windows parsed")
        check(listing.terminals.map(\.id) == ["t1", "t2", "t3"], "terminals in window→tab order")
        check(listing.terminals[1].tabIndex == 2 && listing.terminals[1].windowId == "win-1", "tab index and window id")
        check(listing.terminals[0].name == "title\nwith newline", "title with a newline survives")
        check(listing.terminals[2].windowName == "second", "window title carried onto the terminal")
        check(listing.windowIdsComplete, "ids complete")
        check(GhosttyListing.parse("") == GhosttyListing(), "empty output is an empty listing")
        let noId = GhosttyListing.parse(["W", "", "x"].joined(separator: fs) + rs)
        check(!noId.windowIdsComplete && noId.windows.isEmpty, "a window without an id marks the listing incomplete")

        // ── Window names ──
        var names = WindowNames()
        names.setName("  Work ", for: "w1")
        names.setName("Background", for: "w2")
        names.setName("Jobs", for: "w1")
        check(names.entries.map(\.name) == ["Jobs", "Background"], "rename keeps the naming order")
        names.setName("   ", for: "w2")
        check(names.name(for: "w2") == nil, "an empty name removes it")
        names.setName("Background", for: "w2")
        check(names.prune(existing: ["w2", "w9"]) && names.entries.map(\.id) == ["w2"], "names of closed windows are dropped")
        check(!names.prune(existing: ["w2"]), "nothing to prune is not a change")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("window-names-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        names.save(to: file)
        check(WindowNames.load(from: file) == names, "names survive a save and a load")
        check(WindowNames.load(from: file.appendingPathExtension("missing")).isEmpty, "a missing file is no names")

        // ── Pills: the three situations of the mockup ──
        check(labels(Fixtures.bubblesQuiet.pills) == ["[Work iii]", "[Assistants iiii]", "[Background iig]"],
              "quiet: one pill per window, a dot per agent — got \(labels(Fixtures.bubblesQuiet.pills))")
        check(labels(Fixtures.bubblesNeedsYou.pills)
              == ["integrator·Work:needsYou", "[Work ii]", "[Assistants iiii]", "[Background iig]"],
              "needs you: the agent steps out above its window — got \(labels(Fixtures.bubblesNeedsYou.pills))")
        check(labels(Fixtures.bubblesWorking.pills)
              == ["integrator·Work:running", "webapp·Work:running", "[Work i]", "[Assistants iiii]", "[Background iig]"],
              "working: running agents by name, the rest folded — got \(labels(Fixtures.bubblesWorking.pills))")

        if case .agent(let pill)? = Fixtures.bubblesNeedsYou.pills.first {
            check(pill.detail == "Wants to push the queue fix", "what it wants")
            check(pill.durationText(at: Fixtures.now) == "2 min", "waiting time in minutes — got \(pill.durationText(at: Fixtures.now) ?? "nil")")
            check(!pill.nameIsFolder, "an alias is not a folder name")
        } else { check(false, "first pill is the agent") }
        if case .agent(let pill)? = Fixtures.bubblesWorking.pills.dropFirst().first {
            check(pill.durationText(at: Fixtures.now) == "3:10", "run clock — got \(pill.durationText(at: Fixtures.now) ?? "nil")")
            check(pill.nameIsFolder, "a worker is named by its folder")
        } else { check(false, "second pill is an agent") }

        // ── Unnamed windows ──
        let unnamed = Fixtures.bubblesUnnamedWindow
        check(Array(labels(unnamed.pills).prefix(2)) == ["acme-logger:running", "globex-logger:running"]
              && labels(unnamed.pills).dropFirst(2).allSatisfy { $0.hasPrefix("[") },
              "agents of an unnamed window show one by one, above the folded windows — got \(labels(unnamed.pills))")
        if case .agent(let pill)? = unnamed.pills.dropFirst().first {
            check(pill.windowMemberNames == ["acme-logger", "globex-logger"], "who is in the window")
            check(pill.windowName == nil && pill.windowId == Fixtures.loggersWindow, "unnamed window carries its id")
        }
        var quietLoose = unnamed
        quietLoose.agents = quietLoose.agents.map { a in
            var c = a
            if a.id == "acme-logger" { c.status = .inactive; c.runStartedAt = nil }
            if a.id == "globex-logger" { c.status = .idle; c.runStartedAt = nil }
            return c
        }
        check(Array(labels(quietLoose.pills).prefix(1)) == ["globex-logger:idle"] && quietLoose.pills.count == 4,
              "unnamed window: idle stays, gray goes — got \(labels(quietLoose.pills))")
        quietLoose.settings.includeInactive = true
        check(Array(labels(quietLoose.pills).prefix(2)) == ["globex-logger:idle", "acme-logger:gray"],
              "include inactive brings the gray one back, after the idle one — got \(labels(quietLoose.pills))")

        // ── Named, quiet, then gray ──
        check(labels(Fixtures.bubblesClients(gray: false).pills).last == "[Clients ii]", "named window folds")
        var gray = Fixtures.bubblesClients(gray: true)
        check(!labels(gray.pills).contains { $0.contains("Clients") }, "all gray: the window goes, like a gray agent")
        gray.settings.keepNamedWindowsWhenQuiet = true
        check(labels(gray.pills).last == "dim [Clients gg]", "setting on: the pill stays, dimmed")
        check(labels(gray.pills).contains("[Background iig]"), "a window with a quiet agent is not dimmed")

        // ── Everyone stepped out: no window pill left ──
        var allOut = Fixtures.bubblesClients(gray: false)
        allOut.agents = allOut.agents.map { a in
            var c = a
            if a.windowId == Fixtures.loggersWindow { c.status = .running; c.runStartedAt = Fixtures.now }
            return c
        }
        check(Array(labels(allOut.pills).prefix(2)) == ["acme-logger·Clients:running", "globex-logger·Clients:running"]
              && !labels(allOut.pills).contains { $0.contains("[Clients") },
              "a window with nobody left folded has no pill of its own — got \(labels(allOut.pills))")

        // ── Error states read as needs you; needs-you sorts before running ──
        var errored = Fixtures.bubblesWorking
        errored.agents = errored.agents.map { a in
            var c = a
            if a.id == "webapp" { c.status = .apiError; c.runStartedAt = nil; c.lastMessage = "overloaded_error" }
            return c
        }
        check(Array(labels(errored.pills).prefix(2)) == ["webapp·Work:needsYou", "integrator·Work:running"],
              "an API error steps out as needs you, above a running agent")
        if case .agent(let pill)? = errored.pills.first {
            check(pill.detail == "Stopped on an API error: overloaded_error", "error detail")
        }

        // ── Away is quiet ──
        var away = Fixtures.bubblesQuiet
        away.agents[0].status = .away
        check(labels(away.pills).first == "[Work iii]", "away stays folded as a quiet dot")

        // ── Hidden until it runs again ──
        var hidden = Fixtures.bubblesWorking
        hidden.hidden = ["integrator", "proxy-db"]
        check(Array(labels(hidden.pills).prefix(2)) == ["webapp·Work:running", "[Assistants iiii]"],
              "hidden agents lose both pill and dot — got \(labels(hidden.pills))")

        // ── Subagents ride with their parent ──
        var withSub = Fixtures.bubblesQuiet
        var sub = Fixtures.agent("sub-1", folder: "webapp", status: .running, ranFor: 5)
        sub.parentSessionId = "integrator"; sub.agentType = "Explore"; sub.windowId = Fixtures.workWindow
        var orphan = Fixtures.agent("sub-2", folder: "elsewhere", status: .running, ranFor: 5)
        orphan.parentSessionId = "gone"; orphan.agentType = "Explore"
        withSub.agents += [sub, orphan]
        check(labels(withSub.pills) == ["elsewhere ↳ Explore:running", "integrator·Work:idle", "[Work ii]", "[Assistants iiii]", "[Background iig]"],
              "subagents get no pill unless orphaned; a quiet parent steps out while one works — got \(labels(withSub.pills))")
        func subagentCount(_ pills: [BubblePill], _ id: String) -> Int? {
            for case .agent(let a) in pills where a.agentId == id { return a.subagents }
            return nil
        }
        check(subagentCount(withSub.pills, "integrator") == 1, "the parent carries the count of working subagents")

        // A second subagent that has finished is not counted; a gray parent
        // with a working subagent is shown quiet, even in an unnamed window
        // with inactive agents left out.
        var done = Fixtures.agent("sub-3", folder: "webapp", status: .inactive)
        done.parentSessionId = "integrator"; done.agentType = "Explore"
        var grayParent = Fixtures.agent("lonely", folder: "lonely", status: .inactive)
        grayParent.windowId = nil
        var itsSub = Fixtures.agent("sub-4", folder: "lonely", status: .away)
        itsSub.parentSessionId = "lonely"; itsSub.agentType = "general-purpose"
        withSub.agents += [done, grayParent, itsSub]
        check(subagentCount(withSub.pills, "integrator") == 1, "a finished subagent is not counted")
        check(labels(withSub.pills).contains("lonely:idle") && subagentCount(withSub.pills, "lonely") == 1,
              "a gray parent with a working subagent shows as quiet — got \(labels(withSub.pills))")
        itsSub.status = .inactive
        withSub.agents = withSub.agents.filter { $0.id != "sub-4" } + [itsSub]
        check(!labels(withSub.pills).contains { $0.hasPrefix("lonely") },
              "it leaves again once the subagent has finished — got \(labels(withSub.pills))")

        // A running parent keeps its place and state, with the count.
        var busy = Fixtures.bubblesWorking
        var busySub = Fixtures.agent("sub-5", folder: "webapp", status: .running, ranFor: 5)
        busySub.parentSessionId = "webapp"; busySub.agentType = "Explore"
        busy.agents.append(busySub)
        check(labels(busy.pills) == labels(Fixtures.bubblesWorking.pills) && subagentCount(busy.pills, "webapp") == 1,
              "a running parent is unchanged apart from the count — got \(labels(busy.pills))")

        // ── Ranked by state; folded windows at the bottom ──
        var mixed = Fixtures.bubblesWorking            // integrator, webapp running in Work
        var waiting = Fixtures.agent("asker", folder: "asker", status: .needsAttention, message: "May I?")
        waiting.windowId = nil
        var looseIdle = Fixtures.agent("idler", folder: "idler", status: .idle)
        looseIdle.windowId = nil
        var failed = Fixtures.agent("broken", folder: "broken", status: .apiError)
        failed.windowId = Fixtures.workWindow
        mixed.agents += [looseIdle, waiting, failed]
        check(labels(mixed.pills) == ["broken·Work:needsYou", "asker:needsYou", "integrator·Work:running", "webapp·Work:running",
                                      "idler:idle", "[Work i]", "[Assistants iiii]", "[Background iig]"],
              "needs-you first wherever it lives, then running, then quiet, folded windows last — got \(labels(mixed.pills))")

        // ── Window names survive a renumbered window and a short listing ──
        var kept = WindowNames()
        kept.setName("Work", for: "w1")
        kept.setName("Jobs", for: "w2")
        var gone: [String: Date] = [:]
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        check(kept.reconcile(windows: ["w1": ["a", "b"], "w2": ["c"], "w3": ["z"]], now: t0, missing: &gone)
              && kept.entries.map(\.terminals) == [["a", "b"], ["c"]], "a named window remembers its terminals")
        check(!kept.reconcile(windows: [:], now: t0, missing: &gone) && gone.isEmpty, "an empty listing (Ghostty not running) changes nothing")
        check(kept.reconcile(windows: ["w9": ["b", "x"], "w2": ["c"], "w3": ["z"]], now: t0, missing: &gone)
              && kept.entries.map(\.id) == ["w9", "w2"] && kept.name(for: "w9") == "Work",
              "a window that comes back under a new id keeps its name — got \(kept.entries)")
        check(!kept.reconcile(windows: ["w9": ["b", "x"]], now: t0.addingTimeInterval(5), missing: &gone)
              && kept.name(for: "w2") == "Jobs" && gone["w2"] != nil, "a window missing from one listing keeps its name")
        _ = kept.reconcile(windows: ["w9": ["b", "x"], "w2": ["c"]], now: t0.addingTimeInterval(60), missing: &gone)
        check(gone.isEmpty && kept.name(for: "w2") == "Jobs", "back in the listing: no longer counted as missing")
        _ = kept.reconcile(windows: ["w9": ["b", "x"]], now: t0.addingTimeInterval(100), missing: &gone)
        check(!kept.reconcile(windows: ["w9": ["b", "x"]], now: t0.addingTimeInterval(100 + WindowNames.forgetAfter - 1), missing: &gone),
              "still named just before the limit")
        check(kept.reconcile(windows: ["w9": ["b", "x"]], now: t0.addingTimeInterval(100 + WindowNames.forgetAfter), missing: &gone)
              && kept.entries.map(\.id) == ["w9"] && gone.isEmpty, "a window gone for good loses its name")
        check(!kept.reconcile(windows: ["w9": ["b"], "w5": ["x"]], now: t0, missing: &gone) || kept.entries.map(\.id) == ["w9"],
              "a listed named window never moves to another id")
        let old = try? JSONDecoder().decode([WindowNames.Entry].self, from: Data(#"[{"id":"w1","name":"Old"}]"#.utf8))
        check(old?.first?.name == "Old" && old?.first?.terminals == nil, "a names file from before terminals were kept still loads")

        // ── A Bash tool call seen running ──
        // As ps prints it: the command's shell has no terminal ("??") and is a
        // child of the Claude process that sits on the session's tty.
        let ps = """
          900   800 ttys009 07-02:37:37 /Users/x/.local/bin/claude --mcp-config {}
          901   800 ttys004    03:00:00 /Users/x/.local/bin/claude
         1001   900 ??            00:12 /bin/zsh -c source /Users/x/.claude/shell-snapshots/snapshot-zsh-1.sh && eval 'aws logs filter-log-events --profile x'
         1002   900 ??            09:00 /bin/zsh -c source /Users/x/.claude/shell-snapshots/snapshot-zsh-1.sh && eval 'sleep 900 && echo old'
         1003   901 ??            00:05 /bin/zsh -c source /Users/x/.claude/shell-snapshots/snapshot-zsh-2.sh && eval 'make everything now'
         1004     1 ??       1-02:03:04 /usr/libexec/something
        """
        let needle = BashToolProcess.needle("aws  logs filter-log-events --profile x 'quoted'\nmore")
        check(needle == "aws logs filter-log-events --profile x", "needle: first line up to the first quote — got \(needle ?? "nil")")
        check(BashToolProcess.running(listing: ps, tty: "ttys009", needle: needle ?? "", maxAge: 20), "the allowed command is seen running")
        check(!BashToolProcess.running(listing: ps, tty: "ttys009", needle: needle ?? "", maxAge: 10), "a process older than the prompt is not it")
        check(!BashToolProcess.running(listing: ps, tty: "ttys009", needle: "make everything now", maxAge: 20), "another session's command is not it")
        check(BashToolProcess.running(listing: ps, tty: "ttys004", needle: "make everything now", maxAge: 20), "found through its Claude parent, though it has no terminal")
        check(!BashToolProcess.running(listing: ps, tty: "ttys001", needle: needle ?? "", maxAge: 20), "a session with no Claude process on its tty sees nothing")
        check(BashToolProcess.needle("ls -la") == nil && BashToolProcess.needle(nil) == nil, "too short to tell apart: no needle")
        check(BashToolProcess.elapsed("1-02:03:04") == 93_784 && BashToolProcess.elapsed("00:05") == 5 && BashToolProcess.elapsed("x") == nil, "etime parsed")

        // ── Ids are unique (SwiftUI identity, hotkey numbering) ──
        let ids = Fixtures.bubblesWorking.pills.map(\.id)
        check(Set(ids).count == ids.count, "pill ids are unique")

        if failures == 0 { print("bubble pills: all checks passed") }
        exit(failures == 0 ? 0 : 1)
    }
}
