import SwiftUI
import UniformTypeIdentifiers

// MARK: - Tiles (the Agents screen, one window at a time)

/// A strip of window tabs, then that window's agents as tiles: three across
/// at the default window size, two rows in view, scrolling for more.
struct TilesScreen: View {
    let model: RosterModel
    @Binding var ui: MainUI
    var actions = RosterActions()
    /// The tile being dragged, by order key.
    @State private var dragging: String?
    /// The agent whose tile was clicked: its full card replaces the grid.
    @State private var detail: String?
    @State private var retiring: RosterEntry?

    init(model: RosterModel, ui: Binding<MainUI>, actions: RosterActions = RosterActions(), detail: String? = nil) {
        self.model = model
        self._ui = ui
        self.actions = actions
        self._detail = State(initialValue: detail)
    }

    private static let tileMinWidth: CGFloat = 360
    private static let gap: CGFloat = 16
    private static let padding: CGFloat = 20

    var body: some View {
        let windows = model.roster.tileWindows
        // With more than one window there is also "All": every window on one
        // page, a section each.
        let all = TileWindow(id: TileWindow.allId, name: "All", entries: windows.flatMap(\.entries))
        let tabs = windows.count > 1 ? [all] + windows : windows
        let window = tabs.first { $0.id == ui.tilesWindow } ?? windows.first
        let opened = detail.flatMap { id in all.entries.first { $0.id == id } }
        VStack(spacing: 0) {
            if let entry = opened {
                HStack(spacing: 8) {
                    Button { detail = nil } label: {
                        HStack(spacing: 8) {
                            LineIcon(kind: .back, size: 18)
                            Text("All tiles").font(Theme.font(14, .medium))
                        }
                        .foregroundColor(Theme.text2)
                        .frame(height: 32)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
                RoleCard(entry: entry, model: model, actions: actions, askRetire: { retiring = entry })
                    .id(entry.id)
            } else if let window {
                strip(tabs, current: window)
                grid(window.id == TileWindow.allId ? windows : [window])
            } else {
                VStack(spacing: 8) {
                    Text("No agents").font(Theme.font(20)).foregroundColor(Theme.text2)
                    Text("Sessions appear here when Claude Code, Codex or Cursor start one.")
                        .font(Theme.font(13)).foregroundColor(Theme.text3)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground)
        .overlay {
            if let entry = retiring {
                RetireDialog(alias: entry.alias ?? entry.name,
                             cancel: { retiring = nil },
                             confirm: { retiring = nil; detail = nil; actions.retire(entry) })
            }
        }
    }

    private func strip(_ tabs: [TileWindow], current: TileWindow) -> some View {
        HStack(spacing: 8) {
            ForEach(tabs) { tab in
                Button { ui.tilesWindow = tab.id } label: {
                    WindowTab(window: tab, selected: tab.id == current.id)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab.id == current.id ? .isSelected : [])
            }
            Spacer(minLength: 8)
            Text(current.summary)
                .font(Theme.font(13))
                .foregroundColor(Theme.text3)
                .lineLimit(1)
            ChipPicker(label: "Order", options: TileOrder.allCases, title: \.label, selection: $ui.tileOrder)
                .padding(.leading, 12)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    /// The tiles of one window, or of every window with a heading each.
    private func grid(_ sections: [TileWindow]) -> some View {
        let custom = ui.tileOrder == .custom
        return GeometryReader { geo in
            let columns = max(1, Int((geo.size.width - 2 * Self.padding + Self.gap) / (Self.tileMinWidth + Self.gap)))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Self.gap) {
                    ForEach(sections) { window in
                        let entries = window.ordered(ui.tileOrder, saved: ui.customOrders[window.id] ?? [])
                        // Rows are identified by window and position: the
                        // sections share one lazy stack, where two rows with
                        // the same id would leave the second one undrawn.
                        let rows = stride(from: 0, to: entries.count, by: columns).map { start in
                            TileRow(id: window.id + "#\(start)",
                                    entries: Array(entries[start..<min(start + columns, entries.count)]))
                        }
                        if sections.count > 1 {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(window.needsYou ? Theme.accent : Color.clear)
                                    .frame(width: 8, height: 8)
                                Text(window.name)
                                    .font(window.named ? Theme.mono(14, .medium) : Theme.font(14, .medium))
                                    .foregroundColor(Theme.text2)
                                Text(window.summary)
                                    .font(Theme.font(12))
                                    .foregroundColor(Theme.text3)
                                    .padding(.leading, 8)
                                Spacer(minLength: 0)
                            }
                            .frame(height: 28)
                            .padding(.top, window.id == sections.first?.id ? 0 : 8)
                        }
                        ForEach(rows) { row in
                            // A row is as tall as its tallest tile.
                            HStack(alignment: .top, spacing: Self.gap) {
                                ForEach(row.entries) { entry in
                                    tile(entry, in: window, custom: custom)
                                }
                                ForEach(0..<(columns - row.entries.count), id: \.self) { _ in
                                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(Self.padding)
            }
        }
    }

    @ViewBuilder
    private func tile(_ entry: RosterEntry, in window: TileWindow, custom: Bool) -> some View {
        let view = RoleTile(entry: entry, files: model.files[entry.id] ?? RoleFileContent(),
                            now: model.now, draggable: custom, actions: actions)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(dragging == entry.orderKey ? 0.5 : 1)
            .contentShape(Rectangle())
            .onTapGesture { detail = entry.id }
            .help("Open \(entry.name)")
        if custom {
            view
                .onDrag {
                    dragging = entry.orderKey
                    return NSItemProvider(object: entry.orderKey as NSString)
                }
                .onDrop(of: [UTType.text], delegate: TileDrop(
                    target: entry.orderKey, dragging: $dragging,
                    move: { key, target in move(key, onto: target, in: window) }))
        } else {
            view
        }
    }

    /// "My order" is saved per window id and starts from the tab order.
    private func move(_ key: String, onto target: String, in window: TileWindow) {
        let order = Roster.customOrder(saved: ui.customOrders[window.id] ?? [],
                                       current: window.entries.map(\.orderKey))
        let next = Roster.move(key, onto: target, in: order)
        guard next != order || ui.customOrders[window.id] == nil else { return }
        // Orders of windows that no longer exist go with them.
        var orders = ui.customOrders.filter { id, _ in model.roster.tileWindows.contains { $0.id == id } }
        orders[window.id] = next
        ui.customOrders = orders
    }
}

/// One row of the grid.
private struct TileRow: Identifiable {
    let id: String
    let entries: [RosterEntry]
}

/// A tile dragged over another takes its place.
private struct TileDrop: DropDelegate {
    let target: String
    @Binding var dragging: String?
    let move: (String, String) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        move(dragging, target)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

/// One tab of the strip: needs-you dot, the window's name, how many are in it.
private struct WindowTab: View {
    let window: TileWindow
    let selected: Bool

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(window.needsYou ? Theme.accent : Color.clear)
                .frame(width: 8, height: 8)
                .accessibilityLabel(window.needsYou ? "Someone here needs you" : "")
            Text(window.name)
                .font(window.named ? Theme.mono(14, .medium) : Theme.font(14, .medium))
            Text("\(window.entries.count)")
                .font(Theme.font(14))
                .opacity(0.75)
        }
        .foregroundColor(selected ? Theme.chipOnText : Theme.text2)
        .lineLimit(1)
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            .fill(selected ? Theme.chipOnFill : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            .strokeBorder(selected ? Color.clear : Theme.outline, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }
}

/// One agent as a tile: state, where it is, what it is doing, and for a
/// standing role the top of its ledger and its last log line.
struct RoleTile: View {
    let entry: RosterEntry
    var files = RoleFileContent()
    let now: Date
    var draggable = false
    var actions = RosterActions()

    private var needsYou: Bool { entry.state == .needsYou }
    /// Only standing roles keep a ledger.
    private var ledger: LedgerExcerpt? { entry.kind == .role ? files.ledger : nil }

    /// Where the tile's text came from.
    private var sourceNote: String {
        if entry.isEmpty {
            return ledger != nil ? "Ledger still readable from its folder" : "No ledger to show for this role"
        }
        if ledger != nil { return "Ledger, top section and last line" }
        if entry.kind == .role {
            return entry.folder == nil ? "No folder known. Pin a file to show a ledger."
                                       : "No LEDGER.md in this folder. Pin a file to show one."
        }
        switch entry.now?.source {
        case .recap?:      return "Claude Code recap. Workers keep no ledger."
        case .lastPrompt?: return entry.source == .codex ? "Codex keeps no recap, showing your last prompt"
                                                         : "No recap yet, showing your last prompt"
        case .now?:        return needsYou ? "What it is waiting for" : "Its own live status"
        case .noSession?, nil: return "Nothing to show yet"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if draggable { GripIcon() }
                StateDot(state: entry.state, size: 10)
                Text(entry.name)
                    .font(Theme.font(17, .medium))
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 24)
                Text(entry.stateWord)
                    .font(Theme.font(12, .medium))
                    .foregroundColor(entry.state.wordColor)
                    .fixedSize()
                if let duration = entry.durationText(at: now) {
                    Text(duration)
                        .font(Theme.font(12).monospacedDigit())
                        .foregroundColor(Theme.text3)
                        .fixedSize()
                }
            }
            Text([entry.folderDisplay, entry.kindWord].compactMap { $0 }.joined(separator: " · "))
                .font(Theme.mono(12))
                .foregroundColor(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)

            if let text = entry.now {
                VStack(alignment: .leading, spacing: 4) {
                    SectionLabel(text.label, size: 11)
                    Text(text.text)
                        .font(Theme.font(15))
                        .foregroundColor(Theme.text)
                        .lineHeight(22, size: 15)
                        .lineLimit(5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let command = entry.command {
                Text(command)
                    .font(Theme.mono(13))
                    .foregroundColor(Theme.text)
                    .lineHeight(20, size: 13)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous).fill(Theme.ground))
            }

            if let ledger, !(ledger.sectionLines.isEmpty && ledger.lastLines.isEmpty) {
                VStack(alignment: .leading, spacing: 4) {
                    Rectangle().fill(Theme.hairline).frame(height: 1).padding(.bottom, 6)
                    SectionLabel((ledger.sectionTitle ?? "Ledger").uppercased(), size: 11)
                    ForEach(Array(ledger.sectionLines.prefix(2).enumerated()), id: \.offset) { _, line in
                        Text(inlineMarkdown(line))
                            .font(Theme.font(13))
                            .foregroundColor(Theme.text)
                            .lineLimit(1)
                            .frame(height: 20)
                    }
                    if let last = ledger.lastLines.last {
                        Text(last)
                            .font(Theme.font(13))
                            .foregroundColor(Theme.text2)
                            .lineLimit(1)
                            .frame(height: 20)
                            .padding(.top, 4)
                    }
                }
            }

            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Text(sourceNote)
                    .font(Theme.font(12))
                    .foregroundColor(Theme.text3)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !entry.isEmpty {
                    Button("Go to its tab") { actions.goToTab(entry) }
                        .buttonStyle(PillButtonStyle(kind: needsYou ? .filled : .outline, padding: 14))
                }
            }
            .frame(minHeight: 32)
        }
        .padding(16)
        .frame(minHeight: 336, alignment: .top)
        .background(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous).fill(Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
            .strokeBorder(needsYou ? Theme.accent : Color.clear, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
        .onAppear { if entry.kind == .role { actions.filesVisible(entry, true) } }
        .onDisappear { if entry.kind == .role { actions.filesVisible(entry, false) } }
        .onChange(of: [entry.folder, entry.pinnedLedger]) { _ in
            if entry.kind == .role { actions.filesVisible(entry, true) }
        }
        .contextMenu {
            if entry.sessionId != nil {
                Button("Go to its tab") { actions.goToTab(entry) }
                Divider()
                Button("Dismiss session") { actions.dismiss(entry) }
                Button("Copy session ID") { actions.copySessionId(entry) }
            }
        }
    }
}
