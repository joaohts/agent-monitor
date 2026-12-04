import SwiftUI
import AppKit

// MARK: - Settings screen (Settings.dc.html)

/// Everything the Settings screen draws, as plain values.
struct SettingsModel: Equatable {
    struct Window: Equatable, Identifiable {
        let id: String
        let name: String
        let agents: Int
        var countText: String { agents == 1 ? "1 agent" : "\(agents) agents" }
    }

    // Bubbles
    var showBubbles = true
    var keepNamedWindows = false
    var showGrayAgents = false
    var corner: BubbleCorner = .topRight
    /// The chosen display's name; empty is the main display.
    var display = ""
    var displays: [String] = []
    var scale = 1.0

    // Windows
    var windows: [Window] = []
    /// Unnamed Ghostty windows that hold an agent.
    var unnamedWindows = 0

    // Notifications
    var banner = false
    var sound = true

    // Sources
    var claudeHooks = false
    var codexHooks = false
    var cursor = false

    // Comms node
    var machine = ""
    var nodeRunning = false
    var nodeStatus = "Not running"
    var receiver = ""
    var paired = 0

    /// ⌥1…9 and ⌥` exist only with Ghostty installed.
    var jumpShortcuts = true

    var sizeText: String { "\(Int((scale * 100).rounded()))%" }
    var displayText: String { display.isEmpty ? "Main display" : display }
    var unnamedText: String {
        unnamedWindows == 1 ? "1 window without a name" : "\(unnamedWindows) windows without a name"
    }
    var pairedText: String { paired == 0 ? "None paired" : "\(paired) paired" }

    static let scales: [Double] = stride(from: 0.85, through: 1.301, by: 0.05).map { ($0 * 100).rounded() / 100 }

    /// "Running, comms 0.2.4, broker connected"
    static func nodeStatus(version: String?, brokerConnected: Bool) -> String {
        guard let version else { return "Not running" }
        return "Running, comms \(version), " + (brokerConnected ? "broker connected" : "local only")
    }

    /// "MCP channel", "Monitor"
    static func receiverName(_ receiver: String?) -> String {
        switch receiver {
        case "channel": return "MCP channel"
        case "monitor": return "Monitor"
        default: return "Not known"
        }
    }
}

enum SettingsChange {
    case showBubbles(Bool), keepNamedWindows(Bool), showGrayAgents(Bool)
    case corner(BubbleCorner), display(String), scale(Double)
    case banner(Bool), sound(Bool), cursor(Bool)
}

/// What the Settings screen can ask for. Snapshots leave every action empty.
struct SettingsActions {
    var change: (SettingsChange) -> Void = { _ in }
    /// Go to the roster and rename this window there.
    var renameWindow: (SettingsModel.Window) -> Void = { _ in }
    /// Go to the roster and name the first window that has no name.
    var nameWindow: () -> Void = {}
    var testBanner: () -> Void = {}
    var openMachines: () -> Void = {}
}

/// Whether the app's hook is registered with a tool, read from the tool's
/// own configuration. Read only.
enum HookStatus {
    static let script = "agent-monitor-hook.sh"

    /// True when any hook command in a Claude Code `settings.json` or a Codex
    /// `hooks.json` (`{"hooks": {"<event>": [{"hooks": [{"command": …}]}]}}`)
    /// runs the app's hook script.
    static func installed(in data: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let events = root["hooks"] as? [String: Any] else { return false }
        for case let groups as [[String: Any]] in events.values {
            for group in groups {
                for hook in group["hooks"] as? [[String: Any]] ?? [] {
                    if let command = hook["command"] as? String, command.contains(script) { return true }
                }
            }
        }
        return false
    }

    static func installed(at url: URL) -> Bool {
        (try? Data(contentsOf: url)).map(installed(in:)) ?? false
    }
}

