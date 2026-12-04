import Foundation

/// Checks the pure pieces that keep the app quiet while nothing changes: the
/// duration clock's pace for what is on show, the live tail of the event log,
/// the incremental reads behind startup and stats, the comms stream's restart
/// delay and the session registry watcher. The only files involved are
/// temporary ones this check writes itself.
@main
struct ValidateLoad {
    static var failures = 0

    static func check(_ ok: Bool, _ what: String, line: UInt = #line) {
        if !ok { failures += 1; print("FAIL (line \(line)): \(what)") }
    }

    static func event(_ kind: AgentEventKind, _ sid: String, _ ts: String, cwd: String? = nil) -> AgentEvent {
        AgentEvent(event: kind, sessionId: sid, cwd: cwd, ts: ts, message: nil, transcriptPath: nil)
    }

    static func line(_ e: AgentEvent) -> String {
        String(data: try! JSONEncoder().encode(e), encoding: .utf8)! + "\n"
    }

    @MainActor
    static func main() {
        // ── Comms events: message traffic does not ask the node for everything ──
        let chunk = Data("{\"type\":\"messages\"}\n{\"type\":\"messages\"}\n".utf8)
        check(CommsNodeEventObserver.eventTypes(in: chunk) == ["messages"], "event types are read from the stream")
        check(CommsNodeEventObserver.eventTypes(in: Data("{\"type\":\"agents\"}\nhalf a li".utf8)) == ["agents", ""],
              "a line that cannot be read counts as unknown")
        check(!CommsNodeModel.needsEverything(["messages"]), "messages alone: agents and sessions are not asked for")
        check(CommsNodeModel.needsEverything(["messages", "agents"]), "an agents event asks for everything")
        check(CommsNodeModel.needsEverything([""]), "an unknown event asks for everything")
        check(CommsNodeModel.needsEverything([]), "a restarted stream asks for everything")
        check(CommsNodeModel.eventDelay(sinceLast: 100) == 0.3, "a lone event is acted on after a short moment")
        check(CommsNodeModel.eventDelay(sinceLast: 0.5) == 1.5, "events in a row: one refresh per interval")

        // ── The clock runs at the fastest pace anyone asked for, or not at all ──
        check(DurationPace.clock(wants: []) == 0, "nobody asks: stopped")
        check(DurationPace.clock(wants: [0, 0]) == 0, "everyone hidden: stopped")
        check(DurationPace.clock(wants: [60]) == 60, "minutes only")
        check(DurationPace.clock(wants: [60, 1]) == 1, "one consumer shows seconds")
        check(DurationPace.clock(wants: [0, 60]) == 60, "a hidden consumer does not stop the other")

        // ── Bubbles ──
        let quiet = Fixtures.bubblesQuiet.pills
        let working = Fixtures.bubblesWorking.pills
        let needsYou = Fixtures.bubblesNeedsYou.pills
        check(DurationPace.bubbles(shown: true, pills: quiet) == 0, "quiet window pills show no duration: no tick")
        check(DurationPace.bubbles(shown: true, pills: Fixtures.bubblesClients(gray: true).pills) == 0,
              "a dimmed window pill needs no tick")
        check(DurationPace.bubbles(shown: true, pills: working) == 1, "a running pill ticks each second")
        check(DurationPace.bubbles(shown: true, pills: needsYou) == 60, "a waiting pill ticks each minute")
        check(DurationPace.bubbles(shown: true, pills: needsYou + working) == 1, "running wins over waiting")
        check(DurationPace.bubbles(shown: false, pills: working) == 0, "hidden bubbles never tick")
        check(DurationPace.bubbles(shown: true, pills: []) == 0, "no pills, no tick")
        check(DurationPace.bubbles(shown: true, onScreen: false, pills: working) == 60,
              "an unseen panel drops from seconds to minutes")
        check(DurationPace.bubbles(shown: true, onScreen: false, pills: quiet) == 0, "and stays stopped when quiet")
        // Every pill that draws a duration is covered by a tick, and only those.
        for pills in [quiet, working, needsYou, Fixtures.bubblesUnnamedWindow.pills] {
            let drawsDuration = pills.contains { pill in
                if case .agent(let a) = pill { return a.durationText(at: Date()) != nil }
                return false
            }
            check((DurationPace.bubbles(shown: true, pills: pills) > 0) == drawsDuration,
                  "a tick exactly when some pill draws a duration")
        }

        // ── Roster and tiles ──
        let now = Fixtures.rosterNow
        let entries = Fixtures.rosterScene().roster.entries
        let anySeconds = entries.contains { $0.showsSeconds(at: now) }
        check(DurationPace.roster(visible: true, entries: entries, now: now) == (anySeconds ? 1 : 60),
              "the roster ticks each second only while a row shows seconds")
        let later = now.addingTimeInterval(3 * 3600)
        check(!entries.contains { $0.showsSeconds(at: later) }
              && DurationPace.roster(visible: true, entries: entries, now: later) == 60,
              "minutes once every row is past its first minute")
        check(DurationPace.roster(visible: false, entries: entries, now: now) == 0,
              "window closed, minimised, covered or on another screen: stopped")
        check(DurationPace.roster(visible: true, entries: [], now: now) == 0, "an empty roster needs no tick")

        // ── A per-minute consumer lets the seconds pass ──
        let drawn = Date(timeIntervalSince1970: 1_000_000)
        check(DurationPace.takes(tick: drawn.addingTimeInterval(1), shown: drawn, pace: 1), "seconds: every tick")
        check(!DurationPace.takes(tick: drawn.addingTimeInterval(1), shown: drawn, pace: 60), "minutes: not the next second")
        check(!DurationPace.takes(tick: drawn.addingTimeInterval(30), shown: drawn, pace: 60), "minutes: not half a minute in")
        check(DurationPace.takes(tick: drawn.addingTimeInterval(58), shown: drawn, pace: 60), "minutes: the tick that is due")
        check(!DurationPace.takes(tick: drawn.addingTimeInterval(600), shown: drawn, pace: 0), "stopped: never")

        // ── Live tail: nothing a session logged up to its last `cleared` survives ──
        let log: [AgentEvent] = [
            event(.idle, "a", "2026-11-28T10:00:00Z"),
            event(.started, "b", "2026-11-28T10:00:01Z"),
            event(.started, "a", "2026-11-28T10:00:02Z"),
            event(.cleared, "a", "2026-11-28T10:00:03Z"),
            event(.stopped, "b", "2026-11-28T10:00:04Z"),
            event(.idle, "a", "2026-11-28T10:00:05Z"),
            event(.idle, "c", "2026-11-28T10:00:06Z"),
            event(.cleared, "c", "2026-11-28T10:00:07Z"),
            event(.started, "a", "2026-11-28T10:00:08Z"),
            event(.awayEnd, "c", "2026-11-28T10:00:09Z"),
        ]
        var tail = LiveTail()
        for e in log { tail.add(e) }
        let kept = tail.events.map { "\($0.sessionId):\($0.event.rawValue)@\($0.ts.suffix(3))" }
        check(kept == ["b:started@01Z", "b:stopped@04Z", "a:idle@05Z", "a:started@08Z", "c:away_end@09Z"],
              "only what follows each session's last cleared, in log order — got \(kept)")

        // ── Reading the log in pieces ──
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("am-load-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("agents.jsonl")
        let text = log.map(line).joined()
        try! (text + "{\"event\":\"idle\",\"session_id\":\"par").write(to: url, atomically: true, encoding: .utf8)

        let loaded = EventLog.loadLiveTail(from: url)
        check(loaded.offset == UInt64(text.utf8.count), "a half-written last line is left for the next read")
        check(loaded.events.count == 5, "the first read keeps the live tail — got \(loaded.events.count)")
        check(loaded.inode != 0 && loaded.inode == EventLog.inode(of: url), "and reports the file it read")

        var seen = 0
        let again = EventLog.forEachLine(in: url, from: loaded.offset) { _ in seen += 1 }
        check(seen == 0 && again == loaded.offset, "nothing new: nothing read")

        // A log larger than one chunk, with lines straddling the chunk edges.
        let big = dir.appendingPathComponent("big.jsonl")
        let filler = String(repeating: "x", count: 900)
        var bigText = ""
        for i in 0..<700 { bigText += line(event(.started, "s\(i)", "2026-11-28T10:00:00Z", cwd: filler)) }
        try! bigText.write(to: big, atomically: true, encoding: .utf8)
        var bigLines = 0, bad = 0
        let end = EventLog.forEachLine(in: big, from: 0) { data in
            bigLines += 1
            if (try? JSONDecoder().decode(AgentEvent.self, from: data)) == nil { bad += 1 }
        }
        check(bigText.utf8.count > 512 * 1024 && bigLines == 700 && bad == 0 && end == UInt64(bigText.utf8.count),
              "every line of a multi-chunk log arrives whole — \(bigLines) lines, \(bad) broken")

        // ── Stats history: extending it gives what a full pass gives ──
        let statsURL = dir.appendingPathComponent("stats.jsonl")
        let day: [AgentEvent] = [
            event(.idle, "a", "2026-11-28T10:00:00Z", cwd: "/p/one"),
            event(.started, "a", "2026-11-28T10:00:10Z", cwd: "/p/one"),
            event(.stopped, "a", "2026-11-28T10:05:10Z"),
            event(.idle, "b", "2026-11-28T10:06:00Z", cwd: "/p/two"),
            event(.started, "b", "2026-11-28T10:06:30Z", cwd: "/p/two"),
            event(.needsAttention, "b", "2026-11-28T10:07:30Z"),
            event(.cleared, "b", "2026-11-28T10:09:30Z"),
        ]
        let statsNow = ISO8601.formatter.date(from: "2026-11-28T12:00:00Z")!
        func pass(_ history: StatsHistory) -> (count: Int, stats: PeriodStats) {
            history.withEvents(from: statsURL) { events in
                (events.count, StatsCompute.compute(events: events, period: .week, now: statsNow))
            }
        }
        try! day.prefix(3).map(line).joined().write(to: statsURL, atomically: true, encoding: .utf8)
        let history = StatsHistory()
        let first = pass(history)
        check(first.count == 3 && first.stats.current.totalRunningSec == 300 && first.stats.current.sessionsCreated == 1,
              "first pass — \(first.count) events, ran \(first.stats.current.totalRunningSec)s")
        let handle = try! FileHandle(forWritingTo: statsURL)
        _ = try! handle.seekToEnd()
        try! handle.write(contentsOf: Data(day.dropFirst(3).map(line).joined().utf8))
        try! handle.close()
        let second = pass(history)
        let full = StatsCompute.compute(events: day, period: .week, now: statsNow)
        check(second.count == day.count && second.stats == full && second.stats.current.totalRunningSec == 360,
              "appended lines extend the history to the full result — ran \(second.stats.current.totalRunningSec)s")
        check(pass(history).count == day.count, "nothing appended: nothing decoded twice")
        // A replaced (shorter) log starts over instead of adding to the old one.
        try! day.prefix(3).map(line).joined().write(to: statsURL, atomically: true, encoding: .utf8)
        check(pass(history).count == 3, "a replaced log is read from the top")
        history.release()
        check(pass(history).count == 3, "a released history is read again in full")

        // ── Registry reads: a session leaves only after a read a grace period old lacked it ──
        let t0 = Date(timeIntervalSince1970: 2_000_000)
        var reads = RegistryReads()
        check(reads.record(["a", "b"], at: t0) == ["a", "b"], "the first read is the registry")
        check(reads.record(["a"], at: t0.addingTimeInterval(300)) == ["a", "b"],
              "missing from one read (a file caught mid-rewrite): still there")
        check(reads.record(["a"], at: t0.addingTimeInterval(300.01)) == ["a", "b"],
              "missing from two reads in the same instant: still there")
        check(reads.record(["a"], at: t0.addingTimeInterval(305)) == ["a", "b"], "and within the grace period")
        check(reads.record(["a"], at: t0.addingTimeInterval(300 + RegistryReads.grace + 1)) == ["a"],
              "gone once a read a grace period old lacked it too")
        check(reads.record(["a", "b"], at: t0.addingTimeInterval(400)) == ["a", "b"], "a session that comes back is back")
        var flicker = RegistryReads()
        _ = flicker.record(["a", "b"], at: t0)
        _ = flicker.record(["a"], at: t0.addingTimeInterval(60))
        check(flicker.record(["a", "b"], at: t0.addingTimeInterval(61)) == ["a", "b"]
              && flicker.record(["a", "b"], at: t0.addingTimeInterval(75)) == ["a", "b"],
              "a file unreadable once and readable again never leaves")

        // ── The comms stream is retried ever more slowly while it keeps ending ──
        var delay = CommsNodeEventObserver.firstRestartDelay
        var delays: [TimeInterval] = []
        for _ in 0..<9 {
            delays.append(delay)
            delay = CommsNodeEventObserver.nextRestartDelay(after: delay, streamLasted: 0.1)
        }
        check(delays == [3, 6, 12, 24, 48, 96, 192, 300, 300], "3 s doubling up to 5 min — got \(delays)")
        check(CommsNodeEventObserver.nextRestartDelay(after: 300, streamLasted: 3600) == 3,
              "a stream that lasted is retried promptly")

        // ── The session registry watcher follows the folder as listed ──
        let sessions = dir.appendingPathComponent("sessions")
        let watcher = SessionRegistryWatcher()
        watcher.watch(directory: sessions, files: [])
        check(watcher.watchedCount == 0, "a folder that does not exist yet is not watched")
        try! FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let one = sessions.appendingPathComponent("101.json"), two = sessions.appendingPathComponent("102.json")
        try! "{}".write(to: one, atomically: true, encoding: .utf8)
        try! "{}".write(to: two, atomically: true, encoding: .utf8)
        watcher.watch(directory: sessions, files: [one, two])
        check(watcher.watchedCount == 3, "the folder and each session file — got \(watcher.watchedCount)")
        watcher.watch(directory: sessions, files: [one, two])
        check(watcher.watchedCount == 3, "listing again adds nothing")
        watcher.watch(directory: sessions, files: [two])
        check(watcher.watchedCount == 2, "a session that left is no longer watched")
        var reported = 0
        watcher.onChange = { reported += 1 }
        watcher.poke(); watcher.poke(); watcher.poke()
        RunLoop.main.run(until: Date().addingTimeInterval(1.6))
        check(reported == 1, "a burst is reported once — got \(reported)")
        try! "{\"name\":\"renamed\"}".data(using: .utf8)!.write(to: two)   // in place, as /name does
        RunLoop.main.run(until: Date().addingTimeInterval(1.6))
        check(reported == 2, "a session file rewritten in place is reported — got \(reported)")
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        check(reported == 2, "and nothing is reported while nothing changes — got \(reported)")

        if failures == 0 { print("load: all checks passed") }
        exit(failures == 0 ? 0 : 1)
    }
}
