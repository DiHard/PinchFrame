import AppKit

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
