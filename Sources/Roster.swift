import SwiftUI

// MARK: - Roster (the Agents screen, list view)

/// Everything the Agents screen draws, as plain values: the live store fills
/// it in `ContentView`, snapshot mode fills it from fixtures.
struct RosterModel {
    var roster = Roster()
    /// What the cards and tiles on screen read from their role's files, by
    /// roster entry id.
    var files: [String: RoleFileContent] = [:]
    var machine = ""
    /// The time every duration is drawn for.
    var now = Date()
    /// Draws text fields as plain text, for snapshots.
    var staticFields = false
}

/// What the Agents screen can ask for. Fixtures and snapshots leave every
/// action empty.
struct RosterActions {
    var goToTab: (RosterEntry) -> Void = { _ in }
    /// New name (empty removes it), window id.
    var nameWindow: (String, String) -> Void = { _, _ in }
    /// Re-list Ghostty's windows before naming one.
    var refreshWindows: () -> Void = {}
    var openFile: (String) -> Void = { _ in }
    var chooseLedger: (RosterEntry) -> Void = { _ in }
    var useDefaultLedger: (RosterEntry) -> Void = { _ in }
    var retire: (RosterEntry) -> Void = { _ in }
    /// A card or tile showing this entry's files came on screen, or left it.
    var filesVisible: (RosterEntry, Bool) -> Void = { _, _ in }
    var dismiss: (RosterEntry) -> Void = { _ in }
    var nameAgent: (String?, RosterEntry) -> Void = { _, _ in }
    var copySessionId: (RosterEntry) -> Void = { _ in }
}

/// A window heading turned into a name field.
struct WindowNaming: Equatable {
    var windowId: String
    var draft: String
}

/// The list on the left, the selected line's card on the right.
struct RosterScreen: View {
    let model: RosterModel
    let grouping: RosterGrouping
    var actions = RosterActions()

    @State private var selection: String?
    @State private var naming: WindowNaming?
    /// The name just given, for the confirmation bar.
    @State private var named: String?
    @State private var namedToken = 0
    @State private var expanded: Set<String> = []
    @State private var retiring: RosterEntry?

    /// The `initial…` values put the screen in a given state for a snapshot.
    init(model: RosterModel, grouping: RosterGrouping = .window, actions: RosterActions = RosterActions(),
         initialSelection: String? = nil, initialNaming: WindowNaming? = nil, initialNamed: String? = nil,
         initialRetiring: String? = nil) {
        self.model = model
        self.grouping = grouping
        self.actions = actions
        _selection = State(initialValue: initialSelection)
        _naming = State(initialValue: initialNaming)
        _named = State(initialValue: initialNamed)
        _retiring = State(initialValue: model.roster.entry(initialRetiring))
    }

    private var selected: RosterEntry? {
        model.roster.entry(selection) ?? model.roster.entry(model.roster.defaultSelection)
    }

    var body: some View {
        Group {
            if model.roster.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    RosterList(model: model, grouping: grouping, actions: actions,
                               selected: selected?.id, select: { selection = $0 },
                               naming: $naming, named: named, expanded: $expanded,
                               saveName: saveName)
                        .frame(width: RosterList.width)
                    Rectangle().fill(Theme.hairline).frame(width: 1)
                    if let entry = selected {
                        RoleCard(entry: entry, model: model, actions: actions,
                                 askRetire: { retiring = entry })
                            .id(entry.id)
                    } else {
                        Color.clear
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground)
        .overlay {
            if let entry = retiring {
                RetireDialog(alias: entry.alias ?? entry.name,
                             cancel: { retiring = nil },
                             confirm: { retiring = nil; actions.retire(entry) })
            }
        }
    }

    private func saveName(_ name: String, _ windowId: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        actions.nameWindow(trimmed, windowId)
        naming = nil
        guard !trimmed.isEmpty else { return }
        named = trimmed
        namedToken += 1
        let token = namedToken
        // The bar goes away by itself; a later naming keeps its own bar.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if namedToken == token { named = nil }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text("No agents")
                .font(Theme.font(20))
                .foregroundColor(Theme.text2)
            Text("Sessions appear here when Claude Code, Codex or Cursor start one.")
                .font(Theme.font(13))
                .foregroundColor(Theme.text3)
        }
    }
}

// MARK: The list

struct RosterList: View {
    static let width: CGFloat = 400

    let model: RosterModel
    let grouping: RosterGrouping
    var actions = RosterActions()
    let selected: String?
    var select: (String) -> Void = { _ in }
    @Binding var naming: WindowNaming?
    let named: String?
    @Binding var expanded: Set<String>
    var saveName: (String, String) -> Void = { _, _ in }

