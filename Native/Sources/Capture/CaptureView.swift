import AppKit

@MainActor
protocol CaptureViewDelegate: AnyObject {
    func captureViewBeganSelection(_ view: CaptureView)
    func captureView(_ view: CaptureView, didChangeMicrophone enabled: Bool)
    func captureViewRequestedRecording(_ view: CaptureView)
    func captureViewRequestedCopy(_ view: CaptureView)
    func captureViewRequestedSave(_ view: CaptureView)
    func captureViewRequestedCancel(_: CaptureView)
}

final class CaptureView: NSView {
    weak var delegate: CaptureViewDelegate?
    private let snapshot: CapturedDisplay
    private let background: NSImage
    private let dialogs: CaptureDialogs
    private lazy var toolbar = CaptureToolbar(
        recordMicrophone: recordMicrophone, dialogs: dialogs
    ) { [weak self] action in
        self?.perform(action)
    }
    private var tracking: NSTrackingArea?
    private var selection = AreaSelection() {
        didSet {
            guard oldValue.rect != selection.rect else { return }
            needsDisplay = true
            needsLayout = true
        }
    }
    private var highlightedEdges: ResizeEdges = [] {
        didSet {
            if oldValue != highlightedEdges { needsDisplay = true }
        }
    }
    private var drawing: DrawingGesture?
    private var annotations: [Annotation] = []
    private var tool: CaptureTool = .selection
    private var ink: InkColor = .red
    private var recordMicrophone: Bool
    private var textEntry: TextEntry?

    init(snapshot: CapturedDisplay, dialogs: CaptureDialogs, recordMicrophone: Bool) {
        self.snapshot = snapshot
        self.dialogs = dialogs
        self.recordMicrophone = recordMicrophone
        background = NSImage(cgImage: snapshot.image, size: snapshot.frame.size)
        super.init(frame: CGRect(origin: .zero, size: snapshot.frame.size))
        addSubview(toolbar)
        toolbar.isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(snapshot:)") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        guard let rect = selection.rect, !selection.isIncomplete else {
            toolbar.isHidden = true
            return
        }
        let size = toolbar.frame.size
        let inset: CGFloat = 10
        let gap: CGFloat = 12
        let left = max(
            inset, min(rect.midX - size.width / 2, bounds.maxX - size.width - inset))
        let below = rect.maxY + gap
        let above = rect.minY - gap - size.height
        let top = below + size.height + inset <= bounds.maxY ? below : max(inset, above)
        toolbar.setFrameOrigin(CGPoint(x: left, y: top))
        toolbar.isHidden = false
    }

    override func draw(_ dirtyRect: NSRect) {
        let overlay = CaptureOverlay(
            bounds: bounds, snapshot: snapshot, background: background,
            highlightedEdges: highlightedEdges)
        overlay.draw(
            selection: selection.rect, annotations: annotations,
            preview: drawing?.annotation(ink: ink))
    }

    func reset() {
        finishText(commit: false)
        selection = AreaSelection()
        highlightedEdges = []
        drawing = nil
        annotations.removeAll()
        tool = .selection
        refreshToolbar()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [
                .mouseEnteredAndExited, .mouseMoved, .cursorUpdate,
                .activeAlways, .inVisibleRect
            ],
            owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor(at: location(of: event)) }
    override func mouseEntered(with event: NSEvent) { updateCursor(at: location(of: event)) }
    override func mouseMoved(with event: NSEvent) { updateCursor(at: location(of: event)) }
    override func mouseExited(with event: NSEvent) {
        if selection.movingEdges == nil { highlightedEdges = [] }
    }

    override func mouseDown(with event: NSEvent) {
        selection.endPinch()
        selection.endScroll()
        finishText(commit: true)
        let point = location(of: event)
        delegate?.captureViewBeganSelection(self)
        window?.makeFirstResponder(self)

        if tool != .selection, selection.rect?.contains(point) == true {
            if tool == .text {
                beginText(at: point)
            } else {
                drawing = DrawingGesture(tool: tool, start: point)
                needsDisplay = true
            }
        } else if !selection.grab(at: point) {
            reset()
            selection.start(at: point.clamped(to: bounds))
        }
        updateCursor(at: point)
    }

    override func mouseDragged(with event: NSEvent) { updateGesture(at: location(of: event)) }

    override func mouseUp(with event: NSEvent) {
        let point = location(of: event)
        selection.drop(at: point, in: bounds)
        needsLayout = true
        if drawing != nil {
            updateGesture(at: point)
            if let annotation = drawing?.annotation(ink: ink) { annotations.append(annotation) }
            drawing = nil
            refreshToolbar()
            needsDisplay = true
        }
        updateCursor(at: point)
    }

    private var canAdjustSelection: Bool {
        !selection.isGrabbed && drawing == nil && textEntry == nil
    }

    override func magnify(with event: NSEvent) {
        defer { updateCursor(at: location(of: event)) }
        guard selection.rect != nil, canAdjustSelection, !event.phase.contains(.cancelled) else {
            selection.endPinch()
            super.magnify(with: event)
            return
        }
        selection.pinch(by: event.magnification, phase: event.phase, in: bounds)
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else {
            super.scrollWheel(with: event)
            return
        }

        let point = location(of: event)
        if canAdjustSelection {
            // In the flipped view the sides follow the fingers with either scrolling preference.
            let direction: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            let delta = CGVector(
                dx: event.scrollingDeltaX * direction, dy: event.scrollingDeltaY * direction)
            selection.scroll(by: delta, at: point, phase: event.phase, in: bounds)
        } else {
            selection.endScroll()
        }
        updateCursor(at: point)
    }

    private func updateGesture(at point: CGPoint) {
        selection.drag(to: point, in: bounds)
        // The toolbar is still hidden here if the end of the previous drag was lost.
        needsLayout = true
        if drawing != nil, let rect = selection.rect {
            drawing?.drag(to: point.clamped(to: rect))
            needsDisplay = true
        }
        updateCursor(at: point)
    }

    private func location(of event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }
}

