import AppKit
import ScreenCaptureKit
import Testing

@MainActor @Test func capturesMatchScreenIDsAndUseEachDisplaysPixelScale() async throws {
    let left = CGRect(x: -100, y: -15, width: 100, height: 90)
    let right = CGRect(x: 0, y: 0, width: 40, height: 30)
    let first = try #require(canvas(width: 100, height: 90).makeImage())
    let second = try sampleDisplay().image
    var reads: [Int] = []
    let retina = CapturedDisplay.Source(
        displayID: 73, size: CGSize(width: 39.9, height: 29.8), scale: 2
    ) { config in
        reads.append(73)
        #expect(config.width == 80)
        #expect(config.height == 60)
        #expect(config.captureResolution == .best)
        #expect(!config.showsCursor)
        return second
    }
    let external = CapturedDisplay.Source(displayID: 4, size: left.size, scale: 1) { config in
        reads.append(4)
        #expect(config.width == 100)
        #expect(config.height == 90)
        #expect(!config.showsCursor)
        return first
    }
    let images = try await CapturedDisplay.capture(screens: [(4, left), (73, right)]) {
        [retina, external]
    }
    #expect(reads == [4, 73])
    #expect(images.map(\.displayID) == [4, 73])
    #expect(images.map(\.frame) == [left, right])
    let main = try #require(images.first)
    let other = try #require(images.last)
    #expect(main.image === first)
    #expect(other.image === second)
    let selection = CGRect(x: 2, y: 3, width: 12, height: 8)
    #expect(main.pixelRect(for: selection) == selection)
    #expect(other.pixelRect(for: selection) == CGRect(x: 4, y: 6, width: 24, height: 16))
}

@MainActor @Test func unavailableDisplayDoesNotProduceAPartialCapture() async throws {
    await #expect(throws: CaptureError.displayUnavailable) {
        try await CapturedDisplay.capture(screens: []) {
            Issue.record("An empty desktop must not request screen access")
            return []
        }
    }
    let display = try sampleDisplay()
    var reads = 0
    let source = CapturedDisplay.Source(displayID: 1, size: display.frame.size, scale: 2) { _ in
        reads += 1
        return display.image
    }
    let screens: [CapturedDisplay.Screen] = [(1, display.frame), (2, display.frame)]
    await #expect(throws: CaptureError.displayUnavailable) {
        try await CapturedDisplay.capture(screens: screens) { [source] }
    }
    #expect(reads == 1)
}

@MainActor @Test func capturePropagatesSourceErrorsAndStopsReading() async throws {
    let frame = try sampleDisplay().frame
    let screens: [CapturedDisplay.Screen] = [(1, frame), (2, frame)]
    await #expect(throws: CocoaError.self) {
        try await CapturedDisplay.capture(screens: screens) {
            throw CocoaError(.fileReadNoPermission)
        }
    }
    let source = CapturedDisplay.Source(displayID: 1, size: frame.size, scale: 2) { _ in
        throw CocoaError(.fileReadUnknown)
    }
    await #expect(throws: CocoaError.self) {
        try await CapturedDisplay.capture(screens: screens) { [source] }
    }
}

@MainActor @Test(arguments: [1, 2])
func cancellationDiscardsTheLastFrameAndSkipsRemainingDisplays(count: Int) async throws {
    let display = try sampleDisplay()
    var reads = 0
    let screens: [CapturedDisplay.Screen] = [(1, display.frame), (2, display.frame)]
    let sources = screens.map { screen in
        CapturedDisplay.Source(displayID: screen.id, size: screen.frame.size, scale: 2) { _ in
            reads += 1
            withUnsafeCurrentTask { $0?.cancel() }
            return display.image
        }
    }
    // Cancel a child task, keeping the test itself alive to inspect the result.
    let task = Task { @MainActor in
        try await CapturedDisplay.capture(screens: Array(screens.prefix(count))) { sources }
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(reads == 1)
}
