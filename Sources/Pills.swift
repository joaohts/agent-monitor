import Foundation

// MARK: - Window names

/// The names the owner gave to Ghostty windows, keyed by Ghostty's window id.
/// A name belongs to that window and is forgotten when the window no longer
/// exists. Entries keep the order in which windows were first named: that is
/// the order of the window pills.
struct WindowNames: Equatable {
    struct Entry: Codable, Equatable {
        var id: String
        var name: String
        /// Ghostty's ids of the terminals last seen in the window. Ghostty's
        /// window id can change while the window lives on; its terminals keep
        /// theirs, so they are how a renumbered window is recognised.
        var terminals: [String]? = nil
    }

    private(set) var entries: [Entry] = []

    init(_ entries: [Entry] = []) {
        for e in entries { setName(e.name, for: e.id) }
    }

    var isEmpty: Bool { entries.isEmpty }

    func name(for windowId: String?) -> String? {
        guard let windowId, !windowId.isEmpty else { return nil }
        return entries.first(where: { $0.id == windowId })?.name
    }

    /// Names or renames a window. An empty name removes the entry.
    mutating func setName(_ name: String, for windowId: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !windowId.isEmpty else { return }
        guard !trimmed.isEmpty else { remove(windowId); return }
        if let i = entries.firstIndex(where: { $0.id == windowId }) {
            entries[i].name = trimmed
        } else {
            entries.append(Entry(id: windowId, name: trimmed))
        }
    }

    mutating func remove(_ windowId: String) {
        entries.removeAll { $0.id == windowId }
    }

    /// Drops the names of windows that are gone. Returns whether anything
    /// changed. Call only with the ids of a listing that succeeded.
    @discardableResult
    mutating func prune(existing windowIds: Set<String>) -> Bool {
        let before = entries.count
        entries.removeAll { !windowIds.contains($0.id) }
        return entries.count != before
    }

    /// How long a named window may be missing from Ghostty's listings before
    /// its name is forgotten.
    static let forgetAfter: TimeInterval = 600

    /// Brings the names in line with a listing of Ghostty's windows (window id
    /// → ids of its terminals). Returns whether anything changed.
    ///
    /// - A named window that is listed remembers its current terminals.
    /// - A named window that is not listed, while an unnamed listed window
    ///   holds some of its terminals, is that window under a new id: the name
    ///   moves to it.
    /// - Otherwise the window counts as missing since `missing[id]`; its name
    ///   goes only after `forgetAfter` of unbroken absence, so one short or
    ///   odd listing cannot take a name away.
    /// - A listing with no window at all (Ghostty not running) changes nothing.
    @discardableResult
    mutating func reconcile(windows: [String: Set<String>], now: Date,
                            missing: inout [String: Date]) -> Bool {
        guard !windows.isEmpty else { return false }
        let before = entries
        var taken = Set(entries.map(\.id).filter { windows[$0] != nil })
        for i in entries.indices {
            let id = entries[i].id
            if let terminals = windows[id] {
                missing[id] = nil
                if !terminals.isEmpty { entries[i].terminals = terminals.sorted() }
                continue
            }
            let known = Set(entries[i].terminals ?? [])
            let moved = windows
                .filter { !taken.contains($0.key) && !known.isDisjoint(with: $0.value) }
                .max { a, b in
                    let ca = known.intersection(a.value).count, cb = known.intersection(b.value).count
                    return ca != cb ? ca < cb : a.key > b.key
                }
            if let moved {
                missing[id] = nil
                taken.insert(moved.key)
                entries[i].id = moved.key
                entries[i].terminals = moved.value.sorted()
            } else if missing[id] == nil {
                missing[id] = now
            }
        }
        entries.removeAll { entry in
            guard let since = missing[entry.id], now.timeIntervalSince(since) >= Self.forgetAfter else { return false }
            missing[entry.id] = nil
            return true
        }
        return entries != before
    }

