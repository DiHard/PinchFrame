import AppKit

func captureName(_ title: String) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
    return "\(title) \(formatter.string(from: .now))"
}

struct VideoFile: Sendable {
    let url: URL

    init() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("PinchFrame-\(UUID())")
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        let name = captureName(String(localized: "Screen Recording")) + ".mp4"
        url = folder.appendingPathComponent(name)
    }

    func save(to destination: URL) async throws {
        let manager = FileManager.default
        // Stage on the destination volume so an interrupted copy cannot overwrite an existing movie.
        let staging = try manager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination,
            create: true)
        defer { removeTemporary(staging) }
        let copy = staging.appendingPathComponent(url.lastPathComponent)
        try manager.copyItem(at: url, to: copy)
        var directory: ObjCBool = false
        if manager.fileExists(atPath: destination.path, isDirectory: &directory) {
            guard !directory.boolValue else { throw CocoaError(.fileWriteInvalidFileName) }
            _ = try manager.replaceItemAt(destination, withItemAt: copy)
        } else {
            try manager.moveItem(at: copy, to: destination)
        }
    }

    func discard() { removeTemporary(url.deletingLastPathComponent()) }
}

@MainActor
final class CaptureClipboard {
    private let board: NSPasteboard
    private var lastVideo: VideoFile?

    init(_ board: NSPasteboard) { self.board = board }

    func copy(png: Data) throws {
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        try write(item)
    }

    func copy(video: VideoFile) throws {
        guard FileManager.default.isReadableFile(atPath: video.url.path) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        try write(video.url as NSURL)
        // Finder and messaging apps may open the URL long after the preview closes.
        lastVideo = video
    }

    private func write(_ item: any NSPasteboardWriting) throws {
        board.clearContents()
        guard board.writeObjects([item]) else { throw CaptureError.pasteboardUnavailable }
        lastVideo?.discard()
        lastVideo = nil
    }
}
