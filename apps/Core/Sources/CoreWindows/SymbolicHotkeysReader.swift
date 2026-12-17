import CoreConfig
import CoreFoundation
import Darwin
import Foundation

public struct MissionControlHotkey: Equatable, Sendable {
    public let symbolicID: Int
    public let keyCode: UInt16
    public let modifiers: ModifierFlags
    public let enabled: Bool
    public let hasFunctionKey: Bool

    public init(
        symbolicID: Int,
        keyCode: UInt16,
        modifiers: ModifierFlags,
        enabled: Bool,
        hasFunctionKey: Bool = false
    ) {
        self.symbolicID = symbolicID
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.enabled = enabled
        self.hasFunctionKey = hasFunctionKey
    }
}

public enum SymbolicHotkeysReader {
    public static let spaceSwitchSymbolicIDs: Set<Int> = [79, 81]

    public static let commonSymbolicIDs: Set<Int> = {
        var ids: Set<Int> = [
            28, 29, 30, 31, 32, 33, 36, 52, 60, 61,
            64, 65, 70, 73, 79, 81, 98, 160, 162, 163,
            164, 175, 179, 184, 190
        ]
        ids.formUnion(118...126)
        ids.formUnion(237...247)
        return ids
    }()

    /// macOS virtual key codes for function keys F1–F20.
    public static let functionKeyCodes: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109,
        103, 111, 105, 107, 113, 106, 64, 79, 80, 90
    ]

    /// macOS virtual key codes for arrow and navigation keys where macOS implicitly sets `NSEventModifierFlagFunction` (`1 << 23`).
    public static let navigationAndArrowKeyCodes: Set<UInt16> = [
        115, 116, 117, 119, 121, 123, 124, 125, 126
    ]

    public static func isFunctionKey(_ keyCode: UInt16) -> Bool {
        functionKeyCodes.contains(keyCode)
    }

    public static func isImplicitFunctionKey(_ keyCode: UInt16) -> Bool {
        functionKeyCodes.contains(keyCode) || navigationAndArrowKeyCodes.contains(keyCode)
    }

    public static func symbolicID(for action: WindowAction) -> Int? {
        switch action {
        case .previousDesktop: return 79
        case .nextDesktop: return 81
        default: return nil
        }
    }

    public static func slowCompanionID(for symbolicID: Int) -> Int? {
        switch symbolicID {
        case 32: return 34
        case 33: return 35
        case 36: return 37
        case 79: return 80
        case 81: return 82
        default: return nil
        }
    }

    public static func isEnabled(for action: WindowAction, in hotkeys: [Int: MissionControlHotkey]) -> Bool {
        guard let id = symbolicID(for: action) else {
            return true
        }
        return hotkeys[id]?.enabled == true
    }

    public static func displayName(for symbolicID: Int) -> String {
        switch symbolicID {
        case 7: return "Move Focus to the Menu Bar"
        case 8: return "Move Focus to the Dock"
        case 9: return "Move Focus to Active or Next Window"
        case 10: return "Move Focus to the Window Toolbar"
        case 11: return "Move Focus to the Floating Window"
        case 12: return "Change the Way Tab Moves Focus"
        case 13: return "Turn Keyboard Access On or Off"
        case 15: return "Turn Zoom On or Off"
        case 17: return "Zoom In"
        case 19: return "Zoom Out"
        case 21: return "Invert Colors"
        case 23: return "Turn Image Smoothing On or Off"
        case 25: return "Increase Contrast"
        case 26: return "Decrease Contrast"
        case 27: return "Move Focus to Next Window"
        case 28: return "Save Picture of Screen as a File"
        case 29: return "Copy Picture of Screen to Clipboard"
        case 30: return "Save Picture of Selected Area as a File"
        case 31: return "Copy Picture of Selected Area to Clipboard"
        case 32: return "Mission Control"
        case 33: return "Application Windows"
        case 34: return "Mission Control (Slow)"
        case 35: return "Application Windows (Slow)"
        case 36: return "Show Desktop"
        case 37: return "Show Desktop (Slow)"
        case 51: return "Move Focus to the Window Drawer"
        case 52: return "Turn Dock Hiding On or Off"
        case 57: return "Move Focus to Status Menus"
        case 59: return "Turn VoiceOver On or Off"
        case 60: return "Select the Previous Input Source"
        case 61: return "Select Next Source in Input Menu"
        case 64: return "Show Spotlight Search"
        case 65: return "Show Finder Search Window"
        case 70: return "Look Up in Dictionary"
        case 73: return "Hide or Show Character Viewer"
        case 79: return "Move Left a Space"
        case 80: return "Move Left a Space (Slow)"
        case 81: return "Move Right a Space"
        case 82: return "Move Right a Space (Slow)"
        case 98: return "Show Help Menu"
        case 118...126: return "Switch to Desktop \(symbolicID - 117)"
        case 160: return "Show Launchpad"
        case 162: return "Show Accessibility Controls"
        case 163: return "Show Notification Center"
        case 164: return "Turn Do Not Disturb On or Off"
        case 175: return "Turn Siri On or Off"
        case 179: return "Turn Dictation On or Off"
        case 184: return "Screenshot and Recording Options"
        case 190: return "Quick Note"
        case 237: return "Window: Fill"
        case 238: return "Window: Center"
        case 239: return "Window: Return to Previous Size"
        case 240: return "Window: Left Half"
        case 241: return "Window: Right Half"
        case 242: return "Window: Top Half"
        case 243: return "Window: Bottom Half"
        case 244: return "Window: Top Left Quarter"
        case 245: return "Window: Top Right Quarter"
        case 246: return "Window: Bottom Left Quarter"
        case 247: return "Window: Bottom Right Quarter"
        default: return "macOS Shortcut #\(symbolicID)"
        }
    }

    public static func readSystemHotkeys() -> [Int: MissionControlHotkey] {
        let domain = "com.apple.symbolichotkeys" as CFString
        let key = "AppleSymbolicHotKeys" as CFString
        CFPreferencesAppSynchronize(domain)
        let dict = (CFPreferencesCopyAppValue(key, domain) as? [String: Any]) ?? [:]
        return parse(
            dictionary: dict,
            fallbackIDs: commonSymbolicIDs,
            fallbackLookup: { id in
                CGSSymbolicHotkeyBridge.readHotkey(symbolicID: id)
            }
        )
    }

    public static func parse(dictionary: [String: Any]) -> [Int: MissionControlHotkey] {
        parse(dictionary: dictionary, fallbackIDs: [], fallbackLookup: nil)
    }

    public static func parse(
        dictionary: [String: Any],
        fallbackIDs: Set<Int> = [],
        fallbackLookup: ((Int) -> MissionControlHotkey?)? = nil
    ) -> [Int: MissionControlHotkey] {
        var result: [Int: MissionControlHotkey] = [:]
        var partialEnabledFlags: [Int: Bool] = [:]

        for (rawKey, rawValue) in dictionary {
            guard let id = Int(rawKey),
                  let entry = rawValue as? [String: Any] else {
                continue
            }

            let enabled = parseEnabledFlag(from: entry)

            guard let valueDict = entry["value"] as? [String: Any],
                  let params = valueDict["parameters"] as? [Any],
                  params.count >= 3,
                  let keyCodeNum = params[1] as? NSNumber,
                  let modsNum = params[2] as? NSNumber else {
                if entry["enabled"] != nil {
                    partialEnabledFlags[id] = enabled
                }
                continue
            }

            let (modifiers, hasFunctionKey) = parseModifiers(modsNum.uint64Value)
            result[id] = MissionControlHotkey(
                symbolicID: id,
                keyCode: keyCodeNum.uint16Value,
                modifiers: modifiers,
                enabled: enabled,
                hasFunctionKey: hasFunctionKey
            )
        }

        if let fallbackLookup {
            for id in fallbackIDs where result[id] == nil {
                if let fallback = fallbackLookup(id) {
                    let effectiveEnabled = partialEnabledFlags[id] ?? fallback.enabled
                    result[id] = MissionControlHotkey(
                        symbolicID: id,
                        keyCode: fallback.keyCode,
                        modifiers: fallback.modifiers,
                        enabled: effectiveEnabled,
                        hasFunctionKey: fallback.hasFunctionKey
                    )
                } else if let explicitEnabled = partialEnabledFlags[id] {
                    result[id] = MissionControlHotkey(
                        symbolicID: id,
                        keyCode: 65535,
                        modifiers: [],
                        enabled: explicitEnabled,
                        hasFunctionKey: false
                    )
                }
            }
        }

        for (id, explicitEnabled) in partialEnabledFlags where result[id] == nil {
            result[id] = MissionControlHotkey(
                symbolicID: id,
                keyCode: 65535,
                modifiers: [],
                enabled: explicitEnabled,
                hasFunctionKey: false
            )
        }

        return result
    }

    // MARK: - Private Helpers

    private static func parseEnabledFlag(from entry: [String: Any]) -> Bool {
        if let boolVal = entry["enabled"] as? Bool {
            return boolVal
        }
        if let numVal = entry["enabled"] as? NSNumber {
            return numVal.intValue != 0
        }
        return false
    }

    fileprivate static func parseModifiers(_ rawMods: UInt64) -> (ModifierFlags, Bool) {
        var modifiers: ModifierFlags = []
        if (rawMods & (1 << 17)) != 0 { modifiers.insert(.shift) }
        if (rawMods & (1 << 18)) != 0 { modifiers.insert(.control) }
        if (rawMods & (1 << 19)) != 0 { modifiers.insert(.option) }
        if (rawMods & (1 << 20)) != 0 { modifiers.insert(.command) }
        let hasFunctionKey = (rawMods & (1 << 23)) != 0
        return (modifiers, hasFunctionKey)
    }
}

