import CoreConfig
import Foundation
import os

private let reconciliationLogger = Logger(subsystem: "com.dotfiles.core", category: "CoreWindows")

public struct MacOSShortcutStateSnapshot: Equatable, Sendable {
    public let systemHotkeys: [Int: MissionControlHotkey]
    public let conflicts: [SystemShortcutConflict]
    public let disabledShortcuts: [DisabledMacOSShortcutRecord]

    public init(
        systemHotkeys: [Int: MissionControlHotkey],
        conflicts: [SystemShortcutConflict],
        disabledShortcuts: [DisabledMacOSShortcutRecord]
    ) {
        self.systemHotkeys = systemHotkeys
        self.conflicts = conflicts
        self.disabledShortcuts = disabledShortcuts
    }
}

public enum MacOSShortcutNoticeTone: Equatable, Sendable {
    case info
    case success
}

public struct MacOSShortcutNotice: Equatable, Sendable {
    public let message: String
    public let tone: MacOSShortcutNoticeTone
    public let duration: TimeInterval?

    public init(
        message: String,
        tone: MacOSShortcutNoticeTone,
        duration: TimeInterval? = nil
    ) {
        self.message = message
        self.tone = tone
        self.duration = duration
    }
}

public struct MacOSShortcutActionResult: Equatable, Sendable {
    public let state: MacOSShortcutStateSnapshot
    public let changedCount: Int
    public let notice: MacOSShortcutNotice?

    public init(
        state: MacOSShortcutStateSnapshot,
        changedCount: Int,
        notice: MacOSShortcutNotice?
    ) {
        self.state = state
        self.changedCount = changedCount
        self.notice = notice
    }
}

/// Encapsulates macOS `com.apple.symbolichotkeys` conflict resolution,
/// sentinel relocation, stale-record pruning, and clean-quit restoration.
public final class MacOSShortcutReconciliationService: @unchecked Sendable {
    private let defaults: UserDefaults
    private let readSystemHotkeysProvider: @Sendable () -> [Int: MissionControlHotkey]
    private let applyAdjustmentsHandler: @Sendable ([SpaceHotkeyAdjustment], Bool) -> [Int]
    private let disableHotkeysHandler: @Sendable (Set<Int>) -> [Int]
    private let enableHotkeysHandler: @Sendable (Set<Int>) -> [Int]
    private let restoreHotkeysHandler: @Sendable ([DisabledMacOSShortcutRecord], Bool) -> [Int]

    public convenience init(defaults: UserDefaults = .standard) {
        self.init(
            defaults: defaults,
            readSystemHotkeys: { SymbolicHotkeysReader.readSystemHotkeys() },
            applyAdjustments: { SystemShortcutConflictResolver.applySpaceHotkeyAdjustments($0, waitForActivation: $1) },
            disableHotkeys: { SystemShortcutConflictResolver.disableSystemHotkeys(ids: $0) },
            enableHotkeys: { SystemShortcutConflictResolver.enableSystemHotkeys(ids: $0) },
            restoreHotkeys: { SystemShortcutConflictResolver.restoreSystemHotkeys($0, waitForActivation: $1) }
        )
    }

    internal init(
        defaults: UserDefaults = .standard,
        readSystemHotkeys: @escaping @Sendable () -> [Int: MissionControlHotkey],
        applyAdjustments: @escaping @Sendable ([SpaceHotkeyAdjustment], Bool) -> [Int],
        disableHotkeys: @escaping @Sendable (Set<Int>) -> [Int],
        enableHotkeys: @escaping @Sendable (Set<Int>) -> [Int],
        restoreHotkeys: @escaping @Sendable ([DisabledMacOSShortcutRecord], Bool) -> [Int]
    ) {
        self.defaults = defaults
        self.readSystemHotkeysProvider = readSystemHotkeys
        self.applyAdjustmentsHandler = applyAdjustments
        self.disableHotkeysHandler = disableHotkeys
        self.enableHotkeysHandler = enableHotkeys
        self.restoreHotkeysHandler = restoreHotkeys
    }

    public func loadDisabledShortcuts() -> [DisabledMacOSShortcutRecord] {
        SystemShortcutConflictResolver.loadStoredDisabledShortcuts(from: defaults)
    }

