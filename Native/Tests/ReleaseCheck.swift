import AVFoundation
import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit
import ServiceManagement

/// Checks a version of PinchFrame before it is published. `scripts/release-check.sh` adds this file to
/// a copy of the app, so the code under test is real, and only the clicks come from here.
///
/// The screenshot and the video never leave the Mac and are deleted at once. The only pictures in
/// the results are those of the app's own menu and windows.
@MainActor
final class ReleaseCheck {
    private struct Failure: Error, CustomStringConvertible {
        let description: String

        init(_ description: String) { self.description = description }
    }

    static let shared = ReleaseCheck()

    // "capture" takes a screenshot and a video, "update" installs the version from the draft.
    private let part = UserDefaults.standard.string(forKey: "check") ?? ""
    private let results = ReleaseCheck.folder("results")
    private let files = ReleaseCheck.folder("files")
    private let board = NSPasteboard.withUniqueName()
    private let real = UpdateSystem()
    private var pointer = CGPoint.zero
    private var click: NSEvent?
    private var automatic = false
    private var usesDraft = false
    private var alerts = 0
    private var title = ""

    private static func folder(_ key: String) -> URL {
        URL(fileURLWithPath: UserDefaults.standard.string(forKey: key) ?? "/")
    }

    private var hasMicrophone: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    func application(_ button: NSStatusBarButton?) -> ScreenshotApplication {
        var system = CaptureSystem()
        // Someone may switch windows during the check, and that must not interrupt the capture.
        system.activationCenter = NotificationCenter()
        // The clipboard and the settings of the person at the Mac stay as they are.
        system.clipboard = CaptureClipboard(board)
        system.recordMicrophone = { self.hasMicrophone }
        system.setRecordMicrophone = { _ in }
        system.pointerLocation = { self.movingPointer() }
        system.currentEvent = { self.click ?? NSApp.currentEvent }
        system.dialogs.runModal = { self.answer($0) }
        system.dialogs.popUp = { self.show($0, over: $1) }
        system.dialogs.open = { self.note("would open \($0.absoluteString)") }
        system.update.isAutomatic = { self.automatic }
        system.update.setAutomatic = { self.automatic = $0 }
        system.update.fetch = { try await self.fetch($0) }
        system.update.open = { app in
            self.note("replaced, opening \(app.path)")
            try await self.real.open(app)
        }
        system.update.quit = {
            self.note("DONE")
            self.real.quit()
        }
        let app = ScreenshotApplication(statusButton: button, system: system)
        Task { await self.run(app, button) }
        return app
    }

    private func run(_ app: ScreenshotApplication, _ button: NSStatusBarButton?) async {
        do {
            try await until("launch") { app.shortcut != nil }
            describe(app)
            if part == "capture" {
                try await takeScreenshot(app)
                try await recordVideo(app)
                note("DONE")
                exit(0)
            }
            try await update(app, button)
        } catch {
            note("FAILED: \(error)")
            exit(1)
        }
    }

    private func describe(_ app: ScreenshotApplication) {
        let macOS = ProcessInfo.processInfo.operatingSystemVersionString
        note("version \(real.version), pid \(getpid()), from \(real.app.path), macOS \(macOS)")
        note("shortcut ⌘⇧9: \(app.shortcut?.active == .standard)")
        note("screen access: \(CGPreflightScreenCaptureAccess())")
        note("microphone access: \(hasMicrophone)")
        note("launch at login: \(SMAppService.mainApp.status == .enabled)")
    }

    private func note(_ text: String) {
        let time = Date.now.formatted(date: .omitted, time: .standard)
        let line = "\(time) \(text.replacingOccurrences(of: "\n", with: " / "))\n"
        do {
            let file = try FileHandle(
                forWritingTo: results.appendingPathComponent("\(part).txt"))
            try file.seekToEnd()
            try file.write(contentsOf: Data(line.utf8))
            try file.close()
        } catch {
            NSLog("%@", "\(line) \(error)")
        }
    }

