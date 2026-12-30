import AppKit
import Carbon.HIToolbox

enum CaptureShortcut: UInt32 {
    case standard = 1
    case temporary = 2

    var modifiers: NSEvent.ModifierFlags {
        switch self {
        case .standard: [.command, .shift]
        case .temporary: [.command, .shift, .option]
        }
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .standard: UInt32(cmdKey | shiftKey)
        case .temporary: UInt32(cmdKey | shiftKey | optionKey)
        }
    }
}

@MainActor
final class GlobalShortcut {
    // A successful Carbon registration owns one key until its release callback runs.
    typealias RegisterKey = @MainActor (UInt32, UInt32, EventHotKeyID) -> (() -> Void)?

    private var handler: EventHandlerRef?
    private let registerKey: RegisterKey
    private var releaseKey: (() -> Void)?
    private let perform: () -> Void
    private(set) var active: CaptureShortcut?
    private static let signature: OSType = 0x504E_4346  // PNCF

    init(registerKey: @escaping RegisterKey, perform: @escaping () -> Void) {
        self.registerKey = registerKey
        self.perform = perform
        var event = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                let status = GetEventParameter(
                    event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
                guard status == noErr else { return status }
                let shortcut = Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue()
                return MainActor.assumeIsolated { shortcut.handle(key) }
            }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    static func registerSystemKey(
        code: UInt32, modifiers: UInt32, identifier: EventHotKeyID
    ) -> (() -> Void)? {
        var newKey: EventHotKeyRef?
        let status = RegisterEventHotKey(
            code, modifiers, identifier, GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive),
            &newKey)
        guard status == noErr, let newKey else { return nil }
        return { UnregisterEventHotKey(newKey) }
    }

    func handle(_ key: EventHotKeyID) -> OSStatus {
        guard key.signature == Self.signature, key.id == active?.rawValue else {
            return OSStatus(eventNotHandledErr)
        }
        perform()
        return OSStatus(noErr)
    }

    @discardableResult
    func register(_ shortcut: CaptureShortcut) -> Bool {
        guard handler != nil else { return false }
        if active == shortcut { return true }
        let identifier = EventHotKeyID(signature: Self.signature, id: shortcut.rawValue)
        // Keep the fallback working until the preferred key is available.
        guard let release = registerKey(UInt32(kVK_ANSI_9), shortcut.carbonModifiers, identifier)
        else { return false }
        releaseKey?()
        releaseKey = release
        active = shortcut
        return true
    }

    func stop() {
        releaseKey?()
        if let handler { RemoveEventHandler(handler) }
        releaseKey = nil
        handler = nil
        active = nil
    }
}
