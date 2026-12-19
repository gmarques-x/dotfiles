import AppKit
import CoreConfig
import CoreEventEngine
import CoreHyperkey
import CoreLauncher
import CoreSwitcher
import CoreThemes
import CoreWindows
import DotfilesUI
import Foundation
import os
import ServiceManagement
import SwiftUI

private let appLogger = Logger(subsystem: "com.dotfiles.core", category: "CoreUI")

public final class ThemesShortcutHandler: HotkeyHandler, @unchecked Sendable {
    private let shortcut: KeyShortcut
    private let onTrigger: @Sendable () -> Void

    public init(
        shortcut: KeyShortcut = KeyShortcut(string: "hyper+t")!,
        onTrigger: @escaping @Sendable () -> Void
    ) {
        self.shortcut = shortcut
        self.onTrigger = onTrigger
    }

    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        guard !event.isAutoRepeat else { return false }
        guard event.keyCode == shortcut.keyCode, event.modifiers == shortcut.modifiers else {
            return false
        }
        onTrigger()
        return true
    }
}

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let configStore = ConfigStore()
    private let permissions = PermissionsMonitor()
    private let pipeline = EventPipeline()
    private let toastPanel = HUDToastPanel()
    private let shortcutReconciler = MacOSShortcutReconciliationService()
    private let themeMonitor = DotfilesThemeMonitor()

    private var eventTap: EventTapController!
    private var hyperkey: HyperkeyController!
    private var windowManager: WindowManager!
    private var launcher: AppLauncherController!
    private var switcher: SwitcherController!

    private var statusItem: NSStatusItem?
    private var statusMenuController: CoreStatusMenuController?

    private var settingsWindow: NSWindow?
    private var settingsModel: SettingsViewModel?

    private var themesWindow: NSWindow?
    private var themesModel: ThemesViewModel?

    private var appActiveObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    private var signalSources: [DispatchSourceSignal] = []

    public func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        DotfilesMainMenu.install(appName: "Core")
        var config = configStore.load()

        let actualLaunchAtLogin = (SMAppService.mainApp.status == .enabled)
        if config.general.launchAtLogin != actualLaunchAtLogin {
            config.general.launchAtLogin = actualLaunchAtLogin
            if configStore.lastLoadError == nil {
                try? configStore.save(config)
            }
        }

        let guardURL = Bundle.main.bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Helpers", isDirectory: true)
            .appendingPathComponent("CoreHIDGuard", isDirectory: false)

        hyperkey = HyperkeyController(config: config.hyperkey, guardExecutableURL: guardURL)
        windowManager = WindowManager(config: config.windows)
        launcher = AppLauncherController(config: config.launcher)
        switcher = SwitcherController(config: config.switcher)

        windowManager.onStatusMessage = { [weak self] msg in
            Task { @MainActor [weak self] in
                self?.handleWindowStatusMessage(msg)
            }
        }
        launcher.onStatusMessage = { [weak self] msg in
            Task { @MainActor [weak self] in
                self?.handleLauncherStatusMessage(msg)
            }
        }
        hyperkey.onStatusMessage = { [weak self] msg in
            Task { @MainActor [weak self] in
                self?.handleHyperkeyStatusMessage(msg)
            }
        }

        pipeline.hyperkeyFilter = hyperkey
        pipeline.switcherInterceptor = switcher
        pipeline.globalShortcutHandler = ThemesShortcutHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.openThemesWindow()
            }
        }
        pipeline.launcherHandler = launcher
        pipeline.windowHandler = windowManager
        pipeline.dragObserver = windowManager

        eventTap = EventTapController(pipeline: pipeline)

        let vm = SettingsViewModel(
            config: config,
            configPath: configStore.fileURL.path,
            permissions: permissions
        )
        vm.lastLoadError = configStore.lastLoadError
        vm.disabledMacOSShortcuts = shortcutReconciler.loadDisabledShortcuts()
        vm.onConfigChanged = { [weak self] updated in
            self?.applyAndSave(config: updated)
        }
        vm.onReloadConfig = { [weak self] in
            self?.reloadConfigFromDisk()
        }
        vm.onResetDefaults = { [weak self] in
            self?.resetDefaultsWithBackup()
        }
        vm.onToggleLaunchAtLogin = { [weak self] enabled in
            self?.setLaunchAtLogin(enabled)
        }
        vm.onDisableMacOSShortcuts = { [weak self] ids in
            self?.disableMacOSShortcuts(ids: ids)
        }
        vm.onReenableMacOSShortcut = { [weak self] record in
            self?.reenableMacOSShortcuts([record])
        }
        vm.onReenableAllMacOSShortcuts = { [weak self] in
            guard let self else { return }
            let records = self.settingsModel?.disabledMacOSShortcuts ?? self.shortcutReconciler.loadDisabledShortcuts()
            self.reenableMacOSShortcuts(records)
        }
        vm.onEnableMissionControlSpaceShortcuts = { [weak self] in
            self?.enableMissionControlSpaceShortcuts()
        }
        vm.onShowNotice = { [weak self] message in
            self?.settingsModel?.lastStatusMessage = message
            self?.toastPanel.show(message: message, tone: .info, duration: 3.0)
        }
        vm.onOpenThemes = { [weak self] in
            self?.openThemesWindow()
        }
        settingsModel = vm
        applyThemeToApplication(themeMonitor.palette)
        themeMonitor.onPaletteChanged = { [weak self] palette in
            self?.applyThemeToApplication(palette)
        }
        themeMonitor.startWatching()

        let initialLayout = KeyboardLayoutResolver.shared.refreshOnMainThread()
        vm.applyKeyboardLayout(initialLayout)
        KeyboardLayoutResolver.shared.startObserving { [weak self] snapshot in
            Task { @MainActor [weak self] in
                self?.settingsModel?.applyKeyboardLayout(snapshot)
            }
        }

        if configStore.lastLoadError == nil {
            resolveMacOSShortcutConflicts(for: config, showToast: true)
        } else {
            appLogger.error("Startup config load failed; skipping macOS shortcut conflict resolution")
            refreshSystemHotkeysState()
        }

        ShortcutRecordingCoordinator.shared.isEventTapActive = { [weak self] in
            self?.eventTap.isRunning == true
        }
        ShortcutRecordingCoordinator.shared.onRecordingChanged = { [weak self] isRecording in
            self?.pipeline.isRecordingShortcut = isRecording
        }
        pipeline.recordingKeyDownHandler = { event in
            DispatchQueue.main.async {
                _ = ShortcutRecordingCoordinator.shared.handleRecordedKey(
                    keyCode: event.keyCode,
                    modifiers: event.modifiers
                )
            }
            return true
        }

        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.themeMonitor.reloadNow()
                if self.themesWindow?.isVisible == true {
                    self.themesModel?.reloadCatalog()
                }
                guard self.settingsWindow?.isVisible == true else { return }
                self.refreshSystemHotkeysState()
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                appLogger.info("System woke from sleep; reconciling Hyperkey HID remap")
                self.hyperkey.reconcileRemapAfterWake()
            }
        }

        setupStatusBar()
        installSignalHandlers()

        permissions.onPermissionsChanged = { [weak self] monitor in
            self?.handlePermissionsChanged(monitor)
        }
        permissions.startMonitoring()

        startSubsystems()

        configStore.startWatching { [weak self] reloaded in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let loadError = self.configStore.lastLoadError
                self.settingsModel?.lastLoadError = loadError
                if let loadError {
                    appLogger.error("Hot-reload config error; keeping last good config: \(loadError, privacy: .public)")
                    self.settingsModel?.lastStatusMessage = loadError
                    self.toastPanel.show(
                        message: loadError,
                        tone: .error,
                        actionTitle: "General",
                        onAction: { [weak self] in
                            self?.openSettingsWindow(tab: .general)
                        }
                    )
                    return
                }
                self.applyConfigToSubsystems(reloaded)
                self.syncLaunchAtLoginFromSystem()
                self.resolveMacOSShortcutConflicts(for: reloaded, showToast: true)
            }
        }

        if !permissions.allGranted {
            openSettingsWindow(tab: .permissions)
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        ShortcutRecordingCoordinator.shared.cancelActiveRecording()
        if let appActiveObserver {
            NotificationCenter.default.removeObserver(appActiveObserver)
            self.appActiveObserver = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        toastPanel.dismiss(animated: false)
        shutdownSubsystems()
    }

    // MARK: - Subsystems

    private func startSubsystems() {
        hyperkey.start()
        switcher.start()
        switcher.setScreenRecordingGranted(permissions.screenRecordingGranted)
        syncEventTapAndHyperkey()
    }

    private func syncEventTapAndHyperkey() {
        if permissions.canRunEventTap {
            let started = eventTap.isRunning || eventTap.start()
            if !started {
                appLogger.error("Failed to start CGEventTap despite permissions")
            }
            hyperkey.setEventTapActive(started)
        } else {
            if eventTap.isRunning {
                appLogger.info("Stopping CGEventTap because permissions are missing")
                eventTap.stop()
            }
            hyperkey.setEventTapActive(false)
        }
    }

    private func shutdownSubsystems() {
        themeMonitor.stopWatching()
        KeyboardLayoutResolver.shared.stopObserving()
        configStore.stopWatching()
        permissions.stopMonitoring()
        eventTap?.stop()
        switcher?.stop()
        hyperkey?.stop()
        restoreDisabledMacOSShortcutsOnQuit()
    }

    private func restoreDisabledMacOSShortcutsOnQuit() {
        let outcome = shortcutReconciler.restoreAllOnQuit(waitForActivation: true)
        if !outcome.restoredRecords.isEmpty || outcome.prunedStaleCount > 0 {
            appLogger.info("Clean quit restored \(outcome.restoredRecords.count, privacy: .public) macOS shortcuts (pruned=\(outcome.prunedStaleCount, privacy: .public))")
            settingsModel?.disabledMacOSShortcuts = []
        }
    }

    private func handlePermissionsChanged(_ monitor: PermissionsMonitor) {
        switcher.setScreenRecordingGranted(monitor.screenRecordingGranted)
        if monitor.accessibilityGranted {
            switcher.refreshAccessibilityObserver()
        }
        syncEventTapAndHyperkey()
        syncStatusMenu()
    }

    private func handleWindowStatusMessage(_ msg: String) {
        settingsModel?.lastStatusMessage = msg
        let lower = msg.lowercased()
        if lower.contains("accessibility") || lower.contains("permission") {
            toastPanel.show(
                message: msg,
                tone: .warning,
                actionTitle: "Permissions",
                onAction: { [weak self] in
                    self?.openSettingsWindow(tab: .permissions)
                }
            )
        } else if lower.contains("desktop") || lower.contains("mission control") || lower.contains("keyboard") {
            toastPanel.show(
                message: msg,
                tone: .warning,
                actionTitle: "Windows",
                onAction: { [weak self] in
                    self?.openSettingsWindow(tab: .windows)
                }
            )
        } else {
            toastPanel.show(message: msg, tone: .warning)
        }
    }

    private func handleLauncherStatusMessage(_ msg: String) {
        settingsModel?.lastStatusMessage = msg
        toastPanel.show(
            message: msg,
            tone: .error,
            actionTitle: "Launcher",
            onAction: { [weak self] in
                self?.openSettingsWindow(tab: .launcher)
            }
        )
    }

    private func handleHyperkeyStatusMessage(_ msg: String) {
        appLogger.warning("Hyperkey status: \(msg, privacy: .public)")
        settingsModel?.lastStatusMessage = msg
        toastPanel.show(
            message: msg,
            tone: .warning,
            actionTitle: "Hyperkey",
            onAction: { [weak self] in
                self?.openSettingsWindow(tab: .hyperkey)
            }
        )
    }

    private func resetDefaultsWithBackup() {
        let backupURL = configStore.backupCurrentFile()
        var defaults = CoreConfiguration.default
        defaults.general.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        applyAndSave(config: defaults, allowOverwriteBrokenFile: true)

        let msg: String
        if let backupURL {
            msg = "Defaults restored. Previous config backed up to \(backupURL.lastPathComponent)."
        } else {
            msg = "Defaults restored."
        }
        settingsModel?.lastStatusMessage = msg
        toastPanel.show(message: msg, tone: .success)
    }

    private func applyAndSave(config: CoreConfiguration, allowOverwriteBrokenFile: Bool = false) {
        if !allowOverwriteBrokenFile, let loadError = configStore.lastLoadError {
            settingsModel?.lastLoadError = loadError
            let msg = "Config file has syntax errors; fix or click Reset Defaults before saving."
            settingsModel?.lastStatusMessage = msg
            toastPanel.show(
                message: msg,
                tone: .error,
                actionTitle: "General",
                onAction: { [weak self] in
                    self?.openSettingsWindow(tab: .general)
                }
            )
            applyConfigToSubsystems(config)
            refreshSystemHotkeysState()
            return
        }
        do {
            try configStore.save(config)
            settingsModel?.lastLoadError = nil
        } catch {
            let errMsg = "Failed to save config: \(error.localizedDescription)"
            settingsModel?.lastLoadError = errMsg
            settingsModel?.lastStatusMessage = errMsg
            toastPanel.show(
                message: errMsg,
                tone: .error,
                actionTitle: "General",
                onAction: { [weak self] in
                    self?.openSettingsWindow(tab: .general)
                }
            )
        }
        applyConfigToSubsystems(config)
        if configStore.lastLoadError == nil {
            resolveMacOSShortcutConflicts(for: config, showToast: true)
        } else {
            appLogger.error("Config has load error; skipping macOS shortcut conflict resolution after save")
            refreshSystemHotkeysState()
        }
        syncStatusMenu()
    }

    private func reloadConfigFromDisk() {
        let reloaded = configStore.load()
        let loadErr = configStore.lastLoadError
        settingsModel?.lastLoadError = loadErr
        if let loadErr {
            settingsModel?.lastStatusMessage = loadErr
            toastPanel.show(
                message: loadErr,
                tone: .error,
                actionTitle: "General",
                onAction: { [weak self] in
                    self?.openSettingsWindow(tab: .general)
                }
            )
            syncStatusMenu()
            return
        }
        applyConfigToSubsystems(reloaded)
        syncLaunchAtLoginFromSystem()
        let disabledCount = resolveMacOSShortcutConflicts(for: reloaded, showToast: true)
        if disabledCount == 0 {
            let msg = "Configuration reloaded from disk."
            settingsModel?.lastStatusMessage = msg
            toastPanel.show(message: msg, tone: .success, duration: 2.5)
        }
        syncStatusMenu()
    }

    // MARK: - macOS System Shortcut Conflict Resolution

    private func applyShortcutState(_ state: MacOSShortcutStateSnapshot) {
        settingsModel?.missionControlHotkeys = state.systemHotkeys
        settingsModel?.macOSConflicts = state.conflicts
        settingsModel?.disabledMacOSShortcuts = state.disabledShortcuts
    }

    private func presentShortcutNotice(_ notice: MacOSShortcutNotice, showToast: Bool) {
        settingsModel?.lastStatusMessage = notice.message
        guard showToast else { return }
        let tone: HUDToastTone = (notice.tone == .success) ? .success : .info
        if let duration = notice.duration {
            toastPanel.show(message: notice.message, tone: tone, duration: duration)
        } else {
            toastPanel.show(
                message: notice.message,
                tone: tone,
                actionTitle: "General",
                onAction: { [weak self] in
                    self?.openSettingsWindow(tab: .general)
                }
            )
        }
    }

    @discardableResult
    private func resolveMacOSShortcutConflicts(for config: CoreConfiguration, showToast: Bool) -> Int {
        let result = shortcutReconciler.resolveConflicts(
            for: config,
            existingDisabled: settingsModel?.disabledMacOSShortcuts,
            showNotice: showToast
        )
        applyShortcutState(result.state)
        if let notice = result.notice {
            presentShortcutNotice(notice, showToast: showToast && config.general.autoDisableConflictingMacOSShortcuts)
        }
        return result.changedCount
    }

    private func disableMacOSShortcuts(ids: Set<Int>) {
        let cfg = settingsModel?.config ?? configStore.configuration
        guard let result = shortcutReconciler.disableShortcuts(
            ids: ids,
            config: cfg,
            existingDisabled: settingsModel?.disabledMacOSShortcuts
        ) else {
            return
        }
        applyShortcutState(result.state)
        if let notice = result.notice {
            presentShortcutNotice(notice, showToast: true)
        }
    }

    private func refreshSystemHotkeysState() {
        let cfg = settingsModel?.config ?? configStore.configuration
        let state = shortcutReconciler.refreshState(
            for: cfg,
            existingDisabled: settingsModel?.disabledMacOSShortcuts
        )
        applyShortcutState(state)
    }

    private func enableMissionControlSpaceShortcuts() {
        let cfg = settingsModel?.config ?? configStore.configuration
        guard let result = shortcutReconciler.enableMissionControlSpaceShortcuts(
            for: cfg,
            existingDisabled: settingsModel?.disabledMacOSShortcuts
        ) else {
            return
        }
        applyShortcutState(result.state)
        if let notice = result.notice {
            presentShortcutNotice(notice, showToast: true)
        }
    }

    private func reenableMacOSShortcuts(_ records: [DisabledMacOSShortcutRecord]) {
        let cfg = settingsModel?.config ?? configStore.configuration
        guard let result = shortcutReconciler.reenableShortcuts(
            records,
            config: cfg,
            existingDisabled: settingsModel?.disabledMacOSShortcuts
        ) else {
            return
        }
        applyShortcutState(result.state)
        if let notice = result.notice {
            presentShortcutNotice(notice, showToast: true)
        }
    }

    private func applyConfigToSubsystems(_ config: CoreConfiguration) {
        settingsModel?.config = config
        hyperkey.updateConfig(config.hyperkey)
        windowManager.updateConfig(config.windows)
        launcher.updateConfig(config.launcher)
        switcher.updateConfig(config.switcher)
        syncStatusMenu()
    }

    private func syncLaunchAtLoginFromSystem() {
        let actual = (SMAppService.mainApp.status == .enabled)
        if let vm = settingsModel, vm.config.general.launchAtLogin != actual {
            vm.config.general.launchAtLogin = actual
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            var cfg = settingsModel?.config ?? configStore.configuration
            cfg.general.launchAtLogin = (SMAppService.mainApp.status == .enabled)
            applyAndSave(config: cfg)
        } catch {
            appLogger.error("Launch at Login update failed: \(error.localizedDescription, privacy: .public)")
            let actual = (SMAppService.mainApp.status == .enabled)
            var cfg = settingsModel?.config ?? configStore.configuration
            cfg.general.launchAtLogin = actual
            settingsModel?.config = cfg
            if configStore.lastLoadError == nil {
                try? configStore.save(cfg)
            }

            let msg = "Launch at Login update failed: \(error.localizedDescription)"
            settingsModel?.lastStatusMessage = msg
            toastPanel.show(
                message: msg,
                tone: .error,
                actionTitle: "General",
                onAction: { [weak self] in
                    self?.openSettingsWindow(tab: .general)
                }
            )
        }
    }

    // MARK: - Menu Bar

    private var currentEngineStatus: CoreEngineStatus {
        if let vm = settingsModel {
            return vm.engineStatus
        }
        if configStore.lastLoadError != nil {
            return .configError
        }
        return permissions.canRunEventTap ? .active : .paused
    }

    private func syncStatusMenu() {
        statusMenuController?.update(
            status: currentEngineStatus,
            themeName: themeMonitor.palette.name
        )
    }

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = MenuBarIconRenderer.makeStatusBarImage()
            button.toolTip = "Core"
            button.setAccessibilityLabel("Core")
        }

        let menuController = CoreStatusMenuController(
            onOpenThemes: { [weak self] in
                self?.openThemesWindow()
            },
            onOpenSettings: { [weak self] in
                self?.openSettingsWindow()
            },
            onReloadConfig: { [weak self] in
                self?.reloadConfigFromDisk()
            },
            onQuit: {
                NSApp.terminate(nil)
            },
            status: currentEngineStatus,
            themeName: themeMonitor.palette.name
        )
        menuController.onMenuWillOpen = { [weak self] in
            self?.syncStatusMenu()
        }
        item.menu = menuController.menu
        statusMenuController = menuController
        statusItem = item
    }

    // MARK: - Settings & Themes Windows

    private func applyThemeToApplication(_ palette: DotfilesThemePalette) {
        NSApp.appearance = palette.nsAppearance
        settingsModel?.theme = palette
        themesModel?.theme = palette
        toastPanel.updateTheme(palette)
        switcher?.updateTheme(palette)
        windowManager?.updateTheme(palette)
        syncStatusMenu()
        if let win = settingsWindow {
            win.appearance = palette.nsAppearance
            win.backgroundColor = palette.nsBgDimColor
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
        }
        if let win = themesWindow {
            win.appearance = palette.nsAppearance
            win.backgroundColor = palette.nsBgDimColor
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
        }
    }

    public func openThemesWindow() {
        themeMonitor.reloadNow()
        let vm: ThemesViewModel
        if let existing = themesModel {
            existing.theme = themeMonitor.palette
            existing.reloadCatalog()
            vm = existing
        } else {
            let created = ThemesViewModel(initialPalette: themeMonitor.palette)
            created.onThemeApplied = { [weak self] in
                self?.themeMonitor.reloadNow()
            }
            themesModel = created
            vm = created
        }

        if themesWindow == nil {
            let hosting = NSHostingController(rootView: ThemesView(model: vm))
            let win = NSWindow(contentViewController: hosting)
            win.title = "Themes"
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            win.setContentSize(NSSize(width: 880, height: 610))
            win.minSize = NSSize(width: 640, height: 460)
            win.center()
            win.setFrameAutosaveName("CoreThemesWindow")
            win.isReleasedWhenClosed = false
            win.collectionBehavior = [.managed, .participatesInCycle]
            win.appearance = themeMonitor.palette.nsAppearance
            win.backgroundColor = themeMonitor.palette.nsBgDimColor
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.isMovableByWindowBackground = false
            themesWindow = win
        } else {
            applyThemeToApplication(themeMonitor.palette)
        }

        NSApp.activate(ignoringOtherApps: true)
        if themesWindow?.isMiniaturized == true {
            themesWindow?.deminiaturize(nil)
        }
        themesWindow?.makeKeyAndOrderFront(nil)
    }

    public func openSettingsWindow(tab: SettingsTab? = nil) {
        guard let vm = settingsModel else { return }
        themeMonitor.reloadNow()
        if let tab {
            vm.selectedTab = tab
        }
        vm.applyKeyboardLayout(KeyboardLayoutResolver.shared.refreshOnMainThread())
        refreshSystemHotkeysState()
        permissions.refresh()
        syncLaunchAtLoginFromSystem()

        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: SettingsView(model: vm))
            let win = NSWindow(contentViewController: hosting)
            win.title = "Core Settings"
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            win.setContentSize(NSSize(width: 780, height: 560))
            win.minSize = NSSize(width: 700, height: 500)
            win.center()
            win.setFrameAutosaveName("CoreSettingsWindow")
            win.isReleasedWhenClosed = false
            win.collectionBehavior = [.managed, .participatesInCycle]
            win.appearance = themeMonitor.palette.nsAppearance
            win.backgroundColor = themeMonitor.palette.nsBgDimColor
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.isMovableByWindowBackground = false
            settingsWindow = win
        } else {
            applyThemeToApplication(themeMonitor.palette)
        }

        NSApp.activate(ignoringOtherApps: true)
        if settingsWindow?.isMiniaturized == true {
            settingsWindow?.deminiaturize(nil)
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Signal Handling

    private func installSignalHandlers() {
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                appLogger.info("Received termination signal \(sig, privacy: .public); shutting down cleanly")
                self?.shutdownSubsystems()
                NSApp.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
