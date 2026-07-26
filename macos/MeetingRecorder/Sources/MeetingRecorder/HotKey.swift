import Carbon.HIToolbox
import Foundation

/// A thin Swift wrapper around the Carbon global hot-key API.
///
/// Registers a system-wide keyboard shortcut with `RegisterEventHotKey` and
/// invokes `handler` on the main thread whenever the shortcut is pressed.
/// The registration is torn down automatically on `deinit`.
///
/// A static registry routes the C-style Carbon event-handler callback back to
/// the owning `HotKey` instance via a unique hot-key id.
final class HotKey {

    // MARK: - Static routing infrastructure

    /// Maps a hot-key id -> the instance that should receive its callback.
    private static var registry: [UInt32: HotKey] = [:]

    /// Monotonically increasing id used to uniquely identify each hot key.
    private static var nextID: UInt32 = 1

    /// A single, process-wide Carbon event handler shared by all hot keys.
    private static var eventHandler: EventHandlerRef?

    /// Four-char code used as the hot-key signature ("MRHK").
    private static let signature: OSType = {
        let chars: [Character] = ["M", "R", "H", "K"]
        return chars.reduce(0) { ($0 << 8) + OSType($1.asciiValue ?? 0) }
    }()

    /// Installs the shared Carbon event handler exactly once.
    private static func installSharedHandlerIfNeeded() {
        guard eventHandler == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        InstallEventHandler(
            GetEventDispatcherTarget(),
            { (_, event, _) -> OSStatus in
                guard let event = event else { return OSStatus(eventNotHandledErr) }

                var hkID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard status == noErr else { return status }

                if let hotKey = HotKey.registry[hkID.id] {
                    hotKey.handler()
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            &eventHandler
        )
    }

    // MARK: - Instance state

    private let id: UInt32
    private var hotKeyRef: EventHotKeyRef?
    private let handler: () -> Void

    // MARK: - Init / Deinit

    /// Registers a global hot key.
    ///
    /// - Parameters:
    ///   - keyCode: Virtual key code (e.g. `15` for "R").
    ///   - modifiers: Carbon modifier mask, e.g. `UInt32(optionKey | cmdKey)`.
    ///   - handler: Closure invoked on the main thread when the shortcut fires.
    init(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) {
        self.handler = handler

        HotKey.installSharedHandlerIfNeeded()

        let assignedID = HotKey.nextID
        HotKey.nextID += 1
        self.id = assignedID

        let hotKeyID = EventHotKeyID(signature: HotKey.signature, id: assignedID)

        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &ref
        )

        if status == noErr {
            self.hotKeyRef = ref
            HotKey.registry[assignedID] = self
        }
    }

    deinit {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
        }
        HotKey.registry.removeValue(forKey: id)
    }
}
