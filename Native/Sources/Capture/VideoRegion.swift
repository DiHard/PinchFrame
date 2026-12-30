import CoreMedia
import ScreenCaptureKit

struct VideoRegion {
    let displayID: CGDirectDisplayID
    let frame: CGRect
    let configuration: SCStreamConfiguration

    init(
        snapshot: CapturedDisplay, selection: CGRect, frame: CGRect, recordMicrophone: Bool = false
    ) throws {
        let pixels = snapshot.pixelRect(for: selection)
        guard !pixels.isEmpty else { throw CaptureError.invalidSelection }
        let size = DisplayGeometry.videoSize(for: pixels.size)
        // Avoid sub-macroblock selections that cannot produce a useful H.264 image.
        guard size.width >= 16, size.height >= 16 else { throw CaptureError.videoTooSmall }
        displayID = snapshot.displayID
        self.frame = frame
        let config = SCStreamConfiguration()
        // ScreenCaptureKit takes display-local points from the top left, just like CaptureView.
        config.sourceRect = selection
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.captureResolution = .best
        config.showsCursor = true
        config.capturesAudio = false
        config.captureMicrophone = recordMicrophone
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        configuration = config
    }
}
