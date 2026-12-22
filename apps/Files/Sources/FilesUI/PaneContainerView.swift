import AppKit
import FilesCore
import SwiftUI

public struct PaneContainerView: View {
    @Bindable var store: WorkspaceStore
    @Bindable var pane: PaneModel
    let theme: DotfilesThemePalette
    let paneWidth: CGFloat
    let isDraggingSelf: Bool
    let isHiddenByZoom: Bool

    public init(
        store: WorkspaceStore,
        pane: PaneModel,
        theme: DotfilesThemePalette,
        paneWidth: CGFloat,
        isDraggingSelf: Bool,
        isHiddenByZoom: Bool = false
    ) {
        self.store = store
        self.pane = pane
        self.theme = theme
        self.paneWidth = paneWidth
        self.isDraggingSelf = isDraggingSelf
        self.isHiddenByZoom = isHiddenByZoom
    }

    public var body: some View {
        let isActive = (store.activePaneID == pane.id)
        let showFocusRing = isDraggingSelf || (isActive && store.panes.count > 1)
        let activeTab = pane.activeTab

        VStack(spacing: 0) {
            // 1. Tab bar (with drag-to-swap grip & draggable empty space — NO split buttons here)
            PaneTabBarView(store: store, pane: pane, theme: theme)

            // 2. Path bar (leading copy button + compact breadcrumbs + click empty space to edit)
            PathBarView(store: store, pane: pane, theme: theme)

            // 3. Content (tree file structure OR virtual Network view)
            Group {
                switch activeTab.location {
                case .directory:
                    TreeBrowserView(
                        store: store,
                        pane: pane,
                        tab: activeTab,
                        theme: theme,
                        paneWidth: paneWidth,
                        isInteractionEnabled: !isHiddenByZoom && !store.dragController.isDragging
                    )
                case .network:
                    NetworkView(store: store, tab: activeTab, theme: theme)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // 4. Compact status bar
            statusBar(tab: activeTab)
        }
        .background(theme.bgColor)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isDraggingSelf
                        ? theme.accentColor
                        : (showFocusRing ? theme.accentColor.opacity(0.65) : theme.cardBorderColor),
                    lineWidth: isDraggingSelf ? 2 : (showFocusRing ? 1.25 : 1)
                )
        )
        .background(
            PaneActivationOverlay(isEnabled: !isHiddenByZoom && !store.dragController.isDragging) {
                if store.activePaneID != pane.id {
                    store.activePaneID = pane.id
                }
            }
        )
    }

    private func statusBar(tab: TabModel) -> some View {
        let totalItems = tab.visibleRows.count
        let selectedEntries = tab.selectedEntries
        let selectedCount = selectedEntries.count
        let selectedBytes = selectedEntries.compactMap(\.size).reduce(0, +)
        let isTrash = tab.location.isTrash()

        return HStack(spacing: 8) {
            if tab.location.isNetwork {
                let count = store.networkMonitor.mountedShares.count + store.networkMonitor.discoveredHosts.count
                Text("\(count) network item\(count == 1 ? "" : "s")")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
            } else if tab.isSearchActive {
                if tab.isSearching {
                    Text("Searching…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.fgMutedColor)
                } else {
                    let count = tab.searchResults.count
                    Text(tab.searchReachedLimit ? "\(count)+ search results" : "\(count) search result\(count == 1 ? "" : "s")")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                }
            } else if selectedCount > 0 {
                Text("\(selectedCount) of \(totalItems) selected")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(theme.fgOnBgDimColor)
                if selectedBytes > 0 {
                    Text("• \(FilesFormatters.formatSize(selectedBytes))")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                }
            } else {
                Text("\(totalItems) item\(totalItems == 1 ? "" : "s")")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
            }

            Spacer()

            if FilesClipboard.shared.isCut && !FilesClipboard.shared.items.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "scissors")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("\(FilesClipboard.shared.items.count) cut • ⌘V to move")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    Button {
                        FilesClipboard.shared.clear()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .frame(
                                minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                                minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel cut")
                    .help("Cancel Cut (Esc)")
                }
                .foregroundStyle(theme.statusForegroundColor(for: .orange))
            }

            if isTrash && store.sidebar.trashCount > 0 {
                Button("Empty Trash") {
                    store.emptyTrashConfirmOpen = true
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(theme.statusForegroundColor(for: .red))
                .frame(minHeight: DotfilesDesignTokens.inlineIconHitSize.height)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .accessibilityLabel("Empty Trash")
            } else if store.panes.count > 1 && isDraggingSelf {
                Text("Release to swap")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(theme.accentForegroundColor)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(theme.bgDimColor.opacity(0.82))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(theme.subtleDividerColor)
                .frame(height: 1)
        }
    }
}