    public func saveDisabledShortcuts(_ records: [DisabledMacOSShortcutRecord]) {
        SystemShortcutConflictResolver.saveStoredDisabledShortcuts(records, to: defaults)
    }

    public func refreshState(
        for config: CoreConfiguration,
        existingDisabled: [DisabledMacOSShortcutRecord]? = nil
    ) -> MacOSShortcutStateSnapshot {
        let updatedHotkeys = readSystemHotkeysProvider()
        let conflicts = SystemShortcutConflictResolver.detectConflicts(
            in: config,
            systemHotkeys: updatedHotkeys
        )
        let disabled = pruneStaleDisabledShortcuts(
            existing: existingDisabled ?? loadDisabledShortcuts(),
            against: updatedHotkeys
        )
        return MacOSShortcutStateSnapshot(
            systemHotkeys: updatedHotkeys,
            conflicts: conflicts,
            disabledShortcuts: disabled
        )
    }

    public func resolveConflicts(
        for config: CoreConfiguration,
        existingDisabled: [DisabledMacOSShortcutRecord]? = nil,
        showNotice: Bool
    ) -> MacOSShortcutActionResult {
        let hotkeys = readSystemHotkeysProvider()
        let autoManage = config.general.autoDisableConflictingMacOSShortcuts
        let plannedAdjustments = SystemShortcutConflictResolver.planSpaceHotkeyAdjustments(
            for: config,
            systemHotkeys: hotkeys,
            allowBootstrap: autoManage
        )
        let allConflicts = SystemShortcutConflictResolver.detectConflicts(in: config, systemHotkeys: hotkeys)
        let prunedDisabled = pruneStaleDisabledShortcuts(
            existing: existingDisabled ?? loadDisabledShortcuts(),
            against: hotkeys
        )

        let autoConflicts = autoManage ? allConflicts : []
        guard !plannedAdjustments.isEmpty || !autoConflicts.isEmpty else {
            return MacOSShortcutActionResult(
                state: MacOSShortcutStateSnapshot(
                    systemHotkeys: hotkeys,
                    conflicts: allConflicts,
                    disabledShortcuts: prunedDisabled
                ),
                changedCount: 0,
                notice: nil
            )
        }

        return reconcile(
            adjustments: plannedAdjustments,
            conflicts: autoConflicts,
            for: config,
            existingDisabled: prunedDisabled,
            includeNotice: showNotice && autoManage
        )
    }

    public func disableShortcuts(
        ids: Set<Int>,
        config: CoreConfiguration,
        existingDisabled: [DisabledMacOSShortcutRecord]? = nil
    ) -> MacOSShortcutActionResult? {
        guard !ids.isEmpty else { return nil }
        let currentDisabled = existingDisabled ?? loadDisabledShortcuts()
        let hotkeys = readSystemHotkeysProvider()
        let allConflicts = SystemShortcutConflictResolver.detectConflicts(in: config, systemHotkeys: hotkeys)
        let targetConflicts = allConflicts.filter { ids.contains($0.symbolicID) }

        if !targetConflicts.isEmpty {
            return reconcile(
                adjustments: [],
                conflicts: targetConflicts,
                for: config,
                existingDisabled: currentDisabled,
                includeNotice: true
            )
        }

        let state = MacOSShortcutStateSnapshot(
            systemHotkeys: hotkeys,
            conflicts: allConflicts,
            disabledShortcuts: currentDisabled
        )
        return MacOSShortcutActionResult(state: state, changedCount: 0, notice: nil)
    }

    public func enableMissionControlSpaceShortcuts(
        for config: CoreConfiguration,
        existingDisabled: [DisabledMacOSShortcutRecord]? = nil
    ) -> MacOSShortcutActionResult? {
        guard config.windows.enabled else { return nil }
        let hotkeys = readSystemHotkeysProvider()
        let currentDisabled = existingDisabled ?? loadDisabledShortcuts()

        let planned = SystemShortcutConflictResolver.planSpaceHotkeyAdjustments(
            for: config,
            systemHotkeys: hotkeys
        )
        if !planned.isEmpty {
            return reconcile(
                adjustments: planned,
                conflicts: [],
                for: config,
                existingDisabled: currentDisabled,
                includeNotice: true
            )
        }

        _ = enableHotkeysHandler(SymbolicHotkeysReader.spaceSwitchSymbolicIDs)
        let updatedHotkeys = readSystemHotkeysProvider()
        let conflicts = SystemShortcutConflictResolver.detectConflicts(in: config, systemHotkeys: updatedHotkeys)
        let msg = "Configured macOS Space shortcuts for conflict-free Core use"
        return MacOSShortcutActionResult(
            state: MacOSShortcutStateSnapshot(
                systemHotkeys: updatedHotkeys,
                conflicts: conflicts,
                disabledShortcuts: currentDisabled
            ),
            changedCount: SymbolicHotkeysReader.spaceSwitchSymbolicIDs.count,
            notice: MacOSShortcutNotice(message: msg, tone: .success, duration: 3.0)
        )
    }

