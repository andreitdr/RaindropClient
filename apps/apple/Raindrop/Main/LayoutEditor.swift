import SwiftUI

/// Over the main view as it would be: handles on its panes, and under it every button there is. Whatever is dragged is a
/// text to the UI, and the core knows what may go where.
struct LayoutEditor: View {
    let screen: ScreenModel
    let draft: LayoutDraft
    let rules: LayoutRules
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors
    @State private var width: CGFloat = 0
    /// What is over the tray.
    @State private var overTray: String?

    /// How much smaller the panes are than they will be, so that all of them are in sight.
    private var scale: CGFloat {
        let others = draft.panes.compactMap(\.width).reduce(0, +)
        return min(1, max(0, width - 240) / max(1, CGFloat(others)))
    }

    var body: some View {
        VStack(spacing: 0) {
            head
            Hairline()
            HStack(spacing: 0) {
                ForEach(draft.panes, id: \.id) { pane in
                    PaneCover(screen: screen, pane: pane, rules: rules, scale: scale) { content(pane) }
                        .frame(width: pane.width.map { CGFloat($0) * scale })
                        .frame(maxWidth: pane.width == nil ? .infinity : nil, maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
            .clipped()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            tray
        }
        .background(colors.rail)
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden()
    }

    /// The panes themselves, which nothing reaches meanwhile.
    @ViewBuilder private func content(_ pane: DraftPane) -> some View {
        if case let .server(view) = app.home.value.content {
            PaneContent(kind: pane.kind, server: app.model(view))
        } else if pane.kind == .servers {
            ServerRail()
        } else {
            Color.clear
        }
    }

    private var head: some View {
        HStack(spacing: Gap.s) {
            SymbolButton(symbol: PageIcon.close.symbol, label: "Cancel") { app.close(screen) }
                .keyboardShortcut(.cancelAction)
            Text(screen.page.title).place(.title).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            // What most people came for is at the end.
            ForEach(screen.page.actions.filter { $0.style != .main } + screen.page.actions.filter { $0.style == .main }, id: \.id) {
                button in PageButtonView(button: button, isBusy: false, fills: false) { screen.press(button.id) }
            }
        }
        .padding(.horizontal, Gap.s)
        .frame(height: 52)
        .foregroundStyle(colors.ink)
    }

    private var tray: some View {
        let hint = rules.hint(drag: overTray)
        return VStack(alignment: .leading, spacing: 10) {
            Text(hint.text).type(.bodySmall).foregroundStyle(hint.isRefusal ? colors.error : colors.muted)
            FlowLayout(spacing: Gap.s) {
                ForEach(draft.hidden, id: \.id) { button in
                    PageButtonView(button: button, isBusy: false, fills: false) { screen.press(button.id) }
                }
                ForEach(draft.buttons, id: \.drag) { DraftChip(button: $0, hasLabel: true) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Gap.l)
        .padding(.vertical, Gap.m)
        .background(overTray != nil && !hint.isRefusal ? colors.tint : colors.raised)
        .modifier(LayoutTarget(rules: rules, asks: true, over: { drag, _ in overTray = drag }, drop: { drag, _ in
            screen.screen.dropOnto(drag: drag, onto: .tray)
        }, onto: { _ in .tray }))
    }
}

/// How a drag from here is told from any other.
private let dragged = "raindrop-layout:"

/// Takes what is dragged, where the core lets it.
private struct LayoutTarget: ViewModifier {
    let rules: LayoutRules
    /// Whether to hear of what may not go there, to say why.
    var asks = false
    let over: (String?, CGPoint) -> Void
    let drop: (String, CGPoint) -> Void
    let onto: (CGPoint) -> LayoutDrop

    func body(content: Content) -> some View {
        content.onDrop(of: [.utf8PlainText], delegate: Delegate(target: self))
    }

    /// The text of a drag only arrives when it is dropped, so whoever begins one says what it is.
    @MainActor static var current: String?

    private struct Delegate: DropDelegate {
        let target: LayoutTarget

        private func takes(_ info: DropInfo) -> Bool {
            guard let drag = LayoutTarget.current else { return false }
            return target.rules.takes(drag: drag, onto: target.onto(info.location))
        }

        func validateDrop(info: DropInfo) -> Bool { target.asks || takes(info) }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            let takes = takes(info)
            target.over(takes || target.asks ? LayoutTarget.current : nil, info.location)
            return DropProposal(operation: takes ? .move : .forbidden)
        }

        func dropExited(info: DropInfo) { target.over(nil, info.location) }

        func performDrop(info: DropInfo) -> Bool {
            defer {
                target.over(nil, info.location)
                LayoutTarget.current = nil
            }
            guard let drag = LayoutTarget.current, takes(info) else { return false }
            target.drop(drag, info.location)
            return true
        }
    }
}

private extension View {
    func drags(_ drag: String) -> some View {
        onDrag {
            LayoutTarget.current = drag
            return NSItemProvider(object: (dragged + drag) as NSString)
        }
    }
}

/// A button as something to drag.
private struct DraftChip: View {
    let button: DraftButton
    var hasLabel = false
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: button.icon.symbol).font(.system(size: 14))
            if hasLabel { Text(button.label).type(.label).fixedSize() }
        }
        .foregroundStyle(colors.onTint)
        .padding(.horizontal, hasLabel ? Gap.m : 0)
        .frame(width: hasLabel ? nil : 32, height: 32)
        .background(colors.tint, in: .capsule)
        .contentShape(.capsule)
        .drags(button.drag)
        .help(button.label)
        .accessibilityElement()
        .accessibilityLabel(button.label)
    }
}

/// A pane that nothing in can be used, and all of can be moved.
private struct PaneCover<Content: View>: View {
    let screen: ScreenModel
    let pane: DraftPane
    let rules: LayoutRules
    let scale: CGFloat
    @ViewBuilder let content: Content
    @Environment(\.colors) private var colors
    @State private var size = CGSize.zero
    /// What is over it, and on which half.
    @State private var over: (drag: String, isAfter: Bool)?
    @State private var began: CGFloat?

