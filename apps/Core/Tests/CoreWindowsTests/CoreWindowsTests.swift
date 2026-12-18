import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import Testing
@testable import CoreConfig
@testable import CoreEventEngine
@testable import CoreWindows

@Test func snapActionsWithZeroAndNonZeroGaps() throws {
    let visible = CGRect(x: 0, y: 25, width: 1440, height: 875)
    let cur = CGRect(x: 100, y: 100, width: 600, height: 400)

    #expect(WindowGeometry.targetFrame(for: .leftHalf, currentFrame: cur, visibleFrame: visible, gap: 0) == CGRect(x: 0, y: 25, width: 720, height: 875))
    #expect(WindowGeometry.targetFrame(for: .rightHalf, currentFrame: cur, visibleFrame: visible, gap: 0) == CGRect(x: 720, y: 25, width: 720, height: 875))
    #expect(WindowGeometry.targetFrame(for: .maximize, currentFrame: cur, visibleFrame: visible, gap: 10) == CGRect(x: 10, y: 35, width: 1420, height: 855))
    #expect(WindowGeometry.targetFrame(for: .center, currentFrame: cur, visibleFrame: visible, gap: 0) == CGRect(x: 420, y: 262, width: 600, height: 400))

    let firstTwoThirds = try #require(WindowGeometry.targetFrame(for: .firstTwoThirds, currentFrame: cur, visibleFrame: visible, gap: 0))
    #expect(firstTwoThirds.width == 960)
}

@Test func appKitToQuartzAndCrossDisplayMoveWithNegativeOrigin() {
    let appKitRect = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
    let quartz = WindowGeometry.appKitToQuartz(rect: appKitRect, primaryScreenHeight: 900)
    #expect(quartz == CGRect(x: -1920, y: -155, width: 1920, height: 1055))

    let src = CGRect(x: 0, y: 25, width: 1440, height: 875)
    let win = CGRect(x: 0, y: 25, width: 720, height: 875)
    let moved = WindowGeometry.moveFrame(win, from: src, to: quartz)
    #expect(moved.minX >= quartz.minX && moved.maxX <= quartz.maxX)
    #expect(moved.minY >= quartz.minY && moved.maxY <= quartz.maxY)
    #expect(moved.width == 960)
}

@Test func undoStackRestoresPreviousFrame() {
    var stack = WindowUndoStack()
    let f1 = CGRect(x: 10, y: 20, width: 500, height: 400)
    let f2 = CGRect(x: 0, y: 25, width: 720, height: 875)
    stack.record(windowKey: "win-1", frame: f1)
    stack.record(windowKey: "win-1", frame: f2)
    #expect(stack.pop(windowKey: "win-1") == f2)
    #expect(stack.pop(windowKey: "win-1") == f1)
    #expect(stack.pop(windowKey: "win-1") == nil)
}

@Test func dragSnapDetectsEdgesAndCorners() {
    let visible = CGRect(x: 0, y: 25, width: 1440, height: 875)
    #expect(DragSnapDetector.detectAction(at: CGPoint(x: 5, y: 400), in: visible) == .leftHalf)
    #expect(DragSnapDetector.detectAction(at: CGPoint(x: 1435, y: 400), in: visible) == .rightHalf)
    #expect(DragSnapDetector.detectAction(at: CGPoint(x: 700, y: 30), in: visible) == .maximize)
    #expect(DragSnapDetector.detectAction(at: CGPoint(x: 5, y: 30), in: visible) == .topLeft)
    #expect(DragSnapDetector.detectAction(at: CGPoint(x: 700, y: 400), in: visible) == nil)
}

@Test func symbolicHotkeysParserReadsEnabledAndDisabledSpaces() {
    let sample: [String: Any] = [
        "79": ["enabled": 1, "value": ["parameters": [65535, 123, 8650752], "type": "standard"]],
        "118": ["enabled": 0, "value": ["parameters": [49, 18, 1966080], "type": "standard"]]
    ]
    let parsed = SymbolicHotkeysReader.parse(dictionary: sample)
    #expect(parsed[79]?.enabled == true)
    #expect(parsed[79]?.keyCode == 123)
    #expect(parsed[118]?.enabled == false)
    #expect(parsed[118]?.keyCode == 18)
}

@Test func dragSnapDetectsTopMaximizeAndGuardsBottomDockOnNotchedDisplay() {
    // MacBook Pro notch: 38pt menu bar at top, 74pt Dock at bottom (visible.maxY == 908)
    let full = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let visible = CGRect(x: 0, y: 38, width: 1512, height: 870)

    #expect(DragSnapDetector.detectAction(at: CGPoint(x: 750, y: 8), in: visible, fullFrame: full) == .maximize)
    #expect(DragSnapDetector.detectAction(at: CGPoint(x: 10, y: 8), in: visible, fullFrame: full) == .topLeft)
    #expect(DragSnapDetector.detectAction(at: CGPoint(x: 1500, y: 8), in: visible, fullFrame: full) == .topRight)

    // Inside the Dock strip (y > visible.maxY) must not snap accidentally
    #expect(DragSnapDetector.detectAction(at: CGPoint(x: 750, y: 950), in: visible, fullFrame: full) == nil)
    #expect(DragSnapDetector.detectAction(at: CGPoint(x: 10, y: 950), in: visible, fullFrame: full) == nil)

    // Tightened bottom threshold above the Dock prevents early snaps while still allowing intentional bottom snaps
    #expect(DragSnapDetector.detectAction(at: CGPoint(x: 750, y: 896), in: visible, fullFrame: full) == nil)
    #expect(DragSnapDetector.detectAction(at: CGPoint(x: 750, y: 904), in: visible, fullFrame: full) == .bottomHalf)
    #expect(DragSnapDetector.detectAction(at: CGPoint(x: 10, y: 904), in: visible, fullFrame: full) == .bottomLeft)

    // Without a bottom Dock (e.g. auto-hidden Dock or secondary display), full edgeThreshold still applies
    let noDockFull = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let noDockVisible = CGRect(x: 0, y: 25, width: 1440, height: 875)
    #expect(DragSnapDetector.detectAction(at: CGPoint(x: 700, y: 890), in: noDockVisible, fullFrame: noDockFull) == .bottomHalf)
}

@Test func symbolicHotkeysSpaceSwitchIDsAndIsEnabledHelper() {
    #expect(SymbolicHotkeysReader.spaceSwitchSymbolicIDs == [79, 81])
    #expect(SymbolicHotkeysReader.symbolicID(for: .previousDesktop) == 79)
    #expect(SymbolicHotkeysReader.symbolicID(for: .nextDesktop) == 81)
    #expect(SymbolicHotkeysReader.symbolicID(for: .leftHalf) == nil)

    let hotkeys: [Int: MissionControlHotkey] = [
        79: MissionControlHotkey(symbolicID: 79, keyCode: 123, modifiers: .control, enabled: true),
        81: MissionControlHotkey(symbolicID: 81, keyCode: 124, modifiers: .control, enabled: false)
    ]

    #expect(SymbolicHotkeysReader.isEnabled(for: .leftHalf, in: hotkeys) == true)
    #expect(SymbolicHotkeysReader.isEnabled(for: .previousDesktop, in: hotkeys) == true)
    #expect(SymbolicHotkeysReader.isEnabled(for: .nextDesktop, in: hotkeys) == false)
}

@Test func escapeCancelsActiveDragSnapAndSuppressesRemainderOfDrag() {
    let manager = WindowManager(config: WindowsConfig(enabled: true, gapPx: 0, dragSnapEnabled: true))
    let plainEscape = KeyEvent(
        kind: .keyDown,
        keyCode: 53,
        modifiers: [],
        isAutoRepeat: false,
        timestampNs: 0,
        userData: 0
    )
    let modifiedEscape = KeyEvent(
        kind: .keyDown,
        keyCode: 53,
        modifiers: .command,
        isAutoRepeat: false,
        timestampNs: 0,
        userData: 0
    )

    // Not dragging -> Escape passes through
    #expect(manager.handleKeyDown(plainEscape) == false)

    // Dragging without snap candidate -> Escape passes through
    manager.setDragSnapStateForTesting(isDraggingWindow: true, candidateAction: nil)
    #expect(manager.handleKeyDown(plainEscape) == false)

    // Dragging with candidate, but Escape has modifiers -> passes through and keeps candidate
    manager.setDragSnapStateForTesting(isDraggingWindow: true, candidateAction: .leftHalf)
    #expect(manager.handleKeyDown(modifiedEscape) == false)
    #expect(manager.dragSnapStateForTesting.candidateAction == .leftHalf)
    #expect(manager.dragSnapStateForTesting.suppressedForCurrentDrag == false)

    // Dragging with candidate + plain Escape -> consumed, clears candidate, suppresses remainder of drag
    #expect(manager.handleKeyDown(plainEscape) == true)
    #expect(manager.dragSnapStateForTesting.candidateAction == nil)
    #expect(manager.dragSnapStateForTesting.suppressedForCurrentDrag == true)

    // Subsequent Escape during same drag passes through
    #expect(manager.handleKeyDown(plainEscape) == false)

    // When Windows module is disabled, Escape is never consumed
    let disabledManager = WindowManager(config: WindowsConfig(enabled: false, gapPx: 0, dragSnapEnabled: true))
    disabledManager.setDragSnapStateForTesting(isDraggingWindow: true, candidateAction: .leftHalf)
    #expect(disabledManager.handleKeyDown(plainEscape) == false)
}

@Test func screenContainingPointHandlesBoundaryClampingAndMultiMonitor() throws {
    let leftMonitor = ScreenFrame(
        fullFrame: CGRect(x: -1920, y: -155, width: 1920, height: 1080),
        visibleFrame: CGRect(x: -1920, y: -130, width: 1920, height: 1055)
    )
    let primaryMonitor = ScreenFrame(
        fullFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 38, width: 1512, height: 870)
    )
    let screens = [primaryMonitor, leftMonitor]

    // Exact match on primary and negative-origin secondary monitor
    #expect(WindowGeometry.screen(containing: CGPoint(x: 500, y: 500), in: screens) == primaryMonitor)
    #expect(WindowGeometry.screen(containing: CGPoint(x: -100, y: 200), in: screens) == leftMonitor)

    // Outer boundary clamping at maxX / maxY still resolves to the monitor
    #expect(WindowGeometry.screen(containing: CGPoint(x: 1512, y: 500), in: screens) == primaryMonitor)
    #expect(WindowGeometry.screen(containing: CGPoint(x: 750, y: 982), in: screens) == primaryMonitor)
    #expect(WindowGeometry.screen(containing: CGPoint(x: -1920, y: 925), in: screens) == leftMonitor)

    // Far outside all screens returns nil
    #expect(WindowGeometry.screen(containing: CGPoint(x: 2000, y: 500), in: screens) == nil)
}

