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
    #expect(status.button.toolTip == "PinchFrame · Select Area")
    #expect(status.button.contentTintColor == nil)
    #expect(!app.handleMenuClick(try status.event(.leftMouseDown)))
    #expect(!app.handleMenuClick(try TestStatus().event(.rightMouseDown)))
    #expect(status.menu == nil)
    #expect(app.handleMenuClick(try status.event(.leftMouseDown, flags: .control)))
    let menu = try #require(status.menu)
    #expect(
        menu.items.map(\.title) == [
            "Select Area", "", "Launch at Login", "Check for Updates Automatically", "",
            "Check for Updates…", "Quit PinchFrame"
        ])
    #expect(menu.items.filter(\.isSeparatorItem).count == 2)
    #expect(menu.items.filter { !$0.isSeparatorItem }.allSatisfy { $0.target === app })
    let capture = try #require(menu.items.first)
    #expect(capture.keyEquivalent == "9")
    #expect(capture.keyEquivalentModifierMask == [.command, .shift])
    #expect(desktop.requests == 0)
    menu.performActionForItem(at: 0)
    #expect(desktop.alerts == ["Allow screen recording"])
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
    let change = try #require(menu.item(withTitle: "Use ⌘⇧9"))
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
        let login = try #require(menu.item(withTitle: "Launch at Login"))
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
    #expect(desktop.alerts == ["Could not change Launch at Login"])
    #expect(try status.openMenu().item(withTitle: "Launch at Login")?.state == .off)
}

@MainActor @Test func newVersionShowsInTheMenuAndOnTheIcon() async throws {
    let status = TestStatus()
    let desktop = TestDesktop()
    desktop.updates.answers = ["0.5.0"]
    let app = desktop.application(status: status)
    app.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification))
    defer {
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    }
    let icon = try #require(status.button.image?.tiffRepresentation)
    let menu = try status.openMenu()
    let automatic = try #require(menu.item(withTitle: "Check for Updates Automatically"))
    #expect(automatic.state == .off)
    menu.performActionForItem(at: menu.index(of: automatic))
    _ = await app.updater.schedule?.result

    let refreshed = try status.openMenu()
    #expect(refreshed.items.prefix(3).map(\.title) == ["Update to 0.5.0…", "", "Select Area"])
    #expect(refreshed.item(withTitle: automatic.title)?.state == .on)
    #expect(status.button.toolTip == "PinchFrame · Select Area\nVersion 0.5.0 is available")
    #expect(try #require(status.button.image?.tiffRepresentation) != icon)
    #expect(desktop.alerts.isEmpty)
    refreshed.performActionForItem(at: 0)
    await app.updater.task?.value
    #expect(desktop.alerts == ["Could not check for updates"])
}

@MainActor @Test func captureDimsTheUpdateItems() async throws {
    let status = TestStatus()
    let desktop = TestDesktop()
    desktop.allowed = true
    let image = try sampleDisplay().image
    let frame = CGRect(x: -200000, y: -200000, width: 40, height: 30)
    let app = desktop.application(status: status) {
        [CapturedDisplay(displayID: 1, frame: frame, image: image)]
    }
    app.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification))
    defer {
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    }
    app.startCapture()
    await app.captureTask?.value
    #expect(app.session != nil)
    let menu = try status.openMenu()
    menu.update()
    #expect(menu.item(withTitle: "Check for Updates…")?.isEnabled == false)
    #expect(menu.item(withTitle: "Quit PinchFrame")?.isEnabled == true)
}
