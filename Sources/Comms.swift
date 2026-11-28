import Foundation

// MARK: - Comms screen (plain values)

/// Whether a message arrived, as the node's own record says.
enum CommsDelivery: Equatable {
    /// Handed to the agent it was for.
    case received
    /// Queued moments ago; no attempt has failed yet.
    case sending
    /// Still waiting to be received, after this many attempts.
    case notReceived(tries: Int)
    /// Given up on: the node's reason, when it gave one.
    case failed(String?)

    /// `state` and `attempt_count` of a node message record.
    init(state: String, attempts: Int, failure: String?) {
        switch state {
        case "handed_off": self = .received
        case "undeliverable", "expired":
            self = .failed(failure.flatMap { $0.isEmpty ? nil : $0.replacingOccurrences(of: "_", with: " ") }
                           ?? (state == "expired" ? "expired" : nil))
        default: self = attempts > 0 ? .notReceived(tries: attempts) : .sending
        }
    }

    var text: String {
        switch self {
        case .received: return "Received"
        case .sending: return "Sending"
        case .notReceived(let tries): return "Not received · \(tries) \(tries == 1 ? "try" : "tries")"
        case .failed(let why): return why.map { "Not delivered · \($0)" } ?? "Not delivered"
        }
    }

    /// Drawn in the accent text colour.
    var isProblem: Bool {
        switch self {
        case .notReceived, .failed: return true
        case .received, .sending: return false
        }
    }

    /// Not yet received: marks its conversation and raises the banner.
    var tries: Int? {
        if case .notReceived(let tries) = self { return tries }
        return nil
    }
}

struct CommsMessageRow: Identifiable, Equatable {
    let id: String
    /// "14:57"
    let time: String
    /// "agent-monitor → cto"
    let route: String
    let text: String
    let delivery: CommsDelivery
    /// Who has not received it: the other machine, or the local agent.
    let recipient: String
}

/// Today's messages between one pair of agents.
struct CommsConversation: Identifiable, Equatable {
    let id: String
    /// "agent-monitor ↔ work-mac:cto"
    let pair: String
    /// Oldest first.
    let messages: [CommsMessageRow]

    var last: String { (messages.last?.text ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? "" }
    var time: String { messages.last?.time ?? "" }
    var countText: String { messages.count == 1 ? "1 message" : "\(messages.count) messages" }
    var undelivered: Bool { messages.contains { $0.delivery.tries != nil } }

    /// "1 message has not been received by work-mac after 8 tries."
    var banner: String? {
        let waiting = messages.filter { $0.delivery.tries != nil }
        guard let first = waiting.first else { return nil }
        let who = Set(waiting.map(\.recipient)).count == 1 ? " by \(first.recipient)" : ""
        if waiting.count == 1, let tries = first.delivery.tries {
            return "1 message has not been received\(who) after \(tries) \(tries == 1 ? "try" : "tries")."
        }
        return "\(waiting.count) messages have not been received\(who)."
    }
}

struct CommsMachine: Identifiable, Equatable {
    let name: String
    let connected: Bool
    var id: String { name }
}

/// Everything the Comms screen draws. Read only.
struct CommsScreenModel: Equatable {
    var nodeRunning = false
    /// This machine's name in comms.
    var machine = ""
    var version = ""
    var peers: [CommsMachine] = []
    /// Most recent first.
    var conversations: [CommsConversation] = []
    /// Why today's messages could not be read, if they could not.
    var problem = ""

    /// Who the screen opens on: a conversation holding a message that has
    /// not arrived, else the most recent.
    var defaultSelection: String? { (conversations.first { $0.undelivered } ?? conversations.first)?.id }
}

enum CommsThreads {
    /// Groups the node's message records into one conversation per pair of
    /// agents. `agentNames` maps "machine id/agent id" to an alias,
    /// `machineNames` a machine id to its name; an agent nobody can name
    /// shows the start of its id. Records from before `since` are left out.
    static func build(messages: [NodeMessage], localMachineId: String,
                      agentNames: [String: String], machineNames: [String: String],
                      since: Date = .distantPast) -> [CommsConversation] {
        func alias(_ machine: String, _ agent: String) -> String {
            agentNames[machine + "/" + agent] ?? String(agent.prefix(10))
        }
        func machineName(_ machine: String) -> String { machineNames[machine] ?? String(machine.prefix(10)) }
        /// Local agents by alias alone, remote ones as "machine:alias".
        func address(_ machine: String, _ agent: String) -> String {
            machine == localMachineId ? alias(machine, agent) : machineName(machine) + ":" + alias(machine, agent)
        }

        var order: [String] = []
        var rows: [String: [CommsMessageRow]] = [:]
        var pairs: [String: String] = [:]
        var lastAt: [String: Int64] = [:]
        let sorted = messages.filter { $0.date >= since && ($0.kind ?? "message") == "message" }
            .sorted { $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.id < $1.id }
        for m in sorted {
            let from = m.senderMachineId + "/" + m.senderAgentId
            let to = m.recipientMachineId + "/" + m.recipientAgentId
            let key = [from, to].sorted().joined(separator: "|")
            if rows[key] == nil {
                order.append(key)
                // This machine's agent first; between two of a kind, whoever spoke first.
                let senderFirst = m.senderMachineId == localMachineId || m.recipientMachineId != localMachineId
                let a = address(m.senderMachineId, m.senderAgentId), b = address(m.recipientMachineId, m.recipientAgentId)
                pairs[key] = senderFirst ? "\(a) ↔ \(b)" : "\(b) ↔ \(a)"
            }
            lastAt[key] = m.createdAt
            rows[key, default: []].append(CommsMessageRow(
                id: m.stableID, time: Durations.clock(m.date),
                route: alias(m.senderMachineId, m.senderAgentId) + " → " + alias(m.recipientMachineId, m.recipientAgentId),
                text: (m.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                delivery: CommsDelivery(state: m.state, attempts: m.attemptCount ?? 0, failure: m.failureCode),
                recipient: m.recipientMachineId == localMachineId
                    ? alias(m.recipientMachineId, m.recipientAgentId) : machineName(m.recipientMachineId)))
        }
        // The conversation that spoke last comes first.
        return order
            .sorted { (lastAt[$0] ?? 0) > (lastAt[$1] ?? 0) }
            .map { CommsConversation(id: $0, pair: pairs[$0] ?? "", messages: rows[$0] ?? []) }
    }
}