@Test func windowMoveGuardRejectsFullScreenAndNonSettableWindows() {
    #expect(WindowMoveGuard.canManipulate(isFullScreen: true, isPositionSettable: true) == false)
    #expect(WindowMoveGuard.canManipulate(isFullScreen: false, isPositionSettable: false) == false)
    #expect(WindowMoveGuard.canManipulate(isFullScreen: false, isPositionSettable: true) == true)
}

@Test func symbolicHotkeysParserDetectsFunctionKeyAndDisplayNames() {
    let fnCtrlMods: UInt64 = (1 << 23) | (1 << 18)
    let cmdSpaceMods: UInt64 = (1 << 20)
    let sample: [String: Any] = [
        "64": ["enabled": true, "value": ["parameters": [32, 49, cmdSpaceMods], "type": "standard"]],
        "240": ["enabled": true, "value": ["parameters": [65535, 123, fnCtrlMods], "type": "standard"]]
    ]

    let parsed = SymbolicHotkeysReader.parse(dictionary: sample)
    #expect(parsed[64]?.enabled == true)
    #expect(parsed[64]?.modifiers == .command)
    #expect(parsed[64]?.hasFunctionKey == false)

    #expect(parsed[240]?.enabled == true)
    #expect(parsed[240]?.modifiers == .control)
    #expect(parsed[240]?.hasFunctionKey == true)

    #expect(SymbolicHotkeysReader.displayName(for: 64) == "Show Spotlight Search")
    #expect(SymbolicHotkeysReader.displayName(for: 79) == "Move Left a Space")
    #expect(SymbolicHotkeysReader.displayName(for: 118) == "Switch to Desktop 1")
    #expect(SymbolicHotkeysReader.displayName(for: 126) == "Switch to Desktop 9")
    #expect(SymbolicHotkeysReader.displayName(for: 999) == "macOS Shortcut #999")
}

@Test func systemShortcutConflictDetectionAcrossWindowsLauncherAndSwitcher() throws {
    let cmdSpace = try #require(KeyShortcut(string: "cmd+space"))
    let cmdTab = try #require(KeyShortcut(string: "cmd+tab"))
    let ctrlLeft = try #require(KeyShortcut(string: "ctrl+left"))
    let ctrlRight = try #require(KeyShortcut(string: "ctrl+right"))
    let ctrlOne = try #require(KeyShortcut(string: "ctrl+1"))
    let ctrlC = try #require(KeyShortcut(string: "ctrl+c"))
    let plainA = KeyShortcut(keyCode: 0, modifiers: [])

    var config = CoreConfiguration.default
    config.windows.shortcuts = [
        .leftHalf: ctrlOne,
        .nextDisplay: ctrlRight,
        .center: ctrlC,
        .restore: plainA
    ]
    config.launcher = LauncherConfig(
        enabled: true,
        bindings: [
            LauncherBinding(
                shortcut: cmdSpace,
                bundleIdentifier: "com.mitchellh.ghostty",
                appPath: "/Applications/Ghostty.app",
                appName: "Ghostty"
            ),
            LauncherBinding(
                shortcut: nil,
                bundleIdentifier: "com.apple.Safari",
                appPath: "/Applications/Safari.app",
                appName: "Safari"
            )
        ]
    )

    let systemHotkeys: [Int: MissionControlHotkey] = [
        // Real conflicts (including 81 on implicit-Fn arrow key and 70 bound to cmd+tab)
        64: MissionControlHotkey(symbolicID: 64, keyCode: cmdSpace.keyCode, modifiers: cmdSpace.modifiers, enabled: true),
        70: MissionControlHotkey(symbolicID: 70, keyCode: cmdTab.keyCode, modifiers: cmdTab.modifiers, enabled: true),
        79: MissionControlHotkey(symbolicID: 79, keyCode: ctrlLeft.keyCode, modifiers: ctrlLeft.modifiers, enabled: true, hasFunctionKey: true),
        81: MissionControlHotkey(symbolicID: 81, keyCode: ctrlRight.keyCode, modifiers: ctrlRight.modifiers, enabled: true, hasFunctionKey: true),
        118: MissionControlHotkey(symbolicID: 118, keyCode: ctrlOne.keyCode, modifiers: ctrlOne.modifiers, enabled: true),
        // Ignored: disabled
        32: MissionControlHotkey(symbolicID: 32, keyCode: ctrlOne.keyCode, modifiers: ctrlOne.modifiers, enabled: false),
        // Ignored: explicit Globe/Fn-modified Sequoia tiling shortcut on letter key
        238: MissionControlHotkey(symbolicID: 238, keyCode: ctrlC.keyCode, modifiers: ctrlC.modifiers, enabled: true, hasFunctionKey: true),
        // Ignored: unassigned keyCode 65535
        160: MissionControlHotkey(symbolicID: 160, keyCode: 65535, modifiers: .command, enabled: true),
        // Ignored: non-function key with empty modifiers
        99: MissionControlHotkey(symbolicID: 99, keyCode: plainA.keyCode, modifiers: [], enabled: true)
    ]

    let conflicts = SystemShortcutConflictResolver.detectConflicts(in: config, systemHotkeys: systemHotkeys)
    #expect(conflicts.map(\.symbolicID) == [64, 70, 81, 118])
    #expect(conflicts[0].systemName == "Show Spotlight Search")
    #expect(conflicts[0].coreOwners == ["Launcher: Ghostty"])
    #expect(conflicts[1].coreOwners == ["Window Switcher"])
    #expect(conflicts[2].coreOwners == ["Window: Next Display"])
    #expect(conflicts[3].coreOwners == ["Window: Left Half"])

    // Even when previousDesktop / nextDesktop are active, a user-bound 79/81 colliding with a Core action still reports a conflict
    let hyperLeftBracket = try #require(KeyShortcut(string: "hyper+["))
    let hyperRightBracket = try #require(KeyShortcut(string: "hyper+]"))
    config.windows.shortcuts[.previousDesktop] = hyperLeftBracket
    config.windows.shortcuts[.nextDesktop] = hyperRightBracket
    let conflictsWithDesktopMoves = SystemShortcutConflictResolver.detectConflicts(in: config, systemHotkeys: systemHotkeys)
    #expect(conflictsWithDesktopMoves.map(\.symbolicID) == [64, 70, 81, 118])

    // Disabled modules are ignored
    config.windows.enabled = false
    let launcherAndSwitcher = SystemShortcutConflictResolver.detectConflicts(in: config, systemHotkeys: systemHotkeys)
    #expect(launcherAndSwitcher.map(\.symbolicID) == [64, 70])

    config.launcher.enabled = false
    let switcherOnly = SystemShortcutConflictResolver.detectConflicts(in: config, systemHotkeys: systemHotkeys)
    #expect(switcherOnly.map(\.symbolicID) == [70])

    config.switcher.enabled = false
    let none = SystemShortcutConflictResolver.detectConflicts(in: config, systemHotkeys: systemHotkeys)
    #expect(none.isEmpty)
}

