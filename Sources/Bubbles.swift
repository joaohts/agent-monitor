import SwiftUI
import AppKit
import Combine

// MARK: - Floating bubbles overlay placement

enum BubbleCorner: String, CaseIterable, Identifiable {
    case topLeft, topRight, bottomLeft, bottomRight

    var id: Self { self }

    var label: String {
        switch self {
        case .topLeft:     return "Top left"
        case .topRight:    return "Top right"
        case .bottomLeft:  return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }

    var horizontalAlignment: HorizontalAlignment {
        switch self {
        case .topLeft, .bottomLeft:   return .leading
        case .topRight, .bottomRight: return .trailing
        }
    }

    var isLeading: Bool { self == .topLeft || self == .bottomLeft }
    var isTop: Bool { self == .topLeft || self == .topRight }
}

/// The size the pills are drawn at when the owner never moved the slider.
/// 1.0 is the mockup's size (34 pt pills).
let defaultBubbleScale = 1.0

// MARK: - Pills

/// What the pills can ask for. Fixtures and snapshots leave every action empty.
struct BubbleActions {
    var activate: (BubblePill) -> Void = { _ in }
    var nameAgent: (AgentPill) -> Void = { _ in }
    /// Window id, its current name (nil when unnamed), who is in it.
    var nameWindow: (String, String?, [String]) -> Void = { _, _, _ in }
    var removeWindowName: (String) -> Void = { _ in }
    var hideUntilRuns: (String) -> Void = { _ in }
}

/// The small numbered circle at the left of a pill: the ⌥ number.
private struct NumberCircle: View {
    let number: Int?
    let dimmed: Bool
    let s: CGFloat

    var body: some View {
        ZStack {
            Circle().strokeBorder(dimmed ? Theme.hairlineFloating : Theme.outline, lineWidth: 1)
            if let number {
                Text("\(number)")
                    .font(Theme.mono(12 * s))
                    .foregroundColor(dimmed ? Theme.text3 : Theme.text2)
            }
        }
        .frame(width: 22 * s, height: 22 * s)
    }
}

/// Pill fills. A step lighter than the card colour used for menus and
/// popovers: the pills float over terminals, where the card colour read as too
/// dark; this sits between it and the old translucent grey.
private enum PillFill {
    static let normal = Color(hex: 0x38383F)
    static let dimmed = Color(hex: 0x29292E)
}

/// The capsule every pill sits in: pill fill, hairline outline, shadow.
/// A dimmed pill is flatter (darker fill, no shadow); a needs-you pill
/// has the accent outline.
private struct PillChrome: ViewModifier {
    let dimmed: Bool
    let accent: Bool
    let hovering: Bool

    private var outline: Color {
        if accent { return Theme.accent }
        if dimmed { return Theme.hairline }
        return hovering ? Theme.outline : Theme.hairlineFloating
    }

    func body(content: Content) -> some View {
        content
            .background(Capsule().fill(dimmed ? PillFill.dimmed : PillFill.normal))
            .overlay(Capsule().strokeBorder(outline, lineWidth: 1))
            .shadow(color: .black.opacity(dimmed ? 0 : 0.5), radius: dimmed ? 0 : 9, x: 0, y: dimmed ? 0 : 6)
            .contentShape(Capsule())
    }
}

/// The small comms mark on a pill: radio waves when the session is open on
/// comms and receiving, the same crossed out when it is on comms but nothing
/// is receiving for it, nothing when it is not on comms.
private struct CommsMarkView: View {
    let mark: CommsMark
    let dimmed: Bool
    let s: CGFloat

    var body: some View {
        if mark != .none {
            Image(systemName: mark == .listening
                  ? "dot.radiowaves.left.and.right"
                  : "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 10 * s, weight: .medium))
                .foregroundColor(Theme.text3)
                .opacity(dimmed ? 0.6 : (mark == .listening ? 1 : 0.8))
                .accessibilityLabel(mark == .listening ? "Comms open" : "On comms, not receiving")
        }
    }
}

/// How many of an agent's subagents are working: a small outlined count.
private struct SubagentCount: View {
    let count: Int
    let s: CGFloat

