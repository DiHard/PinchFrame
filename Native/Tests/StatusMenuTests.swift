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

@MainActor @Test func statusButtonDistinguishesCaptureFromMenuAndSettings() throws {
    let status = TestStatus()
    let desktop = TestDesktop()
    let app = desktop.application(status: status)
    app.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification))
    defer {
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    }
    #expect(status.button.target === app)
    #expect(status.button.image?.isTemplate == true)
    #expect(status.button.toolTip == "PinchFrame · Выделить область")
    #expect(status.button.contentTintColor == nil)
    #expect(!app.handleMenuClick(try status.event(.leftMouseDown)))
    #expect(!app.handleMenuClick(try TestStatus().event(.rightMouseDown)))
    #expect(status.menu == nil)
    #expect(app.handleMenuClick(try status.event(.leftMouseDown, flags: .control)))
    let menu = try #require(status.menu)
    #expect(
        menu.items.map(\.title) == [
            "Выделить область", "", "Запускать при входе", "", "Завершить PinchFrame"
        ])
    #expect(menu.items.filter(\.isSeparatorItem).count == 2)
    #expect(menu.items.filter { !$0.isSeparatorItem }.allSatisfy { $0.target === app })
    let capture = try #require(menu.items.first)
    #expect(capture.keyEquivalent == "9")
    #expect(capture.keyEquivalentModifierMask == [.command, .shift])
    #expect(desktop.requests == 0)
    menu.performActionForItem(at: 0)
    #expect(desktop.alerts == ["Разрешите захват экрана"])
    #expect(desktop.opened.isEmpty)
    desktop.alertResponse = .alertFirstButtonReturn
    try status.click(.leftMouseUp)
    #expect(status.menu == nil)
    #expect(desktop.requests == 2)
    #expect(
        desktop.opened.map(\.absoluteString) == [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        ])
}

@MainActor @Test(arguments: [true, false])
func menuReflectsTheShortcutThatActuallyRegistered(fallbackAvailable: Bool) throws {
    let status = TestStatus()
    let desktop = TestDesktop()
    desktop.busy = fallbackAvailable ? [.standard] : [.standard, .temporary]
    let app = desktop.application(status: status)
    app.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification))
    defer {
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    }
    #expect(app.handleMenuClick(try status.event(.rightMouseDown)))
    let menu = try #require(status.menu)
    let capture = try #require(menu.items.first)
    #expect(capture.keyEquivalent == (fallbackAvailable ? "9" : ""))
    if fallbackAvailable {
        #expect(capture.keyEquivalentModifierMask == [.command, .shift, .option])
    }
    let change = try #require(menu.item(withTitle: "Использовать ⌘⇧9"))
    desktop.busy.remove(.standard)
    menu.performActionForItem(at: menu.index(of: change))
    let refreshed = try status.openMenu()
    #expect(refreshed.item(withTitle: change.title) == nil)
    #expect(refreshed.items.first?.keyEquivalent == "9")
    #expect(refreshed.items.first?.keyEquivalentModifierMask == [.command, .shift])
    #expect(desktop.requests == 0)
}

@MainActor @Test func loginMenuTracksTheServiceAndReportsFailure() throws {
    let status = TestStatus()
    let desktop = TestDesktop()
    let app = desktop.application(status: status)
    app.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification))
    defer {
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    }
    func toggle(expected: NSControl.StateValue) throws {
        let menu = try status.openMenu()
        let login = try #require(menu.item(withTitle: "Запускать при входе"))
        #expect(login.state == expected)
        menu.performActionForItem(at: menu.index(of: login))
    }
    try toggle(expected: .off)
    #expect(status.status == .enabled)
    try toggle(expected: .on)
    #expect(status.status == .notRegistered)
    status.registrationFails = true
    try toggle(expected: .off)
    #expect(status.status == .notRegistered)
    #expect(desktop.alerts == ["Автозапуск не изменился"])
    #expect(try status.openMenu().item(withTitle: "Запускать при входе")?.state == .off)
}