@Test func planSpaceHotkeyAdjustmentsCoversRelocateDisableAndNoOp() throws {
    let hyperLeftBracket = try #require(KeyShortcut(string: "hyper+["))
    let hyperRightBracket = try #require(KeyShortcut(string: "hyper+]"))
    let ctrlLeft = try #require(KeyShortcut(string: "ctrl+left"))
    let ctrlRight = try #require(KeyShortcut(string: "ctrl+right"))

    // (a) previousDesktop / nextDesktop active and 79 / 81 disabled -> relocate & enable
    var cfgA = CoreConfiguration.default
    cfgA.windows.shortcuts = [.previousDesktop: hyperLeftBracket, .nextDesktop: hyperRightBracket]
    let disabledSystem: [Int: MissionControlHotkey] = [
        79: MissionControlHotkey(symbolicID: 79, keyCode: ctrlLeft.keyCode, modifiers: ctrlLeft.modifiers, enabled: false),
        81: MissionControlHotkey(symbolicID: 81, keyCode: ctrlRight.keyCode, modifiers: ctrlRight.modifiers, enabled: false)
    ]
    let planA = SystemShortcutConflictResolver.planSpaceHotkeyAdjustments(for: cfgA, systemHotkeys: disabledSystem)
    #expect(planA.count == 2)
    #expect(planA[0].symbolicID == 79)
    #expect(planA[0].targetEnabled == true)
    #expect(planA[0].targetShortcut == SystemShortcutConflictResolver.relocatedSpaceLeft)
    #expect(planA[0].isSentinelTeardown == false)
    #expect(planA[1].symbolicID == 81)
    #expect(planA[1].targetEnabled == true)
    #expect(planA[1].targetShortcut == SystemShortcutConflictResolver.relocatedSpaceRight)
    #expect(planA[1].isSentinelTeardown == false)

    // (b) previousDesktop / nextDesktop active and 79 / 81 actively user-bound to non-conflicting shortcuts -> no-op
    let activeUserSystem: [Int: MissionControlHotkey] = [
        79: MissionControlHotkey(symbolicID: 79, keyCode: ctrlLeft.keyCode, modifiers: ctrlLeft.modifiers, enabled: true, hasFunctionKey: true),
        81: MissionControlHotkey(symbolicID: 81, keyCode: ctrlRight.keyCode, modifiers: ctrlRight.modifiers, enabled: true, hasFunctionKey: true)
    ]
    #expect(SystemShortcutConflictResolver.planSpaceHotkeyAdjustments(for: cfgA, systemHotkeys: activeUserSystem).isEmpty)

    // (b2) 79 / 81 actively bound to conflicting shortcuts -> relocate only when autoDisableConflictingMacOSShortcuts is true
    let conflictingUserSystem: [Int: MissionControlHotkey] = [
        79: MissionControlHotkey(symbolicID: 79, keyCode: hyperLeftBracket.keyCode, modifiers: hyperLeftBracket.modifiers, enabled: true),
        81: MissionControlHotkey(symbolicID: 81, keyCode: hyperRightBracket.keyCode, modifiers: hyperRightBracket.modifiers, enabled: true)
    ]
    var cfgNoAuto = cfgA
    cfgNoAuto.general.autoDisableConflictingMacOSShortcuts = false
    #expect(SystemShortcutConflictResolver.planSpaceHotkeyAdjustments(for: cfgNoAuto, systemHotkeys: conflictingUserSystem).isEmpty)

    let relocateConflicting = SystemShortcutConflictResolver.planSpaceHotkeyAdjustments(for: cfgA, systemHotkeys: conflictingUserSystem)
    #expect(relocateConflicting.count == 2)
    #expect(relocateConflicting[0].symbolicID == 79)
    #expect(relocateConflicting[0].targetEnabled == true)
    #expect(relocateConflicting[0].targetShortcut == SystemShortcutConflictResolver.relocatedSpaceLeft)
    #expect(relocateConflicting[0].previousEnabled == true)
    #expect(relocateConflicting[0].previousShortcut == hyperLeftBracket)
    #expect(relocateConflicting[0].isSentinelTeardown == false)
    #expect(relocateConflicting[1].symbolicID == 81)
    #expect(relocateConflicting[1].targetEnabled == true)
    #expect(relocateConflicting[1].targetShortcut == SystemShortcutConflictResolver.relocatedSpaceRight)
    #expect(relocateConflicting[1].previousEnabled == true)
    #expect(relocateConflicting[1].previousShortcut == hyperRightBracket)
    #expect(relocateConflicting[1].isSentinelTeardown == false)

    // (c) 79 / 81 already enabled on relocated sentinels while previousDesktop / nextDesktop active -> no-op
    let alreadyRelocated: [Int: MissionControlHotkey] = [
        79: MissionControlHotkey(
            symbolicID: 79,
            keyCode: SystemShortcutConflictResolver.relocatedSpaceLeft.keyCode,
            modifiers: SystemShortcutConflictResolver.relocatedSpaceLeft.modifiers,
            enabled: true,
            hasFunctionKey: true
        ),
        81: MissionControlHotkey(
            symbolicID: 81,
            keyCode: SystemShortcutConflictResolver.relocatedSpaceRight.keyCode,
            modifiers: SystemShortcutConflictResolver.relocatedSpaceRight.modifiers,
            enabled: true,
            hasFunctionKey: true
        )
    ]
    #expect(SystemShortcutConflictResolver.planSpaceHotkeyAdjustments(for: cfgA, systemHotkeys: alreadyRelocated).isEmpty)

    // (d) Windows disabled with 79 / 81 disabled -> no-op; with 79 / 81 on sentinels -> teardown
    cfgA.windows.enabled = false
    #expect(SystemShortcutConflictResolver.planSpaceHotkeyAdjustments(for: cfgA, systemHotkeys: disabledSystem).isEmpty)
    let teardownOnDisabled = SystemShortcutConflictResolver.planSpaceHotkeyAdjustments(for: cfgA, systemHotkeys: alreadyRelocated)
    #expect(teardownOnDisabled.map(\.symbolicID) == [79, 81])
    #expect(teardownOnDisabled.allSatisfy { $0.targetEnabled == false && $0.targetShortcut == nil && $0.isSentinelTeardown == true })
}

@Test func mutateSymbolicHotkeysDictionaryRelocatesAndRestoresOriginalShortcut() throws {
    let hyperLeftBracket = try #require(KeyShortcut(string: "hyper+["))
    let original: [String: Any] = [
        "79": [
            "enabled": true,
            "value": ["parameters": [65535, 33, 1966080], "type": "standard"]
        ],
        "32": [
            "enabled": true,
            "value": ["parameters": [65535, 126, 262144], "type": "standard"]
        ]
    ]

    let relocate = SpaceHotkeyAdjustment(
        symbolicID: 79,
        targetEnabled: true,
        targetShortcut: SystemShortcutConflictResolver.relocatedSpaceLeft,
        previousEnabled: true,
        previousShortcut: hyperLeftBracket
    )
    let (relocatedDict, changedIDs) = SystemShortcutConflictResolver.mutateSymbolicHotkeysDictionary(
        original,
        applying: [relocate]
    )
    #expect(changedIDs.contains(79))

    let parsedRelocated = SymbolicHotkeysReader.parse(dictionary: relocatedDict)
    #expect(parsedRelocated[79]?.enabled == true)
    #expect(parsedRelocated[79]?.keyCode == SystemShortcutConflictResolver.relocatedSpaceLeft.keyCode)
    #expect(parsedRelocated[79]?.modifiers == SystemShortcutConflictResolver.relocatedSpaceLeft.modifiers)
    #expect(parsedRelocated[79]?.hasFunctionKey == true)
    #expect(parsedRelocated[80]?.enabled == false)
    #expect(parsedRelocated[32]?.enabled == true)
    #expect(parsedRelocated[32]?.keyCode == 126)

    // Re-applying identical adjustment is a no-op
    let (_, secondChanged) = SystemShortcutConflictResolver.mutateSymbolicHotkeysDictionary(
        relocatedDict,
        applying: [relocate]
    )
    #expect(secondChanged.isEmpty)

    // Restore back to original Hyper+[
    let restore = SpaceHotkeyAdjustment(
        symbolicID: 79,
        targetEnabled: true,
        targetShortcut: hyperLeftBracket
    )
    let (restoredDict, restoredIDs) = SystemShortcutConflictResolver.mutateSymbolicHotkeysDictionary(
        relocatedDict,
        applying: [restore]
    )
    #expect(restoredIDs == [79])
    let parsedRestored = SymbolicHotkeysReader.parse(dictionary: restoredDict)
    #expect(parsedRestored[79]?.enabled == true)
    #expect(parsedRestored[79]?.keyCode == hyperLeftBracket.keyCode)
    #expect(parsedRestored[79]?.modifiers == hyperLeftBracket.modifiers)
}

@Test func mutateSymbolicHotkeysDictionaryDisablesAndReenablesPreservingParameters() throws {
    let original: [String: Any] = [
        "64": [
            "enabled": 1,
            "value": ["parameters": [32, 49, 1048576], "type": "standard"]
        ],
        "79": [
            "enabled": true,
            "value": ["parameters": [65535, 123, 262144], "type": "standard"]
        ],
        "81": [
            "enabled": false,
            "value": ["parameters": [65535, 124, 262144], "type": "standard"]
        ],
        "32": [
            "enabled": true,
            "value": ["parameters": [65535, 126, 262144], "type": "standard"]
        ]
    ]

    // Disable 64, 79 (already enabled), 81 (already disabled -> no-op), 999 (missing -> no-op)
    let (disabledDict, disabledIDs) = SystemShortcutConflictResolver.mutateSymbolicHotkeysDictionary(
        original,
        settingEnabled: false,
        for: [64, 79, 81, 999]
    )
    #expect(disabledIDs == [64, 79])

    let parsedDisabled = SymbolicHotkeysReader.parse(dictionary: disabledDict)
    #expect(parsedDisabled[64]?.enabled == false)
    #expect(parsedDisabled[64]?.keyCode == 49)
    #expect(parsedDisabled[64]?.modifiers == .command)
    #expect(parsedDisabled[79]?.enabled == false)
    #expect(parsedDisabled[79]?.keyCode == 123)
    #expect(parsedDisabled[79]?.modifiers == .control)
    #expect(parsedDisabled[81]?.enabled == false)
    #expect(parsedDisabled[32]?.enabled == true)

    // Re-enable 64 and 79
    let (reenabledDict, reenabledIDs) = SystemShortcutConflictResolver.mutateSymbolicHotkeysDictionary(
        disabledDict,
        settingEnabled: true,
        for: [64, 79, 32]
    )
    #expect(reenabledIDs == [64, 79])

    let parsedReenabled = SymbolicHotkeysReader.parse(dictionary: reenabledDict)
    #expect(parsedReenabled[64]?.enabled == true)
    #expect(parsedReenabled[64]?.keyCode == 49)
    #expect(parsedReenabled[79]?.enabled == true)
    #expect(parsedReenabled[79]?.keyCode == 123)
    #expect(parsedReenabled[32]?.enabled == true)
}

@Test func disabledMacOSShortcutRecordCodableRoundTrip() throws {
    let shortcut = try #require(KeyShortcut(string: "cmd+space"))
    let prev = try #require(KeyShortcut(string: "hyper+["))
    let records = [
        DisabledMacOSShortcutRecord(symbolicID: 64, systemName: "Show Spotlight Search", shortcut: shortcut),
        DisabledMacOSShortcutRecord(
            symbolicID: 79,
            systemName: "Move Left a Space",
            shortcut: prev,
            wasRelocated: true,
            previousShortcut: prev,
            previousEnabled: true
        )
    ]
    let data = try JSONEncoder().encode(records)
    let decoded = try JSONDecoder().decode([DisabledMacOSShortcutRecord].self, from: data)
    #expect(decoded == records)
    #expect(decoded[0].id == 64)
    #expect(decoded[0].wasRelocated == false)
    #expect(decoded[1].wasRelocated == true)
    #expect(decoded[1].previousShortcut == prev)
    #expect(decoded[1].previousEnabled == true)

    // Backward-compatible decode from legacy stored JSON lacking relocation fields
    let legacyJSON = #"{"symbolicID": 64, "systemName": "Show Spotlight Search", "shortcut": "cmd+space"}"#
    let legacy = try JSONDecoder().decode(DisabledMacOSShortcutRecord.self, from: Data(legacyJSON.utf8))
    #expect(legacy.symbolicID == 64)
    #expect(legacy.wasRelocated == false)
    #expect(legacy.previousShortcut == nil)
    #expect(legacy.previousEnabled == true)
}

