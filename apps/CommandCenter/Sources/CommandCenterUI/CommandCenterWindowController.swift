import AppKit
import SwiftUI

@MainActor
public final class CommandCenterWindowController: NSWindowController, NSWindowDelegate {
    public let store: CommandCenterStore
    private let themeMonitor: DotfilesThemeMonitor
    private var onCloseCallback: ((CommandCenterWindowController) -> Void)?

    public init(
        themeMonitor: DotfilesThemeMonitor,
        onClose: ((CommandCenterWindowController) -> Void)? = nil
    ) {
        self.store = CommandCenterStore()
        self.themeMonitor = themeMonitor
        self.onCloseCallback = onClose

        let rootView = CommandCenterRootView(store: store, themeMonitor: themeMonitor)
        let hostingController = NSHostingController(rootView: rootView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Command Center"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 820, height: 520)
        window.contentViewController = hostingController
        window.setFrameAutosaveName("CommandCenterMainWindow")
        window.center()

        super.init(window: window)
        window.delegate = self
        applyTheme(themeMonitor.palette)
        store.start()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func applyTheme(_ palette: DotfilesThemePalette) {
        window?.appearance = palette.nsAppearance
        window?.backgroundColor = palette.nsBgDimColor
    }

    public func windowWillClose(_ notification: Notification) {
        store.shutdown()
        onCloseCallback?(self)
    }
}
