import AVFoundation
import AppKit
import Carbon.HIToolbox
import Testing

// No global key is reserved and the running application keeps its own menu item.
@MainActor
final class TestDesktop {
    var busy: Set<CaptureShortcut> = []
    var requested: [CaptureShortcut] = []
    var released: [CaptureShortcut] = []
    var registered: [CaptureShortcut: EventHotKeyID] = [:]
    var shown: [NSAlert] = []
    var alerts: [String] { shown.map(\.messageText) }
    var alertResponse = NSApplication.ModalResponse.alertSecondButtonReturn
    var opened: [URL] = []
    var allowed = false
    var grantOnRequest = false
    var requests = 0
    var recordMicrophone = true
    var microphoneStatus: AVAuthorizationStatus = .authorized
    var grantMicrophoneOnRequest = false
    var microphoneRequests = 0
    var pointerLocation = CGPoint(x: -200000, y: -200000)
    var pressedMouseButtons = 0
    let updates = TestUpdates()

    func application(
        status: TestStatus? = nil,
        capture: @escaping @MainActor () async throws -> [CapturedDisplay] = {
            Issue.record("Unexpected screen capture")
            throw CaptureError.displayUnavailable
        }
    ) -> ScreenshotApplication {
        ScreenshotApplication(
            statusButton: status?.button, system: makeSystem(status: status, capture: capture))
    }

    func makeSystem(
        status: TestStatus?, capture: @escaping @MainActor () async throws -> [CapturedDisplay]
    ) -> CaptureSystem {
        _ = NSApplication.shared
        var system = CaptureSystem()
        status?.connect(to: &system)
        system.activationCenter = NotificationCenter()
        system.frontmostApplication = { nil }
        system.hasAccess = { self.allowed }
        system.requestAccess = {
            self.requests += 1
            self.allowed = self.grantOnRequest
            return self.allowed
        }
        system.microphoneStatus = { self.microphoneStatus }
        system.requestMicrophoneAccess = {
            self.microphoneRequests += 1
            let granted = self.grantMicrophoneOnRequest
            self.microphoneStatus = granted ? .authorized : .denied
            return granted
        }
        system.recordMicrophone = { self.recordMicrophone }
        system.setRecordMicrophone = { self.recordMicrophone = $0 }
        system.pointerLocation = { self.pointerLocation }
        system.pressedMouseButtons = { self.pressedMouseButtons }
        system.capture = capture
        system.registerKey = register
        system.dialogs.activate = {}
        system.dialogs.open = { self.opened.append($0) }
        system.dialogs.runModal = { alert in
            self.shown.append(alert)
            return self.alertResponse
        }
        system.update = updates.system
        return system
    }

    private func register(
        code: UInt32, modifiers: UInt32, identifier: EventHotKeyID
    ) -> (() -> Void)? {
        #expect(code == UInt32(kVK_ANSI_9))
        guard let key = CaptureShortcut(rawValue: identifier.id) else {
            Issue.record("Unknown shortcut")
            return nil
        }
        let expected = cmdKey | shiftKey | (key == .temporary ? optionKey : 0)
        #expect(modifiers == UInt32(expected))
        requested.append(key)
        guard !busy.contains(key) else { return nil }
        registered[key] = identifier
        return {
            self.registered[key] = nil
            self.released.append(key)
        }
    }
}

@MainActor @Test func busyShortcutKeepsFallbackUntilSwitchSucceeds() throws {
    let desktop = TestDesktop()
    desktop.busy = [.standard]
    let app = desktop.application()
    app.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification))
    let termination = Notification(name: NSApplication.willTerminateNotification)
    defer { app.applicationWillTerminate(termination) }
    let shortcut = try #require(app.shortcut)
    #expect(desktop.requested == [.standard, .temporary])
    #expect(shortcut.active?.modifiers == [.command, .shift, .option])
    let fallback = try #require(desktop.registered[.temporary])
    let stranger = EventHotKeyID(signature: fallback.signature ^ 1, id: fallback.id)
    #expect(shortcut.handle(stranger) == OSStatus(eventNotHandledErr))
    #expect(desktop.requests == 0)

    app.switchToStandardShortcut()
    #expect(desktop.alerts == ["The shortcut ⌘⇧9 is already in use"])
    #expect(desktop.released.isEmpty)
    #expect(shortcut.handle(fallback) == noErr)
    #expect(desktop.requests == 1)
    #expect(desktop.alerts.last == "Allow screen recording")
    #expect(app.captureTask == nil)

    desktop.busy.remove(.standard)
    app.switchToStandardShortcut()
    app.switchToStandardShortcut()
    #expect(desktop.requested == [.standard, .temporary, .standard, .standard])
    #expect(shortcut.active?.modifiers == [.command, .shift])
    #expect(desktop.released == [.temporary])
    #expect(shortcut.handle(fallback) == OSStatus(eventNotHandledErr))
    let preferred = try #require(desktop.registered[.standard])
    app.applicationWillTerminate(termination)
    #expect(desktop.released == [.temporary, .standard])
    #expect(shortcut.active == nil)
    #expect(shortcut.handle(preferred) == OSStatus(eventNotHandledErr))
    #expect(!shortcut.register(.standard))
}

@MainActor @Test func bothShortcutsCanBeBusyAtLaunch() {
    let desktop = TestDesktop()
    desktop.busy = [.standard, .temporary]
    let app = desktop.application()
    app.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification))
    defer {
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    }
    #expect(desktop.requested == [.standard, .temporary])
    #expect(app.shortcut?.active == nil)
    desktop.busy.remove(.standard)
    app.switchToStandardShortcut()
    #expect(app.shortcut?.active == .standard)
}