@Test func incrementalResizeCenteredStepAndMinimumFloor() throws {
    // Standard laptop display: stepW = max(60, floor(1440 * 0.06)) = 86, stepH = max(48, floor(875 * 0.06)) = 52
    let visible = CGRect(x: 0, y: 25, width: 1440, height: 875)
    let centered = CGRect(x: 420, y: 262, width: 600, height: 400)

    let grown = try #require(
        WindowGeometry.targetFrame(for: .makeLarger, currentFrame: centered, visibleFrame: visible, gap: 0)
    )
    #expect(grown.width == 686)
    #expect(grown.height == 452)
    #expect(grown.minX == 377)
    #expect(grown.minY == 236)
    #expect(grown.midX == centered.midX)
    #expect(grown.midY == centered.midY)

    let shrunk = try #require(
        WindowGeometry.targetFrame(for: .makeSmaller, currentFrame: centered, visibleFrame: visible, gap: 0)
    )
    #expect(shrunk.width == 514)
    #expect(shrunk.height == 348)
    #expect(shrunk.minX == 463)
    #expect(shrunk.minY == 288)
    #expect(shrunk.midX == centered.midX)
    #expect(shrunk.midY == centered.midY)

    // Smaller display where 6% is below 60x48 -> hits minimum step floor (60x48)
    let smallVisible = CGRect(x: 0, y: 25, width: 800, height: 600)
    let smallCur = CGRect(x: 200, y: 150, width: 400, height: 300)
    let smallGrown = try #require(
        WindowGeometry.targetFrame(for: .makeLarger, currentFrame: smallCur, visibleFrame: smallVisible, gap: 0)
    )
    #expect(smallGrown.width == 460)
    #expect(smallGrown.height == 348)
}

@Test func incrementalResizePreservesFlushEdgesWithin4ptTolerance() throws {
    let visible = CGRect(x: 0, y: 25, width: 1440, height: 875)

    // Left edge within 4pt of inner.minX -> left edge anchored at inner.minX while right edge expands
    let nearLeft = CGRect(x: 3, y: 200, width: 600, height: 400)
    let grownLeft = try #require(
        WindowGeometry.targetFrame(for: .makeLarger, currentFrame: nearLeft, visibleFrame: visible, gap: 0)
    )
    #expect(grownLeft.minX == visible.minX)
    #expect(grownLeft.width == 686)
    #expect(grownLeft.maxX > nearLeft.maxX)

    let shrunkLeft = try #require(
        WindowGeometry.targetFrame(for: .makeSmaller, currentFrame: nearLeft, visibleFrame: visible, gap: 0)
    )
    #expect(shrunkLeft.minX == visible.minX)
    #expect(shrunkLeft.width == 514)

    // Right and bottom edges within 4pt of inner.maxX / inner.maxY -> both stay anchored
    let nearBottomRight = CGRect(x: 838, y: 497, width: 600, height: 400)
    let grownBR = try #require(
        WindowGeometry.targetFrame(for: .makeLarger, currentFrame: nearBottomRight, visibleFrame: visible, gap: 0)
    )
    #expect(grownBR.maxX == visible.maxX)
    #expect(grownBR.maxY == visible.maxY)
    #expect(grownBR.width == 686)
    #expect(grownBR.height == 452)

    let shrunkBR = try #require(
        WindowGeometry.targetFrame(for: .makeSmaller, currentFrame: nearBottomRight, visibleFrame: visible, gap: 0)
    )
    #expect(shrunkBR.maxX == visible.maxX)
    #expect(shrunkBR.maxY == visible.maxY)
    #expect(shrunkBR.width == 514)
    #expect(shrunkBR.height == 348)

    // Maximized window (both edges flush) shrinks symmetrically around center
    let shrunkMax = try #require(
        WindowGeometry.targetFrame(for: .makeSmaller, currentFrame: visible, visibleFrame: visible, gap: 0)
    )
    #expect(shrunkMax.width == 1354)
    #expect(shrunkMax.height == 823)
    #expect(shrunkMax.minX > visible.minX && shrunkMax.maxX < visible.maxX)
    #expect(shrunkMax.minY > visible.minY && shrunkMax.maxY < visible.maxY)
}

@Test func incrementalResizeRepeatedClampingOnSecondaryDisplayAndTinyScreen() throws {
    let secondary = CGRect(x: 1920, y: 0, width: 1920, height: 1080)
    let gap: CGFloat = 10
    let inner = secondary.insetBy(dx: gap, dy: gap)

    var growing = CGRect(x: 3200, y: 120, width: 600, height: 400)
    var undoStack = WindowUndoStack(maxDepth: 60)
    for _ in 0..<50 {
        let next = try #require(
            WindowGeometry.targetFrame(for: .makeLarger, currentFrame: growing, visibleFrame: secondary, gap: gap)
        )
        #expect(next.minX >= inner.minX && next.maxX <= inner.maxX)
        #expect(next.minY >= inner.minY && next.maxY <= inner.maxY)
        #expect(next.width >= growing.width && next.height >= growing.height)
        if next != growing {
            undoStack.record(windowKey: "sec-win", frame: growing)
        }
        growing = next
    }
    #expect(growing == inner)
    let alreadyMax = try #require(
        WindowGeometry.targetFrame(for: .makeLarger, currentFrame: inner, visibleFrame: secondary, gap: gap)
    )
    #expect(alreadyMax == inner)
    #expect(undoStack.pop(windowKey: "sec-win") != nil)

    var shrinking = inner
    for _ in 0..<50 {
        let next = try #require(
            WindowGeometry.targetFrame(for: .makeSmaller, currentFrame: shrinking, visibleFrame: secondary, gap: gap)
        )
        #expect(next.minX >= inner.minX && next.maxX <= inner.maxX)
        #expect(next.minY >= inner.minY && next.maxY <= inner.maxY)
        #expect(next.width >= 360 && next.height >= 240)
        #expect(next.width <= shrinking.width && next.height <= shrinking.height)
        shrinking = next
    }
    #expect(shrinking.width == 360)
    #expect(shrinking.height == 240)

    let tiny = CGRect(x: -500, y: -300, width: 300, height: 200)
    let tinyShrunk = try #require(
        WindowGeometry.targetFrame(for: .makeSmaller, currentFrame: tiny, visibleFrame: tiny, gap: 0)
    )
    #expect(tinyShrunk == tiny)
}

@Test func resolveTargetAppElementFallsBackToFrontmostPID() throws {
    let primaryPID: pid_t = 4242
    let fallbackPID: pid_t = 9876
    let primaryApp = AXUIElementCreateApplication(primaryPID)

    let direct = try #require(
        WindowManager.resolveTargetAppElement(
            systemFocusedApp: { primaryApp },
            frontmostPID: { fallbackPID }
        )
    )
    var resolvedDirectPID: pid_t = 0
    AXUIElementGetPid(direct, &resolvedDirectPID)
    #expect(resolvedDirectPID == primaryPID)

    let fallback = try #require(
        WindowManager.resolveTargetAppElement(
            systemFocusedApp: { nil },
            frontmostPID: { fallbackPID }
        )
    )
    var resolvedFallbackPID: pid_t = 0
    AXUIElementGetPid(fallback, &resolvedFallbackPID)
    #expect(resolvedFallbackPID == fallbackPID)

    #expect(WindowManager.resolveTargetAppElement(systemFocusedApp: { nil }, frontmostPID: { nil }) == nil)
    #expect(WindowManager.resolveTargetAppElement(systemFocusedApp: { nil }, frontmostPID: { 0 }) == nil)
}

@Test func enhancedUserInterfaceGuardDisablesAndRestoresOnlyWhenEnabled() {
    var log: [String] = []
    WindowManager.withEnhancedUIDisabled(
        read: { true },
        write: { log.append("set:\($0)") },
        perform: { log.append("apply") }
    )
    #expect(log == ["set:false", "apply", "set:true"])

    var disabledLog: [String] = []
    WindowManager.withEnhancedUIDisabled(
        read: { false },
        write: { disabledLog.append("set:\($0)") },
        perform: { disabledLog.append("apply") }
    )
    #expect(disabledLog == ["apply"])
}

@Test func desktopMoverSafeTitlebarGrabPointSkipsChromeTabsAndTitlebarButtons() throws {
    let frame = CGRect(x: 100, y: 50, width: 1200, height: 800)
    let zoomButton = CGRect(x: 154, y: 62, width: 14, height: 14)

    let chromeGrab = try #require(
        DesktopMover.selectTitlebarGrabPoint(frame: frame, zoomButtonFrame: zoomButton) { point in
            if point.x < 1000 {
                return (role: "AXStaticText", parentRole: "AXRadioButton")
            }
            if point.x >= 1180 && point.x <= 1230 {
                return (role: "AXToolbar", parentRole: "AXWindow")
            }
            return (role: "AXButton", parentRole: "AXToolbar")
        }
    )
    #expect(chromeGrab.y == zoomButton.midY)
    #expect(chromeGrab.x >= 1180 && chromeGrab.x <= 1230)

    let centerGrab = try #require(
        DesktopMover.selectTitlebarGrabPoint(frame: frame, zoomButtonFrame: zoomButton) { point in
            if point.x >= 900 && point.x <= 1020 {
                return (role: "AXGroup", parentRole: "AXWindow")
            }
            if point.x > 1100 {
                return (role: "AXMenuButton", parentRole: "AXToolbar")
            }
            return (role: "AXButton", parentRole: "AXGroup")
        }
    )
    #expect(centerGrab.y == zoomButton.midY)
    #expect(centerGrab.x >= 900 && centerGrab.x <= 1020)

    let fallbackGrab = try #require(
        DesktopMover.selectTitlebarGrabPoint(frame: frame, zoomButtonFrame: nil) { _ in
            (role: nil, parentRole: nil)
        }
    )
    #expect(fallbackGrab.y == frame.minY + 14)
    #expect(fallbackGrab.x >= frame.minX + 96 && fallbackGrab.x <= frame.maxX - 16)

    #expect(
        DesktopMover.selectTitlebarGrabPoint(
            frame: CGRect(x: 0, y: 0, width: 120, height: 50),
            zoomButtonFrame: nil
        ) { _ in (role: "AXWindow", parentRole: nil) } == nil
    )
}

