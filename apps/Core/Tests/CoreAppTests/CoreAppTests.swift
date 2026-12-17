import AppKit
import Foundation
import SwiftUI
import Testing
@testable import CoreConfig
@testable import CoreEventEngine
@testable import CoreUI
@testable import CoreWindows

@Suite("CoreUI — Native Status Menu, Settings & CLI")
struct CoreAppTests {
    @Test("CoreStatusMenuController builds a native NSMenu without custom views or Themes item")
    @MainActor
    func statusMenuBuildsNativeSystemItems() {
        let controller = CoreStatusMenuController(
            engineStatusProvider: { .active },
            onOpenSettings: {},
            onQuit: {}
        )

        let items = controller.menu.items
        #expect(controller.menu.title == "Core")
        #expect(items.count == 4)
        #expect(items.allSatisfy { $0.view == nil })
        #expect(items.contains { $0.title.localizedCaseInsensitiveContains("theme") } == false)

        #expect(items[0].isSectionHeader == true)
        #expect(items[0].title == "Core — Active")

        #expect(items[1].title == "Settings…")
        #expect(items[1].keyEquivalent == ",")
        #expect(items[1].keyEquivalentModifierMask == [.command])

        #expect(items[2].isSeparatorItem == true)

        #expect(items[3].title == "Quit Core")
        #expect(items[3].keyEquivalent == "q")
        #expect(items[3].keyEquivalentModifierMask == [.command])
    }

    @Test("CoreStatusMenuController refreshes engine status before opening")
    @MainActor
    func statusMenuRefreshesOnMenuWillOpen() {
        var status: CoreEngineStatus = .active

        let controller = CoreStatusMenuController(
            engineStatusProvider: { status },
            onOpenSettings: {},
            onQuit: {}
        )

        status = .paused
        controller.menuWillOpen(controller.menu)
        #expect(controller.menu.items[0].title == "Core — Paused")

        status = .configError
        controller.menuWillOpen(controller.menu)
        #expect(controller.menu.items[0].title == "Core — Config Error")
    }

    @Test("CoreStatusMenuController dispatches Settings and Quit actions")
    @MainActor
    func statusMenuDispatchesActions() {
        _ = NSApplication.shared
        var events: [String] = []
        let controller = CoreStatusMenuController(
            engineStatusProvider: { .active },
            onOpenSettings: { events.append("settings") },
            onQuit: { events.append("quit") }
        )

        controller.menu.performActionForItem(at: 1)
        controller.menu.performActionForItem(at: 3)

        #expect(events == ["settings", "quit"])
    }

