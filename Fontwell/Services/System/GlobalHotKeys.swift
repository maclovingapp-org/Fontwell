import AppKit
import Carbon
import Foundation

/// A keyboard shortcut stored in settings.
struct KeyShortcut: Codable, Hashable, Sendable {
    var keyCode: UInt32
    /// Carbon modifier flags (cmdKey, optionKey, controlKey, shiftKey).
    var modifiers: UInt32
    var characters: String

    var displayString: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + characters.uppercased()
    }

    init(keyCode: UInt32, modifiers: UInt32, characters: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.characters = characters
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        // Require at least one of ⌘, ⌥ or ⌃ so a global shortcut can't swallow plain typing.
        guard carbon & UInt32(cmdKey | optionKey | controlKey) != 0 else { return nil }
        let characters = event.charactersIgnoringModifiers ?? ""
        guard !characters.isEmpty else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: carbon, characters: characters == " " ? "Space" : characters)
    }

    static func load(_ key: String) -> KeyShortcut? {
        guard let data = UserDefaults.fontwell.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(KeyShortcut.self, from: data)
    }

    static func save(_ shortcut: KeyShortcut?, _ key: String) {
        if let shortcut, let data = try? JSONEncoder().encode(shortcut) {
            UserDefaults.fontwell.set(data, forKey: key)
        } else {
            UserDefaults.fontwell.removeObject(forKey: key)
        }
    }
}

/// Registers system-wide shortcuts with the Carbon Event Manager. This does not require the
/// Accessibility permission.
@MainActor
final class GlobalHotKeyCenter {
    static let shared = GlobalHotKeyCenter()

    enum Action: UInt32, CaseIterable {
        case showFontwell = 1
        case checkMissingFonts = 2

        var settingsKey: String {
            switch self {
            case .showFontwell: SettingsKey.showFontwellHotKey
            case .checkMissingFonts: SettingsKey.manualCheckHotKey
            }
        }
    }

    private var references: [Action: EventHotKeyRef] = [:]
    private var handlers: [Action: @MainActor () -> Void] = [:]
    private var eventHandler: EventHandlerRef?
    private(set) var failures: Set<Action> = []

    private init() {}

    func setHandler(_ action: Action, _ handler: @escaping @MainActor () -> Void) {
        handlers[action] = handler
    }

    func installIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let id = hotKeyID.id
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let action = GlobalHotKeyCenter.Action(rawValue: id) { GlobalHotKeyCenter.shared.handlers[action]?() }
                }
            }
            return noErr
        }, 1, &spec, nil, &eventHandler)
    }

    /// Re-registers every configured shortcut from settings.
    func reloadFromSettings() {
        installIfNeeded()
        for action in Action.allCases { register(action, KeyShortcut.load(action.settingsKey)) }
    }

    func register(_ action: Action, _ shortcut: KeyShortcut?) {
        if let existing = references[action] {
            UnregisterEventHotKey(existing)
            references[action] = nil
        }
        failures.remove(action)
        guard let shortcut else { return }
        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x46_57_4C_4C), id: action.rawValue) // 'FWLL'
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &reference)
        if status == noErr, let reference {
            references[action] = reference
        } else {
            failures.insert(action)
            Log.app.error("Could not register global shortcut (status \(status))")
        }
    }
}
