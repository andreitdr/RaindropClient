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
                DialogView(screen: $0)
                    .modifier(DialogLayer(dialogs: dialogs.dropFirst()))
                    .environment(\.colors, colors)
                    .environment(app)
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
            Text(page.title)
                .type(.title)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Gap.xl)
                .padding(.bottom, Gap.l)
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
        .frame(width: 480)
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
