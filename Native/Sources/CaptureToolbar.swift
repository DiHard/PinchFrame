import AppKit
import Carbon.HIToolbox

enum CapturePalette {
    static let surface = NSColor(srgbRed: 0.133, green: 0.145, blue: 0.165, alpha: 1)
    static let frame = NSColor(srgbRed: 0.655, green: 0.78, blue: 1, alpha: 1)
    static let activeFrame = NSColor(srgbRed: 1, green: 0.81, blue: 0.38, alpha: 1)
    static let selectedButton = NSColor(srgbRed: 0.56, green: 0.65, blue: 0.96, alpha: 1)
    static let copyButton = NSColor(srgbRed: 0.65, green: 0.72, blue: 1, alpha: 1)
    static let accentForeground = NSColor(srgbRed: 0.06, green: 0.08, blue: 0.12, alpha: 1)
    static let recording = NSColor(srgbRed: 1, green: 0.5, blue: 0.46, alpha: 1)
}

enum ToolbarAction: Equatable {
    case tool(CaptureTool)
    case color(InkColor)
    case microphone(Bool)
    case undo, record, copy, save, cancel

    static func shortcut(_ event: NSEvent) -> Self? {
        if event.keyCode == kVK_Escape { return .cancel }
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
        else { return nil }
        switch Int(event.keyCode) {
        case kVK_ANSI_C: return .copy
        case kVK_ANSI_S: return .save
        case kVK_ANSI_R: return .record
        case kVK_ANSI_Z: return .undo
        default: return nil
        }
    }
}

