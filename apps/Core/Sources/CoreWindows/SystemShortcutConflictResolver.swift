import CoreConfig
import CoreFoundation
import Foundation
import os

private let shortcutResolverLogger = Logger(subsystem: "com.dotfiles.core", category: "CoreWindows")

public struct SystemShortcutConflict: Equatable, Identifiable, Sendable {
    public let symbolicID: Int
    public let systemName: String
    public let shortcut: KeyShortcut
    public let coreOwners: [String]

    public var id: Int { symbolicID }

    public init(
        symbolicID: Int,
        systemName: String,
        shortcut: KeyShortcut,
        coreOwners: [String]
    ) {
        self.symbolicID = symbolicID
        self.systemName = systemName
        self.shortcut = shortcut
        self.coreOwners = coreOwners
    }
}

public struct DisabledMacOSShortcutRecord: Equatable, Codable, Identifiable, Sendable {
    public let symbolicID: Int
    public let systemName: String
    public let shortcut: KeyShortcut
    public let wasRelocated: Bool
    public let previousShortcut: KeyShortcut?
    public let previousEnabled: Bool

    public var id: Int { symbolicID }

    public init(
        symbolicID: Int,
        systemName: String,
        shortcut: KeyShortcut,
        wasRelocated: Bool = false,
        previousShortcut: KeyShortcut? = nil,
        previousEnabled: Bool = true
    ) {
        self.symbolicID = symbolicID
        self.systemName = systemName
        self.shortcut = shortcut
        self.wasRelocated = wasRelocated
        self.previousShortcut = previousShortcut
        self.previousEnabled = previousEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case symbolicID
        case systemName
        case shortcut
        case wasRelocated
        case previousShortcut
        case previousEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.symbolicID = try container.decode(Int.self, forKey: .symbolicID)
        self.systemName = try container.decode(String.self, forKey: .systemName)
        self.shortcut = try container.decode(KeyShortcut.self, forKey: .shortcut)
        self.wasRelocated = try container.decodeIfPresent(Bool.self, forKey: .wasRelocated) ?? false
        self.previousShortcut = try container.decodeIfPresent(KeyShortcut.self, forKey: .previousShortcut)
        self.previousEnabled = try container.decodeIfPresent(Bool.self, forKey: .previousEnabled) ?? true
    }
}

public struct SpaceHotkeyAdjustment: Equatable, Sendable {
    public let symbolicID: Int
    public let systemName: String
    public let targetEnabled: Bool
    public let targetShortcut: KeyShortcut?
    public let previousEnabled: Bool
    public let previousShortcut: KeyShortcut?
    public let isSentinelTeardown: Bool

    public init(
        symbolicID: Int,
        systemName: String = "",
        targetEnabled: Bool,
        targetShortcut: KeyShortcut?,
        previousEnabled: Bool = true,
        previousShortcut: KeyShortcut? = nil,
        isSentinelTeardown: Bool = false
    ) {
        self.symbolicID = symbolicID
        self.systemName = systemName.isEmpty ? SymbolicHotkeysReader.displayName(for: symbolicID) : systemName
        self.targetEnabled = targetEnabled
        self.targetShortcut = targetShortcut
        self.previousEnabled = previousEnabled
        self.previousShortcut = previousShortcut
        self.isSentinelTeardown = isSentinelTeardown
    }
}

public struct ShortcutRestoreOutcome: Equatable, Sendable {
    public let restoredRecords: [DisabledMacOSShortcutRecord]
    public let changedSymbolicIDs: [Int]
    public let prunedStaleCount: Int

    public init(
        restoredRecords: [DisabledMacOSShortcutRecord],
        changedSymbolicIDs: [Int],
        prunedStaleCount: Int
    ) {
        self.restoredRecords = restoredRecords
        self.changedSymbolicIDs = changedSymbolicIDs
        self.prunedStaleCount = prunedStaleCount
    }
}

