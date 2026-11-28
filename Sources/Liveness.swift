import Foundation

// MARK: - Sessions whose process is gone

/// Decides when a session that never sent an end event has left for good, so
/// the store can end it like a normal SessionEnd instead of listing it for
/// months. Plain values in, a verdict out: nothing here reads a file or the
/// clock.
enum SessionLiveness {
    /// Claude Code: quiet this long and missing from its own session registry.
    static let claudeQuietSec: TimeInterval = 600
    /// Codex has no registry of running processes: inactive and quiet this long.
    static let codexQuietSec: TimeInterval = 86_400

    /// What the store already knows from its slow tick and the comms node.
    struct Facts {
        /// Session ids listed in `~/.claude/sessions/*.json`; nil while the
        /// registry has not been read (or cannot be), which proves nothing.
        var claudeRegistry: Set<String>? = nil
        /// Codex session ids the comms node lists as still attached.
        var codexAttached: Set<String> = []
        /// Session ids (any tool) whose comms identity the node reports as
        /// attached and online. The node tracks the process itself, so such a
        /// session is alive whatever the registry says: a standing role that
        /// sits idle for hours must never be dropped on a registry mismatch.
        var commsOnline: Set<String> = []
    }

    /// The moment the session counts as gone, or nil when nothing known says
    /// it ever will. Subagents and Cursor sessions have their own endings.
    static func goneAt(id: String, source: AgentSource, status: AgentStatus, isSubagent: Bool,
                       lastEvent: Date?, facts: Facts) -> Date? {
        guard !isSubagent, let lastEvent else { return nil }
        guard !facts.commsOnline.contains(id) else { return nil }
        switch source {
        case .claudeCode:
            guard let registry = facts.claudeRegistry, !registry.contains(id) else { return nil }
            return lastEvent.addingTimeInterval(claudeQuietSec)
        case .codex:
            guard status == .inactive, !facts.codexAttached.contains(id) else { return nil }
            return lastEvent.addingTimeInterval(codexQuietSec)
        case .cursor:
            return nil
        }
    }

    static func isGone(id: String, source: AgentSource, status: AgentStatus, isSubagent: Bool,
                       lastEvent: Date?, now: Date, facts: Facts) -> Bool {
        guard let at = goneAt(id: id, source: source, status: status, isSubagent: isSubagent,
                              lastEvent: lastEvent, facts: facts) else { return false }
        return now >= at
    }

    static func goneAt(_ a: Agent, facts: Facts) -> Date? {
        goneAt(id: a.id, source: a.source, status: a.status, isSubagent: a.agentType != nil,
               lastEvent: ISO8601.date(from: a.lastUpdate), facts: facts)
    }

    static func isGone(_ a: Agent, now: Date, facts: Facts) -> Bool {
        guard let at = goneAt(a, facts: facts) else { return false }
        return now >= at
    }
}
