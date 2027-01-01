import SwiftUI

/// Sections to scroll through, each a card, and beside them the list they are chosen from where there is room.
struct SettingsView: View {
    let screen: ScreenModel
    @Environment(\.colors) private var colors
    @FocusState private var focus: String?

    var body: some View {
        let page = screen.page
        HStack(spacing: 0) {
            if let nav = page.nav {
                SettingsNav(nav: nav, press: screen.press).frame(width: 240)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Gap.l) {
                    if let nav = page.nav {
                        Text(nav.heading).place(.headline).padding(.leading, Gap.xs).accessibilityAddTraits(.isHeader)
                    }
                    ForEach(Array(page.sections.enumerated()), id: \.offset) { _, section in
                        SettingsSection(section: section, screen: screen, focus: $focus)
                    }
                }
                .frame(maxWidth: 720)
                .padding(.vertical, Gap.xl)
                .padding(.horizontal, Gap.l)
                .frame(maxWidth: .infinity)
            }
            // Another page starts at its top.
            .id(page.nav?.heading)
            .background(page.nav == nil ? colors.sidebar : colors.chat)
            // By itself it goes on under the edges of the screen.
            .clipShape(page.nav == nil ? AnyShape(Rectangle().inset(by: -200)) : AnyShape(.rect(cornerRadius: Corner.sheet)))
            .padding([.bottom, .trailing], page.nav == nil ? 0 : Gap.s)
        }
        .background(colors.sidebar)
        .foregroundStyle(colors.ink)
        .disabled(page.busy)
    }
}

private struct SettingsNav: View {
    let nav: PageNav
    let press: (String) -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(nav.groups, id: \.heading) { group in
                    Text(group.heading)
                        .type(.titleSmall)
                        .padding(EdgeInsets(top: Gap.l, leading: Gap.m, bottom: 6, trailing: Gap.m))
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.entries, id: \.id) { entry in
                        Button { press(entry.id) } label: {
                            HStack(spacing: Gap.m) {
                                Image(systemName: entry.icon.symbol).foregroundStyle(colors.muted).frame(width: 20)
                                Text(entry.label).type(.body).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(entry.chosen ? colors.ink : colors.muted)
                            .padding(.horizontal, Gap.m)
                            .frame(minHeight: 36)
                            .background(entry.chosen ? colors.chat : .clear, in: .rect(cornerRadius: Corner.control))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(entry.chosen ? .isSelected : [])
                    }
                    if group.entries.isEmpty, let nothing = group.nothing {
                        Text(nothing).type(.bodySmall).foregroundStyle(colors.muted)
                            .padding(.horizontal, Gap.m).padding(.vertical, Gap.s)
                    }
                }
            }
            .padding(Gap.s)
        }
    }
}

private struct SettingsSection: View {
    let section: PageSection
    let screen: ScreenModel
    var focus: FocusState<String?>.Binding
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Gap.s) {
            if let heading = section.heading {
                Text(heading).type(.titleSmall).padding(.leading, Gap.xs).accessibilityAddTraits(.isHeader)
            }
            if case let .themes(themes, button) = section.rows.first {
                ThemesView(themes: themes, press: screen.press)
                PageButtonView(button: button, isBusy: screen.page.busy, fills: false) { screen.press(button.id) }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(section.rows.identified.enumerated()), id: \.element.id) { place, row in
                        if place > 0 { Rectangle().fill(colors.hairline).frame(height: 1) }
                        PageRowView(row: row.row, screen: screen, focus: focus)
                            .padding(.horizontal, Gap.l)
                            .padding(.vertical, Gap.m)
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .background { if case .notice = row.row { colors.attentionTint } }
                    }
                }
                .background(colors.raised)
                .clipShape(.rect(cornerRadius: Corner.card))
            }
        }
    }
}

/// Themes to choose from, up to four beside each other.
private struct ThemesView: View {
    let themes: [ThemeCard]
    let press: (String) -> Void
    @State private var width: CGFloat = 0
    @Environment(\.colors) private var colors

