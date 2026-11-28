import Foundation

// MARK: - Fixtures (snapshot mode only)

/// Built-in sample data for `AgentMonitor --snapshots <dir>`. It mirrors the
/// sample content of the approved mockups so a snapshot can be put next to
/// its mockup. Plain values only: nothing here reads a file, a default or the
/// clock, so every run renders the same pictures.
enum Fixtures {
    /// The fixed "now" every fixture duration is measured against.
    static let now = Date(timeIntervalSince1970: 1_795_000_000)

    static func stamp(_ secondsAgo: TimeInterval) -> String {
        ISO8601.formatter.string(from: now.addingTimeInterval(-secondsAgo))
    }

    /// One sample agent. `ranFor` is how long the current run has lasted (for
    /// running agents); `since` is how long ago the status last changed.
    static func agent(_ id: String, folder: String, status: AgentStatus = .idle,
                      since: TimeInterval = 600, ranFor: TimeInterval = 0,
                      message: String? = nil, source: AgentSource = .claudeCode) -> Agent {
        var a = Agent(id: id, cwd: "/Users/sample/\(folder)", status: status,
                      firstSeen: stamp(7200), lastUpdate: stamp(since),
                      lastMessage: message, transcriptPath: nil)
        a.source = source
        if status == .running {
            a.runStartedAt = now.addingTimeInterval(-ranFor)
        } else {
            a.accumulatedSeconds = ranFor
        }
        return a
    }

    // MARK: Bubbles (Bubbles.dc.html, NameBubble.dc.html)

    /// Everything the pill list is built from.
    struct BubbleScene {
        var agents: [Agent]
        var names: [String: String] = [:]
        var windowNames = WindowNames()
        var hidden: Set<String> = []
        var settings = BubbleSettings()

        var pills: [BubblePill] {
            BubblePills.build(agents: agents, names: names, windowNames: windowNames,
                              hidden: hidden, settings: settings)
        }
    }

    static let workWindow = "tab-group-work"
    static let assistantsWindow = "tab-group-assistants"
    static let backgroundWindow = "tab-group-background"

    static func placed(_ a: Agent, window: String?, tab: Int) -> Agent {
        var copy = a
        copy.windowId = window
        copy.tabIndex = tab
        return copy
    }

    /// Three named windows: Work (3 agents), Assistants (4), Background (3).
    /// `integrator` and `workWeb` set the state of the two Work agents the
    /// mockup moves around. The mockup's third Background dot is an empty
    /// role; roles arrive in a later step, so here it is an inactive session.
    static func threeWindows(integrator: Agent? = nil, workWeb: Agent? = nil) -> BubbleScene {
        let agents: [Agent] = [
            placed(integrator ?? agent("integrator", folder: "webapp"), window: workWindow, tab: 1),
            placed(workWeb ?? agent("webapp", folder: "webapp"), window: workWindow, tab: 2),
            placed(agent("proxy-db", folder: "proxy-db"), window: workWindow, tab: 3),
            placed(agent("debugger", folder: "debugger"), window: assistantsWindow, tab: 1),
            placed(agent("personal", folder: "kb"), window: assistantsWindow, tab: 2),
            placed(agent("cto", folder: "cto"), window: assistantsWindow, tab: 3),
            placed(agent("bridge", folder: "bridge"), window: assistantsWindow, tab: 4),
            placed(agent("pager", folder: "pager-api"), window: backgroundWindow, tab: 1),
            placed(agent("stickers", folder: "sticker-api"), window: backgroundWindow, tab: 2),
            placed(agent("backup", folder: "spotify-backup", status: .inactive, since: 3600),
                   window: backgroundWindow, tab: 3),
        ]
        var names = WindowNames()
        names.setName("Work", for: workWindow)
        names.setName("Assistants", for: assistantsWindow)
        names.setName("Background", for: backgroundWindow)
        return BubbleScene(
            agents: agents,
            names: ["integrator": "integrator", "debugger": "debugger", "personal": "personal",
                    "cto": "cto", "bridge": "bridge"],
            windowNames: names)
    }

    /// "Quiet": every window collapses to one pill.
    static var bubblesQuiet: BubbleScene { threeWindows() }

