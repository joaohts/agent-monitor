import SwiftUI
import AppKit

// MARK: - Snapshot mode (the verification harness)

/// One picture to render: a name (the PNG's file name), a view built from
/// fixtures, and a size. A nil size means "as large as the view wants to be".
struct Snapshot {
    let name: String
    let size: CGSize?
    /// Views that contain AppKit-backed pieces (scroll views, text fields)
    /// cannot be drawn by `ImageRenderer`; they are laid out in an offscreen
    /// hosting view instead.
    let hosted: Bool
    let view: () -> AnyView

    init<V: View>(_ name: String, size: CGSize? = nil, hosted: Bool = false,
                  @ViewBuilder _ view: @escaping () -> V) {
        self.name = name
        self.size = size
        self.hosted = hosted
        self.view = { AnyView(view()) }
    }
}

/// `AgentMonitor --snapshots <dir>` renders every entry of `all` to
/// `<dir>/<name>.png` at 2x and exits.
///
/// Nothing here may construct `AgentStore`, `CommsNodeModel`, `HotKeyManager`
/// or `LocalNotifier`, call `Ghostty`, or read a default: views are built from
/// `Fixtures` and drawn into a bitmap from a window that is never put on
/// screen. `Main.main` branches here before the app delegate exists.
@MainActor
enum SnapshotMode {
    /// To add a picture, append to this list.
    static var all: [Snapshot] {
        [
            Snapshot("theme") { ThemeSheet() },

            // Bubbles.dc.html: the three situations.
            Snapshot("bubbles-quiet") { BubbleBackdrop(scene: Fixtures.bubblesQuiet) },
            Snapshot("bubbles-needs-you") { BubbleBackdrop(scene: Fixtures.bubblesNeedsYou) },
            Snapshot("bubbles-working") { BubbleBackdrop(scene: Fixtures.bubblesWorking) },
            // A quiet agent whose subagents are still working steps out of its
            // window's pill and carries their count.
            Snapshot("bubbles-subagents") {
                var scene = Fixtures.bubblesQuiet
                for n in 1...2 {
                    var sub = Fixtures.agent("sub-\(n)", folder: "webapp", status: .running, ranFor: 5)
                    sub.parentSessionId = "integrator"; sub.agentType = "Explore"
                    scene.agents.append(sub)
                }
                return BubbleBackdrop(scene: scene)
            },

            // NameBubble.dc.html: right-click, type the name, folded, dimmed.
            Snapshot("bubble-menu") {
                BubbleBackdrop(scene: Fixtures.bubblesUnnamedWindow) {
                    BubbleMenuCard(items: ["Go to its tab", "Name this agent…", "Name this window…",
                                           nil, "Hide until it runs again"],
                                   highlighted: "Name this window…")
                }
            },
            Snapshot("bubble-naming") {
                BubbleBackdrop(scene: Fixtures.bubblesUnnamedWindow) {
                    NameCard(title: "Name this window",
                             hint: "In it now: acme-logger, globex-logger",
                             initial: "Clients", staticField: true)
                }
            },
            Snapshot("bubbles-folded") { BubbleBackdrop(scene: Fixtures.bubblesClients(gray: false)) },
            Snapshot("bubbles-dimmed") {
                // The dimmed pill only exists with "Keep named windows when quiet" on.
                var scene = Fixtures.bubblesClients(gray: true)
                scene.settings.keepNamedWindowsWhenQuiet = true
                return BubbleBackdrop(scene: scene)
            },
            Snapshot("bubble-window-menu") {
                BubbleBackdrop(scene: Fixtures.bubblesClients(gray: false)) {
                    BubbleMenuCard(items: ["Rename this window…", "Remove the name"], highlighted: nil)
                }
            },

            // Main.dc.html: the roster by window, with the card of the role
            // that needs you.
            Snapshot("roster-window", size: mainSize, hosted: true) {
                MainView(model: Fixtures.rosterModel(), ui: .constant(MainUI()))
            },
            Snapshot("roster-state", size: mainSize, hosted: true) {
                MainView(model: Fixtures.rosterModel(), ui: .constant(MainUI(grouping: .state)))
            },
            Snapshot("roster-folder", size: mainSize, hosted: true) {
                MainView(model: Fixtures.rosterModel(), ui: .constant(MainUI(grouping: .folder)))
            },
            Snapshot("roster-worker-card", size: mainSize, hosted: true) {
                MainView(model: Fixtures.rosterModel(), ui: .constant(MainUI()),
                         initialSelection: "catalog-filters-one-chip")
            },
            Snapshot("roster-empty-role-card", size: mainSize, hosted: true) {
                MainView(model: Fixtures.rosterModel(), ui: .constant(MainUI()),
                         initialSelection: "role:a_acme-logger")
            },
            Snapshot("roster-retire-confirm", size: mainSize, hosted: true) {
                MainView(model: Fixtures.rosterModel(), ui: .constant(MainUI()),
                         initialSelection: "role:a_acme-logger", initialRetiring: "role:a_acme-logger")
            },

            // Tiles.dc.html: each sample window in tab order, then "My order".
            Snapshot("tiles-work", size: mainSize, hosted: true) { tiles(Fixtures.workWindow) },
            Snapshot("tiles-all", size: mainSize, hosted: true) { tiles(TileWindow.allId) },
            // Tall enough to show every section: each window's tiles must be drawn.
            Snapshot("tiles-all-tall", size: CGSize(width: 1280, height: 2600), hosted: true) { tiles(TileWindow.allId) },
            Snapshot("tiles-opened", size: mainSize, hosted: true) {
                TilesScreen(model: Fixtures.rosterModel(Fixtures.rosterScene(tiles: true)),
                            ui: .constant(MainUI(viewMode: .tiles)), detail: "integrator")
            },
            Snapshot("tiles-assistants", size: mainSize, hosted: true) { tiles(Fixtures.assistantsWindow) },
            Snapshot("tiles-background", size: mainSize, hosted: true) { tiles(Fixtures.backgroundWindow) },
            Snapshot("tiles-status-order", size: mainSize, hosted: true) {
                tiles(Fixtures.workWindow, order: .status)
            },
            Snapshot("tiles-my-order", size: mainSize, hosted: true) {
                tiles(Fixtures.assistantsWindow, order: .custom,
                      saved: ["a_bridge", "a_debugger", "a_personal", "a_cto"])
            },

            // NameRoster.dc.html: find the window, type the name, it is a group.
            Snapshot("roster-naming-1-unnamed", hosted: true) { NamingPanel(step: 1) },
            Snapshot("roster-naming-2-field", hosted: true) { NamingPanel(step: 2) },
            Snapshot("roster-naming-3-named", hosted: true) { NamingPanel(step: 3) },

            // ── Step 4: Stats, Comms, Settings ──

            // Stats.dc.html: today, and the last seven days.
            Snapshot("stats-today", size: mainSize, hosted: true) {
                screen(.stats) { StatsScreen(model: Fixtures.statsToday) }
            },
            Snapshot("stats-7-days", size: mainSize, hosted: true) {
                screen(.stats, MainUI(statsPeriod: .week)) { StatsScreen(model: Fixtures.statsWeek) }
            },

            // Comms.dc.html: one message that has not arrived, then all delivered.
            Snapshot("comms-undelivered", size: mainSize, hosted: true) {
                screen(.comms, nodeRunning: true) { CommsScreen(model: Fixtures.commsModel()) }
            },
            Snapshot("comms-delivered", size: mainSize, hosted: true) {
                screen(.comms, nodeRunning: true) { CommsScreen(model: Fixtures.commsModel(delivered: true)) }
            },

            // Settings.dc.html, and the secondary view behind "Machines and permissions".
            Snapshot("settings", size: mainSize, hosted: true) {
                screen(.settings) { SettingsScreen(model: Fixtures.settings) }
            },
            Snapshot("settings-machines-and-permissions", size: mainSize, hosted: true) {
                screen(.settings, MainUI(settingsPage: .machines)) { CommsAdminView(model: Fixtures.commsAdmin) }
            },
            // The mark: bare at 16, 32, 64 and 256, on its tile at 64 and 256.
            Snapshot("app-mark") { AppMarkStrip() },
        ]
    }

