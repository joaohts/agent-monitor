import Foundation

// MARK: - Roles and the roster (plain values)

/// A comms identity as the roster needs it. `attached` means the node holds a
/// live attachment for it, of any kind.
struct RoleIdentity: Equatable {
    let id: String
    let alias: String
    let persistent: Bool
    let attached: Bool
}

/// What the app remembers about a standing role between sessions, keyed by
/// comms agent id: the folder and Ghostty window it was last seen in (so an
/// empty role still has files and a group), since when it has been empty, and
/// the ledger file the owner pinned for it.
struct RoleMemory: Equatable {
    struct Entry: Codable, Equatable {
        var folder: String? = nil
        var windowId: String? = nil
        var emptySince: String? = nil
        var ledger: String? = nil

        var isBlank: Bool { folder == nil && windowId == nil && emptySince == nil && ledger == nil }
    }

    private(set) var entries: [String: Entry] = [:]

    init(_ entries: [String: Entry] = [:]) {
        self.entries = entries.filter { !$0.key.isEmpty && !$0.value.isBlank }
    }

    subscript(agentId: String?) -> Entry? {
        guard let agentId else { return nil }
        return entries[agentId]
    }

    /// A live session is attached to the role: remember where, and that it
    /// is not empty.
    mutating func sawAttached(_ agentId: String, folder: String?, windowId: String?) {
        guard !agentId.isEmpty else { return }
        var e = entries[agentId] ?? Entry()
        if let folder, !folder.isEmpty { e.folder = folder }
        if let windowId, !windowId.isEmpty { e.windowId = windowId }
        e.emptySince = nil
        if !e.isBlank { entries[agentId] = e }
    }

    /// The role was seen with nothing attached. The first sighting after an
    /// attachment is "since"; a role never seen attached has no known time.
    mutating func sawEmpty(_ agentId: String, at now: Date, wasAttached: Bool) {
        guard wasAttached, var e = entries[agentId], e.emptySince == nil else { return }
        e.emptySince = ISO8601.formatter.string(from: now)
        entries[agentId] = e
    }

    /// Repoints a role's ledger at a file, or (nil) back to the default.
    mutating func setLedger(_ path: String?, for agentId: String) {
        guard !agentId.isEmpty else { return }
        var e = entries[agentId] ?? Entry()
        e.ledger = path.flatMap { $0.isEmpty ? nil : $0 }
        if e.isBlank { entries.removeValue(forKey: agentId) } else { entries[agentId] = e }
    }

    /// Forgets identities that no longer exist in comms (retired).
    @discardableResult
    mutating func prune(existing agentIds: Set<String>) -> Bool {
        let before = entries.count
        entries = entries.filter { agentIds.contains($0.key) }
        return entries.count != before
    }

    static func load(from url: URL) -> RoleMemory {
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([String: Entry].self, from: data) else { return RoleMemory() }
        return RoleMemory(entries)
    }

    func save(to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(entries) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

enum RosterKind: String, Equatable {
    case role      // a persistent comms identity: a standing role
    case worker    // everything else: a passing worker
}

/// The text under NOW / RECAP / LAST PROMPT, and where it came from.
struct NowText: Equatable {
    enum Source: Equatable {
        case now               // what it wants, or a tool's own live status
        case recap(Date?)      // Claude Code's recap record
        case lastPrompt        // no recap: the last prompt the owner typed
        case noSession         // an empty role
    }
    let source: Source
    let text: String

    /// "RECAP · 15:02", "LAST PROMPT", "NOW", "NO SESSION".
    var label: String {
        switch source {
        case .now: return "NOW"
        case .recap(let at): return at.map { "RECAP · " + Durations.clock($0) } ?? "RECAP"
        case .lastPrompt: return "LAST PROMPT"
        case .noSession: return "NO SESSION"
        }
    }

    /// The first sentence, without its full stop: the roster row's one line.
    var firstSentence: String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        var end = line.endIndex
        var i = line.startIndex
        while i < line.endIndex {
            if ".!?".contains(line[i]) {
                let next = line.index(after: i)
                if next == line.endIndex || line[next] == " " { end = line[i] == "." ? i : next; break }
            }
            i = line.index(after: i)
        }
        return String(line[..<end]).trimmingCharacters(in: .whitespaces)
    }
}

/// One line of the roster: a session (a standing role or a passing worker),
/// or a standing role with nobody attached.
struct RosterEntry: Identifiable, Equatable {
    /// The session id; `role:<comms agent id>` for an empty role.
    let id: String
    let sessionId: String?
    let commsAgentId: String?
    /// The comms alias, when it has one.
    let alias: String?
    let name: String
    /// Named by its folder, for want of an alias or a given name.
    let nameIsFolder: Bool
    let kind: RosterKind
    let onComms: Bool
    /// The session folder, full path.
    let folder: String?
    let state: DisplayState
    let stateWord: String
    let windowId: String?
    let tabIndex: Int?
    /// When the current state began; for an empty role, since when it is
    /// empty, if known.
    let since: Date?
    let runStartedAt: Date?
    let accumulatedSeconds: Double
    let now: NowText?
    /// The command it is waiting to run, while it needs the owner.
    let command: String?
    let source: AgentSource?
    /// When it attached to its comms identity (roles and workers on comms).
    let attachedAt: Date?
    let startedAt: Date?
    let timeline: [StateChange]
    /// The ledger file the owner pinned for this role.
    let pinnedLedger: String?

