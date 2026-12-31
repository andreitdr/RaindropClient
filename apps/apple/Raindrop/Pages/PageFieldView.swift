import SwiftUI

/// Something to type into: its name inside a ring, above what is typed.
struct PageFieldView: View {
    let field: PageField
    let screen: ScreenModel
    var focus: FocusState<String?>.Binding
    @Environment(\.colors) private var colors
    @State private var text: String

    init(field: PageField, screen: ScreenModel, focus: FocusState<String?>.Binding) {
        self.field = field
        self.screen = screen
        self.focus = focus
        _text = State(initialValue: field.value)
    }

    var body: some View {
        if field.kind == .search { search } else { labelled }
    }

    /// Without a ring around it, as it is the head of what is below.
    private var search: some View {
        HStack(spacing: Gap.m) {
            Image(systemName: PageIcon.search.symbol).foregroundStyle(colors.muted)
            input
                .type(.bodyLarge)
                .textFieldStyle(.plain)
                .focused(focus, equals: field.id)
                .accessibilityLabel(field.label)
                #if os(iOS)
                .submitLabel(.search)
                #endif
        }
        .padding(.vertical, Gap.s)
    }

    private var labelled: some View {
        let isFocused = focus.wrappedValue == field.id
        let ring = field.problem != nil ? colors.error : isFocused ? colors.accent : .clear
        return VStack(alignment: .leading, spacing: Gap.xs) {
            VStack(alignment: .leading, spacing: 2) {
                Text(field.label)
                    .type(.labelSmall)
                    .foregroundStyle(field.problem != nil ? colors.error : isFocused ? colors.accent : colors.muted)
                    .accessibilityHidden(true)
                input
                    .type(.bodyLarge)
                    .textFieldStyle(.plain)
                    .focused(focus, equals: field.id)
                    .accessibilityLabel(field.label)
                    .accessibilityHint(field.problem ?? field.detail ?? "")
                    #if os(iOS)
                    .submitLabel(isLast ? .go : .next)
                    .onSubmit(goOn)
                    #endif
            }
            .padding(.horizontal, 14)
            .padding(.vertical, Gap.s)
            .background(colors.field, in: .rect(cornerRadius: Corner.control))
            .overlay {
                RoundedRectangle(cornerRadius: Corner.control).strokeBorder(ring, lineWidth: isFocused ? 2 : 1)
            }
            .contentShape(.rect)
            .onTapGesture { focus.wrappedValue = field.id }
            if let below = field.problem ?? field.detail {
                Text(below)
                    .type(.bodySmall)
                    .foregroundStyle(field.problem != nil ? colors.error : colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
            }
        }
        .multilineTextAlignment(.leading)
        .onChange(of: field.version) { text = field.value }
    }

    /// The core hears of every letter at once, so that the return key right after one finds it there.
    private var typed: Binding<String> {
        Binding { text } set: { new in
            guard new != text else { return }
            text = new
            screen.screen.write(id: field.id, text: new)
        }
    }

    @ViewBuilder private var input: some View {
        let example = field.example.map { Text($0) }
        switch field.kind {
        case .secret: SecureField("", text: typed, prompt: example)
        case .lines: TextField("", text: typed, prompt: example, axis: .vertical).lineLimit(3...8).exact()
        case .paragraph: TextField("", text: typed, prompt: example, axis: .vertical).lineLimit(3...8)
        case .plain, .search: TextField("", text: typed, prompt: example)
        case .exact: TextField("", text: typed, prompt: example).exact()
        #if os(iOS)
        case .capitals: TextField("", text: typed, prompt: example).exact().textInputAutocapitalization(.characters)
        case .address: TextField("", text: typed, prompt: example).exact().keyboardType(.URL)
        case .number: TextField("", text: typed, prompt: example).exact().keyboardType(.numberPad)
        #else
        case .capitals, .address, .number: TextField("", text: typed, prompt: example).exact()
        #endif
        }
    }

    #if os(iOS)
    private var isLast: Bool { screen.page.fields.last?.id == field.id }

    /// The return key goes to the next field, and from the last one on.
    private func goOn() {
        let fields = screen.page.fields.map(\.id)
        if let place = fields.firstIndex(of: field.id), place + 1 < fields.count {
            focus.wrappedValue = fields[place + 1]
        } else if let main = screen.main {
            screen.press(main.id)
        }
    }
    #endif
}

private extension View {
    /// Nothing may correct what is typed.
    func exact() -> some View {
        #if os(iOS)
        autocorrectionDisabled().textInputAutocapitalization(.never)
        #else
        autocorrectionDisabled()
        #endif
    }
}

extension View {
    /// Whoever opens a page to type can begin at once.
    func focusesFirstField(of page: Page, _ focus: FocusState<String?>.Binding) -> some View {
        onChange(of: page.fields.map(\.id), initial: true) { _, fields in
            #if os(iOS)
            // The keyboard would hide what there is to look at first.
            if page.showsCode { return }
            #endif
            if page.showsTheme { return }
            if let first = fields.first, focus.wrappedValue.map(fields.contains) != true { focus.wrappedValue = first }
        }
    }
}

extension Page {
    var showsCode: Bool {
        sections.flatMap(\.rows).contains { if case .code = $0 { true } else { false } }
    }

    /// What there is to choose are the colors, and the name is a good one already.
    var showsTheme: Bool {
        sections.flatMap(\.rows).contains { if case .theme = $0 { true } else { false } }
    }

    var fields: [PageField] {
        sections.flatMap(\.rows).compactMap {
            switch $0 {
            case let .field(field), let .color(_, field): field
            default: nil
            }
        }
    }
}
