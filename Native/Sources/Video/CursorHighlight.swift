import AppKit

@MainActor
final class CursorGlowView: NSView {
    var pressed = false {
        didSet {
            if oldValue != pressed { needsDisplay = true }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(bounds.width, bounds.height) / 2
        let space = CGColorSpaceCreateDeviceRGB()
        let colors: [CGColor] =
            pressed
            ? [
                NSColor(srgbRed: 1, green: 0.84, blue: 0.12, alpha: 0.62).cgColor,
                NSColor(srgbRed: 1, green: 0.78, blue: 0.08, alpha: 0.38).cgColor,
                NSColor(srgbRed: 1, green: 0.74, blue: 0.04, alpha: 0.12).cgColor,
                NSColor(srgbRed: 1, green: 0.74, blue: 0.04, alpha: 0).cgColor
            ]
            : [
                NSColor(srgbRed: 1, green: 0.88, blue: 0.2, alpha: 0.48).cgColor,
                NSColor(srgbRed: 1, green: 0.84, blue: 0.14, alpha: 0.3).cgColor,
                NSColor(srgbRed: 1, green: 0.8, blue: 0.08, alpha: 0.09).cgColor,
                NSColor(srgbRed: 1, green: 0.8, blue: 0.08, alpha: 0).cgColor
            ]
        let locations: [CGFloat] = [0, 0.45, 0.78, 1]
        let gradient = CGGradient(
            colorsSpace: space, colors: colors as CFArray, locations: locations)
        if let gradient {
            context.drawRadialGradient(
                gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius,
                options: [])
        }
        guard pressed else { return }
        let ring = CGRect(x: center.x - 14, y: center.y - 14, width: 28, height: 28)
        context.setStrokeColor(NSColor(srgbRed: 1, green: 0.72, blue: 0, alpha: 0.75).cgColor)
        context.setLineWidth(1.5)
        context.strokeEllipse(in: ring)
    }
}

@MainActor
final class CursorHighlight: NSObject {
    static let diameter: CGFloat = 56
    let panel: VideoPanel
    let glow: CursorGlowView
    private let pointerLocation: () -> CGPoint
    private let pressedMouseButtons: () -> Int
    private var timer: Timer?
    private var lastOrigin: CGPoint?

    init(pointerLocation: @escaping () -> CGPoint, pressedMouseButtons: @escaping () -> Int) {
        self.pointerLocation = pointerLocation
        self.pressedMouseButtons = pressedMouseButtons
        let size = CGSize(width: Self.diameter, height: Self.diameter)
        panel = VideoPanel(frame: CGRect(origin: .zero, size: size))
        glow = CursorGlowView(frame: CGRect(origin: .zero, size: size))
        super.init()
        panel.title = String(localized: "Pointer Highlight — PinchFrame")
        panel.isFloatingPanel = true
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.sharingType = .readOnly
        // Stay above normal and floating windows while remaining in the standard floating tier
        // that ScreenCaptureKit includes via SCContentFilter.exceptingWindows.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.contentView = glow
    }

    var windowID: CGWindowID? {
        panel.windowNumber > 0 ? CGWindowID(panel.windowNumber) : nil
    }

    func show() {
        refresh()
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        timer?.invalidate()
        let tracking = Timer(
            timeInterval: 1.0 / 60.0, target: self, selector: #selector(refresh), userInfo: nil,
            repeats: true)
        RunLoop.main.add(tracking, forMode: .common)
        timer = tracking
    }

    @objc func refresh() {
        let point = pointerLocation()
        let radius = Self.diameter / 2
        let origin = CGPoint(x: point.x - radius, y: point.y - radius)
        if lastOrigin != origin {
            lastOrigin = origin
            panel.setFrameOrigin(origin)
        }
        glow.pressed = pressedMouseButtons() != 0
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
    }
}
