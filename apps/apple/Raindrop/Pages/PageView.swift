import SwiftUI

/// Draws a page the core describes. Every screen without a drawing of its own goes through here.
struct PageView: View {
    let screen: ScreenModel
    @Environment(\.colors) private var colors
    @FocusState private var focus: String?
    @State private var height: CGFloat = 0

    var body: some View {
        let page = screen.page
        ScrollView {
            VStack(alignment: page.look == .cover ? .center : .leading, spacing: Gap.l) {
                PageRows(screen: screen, focus: $focus)
                if let error = page.error { ErrorText(error) }
                VStack(spacing: Gap.s) {
                    ForEach(page.actions, id: \.id) { action in
                        PageButtonView(button: action, isBusy: page.busy, fills: true) { screen.press(action.id) }
                    }
                }
                .padding(.top, Gap.s)
            }
            .multilineTextAlignment(page.look == .cover ? .center : .leading)
            .frame(maxWidth: 420)
            .padding(Gap.xl)
            .frame(maxWidth: .infinity)
            // In the middle where all of it fits, and otherwise from its top.
            .frame(minHeight: height)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        // Under the keyboard too, whose corners are round.
        .background { (page.look == .pane ? colors.chat : colors.sidebar).ignoresSafeArea() }
        .foregroundStyle(colors.ink)
        .disabled(page.busy)
        .focusesFirstField(of: page, $focus)
    }
}

/// The sections of a page, without its buttons.
struct PageRows: View {
    let screen: ScreenModel
    var focus: FocusState<String?>.Binding

    var body: some View {
        let page = screen.page
        ForEach(Array(page.sections.enumerated()), id: \.offset) { _, section in
            if let heading = section.heading {
                Text(heading).type(.titleSmall).padding(.top, Gap.s)
            }
            // Fields keep what is typed in them while the rows around them come and go.
            ForEach(section.rows.identified, id: \.id) { row in
                PageRowView(row: row.row, screen: screen, focus: focus)
            }
        }
    }
}

extension [PageRow] {
    /// Rows with something in them go by their own name, and the others by their place among their kind.
    var identified: [(id: String, row: PageRow)] {
        var counts: [String: Int] = [:]
        return map { row in
            let kind = switch row {
            case let .field(field): "field \(field.id)"
            case let .switch(id, _, _, _, _): "switch \(id)"
            case let .choice(id, _, _, _, _): "choice \(id)"
            case let .segments(id, _, _, _, _): "segments \(id)"
            case let .slider(slider): "slider \(slider.id)"
            case let .color(_, field): "field \(field.id)"
            case let .link(link): "link \(link.id)"
            case .mark: "mark"
            case .heading: "heading"
            case .text: "text"
            case .person: "person"
            case .picture: "picture"
            case .files: "files"
            case .buttons: "buttons"
            case .words: "words"
            case .code: "code"
            case .number: "number"
            case let .found(found): "found \(found.id)"
            case .waiting: "waiting"
            case .progress: "progress"
            case .scanner: "scanner"
            case .notice: "notice"
            case .themes: "themes"
            case .preview: "preview"
            case .sources: "sources"
            case .theme: "theme"
            case .layout: "layout"
            }
            counts[kind, default: 0] += 1
            return ("\(kind) \(counts[kind, default: 0])", row)
        }
    }
}

struct PageRowView: View {
    let row: PageRow
    let screen: ScreenModel
    var focus: FocusState<String?>.Binding
    @Environment(\.colors) private var colors

