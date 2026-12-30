import SwiftUI

/// One row of a conversation. What is in it is asked for as it is drawn.
struct RowView: View {
    let mark: RowMark
    let chat: ChatModel
    /// Opens the sheet of what can be done, on a phone.
    let hold: (HeldMessage) -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        switch chat.chat.row(id: mark.id) {
        case let .day(text):
            HStack(spacing: Gap.m) {
                Text(text).type(.bodySmall).foregroundStyle(colors.muted).lineLimit(1).accessibilityAddTraits(.isHeader)
                Hairline()
            }
            .padding(EdgeInsets(top: 18, leading: 64, bottom: Gap.xs, trailing: Gap.l))
        case let .more(label, busy):
            Group {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Button(label) { act("") }.buttonStyle(RaindropButtonStyle(look: .quiet))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        case let .message(message):
            MessageView(id: mark.id, message: message, chat: chat, hold: hold)
        case nil:
            Color.clear.frame(height: 1)
        }
    }

    private func act(_ action: String) { chat.chat.act(row: mark.id, action: mark.id) }
}

private struct MessageView: View {
    let id: String
    let message: MessageRow
    let chat: ChatModel
    let hold: (HeldMessage) -> Void
    @Environment(\.colors) private var colors
    @State private var isUnderPointer = false
    @State private var isPicking = false

