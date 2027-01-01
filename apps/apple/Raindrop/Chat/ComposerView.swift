import SwiftUI

/// Where a message is written, with what goes along with it.
struct ComposerView: View {
    let chat: ChatModel
    @Environment(\.colors) private var colors
    @State private var isFocused = false
    @State private var isEmpty = true

    var body: some View {
        let composer = chat.composer.value
        let shape = RoundedRectangle(cornerRadius: Corner.card)
        VStack(spacing: 0) {
            if !composer.offers.isEmpty { offers(composer) }
            if let about = composer.about {
                HStack(spacing: Gap.s) {
                    Image(systemName: about.icon.symbol).font(.system(size: 13)).foregroundStyle(colors.accent)
                    Text(about.text).type(.bodySmall).foregroundStyle(colors.muted).lineLimit(1)
                    Spacer(minLength: 0)
                    SymbolButton(symbol: PageIcon.close.symbol, label: "Cancel", size: 12, room: 28) {
                        chat.chat.cancelAbout()
                    }
                }
                .padding(.leading, Gap.s)
                .padding(.top, Gap.xs)
            }
            if !composer.files.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(composer.files, id: \.id) { file in
                        DraftFileChip(file: file) { chat.chat.removeFile(id: file.id) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, Gap.s)
            }
            HStack(alignment: .bottom, spacing: 0) {
                if composer.canAttach, !composer.isEditing {
                    SymbolButton(symbol: PageIcon.attach.symbol, label: "Add files", room: 40) { chat.chat.attach() }
                }
                ComposerField(
                    composer: composer, focus: chat.focus.value, isFocused: $isFocused, isEmpty: $isEmpty,
                    write: { chat.chat.write(version: $0, before: $1, after: $2) }, press: { chat.chat.key(key: $0) },
                    send: { chat.chat.send() }
                )
                .overlay(alignment: .leading) {
                    if isEmpty {
                        Text(composer.example).type(.body).foregroundStyle(colors.muted).lineLimit(1)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, composer.canAttach && !composer.isEditing ? Gap.xs : Gap.s)
                .padding(.vertical, 10)
                sendButton(composer)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, Gap.xs)
        .background(colors.raised, in: shape)
        .overlay { shape.strokeBorder(isFocused ? colors.accent : colors.hairline, lineWidth: isFocused ? 1.5 : 1) }
        .padding([.horizontal, .bottom], Gap.m)
    }

    private func sendButton(_ composer: Composer) -> some View {
        let isReady = composer.canSend && !(isEmpty && composer.files.isEmpty)
        let label = composer.isEditing ? "Save" : "Send"
        return Button { chat.chat.send() } label: {
            Image(systemName: composer.isEditing ? "checkmark" : PageIcon.send.symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isReady ? colors.onAccent : colors.muted)
                .frame(width: 36, height: 36)
                .background(isReady ? colors.accent : .clear, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(!composer.canSend)
        .padding(2)
        .help(label)
        .accessibilityLabel(label)
    }

    private func offers(_ composer: Composer) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(composer.offers.enumerated()), id: \.element.id) { place, offer in
                Button { chat.chat.pickOffer(id: offer.id) } label: {
                    HStack(spacing: Gap.s) {
                        Image(systemName: PageIcon.direct.symbol).font(.system(size: 13)).foregroundStyle(colors.muted)
                        Text(offer.name).type(.body).lineLimit(1)
                        Spacer(minLength: 0)
                        if offer.isOnline {
                            Circle().fill(colors.online).frame(width: 8, height: 8).accessibilityLabel("Online")
                        }
                    }
                    .padding(Gap.s)
                    .background(
                        place == Int(composer.chosenOffer) ? colors.accent.opacity(0.12) : .clear,
                        in: .rect(cornerRadius: Corner.control)
                    )
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(place == Int(composer.chosenOffer) ? .isSelected : [])
            }
        }
        .padding(.vertical, Gap.xs)
    }
}

private struct DraftFileChip: View {
    let file: DraftFile
    let remove: () -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: 6) {
            if let picture = file.picture {
                DiskPicture(path: picture, longestEdge: 72, fills: true)
                    .frame(width: 24, height: 24)
                    .clipShape(.rect(cornerRadius: Corner.small))
            } else {
                Image(systemName: file.icon.symbol).font(.system(size: 14)).foregroundStyle(colors.muted)
            }
            Text(file.label).type(.bodySmall).lineLimit(1).truncationMode(.middle)
            SymbolButton(symbol: PageIcon.close.symbol, label: "Remove", size: 10, room: 22, press: remove)
        }
        .padding(.leading, Gap.s)
        .padding(.trailing, 2)
        .frame(minHeight: 32)
        .frame(maxWidth: 320)
        .fixedSize(horizontal: false, vertical: true)
        .overlay { RoundedRectangle(cornerRadius: Corner.control).strokeBorder(colors.hairline) }
    }
}
