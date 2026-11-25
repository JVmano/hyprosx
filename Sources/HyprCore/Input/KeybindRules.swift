import Foundation

/// Pure rules the Keybinds pane applies when the owner records a new key combination.
public enum KeybindRules {
    private static let modifierKeyCodes: Set<UInt16> = [0x36, 0x37, 0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F]

    private static let bareAllowed: Set<UInt16> = {
        let names = (1...20).map { "f\($0)" }
            + ["left", "right", "up", "down", "home", "end", "page_up", "page_down", "return", "tab", "space", "delete"]
        return Set(names.compactMap(Keysym.keyCode(for:)))
    }()

    private static let systemShortcuts: [(modifiers: Modifiers, key: String, text: String)] = [
        ([.command], "tab", "macOS uses Cmd+Tab to switch apps"),
        ([.command], "space", "macOS uses Cmd+Space to open Spotlight"),
        ([.control, .command], "q", "macOS uses Ctrl+Cmd+Q to lock the screen"),
        ([.control, .command], "f", "macOS uses Ctrl+Cmd+F to enter full screen"),
        ([.command, .shift], "3", "macOS uses Cmd+Shift+3 to capture the screen"),
        ([.command, .shift], "4", "macOS uses Cmd+Shift+4 to capture a selection"),
        ([.command, .shift], "5", "macOS uses Cmd+Shift+5 to open the screenshot tools"),
    ]

    private static let keyLabels: [UInt16: String] = {
        let named = ["left": "←", "right": "→", "up": "↑", "down": "↓", "return": "Return", "page_up": "Page Up", "page_down": "Page Down"]
        return Dictionary(uniqueKeysWithValues: named.compactMap { name, label in Keysym.keyCode(for: name).map { ($0, label) } })
    }()

    private static let modifierLabels: [(Modifiers, String)] = [
        (.control, "⌃"), (.option, "⌥"), (.command, "⌘"), (.shift, "⇧"), (.function, "fn"),
    ]

    /// Binds in `binds` that already use `modifiers` + `keyCode` in the same submap and press or release kind, excluding `bind` itself.
    public static func conflicts(for bind: Bind, modifiers: Modifiers, keyCode: UInt16, in binds: [Bind]) -> [Bind] {
        binds.filter {
            $0.location != bind.location && $0.submap == bind.submap && $0.modifiers == modifiers
                && $0.trigger == .key(keyCode) && $0.flags.contains(.release) == bind.flags.contains(.release)
        }
    }

    /// Whether the recorded combination can become a key bind: never a modifier key itself, never fn on a key, and a bare key only from a short list.
    public static func isAllowed(modifiers: Modifiers, keyCode: UInt16) -> Bool {
        guard !modifierKeyCodes.contains(keyCode), !modifiers.contains(.function) else { return false }
        return !modifiers.isEmpty || bareAllowed.contains(keyCode)
    }

    /// The macOS shortcut the combination shadows, as a warning sentence, or nil.
    public static func systemShortcut(modifiers: Modifiers, keyCode: UInt16) -> String? {
        systemShortcuts.first { $0.modifiers == modifiers && Keysym.keyCode(for: $0.key) == keyCode }?.text
    }

    /// Key cap labels: modifiers in the order control, option, command, shift, fn, then the key.
    public static func displayKeys(modifiers: Modifiers, trigger: BindTrigger) -> [String] {
        modifierLabels.filter { modifiers.contains($0.0) }.map(\.1) + [label(for: trigger)]
    }

    private static func label(for trigger: BindTrigger) -> String {
        switch trigger {
        case .mouse(let button): return "mouse \(button)"
        case .scroll(let direction): return "scroll \(direction.rawValue)"
        case .catchall: return "any key"
        case .key(let code):
            if let label = keyLabels[code] { return label }
            guard let name = Keysym.name(for: code) else { return "key \(code)" }
            if name.count == 1 || (name.hasPrefix("f") && Int(name.dropFirst()) != nil) { return name.uppercased() }
            return name.capitalized
        }
    }
}