    var isEmpty: Bool { state == .empty }

    /// What a saved tile order remembers: the role, else the session.
    var orderKey: String { commsAgentId ?? id }

    /// Last path component of the folder.
    var folderName: String? {
        folder.flatMap { $0.isEmpty ? nil : ($0 as NSString).lastPathComponent }
    }

    /// The folder with the home directory written as `~`.
    var folderDisplay: String? { folder.map(RoleFiles.abbreviate) }

    /// "worker" for a passing worker with a comms alias, "worker, not on
    /// comms" for one without; nothing for a standing role.
    var tag: String? {
        switch kind {
        case .role: return nil
        case .worker: return onComms ? "worker" : "worker, not on comms"
        }
    }

    /// "role", "worker", "worker, not on comms".
    var kindWord: String { tag ?? "role" }

    /// Second line of a row: "folder · what it is doing". A worker named by
    /// its folder does not repeat it.
    var rowDetail: String {
        if isEmpty { return "No session attached to this role" }
        let doing = now?.firstSentence ?? ""
        guard !nameIsFolder, let folderName else { return doing.isEmpty ? (folderName ?? "") : doing }
        return doing.isEmpty ? folderName : "\(folderName) · \(doing)"
    }

    /// The right-hand duration of a row or tile: how long it has been in its
    /// state ("2 min", "40 s"), or "since 09:12" for an empty role.
    func durationText(at now: Date) -> String? {
        if isEmpty { return since.map { "since " + Durations.clock($0, relativeTo: now) } }
        if state == .running {
            var seconds = accumulatedSeconds
            if let runStartedAt { seconds += now.timeIntervalSince(runStartedAt) }
            return Durations.coarse(seconds, hoursOnly: true)
        }
        return since.map { Durations.coarse(now.timeIntervalSince($0), hoursOnly: true) }
    }

    /// Seconds are on show: the shared clock has to tick each second.
    func showsSeconds(at now: Date) -> Bool {
        if isEmpty { return false }
        if state == .running {
            var seconds = accumulatedSeconds
            if let runStartedAt { seconds += now.timeIntervalSince(runStartedAt) }
            return seconds < 60
        }
        return since.map { now.timeIntervalSince($0) < 60 } ?? false
    }

    /// "work-mac · ~/integrator · Claude Code · window Work, tab 1 · attached 09:04"
    func metaLine(machine: String, windowName: String?, now: Date) -> String {
        var parts: [String] = []
        if !machine.isEmpty { parts.append(machine) }
        if let folderDisplay { parts.append(folderDisplay) }
        if let source { parts.append(source.harnessName) } else { parts.append("no session") }
        if windowId != nil || windowName != nil {
            let window = windowName.map { "window \($0)" } ?? "unnamed window"
            parts.append(tabIndex.map { "\(window), tab \($0)" } ?? window)
        }
        if isEmpty {
            if let since { parts.append("empty since " + Durations.clock(since, relativeTo: now)) }
        } else if let attachedAt {
            parts.append("attached " + Durations.clock(attachedAt, relativeTo: now))
        } else if let startedAt {
            parts.append("started " + Durations.clock(startedAt, relativeTo: now))
        }
        return parts.joined(separator: " · ")
    }

    /// TODAY as a strip and one total per state.
    func todaySummary(now: Date) -> TodaySummary? { TodaySummary.build(timeline, now: now) }

    /// TODAY: the state changes since midnight, newest first, each lasting
    /// until the next one. Consecutive changes that read the same are one
    /// line. The session's first line says how it began.
    func timelineRows(now: Date, limit: Int = 6) -> [TimelineRow] {
        var merged: [(at: Date, state: DisplayState, word: String)] = []
        for change in timeline {
            let state = change.status.displayState
            if let last = merged.last, last.state == state { continue }
            merged.append((change.at, state, change.status.stateWord))
        }
        var rows: [TimelineRow] = []
        for (i, change) in merged.enumerated() {
            let end = i + 1 < merged.count ? merged[i + 1].at : now
            var label = change.word
            if i == 0, let startedAt, abs(startedAt.timeIntervalSince(change.at)) < 2 {
                label = kind == .role ? "Attached to the role" : "Session started"
            }
            rows.append(TimelineRow(at: change.at, state: change.state, label: label,
                                    seconds: max(0, end.timeIntervalSince(change.at))))
        }
        return Array(rows.reversed().prefix(limit))
    }
}

/// Today at a glance, as the phone app shows it: one strip of the day's
/// states in proportion, and one total per state. No list of changes — a
/// session bounces between idle and inactive all day and the list only showed
/// the bouncing.
struct TodaySummary: Equatable {
    struct Span: Equatable, Identifiable {
        let id: Int
        let state: DisplayState
        let seconds: Double
    }
    struct Total: Equatable, Identifiable {
        let state: DisplayState
        let seconds: Double
        var id: String { state.rawValue }
    }
    /// The first recorded change of the day; the strip runs from here to now.
    let start: Date
    let spans: [Span]
    /// Running, Needs you, Idle, Inactive; a state under a second is left out.
    let totals: [Total]