    @Test("Full CoreStatusMenuController renders 4 module toggles, Reload Config, and Launch at Login without Themes")
    @MainActor
    func fullStatusMenuRendersNativeTogglesReloadAndLaunchAtLogin() {
        _ = NSApplication.shared
        var moduleState = CoreStatusMenuModuleState(
            hyperkeyEnabled: true,
            windowsEnabled: false,
            launcherEnabled: true,
            switcherEnabled: false,
            launchAtLogin: true
        )
        var events: [String] = []

        let controller = CoreStatusMenuController(
            engineStatusProvider: { .active },
            moduleStateProvider: { moduleState },
            onToggleModule: { module, enabled in
                events.append("toggle:\(module.title):\(enabled)")
                switch module {
                case .hyperkey: moduleState.hyperkeyEnabled = enabled
                case .windows: moduleState.windowsEnabled = enabled
                case .launcher: moduleState.launcherEnabled = enabled
                case .switcher: moduleState.switcherEnabled = enabled
                }
            },
            onOpenSettings: { events.append("settings") },
            onReloadConfig: { events.append("reload") },
            onToggleLaunchAtLogin: { enabled in
                events.append("login:\(enabled)")
                moduleState.launchAtLogin = enabled
            },
            onQuit: { events.append("quit") }
        )

        let items = controller.menu.items
        #expect(items.allSatisfy { $0.view == nil })
        // Header + 4 modules + sep + Settings + Reload Config + Launch at Login + sep + Quit = 11
        #expect(items.count == 11)
        #expect(items.contains { $0.title.localizedCaseInsensitiveContains("theme") } == false)
        #expect(items[0].isSectionHeader == true)
        #expect(items[0].title == "Core — Active")
        #expect(items[1].title == "Hyperkey")
        #expect(items[1].state == .on)
        #expect(items[2].title == "Window Manager")
        #expect(items[2].state == .off)
        #expect(items[3].title == "App Launcher")
        #expect(items[3].state == .on)
        #expect(items[4].title == "Window Switcher")
        #expect(items[4].state == .off)
        #expect(items[5].isSeparatorItem == true)
        #expect(items[6].title == "Settings…")
        #expect(items[7].title == "Reload Config")
        #expect(items[7].keyEquivalent == "r")
        #expect(items[7].keyEquivalentModifierMask == [.command])
        #expect(items[8].title == "Launch at Login")
        #expect(items[8].state == .on)
        #expect(items[9].isSeparatorItem == true)
        #expect(items[10].title == "Quit Core")

        controller.menu.performActionForItem(at: 1) // Hyperkey -> false
        controller.menu.performActionForItem(at: 2) // Window Manager -> true
        controller.menu.performActionForItem(at: 7) // Reload Config
        controller.menu.performActionForItem(at: 8) // Launch at Login -> false

        #expect(events == [
            "toggle:Hyperkey:false",
            "toggle:Window Manager:true",
            "reload",
            "login:false"
        ])

        moduleState.switcherEnabled = true
        moduleState.launchAtLogin = true
        controller.menuWillOpen(controller.menu)
        #expect(items[1].state == .off)
        #expect(items[2].state == .on)
        #expect(items[4].state == .on)
        #expect(items[8].state == .on)
    }

    @Test("SettingsTab includes only the 6 Core tabs without macOS or Themes")
    func settingsTabOrderMatchesCoreSpec() {
        #expect(SettingsTab.allCases == [.general, .hyperkey, .windows, .launcher, .switcher, .permissions])
        #expect(SettingsTab.allCases.map(\.title) == ["General", "Hyperkey", "Windows", "Launcher", "Switcher", "Permissions"])
    }

    @Test("SettingsViewModel detects internal and macOS shortcut conflicts across Windows, Launcher, and Switcher")
    @MainActor
    func settingsViewModelDetectsInternalAndMacOSConflicts() throws {
        let hyper6 = try #require(KeyShortcut(string: "hyper+6"))
        let cmdTab = try #require(KeyShortcut(string: "cmd+tab"))

        var config = CoreConfiguration.default
        let leftHalf = try #require(config.windows.shortcuts[.leftHalf])
        config.launcher.bindings.append(
            LauncherBinding(
                shortcut: leftHalf,
                bundleIdentifier: "com.example.testapp",
                appPath: "/Applications/TestApp.app",
                appName: "TestApp"
            )
        )

        let vm = SettingsViewModel(
            config: config,
            configPath: "/tmp/core-test-config.json",
            permissions: PermissionsMonitor()
        )

        let internalConflict = try #require(vm.conflict(for: leftHalf))
        #expect(internalConflict.owners.contains("Window: Left Half"))
        #expect(internalConflict.owners.contains("Launcher: TestApp"))
        #expect(vm.hasWindowConflicts == true)
        #expect(vm.hasLauncherConflicts == true)

        vm.config = .default
        vm.config.windows.shortcuts[.leftHalf] = hyper6
        vm.config.launcher.bindings.append(
            LauncherBinding(
                shortcut: cmdTab,
                bundleIdentifier: "com.example.tabapp",
                appPath: "/Applications/TabApp.app",
                appName: "TabApp"
            )
        )
        vm.missionControlHotkeys = [
            28: MissionControlHotkey(symbolicID: 28, keyCode: hyper6.keyCode, modifiers: hyper6.modifiers, enabled: true)
        ]
        vm.macOSConflicts = SystemShortcutConflictResolver.detectConflicts(in: vm.config, systemHotkeys: vm.missionControlHotkeys)

        let leftHalfMacOSConflict = try #require(
            vm.coreOwnerMacOSConflictDescription(owner: "Window: Left Half", shortcut: hyper6)
        )
        #expect(leftHalfMacOSConflict.contains("Save Picture of Screen as a File"))
        #expect(vm.hasWindowConflicts == true)
        #expect(vm.hasSwitcherConflicts == true)
    }

    @Test("SettingsViewModel clears Move Window Space warning when Window Manager is disabled")
    @MainActor
    func settingsViewModelClearsMoveWindowSpaceWarningWhenWindowsModuleDisabled() throws {
        let hyperLeft = try #require(KeyShortcut(string: "hyper+["))
        var config = CoreConfiguration.default
        config.windows.enabled = true
        config.windows.shortcuts = [.previousDesktop: hyperLeft]

        let vm = SettingsViewModel(
            config: config,
            configPath: "/tmp/core-test-config.json",
            permissions: PermissionsMonitor()
        )
        vm.missionControlHotkeys = [
            79: MissionControlHotkey(symbolicID: 79, keyCode: 123, modifiers: .control, enabled: false)
        ]
        #expect(vm.needsMoveWindowSpaceConfig == true)

        vm.config.windows.enabled = false
        #expect(vm.needsMoveWindowSpaceConfig == false)
    }

    @Test("SettingsViewModel reports configError when lastLoadError is set")
    @MainActor
    func settingsViewModelReportsConfigErrorStatus() {
        let vm = SettingsViewModel(
            config: .default,
            configPath: "/tmp/core-test-config.json",
            permissions: PermissionsMonitor()
        )
        #expect(vm.engineStatus == (vm.permissions.canRunEventTap ? .active : .paused))

        vm.lastLoadError = "Couldn't read config.json: syntax error"
        #expect(vm.engineStatus == .configError)
    }

    @Test("Native CoreUI views and MenuBarIconRenderer instantiate cleanly")
    @MainActor
    func nativeCoreUIViewsAndMenuIconInstantiateCleanly() {
        let menuImage = MenuBarIconRenderer.makeStatusBarImage()
        #expect(menuImage.isTemplate == true)
        #expect(menuImage.size == NSSize(width: 18, height: 18))

        let vm = SettingsViewModel(
            config: .default,
            configPath: "/tmp/core-test-config.json",
            permissions: PermissionsMonitor()
        )
        for tab in SettingsTab.allCases {
            vm.selectedTab = tab
            _ = SettingsView(model: vm)
        }
        for action in WindowAction.allCases {
            _ = SnapGlyphView(action: action)
        }
        _ = HUDToastPanel()
    }

    @Test("CoreCLI handles --help, -h, --restore-shortcuts, and passes through normal launch arguments")
    func coreCLIRestoreShortcutsAndHelpFlags() throws {
        var lines: [String] = []

        #expect(CoreCLI.handleArguments(["Core"], output: { lines.append($0) }) == nil)
        #expect(CoreCLI.handleArguments(["Core", "-psn_0_12345"], output: { lines.append($0) }) == nil)
        #expect(lines.isEmpty)

        #expect(CoreCLI.handleArguments(["Core", "--help"], output: { lines.append($0) }) == 0)
        #expect(lines.last?.contains("Usage: Core") == true)
        #expect(lines.last?.contains("--restore-shortcuts") == true)

        lines.removeAll()
        #expect(CoreCLI.handleArguments(["Core", "-h"], output: { lines.append($0) }) == 0)
        #expect(lines.last?.contains("Usage: Core") == true)

        lines.removeAll()
        let emptyCode = CoreCLI.handleArguments(
            ["Core", "--restore-shortcuts"],
            restore: { ShortcutRestoreOutcome(restoredRecords: [], changedSymbolicIDs: [], prunedStaleCount: 0) },
            output: { lines.append($0) }
        )
        #expect(emptyCode == 0)
        #expect(lines == ["No Core-disabled macOS shortcuts found to restore."])

        lines.removeAll()
        let cmdSpace = try #require(KeyShortcut(string: "cmd+space"))
        let records = [
            DisabledMacOSShortcutRecord(symbolicID: 64, systemName: "Show Spotlight Search", shortcut: cmdSpace),
            DisabledMacOSShortcutRecord(symbolicID: 79, systemName: "Move Left a Space", shortcut: SystemShortcutConflictResolver.relocatedSpaceLeft, wasRelocated: true)
        ]
        let restoredCode = CoreCLI.handleArguments(
            ["Core", "--restore-shortcuts"],
            restore: { ShortcutRestoreOutcome(restoredRecords: records, changedSymbolicIDs: [64, 79], prunedStaleCount: 0) },
            output: { lines.append($0) }
        )
        #expect(restoredCode == 0)
        #expect(lines == ["Restored 2 macOS shortcuts: Show Spotlight Search, Move Left a Space."])
    }
}

