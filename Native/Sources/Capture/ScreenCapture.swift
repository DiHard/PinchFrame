import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

enum CaptureError: LocalizedError {
    case displayUnavailable, invalidSelection, pngEncoding, pasteboardUnavailable, videoTooSmall

    var errorDescription: String? {
        switch self {
        case .displayUnavailable:
            String(localized: "The display has changed. Start the capture again.")
        case .invalidSelection: String(localized: "Select an area of the screen.")
        case .pngEncoding: String(localized: "Could not prepare the PNG image.")
        case .pasteboardUnavailable:
            String(localized: "Could not copy to the clipboard. Try saving to a file instead.")
        case .videoTooSmall: String(localized: "Make the recording area at least 16 × 16 pixels.")
        }
    }
}

struct CapturedDisplay {
    let displayID: CGDirectDisplayID
    let frame: CGRect
    let image: CGImage

    private var geometry: DisplayGeometry {
        DisplayGeometry(
            points: frame.size, pixels: CGSize(width: image.width, height: image.height))
    }

    typealias Screen = (id: CGDirectDisplayID, frame: CGRect)

    struct Source {
        let displayID: CGDirectDisplayID
        let size: CGSize
        let scale: CGFloat
        let read: @MainActor (SCStreamConfiguration) async throws -> CGImage
    }

    @MainActor
    private static func connectedScreens() -> [Screen] {
        let displayKey = NSDeviceDescriptionKey("NSScreenNumber")
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[displayKey] as? NSNumber else { return nil }
            return (number.uint32Value, screen.frame)
        }
    }

    @MainActor
    private static func availableSources() async throws -> [Source] {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true)
        return content.displays.map { display in
            let filter = SCContentFilter(display: display, excludingWindows: [])
            return Source(
                displayID: display.displayID, size: filter.contentRect.size,
                scale: CGFloat(filter.pointPixelScale)
            ) { configuration in
                try await SCScreenshotManager.captureImage(
                    contentFilter: filter, configuration: configuration)
            }
        }
    }

    @MainActor
    static func capture(
        screens: [Screen] = connectedScreens(),
        sources: @MainActor () async throws -> [Source] = availableSources
    ) async throws -> [Self] {
        guard !screens.isEmpty else { throw CaptureError.displayUnavailable }
        let available = try await sources()
        var result: [Self] = []
        for (id, frame) in screens {
            try Task.checkCancellation()
            // AppKit and ScreenCaptureKit can list the same displays in different orders.
            guard let source = available.first(where: { $0.displayID == id }) else {
                throw CaptureError.displayUnavailable
            }
            let configuration = SCStreamConfiguration()
            configuration.width = Int((source.size.width * source.scale).rounded())
            configuration.height = Int((source.size.height * source.scale).rounded())
            configuration.showsCursor = false
            configuration.captureResolution = .best
            let image = try await source.read(configuration)
            result.append(Self(displayID: id, frame: frame, image: image))
        }
        try Task.checkCancellation()
        return result
    }

    func pixelRect(for selection: CGRect) -> CGRect {
        geometry.pixelRect(for: selection)
    }

    /// The size of one pixel in points.
    var pixelSize: CGSize {
        CGSize(width: 1 / geometry.scaleX, height: 1 / geometry.scaleY)
    }

    func png(for selection: CGRect, annotations: [Annotation]) throws -> Data {
        let pixels = pixelRect(for: selection)
        guard !pixels.isEmpty, let crop = image.cropping(to: pixels) else {
            throw CaptureError.invalidSelection
        }
        let rendered: CGImage
        if annotations.isEmpty {
            rendered = crop
        } else {
            let space =
                crop.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
                ?? CGColorSpaceCreateDeviceRGB()
            guard
                let context = CGContext(
                    data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8,
                    bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else {
                throw CaptureError.pngEncoding
            }
            context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
            // Use the same top-left, point-based coordinates as the editor.
            context.translateBy(x: -pixels.minX, y: CGFloat(crop.height) + pixels.minY)
            context.scaleBy(x: geometry.scaleX, y: -geometry.scaleY)
            for annotation in annotations { annotation.draw(in: context) }
            guard let composite = context.makeImage() else { throw CaptureError.pngEncoding }
            rendered = composite
        }

        let data = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                data, UTType.png.identifier as CFString, 1, nil)
        else {
            throw CaptureError.pngEncoding
        }
        CGImageDestinationAddImage(destination, rendered, nil)
        guard CGImageDestinationFinalize(destination) else { throw CaptureError.pngEncoding }
        return data as Data
    }
}
