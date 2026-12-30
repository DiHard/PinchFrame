import AppKit

final class CapturePanel: ShortcutPanel {
    let captureView: CaptureView

    init(snapshot: CapturedDisplay, dialogs: CaptureDialogs, recordMicrophone: Bool) {
        captureView = CaptureView(
            snapshot: snapshot, dialogs: dialogs, recordMicrophone: recordMicrophone)
        // Take keyboard focus while keeping the previous application active.
        super.init(
            contentRect: snapshot.frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        title = String(localized: "Area Selection — PinchFrame")
        handleKey = captureView.handleKey
        contentView = captureView
        backgroundColor = .black
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isFloatingPanel = true
        level = .screenSaver
        // Animating the full-screen snapshot makes the desktop appear to zoom.
        animationBehavior = .none
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        hasShadow = false
        setFrame(snapshot.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