    private var groups: [RosterGroup] { model.roster.groups(by: grouping) }

    var body: some View {
        let groups = self.groups
        let unnamed = groups.filter { if case .unnamedWindow = $0.kind { return true } else { return false } }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let banner = model.roster.needsYouBanner {
                    NeedsYouBanner(text: banner)
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 12)
                }
                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                    if case .unnamedWindow = group.kind {
                        unnamedBlock(group, all: unnamed)
                    } else {
                        namedGroup(group)
                            .padding(.top, index == 0 ? 0 : 8)
                    }
                }
            }
            .padding(.top, 12)
            .padding(.bottom, named == nil ? 24 : 76)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(alignment: .bottom) {
            if let named {
                ConfirmationBar(text: "Named. This window is now \(named).")
                    .padding(16)
            }
        }
    }

    // A named window, a state, a folder, or the sessions with no window.
    @ViewBuilder
    private func namedGroup(_ group: RosterGroup) -> some View {
        if let windowId = group.windowId, naming?.windowId == windowId {
            nameField(windowId: windowId)
        } else {
            GroupHeading(title: group.title, mono: grouping != .state && group.kind != .noWindow,
                         count: group.countText,
                         rename: group.windowId.map { id in { beginNaming(id, current: group.title) } })
        }
        rows(group)
    }

    // One block of "Other windows": its lines and "Name this window".
    @ViewBuilder
    private func unnamedBlock(_ group: RosterGroup, all: [RosterGroup]) -> some View {
        let isFirst = all.first?.id == group.id
        let isNaming = naming?.windowId == group.windowId
        if isFirst, !(isNaming && all.count == 1) {
            GroupHeading(title: "Other windows", mono: false,
                         count: all.count == 1 ? "1 window" : "\(all.count) windows", rename: nil)
                .padding(.top, 8)
        } else if !isFirst {
            Rectangle().fill(Theme.hairline).frame(height: 1)
                .padding(.leading, 20).padding(.trailing, 16).padding(.vertical, 8)
        }
        if isNaming, let windowId = group.windowId {
            nameField(windowId: windowId)
                .padding(.top, all.count == 1 ? 8 : 0)
        }
        rows(group)
        if !isNaming, let windowId = group.windowId {
            Button("Name this window") { beginNaming(windowId, current: "") }
                .buttonStyle(PillButtonStyle(kind: .accentOutline))
                .padding(.top, 8)
                .padding(.horizontal, 20)
        }
    }

    @ViewBuilder
    private func rows(_ group: RosterGroup) -> some View {
        let items: [RosterItem] = grouping == .window
            ? Roster.items(for: group.entries, now: model.now,
                           expanded: expanded.contains(group.id), keep: selected)
            : group.entries.map { .entry($0) }
        ForEach(items) { item in
            switch item {
            case .entry(let entry):
                RosterRow(entry: entry, now: model.now, selected: entry.id == selected, actions: actions)
                    .onTapGesture { select(entry.id) }
            case .folded(let folded):
                FoldedRow(entries: folded, now: model.now)
                    .onTapGesture { expanded.insert(group.id) }
                    .help("Show these roles")
            }
        }
        if grouping == .window, expanded.contains(group.id) {
            Button("Fold quiet roles") { expanded.remove(group.id) }
                .buttonStyle(PillButtonStyle(kind: .quiet, height: 28))
                .padding(.horizontal, 10)
        }
    }

    private func beginNaming(_ windowId: String, current: String) {
        // Naming is about the window as it is now, not as last listed.
        actions.refreshWindows()
        naming = WindowNaming(windowId: windowId, draft: current)
    }

    private func nameField(windowId: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                WindowNameField(text: Binding(get: { naming?.draft ?? "" },
                                              set: { naming?.draft = $0 }),
                                isStatic: model.staticFields,
                                submit: { saveName(naming?.draft ?? "", windowId) },
                                cancel: { naming = nil })
                Button("Cancel") { naming = nil }
                    .buttonStyle(PillButtonStyle(kind: .quiet))
                Button("Save") { saveName(naming?.draft ?? "", windowId) }
                    .buttonStyle(PillButtonStyle(kind: .filled))
            }
            .padding(.leading, 20)
            .padding(.trailing, 16)
            .frame(minHeight: 44)
            Text("The name belongs to this Ghostty window and lasts until it closes.")
                .font(Theme.font(12))
                .foregroundColor(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 8)
        }
    }
}

