import AppKit
import FilesCore
import Foundation
import UniformTypeIdentifiers

@MainActor
public enum OpenWithWorkspaceProvider {
    public static func resolve(for urls: [URL]) -> OpenWithResolution {
        guard !urls.isEmpty else {
            return OpenWithResolution(defaultApp: nil, otherApps: [])
        }
        let fm = FileManager.default
        let workspace = NSWorkspace.shared

        var candidatesPerFile: [[OpenWithCandidate]] = []
        var defaultsPerFile: [URL?] = []
        candidatesPerFile.reserveCapacity(urls.count)
        defaultsPerFile.reserveCapacity(urls.count)

        for url in urls {
            let lookupURL: URL = fm.fileExists(atPath: url.path) ? url.resolvingSymlinksInPath() : url
            let defaultURL = workspace.urlForApplication(toOpen: lookupURL).map(FileEntry.standardize)
            var appURLs = workspace.urlsForApplications(toOpen: lookupURL).map(FileEntry.standardize)
            if let defaultURL, !appURLs.contains(where: { $0.path == defaultURL.path }) {
                appURLs.append(defaultURL)
            }

            let candidates = appURLs.map { makeCandidate(for: $0, fileManager: fm) }
            candidatesPerFile.append(candidates)
            defaultsPerFile.append(defaultURL)
        }

        return OpenWithResolver.resolve(
            candidatesPerFile: candidatesPerFile,
            defaultAppURLsPerFile: defaultsPerFile
        )
    }

    private static func makeCandidate(for appURL: URL, fileManager: FileManager) -> OpenWithCandidate {
        let bundle = Bundle(url: appURL)
        let fsDisplayName = OpenWithResolver.stripAppExtension(fileManager.displayName(atPath: appURL.path))
        let displayName = fsDisplayName.isEmpty
            ? OpenWithResolver.cleanAppDisplayName(
                url: appURL,
                bundleDisplayName: bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
                bundleName: bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
            )
            : fsDisplayName
        let shortVersion = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return OpenWithCandidate(
            url: appURL,
            displayName: displayName,
            bundleIdentifier: bundle?.bundleIdentifier,
            shortVersion: shortVersion
        )
    }
}

@MainActor
public enum OpenWithLauncher {
    public static func open(
        _ urls: [URL],
        withApplicationAt appURL: URL,
        onError: @escaping @MainActor (String) -> Void
    ) {
        guard !urls.isEmpty else { return }
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: config) { _, error in
            if let error {
                Task { @MainActor in
                    onError(error.localizedDescription)
                }
            }
        }
    }

    public static func presentChooseApplicationPanel(
        for urls: [URL],
        onError: @escaping @MainActor (String) -> Void
    ) {
        guard !urls.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose Application"
        panel.prompt = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle, .application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if panel.runModal() == .OK, let appURL = panel.url {
            open(urls, withApplicationAt: appURL, onError: onError)
        }
    }
}

@MainActor
private final class MenuActionTrampoline: NSObject {
    private let action: @MainActor () -> Void

    init(_ action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    @objc func invoke(_ sender: Any?) {
        action()
    }
}

@MainActor
public final class OpenWithSubmenuDelegate: NSObject, NSMenuDelegate {
    private let targetURLs: [URL]
    private let resolver: @MainActor ([URL]) -> OpenWithResolution
    private let onOpenWithApp: @MainActor (URL) -> Void
    private let onChooseOther: @MainActor () -> Void
    private var isPopulated = false
    private var trampolines: [MenuActionTrampoline] = []

    public init(
        targetURLs: [URL],
        resolver: @escaping @MainActor ([URL]) -> OpenWithResolution,
        onOpenWithApp: @escaping @MainActor (URL) -> Void,
        onChooseOther: @escaping @MainActor () -> Void
    ) {
        self.targetURLs = targetURLs
        self.resolver = resolver
        self.onOpenWithApp = onOpenWithApp
        self.onChooseOther = onChooseOther
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        guard !isPopulated else { return }
        isPopulated = true
        menu.removeAllItems()
        trampolines.removeAll()

        let resolution = resolver(targetURLs)

        if let defaultApp = resolution.defaultApp {
            menu.addItem(makeAppItem(app: defaultApp, title: "\(defaultApp.menuTitle) (default)"))
            if !resolution.otherApps.isEmpty {
                menu.addItem(.separator())
            }
        }

        for app in resolution.otherApps {
            menu.addItem(makeAppItem(app: app, title: app.menuTitle))
        }

        if !resolution.isEmpty {
            menu.addItem(.separator())
        }

        let otherTrampoline = MenuActionTrampoline { [onChooseOther] in
            onChooseOther()
        }
        trampolines.append(otherTrampoline)
        let otherItem = NSMenuItem(
            title: "Other…",
            action: #selector(MenuActionTrampoline.invoke(_:)),
            keyEquivalent: ""
        )
        otherItem.target = otherTrampoline
        menu.addItem(otherItem)
    }

