import AppKit
import Carbon.HIToolbox

enum ToolbarAction: Equatable {
    case tool(CaptureTool)
    case color(InkColor)
    case microphone(Bool)
    case undo, record, copy, save, cancel

    static func shortcut(_ event: NSEvent) -> Self? {
        if event.keyCode == kVK_Escape { return .cancel }
        guard event.shortcutModifiers == .command else { return nil }
        switch Int(event.keyCode) {
        case kVK_ANSI_C: return .copy
        case kVK_ANSI_S: return .save
        case kVK_ANSI_R: return .record
        case kVK_ANSI_Z: return .undo
        default: return nil
        }
    }
}

extension NSEvent {
    // Arrow keys always come with the Fn and number pad flags, so only these four count.
    fileprivate var shortcutModifiers: ModifierFlags {
        modifierFlags.intersection([.command, .option, .control, .shift])
    }

    /// How far an arrow key moves the selected area in a flipped view, in points.
    /// Nil for any other key.
    func arrowOffset(pixel: CGSize) -> CGVector? {
        guard shortcutModifiers.isSubset(of: .shift) else { return nil }
        // Ten points are the same distance on every display, however small its pixels are.
        let step = shortcutModifiers.isEmpty ? pixel : CGSize(width: 10, height: 10)
        switch Int(keyCode) {
        case kVK_LeftArrow: return CGVector(dx: -step.width, dy: 0)
        case kVK_RightArrow: return CGVector(dx: step.width, dy: 0)
        case kVK_UpArrow: return CGVector(dx: 0, dy: -step.height)
        case kVK_DownArrow: return CGVector(dx: 0, dy: step.height)
        default: return nil
        }
    }
}
