import AVKit
import AppKit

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
