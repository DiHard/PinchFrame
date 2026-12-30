import AppKit
import Testing

/// Stands in for GitHub, the clock, the settings and the restart.
@MainActor
final class TestUpdates {
    var app = FileManager.default.temporaryDirectory
    var archive: URL?
    var automatic = false
    /// The versions that GitHub returns in turn. Without one it is unavailable.
    var answers: [String?] = []
    var opens = true
    var onCall: (String) -> Void = { _ in }
    private(set) var calls: [String] = []
    private(set) var pauses: [Duration] = []

    var system: UpdateSystem {
        UpdateSystem(
            app: app, version: "0.1.0", isAutomatic: { self.automatic },
            setAutomatic: { self.automatic = $0 }, sleep: sleep, fetch: fetch, open: open,
            quit: { self.record("quit") })
    }

    private func record(_ call: String) {
        calls.append(call)
        onCall(call)
    }

    private func sleep(_ pause: Duration) async throws {
        pauses.append(pause)
        // The schedule never ends by itself.
        if answers.isEmpty { throw CancellationError() }
    }

    private func fetch(_ address: String) async throws -> Data {
        let name = try #require(URL(string: address)).lastPathComponent
        record(name)
        if name == "latest" {
            guard !answers.isEmpty, let version = answers.removeFirst() else {
                throw UpdateError.unavailable
            }
            return Data(release(version).utf8)
        }
        guard let archive else { throw UpdateError.unavailable }
        return try Data(contentsOf: archive)
    }

    private func open(_ app: URL) async throws {
        #expect(app == self.app)
        record("open")
        if !opens { throw CocoaError(.executableNotLoadable) }
    }

    private func release(_ version: String) -> String {
        let page = "https://github.com/DiHard/PinchFrame/releases/download/v\(version)"
        return """
            {
                "tag_name": "v\(version)",
                "body": "One.\\n\\n### Changes\\n\\n- **Two.** Three.\\n\\n### Installing\\n\\nFour.",
                "assets": [
                    {"name": "PinchFrame.dmg", "browser_download_url": "\(page)/PinchFrame.dmg"},
                    {"name": "PinchFrame.aar", "browser_download_url": "\(page)/PinchFrame.aar"}
                ]
            }
            """
    }
}

@MainActor
private func desktopWithUpdate(for installation: TestInstallation) -> TestDesktop {
    let desktop = TestDesktop()
    desktop.alertResponse = .alertFirstButtonReturn
    desktop.updates.app = installation.app
    desktop.updates.archive = installation.archive
    desktop.updates.answers = ["0.5.0"]
    return desktop
}

@MainActor @Test func quietCheckRepeatsDailyAndSoonerAfterAFailure() async {
    let desktop = TestDesktop()
    desktop.updates.automatic = true
    desktop.updates.answers = ["0.1.0", nil, "0.5.0"]
    let updater = desktop.application().updater
    updater.start()
    _ = await updater.schedule?.result
    #expect(desktop.updates.pauses == [.seconds(86_400), .seconds(3_600), .seconds(86_400)])
    #expect(updater.available?.version == "0.5.0")
    #expect(desktop.alerts.isEmpty)
}

@MainActor @Test func turningAutomaticChecksOffStopsTheCurrentOne() async throws {
    let desktop = TestDesktop()
    desktop.updates.answers = ["0.5.0"]
    let updater = desktop.application().updater
    updater.start()
    #expect(updater.schedule == nil)
    updater.toggleAutomatic()
    #expect(updater.isAutomatic)
    let schedule = try #require(updater.schedule)
    updater.toggleAutomatic()
    #expect(!updater.isAutomatic)
    _ = await schedule.result
    #expect(updater.available == nil)
}

@MainActor @Test func manualCheckSaysThatThereIsNothingNew() async {
    let desktop = TestDesktop()
    desktop.updates.answers = ["0.1.0"]
    let updater = desktop.application().updater
    updater.checkForUpdates()
    await updater.task?.value
    #expect(desktop.alerts == ["You have the latest version"])
    #expect(desktop.shown.last?.informativeText == "PinchFrame 0.1.0")
    #expect(updater.task == nil)
}