    /// "One needs you": the agent steps out of its window pill, with what it wants.
    static var bubblesNeedsYou: BubbleScene {
        threeWindows(integrator: agent("integrator", folder: "webapp", status: .needsAttention,
                                       since: 130, message: "Wants to push the queue fix"))
    }

    /// "Work in progress": running agents show by name.
    static var bubblesWorking: BubbleScene {
        threeWindows(integrator: agent("integrator", folder: "webapp", status: .running, ranFor: 42),
                     workWeb: agent("webapp", folder: "webapp", status: .running, ranFor: 190))
    }

    static let loggersWindow = "tab-group-loggers"

    /// NameBubble step 1: two agents of an unnamed window show one by one,
    /// after the three named windows.
    static var bubblesUnnamedWindow: BubbleScene {
        var scene = threeWindows()
        scene.agents += [
            placed(agent("acme-logger", folder: "acme-logger", status: .running, ranFor: 18),
                   window: loggersWindow, tab: 1),
            placed(agent("globex-logger", folder: "globex-logger", status: .running, ranFor: 62),
                   window: loggersWindow, tab: 2),
        ]
        scene.names["acme-logger"] = "acme-logger"
        scene.names["globex-logger"] = "globex-logger"
        return scene
    }

    /// NameBubble step 3: the same window once named "Clients" and quiet, or
    /// (with `gray`) after both agents went inactive.
    static func bubblesClients(gray: Bool) -> BubbleScene {
        var scene = threeWindows()
        let status: AgentStatus = gray ? .inactive : .idle
        scene.agents += [
            placed(agent("acme-logger", folder: "acme-logger", status: status), window: loggersWindow, tab: 1),
            placed(agent("globex-logger", folder: "globex-logger", status: status), window: loggersWindow, tab: 2),
        ]
        scene.windowNames.setName("Clients", for: loggersWindow)
        return scene
    }

    // MARK: Roster and tiles (Main.dc.html, NameRoster.dc.html, Tiles.dc.html)

    /// Everything the roster is built from, plus the file excerpts a card or
    /// tile would have read (keyed by roster entry id).
    struct RosterScene {
        var agents: [Agent] = []
        var names: [String: String] = [:]
        var identities: [RoleIdentity] = []
        var memory = RoleMemory()
        var windowNames = WindowNames()
        var files: [String: RoleFileContent] = [:]

        var roster: Roster {
            Roster.build(agents: agents, names: names, identities: identities,
                         memory: memory, windowNames: windowNames)
        }
    }

    /// The mockups' "now": 28 November, 15:23, in whatever time zone the
    /// pictures are rendered in, so the clock times read as in the mockups.
    static let rosterNow = clock("15:23")

    /// A time of day on the mockups' date (`day` picks another day of November).
    static func clock(_ hhmm: String, day: Int = 28) -> Date {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        var c = DateComponents()
        c.year = 2026; c.month = 11; c.day = day
        c.hour = parts.first ?? 0; c.minute = parts.count > 1 ? parts[1] : 0
        c.second = parts.count > 2 ? parts[2] : 0
        return Calendar.current.date(from: c) ?? now
    }

    private enum Seat { case role, worker, loose }

    /// Adds one sample session to a scene. `since` is when its current state
    /// began; a running one has been running since then.
    private static func seat(_ scene: inout RosterScene, _ name: String, _ kind: Seat,
                             folder: String, window: String?, tab: Int,
                             status: AgentStatus = .idle, since: String, started: String = "09:04",
                             wants: String? = nil, command: String? = nil,
                             recap: (String, String)? = nil, prompt: String? = nil, live: String? = nil,
                             timeline: [(String, AgentStatus)] = [],
                             intro: String? = nil,
                             ledger: (String, [String], [String])? = nil) {
        let sinceDate = clock(since), startedDate = clock(started)
        var a = Agent(id: name, cwd: "/Users/sample/\(folder)", status: status,
                      firstSeen: ISO8601.formatter.string(from: startedDate),
                      lastUpdate: ISO8601.formatter.string(from: sinceDate),
                      lastMessage: wants, transcriptPath: nil)
        if status == .running { a.runStartedAt = sinceDate }
        a.windowId = window
        a.tabIndex = window == nil ? nil : tab
        a.pendingCommand = command
        a.recapText = recap?.1
        a.recapAt = recap.map { clock($0.0) }
        a.lastPrompt = prompt
        a.liveStatus = live
        a.timeline = timeline.map { StateChange(at: clock($0.0), status: $0.1) }
        if kind != .loose {
            a.commsAgentId = "a_" + name
            a.commsPersistent = kind == .role
            a.commsAlias = name
            a.commsAttachedAt = startedDate
            scene.names[name] = name
            scene.identities.append(RoleIdentity(id: "a_" + name, alias: name, persistent: kind == .role, attached: true))
        }
        scene.agents.append(a)
        scene.files[name] = roleFiles(folder: folder, intro: intro, ledger: ledger)
    }

