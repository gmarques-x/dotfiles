import AppKit
import DotfilesUI
import Foundation
import os
import ServiceManagement
import SwiftUI
import VPNCore

private let vpnLogger = Logger(subsystem: "com.dotfiles.vpn", category: "VPNUI")

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let manager = VPNConnectionManager()
    private let themeMonitor = DotfilesThemeMonitor()

    private var statusItem: NSStatusItem?
    private var statusMenuController: VPNStatusMenuController?

    private var managerWindow: NSWindow?
    private let managerNavigation = VPNManagerNavigationState()

    private var importDialogWindow: NSWindow?
    private var activeImportFormState: EncryptedImportFormState?

    private var appActiveObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var signalSources: [DispatchSourceSignal] = []
    private var isDisconnectingForTermination = false

    public func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        DotfilesMainMenu.install(appName: "VPN")

        let actualLaunchAtLogin = (SMAppService.mainApp.status == .enabled)
        manager.syncLaunchAtLoginOnStartup(isEnabled: actualLaunchAtLogin)

        manager.onStateChanged = { [weak self] _ in
            self?.refreshStatusBar()
        }

        setupStatusBar()
        applyThemeToApplication(themeMonitor.palette)
        themeMonitor.onPaletteChanged = { [weak self] palette in
            self?.applyThemeToApplication(palette)
        }
        themeMonitor.startWatching()
        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                _ = self?.themeMonitor.reloadNow()
            }
        }
        installWakeObserver()
        installSignalHandlers()

        Task {
            await manager.autoConnectIfConfigured()
            refreshStatusBar()
        }
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isDisconnectingForTermination {
            return .terminateLater
        }
        guard manager.config.disconnectOnQuit, manager.state.isConnected else {
            return .terminateNow
        }
        isDisconnectingForTermination = true
        Task { @MainActor [weak self] in
            guard let self else {
                sender.reply(toApplicationShouldTerminate: true)
                return
            }
            await self.manager.disconnectForQuitIfNeeded()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    public func applicationWillTerminate(_ notification: Notification) {
        closeImportDialog()
        themeMonitor.stopWatching()
        if let appActiveObserver {
            NotificationCenter.default.removeObserver(appActiveObserver)
            self.appActiveObserver = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        manager.shutdown()
    }

    // MARK: - NSWindowDelegate

    public func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === managerWindow {
            managerNavigation.dismissEncryptedImportSheet()
            return
        }
        if closing === importDialogWindow {
            activeImportFormState?.reset()
            activeImportFormState = nil
            importDialogWindow = nil
        }
    }

    // MARK: - Menu Bar Setup (Native System NSMenu)

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menuController = VPNStatusMenuController(
            manager: manager,
            onOpenManager: { [weak self] tab in
                self?.openManagerWindow(tab: tab)
            },
            onImportProfile: { [weak self] in
                self?.promptImportProfile()
            },
            onQuit: { [weak self] in
                self?.quitApplication()
            }
        )
        item.menu = menuController.menu
        statusMenuController = menuController
        statusItem = item
        refreshStatusBar()
    }

    private func refreshStatusBar() {
        if let button = statusItem?.button {
            button.image = VPNMenuBarIconRenderer.makeStatusBarImage(for: manager.state)
            button.setAccessibilityLabel("VPN, \(manager.state.statusLabel)")
            switch manager.state {
            case .connected(let info):
                let name = manager.activeProfile?.displayName ?? info.interfaceName
                let utun = info.utunInterface.map { " (\($0))" } ?? ""
                button.toolTip = "VPN — Connected: \(name)\(utun)"
            case .connecting:
                button.toolTip = "VPN — Connecting…"
            case .disconnecting:
                button.toolTip = "VPN — Disconnecting…"
            case .error(let msg):
                button.toolTip = "VPN — Error: \(msg)"
            case .disconnected:
                button.toolTip = "VPN — Disconnected"
            }
        }
        statusMenuController?.sync()
    }

    // MARK: - Profile Import Flow (.conf & .conf.enc)

    public func promptImportProfile() {
        let panel = NSOpenPanel()
        panel.title = "Import WireGuard Profile"
        panel.message = "Select a WireGuard .conf file or an OpenSSL-encrypted .conf.enc profile."
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = false

        if let lastDir = manager.config.lastImportDirectory,
           FileManager.default.fileExists(atPath: lastDir) {
            panel.directoryURL = URL(fileURLWithPath: lastDir, isDirectory: true)
        } else {
            let cloudStorage = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/CloudStorage", isDirectory: true)
            if FileManager.default.fileExists(atPath: cloudStorage.path) {
                panel.directoryURL = cloudStorage
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let selectedURL = panel.url else {
            return
        }

        if OpenSSLProfileDecryptor.isEncryptedFile(at: selectedURL) {
            presentEncryptedImportDialog(for: selectedURL)
        } else {
            do {
                _ = try manager.importPlainProfile(from: selectedURL)
                refreshStatusBar()
                openManagerWindow(tab: .profiles)
            } catch {
                manager.lastError = error.localizedDescription
                refreshStatusBar()
                openManagerWindow(tab: .profiles)
            }
        }
    }

    private func presentEncryptedImportDialog(for fileURL: URL) {
        closeImportDialog()

        let form = EncryptedImportFormState(
            displayName: WireGuardConfigParser.suggestedDisplayName(from: fileURL)
        )
        let onImport: (String, String) async -> String? = { [weak self] displayName, passphrase in
            guard let self else { return "Application unavailable." }
            do {
                _ = try await self.manager.importEncryptedProfileAsync(
                    from: fileURL,
                    passphrase: passphrase,
                    displayName: displayName
                )
                self.refreshStatusBar()
                self.closeImportDialog()
                self.openManagerWindow(tab: .profiles)
                return nil
            } catch {
                return error.localizedDescription
            }
        }

        if let managerWindow, managerWindow.isVisible {
            managerNavigation.encryptedImportSheet = VPNEncryptedImportSheet(
                fileURL: fileURL,
                form: form,
                themeMonitor: themeMonitor,
                onImport: onImport
            )
            NSApp.activate(ignoringOtherApps: true)
            managerWindow.makeKeyAndOrderFront(nil)
            return
        }

        activeImportFormState = form
        let dialogView = EncryptedImportDialogView(
            fileURL: fileURL,
            form: form,
            themeMonitor: themeMonitor,
            onImport: onImport,
            onCancel: { [weak self] in
                self?.closeImportDialog()
            }
        )

        let hosting = NSHostingController(rootView: dialogView)
        let win = NSWindow(contentViewController: hosting)
        win.title = "Decrypt WireGuard Profile"
        win.styleMask = [.titled, .closable]
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.appearance = themeMonitor.palette.nsAppearance
        win.backgroundColor = themeMonitor.palette.nsBgColor
        win.titlebarAppearsTransparent = true
        win.center()
        importDialogWindow = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    private func closeImportDialog() {
        managerNavigation.dismissEncryptedImportSheet()
        activeImportFormState?.reset()
        activeImportFormState = nil
        if let win = importDialogWindow {
            importDialogWindow = nil
            win.delegate = nil
            win.orderOut(nil)
        }
    }

    // MARK: - Manager Window

    private func applyThemeToApplication(_ palette: DotfilesThemePalette) {
        NSApp.appearance = palette.nsAppearance
        managerNavigation.theme = palette
        if let win = managerWindow {
            win.appearance = palette.nsAppearance
            win.backgroundColor = palette.nsBgDimColor
            win.titlebarAppearsTransparent = true
        }
        if let dialog = importDialogWindow {
            dialog.appearance = palette.nsAppearance
            dialog.backgroundColor = palette.nsBgColor
            dialog.titlebarAppearsTransparent = true
        }
    }

    public func openManagerWindow(tab: VPNSettingsTab = .profiles) {
        themeMonitor.reloadNow()
        managerNavigation.selectedTab = tab
        manager.refreshToolchain()

        if managerWindow == nil {
            let rootView = VPNManagerWindowView(
                manager: manager,
                navigation: managerNavigation,
                onImportProfile: { [weak self] in
                    self?.promptImportProfile()
                },
                onToggleLaunchAtLogin: { [weak self] enabled in
                    self?.setLaunchAtLogin(enabled)
                }
            )
            let hosting = NSHostingController(rootView: rootView)
            let win = NSWindow(contentViewController: hosting)
            win.title = "VPN"
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.isMovableByWindowBackground = false
            win.setContentSize(NSSize(width: 740, height: 520))
            win.minSize = NSSize(width: 680, height: 460)
            win.center()
            win.setFrameAutosaveName("VPNManagerWindow")
            win.isReleasedWhenClosed = false
            win.delegate = self
            win.collectionBehavior = [.managed, .participatesInCycle]
            win.appearance = themeMonitor.palette.nsAppearance
            win.backgroundColor = themeMonitor.palette.nsBgDimColor
            managerWindow = win
        } else {
            applyThemeToApplication(themeMonitor.palette)
        }

        NSApp.activate(ignoringOtherApps: true)
        if managerWindow?.isMiniaturized == true {
            managerWindow?.deminiaturize(nil)
        }
        managerWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - System Helpers

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            manager.updateSettings(launchAtLogin: SMAppService.mainApp.status == .enabled)
            refreshStatusBar()
        } catch {
            vpnLogger.error("Launch at Login update failed: \(error.localizedDescription, privacy: .public)")
            manager.updateSettings(launchAtLogin: SMAppService.mainApp.status == .enabled)
            manager.lastError = "Launch at Login failed: \(error.localizedDescription)"
            refreshStatusBar()
        }
    }

    private func quitApplication() {
        NSApp.terminate(nil)
    }

    private func installWakeObserver() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.manager.reconcileActiveTunnel()
                self.refreshStatusBar()
            }
        }
    }

    private func installSignalHandlers() {
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                self?.manager.shutdown()
                NSApp.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
