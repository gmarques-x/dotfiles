import FilesCore
import SwiftUI

/// Window top bar:
/// - Back/Forward live on each pane's path bar (not here).
/// - Search box sits in the center; Split / Quad / Zoom controls sit on the right.
public struct TopBarView: View {
    @Bindable var store: WorkspaceStore
    let theme: DotfilesThemePalette

    public init(store: WorkspaceStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        let activeTab = store.activePane.activeTab
        let canZoom = store.panes.count > 1
        let title = activeTab.location.title(bootVolumeName: store.bootVolumeName)

        DotfilesTopBar(theme: theme) {
            HStack(spacing: 8) {
                FilesTopBarIconButton(
                    systemImage: "sidebar.left",
                    tooltip: "Toggle Sidebar (⌥⌘S)",
                    accessibilityLabel: "Toggle Sidebar",
                    isActive: store.sidebarVisible,
                    theme: theme
                ) {
                    store.toggleSidebar()
                }

                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.fgOnBgDimColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 4)
                    .help(title)
                    .allowsHitTesting(false)
            }
        } center: {
            DotfilesSearchContainer(
                text: Binding(
                    get: { store.activePane.activeTab.filterQuery },
                    set: { store.activePane.activeTab.filterQuery = $0 }
                ),
                placeholder: "Search",
                theme: theme,
                focusTrigger: store.searchFocusTrigger
            )
            .frame(minWidth: 160, idealWidth: 220, maxWidth: 260)
        } trailing: {
            HStack(spacing: 8) {
                // Right Layout Controls Cluster: Split H, Split V, Quad, Zoom/Restore
                HStack(spacing: 2) {
                    FilesTopBarIconButton(
                        systemImage: "rectangle.split.2x1",
                        tooltip: "Split Horizontally (⌘D)",
                        accessibilityLabel: "Split Horizontally",
                        theme: theme
                    ) {
                        store.splitActivePane(axis: .horizontal)
                    }

                    FilesTopBarIconButton(
                        systemImage: "rectangle.split.1x2",
                        tooltip: "Split Vertically (⇧⌘D)",
                        accessibilityLabel: "Split Vertically",
                        theme: theme
                    ) {
                        store.splitActivePane(axis: .vertical)
                    }

                    FilesTopBarIconButton(
                        systemImage: "rectangle.split.2x2",
                        tooltip: "Quad Pane (⌥⌘4)",
                        accessibilityLabel: "Quad Pane",
                        isActive: store.panes.count == 4 && !store.isZoomed,
                        theme: theme
                    ) {
                        store.activateQuadPane()
                    }

                    Rectangle()
                        .fill(theme.dividerColor)
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 3)

                    FilesZoomTopBarButton(
                        isZoomed: store.isZoomed,
                        canZoom: canZoom,
                        theme: theme
                    ) {
                        store.toggleZoomActivePane()
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                        .fill(theme.bg1Color.opacity(0.85))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                        .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                )

                // Trailing utilities
                HStack(spacing: 2) {
                    FilesTopBarIconButton(
                        systemImage: store.activePane.showHiddenFiles ? "eye" : "eye.slash",
                        tooltip: "Toggle Hidden Files in Active Pane (⇧⌘.)",
                        accessibilityLabel: store.activePane.showHiddenFiles ? "Hide Hidden Files" : "Show Hidden Files",
                        isActive: store.activePane.showHiddenFiles,
                        theme: theme
                    ) {
                        store.toggleHiddenFiles()
                    }

                    FilesTopBarIconButton(
                        systemImage: "arrow.clockwise",
                        tooltip: "Refresh (⌘R)",
                        accessibilityLabel: "Refresh",
                        theme: theme
                    ) {
                        store.reloadActiveTab()
                    }
                }
            }
        }
    }
}

private struct FilesTopBarIconButton: View {
    let systemImage: String
    let tooltip: String
    let accessibilityLabel: String
    var isActive: Bool = false
    var isDisabled: Bool = false
    let theme: DotfilesThemePalette
    let action: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hovered = hoverModel.isHovered && !isDisabled
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(
                    isDisabled
                        ? theme.fgSubtleColor.opacity(0.45)
                        : (isActive ? theme.accentForegroundColor : theme.fgOnBgDimColor)
                )
                .frame(
                    minWidth: DotfilesDesignTokens.toolbarIconHitSize.width,
                    minHeight: DotfilesDesignTokens.toolbarIconHitSize.height
                )
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .fill(
                            isActive
                                ? theme.accentColor.opacity(0.18)
                                : (hovered ? theme.bg2Color.opacity(0.9) : Color.clear)
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(accessibilityLabel)
        .help(tooltip)
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: hovered
        )
        .onHover { hoverModel.isHovered = $0 }
    }
}

private struct FilesZoomTopBarButton: View {
    let isZoomed: Bool
    let canZoom: Bool
    let theme: DotfilesThemePalette
    let action: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()

    var body: some View {
        let hovered = hoverModel.isHovered && canZoom
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: isZoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11, weight: .semibold))
                if isZoomed {
                    Text("Restore")
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .foregroundStyle(
                !canZoom
                    ? theme.fgSubtleColor.opacity(0.45)
                    : (isZoomed ? theme.onAccentColor : theme.fgOnBg1Color)
            )
            .padding(.horizontal, isZoomed ? 8 : 6)
            .frame(minWidth: DotfilesDesignTokens.toolbarIconHitSize.width, minHeight: DotfilesDesignTokens.toolbarIconHitSize.height)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .fill(isZoomed ? theme.accentColor : (hovered ? theme.bg2Color.opacity(0.95) : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canZoom)
        .accessibilityLabel(isZoomed ? "Restore Panes" : "Zoom Active Pane")
        .help(isZoomed ? "Restore Panes (⇧⌘↩)" : "Zoom Active Pane (⇧⌘↩)")
        .onHover { hoverModel.isHovered = $0 }
    }
}