    static func load(from url: URL) -> WindowNames {
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return WindowNames() }
        return WindowNames(entries)
    }

    func save(to url: URL) {
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

// MARK: - Bubble pills

struct BubbleSettings: Equatable {
    /// A named window whose agents are all gray stays as a dimmed pill.
    /// Off by default: it goes, like a gray agent of an unnamed window.
    var keepNamedWindowsWhenQuiet = false
    /// Agents of unnamed windows stay (dimmed) after they go gray.
    var includeInactive = false
}

/// Whether an agent's session is open on comms, for the small mark on its pill.
enum CommsMark: Equatable {
    /// No comms identity attached to the session.
    case none
    /// An identity is attached but nothing is receiving for it.
    case registered
    /// Open and receiving: a peer message reaches the session.
    case listening
}

/// One agent inside a folded window pill.
struct PillDot: Equatable, Identifiable {
    let id: String              // agent id
    let state: DisplayState
    var comms: CommsMark = .none
}

/// A named window folded into one pill: its quiet and gray agents as dots.
struct WindowPill: Equatable {
    let windowId: String
    let name: String
    let dots: [PillDot]
    /// Every dot is gray.
    let dimmed: Bool
    /// Display names of every agent in the window, for "In it now: a, b".
    let memberNames: [String]

    /// The window's mark: listening when every agent shown as a dot is,
    /// registered when some are on comms but not all are listening, none when
    /// nobody in it is on comms.
    var comms: CommsMark {
        if dots.isEmpty { return .none }
        if dots.allSatisfy({ $0.comms == .listening }) { return .listening }
        return dots.contains { $0.comms != .none } ? .registered : .none
    }
}

/// An agent shown by name: stepped out of its named window because it is
/// running or needs the owner, or living in a window that has no name.
struct AgentPill: Equatable {
    let agentId: String
    let name: String
    /// The name is the folder default rather than an alias or a given name.
    let nameIsFolder: Bool
    let windowId: String?
    let windowName: String?
    let state: DisplayState
    /// What it wants, for the second line of a needs-you pill.
    let detail: String?
    let runStartedAt: Date?
    let accumulatedSeconds: Double
    /// When the current state began (used for "2 min" on needs-you pills).
    let since: Date?
    let source: AgentSource
    /// Codex context and rate-limit use, for the tooltip ("Context 40% · Limit 12%").
    let usageNote: String?
    /// Display names of every agent in the same window ("In it now: a, b").
    let windowMemberNames: [String]
    var comms: CommsMark = .none
    /// Subagents of this agent that are working right now.
    var subagents: Int = 0

    /// Tooltip: the tool the session belongs to, what a click does, usage.
    func help(number: Int?) -> String {
        var parts = [source.badge, number.map { "Go to its tab (⌥\($0))" } ?? "Go to its tab"]
        switch comms {
        case .listening:  parts.append("Comms open")
        case .registered: parts.append("On comms, not receiving")
        case .none:       break
        }
        if subagents > 0 { parts.append(subagents == 1 ? "1 subagent working" : "\(subagents) subagents working") }
        if let usageNote { parts.append(usageNote) }
        return parts.joined(separator: " · ")
    }

    var dimmed: Bool { state == .gray }

    /// "0:42" while running, "2 min" while it waits on the owner, nothing
    /// otherwise.
    func durationText(at now: Date) -> String? {
        switch state {
        case .running:
            var seconds = accumulatedSeconds
            if let runStartedAt { seconds += now.timeIntervalSince(runStartedAt) }
            return formatClock(seconds)
        case .needsYou:
            guard let since else { return nil }
            let minutes = Int(max(0, now.timeIntervalSince(since)) / 60)
            if minutes < 1 { return "now" }
            return Durations.coarse(Double(minutes * 60))
        default:
            return nil
        }
    }
}

enum BubblePill: Equatable, Identifiable {
    case window(WindowPill)
    case agent(AgentPill)

    var id: String {
        switch self {
        case .window(let w): return "window:" + w.windowId
        case .agent(let a):  return "agent:" + a.agentId
        }
    }

    /// Running or waiting on the owner: its duration is worth a tick a second.
    var isLive: Bool {
        if case .agent(let a) = self { return a.state.isActive }
        return false
    }
}

enum BubblePills {
    /// The ordered list of pills, top to bottom; a pill's number is its
    /// position plus one.
    ///
    /// - Agents shown by name come first, ranked by state: needs the owner,
    ///   running, quiet with subagents working, quiet, gray. Those are the
    ///   agents of named windows that are running or need the owner, and the
    ///   agents of unnamed windows (and of no known window); gray ones of
    ///   unnamed windows only with `includeInactive`. Within a rank: named
    ///   windows in naming order and tab order, then the rest, oldest first.
    /// - Named windows follow at the bottom, in the order they were named:
    ///   each one folded pill holding a dot per quiet or gray agent.
    /// - A named window whose remaining agents are all gray goes, and stays
    ///   as a dimmed pill only while `keepNamedWindowsWhenQuiet` is on.
    /// - Agents in `hidden` ("hide until it runs again") are left out entirely.
    /// - Subagents ride with their parent and get neither pill nor dot; one
    ///   whose parent is gone is treated as an agent of its own. A parent
    ///   carries the count of its subagents that are working. While that count
    ///   is above zero a quiet or gray parent is shown as its own quiet pill:
    ///   it steps out of its window's pill and is never left out as inactive.
    ///
    /// `names` maps agent id → the name to show (alias, `/name`, given name);
    /// agents missing from it are named by their folder.
    static func build(agents: [Agent],
                      names: [String: String] = [:],
                      windowNames: WindowNames = WindowNames(),
                      hidden: Set<String> = [],
                      comms: [String: CommsMark] = [:],
                      settings: BubbleSettings = BubbleSettings()) -> [BubblePill] {
        let ids = Set(agents.map(\.id))
        let shown = agents.filter { a in
            if hidden.contains(a.id) { return false }
            if let parent = a.parentSessionId, ids.contains(parent) { return false }
            return true
        }
        func name(_ a: Agent) -> String {
            if let n = names[a.id], !n.isEmpty { return n }
            return a.bubbleTitle
        }
        func tabOrder(_ a: Agent, _ b: Agent) -> Bool {
            let ta = a.tabIndex ?? Int.max, tb = b.tabIndex ?? Int.max
            if ta != tb { return ta < tb }
            if a.firstSeen != b.firstSeen { return a.firstSeen < b.firstSeen }
            return a.id < b.id
        }

        // Working subagents per parent, counted through nested subagents.
        let byId = Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var working: [String: Int] = [:]
        for a in agents where a.status.isWorking {
            // Climb to the topmost ancestor that is still listed.
            var top: String? = nil
            var next = a.parentSessionId, hops = 0
            while let id = next, let parent = byId[id], hops < 8 {
                top = id; next = parent.parentSessionId; hops += 1
            }
            if let top { working[top, default: 0] += 1 }
        }
        /// Shown by name although not active itself: its subagents are working.
        func carries(_ a: Agent) -> Bool {
            !a.status.displayState.isActive && (working[a.id] ?? 0) > 0
        }

        var byWindow: [String: [Agent]] = [:]
        var loose: [Agent] = []
        for a in shown {
            if let w = a.windowId, windowNames.name(for: w) != nil {
                byWindow[w, default: []].append(a)
            } else {
                loose.append(a)
            }
        }

        func agentPill(_ a: Agent, windowName: String?, members: [String]) -> AgentPill {
            let given = names[a.id].flatMap { $0.isEmpty ? nil : $0 }
            return AgentPill(
                agentId: a.id, name: given ?? a.bubbleTitle, nameIsFolder: given == nil,
                windowId: a.windowId, windowName: windowName,
                state: carries(a) ? .idle : a.status.displayState, detail: detail(for: a),
                runStartedAt: a.runStartedAt, accumulatedSeconds: a.accumulatedSeconds,
                since: ISO8601.formatter.date(from: a.lastUpdate),
                source: a.source, usageNote: usageNote(for: a), windowMemberNames: members,
                comms: comms[a.id] ?? .none, subagents: working[a.id] ?? 0)
        }

        var named: [(rank: Int, pill: BubblePill)] = []
        var windows: [BubblePill] = []
        func rank(_ a: Agent) -> Int {
            carries(a) ? bubblePriority(.away) : bubblePriority(a.status)
        }

        for entry in windowNames.entries {
            guard let members = byWindow[entry.id]?.sorted(by: tabOrder), !members.isEmpty else { continue }
            let memberNames = members.map(name)
            let steppedOut = members.filter { $0.status.displayState.isActive || carries($0) }.sorted { a, b in
                let na = a.status.displayState == .needsYou, nb = b.status.displayState == .needsYou
                if na != nb { return na }
                let ca = carries(a), cb = carries(b)
                if ca != cb { return cb }
                return tabOrder(a, b)
            }
            for a in steppedOut {
                named.append((rank(a), .agent(agentPill(a, windowName: entry.name, members: memberNames))))
            }
            let rest = members.filter { !$0.status.displayState.isActive && !carries($0) }
            guard !rest.isEmpty else { continue }
            let dimmed = rest.allSatisfy { $0.status.displayState == .gray }
            if dimmed && !settings.keepNamedWindowsWhenQuiet { continue }
            windows.append(.window(WindowPill(
                windowId: entry.id, name: entry.name,
                dots: rest.map { PillDot(id: $0.id, state: $0.status.displayState, comms: comms[$0.id] ?? .none) },
                dimmed: dimmed, memberNames: memberNames)))
        }

        // Who shares an unnamed window, so naming it can say "In it now: a, b".
        var looseByWindow: [String: [Agent]] = [:]
        for a in loose { if let w = a.windowId { looseByWindow[w, default: []].append(a) } }

        let looseShown = loose
            .filter { settings.includeInactive || $0.status.displayState != .gray || carries($0) }
            .sorted { a, b in
                let pa = carries(a) ? bubblePriority(.away) : bubblePriority(a.status)
                let pb = carries(b) ? bubblePriority(.away) : bubblePriority(b.status)
                if pa != pb { return pa < pb }
                if a.firstSeen != b.firstSeen { return a.firstSeen < b.firstSeen }
                return a.id < b.id
            }
        for a in looseShown {
            let members = a.windowId.flatMap { looseByWindow[$0] }?.sorted(by: tabOrder).map(name) ?? []
            named.append((rank(a), .agent(agentPill(a, windowName: nil, members: members))))
        }
        // Stable: equal ranks keep the order they were collected in.
        let ranked = named.enumerated().sorted { a, b in
            a.element.rank != b.element.rank ? a.element.rank < b.element.rank : a.offset < b.offset
        }
        return ranked.map(\.element.pill) + windows
    }

    static func usageNote(for a: Agent) -> String? {
        guard let usage = a.codexUsage else { return nil }
        var parts: [String] = []
        if let context = usage.contextPercent { parts.append("Context \(context)%") }
        if let rate = usage.rateUsedPercent { parts.append("Limit \(Int(rate.rounded()))%") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// What a needs-you agent wants, in one line.
    static func detail(for a: Agent) -> String? {
        let message = a.lastMessage?
            .split(whereSeparator: \.isNewline).first
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .flatMap { $0.isEmpty ? nil : $0 }
        switch a.status {
        case .needsAttention:
            return message ?? "Waiting on you"
        case .apiError:
            return message.map { "Stopped on an API error: \($0)" } ?? "Stopped on an API error"
        default:
            return nil
        }
    }
}
