import AppKit

/// The field where the user types a text annotation right on the screenshot.
@MainActor
final class TextEntry: NSObject, NSTextFieldDelegate {
    let field: NSTextField
    private let origin: CGPoint
    private let onEnd: () -> Void

    init(at point: CGPoint, in bounds: CGRect, onEnd: @escaping () -> Void) {
        let width = min(260, bounds.width - 16)
        let corner = CGPoint(
            x: max(8, min(point.x, bounds.maxX - width - 8)),
            y: max(8, min(point.y, bounds.maxY - 36)))
        let field = NSTextField(
            frame: CGRect(origin: corner, size: CGSize(width: width, height: 28)))
        field.placeholderString = String(localized: "Enter text")
        field.setAccessibilityLabel(String(localized: "Text on the screenshot"))
        field.isBezeled = true
        field.drawsBackground = true
        field.font = .systemFont(ofSize: 15)
        self.field = field
        origin = point
        self.onEnd = onEnd
        super.init()
        field.delegate = self
    }

    /// Nil when the user has typed nothing.
    func annotation(ink: InkColor) -> Annotation? {
        let text = (field.currentEditor()?.string ?? field.stringValue)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return Annotation(shape: .text(text, origin), ink: ink)
    }

    func controlTextDidEndEditing(_ notification: Notification) { onEnd() }

    func control(_: NSControl, textView _: NSTextView, doCommandBy action: Selector) -> Bool {
        guard action == #selector(NSResponder.insertNewline(_:)) else { return false }
        onEnd()
        return true
    }
}
