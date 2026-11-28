import Foundation
import SQLite3

// MARK: - Pluggable session sources

/// A source of monitored agent sessions for one tool. Claude Code remains the
/// built-in hook-driven path inside `AgentStore`; every *other* tool plugs in by
/// conforming to this protocol and being registered in `AgentStore.providers`.
///
/// To add a new tool (Windsurf, Zed, …): add an `AgentSource` case, implement a
/// `SessionProvider` that reads that tool's storage and derives `[Agent]`, and
/// append it to the registry in `AgentStore.init`. Nothing in the view layer,
/// stats, bubbles, or notifications needs to change — they all key off `Agent`.
@MainActor
protocol SessionProvider: AnyObject {
    var source: AgentSource { get }
    /// Whether the tool is installed/usable on this machine (its storage exists).
    var isAvailable: Bool { get }
    /// Begin watching the tool's storage. Call `onChange` whenever the underlying
    /// state may have changed, so the store re-merges and re-renders.
    func start(onChange: @escaping () -> Void)
    func stop()
    /// A fresh snapshot of this provider's sessions, statuses derived as of `now`.
    /// Must be cheap — it runs on every merge/rebuild.
    func currentAgents(now: Date) -> [Agent]
    /// Bring this session's tool/window forward (row click-to-jump).
    func focus(agent: Agent)
    /// Hide the session until it's next touched (rows regenerate each poll, so a
    /// cleared event can't stick — the hide lives here).
    func dismiss(agent: Agent)
}

// MARK: - Cursor: read-only access to its SQLite session store

/// One composer (Cursor's chat/agent session) as surfaced by the lightweight
/// `composer.composerHeaders` index — enough to render a row without touching the
/// multi-hundred-MB blob table on the hot path.
struct CursorHeader {
    let composerId: String
    let name: String?
    let subtitle: String?
    let unifiedMode: String?
    let createdAtMs: Double?
    let lastUpdatedAtMs: Double?
    let hasBlockingPendingActions: Bool
    let isArchived: Bool
    let isDraft: Bool
    let cwd: String?
    // Subagent linkage (Cursor's "explore"/task sub-composers spawned by a parent).
    let parentComposerId: String?     // nil for top-level sessions
    let subagentType: String?         // e.g. "explore" — shown as the row's agent type
}