    private func makeAppItem(app: OpenWithApp, title: String) -> NSMenuItem {
        let trampoline = MenuActionTrampoline { [onOpenWithApp] in
            onOpenWithApp(app.url)
        }
        trampolines.append(trampoline)
        let item = NSMenuItem(
            title: title,
            action: #selector(MenuActionTrampoline.invoke(_:)),
            keyEquivalent: ""
        )
        item.target = trampoline
        let rawIcon = NSWorkspace.shared.icon(forFile: app.url.path)
        let icon = (rawIcon.copy() as? NSImage) ?? rawIcon
        icon.size = NSSize(width: 16, height: 16)
        item.image = icon
        return item
    }
}

@MainActor
public final class TreeContextMenuController {
    public let menu: NSMenu
    private var retainedHandlers: [AnyObject]

    fileprivate init(menu: NSMenu, retainedHandlers: [AnyObject]) {
        self.menu = menu
        self.retainedHandlers = retainedHandlers
    }
}

@MainActor
public enum TreeContextMenuFactory {
    public static func makeRowMenu(
        entry: FileEntry,
        store: WorkspaceStore,
        pane: PaneModel,
        tab: TabModel,
        openWithResolver: @escaping @MainActor ([URL]) -> OpenWithResolution = OpenWithWorkspaceProvider.resolve(for:)
    ) -> TreeContextMenuController {
        let menu = NSMenu(title: entry.name)
        menu.autoenablesItems = false
        var handlers: [AnyObject] = []

        func addItem(_ title: String, isEnabled: Bool = true, action: @escaping @MainActor () -> Void) {
            let trampoline = MenuActionTrampoline(action)
            handlers.append(trampoline)
            let item = NSMenuItem(
                title: title,
                action: isEnabled ? #selector(MenuActionTrampoline.invoke(_:)) : nil,
                keyEquivalent: ""
            )
            item.target = isEnabled ? trampoline : nil
            item.isEnabled = isEnabled
            menu.addItem(item)
        }

        let selectedFiles = tab.selectedEntries.filter { !$0.isExpandable }.map(\.url)
        let openWithURLs: [URL] = (tab.selectedIDs.contains(entry.id) && selectedFiles.count > 1)
            ? selectedFiles
            : [entry.url]

        addItem("Open") {
            store.activePaneID = pane.id
            if entry.isExpandable {
                tab.navigate(to: .directory(entry.url))
            } else {
                for url in openWithURLs {
                    NSWorkspace.shared.open(url)
                }
            }
        }

        if !entry.isExpandable {
            let submenu = NSMenu(title: "Open With")
            submenu.autoenablesItems = false
            let delegate = OpenWithSubmenuDelegate(
                targetURLs: openWithURLs,
                resolver: openWithResolver,
                onOpenWithApp: { appURL in
                    OpenWithLauncher.open(openWithURLs, withApplicationAt: appURL) { message in
                        store.alertErrorMessage = message
                    }
                },
                onChooseOther: {
                    OpenWithLauncher.presentChooseApplicationPanel(for: openWithURLs) { message in
                        store.alertErrorMessage = message
                    }
                }
            )
            submenu.delegate = delegate
            handlers.append(delegate)

            let openWithItem = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
            openWithItem.submenu = submenu
            menu.addItem(openWithItem)
        }

        if entry.isExpandable {
            addItem("Open in New Tab") {
                store.activePaneID = pane.id
                pane.addTab(location: .directory(entry.url))
            }
            addItem("Open in Split Pane") {
                store.activePaneID = pane.id
                store.splitActivePane(axis: .horizontal, location: .directory(entry.url))
            }
        }

        if entry.isPackage {
            addItem("Show Package Contents") {
                store.activePaneID = pane.id
                tab.navigate(to: .directory(entry.url))
            }
        }

        if tab.isSearchActive {
            addItem("Reveal Enclosing Folder") {
                store.activePaneID = pane.id
                let parent = entry.url.deletingLastPathComponent()
                let targetID = entry.id
                tab.navigate(to: .directory(parent))
                tab.selectAndReveal(id: targetID)
            }
        }

        if entry.isSymlink, !entry.isBrokenSymlink {
            addItem("Reveal Symlink Target") {
                store.activePaneID = pane.id
                let resolved = entry.url.resolvingSymlinksInPath()
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir), isDir.boolValue {
                    tab.navigate(to: .directory(resolved))
                } else {
                    let parent = resolved.deletingLastPathComponent()
                    tab.navigate(to: .directory(parent))
                    tab.selectAndReveal(id: FileEntry.standardize(resolved).path)
                }
            }
        }

        menu.addItem(.separator())

        addItem("Quick Look") {
            store.activePaneID = pane.id
            if !tab.selectedIDs.contains(entry.id) {
                tab.select(id: entry.id, extending: false, range: false)
            }
            store.openQuickLook()
        }

        if !entry.isExpandable {
            addItem("Edit Side-by-Side") {
                store.activePaneID = pane.id
                store.openExistingFileInEmbeddedEditor(url: entry.url, sourcePaneID: pane.id)
            }
        }

        addItem("Open in Rex Terminal") {
            store.activePaneID = pane.id
            store.openInRexTerminal(url: entry.url)
        }

