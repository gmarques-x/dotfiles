import Foundation
import Testing
@testable import CoreConfig

@Test func shortcutRoundTripParsingAndDisplay() throws {
    let shortcut = try #require(KeyShortcut(string: "hyper+left"))
    #expect(shortcut.modifiers == .hyper)
    #expect(shortcut.keyCode == 123)
    #expect(shortcut.configString == "hyper+left")
    #expect(shortcut.displayString == "⌃⌥⇧⌘←")

    let cmdTab = try #require(KeyShortcut(string: "cmd+shift+tab"))
    #expect(cmdTab.modifiers == [.command, .shift])
    #expect(cmdTab.keyCode == 48)
}

@Test func configurationJSONRoundTrip() throws {
    let original = CoreConfiguration.default
    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(CoreConfiguration.self, from: data)
    #expect(decoded == original)
    #expect(decoded.version == 1)
    #expect(decoded.switcher.includeWindowlessApps == true)
    #expect(decoded.hyperkey.quickTapThresholdMs == 200)
}

@Test func corruptConfigFallsBackToDefaultsWithoutOverwritingFile() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let file = dir.appendingPathComponent("config.json")
    let broken = "{ not valid json"
    try broken.write(to: file, atomically: true, encoding: .utf8)

    let store = ConfigStore(fileURL: file)
    let loaded = store.load()
    #expect(loaded == CoreConfiguration.default)
    #expect(store.lastLoadError != nil)
    #expect(try String(contentsOf: file, encoding: .utf8) == broken)
}

@Test func conflictDetectionFindsDuplicateShortcuts() throws {
    var config = CoreConfiguration.default
    let dup = try #require(KeyShortcut(string: "hyper+left"))
    config.launcher.bindings = [
        LauncherBinding(shortcut: dup, bundleIdentifier: "com.mitchellh.ghostty", appPath: "/Applications/Ghostty.app", appName: "Ghostty", toggleHide: true)
    ]
    let conflicts = ConfigStore.detectConflicts(in: config)
    #expect(conflicts.count == 1)
    #expect(conflicts[0].shortcut == dup)
    #expect(conflicts[0].owners.count == 2)

    // Switcher Cmd+Tab collision is also flagged when Switcher is enabled
    let cmdTab = try #require(KeyShortcut(string: "cmd+tab"))
    config.windows.shortcuts[.center] = cmdTab
    let withSwitcher = ConfigStore.detectConflicts(in: config)
    #expect(withSwitcher.contains { $0.shortcut == cmdTab && $0.owners.contains("Window Switcher") })

    config.switcher.enabled = false
    let withoutSwitcher = ConfigStore.detectConflicts(in: config)
    #expect(!withoutSwitcher.contains { $0.shortcut == cmdTab })
}

@Test func defaultConfigURLRespectsXDGConfigHomeAndDefaultsKey() {
    let custom = ConfigStore.defaultConfigURL(environment: ["XDG_CONFIG_HOME": "/tmp/custom-xdg"])
    #expect(custom.path == "/tmp/custom-xdg/core/config.json")

    let fakeHome = URL(fileURLWithPath: "/tmp/fake-home", isDirectory: true)
    #expect(ConfigStore.defaultConfigURL(environment: [:], homeDirectory: fakeHome).path == "/tmp/fake-home/.config/core/config.json")

    #expect(CoreDefaultsKeys.disabledMacOSShortcutsKey == "com.dotfiles.core.disabledMacOSShortcuts")
}

@Test func configStoreWatcherReloadsAfterAtomicRename() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let file = dir.appendingPathComponent("config.json")
    let store = ConfigStore(fileURL: file)
    _ = store.load()

    let box = LockedBox<[CoreConfiguration]>([])
    store.startWatching { updated in
        box.withLock { $0.append(updated) }
    }
    try await Task.sleep(for: .milliseconds(100))

    // Simulate editor atomic save (temp file + replaceItemAt) twice in sequence
    for gap in [8, 16] {
        var next = CoreConfiguration.default
        next.windows.gapPx = gap
        let data = try JSONEncoder().encode(next)
        let tmp = dir.appendingPathComponent(".tmp.\(gap)")
        try data.write(to: tmp)
        _ = try FileManager.default.replaceItemAt(file, withItemAt: tmp)
        try await Task.sleep(for: .milliseconds(350))
    }

    store.stopWatching()
    let received = box.withLock { $0 }
    #expect(received.contains { $0.windows.gapPx == 16 })
}

