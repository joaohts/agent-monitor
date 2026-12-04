import SwiftUI
import AppKit
import Combine

@MainActor
final class CommsNodeModel: ObservableObject {
    static let shared = CommsNodeModel()
    @Published private(set) var status: NodeStatus?
    @Published private(set) var agents: [NodeAgent] = []
    @Published private(set) var sessions: [NodeSession] = []
    @Published private(set) var peers: [NodePeer] = []
    @Published private(set) var grants: [NodeGrant] = []
    @Published private(set) var presence: [NodePresence] = []
    @Published private(set) var error = ""
    @Published private(set) var actionStatus = ""
    @Published private(set) var busy = false
    /// Today's messages, oldest first. Read only while the Comms screen is
    /// on show (`watchingHistory`).
    @Published private(set) var today: [NodeMessage] = []
    @Published private(set) var historyError = ""
    /// The Comms screen is visible: keep today's messages and the other
    /// machines' presence current, on the node's own events.
    var watchingHistory = false {
        didSet { if watchingHistory, !oldValue { refresh() } }
    }
    private var loadingToday = false
    private var reloadToday = false
    private var refreshing = false
    private var refreshingRemote = false
    private var started = false
    private var eventObserver = CommsNodeEventObserver()
    private var eventRefresh: DispatchWorkItem?