    private func until(_ event: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while !condition() {
            guard ContinuousClock.now < deadline else { throw Failure("no \(event)") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}

// The screenshot and the video. Events go straight to the windows of the app, as in its tests.
extension ReleaseCheck {
    private func takeScreenshot(_ app: ScreenshotApplication) async throws {
        // Without access macOS would ask for it, and there is nobody to answer.
        guard CGPreflightScreenCaptureAccess() else { throw Failure("no screen access") }
        defer { board.releaseGlobally() }
        try press(kVK_ANSI_C, "c", in: try await selectArea(app))
        try await until("end of the capture") { app.session == nil }
        guard let data = board.data(forType: .png), let image = NSBitmapImageRep(data: data) else {
            throw Failure("no picture in the clipboard")
        }
        let colors = Self.colors(of: image)
        note("screenshot: \(image.pixelsWide) × \(image.pixelsHigh), colors: \(colors)")
        guard image.pixelsWide >= 640, colors > 1 else {
            throw Failure("the picture is blank or too small")
        }
    }

    private func recordVideo(_ app: ScreenshotApplication) async throws {
        try press(kVK_ANSI_R, "r", in: try await selectArea(app))
        try await until("start of the recording") {
            app.session?.recording?.indicator.time.stringValue.contains(":") == true
        }
        try await Task.sleep(for: .seconds(4))
        app.startCapture()
        try await until("end of the recording") { app.session?.preview != nil }
        guard let file = app.session?.preview?.file else { throw Failure("no video") }
        let isComplete = try await Self.describe(file.url, sound: hasMicrophone) {
            await self.note($0)
        }
        app.session?.close()
        try await until("end of the preview") { app.session == nil }
        note("video deleted: \(!FileManager.default.fileExists(atPath: file.url.path))")
        guard isComplete else { throw Failure("the video is not complete") }
    }

    private nonisolated static func describe(
        _ file: URL, sound: Bool, _ note: @Sendable (String) async -> Void
    ) async throws -> Bool {
        let movie = AVURLAsset(url: file)
        let pictures = try await movie.loadTracks(withMediaType: .video)
        let sounds = try await movie.loadTracks(withMediaType: .audio)
        let seconds = try await movie.load(.duration).seconds
        let frame = try await AVAssetImageGenerator(asset: movie)
            .image(at: CMTime(value: 2, timescale: 1)).image
        let colors = colors(of: NSBitmapImageRep(cgImage: frame))
        await note(
            "video: \(frame.width) × \(frame.height), \(seconds) s, colors: \(colors)"
                + ", picture tracks: \(pictures.count), sound tracks: \(sounds.count)")
        return seconds > 3 && colors > 1 && sounds.isEmpty != sound
    }

    // A black rectangle in place of the screen would have a single color.
    private nonisolated static func colors(of image: NSBitmapImageRep) -> Int {
        var colors: Set<String> = []
        for column in stride(from: 0, to: image.pixelsWide, by: 16) {
            for row in stride(from: 0, to: image.pixelsHigh, by: 16) {
                colors.insert(image.colorAt(x: column, y: row)?.description ?? "none")
            }
        }
        return colors.count
    }

    private func selectArea(_ app: ScreenshotApplication) async throws -> CaptureView {
        app.startCapture()
        await app.captureTask?.value
        guard let session = app.session,
            let view = NSApp.windows.compactMap({ $0.contentView as? CaptureView })
                .first(where: { $0.delegate === session }),
            let window = view.window
        else { throw Failure("no frame over the screen") }
        pointer = CGPoint(x: window.frame.midX, y: window.frame.midY)
        let start = CGPoint(x: view.bounds.midX - 320, y: view.bounds.midY - 200)
        let end = CGPoint(x: view.bounds.midX + 320, y: view.bounds.midY + 200)
        view.mouseDown(with: try mouse(.leftMouseDown, at: start, in: view))
        view.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: view))
        view.mouseUp(with: try mouse(.leftMouseUp, at: end, in: view))
        try await Task.sleep(for: .seconds(1))
        return view
    }

    // macOS sends almost no frames of a still screen, so the pointer highlight keeps moving
    // over the recorded area.
    private func movingPointer() -> CGPoint {
        let angle = Date.now.timeIntervalSinceReferenceDate
        return CGPoint(x: pointer.x + 150 * cos(angle), y: pointer.y + 100 * sin(angle))
    }

    private func mouse(
        _ type: NSEvent.EventType, at point: CGPoint, in view: CaptureView
    ) throws -> NSEvent {
        guard
            let event = NSEvent.mouseEvent(
                with: type, location: view.convert(point, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0)
        else { throw Failure("no mouse event") }
        return event
    }

    private func press(_ code: Int, _ character: String, in view: CaptureView) throws {
        guard let window = view.window,
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: false, keyCode: UInt16(code)),
            window.performKeyEquivalent(with: event)
        else { throw Failure("⌘\(character) did not work") }
    }
}

// The update: the menu, the windows and the files.
extension ReleaseCheck {
    private func update(_ app: ScreenshotApplication, _ button: NSStatusBarButton?) async throws {
        // This copy has the number of the last published version, so GitHub has nothing newer.
        app.updater.checkForUpdates()
        await app.updater.task?.value
        guard title == String(localized: "You have the latest version") else {
            throw Failure("GitHub did not tell the latest version")
        }
        // The app cannot download a draft. The archive of the published version is in the same
        // place, so it shows that downloads work.
        let archive = try await real.fetch(
            "https://github.com/DiHard/PinchFrame/releases/latest/download/PinchFrame.aar")
        note("downloaded from GitHub: \(archive.count) bytes")

        usesDraft = true
        app.updater.toggleAutomatic()
        try await until("a new version") { app.updater.available != nil }
        note("icon hint: \(button?.toolTip ?? "none")")
        try openMenu(button)
        // After a successful update the app quits and never gets here.
        await app.updater.task?.value
        throw Failure("the app did not restart")
    }