@Test func unknownJSONKeysInConfigDecodeCleanlyWithoutError() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("CoreUnknownKeys-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let jsonWithUnknownKeys = """
    {
      "version": 1,
      "unknownTopLevelField": { "nested": true },
      "general": {
        "launchAtLogin": true,
        "autoDisableConflictingMacOSShortcuts": false,
        "themesShortcut": "hyper+t",
        "showMenuBarIcon": false,
        "futureToggle": true
      },
      "hyperkey": {
        "enabled": true,
        "quickTapAction": "escape",
        "quickTapThresholdMs": 180,
        "futureHyperField": 42
      },
      "windows": {
        "enabled": true,
        "gapPx": 8,
        "dragSnapEnabled": true,
        "futureWindowsFlag": "yes",
        "shortcuts": {
          "leftHalf": "hyper+left",
          "moveLeftSpace": "ctrl+left",
          "moveRightSpace": "ctrl+right",
          "desktop1": "hyper+1",
          "desktop9": "hyper+9",
          "unknownFutureAction": "hyper+z"
        }
      },
      "switcher": {
        "enabled": true,
        "futureSwitcherOption": [1, 2, 3]
      }
    }
    """

    let file = dir.appendingPathComponent("config.json")
    try Data(jsonWithUnknownKeys.utf8).write(to: file)

    let store = ConfigStore(fileURL: file)
    let loaded = store.load()
    #expect(store.lastLoadError == nil)
    #expect(loaded.general.launchAtLogin == true)
    #expect(loaded.general.autoDisableConflictingMacOSShortcuts == false)
    #expect(loaded.hyperkey.quickTapAction == .escape)
    #expect(loaded.hyperkey.quickTapThresholdMs == 180)
    #expect(loaded.windows.gapPx == 8)
    #expect(loaded.windows.shortcuts.count == 1)
    #expect(loaded.windows.shortcuts[.leftHalf] == KeyShortcut(string: "hyper+left"))
}

@Test func sectionKeyAliasParsesHyperSection() throws {
    let byName = try #require(KeyShortcut(string: "hyper+section"))
    let bySymbol = try #require(KeyShortcut(string: "hyper+§"))
    let expected = KeyShortcut(keyCode: 10, modifiers: .hyper)
    #expect(byName == expected)
    #expect(bySymbol == expected)
    #expect(bySymbol.configString == "hyper+section")
    #expect(byName.configString == "hyper+section")
}

@Test func optionalLauncherShortcutRoundTripAndConflictSkipping() throws {
    var config = CoreConfiguration.default
    let unboundA = LauncherBinding(
        shortcut: nil,
        bundleIdentifier: "com.apple.Safari",
        appPath: "/Applications/Safari.app",
        appName: "Safari"
    )
    let unboundB = LauncherBinding(
        shortcut: nil,
        bundleIdentifier: "com.apple.Notes",
        appPath: "/System/Applications/Notes.app",
        appName: "Notes"
    )
    let dup = try #require(KeyShortcut(string: "hyper+left"))
    let bound = LauncherBinding(
        shortcut: dup,
        bundleIdentifier: "com.mitchellh.ghostty",
        appPath: "/Applications/Ghostty.app",
        appName: "Ghostty"
    )
    config.launcher = LauncherConfig(enabled: true, bindings: [unboundA, unboundB, bound])

    let data = try JSONEncoder().encode(config)
    let decoded = try JSONDecoder().decode(CoreConfiguration.self, from: data)
    #expect(decoded == config)
    #expect(decoded.launcher.bindings.count == 4)
    #expect(decoded.launcher.bindings[0].isPersistent == true)
    #expect(decoded.launcher.bindings[0].shortcut == nil)
    #expect(decoded.launcher.bindings[1].shortcut == nil)
    #expect(decoded.launcher.bindings[2].shortcut == nil)
    #expect(decoded.launcher.bindings[3].shortcut == dup)

    let conflicts = ConfigStore.detectConflicts(in: decoded)
    #expect(conflicts.count == 1)
    #expect(conflicts[0].shortcut == dup)
}

@Test func backupCurrentFileCreatesAndReplacesBackup() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let file = dir.appendingPathComponent("config.json")
    let store = ConfigStore(fileURL: file)
    #expect(store.backupCurrentFile() == nil)

    var first = CoreConfiguration.default
    first.windows.gapPx = 6
    try store.save(first)

    let backupURL = try #require(store.backupCurrentFile())
    #expect(backupURL.lastPathComponent == "config.json.bak")
    #expect(backupURL.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL)
    let firstBackupData = try Data(contentsOf: backupURL)
    let decodedFirst = try JSONDecoder().decode(CoreConfiguration.self, from: firstBackupData)
    #expect(decodedFirst.windows.gapPx == 6)

    var second = CoreConfiguration.default
    second.windows.gapPx = 14
    try store.save(second)

    let replacedURL = try #require(store.backupCurrentFile())
    #expect(replacedURL == backupURL)
    let secondBackupData = try Data(contentsOf: replacedURL)
    let decodedSecond = try JSONDecoder().decode(CoreConfiguration.self, from: secondBackupData)
    #expect(decodedSecond.windows.gapPx == 14)
}

@Test func windowActionCategoriesCoverAllActions() {
    let allCategorized = WindowActionCategory.allCases.flatMap(\.actions)
    #expect(allCategorized.count == WindowAction.allCases.count)
    #expect(Set(allCategorized) == Set(WindowAction.allCases))

    for category in WindowActionCategory.allCases {
        #expect(!category.displayName.isEmpty)
        #expect(category.id == category.rawValue)
        for action in category.actions {
            #expect(action.category == category)
        }
    }

    #expect(WindowActionCategory.desktops.actions == [.previousDesktop, .nextDesktop])
    #expect(WindowAction.previousDesktop.isDesktopAction == true)
    #expect(WindowAction.nextDesktop.isDesktopAction == true)
    #expect(WindowAction.leftHalf.isDesktopAction == false)
}

@Test func keyShortcutKeycapDisplayHelpers() throws {
    let hyperLeft = try #require(KeyShortcut(string: "hyper+left"))
    #expect(hyperLeft.isHyper == true)
    #expect(hyperLeft.isExactHyper == true)
    #expect(hyperLeft.modifierTokens == ["HYPER"])
    #expect(hyperLeft.keyDisplaySymbol == "←")
    #expect(hyperLeft.displayString == "⌃⌥⇧⌘←")
    #expect(hyperLeft.configString == "hyper+left")

    let cmdShiftF12 = try #require(KeyShortcut(string: "cmd+shift+f12"))
    #expect(cmdShiftF12.isHyper == false)
    #expect(cmdShiftF12.isExactHyper == false)
    #expect(cmdShiftF12.modifierTokens == ["⇧", "⌘"])
    #expect(cmdShiftF12.keyDisplaySymbol == "F12")
    #expect(cmdShiftF12.displayString == "⇧⌘F12")

    let ctrlOptDelete = try #require(KeyShortcut(string: "ctrl+opt+delete"))
    #expect(ctrlOptDelete.modifierTokens == ["⌃", "⌥"])
    #expect(ctrlOptDelete.keyDisplaySymbol == "⌫")
}

@Test func generalConfigDecodesBackwardCompatiblyWithoutAutoDisableFlag() throws {
    let legacyJSON = #"{"launchAtLogin": true, "themesShortcut": "hyper+t", "showMenuBarIcon": false}"#
    let legacy = try JSONDecoder().decode(GeneralConfig.self, from: Data(legacyJSON.utf8))
    #expect(legacy.launchAtLogin == true)
    #expect(legacy.autoDisableConflictingMacOSShortcuts == true)

    let empty = try JSONDecoder().decode(GeneralConfig.self, from: Data("{}".utf8))
    #expect(empty.launchAtLogin == false)
    #expect(empty.autoDisableConflictingMacOSShortcuts == true)

    let explicitFalse = GeneralConfig(launchAtLogin: false, autoDisableConflictingMacOSShortcuts: false)
    let encoded = try JSONEncoder().encode(explicitFalse)
    let roundTripped = try JSONDecoder().decode(GeneralConfig.self, from: encoded)
    #expect(roundTripped == explicitFalse)
    #expect(roundTripped.autoDisableConflictingMacOSShortcuts == false)
}

@Test func persistentFinderBindingNormalizationAndJSONDecode() throws {
    // Default init always includes persistent Finder at index 0
    let defaultLauncher = LauncherConfig()
    #expect(defaultLauncher.bindings.count == 1)
    #expect(defaultLauncher.bindings[0].bundleIdentifier == LauncherBinding.finderBundleIdentifier)
    #expect(defaultLauncher.bindings[0].appPath == LauncherBinding.finderAppPath)
    #expect(defaultLauncher.bindings[0].appName == "Finder")
    #expect(defaultLauncher.bindings[0].shortcut == nil)
    #expect(defaultLauncher.bindings[0].toggleHide == true)
    #expect(defaultLauncher.bindings[0].isPersistent == true)
    #expect(CoreConfiguration() == CoreConfiguration.default)

    // Decoding JSON with empty bindings inserts Finder at index 0
    let emptyBindingsJSON = #"{"enabled": true, "bindings": []}"#
    let decodedEmpty = try JSONDecoder().decode(LauncherConfig.self, from: Data(emptyBindingsJSON.utf8))
    #expect(decodedEmpty.bindings.count == 1)
    #expect(decodedEmpty.bindings[0].isPersistent == true)

    // Preserves user-assigned Finder id, shortcut, and toggleHide, and deduplicates extra Finder entries
    let customFinderID = UUID()
    let finderShortcut = try #require(KeyShortcut(string: "hyper+f"))
    let customFinder = LauncherBinding(
        id: customFinderID,
        shortcut: finderShortcut,
        bundleIdentifier: LauncherBinding.finderBundleIdentifier,
        appPath: LauncherBinding.finderAppPath,
        appName: "Finder",
        toggleHide: false
    )
    let duplicateShortcut = try #require(KeyShortcut(string: "hyper+1"))
    let duplicateFinder = LauncherBinding(
        shortcut: duplicateShortcut,
        bundleIdentifier: LauncherBinding.finderBundleIdentifier,
        appPath: LauncherBinding.finderAppPath,
        appName: "Finder",
        toggleHide: true
    )
    let safari = LauncherBinding(
        shortcut: nil,
        bundleIdentifier: "com.apple.Safari",
        appPath: "/Applications/Safari.app",
        appName: "Safari"
    )
    #expect(safari.isPersistent == false)

    let normalized = LauncherConfig.normalizedBindings([safari, customFinder, duplicateFinder])
    #expect(normalized.count == 2)
    #expect(normalized[0].bundleIdentifier == "com.apple.Safari")
    #expect(normalized[1].id == customFinderID)
    #expect(normalized[1].shortcut == finderShortcut)
    #expect(normalized[1].toggleHide == false)

    let encoded = try JSONEncoder().encode(LauncherConfig(enabled: true, bindings: [safari, customFinder, duplicateFinder]))
    let decoded = try JSONDecoder().decode(LauncherConfig.self, from: encoded)
    #expect(decoded.bindings.count == 2)
    #expect(decoded.bindings.filter(\.isPersistent).count == 1)
    #expect(decoded.bindings[1].id == customFinderID)
    #expect(decoded.bindings[1].shortcut == finderShortcut)
    #expect(decoded.bindings[1].toggleHide == false)
}

@Test func keyboardLayoutSnapshotMappingForPortugueseISOAndAZERTY() throws {
    let ptISO = KeyboardLayoutSnapshot(
        inputSourceID: "com.apple.keylayout.Portuguese",
        localizedName: "Portuguese",
        symbolsByKeyCode: [
            33: "+",
            30: "´",
            41: "Ç",
            10: "<"
        ],
        revision: 1
    )

    let leftBracket = try #require(KeyShortcut(string: "hyper+["))
    #expect(leftBracket.configString == "hyper+[")
    #expect(leftBracket.keyDisplaySymbol(using: ptISO) == "+")
    #expect(leftBracket.displayString(using: ptISO) == "⌃⌥⇧⌘+")

    let rightBracket = try #require(KeyShortcut(string: "hyper+]"))
    #expect(rightBracket.keyDisplaySymbol(using: ptISO) == "´")

    let semicolon = try #require(KeyShortcut(string: "hyper+;"))
    #expect(semicolon.keyDisplaySymbol(using: ptISO) == "Ç")

    let section = try #require(KeyShortcut(string: "hyper+section"))
    #expect(section.keyCode == 10)
    #expect(section.configString == "hyper+section")
    #expect(section.keyDisplaySymbol(using: ptISO) == "<")

    let azerty = KeyboardLayoutSnapshot(
        inputSourceID: "com.apple.keylayout.French",
        localizedName: "French",
        symbolsByKeyCode: [
            0: "Q",
            12: "A",
            6: "W",
            13: "Z"
        ],
        revision: 2
    )

    let cmdA = try #require(KeyShortcut(string: "cmd+a"))
    #expect(cmdA.configString == "cmd+a")
    #expect(cmdA.keyDisplaySymbol(using: azerty) == "Q")
    #expect(cmdA.displayString(using: azerty) == "⌘Q")
    #expect(KeyShortcut.displaySymbol(forKeyCode: 12, layout: azerty) == "A")
    #expect(KeyShortcut.displaySymbol(forKeyCode: 6, layout: azerty) == "W")
    #expect(KeyShortcut.displaySymbol(forKeyCode: 13, layout: azerty) == "Z")
}

@Test func isoAndKeypadKeyCodeRoundTripAndSpecialKeyPrecedence() throws {
    let isoAlias = try #require(KeyShortcut(string: "hyper+iso_section"))
    #expect(isoAlias.keyCode == 10)
    #expect(isoAlias.configString == "hyper+section")
    #expect(isoAlias.keyDisplaySymbol(using: .fallback) == "§")

    let keypadEnter = try #require(KeyShortcut(string: "cmd+keypadenter"))
    #expect(keypadEnter.keyCode == 76)
    #expect(keypadEnter.configString == "cmd+keypadenter")
    #expect(keypadEnter.keyDisplaySymbol(using: .fallback) == "⌤")

    // Special keys must never be overridden by layout snapshot entries
    let hostileSnapshot = KeyboardLayoutSnapshot(
        inputSourceID: "test.hostile",
        localizedName: "Hostile",
        symbolsByKeyCode: [
            36: "X",
            123: "Y",
            111: "Z",
            76: "W"
        ],
        revision: 99
    )
    #expect(KeyShortcut.displaySymbol(forKeyCode: 36, layout: hostileSnapshot) == "↩")
    #expect(KeyShortcut.displaySymbol(forKeyCode: 123, layout: hostileSnapshot) == "←")
    #expect(KeyShortcut.displaySymbol(forKeyCode: 111, layout: hostileSnapshot) == "F12")
    #expect(KeyShortcut.displaySymbol(forKeyCode: 76, layout: hostileSnapshot) == "⌤")

    let resolver = KeyboardLayoutResolver()
    #expect(resolver.displaySymbol(forKeyCode: 36, snapshot: hostileSnapshot) == "↩")
    #expect(resolver.displaySymbol(forKeyCode: 123, snapshot: hostileSnapshot) == "←")
}

@Test @MainActor func liveKeyboardLayoutResolverRefreshSmokeTest() {
    let snapshot = KeyboardLayoutResolver.shared.refreshOnMainThread()
    #expect(!snapshot.localizedName.isEmpty)
    #expect(!snapshot.inputSourceID.isEmpty)
    #expect(!snapshot.symbolsByKeyCode.isEmpty)
    #expect(snapshot.revision >= 1)
    #expect(KeyboardLayoutResolver.shared.currentLayoutName == snapshot.localizedName)
    #expect(KeyboardLayoutResolver.shared.currentRevision == snapshot.revision)
    #expect(KeyboardLayoutResolver.shared.displaySymbol(forKeyCode: 36) == "↩")
    #expect(KeyboardLayoutResolver.shared.displaySymbol(forKeyCode: 123) == "←")
}

@Test func makeSmallerAndMakeLargerActionsAndDefaults() throws {
    #expect(WindowAction.makeSmaller.displayName == "Make Smaller")
    #expect(WindowAction.makeLarger.displayName == "Make Larger")
    #expect(WindowAction.makeSmaller.category == .sizing)
    #expect(WindowAction.makeLarger.category == .sizing)
    #expect(WindowActionCategory.sizing.actions.contains(.makeSmaller))
    #expect(WindowActionCategory.sizing.actions.contains(.makeLarger))
    #expect(WindowAction.makeSmaller.isDesktopAction == false)
    #expect(WindowAction.makeLarger.isDesktopAction == false)

    let smaller = try #require(WindowsConfig.defaultShortcuts[.makeSmaller])
    let larger = try #require(WindowsConfig.defaultShortcuts[.makeLarger])
    #expect(smaller == KeyShortcut(string: "hyper+-"))
    #expect(smaller.keyCode == 27)
    #expect(smaller.modifiers == .hyper)
    #expect(larger == KeyShortcut(string: "hyper+="))
    #expect(larger.keyCode == 24)
    #expect(larger.modifiers == .hyper)

    let ptLayout = KeyboardLayoutSnapshot(
        inputSourceID: "com.apple.keylayout.Portuguese",
        localizedName: "Portuguese",
        symbolsByKeyCode: [27: "'", 24: "+"],
        revision: 1
    )
    #expect(smaller.keyDisplaySymbol(using: ptLayout) == "'")
    #expect(larger.keyDisplaySymbol(using: ptLayout) == "+")

    // Default configuration must remain 100% conflict-free
    #expect(ConfigStore.detectConflicts(in: CoreConfiguration.default).isEmpty)
}

@Test func tolerantConfigDecodingHandlesMissingSectionsUnknownEnumAndClampsOutOfRangeValues() throws {
    // Empty root object decodes to defaults
    let emptyDecoded = try JSONDecoder().decode(CoreConfiguration.self, from: Data("{}".utf8))
    #expect(emptyDecoded == CoreConfiguration.default)

    // Partial sections, unknown quickTapAction enum, and below-range numeric values
    let lowJSON = """
    {
      "version": 0,
      "hyperkey": {
        "quickTapAction": "unknownFutureAction",
        "quickTapThresholdMs": -10
      },
      "windows": {
        "gapPx": -8
      },
      "switcher": {
        "thumbnailWidth": 12,
        "maxColumns": 0
      }
    }
    """
    let low = try JSONDecoder().decode(CoreConfiguration.self, from: Data(lowJSON.utf8))
    #expect(low.version == 1)
    #expect(low.hyperkey.enabled == true)
    #expect(low.hyperkey.quickTapAction == .none)
    #expect(low.hyperkey.quickTapThresholdMs == HyperkeyConfig.quickTapThresholdMsRange.lowerBound)
    #expect(low.windows.enabled == true)
    #expect(low.windows.gapPx == WindowsConfig.gapPxRange.lowerBound)
    #expect(low.switcher.enabled == true)
    #expect(low.switcher.includeOtherDesktops == true)
    #expect(low.switcher.thumbnailWidth == SwitcherConfig.thumbnailWidthRange.lowerBound)
    #expect(low.switcher.maxColumns == SwitcherConfig.maxColumnsRange.lowerBound)

    // Above-range numeric values clamp to upper bounds
    let highJSON = """
    {
      "hyperkey": {
        "enabled": false,
        "quickTapAction": "escape",
        "quickTapThresholdMs": 99999
      },
      "windows": {
        "gapPx": 500
      },
      "switcher": {
        "thumbnailWidth": 4000,
        "maxColumns": 99
      }
    }
    """
    let high = try JSONDecoder().decode(CoreConfiguration.self, from: Data(highJSON.utf8))
    #expect(high.hyperkey.enabled == false)
    #expect(high.hyperkey.quickTapAction == .escape)
    #expect(high.hyperkey.quickTapThresholdMs == HyperkeyConfig.quickTapThresholdMsRange.upperBound)
    #expect(high.windows.gapPx == WindowsConfig.gapPxRange.upperBound)
    #expect(high.switcher.thumbnailWidth == SwitcherConfig.thumbnailWidthRange.upperBound)
    #expect(high.switcher.maxColumns == SwitcherConfig.maxColumnsRange.upperBound)

    // Direct initializers enforce the same bounds
    #expect(HyperkeyConfig(quickTapThresholdMs: -5).quickTapThresholdMs == HyperkeyConfig.quickTapThresholdMsRange.lowerBound)
    #expect(WindowsConfig(gapPx: 999).gapPx == WindowsConfig.gapPxRange.upperBound)
    #expect(SwitcherConfig(thumbnailWidth: 1, maxColumns: 0).thumbnailWidth == SwitcherConfig.thumbnailWidthRange.lowerBound)
    #expect(SwitcherConfig(thumbnailWidth: 1, maxColumns: 0).maxColumns == SwitcherConfig.maxColumnsRange.lowerBound)
}

@Test func hotReloadInvalidJSONKeepsLastGoodConfigAndSurfacesError() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("CoreBadReload-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let file = dir.appendingPathComponent("config.json")
    let store = ConfigStore(fileURL: file)

    var custom = CoreConfiguration.default
    custom.hyperkey.enabled = false
    custom.windows.gapPx = 12
    custom.switcher.maxColumns = 7
    try store.save(custom)
    #expect(store.load() == custom)
    #expect(store.lastLoadError == nil)

    // Direct load() with invalid JSON keeps last good config
    let broken = "{ not valid json"
    try broken.write(to: file, atomically: true, encoding: .utf8)
    let afterBadLoad = store.load()
    #expect(afterBadLoad == custom)
    #expect(store.configuration == custom)
    #expect(store.lastLoadError != nil)

    // Restore valid file before testing live hot-reload watcher
    try store.save(custom)
    #expect(store.lastLoadError == nil)

    let received = LockedBox<[(CoreConfiguration, String?)]>([])
    store.startWatching { [store] cfg in
        let err = store.lastLoadError
        received.withLock { $0.append((cfg, err)) }
    }
    try await Task.sleep(for: .milliseconds(450))

    // External invalid JSON atomic write
    let badTmp = dir.appendingPathComponent(".tmp.bad")
    try broken.write(to: badTmp, atomically: true, encoding: .utf8)
    _ = try FileManager.default.replaceItemAt(file, withItemAt: badTmp)
    try await Task.sleep(for: .milliseconds(400))

    #expect(store.lastLoadError != nil)
    #expect(store.configuration == custom)
    let afterBadEvents = received.withLock { $0 }
    #expect(afterBadEvents.contains { $0.0 == custom && $0.1 != nil })

    // External valid JSON recovery clears error and applies new config
    var recovered = custom
    recovered.windows.gapPx = 18
    let goodData = try JSONEncoder().encode(recovered)
    let goodTmp = dir.appendingPathComponent(".tmp.good")
    try goodData.write(to: goodTmp)
    _ = try FileManager.default.replaceItemAt(file, withItemAt: goodTmp)
    try await Task.sleep(for: .milliseconds(400))

    store.stopWatching()
    #expect(store.lastLoadError == nil)
    #expect(store.configuration == recovered)
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}
