import AVFoundation
import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit
import ServiceManagement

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