    var body: some View {
        if count > 0 {
            HStack(spacing: 3 * s) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 9 * s, weight: .semibold))
                Text("\(count)")
                    .font(Theme.mono(11 * s))
            }
            .foregroundColor(Theme.text2)
            .padding(.horizontal, 6 * s)
            .frame(height: 18 * s)
            .overlay(Capsule().strokeBorder(DisplayState.running.color.opacity(0.7), lineWidth: 1))
            .fixedSize()
            .accessibilityLabel(count == 1 ? "1 subagent working" : "\(count) subagents working")
        }
    }
}

/// A named window folded into one pill: number, name, one dot per agent.
struct WindowPillView: View {
    let pill: WindowPill
    var number: Int? = nil
    var scale: CGFloat = 1
    var hovering = false

    var body: some View {
        let s = scale
        HStack(spacing: 10 * s) {
            NumberCircle(number: number, dimmed: pill.dimmed, s: s)
            Text(pill.name)
                .font(Theme.font(14 * s, .medium))
                .foregroundColor(pill.dimmed ? Theme.text3 : Theme.text)
                .lineLimit(1)
                .frame(maxWidth: 220 * s, alignment: .leading)
                .fixedSize()
            HStack(spacing: 4 * s) {
                ForEach(pill.dots) { dot in
                    StateDot(state: dot.state, size: 8 * s)
                }
            }
            CommsMarkView(mark: pill.comms, dimmed: pill.dimmed, s: s)
        }
        .padding(.leading, 6 * s)
        .padding(.trailing, 14 * s)
        .frame(height: 34 * s)
        .modifier(PillChrome(dimmed: pill.dimmed, accent: false, hovering: hovering))
    }
}

/// An agent shown by name: state dot, name, " · Window", duration. A pill that
/// needs the owner is taller, with what it wants on a second line.
struct AgentPillView: View {
    let pill: AgentPill
    var number: Int? = nil
    var scale: CGFloat = 1
    var now: Date = Date()
    var hovering = false

    private var needsYou: Bool { pill.state == .needsYou }

    private var nameLine: Text {
        let nameColor: Color = pill.dimmed ? Theme.text3 : (pill.nameIsFolder ? Theme.text2 : Theme.text)
        // The pill sits right above its window's pill: no need to repeat
        // the window's name on it.
        return Text(pill.name)
            .font(Theme.font(14 * scale, .medium))
            .foregroundColor(nameColor)
    }

    var body: some View {
        let s = scale
        HStack(spacing: 10 * s) {
            NumberCircle(number: number, dimmed: pill.dimmed, s: s)
            StateDot(state: pill.state, size: 10 * s)
            if needsYou {
                VStack(alignment: .leading, spacing: 0) {
                    nameLine
                        .lineLimit(1)
                        .frame(height: 18 * s)
                    if let detail = pill.detail {
                        Text(detail)
                            .font(Theme.font(12 * s))
                            .foregroundColor(Theme.accentSoft)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(height: 16 * s)
                    }
                }
                .frame(maxWidth: 280 * s, alignment: .leading)
                .fixedSize()
            } else {
                nameLine
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 260 * s, alignment: .leading)
                    .fixedSize()
            }
            SubagentCount(count: pill.subagents, s: s)
            CommsMarkView(mark: pill.comms, dimmed: pill.dimmed, s: s)
            if let duration = pill.durationText(at: now) {
                SteadyDigits(text: duration, size: 12 * s, color: Theme.text3)
            }
        }
        .padding(.leading, 6 * s)
        .padding(.trailing, 14 * s)
        .frame(height: (needsYou ? 48 : 34) * s)
        .modifier(PillChrome(dimmed: pill.dimmed, accent: needsYou, hovering: hovering))
    }
}

/// One pill with its number: click, hover and right-click menu.
private struct PillRow: View {
    let pill: BubblePill
    let number: Int?
    let scale: CGFloat
    let now: Date
    let actions: BubbleActions
    @State private var hovering = false