    func start() {
        guard !started else { return }; started = true
        Task {
            do {
                let node = try await CommsNodeClient.query(NodeStatus.self, ["status"])
                guard node.apiVersion == CommsNodeClient.apiVersion else {
                    error = "This viewer requires node API v1; installed node reports v\(node.apiVersion)."
                    return
                }
                status = node
                // Install the bundled CLI/skill once, even if a separately
                // installed compatible node was already reachable.
                let installed = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/agent-monitor/comms-install.json")
                if !FileManager.default.fileExists(atPath: installed.path) { install(); return }
                observe(); refresh()
            } catch { install() }
        }
    }
    func install(serviceKeyFile: String? = nil) {
        guard !busy else { return }; busy = true
        actionStatus = serviceKeyFile == nil ? "Installing local comms…" : "Applying broker service-key file and restarting the local node…"
        Task {
            defer { busy = false }
            do {
                let result = try await CommsNodeClient.install(serviceKeyFile: serviceKeyFile)
                actionStatus = "Local comms ready. Use /\(result.skill) in Claude or a supported Codex session."
                error = ""; observe(); refresh()
            } catch { self.error = error.localizedDescription; actionStatus = "" }
        }
    }
    /// The node announces every message it moves ("messages"), several a
    /// second on a busy machine. Those change neither the agents nor their
    /// sessions, so they only reload the message list, and only while the
    /// Comms screen shows it. Asking the node for everything on each of them
    /// kept it so busy that its own calls timed out. Any other event asks
    /// for everything, at most once per `eventRefreshInterval`.
    static let eventRefreshInterval: TimeInterval = 2
    private var eventNeedsEverything = false
    private var lastEventRefresh = Date.distantPast
    /// Whether events of these types can change the status, agents or
    /// sessions. An empty set (the stream restarted) or an unknown type can.
    static func needsEverything(_ types: Set<String>) -> Bool {
        types.isEmpty || !types.isSubset(of: ["messages"])
    }
    /// How long to wait before acting on an event, given when the last one
    /// was acted on: a short moment to gather a burst, and never sooner than
    /// the interval after the previous refresh.
    static func eventDelay(sinceLast elapsed: TimeInterval) -> TimeInterval {
        max(0.3, eventRefreshInterval - max(0, elapsed))
    }
    private func observe() {
        eventObserver.start { [weak self] types in
            guard let self else { return }
            if Self.needsEverything(types) { self.eventNeedsEverything = true }
            // One pass is already on its way: it will cover this event too.
            guard self.eventRefresh == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.eventRefresh = nil
                self.lastEventRefresh = Date()
                let everything = self.eventNeedsEverything
                self.eventNeedsEverything = false
                if everything { self.refresh() } else if self.watchingHistory { self.loadToday() }
            }
            self.eventRefresh = work
            let delay = Self.eventDelay(sinceLast: Date().timeIntervalSince(self.lastEventRefresh))
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }
    func stopObserving() { eventObserver.stop() }
    func refresh(includeRemote: Bool = false) {
        if includeRemote || watchingHistory { refreshRemotePresence() }
        if watchingHistory { loadToday() }
        guard !refreshing else { return }; refreshing = true
        Task {
            defer { refreshing = false }
            do {
                async let node = CommsNodeClient.query(NodeStatus.self, ["status"])
                async let localAgents = CommsNodeClient.query([NodeAgent]?.self, ["agents"])
                async let localSessions = CommsNodeClient.query([NodeSession]?.self, ["sessions"])
                let (newStatus, newAgents, newSessions) = try await (node, localAgents, localSessions)
                guard newStatus.apiVersion == CommsNodeClient.apiVersion else {
                    self.error = "Incompatible node API v\(newStatus.apiVersion). Existing node remains running."
                    self.status = nil; return
                }
                // Published only when it differs: a refresh that found
                // nothing new redraws nothing.
                if status != newStatus { status = newStatus }
                if agents != newAgents ?? [] { agents = newAgents ?? [] }
                if sessions != newSessions ?? [] { sessions = newSessions ?? [] }
                if !error.isEmpty { error = "" }
                // The node answers: make sure its event stream is being followed.
                observe()
                async let paired = CommsNodeClient.query([NodePeer]?.self, ["peers"])
                async let permissions = CommsNodeClient.query([NodeGrant]?.self, ["grants"])
                let (newPeers, newGrants) = try await (paired ?? [], permissions ?? [])
                if peers != newPeers { peers = newPeers }
                if grants != newGrants { grants = newGrants }
            } catch {
                if self.error != error.localizedDescription { self.error = error.localizedDescription }
                if status != nil { status = nil }
            }
        }
    }
    private func refreshRemotePresence() {
        guard !refreshingRemote else { return }; refreshingRemote = true
        Task {
            defer { refreshingRemote = false }
            // A broker outage doesn't discard healthy local-agent state.
            let seen = (try? await CommsNodeClient.query([NodePresence]?.self, ["who"])) ?? []
            if presence != seen { presence = seen }
        }
    }
    /// Reads today's messages with the read-only `log`. The log is oldest
    /// first and pages by a `created_at:machine:id` cursor, so the read
    /// starts at a cursor made of local midnight alone. Never more than one
    /// read at a time; an event that arrives meanwhile asks for one more.
    private func loadToday() {
        if loadingToday { reloadToday = true; return }
        loadingToday = true
        Task {
            defer {
                loadingToday = false
                if reloadToday { reloadToday = false; if watchingHistory { loadToday() } }
            }
            do {
                let midnight = Calendar.current.startOfDay(for: Date())
                var cursor = String(Int64(midnight.timeIntervalSince1970 * 1000))
                var all: [NodeMessage] = []
                for _ in 0..<10 {
                    let page = try await CommsNodeClient.query(
                        NodeHistoryPage.self, ["log", "--operator", "--limit", "200", "--cursor", cursor])
                    all += page.records
                    guard page.records.count == 200, let next = page.nextCursor, next != cursor else { break }
                    cursor = next
                }
                all.removeAll { $0.date < midnight }
                if today != all { today = all }
                if !historyError.isEmpty { historyError = "" }
            } catch {
                if historyError != error.localizedDescription { historyError = error.localizedDescription }
            }
        }
    }
    /// What the Comms screen draws, from what the node last said.
    var screenModel: CommsScreenModel {
        guard let status else { return CommsScreenModel(problem: error) }
        var agentNames: [String: String] = [:]
        for p in presence { agentNames[p.machineId + "/" + p.agentId] = p.alias }
        for a in agents { agentNames[status.machineId + "/" + a.id] = a.alias }
        var machineNames = [status.machineId: status.name]
        for p in peers { machineNames[p.machineId] = p.alias }
        let online = Set(presence.filter(\.online).map(\.machineId))
        return CommsScreenModel(
            nodeRunning: true, machine: status.name.isEmpty ? "This machine" : status.name, version: status.version,
            peers: peers.map { CommsMachine(name: $0.alias, connected: online.contains($0.machineId)) },
            conversations: CommsThreads.build(messages: today, localMachineId: status.machineId,
                                              agentNames: agentNames, machineNames: machineNames),
            problem: historyError)
    }
    func alias(harnessID: String) -> String? {
        guard let session = sessions.first(where: { $0.harnessSessionId == harnessID && $0.endedAt == nil }) else { return nil }
        return agents.first(where: { $0.id == session.agentId })?.alias
    }
    /// The comms identity a live harness session is attached to.
    func identity(harnessID: String) -> NodeAgent? {
        guard let session = sessions.first(where: { $0.harnessSessionId == harnessID && $0.endedAt == nil }) else { return nil }
        return agents.first(where: { $0.id == session.agentId })
    }
    /// When that session attached to its identity.
    func attachedAt(harnessID: String) -> Date? {
        sessions.first(where: { $0.harnessSessionId == harnessID && $0.endedAt == nil })?
            .startedAt.map { Date(timeIntervalSince1970: Double($0) / 1000) }
    }
    func permission(for peer: NodePeer) -> NodeGrant? { grants.first(where: { $0.granteeMachineId == peer.id }) }
    func perform(_ arguments: [String], success: String) {
        guard !busy else { return }; busy = true; actionStatus = ""
        Task {
            defer { busy = false }
            do { _ = try await CommsNodeClient.command(arguments); actionStatus = success; error = ""; refresh() }
            catch { self.error = error.localizedDescription }
        }
    }
    func setMessages(_ enabled: Bool, peer: NodePeer) {
        perform([enabled ? "grant" : "ungrant", peer.machineId], success: "Permissions updated for \(peer.alias).")
    }
    func setHistory(_ enabled: Bool, peer: NodePeer) {
        perform([enabled ? "grant" : "ungrant", peer.machineId, "--read-history"], success: "History permission updated for \(peer.alias).")
    }
    func copyPublicIdentity() {
        Task {
            do {
                let data = try await CommsNodeClient.command(["export"])
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(String(decoding: data, as: UTF8.self), forType: .string)
                actionStatus = "Public identity copied. Verify it with the other machine outside the broker."
            } catch { actionStatus = error.localizedDescription }
        }
    }

