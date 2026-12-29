import AVFoundation
import OSLog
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

@MainActor
protocol RecordingStream: AnyObject {
    func addRecordingOutput(_ output: SCRecordingOutput) throws
    func startCapture(completionHandler: (@Sendable ((any Error)?) -> Void)?)
    func stopCapture(completionHandler: (@Sendable ((any Error)?) -> Void)?)
}

extension SCStream: RecordingStream {}

@MainActor
final class VideoRecording: NSObject, SCRecordingOutputDelegate, SCStreamDelegate {
    typealias MakeStream =
        @MainActor (VideoRegion, Set<CGWindowID>, any SCStreamDelegate) async throws
        -> any RecordingStream

    private enum Phase { case preparing, starting, recording, stopping, finished }
    let file: VideoFile
    private let region: VideoRegion
    private let pointerLocation: () -> CGPoint
    private let pressedMouseButtons: () -> Int
    private let complete: (Result<VideoFile, Error>) -> Void
    private var stream: (any RecordingStream)?
    private var phase = Phase.preparing
    private(set) var setup: Task<Void, Never>?
    private(set) lazy var indicator = RecordingIndicator(
        frame: region.frame, microphone: region.configuration.captureMicrophone,
        pointerLocation: pointerLocation, pressedMouseButtons: pressedMouseButtons
    ) { [weak self] in
        self?.stop()
    }

    init(
        region: VideoRegion,
        pointerLocation: @escaping () -> CGPoint,
        pressedMouseButtons: @escaping () -> Int,
        complete: @escaping (Result<VideoFile, Error>) -> Void
    ) throws {
        self.region = region
        self.pointerLocation = pointerLocation
        self.pressedMouseButtons = pressedMouseButtons
        self.complete = complete
        file = try VideoFile()
        super.init()
    }

    static func makeStream(
        region: VideoRegion, includedWindows: Set<CGWindowID>, delegate: any SCStreamDelegate
    ) async throws -> any RecordingStream {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == region.displayID })
        else {
            throw CaptureError.displayUnavailable
        }
        // Exclude the whole app so that even a stop button over a full-screen region stays private,
        // while keeping the cursor highlight panel visible in the recorded movie.
        let own = content.applications.filter {
            $0.processID == ProcessInfo.processInfo.processIdentifier
        }
        let excepted = content.windows.filter { includedWindows.contains($0.windowID) }
        let filter = SCContentFilter(
            display: display, excludingApplications: own, exceptingWindows: excepted)
        return SCStream(filter: filter, configuration: region.configuration, delegate: delegate)
    }

    func start(using makeStream: @escaping MakeStream) {
        indicator.show()
        let included = indicator.includedWindowIDs
        setup = Task { [self] in
            do {
                let stream = try await makeStream(region, included, self)
                try Task.checkCancellation()
                let config = SCRecordingOutputConfiguration()
                config.outputURL = file.url
                config.outputFileType = .mp4
                config.videoCodecType = .h264
                let output = SCRecordingOutput(configuration: config, delegate: self)
                // Attach before capture so the first frame is part of the movie.
                try stream.addRecordingOutput(output)
                self.stream = stream
                phase = .starting
                stream.startCapture { [weak self] error in
                    guard let error else { return }
                    Task { @MainActor in self?.streamFailed(error) }
                }
            } catch {
                finish(.failure(error))
            }
        }
    }

    func stop() {
        let previous = phase
        guard previous != .stopping, previous != .finished else { return }
        phase = .stopping
        indicator.stopping()
        if previous == .preparing { setup?.cancel() }
        if previous == .recording, let stream { stopStream(stream) }
    }

    private func stopStream(_ stream: any RecordingStream) {
        // The stream's completion handler can run before the MP4 trailer is written.
        // Only recordingOutputDidFinishRecording makes the file available for export.
        stream.stopCapture { [weak self] error in
            guard let error else { return }
            Task { @MainActor in self?.finish(.failure(error)) }
        }
    }

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in
            guard let stream else { return }
            if phase == .stopping {
                stopStream(stream)
            } else if phase == .starting {
                phase = .recording
                indicator.startTimer()
            }
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in finish(.success(file)) }
    }

    nonisolated func recordingOutput(
        _ recordingOutput: SCRecordingOutput, didFailWithError error: any Error
    ) {
        Task { @MainActor in finish(.failure(error)) }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor in streamFailed(error) }
    }

    private func streamFailed(_ error: Error) {
        stream = nil
        finish(.failure(error))
    }

    private func finish(_ result: Result<VideoFile, Error>) {
        guard phase != .finished else { return }
        indicator.hide()
        if phase != .stopping, let stream {
            stream.stopCapture { error in
                if let error {
                    Logger().error("Screen stream cleanup: \(error.localizedDescription)")
                }
            }
        }
        phase = .finished
        stream = nil
        if case .failure = result { file.discard() }
        complete(result)
    }
}