    static let order: [DisplayState] = [.running, .needsYou, .idle, .gray]

    /// "42 s", "15 min", "1 h 05 min".
    static func format(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total) s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h " + String(format: "%02d", minutes % 60) + " min"
    }

    static func build(_ timeline: [StateChange], now: Date) -> TodaySummary? {
        guard let first = timeline.first else { return nil }
        var spans: [Span] = []
        var sums: [DisplayState: Double] = [:]
        for (i, change) in timeline.enumerated() {
            let end = i + 1 < timeline.count ? timeline[i + 1].at : now
            let seconds = max(0, end.timeIntervalSince(change.at))
            guard seconds > 0 else { continue }
            let state = change.status.displayState
            sums[state, default: 0] += seconds
            if let last = spans.last, last.state == state {
                spans[spans.count - 1] = Span(id: last.id, state: state, seconds: last.seconds + seconds)
            } else {
                spans.append(Span(id: spans.count, state: state, seconds: seconds))
            }
        }
        guard !spans.isEmpty else { return nil }
        let totals = order.compactMap { state -> Total? in
            guard let seconds = sums[state], seconds >= 1 else { return nil }
            return Total(state: state, seconds: seconds)
        }
        return TodaySummary(start: first.at, spans: spans, totals: totals)
    }
}

extension DisplayState {
    /// The state's name in the day's totals.
    var todayWord: String {
        switch self {
        case .running:  return "Running"
        case .needsYou: return "Needs you"
        case .idle:     return "Idle"
        case .gray:     return "Inactive"
        case .empty:    return "Empty"
        }
    }
}

struct TimelineRow: Equatable, Identifiable {
    let at: Date
    let state: DisplayState
    let label: String
    let seconds: Double
    var id: Date { at }
}

extension AgentSource {
    /// The tool's name as the card's meta line spells it.
    var harnessName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex:      return "Codex"
        case .cursor:     return "Cursor"
        }
    }
}

enum RosterGrouping: String, CaseIterable, Identifiable {
    case window, state, folder
    var id: Self { self }
    var label: String {
        switch self {
        case .window: return "Window"
        case .state:  return "State"
        case .folder: return "Folder"
        }
    }
}

/// A heading and its lines.
struct RosterGroup: Identifiable, Equatable {
    enum Kind: Equatable {
        case namedWindow(String)     // a window the owner named: rename pencil
        case unnamedWindow(String)   // one block of "Other windows": "Name this window"
        case noWindow                // sessions with no known Ghostty window
        case plain                   // a state or a folder
    }
    let id: String
    let kind: Kind
    let title: String
    let entries: [RosterEntry]

    var windowId: String? {
        switch kind {
        case .namedWindow(let id), .unnamedWindow(let id): return id
        case .noWindow, .plain: return nil
        }
    }

    var countText: String { entries.count == 1 ? "1 agent" : "\(entries.count) agents" }
}

/// What a group shows: lines, with quiet standing roles possibly folded.
enum RosterItem: Identifiable, Equatable {
    case entry(RosterEntry)
    case folded([RosterEntry])

    var id: String {
        switch self {
        case .entry(let e): return e.id
        case .folded(let list): return "folded:" + (list.first?.id ?? "")
        }
    }
}

/// How the tiles of a window are ordered.
enum TileOrder: String, CaseIterable, Identifiable {
    case tabs, status, custom
    var id: Self { self }
    var label: String {
        switch self {
        case .tabs:   return "Tab order"
        case .status: return "Status"
        case .custom: return "My order"
        }
    }
}

/// One tab of the tiles view: a named window, or everything else together.
struct TileWindow: Identifiable, Equatable {
    static let otherId = "other-windows"
    /// The tab that shows every window at once, one section per window.
    static let allId = "all-windows"
    let id: String
    let name: String
    /// In tab order.
    let entries: [RosterEntry]
    /// The owner gave this window its name (shown monospaced); the others
    /// carry a description.
    var named = false

    var needsYou: Bool { entries.contains { $0.state == .needsYou } }

    /// "2 running, 1 waiting on you"
    var summary: String {
        let running = entries.filter { $0.state == .running }.count
        let needing = entries.filter { $0.state == .needsYou }.count
        return "\(running) running, \(needing) waiting on you"
    }

    func ordered(_ order: TileOrder, saved: [String] = []) -> [RosterEntry] {
        switch order {
        case .tabs:
            return entries
        case .status:
            return entries.enumerated().sorted { a, b in
                let ra = Roster.statusRank(a.element.state), rb = Roster.statusRank(b.element.state)
                return ra != rb ? ra < rb : a.offset < b.offset
            }.map(\.element)
        case .custom:
            let keys = Roster.customOrder(saved: saved, current: entries.map(\.orderKey))
            let byKey = Dictionary(entries.map { ($0.orderKey, $0) }, uniquingKeysWith: { a, _ in a })
            return keys.compactMap { byKey[$0] }
        }
    }
}

