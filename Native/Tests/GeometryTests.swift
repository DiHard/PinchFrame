import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Testing

@Test func fractionalCropIncludesBorderPixels() throws {
    let display = try sampleDisplay()
    let selection = CGRect(x: -0.5, y: 2.25, width: 8.75, height: 40)
    #expect(display.pixelRect(for: selection) == CGRect(x: 0, y: 4, width: 17, height: 56))
}

@Test func invalidCropCanBeRetried() throws {
    let display = try sampleDisplay()
    for rect in [CGRect.zero, CGRect(x: 42, y: 31, width: 1, height: 1)] {
        #expect(throws: CaptureError.invalidSelection) {
            try display.png(for: rect, annotations: [])
        }
    }
    let area = CGRect(origin: .zero, size: display.frame.size)
    let png = try display.png(for: area, annotations: [])
    #expect(png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
}

@MainActor @Test func applicationSwitchLifecycle() {
    let center = NotificationCenter()
    let current = NSRunningApplication.current
    let name = NSWorkspace.didActivateApplicationNotification
    let userInfo = [NSWorkspace.applicationUserInfoKey: current]
    var changes = 0
    let own = ActivationMonitor(center: center, ownProcess: current.processIdentifier) {
        changes += 1
    }
    center.post(name: name, object: nil, userInfo: userInfo)
    #expect(changes == 0)
    own.stop()

    // A hostless test runner can itself have NSRunningApplication's unknown PID (-1).
    let foreignID = current.processIdentifier &+ 1
    let other = ActivationMonitor(center: center, ownProcess: foreignID) { changes += 1 }
    center.post(name: name, object: nil)
    #expect(changes == 0)
    center.post(name: name, object: nil, userInfo: userInfo)
    #expect(changes == 1)
    other.stop()
    center.post(name: name, object: nil, userInfo: userInfo)
    #expect(changes == 1)
}

@MainActor @Test(arguments: [false, true])
func closesPanelsOnce(escape: Bool) throws {
    var closures = 0
    let displays = try TwoDisplays { closures += 1 }
    let session = displays.session
    defer { session.close(restoreFocus: false) }
    let panels = [displays.left, displays.right]
    for panel in panels {
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.animationBehavior == .none)
    }
    let selected = displays.right
    #expect(selected.firstResponder === selected.contentView)
    if escape {
        let view = try #require(selected.contentView as? CaptureView)
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: selected.windowNumber, context: nil, characters: "\u{1B}",
                charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: UInt16(kVK_Escape)
            ))
        #expect(view.handleKey(event))
    } else {
        session.cancelIfInactive()
    }
    #expect(closures == 1)
    #expect(panels.allSatisfy { !$0.isVisible })
    session.present()
    session.close(restoreFocus: false)
    #expect(closures == 1)
    #expect(panels.allSatisfy { !$0.isVisible })
}

@MainActor @Test func switchingDisplaysClearsPreviousSelection() throws {
    let displays = try TwoDisplays {}
    defer { displays.session.close(restoreFocus: false) }
    let right = try #require(displays.right.contentView as? CaptureView)
    let left = try #require(displays.left.contentView as? CaptureView)

    try select(in: right)
    try expectPNG(in: right, width: 40, height: 26)
    #expect(throws: CaptureError.invalidSelection) { try left.png() }
    try select(in: left)
    try expectPNG(in: left, width: 40, height: 26)
    #expect(throws: CaptureError.invalidSelection) { try right.png() }
}

// Keep counterexamples reproducible across Swift versions and CI runs.
private struct Samples {
    var state: UInt64

    mutating func value(below limit: Int) -> CGFloat {
        // Numerical Recipes LCG, using high bits to avoid the short period of the low bits.
        state = state &* 1_664_525 &+ 1_013_904_223
        return CGFloat((state >> 16) % UInt64(limit))
    }
}

@Test(arguments: [1, 42, 12_122_026])
func dragAndResizeStayWithinDisplay(seed: UInt64) {
    var samples = Samples(state: seed)
    let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
    let edges: ResizeEdges = [.left, .bottom]
    for _ in 0..<64 {
        let start = CGPoint(x: samples.value(below: 640), y: samples.value(below: 480))
        let rect = CGRect(
            origin: start,
            size: CGSize(
                width: samples.value(below: 159) + 1, height: samples.value(below: 119) + 1)
        )
        let delta = CGVector(
            dx: samples.value(below: 1601) - 800, dy: samples.value(below: 1201) - 600)
        let point = CGPoint(x: start.x + delta.dx, y: start.y + delta.dy)
        let moved = SelectionGesture.move(rect: rect, anchor: start).selection(
            at: point, in: bounds)
        #expect(bounds.contains(moved))
        #expect(moved.size == rect.size)

        let resized = edges.moving(rect, by: delta, in: bounds)
        #expect(bounds.contains(resized))
        #expect(resized.maxX == rect.maxX && resized.minY == rect.minY)
        #expect(resized.minX == min(max(0, rect.minX + delta.dx), rect.maxX - 1))
        #expect(resized.maxY == max(min(bounds.maxY, rect.maxY + delta.dy), rect.minY + 1))
    }
}

@Test(arguments: [1, 2, 3])
func exportedPixelsMatchOutwardRounding(scale: Int) {
    var samples = Samples(state: UInt64(scale))
    let points = CGSize(width: 128, height: 96)
    let pixels = CGSize(width: 128 * scale, height: 96 * scale)
    let geometry = DisplayGeometry(points: points, pixels: pixels)
    for _ in 0..<64 {
        let rect = CGRect(
            x: samples.value(below: 480) / 4, y: samples.value(below: 360) / 4,
            width: samples.value(below: 512) / 4 + 0.25,
            height: samples.value(below: 384) / 4 + 0.25
        )
        let crop = geometry.pixelRect(for: rect)
        let factor = CGFloat(scale)
        #expect(crop.minX == floor(rect.minX * factor))
        #expect(crop.minY == floor(rect.minY * factor))
        #expect(crop.maxX == min(pixels.width, ceil(rect.maxX * factor)))
        #expect(crop.maxY == min(pixels.height, ceil(rect.maxY * factor)))
    }
}

@Test func draggingFromOutsideReachesTopOfDisplay() {
    let bounds = CGRect(x: 0, y: 0, width: 600, height: 400)
    let area = CGRect(x: 80, y: 100, width: 120, height: 60)
    let gesture = SelectionGesture.resize(
        rect: area, anchor: CGPoint(x: 140, y: 90), edges: .top)
    let result = gesture.selection(at: CGPoint(x: 140, y: 0), in: bounds)
    #expect(result == CGRect(x: 80, y: 0, width: 120, height: 160))
}

@Test func scrollingBottomUpNearTopUsesBottomAnchor() {
    let bounds = CGRect(x: 0, y: 0, width: 600, height: 400)
    let area = CGRect(x: 80, y: 10, width: 120, height: 60)
    let result = ResizeEdges.bottom.moving(area, by: CGVector(dx: 0, dy: -20), in: bounds)
    #expect(result == CGRect(x: 80, y: 10, width: 120, height: 40))
}
