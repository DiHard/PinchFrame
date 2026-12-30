import AppleArchive
import Foundation
import Security
import System

enum UpdateError: LocalizedError {
    case unavailable, wrongPlace, untrusted, notNewer

    var errorDescription: String? {
        switch self {
        case .unavailable: String(localized: "GitHub did not return the update. Try again later.")
        case .wrongPlace:
            String(localized: "Move PinchFrame to Applications, open it from there and try again.")
        case .untrusted:
            String(localized: "The update is damaged or not signed by the PinchFrame developer.")
        case .notNewer: String(localized: "The update is not newer than this version.")
        }
    }
}

/// Puts a newer version from a downloaded archive in place of the installed application.
enum AppInstaller {
    static func install(_ archive: URL, over app: URL, newerThan version: String) async throws {
        // Two folders can trade places in one step only when they are on the same volume.
        let staging = try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { removeTemporary(staging) }
        let update = staging.appendingPathComponent("PinchFrame.app")
        // The signature check waits for work that it hands to Dispatch. If all the threads that
        // Swift keeps for tasks waited like that, the work would never get a thread.
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(
                    with: Result {
                        try unpack(archive, into: staging)
                        try checkSignature(of: update, against: app)
                    })
            }
        }
        let number = Bundle(url: update)?.object(
            forInfoDictionaryKey: "CFBundleShortVersionString")
        guard let number = number as? String, isNewer(number, than: version) else {
            throw UpdateError.notNewer
        }
        // After the swap it is too late to cancel: the running copy no longer has its files.
        try Task.checkCancellation()
        guard renamex_np(update.path, app.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    static func isNewer(_ version: String, than current: String) -> Bool {
        version.compare(current, options: .numeric) == .orderedDescending
    }

    private static func unpack(_ archive: URL, into folder: URL) throws {
        try ArchiveByteStream.withFileStream(
            path: FilePath(archive.path), mode: .readOnly, options: [], permissions: []
        ) { file in
            try ArchiveByteStream.withDecompressionStream(readingFrom: file) { bytes in
                try ArchiveStream.withDecodeStream(readingFrom: bytes) { entries in
                    try ArchiveStream.withExtractStream(
                        extractingTo: FilePath(folder.path)
                    ) { files in
                        _ = try ArchiveStream.process(readingFrom: entries, writingTo: files)
                    }
                }
            }
        }
    }

    // The requirement of a released version names its identifier and certificate, so an archive
    // published by anyone without the key does not pass.
    private static func checkSignature(of update: URL, against app: URL) throws {
        var requirement: SecRequirement?
        let flags = SecCSFlags(
            rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures)
        guard let installed = staticCode(at: app), let candidate = staticCode(at: update),
            SecCodeCopyDesignatedRequirement(installed, [], &requirement) == errSecSuccess,
            let requirement,
            SecStaticCodeCheckValidity(candidate, flags, requirement) == errSecSuccess
        else { throw UpdateError.untrusted }
    }

    private static func staticCode(at app: URL) -> SecStaticCode? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess else {
            return nil
        }
        return code
    }
}
