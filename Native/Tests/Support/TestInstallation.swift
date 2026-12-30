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