    private static func tiles(_ window: String, order: TileOrder = .tabs, saved: [String] = []) -> some View {
        MainView(model: Fixtures.rosterModel(Fixtures.rosterScene(tiles: true)),
                 ui: .constant(MainUI(viewMode: .tiles, tileOrder: order, tilesWindow: window,
                                      customOrders: saved.isEmpty ? [:] : [window: saved])))
    }

    /// One of the supporting screens under the top bar.
    private static func screen<V: View>(_ screen: MainScreen, _ ui: MainUI = MainUI(), nodeRunning: Bool = false,
                                        @ViewBuilder _ content: @escaping () -> V) -> some View {
        var ui = ui
        ui.screen = screen
        return MainView(model: Fixtures.rosterModel(), ui: .constant(ui), nodeRunning: nodeRunning) { _ in content() }
    }

    /// The main window's default content size, and the mockups' canvas.
    static let mainSize = CGSize(width: 1280, height: 860)

    /// Whether `--snapshots` was passed, and the directory that follows it.
    nonisolated static func request(in arguments: [String]) -> (requested: Bool, directory: String?) {
        guard let i = arguments.firstIndex(of: "--snapshots") else { return (false, nil) }
        return (true, i + 1 < arguments.count ? arguments[i + 1] : nil)
    }