    var body: some View {
        Group {
            switch pill {
            case .window(let w):
                WindowPillView(pill: w, number: number, scale: scale, hovering: hovering)
                    .contextMenu {
                        Button("Rename this window…") { actions.nameWindow(w.windowId, w.name, w.memberNames) }
                        Button("Remove the name") { actions.removeWindowName(w.windowId) }
                    }
                    .help(number.map { "Go to this window (⌥\($0))" } ?? "Go to this window")
            case .agent(let a):
                AgentPillView(pill: a, number: number, scale: scale, now: now, hovering: hovering)
                    .contextMenu {
                        Button("Go to its tab") { actions.activate(pill) }
                        Button("Name this agent…") { actions.nameAgent(a) }
                        if let windowId = a.windowId {
                            Button(a.windowName == nil ? "Name this window…" : "Rename this window…") {
                                actions.nameWindow(windowId, a.windowName, a.windowMemberNames)
                            }
                        }
                        Divider()
                        Button("Hide until it runs again") { actions.hideUntilRuns(a.agentId) }
                    }
                    .help(a.help(number: number))
            }
        }
        .onTapGesture { actions.activate(pill) }
        .onHover { hovering = $0 }
    }
}

/// The stack of pills, top to bottom. The first nine carry their ⌥ number.
/// Pure: everything it shows comes in as values.
struct PillStack: View {
    let pills: [BubblePill]
    var alignment: HorizontalAlignment = .trailing
    var scale: CGFloat = 1
    var now: Date = Date()
    var actions = BubbleActions()

    var body: some View {
        VStack(alignment: alignment, spacing: 8 * scale) {
            ForEach(Array(pills.enumerated()), id: \.element.id) { index, pill in
                PillRow(pill: pill, number: index < 9 ? index + 1 : nil,
                        scale: scale, now: now, actions: actions)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: pills.map(\.id))
    }
}

// MARK: - Naming card

/// The small card that names a window or an agent: label, monospaced field
/// with the accent outline, an optional hint line, Cancel and Save.
struct NameCard: View {
    let title: String
    var hint: String? = nil
    let initial: String
    /// Draws the field as plain text, for snapshots (an AppKit text field
    /// cannot be drawn offscreen by `ImageRenderer`).
    var staticField = false
    /// False inside a system popover, which brings its own background.
    var chrome = true
    var onCancel: () -> Void = {}
    var onSave: (String) -> Void = { _ in }

    @State private var draft: String
    @FocusState private var focused: Bool

    init(title: String, hint: String? = nil, initial: String, staticField: Bool = false, chrome: Bool = true,
         onCancel: @escaping () -> Void = {}, onSave: @escaping (String) -> Void = { _ in }) {
        self.title = title
        self.hint = hint
        self.initial = initial
        self.staticField = staticField
        self.chrome = chrome
        self.onCancel = onCancel
        self.onSave = onSave
        _draft = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(Theme.font(13, .medium))
                .foregroundColor(Theme.text)
                .frame(height: 18)
            field
                .font(Theme.mono(14))
                .foregroundColor(Theme.text)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous).fill(Theme.ground))
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                    .strokeBorder(Theme.accent, lineWidth: 1))
            if let hint {
                Text(hint)
                    .font(Theme.font(12))
                    .foregroundColor(Theme.text3)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel", action: onCancel)
                    .buttonStyle(PillButtonStyle(kind: .quiet))
                Button("Save") { onSave(draft) }
                    .buttonStyle(PillButtonStyle(kind: .filled))
            }
        }
        .padding(14)
        .frame(width: 300)
        .background(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
            .fill(chrome ? Theme.card : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
            .strokeBorder(chrome ? Theme.hairlineFloating : Color.clear, lineWidth: 1))
        .shadow(color: .black.opacity(chrome ? 0.6 : 0), radius: 16, x: 0, y: 12)
    }

    @ViewBuilder
    private var field: some View {
        if staticField {
            Text(draft)
        } else {
            TextField("", text: $draft)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { onSave(draft) }
                .onExitCommand(perform: onCancel)
                .onAppear { focused = true }
        }
    }
}

// MARK: - Live overlay

