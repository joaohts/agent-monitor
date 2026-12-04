import Foundation

// MARK: - Shared ISO8601 formatter

/// ISO8601DateFormatter is costly to allocate, so we share one instance rather
/// than building a fresh formatter per log line / stats pass / event timestamp.
/// Apple's ISO8601DateFormatter is thread-safe for both parsing and formatting.
enum ISO8601 {
    static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// The same, with fractional seconds: what Claude Code and Codex write in
    /// their transcripts ("2026-11-28T17:59:07.834Z").
    static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// Parses either form.
    static func date(from text: String) -> Date? {
        fractional.date(from: text) ?? formatter.date(from: text)
    }
}

// MARK: - Event log format

enum AgentEventKind: String, Codable {
    case idle              // SessionStart: session opened, no prompt yet
    case started           // UserPromptSubmit or an observed native Codex turn
    case needsAttention = "needs_attention"
    case stopped           // Stop: turn finished
    case apiError = "api_error"  // StopFailure: turn ended due to an API error
    case cleared           // SessionEnd: session terminated
    // Synthetic events emitted by the app itself (not by hooks) so the event
    // log captures all state transitions, including the ones derived from
    // transcript-mtime polling. Required for accurate stats.
    case awayStart           = "away_start"
    case awayEnd             = "away_end"
    case needsAttentionEnd   = "needs_attention_end"
    case inactiveStart       = "inactive_start"
    // Emitted by the comms CLI (not a hook): the session self-registered on the
    // inter-agent board under an alias. Carries no status transition.
    case alias
}

struct AgentEvent: Codable {
    let event: AgentEventKind
    let sessionId: String
    let cwd: String?
    let ts: String
    let message: String?
    let transcriptPath: String?
    // Set on SubagentStart / SubagentStop events. agentType is the subagent's
    // declared type ("Explore", "code-reviewer", …); parentSessionId is the
    // top-level session that spawned it.
    var agentType: String? = nil
    var parentSessionId: String? = nil
    // Stable Ghostty terminal id, captured by the hook from the focused terminal
    // at SessionStart / UserPromptSubmit (when the user is in that exact tab).
    // Legacy — superseded by tty, kept so old log lines still decode.
    var terminalId: String? = nil
    // Controlling tty of the claude process (e.g. "ttys013"), reported by the
    // hook on every event. Names the exact tab the session runs in.
    var tty: String? = nil
    // Set on .alias events: the comms-board alias this session registered under
    // (empty string = alias dropped, e.g. comms close).
    var alias: String? = nil
    // Missing on historical events, which are Claude Code by definition.
    var source: AgentSource? = nil
    var turnId: String? = nil

    enum CodingKeys: String, CodingKey {
        case event
        case sessionId = "session_id"
        case cwd
        case ts
        case message
        case transcriptPath = "transcript_path"
        case agentType = "agent_type"
        case parentSessionId = "parent_session_id"
        case terminalId = "terminal_id"
        case tty
        case alias
        case source
        case turnId = "turn_id"
    }
}

// MARK: - Agent source (which tool the session belongs to)

/// Which coding tool a monitored session comes from. Claude Code is the original
/// (hook-driven) source; additional tools (Cursor, …) are pluggable via the
/// `SessionProvider` protocol. Add a case here + a provider conformer to support
/// a new tool — nothing else in the view layer needs to know the difference.
enum AgentSource: String, Codable {
    case claudeCode
    case codex
    case cursor

    /// Short label shown in the row badge identifying which tool the session is from.
    var badge: String {
        switch self {
        case .claudeCode: return "Claude"
        case .codex:      return "Codex"
        case .cursor:     return "Cursor"
        }
    }
}

// MARK: - Derived agent state

enum AgentStatus: String {
    case running          = "running"
    case away             = "away"             // running but no transcript activity for >60s
    case needsAttention   = "needs attention"
    case idle             = "idle"             // recently active (just opened or just finished a turn)
    case inactive         = "inactive"         // idle for >5min, abandoned
    case apiError         = "API error"        // turn ended on an API error (overloaded, rate_limit, …)
}

/// What a status reads as in the interface. Several raw statuses share one
/// look: an agent that is running but silent ("away") or has just finished is
/// quiet; an API error wants the owner just like a permission prompt does.
enum DisplayState: String, Equatable {
    case running
    case needsYou
    case idle      // quiet: idle, or away and not needing you
    case gray      // inactive
    case empty     // a standing role with no session attached

    /// Running or needing you: the states that make an agent step out of its
    /// window's pill.
    var isActive: Bool { self == .running || self == .needsYou }
}

extension AgentStatus {
    var displayState: DisplayState {
        switch self {
        case .running:                    return .running
        case .needsAttention, .apiError:  return .needsYou
        case .idle, .away:                return .idle
        case .inactive:                   return .gray
        }
    }