/// Read-only reader for Cursor's global SQLite store. Opens the DB `READONLY`
/// (Cursor itself is the writer; WAL mode lets us read committed state live) and
/// never writes. All access is best-effort: any failure returns empty/nil so the
/// monitor degrades gracefully when Cursor isn't installed or the schema shifts.
enum CursorReader {
    static var globalDBURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/Cursor/User/globalStorage/state.vscdb")
    }
    /// WAL sidecar — its mtime advances on every Cursor write, so we kqueue-watch
    /// it for liveness instead of polling the DB blindly.
    static var walURL: URL {
        URL(fileURLWithPath: globalDBURL.path + "-wal")
    }
    static var isAvailable: Bool {
        FileManager.default.fileExists(atPath: globalDBURL.path)
    }

    /// Opens the global DB read-only, runs `body`, and always closes. `body` gets
    /// nil if the DB couldn't be opened.
    private static func withDB<T>(_ body: (OpaquePointer?) -> T) -> T {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        let rc = sqlite3_open_v2(globalDBURL.path, &db, flags, nil)
        defer { if db != nil { sqlite3_close(db) } }
        guard rc == SQLITE_OK else { return body(nil) }
        sqlite3_busy_timeout(db, 200)
        return body(db)
    }

    /// Prepares `sql`, binds `bind` positionally, and invokes `row` (with the live
    /// statement handle) once per result row. Best-effort: any prepare failure is a
    /// silent no-op so a schema shift can't crash the monitor.
    private static func query(_ db: OpaquePointer?, _ sql: String,
                              bind: [String] = [],
                              _ row: (OpaquePointer) -> Void) {
        guard let db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        // SQLITE_TRANSIENT so SQLite copies the bound strings.
        let TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, v) in bind.enumerated() {
            sqlite3_bind_text(stmt, Int32(i + 1), v, -1, TRANSIENT)
        }
        while sqlite3_step(stmt) == SQLITE_ROW { row(stmt) }
    }

    private static func text(_ stmt: OpaquePointer, _ col: Int32) -> String? {
        guard let c = sqlite3_column_text(stmt, col) else { return nil }
        return String(cString: c)
    }

    /// The full header index — one cheap read of a single small JSON blob — parsed
    /// from an already-open connection so callers can batch other reads in the same
    /// `withDB` (see `readState`).
    private static func parseHeaders(_ db: OpaquePointer?) -> [CursorHeader] {
        var json: String?
        query(db, "SELECT value FROM ItemTable WHERE key='composer.composerHeaders' LIMIT 1") { stmt in
            json = text(stmt, 0)
        }
        guard let json,
              let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let all = obj["allComposers"] as? [[String: Any]] else { return [] }

        return all.compactMap { c in
            guard let id = c["composerId"] as? String else { return nil }
            // cwd: prefer the workspace identifier, fall back to the first tracked repo.
            var cwd: String?
            if let ws = c["workspaceIdentifier"] as? [String: Any],
               let uri = ws["uri"] as? [String: Any],
               let p = uri["fsPath"] as? String, !p.isEmpty {
                cwd = p
            } else if let repos = c["trackedGitRepos"] as? [[String: Any]],
                      let p = repos.first?["repoPath"] as? String, !p.isEmpty {
                cwd = p
            }
            let sub = c["subagentInfo"] as? [String: Any]
            return CursorHeader(
                composerId: id,
                name: (c["name"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                subtitle: (c["subtitle"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                unifiedMode: c["unifiedMode"] as? String,
                createdAtMs: (c["createdAt"] as? NSNumber)?.doubleValue,
                lastUpdatedAtMs: (c["lastUpdatedAt"] as? NSNumber)?.doubleValue,
                hasBlockingPendingActions: (c["hasBlockingPendingActions"] as? Bool) ?? false,
                isArchived: (c["isArchived"] as? Bool) ?? false,
                isDraft: (c["isDraft"] as? Bool) ?? false,
                cwd: cwd,
                parentComposerId: (sub?["parentComposerId"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                subagentType: (sub?["subagentTypeName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            )
        }
    }

    /// For the few recently-touched composers, returns whether each is actively
    /// generating. Uses json_extract so we never pull the (potentially multi-MB)
    /// composer blobs — just the status + the generating-bubble list shape.
    private static func generatingStates(_ db: OpaquePointer?, ids: [String]) -> [String: Bool] {
        guard !ids.isEmpty else { return [:] }
        var result: [String: Bool] = [:]
        for id in ids {
            query(db, """
                SELECT json_extract(value,'$.status'),
                       json_extract(value,'$.generatingBubbleIds')
                FROM cursorDiskKV WHERE key=? LIMIT 1
                """, bind: ["composerData:\(id)"]) { stmt in
                let status = text(stmt, 0)
                let gen = text(stmt, 1)
                let genActive = (gen != nil && gen != "[]" && gen != "null" && !(gen ?? "").isEmpty)
                result[id] = (status == "generating") || genActive
            }
        }
        return result
    }

    /// One DB open per refresh: parse the header index, then read the generating
    /// state of just the composers `isRecent` accepts (only recently-touched ones
    /// can be mid-generation). Folding both reads into a single connection keeps the
    /// hot path to one open/close instead of two.
    static func readState(isRecent: (CursorHeader) -> Bool)
        -> (headers: [CursorHeader], generating: [String: Bool]) {
        withDB { db in
            let headers = parseHeaders(db)
            let ids = headers.filter(isRecent).map(\.composerId)
            return (headers, generatingStates(db, ids: ids))
        }
    }
}

// MARK: - Codex: read-only access to its thread registry

/// Reads explicit names set on Codex threads. Titles are deliberately excluded:
/// they are generated from the first prompt and belong in the subtitle, not in the
/// user-controlled name slot.
enum CodexReader {
    static var stateDBURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".codex/state_5.sqlite")
    }

    static func sessionNames() -> [String: String] {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(stateDBURL.path, &db, flags, nil) == SQLITE_OK,
              let db else {
            if db != nil { sqlite3_close(db) }
            return [:]
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db,
                "SELECT id, name FROM threads WHERE name IS NOT NULL AND trim(name) <> ''",
                -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return [:] }
        defer { sqlite3_finalize(stmt) }

        var result: [String: String] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW,
              let idBytes = sqlite3_column_text(stmt, 0),
              let nameBytes = sqlite3_column_text(stmt, 1) {
            let name = String(cString: nameBytes).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { result[String(cString: idBytes)] = name }
        }
        return result
    }
}

/// `SessionProvider` for Cursor. Polls the global SQLite store (kqueue-driven on
/// the WAL sidecar, plus a slow heartbeat for time-based staleness) and derives
/// the same `Agent`/`AgentStatus` model the rest of the app already renders.
///
/// Cursor has no hooks, so status is reconstructed from the header index:
///   running       — composer is generating and the WAL was touched recently
///   away          — generating but the store has been silent past the away cutoff
///   needsAttention — hasBlockingPendingActions (waiting on the user)
///   idle          — finished and recently active
///   inactive      — finished and silent past the inactive cutoff
@MainActor
final class CursorProvider: SessionProvider {
    let source: AgentSource = .cursor
    var isAvailable: Bool { CursorReader.isAvailable }

    // Cursor keeps every composer forever (85+ here), so surfacing them all would
    // swamp the list with long-dead sessions. Show only those touched within this
    // window; anything active is recent by definition. (Claude self-prunes via
    // SessionEnd/dismiss; Cursor rows are regenerated each poll, so dismiss can't
    // stick yet — a recency cutoff keeps the list relevant. Per-row hide is Fase 2.)
    private let lookbackSec: TimeInterval = 12 * 3600

    private var onChange: (() -> Void)?
    private var walWatcher: DispatchSourceFileSystemObject?
    private var heartbeat: DispatchSourceTimer?
    private var debounce: DispatchWorkItem?
    // Sticky run-start per composer so the duration timer doesn't reset every poll.
    private var runStart: [String: Date] = [:]
    // Dismissed composers: id → the lastUpdatedAt (ms) at dismissal. The row stays
    // hidden until the composer is touched again (lastUpdatedAt advances past it),
    // mirroring how a Claude session reappears on a new event. Persisted.
    private var dismissed: [String: Double] = [:]
    // Cache of the last DB read, refreshed only when the store's mtime advances.
    // rebuildView() fires on every Claude transcript write and on the 30s heartbeat;
    // without this, each of those would re-open SQLite and re-parse the 85+ composer
    // header blob on the main thread even when nothing in Cursor changed. Time-based
    // status transitions still recompute every call from `now` against this cache.
    private var cachedHeaders: [CursorHeader] = []
    private var cachedGenerating: [String: Bool] = [:]
    private var cacheMtime: Date?

    private var dismissedURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".claude/agent-monitor-cursor-dismissed.json")
    }

    func start(onChange: @escaping () -> Void) {
        self.onChange = onChange
        loadDismissed()
        armWalWatcher()
        // Heartbeat: time-based transitions (idle→inactive) have no write to ride
        // on, so re-evaluate periodically. Cheap — one small blob read.
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 30, repeating: 30, leeway: .seconds(5))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            // If the WAL didn't exist at startup (Cursor closed / already
            // checkpointed) armWalWatcher bailed and nothing re-armed it. Retry here
            // so we regain kqueue liveness once Cursor writes a WAL, instead of being
            // stuck on this 30s heartbeat forever.
            if self.walWatcher == nil { self.armWalWatcher() }
            self.onChange?()
        }
        heartbeat = t
        t.resume()
    }

    func stop() {
        walWatcher?.cancel(); walWatcher = nil
        heartbeat?.cancel(); heartbeat = nil
        debounce?.cancel(); debounce = nil
    }

    /// Watches the WAL sidecar; a write means Cursor changed something. Debounced
    /// so a burst of frames during generation collapses into one rebuild. Re-arms
    /// itself if the WAL is checkpointed away (delete/rename).
    private func armWalWatcher() {
        walWatcher?.cancel(); walWatcher = nil
        let path = CursorReader.walURL.path
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            if src.data.contains(.delete) || src.data.contains(.rename) {
                src.cancel()
                // WAL rotated; re-arm shortly so we keep getting liveness events.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.armWalWatcher() }
            }
            self.scheduleRebuild()
        }
        src.setCancelHandler { close(fd) }
        walWatcher = src
        src.resume()
    }

    private func scheduleRebuild() {
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onChange?() }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// Stamps the dismissal at the composer's lastUpdatedAt; the row re-shows once
    /// it's touched again (lastUpdatedAt advances past the stamp).
    func dismiss(agent: Agent) {
        let lastUpdatedMs = (ISO8601.formatter.date(from: agent.lastUpdate) ?? Date())
            .timeIntervalSince1970 * 1000
        dismissed[agent.id] = lastUpdatedMs
        saveDismissed()
        onChange?()
    }

    /// Best-effort: open the project folder in Cursor (no public deep-link to a
    /// specific composer).
    func focus(agent: Agent) {
        guard let cwd = agent.cwd, !cwd.isEmpty else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", "Cursor", cwd]
        try? p.run()
    }

    private func loadDismissed() {
        guard let data = try? Data(contentsOf: dismissedURL),
              let m = try? JSONDecoder().decode([String: Double].self, from: data) else { return }
        dismissed = m
    }
    private func saveDismissed() {
        if let data = try? JSONEncoder().encode(dismissed) { try? data.write(to: dismissedURL) }
    }

    /// mtime of the store — the max of the DB file and its WAL sidecar. Advances on
    /// every Cursor write and on checkpoint, so it's a sound "did anything change?"
    /// token for the cache. nil only if the store is gone (Cursor uninstalled).
    private func storeMtime() -> Date? {
        let fm = FileManager.default
        let db = (try? fm.attributesOfItem(atPath: CursorReader.globalDBURL.path))?[.modificationDate] as? Date
        let wal = (try? fm.attributesOfItem(atPath: CursorReader.walURL.path))?[.modificationDate] as? Date
        switch (db, wal) {
        case let (d?, w?): return max(d, w)
        default:           return db ?? wal
        }
    }

    /// Re-reads the store only when its mtime advanced; otherwise the cache is reused
    /// and just re-evaluated against `now`. Also prunes dismissals for composers
    /// Cursor no longer keeps, so that map can't grow unbounded.
    private func refreshCacheIfChanged(now: Date) {
        let mtime = storeMtime()
        if let mtime, mtime == cacheMtime { return }
        let away = AgentStore.awayThresholdSec
        let (headers, generating) = CursorReader.readState { h in
            now.timeIntervalSince1970 - ((h.lastUpdatedAtMs ?? 0) / 1000) < away * 2
        }
        cachedHeaders = headers
        cachedGenerating = generating
        cacheMtime = mtime
        let live = Set(headers.map(\.composerId))
        let pruned = dismissed.filter { live.contains($0.key) }
        if pruned.count != dismissed.count { dismissed = pruned; saveDismissed() }
    }

    func currentAgents(now: Date) -> [Agent] {
        refreshCacheIfChanged(now: now)
        let headers = cachedHeaders.filter { h in
            // Real, non-archived sessions only.
            guard !h.isArchived, !h.isDraft else { return false }
            // A usable timestamp (lastUpdatedAt, or createdAt for subagents that
            // never got one) filters out empty drafts and bounds recency.
            guard let ms = h.lastUpdatedAtMs ?? h.createdAtMs else { return false }
            guard now.timeIntervalSince1970 - ms / 1000 < lookbackSec else { return false }
            // Stay hidden until touched again after a dismiss.
            if let dms = dismissed[h.composerId], ms <= dms { return false }
            return true
        }
        let away = AgentStore.awayThresholdSec
        let inactive = AgentStore.inactiveThresholdSec
        let generating = cachedGenerating

        var agents: [Agent] = []
        var liveIds = Set<String>()
        for h in headers {
            let lastMs = h.lastUpdatedAtMs ?? h.createdAtMs ?? 0
            let last = Date(timeIntervalSince1970: lastMs / 1000)
            let age = now.timeIntervalSince(last)
            let isGen = generating[h.composerId] ?? false

            let status: AgentStatus
            if h.hasBlockingPendingActions {
                status = .needsAttention
            } else if isGen {
                status = age > away ? .away : .running
            } else {
                status = age > inactive ? .inactive : .idle
            }

            // Maintain a sticky run-start so the elapsed timer is stable across polls.
            var runStartedAt: Date?
            var accumulated: Double = 0
            if status == .running {
                liveIds.insert(h.composerId)
                let start = runStart[h.composerId] ?? now
                runStart[h.composerId] = start
                runStartedAt = start
            } else {
                runStart[h.composerId] = nil
                // Freeze a representative duration for finished/blocked sessions.
                if let created = h.createdAtMs { accumulated = max(0, (lastMs - created) / 1000) }
            }

            let createdDate = Date(timeIntervalSince1970: (h.createdAtMs ?? lastMs) / 1000)
            var a = Agent(
                id: h.composerId,
                cwd: h.cwd,
                status: status,
                firstSeen: ISO8601.formatter.string(from: createdDate),
                lastUpdate: ISO8601.formatter.string(from: last),
                lastMessage: nil,
                transcriptPath: nil
            )
            a.source = .cursor
            a.generatedTitle = h.name
            a.liveStatus = (status == .running) ? h.subtitle : nil
            a.accumulatedSeconds = accumulated
            a.runStartedAt = runStartedAt
            // Subagent linkage: group under the parent composer and label by type.
            a.parentSessionId = h.parentComposerId
            a.agentType = h.subagentType
            // No real model id; surface the conversation mode (agent/chat) instead
            // so the row's identifier slot reads sensibly rather than a UUID prefix.
            a.model = h.unifiedMode
            agents.append(a)
        }
        // Drop run-starts for composers no longer live so the map can't grow.
        runStart = runStart.filter { liveIds.contains($0.key) }
        return agents
    }
}