    var body: some View {
        content
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .overlay {
                Rectangle()
                    .fill(colors.accent.opacity(over == nil ? 0.04 : 0.18))
                    .strokeBorder(colors.accent.opacity(0.45), lineWidth: 1.5)
                    .contentShape(.rect)
            }
            .overlay(alignment: over?.isAfter == true ? .trailing : .leading) {
                if over?.drag.hasPrefix("pane ") == true { colors.accent.frame(width: 4) }
            }
            .overlay { handle }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .modifier(LayoutTarget(rules: rules, over: { drag, place in
                over = drag.map { ($0, place.x > size.width / 2) }
            }, drop: { drag, place in
                screen.screen.dropOnto(drag: drag, onto: onto(place))
            }, onto: onto))
            .overlay(alignment: pane.grip == .right ? .trailing : .leading) { if pane.grip != nil { grip } }
            .overlay(alignment: place) {
                if let slot = pane.slot {
                    if pane.kind == .channels { personToolbar(slot) } else { toolbar(slot) }
                }
            }
    }

    private func onto(_ place: CGPoint) -> LayoutDrop {
        place.x > size.width / 2 ? .after(pane: pane.id) : .before(pane: pane.id)
    }

    private var handle: some View {
        VStack(spacing: Gap.s) {
            HStack(spacing: Gap.xs) {
                Image(systemName: "circle.grid.3x3.fill").font(.system(size: 13))
                if size.width >= 150 { Text(pane.label).type(.heading).lineLimit(1) }
                if let hide = pane.hide {
                    SymbolButton(hide, size: 13, room: 28) { screen.press(hide.id) }.environment(\.symbolInk, colors.onTint)
                }
            }
            .foregroundStyle(colors.onTint)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(colors.tint, in: .capsule)
            .contentShape(.capsule)
            .drags(pane.drag)
            .help("Drag to move \(pane.label)")
            // A pane goes beside this one, and a button into its toolbar.
            if let over, !over.drag.hasPrefix("pane ") {
                Text("Add to this toolbar")
                    .type(.label)
                    .fixedSize()
                    .foregroundStyle(colors.onAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(colors.accent, in: .capsule)
            }
        }
    }

    private var grip: some View {
        Capsule()
            .fill(pane.crowded == nil ? colors.accent : colors.error)
            .frame(width: 4, height: 48)
            .frame(width: 14)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            // From where it began, so that going past the end and back ends where the pointer is.
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { drag in
                let from = began ?? CGFloat(pane.width ?? 0)
                began = from
                let way: CGFloat = pane.grip == .right ? 1 : -1
                screen.screen.slide(id: pane.resize, value: Double(from + drag.translation.width * way / scale))
            }.onEnded { _ in began = nil })
            .help("Drag to resize")
            .accessibilityHidden(true)
    }