/// Everyone the main window shows, in one stable order, with the groupings
/// derived from it. Built from plain values, by the live store and by the
/// fixtures alike.
struct Roster: Equatable {
    /// Named windows first (in naming order, each in tab order), then unnamed
    /// windows, then sessions with no known window.
    private(set) var entries: [RosterEntry] = []
    private(set) var windowNames = WindowNames()
    /// Unnamed window ids in the order they first hold someone.
    private(set) var unnamedWindows: [String] = []

    /// How long a standing role must have been quiet before it may fold.
    static let foldAfter: TimeInterval = 30 * 60

    /// - Standing role: the session's comms identity is persistent. Keyed by
    ///   comms agent id; named by the identity's alias.
    /// - Passing worker: every other session. Named by its comms alias if it
    ///   has one, else by a name given to it, else by its folder.
    /// - Empty role: a persistent identity with no live attachment. It sits in
    ///   the window and folder it was last seen in, when those are remembered.
    /// - Subagents ride with their parent; one whose parent is gone is a
    ///   worker of its own.
    ///
    /// `names` maps session id → the name to show (alias, `/name`, given name).
    static func build(agents: [Agent],
                      names: [String: String] = [:],
                      identities: [RoleIdentity] = [],
                      memory: RoleMemory = RoleMemory(),
                      windowNames: WindowNames = WindowNames()) -> Roster {
        let ids = Set(agents.map(\.id))
        let identityById = Dictionary(identities.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var list: [RosterEntry] = []
        var attachedRoles: Set<String> = []

        for a in agents {
            if let parent = a.parentSessionId, ids.contains(parent) { continue }
            let identity = a.commsAgentId.flatMap { identityById[$0] }
            let isRole = a.commsPersistent == true && a.commsAgentId != nil
            if isRole, let id = a.commsAgentId { attachedRoles.insert(id) }
            let given = names[a.id].flatMap { $0.isEmpty ? nil : $0 }
            let alias = identity?.alias ?? a.commsAlias
            let name = (isRole ? alias : nil) ?? given ?? alias ?? a.bubbleTitle
            let state = a.status.displayState
            list.append(RosterEntry(
                id: a.id, sessionId: a.id, commsAgentId: a.commsAgentId, alias: alias,
                name: name, nameIsFolder: given == nil && alias == nil,
                kind: isRole ? .role : .worker,
                onComms: a.commsAgentId != nil || a.commsAlias != nil,
                folder: a.cwd.flatMap { $0.isEmpty ? nil : $0 },
                state: state, stateWord: a.status.stateWord,
                windowId: a.windowId, tabIndex: a.tabIndex,
                since: ISO8601.formatter.date(from: a.lastUpdate),
                runStartedAt: a.runStartedAt, accumulatedSeconds: a.accumulatedSeconds,
                now: nowText(for: a),
                command: state == .needsYou ? a.pendingCommand : nil,
                source: a.source,
                attachedAt: a.commsAttachedAt,
                startedAt: ISO8601.formatter.date(from: a.firstSeen),
                timeline: a.timeline,
                pinnedLedger: isRole ? memory[a.commsAgentId]?.ledger : nil))
        }

        for identity in identities where identity.persistent && !identity.attached
            && !attachedRoles.contains(identity.id) {
            let remembered = memory[identity.id]
            list.append(RosterEntry(
                id: "role:" + identity.id, sessionId: nil, commsAgentId: identity.id, alias: identity.alias,
                name: identity.alias, nameIsFolder: false, kind: .role, onComms: true,
                folder: remembered?.folder,
                state: .empty, stateWord: "Empty",
                windowId: remembered?.windowId, tabIndex: nil,
                since: remembered?.emptySince.flatMap { ISO8601.formatter.date(from: $0) },
                runStartedAt: nil, accumulatedSeconds: 0,
                now: NowText(source: .noSession, text: "Nobody is attached to this role."),
                command: nil, source: nil, attachedAt: nil, startedAt: nil, timeline: [],
                pinnedLedger: remembered?.ledger))
        }

        // One stable order: by window, then tab, then age; empty roles last
        // in their window.
        func windowRank(_ e: RosterEntry) -> (Int, Int) {
            guard let w = e.windowId else { return (2, 0) }
            if let i = windowNames.entries.firstIndex(where: { $0.id == w }) { return (0, i) }
            return (1, 0)
        }
        var unnamed: [String] = []
        for e in list {
            if let w = e.windowId, windowNames.name(for: w) == nil, !unnamed.contains(w) { unnamed.append(w) }
        }
        // An empty role whose remembered window is gone has no window.
        let liveWindows = Set(list.compactMap { $0.isEmpty ? nil : $0.windowId })
            .union(windowNames.entries.map(\.id))
        list = list.map { e in
            guard e.isEmpty, let w = e.windowId, !liveWindows.contains(w) else { return e }
            return e.movedOutOfWindow()
        }
        unnamed.removeAll { w in !list.contains { $0.windowId == w } }

        let indexed = list.enumerated().sorted { x, y in
            let a = x.element, b = y.element
            let ra = windowRank(a), rb = windowRank(b)
            if ra != rb { return ra < rb }
            if ra.0 == 1 {
                let ia = unnamed.firstIndex(of: a.windowId ?? "") ?? 0
                let ib = unnamed.firstIndex(of: b.windowId ?? "") ?? 0
                if ia != ib { return ia < ib }
            }
            if a.isEmpty != b.isEmpty { return b.isEmpty }
            let ta = a.tabIndex ?? Int.max, tb = b.tabIndex ?? Int.max
            if ta != tb { return ta < tb }
            let sa = a.startedAt ?? .distantFuture, sb = b.startedAt ?? .distantFuture
            if sa != sb { return sa < sb }
            return x.offset < y.offset
        }
        return Roster(entries: indexed.map(\.element), windowNames: windowNames, unnamedWindows: unnamed)
    }

    /// What it is doing: what it wants while it needs the owner, a tool's own
    /// live status, Claude Code's recap, else the last prompt.
    static func nowText(for a: Agent) -> NowText? {
        func clean(_ s: String?) -> String? {
            guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
            return t
        }
        if a.status.displayState == .needsYou, let wants = BubblePills.detail(for: a) {
            return NowText(source: .now, text: wants)
        }
        if a.status == .running, let live = clean(a.liveStatus) {
            return NowText(source: .now, text: live)
        }
        if let recap = clean(a.recapText) {
            return NowText(source: .recap(a.recapAt), text: recap)
        }
        if let prompt = clean(a.lastPrompt) ?? clean(a.generatedTitle) ?? clean(a.initialTask) {
            return NowText(source: .lastPrompt, text: prompt)
        }
        return nil
    }

    static func statusRank(_ state: DisplayState) -> Int {
        switch state {
        case .needsYou: return 0
        case .running:  return 1
        case .idle:     return 2
        case .gray:     return 3
        case .empty:    return 4
        }
    }

    var isEmpty: Bool { entries.isEmpty }

    var needsYouCount: Int { entries.filter { $0.state == .needsYou }.count }

    /// "1 agent is waiting on you."
    var needsYouBanner: String? {
        switch needsYouCount {
        case 0: return nil
        case 1: return "1 agent is waiting on you."
        default: return "\(needsYouCount) agents are waiting on you."
        }
    }

    func entry(_ id: String?) -> RosterEntry? {
        guard let id else { return nil }
        return entries.first { $0.id == id }
    }

    func windowName(for entry: RosterEntry) -> String? { windowNames.name(for: entry.windowId) }

    /// Who the card opens on: whoever needs the owner, else the first line.
    var defaultSelection: String? {
        (entries.first { $0.state == .needsYou } ?? entries.first)?.id
    }

    func groups(by grouping: RosterGrouping) -> [RosterGroup] {
        switch grouping {
        case .window:
            var groups: [RosterGroup] = []
            for w in windowNames.entries {
                let members = entries.filter { $0.windowId == w.id }
                guard !members.isEmpty else { continue }
                groups.append(RosterGroup(id: "window:" + w.id, kind: .namedWindow(w.id), title: w.name, entries: members))
            }
            for w in unnamedWindows {
                let members = entries.filter { $0.windowId == w }
                guard !members.isEmpty else { continue }
                groups.append(RosterGroup(id: "window:" + w, kind: .unnamedWindow(w), title: "", entries: members))
            }
            let loose = entries.filter { $0.windowId == nil }
            if !loose.isEmpty {
                groups.append(RosterGroup(id: "no-window", kind: .noWindow, title: "Not in a Ghostty window", entries: loose))
            }
            return groups
        case .state:
            let sections: [(String, [DisplayState])] = [
                ("Needs you", [.needsYou]), ("Running", [.running]), ("Idle", [.idle, .gray]), ("Empty", [.empty]),
            ]
            return sections.compactMap { title, states in
                let members = states.flatMap { s in entries.filter { $0.state == s } }
                return members.isEmpty ? nil
                    : RosterGroup(id: "state:" + title, kind: .plain, title: title, entries: members)
            }
        case .folder:
            var order: [String] = []
            var byFolder: [String: [RosterEntry]] = [:]
            for e in entries {
                let key = e.folder ?? ""
                if byFolder[key] == nil { order.append(key) }
                byFolder[key, default: []].append(e)
            }
            // Roles with no remembered folder go last.
            order.sort { a, b in a.isEmpty == b.isEmpty ? false : b.isEmpty }
            return order.map { key in
                RosterGroup(id: "folder:" + key, kind: .plain,
                            title: key.isEmpty ? "No folder known" : RoleFiles.abbreviate(key),
                            entries: byFolder[key] ?? [])
            }
        }
    }

    /// The lines of a window group. Standing roles that have been quiet for
    /// `foldAfter` fold into one line where the first of them stood, as long
    /// as there are at least two and none of them is `keep` (the selection)
    /// and the group is not `expanded`.
    static func items(for entries: [RosterEntry], now: Date, expanded: Bool = false,
                      keep: String? = nil) -> [RosterItem] {
        let foldable = entries.filter { e in
            guard e.kind == .role, e.state == .idle || e.state == .gray, let since = e.since else { return false }
            return now.timeIntervalSince(since) >= foldAfter
        }
        guard !expanded, foldable.count >= 2, !foldable.contains(where: { $0.id == keep }) else {
            return entries.map { .entry($0) }
        }
        let folded = Set(foldable.map(\.id))
        var items: [RosterItem] = []
        var placed = false
        for e in entries {
            if folded.contains(e.id) {
                if !placed { items.append(.folded(foldable)); placed = true }
            } else {
                items.append(.entry(e))
            }
        }
        return items
    }

    /// "cto, bridge · quiet since this morning"
    static func foldedSummary(_ entries: [RosterEntry], now: Date, calendar: Calendar = .current) -> String {
        let names = entries.map(\.name).joined(separator: ", ")
        guard let latest = entries.compactMap(\.since).max() else { return "\(names) · quiet" }
        let since: String
        if calendar.isDate(latest, inSameDayAs: now),
           calendar.component(.hour, from: latest) < 12, calendar.component(.hour, from: now) >= 12 {
            since = "this morning"
        } else {
            since = Durations.clock(latest, relativeTo: now, calendar: calendar)
        }
        return "\(names) · quiet since \(since)"
    }

    /// The tabs of the tiles view: each named window that holds someone, then
    /// each window without a name on its own, then whoever is in no Ghostty
    /// window. Agents stay grouped by the window they are in, named or not.
    var tileWindows: [TileWindow] {
        var tabs: [TileWindow] = []
        for w in windowNames.entries {
            let members = entries.filter { $0.windowId == w.id }
            if !members.isEmpty { tabs.append(TileWindow(id: w.id, name: w.name, entries: members, named: true)) }
        }
        let unnamed = unnamedWindows.compactMap { wid -> (String, [RosterEntry])? in
            let members = entries.filter { $0.windowId == wid }
            return members.isEmpty ? nil : (wid, members)
        }
        for (index, window) in unnamed.enumerated() {
            tabs.append(TileWindow(id: window.0, name: "Window #\(index + 1)", entries: window.1))
        }
        let placed = Set(tabs.flatMap { $0.entries.map(\.id) })
        let rest = entries.filter { !placed.contains($0.id) }
        if !rest.isEmpty {
            tabs.append(TileWindow(id: TileWindow.otherId, name: "Not in a Ghostty window", entries: rest))
        }
        return tabs
    }

    /// "My order" for a window: the saved keys that are still there, in their
    /// saved order, then anyone new in tab order.
    static func customOrder(saved: [String], current: [String]) -> [String] {
        let present = Set(current)
        var seen: Set<String> = []
        var keys = saved.filter { present.contains($0) && seen.insert($0).inserted }
        keys += current.filter { seen.insert($0).inserted }
        return keys
    }

    /// Dragging `key` onto `target` puts it where `target` is.
    static func move(_ key: String, onto target: String, in order: [String]) -> [String] {
        guard key != target, order.contains(key), let to = order.firstIndex(of: target) else { return order }
        var next = order.filter { $0 != key }
        next.insert(key, at: min(to, next.count))
        return next
    }
}

private extension RosterEntry {
    func movedOutOfWindow() -> RosterEntry {
        RosterEntry(id: id, sessionId: sessionId, commsAgentId: commsAgentId, alias: alias, name: name,
                    nameIsFolder: nameIsFolder, kind: kind, onComms: onComms, folder: folder, state: state,
                    stateWord: stateWord, windowId: nil, tabIndex: nil, since: since,
                    runStartedAt: runStartedAt, accumulatedSeconds: accumulatedSeconds, now: now,
                    command: command, source: source, attachedAt: attachedAt, startedAt: startedAt,
                    timeline: timeline, pinnedLedger: pinnedLedger)
    }
}

// MARK: - Durations and clock times

enum Durations {
    /// "40 s", "3 min", "3 h 27 min"; with `hoursOnly`, "3 h" past the hour.
    /// From a day on, whole days only: "3 d".
    static func coarse(_ seconds: Double, hoursOnly: Bool = false) -> String {
        let total = max(0, Int(seconds))
        if total < 60 { return "\(total) s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        if h >= 24 { return "\(h / 24) d" }
        return (hoursOnly || m == 0) ? "\(h) h" : "\(h) h \(m) min"
    }

    /// A total as the Stats figures read: "6 h 12 min", "1 h 05 min",
    /// "48 min", "40 s".
    static func figure(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return total == 0 ? "0 min" : "\(total) s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) min" }
        return String(format: "%d h %02d min", minutes / 60, minutes % 60)
    }