/// The monospaced field a window heading turns into. Return saves, Esc cancels.
private struct WindowNameField: View {
    @Binding var text: String
    let isStatic: Bool
    var submit: () -> Void
    var cancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if isStatic {
                Text(text).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit(submit)
                    .onExitCommand(perform: cancel)
                    .onAppear { focused = true }
            }
        }
        .font(Theme.mono(14))
        .foregroundColor(Theme.text)
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous).fill(Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            .strokeBorder(Theme.accent, lineWidth: 1))
        .accessibilityLabel("Window name")
    }
}

private struct NeedsYouBanner: View {
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            StateDot(state: .needsYou, size: 10)
            Text(text)
                .font(Theme.font(14))
                .foregroundColor(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
            .strokeBorder(Theme.accent, lineWidth: 1))
    }
}

private struct GroupHeading: View {
    let title: String
    let mono: Bool
    let count: String
    /// The rename pencil of a named window.
    let rename: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(mono ? Theme.mono(14, .medium) : Theme.font(14, .medium))
                .foregroundColor(Theme.text2)
                .lineLimit(1)
                .truncationMode(.middle)
            if let rename {
                Button(action: rename) {
                    LineIcon(kind: .pencil, size: 14, color: Theme.text3)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Rename this window")
                .accessibilityLabel("Rename window \(title)")
            }
            Spacer(minLength: 8)
            Text(count)
                .font(Theme.font(12))
                .foregroundColor(Theme.text3)
                .lineLimit(1)
        }
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .frame(height: 36)
    }
}

/// The row pattern: state dot, name, "folder · what it is doing", and on the
/// right the state word over how long it has lasted.
struct RosterRow: View {
    let entry: RosterEntry
    let now: Date
    var selected = false
    var actions = RosterActions()
    @State private var renaming = false

    private var nameLine: Text {
        let quiet = entry.isEmpty || entry.nameIsFolder
        var line = Text(entry.name)
            .font(Theme.font(15))
            .foregroundColor(quiet ? Theme.text2 : Theme.text)
        if let tag = entry.tag {
            line = line + Text(" " + tag).font(Theme.font(12)).foregroundColor(Theme.text3)
        }
        return line
    }

    var body: some View {
        HStack(spacing: 16) {
            StateDot(state: entry.state, size: 10)
            VStack(alignment: .leading, spacing: 0) {
                nameLine
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(height: 22)
                Text(entry.rowDetail)
                    .font(Theme.font(13))
                    .foregroundColor(entry.isEmpty ? Theme.text3 : Theme.text2)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(height: 18)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 0) {
                Text(entry.stateWord)
                    .font(Theme.font(12, .medium))
                    .foregroundColor(entry.state.wordColor)
                    .frame(height: 16)
                if let duration = entry.durationText(at: now) {
                    Text(duration)
                        .font(Theme.font(12).monospacedDigit())
                        .foregroundColor(Theme.text3)
                        .frame(height: 16)
                }
            }
            .fixedSize()
        }
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .frame(minHeight: 60)
        .background(selected ? Theme.raised : Color.clear)
        .contentShape(Rectangle())
        .contextMenu {
            if entry.sessionId != nil {
                Button("Go to its tab") { actions.goToTab(entry) }
                Button("Name this agent…") { renaming = true }
                Divider()
                Button("Dismiss session") { actions.dismiss(entry) }
                Button("Copy session ID") { actions.copySessionId(entry) }
            }
        }
        .popover(isPresented: $renaming, arrowEdge: .trailing) {
            NameCard(title: "Name this agent",
                     hint: entry.alias.map { "Shown as \($0) while it has a comms alias." },
                     initial: entry.alias == nil && !entry.nameIsFolder ? entry.name : "",
                     chrome: false,
                     onCancel: { renaming = false },
                     onSave: { name in actions.nameAgent(name, entry); renaming = false })
                .background(Theme.card)
                .environment(\.colorScheme, .dark)
        }
    }
}

/// Quiet standing roles on one line: "cto, bridge · quiet since this morning".
private struct FoldedRow: View {
    let entries: [RosterEntry]
    let now: Date