@Suite("CoreUI — Shortcut Recording Coordinator", .serialized)
struct ShortcutRecordingCoordinatorTests {
    @Test("ShortcutRecordingCoordinator allows bare function keys only when enabled")
    @MainActor
    func shortcutRecorderAllowsBareFunctionKeysOnlyWhenEnabled() {
        let coordinator = ShortcutRecordingCoordinator.shared
        let previousTapCheck = coordinator.isEventTapActive
        coordinator.isEventTapActive = { true }
        defer {
            coordinator.stopRecording()
            coordinator.isEventTapActive = previousTapCheck
        }

        var captured: KeyShortcut?
        coordinator.beginRecording(
            recorderID: "test.bareFKey.allowed",
            window: nil,
            allowsBareFunctionKeys: true,
            onCapture: { captured = $0 },
            onClear: {}
        )

        #expect(coordinator.handleRecordedKey(keyCode: 0, modifiers: []) == true)
        #expect(captured == nil)
        #expect(coordinator.isRecording == true)
        #expect(coordinator.inlineHint != nil)

        #expect(coordinator.handleRecordedKey(keyCode: 103, modifiers: []) == true)
        #expect(captured == KeyShortcut(keyCode: 103, modifiers: []))
        #expect(coordinator.isRecording == false)

        captured = nil
        coordinator.beginRecording(
            recorderID: "test.bareFKey.disallowed",
            window: nil,
            allowsBareFunctionKeys: false,
            onCapture: { captured = $0 },
            onClear: {}
        )
        #expect(coordinator.handleRecordedKey(keyCode: 103, modifiers: []) == true)
        #expect(captured == nil)
        #expect(coordinator.isRecording == true)
        #expect(coordinator.inlineHint != nil)
    }

