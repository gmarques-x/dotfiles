import AppKit
import FilesCore
import Foundation

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let themeMonitor = DotfilesThemeMonitor()
    private var windowControllers: [FilesWindowController] = []
    private var appActiveObserver: NSObjectProtocol?
    private var mountObserver: NSObjectProtocol?
    private var unmountObserver: NSObjectProtocol?
    private var keyMonitor: Any?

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
                self?.activeWindowController?.store.sidebar.refreshDiscovery()
            }
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        mountObserver = wsCenter.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                for wc in self?.windowControllers ?? [] {
                    wc.store.sidebar.refreshDiscovery()
                    wc.store.networkMonitor.refreshMountedShares()
                }
            }
        }
        unmountObserver = wsCenter.addObserver(
            forName: NSWorkspace.didUnmountNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                for wc in self?.windowControllers ?? [] {
                    wc.store.sidebar.refreshDiscovery()
                    wc.store.networkMonitor.refreshMountedShares()
                }
            }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleLocalKeyDown(event)
        }

        if windowControllers.isEmpty {
            openNewWindow()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    public func applicationWillTerminate(_ notification: Notification) {
        themeMonitor.stopWatching()
        if let appActiveObserver {
            NotificationCenter.default.removeObserver(appActiveObserver)
            self.appActiveObserver = nil
        }
        let wsCenter = NSWorkspace.shared.notificationCenter
        if let mountObserver {
            wsCenter.removeObserver(mountObserver)
            self.mountObserver = nil
        }
        if let unmountObserver {
            wsCenter.removeObserver(unmountObserver)
            self.unmountObserver = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        for wc in windowControllers {
            wc.store.shutdown()
        }
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        let directories = urls.filter { url in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        }
        guard !directories.isEmpty else { return }
        if let wc = activeWindowController ?? windowControllers.first {
            for (index, dir) in directories.enumerated() {
                wc.store.openLocationInActivePane(.directory(dir), newTab: index > 0)
            }
            wc.window?.makeKeyAndOrderFront(nil)
        } else {
            openNewWindow(initialLocation: directories[0])
            for dir in directories.dropFirst() {
                windowControllers.last?.store.openLocationInActivePane(.directory(dir), newTab: true)
            }
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openNewWindow()
        }
        return true
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let dirtyModels = windowControllers.compactMap { $0.store.embeddedEditorSession?.model }.filter(\.isDirty)
        guard !dirtyModels.isEmpty else {
            return .terminateNow
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        if dirtyModels.count == 1 {
            alert.messageText = "Save changes to “\(dirtyModels[0].filenameDraft)” before quitting?"
        } else {
            alert.messageText = "Save changes to \(dirtyModels.count) unsaved documents before quitting?"
        }
        alert.informativeText = "Your changes in the embedded editor will be lost if you don’t save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Discard Changes")
        alert.addButton(withTitle: "Cancel")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            for model in dirtyModels {
                if !model.save() {
                    return .terminateCancel
                }
            }
            return .terminateNow
        case .alertSecondButtonReturn:
            return .terminateNow
        default:
            return .terminateCancel
        }
    }

    private var activeWindowController: FilesWindowController? {
        if let keyWindow = NSApp.keyWindow {
            return windowControllers.first(where: { $0.window === keyWindow })
        }
        return windowControllers.first
    }

    private var activeStore: WorkspaceStore? {
        activeWindowController?.store
    }

    private func applyTheme(_ palette: DotfilesThemePalette) {
        NSApp.appearance = palette.nsAppearance
        for wc in windowControllers {
            wc.applyTheme(palette)
        }
    }

    private func openNewWindow(initialLocation: URL? = nil) {
        let wc = FilesWindowController(
            initialLocation: initialLocation,
            themeMonitor: themeMonitor
        ) { [weak self] closing in
            self?.windowControllers.removeAll { $0 === closing }
        }
        windowControllers.append(wc)
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
        applyTheme(themeMonitor.palette)
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        let isEditingText: Bool = {
            if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
                return true
            }
            return false
        }()
        if isEditingText {
            return event
        }
        // Ignore events when a sheet is presented (e.g. New Folder / Mount Share modal)
        if let attachedSheet = NSApp.keyWindow?.attachedSheet, attachedSheet.isVisible {
            return event
        }

        let mods = event.modifierFlags.intersection([.command, .control, .option])

        // Return / Keypad Enter: Finder-style rename selected item
        if (event.keyCode == 36 || event.keyCode == 76), mods.isEmpty {
            if let store = activeStore,
               !store.activePane.activeTab.selectedIDs.isEmpty {
                let tab = store.activePane.activeTab
                let targetID = (tab.lastSelectedID.flatMap { tab.selectedIDs.contains($0) ? $0 : nil })
                    ?? tab.visibleRows.first(where: { tab.selectedIDs.contains($0.id) })?.id
                if let targetID, let row = tab.visibleRows.first(where: { $0.id == targetID }) {
                    store.activePane.beginRename(entry: row.entry)
                    return nil
                }
            }
        }

        // Space triggers Quick Look
        if event.keyCode == 49, mods.isEmpty {
            if let store = activeStore, !store.activePane.activeTab.selectedIDs.isEmpty {
                store.openQuickLook()
                return nil
            }
        }

        // Cmd+X / Cmd+C / Cmd+V directly on selected files and folders
        if mods == [.command], let store = activeStore {
            switch event.keyCode {
            case 7: // X -> Cut
                if !store.activePane.activeTab.selectedIDs.isEmpty {
                    store.cutSelected()
                    return nil
                }
            case 8: // C -> Copy
                if !store.activePane.activeTab.selectedIDs.isEmpty {
                    store.copySelected()
                    return nil
                }
            case 9: // V -> Paste
                store.pasteIntoActivePane()
                return nil
            default:
                break
            }
        }

        // Escape cancels pending cut first, otherwise restores zoom if zoomed
        if event.keyCode == 53 {
            if FilesClipboard.shared.isCut {
                FilesClipboard.shared.clear()
                return nil
            }
            if let store = activeStore, store.isZoomed {
                store.restoreZoomIfNeeded()
                return nil
            }
        }

        // Arrow navigation inside tree browser
        if mods.isEmpty, let store = activeStore {
            let tab = store.activePane.activeTab
            let rows = tab.visibleRows
            let extending = event.modifierFlags.contains(.shift)
            switch event.keyCode {
            case 125: // Down
                if !rows.isEmpty {
                    let nextIdx: Int
                    if let cur = tab.lastSelectedID, let idx = rows.firstIndex(where: { $0.id == cur }) {
                        nextIdx = min(rows.count - 1, idx + 1)
                    } else {
                        nextIdx = 0
                    }
                    tab.select(id: rows[nextIdx].id, extending: extending, range: extending)
                    return nil
                }
            case 126: // Up
                if !rows.isEmpty {
                    let prevIdx: Int
                    if let cur = tab.lastSelectedID, let idx = rows.firstIndex(where: { $0.id == cur }) {
                        prevIdx = max(0, idx - 1)
                    } else {
                        prevIdx = rows.count - 1
                    }
                    tab.select(id: rows[prevIdx].id, extending: extending, range: extending)
                    return nil
                }
            case 124: // Right -> expand folder
                if let cur = tab.lastSelectedID, let row = rows.first(where: { $0.id == cur }), row.entry.isExpandable, !row.isExpanded {
                    tab.expand(path: row.id)
                    return nil
                }
            case 123: // Left -> collapse folder
                if let cur = tab.lastSelectedID, let row = rows.first(where: { $0.id == cur }), row.isExpanded {
                    tab.collapse(path: row.id)
                    return nil
                }
            default:
                break
            }
        }

        // Cmd+Down -> open selected folder or file
        if event.keyCode == 125, mods == [.command], let store = activeStore {
            let tab = store.activePane.activeTab
            if let cur = tab.lastSelectedID, let entry = tab.visibleRows.first(where: { $0.id == cur })?.entry {
                if entry.isExpandable {
                    tab.navigate(to: .directory(entry.url))
                } else {
                    NSWorkspace.shared.open(entry.url)
                }
                return nil
            }
        }

        return event
    }

    // MARK: - Menu Bar

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Files")
        appMenu.addItem(withTitle: "About Files", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Files", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Files", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // File menu
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(makeItem("New Window", #selector(menuNewWindow), key: "n"))
        fileMenu.addItem(makeItem("New Tab", #selector(menuNewTab), key: "t"))
        fileMenu.addItem(makeItem("New Folder", #selector(menuNewFolder), key: "n", mods: [.command, .shift]))
        fileMenu.addItem(makeItem("Save", #selector(menuSave), key: "s"))
        fileMenu.addItem(makeItem("Save & Close", #selector(menuSaveAndClose), key: "s", mods: [.command, .shift]))
        fileMenu.addItem(.separator())
        fileMenu.addItem(makeItem("Close Tab or Pane", #selector(menuCloseTabOrPane), key: "w"))
        fileMenu.addItem(makeItem("Quick Look", #selector(menuQuickLook), key: "y"))
        fileMenu.addItem(makeItem("Open in Rex Terminal", #selector(menuOpenInRex), key: "g", mods: [.command, .option]))
        fileMenu.addItem(.separator())
        fileMenu.addItem(makeItem("Move to Trash", #selector(menuTrash), key: "\u{08}"))
        fileMenu.addItem(makeItem("Duplicate", #selector(menuDuplicate), key: "d", mods: [.command, .option]))
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        // Edit menu
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(makeItem("Copy", #selector(menuCopy), key: "c"))
        editMenu.addItem(makeItem("Copy Path", #selector(menuCopyPath), key: "c", mods: [.command, .option]))
        editMenu.addItem(makeItem("Cut", #selector(menuCut), key: "x"))
        editMenu.addItem(makeItem("Paste", #selector(menuPaste), key: "v"))
        editMenu.addItem(makeItem("Select All", #selector(menuSelectAll), key: "a"))
        editMenu.addItem(.separator())
        editMenu.addItem(makeItem("Filter Items", #selector(menuFocusSearch), key: "f"))
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // View menu
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(makeItem("Toggle Sidebar", #selector(menuToggleSidebar), key: "s", mods: [.command, .option]))
        viewMenu.addItem(makeItem("Toggle Hidden Files", #selector(menuToggleHidden), key: ".", mods: [.command, .shift]))
        viewMenu.addItem(makeItem("Refresh", #selector(menuRefresh), key: "r"))
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // Go menu
        let goItem = NSMenuItem()
        let goMenu = NSMenu(title: "Go")
        goMenu.addItem(makeItem("Back", #selector(menuBack), key: "["))
        goMenu.addItem(makeItem("Forward", #selector(menuForward), key: "]"))
        goMenu.addItem(makeItem("Enclosing Folder", #selector(menuParent), key: "\u{F700}", mods: [.command]))
        goMenu.addItem(.separator())
        goMenu.addItem(makeItem("Edit Path Bar", #selector(menuEditPath), key: "l"))
        goMenu.addItem(makeItem("Connect to Server…", #selector(menuConnectServer), key: "k"))
        goMenu.addItem(.separator())
        goMenu.addItem(makeItem("Home", #selector(menuGoHome), key: "h", mods: [.command, .shift]))
        goMenu.addItem(makeItem("Applications", #selector(menuGoApps), key: "a", mods: [.command, .shift]))
        goMenu.addItem(makeItem("Network", #selector(menuGoNetwork), key: ""))
        goItem.submenu = goMenu
        mainMenu.addItem(goItem)

        // Panes menu
        let panesItem = NSMenuItem()
        let panesMenu = NSMenu(title: "Panes")
        panesMenu.addItem(makeItem("Split Horizontally", #selector(menuSplitHorizontal), key: "d"))
        panesMenu.addItem(makeItem("Split Vertically", #selector(menuSplitVertical), key: "d", mods: [.command, .shift]))
        panesMenu.addItem(makeItem("Quad Pane", #selector(menuQuadPane), key: "4", mods: [.command, .option]))
        panesMenu.addItem(.separator())
        panesMenu.addItem(makeItem("Zoom / Restore Pane", #selector(menuToggleZoom), key: "\r", mods: [.command, .shift]))
        panesMenu.addItem(.separator())
        panesMenu.addItem(makeItem("Focus Left Pane", #selector(menuFocusLeft), key: "\u{F702}", mods: [.command, .option]))
        panesMenu.addItem(makeItem("Focus Right Pane", #selector(menuFocusRight), key: "\u{F703}", mods: [.command, .option]))
        panesMenu.addItem(makeItem("Focus Pane Above", #selector(menuFocusUp), key: "\u{F700}", mods: [.command, .option]))
        panesMenu.addItem(makeItem("Focus Pane Below", #selector(menuFocusDown), key: "\u{F701}", mods: [.command, .option]))
        panesItem.submenu = panesMenu
        mainMenu.addItem(panesItem)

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

    // MARK: - Menu Actions

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(menuSave) || menuItem.action == #selector(menuSaveAndClose) {
            guard let session = activeStore?.embeddedEditorSession else {
                return false
            }
            return !session.model.isReadOnly && !session.model.isLoading
        }
        return true
    }

    @objc private func menuNewWindow() { openNewWindow() }
    @objc private func menuNewTab() { activeStore?.activePane.addTab() }
    @objc private func menuNewFolder() { activeStore?.promptNewFolderInActivePane() }
    @objc private func menuSave() { _ = activeStore?.embeddedEditorSession?.model.save() }
    @objc private func menuSaveAndClose() { activeStore?.embeddedEditorSession?.model.saveAndClose() }
    @objc private func menuCloseTabOrPane() {
        if let session = activeStore?.embeddedEditorSession {
            session.model.requestClose()
            return
        }
        activeStore?.closeActiveTabOrPane()
    }
    @objc private func menuQuickLook() { activeStore?.openQuickLook() }
    @objc private func menuOpenInRex() {
        guard let url = activeStore?.activePane.activeTab.selectedURLs.first ?? activeStore?.activePane.activeTab.location.url else { return }
        activeStore?.openInRexTerminal(url: url)
    }
    @objc private func menuTrash() { activeStore?.trashSelected() }
    @objc private func menuDuplicate() { activeStore?.duplicateSelected() }

    @objc private func menuCopy() {
        if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
            NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
            return
        }
        activeStore?.copySelected()
    }

    @objc private func menuCopyPath() { activeStore?.activePane.copyActivePathToClipboard() }

    @objc private func menuCut() {
        if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
            NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
            return
        }
        activeStore?.cutSelected()
    }

    @objc private func menuPaste() {
        if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
            NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
            return
        }
        activeStore?.pasteIntoActivePane()
    }

    @objc private func menuSelectAll() {
        if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
            return
        }
        activeStore?.activePane.activeTab.selectAll()
    }

    @objc private func menuFocusSearch() { activeStore?.focusSearch() }
    @objc private func menuToggleSidebar() { activeStore?.toggleSidebar() }
    @objc private func menuToggleHidden() { activeStore?.toggleHiddenFiles() }
    @objc private func menuRefresh() { activeStore?.reloadActiveTab() }
    @objc private func menuBack() { activeStore?.activePane.activeTab.goBack() }
    @objc private func menuForward() { activeStore?.activePane.activeTab.goForward() }
    @objc private func menuParent() { activeStore?.activePane.activeTab.revealParent() }
    @objc private func menuEditPath() { activeStore?.activePane.beginPathEditing() }
    @objc private func menuConnectServer() {
        activeStore?.presentMountShareSheet()
    }
    @objc private func menuGoHome() {
        activeStore?.openLocationInActivePane(.directory(FileManager.default.homeDirectoryForCurrentUser))
    }
    @objc private func menuGoApps() {
        activeStore?.openLocationInActivePane(.directory(URL(fileURLWithPath: "/Applications", isDirectory: true)))
    }
    @objc private func menuGoNetwork() {
        activeStore?.openLocationInActivePane(.network)
    }

    @objc private func menuSplitHorizontal() { activeStore?.splitActivePane(axis: .horizontal) }
    @objc private func menuSplitVertical() { activeStore?.splitActivePane(axis: .vertical) }
    @objc private func menuQuadPane() { activeStore?.activateQuadPane() }
    @objc private func menuToggleZoom() { activeStore?.toggleZoomActivePane() }
    @objc private func menuFocusLeft() { activeStore?.focusAdjacentPane(direction: .left) }
    @objc private func menuFocusRight() { activeStore?.focusAdjacentPane(direction: .right) }
    @objc private func menuFocusUp() { activeStore?.focusAdjacentPane(direction: .up) }
    @objc private func menuFocusDown() { activeStore?.focusAdjacentPane(direction: .down) }
}
