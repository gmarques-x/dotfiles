import AppKit
import FilesCore
import QuickLookUI
import SwiftUI

@MainActor
public final class FilesWindowController: NSWindowController, NSWindowDelegate, QLPreviewPanelDataSource {
    public let store: WorkspaceStore
    private let themeMonitor: DotfilesThemeMonitor
    private var quickLookURLs: [URL] = []
    private var onCloseCallback: ((FilesWindowController) -> Void)?

    public init(
        initialLocation: URL? = nil,
        themeMonitor: DotfilesThemeMonitor,
        onClose: ((FilesWindowController) -> Void)? = nil
    ) {
        self.store = WorkspaceStore(initialLocation: initialLocation)
        self.themeMonitor = themeMonitor
        self.onCloseCallback = onClose

        let rootView = FilesRootView(store: store, themeMonitor: themeMonitor)
        let hostingController = NSHostingController(rootView: rootView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Files"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 780, height: 480)
        window.contentViewController = hostingController
        window.setFrameAutosaveName("FilesMainWindow")
        window.center()

        super.init(window: window)
        window.delegate = self

        store.onRequestQuickLook = { [weak self] urls in
            self?.presentQuickLook(urls: urls)
        }
        applyTheme(themeMonitor.palette)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func applyTheme(_ palette: DotfilesThemePalette) {
        window?.appearance = palette.nsAppearance
        window?.backgroundColor = palette.nsBgDimColor
    }

    public func openFolder(_ url: URL) {
        store.openLocationInActivePane(.directory(url), newTab: false)
        window?.makeKeyAndOrderFront(nil)
    }

    public func presentQuickLook(urls: [URL]) {
        guard !urls.isEmpty else { return }
        quickLookURLs = urls
        guard let panel = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists() && panel.isVisible {
            panel.reloadData()
        } else {
            panel.dataSource = self
            panel.makeKeyAndOrderFront(nil)
        }
    }

    nonisolated public func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated {
            quickLookURLs.count
        }
    }

    nonisolated public func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            quickLookURLs[index] as NSURL
        }
    }

    public func windowWillClose(_ notification: Notification) {
        store.shutdown()
        onCloseCallback?(self)
    }
}