public enum SystemShortcutConflictResolver {
    /// Unused non-Hyper combinations for Mission Control `79` (Move Left a Space)
    /// and `81` (Move Right a Space) when Core needs them enabled behind the scenes
    /// for `Move Window to Previous/Next Desktop` without interfering with user shortcuts.
    public static let relocatedSpaceLeft = KeyShortcut(keyCode: 80, modifiers: [.control, .option, .shift])   // ⌃⌥⇧F19
    public static let relocatedSpaceRight = KeyShortcut(keyCode: 90, modifiers: [.control, .option, .shift])  // ⌃⌥⇧F20

    private static let symbolicHotkeysDomain = "com.apple.symbolichotkeys"
    private static let symbolicHotkeysKey = "AppleSymbolicHotKeys"
    private static let activateSettingsPath =
        "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings"
    private static let activateQueue = DispatchQueue(
        label: "com.dotfiles.core.symbolichotkeys.activate",
        qos: .utility
    )

    public static func isRelocatedSpaceSentinel(_ hotkey: MissionControlHotkey) -> Bool {
        if hotkey.symbolicID == 79 {
            return hotkey.keyCode == relocatedSpaceLeft.keyCode
                && hotkey.modifiers == relocatedSpaceLeft.modifiers
        }
        if hotkey.symbolicID == 81 {
            return hotkey.keyCode == relocatedSpaceRight.keyCode
                && hotkey.modifiers == relocatedSpaceRight.modifiers
        }
        return false
    }

    public static func symbolicModifierMask(for modifiers: ModifierFlags, keyCode: UInt16) -> Int {
        var mask = 0
        if modifiers.contains(.shift)   { mask |= (1 << 17) }
        if modifiers.contains(.control) { mask |= (1 << 18) }
        if modifiers.contains(.option)  { mask |= (1 << 19) }
        if modifiers.contains(.command) { mask |= (1 << 20) }
        if SymbolicHotkeysReader.isImplicitFunctionKey(keyCode) {
            mask |= (1 << 23)
        }
        return mask
    }

    private static func coreShortcutOwners(in config: CoreConfiguration) -> [KeyShortcut: [String]] {
        var ownersByShortcut: [KeyShortcut: [String]] = [:]

        if config.windows.enabled {
            for (action, shortcut) in config.windows.shortcuts {
                ownersByShortcut[shortcut, default: []].append("Window: \(action.displayName)")
            }
        }

        if config.launcher.enabled {
            for binding in config.launcher.bindings {
                guard let shortcut = binding.shortcut else { continue }
                ownersByShortcut[shortcut, default: []].append("Launcher: \(binding.appName)")
            }
        }

        if config.switcher.enabled {
            ownersByShortcut[KeyShortcut(keyCode: 48, modifiers: [.command]), default: []].append("Window Switcher")
            ownersByShortcut[KeyShortcut(keyCode: 48, modifiers: [.command, .shift]), default: []].append("Window Switcher")
        }

        return ownersByShortcut
    }

    private static func activeConflictableShortcut(for hotkey: MissionControlHotkey) -> KeyShortcut? {
        guard hotkey.enabled,
              hotkey.keyCode != 65535,
              !isRelocatedSpaceSentinel(hotkey) else {
            return nil
        }

        // Ignore explicit Globe/Fn-modified shortcuts on non-function/non-arrow keys (e.g. Sequoia Fn+Ctrl+C).
        if hotkey.hasFunctionKey && !SymbolicHotkeysReader.isImplicitFunctionKey(hotkey.keyCode) {
            return nil
        }

        if hotkey.modifiers.isEmpty && !SymbolicHotkeysReader.isFunctionKey(hotkey.keyCode) {
            return nil
        }

        return KeyShortcut(keyCode: hotkey.keyCode, modifiers: hotkey.modifiers)
    }

