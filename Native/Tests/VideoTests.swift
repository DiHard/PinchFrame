import AVKit
import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit
import Testing
import UniformTypeIdentifiers

@Test func recordingUsesTheSelectedDisplayAndLocalCoordinates() throws {
    let display = try sampleDisplay()
    let selection = CGRect(x: 8.5, y: 1.5, width: 25.5, height: 24.5)
    let region = try VideoRegion(snapshot: display, selection: selection, frame: .zero)
    let config = region.configuration
    #expect(config.sourceRect == selection)
    #expect(config.width == 50)
    #expect(config.height == 48)
    #expect(config.showsCursor)
    #expect(!config.capturesAudio)
    #expect(!config.captureMicrophone)
    #expect(config.minimumFrameInterval == CMTime(value: 1, timescale: 30))
    let voiced = try VideoRegion(
        snapshot: display, selection: selection, frame: .zero, recordMicrophone: true)
    #expect(voiced.configuration.captureMicrophone)
    #expect(throws: CaptureError.invalidSelection) {
        try VideoRegion(snapshot: display, selection: .zero, frame: .zero)
    }
    #expect(throws: CaptureError.videoTooSmall) {
        try VideoRegion(
            snapshot: display, selection: CGRect(x: 1, y: 2, width: 2, height: 12), frame: .zero)
    }
}

@Test func videoFitsAnEvenFrameWithoutUpscaling() {
    for (size, expected) in [
        (CGSize(width: 3840, height: 2160), CGSize(width: 3840, height: 2160)),
        (CGSize(width: 2160, height: 3840), CGSize(width: 2160, height: 3840)),
        (CGSize(width: 799, height: 601), CGSize(width: 798, height: 600)),
        (CGSize(width: 6016, height: 3384), CGSize(width: 3840, height: 2160)),
        (CGSize(width: 2880, height: 5120), CGSize(width: 2160, height: 3840)),
        (CGSize(width: 5120, height: 5120), CGSize(width: 2160, height: 2160)),
        (CGSize(width: 7680, height: 1080), CGSize(width: 3840, height: 540)),
        (CGSize(width: 1080, height: 7680), CGSize(width: 540, height: 3840))
    ] {
        let output = DisplayGeometry.videoSize(for: size)
        #expect(output.width <= size.width)
        #expect(output.height <= size.height)
        #expect(max(output.width, output.height) <= 3840)
        #expect(min(output.width, output.height) <= 2160)
        #expect(Int(output.width).isMultiple(of: 2))
        #expect(Int(output.height).isMultiple(of: 2))
        #expect(abs(output.width / size.width - output.height / size.height) < 0.003)
        #expect(max(output.width, output.height) >= 798)
        #expect(output == expected)
    }
}

@MainActor
private func until(_ condition: () -> Bool) async throws {
    // ScreenCaptureKit delegates hop to the main actor from arbitrary queues.
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while !condition() && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(condition())
}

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
            #expect(name.hasPrefix("Запись экрана "))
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

@MainActor @Test func cameraHidesOverlayThenCopiesAFileThatSurvivesClosing() async throws {
    let desktop = VideoDesktop()
    defer { desktop.board.releaseGlobally() }
    let app = try desktop.application()
    let view = try await desktop.selectRegion(app)
    let session = try #require(app.session)
    let toolbar = try #require(view.subviews.compactMap { $0 as? CaptureToolbar }.first)
    let camera = try #require(
        toolbar.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.first {
            $0.toolTip?.contains("Записать видео") == true
        })
    #expect(camera.image != nil)
    #expect(!toolbar.isHidden)
    camera.performClick(nil)
    let recording = try #require(session.recording)
    session.captureViewRequestedRecording(view)
    session.cancelIfInactive()
    await recording.setup?.value
    #expect(view.window?.isVisible == false)
    #expect(desktop.starts == 1)
    let region = try #require(desktop.region)
    #expect(region.displayID == 73)
    #expect(region.configuration.sourceRect == CGRect(x: 5, y: 4, width: 20, height: 13))
    #expect(region.frame == CGRect(x: -199995, y: -199987, width: 20, height: 13))
    let output = try #require(desktop.output)
    recording.recordingOutputDidStartRecording(output)
    try await until { recording.indicator.time.stringValue.contains(":") }
    app.startCapture()
    app.startCapture()
    #expect(desktop.stops == 1)
    let preview = try await desktop.finish(recording, app: app)
    let source = preview.file.url
    defer { recording.file.discard() }
    #expect(preview.isVisible)
    #expect(session.recording == nil)
    session.cancelIfInactive()
    app.startCapture()
    #expect(app.session?.preview === preview)
    let copy = try key(kVK_ANSI_C, "c", in: preview)
    #expect(preview.performKeyEquivalent(with: copy))
    #expect(app.session == nil)
    #expect(!preview.isVisible)
    let item = try #require(desktop.board.string(forType: .fileURL))
    #expect(URL(string: item) == source)
    #expect(try Data(contentsOf: source) == desktop.bytes)
}