/// What the overlay draws. The controller copies the pills in only when they
/// differ, so the overlay redraws on real changes and on the shared tick —
/// not on every unrelated change of the store.
@MainActor
final class BubbleModel: ObservableObject {
    @Published var pills: [BubblePill] = []
    @Published var corner: BubbleCorner = .topRight
    /// The time the pills' durations are drawn for; follows `DurationClock`.
    @Published var now = Date()
}

/// The one timer behind every duration on screen: the bubbles' and the main
/// window's lists. Each asks for the pace it needs right now (a second while
/// it shows seconds, a minute otherwise, nothing while hidden) and the clock
/// ticks at the fastest pace anyone asked for, or not at all.
@MainActor
final class DurationClock: ObservableObject {
    static let shared = DurationClock()

    @Published private(set) var now = Date()
    private var wants: [String: TimeInterval] = [:]
    private var timer: Timer?
    private var interval: TimeInterval = 0

    /// `interval` 0 means "nothing of mine is on screen".
    func want(_ interval: TimeInterval, for client: String) {
        let next: TimeInterval? = interval > 0 ? interval : nil
        guard wants[client] != next else { return }
        wants[client] = next
        reschedule()
    }

    /// Brings `now` up to date outside a tick (something just came on screen).
    func refresh() { now = Date() }

    /// What `client` last asked for; 0 when it asked for nothing.
    func pace(for client: String) -> TimeInterval { wants[client] ?? 0 }

    private func reschedule() {
        let fastest = DurationPace.clock(wants: Array(wants.values))
        guard fastest != interval else { return }
        interval = fastest
        timer?.invalidate()
        timer = nil
        guard fastest > 0 else { return }
        let t = Timer(timeInterval: fastest, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.now = Date() }
        }
        t.tolerance = fastest == 1 ? 0.1 : 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}

private struct BubbleStackSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

/// Room around the pills inside the panel: the margin to the screen corner
/// and space for the shadows (which fall downward).
enum BubbleInsets {
    static let horizontal: CGFloat = 16
    static let top: CGFloat = 16
    static let bottom: CGFloat = 24
}

/// Root view of the overlay panel.
struct BubblesOverlay: View {
    @ObservedObject var model: BubbleModel
    let actions: BubbleActions
    /// Reports the size the stack wants, insets included, so the panel can be
    /// sized to it.
    let onSize: (CGSize) -> Void
    @AppStorage("agentMonitor.bubbleScale") private var bubbleScale = defaultBubbleScale

    var body: some View {
        PillStack(pills: model.pills, alignment: model.corner.horizontalAlignment,
                  scale: CGFloat(bubbleScale), now: model.now, actions: actions)
            .padding(.horizontal, BubbleInsets.horizontal)
            .padding(.top, BubbleInsets.top)
            .padding(.bottom, BubbleInsets.bottom)
            .fixedSize()
            .background(GeometryReader { geo in
                Color.clear.preference(key: BubbleStackSizeKey.self, value: geo.size)
            })
            // If the stack is taller than the screen the panel is clamped to
            // it; keep pill 1 in view and let the tail clip.
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: model.corner.isLeading ? .topLeading : .topTrailing)
            .onPreferenceChange(BubbleStackSizeKey.self) { onSize($0) }
            .environment(\.colorScheme, .dark)
    }
}

/// The overlay panel: floats over other apps (including their fullscreen
/// Spaces) without taking focus. It is only as large as the pills.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The naming card's panel. It takes keyboard focus without activating the
/// app, so the terminal underneath stays the active application.
final class NamePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Owns the overlay: the panel sized to the pill stack in its corner, the
/// rule that hides it while the main window has focus, the shared duration
/// timer, and the naming card.
@MainActor
final class BubblesController {
    private let store: AgentStore
    private weak var mainWindow: NSWindow?
    private let model = BubbleModel()
    private let panel: OverlayPanel
    private var hosting: NSView?
    private var namePanel: NamePanel?
    private var contentSize: CGSize = .zero
    private let clock = DurationClock.shared
    private var timerInterval: TimeInterval = 0
    private var refreshPending = false
    private var cancellables: Set<AnyCancellable> = []
    private var nameObserver: NSObjectProtocol?

