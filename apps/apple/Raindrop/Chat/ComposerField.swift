import SwiftUI

/// The system's own text view, for what SwiftUI's cannot say: where the cursor is, and which keys mean something else.
/// It is as high as what is written, up to five lines.
@MainActor
struct ComposerField {
    let composer: Composer
    let focus: UInt64
    @Binding var isFocused: Bool
    @Binding var isEmpty: Bool
    let write: (_ version: UInt64, _ before: String, _ after: String) -> Void
    /// Whether the key was for something else than to write.
    let press: (ComposerKey) -> Bool
    let send: () -> Void
    @Environment(\.colors) private var colors
    @ScaledMetric private var scale: CGFloat = 1

    @MainActor
    final class Coordinator: NSObject {
        var field: ComposerField
        /// What was last taken over from the core.
        private var version: UInt64?
        private var focused: UInt64
        private var isTakingOver = false

        init(_ field: ComposerField) {
            self.field = field
            focused = field.focus
        }

        /// The text to show and where its cursor goes, if the core has another than what is here.
        func news() -> (text: String, cursor: Int)? {
            let composer = field.composer
            guard version != composer.version else { return nil }
            version = composer.version
            return (composer.before + composer.after, composer.before.utf16.count)
        }

        func wantsFocus() -> Bool {
            defer { focused = field.focus }
            return focused != field.focus
        }

        /// While the core's own text is put in, nothing is told back.
        func takingOver(_ change: () -> Void) {
            isTakingOver = true
            change()
            isTakingOver = false
        }

        func tell(_ text: String, cursor: Int) {
            let isEmpty = text.isEmpty
            if field.isEmpty != isEmpty { Task { self.field.isEmpty = isEmpty } }
            guard !isTakingOver else { return }
            let place = String.Index(utf16Offset: min(cursor, text.utf16.count), in: text)
            field.write(version ?? field.composer.version, String(text[..<place]), String(text[place...]))
        }

        func tellFocus(_ isFocused: Bool) { Task { self.field.isFocused = isFocused } }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
}

#if os(macOS)
extension ComposerField: NSViewRepresentable {
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let text = ComposerTextView(frame: .zero)
        text.isRichText = false
        text.importsGraphics = false
        text.allowsUndo = true
        text.drawsBackground = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.lineFragmentPadding = 0
        text.textContainerInset = .zero
        text.delegate = context.coordinator
        // Files that are dropped go with the message, not into its words.
        text.unregisterDraggedTypes()
        text.focusChanged = { [coordinator = context.coordinator] in coordinator.tellFocus($0) }
        scroll.documentView = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? ComposerTextView else { return }
        let coordinator = context.coordinator
        coordinator.field = self
        text.isEditable = composer.canWrite
        text.setAccessibilityLabel(composer.example)
        let (font, ink) = (CTFont.body(scale: scale) as NSFont, NSColor(colors.ink))
        if text.font != font { text.font = font }
        if text.textColor != ink { text.textColor = ink }
        text.insertionPointColor = NSColor(colors.accent)
        if let news = coordinator.news() {
            coordinator.takingOver {
                text.string = news.text
                text.setSelectedRange(NSRange(location: news.cursor, length: 0))
                text.undoManager?.removeAllActions(withTarget: text)
                coordinator.tell(news.text, cursor: news.cursor)
            }
            text.scrollRangeToVisible(text.selectedRange())
        }
        if coordinator.wantsFocus() { text.window?.makeFirstResponder(text) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context _: Context) -> CGSize? {
        guard let text = scroll.documentView as? ComposerTextView, let width = proposal.width, width.isFinite, width > 0
        else { return nil }
        let line = ceil(text.font.map { $0.ascender - $0.descender + $0.leading } ?? 17)
        let measured = NSAttributedString(string: text.string + (text.string.hasSuffix("\n") ? " " : ""), attributes: [
            .font: text.font ?? .systemFont(ofSize: 14),
        ]).boundingRect(with: CGSize(width: width, height: .infinity), options: [.usesLineFragmentOrigin])
        return CGSize(width: width, height: min(max(line, ceil(measured.height)), line * 5))
    }
}

extension ComposerField.Coordinator: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) { tell(from: notification) }
    func textViewDidChangeSelection(_ notification: Notification) { tell(from: notification) }

    private func tell(from notification: Notification) {
        guard let text = notification.object as? NSTextView else { return }
        tell(text.string, cursor: text.selectedRange().upperBound)
        text.enclosingScrollView?.invalidateIntrinsicContentSize()
    }

    func textView(_ text: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { return false }
            if !field.press(.enter) { field.send() }
            return true
        case #selector(NSResponder.moveUp): return field.press(.up)
        case #selector(NSResponder.moveDown): return field.press(.down)
        case #selector(NSResponder.insertTab): return field.press(.tab)
        case #selector(NSResponder.cancelOperation): return field.press(.escape)
        default: return false
        }
    }
}

