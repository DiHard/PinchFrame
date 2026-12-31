import AppKit
import Carbon.HIToolbox
import Testing

func canvas(width: Int = 240, height: Int = 160) throws -> CGContext {
    try #require(
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
}

func sampleDisplay() throws -> CapturedDisplay {
    let context = try canvas(width: 80, height: 60)
    let image = try #require(context.makeImage())
    return CapturedDisplay(
        displayID: 1, frame: CGRect(x: -40, y: 30, width: 40, height: 30), image: image)
}

@MainActor
func render(in bounds: CGRect, draw: () throws -> Void) throws -> NSBitmapImageRep {
    let output = try canvas(width: Int(bounds.width), height: Int(bounds.height))
    output.translateBy(x: 0, y: bounds.height)
    output.scaleBy(x: 1, y: -1)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: output, flipped: true)
    try draw()
    return NSBitmapImageRep(cgImage: try #require(output.makeImage()))
}

@MainActor
struct TwoDisplays {
    let session: CaptureSession
    let left: NSWindow
    let right: NSWindow

    init(
        dialogs: CaptureDialogs = CaptureDialogs(), system: CaptureSystem? = nil,
        onClose: @escaping () -> Void
    ) throws {
        let application = NSApplication.shared
        let display = try sampleDisplay()
        // Synthetic images and offscreen windows keep this test independent of the desktop.
        let first = CGRect(x: -100000, y: -100000, width: 40, height: 30)
        let second = first.offsetBy(dx: 40, dy: 0)
        let displays = [first, second].enumerated().map {
            CapturedDisplay(
                displayID: UInt32($0.offset + 1), frame: $0.element, image: display.image)
        }
        let session = CaptureSession(
            snapshots: displays, pointerLocation: second.origin, previousApplication: nil,
            system: system ?? CaptureSystem(dialogs: dialogs), onClose: onClose)
        self.session = session
        session.present()
        let panels = application.windows.filter {
            ($0.contentView as? CaptureView)?.delegate === session
        }
        #expect(panels.count == 2)
        left = try #require(panels.first { $0.frame == first })
        right = try #require(panels.first { $0.frame == second })
    }
}

// Send events directly to each view, without moving the system pointer.
@MainActor
func select(in view: CaptureView) throws {
    try drag(in: view, from: CGPoint(x: 5, y: 4), to: CGPoint(x: 25, y: 17))
}

@MainActor
func mouse(_ type: NSEvent.EventType, at point: CGPoint, in view: CaptureView) throws -> NSEvent {
    let window = try #require(view.window)
    let location = view.convert(point, to: nil)
    if type == .mouseEntered || type == .mouseExited {
        return try #require(
            NSEvent.enterExitEvent(
                with: type, location: location, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, trackingNumber: 0, userData: nil))
    }
    return try #require(
        NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 0))
}

@MainActor
func drag(in view: CaptureView, from start: CGPoint, to end: CGPoint) throws {
    view.mouseDown(with: try mouse(.leftMouseDown, at: start, in: view))
    view.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: view))
    view.mouseUp(with: try mouse(.leftMouseUp, at: end, in: view))
}

@MainActor
func expectPNG(in view: CaptureView, width: Int, height: Int) throws {
    let data = try view.png()
    let image = try #require(NSBitmapImageRep(data: data))
    #expect(image.pixelsWide == width)
    #expect(image.pixelsHigh == height)
}

@MainActor
func key(
    _ code: Int, _ character: String, modifiers: NSEvent.ModifierFlags = .command,
    in window: NSWindow
) throws -> NSEvent {
    try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: code == kVK_Escape ? [] : modifiers,
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: character, charactersIgnoringModifiers: character,
            isARepeat: false, keyCode: UInt16(code)))
}

// The system gives arrow keys characters and flags of their own.
@MainActor
func arrow(
    _ code: Int, _ modifiers: NSEvent.ModifierFlags = [], in window: NSWindow
) throws -> NSEvent {
    let characters = [
        kVK_UpArrow: "\u{F700}", kVK_DownArrow: "\u{F701}",
        kVK_LeftArrow: "\u{F702}", kVK_RightArrow: "\u{F703}"
    ]
    let character = try #require(characters[code])
    return try key(
        code, character, modifiers: modifiers.union([.function, .numericPad]), in: window)
}

@MainActor
final class TestSavePanel: CaptureSavePanel {
    var completion: (@MainActor (URL?) -> Void)?
    var cancelled = false

    func chooseDestination(_ completion: @escaping @MainActor (URL?) -> Void) {
        self.completion = completion
    }

    func cancelSave() { cancelled = true }
}

@MainActor
final class TestDialogs {
    var panels: [TestSavePanel] = []
    var errors: [String] = []
    var menu: NSMenu?

    var dialogs: CaptureDialogs {
        CaptureDialogs(
            activate: {},
            runModal: { alert in
                self.errors.append(alert.informativeText)
                return .alertFirstButtonReturn
            },
            popUp: { menu, _ in self.menu = menu },
            makeSavePanel: { name, type in
                #expect(type == .png)
                #expect(name.hasPrefix("Screenshot "))
                #expect(name.hasSuffix(".png"))
                let panel = TestSavePanel()
                self.panels.append(panel)
                return panel
            })
    }
}