    var body: some View {
        HStack(alignment: .top, spacing: Gap.m) {
            if let avatar = message.avatar {
                AvatarView(avatar: message.failure == nil ? avatar : Avatar(initial: avatar.initial, tone: colors.paint.error, picture: nil))
            } else {
                Text(message.time)
                    .type(.labelSmall).monospacedDigit().foregroundStyle(colors.muted)
                    .fixedSize()
                    .frame(width: 36, alignment: .trailing)
                    .padding(.top, 3)
                    .opacity(isUnderPointer || isPicking ? 1 : 0)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                if let reply = message.reply { ReplyView(reply: reply) { chat.chat.goTo(message: reply.id) } }
                if message.avatar != nil {
                    HStack(spacing: 6) {
                        Text(message.author).type(.titleSmall).lineLimit(1)
                        Text(message.time).type(.labelSmall).monospacedDigit().foregroundStyle(colors.muted)
                            .padding(.leading, 2)
                        marks
                    }
                    .padding(.bottom, 1)
                }
                MessageText(message: message, review: { act($0) })
                if message.avatar == nil, message.isPinned || message.isEdited {
                    HStack(spacing: 6) { marks }.padding(.top, 2)
                }
                if !message.files.isEmpty { FilesView(files: message.files, shelf: chat.files).padding(.top, 6) }
                if !message.reactions.isEmpty { reactions }
                if let failure = message.failure {
                    HStack(spacing: 0) {
                        Text(failure.text).type(.labelSmall).foregroundStyle(colors.error)
                        ForEach(failure.buttons, id: \.id) { button in
                            PageButtonView(button: button, isBusy: false, fills: false) { act(button.id) }
                        }
                    }
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            Spacer(minLength: 0)
        }
        .opacity(message.isSending ? 0.55 : 1)
        .padding(.top, message.avatar == nil ? 3 : Gap.s)
        .padding(.bottom, 3)
        .padding(.horizontal, Gap.s)
        .background(ground, in: .rect(cornerRadius: Corner.control))
        .animation(.easeOut(duration: message.isHighlighted ? 0.15 : 0.9), value: message.isHighlighted)
        #if os(macOS)
        .overlay(alignment: .topTrailing) {
            if isUnderPointer || isPicking, !message.actions.isEmpty || message.canReact { bar }
        }
        #else
        .contentShape(.rect)
        .onLongPressGesture(minimumDuration: 0.4) { if canHold { hold(HeldMessage(id: id, message: message)) } }
        .accessibilityAction(named: "Message actions") { if canHold { hold(HeldMessage(id: id, message: message)) } }
        #endif
        .onHover { isUnderPointer = $0 }
        .padding(.horizontal, Gap.s)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(message.avatar == nil ? "\(message.author), \(message.time)" : "")
    }

    private var ground: Color {
        if message.isHighlighted { return colors.accent.opacity(0.2) }
        if message.mentionsYou { return colors.lamp.opacity(0.13) }
        return colors.ink.opacity(isUnderPointer || isPicking ? 0.04 : 0)
    }

    private var canHold: Bool { !message.isSending && message.failure == nil && message.note?.text != "Message deleted" }

    private func act(_ action: String) { chat.chat.act(row: id, action: action) }

    @ViewBuilder private var marks: some View {
        if message.isPinned {
            Image(systemName: PageIcon.pinned.symbol)
                .font(.system(size: 10)).foregroundStyle(colors.muted)
                .help("Pinned").accessibilityLabel("Pinned")
        }
        if message.isEdited {
            Button("(edited)") { act("edits") }
                .buttonStyle(.plain).type(.labelSmall).foregroundStyle(colors.muted)
                .accessibilityHint("Shows what it said before")
        }
    }

    private var reactions: some View {
        FlowLayout(spacing: Gap.xs) {
            ForEach(message.reactions, id: \.emoji) { chip in
                Button { chat.chat.react(message: id, emoji: chip.emoji) } label: {
                    HStack(spacing: Gap.xs) {
                        Text(chip.emoji).font(.system(size: 15))
                        Text("\(chip.count)").type(.bodySmall).monospacedDigit()
                    }
                    .padding(.horizontal, Gap.s)
                    .padding(.vertical, Gap.xs)
                    .background(chip.isMine ? colors.tint : colors.between, in: .capsule)
                    .overlay { Capsule().strokeBorder(chip.isMine ? colors.accent : colors.hairline) }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .disabled(!message.canReact)
                .help(chip.names)
                .accessibilityLabel("\(chip.emoji), \(chip.count): \(chip.names)")
                .accessibilityAddTraits(chip.isMine ? .isSelected : [])
            }
        }
        .padding(.top, 5)
        .padding(.bottom, 2)
    }

    #if os(macOS)
    private var bar: some View {
        HStack(spacing: 0) {
            if message.canReact {
                BarButton(symbol: PageIcon.react.symbol, label: "React") { isPicking = true }
                    .popover(isPresented: $isPicking, arrowEdge: .bottom) {
                        EmojiGrid { emoji in
                            isPicking = false
                            chat.chat.react(message: id, emoji: emoji)
                        }
                        .frame(width: 300, height: 260)
                    }
            }
            ForEach(message.actions, id: \.id) { action in
                BarButton(symbol: action.icon.symbol, label: action.label) { act(action.id) }
            }
        }
        .background(colors.raised, in: .rect(cornerRadius: Corner.small + 1))
        .overlay { RoundedRectangle(cornerRadius: Corner.small + 1).strokeBorder(colors.hairline) }
    }
    #endif
}

#if os(macOS)
private struct BarButton: View {
    let symbol: String
    let label: String
    let press: () -> Void
    @Environment(\.colors) private var colors
    @State private var isUnderPointer = false

    var body: some View {
        Button(action: press) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .frame(width: 30, height: 24)
                .background(colors.ink.opacity(isUnderPointer ? 0.08 : 0), in: .rect(cornerRadius: Corner.small))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(colors.muted)
        .onHover { isUnderPointer = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
#endif

private struct ReplyView: View {
    let reply: ReplyLine
    let press: () -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        Button(action: press) {
            HStack(spacing: Gap.xs) {
                Image(systemName: PageIcon.reply.symbol).font(.system(size: 11))
                if let author = reply.author { Text(author).type(.heading).layoutPriority(1) }
                Text(reply.text).type(.bodySmall)
            }
            .lineLimit(1)
            .foregroundStyle(colors.muted)
            .padding(.vertical, 2)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Goes to the message this replies to")
    }
}

private struct MessageText: View {
    let message: MessageRow
    let review: (String) -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        if let note = message.note {
            HStack(spacing: Gap.xs) {
                if let icon = note.icon {
                    Image(systemName: icon.symbol)
                        .font(.system(size: 12))
                        .foregroundStyle(note.isWrong ? colors.error : colors.muted)
                }
                Text(note.text).type(.body).italic().foregroundStyle(colors.muted)
                if let button = note.button {
                    PageButtonView(button: button, isBusy: false, fills: false) { review(button.id) }
                }
            }
        } else if !message.text.isEmpty {
            HStack(alignment: .top, spacing: 6) {
                SpansText(spans: message.text)
                    .fixedSize(horizontal: false, vertical: true)
                    #if os(macOS)
                    // On a phone holding the words opens the message's sheet, which can copy them.
                    .textSelection(.enabled)
                    #endif
                if let hint = message.notEncrypted {
                    Image(systemName: PageIcon.unlocked.symbol)
                        .font(.system(size: 12)).foregroundStyle(colors.muted)
                        .help(hint).accessibilityLabel(hint)
                }
            }
        }
    }
}

/// Every reaction there is.
struct EmojiGrid: View {
    let pick: (String) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 38), spacing: 0)], spacing: 0) {
                ForEach(allReactions(), id: \.self) { EmojiButton(emoji: $0, pick: pick) }
            }
            .padding(Gap.s)
        }
    }
}

