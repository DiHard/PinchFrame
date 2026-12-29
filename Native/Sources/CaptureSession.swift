import AppKit
import UniformTypeIdentifiers

@MainActor
final class CaptureSession: CaptureViewDelegate {
    private var panels: [CapturePanel]
    private weak var activePanel: CapturePanel?
    private var previousApplication: NSRunningApplication?
    private let onClose: () -> Void
    private let system: CaptureSystem
    private let videoChanged: () -> Void
    private var savePanel: (any CaptureSavePanel)?
    private var closed = false
    private(set) var recording: VideoRecording?
    private(set) var preview: VideoPreview?
    private(set) var microphoneTask: Task<Void, Never>?
    private(set) var saveTask: Task<Void, Never>?

    init(
        snapshots: [CapturedDisplay], pointerLocation: CGPoint,
        previousApplication: NSRunningApplication?,
        system: CaptureSystem,
        videoChanged: @escaping () -> Void = {},
        onClose: @escaping () -> Void
    ) {
        let recordMicrophone = system.recordMicrophone()
        panels = snapshots.map {
            CapturePanel(
                snapshot: $0, dialogs: system.dialogs, recordMicrophone: recordMicrophone)
        }
        activePanel = panels.first(where: { $0.frame.contains(pointerLocation) }) ?? panels.first
        self.previousApplication = previousApplication
        self.system = system
        self.videoChanged = videoChanged
        self.onClose = onClose
        for panel in panels { panel.captureView.delegate = self }
    }

    var hasVideo: Bool { recording != nil || preview != nil }

    func present() {
        guard !closed, recording == nil, microphoneTask == nil, savePanel == nil, saveTask == nil
        else { return }
        if let preview {
            preview.makeKeyAndOrderFront(nil)
            return
        }
        guard let activePanel else { return }
        activePanel.makeFirstResponder(activePanel.captureView)
        activePanel.makeKeyAndOrderFront(nil)
        for panel in panels where panel !== activePanel { panel.orderFrontRegardless() }
    }

    func cancelIfInactive() {
        guard !hasVideo, microphoneTask == nil, savePanel == nil, NSApp.modalWindow == nil else {
            return
        }
        close(restoreFocus: false)
    }

    func displayChanged() {
        if let recording {
            recording.stop()
        } else if let preview {
            if preview.screen == nil { preview.center() }
        } else {
            close()
        }
    }

    func close(restoreFocus: Bool = true) {
        guard !closed, saveTask == nil else { return }
        if let recording {
            recording.stop()
            return
        }
        closed = true
        microphoneTask?.cancel()
        microphoneTask = nil
        let pendingSave = savePanel
        savePanel = nil
        pendingSave?.cancelSave()
        hidePanels()
        preview?.file.discard()
        preview = nil
        panels.removeAll()
        if restoreFocus, NSApp.isActive, let app = previousApplication, shouldActivate(app) {
            NSApp.yieldActivation(to: app)
            app.activate()
        }
        onClose()
    }

    private func shouldActivate(_ application: NSRunningApplication) -> Bool {
        application.processIdentifier != ProcessInfo.processInfo.processIdentifier
    }

    func captureViewBeganSelection(_ view: CaptureView) {
        guard let panel = view.window as? CapturePanel, activePanel !== panel else { return }
        activePanel?.captureView.reset()
        activePanel = panel
        panel.makeKey()
    }

    func captureView(_ view: CaptureView, didChangeMicrophone enabled: Bool) {
        system.setRecordMicrophone(enabled)
        for panel in panels where panel.captureView !== view {
            panel.captureView.setRecordMicrophone(enabled)
        }
    }

    func captureViewRequestedCopy(_ view: CaptureView) {
        guard !closed, !hasVideo, microphoneTask == nil, savePanel == nil else { return }
        do {
            try system.clipboard.copy(png: view.png())
            close()
        } catch { showError(error) }
    }

    func captureViewRequestedSave(_ view: CaptureView) {
        guard !closed, !hasVideo, microphoneTask == nil, savePanel == nil else { return }
        do {
            let data = try view.png()
            let name = captureName(String(localized: "Screenshot")) + ".png"
            chooseDestination(name, type: .png) { [weak self] url in
                do {
                    try data.write(to: url, options: .atomic)
                    self?.close()
                } catch { self?.showError(error) }
            }
        } catch { showError(error) }
    }

    private func chooseDestination(_ name: String, type: UTType, save: @escaping (URL) -> Void) {
        let panel = system.dialogs.makeSavePanel(name, type)
        savePanel = panel
        system.dialogs.activate()
        hidePanels()
        panel.chooseDestination { [weak self, weak panel] url in
            // A cancelled panel may answer after the session has already closed.
            guard let self, let panel, self.savePanel === panel else { return }
            self.savePanel = nil
            if let url { save(url) } else { self.present() }
        }
    }

