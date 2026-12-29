import AppKit
import Testing

@MainActor
private func renderOverlay(selection: CGRect?) throws -> NSBitmapImageRep {
    let source = try canvas()
    let bounds = CGRect(x: 0, y: 0, width: source.width, height: source.height)
    source.setFillColor(NSColor.white.cgColor)
    source.fill(bounds)
    let image = try #require(source.makeImage())
    let overlay = CaptureOverlay(
        bounds: bounds, snapshot: CapturedDisplay(displayID: 1, frame: bounds, image: image),
        background: NSImage(cgImage: image, size: bounds.size), highlightedEdges: [.left])
    var arrow = DrawingGesture(tool: .arrow, start: CGPoint(x: 5, y: 80))
    arrow.drag(to: CGPoint(x: 210, y: 80))
    var preview = DrawingGesture(tool: .line, start: CGPoint(x: 80, y: 20))
    preview.drag(to: CGPoint(x: 80, y: 140))
    return try render(in: bounds) {
        overlay.draw(
            selection: selection, annotations: [try #require(arrow.annotation(ink: .blue))],
            preview: preview.annotation(ink: .red))
    }
}

@MainActor @Test func overlayClipsInkAndHighlightsOnlyTheGrabbedEdge() throws {
    let selection = CGRect(x: 40, y: 40, width: 160, height: 80)
    let bitmap = try renderOverlay(selection: selection)
    func pixel(_ column: Int, _ row: Int) throws -> NSColor {
        try #require(bitmap.colorAt(x: column, y: row)?.usingColorSpace(.sRGB))
    }

    let outside = try pixel(20, 80)
    let inside = try pixel(150, 65)
    #expect(inside.redComponent > 0.95)
    #expect(outside.redComponent < inside.redComponent)
    #expect(abs(outside.redComponent - outside.blueComponent) < 0.02)
    let arrow = try pixel(110, 80)
    #expect(arrow.blueComponent > arrow.redComponent)
    let preview = try pixel(80, 80)
    #expect(preview.redComponent > preview.blueComponent)
    let highlighted = try pixel(40, 80)
    let opposite = try pixel(199, 80)
    #expect(highlighted.redComponent > highlighted.blueComponent)
    #expect(opposite.blueComponent > opposite.redComponent)
    let beforeSelection = try renderOverlay(selection: nil)
    #expect(beforeSelection.colorAt(x: 110, y: 80) == bitmap.colorAt(x: 20, y: 80))
}

@Test func drawingKeepsDistinctMarkerPointsAndNormalizesReverseDrags() throws {
    let start = CGPoint(x: 20, y: 35)
    let end = CGPoint(x: 5, y: 10)
    var rectangle = DrawingGesture(tool: .rectangle, start: start)
    #expect(rectangle.annotation(ink: .green) == nil)
    rectangle.drag(to: end)
    let outline = try #require(rectangle.annotation(ink: .green))
    guard case .rectangle(let rect) = outline.shape else {
        Issue.record("Expected a rectangle")
        return
    }
    #expect(rect == CGRect(x: 5, y: 10, width: 15, height: 25))
    var marker = DrawingGesture(tool: .marker, start: start)
    marker.drag(to: start)
    marker.drag(to: end)
    marker.drag(to: end)
    let stroke = try #require(marker.annotation(ink: .yellow))
    guard case .marker(let points) = stroke.shape else {
        Issue.record("Expected a marker path")
        return
    }
    #expect(points == [start, end])
}
