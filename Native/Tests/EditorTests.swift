import AppKit
import Carbon.HIToolbox
import Testing

@MainActor
private struct Editor {
    let board = NSPasteboard.withUniqueName()
    let dialogs = TestDialogs()
    let session: CaptureSession
    let view: CaptureView
    let window: NSWindow
    let toolbar: CaptureToolbar

    init(scale: Int = 1) throws {
        _ = NSApplication.shared
        let image = try canvas(width: 720 * scale, height: 480 * scale)
        image.setFillColor(NSColor.white.cgColor)
        image.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let frame = CGRect(x: -300000, y: -300000, width: 720, height: 480)
        let display = CapturedDisplay(
            displayID: 1, frame: frame, image: try #require(image.makeImage()))
        let system = CaptureSystem(clipboard: CaptureClipboard(board), dialogs: dialogs.dialogs)
        let session = CaptureSession(
            snapshots: [display], pointerLocation: frame.origin, previousApplication: nil,
            system: system, onClose: {})
        self.session = session
        session.present()
        let view = try #require(
            NSApp.windows.compactMap { $0.contentView as? CaptureView }
                .first { $0.delegate === session })
        self.view = view
        window = try #require(view.window)
        toolbar = try #require(view.subviews.compactMap { $0 as? CaptureToolbar }.first)
    }

    func close() {
        session.close(restoreFocus: false)
        board.releaseGlobally()
    }

    func selectArea() throws {
        try drag(in: view, from: CGPoint(x: 50, y: 40), to: CGPoint(x: 350, y: 200))
        view.layoutSubtreeIfNeeded()
        #expect(!toolbar.isHidden)
    }

    func button(_ title: String) throws -> NSButton {
        let buttons = toolbar.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }
        return try #require(buttons.first { $0.toolTip == title })
    }

    func click(_ title: String) throws {
        let button = try button(title)
        try #require(button.isEnabled)
        try #require(button.sendAction(button.action, to: button.target))
    }

    func type(_ text: String) throws -> NSTextField {
        let start = CGPoint(x: 80, y: 60)
        try drag(in: view, from: start, to: start)
        let field = try #require(view.subviews.compactMap { $0 as? NSTextField }.first)
        let input = try #require(field.currentEditor())
        input.string = text
        return field
    }

    func press(_ arrows: Int..., modifiers: NSEvent.ModifierFlags = []) throws {
        for code in arrows { window.sendEvent(try arrow(code, modifiers, in: window)) }
    }

    func area() throws -> CGRect { try view.videoRegion().configuration.sourceRect }

    func pixel(_ column: Int, _ row: Int) throws -> NSColor {
        let image = try #require(NSBitmapImageRep(data: view.png()))
        return try #require(image.colorAt(x: column, y: row)?.usingColorSpace(.sRGB))
    }
}

@MainActor @Test func copyExportsTheMarkedSelectionAndClosesOnlyOnSuccess() throws {
    let editor = try Editor()
    defer { editor.close() }
    let copy = try key(kVK_ANSI_C, "c", in: editor.window)
    #expect(!editor.view.handleKey(copy))
    editor.session.captureViewRequestedCopy(editor.view)
    #expect(editor.dialogs.errors == ["Select an area of the screen."])
    #expect(editor.window.isVisible)
    #expect(editor.board.data(forType: .png) == nil)

    try editor.selectArea()
    try editor.click("Line")
    try drag(in: editor.view, from: CGPoint(x: 80, y: 80), to: CGPoint(x: 180, y: 80))
    let expected = try editor.view.png()
    let line = try editor.pixel(90, 40)
    #expect(line.redComponent > 0.8 && line.greenComponent < 0.4)
    editor.window.sendEvent(copy)
    #expect(!editor.window.isVisible)
    #expect(editor.board.data(forType: .png) == expected)
    #expect(editor.dialogs.errors.count == 1)
}