@MainActor @Test func shortcutDoesNotStartConcurrentCaptures() async throws {
    let desktop = TestDesktop()
    desktop.allowed = true
    let image = try sampleDisplay().image
    let frame = CGRect(x: -200000, y: -200000, width: 40, height: 30)
    var captures = 0
    let app = desktop.application {
        captures += 1
        return [CapturedDisplay(displayID: 1, frame: frame, image: image)]
    }
    app.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification))
    defer {
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    }
    #expect(desktop.requested == [.standard])
    let key = try #require(desktop.registered[.standard])
    let shortcut = try #require(app.shortcut)
    #expect(shortcut.handle(key) == noErr)
    let task = try #require(app.captureTask)
    app.startCapture()
    #expect(app.captureTask == task)
    await task.value
    #expect(captures == 1)
    #expect(desktop.requests == 0)
    #expect(app.captureTask == nil)
    let session = try #require(app.session)
    app.startCapture()
    #expect(app.captureTask == nil)
    session.close(restoreFocus: false)
    #expect(app.session == nil)
    app.startCapture()
    let retry = try #require(app.captureTask)
    await retry.value
    #expect(captures == 2)
    #expect(app.session != nil)
}

@MainActor @Test func captureReportsDeniedAccessAndDisplayFailureSeparately() async throws {
    let desktop = TestDesktop()
    var attempts = 0
    let app = desktop.application {
        attempts += 1
        desktop.allowed = attempts != 1
        throw CaptureError.displayUnavailable
    }
    app.startCapture()
    #expect(desktop.requests == 1)
    #expect(app.captureTask == nil)
    #expect(desktop.alerts == ["Allow screen recording"])

    desktop.grantOnRequest = true
    for _ in 0..<2 {
        app.startCapture()
        let task = try #require(app.captureTask)
        await task.value
        #expect(app.captureTask == nil)
        #expect(app.session == nil)
    }
    #expect(attempts == 2)
    #expect(desktop.requests == 3)
    #expect(
        desktop.alerts == [
            "Allow screen recording", "Allow screen recording", "Could not take the screenshot"
        ])
}

@MainActor @Test func displayChangeCancelsPendingCaptureWithoutAlert() async throws {
    let desktop = TestDesktop()
    desktop.allowed = true
    let app = desktop.application {
        try Task.checkCancellation()
        throw CaptureError.displayUnavailable
    }
    app.startCapture()
    let task = try #require(app.captureTask)
    app.applicationDidChangeScreenParameters(
        Notification(name: NSApplication.didChangeScreenParametersNotification))
    await task.value
    #expect(task.isCancelled)
    #expect(app.captureTask == nil)
    #expect(app.session == nil)
    #expect(desktop.alerts.isEmpty)
}

@MainActor @Test func saveFailurePreservesSelectionForRetry() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer {
        do {
            try FileManager.default.removeItem(at: directory)
        } catch { Issue.record(error) }
    }
    let dialogs = TestDialogs()
    var closes = 0
    let screens = try TwoDisplays(dialogs: dialogs.dialogs) { closes += 1 }
    defer { screens.session.close(restoreFocus: false) }
    let view = try #require(screens.right.contentView as? CaptureView)
    try select(in: view)
    let expected = try view.png()
    let event = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: screens.right.windowNumber, context: nil, characters: "s",
            charactersIgnoringModifiers: "s", isARepeat: false, keyCode: UInt16(kVK_ANSI_S)))
    #expect(screens.right.performKeyEquivalent(with: event))
    #expect(!screens.right.isVisible)
    screens.session.cancelIfInactive()
    screens.session.captureViewRequestedSave(view)
    #expect(dialogs.panels.count == 1)
    let cancelled = try #require(dialogs.panels.first?.completion)
    cancelled(nil)
    #expect(screens.right.isVisible)
    #expect(closes == 0)
    #expect(dialogs.errors.isEmpty)

    let destination = directory.appendingPathComponent("selection.png")
    screens.session.captureViewRequestedSave(view)
    cancelled(destination)
    #expect(!FileManager.default.fileExists(atPath: destination.path))
    // A directory cannot be replaced with a PNG, even under a privileged test runner.
    dialogs.panels.last?.completion?(directory)
    #expect(dialogs.errors.count == 1)
    #expect(screens.right.isVisible)
    #expect(closes == 0)
    try expectPNG(in: view, width: 40, height: 26)
    screens.session.captureViewRequestedSave(view)
    dialogs.panels.last?.completion?(destination)
    #expect(try Data(contentsOf: destination) == expected)
    #expect(!screens.right.isVisible)
    #expect(closes == 1)
}

@MainActor @Test func closeCancelsSaveAndIgnoresLateResponse() throws {
    let dialogs = TestDialogs()
    var closes = 0
    let screens = try TwoDisplays(dialogs: dialogs.dialogs) { closes += 1 }
    let view = try #require(screens.left.contentView as? CaptureView)
    try select(in: view)
    screens.session.captureViewRequestedSave(view)
    let panel = try #require(dialogs.panels.last)
    screens.session.close(restoreFocus: false)
    #expect(panel.cancelled)
    panel.completion?(nil)
    #expect(!screens.left.isVisible)
    #expect(closes == 1)
}
