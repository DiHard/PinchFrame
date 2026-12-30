import AppleArchive
import Foundation
import System
import Testing

/// An installed copy and a downloaded update. Xcode puts two signed bundles side by side:
/// the application and these tests.
struct TestInstallation {
    let app: URL
    let archive: URL
    private let folder: URL
    private let mark: URL

    init(update: String = "PinchFrame.app", isDamaged: Bool = false) throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinchFrame-\(UUID())")
        app = folder.appendingPathComponent("Applications/PinchFrame.app")
        mark = app.appendingPathComponent("old version")
        archive = folder.appendingPathComponent("PinchFrame.aar")
        try Self.copy("PinchFrame.app", to: app)
        try Data().write(to: mark)
        let release = folder.appendingPathComponent("Release/PinchFrame.app")
        try Self.copy(update, to: release)
        if isDamaged {
            try Data().write(to: release.appendingPathComponent("Contents/Resources/extra"))
        }
        try Self.pack(release.deletingLastPathComponent(), into: archive)
    }

    var isReplaced: Bool { !FileManager.default.fileExists(atPath: mark.path) }

    func install(newerThan version: String = "0.1.0") async throws {
        try await AppInstaller.install(archive, over: app, newerThan: version)
    }

    func remove() { removeTemporary(folder) }

    private static func copy(_ name: String, to destination: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let products = Bundle(for: TestUpdates.self).bundleURL.deletingLastPathComponent()
        try manager.copyItem(at: products.appendingPathComponent(name), to: destination)
    }

    private static func pack(_ folder: URL, into archive: URL) throws {
        let fields = try #require(ArchiveHeader.FieldKeySet("TYP,PAT,LNK,DAT,MOD"))
        try ArchiveByteStream.withFileStream(
            path: FilePath(archive.path), mode: .writeOnly, options: [.create],
            permissions: [.ownerReadWrite]
        ) { file in
            try ArchiveByteStream.withCompressionStream(using: .lzfse, writingTo: file) { bytes in
                try ArchiveStream.withEncodeStream(writingTo: bytes) { entries in
                    try entries.writeDirectoryContents(
                        archiveFrom: FilePath(folder.path), keySet: fields)
                }
            }
        }
    }
}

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
