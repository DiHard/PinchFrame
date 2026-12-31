import AppKit

/// The selected area and the gesture that moves or resizes it.
@MainActor
struct AreaSelection {
    private(set) var rect: CGRect?
    private var gesture: SelectionGesture?
    private var pinchStart: CGRect?
    private var scrollGesture: ScrollResizeGesture?
    private var scrollGrip: ScrollGrip?

    /// A mouse gesture is under way.
    var isGrabbed: Bool { gesture != nil }

    /// The drag that draws a new area has not ended yet.
    var isIncomplete: Bool {
        if case .select = gesture { return true }
        return false
    }

    mutating func start(at anchor: CGPoint) {
        gesture = .select(anchor: anchor)
        rect = CGRect(origin: anchor, size: .zero)
    }

    /// Returns false when there is nothing to grab near the point.
    mutating func grab(at point: CGPoint) -> Bool {
        guard let rect, let edges = ResizeEdges.at(point, in: rect) else { return false }
        gesture =
            edges.isEmpty
            ? .move(rect: rect, anchor: point)
            : .resize(rect: rect, anchor: point, edges: edges)
        return true
    }

    mutating func drag(to point: CGPoint, in bounds: CGRect) {
        if let gesture { rect = gesture.selection(at: point, in: bounds) }
    }

    mutating func drop(at point: CGPoint, in bounds: CGRect) {
        guard isGrabbed else { return }
        // An ordinary click near the border is enough to grab it. Only motion resizes it.
        if isIncomplete { drag(to: point, in: bounds) }
        gesture = nil
        if let rect, rect.width < 1 || rect.height < 1 { self.rect = nil }
    }
}

// Two fingers on the trackpad.
extension AreaSelection {
    mutating func pinch(by magnification: CGFloat, phase: NSEvent.Phase, in bounds: CGRect) {
        guard let rect else { return }
        let initial = phase.contains(.began) ? rect : pinchStart ?? rect
        pinchStart = phase.isEmpty || phase.contains(.ended) ? nil : initial
        scrollGesture = nil

        guard magnification != 0 else { return }
        let scale = rect.width / initial.width + magnification
        self.rect = initial.scaledAboutCenter(by: scale, in: bounds)
    }

    mutating func endPinch() { pinchStart = nil }

    mutating func scroll(
        by delta: CGVector, at point: CGPoint, phase: NSEvent.Phase, in bounds: CGRect
    ) {
        guard let rect, phase.isDisjoint(with: [.mayBegin, .ended, .cancelled]) else {
            scrollGesture = nil
            return
        }
        if phase.isEmpty || phase.contains(.began) {
            scrollGesture = nil
            if bounds.contains(point) {
                let grip = ScrollGrip(at: point, in: rect, after: scrollGrip)
                scrollGrip = grip
                scrollGesture = ScrollResizeGesture(edges: grip.edges)
            }
        }

        let resized = scrollGesture?.resize(rect, by: delta, in: bounds)
        if phase.isEmpty { scrollGesture = nil }
        if let resized, resized != rect {
            pinchStart = nil
            self.rect = resized
        }
    }

    mutating func endScroll() { scrollGesture = nil }

    /// Once the pointer has moved away, coming back does not return the old sides.
    mutating func pointerMoved(to point: CGPoint) {
        if let scrollGrip, !scrollGrip.holds(at: point) { self.scrollGrip = nil }
    }
}

// The arrow keys.
extension AreaSelection {
    mutating func move(by offset: CGVector, in bounds: CGRect) {
        guard let rect else { return }
        pinchStart = nil
        let move = SelectionGesture.move(rect: rect, anchor: .zero)
        self.rect = move.selection(at: CGPoint(x: offset.dx, y: offset.dy), in: bounds)
    }
}

// What the pointer and the highlighted sides tell about a gesture.
extension AreaSelection {
    /// The sides that a gesture is moving now.
    var movingEdges: ResizeEdges? {
        if case .resize(_, _, let edges) = gesture { return edges.singleSide ?? [] }
        return scrollGesture?.edges
    }

    /// The sides that a scroll at this point would move.
    func scrollEdges(at point: CGPoint) -> ResizeEdges {
        guard let rect, pinchStart == nil else { return [] }
        return ScrollGrip(at: point, in: rect, after: scrollGrip).edges
    }

    func cursor(at point: CGPoint) -> NSCursor {
        switch gesture {
        case .select: return .arrow
        case .move: return .closedHand
        case .resize(_, _, let edges): return Self.cursor(for: edges)
        case nil:
            guard let rect, let edges = ResizeEdges.at(point, in: rect) else { return .arrow }
            return Self.cursor(for: edges)
        }
    }

    private static func cursor(for edges: ResizeEdges) -> NSCursor {
        let position: NSCursor.FrameResizePosition
        switch edges {
        case [.top, .left]: position = .topLeft
        case [.top, .right]: position = .topRight
        case [.bottom, .left]: position = .bottomLeft
        case [.bottom, .right]: position = .bottomRight
        case .top: position = .top
        case .bottom: position = .bottom
        case .left: position = .left
        case .right: position = .right
        default: return .openHand
        }
        return .frameResize(position: position, directions: .all)
    }
}