struct SettingsScreen: View {
    let model: SettingsModel
    var actions = SettingsActions()

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 40, alignment: .top)],
                      alignment: .leading, spacing: 8) {
                bubbles
                windows
                notifications
                sources
                commsNode
                shortcuts
            }
            .padding(.top, 16)
            .padding(.horizontal, 28)
            .padding(.bottom, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground)
    }

    private var bubbles: some View {
        SettingsSection(title: "Bubbles") {
            SwitchRow(title: "Show bubbles", isOn: model.showBubbles) { actions.change(.showBubbles($0)) }
            SwitchRow(title: "Keep named windows when quiet",
                      detail: "A dimmed pill stays, so the numbers do not shift.",
                      isOn: model.keepNamedWindows) { actions.change(.keepNamedWindows($0)) }
            SwitchRow(title: "Show gray agents of unnamed windows",
                      isOn: model.showGrayAgents) { actions.change(.showGrayAgents($0)) }
            ValueRow(title: "Corner") {
                ValueMenu(value: model.corner.label, options: BubbleCorner.allCases.map { ($0.label, $0) },
                          selected: model.corner) { actions.change(.corner($0)) }
            }
            ValueRow(title: "Display") {
                ValueMenu(value: model.displayText,
                          options: [("Main display", "")] + model.displays.map { ($0, $0) },
                          selected: model.display) { actions.change(.display($0)) }
            }
            ValueRow(title: "Size") {
                ValueMenu(value: model.sizeText,
                          options: SettingsModel.scales.map { ("\(Int(($0 * 100).rounded()))%", $0) },
                          selected: (model.scale * 100).rounded() / 100) { actions.change(.scale($0)) }
            }
        }
    }

    private var windows: some View {
        SettingsSection(title: "Windows") {
            ForEach(model.windows) { window in
                HStack(spacing: 16) {
                    Text(window.name)
                        .font(Theme.mono(15))
                        .foregroundColor(Theme.text)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(window.agents == 0 ? "No agents" : window.countText)
                        .font(Theme.font(13))
                        .foregroundColor(Theme.text3)
                    if window.agents > 0 {
                        Button("Rename") { actions.renameWindow(window) }
                            .buttonStyle(PillButtonStyle(kind: .link, height: 28))
                            .accessibilityLabel("Rename \(window.name)")
                    }
                }
                .frame(minHeight: 48)
            }
            if model.unnamedWindows > 0 {
                HStack(spacing: 16) {
                    Text(model.unnamedText)
                        .font(Theme.font(15))
                        .foregroundColor(Theme.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Name it", action: actions.nameWindow)
                        .buttonStyle(PillButtonStyle(kind: .link, height: 28))
                }
                .frame(minHeight: 48)
            }
            if model.windows.isEmpty, model.unnamedWindows == 0 {
                SettingsNote("No Ghostty window holds an agent right now.")
            }
        }
    }

    private var notifications: some View {
        SettingsSection(title: "Notifications") {
            SwitchRow(title: "Banner when an agent needs you", isOn: model.banner) { actions.change(.banner($0)) }
            SwitchRow(title: "Sound", isOn: model.sound) { actions.change(.sound($0)) }
            Button("Send a test banner", action: actions.testBanner)
                .buttonStyle(PillButtonStyle(kind: .outline))
                .padding(.top, 8)
        }
    }

    private var sources: some View {
        SettingsSection(title: "Sources") {
            ValueRow(title: "Claude Code") { HookWord(installed: model.claudeHooks) }
            ValueRow(title: "Codex") { HookWord(installed: model.codexHooks) }
            SwitchRow(title: "Cursor", isOn: model.cursor) { actions.change(.cursor($0)) }
        }
    }

    private var commsNode: some View {
        SettingsSection(title: "Comms node") {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.machine.isEmpty ? "This Mac" : model.machine)
                        .font(Theme.mono(15))
                        .foregroundColor(Theme.text)
                        .frame(height: 22)
                    Text(model.nodeStatus)
                        .font(Theme.font(13))
                        .foregroundColor(Theme.text2)
                        .frame(height: 18)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                StateDot(state: model.nodeRunning ? .running : .empty, size: 10)
            }
            .frame(minHeight: 56)
            .accessibilityElement(children: .combine)
            ValueRow(title: "How Claude receives messages") { ValueText(model.receiver) }
            Button(action: actions.openMachines) {
                ValueRow(title: "Machines and permissions") {
                    ValueText(model.pairedText)
                    LineIcon(kind: .chevron, size: 20, color: Theme.text2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var shortcuts: some View {
        SettingsSection(title: "Shortcuts") {
            if model.jumpShortcuts {
                ShortcutRow(title: "Jump to a pill", keys: "⌥1 … ⌥9")
                ShortcutRow(title: "Next agent", keys: "⌥`")
            }
            ShortcutRow(title: "Show or hide bubbles", keys: "⌥⌘B")
            ShortcutRow(title: "Move bubbles to the next corner", keys: "⌥⌘C")
            ShortcutRow(title: "Show everything that is hidden", keys: "⌥⌘E")
            ShortcutRow(title: "Quit Agent Monitor", keys: "⌘Q")
            if !model.jumpShortcuts {
                SettingsNote("The jump shortcuts (⌥1 … ⌥9, ⌥`) need Ghostty, which was not found.")
            }
        }
    }
}

// MARK: Pieces

private struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(Theme.font(14, .medium))
                .foregroundColor(Theme.accentSoft)
                .frame(height: 40)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// A label and, at the right, its value or control.
private struct ValueRow<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 16) {
            Text(title)
                .font(Theme.font(15))
                .foregroundColor(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .frame(minHeight: 48)
    }
}

private struct ValueText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(Theme.font(14).monospacedDigit()).foregroundColor(Theme.text2).lineLimit(1)
    }
}