// MARK: - SIP-Safe CoreGraphics Symbolic Hotkey Reader

private enum CGSSymbolicHotkeyBridge {
    private typealias GetValueFn = @convention(c) (
        Int32,
        UnsafeMutablePointer<UInt16>,
        UnsafeMutablePointer<UInt16>,
        UnsafeMutablePointer<UInt32>
    ) -> Int32
    private typealias IsEnabledFn = @convention(c) (Int32) -> Bool

    private struct Symbols {
        let getValue: GetValueFn
        let isEnabled: IsEnabledFn
    }

    private static let symbols: Symbols? = {
        guard let cg = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let getPtr = dlsym(cg, "CGSGetSymbolicHotKeyValue"),
              let enabledPtr = dlsym(cg, "CGSIsSymbolicHotKeyEnabled") else {
            return nil
        }
        return Symbols(
            getValue: unsafeBitCast(getPtr, to: GetValueFn.self),
            isEnabled: unsafeBitCast(enabledPtr, to: IsEnabledFn.self)
        )
    }()

    static func readHotkey(symbolicID: Int) -> MissionControlHotkey? {
        guard let symbols else { return nil }
        var charCode: UInt16 = 0
        var keyCode: UInt16 = 0
        var rawMods: UInt32 = 0
        let err = symbols.getValue(Int32(symbolicID), &charCode, &keyCode, &rawMods)
        guard err == 0 else { return nil }
        let enabled = symbols.isEnabled(Int32(symbolicID))
        let (modifiers, hasFunctionKey) = SymbolicHotkeysReader.parseModifiers(UInt64(rawMods))
        return MissionControlHotkey(
            symbolicID: symbolicID,
            keyCode: keyCode,
            modifiers: modifiers,
            enabled: enabled,
            hasFunctionKey: hasFunctionKey
        )
    }
}
