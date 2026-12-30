import AppKit

@main
enum PinchFrame {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let delegate = ScreenshotApplication(statusButton: item.button)
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime((delegate, item)) { application.run() }
    }
}