    public static func planSpaceHotkeyAdjustments(
        for config: CoreConfiguration,
        systemHotkeys: [Int: MissionControlHotkey] = SymbolicHotkeysReader.readSystemHotkeys(),
        allowBootstrap: Bool = true
    ) -> [SpaceHotkeyAdjustment] {
        let specs: [(id: Int, moveWindow: WindowAction, relocated: KeyShortcut)] = [
            (79, .previousDesktop, relocatedSpaceLeft),
            (81, .nextDesktop, relocatedSpaceRight)
        ]
        let ownersByShortcut = coreShortcutOwners(in: config)

        var adjustments: [SpaceHotkeyAdjustment] = []
        for spec in specs {
            let needsMoveWindow = config.windows.enabled && config.windows.shortcuts[spec.moveWindow] != nil
            let existing = systemHotkeys[spec.id]
            let existingEnabled = existing?.enabled == true
            let existingIsSentinel = existing.map { isRelocatedSpaceSentinel($0) } ?? false
            let existingShortcut: KeyShortcut? = existing.flatMap { hotkey in
                guard hotkey.keyCode != 65535 else { return nil }
                if hotkey.modifiers.isEmpty && !SymbolicHotkeysReader.isFunctionKey(hotkey.keyCode) {
                    return nil
                }
                return KeyShortcut(keyCode: hotkey.keyCode, modifiers: hotkey.modifiers)
            }
            let existingConflictsWithCore: Bool = {
                guard let hotkey = existing,
                      let shortcut = activeConflictableShortcut(for: hotkey) else {
                    return false
                }
                return !(ownersByShortcut[shortcut]?.isEmpty ?? true)
            }()

            if needsMoveWindow {
                let shouldRelocateDisabledOrUnassigned = allowBootstrap && (!existingEnabled || existingShortcut == nil)
                let shouldRelocateConflicting = allowBootstrap
                    && config.general.autoDisableConflictingMacOSShortcuts
                    && existingConflictsWithCore

                if shouldRelocateDisabledOrUnassigned || shouldRelocateConflicting {
                    adjustments.append(
                        SpaceHotkeyAdjustment(
                            symbolicID: spec.id,
                            systemName: SymbolicHotkeysReader.displayName(for: spec.id),
                            targetEnabled: true,
                            targetShortcut: spec.relocated,
                            previousEnabled: existingEnabled,
                            previousShortcut: existingIsSentinel ? nil : existingShortcut,
                            isSentinelTeardown: false
                        )
                    )
                }
            } else if existingEnabled && existingIsSentinel {
                // Always tear down Core's hidden sentinel once window-across-desktop moves no longer need it.
                adjustments.append(
                    SpaceHotkeyAdjustment(
                        symbolicID: spec.id,
                        systemName: SymbolicHotkeysReader.displayName(for: spec.id),
                        targetEnabled: false,
                        targetShortcut: nil,
                        previousEnabled: false,
                        previousShortcut: nil,
                        isSentinelTeardown: true
                    )
                )
            }
        }

        return adjustments.sorted { $0.symbolicID < $1.symbolicID }
    }

    public static func detectConflicts(
        in config: CoreConfiguration,
        systemHotkeys: [Int: MissionControlHotkey] = SymbolicHotkeysReader.readSystemHotkeys()
    ) -> [SystemShortcutConflict] {
        let ownersByShortcut = coreShortcutOwners(in: config)
        guard !ownersByShortcut.isEmpty else {
            return []
        }

        var conflicts: [SystemShortcutConflict] = []
        for hotkey in systemHotkeys.values {
            guard let shortcut = activeConflictableShortcut(for: hotkey),
                  let owners = ownersByShortcut[shortcut],
                  !owners.isEmpty else {
                continue
            }

            conflicts.append(
                SystemShortcutConflict(
                    symbolicID: hotkey.symbolicID,
                    systemName: SymbolicHotkeysReader.displayName(for: hotkey.symbolicID),
                    shortcut: shortcut,
                    coreOwners: owners.sorted()
                )
            )
        }

        return conflicts.sorted { $0.symbolicID < $1.symbolicID }
    }