    private static let hhmm: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dayAndTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd/MM HH:mm"
        return f
    }()

    /// "On 27/11 at 18:40"
    static func dayAndClock(_ date: Date) -> String {
        let parts = dayAndTime.string(from: date).split(separator: " ")
        return parts.count == 2 ? "On \(parts[0]) at \(parts[1])" : dayAndTime.string(from: date)
    }

    /// "15:02" in the local time zone.
    static func clock(_ date: Date) -> String { hhmm.string(from: date) }

    /// "15:02", or "27/11 18:40" when it was not on the same day as `now`.
    static func clock(_ date: Date, relativeTo now: Date, calendar: Calendar = .current) -> String {
        calendar.isDate(date, inSameDayAs: now) ? hhmm.string(from: date) : dayAndTime.string(from: date)
    }
}

// MARK: - Role files

/// Who a role is, from `CLAUDE.md` (or `AGENTS.md`) in its folder.
struct RoleIntro: Equatable {
    let fileName: String
    let title: String?
    let paragraph: String?
}

/// The state a role keeps, from its ledger: the first `##` section and the
/// end of the file. The format of the ledger is not interpreted.
struct LedgerExcerpt: Equatable {
    let path: String
    /// The owner pointed the role at this file; otherwise it is the default.
    let pinned: Bool
    let sectionTitle: String?
    let sectionLines: [String]
    let lastLines: [String]

