import Foundation

// MARK: - Stats (plain values)

/// The three periods of the Stats screen.
enum StatsPeriod: String, CaseIterable, Identifiable {
    case today, week, month
    var id: Self { self }

    var label: String {
        switch self {
        case .today: return "Today"
        case .week:  return "7 days"
        case .month: return "30 days"
        }
    }

    /// Calendar days covered, today included.
    var days: Int {
        switch self {
        case .today: return 1
        case .week:  return 7
        case .month: return 30
        }
    }

    /// How the comparison line names the period before this one.
    var previousLabel: String {
        switch self {
        case .today: return "Yesterday"
        case .week:  return "Previous 7 days"
        case .month: return "Previous 30 days"
        }
    }
}

/// What one stretch of time adds up to.
struct WindowStats: Equatable {
    var sessionsCreated = 0
    var totalRunningSec = 0.0
    var totalNeedsAttentionSec = 0.0
    var maxConcurrentRunning = 0
    /// When `maxConcurrentRunning` was first reached.
    var peakAt: Date? = nil
    /// Running seconds per session folder.
    var runningPerProject: [String: Double] = [:]
    /// Running seconds by local hour of day (0…23).
    var runningPerHour: [Int: Double] = [:]
}

/// A period and the one before it.
struct PeriodStats: Equatable {
    var current = WindowStats()
    var previous = WindowStats()
}

enum StatsCompute {
    /// A period ends now and starts at midnight `days - 1` days ago; the one
    /// before it is the same number of whole days, ending where this starts.
    static func windows(for period: StatsPeriod, now: Date,
                        calendar: Calendar = .current) -> (current: DateInterval, previous: DateInterval) {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -(period.days - 1), to: today) ?? today
        let before = calendar.date(byAdding: .day, value: -period.days, to: start) ?? start
        return (DateInterval(start: start, end: max(start, now)), DateInterval(start: before, end: start))
    }

    /// The oldest event a period's numbers can depend on: the start of the
    /// period before it, and a day more so that sessions already running at
    /// that moment are known.
    static func historyStart(for period: StatsPeriod, now: Date, calendar: Calendar = .current) -> Date {
        windows(for: period, now: now, calendar: calendar).previous.start.addingTimeInterval(-86_400)
    }

    static func compute(events: [AgentEvent], period: StatsPeriod, now: Date = Date(),
                        calendar: Calendar = .current) -> PeriodStats {
        let w = windows(for: period, now: now, calendar: calendar)
        let stats = compute(events: events, windows: [w.current, w.previous], now: now, calendar: calendar)
        return PeriodStats(current: stats[0], previous: stats[1])
    }

    /// One chronological pass over the events that adds up every window at
    /// once: a state machine per session, and a "currently running" set for
    /// how many ran at the same time.
    static func compute(events: [AgentEvent], windows: [DateInterval], now: Date = Date(),
                        calendar: Calendar = .current) -> [WindowStats] {
        var ws = Array(repeating: WindowStats(), count: windows.count)

        // A session that sits in one state for longer than this with no event
        // was abandoned (machine asleep, or its closing hook was lost), not
        // active for the whole span. Clipping keeps the damage to this much.
        let maxIntervalSec: TimeInterval = 2 * 3600

        var sessionState: [String: AgentStatus] = [:]
        var sessionSince: [String: Date] = [:]
        var sessionCwd: [String: String] = [:]
        var runningSet: Set<String> = []
        var runningSince: Date? = nil

        /// The part of [from, to] that falls in window `i`, clipped and never
        /// past `now`.
        func clip(_ i: Int, from: Date, to: Date) -> (Date, Date)? {
            let capped = min(to, from.addingTimeInterval(maxIntervalSec))
            let lo = max(from, windows[i].start)
            let hi = min(capped, windows[i].end, now)
            return lo < hi ? (lo, hi) : nil
        }

        func addHourBuckets(into i: Int, from lo: Date, to hi: Date) {
            var cursor = lo
            while cursor < hi {
                let comps = calendar.dateComponents([.year, .month, .day, .hour], from: cursor)
                let hourStart = calendar.date(from: comps) ?? cursor
                let hourEnd = calendar.date(byAdding: .hour, value: 1, to: hourStart) ?? hi
                let chunkEnd = min(hi, hourEnd)
                guard chunkEnd > cursor else { break }
                ws[i].runningPerHour[comps.hour ?? 0, default: 0] += chunkEnd.timeIntervalSince(cursor)
                cursor = chunkEnd
            }
        }

        func addStateTime(_ state: AgentStatus, sid: String, from: Date, to: Date) {
            guard state == .running || state == .needsAttention else { return }
            for i in windows.indices {
                guard let (lo, hi) = clip(i, from: from, to: to) else { continue }
                let dur = hi.timeIntervalSince(lo)
                if state == .running {
                    ws[i].totalRunningSec += dur
                    if let cwd = sessionCwd[sid], !cwd.isEmpty {
                        ws[i].runningPerProject[cwd, default: 0] += dur
                    }
                    addHourBuckets(into: i, from: lo, to: hi)
                } else {
                    ws[i].totalNeedsAttentionSec += dur
                }
            }
        }

        func addConcurrency(level: Int, from: Date, to: Date) {
            guard level > 0, from < to else { return }
            for i in windows.indices {
                guard let (lo, _) = clip(i, from: from, to: to) else { continue }
                if level > ws[i].maxConcurrentRunning {
                    ws[i].maxConcurrentRunning = level
                    ws[i].peakAt = lo
                }
            }
        }

        let dated: [(Date, AgentEvent)] = events.compactMap { ev in
            ISO8601.formatter.date(from: ev.ts).map { ($0, ev) }
        }.sorted { $0.0 < $1.0 }

        for (t, ev) in dated {
            let sid = ev.sessionId

            if let since = runningSince {
                addConcurrency(level: runningSet.count, from: since, to: t)
            }
            if let cwd = ev.cwd, !cwd.isEmpty { sessionCwd[sid] = cwd }
            if let oldState = sessionState[sid], let since = sessionSince[sid] {
                addStateTime(oldState, sid: sid, from: since, to: t)
            }
            let oldState = sessionState[sid]

            let newState: AgentStatus?
            var sessionCreated = false
            // Subagents count toward the time totals (their folder is the
            // parent's) but are not sessions the owner started.
            let isSubagent = ev.agentType != nil
            switch ev.event {
            case .idle:
                newState = .idle
                if oldState == nil && !isSubagent { sessionCreated = true }
            case .started:           newState = .running
            case .needsAttention:    newState = .needsAttention
            case .stopped:           newState = .idle
            case .apiError:          newState = .apiError
            case .cleared:           newState = nil
            // The app's own continuation events only move a session that is
            // being tracked; a stray one after the session ended must not
            // bring it back into a state that never ends.
            case .awayStart:         newState = (oldState == nil) ? nil : .away
            case .awayEnd:           newState = (oldState == nil) ? nil : .running
            case .needsAttentionEnd: newState = (oldState == nil) ? nil : .running
            case .inactiveStart:     newState = (oldState == nil) ? nil : .inactive
            case .alias:             newState = oldState
            }
            if let new = newState {
                sessionState[sid] = new
                sessionSince[sid] = t
            } else {
                sessionState.removeValue(forKey: sid)
                sessionSince.removeValue(forKey: sid)
            }

            let wasRun = oldState == .running
            let nowRun = newState == .running
            if wasRun != nowRun {
                if nowRun { runningSet.insert(sid) } else { runningSet.remove(sid) }
            }
            runningSince = t

            if sessionCreated {
                for i in windows.indices where t >= windows[i].start && t < windows[i].end && t <= now {
                    ws[i].sessionsCreated += 1
                }
            }
        }

        // From the last event up to now.
        if let since = runningSince {
            addConcurrency(level: runningSet.count, from: since, to: now)
        }
        for (sid, state) in sessionState {
            if let since = sessionSince[sid] {
                addStateTime(state, sid: sid, from: since, to: now)
            }
        }
        return ws
    }
}