    /// Renders everything and returns the process exit code.
    static func run(directory: String?) -> Int32 {
        guard let directory, !directory.isEmpty else {
            FileHandle.standardError.write(Data("usage: AgentMonitor --snapshots <dir>\n".utf8))
            return 2
        }
        let dir = URL(fileURLWithPath: directory, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            FileHandle.standardError.write(Data("cannot create \(dir.path): \(error.localizedDescription)\n".utf8))
            return 1
        }

        // A window server connection is needed to lay views out, but never a
        // Dock icon, an activation or a visible window.
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        var failed = false
        for snapshot in all {
            let url = dir.appendingPathComponent(snapshot.name + ".png")
            guard let png = render(snapshot) else {
                FileHandle.standardError.write(Data("failed to render \(snapshot.name)\n".utf8))
                failed = true
                continue
            }
            do {
                try png.write(to: url)
                print(url.path)
            } catch {
                FileHandle.standardError.write(Data("cannot write \(url.path): \(error.localizedDescription)\n".utf8))
                failed = true
            }
        }
        return failed ? 1 : 0
    }

    static func render(_ snapshot: Snapshot, scale: CGFloat = 2) -> Data? {
        snapshot.hosted ? renderHosted(snapshot, scale: scale) : renderDirect(snapshot, scale: scale)
    }

    /// Pure SwiftUI drawing: exact shapes, strokes and shadows.
    private static func renderDirect(_ snapshot: Snapshot, scale: CGFloat) -> Data? {
        var root = AnyView(snapshot.view().environment(\.colorScheme, .dark))
        if let size = snapshot.size {
            root = AnyView(root.frame(width: size.width, height: size.height))
        }
        let renderer = ImageRenderer(content: root)
        renderer.scale = scale
        guard let cg = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    private static func renderHosted(_ snapshot: Snapshot, scale: CGFloat) -> Data? {
        let dark = NSAppearance(named: .darkAqua)
        // A live window paints the system window background behind its
        // content; do the same so text is not left on transparent pixels.
        let root = snapshot.view()
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, .dark)
        let hosting = NSHostingView(rootView: root)
        hosting.appearance = dark

        var size = snapshot.size ?? hosting.fittingSize
        size = CGSize(width: max(1, ceil(size.width)), height: max(1, ceil(size.height)))

        // Hosted in a window so SwiftUI resolves its environment and lays out
        // as it would live; the window is never ordered in.
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = dark
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = hosting
        window.setContentSize(size)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        // One turn of the run loop lets lazy stacks and onAppear work settle.
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        hosting.layoutSubtreeIfNeeded()

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        window.contentView = nil
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - Snapshot-only views

/// The pills of a fixture scene the way the mockups frame them: on the window
/// ground, stacked against the trailing edge, with an optional floating card
/// (menu, naming card) under them.
private struct BubbleBackdrop<Below: View>: View {
    let scene: Fixtures.BubbleScene
    let below: Below

    init(scene: Fixtures.BubbleScene, @ViewBuilder below: () -> Below) {
        self.scene = scene
        self.below = below()
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            PillStack(pills: scene.pills, alignment: .trailing, scale: 1, now: Fixtures.now)
            below
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 40)
        .frame(width: 390, alignment: .trailing)
        .background(Theme.ground)
    }
}

extension BubbleBackdrop where Below == EmptyView {
    init(scene: Fixtures.BubbleScene) {
        self.init(scene: scene) { EmptyView() }
    }
}

/// One panel of NameRoster.dc.html: the roster's list column holding the two
/// loggers' window, before, while and after it is named.
private struct NamingPanel: View {
    let step: Int

