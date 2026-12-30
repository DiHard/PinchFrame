import Foundation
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