// MARK: - What the Stats screen draws

struct StatsScreenModel: Equatable {
    struct Figure: Equatable, Identifiable {
        let title: String
        let value: String
        let comparison: String
        var id: String { title }
    }

    struct Place: Equatable, Identifiable {
        let name: String
        let time: String
        /// Bar length, 0…1 of the longest.
        let fraction: Double
        var id: String { name }
    }

    var period: StatsPeriod = .today
    var figures: [Figure] = []
    /// Minutes of running time for each hour of the day, 24 values.
    var hourMinutes: [Int] = Array(repeating: 0, count: 24)
    var places: [Place] = []

    /// The first hour holding the most running time; nil when nothing ran.
    var peakHour: Int? {
        guard let peak = hourMinutes.max(), peak > 0 else { return nil }
        return hourMinutes.firstIndex(of: peak)
    }

    /// "15:00 · 58 min running"
    func hourTip(_ hour: Int) -> String {
        String(format: "%02d:00 · ", hour) + Durations.figure(Double(hourMinutes[hour]) * 60) + " running"
    }

    /// `roleFolders` maps a session folder to the standing role that lives in
    /// it; a folder without one is named by its last path component.
    static func build(_ stats: PeriodStats, period: StatsPeriod, roleFolders: [String: String] = [:],
                      now: Date = Date(), calendar: Calendar = .current) -> StatsScreenModel {
        let cur = stats.current, prev = stats.previous, before = period.previousLabel
        let peak: String
        if let at = cur.peakAt, cur.maxConcurrentRunning > 0 {
            peak = period == .today || calendar.isDate(at, inSameDayAs: now)
                ? "At " + Durations.clock(at) : Durations.dayAndClock(at)
        } else {
            peak = "Nothing ran"
        }
        let figures = [
            Figure(title: "Agents worked", value: Durations.figure(cur.totalRunningSec),
                   comparison: "\(before) \(Durations.figure(prev.totalRunningSec))"),
            Figure(title: "Waited on you", value: Durations.figure(cur.totalNeedsAttentionSec),
                   comparison: "\(before) \(Durations.figure(prev.totalNeedsAttentionSec))"),
            Figure(title: "Sessions started", value: "\(cur.sessionsCreated)",
                   comparison: "\(before) \(prev.sessionsCreated)"),
            Figure(title: "Most running at once", value: "\(cur.maxConcurrentRunning)", comparison: peak),
        ]

        // Folders that are the same role or share a last component add up.
        var byName: [String: Double] = [:]
        for (cwd, seconds) in cur.runningPerProject {
            byName[roleFolders[cwd] ?? (cwd as NSString).lastPathComponent, default: 0] += seconds
        }
        let top = byName.filter { $0.value >= 1 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(5)
        let longest = top.first?.value ?? 0
        let places = top.map {
            Place(name: $0.key, time: Durations.figure($0.value),
                  fraction: longest > 0 ? $0.value / longest : 0)
        }
        let hours = (0..<24).map { Int(((cur.runningPerHour[$0] ?? 0) / 60).rounded()) }
        return StatsScreenModel(period: period, figures: figures, hourMinutes: hours, places: places)
    }
}
