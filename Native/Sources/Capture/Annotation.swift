import AppKit
import CoreText

enum CaptureTool: CaseIterable {
    case selection, arrow, line, rectangle, marker, text

    var title: String {
        switch self {
        case .selection: String(localized: "Selection")
        case .arrow: String(localized: "Arrow")
        case .line: String(localized: "Line")
        case .rectangle: String(localized: "Rectangle")
        case .marker: String(localized: "Highlighter")
        case .text: String(localized: "Text")
        }
    }

    var symbol: String {
        switch self {
        case .selection: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .marker: "highlighter"
        case .text: "textformat"
        }
    }
}

enum InkColor: CaseIterable {
    case red, orange, yellow, green, blue, white, black

    var title: String {
        switch self {
        case .red: String(localized: "Red")
        case .orange: String(localized: "Orange")
        case .yellow: String(localized: "Yellow")
        case .green: String(localized: "Green")
        case .blue: String(localized: "Blue")
        case .white: String(localized: "White")
        case .black: String(localized: "Black")
        }
    }

    var value: NSColor {
        switch self {
        case .red: NSColor(srgbRed: 0.94, green: 0.21, blue: 0.27, alpha: 1)
        case .orange: NSColor(srgbRed: 1, green: 0.48, blue: 0.14, alpha: 1)
        case .yellow: NSColor(srgbRed: 1, green: 0.85, blue: 0.2, alpha: 1)
        case .green: NSColor(srgbRed: 0.13, green: 0.75, blue: 0.47, alpha: 1)
        case .blue: NSColor(srgbRed: 0.15, green: 0.51, blue: 1, alpha: 1)
        case .white: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        case .black: NSColor(srgbRed: 0.08, green: 0.08, blue: 0.1, alpha: 1)
        }
    }
}

struct Annotation {
    enum Shape {
        case arrow(CGPoint, CGPoint)
        case line(CGPoint, CGPoint)
        case rectangle(CGRect)
        case marker([CGPoint])
        case text(String, CGPoint)
    }

    let shape: Shape
    let ink: InkColor

    func draw(in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(ink.value.cgColor)
        context.setLineWidth(2.5)
        context.setLineJoin(.round)
        context.setLineCap(.round)

        switch shape {
        case .arrow(let start, let end):
            drawArrow(from: start, to: end, in: context)
        case .line(let start, let end):
            context.move(to: start)
            context.addLine(to: end)
            context.strokePath()
        case .rectangle(let rect):
            context.stroke(rect)
        case .marker(let points):
            guard let first = points.first else { return }
            let color = ink.value.withAlphaComponent(0.42).cgColor
            if points.count == 1 {
                context.setFillColor(color)
                context.fillEllipse(
                    in: CGRect(x: first.x - 6, y: first.y - 6, width: 12, height: 12))
            } else {
                context.setStrokeColor(color)
                context.setLineWidth(12)
                context.addLines(between: points)
                context.strokePath()
            }
        case .text(let text, let origin):
            let string = NSAttributedString(
                string: text,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 18, weight: .semibold),
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink.value
                        .cgColor
                ])
            let line = CTLineCreateWithAttributedString(string)
            var ascent: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, nil, nil)
            context.translateBy(x: origin.x, y: origin.y + ascent)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(line, context)
        }
    }

    private func drawArrow(from start: CGPoint, to end: CGPoint, in context: CGContext) {
        let deltaX = end.x - start.x
        let deltaY = end.y - start.y
        let length = hypot(deltaX, deltaY)
        guard length > 0 else { return }
        let head = min(12, length * 0.45)
        let unitX = deltaX / length
        let unitY = deltaY / length
        let base = CGPoint(x: end.x - unitX * head, y: end.y - unitY * head)
        context.move(to: start)
        context.addLine(to: end)
        context.move(to: CGPoint(x: base.x - unitY * head * 0.55, y: base.y + unitX * head * 0.55))
        context.addLine(to: end)
        context.addLine(
            to: CGPoint(x: base.x + unitY * head * 0.55, y: base.y - unitX * head * 0.55))
        context.strokePath()
    }
}

struct DrawingGesture {
    let tool: CaptureTool
    let start: CGPoint
    private var end: CGPoint
    private var points: [CGPoint] = []

    init(tool: CaptureTool, start: CGPoint) {
        self.tool = tool
        self.start = start
        end = start
        if tool == .marker { points.append(start) }
    }

    mutating func drag(to point: CGPoint) {
        end = point
        if tool == .marker, points.last != point { points.append(point) }
    }

    func annotation(ink: InkColor) -> Annotation? {
        if tool == .marker { return Annotation(shape: .marker(points), ink: ink) }
        guard start != end else { return nil }
        let shape: Annotation.Shape
        switch tool {
        case .arrow: shape = .arrow(start, end)
        case .line: shape = .line(start, end)
        case .rectangle:
            shape = .rectangle(
                CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)
                    .standardized)
        default: return nil
        }
        return Annotation(shape: shape, ink: ink)
    }
}
