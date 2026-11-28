import SwiftUI

// MARK: - Comms screen (Comms.dc.html)

/// What agents said to each other today and whether it arrived. Read only:
/// nothing here sends, installs or grants. The node's settings live in
/// Settings, under Comms node.
struct CommsScreen: View {
    let model: CommsScreenModel
    @State private var selection: String?

    init(model: CommsScreenModel, initialSelection: String? = nil) {
        self.model = model
        _selection = State(initialValue: initialSelection)
    }

    private var selected: CommsConversation? {
        model.conversations.first { $0.id == selection }
            ?? model.conversations.first { $0.id == model.defaultSelection }
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.nodeRunning {
                strip
                HStack(spacing: 0) {
                    conversations.frame(width: 360)
                    Rectangle().fill(Theme.hairline).frame(width: 1)
                    conversation
                }
            } else {
                VStack(spacing: 8) {
                    Text("The comms node is not running")
                        .font(Theme.font(20))
                        .foregroundColor(Theme.text2)
                    Text("Set it up in Settings, under Comms node.")
                        .font(Theme.font(13))
                        .foregroundColor(Theme.text3)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground)
    }

    // This machine, then each paired machine with a dot and a word.
    private var strip: some View {
        HStack(spacing: 24) {
            HStack(spacing: 8) {
                Text(model.machine).font(Theme.mono(13)).foregroundColor(Theme.text)
                Text(model.version.isEmpty ? "this Mac" : "this Mac · comms \(model.version)")
            }
            Spacer(minLength: 0)
            ForEach(model.peers) { peer in
                HStack(spacing: 8) {
                    StateDot(state: peer.connected ? .running : .empty, size: 8)
                    Text(peer.name).font(Theme.mono(13))
                    Text(peer.connected ? "connected" : "offline").padding(.leading, -3)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(Theme.font(13))
        .foregroundColor(Theme.text2)
        .lineLimit(1)
        .padding(.horizontal, 20)
        .frame(height: 40)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private var conversations: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SectionLabel("CONVERSATIONS TODAY")
                    .padding(.horizontal, 20)
                    .frame(height: 36)
                if model.conversations.isEmpty {
                    Text(model.problem.isEmpty ? "No messages today." : model.problem)
                        .font(Theme.font(13))
                        .foregroundColor(Theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                }
                ForEach(model.conversations) { c in
                    ConversationRow(conversation: c, selected: c.id == selected?.id)
                        .onTapGesture { selection = c.id }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var conversation: some View {
        if let c = selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(c.pair)
                            .font(Theme.mono(18))
                            .foregroundColor(Theme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(c.countText + " today")
                            .font(Theme.font(13))
                            .foregroundColor(Theme.text3)
                            .fixedSize()
                    }
                    .frame(height: 26)
                    if let banner = c.banner {
                        HStack(spacing: 12) {
                            StateDot(state: .needsYou, size: 10)
                            Text(banner)
                                .font(Theme.font(14))
                                .foregroundColor(Theme.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .overlay(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                            .strokeBorder(Theme.accent, lineWidth: 1))
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(c.messages) { MessageRow(message: $0) }
                    }
                    Text("Read only. Agents write to each other; this page shows what was said and whether it arrived.")
                        .font(Theme.font(13))
                        .foregroundColor(Theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 20)
                .padding(.horizontal, 28)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(c.id)
        } else {
            Color.clear
        }
    }
}

private struct ConversationRow: View {
    let conversation: CommsConversation
    let selected: Bool

    var body: some View {
        HStack(spacing: 16) {
            Circle()
                .fill(conversation.undelivered ? Theme.accent : Color.clear)
                .frame(width: 10, height: 10)
                .accessibilityLabel(conversation.undelivered ? "Holds a message that has not been received" : "")
            VStack(alignment: .leading, spacing: 0) {
                Text(conversation.pair)
                    .font(Theme.mono(14))
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                    .frame(height: 20)
                Text(conversation.last)
                    .font(Theme.font(13))
                    .foregroundColor(Theme.text2)
                    .lineLimit(1)
                    .frame(height: 18)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 0) {
                Text(conversation.time).frame(height: 16)
                Text(conversation.countText).frame(height: 16)
            }
            .font(Theme.font(12).monospacedDigit())
            .foregroundColor(Theme.text3)
            .fixedSize()
        }
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .frame(minHeight: 60)
        .background(selected ? Theme.raised : Color.clear)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct MessageRow: View {
    let message: CommsMessageRow

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Text(message.time)
                .font(Theme.font(13).monospacedDigit())
                .foregroundColor(Theme.text2)
                .frame(width: 44, height: 20, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(message.route)
                        .font(Theme.mono(13))
                        .foregroundColor(Theme.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(message.delivery.text)
                        .font(Theme.font(12, message.delivery.isProblem ? .medium : .regular))
                        .foregroundColor(message.delivery.isProblem ? Theme.accentSoft : Theme.text3)
                        .fixedSize()
                }
                .frame(height: 20)
                Text(message.text)
                    .font(Theme.font(14))
                    .foregroundColor(Theme.text)
                    .lineSpacing(5)
                    .lineLimit(12)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }
}

/// The top bar's word on the node: "Node running", or that it is not.
struct NodeChip: View {
    let running: Bool

    var body: some View {
        HStack(spacing: 8) {
            StateDot(state: running ? .running : .empty, size: 8)
            Text(running ? "Node running" : "Node not running")
                .font(Theme.font(13, .medium))
                .foregroundColor(Theme.text)
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            .strokeBorder(Theme.hairlineFloating, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}
