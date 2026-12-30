import AppKit
import UniformTypeIdentifiers

@MainActor
protocol CaptureSavePanel: AnyObject {
    func chooseDestination(_ completion: @escaping @MainActor (URL?) -> Void)
    func cancelSave()
}

extension NSSavePanel: CaptureSavePanel {
    func chooseDestination(_ completion: @escaping @MainActor (URL?) -> Void) {
        begin { [weak self] choice in
            completion(choice == .OK ? self?.url : nil)
        }
    }

    func cancelSave() { cancel(nil) }
}

@MainActor
struct CaptureDialogs {
    var activate: () -> Void = { NSApp.activate() }
    var runModal: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var popUp: (NSMenu, NSButton) -> Void = { menu, button in
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.minY), in: button)
    }
    var makeSavePanel: (String, UTType) -> any CaptureSavePanel = { name, type in
        let panel = NSSavePanel()
        panel.title =
            type == .png ? String(localized: "Save Screenshot") : String(localized: "Save Video")
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = name
        return panel
    }

    /// Help adds a first button that opens the page where the user can solve the problem.
    func showAlert(
        _ title: String, detail: String, help: (button: String, page: String)? = nil,
        dismiss: String = "OK"
    ) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        if let help { alert.addButton(withTitle: help.button) }
        alert.addButton(withTitle: dismiss)
        activate()
        let response = runModal(alert)
        if response == .alertFirstButtonReturn, let help, let page = URL(string: help.page) {
            open(page)
        }
    }
}