    /// Drops `DisabledMacOSShortcutRecord` entries that no longer reflect macOS's live state
    /// (e.g. when a user edited a relocated Space shortcut or re-enabled a disabled shortcut in System Settings).
    public static func pruneStaleDisabledRecords(
        _ records: [DisabledMacOSShortcutRecord],
        against systemHotkeys: [Int: MissionControlHotkey]
    ) -> [DisabledMacOSShortcutRecord] {
        records.filter { record in
            if record.wasRelocated {
                guard let live = systemHotkeys[record.symbolicID],
                      live.enabled,
                      isRelocatedSpaceSentinel(live) else {
                    return false
                }
                return true
            } else {
                return systemHotkeys[record.symbolicID]?.enabled != true
            }
        }
    }

    public static func mutateSymbolicHotkeysDictionary(
        _ dict: [String: Any],
        settingEnabled enabled: Bool,
        for ids: Set<Int>
    ) -> (updated: [String: Any], changedIDs: [Int]) {
        guard !ids.isEmpty else {
            return (dict, [])
        }

        var updated = dict
        var changedIDs: [Int] = []

        for id in ids {
            let key = String(id)
            guard var entry = updated[key] as? [String: Any] else {
                continue
            }

            let currentEnabled = readEnabledFlag(from: entry)
            guard currentEnabled != enabled else {
                continue
            }

            entry["enabled"] = enabled
            updated[key] = entry
            changedIDs.append(id)
        }

        return (updated, changedIDs.sorted())
    }

    public static func mutateSymbolicHotkeysDictionary(
        _ dict: [String: Any],
        applying adjustments: [SpaceHotkeyAdjustment]
    ) -> (updated: [String: Any], changedIDs: [Int]) {
        guard !adjustments.isEmpty else {
            return (dict, [])
        }

        var updated = dict
        var changedIDs: [Int] = []

        for adjustment in adjustments {
            let key = String(adjustment.symbolicID)
            var entry = updated[key] as? [String: Any]

            if entry == nil {
                guard adjustment.targetEnabled, adjustment.targetShortcut != nil else {
                    continue
                }
                entry = [:]
            }

            guard var mutableEntry = entry else { continue }

            let currentEnabled = readEnabledFlag(from: mutableEntry)
            if let targetShortcut = adjustment.targetShortcut {
                let targetKeyCode = Int(targetShortcut.keyCode)
                let targetMods = symbolicModifierMask(for: targetShortcut.modifiers, keyCode: targetShortcut.keyCode)
                let currentParams = readParameters(from: mutableEntry)
                let sameShortcut = currentParams?.keyCode == targetKeyCode && currentParams?.modifiers == targetMods

                if currentEnabled != adjustment.targetEnabled || !sameShortcut {
                    mutableEntry["enabled"] = adjustment.targetEnabled
                    mutableEntry["value"] = [
                        "parameters": [65535, targetKeyCode, targetMods],
                        "type": "standard"
                    ]
                    updated[key] = mutableEntry
                    changedIDs.append(adjustment.symbolicID)
                }

                if let companionID = SymbolicHotkeysReader.slowCompanionID(for: adjustment.symbolicID),
                   targetShortcut.modifiers.contains(.shift) || !adjustment.targetEnabled {
                    if disableOrCreateEntry(in: &updated, symbolicID: companionID) {
                        changedIDs.append(companionID)
                    }
                }
            } else {
                if currentEnabled != adjustment.targetEnabled {
                    mutableEntry["enabled"] = adjustment.targetEnabled
                    updated[key] = mutableEntry
                    changedIDs.append(adjustment.symbolicID)
                }
                if !adjustment.targetEnabled,
                   let companionID = SymbolicHotkeysReader.slowCompanionID(for: adjustment.symbolicID) {
                    if disableOrCreateEntry(in: &updated, symbolicID: companionID) {
                        changedIDs.append(companionID)
                    }
                }
            }
        }

        return (updated, changedIDs.sorted())
    }