@Test func symbolicHotkeysParserPreservesPartialEntriesAndFillsFactoryDefaults() {
    let plist: [String: Any] = [
        "36": ["enabled": 0],
        "79": [
            "enabled": 1,
            "value": [
                "parameters": [65535, 33, 1966080],
                "type": "standard"
            ]
        ]
    ]

    var fallbackQueried: [Int] = []
    let parsed = SymbolicHotkeysReader.parse(
        dictionary: plist,
        fallbackIDs: [32, 33, 36, 79]
    ) { id in
        fallbackQueried.append(id)
        switch id {
        case 32:
            return MissionControlHotkey(symbolicID: 32, keyCode: 126, modifiers: .control, enabled: true, hasFunctionKey: true)
        case 33:
            return MissionControlHotkey(symbolicID: 33, keyCode: 125, modifiers: .control, enabled: true, hasFunctionKey: true)
        case 36:
            return MissionControlHotkey(symbolicID: 36, keyCode: 103, modifiers: [], enabled: true, hasFunctionKey: true)
        case 79:
            return MissionControlHotkey(symbolicID: 79, keyCode: 123, modifiers: .control, enabled: false, hasFunctionKey: true)
        default:
            return nil
        }
    }

    #expect(parsed[32] == MissionControlHotkey(symbolicID: 32, keyCode: 126, modifiers: .control, enabled: true, hasFunctionKey: true))
    #expect(parsed[33] == MissionControlHotkey(symbolicID: 33, keyCode: 125, modifiers: .control, enabled: true, hasFunctionKey: true))
    #expect(parsed[36]?.enabled == false)
    #expect(parsed[36]?.keyCode == 103)
    #expect(parsed[36]?.hasFunctionKey == true)
    #expect(parsed[79]?.enabled == true)
    #expect(parsed[79]?.keyCode == 33)
    #expect(parsed[79]?.modifiers == .hyper)
    #expect(!fallbackQueried.contains(79))
}

@Test func symbolicHotkeysDisplayNamesCoverSequoiaWindowTiling237To247AndFunctionKeyClassification() {
    #expect(SymbolicHotkeysReader.displayName(for: 237) == "Window: Fill")
    #expect(SymbolicHotkeysReader.displayName(for: 238) == "Window: Center")
    #expect(SymbolicHotkeysReader.displayName(for: 239) == "Window: Return to Previous Size")
    #expect(SymbolicHotkeysReader.displayName(for: 240) == "Window: Left Half")
    #expect(SymbolicHotkeysReader.displayName(for: 241) == "Window: Right Half")
    #expect(SymbolicHotkeysReader.displayName(for: 242) == "Window: Top Half")
    #expect(SymbolicHotkeysReader.displayName(for: 243) == "Window: Bottom Half")
    #expect(SymbolicHotkeysReader.displayName(for: 244) == "Window: Top Left Quarter")
    #expect(SymbolicHotkeysReader.displayName(for: 245) == "Window: Top Right Quarter")
    #expect(SymbolicHotkeysReader.displayName(for: 246) == "Window: Bottom Left Quarter")
    #expect(SymbolicHotkeysReader.displayName(for: 247) == "Window: Bottom Right Quarter")

    #expect(SymbolicHotkeysReader.isFunctionKey(103) == true)
    #expect(SymbolicHotkeysReader.isFunctionKey(122) == true)
    #expect(SymbolicHotkeysReader.isFunctionKey(80) == true)
    #expect(SymbolicHotkeysReader.isFunctionKey(123) == false)
    #expect(SymbolicHotkeysReader.isFunctionKey(4) == false)

    #expect(SymbolicHotkeysReader.isImplicitFunctionKey(123) == true)
    #expect(SymbolicHotkeysReader.isImplicitFunctionKey(126) == true)
    #expect(SymbolicHotkeysReader.isImplicitFunctionKey(103) == true)
    #expect(SymbolicHotkeysReader.isImplicitFunctionKey(115) == true)
    #expect(SymbolicHotkeysReader.isImplicitFunctionKey(4) == false)
}

@Test func conflictDetectionHonorsImplicitFnKeysAndIgnoresSentinels() throws {
    let ctrlUp = try #require(KeyShortcut(string: "ctrl+up"))
    let ctrlC = try #require(KeyShortcut(string: "ctrl+c"))
    let hyperLeftBracket = try #require(KeyShortcut(string: "hyper+["))
    let cmdSpace = try #require(KeyShortcut(string: "cmd+space"))

    var config = CoreConfiguration.default
    config.launcher.enabled = true
    config.launcher.bindings = [
        LauncherBinding(
            shortcut: cmdSpace,
            bundleIdentifier: "com.mitchellh.ghostty",
            appPath: "/Applications/Ghostty.app",
            appName: "Ghostty"
        )
    ]
    config.windows.shortcuts = [
        .leftHalf: ctrlUp,
        .center: ctrlC,
        .previousDesktop: hyperLeftBracket,
        .nextDesktop: SystemShortcutConflictResolver.relocatedSpaceRight
    ]

    let systemHotkeys: [Int: MissionControlHotkey] = [
        32: MissionControlHotkey(symbolicID: 32, keyCode: ctrlUp.keyCode, modifiers: ctrlUp.modifiers, enabled: true, hasFunctionKey: true),
        238: MissionControlHotkey(symbolicID: 238, keyCode: ctrlC.keyCode, modifiers: ctrlC.modifiers, enabled: true, hasFunctionKey: true),
        79: MissionControlHotkey(symbolicID: 79, keyCode: hyperLeftBracket.keyCode, modifiers: hyperLeftBracket.modifiers, enabled: true),
        81: MissionControlHotkey(
            symbolicID: 81,
            keyCode: SystemShortcutConflictResolver.relocatedSpaceRight.keyCode,
            modifiers: SystemShortcutConflictResolver.relocatedSpaceRight.modifiers,
            enabled: true,
            hasFunctionKey: true
        ),
        64: MissionControlHotkey(symbolicID: 64, keyCode: cmdSpace.keyCode, modifiers: cmdSpace.modifiers, enabled: true)
    ]

    let conflicts = SystemShortcutConflictResolver.detectConflicts(in: config, systemHotkeys: systemHotkeys)
    #expect(conflicts.map(\.symbolicID) == [32, 64, 79])
}

@Test func planSpaceHotkeyAdjustmentsTearsDownSentinelsOnlyWhenMoveWindowUnassigned() throws {
    let hyperLeftBracket = try #require(KeyShortcut(string: "hyper+["))
    var cfg = CoreConfiguration.default
    cfg.windows.shortcuts = [:] // previousDesktop and nextDesktop unassigned

    let mixedSystem: [Int: MissionControlHotkey] = [
        // 79 is sitting on Core's sentinel -> must tear down
        79: MissionControlHotkey(
            symbolicID: 79,
            keyCode: SystemShortcutConflictResolver.relocatedSpaceLeft.keyCode,
            modifiers: SystemShortcutConflictResolver.relocatedSpaceLeft.modifiers,
            enabled: true,
            hasFunctionKey: true
        ),
        // 81 is user-assigned -> must remain untouched
        81: MissionControlHotkey(
            symbolicID: 81,
            keyCode: hyperLeftBracket.keyCode,
            modifiers: hyperLeftBracket.modifiers,
            enabled: true
        )
    ]

    let plan = SystemShortcutConflictResolver.planSpaceHotkeyAdjustments(for: cfg, systemHotkeys: mixedSystem)
    #expect(plan.count == 1)
    #expect(plan[0].symbolicID == 79)
    #expect(plan[0].targetEnabled == false)
    #expect(plan[0].targetShortcut == nil)
    #expect(plan[0].isSentinelTeardown == true)
}

@Test func planSpaceHotkeyAdjustmentsTearsDownSentinelsEvenWhenBootstrapDisabled() throws {
    let hyperLeftBracket = try #require(KeyShortcut(string: "hyper+["))

    // When allowBootstrap is false and previousDesktop is assigned + 79 disabled -> no bootstrap
    var cfgActive = CoreConfiguration.default
    cfgActive.windows.shortcuts = [.previousDesktop: hyperLeftBracket]
    let disabled79: [Int: MissionControlHotkey] = [
        79: MissionControlHotkey(symbolicID: 79, keyCode: 123, modifiers: .control, enabled: false)
    ]
    let noBootstrap = SystemShortcutConflictResolver.planSpaceHotkeyAdjustments(
        for: cfgActive,
        systemHotkeys: disabled79,
        allowBootstrap: false
    )
    #expect(noBootstrap.isEmpty)

    // When allowBootstrap is false and previousDesktop is cleared + 79 is on sentinel -> STILL tears down
    var cfgCleared = CoreConfiguration.default
    cfgCleared.windows.shortcuts = [:]
    let sentinel79: [Int: MissionControlHotkey] = [
        79: MissionControlHotkey(
            symbolicID: 79,
            keyCode: SystemShortcutConflictResolver.relocatedSpaceLeft.keyCode,
            modifiers: SystemShortcutConflictResolver.relocatedSpaceLeft.modifiers,
            enabled: true,
            hasFunctionKey: true
        )
    ]
    let teardown = SystemShortcutConflictResolver.planSpaceHotkeyAdjustments(
        for: cfgCleared,
        systemHotkeys: sentinel79,
        allowBootstrap: false
    )
    #expect(teardown.count == 1)
    #expect(teardown[0].symbolicID == 79)
    #expect(teardown[0].targetEnabled == false)
    #expect(teardown[0].isSentinelTeardown == true)
}

