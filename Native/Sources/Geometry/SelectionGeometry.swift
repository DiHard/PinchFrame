import CoreGraphics

struct ResizeEdges: OptionSet {
    let rawValue: Int

    static let left = Self(rawValue: 1 << 0)
    static let right = Self(rawValue: 1 << 1)
    static let top = Self(rawValue: 1 << 2)
    static let bottom = Self(rawValue: 1 << 3)

    var singleSide: Self? {
        switch self {
        case .left, .right, .top, .bottom: self
        default: nil
        }
    }

    static func at(_ point: CGPoint, in rect: CGRect) -> Self? {
        let reach: CGFloat = 15
        guard rect.width > 0, rect.height > 0,
            rect.insetBy(dx: -reach, dy: -reach).contains(point)
        else { return nil }

        // Reserve the middle third for moving even in a tiny selection.
        let insetX = min(reach, rect.width / 3)
        let insetY = min(reach, rect.height / 3)
        var edges = Self()
        if point.x < rect.minX + insetX { edges.insert(.left) }
        if point.x >= rect.maxX - insetX { edges.insert(.right) }
        if point.y < rect.minY + insetY { edges.insert(.top) }
        if point.y >= rect.maxY - insetY { edges.insert(.bottom) }
        return edges
    }

    static func scrollEdges(at point: CGPoint, in rect: CGRect) -> Self {
        let horizontal: Self = point.x < rect.midX ? .left : .right
        let vertical: Self = point.y < rect.midY ? .top : .bottom
        return [horizontal, vertical]
    }

    func moving(_ rect: CGRect, by delta: CGVector, in bounds: CGRect) -> CGRect {
        let anchor = CGPoint(
            x: contains(.left) ? rect.minX : rect.maxX,
            y: contains(.top) ? rect.minY : rect.maxY)
        let gesture = SelectionGesture.resize(rect: rect, anchor: anchor, edges: self)
        let point = CGPoint(x: anchor.x + delta.dx, y: anchor.y + delta.dy)
        return gesture.selection(at: point, in: bounds)
    }
}

/// The sides that two fingers move. Resizing shifts the middle of the area and can leave
/// a still pointer in another zone, so new sides are picked only after the pointer moves.
struct ScrollGrip {
    let edges: ResizeEdges
    private let pointer: CGPoint

    init(at point: CGPoint, in rect: CGRect, after previous: Self?) {
        if let previous, previous.holds(at: point) {
            edges = previous.edges
        } else {
            edges = .scrollEdges(at: point, in: rect)
        }
        pointer = point
    }

    func holds(at point: CGPoint) -> Bool {
        // Fingers nudge the pointer as they land or lift. A deliberate move is longer.
        let nudge: CGFloat = 10
        return hypot(point.x - pointer.x, point.y - pointer.y) <= nudge
    }
}

struct ScrollResizeGesture {
    let edges: ResizeEdges
    private var recentMovement = CGVector.zero

    init(edges: ResizeEdges) { self.edges = edges }

    mutating func resize(_ rect: CGRect, by delta: CGVector, in bounds: CGRect) -> CGRect {
        let horizontal = abs(delta.dx)
        let vertical = abs(delta.dy)
        // Keep a short history so a stray perpendicular delta cannot steer a straight gesture.
        let previousWeight: CGFloat = 0.75
        recentMovement.dx = recentMovement.dx * previousWeight + horizontal
        recentMovement.dy = recentMovement.dy * previousWeight + vertical

        let diagonalRatio: CGFloat = 0.5
        let movesHorizontally =
            horizontal >= vertical * diagonalRatio
            && recentMovement.dx >= recentMovement.dy * diagonalRatio
        let movesVertically =
            vertical >= horizontal * diagonalRatio
            && recentMovement.dy >= recentMovement.dx * diagonalRatio
        let movement = CGVector(
            dx: movesHorizontally ? delta.dx : 0,
            dy: movesVertically ? delta.dy : 0)
        return edges.moving(rect, by: movement, in: bounds)
    }
}