    /// Doing something now: running, running but silent, or waiting on the
    /// owner. What counts a subagent as working for its parent.
    var isWorking: Bool { self == .running || self == .away || self == .needsAttention }

    /// The word shown next to the state dot.
    var stateWord: String {
        switch self {
        case .running:        return "Running"
        case .away:           return "Away"
        case .needsAttention: return "Needs you"
        case .idle:           return "Idle"
        case .inactive:       return "Inactive"
        case .apiError:       return "API error"
        }
    }
}

struct Agent: Identifiable, Equatable {
    let id: String
    var cwd: String?
    var status: AgentStatus
    var firstSeen: String
    var lastUpdate: String
    var lastMessage: String?
    var transcriptPath: String?
    var initialTask: String?
    var latestSummary: String?
    var generatedTitle: String?
    var liveStatus: String?
    var model: String?
    var codexUsage: CodexUsage? = nil
    var siblingIndex: Int? = nil
    // For subagents (sessions spawned via the Agent tool). agentType is what
    // the row is named after; parentSessionId is used to group it under its
    // parent in the list. Both nil for top-level sessions.
    var agentType: String? = nil
    var parentSessionId: String? = nil
    // Ghostty terminal id reported by old-format hook events (legacy fallback).
    var terminalId: String? = nil
    // Controlling tty of the session's claude process, reported by the hook.
    // The authoritative identity for which tab the session runs in.
    var tty: String? = nil
    // Alias the session registered on the inter-agent comms board (via
    // `comms open`). Wins over `/name`, the user-set custom name and the default.
    var commsAlias: String? = nil
    // When that alias was registered. An alias can be taken over by a newer
    // session (same name, fresh `comms open`), so board presence is attributed
    // to the most recent registrant — never to the dead session still showing it.
    var commsAliasAt: String? = nil
    // The comms identity this session is attached to, from the local node's
    // own session list (no extra polling): the agent id roles are keyed by,
    // and whether it is a persistent identity (a standing role) or a passing
    // one. Both nil for a session with no comms identity.
    var commsAgentId: String? = nil
    var commsPersistent: Bool? = nil
    // Where the session's tab sits in Ghostty, from the latest listing through
    // the terminal-id binding: the window's id and the tab's 1-based position.
    // nil until the tab is bound, and for sessions outside Ghostty (Cursor).
    var windowId: String? = nil
    var tabIndex: Int? = nil
    // Which tool this session belongs to. Defaults to .claudeCode so every existing
    // construction site (and the hook pipeline) is unchanged; non-Claude providers
    // set it explicitly.
    var source: AgentSource = .claudeCode
    var codexTurnId: String? = nil
    // What the session is doing, from its own transcript and never from a
    // summarizer: Claude Code's latest recap (an `away_summary` record) with
    // its time, the last prompt the owner typed, and the tool call that is
    // still waiting for a result (the command behind a permission prompt).
    var recapText: String? = nil
    var recapAt: Date? = nil
    var lastPrompt: String? = nil
    var pendingCommand: String? = nil
    // When the session attached to its comms identity (the node's own record).
    var commsAttachedAt: Date? = nil
    // Today's status changes, oldest first, folded from the event log.
    var timeline: [StateChange] = []
    // Runtime tracking: ticks while .running, frozen when .needsAttention or .stopped
    var accumulatedSeconds: Double = 0
    var runStartedAt: Date? = nil

    func elapsedSeconds(at now: Date) -> Double {
        if let started = runStartedAt {
            return accumulatedSeconds + now.timeIntervalSince(started)
        }
        return accumulatedSeconds
    }
}

/// One status change of a session, as the event log recorded it.
struct StateChange: Equatable {
    let at: Date
    let status: AgentStatus
}

struct CodexUsage: Equatable {
    var inputTokens: Int64 = 0
    var totalTokens: Int64 = 0
    var contextTokens: Int64 = 0
    var contextWindow: Int64 = 0
    var cachedInputTokens: Int64 = 0
    var outputTokens: Int64 = 0
    var reasoningTokens: Int64 = 0
    var rateUsedPercent: Double?
    var rateWindowMinutes: Int?
    var rateResetsAt: Date?
    var planType: String?

    var contextPercent: Int? {
        guard contextWindow > 0 else { return nil }
        return Int((Double(contextTokens) / Double(contextWindow) * 100).rounded())
    }
}

// MARK: - Debug log

enum DebugLog {
    nonisolated static func write(_ msg: String) {
        let line = "[\(ISO8601.formatter.string(from: Date()))] \(msg)\n"
        let path = NSHomeDirectory() + "/.claude/agent-monitor-debug.log"
        if let data = line.data(using: .utf8) {
            if let h = FileHandle(forWritingAtPath: path) {
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: data)
                try? h.close()
            }
        }
    }
}
