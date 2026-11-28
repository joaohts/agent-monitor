import Foundation

// The pieces that keep the app quiet while nothing changes: how fast the
// shared duration clock has to tick, how the event log is read without
// holding its history, and what watches Claude Code's session registry.

// MARK: - Clock pace

/// How often the shared `DurationClock` has to tick, from what is on screen.
/// Pure, so the headless check can pin it down.
enum DurationPace {
    static let stopped: TimeInterval = 0
    static let seconds: TimeInterval = 1
    static let minutes: TimeInterval = 60

    /// The clock's interval for what its consumers asked: the fastest pace
    /// anyone wants, or stopped when nobody wants one.
    static func clock(wants: [TimeInterval]) -> TimeInterval {
        wants.filter { $0 > 0 }.min() ?? stopped
    }

    /// The bubbles. Only an agent's own pill shows a duration: "0:42" while it
    /// runs, "2 min" while it waits on the owner. Window pills and quiet
    /// agents show none, so they need no tick at all. `onScreen` false means
    /// the panel is up but cannot be seen (display asleep, screen locked):
    /// nobody reads seconds then, a tick a minute keeps it roughly right.
    static func bubbles(shown: Bool, onScreen: Bool = true, pills: [BubblePill]) -> TimeInterval {
        guard shown else { return stopped }
        var pace = stopped
        for pill in pills {
            guard case .agent(let a) = pill else { continue }
            switch a.state {
            case .running:
                pace = seconds
            case .needsYou where a.since != nil:
                if pace == stopped { pace = minutes }
            default:
                break
            }
        }
        if pace == seconds && !onScreen { return minutes }
        return pace
    }

    /// The roster and the tiles. `visible` is false while the window is
    /// closed, minimised or covered, or shows another screen.
    static func roster(visible: Bool, entries: [RosterEntry], now: Date) -> TimeInterval {
        guard visible, !entries.isEmpty else { return stopped }
        return entries.contains { $0.showsSeconds(at: now) } ? seconds : minutes
    }

    /// Whether a consumer that asked for `pace` redraws on a tick at `date`,
    /// having last drawn for `shown`. The clock runs at the fastest pace
    /// anyone asked for, so a per-minute consumer lets the seconds pass.
    static func takes(tick date: Date, shown: Date, pace: TimeInterval) -> Bool {
        guard pace > 0 else { return false }
        return pace <= seconds || date.timeIntervalSince(shown) >= 55
    }
}

// MARK: - Event log, read without keeping its history

/// The part of the event log the live fold still depends on. A `cleared`
/// event forgets its session entirely, so everything a session logged up to
/// its last `cleared` cannot change the result: only what came after is kept.
struct LiveTail {
    private var seq = 0
    private var bySession: [String: [(seq: Int, event: AgentEvent)]] = [:]

    mutating func add(_ event: AgentEvent) {
        seq += 1
        if event.event == .cleared {
            bySession.removeValue(forKey: event.sessionId)
        } else {
            bySession[event.sessionId, default: []].append((seq, event))
        }
    }

    /// What is left, in the order it was logged.
    var events: [AgentEvent] {
        bySession.values.joined().sorted { $0.seq < $1.seq }.map(\.event)
    }
}

enum EventLog {
    struct Loaded {
        var events: [AgentEvent] = []
        /// Bytes consumed, up to the last complete line.
        var offset: UInt64 = 0
        var inode: UInt64 = 0
    }

    /// Calls `body` with each complete line from `offset` on and returns the
    /// offset after the last one. A trailing partial line (a write caught
    /// mid-flush) is left for the next read. Reads in chunks, so the file is
    /// never in memory whole.
    static func forEachLine(in url: URL, from offset: UInt64, _ body: (Data) -> Void) -> UInt64 {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return offset }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil else { return offset }
        var consumed = offset
        var carry = Data()
        while let chunk = try? handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            carry.append(chunk)
            guard let lastNL = carry.lastIndex(of: 0x0A) else { continue }
            let complete = carry[carry.startIndex...lastNL]
            for line in complete.split(separator: 0x0A, omittingEmptySubsequences: true) {
                body(Data(line))
            }
            consumed += UInt64(complete.count)
            carry = Data(carry[carry.index(after: lastNL)...])
        }
        return consumed
    }

    static func inode(of url: URL) -> UInt64 {
        let attrs = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        return (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
    }

    /// The first read of the log, made off the main thread: decodes every
    /// line but keeps only the live tail.
    static func loadLiveTail(from url: URL) -> Loaded {
        var loaded = Loaded()
        loaded.inode = inode(of: url)
        var tail = LiveTail()
        let decoder = JSONDecoder()
        loaded.offset = forEachLine(in: url, from: 0) { line in
            if let event = try? decoder.decode(AgentEvent.self, from: line) { tail.add(event) }
        }
        loaded.events = tail.events
        return loaded
    }
}