    @discardableResult
    public static func applySpaceHotkeyAdjustments(
        _ adjustments: [SpaceHotkeyAdjustment],
        waitForActivation: Bool = false
    ) -> [Int] {
        guard !adjustments.isEmpty else { return [] }
        let dict = readRawSymbolicHotkeysDictionary()
        let (updated, changedIDs) = mutateSymbolicHotkeysDictionary(dict, applying: adjustments)
        guard !changedIDs.isEmpty else {
            return []
        }

        commitSymbolicHotkeysDictionary(updated, waitForActivation: waitForActivation)
        return changedIDs
    }

    @discardableResult
    public static func restoreSystemHotkeys(
        _ records: [DisabledMacOSShortcutRecord],
        waitForActivation: Bool = false
    ) -> [Int] {
        guard !records.isEmpty else { return [] }
        let adjustments = records.map { record -> SpaceHotkeyAdjustment in
            if record.wasRelocated {
                return SpaceHotkeyAdjustment(
                    symbolicID: record.symbolicID,
                    systemName: record.systemName,
                    targetEnabled: record.previousEnabled,
                    targetShortcut: record.previousEnabled ? (record.previousShortcut ?? record.shortcut) : record.previousShortcut
                )
            } else {
                return SpaceHotkeyAdjustment(
                    symbolicID: record.symbolicID,
                    systemName: record.systemName,
                    targetEnabled: record.previousEnabled,
                    targetShortcut: nil
                )
            }
        }
        return applySpaceHotkeyAdjustments(adjustments, waitForActivation: waitForActivation)
    }

    public static func loadStoredDisabledShortcuts(
        from defaults: UserDefaults = .standard
    ) -> [DisabledMacOSShortcutRecord] {
        guard let data = defaults.data(forKey: CoreDefaultsKeys.disabledMacOSShortcutsKey),
              let decoded = try? JSONDecoder().decode([DisabledMacOSShortcutRecord].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.symbolicID < $1.symbolicID }
    }

    public static func saveStoredDisabledShortcuts(
        _ records: [DisabledMacOSShortcutRecord],
        to defaults: UserDefaults = .standard
    ) {
        let sorted = records.sorted { $0.symbolicID < $1.symbolicID }
        if sorted.isEmpty {
            defaults.removeObject(forKey: CoreDefaultsKeys.disabledMacOSShortcutsKey)
        } else if let data = try? JSONEncoder().encode(sorted) {
            defaults.set(data, forKey: CoreDefaultsKeys.disabledMacOSShortcutsKey)
        }
    }

    /// Restores all macOS shortcuts previously auto-disabled or relocated by Core,
    /// skipping any stale entries the user already changed in System Settings, and
    /// clears the stored tracking list afterwards.
    @discardableResult
    public static func restoreStoredDisabledShortcuts(
        defaults: UserDefaults = .standard,
        waitForActivation: Bool = true,
        readSystemHotkeys: () -> [Int: MissionControlHotkey] = { SymbolicHotkeysReader.readSystemHotkeys() },
        restoreHotkeys: ([DisabledMacOSShortcutRecord], Bool) -> [Int] = { records, wait in
            restoreSystemHotkeys(records, waitForActivation: wait)
        }
    ) -> ShortcutRestoreOutcome {
        let stored = loadStoredDisabledShortcuts(from: defaults)
        guard !stored.isEmpty else {
            return ShortcutRestoreOutcome(restoredRecords: [], changedSymbolicIDs: [], prunedStaleCount: 0)
        }

        let liveHotkeys = readSystemHotkeys()
        let activeRecords = pruneStaleDisabledRecords(stored, against: liveHotkeys)
        let prunedCount = stored.count - activeRecords.count

        let changedIDs: [Int]
        if !activeRecords.isEmpty {
            changedIDs = restoreHotkeys(activeRecords, waitForActivation)
        } else {
            changedIDs = []
        }

        saveStoredDisabledShortcuts([], to: defaults)
        shortcutResolverLogger.info(
            "Restored \(activeRecords.count, privacy: .public) stored macOS shortcuts (changed=\(changedIDs.count, privacy: .public), prunedStale=\(prunedCount, privacy: .public))"
        )
        return ShortcutRestoreOutcome(
            restoredRecords: activeRecords,
            changedSymbolicIDs: changedIDs,
            prunedStaleCount: prunedCount
        )
    }