    public func reenableShortcuts(
        _ records: [DisabledMacOSShortcutRecord],
        config: CoreConfiguration,
        existingDisabled: [DisabledMacOSShortcutRecord]? = nil
    ) -> MacOSShortcutActionResult? {
        guard !records.isEmpty else { return nil }
        let ids = Set(records.map(\.symbolicID))
        let changedIDs = restoreHotkeysHandler(records, false)

        let existing = existingDisabled ?? loadDisabledShortcuts()
        let remaining = existing.filter { !ids.contains($0.symbolicID) }.sorted { $0.symbolicID < $1.symbolicID }
        saveDisabledShortcuts(remaining)

        let updatedHotkeys = readSystemHotkeysProvider()
        let conflicts = SystemShortcutConflictResolver.detectConflicts(in: config, systemHotkeys: updatedHotkeys)

        let msg: String
        if records.count == 1, let single = records.first {
            msg = single.wasRelocated
                ? "Restored macOS shortcut: \(single.systemName)"
                : "Re-enabled macOS shortcut: \(single.systemName)"
        } else {
            let count = changedIDs.isEmpty ? records.count : changedIDs.count
            let anyRelocated = records.contains(where: \.wasRelocated)
            msg = anyRelocated
                ? "Restored \(count) macOS shortcuts."
                : "Re-enabled \(count) macOS shortcuts."
        }
        return MacOSShortcutActionResult(
            state: MacOSShortcutStateSnapshot(
                systemHotkeys: updatedHotkeys,
                conflicts: conflicts,
                disabledShortcuts: remaining
            ),
            changedCount: changedIDs.count,
            notice: MacOSShortcutNotice(message: msg, tone: .success, duration: 3.0)
        )
    }

    @discardableResult
    public func restoreAllOnQuit(waitForActivation: Bool = true) -> ShortcutRestoreOutcome {
        SystemShortcutConflictResolver.restoreStoredDisabledShortcuts(
            defaults: defaults,
            waitForActivation: waitForActivation,
            readSystemHotkeys: readSystemHotkeysProvider,
            restoreHotkeys: restoreHotkeysHandler
        )
    }

    // MARK: - Private Helpers

    private func pruneStaleDisabledShortcuts(
        existing: [DisabledMacOSShortcutRecord],
        against hotkeys: [Int: MissionControlHotkey]
    ) -> [DisabledMacOSShortcutRecord] {
        let pruned = SystemShortcutConflictResolver.pruneStaleDisabledRecords(existing, against: hotkeys)
        if pruned != existing {
            saveDisabledShortcuts(pruned)
        }
        return pruned
    }

