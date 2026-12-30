import SwiftUI

#if os(macOS)
typealias HostingController = NSHostingController
private typealias Representable = NSViewRepresentable
#else
typealias HostingController = UIHostingController
private typealias Representable = UIViewRepresentable
#endif

/// A list that is read from its newest end, such as a conversation.
///
/// Rows are placed by their distance from the bottom, so older ones extend the far end and nothing on screen moves.
/// Whatever changes elsewhere (a new message, a row that turns out taller than guessed, another window width), the
/// rows being read keep their place; at the newest end, the list stays there. SwiftUI's own lists guess at both.
struct TimelineList<Item: Identifiable & Equatable, Row: View>: Representable where Item.ID == String {
    /// Oldest first.
    let items: [Item]
    /// The colours. Rows are drawn again with others, and otherwise only when their item is another.
    var look = Paint()
    /// Whether the newest row stays in view once it is.
    var staysAtEnd = true
    /// Where to scroll to, once for each turn.
    var aim = Aim(turn: 0, row: nil)
    /// Whether the newest row is in view, or nearly so, after every scroll and change.
    var onScroll: (Bool) -> Void = { _ in }
    @ViewBuilder let row: (Item) -> Row

    private func update(_ view: TimelineScrollView<Item, Row>) {
        view.onScroll = onScroll
        view.staysAtEnd = staysAtEnd
        view.show(items, look: look, row: row)
        view.follow(aim)
    }

    #if os(macOS)
    func makeNSView(context: Context) -> TimelineScrollView<Item, Row> { TimelineScrollView() }
    func updateNSView(_ view: TimelineScrollView<Item, Row>, context: Context) { update(view) }
    #else
    func makeUIView(context: Context) -> TimelineScrollView<Item, Row> { TimelineScrollView() }
    func updateUIView(_ view: TimelineScrollView<Item, Row>, context: Context) { update(view) }
    #endif
}