    func captureViewRequestedCancel(_: CaptureView) { close() }

    private func hidePanels() {
        for panel in panels { panel.orderOut(nil) }
        preview?.hide()
    }

    private func showError(
        _ error: Error, title: String = String(localized: "Could not export the screenshot")
    ) {
        system.dialogs.activate()
        hidePanels()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: String(localized: "Go Back"))
        _ = system.dialogs.runModal(alert)
        present()
    }
}

extension CaptureSession {
    func captureViewRequestedRecording(_ view: CaptureView) {
        guard !closed, !hasVideo, microphoneTask == nil, savePanel == nil else { return }
        do {
            let region = try view.videoRegion()
            if region.configuration.captureMicrophone {
                prepareMicrophoneRecording(region)
            } else {
                beginRecording(region)
            }
        } catch { showError(error, title: String(localized: "Could not start recording")) }
    }

    private func prepareMicrophoneRecording(_ region: VideoRegion) {
        switch system.microphoneStatus() {
        case .authorized:
            beginRecording(region)
        case .notDetermined:
            hidePanels()
            microphoneTask = Task { [weak self] in
                guard let self else { return }
                let granted = await self.system.requestMicrophoneAccess()
                self.microphoneTask = nil
                guard !Task.isCancelled, !self.closed else { return }
                if granted {
                    self.beginRecording(region)
                } else {
                    self.showMicrophoneAccessHelp()
                }
            }
        case .denied, .restricted:
            showMicrophoneAccessHelp()
        @unknown default:
            showMicrophoneAccessHelp()
        }
    }

    private func beginRecording(_ region: VideoRegion) {
        do {
            let recording = try VideoRecording(
                region: region, pointerLocation: system.pointerLocation,
                pressedMouseButtons: system.pressedMouseButtons
            ) { [weak self] result in
                self?.recordingEnded(result)
            }
            self.recording = recording
            hidePanels()
            videoChanged()
            recording.start(using: system.makeStream)
        } catch { showError(error, title: String(localized: "Could not start recording")) }
    }

    private func showMicrophoneAccessHelp() {
        system.dialogs.activate()
        hidePanels()
        let alert = NSAlert()
        alert.messageText = String(localized: "Allow microphone access")
        alert.informativeText =
            String(localized: "Turn on PinchFrame in System Settings, or turn off “Voice”.")
        alert.addButton(withTitle: String(localized: "Open Settings"))
        alert.addButton(withTitle: String(localized: "Go Back"))
        let settings = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        let response = system.dialogs.runModal(alert)
        if response == .alertFirstButtonReturn, let url = URL(string: settings) {
            system.dialogs.open(url)
        }
        present()
    }

    private func recordingEnded(_ result: Result<VideoFile, Error>) {
        recording = nil
        switch result {
        case .success(let file):
            previousApplication = system.frontmostApplication()
            let display = activePanel?.screen?.visibleFrame ?? activePanel?.frame ?? .zero
            panels.removeAll()
            preview = VideoPreview(file: file, display: display) { [weak self] action in
                self?.performVideoAction(action)
            }
            present()
        case .failure(is CancellationError):
            close()
        case .failure(let error):
            showError(error, title: String(localized: "Could not record the video"))
        }
        videoChanged()
    }

    private func performVideoAction(_ action: ToolbarAction) {
        guard let preview, savePanel == nil, saveTask == nil else { return }
        let file = preview.file
        switch action {
        case .copy:
            do {
                try system.clipboard.copy(video: file)
                preview.hide()
                self.preview = nil
                close()
            } catch { showError(error, title: String(localized: "Could not copy the video")) }
        case .save:
            chooseDestination(file.url.lastPathComponent, type: .mpeg4Movie) { [weak self] url in
                self?.saveVideo(file, to: url)
            }
        case .cancel:
            discardVideo()
        default: break
        }
    }

    private func saveVideo(_ file: VideoFile, to url: URL) {
        saveTask = Task {
            do {
                try await file.save(to: url)
                saveTask = nil
                close()
            } catch {
                saveTask = nil
                showError(
                    error,
                    title: String(localized: "Could not save the video. Choose another folder."))
            }
        }
    }

    private func discardVideo() {
        preview?.hide()
        let alert = NSAlert()
        alert.messageText = String(localized: "Delete the recording without saving?")
        alert.informativeText = String(localized: "The video cannot be recovered.")
        alert.addButton(withTitle: String(localized: "Back to Video"))
        let delete = alert.addButton(withTitle: String(localized: "Delete Recording"))
        delete.hasDestructiveAction = true
        system.dialogs.activate()
        if system.dialogs.runModal(alert) == .alertSecondButtonReturn {
            close()
        } else {
            present()
        }
    }
}

private final class CapturePanel: ShortcutPanel {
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
