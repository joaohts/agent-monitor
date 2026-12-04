import SwiftUI
import AppKit
import Combine

// MARK: - Store

@MainActor
final class AgentStore: ObservableObject {
    @Published var agents: [Agent] = []
    // Floating-bubbles overlay: a separate always-on-top, click-through window
    // that coexists with the regular (normal-level) main window.
    @Published var bubblesVisible: Bool = (UserDefaults.standard.object(forKey: "agentMonitor.bubblesVisible") as? Bool) ?? false {
        didSet { UserDefaults.standard.set(bubblesVisible, forKey: "agentMonitor.bubblesVisible") }
    }
    @Published var bubbleCorner: BubbleCorner = BubbleCorner(rawValue: UserDefaults.standard.string(forKey: "agentMonitor.bubbleCorner") ?? "") ?? .topRight {
        didSet { UserDefaults.standard.set(bubbleCorner.rawValue, forKey: "agentMonitor.bubbleCorner") }
    }
    // Which display the overlay lives on. Empty = the main display. Stored by the
    // display's localized name so it survives relaunch / replug. The panel can only
    // float over fullscreen apps on the display it actually sits on, so on a
    // multi-monitor setup you pin it to the screen where you run fullscreen apps.
    @Published var bubbleDisplay: String = UserDefaults.standard.string(forKey: "agentMonitor.bubbleDisplay") ?? "" {
        didSet { UserDefaults.standard.set(bubbleDisplay, forKey: "agentMonitor.bubbleDisplay") }
    }
    // "Expand": also show inactive sessions in the overlay (dimmed + smaller).
    @Published var showInactive: Bool = (UserDefaults.standard.object(forKey: "agentMonitor.showInactive") as? Bool) ?? false {
        didSet { UserDefaults.standard.set(showInactive, forKey: "agentMonitor.showInactive") }
    }
    // A named window whose agents have all gone gray stays as a dimmed pill.
    @Published var keepNamedWindowsWhenQuiet: Bool = (UserDefaults.standard.object(forKey: "agentMonitor.keepNamedWindowsWhenQuiet") as? Bool) ?? false {
        didSet { UserDefaults.standard.set(keepNamedWindowsWhenQuiet, forKey: "agentMonitor.keepNamedWindowsWhenQuiet") }
    }
    // "Hide until it runs again": agents the owner sent away from the bubbles.
    // An agent comes back the next time it starts a run or needs the owner
    // (see rebuildView). In memory only: a relaunch shows everyone again.
    @Published private(set) var hiddenUntilRun: Set<String> = []

    func hideUntilRuns(_ agentId: String) {
        hiddenUntilRun.insert(agentId)
    }

    // User-assigned display names (per session). Shown in the bubble + main
    // window, and pushed verbatim as the Ghostty tab title. Persisted.
    @Published private(set) var customNames: [String: String] = [:]

    func customName(for id: String) -> String? {
        guard let n = customNames[id], !n.isEmpty else { return nil }
        return n
    }

    /// The session's display name: comms-board alias (agent self-registered,
    /// wins while present) > `/name` set inside the session > user-set custom
    /// name > nil (caller falls back to the "project #N" default).
    ///
    /// The alias stays on top because it's the identity other agents address the
    /// session by, and it's explicitly released on `comms close`. `/name` sits
    /// above the name set here because it's the fresher in-session signal.
    func displayName(for agent: Agent) -> String? {
        CommsNodeModel.shared.alias(harnessID: agent.id) ?? agent.commsAlias ?? sessionNames[agent.id] ?? customName(for: agent.id)
    }

