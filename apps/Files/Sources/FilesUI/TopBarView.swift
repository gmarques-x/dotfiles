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

        ZStack {
            // Draggable window titlebar background
            WindowDragArea()

            HStack(spacing: 8) {
                // Space for macOS traffic light buttons
                Color.clear
                    .frame(width: 68, height: 1)

                // Sidebar toggle
                iconButton(
                    id: "sidebar",
                    systemImage: "sidebar.left",
                    tooltip: "Toggle Sidebar (⌥⌘S)",
                    isActive: store.sidebarVisible
                ) {
                    store.toggleSidebar()
                }

                // Active pane title
                Text(activeTab.location.title(bootVolumeName: store.bootVolumeName))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.fgColor.opacity(0.9))
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .allowsHitTesting(false)

                Spacer(minLength: 10)

                // Center Search box (swapped with split buttons group)
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.grey2Color)

                    SearchTextField(
                        text: Binding(
                            get: { store.activePane.activeTab.filterQuery },
                            set: { store.activePane.activeTab.filterQuery = $0 }
                        ),
                        placeholder: "Search",
                        theme: theme,
                        focusTrigger: store.searchFocusTrigger
                    )
                    .frame(width: 190, height: 18)

                    if !store.activePane.activeTab.filterQuery.isEmpty {
                        Button {
                            store.activePane.activeTab.filterQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.grey2Color)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(theme.bg1Color.opacity(0.85))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(theme.bg3Color.opacity(0.65), lineWidth: 1)
                )

                Spacer(minLength: 10)

                // Right Layout Controls Cluster: Split H, Split V, Quad, Zoom/Restore
                HStack(spacing: 2) {
                    iconButton(
                        id: "split-h",
                        systemImage: "rectangle.split.2x1",
                        tooltip: "Split Horizontally (⌘D)"
                    ) {
                        store.splitActivePane(axis: .horizontal)
                    }

                    iconButton(
                        id: "split-v",
                        systemImage: "rectangle.split.1x2",
                        tooltip: "Split Vertically (⇧⌘D)"
                    ) {
                        store.splitActivePane(axis: .vertical)
                    }

                    iconButton(
                        id: "quad",
                        systemImage: "rectangle.split.2x2",
                        tooltip: "Quad Pane (⌥⌘4)",
                        isActive: store.panes.count == 4 && !store.isZoomed
                    ) {
                        store.activateQuadPane()
                    }

                    Rectangle()
                        .fill(theme.bg3Color.opacity(0.75))
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 3)

                    zoomButton(canZoom: canZoom)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(theme.bg1Color.opacity(0.85))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(theme.bg3Color.opacity(0.7), lineWidth: 1)
                )

                // Trailing utilities
                HStack(spacing: 2) {
                    iconButton(
                        id: "hidden",
                        systemImage: store.activePane.showHiddenFiles ? "eye" : "eye.slash",
                        tooltip: "Toggle Hidden Files in Active Pane (⇧⌘.)",
                        isActive: store.activePane.showHiddenFiles
                    ) {
                        store.toggleHiddenFiles()
                    }

                    iconButton(
                        id: "refresh",
                        systemImage: "arrow.clockwise",
                        tooltip: "Refresh (⌘R)"
                    ) {
                        store.reloadActiveTab()
                    }
                }
                .padding(.trailing, 10)
            }
        }
        .frame(height: 40)
        .background(theme.bgDimColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.bg3Color.opacity(0.5))
                .frame(height: 1)
        }
    }

    private func iconButton(
        id: String,
        systemImage: String,
        tooltip: String,
        isActive: Bool = false,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = store.hoveredTopBarButton == id && !isDisabled
        return Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(
                    isDisabled
                        ? theme.greyColor.opacity(0.45)
                        : (isActive ? theme.accentColor : theme.fgColor.opacity(0.88))
                )
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(
                            isActive
                                ? theme.accentColor.opacity(0.16)
                                : (isHovered ? theme.bg2Color.opacity(0.9) : Color.clear)
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .help(tooltip)
        .onHover { hovering in
            if hovering {
                store.hoveredTopBarButton = id
            } else if store.hoveredTopBarButton == id {
                store.hoveredTopBarButton = nil
            }
        }
    }

    private func zoomButton(canZoom: Bool) -> some View {
        let isZoomed = store.isZoomed
        let isHovered = store.hoveredTopBarButton == "zoom" && canZoom
        return Button {
            store.toggleZoomActivePane()
        } label: {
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
                    ? theme.greyColor.opacity(0.42)
                    : (isZoomed ? theme.bgDimColor : theme.fgColor.opacity(0.9))
            )
            .padding(.horizontal, isZoomed ? 7 : 6)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(
                        isZoomed
                            ? theme.accentColor
                            : (isHovered ? theme.bg2Color.opacity(0.95) : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canZoom)
        .help(isZoomed ? "Restore Panes (⇧⌘↩)" : "Zoom Active Pane (⇧⌘↩)")
        .onHover { hovering in
            if hovering {
                store.hoveredTopBarButton = "zoom"
            } else if store.hoveredTopBarButton == "zoom" {
                store.hoveredTopBarButton = nil
            }
        }
    }
}
