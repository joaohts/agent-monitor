import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Main window

enum MainScreen: Equatable {
    case agents, stats, comms, settings
}

/// The two views of the Agents screen.
enum AgentsViewMode: String, CaseIterable, Identifiable {
    case list, tiles
    var id: Self { self }
    var label: String { self == .list ? "List" : "Tiles" }
}

/// What the top bar switches between and remembers.
struct MainUI: Equatable {
    var screen: MainScreen = .agents
    var viewMode: AgentsViewMode = .list
    var grouping: RosterGrouping = .window
    var tileOrder: TileOrder = .tabs
    /// The tiles view's current window tab; nil is the first.
    var tilesWindow: String? = nil
    /// "My order" per window id, as order keys.
    var customOrders: [String: [String]] = [:]
    var statsPeriod: StatsPeriod = .today
    var settingsPage: SettingsPage = .main
    /// Set by Settings' "Rename" and "Name it": the roster opens with this
    /// window's heading already a name field.
    var namingRequest: WindowNaming? = nil
}

/// Settings, and the secondary view behind "Machines and permissions".
enum SettingsPage: Equatable {
    case main, machines
}

/// The bar across every main screen: icon, the three screens as text tabs,
/// the current screen's own controls, and Settings.
struct TopBar<Controls: View>: View {
    let screen: MainScreen
    var select: (MainScreen) -> Void = { _ in }
    @ViewBuilder var controls: Controls

