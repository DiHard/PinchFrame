import AVFoundation
import AppKit
import Carbon.HIToolbox
import OSLog
import ScreenCaptureKit
import ServiceManagement

@main
enum PinchFrame {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let delegate = ScreenshotApplication(statusButton: item.button)
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime((delegate, item)) { application.run() }
    }
}

@MainActor
protocol LoginItem {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItem {}

@MainActor
struct CaptureSystem {
    var registerKey: GlobalShortcut.RegisterKey = GlobalShortcut.registerSystemKey
    var activationCenter = NSWorkspace.shared.notificationCenter
    var frontmostApplication: () -> NSRunningApplication? = {
        NSWorkspace.shared.frontmostApplication
    }
    var currentEvent: () -> NSEvent? = { NSApp.currentEvent }
    var loginItem: () -> any LoginItem = { SMAppService.mainApp }
    var hasAccess: () -> Bool = CGPreflightScreenCaptureAccess
    var requestAccess: () -> Bool = CGRequestScreenCaptureAccess
    var microphoneStatus: () -> AVAuthorizationStatus = {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }
    var requestMicrophoneAccess: @MainActor () async -> Bool = {
        await AVCaptureDevice.requestAccess(for: .audio)
    }
    var recordMicrophone: () -> Bool = {
        UserDefaults.standard.object(forKey: "recordMicrophone") as? Bool ?? true
    }
    var setRecordMicrophone: (Bool) -> Void = {
        UserDefaults.standard.set($0, forKey: "recordMicrophone")
    }
    var pointerLocation: () -> CGPoint = { NSEvent.mouseLocation }
    var pressedMouseButtons: () -> Int = { NSEvent.pressedMouseButtons }
    var capture: @MainActor () async throws -> [CapturedDisplay] = {
        try await CapturedDisplay.capture()
    }
    var makeStream: VideoRecording.MakeStream = VideoRecording.makeStream
    var clipboard = CaptureClipboard(.general)
    var dialogs = CaptureDialogs()
}

@MainActor
final class ScreenshotApplication: NSObject, NSApplicationDelegate {
    private let logger = Logger(subsystem: "io.github.dihard.pinchframe", category: "Capture")
    private let statusButton: NSButton?
    private let system: CaptureSystem
    private let menu = NSMenu()
    private var activationMonitor: ActivationMonitor?
    private var clickMonitor: Any?
    private(set) var shortcut: GlobalShortcut?
    private(set) var captureTask: Task<Void, Never>?
    private(set) var session: CaptureSession?

    init(statusButton: NSButton?, system: CaptureSystem = CaptureSystem()) {
        self.statusButton = statusButton
        self.system = system
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let shortcut = GlobalShortcut(registerKey: system.registerKey) { [weak self] in
            self?.startCapture()
        }
        self.shortcut = shortcut
        if !shortcut.register(.standard) { shortcut.register(.temporary) }
        logger.info(
            "Started with keyboard shortcut \(shortcut.active?.rawValue ?? 0, privacy: .public)")

        activationMonitor = ActivationMonitor(
            center: system.activationCenter,
            ownProcess: ProcessInfo.processInfo.processIdentifier
        ) { [weak self] in self?.session?.cancelIfInactive() }

        guard let button = statusButton else { return }
        updateStatus()
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseDown])