    @discardableResult
    public static func setSystemHotkeysEnabled(_ enabled: Bool, ids: Set<Int>) -> [Int] {
        guard !ids.isEmpty else { return [] }
        let dict = readRawSymbolicHotkeysDictionary()
        let (updated, changedIDs) = mutateSymbolicHotkeysDictionary(dict, settingEnabled: enabled, for: ids)
        guard !changedIDs.isEmpty else {
            return []
        }

        commitSymbolicHotkeysDictionary(updated)
        return changedIDs
    }

    @discardableResult
    public static func disableSystemHotkeys(ids: Set<Int>) -> [Int] {
        setSystemHotkeysEnabled(false, ids: ids)
    }

    @discardableResult
    public static func enableSystemHotkeys(ids: Set<Int>) -> [Int] {
        setSystemHotkeysEnabled(true, ids: ids)
    }

    // MARK: - Private Helpers

    private static func readRawSymbolicHotkeysDictionary() -> [String: Any] {
        let domain = symbolicHotkeysDomain as CFString
        let key = symbolicHotkeysKey as CFString
        CFPreferencesAppSynchronize(domain)
        return (CFPreferencesCopyAppValue(key, domain) as? [String: Any]) ?? [:]
    }

    private static func disableOrCreateEntry(
        in dict: inout [String: Any],
        symbolicID: Int
    ) -> Bool {
        let key = String(symbolicID)
        if var existing = dict[key] as? [String: Any] {
            guard readEnabledFlag(from: existing) else {
                return false
            }
            existing["enabled"] = false
            dict[key] = existing
            return true
        }
        dict[key] = ["enabled": false]
        return true
    }

    private static func readEnabledFlag(from entry: [String: Any]) -> Bool {
        if let boolVal = entry["enabled"] as? Bool {
            return boolVal
        }
        if let numVal = entry["enabled"] as? NSNumber {
            return numVal.intValue != 0
        }
        return false
    }

    private static func readParameters(from entry: [String: Any]) -> (keyCode: Int, modifiers: Int)? {
        guard let full = readFullParameters(from: entry) else { return nil }
        return (full.keyCode, full.modifiers)
    }

    private static func readFullParameters(from entry: [String: Any]) -> (charCode: Int, keyCode: Int, modifiers: Int)? {
        guard let valueDict = entry["value"] as? [String: Any],
              let params = valueDict["parameters"] as? [Any],
              params.count >= 3,
              let charNum = params[0] as? NSNumber,
              let keyCodeNum = params[1] as? NSNumber,
              let modsNum = params[2] as? NSNumber else {
            return nil
        }
        return (charNum.intValue, keyCodeNum.intValue, modsNum.intValue)
    }

    private static func commitSymbolicHotkeysDictionary(
        _ updated: [String: Any],
        waitForActivation: Bool = false
    ) {
        CFPreferencesSetAppValue(
            symbolicHotkeysKey as CFString,
            updated as CFDictionary,
            symbolicHotkeysDomain as CFString
        )
        CFPreferencesAppSynchronize(symbolicHotkeysDomain as CFString)

        let runActivate: @Sendable () -> Void = {
            guard FileManager.default.isExecutableFile(atPath: activateSettingsPath) else {
                return
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: activateSettingsPath)
            process.arguments = ["-u"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    shortcutResolverLogger.warning("activateSettings -u exited with status \(process.terminationStatus, privacy: .public)")
                }
            } catch {
                shortcutResolverLogger.error("Failed to launch activateSettings -u: \(error.localizedDescription, privacy: .public)")
            }
        }

        if waitForActivation {
            activateQueue.sync(execute: runActivate)
        } else {
            activateQueue.async(execute: runActivate)
        }
    }
}