    /// "LEDGER · BRANCHES"
    var heading: String { sectionTitle.map { "LEDGER · " + $0.uppercased() } ?? "LEDGER" }
}

/// Everything a card or tile shows from a role's own files.
struct RoleFileContent: Equatable {
    var intro: RoleIntro? = nil
    var ledger: LedgerExcerpt? = nil
    /// A pinned file that could not be read.
    var missingPinned: String? = nil
}

enum RoleFiles {
    /// How many lines of the first section, and of the end of the file, a
    /// card shows. Tiles show the first two and the last one.
    static let sectionLineLimit = 4
    static let lastLineLimit = 3

    static let introNames = ["CLAUDE.md", "AGENTS.md"]

    /// `/Users/someone/x` → `~/x`.
    static func abbreviate(_ path: String) -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts[0].isEmpty, parts[1] == "Users" else { return path }
        return (["~"] + parts.dropFirst(3)).joined(separator: "/")
    }

    private static func isHeading(_ line: Substring) -> Bool { line.hasPrefix("#") }

    private static func headingText(_ line: Substring) -> String {
        String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
    }

    /// A line as shown: trimmed, without its list bullet.
    private static func shown(_ line: Substring) -> String {
        var t = line.trimmingCharacters(in: .whitespaces)
        for bullet in ["- ", "* ", "+ "] where t.hasPrefix(bullet) {
            t = String(t.dropFirst(bullet.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        return t
    }

    private static func isContent(_ line: Substring) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return !t.isEmpty && !t.hasPrefix("#") && !t.allSatisfy { $0 == "-" || $0 == "=" || $0 == "*" }
            && !t.hasPrefix("```")
    }

    /// The first heading and the first paragraph of a role's `CLAUDE.md`.
    /// A leading front-matter block is skipped.
    static func intro(markdown: String) -> (title: String?, paragraph: String?) {
        var lines = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)[...]
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let close = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            lines = lines[(close + 1)...]
        }
        var title: String?
        var paragraph: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if isHeading(line[...]) {
                if !paragraph.isEmpty { break }
                if title == nil { title = headingText(line[...]) }
                continue
            }
            if trimmed.isEmpty {
                if !paragraph.isEmpty { break }
                continue
            }
            guard isContent(line[...]) else { continue }
            paragraph.append(trimmed)
        }
        let text = paragraph.joined(separator: " ")
        return (title.flatMap { $0.isEmpty ? nil : $0 }, text.isEmpty ? nil : text)
    }

    /// The first `##` section (its heading and first non-empty lines) and the
    /// last non-empty lines of the file. `tail` is the end of a file too large
    /// to read whole; without it the last lines come from `head`, and never
    /// repeat a line already shown from the section.
    static func ledgerExcerpt(head: String, tail: String? = nil,
                              sectionLimit: Int = sectionLineLimit, lastLimit: Int = lastLineLimit)
        -> (title: String?, section: [String], last: [String]) {
        let lines = head.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var title: String?
        var section: [String] = []
        var lastShown = -1
        if let start = lines.firstIndex(where: { $0.hasPrefix("## ") }) {
            title = headingText(lines[start])
            var i = start + 1
            while i < lines.count, section.count < sectionLimit, !isHeading(lines[i]) {
                if isContent(lines[i]) { section.append(shown(lines[i])); lastShown = i }
                i += 1
            }
        }
        var last: [String] = []
        if let tail {
            // The first line of a tail may be cut in the middle: leave it out.
            let tailLines = tail.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).dropFirst()
            last = tailLines.filter(isContent).suffix(lastLimit).map(shown)
        } else {
            let rest = lines.indices.filter { $0 > lastShown && isContent(lines[$0]) }
            // Without a section there is no "top" to keep apart from the end.
            last = rest.suffix(lastLimit).map { shown(lines[$0]) }
        }
        return (title.flatMap { $0.isEmpty ? nil : $0 }, section, last)
    }

    /// The default ledger among a folder's file names: `LEDGER.md`, else the
    /// first `*ledger*.md` (case-insensitive) in name order.
    static func defaultLedgerName(among names: [String]) -> String? {
        if names.contains("LEDGER.md") { return "LEDGER.md" }
        return names
            .filter { $0.lowercased().hasSuffix(".md") && $0.lowercased().contains("ledger") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .first
    }

    // MARK: Reading (the only part that touches files)

    private static let wholeFileLimit = 512 * 1024
    private static let headBytes = 64 * 1024
    private static let tailBytes = 16 * 1024

    /// A file's text; for a large file, its beginning and its end.
    static func readHeadTail(_ path: String) -> (head: String, tail: String?)? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: 0)
        if size <= UInt64(wholeFileLimit) {
            guard let data = try? handle.readToEnd() ?? Data() else { return nil }
            return (String(decoding: data, as: UTF8.self), nil)
        }
        guard let head = try? handle.read(upToCount: headBytes) else { return nil }
        try? handle.seek(toOffset: size - UInt64(tailBytes))
        let tail = (try? handle.readToEnd()) ?? Data()
        return (String(decoding: head, as: UTF8.self), String(decoding: tail, as: UTF8.self))
    }

    /// Where a role's ledger is: the pinned file, else the folder's default.
    static func ledgerPath(folder: String?, pinned: String?) -> String? {
        if let pinned, !pinned.isEmpty { return pinned }
        guard let folder, !folder.isEmpty,
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder),
              let name = defaultLedgerName(among: names) else { return nil }
        return (folder as NSString).appendingPathComponent(name)
    }

    static func introPath(folder: String?) -> String? {
        guard let folder, !folder.isEmpty else { return nil }
        return introNames.map { (folder as NSString).appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0) }
    }

    /// Reads what a card shows for one role. Local files only.
    static func read(folder: String?, pinnedLedger: String?) -> RoleFileContent {
        var content = RoleFileContent()
        if let path = introPath(folder: folder), let text = readHeadTail(path) {
            let intro = intro(markdown: text.head)
            if intro.title != nil || intro.paragraph != nil {
                content.intro = RoleIntro(fileName: (path as NSString).lastPathComponent,
                                          title: intro.title, paragraph: intro.paragraph)
            }
        }
        if let path = ledgerPath(folder: folder, pinned: pinnedLedger) {
            if let text = readHeadTail(path) {
                let excerpt = ledgerExcerpt(head: text.head, tail: text.tail)
                content.ledger = LedgerExcerpt(path: path, pinned: pinnedLedger?.isEmpty == false,
                                               sectionTitle: excerpt.title, sectionLines: excerpt.section,
                                               lastLines: excerpt.last)
            } else if pinnedLedger?.isEmpty == false {
                content.missingPinned = path
            }
        }
        return content
    }
}

