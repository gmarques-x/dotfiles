import AppKit
import FilesCore
import SwiftUI

/// Per-pane tab bar:
/// - No 3-line grip button: press and hold anywhere on the tab bar (or drag empty space)
///   to lift and reorganize panes smoothly via a native AppKit event monitor.
/// - `+` new tab button sits right next to the rightmost tab.
/// - Far-right `×` button closes the pane completely when multiple panes are open.
/// - Split horizontal/vertical/quad/zoom buttons live ONLY on TopBarView.
public struct PaneTabBarView: View {
    @Bindable var store: WorkspaceStore
    @Bindable var pane: PaneModel
    let theme: DotfilesThemePalette

    public init(store: WorkspaceStore, pane: PaneModel, theme: DotfilesThemePalette) {
        self.store = store
        self.pane = pane
        self.theme = theme
    }

    public var body: some View {
        let canDragPane = store.panes.count > 1 && !store.isZoomed && store.embeddedEditorSession == nil
        let isActivePane = store.activePaneID == pane.id
        let closePaneTrailingInset: CGFloat = store.panes.count > 1 ? 32 : 0

        HStack(spacing: 4) {
            // Tab pills + `+` immediately next to the rightmost tab
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(pane.tabs) { tab in
                        tabPill(tab: tab, isActivePane: isActivePane)
                    }

                    newTabButton
                }
                .padding(.vertical, 2)
            }
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)
                .allowsHitTesting(false)

            // Far-right close-pane button
            if store.panes.count > 1 {
                Button {
                    store.closePane(id: pane.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(pane.isClosePaneButtonHovered ? theme.fgOnBgDimColor : theme.fgMutedColor)
                        .frame(
                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                        )
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(pane.isClosePaneButtonHovered ? theme.redColor.opacity(0.24) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Pane")
                .help("Close Pane")
                .onHover { hovering in
                    pane.isClosePaneButtonHovered = hovering
                }
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 30)
        .background(
            TabBarPaneDragSensor(
                isEnabled: canDragPane,
                excludedTrailingWidth: closePaneTrailingInset,
                workspaceWindowFrame: {
                    store.workspaceWindowFrameProvider?() ?? .zero
                },
                onDragStart: {
                    let layout = store.currentLayout()
                    store.activePaneID = pane.id
                    store.dragController.startDrag(
                        paneID: pane.id,
                        tree: store.rootNode,
                        rects: layout.paneRects
                    )
                },
                onDragMove: { cursor, translation in
                    store.dragController.updateDrag(
                        cursorInWorkspace: cursor,
                        translation: translation
                    )
                },
                onDragEnd: {
                    store.finishPaneDrag()
                }
            )
        )
        .background(isActivePane ? theme.bgDimColor : theme.bgDimColor.opacity(0.82))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.dividerColor)
                .frame(height: 1)
        }
    }

    private var newTabButton: some View {
        Button {
            store.activePaneID = pane.id
            pane.addTab()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(pane.isNewTabButtonHovered ? theme.fgOnBgDimColor : theme.fgMutedColor)
                .frame(
                    minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                    minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                )
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(pane.isNewTabButtonHovered ? theme.bg2Color : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New Tab")
        .help("New Tab (⌘T)")
        .onHover { hovering in
            pane.isNewTabButtonHovered = hovering
        }
    }

    private func tabPill(tab: TabModel, isActivePane: Bool) -> some View {
        let isSelected = (tab.id == pane.activeTabID)
        let isHovered = (pane.hoveredTabID == tab.id)
        let showTabClose = (pane.tabs.count > 1) && (isHovered || isSelected)
        let title = tab.location.title(bootVolumeName: store.bootVolumeName)

        return HStack(spacing: 2) {
            Button {
                store.activePaneID = pane.id
                pane.selectTab(id: tab.id)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: tab.location.symbolName())
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(
                            isSelected
                                ? (isActivePane ? theme.accentForegroundColor : theme.fgOnBgColor.opacity(0.8))
                                : theme.fgMutedColor
                        )

                    Text(title)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? theme.fgOnBgColor : theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.leading, 8)
                .padding(.trailing, showTabClose ? 2 : 8)
                .frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tab: \(title)")
            .help(tab.location.url?.path ?? title)

            if showTabClose {
                Button {
                    store.activePaneID = pane.id
                    pane.closeTab(id: tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(theme.fgMutedColor)
                        .frame(
                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                        )
                        .background(
                            Circle()
                                .fill(isHovered ? theme.bg3Color.opacity(0.8) : Color.clear)
                                .frame(width: 16, height: 16)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Tab \(title)")
                .help("Close Tab (⌘W)")
            }
        }
        .frame(height: 24)
        .frame(maxWidth: 184)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .fill(
                    isSelected
                        ? theme.bgColor
                        : (isHovered ? theme.bg1Color.opacity(0.9) : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .strokeBorder(isSelected ? theme.cardBorderColor : Color.clear, lineWidth: 1)
        )
        .onHover { hovering in
            if hovering {
                pane.hoveredTabID = tab.id
            } else if pane.hoveredTabID == tab.id {
                pane.hoveredTabID = nil
            }
        }
        .contextMenu {
            Button("New Tab") {
                store.activePaneID = pane.id
                pane.addTab(location: tab.location)
            }
            if pane.tabs.count > 1 {
                Button("Close Tab") {
                    pane.closeTab(id: tab.id)
                }
            }
            if store.panes.count > 1 {
                Divider()
                Button("Close Pane", role: .destructive) {
                    store.closePane(id: pane.id)
                }
            }
        }
    }
}