    /// What "Machines and permissions" draws.
    var adminModel: CommsAdminModel {
        CommsAdminModel(
            ready: status != nil, version: status?.version ?? "", machineId: status?.machineId ?? "",
            name: status?.name ?? "", brokerURL: status?.brokerUrl ?? "",
            brokerConnected: status?.brokerConnected ?? false, receiver: status?.claudeReceiver,
            serviceKey: status?.brokerServiceKeyDescription ?? "Status unavailable",
            peers: peers.map {
                .init(id: $0.machineId, alias: $0.alias,
                      allowMessages: permission(for: $0)?.allowMessages ?? false,
                      allowHistory: permission(for: $0)?.allowHistory ?? false)
            },
            identities: agents.filter { $0.persistent && $0.retiredAt == nil }.map { .init(alias: $0.alias, attached: $0.online) },
            busy: busy, actionStatus: actionStatus, error: error)
    }

    var adminActions: CommsAdminActions {
        CommsAdminActions(
            saveName: { [weak self] in self?.perform(["name", $0], success: "Machine nickname saved.") },
            connectBroker: { [weak self] in self?.perform(["broker", $0], success: "Broker configured.") },
            localOnly: { [weak self] in
                self?.perform(["broker", "off"], success: "Broker disconnected. Local communication remains available.")
            },
            saveReceiver: { [weak self] in
                self?.perform(["claude-receiver", $0],
                              success: "Claude receiver saved. Applies on the next launch or resume through comms claude.")
            },
            copyIdentity: { [weak self] in self?.copyPublicIdentity() },
            importPeer: { [weak self] alias in
                let panel = NSOpenPanel(); panel.allowsMultipleSelection = false
                panel.canChooseDirectories = false; panel.prompt = "Import verified key"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                var args = ["pair", "--file", url.path]
                if !alias.isEmpty { args += ["--alias", alias] }
                self?.perform(args, success: "Peer identity pinned. Choose directional grants below.")
            },
            setMessages: { [weak self] on, id in
                if let peer = self?.peers.first(where: { $0.machineId == id }) { self?.setMessages(on, peer: peer) }
            },
            setHistory: { [weak self] on, id in
                if let peer = self?.peers.first(where: { $0.machineId == id }) { self?.setHistory(on, peer: peer) }
            },
            copyResume: { alias in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("/\(CommsNodeClient.installedSkill) \(alias) --persistent", forType: .string)
            },
            chooseServiceKey: { [weak self] in
                let panel = NSOpenPanel()
                panel.allowsMultipleSelection = false
                panel.canChooseDirectories = false
                panel.canChooseFiles = true
                panel.resolvesAliases = false
                panel.showsHiddenFiles = true
                panel.directoryURL = URL(fileURLWithPath: CommsNodeClient.dataDirectory, isDirectory: true)
                panel.prompt = "Apply key file"
                panel.message = "Choose the private broker service-key file. Its contents stay outside Agent Monitor."
                if panel.runModal() == .OK, let url = panel.url { self?.install(serviceKeyFile: url.path) }
            },
            install: { [weak self] in self?.install() },
            refresh: { [weak self] in self?.refresh() })
    }
}