final class ComposerTextView: NSTextView {
    var focusChanged: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { focusChanged?(true) }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { focusChanged?(false) }
        return resigned
    }
}
#else
extension ComposerField: UIViewRepresentable {
    func makeUIView(context: Context) -> ComposerTextView {
        let text = ComposerTextView()
        text.backgroundColor = .clear
        text.textContainerInset = .zero
        text.textContainer.lineFragmentPadding = 0
        text.returnKeyType = .send
        text.delegate = context.coordinator
        text.press = { [coordinator = context.coordinator] in coordinator.field.press($0) }
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return text
    }

    func updateUIView(_ text: ComposerTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.field = self
        text.isEditable = composer.canWrite
        text.accessibilityLabel = composer.example
        let (font, ink) = (CTFont.body(scale: scale) as UIFont, UIColor(colors.ink))
        if text.font != font { text.font = font }
        if text.textColor != ink { text.textColor = ink }
        if let news = coordinator.news() {
            coordinator.takingOver {
                text.text = news.text
                text.selectedRange = NSRange(location: news.cursor, length: 0)
                coordinator.tell(news.text, cursor: news.cursor)
            }
        }
        if coordinator.wantsFocus() { text.becomeFirstResponder() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView text: ComposerTextView, context _: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let line = ceil(text.font?.lineHeight ?? 17)
        let whole = ceil(text.sizeThatFits(CGSize(width: width, height: .infinity)).height)
        return CGSize(width: width, height: min(max(line, whole), line * 5))
    }
}

extension ComposerField.Coordinator: UITextViewDelegate {
    func textViewDidChange(_ text: UITextView) {
        tell(from: text)
        text.invalidateIntrinsicContentSize()
    }

    func textViewDidChangeSelection(_ text: UITextView) { tell(from: text) }
    func textViewDidBeginEditing(_: UITextView) { tellFocus(true) }
    func textViewDidEndEditing(_: UITextView) { tellFocus(false) }

    private func tell(from text: UITextView) { tell(text.text, cursor: text.selectedRange.upperBound) }

    func textView(_ text: UITextView, shouldChangeTextIn _: NSRange, replacementText new: String) -> Bool {
        guard new == "\n", (text as? ComposerTextView)?.isShiftDown != true else { return true }
        if !field.press(.enter) { field.send() }
        return false
    }
}

/// Hears the keys of a keyboard that is connected.
final class ComposerTextView: UITextView {
    var press: ((ComposerKey) -> Bool)?
    private(set) var isShiftDown = false

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard let key = presses.first?.key else { return super.pressesBegan(presses, with: event) }
        isShiftDown = key.modifierFlags.contains(.shift)
        let meaning: ComposerKey? = switch key.keyCode {
        case .keyboardUpArrow: .up
        case .keyboardDownArrow: .down
        case .keyboardTab: .tab
        case .keyboardEscape: .escape
        default: nil
        }
        if let meaning, press?(meaning) == true { return }
        super.pressesBegan(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        isShiftDown = false
        super.pressesEnded(presses, with: event)
    }
}
#endif