extension CaptureView {
    func handleKey(_ event: NSEvent) -> Bool {
        guard let action = ToolbarAction.shortcut(event) else { return moveSelection(with: event) }
        if action == .cancel {
            if textEntry != nil { finishText(commit: false) } else { perform(action) }
            return true
        }
        guard textEntry == nil, selection.rect != nil else { return false }
        perform(action)
        return true
    }

    /// False leaves the key to the text field, where the arrows move the insertion point.
    private func moveSelection(with event: NSEvent) -> Bool {
        guard let window, selection.rect != nil, canAdjustSelection,
            let offset = event.arrowOffset(pixel: snapshot.pixelSize)
        else { return false }
        selection.move(by: offset, in: bounds)
        // The area has moved under a still pointer.
        updateCursor(at: convert(window.mouseLocationOutsideOfEventStream, from: nil))
        return true
    }

    private func perform(_ action: ToolbarAction) {
        finishText(commit: action != .cancel)
        switch action {
        case .tool(let selected): tool = selected
        case .color(let selected): ink = selected
        case .microphone(let enabled):
            recordMicrophone = enabled
            delegate?.captureView(self, didChangeMicrophone: enabled)
        case .undo: _ = annotations.popLast()
        case .record: delegate?.captureViewRequestedRecording(self)
        case .copy: delegate?.captureViewRequestedCopy(self)
        case .save: delegate?.captureViewRequestedSave(self)
        case .cancel: delegate?.captureViewRequestedCancel(self)
        }
        refreshToolbar()
        needsDisplay = true
    }

    func setRecordMicrophone(_ enabled: Bool) {
        recordMicrophone = enabled
        refreshToolbar()
    }

    private func refreshToolbar() {
        toolbar.update(
            tool: tool, ink: ink, canUndo: !annotations.isEmpty, recordMicrophone: recordMicrophone)
    }

    func png() throws -> Data {
        guard let rect = selection.rect else { throw CaptureError.invalidSelection }
        return try snapshot.png(for: rect, annotations: annotations)
    }

    func videoRegion() throws -> VideoRegion {
        guard let rect = selection.rect, let window else { throw CaptureError.invalidSelection }
        return try VideoRegion(
            snapshot: snapshot, selection: rect,
            frame: window.convertToScreen(convert(rect, to: nil)),
            recordMicrophone: recordMicrophone)
    }

    private func isOverToolbar(at point: CGPoint) -> Bool {
        !toolbar.isHidden && toolbar.frame.contains(point)
    }

    private func updateCursor(at point: CGPoint) {
        selection.pointerMoved(to: point)
        mouseCursor(at: point).set()
        if let edges = selection.movingEdges {
            highlightedEdges = edges
        } else if canAdjustSelection, bounds.contains(point) {
            highlightedEdges = selection.scrollEdges(at: point)
        } else {
            highlightedEdges = []
        }
    }

    private func mouseCursor(at point: CGPoint) -> NSCursor {
        if let field = textEntry?.field, field.frame.contains(point) { return .iBeam }
        if !selection.isGrabbed {
            guard bounds.contains(point), !isOverToolbar(at: point) else { return .arrow }
            if tool != .selection, selection.rect?.contains(point) == true {
                return tool == .text ? .iBeam : .arrow
            }
        }
        return selection.cursor(at: point)
    }

    private func beginText(at point: CGPoint) {
        let entry = TextEntry(at: point, in: bounds) { [weak self] in
            self?.finishText(commit: true)
        }
        textEntry = entry
        // Keep the editor above the toolbar when a selection is close to a screen edge.
        addSubview(entry.field, positioned: .above, relativeTo: toolbar)
        window?.makeFirstResponder(entry.field)
    }

    private func finishText(commit: Bool) {
        guard let entry = textEntry else { return }
        textEntry = nil
        if commit, let annotation = entry.annotation(ink: ink) { annotations.append(annotation) }
        entry.field.delegate = nil
        window?.makeFirstResponder(self)
        entry.field.removeFromSuperview()
        refreshToolbar()
        needsDisplay = true
    }
}