    private static let nameCardPadding: CGFloat = 28

    init(store: AgentStore, mainWindow: NSWindow) {
        self.store = store
        self.mainWindow = mainWindow

        panel = OverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver         // float above fullscreen apps
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)

        var actions = BubbleActions()
        actions.activate = { [weak self] pill in self?.store.focus(pill: pill) }
        actions.nameAgent = { [weak self] pill in self?.nameAgent(pill) }
        actions.nameWindow = { [weak self] id, name, members in self?.nameWindow(id, current: name, members: members) }
        actions.removeWindowName = { [weak self] id in self?.store.removeWindowName(for: id) }
        actions.hideUntilRuns = { [weak self] id in self?.store.hideUntilRuns(id) }

        let hosting = NSHostingView(rootView: BubblesOverlay(
            model: model, actions: actions,
            onSize: { [weak self] size in
                Task { @MainActor [weak self] in self?.contentSizeChanged(size) }
            }))
        // The controller sizes the panel (see `layoutPanel`). Left on, the
        // hosting view's own minimum size for the window lags a layout pass
        // behind the stack, and a panel asked to shrink in that gap is
        // clamped to the old, taller size and stays there.
        hosting.sizingOptions = [.intrinsicContentSize]
        panel.contentView = hosting
        self.hosting = hosting

        // Any change of the store may change the pills; coalesce to one pass.
        store.objectWillChange
            .sink { [weak self] _ in self?.scheduleRefresh() }
            .store(in: &cancellables)