        let clicks: NSEvent.EventTypeMask = [.rightMouseDown, .leftMouseDown]
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            self?.handleMenuClick(event) == true ? nil : event
        }
    }

    func handleMenuClick(_ event: NSEvent) -> Bool {
        guard let window = statusButton?.window, isMenuClick(event), session == nil,
            event.window === window
                || (event.window == nil && window.frame.contains(NSEvent.mouseLocation))
        else { return false }
        showMenu()
        return true
    }

    private func isMenuClick(_ event: NSEvent?) -> Bool {
        event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true
    }

    private var captureTitle: String {
        if session?.recording != nil { return String(localized: "Stop Recording") }
        if session?.preview != nil { return String(localized: "Show Video") }
        return String(localized: "Select Area")
    }

    private func updateStatus() {
        guard let button = statusButton else { return }
        let recording = session?.recording != nil
        let symbol = recording ? "stop.circle.fill" : "viewfinder"
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: captureTitle)
        button.image?.isTemplate = true
        button.contentTintColor = recording ? CapturePalette.recording : nil
        button.setAccessibilityLabel("PinchFrame · \(captureTitle)")
        button.toolTip = "PinchFrame · \(captureTitle)"
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard session?.hasVideo == true else { return .terminateNow }
        startCapture()
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        activationMonitor?.stop()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        shortcut?.stop()
        captureTask?.cancel()
        session?.close(restoreFocus: false)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        captureTask?.cancel()
        session?.displayChanged()
    }

    @objc private func statusItemClicked(_: NSButton) {
        if isMenuClick(system.currentEvent()) {
            showMenu()
        } else {
            startCapture()
        }
    }

    private func showMenu() {
        guard let button = statusButton else { return }
        menu.removeAllItems()
        let capture = addMenuItem(captureTitle, action: #selector(startCapture))
        if let active = shortcut?.active {
            capture.keyEquivalent = "9"
            capture.keyEquivalentModifierMask = active.modifiers
        }
        if shortcut?.active != .standard {
            addMenuItem(String(localized: "Use ⌘⇧9"), action: #selector(switchToStandardShortcut))
        }
        menu.addItem(.separator())
        let login = addMenuItem(
            String(localized: "Launch at Login"), action: #selector(toggleLoginItem))
        login.state = system.loginItem().status == .enabled ? .on : .off
        menu.addItem(.separator())
        addMenuItem(String(localized: "Quit PinchFrame"), action: #selector(quit))

        button.highlight(true)
        system.dialogs.popUp(menu, button)
        button.highlight(false)
    }

    @discardableResult
    private func addMenuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc func startCapture() {
        if let session, session.hasVideo {
            if let recording = session.recording { recording.stop() } else { session.present() }
            return
        }
        guard captureTask == nil, session == nil else { return }
        guard system.hasAccess() || system.requestAccess() else {
            logger.notice("Screen capture permission is pending")
            showScreenAccessHelp()
            return
        }
        let formerApp = system.frontmostApplication()
        let pointer = NSEvent.mouseLocation
        captureTask = Task { [weak self] in
            guard let self else { return }
            defer { self.captureTask = nil }
            do {
                let displays = try await system.capture()
                self.logger.info("Captured \(displays.count, privacy: .public) displays")
                let overlay = CaptureSession(
                    snapshots: displays, pointerLocation: pointer, previousApplication: formerApp,
                    system: system, videoChanged: { [weak self] in self?.updateStatus() },
                    onClose: { [weak self] in
                        self?.session = nil
                        self?.updateStatus()
                    })
                self.session = overlay
                overlay.present()
            } catch is CancellationError {
                return
            } catch {
                if !self.system.hasAccess() {
                    self.showScreenAccessHelp()
                } else {
                    self.showAlert(
                        String(localized: "Could not take the screenshot"),
                        detail: error.localizedDescription)
                }
            }
        }
    }

    private func showScreenAccessHelp() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Allow screen recording")
        alert.informativeText =
            String(localized: "Turn on PinchFrame in System Settings, then try again.")
        alert.addButton(withTitle: String(localized: "Open Settings"))
        alert.addButton(withTitle: String(localized: "Close"))
        system.dialogs.activate()
        let settings =
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        let response = system.dialogs.runModal(alert)
        if response == .alertFirstButtonReturn, let url = URL(string: settings) {
            system.dialogs.open(url)
        }
    }

    @objc func switchToStandardShortcut() {
        if shortcut?.register(.standard) != true {
            showAlert(
                String(localized: "The shortcut ⌘⇧9 is already in use"),
                detail: String(localized: "Free up the shortcut and try again."))
        }
    }

    @objc private func toggleLoginItem() {
        let service = system.loginItem()
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            showAlert(
                String(localized: "Could not change Launch at Login"),
                detail: error.localizedDescription)
        }
    }

    private func showAlert(_ title: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        system.dialogs.activate()
        _ = system.dialogs.runModal(alert)
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

// A nonactivating capture panel takes keyboard focus without making this app active.
// Observe workspace switches for the lifetime of the app, including repeated captures.
@MainActor
final class ActivationMonitor: NSObject {
    private let center: NotificationCenter
    private let ownProcess: pid_t
    private let onSwitch: () -> Void

    init(center: NotificationCenter, ownProcess: pid_t, onSwitch: @escaping () -> Void) {
        self.center = center
        self.ownProcess = ownProcess
        self.onSwitch = onSwitch
        super.init()
        center.addObserver(
            self, selector: #selector(frontmostApplicationDidChange(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
    }

    func stop() {
        center.removeObserver(self)
    }

    @objc private func frontmostApplicationDidChange(_ notification: Notification) {
        guard
            let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication,
            application.processIdentifier != ownProcess
        else { return }
        onSwitch()
    }
}