    @Test("ShortcutRecordingCoordinator handles Escape, Delete, and Hyper capture via tap entry point")
    @MainActor
    func shortcutRecorderHandlesEscapeClearAndModifierCaptureViaTapEntryPoint() {
        let coordinator = ShortcutRecordingCoordinator.shared
        let previousTapCheck = coordinator.isEventTapActive
        coordinator.isEventTapActive = { true }
        defer {
            coordinator.stopRecording()
            coordinator.isEventTapActive = previousTapCheck
        }

        #expect(coordinator.handleRecordedKey(keyCode: 33, modifiers: .hyper) == false)

        var captured: KeyShortcut?
        var clearedCount = 0
        coordinator.beginRecording(
            recorderID: "test.escape",
            window: nil,
            onCapture: { captured = $0 },
            onClear: { clearedCount += 1 }
        )
        #expect(coordinator.handleRecordedKey(keyCode: 53, modifiers: []) == true)
        #expect(coordinator.isRecording == false)
        #expect(captured == nil)
        #expect(clearedCount == 0)

        coordinator.beginRecording(
            recorderID: "test.backspace",
            window: nil,
            onCapture: { captured = $0 },
            onClear: { clearedCount += 1 }
        )
        #expect(coordinator.handleRecordedKey(keyCode: 51, modifiers: []) == true)
        #expect(coordinator.isRecording == false)
        #expect(clearedCount == 1)

        coordinator.beginRecording(
            recorderID: "test.forwardDelete",
            window: nil,
            onCapture: { captured = $0 },
            onClear: { clearedCount += 1 }
        )
        #expect(coordinator.handleRecordedKey(keyCode: 117, modifiers: []) == true)
        #expect(coordinator.isRecording == false)
        #expect(clearedCount == 2)

        coordinator.beginRecording(
            recorderID: "test.hyper",
            window: nil,
            onCapture: { captured = $0 },
            onClear: { clearedCount += 1 }
        )
        #expect(coordinator.handleRecordedKey(keyCode: 33, modifiers: .hyper) == true)
        #expect(coordinator.isRecording == false)
        #expect(captured == KeyShortcut(keyCode: 33, modifiers: .hyper))
    }