/// A row that is one switch: the whole row toggles it.
private struct SwitchRow: View {
    let title: String
    var detail: String? = nil
    let isOn: Bool
    let set: (Bool) -> Void

    var body: some View {
        Button { set(!isOn) } label: {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(Theme.font(15))
                        .foregroundColor(Theme.text)
                        .frame(minHeight: 22)
                    if let detail {
                        Text(detail)
                            .font(Theme.font(13))
                            .foregroundColor(Theme.text2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 18)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ThemeSwitch(isOn: .constant(isOn)).allowsHitTesting(false)
            }
            .frame(minHeight: detail == nil ? 48 : 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// A value that opens a menu of the other choices.
private struct ValueMenu<Value: Hashable>: View {
    let value: String
    let options: [(String, Value)]
    let selected: Value
    let pick: (Value) -> Void

    var body: some View {
        Menu {
            ForEach(options, id: \.1) { title, option in
                Button { pick(option) } label: {
                    if option == selected { Label(title, systemImage: "checkmark") } else { Text(title) }
                }
            }
        } label: {
            ValueText(value)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

private struct HookWord: View {
    let installed: Bool

    var body: some View {
        Text(installed ? "Hooks installed" : "Hooks not found")
            .font(Theme.font(12, .medium))
            .foregroundColor(installed ? Theme.running : Theme.text3)
    }
}

private struct ShortcutRow: View {
    let title: String
    let keys: String

    var body: some View {
        HStack(spacing: 16) {
            Text(title)
                .font(Theme.font(15))
                .foregroundColor(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(keys)
                .font(Theme.mono(13))
                .foregroundColor(Theme.text2)
        }
        .frame(minHeight: 40)
        .accessibilityElement(children: .combine)
    }
}

private struct SettingsNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.font(13))
            .foregroundColor(Theme.text3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8)
    }
}

/// The bar of Settings and its secondary view: a back arrow and a title.
struct BackHeader: View {
    let title: String
    let backLabel: String
    var back: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Button(action: back) {
                LineIcon(kind: .back, size: 22, color: Theme.text)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help(backLabel)
            .accessibilityLabel(backLabel)
            Text(title)
                .font(Theme.font(20))
                .foregroundColor(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.leading, 8)
        .padding(.trailing, 16)
        .frame(height: 56)
        .background(Theme.ground)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }
}