    private static func roleFiles(folder: String, intro: String?, ledger: (String, [String], [String])?) -> RoleFileContent {
        RoleFileContent(
            intro: intro.map { RoleIntro(fileName: "CLAUDE.md", title: nil, paragraph: $0) },
            ledger: ledger.map {
                LedgerExcerpt(path: "/Users/sample/\(folder)/LEDGER.md", pinned: false,
                              sectionTitle: $0.0, sectionLines: $0.1, lastLines: $0.2)
            })
    }

    /// The three sample windows. `tiles` is the Tiles mockup's version of the
    /// same afternoon: five more workers in Work, and the quiet roles a little
    /// less quiet, as its sample data has them.
    static func rosterScene(tiles: Bool = false) -> RosterScene {
        var s = RosterScene()
        s.windowNames.setName("Work", for: workWindow)
        s.windowNames.setName("Assistants", for: assistantsWindow)
        s.windowNames.setName("Background", for: backgroundWindow)
        let storefront = "code-repos/storefront"

        // Work
        seat(&s, "integrator", .role, folder: "integrator", window: workWindow, tab: 1,
             status: .needsAttention, since: "15:21",
             wants: "Wants to push the queue fix", command: "git push origin fix/joao/porter-queue-jam",
             timeline: [("09:04", .running), ("11:40", .idle), ("15:07", .running), ("15:21", .needsAttention)],
             intro: "The one seat through which branches reach staging and production. Workers hand it finished branches; it ships on your typed word.",
             ledger: ("Branches",
                      ["fix/joao/porter-queue-jam: rebased, tests pass, waiting for the OK to push",
                       "feat/joao/catalog-filters-one-chip: worker still building"],
                      ["28/11 14:52 — two branches shipped to staging on the owner's word",
                       "28/11 15:07 — took the queue fix branch from its worker",
                       "28/11 15:21 — asked for the OK to push"]))
        seat(&s, "catalog-filters-one-chip", .worker, folder: storefront, window: workWindow, tab: 2,
             status: .running, since: "15:20", started: "14:31",
             recap: ("15:02", "Merging the catalog filters into one chip. The list screen is done; the saved-filters screen is next."),
             timeline: [("14:31", .running), ("14:58", .idle), ("15:20", .running)])
        seat(&s, "storefront", .loose, folder: storefront, window: workWindow, tab: 3,
             since: "15:12", started: "14:40",
             prompt: "Fix the packaging switch so it keeps its state after a reload.",
             timeline: [("14:40", .running), ("15:12", .idle)])
        if tiles {
            seat(&s, "improving-wish-reads", .worker, folder: "code-repos/worktrees/storefront/wish-reads",
                 window: workWindow, tab: 4, status: .running, since: "15:17",
                 recap: ("14:55", "Cutting the number of reads on the wish list. The query is rewritten; measuring it now."))
            seat(&s, "globex-cancel", .worker, folder: storefront, window: workWindow, tab: 5, since: "15:05",
                 recap: ("15:01", "The cancellation flow is built and handed to the integrator."))
            seat(&s, "acme-api", .worker, folder: storefront, window: workWindow, tab: 6, since: "14:41",
                 prompt: "Check why the price list import returns an empty page.")
            seat(&s, "analyst", .worker, folder: storefront, window: workWindow, tab: 7, since: "14:20",
                 recap: ("14:10", "Finished the weekly usage numbers and left them in the dump folder."))
            seat(&s, "embalagem-switch-fix", .worker, folder: storefront, window: workWindow, tab: 8, since: "13:21",
                 recap: ("13:20", "Fix merged. Nothing left to do here."))
        }

        // Assistants
        seat(&s, "debugger", .role, folder: "debugger", window: assistantsWindow, tab: 1,
             status: .running, since: "15:22:20",
             recap: ("14:40", "Following a new report in the bug channel about duplicated orders."),
             ledger: ("Bugs", ["Duplicated orders on retry: reproducing", "Slow catalog search: fix with the integrator"],
                      ["15:22 — read the new report"]))
        seat(&s, "personal", .role, folder: "notes/kb", window: assistantsWindow, tab: 2, since: "14:57",
             recap: ("14:58", "Recorded the phone app decisions and updated two project ledgers."))
        seat(&s, "cto", .role, folder: "cto", window: assistantsWindow, tab: 3, since: tiles ? "14:52" : "11:05",
             recap: ("14:51", "Answered how roles keep their files and retired three old identities."),
             ledger: ("Open now", ["Review of two unmerged fix branches", "Queue fix: waiting on the integrator"],
                      ["15:48 — retired debug, globex, sentry"]))
        seat(&s, "bridge", .role, folder: "bridge", window: assistantsWindow, tab: 4, since: tiles ? "13:23" : "10:30",
             prompt: "Route the personal Mac question to the cto seat.",
             ledger: ("Waiting", ["Nothing waiting"], ["13:10 — routed one message"]))

        // Background
        seat(&s, "routines", .role, folder: "routines", window: backgroundWindow, tab: 1, since: tiles ? "14:23" : "14:03",
             prompt: "Run the daily checks.",
             ledger: ("Routines", ["Daily checks: ran 14:00, all passed", "Benchmarks: next run tomorrow 08:00"],
                      ["14:03 — daily checks finished"]))
        seat(&s, "wpp-poller", .role, folder: "wpp-poller", window: backgroundWindow, tab: 2,
             status: tiles ? .running : .idle, since: tiles ? "15:22:48" : "14:00",
             prompt: "Poll WhatsApp for new messages.", live: "Reading new WhatsApp messages.",
             ledger: ("Open now", ["One message handed to the debugger"], ["15:20 — poll finished, nothing new"]))
        seat(&s, "globex-logger", .role, folder: "orgs/globex", window: backgroundWindow, tab: 3, since: "12:15",
             prompt: "Log the call with the client.",
             ledger: ("Open now", ["Cancellation flow: waiting on the worker"], ["12:15 — logged the call"]))

        // A standing role with nobody attached, last seen in Background.
        s.identities.append(RoleIdentity(id: "a_acme-logger", alias: "acme-logger", persistent: true, attached: false))
        s.memory.sawAttached("a_acme-logger", folder: "/Users/sample/orgs/acme", windowId: backgroundWindow)
        s.memory.sawEmpty("a_acme-logger", at: clock("09:12"), wasAttached: true)
        s.files["role:a_acme-logger"] = roleFiles(
            folder: "orgs/acme",
            intro: "Keeps the record of every call and message with Acme, and what each one left open.",
            ledger: ("Open now", ["Price list import: waiting on Acme"], ["27/11 18:40 — logged the weekly call"]))

        // A session that ended weeks ago without an end event, still bound to
        // a tab of Work. The scene goes through the store's own rule, so it
        // must be missing from every roster and tiles picture.
        let liveness = SessionLiveness.Facts(claudeRegistry: Set(s.agents.map(\.id)))
        s.agents.append(rosterDeadSession)
        s.agents.removeAll { SessionLiveness.isGone($0, now: rosterNow, facts: liveness) }
        return s
    }

