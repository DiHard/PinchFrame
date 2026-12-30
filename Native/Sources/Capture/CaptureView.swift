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
    private var selection: CGRect? {
        didSet {
            needsDisplay = true
            needsLayout = true
        }
    }
    private var highlightedEdges: ResizeEdges = [] {
        didSet {
            if oldValue != highlightedEdges { needsDisplay = true }
        }
    }
    private var selectionGesture: SelectionGesture?
    private var pinchStart: CGRect?
    private var scrollGesture: ScrollResizeGesture?
    private var drawing: DrawingGesture?
    private var annotations: [Annotation] = []
    private var tool: CaptureTool = .selection
    private var ink: InkColor = .red
    private var recordMicrophone: Bool
    private var textEditor: (field: NSTextField, origin: CGPoint)?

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
        if case .select = selectionGesture {
            toolbar.isHidden = true
            return
        }
        guard let selection else {
            toolbar.isHidden = true
            return
        }
        let size = toolbar.frame.size
        let inset: CGFloat = 10
        let gap: CGFloat = 12
        let left = max(
            inset, min(selection.midX - size.width / 2, bounds.maxX - size.width - inset))
        let below = selection.maxY + gap
        let above = selection.minY - gap - size.height
        let top = below + size.height + inset <= bounds.maxY ? below : max(inset, above)
        toolbar.setFrameOrigin(CGPoint(x: left, y: top))
        toolbar.isHidden = false
    }

    override func draw(_ dirtyRect: NSRect) {
        let overlay = CaptureOverlay(
            bounds: bounds, snapshot: snapshot, background: background,
            highlightedEdges: highlightedEdges)
        overlay.draw(
            selection: selection, annotations: annotations, preview: drawing?.annotation(ink: ink))
    }

    func reset() {
        finishText(commit: false)
        selectionGesture = nil
        pinchStart = nil
        scrollGesture = nil
        selection = nil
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
        if selectionGesture == nil, scrollGesture == nil { highlightedEdges = [] }
    }

    override func mouseDown(with event: NSEvent) {
        pinchStart = nil
        scrollGesture = nil
        finishText(commit: true)
        let point = location(of: event)
        delegate?.captureViewBeganSelection(self)
        window?.makeFirstResponder(self)

        if let selection, tool != .selection, selection.contains(point) {
            if tool == .text {
                beginText(at: point)
            } else {
                drawing = DrawingGesture(tool: tool, start: point)
                needsDisplay = true
            }
        } else if let selection, let edges = ResizeEdges.at(point, in: selection) {
            selectionGesture =
                edges.isEmpty
                ? .move(rect: selection, anchor: point)
                : .resize(rect: selection, anchor: point, edges: edges)
        } else {
            reset()
            let anchor = point.clamped(to: bounds)
            selectionGesture = .select(anchor: anchor)
            selection = CGRect(origin: anchor, size: .zero)
        }
        updateCursor(at: point)
    }

    override func mouseDragged(with event: NSEvent) { updateGesture(at: location(of: event)) }

    override func mouseUp(with event: NSEvent) {
        let point = location(of: event)
        if let gesture = selectionGesture {
            // An ordinary click near the border is enough to grab it. Only motion resizes it.
            if case .select = gesture { updateGesture(at: point) }
            selectionGesture = nil
            if let selection, selection.width < 1 || selection.height < 1 { self.selection = nil }
            needsLayout = true
        }
        if drawing != nil {
            updateGesture(at: point)
            if let annotation = drawing?.annotation(ink: ink) { annotations.append(annotation) }
            drawing = nil
            refreshToolbar()
            needsDisplay = true
        }
        updateCursor(at: point)
    }

    private var canResizeWithTrackpad: Bool {
        selectionGesture == nil && drawing == nil && textEditor == nil
    }

    override func magnify(with event: NSEvent) {
        defer { updateCursor(at: location(of: event)) }
        let phase = event.phase
        guard let selection, canResizeWithTrackpad, !phase.contains(.cancelled) else {
            pinchStart = nil
            super.magnify(with: event)
            return
        }

        let initial = phase.contains(.began) ? selection : pinchStart ?? selection
        pinchStart = phase.isEmpty || phase.contains(.ended) ? nil : initial
        scrollGesture = nil

        guard event.magnification != 0 else { return }
        let scale = selection.width / initial.width + event.magnification
        let resized = initial.scaledAboutCenter(by: scale, in: bounds)
        if resized != selection { self.selection = resized }
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else {
            super.scrollWheel(with: event)
            return
        }

        let phase = event.phase
        let point = location(of: event)
        defer { updateCursor(at: point) }
        if !phase.isDisjoint(with: [.mayBegin, .ended, .cancelled]) {
            scrollGesture = nil
            return
        }
        guard let selection, canResizeWithTrackpad else {
            scrollGesture = nil
            return
        }

        if phase.isEmpty || phase.contains(.began) {
            scrollGesture = nil
            if bounds.contains(point) {
                scrollGesture = ScrollResizeGesture(edges: .scrollEdges(at: point, in: selection))
            }
        }

        // In the flipped view the sides follow the fingers with either scrolling preference.
        let direction: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let delta = CGVector(
            dx: event.scrollingDeltaX * direction, dy: event.scrollingDeltaY * direction)
        let resized = scrollGesture?.resize(selection, by: delta, in: bounds)
        if phase.isEmpty { scrollGesture = nil }
        if let resized, resized != selection {
            pinchStart = nil
            self.selection = resized
        }
    }

    private func updateGesture(at point: CGPoint) {
        if let selectionGesture { selection = selectionGesture.selection(at: point, in: bounds) }
        if drawing != nil, let selection {
            drawing?.drag(to: point.clamped(to: selection))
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
        guard let action = ToolbarAction.shortcut(event) else { return false }
        if action == .cancel {
            if textEditor != nil { finishText(commit: false) } else { perform(action) }
            return true
        }
        guard textEditor == nil, selection != nil else { return false }
        perform(action)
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
        guard let selection else { throw CaptureError.invalidSelection }
        return try snapshot.png(for: selection, annotations: annotations)
    }

    func videoRegion() throws -> VideoRegion {
        guard let selection, let window else { throw CaptureError.invalidSelection }
        return try VideoRegion(
            snapshot: snapshot, selection: selection,
            frame: window.convertToScreen(convert(selection, to: nil)),
            recordMicrophone: recordMicrophone)
    }

    fileprivate func isOverToolbar(at point: CGPoint) -> Bool {
        !toolbar.isHidden && toolbar.frame.contains(point)
    }

    fileprivate func updateCursor(at point: CGPoint) {
        mouseCursor(at: point).set()
        if case .resize(_, _, let edges) = selectionGesture {
            highlightedEdges = edges.singleSide ?? []
        } else if let scrollGesture {
            highlightedEdges = scrollGesture.edges
        } else if canResizeWithTrackpad, pinchStart == nil, let selection, bounds.contains(point) {
            highlightedEdges = ResizeEdges.scrollEdges(at: point, in: selection)
        } else {
            highlightedEdges = []
        }
    }

    fileprivate func mouseCursor(at point: CGPoint) -> NSCursor {
        if let field = textEditor?.field, field.frame.contains(point) { return .iBeam }
        if case .move = selectionGesture { return .closedHand }
        if case .resize(_, _, let edges) = selectionGesture { return cursor(for: edges) }
        guard bounds.contains(point), !isOverToolbar(at: point), selectionGesture == nil,
            let selection
        else {
            return .arrow
        }

        if tool != .selection && selection.contains(point) {
            return tool == .text ? .iBeam : .arrow
        }
        guard let edges = ResizeEdges.at(point, in: selection) else { return .arrow }
        return cursor(for: edges)
    }

    fileprivate func cursor(for edges: ResizeEdges) -> NSCursor {
        let position: NSCursor.FrameResizePosition
        switch edges {
        case [.top, .left]: position = .topLeft
        case [.top, .right]: position = .topRight
        case [.bottom, .left]: position = .bottomLeft
        case [.bottom, .right]: position = .bottomRight
        case .top: position = .top
        case .bottom: position = .bottom
        case .left: position = .left
        case .right: position = .right
        default: return .openHand
        }
        return .frameResize(position: position, directions: .all)
    }
}