    var body: some View {
        HStack(spacing: 12) {
            AppMark(size: 32)
            tab("Agents", .agents)
            tab("Stats", .stats).padding(.leading, 8)
            tab("Comms", .comms).padding(.leading, 8)
            Spacer(minLength: 12)
            controls
            Button { select(screen == .settings ? .agents : .settings) } label: {
                LineIcon(kind: .settings, size: 22, color: screen == .settings ? Theme.text : Theme.text2)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings")
            .accessibilityLabel("Settings")
        }
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .frame(height: 56)
        .background(Theme.ground)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private func tab(_ title: String, _ target: MainScreen) -> some View {
        Button { select(target) } label: {
            Text(title)
                .font(Theme.font(20))
                .foregroundColor(screen == target ? Theme.text : Theme.text3)
                .frame(height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(screen == target ? .isSelected : [])
    }
}

/// A labelled row of chips: "Group by  Window  State  Folder".
struct ChipPicker<Value: Hashable & Identifiable>: View {
    /// nil for chips that explain themselves ("Today  7 days  30 days").
    let label: String?
    let options: [Value]
    let title: (Value) -> String
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 8) {
            if let label {
                Text(label)
                    .font(Theme.font(13))
                    .foregroundColor(Theme.text2)
            }
            ForEach(options) { option in
                Button { selection = option } label: {
                    Chip(title: title(option), selected: option == selection)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option == selection ? .isSelected : [])
            }
        }
    }
}

/// The main window: the top bar and, under it, the Agents screen or one of
/// the supporting screens (`other`).
struct MainView<Other: View>: View {
    let model: RosterModel
    @Binding var ui: MainUI
    var actions = RosterActions()
    /// For the Comms screen's word on the node in the top bar.
    var nodeRunning = false
    /// Puts the roster in a given state for a snapshot.
    var initialSelection: String? = nil
    var initialRetiring: String? = nil
    @ViewBuilder var other: (MainScreen) -> Other

    var body: some View {
        VStack(spacing: 0) {
            if ui.screen == .settings {
                if ui.settingsPage == .machines {
                    BackHeader(title: "Machines and permissions", backLabel: "Back to Settings") {
                        ui.settingsPage = .main
                    }
                } else {
                    BackHeader(title: "Settings", backLabel: "Back to Agents") { ui.screen = .agents }
                }
            } else {
            TopBar(screen: ui.screen, select: { ui.settingsPage = .main; ui.screen = $0 }) {
                if ui.screen == .agents {
                    if ui.viewMode == .list {
                        ChipPicker(label: "Group by", options: RosterGrouping.allCases,
                                   title: \.label, selection: $ui.grouping)
                            .padding(.trailing, 12)
                    }
                    ChipPicker(label: "View", options: AgentsViewMode.allCases,
                               title: \.label, selection: $ui.viewMode)
                } else if ui.screen == .stats {
                    ChipPicker(label: nil, options: StatsPeriod.allCases,
                               title: \.label, selection: $ui.statsPeriod)
                } else if ui.screen == .comms {
                    NodeChip(running: nodeRunning)
                }
            }
            }
            if ui.screen == .agents, ui.viewMode == .tiles {
                TilesScreen(model: model, ui: $ui, actions: actions)
            } else if ui.screen == .agents {
                RosterScreen(model: model, grouping: ui.grouping, actions: actions,
                             initialSelection: initialSelection, initialNaming: ui.namingRequest,
                             initialRetiring: initialRetiring)
                    // The request is taken once, when the roster comes up.
                    .onAppear { if ui.namingRequest != nil { ui.namingRequest = nil } }
            } else {
                other(ui.screen)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.ground)
        .environment(\.colorScheme, .dark)
    }
}

extension MainView where Other == EmptyView {
    init(model: RosterModel, ui: Binding<MainUI>, actions: RosterActions = RosterActions(),
         initialSelection: String? = nil, initialRetiring: String? = nil) {
        self.init(model: model, ui: ui, actions: actions, nodeRunning: false, initialSelection: initialSelection,
                  initialRetiring: initialRetiring) { _ in EmptyView() }
    }
}

/// The live main window: fills `MainView` from the store.
struct ContentView: View {
    @EnvironmentObject var store: AgentStore
    // The shared clock is followed only while the roster is on screen, so a
    // tick meant for the bubbles does not redraw a window nobody sees.
    private let clock = DurationClock.shared
    @State private var now = Date()
    @StateObject private var files = RoleFileStore()
    @AppStorage("agentMonitor.rosterGrouping") private var grouping = RosterGrouping.window.rawValue
    @AppStorage("agentMonitor.agentsView") private var viewMode = AgentsViewMode.list.rawValue
    @AppStorage("agentMonitor.tileOrder") private var tileOrder = TileOrder.tabs.rawValue
    /// "My order" per window id, as JSON.
    @AppStorage("agentMonitor.tileCustomOrders") private var customOrders = "{}"
    @State private var tilesWindow: String?
    @State private var settingsPage = SettingsPage.main
    @State private var namingRequest: WindowNaming?
    @AppStorage("agentMonitor.bubbleScale") private var bubbleScale = defaultBubbleScale

    private var screen: MainScreen { store.mainScreen }

    private var ui: Binding<MainUI> {
        Binding(
            get: {
                MainUI(screen: screen,
                       viewMode: AgentsViewMode(rawValue: viewMode) ?? .list,
                       grouping: RosterGrouping(rawValue: grouping) ?? .window,
                       tileOrder: TileOrder(rawValue: tileOrder) ?? .tabs,
                       tilesWindow: tilesWindow,
                       customOrders: (try? JSONDecoder().decode([String: [String]].self,
                                                                from: Data(customOrders.utf8))) ?? [:],
                       statsPeriod: store.statsPeriod,
                       settingsPage: settingsPage, namingRequest: namingRequest)
            },
            set: { new in
                grouping = new.grouping.rawValue
                viewMode = new.viewMode.rawValue
                tileOrder = new.tileOrder.rawValue
                tilesWindow = new.tilesWindow
                settingsPage = new.settingsPage
                namingRequest = new.namingRequest
                if let data = try? JSONEncoder().encode(new.customOrders),
                   let text = String(data: data, encoding: .utf8), text != customOrders {
                    customOrders = text
                }
                if store.statsPeriod != new.statsPeriod { store.statsPeriod = new.statsPeriod }
                if store.mainScreen != new.screen { store.mainScreen = new.screen }
            })
    }

    private var model: RosterModel {
        RosterModel(roster: store.roster, files: files.content, machine: store.machineName, now: now)
    }

    private var actions: RosterActions {
        RosterActions(
            goToTab: { entry in
                if let agent = store.agents.first(where: { $0.id == entry.sessionId }) { store.focus(agent: agent) }
            },
            nameWindow: { name, windowId in store.setWindowName(name, for: windowId) },
            refreshWindows: { store.refreshGhosttyWindows() },
            openFile: { path in NSWorkspace.shared.open(URL(fileURLWithPath: path)) },
            chooseLedger: { entry in chooseLedger(for: entry) },
            useDefaultLedger: { entry in
                if let id = entry.commsAgentId { store.setPinnedLedger(nil, for: id) }
            },
            retire: { entry in
                if let alias = entry.alias { store.retireRole(alias: alias) }
            },
            filesVisible: { entry, visible in
                if visible {
                    files.show(entry.id, folder: entry.folder, pinnedLedger: entry.pinnedLedger)
                } else {
                    files.hide(entry.id)
                }
            },
            dismiss: { entry in
                if let id = entry.sessionId { store.dismiss(id) }
            },
            nameAgent: { name, entry in
                if let id = entry.sessionId { store.setCustomName(name, for: id) }
            },
            copySessionId: { entry in
                guard let id = entry.sessionId else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(id, forType: .string)
            })
    }

    var body: some View {
        let model = self.model
        let comms = CommsNodeModel.shared
        let pace = self.pace(model)
        MainView(model: model, ui: ui, actions: actions, nodeRunning: comms.status != nil) { screen in
            switch screen {
            case .stats:    StatsScreen(model: store.statsModel)
            case .comms:    CommsScreen(model: comms.screenModel)
            case .settings:
                if settingsPage == .machines {
                    CommsAdminLive()
                } else {
                    SettingsScreen(model: settingsModel(model.roster), actions: settingsActions(model.roster))
                }
            case .agents:   EmptyView()
            }
        }
        .frame(minWidth: 900, minHeight: 480)
        .onAppear { paceClock(model) }
        .onReceive(store.$agents) { _ in
            clock.refresh()
            // A change of the agents is drawn for this moment, whatever the pace.
            if store.mainWindowVisible, screen == .agents { now = Date() }
        }
        .onReceive(clock.$now) { date in
            // The clock may be ticking faster for the bubbles than the list
            // needs; take only the ticks that are the list's.
            if screen == .agents,
               DurationPace.takes(tick: date, shown: now, pace: clock.pace(for: "main")) { now = date }
            store.statsClockTicked()   // running totals advance; a no-op off the Stats screen
            paceClock(model)
        }
        .onChange(of: store.mainWindowVisible) { visible in
            files.active = visible
            if visible { clock.refresh() }
            paceClock(model)
        }
        // The pace follows what this very render shows: a row that starts
        // showing seconds speeds the clock up at once, not at the next tick.
        .onChange(of: pace) { pace in
            if pace > 0 { now = Date() }
            clock.want(pace, for: "main")
        }
    }

    private func settingsModel(_ roster: Roster) -> SettingsModel {
        let comms = CommsNodeModel.shared
        return SettingsModel(
            showBubbles: store.bubblesVisible, keepNamedWindows: store.keepNamedWindowsWhenQuiet,
            showGrayAgents: store.showInactive, corner: store.bubbleCorner, display: store.bubbleDisplay,
            displays: NSScreen.screens.map(\.localizedName), scale: bubbleScale,
            windows: roster.windowNames.entries.map { w in
                .init(id: w.id, name: w.name, agents: roster.entries.filter { $0.windowId == w.id }.count)
            },
            unnamedWindows: roster.unnamedWindows.count,
            banner: store.localNotifier.enabled, sound: store.soundEnabled,
            claudeHooks: store.hooksInstalled.claude, codexHooks: store.hooksInstalled.codex,
            cursor: store.cursorEnabled,
            machine: store.machineName, nodeRunning: comms.status != nil,
            nodeStatus: SettingsModel.nodeStatus(version: comms.status?.version,
                                                 brokerConnected: comms.status?.brokerConnected ?? false),
            receiver: SettingsModel.receiverName(comms.status?.claudeReceiver),
            paired: comms.peers.count, jumpShortcuts: Ghostty.isInstalled)
    }

    private func settingsActions(_ roster: Roster) -> SettingsActions {
        // Naming happens in the roster, by window, on the window's own heading.
        func name(_ windowId: String, draft: String) {
            store.refreshGhosttyWindows()
            grouping = RosterGrouping.window.rawValue
            viewMode = AgentsViewMode.list.rawValue
            namingRequest = WindowNaming(windowId: windowId, draft: draft)
            store.mainScreen = .agents
        }
        return SettingsActions(
            change: { change in
                switch change {
                case .showBubbles(let on):      store.bubblesVisible = on
                case .keepNamedWindows(let on): store.keepNamedWindowsWhenQuiet = on
                case .showGrayAgents(let on):   store.showInactive = on
                case .corner(let corner):       store.bubbleCorner = corner
                case .display(let display):     store.bubbleDisplay = display
                case .scale(let scale):         bubbleScale = scale
                case .banner(let on):           store.localNotifier.enabled = on
                case .sound(let on):            store.soundEnabled = on
                case .cursor(let on):           store.cursorEnabled = on
                }
            },
            renameWindow: { window in name(window.id, draft: window.name) },
            nameWindow: { if let id = roster.unnamedWindows.first { name(id, draft: "") } },
            testBanner: { store.localNotifier.sendTest() },
            openMachines: { settingsPage = .machines })
    }

    /// Durations tick each second only while one of them shows seconds, each
    /// minute otherwise (and for the Stats totals), and not at all while
    /// neither is on screen.
    private func pace(_ model: RosterModel) -> TimeInterval {
        let roster = DurationPace.roster(visible: store.mainWindowVisible && screen == .agents,
                                         entries: model.roster.entries, now: Date())
        if roster > 0 { return roster }
        return store.statsVisible ? DurationPace.minutes : DurationPace.stopped
    }

    private func paceClock(_ model: RosterModel) {
        clock.want(pace(model), for: "main")
    }

    /// Repoints a role's ledger at any markdown file.
    private func chooseLedger(for entry: RosterEntry) {
        guard let id = entry.commsAgentId else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "md"), .plainText].compactMap { $0 }
        panel.message = "Choose the file to show as \(entry.name)'s ledger"
        panel.prompt = "Use this file"
        if let folder = entry.folder { panel.directoryURL = URL(fileURLWithPath: folder, isDirectory: true) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.setPinnedLedger(url.path, for: id)
    }
}

// MARK: - Shared status presentation helpers

/// Sort/visibility priority for the bubbles overlay (most urgent first).
func bubblePriority(_ s: AgentStatus) -> Int {
    switch s {
    case .apiError:       return 0
    case .needsAttention: return 1
    case .running:        return 2
    case .away:           return 3
    case .idle:           return 4
    case .inactive:       return 5
    }
}

func formatClock(_ seconds: Double) -> String {
    let total = max(0, Int(seconds))
    let h = total / 3600
    if h >= 24 { return Durations.coarse(seconds) }   // "3 d", never "74:10:05"
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return String(format: "%d:%02d", m, s)
}

extension Agent {
    /// Project-only label, without the sibling discriminator used to distinguish
    /// otherwise unnamed sessions.
    var bubbleProject: String {
        if let cwd = cwd, !cwd.isEmpty { return (cwd as NSString).lastPathComponent }
        return String(id.prefix(8))
    }

    /// One-line label for a bubble: the project (cwd) name plus its sibling
    /// number, with a subagent-type qualifier when present.
    var bubbleTitle: String {
        let base = bubbleProject
        var name = base
        if let idx = siblingIndex { name = "\(base) #\(idx)" }
        if let type = agentType, !type.isEmpty { return "\(name) ↳ \(type)" }
        return name
    }
}