    /// A Codex session last heard from on 1 November, never ended.
    static var rosterDeadSession: Agent {
        let last = ISO8601.formatter.string(from: clock("10:00", day: 1))
        var a = Agent(id: "old-experiment", cwd: "/Users/sample/old-experiment", status: .inactive,
                      firstSeen: last, lastUpdate: last, lastMessage: nil, transcriptPath: nil)
        a.source = .codex
        a.windowId = workWindow
        a.tabIndex = 9
        return a
    }

    /// NameRoster.dc.html: two loggers in a window that has no name yet (or,
    /// with `named`, once it is called Clients).
    static func rosterUnnamedWindow(named: Bool = false) -> RosterScene {
        var s = RosterScene()
        seat(&s, "acme-logger", .role, folder: "acme", window: loggersWindow, tab: 1, since: "15:02",
             recap: ("15:02", "Logged this morning's calls."))
        seat(&s, "globex-logger", .role, folder: "globex", window: loggersWindow, tab: 2, since: "15:09",
             recap: ("15:09", "Waiting for the next report."))
        if named { s.windowNames.setName("Clients", for: loggersWindow) }
        return s
    }

    /// The Agents screen's model for a scene, at the mockups' time.
    static func rosterModel(_ scene: RosterScene = rosterScene()) -> RosterModel {
        RosterModel(roster: scene.roster, files: scene.files, machine: "work-mac", now: rosterNow)
    }

