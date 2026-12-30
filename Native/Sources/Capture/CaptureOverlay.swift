import AppKit

@MainActor
struct CaptureOverlay {
    let bounds: CGRect
    let snapshot: CapturedDisplay
    let background: NSImage
    let highlightedEdges: ResizeEdges

    func draw(selection: CGRect?, annotations: [Annotation], preview: Annotation?) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        background.draw(
            in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.none])
        context.setFillColor(NSColor.black.withAlphaComponent(0.43).cgColor)
        context.addRect(bounds)
        if let selection { context.addRect(selection) }
        context.fillPath(using: .evenOdd)

        guard let selection, !selection.isEmpty else {
            drawBadge(
                String(localized: "Drag to select an area  ·  Esc to cancel"),
                centeredAt: bounds.midX, y: 26)
            return
        }

        context.saveGState()
        context.clip(to: selection)
        for annotation in annotations { annotation.draw(in: context) }
        preview?.draw(in: context)
        context.restoreGState()

        drawSelectionFrame(selection, in: context)

        let pixels = snapshot.pixelRect(for: selection)
        if !pixels.isEmpty, selection.minY >= 31 {
            drawBadge(
                "\(Int(pixels.width)) × \(Int(pixels.height))", centeredAt: selection.midX,
                y: selection.minY - 30, monospacedDigits: true)
        }
    }

    private func drawSelectionFrame(_ rect: CGRect, in context: CGContext) {
        let arm = min(10, rect.width / 3, rect.height / 3)
        let corners = CGMutablePath()
        for (originX, stepX) in [(rect.minX, arm), (rect.maxX, -arm)] {
            for (originY, stepY) in [(rect.minY, arm), (rect.maxY, -arm)] {
                corners.move(to: CGPoint(x: originX + stepX, y: originY))
                corners.addLine(to: CGPoint(x: originX, y: originY))
                corners.addLine(to: CGPoint(x: originX, y: originY + stepY))
            }
        }

        let cornerEmphasis = min(2, arm / 4)
        let lineWidth: CGFloat = 1.5
        let strokes: [(NSColor, CGFloat)] = [
            (NSColor.black.withAlphaComponent(0.72), 3),
            (CapturePalette.frame, lineWidth)
        ]
        for (color, width) in strokes {
            context.setStrokeColor(color.cgColor)
            context.stroke(rect, width: width)
            context.addPath(corners)
            context.setLineWidth(width + cornerEmphasis)
            context.strokePath()
        }

        guard !highlightedEdges.isEmpty else { return }
        let topLeft = CGPoint(x: rect.minX, y: rect.minY)
        let topRight = CGPoint(x: rect.maxX, y: rect.minY)
        let bottomLeft = CGPoint(x: rect.minX, y: rect.maxY)
        let bottomRight = CGPoint(x: rect.maxX, y: rect.maxY)
        context.setStrokeColor(CapturePalette.activeFrame.cgColor)
        func highlight(_ edge: ResizeEdges, from start: CGPoint, to end: CGPoint) {
            guard highlightedEdges.contains(edge) else { return }
            let armOffset = CGVector(dx: start.x == end.x ? 0 : arm, dy: start.y == end.y ? 0 : arm)
            context.setLineWidth(lineWidth)
            context.strokeLineSegments(between: [start, end])
            context.setLineWidth(lineWidth + cornerEmphasis)
            context.strokeLineSegments(between: [
                start, CGPoint(x: start.x + armOffset.dx, y: start.y + armOffset.dy),
                end, CGPoint(x: end.x - armOffset.dx, y: end.y - armOffset.dy)
            ])
        }
        highlight(.left, from: topLeft, to: bottomLeft)
        highlight(.right, from: topRight, to: bottomRight)
        highlight(.top, from: topLeft, to: topRight)
        highlight(.bottom, from: bottomLeft, to: bottomRight)
    }

    private func drawBadge(
        _ title: String, centeredAt center: CGFloat, y top: CGFloat, monospacedDigits: Bool = false
    ) {
        let font: NSFont =
            monospacedDigits
            ? .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            : .systemFont(ofSize: 12, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor.white
        ]
        let size = title.size(withAttributes: attributes)
        let width = ceil(size.width) + 18
        let left = max(8, min(center - width / 2, bounds.maxX - width - 8))
        let rect = CGRect(x: left, y: top, width: width, height: 23)
        CapturePalette.surface.withAlphaComponent(0.96).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
        title.draw(
            at: CGPoint(x: left + 9, y: top + (rect.height - size.height) / 2),
            withAttributes: attributes)
    }
}
