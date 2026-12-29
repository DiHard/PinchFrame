import CoreGraphics
import Foundation
import ImageIO

#if CAPTURE_TESTS
    import Testing
#endif

private struct CheckFailure: Error, CustomStringConvertible {
    let description: String
}

private func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw CheckFailure(description: message) }
}

private func checkSelection() throws {
    let screen = CGRect(x: 0, y: 0, width: 600, height: 400)
    let selection = CGRect(x: 30, y: 40, width: 80, height: 60)
    try checkResizeGrips(of: selection, in: screen)
    try checkSelectionBoundaries(of: selection, in: screen)
}

private func checkResizeGrips(of selection: CGRect, in screen: CGRect) throws {
    let grips: [(CGPoint, ResizeEdges)] = [
        (CGPoint(x: 16, y: 62), .left),
        (CGPoint(x: 96, y: 62), .right),
        (CGPoint(x: 60, y: 26), .top),
        (CGPoint(x: 60, y: 114), .bottom),
        (CGPoint(x: 28, y: 37), [.top, .left]),
        (CGPoint(x: 113, y: 37), [.top, .right]),
        (CGPoint(x: 28, y: 104), [.bottom, .left]),
        (CGPoint(x: 113, y: 104), [.bottom, .right])
    ]

    for (anchor, edges) in grips {
        try check(
            ResizeEdges.at(anchor, in: selection) == edges, "Expected a resize grip at \(anchor)")
        let gesture = SelectionGesture.resize(rect: selection, anchor: anchor, edges: edges)
        try check(
            gesture.selection(at: anchor, in: screen) == selection,
            "Selection jumped on initial grab")
        let resized = gesture.selection(at: CGPoint(x: anchor.x + 13, y: anchor.y + 9), in: screen)
        try check(
            resized.minX == selection.minX + (edges.contains(.left) ? 13 : 0), "Incorrect left edge"
        )
        try check(
            resized.maxX == selection.maxX + (edges.contains(.right) ? 13 : 0),
            "Incorrect right edge")
        try check(
            resized.minY == selection.minY + (edges.contains(.top) ? 9 : 0), "Incorrect top edge")
        try check(
            resized.maxY == selection.maxY + (edges.contains(.bottom) ? 9 : 0),
            "Incorrect bottom edge")
    }
}

private func checkSelectionBoundaries(of selection: CGRect, in screen: CGRect) throws {
    try check(
        ResizeEdges.at(CGPoint(x: 14, y: 62), in: selection) == nil,
        "Mouse resize reached past 15 points")
    try check(
        ResizeEdges.at(CGPoint(x: 94, y: 62), in: selection)?.isEmpty == true,
        "Mouse resize consumed the move area")

    let tiny = CGRect(x: 10, y: 20, width: 3, height: 3)
    let center = CGPoint(x: tiny.midX, y: tiny.midY)
    try check(
        ResizeEdges.at(center, in: tiny)?.isEmpty == true, "Tiny selection lost its move area")
    let move = SelectionGesture.move(rect: tiny, anchor: center)
    try check(
        move.selection(at: CGPoint(x: 900, y: -20), in: screen)
            == CGRect(x: 597, y: 0, width: 3, height: 3), "Move escaped the screen")

    let edge = SelectionGesture.resize(
        rect: selection, anchor: CGPoint(x: 116, y: 72), edges: .right)
    try check(
        edge.selection(at: CGPoint(x: 600, y: 72), in: screen).maxX == 600,
        "Resize cannot reach the screen edge")
    let reverse = SelectionGesture.select(anchor: CGPoint(x: 80, y: 72))
    try check(
        reverse.selection(at: CGPoint(x: 32, y: 15), in: screen)
            == CGRect(x: 32, y: 15, width: 48, height: 57),
        "Reverse drag produced the wrong selection")
}

private func checkTrackpadResizing() throws {
    let screen = CGRect(x: 0, y: 0, width: 600, height: 400)
    let selection = CGRect(x: 100, y: 100, width: 200, height: 80)
    try checkScrollEdges(of: selection, in: screen)
    try checkScrollDirection(of: selection, in: screen)
    try checkPinchLimits(of: selection, in: screen)
}

