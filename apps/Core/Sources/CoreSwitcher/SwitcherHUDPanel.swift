import AppKit
import CoreConfig
import DotfilesUI
import SwiftUI

@MainActor
public final class SwitcherHUDPanel {
    private var panel: NSPanel?
    private var hostingView: NSHostingView<SwitcherHUDView>?
    private let viewModel: SwitcherHUDViewModel
    private var lastAnnouncedLabel: String?

    public init(viewModel: SwitcherHUDViewModel) {
        self.viewModel = viewModel
    }

    public func updateTheme(_ palette: DotfilesThemePalette) {
        viewModel.theme = palette
        panel?.appearance = palette.nsAppearance
    }

    public func show() {
        guard let screen = activeScreen() else { return }
        viewModel.suppressHoverSelection(at: NSEvent.mouseLocation)
        viewModel.applyKeyboardLayout(KeyboardLayoutResolver.shared.refreshOnMainThread())
        viewModel.maxPanelWidth = floor(screen.visibleFrame.width * 0.9)
        viewModel.maxPanelHeight = floor(screen.visibleFrame.height * 0.8)

        let (panel, hostingView) = ensurePanel()
        panel.appearance = viewModel.theme.nsAppearance

        layoutPanel(panel, hostingView: hostingView, on: screen)
        panel.orderFrontRegardless()

        lastAnnouncedLabel = nil
        announceSelection(
            viewModel.state.selectedItem,
            index: viewModel.state.selectedIndex,
            total: viewModel.state.items.count
        )
    }

    public func resizeToFitIfNeeded() {
        guard let panel, panel.isVisible, let hostingView, let screen = activeScreen() else { return }
        viewModel.maxPanelWidth = floor(screen.visibleFrame.width * 0.9)
        viewModel.maxPanelHeight = floor(screen.visibleFrame.height * 0.8)
        layoutPanel(panel, hostingView: hostingView, on: screen)
    }

    public func hide() {
        lastAnnouncedLabel = nil
        panel?.orderOut(nil)
    }

    public func announceSelection(_ item: SwitcherItem?, index: Int = 0, total: Int = 1) {
        guard let item, viewModel.state.isVisible else { return }
        let label = SwitcherCardPresentation(item: item).announcement(index: index, total: total)
        guard label != lastAnnouncedLabel else { return }
        lastAnnouncedLabel = label

        let target: Any = panel ?? (NSApp as Any)
        NSAccessibility.post(
            element: target,
            notification: .announcementRequested,
            userInfo: [
                .announcement: label,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }

    private func layoutPanel(
        _ panel: NSPanel,
        hostingView: NSHostingView<SwitcherHUDView>,
        on screen: NSScreen
    ) {
        hostingView.layoutSubtreeIfNeeded()
        let maxWidth = floor(screen.visibleFrame.width * 0.9)
        let maxHeight = floor(screen.visibleFrame.height * 0.8)
        let fitting = hostingView.fittingSize
        let minWidth = SwitcherHUDLayoutMetrics.minFooterWidth + SwitcherHUDLayoutMetrics.hudPadding * 2
        let width = min(maxWidth, max(minWidth, ceil(fitting.width)))
        let height = min(maxHeight, max(160, ceil(fitting.height)))

        let originX = floor(screen.visibleFrame.midX - width / 2)
        let originY = floor(screen.visibleFrame.midY - height / 2)
        panel.setFrame(CGRect(x: originX, y: originY, width: width, height: height), display: true)
    }

    private func ensurePanel() -> (NSPanel, NSHostingView<SwitcherHUDView>) {
        if let panel, let hostingView {
            return (panel, hostingView)
        }

        let created = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: 640, height: 280),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = true
        created.level = .floating
        created.hidesOnDeactivate = false
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        created.appearance = viewModel.theme.nsAppearance

        let hosting = NSHostingView(rootView: SwitcherHUDView(model: viewModel))
        created.contentView = hosting

        self.panel = created
        self.hostingView = hosting
        return (created, hosting)
    }

    private func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}
