import Foundation

/// Parses shortcuts written as text ("cmd+shift+t", "command t", "⌘W", "control left arrow").
public enum KeyComboParser {
    /// ANSI virtual key codes (kVK_ANSI_*) for letters and digits.
    static let letters: [Character: UInt16] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07, "c": 0x08, "v": 0x09,
        "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10, "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14,
        "4": 0x15, "6": 0x16, "5": 0x17, "9": 0x19, "7": 0x1A, "8": 0x1C, "0": 0x1D, "o": 0x1F, "u": 0x20, "i": 0x22,
        "p": 0x23, "l": 0x25, "j": 0x26, "k": 0x28, "n": 0x2D, "m": 0x2E,
        "=": 0x18, "-": 0x1B, "]": 0x1E, "[": 0x21, "'": 0x27, ";": 0x29, "\\": 0x2A, ",": 0x2B, "/": 0x2C, ".": 0x2F, "`": 0x32,
    ]

    /// Named keys (lowercased, spaces removed).
    static let named: [String: (UInt16, String)] = [
        "space": (0x31, "Space"), "spacebar": (0x31, "Space"),
        "return": (0x24, "↩"), "enter": (0x24, "↩"),
        "tab": (0x30, "⇥"), "escape": (0x35, "Esc"), "esc": (0x35, "Esc"),
        "delete": (0x33, "⌫"), "backspace": (0x33, "⌫"), "forwarddelete": (0x75, "⌦"),
        "left": (0x7B, "←"), "leftarrow": (0x7B, "←"), "←": (0x7B, "←"),
        "right": (0x7C, "→"), "rightarrow": (0x7C, "→"), "→": (0x7C, "→"),
        "down": (0x7D, "↓"), "downarrow": (0x7D, "↓"), "↓": (0x7D, "↓"),
        "up": (0x7E, "↑"), "uparrow": (0x7E, "↑"), "↑": (0x7E, "↑"),
        "pageup": (0x74, "Page Up"), "pagedown": (0x79, "Page Down"), "home": (0x73, "Home"), "end": (0x77, "End"),
        "plus": (0x18, "="), "equals": (0x18, "="), "minus": (0x1B, "-"), "comma": (0x2B, ","), "period": (0x2F, "."),
        "f1": (0x7A, "F1"), "f2": (0x78, "F2"), "f3": (0x63, "F3"), "f4": (0x76, "F4"), "f5": (0x60, "F5"), "f6": (0x61, "F6"),
        "f7": (0x62, "F7"), "f8": (0x64, "F8"), "f9": (0x65, "F9"), "f10": (0x6D, "F10"), "f11": (0x67, "F11"), "f12": (0x6F, "F12"),
    ]

    static let modifierWords: [String: WritableKeyPath<KeyCombo, Bool>] = [
        "cmd": \.command, "command": \.command, "⌘": \.command,
        "opt": \.option, "option": \.option, "alt": \.option, "⌥": \.option,
        "ctrl": \.control, "control": \.control, "⌃": \.control,
        "shift": \.shift, "⇧": \.shift,
    ]

    public static func parse(_ text: String) -> KeyCombo? {
        var s = text.lowercased()
        for symbol in ["⌘", "⌥", "⌃", "⇧"] { s = s.replacingOccurrences(of: symbol, with: " \(symbol) ") }
        let tokens = s.split(whereSeparator: { " +-_".contains($0) && $0 != "-" || $0 == " " || $0 == "+" })
            .map(String.init).filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return nil }

        var combo = KeyCombo(keyCode: 0, keyLabel: "")
        var keyTokens: [String] = []
        for token in tokens {
            if let path = modifierWords[token] { combo[keyPath: path] = true } else { keyTokens.append(token) }
        }
        let key = keyTokens.joined()
        if let (code, label) = named[key] {
            combo.keyCode = code
            combo.keyLabel = label
        } else if key.count == 1, let char = key.first, let code = letters[char] {
            combo.keyCode = code
            combo.keyLabel = String(char).uppercased()
        } else {
            return nil
        }
        return combo
    }
}