extension CaptureView: NSTextFieldDelegate {
    private func beginText(at point: CGPoint) {
        let width = min(260, bounds.width - 16)
        let origin = CGPoint(
            x: max(8, min(point.x, bounds.maxX - width - 8)),
            y: max(8, min(point.y, bounds.maxY - 36)))
        let field = NSTextField(
            frame: CGRect(origin: origin, size: CGSize(width: width, height: 28)))
        field.placeholderString = String(localized: "Enter text")
        field.setAccessibilityLabel(String(localized: "Text on the screenshot"))
        field.isBezeled = true
        field.drawsBackground = true
        field.font = .systemFont(ofSize: 15)
        field.delegate = self
        textEditor = (field, point)
        // Keep the editor above the toolbar when a selection is close to a screen edge.
        addSubview(field, positioned: .above, relativeTo: toolbar)
        window?.makeFirstResponder(field)
    }

    private func finishText(commit: Bool) {
        guard let editor = textEditor else { return }
        textEditor = nil
        let text = (editor.field.currentEditor()?.string ?? editor.field.stringValue)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if commit && !text.isEmpty {
            annotations.append(Annotation(shape: .text(text, editor.origin), ink: ink))
        }
        editor.field.delegate = nil
        window?.makeFirstResponder(self)
        editor.field.removeFromSuperview()
        refreshToolbar()
        needsDisplay = true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        finishText(commit: true)
    }

    func control(_: NSControl, textView _: NSTextView, doCommandBy action: Selector) -> Bool {
        guard action == #selector(NSResponder.insertNewline(_:)) else { return false }
        finishText(commit: true)
        return true
    }
}