// Nonactivating panels can receive the same shortcut through either AppKit path.
class ShortcutPanel: NSPanel {
    var handleKey: ((NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handleKey?(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleKey?(event) == true || super.performKeyEquivalent(with: event)
    }
}

private enum ToolbarMetrics {
    static let buttonSize: CGFloat = 30
    static let padding: CGFloat = 6
    static let buttonRadius: CGFloat = 8
    static let borderWidth: CGFloat = 0.5
}

final class CaptureToolbar: NSView {
    private let stack = NSStackView()
    private let dialogs: CaptureDialogs
    private let perform: (ToolbarAction) -> Void
    private var tools: [CaptureTool: ToolbarButton] = [:]
    private var colorButton: ToolbarButton?
    private var undoButton: ToolbarButton?
    private var recordButton: ToolbarButton?
    private var microphoneButton: NSButton?
    private var ink: InkColor?

    init(
        video: Bool = false, recordMicrophone: Bool = true,
        dialogs: CaptureDialogs = CaptureDialogs(),
        perform: @escaping (ToolbarAction) -> Void
    ) {
        self.dialogs = dialogs
        self.perform = perform
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.backgroundColor = CapturePalette.surface.cgColor
        layer?.cornerRadius =
            ToolbarMetrics.buttonRadius + ToolbarMetrics.padding + ToolbarMetrics.borderWidth
        layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        layer?.borderWidth = ToolbarMetrics.borderWidth
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.28
        layer?.shadowOffset = CGSize(width: 0, height: -3)
        layer?.shadowRadius = 6

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        let padding = ToolbarMetrics.padding
        stack.edgeInsets = NSEdgeInsets(
            top: padding, left: padding, bottom: padding, right: padding)
        stack.autoresizingMask = [.width, .height]
        addSubview(stack)

        if !video {
            addEditingTools()
            update(tool: .selection, ink: .red, canUndo: false, recordMicrophone: recordMicrophone)
        }
        addExportButtons(video: video)

        let size = stack.fittingSize
        setFrameSize(size)
        stack.frame = bounds
    }

    private func addEditingTools() {
        for tool in CaptureTool.allCases {
            tools[tool] = addButton(tool.title, symbol: tool.symbol) { [weak self] in
                self?.perform(.tool(tool))
            }
        }
        addSeparator()
        colorButton = addButton(String(localized: "Color"), symbol: "square.fill") { [weak self] in
            self?.chooseColor()
        }
        undoButton = addButton(
            String(localized: "Undo (⌘Z)"), symbol: "arrow.uturn.backward"
        ) { [weak self] in self?.perform(.undo) }
        addSeparator()
        let record = addButton(
            String(localized: "Record video without sound (⌘R)"), symbol: "video"
        ) { [weak self] in
            self?.perform(.record)
        }
        recordButton = record
        stack.setCustomSpacing(4, after: record)
        addMicrophoneCheckbox()
        addSeparator()
    }

    private func addMicrophoneCheckbox() {
        let checkbox = NSButton(
            checkboxWithTitle: String(localized: "Voice"), target: self,
            action: #selector(toggleMicrophone(_:)))
        checkbox.font = .systemFont(ofSize: 12, weight: .medium)
        checkbox.controlSize = .small
        checkbox.toolTip = String(localized: "Record voice from the microphone")
        checkbox.setAccessibilityLabel(String(localized: "Record voice from the microphone"))
        checkbox.translatesAutoresizingMaskIntoConstraints = false
        checkbox.heightAnchor.constraint(equalToConstant: ToolbarMetrics.buttonSize).isActive = true
        stack.addArrangedSubview(checkbox)
        stack.setCustomSpacing(4, after: checkbox)
        microphoneButton = checkbox
    }

    @objc private func toggleMicrophone(_ sender: NSButton) {
        perform(.microphone(sender.state == .on))
    }

    private func addExportButtons(video: Bool) {
        let copy = addButton(
            String(localized: "Copy"), symbol: "document.on.document", width: 110, showTitle: true
        ) { [weak self] in
            self?.perform(.copy)
        }
        copy.toolTip = String(localized: "Copy (⌘C)")
        copy.emphasized = true
        let save = addButton(
            video ? String(localized: "Save…") : String(localized: "Save PNG (⌘S)"),
            symbol: "tray.and.arrow.down",
            width: video ? 118 : ToolbarMetrics.buttonSize, showTitle: video
        ) { [weak self] in self?.perform(.save) }
        addButton(String(localized: "Close (Esc)"), symbol: "xmark") { [weak self] in
            self?.perform(.cancel)
        }
        if video { save.toolTip = String(localized: "Save MP4 (⌘S)") }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(perform:)") }

    func update(tool: CaptureTool, ink: InkColor, canUndo: Bool, recordMicrophone: Bool) {
        for (item, button) in tools {
            button.selected = item == tool
            button.setAccessibilityValue(
                item == tool ? String(localized: "Selected") : String(localized: "Available"))
        }
        if self.ink != ink {
            colorButton?.image = swatch(ink)
            colorButton?.toolTip = String(localized: "Color: \(ink.title.lowercased())")
            colorButton?.setAccessibilityValue(ink.title)
        }
        self.ink = ink
        undoButton?.isEnabled = canUndo
        microphoneButton?.state = recordMicrophone ? .on : .off
        let recordTitle =
            recordMicrophone
            ? String(localized: "Record video with voice (⌘R)")
            : String(localized: "Record video without sound (⌘R)")
        recordButton?.toolTip = recordTitle
        recordButton?.setAccessibilityLabel(recordTitle)
    }

    @discardableResult
    private func addButton(
        _ title: String, symbol: String, width: CGFloat = ToolbarMetrics.buttonSize,
        showTitle: Bool = false, action: @escaping () -> Void
    ) -> ToolbarButton {
        let button = ToolbarButton(action: action)
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(configuration)
        button.imagePosition = showTitle ? .imageLeading : .imageOnly
        button.imageHugsTitle = showTitle
        button.title = showTitle ? title : ""
        button.font = .systemFont(ofSize: 12, weight: .semibold)
        button.toolTip = title
        button.setAccessibilityLabel(title)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: width).isActive = true
        button.heightAnchor.constraint(equalToConstant: ToolbarMetrics.buttonSize).isActive = true
        stack.addArrangedSubview(button)
        return button
    }

    private func addSeparator() {
        let container = NSView()
        let height: CGFloat = 20
        let line = NSView(
            frame: CGRect(
                x: 4, y: (ToolbarMetrics.buttonSize - height) / 2, width: 1, height: height))
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.2).cgColor
        container.addSubview(line)
        container.translatesAutoresizingMaskIntoConstraints = false
        container.widthAnchor.constraint(equalToConstant: 9).isActive = true
        container.heightAnchor.constraint(equalToConstant: ToolbarMetrics.buttonSize).isActive =
            true
        stack.addArrangedSubview(container)
    }

    private func chooseColor() {
        guard let button = colorButton else { return }
        let menu = NSMenu()
        for color in InkColor.allCases {
            let item = NSMenuItem(
                title: color.title, action: #selector(selectColor(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = color
            item.image = swatch(color)
            item.state = color == ink ? .on : .off
            menu.addItem(item)
        }
        dialogs.popUp(menu, button)
    }

    @objc private func selectColor(_ item: NSMenuItem) {
        guard let color = item.representedObject as? InkColor else { return }
        perform(.color(color))
    }

    private func swatch(_ color: InkColor) -> NSImage {
        NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let square = NSBezierPath(
                roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 2, yRadius: 2)
            color.value.setFill()
            square.fill()
            let outline =
                color == .black
                ? NSColor.white.withAlphaComponent(0.64)
                : NSColor.black.withAlphaComponent(0.55)
            outline.setStroke()
            square.lineWidth = 1
            square.stroke()
            return true
        }
    }
}

private final class ToolbarButton: NSButton {
    private let perform: () -> Void
    private var hoverArea: NSTrackingArea?
    private var hovered = false
    private var pressed = false
    var selected = false { didSet { refreshStyle() } }
    var emphasized = false { didSet { refreshStyle() } }

    init(action: @escaping () -> Void) {
        perform = action
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryPushIn)
        target = self
        self.action = #selector(activate)
        wantsLayer = true
        layer?.cornerRadius = ToolbarMetrics.buttonRadius
        refreshStyle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(action:)") }

    // The background fills the button's bounds, so layout must measure that same rectangle.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil)
        hoverArea = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        refreshStyle()
    }
    override func mouseExited(with event: NSEvent) {
        hovered = false
        refreshStyle()
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        pressed = flag
        refreshStyle()
    }

    @objc private func activate() { perform() }

    private func refreshStyle() {
        let background: NSColor
        if emphasized || selected {
            let fill = emphasized ? CapturePalette.copyButton : CapturePalette.selectedButton
            let shade: CGFloat = pressed ? 0.16 : hovered ? 0.07 : 0
            background = fill.blended(withFraction: shade, of: CapturePalette.surface) ?? fill
            contentTintColor = CapturePalette.accentForeground
        } else {
            background = NSColor.white.withAlphaComponent(pressed ? 0.20 : hovered ? 0.10 : 0)
            contentTintColor = .white
        }
        layer?.backgroundColor = background.cgColor
    }
}