    private var place: Alignment {
        switch pane.kind {
        case .servers: .bottom
        case .content: .topTrailing
        default: .bottomTrailing
        }
    }

    /// The person's: across the whole pane, with its buttons in the middle as they will be. They come closer together where
    /// there is not room for all, and why that cannot be saved is above the person's name, which stays in sight.
    private func personToolbar(_ slot: DraftSlot) -> some View {
        VStack(spacing: 50) {
            if let crowded = pane.crowded {
                Text(crowded)
                    .type(.bodySmall)
                    .foregroundStyle(colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Gap.s)
                    .background(colors.errorTint, in: .rect(cornerRadius: Corner.control))
                    .background(colors.raised, in: .rect(cornerRadius: Corner.control))
            }
            HStack(spacing: 0) {
                ForEach(Array(slot.buttons.enumerated()), id: \.element.drag) { index, button in
                    SlotPlace(screen: screen, rules: rules, slot: slot.id, index: index, isColumn: false) {
                        DraftChip(button: button)
                            .frame(minWidth: 0, maxWidth: CGFloat(buttonRoom()) * scale)
                            .frame(height: 34)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 34)
            .background {
                // All of it is the end, except where a button is.
                SlotPlace(
                    screen: screen, rules: rules, slot: slot.id, index: slot.buttons.count, isColumn: false, isEnd: true
                ) {
                    ZStack {
                        Color.clear
                        if slot.buttons.isEmpty { Image(systemName: PageIcon.add.symbol).foregroundStyle(colors.accent) }
                    }
                }
            }
            .padding(3)
            .background(colors.raised, in: .rect(cornerRadius: Corner.control))
            .overlay {
                RoundedRectangle(cornerRadius: Corner.control).strokeBorder(
                    pane.crowded == nil ? colors.accent.opacity(0.5) : colors.error, lineWidth: pane.crowded == nil ? 1 : 2
                )
            }
        }
        .padding(Gap.xs)
    }

    /// Over the toolbar that it will be.
    private func toolbar(_ slot: DraftSlot) -> some View {
        let isColumn = pane.kind == .servers
        let stack = isColumn ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return stack {
            ForEach(Array(slot.buttons.enumerated()), id: \.element.drag) { index, button in
                SlotPlace(screen: screen, rules: rules, slot: slot.id, index: index, isColumn: isColumn) {
                    DraftChip(button: button).padding(3)
                }
            }
            // The end of it, and all of an empty one, which would not be seen otherwise.
            SlotPlace(screen: screen, rules: rules, slot: slot.id, index: slot.buttons.count, isColumn: isColumn) {
                if slot.buttons.isEmpty {
                    Image(systemName: PageIcon.add.symbol).foregroundStyle(colors.accent).frame(width: 36, height: 32)
                } else {
                    Color.clear.frame(width: isColumn ? 38 : 18, height: isColumn ? 18 : 38)
                }
            }
        }
        .padding(3)
        .background(colors.raised, in: .rect(cornerRadius: Corner.control))
        .overlay { RoundedRectangle(cornerRadius: Corner.control).strokeBorder(colors.accent.opacity(0.5)) }
        .padding(pane.kind == .content ? Gap.m : Gap.s)
    }
}

/// Takes a button at this place in a toolbar.
private struct SlotPlace<Content: View>: View {
    let screen: ScreenModel
    let rules: LayoutRules
    let slot: String
    let index: Int
    let isColumn: Bool
    /// Whether what is dropped goes behind all the others, and the line is there.
    var isEnd = false
    @ViewBuilder let content: Content
    @Environment(\.colors) private var colors
    @State private var isOver = false

    var body: some View {
        content
            .contentShape(.rect)
            .overlay(alignment: isEnd ? .trailing : isColumn ? .top : .leading) {
                if isOver { colors.accent.frame(width: isColumn ? nil : 3, height: isColumn ? 3 : nil) }
            }
            .modifier(LayoutTarget(rules: rules, over: { drag, _ in isOver = drag != nil }, drop: { drag, _ in
                screen.screen.dropOnto(drag: drag, onto: .at(slot: slot, index: UInt32(index)))
            }, onto: { _ in .at(slot: slot, index: UInt32(index)) }))
    }
}
