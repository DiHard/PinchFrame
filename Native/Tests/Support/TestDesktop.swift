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
