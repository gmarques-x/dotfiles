import Foundation

public struct ModifierFlags: OptionSet, Hashable, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let control = ModifierFlags(rawValue: 1 << 0)
    public static let option  = ModifierFlags(rawValue: 1 << 1)
    public static let shift   = ModifierFlags(rawValue: 1 << 2)
    public static let command = ModifierFlags(rawValue: 1 << 3)

    public static let hyper: ModifierFlags = [.control, .option, .shift, .command]

    public var isHyper: Bool {
        contains(.hyper)
    }

    public var displaySymbols: String {
        var result = ""
        if contains(.control) { result += "⌃" }
        if contains(.option)  { result += "⌥" }
        if contains(.shift)   { result += "⇧" }
        if contains(.command) { result += "⌘" }
        return result
    }

    public var configTokens: [String] {
        if self == .hyper {
            return ["hyper"]
        }
        var tokens: [String] = []
        if contains(.control) { tokens.append("ctrl") }
        if contains(.option)  { tokens.append("opt") }
        if contains(.shift)   { tokens.append("shift") }
        if contains(.command) { tokens.append("cmd") }
        return tokens
    }
}

public struct KeyShortcut: Hashable, Codable, Sendable {
    public let keyCode: UInt16
    public let modifiers: ModifierFlags

    public init(keyCode: UInt16, modifiers: ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public init?(string: String) {
        let parts = string
            .split(separator: "+")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }

        guard let keyToken = parts.last else { return nil }
        guard let code = Self.keyCode(forName: keyToken) else { return nil }

        var mods: ModifierFlags = []
        for token in parts.dropLast() {
            switch token {
            case "hyper":
                mods.insert(.hyper)
            case "cmd", "command", "meta", "super":
                mods.insert(.command)
            case "opt", "option", "alt":
                mods.insert(.option)
            case "ctrl", "control":
                mods.insert(.control)
            case "shift":
                mods.insert(.shift)
            default:
                return nil
            }
        }

        self.keyCode = code
        self.modifiers = mods
    }

    public var configString: String {
        let keyName = Self.name(forKeyCode: keyCode) ?? "code\(keyCode)"
        let tokens = modifiers.configTokens + [keyName]
        return tokens.joined(separator: "+")
    }

    public var displayString: String {
        displayString(using: KeyboardLayoutResolver.shared.currentSnapshot)
    }

    public func displayString(using layout: KeyboardLayoutSnapshot) -> String {
        modifiers.displaySymbols + keyDisplaySymbol(using: layout)
    }

    public var isHyper: Bool {
        modifiers.isHyper
    }

    public var isExactHyper: Bool {
        modifiers == .hyper
    }

    public var modifierTokens: [String] {
        if modifiers == .hyper {
            return ["HYPER"]
        }
        var tokens: [String] = []
        if modifiers.contains(.control) { tokens.append("⌃") }
        if modifiers.contains(.option)  { tokens.append("⌥") }
        if modifiers.contains(.shift)   { tokens.append("⇧") }
        if modifiers.contains(.command) { tokens.append("⌘") }
        return tokens
    }

    public var keyDisplaySymbol: String {
        keyDisplaySymbol(using: KeyboardLayoutResolver.shared.currentSnapshot)
    }

