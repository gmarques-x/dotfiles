import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import CoreConfig
@testable import CoreEventEngine
@testable import CoreThemes
@testable import CoreUI
@testable import CoreWindows

@Suite("CoreUI — Native Status Menu, Settings, Themes & CLI")
struct CoreAppTests {
    @Test("CoreStatusMenuController renders status/theme header rows, Themes, Settings…, Reload Config, and Quit Core")
    @MainActor
    func statusMenuBuildsNativeSystemItems() {
        let controller = CoreStatusMenuController(
            onOpenThemes: {},
            onOpenSettings: {},
            onReloadConfig: {},
            onQuit: {}
        )

        let items = controller.menu.items
        #expect(controller.menu.title == "Core")
        #expect(items.count == 8)
        #expect(items.allSatisfy { $0.view == nil })
        #expect(items.allSatisfy { $0.submenu == nil })

        #expect(items[0].title == "Status: Active")
        #expect(items[0].isEnabled == false)
        #expect(items[1].title == "Theme: Everforest Dark")
        #expect(items[1].isEnabled == false)
        #expect(items[2].isSeparatorItem == true)

        #expect(items[3].title == "Themes")
        #expect(items[3].keyEquivalent == "t")
        #expect(items[3].keyEquivalentModifierMask == [.control, .option, .shift, .command])

        #expect(items[4].title == "Settings…")
        #expect(items[4].keyEquivalent == ",")
        #expect(items[4].keyEquivalentModifierMask == [.command])

        #expect(items[5].title == "Reload Config")
        #expect(items[5].keyEquivalent == "r")
        #expect(items[5].keyEquivalentModifierMask == [.command])

        #expect(items[6].isSeparatorItem == true)

        #expect(items[7].title == "Quit Core")
        #expect(items[7].keyEquivalent == "q")
        #expect(items[7].keyEquivalentModifierMask == [.command])

        controller.update(status: .paused, themeName: "Nord Light")
        #expect(items[0].title == "Status: Paused")
        #expect(items[1].title == "Theme: Nord Light")
    }

    @Test("ThemesShortcutHandler triggers on hyper+t, ignores auto-repeat, and passes cmd+t through")
    func themesShortcutHandlerMatchesHyperTOnly() throws {
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            func increment() { lock.withLock { value += 1 } }
            func get() -> Int { lock.withLock { value } }
        }
        let counter = Counter()
        let handler = ThemesShortcutHandler {
            counter.increment()
        }
        let tKeyCode = try #require(KeyShortcut(string: "hyper+t")?.keyCode)

        let cmdT = KeyEvent(kind: .keyDown, keyCode: tKeyCode, modifiers: [.command], isAutoRepeat: false, timestampNs: 0, userData: 0)
        #expect(handler.handleKeyDown(cmdT) == false)

        let hyperTRepeat = KeyEvent(kind: .keyDown, keyCode: tKeyCode, modifiers: .hyper, isAutoRepeat: true, timestampNs: 0, userData: 0)
        #expect(handler.handleKeyDown(hyperTRepeat) == false)