private func checkScrollEdges(of selection: CGRect, in screen: CGRect) throws {
    let scrollZones: [(CGPoint, ResizeEdges)] = [
        (CGPoint(x: 5, y: 5), [.left, .top]),
        (CGPoint(x: 595, y: 5), [.right, .top]),
        (CGPoint(x: 5, y: 395), [.left, .bottom]),
        (CGPoint(x: 595, y: 395), [.right, .bottom]),
        (CGPoint(x: 199, y: 139), [.left, .top]),
        (CGPoint(x: 200, y: 139), [.right, .top]),
        (CGPoint(x: 199, y: 140), [.left, .bottom]),
        (CGPoint(x: 200, y: 140), [.right, .bottom])
    ]
    for (point, expected) in scrollZones {
        try check(
            ResizeEdges.scrollEdges(at: point, in: selection) == expected,
            "Wrong pair of scroll edges at \(point)")
    }

    let offset = CGVector(dx: 12, dy: -8)
    let resized: [(ResizeEdges, CGRect)] = [
        (.top, CGRect(x: 100, y: 92, width: 200, height: 88)),
        (.bottom, CGRect(x: 100, y: 100, width: 200, height: 72)),
        (.left, CGRect(x: 112, y: 100, width: 188, height: 80)),
        (.right, CGRect(x: 100, y: 100, width: 212, height: 80)),
        ([.left, .top], CGRect(x: 112, y: 92, width: 188, height: 88)),
        ([.right, .top], CGRect(x: 100, y: 92, width: 212, height: 88)),
        ([.left, .bottom], CGRect(x: 112, y: 100, width: 188, height: 72)),
        ([.right, .bottom], CGRect(x: 100, y: 100, width: 212, height: 72))
    ]
    for (edge, expected) in resized {
        try check(
            edge.moving(selection, by: offset, in: screen) == expected,
            "Scroll moved the wrong edge or axis")
    }
    let bottomRight: ResizeEdges = [.right, .bottom]
    try check(
        bottomRight.moving(selection, by: CGVector(dx: 12, dy: 0), in: screen)
            == CGRect(x: 100, y: 100, width: 212, height: 80),
        "Horizontal scroll moved a horizontal edge")
    try check(
        bottomRight.moving(selection, by: CGVector(dx: 0, dy: -8), in: screen)
            == CGRect(x: 100, y: 100, width: 200, height: 72),
        "Vertical scroll moved a vertical edge")
    let topLeft: ResizeEdges = [.left, .top]
    try check(
        topLeft.moving(selection, by: CGVector(dx: 900, dy: -900), in: screen)
            == CGRect(x: 299, y: 0, width: 1, height: 180),
        "Scroll crossed the opposite edge or escaped the screen")
}

private func checkScrollDirection(of selection: CGRect, in screen: CGRect) throws {
    let bottomRight: ResizeEdges = [.right, .bottom]
    var horizontalScroll = ScrollResizeGesture(edges: [.left, .top])
    let almostHorizontal = horizontalScroll.resize(
        selection, by: CGVector(dx: 12, dy: -3), in: screen)
    try check(
        almostHorizontal == CGRect(x: 112, y: 100, width: 188, height: 80),
        "An almost horizontal gesture moved both sides")
    try check(
        horizontalScroll.resize(almostHorizontal, by: CGVector(dx: 0, dy: -2), in: screen)
            == almostHorizontal,
        "A stray vertical delta moved the top edge")
    try check(
        horizontalScroll.resize(almostHorizontal, by: CGVector(dx: -12, dy: 12), in: screen)
            == CGRect(x: 100, y: 112, width: 200, height: 68),
        "Turning diagonally failed to move both sides")

    var verticalScroll = ScrollResizeGesture(edges: bottomRight)
    let almostVertical = verticalScroll.resize(selection, by: CGVector(dx: -3, dy: -12), in: screen)
    try check(
        almostVertical == CGRect(x: 100, y: 100, width: 200, height: 68),
        "An almost vertical gesture moved both sides")
    try check(
        verticalScroll.resize(almostVertical, by: CGVector(dx: 2, dy: 0), in: screen)
            == almostVertical,
        "A stray horizontal delta moved the right edge")

    var diagonalScroll = ScrollResizeGesture(edges: bottomRight)
    let diagonal = diagonalScroll.resize(selection, by: CGVector(dx: 8, dy: 4), in: screen)
    try check(
        diagonal == CGRect(x: 100, y: 100, width: 208, height: 84),
        "A diagonal gesture failed to move both sides")
    try check(
        diagonalScroll.resize(diagonal, by: CGVector(dx: 1, dy: 8), in: screen)
            == CGRect(x: 100, y: 100, width: 208, height: 92),
        "Straightening a diagonal gesture still moved both sides")
}

