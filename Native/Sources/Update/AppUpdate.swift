import AppKit
import OSLog

/// The latest published version, as GitHub describes it.
struct AppRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let browserDownloadUrl: String
    }

    let tagName: String
    let body: String?
    let assets: [Asset]

    var version: String { String(tagName.trimmingPrefix("v")) }

    /// The app cannot unpack the disk image, so every release also has an archive for it.
    var archive: String? { assets.first { $0.name == "PinchFrame.aar" }?.browserDownloadUrl }

    /// What is new. The installation steps at the end are only for a manual download.
    var notes: AttributedString {
        let markdown = (body ?? "").components(separatedBy: "### Installing")[0]
            .replacing(/(?m)^### (.+)$/) { "**\($0.1)**" }
            .replacing(/(?m)^-\s/, with: "• ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible)
        let notes = try? AttributedString(markdown: markdown, options: options)
        return notes ?? AttributedString(markdown)
    }
}

@MainActor
struct UpdateSystem {
    // Leaves no cookies or cache on the disk.
    private static let session = URLSession(configuration: .ephemeral)

    var app = Bundle.main.bundleURL
    var version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    var isAutomatic: () -> Bool = {
        UserDefaults.standard.object(forKey: "checkForUpdates") as? Bool ?? true
    }
    var setAutomatic: (Bool) -> Void = {
        UserDefaults.standard.set($0, forKey: "checkForUpdates")
    }
    var sleep: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    var fetch: @MainActor (String) async throws -> Data = { address in
        guard let url = URL(string: address) else { throw UpdateError.unavailable }
        let (data, response) = try await UpdateSystem.session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw UpdateError.unavailable
        }
        return data
    }
    var open: @MainActor (URL) async throws -> Void = { app in
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }
    var quit: () -> Void = { NSApp.terminate(nil) }
}

/// Learns about new versions and, when the user agrees, replaces the app and restarts it.
@MainActor
final class AppUpdater {
    private static let latest =
        "https://api.github.com/repos/DiHard/PinchFrame/releases/latest"
    private static let downloadPage = "https://github.com/DiHard/PinchFrame/releases/latest"

    private let logger = Logger(subsystem: "io.github.dihard.pinchframe", category: "Update")
    private let system: UpdateSystem
    private let dialogs: CaptureDialogs
    private(set) var schedule: Task<Void, any Error>?
    private(set) var task: Task<Void, Never>?
    private(set) var available: AppRelease? { didSet { onChange() } }
    private(set) var isInstalling = false { didSet { onChange() } }
    var onChange: () -> Void = {}
    var beforeRestart: () -> Void = {}

    init(system: UpdateSystem, dialogs: CaptureDialogs) {
        self.system = system
        self.dialogs = dialogs
    }

    var isAutomatic: Bool { system.isAutomatic() }

    func start() {
        guard isAutomatic else { return }
        schedule = Task {
            while true { try await system.sleep(checkQuietly()) }
        }
    }

    func stop() { schedule?.cancel() }

    func toggleAutomatic() {
        system.setAutomatic(!isAutomatic)
        stop()
        start()
    }

    /// Returns the pause before the next check.
    private func checkQuietly() async -> Duration {
        do {
            try await findUpdate()
            return .seconds(24 * 60 * 60)
        } catch {
            // Most often the Mac is offline, so there is no point in waiting a whole day.
            logger.notice("Update check: \(error.localizedDescription, privacy: .public)")
            return .seconds(60 * 60)
        }
    }

    private func findUpdate() async throws {
        let data = try await system.fetch(Self.latest)
        try Task.checkCancellation()
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let release = try decoder.decode(AppRelease.self, from: data)
        available = AppInstaller.isNewer(release.version, than: system.version) ? release : nil
    }

    func checkForUpdates() {
        guard task == nil else { return }
        task = Task {
            defer { task = nil }
            var problem = String(localized: "Could not check for updates")
            do {
                try await findUpdate()
                guard let available else {
                    return dialogs.showAlert(
                        String(localized: "You have the latest version"),
                        detail: "PinchFrame \(system.version)")
                }
                guard offer(available) else { return }
                problem = String(localized: "Could not update PinchFrame")
                try await install(available)
                await restart()
            } catch {
                // The user has started a capture, and a message would get in the way.
                guard !Task.isCancelled else { return }
                dialogs.showAlert(
                    problem, detail: error.localizedDescription,
                    help: (String(localized: "Open Download Page"), Self.downloadPage),
                    dismiss: String(localized: "Close"))
            }
        }
    }

    /// A restart in the middle of a capture would lose it.
    func cancel() { task?.cancel() }

    private func offer(_ release: AppRelease) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "PinchFrame \(release.version) is available")
        alert.informativeText = String(localized: "You have version \(system.version).")
        alert.accessoryView = label(release.notes)
        alert.addButton(withTitle: String(localized: "Update"))
        alert.addButton(withTitle: String(localized: "Later")).keyEquivalent = "\u{1b}"
        dialogs.activate()
        return dialogs.runModal(alert) == .alertFirstButtonReturn
    }

    private func label(_ notes: AttributedString) -> NSTextField {
        let text = NSMutableAttributedString()
        for run in notes.runs {
            let bold = run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
            let font: NSFont = bold ? .boldSystemFont(ofSize: 12) : .systemFont(ofSize: 12)
            text.append(
                NSAttributedString(
                    string: String(notes[run.range].characters),
                    attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        }
        let label = NSTextField(wrappingLabelWithString: "")
        label.allowsEditingTextAttributes = true
        label.attributedStringValue = text
        label.frame.size = label.sizeThatFits(
            CGSize(width: 420, height: CGFloat.greatestFiniteMagnitude))
        return label
    }

    private func install(_ release: AppRelease) async throws {
        isInstalling = true
        defer { isInstalling = false }
        // A disk image, and a downloaded app that nobody has moved, run from a read-only volume.
        var volume = statfs()
        guard statfs(system.app.path, &volume) == 0, volume.f_flags & UInt32(MNT_RDONLY) == 0
        else { throw UpdateError.wrongPlace }
        guard let address = release.archive else { throw UpdateError.unavailable }
        let archive = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinchFrame-\(UUID()).aar")
        try await system.fetch(address).write(to: archive)
        defer { removeTemporary(archive) }
        try await AppInstaller.install(archive, over: system.app, newerThan: system.version)
    }

    private func restart() async {
        beforeRestart()
        do {
            try await system.open(system.app)
        } catch {
            dialogs.showAlert(
                String(localized: "PinchFrame is updated"),
                detail: String(localized: "Open it again from Applications.")
                    + "\n" + error.localizedDescription)
        }
        system.quit()
    }
}
