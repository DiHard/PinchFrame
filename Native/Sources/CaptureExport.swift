import AppKit
import OSLog
import UniformTypeIdentifiers

@MainActor
protocol CaptureSavePanel: AnyObject {
    func chooseDestination(_ completion: @escaping @MainActor (URL?) -> Void)
    func cancelSave()
}

extension NSSavePanel: CaptureSavePanel {
    func chooseDestination(_ completion: @escaping @MainActor (URL?) -> Void) {
        begin { [weak self] choice in
            completion(choice == .OK ? self?.url : nil)
        }
    }

    func cancelSave() { cancel(nil) }
}

@MainActor
struct CaptureDialogs {
    var activate: () -> Void = { NSApp.activate() }
    var runModal: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var popUp: (NSMenu, NSButton) -> Void = { menu, button in
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.minY), in: button)
    }
    var makeSavePanel: (String, UTType) -> any CaptureSavePanel = { name, type in
        let panel = NSSavePanel()
        panel.title =
            type == .png ? String(localized: "Save Screenshot") : String(localized: "Save Video")
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = name
        return panel
    }

    /// Help adds a first button that opens the page where the user can solve the problem.
    func showAlert(
        _ title: String, detail: String, help: (button: String, page: String)? = nil,
        dismiss: String = "OK"
    ) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        if let help { alert.addButton(withTitle: help.button) }
        alert.addButton(withTitle: dismiss)
        activate()
        let response = runModal(alert)
        if response == .alertFirstButtonReturn, let help, let page = URL(string: help.page) {
            open(page)
        }
    }
}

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

func removeTemporary(_ item: URL) {
    do {
        try FileManager.default.removeItem(at: item)
    } catch {
        Logger().error("Temporary files cleanup: \(error.localizedDescription)")
    }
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