    private func reconcile(
        adjustments: [SpaceHotkeyAdjustment],
        conflicts: [SystemShortcutConflict],
        for config: CoreConfiguration,
        existingDisabled: [DisabledMacOSShortcutRecord],
        includeNotice: Bool
    ) -> MacOSShortcutActionResult {
        let adjustedIDs = applyAdjustmentsHandler(adjustments, false)
        let adjustedSet = Set(adjustedIDs)
        let remainingConflicts = conflicts.filter { !adjustedSet.contains($0.symbolicID) }
        let disabledIDs = disableHotkeysHandler(Set(remainingConflicts.map(\.symbolicID)))

        let totalChanged = adjustedIDs.count + disabledIDs.count
        if totalChanged > 0 {
            let adjustmentByID = Dictionary(uniqueKeysWithValues: adjustments.map { ($0.symbolicID, $0) })
            let conflictByID = Dictionary(uniqueKeysWithValues: remainingConflicts.map { ($0.symbolicID, $0) })
            var storedByID = Dictionary(uniqueKeysWithValues: existingDisabled.map { ($0.symbolicID, $0) })

            var relocatedCount = 0
            var newlyDisabledNames: [String] = []

            for id in adjustedIDs {
                guard let adj = adjustmentByID[id] else { continue }
                if adj.isSentinelTeardown {
                    storedByID.removeValue(forKey: id)
                    continue
                }

                let existingRecord = storedByID[id]
                let originalShortcut = existingRecord?.previousShortcut ?? existingRecord?.shortcut ?? adj.previousShortcut
                let originalEnabled = existingRecord?.previousEnabled ?? adj.previousEnabled

                if let targetShortcut = adj.targetShortcut {
                    storedByID[id] = DisabledMacOSShortcutRecord(
                        symbolicID: id,
                        systemName: adj.systemName,
                        shortcut: targetShortcut,
                        wasRelocated: true,
                        previousShortcut: originalShortcut,
                        previousEnabled: originalEnabled
                    )
                    relocatedCount += 1
                } else {
                    let fallbackShortcut = originalShortcut
                        ?? KeyShortcut(keyCode: id == 79 ? 123 : 124, modifiers: .control)
                    storedByID[id] = DisabledMacOSShortcutRecord(
                        symbolicID: id,
                        systemName: adj.systemName,
                        shortcut: fallbackShortcut,
                        wasRelocated: false,
                        previousShortcut: originalShortcut,
                        previousEnabled: originalEnabled
                    )
                    newlyDisabledNames.append(adj.systemName)
                }
            }

            for id in disabledIDs {
                guard let conflict = conflictByID[id] else { continue }
                storedByID[id] = DisabledMacOSShortcutRecord(
                    symbolicID: id,
                    systemName: conflict.systemName,
                    shortcut: conflict.shortcut,
                    wasRelocated: false,
                    previousShortcut: conflict.shortcut,
                    previousEnabled: true
                )
                newlyDisabledNames.append(conflict.systemName)
            }

            let updatedStored = Array(storedByID.values).sorted { $0.symbolicID < $1.symbolicID }
            saveDisabledShortcuts(updatedStored)

            let updatedHotkeys = readSystemHotkeysProvider()
            let updatedConflicts = SystemShortcutConflictResolver.detectConflicts(
                in: config,
                systemHotkeys: updatedHotkeys
            )
            let state = MacOSShortcutStateSnapshot(
                systemHotkeys: updatedHotkeys,
                conflicts: updatedConflicts,
                disabledShortcuts: updatedStored
            )

            guard relocatedCount > 0 || !newlyDisabledNames.isEmpty else {
                return MacOSShortcutActionResult(state: state, changedCount: 0, notice: nil)
            }

            let msg: String
            if relocatedCount > 0 && newlyDisabledNames.isEmpty {
                msg = "Configured macOS Space shortcuts for conflict-free Core use"
            } else if relocatedCount > 0 {
                msg = "Configured macOS shortcuts for conflict-free Core use"
            } else if newlyDisabledNames.count == 1, let singleName = newlyDisabledNames.first {
                msg = "Disabled conflicting macOS shortcut: \(singleName)"
            } else {
                msg = "Disabled \(newlyDisabledNames.count) conflicting macOS shortcuts"
            }
            reconciliationLogger.info("Reconciled macOS shortcuts (relocated=\(relocatedCount, privacy: .public), disabled=\(newlyDisabledNames.count, privacy: .public))")

            let notice = includeNotice
                ? MacOSShortcutNotice(message: msg, tone: .info, duration: nil)
                : nil
            return MacOSShortcutActionResult(
                state: state,
                changedCount: totalChanged,
                notice: notice
            )
        }

        let updatedHotkeys = readSystemHotkeysProvider()
        let updatedConflicts = SystemShortcutConflictResolver.detectConflicts(
            in: config,
            systemHotkeys: updatedHotkeys
        )
        return MacOSShortcutActionResult(
            state: MacOSShortcutStateSnapshot(
                systemHotkeys: updatedHotkeys,
                conflicts: updatedConflicts,
                disabledShortcuts: existingDisabled
            ),
            changedCount: 0,
            notice: nil
        )
    }
}
