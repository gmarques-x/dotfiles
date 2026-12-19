import AppKit
import SwiftUI

@MainActor
public final class EditorWindowController: NSWindowController, NSWindowDelegate {
    public let store: EditorWorkspaceStore
    private let themeMonitor: EditorThemeMonitor
    private var onCloseCallback: ((EditorWindowController) -> Void)?

    public init(
        initialFileURLs: [URL] = [],
        themeMonitor: EditorThemeMonitor,
        onClose: ((EditorWindowController) -> Void)? = nil
    ) {
        self.store = EditorWorkspaceStore(initialFileURLs: initialFileURLs)
        self.themeMonitor = themeMonitor
        self.onCloseCallback = onClose

        let hosting = NSHostingController(rootView: EditorRootView(store: store, themeMonitor: themeMonitor))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Editor"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 740, height: 460)
        window.contentViewController = hosting
        window.setFrameAutosaveName("EditorMainWindow")
        window.center()

        super.init(window: window)
        window.delegate = self
        applyTheme(themeMonitor.palette)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func applyTheme(_ palette: EditorThemePalette) {
        window?.appearance = palette.nsAppearance
        window?.backgroundColor = palette.nsBgDimColor
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        let dirty = store.dirtyTabs
        guard !dirty.isEmpty else { return true }

        let alert = NSAlert()
        alert.alertStyle = .warning
        if dirty.count == 1 {
            alert.messageText = "Save changes to “\(dirty[0].title)”?"
            alert.informativeText = "Your changes will be lost if you don’t save them."
        } else {
            alert.messageText = "Save changes to \(dirty.count) unsaved documents?"
            let names = dirty.prefix(5).map(\.title).joined(separator: ", ")
            alert.informativeText = "Unsaved: \(names)\(dirty.count > 5 ? "…" : ""). Your changes will be lost if you don’t save them."
        }
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Discard Changes")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            return store.saveAllDirtyTabs()
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    public func windowWillClose(_ notification: Notification) {
        onCloseCallback?(self)
    }
}