    func setCustomName(_ name: String?, for id: String) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty { customNames.removeValue(forKey: id) }
        else { customNames[id] = trimmed }
        persistCustomNames()
        // Push the new name to the Ghostty tab right away (bypass the throttle —
        // this is a direct user action, not a background tick).
        lastGhosttyReconcile = .distantPast
        reconcileGhostty()
        restampAgents()
    }

    func toggleBubbles() {
        bubblesVisible.toggle()
    }

    /// Expand/collapse inactive sessions in the overlay. Turning it on also
    /// shows the overlay so the hotkey is useful from anywhere.
    func toggleInactive() {
        showInactive.toggle()
        if showInactive {
            bubblesVisible = true
            // "Show everything that is hidden" also brings back the agents
            // sent away with "Hide until it runs again".
            if !hiddenUntilRun.isEmpty { hiddenUntilRun = [] }
        }
    }

    func cycleBubbleCorner() {
        // Showing the overlay if hidden, so the hotkey is useful from anywhere.
        if !bubblesVisible { bubblesVisible = true }
        let all = BubbleCorner.allCases
        let i = all.firstIndex(of: bubbleCorner) ?? 0
        bubbleCorner = all[(i + 1) % all.count]
    }

    // ── Jump-to-session ──
    /// The ordered pills of the overlay, top to bottom. Also the index space
    /// of the ⌥1-9 / ⌥` hotkeys, whether or not the overlay is on screen.
    var bubblePills: [BubblePill] {
        var names: [String: String] = [:]
        for a in agents {
            if let name = displayName(for: a), !name.isEmpty { names[a.id] = name }
        }
        var comms: [String: CommsMark] = [:]
        // Match the immutable harness session id, not an alias that may have
        // moved to another session.
        for a in agents {
            guard let identity = CommsNodeModel.shared.identity(harnessID: a.id) else { continue }
            comms[a.id] = identity.online ? .listening : .registered
        }
        return BubblePills.build(
            agents: agents, names: names, windowNames: windowNames, hidden: hiddenUntilRun,
            comms: comms,
            settings: BubbleSettings(keepNamedWindowsWhenQuiet: keepNamedWindowsWhenQuiet,
                                     includeInactive: showInactive))
    }

    private var cycleCursor = 0

    /// ⌥N — the Nth pill, counting from the top.
    func focusBubble(at index: Int) {
        let list = bubblePills
        guard index >= 0, index < list.count else { return }
        focus(pill: list[index])
    }

    /// ⌥` — bounce to the next pill, wrapping around (mirrors ⌘` window cycle).
    func focusNextSession() {
        let list = bubblePills
        guard !list.isEmpty else { return }
        if cycleCursor >= list.count { cycleCursor = 0 }
        let pill = list[cycleCursor]
        cycleCursor = (cycleCursor + 1) % list.count
        focus(pill: pill)
    }

    /// An agent pill jumps to that agent's tab; a folded window pill brings
    /// its Ghostty window forward (its first tab).
    func focus(pill: BubblePill) {
        switch pill {
        case .agent(let a):
            if let agent = agents.first(where: { $0.id == a.agentId }) { focus(agent: agent) }
        case .window(let w):
            Ghostty.focusWindow(id: w.windowId)
        }
    }

    func focus(agent: Agent) {
        guard let cwd = agent.cwd, !cwd.isEmpty else { return }
        // Cursor lives in its own app; terminal agents share the Ghostty path.
        if agent.source == .cursor {
            provider(for: agent.source)?.focus(agent: agent)
            return
        }
        // Subagents share the parent's terminal. Prefer the tty-derived binding
        // (exact), then the reconciled map, then the legacy raw hook id, then
        // occurrence-th tab.
        let key = agent.parentSessionId ?? agent.id
        let owner = agent.parentSessionId == nil ? agent : agents.first(where: { $0.id == key })
        let viaTty = owner?.tty.flatMap { ttySurface[$0] }
        let tid = viaTty ?? sessionTerminal[key] ?? agent.terminalId ?? parentTerminalId(of: agent)
        Ghostty.focus(terminalId: tid, cwd: cwd, occurrence: agent.siblingIndex ?? 1)
    }

    private func parentTerminalId(of agent: Agent) -> String? {
        guard let pid = agent.parentSessionId else { return nil }
        return agents.first(where: { $0.id == pid })?.terminalId
    }

    // ── Ghostty session↔terminal mapping ──
    // sessionId → stable Ghostty terminal id. Locked when a session first
    // appears (usually unambiguous: one new session + one new terminal in a
    // cwd) and persisted so app restarts don't re-derive it.
    private var sessionTerminal: [String: String] = [:]
    private var appliedTitles: [String: String] = [:]   // terminal id → last title we set
    // tty → surface id, resolved by the OSC title round-trip. The durable half
    // of the mapping: a tab keeps its tty for life, so this survives session
    // churn (claude restarted in the same tab) and app restarts. Persisted.
    private var ttySurface: [String: String] = [:]
    private var appliedTtyTitles: [String: String] = [:]  // tty → last title written
    private var pendingMarkers: [String: (sid: String, marker: String)] = [:]
    private var bindFailures: [String: Int] = [:]         // tty → failed handshakes
    private var lastGhosttyReconcile: Date = .distantPast
    // Tabs released by a dead or remapped session: their title still shows that
    // session's name, so they get reset to the plain directory name next pass.
    private var pendingTitleResets: Set<String> = []

    // ── Ghostty windows ──
    // The latest successful listing (windows, and each tab's terminal with its
    // window id and tab index). Refreshed by the reconcile passes (session
    // start / stop / remap) and when the app becomes active — never on a timer.
    private var ghosttyListing: GhosttyListing?
    private var lastWindowRefresh: Date = .distantPast

    /// Names the owner gave to Ghostty windows. A name lives as long as its
    /// window: it is dropped when a successful listing no longer has the id.
    @Published private(set) var windowNames = WindowNames()

    private var windowNamesURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("agent-monitor-window-names.json")
    }

    /// Names or renames a Ghostty window; an empty name removes it.
    func setWindowName(_ name: String, for windowId: String) {
        var names = windowNames
        names.setName(name, for: windowId)
        guard names != windowNames else { return }
        windowNames = names
        windowNames.save(to: windowNamesURL)
    }

    func removeWindowName(for windowId: String) {
        setWindowName("", for: windowId)
    }

    /// Every window of the latest listing, in Ghostty's order.
    var ghosttyWindows: [GhosttyWindow] { ghosttyListing?.windows ?? [] }

    /// Re-lists Ghostty's windows and tabs (one AppleScript pass) so window
    /// membership, tab order and window names follow what the owner did by
    /// hand: moved a tab, closed a window. Called when the app becomes active
    /// and before naming a window.
    func refreshGhosttyWindows() {
        guard Ghostty.isInstalled else { return }
        let now = Date()
        guard now.timeIntervalSince(lastWindowRefresh) >= 1.5 else { return }
        lastWindowRefresh = now
        guard let listing = Ghostty.list() else { return }
        adoptListing(listing)
        restampAgents()
    }

    private func adoptListing(_ listing: GhosttyListing) {
        // The listing is not published itself, and a window can come or go
        // without any agent changing: say so, for the views that list windows.
        if listing != ghosttyListing { objectWillChange.send() }
        ghosttyListing = listing
        lastWindowRefresh = Date()
        // Only a listing that reported an id for every window says anything
        // about which named windows are still there.
        guard listing.windowIdsComplete else { return }
        var terminals = Dictionary(listing.windows.map { ($0.id, Set<String>()) }, uniquingKeysWith: { a, _ in a })
        for t in listing.terminals where !t.windowId.isEmpty { terminals[t.windowId, default: []].insert(t.id) }
        var names = windowNames
        if names.reconcile(windows: terminals, now: Date(), missing: &missingWindows) {
            windowNames = names
            windowNames.save(to: windowNamesURL)
        }
    }

    /// Named windows absent from Ghostty's listings, and since when.
    private var missingWindows: [String: Date] = [:]

    /// Stamps each agent with what the store knows from elsewhere: where its
    /// tab sits (through the terminal-id binding) and its comms identity.
    /// Subagents share their parent's tab.
    private func stamp(_ agents: [Agent]) -> [Agent] {
        var terminalById: [String: GhosttyTerminal] = [:]
        for t in ghosttyListing?.terminals ?? [] { terminalById[t.id] = t }
        let byId = Dictionary(agents.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let comms = CommsNodeModel.shared
        return agents.map { a in
            var copy = a
            let owner = a.parentSessionId.flatMap { byId[$0] } ?? a
            let tid = owner.tty.flatMap { ttySurface[$0] } ?? sessionTerminal[owner.id] ?? owner.terminalId
            let terminal = owner.source == .cursor ? nil : tid.flatMap { terminalById[$0] }
            copy.windowId = terminal.flatMap { $0.windowId.isEmpty ? nil : $0.windowId }
            copy.tabIndex = terminal.flatMap { $0.tabIndex > 0 ? $0.tabIndex : nil }
            let identity = comms.identity(harnessID: a.id)
            copy.commsAgentId = identity?.id
            copy.commsPersistent = identity?.persistent
            copy.commsAttachedAt = comms.attachedAt(harnessID: a.id)
            return copy
        }
    }

    // ── Standing roles ──
    /// What the app remembers about standing roles between sessions: folder,
    /// window, since when a role is empty, and the pinned ledger file. Keyed
    /// by comms agent id.
    @Published private(set) var roleMemory = RoleMemory()
    // Roles seen with a session attached during this run: only those can be
    // said to be empty "since" a moment the app witnessed.
    private var rolesSeenAttached: Set<String> = []

    private var roleMemoryURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("agent-monitor-roles.json")
    }

    /// The comms identities the roster is built from. Empty until the node
    /// has answered.
    var roleIdentities: [RoleIdentity] {
        let comms = CommsNodeModel.shared
        guard comms.status != nil else { return [] }
        let attached = Set(comms.sessions.filter { $0.endedAt == nil }.map(\.agentId))
        return comms.agents.filter { $0.retiredAt == nil }.map {
            RoleIdentity(id: $0.id, alias: $0.alias, persistent: $0.persistent,
                         attached: $0.online && attached.contains($0.id))
        }
    }

    /// This machine's name as comms knows it, else the computer's name.
    var machineName: String {
        if let name = CommsNodeModel.shared.status?.name, !name.isEmpty { return name }
        return Host.current().localizedName ?? ""
    }

    /// Everyone the main window shows.
    var roster: Roster {
        var names: [String: String] = [:]
        for a in agents {
            if let name = displayName(for: a), !name.isEmpty { names[a.id] = name }
        }
        return Roster.build(agents: agents, names: names, identities: roleIdentities,
                            memory: roleMemory, windowNames: windowNames)
    }

    /// Repoints a role's ledger at `path`; nil goes back to the default.
    func setPinnedLedger(_ path: String?, for commsAgentId: String) {
        var memory = roleMemory
        memory.setLedger(path, for: commsAgentId)
        guard memory != roleMemory else { return }
        roleMemory = memory
        roleMemory.save(to: roleMemoryURL)
    }

    /// Retires a comms identity (`comms retire <alias>`). Only ever called
    /// from the confirmation on an empty role's card.
    func retireRole(alias: String) {
        guard !alias.isEmpty else { return }
        CommsNodeModel.shared.perform(["retire", alias], success: "Retired \(alias).")
    }

    /// Keeps the role memory in step with what the node and the sessions say.
    /// Runs when either changes; writes the file only when something differs.
    private func updateRoleMemory() {
        let identities = roleIdentities
        guard !identities.isEmpty else { return }   // the node has not answered yet
        var memory = roleMemory
        let now = Date()
        var bySession: [String: Agent] = [:]
        for a in agents where a.commsPersistent == true {
            if let id = a.commsAgentId { bySession[id] = a }
        }
        for identity in identities where identity.persistent {
            if let a = bySession[identity.id] {
                memory.sawAttached(identity.id, folder: a.cwd, windowId: a.windowId)
                rolesSeenAttached.insert(identity.id)
            } else if identity.attached {
                memory.sawAttached(identity.id, folder: nil, windowId: nil)
                rolesSeenAttached.insert(identity.id)
            } else {
                memory.sawEmpty(identity.id, at: now, wasAttached: rolesSeenAttached.contains(identity.id))
                rolesSeenAttached.remove(identity.id)
            }
        }
        memory.prune(existing: Set(identities.map(\.id)))
        guard memory != roleMemory else { return }
        roleMemory = memory
        roleMemory.save(to: roleMemoryURL)
    }

    /// Re-stamps the published agents after a listing, a binding or the comms
    /// identities changed; publishes only when something actually differs.
    private func restampAgents() {
        let stamped = stamp(agents)
        let changed = zip(stamped, agents).contains { n, o in
            n.windowId != o.windowId || n.tabIndex != o.tabIndex
                || n.commsAgentId != o.commsAgentId || n.commsPersistent != o.commsPersistent
                || n.commsAttachedAt != o.commsAttachedAt
        }
        if changed { agents = stamped }
        updateRoleMemory()
    }

    // ── Main window ──
    /// The screen the main window shows. Stats and Comms do their work only
    /// while they are the screen on show and the window can be seen.
    @Published var mainScreen: MainScreen = .agents {
        didSet { if mainScreen != oldValue { screenVisibilityChanged() } }
    }
    /// False while the main window is closed, minimised or fully covered:
    /// nothing in it needs a clock tick, a file watcher or a stats pass then.
    @Published var mainWindowVisible = true {
        didSet { if mainWindowVisible != oldValue { screenVisibilityChanged() } }
    }

    // ── Stats ──
    @Published var statsPeriod: StatsPeriod = .today {
        didSet { if statsPeriod != oldValue, statsVisible { recomputeStats() } }
    }
    @Published private(set) var statsModel = StatsScreenModel()
    var statsVisible: Bool { mainScreen == .stats && mainWindowVisible }
    private var lastStatsPass: Date = .distantPast
    private var statsPassPending = false
    private let statsHistory = StatsHistory()
    private var statsComputing = false
    private var statsStale = false

    private func screenVisibilityChanged() {
        if statsVisible {
            recomputeStats()
        } else if !statsComputing {
            statsHistory.release()   // a pass still running drops it when it lands
        }
        // Today's messages are read, and kept current on the node's events,
        // only while the Comms screen can be seen.
        CommsNodeModel.shared.watchingHistory = mainScreen == .comms && mainWindowVisible
        if mainScreen == .settings, mainWindowVisible { refreshSettingsFacts() }
    }

    // ── Settings ──
    /// Whether the app's hook is registered with Claude Code and with Codex,
    /// as their own configuration files say. Read when Settings comes up.
    @Published private(set) var hooksInstalled: (claude: Bool, codex: Bool) = (false, false)

    private func refreshSettingsFacts() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let found = (claude: HookStatus.installed(at: home.appending(path: ".claude/settings.json")),
                     codex: HookStatus.installed(at: home.appending(path: ".codex/hooks.json")))
        if found != hooksInstalled { hooksInstalled = found }
        CommsNodeModel.shared.refresh()   // the node's status line and the paired count
    }

    /// The shared clock ticked. It may be ticking each second for a running
    /// bubble; the totals only need the minute.
    func statsClockTicked() {
        guard statsVisible, Date().timeIntervalSince(lastStatsPass) >= 55 else { return }
        recomputeStats()
    }

    /// Brings the Stats screen up to date; a no-op while it is not on show.
    /// Called when the event log grows.
    /// Passes are at least `statsMinInterval` apart: a busy log asks often.
    func refreshStats() {
        guard statsVisible, !statsPassPending else { return }
        let wait = Self.statsMinInterval - Date().timeIntervalSince(lastStatsPass)
        guard wait > 0 else { recomputeStats(); return }
        statsPassPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            self.statsPassPending = false
            if self.statsVisible { self.recomputeStats() }
        }
    }

    @Published var fileURL: URL
    // Persisted toggles (default ON; survive rebuilds — keyed under the stable bundle id).
    @Published var soundEnabled: Bool = (UserDefaults.standard.object(forKey: "agentMonitor.soundEnabled") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(soundEnabled, forKey: "agentMonitor.soundEnabled") }
    }
    /// Monitor sessions from non-Claude tools (currently Cursor). Default ON; when
    /// off, external providers are ignored entirely and the list shows Claude only.
    @Published var cursorEnabled: Bool = (UserDefaults.standard.object(forKey: "agentMonitor.cursorEnabled") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(cursorEnabled, forKey: "agentMonitor.cursorEnabled")
            // Tear the providers' watchers/heartbeat down when off so a disabled
            // source stops waking the app every 30s; bring them back on when re-enabled.
            setProvidersActive(cursorEnabled)
            rebuildView()
        }
    }
    @Published var localNotifier = LocalNotifier()

    private var cancellables: Set<AnyCancellable> = []
    private var fileSource: DispatchSourceFileSystemObject?
    private var previousStatuses: [String: AgentStatus] = [:]
    private var hasLoadedInitial = false
    private let transcriptReader = TranscriptReader()
    // Pluggable sources for non-Claude tools. Claude Code stays the built-in
    // hook-driven path above; everything here is merged into the published list.
    private var providers: [SessionProvider] = []
    // ── Incremental ingest state for agents.jsonl ──
    // byId is the live fold of the event log, advanced one delta at a time so a
    // reload costs O(new lines) instead of O(whole file). offset/inode mirror
    // TranscriptReader's append-only tracking (reset on truncation / new inode).
    private var byId: [String: Agent] = [:]
    // Today's status changes per session, folded from the same pass over the
    // log (no second read). Changes from before `timelineCutoff` (the start of
    // the day of the latest ingest) are not kept.
    private var timelines: [String: [StateChange]] = [:]
    private var timelineCutoff: Date = .distantPast
    private var agentsOffset: UInt64 = 0
    private var agentsInode: UInt64 = 0
    // False until the first, off-main read of the log has been folded in.
    private var initialLogLoaded = false

    // ── Event-driven staleness (replaces the old 1Hz poll) ──
    // One kqueue watcher per live agent's transcript: a write IS the resumption
    // signal (.away/.needsAttention → .running) and resets the away deadline.
    private var transcriptWatchers: [String: DispatchSourceFileSystemObject] = [:]
    // A single one-shot timer armed to the nearest pending deadline across all
    // agents (away/inactive/clear). Zero wakeups while nothing is pending.
    private var deadlineTimer: DispatchSourceTimer?
    // Local-node snapshots back up its observational events: the node's event
    // stream drives every refresh, this timer only catches what a dropped
    // stream would have missed. Neither it nor a bubble is part of the agent
    // delivery path.
    private var commsPollTimer: Timer?
    static let commsPresenceInterval: TimeInterval = 300

    // ── Session names set inside the session (`/name`) ──
    // Claude Code keeps its own registry at ~/.claude/sessions/<pid>.json, which
    // carries the name the user gave the session. Keyed by session id, so it
    // lines up with `Agent.id` directly. No hook fires on `/name`, but it
    // rewrites the session's file, so the registry is watched; it is also read
    // again after new hook events, when the app becomes active and on the
    // slow safety tick.
    @Published private(set) var sessionNames: [String: String] = [:]
    // The session ids that same read found in the registry: a Claude session
    // missing from it has no process left (see SessionLiveness). Holds the
    // reads of the last few seconds together (`RegistryReads`), so a file
    // caught mid-rewrite never looks like an exit; nil until the registry has
    // been read.
    private var claudeRegistry: Set<String>?
    private var registryReads = RegistryReads()
    private var registryConfirmPending = false
    private let sessionRegistry = SessionRegistryWatcher()

    // Claude Code doesn't fire any hook on Ctrl+C/ESC. We detect interrupts
    // via transcript mtime + tool-pending state, with grace periods tuned to
    // avoid false positives during thinking and tool waits.
    static let awayThresholdSec: TimeInterval = 60      // .running silent for 60s → .away
    static let inactiveThresholdSec: TimeInterval = 300 // .idle inactive for 5min → .inactive
    static let promptRecheckSec: TimeInterval = 1.5       // while a session waits on a prompt, look for the allowed command
    static let subagentClearAfterStoppedSec: TimeInterval = 300 // subagents: auto-clear 5min after SubagentStop (skip .idle)
    static let statsMinInterval: TimeInterval = 5       // least time between two stats passes

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.fileURL = home.appending(path: ".claude/agents.jsonl")
        ensureFileExists()
        // Forward the nested notifier's published changes so toolbar toggles
        // re-render (nested ObservableObjects don't propagate automatically).
        localNotifier.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        CommsNodeModel.shared.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        CommsNodeModel.shared.$sessions
            .map { sessions in Set(sessions.filter { $0.harness == "codex" && $0.endedAt == nil }.map(\.harnessSessionId)) }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.rebuildView() }
            .store(in: &cancellables)
        // The comms identities arrive from the node's own event stream; carry
        // them onto the agents when they change.
        CommsNodeModel.shared.$agents.combineLatest(CommsNodeModel.shared.$sessions)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.restampAgents() }
            .store(in: &cancellables)
        // Coming back to the app is when stale window membership would show.
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.refreshGhosttyWindows()
                self?.refreshCommsPresence()
                self?.sessionRegistry.poke()
            }
            .store(in: &cancellables)
        loadGhosttyMap()
        loadCustomNames()
        windowNames = WindowNames.load(from: windowNamesURL)
        roleMemory = RoleMemory.load(from: roleMemoryURL)
        registerProviders()
        loadInitialLog()
        startSlowPolling()
    }

    /// The first read of the event log, off the main thread: the file is
    /// megabytes of history, of which only the sessions still alive matter.
    /// Until it lands the store has no agents and rebuilds nothing; then the
    /// usual path takes over (ingest of appended lines, rebuild, watcher).
    private func loadInitialLog() {
        let url = fileURL
        Task.detached(priority: .userInitiated) { [weak self] in
            let loaded = EventLog.loadLiveTail(from: url)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.agentsInode = loaded.inode
                self.agentsOffset = loaded.offset
                self.timelineCutoff = Calendar.current.startOfDay(for: Date())
                for rec in loaded.events { self.apply(rec, into: &self.byId) }
                self.initialLogLoaded = true
                self.ingestAgentsFile()   // whatever was appended meanwhile
                self.rebuildView()
                self.startWatching()
            }
        }
    }

    /// The safety tick, every five minutes: local-node presence and the
    /// local Claude/Codex session registries each have their own events (the
    /// node's stream, the registry watcher and the hook events), so this only
    /// repairs what a missed event left stale.
    /// Remote discovery is refreshed only while the Comms screen is on show.
    private func startSlowPolling() {
        sessionRegistry.onChange = { [weak self] in self?.refreshSessionNames() }
        refreshCommsPresence()
        refreshSessionNames()
        let timer = Timer.scheduledTimer(withTimeInterval: Self.commsPresenceInterval,
                                         repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshCommsPresence()
                self?.refreshSessionNames()
            }
        }
        timer.tolerance = 30
        commsPollTimer = timer
    }

    /// Reads Claude Code's session registry for names the user set with `/name`,
    /// then merges explicit Codex thread names from its read-only local database.
    /// A `nameSource` of "derived" marks Claude's own auto-tag ("storefront-f1") —
    /// skipped, since the bubble's "project #N" default already says that better.
    /// The files are rewritten in place while the session runs, so a rename
    /// reaches the registry watcher.
    private func refreshSessionNames() {
        let dir = fileURL.deletingLastPathComponent().appending(path: "sessions")
        let listing = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil)
        let files = listing ?? []
        sessionRegistry.watch(directory: dir, files: files.filter { $0.pathExtension == "json" })
        // Entries are keyed by pid and outlive the process, so a resumed session
        // leaves two files for one session id — the later start wins. Everything
        // else stale is harmless: only ids we already track are ever looked up.
        var names: [String: String] = [:]
        var startedAt: [String: Double] = [:]
        for f in files where f.pathExtension == "json" {
            guard let data = try? Data(contentsOf: f),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sid = o["sessionId"] as? String else { continue }
            let started = (o["startedAt"] as? Double) ?? 0
            if let prev = startedAt[sid], prev > started { continue }
            startedAt[sid] = started
            let name = (o["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if name.isEmpty || (o["nameSource"] as? String) == "derived" {
                names.removeValue(forKey: sid)   // a rename cleared on resume
            } else {
                names[sid] = name
            }
        }
        names.merge(CodexReader.sessionNames()) { _, codexName in codexName }
        let read = Set(startedAt.keys)
        // Reads now follow the registry's own changes, so two can land close
        // together, both while a file is being rewritten. A session leaves
        // the registry only once a read at least a grace period old lacks it
        // too; a read that held someone back is confirmed after that period.
        let registry = listing == nil ? nil : registryReads.record(read, at: Date())
        if let registry, registry != read, !registryConfirmPending {
            registryConfirmPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + RegistryReads.grace + 1) { [weak self] in
                self?.registryConfirmPending = false
                self?.refreshSessionNames()
            }
        }
        let registryChanged = registry != claudeRegistry
        claudeRegistry = registry
        guard names != sessionNames || registryChanged else { return }
        if names != sessionNames { sessionNames = names }
        rebuildView()   // re-render the bubbles and push the name to the Ghostty tab
    }

    private func refreshCommsPresence() {
        CommsNodeModel.shared.refresh()
    }

    /// Builds the external-source registry. To add a tool, append its provider here.
    /// Providers are registered regardless of the toggle, but only *started* when
    /// their source is enabled (see `setProvidersActive`).
    private func registerProviders() {
        let cursor = CursorProvider()
        guard cursor.isAvailable else { return }
        providers.append(cursor)
        if cursorEnabled { cursor.start(onChange: { [weak self] in self?.rebuildView() }) }
    }

    /// Starts or stops every external provider's watchers. `stop()`-then-`start()`
    /// on activation keeps it idempotent (no duplicate watchers if called twice).
    private func setProvidersActive(_ active: Bool) {
        for p in providers {
            p.stop()
            if active { p.start(onChange: { [weak self] in self?.rebuildView() }) }
        }
    }

    /// Current agents contributed by external providers, honoring the per-tool
    /// toggle. Empty when the source is disabled.
    private func externalAgents(now: Date) -> [Agent] {
        guard cursorEnabled else { return [] }
        return providers.flatMap { $0.currentAgents(now: now) }
    }

    /// The registered provider owning `source` — routes focus/dismiss
    /// without the store knowing any concrete type.
    private func provider(for source: AgentSource) -> SessionProvider? {
        providers.first { $0.source == source }
    }

    private var ghosttyMapURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("agent-monitor-ghostty-map.json")
    }

    private var customNamesURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("agent-monitor-names.json")
    }

    private func loadCustomNames() {
        guard let data = try? Data(contentsOf: customNamesURL),
              let m = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        customNames = m
    }

    private func persistCustomNames() {
        if let data = try? JSONEncoder().encode(customNames) {
            try? data.write(to: customNamesURL)
        }
    }

    private var ttyMapURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("agent-monitor-tty-map.json")
    }

    private func loadGhosttyMap() {
        if let data = try? Data(contentsOf: ghosttyMapURL),
           let m = try? JSONDecoder().decode([String: String].self, from: data) {
            sessionTerminal = m
        }
        if let data = try? Data(contentsOf: ttyMapURL),
           let m = try? JSONDecoder().decode([String: String].self, from: data) {
            ttySurface = m
        }
    }

    private func persistGhosttyMap() {
        if let data = try? JSONEncoder().encode(sessionTerminal) {
            try? data.write(to: ghosttyMapURL)
        }
        if let data = try? JSONEncoder().encode(ttySurface) {
            try? data.write(to: ttyMapURL)
        }
    }

    /// Binds live sessions to their Ghostty tab and pushes titles (custom name
    /// or "project #N"). Identity comes from the session's tty, reported by the
    /// hook: the tty names the exact tab the claude process runs in, so there is
    /// no focus- or ordering-based guessing anywhere in this path. tty → surface
    /// id is resolved once per tab by writing the title through the tty (OSC)
    /// and reading back which surface's name changed; the binding is cached and
    /// survives session churn in the same tab. Cheap-exits unless there's real
    /// work; throttled so an unresolvable session can't spin.
    private func reconcileGhostty() {
        guard Ghostty.isInstalled else { return }
        // Claude and Codex sessions map to Ghostty tabs; Cursor lives in-app.
        // .inactive sessions still own their tab and keep its title — the claude
        // process is merely idle, not gone. A session releases its tab only when
        // it truly ends (SessionEnd → .cleared removes it from `agents`, so it
        // drops out of this filter and the prune below resets the title).
        let live = agents.filter { $0.parentSessionId == nil && $0.source != .cursor }
        let liveIds = Set(live.map(\.id))
        var desiredTitle: [String: String] = [:]
        // Comms alias > `/name` > user-assigned name (verbatim) > "project #N".
        for a in live { desiredTitle[a.id] = displayName(for: a) ?? a.bubbleTitle }

        // sid → tty for live sessions. A tty belongs to exactly one tab, so if
        // two live sessions ever report the same tty (claude restarted in a tab
        // while the old session hasn't expired yet), the most recent one owns it.
        var ttyOf: [String: String] = [:]
        var ttyOwner: [String: Agent] = [:]
        for a in live {
            guard let tty = a.tty, !tty.isEmpty else { continue }
            if let other = ttyOwner[tty], other.lastUpdate > a.lastUpdate { continue }
            if let other = ttyOwner[tty] { ttyOf.removeValue(forKey: other.id) }
            ttyOwner[tty] = a
            ttyOf[a.id] = tty
        }

        // Prune dead sessions from the map; their tabs keep a stale agent title
        // until the reset below.
        for (sid, tid) in sessionTerminal where !liveIds.contains(sid) {
            sessionTerminal.removeValue(forKey: sid)
            appliedTitles.removeValue(forKey: tid)
            pendingTitleResets.insert(tid)
        }

        // A surface is one tab and a tab has one tty, so two ttys bound to the
        // same surface means at least one binding is stale (a tty name reused
        // after its tab closed, or a wrong handshake). Neither can be trusted:
        // drop both and let the handshake below bind them again.
        var surfaceTtys: [String: [String]] = [:]
        for (tty, tid) in ttySurface { surfaceTtys[tid, default: []].append(tty) }
        for (tid, ttys) in surfaceTtys where ttys.count > 1 {
            for tty in ttys {
                ttySurface.removeValue(forKey: tty)
                appliedTtyTitles.removeValue(forKey: tty)
                bindFailures.removeValue(forKey: tty)
            }
            for (sid, bound) in sessionTerminal where bound == tid {
                sessionTerminal.removeValue(forKey: sid)
            }
            appliedTitles.removeValue(forKey: tid)
            DebugLog.write("ghostty: dropped conflicting tty bindings \(ttys.sorted()) for surface \(tid)")
        }

        let needBinding = live.contains { a in
            guard let tty = ttyOf[a.id] else { return false }
            return ttySurface[tty] == nil || sessionTerminal[a.id] != ttySurface[tty]
        }
        let titleWork = live.contains { a in
            guard let tty = ttyOf[a.id] else { return false }
            // Codex animates and rewrites its own terminal title throughout a
            // turn. Never trust our write cache for Codex: each transcript/hook
            // reconciliation reasserts Agent Monitor's stable session title.
            // An inactive one has been reasserted on every pass since its
            // turn ended; without this, one old Codex session would make every
            // rebuild (the Cursor heartbeat included) a listing pass.
            return (a.source == .codex && a.status != .inactive) || appliedTtyTitles[tty] != desiredTitle[a.id]
        }
        guard needBinding || titleWork || !pendingTitleResets.isEmpty else { return }

        let now = Date()
        guard now.timeIntervalSince(lastGhosttyReconcile) >= 1.5 else { return }
        lastGhosttyReconcile = now

        guard let listing = Ghostty.list() else { return }
        adoptListing(listing)
        let terminals = listing.terminals
        guard !terminals.isEmpty else { return }
        let existingIds = Set(terminals.map(\.id))

        // Drop bindings whose surface vanished (tab closed). A closed tab also
        // frees its tty for reuse by a future tab, so the cached pair is dead.
        for (tty, tid) in ttySurface where !existingIds.contains(tid) {
            ttySurface.removeValue(forKey: tty)
            appliedTtyTitles.removeValue(forKey: tty)
        }
        for (sid, tid) in sessionTerminal where !existingIds.contains(tid) {
            sessionTerminal.removeValue(forKey: sid)
            appliedTitles.removeValue(forKey: tid)
        }

        // Titles + bindings, all through the tty. Bound tabs get the title
        // written directly (OSC wins over any pinned title). Unbound tabs get a
        // uniquely-marked title first; finishGhosttyBinding reads back which
        // surface shows the marker, locks the binding, and writes the clean
        // title. Sessions without a tty yet (pre-upgrade events) stay untouched
        // until their next hook event supplies one — unmapped is better than a
        // guessed, possibly wrong, mapping.
        for a in live {
            guard let tty = ttyOf[a.id], let title = desiredTitle[a.id] else { continue }
            if let surface = ttySurface[tty] {
                if sessionTerminal[a.id] != surface {
                    for (sid, tid) in sessionTerminal where tid == surface && sid != a.id {
                        sessionTerminal.removeValue(forKey: sid)
                    }
                    if let old = sessionTerminal[a.id] { pendingTitleResets.insert(old) }
                    sessionTerminal[a.id] = surface
                }
                if ((a.source == .codex && a.status != .inactive) || appliedTtyTitles[tty] != title),
                   Ghostty.writeTitle(title, toTty: tty) {
                    appliedTtyTitles[tty] = title
                    appliedTitles[surface] = title
                }
            } else if bindFailures[tty, default: 0] >= 3 {
                // Binding keeps failing (e.g. the session lives in a split pane
                // whose surface isn't a tab's focused terminal). Titles still
                // work over the tty — only ⌥N jump precision is lost.
                if ((a.source == .codex && a.status != .inactive) || appliedTtyTitles[tty] != title),
                   Ghostty.writeTitle(title, toTty: tty) {
                    appliedTtyTitles[tty] = title
                }
            } else if a.status != .inactive {
                // Only sessions with recent signs of life start a handshake: an
                // inactive session whose binding is gone (tab closed) must not
                // chase its tty — the name may have been recycled by a new tab.
                let marker = "\(title) [\(a.id.prefix(4))]"
                if Ghostty.writeTitle(marker, toTty: tty) {
                    pendingMarkers[tty] = (sid: a.id, marker: marker)
                    appliedTtyTitles.removeValue(forKey: tty)
                }
            }
        }

        // Released tabs (dead or remapped session) get their plain directory name
        // back, unless a live session claimed them above. Also sweep unmapped
        // tabs still showing the exact "<dir> #N" title we generate — leftovers
        // from sessions that died under a previous app run — while any other
        // title, e.g. one the user or shell set, can't match and is left alone.
        var toSet: [String: String] = [:]
        pendingTitleResets.subtract(Set(sessionTerminal.values))
        let ownedTids = Set(sessionTerminal.values)
        for t in terminals where !ownedTids.contains(t.id) {
            let base = (t.cwd as NSString).lastPathComponent
            let stalePattern = "^\(NSRegularExpression.escapedPattern(for: base)) #\\d+$"
            let isStale = pendingTitleResets.contains(t.id)
                || t.name.range(of: stalePattern, options: .regularExpression) != nil
            guard isStale, appliedTitles[t.id] != base else { continue }
            toSet[t.id] = base
            appliedTitles[t.id] = base
        }
        pendingTitleResets.removeAll()
        if !toSet.isEmpty { Ghostty.setTitles(toSet) }

        if !pendingMarkers.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.finishGhosttyBinding()
            }
        }
        persistGhosttyMap()
    }

    /// Second half of the tty → surface handshake: the marked titles written by
    /// reconcileGhostty have reached Ghostty by now, so the surface whose name
    /// shows a marker IS the tab attached to that tty. Lock the binding, then
    /// replace the marker with the clean title.
    private func finishGhosttyBinding() {
        guard !pendingMarkers.isEmpty else { return }
        let markers = pendingMarkers
        pendingMarkers.removeAll()
        guard let listing = Ghostty.list() else { return }
        adoptListing(listing)
        let terminals = listing.terminals
        guard !terminals.isEmpty else { return }
        for (tty, pending) in markers {
            let matches = terminals.filter { $0.name == pending.marker }
            guard matches.count == 1, let t = matches.first else {
                bindFailures[tty, default: 0] += 1
                // Don't leave the marker on the tab while unbound.
                let agent = agents.first(where: { $0.id == pending.sid })
                let title = agent.flatMap { displayName(for: $0) } ?? agent?.bubbleTitle
                if let title, Ghostty.writeTitle(title, toTty: tty) {
                    appliedTtyTitles[tty] = title
                }
                continue
            }
            bindFailures.removeValue(forKey: tty)
            ttySurface[tty] = t.id
            DebugLog.write("ghostty: bound \(tty) to surface \(t.id) for session \(pending.sid.prefix(8)) via marker")
            for (sid, tid) in sessionTerminal where tid == t.id && sid != pending.sid {
                sessionTerminal.removeValue(forKey: sid)
            }
            sessionTerminal[pending.sid] = t.id
            let agent = agents.first(where: { $0.id == pending.sid })
            let title = agent.flatMap { displayName(for: $0) } ?? agent?.bubbleTitle
            if let title, Ghostty.writeTitle(title, toTty: tty) {
                appliedTtyTitles[tty] = title
                appliedTitles[t.id] = title
            }
        }
        persistGhosttyMap()
        restampAgents()
    }

    private func ensureFileExists() {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        }
    }

    /// Public entry point for a refresh. Folds in any new bytes, then rebuilds the presentation.
    func reload() {
        ingestAgentsFile()
        rebuildView()
    }

    /// Incrementally folds the bytes appended to agents.jsonl past `agentsOffset`
    /// into the persistent `byId`. Mirrors TranscriptReader.ingestNewBytes:
    /// detects a new inode or a shrink (truncation/rotation) and rebuilds from
    /// the top, otherwise reads only the delta. A trailing partial line (a write
    /// caught mid-flush) is left unconsumed and re-read whole next time.
    private func ingestAgentsFile() {
        guard initialLogLoaded else { return }
        let attrs = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)) ?? [:]
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let size  = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        if agentsOffset > 0 && (inode != agentsInode || size < agentsOffset) {
            agentsOffset = 0
            byId = [:]
            timelines = [:]
        }
        agentsInode = inode
        timelineCutoff = Calendar.current.startOfDay(for: Date())

        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return }
        defer { try? handle.close() }
        let newData: Data
        do {
            try handle.seek(toOffset: agentsOffset)
            newData = try handle.readToEnd() ?? Data()
        } catch {
            return
        }
        guard !newData.isEmpty, let lastNL = newData.lastIndex(of: 0x0A) else { return }
        let completeCount = newData.distance(from: newData.startIndex, to: lastNL) + 1
        agentsOffset += UInt64(completeCount)

        let decoder = JSONDecoder()
        for lineData in newData.prefix(completeCount).split(separator: 0x0A, omittingEmptySubsequences: true) {
            guard let rec = try? decoder.decode(AgentEvent.self, from: lineData) else { continue }
            apply(rec, into: &byId)
        }
        // A hook event is the moment a session's name may have changed.
        sessionRegistry.poke()
    }

    /// Rebuilds the published presentation from `byId`: detects time/transcript
    /// driven transitions (emitting synthetic events folded straight back through
    /// apply()), enriches, fires sound/notifications, then re-arms the transcript watchers
    /// and the next deadline. No file scan of the whole log — only the delta.
    private func rebuildView() {
        guard initialLogLoaded else { return }
        // Detect staleness transitions and persist them as events. We append then
        // immediately re-ingest so apply() remains the single state mutator (no
        // dual-path divergence) with no kqueue round-trip latency. The watcher's
        // later fire on our own append is a cheap no-op (offset already past it).
        let syntheticEvents = detectStaleness(Array(byId.values))
        if !syntheticEvents.isEmpty {
            for ev in syntheticEvents { appendEvent(ev) }
            ingestAgentsFile()
        }

        // Merge Claude (byId) with external providers (Cursor, …) into one pool
        // before ordering, so all sources sort/group/render uniformly.
        let pool = Array(byId.values) + externalAgents(now: Date())
        let sorted = pool.sorted { a, b in
            if statusRank(a.status) != statusRank(b.status) {
                return statusRank(a.status) < statusRank(b.status)
            }
            return a.lastUpdate > b.lastUpdate
        }
        let grouped = groupSubagentsUnderParents(sorted)
        let newAgents = stamp(enrichWithTranscripts(assignSiblingIndices(grouped)))

        // "Hide until it runs again" ends when the agent starts a new run
        // (from idle or inactive) or comes to need the owner, and is forgotten
        // with the session.
        if !hiddenUntilRun.isEmpty {
            var hidden = hiddenUntilRun.intersection(newAgents.map(\.id))
            for agent in newAgents where hidden.contains(agent.id) {
                guard let prev = previousStatuses[agent.id], prev != agent.status else { continue }
                switch agent.status {
                case .needsAttention, .apiError:
                    hidden.remove(agent.id)
                case .running where prev == .idle || prev == .inactive || prev == .apiError:
                    hidden.remove(agent.id)
                default:
                    break
                }
            }
            if hidden != hiddenUntilRun { hiddenUntilRun = hidden }
        }

        if hasLoadedInitial {
            for agent in newAgents {
                let prev = previousStatuses[agent.id]
                if prev != agent.status {
                    if soundEnabled {
                        playTransitionSound(from: prev, to: agent.status)
                    }
                    handlePushOnTransition(agent: agent, from: prev, to: agent.status)
                }
            }
        }

        previousStatuses = Dictionary(uniqueKeysWithValues: newAgents.map { ($0.id, $0.status) })
        hasLoadedInitial = true
        // A rebuild that changed nothing (a heartbeat, the watcher firing on
        // the store's own append) publishes nothing and redraws nothing.
        if newAgents != agents { agents = newAgents }

        refreshStats()
        reconcileTranscriptWatchers(newAgents)
        rescheduleDeadline(newAgents)
        reconcileGhostty()
        // No listing yet (the pass had no work, or the script failed): windows
        // are still unknown, so ask once more. Throttled like the pass itself.
        if ghosttyListing == nil { refreshGhosttyWindows() }
        restampAgents()   // the pass may have bound a tab or re-listed windows
    }

    /// The stats pass: adds up the period on show and the one before it,
    /// off the main thread. Runs only while the Stats screen is visible. The
    /// log is decoded once and then only extended (`StatsHistory`); a request
    /// that arrives while a pass is running is folded into one more pass.
    private func recomputeStats() {
        lastStatsPass = Date()
        guard !statsComputing else { statsStale = true; return }
        statsComputing = true
        let url = fileURL
        let history = statsHistory
        let period = statsPeriod
        let folders = roleFolders
        Task.detached(priority: .utility) { [weak self] in
            let now = Date()
            let model = history.withEvents(from: url) { events in
                StatsScreenModel.build(StatsCompute.compute(events: events, period: period, now: now),
                                       period: period, roleFolders: folders, now: now)
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.statsComputing = false
                let again = self.statsStale || period != self.statsPeriod
                self.statsStale = false
                guard self.statsVisible else {
                    history.release()   // the screen was left meanwhile
                    return
                }
                if period == self.statsPeriod, model != self.statsModel { self.statsModel = model }
                if again { self.recomputeStats() }
            }
        }
    }

    /// Session folder → the standing role that lives in it. A folder shared
    /// by several roles names none of them.
    private var roleFolders: [String: String] {
        var names: [String: String] = [:]
        var shared: Set<String> = []
        for entry in roster.entries where entry.kind == .role {
            guard let folder = entry.folder else { continue }
            if let other = names[folder], other != entry.name { shared.insert(folder) }
            names[folder] = entry.name
        }
        for folder in shared { names.removeValue(forKey: folder) }
        return names
    }

    /// Detects state transitions that have no hook-fired event and returns the
    /// synthetic events that represent them. Pure: it does NOT mutate state —
    /// rebuildView() appends these and folds them back through apply(), keeping
    /// apply() the single mutator. The same thresholds back the deadline timer
    /// in nextDeadline(for:), so a transition fires the instant its deadline does.
    ///   - .running → .away      when transcript silent > 60s (tool not pending)
    ///   - .away/.needsAttention → .running on fresh transcript writes (resume)
    ///   - .idle/.away → .inactive after 5min idle
    ///   - idle/inactive Codex → .running on an explicit new task_started record
    ///   - subagent .inactive → cleared 5min after stop
    /// Never auto-transitions to .stopped — that requires a real Stop event.
    private func detectStaleness(_ agents: [Agent]) -> [AgentEvent] {
        let now = Date()
        let nowTs = Self.iso8601.string(from: now)
        var newEvents: [AgentEvent] = []

        func makeEvent(_ kind: AgentEventKind, sessionId: String) -> AgentEvent {
            AgentEvent(event: kind, sessionId: sessionId,
                       cwd: nil, ts: nowTs, message: nil, transcriptPath: nil)
        }

        // A parent stays at least idle while any of its subagents is still
        // working: it must not go .inactive (and vanish) under them.
        let parentsWithLiveSubagents = Set(agents.compactMap { a -> String? in
            guard let pid = a.parentSessionId, a.status.isWorking else { return nil }
            return pid
        })

        // Read at most once per pass, and only when a session waits on a prompt.
        var processListing: String?? = nil
        func bashToolStarted(_ a: Agent, command: String?, since: Date) -> Bool {
            guard a.source == .claudeCode, let tty = a.tty, !tty.isEmpty,
                  let needle = BashToolProcess.needle(command) else { return false }
            if processListing == nil { processListing = .some(BashToolProcess.listing()) }
            guard let listing = processListing ?? nil else { return false }
            return BashToolProcess.running(listing: listing, tty: tty, needle: needle,
                                           maxAge: now.timeIntervalSince(since) + 2)
        }

        let liveness = livenessFacts()
        for a in agents {
            if a.source == .codex, let path = a.transcriptPath, !path.isEmpty,
               let event = transcriptReader.read(path: path).codexTurn?.wakeEvent(for: a) {
                newEvents.append(event)
                continue
            }
            // The process is gone without a SessionEnd: end the session the
            // way SessionEnd would, so it leaves the list and frees its tab.
            if SessionLiveness.isGone(a, now: now, facts: liveness) {
                DebugLog.write("liveness: \(a.source.rawValue) session \(a.id) is gone, last event \(a.lastUpdate)")
                newEvents.append(makeEvent(.cleared, sessionId: a.id))
                continue
            }
            // Subagents go to .inactive immediately on stop (apply()), then
            // auto-clear 5min later. lastUpdate is the SubagentStop timestamp, so
            // the 5min countdown starts from when it actually finished.
            if a.status == .inactive, a.agentType != nil {
                let lastUpdateDate = Self.iso8601.date(from: a.lastUpdate) ?? .distantPast
                if now.timeIntervalSince(lastUpdateDate) > Self.subagentClearAfterStoppedSec {
                    newEvents.append(makeEvent(.cleared, sessionId: a.id))
                }
                continue
            }

            // .idle / .apiError → .inactive after 5min of NO activity (events OR
            // transcript writes). Doesn't require a transcript file — covers fresh
            // sessions and errored ones that were abandoned without a retry.
            if a.status == .idle || a.status == .apiError {
                var lastActivity = Self.iso8601.date(from: a.lastUpdate) ?? .distantPast
                if let path = a.transcriptPath, !path.isEmpty,
                   let mtime = transcriptReader.read(path: path).lastModified {
                    lastActivity = max(lastActivity, mtime)
                }
                if now.timeIntervalSince(lastActivity) > Self.inactiveThresholdSec,
                   !parentsWithLiveSubagents.contains(a.id) {
                    newEvents.append(makeEvent(.inactiveStart, sessionId: a.id))
                }
                continue
            }

            guard let path = a.transcriptPath, !path.isEmpty else { continue }
            let info = transcriptReader.read(path: path)
            guard let mtime = info.lastModified else { continue }

            switch a.status {
            case .running:
                // While a tool is in flight the transcript stays silent between
                // tool_use and tool_result — that's not idleness. Skip the .away
                // flip until the tool resolves (its tool_result write will fire
                // the transcript watcher and re-arm the deadline).
                if info.isToolPending { break }
                let lastActivity = max(mtime, a.runStartedAt ?? mtime)
                if now.timeIntervalSince(lastActivity) > Self.awayThresholdSec {
                    newEvents.append(makeEvent(.awayStart, sessionId: a.id))
                }

            case .away:
                // .away → .running when transcript gets fresh writes after the
                // away_start (a resumed tool_result write IS such a write).
                guard let lastUpdateDate = Self.iso8601.date(from: a.lastUpdate) else { continue }
                if mtime > lastUpdateDate.addingTimeInterval(1.0) {
                    newEvents.append(makeEvent(.awayEnd, sessionId: a.id))
                } else if now.timeIntervalSince(lastUpdateDate) > Self.inactiveThresholdSec,
                          !parentsWithLiveSubagents.contains(a.id) {
                    // .away → .inactive after 5min — abandoned sessions
                    // (interrupted, no Stop hook, no further transcript writes).
                    newEvents.append(makeEvent(.inactiveStart, sessionId: a.id))
                }

            case .needsAttention:
                // .needsAttention → .running when Claude resumes silently after
                // permission grant (no hook fires; detected via transcript mtime).
                guard let lastUpdateDate = Self.iso8601.date(from: a.lastUpdate) else { continue }
                if mtime > lastUpdateDate.addingTimeInterval(1.0) {
                    newEvents.append(makeEvent(.needsAttentionEnd, sessionId: a.id))
                } else if bashToolStarted(a, command: info.pendingCommand, since: lastUpdateDate) {
                    // Allowed at the terminal and still running: a long
                    // command writes nothing until it ends.
                    newEvents.append(makeEvent(.needsAttentionEnd, sessionId: a.id))
                }

            default:
                break
            }
        }

        return newEvents
    }

    /// What is known, with no extra polling, about which sessions still have a
    /// process: Claude Code's registry from the slow tick, and the Codex
    /// sessions the comms node lists as attached.
    private func livenessFacts() -> SessionLiveness.Facts {
        SessionLiveness.Facts(
            claudeRegistry: claudeRegistry,
            codexAttached: Set(CommsNodeModel.shared.sessions
                .filter { $0.harness == "codex" && $0.endedAt == nil }.map(\.harnessSessionId)),
            commsOnline: {
                let node = CommsNodeModel.shared
                let online = Set(node.agents.filter(\.online).map(\.id))
                return Set(node.sessions
                    .filter { $0.endedAt == nil && online.contains($0.agentId) }
                    .map(\.harnessSessionId))
            }())
    }

    /// The next moment `a` could cross a staleness threshold, or nil if it has no
    /// pending time-based transition (terminal states, needsAttention awaiting a
    /// transcript write, or running with a tool in flight). The minimum of these
    /// across all agents is what the one-shot deadline timer is armed to.
    private func nextDeadline(for a: Agent) -> Date? {
        func date(_ s: String) -> Date? { Self.iso8601.date(from: s) }

        if a.status == .inactive, a.agentType != nil {
            return date(a.lastUpdate)?.addingTimeInterval(Self.subagentClearAfterStoppedSec)
        }
        switch a.status {
        case .idle, .apiError:
            var last = date(a.lastUpdate) ?? .distantPast
            if let path = a.transcriptPath, !path.isEmpty,
               let mtime = transcriptReader.read(path: path).lastModified {
                last = max(last, mtime)
            }
            return last.addingTimeInterval(Self.inactiveThresholdSec)
        case .running:
            guard let path = a.transcriptPath, !path.isEmpty else { return nil }
            let info = transcriptReader.read(path: path)
            guard let mtime = info.lastModified, !info.isToolPending else { return nil }
            let lastActivity = max(mtime, a.runStartedAt ?? mtime)
            return lastActivity.addingTimeInterval(Self.awayThresholdSec)
        case .away:
            // Earliest of the resume-window edge and the 5min inactive cutoff;
            // resume itself is transcript-driven, so we only schedule the cutoff.
            return date(a.lastUpdate)?.addingTimeInterval(Self.inactiveThresholdSec)
        case .needsAttention:
            // Nothing announces that a prompt was answered at the terminal:
            // look again shortly for the command it allowed.
            guard a.source == .claudeCode, a.tty?.isEmpty == false else { return nil }
            return Date().addingTimeInterval(Self.promptRecheckSec)
        default:
            return nil // .stopped, etc. — no time-based deadline
        }
    }

    /// Arms a single one-shot timer at the nearest pending deadline across all
    /// agents, replacing the old fixed 1Hz poll. Re-armed after every rebuild.
    private func rescheduleDeadline(_ agents: [Agent]) {
        deadlineTimer?.cancel()
        deadlineTimer = nil

        let now = Date()
        // A session about to count as gone wakes the same timer. Only moments
        // still ahead: one already past was judged by this very rebuild.
        let liveness = livenessFacts()
        let goneDeadlines = agents.compactMap { SessionLiveness.goneAt($0, facts: liveness) }.filter { $0 > now }
        guard let soonest = (agents.compactMap({ nextDeadline(for: $0) }) + goneDeadlines).min() else { return }
        let delay = max(0, soonest.timeIntervalSince(now))

        let timer = DispatchSource.makeTimerSource(queue: .main)
        // +0.5s so the threshold is comfortably crossed when detectStaleness re-checks.
        timer.schedule(deadline: .now() + delay + 0.5, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            self?.rebuildView()
        }
        deadlineTimer = timer
        timer.resume()
    }

    /// Opens a kqueue watcher on each live agent's transcript and tears down the
    /// rest. A write to a watched transcript drives resume detection and re-arms
    /// the away deadline — that's what lets us delete the steady poll entirely.
    private func reconcileTranscriptWatchers(_ agents: [Agent]) {
        var desired = Set<String>()
        let attachedCodex = Set(CommsNodeModel.shared.sessions
            .filter { $0.harness == "codex" && $0.endedAt == nil }.map(\.harnessSessionId))
        for a in agents {
            guard shouldWatchTranscript(a, hasCommsAttachment: attachedCodex.contains(a.id)),
                  let path = a.transcriptPath, !path.isEmpty else { continue }
            desired.insert(path)
        }

        for (path, src) in transcriptWatchers where !desired.contains(path) {
            src.cancel()
            transcriptWatchers.removeValue(forKey: path)
        }
        for path in desired where transcriptWatchers[path] == nil {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .extend, .delete, .rename],
                queue: .main
            )
            src.setEventHandler { [weak self, weak src] in
                guard let self = self, let src = src else { return }
                if src.data.contains(.delete) || src.data.contains(.rename) {
                    src.cancel()
                    self.transcriptWatchers.removeValue(forKey: path)
                }
                self.rebuildView()
            }
            src.setCancelHandler { close(fd) }
            transcriptWatchers[path] = src
            src.resume()
        }
    }

    func dismiss(_ sessionId: String) {
        // Non-Claude rows regenerate each poll, so a cleared event can't stick —
        // route to the provider, which hides it until the session is touched again.
        if let a = agents.first(where: { $0.id == sessionId }), a.source == .cursor {
            provider(for: a.source)?.dismiss(agent: a)
            return
        }
        let ts = ISO8601.formatter.string(from: Date())
        appendEvent(AgentEvent(
            event: .cleared, sessionId: sessionId,
            cwd: nil, ts: ts, message: nil, transcriptPath: nil
        ))
    }

    private func appendEvent(_ event: AgentEvent) {
        guard let data = try? JSONEncoder().encode(event),
              let line = String(data: data, encoding: .utf8) else { return }
        let toAppend = (line + "\n").data(using: .utf8) ?? Data()
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: toAppend)
        }
    }

    func dismissAll(in agents: [Agent]) {
        for a in agents { dismiss(a.id) }
    }

    private func handlePushOnTransition(agent: Agent, from old: AgentStatus?, to new: AgentStatus) {
        // Don't notify for subagent lifecycle — too noisy.
        if agent.agentType != nil { return }
        let project = projectName(for: agent)
        let detail = agent.generatedTitle ?? agent.initialTask ?? agent.lastMessage ?? ""
        switch new {
        case .needsAttention:
            let msg = agent.lastMessage ?? (detail.isEmpty ? "Permission required" : detail)
            let title = "🟠 \(project) needs attention"
            localNotifier.notify(title: title, body: msg)
        case .idle:
            // Only on real turn-completion (running/away/needsAttention → idle).
            // Skip nil → idle (new session) and inactive → idle (we don't currently re-enter idle from inactive).
            guard old == .running || old == .away || old == .needsAttention else { return }
            let title = "🔵 \(project) idle"
            let body = detail.isEmpty ? "Turn complete" : detail
            localNotifier.notify(title: title, body: body)
        case .apiError:
            // Same treatment as idle (it's a turn end), but RED-flavored and
            // carrying the error type so the user knows it stalled, not finished.
            guard old == .running || old == .away || old == .needsAttention else { return }
            let errType = agent.lastMessage ?? "unknown"
            let title = "🔴 \(project) — API error"
            let body = "Turn ended: \(errType)"
            localNotifier.notify(title: title, body: body)
        default:
            return
        }
    }

    private func projectName(for agent: Agent) -> String {
        if let cwd = agent.cwd, !cwd.isEmpty {
            let base = (cwd as NSString).lastPathComponent
            if let idx = agent.siblingIndex { return "\(base) #\(idx)" }
            return base
        }
        return String(agent.id.prefix(8))
    }

    private func playTransitionSound(from old: AgentStatus?, to new: AgentStatus) {
        switch new {
        case .needsAttention:
            NSSound(named: "Funk")?.play()
        case .idle:
            // Hero on real turn-completion (running/away/needsAttention → idle).
            // Tink on brand-new session (SessionStart, old == nil).
            // No sound on .inactive → .idle (resumption from idle, e.g. transcript activity).
            if old == .running || old == .needsAttention || old == .away {
                NSSound(named: "Hero")?.play()
            } else if old == nil {
                NSSound(named: "Tink")?.play()
            }
        case .running:
            if old == nil { NSSound(named: "Tink")?.play() }
        case .apiError:
            // Same as idle (a turn end) — Hero when coming from an active state.
            if old == .running || old == .needsAttention || old == .away {
                NSSound(named: "Hero")?.play()
            }
        case .away, .inactive:
            break  // automatic state changes, no sound
        }
    }

    private func statusRank(_ s: AgentStatus) -> Int {
        switch s {
        case .apiError:       return 0
        case .needsAttention: return 1
        case .running:        return 2
        case .away:           return 3
        case .idle:           return 4
        case .inactive:       return 5
        }
    }

    private static let iso8601 = ISO8601.formatter

    private func apply(_ rec: AgentEvent, into byId: inout [String: Agent]) {
        let recDate = Self.iso8601.date(from: rec.ts) ?? Date()
        let statusBefore = byId[rec.sessionId]?.status

        defer {
            // The day's timeline: one entry per real change of status.
            if let after = byId[rec.sessionId]?.status {
                if after != statusBefore, recDate >= timelineCutoff {
                    if let first = timelines[rec.sessionId]?.first, first.at < timelineCutoff {
                        timelines[rec.sessionId]?.removeAll { $0.at < timelineCutoff }
                    }
                    timelines[rec.sessionId, default: []].append(StateChange(at: recDate, status: after))
                }
            } else {
                timelines.removeValue(forKey: rec.sessionId)
            }
            if var a = byId[rec.sessionId] {
                a.source = rec.source ?? a.source
                if let turnId = rec.turnId, !turnId.isEmpty { a.codexTurnId = turnId }
                byId[rec.sessionId] = a
            }
            // Whenever the hook reports the focused terminal id, trust it — this
            // corrects any earlier mis-mapping the moment the user acts in the tab.
            if let tid = rec.terminalId, !tid.isEmpty, var a = byId[rec.sessionId] {
                a.terminalId = tid
                byId[rec.sessionId] = a
            }
            if let tty = rec.tty, !tty.isEmpty, var a = byId[rec.sessionId] {
                a.tty = tty
                byId[rec.sessionId] = a
            }
        }

        switch rec.event {
        case .idle:
            // Session opened but no prompt yet — only meaningful as the initial state.
            if byId[rec.sessionId] == nil {
                byId[rec.sessionId] = Agent(
                    id: rec.sessionId, cwd: rec.cwd, status: .idle,
                    firstSeen: rec.ts, lastUpdate: rec.ts, lastMessage: rec.message,
                    transcriptPath: rec.transcriptPath
                )
            }
        case .started:
            // Each "started" event marks the beginning of a new run (SessionStart or UserPromptSubmit).
            // Reset the timer so each run is timed independently.
            if var a = byId[rec.sessionId] {
                a.accumulatedSeconds = 0
                a.runStartedAt = recDate
                a.status = .running
                a.lastUpdate = rec.ts
                a.lastMessage = rec.message ?? a.lastMessage
                if let cwd = rec.cwd { a.cwd = cwd }
                if let tp = rec.transcriptPath, !tp.isEmpty { a.transcriptPath = tp }
                if a.agentType == nil { a.agentType = rec.agentType }
                if a.parentSessionId == nil { a.parentSessionId = rec.parentSessionId }
                byId[rec.sessionId] = a
            } else {
                byId[rec.sessionId] = Agent(
                    id: rec.sessionId, cwd: rec.cwd, status: .running,
                    firstSeen: rec.ts, lastUpdate: rec.ts, lastMessage: rec.message,
                    transcriptPath: rec.transcriptPath,
                    agentType: rec.agentType,
                    parentSessionId: rec.parentSessionId,
                    runStartedAt: recDate
                )
            }
        case .needsAttention:
            if var a = byId[rec.sessionId] {
                // Pause the timer if we were running
                if a.status == .running, let started = a.runStartedAt {
                    a.accumulatedSeconds += max(0, recDate.timeIntervalSince(started))
                    a.runStartedAt = nil
                }
                a.status = .needsAttention
                a.lastUpdate = rec.ts
                a.lastMessage = rec.message ?? a.lastMessage
                if let tp = rec.transcriptPath, !tp.isEmpty { a.transcriptPath = tp }
                byId[rec.sessionId] = a
            } else {
                byId[rec.sessionId] = Agent(
                    id: rec.sessionId, cwd: rec.cwd, status: .needsAttention,
                    firstSeen: rec.ts, lastUpdate: rec.ts, lastMessage: rec.message,
                    transcriptPath: rec.transcriptPath
                )
            }
        case .stopped:
            // The Stop hook → .idle for top-level sessions (recently finished,
            // still recent — auto-decays to .inactive after 5min).
            // For subagents → .inactive immediately, then auto-clears 5min later
            // (no point lingering in idle since they're ephemeral).
            if var a = byId[rec.sessionId] {
                if a.status == .running, let started = a.runStartedAt {
                    a.accumulatedSeconds += max(0, recDate.timeIntervalSince(started))
                    a.runStartedAt = nil
                }
                a.status = (a.agentType != nil) ? .inactive : .idle
                a.lastUpdate = rec.ts
                a.lastMessage = rec.message ?? a.lastMessage
                if let tp = rec.transcriptPath, !tp.isEmpty { a.transcriptPath = tp }
                byId[rec.sessionId] = a
            }
        case .apiError:
            // StopFailure hook → the turn ended on an API error. Like .stopped we
            // freeze the running timer, but surface a distinct RED state so a stalled
            // session (529 overloaded, rate_limit, …) is visible rather than looking
            // like a clean finish. rec.message carries the error type. Decays like
            // .idle (→ .inactive after 5min); a new prompt clears it back to running.
            if var a = byId[rec.sessionId] {
                if a.status == .running, let started = a.runStartedAt {
                    a.accumulatedSeconds += max(0, recDate.timeIntervalSince(started))
                    a.runStartedAt = nil
                }
                a.status = .apiError
                a.lastUpdate = rec.ts
                a.lastMessage = rec.message ?? a.lastMessage
                if let tp = rec.transcriptPath, !tp.isEmpty { a.transcriptPath = tp }
                byId[rec.sessionId] = a
            }
        case .cleared:
            byId.removeValue(forKey: rec.sessionId)

        case .awayStart:
            // Synthetic: detectStaleness flagged .running → .away.
            // Freeze the running timer at this point.
            if var a = byId[rec.sessionId] {
                if a.status == .running, let started = a.runStartedAt {
                    a.accumulatedSeconds += max(0, recDate.timeIntervalSince(started))
                    a.runStartedAt = nil
                }
                a.status = .away
                a.lastUpdate = rec.ts
                byId[rec.sessionId] = a
            }

        case .awayEnd:
            // Synthetic: detectStaleness flagged .away → .running.
            // Guard against race-emitted stale events: if a real Stop arrived
            // in the same reload window the status is already .idle/.inactive,
            // and we must NOT clobber it back to .running (this was the source
            // of the infinite away_start ↔ away_end loop after turn end).
            if var a = byId[rec.sessionId], a.status == .away {
                a.runStartedAt = recDate
                a.status = .running
                a.lastUpdate = rec.ts
                byId[rec.sessionId] = a
            }

        case .needsAttentionEnd:
            // Synthetic: detectStaleness flagged .needsAttention → .running
            // (permission granted, transcript writes resumed; no hook fires for this).
            // Same race guard as .awayEnd above.
            if var a = byId[rec.sessionId], a.status == .needsAttention {
                a.runStartedAt = recDate
                a.status = .running
                a.lastUpdate = rec.ts
                byId[rec.sessionId] = a
            }

        case .inactiveStart:
            // Synthetic: detectStaleness flagged .idle/.away → .inactive.
            // Guard against stale events: only honor it if the status is still
            // one of the source states.
            if var a = byId[rec.sessionId], a.status == .idle || a.status == .away || a.status == .apiError {
                a.status = .inactive
                a.lastUpdate = rec.ts
                byId[rec.sessionId] = a
            }

        case .alias:
            // Comms-board registration: adopt the alias as the session's name
            // (empty alias = registration dropped via comms close). Metadata
            // only — status and lastUpdate stay untouched.
            if var a = byId[rec.sessionId] {
                let alias = rec.alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                a.commsAlias = alias.isEmpty ? nil : alias
                a.commsAliasAt = alias.isEmpty ? nil : rec.ts
                byId[rec.sessionId] = a
            }
        }
    }

    private func enrichWithTranscripts(_ agents: [Agent]) -> [Agent] {
        return agents.map { a in
            // Cursor agents arrive fully formed from their
            // provider — title, live status, cwd and status are already final, and
            // they have no Claude transcript to read.
            guard a.source != .cursor else { return a }

            var copy = a

            if let path = a.transcriptPath, !path.isEmpty {
                let info = transcriptReader.read(path: path)
                copy.initialTask = info.initialTask
                copy.latestSummary = info.latestSummary
                copy.model = info.model
                copy.codexUsage = info.codexUsage
                copy.recapText = info.recap?.text
                copy.recapAt = info.recap?.at
                copy.lastPrompt = info.lastPrompt
                copy.pendingCommand = info.pendingCommand
            }
            if let changes = timelines[a.id] {
                copy.timeline = changes.first.map { $0.at >= timelineCutoff } == false
                    ? changes.filter { $0.at >= timelineCutoff } : changes
            }
            return copy
        }
    }

    /// Reorders the list so each subagent appears immediately after its
    /// parent (preserving the existing status-then-recency order between
    /// parents). When parent and subagent end up in different columns
    /// (e.g. parent .running, subagent .idle after stopping) the column
    /// filter still order-preserves, so they stay correctly ordered within
    /// each column.
    private func groupSubagentsUnderParents(_ agents: [Agent]) -> [Agent] {
        var byParent: [String: [Agent]] = [:]
        for a in agents {
            if let pid = a.parentSessionId {
                byParent[pid, default: []].append(a)
            }
        }
        var seen: Set<String> = []
        var result: [Agent] = []
        for a in agents where a.parentSessionId == nil {
            result.append(a)
            seen.insert(a.id)
            if let kids = byParent[a.id] {
                for kid in kids.sorted(by: { $0.firstSeen < $1.firstSeen }) {
                    result.append(kid)
                    seen.insert(kid.id)
                }
            }
        }
        // Orphaned subagents (parent dismissed): tack onto the end so they
        // don't disappear from the UI.
        for a in agents where a.parentSessionId != nil && !seen.contains(a.id) {
            result.append(a)
        }
        return result
    }

    private func assignSiblingIndices(_ agents: [Agent]) -> [Agent] {
        var byCwd: [String: [Agent]] = [:]
        for a in agents {
            // Subagents share their parent's cwd; don't let them bump the
            // parent's sibling index.
            if a.parentSessionId != nil { continue }
            guard let cwd = a.cwd, !cwd.isEmpty else { continue }
            // Scope by source so a Claude and a Cursor session in the same folder
            // aren't numbered as if they were the same tool's siblings.
            byCwd["\(a.source.rawValue)\u{0}\(cwd)", default: []].append(a)
        }
        var indexById: [String: Int] = [:]
        for (_, group) in byCwd where group.count > 1 {
            let sorted = group.sorted { $0.firstSeen < $1.firstSeen }
            for (i, a) in sorted.enumerated() {
                indexById[a.id] = i + 1
            }
        }
        return agents.map { a in
            var copy = a
            copy.siblingIndex = indexById[a.id]
            return copy
        }
    }

    private func startWatching() {
        let fd = open(fileURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .delete, .rename],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            guard let self = self else { return }
            let mask = source.data
            if mask.contains(.delete) || mask.contains(.rename) {
                source.cancel()
                self.ensureFileExists()
                // The log we were folding is gone — drop the incremental state so
                // ingestAgentsFile re-reads the (now empty) file from the top.
                self.agentsOffset = 0
                self.agentsInode = 0
                self.byId = [:]
                self.timelines = [:]
                self.reload()
                self.startWatching()
            } else {
                self.reload()
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        fileSource = source
    }
}