@Test func pruneStaleDisabledRecordsDropsExternallyReboundOrReenabledHotkeys() throws {
    let cmdSpace = try #require(KeyShortcut(string: "cmd+space"))
    let hyperLeftBracket = try #require(KeyShortcut(string: "hyper+["))
    let hyperH = try #require(KeyShortcut(string: "hyper+h"))

    let records = [
        // 79 relocated to sentinel, but user rebound 79 to Hyper+[ in System Settings -> stale, must drop
        DisabledMacOSShortcutRecord(
            symbolicID: 79,
            systemName: "Move Left a Space",
            shortcut: SystemShortcutConflictResolver.relocatedSpaceLeft,
            wasRelocated: true,
            previousShortcut: nil,
            previousEnabled: false
        ),
        // 81 still on sentinel -> keep
        DisabledMacOSShortcutRecord(
            symbolicID: 81,
            systemName: "Move Right a Space",
            shortcut: SystemShortcutConflictResolver.relocatedSpaceRight,
            wasRelocated: true,
            previousShortcut: nil,
            previousEnabled: false
        ),
        // 64 disabled by Core, but user re-enabled it in System Settings -> stale, must drop
        DisabledMacOSShortcutRecord(
            symbolicID: 64,
            systemName: "Show Spotlight Search",
            shortcut: cmdSpace,
            wasRelocated: false
        ),
        // 240 still disabled in macOS -> keep
        DisabledMacOSShortcutRecord(
            symbolicID: 240,
            systemName: "Window: Left Half",
            shortcut: hyperH,
            wasRelocated: false
        )
    ]

    let liveHotkeys: [Int: MissionControlHotkey] = [
        79: MissionControlHotkey(symbolicID: 79, keyCode: hyperLeftBracket.keyCode, modifiers: hyperLeftBracket.modifiers, enabled: true),
        81: MissionControlHotkey(
            symbolicID: 81,
            keyCode: SystemShortcutConflictResolver.relocatedSpaceRight.keyCode,
            modifiers: SystemShortcutConflictResolver.relocatedSpaceRight.modifiers,
            enabled: true,
            hasFunctionKey: true
        ),
        64: MissionControlHotkey(symbolicID: 64, keyCode: cmdSpace.keyCode, modifiers: cmdSpace.modifiers, enabled: true),
        240: MissionControlHotkey(symbolicID: 240, keyCode: hyperH.keyCode, modifiers: hyperH.modifiers, enabled: false)
    ]

    let pruned = SystemShortcutConflictResolver.pruneStaleDisabledRecords(records, against: liveHotkeys)
    #expect(pruned.map(\.symbolicID) == [81, 240])
}

@Test func titlebarHitTestAcceptsTitlebarAndRejectsControlsAndBodyClicks() {
    let windowFrame = CGRect(x: 100, y: 50, width: 900, height: 700)

    #expect(WindowManager.isTitlebarHit(point: CGPoint(x: 400, y: 65), windowFrame: windowFrame, role: "AXWindow") == true)
    #expect(WindowManager.isTitlebarHit(point: CGPoint(x: 400, y: 78), windowFrame: windowFrame, role: "AXToolbar") == true)
    #expect(WindowManager.isTitlebarHit(point: CGPoint(x: 400, y: 65), windowFrame: windowFrame, role: "AXStaticText", parentRole: "AXWindow") == true)
    #expect(WindowManager.isTitlebarHit(point: CGPoint(x: 400, y: 120), windowFrame: windowFrame, role: "AXTitleBar") == true)

    #expect(WindowManager.isTitlebarHit(point: CGPoint(x: 120, y: 65), windowFrame: windowFrame, role: "AXButton") == false)
    #expect(WindowManager.isTitlebarHit(point: CGPoint(x: 240, y: 65), windowFrame: windowFrame, role: "AXTextField") == false)
    #expect(WindowManager.isTitlebarHit(point: CGPoint(x: 240, y: 65), windowFrame: windowFrame, role: "AXStaticText", parentRole: "AXRadioButton") == false)
    #expect(WindowManager.isTitlebarHit(point: CGPoint(x: 240, y: 65), windowFrame: windowFrame, role: "AXGroup", parentRole: "AXTabGroup") == false)

    #expect(WindowManager.isTitlebarHit(point: CGPoint(x: 400, y: 200), windowFrame: windowFrame, role: "AXGroup") == false)
    #expect(WindowManager.isTitlebarHit(point: CGPoint(x: 400, y: 350), windowFrame: windowFrame, role: "AXWindow") == false)
    #expect(WindowManager.isTitlebarHit(point: CGPoint(x: 400, y: 65), windowFrame: windowFrame, role: "AXTextArea") == false)

    #expect(WindowManager.isTitlebarHit(point: CGPoint(x: 400, y: 10), windowFrame: windowFrame, role: "AXMenuBarItem") == false)
    #expect(WindowManager.isTitlebarHit(point: CGPoint(x: 50, y: 65), windowFrame: windowFrame, role: "AXWindow") == false)
}

@Test func dragUpdateCoalescerLimitsToOneInFlightAndKeepsLatestLocation() {
    var coalescer = WindowManager.DragUpdateCoalescer()

    #expect(coalescer.enqueue(CGPoint(x: 10, y: 20)) == true)
    #expect(coalescer.isInFlight == true)
    #expect(coalescer.enqueue(CGPoint(x: 30, y: 40)) == false)
    #expect(coalescer.enqueue(CGPoint(x: 50, y: 60)) == false)

    #expect(coalescer.takeNext() == CGPoint(x: 50, y: 60))
    #expect(coalescer.isInFlight == true)

    #expect(coalescer.enqueue(CGPoint(x: 90, y: 100)) == false)
    #expect(coalescer.takeNext() == CGPoint(x: 90, y: 100))

    #expect(coalescer.takeNext() == nil)
    #expect(coalescer.isInFlight == false)

    coalescer.recordWhilePending(CGPoint(x: 1, y: 2))
    coalescer.recordWhilePending(CGPoint(x: 3, y: 4))
    #expect(coalescer.beginDrainingIfPending() == true)
    #expect(coalescer.beginDrainingIfPending() == false)
    #expect(coalescer.takeNext() == CGPoint(x: 3, y: 4))
    #expect(coalescer.takeNext() == nil)
}

@Test func restoreStoredDisabledShortcutsRestoresActivePrunesStaleAndClearsStore() throws {
    let suiteName = "com.dotfiles.core.test.restore.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let cmdSpace = try #require(KeyShortcut(string: "cmd+space"))
    let hyperLeftBracket = try #require(KeyShortcut(string: "hyper+["))

    let records = [
        DisabledMacOSShortcutRecord(
            symbolicID: 64,
            systemName: "Show Spotlight Search",
            shortcut: cmdSpace,
            wasRelocated: false,
            previousShortcut: cmdSpace,
            previousEnabled: true
        ),
        DisabledMacOSShortcutRecord(
            symbolicID: 79,
            systemName: "Move Left a Space",
            shortcut: SystemShortcutConflictResolver.relocatedSpaceLeft,
            wasRelocated: true,
            previousShortcut: nil,
            previousEnabled: false
        ),
        DisabledMacOSShortcutRecord(
            symbolicID: 81,
            systemName: "Move Right a Space",
            shortcut: SystemShortcutConflictResolver.relocatedSpaceRight,
            wasRelocated: true,
            previousShortcut: nil,
            previousEnabled: false
        )
    ]
    SystemShortcutConflictResolver.saveStoredDisabledShortcuts(records, to: defaults)
    #expect(defaults.data(forKey: CoreDefaultsKeys.disabledMacOSShortcutsKey) != nil)

    let liveHotkeys: [Int: MissionControlHotkey] = [
        64: MissionControlHotkey(symbolicID: 64, keyCode: cmdSpace.keyCode, modifiers: cmdSpace.modifiers, enabled: false),
        79: MissionControlHotkey(symbolicID: 79, keyCode: hyperLeftBracket.keyCode, modifiers: hyperLeftBracket.modifiers, enabled: true),
        81: MissionControlHotkey(
            symbolicID: 81,
            keyCode: SystemShortcutConflictResolver.relocatedSpaceRight.keyCode,
            modifiers: SystemShortcutConflictResolver.relocatedSpaceRight.modifiers,
            enabled: true,
            hasFunctionKey: true
        )
    ]

    var capturedRecords: [DisabledMacOSShortcutRecord] = []
    var capturedWait = false
    let outcome = SystemShortcutConflictResolver.restoreStoredDisabledShortcuts(
        defaults: defaults,
        waitForActivation: true,
        readSystemHotkeys: { liveHotkeys },
        restoreHotkeys: { toRestore, wait in
            capturedRecords = toRestore
            capturedWait = wait
            return toRestore.map(\.symbolicID)
        }
    )

    #expect(capturedWait == true)
    #expect(capturedRecords.map(\.symbolicID) == [64, 81])
    #expect(outcome.restoredRecords.map(\.symbolicID) == [64, 81])
    #expect(outcome.changedSymbolicIDs == [64, 81])
    #expect(outcome.prunedStaleCount == 1)
    #expect(SystemShortcutConflictResolver.loadStoredDisabledShortcuts(from: defaults).isEmpty)
    #expect(defaults.data(forKey: CoreDefaultsKeys.disabledMacOSShortcutsKey) == nil)

    // Second call is an idempotent no-op and does not read or write system hotkeys
    var secondReadCalled = false
    var secondRestoreCalled = false
    let second = SystemShortcutConflictResolver.restoreStoredDisabledShortcuts(
        defaults: defaults,
        waitForActivation: true,
        readSystemHotkeys: {
            secondReadCalled = true
            return [:]
        },
        restoreHotkeys: { _, _ in
            secondRestoreCalled = true
            return []
        }
    )
    #expect(second.restoredRecords.isEmpty)
    #expect(secondReadCalled == false)
    #expect(secondRestoreCalled == false)
}

