import AppKit

// A nonactivating capture panel takes keyboard focus without making this app active.
// Observe workspace switches for the lifetime of the app, including repeated captures.
@MainActor
final class ActivationMonitor: NSObject {
    private let center: NotificationCenter
    private let ownProcess: pid_t
    private let onSwitch: () -> Void

    init(center: NotificationCenter, ownProcess: pid_t, onSwitch: @escaping () -> Void) {
        self.center = center
        self.ownProcess = ownProcess
        self.onSwitch = onSwitch
        super.init()
        center.addObserver(
            self, selector: #selector(frontmostApplicationDidChange(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
    }

    func stop() {
        center.removeObserver(self)
    }

    @objc private func frontmostApplicationDidChange(_ notification: Notification) {
        guard
            let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication,
            application.processIdentifier != ownProcess
        else { return }
        onSwitch()
    }
}
