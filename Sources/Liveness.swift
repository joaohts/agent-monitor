import Foundation

// MARK: - A Bash tool call that has started

/// Claude Code fires no hook when the owner allows a tool call at the terminal,
/// and a long command writes to the transcript only when it ends. What does
/// show at once is the process Claude starts for the command: a child of the
/// session's Claude process that sources Claude's shell snapshot and carries
/// the command. That child has no terminal of its own (ps shows `??`), so it
/// is found through its parent, the Claude process on the session's tty.
/// Plain values in, a verdict out.
enum BashToolProcess {
    /// The part of a command that appears unchanged in that process: its first
    /// line up to the first single quote (Claude passes the command inside
    /// single quotes). nil when that is too short to tell commands apart.
    static func needle(_ command: String?) -> String? {
        guard var text = command?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if let cut = text.firstIndex(where: { $0 == "'" || $0.isNewline || $0 == "…" }) { text = String(text[..<cut]) }
        text = String(text.prefix(80)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.count >= 8 ? text : nil
    }

    /// Whether `listing` (`ps -axww -o pid=,ppid=,tty=,etime=,command=`) shows
    /// the command running, for at most `maxAge` seconds, as a child of a
    /// Claude process on `tty`.
    static func running(listing: String, tty: String, needle: String, maxAge: TimeInterval) -> Bool {
        var claude = Set<Substring>()
        var candidates: [Substring] = []   // parent pids of young shells carrying the command
        for line in listing.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 5 else { continue }
            if fields[2] == Substring(tty), fields[4].split(separator: "/").last == "claude" {
                claude.insert(fields[0])
                continue
            }
            guard let age = elapsed(String(fields[3])), age <= maxAge else { continue }
            let command = fields[4...].joined(separator: " ")
            if command.contains("/shell-snapshots/") && command.contains(needle) { candidates.append(fields[1]) }
        }
        return candidates.contains { claude.contains($0) }
    }

    /// ps's etime: `[[dd-]hh:]mm:ss`.
    static func elapsed(_ text: String) -> TimeInterval? {
        var rest = Substring(text)
        var days = 0.0
        if let dash = rest.firstIndex(of: "-") {
            guard let d = Double(rest[..<dash]) else { return nil }
            days = d
            rest = rest[rest.index(after: dash)...]
        }
        let parts = rest.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var total = 0.0
        for part in parts {
            guard let n = Double(part) else { return nil }
            total = total * 60 + n
        }
        return days * 86_400 + total
    }

    /// The process listing, or nil when ps could not be run.
    static func listing() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axww", "-o", "pid=,ppid=,tty=,etime=,command="]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}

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
