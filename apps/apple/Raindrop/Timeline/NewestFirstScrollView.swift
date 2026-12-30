import SwiftUI

// A scroll view whose zero is at the bottom, where the newest message is. On the Mac views can simply count upwards;
// on iOS the whole view is upside down, and everything in it is turned back.

#if os(macOS)
class NewestFirstScrollView: NSScrollView {
    private let document = NSView()

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        documentView = document
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(boundsChanged), name: NSView.boundsDidChangeNotification, object: contentView
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("made in code only")
    }

    /// The part of the list on screen, measured from the newest end.
    var visible: CGRect { contentView.bounds }

    /// The length of everything there is.
    var length: CGFloat {
        get { document.frame.height }
        set {
            let size = CGSize(width: contentView.bounds.width, height: newValue)
            if document.frame.size != size { document.setFrameSize(size) }
        }
    }

    /// Scrolls, or changes size.
    func windowChanged() {}

    func stopScrolling() {}

    func move(to distance: CGFloat) {
        contentView.setBoundsOrigin(CGPoint(x: 0, y: distance))
        reflectScrolledClipView(contentView)
    }

    func add(_ view: NSView) {
        document.addSubview(view)
    }

    func put(_ view: NSView, in frame: CGRect) {
        if view.frame != frame { view.frame = frame }
    }

    override func layout() {
        super.layout()
        windowChanged()
    }

    @objc private func boundsChanged() {
        windowChanged()
    }
}
#else
class NewestFirstScrollView: UIScrollView {
    private static let upsideDown = CGAffineTransform(scaleX: 1, y: -1)

    init() {
        super.init(frame: .zero)
        transform = Self.upsideDown
        alwaysBounceVertical = true
        contentInsetAdjustmentBehavior = .never
        // The status bar is at the wrong end of an upside-down view.
        scrollsToTop = false
        keyboardDismissMode = .interactive
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("made in code only")
    }

    /// The part of the list on screen, measured from the newest end.
    var visible: CGRect { bounds }

    /// The length of everything there is.
    var length: CGFloat {
        get { contentSize.height }
        set {
            let size = CGSize(width: bounds.width, height: newValue)
            if contentSize != size { contentSize = size }
        }
    }

    /// Scrolls, or changes size.
    func windowChanged() {}

    func stopScrolling() { setContentOffset(contentOffset, animated: false) }

    func move(to distance: CGFloat) {
        // Not `contentOffset`, which would stop a scroll that is still running out.
        bounds.origin.y = distance
    }

    func add(_ view: UIView) {
        view.backgroundColor = .clear
        view.transform = Self.upsideDown
        addSubview(view)
    }

    func put(_ view: UIView, in frame: CGRect) {
        if view.frame == frame { return }
        view.bounds.size = frame.size
        view.center = CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Runs after every scroll and every change of size.
    override func layoutSubviews() {
        super.layoutSubviews()
        windowChanged()
    }
}
#endif
