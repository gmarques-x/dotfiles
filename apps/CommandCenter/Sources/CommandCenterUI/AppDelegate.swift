import AppKit
import Foundation

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let themeMonitor = DotfilesThemeMonitor()
    private var windowController: CommandCenterWindowController?
    private var appActiveObserver: NSObjectProtocol?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        setupMainMenu()

        themeMonitor.onPaletteChanged = { [weak self] palette in
            self?.applyTheme(palette)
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

        openMainWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    public func applicationWillTerminate(_ notification: Notification) {
        themeMonitor.stopWatching()
        if let appActiveObserver {
            NotificationCenter.default.removeObserver(appActiveObserver)
            self.appActiveObserver = nil
        }
        windowController?.store.shutdown()
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag || windowController == nil {
            openMainWindow()
        } else {
            windowController?.window?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func openMainWindow() {
        if let wc = windowController {
            wc.window?.makeKeyAndOrderFront(nil)
            return
        }
        let wc = CommandCenterWindowController(themeMonitor: themeMonitor) { [weak self] _ in
            self?.windowController = nil
        }
        windowController = wc
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
        applyTheme(themeMonitor.palette)
    }

    private func applyTheme(_ palette: DotfilesThemePalette) {
        NSApp.appearance = palette.nsAppearance
        windowController?.applyTheme(palette)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Command Center")
        appMenu.addItem(withTitle: "About Command Center", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Command Center", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Command Center", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // Edit menu
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        editMenu.addItem(makeItem("Search", #selector(menuFocusSearch), key: "f"))
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // View menu
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(makeItem("Overview", #selector(menuOverview), key: "1"))
        viewMenu.addItem(makeItem("Processes", #selector(menuProcesses), key: "2"))
        viewMenu.addItem(makeItem("Network", #selector(menuNetwork), key: "3"))
        viewMenu.addItem(makeItem("Live Logs", #selector(menuLogs), key: "4"))
        viewMenu.addItem(makeItem("Launch Agents", #selector(menuAgents), key: "5"))
        viewMenu.addItem(.separator())
        viewMenu.addItem(makeItem("Toggle Sidebar", #selector(menuToggleSidebar), key: "s", mods: [.command, .option]))
        viewMenu.addItem(makeItem("Pause / Resume Live Sampling", #selector(menuToggleLive), key: "p"))
        viewMenu.addItem(makeItem("Refresh Now", #selector(menuRefresh), key: "r"))
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // Window menu
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    private func makeItem(
        _ title: String,
        _ action: Selector,
        key: String,
        mods: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if !key.isEmpty {
            item.keyEquivalentModifierMask = mods
        }
        return item
    }

    @objc private func menuFocusSearch() { windowController?.store.focusSearch() }
    @objc private func menuOverview() { windowController?.store.activeSection = .overview }
    @objc private func menuProcesses() { windowController?.store.activeSection = .processes }
    @objc private func menuNetwork() { windowController?.store.activeSection = .network }
    @objc private func menuLogs() { windowController?.store.activeSection = .logs }
    @objc private func menuAgents() { windowController?.store.activeSection = .agents }
    @objc private func menuToggleSidebar() { windowController?.store.toggleSidebar() }
    @objc private func menuToggleLive() { windowController?.store.toggleLiveSampling() }
    @objc private func menuRefresh() { windowController?.store.refreshNow() }
}