    var body: some View {
        let allGray = entries.allSatisfy { $0.state == .gray }
        let state: DisplayState = allGray ? .gray : .idle
        HStack(spacing: 16) {
            StateDot(state: state, size: 10)
            Text(Roster.foldedSummary(entries, now: now))
                .font(Theme.font(13))
                .foregroundColor(Theme.text2)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(allGray ? "Inactive" : "Idle")
                .font(Theme.font(12, .medium))
                .foregroundColor(state.wordColor)
        }
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// "Named. This window is now Clients."
private struct ConfirmationBar: View {
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            LineIcon(kind: .check, size: 20, lineWidth: 3, color: Theme.running)
            Text(text)
                .font(Theme.font(14))
                .foregroundColor(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .background(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous).fill(Theme.bar))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
            .strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
        .shadow(color: .black.opacity(0.55), radius: 12, x: 0, y: 8)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: The role card

/// The selected line in full: what it is doing now, who it is and where it
/// stands (from its own files), and what it did today.
struct RoleCard: View {
    let entry: RosterEntry
    let model: RosterModel
    var actions = RosterActions()
    var askRetire: () -> Void = {}

    private var files: RoleFileContent { model.files[entry.id] ?? RoleFileContent() }
    private var timeline: TodaySummary? { entry.todaySummary(now: model.now) }
    /// Pinned documents belong to standing roles (they are kept by comms agent id).
    private var canPin: Bool { entry.kind == .role && entry.commsAgentId != nil }

    var body: some View {
        let files = self.files
        let timeline = self.timeline
        let hasLeft = files.intro != nil || timeline != nil
        let hasLedger = files.ledger != nil || canPin
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                Text(entry.metaLine(machine: model.machine,
                                    windowName: model.roster.windowName(for: entry), now: model.now))
                    .font(Theme.mono(12))
                    .foregroundColor(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, -8)
                if let now = entry.now {
                    nowSection(now)
                }
                if hasLeft || hasLedger {
                    HStack(alignment: .top, spacing: 24) {
                        if hasLeft {
                            VStack(alignment: .leading, spacing: 20) {
                                if let intro = files.intro { roleSection(intro) }
                                if let timeline { todaySection(timeline) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if hasLedger {
                            ledgerSection(files)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !hasLeft || !hasLedger {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                        }
                    }
                }
                Text("Read only. Role and ledger come from the role's own files; nothing here is written by a summarizer.")
                    .font(Theme.font(13))
                    .foregroundColor(Theme.text3)
                    .lineHeight(20, size: 13)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 20)
            .padding(.horizontal, 28)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { actions.filesVisible(entry, true) }
        .onDisappear { actions.filesVisible(entry, false) }
        .onChange(of: [entry.folder, entry.pinnedLedger]) { _ in actions.filesVisible(entry, true) }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(entry.name)
                .font(Theme.font(24))
                .foregroundColor(Theme.text)
                .lineLimit(1)
                .frame(height: 32)
            StateChip(state: entry.state, word: entry.stateWord)
            Spacer(minLength: 12)
            if entry.isEmpty {
                Button("Retire this role", action: askRetire)
                    .buttonStyle(PillButtonStyle(kind: .outline, height: 36, fontSize: 14, padding: 18))
            } else {
                Button("Go to its tab") { actions.goToTab(entry) }
                    .buttonStyle(PillButtonStyle(kind: .filled, height: 36, fontSize: 14, padding: 18))
            }
        }
    }

    private func nowSection(_ now: NowText) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(now.label)
            Text(now.text)
                .font(Theme.font(20))
                .foregroundColor(Theme.text)
                .lineHeight(28, size: 20)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if let command = entry.command {
                Text(command)
                    .font(Theme.mono(13))
                    .foregroundColor(Theme.text)
                    .lineHeight(20, size: 13)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous).fill(Theme.raised))
            }
        }
    }

    private func roleSection(_ intro: RoleIntro) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(entry.kind == .role ? "ROLE" : "FOLDER")
            Text(inlineMarkdown(intro.paragraph ?? intro.title ?? ""))
                .font(Theme.font(14))
                .foregroundColor(Theme.text)
                .lineHeight(22, size: 14)
                .fixedSize(horizontal: false, vertical: true)
            MetaText("from " + intro.fileName)
        }
    }

    /// Today as the phone app draws it: a strip of the day's states in
    /// proportion from the first change to now, then one total per state.
    private func todaySection(_ today: TodaySummary) -> some View {
        let whole = max(1, today.spans.reduce(0) { $0 + $1.seconds })
        return VStack(alignment: .leading, spacing: 0) {
            SectionLabel("TODAY").frame(height: 32)
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(today.spans) { span in
                        Rectangle()
                            .fill(span.state.color)
                            .frame(width: geo.size.width * span.seconds / whole)
                    }
                }
            }
            .frame(height: 12)
            .background(Theme.raised)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityHidden(true)
            HStack {
                Text(Durations.clock(today.start))
                Spacer(minLength: 0)
                Text("now")
            }
            .font(Theme.font(12).monospacedDigit())
            .foregroundColor(Theme.text3)
            .frame(height: 24)

            SectionLabel("TODAY, BY STATE").frame(height: 36)
            ForEach(today.totals) { total in
                HStack(spacing: 16) {
                    StateDot(state: total.state, size: 10)
                    Text(total.state.todayWord)
                        .font(Theme.font(15))
                        .foregroundColor(Theme.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(TodaySummary.format(total.seconds))
                        .font(Theme.font(15).monospacedDigit())
                        .foregroundColor(Theme.text2)
                }
                .frame(height: 44)
            }
        }
    }

    @ViewBuilder
    private func ledgerSection(_ files: RoleFileContent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                SectionLabel(files.ledger?.heading ?? "LEDGER")
                Spacer(minLength: 8)
                if canPin {
                    if entry.pinnedLedger != nil {
                        Button("Use the default") { actions.useDefaultLedger(entry) }
                            .buttonStyle(PillButtonStyle(kind: .quiet, height: 28))
                    }
                    Button("Choose file…") { actions.chooseLedger(entry) }
                        .buttonStyle(PillButtonStyle(kind: files.ledger == nil ? .link : .quiet, height: 28))
                }
                if let ledger = files.ledger {
                    Button("Open file") { actions.openFile(ledger.path) }
                        .buttonStyle(PillButtonStyle(kind: .link, height: 28))
                }
            }
            .frame(height: 32)

            if let ledger = files.ledger {
                VStack(alignment: .leading, spacing: 14) {
                    if !ledger.sectionLines.isEmpty {
                        ledgerBlock("First section of the file", ledger.sectionLines, color: Theme.text)
                    }
                    if !ledger.sectionLines.isEmpty && !ledger.lastLines.isEmpty {
                        Rectangle().fill(Theme.hairline).frame(height: 1)
                    }
                    if !ledger.lastLines.isEmpty {
                        ledgerBlock("Last lines of the log", ledger.lastLines, color: Theme.text2)
                    }
                    if ledger.sectionLines.isEmpty && ledger.lastLines.isEmpty {
                        Text("The file is empty.").font(Theme.font(13)).foregroundColor(Theme.text3)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous).fill(Theme.raised))
                Text(RoleFiles.abbreviate(ledger.path)
                     + (ledger.pinned ? " · pinned" : "") + " · top section and the end of the file")
                    .font(Theme.mono(12))
                    .foregroundColor(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(files.missingPinned.map { "The pinned file cannot be read: \(RoleFiles.abbreviate($0))" }
                     ?? (entry.folder == nil ? "No folder is known for this role. Pin a file to show one."
                                             : "No LEDGER.md in this folder. Pin a file to show one."))
                    .font(Theme.font(13))
                    .foregroundColor(Theme.text3)
                    .lineHeight(20, size: 13)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous).fill(Theme.raised))
            }
        }
    }

    private func ledgerBlock(_ caption: String, _ lines: [String], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(caption)
                .font(Theme.font(12))
                .foregroundColor(Theme.text3)
                .frame(height: 16)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(inlineMarkdown(line))
                    .font(Theme.font(13))
                    .foregroundColor(color)
                    .lineHeight(20, size: 13)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// "Retire <alias>? This removes the identity from comms on this Mac."
struct RetireDialog: View {
    let alias: String
    var cancel: () -> Void = {}
    var confirm: () -> Void = {}

    var body: some View {
        ZStack {
            Theme.deep.opacity(0.7)
                .contentShape(Rectangle())
                .onTapGesture(perform: cancel)
            VStack(alignment: .leading, spacing: 8) {
                Text("Retire \(alias)?")
                    .font(Theme.font(16, .medium))
                    .foregroundColor(Theme.text)
                Text("This removes the identity from comms on this Mac.")
                    .font(Theme.font(14))
                    .foregroundColor(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button("Cancel", action: cancel)
                        .buttonStyle(PillButtonStyle(kind: .quiet))
                        .keyboardShortcut(.cancelAction)
                    Button("Retire", action: confirm)
                        .buttonStyle(PillButtonStyle(kind: .filled))
                }
                .padding(.top, 12)
            }
            .padding(20)
            .frame(width: 380)
            .background(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .strokeBorder(Theme.hairlineFloating, lineWidth: 1))
            .shadow(color: .black.opacity(0.6), radius: 16, x: 0, y: 12)
        }
    }
}