@Test func reconciliationServiceAutoDisablesConflictsAndRestoresOnQuit() throws {
    let suiteName = "com.dotfiles.core.test.reconciler.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    final class FakeSystemHotkeyStore: @unchecked Sendable {
        private let lock = NSLock()
        var hotkeys: [Int: MissionControlHotkey]

        init(hotkeys: [Int: MissionControlHotkey]) {
            self.hotkeys = hotkeys
        }

        func read() -> [Int: MissionControlHotkey] {
            lock.withLock { hotkeys }
        }

        func disable(ids: Set<Int>) -> [Int] {
            lock.withLock {
                var changed: [Int] = []
                for id in ids.sorted() {
                    if let current = hotkeys[id], current.enabled {
                        hotkeys[id] = MissionControlHotkey(
                            symbolicID: id,
                            keyCode: current.keyCode,
                            modifiers: current.modifiers,
                            enabled: false,
                            hasFunctionKey: current.hasFunctionKey
                        )
                        changed.append(id)
                    }
                }
                return changed
            }
        }

        func apply(adjustments: [SpaceHotkeyAdjustment]) -> [Int] {
            lock.withLock {
                var changed: [Int] = []
                for adj in adjustments {
                    if let targetShortcut = adj.targetShortcut {
                        hotkeys[adj.symbolicID] = MissionControlHotkey(
                            symbolicID: adj.symbolicID,
                            keyCode: targetShortcut.keyCode,
                            modifiers: targetShortcut.modifiers,
                            enabled: adj.targetEnabled,
                            hasFunctionKey: true
                        )
                        changed.append(adj.symbolicID)
                    } else if let current = hotkeys[adj.symbolicID], current.enabled != adj.targetEnabled {
                        hotkeys[adj.symbolicID] = MissionControlHotkey(
                            symbolicID: adj.symbolicID,
                            keyCode: current.keyCode,
                            modifiers: current.modifiers,
                            enabled: adj.targetEnabled,
                            hasFunctionKey: current.hasFunctionKey
                        )
                        changed.append(adj.symbolicID)
                    }
                }
                return changed.sorted()
            }
        }
    }

    let cmdSpace = try #require(KeyShortcut(string: "cmd+space"))
    let ctrlUp = try #require(KeyShortcut(string: "ctrl+up"))
    let store = FakeSystemHotkeyStore(hotkeys: [
        32: MissionControlHotkey(symbolicID: 32, keyCode: ctrlUp.keyCode, modifiers: ctrlUp.modifiers, enabled: true, hasFunctionKey: true),
        64: MissionControlHotkey(symbolicID: 64, keyCode: cmdSpace.keyCode, modifiers: cmdSpace.modifiers, enabled: true),
        79: MissionControlHotkey(symbolicID: 79, keyCode: 123, modifiers: .control, enabled: false),
        81: MissionControlHotkey(symbolicID: 81, keyCode: 124, modifiers: .control, enabled: false)
    ])

    let service = MacOSShortcutReconciliationService(
        defaults: defaults,
        readSystemHotkeys: { store.read() },
        applyAdjustments: { adjustments, _ in store.apply(adjustments: adjustments) },
        disableHotkeys: { ids in store.disable(ids: ids) },
        enableHotkeys: { _ in [] },
        restoreHotkeys: { records, _ in
            let adjustments = records.map { rec in
                SpaceHotkeyAdjustment(
                    symbolicID: rec.symbolicID,
                    systemName: rec.systemName,
                    targetEnabled: rec.previousEnabled,
                    targetShortcut: rec.wasRelocated ? (rec.previousShortcut ?? rec.shortcut) : nil
                )
            }
            return store.apply(adjustments: adjustments)
        }
    )

    var config = CoreConfiguration.default
    config.windows.shortcuts = [.leftHalf: ctrlUp, .previousDesktop: KeyShortcut(string: "hyper+[")!]
    config.launcher.bindings = [
        LauncherBinding(
            shortcut: cmdSpace,
            bundleIdentifier: "com.mitchellh.ghostty",
            appPath: "/Applications/Ghostty.app",
            appName: "Ghostty"
        )
    ]

    let result = service.resolveConflicts(for: config, showNotice: true)
    #expect(result.changedCount == 3) // relocated 79 + disabled 32 & 64
    #expect(result.state.conflicts.isEmpty)
    #expect(result.state.disabledShortcuts.map(\.symbolicID) == [32, 64, 79])
    #expect(store.read()[32]?.enabled == false)
    #expect(store.read()[64]?.enabled == false)
    #expect(store.read()[79]?.enabled == true)
    #expect(service.loadDisabledShortcuts().map(\.symbolicID) == [32, 64, 79])

    let restoreOutcome = service.restoreAllOnQuit(waitForActivation: true)
    #expect(restoreOutcome.changedSymbolicIDs == [32, 64, 79])
    #expect(store.read()[32]?.enabled == true)
    #expect(store.read()[64]?.enabled == true)
    #expect(store.read()[79]?.enabled == false)
    #expect(service.loadDisabledShortcuts().isEmpty)
}

@Test func macosSettingsSpacePresetRelocatesOnLaunchAndRestoresOnQuit() throws {
    let suiteName = "com.dotfiles.core.test.preset.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    // Exact symbolic hotkey entries written by macos/settings.sh:
    // 79 -> hyper+[, 80 -> off, 81 -> hyper+], 82 -> off
    final class RawSymbolicHotkeyStore: @unchecked Sendable {
        private let lock = NSLock()
        var dictionary: [String: Any]
        var disabledCalls: [Set<Int>] = []

        init(dictionary: [String: Any]) {
            self.dictionary = dictionary
        }

        func read() -> [Int: MissionControlHotkey] {
            lock.withLock { SymbolicHotkeysReader.parse(dictionary: dictionary) }
        }

        func apply(adjustments: [SpaceHotkeyAdjustment]) -> [Int] {
            lock.withLock {
                let (updated, changed) = SystemShortcutConflictResolver.mutateSymbolicHotkeysDictionary(
                    dictionary,
                    applying: adjustments
                )
                dictionary = updated
                return changed
            }
        }

        func disable(ids: Set<Int>) -> [Int] {
            lock.withLock {
                disabledCalls.append(ids)
                let (updated, changed) = SystemShortcutConflictResolver.mutateSymbolicHotkeysDictionary(
                    dictionary,
                    settingEnabled: false,
                    for: ids
                )
                dictionary = updated
                return changed
            }
        }

        func restore(records: [DisabledMacOSShortcutRecord]) -> [Int] {
            let adjustments = records.map { record -> SpaceHotkeyAdjustment in
                SpaceHotkeyAdjustment(
                    symbolicID: record.symbolicID,
                    systemName: record.systemName,
                    targetEnabled: record.previousEnabled,
                    targetShortcut: record.wasRelocated
                        ? (record.previousEnabled ? (record.previousShortcut ?? record.shortcut) : record.previousShortcut)
                        : nil
                )
            }
            return apply(adjustments: adjustments)
        }
    }

    let hyperLeftBracket = try #require(KeyShortcut(string: "hyper+["))
    let hyperRightBracket = try #require(KeyShortcut(string: "hyper+]"))
    let store = RawSymbolicHotkeyStore(dictionary: [
        "79": ["enabled": true, "value": ["parameters": [65535, 33, 1966080], "type": "standard"]],
        "80": ["enabled": false, "value": ["parameters": [65535, 123, 8781824], "type": "standard"]],
        "81": ["enabled": true, "value": ["parameters": [65535, 30, 1966080], "type": "standard"]],
        "82": ["enabled": false, "value": ["parameters": [65535, 124, 8781824], "type": "standard"]]
    ])

    let service = MacOSShortcutReconciliationService(
        defaults: defaults,
        readSystemHotkeys: { store.read() },
        applyAdjustments: { adjustments, _ in store.apply(adjustments: adjustments) },
        disableHotkeys: { ids in store.disable(ids: ids) },
        enableHotkeys: { _ in [] },
        restoreHotkeys: { records, _ in store.restore(records: records) }
    )

    let config = CoreConfiguration.default
    #expect(config.general.autoDisableConflictingMacOSShortcuts == true)
    #expect(config.windows.shortcuts[.previousDesktop] == hyperLeftBracket)
    #expect(config.windows.shortcuts[.nextDesktop] == hyperRightBracket)

    let launchResult = service.resolveConflicts(for: config, showNotice: true)
    #expect(launchResult.changedCount == 2)
    #expect(launchResult.state.conflicts.isEmpty)
    #expect(store.disabledCalls == [Set<Int>()])

    let liveAfterLaunch = store.read()
    #expect(liveAfterLaunch[79]?.enabled == true)
    #expect(liveAfterLaunch[79]?.keyCode == SystemShortcutConflictResolver.relocatedSpaceLeft.keyCode)
    #expect(liveAfterLaunch[79]?.modifiers == SystemShortcutConflictResolver.relocatedSpaceLeft.modifiers)
    #expect(liveAfterLaunch[81]?.enabled == true)
    #expect(liveAfterLaunch[81]?.keyCode == SystemShortcutConflictResolver.relocatedSpaceRight.keyCode)
    #expect(liveAfterLaunch[81]?.modifiers == SystemShortcutConflictResolver.relocatedSpaceRight.modifiers)
    #expect(SymbolicHotkeysReader.isEnabled(for: .previousDesktop, in: liveAfterLaunch) == true)
    #expect(SymbolicHotkeysReader.isEnabled(for: .nextDesktop, in: liveAfterLaunch) == true)

    let stored = service.loadDisabledShortcuts()
    #expect(stored.count == 2)
    #expect(stored[0].symbolicID == 79)
    #expect(stored[0].wasRelocated == true)
    #expect(stored[0].previousEnabled == true)
    #expect(stored[0].previousShortcut == hyperLeftBracket)
    #expect(stored[1].symbolicID == 81)
    #expect(stored[1].wasRelocated == true)
    #expect(stored[1].previousEnabled == true)
    #expect(stored[1].previousShortcut == hyperRightBracket)

    // Clean quit restores 79 and 81 to enabled with their original Hyper+[ and Hyper+] bindings
    let restoreOutcome = service.restoreAllOnQuit(waitForActivation: true)
    #expect(restoreOutcome.changedSymbolicIDs == [79, 81])
    #expect(restoreOutcome.prunedStaleCount == 0)
    #expect(service.loadDisabledShortcuts().isEmpty)

    let liveAfterQuit = store.read()
    #expect(liveAfterQuit[79]?.enabled == true)
    #expect(liveAfterQuit[79]?.keyCode == hyperLeftBracket.keyCode)
    #expect(liveAfterQuit[79]?.modifiers == hyperLeftBracket.modifiers)
    #expect(liveAfterQuit[81]?.enabled == true)
    #expect(liveAfterQuit[81]?.keyCode == hyperRightBracket.keyCode)
    #expect(liveAfterQuit[81]?.modifiers == hyperRightBracket.modifiers)
}

@Test func undoStackEvictsLRUKeysAndTerminatedPIDs() {
    var stack = WindowUndoStack(maxDepth: 5, maxWindows: 3)
    let f1 = CGRect(x: 0, y: 0, width: 100, height: 100)
    let f2 = CGRect(x: 10, y: 10, width: 200, height: 200)
    let f3 = CGRect(x: 20, y: 20, width: 300, height: 300)
    let f4 = CGRect(x: 30, y: 30, width: 400, height: 400)

    stack.record(windowKey: "100-1", frame: f1)
    stack.record(windowKey: "100-2", frame: f2)
    stack.record(windowKey: "200-1", frame: f3)
    #expect(stack.trackedWindowCount == 3)

    stack.record(windowKey: "100-1", frame: f2)
    stack.record(windowKey: "300-1", frame: f4)
    #expect(stack.trackedWindowCount == 3)
    #expect(stack.pop(windowKey: "100-2") == nil)
    #expect(stack.pop(windowKey: "100-1") == f2)
    #expect(stack.pop(windowKey: "100-1") == f1)
    #expect(stack.trackedWindowCount == 2)

    stack.record(windowKey: "200-2", frame: f1)
    #expect(stack.trackedWindowCount == 3)
    stack.evict(pid: 200)
    #expect(stack.pop(windowKey: "200-1") == nil)
    #expect(stack.pop(windowKey: "200-2") == nil)
    #expect(stack.pop(windowKey: "300-1") == f4)
    #expect(stack.trackedWindowCount == 0)
}

