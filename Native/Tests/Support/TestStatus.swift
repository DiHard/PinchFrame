import AppKit
import ServiceManagement
import Testing

// A private window hosts the button without installing another item in the macOS menu bar.
@MainActor
final class TestStatus: LoginItem {
    let button: NSButton
    let window: NSPanel
    var status = SMAppService.Status.notRegistered
    var registrationFails = false
    private var currentEvent: NSEvent?
    private(set) var menu: NSMenu?

    init() {
        _ = NSApplication.shared
        let frame = CGRect(x: -400000, y: -400000, width: 24, height: 24)
        window = NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        button = NSButton(frame: CGRect(origin: .zero, size: frame.size))
        window.contentView = button
    }

    func connect(to environment: inout CaptureSystem) {
        environment.loginItem = { self }
        environment.currentEvent = { self.currentEvent }
        environment.dialogs.popUp = { menu, button in
            #expect(button === self.button)
            self.menu = menu
        }
    }

    func register() throws {
        if registrationFails { throw CocoaError(.fileWriteNoPermission) }
        status = .enabled
    }

    func unregister() { status = .notRegistered }

    func event(_ type: NSEvent.EventType, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: CGPoint(x: 10, y: 10), modifierFlags: flags, timestamp: 0,
                windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0))
    }

    func click(_ type: NSEvent.EventType) throws {
        menu = nil
        currentEvent = try event(type)
        defer { currentEvent = nil }
        #expect(button.sendAction(button.action, to: button.target))
    }

    func openMenu() throws -> NSMenu {
        try click(.rightMouseDown)
        return try #require(menu)
    }
}