// MARK: - Role files on screen (read and watched only while shown)

/// Holds the file excerpts of the cards and tiles that are on screen, and
/// watches their files for as long as they are. Nothing is read or watched
/// for a role nobody is looking at, and everything stops while the window is
/// not visible.
@MainActor
final class RoleFileStore: ObservableObject {
    @Published private(set) var content: [String: RoleFileContent] = [:]

    private struct Shown: Equatable {
        var folder: String?
        var pinnedLedger: String?
    }
    private var shown: [String: Shown] = [:]
    private var watchers: [String: [DispatchSourceFileSystemObject]] = [:]
    private var pendingReload: Set<String> = []

    /// False while the main window is closed, minimised or fully covered.
    var active = true {
        didSet {
            guard active != oldValue else { return }
            if active {
                for key in shown.keys { reload(key) }
            } else {
                for key in Array(watchers.keys) { stopWatching(key) }
            }
        }
    }

    /// A card or tile for `key` came on screen (or its folder or pinned
    /// ledger changed).
    func show(_ key: String, folder: String?, pinnedLedger: String?) {
        let next = Shown(folder: folder, pinnedLedger: pinnedLedger)
        guard shown[key] != next else { return }
        shown[key] = next
        if active { reload(key) }
    }

    /// The card or tile went away.
    func hide(_ key: String) {
        guard shown.removeValue(forKey: key) != nil else { return }
        stopWatching(key)
        content.removeValue(forKey: key)
    }