private func checkPinchLimits(of selection: CGRect, in screen: CGRect) throws {
    try check(
        selection.scaledAboutCenter(by: 1.5, in: screen)
            == CGRect(x: 50, y: 80, width: 300, height: 120),
        "Pinch failed to enlarge around the center")
    try check(
        selection.scaledAboutCenter(by: 0.5, in: screen)
            == CGRect(x: 150, y: 120, width: 100, height: 40),
        "Pinch failed to shrink around the center")
    try check(
        selection.scaledAboutCenter(by: 10, in: screen)
            == CGRect(x: 0, y: 60, width: 400, height: 160),
        "Pinch exceeded the screen or changed the aspect ratio")
    try check(
        selection.scaledAboutCenter(by: 0, in: screen)
            == CGRect(x: 198.75, y: 139.5, width: 2.5, height: 1),
        "Pinch shrank below the minimum size or changed the aspect ratio")
}

private func colorSpace() throws -> CGColorSpace {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB) else {
        throw CheckFailure(description: "sRGB color space is unavailable")
    }
    return space
}

private func makeFixture(width: Int, height: Int) throws -> CGImage {
    var bytes: [UInt8] = []
    for row in 0..<height {
        for column in 0..<width {
            bytes.append(contentsOf: [UInt8(column * 2), UInt8(row * 3), 40, 255])
        }
    }
    guard let provider = CGDataProvider(data: Data(bytes) as CFData) else {
        throw CheckFailure(description: "Could not read the test pixels")
    }
    let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
    guard
        let image = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: try colorSpace(), bitmapInfo: info,
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    else {
        throw CheckFailure(description: "Could not make the test image")
    }
    return image
}

private func decodePNG(_ data: Data) throws -> CGImage {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else {
        throw CheckFailure(description: "Export did not produce a readable PNG")
    }
    return image
}

private func color(_ image: CGImage, x column: Int, y row: Int) throws -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: 4)
    try bytes.withUnsafeMutableBytes { buffer in
        guard
            let context = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: try colorSpace(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
            let pixel = image.cropping(to: CGRect(x: column, y: row, width: 1, height: 1))
        else {
            throw CheckFailure(description: "Could not sample a test pixel")
        }
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }
    return Array(bytes.prefix(3))
}

private func checkPNGs() throws {
    for scale in [1, 2] {
        let fixture = try makeFixture(width: 44 * scale, height: 34 * scale)
        let display = CapturedDisplay(
            displayID: 1, frame: CGRect(x: -200, y: 100, width: 44, height: 34), image: fixture)
        let selection = CGRect(x: 11, y: 6, width: 27, height: 24)
        let png = try decodePNG(display.png(for: selection, annotations: []))
        try check(
            png.width == 27 * scale && png.height == 24 * scale, "Incorrect PNG size at \(scale)×")
        try check(
            color(png, x: 0, y: 0) == color(fixture, x: 11 * scale, y: 6 * scale),
            "Incorrect first pixel at \(scale)×")
        try check(
            color(png, x: png.width - 1, y: png.height - 1)
                == color(fixture, x: 38 * scale - 1, y: 30 * scale - 1),
            "Incorrect last pixel at \(scale)×")

        let line = Annotation(
            shape: .line(CGPoint(x: 13, y: 10), CGPoint(x: 35, y: 10)), ink: .white)
        let annotated = try decodePNG(display.png(for: selection, annotations: [line]))
        try check(
            color(annotated, x: 10 * scale, y: 4 * scale).allSatisfy { $0 > 245 },
            "Annotation shifted at \(scale)×")
        try check(
            color(annotated, x: 10 * scale, y: 17 * scale)
                == color(png, x: 10 * scale, y: 17 * scale),
            "Unmarked pixel changed at \(scale)×")
    }
}

#if CAPTURE_TESTS
    @Test func selectionGrips() throws { try checkSelection() }
    @Test func trackpadResizing() throws { try checkTrackpadResizing() }
    @Test func pngExport() throws { try checkPNGs() }
#else
    @main
    private enum CaptureChecks {
        static func main() {
            do {
                try checkSelection()
                try checkTrackpadResizing()
                try checkPNGs()
                print(
                    "PinchFrame checks passed (selection, PNG export at 1× and 2×, annotation alignment)."
                )
            } catch let failure as CheckFailure {
                FileHandle.standardError.write(Data("\(failure.description)\n".utf8))
                exit(1)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
        }
    }
#endif