    // GitHub shows a draft only to its owner, so the script has downloaded the files in advance.
    private func fetch(_ address: String) async throws -> Data {
        guard usesDraft else { return try await real.fetch(address) }
        let name = address.hasSuffix(".aar") ? "PinchFrame.aar" : "latest.json"
        return try Data(contentsOf: files.appendingPathComponent(name))
    }

    private func openMenu(_ button: NSStatusBarButton?) throws {
        click = NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
        defer { click = nil }
        guard let button, button.sendAction(button.action, to: button.target) else {
            throw Failure("the icon did not answer")
        }
    }

    // The menu and the windows really open. While they are open, only timers work.
    private func show(_ menu: NSMenu, over button: NSButton) {
        menu.update()
        let titles = menu.items.map { item in
            if item.isSeparatorItem { return "—" }
            let mark = item.state == .on ? "✓ " : ""
            return mark + item.title + (item.isEnabled ? "" : " (dimmed)")
        }
        note("menu: \(titles.joined(separator: " | "))")
        photograph("menu")
        let closing = after(5) { menu.cancelTracking() }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.minY), in: button)
        closing.invalidate()
        // The new version is offered at the top.
        menu.performActionForItem(at: 0)
    }

    private func answer(_ alert: NSAlert) -> NSApplication.ModalResponse {
        alerts += 1
        title = alert.messageText
        let buttons = alert.buttons.map(\.title).joined(separator: ", ")
        note("window \(alerts): \(alert.messageText) | \(alert.informativeText) | \(buttons)")
        photograph("window-\(alerts)")
        let closing = after(5) {
            alert.buttons.first?.performClick(nil)
            // The window closes only with the next event, which usually comes from the mouse.
            let event = NSEvent.otherEvent(
                with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)
            if let event { NSApp.postEvent(event, atStart: false) }
        }
        defer { closing.invalidate() }
        return alert.runModal()
    }

    @discardableResult
    private func after(
        _ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void
    ) -> Timer {
        let timer = Timer(timeInterval: seconds, repeats: false) { _ in
            MainActor.assumeIsolated { action() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func photograph(_ name: String) {
        // During a capture the windows of the app show the whole screen. And without access macOS
        // would ask for it.
        guard part == "update", CGPreflightScreenCaptureAccess() else { return }
        let target = results.appendingPathComponent("\(name).png")
        after(2) {
            Task.detached {
                do {
                    try await ReleaseCheck.save(target)
                } catch {
                    await self.note("no picture \(name): \(error)")
                }
            }
        }
    }

    private nonisolated static func save(_ target: URL) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true)
        // Besides the menu or the window, the app has only its icon on the screen, and that is
        // not so tall.
        let window = content.windows.first {
            $0.owningApplication?.processID == getpid() && $0.frame.height > 100
        }
        guard let window else { throw Failure("the window is not on the screen") }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = Int(filter.contentRect.width * scale)
        configuration.height = Int(filter.contentRect.height * scale)
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: configuration)
        let picture = NSBitmapImageRep(cgImage: image)
        guard let png = picture.representation(using: .png, properties: [:]) else {
            throw Failure("no PNG")
        }
        try png.write(to: target)
    }
}