    public func keyDisplaySymbol(using layout: KeyboardLayoutSnapshot) -> String {
        Self.displaySymbol(forKeyCode: keyCode, layout: layout)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let parsed = KeyShortcut(string: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid KeyShortcut string: '\(raw)'"
            )
        }
        self = parsed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(configString)
    }

    // MARK: - macOS Virtual Keycode Table

    private static let nameToCode: [String: UInt16] = [
        // Letters
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7,
        "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
        "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37,
        "j": 38, "k": 40, "n": 45, "m": 46,
        // Digits
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
        "9": 25, "7": 26, "8": 28, "0": 29,
        // Punctuation & Editing
        "=": 24, "equal": 24,
        "-": 27, "minus": 27,
        "]": 30, "rightbracket": 30,
        "[": 33, "leftbracket": 33,
        "return": 36, "enter": 36,
        "'": 39, "quote": 39,
        ";": 41, "semicolon": 41,
        "\\": 42, "backslash": 42,
        ",": 43, "comma": 43,
        "/": 44, "slash": 44,
        ".": 47, "period": 47,
        "tab": 48,
        "space": 49,
        "`": 50, "grave": 50, "backtick": 50,
        "delete": 51, "backspace": 51,
        "escape": 53, "esc": 53,
        // Arrows
        "left": 123, "right": 124, "down": 125, "up": 126,
        // Function keys
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96,
        "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
        "f11": 103, "f12": 111, "f13": 105, "f14": 107, "f15": 113,
        "f16": 106, "f17": 64, "f18": 79, "f19": 80, "f20": 90,
        // Navigation
        "home": 115, "pageup": 116, "forwarddelete": 117, "end": 119, "pagedown": 121,
        // ISO & JIS layout keys
        "section": 10, "iso_section": 10, "§": 10,
        "jis_yen": 93, "jis_underscore": 94, "jis_eisu": 102, "jis_kana": 104,
        // Keypad
        "keypaddecimal": 65, "keypadmultiply": 67, "keypadplus": 69, "keypadclear": 71,
        "keypaddivide": 75, "keypadenter": 76, "keypadminus": 78, "keypadequals": 81,
        "keypad0": 82, "keypad1": 83, "keypad2": 84, "keypad3": 85, "keypad4": 86,
        "keypad5": 87, "keypad6": 88, "keypad7": 89, "keypad8": 91, "keypad9": 92
    ]

    private static let codeToCanonicalName: [UInt16: String] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x",
        8: "c", 9: "v", 10: "section", 11: "b", 12: "q", 13: "w", 14: "e", 15: "r",
        16: "y", 17: "t", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5",
        24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "o", 32: "u", 33: "[", 34: "i", 35: "p", 36: "return",
        37: "l", 38: "j", 39: "'", 40: "k", 41: ";", 42: "\\", 43: ",",
        44: "/", 45: "n", 46: "m", 47: ".", 48: "tab", 49: "space",
        50: "`", 51: "delete", 53: "escape",
        64: "f17", 65: "keypaddecimal", 67: "keypadmultiply", 69: "keypadplus",
        71: "keypadclear", 75: "keypaddivide", 76: "keypadenter", 78: "keypadminus",
        79: "f18", 80: "f19", 81: "keypadequals",
        82: "keypad0", 83: "keypad1", 84: "keypad2", 85: "keypad3", 86: "keypad4",
        87: "keypad5", 88: "keypad6", 89: "keypad7", 90: "f20", 91: "keypad8", 92: "keypad9",
        93: "jis_yen", 94: "jis_underscore",
        96: "f5", 97: "f6", 98: "f7", 99: "f3", 100: "f8", 101: "f9",
        102: "jis_eisu", 103: "f11", 104: "jis_kana", 105: "f13", 106: "f16", 107: "f14", 109: "f10",
        111: "f12", 113: "f15", 115: "home", 116: "pageup", 117: "forwarddelete",
        118: "f4", 119: "end", 120: "f2", 121: "pagedown", 122: "f1",
        123: "left", 124: "right", 125: "down", 126: "up"
    ]

    private static let fixedSpecialDisplaySymbols: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "␣", 51: "⌫", 53: "⎋",
        64: "F17", 71: "⌧", 76: "⌤", 79: "F18", 80: "F19", 90: "F20",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9",
        102: "英数", 103: "F11", 104: "かな", 105: "F13", 106: "F16", 107: "F14", 109: "F10",
        111: "F12", 113: "F15",
        115: "↖", 116: "⇞", 117: "⌦", 118: "F4", 119: "↘", 120: "F2", 121: "⇟", 122: "F1",
        123: "←", 124: "→", 125: "↓", 126: "↑"
    ]

    private static let fallbackPrintableDisplaySymbols: [UInt16: String] = [
        10: "§",
        65: ".", 67: "*", 69: "+", 75: "/", 78: "-", 81: "=",
        82: "0", 83: "1", 84: "2", 85: "3", 86: "4",
        87: "5", 88: "6", 89: "7", 91: "8", 92: "9",
        93: "¥", 94: "_"
    ]

    internal static func fixedDisplaySymbol(forKeyCode keyCode: UInt16) -> String? {
        fixedSpecialDisplaySymbols[keyCode]
    }

    public static func keyCode(forName name: String) -> UInt16? {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let code = nameToCode[normalized] {
            return code
        }
        if normalized.hasPrefix("code"), let raw = UInt16(normalized.dropFirst(4)) {
            return raw
        }
        return nil
    }

    public static func name(forKeyCode keyCode: UInt16) -> String? {
        codeToCanonicalName[keyCode]
    }

    public static func displaySymbol(forKeyCode keyCode: UInt16) -> String {
        displaySymbol(forKeyCode: keyCode, layout: KeyboardLayoutResolver.shared.currentSnapshot)
    }

    public static func displaySymbol(forKeyCode keyCode: UInt16, layout: KeyboardLayoutSnapshot) -> String {
        if let fixed = fixedSpecialDisplaySymbols[keyCode] {
            return fixed
        }
        if let localized = layout.symbolsByKeyCode[keyCode], !localized.isEmpty {
            return localized
        }
        if let fallback = fallbackPrintableDisplaySymbols[keyCode] {
            return fallback
        }
        if let name = codeToCanonicalName[keyCode] {
            return name.uppercased()
        }
        return "#\(keyCode)"
    }
}