@MainActor @Test(arguments: [1, 2])
func paletteAndUndoPreserveOlderShapesInThePNG(scale: Int) throws {
    let editor = try Editor(scale: scale)
    defer { editor.close() }
    try editor.selectArea()
    let blank = try editor.view.png()
    let undo = try editor.button("Undo (⌘Z)")
    #expect(!undo.isEnabled)
    try editor.click("Rectangle")
    try drag(in: editor.view, from: CGPoint(x: 250, y: 170), to: CGPoint(x: 100, y: 70))
    let rectangle = try editor.view.png()
    #expect(undo.isEnabled)
    let border = try editor.pixel(90 * scale, 30 * scale)
    #expect(border.redComponent > 0.8 && border.greenComponent < 0.4)
    #expect(try editor.pixel(90 * scale, 50 * scale).greenComponent > 0.95)

    try editor.click("Color: red")
    let palette = try #require(editor.dialogs.menu)
    #expect(
        palette.items.map(\.title) == [
            "Red", "Orange", "Yellow", "Green", "Blue", "White", "Black"
        ])
    #expect(palette.items.allSatisfy { $0.image != nil })
    #expect(palette.items.filter { $0.state == .on }.map(\.title) == ["Red"])
    let blue = try #require(palette.item(withTitle: "Blue"))
    palette.performActionForItem(at: palette.index(of: blue))
    try editor.click("Color: blue")
    let newPalette = try #require(editor.dialogs.menu)
    #expect(newPalette.items.filter { $0.state == .on }.map(\.title) == ["Blue"])
    try editor.click("Arrow")
    try drag(in: editor.view, from: CGPoint(x: 120, y: 110), to: CGPoint(x: 220, y: 110))
    let shaft = try editor.pixel(100 * scale, 70 * scale)
    let head = try editor.pixel(161 * scale, 75 * scale)
    #expect(shaft.blueComponent > 0.9 && shaft.redComponent < 0.4)
    #expect(head.blueComponent > head.redComponent)
    #expect(try editor.pixel(90 * scale, 30 * scale) == border)
    let event = try key(kVK_ANSI_Z, "z", in: editor.window)
    #expect(editor.window.performKeyEquivalent(with: event))
    #expect(try editor.view.png() == rectangle)
    try editor.click("Undo (⌘Z)")
    #expect(try editor.view.png() == blank)
    #expect(!undo.isEnabled)
}

@MainActor @Test func markerLeavesATranslucentDotOrStrokeAndClipsAtTheEdge() throws {
    let editor = try Editor()
    defer { editor.close() }
    try editor.selectArea()
    try editor.click("Highlighter")
    let point = CGPoint(x: 100, y: 60)
    try drag(in: editor.view, from: point, to: point)
    let dot = try editor.pixel(50, 20)
    #expect(dot.redComponent > 0.9)
    #expect((0.55...0.8).contains(dot.greenComponent))
    #expect(try editor.pixel(50, 28).greenComponent > 0.95)
    try drag(in: editor.view, from: CGPoint(x: 110, y: 90), to: CGPoint(x: 700, y: 90))
    #expect(try editor.pixel(299, 50) == dot)
    try expectPNG(in: editor.view, width: 300, height: 160)
    try editor.click("Undo (⌘Z)")
    #expect(try editor.pixel(50, 20) == dot)
    #expect(try editor.pixel(299, 50).greenComponent > 0.95)
}

@MainActor @Test(arguments: [1, 2])
func returnRendersTrimmedTextAtTheClickAndUndoRemovesIt(scale: Int) throws {
    let editor = try Editor(scale: scale)
    defer { editor.close() }
    try editor.selectArea()
    let blank = try editor.view.png()
    try editor.click("Text")
    let field = try editor.type("   АБ  ")
    let input = try #require(field.currentEditor() as? NSTextView)
    let other = #selector(NSResponder.moveRight(_:))
    #expect(field.delegate?.control?(field, textView: input, doCommandBy: other) == false)
    #expect(field.superview === editor.view)
    #expect(!editor.view.handleKey(try key(kVK_ANSI_C, "c", in: editor.window)))
    #expect(editor.board.data(forType: .png) == nil)
    let enter = #selector(NSResponder.insertNewline(_:))
    #expect(field.delegate?.control?(field, textView: input, doCommandBy: enter) == true)
    #expect(field.superview == nil)
    #expect(editor.window.firstResponder === editor.view)
    let text = try editor.view.png()
    let pixels = try #require(NSBitmapImageRep(data: text))
    var redPixels = 0
    for row in (20 * scale)..<(44 * scale) {
        for column in (30 * scale)..<(55 * scale) {
            let color = try #require(pixels.colorAt(x: column, y: row)?.usingColorSpace(.sRGB))
            if color.redComponent > 0.8 && color.greenComponent < 0.5 { redPixels += 1 }
        }
    }
    #expect(redPixels > 20 * scale * scale)
    try editor.click("Undo (⌘Z)")
    #expect(try editor.view.png() == blank)
    let second = try editor.type("АБ")
    second.delegate?.controlTextDidEndEditing?(
        Notification(name: NSControl.textDidEndEditingNotification, object: second))
    #expect(try editor.view.png() == text)
}

