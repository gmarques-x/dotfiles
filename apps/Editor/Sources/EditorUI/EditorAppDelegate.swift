import AppKit
import EditorCore
import Foundation

@MainActor
public final class EditorAppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let themeMonitor = EditorThemeMonitor()
    private var windowControllers: [EditorWindowController] = []
    private var appActiveObserver: NSObjectProtocol?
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
            MainActor.assumeIsolated { _ = self?.themeMonitor.reloadNow() }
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
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let allDirty = windowControllers.flatMap { $0.store.dirtyTabs }
        guard !allDirty.isEmpty else { return .terminateNow }

        let alert = NSAlert()
        alert.alertStyle = .warning
        if allDirty.count == 1 {
            alert.messageText = "Save changes to “\(allDirty[0].title)” before quitting?"
            alert.informativeText = "Your changes will be lost if you don’t save them."
        } else {
            alert.messageText = "Save changes to \(allDirty.count) unsaved documents before quitting?"
            let names = allDirty.prefix(5).map(\.title).joined(separator: ", ")
            alert.informativeText = "Unsaved: \(names)\(allDirty.count > 5 ? "…" : ""). Your changes will be lost if you don’t save them."
        }
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Discard Changes")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            for wc in windowControllers {
                if !wc.store.saveAllDirtyTabs() {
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

    public func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter { url in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
        }
        guard !files.isEmpty else { return }
        if let wc = activeWindowController ?? windowControllers.first {
            for file in files {
                wc.store.openFile(at: file, newTab: true)
            }
            wc.window?.makeKeyAndOrderFront(nil)
        } else {
            openNewWindow(initialFileURLs: files)
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openNewWindow() }
        return true
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private var activeWindowController: EditorWindowController? {
        if let key = NSApp.keyWindow { return windowControllers.first { $0.window === key } }
        return windowControllers.first
    }

    private var activeStore: EditorWorkspaceStore? { activeWindowController?.store }

    private func applyTheme(_ palette: EditorThemePalette) {
        NSApp.appearance = palette.nsAppearance
        for wc in windowControllers { wc.applyTheme(palette) }
    }

    private func openNewWindow(initialFileURLs: [URL] = []) {
        let wc = EditorWindowController(initialFileURLs: initialFileURLs, themeMonitor: themeMonitor) { [weak self] closing in
            self?.windowControllers.removeAll { $0 === closing }
        }
        windowControllers.append(wc)
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
        applyTheme(themeMonitor.palette)
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        if let attachedSheet = NSApp.keyWindow?.attachedSheet, attachedSheet.isVisible {
            return event
        }
        let responder = NSApp.keyWindow?.firstResponder
        let isInTextFieldEditor = (responder as? NSTextView)?.delegate is NSTextField
        let isInAnyTextView = responder is NSTextView
        let mods = event.modifierFlags.intersection([.command, .control, .option])

        // Escape restores zoomed pane when not inside a text field editor
        if event.keyCode == 53, mods.isEmpty, !isInTextFieldEditor {
            if let store = activeStore, store.isZoomed {
                store.restoreZoomIfNeeded()
                return nil
            }
        }

        // Sidebar tree keyboard navigation when focus is outside text editors
        if !isInAnyTextView, mods.isEmpty, let store = activeStore, store.sidebarVisible {
            switch event.keyCode {
            case 125: // Down
                store.sidebar.moveSelection(delta: 1)
                return nil
            case 126: // Up
                store.sidebar.moveSelection(delta: -1)
                return nil
            case 124: // Right
                store.sidebar.expandOrCollapseSelected(expand: true)
                return nil
            case 123: // Left
                store.sidebar.expandOrCollapseSelected(expand: false)
                return nil
            case 36, 76: // Return / Enter
                store.sidebar.activateSelectedRow()
                return nil
            default:
                break
            }
        }

        return event
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Editor")
        appMenu.addItem(withTitle: "About Editor", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Editor", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Editor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(makeItem("New Window", #selector(menuNewWindow), key: "n"))
        fileMenu.addItem(makeItem("New File", #selector(menuNewFile), key: "t"))
        fileMenu.addItem(makeItem("Open…", #selector(menuOpen), key: "o"))
        fileMenu.addItem(.separator())
        fileMenu.addItem(makeItem("Save", #selector(menuSave), key: "s"))
        fileMenu.addItem(makeItem("Save As…", #selector(menuSaveAs), key: "s", mods: [.command, .shift]))
        fileMenu.addItem(.separator())
        fileMenu.addItem(makeItem("Close Tab or Pane", #selector(menuClose), key: "w"))
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        editMenu.addItem(makeItem("Search…", #selector(menuSearch), key: "f"))
        editMenu.addItem(makeItem("Find & Replace…", #selector(menuReplace), key: "f", mods: [.command, .option]))
        editMenu.addItem(makeItem("Find Next", #selector(menuFindNext), key: "g"))
        editMenu.addItem(makeItem("Find Previous", #selector(menuFindPrev), key: "g", mods: [.command, .shift]))
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(makeItem("Toggle Sidebar", #selector(menuToggleSidebar), key: "s", mods: [.command, .option]))
        viewMenu.addItem(makeItem("Toggle Word Wrap", #selector(menuToggleWrap), key: "z", mods: [.option]))
        viewMenu.addItem(makeItem("Toggle Multi-Pane Open Mode", #selector(menuToggleOpenMode), key: ""))
        viewMenu.addItem(.separator())
        viewMenu.addItem(makeItem("Bigger Text", #selector(menuFontBigger), key: "+"))
        viewMenu.addItem(makeItem("Smaller Text", #selector(menuFontSmaller), key: "-"))
        viewMenu.addItem(makeItem("Reset Text Size", #selector(menuFontReset), key: "0"))
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        let panesItem = NSMenuItem()
        let panesMenu = NSMenu(title: "Panes")
        panesMenu.addItem(makeItem("Split Horizontally", #selector(menuSplitH), key: "d"))
        panesMenu.addItem(makeItem("Split Vertically", #selector(menuSplitV), key: "d", mods: [.command, .shift]))
        panesMenu.addItem(makeItem("Quad Pane", #selector(menuQuad), key: "4", mods: [.command, .option]))
        panesMenu.addItem(.separator())
        panesMenu.addItem(makeItem("Zoom / Restore Pane", #selector(menuToggleZoom), key: "\r", mods: [.command, .shift]))
        panesMenu.addItem(.separator())
        panesMenu.addItem(makeItem("Focus Left Pane", #selector(menuFocusLeft), key: "\u{F702}", mods: [.command, .option]))
        panesMenu.addItem(makeItem("Focus Right Pane", #selector(menuFocusRight), key: "\u{F703}", mods: [.command, .option]))
        panesMenu.addItem(makeItem("Focus Pane Above", #selector(menuFocusUp), key: "\u{F700}", mods: [.command, .option]))
        panesMenu.addItem(makeItem("Focus Pane Below", #selector(menuFocusDown), key: "\u{F701}", mods: [.command, .option]))
        panesItem.submenu = panesMenu
        mainMenu.addItem(panesItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    private func makeItem(_ title: String, _ action: Selector, key: String, mods: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if !key.isEmpty { item.keyEquivalentModifierMask = mods }
        return item
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let store = activeStore else {
            return menuItem.action == #selector(menuNewWindow)
        }
        switch menuItem.action {
        case #selector(menuSave), #selector(menuSaveAs):
            return !store.activePane.activeTab.isReadOnly && !store.activePane.activeTab.isLoading
        case #selector(menuFindNext), #selector(menuFindPrev):
            return store.activePane.activeTab.searchMatchCount > 0
        case #selector(menuToggleZoom):
            return store.panes.count > 1
        case #selector(menuFocusLeft), #selector(menuFocusRight), #selector(menuFocusUp), #selector(menuFocusDown):
            return store.panes.count > 1 && !store.isZoomed
        default:
            return true
        }
    }

    @objc private func menuNewWindow() { openNewWindow() }
    @objc private func menuNewFile() { activeStore?.newFileInActivePane() }
    @objc private func menuOpen() { activeStore?.presentOpenPanel() }
    @objc private func menuSave() { activeStore?.saveActiveTab() }
    @objc private func menuSaveAs() { activeStore?.saveActiveTabAs() }
    @objc private func menuClose() { activeStore?.closeActiveTabOrPane() }
    @objc private func menuSearch() { activeStore?.focusSearch() }
    @objc private func menuReplace() { activeStore?.focusReplace() }
    @objc private func menuFindNext() { activeStore?.findNext() }
    @objc private func menuFindPrev() { activeStore?.findPrevious() }
    @objc private func menuToggleSidebar() { activeStore?.toggleSidebar() }
    @objc private func menuToggleWrap() { activeStore?.toggleWordWrap() }
    @objc private func menuToggleOpenMode() { activeStore?.toggleOpenFilesInPanes() }
    @objc private func menuFontBigger() { activeStore?.adjustFontSize(delta: 1) }
    @objc private func menuFontSmaller() { activeStore?.adjustFontSize(delta: -1) }
    @objc private func menuFontReset() { activeStore?.resetFontSize() }
    @objc private func menuSplitH() { activeStore?.splitActivePane(axis: .horizontal) }
    @objc private func menuSplitV() { activeStore?.splitActivePane(axis: .vertical) }
    @objc private func menuQuad() { activeStore?.activateQuadPane() }
    @objc private func menuToggleZoom() { activeStore?.toggleZoomActivePane() }
    @objc private func menuFocusLeft() { activeStore?.focusAdjacentPane(direction: .left) }
    @objc private func menuFocusRight() { activeStore?.focusAdjacentPane(direction: .right) }
    @objc private func menuFocusUp() { activeStore?.focusAdjacentPane(direction: .up) }
    @objc private func menuFocusDown() { activeStore?.focusAdjacentPane(direction: .down) }
}