        let hyperT = KeyEvent(kind: .keyDown, keyCode: tKeyCode, modifiers: .hyper, isAutoRepeat: false, timestampNs: 0, userData: 0)
        #expect(handler.handleKeyDown(hyperT) == true)
        #expect(counter.get() == 1)
    }

    @Test("CoreStatusMenuController dispatches Themes, Settings, Reload Config, and Quit actions")
    @MainActor
    func statusMenuDispatchesActions() {
        _ = NSApplication.shared
        var events: [String] = []
        let controller = CoreStatusMenuController(
            onOpenThemes: { events.append("themes") },
            onOpenSettings: { events.append("settings") },
            onReloadConfig: { events.append("reload") },
            onQuit: { events.append("quit") }
        )

        controller.menu.performActionForItem(at: 3)
        controller.menu.performActionForItem(at: 4)
        controller.menu.performActionForItem(at: 5)
        controller.menu.performActionForItem(at: 7)

        #expect(events == ["themes", "settings", "reload", "quit"])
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

    @Test("DotfilesThemeMonitor loads and live-reloads theme.json palette")
    @MainActor
    func dotfilesThemeMonitorReloadsPalette() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("core-theme-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let themeURL = tmpDir.appendingPathComponent("theme.json")
        let monitor = DotfilesThemeMonitor(themeFileURL: themeURL)
        #expect(monitor.palette == .everforestDark)
        #expect(monitor.palette.isDark == true)

        let lightJSON = """
        {
          "id": "nord-light",
          "name": "Nord Light",
          "mode": "light",
          "accent": "blue",
          "accent_hex": "#5e81ac",
          "bg_dim": "#e5e9f0",
          "bg": "#eceff4",
          "bg1": "#f5f7fa",
          "bg2": "#d8dee9",
          "bg3": "#b8c2d1",
          "fg": "#2e3440",
          "grey": "#57647d",
          "grey2": "#4c566a",
          "red": "#bf616a",
          "orange": "#c06b4e",
          "yellow": "#a67c2e",
          "green": "#5b8045",
          "aqua": "#3b7a85",
          "blue": "#5e81ac",
          "purple": "#8b5e83",
          "selection_bg": "#cbd5e3"
        }
        """
        try lightJSON.write(to: themeURL, atomically: true, encoding: .utf8)

        var observed: [String] = []
        monitor.onPaletteChanged = { observed.append($0.id) }
        let changed = monitor.reloadNow()

        #expect(changed == true)
        #expect(monitor.palette.id == "nord-light")
        #expect(monitor.palette.isDark == false)
        #expect(monitor.palette.colorScheme == .light)
        #expect(observed == ["nord-light"])
        #expect(monitor.reloadNow() == false)

        let resolved = DotfilesThemeMonitor.defaultThemeFileURL(
            environment: ["XDG_STATE_HOME": "/tmp/custom-state"],
            homeDirectory: URL(fileURLWithPath: "/tmp/home")
        )
        #expect(resolved.path == "/tmp/custom-state/dotfiles/theme.json")
    }

    @Test("ThemesViewModel, ThemesView, and CreateThemeSheet work cleanly with sandboxed store")
    @MainActor
    func themesViewModelAndViewsWorkInSandbox() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("core-themes-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let repo = tmp.appendingPathComponent("dotfiles", isDirectory: true)
        let themesDir = repo.appendingPathComponent("themes", isDirectory: true)
        let wallDir = themesDir.appendingPathComponent("wallpapers", isDirectory: true)
        let binDir = repo.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: wallDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)

        // Write two minimal valid PNGs
        func makePNG(_ url: URL, rgb: (UInt8, UInt8, UInt8)) throws {
            var px = [UInt8](repeating: 0, count: 16 * 16 * 4)
            for i in stride(from: 0, to: px.count, by: 4) {
                px[i] = rgb.0; px[i + 1] = rgb.1; px[i + 2] = rgb.2; px[i + 3] = 255
            }
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            let ctx = try #require(CGContext(
                data: &px, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ))
            let img = try #require(ctx.makeImage())
            let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(dest, img, nil)
            #expect(CGImageDestinationFinalize(dest))
        }

        let efPNG = wallDir.appendingPathComponent("everforest-dark.png")
        let nlPNG = wallDir.appendingPathComponent("nord-light.png")
        let dropPNG = tmp.appendingPathComponent("dropped_fjord.png")
        try makePNG(efPNG, rgb: (45, 53, 59))
        try makePNG(nlPNG, rgb: (236, 239, 244))
        try makePNG(dropPNG, rgb: (38, 72, 92))

        let manifest = """
        {
          "version": 1,
          "default": "everforest-dark",
          "themes": [
            {
              "id": "everforest-dark", "family": "everforest", "name": "Everforest Dark", "mode": "dark", "accent": "green",
              "bg_dim": "#232a2e", "bg": "#2d353b", "bg1": "#343f44", "bg2": "#3d484d", "bg3": "#475258",
              "fg": "#d3c6aa", "grey": "#7a8478", "grey2": "#859289",
              "red": "#e67e80", "orange": "#e69875", "yellow": "#dbbc7f", "green": "#a7c080", "aqua": "#83c092", "blue": "#7fbbb3", "purple": "#d699b6",
              "selection_bg": "#543a48",
              "ansi": ["#475258","#e67e80","#a7c080","#dbbc7f","#7fbbb3","#d699b6","#83c092","#d3c6aa","#7a8478","#e67e80","#a7c080","#dbbc7f","#7fbbb3","#d699b6","#83c092","#d3c6aa"],
              "wallpaper": "wallpapers/everforest-dark.png"
            },
            {
              "id": "nord-light", "family": "nord", "name": "Nord Light", "mode": "light", "accent": "blue",
              "bg_dim": "#e5e9f0", "bg": "#eceff4", "bg1": "#f5f7fa", "bg2": "#d8dee9", "bg3": "#b8c2d1",
              "fg": "#2e3440", "grey": "#57647d", "grey2": "#4c566a",
              "red": "#bf616a", "orange": "#c06b4e", "yellow": "#a67c2e", "green": "#5b8045", "aqua": "#3b7a85", "blue": "#5e81ac", "purple": "#8b5e83",
              "selection_bg": "#cbd5e3",
              "ansi": ["#2e3440","#bf616a","#5b8045","#a67c2e","#5e81ac","#8b5e83","#3b7a85","#d8dee9","#616e88","#b54854","#4d7238","#946c22","#4d709c","#7d5075","#2f6973","#eceff4"],
              "wallpaper": "wallpapers/nord-light.png"
            }
          ]
        }
        """
        try manifest.write(to: themesDir.appendingPathComponent("palettes.json"), atomically: true, encoding: .utf8)

        let stubCLI = binDir.appendingPathComponent("themes")
        try "#!/usr/bin/env bash\necho '{\"target\":\"wallpaper\",\"status\":\"done\",\"detail\":\"ok\"}'\n"
            .write(to: stubCLI, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stubCLI.path)

        let paths = DotfilesPaths(
            dotfilesDirectory: repo,
            themesCLIURL: stubCLI,
            userThemesDirectory: tmp.appendingPathComponent("user-themes", isDirectory: true),
            activeThemeStateURL: tmp.appendingPathComponent("state/theme", isDirectory: false)
        )
        let store = ThemeCatalogStore(paths: paths)
        let vm = ThemesViewModel(store: store, runner: ThemeApplyRunner(paths: paths))

        #expect(vm.filteredBuiltInThemes.count == 2)
        vm.filter = .dark
        #expect(vm.filteredBuiltInThemes.map(\.id) == ["everforest-dark"])
        vm.filter = .light
        #expect(vm.filteredBuiltInThemes.map(\.id) == ["nord-light"])
        vm.filter = .all

        // Importing onto inactive nord-light adds to shelf & selects it without switching active theme
        vm.importWallpapers([dropPNG], intoThemeID: "nord-light")
        #expect(vm.selectedThemeID == "nord-light")
        #expect(vm.snapshot.wallpapers(for: "nord-light").count == 2)
        #expect(vm.snapshot.activeThemeID == "everforest-dark")

        // CreateThemeDraft + CreateThemeSheet instantiate and update mode cleanly
        let extracted = try WallpaperPaletteExtractor.extract(
            fromImageURL: dropPNG,
            name: "Dropped Fjord",
            id: "custom-dropped-fjord",
            mode: .dark
        )
        let draft = CreateThemeDraft(
            sourceImageURL: dropPNG,
            name: "Dropped Fjord",
            mode: .dark,
            accentOverride: nil,
            extracted: extracted
        )
        vm.createDraft = draft
        vm.updateDraft(mode: .light)
        #expect(vm.createDraft?.mode == .light)
        #expect(vm.createDraft?.extracted.entry.mode == .light)

        _ = ThemesView(model: vm)
        if let activeDraft = vm.createDraft {
            _ = CreateThemeSheet(model: vm, draft: activeDraft)
        }
    }

    @Test("ThemesViewModel.applyTheme executes runner, streams target events, and resets isApplying cleanly")
    @MainActor
    func themesViewModelApplyThemeCompletesAndResetsState() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("core-themes-apply-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let repo = tmp.appendingPathComponent("dotfiles", isDirectory: true)
        let themesDir = repo.appendingPathComponent("themes", isDirectory: true)
        let wallDir = themesDir.appendingPathComponent("wallpapers", isDirectory: true)
        let binDir = repo.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: wallDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)

        var px = [UInt8](repeating: 80, count: 160 * 90 * 4)
        for i in stride(from: 3, to: px.count, by: 4) { px[i] = 255 }
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try #require(CGContext(
            data: &px, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 160 * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        let img = try #require(ctx.makeImage())
        let wpURL = wallDir.appendingPathComponent("everforest-dark.png")
        let dest = try #require(CGImageDestinationCreateWithURL(wpURL as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        #expect(CGImageDestinationFinalize(dest))

        let manifest = """
        {
          "version": 1,
          "default": "everforest-dark",
          "themes": [
            {
              "id": "everforest-dark", "family": "everforest", "name": "Everforest Dark", "mode": "dark", "accent": "green",
              "bg_dim": "#232a2e", "bg": "#2d353b", "bg1": "#343f44", "bg2": "#3d484d", "bg3": "#475258",
              "fg": "#d3c6aa", "grey": "#7a8478", "grey2": "#859289",
              "red": "#e67e80", "orange": "#e69875", "yellow": "#dbbc7f", "green": "#a7c080", "aqua": "#83c092", "blue": "#7fbbb3", "purple": "#d699b6",
              "selection_bg": "#543a48",
              "ansi": ["#475258","#e67e80","#a7c080","#dbbc7f","#7fbbb3","#d699b6","#83c092","#d3c6aa","#7a8478","#e67e80","#a7c080","#dbbc7f","#7fbbb3","#d699b6","#83c092","#d3c6aa"],
              "wallpaper": "wallpapers/everforest-dark.png"
            }
          ]
        }
        """
        try manifest.write(to: themesDir.appendingPathComponent("palettes.json"), atomically: true, encoding: .utf8)

        let stubCLI = binDir.appendingPathComponent("themes")
        try """
        #!/usr/bin/env bash
        echo '{"target":"ghostty","status":"done","detail":"ok"}'
        echo '{"target":"wallpaper","status":"done","detail":"ok"}'
        """.write(to: stubCLI, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stubCLI.path)

        let paths = DotfilesPaths(
            dotfilesDirectory: repo,
            themesCLIURL: stubCLI,
            userThemesDirectory: tmp.appendingPathComponent("user-themes", isDirectory: true),
            activeThemeStateURL: tmp.appendingPathComponent("state/theme", isDirectory: false)
        )
        let vm = ThemesViewModel(store: ThemeCatalogStore(paths: paths), runner: ThemeApplyRunner(paths: paths))
        var appliedCallbackCount = 0
        vm.onThemeApplied = { appliedCallbackCount += 1 }

        vm.applyTheme(id: "everforest-dark")
        #expect(vm.isApplying == true)

        for _ in 0..<40 where vm.isApplying {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(vm.isApplying == false)
        #expect(appliedCallbackCount == 1)
        #expect(vm.targetStatuses["ghostty"]?.status == "done")
        #expect(vm.targetStatuses["wallpaper"]?.status == "done")
        #expect(vm.statusNotice?.tone == .success)

        let hosting = NSHostingController(rootView: ThemesView(model: vm))
        hosting.view.frame = NSRect(x: 0, y: 0, width: 880, height: 610)
        hosting.view.layoutSubtreeIfNeeded()
    }

    @Test("ShortcutRecordingCoordinator rejects Shift-only printable keys and allows Shift+Function keys")
    @MainActor
    func shortcutRecorderRejectsShiftOnlyPrintableKeys() {
        let coordinator = ShortcutRecordingCoordinator.shared
        let previousTapCheck = coordinator.isEventTapActive
        coordinator.isEventTapActive = { true }
        defer {
            coordinator.stopRecording()
            coordinator.isEventTapActive = previousTapCheck
        }

        var captured: KeyShortcut?
        coordinator.beginRecording(
            recorderID: "test.shiftOnly",
            window: nil,
            allowsBareFunctionKeys: false,
            onCapture: { captured = $0 },
            onClear: {}
        )

        // Shift+A (keyCode 0) must be rejected with inline hint
        #expect(coordinator.handleRecordedKey(keyCode: 0, modifiers: [.shift]) == true)
        #expect(captured == nil)
        #expect(coordinator.isRecording == true)
        #expect(coordinator.inlineHint == "Shift alone cannot be used — add ⌘, ⌥, ⌃, or Hyper")

        // Shift+Space (keyCode 49) must also be rejected
        #expect(coordinator.handleRecordedKey(keyCode: 49, modifiers: [.shift]) == true)
        #expect(captured == nil)
        #expect(coordinator.isRecording == true)

        // Shift+F5 (keyCode 96) is a function key and is allowed
        #expect(coordinator.handleRecordedKey(keyCode: 96, modifiers: [.shift]) == true)
        #expect(captured == KeyShortcut(keyCode: 96, modifiers: [.shift]))
        #expect(coordinator.isRecording == false)
    }

    @Test("Hosted ShortcutRecorderView stays active across recording UI transitions and commits captured launcher shortcut")
    @MainActor
    func hostedShortcutRecorderStaysActiveAndCommitsLauncherShortcut() throws {
        _ = NSApplication.shared
        let coordinator = ShortcutRecordingCoordinator.shared
        let previousTapCheck = coordinator.isEventTapActive
        let previousRecordingChanged = coordinator.onRecordingChanged
        coordinator.isEventTapActive = { true }
        defer {
            coordinator.stopRecording()
            coordinator.isEventTapActive = previousTapCheck
            coordinator.onRecordingChanged = previousRecordingChanged
        }

        let initialShortcut = try #require(KeyShortcut(string: "hyper+g"))
        let replacementShortcut = try #require(KeyShortcut(string: "hyper+k"))
        let appBinding = LauncherBinding(
            shortcut: initialShortcut,
            bundleIdentifier: "com.example.ghostty",
            appPath: "/Applications/Ghostty.app",
            appName: "Ghostty",
            toggleHide: true
        )

        var config = CoreConfiguration.default
        config.launcher.bindings = [
            LauncherBinding.defaultFinderBinding(),
            appBinding
        ]

        let vm = SettingsViewModel(
            config: config,
            configPath: "/tmp/core-test-config.json",
            permissions: PermissionsMonitor()
        )
        vm.selectedTab = .launcher

        var committedShortcuts: [KeyShortcut?] = []
        vm.onConfigChanged = { updated in
            committedShortcuts.append(updated.launcher.bindings.first(where: { $0.id == appBinding.id })?.shortcut)
        }

        let hosting = NSHostingController(rootView: SettingsView(model: vm))
        let window = NSWindow(contentViewController: hosting)
        window.setFrame(NSRect(x: -2000, y: -2000, width: 780, height: 560), display: true)
        window.orderFront(nil)
        defer { window.close() }
        hosting.view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        let recorderID = SettingsViewModel.launcherRecorderID(for: appBinding.id)
        let rowBinding = vm.launcherBinding(id: appBinding.id, fallback: appBinding)
        coordinator.beginRecording(
            recorderID: recorderID,
            window: window,
            onCapture: { captured in
                rowBinding.shortcut.wrappedValue = captured
            },
            onClear: {
                rowBinding.shortcut.wrappedValue = nil
            }
        )

        // Pump SwiftUI display/layout pass after isRecording flips to true; WindowLifecycleAnchor must not dismantle and cancel capture.
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        #expect(coordinator.isRecording == true)
        #expect(coordinator.activeRecorderID == recorderID)

        // Rejected bare key shows inline hint without cancelling active recording.
        #expect(coordinator.handleRecordedKey(keyCode: 0, modifiers: []) == true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        #expect(coordinator.isRecording == true)
        #expect(coordinator.activeRecorderID == recorderID)
        #expect(coordinator.inlineHint != nil)

        // Valid modifier + key commits the new shortcut and exits recording cleanly.
        #expect(coordinator.handleRecordedKey(keyCode: replacementShortcut.keyCode, modifiers: replacementShortcut.modifiers) == true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        #expect(coordinator.isRecording == false)
        #expect(vm.config.launcher.bindings.first(where: { $0.id == appBinding.id })?.shortcut == replacementShortcut)
        #expect(committedShortcuts.last == replacementShortcut)

        // Unassigned row (Finder) also stays active when entering recording, then cancels cleanly on tab switch.
        let finderID = SettingsViewModel.launcherRecorderID(for: LauncherBinding.defaultFinderBinding().id)
        coordinator.beginRecording(
            recorderID: finderID,
            window: window,
            onCapture: { _ in },
            onClear: {}
        )
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        #expect(coordinator.isRecording == true)
        #expect(coordinator.activeRecorderID == finderID)

        vm.selectedTab = .general
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        #expect(coordinator.isRecording == false)
    }

    @Test("Clicking a hosted ShortcutRecorderView button enters recording, stays active, and captures shortcut")
    @MainActor
    func clickingHostedShortcutRecorderButtonEntersAndKeepsRecordingMode() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let coordinator = ShortcutRecordingCoordinator.shared
        let previousTapCheck = coordinator.isEventTapActive
        coordinator.isEventTapActive = { true }
        defer {
            coordinator.stopRecording()
            coordinator.isEventTapActive = previousTapCheck
        }

        final class ShortcutBox {
            var value: KeyShortcut?
        }
        let box = ShortcutBox()
        let recorderID = "test.click.launcher"
        let recorderView = ShortcutRecorderView(
            shortcut: Binding(
                get: { box.value },
                set: { box.value = $0 }
            ),
            placeholder: "Unassigned",
            actionLabel: "Ghostty",
            recorderID: recorderID
        )
        .frame(width: 240, height: 80)

        let hosting = NSHostingController(rootView: recorderView)
        let window = NSWindow(contentViewController: hosting)
        window.setFrame(NSRect(x: -2000, y: -2000, width: 240, height: 80), display: true)
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        hosting.view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        let clickPoint = NSPoint(x: hosting.view.bounds.midX, y: hosting.view.bounds.midY)
        let now = ProcessInfo.processInfo.systemUptime
        let down = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: clickPoint,
            modifierFlags: [],
            timestamp: now,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1.0
        ))
        let up = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: clickPoint,
            modifierFlags: [],
            timestamp: now + 0.03,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 0.0
        ))
        window.sendEvent(down)
        window.sendEvent(up)

        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        #expect(coordinator.isRecording == true)
        #expect(coordinator.activeRecorderID == recorderID)

        let targetShortcut = try #require(KeyShortcut(string: "hyper+q"))
        #expect(coordinator.handleRecordedKey(keyCode: targetShortcut.keyCode, modifiers: targetShortcut.modifiers) == true)
        #expect(coordinator.isRecording == false)
        #expect(box.value == targetShortcut)
    }

    @Test("Core Settings switch toggles align at the trailing edge of every tab")
    @MainActor
    func settingsSwitchTogglesAlignAtTrailingEdge() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        func collectSwitches(in view: NSView) -> [NSSwitch] {
            var result: [NSSwitch] = []
            if let sw = view as? NSSwitch {
                result.append(sw)
            }
            for subview in view.subviews {
                result.append(contentsOf: collectSwitches(in: subview))
            }
            return result
        }

        let vm = SettingsViewModel(
            config: .default,
            configPath: "/tmp/core-test-config.json",
            permissions: PermissionsMonitor()
        )

        let hosting = NSHostingController(rootView: SettingsView(model: vm))
        let window = NSWindow(contentViewController: hosting)
        window.setFrame(NSRect(x: -2000, y: -2000, width: 780, height: 640), display: true)
        window.orderFront(nil)
        defer { window.close() }

        let tabsWithSwitches: [(SettingsTab, Int)] = [
            (.general, 6),
            (.hyperkey, 1),
            (.windows, 2),
            (.launcher, 1),
            (.switcher, 6)
        ]

        for (tab, expectedMinCount) in tabsWithSwitches {
            vm.selectedTab = tab
            hosting.view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            hosting.view.layoutSubtreeIfNeeded()

            let switches = collectSwitches(in: hosting.view)
            #expect(switches.count >= expectedMinCount)

            let trailingThreshold = hosting.view.bounds.width - 80
            let maxXs = switches.map { sw in
                sw.convert(sw.bounds, to: hosting.view).maxX
            }
            let firstMaxX = try #require(maxXs.first)
            for maxX in maxXs {
                #expect(maxX >= trailingThreshold)
                #expect(abs(maxX - firstMaxX) <= 2.0)
            }
        }
    }

    @Test("ThemesViewModel async draft updates guard stale generations, sync filter selection, and validate name")
    @MainActor
    func themesViewModelAsyncDraftGenerationAndFilterSync() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("core-themes-async-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let repo = tmp.appendingPathComponent("dotfiles", isDirectory: true)
        let themesDir = repo.appendingPathComponent("themes", isDirectory: true)
        let wallDir = themesDir.appendingPathComponent("wallpapers", isDirectory: true)
        try FileManager.default.createDirectory(at: wallDir, withIntermediateDirectories: true)

        func makePNG(_ url: URL, rgb: (UInt8, UInt8, UInt8)) throws {
            var px = [UInt8](repeating: 0, count: 24 * 24 * 4)
            for i in stride(from: 0, to: px.count, by: 4) {
                px[i] = rgb.0; px[i + 1] = rgb.1; px[i + 2] = rgb.2; px[i + 3] = 255
            }
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            let ctx = try #require(CGContext(
                data: &px, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 24 * 4,
                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ))
            let img = try #require(ctx.makeImage())
            let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(dest, img, nil)
            #expect(CGImageDestinationFinalize(dest))
        }

        let efPNG = wallDir.appendingPathComponent("everforest-dark.png")
        let nlPNG = wallDir.appendingPathComponent("nord-light.png")
        let dropPNG = tmp.appendingPathComponent("fjord.png")
        try makePNG(efPNG, rgb: (45, 53, 59))
        try makePNG(nlPNG, rgb: (236, 239, 244))
        try makePNG(dropPNG, rgb: (42, 86, 118))

        let manifest = """
        {
          "version": 1,
          "default": "everforest-dark",
          "themes": [
            {
              "id": "everforest-dark", "family": "everforest", "name": "Everforest Dark", "mode": "dark", "accent": "green",
              "bg_dim": "#232a2e", "bg": "#2d353b", "bg1": "#343f44", "bg2": "#3d484d", "bg3": "#475258",
              "fg": "#d3c6aa", "grey": "#7a8478", "grey2": "#859289",
              "red": "#e67e80", "orange": "#e69875", "yellow": "#dbbc7f", "green": "#a7c080", "aqua": "#83c092", "blue": "#7fbbb3", "purple": "#d699b6",
              "selection_bg": "#543a48",
              "ansi": ["#475258","#e67e80","#a7c080","#dbbc7f","#7fbbb3","#d699b6","#83c092","#d3c6aa","#7a8478","#e67e80","#a7c080","#dbbc7f","#7fbbb3","#d699b6","#83c092","#d3c6aa"],
              "wallpaper": "wallpapers/everforest-dark.png"
            },
            {
              "id": "nord-light", "family": "nord", "name": "Nord Light", "mode": "light", "accent": "blue",
              "bg_dim": "#e5e9f0", "bg": "#eceff4", "bg1": "#f5f7fa", "bg2": "#d8dee9", "bg3": "#b8c2d1",
              "fg": "#2e3440", "grey": "#57647d", "grey2": "#4c566a",
              "red": "#bf616a", "orange": "#c06b4e", "yellow": "#a67c2e", "green": "#5b8045", "aqua": "#3b7a85", "blue": "#5e81ac", "purple": "#8b5e83",
              "selection_bg": "#cbd5e3",
              "ansi": ["#2e3440","#bf616a","#5b8045","#a67c2e","#5e81ac","#8b5e83","#3b7a85","#d8dee9","#616e88","#b54854","#4d7238","#946c22","#4d709c","#7d5075","#2f6973","#eceff4"],
              "wallpaper": "wallpapers/nord-light.png"
            }
          ]
        }
        """
        try manifest.write(to: themesDir.appendingPathComponent("palettes.json"), atomically: true, encoding: .utf8)

        let paths = DotfilesPaths(
            dotfilesDirectory: repo,
            themesCLIURL: repo.appendingPathComponent("bin/themes"),
            userThemesDirectory: tmp.appendingPathComponent("user-themes", isDirectory: true),
            activeThemeStateURL: tmp.appendingPathComponent("state/theme", isDirectory: false)
        )
        let vm = ThemesViewModel(store: ThemeCatalogStore(paths: paths), runner: ThemeApplyRunner(paths: paths))
        #expect(vm.selectedThemeID == "everforest-dark")

        vm.filter = .light
        #expect(vm.selectedThemeID == "nord-light")
        vm.filter = .dark
        #expect(vm.selectedThemeID == "everforest-dark")
        vm.filter = .all

        let extracted = try WallpaperPaletteExtractor.extract(
            fromImageURL: dropPNG,
            name: "Fjord",
            id: "custom-fjord",
            mode: .dark
        )
        vm.createDraft = CreateThemeDraft(
            sourceImageURL: dropPNG,
            name: "Fjord",
            mode: .dark,
            accentOverride: nil,
            extracted: extracted
        )

        let genBefore = vm.draftUpdateGeneration
        vm.updateDraftAsync(mode: .light)
        vm.updateDraftAsync(mode: .dark, accentOverride: .blue)
        #expect(vm.draftUpdateGeneration == genBefore + 2)
        #expect(vm.isUpdatingDraft == true)

        for _ in 0..<80 where vm.isUpdatingDraft {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(vm.isUpdatingDraft == false)
        #expect(vm.createDraft?.mode == .dark)
        #expect(vm.createDraft?.activeAccent == .blue)
        #expect(vm.createDraft?.extracted.entry.mode == .dark)
        #expect(vm.createDraft?.extracted.entry.accent == "blue")

        vm.updateDraftName("   ")
        vm.saveDraftAndApply()
        #expect(vm.draftErrorMessage != nil)
        #expect(vm.createDraft != nil)

        vm.updateDraftName("Fjord Night")
        #expect(vm.draftErrorMessage == nil)
        #expect(vm.previewCustomThemeID(for: "Fjord Night") == "custom-fjord-night")

        // Dismissing mid-save bumps saveGeneration so an in-flight save does not apply or select the dismissed draft
        let saveGenBefore = vm.saveGeneration
        vm.saveDraftAndApply()
        #expect(vm.saveGeneration == saveGenBefore + 1)
        #expect(vm.isSavingDraft == true)
        vm.dismissCreateDraft()
        #expect(vm.saveGeneration == saveGenBefore + 2)
        #expect(vm.createDraft == nil)
        #expect(vm.isSavingDraft == false)

        try await Task.sleep(for: .milliseconds(250))
        #expect(vm.createDraft == nil)
        #expect(vm.isApplying == false)
        #expect(vm.selectedThemeID == "everforest-dark")
    }

    @Test("HUDToastView expands height for multi-line messages within 480pt maxWidth")
    @MainActor
    func hudToastViewExpandsHeightForMultiLineMessage() {
        let toastVM = HUDToastViewModel()
        toastVM.message = "Saved."
        toastVM.tone = .success
        let hosting = NSHostingController(rootView: HUDToastView(model: toastVM))
        let shortSize = HUDToastPanel.measureToastSize(for: hosting)
        #expect(shortSize.width >= 280 && shortSize.width <= 480)
        #expect(shortSize.height >= 44)

        toastVM.message = "Configuration error: failed to write theme.json because permissions were denied while updating targets and syncing wallpapers across spaces."
        toastVM.tone = .error
        toastVM.actionTitle = "General"
        let multiSize = HUDToastPanel.measureToastSize(for: hosting)
        #expect(multiSize.width <= 480)
        #expect(multiSize.height > shortSize.height)
        #expect(multiSize.height >= 60)
    }
}