enum SelectionGesture {
    case select(anchor: CGPoint)
    case move(rect: CGRect, anchor: CGPoint)
    case resize(rect: CGRect, anchor: CGPoint, edges: ResizeEdges)

    func selection(at point: CGPoint, in bounds: CGRect) -> CGRect {
        switch self {
        case .select(let anchor):
            let end = point.clamped(to: bounds)
            return CGRect(
                x: anchor.x, y: anchor.y, width: end.x - anchor.x, height: end.y - anchor.y
            ).standardized
        case .move(let rect, let anchor):
            let originX = min(
                max(rect.minX + point.x - anchor.x, bounds.minX), bounds.maxX - rect.width)
            let originY = min(
                max(rect.minY + point.y - anchor.y, bounds.minY), bounds.maxY - rect.height)
            return CGRect(origin: CGPoint(x: originX, y: originY), size: rect.size)
        case .resize(let rect, let anchor, let edges):
            var left = rect.minX
            var right = rect.maxX
            var top = rect.minY
            var bottom = rect.maxY
            let offsetX = point.x > bounds.minX && point.x < bounds.maxX ? point.x - anchor.x : nil
            let offsetY = point.y > bounds.minY && point.y < bounds.maxY ? point.y - anchor.y : nil

            if edges.contains(.left) {
                left = min(max(offsetX.map { left + $0 } ?? point.x, bounds.minX), right - 1)
            }
            if edges.contains(.right) {
                right = max(min(offsetX.map { right + $0 } ?? point.x, bounds.maxX), left + 1)
            }
            if edges.contains(.top) {
                top = min(max(offsetY.map { top + $0 } ?? point.y, bounds.minY), bottom - 1)
            }
            if edges.contains(.bottom) {
                bottom = max(min(offsetY.map { bottom + $0 } ?? point.y, bounds.maxY), top + 1)
            }
            return CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }
    }
}

extension CGPoint {
    func clamped(to rect: CGRect) -> Self {
        Self(x: min(max(x, rect.minX), rect.maxX), y: min(max(y, rect.minY), rect.maxY))
    }
}

extension CGRect {
    func scaledAboutCenter(by factor: CGFloat, in bounds: CGRect) -> CGRect {
        let availableWidth = 2 * min(midX - bounds.minX, bounds.maxX - midX)
        let availableHeight = 2 * min(midY - bounds.minY, bounds.maxY - midY)
        let maximumScale = min(availableWidth / width, availableHeight / height)
        let minimumScale = 1 / min(width, height)
        let scale = min(max(factor, minimumScale), maximumScale)
        guard scale != 1 else { return self }

        let scaledWidth = width * scale
        let scaledHeight = height * scale
        return CGRect(
            x: midX - scaledWidth / 2, y: midY - scaledHeight / 2,
            width: scaledWidth, height: scaledHeight)
    }
}

struct DisplayGeometry {
    let points: CGSize
    let pixels: CGSize

    var scaleX: CGFloat { pixels.width / points.width }
    var scaleY: CGFloat { pixels.height / points.height }

    // The preview, PNG and video must agree even when a selection ends between pixels.
    func pixelRect(for selection: CGRect) -> CGRect {
        CGRect(
            x: selection.minX * scaleX, y: selection.minY * scaleY,
            width: selection.width * scaleX, height: selection.height * scaleY
        )
        .integral.intersection(CGRect(origin: .zero, size: pixels))
    }

    static func videoSize(for pixels: CGSize) -> CGSize {
        // Keep H.264 output within a 4K frame in either orientation. Only scale the
        // output to even dimensions for 4:2:0, never widen the captured rectangle.
        let scale = min(
            1, 3840 / max(pixels.width, pixels.height), 2160 / min(pixels.width, pixels.height))
        func even(_ value: CGFloat) -> CGFloat { floor(value * scale / 2) * 2 }
        return CGSize(width: even(pixels.width), height: even(pixels.height))
    }
}