    // MARK: Stats (Stats.dc.html)

    private static func places(_ rows: [(String, Double)]) -> [StatsScreenModel.Place] {
        let longest = rows.map(\.1).max() ?? 1
        return rows.map { .init(name: $0.0, time: Durations.figure($0.1 * 60), fraction: $0.1 / longest) }
    }

    static var statsToday: StatsScreenModel {
        StatsScreenModel(
            period: .today,
            figures: [
                .init(title: "Agents worked", value: "6 h 12 min", comparison: "Yesterday 4 h 50 min"),
                .init(title: "Waited on you", value: "48 min", comparison: "Yesterday 1 h 05 min"),
                .init(title: "Sessions started", value: "14", comparison: "Yesterday 11"),
                .init(title: "Most running at once", value: "5", comparison: "At 15:10"),
            ],
            hourMinutes: [0, 0, 0, 0, 0, 0, 0, 4, 12, 31, 44, 38, 9, 22, 47, 58, 41, 36, 18, 6, 0, 0, 0, 0],
            places: places([("integrator", 112), ("storefront", 100), ("debugger", 68), ("routines", 52), ("cto", 40)]))
    }

    static var statsWeek: StatsScreenModel {
        StatsScreenModel(
            period: .week,
            figures: [
                .init(title: "Agents worked", value: "38 h 40 min", comparison: "Previous 7 days 31 h 15 min"),
                .init(title: "Waited on you", value: "5 h 02 min", comparison: "Previous 7 days 6 h 30 min"),
                .init(title: "Sessions started", value: "83", comparison: "Previous 7 days 71"),
                .init(title: "Most running at once", value: "7", comparison: "On 26/11 at 11:20"),
            ],
            hourMinutes: [0, 0, 0, 0, 0, 0, 12, 40, 118, 236, 301, 284, 96, 170, 322, 348, 290, 214, 120, 61, 22, 8, 0, 0],
            places: places([("integrator", 640), ("storefront", 585), ("debugger", 410), ("webapp", 222), ("routines", 180)]))
    }

    // MARK: Comms (Comms.dc.html)

