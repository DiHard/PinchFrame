import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit
import Testing
import UniformTypeIdentifiers

@MainActor
final class VideoDesktop: RecordingStream {
    let board = NSPasteboard.withUniqueName()
    let bytes = Data("Synthetic MP4 payload".utf8)
    let desktop = TestDesktop()
    var starts = 0
    var stops = 0
    var output: SCRecordingOutput?
    var region: VideoRegion?
    var includedWindows: Set<CGWindowID>?
    var dialogs: [String] = []
    var panels: [TestSavePanel] = []
    var discard = false
    var startError: CaptureError?
    var stopError: CaptureError?

    func application(status: TestStatus? = nil) throws -> ScreenshotApplication {
        let image = try sampleDisplay().image
        let screen = CGRect(x: -200000, y: -200000, width: 40, height: 30)
        desktop.allowed = true
        var system = desktop.makeSystem(status: status) {
            [CapturedDisplay(displayID: 73, frame: screen, image: image)]
        }
        system.makeStream = { region, includedWindows, _ in
            self.region = region
            self.includedWindows = includedWindows
            return self
        }
        system.clipboard = CaptureClipboard(board)
        system.dialogs.makeSavePanel = { name, type in
            #expect(name.hasPrefix("Screen Recording "))
            #expect(name.hasSuffix(".mp4"))
            #expect(type == .mpeg4Movie)
            let panel = TestSavePanel()
            self.panels.append(panel)
            return panel
        }
        system.dialogs.runModal = { alert in
            self.dialogs.append(alert.messageText)
            return self.discard ? .alertSecondButtonReturn : .alertFirstButtonReturn
        }
        return ScreenshotApplication(statusButton: status?.button, system: system)
    }

    func addRecordingOutput(_ output: SCRecordingOutput) {
        self.output = output
    }

    func startCapture(completionHandler: (@Sendable ((any Error)?) -> Void)?) {
        #expect(output != nil)
        starts += 1
        completionHandler?(startError)
    }

    func stopCapture(completionHandler: (@Sendable ((any Error)?) -> Void)?) {
        stops += 1
        completionHandler?(stopError)
    }

    func selectRegion(_ app: ScreenshotApplication) async throws -> CaptureView {
        app.startCapture()
        await app.captureTask?.value
        let session = try #require(app.session)
        let view = try #require(
            NSApp.windows.compactMap { $0.contentView as? CaptureView }
                .first { $0.delegate === session })
        try select(in: view)
        view.layoutSubtreeIfNeeded()
        return view
    }

    func start(_ app: ScreenshotApplication) async throws -> VideoRecording {
        let view = try await selectRegion(app)
        let window = try #require(view.window)
        let event = try key(kVK_ANSI_R, "r", in: window)
        #expect(window.performKeyEquivalent(with: event))
        let recording = try #require(app.session?.recording)
        await recording.setup?.value
        let output = try #require(output)
        recording.recordingOutputDidStartRecording(output)
        return recording
    }

    func finish(
        _ recording: VideoRecording, app: ScreenshotApplication
    ) async throws -> VideoPreview {
        try await until { self.stops == 1 }
        #expect(app.session?.preview == nil)
        let output = try #require(output)
        try bytes.write(to: recording.file.url)
        recording.recordingOutputDidFinishRecording(output)
        try await until { app.session?.preview != nil }
        return try #require(app.session?.preview)
    }
}

@MainActor
func until(_ condition: () -> Bool) async throws {
    // ScreenCaptureKit delegates hop to the main actor from arbitrary queues.
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while !condition() && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(condition())
}
