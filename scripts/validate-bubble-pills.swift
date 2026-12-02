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
        check(Array(labels(unnamed.pills).suffix(2)) == ["acme-logger:running", "globex-logger:running"],
              "agents of an unnamed window show one by one, after the named windows")
        if case .agent(let pill)? = unnamed.pills.last {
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
        check(Array(labels(quietLoose.pills).suffix(1)) == ["globex-logger:idle"] && quietLoose.pills.count == 4,
              "unnamed window: idle stays, gray goes")
        quietLoose.settings.includeInactive = true
        check(Array(labels(quietLoose.pills).suffix(2)) == ["globex-logger:idle", "acme-logger:gray"],
              "include inactive brings the gray one back, last")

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
        check(Array(labels(allOut.pills).suffix(2)) == ["acme-logger·Clients:running", "globex-logger·Clients:running"],
              "a window with nobody left folded has no pill of its own")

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
        check(labels(withSub.pills) == ["integrator·Work:idle", "[Work ii]", "[Assistants iiii]", "[Background iig]", "elsewhere ↳ Explore:running"],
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

        // ── Ids are unique (SwiftUI identity, hotkey numbering) ──
        let ids = Fixtures.bubblesWorking.pills.map(\.id)
        check(Set(ids).count == ids.count, "pill ids are unique")

        if failures == 0 { print("bubble pills: all checks passed") }
        exit(failures == 0 ? 0 : 1)
    }
}