    /// The mockup's afternoon as node message records. `delivered` turns the
    /// one message that never arrived into an ordinary one.
    static func commsModel(delivered: Bool = false) -> CommsScreenModel {
        let here = "m_personal", work = "m_work", pi = "m_pi"
        var n = 0
        func msg(_ at: String, _ from: (String, String), _ to: (String, String), _ body: String,
                 state: String = "handed_off", tries: Int = 1) -> NodeMessage {
            n += 1
            return NodeMessage(id: "msg_\(n)", senderMachineId: from.0, senderAgentId: from.1,
                               recipientMachineId: to.0, recipientAgentId: to.1, body: body, state: state,
                               createdAt: Int64(clock(at).timeIntervalSince1970 * 1000), failureCode: nil,
                               attemptCount: tries, kind: "message")
        }
        let monitor = (here, "a_monitor"), comms = (here, "a_comms"), personal = (here, "a_personal")
        let integrator = (here, "a_integrator"), worker = (here, "a_worker"), bridge = (here, "a_bridge")
        let cto = (work, "a_cto"), brain = (pi, "a_brain")
        let messages = [
            msg("10:40", bridge, personal, "Which of the two fix branches goes first?"),
            msg("10:44", personal, bridge, "The queue fix. The other one waits for its review."),
            msg("10:51", bridge, personal, "Understood."),
            msg("10:58", personal, bridge, "Both are yours once the review lands."),
            msg("11:02", bridge, personal, "Two unmerged branches handed over"),
            msg("13:12", worker, integrator, "The one-chip filter branch is ready for you."),
            msg("13:20", integrator, worker, "Branch handed over, tests pass"),
            msg("14:40", personal, brain, "Send a test push from the Pi, please."),
            msg("14:44", brain, personal, "Sent."),
            msg("14:46", personal, brain, "Test push from the Pi arrived"),
            msg("14:50", monitor, cto, "Are you there? I have a question about the roles on the work Mac."),
            msg("14:54", monitor, cto, "Second send, in case the first was lost."),
            msg("14:57", monitor, cto, "How are the roles on the work Mac set up today: roster, folders, files, ledger format?",
                state: delivered ? "handed_off" : "queued", tries: delivered ? 1 : 8),
            msg("15:00", monitor, comms, "Messages to work-mac are not arriving. Can you look?"),
            msg("15:04", comms, monitor, "Found it: the receiver was not re-armed after the update."),
            msg("15:07", monitor, comms, "Thanks. Tell me when it is fixed."),
            msg("15:09", comms, monitor, "The fix is installed on this Mac"),
            msg("15:12", cto, monitor, "I can see you online now. Your earlier messages did not reach me. Please send your question again."),
            msg("15:13", monitor, cto, "Third send. How are the roles on the work Mac set up today?"),
            msg("15:15", cto, monitor, "One folder per role with CLAUDE.md, LEDGER.md and sessions. The log is last, newest at the bottom."),
            msg("15:48", cto, monitor, "Retired on work-mac: debug, globex, sentry. Left: nothing."),
        ]
        let names = [
            "m_personal/a_monitor": "agent-monitor", "m_personal/a_comms": "comms", "m_personal/a_personal": "personal",
            "m_personal/a_integrator": "integrator", "m_personal/a_worker": "catalog-filters-one-chip",
            "m_personal/a_bridge": "bridge", "m_work/a_cto": "cto", "m_pi/a_brain": "brain",
        ]
        return CommsScreenModel(
            nodeRunning: true, machine: "personal-mac", version: "0.2.4",
            peers: [CommsMachine(name: "work-mac", connected: true), CommsMachine(name: "pi", connected: true),
                    CommsMachine(name: "phone", connected: false)],
            conversations: CommsThreads.build(messages: messages, localMachineId: here, agentNames: names,
                                              machineNames: [here: "personal-mac", work: "work-mac", pi: "pi"]))
    }

    /// Settings → Comms node → Machines and permissions.
    static var commsAdmin: CommsAdminModel {
        CommsAdminModel(
            ready: true, version: "0.2.4", machineId: "m_a6e65fba19860403bd50d43e174adce7", name: "personal-mac",
            brokerURL: "https://comms.example.org", brokerConnected: true, receiver: "channel", serviceKey: "Configured",
            peers: [.init(id: "m_0f1d663b2adeab8c4cb73cef8b98bd9c", alias: "work-mac", allowMessages: true, allowHistory: true),
                    .init(id: "m_4b94209a48e6ba8725cbe892afe63e2e", alias: "pi", allowMessages: true, allowHistory: false),
                    .init(id: "m_7c1e0d5a9b3f4e6281a4c0d9e8f7b6a5", alias: "phone", allowMessages: true, allowHistory: false)],
            identities: [.init(alias: "personal", attached: true), .init(alias: "integrator", attached: true),
                         .init(alias: "acme-logger", attached: false)],
            staticFields: true)
    }

    // MARK: Settings (Settings.dc.html)

    static var settings: SettingsModel {
        SettingsModel(
            showBubbles: true, keepNamedWindows: true, showGrayAgents: false,
            corner: .topRight, display: "", displays: [], scale: 1.08,
            windows: [.init(id: workWindow, name: "Work", agents: 3),
                      .init(id: assistantsWindow, name: "Assistants", agents: 4),
                      .init(id: backgroundWindow, name: "Background", agents: 4)],
            unnamedWindows: 1, banner: true, sound: false,
            claudeHooks: true, codexHooks: true, cursor: false,
            machine: "personal-mac", nodeRunning: true,
            nodeStatus: SettingsModel.nodeStatus(version: "0.2.4", brokerConnected: true),
            receiver: SettingsModel.receiverName("channel"), paired: 3, jumpShortcuts: true)
    }
}