final class TimelineScrollView<Item: Identifiable & Equatable, Row: View>: NewestFirstScrollView
    where Item.ID == String {
    fileprivate var onScroll: (Bool) -> Void = { _ in }
    fileprivate var staysAtEnd = true
    private var look = Paint()
    private var turn: UInt64?
    /// An aim that came before there was a window to scroll in.
    private var waiting: Aim?

    private var items: [Item] = []
    private var row: ((Item) -> Row)?
    private var heights: [Item.ID: CGFloat] = [:]
    private var measured = CGSize.zero
    /// Rows measured at another width: their old height is still the best guess.
    private var stale: Set<Item.ID> = []
    private var shown: [Item.ID: HostingController<Row>] = [:]
    private var spare: [HostingController<Row>] = []
    /// The distance of every row's lower edge from the bottom, newest first.
    private var edges: [CGFloat] = [0]
    private var placing = false

    /// Whether the newest row is in view, and so stays there.
    private var isAtEnd: Bool { staysAtEnd && visible.minY <= 1 }

    func show(_ items: [Item], look: Paint, row: @escaping (Item) -> Row) {
        self.row = row
        guard items != self.items || look != self.look else { return }
        let anchor = anchor
        let before = look == self.look ? Dictionary(self.items.map { ($0.id, $0) }) { $1 } : [:]
        self.items = items
        self.look = look
        for item in items where item != before[item.id] {
            shown[item.id]?.rootView = row(item)
            stale.insert(item.id)
        }
        let known = Set(items.map(\.id))
        heights = heights.filter { known.contains($0.key) }
        place(keeping: anchor)
    }

    /// Scrolls to the newest end, or puts a row a little above the middle.
    func follow(_ aim: Aim) {
        defer { turn = aim.turn }
        // What it was aimed at before this was shown is over, but for a row that is waited for.
        guard let turn else { return waiting = aim.row == nil ? nil : aim }
        if aim.turn != turn { waiting = aim }
        reach()
    }

    private func reach() {
        guard measured.width > 0, let aim = waiting else { return }
        waiting = nil
        guard let row = aim.row else {
            stopScrolling()
            move(to: 0)
            return place(keeping: nil)
        }
        guard items.contains(where: { $0.id == row }) else { return }
        stopScrolling()
        // Its height is only known once it was placed.
        for _ in 0 ..< 2 { place(keeping: (row, visible.height * 0.6 - (heights[row] ?? 40) / 2)) }
    }

    override func windowChanged() {
        guard !placing else { return }
        let anchor = anchor
        let isResized = visible.size != measured
        if visible.width != measured.width { stale = Set(heights.keys) }
        measured = visible.size
        // A list that is pulled past its end bounces back by itself.
        place(keeping: anchor, mayBePulled: !isResized)
        reach()
    }

    /// A row to hold still, and where its lower edge is in the window; none at the newest end.
    private var anchor: (id: Item.ID, y: CGFloat)? {
        guard !isAtEnd else { return nil }
        let window = visible
        // The topmost row that is wholly in view, or the one that fills the window.
        let candidates = visiblePlaces(in: window).filter { shown[item($0).id] != nil && !stale.contains(item($0).id) }
        let whole = candidates.last { edges[$0] >= window.minY && edges[$0 + 1] <= window.maxY }
        return (whole ?? candidates.last).map { (item($0).id, edges[$0] - window.minY) }
    }

    /// The row `place` rows from the newest.
    private func item(_ place: Int) -> Item {
        items[items.count - 1 - place]
    }

    /// Rows that touch `area`, counted from the newest.
    private func visiblePlaces(in area: CGRect) -> Range<Int> {
        guard edges.count > 1 else { return 0..<0 }
        let first = max(0, edges.partition(below: area.minY) - 1)
        return first..<min(edges.count - 1, max(first + 1, edges.partition(below: area.maxY)))
    }

    private func findEdges() {
        let known = items.lazy.compactMap { self.heights[$0.id] }
        let guess = heights.isEmpty ? 40 : known.reduce(0, +) / CGFloat(heights.count)
        edges = [0]
        edges.reserveCapacity(items.count + 1)
        for item in items.reversed() {
            edges.append(edges[edges.count - 1] + (heights[item.id] ?? guess))
        }
    }

    private func place(keeping anchor: (id: Item.ID, y: CGFloat)?, mayBePulled: Bool = false) {
        guard measured.width > 0, let row else { return }
        placing = true
        defer { placing = false }

        var window = visible
        var wanted = 0..<0
        // A measured row may be shorter than guessed and let others into view, so this settles in a few rounds.
        for _ in 0..<8 {
            findEdges()
            let length = max(window.height, edges[edges.count - 1])
            self.length = length
            if let anchor, let index = items.lastIndex(where: { $0.id == anchor.id }) {
                window.origin.y = edges[items.count - 1 - index] - anchor.y
            }
            if !mayBePulled { window.origin.y = min(max(0, window.origin.y), length - window.height) }
            wanted = visiblePlaces(in: window.insetBy(dx: 0, dy: -window.height / 2))
            var changed = false
            for place in wanted {
                let item = item(place)
                let controller = controller(for: item, row: row)
                guard heights[item.id] == nil || stale.contains(item.id) else { continue }
                let size = controller.sizeThatFits(in: CGSize(width: measured.width, height: .greatestFiniteMagnitude))
                stale.remove(item.id)
                if heights[item.id] != size.height {
                    heights[item.id] = size.height
                    changed = true
                }
            }
            if !changed { break }
        }
        // The system rounds to its pixels, which is no reason to move again.
        if abs(window.minY - visible.minY) >= 1 { move(to: window.minY) }

        let keep = Set(wanted.map { item($0).id })
        for (id, controller) in shown where !keep.contains(id) {
            controller.view.removeFromSuperview()
            shown[id] = nil
            if spare.count < 20 { spare.append(controller) }
        }
        for place in wanted {
            let frame = CGRect(x: 0, y: edges[place], width: measured.width, height: edges[place + 1] - edges[place])
            if let view = shown[item(place).id]?.view { put(view, in: frame) }
        }
        if !items.isEmpty { onScroll(window.minY < 120) }
    }

    private func controller(for item: Item, row: (Item) -> Row) -> HostingController<Row> {
        if let controller = shown[item.id] { return controller }
        let controller: HostingController<Row>
        if let reused = spare.popLast() {
            controller = reused
            controller.rootView = row(item)
        } else {
            controller = HostingController(rootView: row(item))
            controller.sizingOptions = []
            controller.safeAreaRegions = []
        }
        shown[item.id] = controller
        add(controller.view)
        return controller
    }

    // MARK: For tests

    /// The rows on screen and the distance of each one's upper edge from the top of the window.
    var places: [Item.ID: CGFloat] {
        let window = visible
        return Dictionary(uniqueKeysWithValues: visiblePlaces(in: window).map {
            (item($0).id, window.maxY - edges[$0 + 1])
        })
    }

    /// Whether every row on screen is really drawn where `places` says.
    var isDrawn: Bool {
        visiblePlaces(in: visible).allSatisfy { place in
            shown[item(place).id].map { $0.view.superview != nil && abs($0.view.frame.minY - edges[place]) < 0.5 } ?? false
        }
    }
}

private extension [CGFloat] {
    /// How many of these, sorted, are at most `value`.
    func partition(below value: CGFloat) -> Int {
        var (low, high) = (0, count)
        while low < high {
            let middle = (low + high) / 2
            if self[middle] <= value { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