    var body: some View {
        switch row {
        case let .mark(mark):
            switch mark {
            case .fallingDrop: FallingDrop()
            case .drop: DropMark()
            }
        case let .heading(text):
            Text(text).place(.headline).accessibilityAddTraits(.isHeader)
        case let .text(text, tone):
            Text(text)
                .type(.body)
                .foregroundStyle(tone == .muted ? colors.muted : tone == .error ? colors.error : colors.ink)
                .fixedSize(horizontal: false, vertical: true)
        case let .field(field):
            PageFieldView(field: field, screen: screen, focus: focus)
        case let .switch(id, label, detail, on, enabled):
            Toggle(isOn: Binding { on } set: { screen.screen.switch(id: id, on: $0) }) {
                Labelled(label, detail: detail)
            }
            .toggleStyle(.atTheEnd)
            .disabled(!enabled)
        case let .choice(id, label, detail, options, chosen):
            HStack(spacing: Gap.l) {
                Labelled(label, detail: detail)
                Spacer(minLength: 0)
                ChoicePicker(label: label, options: options, chosen: chosen) { screen.screen.choose(id: id, option: $0) }
            }
        case let .segments(id, label, options, chosen, enabled):
            Picker(label, selection: Binding { chosen } set: { screen.screen.choose(id: id, option: $0) }) {
                ForEach(options, id: \.id) { Label($0.label, systemImage: $0.icon.symbol).tag($0.id) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .disabled(!enabled)
        case let .slider(slider):
            VStack(spacing: Gap.xs) {
                HStack(spacing: Gap.s) {
                    if let icon = slider.icon { Image(systemName: icon.symbol).foregroundStyle(colors.muted) }
                    Text(slider.label).type(.bodyLarge)
                    Spacer(minLength: 0)
                    Text(slider.shown).type(.body).monospacedDigit().foregroundStyle(colors.muted)
                }
                Slider(value: Binding { slider.value } set: { screen.slide(slider, to: $0) }, in: 0 ... slider.most)
                    .accessibilityLabel(slider.label)
                    .accessibilityValue(slider.shown)
            }
        case let .preview(view):
            PreviewView(view: view)
        case let .sources(sources):
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: Gap.m)], spacing: Gap.m) {
                ForEach(sources, id: \.id) { SourceView(source: $0, press: screen.press) }
            }
        case let .link(link):
            PageLinkView(link: link, screen: screen)
        case let .person(avatar, name, about):
            HStack(spacing: Gap.m) {
                AvatarView(avatar: avatar, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).type(.title).lineLimit(1).accessibilityAddTraits(.isHeader)
                    if let about {
                        Text(about).type(.body).foregroundStyle(colors.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case let .picture(avatar):
            AvatarView(avatar: avatar, size: 96).frame(maxWidth: .infinity)
        case let .files(files, shelf):
            FilesView(files: files, shelf: shelf)
        case let .buttons(buttons):
            HStack(spacing: Gap.s) {
                ForEach(buttons, id: \.id) { button in
                    PageButtonView(button: button, isBusy: false, fills: false) { screen.press(button.id) }
                }
            }
        case let .words(words):
            WordsView(words: words)
        case let .code(text, qr):
            CodeView(text: text, qr: qr)
        case let .number(label, digits, detail, strong):
            NumberView(label: label, digits: digits, detail: detail, strong: strong)
        case let .found(found):
            FoundView(found: found, press: screen.press)
        case let .waiting(label):
            HStack(spacing: Gap.m) {
                ProgressView().controlSize(.small)
                if let label { Text(label).type(.body).foregroundStyle(colors.muted) }
            }
        case let .progress(label, part):
            // A phone's bar stands still while nobody knows how far it is.
            Group {
                if let part { ProgressView(value: part) } else { ProgressView().controlSize(.small) }
            }
            .accessibilityLabel(label)
        case let .scanner(id, without):
            ScannerView(without: without) { screen.screen.write(id: id, text: $0) }
        case let .notice(notice):
            HStack(spacing: Gap.m) {
                Image(systemName: notice.icon.symbol).foregroundStyle(colors.attention).frame(width: 22)
                Text(notice.text).type(.body).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                PageButtonView(button: notice.button, isBusy: false, fills: false) { screen.press(notice.button.id) }
            }
        case let .theme(paint):
            ThemeMiniature(paint: paint)
                .frame(height: 200)
                .clipShape(.rect(cornerRadius: Corner.control))
                .overlay { RoundedRectangle(cornerRadius: Corner.control).strokeBorder(colors.hairline) }
                .accessibilityHidden(true)
        case let .color(color, field):
            HStack(spacing: Gap.m) {
                Circle().fill(Color(argb: color)).overlay { Circle().strokeBorder(colors.hairline) }.frame(width: 32, height: 32)
                PageFieldView(field: field, screen: screen, focus: focus)
            }
        case .themes, .layout:
            // Settings draw the first without a card around them, and the second has a page to itself.
            EmptyView()
        }
    }
}

/// As wide as what is chosen.
private struct ChoicePicker: View {
    let label: String
    let options: [PageChoice]
    let chosen: String
    let choose: (String) -> Void

    var body: some View {
        #if os(macOS)
        // A Mac's picker is as wide as its widest option, which leaves a hole behind a shorter one.
        let shown = options.first { $0.id == chosen }?.label ?? ""
        Menu { picker.pickerStyle(.inline) } label: { Text(shown) }
            .fixedSize()
            .accessibilityLabel(label)
            .accessibilityValue(shown)
        #else
        picker.fixedSize()
        #endif
    }

    private var picker: some View {
        Picker(label, selection: Binding { chosen } set: { choose($0) }) {
            ForEach(options, id: \.id) { Text($0.label).tag($0.id).selectionDisabled(!$0.enabled) }
        }
        .labelsHidden()
    }
}

/// What the person's own camera sees.
private struct PreviewView: View {
    let view: PagePreview
    @Environment(\.colors) private var colors

    var body: some View {
        colors.field
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                switch view {
                case .waiting: ProgressView()
                case let .live(feed, isMirrored):
                    FeedView(feed: feed, isMirrored: isMirrored).accessibilityElement().accessibilityLabel("Your camera")
                case let .failed(text, detail):
                    VStack(spacing: Gap.xs) {
                        Image(systemName: PageIcon.videoOff.symbol).foregroundStyle(colors.error)
                        Text(text).type(.body)
                        Text(detail).type(.bodySmall).foregroundStyle(colors.muted).lineLimit(3)
                    }
                    .multilineTextAlignment(.center)
                    .padding(Gap.l)
                }
            }
            .clipShape(.rect(cornerRadius: Corner.card))
    }
}

/// A screen or a window, as it looks right now.
private struct SourceView: View {
    let source: PageSource
    let press: (String) -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        Button { press(source.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    colors.rail
                    if let picture = source.picture.flatMap(CGImage.from) {
                        Image(decorative: picture, scale: 1).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: source.icon.symbol).foregroundStyle(colors.muted)
                    }
                }
                .frame(height: 104)
                .clipShape(.rect(cornerRadius: Corner.small))
                Text(source.name).type(.bodySmall).lineLimit(1)
            }
            .padding(6)
            .overlay {
                RoundedRectangle(cornerRadius: Corner.control)
                    .strokeBorder(source.chosen ? colors.accent : colors.outline, lineWidth: source.chosen ? 2 : 1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(source.chosen ? .isSelected : [])
    }
}

/// The label takes the row, and the switch is at its end.
private struct ToggleAtTheEnd: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Gap.l) {
            configuration.label
            Spacer(minLength: 0)
            Toggle(isOn: configuration.$isOn) { configuration.label }.labelsHidden().toggleStyle(.switch)
                // It draws a little beyond itself, and what scrolls cuts that off.
                .padding(.trailing, 2)
        }
    }
}

