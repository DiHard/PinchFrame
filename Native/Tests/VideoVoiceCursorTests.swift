import AVFoundation
import AppKit
import Testing

@MainActor @Test func voiceCheckboxDisablesMicrophoneCaptureWithoutPermissionCheck() async throws {
    let desktop = VideoDesktop()
    defer { desktop.board.releaseGlobally() }
    let app = try desktop.application()
    let view = try await desktop.selectRegion(app)
    let session = try #require(app.session)
    let toolbar = try #require(view.subviews.compactMap { $0 as? CaptureToolbar }.first)
    let buttons = toolbar.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }
    let checkbox = try #require(buttons.first { $0.title == "Voice" })
    let camera = try #require(buttons.first { $0.toolTip?.contains("Record video") == true })
    #expect(checkbox.state == .on)
    #expect(camera.toolTip == "Record video with voice (⌘R)")

    checkbox.performClick(nil)
    #expect(checkbox.state == .off)
    #expect(!desktop.desktop.recordMicrophone)
    #expect(camera.toolTip == "Record video without sound (⌘R)")

    desktop.desktop.microphoneStatus = .denied
    camera.performClick(nil)
    let silent = try #require(session.recording)
    await silent.setup?.value
    #expect(desktop.region?.configuration.captureMicrophone == false)
    #expect(silent.indicator.microphoneIcon.toolTip == "Recording without sound")
    #expect(desktop.includedWindows == silent.indicator.includedWindowIDs)
    #expect(desktop.includedWindows?.count == 1)
    #expect(desktop.dialogs.isEmpty)
    silent.stop()
    let output = try #require(desktop.output)
    silent.recordingOutputDidStartRecording(output)
    _ = try await desktop.finish(silent, app: app)
    session.close(restoreFocus: false)
}

@MainActor @Test func voiceCheckboxSyncsAcrossDisplays() throws {
    var saved = true
    let displays = try TwoDisplays(
        system: CaptureSystem(
            recordMicrophone: { saved }, setRecordMicrophone: { saved = $0 },
            dialogs: TestDialogs().dialogs)
    ) {}
    defer { displays.session.close(restoreFocus: false) }
    let leftView = try #require(displays.left.contentView as? CaptureView)
    let rightView = try #require(displays.right.contentView as? CaptureView)
    try select(in: leftView)
    try select(in: rightView)
    let leftToolbar = try #require(leftView.subviews.compactMap { $0 as? CaptureToolbar }.first)
    let leftBox = try #require(
        leftToolbar.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.first {
            $0.title == "Voice"
        })
    leftBox.performClick(nil)
    #expect(!saved)
    #expect(try rightView.videoRegion().configuration.captureMicrophone == false)
}

@MainActor @Test func microphonePermissionRequestsAccessAndOpensSettingsWhenDenied() async throws {
    let desktop = VideoDesktop()
    defer { desktop.board.releaseGlobally() }
    desktop.desktop.microphoneStatus = .denied
    let app = try desktop.application()
    let view = try await desktop.selectRegion(app)
    let session = try #require(app.session)
    defer { session.close(restoreFocus: false) }

    session.captureViewRequestedRecording(view)
    #expect(session.recording == nil)
    #expect(desktop.dialogs == ["Allow microphone access"])
    #expect(
        desktop.desktop.opened.map(\.absoluteString) == [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        ])
    #expect(view.window?.isVisible == true)

    desktop.desktop.microphoneStatus = .notDetermined
    desktop.desktop.grantMicrophoneOnRequest = false
    desktop.discard = true
    session.captureViewRequestedRecording(view)
    session.cancelIfInactive()
    let deniedTask = try #require(session.microphoneTask)
    await deniedTask.value
    #expect(desktop.desktop.microphoneRequests == 1)
    #expect(session.recording == nil)
    #expect(desktop.dialogs.count == 2)
    #expect(view.window?.isVisible == true)

    desktop.desktop.microphoneStatus = .notDetermined
    desktop.desktop.grantMicrophoneOnRequest = true
    session.captureViewRequestedRecording(view)
    let grantedTask = try #require(session.microphoneTask)
    await grantedTask.value
    let recording = try #require(session.recording)
    await recording.setup?.value
    #expect(desktop.region?.configuration.captureMicrophone == true)
    #expect(recording.indicator.microphoneIcon.toolTip == "Recording with voice")
    #expect(recording.indicator.cursorHighlight.panel.isVisible)
    recording.stop()
    #expect(!recording.indicator.cursorHighlight.panel.isVisible)
}

@MainActor @Test func cursorHighlightTracksPointerAndDrawsYellowGlow() throws {
    _ = NSApplication.shared
    var pointer = CGPoint(x: -180000, y: -180000)
    var buttons = 0
    let highlight = CursorHighlight(
        pointerLocation: { pointer }, pressedMouseButtons: { buttons })
    highlight.show()
    defer { highlight.hide() }
    #expect(highlight.panel.isVisible)
    #expect(highlight.panel.ignoresMouseEvents)
    #expect(highlight.windowID != nil)
    let radius = CursorHighlight.diameter / 2
    #expect(highlight.panel.frame.origin == CGPoint(x: pointer.x - radius, y: pointer.y - radius))

    pointer = CGPoint(x: -179900, y: -179850)
    buttons = 1
    highlight.refresh()
    #expect(highlight.panel.frame.origin == CGPoint(x: pointer.x - radius, y: pointer.y - radius))
    #expect(highlight.glow.pressed)

    let idleView = CursorGlowView(frame: CGRect(x: 0, y: 0, width: 56, height: 56))
    let idle = try render(in: idleView.bounds) { idleView.draw(idleView.bounds) }
    let centerIdle = try #require(idle.colorAt(x: 28, y: 28)?.usingColorSpace(.sRGB))
    let cornerIdle = try #require(idle.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
    #expect(centerIdle.redComponent > 0.9)
    #expect(centerIdle.greenComponent > 0.7)
    #expect(centerIdle.blueComponent < 0.35)
    #expect(centerIdle.alphaComponent > 0.35)
    #expect(cornerIdle.alphaComponent == 0)

    idleView.pressed = true
    let clicked = try render(in: idleView.bounds) { idleView.draw(idleView.bounds) }
    let centerClicked = try #require(clicked.colorAt(x: 28, y: 28)?.usingColorSpace(.sRGB))
    let ringPixel = try #require(clicked.colorAt(x: 42, y: 28)?.usingColorSpace(.sRGB))
    #expect(centerClicked.alphaComponent > centerIdle.alphaComponent)
    #expect(ringPixel.alphaComponent > 0.5)

    highlight.hide()
    #expect(!highlight.panel.isVisible)
}
