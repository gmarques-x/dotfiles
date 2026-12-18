import AppKit
import Foundation
import os
import ServiceManagement
import SwiftUI
import VPNCore

private let vpnLogger = Logger(subsystem: "com.dotfiles.vpn", category: "VPNUI")

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let manager = VPNConnectionManager()
    private let themeMonitor = DotfilesThemeMonitor()

    private var statusItem: NSStatusItem?
    private var statusMenuController: VPNStatusMenuController?

    private var managerWindow: NSWindow?
    private let managerNavigation = VPNManagerNavigationState()

    private var importDialogWindow: NSWindow?

    private var appActiveObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var signalSources: [DispatchSourceSignal] = []
    private var isDisconnectingForTermination = false

    public func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)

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

    // MARK: - Menu Bar Setup (Native System NSMenu)

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menuController = VPNStatusMenuController(
            manager: manager,
            onOpenManager: { [weak self] tab in
                self?.openManagerWindow(tab: tab)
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

        let dialogView = EncryptedImportDialogView(
            fileURL: fileURL,
            theme: themeMonitor.palette,
            onImport: { [weak self] displayName, passphrase in
                guard let self else { return "Application unavailable." }
                do {
                    _ = try self.manager.importEncryptedProfile(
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
            },
            onCancel: { [weak self] in
                self?.closeImportDialog()
            }
        )

        let hosting = NSHostingController(rootView: dialogView)
        let win = NSWindow(contentViewController: hosting)
        win.title = "Decrypt WireGuard Profile"
        win.styleMask = [.titled, .closable]
        win.isReleasedWhenClosed = false
        win.appearance = themeMonitor.palette.nsAppearance
        win.backgroundColor = themeMonitor.palette.nsBgColor
        win.titlebarAppearsTransparent = true
        win.center()
        importDialogWindow = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    private func closeImportDialog() {
        importDialogWindow?.orderOut(nil)
        importDialogWindow = nil
    }

    // MARK: - Manager Window

    private func applyThemeToApplication(_ palette: DotfilesThemePalette) {
        NSApp.appearance = palette.nsAppearance
        managerNavigation.theme = palette
        if let win = managerWindow {
            win.appearance = palette.nsAppearance
            win.backgroundColor = palette.nsBgColor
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
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            win.setContentSize(NSSize(width: 740, height: 520))
            win.minSize = NSSize(width: 680, height: 460)
            win.center()
            win.isReleasedWhenClosed = false
            win.collectionBehavior = [.managed, .participatesInCycle]
            win.appearance = themeMonitor.palette.nsAppearance
            win.backgroundColor = themeMonitor.palette.nsBgColor
            win.titlebarAppearsTransparent = true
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