extension ToggleStyle where Self == ToggleAtTheEnd {
    static var atTheEnd: ToggleAtTheEnd { ToggleAtTheEnd() }
}

struct ErrorText: View {
    let text: String
    @Environment(\.colors) private var colors

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .type(.body)
            .foregroundStyle(colors.error)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}

struct Labelled: View {
    let label: String
    let detail: String?
    let isDanger: Bool
    @Environment(\.colors) private var colors

    init(_ label: String, detail: String?, isDanger: Bool = false) {
        self.label = label
        self.detail = detail
        self.isDanger = isDanger
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).type(.bodyLarge).foregroundStyle(isDanger ? colors.error : colors.ink)
            if let detail { Text(detail).type(.bodySmall).foregroundStyle(colors.muted) }
        }
    }
}

/// Leads somewhere, or has a menu.
struct PageLinkView: View {
    let link: PageLink
    let screen: ScreenModel
    @Environment(\.colors) private var colors

    var body: some View {
        let row = HStack(spacing: Gap.m) {
            if let icon = link.icon {
                Image(systemName: icon.symbol).foregroundStyle(link.danger ? colors.error : colors.muted).frame(width: 22)
            }
            Labelled(link.label, detail: link.detail, isDanger: link.danger)
            Spacer(minLength: 0)
            if let button = link.button {
                PageButtonView(button: button, isBusy: false, fills: false) { screen.press(button.id) }
            } else if !link.menu.isEmpty {
                Menu("More", systemImage: "ellipsis") { MenuItems(items: link.menu, pick: screen.press) }
                    .labelStyle(.iconOnly)
                    .menuStyle(.borderlessButton)
                    .fixedSize()
            } else if link.opens {
                Image(systemName: "chevron.forward").imageScale(.small).foregroundStyle(colors.muted)
            }
        }
        .contentShape(.rect)
        if link.opens {
            Button { screen.press(link.id) } label: { row }
                .buttonStyle(.plain)
                .disabled(!link.enabled)
                .contextMenu { MenuItems(items: link.menu, pick: screen.press) }
        } else {
            row
        }
    }
}