// MARK: - Stats history

/// The decoded event log behind the Stats screen. Held only while that screen
/// is on show; each pass decodes just the lines appended since the last one,
/// and both the decoding and the adding up happen off the main thread.
final class StatsHistory: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [AgentEvent] = []
    private var offset: UInt64 = 0
    private var inode: UInt64 = 0

    /// Brings the history up to the end of the log and hands it to `body`.
    func withEvents<T>(from url: URL, _ body: ([AgentEvent]) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        let attrs = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let currentInode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        if currentInode != inode || size < offset {
            events = []
            offset = 0
        }
        inode = currentInode
        let decoder = JSONDecoder()
        offset = EventLog.forEachLine(in: url, from: offset) { line in
            if let event = try? decoder.decode(AgentEvent.self, from: line) { events.append(event) }
        }
        return body(events)
    }

    /// Drops the history; the next pass reads the log from the top.
    func release() {
        lock.lock(); defer { lock.unlock() }
        events = []
        offset = 0
        inode = 0
    }
}

// MARK: - Session registry reads

/// Which sessions Claude Code's registry holds, read tolerantly: a file can
/// be unreadable for a moment while it is rewritten, and reads follow the
/// registry's own changes, so two can land within the same rewrite. A
/// session is in the registry if this read found it, or any read of the last
/// `grace` seconds did, or the newest read older than that did. It leaves
/// only when a read at least `grace` old already lacked it.
struct RegistryReads {
    static let grace: TimeInterval = 10
    private var reads: [(at: Date, ids: Set<String>)] = []

    mutating func record(_ read: Set<String>, at now: Date) -> Set<String> {
        let cutoff = now.addingTimeInterval(-Self.grace)
        let anchor = reads.last { $0.at <= cutoff }
        reads = (anchor.map { [$0] } ?? []) + reads.filter { $0.at > cutoff }
        let registry = reads.reduce(read) { $0.union($1.ids) }
        reads.append((now, read))
        return registry
    }
}

// MARK: - Session registry watcher

/// Watches Claude Code's session registry (`~/.claude/sessions/<pid>.json`):
/// the folder for sessions coming and going, and each file, because a rename
/// with `/name` rewrites the file in place and fires no hook. Reports a burst
/// of changes once.
@MainActor
final class SessionRegistryWatcher {
    var onChange: (() -> Void)?

    private var directory: DispatchSourceFileSystemObject?
    private var files: [String: DispatchSourceFileSystemObject] = [:]
    private var pending = false

    /// Brings the watchers in line with the folder as just listed. Called on
    /// every read of the registry, so a folder that did not exist yet, or a
    /// file that was replaced, is picked up then.
    func watch(directory url: URL, files urls: [URL]) {
        if directory == nil {
            directory = source(for: url.path) { [weak self] gone in
                if gone { self?.directory?.cancel(); self?.directory = nil }
                self?.poke()
            }
        }
        let wanted = Set(urls.map(\.path))
        for (path, source) in files where !wanted.contains(path) {
            source.cancel()
            files.removeValue(forKey: path)
        }
        for path in wanted where files[path] == nil {
            files[path] = source(for: path) { [weak self] gone in
                if gone { self?.files.removeValue(forKey: path)?.cancel() }
                self?.poke()
            }
        }
    }

    /// Something that can carry a new name happened: read the registry again
    /// shortly, once for everything that arrives in the meantime.
    func poke() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            self.pending = false
            self.onChange?()
        }
    }

    var watchedCount: Int { files.count + (directory == nil ? 0 : 1) }

    private func source(for path: String, changed: @escaping (_ gone: Bool) -> Void) -> DispatchSourceFileSystemObject? {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        source.setEventHandler { [weak source] in
            let data = source?.data ?? []
            MainActor.assumeIsolated { changed(data.contains(.delete) || data.contains(.rename)) }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }
}
