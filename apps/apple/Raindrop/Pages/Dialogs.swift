import SwiftUI

extension View {
    /// Shows `dialogs` over this, each over the one before it.
    func dialogs(_ dialogs: ArraySlice<ScreenModel>) -> some View {
        modifier(DialogLayer(dialogs: dialogs))
    }
}

private struct DialogLayer: ViewModifier {
    let dialogs: ArraySlice<ScreenModel>
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors

    func body(content: Content) -> some View {
        let first = dialogs.first
        let isQuestion = first?.page.look == .question
        content
            .sheet(item: Binding { isQuestion ? nil : first } set: { if $0 == nil, let first { app.close(first) } }) {
                SheetView(screen: $0)
                    .modifier(DialogLayer(dialogs: dialogs.dropFirst()))
                    .environment(\.colors, colors)
                    .environment(app)
                    .preferredColorScheme(colors.paint.dark ? .dark : .light)
            }
            .alert(
                first?.page.title ?? "",
                isPresented: Binding { isQuestion } set: { if !$0, let first { app.close(first) } },
                presenting: isQuestion ? first : nil
            ) { question in
                ForEach(question.page.actions, id: \.id) { action in
                    Button(action.label, role: action.id == "cancel" ? .cancel : action.isDangerous ? .destructive : nil) {
                        question.press(action.id)
                    }
                }
            } message: { question in
                Text(question.page.texts.joined(separator: "\n\n"))
            }
    }
}

private extension Page {
    var texts: [String] {
        sections.flatMap(\.rows).compactMap { if case let .text(text, _) = $0 { text } else { nil } }
    }
}

private struct SheetView: View {
    let screen: ScreenModel

    var body: some View {
        if screen.page.look == .panel { PanelView(screen: screen) } else { DialogView(screen: screen) }
    }
}

/// A tall list. What there is to write or choose stays above it.
private struct PanelView: View {
    let screen: ScreenModel
    @Environment(\.colors) private var colors
    @FocusState private var focus: String?

    var body: some View {
        let page = screen.page
        let rows = page.sections.flatMap(\.rows).identified
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Gap.m) {
                if let first = rows.first, first.row.isSearch {
                    PageRowView(row: first.row, screen: screen, focus: $focus)
                } else {
                    Text(page.title).type(.title).lineLimit(1).accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                ForEach(page.actions, id: \.id) { action in
                    SymbolButton(symbol: PageIcon.close.symbol, label: action.label) { screen.press(action.id) }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(EdgeInsets(top: Gap.m, leading: Gap.l, bottom: Gap.s, trailing: Gap.s))
            ForEach(rows, id: \.id) { row in
                if case let .choice(id, label, _, options, chosen) = row.row {
                    Picker(label, selection: Binding { chosen } set: { screen.screen.choose(id: id, option: $0) }) {
                        ForEach(options, id: \.id) { Text($0.label).tag($0.id) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .padding(.horizontal, Gap.l)
                    .padding(.bottom, Gap.m)
                }
            }
            Hairline()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Gap.l) {
                    ForEach(rows, id: \.id) { row in
                        if !row.row.staysAbove { PageRowView(row: row.row, screen: screen, focus: $focus) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Gap.l)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .foregroundStyle(colors.ink)
        .focusesFirstField(of: page, $focus)
        #if os(macOS)
        .frame(width: 600, height: 600)
        .background(colors.raised)
        #else
        .presentationBackground(colors.raised)
        .presentationDetents([.large])
        #endif
    }
}

private extension PageRow {
    var isSearch: Bool { if case let .field(field) = self { field.kind == .search } else { false } }
    var staysAbove: Bool { if case .choice = self { true } else { isSearch } }
}

/// A sheet: what it is about, its rows, and its buttons at the foot. It is as tall as what is in it, as far as there is
/// room, and then its rows scroll.
private struct DialogView: View {
    let screen: ScreenModel
    @Environment(\.colors) private var colors
    @FocusState private var focus: String?
    @State private var rowsHeight: CGFloat = 200
    @State private var titleHeight: CGFloat = 0
    @State private var footHeight: CGFloat = 0

    var body: some View {
        let page = screen.page
        VStack(alignment: .leading, spacing: 0) {
            // One about a person begins with them.
            Text(page.title)
                .type(.title)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: page.title.isEmpty ? 0 : nil)
                .padding(.top, Gap.xl)
                .padding(.bottom, page.title.isEmpty ? 0 : Gap.l)
                .reportsHeight($titleHeight)
            ScrollView {
                VStack(alignment: .leading, spacing: Gap.l) {
                    PageRows(screen: screen, focus: $focus)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .reportsHeight($rowsHeight)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .frame(maxHeight: rowsHeight)
            VStack(alignment: .leading, spacing: Gap.l) {
                if let error = page.error { ErrorText(error) }
                buttons
            }
            .padding(.vertical, Gap.xl)
            .reportsHeight($footHeight)
        }
        .padding(.horizontal, Gap.xl)
        .foregroundStyle(colors.ink)
        .disabled(page.busy)
        .focusesFirstField(of: page, $focus)
        .interactiveDismissDisabled(page.stays || page.busy)
        #if os(macOS)
        .frame(width: page.look == .picker ? 720 : 480)
        .frame(maxHeight: 640)
        .background(colors.raised)
        #else
        .frame(maxWidth: 560, maxHeight: .infinity, alignment: .top)
        .presentationBackground(colors.raised)
        .presentationDetents([.height(titleHeight + rowsHeight + footHeight)])
        #endif
    }

    @ViewBuilder private var buttons: some View {
        let page = screen.page
        let drawn = { (fills: Bool) in
            { (action: PageButton) in
                PageButtonView(button: action, isBusy: page.busy, fills: fills) { screen.press(action.id) }
            }
        }
        #if os(macOS)
        // The one most people came for is at the end, as everywhere on the Mac.
        HStack(spacing: Gap.s) {
            Spacer(minLength: 0)
            ForEach(page.actions.reversed(), id: \.id, content: drawn(false))
        }
        #else
        VStack(spacing: Gap.s) { ForEach(page.actions, id: \.id, content: drawn(true)) }
        #endif
    }
}

private extension View {
    func reportsHeight(_ height: Binding<CGFloat>) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height.wrappedValue = $0 }
    }
}
