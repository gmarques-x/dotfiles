import AppKit

/// Builds and installs a complete standard macOS `NSMenu` bar (`App`, optional `leadingMenus`, `Edit`,
/// optional `trailingMenus`, `Window`) so standard shortcuts (`⌘Z`, `⇧⌘Z`, `⌘X`, `⌘C`, `⌘V`, `⌘A`,
/// `⌘W`, `⌘M`, `⌘Q`) work reliably across regular and `.accessory` macOS apps.
@MainActor
public enum DotfilesMainMenu {
    @discardableResult
    public static func install(
        appName: String,
        leadingMenus: [NSMenuItem] = [],
        editTrailingItems: [NSMenuItem] = [],
        trailingMenus: [NSMenuItem] = [],
        closeWindowTitle: String = "Close Window",
        closeWindowAction: Selector = #selector(NSWindow.performClose(_:)),
        closeWindowTarget: AnyObject? = nil
    ) -> NSMenu {
        let menu = build(
            appName: appName,
            leadingMenus: leadingMenus,
            editTrailingItems: editTrailingItems,
            trailingMenus: trailingMenus,
            closeWindowTitle: closeWindowTitle,
            closeWindowAction: closeWindowAction,
            closeWindowTarget: closeWindowTarget
        )
        NSApp.mainMenu = menu
        if let windowMenu = menu.items.last?.submenu {
            NSApp.windowsMenu = windowMenu
        }
        return menu
    }

    public static func build(
        appName: String,
        leadingMenus: [NSMenuItem] = [],
        editTrailingItems: [NSMenuItem] = [],
        trailingMenus: [NSMenuItem] = [],
        closeWindowTitle: String = "Close Window",
        closeWindowAction: Selector = #selector(NSWindow.performClose(_:)),
        closeWindowTarget: AnyObject? = nil
    ) -> NSMenu {
        let mainMenu = NSMenu()

        // App menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: appName)
        appMenu.addItem(
            withTitle: "About \(appName)",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Hide \(appName)",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        let hideOthers = appMenu.addItem(
            withTitle: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(
            withTitle: "Show All",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit \(appName)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        for item in leadingMenus {
            mainMenu.addItem(item)
        }

        // Standard Edit menu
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
        if !editTrailingItems.isEmpty {
            editMenu.addItem(.separator())
            for item in editTrailingItems {
                editMenu.addItem(item)
            }
        }
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        for item in trailingMenus {
            mainMenu.addItem(item)
        }

        // Standard Window menu
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        let closeItem = NSMenuItem(title: closeWindowTitle, action: closeWindowAction, keyEquivalent: "w")
        closeItem.keyEquivalentModifierMask = [.command]
        closeItem.target = closeWindowTarget
        windowMenu.addItem(closeItem)
        windowMenu.addItem(
            withTitle: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        windowMenu.addItem(
            withTitle: "Zoom",
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: ""
        )
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        return mainMenu
    }
}
