import SwiftUI
import UniformTypeIdentifiers

/// A channel's conversation: its head, the messages, and the place to write.
struct ConversationView: View {
    let chat: ChatModel
    /// Opens the lists, where they are not beside this.
    let openMenu: (() -> Void)?
    @Environment(\.colors) private var colors
    @State private var isDroppedOn = false

    var body: some View {
        let state = chat.state.value
        VStack(spacing: 0) {
            Head(state: state, openMenu: openMenu, press: press)
            Hairline()
            ForEach(state.notices, id: \.button.id) { NoticeRow(notice: $0, press: press) }
            messages(state)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    if let button = state.toPresent {
                        PageButtonView(button: button, isBusy: false, fills: false) { press(button.id) }
                            .background(colors.raised, in: .rect(cornerRadius: Corner.control))
                            .padding(Gap.m)
                    }
                }
            Text(state.typing ?? " ")
                .type(.labelSmall)
                .foregroundStyle(colors.muted)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                .padding(.horizontal, Gap.xl)
                .accessibilityHidden(state.typing == nil)
            ComposerView(chat: chat)
        }
        .foregroundStyle(colors.ink)
        .overlay {
            if isDroppedOn {
                Text("Drop to add to your message")
                    .type(.title)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(colors.accent.opacity(0.12))
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: canAttach ? [.fileURL] : [], isTargeted: $isDroppedOn, perform: drop)
        #if os(macOS)
        .background {
            // Everywhere else this is what the keys are for already.
            if let search = state.buttons.first(where: { $0.id == "search" }) {
                Button(search.label) { press(search.id) }.keyboardShortcut("f").hidden()
            }
        }
        #endif
    }

    private var canAttach: Bool { chat.composer.value.canAttach }

    private func press(_ button: String) { chat.chat.press(button: button) }

    @ViewBuilder private func messages(_ state: ChatState) -> some View {
        switch state.body {
        case .waiting: ProgressView()
        case let .failed(text, button):
            VStack(spacing: Gap.m) {
                Image(systemName: "icloud.slash").font(.system(size: 36)).foregroundStyle(colors.error)
                Text(text).type(.body).foregroundStyle(colors.muted).multilineTextAlignment(.center)
                PageButtonView(button: button, isBusy: false, fills: false) { press(button.id) }
            }
            .padding(32)
        case let .empty(title, text):
            VStack(alignment: .leading, spacing: Gap.s) {
                Text(title).place(.headline).accessibilityAddTraits(.isHeader)
                Text(text).type(.bodyLarge).foregroundStyle(colors.muted).frame(maxWidth: 480, alignment: .leading)
            }
            .padding(Gap.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        case .rows: MessageList(chat: chat)
        }
    }

    private func drop(_ items: [NSItemProvider]) -> Bool {
        Task {
            var files: [PickedFile] = []
            for item in items {
                guard let data = try? await item.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
                      let file = URL(dataRepresentation: data, relativeTo: nil)
                else { continue }
                files.append(PickedFile(name: file.lastPathComponent, path: file.path))
            }
            chat.chat.addFiles(files: files)
        }
        return true
    }
}

private struct Head: View {
    let state: ChatState
    let openMenu: (() -> Void)?
    let press: (String) -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: 0) {
            if let openMenu { MenuButton(press: openMenu) }
            Image(systemName: state.icon.symbol).foregroundStyle(colors.muted).padding(.leading, Gap.s)
            Text(state.title)
                .place(.title)
                .lineLimit(1)
                .padding(.leading, 6)
                .layoutPriority(1)
                .accessibilityAddTraits(.isHeader)
            if let topic = state.topic {
                Button { press("topic") } label: {
                    HStack(spacing: 10) {
                        Rectangle().fill(colors.muted.opacity(0.4)).frame(width: 1, height: 18)
                        Text(topic).type(.bodySmall).lineLimit(1).foregroundStyle(colors.muted)
                    }
                    .padding(.horizontal, Gap.s)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Topic: \(topic)")
            }
            Spacer(minLength: 0)
            if let timer = state.timer {
                Button { press("timer") } label: {
                    Label(timer.label, systemImage: PageIcon.timer.symbol)
                        .type(.bodySmall)
                        .foregroundStyle(colors.accent)
                        .padding(.horizontal, 6)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                // Not disabled, which would fade it.
                .allowsHitTesting(timer.canChange)
                .accessibilityRemoveTraits(timer.canChange ? [] : .isButton)
                .help(timer.hint)
                .accessibilityLabel(timer.hint)
            }
            ForEach(state.buttons, id: \.id) { button in SymbolButton(button) { press(button.id) } }
        }
        .padding(.trailing, Gap.s)
        .frame(height: 52)
    }
}

/// Somebody's key changed, on the colour of what is wrong.
private struct NoticeRow: View {
    let notice: PageNotice
    let press: (String) -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Gap.m) {
            Image(systemName: notice.icon.symbol).foregroundStyle(colors.error)
            Text(notice.text).type(.body).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            PageButtonView(button: notice.button, isBusy: false, fills: false) { press(notice.button.id) }
        }
        .padding(EdgeInsets(top: Gap.s, leading: Gap.l, bottom: Gap.s, trailing: Gap.s))
        .background(colors.errorTint)
    }
}

private struct MessageList: View {
    let chat: ChatModel
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors
    /// The message whose sheet is open.
    @State private var held: HeldMessage?

    var body: some View {
        let rows = chat.rows.value
        TimelineList(
            items: rows.rows,
            look: colors.paint,
            // Below it there is more to read, and not the present.
            staysAtEnd: rows.rows.last?.id != "newer",
            aim: rows.aim,
            onScroll: { chat.chat.scrolled(isAtEnd: $0) },
            row: { mark in
                RowView(mark: mark, chat: chat, hold: { held = $0 })
                    .environment(\.colors, colors)
                    .environment(app)
                    .foregroundStyle(colors.ink)
                    .tint(colors.accent)
            }
        )
        #if os(iOS)
        .sheet(item: $held) { held in
            ActionsSheet(held: held, chat: chat)
                .environment(\.colors, colors)
                .preferredColorScheme(colors.paint.dark ? .dark : .light)
        }
        #endif
    }
}

struct HeldMessage: Identifiable {
    let id: String
    let message: MessageRow
}

extension RowMark: Identifiable {}