@MainActor @Test func updateIsOfferedOnceAndWaitsForConsent() async throws {
    let desktop = TestDesktop()
    desktop.updates.answers = ["0.5.0"]
    let updater = desktop.application().updater
    updater.checkForUpdates()
    updater.checkForUpdates()
    await updater.task?.value
    #expect(desktop.alerts == ["PinchFrame 0.5.0 is available"])
    #expect(desktop.updates.calls == ["latest"])
    #expect(updater.available?.version == "0.5.0")
    let offer = try #require(desktop.shown.last)
    #expect(offer.informativeText == "You have version 0.1.0.")
    #expect(offer.buttons.map(\.title) == ["Update", "Later"])
    let notes = try #require(offer.accessoryView as? NSTextField)
    #expect(notes.stringValue == "One.\n\nChanges\n\n• Two. Three.")
    #expect(notes.frame.height > 0)
    let heading = notes.attributedStringValue.attribute(.font, at: 6, effectiveRange: nil)
    #expect(heading as? NSFont == .boldSystemFont(ofSize: 12))
}

@MainActor @Test func failedCheckLeadsToTheDownloadPage() async {
    let desktop = TestDesktop()
    desktop.alertResponse = .alertFirstButtonReturn
    desktop.updates.answers = [nil]
    let updater = desktop.application().updater
    updater.checkForUpdates()
    await updater.task?.value
    #expect(desktop.alerts == ["Could not check for updates"])
    #expect(
        desktop.opened.map(\.absoluteString) == [
            "https://github.com/DiHard/PinchFrame/releases/latest"
        ])
}

// The volume with macOS is read-only, like a disk image.
@MainActor
@Test(arguments: [
    (
        "/System/Applications/TextEdit.app", ["latest"],
        "Move PinchFrame to Applications, open it from there and try again."
    ),
    (
        NSTemporaryDirectory(), ["latest", "PinchFrame.aar"],
        "GitHub did not return the update. Try again later."
    )
])
func failedUpdateExplainsWhatToDo(app: String, calls: [String], explanation: String) async {
    let desktop = TestDesktop()
    desktop.alertResponse = .alertFirstButtonReturn
    desktop.updates.app = URL(fileURLWithPath: app)
    desktop.updates.answers = ["0.5.0"]
    let updater = desktop.application().updater
    updater.checkForUpdates()
    await updater.task?.value
    #expect(desktop.updates.calls == calls)
    #expect(desktop.alerts.last == "Could not update PinchFrame")
    #expect(desktop.shown.last?.informativeText == explanation)
    #expect(!updater.isInstalling)
}

@MainActor @Test func updateReplacesTheAppAndRestartsIt() async throws {
    let installation = try TestInstallation()
    defer { installation.remove() }
    let desktop = desktopWithUpdate(for: installation)
    let app = desktop.application()
    app.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification))
    defer {
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    }
    desktop.updates.onCall = { call in
        #expect(app.updater.isInstalling == (call == "PinchFrame.aar"))
        // The new copy takes the shortcut as soon as it starts.
        #expect(desktop.released == (["open", "quit"].contains(call) ? [.standard] : []))
    }
    app.updater.checkForUpdates()
    await app.updater.task?.value
    #expect(desktop.alerts == ["PinchFrame 0.5.0 is available"])
    #expect(desktop.updates.calls == ["latest", "PinchFrame.aar", "open", "quit"])
    #expect(installation.isReplaced)
}

@MainActor @Test func userOpensTheUpdatedAppWhenItCannotRestart() async throws {
    let installation = try TestInstallation()
    defer { installation.remove() }
    let desktop = desktopWithUpdate(for: installation)
    desktop.updates.opens = false
    let updater = desktop.application().updater
    updater.checkForUpdates()
    await updater.task?.value
    #expect(installation.isReplaced)
    #expect(desktop.alerts.last == "PinchFrame is updated")
    #expect(desktop.updates.calls.last == "quit")
}

@MainActor @Test func captureCancelsTheUpdateWithoutAMessage() async throws {
    let installation = try TestInstallation()
    defer { installation.remove() }
    let desktop = desktopWithUpdate(for: installation)
    desktop.allowed = true
    let app = desktop.application { throw CancellationError() }
    desktop.updates.onCall = { if $0 == "PinchFrame.aar" { app.startCapture() } }
    app.updater.checkForUpdates()
    await app.updater.task?.value
    #expect(!installation.isReplaced)
    #expect(desktop.alerts == ["PinchFrame 0.5.0 is available"])
    #expect(desktop.updates.calls == ["latest", "PinchFrame.aar"])
}