@MainActor @Test func stoppingBeforeFirstFrameStillFinishesExactlyOnce() async throws {
    let desktop = VideoDesktop()
    defer { desktop.board.releaseGlobally() }
    let app = try desktop.application()
    let view = try await desktop.selectRegion(app)
    let session = try #require(app.session)
    session.captureViewRequestedRecording(view)
    let recording = try #require(session.recording)
    await recording.setup?.value
    recording.indicator.button.performClick(nil)
    #expect(!recording.indicator.button.isEnabled)
    app.startCapture()
    #expect(desktop.stops == 0)
    let output = try #require(desktop.output)
    recording.recordingOutputDidStartRecording(output)
    let preview = try await desktop.finish(recording, app: app)
    recording.recordingOutput(output, didFailWithError: CaptureError.displayUnavailable)
    #expect(app.applicationShouldTerminate(NSApp) == .terminateCancel)
    let escape = try key(kVK_Escape, "\u{1B}", in: preview)
    #expect(preview.performKeyEquivalent(with: escape))
    #expect(preview.isVisible)
    #expect(FileManager.default.fileExists(atPath: preview.file.url.path))
    desktop.discard = true
    #expect(preview.performKeyEquivalent(with: escape))
    #expect(!FileManager.default.fileExists(atPath: preview.file.url.path))
    #expect(app.session == nil)
    #expect(app.applicationShouldTerminate(NSApp) == .terminateNow)
    #expect(desktop.dialogs == Array(repeating: "Удалить запись без сохранения?", count: 2))
    #expect(desktop.stops == 1)
}

@MainActor @Test func cancelledOrFailedVideoSaveKeepsTheOriginalUntilRetry() async throws {
    let desktop = VideoDesktop()
    defer { desktop.board.releaseGlobally() }
    let app = try desktop.application()
    let recording = try await desktop.start(app)
    app.applicationDidChangeScreenParameters(
        Notification(name: NSApplication.didChangeScreenParametersNotification))
    let preview = try await desktop.finish(recording, app: app)
    let folder = try VideoFile()
    defer { folder.discard() }
    let destination = folder.url
    let session = try #require(app.session)
    let save = try key(kVK_ANSI_S, "s", in: preview)
    #expect(preview.performKeyEquivalent(with: save))
    #expect(!preview.isVisible)
    let cancel = try #require(desktop.panels.last?.completion)
    cancel(nil)
    #expect(preview.isVisible)
    #expect(preview.performKeyEquivalent(with: save))
    cancel(destination)
    #expect(!FileManager.default.fileExists(atPath: destination.path))
    desktop.panels.last?.completion?(destination.deletingLastPathComponent())
    await session.saveTask?.value
    #expect(desktop.dialogs.count == 1)
    #expect(preview.isVisible)
    #expect(try Data(contentsOf: preview.file.url) == desktop.bytes)
    try Data("old".utf8).write(to: destination)
    #expect(preview.performKeyEquivalent(with: save))
    desktop.panels.last?.completion?(destination)
    await session.saveTask?.value
    #expect(try Data(contentsOf: destination) == desktop.bytes)
    #expect(!FileManager.default.fileExists(atPath: recording.file.url.path))
    #expect(app.session == nil)
    #expect(desktop.panels.count == 3)
}