    /// Forgets everyone who is not in `keys` (sessions that ended).
    func keep(only keys: Set<String>) {
        for key in shown.keys where !keys.contains(key) { hide(key) }
    }

    private func reload(_ key: String) {
        guard let what = shown[key] else { return }
        let fresh = RoleFiles.read(folder: what.folder, pinnedLedger: what.pinnedLedger)
        if content[key] != fresh { content[key] = fresh }
        watch(key, what: what, ledgerPath: fresh.ledger?.path ?? fresh.missingPinned)
    }

    /// The folder (a file appearing, or being replaced by an editor's atomic
    /// save), the role file and the ledger file.
    private func watch(_ key: String, what: Shown, ledgerPath: String?) {
        stopWatching(key)
        var paths: [String] = []
        if let folder = what.folder, !folder.isEmpty { paths.append(folder) }
        if let intro = RoleFiles.introPath(folder: what.folder) { paths.append(intro) }
        if let ledgerPath {
            paths.append(ledgerPath)
            let parent = (ledgerPath as NSString).deletingLastPathComponent
            if !paths.contains(parent) { paths.append(parent) }
        }
        var sources: [DispatchSourceFileSystemObject] = []
        for path in paths {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.scheduleReload(key) }
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            sources.append(source)
        }
        watchers[key] = sources
    }

    /// A save is often several events in a row; read once after they settle.
    private func scheduleReload(_ key: String) {
        guard !pendingReload.contains(key) else { return }
        pendingReload.insert(key)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            self.pendingReload.remove(key)
            if self.active { self.reload(key) }
        }
    }

    private func stopWatching(_ key: String) {
        for source in watchers.removeValue(forKey: key) ?? [] { source.cancel() }
    }

    /// How many files are being watched (for the headless check).
    var watchedCount: Int { watchers.values.reduce(0) { $0 + $1.count } }
}
