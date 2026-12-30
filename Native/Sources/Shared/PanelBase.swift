import AppKit

enum CapturePalette {
    static let surface = NSColor(srgbRed: 0.133, green: 0.145, blue: 0.165, alpha: 1)
    static let frame = NSColor(srgbRed: 0.655, green: 0.78, blue: 1, alpha: 1)
    static let activeFrame = NSColor(srgbRed: 1, green: 0.81, blue: 0.38, alpha: 1)
    static let selectedButton = NSColor(srgbRed: 0.56, green: 0.65, blue: 0.96, alpha: 1)
    static let copyButton = NSColor(srgbRed: 0.65, green: 0.72, blue: 1, alpha: 1)
    static let accentForeground = NSColor(srgbRed: 0.06, green: 0.08, blue: 0.12, alpha: 1)
    static let recording = NSColor(srgbRed: 1, green: 0.5, blue: 0.46, alpha: 1)
}

// Nonactivating panels can receive the same shortcut through either AppKit path.
class ShortcutPanel: NSPanel {
    var handleKey: ((NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handleKey?(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleKey?(event) == true || super.performKeyEquivalent(with: event)
    }
}