    var body: some View {
        var model = Fixtures.rosterModel(Fixtures.rosterUnnamedWindow(named: step == 3))
        model.staticFields = true
        return RosterList(model: model, grouping: .window, selected: nil,
                          naming: .constant(step == 2 ? WindowNaming(windowId: Fixtures.loggersWindow, draft: "Clients") : nil),
                          named: step == 3 ? "Clients" : nil,
                          expanded: .constant([]))
            .frame(width: RosterList.width, height: 300)
            .background(Theme.ground)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1))
            .padding(16)
            .background(Theme.deep)
    }
}

/// The right-click menu drawn as a plain card in the mockup's look. The live
/// overlay uses the system menu with the same items; this exists so the items
/// and their wording show up in a picture. nil is a divider.
private struct BubbleMenuCard: View {
    let items: [String?]
    let highlighted: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                if let item {
                    let on = item == highlighted
                    Text(item)
                        .font(Theme.font(14))
                        .foregroundColor(on ? Theme.chipOnText : Theme.text)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(on ? Theme.chipOnFill : Color.clear))
                } else {
                    Rectangle().fill(Theme.hairlineFloating)
                        .frame(height: 1)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                }
            }
        }
        .padding(6)
        .frame(width: 220)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Theme.hairlineFloating, lineWidth: 1))
        .shadow(color: .black.opacity(0.6), radius: 16, x: 0, y: 12)
    }
}

/// The palette and the shared pieces on one sheet, so a change to `Theme`
/// shows up in a picture.
private struct ThemeSheet: View {
    private let swatches: [(String, Color)] = [
        ("ground", Theme.ground), ("deep", Theme.deep), ("raised", Theme.raised),
        ("card", Theme.card), ("bar", Theme.bar), ("hairline", Theme.hairlineFloating),
        ("outline", Theme.outline), ("text", Theme.text), ("text2", Theme.text2),
        ("text3", Theme.text3), ("accent", Theme.accent), ("accentSoft", Theme.accentSoft),
        ("onAccent", Theme.onAccent), ("chipOn", Theme.chipOnFill), ("running", Theme.running),
        ("idle", Theme.idle), ("needs", Theme.needs), ("dimDot", Theme.dimDot),
        ("chartOrange", Theme.chartOrange), ("chartGrey", Theme.chartGrey),
    ]
    private let statuses: [AgentStatus] = [.running, .needsAttention, .apiError, .idle, .away, .inactive]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Theme").font(Theme.font(16, .medium)).foregroundColor(Theme.text)

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(104), spacing: 8), count: 5),
                      alignment: .leading, spacing: 8) {
                ForEach(swatches, id: \.0) { name, color in
                    VStack(alignment: .leading, spacing: 4) {
                        RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                            .fill(color)
                            .frame(height: 36)
                            .overlay(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                                .strokeBorder(Theme.hairlineFloating, lineWidth: 1))
                        MetaText(name)
                    }
                }
            }

            HStack(spacing: 20) {
                ForEach(statuses, id: \.rawValue) { StateLabel(status: $0) }
                HStack(spacing: 8) {
                    StateDot(state: .empty, size: 8)
                    Text("Empty").font(Theme.font(12, .medium)).foregroundColor(Theme.text3)
                }
            }

            HStack(spacing: 8) {
                Chip(title: "Today", selected: true)
                Chip(title: "7 days")
                Chip(title: "30 days")
                StateChip(status: .needsAttention)
                StateChip(status: .running)
            }

            HStack(spacing: 8) {
                Button("Go to its tab") {}.buttonStyle(PillButtonStyle(kind: .filled, height: 36))
                Button("Send a test banner") {}.buttonStyle(PillButtonStyle(kind: .outline))
                Button("Open file") {}.buttonStyle(PillButtonStyle(kind: .link, height: 28))
                Button("Cancel") {}.buttonStyle(PillButtonStyle(kind: .quiet))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("integrator").font(Theme.font(15)).foregroundColor(Theme.text)
                Text("webapp · Wants to push the queue fix")
                    .font(Theme.font(13)).foregroundColor(Theme.text2)
                MetaText("this-mac · ~/work/webapp · claude · window Work, tab 2 · attached 14:02")
            }
        }
        .padding(24)
        .frame(width: 600, alignment: .leading)
        .background(Theme.ground)
    }
}