        // The rule "hidden while the app's window is key and the app is
        // active" depends on these four moments. A different display layout
        // can move or remove the chosen screen.
        let center = NotificationCenter.default
        let moments: [(Notification.Name, AnyObject?)] = [
            (NSApplication.didBecomeActiveNotification, nil),
            (NSApplication.didResignActiveNotification, nil),
            (NSWindow.didBecomeKeyNotification, mainWindow),
            (NSWindow.didResignKeyNotification, mainWindow),
            (NSApplication.didChangeScreenParametersNotification, nil),
            // Display asleep or screen locked: the pills are up but unseen.
            (NSWindow.didChangeOcclusionStateNotification, panel),
        ]
        // The hosting view can resize the panel to its content on its own,
        // keeping the origin. Whatever resized it, put it back in its corner.
        center.publisher(for: NSWindow.didResizeNotification, object: panel)
            .sink { [weak self] _ in self?.repinPanel() }
            .store(in: &cancellables)
        for (name, object) in moments {
            center.publisher(for: name, object: object)
                .sink { [weak self] _ in self?.scheduleRefresh() }
                .store(in: &cancellables)
        }
        clock.$now.dropFirst()
            .sink { [weak self] date in self?.clockTicked(date) }
            .store(in: &cancellables)
        refresh()
    }

    private func scheduleRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshPending = false
            self.refresh()
        }
    }

    /// Brings the overlay in line with the store: pills, corner, position,
    /// visibility and how often the clock needs to tick.
    private func refresh() {
        let pills = store.bubblePills
        if pills != model.pills { model.pills = pills }
        if model.corner != store.bubbleCorner { model.corner = store.bubbleCorner }

        // Bubbles are gone while the Agent Monitor window has focus: the
        // window already shows everyone. They return when it loses focus.
        let appWindowFocused = NSApp.isActive && (mainWindow?.isKeyWindow ?? false)
        let show = store.bubblesVisible && !pills.isEmpty && !appWindowFocused
        if show {
            if !panel.isVisible {
                // The pills may have changed while the panel was away.
                model.now = Date()
                fitPanel()
                panel.orderFrontRegardless()
            } else {
                fitPanel()
            }
            // The stack may not have taken the new pills yet: measure again
            // once it has, and once the pills' animation is over.
            fitPanelSoon()
        } else if panel.isVisible {
            panel.orderOut(nil)
        }
        updateTimer(visible: show, pills: pills)
    }

    // Durations follow the shared clock: each second only while a pill shown
    // is running, each minute while the only durations are waits, and not at
    // all while hidden or while no pill shows a duration (see `DurationPace`).
    private func updateTimer(visible: Bool, pills: [BubblePill]) {
        let pace = DurationPace.bubbles(
            shown: visible, onScreen: panel.occlusionState.contains(.visible), pills: pills)
        guard pace != timerInterval else { return }
        timerInterval = pace
        // The clock may have been standing still: draw for this moment.
        if pace > 0 { model.now = Date() }
        clock.want(pace, for: "bubbles")
    }

    /// A tick of the shared clock. The main window may have asked for a
    /// faster pace than the pills need; take only the ticks that are theirs.
    private func clockTicked(_ date: Date) {
        guard DurationPace.takes(tick: date, shown: model.now, pace: timerInterval) else { return }
        model.now = date
        // A clock that gains a digit widens its pill.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.fitPanel()
        }
    }

    /// Keeps the panel's current size and moves it into its corner.
    private func repinPanel() {
        guard !gliding, let origin = cornerOrigin(for: panel.frame.size) else { return }
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    private var lastPlacement: String?
    private var gliding = false

    /// The stack reported a size (a change of the pills, of the size slider,
    /// of a clock's width). The report is a cue to measure, not the measure:
    /// it does not come for every change.
    private func contentSizeChanged(_ size: CGSize) {
        if panel.isVisible { fitPanel() }
    }

    /// Measures the pill stack and brings the panel to that size, in its
    /// corner. Does nothing when it already fits.
    private func fitPanel() {
        if let fitting = hosting?.fittingSize, fitting.width > 0, fitting.height > 0 {
            contentSize = fitting
        }
        layoutPanel()
    }

    private func fitPanelSoon() {
        for delay in [0.0, 0.35] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.panel.isVisible else { return }
                self.fitPanel()
            }
        }
    }

    // The display the overlay lives on: the chosen screen (by localized
    // name), falling back to the main screen if unset or unplugged.
    private func targetScreen() -> NSScreen? {
        let chosen = store.bubbleDisplay
        if !chosen.isEmpty,
           let screen = NSScreen.screens.first(where: { $0.localizedName == chosen }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    /// Where the panel's origin belongs for its corner, given its size.
    private func cornerOrigin(for size: NSSize) -> NSPoint? {
        guard let visible = targetScreen()?.visibleFrame else { return nil }
        let corner = store.bubbleCorner
        return NSPoint(x: corner.isLeading ? visible.minX : visible.maxX - size.width,
                       y: corner.isTop ? visible.maxY - size.height : visible.minY)
    }

    /// Sizes the panel to the pill stack and pins it in its corner. The size
    /// is the one `fitPanel` measured. (Sized by the hosting view, the
    /// panel only ever grew: it kept the height of the tallest stack it had
    /// held, and in a bottom corner the pills hung above the corner by the
    /// height of the pills that had gone.) A change of corner or display
    /// glides; everything else (first placement, placement while hidden, a
    /// size change) is immediate.
    private func layoutPanel() {
        var size = panel.frame.size
        if contentSize.width > 0, contentSize.height > 0 {
            size = NSSize(width: ceil(contentSize.width), height: ceil(contentSize.height))
            // Taller than the screen: the panel is clamped to it and the
            // tail of the stack clips.
            if let visible = targetScreen()?.visibleFrame {
                size.width = min(size.width, visible.width)
                size.height = min(size.height, visible.height)
            }
        }
        guard size.width > 10, size.height > 10, let origin = cornerOrigin(for: size) else { return }
        let placement = "\(store.bubbleCorner.rawValue)|\(store.bubbleDisplay)"
        let moved = lastPlacement != nil && lastPlacement != placement
        lastPlacement = placement
        if moved, panel.isVisible {
            if panel.frame.size != size { panel.setContentSize(size) }
            glide()
        } else if gliding {
            // The glide recomputes its destination from the panel's size.
            if panel.frame.size != size { panel.setContentSize(size) }
        } else if panel.frame.size != size || panel.frame.origin != origin {
            // Size and corner in one step, so a shrinking stack does not
            // show for a frame at its old place.
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
        }
    }

    private var glideTimer: Timer?

    /// Moves the panel across the screen to its corner over about a third of
    /// a second, eased. Driven by hand: the window animator does not move a
    /// borderless non-activating panel. The destination is recomputed on every
    /// frame, so a size change on the way still lands in the corner.
    private func glide() {
        glideTimer?.invalidate()
        gliding = true
        let start = panel.frame.origin
        let began = CACurrentMediaTime()
        let duration = 0.32
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.gliding else { return }
                let p = min(1, (CACurrentMediaTime() - began) / duration)
                let e = p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2
                guard let end = self.cornerOrigin(for: self.panel.frame.size) else { return }
                self.panel.setFrameOrigin(NSPoint(x: start.x + (end.x - start.x) * e,
                                                  y: start.y + (end.y - start.y) * e))
                if p >= 1 {
                    self.glideTimer?.invalidate()
                    self.glideTimer = nil
                    self.gliding = false
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        glideTimer = timer
    }

    // MARK: Naming

    private func nameWindow(_ windowId: String, current: String?, members: [String]) {
        // Naming is about the window as it is now, not as last listed.
        store.refreshGhosttyWindows()
        let hint = members.isEmpty ? nil : "In it now: " + members.joined(separator: ", ")
        showNameCard(title: "Name this window", hint: hint, initial: current ?? "") { [weak self] name in
            self?.store.setWindowName(name, for: windowId)
        }
    }

    private func nameAgent(_ pill: AgentPill) {
        guard let agent = store.agents.first(where: { $0.id == pill.agentId }) else { return }
        // A comms alias or a /name set inside the session is shown instead of
        // the name given here; say so rather than let the save look ignored.
        let given = store.customName(for: agent.id)
        let shown = store.displayName(for: agent)
        let hint = (shown != nil && shown != given)
            ? "Shown as \(shown!) while it has a comms alias or a /name."
            : nil
        showNameCard(title: "Name this agent", hint: hint, initial: given ?? "") { [weak self] name in
            self?.store.setCustomName(name, for: pill.agentId)
        }
    }

    private func showNameCard(title: String, hint: String?, initial: String, save: @escaping (String) -> Void) {
        closeNameCard()
        let card = NameCard(
            title: title, hint: hint, initial: initial,
            onCancel: { [weak self] in self?.closeNameCard() },
            onSave: { [weak self] name in save(name); self?.closeNameCard() })
        let hosting = NSHostingView(rootView: card
            .padding(Self.nameCardPadding)
            .environment(\.colorScheme, .dark))
        let size = hosting.fittingSize
        let p = NamePanel(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = panel.level
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.appearance = NSAppearance(named: .darkAqua)
        p.contentView = hosting
        p.setFrame(nameCardFrame(size: size), display: false)
        namePanel = p
        // Clicking anywhere else dismisses it, like a popover.
        nameObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: p, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.closeNameCard() }
        }
        p.makeKeyAndOrderFront(nil)
    }

    private func closeNameCard() {
        if let nameObserver { NotificationCenter.default.removeObserver(nameObserver) }
        nameObserver = nil
        namePanel?.orderOut(nil)
        namePanel = nil
    }

    /// Beside the bubbles: under the stack in a top corner, over it in a
    /// bottom corner, lined up with the pills' outer edge.
    private func nameCardFrame(size: CGSize) -> NSRect {
        let pad = Self.nameCardPadding
        let anchor = panel.frame
        let corner = store.bubbleCorner
        let screen = targetScreen()?.visibleFrame ?? anchor
        var x = corner.isLeading
            ? anchor.minX + BubbleInsets.horizontal - pad
            : anchor.maxX - BubbleInsets.horizontal + pad - size.width
        var y = corner.isTop
            ? anchor.minY + BubbleInsets.bottom - 8 + pad - size.height
            : anchor.maxY - BubbleInsets.top + 8 - pad
        x = min(max(x, screen.minX - pad), screen.maxX + pad - size.width)
        y = min(max(y, screen.minY - pad), screen.maxY + pad - size.height)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }
}
