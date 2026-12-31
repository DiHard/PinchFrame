import AppKit
import Carbon.HIToolbox
import Testing

// AppKit has no public initializer for the phases of a pinch or a precise scroll.
private final class GestureEvent: NSEvent {
    var position = CGPoint.zero
    var gesturePhase: NSEvent.Phase = []
    var momentum: NSEvent.Phase = []
    var inverted = true
    var precise = true
    var zoom: CGFloat = 0
    var movement = CGVector.zero

    override var locationInWindow: NSPoint { position }
    override var phase: NSEvent.Phase { gesturePhase }
    override var momentumPhase: NSEvent.Phase { momentum }
    override var isDirectionInvertedFromDevice: Bool { inverted }
    override var magnification: CGFloat { zoom }
    override var hasPreciseScrollingDeltas: Bool { precise }
    override var scrollingDeltaX: CGFloat { movement.dx }
    override var scrollingDeltaY: CGFloat { movement.dy }
}

@MainActor @Test(arguments: [true, false])
func scrollKeepsStartingEdgesAndHonorsNaturalDirection(inverted: Bool) throws {
    let displays = try TwoDisplays {}
    defer { displays.session.close(restoreFocus: false) }
    let view = try #require(displays.right.contentView as? CaptureView)
    try select(in: view)
    let event = GestureEvent()
    let sign: CGFloat = inverted ? 1 : -1
    event.inverted = inverted
    event.position = view.convert(CGPoint(x: 35, y: 24), to: nil)
    event.gesturePhase = .began
    event.movement = CGVector(dx: 4 * sign, dy: 3 * sign)
    view.scrollWheel(with: event)
    try expectPNG(in: view, width: 48, height: 32)

    event.position = view.convert(CGPoint(x: 2, y: 2), to: nil)
    event.gesturePhase = .changed
    event.movement = CGVector(dx: 2 * sign, dy: 2 * sign)
    view.scrollWheel(with: event)
    try expectPNG(in: view, width: 52, height: 36)

    event.gesturePhase = .ended
    view.scrollWheel(with: event)
    event.gesturePhase = .changed
    view.scrollWheel(with: event)
    try expectPNG(in: view, width: 52, height: 36)
    event.gesturePhase = .began
    view.scrollWheel(with: event)
    try expectPNG(in: view, width: 48, height: 32)
}

@MainActor @Test func scrollKeepsTheSameSidesUntilThePointerMoves() throws {
    let displays = try TwoDisplays {}
    defer { displays.session.close(restoreFocus: false) }
    let view = try #require(displays.right.contentView as? CaptureView)
    try select(in: view)
    func swipe(at point: CGPoint, by movement: CGVector) {
        let event = GestureEvent()
        event.position = view.convert(point, to: nil)
        event.gesturePhase = .began
        event.movement = movement
        view.scrollWheel(with: event)
        event.gesturePhase = .ended
        view.scrollWheel(with: event)
    }
    func highlighted(column: Int) throws -> Bool {
        let image = try render(in: view.bounds) { view.draw(view.bounds) }
        let color = try #require(image.colorAt(x: column, y: 9)?.usingColorSpace(.sRGB))
        return color.redComponent > color.blueComponent
    }

    // The area grows up and to the left, so its middle passes under the pointer.
    swipe(at: CGPoint(x: 14, y: 10), by: CGVector(dx: -4, dy: -3))
    try expectPNG(in: view, width: 48, height: 32)
    #expect(try highlighted(column: 1))
    #expect(try !highlighted(column: 25))
    // Every touch may nudge the pointer. Small nudges must not add up to a move.
    swipe(at: CGPoint(x: 17, y: 13), by: CGVector(dx: -1, dy: -1))
    try expectPNG(in: view, width: 50, height: 34)
    swipe(at: CGPoint(x: 22, y: 18), by: CGVector(dx: 2, dy: 2))
    try expectPNG(in: view, width: 46, height: 30)

    // After a real move the old sides do not return, even at the same place.
    view.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: 36, y: 26), in: view))
    #expect(try highlighted(column: 25))
    swipe(at: CGPoint(x: 22, y: 18), by: CGVector(dx: 2, dy: 2))
    try expectPNG(in: view, width: 50, height: 34)
}

@MainActor @Test func scrollIgnoresMomentumAndCancelledGestures() throws {
    let displays = try TwoDisplays {}
    defer { displays.session.close(restoreFocus: false) }
    let view = try #require(displays.right.contentView as? CaptureView)
    let event = GestureEvent()
    event.position = view.convert(CGPoint(x: 35, y: 24), to: nil)
    event.movement = CGVector(dx: 4, dy: 0)
    view.scrollWheel(with: event)
    #expect(throws: CaptureError.invalidSelection) { try view.png() }
    try select(in: view)
    event.precise = false
    view.scrollWheel(with: event)
    event.precise = true
    event.momentum = .changed
    view.scrollWheel(with: event)
    event.momentum = []
    event.gesturePhase = .cancelled
    view.scrollWheel(with: event)
    try expectPNG(in: view, width: 40, height: 26)
    event.gesturePhase = []
    view.scrollWheel(with: event)
    try expectPNG(in: view, width: 48, height: 26)
}

@MainActor @Test func pinchAccumulatesUntilTheNextGesture() throws {
    let displays = try TwoDisplays {}
    defer { displays.session.close(restoreFocus: false) }
    let view = try #require(displays.right.contentView as? CaptureView)
    try select(in: view)
    let event = GestureEvent()
    event.position = view.convert(CGPoint(x: 15, y: 10), to: nil)
    event.gesturePhase = .began
    event.zoom = 0.25
    view.magnify(with: event)
    try expectPNG(in: view, width: 50, height: 34)
    event.gesturePhase = .changed
    view.magnify(with: event)
    try expectPNG(in: view, width: 60, height: 40)
    event.gesturePhase = .ended
    event.zoom = 0
    view.magnify(with: event)
    event.gesturePhase = .began
    event.zoom = -0.5
    view.magnify(with: event)
    try expectPNG(in: view, width: 30, height: 20)
    event.gesturePhase = .cancelled
    view.magnify(with: event)
    try expectPNG(in: view, width: 30, height: 20)
}

@MainActor @Test func pinchGoesOnFromWhereAnArrowKeyMovedTheArea() throws {
    let displays = try TwoDisplays {}
    defer { displays.session.close(restoreFocus: false) }
    let view = try #require(displays.right.contentView as? CaptureView)
    try select(in: view)
    let event = GestureEvent()
    event.gesturePhase = .began
    event.zoom = 0.25
    view.magnify(with: event)
    #expect(view.handleKey(try arrow(kVK_RightArrow, .shift, in: displays.right)))
    event.gesturePhase = .changed
    event.zoom = -0.25
    view.magnify(with: event)
    #expect(try view.videoRegion().configuration.sourceRect.midX == 25)
}
