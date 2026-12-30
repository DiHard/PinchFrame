import AppKit
import Carbon.HIToolbox

enum ToolbarAction: Equatable {
    case tool(CaptureTool)
    case color(InkColor)
    case microphone(Bool)
    case undo, record, copy, save, cancel

    static func shortcut(_ event: NSEvent) -> Self? {
        if event.keyCode == kVK_Escape { return .cancel }
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
        else { return nil }
        switch Int(event.keyCode) {
        case kVK_ANSI_C: return .copy
        case kVK_ANSI_S: return .save
        case kVK_ANSI_R: return .record
        case kVK_ANSI_Z: return .undo
        default: return nil
        }
    }
}