@MainActor @Test func copyUsesAnIsolatedPasteboardAndReleasesSupersededVideo() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let clipboard = CaptureClipboard(board)
    let source = try VideoFile()
    let saved = try VideoFile()
    defer { saved.discard() }
    #expect(throws: CocoaError.self) { try clipboard.copy(video: source) }
    let bytes = Data("recording".utf8)
    try bytes.write(to: source.url)
    try await source.save(to: saved.url)
    #expect(try Data(contentsOf: saved.url) == bytes)
    try clipboard.copy(video: source)
    #expect(FileManager.default.fileExists(atPath: source.url.path))
    let png = try sampleDisplay().png(for: CGRect(x: 1, y: 2, width: 8, height: 8), annotations: [])
    try clipboard.copy(png: png)
    #expect(board.data(forType: .png) == png)
    #expect(!FileManager.default.fileExists(atPath: source.url.path))
    #expect(try Data(contentsOf: saved.url) == bytes)
}

@MainActor @Test func cancelledVideoPreparationDoesNotStartStreaming() async throws {
    let desktop = VideoDesktop()
    defer { desktop.board.releaseGlobally() }
    let app = try desktop.application()
    let view = try await desktop.selectRegion(app)
    let session = try #require(app.session)
    session.captureViewRequestedRecording(view)
    let recording = try #require(session.recording)
    session.close(restoreFocus: false)
    await recording.setup?.value
    #expect(desktop.starts == 0)
    #expect(app.session == nil)
    #expect(desktop.dialogs.isEmpty)
    #expect(
        !FileManager.default.fileExists(atPath: recording.file.url.deletingLastPathComponent().path)
    )
}

@MainActor @Test(arguments: ["start", "stop", "output"])
func recordingErrorsRestoreTheSelectionAndRemovePartialFiles(at failure: String) async throws {
    let desktop = VideoDesktop()
    defer { desktop.board.releaseGlobally() }
    let app = try desktop.application()
    let view = try await desktop.selectRegion(app)
    let session = try #require(app.session)
    defer { session.close(restoreFocus: false) }
    if failure == "start" { desktop.startError = .displayUnavailable }
    session.captureViewRequestedRecording(view)
    let recording = try #require(session.recording)
    await recording.setup?.value
    let output = try #require(desktop.output)
    if failure == "output" {
        try desktop.bytes.write(to: recording.file.url)
        recording.recordingOutput(output, didFailWithError: CaptureError.displayUnavailable)
    } else if failure == "stop" {
        desktop.stopError = .displayUnavailable
        recording.recordingOutputDidStartRecording(output)
        app.startCapture()
    }
    try await until { !session.hasVideo }
    #expect(view.window?.isVisible == true)
    #expect(desktop.dialogs == ["Не удалось записать видео"])
    #expect(
        !FileManager.default.fileExists(atPath: recording.file.url.deletingLastPathComponent().path)
    )
    try expectPNG(in: view, width: 40, height: 26)
}

@MainActor @Test func statusButtonStopsRecordingAndReopensThePreview() async throws {
    let status = TestStatus()
    let desktop = VideoDesktop()
    defer { desktop.board.releaseGlobally() }
    let app = try desktop.application(status: status)
    app.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification))
    defer {
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    }
    let recording = try await desktop.start(app)
    try await until { recording.indicator.time.stringValue.contains(":") }
    #expect(status.button.toolTip == "PinchFrame · Остановить запись")
    #expect(status.button.contentTintColor == CapturePalette.recording)
    #expect(!app.handleMenuClick(try status.event(.rightMouseDown)))
    #expect(try status.openMenu().items.first?.title == "Остановить запись")
    try status.click(.leftMouseUp)
    let preview = try await desktop.finish(recording, app: app)
    #expect(desktop.stops == 1)
    #expect(status.button.toolTip == "PinchFrame · Показать видео")
    #expect(status.button.contentTintColor == nil)
    preview.hide()
    let menu = try status.openMenu()
    #expect(menu.items.first?.title == "Показать видео")
    menu.performActionForItem(at: 0)
    #expect(preview.isVisible)
    #expect(app.session?.preview === preview)
    desktop.discard = true
    #expect(preview.performKeyEquivalent(with: try key(kVK_Escape, "\u{1B}", in: preview)))
    #expect(app.session == nil)
    #expect(status.button.toolTip == "PinchFrame · Выделить область")
    #expect(try status.openMenu().items.first?.title == "Выделить область")
    #expect(desktop.starts == 1)
}