/// Numbered, in columns, and made to be selected.
struct WordsView: View {
    let words: [String]
    @Environment(\.colors) private var colors

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), alignment: .leading)], spacing: Gap.s) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                HStack(spacing: Gap.xs) {
                    Text("\(index + 1)").type(.bodySmall).monospacedDigit().foregroundStyle(colors.muted)
                        .frame(width: 20, alignment: .trailing)
                    Text(word).type(.label).textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Gap.m)
        .background(colors.field, in: .rect(cornerRadius: Corner.card))
    }
}

/// Digits to compare with somebody else's.
private struct NumberView: View {
    let label: String
    let digits: String
    let detail: String
    let strong: Bool
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Gap.xs) {
            if !label.isEmpty { Text(label).type(.label).foregroundStyle(colors.muted) }
            Text(lines)
                .font(.system(size: 15, weight: strong ? .bold : .regular, design: .monospaced))
                .lineSpacing(6)
                .textSelection(.enabled)
            if !detail.isEmpty { Text(detail).font(.system(size: 12, design: .monospaced)).foregroundStyle(colors.muted) }
        }
    }

    /// Four groups of five to a line.
    private var lines: String {
        let digits = Array(digits)
        let groups = stride(from: 0, to: digits.count, by: 5).map { String(digits[$0 ..< min($0 + 5, digits.count)]) }
        let lines = stride(from: 0, to: groups.count, by: 4).map { groups[$0 ..< min($0 + 4, groups.count)] }
        return lines.map { $0.joined(separator: " ") }.joined(separator: "\n")
    }
}

/// A message found somewhere else.
private struct FoundView: View {
    let found: Found
    let press: (String) -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Gap.s) {
            if found.id.isEmpty {
                words.textSelection(.enabled)
            } else {
                Button { press(found.id) } label: { words.contentShape(.rect) }.buttonStyle(.plain)
            }
            if let button = found.button { SymbolButton(button, size: 13) { press(button.id) } }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            if found.author.isEmpty {
                SpansText(spans: found.text)
                Text(found.place).type(.bodySmall).foregroundStyle(colors.muted)
            } else {
                HStack(spacing: Gap.s) {
                    Text(found.author).type(.titleSmall).lineLimit(1)
                    Text(found.place).type(.bodySmall).foregroundStyle(colors.muted).lineLimit(1)
                }
                SpansText(spans: found.text).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// To be scanned or typed by another device.
struct CodeView: View {
    let text: String
    let qr: Qr?

    var body: some View {
        VStack(spacing: Gap.l) {
            if let qr {
                Canvas { context, size in
                    let count = Int(qr.size), square = size.width / CGFloat(count)
                    var path = Path()
                    for (index, dark) in qr.dark.enumerated() where dark {
                        // A hair larger, so that no light shows between two of them.
                        path.addRect(CGRect(
                            x: CGFloat(index % count) * square, y: CGFloat(index / count) * square,
                            width: square + 0.3, height: square + 0.3
                        ))
                    }
                    context.fill(path, with: .color(.black))
                }
                .frame(width: 200, height: 200)
                .padding(Gap.l)
                .background(.white, in: .rect(cornerRadius: Corner.card))
                .accessibilityLabel("QR code")
            }
            Text(text).font(.system(.body, design: .monospaced)).multilineTextAlignment(.center).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity)
    }
}