struct EmojiButton: View {
    let emoji: String
    let pick: (String) -> Void

    var body: some View {
        Button { pick(emoji) } label: {
            Text(emoji).font(.system(size: 22)).frame(maxWidth: .infinity, minHeight: 40).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("React with \(emoji)")
    }
}

#if os(iOS)
/// What can be done to the message that is held.
struct ActionsSheet: View {
    let held: HeldMessage
    let chat: ChatModel
    @Environment(\.colors) private var colors
    @Environment(\.dismiss) private var dismiss
    @State private var isPicking = false
    @State private var height: CGFloat = 200

    var body: some View {
        Group {
            if isPicking { EmojiGrid(pick: react).frame(height: 320) } else { actions }
        }
        .padding(.top, Gap.l)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(colors.ink)
        .presentationBackground(colors.raised)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(held.message.when).type(.labelSmall).foregroundStyle(colors.muted).frame(maxWidth: .infinity)
                .padding(.vertical, Gap.s)
            if held.message.canReact {
                HStack(spacing: 0) {
                    ForEach(quickReactions(), id: \.self) { EmojiButton(emoji: $0, pick: react) }
                    SymbolButton(symbol: PageIcon.react.symbol, label: "More reactions", size: 20) { isPicking = true }
                }
                .padding(.horizontal, Gap.m)
                .padding(.bottom, Gap.s)
            }
            ForEach(held.message.actions, id: \.id) { action in
                Button {
                    dismiss()
                    chat.chat.act(row: held.id, action: action.id)
                } label: {
                    HStack(spacing: Gap.l) {
                        Image(systemName: action.icon.symbol).frame(width: 24)
                        Text(action.label).type(.bodyLarge)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(action.danger ? colors.error : colors.ink)
                .padding(.horizontal, Gap.xl)
            }
        }
    }

    private func react(_ emoji: String) {
        dismiss()
        chat.chat.react(message: held.id, emoji: emoji)
    }
}
#endif

/// One after another, in as many lines as it takes.
struct FlowLayout: Layout {
    var spacing: CGFloat = Gap.s

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        place(subviews, within: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (view, frame) in zip(subviews, place(subviews, within: bounds.width).frames) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(frame.size)
            )
        }
    }

    private func place(_ views: Subviews, within width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var at = CGPoint.zero, line: CGFloat = 0, widest: CGFloat = 0
        for view in views {
            let size = view.sizeThatFits(.init(width: width, height: nil))
            if at.x > 0, at.x + size.width > width {
                at = CGPoint(x: 0, y: at.y + line + spacing)
                line = 0
            }
            frames.append(CGRect(origin: at, size: size))
            at.x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, at.x - spacing)
        }
        return (frames, CGSize(width: widest, height: at.y + line))
    }
}
