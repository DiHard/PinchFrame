import AVKit
import AppKit

class VideoPanel: ShortcutPanel {
    init(frame: CGRect) {
        super.init(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        animationBehavior = .none
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        level = .floating
        appearance = NSAppearance(named: .darkAqua)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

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

@MainActor
final class RecordingIndicator: NSObject {
    private let outline: NSPanel
    private let controls: NSPanel
    let cursorHighlight: CursorHighlight
    let microphoneIcon = NSImageView()
    let time = NSTextField(labelWithString: String(localized: "Preparing…"))
    let button = NSButton()
    private let onStop: () -> Void
    private var timer: Timer?
    private var start: ContinuousClock.Instant?

    init(
        frame: CGRect, microphone: Bool,
        pointerLocation: @escaping () -> CGPoint,
        pressedMouseButtons: @escaping () -> Int,
        onStop: @escaping () -> Void
    ) {
        self.onStop = onStop
        outline = VideoPanel(frame: frame.insetBy(dx: -2, dy: -2))
        controls = VideoPanel(frame: Self.controlsFrame(for: frame))
        cursorHighlight = CursorHighlight(
            pointerLocation: pointerLocation, pressedMouseButtons: pressedMouseButtons)
        super.init()
        configureOutline()
        configureControls(microphone: microphone)
    }

    var includedWindowIDs: Set<CGWindowID> {
        guard let windowID = cursorHighlight.windowID else { return [] }
        return [windowID]
    }

    private func configureOutline() {
        outline.ignoresMouseEvents = true
        outline.hasShadow = false
        outline.contentView?.wantsLayer = true
        outline.contentView?.layer?.borderColor = CapturePalette.recording.cgColor
        outline.contentView?.layer?.borderWidth = 2
    }

    private func configureControls(microphone: Bool) {
        controls.title = String(localized: "Screen Recording — PinchFrame")
        controls.isMovableByWindowBackground = true
        controls.hasShadow = true
        let symbol = microphone ? "mic.fill" : "mic.slash"
        microphoneIcon.frame = CGRect(x: 12, y: 13, width: 16, height: 16)
        microphoneIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        microphoneIcon.contentTintColor =
            microphone ? CapturePalette.activeFrame : .secondaryLabelColor
        microphoneIcon.toolTip =
            microphone
            ? String(localized: "Recording with voice")
            : String(localized: "Recording without sound")
        time.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        time.textColor = .white
        time.alignment = .center
        time.frame = CGRect(x: 32, y: 12, width: 96, height: 18)
        configureStopButton()
        let content = controls.contentView
        content?.wantsLayer = true
        content?.layer?.backgroundColor = CapturePalette.surface.cgColor
        content?.layer?.cornerRadius = 14
        content?.addSubview(microphoneIcon)
        content?.addSubview(time)
        content?.addSubview(button)
    }

    private func configureStopButton() {
        button.frame = CGRect(x: 132, y: 6, width: 82, height: 30)
        button.title = String(localized: "Stop")
        button.setAccessibilityLabel(String(localized: "Stop screen recording"))
        button.toolTip = String(localized: "Stop the recording")
        button.image = NSImage(systemSymbolName: "stop.fill", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.font = .systemFont(ofSize: 13, weight: .semibold)
        button.contentTintColor = CapturePalette.recording
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 8
        button.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        button.target = self
        button.action = #selector(stop)
    }

    private static func controlsFrame(for frame: CGRect) -> CGRect {
        let size = CGSize(width: 220, height: 42)
        let below = frame.minY - 12 - size.height
        var position = CGPoint(x: frame.midX - size.width / 2, y: below)
        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(frame) }) {
            let bounds = screen.visibleFrame.insetBy(dx: 8, dy: 8)
            if below < bounds.minY { position.y = frame.maxY + 12 }
            position.y = min(position.y, bounds.maxY - size.height)
            position.x = min(max(position.x, bounds.minX), bounds.maxX - size.width)
        }
        return CGRect(origin: position, size: size)
    }

    func show() {
        outline.orderFrontRegardless()
        controls.orderFrontRegardless()
        cursorHighlight.show()
    }

    @objc private func stop() { onStop() }

    func startTimer() {
        start = .now
        tick()
        timer = Timer.scheduledTimer(
            timeInterval: 1, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
    }

    @objc private func tick() {
        guard let start else { return }
        let seconds = Int(start.duration(to: .now).components.seconds)
        time.stringValue = String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    func stopping() {
        timer?.invalidate()
        button.isEnabled = false
        time.stringValue = String(localized: "Finishing…")
        cursorHighlight.hide()
    }

    func hide() {
        timer?.invalidate()
        cursorHighlight.hide()
        outline.orderOut(nil)
        controls.orderOut(nil)
    }
}

final class VideoPreview: VideoPanel {
    let file: VideoFile
    private let player: AVPlayer

    init(file: VideoFile, display: CGRect, perform: @escaping (ToolbarAction) -> Void) {
        self.file = file
        player = AVPlayer(url: file.url)
        let toolbar = CaptureToolbar(video: true, perform: perform)
        let size = CGSize(
            width: min(540, max(300, display.width - 20)),
            height: min(360, max(220, display.height - 20)))
        let frame = CGRect(
            x: display.midX - size.width / 2, y: display.midY - size.height / 2,
            width: size.width, height: size.height)
        super.init(frame: frame)
        title = String(localized: "Screen Recording — PinchFrame")
        hasShadow = true
        isMovableByWindowBackground = true
        let content = NSView(frame: CGRect(origin: .zero, size: size))
        content.wantsLayer = true
        content.layer?.cornerRadius = 14
        content.layer?.masksToBounds = true
        content.layer?.backgroundColor = CapturePalette.surface.cgColor
        let viewer = AVPlayerView(
            frame: CGRect(x: 0, y: 54, width: size.width, height: size.height - 54))
        viewer.controlsStyle = .inline
        viewer.showsFullScreenToggleButton = false
        viewer.player = player
        viewer.setAccessibilityLabel(String(localized: "Screen recording preview"))
        content.addSubview(viewer)
        toolbar.setFrameOrigin(CGPoint(x: (size.width - toolbar.frame.width) / 2, y: 6))
        content.addSubview(toolbar)
        contentView = content
        handleKey = { event in
            guard let action = ToolbarAction.shortcut(event),
                [.save, .copy, .cancel].contains(action)
            else { return false }
            perform(action)
            return true
        }
    }

    override var canBecomeKey: Bool { true }

    func hide() {
        player.pause()
        orderOut(nil)
    }
}