        menu.addItem(.separator())

        addItem("New Folder") {
            store.activePaneID = pane.id
            store.promptNewFolderInActivePane()
        }

        addItem("New File") {
            store.activePaneID = pane.id
            let targetDir = entry.isExpandable ? entry.url : entry.url.deletingLastPathComponent()
            store.openNewFileEditor(in: targetDir, sourcePaneID: pane.id)
        }

        addItem("Rename") {
            store.activePaneID = pane.id
            pane.beginRename(entry: entry)
        }

        addItem("Duplicate") {
            store.activePaneID = pane.id
            if !tab.selectedIDs.contains(entry.id) {
                tab.select(id: entry.id, extending: false, range: false)
            }
            store.duplicateSelected()
        }

        menu.addItem(.separator())

        addItem("Copy") {
            store.activePaneID = pane.id
            if !tab.selectedIDs.contains(entry.id) {
                tab.select(id: entry.id, extending: false, range: false)
            }
            store.copySelected()
        }

        addItem("Cut") {
            store.activePaneID = pane.id
            if !tab.selectedIDs.contains(entry.id) {
                tab.select(id: entry.id, extending: false, range: false)
            }
            store.cutSelected()
        }

        if entry.isExpandable {
            let canPaste = !FilesClipboard.shared.items.isEmpty
                || NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            addItem("Paste into Folder", isEnabled: canPaste) {
                store.activePaneID = pane.id
                let resolved = FilesClipboard.shared.resolveForPaste()
                guard !resolved.urls.isEmpty else { return }
                let dest = entry.url
                let sources = resolved.urls
                let isCut = resolved.isCut
                Task.detached(priority: .userInitiated) {
                    let result = Result {
                        if isCut {
                            return try FileTreeService.moveItems(sources, to: dest)
                        } else {
                            return try FileTreeService.copyItems(sources, to: dest)
                        }
                    }
                    await MainActor.run {
                        switch result {
                        case .success:
                            if isCut {
                                FilesClipboard.shared.clear()
                                store.clipboardItems.removeAll()
                                store.clipboardIsCut = false
                            }
                            store.reloadAllTabs()
                        case let .failure(error):
                            store.alertErrorMessage = error.localizedDescription
                        }
                    }
                }
            }
        }

        addItem("Copy Path") {
            let paths: String
            if tab.selectedIDs.contains(entry.id), tab.selectedURLs.count > 1 {
                paths = tab.selectedURLs.map(\.path).joined(separator: "\n")
            } else {
                paths = entry.url.path
            }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(paths, forType: .string)
        }

        if entry.isExpandable {
            addItem("Add to Favorites") {
                _ = store.sidebar.addFavorite(url: entry.url)
            }
        }

        menu.addItem(.separator())

        addItem("Reveal in Finder") {
            let urlsToReveal: [URL] = (tab.selectedIDs.contains(entry.id) && tab.selectedURLs.count > 1)
                ? tab.selectedURLs
                : [entry.url]
            NSWorkspace.shared.activateFileViewerSelecting(urlsToReveal)
        }

        addItem("Move to Trash") {
            store.activePaneID = pane.id
            if !tab.selectedIDs.contains(entry.id) {
                tab.select(id: entry.id, extending: false, range: false)
            }
            store.trashSelected()
        }

        return TreeContextMenuController(menu: menu, retainedHandlers: handlers)
    }

    public static func makeBackgroundMenu(
        directoryURL: URL,
        store: WorkspaceStore,
        pane: PaneModel,
        tab: TabModel
    ) -> TreeContextMenuController {
        let menu = NSMenu(title: directoryURL.lastPathComponent)
        menu.autoenablesItems = false
        var handlers: [AnyObject] = []

        func addItem(_ title: String, isEnabled: Bool = true, action: @escaping @MainActor () -> Void) {
            let trampoline = MenuActionTrampoline(action)
            handlers.append(trampoline)
            let item = NSMenuItem(
                title: title,
                action: isEnabled ? #selector(MenuActionTrampoline.invoke(_:)) : nil,
                keyEquivalent: ""
            )
            item.target = isEnabled ? trampoline : nil
            item.isEnabled = isEnabled
            menu.addItem(item)
        }

        addItem("New Folder") {
            store.activePaneID = pane.id
            store.promptNewFolderInActivePane()
        }

        addItem("New File") {
            store.activePaneID = pane.id
            store.openNewFileEditor(in: directoryURL, sourcePaneID: pane.id)
        }

        let canPaste = !FilesClipboard.shared.items.isEmpty
            || NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        addItem("Paste", isEnabled: canPaste) {
            store.activePaneID = pane.id
            store.pasteIntoActivePane()
        }

        menu.addItem(.separator())

        addItem("Open in Rex Terminal") {
            store.openInRexTerminal(url: directoryURL)
        }

        addItem("Add Folder to Favorites") {
            _ = store.sidebar.addFavorite(url: directoryURL)
        }

        addItem("Refresh") {
            tab.reload()
        }

        return TreeContextMenuController(menu: menu, retainedHandlers: handlers)
    }
}
