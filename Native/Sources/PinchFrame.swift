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
    var update = UpdateSystem()
}

@MainActor
final class ScreenshotApplication: NSObject, NSApplicationDelegate {
    private let logger = Logger(subsystem: "io.github.dihard.pinchframe", category: "Capture")
    private let statusButton: NSButton?
    private let system: CaptureSystem
    private let menu = NSMenu()
    let updater: AppUpdater
    private var activationMonitor: ActivationMonitor?
    private var clickMonitor: Any?
    private(set) var shortcut: GlobalShortcut?
    private(set) var captureTask: Task<Void, Never>?
    private(set) var session: CaptureSession?

    init(statusButton: NSButton?, system: CaptureSystem = CaptureSystem()) {
        self.statusButton = statusButton
        self.system = system
        updater = AppUpdater(system: system.update, dialogs: system.dialogs)
        super.init()
        updater.onChange = { [weak self] in self?.updateStatus() }
        // The new copy starts before this one quits and could not take a busy shortcut.
        updater.beforeRestart = { [weak self] in self?.shortcut?.stop() }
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
        updater.start()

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

    private var symbol: String {
        if session?.recording != nil { return "stop.circle.fill" }
        if updater.isInstalling { return "arrow.down.circle" }
        // Few people open the menu, so the icon also tells about a new version.
        return updater.available == nil ? "viewfinder" : "dot.viewfinder"
    }

    private func updateStatus() {
        guard let button = statusButton else { return }
        var hint = "PinchFrame · \(captureTitle)"
        if let version = updater.available?.version {
            hint += "\n" + String(localized: "Version \(version) is available")
        }
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: captureTitle)
        button.image?.isTemplate = true
        button.contentTintColor = session?.recording == nil ? nil : CapturePalette.recording
        button.setAccessibilityLabel(hint)
        button.toolTip = hint
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard session?.hasVideo == true else { return .terminateNow }
        startCapture()
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        activationMonitor?.stop()
        updater.stop()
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
        // Without an action the items are dimmed: an update restarts the app and ends a capture.
        let canUpdate = session == nil && updater.task == nil
        let update: Selector? = canUpdate ? #selector(checkForUpdates) : nil
        if let version = updater.available?.version {
            addMenuItem(String(localized: "Update to \(version)…"), action: update)
            menu.addItem(.separator())
        }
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
        let automatic = addMenuItem(
            String(localized: "Check for Updates Automatically"),
            action: #selector(toggleAutomaticUpdates))
        automatic.state = updater.isAutomatic ? .on : .off
        menu.addItem(.separator())
        addMenuItem(String(localized: "Check for Updates…"), action: update)
        addMenuItem(String(localized: "Quit PinchFrame"), action: #selector(quit))

        button.highlight(true)
        system.dialogs.popUp(menu, button)
        button.highlight(false)
    }

    @discardableResult
    private func addMenuItem(_ title: String, action: Selector?) -> NSMenuItem {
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
        // An open alert blocks every other window, so the capture could not be finished.
        guard NSApplication.shared.modalWindow == nil else { return system.dialogs.activate() }
        updater.cancel()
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
                    self.system.dialogs.showAlert(
                        String(localized: "Could not take the screenshot"),
                        detail: error.localizedDescription)
                }
            }
        }
    }

    private func showScreenAccessHelp() {
        let settings =
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        system.dialogs.showAlert(
            String(localized: "Allow screen recording"),
            detail: String(localized: "Turn on PinchFrame in System Settings, then try again."),
            help: (String(localized: "Open Settings"), settings),
            dismiss: String(localized: "Close"))
    }

    @objc func switchToStandardShortcut() {
        if shortcut?.register(.standard) != true {
            system.dialogs.showAlert(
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
            system.dialogs.showAlert(
                String(localized: "Could not change Launch at Login"),
                detail: error.localizedDescription)
        }
    }

    @objc private func checkForUpdates() { updater.checkForUpdates() }

    @objc private func toggleAutomaticUpdates() { updater.toggleAutomatic() }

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
