import Foundation
import Testing

@Test func newerSignedVersionTakesThePlaceOfTheInstalledOne() async throws {
    let installation = try TestInstallation()
    defer { installation.remove() }
    try await installation.install()
    #expect(installation.isReplaced)
    let bundle = try #require(Bundle(url: installation.app))
    #expect(bundle.bundleIdentifier == "io.github.dihard.pinchframe")
    let executable = try #require(bundle.executablePath)
    #expect(FileManager.default.isExecutableFile(atPath: executable))
}

@Test(arguments: [("CaptureTests.xctest", false), ("PinchFrame.app", true)])
func anotherOrDamagedAppIsRefused(update: String, isDamaged: Bool) async throws {
    let installation = try TestInstallation(update: update, isDamaged: isDamaged)
    defer { installation.remove() }
    await #expect(throws: UpdateError.untrusted) { try await installation.install() }
    #expect(!installation.isReplaced)
}

@Test func olderVersionIsRefused() async throws {
    let installation = try TestInstallation()
    defer { installation.remove() }
    await #expect(throws: UpdateError.notNewer) {
        try await installation.install(newerThan: "999")
    }
    #expect(!installation.isReplaced)
}

@Test func incompleteDownloadLeavesTheInstalledVersion() async throws {
    let installation = try TestInstallation()
    defer { installation.remove() }
    let bytes = try Data(contentsOf: installation.archive)
    try bytes.prefix(bytes.count / 2).write(to: installation.archive)
    await #expect(throws: (any Error).self) { try await installation.install() }
    #expect(!installation.isReplaced)
}

@Test func folderWithoutPermissionKeepsTheInstalledVersion() async throws {
    let installation = try TestInstallation()
    let parent = installation.app.deletingLastPathComponent().path
    let manager = FileManager.default
    try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent)
    let result = await Task { try await installation.install() }.result
    try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent)
    defer { installation.remove() }
    #expect(throws: POSIXError.self) { try result.get() }
    #expect(!installation.isReplaced)
}

@Test(arguments: [
    ("0.4.1", "0.4.0", true), ("0.10.0", "0.9.9", true), ("1.0.0", "0.10.0", true),
    ("0.4.0", "0.4.0", false), ("0.4.0", "0.4.1", false), ("0.9.9", "0.10.0", false)
])
func versionsAreComparedAsNumbers(version: String, current: String, expected: Bool) {
    #expect(AppInstaller.isNewer(version, than: current) == expected)
}