@Test func windowManagerOnStatusMessageIsThreadSafe() async {
    let manager = WindowManager(config: WindowsConfig())
    await withTaskGroup(of: Void.self) { group in
        for idx in 0..<20 {
            group.addTask {
                manager.onStatusMessage = { _ in }
                _ = manager.onStatusMessage
                if idx.isMultiple(of: 2) {
                    manager.onStatusMessage = nil
                }
            }
        }
    }
    manager.onStatusMessage = nil
    #expect(manager.onStatusMessage == nil)
}

@Test func windowManagerResetTransientStateClearsActiveDragSnap() {
    let manager = WindowManager(config: WindowsConfig(enabled: true, gapPx: 0, dragSnapEnabled: true))
    manager.setDragSnapStateForTesting(isDraggingWindow: true, candidateAction: .rightHalf, suppressedForCurrentDrag: true)
    #expect(manager.dragSnapStateForTesting.isDraggingWindow == true)
    #expect(manager.dragSnapStateForTesting.candidateAction == .rightHalf)

    manager.resetTransientState()
    #expect(manager.dragSnapStateForTesting.isDraggingWindow == false)
    #expect(manager.dragSnapStateForTesting.candidateAction == nil)
    #expect(manager.dragSnapStateForTesting.suppressedForCurrentDrag == false)
}

@MainActor
@Test func snapPreviewOverlayShowAndHideLifecycle() {
    _ = NSApplication.shared
    let overlay = SnapPreviewOverlay()
    overlay.show(
        quartzRect: CGRect(x: 0, y: 25, width: 720, height: 875),
        primaryScreenHeight: 900,
        actionTitle: "Left Half"
    )
    overlay.show(
        quartzRect: CGRect(x: 720, y: 25, width: 720, height: 875),
        primaryScreenHeight: 900,
        actionTitle: nil
    )
    overlay.hide()
}

@Test func resolveDraggableTargetPIDRejectsOwnProcessAndNonNormalLayers() {
    let ownPID: pid_t = 4242
    let otherPID: pid_t = 9001

    // Own process settings window on top of another app -> must return nil (never hit-test own PID on axQueue)
    let ownOnTop: [WindowManager.HitTestWindowEntry] = [
        .init(ownerPID: ownPID, layer: 0, alpha: 1.0, bounds: CGRect(x: 100, y: 100, width: 780, height: 560)),
        .init(ownerPID: otherPID, layer: 0, alpha: 1.0, bounds: CGRect(x: 0, y: 25, width: 1440, height: 875))
    ]
    #expect(WindowManager.resolveDraggableTargetPID(at: CGPoint(x: 200, y: 200), in: ownOnTop, ownPID: ownPID) == nil)

    // Click outside Core Settings onto the underlying app -> resolves to otherPID
    #expect(WindowManager.resolveDraggableTargetPID(at: CGPoint(x: 50, y: 50), in: ownOnTop, ownPID: ownPID) == otherPID)

    // Non-normal layer (e.g. menu bar / popover / HUD overlay) on top -> must return nil
    let menuOnTop: [WindowManager.HitTestWindowEntry] = [
        .init(ownerPID: otherPID, layer: 101, alpha: 1.0, bounds: CGRect(x: 100, y: 25, width: 220, height: 300)),
        .init(ownerPID: otherPID, layer: 0, alpha: 1.0, bounds: CGRect(x: 0, y: 25, width: 1440, height: 875))
    ]
    #expect(WindowManager.resolveDraggableTargetPID(at: CGPoint(x: 150, y: 100), in: menuOnTop, ownPID: ownPID) == nil)

    // Invisible (alpha == 0) window above a normal window is ignored
    let invisibleOverlay: [WindowManager.HitTestWindowEntry] = [
        .init(ownerPID: ownPID, layer: 25, alpha: 0.0, bounds: CGRect(x: 0, y: 0, width: 1440, height: 900)),
        .init(ownerPID: otherPID, layer: 0, alpha: 1.0, bounds: CGRect(x: 0, y: 25, width: 1440, height: 875))
    ]
    #expect(WindowManager.resolveDraggableTargetPID(at: CGPoint(x: 200, y: 200), in: invisibleOverlay, ownPID: ownPID) == otherPID)
}

@Test func resolveTargetAppElementRejectsOwnProcessPID() {
    let ownPID: pid_t = 4242
    let ownApp = AXUIElementCreateApplication(ownPID)

    // Both systemFocusedApp and frontmostPID equal ownPID -> must return nil
    let resolvedBothOwn = WindowManager.resolveTargetAppElement(
        systemFocusedApp: { ownApp },
        frontmostPID: { ownPID },
        ownPID: ownPID
    )
    #expect(resolvedBothOwn == nil)

    // systemFocusedApp is ownPID, frontmostPID is another app -> falls back to other app
    let otherPID: pid_t = 9001
    let resolvedFallback = WindowManager.resolveTargetAppElement(
        systemFocusedApp: { ownApp },
        frontmostPID: { otherPID },
        ownPID: ownPID
    )
    var resolvedPID: pid_t = 0
    if let resolvedFallback {
        AXUIElementGetPid(resolvedFallback, &resolvedPID)
    }
    #expect(resolvedPID == otherPID)
}

@Test @MainActor func eligibleOwnWindowSelectsStandardVisibleResizableWindowsOnly() {
    _ = NSApplication.shared
    let standard = NSWindow(
        contentRect: NSRect(x: 100, y: 100, width: 700, height: 500),
        styleMask: [.titled, .closable, .resizable],
        backing: .buffered,
        defer: false
    )
    let panel = NSPanel(
        contentRect: NSRect(x: 100, y: 100, width: 300, height: 200),
        styleMask: [.titled, .resizable],
        backing: .buffered,
        defer: false
    )
    let fixedWindow = NSWindow(
        contentRect: NSRect(x: 100, y: 100, width: 500, height: 400),
        styleMask: [.titled, .closable],
        backing: .buffered,
        defer: false
    )

    // Hidden standard window is not eligible
    #expect(WindowManager.eligibleOwnWindow(keyWindow: standard, mainWindow: nil) == nil)

    standard.orderBack(nil)
    panel.orderBack(nil)
    fixedWindow.orderBack(nil)
    defer {
        standard.orderOut(nil)
        panel.orderOut(nil)
        fixedWindow.orderOut(nil)
    }

    #expect(WindowManager.eligibleOwnWindow(keyWindow: panel, mainWindow: standard) === standard)
    #expect(WindowManager.eligibleOwnWindow(keyWindow: fixedWindow, mainWindow: nil) == nil)
    #expect(WindowManager.eligibleOwnWindow(keyWindow: standard, mainWindow: nil) === standard)
}

@Test @MainActor func performOnOwnWindowSnapsAndRestoresWithoutAX() throws {
    _ = NSApplication.shared
    guard let screen = NSScreen.screens.first else { return }

    let win = NSWindow(
        contentRect: NSRect(x: screen.visibleFrame.minX + 120, y: screen.visibleFrame.minY + 120, width: 660, height: 480),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered,
        defer: false
    )
    win.minSize = NSSize(width: 400, height: 300)
    win.orderBack(nil)
    defer { win.orderOut(nil) }

    let initialFrame = win.frame
    var winConfig = CoreConfiguration.default.windows
    winConfig.gapPx = 0
    let manager = WindowManager(config: winConfig)

    #expect(manager.performOnOwnWindow(.leftHalf, window: win) == true)
    #expect(abs(win.frame.minX - screen.visibleFrame.minX) <= 2)
    #expect(abs(win.frame.width - floor(screen.visibleFrame.width / 2)) <= 2)

    #expect(manager.performOnOwnWindow(.rightHalf, window: win) == true)
    #expect(abs(win.frame.maxX - screen.visibleFrame.maxX) <= 2)

    #expect(manager.performOnOwnWindow(.maximize, window: win) == true)
    #expect(abs(win.frame.width - screen.visibleFrame.width) <= 2)
    #expect(abs(win.frame.height - screen.visibleFrame.height) <= 2)

    // Restore pops previous frame from undo stack
    #expect(manager.performOnOwnWindow(.restore, window: win) == true)
    #expect(abs(win.frame.maxX - screen.visibleFrame.maxX) <= 2)

    // Popping back twice returns to initial frame
    #expect(manager.performOnOwnWindow(.restore, window: win) == true)
    #expect(manager.performOnOwnWindow(.restore, window: win) == true)
    #expect(abs(win.frame.origin.x - initialFrame.origin.x) <= 2)
    #expect(abs(win.frame.width - initialFrame.width) <= 2)
}

@Test @MainActor func ownWindowTitlebarGrabPointTargetsOpenTitlebarClearOfTrafficLights() throws {
    _ = NSApplication.shared
    guard let screen = NSScreen.screens.first else { return }

    let win = NSWindow(
        contentRect: NSRect(x: screen.visibleFrame.minX + 100, y: screen.visibleFrame.minY + 100, width: 780, height: 520),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered,
        defer: false
    )
    win.orderBack(nil)
    defer { win.orderOut(nil) }

    let primaryHeight = screen.frame.height
    let quartzFrame = WindowGeometry.appKitToQuartz(rect: win.frame, primaryScreenHeight: primaryHeight)
    let grab = try #require(DesktopMover.ownWindowTitlebarGrabPoint(for: win, primaryScreenHeight: primaryHeight))

    #expect(grab.x > quartzFrame.minX + 100 && grab.x < quartzFrame.maxX - 16)
    #expect(grab.y >= quartzFrame.minY + 4 && grab.y <= quartzFrame.minY + 48)

    let borderless = NSWindow(
        contentRect: NSRect(x: 100, y: 100, width: 400, height: 300),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    #expect(DesktopMover.ownWindowTitlebarGrabPoint(for: borderless, primaryScreenHeight: primaryHeight) == nil)
}