@MainActor @Test func escapeCancelsOnlyTheTextBeingEditedAndBlankTextLeavesNoUndoStep() throws {
    let editor = try Editor()
    defer { editor.close() }
    try editor.selectArea()
    let original = try editor.view.png()
    try editor.click("Text")
    let field = try editor.type("Не сохранять")
    let cancel = try key(kVK_Escape, "\u{1B}", in: editor.window)
    #expect(editor.view.handleKey(cancel))
    #expect(editor.window.isVisible)
    #expect(field.superview == nil)
    #expect(try editor.view.png() == original)
    _ = try editor.type("   ")
    try editor.click("Selection")
    #expect(try !editor.button("Undo (⌘Z)").isEnabled)
    #expect(try editor.view.png() == original)
    #expect(editor.view.handleKey(cancel))
    #expect(!editor.window.isVisible)
}

@MainActor @Test func movingAndResizingKeepThePNGAndVideoRegionAligned() throws {
    let editor = try Editor(scale: 2)
    defer { editor.close() }
    let view = editor.view
    let start = CGPoint(x: 50, y: 40)
    let end = CGPoint(x: 350, y: 200)
    let down = try mouse(.leftMouseDown, at: start, in: view)
    #expect(view.acceptsFirstMouse(for: down))
    view.mouseDown(with: down)
    view.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: view))
    view.layoutSubtreeIfNeeded()
    #expect(editor.toolbar.isHidden)
    view.mouseUp(with: try mouse(.leftMouseUp, at: end, in: view))
    view.layoutSubtreeIfNeeded()
    #expect(editor.toolbar.frame.minY > end.y)
    try drag(in: view, from: CGPoint(x: 150, y: 110), to: CGPoint(x: 180, y: 150))
    let moved = try view.videoRegion()
    #expect(moved.configuration.sourceRect == CGRect(x: 80, y: 80, width: 300, height: 160))
    try expectPNG(in: view, width: 600, height: 320)
    try drag(in: view, from: CGPoint(x: 384, y: 160), to: CGPoint(x: 424, y: 150))
    try drag(in: view, from: CGPoint(x: 80, y: 80), to: CGPoint(x: 60, y: 50))
    let resized = try view.videoRegion()
    #expect(resized.configuration.sourceRect == CGRect(x: 60, y: 50, width: 360, height: 190))
    #expect(resized.configuration.width == 720)
    #expect(resized.configuration.height == 380)
    try expectPNG(in: view, width: 720, height: 380)
    editor.session.displayChanged()
    #expect(!editor.window.isVisible)
}

@MainActor @Test(arguments: [1, 2])
func arrowKeysMoveTheWholeAreaByOnePixelOrFartherWithShift(scale: Int) throws {
    let editor = try Editor(scale: scale)
    defer { editor.close() }
    try editor.selectArea()
    let pixel = 1 / CGFloat(scale)
    try editor.press(kVK_RightArrow, kVK_RightArrow, kVK_DownArrow)
    #expect(try editor.area() == CGRect(x: 50 + 2 * pixel, y: 40 + pixel, width: 300, height: 160))
    try editor.press(kVK_LeftArrow, kVK_UpArrow, kVK_UpArrow)
    #expect(try editor.area() == CGRect(x: 50 + pixel, y: 40 - pixel, width: 300, height: 160))
    try editor.press(kVK_RightArrow, kVK_RightArrow, kVK_DownArrow, modifiers: .shift)
    #expect(try editor.area() == CGRect(x: 70 + pixel, y: 50 - pixel, width: 300, height: 160))

    // At the border of the display the area stops and keeps its size.
    for _ in 0..<10 { try editor.press(kVK_LeftArrow, kVK_UpArrow, modifiers: .shift) }
    #expect(try editor.area() == CGRect(x: 0, y: 0, width: 300, height: 160))
    try expectPNG(in: editor.view, width: 300 * scale, height: 160 * scale)
}

