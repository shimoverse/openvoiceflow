import AppKit
import Carbon.HIToolbox

/// Register a single chord with macOS. The listen-only dictation tap cannot
/// suppress a host app's Paste Without Formatting, which would paste twice.
enum PasteShortcut: String, CaseIterable {
    case off, commandShiftV, controlOptionV

    static let preference = "pasteLastDictationShortcut"

    var label: String {
        switch self {
        case .off: return "Off"
        case .commandShiftV: return "⌘⇧V"
        case .controlOptionV: return "⌃⌥V"
        }
    }

    var modifiers: UInt32? {
        switch self {
        case .off: return nil
        case .commandShiftV: return UInt32(cmdKey | shiftKey)
        case .controlOptionV: return UInt32(controlKey | optionKey)
        }
    }

    func conflicts(with hotkey: Hotkey) -> Bool {
        switch self {
        case .off: return false
        case .commandShiftV: return hotkey == .leftCommand || hotkey == .rightCommand
        case .controlOptionV: return [.leftOption, .rightOption, .rightControl].contains(hotkey)
        }
    }
}

@MainActor
final class PasteShortcutRegistration {
    private static let signature: OSType = 0x4F564650 // OVFP
    private var identifier: UInt32 = 0
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var held = false
    var onPress: () -> Void = {}

    func stop() {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
        registration = nil
        handler = nil
        held = false
    }

    deinit {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
    }

    func configure(_ choice: PasteShortcut, hotkey: Hotkey) -> String? {
        stop()
        guard let modifiers = choice.modifiers else { return nil }
        guard !choice.conflicts(with: hotkey) else {
            return "This shortcut uses your dictation key. Choose a different shortcut."
        }
        identifier &+= 1
        let events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let target = GetApplicationEventTarget()
        let installed = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                    EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr else {
                return OSStatus(eventNotHandledErr)
            }
            let owner = Unmanaged<PasteShortcutRegistration>.fromOpaque(context).takeUnretainedValue()
            return MainActor.assumeIsolated {
                guard key.signature == PasteShortcutRegistration.signature, key.id == owner.identifier,
                      owner.registration != nil else { return OSStatus(eventNotHandledErr) }
                owner.handle(pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed))
                return noErr
            }
        }, events.count, events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let key = EventHotKeyID(signature: Self.signature, id: identifier)
        guard installed == noErr,
              RegisterEventHotKey(UInt32(kVK_ANSI_V), modifiers, key, target, OptionBits(kEventHotKeyExclusive), &registration) == noErr else {
            stop()
            return "macOS couldn’t register \(choice.label). Another app may use it. Choose another shortcut."
        }
        return nil
    }

    func handle(pressed: Bool) {
        guard pressed != held else { return }
        held = pressed
        if pressed { onPress() }
    }
}
