import Foundation

// MARK: - Transcript text normalization

/// Claude Code records slash commands and `!` bash runs as XML-ish wrappers in the
/// user turn's text — e.g. `<command-name>/model</command-name>\n<command-message>…`
/// for `/model`, or `<bash-input>…</bash-input>` for `!ls`. Left raw, these leak
/// into titles, `initialTask`, and the live subtitle as literal `<command-name>`
/// tags (that's the `<command-name>/model</command-name>` you see in a row). Collapse
/// them to a readable form, or return nil when there's nothing but command output.
func unwrapTranscriptText(_ raw: String) -> String? {
    func capture(_ s: String, _ tag: String) -> String? {
        guard let open = s.range(of: "<\(tag)>"),
              let close = s.range(of: "</\(tag)>", range: open.upperBound..<s.endIndex)
        else { return nil }
        return String(s[open.upperBound..<close.lowerBound])
    }
    func strip(_ s: String, _ tag: String) -> String {
        var out = s
        while let open = out.range(of: "<\(tag)>"),
              let close = out.range(of: "</\(tag)>", range: open.upperBound..<out.endIndex) {
            out.replaceSubrange(open.lowerBound..<close.upperBound, with: "")
        }
        return out
    }

    // Slash command → "/model" (with args appended when present).
    if let name = capture(raw, "command-name") {
        let cmd = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let args = (capture(raw, "command-args") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let label = args.isEmpty ? cmd : "\(cmd) \(args)"
        return label.isEmpty ? nil : label
    }
    // `!` bash run → "! ls -la".
    if let input = capture(raw, "bash-input") {
        let cmd = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return cmd.isEmpty ? nil : "! \(cmd)"
    }
    // Otherwise drop stray command-output blocks but keep any surrounding prose.
    var s = raw
    for tag in ["local-command-stdout", "bash-stdout", "bash-stderr"] { s = strip(s, tag) }
    s = s.trimmingCharacters(in: .whitespacesAndNewlines)
    return s.isEmpty ? nil : s
}

// MARK: - Transcript reader (with mtime cache)

struct CodexTurnActivity {
    let id: String
    let startedAt: Date
    var isActive = true

    static func ingest(_ obj: [String: Any], into activity: inout CodexTurnActivity?) {
        guard obj["type"] as? String == "event_msg",
              let payload = obj["payload"] as? [String: Any],
              let type = payload["type"] as? String else { return }
        switch type {
        case "task_started":
            guard let id = payload["turn_id"] as? String, !id.isEmpty,
                  let timestamp = obj["timestamp"] as? String,
                  let date = ISO8601.date(from: timestamp) else { return }
            activity = CodexTurnActivity(id: id, startedAt: date)
        case "task_complete", "turn_aborted":
            if let id = payload["turn_id"] as? String, id != activity?.id { return }
            activity?.isActive = false
        default:
            break
        }
    }

    func wakeEvent(for agent: Agent) -> AgentEvent? {
        guard agent.source == .codex, agent.parentSessionId == nil, agent.agentType == nil,
              agent.status == .idle || agent.status == .inactive || agent.status == .apiError,
              isActive, id != agent.codexTurnId,
              let lastUpdate = ISO8601.formatter.date(from: agent.lastUpdate) else { return nil }
        // Legacy hook records have no turn ID and only whole-second timestamps.
        // Avoid treating a delayed completion of that same turn as another wake.
        if agent.codexTurnId == nil && agent.lastMessage != "session start" {
            guard floor(startedAt.timeIntervalSince1970) > lastUpdate.timeIntervalSince1970 else { return nil }
        } else {
            guard startedAt >= lastUpdate else { return nil }
        }
        return AgentEvent(event: .started, sessionId: agent.id, cwd: agent.cwd,
                          ts: ISO8601.formatter.string(from: startedAt),
                          message: "Codex turn started", transcriptPath: agent.transcriptPath,
                          source: .codex, turnId: id)
    }
}

func shouldWatchTranscript(_ agent: Agent, hasCommsAttachment: Bool) -> Bool {
    switch agent.status {
    case .running, .away, .needsAttention, .idle, .apiError:
        return true
    case .inactive:
        return agent.source == .codex && agent.parentSessionId == nil
            && agent.agentType == nil && hasCommsAttachment
    }
}

/// Claude Code's own recap of a session: the `system` record with
/// `subtype: "away_summary"` it writes when the owner comes back to a session.
struct TranscriptRecap: Equatable {
    let text: String
    let at: Date?

    /// The recap carried by one transcript record, if it is one.
    static func from(record obj: [String: Any]) -> TranscriptRecap? {
        guard obj["type"] as? String == "system",
              obj["subtype"] as? String == "away_summary",
              let content = obj["content"] as? String else { return nil }
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return TranscriptRecap(text: text, at: (obj["timestamp"] as? String).flatMap(ISO8601.date(from:)))
    }
}

/// What a tool call is about to run, in one line: the command of a Bash call,
/// otherwise the tool's name and the file or address it works on.
func toolCallSummary(name: String, input: [String: Any]) -> String {
    func clipped(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > 400 ? String(t.prefix(400)) + "…" : t
    }
    if let command = input["command"] as? String, !command.isEmpty { return clipped(command) }
    for key in ["file_path", "path", "url", "pattern", "query", "description"] {
        if let value = input[key] as? String, !value.isEmpty { return clipped("\(name) \(value)") }
    }
    return name
}

/// Whether a user turn is something the owner typed, rather than text the
/// harness put in the user's mouth (reminders, task notifications, peer mail).
func isTypedPrompt(_ text: String) -> Bool {
    !text.hasPrefix("<") && !text.hasPrefix("[Request interrupted") && !text.hasPrefix("Caveat:")
}

struct TranscriptInfo {
    let initialTask: String?
    let latestSummary: String?
    let userMessageCount: Int
    let lastModified: Date?    // transcript file mtime
    let isToolPending: Bool    // last tool_use has no matching tool_result yet
    let model: String?         // most recent assistant message's model
    let codexUsage: CodexUsage?
    var codexTurn: CodexTurnActivity? = nil
    /// The latest recap record, the last prompt the owner typed, and the tool
    /// call still waiting for its result (newest first when several are).
    var recap: TranscriptRecap? = nil
    var lastPrompt: String? = nil
    var pendingCommand: String? = nil
}

@MainActor
final class TranscriptReader {
    // Per-transcript accumulator. Transcripts are append-only JSONL, so we keep
    // a byte offset and the running parse state, then fold in ONLY the bytes that
    // were appended since the last read instead of re-reading the whole file.
    // This is what keeps realtime polling cheap even for multi-MB transcripts: a
    // running session is still re-read on every tick (realtime is preserved), but
    // each re-read touches only the few new lines, not the entire conversation.
    private struct ParseState {
        var offset: UInt64 = 0          // bytes consumed up to the last complete line
        var inode: UInt64 = 0           // file identity; a change means the file was replaced
        var initialTask: String?
        var latestSummary: String?
        var userMessageCount: Int = 0
        var pendingToolUseIds: Set<String> = []
        var lastModel: String?
        var codexUsage: CodexUsage?
        var codexTurn: CodexTurnActivity?
        var recap: TranscriptRecap?
        var lastPrompt: String?
        // tool_use id → what it runs, and the order the calls were made in.
        var pendingToolSummaries: [String: String] = [:]
        var pendingToolOrder: [String] = []
    }
    private struct CacheEntry {
        let mtime: TimeInterval
        var state: ParseState
        let info: TranscriptInfo
    }
    private var cache: [String: CacheEntry] = [:]
    private static let empty = TranscriptInfo(
        initialTask: nil, latestSummary: nil, userMessageCount: 0,
        lastModified: nil, isToolPending: false,
        model: nil, codexUsage: nil
    )

    func read(path: String) -> TranscriptInfo {
        guard !path.isEmpty,
              let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let date = attrs[.modificationDate] as? Date else {
            return cache[path]?.info ?? Self.empty
        }
        let mtime = date.timeIntervalSince1970
        if let cached = cache[path], cached.mtime == mtime {
            return cached.info
        }
        // Carry the accumulator forward from the previous read (if any).
        var state = cache[path]?.state ?? ParseState()
        // Detect that the file is no longer the append-only continuation we last
        // saw, so the saved offset is meaningless and we must re-read from the top:
        //   - inode changed → the path points at a different file (restarted session)
        //   - size < offset → it was truncated/rewritten shorter than we consumed
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let size  = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        if state.offset > 0 && (inode != state.inode || size < state.offset) {
            state = ParseState()
        }
        state.inode = inode

        // If the file couldn't be read this tick (a delete racing the stat above,
        // or a transient IO error), keep the previous result and retry next tick
        // rather than caching an empty snapshot under the new mtime.
        guard ingestNewBytes(path: path, into: &state) else {
            return cache[path]?.info ?? Self.empty
        }

        let info = buildInfo(from: state, lastModified: date)
        cache[path] = CacheEntry(mtime: mtime, state: state, info: info)
        return info
    }

    /// Reads the bytes appended past `state.offset` and folds the new complete
    /// lines into `state`. A trailing partial line (a write caught mid-flush) is
    /// left unconsumed so it's re-read whole on the next tick. Returns false only
    /// if the file could not be read at all, so the caller keeps the prior result.
    private func ingestNewBytes(path: String, into state: inout ParseState) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return false }
        defer { try? handle.close() }
        let newData: Data
        do {
            try handle.seek(toOffset: state.offset)
            newData = try handle.readToEnd() ?? Data()
        } catch {
            return false
        }
        guard !newData.isEmpty, let lastNL = newData.lastIndex(of: 0x0A) else { return true }

        let completeCount = newData.distance(from: newData.startIndex, to: lastNL) + 1
        let completeData = newData.prefix(completeCount)
        state.offset += UInt64(completeCount)

        for lineData in completeData.split(separator: 0x0A, omittingEmptySubsequences: true) {
            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }
            ingestLine(obj, into: &state)
        }
        return true
    }

    /// Folds a single decoded transcript line into the running parse state.
    private func ingestLine(_ obj: [String: Any], into state: inout ParseState) {
        CodexTurnActivity.ingest(obj, into: &state.codexTurn)
        if let recap = TranscriptRecap.from(record: obj) {
            state.recap = recap
            return
        }
        if obj["type"] as? String == "event_msg",
           let payload = obj["payload"] as? [String: Any],
           payload["type"] as? String == "token_count",
           let info = payload["info"] as? [String: Any] {
            let total = info["total_token_usage"] as? [String: Any] ?? [:]
            let last = info["last_token_usage"] as? [String: Any] ?? [:]
            let limits = payload["rate_limits"] as? [String: Any] ?? [:]
            let primary = limits["primary"] as? [String: Any] ?? [:]
            let reset = (primary["resets_at"] as? NSNumber)?.doubleValue
            state.codexUsage = CodexUsage(
                inputTokens: (total["input_tokens"] as? NSNumber)?.int64Value ?? 0,
                totalTokens: (total["total_tokens"] as? NSNumber)?.int64Value ?? 0,
                contextTokens: (last["total_tokens"] as? NSNumber)?.int64Value ?? 0,
                contextWindow: (info["model_context_window"] as? NSNumber)?.int64Value ?? 0,
                cachedInputTokens: (total["cached_input_tokens"] as? NSNumber)?.int64Value ?? 0,
                outputTokens: (total["output_tokens"] as? NSNumber)?.int64Value ?? 0,
                reasoningTokens: (total["reasoning_output_tokens"] as? NSNumber)?.int64Value ?? 0,
                rateUsedPercent: (primary["used_percent"] as? NSNumber)?.doubleValue,
                rateWindowMinutes: (primary["window_minutes"] as? NSNumber)?.intValue,
                rateResetsAt: reset.map { Date(timeIntervalSince1970: $0) },
                planType: limits["plan_type"] as? String
            )
            return
        }
        // Codex rollout transcripts wrap messages in response_item.payload.
        if let item = Self.codexMessage(obj) {
            if let txt = item.text, !txt.isEmpty {
                if item.role == "user" {
                    // Codex persists composed developer/environment inputs as user
                    // messages too. They begin with markup or AGENTS injection and
                    // are not the human's task/name seed.
                    if !txt.hasPrefix("<") && !txt.hasPrefix("# AGENTS.md instructions") {
                        state.userMessageCount += 1
                        if state.initialTask == nil { state.initialTask = txt }
                        state.lastPrompt = txt
                    }
                }
            }
            return
        }
        if (obj["type"] as? String == "session_meta" || obj["type"] as? String == "turn_context"),
           let payload = obj["payload"] as? [String: Any],
           let model = payload["model"] as? String, !model.isEmpty {
            state.lastModel = model
            return
        }
        // Track unmatched tool_use ids regardless of message role
        if let msg = obj["message"] as? [String: Any],
           let content = msg["content"] as? [[String: Any]] {
            for item in content {
                let typ = item["type"] as? String ?? ""
                if typ == "tool_use", let id = item["id"] as? String {
                    state.pendingToolUseIds.insert(id)
                    state.pendingToolSummaries[id] = toolCallSummary(
                        name: item["name"] as? String ?? "Tool",
                        input: item["input"] as? [String: Any] ?? [:])
                    state.pendingToolOrder.append(id)
                } else if typ == "tool_result", let id = item["tool_use_id"] as? String {
                    state.pendingToolUseIds.remove(id)
                    state.pendingToolSummaries.removeValue(forKey: id)
                    state.pendingToolOrder.removeAll { $0 == id }
                }
            }
        }
        switch obj["type"] as? String ?? "" {
        case "user":
            if (obj["isMeta"] as? Bool) == true { break }
            if let txt = extractText(obj["message"]) {
                state.userMessageCount += 1
                if state.initialTask == nil { state.initialTask = txt }
                if isTypedPrompt(txt) { state.lastPrompt = txt }
            }
        case "assistant":
            if let msg = obj["message"] as? [String: Any],
               let m = msg["model"] as? String, !m.isEmpty {
                state.lastModel = m
            }
        case "summary":
            if let s = obj["summary"] as? String, !s.isEmpty { state.latestSummary = s }
        default: break
        }
    }

    private static func codexMessage(_ obj: [String: Any]) -> (role: String, text: String?)? {
        guard obj["type"] as? String == "response_item",
              let payload = obj["payload"] as? [String: Any],
              payload["type"] as? String == "message",
              let role = payload["role"] as? String,
              let content = payload["content"] as? [[String: Any]] else { return nil }
        let text = content.compactMap { block -> String? in
            let type = block["type"] as? String ?? ""
            guard type == "input_text" || type == "output_text" || type == "text" else { return nil }
            return block["text"] as? String
        }.joined(separator: "\n")
        return (role, text.isEmpty ? nil : text)
    }

    /// Derives the public TranscriptInfo from accumulated state. Cheap: no JSON work.
    private func buildInfo(from state: ParseState, lastModified: Date) -> TranscriptInfo {
        let userCount = state.userMessageCount

        return TranscriptInfo(
            initialTask: state.initialTask,
            latestSummary: state.latestSummary,
            userMessageCount: userCount,
            lastModified: lastModified,
            isToolPending: !state.pendingToolUseIds.isEmpty,
            model: state.lastModel,
            codexUsage: state.codexUsage,
            codexTurn: state.codexTurn,
            recap: state.recap,
            lastPrompt: state.lastPrompt,
            pendingCommand: state.pendingToolOrder.last.flatMap { state.pendingToolSummaries[$0] }
        )
    }

    private func extractText(_ message: Any?) -> String? {
        guard let msg = message as? [String: Any] else { return nil }
        let content = msg["content"]
        if let s = content as? String, !s.isEmpty { return unwrapTranscriptText(s) }
        if let arr = content as? [[String: Any]] {
            var pieces: [String] = []
            for item in arr {
                if let t = item["text"] as? String, !t.isEmpty { pieces.append(t) }
            }
            if !pieces.isEmpty { return unwrapTranscriptText(pieces.joined(separator: "\n")) }
        }
        return nil
    }
}