    @Test("Deleting a non-last launcher binding cancels active recording and keeps ID-based bindings safe")
    @MainActor
    func removingNonLastLauncherBindingCancelsActiveRecordingAndFallbackBindingStaysSafe() throws {
        let coordinator = ShortcutRecordingCoordinator.shared
        let previousTapCheck = coordinator.isEventTapActive
        let previousRecordingChanged = coordinator.onRecordingChanged
        var recordingChanges: [Bool] = []
        coordinator.isEventTapActive = { true }
        coordinator.onRecordingChanged = { recordingChanges.append($0) }
        defer {
            coordinator.stopRecording()
            coordinator.isEventTapActive = previousTapCheck
            coordinator.onRecordingChanged = previousRecordingChanged
        }

        let firstShortcut = try #require(KeyShortcut(string: "hyper+1"))
        let secondShortcut = try #require(KeyShortcut(string: "hyper+2"))

        let firstBinding = LauncherBinding(
            shortcut: firstShortcut,
            bundleIdentifier: "com.example.first",
            appPath: "/Applications/First.app",
            appName: "FirstApp",
            toggleHide: true
        )
        let secondBinding = LauncherBinding(
            shortcut: secondShortcut,
            bundleIdentifier: "com.example.second",
            appPath: "/Applications/Second.app",
            appName: "SecondApp",
            toggleHide: true
        )

        var config = CoreConfiguration.default
        config.launcher.bindings = [
            LauncherBinding.defaultFinderBinding(),
            firstBinding,
            secondBinding
        ]

        let vm = SettingsViewModel(
            config: config,
            configPath: "/tmp/core-test-config.json",
            permissions: PermissionsMonitor()
        )
        vm.selectedTab = .launcher

        var commitCount = 0
        vm.onConfigChanged = { _ in commitCount += 1 }

        let hosting = NSHostingController(rootView: SettingsView(model: vm))
        hosting.view.frame = NSRect(x: 0, y: 0, width: 760, height: 520)
        hosting.view.layoutSubtreeIfNeeded()

        let deletedRowBinding = vm.launcherBinding(id: firstBinding.id, fallback: firstBinding)
        let trailingRowBinding = vm.launcherBinding(id: secondBinding.id, fallback: secondBinding)

        coordinator.beginRecording(
            recorderID: SettingsViewModel.launcherRecorderID(for: firstBinding.id),
            window: nil,
            onCapture: { _ in },
            onClear: {}
        )
        #expect(coordinator.isRecording == true)
        #expect(coordinator.activeRecorderID == SettingsViewModel.launcherRecorderID(for: firstBinding.id))

        // Delete the non-last row while its recorder is active
        vm.removeLauncherBinding(id: firstBinding.id)
        hosting.view.layoutSubtreeIfNeeded()

        #expect(coordinator.isRecording == false)
        #expect(coordinator.activeRecorderID == nil)
        #expect(recordingChanges == [true, false])
        #expect(commitCount == 1)
        #expect(vm.config.launcher.bindings.map(\.id) == [
            LauncherBinding.defaultFinderBinding().id,
            secondBinding.id
        ])

        // Post-deletion reads/writes on the stale binding fall back gracefully without crashing or committing
        #expect(deletedRowBinding.wrappedValue.id == firstBinding.id)
        #expect(deletedRowBinding.wrappedValue.toggleHide == true)
        deletedRowBinding.wrappedValue.toggleHide = false
        #expect(commitCount == 1)

        // Trailing row keeps its own ID-backed binding after the preceding row is removed
        trailingRowBinding.wrappedValue.toggleHide = false
        #expect(commitCount == 2)
        #expect(vm.config.launcher.bindings.last?.id == secondBinding.id)
        #expect(vm.config.launcher.bindings.last?.toggleHide == false)

        // Persistent Finder binding cannot be removed
        let finderID = LauncherBinding.defaultFinderBinding().id
        vm.removeLauncherBinding(id: finderID)
        #expect(vm.config.launcher.bindings.count == 2)
        #expect(commitCount == 2)
    }
}