// MARK: - Machines and permissions (Settings → Comms node)

/// Everything the node's administrative view draws.
struct CommsAdminModel: Equatable {
    struct Peer: Equatable, Identifiable {
        let id: String
        let alias: String
        let allowMessages: Bool
        let allowHistory: Bool
    }
    struct Identity: Equatable, Identifiable {
        let alias: String
        let attached: Bool
        var id: String { alias }
    }
    var ready = false
    var version = ""
    var machineId = ""
    var name = ""
    var brokerURL = ""
    var brokerConnected = false
    /// "monitor" or "channel"; nil when the node is too old to say.
    var receiver: String? = nil
    var serviceKey = "Status unavailable"
    var peers: [Peer] = []
    var identities: [Identity] = []
    var busy = false
    var actionStatus = ""
    var error = ""
    /// Draws text fields as plain text, for snapshots.
    var staticFields = false
}

/// What the administrative view can ask the node for. Snapshots leave every
/// action empty.
struct CommsAdminActions {
    var saveName: (String) -> Void = { _ in }
    var connectBroker: (String) -> Void = { _ in }
    var localOnly: () -> Void = {}
    var saveReceiver: (String) -> Void = { _ in }
    var copyIdentity: () -> Void = {}
    /// Nickname for the imported peer.
    var importPeer: (String) -> Void = { _ in }
    /// On or off, peer machine id.
    var setMessages: (Bool, String) -> Void = { _, _ in }
    var setHistory: (Bool, String) -> Void = { _, _ in }
    var copyResume: (String) -> Void = { _ in }
    var chooseServiceKey: () -> Void = {}
    var install: () -> Void = {}
    var refresh: () -> Void = {}
}

/// The node's administrative parts: install and repair, machine name, broker,
/// Claude's receiver, pairing, grants, saved identities, the service key.
/// The same controls as before the redesign, in the new palette.
struct CommsAdminView: View {
    let model: CommsAdminModel
    var actions = CommsAdminActions()
    @State private var machineName = ""
    @State private var brokerURL = ""
    @State private var claudeReceiver = "monitor"
    @State private var peerAlias = ""