@MainActor @Test func arrowKeysWaitForTheMouseAndStayInTheTextField() throws {
    let editor = try Editor()
    defer { editor.close() }
    let view = editor.view
    let left = try arrow(kVK_LeftArrow, in: editor.window)
    #expect(!view.handleKey(left))
    try editor.selectArea()
    #expect(!view.handleKey(try arrow(kVK_LeftArrow, .command, in: editor.window)))
    let point = CGPoint(x: 200, y: 120)
    view.mouseDown(with: try mouse(.leftMouseDown, at: point, in: view))
    #expect(!view.handleKey(left))
    view.mouseUp(with: try mouse(.leftMouseUp, at: point, in: view))
    try editor.click("Text")
    _ = try editor.type("АБ")
    #expect(!view.handleKey(left))
    #expect(try editor.area() == CGRect(x: 50, y: 40, width: 300, height: 160))
}

@MainActor @Test func leavingTheViewClearsHoverButKeepsAnEdgeBeingDragged() throws {
    let editor = try Editor()
    defer { editor.close() }
    try editor.selectArea()
    let view = editor.view
    let edge = CGPoint(x: 50, y: 120)
    func highlighted() throws -> Bool {
        let image = try render(in: view.bounds) { view.draw(view.bounds) }
        let color = try #require(image.colorAt(x: 50, y: 120)?.usingColorSpace(.sRGB))
        return color.redComponent > color.blueComponent
    }
    view.updateTrackingAreas()
    view.updateTrackingAreas()
    #expect(view.trackingAreas.filter { $0.owner === view }.count == 1)
    let entered = try mouse(.mouseEntered, at: edge, in: view)
    let exited = try mouse(.mouseExited, at: CGPoint(x: -1, y: 120), in: view)
    view.mouseEntered(with: entered)
    #expect(try highlighted())
    view.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: 350, y: 120), in: view))
    #expect(try !highlighted())
    view.cursorUpdate(with: entered)
    #expect(try highlighted())
    view.mouseExited(with: exited)
    #expect(try !highlighted())
    view.mouseDown(with: try mouse(.leftMouseDown, at: edge, in: view))
    view.mouseExited(with: exited)
    #expect(try highlighted())
    view.mouseUp(with: try mouse(.leftMouseUp, at: edge, in: view))
    view.mouseExited(with: exited)
    #expect(try !highlighted())
    try editor.click("Close (Esc)")
    #expect(!editor.window.isVisible)
}

@MainActor @Test func savePanelBlocksCopyUntilTheUserReturnsToTheSelection() throws {
    let editor = try Editor()
    defer { editor.close() }
    try editor.selectArea()
    try editor.click("Save PNG (⌘S)")
    let cancel = try #require(editor.dialogs.panels.first?.completion)
    editor.session.captureViewRequestedCopy(editor.view)
    #expect(editor.board.data(forType: .png) == nil)
    cancel(nil)
    #expect(editor.window.isVisible)
    let expected = try editor.view.png()
    try editor.click("Copy (⌘C)")
    #expect(editor.board.data(forType: .png) == expected)
    #expect(!editor.window.isVisible)
    #expect(editor.dialogs.errors.isEmpty)
}

@MainActor @Test func hoveringAndPressingTheToolbarDoNotChangeTheSelectedTool() throws {
    let editor = try Editor()
    defer { editor.close() }
    try editor.selectArea()
    let button = try editor.button("Text")
    let selection = try editor.button("Selection")
    button.updateTrackingAreas()
    button.updateTrackingAreas()
    #expect(button.trackingAreas.filter { $0.owner === button }.count == 1)
    let background = try #require(button.layer?.backgroundColor)
    let active = try #require(selection.layer?.backgroundColor)
    let point = button.convert(CGPoint(x: 10, y: 10), to: editor.view)
    button.mouseEntered(with: try mouse(.mouseEntered, at: point, in: editor.view))
    let hover = try #require(button.layer?.backgroundColor)
    #expect(hover.alpha > background.alpha)
    button.highlight(true)
    let pressed = try #require(button.layer?.backgroundColor)
    #expect(pressed.alpha > hover.alpha)
    button.highlight(false)
    #expect(button.layer?.backgroundColor == hover)
    button.mouseExited(with: try mouse(.mouseExited, at: .zero, in: editor.view))
    #expect(button.layer?.backgroundColor == background)
    #expect(selection.layer?.backgroundColor == active)
    try editor.click("Text")
    #expect(button.layer?.backgroundColor == active)
    #expect(selection.layer?.backgroundColor == background)
}