    var body: some View {
        let columns = min(4, max(1, Int(width / 200)))
        LazyVGrid(columns: Array(repeating: GridItem(spacing: Gap.m), count: columns), spacing: Gap.m) {
            ForEach(themes, id: \.id) { theme in
                Button { press(theme.id) } label: { card(theme) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(theme.chosen ? .isSelected : [])
                    .overlay(alignment: .bottomTrailing) {
                        HStack(spacing: 0) {
                            ForEach(theme.buttons, id: \.id) { button in
                                SymbolButton(button, size: 13, room: 30) { press(button.id) }
                            }
                            if theme.chosen {
                                Image(systemName: "checkmark").foregroundStyle(colors.accent).frame(width: 30, height: 30)
                                    .allowsHitTesting(false)
                            }
                        }
                        .padding(Gap.s)
                    }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func card(_ theme: ThemeCard) -> some View {
        VStack(alignment: .leading, spacing: Gap.s) {
            ZStack {
                ForEach(Array(theme.paints.enumerated()), id: \.offset) { index, paint in
                    ThemeMiniature(paint: paint).clipShape(index == 0 ? AnyShape(.rect) : AnyShape(FarSide()))
                }
            }
            .frame(height: 104)
            .clipShape(.rect(cornerRadius: Corner.control))
            .overlay { RoundedRectangle(cornerRadius: Corner.control).strokeBorder(colors.hairline) }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(theme.name).type(.titleSmall).lineLimit(1)
                if let detail = theme.detail {
                    Text(detail).type(.labelSmall).foregroundStyle(colors.muted).lineLimit(2)
                }
            }
            .padding(.leading, Gap.xs)
            // Beside its buttons and its mark.
            .padding(.trailing, 30 * CGFloat(theme.buttons.count + (theme.chosen ? 1 : 0)))
            .frame(minHeight: 40, alignment: .top)
        }
        .padding(Gap.s)
        // As high as the highest beside it.
        .frame(maxHeight: .infinity, alignment: .top)
        .background(colors.raised, in: .rect(cornerRadius: Corner.card))
        .overlay {
            RoundedRectangle(cornerRadius: Corner.card)
                .strokeBorder(theme.chosen ? colors.accent : colors.hairline, lineWidth: theme.chosen ? 2 : 1)
        }
        .contentShape(.rect)
    }
}

/// What is right of a slanted line.
private struct FarSide: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.width * 0.62, y: 0))
            path.addLine(to: CGPoint(x: rect.width, y: 0))
            path.addLine(to: CGPoint(x: rect.width, y: rect.height))
            path.addLine(to: CGPoint(x: rect.width * 0.38, y: rect.height))
            path.closeSubpath()
        }
    }
}

/// The main view in a theme's colours, small: the rail, the channels and a conversation.
struct ThemeMiniature: View {
    let paint: Paint

    var body: some View {
        let colors = Colors(paint: paint)
        Canvas { context, size in
            // Drawn on a grid a hundred high.
            let unit = size.height / 100, width = size.width / unit, sheet = width - 68
            context.scaleBy(x: unit, y: unit)
            func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: Color, _ radius: CGFloat) {
                let shape = Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius)
                context.fill(shape, with: .color(color))
            }
            func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: Color) {
                box(x - radius, y - radius, radius * 2, radius * 2, color, radius)
            }
            let muted = colors.muted.opacity(0.7)
            box(0, 0, width, 100, colors.sidebar, 0)
            box(0, 0, 22, 100, colors.rail, 0)
            dot(11, 14, 6, colors.accent)
            dot(11, 31, 6, colors.raised)
            dot(11, 48, 6, colors.raised)
            box(26, 10, 22, 5, colors.ink, 2.5)
            box(24, 24, 36, 12, colors.chat, 4)
            box(28, 28.5, 18, 3, colors.ink, 1.5)
            box(28, 43.5, 22, 3, muted, 1.5)
            dot(55, 45, 2.2, colors.lamp)
            box(28, 57.5, 15, 3, muted, 1.5)
            dot(30, 88, 4.5, colors.raised)
            dot(33, 91, 2, colors.online)
            box(64, 4, sheet, 92, colors.chat, 7)
            for (y, name, words) in [(16.0, 0.22, 0.6), (40.0, 0.16, 0.42)] {
                dot(75, y + 4, 5, muted)
                box(84, y, sheet * name, 3.4, colors.ink, 1.7)
                box(84, y + 7, sheet * words, 3, muted, 1.5)
            }
            box(84, 53, sheet * 0.3, 3, colors.accent, 1.5)
            box(69, 76, sheet - 10, 14, colors.raised, 5)
            box(width - 20, 79, 8, 8, colors.accent, 3)
        }
    }
}