    init(model: CommsAdminModel, actions: CommsAdminActions = CommsAdminActions()) {
        self.model = model
        self.actions = actions
        _machineName = State(initialValue: model.name)
        _brokerURL = State(initialValue: model.brokerURL)
        _claudeReceiver = State(initialValue: model.receiver ?? "monitor")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if model.ready {
                    HStack(spacing: 8) {
                        StateDot(state: .running, size: 10)
                        Text("Local node v\(model.version)").font(Theme.font(15)).foregroundColor(Theme.text)
                    }
                    Text(model.machineId).font(Theme.mono(12)).foregroundColor(Theme.text3).textSelection(.enabled)
                    HStack(spacing: 8) {
                        field("Machine nickname", text: $machineName)
                        Button("Save name") { actions.saveName(machineName) }
                            .buttonStyle(PillButtonStyle(kind: .outline))
                            .disabled(machineName.isEmpty || model.busy)
                    }
                    HStack(spacing: 8) {
                        field("Broker URL (https://…)", text: $brokerURL)
                        Button("Connect") { actions.connectBroker(brokerURL) }
                            .buttonStyle(PillButtonStyle(kind: .outline))
                            .disabled(brokerURL.isEmpty || model.busy)
                        Button("Local only", action: actions.localOnly)
                            .buttonStyle(PillButtonStyle(kind: .outline))
                            .disabled(model.busy)
                    }
                    note(model.brokerConnected ? "Broker connected. Grants control remote access."
                         : "Local comms is ready. Configure a broker only when enabling remote communication.")

                    HStack(spacing: 8) {
                        Text("Claude receiver").font(Theme.font(15)).foregroundColor(Theme.text)
                        ForEach([("monitor", "Monitor (30 minutes)"), ("channel", "MCP channel (experimental)")], id: \.0) { value, title in
                            Button { claudeReceiver = value } label: { Chip(title: title, selected: claudeReceiver == value) }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(claudeReceiver == value ? .isSelected : [])
                        }
                        Spacer(minLength: 0)
                        Button("Save receiver") { actions.saveReceiver(claudeReceiver) }
                            .buttonStyle(PillButtonStyle(kind: .outline))
                            .disabled(model.busy || model.receiver == nil || model.receiver == claudeReceiver)
                    }
                    .disabled(model.receiver == nil)
                    note(model.receiver == nil
                         ? "Update the node to configure Claude's receiver."
                         : "Used by comms claude and its Claude shortcut on the next launch or resume. Monitor runs for up to 30 minutes before re-arming. The experimental MCP channel stays connected for the session; Claude may require startup confirmation.")

                    HStack(spacing: 8) {
                        Button("Copy public identity", action: actions.copyIdentity)
                            .buttonStyle(PillButtonStyle(kind: .outline))
                        field("Nickname for imported peer", text: $peerAlias)
                        Button("Import verified identity…") { actions.importPeer(peerAlias) }
                            .buttonStyle(PillButtonStyle(kind: .outline))
                            .disabled(model.busy)
                    }
                    note("Exchange and verify public identity bundles outside the broker. Importing a key grants no access.")

                    if !model.peers.isEmpty {
                        heading("Paired machines")
                        ForEach(model.peers) { peerRow($0) }
                    }
                    if !model.identities.isEmpty {
                        heading("Saved identities")
                        ForEach(model.identities) { identity in
                            HStack(spacing: 12) {
                                Text(identity.alias).font(Theme.mono(15)).foregroundColor(Theme.text)
                                Text(identity.attached ? "attached" : "offline").font(Theme.font(13)).foregroundColor(Theme.text3)
                                Spacer(minLength: 0)
                                Button("Copy resume command") { actions.copyResume(identity.alias) }
                                    .buttonStyle(PillButtonStyle(kind: .link, height: 28))
                            }
                            .frame(minHeight: 36)
                        }
                    }
                } else {
                    Text("Local node is not ready.").font(Theme.font(15)).foregroundColor(Theme.text)
                }

                heading("Broker service key (optional)", trailing: model.serviceKey)
                Button("Choose private service-key file…", action: actions.chooseServiceKey)
                    .buttonStyle(PillButtonStyle(kind: .outline))
                    .disabled(model.busy)
                note("Supply the broker's shared key privately, outside the notes vault. Select a regular 0600 file containing 32–4096 printable ASCII characters. The node validates its contents; Agent Monitor never opens or stores the key. Applying the file gracefully restarts the local node; ordinary updates preserve it.")
                HStack(spacing: 8) {
                    Button(model.busy ? "Working…" : "Install / repair bundled node", action: actions.install)
                        .buttonStyle(PillButtonStyle(kind: .outline))
                        .disabled(model.busy)
                    Button("Refresh", action: actions.refresh)
                        .buttonStyle(PillButtonStyle(kind: .quiet))
                }
                if !model.actionStatus.isEmpty {
                    Text(model.actionStatus).font(Theme.font(13)).foregroundColor(Theme.text2).textSelection(.enabled)
                }
                if !model.error.isEmpty {
                    Text(model.error).font(Theme.font(13)).foregroundColor(Theme.accentSoft).textSelection(.enabled)
                }
                note("Claude receives through its selected Monitor or MCP channel. Codex uses its app-server tool-output integration. Agent Monitor never types peer text as a user message.")
            }
            .padding(.top, 20)
            .padding(.horizontal, 28)
            .padding(.bottom, 32)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.ground)
        .onChange(of: model.machineId) { _ in
            machineName = model.name
            brokerURL = model.brokerURL
            claudeReceiver = model.receiver ?? "monitor"
        }
        .onChange(of: model.receiver) { claudeReceiver = $0 ?? "monitor" }
    }

    private func heading(_ title: String, trailing: String? = nil) -> some View {
        HStack {
            Text(title).font(Theme.font(14, .medium)).foregroundColor(Theme.accentSoft)
            Spacer(minLength: 0)
            if let trailing { Text(trailing).font(Theme.font(13)).foregroundColor(Theme.text3) }
        }
        .frame(height: 32)
        .padding(.top, 8)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.font(13))
            .foregroundColor(Theme.text3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func field(_ prompt: String, text: Binding<String>) -> some View {
        Group {
            if model.staticFields {
                Text(text.wrappedValue.isEmpty ? prompt : text.wrappedValue)
                    .foregroundColor(text.wrappedValue.isEmpty ? Theme.text3 : Theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("", text: text, prompt: Text(prompt).foregroundColor(Theme.text3))
                    .textFieldStyle(.plain)
                    .foregroundColor(Theme.text)
            }
        }
        .font(Theme.font(14))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous).fill(Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            .strokeBorder(Theme.outline, lineWidth: 1))
        .accessibilityLabel(prompt)
    }

    private func peerRow(_ peer: CommsAdminModel.Peer) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 16) {
                Text(peer.alias).font(Theme.mono(15)).foregroundColor(Theme.text)
                Spacer(minLength: 0)
                ThemeSwitch(title: "May discover and send", titleFirst: false,
                            isOn: Binding(get: { peer.allowMessages }, set: { actions.setMessages($0, peer.id) }))
                ThemeSwitch(title: "May read global history", titleFirst: false,
                            isOn: Binding(get: { peer.allowHistory }, set: { actions.setHistory($0, peer.id) }))
            }
            .disabled(model.busy)
            Text(peer.id).font(Theme.mono(12)).foregroundColor(Theme.text3).textSelection(.enabled)
        }
        .padding(.vertical, 6)
    }
}

/// The administrative view on the live node.
struct CommsAdminLive: View {
    @ObservedObject private var node = CommsNodeModel.shared

    var body: some View {
        CommsAdminView(model: node.adminModel, actions: node.adminActions)
            .onAppear { node.refresh() }
    }
}
